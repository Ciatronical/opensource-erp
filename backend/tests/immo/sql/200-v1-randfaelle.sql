-- 200-v1-randfaelle: unabhängige Nachrechnung (Kürzel v1). Randfälle: Wechsel am zweiten und letzten Tag, Kreis ohne Kosten, Gutschrift, Kosten 0, Beleg über den Zeitraum hinaus, ganzjähriger Leerstand, Rumpfzeitraum.
-- Die Sollwerte stammen aus einem eigenständigen Python-Rechenmodell (nach Gesetz und Entwurf, ohne die SQL-Funktionen), erzeugt mit festem Zufallsstartwert.
-- Frei erfundene Daten (neutrale Namen und Beträge).
\set VERBOSITY terse
BEGIN;
CREATE FUNCTION pg_temp.chk(p_name text, p_sid integer, p_exp jsonb, p_tol numeric DEFAULT 0) RETURNS void LANGUAGE plpgsql AS $f$
DECLARE e jsonb; v_is numeric; v_n integer := 0;
BEGIN
    FOR e IN SELECT value FROM jsonb_array_elements(p_exp) LOOP
        SELECT COALESCE(sum(l.amount), 0) INTO v_is FROM settlement_lines_immo l
         WHERE l.settlement_id = p_sid AND l.cost_type_code = e ->> 2 AND l.line_kind_code <> 'co2_landlord'
           AND CASE e ->> 0 WHEN 'c' THEN l.contract_id = (e ->> 1)::integer
                            WHEN 'v' THEN l.contract_id IS NULL AND l.recipient_kind_code = 'vacancy' AND l.unit_id = (e ->> 1)::integer
                            ELSE l.contract_id IS NULL AND l.recipient_kind_code <> 'vacancy' END;
        IF abs(v_is - (e ->> 3)::numeric) > p_tol THEN RAISE EXCEPTION '% : % % Kostenart %: ist % soll %', p_name, e ->> 0, e ->> 1, e ->> 2, v_is, e ->> 3; END IF;
        v_n := v_n + 1;
    END LOOP;
END
$f$;
CREATE FUNCTION pg_temp.chk_sum(p_name text, p_sid integer) RETURNS void LANGUAGE plpgsql AS $f$
DECLARE r record;
BEGIN
    -- Summe der Zeilen (Mieter, Leerstand, Eigentümer) plus Vermieterrest ohne Zeile = Kostenart-Summe
    FOR r IN SELECT c.cost_type_code, c.allocable_total, c.landlord_total, c.tenant_total,
                    (SELECT COALESCE(sum(l.amount), 0) FROM settlement_lines_immo l WHERE l.settlement_id = c.settlement_id AND l.cost_type_code = c.cost_type_code AND l.line_kind_code <> 'co2_landlord') AS lines
               FROM settlement_cost_totals_immo c WHERE c.settlement_id = p_sid AND c.cost_type_code NOT IN ('heating_fuel', 'heating_power', 'heating_metering') LOOP
        IF r.lines <> r.allocable_total AND r.lines <> r.tenant_total + r.landlord_total - 0 AND NOT (r.lines = 0 AND r.landlord_total = r.allocable_total) THEN
            RAISE EXCEPTION '% : Kostenart % Summe der Zeilen % statt %', p_name, r.cost_type_code, r.lines, r.allocable_total;
        END IF;
    END LOOP;
END
$f$;

