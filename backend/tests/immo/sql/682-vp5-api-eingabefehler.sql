-- 682-vp5-api-eingabefehler.sql: Gegenprüfung Paket 5, jede API-Aktion mit kaputten Eingaben (falsche Typen, NULL, leere und fremde Nutzlasten):
-- erlaubt sind nur IMMO_-Fehler, nie ein PostgreSQL-Rohfehler. Dazu: nicht freigegebene Funktionen und Einschleusungsversuche über den Funktionsnamen.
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
INSERT INTO api_functions_immo (function_name, name, min_role_code, writes, sort, is_system)
SELECT c.function_name, c.name, c.min_role_code, c.writes, c.sort, true FROM immo_platform_api_catalog() c ON CONFLICT (function_name) DO NOTHING;
DO $$
DECLARE r record; pl jsonb; v_msg text; v_n int := 0; v_bad int := 0;
 pls jsonb[] := ARRAY['{}','null','[]','"x"','5','{"owner_id":"abc"}','{"building_id":"1.5x"}','{"date":"kein-datum"}','{"valid_from":"2026-13-45"}',
   '{"entity_id":"abc","entity_type":"party"}','{"entity_type":null,"entity_id":null}','{"entity_type":"x","entity_id":1}','{"request_id":"z"}','{"batch_id":"q"}','{"draft_id":-5}','{"finding_id":999999999999}',
   '{"actions":"x","role_code":"admin"}','{"actions":5}','{"actions":[1,{"a":2}],"role_code":"admin"}','{"rows":"x","batch_id":1}','{"rows":5,"batch_id":1}','{"limit":"x"}','{"from":"gestern"}','{"record_id":"x"}',
   '{"key":"nope"}','{"key":null}','{"code":null,"value":null}','{"code":"import_max_rows","value":{"a":1}}','{"rule_id":"x"}','{"rule_id":999999}','{"role_code":null}','{"party_id":"x"}','{"party_id":-1}',
   '{"employee_id":"x"}','{"start_value":"x","code":"abc","pattern":"{N4}"}','{"step":"x"}','{"notice_id":"x"}','{"run_id":"x"}','{"disabled":"vielleicht","rule_id":1}','{"region_code":"XX-ZZ"}','{"region_code":""}',
   '{"value":[1],"key":"immo.558.cap_pct","reason":"abcdefghijklmnop"}','{"definition":"x","code":"t","name":"t"}','{"mapping":"x","options":5,"code":"c","name":"n"}']::jsonb[];
BEGIN
 FOR r IN SELECT function_name FROM immo_platform_api_catalog() ORDER BY 1 LOOP
  FOREACH pl IN ARRAY pls LOOP
   v_n := v_n + 1;
   BEGIN
     PERFORM immo_api(r.function_name, pl, 1119);
   EXCEPTION WHEN OTHERS THEN
     v_msg := SQLERRM;
     IF v_msg NOT LIKE 'IMMO\_%' THEN v_bad := v_bad + 1; RAISE EXCEPTION 'Rohfehler statt IMMO_-Fehler: % % -> [%] %', r.function_name, pl, SQLSTATE, left(v_msg,100); END IF;
   END;
  END LOOP;
 END LOOP;
 IF v_n < 2000 OR v_bad <> 0 THEN RAISE EXCEPTION 'Fuzz: % Aufrufe, % Rohfehler', v_n, v_bad; END IF;
END $$;
-- nicht freigegebene Funktionen und Einschleusungsversuche
DO $$
BEGIN
    PERFORM pg_temp.expect_fail($q$SELECT immo_api('immo_audit_purge', '{}'::jsonb, 1119)$q$, 'IMMO_FUNCTION_UNKNOWN');
    PERFORM pg_temp.expect_fail($q$SELECT immo_api('immo_anonymize_party', '{}'::jsonb, 1119)$q$, 'IMMO_FUNCTION_UNKNOWN');
    PERFORM pg_temp.expect_fail($q$SELECT immo_api('immo_api_get_my_permissions(jsonb); DROP TABLE audit_logs_immo; SELECT immo_api_get_my_permissions', '{}'::jsonb, 1119)$q$, 'IMMO_FUNCTION_UNKNOWN');
    PERFORM pg_temp.expect_fail($q$SELECT immo_api('pg_sleep', '{}'::jsonb, 1119)$q$, 'IMMO_FUNCTION_UNKNOWN');
    PERFORM pg_temp.expect_fail($q$SELECT immo_api(NULL, '{}'::jsonb, 1119)$q$, 'IMMO_FUNCTION_UNKNOWN');
    PERFORM pg_temp.expect_fail($q$SELECT immo_api('', '{}'::jsonb, 1119)$q$, 'IMMO_FUNCTION_UNKNOWN');
    UPDATE api_functions_immo SET active = false WHERE function_name = 'immo_api_get_my_permissions';
    PERFORM pg_temp.expect_fail($q$SELECT immo_api('immo_api_get_my_permissions', '{}'::jsonb, 1119)$q$, 'IMMO_FUNCTION_UNKNOWN');
    -- selbst ein (fälschlich) eingetragener fremder Name wird beim Aufruf abgewiesen: Namensmuster und Existenz von immo_x(jsonb) werden geprüft
    INSERT INTO api_functions_immo (function_name, name, min_role_code, writes, sort) VALUES ('pg_sleep', 'x', 'admin', false, 1), ('immo_setting', 'y', 'admin', false, 2);
    PERFORM pg_temp.expect_fail($q$SELECT immo_api('pg_sleep', '{}'::jsonb, 1119)$q$, 'IMMO_FUNCTION_UNKNOWN');
    PERFORM pg_temp.expect_fail($q$SELECT immo_api('immo_setting', '{}'::jsonb, 1119)$q$, 'IMMO_FUNCTION_UNKNOWN');
    RAISE NOTICE 'OK 682-vp5-api-eingabefehler';
END
$$;
ROLLBACK;
