-- 957-generic-injection.sql: Paket 8, Einschleusversuche über jeden Namens- und Filterparameter bleiben wirkungslos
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
-- Fehler mit Feldbezug: liefert Meldung und Parameter des Fehlers (DETAIL) als jsonb
CREATE FUNCTION pg_temp.fail_params(p_sql text) RETURNS jsonb LANGUAGE plpgsql AS $f$
DECLARE v_d text;
BEGIN
    BEGIN
        EXECUTE p_sql;
    EXCEPTION WHEN OTHERS THEN
        GET STACKED DIAGNOSTICS v_d = PG_EXCEPTION_DETAIL;
        RETURN jsonb_build_object('message', SQLERRM, 'detail', CASE WHEN v_d ~ '^\{' THEN v_d::jsonb END);
    END;
    RAISE EXCEPTION 'Erwartete Ablehnung blieb aus: %', left(p_sql, 150);
END
$f$;
CREATE TABLE p8_canary (id integer PRIMARY KEY, wert text);
INSERT INTO p8_canary VALUES (1, 'unberührt');
DO $do$
DECLARE
    v jsonb; v_e integer := 1119; v_b integer; fn_name text; i text; v_before text; v_after text; v_msg text; v_n integer := 0;
    evil text[] := ARRAY[
        'x''; DROP TABLE p8_canary; --', 'x"; DROP TABLE p8_canary; --', 'name); DELETE FROM p8_canary; --', 'name) OR (1=1', '1; UPDATE p8_canary SET wert = ''boese''',
        'buildings_immo; DROP TABLE p8_canary', 'buildings_immo" CASCADE', 'public.buildings_immo', 'pg_catalog.pg_class', 'information_schema.tables', 'immo_api', '(SELECT 1)', 'name,(SELECT wert FROM p8_canary)',
        '$$', '$q$', E'\\', E'\n; DROP TABLE p8_canary', 'name AS x', 'name DESC; DROP TABLE p8_canary', '*', 'name/**/', 'name--'];
    ops text[] := ARRAY['eq','= 1 OR 1=1','; DROP TABLE p8_canary','LIKE','contains''','IN (SELECT 1)','is_null) OR (1=1','between and','EQ','Eq '];
