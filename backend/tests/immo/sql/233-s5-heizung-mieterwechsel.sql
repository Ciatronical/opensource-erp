\set VERBOSITY terse
BEGIN;
CREATE FUNCTION pg_temp.eq(p_name text, p_is numeric, p_should numeric, p_tol numeric DEFAULT 0.005) RETURNS void LANGUAGE plpgsql AS $f$
BEGIN
    IF p_is IS NULL OR abs(p_is - p_should) > p_tol THEN RAISE EXCEPTION '% : ist % soll %', p_name, p_is, p_should; END IF;
END
$f$;
CREATE FUNCTION pg_temp.expect_fail(p_sql text, p_fragment text) RETURNS void LANGUAGE plpgsql AS $f$
BEGIN
    BEGIN
        EXECUTE p_sql;
    EXCEPTION WHEN OTHERS THEN
        IF position(p_fragment IN SQLERRM) = 0 THEN RAISE EXCEPTION 'Falsche Ablehnung: % (erwartet: %)', SQLERRM, p_fragment; END IF;
        RETURN;
    END;
    RAISE EXCEPTION 'Erwartete Ablehnung blieb aus: %', left(p_sql, 150);
END
$f$;
-- Summe der Zeilen eines Mieters (Vertrag) in einer Kostenart und einem Teil
CREATE FUNCTION pg_temp.ln(p_sid integer, p_contract integer, p_ct text, p_part text DEFAULT NULL) RETURNS numeric LANGUAGE sql AS $f$
    SELECT COALESCE(sum(l.amount), 0) FROM settlement_lines_immo l
     WHERE l.settlement_id = p_sid AND l.contract_id = p_contract AND l.cost_type_code = p_ct AND (p_part IS NULL OR l.part_role_code = p_part)
$f$;
-- Haus mit Wohnungen (Flächen), Verträgen (p_let) und Abrechnungskreis; Kennungen ab p_base
CREATE FUNCTION pg_temp.mk_house(p_base integer, p_areas numeric[], p_let boolean[]) RETURNS integer LANGUAGE plpgsql AS $f$
DECLARE i integer;
BEGIN
    INSERT INTO parties_immo (id, party_type_code) VALUES (p_base + 1, 'company');
    INSERT INTO party_names_immo (party_id, name_kind_code, name, valid_from) VALUES (p_base + 1, 'legal', 'Muster Verwaltung ' || p_base, '2000-01-01');
    INSERT INTO owners_immo (id, party_id, short_name, valid_from) VALUES (p_base + 1, p_base + 1, 'Muster ' || p_base, '2000-01-01');
    INSERT INTO buildings_immo (id, name, building_type_code, valid_from) VALUES (p_base + 10, 'Haus ' || p_base, 'apartment_building', '2000-01-01');
    INSERT INTO billing_groups_immo (id, code, name, billing_group_type_code, owner_id, valid_from) VALUES (p_base + 30, 'H-' || p_base, 'Kreis ' || p_base, 'building', p_base + 1, '2000-01-01');
    INSERT INTO billing_group_members_immo (billing_group_id, building_id, valid_from) VALUES (p_base + 30, p_base + 10, '2000-01-01');
    FOR i IN 1..array_length(p_areas, 1) LOOP
        INSERT INTO units_immo (id, building_id, name, unit_type_code, valid_from) VALUES (p_base + 20 + i, p_base + 10, 'Wohnung ' || i, 'apartment', '2000-01-01');
        INSERT INTO unit_metrics_immo (unit_id, metric_type_code, value, valid_from) VALUES (p_base + 20 + i, 'living_area', p_areas[i], '2000-01-01'), (p_base + 20 + i, 'heated_area', p_areas[i], '2000-01-01');
        IF p_let[i] THEN
            INSERT INTO parties_immo (id, party_type_code) VALUES (p_base + 200 + i, 'natural_person');
            INSERT INTO party_names_immo (party_id, name_kind_code, name, valid_from) VALUES (p_base + 200 + i, 'legal', 'Mieter ' || chr(64 + i), '2000-01-01');
            INSERT INTO contracts_immo (id, contract_type_code, owner_id, status_code, valid_from, contract_no, due_rule_code, due_day)
            VALUES (p_base + 100 + i, 'lease_residential', p_base + 1, 'active', '2020-01-01', 'H' || p_base || '-' || i, 'in_advance_first', 1);
            INSERT INTO leases_immo (contract_id, usage_class_code) VALUES (p_base + 100 + i, 'residential');
            INSERT INTO contract_objects_immo (contract_id, unit_id, object_role_code, valid_from) VALUES (p_base + 100 + i, p_base + 20 + i, 'main', '2020-01-01');
            INSERT INTO contract_parties_immo (contract_id, party_id, role_type_code, is_primary, valid_from) VALUES (p_base + 100 + i, p_base + 200 + i, 'tenant', true, '2020-01-01');
        END IF;
    END LOOP;
    RETURN p_base + 30;
