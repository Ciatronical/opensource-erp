-- 212-s1-reststrom-gewerbe.sql: Abrechnungsgerüst (s1), Rest-Strom (Haupt minus Unterzähler) mit Gewerbe, Verbrauchsschlüssel
-- Frei erfundene Daten (neutrale Namen und Beträge).
-- Frei erfundene Daten (neutrale Namen und Beträge).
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
 DECLARE v_s integer; v_r jsonb; v_rule integer; v_h integer; v_n integer; v_su integer; v_rest integer;
BEGIN
    INSERT INTO parties_immo (id, party_type_code) VALUES (9421, 'company'), (9422, 'natural_person'), (9423, 'natural_person'), (9424, 'company');
    INSERT INTO party_names_immo (party_id, name_kind_code, name, valid_from) VALUES (9421, 'legal', 'Muster Verwaltung S1', '2000-01-01'), (9422, 'legal', 'Mieter Anton', '2000-01-01'),
        (9423, 'legal', 'Mieterin Berta', '2000-01-01'), (9424, 'legal', 'Muster Gastro GmbH', '2000-01-01');
    INSERT INTO owners_immo (id, party_id, short_name, valid_from) VALUES (9421, 9421, 'Muster S1', '2000-01-01');
    INSERT INTO buildings_immo (id, name, building_type_code, valid_from) VALUES (94210, 'Haus 212', 'apartment_building', '2000-01-01');
    INSERT INTO billing_groups_immo (id, code, name, billing_group_type_code, owner_id, valid_from) VALUES (94230, 'S1-212', 'Kreis 212', 'building', 9421, '2000-01-01');
    INSERT INTO billing_group_members_immo (billing_group_id, building_id, valid_from) VALUES (94230, 94210, '2000-01-01');
    INSERT INTO units_immo (id, building_id, name, unit_type_code, valid_from) VALUES (94221, 94210, 'Gaststätte', 'restaurant', '2000-01-01'), (94222, 94210, 'Nord', 'apartment', '2000-01-01'), (94223, 94210, 'Süd', 'apartment', '2000-01-01');
    INSERT INTO contracts_immo (id, contract_type_code, owner_id, status_code, valid_from, contract_no, due_rule_code, due_day) VALUES
        (94231, 'lease_commercial', 9421, 'active', '2020-01-01', 'S1-212-1', 'in_advance_first', 1), (94232, 'lease_residential', 9421, 'active', '2020-01-01', 'S1-212-2', 'in_advance_first', 1),
        (94233, 'lease_residential', 9421, 'active', '2020-01-01', 'S1-212-3', 'in_advance_first', 1);
    INSERT INTO leases_immo (contract_id, usage_class_code) VALUES (94231, 'commercial'), (94232, 'residential'), (94233, 'residential');
    INSERT INTO contract_objects_immo (contract_id, unit_id, object_role_code, valid_from) VALUES (94231, 94221, 'main', '2020-01-01'), (94232, 94222, 'main', '2020-01-01'), (94233, 94223, 'main', '2020-01-01');
    INSERT INTO contract_parties_immo (contract_id, party_id, role_type_code, is_primary, valid_from) VALUES (94231, 9424, 'tenant', true, '2020-01-01'), (94232, 9422, 'tenant', true, '2020-01-01'), (94233, 9423, 'tenant', true, '2020-01-01');
    -- Zähler: Haupt 10.000 kWh, Nord 1.000, Süd 2.000; der Rest (7.000) geht an die Gaststätte
    INSERT INTO meter_points_immo (name, medium_code, unit_code, building_id, meter_class_code, valid_from) VALUES ('Haupt 212', 'electricity', 'kwh', 94210, 'electricity_main', '2000-01-01') RETURNING id INTO v_h;
    INSERT INTO meter_points_immo (name, medium_code, unit_code, building_id, meter_class_code, valid_from) VALUES ('Nord 212', 'electricity', 'kwh', 94210, 'electricity_unit', '2000-01-01') RETURNING id INTO v_n;
    INSERT INTO meter_points_immo (name, medium_code, unit_code, building_id, meter_class_code, valid_from) VALUES ('Süd 212', 'electricity', 'kwh', 94210, 'electricity_unit', '2000-01-01') RETURNING id INTO v_su;
    INSERT INTO meter_points_immo (name, medium_code, unit_code, building_id, meter_class_code, valid_from, point_kind_code, negative_policy_code) VALUES ('Rest 212', 'electricity', 'kwh', 94210, 'electricity_unit', '2000-01-01', 'virtual', 'warn') RETURNING id INTO v_rest;
    INSERT INTO meter_readings_immo (meter_point_id, reading_date, value) VALUES (v_h, '2023-12-31', 1000), (v_h, '2024-12-31', 11000), (v_n, '2023-12-31', 5000), (v_n, '2024-12-31', 6000), (v_su, '2023-12-31', 200), (v_su, '2024-12-31', 2200);
    INSERT INTO meter_terms_immo (parent_point_id, child_point_id, coefficient, valid_from) VALUES (v_rest, v_h, 1, '2000-01-01'), (v_rest, v_n, -1, '2000-01-01'), (v_rest, v_su, -1, '2000-01-01');
    INSERT INTO meter_assignments_immo (meter_point_id, target_code, unit_id, valid_from) VALUES (v_n, 'unit', 94222, '2000-01-01'), (v_su, 'unit', 94223, '2000-01-01'), (v_rest, 'unit', 94221, '2000-01-01');
    INSERT INTO alloc_rules_immo (billing_group_id, cost_type_code, name, valid_from) VALUES (94230, 'lighting_common', 'Allgemeinstrom nach Verbrauch', '2000-01-01') RETURNING id INTO v_rule;
    INSERT INTO alloc_rule_parts_immo (rule_id, sort, share_kind_code, key_type_code, meter_class_code) VALUES (v_rule, 10, 'remainder', 'consumption', 'electricity_unit');
    INSERT INTO cost_items_immo (cost_type_code, billing_group_id, title, period_from, period_to, amount_gross, status_code) VALUES ('lighting_common', 94230, 'Allgemeinstrom 2024', '2024-01-01', '2024-12-31', 1000.00, 'confirmed');
    INSERT INTO settlements_immo (id, billing_group_id, settlement_kind_code, owner_id, period_from, period_to) VALUES (94240, 94230, 'operating_costs', 9421, '2024-01-01', '2024-12-31') RETURNING id INTO v_s;
    v_r := immo_settlement_calculate(v_s, '{"as_of":"2025-03-01"}');
    IF (SELECT quantity FROM settlement_meter_values_immo WHERE settlement_id = v_s AND meter_point_id = v_rest AND segment_id IS NULL) <> 7000 THEN
        RAISE EXCEPTION 'Rest-Verbrauch: %', (SELECT jsonb_agg(to_jsonb(m)) FROM settlement_meter_values_immo m WHERE settlement_id = v_s);
    END IF;
    PERFORM pg_temp.eq('Nord 10 Prozent', (SELECT total_costs FROM settlement_tenants_immo WHERE settlement_id = v_s AND contract_id = 94232), 100.00);
    PERFORM pg_temp.eq('Süd 20 Prozent', (SELECT total_costs FROM settlement_tenants_immo WHERE settlement_id = v_s AND contract_id = 94233), 200.00);
    PERFORM pg_temp.eq('Gaststätte trägt den Rest', (SELECT total_costs FROM settlement_tenants_immo WHERE settlement_id = v_s AND contract_id = 94231), 700.00);
    PERFORM pg_temp.eq('Summe', (SELECT sum(amount) FROM settlement_lines_immo WHERE settlement_id = v_s), 1000.00);
    IF EXISTS (SELECT 1 FROM settlement_lines_immo WHERE settlement_id = v_s AND key_type_code = 'consumption' AND (key_total IS DISTINCT FROM 10000 OR explanation IS NULL)) THEN RAISE EXCEPTION 'Schlüsselsumme oder Erläuterung falsch: %', (SELECT jsonb_agg(to_jsonb(l)) FROM settlement_lines_immo l WHERE settlement_id = v_s); END IF;
    -- Gewerbe: Kostenart bei Wohnraum nicht umlagefähig, bei Gewerbe schon (Verwaltung): Anteil der Wohnungen bleibt beim Vermieter
    INSERT INTO alloc_rules_immo (billing_group_id, cost_type_code, name, valid_from) VALUES (94230, 'management_fee', 'Verwaltung nach Einheiten gleich', '2000-01-01') RETURNING id INTO v_rule;
    INSERT INTO alloc_rule_parts_immo (rule_id, sort, share_kind_code, key_type_code) VALUES (v_rule, 10, 'remainder', 'equal');
    INSERT INTO cost_items_immo (cost_type_code, billing_group_id, title, period_from, period_to, amount_gross, status_code) VALUES ('management_fee', 94230, 'Verwaltung 2024', '2024-01-01', '2024-12-31', 900.00, 'confirmed');
    -- ohne Vereinbarung im Vertrag bleibt auch das Gewerbe außen vor (Klausel nötig)
    v_r := immo_settlement_calculate(v_s, '{"as_of":"2025-03-01"}');
    PERFORM pg_temp.eq('ohne Klausel trägt der Vermieter alles', (SELECT landlord_total FROM settlement_cost_totals_immo WHERE settlement_id = v_s AND cost_type_code = 'management_fee'), 900.00);
    IF NOT EXISTS (SELECT 1 FROM settlement_calc_findings_immo WHERE settlement_id = v_s AND rule_code = 'COST-NOT-AGREED') THEN RAISE EXCEPTION 'Befund nicht vereinbart fehlt'; END IF;
    INSERT INTO lease_cost_agreements_immo (contract_id, cost_type_code, is_agreed, valid_from) VALUES (94231, 'management_fee', true, '2020-01-01');
    v_r := immo_settlement_calculate(v_s, '{"as_of":"2025-03-01"}');
    PERFORM pg_temp.eq('Gewerbe trägt Verwaltung', (SELECT sum(l.amount) FROM settlement_lines_immo l WHERE l.settlement_id = v_s AND l.cost_type_code = 'management_fee' AND l.settlement_tenant_id = (SELECT id FROM settlement_tenants_immo WHERE settlement_id = v_s AND contract_id = 94231)), 300.00);
    PERFORM pg_temp.eq('Vermieter trägt Wohnanteile', (SELECT landlord_total FROM settlement_cost_totals_immo WHERE settlement_id = v_s AND cost_type_code = 'management_fee'), 600.00);
    PERFORM pg_temp.eq('Wohnung ohne Verwaltung', (SELECT total_costs FROM settlement_tenants_immo WHERE settlement_id = v_s AND contract_id = 94232), 100.00);
    IF NOT EXISTS (SELECT 1 FROM settlement_calc_findings_immo WHERE settlement_id = v_s AND rule_code = 'COST-NOT-ALLOCABLE-RESIDENTIAL') THEN RAISE EXCEPTION 'Befund nicht umlagefähig fehlt'; END IF;
    PERFORM pg_temp.eq('Summe aller Zeilen', (SELECT sum(amount) FROM settlement_lines_immo WHERE settlement_id = v_s), 1900.00);
    RAISE NOTICE 'OK 212-s1-reststrom-gewerbe';
END
$$;
ROLLBACK;
