-- 704-p6-auslesung-uebernahme.sql: Paket 6, Auslesung -> Vorschlag -> Übernahme mit Herkunftsnachweis, Entscheidungen, Formularvorbelegung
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
DO $$
DECLARE
    v_p integer; v_o integer; v_ext text; v jsonb; v_dok integer; v_job bigint; v_c integer; v_x bigint; v_fs integer; v_fn integer; v_ft integer;
    v_old date; r record; v_n integer; v_f jsonb;
BEGIN
    PERFORM set_config('oserp.employee_id', '1119', true);
    INSERT INTO parties_immo (party_type_code) VALUES ('natural_person') RETURNING id INTO v_p;
    INSERT INTO party_names_immo (party_id, name, valid_from) VALUES (v_p, 'Mustermann (Test P6 Auslesung)', DATE '2020-01-01');
    INSERT INTO owners_immo (party_id, code, short_name, management_type_code, valid_from) VALUES (v_p, 'P6-AUS', 'Eigentümer Auslesung', 'own', DATE '2020-01-01') RETURNING id INTO v_o;
    INSERT INTO contracts_immo (contract_type_code, title, owner_id, valid_from, term_type_code) VALUES ('lease_residential', 'Vertrag Auslesung', v_o, DATE '2020-01-01', 'open_ended') RETURNING id INTO v_c;
    DELETE FROM settings_immo WHERE setting_code = 'ai_enabled';
    INSERT INTO settings_immo (setting_code, value_text, valid_from) VALUES ('ai_enabled', 'true', DATE '2020-01-01');
    SELECT code INTO v_ext FROM ai_providers_immo WHERE is_external AND active ORDER BY sort, code LIMIT 1;
    PERFORM immo_ai_consent_accept(v_o, 'document_upload', false, 'Test');
    PERFORM immo_ai_agreement_save(jsonb_build_object('owner_id', v_o, 'provider_code', v_ext, 'agreement_kind', 'avv', 'transfer_basis_code', 'scc', 'signed_on', '2026-01-01', 'valid_from', '2026-01-01'));
    v_dok := (immo_document_register(jsonb_build_object('file_hash', repeat('e1', 32), 'title', 'Mietvertrag', 'document_type_code', 'lease_contract', 'owner_id', v_o,
                'text_content', 'Mietvertrag. Mietbeginn 01.03.2026. Unterschrieben am 15.02.2026. Kündigungsfrist 3 Monate.'))->>'document_id')::integer;
    SELECT (immo_ai_enqueue('extract', ARRAY[v_dok], jsonb_build_object('owner_id', v_o, 'provider_code', v_ext, 'confirm_extra', true,
            'existing', jsonb_build_object('contracts_immo', v_c))) ->> 'job_id')::bigint INTO v_job;
    PERFORM immo_ai_claim('w1', 5);

    -- 1. Ergebnis ist ein Vorschlag, Fachdaten unverändert
    SELECT valid_from INTO v_old FROM contracts_immo WHERE id = v_c;
    v := immo_ai_finish(v_job, jsonb_build_object('ok', true, 'response', jsonb_build_object('fields', jsonb_build_array(
            jsonb_build_object('key', 'contract_start', 'value', '2026-03-01', 'confidence', 0.99, 'page', 1, 'quote', 'Mietbeginn 01.03.2026'),
            jsonb_build_object('key', 'signed_on', 'value', '2026-02-15', 'confidence', 0.9, 'page', 1, 'quote', 'Unterschrieben am 15.02.2026'),
            jsonb_build_object('key', 'notice_months', 'value', '3', 'confidence', 0.8, 'page', 1, 'quote', 'Kündigungsfrist 3 Monate'),
            jsonb_build_object('key', 'term_type', 'value', 'unerfunden', 'confidence', 0.8, 'quote', 'nichts')))),
         jsonb_build_object('model', 'claude-sonnet-5'));
    IF v ->> 'status_code' <> 'done' THEN RAISE EXCEPTION 'Abschluss: %', v; END IF;
    SELECT id INTO v_x FROM ai_extractions_immo WHERE job_id = v_job;
    IF (SELECT valid_from FROM contracts_immo WHERE id = v_c) <> v_old THEN RAISE EXCEPTION 'Fachdaten vor der Entscheidung verändert'; END IF;
    IF (SELECT count(*) FROM ai_extraction_fields_immo WHERE extraction_id = v_x AND decision_code = 'pending') < 3 THEN RAISE EXCEPTION 'Felder: %', immo_extraction_get(v_x); END IF;
    -- ohne Entscheidung wird auch bei hohem Vertrauen nichts geschrieben
    v := immo_extraction_apply(v_x, '[]'::jsonb);
    IF (v -> 'data' ->> 'applied')::int <> 0 AND (v ->> 'applied')::int <> 0 THEN RAISE EXCEPTION 'Ohne Entscheidung geschrieben: %', v; END IF;
    IF (SELECT valid_from FROM contracts_immo WHERE id = v_c) <> v_old THEN RAISE EXCEPTION 'Ohne Entscheidung geschrieben'; END IF;
    RAISE NOTICE 'OK 704.1 Ergebnis nur als Vorschlag, ohne Entscheidung nichts geschrieben';

    -- 2. Ungültige Entscheidungen
    PERFORM pg_temp.expect_fail(format($q$SELECT immo_extraction_apply(%s, '[{"decision":"zauber","field_id":1}]'::jsonb)$q$, v_x), 'IMMO_PARAM');
    PERFORM pg_temp.expect_fail(format($q$SELECT immo_extraction_apply(%s, '[{"decision":"accepted"}]'::jsonb)$q$, v_x), 'IMMO_PARAM');
    PERFORM pg_temp.expect_fail(format($q$SELECT immo_extraction_apply(%s, '[{"decision":"edited","field_id":%s}]'::jsonb)$q$, v_x,
        (SELECT id FROM ai_extraction_fields_immo WHERE extraction_id = v_x AND field_key = 'contract_start')), 'IMMO_PARAM');
    RAISE NOTICE 'OK 704.2 Ungültige Entscheidungen abgelehnt';

    -- 3. Annehmen, Ändern, Ablehnen -> Übernahme mit Herkunft
    v := immo_extraction_apply(v_x, jsonb_build_array(
        jsonb_build_object('field_id', (SELECT id FROM ai_extraction_fields_immo WHERE extraction_id = v_x AND field_key = 'contract_start'), 'decision', 'edited', 'user_value', '2026-04-01'),
        jsonb_build_object('field_id', (SELECT id FROM ai_extraction_fields_immo WHERE extraction_id = v_x AND field_key = 'signed_on'), 'decision', 'accepted'),
        jsonb_build_object('field_id', (SELECT id FROM ai_extraction_fields_immo WHERE extraction_id = v_x AND field_key = 'notice_months'), 'decision', 'rejected')));
    v := COALESCE(v -> 'data', v);
    IF (v ->> 'applied')::int < 2 OR jsonb_array_length(v -> 'failed') <> 0 THEN RAISE EXCEPTION 'Übernahme: %', v; END IF;
    IF (SELECT valid_from FROM contracts_immo WHERE id = v_c) <> DATE '2026-04-01' THEN RAISE EXCEPTION 'Geänderter Wert nicht geschrieben'; END IF;
    IF (SELECT signed_on FROM contracts_immo WHERE id = v_c) <> DATE '2026-02-15' THEN RAISE EXCEPTION 'Angenommener Wert nicht geschrieben'; END IF;
    IF (SELECT notice_months FROM contracts_immo WHERE id = v_c) IS NOT NULL THEN RAISE EXCEPTION 'Abgelehnter Wert geschrieben'; END IF;
    SELECT * INTO r FROM value_sources_immo WHERE target_table = 'contracts_immo' AND target_id = v_c AND target_column = 'valid_from';
    IF NOT FOUND OR r.source_code <> 'ai_confirmed' OR r.extraction_field_id IS NULL OR r.document_id <> v_dok OR r.quote IS NULL OR r.previous_value_text IS NULL THEN RAISE EXCEPTION 'Herkunftsnachweis: %', to_jsonb(r); END IF;
    IF NOT EXISTS (SELECT 1 FROM value_sources_immo WHERE target_table = 'contracts_immo' AND target_id = v_c AND target_column = 'signed_on') THEN RAISE EXCEPTION 'Herkunft signed_on fehlt'; END IF;
    IF NOT EXISTS (SELECT 1 FROM document_links_immo WHERE document_id = v_dok AND entity_id = v_c) THEN RAISE EXCEPTION 'Dokument nicht mit dem Vertrag verknüpft'; END IF;
    IF (SELECT status_code FROM ai_extractions_immo WHERE id = v_x) NOT IN ('applied', 'partially_applied') THEN RAISE EXCEPTION 'Zustand Auslesung'; END IF;
    RAISE NOTICE 'OK 704.3 Übernahme mit Herkunftsnachweis (Wert, Zitat, alter Wert, Dokument)';

    -- 4. Zweite Übernahme desselben Felds ändert nichts mehr
    v := immo_extraction_apply(v_x, '[]'::jsonb);
    SELECT count(*) INTO v_n FROM value_sources_immo WHERE target_table = 'contracts_immo' AND target_id = v_c AND target_column = 'valid_from';
    IF v_n <> 1 THEN RAISE EXCEPTION 'Herkunft doppelt: %', v_n; END IF;
    RAISE NOTICE 'OK 704.4 Wiederholte Übernahme ist idempotent';

    -- 5. Nicht vereinbarte Zielspalte wird nie beschrieben
    IF immo_extraction_target_allowed('contracts_immo', 'owner_id') AND NOT EXISTS (SELECT 1 FROM extraction_targets_immo WHERE table_name = 'contracts_immo' AND column_name = 'owner_id')
       AND NOT EXISTS (SELECT 1 FROM document_type_fields_immo WHERE target_table = 'contracts_immo' AND target_column = 'owner_id') THEN RAISE EXCEPTION 'owner_id darf nicht Ziel sein'; END IF;
    IF immo_extraction_target_allowed('contracts_immo; drop table x', 'id') THEN RAISE EXCEPTION 'Injektion'; END IF;
    RAISE NOTICE 'OK 704.5 Zielspalten nur nach Vereinbarung';

    -- 6. Formularvorbelegung: Bestand, Auslesung mit Zitat; fehlende Pflichtfelder gemeldet; nichts wird geschrieben
    v := immo_form_prefill('lease_create', jsonb_build_object('id', v_c), ARRAY[v_dok]);
    IF NOT (v ->> 'ok')::boolean THEN RAISE EXCEPTION 'form_prefill: %', v; END IF;
    v := COALESCE(v -> 'data', v);
    SELECT x INTO v_f FROM jsonb_array_elements(v -> 'fields') x WHERE x ->> 'key' = 'signed_on';
    IF v_f IS NULL OR (v_f ->> 'value') <> '2026-02-15' THEN RAISE EXCEPTION 'Vorbelegung signed_on: %', v -> 'fields'; END IF;
    IF NOT (v -> 'missing') ? 'unit_id' THEN RAISE EXCEPTION 'Fehlende Pflichtfelder: %', v -> 'missing'; END IF;
    RAISE NOTICE 'OK 704.6 Formularvorbelegung aus Bestand und Auslesung, fehlende Pflichtfelder gemeldet';
END
$$;
ROLLBACK;
