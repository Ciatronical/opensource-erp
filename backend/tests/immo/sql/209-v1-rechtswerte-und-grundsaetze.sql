-- 209-v1-rechtswerte-und-grundsaetze.sql: unabhängige Prüfung (Kürzel v1) der Rechtswerte gegen den Gesetzestext und der Grundsätze des Abrechnungskerns.
-- Gesetzestext (gesetze-im-internet.de): HeizkostenV §§ 5, 7, 8, 9, 9a, 12; CO2KostAufG Anlage; BetrKV § 2; BGB § 556. Neutrale Daten.
\set VERBOSITY terse
BEGIN;
DO $$
DECLARE r record; v numeric; n integer;
BEGIN
    -- CO2KostAufG, Anlage: zehn Stufen (kg CO2 je m2 und Jahr von, Mieter, Vermieter)
    FOR r IN SELECT * FROM (VALUES (0,100,0),(12,90,10),(17,80,20),(22,70,30),(27,60,40),(32,50,50),(37,40,60),(42,30,70),(47,20,80),(52,5,95)) x(f,t,l) LOOP
        IF NOT EXISTS (SELECT 1 FROM co2_stages_immo WHERE model_code = 'residential_stages' AND from_kg = r.f AND tenant_pct = r.t AND landlord_pct = r.l AND valid_from <= '2023-01-01') THEN
            RAISE EXCEPTION 'CO2-Stufe ab % kg fehlt oder falsch', r.f;
        END IF;
    END LOOP;
    SELECT count(*) INTO n FROM co2_stages_immo WHERE model_code = 'residential_stages';
    IF n <> 10 THEN RAISE EXCEPTION 'Stufenzahl %', n; END IF;
    IF (SELECT fixed_tenant_pct FROM co2_models_immo WHERE code = 'non_residential_half') <> 50 THEN RAISE EXCEPTION 'Nichtwohngebäude hälftig (§ 8)'; END IF;
    -- HeizkostenV und BGB: Werte aus den Rechtsparametern
    FOR r IN SELECT * FROM (VALUES ('heating.heating_consumption_share_min',50),('heating.heating_consumption_share_max',70),('heating.consumption_share_mandatory_pct',70),
            ('heating.hotwater_consumption_share_min',50),('heating.hotwater_consumption_share_max',70),('heating.hw_energy_factor',2.5),('heating.hw_cold_water_temp_c',10),
            ('heating.hw_area_kwh_per_m2',32),('heating.estimate_area_limit_pct',25),('heating.cut_not_consumption_based_pct',15),('heating.cut_no_remote_reading_pct',3),
            ('heating.cut_co2_missing_pct',3),('immo.556.settlement_deadline_months',12),('immo.556.objection_months',12),('tax.tax35a_household_rate_pct',20),
            ('tax.tax35a_household_max_eur',4000),('tax.tax35a_craftsman_max_eur',1200)) x(k,w) LOOP
        v := immo_p1_legal_num(r.k, '2025-06-01');
        IF v <> r.w THEN RAISE EXCEPTION 'Rechtsparameter % ist % statt %', r.k, v, r.w; END IF;
    END LOOP;
    IF NOT EXISTS (SELECT 1 FROM legal_params_immo WHERE param_type_code = 'heating.remote_retrofit_deadline' AND value_date = '2026-12-31') THEN RAISE EXCEPTION 'Frist Fernablesbarkeit (§ 5 Abs. 3 HeizkostenV)'; END IF;
    -- BetrKV § 2 Nr. 1 bis 17 sind umlagefähig, Verwaltung und Instandhaltung (§ 1 Abs. 2) nicht
    FOR r IN SELECT code FROM cost_types_immo WHERE betrkv_no BETWEEN '1' AND '9' OR betrkv_no IN ('10','11','12','13','14','16','17') LOOP
        IF NOT immo_p1_ct_allocable(r.code, 'residential', '2023-06-01') AND r.code NOT IN ('cable_broadband') THEN RAISE EXCEPTION 'Kostenart % muss bei Wohnraum umlagefähig sein', r.code; END IF;
    END LOOP;
    FOR r IN SELECT code FROM cost_types_immo WHERE code IN ('management_fee','repairs','reserve','bank_fees','settlement_service_fee','ground_lease_rent','co2_landlord') LOOP
        IF immo_p1_ct_allocable(r.code, 'residential', '2025-06-01') THEN RAISE EXCEPTION 'Kostenart % darf bei Wohnraum nicht umlagefähig sein', r.code; END IF;
    END LOOP;
    -- Kabelgebühren: bis 30.06.2024 umlagefähig, ab 01.07.2024 nicht mehr; Betriebsstrom der Verteilanlage bleibt umlagefähig
    IF NOT immo_p1_ct_allocable('cable_broadband', 'residential', '2024-06-30') OR immo_p1_ct_allocable('cable_broadband', 'residential', '2024-07-01') THEN RAISE EXCEPTION 'Kabelgebühren zeitlich'; END IF;
    IF NOT immo_p1_ct_allocable('cable_broadband_power', 'residential', '2024-07-01') THEN RAISE EXCEPTION 'Betriebsstrom Verteilanlage'; END IF;
    -- Gradtagszahlen ergeben zusammen 1000 Promille
    SELECT sum(permille * (month_to - month_from + 1) / (month_to - month_from + 1)) INTO v FROM degree_day_shares_immo;
    IF v <> 1000 THEN RAISE EXCEPTION 'Gradtage Summe %', v; END IF;