BEGIN
    DELETE FROM user_scopes_immo;
    SELECT string_agg(id || wert, ',') INTO v_before FROM p8_canary;
    v := immo_api('immo_api_entity_save', '{"entity":"buildings_immo","values":{"name":"P8 Einschleus-Haus","building_type_code":"apartment_building","valid_from":"2020-01-01"}}'::jsonb, v_e);
    v_b := (v ->> 'key')::integer;
    -- Namen: Entität, Spalten in Filter/Sortierung/Spaltenliste/Werten, alle Funktionen
    FOREACH i IN ARRAY evil LOOP
        FOREACH v_msg IN ARRAY ARRAY[
            jsonb_build_object('entity', i)::text,
            jsonb_build_object('entity', 'buildings_immo', 'filter', jsonb_build_array(jsonb_build_object('column', i, 'op', 'eq', 'value', 'a')))::text,
            jsonb_build_object('entity', 'buildings_immo', 'filter', jsonb_build_array(jsonb_build_object('column', 'name', 'op', i, 'value', 'a')))::text,
            jsonb_build_object('entity', 'buildings_immo', 'filter', jsonb_build_array(jsonb_build_object('column', 'name', 'op', 'eq', 'value', i)))::text,
            jsonb_build_object('entity', 'buildings_immo', 'filter', jsonb_build_array(jsonb_build_object('column', 'name', 'op', 'in', 'value', jsonb_build_array(i, i))))::text,
            jsonb_build_object('entity', 'buildings_immo', 'filter', jsonb_build_array(jsonb_build_object('column', 'name', 'op', 'between', 'value', jsonb_build_array(i, i))))::text,
            jsonb_build_object('entity', 'buildings_immo', 'filter', jsonb_build_array(jsonb_build_object('column', 'valid_from', 'op', 'eq', 'value', i)))::text,
            jsonb_build_object('entity', 'buildings_immo', 'sort', jsonb_build_array(jsonb_build_object('column', i, 'dir', 'asc')))::text,
            jsonb_build_object('entity', 'buildings_immo', 'sort', jsonb_build_array(jsonb_build_object('column', 'name', 'dir', i)))::text,
            jsonb_build_object('entity', 'buildings_immo', 'sort', jsonb_build_array(i))::text,
            jsonb_build_object('entity', 'buildings_immo', 'columns', jsonb_build_array(i))::text,
            jsonb_build_object('entity', 'buildings_immo', 'search', i)::text,
            jsonb_build_object('entity', 'buildings_immo', 'on_date', i)::text,
            jsonb_build_object('entity', 'buildings_immo', 'scope', i)::text,
            jsonb_build_object('entity', 'buildings_immo', 'limit', i, 'offset', i)::text,
            jsonb_build_object('entity', 'buildings_immo', 'id', i)::text,
            jsonb_build_object('entity', 'buildings_immo', 'ids', jsonb_build_array(i))::text,
            jsonb_build_object('entity', 'buildings_immo', 'id', v_b, 'values', jsonb_build_object(i, 'x'))::text,
            jsonb_build_object('entity', 'buildings_immo', 'id', v_b, 'values', jsonb_build_object('name', i, 'valid_from', i))::text,
            jsonb_build_object('entity', 'buildings_immo', 'id', v_b, 'effective_on', i, 'values', jsonb_build_object('name', 'y'))::text,
            jsonb_build_object('entity', 'buildings_immo', 'id', v_b, 'version', i, 'values', jsonb_build_object('name', 'y'))::text,
            jsonb_build_object('text', i, 'types', jsonb_build_array(i))::text,
            jsonb_build_object('entity', 'unit_types_immo', 'id', i, 'values', jsonb_build_object('name', i))::text]
        LOOP
            FOREACH fn_name IN ARRAY ARRAY['immo_api_entity_list','immo_api_entity_get','immo_api_entity_lookup','immo_api_search','immo_api_entity_save','immo_api_meta_entity','immo_api_entity_change_from','immo_api_entity_delete'] LOOP
                v_n := v_n + 1;
                BEGIN
                    PERFORM immo_api(fn_name, v_msg::jsonb, v_e);
                EXCEPTION WHEN OTHERS THEN
                    IF SQLERRM !~ '^IMMO_[A-Z_]+$' THEN RAISE EXCEPTION 'Rohfehler bei % mit %: %', fn_name, left(v_msg, 200), SQLERRM; END IF;
                END;
            END LOOP;
        END LOOP;
    END LOOP;
    -- Operatoren-Liste
    FOREACH i IN ARRAY ops LOOP
        BEGIN
            PERFORM immo_api('immo_api_entity_list', jsonb_build_object('entity', 'buildings_immo', 'filter', jsonb_build_array(jsonb_build_object('column', 'name', 'op', i, 'value', 'a'))), v_e);
            IF i NOT IN ('eq','EQ','Eq ') THEN RAISE EXCEPTION 'Operator % wurde akzeptiert', i; END IF;
        EXCEPTION WHEN OTHERS THEN
            IF SQLERRM !~ '^IMMO_[A-Z_]+$' THEN RAISE EXCEPTION 'Rohfehler bei Operator %: %', i, SQLERRM; END IF;
        END;
    END LOOP;
    -- nichts wurde verändert oder gelöscht
    SELECT string_agg(id || wert, ',') INTO v_after FROM p8_canary;
    IF v_before IS DISTINCT FROM v_after THEN RAISE EXCEPTION 'Köderzeile verändert: % -> %', v_before, v_after; END IF;
    IF EXISTS (SELECT 1 FROM buildings_immo WHERE id = v_b AND name <> 'P8 Einschleus-Haus') THEN RAISE EXCEPTION 'Haus verändert: %', (SELECT name FROM buildings_immo WHERE id = v_b); END IF;
    -- (das eigene Haus darf durch die gültigen Löschaufrufe der Schleife verschwunden sein)
    v := immo_api('immo_api_entity_save', '{"entity":"buildings_immo","values":{"name":"P8 Einschleus-Haus 2","building_type_code":"apartment_building","valid_from":"2020-01-01"}}'::jsonb, v_e);
    v_b := (v ->> 'key')::integer;
    IF to_regclass('public.buildings_immo') IS NULL OR to_regclass('public.p8_canary') IS NULL THEN RAISE EXCEPTION 'Tabelle verschwunden'; END IF;
    -- Wert mit Hochkomma und Anführungszeichen wird wörtlich gespeichert und gefunden (keine Auswertung)
    v := immo_api('immo_api_entity_save', jsonb_build_object('entity', 'buildings_immo', 'id', v_b, 'values', jsonb_build_object('name', 'O''Brien "Haus"; DROP TABLE p8_canary; --')), v_e);
    v := immo_api('immo_api_entity_get', jsonb_build_object('entity', 'buildings_immo', 'id', v_b), v_e);
    IF v #>> '{values,name}' <> 'O''Brien "Haus"; DROP TABLE p8_canary; --' THEN RAISE EXCEPTION 'Wert nicht wörtlich: %', v #>> '{values,name}'; END IF;
    v := immo_api('immo_api_entity_list', jsonb_build_object('entity', 'buildings_immo', 'filter', jsonb_build_array(jsonb_build_object('column', 'name', 'op', 'contains', 'value', 'DROP TABLE p8_canary'))), v_e);
    IF (v ->> 'total')::integer <> 1 THEN RAISE EXCEPTION 'Wörtliche Suche: %', left(v::text, 200); END IF;
    v := immo_api('immo_api_search', '{"text":"%_\\"}'::jsonb, v_e);
    IF to_regclass('public.p8_canary') IS NULL THEN RAISE EXCEPTION 'Tabelle weg nach Suche'; END IF;
    -- fremde Tabellen bleiben unerreichbar
    PERFORM pg_temp.expect_fail($q$SELECT immo_api('immo_api_entity_list', '{"entity":"p8_canary"}'::jsonb, 1119)$q$, 'IMMO_ENTITY_UNKNOWN');
    PERFORM pg_temp.expect_fail($q$SELECT immo_api('immo_api_entity_list', '{"entity":"pg_authid"}'::jsonb, 1119)$q$, 'IMMO_ENTITY_UNKNOWN');
    PERFORM pg_temp.expect_fail($q$SELECT immo_api('immo_api_entity_save', '{"entity":"api_functions_immo","values":{"name":"x"}}'::jsonb, 1119)$q$);
    RAISE NOTICE 'OK 957-generic-injection (% Aufrufe)', v_n;
END $do$;
ROLLBACK;
