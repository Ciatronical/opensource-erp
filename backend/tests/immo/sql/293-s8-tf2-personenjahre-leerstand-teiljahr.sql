-- 293-s8-tf2-personenjahre-leerstand-teiljahr.sql: Referenzfall TF2 (Personenjahre, Fläche mal Monate, Teiljahr 7 Monate, Leerstand beim Vermieter), Profil replica auf den Cent, danach Profil legal
-- Frei erfundene Bezeichnungen (Wohnung 1 bis 6, Mieter A bis F); Beträge, Flächen und Personenzahlen stammen aus dem Abnahmefall.
\set VERBOSITY terse
BEGIN;
CREATE FUNCTION pg_temp.eq(p_name text, p_is numeric, p_should numeric, p_tol numeric DEFAULT 0.0111) RETURNS void LANGUAGE plpgsql AS $f$
BEGIN
    IF p_is IS NULL OR abs(p_is - p_should) > p_tol THEN RAISE EXCEPTION '% : ist % soll %', p_name, p_is, p_should; END IF;
END
$f$;
CREATE FUNCTION pg_temp.amt(p_s integer, p_contract text, p_cts text[]) RETURNS numeric LANGUAGE sql AS $f$
    SELECT COALESCE(sum(l.amount), 0) FROM settlement_lines_immo l JOIN settlement_tenants_immo t ON t.id = l.settlement_tenant_id JOIN contracts_immo c ON c.id = t.contract_id
     WHERE l.settlement_id = p_s AND c.contract_no = p_contract AND l.cost_type_code = ANY (p_cts) $f$;
CREATE FUNCTION pg_temp.tot(p_s integer, p_contract text) RETURNS numeric LANGUAGE sql AS $f$
    SELECT t.total_costs FROM settlement_tenants_immo t JOIN contracts_immo c ON c.id = t.contract_id WHERE t.settlement_id = p_s AND c.contract_no = p_contract $f$;
DO $$
DECLARE
    v_own integer; v_b integer; v_g integer; v_s integer; v_r jsonb; v_rule integer; v_part integer; v_ct text; w record; v_u integer; v_c integer; v_i integer := 0; v_kaden integer; v_snap numeric;