END
$f$;
-- Messstelle mit Gerät, Ständen [[Datum, Wert, Art], ...] und Zuordnung (p_target unit, building oder NULL = keine Zuordnung)
CREATE FUNCTION pg_temp.mk_meter(p_name text, p_class text, p_medium text, p_unit text, p_scope_unit integer, p_scope_building integer, p_readings jsonb,
        p_target text, p_assign_unit integer, p_cost_type text DEFAULT NULL, p_factor numeric DEFAULT 1, p_est text DEFAULT NULL, p_est_params jsonb DEFAULT NULL) RETURNS integer LANGUAGE plpgsql AS $f$
DECLARE v_pt integer; v_dev integer; e jsonb;
BEGIN
    INSERT INTO meter_points_immo (name, medium_code, unit_code, unit_id, building_id, meter_class_code, valid_from, estimate_method_code, estimate_params)
    VALUES (p_name, p_medium, p_unit, p_scope_unit, p_scope_building, p_class, '2000-01-01', COALESCE(p_est, 'linear'), p_est_params) RETURNING id INTO v_pt;
    INSERT INTO meter_devices_immo (meter_point_id, serial_no, factor, valid_from) VALUES (v_pt, 'S5-' || v_pt, p_factor, '2000-01-01') RETURNING id INTO v_dev;
    FOR e IN SELECT value FROM jsonb_array_elements(p_readings) LOOP
        INSERT INTO meter_readings_immo (meter_point_id, device_id, reading_date, value, reading_kind_code) VALUES (v_pt, v_dev, (e ->> 0)::date, (e ->> 1)::numeric, e ->> 2);
    END LOOP;
    IF p_target IS NOT NULL THEN
        INSERT INTO meter_assignments_immo (meter_point_id, target_code, unit_id, building_id, cost_type_code, valid_from)
        VALUES (v_pt, p_target, CASE WHEN p_target IN ('unit', 'spread') THEN p_assign_unit END, CASE WHEN p_target = 'building' THEN p_scope_building END, p_cost_type, '2000-01-01');
    END IF;
    RETURN v_pt;
END
$f$;

-- Standardfall: 4 Wohnungen 50/60/70/80 m2, Gas 6000 EUR (60000 kWh), Strom 100, Messdienst 300, Wärme- und Warmwasserzähler je Wohnung
-- Rückgabe: Abrechnungs-Kennung; p_ww_heat = Wärmemenge Warmwasser (NULL = kein Wärmezähler), p_vol = Volumen am Hauptzähler (NULL = keiner)
CREATE FUNCTION pg_temp.std_case(p_b integer, p_ww_heat numeric, p_vol numeric, p_cfg_set text DEFAULT '', p_dev boolean DEFAULT true) RETURNS integer LANGUAGE plpgsql AS $f$
DECLARE v_g integer; v_s integer; i integer; v_pt integer;
    v_ws numeric[] := ARRAY[2000, 3000, 4000, 1000]; v_wm numeric[] := ARRAY[20, 30, 40, 10];
