-- ============================================================================
-- Paket 6f: Regelfunktionen der Gruppen AI, DOC, LET/LETTER, DISPATCH/DELIVERY und CLARIFICATION (Bereich 40)
-- Jede Funktion: immo_rule_<name>(p_id bigint, p_ctx jsonb) liefert eine jsonb-Liste von Befunden {message, details, fingerprint_parts, ...}.
-- p_id ist die Id der Sache, auf die die Regel zielt (Auslesung, Dokument, Schreiben, Versand, Klärungspunkt). Leere Liste = in Ordnung.
-- ============================================================================

-- Lage einer Auslesung für die KI-Regeln: Anbieter, Geltungsbereich der Einwilligung, Eigentümer, Dokumenttyp, Stichtag
CREATE OR REPLACE FUNCTION immo_ai_extraction_ctx(p_id bigint) RETURNS jsonb LANGUAGE sql STABLE AS $$
    SELECT jsonb_build_object('extraction_id', e.id, 'provider_code', j.provider_code, 'is_external', COALESCE(pv.is_external, false), 'kind_code', COALESCE(j.kind_code, e.kind_code),
              'scope', immo_ai_kind_scope(COALESCE(j.kind_code, e.kind_code)), 'owner_id', d.owner_id, 'on', e.created_at::date, 'document_id', e.document_id,
              'document_type_code', COALESCE(e.document_type_code, d.document_type_code), 'doc_ai_allowed', d.ai_allowed, 'type_ai_allowed', t.ai_allowed)
      FROM ai_extractions_immo e LEFT JOIN ai_jobs_immo j ON j.id = e.job_id LEFT JOIN ai_providers_immo pv ON pv.code = j.provider_code
      LEFT JOIN ai_job_kinds_immo k ON k.code = COALESCE(j.kind_code, e.kind_code) LEFT JOIN documents_immo d ON d.id = e.document_id
      LEFT JOIN document_types_immo t ON t.code = COALESCE(e.document_type_code, d.document_type_code)
     WHERE e.id = p_id
$$;

