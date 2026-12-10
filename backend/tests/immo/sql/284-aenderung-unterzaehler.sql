-- 284-aenderung-unterzaehler.sql: Unterzähler nachträglich in der Gaststätte: der Rest sinkt ab dem Stichtag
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

DO $$
DECLARE v jsonb; v_rest integer; v_unit integer; v_new integer; v_p jsonb; v_n integer;
BEGIN
    PERFORM set_config('oserp.employee_id', '1119', true);
    DELETE FROM user_scopes_immo;
    PERFORM immo_setup_building($j${"tag":"T284","effective_from":"2024-01-01",
 "owner":{"name":"Beispiel Hausverwaltung T284 GmbH","code":"T284-OWN"},
 "plot":{"name":"Grundstück T284","street":"Beispielweg 1","city":"Beispielstadt","parcels":[{"parcel_no":"T284/1","area_m2":1200}]},
 "building":{"code":"T284-H1","name":"Haus T284","building_type_code":"apartment_building","street":"Beispielweg 1","city":"Beispielstadt","year_built":1985,
  "units":[
   {"ref":"W1","name":"Wohnung 1","unit_no":"1","unit_type_code":"apartment","living_area":60,"persons":2},
   {"ref":"W2","name":"Wohnung 2","unit_no":"2","unit_type_code":"apartment","living_area":50,"persons":1},
   {"ref":"G","name":"Gaststätte","unit_no":"3","unit_type_code":"restaurant","usable_area":150}
  ],
  "media":[{"medium":"electricity","main":{"key":"ELT-HAUPT","serial_no":"T284-E-HAUPT","initial_reading":{"date":"2023-12-31","value":100000}},
            "unit_meters":[{"unit":"W1","key":"ELT-W1","serial_no":"T284-E-W1","initial_reading":{"date":"2023-12-31","value":1000}},
                           {"unit":"W2","key":"ELT-W2","serial_no":"T284-E-W2","initial_reading":{"date":"2023-12-31","value":2000}}],
            "rest_to":"G","warn_residual_pct":50}],
  "cost_types":["property_tax","lighting_common"]
 }}$j$::jsonb);
    v_rest := pg_temp.pid('ELECTRICITY-REST');
    v_unit := (SELECT id FROM units_immo WHERE unit_no = '3' AND name = 'Gaststätte' ORDER BY id DESC LIMIT 1);
    -- erste Jahreshälfte: Haupt 400, W1 80, W2 40 -> Rest 280
    PERFORM pg_temp.rd('ELT-HAUPT', DATE '2024-06-30', 100400);
    PERFORM pg_temp.rd('ELT-W1', DATE '2024-06-30', 1080);
    PERFORM pg_temp.rd('ELT-W2', DATE '2024-06-30', 2040);
    PERFORM pg_temp.assert_eq('rest vorher', pg_temp.qty('ELECTRICITY-REST', DATE '2024-01-01', DATE '2024-06-30'), 280.0);
    v_p := jsonb_build_object('effective_date', '2024-07-01', 'residual_point_id', v_rest, 'unit_id', v_unit, 'key', 'ELT-G', 'serial_no', 'T284-E-G',
                              'initial_reading', jsonb_build_object('value', 5000));
    -- Vorschau
    v := immo_change_submeter(v_p || '{"dry_run":true}'::jsonb);
    PERFORM pg_temp.assert_eq('dry', v ->> 'dry_run', 'true');
    PERFORM pg_temp.assert_eq('dry nichts', (SELECT count(*) FROM meter_points_immo WHERE code = 'ELT-G')::integer, 0);
    -- anwenden
    v := immo_change_submeter(v_p);
    PERFORM pg_temp.assert_eq('ok', v ->> 'ok', 'true');
    v_new := (v #>> '{result,meter_point_id}')::integer;
    PERFORM pg_temp.assert_eq('neue messstelle in einheit', (SELECT unit_id FROM meter_points_immo WHERE id = v_new), v_unit);
    PERFORM pg_temp.assert_eq('term -1 ab stichtag', (SELECT coefficient FROM meter_terms_immo WHERE parent_point_id = v_rest AND child_point_id = v_new AND valid_from = DATE '2024-07-01'), -1.0);
    PERFORM pg_temp.assert_eq('zuordnung', (SELECT count(*) FROM meter_assignments_immo WHERE meter_point_id = v_new AND target_code = 'unit' AND unit_id = v_unit)::integer, 1);
    PERFORM pg_temp.assert_eq('anfangsablesung', (SELECT count(*) FROM meter_readings_immo WHERE meter_point_id = v_new AND reading_kind_code = 'install_start' AND reading_date = DATE '2024-06-30' AND value = 5000)::integer, 1);
    PERFORM pg_temp.assert_eq('protokoll', (SELECT count(*) FROM structure_changes_immo WHERE change_type_code = 'submeter_added')::integer, 1);
    -- zweite Jahreshälfte: Haupt 600, W1 120, W2 60, G 200 -> Rest 220 (vorher wäre er 420)
    PERFORM pg_temp.rd('ELT-HAUPT', DATE '2024-12-31', 101000);
    PERFORM pg_temp.rd('ELT-W1', DATE '2024-12-31', 1200);
    PERFORM pg_temp.rd('ELT-W2', DATE '2024-12-31', 2100);
    PERFORM pg_temp.rd('ELT-G', DATE '2024-12-31', 5200);
    PERFORM pg_temp.assert_eq('rest nachher', pg_temp.qty('ELECTRICITY-REST', DATE '2024-07-01', DATE '2024-12-31'), 220.0);
    PERFORM pg_temp.assert_eq('rest vorher unverändert', pg_temp.qty('ELECTRICITY-REST', DATE '2024-01-01', DATE '2024-06-30'), 280.0);
    -- Wiederholung: nichts doppelt
    v := immo_change_submeter(v_p);
    PERFORM pg_temp.assert_eq('wiederholung ok', v ->> 'ok', 'true');
    PERFORM pg_temp.assert_eq('messstelle einmal', (SELECT count(*) FROM meter_points_immo WHERE code = 'ELT-G')::integer, 1);
    PERFORM pg_temp.assert_eq('term einmal', (SELECT count(*) FROM meter_terms_immo WHERE parent_point_id = v_rest AND child_point_id = v_new)::integer, 1);
    -- fehlende Einheit und fehlender Schlüssel
    PERFORM pg_temp.expect_fail(format($q$SELECT immo_change_submeter('{"effective_date":"2024-07-01","residual_point_id":%s,"key":"X"}'::jsonb)$q$, v_rest), 'IMMO_');
    PERFORM pg_temp.expect_fail(format($q$SELECT immo_change_submeter('{"effective_date":"2024-07-01","residual_point_id":%s,"unit_id":%s}'::jsonb)$q$, v_rest, v_unit), 'IMMO_PARAM');
    -- ohne Anfangsstand: Aufgabe statt Erfindung
    v := immo_change_submeter(jsonb_build_object('effective_date', '2024-08-01', 'residual_point_id', v_rest, 'unit_id', (SELECT id FROM units_immo WHERE unit_no = '1' ORDER BY id DESC LIMIT 1), 'key', 'ELT-W1B', 'supply_party', 'landlord'));
    PERFORM pg_temp.assert_eq('aufgabe anfangsstand', (SELECT count(*) FROM jsonb_array_elements(v -> 'tasks') t WHERE t ->> 'type' = 'key_reading')::integer >= 1, true);
    RAISE NOTICE 'OK 284-aenderung-unterzaehler';
END $$;
ROLLBACK;
