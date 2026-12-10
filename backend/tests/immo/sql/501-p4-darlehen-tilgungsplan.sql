-- 501-p4-darlehen-tilgungsplan.sql: Paket 4, Darlehen: Tilgungsplan, Saldo, Zinsen je Jahr, Zerlegung einer Bankzahlung
-- Testfälle 1, 1b, 2, 2b, 2c des Fachbereichs-Entwurfs 50 (Abschnitt c2) auf den Cent. Frei erfundene Daten.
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
-- Hilfsfunktion: Darlehen anlegen und die Vertrags-Id liefern
CREATE FUNCTION pg_temp.mk_loan(p_amount numeric, p_rate numeric, p_repay_type text, p_init_pct numeric, p_fixed_amount numeric, p_method text, p_disb date, p_first date, p_interval text DEFAULT 'monthly', p_type text DEFAULT 'loan_in') RETURNS integer LANGUAGE plpgsql AS $f$
DECLARE v_id integer;
BEGIN
    INSERT INTO contracts_immo (contract_type_code, title, valid_from) VALUES (p_type, 'Testdarlehen', p_disb) RETURNING id INTO v_id;
    INSERT INTO loans_immo (contract_id, loan_type_code, nominal_amount, first_instalment_on) VALUES (v_id, 'annuity_loan', p_amount, p_first);
    INSERT INTO loan_terms_immo (loan_id, rate_nominal, interest_method_code, repayment_type_code, initial_repayment_pct, instalment_amount, principal_instalment_amount, instalment_interval_code, valid_from)
    VALUES (v_id, p_rate, p_method, p_repay_type, p_init_pct, CASE WHEN p_repay_type = 'annuity_fixed' THEN p_fixed_amount END, CASE WHEN p_repay_type = 'linear' THEN p_fixed_amount END, p_interval, p_disb);
    INSERT INTO loan_disbursements_immo (loan_id, disbursed_on, amount) VALUES (v_id, p_disb, p_amount);
    RETURN v_id;
END
$f$;
DO $$
DECLARE
    L1 integer; L1b integer; L2 integer; L2b integer; L2c integer; L3 integer;
    s jsonb; r jsonb; v numeric; n integer;
