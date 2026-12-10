-- 911-s4-takt-fristen-fehler.sql: Stufe 2 Lose Enden (e) und (g): Wiederholfrist ohne Verschiebung (31.01. -> 28.02. -> 31.03.), feste Zeitzone für das Versanddatum,
-- Dublettensperre der KI-Aufträge, zentrale Übersetzung von Datenbankfehlern in immo_api. Frei erfundene Daten.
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
    v_p integer; v_o integer; v_c integer; v_dl bigint; v jsonb; v_next bigint; v_d date; v_ext text; v_dok integer; v_n integer; v_j1 jsonb; v_j2 jsonb; v_det text;
BEGIN
    PERFORM set_config('oserp.employee_id', '1119', true);
    INSERT INTO parties_immo (id, party_type_code) VALUES (98101, 'natural_person');
    INSERT INTO owners_immo (id, party_id, short_name, valid_from) VALUES (98101, 98101, 'Beispiel S4 Takt', '2000-01-01');
    v_o := 98101;
    INSERT INTO contracts_immo (contract_type_code, title, owner_id, valid_from) VALUES ('loan_in', 'Darlehen S4 Frist', v_o, '2026-01-01') RETURNING id INTO v_c;

    -- (e1) Monatsende: 31.01. -> 28.02. -> 31.03. (kein Abdriften auf den 28.)
    v_dl := immo_deadline_create(jsonb_build_object('entity_type', 'contract', 'entity_id', v_c, 'deadline_type_code', 'appointment', 'due_on', '2026-01-31', 'repeat_rule_code', 'monthly'));
    v := immo_deadline_done(v_dl, 'erledigt');
    v_next := (v ->> 'next_deadline_id')::bigint;
    SELECT due_on INTO v_d FROM deadlines_immo WHERE id = v_next;
    IF v_d <> DATE '2026-02-28' THEN RAISE EXCEPTION 'Februar: %', v_d; END IF;
    v := immo_deadline_done(v_next, 'erledigt');
    v_next := (v ->> 'next_deadline_id')::bigint;
    SELECT due_on INTO v_d FROM deadlines_immo WHERE id = v_next;
    IF v_d <> DATE '2026-03-31' THEN RAISE EXCEPTION 'März verschoben: % (erwartet 2026-03-31)', v_d; END IF;
    IF (SELECT repeat_anchor_on FROM deadlines_immo WHERE id = v_next) <> DATE '2026-01-31' THEN RAISE EXCEPTION 'Anker fehlt'; END IF;

    -- (e2) Versanddatum in fester Zeitzone: 31.03. 22:30 UTC ist in Berlin schon der 01.04.
    IF immo_local_date(timestamptz '2026-03-31 22:30:00+00') <> DATE '2026-04-01' THEN RAISE EXCEPTION 'Zeitzone Berlin: %', immo_local_date(timestamptz '2026-03-31 22:30:00+00'); END IF;
    IF immo_local_date(NULL) IS NOT NULL THEN RAISE EXCEPTION 'NULL bleibt NULL'; END IF;
    PERFORM immo_setting_set('send_timezone', 'Pacific/Honolulu', NULL, NULL, DATE '2020-01-01', 'Test');
    IF immo_local_date(timestamptz '2026-03-31 22:30:00+00') <> DATE '2026-03-31' THEN RAISE EXCEPTION 'Zeitzone Honolulu: %', immo_local_date(timestamptz '2026-03-31 22:30:00+00'); END IF;
    PERFORM immo_setting_set('send_timezone', 'Gibt/Es_Nicht', NULL, NULL, DATE '2020-01-02', 'Test');
    IF immo_local_date(timestamptz '2026-03-31 22:30:00+00') <> DATE '2026-04-01' THEN RAISE EXCEPTION 'ungültige Zone fällt auf Berlin zurück'; END IF;

    -- (e3) KI-Aufträge: gleicher Auftrag zweimal -> ein Auftrag, Verweis auf den bestehenden
    DELETE FROM settings_immo WHERE setting_code IN ('ai_enabled', 'default_region_code');
    INSERT INTO settings_immo (setting_code, value_text, valid_from) VALUES ('ai_enabled', 'true', DATE '2020-01-01'), ('default_region_code', 'DE-BB', DATE '2020-01-01');
    SELECT code INTO v_ext FROM ai_providers_immo WHERE is_external AND active ORDER BY sort, code LIMIT 1;
    PERFORM immo_ai_consent_accept(v_o, 'document_upload', false, 'Test');
    PERFORM immo_ai_agreement_save(jsonb_build_object('owner_id', v_o, 'provider_code', v_ext, 'agreement_kind', 'avv', 'transfer_basis_code', 'scc', 'signed_on', '2026-01-01', 'valid_from', '2026-01-01'));
    v_dok := (immo_document_register(jsonb_build_object('file_hash', repeat('c4', 32), 'title', 'Dublette Test', 'document_type_code', 'lease_contract', 'owner_id', v_o, 'text_content', 'Mietbeginn 01.03.2026'))->>'document_id')::integer;
    v_j1 := immo_ai_enqueue('extract', ARRAY[v_dok], jsonb_build_object('owner_id', v_o, 'provider_code', v_ext, 'confirm_extra', true));
    v_j2 := immo_ai_enqueue('extract', ARRAY[v_dok], jsonb_build_object('owner_id', v_o, 'provider_code', v_ext, 'confirm_extra', true));
    SELECT COUNT(*) INTO v_n FROM ai_jobs_immo WHERE document_id = v_dok AND kind_code = 'extract' AND status_code IN ('queued', 'running');
    IF v_n <> 1 THEN RAISE EXCEPTION 'Dublette: % Aufträge (%, %)', v_n, v_j1, v_j2; END IF;

    -- (g) zentrale Übersetzung: Fremdschlüssel, Eindeutigkeit, Datenfehler -> IMMO_*-Codes mit Feldbezug, ohne Rohmeldung und ohne Werte
    EXECUTE $f$CREATE FUNCTION immo_zz_test_fk(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $tb$
        BEGIN
            IF p ->> 'mode' = 'fk' THEN INSERT INTO owners_immo (party_id, short_name, valid_from) VALUES (999999991, 'Geheimwert', '2000-01-01');
            ELSIF p ->> 'mode' = 'dup' THEN INSERT INTO owners_immo (id, party_id, short_name, valid_from) VALUES (98101, 98101, 'Geheimwert', '2000-01-01');
            ELSIF p ->> 'mode' = 'type' THEN PERFORM (p ->> 'value')::integer;
            ELSIF p ->> 'mode' = 'null' THEN INSERT INTO owners_immo (party_id, short_name, valid_from) VALUES (98101, NULL, '2000-01-01');
            ELSE PERFORM immo_raise('param', 'Fachfehler bleibt', jsonb_build_object('field', 'x')); END IF;
            RETURN '{}'::jsonb;
        END $tb$ $f$;
    INSERT INTO api_functions_immo (function_name, name, min_role_code, writes, sort, active, is_system) VALUES ('immo_zz_test_fk', 'zzTestFk', 'readonly', false, 9999, true, false);
    PERFORM pg_temp.expect_fail($q$SELECT immo_api('immo_zz_test_fk', '{"mode":"fk"}'::jsonb, 1119)$q$, 'IMMO_REFERENCE');
    PERFORM pg_temp.expect_fail($q$SELECT immo_api('immo_zz_test_fk', '{"mode":"dup"}'::jsonb, 1119)$q$, 'IMMO_DUPLICATE');
    PERFORM pg_temp.expect_fail($q$SELECT immo_api('immo_zz_test_fk', '{"mode":"type","value":"abc"}'::jsonb, 1119)$q$, 'IMMO_INVALID_INPUT');
    PERFORM pg_temp.expect_fail($q$SELECT immo_api('immo_zz_test_fk', '{"mode":"null"}'::jsonb, 1119)$q$, 'IMMO_INVALID_INPUT');
    PERFORM pg_temp.expect_fail($q$SELECT immo_api('immo_zz_test_fk', '{"mode":"x"}'::jsonb, 1119)$q$, 'IMMO_PARAM');
    -- die Meldung darf den Wert nicht enthalten, das Detail nennt das Feld
    BEGIN
        PERFORM immo_api('immo_zz_test_fk', '{"mode":"fk"}'::jsonb, 1119);
    EXCEPTION WHEN OTHERS THEN
        IF SQLERRM LIKE '%Geheimwert%' OR SQLERRM LIKE '%999999991%' THEN RAISE EXCEPTION 'Meldung verrät den Wert: %', SQLERRM; END IF;
        GET STACKED DIAGNOSTICS v_det = PG_EXCEPTION_DETAIL;
        IF v_det LIKE '%999999991%' OR v_det NOT LIKE '%party_id%' THEN RAISE EXCEPTION 'Detail: %', v_det; END IF;
    END;
    RAISE NOTICE 'OK s4-takt-fristen-fehler';
END $$;
ROLLBACK;
