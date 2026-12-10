-- 211-s1-personentage.sql: Abrechnungsgerüst (s1), Personentage mit Personenwechsel im Zeitraum, Rückfall auf den Schlüssel der Kostenart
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
    INSERT INTO parties_immo (id, party_type_code) VALUES (9411, 'company'), (9412, 'natural_person'), (9413, 'natural_person'), (9414, 'company');
    INSERT INTO party_names_immo (party_id, name_kind_code, name, valid_from) VALUES (9411, 'legal', 'Muster Verwaltung S1', '2000-01-01'), (9412, 'legal', 'Mieter Anton', '2000-01-01'),
        (9413, 'legal', 'Mieterin Berta', '2000-01-01'), (9414, 'legal', 'Muster Gastro GmbH', '2000-01-01');
    INSERT INTO owners_immo (id, party_id, short_name, valid_from) VALUES (9411, 9411, 'Muster S1', '2000-01-01');
    INSERT INTO buildings_immo (id, name, building_type_code, valid_from) VALUES (94110, 'Haus 211', 'apartment_building', '2000-01-01');
    INSERT INTO billing_groups_immo (id, code, name, billing_group_type_code, owner_id, valid_from) VALUES (94130, 'S1-211', 'Kreis 211', 'building', 9411, '2000-01-01');
    INSERT INTO billing_group_members_immo (billing_group_id, building_id, valid_from) VALUES (94130, 94110, '2000-01-01');
    INSERT INTO units_immo (id, building_id, name, unit_type_code, valid_from) VALUES (94121, 94110, 'A', 'apartment', '2000-01-01'), (94122, 94110, 'B', 'apartment', '2000-01-01');
    INSERT INTO unit_metrics_immo (unit_id, metric_type_code, value, valid_from, valid_to) VALUES (94121, 'billing_area', 50, '2000-01-01', NULL), (94122, 'billing_area', 50, '2000-01-01', NULL),
        (94121, 'persons', 2, '2000-01-01', NULL), (94122, 'persons', 1, '2000-01-01', '2024-06-30'), (94122, 'persons', 3, '2024-07-01', NULL);
    INSERT INTO contracts_immo (id, contract_type_code, owner_id, status_code, valid_from, contract_no, due_rule_code, due_day) VALUES
        (94131, 'lease_residential', 9411, 'active', '2020-01-01', 'S1-211-1', 'in_advance_first', 1), (94132, 'lease_residential', 9411, 'active', '2020-01-01', 'S1-211-2', 'in_advance_first', 1);
    INSERT INTO leases_immo (contract_id, usage_class_code) VALUES (94131, 'residential'), (94132, 'residential');
    INSERT INTO contract_objects_immo (contract_id, unit_id, object_role_code, valid_from) VALUES (94131, 94121, 'main', '2020-01-01'), (94132, 94122, 'main', '2020-01-01');
    INSERT INTO contract_parties_immo (contract_id, party_id, role_type_code, is_primary, valid_from) VALUES (94131, 9412, 'tenant', true, '2020-01-01'), (94132, 9413, 'tenant', true, '2020-01-01');
    INSERT INTO alloc_rules_immo (billing_group_id, cost_type_code, name, vacancy_mode_code, valid_from) VALUES (94130, 'waste', 'Müll nach Personentagen', 'landlord_bears', '2000-01-01') RETURNING id INTO v_rule;
    INSERT INTO alloc_rule_parts_immo (rule_id, sort, share_kind_code, key_type_code, metric_type_code, time_weighted) VALUES (v_rule, 10, 'remainder', 'metric', 'persons', true);
    INSERT INTO cost_items_immo (cost_type_code, billing_group_id, title, period_from, period_to, amount_gross, status_code) VALUES ('waste', 94130, 'Müll 2024', '2024-01-01', '2024-12-31', 1466.00, 'confirmed');
    INSERT INTO settlements_immo (id, billing_group_id, settlement_kind_code, owner_id, period_from, period_to) VALUES (94140, 94130, 'operating_costs', 9411, '2024-01-01', '2024-12-31') RETURNING id INTO v_s;
    v_r := immo_settlement_calculate(v_s, '{"as_of":"2025-03-01"}');
    -- Personentage: A 2 mal 366 = 732, B 1 mal 182 plus 3 mal 184 = 734, zusammen 1466 bei Kosten 1466,00
    PERFORM pg_temp.eq('A Personentage', (SELECT total_costs FROM settlement_tenants_immo WHERE settlement_id = v_s AND contract_id = 94131), 732.00);
    PERFORM pg_temp.eq('B Personentage mit Personenwechsel', (SELECT total_costs FROM settlement_tenants_immo WHERE settlement_id = v_s AND contract_id = 94132), 734.00);
    IF NOT EXISTS (SELECT 1 FROM settlement_segments_immo WHERE settlement_id = v_s AND segment_from = '2024-07-01') THEN RAISE EXCEPTION 'Segmentgrenze Personenwechsel fehlt'; END IF;
    PERFORM pg_temp.eq('Summe', (SELECT sum(amount) FROM settlement_lines_immo WHERE settlement_id = v_s), 1466.00);
    -- ohne Regel greift die Voreinstellung der Kostenart (Wohnfläche gleich groß: je Hälfte) mit Befund
    DELETE FROM settlement_lines_immo WHERE settlement_id = v_s;
    DELETE FROM alloc_rules_immo WHERE id = v_rule;
    v_r := immo_settlement_calculate(v_s, '{"as_of":"2025-03-01"}');
    PERFORM pg_temp.eq('Voreinstellung der Kostenart', (SELECT total_costs FROM settlement_tenants_immo WHERE settlement_id = v_s AND contract_id = 94131), 733.00);
    IF NOT EXISTS (SELECT 1 FROM settlement_calc_findings_immo WHERE settlement_id = v_s AND rule_code IN ('KEY-FROM-COST-TYPE-DEFAULT', 'KEY-LEGAL-DEFAULT-AREA')) THEN RAISE EXCEPTION 'Befund zur Schlüsselvoreinstellung fehlt'; END IF;
    RAISE NOTICE 'OK 211-s1-personentage';
END
$$;
ROLLBACK;
