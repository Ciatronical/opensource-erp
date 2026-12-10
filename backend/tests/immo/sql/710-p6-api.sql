-- 710-p6-api.sql: Paket 6, API-Aktionen der Domäne 40: Freigabeliste, Rechte (Rolle, Geltungsbereich) und ein durchgehender Ablauf über immo_api
\set VERBOSITY terse
BEGIN;
CREATE FUNCTION pg_temp.expect_fail(p_sql text, p_fragment text DEFAULT NULL) RETURNS void LANGUAGE plpgsql AS $f$
BEGIN
    BEGIN
        EXECUTE p_sql;
    EXCEPTION WHEN OTHERS THEN
        IF p_fragment IS NOT NULL AND position(p_fragment IN SQLERRM) = 0 THEN
            RAISE EXCEPTION 'Falsche Ablehnung: % (erwartet: %)', SQLERRM, p_fragment;
        END IF;
        RETURN;
    END;
    RAISE EXCEPTION 'Erwartete Ablehnung blieb aus: %', left(p_sql, 150);
END
$f$;
CREATE FUNCTION pg_temp.api(p_fn text, p_pl jsonb, p_emp integer DEFAULT 1119) RETURNS jsonb LANGUAGE plpgsql AS $f$
DECLARE v jsonb;
BEGIN
    v := immo_api(p_fn, p_pl, p_emp);
    IF v IS NULL OR NOT COALESCE((v ->> 'ok')::boolean, true) THEN RAISE EXCEPTION '% lieferte: %', p_fn, left(v::text, 300); END IF;
    RETURN v;
END
$f$;
DO $$
DECLARE
    v jsonb; v_p1 integer; v_p2 integer; v_oa integer; v_ob integer; v_ext text; v_doc integer; v_docb integer; v_c integer; v_cb integer; v_job bigint; v_x bigint; v_cl bigint; v_dl bigint; v_n integer;
    v_com bigint; v_batch integer; v_did bigint; v_tpl bigint; v_t integer; v_key text; v_rec integer; v_link bigint; v_cnt integer;
