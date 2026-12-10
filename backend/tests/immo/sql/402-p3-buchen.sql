-- 402-p3-buchen.sql: Zahlungsplan (Tilgungsreihenfolge), Buchen ins Hauptbuch, Wiederholung, Pacht aus, Drittzahler, Überzahlung, Rücklastschrift, Rückgängig
BEGIN;
CREATE OR REPLACE FUNCTION pg_temp.assert_eq(p_name text, p_actual anyelement, p_expected anyelement) RETURNS void LANGUAGE plpgsql AS $f$
BEGIN
    IF p_actual IS DISTINCT FROM p_expected THEN RAISE EXCEPTION 'FAIL %: erwartet %, erhalten %', p_name, p_expected, p_actual; END IF;
END $f$;
CREATE OR REPLACE FUNCTION pg_temp.expect_fail(p_sql text, p_fragment text) RETURNS void LANGUAGE plpgsql AS $f$
BEGIN
    BEGIN EXECUTE p_sql; EXCEPTION WHEN OTHERS THEN
        IF position(p_fragment IN SQLERRM) = 0 THEN RAISE EXCEPTION 'falsche Meldung: % (erwartet %)', SQLERRM, p_fragment; END IF;
        RETURN;
    END;
    RAISE EXCEPTION 'kein Fehler, erwartet %', p_fragment;
END $f$;
CREATE OR REPLACE FUNCTION pg_temp.bt(p_amount numeric, p_on date, p_purpose text, p_iban text DEFAULT NULL, p_name text DEFAULT NULL) RETURNS integer LANGUAGE plpgsql AS $f$
DECLARE v integer;
BEGIN
    INSERT INTO bank_transactions (transdate, valutadate, amount, remote_name, remote_account_number, purpose, local_bank_account_id, currency_id)
    VALUES (p_on, p_on, p_amount, p_name, p_iban, p_purpose, (SELECT id FROM bank_accounts WHERE chart_id = 12 ORDER BY id LIMIT 1), 1) RETURNING id INTO v;
    RETURN v;
END $f$;
CREATE OR REPLACE FUNCTION pg_temp.ib(n integer) RETURNS text LANGUAGE sql AS $f$ SELECT 'DE' || '9' || n || lpad('', 19, '0') $f$;
DO $$
DECLARE
    v_p integer; v_owner integer; v_t integer; v_t2 integer; v_amt integer; v_vend integer; v_plot integer; v_bld integer; v_we integer; v_ge integer; v_pa integer;
    v_c integer; v_cg integer; v_cp integer; v_cs integer; r jsonb; v_bt integer; v_bt2 integer; v_pay bigint; v_gl integer; v_id bigint; v_n integer;
