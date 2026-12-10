-- 230-s5-heizung-standard-70-30.sql: Heiz- und Warmwasserkosten nach HeizkostenV (Kürzel s5), Standardfall
-- Vier Wohnungen, Wärmezähler und Warmwasserzähler je Wohnung, Verbrauchsanteil 70 Prozent, Warmwasser über gemessene Wärmemenge (§ 9 Abs. 2 Nr. 1).
-- Sollzahlen mit unabhängigem Rechenskript (Rundung wie im Gerüst: je Zeile gerundet, Rest an die größte Zeile). Frei erfundene Daten.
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
DO $$
DECLARE
    v_g integer; v_s integer; v_r jsonb; v_b integer := 95000; i integer; v_pt integer; v_lines1 integer; v_sum1 numeric;
    v_ws numeric[] := ARRAY[2000, 3000, 4000, 1000]; v_wm numeric[] := ARRAY[20, 30, 40, 10];
BEGIN
    v_g := pg_temp.mk_house(v_b, ARRAY[50, 60, 70, 80], ARRAY[true, true, true, true]);
    INSERT INTO heating_configs_immo (billing_group_id, heating_type_code, fuel_medium_code, is_central, heizkostenv_applies, consumption_share_pct, hw_connected, hw_consumption_share_pct, valid_from)
    VALUES (v_g, 'gas_boiler', 'gas', true, true, 70, true, 70, '2020-01-01');
    -- CO2-Aufteilung (Schritt 6) ist nicht Gegenstand dieser Tests: Wärme vom Mieter selbst beschafft (kein Eingriff in die Zeilen, kein Kürzungsrecht), wenn die Spalte vorhanden ist
    IF EXISTS (SELECT 1 FROM information_schema.columns WHERE table_schema = current_schema() AND table_name = 'heating_configs_immo' AND column_name = 'co2_tenant_self_supplied') THEN
        EXECUTE 'UPDATE heating_configs_immo SET co2_tenant_self_supplied = true WHERE billing_group_id = ' || v_g;
    END IF;
    -- Kosten: Gas mit Energieangabe laut Rechnung, Betriebsstrom, Messdienst
    INSERT INTO cost_items_immo (cost_type_code, billing_group_id, title, period_from, period_to, amount_gross, fuel_kwh, quantity, quantity_unit_code, status_code) VALUES
        ('heating_fuel', v_g, 'Gas 2024', '2024-01-01', '2024-12-31', 6000.00, 60000, 6000, 'm3', 'confirmed');
    INSERT INTO cost_items_immo (cost_type_code, billing_group_id, title, period_from, period_to, amount_gross, status_code) VALUES
        ('heating_power', v_g, 'Betriebsstrom 2024', '2024-01-01', '2024-12-31', 100.00, 'confirmed'),
        ('heating_metering', v_g, 'Messdienst 2024', '2024-01-01', '2024-12-31', 300.00, 'confirmed');
    -- Zähler je Wohnung: Wärme (kWh) und Warmwasser (m3); Wärmezähler des Warmwassers ohne Zuordnung (Verbrauch 9000 kWh)
    FOR i IN 1..4 LOOP
        PERFORM pg_temp.mk_meter('Wärme ' || i, 'heat_energy', 'heat', 'kwh', v_b + 20 + i, NULL, jsonb_build_array(jsonb_build_array('2023-12-31', 100, 'install_start'), jsonb_build_array('2024-12-31', 100 + v_ws[i], 'read')), 'unit', v_b + 20 + i);
        PERFORM pg_temp.mk_meter('Warmwasser ' || i, 'water_hot', 'water_hot', 'm3', v_b + 20 + i, NULL, jsonb_build_array(jsonb_build_array('2023-12-31', 5, 'install_start'), jsonb_build_array('2024-12-31', 5 + v_wm[i], 'read')), 'unit', v_b + 20 + i);
    END LOOP;
    v_pt := pg_temp.mk_meter('Wärmemenge Warmwasser', 'heat_energy', 'heat', 'kwh', NULL, v_b + 10, jsonb_build_array(jsonb_build_array('2023-12-31', 0, 'install_start'), jsonb_build_array('2024-12-31', 9000, 'read')), NULL, NULL);
    UPDATE heating_configs_immo SET hw_heat_point_id = v_pt WHERE billing_group_id = v_g;
    INSERT INTO settlements_immo (billing_group_id, settlement_kind_code, owner_id, period_from, period_to) VALUES (v_g, 'heating', v_b + 1, '2024-01-01', '2024-12-31') RETURNING id INTO v_s;

    v_r := immo_settlement_calculate(v_s, '{"as_of":"2025-03-01"}');
    IF NOT (v_r ->> 'ok')::boolean THEN RAISE EXCEPTION 'Ergebnis: %', v_r; END IF;
    IF (v_r -> 'steps' -> 'heating' ->> 'implemented') <> 'true' THEN RAISE EXCEPTION 'Schritt 5 nicht umgesetzt: %', v_r -> 'steps' -> 'heating'; END IF;
    -- Trennung: Warmwasser 9000 von 60000 kWh = 15 Prozent von 6400 EUR
    IF (v_r -> 'steps' -> 'heating' -> 'hot_water_split' ->> 'method') <> 'meter_ratio' THEN RAISE EXCEPTION 'Verfahren: %', v_r -> 'steps' -> 'heating' -> 'hot_water_split'; END IF;
    PERFORM pg_temp.eq('Warmwasser-Anteil', (v_r -> 'steps' -> 'heating' -> 'hot_water_split' ->> 'share')::numeric, 0.15, 0.000001);
    PERFORM pg_temp.eq('Kosten Warmwasser', (SELECT allocable_total FROM settlement_cost_totals_immo WHERE settlement_id = v_s AND cost_type_code = 'hot_water'), 960.00);
    PERFORM pg_temp.eq('Kosten Heizung', (SELECT allocable_total FROM settlement_cost_totals_immo WHERE settlement_id = v_s AND cost_type_code = 'heating'), 5440.00);
    -- Heizung: 30 Prozent Grundkosten nach Fläche (1.632,00), 70 Prozent nach Wärmemenge (3.808,00 bei 10.000 kWh)
    PERFORM pg_temp.eq('Heizung Grund A', pg_temp.ln(v_s, v_b + 101, 'heating', 'heating_base'), 313.85);
    PERFORM pg_temp.eq('Heizung Grund B', pg_temp.ln(v_s, v_b + 102, 'heating', 'heating_base'), 376.62);
    PERFORM pg_temp.eq('Heizung Grund C', pg_temp.ln(v_s, v_b + 103, 'heating', 'heating_base'), 439.38);
    PERFORM pg_temp.eq('Heizung Grund D', pg_temp.ln(v_s, v_b + 104, 'heating', 'heating_base'), 502.15);
    PERFORM pg_temp.eq('Heizung Verbrauch A', pg_temp.ln(v_s, v_b + 101, 'heating', 'heating_consumption'), 761.60);
    PERFORM pg_temp.eq('Heizung Verbrauch B', pg_temp.ln(v_s, v_b + 102, 'heating', 'heating_consumption'), 1142.40);
    PERFORM pg_temp.eq('Heizung Verbrauch C', pg_temp.ln(v_s, v_b + 103, 'heating', 'heating_consumption'), 1523.20);
    PERFORM pg_temp.eq('Heizung Verbrauch D', pg_temp.ln(v_s, v_b + 104, 'heating', 'heating_consumption'), 380.80);
    -- Warmwasser: 288,00 nach Fläche, 672,00 nach m3 (100 m3, 6,72 EUR je m3)
    PERFORM pg_temp.eq('Warmwasser Grund A', pg_temp.ln(v_s, v_b + 101, 'hot_water', 'hot_water_base'), 55.38);
    PERFORM pg_temp.eq('Warmwasser Grund D', pg_temp.ln(v_s, v_b + 104, 'hot_water', 'hot_water_base'), 88.62);
    PERFORM pg_temp.eq('Warmwasser Verbrauch A', pg_temp.ln(v_s, v_b + 101, 'hot_water', 'hot_water_consumption'), 134.40);
    PERFORM pg_temp.eq('Warmwasser Verbrauch B', pg_temp.ln(v_s, v_b + 102, 'hot_water', 'hot_water_consumption'), 201.60);
    PERFORM pg_temp.eq('Warmwasser Verbrauch C', pg_temp.ln(v_s, v_b + 103, 'hot_water', 'hot_water_consumption'), 268.80);
    PERFORM pg_temp.eq('Warmwasser Verbrauch D', pg_temp.ln(v_s, v_b + 104, 'hot_water', 'hot_water_consumption'), 67.20);
    -- Summen je Mieter und im Kopf; Summe der Zeilen gleich Kosten
    PERFORM pg_temp.eq('Gesamt A', (SELECT total_costs FROM settlement_tenants_immo WHERE settlement_id = v_s AND contract_id = v_b + 101), 1265.23);
    PERFORM pg_temp.eq('Gesamt B', (SELECT total_costs FROM settlement_tenants_immo WHERE settlement_id = v_s AND contract_id = v_b + 102), 1787.08);
    PERFORM pg_temp.eq('Gesamt C', (SELECT total_costs FROM settlement_tenants_immo WHERE settlement_id = v_s AND contract_id = v_b + 103), 2308.92);
    PERFORM pg_temp.eq('Gesamt D', (SELECT total_costs FROM settlement_tenants_immo WHERE settlement_id = v_s AND contract_id = v_b + 104), 1038.77);
    PERFORM pg_temp.eq('Summe Zeilen', (SELECT sum(amount) FROM settlement_lines_immo WHERE settlement_id = v_s), 6400.00);
    PERFORM pg_temp.eq('Mieteranteil Heizung', (SELECT tenant_total FROM settlement_cost_totals_immo WHERE settlement_id = v_s AND cost_type_code = 'heating'), 5440.00);
    PERFORM pg_temp.eq('Vermieteranteil Heizung', (SELECT landlord_total FROM settlement_cost_totals_immo WHERE settlement_id = v_s AND cost_type_code = 'heating'), 0.00);
    PERFORM pg_temp.eq('Quellkostenart übertragen', (SELECT tenant_total FROM settlement_cost_totals_immo WHERE settlement_id = v_s AND cost_type_code = 'heating_fuel'), 0.00);
    PERFORM pg_temp.eq('Kopf Kosten', (SELECT total_costs FROM settlements_immo WHERE id = v_s), 6400.00);
    PERFORM pg_temp.eq('Kopf Mieteranteil', (SELECT total_tenant_share FROM settlements_immo WHERE id = v_s), 6400.00);
    -- keine sperrenden Befunde, kein Kürzungsrecht, Platzhalterbefund entfällt
    IF EXISTS (SELECT 1 FROM settlement_calc_findings_immo WHERE settlement_id = v_s AND severity_code = 'blocking') THEN
        RAISE EXCEPTION 'sperrender Befund: %', (SELECT jsonb_agg(rule_code || ': ' || message) FROM settlement_calc_findings_immo WHERE settlement_id = v_s AND severity_code = 'blocking');
    END IF;
    IF EXISTS (SELECT 1 FROM settlement_calc_findings_immo WHERE settlement_id = v_s AND rule_code = 'HEATING-NOT-DISTRIBUTED') THEN RAISE EXCEPTION 'Platzhalterbefund steht noch'; END IF;
    IF EXISTS (SELECT 1 FROM settlement_tenants_immo WHERE settlement_id = v_s AND cut_pct IS NOT NULL) THEN RAISE EXCEPTION 'Kürzung ohne Anlass'; END IF;
    -- Rechenweg als Daten: Erläuterung, Schlüsselwert, Gesamtschlüssel, Zeitanteil; Trennung und Einheitenpreis an der Ergebniskostenart
    IF EXISTS (SELECT 1 FROM settlement_lines_immo WHERE settlement_id = v_s AND cost_type_code IN ('heating', 'hot_water') AND (explanation IS NULL OR key_total IS NULL OR key_value IS NULL OR time_denominator IS NULL)) THEN
        RAISE EXCEPTION 'Zeile ohne Rechenweg: %', (SELECT jsonb_agg(to_jsonb(l)) FROM settlement_lines_immo l WHERE settlement_id = v_s AND cost_type_code = 'heating' LIMIT 3);
    END IF;
    PERFORM pg_temp.eq('Gesamtschlüssel Verbrauch', (SELECT key_total FROM settlement_lines_immo WHERE settlement_id = v_s AND part_role_code = 'heating_consumption' LIMIT 1), 10000);
    PERFORM pg_temp.eq('Gesamtschlüssel Fläche', (SELECT key_total FROM settlement_lines_immo WHERE settlement_id = v_s AND part_role_code = 'heating_base' LIMIT 1), 260 * 366);
    IF NOT EXISTS (SELECT 1 FROM settlement_cost_totals_immo c, jsonb_array_elements(c.source_items) e WHERE c.settlement_id = v_s AND c.cost_type_code = 'heating' AND e ->> 'item_type' = 'heating_calc'
                    AND (e -> 'split' ->> 'method') = 'meter_ratio') THEN RAISE EXCEPTION 'Rechenweg der Trennung fehlt'; END IF;
    -- Idempotenz
    SELECT count(*), sum(amount) INTO v_lines1, v_sum1 FROM settlement_lines_immo WHERE settlement_id = v_s;
    v_r := immo_settlement_calculate(v_s, '{"as_of":"2025-03-01"}');
    IF (SELECT count(*) FROM settlement_lines_immo WHERE settlement_id = v_s) <> v_lines1 OR (SELECT sum(amount) FROM settlement_lines_immo WHERE settlement_id = v_s) <> v_sum1 THEN RAISE EXCEPTION 'nicht idempotent'; END IF;
    IF (SELECT count(*) FROM settlement_cost_totals_immo WHERE settlement_id = v_s) <> 5 THEN RAISE EXCEPTION 'Kostensummen doppelt: %', (SELECT count(*) FROM settlement_cost_totals_immo WHERE settlement_id = v_s); END IF;
    RAISE NOTICE 'OK 230-s5-heizung-standard-70-30';
END
$$;
ROLLBACK;
