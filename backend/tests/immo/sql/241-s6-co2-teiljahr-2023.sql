-- 241-s6-co2-teiljahr-2023.sql: CO2-Kostenaufteilung (s6): Teiljahr (Hochrechnung auf das Jahr), Zeitraum über den Beginn der Aufteilung
-- (01.01.2023, nur der Teil ab Beginn wird aufgeteilt) und Zeitraum vor Beginn (keine Aufteilung). Frei erfundene Daten, Zahlen von Hand gerechnet.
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
DO $$
 DECLARE v_s integer; v_r jsonb; v_item integer; v_id integer;
BEGIN
    INSERT INTO parties_immo (id, party_type_code) VALUES (9610, 'company'), (9611, 'natural_person'), (9612, 'natural_person'), (9613, 'natural_person');
    INSERT INTO party_names_immo (party_id, name_kind_code, name, valid_from) VALUES (9610, 'legal', 'Muster Verwaltung 9610', '2000-01-01'), (9611, 'legal', 'Mieter A', '2000-01-01'), (9612, 'legal', 'Mieter B', '2000-01-01'), (9613, 'legal', 'Mieter C', '2000-01-01');
    INSERT INTO owners_immo (id, party_id, short_name, valid_from) VALUES (9610, 9610, 'Muster 9610', '2000-01-01');
    INSERT INTO buildings_immo (id, name, building_type_code, valid_from) VALUES (96100, 'Haus 9610', 'apartment_building', '2000-01-01');
    INSERT INTO billing_groups_immo (id, code, name, billing_group_type_code, owner_id, valid_from) VALUES (96103, 'S6-9610', 'Kreis 9610', 'building', 9610, '2000-01-01');
    INSERT INTO billing_group_members_immo (billing_group_id, building_id, valid_from) VALUES (96103, 96100, '2000-01-01');
    INSERT INTO units_immo (id, building_id, name, unit_type_code, valid_from) VALUES (961001, 96100, 'Wohnung 1', 'apartment', '2000-01-01'), (961002, 96100, 'Wohnung 2', 'apartment', '2000-01-01'), (961003, 96100, 'Wohnung 3', 'apartment', '2000-01-01');
    INSERT INTO unit_metrics_immo (metric_type_code, unit_id, value, valid_from) VALUES ('living_area', 961001, 50, '2000-01-01'), ('living_area', 961002, 70, '2000-01-01'), ('living_area', 961003, 80, '2000-01-01');
    INSERT INTO contracts_immo (id, contract_type_code, owner_id, status_code, valid_from, contract_no, due_rule_code, due_day) VALUES (961031, 'lease_residential', 9610, 'active', '2020-01-01', 'S6-9610-1', 'in_advance_first', 1), (961032, 'lease_residential', 9610, 'active', '2020-01-01', 'S6-9610-2', 'in_advance_first', 1), (961033, 'lease_residential', 9610, 'active', '2020-01-01', 'S6-9610-3', 'in_advance_first', 1);
    INSERT INTO leases_immo (contract_id, usage_class_code) VALUES (961031, 'residential'), (961032, 'residential'), (961033, 'residential');
    INSERT INTO contract_objects_immo (contract_id, unit_id, object_role_code, valid_from) VALUES (961031, 961001, 'main', '2020-01-01'), (961032, 961002, 'main', '2020-01-01'), (961033, 961003, 'main', '2020-01-01');
    INSERT INTO contract_parties_immo (contract_id, party_id, role_type_code, is_primary, valid_from) VALUES (961031, 9611, 'tenant', true, '2020-01-01'), (961032, 9612, 'tenant', true, '2020-01-01'), (961033, 9613, 'tenant', true, '2020-01-01');
    INSERT INTO cost_items_immo (cost_type_code, billing_group_id, title, period_from, period_to, amount_gross, co2_kg, status_code)
        VALUES ('co2_levy', 96103, 'CO2-Kosten', '2024-01-01', '2024-06-30', 600.00, 2000, 'confirmed') RETURNING id INTO v_item;
    INSERT INTO settlements_immo (id, billing_group_id, settlement_kind_code, owner_id, period_from, period_to) VALUES (96104, 96103, 'operating_costs', 9610, '2024-01-01', '2024-06-30') RETURNING id INTO v_s;

    -- A: Halbjahr 2024 (182 Tage, Jahr 366 Tage): 2000 kg / 200 m2 = 10,0 je Zeitraum, hochgerechnet 20,1 kg je m2 und Jahr, Stufe 17 bis 22: 80/20, Vermieter 120,00 von 600,00
    v_r := immo_settlement_calculate(v_s, '{"as_of":"2025-03-01"}');
    PERFORM pg_temp.eq('A Kennzahl', (SELECT kg_per_m2_year FROM settlement_co2_immo WHERE settlement_id = v_s), 20.1, 0.0001);
    PERFORM pg_temp.eq('A Vermieteranteil', (SELECT landlord_pct FROM settlement_co2_immo WHERE settlement_id = v_s), 20, 0.0001);
    PERFORM pg_temp.eq('A Vermieterbetrag', (SELECT landlord_amount FROM settlement_co2_immo WHERE settlement_id = v_s), 120.00);
    PERFORM pg_temp.eq('A Mieter', (SELECT sum(total_costs) FROM settlement_tenants_immo WHERE settlement_id = v_s), 480.00);
    IF (SELECT year_days FROM settlement_co2_immo WHERE settlement_id = v_s) <> 366 OR (SELECT period_days FROM settlement_co2_immo WHERE settlement_id = v_s) <> 182 THEN RAISE EXCEPTION 'A Tage'; END IF;

    -- D: zweites Halbjahr 2024 (184 Tage; das Jahr ab 01.07.2024 hat 365 Tage): 2000 / 200 * 365 / 184 = 19,84 gerundet 19,8, wieder 80/20
    UPDATE cost_items_immo SET period_from = '2024-07-01', period_to = '2024-12-31' WHERE id = v_item;
    UPDATE settlements_immo SET period_from = '2024-07-01', period_to = '2024-12-31' WHERE id = v_s;
    v_r := immo_settlement_calculate(v_s, '{"as_of":"2025-03-01"}');
    PERFORM pg_temp.eq('D Kennzahl', (SELECT kg_per_m2_year FROM settlement_co2_immo WHERE settlement_id = v_s), 19.8, 0.0001);
    PERFORM pg_temp.eq('D Vermieterbetrag', (SELECT landlord_amount FROM settlement_co2_immo WHERE settlement_id = v_s), 120.00);

    -- B: Zeitraum 01.07.2022 bis 30.06.2023: nur die 181 Tage ab 01.01.2023 werden aufgeteilt (Anteil 181/365); 4000 kg über 200 m2 = 20,0 kg je m2 und Jahr, 80/20
    --    Vermieter = 1000,00 * 181 / 365 * 20 % = 99,18 (99,178), Mieter tragen 900,82
    UPDATE cost_items_immo SET period_from = '2022-07-01', period_to = '2023-06-30', amount_gross = 1000.00, co2_kg = 4000 WHERE id = v_item;
    UPDATE settlements_immo SET period_from = '2022-07-01', period_to = '2023-06-30' WHERE id = v_s;
    v_r := immo_settlement_calculate(v_s, '{"as_of":"2024-03-01"}');
    PERFORM pg_temp.eq('B Kennzahl', (SELECT kg_per_m2_year FROM settlement_co2_immo WHERE settlement_id = v_s), 20.0, 0.0001);
    PERFORM pg_temp.eq('B Vermieterbetrag', (SELECT landlord_amount FROM settlement_co2_immo WHERE settlement_id = v_s), 99.18);
    PERFORM pg_temp.eq('B Mieter', (SELECT sum(total_costs) FROM settlement_tenants_immo WHERE settlement_id = v_s), 900.82);
    PERFORM pg_temp.eq('B Summe Zeilen', (SELECT sum(amount) FROM settlement_lines_immo WHERE settlement_id = v_s AND cost_type_code = 'co2_levy'), 1000.00);
    IF (SELECT eligible_days FROM settlement_co2_immo WHERE settlement_id = v_s) <> 181 THEN RAISE EXCEPTION 'B anwendbare Tage'; END IF;
    IF NOT EXISTS (SELECT 1 FROM settlement_calc_findings_immo WHERE settlement_id = v_s AND rule_code = 'CO2-DISCLOSURE-MISSING') IS FALSE THEN RAISE EXCEPTION 'B Pflichtangaben vollständig erwartet'; END IF;
    IF (SELECT disclosure -> 'notes' ->> 0 FROM settlement_co2_immo WHERE settlement_id = v_s) NOT LIKE '%01.01.2023%' THEN RAISE EXCEPTION 'B Hinweis auf Beginn fehlt'; END IF;

    -- C: Zeitraum 2022: keine Aufteilung, die Mieter tragen alles; Befund und Hinweis, aber kein Kürzungsrecht
    UPDATE cost_items_immo SET period_from = '2022-01-01', period_to = '2022-12-31' WHERE id = v_item;
    UPDATE settlements_immo SET period_from = '2022-01-01', period_to = '2022-12-31' WHERE id = v_s;
    v_r := immo_settlement_calculate(v_s, '{"as_of":"2023-03-01"}');
    IF (SELECT is_split FROM settlement_co2_immo WHERE settlement_id = v_s) OR (SELECT not_split_reason FROM settlement_co2_immo WHERE settlement_id = v_s) <> 'before_start' THEN RAISE EXCEPTION 'C vor Beginn'; END IF;
    PERFORM pg_temp.eq('C Mieter tragen alles', (SELECT sum(total_costs) FROM settlement_tenants_immo WHERE settlement_id = v_s), 1000.00);
    PERFORM pg_temp.eq('C Vermieter nichts', (SELECT landlord_total FROM settlement_cost_totals_immo WHERE settlement_id = v_s AND cost_type_code = 'co2_levy'), 0);
    IF NOT EXISTS (SELECT 1 FROM settlement_calc_findings_immo WHERE settlement_id = v_s AND rule_code = 'CO2-BEFORE-START') THEN RAISE EXCEPTION 'C Befund fehlt'; END IF;
    IF EXISTS (SELECT 1 FROM settlement_calc_findings_immo WHERE settlement_id = v_s AND rule_code IN ('CO2-CUT-RIGHT', 'CO2-NOT-SPLIT')) THEN RAISE EXCEPTION 'C kein Kürzungsrecht'; END IF;
    RAISE NOTICE 'OK 241-s6-co2-teiljahr-2023';
END
$$;
ROLLBACK;
