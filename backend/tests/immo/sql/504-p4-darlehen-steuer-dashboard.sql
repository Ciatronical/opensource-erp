-- 504-p4-darlehen-steuer-dashboard.sql: Paket 4: Zinsbindungs-Radar, Sondertilgungsfenster, Umschuldungsvergleich, Darlehensstatus, Grundbuch, Erhaltungsaufwand § 82b,
-- Anlage-V-Zuarbeit, Steuerlauf, AfA-Lauf, Finanz-Dashboard. Frei erfundene Daten.
\set VERBOSITY terse
BEGIN;
CREATE FUNCTION pg_temp.expect_fail(p_sql text, p_fragment text DEFAULT NULL) RETURNS void LANGUAGE plpgsql AS $f$
BEGIN
    BEGIN
        EXECUTE p_sql;
    EXCEPTION WHEN OTHERS THEN
        IF p_fragment IS NOT NULL AND position(p_fragment IN SQLERRM) = 0 THEN
            RAISE EXCEPTION 'Falsche Ablehnung: % (erwartet: %)', SQLERRM, p_fragment;
        END IF;
        RETURN;
    END;
    RAISE EXCEPTION 'Erwartete Ablehnung blieb aus: %', left(p_sql, 150);
END
$f$;
CREATE FUNCTION pg_temp.mk_loan(p_owner integer, p_amount numeric, p_rate numeric, p_disb date, p_fixed date) RETURNS integer LANGUAGE plpgsql AS $f$
DECLARE v_id integer;
BEGIN
    INSERT INTO contracts_immo (contract_type_code, title, owner_id, valid_from) VALUES ('loan_in', 'Testdarlehen', p_owner, p_disb) RETURNING id INTO v_id;
    INSERT INTO loans_immo (contract_id, loan_type_code, nominal_amount, first_instalment_on) VALUES (v_id, 'annuity_loan', p_amount, (p_disb + interval '1 month')::date);
    INSERT INTO loan_terms_immo (loan_id, rate_nominal, interest_method_code, repayment_type_code, initial_repayment_pct, is_variable_rate, fixed_rate_until, special_repay_pct_pa, valid_from)
    VALUES (v_id, p_rate, 'thirty_360', 'annuity', 2.0, false, p_fixed, 5, p_disb);
    INSERT INTO loan_disbursements_immo (loan_id, disbursed_on, amount) VALUES (v_id, p_disb, p_amount);
    RETURN v_id;
END
$f$;
DO $$
DECLARE
    r jsonb; v_o integer := 97001; v_b integer := 97001; L1 integer; L2 integer; v_cx integer; v_cx2 integer; v_yr integer := EXTRACT(year FROM CURRENT_DATE)::integer; v_base integer; v_grp text; v_sheet integer; v_en integer; v_acq integer;
