-- 914-s4-ergebnis-darlehenszins.sql: Stufe 2 Lose Enden (b): Darlehenszinsen fließen automatisch in die Ergebnisrechnung (immo_pl), ohne Doppelzählung bei vorhandenen Einträgen;
-- Vermieteranteile aus Abrechnungen erscheinen nur als Hinweis (landlord_shares), nie im Ergebnis. Frei erfundene Daten.
\set VERBOSITY terse
BEGIN;
CREATE FUNCTION pg_temp.assert_eq(p_name text, p_actual anyelement, p_expected anyelement) RETURNS void LANGUAGE plpgsql AS $f$
BEGIN
    IF p_actual IS DISTINCT FROM p_expected THEN RAISE EXCEPTION 'FAIL %: erwartet %, erhalten %', p_name, p_expected, p_actual; END IF;
END $f$;
DO $$
DECLARE
    v_o integer; v_b integer; v_loan integer; v_year integer := 2027; pl jsonb; v_int numeric; v_ex0 numeric; v_ex1 numeric; v_ex2 numeric; v_half jsonb; v_l jsonb; v_cat text;
BEGIN
    INSERT INTO parties_immo (id, party_type_code) VALUES (98401, 'natural_person');
    INSERT INTO owners_immo (id, party_id, short_name, valid_from) VALUES (98401, 98401, 'Beispiel S4 Ergebnis', '2000-01-01');
    v_o := 98401;
    INSERT INTO buildings_immo (code, name, building_type_code, street, city, valid_from) VALUES ('S4-E', 'Haus Ergebnis', 'mixed_use', 'Teststr. 3', 'Testort', DATE '2015-01-01') RETURNING id INTO v_b;
    INSERT INTO ownerships_immo (holder_owner_id, building_id, valid_from) VALUES (v_o, v_b, DATE '2015-01-01');
    pl := immo_pl(v_o, make_date(v_year, 1, 1), make_date(v_year, 12, 31), 'cash', NULL, false, false);
    v_ex0 := (pl ->> 'expense')::numeric;
    PERFORM pg_temp.assert_eq('ohne_darlehen', v_ex0, 0.00);

    -- Darlehen 300.000 zu 3,6 Prozent, voll dem Haus zugeordnet
    INSERT INTO contracts_immo (contract_type_code, title, owner_id, valid_from) VALUES ('loan_in', 'Darlehen S4 Ergebnis', v_o, '2026-05-15') RETURNING id INTO v_loan;
    INSERT INTO loans_immo (contract_id, loan_type_code, nominal_amount, first_instalment_on) VALUES (v_loan, 'annuity_loan', 300000, '2026-06-15');
    INSERT INTO loan_terms_immo (loan_id, rate_nominal, interest_method_code, repayment_type_code, initial_repayment_pct, instalment_interval_code, valid_from)
    VALUES (v_loan, 3.6, 'thirty_360', 'annuity', 2.0, 'monthly', '2026-05-15');
    INSERT INTO loan_disbursements_immo (loan_id, disbursed_on, amount) VALUES (v_loan, '2026-05-15', 300000);
    INSERT INTO loan_object_shares_immo (loan_id, building_id, share_pct, deductible_pct, valid_from) VALUES (v_loan, v_b, 100, 100, DATE '2026-05-15');
    v_int := (immo_loan_interest_year(v_loan, v_year) ->> 'interest_total')::numeric;
    IF v_int < 9000 OR v_int > 11000 THEN RAISE EXCEPTION 'Jahreszins unplausibel: %', v_int; END IF;

    -- 1  Zins steht ohne weiteres Zutun im Ergebnis, Quelle loan
    pl := immo_pl(v_o, make_date(v_year, 1, 1), make_date(v_year, 12, 31), 'cash', NULL, false, false);
    v_ex1 := (pl ->> 'expense')::numeric;
    IF abs(v_ex1 - v_int) > 0.05 THEN RAISE EXCEPTION 'Zins nicht im Ergebnis: Aufwand % statt %', v_ex1, v_int; END IF;
    PERFORM pg_temp.assert_eq('gewinn', (pl ->> 'profit')::numeric, -v_ex1);
    -- der Haus-Filter findet ihn ebenso
    PERFORM pg_temp.assert_eq('haus_filter', (immo_pl(v_o, make_date(v_year, 1, 1), make_date(v_year, 12, 31), 'cash', v_b, false, false) ->> 'expense')::numeric, v_ex1);

    -- 2  keine Doppelzählung: ein Eintrag derselben Kategorie für dasselbe Haus ersetzt den Zinsansatz
    SELECT code INTO v_cat FROM pl_categories_immo WHERE tax_group_code = 'av_cost_interest' AND direction_code = 'expense' ORDER BY sort LIMIT 1;
    IF v_cat IS NULL THEN RAISE EXCEPTION 'Kategorie für Schuldzinsen fehlt'; END IF;
    INSERT INTO pl_entries_immo (owner_id, building_id, category_code, label, amount_gross, amount_net, period_from, period_to, cash_date)
    VALUES (v_o, v_b, v_cat, 'Schuldzinsen manuell', 1234.56, 1234.56, make_date(v_year, 1, 1), make_date(v_year, 12, 31), make_date(v_year, 12, 31));
    pl := immo_pl(v_o, make_date(v_year, 1, 1), make_date(v_year, 12, 31), 'cash', NULL, false, false);
    v_ex2 := (pl ->> 'expense')::numeric;
    PERFORM pg_temp.assert_eq('keine_doppelzaehlung', v_ex2, 1234.56);

    -- 3  Teilzeitraum: Zins anteilig nach Tagen (erstes Halbjahr kleiner als das Jahr)
    DELETE FROM pl_entries_immo WHERE owner_id = v_o;
    v_half := immo_pl(v_o, make_date(v_year, 1, 1), make_date(v_year, 6, 30), 'cash', NULL, false, false);
    IF (v_half ->> 'expense')::numeric <= 0 OR (v_half ->> 'expense')::numeric >= v_ex1 THEN RAISE EXCEPTION 'Halbjahr unplausibel: % (Jahr %)', v_half ->> 'expense', v_ex1; END IF;

    -- 4  Vermieteranteile: Schlüssel vorhanden, nur Hinweis, nicht im Ergebnis
    pl := immo_pl(v_o, make_date(v_year, 1, 1), make_date(v_year, 12, 31), 'cash', NULL, false, false);
    v_l := pl -> 'landlord_shares';
    IF v_l IS NULL THEN RAISE EXCEPTION 'landlord_shares fehlt: %', pl; END IF;
    PERFORM pg_temp.assert_eq('hinweis_nicht_gezaehlt', (v_l ->> 'counted_in_profit')::boolean, false);
    PERFORM pg_temp.assert_eq('profit_unveraendert', (pl ->> 'profit')::numeric, -v_ex1);
    RAISE NOTICE 'OK s4-ergebnis-darlehenszins';
END $$;
ROLLBACK;
