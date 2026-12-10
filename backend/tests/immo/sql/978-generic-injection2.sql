-- 978-generic-injection2.sql: Prüfung Paket 8, Sonderzeichen, Platzhalter, Unicode, sehr lange und verschachtelte Werte, Grenzwerte von limit und offset.
-- Ergänzt 957. Frei erfundene Daten.
\set VERBOSITY terse
BEGIN;
CREATE TABLE p8_canary2 (id integer PRIMARY KEY, wert text);
INSERT INTO p8_canary2 VALUES (1, 'unberührt');
DO $do$
DECLARE
    v jsonb; v_e integer := 1119; v_n integer; v_msg text; fn_name text; v_before text; v_after text; v_cnt integer := 0; v_id integer; v_long text := repeat('ä€😀x', 60000);
    v_nest jsonb := '{"a":1}'::jsonb; i integer; vals text[];
BEGIN
    DELETE FROM user_scopes_immo;
    SELECT string_agg(id || wert, ',') INTO v_before FROM p8_canary2;
    INSERT INTO buildings_immo (name, building_type_code, valid_from) VALUES ('P978 100% sicher_', 'apartment_building', '2000-01-01'), ('P978 100X sicherA', 'apartment_building', '2000-01-01'),
                                                                         ('P978 back\slash', 'apartment_building', '2000-01-01'), ('P978 Ünïcödé 日本 😀', 'apartment_building', '2000-01-01');
    -- Platzhalter wirken wörtlich: % und _ treffen nur die echten Zeichen, \ ist kein Fluchtzeichen für den Aufrufer
    v := immo_api('immo_api_entity_list', '{"entity":"buildings_immo","search":"100%","limit":500}'::jsonb, v_e);
    IF (v ->> 'total')::int <> 1 THEN RAISE EXCEPTION 'Suche 100%% trifft % statt 1', v ->> 'total'; END IF;
    v := immo_api('immo_api_entity_list', '{"entity":"buildings_immo","search":"sicher_","limit":500}'::jsonb, v_e);
    IF (v ->> 'total')::int <> 1 THEN RAISE EXCEPTION 'Suche sicher_ trifft % statt 1', v ->> 'total'; END IF;
    v := immo_api('immo_api_entity_list', '{"entity":"buildings_immo","search":"P978 %","limit":500}'::jsonb, v_e);
    IF (v ->> 'total')::int <> 1 THEN RAISE EXCEPTION 'Suche mit nacktem Prozentzeichen trifft % statt 1 (nur das Haus mit echtem Prozentzeichen)', v ->> 'total'; END IF;
    v := immo_api('immo_api_entity_list', jsonb_build_object('entity', 'buildings_immo', 'search', 'back\slash', 'limit', 500), v_e);
    IF (v ->> 'total')::int <> 1 THEN RAISE EXCEPTION 'Suche mit Backslash trifft % statt 1', v ->> 'total'; END IF;
    v := immo_api('immo_api_entity_list', jsonb_build_object('entity', 'buildings_immo', 'filter', jsonb_build_array(jsonb_build_object('column', 'name', 'op', 'contains', 'value', '100%')), 'limit', 500), v_e);
    IF (v ->> 'total')::int <> 1 THEN RAISE EXCEPTION 'Filter contains 100%% trifft % statt 1', v ->> 'total'; END IF;
    v := immo_api('immo_api_entity_list', jsonb_build_object('entity', 'buildings_immo', 'filter', jsonb_build_array(jsonb_build_object('column', 'name', 'op', 'starts', 'value', 'P978 Ünï')), 'limit', 500), v_e);
    IF (v ->> 'total')::int <> 1 THEN RAISE EXCEPTION 'Unicode-Filter trifft % statt 1', v ->> 'total'; END IF;
    v := immo_api('immo_api_entity_lookup', '{"entity":"buildings_immo","search":"P978 %_"}'::jsonb, v_e);
    IF jsonb_array_length(v -> 'items') <> 0 THEN RAISE EXCEPTION 'Lookup mit Platzhaltern trifft %', v -> 'items'; END IF;
    -- Wert mit Hochkomma, Anführungszeichen, Backslash und Dollar wird wörtlich gespeichert und gelesen
    v := immo_api('immo_api_entity_save', jsonb_build_object('entity', 'buildings_immo', 'values', jsonb_build_object('name', E'P978 O''Brien "q" \\ $$ $x$ ;--', 'building_type_code', 'apartment_building', 'valid_from', '2020-01-01')), v_e);
    IF v #>> '{values,name}' <> E'P978 O''Brien "q" \\ $$ $x$ ;--' THEN RAISE EXCEPTION 'Sonderzeichen verändert: %', v #>> '{values,name}'; END IF;
    v_id := (v ->> 'key')::int;
    -- sehr langer Text (2,4 Mio. Zeichen, 4-Byte-Zeichen): nie ein Rohfehler, nur IMMO_*; Suchtext wird auf 200 Zeichen gekürzt
    FOREACH fn_name IN ARRAY ARRAY['immo_api_entity_list','immo_api_entity_lookup','immo_api_search'] LOOP
        v_cnt := v_cnt + 1;
        BEGIN
            PERFORM immo_api(fn_name, jsonb_build_object('entity', 'buildings_immo', 'search', v_long, 'text', v_long), v_e);
        EXCEPTION WHEN OTHERS THEN
            IF SQLERRM !~ '^IMMO_[A-Z_]+$' THEN RAISE EXCEPTION 'Rohfehler bei langem Suchtext (%): %', fn_name, left(SQLERRM, 200); END IF;
        END;
    END LOOP;
    BEGIN
        PERFORM immo_api('immo_api_entity_save', jsonb_build_object('entity', 'buildings_immo', 'id', v_id, 'values', jsonb_build_object('name', v_long)), v_e);
    EXCEPTION WHEN OTHERS THEN
        IF SQLERRM !~ '^IMMO_[A-Z_]+$' THEN RAISE EXCEPTION 'Rohfehler bei langem Wert: %', left(SQLERRM, 200); END IF;
    END;
    -- verschachteltes und falsch geformtes jsonb in jedem Parameter
    FOR i IN 1..60 LOOP v_nest := jsonb_build_object('a', v_nest); END LOOP;
    vals := ARRAY[
        jsonb_build_object('entity', v_nest)::text, jsonb_build_object('entity', 'buildings_immo', 'filter', v_nest)::text, jsonb_build_object('entity', 'buildings_immo', 'filter', jsonb_build_array(v_nest))::text,
        jsonb_build_object('entity', 'buildings_immo', 'sort', v_nest)::text, jsonb_build_object('entity', 'buildings_immo', 'columns', jsonb_build_array(v_nest))::text,
        jsonb_build_object('entity', 'buildings_immo', 'search', v_nest)::text, jsonb_build_object('entity', 'buildings_immo', 'limit', v_nest, 'offset', v_nest)::text,
        jsonb_build_object('entity', 'buildings_immo', 'id', v_nest)::text, jsonb_build_object('entity', 'buildings_immo', 'id', v_id, 'values', v_nest)::text,
        jsonb_build_object('entity', 'buildings_immo', 'id', v_id, 'values', jsonb_build_object('name', v_nest))::text, jsonb_build_object('entity', 'buildings_immo', 'id', v_id, 'values', jsonb_build_array(1, 2))::text,
        jsonb_build_object('entity', 'buildings_immo', 'values', 'text')::text, jsonb_build_object('entity', 'buildings_immo', 'on_date', v_nest)::text,
        jsonb_build_object('entity', 'buildings_immo', 'ids', 'x')::text, jsonb_build_object('entity', 'buildings_immo', 'ids', jsonb_build_array(v_nest))::text,
        jsonb_build_object('entity', 'buildings_immo', 'id', v_id, 'effective_on', v_nest, 'values', '{}'::jsonb)::text,
        '[]', '"text"', '12', 'null', 'true', '{"entity":null}', '{"entity":""}', '{"entity":" "}', '{"entity":12}', '{"entity":["buildings_immo"]}'];
    FOREACH v_msg IN ARRAY vals LOOP
        FOREACH fn_name IN ARRAY ARRAY['immo_api_entity_list','immo_api_entity_get','immo_api_entity_lookup','immo_api_entity_save','immo_api_entity_delete','immo_api_entity_change_from','immo_api_meta_entity','immo_api_search','immo_api_boot','immo_api_meta_entities'] LOOP
            v_cnt := v_cnt + 1;
            BEGIN
                PERFORM immo_api(fn_name, v_msg::jsonb, v_e);
            EXCEPTION WHEN OTHERS THEN
                IF SQLERRM !~ '^IMMO_[A-Z_]+$' THEN RAISE EXCEPTION 'Rohfehler bei % mit %: %', fn_name, left(v_msg, 120), SQLERRM; END IF;
            END;
        END LOOP;
    END LOOP;
    -- Grenzwerte von limit und offset (negativ, riesig, Bruch, Text) liefern Ergebnis oder IMMO_*, nie Rohfehler
    FOREACH v_msg IN ARRAY ARRAY['-1', '0', '501', '999999999999999999999', '1.5', '"x"', 'null', '1e300', 'true', '[]', '-2147483649', '2147483648'] LOOP
        BEGIN
            v := immo_api('immo_api_entity_list', format('{"entity":"buildings_immo","limit":%s,"offset":%s}', v_msg, v_msg)::jsonb, v_e);
            IF jsonb_array_length(v -> 'rows') > 500 THEN RAISE EXCEPTION 'limit % überschritten', v_msg; END IF;
        EXCEPTION WHEN OTHERS THEN
            IF SQLERRM !~ '^IMMO_[A-Z_]+$' THEN RAISE EXCEPTION 'Rohfehler bei limit/offset %: %', v_msg, SQLERRM; END IF;
        END;
    END LOOP;
    SELECT string_agg(id || wert, ',') INTO v_after FROM p8_canary2;
    IF v_before IS DISTINCT FROM v_after THEN RAISE EXCEPTION 'Köder-Tabelle verändert: % -> %', v_before, v_after; END IF;
    RAISE NOTICE 'OK 978-generic-injection2 (% Aufrufe)', v_cnt;
END $do$;
ROLLBACK;