BEGIN
    v_g := pg_temp.mk_house(p_b, ARRAY[50, 60, 70, 80], ARRAY[true, true, true, true]);
    INSERT INTO heating_configs_immo (billing_group_id, heating_type_code, fuel_medium_code, is_central, heizkostenv_applies, consumption_share_pct, hw_connected, hw_consumption_share_pct, valid_from)
    VALUES (v_g, 'gas_boiler', 'gas', true, true, 70, true, 70, '2020-01-01');
    -- CO2-Aufteilung (Schritt 6) ist nicht Gegenstand dieser Tests: Wärme vom Mieter selbst beschafft (kein Eingriff in die Zeilen, kein Kürzungsrecht), wenn die Spalte vorhanden ist
    IF EXISTS (SELECT 1 FROM information_schema.columns WHERE table_schema = current_schema() AND table_name = 'heating_configs_immo' AND column_name = 'co2_tenant_self_supplied') THEN
        EXECUTE 'UPDATE heating_configs_immo SET co2_tenant_self_supplied = true WHERE billing_group_id = ' || v_g;
    END IF;
    INSERT INTO cost_items_immo (cost_type_code, billing_group_id, title, period_from, period_to, amount_gross, fuel_kwh, quantity, quantity_unit_code, status_code) VALUES
        ('heating_fuel', v_g, 'Gas 2024', '2024-01-01', '2024-12-31', 6000.00, 60000, 6000, 'm3', 'confirmed');
    INSERT INTO cost_items_immo (cost_type_code, billing_group_id, title, period_from, period_to, amount_gross, status_code) VALUES
        ('heating_power', v_g, 'Betriebsstrom 2024', '2024-01-01', '2024-12-31', 100.00, 'confirmed'),
        ('heating_metering', v_g, 'Messdienst 2024', '2024-01-01', '2024-12-31', 300.00, 'confirmed');
    IF p_dev THEN
    FOR i IN 1..4 LOOP
        PERFORM pg_temp.mk_meter('Wärme ' || i, 'heat_energy', 'heat', 'kwh', p_b + 20 + i, NULL, jsonb_build_array(jsonb_build_array('2023-12-31', 100, 'install_start'), jsonb_build_array('2024-12-31', 100 + v_ws[i], 'read')), 'unit', p_b + 20 + i);
        PERFORM pg_temp.mk_meter('Warmwasser ' || i, 'water_hot', 'water_hot', 'm3', p_b + 20 + i, NULL, jsonb_build_array(jsonb_build_array('2023-12-31', 5, 'install_start'), jsonb_build_array('2024-12-31', 5 + v_wm[i], 'read')), 'unit', p_b + 20 + i);
    END LOOP;
    END IF;
    IF p_ww_heat IS NOT NULL THEN
        v_pt := pg_temp.mk_meter('Wärmemenge Warmwasser', 'heat_energy', 'heat', 'kwh', NULL, p_b + 10, jsonb_build_array(jsonb_build_array('2023-12-31', 0, 'install_start'), jsonb_build_array('2024-12-31', p_ww_heat, 'read')), NULL, NULL);
        UPDATE heating_configs_immo SET hw_heat_point_id = v_pt WHERE billing_group_id = v_g;
    END IF;
    IF p_vol IS NOT NULL THEN
        v_pt := pg_temp.mk_meter('Warmwasser Haupt', 'water_hot', 'water_hot', 'm3', NULL, p_b + 10, jsonb_build_array(jsonb_build_array('2023-12-31', 0, 'install_start'), jsonb_build_array('2024-12-31', p_vol, 'read')), NULL, NULL);
        UPDATE heating_configs_immo SET hw_volume_point_id = v_pt WHERE billing_group_id = v_g;
    END IF;
    IF p_cfg_set <> '' THEN EXECUTE 'UPDATE heating_configs_immo SET ' || p_cfg_set || ' WHERE billing_group_id = ' || v_g; END IF;
    INSERT INTO settlements_immo (billing_group_id, settlement_kind_code, owner_id, period_from, period_to) VALUES (v_g, 'heating', p_b + 1, '2024-01-01', '2024-12-31') RETURNING id INTO v_s;
    RETURN v_s;
END
$f$;
-- Mieterwechsel in Wohnung 1 zum 01.07.2024 (neuer Vertrag), optional mit Zwischenablesung am 30.06.2024
CREATE FUNCTION pg_temp.switch_unit1(p_b integer, p_interim boolean) RETURNS void LANGUAGE plpgsql AS $f$
DECLARE r record;
BEGIN
    UPDATE contracts_immo SET valid_to = '2024-06-30' WHERE id = p_b + 101;
    UPDATE contract_objects_immo SET valid_to = '2024-06-30' WHERE contract_id = p_b + 101;
    UPDATE contract_parties_immo SET valid_to = '2024-06-30' WHERE contract_id = p_b + 101;
    INSERT INTO parties_immo (id, party_type_code) VALUES (p_b + 205, 'natural_person');
    INSERT INTO party_names_immo (party_id, name_kind_code, name, valid_from) VALUES (p_b + 205, 'legal', 'Mieter E', '2000-01-01');
    INSERT INTO contracts_immo (id, contract_type_code, owner_id, status_code, valid_from, contract_no, due_rule_code, due_day)
    VALUES (p_b + 105, 'lease_residential', p_b + 1, 'active', '2024-07-01', 'H' || p_b || '-5', 'in_advance_first', 1);
    INSERT INTO leases_immo (contract_id, usage_class_code) VALUES (p_b + 105, 'residential');
    INSERT INTO contract_objects_immo (contract_id, unit_id, object_role_code, valid_from) VALUES (p_b + 105, p_b + 21, 'main', '2024-07-01');
    INSERT INTO contract_parties_immo (contract_id, party_id, role_type_code, is_primary, valid_from) VALUES (p_b + 105, p_b + 205, 'tenant', true, '2024-07-01');
    IF p_interim THEN
        FOR r IN SELECT mp.id, mp.name, (SELECT id FROM meter_devices_immo d WHERE d.meter_point_id = mp.id) dev FROM meter_points_immo mp WHERE mp.unit_id = p_b + 21 LOOP
            -- Wärme: 1.200 von 2.000 kWh bis zum 30.06.; Warmwasser: 12 von 20 m3
            INSERT INTO meter_readings_immo (meter_point_id, device_id, reading_date, value, reading_kind_code)
            VALUES (r.id, r.dev, '2024-06-30', CASE WHEN r.name LIKE 'Wärme%' THEN 1300 ELSE 17 END, 'interim_tenant');
        END LOOP;
    END IF;
