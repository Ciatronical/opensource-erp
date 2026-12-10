-- 244-s6-co2-rueckfall-brennstoff.sql: CO2-Kostenaufteilung (s6): in den Brennstoffkosten enthaltene CO2-Kosten. Rückfall-Berechnung aus Brennstoffmenge, Emissionsfaktor
-- und CO2-Preis (als berechnet gekennzeichnet), Herauslösen des Vermieteranteils aus den Heizkostenzeilen der Mieter, Pflichtangaben; ausgewiesene Werte gehen vor.
-- Die Heizkostenverteilung (Schritt 5) wird hier von Hand eingesetzt, damit der Test nur den Schritt 6 prüft. Neutrale Daten.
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
 DECLARE v_s integer; v_r jsonb; v_item integer; v_t1 integer; v_t2 integer; v_t3 integer; v_n integer;
BEGIN
    INSERT INTO parties_immo (id, party_type_code) VALUES (9640, 'company'), (9641, 'natural_person'), (9642, 'natural_person'), (9643, 'natural_person');
    INSERT INTO party_names_immo (party_id, name_kind_code, name, valid_from) VALUES (9640, 'legal', 'Muster Verwaltung 9640', '2000-01-01'), (9641, 'legal', 'Mieter A', '2000-01-01'), (9642, 'legal', 'Mieter B', '2000-01-01'), (9643, 'legal', 'Mieter C', '2000-01-01');
    INSERT INTO owners_immo (id, party_id, short_name, valid_from) VALUES (9640, 9640, 'Muster 9640', '2000-01-01');
    INSERT INTO buildings_immo (id, name, building_type_code, valid_from) VALUES (96400, 'Haus 9640', 'apartment_building', '2000-01-01');
    INSERT INTO billing_groups_immo (id, code, name, billing_group_type_code, owner_id, valid_from) VALUES (96403, 'S6-9640', 'Kreis 9640', 'building', 9640, '2000-01-01');
    INSERT INTO billing_group_members_immo (billing_group_id, building_id, valid_from) VALUES (96403, 96400, '2000-01-01');
    INSERT INTO units_immo (id, building_id, name, unit_type_code, valid_from) VALUES (964001, 96400, 'Wohnung 1', 'apartment', '2000-01-01'), (964002, 96400, 'Wohnung 2', 'apartment', '2000-01-01'), (964003, 96400, 'Wohnung 3', 'apartment', '2000-01-01');
    INSERT INTO unit_metrics_immo (metric_type_code, unit_id, value, valid_from) VALUES ('living_area', 964001, 50, '2000-01-01'), ('living_area', 964002, 70, '2000-01-01'), ('living_area', 964003, 80, '2000-01-01');
    INSERT INTO contracts_immo (id, contract_type_code, owner_id, status_code, valid_from, contract_no, due_rule_code, due_day) VALUES (964031, 'lease_residential', 9640, 'active', '2020-01-01', 'S6-9640-1', 'in_advance_first', 1), (964032, 'lease_residential', 9640, 'active', '2020-01-01', 'S6-9640-2', 'in_advance_first', 1), (964033, 'lease_residential', 9640, 'active', '2020-01-01', 'S6-9640-3', 'in_advance_first', 1);
    INSERT INTO leases_immo (contract_id, usage_class_code) VALUES (964031, 'residential'), (964032, 'residential'), (964033, 'residential');
    INSERT INTO contract_objects_immo (contract_id, unit_id, object_role_code, valid_from) VALUES (964031, 964001, 'main', '2020-01-01'), (964032, 964002, 'main', '2020-01-01'), (964033, 964003, 'main', '2020-01-01');
    INSERT INTO contract_parties_immo (contract_id, party_id, role_type_code, is_primary, valid_from) VALUES (964031, 9641, 'tenant', true, '2020-01-01'), (964032, 9642, 'tenant', true, '2020-01-01'), (964033, 9643, 'tenant', true, '2020-01-01');
    -- Brennstoffrechnung Erdgas über 100000 kWh, Gesamtbetrag 12000,00 EUR; die Rechnung weist weder Emissionen noch CO2-Kosten aus
    INSERT INTO meter_points_immo (name, medium_code, unit_code, building_id, valid_from) VALUES ('Gaszähler 244', 'gas', 'kwh', 96400, '2000-01-01') RETURNING id INTO v_n;
    INSERT INTO cost_items_immo (cost_type_code, billing_group_id, title, period_from, period_to, amount_gross, fuel_kwh, source_point_id, status_code)
        VALUES ('heating_fuel', 96403, 'Erdgas 2024', '2024-01-01', '2024-12-31', 12000.00, 100000, v_n, 'confirmed') RETURNING id INTO v_item;
    INSERT INTO settlements_immo (id, billing_group_id, settlement_kind_code, owner_id, period_from, period_to) VALUES (96404, 96403, 'operating_costs', 9640, '2024-01-01', '2024-12-31') RETURNING id INTO v_s;
    -- Schritte 1 bis 4 und Heizkostenverteilung von Hand (Zeilen der Brennstoffkosten je Mieter nach Verbrauch: 3000,00 / 4200,00 / 4800,00)
    PERFORM immo_p1_step_frame(v_s); PERFORM immo_p1_step_segments(v_s); PERFORM immo_p1_step_consumption(v_s); PERFORM immo_p1_step_costs(v_s);
    SELECT id INTO v_t1 FROM settlement_tenants_immo WHERE settlement_id = v_s AND contract_id = 964031;
    SELECT id INTO v_t2 FROM settlement_tenants_immo WHERE settlement_id = v_s AND contract_id = 964032;
    SELECT id INTO v_t3 FROM settlement_tenants_immo WHERE settlement_id = v_s AND contract_id = 964033;
    INSERT INTO settlement_lines_immo (settlement_id, settlement_tenant_id, cost_type_code, unit_id, contract_id, recipient_kind_code, line_kind_code, part_role_code, amount, explanation)
    SELECT v_s, t.id, 'heating', t.unit_id, t.contract_id, t.recipient_kind_code, 'cost_share', 'heating_consumption', x.a, 'Brennstoff (Handeingabe)'
      FROM settlement_tenants_immo t JOIN (VALUES (964031, 3000.00), (964032, 4200.00), (964033, 4800.00)) x(c, a) ON x.c = t.contract_id WHERE t.settlement_id = v_s;
    UPDATE settlement_cost_totals_immo SET tenant_total = 12000, landlord_total = 0 WHERE settlement_id = v_s AND cost_type_code = 'heating_fuel';
    v_r := immo_p1_step_co2(v_s);
    -- Rückfall: 100000 kWh mal 0,2016 kg/kWh = 20160 kg; CO2-Preis 2024 45 EUR je Tonne: 20,16 t mal 45 = 907,20 EUR (berechnet, nicht ausgewiesen)
    PERFORM pg_temp.eq('Emissionen', (SELECT co2_kg FROM settlement_co2_immo WHERE settlement_id = v_s), 20160.000, 0.0005);
    PERFORM pg_temp.eq('Kosten', (SELECT co2_cost FROM settlement_co2_immo WHERE settlement_id = v_s), 907.20);
    PERFORM pg_temp.eq('Preis', (SELECT co2_price_per_t FROM settlement_co2_immo WHERE settlement_id = v_s), 45);
    IF NOT (SELECT is_computed FROM settlement_co2_immo WHERE settlement_id = v_s) OR (SELECT co2_kg_source FROM settlement_co2_immo WHERE settlement_id = v_s) <> 'computed'
       OR (SELECT co2_cost_source FROM settlement_co2_immo WHERE settlement_id = v_s) <> 'computed' THEN RAISE EXCEPTION 'berechnet-Kennzeichen'; END IF;
    IF NOT EXISTS (SELECT 1 FROM settlement_calc_findings_immo WHERE settlement_id = v_s AND rule_code = 'CO2-DATA-COMPUTED') THEN RAISE EXCEPTION 'Hinweis berechnet fehlt'; END IF;
    -- 20160 kg / 200 m2 = 100,8 kg je m2 und Jahr: höchste Stufe 5/95, Vermieter 907,20 mal 0,95 = 861,84 EUR
    PERFORM pg_temp.eq('Kennzahl', (SELECT kg_per_m2_year FROM settlement_co2_immo WHERE settlement_id = v_s), 100.8, 0.0001);
    PERFORM pg_temp.eq('Vermieter Prozent', (SELECT landlord_pct FROM settlement_co2_immo WHERE settlement_id = v_s), 95, 0.0001);
    PERFORM pg_temp.eq('Vermieterbetrag', (SELECT landlord_amount FROM settlement_co2_immo WHERE settlement_id = v_s), 861.84);
    -- Herauslösen aus den Heizkosten: je Zeile 907,20 mal Anteil (226,80 / 317,52 / 362,88); davon Vermieter 215,46 / 301,64 / 344,74, Mieter 11,34 / 15,88 / 18,14
    PERFORM pg_temp.eq('Zeile 1 Brennstoff', (SELECT amount FROM settlement_lines_immo WHERE settlement_tenant_id = v_t1 AND cost_type_code = 'heating' AND part_role_code = 'heating_consumption'), 2773.20);
    PERFORM pg_temp.eq('Zeile 2 Brennstoff', (SELECT amount FROM settlement_lines_immo WHERE settlement_tenant_id = v_t2 AND cost_type_code = 'heating' AND part_role_code = 'heating_consumption'), 3882.48);
    PERFORM pg_temp.eq('Zeile 3 Brennstoff', (SELECT amount FROM settlement_lines_immo WHERE settlement_tenant_id = v_t3 AND cost_type_code = 'heating' AND part_role_code = 'heating_consumption'), 4437.12);
    PERFORM pg_temp.eq('Zeile 1 CO2 Mieter', (SELECT amount FROM settlement_lines_immo WHERE settlement_tenant_id = v_t1 AND part_role_code = 'co2' AND line_kind_code = 'cost_share'), 11.34);
    PERFORM pg_temp.eq('Zeile 2 CO2 Mieter', (SELECT amount FROM settlement_lines_immo WHERE settlement_tenant_id = v_t2 AND part_role_code = 'co2' AND line_kind_code = 'cost_share'), 15.88);
    PERFORM pg_temp.eq('Zeile 3 CO2 Mieter', (SELECT amount FROM settlement_lines_immo WHERE settlement_tenant_id = v_t3 AND part_role_code = 'co2' AND line_kind_code = 'cost_share'), 18.14);
    PERFORM pg_temp.eq('Zeile 1 CO2 Vermieter', (SELECT amount FROM settlement_lines_immo WHERE settlement_tenant_id = v_t1 AND line_kind_code = 'co2_landlord'), 215.46);
    PERFORM pg_temp.eq('Zeile 3 CO2 Vermieter', (SELECT amount FROM settlement_lines_immo WHERE settlement_tenant_id = v_t3 AND line_kind_code = 'co2_landlord'), 344.74);
    PERFORM pg_temp.eq('Summe aller Zeilen unverändert', (SELECT sum(amount) FROM settlement_lines_immo WHERE settlement_id = v_s), 12000.00);
    PERFORM pg_temp.eq('Summe der Mieter', (SELECT sum(amount) FROM settlement_lines_immo WHERE settlement_id = v_s AND line_kind_code <> 'co2_landlord'), 12000.00 - 861.84);
    v_r := immo_p1_step_tenants(v_s);
    PERFORM pg_temp.eq('Mieter 1 gesamt', (SELECT total_costs FROM settlement_tenants_immo WHERE id = v_t1), 2784.54);
    PERFORM pg_temp.eq('Mieter 3 gesamt', (SELECT total_costs FROM settlement_tenants_immo WHERE id = v_t3), 4455.26);
    PERFORM pg_temp.eq('Mieter 1 CO2-Anteil', (SELECT co2_tenant_amount FROM settlement_tenants_immo WHERE id = v_t1), 11.34);
    PERFORM pg_temp.eq('Mieter 1 Vermieteranteil', (SELECT co2_landlord_amount FROM settlement_tenants_immo WHERE id = v_t1), 215.46);
    PERFORM pg_temp.eq('Mieter gesamt', (SELECT sum(total_costs) FROM settlement_tenants_immo WHERE settlement_id = v_s), 12000.00 - 861.84);
    -- Mieterblatt: Einstufung, Berechnungsgrundlagen und Anteile als Daten
    v_r := immo_co2_disclosure(v_t2);
    IF (v_r -> 'groups' -> 0 ->> 'co2_kg_source') <> 'computed' OR (v_r -> 'groups' -> 0 ->> 'is_computed')::boolean IS NOT TRUE OR (v_r ->> 'tenant_co2_amount')::numeric <> 15.88 THEN RAISE EXCEPTION 'Pflichtangaben: %', v_r; END IF;
    -- ausgewiesene Emissionen gehen vor der Berechnung: Rechnung weist 10000 kg und 500,00 EUR aus (50,0 kg je m2: 20/80, Vermieter 400,00 von 500,00)
    UPDATE cost_items_immo SET co2_kg = 10000, co2_cost_gross = 500.00 WHERE id = v_item;
    DELETE FROM settlement_lines_immo WHERE settlement_id = v_s;
    PERFORM immo_p1_step_frame(v_s); PERFORM immo_p1_step_segments(v_s); PERFORM immo_p1_step_consumption(v_s); PERFORM immo_p1_step_costs(v_s);
    INSERT INTO settlement_lines_immo (settlement_id, settlement_tenant_id, cost_type_code, unit_id, contract_id, recipient_kind_code, line_kind_code, part_role_code, amount, explanation)
    SELECT v_s, t.id, 'heating', t.unit_id, t.contract_id, t.recipient_kind_code, 'cost_share', 'heating_consumption', x.a, 'Brennstoff (Handeingabe)'
      FROM settlement_tenants_immo t JOIN (VALUES (964031, 3000.00), (964032, 4200.00), (964033, 4800.00)) x(c, a) ON x.c = t.contract_id WHERE t.settlement_id = v_s;
    v_r := immo_p1_step_co2(v_s);
    PERFORM pg_temp.eq('ausgewiesen Kennzahl', (SELECT kg_per_m2_year FROM settlement_co2_immo WHERE settlement_id = v_s), 50.0, 0.0001);
    PERFORM pg_temp.eq('ausgewiesen Vermieter', (SELECT landlord_amount FROM settlement_co2_immo WHERE settlement_id = v_s), 400.00);
    IF (SELECT is_computed FROM settlement_co2_immo WHERE settlement_id = v_s) OR EXISTS (SELECT 1 FROM settlement_calc_findings_immo WHERE settlement_id = v_s AND rule_code = 'CO2-DATA-COMPUTED') THEN RAISE EXCEPTION 'ausgewiesen: nicht berechnet'; END IF;
    PERFORM pg_temp.eq('ausgewiesen Summe Zeilen', (SELECT sum(amount) FROM settlement_lines_immo WHERE settlement_id = v_s), 12000.00);
    RAISE NOTICE 'OK 244-s6-co2-rueckfall-brennstoff';
END
$$;
ROLLBACK;
