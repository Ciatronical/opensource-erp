-- 486-vp3-vorauszahlungen.sql: Gegenprüfung Paket 3, immo_prepayments_for_settlement (Vorauszahlungen für die Abrechnung, Soll und Ist nach Leistungsmonat),
-- von Hand gerechnet. Fund: die Funktion war STABLE und legte eine Zwischentabelle an (CREATE TABLE in nicht-volatiler Funktion) und lief nie.
\set VERBOSITY terse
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
DO $$
DECLARE
    v_p integer; v_owner integer; v_t integer; v_c integer; v_c2 integer; r jsonb; v_bt integer;
BEGIN
    INSERT INTO parties_immo (party_type_code) VALUES ('natural_person') RETURNING id INTO v_p;
    INSERT INTO owners_immo (party_id, code, short_name, management_type_code, valid_from) VALUES (v_p, 'VP3D', 'VP3D', 'own', DATE '2015-01-01') RETURNING id INTO v_owner;
    INSERT INTO parties_immo (party_type_code) VALUES ('natural_person') RETURNING id INTO v_t;
    INSERT INTO contracts_immo (contract_type_code, title, owner_id, valid_from, due_rule_code, due_day) VALUES ('lease_residential', 'PP1', v_owner, DATE '2026-01-01', 'in_advance_first', 1) RETURNING id INTO v_c;
    INSERT INTO contract_parties_immo (contract_id, party_id, role_type_code, is_primary, valid_from) VALUES (v_c, v_t, 'tenant', true, DATE '2026-01-01');
    INSERT INTO contract_items_immo (contract_id, item_type_code, amount, valid_from) VALUES (v_c, 'prepayment_operating', 100, DATE '2026-01-01'), (v_c, 'prepayment_heating', 70, DATE '2026-01-01');

    -- ohne Sollstellungen: abgeleitet aus den Positionen (Probelauf), Januar bis Dezember: 12 * 170 = 2040
    r := immo_prepayments_for_settlement(v_c, DATE '2026-01-01', DATE '2026-12-31', 'soll');
    PERFORM pg_temp.assert_eq('abgeleitet', (r ->> 'derived')::boolean, true);
    PERFORM pg_temp.assert_eq('abgeleitet_summe', (r ->> 'total_gross')::numeric, 2040.00);
    PERFORM pg_temp.assert_eq('abgeleitet_nichts_geschrieben', (SELECT count(*)::int FROM charges_immo WHERE contract_id = v_c), 0);
    -- Teilzeitraum 16.03. bis 30.06.: (16/31 + 3) * 170 = 597,742
    PERFORM pg_temp.assert_eq('teilzeitraum', (immo_prepayments_for_settlement(v_c, DATE '2026-03-16', DATE '2026-06-30', 'soll') ->> 'total_gross')::numeric, 597.74);

    -- mit Sollstellungen Januar und Februar; Zahlung 170 für Januar, 100 für Februar (Teilzahlung: 100*100/170 = 58,82 Betriebskosten, 41,18 Heizung)
    PERFORM immo_charges_generate(DATE '2026-01-01', DATE '2026-02-28', NULL, NULL, v_c, false, NULL, false, true);
    INSERT INTO bank_transactions (transdate, valutadate, amount, remote_name, purpose, local_bank_account_id, currency_id)
    VALUES (DATE '2026-01-02', DATE '2026-01-02', 170, 'Mustermann', 'Januar', (SELECT id FROM bank_accounts WHERE chart_id = 12 ORDER BY id LIMIT 1), 1) RETURNING id INTO v_bt;
    PERFORM immo_payment_book(v_bt, v_c);
    INSERT INTO bank_transactions (transdate, valutadate, amount, remote_name, purpose, local_bank_account_id, currency_id)
    VALUES (DATE '2026-02-02', DATE '2026-02-02', 100, 'Mustermann', 'Februar', (SELECT id FROM bank_accounts WHERE chart_id = 12 ORDER BY id LIMIT 1), 1) RETURNING id INTO v_bt;
    PERFORM immo_payment_book(v_bt, v_c);
    r := immo_prepayments_for_settlement(v_c, DATE '2026-01-01', DATE '2026-02-28', 'ist');
    PERFORM pg_temp.assert_eq('ist_nicht_abgeleitet', (r ->> 'derived')::boolean, false);
    PERFORM pg_temp.assert_eq('ist_summe', (r ->> 'total_gross')::numeric, 270.00);
    PERFORM pg_temp.assert_eq('soll_summe', (r -> 'soll_vs_ist' ->> 'soll')::numeric, 340.00);
    PERFORM pg_temp.assert_eq('diff', (r -> 'soll_vs_ist' ->> 'diff')::numeric, 70.00);
    PERFORM pg_temp.assert_eq('ist_betriebskosten', (SELECT (k ->> 'amount_ist')::numeric FROM jsonb_array_elements(r -> 'by_kind') k WHERE k ->> 'item_type' = 'prepayment_operating'), 158.82);
    PERFORM pg_temp.assert_eq('ist_heizung', (SELECT (k ->> 'amount_ist')::numeric FROM jsonb_array_elements(r -> 'by_kind') k WHERE k ->> 'item_type' = 'prepayment_heating'), 111.18);
    PERFORM pg_temp.assert_eq('soll_betriebskosten', (SELECT (k ->> 'amount_gross')::numeric FROM jsonb_array_elements(r -> 'by_kind') k WHERE k ->> 'item_type' = 'prepayment_operating'), 200.00);
    -- zweite Hälfte Februar: halbe Februar-Sollstellung (14/28) und halbe Ist-Zahlung: Soll 85, Ist 50
    r := immo_prepayments_for_settlement(v_c, DATE '2026-02-15', DATE '2026-02-28', 'ist');
    PERFORM pg_temp.assert_eq('halb_ist', (r ->> 'total_gross')::numeric, 50.00);
    PERFORM pg_temp.assert_eq('halb_soll', (r -> 'soll_vs_ist' ->> 'soll')::numeric, 85.00);
    -- Filter auf die Abrechnungsart: nur Heizung
    PERFORM pg_temp.assert_eq('filter_art', (SELECT count(*)::int FROM jsonb_array_elements(immo_prepayments_for_settlement(v_c, DATE '2026-01-01', DATE '2026-02-28', 'soll', 'nonexistent') -> 'by_kind')), 0);
    -- Fehler
    PERFORM pg_temp.expect_fail(format('SELECT immo_prepayments_for_settlement(%s, DATE ''2026-01-01'', DATE ''2026-02-28'', ''x'')', v_c), 'IMMO_MODE_INVALID');
    PERFORM pg_temp.expect_fail(format('SELECT immo_prepayments_for_settlement(%s, DATE ''2026-03-01'', DATE ''2026-02-28'', ''soll'')', v_c), 'IMMO_PERIOD_INVALID');
    PERFORM pg_temp.expect_fail('SELECT immo_prepayments_for_settlement(99999999, DATE ''2026-01-01'', DATE ''2026-02-28'', ''soll'')', 'IMMO_NOT_FOUND');
    PERFORM pg_temp.expect_fail(format('SELECT immo_prepayments_for_settlement(%s, NULL, DATE ''2026-02-28'', ''soll'')', v_c), 'IMMO_PERIOD_INVALID');
    -- zweimal in einer Transaktion (frühere Fassung scheiterte an der Zwischentabelle) liefert dasselbe
    PERFORM pg_temp.assert_eq('wiederholt', (immo_prepayments_for_settlement(v_c, DATE '2026-01-01', DATE '2026-02-28', 'ist') ->> 'total_gross')::numeric, 270.00);
    RAISE NOTICE 'OK 486-vp3-vorauszahlungen';
END $$;
ROLLBACK;