BEGIN
    INSERT INTO parties_immo (id, party_type_code) VALUES (9501, 'company');
    INSERT INTO party_names_immo (party_id, name_kind_code, name, valid_from) VALUES (9501, 'legal', 'Muster Verwaltung S8', '2000-01-01');
    INSERT INTO owners_immo (id, party_id, short_name, valid_from) VALUES (9501, 9501, 'Muster S8', '2000-01-01') RETURNING id INTO v_own;
    INSERT INTO buildings_immo (id, name, building_type_code, valid_from) VALUES (95010, 'Haus 293', 'apartment_building', '2000-01-01') RETURNING id INTO v_b;
    INSERT INTO billing_groups_immo (id, code, name, billing_group_type_code, owner_id, valid_from) VALUES (95030, 'S8-293', 'Kreis 293', 'building', v_own, '2000-01-01') RETURNING id INTO v_g;
    INSERT INTO billing_group_members_immo (billing_group_id, building_id, valid_from) VALUES (v_g, v_b, '2000-01-01');
    -- Einheiten, Verträge, Kennzahlen: Name, Fläche, Personen, Mietbeginn, Vorauszahlung je Monat
    FOR w IN SELECT * FROM (VALUES ('Wohnung 1', 64.17, 2, DATE '2020-01-01', 190), ('Wohnung 2', 64.02, 1, DATE '2020-01-01', 190), ('Wohnung 3', 63.21, 1, DATE '2020-01-01', 140),
                                   ('Wohnung 4', 65.30, 2, DATE '2020-01-01', 230), ('Wohnung 5', 64.64, 1, DATE '2024-06-01', 230), ('Wohnung 6', 65.66, 3, DATE '2024-06-01', 230)) x(nm, area, pers, vf, pre) LOOP
        v_i := v_i + 1;
        INSERT INTO parties_immo (id, party_type_code) VALUES (9510 + v_i, 'natural_person');
        INSERT INTO party_names_immo (party_id, name_kind_code, name, valid_from) VALUES (9510 + v_i, 'legal', 'Mieter ' || chr(64 + v_i), '2000-01-01');
        INSERT INTO units_immo (id, building_id, name, unit_type_code, valid_from) VALUES (95020 + v_i, v_b, w.nm, 'apartment', '2000-01-01') RETURNING id INTO v_u;
        INSERT INTO unit_metrics_immo (unit_id, metric_type_code, value, valid_from) VALUES (v_u, 'billing_area', w.area, '2000-01-01'), (v_u, 'living_area', w.area, '2000-01-01'), (v_u, 'persons', w.pers, '2000-01-01');
        INSERT INTO contracts_immo (id, contract_type_code, owner_id, status_code, valid_from, contract_no, due_rule_code, due_day) VALUES (95100 + v_i, 'lease_residential', v_own, 'active', w.vf, 'S8-293-' || v_i, 'in_advance_first', 1) RETURNING id INTO v_c;
        INSERT INTO leases_immo (contract_id, usage_class_code) VALUES (v_c, 'residential');
        INSERT INTO contract_objects_immo (contract_id, unit_id, object_role_code, valid_from) VALUES (v_c, v_u, 'main', w.vf);
        INSERT INTO contract_parties_immo (contract_id, party_id, role_type_code, is_primary, valid_from) VALUES (v_c, 9510 + v_i, 'tenant', true, w.vf);
        INSERT INTO contract_items_immo (contract_id, item_type_code, amount, valid_from, settlement_kind_code) VALUES (v_c, 'prepayment_operating', w.pre, w.vf, 'operating_costs');
        INSERT INTO lease_cost_agreements_immo (contract_id, cost_type_code, is_agreed, valid_from) SELECT v_c, x, true, w.vf FROM unnest(ARRAY['antenna', 'lighting_common']) x;
    END LOOP;
    v_kaden := 95106;
    -- Heizung nicht nach Verbrauch: Fläche mal Monate auf die belegten Monate (Leerstand bleibt aus dem Schlüssel)
    INSERT INTO heating_configs_immo (building_id, name, heating_type_code, is_central, heizkostenv_applies, consumption_share_pct, valid_from, extra)
        VALUES (v_b, 'Zentrale Heizung', 'gas_boiler', true, true, 50, '2000-01-01', '{"replica_heating":"area","vacancy_mode":"spread_to_tenants","base_metric":"billing_area"}'::jsonb);
    -- Verteilregeln (replica)
    INSERT INTO alloc_rules_immo (billing_group_id, cost_type_code, name, valid_from, calc_profile_code, vacancy_mode_code) VALUES (v_g, 'property_tax', 'Grundsteuer nach Fläche ohne Zeitanteil', '2000-01-01', 'replica', 'spread_to_tenants') RETURNING id INTO v_rule;
    INSERT INTO alloc_rule_parts_immo (rule_id, sort, share_kind_code, key_type_code, metric_type_code, time_weighted) VALUES (v_rule, 10, 'remainder', 'metric', 'billing_area', false);
    FOR v_ct IN SELECT unnest(ARRAY['water_supply', 'sewage', 'waste']) LOOP
        INSERT INTO alloc_rules_immo (billing_group_id, cost_type_code, name, valid_from, calc_profile_code, vacancy_mode_code) VALUES (v_g, v_ct, 'Personenjahre', '2000-01-01', 'replica', 'spread_to_tenants') RETURNING id INTO v_rule;
        INSERT INTO alloc_rule_parts_immo (rule_id, sort, share_kind_code, key_type_code, metric_type_code, time_weighted) VALUES (v_rule, 10, 'remainder', 'metric', 'persons', true);
    END LOOP;
    FOR v_ct IN SELECT unnest(ARRAY['chimney_sweep', 'insurance_building']) LOOP
        INSERT INTO alloc_rules_immo (billing_group_id, cost_type_code, name, valid_from, calc_profile_code, vacancy_mode_code) VALUES (v_g, v_ct, 'Fläche mal Monate', '2000-01-01', 'replica', 'spread_to_tenants') RETURNING id INTO v_rule;
        INSERT INTO alloc_rule_parts_immo (rule_id, sort, share_kind_code, key_type_code, metric_type_code, time_weighted) VALUES (v_rule, 10, 'remainder', 'metric', 'billing_area', true);
    END LOOP;
    -- Satellit und Beleuchtung: je Einheit ein Sechstel, mal Monate durch zwölf; Leerstand trägt der Vermieter; Wohnung 6 hat keinen Empfang
    INSERT INTO alloc_rules_immo (billing_group_id, cost_type_code, name, valid_from, calc_profile_code) VALUES (v_g, 'antenna', 'Satellit je Einheit und Monat', '2000-01-01', 'replica') RETURNING id INTO v_rule;
    INSERT INTO alloc_rule_parts_immo (rule_id, sort, share_kind_code, key_type_code, flat_amount, time_weighted) VALUES (v_rule, 10, 'remainder', 'flat_per_unit', 144, true) RETURNING id INTO v_part;
    INSERT INTO alloc_rule_part_scopes_immo (part_id, contract_id, is_included, reason, valid_from) VALUES (v_part, v_kaden, false, 'Wohnung ohne funktionierenden Empfang laut Mieter', '2000-01-01');
    INSERT INTO alloc_rules_immo (billing_group_id, cost_type_code, name, valid_from, calc_profile_code) VALUES (v_g, 'lighting_common', 'Beleuchtung je Einheit und Monat', '2000-01-01', 'replica') RETURNING id INTO v_rule;
    INSERT INTO alloc_rule_parts_immo (rule_id, sort, share_kind_code, key_type_code, flat_amount, time_weighted) VALUES (v_rule, 10, 'remainder', 'flat_per_unit', 31, true);
    INSERT INTO alloc_rules_immo (billing_group_id, cost_type_code, name, valid_from, calc_profile_code, vacancy_mode_code) VALUES (v_g, 'settlement_service_fee', 'Abrechnungsleistung je Einheit', '2000-01-01', 'replica', 'spread_to_tenants') RETURNING id INTO v_rule;
    INSERT INTO alloc_rule_parts_immo (rule_id, sort, share_kind_code, key_type_code, flat_amount, time_weighted) VALUES (v_rule, 10, 'remainder', 'flat_per_unit', 75, false);
    -- Kosten 2024 (Summe 12.745,36)
    INSERT INTO cost_items_immo (cost_type_code, billing_group_id, title, period_from, period_to, amount_gross, status_code) VALUES
        ('property_tax', v_g, 'Grundsteuer 2024', '2024-01-01', '2024-12-31', 379.20, 'confirmed'),
        ('water_supply', v_g, 'Wasser 2024', '2024-01-01', '2024-12-31', 433.41, 'confirmed'),
        ('sewage', v_g, 'Abwasser 2024', '2024-01-01', '2024-12-31', 775.96, 'confirmed'),
        ('heating_fuel', v_g, 'Gas 2024', '2024-01-01', '2024-12-31', 8354.03, 'confirmed'),
        ('waste', v_g, 'Müll 2024', '2024-01-01', '2024-12-31', 531.14, 'confirmed'),
        ('antenna', v_g, 'Satellitenanlage 2024', '2024-01-01', '2024-12-31', 864.00, 'confirmed'),
        ('lighting_common', v_g, 'Allgemeine Beleuchtung 2024', '2024-01-01', '2024-12-31', 186.00, 'confirmed'),
        ('settlement_service_fee', v_g, 'Abrechnungsleistung 2024', '2024-01-01', '2024-12-31', 450.00, 'confirmed'),
        ('chimney_sweep', v_g, 'Schornsteinfeger 2024', '2024-01-01', '2024-12-31', 71.26, 'confirmed'),
        ('insurance_building', v_g, 'Wohngebäudeversicherung 2024', '2024-01-01', '2024-12-31', 700.36, 'confirmed');
    PERFORM pg_temp.eq('Kostensumme', (SELECT sum(amount_gross) FROM cost_items_immo WHERE billing_group_id = v_g), 12745.36);
    INSERT INTO settlements_immo (billing_group_id, settlement_kind_code, owner_id, period_from, period_to, calc_profile_code, time_basis_code, costs_gross)
        VALUES (v_g, 'operating_costs', v_own, '2024-01-01', '2024-12-31', 'replica', 'months', true) RETURNING id INTO v_s;
    v_r := immo_settlement_calculate(v_s, '{"as_of":"2025-11-27"}');
    -- Sollzahlen der Tabelle je Zeile (Toleranz 0,01), Anteil gesamt und Differenz (Toleranz 0,05)
    PERFORM pg_temp.eq('property_tax Wohnung 1', pg_temp.amt(v_s, 'S8-293-1', ARRAY['property_tax']), 62.88);
    PERFORM pg_temp.eq('property_tax Wohnung 2', pg_temp.amt(v_s, 'S8-293-2', ARRAY['property_tax']), 62.73);
    PERFORM pg_temp.eq('property_tax Wohnung 3', pg_temp.amt(v_s, 'S8-293-3', ARRAY['property_tax']), 61.94);
    PERFORM pg_temp.eq('property_tax Wohnung 4', pg_temp.amt(v_s, 'S8-293-4', ARRAY['property_tax']), 63.98);
    PERFORM pg_temp.eq('property_tax Wohnung 5', pg_temp.amt(v_s, 'S8-293-5', ARRAY['property_tax']), 63.34);
    PERFORM pg_temp.eq('property_tax Wohnung 6', pg_temp.amt(v_s, 'S8-293-6', ARRAY['property_tax']), 64.34);
    PERFORM pg_temp.eq('water_supply Wohnung 1', pg_temp.amt(v_s, 'S8-293-1', ARRAY['water_supply']), 104.02);
    PERFORM pg_temp.eq('water_supply Wohnung 2', pg_temp.amt(v_s, 'S8-293-2', ARRAY['water_supply']), 52.01);
    PERFORM pg_temp.eq('water_supply Wohnung 3', pg_temp.amt(v_s, 'S8-293-3', ARRAY['water_supply']), 52.01);
    PERFORM pg_temp.eq('water_supply Wohnung 4', pg_temp.amt(v_s, 'S8-293-4', ARRAY['water_supply']), 104.02);
    PERFORM pg_temp.eq('water_supply Wohnung 5', pg_temp.amt(v_s, 'S8-293-5', ARRAY['water_supply']), 30.34);
    PERFORM pg_temp.eq('water_supply Wohnung 6', pg_temp.amt(v_s, 'S8-293-6', ARRAY['water_supply']), 91.02);
    PERFORM pg_temp.eq('sewage Wohnung 1', pg_temp.amt(v_s, 'S8-293-1', ARRAY['sewage']), 186.23);
    PERFORM pg_temp.eq('sewage Wohnung 2', pg_temp.amt(v_s, 'S8-293-2', ARRAY['sewage']), 93.12);
    PERFORM pg_temp.eq('sewage Wohnung 3', pg_temp.amt(v_s, 'S8-293-3', ARRAY['sewage']), 93.12);
    PERFORM pg_temp.eq('sewage Wohnung 4', pg_temp.amt(v_s, 'S8-293-4', ARRAY['sewage']), 186.23);
    PERFORM pg_temp.eq('sewage Wohnung 5', pg_temp.amt(v_s, 'S8-293-5', ARRAY['sewage']), 54.32);
    PERFORM pg_temp.eq('sewage Wohnung 6', pg_temp.amt(v_s, 'S8-293-6', ARRAY['sewage']), 162.95);
    PERFORM pg_temp.eq('heating Wohnung 1', pg_temp.amt(v_s, 'S8-293-1', ARRAY['heating']), 1611.26);
    PERFORM pg_temp.eq('heating Wohnung 2', pg_temp.amt(v_s, 'S8-293-2', ARRAY['heating']), 1607.49);
    PERFORM pg_temp.eq('heating Wohnung 3', pg_temp.amt(v_s, 'S8-293-3', ARRAY['heating']), 1587.15);
    PERFORM pg_temp.eq('heating Wohnung 4', pg_temp.amt(v_s, 'S8-293-4', ARRAY['heating']), 1639.63);
    PERFORM pg_temp.eq('heating Wohnung 5', pg_temp.amt(v_s, 'S8-293-5', ARRAY['heating']), 946.78);
    PERFORM pg_temp.eq('heating Wohnung 6', pg_temp.amt(v_s, 'S8-293-6', ARRAY['heating']), 961.72);
    PERFORM pg_temp.eq('waste Wohnung 1', pg_temp.amt(v_s, 'S8-293-1', ARRAY['waste']), 127.47);
    PERFORM pg_temp.eq('waste Wohnung 2', pg_temp.amt(v_s, 'S8-293-2', ARRAY['waste']), 63.74);
    PERFORM pg_temp.eq('waste Wohnung 3', pg_temp.amt(v_s, 'S8-293-3', ARRAY['waste']), 63.74);
    PERFORM pg_temp.eq('waste Wohnung 4', pg_temp.amt(v_s, 'S8-293-4', ARRAY['waste']), 127.47);
    PERFORM pg_temp.eq('waste Wohnung 5', pg_temp.amt(v_s, 'S8-293-5', ARRAY['waste']), 37.18);
    PERFORM pg_temp.eq('waste Wohnung 6', pg_temp.amt(v_s, 'S8-293-6', ARRAY['waste']), 111.54);
    PERFORM pg_temp.eq('antenna Wohnung 1', pg_temp.amt(v_s, 'S8-293-1', ARRAY['antenna']), 144);
    PERFORM pg_temp.eq('antenna Wohnung 2', pg_temp.amt(v_s, 'S8-293-2', ARRAY['antenna']), 144);
    PERFORM pg_temp.eq('antenna Wohnung 3', pg_temp.amt(v_s, 'S8-293-3', ARRAY['antenna']), 144);
    PERFORM pg_temp.eq('antenna Wohnung 4', pg_temp.amt(v_s, 'S8-293-4', ARRAY['antenna']), 144);
    PERFORM pg_temp.eq('antenna Wohnung 5', pg_temp.amt(v_s, 'S8-293-5', ARRAY['antenna']), 84);
    PERFORM pg_temp.eq('antenna Wohnung 6', pg_temp.amt(v_s, 'S8-293-6', ARRAY['antenna']), 0);
    PERFORM pg_temp.eq('lighting_common Wohnung 1', pg_temp.amt(v_s, 'S8-293-1', ARRAY['lighting_common']), 31);
    PERFORM pg_temp.eq('lighting_common Wohnung 2', pg_temp.amt(v_s, 'S8-293-2', ARRAY['lighting_common']), 31);
    PERFORM pg_temp.eq('lighting_common Wohnung 3', pg_temp.amt(v_s, 'S8-293-3', ARRAY['lighting_common']), 31);
    PERFORM pg_temp.eq('lighting_common Wohnung 4', pg_temp.amt(v_s, 'S8-293-4', ARRAY['lighting_common']), 31);
    PERFORM pg_temp.eq('lighting_common Wohnung 5', pg_temp.amt(v_s, 'S8-293-5', ARRAY['lighting_common']), 18.08);
    PERFORM pg_temp.eq('lighting_common Wohnung 6', pg_temp.amt(v_s, 'S8-293-6', ARRAY['lighting_common']), 18.08);
    PERFORM pg_temp.eq('settlement_service_fee Wohnung 1', pg_temp.amt(v_s, 'S8-293-1', ARRAY['settlement_service_fee']), 75);
    PERFORM pg_temp.eq('settlement_service_fee Wohnung 2', pg_temp.amt(v_s, 'S8-293-2', ARRAY['settlement_service_fee']), 75);
    PERFORM pg_temp.eq('settlement_service_fee Wohnung 3', pg_temp.amt(v_s, 'S8-293-3', ARRAY['settlement_service_fee']), 75);
    PERFORM pg_temp.eq('settlement_service_fee Wohnung 4', pg_temp.amt(v_s, 'S8-293-4', ARRAY['settlement_service_fee']), 75);
    PERFORM pg_temp.eq('settlement_service_fee Wohnung 5', pg_temp.amt(v_s, 'S8-293-5', ARRAY['settlement_service_fee']), 75);
    PERFORM pg_temp.eq('settlement_service_fee Wohnung 6', pg_temp.amt(v_s, 'S8-293-6', ARRAY['settlement_service_fee']), 75);
    PERFORM pg_temp.eq('sonst Wohnung 1', pg_temp.amt(v_s, 'S8-293-1', ARRAY['chimney_sweep', 'insurance_building']), 148.82);
    PERFORM pg_temp.eq('sonst Wohnung 2', pg_temp.amt(v_s, 'S8-293-2', ARRAY['chimney_sweep', 'insurance_building']), 148.48);
    PERFORM pg_temp.eq('sonst Wohnung 3', pg_temp.amt(v_s, 'S8-293-3', ARRAY['chimney_sweep', 'insurance_building']), 146.6);
    PERFORM pg_temp.eq('sonst Wohnung 4', pg_temp.amt(v_s, 'S8-293-4', ARRAY['chimney_sweep', 'insurance_building']), 151.44);
    PERFORM pg_temp.eq('sonst Wohnung 5', pg_temp.amt(v_s, 'S8-293-5', ARRAY['chimney_sweep', 'insurance_building']), 87.45);
    PERFORM pg_temp.eq('sonst Wohnung 6', pg_temp.amt(v_s, 'S8-293-6', ARRAY['chimney_sweep', 'insurance_building']), 88.83);
    PERFORM pg_temp.eq('Anteil gesamt Wohnung 1', pg_temp.tot(v_s, 'S8-293-1'), 2490.68, 0.051);
    PERFORM pg_temp.eq('Anteil gesamt Wohnung 2', pg_temp.tot(v_s, 'S8-293-2'), 2277.56, 0.051);
    PERFORM pg_temp.eq('Anteil gesamt Wohnung 3', pg_temp.tot(v_s, 'S8-293-3'), 2254.54, 0.051);
    PERFORM pg_temp.eq('Anteil gesamt Wohnung 4', pg_temp.tot(v_s, 'S8-293-4'), 2522.78, 0.051);
    PERFORM pg_temp.eq('Anteil gesamt Wohnung 5', pg_temp.tot(v_s, 'S8-293-5'), 1396.49, 0.051);
    PERFORM pg_temp.eq('Anteil gesamt Wohnung 6', pg_temp.tot(v_s, 'S8-293-6'), 1573.48, 0.051);
    PERFORM pg_temp.eq('Differenz Wohnung 1', (SELECT balance FROM settlement_tenants_immo t JOIN contracts_immo c ON c.id = t.contract_id WHERE t.settlement_id = v_s AND c.contract_no = 'S8-293-1'), 210.68, 0.051);
    PERFORM pg_temp.eq('Differenz Wohnung 2', (SELECT balance FROM settlement_tenants_immo t JOIN contracts_immo c ON c.id = t.contract_id WHERE t.settlement_id = v_s AND c.contract_no = 'S8-293-2'), -2.44, 0.051);
    PERFORM pg_temp.eq('Differenz Wohnung 3', (SELECT balance FROM settlement_tenants_immo t JOIN contracts_immo c ON c.id = t.contract_id WHERE t.settlement_id = v_s AND c.contract_no = 'S8-293-3'), 574.54, 0.051);
    PERFORM pg_temp.eq('Differenz Wohnung 4', (SELECT balance FROM settlement_tenants_immo t JOIN contracts_immo c ON c.id = t.contract_id WHERE t.settlement_id = v_s AND c.contract_no = 'S8-293-4'), -237.22, 0.051);
    PERFORM pg_temp.eq('Differenz Wohnung 5', (SELECT balance FROM settlement_tenants_immo t JOIN contracts_immo c ON c.id = t.contract_id WHERE t.settlement_id = v_s AND c.contract_no = 'S8-293-5'), -213.51, 0.051);
    PERFORM pg_temp.eq('Differenz Wohnung 6', (SELECT balance FROM settlement_tenants_immo t JOIN contracts_immo c ON c.id = t.contract_id WHERE t.settlement_id = v_s AND c.contract_no = 'S8-293-6'), -36.52, 0.051);
    PERFORM pg_temp.eq('Summe der Anteile', (SELECT sum(total_costs) FROM settlement_tenants_immo WHERE settlement_id = v_s AND contract_id IS NOT NULL), 12515.53, 0.051);
    -- Rest beim Vermieter: 12.745,36 - 12.515,53 = 229,83 (Leerstand Satellit 204,00 und Beleuchtung 25,83)
    PERFORM pg_temp.eq('Vermieteranteil', (SELECT sum(landlord_total) FROM settlement_cost_totals_immo WHERE settlement_id = v_s), 229.83, 0.051);
    PERFORM pg_temp.eq('Vorauszahlungen', (SELECT sum(prepay_used) FROM settlement_tenants_immo WHERE settlement_id = v_s AND contract_id IS NOT NULL), 12220.00);
    -- Befunde: Abrechnungsleistung nicht umlagefähig, Heizung nicht nach Verbrauch, Leerstand auf Mietern
    FOREACH v_ct IN ARRAY ARRAY['COST-NOT-ALLOCABLE-RESIDENTIAL', 'HEATING-NOT-CONSUMPTION-BASED', 'VACANCY-ON-TENANTS', 'CALC-PROFILE-REPLICA'] LOOP
        IF NOT EXISTS (SELECT 1 FROM settlement_calc_findings_immo WHERE settlement_id = v_s AND rule_code = v_ct) THEN RAISE EXCEPTION 'Befund % fehlt: %', v_ct, (SELECT jsonb_agg(DISTINCT rule_code) FROM settlement_calc_findings_immo WHERE settlement_id = v_s); END IF;
    END LOOP;
    IF (SELECT count(*) FROM settlement_calc_findings_immo WHERE settlement_id = v_s AND rule_code = 'SETTLEMENT-PERIOD-OVER-12M') > 0 THEN RAISE EXCEPTION 'Zeitraum ist zwölf Monate'; END IF;
    -- Variante des Schreibens vom Januar: Satellit auch für Wohnung 6 (84,00) ergibt Nachzahlung 47,48
    DELETE FROM alloc_rule_part_scopes_immo WHERE contract_id = v_kaden;
    v_r := immo_settlement_calculate(v_s, '{"as_of":"2025-11-27"}');
    PERFORM pg_temp.eq('Variante: Satellit Wohnung 6', pg_temp.amt(v_s, 'S8-293-6', ARRAY['antenna']), 84.00);
    PERFORM pg_temp.eq('Variante: Differenz Wohnung 6 (Nachzahlung 47,48)', (SELECT balance FROM settlement_tenants_immo t JOIN contracts_immo c ON c.id = t.contract_id WHERE t.settlement_id = v_s AND c.contract_no = 'S8-293-6'), 47.48, 0.051);
    -- Profil legal auf denselben Daten: Leerstand trägt der Vermieter, Zeitanteil auch bei der Grundsteuer; Differenz zum Nachbau je Mieter
    CREATE TEMP TABLE t293_replica ON COMMIT DROP AS SELECT contract_id, total_costs FROM settlement_tenants_immo WHERE settlement_id = v_s AND contract_id IS NOT NULL;
    UPDATE settlements_immo SET calc_profile_code = 'legal' WHERE id = v_s;
    v_r := immo_settlement_calculate(v_s, '{"as_of":"2025-11-27"}');
    IF (SELECT count(*) FROM settlement_tenants_immo t JOIN t293_replica r ON r.contract_id = t.contract_id WHERE t.settlement_id = v_s AND t.total_costs IS DISTINCT FROM r.total_costs) < 5 THEN RAISE EXCEPTION 'legal müsste fast alle Ergebnisse ändern'; END IF;
    PERFORM pg_temp.eq('legal: Summe aller Zeilen gleich Kosten', (SELECT sum(amount) FROM settlement_lines_immo WHERE settlement_id = v_s), 12745.36, 0.051);
    IF EXISTS (SELECT 1 FROM settlement_calc_findings_immo WHERE settlement_id = v_s AND rule_code = 'VACANCY-ON-TENANTS' AND severity_code = 'blocking') THEN RAISE EXCEPTION 'legal darf den Leerstand nicht auf die Mieter legen'; END IF;
    PERFORM pg_temp.eq('legal: Vermieter trägt Leerstand der Grundsteuer (152 von 366 Tagen)', (SELECT landlord_total FROM settlement_cost_totals_immo WHERE settlement_id = v_s AND cost_type_code = 'property_tax'), 379.20 * (64.64 + 65.66) / 387 * 152 / 366, 0.02);
    RAISE NOTICE 'OK 293-s8-tf2-personenjahre-leerstand-teiljahr';
END
$$;
ROLLBACK;
