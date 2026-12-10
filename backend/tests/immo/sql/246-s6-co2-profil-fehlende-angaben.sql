-- 246-s6-co2-profil-fehlende-angaben.sql: CO2-Kostenaufteilung (s6): Profil replica (frühere Praxis ohne Aufteilung, Kürzungsrecht 3 Prozent), fehlende Fläche, fehlende Stufe,
-- gewähltes Modell keine Aufteilung, Selbstversorgung, Fernwärme (Abgrenzung BEHG und EU-Emissionshandel), eigene Versorgung einer Einheit als eigene Gruppe. Neutrale Daten.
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
 DECLARE v_s integer; v_r jsonb; v_item integer; v_item2 integer; v_cfg integer; v_st integer; v_stage record;
BEGIN
    INSERT INTO parties_immo (id, party_type_code) VALUES (9660, 'company'), (9661, 'natural_person'), (9662, 'natural_person'), (9663, 'natural_person');
    INSERT INTO party_names_immo (party_id, name_kind_code, name, valid_from) VALUES (9660, 'legal', 'Muster Verwaltung 9660', '2000-01-01'), (9661, 'legal', 'Mieter A', '2000-01-01'), (9662, 'legal', 'Mieter B', '2000-01-01'), (9663, 'legal', 'Mieter C', '2000-01-01');
    INSERT INTO owners_immo (id, party_id, short_name, valid_from) VALUES (9660, 9660, 'Muster 9660', '2000-01-01');
    INSERT INTO buildings_immo (id, name, building_type_code, valid_from) VALUES (96600, 'Haus 9660', 'apartment_building', '2000-01-01');
    INSERT INTO billing_groups_immo (id, code, name, billing_group_type_code, owner_id, valid_from) VALUES (96603, 'S6-9660', 'Kreis 9660', 'building', 9660, '2000-01-01');
    INSERT INTO billing_group_members_immo (billing_group_id, building_id, valid_from) VALUES (96603, 96600, '2000-01-01');
    INSERT INTO units_immo (id, building_id, name, unit_type_code, valid_from) VALUES (966001, 96600, 'Wohnung 1', 'apartment', '2000-01-01'), (966002, 96600, 'Wohnung 2', 'apartment', '2000-01-01'), (966003, 96600, 'Wohnung 3', 'apartment', '2000-01-01');
    INSERT INTO unit_metrics_immo (metric_type_code, unit_id, value, valid_from) VALUES ('living_area', 966001, 50, '2000-01-01'), ('living_area', 966002, 70, '2000-01-01'), ('living_area', 966003, 80, '2000-01-01');
    INSERT INTO contracts_immo (id, contract_type_code, owner_id, status_code, valid_from, contract_no, due_rule_code, due_day) VALUES (966031, 'lease_residential', 9660, 'active', '2020-01-01', 'S6-9660-1', 'in_advance_first', 1), (966032, 'lease_residential', 9660, 'active', '2020-01-01', 'S6-9660-2', 'in_advance_first', 1), (966033, 'lease_residential', 9660, 'active', '2020-01-01', 'S6-9660-3', 'in_advance_first', 1);
    INSERT INTO leases_immo (contract_id, usage_class_code) VALUES (966031, 'residential'), (966032, 'residential'), (966033, 'residential');
    INSERT INTO contract_objects_immo (contract_id, unit_id, object_role_code, valid_from) VALUES (966031, 966001, 'main', '2020-01-01'), (966032, 966002, 'main', '2020-01-01'), (966033, 966003, 'main', '2020-01-01');
    INSERT INTO contract_parties_immo (contract_id, party_id, role_type_code, is_primary, valid_from) VALUES (966031, 9661, 'tenant', true, '2020-01-01'), (966032, 9662, 'tenant', true, '2020-01-01'), (966033, 9663, 'tenant', true, '2020-01-01');
    INSERT INTO cost_items_immo (cost_type_code, billing_group_id, title, period_from, period_to, amount_gross, co2_kg, status_code)
        VALUES ('co2_levy', 96603, 'CO2-Kosten 2024', '2024-01-01', '2024-12-31', 1000.00, 5000, 'confirmed') RETURNING id INTO v_item;
    INSERT INTO settlements_immo (id, billing_group_id, settlement_kind_code, owner_id, period_from, period_to) VALUES (96604, 96603, 'operating_costs', 9660, '2024-01-01', '2024-12-31') RETURNING id INTO v_s;
    -- 1. Rechenprofil replica: frühere Praxis ohne Aufteilung; die Mieter tragen alles, Befund und Kürzungsrecht (3 Prozent des Heizkostenanteils)
    UPDATE settlements_immo SET calc_profile_code = 'replica' WHERE id = v_s;
    v_r := immo_settlement_calculate(v_s, '{"as_of":"2025-03-01"}');
    IF (SELECT is_split FROM settlement_co2_immo WHERE settlement_id = v_s) OR (SELECT not_split_reason FROM settlement_co2_immo WHERE settlement_id = v_s) <> 'profile_replica' THEN RAISE EXCEPTION 'replica'; END IF;
    PERFORM pg_temp.eq('replica Mieter tragen alles', (SELECT sum(total_costs) FROM settlement_tenants_immo WHERE settlement_id = v_s), 1000.00);
    PERFORM pg_temp.eq('replica Vermieter nichts', (SELECT landlord_total FROM settlement_cost_totals_immo WHERE settlement_id = v_s AND cost_type_code = 'co2_levy'), 0);
    IF NOT EXISTS (SELECT 1 FROM settlement_calc_findings_immo WHERE settlement_id = v_s AND rule_code = 'CO2-NOT-SPLIT') OR NOT EXISTS (SELECT 1 FROM settlement_calc_findings_immo WHERE settlement_id = v_s AND rule_code = 'CO2-DISCLOSURE-MISSING') THEN
        RAISE EXCEPTION 'replica Befunde';
    END IF;
    -- Kürzungsrecht je Mieter: 3 Prozent von 1000,00 nach Fläche und Tagen (50:70:80): 7,50 / 10,50 / 12,00
    PERFORM pg_temp.eq('Kürzung Prozent', (SELECT cut_pct FROM settlement_tenants_immo WHERE settlement_id = v_s AND contract_id = 966031), 3, 0.0001);
    PERFORM pg_temp.eq('Kürzung 1', (SELECT cut_amount FROM settlement_tenants_immo WHERE settlement_id = v_s AND contract_id = 966031), 7.50);
    PERFORM pg_temp.eq('Kürzung 3', (SELECT cut_amount FROM settlement_tenants_immo WHERE settlement_id = v_s AND contract_id = 966033), 12.00);
    IF (SELECT count(*) FROM settlement_calc_findings_immo WHERE settlement_id = v_s AND rule_code = 'CO2-CUT-RIGHT') <> 3 THEN RAISE EXCEPTION 'Kürzungsbefunde'; END IF;
    IF (SELECT complete FROM jsonb_to_record(immo_co2_disclosure((SELECT id FROM settlement_tenants_immo WHERE settlement_id = v_s AND contract_id = 966031))) AS x(complete boolean)) THEN RAISE EXCEPTION 'Pflichtangaben unvollständig erwartet'; END IF;
    UPDATE settlements_immo SET calc_profile_code = 'legal' WHERE id = v_s;

    -- 2. fehlende Fläche: keine Einstufung möglich, CO2-Kosten nicht aufgeteilt, Befunde und Kürzungsrecht
    DELETE FROM unit_metrics_immo WHERE unit_id IN (966001, 966002, 966003);
    v_r := immo_settlement_calculate(v_s, '{"as_of":"2025-03-01"}');
    IF (SELECT not_split_reason FROM settlement_co2_immo WHERE settlement_id = v_s) <> 'missing_data' THEN RAISE EXCEPTION 'fehlende Fläche'; END IF;
    IF NOT EXISTS (SELECT 1 FROM settlement_calc_findings_immo WHERE settlement_id = v_s AND rule_code = 'CO2-DATA-MISSING') THEN RAISE EXCEPTION 'Befund fehlende Angaben'; END IF;
    PERFORM pg_temp.eq('ohne Fläche gleiche Teile', (SELECT total_costs FROM settlement_tenants_immo WHERE settlement_id = v_s AND contract_id = 966031), 333.34);
    INSERT INTO unit_metrics_immo (metric_type_code, unit_id, value, valid_from) VALUES ('living_area', 966001, 50, '2000-01-01'), ('living_area', 966002, 70, '2000-01-01'), ('living_area', 966003, 80, '2000-01-01');

    -- 3. fehlende Stufe in der Stufentabelle
    SELECT * INTO v_stage FROM co2_stages_immo WHERE model_code = 'residential_stages' AND from_kg = 22;
    DELETE FROM co2_stages_immo WHERE id = v_stage.id;
    v_r := immo_settlement_calculate(v_s, '{"as_of":"2025-03-01"}');
    IF (SELECT not_split_reason FROM settlement_co2_immo WHERE settlement_id = v_s) <> 'stage_missing' OR NOT EXISTS (SELECT 1 FROM settlement_calc_findings_immo WHERE settlement_id = v_s AND rule_code = 'CO2-STAGE-MISSING') THEN RAISE EXCEPTION 'Stufe fehlt'; END IF;
    INSERT INTO co2_stages_immo (model_code, from_kg, to_kg, tenant_pct, landlord_pct, legal_ref, valid_from) VALUES (v_stage.model_code, v_stage.from_kg, v_stage.to_kg, v_stage.tenant_pct, v_stage.landlord_pct, v_stage.legal_ref, v_stage.valid_from);

    -- 4. Konfiguration: Modell keine Aufteilung (ausdrücklich gewählt) und Selbstversorgung des Mieters
    INSERT INTO heating_configs_immo (building_id, heating_type_code, fuel_medium_code, co2_model_code, valid_from) VALUES (96600, 'gas_boiler', 'gas', 'none', '2000-01-01') RETURNING id INTO v_cfg;
    v_r := immo_settlement_calculate(v_s, '{"as_of":"2025-03-01"}');
    IF (SELECT not_split_reason FROM settlement_co2_immo WHERE settlement_id = v_s) <> 'model_none' THEN RAISE EXCEPTION 'Modell none: %', (SELECT not_split_reason FROM settlement_co2_immo WHERE settlement_id = v_s); END IF;
    UPDATE heating_configs_immo SET co2_model_code = NULL, co2_tenant_self_supplied = true WHERE id = v_cfg;
    v_r := immo_settlement_calculate(v_s, '{"as_of":"2025-03-01"}');
    IF (SELECT not_split_reason FROM settlement_co2_immo WHERE settlement_id = v_s) <> 'self_supplied' OR NOT EXISTS (SELECT 1 FROM settlement_calc_findings_immo WHERE settlement_id = v_s AND rule_code = 'CO2-SELF-SUPPLIED') THEN RAISE EXCEPTION 'Selbstversorgung'; END IF;
    IF EXISTS (SELECT 1 FROM settlement_calc_findings_immo WHERE settlement_id = v_s AND rule_code = 'CO2-CUT-RIGHT') THEN RAISE EXCEPTION 'Selbstversorgung: kein Kürzungsrecht'; END IF;

    -- 5. Fernwärme: Abgrenzung des CO2-Preises offen (Befund), EU-Emissionshandel (nicht aufgeteilt, Hinweis), BEHG (aufgeteilt)
    UPDATE heating_configs_immo SET co2_tenant_self_supplied = false, heating_type_code = 'district_heat', fuel_medium_code = 'district_heat' WHERE id = v_cfg;
    v_r := immo_settlement_calculate(v_s, '{"as_of":"2025-03-01"}');
    IF NOT EXISTS (SELECT 1 FROM settlement_calc_findings_immo WHERE settlement_id = v_s AND rule_code = 'CO2-SCOPE-UNKNOWN' AND severity_code = 'warning') THEN RAISE EXCEPTION 'Fernwärme Abgrenzung offen'; END IF;
    INSERT INTO building_co2_settings_immo (building_id, emission_scope_code, valid_from) VALUES (96600, 'eu_ets', '2000-01-01') RETURNING id INTO v_st;
    v_r := immo_settlement_calculate(v_s, '{"as_of":"2025-03-01"}');
    IF (SELECT not_split_reason FROM settlement_co2_immo WHERE settlement_id = v_s) <> 'not_covered' OR NOT EXISTS (SELECT 1 FROM settlement_calc_findings_immo WHERE settlement_id = v_s AND rule_code = 'CO2-SCOPE-NOT-COVERED') THEN RAISE EXCEPTION 'EU-Emissionshandel'; END IF;
    IF EXISTS (SELECT 1 FROM settlement_calc_findings_immo WHERE settlement_id = v_s AND rule_code IN ('CO2-CUT-RIGHT', 'CO2-SCOPE-UNKNOWN')) THEN RAISE EXCEPTION 'EU-Emissionshandel: keine Kürzung'; END IF;
    PERFORM pg_temp.eq('EU-Emissionshandel: Mieter tragen', (SELECT sum(total_costs) FROM settlement_tenants_immo WHERE settlement_id = v_s), 1000.00);
    UPDATE building_co2_settings_immo SET emission_scope_code = 'behg' WHERE id = v_st;
    v_r := immo_settlement_calculate(v_s, '{"as_of":"2025-03-01"}');
    PERFORM pg_temp.eq('BEHG aufgeteilt', (SELECT landlord_amount FROM settlement_co2_immo WHERE settlement_id = v_s), 300.00);
    IF EXISTS (SELECT 1 FROM settlement_calc_findings_immo WHERE settlement_id = v_s AND rule_code = 'CO2-SCOPE-UNKNOWN') THEN RAISE EXCEPTION 'BEHG: Abgrenzung geklärt'; END IF;
    DELETE FROM building_co2_settings_immo WHERE id = v_st;
    DELETE FROM heating_configs_immo WHERE id = v_cfg;

    -- 6. eigene Versorgung einer Einheit (Etagenheizung): eigene Gruppe mit der Wohnung als Bezugsfläche: 800 kg / 50 m2 = 16,0: 90/10, Vermieter 30,00 von 300,00
    INSERT INTO cost_items_immo (cost_type_code, unit_id, title, period_from, period_to, amount_gross, co2_kg, status_code)
        VALUES ('co2_levy', 966001, 'CO2-Kosten Etagenheizung Wohnung 1', '2024-01-01', '2024-12-31', 300.00, 800, 'confirmed') RETURNING id INTO v_item2;
    v_r := immo_settlement_calculate(v_s, '{"as_of":"2025-03-01"}');
    IF (SELECT count(*) FROM settlement_co2_immo WHERE settlement_id = v_s) <> 2 THEN RAISE EXCEPTION 'zwei Gruppen erwartet: %', (SELECT jsonb_agg(to_jsonb(c)) FROM settlement_co2_immo c WHERE settlement_id = v_s); END IF;
    PERFORM pg_temp.eq('Gruppe Etage Vermieter', (SELECT landlord_amount FROM settlement_co2_immo WHERE settlement_id = v_s AND direct_unit_id = 966001), 30.00);
    PERFORM pg_temp.eq('Gruppe Etage Kennzahl', (SELECT kg_per_m2_year FROM settlement_co2_immo WHERE settlement_id = v_s AND direct_unit_id = 966001), 16.0, 0.0001);
    PERFORM pg_temp.eq('Gruppe Haus Vermieter', (SELECT landlord_amount FROM settlement_co2_immo WHERE settlement_id = v_s AND direct_unit_id IS NULL), 300.00);
    PERFORM pg_temp.eq('Summe aller Zeilen', (SELECT sum(amount) FROM settlement_lines_immo WHERE settlement_id = v_s AND cost_type_code = 'co2_levy'), 1300.00);
    PERFORM pg_temp.eq('Vermieter gesamt', (SELECT landlord_total FROM settlement_cost_totals_immo WHERE settlement_id = v_s AND cost_type_code = 'co2_levy'), 330.00);
    -- die Etagenheizung der Wohnung 1 trägt nur Wohnung 1: 270,00 plus deren Anteil 7/10... der Hausgruppe nach Fläche und Tagen (50 von 200 von 700,00 = 175,00)
    PERFORM pg_temp.eq('Wohnung 1', (SELECT total_costs FROM settlement_tenants_immo WHERE settlement_id = v_s AND contract_id = 966031), 445.00);
    RAISE NOTICE 'OK 246-s6-co2-profil-fehlende-angaben';
END
$$;
ROLLBACK;
