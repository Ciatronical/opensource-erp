-- 965-generic-leistung.sql: Paket 8, Liste über 10.000 Zeilen unter 200 ms, Metadaten nach dem ersten Aufruf unter 100 ms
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
DO $$
DECLARE
    v jsonb; v_e integer := 1119; v_b integer; v_t timestamptz; v_ms numeric;
BEGIN
    DELETE FROM user_scopes_immo;
    INSERT INTO buildings_immo (name, building_type_code, valid_from) VALUES ('P8 Massenhaus', 'apartment_building', '2000-01-01') RETURNING id INTO v_b;
    INSERT INTO units_immo (building_id, name, unit_type_code, valid_from, valid_to)
        SELECT v_b, 'P8 Einheit ' || lpad(g::text, 5, '0'), 'apartment', '2000-01-01', CASE WHEN g % 10 = 0 THEN '2010-12-31'::date END FROM generate_series(1, 10000) g;
    ANALYZE units_immo;
    -- erste Liste (mit Zählung) über 10.000 Zeilen
    FOR i IN 1..3 LOOP
        v_t := clock_timestamp();
        v := immo_api('immo_api_entity_list', jsonb_build_object('entity', 'units_immo', 'limit', 50, 'sort', jsonb_build_array(jsonb_build_object('column', 'name', 'dir', 'desc'))), v_e);
        v_ms := extract(epoch FROM clock_timestamp() - v_t) * 1000;
        IF v_ms > 200 THEN RAISE EXCEPTION 'Liste (Lauf %) dauert % ms', i, round(v_ms); END IF;
    END LOOP;
    IF (v ->> 'total')::integer < 9000 OR jsonb_array_length(v -> 'rows') <> 50 THEN RAISE EXCEPTION 'Liste: total %, Zeilen %', v ->> 'total', jsonb_array_length(v -> 'rows'); END IF;
    RAISE NOTICE 'Liste 10.000 Zeilen: % ms', round(v_ms);
    -- Suche, Filter, Stichtag, Seitenblättern
    v_t := clock_timestamp();
    v := immo_api('immo_api_entity_list', '{"entity":"units_immo","search":"Einheit 09999","limit":50}'::jsonb, v_e);
    v_ms := extract(epoch FROM clock_timestamp() - v_t) * 1000;
    IF v_ms > 200 OR (v ->> 'total')::integer <> 1 THEN RAISE EXCEPTION 'Suche: % ms, total %', round(v_ms), v ->> 'total'; END IF;
    v_t := clock_timestamp();
    v := immo_api('immo_api_entity_list', jsonb_build_object('entity', 'units_immo', 'on_date', '2020-06-01', 'filter', jsonb_build_array(jsonb_build_object('column', 'building_id', 'op', 'eq', 'value', v_b)), 'limit', 100, 'offset', 9000), v_e);
    v_ms := extract(epoch FROM clock_timestamp() - v_t) * 1000;
    IF v_ms > 200 OR (v ->> 'total')::integer <> 9000 THEN RAISE EXCEPTION 'Stichtag und Filter: % ms, total %', round(v_ms), v ->> 'total'; END IF;
    v_t := clock_timestamp();
    v := immo_api('immo_api_entity_list', '{"entity":"units_immo","limit":500,"offset":9500}'::jsonb, v_e);
    v_ms := extract(epoch FROM clock_timestamp() - v_t) * 1000;
    IF v_ms > 200 THEN RAISE EXCEPTION 'Tiefes Blättern: % ms', round(v_ms); END IF;
    -- Datensatz lesen, Nachschlagen
    v_t := clock_timestamp();
    v := immo_api('immo_api_entity_lookup', '{"entity":"units_immo","search":"P8 Einheit 0500"}'::jsonb, v_e);
    v_ms := extract(epoch FROM clock_timestamp() - v_t) * 1000;
    IF v_ms > 200 THEN RAISE EXCEPTION 'Nachschlagen: % ms', round(v_ms); END IF;
    -- Metadaten: erster Aufruf warm machen, danach unter 100 ms
    PERFORM immo_api('immo_api_meta_entity', '{"entity":"contracts_immo"}'::jsonb, v_e);
    v_t := clock_timestamp();
    v := immo_api('immo_api_meta_entity', '{"entity":"contracts_immo"}'::jsonb, v_e);
    v_ms := extract(epoch FROM clock_timestamp() - v_t) * 1000;
    IF v_ms > 100 THEN RAISE EXCEPTION 'Metadaten dauern % ms', round(v_ms); END IF;
    RAISE NOTICE 'Metadaten: % ms', round(v_ms);
    v_t := clock_timestamp();
    PERFORM immo_api('immo_api_meta_entity', jsonb_build_object('entity', 'units_immo', 'known_version', immo_api('immo_api_meta_entity', '{"entity":"units_immo"}'::jsonb, v_e) ->> 'version'), v_e);
    v_ms := extract(epoch FROM clock_timestamp() - v_t) * 1000;
    IF v_ms > 200 THEN RAISE EXCEPTION 'Metadaten mit known_version: % ms', round(v_ms); END IF;
    v_t := clock_timestamp();
    v := immo_api('immo_api_meta_entities', '{}'::jsonb, v_e);
    v_ms := extract(epoch FROM clock_timestamp() - v_t) * 1000;
    IF v_ms > 500 THEN RAISE EXCEPTION 'Verzeichnis: % ms', round(v_ms); END IF;
    RAISE NOTICE 'Verzeichnis: % ms', round(v_ms);
    -- Globale Suche und Start
    v_t := clock_timestamp();
    v := immo_api('immo_api_search', '{"text":"Einheit"}'::jsonb, v_e);
    v_ms := extract(epoch FROM clock_timestamp() - v_t) * 1000;
    IF v_ms > 1000 THEN RAISE EXCEPTION 'Globale Suche: % ms', round(v_ms); END IF;
    RAISE NOTICE 'Globale Suche: % ms', round(v_ms);
    v_t := clock_timestamp();
    v := immo_api('immo_api_boot', '{}'::jsonb, v_e);
    v_ms := extract(epoch FROM clock_timestamp() - v_t) * 1000;
    IF v_ms > 1000 THEN RAISE EXCEPTION 'Start: % ms', round(v_ms); END IF;
    RAISE NOTICE 'Start: % ms', round(v_ms);
    RAISE NOTICE 'OK 965-generic-leistung';
END $$;
ROLLBACK;
