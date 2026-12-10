-- 213-s1-vorwegabzug-direkt-rundung.sql: Abrechnungsgerüst (s1), Vorwegabzug in Prozent, Direktkosten, Rundungsausgleich (Summe Anteile gleich Kosten)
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
 DECLARE v_s integer; v_r jsonb; v_rule integer; v_p1 integer; v_p2 integer; v_t integer;
BEGIN
    INSERT INTO parties_immo (id, party_type_code) VALUES (9431, 'company'), (9432, 'natural_person'), (9433, 'natural_person'), (9434, 'company');
    INSERT INTO party_names_immo (party_id, name_kind_code, name, valid_from) VALUES (9431, 'legal', 'Muster Verwaltung S1', '2000-01-01'), (9432, 'legal', 'Mieter Anton', '2000-01-01'),
        (9433, 'legal', 'Mieterin Berta', '2000-01-01'), (9434, 'legal', 'Muster Gastro GmbH', '2000-01-01');
    INSERT INTO owners_immo (id, party_id, short_name, valid_from) VALUES (9431, 9431, 'Muster S1', '2000-01-01');
    INSERT INTO buildings_immo (id, name, building_type_code, valid_from) VALUES (94310, 'Haus 213', 'apartment_building', '2000-01-01');
    INSERT INTO billing_groups_immo (id, code, name, billing_group_type_code, owner_id, valid_from) VALUES (94330, 'S1-213', 'Kreis 213', 'building', 9431, '2000-01-01');
    INSERT INTO billing_group_members_immo (billing_group_id, building_id, valid_from) VALUES (94330, 94310, '2000-01-01');
    INSERT INTO units_immo (id, building_id, name, unit_type_code, valid_from) VALUES (94321, 94310, 'Gaststätte', 'restaurant', '2000-01-01'), (94322, 94310, 'Nord', 'apartment', '2000-01-01'),
        (94323, 94310, 'Süd', 'apartment', '2000-01-01'), (94324, 94310, 'Mitte', 'apartment', '2000-01-01'), (94325, 94310, 'Werkstatt', 'workshop', '2000-01-01');
    INSERT INTO unit_metrics_immo (unit_id, metric_type_code, value, valid_from) VALUES (94321, 'living_area', 223, '2000-01-01'), (94322, 'living_area', 49, '2000-01-01'), (94323, 'living_area', 66, '2000-01-01'),
        (94324, 'living_area', 120, '2000-01-01'), (94325, 'living_area', 90, '2000-01-01');
    INSERT INTO contracts_immo (id, contract_type_code, owner_id, status_code, valid_from, contract_no, due_rule_code, due_day) VALUES
        (94331, 'lease_commercial', 9431, 'active', '2020-01-01', 'S1-213-1', 'in_advance_first', 1), (94332, 'lease_residential', 9431, 'active', '2020-01-01', 'S1-213-2', 'in_advance_first', 1),
        (94333, 'lease_residential', 9431, 'active', '2020-01-01', 'S1-213-3', 'in_advance_first', 1), (94334, 'lease_residential', 9431, 'active', '2020-01-01', 'S1-213-4', 'in_advance_first', 1);
    INSERT INTO leases_immo (contract_id, usage_class_code) VALUES (94331, 'commercial'), (94332, 'residential'), (94333, 'residential'), (94334, 'residential');
    INSERT INTO contract_objects_immo (contract_id, unit_id, object_role_code, valid_from) VALUES (94331, 94321, 'main', '2020-01-01'), (94332, 94322, 'main', '2020-01-01'), (94333, 94323, 'main', '2020-01-01'), (94334, 94324, 'main', '2020-01-01');
    INSERT INTO contract_parties_immo (contract_id, party_id, role_type_code, is_primary, valid_from) VALUES (94331, 9434, 'tenant', true, '2020-01-01'), (94332, 9432, 'tenant', true, '2020-01-01'), (94333, 9432, 'tenant', true, '2020-01-01'), (94334, 9433, 'tenant', true, '2020-01-01');
    INSERT INTO occupancies_immo (unit_id, occupancy_status_code, valid_from) VALUES (94325, 'owner_use', '2000-01-01');
    -- Grundsteuer: 27 Prozent Vorwegabzug für die Werkstatt, Rest nach Fläche ohne Werkstatt
    INSERT INTO alloc_rules_immo (billing_group_id, cost_type_code, name, valid_from) VALUES (94330, 'property_tax', 'Grundsteuer mit Vorwegabzug', '2000-01-01') RETURNING id INTO v_rule;
    INSERT INTO alloc_rule_parts_immo (rule_id, sort, part_role_code, share_kind_code, share_value, key_type_code, direct_unit_id, direct_recipient_kind_code)
        VALUES (v_rule, 10, 'pre_deduction', 'pct_of_original', 27, 'direct', 94325, 'owner_use') RETURNING id INTO v_p1;
    INSERT INTO alloc_rule_parts_immo (rule_id, sort, share_kind_code, key_type_code, metric_type_code) VALUES (v_rule, 20, 'remainder', 'metric', 'living_area') RETURNING id INTO v_p2;
    INSERT INTO alloc_rule_part_scopes_immo (part_id, unit_id, is_included, valid_from) VALUES (v_p2, 94325, false, '2000-01-01');
    INSERT INTO cost_items_immo (cost_type_code, billing_group_id, title, period_from, period_to, amount_gross, status_code) VALUES ('property_tax', 94330, 'Grundsteuer 2024', '2024-01-01', '2024-12-31', 1000.00, 'confirmed');
    -- Direktkosten: Schornsteinfeger nur für die Wohnung Nord
    INSERT INTO cost_items_immo (cost_type_code, unit_id, title, period_from, period_to, amount_gross, status_code) VALUES ('chimney_sweep', 94322, 'Schornsteinfeger Nord', '2024-01-01', '2024-12-31', 80.00, 'confirmed');
    INSERT INTO settlements_immo (id, billing_group_id, settlement_kind_code, owner_id, period_from, period_to) VALUES (94340, 94330, 'operating_costs', 9431, '2024-01-01', '2024-12-31') RETURNING id INTO v_s;
    v_r := immo_settlement_calculate(v_s, '{"as_of":"2025-03-01"}');
    -- Vorwegabzug 270,00 an die Werkstatt, Rest 730,00 nach Fläche 458 (ohne Werkstatt)
    PERFORM pg_temp.eq('Vorwegabzug', (SELECT pre_deduction_total FROM settlement_cost_totals_immo WHERE settlement_id = v_s AND cost_type_code = 'property_tax'), 270.00);
    PERFORM pg_temp.eq('Basis nach Vorwegabzug', (SELECT adjusted_total FROM settlement_cost_totals_immo WHERE settlement_id = v_s AND cost_type_code = 'property_tax'), 730.00);
    PERFORM pg_temp.eq('Werkstatt trägt 27 Prozent', (SELECT total_costs FROM settlement_tenants_immo WHERE settlement_id = v_s AND unit_id = 94325), 270.00);
    PERFORM pg_temp.eq('Nord', (SELECT sum(amount) FROM settlement_lines_immo WHERE settlement_id = v_s AND cost_type_code = 'property_tax' AND unit_id = 94322), 78.10);
    PERFORM pg_temp.eq('Süd', (SELECT sum(amount) FROM settlement_lines_immo WHERE settlement_id = v_s AND cost_type_code = 'property_tax' AND unit_id = 94323), 105.20);
    PERFORM pg_temp.eq('Mitte', (SELECT sum(amount) FROM settlement_lines_immo WHERE settlement_id = v_s AND cost_type_code = 'property_tax' AND unit_id = 94324), 191.27);
    -- Rundungsausgleich: die gerundeten Anteile ergeben 730,01; die größte Zeile (Gaststätte) trägt den Ausgleich von minus 0,01
    PERFORM pg_temp.eq('Gaststätte mit Rundungsausgleich', (SELECT sum(amount) FROM settlement_lines_immo WHERE settlement_id = v_s AND cost_type_code = 'property_tax' AND unit_id = 94321), 355.43);
    PERFORM pg_temp.eq('Summe Grundsteuer gleich Kosten', (SELECT sum(amount) FROM settlement_lines_immo WHERE settlement_id = v_s AND cost_type_code = 'property_tax'), 1000.00);
    IF NOT EXISTS (SELECT 1 FROM settlement_lines_immo WHERE settlement_id = v_s AND explanation LIKE '%Rundungsausgleich%') THEN RAISE EXCEPTION 'Rundungsausgleich nicht erläutert'; END IF;
    PERFORM pg_temp.eq('Vermieteranteil Grundsteuer', (SELECT landlord_total FROM settlement_cost_totals_immo WHERE settlement_id = v_s AND cost_type_code = 'property_tax'), 270.00);
    -- Direktkosten
    PERFORM pg_temp.eq('Direktkosten Nord', (SELECT sum(amount) FROM settlement_lines_immo WHERE settlement_id = v_s AND cost_type_code = 'chimney_sweep' AND settlement_tenant_id = (SELECT id FROM settlement_tenants_immo WHERE settlement_id = v_s AND unit_id = 94322)), 80.00);
    PERFORM pg_temp.eq('Direktkosten nur Nord', (SELECT sum(amount) FROM settlement_lines_immo WHERE settlement_id = v_s AND cost_type_code = 'chimney_sweep'), 80.00);
    IF NOT EXISTS (SELECT 1 FROM settlement_lines_immo WHERE settlement_id = v_s AND cost_type_code = 'chimney_sweep' AND line_kind_code = 'direct_cost') THEN RAISE EXCEPTION 'Zeilenart direct_cost fehlt'; END IF;
    PERFORM pg_temp.eq('Nord gesamt', (SELECT total_costs FROM settlement_tenants_immo WHERE settlement_id = v_s AND unit_id = 94322), 158.10);
    -- Profil replica: dieselbe Rechnung, nur die Befunde ändern sich; Rundungsausgleich entfällt (je Zeile gerundet)
    UPDATE settlements_immo SET calc_profile_code = 'replica' WHERE id = v_s;
    v_r := immo_settlement_calculate(v_s, '{"as_of":"2025-03-01"}');
    PERFORM pg_temp.eq('replica Gaststätte ohne Ausgleich', (SELECT sum(amount) FROM settlement_lines_immo WHERE settlement_id = v_s AND cost_type_code = 'property_tax' AND unit_id = 94321), 355.44);
    IF NOT EXISTS (SELECT 1 FROM settlement_calc_findings_immo WHERE settlement_id = v_s AND rule_code = 'CALC-PROFILE-REPLICA') THEN RAISE EXCEPTION 'Profilbefund fehlt'; END IF;
    RAISE NOTICE 'OK 213-s1-vorwegabzug-direkt-rundung';
END
$$;
ROLLBACK;
