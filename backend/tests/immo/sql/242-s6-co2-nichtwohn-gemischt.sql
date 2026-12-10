-- 242-s6-co2-nichtwohn-gemischt.sql: CO2-Kostenaufteilung (s6): Nichtwohngebäude (hälftig, § 8), gemischt genutztes Gebäude nach überwiegender
-- Nutzung (Grenze aus dem Rechtsparameter, genau 50 Prozent ist nicht überwiegend), verbindliche Festlegung der Nutzungsart am Gebäude. Neutrale Daten.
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
    INSERT INTO parties_immo (id, party_type_code) VALUES (9620, 'company'), (9621, 'natural_person'), (9622, 'natural_person');
    INSERT INTO party_names_immo (party_id, name_kind_code, name, valid_from) VALUES (9620, 'legal', 'Muster Verwaltung 9620', '2000-01-01'), (9621, 'legal', 'Mieter A', '2000-01-01'), (9622, 'legal', 'Mieter B', '2000-01-01');
    INSERT INTO owners_immo (id, party_id, short_name, valid_from) VALUES (9620, 9620, 'Muster 9620', '2000-01-01');
    INSERT INTO buildings_immo (id, name, building_type_code, valid_from) VALUES (96200, 'Haus 9620', 'apartment_building', '2000-01-01');
    INSERT INTO billing_groups_immo (id, code, name, billing_group_type_code, owner_id, valid_from) VALUES (96203, 'S6-9620', 'Kreis 9620', 'building', 9620, '2000-01-01');
    INSERT INTO billing_group_members_immo (billing_group_id, building_id, valid_from) VALUES (96203, 96200, '2000-01-01');
    INSERT INTO units_immo (id, building_id, name, unit_type_code, valid_from) VALUES (962001, 96200, 'Wohnung 1', 'apartment', '2000-01-01'), (962002, 96200, 'Gaststätte', 'restaurant', '2000-01-01');
    INSERT INTO unit_metrics_immo (metric_type_code, unit_id, value, valid_from) VALUES ('living_area', 962001, 50, '2000-01-01'), ('billing_area', 962001, 50, '2000-01-01'), ('living_area', 962002, 200, '2000-01-01'), ('billing_area', 962002, 200, '2000-01-01');
    INSERT INTO contracts_immo (id, contract_type_code, owner_id, status_code, valid_from, contract_no, due_rule_code, due_day) VALUES (962031, 'lease_residential', 9620, 'active', '2020-01-01', 'S6-9620-1', 'in_advance_first', 1), (962032, 'lease_commercial', 9620, 'active', '2020-01-01', 'S6-9620-2', 'in_advance_first', 1);
    INSERT INTO leases_immo (contract_id, usage_class_code) VALUES (962031, 'residential'), (962032, 'commercial');
    INSERT INTO contract_objects_immo (contract_id, unit_id, object_role_code, valid_from) VALUES (962031, 962001, 'main', '2020-01-01'), (962032, 962002, 'main', '2020-01-01');
    INSERT INTO contract_parties_immo (contract_id, party_id, role_type_code, is_primary, valid_from) VALUES (962031, 9621, 'tenant', true, '2020-01-01'), (962032, 9622, 'tenant', true, '2020-01-01');
    INSERT INTO cost_items_immo (cost_type_code, billing_group_id, title, period_from, period_to, amount_gross, co2_kg, status_code)
        VALUES ('co2_levy', 96203, 'CO2-Kosten 2024', '2024-01-01', '2024-12-31', 800.00, 8000, 'confirmed') RETURNING id INTO v_item;
    INSERT INTO settlements_immo (id, billing_group_id, settlement_kind_code, owner_id, period_from, period_to) VALUES (96204, 96203, 'operating_costs', 9620, '2024-01-01', '2024-12-31') RETURNING id INTO v_s;
    -- Wohnanteil 50 von 250 m2 = 20 Prozent: kein Wohngebäude, hälftige Aufteilung (800,00: Vermieter 400,00)
    v_r := immo_settlement_calculate(v_s, '{"as_of":"2025-03-01"}');
    IF (SELECT model_code FROM settlement_co2_immo WHERE settlement_id = v_s) <> 'non_residential_half' OR (SELECT usage_basis_code FROM settlement_co2_immo WHERE settlement_id = v_s) <> 'non_residential' THEN
        RAISE EXCEPTION 'Nichtwohngebäude erwartet: %', (SELECT to_jsonb(c) FROM settlement_co2_immo c WHERE settlement_id = v_s);
    END IF;
    PERFORM pg_temp.eq('Vermieter 50', (SELECT landlord_pct FROM settlement_co2_immo WHERE settlement_id = v_s), 50, 0.0001);
    PERFORM pg_temp.eq('Vermieter 400', (SELECT landlord_amount FROM settlement_co2_immo WHERE settlement_id = v_s), 400.00);
    PERFORM pg_temp.eq('Mieter 400', (SELECT sum(total_costs) FROM settlement_tenants_immo WHERE settlement_id = v_s), 400.00);
    PERFORM pg_temp.eq('Summe Zeilen', (SELECT sum(amount) FROM settlement_lines_immo WHERE settlement_id = v_s AND cost_type_code = 'co2_levy'), 800.00);
    -- Nach Fläche und Tagen 50:200 trägt die Wohnung 80,00 und die Gaststätte 320,00 des Mieteranteils
    PERFORM pg_temp.eq('Wohnung', (SELECT total_costs FROM settlement_tenants_immo WHERE settlement_id = v_s AND contract_id = 962031), 80.00);
    PERFORM pg_temp.eq('Gaststätte', (SELECT total_costs FROM settlement_tenants_immo WHERE settlement_id = v_s AND contract_id = 962032), 320.00);
    IF NOT EXISTS (SELECT 1 FROM settlement_calc_findings_immo WHERE settlement_id = v_s AND rule_code = 'CO2-NON-RESIDENTIAL-HALF') THEN RAISE EXCEPTION 'Befund hälftig fehlt'; END IF;
    IF NOT EXISTS (SELECT 1 FROM settlement_calc_findings_immo WHERE settlement_id = v_s AND rule_code = 'CO2-BASIS-MIXED-USE') THEN RAISE EXCEPTION 'Befund Mischnutzung fehlt'; END IF;
    PERFORM pg_temp.eq('Ausstoß 32', (SELECT kg_per_m2_year FROM settlement_co2_immo WHERE settlement_id = v_s), 32.0, 0.0001);

    -- genau 50 Prozent Wohnanteil ist nicht überwiegend: weiter Nichtwohngebäude
    UPDATE unit_metrics_immo SET value = 200 WHERE unit_id = 962001;
    v_r := immo_settlement_calculate(v_s, '{"as_of":"2025-03-01"}');
    IF (SELECT usage_basis_code FROM settlement_co2_immo WHERE settlement_id = v_s) <> 'non_residential' THEN RAISE EXCEPTION 'genau 50 Prozent'; END IF;
    -- 60 Prozent Wohnanteil (Wohnung 300, Gaststätte 200): Wohngebäude, 8000 kg / 500 m2 = 16,0 kg: Stufe 12 bis 17: 90/10, Vermieter 80,00
    UPDATE unit_metrics_immo SET value = 300 WHERE unit_id = 962001;
    v_r := immo_settlement_calculate(v_s, '{"as_of":"2025-03-01"}');
    IF (SELECT usage_basis_code FROM settlement_co2_immo WHERE settlement_id = v_s) <> 'residential' THEN RAISE EXCEPTION 'überwiegend Wohnen'; END IF;
    PERFORM pg_temp.eq('gemischt Kennzahl', (SELECT kg_per_m2_year FROM settlement_co2_immo WHERE settlement_id = v_s), 16.0, 0.0001);
    PERFORM pg_temp.eq('gemischt Vermieter', (SELECT landlord_amount FROM settlement_co2_immo WHERE settlement_id = v_s), 80.00);
    IF NOT EXISTS (SELECT 1 FROM settlement_calc_findings_immo WHERE settlement_id = v_s AND rule_code = 'CO2-BASIS-MIXED-USE') THEN RAISE EXCEPTION 'Befund Mischnutzung (gemischt)'; END IF;
    -- verbindliche Festlegung am Gebäude: Nichtwohngebäude trotz 60 Prozent Wohnanteil, kein Mischnutzungsbefund mehr
    INSERT INTO building_co2_settings_immo (building_id, usage_basis_code, valid_from, note) VALUES (96200, 'non_residential', '2000-01-01', 'Festlegung nach Klärung') RETURNING id INTO v_set;
    v_r := immo_settlement_calculate(v_s, '{"as_of":"2025-03-01"}');
    IF (SELECT model_code FROM settlement_co2_immo WHERE settlement_id = v_s) <> 'non_residential_half' THEN RAISE EXCEPTION 'Festlegung Nichtwohngebäude'; END IF;
    PERFORM pg_temp.eq('Festlegung Vermieter', (SELECT landlord_amount FROM settlement_co2_immo WHERE settlement_id = v_s), 400.00);
    IF EXISTS (SELECT 1 FROM settlement_calc_findings_immo WHERE settlement_id = v_s AND rule_code = 'CO2-BASIS-MIXED-USE') THEN RAISE EXCEPTION 'kein Mischnutzungsbefund nach Festlegung'; END IF;
    UPDATE building_co2_settings_immo SET usage_basis_code = 'residential' WHERE id = v_set;
    v_r := immo_settlement_calculate(v_s, '{"as_of":"2025-03-01"}');
    IF (SELECT model_code FROM settlement_co2_immo WHERE settlement_id = v_s) <> 'residential_stages' THEN RAISE EXCEPTION 'Festlegung Wohngebäude'; END IF;
    RAISE NOTICE 'OK 242-s6-co2-nichtwohn-gemischt';
END
$$;
ROLLBACK;