BEGIN
    INSERT INTO parties_immo (id, party_type_code) VALUES (97001, 'natural_person');
    INSERT INTO owners_immo (id, party_id, short_name, valid_from) VALUES (97001, 97001, 'Test Finanzen', '2000-01-01');
    INSERT INTO buildings_immo (id, code, name, building_type_code, year_built, valid_from) VALUES (97001, 'B97', 'Haus Probeweg 2', 'apartment_building', 1995, '2000-01-01');

    -- Zinsbindungs-Radar: L1 endet in 6 Monaten, L2 in 5 Jahren
    L1 := pg_temp.mk_loan(v_o, 300000, 3.6, (CURRENT_DATE - interval '4 years 6 months')::date, (CURRENT_DATE + interval '6 months')::date);
    L2 := pg_temp.mk_loan(v_o, 100000, 2.0, (CURRENT_DATE - interval '1 year')::date, (CURRENT_DATE + interval '5 years')::date);
    INSERT INTO loan_object_shares_immo (loan_id, building_id, share_pct, deductible_pct, valid_from) VALUES (L1, v_b, 100, 100, CURRENT_DATE - 2000), (L2, v_b, 100, 100, CURRENT_DATE - 2000);
    r := immo_loan_fix_radar(jsonb_build_object('owner_id', v_o, 'months', 12));
    IF (r ->> 'count')::integer <> 1 OR (r -> 'loans' -> 0 ->> 'loan_id')::integer <> L1 OR r -> 'loans' -> 0 ->> 'status' <> 'urgent' THEN RAISE EXCEPTION 'Radar: %', r; END IF;
    r := immo_loan_fix_radar(jsonb_build_object('owner_id', v_o, 'months', 72));
    IF (r ->> 'count')::integer <> 2 OR (r -> 'loans' -> 0 ->> 'loan_id')::integer <> L1 THEN RAISE EXCEPTION 'Radar 72: %', r; END IF;
    RAISE NOTICE 'OK radar';

    -- Sondertilgungsfenster: 5 Prozent von 300.000 = 15.000 je Kalenderjahr
    r := immo_loan_special_window(jsonb_build_object('loan_id', L1));
    IF NOT (r ->> 'allowed')::boolean OR (r ->> 'allowance')::numeric <> 15000 OR (r ->> 'remaining')::numeric <> 15000 THEN RAISE EXCEPTION 'Sondertilgung: %', r; END IF;
    INSERT INTO loan_installments_immo (loan_id, due_on, special_repay_amount, interest_amount, principal_amount, is_planned) VALUES (L1, make_date(v_yr, 1, 2), 4000, 0, 0, false);
    r := immo_loan_special_window(jsonb_build_object('loan_id', L1, 'on', make_date(v_yr, 6, 1)));
    IF (r ->> 'used')::numeric <> 4000 OR (r ->> 'remaining')::numeric <> 11000 THEN RAISE EXCEPTION 'Sondertilgung genutzt: %', r; END IF;
    UPDATE loan_terms_immo SET special_repay_pct_pa = NULL WHERE loan_id = L1;
    IF (immo_loan_special_window(jsonb_build_object('loan_id', L1)) ->> 'allowed')::boolean THEN RAISE EXCEPTION 'ohne Recht'; END IF;
    PERFORM pg_temp.expect_fail($q$SELECT immo_loan_special_window('{"loan_id": -1}'::jsonb)$q$, 'IMMO_LOAN_NOT_FOUND');
    RAISE NOTICE 'OK sondertilgung';

    -- Umschuldungsvergleich mit Marktzins und unverbindlicher Vorfälligkeitsschätzung
    INSERT INTO market_rates_immo (rate_type_code, rate_date, value) VALUES ('pfandbrief_yield_5y', CURRENT_DATE - 10, 2.0), ('pfandbrief_yield_5y', CURRENT_DATE - 100, 3.0);
    r := immo_loan_refinance_compare(jsonb_build_object('loan_id', L1, 'market_rate_type', 'pfandbrief_yield_5y', 'save', true,
        'offers', jsonb_build_array(jsonb_build_object('name', 'Bank A', 'rate_pct', 2.5, 'fixed_years', 10, 'repayment_pct', 2, 'fee_amount', 500))));
    IF (r ->> 'market_rate_pct')::numeric <> 2.0 THEN RAISE EXCEPTION 'Marktzins: %', r; END IF;
    IF (r -> 'prepayment_estimate' ->> 'is_binding')::boolean OR (r -> 'prepayment_estimate' ->> 'amount')::numeric <= 0 THEN RAISE EXCEPTION 'Schätzung: %', r -> 'prepayment_estimate'; END IF;
    IF (r -> 'offers' -> 0 ->> 'saving_before_prepayment')::numeric <= 0 OR (r -> 'offers' -> 0 ->> 'saving_after_prepayment_estimate')::numeric >= (r -> 'offers' -> 0 ->> 'saving_before_prepayment')::numeric THEN RAISE EXCEPTION 'Ersparnis: %', r -> 'offers'; END IF;
    IF NOT EXISTS (SELECT 1 FROM loan_prepayment_estimates_immo WHERE loan_id = L1 AND NOT is_binding) THEN RAISE EXCEPTION 'Schätzung nicht gespeichert'; END IF;
    PERFORM pg_temp.expect_fail(format($q$SELECT immo_loan_refinance_compare('{"loan_id": %s, "offers": []}'::jsonb)$q$, L1), 'IMMO_PARAM');
    RAISE NOTICE 'OK umschuldung';

    -- Darlehensstatus und Übersicht
    r := immo_loan_status(jsonb_build_object('loan_id', L1));
    IF (r ->> 'balance')::numeric <= 0 OR (r ->> 'fixation_months_left')::integer NOT BETWEEN 5 AND 6 OR jsonb_array_length(r -> 'object_shares') <> 1 THEN RAISE EXCEPTION 'Status: %', r; END IF;
    r := immo_loans_overview(jsonb_build_object('owner_id', v_o));
    IF (r ->> 'count')::integer <> 2 OR (r ->> 'total_balance')::numeric <= 0 THEN RAISE EXCEPTION 'Übersicht: %', r; END IF;
    RAISE NOTICE 'OK darlehensstatus';

    -- Grundbuch
    INSERT INTO land_register_sheets_immo (sheet_no, court_name, valid_from) VALUES ('1234', 'Amtsgericht Test', '2000-01-01') RETURNING id INTO v_sheet;
    INSERT INTO land_register_entries_immo (sheet_id, section_code, entry_no, entry_type_code, amount, valid_from) VALUES (v_sheet, 'abt2', '1', 'easement', NULL, '2000-01-01') RETURNING id INTO v_en;
    r := immo_land_register_read(jsonb_build_object('sheet_id', v_sheet));
    IF jsonb_array_length(r -> 'sheets') <> 1 OR jsonb_array_length(r -> 'sheets' -> 0 -> 'entries') <> 1 THEN RAISE EXCEPTION 'Grundbuch: %', r; END IF;
    PERFORM pg_temp.expect_fail($q$SELECT immo_land_register_read('{}'::jsonb)$q$, 'IMMO_PARAM');
    RAISE NOTICE 'OK grundbuch';

    -- Erhaltungsaufwand § 82b: 10.000 netto auf 5 Jahre ab dem Zahlungsjahr
    INSERT INTO capital_expenditures_immo (owner_id, building_id, title, class_code, amount_net, paid_on) VALUES (v_o, v_b, 'Dach', 'distributed_82b', 10000, make_date(v_yr, 3, 1)) RETURNING id INTO v_cx;
    INSERT INTO capital_expenditures_immo (owner_id, building_id, title, class_code, amount_net, paid_on) VALUES (v_o, v_b, 'Reparatur', 'immediate_deduction', 1200, make_date(v_yr, 5, 1)) RETURNING id INTO v_cx2;
    r := immo_expenditure_distribute(jsonb_build_object('expenditure_id', v_cx, 'distribution_years', 5));
    IF jsonb_array_length(r -> 'plan') <> 5 OR (r -> 'plan' -> 0 ->> 'amount')::numeric <> 2000 THEN RAISE EXCEPTION '82b Plan: %', r; END IF;
    IF immo_p4_expenditure_year(v_cx, v_yr + 4) <> 2000 OR immo_p4_expenditure_year(v_cx, v_yr + 5) <> 0 OR immo_p4_expenditure_year(v_cx2, v_yr) <> 1200 OR immo_p4_expenditure_year(v_cx2, v_yr + 1) <> 0 THEN RAISE EXCEPTION '82b Jahre'; END IF;
    PERFORM pg_temp.expect_fail(format($q$SELECT immo_expenditure_distribute('{"expenditure_id": %s, "distribution_years": 6}'::jsonb)$q$, v_cx), 'IMMO_PARAM');
    RAISE NOTICE 'OK 82b';

    -- Anlage V: AfA, Zinsen, Erhaltungsaufwand
    INSERT INTO acquisitions_immo (acquisition_kind_code, owner_id, deed_date, acquisition_date, transfer_date, purchase_price, price_land, price_building) VALUES ('purchase', v_o, '2015-03-15', '2015-03-15', '2015-05-01', 400000, 100000, 300000) RETURNING id INTO v_acq;
    INSERT INTO acquisition_objects_immo (acquisition_id, building_id, share_numerator, share_denominator) VALUES (v_acq, v_b, 1, 1);
    INSERT INTO depreciation_bases_immo (owner_id, building_id, acquisition_id, label, asset_type_code, method_code, base_amount, rate_pct, completion_year, start_date, valid_from)
    SELECT v_o, v_b, v_acq, 'Gebäude', (SELECT asset_type_code FROM depreciation_rates_immo LIMIT 1), (SELECT code FROM depreciation_methods_immo ORDER BY sort LIMIT 1), 300000, 2, 1995, '2015-05-01', '2015-05-01';
    r := immo_tax_annex_v(jsonb_build_object('owner_id', v_o, 'tax_year', v_yr));
    IF (SELECT (x ->> 'amount')::numeric FROM jsonb_array_elements(r -> 'lines') x WHERE x ->> 'group_code' = 'av_cost_maintenance') <> 1200 THEN RAISE EXCEPTION 'Anlage V Erhaltung: %', r; END IF;
    IF (SELECT (x ->> 'amount')::numeric FROM jsonb_array_elements(r -> 'lines') x WHERE x ->> 'group_code' = 'av_cost_distributed') <> 2000 THEN RAISE EXCEPTION 'Anlage V verteilt: %', r; END IF;
    IF (SELECT (x ->> 'amount')::numeric FROM jsonb_array_elements(r -> 'lines') x WHERE x ->> 'group_code' = 'av_cost_interest') <= 0 THEN RAISE EXCEPTION 'Anlage V Zinsen: %', r; END IF;
    IF (SELECT (x ->> 'amount')::numeric FROM jsonb_array_elements(r -> 'lines') x WHERE x ->> 'group_code' = 'av_cost_depreciation') <> 6000 THEN RAISE EXCEPTION 'Anlage V AfA: %', r; END IF;
    IF NOT (r -> 'missing_lines') ? 'av_cost_maintenance' THEN RAISE EXCEPTION 'Zeilen fehlen nicht gemeldet: %', r -> 'missing_lines'; END IF;
    INSERT INTO tax_form_lines_immo (form_code, tax_year, line_no, label, group_code) VALUES ('anlage_v', v_yr, '40', 'Erhaltungsaufwand', 'av_cost_maintenance');
    r := immo_tax_annex_v(jsonb_build_object('owner_id', v_o, 'tax_year', v_yr));
    IF (SELECT x ->> 'line_no' FROM jsonb_array_elements(r -> 'lines') x WHERE x ->> 'group_code' = 'av_cost_maintenance') <> '40' OR (r -> 'missing_lines') ? 'av_cost_maintenance' THEN RAISE EXCEPTION 'Zeilenzuordnung: %', r; END IF;
    r := immo_tax_form_calculate(jsonb_build_object('owner_id', v_o, 'tax_year', v_yr));
    IF (r ->> 'lines_written')::integer <> 1 OR NOT EXISTS (SELECT 1 FROM tax_form_results_immo WHERE run_id = (r ->> 'run_id')::integer AND amount = 1200) THEN RAISE EXCEPTION 'Steuerlauf: %', r; END IF;
    PERFORM pg_temp.expect_fail($q$SELECT immo_tax_annex_v('{"owner_id": 97001}'::jsonb)$q$, 'IMMO_PARAM');
    RAISE NOTICE 'OK anlage-v';

    -- AfA-Lauf mit Festschreibung
    r := immo_depreciation_run(jsonb_build_object('owner_id', v_o, 'tax_year', v_yr, 'lock', true));
    IF (r ->> 'total')::numeric <> 6000 OR (r ->> 'locked_now')::integer <> 1 THEN RAISE EXCEPTION 'AfA-Lauf: %', r; END IF;
    IF (immo_depreciation_run(jsonb_build_object('owner_id', v_o, 'tax_year', v_yr, 'lock', true)) ->> 'locked_now')::integer <> 0 THEN RAISE EXCEPTION 'AfA-Lauf doppelt'; END IF;
    RAISE NOTICE 'OK afa-lauf';

    -- Dashboard
    r := immo_finance_dashboard(jsonb_build_object('owner_id', v_o));
    IF (r ->> 'loans_count')::integer <> 2 OR (r ->> 'total_debt')::numeric <= 0 OR (r ->> 'fix_radar_count')::integer <> 1 OR r -> 'ank_watches' IS NULL THEN RAISE EXCEPTION 'Dashboard: %', r; END IF;
    RAISE NOTICE 'OK dashboard';
END
$$;
ROLLBACK;
