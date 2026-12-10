-- 286-aenderung-gesperrt.sql: Änderung im festgeschriebenen Zeitraum: IMMO_LOCKED mit Hinweis neue Fassung nötig, Vorschau warnt, Bestätigung erlaubt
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
DECLARE v jsonb; v_bld integer; v_grp integer; v_owner integer; v_pt integer; v_s integer; v_msg text; v_det text; v_n integer;
BEGIN
    PERFORM set_config('oserp.employee_id', '1119', true);
    DELETE FROM user_scopes_immo;
    v := immo_setup_building($j${"tag":"T286","effective_from":"2024-01-01",
 "owner":{"name":"Beispiel Hausverwaltung T286 GmbH","code":"T286-OWN"},
 "plot":{"name":"Grundstück T286","street":"Beispielweg 1","city":"Beispielstadt","parcels":[{"parcel_no":"T286/1","area_m2":1200}]},
 "building":{"code":"T286-H1","name":"Haus T286","building_type_code":"apartment_building","street":"Beispielweg 1","city":"Beispielstadt","year_built":1985,
  "units":[
   {"ref":"W1","name":"Wohnung 1","unit_no":"1","unit_type_code":"apartment","living_area":60,"persons":2},
   {"ref":"W2","name":"Wohnung 2","unit_no":"2","unit_type_code":"apartment","living_area":50,"persons":1},
   {"ref":"G","name":"Gaststätte","unit_no":"3","unit_type_code":"restaurant","usable_area":150}
  ],
  "media":[{"medium":"electricity","main":{"key":"ELT-HAUPT","serial_no":"T286-E-HAUPT","initial_reading":{"date":"2023-12-31","value":100000}},
            "unit_meters":[{"unit":"W1","key":"ELT-W1","serial_no":"T286-E-W1","initial_reading":{"date":"2023-12-31","value":1000}},
                           {"unit":"W2","key":"ELT-W2","serial_no":"T286-E-W2","initial_reading":{"date":"2023-12-31","value":2000}}],
            "rest_to":"G","warn_residual_pct":50}],
  "cost_types":["property_tax","lighting_common"]
 }}$j$::jsonb);
    v_bld := (v #>> '{ids,building_ids,0}')::integer;
    v_owner := (v #>> '{ids,owner_id}')::integer;
    v_grp := (SELECT billing_group_id FROM billing_group_members_immo WHERE building_id = v_bld ORDER BY id LIMIT 1);
    v_pt := pg_temp.pid('ELT-W1');
    INSERT INTO settlements_immo (billing_group_id, settlement_kind_code, owner_id, period_from, period_to, status_code, is_locked, version_no)
        VALUES (v_grp, 'operating_costs', v_owner, DATE '2024-01-01', DATE '2024-12-31', 'final', false, 1) RETURNING id INTO v_s;
    UPDATE settlements_immo SET is_locked = true WHERE id = v_s;
    v_n := (SELECT count(*) FROM meter_devices_immo);
    -- Stichtag im festgeschriebenen Zeitraum: abgelehnt, nichts geschrieben
    BEGIN
        PERFORM immo_change_meter_swap(jsonb_build_object('effective_date', '2024-07-01', 'meter_point_id', v_pt, 'old_end_reading', jsonb_build_object('value', 1120),
                'new_device', jsonb_build_object('serial_no', 'T286-NEU', 'initial_reading', jsonb_build_object('value', 50))));
        RAISE EXCEPTION 'kein Fehler trotz festgeschriebener Abrechnung';
    EXCEPTION WHEN OTHERS THEN
        IF SQLERRM <> 'IMMO_LOCKED' THEN RAISE EXCEPTION 'falsche Meldung: %', SQLERRM; END IF;
        GET STACKED DIAGNOSTICS v_det = PG_EXCEPTION_DETAIL;
    END;
    PERFORM pg_temp.assert_eq('hinweis neue fassung', position('neue Fassung' IN v_det) > 0, true);
    PERFORM pg_temp.assert_eq('settlement im detail', (v_det::jsonb #>> '{params,settlements,0,settlement_id}')::integer, v_s);
    PERFORM pg_temp.assert_eq('nichts geschrieben', (SELECT count(*) FROM meter_devices_immo), v_n::bigint);
    PERFORM pg_temp.assert_eq('kein protokoll', (SELECT count(*) FROM structure_changes_immo)::integer, 0);
    -- dieselbe Sperre bei anderen Änderungen
    PERFORM pg_temp.expect_fail(format($q$SELECT immo_change_alloc_key('{"effective_date":"2024-07-01","building_id":%s,"cost_type_code":"property_tax","key_type_code":"equal"}'::jsonb)$q$, v_bld), 'IMMO_LOCKED');
    PERFORM pg_temp.expect_fail(format($q$SELECT immo_change_occupancy('{"effective_date":"2024-07-01","unit_id":%s,"occupancy_status_code":"vacant"}'::jsonb)$q$, (SELECT id FROM units_immo WHERE unit_no = '1' ORDER BY id DESC LIMIT 1)), 'IMMO_LOCKED');
    -- Vorschau meldet statt zu werfen
    v := immo_change_meter_swap(jsonb_build_object('effective_date', '2024-07-01', 'meter_point_id', v_pt, 'dry_run', true, 'allow_missing_readings', true,
            'new_device', jsonb_build_object('serial_no', 'T286-NEU')));
    PERFORM pg_temp.assert_eq('dry warnt', (SELECT count(*) FROM jsonb_array_elements(v -> 'warnings') w WHERE w ->> 'code' = 'locked_settlement')::integer, 1);
    -- bestätigt: erlaubt, mit Hinweis und Aufgabe für die neue Fassung
    v := immo_change_meter_swap(jsonb_build_object('effective_date', '2024-07-01', 'meter_point_id', v_pt, 'acknowledge_locked', true, 'old_end_reading', jsonb_build_object('value', 1120),
            'new_device', jsonb_build_object('serial_no', 'T286-NEU', 'initial_reading', jsonb_build_object('value', 50))));
    PERFORM pg_temp.assert_eq('bestätigt ok', v ->> 'ok', 'true');
    PERFORM pg_temp.assert_eq('warnung', (SELECT count(*) FROM jsonb_array_elements(v -> 'warnings') w WHERE w ->> 'code' = 'locked_settlement')::integer, 1);
    PERFORM pg_temp.assert_eq('aufgabe neue fassung', (SELECT count(*) FROM jsonb_array_elements(v -> 'tasks') t WHERE t ->> 'type' = 'new_settlement_version')::integer, 1);
    PERFORM pg_temp.assert_eq('abrechnung unverändert', (SELECT is_locked FROM settlements_immo WHERE id = v_s), true);
    -- nach dem Zeitraum: keine Sperre
    v := immo_change_alloc_key(jsonb_build_object('effective_date', '2025-01-01', 'building_id', v_bld, 'cost_type_code', 'property_tax', 'key_type_code', 'equal'));
    PERFORM pg_temp.assert_eq('nach zeitraum frei', v ->> 'ok', 'true');
    RAISE NOTICE 'OK 286-aenderung-gesperrt';
END $$;
ROLLBACK;