END
$$;
-- Grundsatz: Gutschrift (negativer Beleg) mindert die Kosten, ohne als nicht umlagefähig zu gelten
DO $$
DECLARE v_s integer;
BEGIN
    INSERT INTO parties_immo (id, party_type_code) VALUES (609001, 'company'), (609002, 'natural_person');
    INSERT INTO party_names_immo (party_id, name_kind_code, name, valid_from) VALUES (609001, 'legal', 'Muster Verwaltung 609', '2000-01-01'), (609002, 'legal', 'Mieter A', '2000-01-01');
    INSERT INTO owners_immo (id, party_id, short_name, valid_from) VALUES (609001, 609001, 'Muster 609', '2000-01-01');
    INSERT INTO buildings_immo (id, name, building_type_code, valid_from) VALUES (609010, 'Haus 609', 'apartment_building', '2000-01-01');
    INSERT INTO billing_groups_immo (id, code, name, billing_group_type_code, owner_id, valid_from) VALUES (609030, 'V1-609', 'Kreis 609', 'building', 609001, '2000-01-01');
    INSERT INTO billing_group_members_immo (billing_group_id, building_id, valid_from) VALUES (609030, 609010, '2000-01-01');
    INSERT INTO units_immo (id, building_id, name, unit_type_code, valid_from) VALUES (609101, 609010, 'Wohnung 1', 'apartment', '2000-01-01'), (609102, 609010, 'Wohnung 2', 'apartment', '2000-01-01');
    INSERT INTO unit_metrics_immo (unit_id, metric_type_code, value, valid_from) VALUES (609101, 'living_area', 50, '2000-01-01'), (609102, 'living_area', 50, '2000-01-01');
    INSERT INTO contracts_immo (id, contract_type_code, owner_id, status_code, valid_from, contract_no, due_rule_code, due_day) VALUES (609501, 'lease_residential', 609001, 'active', '2020-01-01', 'V1-609', 'in_advance_first', 1);
    INSERT INTO leases_immo (contract_id, usage_class_code) VALUES (609501, 'residential');
    INSERT INTO contract_objects_immo (contract_id, unit_id, object_role_code, valid_from) VALUES (609501, 609101, 'main', '2020-01-01');
    INSERT INTO contract_parties_immo (contract_id, party_id, role_type_code, is_primary, valid_from) VALUES (609501, 609002, 'tenant', true, '2020-01-01');
    INSERT INTO cost_items_immo (cost_type_code, billing_group_id, title, period_from, period_to, amount_gross, status_code) VALUES
        ('property_tax', 609030, 'Grundsteuer', '2024-01-01', '2024-12-31', 1000.00, 'confirmed'), ('property_tax', 609030, 'Gutschrift', '2024-01-01', '2024-12-31', -200.00, 'confirmed'),
        ('management_fee', 609030, 'Verwaltung', '2024-01-01', '2024-12-31', 300.00, 'confirmed');
    INSERT INTO settlements_immo (id, billing_group_id, settlement_kind_code, owner_id, period_from, period_to) VALUES (609040, 609030, 'operating_costs', 609001, '2024-01-01', '2024-12-31') RETURNING id INTO v_s;
    PERFORM immo_settlement_calculate(v_s, '{"as_of":"2025-03-01"}');
    IF (SELECT allocable_total FROM settlement_cost_totals_immo WHERE settlement_id = v_s AND cost_type_code = 'property_tax') <> 800.00 THEN RAISE EXCEPTION 'Gutschrift: allocable_total %', (SELECT allocable_total FROM settlement_cost_totals_immo WHERE settlement_id = v_s AND cost_type_code = 'property_tax'); END IF;
    -- Mieter A und Leerstand Wohnung 2 tragen je 400,00 Grundsteuer; Verwaltung (nicht umlagefähig) nie in Mieterzeilen
    IF (SELECT total_costs FROM settlement_tenants_immo WHERE settlement_id = v_s AND contract_id = 609501) <> 400.00 THEN RAISE EXCEPTION 'Mieter A falsch'; END IF;
    IF EXISTS (SELECT 1 FROM settlement_lines_immo l WHERE l.settlement_id = v_s AND l.cost_type_code = 'management_fee' AND l.recipient_kind_code = 'tenant') THEN RAISE EXCEPTION 'nicht umlagefähige Kosten in Mieterzeile'; END IF;
    IF (SELECT landlord_total FROM settlement_cost_totals_immo WHERE settlement_id = v_s AND cost_type_code = 'management_fee') <> 300.00 THEN RAISE EXCEPTION 'Verwaltung muss beim Vermieter bleiben'; END IF;
    -- Leerstand im Profil legal beim Vermieter
    IF (SELECT sum(amount) FROM settlement_lines_immo WHERE settlement_id = v_s AND cost_type_code = 'property_tax' AND recipient_kind_code = 'vacancy') <> 400.00 THEN RAISE EXCEPTION 'Leerstand muss der Vermieter tragen'; END IF;
    RAISE NOTICE 'OK 209-v1-rechtswerte-und-grundsaetze';
END
$$;
ROLLBACK;
