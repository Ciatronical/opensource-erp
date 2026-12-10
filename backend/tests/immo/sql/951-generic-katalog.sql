-- 951-generic-katalog.sql: Paket 8, Katalog pflegen (anlegen, ändern, löschen), Systemzeilen, Fehlerübersetzung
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
-- Fehler mit Feldbezug: liefert die Parameter des Fehlers (DETAIL) als jsonb
CREATE FUNCTION pg_temp.fail_params(p_sql text) RETURNS jsonb LANGUAGE plpgsql AS $f$
DECLARE v_d text;
BEGIN
    BEGIN
        EXECUTE p_sql;
    EXCEPTION WHEN OTHERS THEN
        GET STACKED DIAGNOSTICS v_d = PG_EXCEPTION_DETAIL;
        RETURN jsonb_build_object('message', SQLERRM, 'detail', v_d::jsonb);
    END;
    RAISE EXCEPTION 'Erwartete Ablehnung blieb aus: %', left(p_sql, 150);
END
$f$;
DO $$
DECLARE
    v jsonb; v_e integer := 1119; v_f jsonb; v_b integer;
BEGIN
    DELETE FROM user_scopes_immo;
    -- anlegen
    v := immo_api('immo_api_entity_save', '{"entity":"unit_types_immo","values":{"code":"p8_test","name":"Testart P8","usage_class_code":"residential","sort":99}}'::jsonb, v_e);
    IF NOT (v ->> 'created')::boolean OR v ->> 'key' <> 'p8_test' OR v #>> '{values,name}' <> 'Testart P8' OR v #>> '{labels,usage_class_code}' IS NULL THEN RAISE EXCEPTION 'anlegen: %', v; END IF;
    IF (v #>> '{values,is_system}')::boolean THEN RAISE EXCEPTION 'neue Zeile darf keine Systemzeile sein'; END IF;
    IF NOT (v #>> '{access,update}')::boolean OR NOT (v #>> '{access,delete}')::boolean THEN RAISE EXCEPTION 'Rechte der neuen Zeile: %', v -> 'access'; END IF;
    -- lesen
    v := immo_api('immo_api_entity_get', '{"entity":"unit_types_immo","id":"p8_test"}'::jsonb, v_e);
    IF v ->> 'label' <> 'Testart P8' THEN RAISE EXCEPTION 'get: %', v; END IF;
    -- ändern, unverändert zurückgeschickte Systemspalten sind erlaubt
    v := immo_api('immo_api_entity_save', jsonb_build_object('entity', 'unit_types_immo', 'id', 'p8_test', 'values', (v -> 'values') || '{"name":"Testart P8 neu"}'::jsonb), v_e);
    IF v #>> '{values,name}' <> 'Testart P8 neu' OR NOT (v ->> 'changed')::boolean THEN RAISE EXCEPTION 'ändern: %', v; END IF;
    v := immo_api('immo_api_entity_save', jsonb_build_object('entity', 'unit_types_immo', 'id', 'p8_test', 'values', v -> 'values'), v_e);
    IF (v ->> 'changed')::boolean THEN RAISE EXCEPTION 'unveränderte Werte dürfen nichts ändern'; END IF;
    -- Pflichtfeld, Typfehler, unbekanntes Feld, Schlüssel nicht änderbar
    v_f := pg_temp.fail_params($q$SELECT immo_api('immo_api_entity_save', '{"entity":"unit_types_immo","values":{"name":"ohne code","usage_class_code":"residential"}}'::jsonb, 1119)$q$);
    IF v_f ->> 'message' <> 'IMMO_REQUIRED' OR v_f #>> '{detail,params,field}' <> 'code' THEN RAISE EXCEPTION 'Pflichtfeld: %', v_f; END IF;
    v_f := pg_temp.fail_params($q$SELECT immo_api('immo_api_entity_save', '{"entity":"unit_types_immo","id":"p8_test","values":{"sort":"abc"}}'::jsonb, 1119)$q$);
    IF v_f ->> 'message' <> 'IMMO_PARAM' OR v_f #>> '{detail,params,field}' <> 'sort' THEN RAISE EXCEPTION 'Typfehler: %', v_f; END IF;
    v_f := pg_temp.fail_params($q$SELECT immo_api('immo_api_entity_save', '{"entity":"unit_types_immo","id":"p8_test","values":{"active":{"a":1}}}'::jsonb, 1119)$q$);
    IF v_f ->> 'message' <> 'IMMO_PARAM' OR v_f #>> '{detail,params,field}' <> 'active' THEN RAISE EXCEPTION 'Objekt statt Bool: %', v_f; END IF;
    v_f := pg_temp.fail_params($q$SELECT immo_api('immo_api_entity_save', '{"entity":"unit_types_immo","id":"p8_test","values":{"gibts_nicht":1}}'::jsonb, 1119)$q$);
    IF v_f ->> 'message' <> 'IMMO_PARAM' OR v_f #>> '{detail,params,field}' <> 'gibts_nicht' THEN RAISE EXCEPTION 'unbekanntes Feld: %', v_f; END IF;
    v_f := pg_temp.fail_params($q$SELECT immo_api('immo_api_entity_save', '{"entity":"unit_types_immo","id":"p8_test","values":{"is_system":true}}'::jsonb, 1119)$q$);
    IF v_f ->> 'message' <> 'IMMO_READONLY' OR v_f #>> '{detail,params,field}' <> 'is_system' THEN RAISE EXCEPTION 'is_system: %', v_f; END IF;
    v_f := pg_temp.fail_params($q$SELECT immo_api('immo_api_entity_save', '{"entity":"unit_types_immo","id":"p8_test","values":{"code":"anders"}}'::jsonb, 1119)$q$);
    IF v_f ->> 'message' <> 'IMMO_READONLY' OR v_f #>> '{detail,params,field}' <> 'code' THEN RAISE EXCEPTION 'Schlüssel ändern: %', v_f; END IF;
    -- Dublette, unbekannter Katalogverweis
    v_f := pg_temp.fail_params($q$SELECT immo_api('immo_api_entity_save', '{"entity":"unit_types_immo","values":{"code":"p8_test","name":"Doppelt","usage_class_code":"residential"}}'::jsonb, 1119)$q$);
    IF v_f ->> 'message' <> 'IMMO_DUPLICATE' OR v_f #>> '{detail,params,field}' <> 'code' THEN RAISE EXCEPTION 'Dublette: %', v_f; END IF;
    v_f := pg_temp.fail_params($q$SELECT immo_api('immo_api_entity_save', '{"entity":"unit_types_immo","id":"p8_test","values":{"usage_class_code":"gibt_es_nicht"}}'::jsonb, 1119)$q$);
    IF v_f ->> 'message' <> 'IMMO_REFERENCE' OR v_f #>> '{detail,params,field}' <> 'usage_class_code' THEN RAISE EXCEPTION 'Fremdschlüssel: %', v_f; END IF;
    v_f := pg_temp.fail_params($q$SELECT immo_api('immo_api_entity_save', '{"entity":"unit_types_immo","id":"p8_test","values":{"name":null}}'::jsonb, 1119)$q$);
    IF v_f ->> 'message' <> 'IMMO_REQUIRED' OR v_f #>> '{detail,params,field}' <> 'name' THEN RAISE EXCEPTION 'NOT NULL: %', v_f; END IF;
    -- Version (optimistische Sperre)
    v := immo_api('immo_api_entity_get', '{"entity":"unit_types_immo","id":"p8_test"}'::jsonb, v_e);
    -- Systemzeile: nicht löschen, nur wenige Felder ändern
    v_f := pg_temp.fail_params($q$SELECT immo_api('immo_api_entity_delete', '{"entity":"unit_types_immo","id":"apartment"}'::jsonb, 1119)$q$);
    IF v_f ->> 'message' <> 'IMMO_SYSTEM_ROW' THEN RAISE EXCEPTION 'Systemzeile löschen: %', v_f; END IF;
    v_f := pg_temp.fail_params($q$SELECT immo_api('immo_api_entity_save', '{"entity":"unit_types_immo","id":"apartment","values":{"name":"Umbenannt"}}'::jsonb, 1119)$q$);
    IF v_f ->> 'message' <> 'IMMO_SYSTEM_ROW' OR v_f #>> '{detail,params,field}' <> 'name' THEN RAISE EXCEPTION 'Systemzeile ändern: %', v_f; END IF;
    v := immo_api('immo_api_entity_save', '{"entity":"unit_types_immo","id":"apartment","values":{"active":false,"sort":5}}'::jsonb, v_e);
    IF (v #>> '{values,active}')::boolean OR NOT (v #>> '{access,system_row}')::boolean OR (v #>> '{access,delete}')::boolean THEN RAISE EXCEPTION 'Systemzeile deaktivieren: %', v; END IF;
    v := immo_api('immo_api_entity_save', '{"entity":"unit_types_immo","id":"apartment","values":{"active":true}}'::jsonb, v_e);
    -- noch verwendet
    INSERT INTO buildings_immo (name, building_type_code, valid_from) VALUES ('P8 Haus', 'apartment_building', DATE '2020-01-01') RETURNING id INTO v_b;
    INSERT INTO units_immo (building_id, name, unit_type_code, valid_from) VALUES (v_b, 'P8 Einheit', 'p8_test', DATE '2020-01-01');
    v_f := pg_temp.fail_params($q$SELECT immo_api('immo_api_entity_delete', '{"entity":"unit_types_immo","id":"p8_test"}'::jsonb, 1119)$q$);
    IF v_f ->> 'message' <> 'IMMO_IN_USE' OR v_f #>> '{detail,params,used_by,0,entity}' <> 'units_immo' THEN RAISE EXCEPTION 'in use: %', v_f; END IF;
    IF position('Einheit' IN v_f #>> '{detail,text}') = 0 THEN RAISE EXCEPTION 'Text soll die verwendende Stelle nennen: %', v_f #>> '{detail,text}'; END IF;
    DELETE FROM units_immo WHERE name = 'P8 Einheit';
    -- löschen
    v := immo_api('immo_api_entity_delete', '{"entity":"unit_types_immo","id":"p8_test"}'::jsonb, v_e);
    IF NOT (v ->> 'deleted')::boolean OR EXISTS (SELECT 1 FROM unit_types_immo WHERE code = 'p8_test') THEN RAISE EXCEPTION 'löschen: %', v; END IF;
    PERFORM pg_temp.expect_fail($q$SELECT immo_api('immo_api_entity_get', '{"entity":"unit_types_immo","id":"p8_test"}'::jsonb, 1119)$q$, 'IMMO_NOT_FOUND');
    PERFORM pg_temp.expect_fail($q$SELECT immo_api('immo_api_entity_delete', '{"entity":"unit_types_immo","id":"p8_test"}'::jsonb, 1119)$q$, 'IMMO_NOT_FOUND');
    -- Protokoll: Änderungen eines Katalogs stehen im Änderungsprotokoll
    IF NOT EXISTS (SELECT 1 FROM audit_logs_immo WHERE table_name = 'unit_types_immo' AND action_code = 'insert') AND NOT EXISTS (SELECT 1 FROM audit_logs_immo WHERE new_data ->> 'table' = 'unit_types_immo') THEN RAISE EXCEPTION 'kein Protokolleintrag'; END IF;
    -- schreibgeschützte Tabellen
    v_f := pg_temp.fail_params($q$SELECT immo_api('immo_api_entity_save', '{"entity":"user_scopes_immo","values":{"employee_id":1119,"role_code":"admin","valid_from":"2020-01-01"}}'::jsonb, 1119)$q$);
    IF v_f ->> 'message' <> 'IMMO_READONLY' THEN RAISE EXCEPTION 'Rechte-Tabelle: %', v_f; END IF;
    v_f := pg_temp.fail_params($q$SELECT immo_api('immo_api_entity_save', '{"entity":"api_functions_immo","values":{"function_name":"immo_api_boot"}}'::jsonb, 1119)$q$);
    IF v_f ->> 'message' <> 'IMMO_READONLY' THEN RAISE EXCEPTION 'api_functions: %', v_f; END IF;
    RAISE NOTICE 'OK 951-generic-katalog';
END $$;
ROLLBACK;
