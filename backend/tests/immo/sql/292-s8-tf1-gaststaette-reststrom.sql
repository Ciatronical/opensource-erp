-- 292-s8-tf1-gaststaette-reststrom.sql: Referenzfall TF1 (Gaststätte trägt den Reststrom, Jahr 2024) über immo_setup_building, Profil replica auf den Cent, danach Profil legal mit Befundliste
-- Frei erfundene Bezeichnungen (Gaststätte, Wohnung 1 bis 3, Mieter A bis D); Beträge und Zählerstände stammen aus dem Abnahmefall.
\set VERBOSITY terse
BEGIN;
CREATE FUNCTION pg_temp.eq(p_name text, p_is numeric, p_should numeric, p_tol numeric DEFAULT 0.0051) RETURNS void LANGUAGE plpgsql AS $f$
BEGIN
    IF p_is IS NULL OR abs(p_is - p_should) > p_tol THEN RAISE EXCEPTION '% : ist % soll %', p_name, p_is, p_should; END IF;
END
$f$;
CREATE FUNCTION pg_temp.rd(p_code text, p_date date, p_val numeric) RETURNS void LANGUAGE plpgsql AS $f$
DECLARE v_reg integer;
BEGIN
    SELECT r.id INTO v_reg FROM meter_registers_immo r JOIN meter_devices_immo d ON d.id = r.device_id JOIN meter_points_immo m ON m.id = d.meter_point_id
     WHERE m.code = p_code ORDER BY d.valid_from DESC, r.is_primary DESC, r.id LIMIT 1;
    IF v_reg IS NULL THEN RAISE EXCEPTION 'kein Register für %', p_code; END IF;
    PERFORM immo_save_reading(jsonb_build_object('register_id', v_reg, 'reading_date', p_date, 'value', p_val, 'reading_kind_code', 'read'));
END $f$;
-- Ergebnis je Mieter (Vertragsnummer) und Kostenartengruppe
CREATE FUNCTION pg_temp.amt(p_s integer, p_contract text, p_cts text[]) RETURNS numeric LANGUAGE sql AS $f$
    SELECT COALESCE(sum(l.amount), 0) FROM settlement_lines_immo l JOIN settlement_tenants_immo t ON t.id = l.settlement_tenant_id JOIN contracts_immo c ON c.id = t.contract_id
     WHERE l.settlement_id = p_s AND c.contract_no = p_contract AND l.cost_type_code = ANY (p_cts) $f$;
CREATE FUNCTION pg_temp.tot(p_s integer, p_contract text) RETURNS numeric LANGUAGE sql AS $f$
    SELECT t.total_costs FROM settlement_tenants_immo t JOIN contracts_immo c ON c.id = t.contract_id WHERE t.settlement_id = p_s AND c.contract_no = p_contract $f$;
DO $$
DECLARE
    v jsonb; v_grp integer; v_owner integer; v_s integer; v_r jsonb; v_rule integer; v_part integer; v_ct text; v_u record;
    v_ids jsonb; v_cG integer; v_c1 integer; v_c2 integer; v_c3 integer; v_n integer; v_legal numeric[];
