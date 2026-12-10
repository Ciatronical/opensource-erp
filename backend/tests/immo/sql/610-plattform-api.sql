-- 610-plattform-api.sql: Paket 5, API über immo_api (Eintrittspunkt, Rechte, Rückgaben)
-- Frei erfundene Daten.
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
    v jsonb; v_e1 integer := 1119; v_e2 integer := 1120; v_n integer; v_batch integer; r record; v_o integer; v_party integer;
BEGIN
    DELETE FROM user_scopes_immo;
    -- Eintragen wie das Seed (Vorlage aus dem Katalog)
    INSERT INTO api_functions_immo (function_name, name, min_role_code, writes, sort, is_system)
    SELECT c.function_name, c.name, c.min_role_code, c.writes, c.sort, true FROM immo_platform_api_catalog() c ON CONFLICT (function_name) DO NOTHING;
    -- jede freigegebene Funktion existiert
    FOR r IN SELECT function_name FROM immo_platform_api_catalog() LOOP
        IF to_regprocedure(r.function_name || '(jsonb)') IS NULL THEN RAISE EXCEPTION 'Funktion fehlt: %', r.function_name; END IF;
    END LOOP;
    IF (SELECT count(*) FROM immo_platform_api_catalog()) < 45 THEN RAISE EXCEPTION 'Katalog zu klein'; END IF;

    -- unbekannte Funktion
    PERFORM pg_temp.expect_fail($q$SELECT immo_api('immo_api_gibt_es_nicht', '{}'::jsonb, 1119)$q$, 'IMMO_FUNCTION_UNKNOWN');
    -- ohne Benutzer
    PERFORM pg_temp.expect_fail($q$SELECT immo_api('immo_api_get_legal_params', '{}'::jsonb, NULL)$q$, 'IMMO_FORBIDDEN');

    -- Lesen, offener Mandant
    v := immo_api('immo_api_get_legal_params', '{"region_code":"DE"}'::jsonb, v_e1);
    IF NOT (v ->> 'ok')::boolean THEN RAISE EXCEPTION 'getLegalParams: %', v; END IF;
    v := immo_api('immo_api_get_my_permissions', '{}'::jsonb, v_e1);
    IF NOT (v ->> 'ok')::boolean THEN RAISE EXCEPTION 'getMyPermissions: %', v; END IF;
    v := immo_api('immo_api_get_immo_settings', '{}'::jsonb, v_e1);
    IF NOT (v ->> 'ok')::boolean THEN RAISE EXCEPTION 'getImmoSettings: %', v; END IF;
    v := immo_api('immo_api_save_immo_setting', '{"code":"import_max_rows","value":"1000","reason":"Test"}'::jsonb, v_e1);
    IF NOT (v ->> 'ok')::boolean OR immo_setting_num('import_max_rows') <> 1000 THEN RAISE EXCEPTION 'saveImmoSetting: %', v; END IF;
    v := immo_api('immo_api_get_platform_selfcheck', '{}'::jsonb, v_e1);
    IF NOT (v ->> 'ok')::boolean THEN RAISE EXCEPTION 'selfcheck: %', v; END IF;
    v := immo_api('immo_api_get_import_kinds', '{}'::jsonb, v_e1);
    IF jsonb_array_length(v -> 'kinds') < 9 THEN RAISE EXCEPTION 'kinds'; END IF;
    v := immo_api('immo_api_get_setup_templates', '{"mode":"create_building"}'::jsonb, v_e1);
    IF jsonb_array_length(v -> 'templates') < 1 THEN RAISE EXCEPTION 'templates'; END IF;
    v := immo_api('immo_api_get_legal_notices', '{"scope_code":"activation"}'::jsonb, v_e1);
    IF jsonb_array_length(v -> 'notices') <> 1 THEN RAISE EXCEPTION 'notices'; END IF;
    v := immo_api('immo_api_acknowledge_legal_notice', jsonb_build_object('notice_id', (v -> 'notices' -> 0 ->> 'id')::integer), v_e1);
    IF NOT (v ->> 'ok')::boolean THEN RAISE EXCEPTION 'acknowledge: %', v; END IF;
    v := immo_api('immo_api_get_audit_log', '{"limit":5}'::jsonb, v_e1);
    IF NOT (v ->> 'ok')::boolean THEN RAISE EXCEPTION 'audit: %', v; END IF;
    v := immo_api('immo_api_get_number_ranges', '{}'::jsonb, v_e1);
    IF NOT (v ->> 'ok')::boolean THEN RAISE EXCEPTION 'ranges: %', v; END IF;
    v := immo_api('immo_api_get_roles', '{}'::jsonb, v_e1);
    IF NOT (v ->> 'ok')::boolean THEN RAISE EXCEPTION 'roles: %', v; END IF;
    v := immo_api('immo_api_get_retention_due', '{}'::jsonb, v_e1);
    IF NOT (v ->> 'ok')::boolean THEN RAISE EXCEPTION 'retention: %', v; END IF;
    v := immo_api('immo_api_get_compliance_rules', '{}'::jsonb, v_e1);
    IF NOT (v ->> 'ok')::boolean THEN RAISE EXCEPTION 'rules: %', v; END IF;

    -- Import über die API (Start, Laden, Prüfen, Vorschau)
    v := immo_api('immo_api_start_import', '{"target_kind_code":"buildings","format_code":"csv","file_hash":"hash-p5-api-1"}'::jsonb, v_e1);
    v_batch := (v ->> 'batch_id')::integer;
    v := immo_api('immo_api_load_import_rows', jsonb_build_object('batch_id', v_batch, 'rows', '[{"name":"P5 API Haus","street":"Beispielstraße 9","zipcode":"00000"}]'::jsonb), v_e1);
    IF (v ->> 'loaded')::integer <> 1 THEN RAISE EXCEPTION 'load: %', v; END IF;
    v := immo_api('immo_api_validate_import', jsonb_build_object('batch_id', v_batch), v_e1);
    IF (v ->> 'valid')::integer <> 1 THEN RAISE EXCEPTION 'validate: %', v; END IF;
    v := immo_api('immo_api_apply_import', jsonb_build_object('batch_id', v_batch, 'dry_run', true), v_e1);
    IF (v ->> 'insert')::integer <> 1 THEN RAISE EXCEPTION 'apply: %', v; END IF;
    v := immo_api('immo_api_apply_import', jsonb_build_object('batch_id', v_batch, 'dry_run', false), v_e1);
    IF NOT EXISTS (SELECT 1 FROM buildings_immo WHERE name = 'P5 API Haus') THEN RAISE EXCEPTION 'Haus nicht angelegt'; END IF;
    v := immo_api('immo_api_rollback_import', jsonb_build_object('batch_id', v_batch), v_e1);
    IF EXISTS (SELECT 1 FROM buildings_immo WHERE name = 'P5 API Haus') THEN RAISE EXCEPTION 'Haus nach Rücknahme'; END IF;

    -- Rechte durchsetzen: e1 Administrator, e2 nur lesend (Rolle readonly)
    PERFORM set_config('oserp.employee_id', v_e1::text, true);
    PERFORM immo_user_scope_save(v_e1, 'admin', NULL, NULL, NULL, DATE '2020-01-01', NULL);
    PERFORM immo_user_scope_save(v_e2, 'readonly', NULL, NULL, NULL, DATE '2020-01-01', NULL);
    v := immo_api('immo_api_get_legal_params', '{}'::jsonb, v_e2);
    IF NOT (v ->> 'ok')::boolean THEN RAISE EXCEPTION 'readonly darf lesen: %', v; END IF;
    PERFORM pg_temp.expect_fail($q$SELECT immo_api('immo_api_save_immo_setting', '{"code":"import_max_rows","value":"5","reason":"x"}'::jsonb, 1120)$q$, 'IMMO_FORBIDDEN');
    PERFORM pg_temp.expect_fail($q$SELECT immo_api('immo_api_start_import', '{"target_kind_code":"buildings","format_code":"csv","file_hash":"h2"}'::jsonb, 1120)$q$, 'IMMO_FORBIDDEN');
    PERFORM pg_temp.expect_fail($q$SELECT immo_api('immo_api_create_demo_data', '{}'::jsonb, 1120)$q$, 'IMMO_FORBIDDEN');
    PERFORM pg_temp.expect_fail($q$SELECT immo_api('immo_api_get_roles', '{}'::jsonb, 1120)$q$, 'IMMO_FORBIDDEN');
    PERFORM pg_temp.expect_fail($q$SELECT immo_api('immo_api_execute_erasure', '{"request_id":1}'::jsonb, 1120)$q$, 'IMMO_FORBIDDEN');
    -- Administrator darf weiterhin
    v := immo_api('immo_api_get_audit_log', '{"limit":3}'::jsonb, v_e1);
    IF NOT (v ->> 'ok')::boolean THEN RAISE EXCEPTION 'admin audit: %', v; END IF;
    -- Fehlercodes des Fachpakets kommen durch
    PERFORM pg_temp.expect_fail($q$SELECT immo_api('immo_api_get_import_batch', '{"batch_id":-5}'::jsonb, 1119)$q$, 'IMMO_NOT_FOUND');
    RAISE NOTICE 'OK 610-plattform-api';
END $$;
ROLLBACK;
