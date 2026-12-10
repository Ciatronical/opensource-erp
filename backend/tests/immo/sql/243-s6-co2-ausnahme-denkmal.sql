-- 243-s6-co2-ausnahme-denkmal.sql: CO2-Kostenaufteilung (s6): Ausnahmen nach § 9 CO2KostAufG (Denkmalschutz, Anschluss- und Benutzungszwang: Vermieteranteil
-- halbiert, beide: entfällt), Begründungspflicht, Gültigkeit der Ausnahme. Neutrale Daten.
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
 DECLARE v_s integer; v_r jsonb; v_item integer; v_set integer;
BEGIN
    INSERT INTO parties_immo (id, party_type_code) VALUES (9630, 'company'), (9631, 'natural_person'), (9632, 'natural_person'), (9633, 'natural_person');
    INSERT INTO party_names_immo (party_id, name_kind_code, name, valid_from) VALUES (9630, 'legal', 'Muster Verwaltung 9630', '2000-01-01'), (9631, 'legal', 'Mieter A', '2000-01-01'), (9632, 'legal', 'Mieter B', '2000-01-01'), (9633, 'legal', 'Mieter C', '2000-01-01');
    INSERT INTO owners_immo (id, party_id, short_name, valid_from) VALUES (9630, 9630, 'Muster 9630', '2000-01-01');
    INSERT INTO buildings_immo (id, name, building_type_code, valid_from) VALUES (96300, 'Haus 9630', 'apartment_building', '2000-01-01');
    INSERT INTO billing_groups_immo (id, code, name, billing_group_type_code, owner_id, valid_from) VALUES (96303, 'S6-9630', 'Kreis 9630', 'building', 9630, '2000-01-01');
    INSERT INTO billing_group_members_immo (billing_group_id, building_id, valid_from) VALUES (96303, 96300, '2000-01-01');
    INSERT INTO units_immo (id, building_id, name, unit_type_code, valid_from) VALUES (963001, 96300, 'Wohnung 1', 'apartment', '2000-01-01'), (963002, 96300, 'Wohnung 2', 'apartment', '2000-01-01'), (963003, 96300, 'Wohnung 3', 'apartment', '2000-01-01');
    INSERT INTO unit_metrics_immo (metric_type_code, unit_id, value, valid_from) VALUES ('living_area', 963001, 50, '2000-01-01'), ('living_area', 963002, 70, '2000-01-01'), ('living_area', 963003, 80, '2000-01-01');
    INSERT INTO contracts_immo (id, contract_type_code, owner_id, status_code, valid_from, contract_no, due_rule_code, due_day) VALUES (963031, 'lease_residential', 9630, 'active', '2020-01-01', 'S6-9630-1', 'in_advance_first', 1), (963032, 'lease_residential', 9630, 'active', '2020-01-01', 'S6-9630-2', 'in_advance_first', 1), (963033, 'lease_residential', 9630, 'active', '2020-01-01', 'S6-9630-3', 'in_advance_first', 1);
    INSERT INTO leases_immo (contract_id, usage_class_code) VALUES (963031, 'residential'), (963032, 'residential'), (963033, 'residential');
    INSERT INTO contract_objects_immo (contract_id, unit_id, object_role_code, valid_from) VALUES (963031, 963001, 'main', '2020-01-01'), (963032, 963002, 'main', '2020-01-01'), (963033, 963003, 'main', '2020-01-01');
    INSERT INTO contract_parties_immo (contract_id, party_id, role_type_code, is_primary, valid_from) VALUES (963031, 9631, 'tenant', true, '2020-01-01'), (963032, 9632, 'tenant', true, '2020-01-01'), (963033, 9633, 'tenant', true, '2020-01-01');
    INSERT INTO cost_items_immo (cost_type_code, billing_group_id, title, period_from, period_to, amount_gross, co2_kg, status_code)
        VALUES ('co2_levy', 96303, 'CO2-Kosten 2024', '2024-01-01', '2024-12-31', 1000.00, 5000, 'confirmed') RETURNING id INTO v_item;
    INSERT INTO settlements_immo (id, billing_group_id, settlement_kind_code, owner_id, period_from, period_to) VALUES (96304, 96303, 'operating_costs', 9630, '2024-01-01', '2024-12-31') RETURNING id INTO v_s;
    -- ohne Ausnahme: 25,0 kg je m2: Stufe 70/30, Vermieter 300,00
    v_r := immo_settlement_calculate(v_s, '{"as_of":"2025-03-01"}');
    PERFORM pg_temp.eq('ohne Ausnahme', (SELECT landlord_amount FROM settlement_co2_immo WHERE settlement_id = v_s), 300.00);
    -- Ausnahme ohne Begründung wird abgelehnt (der Vermieter muss die Umstände nachweisen)
    PERFORM pg_temp.expect_fail('INSERT INTO building_co2_settings_immo (building_id, exemption_kind_code, valid_from) VALUES (96300, ''monument_protection'', ''2000-01-01'')', 'chk_building_co2_settings_immo_reason');
    -- Denkmalschutz: Vermieteranteil halbiert, 30 Prozent mal 0,5 = 15 Prozent = 150,00
    INSERT INTO building_co2_settings_immo (building_id, exemption_kind_code, exemption_reason, valid_from) VALUES (96300, 'monument_protection', 'Eingetragenes Baudenkmal, Fassade und Fenster nicht veränderbar', '2000-01-01') RETURNING id INTO v_set;
    v_r := immo_settlement_calculate(v_s, '{"as_of":"2025-03-01"}');
    PERFORM pg_temp.eq('Denkmal Prozent', (SELECT landlord_pct FROM settlement_co2_immo WHERE settlement_id = v_s), 15, 0.0001);
    PERFORM pg_temp.eq('Denkmal Betrag', (SELECT landlord_amount FROM settlement_co2_immo WHERE settlement_id = v_s), 150.00);
    PERFORM pg_temp.eq('Denkmal Mieter', (SELECT sum(total_costs) FROM settlement_tenants_immo WHERE settlement_id = v_s), 850.00);
    PERFORM pg_temp.eq('Denkmal Summe', (SELECT sum(amount) FROM settlement_lines_immo WHERE settlement_id = v_s AND cost_type_code = 'co2_levy'), 1000.00);
    IF (SELECT exemption_kind_code FROM settlement_co2_immo WHERE settlement_id = v_s) <> 'monument_protection' OR NOT EXISTS (SELECT 1 FROM settlement_calc_findings_immo WHERE settlement_id = v_s AND rule_code = 'CO2-EXEMPTION-APPLIED') THEN
        RAISE EXCEPTION 'Ausnahme nicht ausgewiesen';
    END IF;
    IF (SELECT basis ->> 'exemption_reason' FROM settlement_co2_immo WHERE settlement_id = v_s) NOT LIKE 'Eingetragenes Baudenkmal%' THEN RAISE EXCEPTION 'Begründung fehlt im Rechenweg'; END IF;
    -- Anschluss- und Benutzungszwang: ebenfalls halbiert; beide Beschränkungen: keine Aufteilung (Vermieteranteil entfällt)
    UPDATE building_co2_settings_immo SET exemption_kind_code = 'connection_obligation', exemption_reason = 'Satzung der Gemeinde über den Fernwärmeanschluss' WHERE id = v_set;
    v_r := immo_settlement_calculate(v_s, '{"as_of":"2025-03-01"}');
    PERFORM pg_temp.eq('Zwang Betrag', (SELECT landlord_amount FROM settlement_co2_immo WHERE settlement_id = v_s), 150.00);
    UPDATE building_co2_settings_immo SET exemption_kind_code = 'both_obstacles', exemption_reason = 'Denkmalschutz und Anschlusszwang' WHERE id = v_set;
    v_r := immo_settlement_calculate(v_s, '{"as_of":"2025-03-01"}');
    PERFORM pg_temp.eq('beide Betrag', (SELECT landlord_amount FROM settlement_co2_immo WHERE settlement_id = v_s), 0);
    PERFORM pg_temp.eq('beide Mieter', (SELECT sum(total_costs) FROM settlement_tenants_immo WHERE settlement_id = v_s), 1000.00);
    -- Ausnahme außerhalb ihrer Gültigkeit gilt nicht
    UPDATE building_co2_settings_immo SET valid_to = '2023-12-31' WHERE id = v_set;
    v_r := immo_settlement_calculate(v_s, '{"as_of":"2025-03-01"}');
    PERFORM pg_temp.eq('abgelaufene Ausnahme', (SELECT landlord_amount FROM settlement_co2_immo WHERE settlement_id = v_s), 300.00);
    -- Ausnahme senkt auch die hälftige Aufteilung
    UPDATE building_co2_settings_immo SET valid_to = NULL, exemption_kind_code = 'monument_protection', usage_basis_code = 'non_residential' WHERE id = v_set;
    v_r := immo_settlement_calculate(v_s, '{"as_of":"2025-03-01"}');
    PERFORM pg_temp.eq('hälftig mit Denkmal', (SELECT landlord_amount FROM settlement_co2_immo WHERE settlement_id = v_s), 250.00);
    RAISE NOTICE 'OK 243-s6-co2-ausnahme-denkmal';
END
$$;
ROLLBACK;
