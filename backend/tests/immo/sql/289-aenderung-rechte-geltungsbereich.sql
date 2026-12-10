-- 289-aenderung-rechte-geltungsbereich.sql: Rechte und Geltungsbereich: fremde Häuser, Nur-Lesen, ohne Zuordnung, Haus anlegen im Teilbereich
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

CREATE FUNCTION pg_temp.fail(p_sql text) RETURNS text LANGUAGE plpgsql AS $f$
BEGIN
    BEGIN EXECUTE p_sql; EXCEPTION WHEN OTHERS THEN RETURN SQLERRM; END;
    RETURN 'OK';
END $f$;
DO $$
DECLARE
    v jsonb; v_ba integer; v_bb integer; v_oa integer; v_ob integer; v_pt_a integer; v_pt_b integer; v_u_b integer;
    v_house text := $j${"tag":"T289A","effective_from":"2024-01-01",
 "owner":{"name":"Beispiel Hausverwaltung T289A GmbH","code":"T289A-OWN"},
 "plot":{"name":"Grundstück T289A","street":"Beispielweg 1","city":"Beispielstadt","parcels":[{"parcel_no":"T289A/1","area_m2":1200}]},
 "building":{"code":"T289A-H1","name":"Haus T289A","building_type_code":"apartment_building","street":"Beispielweg 1","city":"Beispielstadt","year_built":1985,
  "units":[
   {"ref":"W1","name":"Wohnung 1","unit_no":"1","unit_type_code":"apartment","living_area":60,"persons":2},
   {"ref":"W2","name":"Wohnung 2","unit_no":"2","unit_type_code":"apartment","living_area":50,"persons":1},
   {"ref":"G","name":"Gaststätte","unit_no":"3","unit_type_code":"restaurant","usable_area":150}
  ],
  "media":[{"medium":"electricity","main":{"key":"ELT-HAUPT","serial_no":"T289A-E-HAUPT","initial_reading":{"date":"2023-12-31","value":100000}},
            "unit_meters":[{"unit":"W1","key":"ELT-W1","serial_no":"T289A-E-W1","initial_reading":{"date":"2023-12-31","value":1000}},
                           {"unit":"W2","key":"ELT-W2","serial_no":"T289A-E-W2","initial_reading":{"date":"2023-12-31","value":2000}}],
            "rest_to":"G","warn_residual_pct":50}],
  "cost_types":["property_tax","lighting_common"]
 }}$j$;
    v_pa jsonb; v_msg text;
