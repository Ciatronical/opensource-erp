-- 247-s6-co2-kleinhaus.sql: CO2-Kostenaufteilung (s6): Wohngebäude mit höchstens zwei Wohnungen, eine vom Eigentümer bewohnt (§ 7 Abs. 2 CO2KostAufG): keine Aufteilung nach
-- Stufen, Grenze aus dem Rechtsparameter. Neutrale Daten.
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
 DECLARE v_s integer; v_r jsonb; v_item integer;
BEGIN
    INSERT INTO parties_immo (id, party_type_code) VALUES (9670, 'company'), (9671, 'natural_person'), (9672, 'natural_person');
    INSERT INTO party_names_immo (party_id, name_kind_code, name, valid_from) VALUES (9670, 'legal', 'Muster Verwaltung 9670', '2000-01-01'), (9671, 'legal', 'Mieter A', '2000-01-01'), (9672, 'legal', 'Mieter B', '2000-01-01');
    INSERT INTO owners_immo (id, party_id, short_name, valid_from) VALUES (9670, 9670, 'Muster 9670', '2000-01-01');
    INSERT INTO buildings_immo (id, name, building_type_code, valid_from) VALUES (96700, 'Haus 9670', 'apartment_building', '2000-01-01');
    INSERT INTO billing_groups_immo (id, code, name, billing_group_type_code, owner_id, valid_from) VALUES (96703, 'S6-9670', 'Kreis 9670', 'building', 9670, '2000-01-01');
    INSERT INTO billing_group_members_immo (billing_group_id, building_id, valid_from) VALUES (96703, 96700, '2000-01-01');
    INSERT INTO units_immo (id, building_id, name, unit_type_code, valid_from) VALUES (967001, 96700, 'Wohnung 1', 'apartment', '2000-01-01'), (967002, 96700, 'Wohnung 2', 'apartment', '2000-01-01');
    INSERT INTO unit_metrics_immo (metric_type_code, unit_id, value, valid_from) VALUES ('living_area', 967001, 80, '2000-01-01'), ('living_area', 967002, 60, '2000-01-01');
    INSERT INTO contracts_immo (id, contract_type_code, owner_id, status_code, valid_from, contract_no, due_rule_code, due_day) VALUES (967031, 'lease_residential', 9670, 'active', '2020-01-01', 'S6-9670-1', 'in_advance_first', 1);
    INSERT INTO leases_immo (contract_id, usage_class_code) VALUES (967031, 'residential');
    INSERT INTO contract_objects_immo (contract_id, unit_id, object_role_code, valid_from) VALUES (967031, 967001, 'main', '2020-01-01');
    INSERT INTO contract_parties_immo (contract_id, party_id, role_type_code, is_primary, valid_from) VALUES (967031, 9671, 'tenant', true, '2020-01-01');
    INSERT INTO occupancies_immo (unit_id, occupancy_status_code, valid_from) VALUES (967002, 'owner_use', '2020-01-01');
    INSERT INTO cost_items_immo (cost_type_code, billing_group_id, title, period_from, period_to, amount_gross, co2_kg, status_code)
        VALUES ('co2_levy', 96703, 'CO2-Kosten 2024', '2024-01-01', '2024-12-31', 1000.00, 5000, 'confirmed') RETURNING id INTO v_item;
    INSERT INTO settlements_immo (id, billing_group_id, settlement_kind_code, owner_id, period_from, period_to) VALUES (96704, 96703, 'operating_costs', 9670, '2024-01-01', '2024-12-31') RETURNING id INTO v_s;
    -- Wohngebäude mit zwei Wohnungen, eine vom Eigentümer bewohnt: keine Aufteilung nach Stufen (§ 7 Abs. 2); die Eigennutzung trägt ihren Teil als Vermieterseite
    v_r := immo_settlement_calculate(v_s, '{"as_of":"2025-03-01"}');
    IF (SELECT not_split_reason FROM settlement_co2_immo WHERE settlement_id = v_s) <> 'small_house' OR NOT EXISTS (SELECT 1 FROM settlement_calc_findings_immo WHERE settlement_id = v_s AND rule_code = 'CO2-SMALL-HOUSE') THEN
        RAISE EXCEPTION 'Kleinhausregel: %', (SELECT to_jsonb(c) FROM settlement_co2_immo c WHERE settlement_id = v_s);
    END IF;
    PERFORM pg_temp.eq('Mieter', (SELECT total_costs FROM settlement_tenants_immo WHERE settlement_id = v_s AND contract_id = 967031), 571.43);
    PERFORM pg_temp.eq('Eigennutzung', (SELECT total_costs FROM settlement_tenants_immo WHERE settlement_id = v_s AND recipient_kind_code = 'owner_use'), 428.57);
    PERFORM pg_temp.eq('Vermieterseite', (SELECT landlord_total FROM settlement_cost_totals_immo WHERE settlement_id = v_s AND cost_type_code = 'co2_levy'), 428.57);
    PERFORM pg_temp.eq('Summe', (SELECT sum(amount) FROM settlement_lines_immo WHERE settlement_id = v_s AND cost_type_code = 'co2_levy'), 1000.00);
    IF EXISTS (SELECT 1 FROM settlement_calc_findings_immo WHERE settlement_id = v_s AND rule_code IN ('CO2-CUT-RIGHT', 'CO2-NOT-SPLIT')) THEN RAISE EXCEPTION 'Kleinhaus: kein Kürzungsrecht'; END IF;
    -- Grenze aus dem Rechtsparameter: ab drei Wohnungen gilt die Regel nicht mehr
    INSERT INTO units_immo (id, building_id, name, unit_type_code, valid_from) VALUES (967003, 96700, 'Wohnung 3', 'apartment', '2000-01-01');
    INSERT INTO unit_metrics_immo (metric_type_code, unit_id, value, valid_from) VALUES ('living_area', 967003, 60, '2000-01-01');
    v_r := immo_settlement_calculate(v_s, '{"as_of":"2025-03-01"}');
    IF (SELECT is_split FROM settlement_co2_immo WHERE settlement_id = v_s) IS NOT TRUE THEN RAISE EXCEPTION 'drei Wohnungen: Stufenmodell'; END IF;
    RAISE NOTICE 'OK 247-s6-co2-kleinhaus';
END
$$;
ROLLBACK;
