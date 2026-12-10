-- 289b-aenderung-weitere.sql: mietereigener Anschluss, Belegung, Wärmepumpe, Heizungswechsel, Nutzungsänderung, Einheit teilen und zusammenlegen, Abrechnungskreis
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
DECLARE
    v jsonb; v_bld integer; v_w1 integer; v_w2 integer; v_g integer; v_pt integer; v_grp2 integer; v_n integer; v_cfg integer; v_parts jsonb; v_new integer; v_owner integer;
BEGIN
    PERFORM set_config('oserp.employee_id', '1119', true);
    DELETE FROM user_scopes_immo;
    v := immo_setup_building($j${"tag":"T289B","effective_from":"2024-01-01",
 "owner":{"name":"Beispiel Hausverwaltung T289B GmbH","code":"T289B-OWN"},
 "plot":{"name":"Grundstück T289B","street":"Beispielweg 1","city":"Beispielstadt","parcels":[{"parcel_no":"T289B/1","area_m2":1200}]},
 "building":{"code":"T289B-H1","name":"Haus T289B","building_type_code":"apartment_building","street":"Beispielweg 1","city":"Beispielstadt","year_built":1985,
  "units":[
   {"ref":"W1","name":"Wohnung 1","unit_no":"1","unit_type_code":"apartment","living_area":60,"persons":2},
   {"ref":"W2","name":"Wohnung 2","unit_no":"2","unit_type_code":"apartment","living_area":50,"persons":1},
   {"ref":"G","name":"Gaststätte","unit_no":"3","unit_type_code":"restaurant","usable_area":150}
  ],
  "media":[{"medium":"electricity","main":{"key":"ELT-HAUPT","serial_no":"T289B-E-HAUPT","initial_reading":{"date":"2023-12-31","value":100000}},
            "unit_meters":[{"unit":"W1","key":"ELT-W1","serial_no":"T289B-E-W1","initial_reading":{"date":"2023-12-31","value":1000}},
                           {"unit":"W2","key":"ELT-W2","serial_no":"T289B-E-W2","initial_reading":{"date":"2023-12-31","value":2000}}],
            "rest_to":"G","warn_residual_pct":50}],
  "cost_types":["property_tax","lighting_common"]
 }}$j$::jsonb);
    v_bld := (v #>> '{ids,building_ids,0}')::integer;
    v_owner := (v #>> '{ids,owner_id}')::integer;
    v_w1 := (SELECT id FROM units_immo WHERE building_id = v_bld AND unit_no = '1');
    v_w2 := (SELECT id FROM units_immo WHERE building_id = v_bld AND unit_no = '2');
    v_g := (SELECT id FROM units_immo WHERE building_id = v_bld AND unit_no = '3');

    -- mietereigener Anschluss: Zähler W2 läuft ab 01.10. auf den Mieter
    v_pt := pg_temp.pid('ELT-W2');
    v := immo_change_tenant_connection(jsonb_build_object('effective_date', '2024-10-01', 'meter_point_id', v_pt, 'final_reading', jsonb_build_object('value', 2080)));
    PERFORM pg_temp.assert_eq('tc ok', v ->> 'ok', 'true');
    PERFORM pg_temp.assert_eq('tc supply_party', (SELECT supply_party_code FROM meter_points_immo WHERE id = v_pt), 'tenant');
    PERFORM pg_temp.assert_eq('tc zuordnung ausgeschlossen', (SELECT count(*) FROM meter_assignments_immo WHERE meter_point_id = v_pt AND target_code = 'excluded' AND valid_from = DATE '2024-10-01')::integer, 1);
    PERFORM pg_temp.assert_eq('tc alte zuordnung endet', (SELECT count(*) FROM meter_assignments_immo WHERE meter_point_id = v_pt AND target_code = 'unit' AND valid_to = DATE '2024-09-30')::integer, 1);
    PERFORM pg_temp.assert_eq('tc term endet', (SELECT count(*) FROM meter_terms_immo WHERE child_point_id = v_pt AND valid_to = DATE '2024-09-30')::integer, 1);
    PERFORM pg_temp.assert_eq('tc schlussablesung', (SELECT count(*) FROM meter_readings_immo WHERE meter_point_id = v_pt AND reading_kind_code = 'key_date' AND reading_date = DATE '2024-10-01' AND value = 2080)::integer, 1);
    PERFORM pg_temp.assert_eq('tc lieferantenwechsel', (SELECT count(*) FROM supplier_switches_immo WHERE meter_point_id = v_pt AND switch_date = DATE '2024-10-01')::integer, 1);
    PERFORM pg_temp.assert_eq('tc aufgabe vorauszahlung', (SELECT count(*) FROM jsonb_array_elements(v -> 'tasks') t WHERE t ->> 'type' = 'prepayment_remove')::integer, 1);
    v := immo_change_tenant_connection(jsonb_build_object('effective_date', '2024-10-01', 'meter_point_id', v_pt, 'final_reading', jsonb_build_object('value', 2080)));
    PERFORM pg_temp.assert_eq('tc wiederholung', (SELECT count(*) FROM supplier_switches_immo WHERE meter_point_id = v_pt)::integer, 1);

    -- Belegung: Auszug W1 zum 01.07., Zwischenablesung ist zwingend gefragt
    v := immo_change_occupancy(jsonb_build_object('effective_date', '2024-07-01', 'unit_id', v_w1, 'occupancy_status_code', 'vacant', 'persons', 0));
    PERFORM pg_temp.assert_eq('occ ok', v ->> 'ok', 'true');
    PERFORM pg_temp.assert_eq('occ neue belegung', (SELECT occupancy_status_code FROM occupancies_immo WHERE unit_id = v_w1 AND valid_to IS NULL), 'vacant');
    PERFORM pg_temp.assert_eq('occ personen', (SELECT value FROM unit_metrics_immo WHERE unit_id = v_w1 AND metric_type_code = 'persons' AND valid_to IS NULL), 0.0);
    PERFORM pg_temp.assert_eq('occ personen alt bleibt', (SELECT value FROM unit_metrics_immo WHERE unit_id = v_w1 AND metric_type_code = 'persons' AND valid_to = DATE '2024-06-30'), 2.0);
    PERFORM pg_temp.assert_eq('occ aufgabe zwischenablesung', (SELECT count(*) FROM jsonb_array_elements(v -> 'tasks') t WHERE t ->> 'type' = 'key_reading' AND t ->> 'reading_kind_code' = 'interim_tenant')::integer >= 1, true);
    PERFORM pg_temp.assert_eq('occ befund 9b', (SELECT count(*) FROM jsonb_array_elements(v -> 'findings') f WHERE f ->> 'code' = 'INTERIM-READING-MISSING')::integer, 1);
    -- mit Ablesung: gespeichert, kein Befund
    v := immo_change_occupancy(jsonb_build_object('effective_date', '2024-09-01', 'unit_id', v_w1, 'occupancy_status_code', 'let', 'persons', 1, 'readings', jsonb_build_array(jsonb_build_object('meter_point_id', pg_temp.pid('ELT-W1'), 'value', 1130))));
    PERFORM pg_temp.assert_eq('occ vorherige belegung endet', (SELECT count(*) FROM occupancies_immo WHERE unit_id = v_w1 AND valid_to = DATE '2024-08-31' AND occupancy_status_code = 'vacant')::integer, 1);
    PERFORM pg_temp.assert_eq('occ zwischenablesung gespeichert', (SELECT count(*) FROM meter_readings_immo WHERE meter_point_id = pg_temp.pid('ELT-W1') AND reading_kind_code = 'interim_tenant' AND value = 1130)::integer, 1);
    PERFORM pg_temp.assert_eq('occ kein befund', (SELECT count(*) FROM jsonb_array_elements(v -> 'findings') f WHERE f ->> 'code' = 'INTERIM-READING-MISSING')::integer, 0);

    -- Nutzungsänderung: Gaststätte wird Büro
    v := immo_change_unit_use(jsonb_build_object('effective_date', '2025-01-01', 'unit_id', v_g, 'unit_type_code', 'office'));
    PERFORM pg_temp.assert_eq('use ok', v ->> 'ok', 'true');
    PERFORM pg_temp.assert_eq('use neue nutzung', (SELECT unit_type_code FROM unit_usages_immo WHERE unit_id = v_g AND valid_to IS NULL), 'office');
    PERFORM pg_temp.assert_eq('use alte nutzung endet', (SELECT count(*) FROM unit_usages_immo WHERE unit_id = v_g AND valid_to = DATE '2024-12-31' AND unit_type_code = 'restaurant')::integer, 1);
    PERFORM pg_temp.expect_fail(format($q$SELECT immo_change_unit_use('{"effective_date":"2025-01-01","unit_id":%s,"unit_type_code":"gibt_es_nicht"}'::jsonb)$q$, v_g), 'IMMO_PARAM');

    -- Heizungswechsel auf Wärmepumpe
    v := immo_change_heat_pump(jsonb_build_object('effective_date', '2025-01-01', 'building_id', v_bld, 'is_monovalent_heat_pump', true, 'consumption_share_pct', 60,
            'power_meter', jsonb_build_object('key', 'HP-STROM', 'serial_no', 'T289B-HP-1', 'initial_reading', jsonb_build_object('date', '2024-12-31', 'value', 10))));
    PERFORM pg_temp.assert_eq('hp ok', v ->> 'ok', 'true');
    v_cfg := (v #>> '{result,heating_config_id}')::integer;
    PERFORM pg_temp.assert_eq('hp typ', (SELECT heating_type_code FROM heating_configs_immo WHERE id = v_cfg), 'heat_pump');
    PERFORM pg_temp.assert_eq('hp monovalent', (SELECT is_monovalent_heat_pump FROM heating_configs_immo WHERE id = v_cfg), true);
    PERFORM pg_temp.assert_eq('hp stromzähler', (SELECT count(*) FROM meter_points_immo WHERE code = 'HP-STROM' AND meter_class_code = 'heat_pump_power')::integer, 1);
    PERFORM pg_temp.assert_eq('hp aufgabe stichtagsablesung', (SELECT count(*) FROM jsonb_array_elements(v -> 'tasks') t WHERE t ->> 'type' = 'key_reading')::integer >= 1, true);
    v := immo_change_heating(jsonb_build_object('effective_date', '2026-01-01', 'building_id', v_bld, 'heating_type_code', 'gas_boiler', 'consumption_share_pct', 70));
    PERFORM pg_temp.assert_eq('heizung alt endet', (SELECT valid_to FROM heating_configs_immo WHERE id = v_cfg), DATE '2025-12-31');
    PERFORM pg_temp.assert_eq('heizung neu', (SELECT count(*) FROM heating_configs_immo WHERE building_id = v_bld AND heating_type_code = 'gas_boiler' AND valid_from = DATE '2026-01-01' AND valid_to IS NULL)::integer, 1);
    PERFORM pg_temp.expect_fail(format($q$SELECT immo_change_heating('{"effective_date":"2026-06-01","building_id":%s}'::jsonb)$q$, v_bld), 'IMMO_PARAM');
    -- Verbrauchsanteil außerhalb der Spanne: Befund
    v := immo_change_heating(jsonb_build_object('effective_date', '2027-01-01', 'building_id', v_bld, 'heating_type_code', 'gas_boiler', 'consumption_share_pct', 10, 'dry_run', true));
    PERFORM pg_temp.assert_eq('anteil befund', (SELECT count(*) FROM jsonb_array_elements(v -> 'findings') f WHERE f ->> 'code' = 'HEATING-SHARE-OUT-OF-RANGE')::integer, 1);

    -- Einheit teilen: Gaststätte in zwei Teile
    v := immo_change_unit_split(jsonb_build_object('effective_date', '2025-07-01', 'unit_id', v_g, 'parts', jsonb_build_array(
            jsonb_build_object('ref', 'G1', 'name', 'Teil 1', 'unit_no', '3a', 'unit_type_code', 'office', 'usable_area', 70),
            jsonb_build_object('ref', 'G2', 'name', 'Teil 2', 'unit_no', '3b', 'unit_type_code', 'office', 'usable_area', 80))));
    PERFORM pg_temp.assert_eq('split ok', v ->> 'ok', 'true');
    PERFORM pg_temp.assert_eq('split alte einheit endet', (SELECT valid_to FROM units_immo WHERE id = v_g), DATE '2025-06-30');
    PERFORM pg_temp.assert_eq('split neue einheiten', (SELECT count(*) FROM units_immo WHERE building_id = v_bld AND unit_no IN ('3a', '3b') AND valid_from = DATE '2025-07-01')::integer, 2);
    PERFORM pg_temp.assert_eq('split fläche', (SELECT count(*) FROM unit_metrics_immo WHERE unit_id IN (SELECT id FROM units_immo WHERE unit_no IN ('3a', '3b')) AND metric_type_code = 'usable_area')::integer, 2);
    PERFORM pg_temp.expect_fail(format($q$SELECT immo_change_unit_split('{"effective_date":"2025-07-01","unit_id":%s,"parts":[{"name":"nur einer"}]}'::jsonb)$q$, v_w2), 'IMMO_PARAM');
    -- Einheiten zusammenlegen
    v := immo_change_unit_merge(jsonb_build_object('effective_date', '2025-07-01', 'unit_ids', jsonb_build_array(v_w1, v_w2),
            'unit', jsonb_build_object('ref', 'WW', 'name', 'Große Wohnung', 'unit_no', '12', 'unit_type_code', 'apartment', 'living_area', 110)));
    PERFORM pg_temp.assert_eq('merge ok', v ->> 'ok', 'true');
    PERFORM pg_temp.assert_eq('merge alte enden', (SELECT count(*) FROM units_immo WHERE id IN (v_w1, v_w2) AND valid_to = DATE '2025-06-30')::integer, 2);
    PERFORM pg_temp.assert_eq('merge neue einheit', (SELECT count(*) FROM units_immo WHERE building_id = v_bld AND unit_no = '12' AND valid_from = DATE '2025-07-01')::integer, 1);
    PERFORM pg_temp.assert_eq('merge aufgabe zähler', (SELECT count(*) FROM jsonb_array_elements(v -> 'tasks') t WHERE t ->> 'type' = 'review_meters')::integer >= 1, true);

    -- anderer Abrechnungskreis
    INSERT INTO billing_groups_immo (code, name, valid_from) VALUES ('T289B-BG2', 'Zweiter Kreis', DATE '2000-01-01') RETURNING id INTO v_grp2;
    v := immo_change_group(jsonb_build_object('effective_date', '2026-01-01', 'building_id', v_bld, 'to_billing_group_id', v_grp2));
    PERFORM pg_temp.assert_eq('group ok', v ->> 'ok', 'true');
    PERFORM pg_temp.assert_eq('group neu', (SELECT count(*) FROM billing_group_members_immo WHERE building_id = v_bld AND billing_group_id = v_grp2 AND valid_from = DATE '2026-01-01' AND valid_to IS NULL)::integer, 1);
    PERFORM pg_temp.assert_eq('group alt endet', (SELECT count(*) FROM billing_group_members_immo WHERE building_id = v_bld AND billing_group_id <> v_grp2 AND valid_to = DATE '2025-12-31')::integer, 1);
    v := immo_change_group(jsonb_build_object('effective_date', '2026-01-01', 'building_id', v_bld, 'to_billing_group_id', v_grp2));
    PERFORM pg_temp.assert_eq('group wiederholung', (SELECT count(*) FROM billing_group_members_immo WHERE building_id = v_bld AND billing_group_id = v_grp2)::integer, 1);
    -- Eigentümerwechsel
    INSERT INTO parties_immo (party_type_code) VALUES ('company') RETURNING id INTO v_n;
    INSERT INTO party_names_immo (party_id, name, valid_from) VALUES (v_n, 'Beispiel Erwerber GmbH', DATE '2000-01-01');
    INSERT INTO owners_immo (party_id, short_name, valid_from) VALUES (v_n, 'Erwerber T289B', DATE '2000-01-01') RETURNING id INTO v_new;
    v := immo_change_owner(jsonb_build_object('effective_date', '2026-03-01', 'building_id', v_bld, 'new_owner_id', v_new));
    PERFORM pg_temp.assert_eq('owner ok', v ->> 'ok', 'true');
    PERFORM pg_temp.assert_eq('owner neu', (SELECT count(*) FROM ownerships_immo WHERE building_id = v_bld AND holder_owner_id = v_new AND valid_from = DATE '2026-03-01' AND valid_to IS NULL)::integer, 1);
    PERFORM pg_temp.assert_eq('owner alt endet', (SELECT count(*) FROM ownerships_immo WHERE building_id = v_bld AND holder_owner_id = v_owner AND valid_to = DATE '2026-02-28')::integer, 1);
    PERFORM pg_temp.assert_eq('owner befund', (SELECT count(*) FROM jsonb_array_elements(v -> 'findings') f WHERE f ->> 'code' = 'OWNER-CHANGED')::integer, 1);
    v := immo_change_owner(jsonb_build_object('effective_date', '2026-03-01', 'building_id', v_bld, 'new_owner_id', v_new));
    PERFORM pg_temp.assert_eq('owner wiederholung', (SELECT count(*) FROM ownerships_immo WHERE building_id = v_bld AND holder_owner_id = v_new)::integer, 1);
    PERFORM pg_temp.expect_fail(format($q$SELECT immo_change_owner('{"effective_date":"2026-03-01","building_id":%s,"new_owner_id":99999999}'::jsonb)$q$, v_bld), 'IMMO_NOT_FOUND');
    -- Protokoll: jede angewendete Änderung hat einen Vorgang
    PERFORM pg_temp.assert_eq('protokoll', (SELECT count(*) FROM structure_changes_immo WHERE building_id = v_bld AND is_applied)::integer >= 10, true);
    RAISE NOTICE 'OK 289b-aenderung-weitere';
END $$;
ROLLBACK;
