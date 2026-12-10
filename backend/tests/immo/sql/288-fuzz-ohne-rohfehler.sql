-- 288-fuzz-ohne-rohfehler.sql: Zufalls- und Fehleingaben an Haus anlegen und alle Strukturänderungen über die API-Hüllen: nur Erfolg oder IMMO_*-Fehler, nie ein Rohfehler
-- Frei erfundene Daten ohne echte Namen, Adressen oder Kontonummern.
-- Frei erfundene Daten ohne echte Namen, Adressen oder Kontonummern.
\set VERBOSITY terse
BEGIN;
CREATE FUNCTION pg_temp.assert_eq(p_name text, p_actual anyelement, p_expected anyelement) RETURNS void LANGUAGE plpgsql AS $f$
BEGIN
    IF p_actual IS DISTINCT FROM p_expected THEN RAISE EXCEPTION 'FAIL %: erwartet %, erhalten %', p_name, p_expected, p_actual; END IF;
END $f$;
CREATE FUNCTION pg_temp.expect_fail(p_sql text, p_fragment text) RETURNS void LANGUAGE plpgsql AS $f$
BEGIN
    BEGIN EXECUTE p_sql; EXCEPTION WHEN OTHERS THEN
        IF position(p_fragment IN SQLERRM) = 0 THEN RAISE EXCEPTION 'falsche Meldung: % (erwartet %)', SQLERRM, p_fragment; END IF;
        RETURN;
    END;
    RAISE EXCEPTION 'kein Fehler, erwartet %', p_fragment;
END $f$;
-- Ablesung über den Messstellencode im Haus
CREATE FUNCTION pg_temp.rd(p_code text, p_date date, p_val numeric, p_kind text DEFAULT 'read') RETURNS void LANGUAGE plpgsql AS $f$
DECLARE v_reg integer;
BEGIN
    SELECT r.id INTO v_reg FROM meter_registers_immo r JOIN meter_devices_immo d ON d.id = r.device_id JOIN meter_points_immo m ON m.id = d.meter_point_id
     WHERE m.code = p_code AND d.valid_from <= p_date AND (d.valid_to IS NULL OR d.valid_to >= p_date) ORDER BY d.valid_from DESC, r.is_primary DESC, r.id LIMIT 1;
    IF v_reg IS NULL THEN RAISE EXCEPTION 'kein Register für %', p_code; END IF;
    PERFORM immo_save_reading(jsonb_build_object('register_id', v_reg, 'reading_date', p_date, 'value', p_val, 'reading_kind_code', p_kind));
END $f$;
CREATE FUNCTION pg_temp.pid(p_code text) RETURNS integer LANGUAGE sql AS $f$ SELECT id FROM meter_points_immo WHERE code = p_code ORDER BY id DESC LIMIT 1 $f$;
CREATE FUNCTION pg_temp.qty(p_code text, p_from date, p_to date) RETURNS numeric LANGUAGE sql AS $f$ SELECT (immo_point_consumption(pg_temp.pid(p_code), p_from, p_to) ->> 'quantity')::numeric $f$;

CREATE FUNCTION pg_temp.garbage() RETURNS SETOF jsonb LANGUAGE sql AS $f$
    SELECT * FROM unnest(ARRAY['null', '"x"', '""', '5', '-1', '0', 'true', '[]', '{}', '[1]', '{"a":1}', '99999999999999', '"2024-02-30"', '1.5', '"9999-99-99"', '[null]', '["x"]', '[{}]']::jsonb[])
$f$;
CREATE FUNCTION pg_temp.fuzz(p_fn text, p_base jsonb) RETURNS jsonb LANGUAGE plpgsql AS $f$
DECLARE
    r record; g jsonb; v_mut jsonb; v_n integer := 0; v_bad jsonb := '[]'::jsonb; v_ok integer := 0;
