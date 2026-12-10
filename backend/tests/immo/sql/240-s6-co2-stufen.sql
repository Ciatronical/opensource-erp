-- 240-s6-co2-stufen.sql: CO2-Kostenaufteilung (s6), Stufenmodell Wohngebäude: niedrige, mittlere und höchste Stufe, Grenzwerte der Stufen,
-- Summe Mieter plus Vermieter gleich CO2-Kosten, Vermieteranteil taucht nicht in den Mieterzeilen auf. Frei erfundene Daten (neutrale Namen).
-- Handrechnung: Gebäude mit Wohnflächen 50 + 70 + 80 = 200 m2, Zeitraum 2024 (366 Tage = ein Jahr), Kosten 1000,00 EUR.
--   10,0 kg/m2: 100/0; 25,0: 70/30; 60,0: 5/95; 11,94 gerundet 11,9: 100/0; 11,99 gerundet 12,0: 90/10; 12,0: 90/10; 51,9: 20/80; 52,0: 5/95.
\set VERBOSITY terse
BEGIN;
CREATE FUNCTION pg_temp.eq(p_name text, p_is numeric, p_should numeric, p_tol numeric DEFAULT 0.005) RETURNS void LANGUAGE plpgsql AS $f$
BEGIN
    IF p_is IS NULL OR abs(p_is - p_should) > p_tol THEN RAISE EXCEPTION '% : ist % soll %', p_name, p_is, p_should; END IF;
END
$f$;
DO $$
 DECLARE v_s integer; v_r jsonb; v_item integer; v_case record; v_t numeric; v_l numeric; v_tn integer;
