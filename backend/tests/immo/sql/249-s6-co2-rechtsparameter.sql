-- 249-s6-co2-rechtsparameter.sql: CO2-Kostenaufteilung (s6): fehlender Rechtsparameter führt zu IMMO_LEGAL_PARAM_MISSING (nichts im Code hinterlegt). Neutrale Daten.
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
    INSERT INTO parties_immo (id, party_type_code) VALUES (9690, 'company'), (9691, 'natural_person'), (9692, 'natural_person');
    INSERT INTO party_names_immo (party_id, name_kind_code, name, valid_from) VALUES (9690, 'legal', 'Muster Verwaltung 9690', '2000-01-01'), (9691, 'legal', 'Mieter A', '2000-01-01'), (9692, 'legal', 'Mieter B', '2000-01-01');
    INSERT INTO owners_immo (id, party_id, short_name, valid_from) VALUES (9690, 9690, 'Muster 9690', '2000-01-01');
    INSERT INTO buildings_immo (id, name, building_type_code, valid_from) VALUES (96900, 'Haus 9690', 'apartment_building', '2000-01-01');
    INSERT INTO billing_groups_immo (id, code, name, billing_group_type_code, owner_id, valid_from) VALUES (96903, 'S6-9690', 'Kreis 9690', 'building', 9690, '2000-01-01');
    INSERT INTO billing_group_members_immo (billing_group_id, building_id, valid_from) VALUES (96903, 96900, '2000-01-01');
    INSERT INTO units_immo (id, building_id, name, unit_type_code, valid_from) VALUES (969001, 96900, 'Wohnung 1', 'apartment', '2000-01-01'), (969002, 96900, 'Wohnung 2', 'apartment', '2000-01-01');
    INSERT INTO unit_metrics_immo (metric_type_code, unit_id, value, valid_from) VALUES ('living_area', 969001, 80, '2000-01-01'), ('living_area', 969002, 60, '2000-01-01');
    INSERT INTO contracts_immo (id, contract_type_code, owner_id, status_code, valid_from, contract_no, due_rule_code, due_day) VALUES (969031, 'lease_residential', 9690, 'active', '2020-01-01', 'S6-9690-1', 'in_advance_first', 1);
    INSERT INTO leases_immo (contract_id, usage_class_code) VALUES (969031, 'residential');
    INSERT INTO contract_objects_immo (contract_id, unit_id, object_role_code, valid_from) VALUES (969031, 969001, 'main', '2020-01-01');
    INSERT INTO contract_parties_immo (contract_id, party_id, role_type_code, is_primary, valid_from) VALUES (969031, 9691, 'tenant', true, '2020-01-01');
    INSERT INTO occupancies_immo (unit_id, occupancy_status_code, valid_from) VALUES (969002, 'owner_use', '2020-01-01');
    INSERT INTO cost_items_immo (cost_type_code, billing_group_id, title, period_from, period_to, amount_gross, co2_kg, status_code)
        VALUES ('co2_levy', 96903, 'CO2-Kosten 2024', '2024-01-01', '2024-12-31', 1000.00, 5000, 'confirmed') RETURNING id INTO v_item;
    INSERT INTO settlements_immo (id, billing_group_id, settlement_kind_code, owner_id, period_from, period_to) VALUES (96904, 96903, 'operating_costs', 9690, '2024-01-01', '2024-12-31') RETURNING id INTO v_s;
    -- fehlender Rechtsparameter: harte Ablehnung statt stiller Annahme (kein Wert im Code)
    DELETE FROM legal_params_immo WHERE param_type_code = 'co2.stage_decimals';
    PERFORM pg_temp.expect_fail('SELECT immo_settlement_calculate(' || v_s || ', ''{"as_of":"2025-03-01"}'')', 'IMMO_LEGAL_PARAM_MISSING');
    RAISE NOTICE 'OK 249-s6-co2-rechtsparameter';
END
$$;
ROLLBACK;