END
$f$;
DO $$
DECLARE v_s integer; v_r jsonb; v_b integer := 98000; i integer;
    v_a numeric[] := ARRAY[721.21, 1787.08, 2308.92, 1038.77, 544.02]; v_g numeric[] := ARRAY[694.71, 1787.08, 2308.92, 1038.77, 570.52];
BEGIN
    -- A: mit Zwischenablesung am 30.06.: Wohnung 1 hat 1.200 kWh und 12 m3 beim alten, 800 kWh und 8 m3 beim neuen Mieter; Grundkosten nach Fläche mal Tage
    v_s := pg_temp.std_case(v_b, 9000, NULL);
    PERFORM pg_temp.switch_unit1(v_b, true);
    v_r := immo_settlement_calculate(v_s, '{"as_of":"2025-03-01"}');
    FOR i IN 1..5 LOOP
        PERFORM pg_temp.eq('Gesamt A' || i, (SELECT total_costs FROM settlement_tenants_immo WHERE settlement_id = v_s AND contract_id = v_b + 100 + i), v_a[i]);
    END LOOP;
    PERFORM pg_temp.eq('Verbrauch alter Mieter', (SELECT key_value FROM settlement_lines_immo WHERE settlement_id = v_s AND contract_id = v_b + 101 AND part_role_code = 'heating_consumption'), 1200, 0.001);
    PERFORM pg_temp.eq('Verbrauch neuer Mieter', (SELECT key_value FROM settlement_lines_immo WHERE settlement_id = v_s AND contract_id = v_b + 105 AND part_role_code = 'heating_consumption'), 800, 0.001);
    PERFORM pg_temp.eq('Summe A', (SELECT sum(amount) FROM settlement_lines_immo WHERE settlement_id = v_s), 6400.00);
    IF EXISTS (SELECT 1 FROM settlement_calc_findings_immo WHERE settlement_id = v_s AND rule_code = 'HEATING-NO-INTERIM-READING') THEN RAISE EXCEPTION 'Befund trotz Zwischenablesung'; END IF;

    -- B: ohne Zwischenablesung: Heizung nach Gradtagsanteilen (Januar bis Juni 583,3 von 1000 Promille), Warmwasser nach Tagen (182 von 366)
    v_s := pg_temp.std_case(v_b + 1000, 9000, NULL);
    PERFORM pg_temp.switch_unit1(v_b + 1000, false);
    v_r := immo_settlement_calculate(v_s, '{"as_of":"2025-03-01"}');
    FOR i IN 1..5 LOOP
        PERFORM pg_temp.eq('Gesamt B' || i, (SELECT total_costs FROM settlement_tenants_immo WHERE settlement_id = v_s AND contract_id = v_b + 1100 + i), v_g[i]);
    END LOOP;
    PERFORM pg_temp.eq('Verbrauch alter Mieter B', (SELECT key_value FROM settlement_lines_immo WHERE settlement_id = v_s AND contract_id = v_b + 1101 AND part_role_code = 'heating_consumption'), 2000 * 0.583333333, 0.001);
    PERFORM pg_temp.eq('Summe B', (SELECT sum(amount) FROM settlement_lines_immo WHERE settlement_id = v_s), 6400.00);
    IF NOT EXISTS (SELECT 1 FROM settlement_calc_findings_immo WHERE settlement_id = v_s AND rule_code = 'HEATING-NO-INTERIM-READING') THEN RAISE EXCEPTION 'Befund Zwischenablesung fehlt'; END IF;
    RAISE NOTICE 'OK 233-s5-heizung-mieterwechsel';
END
$$;
ROLLBACK;
