-- ============================================================================
-- Paket 6b: KI-Datenebene (Bereich 40)
-- Einwilligung und Auftragsverarbeitung, Warteschlange (FOR UPDATE SKIP LOCKED, Wiederholung mit next_attempt_at), Prompt und Schema aus
-- Daten, Ergebnis als Vorschlag (nie direkt in Fachtabellen), Übernahme mit Herkunftsnachweis, Formular-Vorbefüllung.
-- PHP transportiert nur: Auftrag abholen (immo_ai_claim), Anbieter aufrufen, Antwort zurückgeben (immo_ai_finish).
-- Format der Antwort des Anbieters (response):
--   classify:      {"document_type": "<code>", "confidence": 0.93}
--   extract, form_fill, e_invoice_parse: {"fields": [{"key", "row", "value", "unit", "confidence", "page", "quote"}]}
--   meter_photo:   {"meters": [{"meter_number", "meter_kind", "manufacturer_model", "calibration_year", "captured_at", "confidence", "page",
--                    "quote", "error_code", "registers": [{"code", "value", "unit", "snapshot_date", "decimals", "confidence", "quote"}]}]}
--   advice, letter_draft, summarize, transcribe: {"text": "..."}
-- Abweichung vom Entwurf: Funktionsnamen immo_ai_claim und immo_ai_finish statt immo_ai_next_job (so im verbindlichen Abschnitt 99);
-- consent_scope_code je Auftragsart steht als Spalte in ai_job_kinds_immo (Daten statt Code).
-- ============================================================================

-- Einheitenkürzel stehen in unit_aliases_immo.p6.csv. Geltungsbereich der Einwilligung einer Auftragsart: die Spalte consent_scope_code, solange sie noch
-- nicht gefüllt ist (erstes Einspielen, die Auftragsarten werden erst nach den Funktionen gesät) die Standardzuordnung der Auftragsart
CREATE OR REPLACE FUNCTION immo_ai_kind_scope(p_kind text) RETURNS text LANGUAGE sql STABLE AS $$
    SELECT COALESCE((SELECT k.consent_scope_code FROM ai_job_kinds_immo k WHERE k.code = p_kind),
                    CASE p_kind WHEN 'advice' THEN 'context_analysis' WHEN 'summarize' THEN 'context_analysis' WHEN 'building_profile' THEN 'context_analysis' WHEN 'letter_draft' THEN 'letter_draft' ELSE 'document_upload' END)
$$;
COMMENT ON FUNCTION immo_ai_kind_scope(text) IS 'Geltungsbereich der Einwilligung für eine Auftragsart der KI (Spalte consent_scope_code, sonst Standardzuordnung)';
DO $$
BEGIN
    UPDATE ai_job_kinds_immo SET consent_scope_code = immo_ai_kind_scope(code) WHERE consent_scope_code IS NULL;
END
$$;

-- Standardanbieter: der erste aktive Anbieter nach Reihenfolge, wenn nichts vorgegeben ist
CREATE OR REPLACE FUNCTION immo_ai_default_provider() RETURNS text LANGUAGE sql STABLE AS $$
    SELECT code FROM ai_providers_immo WHERE active ORDER BY sort, code LIMIT 1
$$;

-- Lage der Einwilligung: Schalter, Einwilligung (Eigentümer oder mandantenweit, Bereich oder alle), Auftragsverarbeitungsvertrag (bei externen Anbietern)
CREATE OR REPLACE FUNCTION immo_ai_consent_status(p_owner_id integer DEFAULT NULL, p_scope text DEFAULT 'document_upload', p_provider text DEFAULT NULL,
                                                  p_on date DEFAULT CURRENT_DATE) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
DECLARE
    v_prov text := COALESCE(p_provider, immo_ai_default_provider());
    v_ext boolean;
    v_enabled boolean := COALESCE(immo_setting_bool('ai_enabled', p_owner_id), false);
    v_consent integer;
    v_agr integer;
    v_missing text[] := ARRAY[]::text[];
BEGIN
    SELECT is_external INTO v_ext FROM ai_providers_immo WHERE code = v_prov AND active;
    IF NOT FOUND THEN PERFORM immo_raise('param', 'Unbekannter oder abgeschalteter KI-Anbieter', jsonb_build_object('provider_code', v_prov)); END IF;
    IF NOT EXISTS (SELECT 1 FROM ai_consent_scopes_immo WHERE code = COALESCE(p_scope, 'document_upload')) THEN
        PERFORM immo_raise('param', 'Unbekannter Geltungsbereich der Einwilligung', jsonb_build_object('scope', p_scope));
    END IF;
    SELECT c.id INTO v_consent FROM ai_consents_immo c
     WHERE c.accepted_at IS NOT NULL AND c.revoked_at IS NULL AND c.scope_code IN (COALESCE(p_scope, 'document_upload'), 'all')
       AND COALESCE(c.valid_from, p_on) <= p_on AND (c.valid_to IS NULL OR c.valid_to >= p_on)
       AND (COALESCE(c.is_tenant_wide, false) OR (p_owner_id IS NOT NULL AND c.owner_id = p_owner_id))
     ORDER BY c.id DESC LIMIT 1;
    SELECT a.id INTO v_agr FROM ai_processing_agreements_immo a
     WHERE a.provider_code = v_prov AND a.valid_from <= p_on AND (a.valid_to IS NULL OR a.valid_to >= p_on) AND (a.owner_id IS NULL OR a.owner_id = p_owner_id)
     ORDER BY (a.owner_id IS NOT NULL) DESC, a.id DESC LIMIT 1;
    IF NOT v_enabled THEN v_missing := array_append(v_missing, 'AI-DISABLED'); END IF;
    IF v_ext AND v_consent IS NULL THEN v_missing := array_append(v_missing, 'AI-CONSENT-MISSING'); END IF;
    IF v_ext AND v_agr IS NULL THEN v_missing := array_append(v_missing, 'AI-AGREEMENT-MISSING'); END IF;
    RETURN jsonb_build_object('ok', cardinality(v_missing) = 0, 'provider_code', v_prov, 'is_external', v_ext, 'enabled', v_enabled,
                              'consent_id', v_consent, 'agreement_id', v_agr, 'missing', to_jsonb(v_missing));
END
$$;

-- Kurzform für Vorgangsschritte und Prüfungen: darf an den Anbieter übermittelt werden
CREATE OR REPLACE FUNCTION immo_ai_consent_ok(p_owner_id integer DEFAULT NULL, p_scope text DEFAULT 'document_upload', p_provider text DEFAULT NULL) RETURNS boolean
LANGUAGE sql STABLE AS $$
    SELECT (immo_ai_consent_status(p_owner_id, p_scope, p_provider) ->> 'ok')::boolean
$$;

-- Einwilligung abrufen: Text (Version, Sprache), laufende Einwilligung und Lage je Geltungsbereich
CREATE OR REPLACE FUNCTION immo_ai_consent_get(p_owner_id integer, p_scope text DEFAULT 'document_upload', p_provider text DEFAULT NULL) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
DECLARE
    v_scope text := COALESCE(p_scope, 'document_upload');
    v_text ai_consent_texts_immo%ROWTYPE;
BEGIN
    SELECT * INTO v_text FROM ai_consent_texts_immo t WHERE t.scope_code = v_scope AND t.valid_from <= CURRENT_DATE AND (t.valid_to IS NULL OR t.valid_to >= CURRENT_DATE)
     ORDER BY t.valid_from DESC, t.id DESC LIMIT 1;
    RETURN immo_ok(jsonb_build_object('scope', v_scope, 'text', CASE WHEN v_text.id IS NULL THEN NULL ELSE to_jsonb(v_text) END,
                  'status', immo_ai_consent_status(p_owner_id, v_scope, p_provider),
                  'consents', COALESCE((SELECT jsonb_agg(to_jsonb(c) ORDER BY c.id) FROM ai_consents_immo c WHERE (c.owner_id = p_owner_id OR c.is_tenant_wide)
                                         AND c.scope_code IN (v_scope, 'all') AND c.revoked_at IS NULL), '[]'::jsonb)));
END
$$;

-- Einwilligung erteilen: mit dem gültigen Text des Geltungsbereichs; eine laufende gleiche Einwilligung wird nicht verdoppelt
CREATE OR REPLACE FUNCTION immo_ai_consent_accept(p_owner_id integer, p_scope text DEFAULT 'document_upload', p_tenant_wide boolean DEFAULT false, p_note text DEFAULT NULL) RETURNS jsonb
LANGUAGE plpgsql AS $$
DECLARE
    v_scope text := COALESCE(p_scope, 'document_upload');
    v_text integer;
    v_id integer;
BEGIN
    IF p_owner_id IS NULL AND NOT COALESCE(p_tenant_wide, false) THEN PERFORM immo_raise('param', 'Eigentümer oder mandantenweit erforderlich', jsonb_build_object('field', 'owner_id')); END IF;
    IF NOT EXISTS (SELECT 1 FROM ai_consent_scopes_immo WHERE code = v_scope) THEN PERFORM immo_raise('param', 'Unbekannter Geltungsbereich', jsonb_build_object('scope', v_scope)); END IF;
    SELECT t.id INTO v_text FROM ai_consent_texts_immo t WHERE t.scope_code IN (v_scope) AND t.valid_from <= CURRENT_DATE AND (t.valid_to IS NULL OR t.valid_to >= CURRENT_DATE)
     ORDER BY t.valid_from DESC, t.id DESC LIMIT 1;
    IF v_text IS NULL THEN
        PERFORM immo_raise('consent_text_missing', 'Für diesen Geltungsbereich gibt es keinen gültigen Einwilligungstext', jsonb_build_object('scope', v_scope));
    END IF;
    SELECT c.id INTO v_id FROM ai_consents_immo c WHERE c.scope_code = v_scope AND c.accepted_at IS NOT NULL AND c.revoked_at IS NULL AND (c.valid_to IS NULL OR c.valid_to >= CURRENT_DATE)
       AND ((COALESCE(p_tenant_wide, false) AND c.is_tenant_wide) OR (NOT COALESCE(p_tenant_wide, false) AND c.owner_id = p_owner_id)) LIMIT 1;
    IF v_id IS NULL THEN
        INSERT INTO ai_consents_immo (consent_text_id, scope_code, employee_id, is_tenant_wide, owner_id, accepted_at, valid_from, note, created_by)
        VALUES (v_text, v_scope, immo_current_employee(), COALESCE(p_tenant_wide, false), CASE WHEN COALESCE(p_tenant_wide, false) THEN NULL ELSE p_owner_id END,
                now(), CURRENT_DATE, p_note, immo_current_employee())
        RETURNING id INTO v_id;
    END IF;
    RETURN immo_ok(jsonb_build_object('consent_id', v_id, 'status', immo_ai_consent_status(p_owner_id, v_scope, NULL)));
