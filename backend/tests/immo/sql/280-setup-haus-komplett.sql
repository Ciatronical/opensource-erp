-- 280-setup-haus-komplett.sql: ein Haus mit 4 Wohnungen, Gewerbe und Rest-Strom-Baum in einem Aufruf (immo_setup_building), danach Zählerbaum und Verbrauch des Rests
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

DO $$
DECLARE
    v jsonb; v_bld integer; v_rest integer; v_tree jsonb; v_c jsonb;
BEGIN
    PERFORM set_config('oserp.employee_id', '1119', true);
    DELETE FROM user_scopes_immo;
    v := immo_setup_building($j${"tag":"T280","effective_from":"2024-01-01",
 "owner":{"name":"Beispiel Hausverwaltung GmbH","code":"T280-OWN"},
 "plot":{"name":"Grundstück Beispielweg 1","street":"Beispielweg 1","city":"Beispielstadt","parcels":[{"parcel_no":"1/1","area_m2":1200}]},
 "building":{"code":"T280-H1","name":"Haus Beispielweg 1","building_type_code":"apartment_building","street":"Beispielweg 1","city":"Beispielstadt","year_built":1985,
  "units":[
   {"ref":"W1","name":"Wohnung 1","unit_no":"1","unit_type_code":"apartment","living_area":60,"persons":2},
   {"ref":"W2","name":"Wohnung 2","unit_no":"2","unit_type_code":"apartment","living_area":50,"persons":1},
   {"ref":"W3","name":"Wohnung 3","unit_no":"3","unit_type_code":"apartment","living_area":70,"persons":3},
   {"ref":"W4","name":"Wohnung 4","unit_no":"4","unit_type_code":"apartment","living_area":45,"persons":1},
   {"ref":"G","name":"Gaststätte","unit_no":"5","unit_type_code":"restaurant","usable_area":150}
  ],
  "media":[{"medium":"electricity","main":{"key":"ELT-HAUPT","serial_no":"T280-E-HAUPT","initial_reading":{"date":"2023-12-31","value":100000}},
            "unit_meters":[{"unit":"W1","key":"ELT-W1","serial_no":"T280-E-W1","initial_reading":{"date":"2023-12-31","value":1000}},
                           {"unit":"W2","key":"ELT-W2","serial_no":"T280-E-W2","initial_reading":{"date":"2023-12-31","value":2000}},
                           {"unit":"W3","key":"ELT-W3","serial_no":"T280-E-W3","initial_reading":{"date":"2023-12-31","value":3000}},
                           {"unit":"W4","key":"ELT-W4","serial_no":"T280-E-W4","initial_reading":{"date":"2023-12-31","value":4000}}],
            "rest_to":"G","warn_residual_pct":50}],
  "cost_types":["property_tax","lighting_common"]
 }}$j$::jsonb);
    PERFORM pg_temp.assert_eq('ok', v ->> 'ok', 'true');
    v_bld := (v #>> '{ids,building_ids,0}')::integer;
    PERFORM pg_temp.assert_eq('units', (SELECT count(*) FROM units_immo WHERE building_id = v_bld)::integer, 5);
    PERFORM pg_temp.assert_eq('physical points', (SELECT count(*) FROM meter_points_immo WHERE code LIKE 'ELT-%' AND point_kind_code = 'physical')::integer, 5);
    PERFORM pg_temp.assert_eq('virtual rest', (SELECT count(*) FROM meter_points_immo WHERE point_kind_code = 'virtual' AND medium_code = 'electricity')::integer, 1);
    v_rest := (SELECT id FROM meter_points_immo WHERE point_kind_code = 'virtual' AND medium_code = 'electricity' ORDER BY id DESC LIMIT 1);
    PERFORM pg_temp.assert_eq('terms', (SELECT count(*) FROM meter_terms_immo WHERE parent_point_id = v_rest)::integer, 5);
    PERFORM pg_temp.assert_eq('term haupt', (SELECT coefficient FROM meter_terms_immo WHERE parent_point_id = v_rest AND child_point_id = pg_temp.pid('ELT-HAUPT')), 1.0);
    PERFORM pg_temp.assert_eq('term w1', (SELECT coefficient FROM meter_terms_immo WHERE parent_point_id = v_rest AND child_point_id = pg_temp.pid('ELT-W1')), -1.0);
    -- Rest ist der Gaststätte zugeordnet
    PERFORM pg_temp.assert_eq('rest assign', (SELECT count(*) FROM meter_assignments_immo WHERE meter_point_id = v_rest AND target_code = 'unit' AND unit_id = (SELECT id FROM units_immo WHERE building_id = v_bld AND unit_no = '5'))::integer, 1);
    PERFORM pg_temp.assert_eq('anfangsstaende', (SELECT count(*) FROM meter_readings_immo WHERE reading_date = DATE '2023-12-31')::integer, 5);
    -- Stände am Jahresende: Haupt 1000, W1 200, W2 100, W3 300, W4 50 -> Rest 350
    PERFORM pg_temp.rd('ELT-HAUPT', DATE '2024-12-31', 101000);
    PERFORM pg_temp.rd('ELT-W1', DATE '2024-12-31', 1200);
    PERFORM pg_temp.rd('ELT-W2', DATE '2024-12-31', 2100);
    PERFORM pg_temp.rd('ELT-W3', DATE '2024-12-31', 3300);
    PERFORM pg_temp.rd('ELT-W4', DATE '2024-12-31', 4050);
    PERFORM pg_temp.assert_eq('haupt', pg_temp.qty('ELT-HAUPT', DATE '2024-01-01', DATE '2024-12-31'), 1000.0);
    v_c := immo_point_consumption(v_rest, DATE '2024-01-01', DATE '2024-12-31');
    PERFORM pg_temp.assert_eq('rest', (v_c ->> 'quantity')::numeric, 350.0);
    v_tree := immo_meter_tree(NULL, DATE '2024-06-30', NULL, v_bld);
    PERFORM pg_temp.assert_eq('tree', jsonb_typeof(v_tree), 'object');
    PERFORM pg_temp.assert_eq('tree text', position('ELT-W3' IN v_tree::text) > 0, true);
    PERFORM pg_temp.assert_eq('kostenregeln', (SELECT count(*) FROM alloc_rules_immo WHERE cost_type_code IN ('property_tax', 'lighting_common'))::integer, 2);
    RAISE NOTICE 'OK 280-setup-haus-komplett';
END $$;
ROLLBACK;