BEGIN
    FOR r IN
        WITH RECURSIVE t(path, val) AS (
            SELECT ARRAY[e.key], e.value FROM jsonb_each(p_base) e
            UNION ALL
            SELECT t.path || c.k, c.v FROM t,
                LATERAL (SELECT e.key AS k, e.value AS v FROM jsonb_each(CASE WHEN jsonb_typeof(t.val) = 'object' THEN t.val ELSE '{}'::jsonb END) e
                         UNION ALL
                         SELECT (a.ord - 1)::text, a.value FROM jsonb_array_elements(CASE WHEN jsonb_typeof(t.val) = 'array' THEN t.val ELSE '[]'::jsonb END) WITH ORDINALITY a(value, ord)) c
             WHERE array_length(t.path, 1) < 3
        ) SELECT path FROM t
    LOOP
        FOR g IN SELECT * FROM pg_temp.garbage() UNION ALL SELECT NULL LOOP
            v_mut := CASE WHEN g IS NULL THEN p_base #- r.path ELSE jsonb_set(p_base, r.path, g, true) END;
            v_n := v_n + 1;
            BEGIN
                EXECUTE format('SELECT %I($1)', p_fn) USING v_mut;
                v_ok := v_ok + 1;
            EXCEPTION WHEN OTHERS THEN
                IF SQLERRM NOT LIKE 'IMMO\_%' OR SQLERRM = 'IMMO_S3_DRYRUN' THEN
                    v_bad := v_bad || jsonb_build_array(jsonb_build_object('fn', p_fn, 'path', r.path, 'value', g, 'message', left(SQLERRM, 200), 'state', SQLSTATE));
                END IF;
            END;
        END LOOP;
    END LOOP;
    RETURN jsonb_build_object('calls', v_n, 'ok', v_ok, 'bad', v_bad);
END $f$;
DO $$
DECLARE
    v jsonb; v_bld integer; v_g jsonb; v_calls integer := 0; v_bad jsonb := '[]'::jsonb; v_grp2 integer;
    v_bases jsonb; b record; v_u1 integer; v_u3 integer;