CREATE OR REPLACE FUNCTION immo_rule_ai_consent_missing(p_id bigint, p_ctx jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
DECLARE
    x jsonb := immo_ai_extraction_ctx(p_id);
    s jsonb;
BEGIN
    IF x IS NULL OR NOT COALESCE((x ->> 'is_external')::boolean, false) THEN RETURN '[]'::jsonb; END IF;
    s := immo_ai_consent_status((x ->> 'owner_id')::integer, x ->> 'scope', x ->> 'provider_code', (x ->> 'on')::date);
    IF NOT jsonb_exists(s -> 'missing', 'AI-CONSENT-MISSING') THEN RETURN '[]'::jsonb; END IF;
    RETURN jsonb_build_array(jsonb_build_object('message', 'Für den externen KI-Anbieter liegt keine gültige Einwilligung vor, die Auslesung stammt aber von ihm', 'details', x, 'fingerprint_parts', 'consent'));
END
$$;

CREATE OR REPLACE FUNCTION immo_rule_ai_agreement_missing(p_id bigint, p_ctx jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
DECLARE
    x jsonb := immo_ai_extraction_ctx(p_id);
    s jsonb;
BEGIN
    IF x IS NULL OR NOT COALESCE((x ->> 'is_external')::boolean, false) THEN RETURN '[]'::jsonb; END IF;
    s := immo_ai_consent_status((x ->> 'owner_id')::integer, x ->> 'scope', x ->> 'provider_code', (x ->> 'on')::date);
    IF NOT jsonb_exists(s -> 'missing', 'AI-AGREEMENT-MISSING') THEN RETURN '[]'::jsonb; END IF;
    RETURN jsonb_build_array(jsonb_build_object('message', 'Für den externen KI-Anbieter fehlt der Auftragsverarbeitungsvertrag (Art. 28 DSGVO)', 'details', x, 'fingerprint_parts', 'agreement'));
END
$$;

CREATE OR REPLACE FUNCTION immo_rule_ai_personal_data_type_blocked(p_id bigint, p_ctx jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
DECLARE
    x jsonb := immo_ai_extraction_ctx(p_id);
BEGIN
    IF x IS NULL OR NOT COALESCE((x ->> 'is_external')::boolean, false) THEN RETURN '[]'::jsonb; END IF;
    IF COALESCE((x ->> 'type_ai_allowed')::boolean, true) AND COALESCE((x ->> 'doc_ai_allowed')::boolean, true) THEN RETURN '[]'::jsonb; END IF;
    RETURN jsonb_build_array(jsonb_build_object('message', 'Der Dokumenttyp ist für die KI gesperrt (sensible Personendaten), wurde aber an einen externen Anbieter gegeben',
                                                'details', x, 'fingerprint_parts', 'type_blocked'));
END
$$;

CREATE OR REPLACE FUNCTION immo_rule_ai_legal_field_auto_accepted(p_id bigint, p_ctx jsonb) RETURNS jsonb LANGUAGE sql STABLE AS $$
    SELECT COALESCE(jsonb_agg(jsonb_build_object('message', format('Das rechtskritische Feld %s wurde ohne ausdrückliche Bestätigung übernommen', f.field_key),
                                                 'details', jsonb_build_object('field_id', f.id, 'field_key', f.field_key, 'decision_code', f.decision_code), 'fingerprint_parts', f.id::text)), '[]'::jsonb)
      FROM ai_extraction_fields_immo f
     WHERE f.extraction_id = p_id AND COALESCE(f.is_legal_critical, false) AND f.decision_code IN ('accepted', 'edited') AND f.decided_by IS NULL
$$;

CREATE OR REPLACE FUNCTION immo_rule_ai_quote_not_found(p_id bigint, p_ctx jsonb) RETURNS jsonb LANGUAGE sql STABLE AS $$
    SELECT COALESCE(jsonb_agg(jsonb_build_object('message', format('Das Zitat zum Feld %s steht nicht im Dokumenttext: Wert vor der Übernahme prüfen', f.field_key),
                                                 'details', jsonb_build_object('field_id', f.id, 'field_key', f.field_key, 'quote', left(f.source_quote, 120)), 'fingerprint_parts', f.id::text)), '[]'::jsonb)
      FROM ai_extraction_fields_immo f
     WHERE f.extraction_id = p_id AND f.quote_verified IS NOT DISTINCT FROM false AND f.decision_code IN ('pending', 'accepted', 'edited') AND COALESCE(f.apply_state_code, 'none') <> 'rejected'
$$;

-- Ein Vorschlag steht als übernommen in den Fachdaten, ohne dass ein Benutzer entschieden hat
CREATE OR REPLACE FUNCTION immo_rule_ai_suggestion_unconfirmed_used(p_id bigint, p_ctx jsonb) RETURNS jsonb LANGUAGE sql STABLE AS $$
    SELECT COALESCE(jsonb_agg(jsonb_build_object('message', format('Der Vorschlag zum Feld %s wurde übernommen, ohne bestätigt zu sein', f.field_key),
                                                 'details', jsonb_build_object('field_id', f.id, 'field_key', f.field_key, 'decision_code', f.decision_code, 'target_table', f.target_table), 'fingerprint_parts', f.id::text)), '[]'::jsonb)
      FROM ai_extraction_fields_immo f
     WHERE f.extraction_id = p_id AND f.apply_state_code = 'applied' AND (f.decision_code NOT IN ('accepted', 'edited') OR f.decided_by IS NULL)
$$;

-- Dokumente
CREATE OR REPLACE FUNCTION immo_rule_doc_finalized_document_changed(p_id bigint, p_ctx jsonb) RETURNS jsonb LANGUAGE sql STABLE AS $$
    SELECT COALESCE(jsonb_agg(x), '[]'::jsonb) FROM (
        SELECT jsonb_build_object('message', 'Das festgeschriebene Dokument stimmt nicht mehr mit seinem festgehaltenen Prüfwert überein: neue Fassung statt Überschreiben', 'details',
                                  jsonb_build_object('generated_document_id', g.id, 'content_hash', g.content_hash, 'file_hash', d.file_hash), 'fingerprint_parts', 'gen' || g.id) AS x
          FROM documents_immo d JOIN generated_documents_immo g ON g.document_id = d.id
         WHERE d.id = p_id AND COALESCE(g.is_final, false) AND g.content_hash IS NOT NULL AND d.file_hash IS DISTINCT FROM g.content_hash
        UNION ALL
        SELECT jsonb_build_object('message', 'Das versendete Dokument stimmt nicht mehr mit dem Prüfwert zum Versandzeitpunkt überein', 'details',
                                  jsonb_build_object('dispatch_id', x2.id, 'document_sha256', x2.document_sha256, 'file_hash', d.file_hash), 'fingerprint_parts', 'disp' || x2.id)
          FROM documents_immo d JOIN dispatches_immo x2 ON x2.document_id = d.id
         WHERE d.id = p_id AND x2.status_code IN ('sent', 'delivered') AND x2.document_sha256 IS NOT NULL AND d.file_hash IS DISTINCT FROM x2.document_sha256) s
$$;

CREATE OR REPLACE FUNCTION immo_rule_doc_personal_data_retention(p_id bigint, p_ctx jsonb) RETURNS jsonb LANGUAGE sql STABLE AS $$
    SELECT COALESCE(jsonb_agg(jsonb_build_object('message', format('Das Dokument mit Personenbezug ist seit %s über die Aufbewahrungsfrist hinaus gespeichert: löschen oder anonymisieren', to_char(d.retention_until, 'DD.MM.YYYY')),
                                                 'details', jsonb_build_object('document_id', d.id, 'retention_until', d.retention_until), 'fingerprint_parts', 'ret')), '[]'::jsonb)
      FROM documents_immo d WHERE d.id = p_id AND d.deleted_at IS NULL AND COALESCE(d.contains_personal_data, false) AND NOT COALESCE(d.legal_hold, false)
       AND d.retention_until IS NOT NULL AND d.retention_until < CURRENT_DATE
$$;

CREATE OR REPLACE FUNCTION immo_rule_doc_retention_deletion_blocked(p_id bigint, p_ctx jsonb) RETURNS jsonb LANGUAGE sql STABLE AS $$
    SELECT COALESCE(jsonb_agg(jsonb_build_object('message', 'Das Dokument wurde gelöscht, obwohl eine Aufbewahrungsfrist oder Rechtssperre besteht',
                                                 'details', jsonb_build_object('document_id', d.id, 'retention_until', d.retention_until, 'legal_hold', d.legal_hold, 'deleted_at', d.deleted_at), 'fingerprint_parts', 'del')), '[]'::jsonb)
      FROM documents_immo d WHERE d.id = p_id AND d.deleted_at IS NOT NULL AND (COALESCE(d.legal_hold, false) OR (d.retention_until IS NOT NULL AND d.retention_until >= d.deleted_at::date))
$$;

-- Belegpaket der Abrechnung: Kostenposten ohne Beleg. p_id ist ein Dokument (Befund an ein Dokument der Abrechnung) oder mit p_ctx.settlement_id die Abrechnung selbst
CREATE OR REPLACE FUNCTION immo_rule_doc_evidence_missing_for_settlement(p_id bigint, p_ctx jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
DECLARE
    v_sets integer[];
    v_pkg jsonb;
    s integer;
    v_out jsonb := '[]'::jsonb;
    m jsonb;
BEGIN
    IF immo_pj_int(p_ctx, 'settlement_id') IS NOT NULL THEN
        v_sets := ARRAY[immo_pj_int(p_ctx, 'settlement_id')];
    ELSIF COALESCE(p_ctx ->> 'entity_type', '') = 'settlement' THEN
        v_sets := ARRAY[p_id::integer];
    ELSE
        v_sets := ARRAY(SELECT DISTINCT l.entity_id::integer FROM document_links_immo l WHERE l.document_id = p_id AND l.entity_type = 'settlement' AND l.valid_to IS NULL);
    END IF;
    FOREACH s IN ARRAY COALESCE(v_sets, ARRAY[]::integer[]) LOOP
        v_pkg := immo_settlement_evidence_package(s);
        FOR m IN SELECT value FROM jsonb_array_elements(COALESCE(v_pkg -> 'missing', '[]'::jsonb)) LOOP
            v_out := v_out || jsonb_build_array(jsonb_build_object('message', format('Zur Kostenposition %s der Abrechnung fehlt der Beleg', COALESCE(m ->> 'name', m ->> 'cost_item_id')),
                                                                    'details', m || jsonb_build_object('settlement_id', s), 'fingerprint_parts', s || '-' || COALESCE(m ->> 'cost_item_id', '')));
        END LOOP;
    END LOOP;
    RETURN v_out;
END
$$;

-- Schreiben (communications_immo)
CREATE OR REPLACE FUNCTION immo_rule_let_ai_draft_reviewed(p_id bigint, p_ctx jsonb) RETURNS jsonb LANGUAGE sql STABLE AS $$
    SELECT COALESCE(jsonb_agg(jsonb_build_object('message', 'Der KI-Entwurf ist nicht von einem Benutzer geprüft und freigegeben: erst prüfen, dann versenden', 'details', jsonb_build_object('communication_id', c.id),
                                                 'fingerprint_parts', 'ai')), '[]'::jsonb)
      FROM communications_immo c WHERE c.id = p_id AND c.direction_code = 'out' AND COALESCE(c.ai_drafted, false) AND NOT COALESCE((c.extra ->> 'ai_reviewed')::boolean, false)
$$;

CREATE OR REPLACE FUNCTION immo_rule_letter_placeholder_unresolved(p_id bigint, p_ctx jsonb) RETURNS jsonb LANGUAGE sql STABLE AS $$
    SELECT COALESCE(jsonb_agg(jsonb_build_object('message', format('Der Platzhalter %s hat keinen Wert: ergänzen, sonst wird nicht versendet', u),
                                                 'details', jsonb_build_object('placeholder', u, 'communication_id', p_id), 'fingerprint_parts', u)), '[]'::jsonb)
      FROM (SELECT jsonb_array_elements_text(immo_letter_unresolved(p_id)) u) x
$$;

CREATE OR REPLACE FUNCTION immo_rule_letter_template_not_reviewed(p_id bigint, p_ctx jsonb) RETURNS jsonb LANGUAGE sql STABLE AS $$
    SELECT COALESCE(jsonb_agg(jsonb_build_object('message', format('Die Vorlage %s ist nicht rechtlich geprüft; das Schreiben ist rechtlich relevant', t.name),
                                                 'details', jsonb_build_object('template_id', t.id, 'template_code', t.code), 'fingerprint_parts', t.id::text)), '[]'::jsonb)
      FROM communications_immo c JOIN letter_templates_immo t ON t.id = c.template_id
     WHERE c.id = p_id AND c.direction_code = 'out' AND COALESCE(c.is_legally_relevant, false) AND NOT COALESCE(t.is_reviewed, false)
$$;

-- Hinweistext "keine Rechtsberatung": nur wenn die Einstellung legal_notice_in_footer gesetzt ist, muss der gültige Text im Schreiben stehen
CREATE OR REPLACE FUNCTION immo_rule_let_disclaimer_present(p_id bigint, p_ctx jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
DECLARE
    c communications_immo%ROWTYPE;
    v_text text;
BEGIN
    SELECT * INTO c FROM communications_immo WHERE id = p_id AND direction_code = 'out';
    IF NOT FOUND OR NOT COALESCE(immo_setting_bool('legal_notice_in_footer', c.owner_id), false) THEN RETURN '[]'::jsonb; END IF;
    SELECT n.body_text INTO v_text FROM legal_notices_immo n WHERE n.scope_code = 'letter_footer' AND n.active AND n.valid_from <= CURRENT_DATE AND (n.valid_to IS NULL OR n.valid_to >= CURRENT_DATE)
     ORDER BY n.valid_from DESC, n.id DESC LIMIT 1;
    IF v_text IS NULL OR position(left(v_text, 60) IN regexp_replace(COALESCE(c.body_html, c.body_text, ''), '<[^>]+>', '', 'g')) > 0 THEN RETURN '[]'::jsonb; END IF;
    RETURN jsonb_build_array(jsonb_build_object('message', 'Der hinterlegte Hinweistext (keine Rechtsberatung) fehlt im Schreiben', 'details', jsonb_build_object('communication_id', p_id), 'fingerprint_parts', 'notice'));
END
$$;

-- Kündigung ohne Widerspruchshinweis: Schreibenart und Baustein stehen in params der Regel (Standard termination_landlord und block_objection_notice_568)
CREATE OR REPLACE FUNCTION immo_rule_letter_termination_missing_objection_notice(p_id bigint, p_ctx jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
DECLARE
    c communications_immo%ROWTYPE;
    v_type text := COALESCE(p_ctx -> 'rule_params' ->> 'letter_type_code', 'termination_landlord');
    v_block text := COALESCE(p_ctx -> 'rule_params' ->> 'block_code', 'block_objection_notice_568');
BEGIN
    SELECT * INTO c FROM communications_immo WHERE id = p_id AND direction_code = 'out';
    IF NOT FOUND OR c.letter_type_code IS DISTINCT FROM v_type THEN RETURN '[]'::jsonb; END IF;
    IF jsonb_exists(COALESCE(c.extra -> 'blocks', '[]'::jsonb), v_block) THEN
        -- der Baustein wurde eingesetzt; steht der erste Satz noch im Text? (der Benutzer kann ihn gelöscht haben)
        IF position(left(regexp_replace(COALESCE((SELECT t.body FROM letter_templates_immo t WHERE t.code = v_block AND t.active ORDER BY t.valid_from DESC LIMIT 1), ''), '<[^>]+>', '', 'g'), 40)
                    IN regexp_replace(COALESCE(c.body_html, ''), '<[^>]+>', '', 'g')) > 0 THEN RETURN '[]'::jsonb; END IF;
    END IF;
    RETURN jsonb_build_array(jsonb_build_object('message', 'Der Kündigung fehlt der Hinweis auf Form und Frist des Widerspruchs (§ 568 Abs. 2 BGB)', 'details', jsonb_build_object('block_code', v_block), 'fingerprint_parts', 'objection'));
END
$$;

-- Schriftform: Kanal des Schreibens erfüllt die Formvorgabe nicht
CREATE OR REPLACE FUNCTION immo_rule_letter_written_form_required(p_id bigint, p_ctx jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
DECLARE
    c communications_immo%ROWTYPE;
    v_form text;
    v_ch dispatch_channels_immo%ROWTYPE;
BEGIN
    SELECT * INTO c FROM communications_immo WHERE id = p_id AND direction_code = 'out';
    IF NOT FOUND THEN RETURN '[]'::jsonb; END IF;
    SELECT COALESCE(t.requires_form_code, lt.form_requirement_code, 'none') INTO v_form FROM (SELECT 1) one
      LEFT JOIN letter_templates_immo t ON t.id = c.template_id LEFT JOIN letter_types_immo lt ON lt.code = c.letter_type_code;
    SELECT * INTO v_ch FROM dispatch_channels_immo WHERE code = COALESCE(c.extra ->> 'channel_code', (SELECT d.default_channel_code FROM communication_types_immo d WHERE d.code = c.type_code));
    IF v_ch.code IS NULL THEN RETURN '[]'::jsonb; END IF;
    IF (v_form = 'written_form' AND NOT COALESCE(v_ch.satisfies_written_form, false)) OR (v_form = 'text_form' AND NOT COALESCE(v_ch.satisfies_text_form, false)) THEN
        RETURN jsonb_build_array(jsonb_build_object('message', format('Das Schreiben verlangt %s; der Kanal %s erfüllt sie nicht', (SELECT name FROM form_requirements_immo WHERE code = v_form), v_ch.name),
                                                    'details', jsonb_build_object('form_requirement_code', v_form, 'channel_code', v_ch.code), 'fingerprint_parts', v_form || v_ch.code));
    END IF;
    RETURN '[]'::jsonb;
END
$$;

-- Versand (dispatches_immo)
CREATE OR REPLACE FUNCTION immo_rule_dispatch_address_incomplete(p_id bigint, p_ctx jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
DECLARE
    d dispatches_immo%ROWTYPE;
    v_ch dispatch_channels_immo%ROWTYPE;
    v_a jsonb;
BEGIN
    SELECT * INTO d FROM dispatches_immo WHERE id = p_id;
    IF NOT FOUND THEN RETURN '[]'::jsonb; END IF;
    SELECT * INTO v_ch FROM dispatch_channels_immo WHERE code = d.channel_code;
    IF NOT COALESCE(v_ch.needs_address, false) THEN RETURN '[]'::jsonb; END IF;
    IF d.recipient_address_id IS NOT NULL THEN
        v_a := immo_party_address_info(d.party_id, CURRENT_DATE, d.recipient_address_id);
        IF COALESCE((v_a ->> 'complete')::boolean, false) THEN RETURN '[]'::jsonb; END IF;
    ELSIF d.recipient_address ~ '[0-9]{4,5}' AND length(btrim(d.recipient_address)) > 8 THEN
        RETURN '[]'::jsonb;
    END IF;
    RETURN jsonb_build_array(jsonb_build_object('message', 'Die Anschrift des Empfängers ist unvollständig (Straße, Postleitzahl oder Ort fehlt)', 'details', jsonb_build_object('dispatch_id', p_id, 'party_id', d.party_id), 'fingerprint_parts', 'addr'));
END
$$;

CREATE OR REPLACE FUNCTION immo_rule_dispatch_email_without_consent(p_id bigint, p_ctx jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
DECLARE
    d dispatches_immo%ROWTYPE;
    v_ch dispatch_channels_immo%ROWTYPE;
    v_pc party_channels_immo%ROWTYPE;
BEGIN
    SELECT * INTO d FROM dispatches_immo WHERE id = p_id;
    IF NOT FOUND THEN RETURN '[]'::jsonb; END IF;
    SELECT * INTO v_ch FROM dispatch_channels_immo WHERE code = d.channel_code;
    IF NOT COALESCE(v_ch.needs_email, false) THEN RETURN '[]'::jsonb; END IF;
    SELECT * INTO v_pc FROM party_channels_immo x WHERE x.party_id = d.party_id AND x.channel_code = d.channel_code AND x.valid_from <= CURRENT_DATE AND (x.valid_to IS NULL OR x.valid_to >= CURRENT_DATE)
     ORDER BY x.id DESC LIMIT 1;
    IF v_pc.id IS NOT NULL AND v_pc.consent_status_code IN ('given', 'not_required') THEN RETURN '[]'::jsonb; END IF;
    RETURN jsonb_build_array(jsonb_build_object('message', 'Versand per E-Mail, obwohl der Empfänger dem Kanal nicht zugestimmt hat', 'details', jsonb_build_object('dispatch_id', p_id, 'consent_status_code', v_pc.consent_status_code),
                                                'fingerprint_parts', 'consent'));
END
$$;

-- Fristgebundenes Schreiben ohne Zugangsnachweis: Frist am Versand oder Abrechnungsbezug, aber keine Nachweisart (oder none)
CREATE OR REPLACE FUNCTION immo_rule_dispatch_proof_missing_for_deadline_letter(p_id bigint, p_ctx jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
DECLARE
    d dispatches_immo%ROWTYPE;
BEGIN
    SELECT * INTO d FROM dispatches_immo WHERE id = p_id;
    IF NOT FOUND OR (d.deadline_date IS NULL AND d.settlement_id IS NULL) THEN RETURN '[]'::jsonb; END IF;
    IF COALESCE(d.delivery_proof_code, 'none') <> 'none' THEN RETURN '[]'::jsonb; END IF;
    RETURN jsonb_build_array(jsonb_build_object('message', 'Das fristgebundene Schreiben hat keinen Zugangsnachweis: Nachweisart wählen (Beweislast liegt beim Absender)',
                                                'details', jsonb_build_object('dispatch_id', p_id, 'deadline_date', d.deadline_date), 'fingerprint_parts', 'proof'));
END
$$;

-- Abrechnung nach Ablauf der Abrechnungsfrist: der (geplante oder belegte) Zugang liegt nach deadline_date
CREATE OR REPLACE FUNCTION immo_rule_dispatch_settlement_after_deadline(p_id bigint, p_ctx jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
DECLARE
    d dispatches_immo%ROWTYPE;
    v_day date;
BEGIN
    SELECT * INTO d FROM dispatches_immo WHERE id = p_id;
    IF NOT FOUND OR d.settlement_id IS NULL OR d.deadline_date IS NULL THEN RETURN '[]'::jsonb; END IF;
    v_day := COALESCE(immo_local_date(d.legal_receipt_at), immo_local_date(d.delivered_at), immo_local_date(d.sent_at), CURRENT_DATE);
    IF v_day <= d.deadline_date THEN RETURN '[]'::jsonb; END IF;
    RETURN jsonb_build_array(jsonb_build_object('message', format('Der Zugang der Abrechnung (%s) liegt nach der Abrechnungsfrist (%s): Nachforderungen sind regelmäßig ausgeschlossen', to_char(v_day, 'DD.MM.YYYY'), to_char(d.deadline_date, 'DD.MM.YYYY')),
                                                'details', jsonb_build_object('dispatch_id', p_id, 'receipt_day', v_day, 'deadline_date', d.deadline_date), 'fingerprint_parts', 'late'));
END
$$;

-- Anschrift möglicherweise veraltet: Anschrift endete, oder der Mietvertrag der Person ist beendet
CREATE OR REPLACE FUNCTION immo_rule_dispatch_tenant_address_outdated(p_id bigint, p_ctx jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
DECLARE
    d dispatches_immo%ROWTYPE;
    v_a jsonb;
    v_end date;
BEGIN
    SELECT * INTO d FROM dispatches_immo WHERE id = p_id;
    IF NOT FOUND OR d.party_id IS NULL THEN RETURN '[]'::jsonb; END IF;
    v_a := immo_party_address_info(d.party_id, CURRENT_DATE, d.recipient_address_id);
    IF (v_a ->> 'valid_to') IS NOT NULL AND (v_a ->> 'valid_to')::date < CURRENT_DATE THEN
        RETURN jsonb_build_array(jsonb_build_object('message', 'Die Anschrift des Empfängers endete am ' || to_char((v_a ->> 'valid_to')::date, 'DD.MM.YYYY'), 'details', jsonb_build_object('dispatch_id', p_id, 'address_id', v_a -> 'id'), 'fingerprint_parts', 'addr'));
    END IF;
    IF d.contract_id IS NOT NULL THEN
        SELECT cp.valid_to INTO v_end FROM contract_parties_immo cp WHERE cp.contract_id = d.contract_id AND cp.party_id = d.party_id AND cp.valid_to IS NOT NULL AND cp.valid_to < CURRENT_DATE
           AND NOT EXISTS (SELECT 1 FROM contract_parties_immo c2 WHERE c2.contract_id = cp.contract_id AND c2.party_id = cp.party_id AND (c2.valid_to IS NULL OR c2.valid_to >= CURRENT_DATE)) ORDER BY cp.valid_to DESC LIMIT 1;
        IF v_end IS NOT NULL THEN
            RETURN jsonb_build_array(jsonb_build_object('message', 'Der Empfänger ist seit ' || to_char(v_end, 'DD.MM.YYYY') || ' nicht mehr Vertragspartei: Anschrift möglicherweise veraltet', 'details', jsonb_build_object('dispatch_id', p_id, 'ended_on', v_end), 'fingerprint_parts', 'ended'));
        END IF;
    END IF;
    RETURN '[]'::jsonb;
END
$$;

-- Zugang nicht nachweisbar: versendet oder zugestellt, aber kein legal_receipt_at (Hinweis; das Tor sperrt nicht)
CREATE OR REPLACE FUNCTION immo_rule_delivery_proof_missing(p_id bigint, p_ctx jsonb) RETURNS jsonb LANGUAGE sql STABLE AS $$
    SELECT COALESCE(jsonb_agg(jsonb_build_object('message', 'Für diesen Versand ist der Zugang beim Empfänger nicht belegt', 'details', jsonb_build_object('dispatch_id', d.id, 'status_code', d.status_code), 'fingerprint_parts', 'receipt')), '[]'::jsonb)
      FROM dispatches_immo d WHERE d.id = p_id AND d.status_code IN ('sent', 'delivered') AND d.legal_receipt_at IS NULL
$$;

-- Klärungspunkte
CREATE OR REPLACE FUNCTION immo_rule_clarification_open_blocking(p_id bigint, p_ctx jsonb) RETURNS jsonb LANGUAGE sql STABLE AS $$
    SELECT COALESCE(jsonb_agg(jsonb_build_object('message', 'Der Klärungspunkt ist offen und blockiert das Festschreiben: ' || left(c.question, 120), 'details', jsonb_build_object('clarification_id', c.id, 'topic_code', c.topic_code),
                                                 'fingerprint_parts', c.id::text)), '[]'::jsonb)
      FROM clarifications_immo c WHERE c.id = p_id AND c.blocks_finalize AND c.status_code IN (SELECT code FROM clarification_statuses_immo WHERE is_open)
$$;

-- Sperrende Klärungspunkte an einer Sache oder in ihrem Umfeld (Haus, Einheit, Vertrag, Abrechnungskreis) blockieren das Festschreiben dieser Sache.
-- Zielt auf jeden Entitätstyp; der Typ kommt aus dem Lauf (p_ctx.entity_type).
CREATE OR REPLACE FUNCTION immo_rule_clarification_blocks_entity(p_id bigint, p_ctx jsonb) RETURNS jsonb LANGUAGE sql STABLE AS $$
    SELECT COALESCE(jsonb_agg(jsonb_build_object('message', 'Ein offener Klärungspunkt blockiert das Festschreiben: ' || left(b ->> 'question', 120),
                                                 'details', b, 'fingerprint_parts', b ->> 'id')), '[]'::jsonb)
      FROM jsonb_array_elements(immo_clarification_blockers(p_ctx ->> 'entity_type', p_id)) b
     WHERE p_ctx ->> 'entity_type' IS DISTINCT FROM 'clarification'
$$;

COMMENT ON FUNCTION immo_ai_extraction_ctx(bigint) IS 'Lage einer Auslesung für die KI-Regeln: Anbieter, Geltungsbereich der Einwilligung, Eigentümer, Dokumenttyp, Stichtag';
COMMENT ON FUNCTION immo_rule_ai_consent_missing(bigint, jsonb) IS 'Regel AI-CONSENT-MISSING: Auslesung eines externen Anbieters ohne gültige Einwilligung';
COMMENT ON FUNCTION immo_rule_ai_agreement_missing(bigint, jsonb) IS 'Regel AI-AGREEMENT-MISSING: Auslesung eines externen Anbieters ohne Auftragsverarbeitungsvertrag';
COMMENT ON FUNCTION immo_rule_ai_personal_data_type_blocked(bigint, jsonb) IS 'Regel AI-PERSONAL-DATA-TYPE-BLOCKED: gesperrter Dokumenttyp wurde an einen externen Anbieter gegeben';
COMMENT ON FUNCTION immo_rule_ai_legal_field_auto_accepted(bigint, jsonb) IS 'Regel AI-LEGAL-FIELD-AUTO-ACCEPTED: rechtskritisches Feld ohne ausdrückliche Bestätigung übernommen';
COMMENT ON FUNCTION immo_rule_ai_quote_not_found(bigint, jsonb) IS 'Regel AI-QUOTE-NOT-FOUND: Zitat eines Vorschlags steht nicht im Dokumenttext';
COMMENT ON FUNCTION immo_rule_ai_suggestion_unconfirmed_used(bigint, jsonb) IS 'Regel AI-SUGGESTION-UNCONFIRMED-USED: Vorschlag ohne Bestätigung in den Fachdaten';
COMMENT ON FUNCTION immo_rule_doc_finalized_document_changed(bigint, jsonb) IS 'Regel DOC-FINALIZED-DOCUMENT-CHANGED: festgeschriebenes oder versendetes Dokument stimmt nicht mehr mit seinem Prüfwert überein';
COMMENT ON FUNCTION immo_rule_doc_personal_data_retention(bigint, jsonb) IS 'Regel DOC-PERSONAL-DATA-RETENTION: Dokument mit Personenbezug über die Aufbewahrungsfrist hinaus gespeichert';
COMMENT ON FUNCTION immo_rule_doc_retention_deletion_blocked(bigint, jsonb) IS 'Regel DOC-RETENTION-DELETION-BLOCKED: Dokument trotz Aufbewahrungsfrist oder Rechtssperre gelöscht';
COMMENT ON FUNCTION immo_rule_doc_evidence_missing_for_settlement(bigint, jsonb) IS 'Regel DOC-EVIDENCE-MISSING-FOR-SETTLEMENT: Kostenposition der Abrechnung ohne Beleg (aus dem Belegpaket)';
COMMENT ON FUNCTION immo_rule_let_ai_draft_reviewed(bigint, jsonb) IS 'Regel LET-AI-DRAFT-REVIEWED: KI-Entwurf ohne Freigabe durch einen Benutzer';
COMMENT ON FUNCTION immo_rule_letter_placeholder_unresolved(bigint, jsonb) IS 'Regel LETTER-PLACEHOLDER-UNRESOLVED: im Text verbleibt ein Platzhalter ohne Wert';
COMMENT ON FUNCTION immo_rule_letter_template_not_reviewed(bigint, jsonb) IS 'Regel LETTER-TEMPLATE-NOT-REVIEWED: rechtlich relevantes Schreiben nutzt eine ungeprüfte Vorlage';
COMMENT ON FUNCTION immo_rule_let_disclaimer_present(bigint, jsonb) IS 'Regel LET-DISCLAIMER-PRESENT: Hinweistext fehlt im Schreiben, wenn die Einstellung ihn verlangt';
COMMENT ON FUNCTION immo_rule_letter_termination_missing_objection_notice(bigint, jsonb) IS 'Regel LETTER-TERMINATION-MISSING-OBJECTION-NOTICE: Kündigung ohne Widerspruchshinweis';
COMMENT ON FUNCTION immo_rule_letter_written_form_required(bigint, jsonb) IS 'Regel LETTER-WRITTEN-FORM-REQUIRED: Kanal erfüllt die Formvorgabe des Schreibens nicht';
COMMENT ON FUNCTION immo_rule_dispatch_address_incomplete(bigint, jsonb) IS 'Regel DISPATCH-ADDRESS-INCOMPLETE: Anschrift des Empfängers unvollständig';
COMMENT ON FUNCTION immo_rule_dispatch_email_without_consent(bigint, jsonb) IS 'Regel DISPATCH-EMAIL-WITHOUT-CONSENT: E-Mail-Versand ohne Einwilligung des Empfängers';
COMMENT ON FUNCTION immo_rule_dispatch_proof_missing_for_deadline_letter(bigint, jsonb) IS 'Regel DISPATCH-PROOF-MISSING-FOR-DEADLINE-LETTER: fristgebundenes Schreiben ohne Zugangsnachweis';
COMMENT ON FUNCTION immo_rule_dispatch_settlement_after_deadline(bigint, jsonb) IS 'Regel DISPATCH-SETTLEMENT-AFTER-DEADLINE: Zugang der Abrechnung nach Ablauf der Abrechnungsfrist';
COMMENT ON FUNCTION immo_rule_dispatch_tenant_address_outdated(bigint, jsonb) IS 'Regel DISPATCH-TENANT-ADDRESS-OUTDATED: Anschrift endete oder Empfänger ist nicht mehr Vertragspartei';
COMMENT ON FUNCTION immo_rule_delivery_proof_missing(bigint, jsonb) IS 'Regel DELIVERY-PROOF-MISSING: versendet, aber Zugang nicht belegt';
COMMENT ON FUNCTION immo_rule_clarification_open_blocking(bigint, jsonb) IS 'Regel CLARIFICATION-OPEN-BLOCKING: offener sperrender Klärungspunkt';
COMMENT ON FUNCTION immo_rule_clarification_blocks_entity(bigint, jsonb) IS 'Regel CLARIFICATION-BLOCKS-ENTITY: sperrende Klärungspunkte an einer Sache oder in ihrem Umfeld blockieren deren Festschreiben';
