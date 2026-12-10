-- 905-int-ankauf-bis-darlehen-ergebnis.sql: Integration (e) und (f): Kaufkandidat -> Kalkulation -> Umwandlung in Bestand -> Darlehen -> Tilgungsplan
-- -> Schuldzinsen im Ergebnis; Gewinnanzeige = Ergebnisrechnung. Frei erfundene Daten.
-- Hinweis: Die Schuldzinsen gelangen NICHT automatisch in die Ergebnisrechnung; der Test übernimmt sie als manuellen Posten (pl_entries_immo) und prüft,
-- dass Plan, Jahreszins und Ergebnis dieselbe Zahl führen (offener Punkt: automatische Übernahme).
\set VERBOSITY terse
BEGIN;
CREATE FUNCTION pg_temp.assert_eq(p_name text, p_actual anyelement, p_expected anyelement) RETURNS void LANGUAGE plpgsql AS $f$
BEGIN
    IF p_actual IS DISTINCT FROM p_expected THEN RAISE EXCEPTION 'FAIL %: erwartet %, erhalten %', p_name, p_expected, p_actual; END IF;
END $f$;
DO $$
DECLARE
    v_o integer; v_p integer; v_bt text; r jsonb; v_a integer; v_b integer; v_loan integer; s jsonb; v_int numeric; v_year integer := 2027; v_pl jsonb; v_badge jsonb;