BEGIN
    -- Testfall 1: 300.000, 3,6 Prozent, 2 Prozent Anfangstilgung, monatlich, 30/360, Auszahlung 15.03.2018
    L1 := pg_temp.mk_loan(300000, 3.6, 'annuity', 2.0, NULL, 'thirty_360', '2018-03-15', '2018-04-15');
    s := immo_loan_schedule(L1);
    r := s -> 'rows' -> 0;
    IF (r ->> 'instalment')::numeric <> 1400.00 OR (r ->> 'interest')::numeric <> 900.00 OR (r ->> 'principal')::numeric <> 500.00 OR (r ->> 'balance_after')::numeric <> 299500.00 THEN
        RAISE EXCEPTION 'Monat 1: %', r;
    END IF;
    IF r ->> 'due_on' <> '2018-04-15' OR r ->> 'period_from' <> '2018-03-16' OR r ->> 'period_to' <> '2018-04-15' THEN RAISE EXCEPTION 'Zeitraum Monat 1: %', r; END IF;
    r := s -> 'rows' -> 1;
    IF (r ->> 'interest')::numeric <> 898.50 OR (r ->> 'principal')::numeric <> 501.50 THEN RAISE EXCEPTION 'Monat 2: %', r; END IF;
    -- erste zwölf Raten: Zins 10.700,00, Tilgung 6.100,00 (Summe aus den ungerundeten Werten), Restschuld 293.900,00
    r := immo_loan_schedule(L1, '2019-03-15');
    IF (r -> 'totals' ->> 'interest')::numeric <> 10700.00 OR (r -> 'totals' ->> 'principal')::numeric <> 6100.00 THEN RAISE EXCEPTION 'Summen 12 Raten: %', r -> 'totals'; END IF;
    IF abs((r ->> 'rounding_difference')::numeric) > 0.12 THEN RAISE EXCEPTION 'Rundungsdifferenz zu groß: %', r ->> 'rounding_difference'; END IF;
    IF (s -> 'rows' -> 11 ->> 'balance_after')::numeric <> 293900.00 THEN RAISE EXCEPTION 'Restschuld nach 12: %', s -> 'rows' -> 11; END IF;
    -- 120 Raten: 227.907,14 (ungerundet), 180 Raten: 180.896,63
    IF (s -> 'rows' -> 119 ->> 'balance_after')::numeric <> 227907.14 THEN RAISE EXCEPTION 'Restschuld nach 120: %', s -> 'rows' -> 119; END IF;
    IF (s -> 'rows' -> 119 ->> 'due_on') <> '2028-03-15' THEN RAISE EXCEPTION 'Fälligkeit Rate 120: %', s -> 'rows' -> 119; END IF;
    IF (s -> 'rows' -> 179 ->> 'balance_after')::numeric <> 180896.63 THEN RAISE EXCEPTION 'Restschuld nach 180: %', s -> 'rows' -> 179; END IF;
    -- Laufzeit bis zur Volltilgung: 344 Raten; letzte Rate gekappt
    IF (s ->> 'row_count')::integer <> 344 OR NOT (s ->> 'fully_repaid')::boolean THEN RAISE EXCEPTION 'Laufzeit: % Raten', s ->> 'row_count'; END IF;
    IF (s -> 'rows' -> 343 ->> 'balance_after')::numeric <> 0 OR (s -> 'rows' -> 343 ->> 'instalment')::numeric >= 1400 THEN RAISE EXCEPTION 'letzte Rate: %', s -> 'rows' -> 343; END IF;
    -- Summe der Tilgung = Darlehen (Rundung nachvollziehbar)
    IF abs((s -> 'totals' ->> 'principal')::numeric - 300000) > 0.005 THEN RAISE EXCEPTION 'Summe Tilgung: %', s -> 'totals'; END IF;
    IF jsonb_typeof(s -> 'rounding_difference') <> 'number' THEN RAISE EXCEPTION 'rounding_difference fehlt'; END IF;
    -- Kalenderjahre: 2018 hat neun Raten (April bis Dezember)
    IF (s -> 'by_year' -> 0 ->> 'year')::integer <> 2018 THEN RAISE EXCEPTION 'by_year: %', s -> 'by_year' -> 0; END IF;
    -- bis zu einem Stichtag
    s := immo_loan_schedule(L1, '2019-03-15');
    IF (s ->> 'row_count')::integer <> 12 THEN RAISE EXCEPTION 'Plan bis Stichtag: % Zeilen', s ->> 'row_count'; END IF;

    -- Saldo (C3): nach 120 Raten 227.907,14; vor der Auszahlung 0; ohne Zeilen Anfangssaldo
    IF (immo_loan_balance(L1, '2028-03-15') ->> 'balance')::numeric <> 227907.14 THEN RAISE EXCEPTION 'Saldo 2028-03-15: %', immo_loan_balance(L1, '2028-03-15'); END IF;
    IF (immo_loan_balance(L1, '2018-03-01') ->> 'balance')::numeric <> 0 THEN RAISE EXCEPTION 'Saldo vor Auszahlung'; END IF;
    IF (immo_loan_balance(L1, '2018-03-20') ->> 'balance')::numeric <> 300000 THEN RAISE EXCEPTION 'Saldo nach Auszahlung: %', immo_loan_balance(L1, '2018-03-20'); END IF;
    IF immo_loan_balance(L1, '2028-03-15') ->> 'basis' <> 'plan' THEN RAISE EXCEPTION 'Basis plan'; END IF;
    IF (immo_loan_balance(L1, '2060-01-01') ->> 'balance')::numeric <> 0 THEN RAISE EXCEPTION 'Saldo nach Volltilgung'; END IF;
    -- Bankstand am Tag hat Vorrang
    INSERT INTO loan_balances_immo (loan_id, balance_date, balance, statement_year, interest_year) VALUES (L1, '2018-12-31', 297000.00, 2018, 8000.00);
    IF immo_loan_balance(L1, '2018-12-31') ->> 'basis' <> 'bank' OR (immo_loan_balance(L1, '2018-12-31') ->> 'balance')::numeric <> 297000 THEN RAISE EXCEPTION 'Bankstand'; END IF;
    -- Jahreszinsen: Bankbescheinigung hat Vorrang
    r := immo_loan_interest_year(L1, 2018);
    IF r ->> 'basis' <> 'bank' OR (r ->> 'interest_total')::numeric <> 8000.00 THEN RAISE EXCEPTION 'Zinsen 2018 Bank: %', r; END IF;
    DELETE FROM loan_balances_immo WHERE loan_id = L1;
    r := immo_loan_interest_year(L1, 2019);
    IF r ->> 'basis' <> 'plan' THEN RAISE EXCEPTION 'Zinsen 2019 Plan: %', r; END IF;
    IF (r ->> 'interest_total')::numeric < 10000 OR (r ->> 'interest_total')::numeric > 10700 THEN RAISE EXCEPTION 'Zinsen 2019 Betrag: %', r; END IF;
    IF jsonb_array_length(r -> 'warnings') = 0 THEN RAISE EXCEPTION 'Warnung ohne Objektzuordnung fehlt'; END IF;
    -- mit Bankbescheinigung 10.698,40
    INSERT INTO loan_balances_immo (loan_id, balance_date, balance, statement_year, interest_year) VALUES (L1, '2019-12-31', 290000, 2019, 10698.40);
    r := immo_loan_interest_year(L1, 2019);
    IF r ->> 'basis' <> 'bank' OR (r ->> 'interest_total')::numeric <> 10698.40 THEN RAISE EXCEPTION 'Zinsen mit Bescheinigung: %', r; END IF;
    DELETE FROM loan_balances_immo WHERE loan_id = L1;

    -- Zerlegung der Bankzahlung (C6): 1.400,00 am 15.04.2018
    r := immo_loan_split_payment(L1, '2018-04-15', 1400.00);
    IF NOT (r ->> 'matched')::boolean OR (r ->> 'interest')::numeric <> 900 OR (r ->> 'principal')::numeric <> 500 OR (r ->> 'balance_after')::numeric <> 299500 THEN RAISE EXCEPTION 'Split: %', r; END IF;
    r := immo_loan_split_payment(L1, '2018-04-17', 1400.50);
    IF NOT (r ->> 'matched')::boolean THEN RAISE EXCEPTION 'Split innerhalb Toleranz: %', r; END IF;
    r := immo_loan_split_payment(L1, '2018-04-15', 1500.00);
    IF (r ->> 'matched')::boolean OR (r ->> 'difference')::numeric <> 100 THEN RAISE EXCEPTION 'Split mit Differenz: %', r; END IF;
    r := immo_loan_split_payment(L1, '2020-09-01', 1400.00);
    IF (r ->> 'matched')::boolean OR r ->> 'reason' <> 'NO_DUE_DATE' THEN RAISE EXCEPTION 'Split ohne Fälligkeit'; END IF;
    -- Bestätigen schreibt die tatsächliche Rate, ein zweites Mal wird abgelehnt
    r := immo_loan_installment_confirm(L1, '2018-04-15', 1400.00);
    IF NOT (r ->> 'ok')::boolean THEN RAISE EXCEPTION 'confirm: %', r; END IF;
    PERFORM pg_temp.expect_fail($q$SELECT immo_loan_installment_confirm(currval('contracts_immo_id_seq')::integer - 5, '2018-04-15', 1400.00)$q$);
    s := immo_loan_schedule(L1, '2018-06-15');
    IF NOT (s -> 'rows' -> 0 ->> 'is_actual')::boolean OR (s -> 'rows' -> 1 ->> 'is_actual')::boolean THEN RAISE EXCEPTION 'is_actual: %', s -> 'rows'; END IF;
    IF (immo_loan_balance(L1, '2018-04-20') ->> 'basis') <> 'actual' THEN RAISE EXCEPTION 'Basis actual'; END IF;
    -- Zinsen nach Zahlung (§ 11 EStG): Zahlung am 05.01.2019 für die Fälligkeit vom 15.12.2018 zählt zum Vorjahr
    INSERT INTO loan_installments_immo (loan_id, due_on, paid_on, interest_amount, principal_amount, balance_after, is_planned) VALUES (L1, '2018-12-31', '2019-01-05', 100.00, 50.00, 290000, false);
    r := immo_loan_interest_year(L1, 2018);
    IF r ->> 'basis' <> 'paid' OR (r ->> 'interest_total')::numeric <> 1000.00 THEN RAISE EXCEPTION 'Zinsen nach Zahlung: %', r; END IF;
    DELETE FROM loan_installments_immo WHERE loan_id = L1;

    -- Testfall 1b: Sondertilgung 15.000 am 12. Fälligkeitstag, Rate unverändert, Laufzeit kürzer
    L1b := pg_temp.mk_loan(300000, 3.6, 'annuity', 2.0, NULL, 'thirty_360', '2018-03-15', '2018-04-15');
    INSERT INTO loan_events_immo (loan_id, event_type_code, event_date, amount) VALUES (L1b, 'special_repayment', '2019-03-15', 15000);
    s := immo_loan_schedule(L1b);
    IF (s -> 'rows' -> 11 ->> 'balance_after')::numeric <> 278900.00 THEN RAISE EXCEPTION '1b Restschuld nach 12: %', s -> 'rows' -> 11; END IF;
    IF (s -> 'rows' -> 11 ->> 'special_repay')::numeric <> 15000 THEN RAISE EXCEPTION '1b special_repay'; END IF;
    IF (s -> 'rows' -> 12 ->> 'instalment')::numeric <> 1400.00 THEN RAISE EXCEPTION '1b Rate unverändert: %', s -> 'rows' -> 12; END IF;
    IF (s ->> 'row_count')::integer >= 344 THEN RAISE EXCEPTION '1b Laufzeit nicht kürzer: %', s ->> 'row_count'; END IF;
    -- Sondertilgung mitten in der Periode: Zinsen werden geteilt
    DELETE FROM loan_events_immo WHERE loan_id = L1b;
    INSERT INTO loan_events_immo (loan_id, event_type_code, event_date, amount) VALUES (L1b, 'special_repayment', '2018-04-01', 100000);
    s := immo_loan_schedule(L1b, '2018-05-15');
    -- 16 Tage (15.03. bis 31.03. nach 30/360: 16) zu 300000, dann 14 Tage zu 200000: 300000*0,036*16/360 + 200000*0,036*14/360
    IF (s -> 'rows' -> 0 ->> 'interest')::numeric <> round(300000 * 0.036 * 16 / 360 + 200000 * 0.036 * 14 / 360, 2) THEN RAISE EXCEPTION '1b Teilperiode: %', s -> 'rows' -> 0; END IF;

    -- Testfall 2: Ratentilgung 200.000, 3 Prozent, 1.000 monatlich: Zinsen Jahr 1 = 5.835,00; Restschuld nach 12 Monaten 188.000
    L2 := pg_temp.mk_loan(200000, 3.0, 'linear', NULL, 1000, 'thirty_360', '2020-01-01', '2020-02-01');
    s := immo_loan_schedule(L2, '2021-01-01');
    SELECT SUM((x ->> 'interest')::numeric) INTO v FROM jsonb_array_elements(s -> 'rows') x;
    IF round(v, 2) <> 5835.00 THEN RAISE EXCEPTION '2 Zinsen: %', v; END IF;
    IF (s -> 'rows' -> 10 ->> 'balance_after')::numeric <> 189000.00 THEN RAISE EXCEPTION '2 Rest nach 11: %', s -> 'rows' -> 10; END IF;
    IF (s -> 'rows' -> 11 ->> 'balance_after')::numeric <> 188000.00 THEN RAISE EXCEPTION '2 Rest nach 12: %', s -> 'rows' -> 11; END IF;

    -- Testfall 2b: endfällig 200.000 zu 3 Prozent: 500 je Monat, Rest am final_due_on
    L2b := pg_temp.mk_loan(200000, 3.0, 'bullet', NULL, NULL, 'thirty_360', '2020-01-01', '2020-02-01');
    UPDATE loans_immo SET final_due_on = '2020-06-01' WHERE contract_id = L2b;
    s := immo_loan_schedule(L2b);
    IF (s ->> 'row_count')::integer <> 5 THEN RAISE EXCEPTION '2b Raten: %', s ->> 'row_count'; END IF;
    IF (s -> 'rows' -> 0 ->> 'interest')::numeric <> 500.00 OR (s -> 'rows' -> 0 ->> 'principal')::numeric <> 0 THEN RAISE EXCEPTION '2b Monat 1'; END IF;
    IF (s -> 'rows' -> 4 ->> 'principal')::numeric <> 200000.00 OR (s -> 'rows' -> 4 ->> 'balance_after')::numeric <> 0 THEN RAISE EXCEPTION '2b Ende: %', s -> 'rows' -> 4; END IF;

    -- Testfall 2c: act/360, ein Jahr (365 Tage), jährliche Periode: 100.000 * 3 Prozent * 365 / 360 = 3.041,67
    L2c := pg_temp.mk_loan(100000, 3.0, 'bullet', NULL, NULL, 'act_360', '2021-01-01', '2022-01-01', 'yearly');
    s := immo_loan_schedule(L2c, '2022-01-01');
    IF (s -> 'rows' -> 0 ->> 'interest')::numeric <> 3041.67 THEN RAISE EXCEPTION '2c act/360: %', s -> 'rows' -> 0; END IF;
    UPDATE loan_terms_immo SET interest_method_code = 'act_365' WHERE loan_id = L2c;
    s := immo_loan_schedule(L2c, '2022-01-01');
    IF (s -> 'rows' -> 0 ->> 'interest')::numeric <> 3000.00 THEN RAISE EXCEPTION '2c act/365: %', s -> 'rows' -> 0; END IF;
    UPDATE loan_terms_immo SET interest_method_code = 'act_act' WHERE loan_id = L2c;
    s := immo_loan_schedule(L2c, '2022-01-01');
    IF (s -> 'rows' -> 0 ->> 'interest')::numeric <> 3000.00 THEN RAISE EXCEPTION '2c act/act: %', s -> 'rows' -> 0; END IF;

    -- feste Rate, tilgungsfreie Anlaufzeit und Bereitstellungszinsen
    L3 := pg_temp.mk_loan(100000, 2.4, 'annuity', 2.0, NULL, 'thirty_360', '2022-01-01', '2022-02-01');
    UPDATE loan_terms_immo SET grace_months = 3 WHERE loan_id = L3;
    s := immo_loan_schedule(L3, '2022-06-01');
    IF (s -> 'rows' -> 0 ->> 'principal')::numeric <> 0 OR (s -> 'rows' -> 1 ->> 'principal')::numeric <> 0 OR (s -> 'rows' -> 2 ->> 'principal')::numeric <> 0 THEN RAISE EXCEPTION 'Anlaufzeit: %', s -> 'rows'; END IF;
    IF (s -> 'rows' -> 3 ->> 'principal')::numeric <= 0 THEN RAISE EXCEPTION 'nach der Anlaufzeit wird getilgt: %', s -> 'rows' -> 3; END IF;
    -- Teilauszahlung mit Bereitstellungszinsen
    UPDATE loan_disbursements_immo SET amount = 60000 WHERE loan_id = L3;
    INSERT INTO loan_disbursements_immo (loan_id, disbursed_on, amount) VALUES (L3, '2022-04-01', 40000);
    UPDATE loan_terms_immo SET grace_months = NULL, commitment_fee_pct_pm = 0.25, commitment_free_months = 1 WHERE loan_id = L3;
    s := immo_loan_schedule(L3, '2022-05-01');
    IF (s -> 'rows' -> 0 ->> 'fee')::numeric <> 0 THEN RAISE EXCEPTION 'Bereitstellung frei: %', s -> 'rows' -> 0; END IF;
    IF (s -> 'rows' -> 1 ->> 'fee')::numeric <> 100.00 THEN RAISE EXCEPTION 'Bereitstellung Monat 2: %', s -> 'rows' -> 1; END IF;

    -- Fehlerfälle
    PERFORM pg_temp.expect_fail($q$SELECT immo_loan_schedule(-1)$q$, 'IMMO_LOAN_NOT_FOUND');
    PERFORM pg_temp.expect_fail($q$SELECT immo_loan_balance(-1)$q$, 'IMMO_LOAN_NOT_FOUND');
    PERFORM pg_temp.expect_fail($q$SELECT immo_loan_interest_year(-1, 2020)$q$, 'IMMO_LOAN_NOT_FOUND');
    PERFORM pg_temp.expect_fail(format($q$SELECT immo_loan_interest_year(%s, 1500)$q$, L1), 'IMMO_PARAM');
    PERFORM pg_temp.expect_fail(format($q$SELECT immo_loan_interest_year(%s, 2020, 'xyz')$q$, L1), 'IMMO_PARAM');
    PERFORM pg_temp.expect_fail(format($q$SELECT immo_loan_split_payment(%s, NULL, 5)$q$, L1), 'IMMO_PARAM');
    -- ohne Auszahlung, Anker und Anfangssaldo
    INSERT INTO contracts_immo (contract_type_code, title, valid_from) VALUES ('loan_in', 'leer', '2020-01-01');
    INSERT INTO loans_immo (contract_id, loan_type_code) VALUES (currval('contracts_immo_id_seq')::integer, 'annuity_loan');
    PERFORM pg_temp.expect_fail(format($q$SELECT immo_loan_schedule(%s)$q$, currval('contracts_immo_id_seq')), 'IMMO_NO_DISBURSEMENT');
    -- Konditionen unvollständig
    INSERT INTO loan_disbursements_immo (loan_id, disbursed_on, amount) VALUES (currval('contracts_immo_id_seq')::integer, '2020-01-01', 1000);
    PERFORM pg_temp.expect_fail(format($q$SELECT immo_loan_schedule(%s)$q$, currval('contracts_immo_id_seq')), 'IMMO_NO_TERM');
    INSERT INTO loan_terms_immo (loan_id, repayment_type_code, valid_from) VALUES (currval('contracts_immo_id_seq')::integer, 'annuity', '2020-01-01');
    PERFORM pg_temp.expect_fail(format($q$SELECT immo_loan_schedule(%s)$q$, currval('contracts_immo_id_seq')), 'IMMO_TERM_INCOMPLETE');
    RAISE NOTICE 'OK 501-p4-darlehen-tilgungsplan';
END
$$;
ROLLBACK;