BEGIN
    PERFORM set_config('oserp.employee_id', '1119', true);
    DELETE FROM settings_immo WHERE setting_code IN ('ai_enabled', 'default_region_code');
    INSERT INTO settings_immo (setting_code, value_text, valid_from) VALUES ('ai_enabled', 'true', DATE '2020-01-01'), ('default_region_code', 'DE-BB', DATE '2020-01-01');

    -- 1. Freigabeliste: jede Aktion des Pakets ist freigegeben, hat ihre Funktion und einen Kommentar
    SELECT count(*) INTO v_n FROM api_functions_immo a WHERE a.function_name LIKE 'immo_api_immo\_%' AND a.sort BETWEEN 4001 AND 4999 AND a.active;
    IF v_n < 50 THEN RAISE EXCEPTION 'Nur % freigegebene Aktionen', v_n; END IF;
    SELECT count(*) INTO v_n FROM api_functions_immo a WHERE a.sort BETWEEN 4001 AND 4999 AND (to_regprocedure(a.function_name || '(jsonb)') IS NULL OR obj_description(to_regprocedure(a.function_name || '(jsonb)'), 'pg_proc') IS NULL);
    IF v_n <> 0 THEN RAISE EXCEPTION '% Aktionen ohne Funktion oder Kommentar', v_n; END IF;
    SELECT count(*) INTO v_n FROM pg_proc p WHERE p.proname ~ '^immo_api_immo_(documents|settlement_evidence|ai_|forms_|recommendations|reminders|deadlines|notes|clarifications|communication|dispatch|party_channel|templates)'
       AND NOT EXISTS (SELECT 1 FROM api_functions_immo a WHERE a.function_name = p.proname);
    IF v_n <> 0 THEN RAISE EXCEPTION '% Wrapper ohne Eintrag in der Freigabeliste', v_n; END IF;
    PERFORM pg_temp.expect_fail($q$SELECT immo_api('immo_ai_claim', '{}'::jsonb, 1119)$q$, 'IMMO_FUNCTION_UNKNOWN');
    PERFORM pg_temp.expect_fail($q$SELECT immo_api('immo_communication_send', '{}'::jsonb, 1119)$q$, 'IMMO_FUNCTION_UNKNOWN');
    RAISE NOTICE 'OK 710.1 Freigabeliste: nur freigegebene Aktionen, jede mit Funktion und Kommentar; Fachfunktionen nicht direkt aufrufbar';

    -- 2. Rechte: Rolle und Geltungsbereich
    INSERT INTO parties_immo (party_type_code) VALUES ('natural_person') RETURNING id INTO v_p1;
    INSERT INTO party_names_immo (party_id, name, valid_from) VALUES (v_p1, 'Eigentümer A (Test P6 API)', DATE '2020-01-01');
    INSERT INTO owners_immo (party_id, code, short_name, management_type_code, valid_from) VALUES (v_p1, 'P6-API-A', 'Eigentümer A', 'own', DATE '2020-01-01') RETURNING id INTO v_oa;
    INSERT INTO parties_immo (party_type_code) VALUES ('natural_person') RETURNING id INTO v_p2;
    INSERT INTO party_names_immo (party_id, name, valid_from) VALUES (v_p2, 'Eigentümer B (Test P6 API)', DATE '2020-01-01');
    INSERT INTO owners_immo (party_id, code, short_name, management_type_code, valid_from) VALUES (v_p2, 'P6-API-B', 'Eigentümer B', 'own', DATE '2020-01-01') RETURNING id INTO v_ob;
    PERFORM immo_user_scope_save(1119, 'admin', NULL, NULL, NULL, DATE '2020-01-01', NULL);
    PERFORM immo_user_scope_save(1120, 'manager', v_oa, NULL, NULL, DATE '2020-01-01', NULL);
    PERFORM immo_user_scope_save(1121, 'readonly', NULL, NULL, NULL, DATE '2020-01-01', NULL);
    v := pg_temp.api('immo_api_immo_documents_upload', jsonb_build_object('file_hash', repeat('a1', 32), 'title', 'Dokument A', 'document_type_code', 'other', 'owner_id', v_oa, 'text_content', 'Stromrechnung Muster'));
    v_doc := (v ->> 'document_id')::integer;
    v := pg_temp.api('immo_api_immo_documents_upload', jsonb_build_object('file_hash', repeat('a2', 32), 'title', 'Dokument B', 'document_type_code', 'other', 'owner_id', v_ob));
    v_docb := (v ->> 'document_id')::integer;
    PERFORM pg_temp.expect_fail(format($q$SELECT immo_api('immo_api_immo_documents_upload', '{"file_hash":"%s","title":"x","document_type_code":"other","owner_id":%s}'::jsonb, 1121)$q$, repeat('a3', 32), v_oa), 'IMMO_FORBIDDEN');
    PERFORM pg_temp.expect_fail(format($q$SELECT immo_api('immo_api_immo_documents_get', '{"id":%s}'::jsonb, 1120)$q$, v_docb), 'IMMO_FORBIDDEN');
    v := pg_temp.api('immo_api_immo_documents_get', jsonb_build_object('id', v_doc), 1120);
    v := pg_temp.api('immo_api_immo_documents_get', jsonb_build_object('id', v_docb), 1119);
    PERFORM pg_temp.expect_fail(format($q$SELECT immo_api('immo_api_immo_documents_delete', '{"id":%s}'::jsonb, 1121)$q$, v_doc), 'IMMO_FORBIDDEN');
    PERFORM pg_temp.expect_fail($q$SELECT immo_api('immo_api_immo_ai_claim', '{"worker":"x"}'::jsonb, 1120)$q$, 'IMMO_FORBIDDEN');
    PERFORM pg_temp.expect_fail($q$SELECT immo_api('immo_api_immo_templates_save', '{"code":"x","body":"y"}'::jsonb, 1120)$q$, 'IMMO_FORBIDDEN');
    RAISE NOTICE 'OK 710.2 Rechte: Lesender darf nicht schreiben, Verwalter nur im eigenen Geltungsbereich, Arbeiter und Vorlagen nur Administrator';

    -- 3. Dokumente
    v := pg_temp.api('immo_api_immo_documents_upload', jsonb_build_object('file_hash', repeat('a1', 32), 'title', 'Dublette', 'document_type_code', 'other', 'owner_id', v_oa));
    IF NOT COALESCE((v ->> 'duplicate')::boolean, false) THEN RAISE EXCEPTION 'Dublette nicht erkannt: %', v; END IF;
    INSERT INTO contracts_immo (contract_type_code, title, owner_id, status_code, valid_from, term_type_code) VALUES ('lease_residential', 'Vertrag API', v_oa, 'active', DATE '2025-01-01', 'open_ended') RETURNING id INTO v_c;
    INSERT INTO contracts_immo (contract_type_code, title, owner_id, status_code, valid_from, term_type_code) VALUES ('lease_residential', 'Vertrag API B', v_ob, 'active', DATE '2025-01-01', 'open_ended') RETURNING id INTO v_cb;
    v := pg_temp.api('immo_api_immo_documents_link', jsonb_build_object('document_id', v_doc, 'entity_type', 'contract', 'entity_id', v_c, 'role', 'attachment'), 1120);
    v_link := (v ->> 'link_id')::bigint;
    v := pg_temp.api('immo_api_immo_documents_list', jsonb_build_object('entity_type', 'contract', 'entity_id', v_c), 1120);
    IF jsonb_array_length(COALESCE(v -> 'documents', '[]'::jsonb)) <> 1 THEN RAISE EXCEPTION 'Liste: %', left(v::text, 300); END IF;
    PERFORM pg_temp.expect_fail(format($q$SELECT immo_api('immo_api_immo_documents_list', '{"entity_type":"contract","entity_id":%s}'::jsonb, 1120)$q$, v_cb), 'IMMO_FORBIDDEN');
    v := pg_temp.api('immo_api_immo_documents_search', jsonb_build_object('query', 'Stromrechnung'), 1120);
    v := pg_temp.api('immo_api_immo_documents_checklist', jsonb_build_object('entity_type', 'contract', 'entity_id', v_c), 1120);
    v := pg_temp.api('immo_api_immo_documents_unlink', jsonb_build_object('link_id', v_link), 1120);
    v := pg_temp.api('immo_api_immo_documents_delete', jsonb_build_object('id', v_doc, 'reason', 'Test'), 1119);
    RAISE NOTICE 'OK 710.3 Dokumente über die API: ablegen, Dublette, verknüpfen, auflisten, suchen, lösen, löschen';

    -- 4. KI: Einwilligung -> Vertrag -> Auftrag -> Arbeiter -> Auslesung -> Übernahme
    SELECT code INTO v_ext FROM ai_providers_immo WHERE is_external AND active ORDER BY sort, code LIMIT 1;
    v := pg_temp.api('immo_api_immo_ai_consent_get', jsonb_build_object('owner_id', v_oa), 1120);
    PERFORM pg_temp.api('immo_api_immo_ai_consent_accept', jsonb_build_object('owner_id', v_oa, 'scope', 'document_upload'), 1120);
    PERFORM pg_temp.expect_fail(format($q$SELECT immo_api('immo_api_immo_ai_consent_accept', '{"owner_id":%s}'::jsonb, 1120)$q$, v_ob), 'IMMO_FORBIDDEN');
    PERFORM pg_temp.api('immo_api_immo_ai_agreement_save', jsonb_build_object('owner_id', v_oa, 'provider_code', v_ext, 'agreement_kind', 'avv', 'transfer_basis_code', 'scc', 'signed_on', '2026-01-01', 'valid_from', '2026-01-01'));
    v := pg_temp.api('immo_api_immo_documents_upload', jsonb_build_object('file_hash', repeat('a4', 32), 'title', 'Mietvertrag', 'document_type_code', 'lease_contract', 'owner_id', v_oa,
                'text_content', 'Mietbeginn 01.03.2026'));
    v_doc := (v ->> 'document_id')::integer;
    v := pg_temp.api('immo_api_immo_ai_enqueue', jsonb_build_object('kind', 'extract', 'document_ids', jsonb_build_array(v_doc), 'owner_id', v_oa,
                'context', jsonb_build_object('provider_code', v_ext, 'confirm_extra', true, 'existing', jsonb_build_object('contracts_immo', v_c))), 1120);
    v_job := (v ->> 'job_id')::bigint;
    v := pg_temp.api('immo_api_immo_ai_job_get', jsonb_build_object('job_id', v_job), 1120);
    v := pg_temp.api('immo_api_immo_ai_claim', jsonb_build_object('worker', 'w1', 'limit', 5));
    IF jsonb_array_length(v -> 'jobs') < 1 THEN RAISE EXCEPTION 'Abholen: %', v; END IF;
    v := pg_temp.api('immo_api_immo_ai_finish', jsonb_build_object('job_id', v_job, 'result', jsonb_build_object('ok', true, 'response', jsonb_build_object('fields', jsonb_build_array(
            jsonb_build_object('key', 'contract_start', 'value', '2026-03-01', 'confidence', 0.95, 'page', 1, 'quote', 'Mietbeginn 01.03.2026')))), 'usage', jsonb_build_object('model', 'm')));
    SELECT id INTO v_x FROM ai_extractions_immo WHERE job_id = v_job;
    v := pg_temp.api('immo_api_immo_ai_extraction_get', jsonb_build_object('extraction_id', v_x), 1120);
    v := pg_temp.api('immo_api_immo_ai_extraction_apply', jsonb_build_object('extraction_id', v_x, 'decisions', jsonb_build_array(
            jsonb_build_object('field_id', (SELECT id FROM ai_extraction_fields_immo WHERE extraction_id = v_x AND field_key = 'contract_start'), 'decision', 'accepted'))), 1120);
    IF (SELECT valid_from FROM contracts_immo WHERE id = v_c) <> DATE '2026-03-01' THEN RAISE EXCEPTION 'Übernahme über API: %', v; END IF;
    v := pg_temp.api('immo_api_immo_forms_prefill', jsonb_build_object('form_code', 'lease_create', 'entity', jsonb_build_object('id', v_c), 'document_ids', jsonb_build_array(v_doc)), 1120);
    RAISE NOTICE 'OK 710.4 KI über die API: Einwilligung, Vertrag, Auftrag, Arbeiter, Auslesung, bestätigte Übernahme, Formularvorbelegung';

    -- 5. Klärungspunkte, Fristen, Notizen, Erinnerungen, Empfehlungen
    v := pg_temp.api('immo_api_immo_clarifications_create', jsonb_build_object('entity_type', 'contract', 'entity_id', v_c, 'topic_code', 'data_conflict', 'question', 'Welcher Wert gilt?',
            'answer_type_code', 'choice', 'choices', jsonb_build_array('A', 'B'), 'blocks_finalize', true), 1120);
    v_cl := (v ->> 'id')::bigint;
    v := pg_temp.api('immo_api_immo_clarifications_list', jsonb_build_object('owner_id', v_oa), 1120);
    IF (v ->> 'blocking')::int <> 1 THEN RAISE EXCEPTION 'Klärungsliste: %', left(v::text, 300); END IF;
    PERFORM pg_temp.api('immo_api_immo_clarifications_snooze', jsonb_build_object('id', v_cl, 'until', (CURRENT_DATE + 3)::text), 1120);
    PERFORM pg_temp.api('immo_api_immo_clarifications_answer', jsonb_build_object('id', v_cl, 'answer', jsonb_build_object('value', 'A')), 1120);
    v := pg_temp.api('immo_api_immo_clarifications_create', jsonb_build_object('entity_type', 'contract', 'entity_id', v_c, 'topic_code', 'data_conflict', 'question', 'Zweite', 'answer_type_code', 'text'), 1120);
    PERFORM pg_temp.api('immo_api_immo_clarifications_dismiss', jsonb_build_object('id', (v ->> 'id')::bigint, 'reason', 'Hat sich durch Rückruf erledigt'), 1120);
    v := pg_temp.api('immo_api_immo_deadlines_save', jsonb_build_object('entity_type', 'contract', 'entity_id', v_c, 'due_on', (CURRENT_DATE + 2)::text, 'lead_days', 5, 'title', 'API-Frist', 'deadline_type_code', 'follow_up'), 1120);
    v_dl := (v ->> 'id')::bigint;
    PERFORM pg_temp.api('immo_api_immo_deadlines_create_task', jsonb_build_object('id', v_dl), 1120);
    v := pg_temp.api('immo_api_immo_notes_save', jsonb_build_object('entity_type', 'contract', 'entity_id', v_c, 'body', 'Notiz über API'), 1120);
    v := pg_temp.api('immo_api_immo_notes_save', jsonb_build_object('id', (v ->> 'id')::bigint, 'entity_type', 'contract', 'entity_id', v_c, 'body', 'Notiz geändert'), 1120);
    v := pg_temp.api('immo_api_immo_notes_list', jsonb_build_object('entity_type', 'contract', 'entity_id', v_c), 1120);
    IF jsonb_array_length(v -> 'notes') <> 1 OR v -> 'notes' -> 0 ->> 'body' <> 'Notiz geändert' THEN RAISE EXCEPTION 'Notizen: %', v; END IF;
    v := pg_temp.api('immo_api_immo_reminders_list', jsonb_build_object('filter', jsonb_build_object('owner_id', v_oa)), 1120);
    SELECT x ->> 'reminder_key' INTO v_key FROM jsonb_array_elements(v -> 'reminders') x WHERE x ->> 'source' = 'deadlines_table' AND (x ->> 'entity_id')::bigint = v_dl;
    IF v_key IS NULL THEN RAISE EXCEPTION 'Frist fehlt in den Erinnerungen: %', left(v::text, 400); END IF;
    PERFORM pg_temp.api('immo_api_immo_reminders_snooze', jsonb_build_object('reminder_key', v_key, 'until', (CURRENT_DATE + 4)::text), 1120);
    PERFORM pg_temp.api('immo_api_immo_reminders_dismiss', jsonb_build_object('reminder_key', v_key, 'reason', 'ok'), 1120);
    PERFORM pg_temp.api('immo_api_immo_deadlines_done', jsonb_build_object('id', v_dl, 'note', 'erledigt'), 1120);
    v := pg_temp.api('immo_api_immo_recommendations_list', jsonb_build_object('owner_id', v_oa), 1120);
    v := pg_temp.api('immo_api_immo_recommendations_refresh', jsonb_build_object('owner_id', v_oa), 1120);
    INSERT INTO recommendations_immo (source_code, category_code, entity_type, entity_id, owner_id, title, status_code) VALUES ('rule', (SELECT category_code FROM recommendation_rules_immo LIMIT 1), 'contract', v_c, v_oa, 'Test', 'open') RETURNING id INTO v_rec;
    PERFORM pg_temp.api('immo_api_immo_recommendations_decide', jsonb_build_object('id', v_rec, 'decision', 'dismissed', 'note', 'passt nicht'), 1120);
    PERFORM pg_temp.expect_fail(format($q$SELECT immo_api('immo_api_immo_deadlines_save', '{"entity_type":"contract","entity_id":%s,"due_on":"2027-01-01"}'::jsonb, 1120)$q$, v_cb), 'IMMO_FORBIDDEN');
    RAISE NOTICE 'OK 710.5 Klärungen, Fristen, Notizen, Erinnerungen und Empfehlungen über die API, fremder Geltungsbereich abgelehnt';

    -- 6. Schriftverkehr
    INSERT INTO parties_immo (party_type_code) VALUES ('natural_person') RETURNING id INTO v_t;
    INSERT INTO party_names_immo (party_id, name, valid_from) VALUES (v_t, 'Mieter API', DATE '2020-01-01');
    INSERT INTO party_addresses_immo (party_id, address_type_code, street, zipcode, city, valid_from) VALUES (v_t, 'main', 'Mieterweg 7', '15344', 'Strausberg', DATE '2020-01-01');
    INSERT INTO party_contacts_immo (party_id, contact_type_code, value, valid_from) VALUES (v_t, 'email', 'mieter.api@example.org', DATE '2020-01-01');
    INSERT INTO contract_parties_immo (contract_id, party_id, role_type_code, is_primary, valid_from) VALUES (v_c, v_t, 'tenant', true, DATE '2025-01-01');
    PERFORM pg_temp.api('immo_api_immo_party_channel_save', jsonb_build_object('party_id', v_t, 'channel_code', 'email', 'consent_status_code', 'given'), 1120);
    v := pg_temp.api('immo_api_immo_templates_save', jsonb_build_object('code', 'p6_api', 'name', 'API-Vorlage', 'letter_type_code', 'circular', 'owner_id', v_oa, 'subject', 'Hinweis', 'body', '<p>Hallo <%tenant_name%></p>'));
    v_tpl := (v ->> 'id')::bigint;
    PERFORM pg_temp.api('immo_api_immo_templates_review', jsonb_build_object('template_id', v_tpl, 'reviewed_by', 'RA Muster'));
    v := pg_temp.api('immo_api_immo_templates_list', jsonb_build_object('owner_id', v_oa), 1120);
    v := pg_temp.api('immo_api_immo_templates_preview', jsonb_build_object('template_id', v_tpl, 'entity', jsonb_build_object('contract_id', v_c)), 1120);
    v := pg_temp.api('immo_api_immo_communication_draft', jsonb_build_object('template_id', v_tpl, 'entity', jsonb_build_object('contract_id', v_c)), 1120);
    v_com := (v ->> 'communication_id')::bigint;
    PERFORM pg_temp.api('immo_api_immo_communication_update', jsonb_build_object('communication_id', v_com, 'subject', 'Hinweis geändert'), 1120);
    v := pg_temp.api('immo_api_immo_communication_send', jsonb_build_object('communication_id', v_com, 'channel_code', 'email', 'mark_sent', true, 'sent_at', '2026-12-04T10:00:00+01'), 1120);
    IF NOT (v ->> 'sent')::boolean THEN RAISE EXCEPTION 'Versand über API: %', left(v::text, 400); END IF;
    v_did := (v ->> 'dispatch_id')::bigint;
    v := pg_temp.api('immo_api_immo_dispatch_status', jsonb_build_object('dispatch_id', v_did), 1120);
    v := pg_temp.api('immo_api_immo_dispatch_status', jsonb_build_object('dispatch_id', v_did, 'event', jsonb_build_object('event_code', 'delivered', 'event_at', '2026-12-05T08:00:00+01')), 1120);
    v := pg_temp.api('immo_api_immo_dispatch_receipt', jsonb_build_object('dispatch_id', v_did), 1120);
    IF (v ->> 'legal_receipt_at')::timestamptz::date <> DATE '2026-12-07' THEN RAISE EXCEPTION 'Zugang über API: %', v; END IF;
    v := pg_temp.api('immo_api_immo_communication_get', jsonb_build_object('communication_id', v_com), 1120);
    v := pg_temp.api('immo_api_immo_communication_receive', jsonb_build_object('subject', 'Antwort', 'body_text', 'Danke', 'entity', jsonb_build_object('contract_id', v_c), 'sender_party_id', v_t), 1120);
    v := pg_temp.api('immo_api_immo_communication_list', jsonb_build_object('entity_type', 'contract', 'entity_id', v_c), 1120);
    IF (v ->> 'total')::int < 2 THEN RAISE EXCEPTION 'Akte: %', left(v::text, 300); END IF;
    v := pg_temp.api('immo_api_immo_communication_batch', jsonb_build_object('template_id', v_tpl, 'selection', jsonb_build_object('contract_ids', jsonb_build_array(v_c))), 1120);
    v_batch := (v ->> 'batch_id')::integer;
    IF v_batch IS NULL THEN v := pg_temp.api('immo_api_immo_communication_batch', jsonb_build_object('template_id', v_tpl, 'selection', jsonb_build_object('contract_ids', jsonb_build_array(v_c)), 'serial', true), 1120); v_batch := (v ->> 'batch_id')::integer; END IF;
    v := pg_temp.api('immo_api_immo_communication_batch', jsonb_build_object('batch_id', v_batch, 'channel_code', 'email'), 1120);
    PERFORM pg_temp.expect_fail(format($q$SELECT immo_api('immo_api_immo_communication_send', '{"communication_id":%s}'::jsonb, 1121)$q$, v_com), 'IMMO_FORBIDDEN');
    PERFORM pg_temp.expect_fail($q$SELECT immo_api('immo_api_immo_settlement_evidence', '{"settlement_id":0}'::jsonb, 1119)$q$, 'IMMO_NOT_FOUND');
    RAISE NOTICE 'OK 710.6 Schriftverkehr über die API: Vorlage, Entwurf, Versand, Rückmeldung, Zugang, Eingang, Akte, Serienbrief';
END
$$;
ROLLBACK;
