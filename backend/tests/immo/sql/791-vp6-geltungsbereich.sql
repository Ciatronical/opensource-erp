-- 791-vp6-geltungsbereich.sql: Gegenprüfung Paket 6, ein Mitarbeiter mit Geltungsbereich nur auf Eigentümer A darf nichts von Eigentümer B sehen oder ändern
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
    RAISE EXCEPTION 'Erwartete Ablehnung blieb aus: %', left(p_sql, 200);
END
$f$;
DO $$
DECLARE
    v jsonb; v_p1 integer; v_p2 integer; v_oa integer; v_ob integer; v_ext text; v_da integer; v_db integer; v_link bigint; v_cb integer; v_job bigint; v_x bigint; v_n integer; v_dl integer;
BEGIN
    PERFORM set_config('oserp.employee_id', '1119', true);
    DELETE FROM settings_immo WHERE setting_code IN ('ai_enabled', 'default_region_code');
    INSERT INTO settings_immo (setting_code, value_text, valid_from) VALUES ('ai_enabled', 'true', DATE '2020-01-01'), ('default_region_code', 'DE-BB', DATE '2020-01-01');
    INSERT INTO parties_immo (party_type_code) VALUES ('natural_person') RETURNING id INTO v_p1;
    INSERT INTO party_names_immo (party_id, name, valid_from) VALUES (v_p1, 'Eigentümer A (Test vp6)', DATE '2020-01-01');
    INSERT INTO owners_immo (party_id, code, short_name, management_type_code, valid_from) VALUES (v_p1, 'VP6-A', 'A', 'own', DATE '2020-01-01') RETURNING id INTO v_oa;
    INSERT INTO parties_immo (party_type_code) VALUES ('natural_person') RETURNING id INTO v_p2;
    INSERT INTO party_names_immo (party_id, name, valid_from) VALUES (v_p2, 'Eigentümer B (Test vp6)', DATE '2020-01-01');
    INSERT INTO owners_immo (party_id, code, short_name, management_type_code, valid_from) VALUES (v_p2, 'VP6-B', 'B', 'own', DATE '2020-01-01') RETURNING id INTO v_ob;
    PERFORM immo_user_scope_save(1119, 'admin', NULL, NULL, NULL, DATE '2020-01-01', NULL);
    PERFORM immo_user_scope_save(1120, 'manager', v_oa, NULL, NULL, DATE '2020-01-01', NULL);
    SELECT code INTO v_ext FROM ai_providers_immo WHERE is_external AND active ORDER BY sort, code LIMIT 1;
    -- Einwilligung und Vertrag für beide Eigentümer, damit nur die Rechte entscheiden
    PERFORM immo_ai_consent_accept(v_oa, 'document_upload', false, 'Test');
    PERFORM immo_ai_consent_accept(v_ob, 'document_upload', false, 'Test');
    PERFORM immo_ai_agreement_save(jsonb_build_object('provider_code', v_ext, 'agreement_kind', 'avv', 'transfer_basis_code', 'scc', 'signed_on', '2026-01-01', 'valid_from', '2026-01-01'));
    v_da := (immo_document_register(jsonb_build_object('file_hash', repeat('b1', 32), 'title', 'Rechnung A', 'document_type_code', 'utility_invoice', 'owner_id', v_oa, 'text_content', 'Geheimnummer Alpha'))->>'document_id')::integer;
    v_db := (immo_document_register(jsonb_build_object('file_hash', repeat('b2', 32), 'title', 'Rechnung B', 'document_type_code', 'utility_invoice', 'owner_id', v_ob, 'text_content', 'Geheimnummer Beta'))->>'document_id')::integer;
    v_link := immo_document_link(v_db, 'owner', v_ob, 'attachment');
    INSERT INTO contracts_immo (contract_type_code, title, owner_id, status_code, valid_from, term_type_code) VALUES ('lease_residential', 'Vertrag B', v_ob, 'active', DATE '2025-01-01', 'open_ended') RETURNING id INTO v_cb;

    -- KI-Auftrag: der Eigentümer in der Nutzlast darf nicht gegen den Eigentümer des Dokuments ausgespielt werden
    PERFORM pg_temp.expect_fail(format($q$SELECT immo_api('immo_api_immo_ai_enqueue', '{"kind":"extract","document_ids":[%s],"owner_id":%s,"context":{"provider_code":"%s","owner_id":%s}}'::jsonb, 1120)$q$, v_db, v_oa, v_ext, v_oa), 'IMMO_');
    PERFORM pg_temp.expect_fail(format($q$SELECT immo_api('immo_api_immo_ai_enqueue', '{"kind":"extract","document_ids":[%s],"context":{"provider_code":"%s"}}'::jsonb, 1120)$q$, v_db, v_ext), 'IMMO_FORBIDDEN');
    SELECT count(*) INTO v_n FROM ai_jobs_immo WHERE document_id = v_db;
    IF v_n <> 0 THEN RAISE EXCEPTION 'KI-Auftrag für ein fremdes Dokument eingereiht'; END IF;
    -- eigenes Dokument geht
    v := immo_api('immo_api_immo_ai_enqueue', jsonb_build_object('kind', 'extract', 'document_ids', jsonb_build_array(v_da), 'context', jsonb_build_object('provider_code', v_ext)), 1120);
    IF NOT (v ->> 'ok')::boolean THEN RAISE EXCEPTION 'Eigener Auftrag: %', v; END IF;
    RAISE NOTICE 'OK 791.1 KI-Auftrag nur für Dokumente des eigenen Geltungsbereichs';

    -- Verknüpfung lösen
    PERFORM pg_temp.expect_fail(format($q$SELECT immo_api('immo_api_immo_documents_unlink', '{"link_id":%s}'::jsonb, 1120)$q$, v_link), 'IMMO_FORBIDDEN');
    IF (SELECT valid_to FROM document_links_immo WHERE id = v_link) IS NOT NULL THEN RAISE EXCEPTION 'Fremde Verknüpfung gelöst'; END IF;
    -- Suche und Auflistung zeigen nichts von B
    v := immo_api('immo_api_immo_documents_search', '{"query":"Geheimnummer"}'::jsonb, 1120);
    IF jsonb_array_length(v -> 'hits') <> 1 THEN RAISE EXCEPTION 'Suche zeigt fremde Dokumente: %', left(v::text, 300); END IF;
    -- Klärungspunkt an fremder Sache anlegen
    PERFORM pg_temp.expect_fail(format($q$SELECT immo_api('immo_api_immo_clarifications_create', '{"entity_type":"contract","entity_id":%s,"topic_code":"data_conflict","question":"x","answer_type_code":"text"}'::jsonb, 1120)$q$, v_cb), 'IMMO_FORBIDDEN');
    -- Dokument anlegen mit fremdem Eigentümer
    PERFORM pg_temp.expect_fail(format($q$SELECT immo_api('immo_api_immo_documents_upload', '{"file_hash":"%s","title":"x","document_type_code":"other","owner_id":%s}'::jsonb, 1120)$q$, repeat('b3', 32), v_ob), 'IMMO_FORBIDDEN');
    -- Dokument mit Hauptsache eines fremden Eigentümers anlegen
    PERFORM pg_temp.expect_fail(format($q$SELECT immo_api('immo_api_immo_documents_upload', '{"file_hash":"%s","title":"x","document_type_code":"other","owner_id":%s,"main_entity_type":"contract","main_entity_id":%s}'::jsonb, 1120)$q$, repeat('b4', 32), v_oa, v_cb), 'IMMO_FORBIDDEN');
    -- Verknüpfen des eigenen Dokuments mit einer fremden Sache
    PERFORM pg_temp.expect_fail(format($q$SELECT immo_api('immo_api_immo_documents_link', '{"document_id":%s,"entity_type":"contract","entity_id":%s}'::jsonb, 1120)$q$, v_da, v_cb), 'IMMO_FORBIDDEN');
    -- Formularvorbefüllung mit Dokument eines anderen Eigentümers
    PERFORM pg_temp.expect_fail(format($q$SELECT immo_api('immo_api_immo_forms_prefill', '{"form_code":"lease_create","document_ids":[%s]}'::jsonb, 1120)$q$, v_db), 'IMMO_FORBIDDEN');
    RAISE NOTICE 'OK 791.2 Fremde Verknüpfungen, Klärungen, Uploads, Vorbefüllung abgewiesen';
    -- Übernahme darf keinen Satz eines fremden Eigentümers ändern (Zielsatz kommt aus dem Kontext des Auftrags)
    v_dl := (immo_document_register(jsonb_build_object('file_hash', repeat('b5', 32), 'title', 'Mietvertrag A', 'document_type_code', 'lease_contract', 'owner_id', v_oa, 'text_content', 'Mietbeginn 01.03.2026'))->>'document_id')::integer;
    v := immo_api('immo_api_immo_ai_enqueue', jsonb_build_object('kind', 'extract', 'document_ids', jsonb_build_array(v_dl),
            'context', jsonb_build_object('provider_code', v_ext, 'confirm_extra', true, 'existing', jsonb_build_object('contracts_immo', v_cb))), 1120);
    v_job := (v ->> 'job_id')::bigint;
    IF v_job IS NULL THEN RAISE EXCEPTION 'Auftrag: %', v; END IF;
    PERFORM immo_api('immo_api_immo_ai_claim', '{"worker":"w","limit":50}'::jsonb, 1119);
    PERFORM immo_api('immo_api_immo_ai_finish', jsonb_build_object('job_id', v_job, 'result', jsonb_build_object('ok', true, 'response', jsonb_build_object('fields', jsonb_build_array(
            jsonb_build_object('key', 'contract_start', 'value', '2031-03-01', 'confidence', 0.95, 'page', 1, 'quote', 'Mietbeginn 01.03.2026')))), 'usage', jsonb_build_object('model', 'm')), 1119);
    SELECT id INTO v_x FROM ai_extractions_immo WHERE job_id = v_job;
    v := immo_api('immo_api_immo_ai_extraction_apply', jsonb_build_object('extraction_id', v_x, 'decisions', jsonb_build_array(
            jsonb_build_object('field_id', (SELECT id FROM ai_extraction_fields_immo WHERE extraction_id = v_x AND field_key = 'contract_start'), 'decision', 'accepted'))), 1120);
    IF (SELECT valid_from FROM contracts_immo WHERE id = v_cb) <> DATE '2025-01-01' THEN RAISE EXCEPTION 'Fremder Vertrag geändert: %', left(v::text, 400); END IF;
    IF jsonb_array_length(v -> 'failed') <> 1 THEN RAISE EXCEPTION 'Ablehnung nicht gemeldet: %', left(v::text, 400); END IF;
    RAISE NOTICE 'OK 791.3 Übernahme ändert keine Sätze fremder Eigentümer';

END
$$;
ROLLBACK;
