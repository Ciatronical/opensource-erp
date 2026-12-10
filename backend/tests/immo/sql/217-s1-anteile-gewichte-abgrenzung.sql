-- 217-s1-anteile-gewichte-abgrenzung.sql: Abrechnungsgerüst (s1), Anteile und Gewichte, Leistungszeitraum-Abgrenzung, nicht umlagefähiger Anteil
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
 DECLARE v_s integer; v_r jsonb; v_rule integer;
BEGIN
    INSERT INTO parties_immo (id, party_type_code) VALUES (9471, 'company'), (9472, 'natural_person'), (9473, 'natural_person'), (9474, 'company');
    INSERT INTO party_names_immo (party_id, name_kind_code, name, valid_from) VALUES (9471, 'legal', 'Muster Verwaltung S1', '2000-01-01'), (9472, 'legal', 'Mieter Anton', '2000-01-01'),
        (9473, 'legal', 'Mieterin Berta', '2000-01-01'), (9474, 'legal', 'Muster Gastro GmbH', '2000-01-01');
    INSERT INTO owners_immo (id, party_id, short_name, valid_from) VALUES (9471, 9471, 'Muster S1', '2000-01-01');
    INSERT INTO buildings_immo (id, name, building_type_code, valid_from) VALUES (94710, 'Haus 217', 'apartment_building', '2000-01-01');
    INSERT INTO billing_groups_immo (id, code, name, billing_group_type_code, owner_id, valid_from) VALUES (94730, 'S1-217', 'Kreis 217', 'building', 9471, '2000-01-01');
    INSERT INTO billing_group_members_immo (billing_group_id, building_id, valid_from) VALUES (94730, 94710, '2000-01-01');
    INSERT INTO units_immo (id, building_id, name, unit_type_code, valid_from) VALUES (94721, 94710, 'A', 'apartment', '2000-01-01'), (94722, 94710, 'B', 'apartment', '2000-01-01'), (94723, 94710, 'C', 'apartment', '2000-01-01');
    INSERT INTO contracts_immo (id, contract_type_code, owner_id, status_code, valid_from, contract_no, due_rule_code, due_day) VALUES
        (94731, 'lease_residential', 9471, 'active', '2020-01-01', 'S1-217-1', 'in_advance_first', 1), (94732, 'lease_residential', 9471, 'active', '2020-01-01', 'S1-217-2', 'in_advance_first', 1),
        (94733, 'lease_residential', 9471, 'active', '2020-01-01', 'S1-217-3', 'in_advance_first', 1);
    INSERT INTO leases_immo (contract_id, usage_class_code) SELECT id, 'residential' FROM contracts_immo WHERE id BETWEEN 94731 AND 94733;
    INSERT INTO contract_objects_immo (contract_id, unit_id, object_role_code, valid_from) VALUES (94731, 94721, 'main', '2020-01-01'), (94732, 94722, 'main', '2020-01-01'), (94733, 94723, 'main', '2020-01-01');
    INSERT INTO contract_parties_immo (contract_id, party_id, role_type_code, is_primary, valid_from) VALUES (94731, 9472, 'tenant', true, '2020-01-01'), (94732, 9473, 'tenant', true, '2020-01-01'), (94733, 9472, 'tenant', true, '2020-01-01');
    -- Anteile und Gewichte: 50 Prozent zu gleichen Teilen, Rest nach Gewichten 1 zu 2 zu 3
    INSERT INTO alloc_rules_immo (billing_group_id, cost_type_code, name, valid_from, key_text) VALUES (94730, 'garden', 'Garten: Hälfte gleich, Rest nach Gewichten', '2000-01-01', 'Hälfte zu gleichen Teilen, Rest nach Anteilen 1:2:3') RETURNING id INTO v_rule;
    INSERT INTO alloc_rule_parts_immo (rule_id, sort, share_kind_code, share_value, key_type_code) VALUES (v_rule, 10, 'pct_of_original', 50, 'equal');
    INSERT INTO alloc_rule_parts_immo (rule_id, sort, share_kind_code, key_type_code) VALUES (v_rule, 20, 'remainder', 'fixed_weights');
    INSERT INTO alloc_rule_part_weights_immo (part_id, unit_id, weight, valid_from) SELECT p.id, w.u, w.g, '2000-01-01' FROM alloc_rule_parts_immo p, (VALUES (94721, 1), (94722, 2), (94723, 3)) w(u, g) WHERE p.rule_id = v_rule AND p.key_type_code = 'fixed_weights';
    INSERT INTO cost_items_immo (cost_type_code, billing_group_id, title, period_from, period_to, amount_gross, status_code) VALUES ('garden', 94730, 'Gartenpflege 2024', '2024-01-01', '2024-12-31', 600.00, 'confirmed');
    -- Leistungszeitraum 01.07.2023 bis 30.06.2024 (366 Tage), 182 Tage im Abrechnungsjahr; 20 Prozent nicht umlagefähig
    INSERT INTO alloc_rules_immo (billing_group_id, cost_type_code, name, valid_from) VALUES (94730, 'insurance_building', 'Versicherung gleich', '2000-01-01') RETURNING id INTO v_rule;
    INSERT INTO alloc_rule_parts_immo (rule_id, sort, share_kind_code, key_type_code) VALUES (v_rule, 10, 'remainder', 'equal');
    INSERT INTO cost_items_immo (cost_type_code, billing_group_id, title, period_from, period_to, amount_gross, non_allocable_pct, status_code) VALUES ('insurance_building', 94730, 'Versicherung 07/2023 bis 06/2024', '2023-07-01', '2024-06-30', 1200.00, 20, 'confirmed');
    INSERT INTO settlements_immo (id, billing_group_id, settlement_kind_code, owner_id, period_from, period_to) VALUES (94740, 94730, 'operating_costs', 9471, '2024-01-01', '2024-12-31') RETURNING id INTO v_s;
    v_r := immo_settlement_calculate(v_s, '{"as_of":"2025-03-01"}');
    PERFORM pg_temp.eq('A: 100 plus 50', (SELECT sum(amount) FROM settlement_lines_immo WHERE settlement_id = v_s AND cost_type_code = 'garden' AND unit_id = 94721), 150.00);
    PERFORM pg_temp.eq('B: 100 plus 100', (SELECT sum(amount) FROM settlement_lines_immo WHERE settlement_id = v_s AND cost_type_code = 'garden' AND unit_id = 94722), 200.00);
    PERFORM pg_temp.eq('C: 100 plus 150', (SELECT sum(amount) FROM settlement_lines_immo WHERE settlement_id = v_s AND cost_type_code = 'garden' AND unit_id = 94723), 250.00);
    IF (SELECT key_text FROM settlement_cost_totals_immo WHERE settlement_id = v_s AND cost_type_code = 'garden') NOT LIKE '%Rest nach Anteilen%' THEN RAISE EXCEPTION 'Schlüsseltext fehlt'; END IF;
    -- Abgrenzung: 1200 mal 182/366 = 596,72; davon 20 Prozent nicht umlagefähig: umlagefähig 477,38
    PERFORM pg_temp.eq('Abgrenzung brutto', (SELECT gross_total FROM settlement_cost_totals_immo WHERE settlement_id = v_s AND cost_type_code = 'insurance_building'), 596.72);
    PERFORM pg_temp.eq('nicht umlagefähig', (SELECT non_allocable_total FROM settlement_cost_totals_immo WHERE settlement_id = v_s AND cost_type_code = 'insurance_building'), 119.34);
    PERFORM pg_temp.eq('umlagefähig', (SELECT allocable_total FROM settlement_cost_totals_immo WHERE settlement_id = v_s AND cost_type_code = 'insurance_building'), 477.38);
    PERFORM pg_temp.eq('Summe Versicherung auf Mieter', (SELECT sum(amount) FROM settlement_lines_immo WHERE settlement_id = v_s AND cost_type_code = 'insurance_building'), 477.38);
    PERFORM pg_temp.eq('Vermieteranteil inklusive nicht umlagefähig', (SELECT total_landlord_share FROM settlements_immo WHERE id = v_s), 119.34);
    IF jsonb_array_length((SELECT source_items FROM settlement_cost_totals_immo WHERE settlement_id = v_s AND cost_type_code = 'insurance_building')) <> 1 THEN RAISE EXCEPTION 'Beleg nicht nachweisbar'; END IF;
    RAISE NOTICE 'OK 217-s1-anteile-gewichte-abgrenzung';
END
$$;
ROLLBACK;