BEGIN
    PERFORM set_config('oserp.employee_id', '1119', true);
    DELETE FROM user_scopes_immo;
    v := immo_setup_building($j${"tag":"T292","effective_from":"2024-01-01",
 "owner":{"name":"Muster Hausverwaltung","code":"T292-OWN"},
 "bank_accounts":[{"purpose_code":"general","iban":"DE00 0000 0000 0000 0000 00","bank_name":"Musterbank"}],
 "plot":{"name":"Grundstück Musterstrasse 1","street":"Musterstrasse 1","city":"Musterstadt","parcels":[{"parcel_no":"1/1","area_m2":1200}]},
 "building":{"code":"T292-H1","name":"Haus Musterstrasse 1","building_type_code":"apartment_building","street":"Musterstrasse 1","city":"Musterstadt","year_built":1930,
  "heating":{"heating_type_code":"gas_boiler","consumption_share_pct":50},
  "units":[
   {"ref":"G","name":"Gaststätte","unit_no":"G","unit_type_code":"restaurant","usable_area":223,"billing_area":223,"persons":0,"custom_share":487,
    "lease":{"contract_no":"T292-MV-G","valid_from":"2023-01-01","vat_option":false,"rent_net":1500,"tenants":[{"name":"Mieter A GmbH"}],"prepayments":[{"settlement_kind":"operating_costs","amount":1100}]}},
   {"ref":"W1","name":"Wohnung 1","unit_no":"1","unit_type_code":"apartment","living_area":49,"billing_area":49,"persons":1,"custom_share":107,
    "lease":{"contract_no":"T292-MV-1","valid_from":"2023-01-01","rent_net":400,"tenants":[{"name":"Mieter B"}],"prepayments":[{"settlement_kind":"operating_costs","amount":60}]}},
   {"ref":"W2","name":"Wohnung 2","unit_no":"2","unit_type_code":"apartment","living_area":66,"billing_area":66,"persons":2,"custom_share":144,
    "lease":{"contract_no":"T292-MV-2","valid_from":"2023-01-01","rent_net":500,"tenants":[{"name":"Mieter C"}],"prepayments":[{"settlement_kind":"operating_costs","amount":325}]}},
   {"ref":"W3","name":"Wohnung 3","unit_no":"3","unit_type_code":"apartment","living_area":120,"billing_area":120,"persons":4,"custom_share":262,
    "lease":{"contract_no":"T292-MV-3","valid_from":"2023-01-01","rent_net":700,"tenants":[{"name":"Mieter D"}],"prepayments":[{"settlement_kind":"operating_costs","amount":541}]}},
   {"ref":"WS","name":"Werkstatt","unit_no":"WS","unit_type_code":"workshop","usable_area":90,"billing_area":90,"occupancy_status_code":"owner_use"}
  ],
  "media":[{"medium":"electricity","main":{"key":"ELT-H","serial_no":"T292-E-H","initial_reading":{"date":"2023-12-31","value":0}},
            "unit_meters":[{"unit":"W1","key":"ELT-W1","serial_no":"T292-E-W1","estimate_method_code":"scale_to_period","estimate_params":{"days_override":42,"target_days":365}},
                           {"unit":"W2","key":"ELT-W2","serial_no":"T292-E-W2","estimate_method_code":"scale_to_period","estimate_params":{"days_override":42,"target_days":365}},
                           {"unit":"W3","key":"ELT-W3","serial_no":"T292-E-W3","estimate_method_code":"scale_to_period","estimate_params":{"days_override":42,"target_days":365}}],
            "rest_to":"G","warn_residual_pct":50}],
  "cost_types":["property_tax","water_supply","sewage","heating_fuel","lighting_common","waste","chimney_sweep","antenna","insurance_building","settlement_service_fee"]
 }}$j$::jsonb);
    IF (v ->> 'ok') IS DISTINCT FROM 'true' THEN RAISE EXCEPTION 'Setup: %', v; END IF;
    v_ids := v -> 'ids';
    v_grp := (v_ids #>> '{billing_groups,108}')::integer;
    v_grp := (SELECT (jsonb_each_text(v_ids -> 'billing_groups')).value::integer LIMIT 1);
    v_owner := (v_ids ->> 'owner_id')::integer;
    v_cG := (v_ids #>> '{contracts,G}')::integer; v_c1 := (v_ids #>> '{contracts,W1}')::integer; v_c2 := (v_ids #>> '{contracts,W2}')::integer; v_c3 := (v_ids #>> '{contracts,W3}')::integer;

    -- Ablesungen: Hauptzähler Jahresverbrauch 19.907 kWh, Zwischenzähler nur aus 2025 (Hochrechnung auf 365 Tage mit 42 Tagen in der nachgestellten Praxis)
    PERFORM pg_temp.rd('ELT-H', DATE '2024-12-31', 19907);
    PERFORM pg_temp.rd('ELT-W2', DATE '2025-10-15', 75208); PERFORM pg_temp.rd('ELT-W2', DATE '2025-11-27', 75653);
    PERFORM pg_temp.rd('ELT-W1', DATE '2025-10-15', 1929);  PERFORM pg_temp.rd('ELT-W1', DATE '2025-11-27', 1973);
    PERFORM pg_temp.rd('ELT-W3', DATE '2025-10-15', 33058); PERFORM pg_temp.rd('ELT-W3', DATE '2025-11-27', 33367);

    -- Heizung: Verteilung nach den gerundeten Anteilen D (Kennzahl custom_share), wie in der Tabelle des Vermieters
    UPDATE heating_configs_immo SET extra = COALESCE(extra, '{}'::jsonb) || '{"replica_heating":"area","base_metric":"custom_share"}'::jsonb WHERE building_id = (v_ids #>> '{building_ids,0}')::integer;

    -- Verteilregeln des Profils replica
    FOR v_ct IN SELECT unnest(ARRAY['property_tax', 'water_supply', 'sewage']) LOOP
        INSERT INTO alloc_rules_immo (billing_group_id, cost_type_code, name, valid_from, calc_profile_code) VALUES (v_grp, v_ct, 'Vorwegabzug 27 Prozent Werkstatt, Rest nach D', '2024-01-01', 'replica') RETURNING id INTO v_rule;
        INSERT INTO alloc_rule_parts_immo (rule_id, sort, part_role_code, share_kind_code, share_value, key_type_code, direct_unit_id, direct_recipient_kind_code)
            VALUES (v_rule, 10, 'pre_deduction', 'pct_of_original', 27, 'direct', (v_ids #>> '{units,WS}')::integer, 'owner_use');
        INSERT INTO alloc_rule_parts_immo (rule_id, sort, share_kind_code, key_type_code, key_text) VALUES (v_rule, 20, 'remainder', 'fixed_weights', 'feste Anteile D') RETURNING id INTO v_part;
        INSERT INTO alloc_rule_part_weights_immo (part_id, unit_id, weight, valid_from) VALUES (v_part, (v_ids #>> '{units,G}')::integer, 0.487, '2024-01-01'), (v_part, (v_ids #>> '{units,W1}')::integer, 0.107, '2024-01-01'),
            (v_part, (v_ids #>> '{units,W2}')::integer, 0.144, '2024-01-01'), (v_part, (v_ids #>> '{units,W3}')::integer, 0.262, '2024-01-01');
    END LOOP;
    FOR v_ct IN SELECT unnest(ARRAY['chimney_sweep', 'insurance_building']) LOOP
        INSERT INTO alloc_rules_immo (billing_group_id, cost_type_code, name, valid_from, calc_profile_code) VALUES (v_grp, v_ct, 'Nach D', '2024-01-01', 'replica') RETURNING id INTO v_rule;
        INSERT INTO alloc_rule_parts_immo (rule_id, sort, share_kind_code, key_type_code) VALUES (v_rule, 10, 'remainder', 'fixed_weights') RETURNING id INTO v_part;
        INSERT INTO alloc_rule_part_weights_immo (part_id, unit_id, weight, valid_from) VALUES (v_part, (v_ids #>> '{units,G}')::integer, 0.487, '2024-01-01'), (v_part, (v_ids #>> '{units,W1}')::integer, 0.107, '2024-01-01'),
            (v_part, (v_ids #>> '{units,W2}')::integer, 0.144, '2024-01-01'), (v_part, (v_ids #>> '{units,W3}')::integer, 0.262, '2024-01-01');
    END LOOP;
    INSERT INTO alloc_rules_immo (billing_group_id, cost_type_code, name, valid_from, calc_profile_code) VALUES (v_grp, 'lighting_common', 'Strom nach Verbrauch, Gaststätte trägt den Rest', '2024-01-01', 'replica') RETURNING id INTO v_rule;
    INSERT INTO alloc_rule_parts_immo (rule_id, sort, share_kind_code, key_type_code, meter_class_code) VALUES (v_rule, 10, 'remainder', 'consumption', 'electricity_unit');
    INSERT INTO alloc_rules_immo (billing_group_id, cost_type_code, name, valid_from, calc_profile_code) VALUES (v_grp, 'waste', 'Müll je Person', '2024-01-01', 'replica') RETURNING id INTO v_rule;
    INSERT INTO alloc_rule_parts_immo (rule_id, sort, share_kind_code, key_type_code, metric_type_code, time_weighted) VALUES (v_rule, 10, 'remainder', 'metric', 'persons', true);
    INSERT INTO alloc_rules_immo (billing_group_id, cost_type_code, name, valid_from, calc_profile_code) VALUES (v_grp, 'antenna', 'Satellit je Einheit', '2024-01-01', 'replica') RETURNING id INTO v_rule;
    INSERT INTO alloc_rule_parts_immo (rule_id, sort, share_kind_code, key_type_code, time_weighted) VALUES (v_rule, 10, 'remainder', 'equal', false) RETURNING id INTO v_part;
    INSERT INTO alloc_rule_part_scopes_immo (part_id, unit_id, is_included, reason, valid_from) VALUES (v_part, (v_ids #>> '{units,WS}')::integer, false, 'Werkstatt ist keine Partei der Abrechnung', '2024-01-01');
    INSERT INTO alloc_rules_immo (billing_group_id, cost_type_code, name, valid_from, calc_profile_code) VALUES (v_grp, 'settlement_service_fee', 'Abrechnungsleistung 75 je Einheit', '2024-01-01', 'replica') RETURNING id INTO v_rule;
    INSERT INTO alloc_rule_parts_immo (rule_id, sort, share_kind_code, key_type_code, flat_amount, time_weighted) VALUES (v_rule, 10, 'remainder', 'flat_per_unit', 75, false) RETURNING id INTO v_part;
    INSERT INTO alloc_rule_part_scopes_immo (part_id, unit_id, is_included, reason, valid_from) VALUES (v_part, (v_ids #>> '{units,WS}')::integer, false, 'Werkstatt ist keine Partei der Abrechnung', '2024-01-01');

    -- Kosten 2024 (Summe 25.779,36)
    INSERT INTO cost_items_immo (cost_type_code, billing_group_id, title, period_from, period_to, amount_gross, status_code) VALUES
        ('property_tax', v_grp, 'Grundsteuer 2024', '2024-01-01', '2024-12-31', 1898.28, 'confirmed'),
        ('water_supply', v_grp, 'Wasser 2024', '2024-01-01', '2024-12-31', 570.93, 'confirmed'),
        ('sewage', v_grp, 'Abwasser 2024', '2024-01-01', '2024-12-31', 1109.86, 'confirmed'),
        ('heating_fuel', v_grp, 'Gas 2024', '2024-01-01', '2024-12-31', 10087.99, 'confirmed'),
        ('lighting_common', v_grp, 'Strom 2024', '2024-01-01', '2024-12-31', 9451.00, 'confirmed'),
        ('waste', v_grp, 'Müll 2024', '2024-01-01', '2024-12-31', 368.98, 'confirmed'),
        ('chimney_sweep', v_grp, 'Schornsteinfeger 2024', '2024-01-01', '2024-12-31', 240.00, 'confirmed'),
        ('antenna', v_grp, 'Satellitenanlage 2024', '2024-01-01', '2024-12-31', 480.00, 'confirmed'),
        ('insurance_building', v_grp, 'Gebäudeversicherung 2024', '2024-01-01', '2024-12-31', 1272.32, 'confirmed'),
        ('settlement_service_fee', v_grp, 'Abrechnungsleistung 2024', '2024-01-01', '2024-12-31', 300.00, 'confirmed');
    PERFORM pg_temp.eq('Kostensumme', (SELECT sum(amount_gross) FROM cost_items_immo WHERE billing_group_id = v_grp), 25779.36);

    INSERT INTO settlements_immo (billing_group_id, settlement_kind_code, owner_id, period_from, period_to, calc_profile_code, time_basis_code, costs_gross)
        VALUES (v_grp, 'operating_costs', v_owner, '2024-01-01', '2024-12-31', 'replica', 'months', true) RETURNING id INTO v_s;
    -- Handkorrekturen der früheren Praxis (Gas, Begründung dort unbekannt)
    INSERT INTO settlement_adjustments_immo (settlement_id, adjustment_kind_code, cost_type_code, contract_id, amount, pair_key, reason)
        VALUES (v_s, 'transfer', 'heating_fuel', v_cG, 1000, 'GAS', 'Umbuchung laut Tabelle des Vermieters; Begründung unbekannt'),
               (v_s, 'transfer', 'heating_fuel', v_c1, -1000, 'GAS', 'Umbuchung laut Tabelle des Vermieters; Begründung unbekannt');
    v_r := immo_settlement_calculate(v_s, '{"as_of":"2026-01-09"}');
    -- Vorauszahlung Mieter B (Wohnung 2): Tabelle 3.900,98 gegen Vertragsposition 3.900,00
    UPDATE settlement_tenants_immo SET prepay_manual_corr = 0.98, prepay_manual_reason = 'Tabelle des Vermieters 3.900,98, Vertragsposition 3.900,00' WHERE settlement_id = v_s AND contract_id = v_c2;
    v_r := immo_settlement_calculate(v_s, '{"as_of":"2026-01-09"}');

    -- Sollzahlen der Tabelle (replica), Toleranz 0,01 je Zeile
    PERFORM pg_temp.eq('Gaststätte gesamt', pg_temp.tot(v_s, 'T292-MV-G'), 14275.30, 0.011);
    PERFORM pg_temp.eq('Wohnung 1 gesamt', pg_temp.tot(v_s, 'T292-MV-1'), 950.04, 0.011);
    PERFORM pg_temp.eq('Wohnung 2 gesamt', pg_temp.tot(v_s, 'T292-MV-2'), 4183.11, 0.011);
    PERFORM pg_temp.eq('Wohnung 3 gesamt', pg_temp.tot(v_s, 'T292-MV-3'), 5404.55, 0.011);
    PERFORM pg_temp.eq('Summe der Anteile', (SELECT sum(total_costs) FROM settlement_tenants_immo WHERE settlement_id = v_s AND contract_id IS NOT NULL), 24813.01, 0.051);
    PERFORM pg_temp.eq('Grundsteuer G', pg_temp.amt(v_s, 'T292-MV-G', ARRAY['property_tax']), 674.86, 0.011);
    PERFORM pg_temp.eq('Grundsteuer W1', pg_temp.amt(v_s, 'T292-MV-1', ARRAY['property_tax']), 148.27, 0.011);
    PERFORM pg_temp.eq('Grundsteuer W2', pg_temp.amt(v_s, 'T292-MV-2', ARRAY['property_tax']), 199.55, 0.011);
    PERFORM pg_temp.eq('Grundsteuer W3', pg_temp.amt(v_s, 'T292-MV-3', ARRAY['property_tax']), 363.07, 0.011);
    PERFORM pg_temp.eq('Wasser+Abwasser G', pg_temp.amt(v_s, 'T292-MV-G', ARRAY['water_supply', 'sewage']), 597.54, 0.021);
    PERFORM pg_temp.eq('Wasser+Abwasser W1', pg_temp.amt(v_s, 'T292-MV-1', ARRAY['water_supply', 'sewage']), 131.29, 0.021);
    PERFORM pg_temp.eq('Wasser+Abwasser W2', pg_temp.amt(v_s, 'T292-MV-2', ARRAY['water_supply', 'sewage']), 176.68, 0.021);
    PERFORM pg_temp.eq('Wasser+Abwasser W3', pg_temp.amt(v_s, 'T292-MV-3', ARRAY['water_supply', 'sewage']), 321.47, 0.021);
    PERFORM pg_temp.eq('Gas G (mit Korrektur +1.000)', pg_temp.amt(v_s, 'T292-MV-G', ARRAY['heating', 'heating_fuel']), 5912.85, 0.011);
    PERFORM pg_temp.eq('Gas W1 (mit Korrektur -1.000)', pg_temp.amt(v_s, 'T292-MV-1', ARRAY['heating', 'heating_fuel']), 79.41, 0.011);
    PERFORM pg_temp.eq('Gas W2', pg_temp.amt(v_s, 'T292-MV-2', ARRAY['heating']), 1452.67, 0.011);
    PERFORM pg_temp.eq('Gas W3', pg_temp.amt(v_s, 'T292-MV-3', ARRAY['heating']), 2643.05, 0.011);
    PERFORM pg_temp.eq('Strom G (Rest)', pg_temp.amt(v_s, 'T292-MV-G', ARRAY['lighting_common']), 6158.56, 0.011);
    PERFORM pg_temp.eq('Strom W1', pg_temp.amt(v_s, 'T292-MV-1', ARRAY['lighting_common']), 181.54, 0.011);
    PERFORM pg_temp.eq('Strom W2', pg_temp.amt(v_s, 'T292-MV-2', ARRAY['lighting_common']), 1836.01, 0.011);
    PERFORM pg_temp.eq('Strom W3', pg_temp.amt(v_s, 'T292-MV-3', ARRAY['lighting_common']), 1274.89, 0.011);
    PERFORM pg_temp.eq('Müll G', pg_temp.amt(v_s, 'T292-MV-G', ARRAY['waste']), 0, 0.011);
    PERFORM pg_temp.eq('Müll W1', pg_temp.amt(v_s, 'T292-MV-1', ARRAY['waste']), 52.71, 0.011);
    PERFORM pg_temp.eq('Müll W2', pg_temp.amt(v_s, 'T292-MV-2', ARRAY['waste']), 105.42, 0.011);
    PERFORM pg_temp.eq('Müll W3', pg_temp.amt(v_s, 'T292-MV-3', ARRAY['waste']), 210.85, 0.011);
    PERFORM pg_temp.eq('Schornsteinfeger G', pg_temp.amt(v_s, 'T292-MV-G', ARRAY['chimney_sweep']), 116.88, 0.011);
    PERFORM pg_temp.eq('Versicherung G', pg_temp.amt(v_s, 'T292-MV-G', ARRAY['insurance_building']), 619.62, 0.011);
    PERFORM pg_temp.eq('Versicherung W3', pg_temp.amt(v_s, 'T292-MV-3', ARRAY['insurance_building']), 333.35, 0.011);
    PERFORM pg_temp.eq('Satellit je Partei', pg_temp.amt(v_s, 'T292-MV-2', ARRAY['antenna']), 120.00);
    PERFORM pg_temp.eq('Abrechnungsleistung je Partei', pg_temp.amt(v_s, 'T292-MV-2', ARRAY['settlement_service_fee']), 75.00);
    -- Zähler: Hochrechnung mit 42 Tagen auf 365, Rest = Hauptzähler minus Zwischenzähler
    PERFORM pg_temp.eq('Strom Rest kWh', (SELECT quantity FROM settlement_meter_values_immo mv JOIN meter_points_immo mp ON mp.id = mv.meter_point_id WHERE mv.settlement_id = v_s AND mv.segment_id IS NULL AND mp.point_kind_code = 'virtual'), 12972.00, 0.01);
    PERFORM pg_temp.eq('Strom Wohnung 2 kWh', (SELECT quantity FROM settlement_meter_values_immo mv JOIN meter_points_immo mp ON mp.id = mv.meter_point_id WHERE mv.settlement_id = v_s AND mv.segment_id IS NULL AND mp.code = 'ELT-W2'), 3867.26, 0.01);
    -- Vorauszahlungen und Salden
    PERFORM pg_temp.eq('Vorauszahlung G', (SELECT prepay_used FROM settlement_tenants_immo WHERE settlement_id = v_s AND contract_id = v_cG), 13200.00);
    PERFORM pg_temp.eq('Vorauszahlung W1', (SELECT prepay_used FROM settlement_tenants_immo WHERE settlement_id = v_s AND contract_id = v_c1), 720.00);
    PERFORM pg_temp.eq('Vorauszahlung W2 mit Korrektur', (SELECT prepay_used FROM settlement_tenants_immo WHERE settlement_id = v_s AND contract_id = v_c2), 3900.98);
    PERFORM pg_temp.eq('Vorauszahlung W3', (SELECT prepay_used FROM settlement_tenants_immo WHERE settlement_id = v_s AND contract_id = v_c3), 6492.00);
    PERFORM pg_temp.eq('Saldo G', (SELECT balance FROM settlement_tenants_immo WHERE settlement_id = v_s AND contract_id = v_cG), 1075.30, 0.011);
    PERFORM pg_temp.eq('Saldo W1', (SELECT balance FROM settlement_tenants_immo WHERE settlement_id = v_s AND contract_id = v_c1), 230.04, 0.011);
    PERFORM pg_temp.eq('Saldo W2', (SELECT balance FROM settlement_tenants_immo WHERE settlement_id = v_s AND contract_id = v_c2), 282.13, 0.011);
    PERFORM pg_temp.eq('Saldo W3', (SELECT balance FROM settlement_tenants_immo WHERE settlement_id = v_s AND contract_id = v_c3), -1087.45, 0.011);
    -- Werkstatt trägt 27 Prozent von Grundsteuer, Wasser, Abwasser (966,35)
    PERFORM pg_temp.eq('Vorwegabzug Werkstatt', (SELECT sum(pre_deduction_total) FROM settlement_cost_totals_immo WHERE settlement_id = v_s), 966.35, 0.011);
    -- Befunde, die der Fall erzeugen muss (das Soll bleibt unverändert)
    FOREACH v_ct IN ARRAY ARRAY['COST-NOT-ALLOCABLE-RESIDENTIAL', 'HEATING-NOT-CONSUMPTION-BASED', 'ADJUSTMENT-WITHOUT-BASIS', 'PREPAYMENT-MANUAL-CORRECTION', 'CO2-NOT-SPLIT', 'CLAIM-CAPPED', 'SETTLEMENT-DEADLINE-EXCEEDED', 'CALC-PROFILE-REPLICA'] LOOP NULL; END LOOP;
    v_r := immo_compliance_run('settlement', v_s, 'manual', '{"as_of":"2026-01-09"}');
    FOREACH v_ct IN ARRAY ARRAY['COST-NOT-ALLOCABLE-RESIDENTIAL', 'HEATING-NOT-CONSUMPTION-BASED', 'ADJUSTMENT-WITHOUT-BASIS', 'PREPAYMENT-MANUAL-CORRECTION', 'CO2-NOT-SPLIT', 'CLAIM-CAPPED', 'SETTLEMENT-DEADLINE-EXCEEDED'] LOOP
        IF NOT EXISTS (SELECT 1 FROM jsonb_array_elements(v_r -> 'findings') f WHERE f ->> 'rule_code' = v_ct) THEN RAISE EXCEPTION 'Befund % fehlt in der Rechtsprüfung', v_ct; END IF;
    END LOOP;
    IF (SELECT count(*) FROM settlement_calc_findings_immo WHERE settlement_id = v_s AND rule_code IN ('residual_pct_high', 'estimated_reading_used', 'reading_days_overridden')) < 3 THEN
        RAISE EXCEPTION 'Befunde zu Rest, Schätzung und überschriebenen Tagen fehlen: %', (SELECT jsonb_agg(DISTINCT rule_code) FROM settlement_calc_findings_immo WHERE settlement_id = v_s); END IF;
    IF NOT (SELECT claim_capped FROM settlement_tenants_immo WHERE settlement_id = v_s AND contract_id = v_c1) OR (SELECT claim_capped FROM settlement_tenants_immo WHERE settlement_id = v_s AND contract_id = v_cG) THEN
        RAISE EXCEPTION 'Kappung nur bei den Wohnungen erwartet'; END IF;
    -- Festschreiben ohne Bestätigung scheitert
    BEGIN
        PERFORM immo_settlement_finalize(v_s);
        RAISE EXCEPTION 'Festschreiben ohne Bestätigung dürfte nicht gehen';
    EXCEPTION WHEN OTHERS THEN
        IF position('IMMO_BLOCKED' IN SQLERRM) = 0 AND position('blocked' IN SQLERRM) = 0 AND position('nicht festgeschrieben' IN SQLERRM) = 0 THEN RAISE EXCEPTION 'falsche Ablehnung: %', SQLERRM; END IF;
    END;
    -- Profil legal auf denselben Daten: rechnet durch und weist aus, was anders wäre
    CREATE TEMP TABLE t292_replica ON COMMIT DROP AS SELECT contract_id, total_costs, balance FROM settlement_tenants_immo WHERE settlement_id = v_s AND contract_id IS NOT NULL;
    UPDATE settlements_immo SET calc_profile_code = 'legal' WHERE id = v_s;
    v_r := immo_settlement_calculate(v_s, '{"as_of":"2026-01-09"}');
    IF (SELECT count(*) FROM settlement_tenants_immo t JOIN t292_replica r ON r.contract_id = t.contract_id WHERE t.settlement_id = v_s AND t.total_costs IS DISTINCT FROM r.total_costs) < 4 THEN
        RAISE EXCEPTION 'Profil legal müsste bei allen vier Mietern ein anderes Ergebnis liefern'; END IF;
    PERFORM pg_temp.eq('legal: Abrechnungsleistung trägt der Vermieter', (SELECT landlord_total FROM settlement_cost_totals_immo WHERE settlement_id = v_s AND cost_type_code = 'settlement_service_fee'), 300.00);
    PERFORM pg_temp.eq('legal: Summe der Kosten bleibt erhalten', (SELECT sum(amount) FROM settlement_lines_immo WHERE settlement_id = v_s AND line_kind_code NOT IN ('adjustment')), 25779.36 - 0, 0.05);
    IF EXISTS (SELECT 1 FROM settlement_calc_findings_immo WHERE settlement_id = v_s AND rule_code = 'CALC-PROFILE-REPLICA') THEN RAISE EXCEPTION 'Profilbefund replica im Profil legal'; END IF;
    PERFORM pg_temp.eq('legal: Werkstatt trägt den Flächenanteil an der Grundsteuer', (SELECT landlord_total FROM settlement_cost_totals_immo WHERE settlement_id = v_s AND cost_type_code = 'property_tax'), 1898.28 * 90 / 548, 0.02);

    -- zurück auf replica: Befunde bestätigen (mit Begründung) und festschreiben
    UPDATE settlements_immo SET calc_profile_code = 'replica' WHERE id = v_s;
    v_r := immo_settlement_calculate(v_s, '{"as_of":"2026-01-09"}');
    PERFORM pg_temp.eq('replica erneut: Gaststätte', pg_temp.tot(v_s, 'T292-MV-G'), 14275.30, 0.011);
    v_r := immo_compliance_run('settlement', v_s, 'manual', '{"as_of":"2026-01-09"}');
    FOR v_n IN SELECT (f ->> 'id')::integer FROM jsonb_array_elements(v_r -> 'findings') f WHERE f ->> 'status_code' = 'open' AND (f ->> 'confirmable')::boolean AND (f ->> 'severity_code') IN ('blocking', 'warning') LOOP
        PERFORM immo_compliance_confirm(v_n, 'Abweichung der früheren Praxis, im Abnahmetest TF1 bewusst nachgestellt');
    END LOOP;
    -- offene Klärungspunkte des Setups (Schlüssel Wasser ohne Zähler): im Fall durch die Regeln der Tabelle entschieden
    FOR v_n IN SELECT c.id FROM clarifications_immo c JOIN clarification_statuses_immo st ON st.code = c.status_code AND st.is_open LOOP
        PERFORM immo_clarification_dismiss(v_n, 'Schlüssel durch die nachgestellte Praxis (feste Anteile D) entschieden');
    END LOOP;
    v_r := immo_compliance_gate('settlement', v_s);
    IF NOT (v_r ->> 'can_finalize')::boolean THEN RAISE EXCEPTION 'Tor nach Bestätigung noch zu: %', (SELECT string_agg(x ->> 'rule_code' || ': ' || (x ->> 'message'), E'\n') FROM jsonb_array_elements(v_r -> 'blocking') x); END IF;
    v_r := immo_settlement_finalize(v_s, NULL, '[]'::jsonb);
    IF (v_r ->> 'ok')::boolean IS DISTINCT FROM true THEN RAISE EXCEPTION 'Festschreiben: %', v_r; END IF;
    IF NOT (SELECT is_locked AND status_code = 'final' FROM settlements_immo WHERE id = v_s) THEN RAISE EXCEPTION 'Abrechnung nicht gesperrt'; END IF;
    -- Sollstellung des Saldos genau einmal: Nachzahlung nur bei der Gaststätte (Wohnungen nach Fristablauf gekappt), Guthaben bleibt
    PERFORM pg_temp.eq('Sollstellung Gaststätte', (SELECT gross_amount FROM charges_immo WHERE settlement_id = v_s AND contract_id = v_cG), 1075.31, 0.011);
    PERFORM pg_temp.eq('Sollstellung Wohnung 1 gekappt', (SELECT gross_amount FROM charges_immo WHERE settlement_id = v_s AND contract_id = v_c1), 0);
    PERFORM pg_temp.eq('Sollstellung Wohnung 3 Guthaben', (SELECT gross_amount FROM charges_immo WHERE settlement_id = v_s AND contract_id = v_c3), -1087.45, 0.011);
    RAISE NOTICE 'OK 292-s8-tf1-gaststaette-reststrom';
END
$$;
ROLLBACK;