BEGIN
    PERFORM set_config('oserp.employee_id', '1119', true);
    DELETE FROM user_scopes_immo;
    v := immo_setup_building($j${"tag":"T288","effective_from":"2024-01-01",
 "owner":{"name":"Beispiel Hausverwaltung T288 GmbH","code":"T288-OWN"},
 "plot":{"name":"Grundstück T288","street":"Beispielweg 1","city":"Beispielstadt","parcels":[{"parcel_no":"T288/1","area_m2":1200}]},
 "building":{"code":"T288-H1","name":"Haus T288","building_type_code":"apartment_building","street":"Beispielweg 1","city":"Beispielstadt","year_built":1985,
  "units":[
   {"ref":"W1","name":"Wohnung 1","unit_no":"1","unit_type_code":"apartment","living_area":60,"persons":2},
   {"ref":"W2","name":"Wohnung 2","unit_no":"2","unit_type_code":"apartment","living_area":50,"persons":1},
   {"ref":"G","name":"Gaststätte","unit_no":"3","unit_type_code":"restaurant","usable_area":150}
  ],
  "media":[{"medium":"electricity","main":{"key":"ELT-HAUPT","serial_no":"T288-E-HAUPT","initial_reading":{"date":"2023-12-31","value":100000}},
            "unit_meters":[{"unit":"W1","key":"ELT-W1","serial_no":"T288-E-W1","initial_reading":{"date":"2023-12-31","value":1000}},
                           {"unit":"W2","key":"ELT-W2","serial_no":"T288-E-W2","initial_reading":{"date":"2023-12-31","value":2000}}],
            "rest_to":"G","warn_residual_pct":50}],
  "cost_types":["property_tax","lighting_common"]
 }}$j$::jsonb);
    v_bld := (v #>> '{ids,building_ids,0}')::integer;
    v_u1 := (SELECT id FROM units_immo WHERE building_id = v_bld AND unit_no = '1');
    v_u3 := (SELECT id FROM units_immo WHERE building_id = v_bld AND unit_no = '3');
    INSERT INTO billing_groups_immo (code, name, valid_from) VALUES ('T288-BG2', 'Zweiter Abrechnungskreis', DATE '2000-01-01') RETURNING id INTO v_grp2;
    v_bases := jsonb_build_object(
      'immo_api_setup_building', $j${"tag":"T288","effective_from":"2024-01-01",
 "owner":{"name":"Beispiel Hausverwaltung T288 GmbH","code":"T288-OWN"},
 "plot":{"name":"Grundstück T288","street":"Beispielweg 1","city":"Beispielstadt","parcels":[{"parcel_no":"T288/1","area_m2":1200}]},
 "building":{"code":"T288-H1","name":"Haus T288","building_type_code":"apartment_building","street":"Beispielweg 1","city":"Beispielstadt","year_built":1985,
  "units":[
   {"ref":"W1","name":"Wohnung 1","unit_no":"1","unit_type_code":"apartment","living_area":60,"persons":2},
   {"ref":"W2","name":"Wohnung 2","unit_no":"2","unit_type_code":"apartment","living_area":50,"persons":1},
   {"ref":"G","name":"Gaststätte","unit_no":"3","unit_type_code":"restaurant","usable_area":150}
  ],
  "media":[{"medium":"electricity","main":{"key":"ELT-HAUPT","serial_no":"T288-E-HAUPT","initial_reading":{"date":"2023-12-31","value":100000}},
            "unit_meters":[{"unit":"W1","key":"ELT-W1","serial_no":"T288-E-W1","initial_reading":{"date":"2023-12-31","value":1000}},
                           {"unit":"W2","key":"ELT-W2","serial_no":"T288-E-W2","initial_reading":{"date":"2023-12-31","value":2000}}],
            "rest_to":"G","warn_residual_pct":50}],
  "cost_types":["property_tax","lighting_common"]
 }}$j$::jsonb,
      'immo_api_change_meter_swap', jsonb_build_object('effective_date', '2024-07-01', 'meter_point_id', pg_temp.pid('ELT-W1'), 'old_end_reading', jsonb_build_object('value', 1120), 'new_device', jsonb_build_object('serial_no', 'F-NEU', 'initial_reading', jsonb_build_object('value', 50))),
      'immo_api_change_submeter', jsonb_build_object('effective_date', '2024-07-01', 'residual_point_id', pg_temp.pid('ELECTRICITY-REST'), 'unit_id', v_u3, 'key', 'F-G', 'initial_reading', jsonb_build_object('value', 5000)),
      'immo_api_change_tenant_connection', jsonb_build_object('effective_date', '2024-07-01', 'meter_point_id', pg_temp.pid('ELT-W2'), 'final_reading', jsonb_build_object('value', 2100)),
      'immo_api_change_heat_pump', jsonb_build_object('effective_date', '2024-07-01', 'building_id', v_bld, 'is_monovalent_heat_pump', true, 'power_meter', jsonb_build_object('key', 'F-HP', 'serial_no', 'F-HP-1', 'initial_reading', jsonb_build_object('date', '2024-06-30', 'value', 1)), 'consumption_share_pct', 60),
      'immo_api_change_heating', jsonb_build_object('effective_date', '2024-07-01', 'building_id', v_bld, 'heating_type_code', 'gas_boiler', 'consumption_share_pct', 60, 'hot_water', jsonb_build_object('connected', true, 'method_code', 'pct', 'fixed_pct', 18)),
      'immo_api_change_alloc_key', jsonb_build_object('effective_date', '2025-01-01', 'building_id', v_bld, 'cost_type_code', 'property_tax', 'key_type_code', 'equal', 'parts', jsonb_build_array(jsonb_build_object('sort', 0, 'key_type_code', 'equal'))),
      'immo_api_change_occupancy', jsonb_build_object('effective_date', '2024-07-01', 'unit_id', v_u1, 'occupancy_status_code', 'vacant', 'persons', 2, 'readings', jsonb_build_array(jsonb_build_object('meter_point_id', pg_temp.pid('ELT-W1'), 'value', 1100))),
      'immo_api_change_unit_use', jsonb_build_object('effective_date', '2024-07-01', 'unit_id', v_u1, 'unit_type_code', 'office'),
      'immo_api_change_unit_split', jsonb_build_object('effective_date', '2024-07-01', 'unit_id', v_u3, 'parts', jsonb_build_array(jsonb_build_object('ref', 'G1', 'name', 'Teil 1', 'unit_no', '3a', 'unit_type_code', 'restaurant', 'usable_area', 70), jsonb_build_object('ref', 'G2', 'name', 'Teil 2', 'unit_no', '3b', 'unit_type_code', 'restaurant', 'usable_area', 80))),
      'immo_api_change_unit_merge', jsonb_build_object('effective_date', '2024-07-01', 'unit_ids', jsonb_build_array(v_u1, (SELECT id FROM units_immo WHERE building_id = v_bld AND unit_no = '2')), 'unit', jsonb_build_object('ref', 'M', 'name', 'Zusammengelegt', 'unit_no', '12', 'unit_type_code', 'apartment', 'living_area', 110)),
      'immo_api_change_owner', jsonb_build_object('effective_date', '2026-03-01', 'building_id', v_bld, 'new_owner_id', (SELECT id FROM owners_immo ORDER BY id DESC LIMIT 1)),
      'immo_api_change_group', jsonb_build_object('effective_date', '2024-07-01', 'building_id', v_bld, 'to_billing_group_id', v_grp2));
    -- 1. nicht-objektartige Nutzlasten
    FOR b IN SELECT key AS fn FROM jsonb_each(v_bases) LOOP
        FOR v_g IN SELECT * FROM unnest(ARRAY['null', '[]', '"x"', '1', 'true', '{}', '{"effective_date":"2024-07-01"}', '{"building_id":"x"}', '{"building_id":999999,"effective_date":"2024-07-01"}']::jsonb[]) LOOP
            v_calls := v_calls + 1;
            BEGIN
                EXECUTE format('SELECT %I($1)', b.fn) USING v_g;
            EXCEPTION WHEN OTHERS THEN
                IF SQLERRM NOT LIKE 'IMMO\_%' OR SQLERRM = 'IMMO_S3_DRYRUN' THEN v_bad := v_bad || jsonb_build_array(jsonb_build_object('fn', b.fn, 'value', v_g, 'message', left(SQLERRM, 200), 'state', SQLSTATE)); END IF;
            END;
        END LOOP;
    END LOOP;
    -- 2. Mutation jeder Stelle der gültigen Nutzlast
    FOR b IN SELECT key AS fn, value AS base FROM jsonb_each(v_bases) LOOP
        v_g := pg_temp.fuzz(b.fn, b.base);
        v_calls := v_calls + (v_g ->> 'calls')::integer;
        v_bad := v_bad || (v_g -> 'bad');
    END LOOP;
    IF jsonb_array_length(v_bad) > 0 THEN
        RAISE EXCEPTION 'Rohfehler (% von % Aufrufen): %', jsonb_array_length(v_bad), v_calls, (SELECT left(jsonb_agg(x)::text, 2500) FROM (SELECT DISTINCT ON (e ->> 'fn', e ->> 'message') jsonb_build_object('fn', e ->> 'fn', 'path', e -> 'path', 'value', e -> 'value', 'message', e ->> 'message') x FROM jsonb_array_elements(v_bad) e ORDER BY e ->> 'fn', e ->> 'message') q);
    END IF;
    PERFORM pg_temp.assert_eq('viele aufrufe', v_calls > 1000, true);
    RAISE NOTICE 'OK 288-fuzz-ohne-rohfehler (% Aufrufe)', v_calls;
END $$;
ROLLBACK;
