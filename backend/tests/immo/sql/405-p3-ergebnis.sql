-- 405-p3-ergebnis.sql: Ergebnisrechnung (Ist, Soll, Vorjahr, keine Doppelzählung), Gewinnanzeige, Liquidität, Kautionsprüfer, Eigentümerabrechnung, Rücklagen, Forderungen, Periodensperre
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
    v_p integer; v_owner integer; v_t integer; v_vend integer; v_plot integer; v_bld integer; v_we integer; v_c integer; v_cp integer; v_cm integer; r jsonb; v_b integer; v_pay bigint; v_gl integer; v_dep integer; v_res integer; v_n integer;
    v_cash numeric; v_acc numeric;
BEGIN
    INSERT INTO parties_immo (party_type_code) VALUES ('natural_person') RETURNING id INTO v_p;
    INSERT INTO party_names_immo (party_id, name, valid_from) VALUES (v_p, 'Eigentümer Ergebnis', DATE '2015-01-01');
    INSERT INTO owners_immo (party_id, code, short_name, management_type_code, valid_from) VALUES (v_p, 'P3E', 'P3E Test', 'own', DATE '2015-01-01') RETURNING id INTO v_owner;
    INSERT INTO parties_immo (party_type_code) VALUES ('natural_person') RETURNING id INTO v_t;
    INSERT INTO party_names_immo (party_id, name, valid_from) VALUES (v_t, 'Mieter Ergebnis', DATE '2020-01-01');
    INSERT INTO parties_immo (party_type_code) VALUES ('company') RETURNING id INTO v_vend;
    INSERT INTO party_names_immo (party_id, name, valid_from) VALUES (v_vend, 'Verpächter Ergebnis', DATE '2020-01-01');
    INSERT INTO plots_immo (code, name, street, city, valid_from) VALUES ('P3E-1', 'P3E', 'Teststr. 5', 'Testort', DATE '2015-01-01') RETURNING id INTO v_plot;
    INSERT INTO buildings_immo (code, name, building_type_code, street, city, valid_from) VALUES ('P3E-H', 'Haus', 'mixed_use', 'Teststr. 5', 'Testort', DATE '2015-01-01') RETURNING id INTO v_bld;
    INSERT INTO plot_buildings_immo (plot_id, building_id, valid_from) VALUES (v_plot, v_bld, DATE '2015-01-01');
    INSERT INTO units_immo (building_id, unit_no, name, unit_type_code, valid_from) VALUES (v_bld, 'WE1', 'W1', 'apartment', DATE '2015-01-01') RETURNING id INTO v_we;
    INSERT INTO contracts_immo (contract_type_code, title, owner_id, valid_from, due_rule_code, due_day) VALUES ('lease_residential', 'WV Ergebnis', v_owner, DATE '2025-01-01', 'in_advance_first', 1) RETURNING id INTO v_c;
    INSERT INTO contract_parties_immo (contract_id, party_id, role_type_code, is_primary, valid_from) VALUES (v_c, v_p, 'landlord', false, DATE '2025-01-01'), (v_c, v_t, 'tenant', true, DATE '2025-01-01');
    INSERT INTO contract_objects_immo (contract_id, unit_id, object_role_code, valid_from) VALUES (v_c, v_we, 'main', DATE '2025-01-01');
    INSERT INTO contract_items_immo (contract_id, item_type_code, amount, valid_from) VALUES (v_c, 'net_cold_rent', 1000, DATE '2025-01-01');
    INSERT INTO contracts_immo (contract_type_code, title, owner_id, valid_from, due_rule_code, due_day) VALUES ('land_lease_in', 'Pacht aus E', v_owner, DATE '2026-01-01', 'in_advance_first', 1) RETURNING id INTO v_cp;
    INSERT INTO contract_parties_immo (contract_id, party_id, role_type_code, is_primary, valid_from) VALUES (v_cp, v_p, 'tenant', false, DATE '2026-01-01'), (v_cp, v_vend, 'landlord', true, DATE '2026-01-01');
    INSERT INTO contract_objects_immo (contract_id, plot_id, object_role_code, valid_from) VALUES (v_cp, v_plot, 'main', DATE '2026-01-01');
    INSERT INTO contract_items_immo (contract_id, item_type_code, amount, valid_from, interval_code) VALUES (v_cp, 'land_lease_rent', 100, DATE '2026-01-01', 'monthly');
    PERFORM immo_charges_generate(DATE '2025-01-01', DATE '2026-03-31', v_owner, NULL, NULL, false, NULL, false, true);
    -- 2025: Januar bis Dezember je 1000 gezahlt (Vorjahr), 2026: Januar und Februar gezahlt, März offen; Pacht Januar gezahlt
    FOR v_n IN 1..12 LOOP
        v_b := pg_temp.bt(1000, make_date(2025, v_n, 3), 'Miete', pg_temp.ib(5), 'Mieter Ergebnis');
        PERFORM immo_payment_book(v_b, v_c, NULL, NULL, 'tenant', NULL, 'manual', 1, NULL, false);
    END LOOP;
    PERFORM immo_payment_book(pg_temp.bt(1000, DATE '2026-01-03', 'Miete', pg_temp.ib(5), 'Mieter Ergebnis'), v_c, NULL, NULL, 'tenant', NULL, 'manual', 1, NULL, false);
    PERFORM immo_payment_book(pg_temp.bt(1000, DATE '2026-02-03', 'Miete', pg_temp.ib(5), 'Mieter Ergebnis'), v_c, NULL, NULL, 'tenant', NULL, 'manual', 1, NULL, false);
    v_b := pg_temp.bt(-100, DATE '2026-01-04', 'Pacht', pg_temp.ib(6), 'Verpächter Ergebnis');
    r := immo_payment_book(v_b, v_cp);
    v_gl := (r ->> 'gl_id')::integer;
    -- manuelle Abschreibung und eine Belegbuchung, die schon aus der Pachtzahlung stammt (nicht doppelt zählen)
    INSERT INTO pl_entries_immo (owner_id, building_id, category_code, label, amount_gross, amount_net, period_from, period_to, cash_date) VALUES (v_owner, v_bld, 'depreciation_expense', 'AfA', 100, 100, DATE '2026-01-01', DATE '2026-12-31', DATE '2026-12-31');
    INSERT INTO pl_bookings_immo (owner_id, building_id, category_code, gl_id, amount_gross, amount_net, period_from, cash_date) VALUES (v_owner, v_bld, 'rent_paid_expense', v_gl, 100, 100, DATE '2026-01-01', DATE '2026-01-04');

    -- Ist 2026: Einnahmen 2000, Aufwand Pacht 100 + AfA 100, kein Doppelzählen der Belegbuchung
    r := immo_pl(v_owner, DATE '2026-01-01', DATE '2026-12-31', 'cash', NULL, true, false);
    PERFORM pg_temp.assert_eq('ist_einnahmen', (r ->> 'income')::numeric, 2000.00);
    PERFORM pg_temp.assert_eq('ist_aufwand', (r ->> 'expense')::numeric, 200.00);
    PERFORM pg_temp.assert_eq('ist_gewinn', (r ->> 'profit')::numeric, 1800.00);
    PERFORM pg_temp.assert_eq('vorjahr', (r ->> 'prev_profit')::numeric, 12000.00);
    -- Soll 2026: drei Monate Miete 3000, Pacht 300 (Januar bis März), AfA 100
    r := immo_pl(v_owner, DATE '2026-01-01', DATE '2026-12-31', 'accrual', NULL, false, false);
    PERFORM pg_temp.assert_eq('soll_einnahmen', (r ->> 'income')::numeric, 3000.00);
    PERFORM pg_temp.assert_eq('soll_gewinn', (r ->> 'profit')::numeric, 3000.00 - 300.00 - 100.00);
    -- beide Grundlagen in einem Aufruf
    r := immo_pl(v_owner, DATE '2026-01-01', DATE '2026-12-31', 'both', NULL, false, false);
    PERFORM pg_temp.assert_eq('both_ist', (r -> 'main' ->> 'profit')::numeric, 1800.00);
    PERFORM pg_temp.assert_eq('both_soll', (r -> 'soll' ->> 'profit')::numeric, 2600.00);
    -- Gewinnanzeige = Summe aus immo_pl
    r := immo_profit_badge(v_owner, 2026, NULL, 'cash');
    PERFORM pg_temp.assert_eq('badge_gewinn', (r ->> 'profit')::numeric, (immo_pl(v_owner, DATE '2026-01-01', DATE '2026-12-31', 'cash', NULL, false, false) ->> 'profit')::numeric);
    PERFORM pg_temp.assert_eq('badge_vorjahr', (r ->> 'prev_year_profit')::numeric, 12000.00);
    PERFORM pg_temp.assert_eq('badge_ampel', r ->> 'traffic_light', 'amber');
    PERFORM pg_temp.expect_fail(format('SELECT immo_pl(%s, DATE ''2026-05-01'', DATE ''2026-01-01'')', v_owner), 'IMMO_PERIOD_INVALID');
    PERFORM pg_temp.expect_fail(format('SELECT immo_pl(%s, DATE ''2026-01-01'', DATE ''2026-02-01'', ''foo'')', v_owner), 'IMMO_PARAM');

    -- Liquidität: offene Märzmiete 1000 und Pacht 100 im März, danach laufen die Sollstellungen nicht weiter (nur erwartete Posten)
    INSERT INTO expected_cash_items_immo (owner_id, flow_code, expected_on, amount, category_code, note) VALUES (v_owner, 'out', DATE '2027-01-15', 500, 'maintenance_expense', 'Dach');
    r := immo_liquidity_forecast(v_owner, 24, DATE '2026-03-01', 0);
    PERFORM pg_temp.assert_eq('liq_monate', jsonb_array_length(r -> 'months'), 24);
    PERFORM pg_temp.assert_eq('liq_maerz', (r -> 'months' -> 0 ->> 'inflow')::numeric, 1000.00);
    PERFORM pg_temp.assert_eq('liq_maerz_aus', (r -> 'months' -> 0 ->> 'outflow')::numeric, 200.00);
    PERFORM pg_temp.assert_eq('liq_dach', (r -> 'months' -> 10 ->> 'outflow')::numeric, 500.00);

    -- Kaution: 1500 vereinbart (gesetzliche Grenze 3000), 1000 eingegangen
    INSERT INTO deposits_immo (contract_id, status_code, amount_agreed, legal_max_amount, valid_from) VALUES (v_c, 'partially_paid', 1500, 3000, DATE '2025-01-01') RETURNING id INTO v_dep;
    INSERT INTO deposit_transactions_immo (deposit_id, transaction_kind_code, booked_on, amount) VALUES (v_dep, 'payment_in', DATE '2025-02-01', 1000);
    r := immo_deposit_check(v_owner, DATE '2026-03-01');
    PERFORM pg_temp.assert_eq('kaution_held', (r ->> 'held_total')::numeric, 1000.00);
    -- Eigentümerabrechnung
    r := immo_owner_statement_create(v_owner, DATE '2026-01-01', DATE '2026-03-31');
    PERFORM pg_temp.assert_eq('abr_einnahmen', (r ->> 'income')::numeric, 2000.00);
    PERFORM pg_temp.assert_eq('abr_auszahlung', (r ->> 'payout')::numeric, 2000.00 - 100.00 - 0.00 - 0.00 - 0.00 - 0.00);
    PERFORM pg_temp.assert_eq('abr_wiederholung_ersetzt', (SELECT count(*)::int FROM owner_statements_immo WHERE owner_id = v_owner), 1);
    PERFORM immo_owner_statement_create(v_owner, DATE '2026-01-01', DATE '2026-03-31');
    PERFORM pg_temp.assert_eq('abr_wdh', (SELECT count(*)::int FROM owner_statements_immo WHERE owner_id = v_owner), 1);
    -- Rücklage
    INSERT INTO reserve_accounts_immo (owner_id, building_id, name, opening_balance, valid_from, target_amount) VALUES (v_owner, v_bld, 'Instandhaltung', 100, DATE '2026-01-01', 1000) RETURNING id INTO v_res;
    PERFORM immo_reserve_movement_add(v_res, DATE '2026-02-01', 300, 'transfer_in');
    PERFORM pg_temp.assert_eq('ruecklage', immo_reserve_balance(v_res, DATE '2026-03-01'), 400.00);
    PERFORM pg_temp.expect_fail(format('SELECT immo_reserve_movement_add(%s, DATE ''2026-03-01'', 9999, ''withdrawal'')', v_res), 'IMMO_RESERVE_INSUFFICIENT');
    -- Forderung und Verjährung (Regelverjährung: Ende des dritten Jahres nach Entstehung)
    r := immo_receivable_save(jsonb_build_object('contract_id', v_c, 'claim_type_code', 'damage', 'amount', 250, 'arose_on', '2026-03-10', 'reason_text', 'Schaden'));
    PERFORM pg_temp.assert_eq('verjaehrung', (r ->> 'limitation_ends_on')::date, DATE '2029-12-31');

    -- Periodensperre: Januar 2026 festgeschrieben
    INSERT INTO period_closings_immo (owner_id, period_kind_code, period_from, period_to, status_code) VALUES (v_owner, 'month', DATE '2026-01-01', DATE '2026-01-31', 'closed');
    PERFORM pg_temp.expect_fail(format('SELECT immo_payment_book(%s, %s)', pg_temp.bt(50, DATE '2026-01-20', 'Miete'), v_c), 'IMMO_PERIOD_CLOSED');
    PERFORM pg_temp.expect_fail(format('SELECT immo_payment_reverse(%s, ''Test'')', (SELECT id FROM payments_immo WHERE contract_id = v_c AND transdate = DATE '2026-01-03')), 'IMMO_PERIOD_CLOSED');
    PERFORM pg_temp.expect_fail(format($q$INSERT INTO pl_entries_immo (owner_id, category_code, amount_gross, period_from, period_to, cash_date) VALUES (%s, 'other_expense', 5, DATE '2026-01-10', DATE '2026-01-10', DATE '2026-01-10')$q$, v_owner), 'IMMO_PERIOD_CLOSED');
    PERFORM pg_temp.expect_fail(format('SELECT immo_charge_cancel(%s, ''Test'')', (SELECT id FROM charges_immo WHERE contract_id = v_c AND period_from = DATE '2026-01-01' LIMIT 1)), 'IMMO_');
    -- Gebuchte Zahlung ist unveränderbar
    PERFORM pg_temp.expect_fail(format('UPDATE payments_immo SET amount = 5 WHERE id = %s', (SELECT id FROM payments_immo WHERE contract_id = v_c AND transdate = DATE '2026-02-03')), 'IMMO_PAYMENT_IMMUTABLE');
    RAISE NOTICE 'OK 405-p3-ergebnis';
END $$;
ROLLBACK;