BEGIN
    INSERT INTO parties_immo (id, party_type_code) VALUES (97001, 'natural_person');
    INSERT INTO owners_immo (id, party_id, short_name, valid_from) VALUES (97001, 97001, 'Beispiel Ankauf', '2000-01-01');
    v_o := 97001;
    v_bt := (SELECT code FROM building_types_immo ORDER BY sort LIMIT 1);
    INSERT INTO prospects_immo (title, owner_id, status_code, street, city, building_type_code, year_built, living_area_m2, asking_price, rent_net_cold_yearly, acquisition_kind_code)
    VALUES ('Beispielhaus Ost', v_o, 'idea', 'Musterweg 2', 'Musterstadt', v_bt, 1990, 100, 400000, 24000, (SELECT code FROM acquisition_kinds_immo ORDER BY sort LIMIT 1)) RETURNING id INTO v_p;
    r := immo_prospect_calc(jsonb_build_object('prospect_id', v_p, 'inputs', jsonb_build_object('grest_region_code', 'DE-BB', 'notary_pct', 1.5, 'register_pct', 0.5, 'broker_pct', 3.07,
        'vacancy_pct', 0, 'management_cost_pct', 0, 'maintenance_per_m2', 0, 'non_allocable_costs', 3600, 'loan_amount', 300000, 'interest_pct', 3.5, 'repayment_pct', 2)));
    PERFORM pg_temp.assert_eq('kalkulation', (SELECT result_net_yield_pct FROM prospect_calcs_immo WHERE prospect_id = v_p AND scenario_code = 'base'), 4.57);
    INSERT INTO prospect_units_immo (prospect_id, label, area_m2, rent_net_cold, is_vacant, deposit_amount) VALUES (v_p, 'EG', 50, 500, false, 1500), (v_p, 'OG', 50, 500, true, NULL);
    r := immo_prospect_convert(jsonb_build_object('prospect_id', v_p, 'deed_date', '2026-03-16', 'transfer_date', '2026-05-01'));
    v_a := (r ->> 'acquisition_id')::integer; v_b := (r ->> 'building_id')::integer;
    PERFORM pg_temp.assert_eq('erwerb_preis', (SELECT purchase_price FROM acquisitions_immo WHERE id = v_a), 400000::numeric);
    PERFORM pg_temp.assert_eq('einheiten', (SELECT COUNT(*) FROM units_immo WHERE building_id = v_b)::integer, 2);
    PERFORM pg_temp.assert_eq('eigentum', (SELECT COUNT(*) FROM ownerships_immo WHERE holder_owner_id = v_o AND building_id = v_b)::integer, 1);

    -- Darlehen 300.000, 3,6 Prozent, 2 Prozent Anfangstilgung, monatlich, Auszahlung 15.05.2026
    INSERT INTO contracts_immo (contract_type_code, title, owner_id, valid_from) VALUES ('loan_in', 'Darlehen Beispielhaus Ost', v_o, '2026-05-15') RETURNING id INTO v_loan;
    INSERT INTO loans_immo (contract_id, loan_type_code, nominal_amount, first_instalment_on) VALUES (v_loan, 'annuity_loan', 300000, '2026-06-15');
    INSERT INTO loan_terms_immo (loan_id, rate_nominal, interest_method_code, repayment_type_code, initial_repayment_pct, instalment_interval_code, valid_from)
    VALUES (v_loan, 3.6, 'thirty_360', 'annuity', 2.0, 'monthly', '2026-05-15');
    INSERT INTO loan_disbursements_immo (loan_id, disbursed_on, amount) VALUES (v_loan, '2026-05-15', 300000);
    s := immo_loan_schedule(v_loan);
    PERFORM pg_temp.assert_eq('rate_1', (s -> 'rows' -> 0 ->> 'instalment')::numeric, 1400.00);
    PERFORM pg_temp.assert_eq('zins_1', (s -> 'rows' -> 0 ->> 'interest')::numeric, 900.00);
    r := immo_loan_interest_year(v_loan, v_year);
    v_int := (r ->> 'interest_total')::numeric;
    IF v_int < 10000 OR v_int > 10700 THEN RAISE EXCEPTION 'Jahreszins %: %', v_year, r; END IF;
    -- Zahl aus dem Plan: Summe der Zinsen der Raten mit Fälligkeit im Jahr
    PERFORM pg_temp.assert_eq('zins_plan_summe', v_int,
        (SELECT round(sum((x ->> 'interest')::numeric), 2) FROM jsonb_array_elements(s -> 'rows') x WHERE extract(year FROM (x ->> 'due_on')::date) = v_year));

    -- Zins als Aufwand im Ergebnis
    INSERT INTO pl_entries_immo (owner_id, building_id, category_code, label, amount_gross, amount_net, period_from, period_to, cash_date)
    VALUES (v_o, v_b, 'interest_expense', 'Schuldzinsen Plan', v_int, v_int, make_date(v_year, 1, 1), make_date(v_year, 12, 31), make_date(v_year, 12, 31));
    v_pl := immo_pl(v_o, make_date(v_year, 1, 1), make_date(v_year, 12, 31), 'cash', NULL, false, false);
    PERFORM pg_temp.assert_eq('ergebnis_aufwand', (v_pl ->> 'expense')::numeric, v_int);
    PERFORM pg_temp.assert_eq('ergebnis_gewinn', (v_pl ->> 'profit')::numeric, -v_int);
    PERFORM pg_temp.assert_eq('ergebnis_zeile', (SELECT (l ->> 'amount')::numeric FROM jsonb_array_elements(v_pl -> 'main' -> 'lines') l WHERE l ->> 'category_code' = 'interest_expense'), v_int);

    -- (f) Gewinnanzeige = Ergebnisrechnung, auch mit Haus-Filter
    v_badge := immo_profit_badge(v_o, v_year, NULL, 'cash');
    PERFORM pg_temp.assert_eq('badge_gewinn', (v_badge ->> 'profit')::numeric, (v_pl ->> 'profit')::numeric);
    PERFORM pg_temp.assert_eq('badge_aufwand', (v_badge ->> 'expense')::numeric, (v_pl ->> 'expense')::numeric);
    PERFORM pg_temp.assert_eq('badge_ampel', v_badge ->> 'traffic_light', 'red');
    v_badge := immo_profit_badge(v_o, v_year, v_b, 'cash');
    PERFORM pg_temp.assert_eq('badge_haus', (v_badge ->> 'profit')::numeric, (immo_pl(v_o, make_date(v_year, 1, 1), make_date(v_year, 12, 31), 'cash', v_b, false, false) ->> 'profit')::numeric);
    RAISE NOTICE 'OK int-ankauf-darlehen-ergebnis';
END $$;
ROLLBACK;