END
$$;

-- Einwilligung widerrufen (gilt ab sofort; bereits eingereihte Aufträge werden beim Abholen blockiert)
CREATE OR REPLACE FUNCTION immo_ai_consent_revoke(p_consent_id integer, p_note text DEFAULT NULL) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE
    c ai_consents_immo%ROWTYPE;
BEGIN
    SELECT * INTO c FROM ai_consents_immo WHERE id = p_consent_id;
    IF NOT FOUND THEN PERFORM immo_raise('not_found', 'Einwilligung nicht gefunden', jsonb_build_object('consent_id', p_consent_id)); END IF;
    IF c.revoked_at IS NULL THEN
        UPDATE ai_consents_immo SET revoked_at = now(), valid_to = GREATEST(COALESCE(valid_from, CURRENT_DATE), CURRENT_DATE), note = COALESCE(p_note, note) WHERE id = p_consent_id;
    END IF;
    RETURN immo_ok(jsonb_build_object('consent_id', p_consent_id, 'revoked', true));
END
$$;

-- Auftragsverarbeitungsvertrag mit einem KI-Anbieter eintragen (Nachweis nach Art. 28 DSGVO; der Vertrag selbst liegt als Dokument vor)
CREATE OR REPLACE FUNCTION immo_ai_agreement_save(p_data jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE
    v_id integer;
    v_prov text := immo_pj_text(p_data, 'provider_code');
BEGIN
    IF v_prov IS NULL OR NOT EXISTS (SELECT 1 FROM ai_providers_immo WHERE code = v_prov) THEN
        PERFORM immo_raise('param', 'KI-Anbieter fehlt oder ist unbekannt', jsonb_build_object('field', 'provider_code'));
    END IF;
    IF immo_pj_text(p_data, 'transfer_basis_code') IS NOT NULL AND NOT EXISTS (SELECT 1 FROM data_transfer_bases_immo WHERE code = immo_pj_text(p_data, 'transfer_basis_code')) THEN
        PERFORM immo_raise('param', 'Unbekannte Grundlage der Übermittlung', jsonb_build_object('field', 'transfer_basis_code'));
    END IF;
    IF immo_pj_int(p_data, 'id') IS NOT NULL THEN
        UPDATE ai_processing_agreements_immo SET valid_to = immo_pj_date(p_data, 'valid_to'), note = COALESCE(immo_pj_text(p_data, 'note'), note), document_id = COALESCE(immo_pj_int(p_data, 'document_id'), document_id)
         WHERE id = immo_pj_int(p_data, 'id') RETURNING id INTO v_id;
        IF v_id IS NULL THEN PERFORM immo_raise('not_found', 'Vertrag nicht gefunden'); END IF;
    ELSE
        INSERT INTO ai_processing_agreements_immo (owner_id, provider_code, agreement_kind, transfer_basis_code, signed_on, document_id, data_categories, storage_region, zero_retention,
                                                   valid_from, valid_to, note, created_by)
        VALUES (immo_pj_int(p_data, 'owner_id'), v_prov, immo_pj_text(p_data, 'agreement_kind'), immo_pj_text(p_data, 'transfer_basis_code'), immo_pj_date(p_data, 'signed_on'),
                immo_pj_int(p_data, 'document_id'), immo_pj_text(p_data, 'data_categories'), immo_pj_text(p_data, 'storage_region'), immo_pj_bool(p_data, 'zero_retention', false),
                COALESCE(immo_pj_date(p_data, 'valid_from'), CURRENT_DATE), immo_pj_date(p_data, 'valid_to'), immo_pj_text(p_data, 'note'), immo_current_employee())
        RETURNING id INTO v_id;
    END IF;
    RETURN immo_ok(jsonb_build_object('agreement_id', v_id));
END
$$;

-- KI-Auftrag einreihen. Voraussetzungen (alle müssen erfüllt sein, sonst Fehler und kein Auftrag):
--   Schalter ai_enabled, Dokumenttyp mit ai_allowed, bei externem Anbieter Einwilligung UND Auftragsverarbeitungsvertrag,
--   bei Dokumenttypen mit needs_extra_confirmation die einmalige ausdrückliche Bestätigung (p_context.confirm_extra = true).
-- p_context: owner_id, entity_type, entity_id, provider_code, batch_key, priority, params, confirm_extra, existing (Zuordnungen).
CREATE OR REPLACE FUNCTION immo_ai_enqueue(p_kind text, p_document_ids integer[], p_context jsonb DEFAULT '{}'::jsonb, p_form_code text DEFAULT NULL) RETURNS jsonb
LANGUAGE plpgsql AS $$
DECLARE
    k ai_job_kinds_immo%ROWTYPE;
    d documents_immo%ROWTYPE;
    t document_types_immo%ROWTYPE;
    v_ctx jsonb := COALESCE(p_context, '{}'::jsonb);
    v_owner integer := immo_pj_int(v_ctx, 'owner_id');
    v_owners integer[];
    v_ids integer[] := COALESCE(p_document_ids, ARRAY[]::integer[]);
    v_prov text := COALESCE(immo_pj_text(v_ctx, 'provider_code'), immo_ai_default_provider());
    v_st jsonb;
    v_ext boolean;
    v_form form_definitions_immo%ROWTYPE;
    v_id bigint;
    v_dup bigint;
    v_confirm boolean := immo_pj_bool(v_ctx, 'confirm_extra', false);
    v_docid integer;
BEGIN
    SELECT * INTO k FROM ai_job_kinds_immo WHERE code = p_kind AND active;
    IF NOT FOUND THEN PERFORM immo_raise('param', 'Unbekannte Art des KI-Auftrags', jsonb_build_object('kind', p_kind)); END IF;
    IF k.uses_document AND cardinality(v_ids) = 0 THEN PERFORM immo_raise('param', 'Für diese Auftragsart ist mindestens ein Dokument nötig', jsonb_build_object('field', 'document_ids')); END IF;
    IF p_form_code IS NOT NULL THEN
        SELECT * INTO v_form FROM form_definitions_immo WHERE code = p_form_code AND active AND valid_from <= CURRENT_DATE AND (valid_to IS NULL OR valid_to >= CURRENT_DATE);
        IF NOT FOUND THEN PERFORM immo_raise('param', 'Unbekanntes Formular', jsonb_build_object('form_code', p_form_code)); END IF;
        IF NOT v_form.ai_allowed THEN PERFORM immo_raise('type_blocked', 'Dieses Formular darf nicht per KI befüllt werden', jsonb_build_object('form_code', p_form_code)); END IF;
    END IF;

    -- Dokumente prüfen: vorhanden, nicht gelöscht, Typ und Dokument für die KI freigegeben
    SELECT array_agg(DISTINCT x.owner_id) INTO v_owners FROM (SELECT d2.owner_id FROM documents_immo d2 WHERE d2.id = ANY (v_ids) AND d2.owner_id IS NOT NULL) x;
    IF v_owners IS NOT NULL AND cardinality(v_owners) > 1 THEN
        PERFORM immo_raise('param', 'Die Dokumente gehören verschiedenen Eigentümern', jsonb_build_object('owner_ids', to_jsonb(v_owners)));
    END IF;
    -- der Eigentümer der Dokumente gilt; eine abweichende Angabe im Kontext (Einwilligung eines anderen Eigentümers) wird abgelehnt
    IF v_owners IS NOT NULL AND v_owner IS NOT NULL AND v_owners[1] <> v_owner THEN
        PERFORM immo_raise('param', 'Der Eigentümer des Auftrags passt nicht zu den Dokumenten', jsonb_build_object('owner_id', v_owner, 'document_owner_id', v_owners[1]));
    END IF;
    IF v_owner IS NULL AND v_owners IS NOT NULL THEN v_owner := v_owners[1]; END IF;
    FOREACH v_docid IN ARRAY v_ids LOOP
        SELECT * INTO d FROM documents_immo WHERE id = v_docid AND deleted_at IS NULL;
        IF NOT FOUND THEN PERFORM immo_raise('not_found', 'Dokument nicht gefunden', jsonb_build_object('document_id', v_docid)); END IF;
        SELECT * INTO t FROM document_types_immo WHERE code = d.document_type_code;
        IF NOT COALESCE(t.ai_allowed, false) OR NOT d.ai_allowed THEN
            PERFORM immo_raise('type_blocked', 'Dieser Dokumenttyp ist für die KI gesperrt', jsonb_build_object('document_id', d.id, 'document_type_code', d.document_type_code));
        END IF;
        IF COALESCE(t.needs_extra_confirmation, false) AND NOT v_confirm AND COALESCE(d.extra ->> 'ai_extra_confirmed', 'false') <> 'true' THEN
            PERFORM immo_raise('extra_confirmation_required', 'Dieser Dokumenttyp enthält personenbezogene Daten Dritter und verlangt eine ausdrückliche Bestätigung',
                               jsonb_build_object('document_id', d.id, 'document_type_code', d.document_type_code));
        END IF;
        IF p_kind NOT IN ('classify', 'meter_photo') AND d.format_code IS NULL AND d.text_content IS NULL AND d.stored_path IS NULL THEN
            PERFORM immo_raise('not_extractable', 'Das Dokument hat weder Datei noch Text', jsonb_build_object('document_id', d.id));
        END IF;
    END LOOP;

    -- Einwilligung und Auftragsverarbeitung (nur bei Übermittlung an einen externen Anbieter), Schalter immer
    v_st := immo_ai_consent_status(v_owner, immo_ai_kind_scope(p_kind), v_prov);
    v_ext := (v_st ->> 'is_external')::boolean;
    IF NOT (v_st ->> 'enabled')::boolean THEN
        PERFORM immo_raise('ai_disabled', 'Die KI-Funktionen sind ausgeschaltet; sie lassen sich in den Einstellungen einschalten', v_st);
    END IF;
    IF v_ext AND v_st ->> 'consent_id' IS NULL THEN
        PERFORM immo_raise('ai_consent_missing', 'Es liegt keine gültige Einwilligung zur Übermittlung an den KI-Anbieter vor', v_st);
    END IF;
    IF v_ext AND v_st ->> 'agreement_id' IS NULL THEN
        PERFORM immo_raise('ai_agreement_missing', 'Es liegt kein gültiger Auftragsverarbeitungsvertrag mit dem KI-Anbieter vor', v_st);
    END IF;

    -- Doppelklick und zweiter Lauf: gleicher offener Auftrag wird zurückgegeben
    IF cardinality(v_ids) > 0 THEN
        -- Sperre je Art, Dokument und Formular bis zum Ende der Transaktion: ein gleichzeitiger zweiter Aufruf wartet und sieht danach den ersten Auftrag
        PERFORM pg_advisory_xact_lock(hashtext('immo_ai_enqueue:' || p_kind || ':' || v_ids[1] || ':' || COALESCE(p_form_code, '')));
        SELECT j.id INTO v_dup FROM ai_jobs_immo j
         WHERE j.kind_code = p_kind AND j.document_id = v_ids[1] AND j.status_code IN ('queued', 'running') AND COALESCE(j.form_code, '') = COALESCE(p_form_code, '') LIMIT 1;
        IF v_dup IS NOT NULL THEN RETURN immo_ok(jsonb_build_object('job_id', v_dup, 'duplicate', true)); END IF;
        SELECT * INTO d FROM documents_immo WHERE id = v_ids[1];
    END IF;

    INSERT INTO ai_jobs_immo (kind_code, status_code, assistant, provider_code, document_id, entity_type, entity_id, form_code, form_id, document_type_code, batch_key, priority,
                              params, consent_id, employee_id, queued_at, next_attempt_at, created_by)
    VALUES (p_kind, 'queued', k.default_assistant, v_prov, CASE WHEN cardinality(v_ids) > 0 THEN v_ids[1] END,
            COALESCE(immo_pj_text(v_ctx, 'entity_type'), d.main_entity_type), COALESCE(immo_pj_bigint(v_ctx, 'entity_id'), d.main_entity_id),
            p_form_code, v_form.id, CASE WHEN cardinality(v_ids) > 0 THEN d.document_type_code END, immo_pj_text(v_ctx, 'batch_key'), COALESCE(immo_pj_int(v_ctx, 'priority'), 0),
            v_ctx - 'confirm_extra', (v_st ->> 'consent_id')::integer, immo_current_employee(), now(), now(), immo_current_employee())
    RETURNING id INTO v_id;
    IF cardinality(v_ids) > 1 THEN
        INSERT INTO ai_job_documents_immo (job_id, document_id, sort) SELECT v_id, x.id, x.n::integer FROM unnest(v_ids) WITH ORDINALITY AS x(id, n);
    END IF;
    IF v_confirm THEN
        UPDATE documents_immo SET extra = COALESCE(extra, '{}'::jsonb) || jsonb_build_object('ai_extra_confirmed', 'true', 'ai_extra_confirmed_by', immo_current_employee(), 'ai_extra_confirmed_at', now())
         WHERE id = ANY (v_ids);
    END IF;
    PERFORM pg_notify('immo_ai_job', v_id::text);
    RETURN immo_ok(jsonb_build_object('job_id', v_id, 'duplicate', false, 'status_code', 'queued', 'provider_code', v_prov));
END
$$;

-- Hängende Aufträge (Worker abgestürzt) wieder einreihen oder, nach zu vielen Versuchen, als Fehler abschließen
CREATE OR REPLACE FUNCTION immo_ai_requeue_stale() RETURNS integer LANGUAGE plpgsql AS $$
DECLARE
    v_min integer := COALESCE(immo_setting_num('ai_job_timeout_minutes'), 15)::integer;
    v_max integer := COALESCE(immo_setting_num('ai_job_max_attempts'), 3)::integer;
    v_n integer;
BEGIN
    UPDATE ai_jobs_immo j SET status_code = CASE WHEN j.attempt >= v_max THEN 'error' ELSE 'queued' END, locked_at = NULL, locked_by = NULL,
           next_attempt_at = now(), finished_at = CASE WHEN j.attempt >= v_max THEN now() END,
           error_code = CASE WHEN j.attempt >= v_max THEN 'TIMEOUT' ELSE j.error_code END
     WHERE j.status_code = 'running' AND j.locked_at < now() - make_interval(mins => v_min);
    GET DIAGNOSTICS v_n = ROW_COUNT;
    RETURN v_n;
END
$$;

-- Nächste Aufträge abholen: je Auftrag genau ein Arbeiter (FOR UPDATE SKIP LOCKED in einer Anweisung). Vor der Übergabe wird die Einwilligung
-- erneut geprüft (Widerruf nach dem Einreihen), sonst steht der Auftrag auf awaiting_consent und wird nicht ausgeliefert.
-- Höhere Zahl in priority = dringender.
CREATE OR REPLACE FUNCTION immo_ai_claim(p_worker text, p_limit integer DEFAULT 1) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE
    j ai_jobs_immo%ROWTYPE;
    v_out jsonb := '[]'::jsonb;
    v_st jsonb;
    v_scope text;
    v_owner integer;
    v_n integer := GREATEST(COALESCE(p_limit, 1), 1);
    v_docs jsonb;
BEGIN
    IF p_worker IS NULL OR btrim(p_worker) = '' THEN PERFORM immo_raise('param', 'Der Name des Arbeiters fehlt', jsonb_build_object('field', 'worker')); END IF;
    PERFORM immo_ai_requeue_stale();
    -- Aufträge, die auf eine Einwilligung gewartet haben, werden wieder eingereiht, sobald die Einwilligung (und der Vertrag) vorliegt
    FOR j IN SELECT * FROM ai_jobs_immo WHERE status_code = 'awaiting_consent' ORDER BY id LIMIT 200 LOOP
        SELECT d.owner_id INTO v_owner FROM documents_immo d WHERE d.id = j.document_id;
        v_scope := immo_ai_kind_scope(j.kind_code);
        v_st := immo_ai_consent_status(COALESCE(immo_pj_int(j.params, 'owner_id'), v_owner), v_scope, j.provider_code);
        IF (v_st ->> 'ok')::boolean THEN
            UPDATE ai_jobs_immo SET status_code = 'queued', error_code = NULL, message = NULL, attempt = GREATEST(COALESCE(attempt, 1) - 1, 0), next_attempt_at = now() WHERE id = j.id;
        END IF;
    END LOOP;
    FOR j IN
        WITH c AS (
            SELECT id FROM ai_jobs_immo
             WHERE status_code = 'queued' AND NOT COALESCE(cancel_requested, false) AND COALESCE(next_attempt_at, now()) <= now()
             ORDER BY COALESCE(priority, 0) DESC, queued_at, id
             FOR UPDATE SKIP LOCKED LIMIT v_n)
        UPDATE ai_jobs_immo u SET status_code = 'running', locked_at = now(), locked_by = p_worker, started_at = COALESCE(u.started_at, now()), attempt = COALESCE(u.attempt, 0) + 1
          FROM c WHERE u.id = c.id
        RETURNING u.*
    LOOP
        SELECT d.owner_id INTO v_owner FROM documents_immo d WHERE d.id = j.document_id;
        v_owner := COALESCE(immo_pj_int(j.params, 'owner_id'), v_owner);
        v_scope := immo_ai_kind_scope(j.kind_code);
        v_st := immo_ai_consent_status(v_owner, v_scope, j.provider_code);
        IF NOT (v_st ->> 'ok')::boolean THEN
            UPDATE ai_jobs_immo SET status_code = 'awaiting_consent', locked_at = NULL, locked_by = NULL, error_code = 'CONSENT_MISSING',
                   message = 'Einwilligung oder Auftragsverarbeitung fehlt: ' || (v_st -> 'missing')::text WHERE id = j.id;
            CONTINUE;
        END IF;
        SELECT COALESCE(jsonb_agg(jsonb_build_object('document_id', d.id, 'stored_path', d.stored_path, 'mime_type', d.mime_type, 'page_count', d.page_count, 'document_type_code', d.document_type_code,
                                                     'has_text', d.text_content IS NOT NULL) ORDER BY x.n), '[]'::jsonb)
          INTO v_docs
          FROM (SELECT j.document_id AS id, 0 AS n WHERE j.document_id IS NOT NULL
                UNION ALL SELECT jd.document_id, jd.sort FROM ai_job_documents_immo jd WHERE jd.job_id = j.id AND jd.document_id IS DISTINCT FROM j.document_id) x
          JOIN documents_immo d ON d.id = x.id;
        PERFORM immo_doc_log(x.id::integer, 'ai_transmit', 'ok', 'Auftrag ' || j.id, j.provider_code, j.id, (v_st ->> 'consent_id')::integer)
           FROM (SELECT (e ->> 'document_id')::integer AS id FROM jsonb_array_elements(v_docs) e) x;
        v_out := v_out || jsonb_build_array(jsonb_build_object('job_id', j.id, 'kind_code', j.kind_code, 'provider_code', j.provider_code, 'assistant', j.assistant, 'attempt', j.attempt + 0,
                                                              'documents', v_docs, 'prompt', immo_ai_prompt(j.id), 'schema', immo_ai_schema(j.id), 'consent_id', v_st -> 'consent_id',
                                                              'agreement_id', v_st -> 'agreement_id'));
    END LOOP;
    RETURN immo_ok(jsonb_build_object('jobs', v_out));
END
$$;

-- Gültiges Feldschema des Auftrags: Zeilen aus document_type_fields_immo (Dokumenttyp) oder form_fields_immo (Formular)
CREATE OR REPLACE FUNCTION immo_ai_job_fields(p_job_id bigint) RETURNS TABLE (field_key text, label text, data_type_code text, group_key text, is_repeating boolean, enum_catalog text,
                                                                               enum_values jsonb, measure_unit_code text, ai_hint text, is_required boolean, is_legal_critical boolean,
                                                                               target_table text, target_column text, write_mode_code text, sort integer, type_field_id integer, form_field_id integer)
LANGUAGE plpgsql STABLE AS $$
DECLARE
    j ai_jobs_immo%ROWTYPE;
    v_type text;
BEGIN
    SELECT * INTO j FROM ai_jobs_immo WHERE id = p_job_id;
    IF NOT FOUND THEN PERFORM immo_raise('not_found', 'KI-Auftrag nicht gefunden', jsonb_build_object('job_id', p_job_id)); END IF;
    IF j.kind_code = 'form_fill' AND j.form_id IS NOT NULL THEN
        RETURN QUERY SELECT f.field_key, f.label, f.data_type_code, f.group_key, f.is_repeating, f.enum_catalog, f.enum_values, f.measure_unit_code, f.ai_hint, f.is_required,
                            f.is_legal_critical, f.target_table, f.target_column, NULL::text, f.sort, NULL::integer, f.id
                       FROM form_fields_immo f WHERE f.form_id = j.form_id AND f.is_ai_fillable IS NOT FALSE AND f.valid_from <= CURRENT_DATE AND (f.valid_to IS NULL OR f.valid_to >= CURRENT_DATE)
                      ORDER BY f.sort, f.id;
        RETURN;
    END IF;
    v_type := CASE WHEN j.kind_code = 'meter_photo' THEN 'meter_photo' ELSE COALESCE(j.document_type_code, (SELECT d.document_type_code FROM documents_immo d WHERE d.id = j.document_id)) END;
    RETURN QUERY SELECT f.field_key, f.label, f.data_type_code, f.group_key, f.is_repeating, f.enum_catalog, f.enum_values, f.measure_unit_code, f.ai_hint, f.is_required,
                        f.is_legal_critical, f.target_table, f.target_column, f.write_mode_code, f.sort, f.id, NULL::integer
                   FROM document_type_fields_immo f WHERE f.document_type_code = v_type AND f.valid_from <= CURRENT_DATE AND (f.valid_to IS NULL OR f.valid_to >= CURRENT_DATE)
                  ORDER BY f.sort, f.id;
END
$$;

-- Prompt aus Daten: allgemeine Regeln, dann je Feld Bezeichnung, Datentyp, Hinweis, Einheit und Auswahlwerte
CREATE OR REPLACE FUNCTION immo_ai_prompt(p_job_id bigint) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
DECLARE
    j ai_jobs_immo%ROWTYPE;
    v_rules jsonb := jsonb_build_array(
        'Erfinde nichts: Was nicht im Dokument steht, bleibt null.',
        'Übernimm Zitate wörtlich aus dem Dokument und nenne die Seite.',
        'Gib Zahlen so an, wie sie im Dokument stehen, mit der Einheit aus dem Dokument.',
        'Gib je Wert ein Vertrauen von 0 bis 1 an.',
        'Antworte ausschließlich als JSON nach dem vorgegebenen Schema.');
    v_fields jsonb;
    v_types jsonb;
BEGIN
    SELECT * INTO j FROM ai_jobs_immo WHERE id = p_job_id;
    IF NOT FOUND THEN PERFORM immo_raise('not_found', 'KI-Auftrag nicht gefunden', jsonb_build_object('job_id', p_job_id)); END IF;
    IF j.kind_code = 'building_profile' THEN
        -- Steckbrief eines Hauses aus der freien Beschreibung des Vermieters; die Hausdaten und Kataloge stehen in den Angaben zum Auftrag
        RETURN jsonb_build_object('kind_code', j.kind_code,
            'rules', jsonb_build_array(
                'Erfinde nichts: Was weder in der Beschreibung noch in den Hausdaten steht, lässt du weg oder stellst es als Rückfrage.',
                'Schreibe kurz und in der Sprache eines Vermieters, ohne Fachjargon.',
                'Verwende für cost_type_code nur Codes aus cost_types und für key nur Werte aus allocation_keys der Angaben zum Auftrag.',
                'Halte dich an das deutsche Mietrecht: Heizung und Warmwasser bei zentraler Anlage nach Heizkostenverordnung (in der Regel 70 % Verbrauch, 30 % Wohnfläche), Kosten ohne Angabe nach Wohnfläche (§ 556a BGB).',
                'Antworte ausschließlich als JSON nach dem vorgegebenen Schema.'),
            'instruction', 'Lies die Beschreibung des Hauses (description) und die Hausdaten (building). Gib zurück: text = zwei bis drei Sätze, die das Haus beschreiben; '
                || 'facts = Angaben zum Haus als Liste aus label und value (zum Beispiel Gebäudeversicherung, Haftpflichtversicherung, Schornsteinfeger, Heizungsart, Brennstoff, Warmwasser, Hausmeister, '
                || 'Müllabfuhr, Wasserversorger, Stromanbieter Allgemeinstrom, Baujahr, Besonderheiten; nur was genannt ist); '
                || 'rules = je Kostenart, die in diesem Haus anfällt, wie sie auf die Mieter verteilt wird (cost_type_code, key, text = ein Satz zur Verteilung, reason = warum); '
                || 'questions = höchstens fünf Rückfragen zu Angaben, die für die Nebenkostenabrechnung fehlen.');
    END IF;
    IF j.kind_code = 'classify' THEN
        SELECT COALESCE(jsonb_agg(jsonb_build_object('code', t.code, 'name', t.name, 'hint', t.classification_hint) ORDER BY t.sort, t.code), '[]'::jsonb) INTO v_types
          FROM document_types_immo t WHERE t.active AND t.ai_allowed;
        RETURN jsonb_build_object('kind_code', j.kind_code, 'rules', v_rules, 'document_types', v_types,
                                  'instruction', 'Bestimme den Dokumenttyp aus der Liste und gib den Code mit dem Vertrauen an.');
    END IF;
    SELECT COALESCE(jsonb_agg(jsonb_strip_nulls(jsonb_build_object('key', f.field_key, 'label', f.label, 'type', f.data_type_code, 'group', f.group_key, 'repeating', f.is_repeating,
               'hint', f.ai_hint, 'unit', f.measure_unit_code, 'required', f.is_required,
               'options', COALESCE(f.enum_values, CASE WHEN f.enum_catalog IS NOT NULL AND f.enum_catalog ~ '^[a-z_0-9]+_immo$' AND to_regclass(f.enum_catalog) IS NOT NULL
                    THEN (SELECT jsonb_agg(to_jsonb(x.code)) FROM immo_ai_catalog_codes(f.enum_catalog) x) END))) ORDER BY f.sort), '[]'::jsonb)
      INTO v_fields FROM immo_ai_job_fields(p_job_id) f;
    RETURN jsonb_build_object('kind_code', j.kind_code, 'rules', v_rules, 'fields', v_fields,
                              'instruction', CASE j.kind_code WHEN 'meter_photo' THEN 'Lies alle Zähler im Bild: Zählernummer und je Register Anzeigewert, Einheit und Stichtag.'
                                                              ELSE 'Lies die Felder aus dem Dokument.' END);
END
$$;

-- Codes eines Katalogs (nur Tabellen auf _immo, die eine Spalte code haben)
CREATE OR REPLACE FUNCTION immo_ai_catalog_codes(p_table text) RETURNS TABLE (code text) LANGUAGE plpgsql STABLE AS $$
BEGIN
    IF p_table IS NULL OR p_table !~ '^[a-z_0-9]+_immo$' OR to_regclass(p_table) IS NULL
       OR NOT EXISTS (SELECT 1 FROM information_schema.columns c WHERE c.table_schema = 'public' AND c.table_name = p_table AND c.column_name = 'code') THEN
        RETURN;
    END IF;
    RETURN QUERY EXECUTE format('SELECT t.code::text FROM %I t ORDER BY 1', p_table);
END
$$;

-- JSON-Schema der erwarteten Antwort; der Hash steht später in der Auslesung (schema_hash), damit veraltete Antworten erkennbar sind
CREATE OR REPLACE FUNCTION immo_ai_schema(p_job_id bigint) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
DECLARE
    j ai_jobs_immo%ROWTYPE;
    v_val jsonb := jsonb_build_object('type', 'object', 'required', jsonb_build_array('key', 'value'),
        'properties', jsonb_build_object('key', jsonb_build_object('type', 'string'), 'row', jsonb_build_object('type', jsonb_build_array('integer', 'null')),
            'value', jsonb_build_object('type', jsonb_build_array('string', 'number', 'boolean', 'null')), 'unit', jsonb_build_object('type', jsonb_build_array('string', 'null')),
            'confidence', jsonb_build_object('type', 'number', 'minimum', 0, 'maximum', 1), 'page', jsonb_build_object('type', jsonb_build_array('integer', 'null')),
            'quote', jsonb_build_object('type', jsonb_build_array('string', 'null'))));
    v_keys jsonb;
    v_schema jsonb;
BEGIN
    SELECT * INTO j FROM ai_jobs_immo WHERE id = p_job_id;
    IF NOT FOUND THEN PERFORM immo_raise('not_found', 'KI-Auftrag nicht gefunden', jsonb_build_object('job_id', p_job_id)); END IF;
    SELECT COALESCE(jsonb_agg(f.field_key ORDER BY f.sort), '[]'::jsonb) INTO v_keys FROM immo_ai_job_fields(p_job_id) f;
    v_schema := CASE j.kind_code
        WHEN 'classify' THEN jsonb_build_object('type', 'object', 'required', jsonb_build_array('document_type', 'confidence'),
             'properties', jsonb_build_object('document_type', jsonb_build_object('type', 'string', 'enum', (SELECT COALESCE(jsonb_agg(t.code ORDER BY t.sort, t.code), '[]'::jsonb) FROM document_types_immo t WHERE t.active)),
                                              'confidence', jsonb_build_object('type', 'number')))
        WHEN 'meter_photo' THEN jsonb_build_object('type', 'object', 'required', jsonb_build_array('meters'), 'properties', jsonb_build_object('meters', jsonb_build_object('type', 'array')),
             'field_keys', v_keys)
        WHEN 'building_profile' THEN jsonb_build_object('type', 'object', 'required', jsonb_build_array('text', 'facts', 'rules'),
             'properties', jsonb_build_object('text', jsonb_build_object('type', 'string'),
                 'facts', jsonb_build_object('type', 'array', 'items', jsonb_build_object('type', 'object', 'required', jsonb_build_array('label', 'value'),
                     'properties', jsonb_build_object('label', jsonb_build_object('type', 'string'), 'value', jsonb_build_object('type', 'string')))),
                 'rules', jsonb_build_object('type', 'array', 'items', jsonb_build_object('type', 'object', 'required', jsonb_build_array('cost_type_code', 'key', 'text'),
                     'properties', jsonb_build_object('cost_type_code', jsonb_build_object('type', 'string'), 'key', jsonb_build_object('type', 'string'),
                                                      'text', jsonb_build_object('type', 'string'), 'reason', jsonb_build_object('type', jsonb_build_array('string', 'null'))))),
                 'questions', jsonb_build_object('type', 'array')))
        WHEN 'advice' THEN jsonb_build_object('type', 'object', 'required', jsonb_build_array('text'), 'properties', jsonb_build_object('text', jsonb_build_object('type', 'string')))
        WHEN 'letter_draft' THEN jsonb_build_object('type', 'object', 'required', jsonb_build_array('text'), 'properties', jsonb_build_object('text', jsonb_build_object('type', 'string')))
        WHEN 'summarize' THEN jsonb_build_object('type', 'object', 'required', jsonb_build_array('text'), 'properties', jsonb_build_object('text', jsonb_build_object('type', 'string')))
        WHEN 'transcribe' THEN jsonb_build_object('type', 'object', 'required', jsonb_build_array('text'), 'properties', jsonb_build_object('text', jsonb_build_object('type', 'string')))
        ELSE jsonb_build_object('type', 'object', 'required', jsonb_build_array('fields'),
             'properties', jsonb_build_object('fields', jsonb_build_object('type', 'array', 'items', v_val)), 'field_keys', v_keys) END;
    RETURN v_schema || jsonb_build_object('schema_hash', md5(v_schema::text));
END
$$;

-- Wert nach Datentyp des Feldes prüfen und vereinheitlichen: liefert {value, ok, reason}; unlesbare Werte bleiben als Text, ok = false
CREATE OR REPLACE FUNCTION immo_ai_normalize_value(p_type text, p_value text, p_enum_catalog text DEFAULT NULL, p_enum_values jsonb DEFAULT NULL) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
DECLARE
    v text := NULLIF(btrim(p_value), '');
    n numeric;
    d date;
    v_code text;
BEGIN
    IF v IS NULL THEN RETURN jsonb_build_object('value', NULL, 'ok', true); END IF;
    IF p_type IN ('int', 'duration_months') THEN
        n := immo_parse_number(v);
        IF n IS NULL OR n <> trunc(n) THEN RETURN jsonb_build_object('value', v, 'ok', false, 'reason', 'not_integer'); END IF;
        RETURN jsonb_build_object('value', n::bigint::text, 'ok', true);
    ELSIF p_type IN ('decimal', 'money', 'percent', 'area', 'quantity') THEN
        n := immo_parse_number(regexp_replace(v, '[[:space:]]*(€|EUR|%|m²|m2|qm)[[:space:]]*$', '', 'i'));
        IF n IS NULL THEN RETURN jsonb_build_object('value', v, 'ok', false, 'reason', 'not_number'); END IF;
        RETURN jsonb_build_object('value', n::text, 'ok', true);
    ELSIF p_type = 'date' THEN
        BEGIN
            IF v ~ '^[0-9]{1,2}\.[0-9]{1,2}\.[0-9]{4}$' THEN d := to_date(v, 'DD.MM.YYYY'); ELSIF v ~ '^[0-9]{4}-[0-9]{2}-[0-9]{2}$' THEN d := v::date;
            ELSE RETURN jsonb_build_object('value', v, 'ok', false, 'reason', 'not_date'); END IF;
        EXCEPTION WHEN OTHERS THEN
            RETURN jsonb_build_object('value', v, 'ok', false, 'reason', 'not_date');
        END;
        RETURN jsonb_build_object('value', d::text, 'ok', true);
    ELSIF p_type = 'bool' THEN
        IF lower(v) IN ('true', 'ja', 'yes', '1', 'wahr') THEN RETURN jsonb_build_object('value', 'true', 'ok', true);
        ELSIF lower(v) IN ('false', 'nein', 'no', '0', 'falsch') THEN RETURN jsonb_build_object('value', 'false', 'ok', true); END IF;
        RETURN jsonb_build_object('value', v, 'ok', false, 'reason', 'not_bool');
    ELSIF p_type = 'enum' THEN
        IF p_enum_values IS NOT NULL THEN
            IF jsonb_exists(p_enum_values, v) THEN RETURN jsonb_build_object('value', v, 'ok', true); END IF;
            RETURN jsonb_build_object('value', v, 'ok', false, 'reason', 'not_in_values');
        END IF;
        IF p_enum_catalog IS NOT NULL THEN
            SELECT c.code INTO v_code FROM immo_ai_catalog_codes(p_enum_catalog) c WHERE lower(c.code) = lower(v) LIMIT 1;
            IF v_code IS NOT NULL THEN RETURN jsonb_build_object('value', v_code, 'ok', true); END IF;
            RETURN jsonb_build_object('value', v, 'ok', false, 'reason', 'not_in_catalog');
        END IF;
    END IF;
    RETURN jsonb_build_object('value', v, 'ok', true);
END
$$;

-- Kommt das Zitat im Text des Dokuments vor (auf der genannten Seite, sonst irgendwo)? NULL = nicht prüfbar (kein Text oder kein Zitat)
CREATE OR REPLACE FUNCTION immo_quote_verified(p_document_id integer, p_page integer, p_quote text) RETURNS boolean LANGUAGE plpgsql STABLE AS $$
DECLARE
    v_q text := lower(regexp_replace(btrim(COALESCE(p_quote, '')), '[[:space:]]+', ' ', 'g'));
    v_text text;
BEGIN
    IF v_q = '' OR p_document_id IS NULL THEN RETURN NULL; END IF;
    IF p_page IS NOT NULL THEN
        SELECT lower(regexp_replace(pg.text_content, '[[:space:]]+', ' ', 'g')) INTO v_text FROM document_pages_immo pg WHERE pg.document_id = p_document_id AND pg.page_no = p_page;
        IF v_text IS NOT NULL THEN RETURN position(v_q IN v_text) > 0; END IF;
    END IF;
    SELECT lower(regexp_replace(d.text_content, '[[:space:]]+', ' ', 'g')) INTO v_text FROM documents_immo d WHERE d.id = p_document_id;
    IF v_text IS NULL THEN RETURN NULL; END IF;
    RETURN position(v_q IN v_text) > 0;
END
$$;

-- Einen Vorschlagswert anlegen: Datentyp prüfen, Zitat prüfen, Vertrauen begrenzen, Entscheidung offen (pending)
CREATE OR REPLACE FUNCTION immo_ai_add_field(p_extraction_id bigint, p_proposal_id bigint, p_key text, p_row integer, p_value text, p_unit text, p_confidence numeric,
                                             p_page integer, p_quote text, p_tf record DEFAULT NULL, p_flags jsonb DEFAULT NULL, p_target_table text DEFAULT NULL,
                                             p_target_column text DEFAULT NULL, p_critical boolean DEFAULT NULL, p_data_type text DEFAULT NULL) RETURNS bigint
LANGUAGE plpgsql AS $$
DECLARE
    v_doc integer;
    v_type text := p_data_type;
    v_norm jsonb;
    v_flags jsonb := COALESCE(p_flags, '{}'::jsonb);
    v_id bigint;
    v_tt text := p_target_table;
    v_tc text := p_target_column;
    v_crit boolean := p_critical;
    v_tfid integer;
    v_ffid integer;
    v_enum_cat text;
    v_enum_val jsonb;
    v_unit text;
BEGIN
    SELECT x.document_id INTO v_doc FROM ai_extractions_immo x WHERE x.id = p_extraction_id;
    IF to_jsonb(p_tf) IS NOT NULL THEN
        v_type := COALESCE(v_type, (to_jsonb(p_tf) ->> 'data_type_code'));
        v_tt := COALESCE(v_tt, to_jsonb(p_tf) ->> 'target_table');
        v_tc := COALESCE(v_tc, to_jsonb(p_tf) ->> 'target_column');
        v_crit := COALESCE(v_crit, (to_jsonb(p_tf) ->> 'is_legal_critical')::boolean);
        v_tfid := (to_jsonb(p_tf) ->> 'type_field_id')::integer;
        v_ffid := (to_jsonb(p_tf) ->> 'form_field_id')::integer;
        v_enum_cat := to_jsonb(p_tf) ->> 'enum_catalog';
        v_enum_val := to_jsonb(p_tf) -> 'enum_values';
        v_unit := to_jsonb(p_tf) ->> 'measure_unit_code';
    END IF;
    v_norm := immo_ai_normalize_value(v_type, p_value, v_enum_cat, v_enum_val);
    IF NOT (v_norm ->> 'ok')::boolean THEN v_flags := v_flags || jsonb_build_object('invalid', v_norm ->> 'reason'); END IF;
    INSERT INTO ai_extraction_fields_immo (extraction_id, proposal_id, type_field_id, form_field_id, field_key, row_no, data_type_code, value_text, raw_text, raw_unit, measure_unit_code,
            confidence, source_page, source_quote, quote_verified, is_legal_critical, decision_code, target_table, target_column, apply_state_code, flags)
    VALUES (p_extraction_id, p_proposal_id, v_tfid, v_ffid, p_key, p_row, v_type, v_norm ->> 'value', p_value, p_unit,
            (SELECT m.code FROM measure_units_immo m WHERE lower(m.code) = lower(COALESCE(p_unit, '')) OR lower(m.symbol) = lower(COALESCE(p_unit, '')) LIMIT 1),
            CASE WHEN p_confidence IS NULL THEN NULL WHEN p_confidence > 1 AND p_confidence <= 100 THEN p_confidence / 100 ELSE LEAST(GREATEST(p_confidence, 0), 1) END, p_page, p_quote, immo_quote_verified(v_doc, p_page, p_quote),
            COALESCE(v_crit, false), CASE WHEN COALESCE((v_flags ->> 'fixed')::boolean, false) THEN 'accepted' ELSE 'pending' END, v_tt, v_tc,
            CASE WHEN v_tt IS NULL THEN 'none' ELSE 'proposed' END, NULLIF(v_flags, '{}'::jsonb))
    RETURNING id INTO v_id;
    RETURN v_id;
END
$$;

-- Vorschlagsgruppe anlegen oder finden (je Zieltabelle, Gruppe und Zeile eine Gruppe)
CREATE OR REPLACE FUNCTION immo_ai_proposal(p_extraction_id bigint, p_key text, p_target_table text, p_write_mode text, p_label text DEFAULT NULL, p_existing_id bigint DEFAULT NULL,
                                            p_match_confidence numeric DEFAULT NULL, p_match_reason text DEFAULT NULL, p_entity_type text DEFAULT NULL) RETURNS bigint LANGUAGE plpgsql AS $$
DECLARE
    v_id bigint;
BEGIN
    SELECT id INTO v_id FROM ai_extraction_proposals_immo WHERE extraction_id = p_extraction_id AND proposal_key = p_key;
    IF v_id IS NOT NULL THEN RETURN v_id; END IF;
    INSERT INTO ai_extraction_proposals_immo (extraction_id, proposal_key, entity_type, target_table, write_mode_code, existing_id, match_confidence, match_reason, label, decision_code, sort)
    VALUES (p_extraction_id, p_key, p_entity_type, p_target_table, p_write_mode, p_existing_id, p_match_confidence, p_match_reason, p_label, 'pending',
            (SELECT count(*) + 1 FROM ai_extraction_proposals_immo WHERE extraction_id = p_extraction_id))
    RETURNING id INTO v_id;
    RETURN v_id;
END
$$;

-- Ergebnis eines Auftrags speichern: immer als Vorschlag (proposed), strikt getrennt von den Fachdaten. Strukturfehler lösen IMMO_AI_RESPONSE_INVALID aus
-- (der Aufrufer schließt den Auftrag als Fehler ab, nie Teilübernahme).
CREATE OR REPLACE FUNCTION immo_ai_store_result(p_job_id bigint, p_response jsonb, p_usage jsonb DEFAULT NULL) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE
    j ai_jobs_immo%ROWTYPE;
    d documents_immo%ROWTYPE;
    v_ext bigint;
    v_type text;
    v_schema_hash text;
    f jsonb;
    tf record;
    v_prop bigint;
    v_key text;
    v_row integer;
    v_conf numeric;
    v_n integer := 0;
    v_ignored integer := 0;
    v_noq integer := 0;
    v_cls text;
    v_ccf numeric;
    v_m jsonb;
    v_r jsonb;
    v_mi integer := 0;
    v_ri integer;
    v_mode text;
    v_tt text;
    v_pkey text;
    v_ex bigint;
    v_exs jsonb;
BEGIN
    SELECT * INTO j FROM ai_jobs_immo WHERE id = p_job_id FOR UPDATE;
    IF NOT FOUND THEN PERFORM immo_raise('not_found', 'KI-Auftrag nicht gefunden', jsonb_build_object('job_id', p_job_id)); END IF;
    IF j.status_code NOT IN ('running', 'queued') THEN PERFORM immo_raise('ai_job_state', 'Der Auftrag nimmt kein Ergebnis mehr an', jsonb_build_object('job_id', p_job_id, 'status_code', j.status_code)); END IF;
    IF p_response IS NULL OR jsonb_typeof(p_response) <> 'object' THEN
        PERFORM immo_raise('ai_response_invalid', 'Die Antwort der KI war nicht verwertbar; bitte noch einmal versuchen', jsonb_build_object('job_id', p_job_id));
    END IF;
    IF j.document_id IS NOT NULL THEN SELECT * INTO d FROM documents_immo WHERE id = j.document_id; END IF;
    v_schema_hash := immo_ai_schema(p_job_id) ->> 'schema_hash';
    v_type := COALESCE(j.document_type_code, d.document_type_code);
    v_exs := COALESCE(j.params -> 'existing', '{}'::jsonb);

    IF j.kind_code = 'classify' THEN
        v_cls := immo_pj_text(p_response, 'document_type');
        v_ccf := immo_parse_number(p_response ->> 'confidence');
        IF v_cls IS NULL OR NOT EXISTS (SELECT 1 FROM document_types_immo WHERE code = v_cls AND active) THEN
            PERFORM immo_raise('ai_response_invalid', 'Die KI hat eine Dokumentart erkannt, die es hier nicht gibt; bitte die Art von Hand wählen', jsonb_build_object('document_type', v_cls));
        END IF;
        INSERT INTO ai_extractions_immo (job_id, document_id, document_type_code, kind_code, status_code, schema_hash, classification, overall_confidence, raw_response, model, created_by)
        VALUES (p_job_id, j.document_id, v_cls, j.kind_code, 'proposed', v_schema_hash, jsonb_build_object('document_type', v_cls, 'confidence', v_ccf), v_ccf, p_response,
                p_usage ->> 'model', j.employee_id) RETURNING id INTO v_ext;
        -- Klassifikation ändert nie einen bestätigten Typ: nur bei unbestimmtem Typ (other) und als Vorschlag mit Vertrauen vermerkt
        UPDATE documents_immo SET classification_confidence = v_ccf, classified_by_ai = true,
               document_type_code = CASE WHEN document_type_code = 'other' THEN v_cls ELSE document_type_code END,
               status_code = CASE WHEN status_code = 'uploaded' THEN 'classified' ELSE status_code END
         WHERE id = j.document_id;
        v_n := 1;
    ELSE
        INSERT INTO ai_extractions_immo (job_id, document_id, document_type_code, kind_code, status_code, schema_hash, raw_response, model, form_code, form_id, created_by)
        VALUES (p_job_id, j.document_id, v_type, j.kind_code, 'proposed', v_schema_hash, p_response, p_usage ->> 'model', j.form_code, j.form_id, j.employee_id) RETURNING id INTO v_ext;

        IF j.kind_code IN ('extract', 'e_invoice_parse', 'form_fill') THEN
            IF jsonb_typeof(p_response -> 'fields') IS DISTINCT FROM 'array' THEN
                PERFORM immo_raise('ai_response_invalid', 'Die Antwort der KI war nicht verwertbar (keine Felder erkannt); bitte noch einmal versuchen', jsonb_build_object('job_id', p_job_id));
            END IF;
            FOR f IN SELECT value FROM jsonb_array_elements(p_response -> 'fields') LOOP
                IF jsonb_typeof(f) <> 'object' THEN PERFORM immo_raise('ai_response_invalid', 'Die Antwort der KI war nicht verwertbar (ein Feld ist unlesbar); bitte noch einmal versuchen'); END IF;
                v_key := immo_pj_text(f, 'key');
                SELECT * INTO tf FROM immo_ai_job_fields(p_job_id) x WHERE x.field_key = v_key LIMIT 1;
                IF NOT FOUND THEN v_ignored := v_ignored + 1; CONTINUE; END IF;
                v_row := COALESCE(immo_pj_int(f, 'row'), 1);
                v_conf := immo_parse_number(f ->> 'confidence');
                v_tt := tf.target_table;
                v_mode := COALESCE(tf.write_mode_code, CASE WHEN v_tt IS NULL THEN 'suggest_only' ELSE 'update' END);
                v_pkey := COALESCE(v_tt, '_none') || ':' || COALESCE(tf.group_key, '_root') || '#' || CASE WHEN COALESCE(tf.is_repeating, false) THEN v_row ELSE 1 END;
                v_ex := CASE WHEN v_tt IS NOT NULL THEN (v_exs ->> v_tt)::bigint END;
                v_prop := immo_ai_proposal(v_ext, v_pkey, v_tt, v_mode, COALESCE(tf.group_key, tf.label), v_ex);
                PERFORM immo_ai_add_field(v_ext, v_prop, v_key, v_row, f ->> 'value', f ->> 'unit', v_conf, immo_pj_int(f, 'page'), f ->> 'quote', tf);
                v_n := v_n + 1;
            END LOOP;
            SELECT count(*) INTO v_noq FROM ai_extraction_fields_immo WHERE extraction_id = v_ext AND quote_verified IS FALSE;
        ELSIF j.kind_code = 'meter_photo' THEN
            IF jsonb_typeof(p_response -> 'meters') IS DISTINCT FROM 'array' THEN
                PERFORM immo_raise('ai_response_invalid', 'Die Antwort der KI war nicht verwertbar (keine Zähler erkannt); bitte noch einmal versuchen', jsonb_build_object('job_id', p_job_id));
            END IF;
            FOR v_m IN SELECT value FROM jsonb_array_elements(p_response -> 'meters') LOOP
                IF jsonb_typeof(v_m) <> 'object' THEN PERFORM immo_raise('ai_response_invalid', 'Die Antwort der KI war nicht verwertbar (ein Zähler ist unlesbar); bitte noch einmal versuchen'); END IF;
                v_mi := v_mi + 1;
                v_conf := immo_parse_number(v_m ->> 'confidence');
                v_prop := immo_ai_proposal(v_ext, 'meter#' || v_mi, 'reading_proposals_immo', 'handover', immo_pj_text(v_m, 'meter_number'));
                PERFORM immo_ai_add_field(v_ext, v_prop, 'meter_number', 1, v_m ->> 'meter_number', NULL, v_conf, immo_pj_int(v_m, 'page'), v_m ->> 'quote', NULL, NULL,
                                          'meter_devices_immo', 'serial_no', false, 'text');
                IF immo_pj_text(v_m, 'meter_kind') IS NOT NULL THEN
                    PERFORM immo_ai_add_field(v_ext, v_prop, 'meter_kind', 1, v_m ->> 'meter_kind', NULL, v_conf, NULL, NULL, NULL, NULL, NULL, NULL, false, 'text');
                END IF;
                IF immo_pj_text(v_m, 'manufacturer_model') IS NOT NULL THEN
                    PERFORM immo_ai_add_field(v_ext, v_prop, 'manufacturer_model', 1, v_m ->> 'manufacturer_model', NULL, v_conf, NULL, NULL, NULL, NULL, NULL, NULL, false, 'text');
                END IF;
                IF immo_pj_text(v_m, 'calibration_year') IS NOT NULL THEN
                    PERFORM immo_ai_add_field(v_ext, v_prop, 'calibration_year', 1, v_m ->> 'calibration_year', NULL, v_conf, NULL, NULL, NULL, NULL, NULL, NULL, false, 'int');
                END IF;
                IF immo_pj_text(v_m, 'captured_at') IS NOT NULL THEN
                    PERFORM immo_ai_add_field(v_ext, v_prop, 'captured_at', 1, v_m ->> 'captured_at', NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, false, 'date');
                END IF;
                IF immo_pj_text(v_m, 'error_code') IS NOT NULL THEN
                    PERFORM immo_ai_add_field(v_ext, v_prop, 'error_code', 1, v_m ->> 'error_code', NULL, v_conf, NULL, NULL, NULL, NULL, NULL, NULL, false, 'text');
                END IF;
                v_ri := 0;
                IF v_m -> 'registers' IS NOT NULL AND jsonb_typeof(v_m -> 'registers') <> 'array' THEN PERFORM immo_raise('ai_response_invalid', 'Die Antwort der KI war nicht verwertbar (Zählwerke unlesbar); bitte noch einmal versuchen'); END IF;
                FOR v_r IN SELECT value FROM jsonb_array_elements(COALESCE(v_m -> 'registers', '[]'::jsonb)) LOOP
                    v_ri := v_ri + 1;
                    v_conf := COALESCE(immo_parse_number(v_r ->> 'confidence'), immo_parse_number(v_m ->> 'confidence'));
                    PERFORM immo_ai_add_field(v_ext, v_prop, 'register_code', v_ri, v_r ->> 'code', NULL, v_conf, NULL, NULL, NULL, NULL, NULL, NULL, false, 'text');
                    PERFORM immo_ai_add_field(v_ext, v_prop, 'register_value', v_ri, v_r ->> 'value', v_r ->> 'unit', v_conf, immo_pj_int(v_m, 'page'), COALESCE(v_r ->> 'quote', v_m ->> 'quote'),
                                              NULL, jsonb_build_object('decimals', v_r ->> 'decimals'), 'reading_proposal_values_immo', 'raw_value', true, 'decimal');
                    IF immo_pj_text(v_r, 'snapshot_date') IS NOT NULL THEN
                        PERFORM immo_ai_add_field(v_ext, v_prop, 'register_snapshot_date', v_ri, v_r ->> 'snapshot_date', NULL, v_conf, NULL, NULL, NULL, NULL, NULL, NULL, false, 'date');
                    END IF;
                    v_n := v_n + 1;
                END LOOP;
            END LOOP;
            SELECT count(*) INTO v_noq FROM ai_extraction_fields_immo WHERE extraction_id = v_ext AND quote_verified IS FALSE;
            PERFORM immo_meter_photo_proposals(v_ext);
        ELSE
            -- Textergebnisse (Beratung, Entwurf, Zusammenfassung): nur als Vorschlagstext in der Auslesung, nie in Fachdaten
            IF immo_pj_text(p_response, 'text') IS NULL THEN PERFORM immo_raise('ai_response_invalid', 'Die Antwort der KI war leer; bitte noch einmal versuchen', jsonb_build_object('job_id', p_job_id)); END IF;
            v_n := 1;
        END IF;
        UPDATE ai_extractions_immo SET overall_confidence = (SELECT round(avg(confidence), 3) FROM ai_extraction_fields_immo WHERE extraction_id = v_ext AND confidence IS NOT NULL) WHERE id = v_ext;
        IF j.document_id IS NOT NULL AND j.kind_code IN ('extract', 'meter_photo', 'e_invoice_parse', 'form_fill') THEN
            UPDATE documents_immo SET status_code = 'extracted' WHERE id = j.document_id AND status_code IN ('uploaded', 'classified', 'extracting');
        END IF;
    END IF;
    PERFORM immo_doc_log(j.document_id, 'extract', 'ok', 'Auftrag ' || p_job_id, j.provider_code, p_job_id, j.consent_id) WHERE j.document_id IS NOT NULL;
    RETURN immo_ok(jsonb_build_object('extraction_id', v_ext, 'values', v_n, 'ignored', v_ignored, 'quote_not_found', v_noq, 'schema_hash', v_schema_hash));
END
$$;

-- Ergebnis des Anbieters zurückgeben und den Auftrag abschließen.
-- p_result: {"ok": true, "response": {...}} oder {"ok": false, "error_code": "...", "message": "...", "retry": true}.
-- p_usage: model, input_tokens, output_tokens, cache_read_tokens, cache_write_tokens, stop_reason, request_id, duration_ms, pages_sent, bytes_sent, request_hash.
-- Das Aufrufprotokoll enthält nur Hash und Metadaten, nie Klartext. Fehler mit retry = true werden mit Wartezeit (next_attempt_at) wiederholt.
CREATE OR REPLACE FUNCTION immo_ai_finish(p_job_id bigint, p_result jsonb, p_usage jsonb DEFAULT NULL) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE
    j ai_jobs_immo%ROWTYPE;
    v_max integer := COALESCE(immo_setting_num('ai_job_max_attempts'), 3)::integer;
    v_wait integer := COALESCE(immo_setting_num('ai_job_retry_minutes'), 5)::integer;
    v_ok boolean;
    v_store jsonb;
    v_status text;
    v_err text;
    v_call_status text;
    v_price integer;
    v_cost numeric;
    v_model text := p_usage ->> 'model';
    v_scope text;
BEGIN
    SELECT * INTO j FROM ai_jobs_immo WHERE id = p_job_id FOR UPDATE;
    IF NOT FOUND THEN PERFORM immo_raise('not_found', 'KI-Auftrag nicht gefunden', jsonb_build_object('job_id', p_job_id)); END IF;
    IF j.status_code <> 'running' THEN PERFORM immo_raise('ai_job_state', 'Der Auftrag läuft nicht', jsonb_build_object('job_id', p_job_id, 'status_code', j.status_code)); END IF;
    v_ok := immo_pj_bool(p_result, 'ok', false);
    IF v_ok THEN
        BEGIN
            v_store := immo_ai_store_result(p_job_id, p_result -> 'response', p_usage);
            v_status := 'done';
        EXCEPTION WHEN OTHERS THEN
            -- Strukturfehler: Auftrag als Fehler, keine Teilübernahme (der Teilblock wurde zurückgerollt)
            v_ok := false;
            v_err := CASE WHEN SQLERRM LIKE 'IMMO_%' THEN substr(SQLERRM, 1, 60) ELSE 'RESPONSE_INVALID' END;
            v_status := 'error';
            v_store := jsonb_build_object('error', SQLERRM);
        END;
    ELSE
        v_err := COALESCE(NULLIF(p_result ->> 'error_code', ''), 'PROVIDER_ERROR');
        IF immo_pj_bool(p_result, 'retry', false) AND j.attempt < v_max THEN
            v_status := 'queued';
        ELSE
            v_status := 'error';
        END IF;
    END IF;
    v_call_status := CASE WHEN v_ok THEN COALESCE(NULLIF(CASE WHEN p_usage ->> 'stop_reason' = 'max_tokens' THEN 'truncated' END, ''), 'ok') WHEN v_err LIKE '%REFUS%' THEN 'refused' ELSE 'error' END;
    IF v_model IS NOT NULL THEN
        SELECT p.id INTO v_price FROM ai_model_prices_immo p WHERE p.model = v_model AND p.valid_from <= CURRENT_DATE AND (p.valid_to IS NULL OR p.valid_to >= CURRENT_DATE) ORDER BY p.valid_from DESC LIMIT 1;
    END IF;
    IF v_price IS NOT NULL THEN
        SELECT round((COALESCE(immo_parse_number(p_usage ->> 'input_tokens'), 0) * p.input_per_mtok + COALESCE(immo_parse_number(p_usage ->> 'output_tokens'), 0) * p.output_per_mtok) / 1000000, 6)
          INTO v_cost FROM ai_model_prices_immo p WHERE p.id = v_price;
    END IF;
    v_scope := immo_ai_kind_scope(j.kind_code);
    INSERT INTO ai_call_logs_immo (employee_id, assistant, provider_code, model, purpose_code, job_id, document_id, entity_type, entity_id, request_hash, pages_sent, bytes_sent, input_tokens,
            output_tokens, cache_read_tokens, cache_write_tokens, price_id, cost_estimate, stop_reason, status, error_code, request_id, duration_ms, consent_id, document_type_code,
            contains_personal_data, consent_scope_code, agreement_id)
    VALUES (j.employee_id, j.assistant, j.provider_code, v_model, j.kind_code, j.id, j.document_id, j.entity_type, j.entity_id, p_usage ->> 'request_hash',
            immo_parse_number(p_usage ->> 'pages_sent')::integer, immo_parse_number(p_usage ->> 'bytes_sent')::bigint, immo_parse_number(p_usage ->> 'input_tokens')::integer, immo_parse_number(p_usage ->> 'output_tokens')::integer,
            immo_parse_number(p_usage ->> 'cache_read_tokens')::integer, immo_parse_number(p_usage ->> 'cache_write_tokens')::integer, v_price, v_cost, p_usage ->> 'stop_reason', v_call_status, v_err,
            p_usage ->> 'request_id', immo_parse_number(p_usage ->> 'duration_ms')::integer, j.consent_id, j.document_type_code,
            COALESCE((SELECT d.contains_personal_data FROM documents_immo d WHERE d.id = j.document_id), true), v_scope,
            (SELECT (immo_ai_consent_status((SELECT d.owner_id FROM documents_immo d WHERE d.id = j.document_id), v_scope, j.provider_code) ->> 'agreement_id')::integer));
    UPDATE ai_jobs_immo SET status_code = v_status, locked_at = NULL, locked_by = NULL, error_code = v_err, message = COALESCE(p_result ->> 'message', message),
           finished_at = CASE WHEN v_status IN ('done', 'error') THEN now() END,
           next_attempt_at = CASE WHEN v_status = 'queued' THEN now() + make_interval(mins => v_wait * GREATEST(j.attempt, 1)) END
     WHERE id = p_job_id;
    PERFORM pg_notify('immo_ai_job', p_job_id::text);
    RETURN immo_ok(jsonb_build_object('job_id', p_job_id, 'status_code', v_status, 'error_code', v_err, 'result', v_store));
END
$$;

-- Auftrag abfragen (Zustand, Fortschritt, zugehörige Auslesung)
CREATE OR REPLACE FUNCTION immo_ai_job_get(p_job_id bigint) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
DECLARE
    v jsonb;
BEGIN
    SELECT to_jsonb(j) - 'params' || jsonb_build_object('extraction_id', (SELECT x.id FROM ai_extractions_immo x WHERE x.job_id = j.id ORDER BY x.id DESC LIMIT 1))
      INTO v FROM ai_jobs_immo j WHERE j.id = p_job_id;
    IF v IS NULL THEN PERFORM immo_raise('not_found', 'KI-Auftrag nicht gefunden', jsonb_build_object('job_id', p_job_id)); END IF;
    RETURN immo_ok(jsonb_build_object('job', v));
END
$$;

-- Auslesung mit Gruppen und Feldern für den Bestätigungsschirm: Vorschlag, Bestand, Abweichung, Vertrauen, Zitat
CREATE OR REPLACE FUNCTION immo_extraction_get(p_extraction_id bigint) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
DECLARE
    x ai_extractions_immo%ROWTYPE;
BEGIN
    SELECT * INTO x FROM ai_extractions_immo WHERE id = p_extraction_id;
    IF NOT FOUND THEN PERFORM immo_raise('not_found', 'Auslesung nicht gefunden', jsonb_build_object('extraction_id', p_extraction_id)); END IF;
    RETURN immo_ok(jsonb_build_object('extraction', to_jsonb(x) - 'raw_response',
        'proposals', COALESCE((SELECT jsonb_agg(to_jsonb(p) || jsonb_build_object('fields',
                COALESCE((SELECT jsonb_agg(to_jsonb(f) - 'value_json' ORDER BY f.row_no, f.id) FROM ai_extraction_fields_immo f WHERE f.proposal_id = p.id AND NOT COALESCE((f.flags ->> 'fixed')::boolean, false)), '[]'::jsonb))
                ORDER BY p.sort, p.id) FROM ai_extraction_proposals_immo p WHERE p.extraction_id = x.id), '[]'::jsonb)));
END
$$;

COMMENT ON FUNCTION immo_ai_default_provider() IS 'Standardanbieter der KI: der erste aktive Eintrag in ai_providers_immo nach Reihenfolge';
COMMENT ON FUNCTION immo_ai_consent_status(integer, text, text, date) IS 'Lage der KI-Einwilligung: Schalter, Einwilligung, Auftragsverarbeitungsvertrag (bei externen Anbietern); missing nennt die fehlenden Voraussetzungen';
COMMENT ON FUNCTION immo_ai_consent_ok(integer, text, text) IS 'Wahr, wenn Dokumente an den KI-Anbieter übermittelt werden dürfen (Schalter, Einwilligung, Vertrag)';
COMMENT ON FUNCTION immo_ai_consent_get(integer, text, text) IS 'Liefert Einwilligungstext, laufende Einwilligungen und die Lage für einen Eigentümer und Geltungsbereich';
COMMENT ON FUNCTION immo_ai_consent_accept(integer, text, boolean, text) IS 'Erteilt die Einwilligung mit dem gültigen Text des Geltungsbereichs; eine laufende gleiche Einwilligung wird nicht verdoppelt';
COMMENT ON FUNCTION immo_ai_consent_revoke(integer, text) IS 'Widerruft eine Einwilligung mit sofortiger Wirkung; eingereihte Aufträge werden beim Abholen blockiert';
COMMENT ON FUNCTION immo_ai_agreement_save(jsonb) IS 'Trägt den Auftragsverarbeitungsvertrag mit einem KI-Anbieter ein oder beendet ihn (Nachweis nach Art. 28 DSGVO)';
COMMENT ON FUNCTION immo_ai_enqueue(text, integer[], jsonb, text) IS 'Reiht einen KI-Auftrag ein, nur mit Schalter, Dokumenttyp-Freigabe, Einwilligung und Auftragsverarbeitung (bei externem Anbieter); sonst Fehler und kein Auftrag';
COMMENT ON FUNCTION immo_ai_requeue_stale() IS 'Reiht hängende Aufträge (Arbeiter abgestürzt) wieder ein oder schließt sie nach zu vielen Versuchen als Fehler ab';
COMMENT ON FUNCTION immo_ai_claim(text, integer) IS 'Holt die nächsten Aufträge für einen Arbeiter ab (FOR UPDATE SKIP LOCKED), prüft die Einwilligung erneut und liefert Prompt, Schema und Dokumente';
COMMENT ON FUNCTION immo_ai_job_fields(bigint) IS 'Gültiges Feldschema eines Auftrags aus document_type_fields_immo oder form_fields_immo';
COMMENT ON FUNCTION immo_ai_prompt(bigint) IS 'Baut den Prompt eines Auftrags aus den Feldzeilen (Daten): allgemeine Regeln, je Feld Bezeichnung, Typ, Hinweis, Einheit, Auswahlwerte';
COMMENT ON FUNCTION immo_ai_catalog_codes(text) IS 'Codes eines Katalogs (nur Tabellen auf _immo mit Spalte code)';
COMMENT ON FUNCTION immo_ai_schema(bigint) IS 'JSON-Schema der erwarteten Antwort eines Auftrags mit Schema-Hash';
COMMENT ON FUNCTION immo_ai_normalize_value(text, text, text, jsonb) IS 'Prüft und vereinheitlicht einen Wert nach Datentyp des Feldes (Zahl, Datum, Wahrheitswert, Auswahl); liefert value, ok, reason';
COMMENT ON FUNCTION immo_quote_verified(integer, integer, text) IS 'Prüft, ob ein Zitat im Seitentext oder Text des Dokuments vorkommt; NULL = nicht prüfbar';
COMMENT ON FUNCTION immo_ai_add_field(bigint, bigint, text, integer, text, text, numeric, integer, text, record, jsonb, text, text, boolean, text) IS 'Legt einen Vorschlagswert mit Datentypprüfung, Zitatprüfung und offener Entscheidung an';
COMMENT ON FUNCTION immo_ai_proposal(bigint, text, text, text, text, bigint, numeric, text, text) IS 'Legt eine Vorschlagsgruppe an oder findet sie (je Zieltabelle, Gruppe und Zeile eine Gruppe)';
COMMENT ON FUNCTION immo_ai_store_result(bigint, jsonb, jsonb) IS 'Speichert das Ergebnis eines KI-Auftrags als Vorschlag (Auslesung, Gruppen, Felder mit Zitat und Vertrauen), nie in Fachtabellen; Strukturfehler = IMMO_AI_RESPONSE_INVALID';
COMMENT ON FUNCTION immo_ai_finish(bigint, jsonb, jsonb) IS 'Schließt einen Auftrag mit dem Ergebnis des Anbieters ab: speichert den Vorschlag, schreibt das Aufrufprotokoll ohne Klartext, plant Wiederholungen mit next_attempt_at';
COMMENT ON FUNCTION immo_ai_job_get(bigint) IS 'Zustand eines KI-Auftrags mit zugehöriger Auslesung';
COMMENT ON FUNCTION immo_extraction_get(bigint) IS 'Auslesung mit Gruppen und Feldern für den Bestätigungsschirm';
