-- 503-p4-ankauf.sql: Paket 4: Ankaufskalkulation (nachgerechnetes Beispiel), Szenarien, Vergleich, Due Diligence, Finanzierungsvergleich, Vollzugsprüfung,
-- Umwandlung Kandidat in Bestand, Kaufpreisaufteilung, Übernahmeliste, Abgrenzung. Frei erfundene Daten.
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
DO $$
DECLARE
    r jsonb; v_o integer; v_p integer; v_p2 integer; v_c jsonb; v_a integer; v_n integer; v_inq integer; v_dd integer; v_pay integer; v_bt text;
BEGIN
    INSERT INTO parties_immo (id, party_type_code) VALUES (96001, 'natural_person');
    INSERT INTO owners_immo (id, party_id, short_name, valid_from) VALUES (96001, 96001, 'Test Ankauf', '2000-01-01');
    v_o := 96001;
    v_bt := (SELECT code FROM building_types_immo ORDER BY sort LIMIT 1);

    -- Rechenkern: Kaufpreis 400.000, Nebenkosten 11,57 % = 46.280, Kaltmiete 24.000, nicht umlagefähig 3.600
    r := immo_prospect_calc_core(jsonb_build_object('purchase_price', 400000, 'grest_rate_pct', 6.5, 'notary_pct', 1.5, 'register_pct', 0.5, 'broker_pct', 3.07, 'rent_actual_year', 24000,
        'vacancy_pct', 0, 'management_cost_pct', 0, 'maintenance_per_m2', 0, 'area_m2', 100, 'non_allocable_costs', 3600, 'loan_amount', 300000, 'interest_pct', 3.5, 'repayment_pct', 2,
        'fixed_years', 10, 'marginal_tax_pct', 42, 'depreciation_rate_pct', 2, 'price_land_share_pct', 20));
    IF (r -> 'closing_costs' ->> 'total')::numeric <> 46280 THEN RAISE EXCEPTION 'Nebenkosten: %', r -> 'closing_costs'; END IF;
    IF (r ->> 'investment_total')::numeric <> 446280 THEN RAISE EXCEPTION 'Investition: %', r; END IF;
    IF (r -> 'income' ->> 'noi')::numeric <> 20400 THEN RAISE EXCEPTION 'NOI: %', r -> 'income'; END IF;
    IF (r -> 'kpis' ->> 'gross_yield_pct')::numeric <> 6.00 OR (r -> 'kpis' ->> 'price_factor')::numeric <> 16.67 OR (r -> 'kpis' ->> 'net_yield_pct')::numeric <> 4.57 THEN RAISE EXCEPTION 'Renditen: %', r -> 'kpis'; END IF;
    IF (r -> 'financing' ->> 'interest_year1')::numeric <> 10402.81 OR (r -> 'financing' ->> 'principal_year1')::numeric <> 6097.19 THEN RAISE EXCEPTION 'Zahlung Jahr 1: %', r -> 'financing'; END IF;
    IF (r -> 'kpis' ->> 'cashflow_before_tax')::numeric <> 3900.00 OR (r -> 'kpis' ->> 'dscr')::numeric <> 1.24 THEN RAISE EXCEPTION 'Cashflow: %', r -> 'kpis'; END IF;
    IF (r -> 'tax' ->> 'depreciation_year1')::numeric <> 7140.48 OR (r -> 'tax' ->> 'tax_amount')::numeric <> 1199.82 THEN RAISE EXCEPTION 'Steuer: %', r -> 'tax'; END IF;
    IF (r -> 'kpis' ->> 'equity_return_pre_tax_pct')::numeric <> 6.83 THEN RAISE EXCEPTION 'EK-Rendite: %', r -> 'kpis'; END IF;
    IF (r -> 'kpis' ->> 'neg_leverage')::boolean IS NOT FALSE THEN RAISE EXCEPTION 'negativer Leverage: %', r -> 'kpis'; END IF;
    RAISE NOTICE 'OK ankauf-kern';
    -- fehlende Sätze werden benannt, nicht erfunden
    r := immo_prospect_calc_core(jsonb_build_object('purchase_price', 100000));
    IF NOT (r -> 'missing') ? 'grest_rate_pct' OR NOT (r -> 'missing') ? 'rent_actual_year' OR (r -> 'closing_costs' ->> 'total')::numeric <> 0 THEN RAISE EXCEPTION 'missing: %', r; END IF;
    PERFORM pg_temp.expect_fail($q$SELECT immo_prospect_calc_core('{}'::jsonb)$q$, 'IMMO_PARAM');
    RAISE NOTICE 'OK ankauf-fehlend';

    -- Kandidat, Kalkulation mit Szenarien, Grunderwerbsteuer aus Rechtsparameter
    INSERT INTO prospects_immo (title, owner_id, status_code, street, city, building_type_code, year_built, living_area_m2, asking_price, rent_net_cold_yearly, acquisition_kind_code)
    VALUES ('Testhaus Nord', v_o, 'idea', 'Musterweg 1', 'Musterstadt', v_bt, 1995, 100, 400000, 24000, (SELECT code FROM acquisition_kinds_immo ORDER BY sort LIMIT 1)) RETURNING id INTO v_p;
    r := immo_prospect_calc(jsonb_build_object('prospect_id', v_p, 'inputs', jsonb_build_object('grest_region_code', 'DE-BB', 'notary_pct', 1.5, 'register_pct', 0.5, 'broker_pct', 3.07,
        'vacancy_pct', 0, 'management_cost_pct', 0, 'maintenance_per_m2', 0, 'non_allocable_costs', 3600, 'loan_amount', 300000, 'interest_pct', 3.5, 'repayment_pct', 2),
        'scenarios', jsonb_build_array(jsonb_build_object('scenario_code', 'pessimistic', 'add', jsonb_build_object('vacancy_pct', 5, 'interest_pct', 1)))));
    IF jsonb_array_length(r -> 'calcs') <> 2 THEN RAISE EXCEPTION 'Szenarien: %', r; END IF;
    IF (r -> 'calcs' -> 0 -> 'result' -> 'closing_costs' ->> 'total')::numeric <> 46280 THEN RAISE EXCEPTION 'GrESt aus Parameter: %', r -> 'calcs' -> 0 -> 'result' -> 'closing_costs'; END IF;
    IF (SELECT result_net_yield_pct FROM prospect_calcs_immo WHERE prospect_id = v_p AND scenario_code = 'base') <> 4.57 THEN RAISE EXCEPTION 'result_net_yield_pct'; END IF;
    IF (r -> 'calcs' -> 1 -> 'result' -> 'financing' ->> 'interest_pct')::numeric <> 4.5 OR (r -> 'calcs' -> 1 -> 'result' -> 'income' ->> 'vacancy_loss')::numeric <> 1200 THEN RAISE EXCEPTION 'Szenario add: %', r -> 'calcs' -> 1; END IF;
    IF (r -> 'calcs' -> 1 -> 'result' -> 'kpis' ->> 'cashflow_before_tax')::numeric >= (r -> 'calcs' -> 0 -> 'result' -> 'kpis' ->> 'cashflow_before_tax')::numeric THEN RAISE EXCEPTION 'pessimistisch nicht schlechter'; END IF;
    PERFORM immo_prospect_calc(jsonb_build_object('prospect_id', v_p, 'inputs', jsonb_build_object('grest_region_code', 'DE-BB', 'notary_pct', 1.5, 'register_pct', 0.5, 'broker_pct', 3.07,
        'vacancy_pct', 0, 'management_cost_pct', 0, 'maintenance_per_m2', 0, 'non_allocable_costs', 3600)));
    IF (SELECT COUNT(*) FROM prospect_calcs_immo WHERE prospect_id = v_p AND scenario_code = 'base') <> 1 THEN RAISE EXCEPTION 'Basisfall nicht idempotent'; END IF;
    r := immo_prospect_costs(jsonb_build_object('purchase_price', 400000, 'grest_region_code', 'DE-BB', 'notary_pct', 1.5, 'register_pct', 0.5, 'broker_pct', 3.07));
    IF (r -> 'closing_costs' ->> 'grest')::numeric <> 26000 THEN RAISE EXCEPTION 'costs: %', r; END IF;
    PERFORM pg_temp.expect_fail(format($q$SELECT immo_prospect_calc('{"prospect_id": %s, "scenarios": [{"scenario_code": "gibtsnicht"}]}'::jsonb)$q$, v_p), 'IMMO_PARAM');
    RAISE NOTICE 'OK ankauf-szenarien';

    -- Vergleich zweier Kandidaten
    INSERT INTO prospects_immo (title, owner_id, status_code, asking_price, rent_net_cold_yearly, living_area_m2) VALUES ('Testhaus Süd', v_o, 'idea', 500000, 20000, 120) RETURNING id INTO v_p2;
    PERFORM immo_prospect_calc(jsonb_build_object('prospect_id', v_p2, 'inputs', jsonb_build_object('grest_rate_pct', 6.5, 'notary_pct', 1.5, 'register_pct', 0.5, 'broker_pct', 0,
        'vacancy_pct', 0, 'management_cost_pct', 0, 'maintenance_per_m2', 0, 'non_allocable_costs', 3000)));
    r := immo_prospect_compare(jsonb_build_object('prospect_ids', jsonb_build_array(v_p, v_p2), 'metric', 'net_yield', 'name', 'Vergleich Test'));
    IF (r ->> 'best_prospect_id')::integer <> v_p OR jsonb_array_length(r -> 'rows') <> 2 THEN RAISE EXCEPTION 'Vergleich: %', r; END IF;
    IF (r -> 'rows' -> 1 ->> 'rank')::integer <> 2 THEN RAISE EXCEPTION 'Rang: %', r; END IF;
    IF NOT EXISTS (SELECT 1 FROM prospect_comparisons_immo WHERE id = (r ->> 'comparison_id')::integer) THEN RAISE EXCEPTION 'Vergleich nicht gespeichert'; END IF;
    PERFORM pg_temp.expect_fail($q$SELECT immo_prospect_compare('{"prospect_ids": [1]}'::jsonb)$q$, 'IMMO_PARAM');
    RAISE NOTICE 'OK ankauf-vergleich';

    -- Due Diligence und Risikobericht
    r := immo_prospect_dd_init(jsonb_build_object('prospect_id', v_p));
    v_n := (r ->> 'created')::integer;
    IF v_n < 1 THEN RAISE EXCEPTION 'dd_init: %', r; END IF;
    IF (immo_prospect_dd_init(jsonb_build_object('prospect_id', v_p)) ->> 'created')::integer <> 0 THEN RAISE EXCEPTION 'dd_init nicht idempotent'; END IF;
    r := immo_prospect_risk_report(jsonb_build_object('prospect_id', v_p));
    IF r ->> 'traffic_light' NOT IN ('yellow', 'red') THEN RAISE EXCEPTION 'Ampel ohne Unterlagen: %', r ->> 'traffic_light'; END IF;
    SELECT id INTO v_dd FROM prospect_dd_items_immo WHERE prospect_id = v_p ORDER BY id LIMIT 1;
    PERFORM immo_prospect_dd_set(jsonb_build_object('dd_item_id', v_dd, 'status_code', 'risk', 'finding_severity_code', 'blocking', 'finding_text', 'Baulast eingetragen', 'estimated_cost', 5000));
    PERFORM immo_prospect_dd_set(jsonb_build_object('dd_item_id', v_dd, 'finding_text', 'Baulast eingetragen'));
    IF (SELECT COUNT(*) FROM prospect_risks_immo WHERE dd_item_id = v_dd) <> 1 THEN RAISE EXCEPTION 'Risiko doppelt'; END IF;
    r := immo_prospect_risk_report(jsonb_build_object('prospect_id', v_p));
    IF r ->> 'traffic_light' <> 'red' OR (r ->> 'open_risk_cost')::numeric <> 5000 THEN RAISE EXCEPTION 'Ampel rot: %', r; END IF;
    IF (SELECT COUNT(*) FROM prospect_risk_reports_immo WHERE prospect_id = v_p) <> 2 THEN RAISE EXCEPTION 'Berichtszeilen'; END IF;
    RAISE NOTICE 'OK ankauf-due-diligence';

    -- Finanzierungsangebote
    INSERT INTO parties_immo (id, party_type_code) VALUES (96002, 'company'), (96003, 'company');
    INSERT INTO financing_inquiries_immo (prospect_id, owner_id, purchase_price, loan_wanted) VALUES (v_p, v_o, 400000, 300000) RETURNING id INTO v_inq;
    INSERT INTO financing_offers_immo (inquiry_id, lender_party_id, loan_amount, nominal_rate_pct, repayment_pct, fixed_years) VALUES (v_inq, 96002, 300000, 3.5, 2, 10);
    INSERT INTO financing_offers_immo (inquiry_id, lender_party_id, loan_amount, nominal_rate_pct, repayment_pct, fixed_years, fee_amount) VALUES (v_inq, 96003, 300000, 3.2, 2, 10, 1000);
    r := immo_financing_compare(jsonb_build_object('inquiry_id', v_inq));
    IF jsonb_array_length(r -> 'offers') <> 2 THEN RAISE EXCEPTION 'Angebote: %', r; END IF;
    IF (SELECT lender_party_id FROM financing_offers_immo WHERE id = (r ->> 'best_offer_id')::integer) <> 96003 THEN RAISE EXCEPTION 'bestes Angebot: %', r; END IF;
    IF (r -> 'offers' -> 1 ->> 'instalment_monthly')::numeric <> 1375.00 THEN RAISE EXCEPTION 'Rate: %', r -> 'offers' -> 1; END IF;
    RAISE NOTICE 'OK ankauf-finanzierung';

    -- Umwandlung Kandidat in Bestand
    INSERT INTO prospect_units_immo (prospect_id, label, area_m2, rent_net_cold, is_vacant, deposit_amount) VALUES (v_p, 'EG links', 50, 500, false, 1500), (v_p, 'OG links', 50, 500, true, NULL);
    r := immo_prospect_convert(jsonb_build_object('prospect_id', v_p, 'deed_date', '2026-03-16', 'transfer_date', '2026-05-01'));
    v_a := (r ->> 'acquisition_id')::integer;
    IF v_a IS NULL OR (r ->> 'already_converted')::boolean OR jsonb_array_length(r -> 'units') <> 2 THEN RAISE EXCEPTION 'convert: %', r; END IF;
    IF (SELECT COUNT(*) FROM ownerships_immo WHERE holder_owner_id = v_o AND (plot_id = (r ->> 'plot_id')::integer OR building_id = (r ->> 'building_id')::integer)) <> 2 THEN RAISE EXCEPTION 'Eigentum'; END IF;
    IF (SELECT COUNT(*) FROM units_immo WHERE building_id = (r ->> 'building_id')::integer) <> 2 THEN RAISE EXCEPTION 'Einheiten'; END IF;
    IF (SELECT COUNT(*) FROM acquisition_objects_immo WHERE acquisition_id = v_a) <> 4 THEN RAISE EXCEPTION 'Erwerbsobjekte'; END IF;
    IF (SELECT status_code FROM prospects_immo WHERE id = v_p) <> 'converted' THEN RAISE EXCEPTION 'Status'; END IF;
    IF (SELECT purchase_price FROM acquisitions_immo WHERE id = v_a) <> 400000 OR (SELECT acquisition_date FROM acquisitions_immo WHERE id = v_a) <> '2026-03-16' THEN RAISE EXCEPTION 'Erwerb'; END IF;
    IF (SELECT amount FROM acquisition_costs_immo WHERE acquisition_id = v_a AND cost_type_code = 'grunderwerbsteuer') <> 26000 THEN RAISE EXCEPTION 'Nebenkosten übernommen'; END IF;
    IF (immo_prospect_convert(jsonb_build_object('prospect_id', v_p)) ->> 'already_converted')::boolean IS NOT TRUE THEN RAISE EXCEPTION 'nicht idempotent'; END IF;
    IF (SELECT COUNT(*) FROM acquisitions_immo WHERE title = 'Testhaus Nord') <> 1 THEN RAISE EXCEPTION 'doppelter Erwerb'; END IF;
    PERFORM pg_temp.expect_fail(format($q$SELECT immo_prospect_reject('{"prospect_id": %s, "reason": "other"}'::jsonb)$q$, v_p), 'IMMO_PROSPECT_CONVERTED');
    RAISE NOTICE 'OK ankauf-umwandlung';

    -- Kaufpreisaufteilung
    r := immo_price_split_suggest(jsonb_build_object('acquisition_id', v_a, 'split_method_code', 'sachwert_ratio', 'land_share_pct', 20));
    IF (r ->> 'price_land')::numeric <> 80000 OR (r ->> 'price_building')::numeric <> 320000 THEN RAISE EXCEPTION 'Aufteilung: %', r; END IF;
    r := immo_price_split_suggest(jsonb_build_object('acquisition_id', v_a, 'split_method_code', 'bmf_tool', 'land_value_per_m2', 100, 'area_m2', 800, 'building_value', 320000));
    IF (r ->> 'price_land')::numeric <> 80000 THEN RAISE EXCEPTION 'bmf: %', r; END IF;
    r := immo_price_split_apply(jsonb_build_object('acquisition_id', v_a, 'split_method_code', 'sachwert_ratio', 'land_share_pct', 20));
    IF (SELECT price_building FROM acquisitions_immo WHERE id = v_a) <> 320000 OR (SELECT price_land FROM acquisition_objects_immo WHERE acquisition_id = v_a AND plot_id IS NOT NULL) <> 80000 THEN RAISE EXCEPTION 'apply'; END IF;
    PERFORM pg_temp.expect_fail(format($q$SELECT immo_price_split_apply('{"acquisition_id": %s, "split_method_code": "manual", "land_value": 500000, "building_value": 100000}'::jsonb)$q$, v_a), 'IMMO_SPLIT_INVALID');
    PERFORM pg_temp.expect_fail(format($q$SELECT immo_price_split_suggest('{"acquisition_id": %s, "split_method_code": "sachwert_ratio"}'::jsonb)$q$, v_a), 'IMMO_PARAM');
    r := immo_ank_watch_start(jsonb_build_object('acquisition_id', v_a));
    IF (r ->> 'threshold_amount')::numeric <> 53553.60 OR r ->> 'window_end' <> '2029-05-01' THEN RAISE EXCEPTION 'ank: %', r; END IF;
    PERFORM immo_ank_watch_start(jsonb_build_object('acquisition_id', v_a));
    IF (SELECT COUNT(*) FROM ank_watches_immo WHERE acquisition_id = v_a) <> 1 THEN RAISE EXCEPTION 'ank doppelt'; END IF;
    RAISE NOTICE 'OK ankauf-aufteilung';

    -- Übernahmeliste und Abgrenzung
    r := immo_acquisition_takeover_prepare(jsonb_build_object('acquisition_id', v_a));
    IF (r ->> 'created_prospect_units')::integer <> 1 THEN RAISE EXCEPTION 'Übernahme: %', r; END IF;
    IF (immo_acquisition_takeover_prepare(jsonb_build_object('acquisition_id', v_a)) ->> 'created_prospect_units')::integer <> 0 THEN RAISE EXCEPTION 'Übernahme doppelt'; END IF;
    r := immo_acquisition_proration(jsonb_build_object('acquisition_id', v_a, 'proration_kind_code', 'rent', 'period_from', '2026-05-01', 'period_to', '2026-05-31', 'total_amount', 1000, 'cutoff_date', '2026-05-11'));
    IF (r ->> 'seller_share')::numeric <> 322.58 OR (r ->> 'buyer_share')::numeric <> 677.42 THEN RAISE EXCEPTION 'Abgrenzung tagegenau: %', r; END IF;
    r := immo_acquisition_proration(jsonb_build_object('acquisition_id', v_a, 'proration_kind_code', 'rent', 'period_from', '2026-05-01', 'period_to', '2026-05-31', 'total_amount', 1000, 'cutoff_date', '2026-05-11', 'method_code', 'thirty_360'));
    IF (r ->> 'seller_share')::numeric <> 333.33 THEN RAISE EXCEPTION 'Abgrenzung 30/360: %', r; END IF;
    RAISE NOTICE 'OK ankauf-uebernahme';

    -- Vollzugsprüfung
    INSERT INTO transaction_conditions_immo (acquisition_id, condition_type_code, status_code) VALUES (v_a, 'lien_release', 'open'), (v_a, 'grest_clearance', 'open');
    INSERT INTO acquisition_payments_immo (acquisition_id, payment_kind_code, amount) VALUES (v_a, 'purchase_price', 400000) RETURNING id INTO v_pay;
    r := immo_acquisition_closing_check(jsonb_build_object('acquisition_id', v_a));
    IF (r ->> 'payment_due_allowed')::boolean OR jsonb_array_length(r -> 'open_conditions') <> 2 THEN RAISE EXCEPTION 'Vollzug offen: %', r; END IF;
    IF NOT (SELECT blocked_by_condition FROM acquisition_payments_immo WHERE id = v_pay) THEN RAISE EXCEPTION 'Zahlung nicht gesperrt'; END IF;
    UPDATE transaction_conditions_immo SET status_code = 'fulfilled', fulfilled_on = CURRENT_DATE WHERE acquisition_id = v_a;
    r := immo_acquisition_closing_check(jsonb_build_object('acquisition_id', v_a));
    IF NOT (r ->> 'payment_due_allowed')::boolean OR (SELECT blocked_by_condition FROM acquisition_payments_immo WHERE id = v_pay) THEN RAISE EXCEPTION 'Vollzug erfüllt: %', r; END IF;
    RAISE NOTICE 'OK ankauf-vollzug';

    -- Verwerfen
    INSERT INTO prospects_immo (title, owner_id, status_code, asking_price) VALUES ('Testhaus Ost', v_o, 'idea', 300000) RETURNING id INTO v_p2;
    PERFORM immo_prospect_reject(jsonb_build_object('prospect_id', v_p2, 'reason', 'price_too_high', 'reconsider_if_price_below', 250000));
    IF (SELECT status_code || rejection_reason_code FROM prospects_immo WHERE id = v_p2) <> 'rejectedprice_too_high' THEN RAISE EXCEPTION 'reject'; END IF;
    PERFORM pg_temp.expect_fail(format($q$SELECT immo_prospect_reject('{"prospect_id": %s, "reason": "unbekannt"}'::jsonb)$q$, v_p2), 'IMMO_PARAM');
    RAISE NOTICE 'OK ankauf-verwerfen';
END
$$;
ROLLBACK;
