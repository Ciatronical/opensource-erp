-- 506-p4-regeln.sql: Paket 4: Prüfregeln (Darlehen, Erwerb, Steuer, Abschreibung, Energie, Pflichten, Versicherung, Bewerber). Frei erfundene Daten.
\set VERBOSITY terse
BEGIN;
DO $$
DECLARE
    v_o integer := 99001; v_b integer := 99001; v_a integer; v_f text; v_r jsonb; v_n integer := 0; v_loan integer; v_cert integer; v_w integer; v_app integer; v_cap integer; v_st integer; v_x jsonb;
BEGIN
    INSERT INTO parties_immo (id, party_type_code) VALUES (99001, 'natural_person');
    INSERT INTO owners_immo (id, party_id, short_name, valid_from) VALUES (99001, 99001, 'Test Regeln', '2000-01-01');
    INSERT INTO buildings_immo (id, code, name, building_type_code, year_built, valid_from) VALUES (99001, 'B99', 'Haus Regelweg 1', 'apartment_building', 1960, '2000-01-01');
    -- alle Regelfunktionen dieses Pakets: ohne Daten ruhig (leere Liste), kein Laufzeitfehler
    FOR v_f IN SELECT p.proname FROM pg_proc p WHERE p.proname ~ '^immo_rule_(acq|capex|depr|loan|lreg|tax|ptax|use_change|epc|listing|viewing|heating_check|hkv|hydraulic|legionella|smoke|insurance|warranty_claim|applicant)' AND pg_get_function_arguments(p.oid) = 'p_entity_id bigint, p_context jsonb' ORDER BY 1 LOOP
        EXECUTE format('SELECT %I(-1, ''{}''::jsonb)', v_f) INTO v_r;
        IF jsonb_typeof(v_r) <> 'array' OR jsonb_array_length(v_r) <> 0 THEN RAISE EXCEPTION 'Regel % ohne Daten: %', v_f, v_r; END IF;
        v_n := v_n + 1;
    END LOOP;
    IF v_n < 45 THEN RAISE EXCEPTION 'Zu wenige Regelfunktionen: %', v_n; END IF;
    IF (SELECT COUNT(*) FROM immo_rules_missing_functions() WHERE code ~ '^(LOAN|ACQ|DEPR|EPC|INSURANCE|TAX-RENT|LREG|CAPEX|PTAX|APPLICANT|HEATING-CHECK|HKV|HYDRAULIC|LEGIONELLA|SMOKE|WARRANTY)') <> 0 THEN RAISE EXCEPTION 'Regelfunktionen fehlen noch: %', (SELECT string_agg(code, ',') FROM immo_rules_missing_functions() WHERE code ~ '^(LOAN|ACQ|DEPR|EPC|INSURANCE|TAX-RENT|LREG|CAPEX|PTAX|APPLICANT|HEATING-CHECK|HKV|HYDRAULIC|LEGIONELLA|SMOKE|WARRANTY)'); END IF;
    RAISE NOTICE 'OK regeln-ruhig %', v_n;

    -- Erwerb: Aufteilung fehlt, dann Summe stimmt nicht, dann ok
    INSERT INTO acquisitions_immo (acquisition_kind_code, owner_id, deed_date, acquisition_date, transfer_date, purchase_price, grest_region_code) VALUES ('purchase', v_o, '2024-03-15', '2024-03-15', '2024-05-01', 400000, 'DE-BB') RETURNING id INTO v_a;
    IF jsonb_array_length(immo_rule_acq_split_missing(v_a, '{}')) <> 1 THEN RAISE EXCEPTION 'split_missing'; END IF;
    UPDATE acquisitions_immo SET price_land = 100000, price_building = 250000 WHERE id = v_a;
    IF jsonb_array_length(immo_rule_acq_split_sum(v_a, '{}')) <> 1 OR jsonb_array_length(immo_rule_acq_split_missing(v_a, '{}')) <> 0 THEN RAISE EXCEPTION 'split_sum'; END IF;
    UPDATE acquisitions_immo SET price_building = 300000 WHERE id = v_a;
    IF jsonb_array_length(immo_rule_acq_split_sum(v_a, '{}')) <> 0 THEN RAISE EXCEPTION 'split_sum ok'; END IF;
    UPDATE acquisitions_immo SET price_land = 380000, price_building = 20000 WHERE id = v_a;
    IF jsonb_array_length(immo_rule_acq_split_implausible(v_a, '{}')) <> 1 THEN RAISE EXCEPTION 'split_implausible'; END IF;
    INSERT INTO acquisition_costs_immo (acquisition_id, cost_type_code, amount, rate_pct) VALUES (v_a, 'grunderwerbsteuer', 24000, 6.0);
    IF jsonb_array_length(immo_rule_acq_grest_rate(v_a, '{}')) <> 1 THEN RAISE EXCEPTION 'grest_rate'; END IF;
    UPDATE acquisition_costs_immo SET rate_pct = 6.5 WHERE acquisition_id = v_a;
    IF jsonb_array_length(immo_rule_acq_grest_rate(v_a, '{}')) <> 0 THEN RAISE EXCEPTION 'grest_rate ok'; END IF;
    -- Spekulationsfrist
    IF jsonb_array_length(immo_rule_acq_spec_period(v_a, '{}')) <> 1 THEN RAISE EXCEPTION 'spec_period'; END IF;
    -- 82b außerhalb des Rahmens
    INSERT INTO capital_expenditures_immo (owner_id, building_id, title, class_code, amount_net, paid_on, distribution_years) VALUES (v_o, v_b, 'Dach', 'distributed_82b', 1000, '2025-01-01', 7) RETURNING id INTO v_cap;
    IF jsonb_array_length(immo_rule_capex_82b_range(v_cap, '{}')) <> 1 THEN RAISE EXCEPTION '82b range'; END IF;
    RAISE NOTICE 'OK regeln-erwerb';

    -- Darlehen: Auszahlung über dem Nennbetrag
    INSERT INTO contracts_immo (contract_type_code, title, owner_id, valid_from) VALUES ('loan_in', 'Regeldarlehen', v_o, '2020-01-01') RETURNING id INTO v_loan;
    INSERT INTO loans_immo (contract_id, loan_type_code, nominal_amount) VALUES (v_loan, 'annuity_loan', 100000);
    INSERT INTO loan_disbursements_immo (loan_id, disbursed_on, amount) VALUES (v_loan, '2020-01-02', 60000), (v_loan, '2020-02-01', 50000);
    IF jsonb_array_length(immo_rule_loan_disburse_exceeds(v_loan, '{}')) <> 1 THEN RAISE EXCEPTION 'disburse_exceeds'; END IF;
    RAISE NOTICE 'OK regeln-darlehen';

    -- Energieausweis: abgelaufen, Bedarfsausweis nötig, Registriernummer
    INSERT INTO energy_certificates_immo (building_id, scope_code, kind_code, document_id, valid_from, valid_to) VALUES (v_b, 'whole_building', 'consumption', NULL, '2010-01-01', '2020-01-01') RETURNING id INTO v_cert;
    IF jsonb_array_length(immo_rule_epc_expired(v_cert, '{}')) <> 1 THEN RAISE EXCEPTION 'epc_expired'; END IF;
    IF jsonb_array_length(immo_rule_epc_missing_rental(v_cert, '{}')) <> 1 THEN RAISE EXCEPTION 'epc_missing'; END IF;
    INSERT INTO units_immo (building_id, unit_no, name, unit_type_code, valid_from) VALUES (v_b, '1', 'WE1', 'apartment', '2000-01-01'), (v_b, '2', 'WE2', 'apartment', '2000-01-01');
    IF jsonb_array_length(immo_rule_epc_kind_demand_required(v_cert, '{}')) <> 1 THEN RAISE EXCEPTION 'epc_kind'; END IF;
    RAISE NOTICE 'OK regeln-energie';

    -- Gewährleistung, Bewerber, Grundsteuer
    INSERT INTO warranties_immo (building_id, description, basis_code, months, status_code, valid_from, valid_to) VALUES (v_b, 'Fenster', (SELECT code FROM warranty_bases_immo ORDER BY sort LIMIT 1), 60, 'running', CURRENT_DATE - 1000, CURRENT_DATE + 30) RETURNING id INTO v_w;
    IF jsonb_array_length(immo_rule_warranty_claim_deadline(v_w, '{}')) <> 1 THEN RAISE EXCEPTION 'warranty'; END IF;
    INSERT INTO applicants_immo (unit_id, contact_name, status_code, delete_after) VALUES ((SELECT id FROM units_immo WHERE building_id = v_b LIMIT 1), 'Max Muster', 'declined_by_landlord', CURRENT_DATE - 5) RETURNING id INTO v_app;
    IF jsonb_array_length(immo_rule_applicant_retention(v_app, '{}')) <> 1 THEN RAISE EXCEPTION 'applicant_retention'; END IF;
    PERFORM immo_applicants_purge(CURRENT_DATE);
    IF jsonb_array_length(immo_rule_applicant_retention(v_app, '{}')) <> 0 THEN RAISE EXCEPTION 'applicant_retention nach Löschung'; END IF;
    RAISE NOTICE 'OK regeln-betrieb';
END
$$;
ROLLBACK;