BEGIN
    PERFORM set_config('oserp.employee_id', '1121', true);
    DELETE FROM user_scopes_immo;
    INSERT INTO user_scopes_immo (employee_id, role_code, valid_from) VALUES (1121, 'admin', '2000-01-01');
    v := immo_api_setup_building(v_house::jsonb);
    v_ba := (v #>> '{ids,building_ids,0}')::integer; v_oa := (v #>> '{ids,owner_id}')::integer;
    v := immo_api_setup_building(replace(replace(v_house, 'T289A', 'T289B'), 'T289A-OWN', 'T289B-OWN')::jsonb);
    v_bb := (v #>> '{ids,building_ids,0}')::integer; v_ob := (v #>> '{ids,owner_id}')::integer;
    PERFORM pg_temp.assert_eq('zwei eigentümer', v_oa <> v_ob, true);
    v_pt_a := (SELECT id FROM meter_points_immo WHERE code = 'ELT-W1' AND unit_id IN (SELECT id FROM units_immo WHERE building_id = v_ba));
    v_pt_b := (SELECT id FROM meter_points_immo WHERE code = 'ELT-W1' AND unit_id IN (SELECT id FROM units_immo WHERE building_id = v_bb));
    v_u_b := (SELECT id FROM units_immo WHERE building_id = v_bb AND unit_no = '1');
    -- Mitarbeiter 1119: Sachbearbeiter nur für Eigentümer A; 1120: nur lesen für B; 1122 ohne Zuordnung
    INSERT INTO user_scopes_immo (employee_id, role_code, owner_id, valid_from) VALUES (1119, 'clerk', v_oa, '2000-01-01'), (1120, 'readonly', v_ob, '2000-01-01');
    PERFORM set_config('oserp.employee_id', '1119', true);
    -- eigenes Haus: erlaubt
    v := immo_api_change_unit_use(jsonb_build_object('effective_date', '2024-07-01', 'unit_id', (SELECT id FROM units_immo WHERE building_id = v_ba AND unit_no = '1'), 'unit_type_code', 'office'));
    PERFORM pg_temp.assert_eq('eigenes haus', v ->> 'ok', 'true');
    v := immo_api_change_occupancy(jsonb_build_object('effective_date', '2024-07-01', 'unit_id', (SELECT id FROM units_immo WHERE building_id = v_ba AND unit_no = '2'), 'occupancy_status_code', 'vacant', 'dry_run', true));
    PERFORM pg_temp.assert_eq('eigenes haus vorschau', v ->> 'dry_run', 'true');
    -- fremdes Haus: nichts geht, weder über Haus, Einheit noch Messstelle
    PERFORM pg_temp.assert_eq('fremd über haus', pg_temp.fail(format($q$SELECT immo_api_change_alloc_key('{"effective_date":"2025-01-01","building_id":%s,"cost_type_code":"property_tax","key_type_code":"equal"}'::jsonb)$q$, v_bb)), 'IMMO_FORBIDDEN');
    PERFORM pg_temp.assert_eq('fremd über einheit', pg_temp.fail(format($q$SELECT immo_api_change_unit_use('{"effective_date":"2024-07-01","unit_id":%s,"unit_type_code":"office"}'::jsonb)$q$, v_u_b)), 'IMMO_FORBIDDEN');
    PERFORM pg_temp.assert_eq('fremd über messstelle', pg_temp.fail(format($q$SELECT immo_api_change_meter_swap('{"effective_date":"2024-07-01","meter_point_id":%s,"old_end_reading":{"value":1},"new_device":{"serial_no":"X","initial_reading":{"value":1}}}'::jsonb)$q$, v_pt_b)), 'IMMO_FORBIDDEN');
    PERFORM pg_temp.assert_eq('fremd mit eigenem haus als hülle', pg_temp.fail(format($q$SELECT immo_api_change_meter_swap('{"effective_date":"2024-07-01","building_id":%s,"meter_point_id":%s,"old_end_reading":{"value":1},"new_device":{"serial_no":"X","initial_reading":{"value":1}}}'::jsonb)$q$, v_ba, v_pt_b)), 'IMMO_FORBIDDEN');
    PERFORM pg_temp.assert_eq('fremd vorschau', pg_temp.fail(format($q$SELECT immo_api_change_group('{"effective_date":"2024-07-01","building_id":%s,"to_billing_group_id":1,"dry_run":true}'::jsonb)$q$, v_bb)), 'IMMO_FORBIDDEN');
    -- Haus anlegen im Teilbereich: nur für den eigenen Eigentümer
    PERFORM pg_temp.assert_eq('anlegen fremder eigentümer', pg_temp.fail(format($q$SELECT immo_api_setup_building(jsonb_build_object('owner_id', %s, 'tag', 'T289X', 'building', jsonb_build_object('name', 'Fremdes Haus')))$q$, v_ob)), 'IMMO_FORBIDDEN');
    -- Nur-Lesen darf nicht schreiben, auch nicht im eigenen Bereich
    PERFORM set_config('oserp.employee_id', '1120', true);
    PERFORM pg_temp.assert_eq('nur lesen schreibt', pg_temp.fail(format($q$SELECT immo_api_change_unit_use('{"effective_date":"2024-07-01","unit_id":%s,"unit_type_code":"office"}'::jsonb)$q$, v_u_b)), 'IMMO_FORBIDDEN');
    PERFORM pg_temp.assert_eq('nur lesen vorschau', pg_temp.fail(format($q$SELECT immo_api_change_alloc_key('{"effective_date":"2025-01-01","building_id":%s,"cost_type_code":"property_tax","key_type_code":"equal","dry_run":true}'::jsonb)$q$, v_bb)), 'IMMO_FORBIDDEN');
    PERFORM pg_temp.assert_eq('nur lesen anlegen', pg_temp.fail(format($q$SELECT immo_api_setup_building(jsonb_build_object('owner_id', %s, 'tag', 'T289Y', 'building', jsonb_build_object('name', 'Haus')))$q$, v_ob)), 'IMMO_FORBIDDEN');
    -- ohne Zuordnung
    PERFORM set_config('oserp.employee_id', '1122', true);
    PERFORM pg_temp.assert_eq('ohne zuordnung', pg_temp.fail(format($q$SELECT immo_api_change_unit_use('{"effective_date":"2024-07-01","unit_id":%s,"unit_type_code":"office"}'::jsonb)$q$, v_u_b)), 'IMMO_FORBIDDEN');
    PERFORM pg_temp.assert_eq('ohne zuordnung anlegen', pg_temp.fail('SELECT immo_api_setup_building(''{"building":{"name":"X"}}''::jsonb)'), 'IMMO_FORBIDDEN');
    -- ohne angemeldeten Mitarbeiter
    PERFORM set_config('oserp.employee_id', '', true);
    PERFORM pg_temp.assert_eq('ohne anmeldung', pg_temp.fail('SELECT immo_api_setup_building(''{"building":{"name":"X"}}''::jsonb)') IN ('IMMO_UNAUTHORIZED', 'IMMO_FORBIDDEN', 'IMMO_AUTH', 'IMMO_NOT_LOGGED_IN'), true);
    -- nichts am fremden Haus verändert
    PERFORM pg_temp.assert_eq('b unverändert', (SELECT count(*) FROM structure_changes_immo WHERE building_id = v_bb)::integer, 0);
    RAISE NOTICE 'OK 289-aenderung-rechte-geltungsbereich';
END $$;
ROLLBACK;
