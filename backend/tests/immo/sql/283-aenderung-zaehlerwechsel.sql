-- 283-aenderung-zaehlerwechsel.sql: Zählerwechsel unterjährig: Verbrauch über beide Geräte stimmt, dry_run, Wiederholung, fehlende Stände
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
DECLARE v jsonb; v_pt integer; v_old integer; v_new integer; v_s0 jsonb; v_ch jsonb; v_p jsonb;
BEGIN
    PERFORM set_config('oserp.employee_id', '1119', true);
    DELETE FROM user_scopes_immo;
    PERFORM immo_setup_building($j${"tag":"T283","effective_from":"2024-01-01",
 "owner":{"name":"Beispiel Hausverwaltung T283 GmbH","code":"T283-OWN"},
 "plot":{"name":"Grundstück T283","street":"Beispielweg 1","city":"Beispielstadt","parcels":[{"parcel_no":"T283/1","area_m2":1200}]},
 "building":{"code":"T283-H1","name":"Haus T283","building_type_code":"apartment_building","street":"Beispielweg 1","city":"Beispielstadt","year_built":1985,
  "units":[
   {"ref":"W1","name":"Wohnung 1","unit_no":"1","unit_type_code":"apartment","living_area":60,"persons":2},
   {"ref":"W2","name":"Wohnung 2","unit_no":"2","unit_type_code":"apartment","living_area":50,"persons":1},
   {"ref":"G","name":"Gaststätte","unit_no":"3","unit_type_code":"restaurant","usable_area":150}
  ],
  "media":[{"medium":"electricity","main":{"key":"ELT-HAUPT","serial_no":"T283-E-HAUPT","initial_reading":{"date":"2023-12-31","value":100000}},
            "unit_meters":[{"unit":"W1","key":"ELT-W1","serial_no":"T283-E-W1","initial_reading":{"date":"2023-12-31","value":1000}},
                           {"unit":"W2","key":"ELT-W2","serial_no":"T283-E-W2","initial_reading":{"date":"2023-12-31","value":2000}}],
            "rest_to":"G","warn_residual_pct":50}],
  "cost_types":["property_tax","lighting_common"]
 }}$j$::jsonb);
    v_pt := pg_temp.pid('ELT-W1');
    v_p := jsonb_build_object('effective_date', '2024-07-01', 'meter_point_id', v_pt, 'old_end_reading', jsonb_build_object('value', 1120),
                              'new_device', jsonb_build_object('serial_no', 'T283-E-W1-NEU', 'initial_reading', jsonb_build_object('value', 50)));
    -- ohne Stände wird der Wechsel abgelehnt (beide Stände sind zwingend)
    PERFORM pg_temp.expect_fail(format($q$SELECT immo_change_meter_swap('{"effective_date":"2024-07-01","meter_point_id":%s,"new_device":{"serial_no":"X1"}}'::jsonb)$q$, v_pt), 'IMMO_PARAM');
    PERFORM pg_temp.expect_fail(format($q$SELECT immo_change_meter_swap('{"effective_date":"2024-07-01","meter_point_id":%s,"old_end_reading":{"value":1120},"new_device":{"serial_no":"X1"}}'::jsonb)$q$, v_pt), 'IMMO_PARAM');
    PERFORM pg_temp.expect_fail('SELECT immo_change_meter_swap(''{"meter_point_id":1,"new_device":{}}''::jsonb)', 'IMMO_PARAM');
    -- Vorschau ändert nichts
    v_s0 := jsonb_build_object('d', (SELECT count(*) FROM meter_devices_immo), 'r', (SELECT count(*) FROM meter_readings_immo), 'c', (SELECT count(*) FROM structure_changes_immo));
    v := immo_change_meter_swap(v_p || '{"dry_run":true}'::jsonb);
    PERFORM pg_temp.assert_eq('dry', v ->> 'dry_run', 'true');
    PERFORM pg_temp.assert_eq('dry applied', v ->> 'applied', 'false');
    PERFORM pg_temp.assert_eq('dry unverändert', jsonb_build_object('d', (SELECT count(*) FROM meter_devices_immo), 'r', (SELECT count(*) FROM meter_readings_immo), 'c', (SELECT count(*) FROM structure_changes_immo)), v_s0);
    -- Anwenden
    v := immo_change_meter_swap(v_p);
    PERFORM pg_temp.assert_eq('ok', v ->> 'ok', 'true');
    PERFORM pg_temp.assert_eq('applied', v ->> 'applied', 'true');
    v_old := (v #>> '{result,old_device_id}')::integer;
    v_new := (v #>> '{result,new_device_id}')::integer;
    PERFORM pg_temp.assert_eq('altes gerät bis vortag', (SELECT valid_to FROM meter_devices_immo WHERE id = v_old), DATE '2024-06-30');
    PERFORM pg_temp.assert_eq('neues gerät ab tag X', (SELECT valid_from FROM meter_devices_immo WHERE id = v_new), DATE '2024-07-01');
    PERFORM pg_temp.assert_eq('altes gerät nicht gelöscht', (SELECT count(*) FROM meter_devices_immo WHERE meter_point_id = v_pt)::integer, 2);
    PERFORM pg_temp.assert_eq('register übernommen', (SELECT count(*) FROM meter_registers_immo WHERE device_id = v_new)::integer, 1);
    PERFORM pg_temp.assert_eq('endstand', (SELECT count(*) FROM meter_readings_immo WHERE meter_point_id = v_pt AND reading_kind_code = 'removal_end' AND reading_date = DATE '2024-06-30' AND value = 1120)::integer, 1);
    PERFORM pg_temp.assert_eq('anfangsstand', (SELECT count(*) FROM meter_readings_immo WHERE meter_point_id = v_pt AND reading_kind_code = 'install_start' AND reading_date = DATE '2024-07-01' AND value = 50)::integer, 1);
    PERFORM pg_temp.assert_eq('protokoll', (SELECT count(*) FROM structure_changes_immo WHERE change_type_code = 'meter_swap' AND is_applied)::integer, 1);
    PERFORM pg_temp.assert_eq('protokoll id', (v ->> 'change_id')::bigint, (SELECT max(id) FROM structure_changes_immo));
    -- Jahresendstand am neuen Gerät; Verbrauch = (1120-1000) + (150-50) = 220
    PERFORM pg_temp.rd('ELT-W1', DATE '2024-12-31', 150);
    PERFORM pg_temp.assert_eq('verbrauch über beide geräte', pg_temp.qty('ELT-W1', DATE '2024-01-01', DATE '2024-12-31'), 220.0);
    -- erste Jahreshälfte nur aus dem alten Gerät
    PERFORM pg_temp.assert_eq('verbrauch altes gerät', pg_temp.qty('ELT-W1', DATE '2024-01-01', DATE '2024-06-30'), 120.0);
    -- Wiederholung legt nichts doppelt an
    v := immo_change_meter_swap(v_p);
    PERFORM pg_temp.assert_eq('wiederholung ok', v ->> 'ok', 'true');
    PERFORM pg_temp.assert_eq('wiederholung geräte', (SELECT count(*) FROM meter_devices_immo WHERE meter_point_id = v_pt)::integer, 2);
    PERFORM pg_temp.assert_eq('wiederholung hinweis', (SELECT count(*) FROM jsonb_array_elements(v -> 'warnings') w WHERE w ->> 'code' = 'already_applied')::integer, 1);
    PERFORM pg_temp.assert_eq('endstand einmal', (SELECT count(*) FROM meter_readings_immo WHERE meter_point_id = v_pt AND reading_kind_code = 'removal_end')::integer, 1);
    RAISE NOTICE 'OK 283-aenderung-zaehlerwechsel';
END $$;
ROLLBACK;