BEGIN
    INSERT INTO parties_immo (id, party_type_code) VALUES (9601, 'company'), (9602, 'natural_person'), (9603, 'natural_person'), (9604, 'natural_person');
    INSERT INTO party_names_immo (party_id, name_kind_code, name, valid_from) VALUES (9601, 'legal', 'Muster Verwaltung S6', '2000-01-01'), (9602, 'legal', 'Mieter A', '2000-01-01'),
        (9603, 'legal', 'Mieter B', '2000-01-01'), (9604, 'legal', 'Mieter C', '2000-01-01');
    INSERT INTO owners_immo (id, party_id, short_name, valid_from) VALUES (9601, 9601, 'Muster S6', '2000-01-01');
    INSERT INTO buildings_immo (id, name, building_type_code, valid_from) VALUES (96010, 'Haus 240', 'apartment_building', '2000-01-01');
    INSERT INTO billing_groups_immo (id, code, name, billing_group_type_code, owner_id, valid_from) VALUES (96030, 'S6-240', 'Kreis 240', 'building', 9601, '2000-01-01');
    INSERT INTO billing_group_members_immo (billing_group_id, building_id, valid_from) VALUES (96030, 96010, '2000-01-01');
    INSERT INTO units_immo (id, building_id, name, unit_type_code, valid_from) VALUES (96021, 96010, 'Wohnung 1', 'apartment', '2000-01-01'), (96022, 96010, 'Wohnung 2', 'apartment', '2000-01-01'),
        (96023, 96010, 'Wohnung 3', 'apartment', '2000-01-01');
    INSERT INTO unit_metrics_immo (metric_type_code, unit_id, value, valid_from) VALUES ('living_area', 96021, 50, '2000-01-01'), ('living_area', 96022, 70, '2000-01-01'), ('living_area', 96023, 80, '2000-01-01');
    INSERT INTO contracts_immo (id, contract_type_code, owner_id, status_code, valid_from, contract_no, due_rule_code, due_day) VALUES
        (96031, 'lease_residential', 9601, 'active', '2020-01-01', 'S6-240-1', 'in_advance_first', 1), (96032, 'lease_residential', 9601, 'active', '2020-01-01', 'S6-240-2', 'in_advance_first', 1),
        (96033, 'lease_residential', 9601, 'active', '2020-01-01', 'S6-240-3', 'in_advance_first', 1);
    INSERT INTO leases_immo (contract_id, usage_class_code) VALUES (96031, 'residential'), (96032, 'residential'), (96033, 'residential');
    INSERT INTO contract_objects_immo (contract_id, unit_id, object_role_code, valid_from) VALUES (96031, 96021, 'main', '2020-01-01'), (96032, 96022, 'main', '2020-01-01'), (96033, 96023, 'main', '2020-01-01');
    INSERT INTO contract_parties_immo (contract_id, party_id, role_type_code, is_primary, valid_from) VALUES (96031, 9602, 'tenant', true, '2020-01-01'), (96032, 9603, 'tenant', true, '2020-01-01'),
        (96033, 9604, 'tenant', true, '2020-01-01');
    INSERT INTO cost_items_immo (cost_type_code, billing_group_id, title, period_from, period_to, amount_gross, co2_kg, status_code)
        VALUES ('co2_levy', 96030, 'CO2-Kosten 2024', '2024-01-01', '2024-12-31', 1000.00, 2000, 'confirmed') RETURNING id INTO v_item;
    INSERT INTO settlements_immo (id, billing_group_id, settlement_kind_code, owner_id, period_from, period_to) VALUES (96040, 96030, 'operating_costs', 9601, '2024-01-01', '2024-12-31') RETURNING id INTO v_s;

    -- (kg, erwarteter Vermieteranteil in Prozent, Kennzahl kg je m2)
    FOR v_case IN SELECT * FROM (VALUES (2000::numeric, 0::numeric, 10.0::numeric), (5000, 30, 25.0), (12000, 95, 60.0), (2388, 0, 11.9), (2398, 10, 12.0), (2400, 10, 12.0),
                                        (10380, 80, 51.9), (10400, 95, 52.0), (3400, 20, 17.0), (3380, 10, 16.9), (4400, 30, 22.0), (9400, 80, 47.0)) c(kg, lpct, kgm2) LOOP
        UPDATE cost_items_immo SET co2_kg = v_case.kg WHERE id = v_item;
        v_r := immo_settlement_calculate(v_s, '{"as_of":"2025-03-01"}');
        PERFORM pg_temp.eq('Kennzahl ' || v_case.kg, (SELECT kg_per_m2_year FROM settlement_co2_immo WHERE settlement_id = v_s), v_case.kgm2, 0.0001);
        PERFORM pg_temp.eq('Vermieteranteil Prozent ' || v_case.kg, (SELECT landlord_pct FROM settlement_co2_immo WHERE settlement_id = v_s), v_case.lpct, 0.0001);
        PERFORM pg_temp.eq('Vermieterbetrag ' || v_case.kg, (SELECT landlord_amount FROM settlement_co2_immo WHERE settlement_id = v_s), 1000.00 * v_case.lpct / 100);
        -- Summe Mieter plus Vermieter gleich CO2-Kosten
        PERFORM pg_temp.eq('Summe aller Zeilen ' || v_case.kg, (SELECT sum(amount) FROM settlement_lines_immo WHERE settlement_id = v_s AND cost_type_code = 'co2_levy'), 1000.00);
        PERFORM pg_temp.eq('Kostenarten-Summen ' || v_case.kg, (SELECT tenant_total + landlord_total FROM settlement_cost_totals_immo WHERE settlement_id = v_s AND cost_type_code = 'co2_levy'), 1000.00);
        PERFORM pg_temp.eq('Vermieter in Summen ' || v_case.kg, (SELECT landlord_total FROM settlement_cost_totals_immo WHERE settlement_id = v_s AND cost_type_code = 'co2_levy'), 1000.00 * v_case.lpct / 100);
        -- der Vermieteranteil taucht nicht in den Mieterzeilen auf
        PERFORM pg_temp.eq('Mieter tragen den Rest ' || v_case.kg, (SELECT sum(total_costs) FROM settlement_tenants_immo WHERE settlement_id = v_s), 1000.00 - 1000.00 * v_case.lpct / 100);
        PERFORM pg_temp.eq('Mieteranteil in co2_tenant_amount ' || v_case.kg, (SELECT sum(co2_tenant_amount) FROM settlement_tenants_immo WHERE settlement_id = v_s), 1000.00 - 1000.00 * v_case.lpct / 100);
        PERFORM pg_temp.eq('Vermieteranteil in co2_landlord_amount ' || v_case.kg, (SELECT COALESCE(sum(co2_landlord_amount), 0) FROM settlement_tenants_immo WHERE settlement_id = v_s), 1000.00 * v_case.lpct / 100);
    END LOOP;

    -- mittlere Stufe im Detail (25,0 kg: 70/30, Vermieter 300,00; Mieter nach Fläche und Tagen 50:70:80 = 175,00 / 245,00 / 280,00)
    UPDATE cost_items_immo SET co2_kg = 5000 WHERE id = v_item;
    v_r := immo_settlement_calculate(v_s, '{"as_of":"2025-03-01"}');
    PERFORM pg_temp.eq('Wohnung 1', (SELECT total_costs FROM settlement_tenants_immo WHERE settlement_id = v_s AND contract_id = 96031), 175.00);
    PERFORM pg_temp.eq('Wohnung 2', (SELECT total_costs FROM settlement_tenants_immo WHERE settlement_id = v_s AND contract_id = 96032), 245.00);
    PERFORM pg_temp.eq('Wohnung 3', (SELECT total_costs FROM settlement_tenants_immo WHERE settlement_id = v_s AND contract_id = 96033), 280.00);
    PERFORM pg_temp.eq('Vermieteranteil Wohnung 3', (SELECT co2_landlord_amount FROM settlement_tenants_immo WHERE settlement_id = v_s AND contract_id = 96033), 120.00);
    IF (SELECT count(*) FROM settlement_lines_immo WHERE settlement_id = v_s AND line_kind_code = 'co2_landlord') <> 3 THEN RAISE EXCEPTION 'Zeilen des Vermieteranteils'; END IF;
    IF (SELECT stage_from_kg FROM settlement_co2_immo WHERE settlement_id = v_s) <> 22 OR (SELECT stage_to_kg FROM settlement_co2_immo WHERE settlement_id = v_s) <> 27 THEN RAISE EXCEPTION 'Stufe'; END IF;
    -- Rechenweg als Daten: Erläuterung nennt Kosten, Anteil, Schlüssel
    IF EXISTS (SELECT 1 FROM settlement_lines_immo WHERE settlement_id = v_s AND part_role_code = 'co2' AND (explanation IS NULL OR key_total IS NULL OR basis_amount IS NULL)) THEN RAISE EXCEPTION 'Rechenweg fehlt'; END IF;
    -- Pflichtangaben für das Mieterblatt
    v_tn := (SELECT id FROM settlement_tenants_immo WHERE settlement_id = v_s AND contract_id = 96033);
    v_r := immo_co2_disclosure(v_tn);
    IF NOT (v_r ->> 'has_co2')::boolean OR NOT (v_r ->> 'complete')::boolean THEN RAISE EXCEPTION 'Pflichtangaben: %', v_r; END IF;
    IF (v_r -> 'groups' -> 0 ->> 'kg_per_m2_year')::numeric <> 25.0 OR (v_r -> 'groups' -> 0 ->> 'tenant_pct')::numeric <> 70 OR (v_r -> 'groups' -> 0 ->> 'stage_from_kg')::numeric <> 22
       OR (v_r ->> 'tenant_co2_amount')::numeric <> 280.00 OR (v_r ->> 'landlord_co2_amount')::numeric <> 120.00 THEN RAISE EXCEPTION 'Pflichtangaben falsch: %', v_r; END IF;
    -- Neuberechnung ist idempotent
    v_r := immo_settlement_calculate(v_s, '{"as_of":"2025-03-01"}');
    v_r := immo_settlement_calculate(v_s, '{"as_of":"2025-03-01"}');
    IF (SELECT count(*) FROM settlement_co2_immo WHERE settlement_id = v_s) <> 1 OR (SELECT count(*) FROM settlement_lines_immo WHERE settlement_id = v_s AND cost_type_code = 'co2_levy') <> 6 THEN
        RAISE EXCEPTION 'Neuberechnung nicht idempotent';
    END IF;
    -- Der Platzhalterbefund CO2-NOT-SPLIT entfällt, weil aufgeteilt wurde
    IF EXISTS (SELECT 1 FROM settlement_calc_findings_immo WHERE settlement_id = v_s AND rule_code = 'CO2-NOT-SPLIT') THEN RAISE EXCEPTION 'CO2-NOT-SPLIT trotz Aufteilung'; END IF;
    RAISE NOTICE 'OK 240-s6-co2-stufen';
END
$$;
ROLLBACK;
