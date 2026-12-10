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
DO $$
DECLARE v_s integer; v_r jsonb; v_b integer := 96000;
BEGIN
    -- kein Wärmezähler, Hauptzähler Warmwasser 100 m3, Solltemperatur 60 Grad: Q = 2,5 mal 100 mal (60 minus 10) = 12.500 kWh, bei Gasbezug nach Brennwert mal 1,11 = 13.875 kWh von 60.000 kWh
    v_s := pg_temp.std_case(v_b, NULL, 100, 'hw_temp_c = 60');
    v_r := immo_settlement_calculate(v_s, '{"as_of":"2025-03-01"}');
    IF (v_r -> 'steps' -> 'heating' -> 'hot_water_split' ->> 'method') <> 'formula_volume' THEN RAISE EXCEPTION 'Verfahren: %', v_r -> 'steps' -> 'heating'; END IF;
    PERFORM pg_temp.eq('Anteil', (v_r -> 'steps' -> 'heating' -> 'hot_water_split' ->> 'share')::numeric, 13875.0 / 60000, 0.000001);
    PERFORM pg_temp.eq('Kosten Warmwasser', (SELECT allocable_total FROM settlement_cost_totals_immo WHERE settlement_id = v_s AND cost_type_code = 'hot_water'), 1480.00);
    PERFORM pg_temp.eq('Kosten Heizung', (SELECT allocable_total FROM settlement_cost_totals_immo WHERE settlement_id = v_s AND cost_type_code = 'heating'), 4920.00);
    PERFORM pg_temp.eq('Summe', (SELECT sum(amount) FROM settlement_lines_immo WHERE settlement_id = v_s), 6400.00);
    -- Befund: Wärmezähler fehlt (Frist 31.12.2013 abgelaufen)
    IF NOT EXISTS (SELECT 1 FROM settlement_calc_findings_immo WHERE settlement_id = v_s AND rule_code = 'HOTWATER-HEAT-METER-MISSING') THEN RAISE EXCEPTION 'Befund Wärmezähler fehlt'; END IF;
    IF EXISTS (SELECT 1 FROM settlement_calc_findings_immo WHERE settlement_id = v_s AND rule_code = 'HOTWATER-FORMULA-AREA') THEN RAISE EXCEPTION 'Flächenbefund ohne Anlass'; END IF;
    -- Rechenweg mit Zahlen im Text
    IF NOT EXISTS (SELECT 1 FROM settlement_cost_totals_immo c, jsonb_array_elements(c.source_items) e WHERE c.settlement_id = v_s AND c.cost_type_code = 'heating'
                    AND e ->> 'item_type' = 'heating_calc' AND (e -> 'split' -> 'details' ->> 'text') LIKE '%13%875%') THEN RAISE EXCEPTION 'Rechenweg: %', (SELECT source_items FROM settlement_cost_totals_immo WHERE settlement_id = v_s AND cost_type_code = 'heating'); END IF;

    -- Gemessene Wärmemenge geht im gesetzlichen Profil der Formel vor (§ 9 Abs. 2 Nr. 1)
    v_s := pg_temp.std_case(v_b + 1000, 9000, 100, 'hw_method_code = ''formula_volume'', hw_temp_c = 60');
    v_r := immo_settlement_calculate(v_s, '{"as_of":"2025-03-01"}');
    IF (v_r -> 'steps' -> 'heating' -> 'hot_water_split' ->> 'method') <> 'meter_ratio' THEN RAISE EXCEPTION 'Vorrang Messung: %', v_r -> 'steps' -> 'heating'; END IF;
    PERFORM pg_temp.eq('Kosten Warmwasser gemessen', (SELECT allocable_total FROM settlement_cost_totals_immo WHERE settlement_id = v_s AND cost_type_code = 'hot_water'), 960.00);

    -- Korrekturfaktor der Konfiguration: Q = 12.500 mal 0,9 = 11.250 kWh
    v_s := pg_temp.std_case(v_b + 2000, NULL, 100, 'hw_temp_c = 60, hw_correction_factor = 0.9');
    v_r := immo_settlement_calculate(v_s, '{"as_of":"2025-03-01"}');
    PERFORM pg_temp.eq('Anteil mit Faktor', (v_r -> 'steps' -> 'heating' -> 'hot_water_split' ->> 'share')::numeric, 11250.0 / 60000, 0.000001);
    PERFORM pg_temp.eq('Summe Faktor', (SELECT sum(amount) FROM settlement_lines_immo WHERE settlement_id = v_s), 6400.00);
    RAISE NOTICE 'OK 231-s5-warmwasser-formel-volumen';
END
$$;
ROLLBACK;
