-- 216-s1-laufzeit-zehn-einheiten.sql: Abrechnungsgerüst (s1), Laufzeit und Summenprobe: 10 Einheiten, 2 Mieterwechsel, 7 Kostenarten, Summe der Zeilen gleich Kosten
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
 DECLARE v_s integer; v_r jsonb; v_rule integer; v_t0 timestamptz; v_ms numeric; i integer; v_unit integer; v_con integer;
BEGIN
    INSERT INTO parties_immo (id, party_type_code) VALUES (9461, 'company'), (9462, 'natural_person'), (9463, 'natural_person'), (9464, 'company');
    INSERT INTO party_names_immo (party_id, name_kind_code, name, valid_from) VALUES (9461, 'legal', 'Muster Verwaltung S1', '2000-01-01'), (9462, 'legal', 'Mieter Anton', '2000-01-01'),
        (9463, 'legal', 'Mieterin Berta', '2000-01-01'), (9464, 'legal', 'Muster Gastro GmbH', '2000-01-01');
    INSERT INTO owners_immo (id, party_id, short_name, valid_from) VALUES (9461, 9461, 'Muster S1', '2000-01-01');
    INSERT INTO buildings_immo (id, name, building_type_code, valid_from) VALUES (94610, 'Haus 216', 'apartment_building', '2000-01-01');
    INSERT INTO billing_groups_immo (id, code, name, billing_group_type_code, owner_id, valid_from) VALUES (94630, 'S1-216', 'Kreis 216', 'building', 9461, '2000-01-01');
    INSERT INTO billing_group_members_immo (billing_group_id, building_id, valid_from) VALUES (94630, 94610, '2000-01-01');
    FOR i IN 1..10 LOOP
        v_unit := 94600 + i; v_con := 94650 + i;
        INSERT INTO units_immo (id, building_id, name, unit_type_code, valid_from) VALUES (v_unit, 94610, 'E' || i, 'apartment', '2000-01-01');
        INSERT INTO unit_metrics_immo (unit_id, metric_type_code, value, valid_from) VALUES (v_unit, 'living_area', 40 + i * 5, '2000-01-01'), (v_unit, 'persons', 1 + i % 3, '2000-01-01');
        INSERT INTO contracts_immo (id, contract_type_code, owner_id, status_code, valid_from, valid_to, contract_no, due_rule_code, due_day)
            VALUES (v_con, 'lease_residential', 9461, 'active', '2020-01-01', CASE WHEN i IN (3, 7) THEN DATE '2024-08-31' END, 'S1-216-' || i, 'in_advance_first', 1);
        INSERT INTO leases_immo (contract_id, usage_class_code) VALUES (v_con, 'residential');
        INSERT INTO contract_objects_immo (contract_id, unit_id, object_role_code, valid_from, valid_to) VALUES (v_con, v_unit, 'main', '2020-01-01', CASE WHEN i IN (3, 7) THEN DATE '2024-08-31' END);
        INSERT INTO contract_parties_immo (contract_id, party_id, role_type_code, is_primary, valid_from) VALUES (v_con, 9462, 'tenant', true, '2020-01-01');
        INSERT INTO contract_items_immo (contract_id, item_type_code, amount, valid_from, settlement_kind_code) VALUES (v_con, 'prepayment_operating', 80, '2020-01-01', 'operating_costs');
    END LOOP;
    -- Folgemieter in zwei Wohnungen zum 01.09.2024
    FOR i IN SELECT unnest(ARRAY[3, 7]) LOOP
        v_unit := 94600 + i; v_con := 94670 + i;
        INSERT INTO contracts_immo (id, contract_type_code, owner_id, status_code, valid_from, contract_no, due_rule_code, due_day) VALUES (v_con, 'lease_residential', 9461, 'active', '2024-09-01', 'S1-216-N' || i, 'in_advance_first', 1);
        INSERT INTO leases_immo (contract_id, usage_class_code) VALUES (v_con, 'residential');
        INSERT INTO contract_objects_immo (contract_id, unit_id, object_role_code, valid_from) VALUES (v_con, v_unit, 'main', '2024-09-01');
        INSERT INTO contract_parties_immo (contract_id, party_id, role_type_code, is_primary, valid_from) VALUES (v_con, 9463, 'tenant', true, '2024-09-01');
    END LOOP;
    -- sieben Kostenarten mit Regeln nach Fläche, Personen, Einheiten
    FOR i IN 1..7 LOOP
        INSERT INTO alloc_rules_immo (billing_group_id, cost_type_code, name, valid_from) VALUES (94630, (ARRAY['property_tax', 'waste', 'garden', 'insurance_building', 'insurance_liability', 'building_cleaning', 'chimney_sweep'])[i], 'Regel ' || i, '2000-01-01') RETURNING id INTO v_rule;
        INSERT INTO alloc_rule_parts_immo (rule_id, sort, share_kind_code, key_type_code, metric_type_code, time_weighted)
            VALUES (v_rule, 10, 'remainder', CASE WHEN i = 6 THEN 'equal' ELSE 'metric' END, CASE WHEN i = 2 THEN 'persons' WHEN i = 6 THEN NULL ELSE 'living_area' END, i % 2 = 1);
        INSERT INTO cost_items_immo (cost_type_code, billing_group_id, title, period_from, period_to, amount_gross, status_code)
            VALUES ((ARRAY['property_tax', 'waste', 'garden', 'insurance_building', 'insurance_liability', 'building_cleaning', 'chimney_sweep'])[i], 94630, 'Kosten ' || i, '2024-01-01', '2024-12-31', 1000 + i * 111.11, 'confirmed');
    END LOOP;
    INSERT INTO settlements_immo (id, billing_group_id, settlement_kind_code, owner_id, period_from, period_to) VALUES (94640, 94630, 'operating_costs', 9461, '2024-01-01', '2024-12-31') RETURNING id INTO v_s;
    v_t0 := clock_timestamp();
    v_r := immo_settlement_calculate(v_s, '{"as_of":"2025-03-01"}');
    v_ms := extract(epoch FROM clock_timestamp() - v_t0) * 1000;
    RAISE NOTICE 'Laufzeit 10 Einheiten, 7 Kostenarten: % ms', round(v_ms);
    IF v_ms > 2000 THEN RAISE EXCEPTION 'Laufzeit % ms über 2000 ms', round(v_ms); END IF;
    IF (SELECT count(*) FROM settlement_tenants_immo WHERE settlement_id = v_s) <> 12 THEN RAISE EXCEPTION 'Mieterzeilen: %', (SELECT count(*) FROM settlement_tenants_immo WHERE settlement_id = v_s); END IF;
    -- Summe aller Zeilen gleich Summe der Kosten (Rundungsausgleich)
    PERFORM pg_temp.eq('Summe Zeilen gleich Kosten', (SELECT sum(amount) FROM settlement_lines_immo WHERE settlement_id = v_s), (SELECT sum(gross_total) FROM settlement_cost_totals_immo WHERE settlement_id = v_s));
    IF EXISTS (SELECT 1 FROM settlement_cost_totals_immo c WHERE c.settlement_id = v_s AND abs(COALESCE(c.landlord_total, 0) + COALESCE(c.tenant_total, 0) - c.allocable_total) > 0.004) THEN
        RAISE EXCEPTION 'Mieter- plus Vermieteranteil ungleich Kosten: %', (SELECT jsonb_agg(to_jsonb(c) - 'source_items') FROM settlement_cost_totals_immo c WHERE settlement_id = v_s);
    END IF;
    -- zweiter Lauf, gleiche Summen
    v_r := immo_settlement_calculate(v_s, '{"as_of":"2025-03-01"}');
    PERFORM pg_temp.eq('nach zweitem Lauf', (SELECT sum(amount) FROM settlement_lines_immo WHERE settlement_id = v_s), (SELECT sum(gross_total) FROM settlement_cost_totals_immo WHERE settlement_id = v_s));
    RAISE NOTICE 'OK 216-s1-laufzeit-zehn-einheiten';
END
$$;
ROLLBACK;
