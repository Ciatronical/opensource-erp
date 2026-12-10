-- 214-s1-weiterberechnung-festpreis-deckel.sql: Abrechnungsgerüst (s1), Strom-Weiterberechnung zu festem Preis über Zwischenzähler mit Hochrechnung und Deckelung (Entwurf 20 A2, TF2b)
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
 DECLARE v_s24 integer; v_s25 integer; v_sall integer; v_r jsonb; v_pt integer; v_dev integer; v_cap integer; v_ass integer;
BEGIN
    INSERT INTO parties_immo (id, party_type_code) VALUES (9441, 'company'), (9442, 'natural_person'), (9443, 'natural_person'), (9444, 'company');
    INSERT INTO party_names_immo (party_id, name_kind_code, name, valid_from) VALUES (9441, 'legal', 'Muster Verwaltung S1', '2000-01-01'), (9442, 'legal', 'Mieter Anton', '2000-01-01'),
        (9443, 'legal', 'Mieterin Berta', '2000-01-01'), (9444, 'legal', 'Muster Gastro GmbH', '2000-01-01');
    INSERT INTO owners_immo (id, party_id, short_name, valid_from) VALUES (9441, 9441, 'Muster S1', '2000-01-01');
    INSERT INTO buildings_immo (id, name, building_type_code, valid_from) VALUES (94410, 'Haus 214', 'apartment_building', '2000-01-01');
    INSERT INTO billing_groups_immo (id, code, name, billing_group_type_code, owner_id, valid_from) VALUES (94430, 'S1-214', 'Kreis 214', 'building', 9441, '2000-01-01');
    INSERT INTO billing_group_members_immo (billing_group_id, building_id, valid_from) VALUES (94430, 94410, '2000-01-01');
    INSERT INTO units_immo (id, building_id, name, unit_type_code, valid_from) VALUES (94421, 94410, '2. OG rechts', 'apartment', '2000-01-01');
    INSERT INTO contracts_immo (id, contract_type_code, owner_id, status_code, valid_from, contract_no, due_rule_code, due_day) VALUES (94431, 'lease_residential', 9441, 'active', '2024-06-01', 'S1-214-1', 'in_advance_first', 1);
    INSERT INTO leases_immo (contract_id, usage_class_code) VALUES (94431, 'residential');
    INSERT INTO contract_objects_immo (contract_id, unit_id, object_role_code, valid_from) VALUES (94431, 94421, 'main', '2024-06-01');
    INSERT INTO contract_parties_immo (contract_id, party_id, role_type_code, is_primary, valid_from) VALUES (94431, 9442, 'tenant', true, '2024-06-01');
    INSERT INTO lease_cost_agreements_immo (contract_id, cost_type_code, is_agreed, valid_from) VALUES (94431, 'electricity_resale', true, '2024-06-01');
    INSERT INTO contract_items_immo (contract_id, item_type_code, amount, valid_from, settlement_kind_code) VALUES (94431, 'prepayment_electricity', 70, '2024-07-01', 'electricity');
    -- Zwischenzähler: Einbau 25.06.2025 Stand 0, Ablesung 01.01.2026 Stand 906 (190 Tage); davor hochgerechnet nach Tagen
    INSERT INTO meter_points_immo (name, medium_code, unit_code, building_id, meter_class_code, valid_from, estimate_method_code, estimate_params)
        VALUES ('Zwischenzähler 214', 'electricity', 'kwh', 94410, 'electricity_unit', '2024-06-01', 'linear', '{"basis":"reading_pair","extend":"both"}') RETURNING id INTO v_pt;
    INSERT INTO meter_devices_immo (meter_point_id, serial_no, factor, valid_from) VALUES (v_pt, 'T-214', 1, '2025-06-25') RETURNING id INTO v_dev;
    INSERT INTO meter_readings_immo (meter_point_id, device_id, reading_date, value, reading_kind_code) VALUES (v_pt, v_dev, '2025-06-25', 0, 'install_start'), (v_pt, v_dev, '2026-01-01', 906, 'read');
    INSERT INTO meter_assignments_immo (meter_point_id, target_code, unit_id, cost_type_code, price_mode_code, fixed_tariff, tariff_is_gross, base_fee_charged, valid_from)
        VALUES (v_pt, 'unit', 94421, 'electricity_resale', 'fixed_tariff', 0.310000, true, false, '2024-06-01') RETURNING id INTO v_ass;
    INSERT INTO settlements_immo (id, billing_group_id, settlement_kind_code, owner_id, period_from, period_to) VALUES (94441, 94430, 'electricity', 9441, '2024-06-01', '2024-12-31') RETURNING id INTO v_s24;
    INSERT INTO settlements_immo (id, billing_group_id, settlement_kind_code, owner_id, period_from, period_to) VALUES (94442, 94430, 'electricity', 9441, '2025-01-01', '2025-12-31') RETURNING id INTO v_s25;
    INSERT INTO settlements_immo (id, billing_group_id, settlement_kind_code, owner_id, period_from, period_to) VALUES (94443, 94430, 'electricity', 9441, '2024-06-01', '2025-12-31') RETURNING id INTO v_sall;
    v_r := immo_settlement_calculate(v_s24, '{"as_of":"2026-02-01"}');
    PERFORM pg_temp.eq('2024: 214 Tage mal 4,768421 kWh mal 0,31', (SELECT total_costs FROM settlement_tenants_immo WHERE settlement_id = v_s24), 316.34);
    PERFORM pg_temp.eq('2024 Vorauszahlung', (SELECT prepay_used FROM settlement_tenants_immo WHERE settlement_id = v_s24), 420.00);
    PERFORM pg_temp.eq('2024 Guthaben', (SELECT balance FROM settlement_tenants_immo WHERE settlement_id = v_s24), -103.66);
    IF NOT (SELECT bool_and(is_estimated) FROM settlement_lines_immo WHERE settlement_id = v_s24 AND key_type_code = 'consumption') THEN RAISE EXCEPTION 'Hochrechnung nicht gekennzeichnet'; END IF;
    v_r := immo_settlement_calculate(v_s25, '{"as_of":"2026-02-01"}');
    PERFORM pg_temp.eq('2025: 365 Tage', (SELECT total_costs FROM settlement_tenants_immo WHERE settlement_id = v_s25), 539.55);
    PERFORM pg_temp.eq('2025 Vorauszahlung', (SELECT prepay_used FROM settlement_tenants_immo WHERE settlement_id = v_s25), 840.00);
    v_r := immo_settlement_calculate(v_sall, '{"as_of":"2026-02-01"}');
    PERFORM pg_temp.eq('beide Jahre in einer Abrechnung', (SELECT total_costs FROM settlement_tenants_immo WHERE settlement_id = v_sall), 855.88);
    PERFORM pg_temp.eq('Vorauszahlungen 1.260', (SELECT prepay_used FROM settlement_tenants_immo WHERE settlement_id = v_sall), 1260.00);
    PERFORM pg_temp.eq('Guthaben 404,12', (SELECT balance FROM settlement_tenants_immo WHERE settlement_id = v_sall), -404.12);
    PERFORM pg_temp.eq('Guthaben wird nicht gekappt', (SELECT balance_payable FROM settlement_tenants_immo WHERE settlement_id = v_sall), -404.12);
    -- ohne Rechnung: Vermieter trägt nichts (Kosten 0, Weiterberechnung ohne Beleg)
    PERFORM pg_temp.eq('keine Belege', (SELECT allocable_total FROM settlement_cost_totals_immo WHERE settlement_id = v_s25 AND cost_type_code = 'electricity_resale'), 0.00);
    -- Deckel: die Rechnung des Versorgers ergibt einen Durchschnittspreis unter dem festen Tarif; berechnet wird der niedrigere Preis
    INSERT INTO cost_items_immo (cost_type_code, billing_group_id, title, period_from, period_to, amount_gross, quantity, quantity_unit_code, status_code)
        VALUES ('electricity_resale', 94430, 'Versorgerrechnung 2025', '2025-01-01', '2025-12-31', 487.35, 1740.53, 'kwh', 'confirmed');
    v_r := immo_settlement_calculate(v_s25, '{"as_of":"2026-02-01"}');
    PERFORM pg_temp.eq('gedeckelter Preis 0,28', (SELECT total_costs FROM settlement_tenants_immo WHERE settlement_id = v_s25), 487.35, 0.02);
    IF NOT EXISTS (SELECT 1 FROM settlement_calc_findings_immo WHERE settlement_id = v_s25 AND rule_code = 'RESALE-TARIFF-DEVIATION') THEN RAISE EXCEPTION 'Befund Tarifabweichung fehlt'; END IF;
    PERFORM pg_temp.eq('Vermieter trägt höchstens die Differenz', (SELECT landlord_total FROM settlement_cost_totals_immo WHERE settlement_id = v_s25 AND cost_type_code = 'electricity_resale'), 0.00, 0.02);
    -- ohne Klausel im Vertrag: nicht berechenbar, Befund
    DELETE FROM lease_cost_agreements_immo WHERE contract_id = 94431;
    v_r := immo_settlement_calculate(v_s25, '{"as_of":"2026-02-01"}');
    PERFORM pg_temp.eq('ohne Klausel keine Weiterberechnung', (SELECT COALESCE(sum(amount), 0) FROM settlement_lines_immo WHERE settlement_id = v_s25 AND settlement_tenant_id IS NOT NULL AND line_kind_code = 'direct_cost'), 0.00);
    IF NOT EXISTS (SELECT 1 FROM settlement_calc_findings_immo WHERE settlement_id = v_s25 AND rule_code = 'RESALE-WITHOUT-CLAUSE') THEN RAISE EXCEPTION 'Befund fehlende Klausel fehlt'; END IF;
    RAISE NOTICE 'OK 214-s1-weiterberechnung-festpreis-deckel';
END
$$;
ROLLBACK;