-- Fall bk0
INSERT INTO parties_immo (id, party_type_code) VALUES (600001, 'company');
INSERT INTO party_names_immo (party_id, name_kind_code, name, valid_from) VALUES (600001, 'legal', 'Muster Verwaltung 600000', '2000-01-01');
INSERT INTO owners_immo (id, party_id, short_name, valid_from) VALUES (600001, 600001, 'Muster 600000', '2000-01-01');
INSERT INTO buildings_immo (id, name, building_type_code, valid_from) VALUES (600010, 'Haus 600000', 'apartment_building', '2000-01-01');
INSERT INTO billing_groups_immo (id, code, name, billing_group_type_code, owner_id, valid_from) VALUES (600030, 'V1-600000', 'Kreis 600000', 'building', 600001, '2000-01-01');
INSERT INTO billing_group_members_immo (billing_group_id, building_id, valid_from) VALUES (600030, 600010, '2000-01-01');
INSERT INTO units_immo (id, building_id, name, unit_type_code, valid_from) VALUES (600100, 600010, 'Einheit 1', 'apartment', '2000-01-01');
INSERT INTO unit_metrics_immo (unit_id, metric_type_code, value, valid_from) VALUES (600100, 'living_area', 60, '2000-01-01');
INSERT INTO unit_metrics_immo (unit_id, metric_type_code, value, valid_from, valid_to) VALUES (600100, 'persons', 2, '2000-01-01', NULL);
INSERT INTO parties_immo (id, party_type_code) VALUES (600500, 'natural_person');
INSERT INTO party_names_immo (party_id, name_kind_code, name, valid_from) VALUES (600500, 'legal', 'Mieter 600500', '2000-01-01');
INSERT INTO contracts_immo (id, contract_type_code, owner_id, status_code, valid_from, valid_to, contract_no, due_rule_code, due_day) VALUES (600500, 'lease_residential', 600001, 'active', '2020-01-01', '2024-01-01', 'V1-600500', 'in_advance_first', 1);
INSERT INTO leases_immo (contract_id, usage_class_code) VALUES (600500, 'residential');
INSERT INTO contract_objects_immo (contract_id, unit_id, object_role_code, valid_from, valid_to) VALUES (600500, 600100, 'main', '2020-01-01', '2024-01-01');
INSERT INTO contract_parties_immo (contract_id, party_id, role_type_code, is_primary, valid_from, valid_to) VALUES (600500, 600500, 'tenant', true, '2020-01-01', '2024-01-01');
INSERT INTO contract_items_immo (contract_id, item_type_code, amount, valid_from, settlement_kind_code) VALUES (600500, 'prepayment_operating', 100, '2020-01-01', 'operating_costs');
INSERT INTO parties_immo (id, party_type_code) VALUES (600501, 'natural_person');
INSERT INTO party_names_immo (party_id, name_kind_code, name, valid_from) VALUES (600501, 'legal', 'Mieter 600501', '2000-01-01');
INSERT INTO contracts_immo (id, contract_type_code, owner_id, status_code, valid_from, valid_to, contract_no, due_rule_code, due_day) VALUES (600501, 'lease_residential', 600001, 'active', '2024-01-02', '2024-12-30', 'V1-600501', 'in_advance_first', 1);
INSERT INTO leases_immo (contract_id, usage_class_code) VALUES (600501, 'residential');
INSERT INTO contract_objects_immo (contract_id, unit_id, object_role_code, valid_from, valid_to) VALUES (600501, 600100, 'main', '2024-01-02', '2024-12-30');
INSERT INTO contract_parties_immo (contract_id, party_id, role_type_code, is_primary, valid_from, valid_to) VALUES (600501, 600501, 'tenant', true, '2024-01-02', '2024-12-30');
INSERT INTO contract_items_immo (contract_id, item_type_code, amount, valid_from, settlement_kind_code) VALUES (600501, 'prepayment_operating', 100, '2024-01-02', 'operating_costs');
INSERT INTO parties_immo (id, party_type_code) VALUES (600502, 'natural_person');
INSERT INTO party_names_immo (party_id, name_kind_code, name, valid_from) VALUES (600502, 'legal', 'Mieter 600502', '2000-01-01');
INSERT INTO contracts_immo (id, contract_type_code, owner_id, status_code, valid_from, valid_to, contract_no, due_rule_code, due_day) VALUES (600502, 'lease_residential', 600001, 'active', '2024-12-31', NULL, 'V1-600502', 'in_advance_first', 1);
INSERT INTO leases_immo (contract_id, usage_class_code) VALUES (600502, 'residential');
INSERT INTO contract_objects_immo (contract_id, unit_id, object_role_code, valid_from, valid_to) VALUES (600502, 600100, 'main', '2024-12-31', NULL);
INSERT INTO contract_parties_immo (contract_id, party_id, role_type_code, is_primary, valid_from, valid_to) VALUES (600502, 600502, 'tenant', true, '2024-12-31', NULL);
INSERT INTO contract_items_immo (contract_id, item_type_code, amount, valid_from, settlement_kind_code) VALUES (600502, 'prepayment_operating', 100, '2024-12-31', 'operating_costs');
INSERT INTO units_immo (id, building_id, name, unit_type_code, valid_from) VALUES (600101, 600010, 'Einheit 2', 'apartment', '2000-01-01');
INSERT INTO unit_metrics_immo (unit_id, metric_type_code, value, valid_from) VALUES (600101, 'living_area', 80, '2000-01-01');
INSERT INTO unit_metrics_immo (unit_id, metric_type_code, value, valid_from, valid_to) VALUES (600101, 'persons', 3, '2000-01-01', NULL);
INSERT INTO parties_immo (id, party_type_code) VALUES (600510, 'natural_person');
INSERT INTO party_names_immo (party_id, name_kind_code, name, valid_from) VALUES (600510, 'legal', 'Mieter 600510', '2000-01-01');
INSERT INTO contracts_immo (id, contract_type_code, owner_id, status_code, valid_from, valid_to, contract_no, due_rule_code, due_day) VALUES (600510, 'lease_residential', 600001, 'active', '2020-01-01', NULL, 'V1-600510', 'in_advance_first', 1);
INSERT INTO leases_immo (contract_id, usage_class_code) VALUES (600510, 'residential');
INSERT INTO contract_objects_immo (contract_id, unit_id, object_role_code, valid_from, valid_to) VALUES (600510, 600101, 'main', '2020-01-01', NULL);
INSERT INTO contract_parties_immo (contract_id, party_id, role_type_code, is_primary, valid_from, valid_to) VALUES (600510, 600510, 'tenant', true, '2020-01-01', NULL);
INSERT INTO contract_items_immo (contract_id, item_type_code, amount, valid_from, settlement_kind_code) VALUES (600510, 'prepayment_operating', 100, '2020-01-01', 'operating_costs');
INSERT INTO units_immo (id, building_id, name, unit_type_code, valid_from) VALUES (600102, 600010, 'Einheit 3', 'apartment', '2000-01-01');
INSERT INTO unit_metrics_immo (unit_id, metric_type_code, value, valid_from) VALUES (600102, 'living_area', 45, '2000-01-01');
INSERT INTO unit_metrics_immo (unit_id, metric_type_code, value, valid_from, valid_to) VALUES (600102, 'persons', 2, '2000-01-01', NULL);
INSERT INTO parties_immo (id, party_type_code) VALUES (600520, 'natural_person');
INSERT INTO party_names_immo (party_id, name_kind_code, name, valid_from) VALUES (600520, 'legal', 'Mieter 600520', '2000-01-01');
INSERT INTO contracts_immo (id, contract_type_code, owner_id, status_code, valid_from, valid_to, contract_no, due_rule_code, due_day) VALUES (600520, 'lease_residential', 600001, 'active', '2020-01-01', '2024-02-29', 'V1-600520', 'in_advance_first', 1);
INSERT INTO leases_immo (contract_id, usage_class_code) VALUES (600520, 'residential');
INSERT INTO contract_objects_immo (contract_id, unit_id, object_role_code, valid_from, valid_to) VALUES (600520, 600102, 'main', '2020-01-01', '2024-02-29');
INSERT INTO contract_parties_immo (contract_id, party_id, role_type_code, is_primary, valid_from, valid_to) VALUES (600520, 600520, 'tenant', true, '2020-01-01', '2024-02-29');
INSERT INTO contract_items_immo (contract_id, item_type_code, amount, valid_from, settlement_kind_code) VALUES (600520, 'prepayment_operating', 100, '2020-01-01', 'operating_costs');
INSERT INTO parties_immo (id, party_type_code) VALUES (600521, 'natural_person');
INSERT INTO party_names_immo (party_id, name_kind_code, name, valid_from) VALUES (600521, 'legal', 'Mieter 600521', '2000-01-01');
INSERT INTO contracts_immo (id, contract_type_code, owner_id, status_code, valid_from, valid_to, contract_no, due_rule_code, due_day) VALUES (600521, 'lease_residential', 600001, 'active', '2024-03-01', NULL, 'V1-600521', 'in_advance_first', 1);
INSERT INTO leases_immo (contract_id, usage_class_code) VALUES (600521, 'residential');
INSERT INTO contract_objects_immo (contract_id, unit_id, object_role_code, valid_from, valid_to) VALUES (600521, 600102, 'main', '2024-03-01', NULL);
INSERT INTO contract_parties_immo (contract_id, party_id, role_type_code, is_primary, valid_from, valid_to) VALUES (600521, 600521, 'tenant', true, '2024-03-01', NULL);
INSERT INTO contract_items_immo (contract_id, item_type_code, amount, valid_from, settlement_kind_code) VALUES (600521, 'prepayment_operating', 100, '2024-03-01', 'operating_costs');
DO $v1$ DECLARE v_rule integer; v_p integer; v_pt integer; v_h integer; v_s integer; BEGIN
INSERT INTO alloc_rules_immo (billing_group_id, cost_type_code, name, vacancy_mode_code, valid_from) VALUES (600030, 'property_tax', 'r', 'landlord_bears', '2000-01-01') RETURNING id INTO v_rule;
INSERT INTO alloc_rule_parts_immo (rule_id, sort, share_kind_code, key_type_code, metric_type_code, time_weighted) VALUES (v_rule, 10, 'remainder', 'metric', 'living_area', true);
INSERT INTO cost_items_immo (cost_type_code, billing_group_id, title, period_from, period_to, amount_gross, status_code) VALUES ('property_tax', 600030, 'Kosten property_tax', '2024-01-01', '2024-12-31', 3333.33, 'confirmed');
INSERT INTO alloc_rules_immo (billing_group_id, cost_type_code, name, vacancy_mode_code, valid_from) VALUES (600030, 'waste', 'r', 'landlord_bears', '2000-01-01') RETURNING id INTO v_rule;
INSERT INTO alloc_rule_parts_immo (rule_id, sort, share_kind_code, key_type_code, metric_type_code, time_weighted) VALUES (v_rule, 10, 'remainder', 'metric', 'persons', true);
INSERT INTO cost_items_immo (cost_type_code, billing_group_id, title, period_from, period_to, amount_gross, status_code) VALUES ('waste', 600030, 'Kosten waste', '2024-01-01', '2024-12-31', 777.77, 'confirmed');
INSERT INTO settlements_immo (id, billing_group_id, settlement_kind_code, owner_id, period_from, period_to) VALUES (600040, 600030, 'operating_costs', 600001, '2024-01-01', '2024-12-31');
END $v1$;
SELECT immo_settlement_calculate(600040, '{"as_of":"2027-06-01"}') IS NOT NULL;
DO $v1$ BEGIN PERFORM pg_temp.chk('bk0', 600040, '[["c", 600500, "property_tax", 2.95], ["c", 600500, "waste", 0.61], ["c", 600501, "property_tax", 1075.17], ["c", 600501, "waste", 221.01], ["c", 600502, "property_tax", 2.95], ["c", 600502, "waste", 0.61], ["c", 600510, "property_tax", 1441.45], ["c", 600510, "waste", 333.32], ["c", 600520, "property_tax", 132.92], ["c", 600520, "waste", 36.43], ["c", 600521, "property_tax", 677.89], ["c", 600521, "waste", 185.79]]'::jsonb, 0); END $v1$;
DO $v1$ BEGIN PERFORM pg_temp.chk_sum('bk0', 600040); END $v1$;
DO $v1$ DECLARE a numeric; b numeric; BEGIN SELECT COALESCE(sum(amount), 0) INTO a FROM settlement_lines_immo WHERE settlement_id = 600040; PERFORM immo_settlement_calculate(600040, '{"as_of":"2027-06-01"}'); SELECT COALESCE(sum(amount), 0) INTO b FROM settlement_lines_immo WHERE settlement_id = 600040; IF a <> b THEN RAISE EXCEPTION 'bk0: nicht idempotent % %', a, b; END IF; END $v1$;
DO $v1$ DECLARE e jsonb; BEGIN FOR e IN SELECT value FROM jsonb_array_elements('[[600500, 3.23], [600501, 1193.55], [600502, 3.23], [600510, 1200.0], [600520, 200.0], [600521, 1000.0]]'::jsonb) LOOP IF abs((SELECT prepay_used FROM settlement_tenants_immo WHERE settlement_id = 600040 AND contract_id = (e ->> 0)::integer) - (e ->> 1)::numeric) > 0.01 THEN RAISE EXCEPTION 'bk0: Vorauszahlung Vertrag % falsch', e ->> 0; END IF; END LOOP; END $v1$;
-- Fall bk1
INSERT INTO parties_immo (id, party_type_code) VALUES (601001, 'company');
INSERT INTO party_names_immo (party_id, name_kind_code, name, valid_from) VALUES (601001, 'legal', 'Muster Verwaltung 601000', '2000-01-01');
INSERT INTO owners_immo (id, party_id, short_name, valid_from) VALUES (601001, 601001, 'Muster 601000', '2000-01-01');
INSERT INTO buildings_immo (id, name, building_type_code, valid_from) VALUES (601010, 'Haus 601000', 'apartment_building', '2000-01-01');
INSERT INTO billing_groups_immo (id, code, name, billing_group_type_code, owner_id, valid_from) VALUES (601030, 'V1-601000', 'Kreis 601000', 'building', 601001, '2000-01-01');
INSERT INTO billing_group_members_immo (billing_group_id, building_id, valid_from) VALUES (601030, 601010, '2000-01-01');
INSERT INTO units_immo (id, building_id, name, unit_type_code, valid_from) VALUES (601100, 601010, 'Einheit 1', 'apartment', '2000-01-01');
INSERT INTO unit_metrics_immo (unit_id, metric_type_code, value, valid_from) VALUES (601100, 'living_area', 60, '2000-01-01');
INSERT INTO unit_metrics_immo (unit_id, metric_type_code, value, valid_from, valid_to) VALUES (601100, 'persons', 2, '2000-01-01', NULL);
INSERT INTO parties_immo (id, party_type_code) VALUES (601500, 'natural_person');
INSERT INTO party_names_immo (party_id, name_kind_code, name, valid_from) VALUES (601500, 'legal', 'Mieter 601500', '2000-01-01');
INSERT INTO contracts_immo (id, contract_type_code, owner_id, status_code, valid_from, valid_to, contract_no, due_rule_code, due_day) VALUES (601500, 'lease_residential', 601001, 'active', '2020-01-01', NULL, 'V1-601500', 'in_advance_first', 1);
INSERT INTO leases_immo (contract_id, usage_class_code) VALUES (601500, 'residential');
INSERT INTO contract_objects_immo (contract_id, unit_id, object_role_code, valid_from, valid_to) VALUES (601500, 601100, 'main', '2020-01-01', NULL);
INSERT INTO contract_parties_immo (contract_id, party_id, role_type_code, is_primary, valid_from, valid_to) VALUES (601500, 601500, 'tenant', true, '2020-01-01', NULL);
INSERT INTO contract_items_immo (contract_id, item_type_code, amount, valid_from, settlement_kind_code) VALUES (601500, 'prepayment_operating', 100, '2020-01-01', 'operating_costs');
INSERT INTO units_immo (id, building_id, name, unit_type_code, valid_from) VALUES (601101, 601010, 'Einheit 2', 'apartment', '2000-01-01');
INSERT INTO unit_metrics_immo (unit_id, metric_type_code, value, valid_from) VALUES (601101, 'living_area', 80, '2000-01-01');
INSERT INTO unit_metrics_immo (unit_id, metric_type_code, value, valid_from, valid_to) VALUES (601101, 'persons', 3, '2000-01-01', NULL);
INSERT INTO parties_immo (id, party_type_code) VALUES (601510, 'natural_person');
INSERT INTO party_names_immo (party_id, name_kind_code, name, valid_from) VALUES (601510, 'legal', 'Mieter 601510', '2000-01-01');
INSERT INTO contracts_immo (id, contract_type_code, owner_id, status_code, valid_from, valid_to, contract_no, due_rule_code, due_day) VALUES (601510, 'lease_residential', 601001, 'active', '2020-01-01', NULL, 'V1-601510', 'in_advance_first', 1);
INSERT INTO leases_immo (contract_id, usage_class_code) VALUES (601510, 'residential');
INSERT INTO contract_objects_immo (contract_id, unit_id, object_role_code, valid_from, valid_to) VALUES (601510, 601101, 'main', '2020-01-01', NULL);
INSERT INTO contract_parties_immo (contract_id, party_id, role_type_code, is_primary, valid_from, valid_to) VALUES (601510, 601510, 'tenant', true, '2020-01-01', NULL);
INSERT INTO contract_items_immo (contract_id, item_type_code, amount, valid_from, settlement_kind_code) VALUES (601510, 'prepayment_operating', 100, '2020-01-01', 'operating_costs');
DO $v1$ DECLARE v_rule integer; v_p integer; v_pt integer; v_h integer; v_s integer; BEGIN
INSERT INTO settlements_immo (id, billing_group_id, settlement_kind_code, owner_id, period_from, period_to) VALUES (601040, 601030, 'operating_costs', 601001, '2024-01-01', '2024-12-31');
END $v1$;
SELECT immo_settlement_calculate(601040, '{"as_of":"2027-06-01"}') IS NOT NULL;
DO $v1$ BEGIN PERFORM pg_temp.chk('bk1', 601040, '[]'::jsonb, 0); END $v1$;
DO $v1$ BEGIN PERFORM pg_temp.chk_sum('bk1', 601040); END $v1$;
DO $v1$ DECLARE a numeric; b numeric; BEGIN SELECT COALESCE(sum(amount), 0) INTO a FROM settlement_lines_immo WHERE settlement_id = 601040; PERFORM immo_settlement_calculate(601040, '{"as_of":"2027-06-01"}'); SELECT COALESCE(sum(amount), 0) INTO b FROM settlement_lines_immo WHERE settlement_id = 601040; IF a <> b THEN RAISE EXCEPTION 'bk1: nicht idempotent % %', a, b; END IF; END $v1$;
DO $v1$ DECLARE e jsonb; BEGIN FOR e IN SELECT value FROM jsonb_array_elements('[[601500, 1200.0], [601510, 1200.0]]'::jsonb) LOOP IF abs((SELECT prepay_used FROM settlement_tenants_immo WHERE settlement_id = 601040 AND contract_id = (e ->> 0)::integer) - (e ->> 1)::numeric) > 0.01 THEN RAISE EXCEPTION 'bk1: Vorauszahlung Vertrag % falsch', e ->> 0; END IF; END LOOP; END $v1$;
-- Fall bk2
INSERT INTO parties_immo (id, party_type_code) VALUES (602001, 'company');
INSERT INTO party_names_immo (party_id, name_kind_code, name, valid_from) VALUES (602001, 'legal', 'Muster Verwaltung 602000', '2000-01-01');
INSERT INTO owners_immo (id, party_id, short_name, valid_from) VALUES (602001, 602001, 'Muster 602000', '2000-01-01');
INSERT INTO buildings_immo (id, name, building_type_code, valid_from) VALUES (602010, 'Haus 602000', 'apartment_building', '2000-01-01');
INSERT INTO billing_groups_immo (id, code, name, billing_group_type_code, owner_id, valid_from) VALUES (602030, 'V1-602000', 'Kreis 602000', 'building', 602001, '2000-01-01');
INSERT INTO billing_group_members_immo (billing_group_id, building_id, valid_from) VALUES (602030, 602010, '2000-01-01');
INSERT INTO units_immo (id, building_id, name, unit_type_code, valid_from) VALUES (602100, 602010, 'Einheit 1', 'apartment', '2000-01-01');
INSERT INTO unit_metrics_immo (unit_id, metric_type_code, value, valid_from) VALUES (602100, 'living_area', 60, '2000-01-01');
INSERT INTO unit_metrics_immo (unit_id, metric_type_code, value, valid_from, valid_to) VALUES (602100, 'persons', 2, '2000-01-01', NULL);
INSERT INTO parties_immo (id, party_type_code) VALUES (602500, 'natural_person');
INSERT INTO party_names_immo (party_id, name_kind_code, name, valid_from) VALUES (602500, 'legal', 'Mieter 602500', '2000-01-01');
INSERT INTO contracts_immo (id, contract_type_code, owner_id, status_code, valid_from, valid_to, contract_no, due_rule_code, due_day) VALUES (602500, 'lease_residential', 602001, 'active', '2020-01-01', NULL, 'V1-602500', 'in_advance_first', 1);
INSERT INTO leases_immo (contract_id, usage_class_code) VALUES (602500, 'residential');
INSERT INTO contract_objects_immo (contract_id, unit_id, object_role_code, valid_from, valid_to) VALUES (602500, 602100, 'main', '2020-01-01', NULL);
INSERT INTO contract_parties_immo (contract_id, party_id, role_type_code, is_primary, valid_from, valid_to) VALUES (602500, 602500, 'tenant', true, '2020-01-01', NULL);
INSERT INTO contract_items_immo (contract_id, item_type_code, amount, valid_from, settlement_kind_code) VALUES (602500, 'prepayment_operating', 100, '2020-01-01', 'operating_costs');
INSERT INTO units_immo (id, building_id, name, unit_type_code, valid_from) VALUES (602101, 602010, 'Einheit 2', 'apartment', '2000-01-01');
INSERT INTO unit_metrics_immo (unit_id, metric_type_code, value, valid_from) VALUES (602101, 'living_area', 80, '2000-01-01');
INSERT INTO unit_metrics_immo (unit_id, metric_type_code, value, valid_from, valid_to) VALUES (602101, 'persons', 3, '2000-01-01', NULL);
INSERT INTO parties_immo (id, party_type_code) VALUES (602510, 'natural_person');
INSERT INTO party_names_immo (party_id, name_kind_code, name, valid_from) VALUES (602510, 'legal', 'Mieter 602510', '2000-01-01');
INSERT INTO contracts_immo (id, contract_type_code, owner_id, status_code, valid_from, valid_to, contract_no, due_rule_code, due_day) VALUES (602510, 'lease_residential', 602001, 'active', '2020-01-01', '2024-06-30', 'V1-602510', 'in_advance_first', 1);
INSERT INTO leases_immo (contract_id, usage_class_code) VALUES (602510, 'residential');
INSERT INTO contract_objects_immo (contract_id, unit_id, object_role_code, valid_from, valid_to) VALUES (602510, 602101, 'main', '2020-01-01', '2024-06-30');
INSERT INTO contract_parties_immo (contract_id, party_id, role_type_code, is_primary, valid_from, valid_to) VALUES (602510, 602510, 'tenant', true, '2020-01-01', '2024-06-30');
INSERT INTO contract_items_immo (contract_id, item_type_code, amount, valid_from, settlement_kind_code) VALUES (602510, 'prepayment_operating', 100, '2020-01-01', 'operating_costs');
DO $v1$ DECLARE v_rule integer; v_p integer; v_pt integer; v_h integer; v_s integer; BEGIN
INSERT INTO alloc_rules_immo (billing_group_id, cost_type_code, name, vacancy_mode_code, valid_from) VALUES (602030, 'property_tax', 'r', 'landlord_bears', '2000-01-01') RETURNING id INTO v_rule;
INSERT INTO alloc_rule_parts_immo (rule_id, sort, share_kind_code, key_type_code, metric_type_code, time_weighted) VALUES (v_rule, 10, 'remainder', 'metric', 'living_area', true);
INSERT INTO cost_items_immo (cost_type_code, billing_group_id, title, period_from, period_to, amount_gross, status_code) VALUES ('property_tax', 602030, 'Kosten property_tax', '2024-01-01', '2024-12-31', -250.55, 'confirmed');
INSERT INTO alloc_rules_immo (billing_group_id, cost_type_code, name, vacancy_mode_code, valid_from) VALUES (602030, 'waste', 'r', 'landlord_bears', '2000-01-01') RETURNING id INTO v_rule;
INSERT INTO alloc_rule_parts_immo (rule_id, sort, share_kind_code, key_type_code, metric_type_code, time_weighted) VALUES (v_rule, 10, 'remainder', 'metric', 'persons', true);
INSERT INTO cost_items_immo (cost_type_code, billing_group_id, title, period_from, period_to, amount_gross, status_code) VALUES ('waste', 602030, 'Kosten waste', '2024-01-01', '2024-12-31', 0.00, 'confirmed');
INSERT INTO settlements_immo (id, billing_group_id, settlement_kind_code, owner_id, period_from, period_to) VALUES (602040, 602030, 'operating_costs', 602001, '2024-01-01', '2024-12-31');
END $v1$;
SELECT immo_settlement_calculate(602040, '{"as_of":"2027-06-01"}') IS NOT NULL;
DO $v1$ BEGIN PERFORM pg_temp.chk('bk2', 602040, '[["c", 602500, "property_tax", -107.38], ["c", 602500, "waste", 0.0], ["c", 602510, "property_tax", -71.19], ["c", 602510, "waste", 0.0], ["v", 602101, "property_tax", -71.98], ["v", 602101, "waste", 0.0]]'::jsonb, 0); END $v1$;
DO $v1$ BEGIN PERFORM pg_temp.chk_sum('bk2', 602040); END $v1$;
DO $v1$ DECLARE a numeric; b numeric; BEGIN SELECT COALESCE(sum(amount), 0) INTO a FROM settlement_lines_immo WHERE settlement_id = 602040; PERFORM immo_settlement_calculate(602040, '{"as_of":"2027-06-01"}'); SELECT COALESCE(sum(amount), 0) INTO b FROM settlement_lines_immo WHERE settlement_id = 602040; IF a <> b THEN RAISE EXCEPTION 'bk2: nicht idempotent % %', a, b; END IF; END $v1$;
DO $v1$ DECLARE e jsonb; BEGIN FOR e IN SELECT value FROM jsonb_array_elements('[[602500, 1200.0], [602510, 600.0]]'::jsonb) LOOP IF abs((SELECT prepay_used FROM settlement_tenants_immo WHERE settlement_id = 602040 AND contract_id = (e ->> 0)::integer) - (e ->> 1)::numeric) > 0.01 THEN RAISE EXCEPTION 'bk2: Vorauszahlung Vertrag % falsch', e ->> 0; END IF; END LOOP; END $v1$;
-- Fall bk3
INSERT INTO parties_immo (id, party_type_code) VALUES (603001, 'company');
INSERT INTO party_names_immo (party_id, name_kind_code, name, valid_from) VALUES (603001, 'legal', 'Muster Verwaltung 603000', '2000-01-01');
INSERT INTO owners_immo (id, party_id, short_name, valid_from) VALUES (603001, 603001, 'Muster 603000', '2000-01-01');
INSERT INTO buildings_immo (id, name, building_type_code, valid_from) VALUES (603010, 'Haus 603000', 'apartment_building', '2000-01-01');
INSERT INTO billing_groups_immo (id, code, name, billing_group_type_code, owner_id, valid_from) VALUES (603030, 'V1-603000', 'Kreis 603000', 'building', 603001, '2000-01-01');
INSERT INTO billing_group_members_immo (billing_group_id, building_id, valid_from) VALUES (603030, 603010, '2000-01-01');
INSERT INTO units_immo (id, building_id, name, unit_type_code, valid_from) VALUES (603100, 603010, 'Einheit 1', 'apartment', '2000-01-01');
INSERT INTO unit_metrics_immo (unit_id, metric_type_code, value, valid_from) VALUES (603100, 'living_area', 60, '2000-01-01');
INSERT INTO unit_metrics_immo (unit_id, metric_type_code, value, valid_from, valid_to) VALUES (603100, 'persons', 2, '2000-01-01', NULL);
INSERT INTO parties_immo (id, party_type_code) VALUES (603500, 'natural_person');
INSERT INTO party_names_immo (party_id, name_kind_code, name, valid_from) VALUES (603500, 'legal', 'Mieter 603500', '2000-01-01');
INSERT INTO contracts_immo (id, contract_type_code, owner_id, status_code, valid_from, valid_to, contract_no, due_rule_code, due_day) VALUES (603500, 'lease_residential', 603001, 'active', '2020-01-01', NULL, 'V1-603500', 'in_advance_first', 1);
INSERT INTO leases_immo (contract_id, usage_class_code) VALUES (603500, 'residential');
INSERT INTO contract_objects_immo (contract_id, unit_id, object_role_code, valid_from, valid_to) VALUES (603500, 603100, 'main', '2020-01-01', NULL);
INSERT INTO contract_parties_immo (contract_id, party_id, role_type_code, is_primary, valid_from, valid_to) VALUES (603500, 603500, 'tenant', true, '2020-01-01', NULL);
INSERT INTO contract_items_immo (contract_id, item_type_code, amount, valid_from, settlement_kind_code) VALUES (603500, 'prepayment_operating', 100, '2020-01-01', 'operating_costs');
INSERT INTO units_immo (id, building_id, name, unit_type_code, valid_from) VALUES (603101, 603010, 'Einheit 2', 'apartment', '2000-01-01');
INSERT INTO unit_metrics_immo (unit_id, metric_type_code, value, valid_from) VALUES (603101, 'living_area', 80, '2000-01-01');
INSERT INTO unit_metrics_immo (unit_id, metric_type_code, value, valid_from, valid_to) VALUES (603101, 'persons', 3, '2000-01-01', NULL);
INSERT INTO parties_immo (id, party_type_code) VALUES (603510, 'natural_person');
INSERT INTO party_names_immo (party_id, name_kind_code, name, valid_from) VALUES (603510, 'legal', 'Mieter 603510', '2000-01-01');
INSERT INTO contracts_immo (id, contract_type_code, owner_id, status_code, valid_from, valid_to, contract_no, due_rule_code, due_day) VALUES (603510, 'lease_residential', 603001, 'active', '2020-01-01', '2023-12-31', 'V1-603510', 'in_advance_first', 1);
INSERT INTO leases_immo (contract_id, usage_class_code) VALUES (603510, 'residential');
INSERT INTO contract_objects_immo (contract_id, unit_id, object_role_code, valid_from, valid_to) VALUES (603510, 603101, 'main', '2020-01-01', '2023-12-31');
INSERT INTO contract_parties_immo (contract_id, party_id, role_type_code, is_primary, valid_from, valid_to) VALUES (603510, 603510, 'tenant', true, '2020-01-01', '2023-12-31');
INSERT INTO contract_items_immo (contract_id, item_type_code, amount, valid_from, settlement_kind_code) VALUES (603510, 'prepayment_operating', 100, '2020-01-01', 'operating_costs');
INSERT INTO parties_immo (id, party_type_code) VALUES (603511, 'natural_person');
INSERT INTO party_names_immo (party_id, name_kind_code, name, valid_from) VALUES (603511, 'legal', 'Mieter 603511', '2000-01-01');
INSERT INTO contracts_immo (id, contract_type_code, owner_id, status_code, valid_from, valid_to, contract_no, due_rule_code, due_day) VALUES (603511, 'lease_residential', 603001, 'active', '2024-01-01', NULL, 'V1-603511', 'in_advance_first', 1);
INSERT INTO leases_immo (contract_id, usage_class_code) VALUES (603511, 'residential');
INSERT INTO contract_objects_immo (contract_id, unit_id, object_role_code, valid_from, valid_to) VALUES (603511, 603101, 'main', '2024-01-01', NULL);
INSERT INTO contract_parties_immo (contract_id, party_id, role_type_code, is_primary, valid_from, valid_to) VALUES (603511, 603511, 'tenant', true, '2024-01-01', NULL);
INSERT INTO contract_items_immo (contract_id, item_type_code, amount, valid_from, settlement_kind_code) VALUES (603511, 'prepayment_operating', 100, '2024-01-01', 'operating_costs');
DO $v1$ DECLARE v_rule integer; v_p integer; v_pt integer; v_h integer; v_s integer; BEGIN
INSERT INTO alloc_rules_immo (billing_group_id, cost_type_code, name, vacancy_mode_code, valid_from) VALUES (603030, 'property_tax', 'r', 'landlord_bears', '2000-01-01') RETURNING id INTO v_rule;
INSERT INTO alloc_rule_parts_immo (rule_id, sort, share_kind_code, key_type_code, metric_type_code, time_weighted) VALUES (v_rule, 10, 'remainder', 'metric', 'living_area', true);
INSERT INTO cost_items_immo (cost_type_code, billing_group_id, title, period_from, period_to, amount_gross, status_code) VALUES ('property_tax', 603030, 'Kosten property_tax', '2023-01-01', '2023-12-31', 1000.00, 'confirmed');
INSERT INTO alloc_rules_immo (billing_group_id, cost_type_code, name, vacancy_mode_code, valid_from) VALUES (603030, 'insurance_building', 'r', 'landlord_bears', '2000-01-01') RETURNING id INTO v_rule;
INSERT INTO alloc_rule_parts_immo (rule_id, sort, share_kind_code, key_type_code, time_weighted) VALUES (v_rule, 10, 'remainder', 'equal', true) RETURNING id INTO v_p;
INSERT INTO cost_items_immo (cost_type_code, billing_group_id, title, period_from, period_to, amount_gross, status_code) VALUES ('insurance_building', 603030, 'Kosten insurance_building', '2024-01-01', '2024-12-31', 500.00, 'confirmed');
INSERT INTO settlements_immo (id, billing_group_id, settlement_kind_code, owner_id, period_from, period_to) VALUES (603040, 603030, 'operating_costs', 603001, '2023-07-01', '2024-06-30');
END $v1$;
SELECT immo_settlement_calculate(603040, '{"as_of":"2027-06-01"}') IS NOT NULL;
DO $v1$ BEGIN PERFORM pg_temp.chk('bk3', 603040, '[["c", 603500, "insurance_building", 124.31], ["c", 603500, "property_tax", 216.05], ["c", 603510, "insurance_building", 62.5], ["c", 603510, "property_tax", 144.82], ["c", 603511, "insurance_building", 61.82], ["c", 603511, "property_tax", 143.24]]'::jsonb, 0); END $v1$;
DO $v1$ BEGIN PERFORM pg_temp.chk_sum('bk3', 603040); END $v1$;
DO $v1$ DECLARE a numeric; b numeric; BEGIN SELECT COALESCE(sum(amount), 0) INTO a FROM settlement_lines_immo WHERE settlement_id = 603040; PERFORM immo_settlement_calculate(603040, '{"as_of":"2027-06-01"}'); SELECT COALESCE(sum(amount), 0) INTO b FROM settlement_lines_immo WHERE settlement_id = 603040; IF a <> b THEN RAISE EXCEPTION 'bk3: nicht idempotent % %', a, b; END IF; END $v1$;
DO $v1$ DECLARE e jsonb; BEGIN FOR e IN SELECT value FROM jsonb_array_elements('[[603500, 1200.0], [603510, 600.0], [603511, 600.0]]'::jsonb) LOOP IF abs((SELECT prepay_used FROM settlement_tenants_immo WHERE settlement_id = 603040 AND contract_id = (e ->> 0)::integer) - (e ->> 1)::numeric) > 0.01 THEN RAISE EXCEPTION 'bk3: Vorauszahlung Vertrag % falsch', e ->> 0; END IF; END LOOP; END $v1$;
-- Fall bk4
INSERT INTO parties_immo (id, party_type_code) VALUES (604001, 'company');
INSERT INTO party_names_immo (party_id, name_kind_code, name, valid_from) VALUES (604001, 'legal', 'Muster Verwaltung 604000', '2000-01-01');
INSERT INTO owners_immo (id, party_id, short_name, valid_from) VALUES (604001, 604001, 'Muster 604000', '2000-01-01');
INSERT INTO buildings_immo (id, name, building_type_code, valid_from) VALUES (604010, 'Haus 604000', 'apartment_building', '2000-01-01');
INSERT INTO billing_groups_immo (id, code, name, billing_group_type_code, owner_id, valid_from) VALUES (604030, 'V1-604000', 'Kreis 604000', 'building', 604001, '2000-01-01');
INSERT INTO billing_group_members_immo (billing_group_id, building_id, valid_from) VALUES (604030, 604010, '2000-01-01');
INSERT INTO units_immo (id, building_id, name, unit_type_code, valid_from) VALUES (604100, 604010, 'Einheit 1', 'apartment', '2000-01-01');
INSERT INTO unit_metrics_immo (unit_id, metric_type_code, value, valid_from) VALUES (604100, 'living_area', 60, '2000-01-01');
INSERT INTO unit_metrics_immo (unit_id, metric_type_code, value, valid_from, valid_to) VALUES (604100, 'persons', 2, '2000-01-01', NULL);
INSERT INTO units_immo (id, building_id, name, unit_type_code, valid_from) VALUES (604101, 604010, 'Einheit 2', 'apartment', '2000-01-01');
INSERT INTO unit_metrics_immo (unit_id, metric_type_code, value, valid_from) VALUES (604101, 'living_area', 80, '2000-01-01');
INSERT INTO unit_metrics_immo (unit_id, metric_type_code, value, valid_from, valid_to) VALUES (604101, 'persons', 3, '2000-01-01', NULL);
INSERT INTO parties_immo (id, party_type_code) VALUES (604510, 'natural_person');
INSERT INTO party_names_immo (party_id, name_kind_code, name, valid_from) VALUES (604510, 'legal', 'Mieter 604510', '2000-01-01');
INSERT INTO contracts_immo (id, contract_type_code, owner_id, status_code, valid_from, valid_to, contract_no, due_rule_code, due_day) VALUES (604510, 'lease_residential', 604001, 'active', '2020-01-01', NULL, 'V1-604510', 'in_advance_first', 1);
INSERT INTO leases_immo (contract_id, usage_class_code) VALUES (604510, 'residential');
INSERT INTO contract_objects_immo (contract_id, unit_id, object_role_code, valid_from, valid_to) VALUES (604510, 604101, 'main', '2020-01-01', NULL);
INSERT INTO contract_parties_immo (contract_id, party_id, role_type_code, is_primary, valid_from, valid_to) VALUES (604510, 604510, 'tenant', true, '2020-01-01', NULL);
INSERT INTO contract_items_immo (contract_id, item_type_code, amount, valid_from, settlement_kind_code) VALUES (604510, 'prepayment_operating', 100, '2020-01-01', 'operating_costs');
INSERT INTO units_immo (id, building_id, name, unit_type_code, valid_from) VALUES (604102, 604010, 'Einheit 3', 'apartment', '2000-01-01');
INSERT INTO unit_metrics_immo (unit_id, metric_type_code, value, valid_from) VALUES (604102, 'living_area', 45, '2000-01-01');
INSERT INTO unit_metrics_immo (unit_id, metric_type_code, value, valid_from, valid_to) VALUES (604102, 'persons', 2, '2000-01-01', NULL);
DO $v1$ DECLARE v_rule integer; v_p integer; v_pt integer; v_h integer; v_s integer; BEGIN
INSERT INTO alloc_rules_immo (billing_group_id, cost_type_code, name, vacancy_mode_code, valid_from) VALUES (604030, 'property_tax', 'r', 'landlord_bears', '2000-01-01') RETURNING id INTO v_rule;
INSERT INTO alloc_rule_parts_immo (rule_id, sort, share_kind_code, key_type_code, metric_type_code, time_weighted) VALUES (v_rule, 10, 'remainder', 'metric', 'living_area', true);
INSERT INTO cost_items_immo (cost_type_code, billing_group_id, title, period_from, period_to, amount_gross, status_code) VALUES ('property_tax', 604030, 'Kosten property_tax', '2024-01-01', '2024-12-31', 900.00, 'confirmed');
INSERT INTO alloc_rules_immo (billing_group_id, cost_type_code, name, vacancy_mode_code, valid_from) VALUES (604030, 'insurance_building', 'r', 'landlord_bears', '2000-01-01') RETURNING id INTO v_rule;
INSERT INTO alloc_rule_parts_immo (rule_id, sort, share_kind_code, key_type_code, time_weighted) VALUES (v_rule, 10, 'remainder', 'equal', true) RETURNING id INTO v_p;
INSERT INTO cost_items_immo (cost_type_code, billing_group_id, title, period_from, period_to, amount_gross, status_code) VALUES ('insurance_building', 604030, 'Kosten insurance_building', '2024-01-01', '2024-12-31', 100.00, 'confirmed');
INSERT INTO settlements_immo (id, billing_group_id, settlement_kind_code, owner_id, period_from, period_to) VALUES (604040, 604030, 'operating_costs', 604001, '2024-01-01', '2024-12-31');
END $v1$;
SELECT immo_settlement_calculate(604040, '{"as_of":"2027-06-01"}') IS NOT NULL;
DO $v1$ BEGIN PERFORM pg_temp.chk('bk4', 604040, '[["c", 604510, "insurance_building", 33.33], ["c", 604510, "property_tax", 389.19], ["v", 604100, "insurance_building", 33.34], ["v", 604100, "property_tax", 291.89], ["v", 604102, "insurance_building", 33.33], ["v", 604102, "property_tax", 218.92]]'::jsonb, 0); END $v1$;
DO $v1$ BEGIN PERFORM pg_temp.chk_sum('bk4', 604040); END $v1$;
DO $v1$ DECLARE a numeric; b numeric; BEGIN SELECT COALESCE(sum(amount), 0) INTO a FROM settlement_lines_immo WHERE settlement_id = 604040; PERFORM immo_settlement_calculate(604040, '{"as_of":"2027-06-01"}'); SELECT COALESCE(sum(amount), 0) INTO b FROM settlement_lines_immo WHERE settlement_id = 604040; IF a <> b THEN RAISE EXCEPTION 'bk4: nicht idempotent % %', a, b; END IF; END $v1$;
DO $v1$ DECLARE e jsonb; BEGIN FOR e IN SELECT value FROM jsonb_array_elements('[[604510, 1200.0]]'::jsonb) LOOP IF abs((SELECT prepay_used FROM settlement_tenants_immo WHERE settlement_id = 604040 AND contract_id = (e ->> 0)::integer) - (e ->> 1)::numeric) > 0.01 THEN RAISE EXCEPTION 'bk4: Vorauszahlung Vertrag % falsch', e ->> 0; END IF; END LOOP; END $v1$;
-- Fall bk6
INSERT INTO parties_immo (id, party_type_code) VALUES (606001, 'company');
INSERT INTO party_names_immo (party_id, name_kind_code, name, valid_from) VALUES (606001, 'legal', 'Muster Verwaltung 606000', '2000-01-01');
INSERT INTO owners_immo (id, party_id, short_name, valid_from) VALUES (606001, 606001, 'Muster 606000', '2000-01-01');
INSERT INTO buildings_immo (id, name, building_type_code, valid_from) VALUES (606010, 'Haus 606000', 'apartment_building', '2000-01-01');
INSERT INTO billing_groups_immo (id, code, name, billing_group_type_code, owner_id, valid_from) VALUES (606030, 'V1-606000', 'Kreis 606000', 'building', 606001, '2000-01-01');
INSERT INTO billing_group_members_immo (billing_group_id, building_id, valid_from) VALUES (606030, 606010, '2000-01-01');
INSERT INTO units_immo (id, building_id, name, unit_type_code, valid_from) VALUES (606100, 606010, 'Einheit 1', 'apartment', '2000-01-01');
INSERT INTO unit_metrics_immo (unit_id, metric_type_code, value, valid_from) VALUES (606100, 'living_area', 60, '2000-01-01');
INSERT INTO unit_metrics_immo (unit_id, metric_type_code, value, valid_from, valid_to) VALUES (606100, 'persons', 2, '2000-01-01', NULL);
INSERT INTO parties_immo (id, party_type_code) VALUES (606500, 'natural_person');
INSERT INTO party_names_immo (party_id, name_kind_code, name, valid_from) VALUES (606500, 'legal', 'Mieter 606500', '2000-01-01');
INSERT INTO contracts_immo (id, contract_type_code, owner_id, status_code, valid_from, valid_to, contract_no, due_rule_code, due_day) VALUES (606500, 'lease_residential', 606001, 'active', '2020-01-01', NULL, 'V1-606500', 'in_advance_first', 1);
INSERT INTO leases_immo (contract_id, usage_class_code) VALUES (606500, 'residential');
INSERT INTO contract_objects_immo (contract_id, unit_id, object_role_code, valid_from, valid_to) VALUES (606500, 606100, 'main', '2020-01-01', NULL);
INSERT INTO contract_parties_immo (contract_id, party_id, role_type_code, is_primary, valid_from, valid_to) VALUES (606500, 606500, 'tenant', true, '2020-01-01', NULL);
INSERT INTO contract_items_immo (contract_id, item_type_code, amount, valid_from, settlement_kind_code) VALUES (606500, 'prepayment_operating', 100, '2020-01-01', 'operating_costs');
INSERT INTO units_immo (id, building_id, name, unit_type_code, valid_from) VALUES (606101, 606010, 'Einheit 2', 'apartment', '2000-01-01');
INSERT INTO unit_metrics_immo (unit_id, metric_type_code, value, valid_from) VALUES (606101, 'living_area', 80, '2000-01-01');
INSERT INTO unit_metrics_immo (unit_id, metric_type_code, value, valid_from, valid_to) VALUES (606101, 'persons', 3, '2000-01-01', NULL);
INSERT INTO parties_immo (id, party_type_code) VALUES (606510, 'natural_person');
INSERT INTO party_names_immo (party_id, name_kind_code, name, valid_from) VALUES (606510, 'legal', 'Mieter 606510', '2000-01-01');
INSERT INTO contracts_immo (id, contract_type_code, owner_id, status_code, valid_from, valid_to, contract_no, due_rule_code, due_day) VALUES (606510, 'lease_residential', 606001, 'active', '2020-01-01', '2024-11-15', 'V1-606510', 'in_advance_first', 1);
INSERT INTO leases_immo (contract_id, usage_class_code) VALUES (606510, 'residential');
INSERT INTO contract_objects_immo (contract_id, unit_id, object_role_code, valid_from, valid_to) VALUES (606510, 606101, 'main', '2020-01-01', '2024-11-15');
INSERT INTO contract_parties_immo (contract_id, party_id, role_type_code, is_primary, valid_from, valid_to) VALUES (606510, 606510, 'tenant', true, '2020-01-01', '2024-11-15');
INSERT INTO contract_items_immo (contract_id, item_type_code, amount, valid_from, settlement_kind_code) VALUES (606510, 'prepayment_operating', 100, '2020-01-01', 'operating_costs');
INSERT INTO parties_immo (id, party_type_code) VALUES (606511, 'natural_person');
INSERT INTO party_names_immo (party_id, name_kind_code, name, valid_from) VALUES (606511, 'legal', 'Mieter 606511', '2000-01-01');
INSERT INTO contracts_immo (id, contract_type_code, owner_id, status_code, valid_from, valid_to, contract_no, due_rule_code, due_day) VALUES (606511, 'lease_residential', 606001, 'active', '2024-11-16', NULL, 'V1-606511', 'in_advance_first', 1);
INSERT INTO leases_immo (contract_id, usage_class_code) VALUES (606511, 'residential');
INSERT INTO contract_objects_immo (contract_id, unit_id, object_role_code, valid_from, valid_to) VALUES (606511, 606101, 'main', '2024-11-16', NULL);
INSERT INTO contract_parties_immo (contract_id, party_id, role_type_code, is_primary, valid_from, valid_to) VALUES (606511, 606511, 'tenant', true, '2024-11-16', NULL);
INSERT INTO contract_items_immo (contract_id, item_type_code, amount, valid_from, settlement_kind_code) VALUES (606511, 'prepayment_operating', 100, '2024-11-16', 'operating_costs');
INSERT INTO units_immo (id, building_id, name, unit_type_code, valid_from) VALUES (606102, 606010, 'Einheit 3', 'restaurant', '2000-01-01');
INSERT INTO unit_metrics_immo (unit_id, metric_type_code, value, valid_from) VALUES (606102, 'living_area', 45, '2000-01-01');
INSERT INTO unit_metrics_immo (unit_id, metric_type_code, value, valid_from, valid_to) VALUES (606102, 'persons', 2, '2000-01-01', NULL);
INSERT INTO parties_immo (id, party_type_code) VALUES (606520, 'natural_person');
INSERT INTO party_names_immo (party_id, name_kind_code, name, valid_from) VALUES (606520, 'legal', 'Mieter 606520', '2000-01-01');
INSERT INTO contracts_immo (id, contract_type_code, owner_id, status_code, valid_from, valid_to, contract_no, due_rule_code, due_day) VALUES (606520, 'lease_commercial', 606001, 'active', '2020-01-01', NULL, 'V1-606520', 'in_advance_first', 1);
INSERT INTO leases_immo (contract_id, usage_class_code) VALUES (606520, 'commercial');
INSERT INTO contract_objects_immo (contract_id, unit_id, object_role_code, valid_from, valid_to) VALUES (606520, 606102, 'main', '2020-01-01', NULL);
INSERT INTO contract_parties_immo (contract_id, party_id, role_type_code, is_primary, valid_from, valid_to) VALUES (606520, 606520, 'tenant', true, '2020-01-01', NULL);
INSERT INTO contract_items_immo (contract_id, item_type_code, amount, valid_from, settlement_kind_code) VALUES (606520, 'prepayment_operating', 100, '2020-01-01', 'operating_costs');
DO $v1$ DECLARE v_rule integer; v_p integer; v_pt integer; v_h integer; v_s integer; BEGIN
INSERT INTO alloc_rules_immo (billing_group_id, cost_type_code, name, vacancy_mode_code, valid_from) VALUES (606030, 'insurance_building', 'r', 'landlord_bears', '2000-01-01') RETURNING id INTO v_rule;
INSERT INTO alloc_rule_parts_immo (rule_id, sort, share_kind_code, key_type_code, time_weighted) VALUES (v_rule, 10, 'remainder', 'equal', true) RETURNING id INTO v_p;
INSERT INTO alloc_rule_part_scopes_immo (part_id, unit_id, is_included, factor, valid_from) VALUES (v_p, 606102, true, 2, '2000-01-01');
INSERT INTO cost_items_immo (cost_type_code, billing_group_id, title, period_from, period_to, amount_gross, status_code) VALUES ('insurance_building', 606030, 'Kosten insurance_building', '2024-11-01', '2024-12-31', 333.33, 'confirmed');
INSERT INTO alloc_rules_immo (billing_group_id, cost_type_code, name, vacancy_mode_code, valid_from) VALUES (606030, 'property_tax', 'r', 'landlord_bears', '2000-01-01') RETURNING id INTO v_rule;
INSERT INTO alloc_rule_parts_immo (rule_id, sort, share_kind_code, key_type_code, metric_type_code, time_weighted) VALUES (v_rule, 10, 'remainder', 'metric', 'living_area', true);
INSERT INTO cost_items_immo (cost_type_code, billing_group_id, title, period_from, period_to, amount_gross, status_code) VALUES ('property_tax', 606030, 'Kosten property_tax', '2024-11-01', '2024-12-31', 100.01, 'confirmed');
INSERT INTO settlements_immo (id, billing_group_id, settlement_kind_code, owner_id, period_from, period_to) VALUES (606040, 606030, 'operating_costs', 606001, '2024-11-01', '2024-12-31');
END $v1$;
SELECT immo_settlement_calculate(606040, '{"as_of":"2027-06-01"}') IS NOT NULL;
DO $v1$ BEGIN PERFORM pg_temp.chk('bk6', 606040, '[["c", 606500, "insurance_building", 83.33], ["c", 606500, "property_tax", 32.44], ["c", 606510, "insurance_building", 20.49], ["c", 606510, "property_tax", 10.63], ["c", 606511, "insurance_building", 62.84], ["c", 606511, "property_tax", 32.61], ["c", 606520, "insurance_building", 166.67], ["c", 606520, "property_tax", 24.33]]'::jsonb, 0); END $v1$;
DO $v1$ BEGIN PERFORM pg_temp.chk_sum('bk6', 606040); END $v1$;
DO $v1$ DECLARE a numeric; b numeric; BEGIN SELECT COALESCE(sum(amount), 0) INTO a FROM settlement_lines_immo WHERE settlement_id = 606040; PERFORM immo_settlement_calculate(606040, '{"as_of":"2027-06-01"}'); SELECT COALESCE(sum(amount), 0) INTO b FROM settlement_lines_immo WHERE settlement_id = 606040; IF a <> b THEN RAISE EXCEPTION 'bk6: nicht idempotent % %', a, b; END IF; END $v1$;
DO $v1$ DECLARE e jsonb; BEGIN FOR e IN SELECT value FROM jsonb_array_elements('[[606500, 200.0], [606510, 50.0], [606511, 150.0], [606520, 200.0]]'::jsonb) LOOP IF abs((SELECT prepay_used FROM settlement_tenants_immo WHERE settlement_id = 606040 AND contract_id = (e ->> 0)::integer) - (e ->> 1)::numeric) > 0.01 THEN RAISE EXCEPTION 'bk6: Vorauszahlung Vertrag % falsch', e ->> 0; END IF; END LOOP; END $v1$;
DO $v1$ BEGIN RAISE NOTICE 'OK 200-v1-randfaelle'; END $v1$;
ROLLBACK;