BEGIN
    INSERT INTO parties_immo (party_type_code) VALUES ('natural_person') RETURNING id INTO v_p;
    INSERT INTO party_names_immo (party_id, name, valid_from) VALUES (v_p, 'Vermieter Test', DATE '2015-01-01');
    INSERT INTO owners_immo (party_id, code, short_name, management_type_code, valid_from) VALUES (v_p, 'P3B', 'P3B Test', 'own', DATE '2015-01-01') RETURNING id INTO v_owner;
    INSERT INTO parties_immo (party_type_code) VALUES ('natural_person') RETURNING id INTO v_t;
    INSERT INTO party_names_immo (party_id, name, valid_from) VALUES (v_t, 'Mieterin Eins', DATE '2020-01-01');
    INSERT INTO parties_immo (party_type_code) VALUES ('company') RETURNING id INTO v_t2;
    INSERT INTO party_names_immo (party_id, name, valid_from) VALUES (v_t2, 'Gewerbe GmbH', DATE '2020-01-01');
    INSERT INTO parties_immo (party_type_code) VALUES ('company') RETURNING id INTO v_amt;
    INSERT INTO party_names_immo (party_id, name, valid_from) VALUES (v_amt, 'Jobcenter Test', DATE '2020-01-01');
    INSERT INTO parties_immo (party_type_code) VALUES ('company') RETURNING id INTO v_vend;
    INSERT INTO party_names_immo (party_id, name, valid_from) VALUES (v_vend, 'Verpächter Test', DATE '2020-01-01');
    INSERT INTO plots_immo (code, name, street, city, valid_from) VALUES ('P3B-1', 'P3B', 'Teststr. 1', 'Testort', DATE '2015-01-01') RETURNING id INTO v_plot;
    INSERT INTO buildings_immo (code, name, building_type_code, street, city, valid_from) VALUES ('P3B-H', 'Haus', 'mixed_use', 'Teststr. 1', 'Testort', DATE '2015-01-01') RETURNING id INTO v_bld;
    INSERT INTO plot_buildings_immo (plot_id, building_id, valid_from) VALUES (v_plot, v_bld, DATE '2015-01-01');
    INSERT INTO units_immo (building_id, unit_no, name, unit_type_code, valid_from) VALUES (v_bld, 'WE1', 'Wohnung', 'apartment', DATE '2015-01-01') RETURNING id INTO v_we;
    INSERT INTO units_immo (building_id, unit_no, name, unit_type_code, valid_from) VALUES (v_bld, 'GE1', 'Gewerbe', 'restaurant', DATE '2015-01-01') RETURNING id INTO v_ge;

    -- Wohnung: Kaltmiete 430 + NK 100 + HK 70 + Strom 20; Fälligkeit zum 1.
    INSERT INTO contracts_immo (contract_type_code, title, owner_id, valid_from, due_rule_code, due_day) VALUES ('lease_residential', 'WV P3B', v_owner, DATE '2026-01-01', 'in_advance_first', 1) RETURNING id INTO v_c;
    INSERT INTO contract_parties_immo (contract_id, party_id, role_type_code, is_primary, valid_from) VALUES (v_c, v_p, 'landlord', false, DATE '2026-01-01');
    INSERT INTO contract_parties_immo (contract_id, party_id, role_type_code, is_primary, valid_from) VALUES (v_c, v_t, 'tenant', true, DATE '2026-01-01');
    INSERT INTO contract_objects_immo (contract_id, unit_id, object_role_code, valid_from) VALUES (v_c, v_we, 'main', DATE '2026-01-01');
    INSERT INTO contract_items_immo (contract_id, item_type_code, amount, valid_from) VALUES (v_c, 'net_cold_rent', 430, DATE '2026-01-01');
    INSERT INTO contract_items_immo (contract_id, item_type_code, amount, valid_from) VALUES (v_c, 'prepayment_operating', 100, DATE '2026-01-01');
    INSERT INTO contract_items_immo (contract_id, item_type_code, amount, valid_from) VALUES (v_c, 'prepayment_heating', 70, DATE '2026-01-01');
    INSERT INTO contract_items_immo (contract_id, item_type_code, amount, valid_from) VALUES (v_c, 'prepayment_electricity', 20, DATE '2026-01-01');
    -- Gewerbe mit Option
    INSERT INTO contracts_immo (contract_type_code, title, owner_id, valid_from, vat_option, due_rule_code, due_day) VALUES ('lease_commercial', 'GV P3B', v_owner, DATE '2026-01-01', true, 'in_advance_first', 1) RETURNING id INTO v_cg;
    INSERT INTO contract_parties_immo (contract_id, party_id, role_type_code, is_primary, valid_from) VALUES (v_cg, v_p, 'landlord', false, DATE '2026-01-01');
    INSERT INTO contract_parties_immo (contract_id, party_id, role_type_code, is_primary, valid_from) VALUES (v_cg, v_t2, 'tenant', true, DATE '2026-01-01');
    INSERT INTO contract_objects_immo (contract_id, unit_id, object_role_code, valid_from) VALUES (v_cg, v_ge, 'main', DATE '2026-01-01');
    INSERT INTO contract_items_immo (contract_id, item_type_code, amount, tax_rate, valid_from) VALUES (v_cg, 'net_cold_rent', 2750, 19, DATE '2026-01-01');
    -- Pacht aus (wir zahlen)
    INSERT INTO contracts_immo (contract_type_code, title, owner_id, valid_from, due_rule_code, due_day) VALUES ('land_lease_in', 'Pacht aus', v_owner, DATE '2026-01-01', 'in_advance_first', 1) RETURNING id INTO v_cp;
    INSERT INTO contract_parties_immo (contract_id, party_id, role_type_code, is_primary, valid_from) VALUES (v_cp, v_p, 'tenant', false, DATE '2026-01-01');
    INSERT INTO contract_parties_immo (contract_id, party_id, role_type_code, is_primary, valid_from) VALUES (v_cp, v_vend, 'landlord', true, DATE '2026-01-01');
    INSERT INTO contract_objects_immo (contract_id, plot_id, object_role_code, valid_from) VALUES (v_cp, v_plot, 'main', DATE '2026-01-01');
    INSERT INTO contract_items_immo (contract_id, item_type_code, amount, valid_from, interval_code) VALUES (v_cp, 'land_lease_rent', 119, DATE '2026-01-01', 'monthly');

    PERFORM immo_charges_generate(DATE '2026-01-01', DATE '2026-03-31', NULL, NULL, v_c, false, NULL, false, true);
    PERFORM immo_charges_generate(DATE '2026-01-01', DATE '2026-03-31', NULL, NULL, v_cg, false, NULL, false, true);
    PERFORM immo_charges_generate(DATE '2026-01-01', DATE '2026-03-31', NULL, NULL, v_cp, false, NULL, false, true);

    -- Tilgungsreihenfolge: Teilzahlung 300 auf Januar (alle vier gleich alt): anteilig, centgenau, Summe 300
    r := immo_payment_plan(v_c, 300, DATE '2026-01-05', 'Miete');
    PERFORM pg_temp.assert_eq('plan_sum', (SELECT sum((l ->> 'amount')::numeric) FROM jsonb_array_elements(r -> 'lines') l), 300.00);
    PERFORM pg_temp.assert_eq('plan_ersterMonat', (SELECT count(DISTINCT l ->> 'period_from')::int FROM jsonb_array_elements(r -> 'lines') l), 1);
    PERFORM pg_temp.assert_eq('plan_partial', r -> 'flags' ? 'partial', true);
    -- Tilgungsbestimmung: "Miete 03/2026" geht zuerst auf März
    r := immo_payment_plan(v_c, 620, DATE '2026-01-05', 'Miete 03/2026');
    PERFORM pg_temp.assert_eq('bestimmung_monat', (SELECT min(l ->> 'period_from') FROM jsonb_array_elements(r -> 'lines') l), '2026-03-01');
    PERFORM pg_temp.assert_eq('bestimmung_alle_maerz', (SELECT count(*)::int FROM jsonb_array_elements(r -> 'lines') l WHERE l ->> 'period_from' = '2026-03-01' AND (l ->> 'open_after')::numeric = 0), 4);
    -- Älteste zuerst bei Überzahlung: 1000 verteilt Januar (620) + Februar-Teil, nichts Unverteiltes
    r := immo_payment_plan(v_c, 1000, DATE '2026-02-10', 'Miete');
    PERFORM pg_temp.assert_eq('alt_zuerst_jan', (SELECT sum((l ->> 'amount')::numeric) FROM jsonb_array_elements(r -> 'lines') l WHERE l ->> 'period_from' = '2026-01-01'), 620.00);
    -- Überzahlung über alle offenen (1860): Rest als Guthaben
    r := immo_payment_plan(v_c, 2000, DATE '2026-03-10', 'Miete');
    PERFORM pg_temp.assert_eq('ueber_rest', (r ->> 'remainder')::numeric, 140.00);
    PERFORM pg_temp.assert_eq('ueber_flag', r -> 'flags' ? 'overpaid', true);
    PERFORM pg_temp.expect_fail(format('SELECT immo_payment_plan(%s, 2000, DATE ''2026-03-10'', ''x'', ''tenant'', NULL, ''refuse'')', v_c), 'IMMO_OVERPAYMENT');

    -- Buchen Gewerbe: 3272,50 netto 2750 + 522,50
    v_bt := pg_temp.bt(3272.50, DATE '2026-01-02', 'Miete Januar 2026', pg_temp.ib(1), 'Gewerbe GmbH');
    r := immo_payment_book(v_bt, v_cg);
    v_gl := (r ->> 'gl_id')::integer;
    PERFORM pg_temp.assert_eq('book_not_dup', r ->> 'already_booked', 'false');
    PERFORM pg_temp.assert_eq('gl_summe_null', (SELECT sum(amount) FROM acc_trans WHERE trans_id = v_gl), 0.00);
    PERFORM pg_temp.assert_eq('bank_bein', (SELECT amount FROM acc_trans WHERE trans_id = v_gl AND chart_id = 12), -3272.50);
    PERFORM pg_temp.assert_eq('erloes_bein', (SELECT amount FROM acc_trans WHERE trans_id = v_gl AND chart_id = 3276), 2750.00);
    PERFORM pg_temp.assert_eq('steuer_bein', (SELECT sum(amount) FROM acc_trans WHERE trans_id = v_gl AND chart_id NOT IN (12, 3276)), 522.50);
    PERFORM pg_temp.assert_eq('umsatz_erledigt', (SELECT cleared FROM bank_transactions WHERE id = v_bt), true);
    PERFORM pg_temp.assert_eq('ext_booked', (SELECT match_status FROM bank_transactions_ext WHERE bank_transaction_id = v_bt), 'booked');
    PERFORM pg_temp.assert_eq('cache_voll', (SELECT allocated_amount FROM charges_immo WHERE contract_id = v_cg AND period_from = DATE '2026-01-01'), 3272.50);
    PERFORM pg_temp.assert_eq('verknuepft', (SELECT count(*)::int FROM bank_transaction_acc_trans WHERE bank_transaction_id = v_bt), 3);
    -- Wiederholung bucht nicht doppelt
    r := immo_payment_book(v_bt, v_cg);
    PERFORM pg_temp.assert_eq('wiederholung', r ->> 'already_booked', 'true');
    PERFORM pg_temp.assert_eq('keine_doppelte_zahlung', (SELECT count(*)::int FROM payments_immo WHERE bank_transaction_id = v_bt), 1);
    PERFORM pg_temp.assert_eq('keine_doppeltes_gl', (SELECT count(*)::int FROM gl WHERE notes LIKE 'Immoabrechnung Zahlung ' || (r ->> 'payment_id')), 1);
    -- Fehler: falsche Richtung
    PERFORM pg_temp.expect_fail(format('SELECT immo_payment_book(%s, %s)', pg_temp.bt(500, DATE '2026-01-03', 'Pacht'), v_cp), 'IMMO_DIRECTION_MISMATCH');

    -- Pacht aus: Geldausgang 119 (Vorsteuer? Pacht ohne Steuersatz → ohne Vorsteuer); Vorzeichen: Bank Haben (positiv), Aufwand Soll (negativ)
    v_bt2 := pg_temp.bt(-119, DATE '2026-01-03', 'Pacht Januar 2026', pg_temp.ib(2), 'Verpächter Test');
    r := immo_payment_book(v_bt2, v_cp);
    v_gl := (r ->> 'gl_id')::integer;
    PERFORM pg_temp.assert_eq('pacht_summe_null', (SELECT sum(amount) FROM acc_trans WHERE trans_id = v_gl), 0.00);
    PERFORM pg_temp.assert_eq('pacht_bank_haben', (SELECT amount FROM acc_trans WHERE trans_id = v_gl AND chart_id = 12), 119.00);
    PERFORM pg_temp.assert_eq('pacht_aufwand_soll', (SELECT sum(amount) FROM acc_trans WHERE trans_id = v_gl AND chart_id <> 12), -119.00);

    -- Eigenanteil 189,46 + Amt: Strom 20 zuerst vom Mieter (Amt deckt nur rent/nk/hk), der Rest des Eigenanteils auf Januar
    INSERT INTO payer_accounts_immo (contract_id, party_id, payer_role_code, iban, holder_name, valid_from) VALUES (v_c, v_amt, 'third_party', pg_temp.ib(3), 'Jobcenter Test', DATE '2026-01-01') RETURNING id INTO v_pa;
    INSERT INTO payer_account_charge_kinds_immo (payer_account_id, charge_kind_code) VALUES (v_pa, 'rent'), (v_pa, 'nk_advance'), (v_pa, 'hk_advance');
    r := immo_payment_plan(v_c, 189.46, DATE '2026-01-04', 'Eigenanteil', 'tenant');
    PERFORM pg_temp.assert_eq('eigen_strom', (SELECT sum((l ->> 'amount')::numeric) FROM jsonb_array_elements(r -> 'lines') l WHERE l ->> 'kind' = 'utility_advance' AND l ->> 'period_from' = '2026-01-01'), 20.00);
    v_bt := pg_temp.bt(189.46, DATE '2026-01-04', 'Eigenanteil Miete', pg_temp.ib(1), 'Mieterin Eins');
    r := immo_payment_book(v_bt, v_c, NULL, NULL, 'tenant');
    v_bt2 := pg_temp.bt(430.54, DATE '2026-01-05', 'Jobcenter Leistungen', pg_temp.ib(3), 'Jobcenter Test');
    r := immo_payment_book(v_bt2, v_c, NULL, NULL, 'third_party', v_pa);
    PERFORM pg_temp.assert_eq('amt_jan_voll', (SELECT bool_and(allocated_amount = gross_amount) FROM charges_immo WHERE contract_id = v_c AND period_from = DATE '2026-01-01'), true);
    PERFORM pg_temp.assert_eq('amt_summe', (SELECT sum(a.amount) FROM payment_allocations_immo a JOIN payments_immo p ON p.id = a.payment_id WHERE p.contract_id = v_c), 620.00);

    -- Rücklastschrift der Eigenanteil-Zahlung
    SELECT id INTO v_pay FROM payments_immo WHERE contract_id = v_c AND payer_role_code = 'tenant' ORDER BY id LIMIT 1;
    r := immo_payment_chargeback(v_pay, pg_temp.bt(-189.46, DATE '2026-01-10', 'Rücklastschrift', pg_temp.ib(1), 'Mieterin Eins'), 3.00, 'Konto nicht gedeckt');
    PERFORM pg_temp.assert_eq('rlast_offen', (SELECT sum(gross_amount - allocated_amount) FROM charges_immo WHERE contract_id = v_c AND period_from = DATE '2026-01-01' AND charge_kind_code <> 'dunning_fee'), 189.46);
    PERFORM pg_temp.assert_eq('rlast_gebuehr', (SELECT gross_amount FROM charges_immo WHERE id = (r ->> 'fee_charge_id')::bigint), 3.00);
    PERFORM pg_temp.assert_eq('rlast_gl_null', (SELECT sum(amount) FROM acc_trans WHERE trans_id = (SELECT gl_id FROM payments_immo WHERE id = (r ->> 'payment_id')::bigint)), 0.00);

    -- Rückgängig der Amt-Zahlung
    SELECT id INTO v_pay FROM payments_immo WHERE contract_id = v_c AND payer_role_code = 'third_party';
    r := immo_payment_reverse(v_pay, 'Fehlzuordnung');
    PERFORM pg_temp.assert_eq('rev_status', (SELECT status_code FROM payments_immo WHERE id = v_pay), 'reversed');
    PERFORM pg_temp.assert_eq('rev_storno_null', (SELECT sum(amount) FROM acc_trans WHERE trans_id IN ((SELECT gl_id FROM payments_immo WHERE id = v_pay), (r ->> 'storno_gl_id')::integer)), 0.00);
    PERFORM pg_temp.assert_eq('rev_umsatz_offen', (SELECT cleared FROM bank_transactions WHERE id = v_bt2), false);
    PERFORM pg_temp.assert_eq('rev_wiederholung', immo_payment_reverse(v_pay, 'nochmal') ->> 'already_reversed', 'true');
    PERFORM pg_temp.expect_fail(format('SELECT immo_payment_reverse(%s, ''x'')', v_pay), 'IMMO_REASON_REQUIRED');

    -- Abschlusssperre defaults.closedto
    UPDATE defaults SET closedto = DATE '2026-02-28';
    PERFORM pg_temp.expect_fail(format('SELECT immo_payment_book(%s, %s)', pg_temp.bt(100, DATE '2026-02-10', 'Miete'), v_c), 'IMMO_PERIOD_CLOSED');
    RAISE NOTICE 'OK 402-p3-buchen';
END $$;
ROLLBACK;
