-- 482-vp3-zahlung-nachgerechnet.sql: Gegenprüfung Paket 3, Tilgungsreihenfolge (§ 366/367 BGB) mit von Hand gerechneten Centwerten, Doppelbuchung über Verträge,
-- bereits im ERP gebuchte Umsätze, Rückgängig und neu Buchen, Zehn-Tage-Regel (§ 11 EStG)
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
CREATE OR REPLACE FUNCTION pg_temp.bt(p_amount numeric, p_on date, p_purpose text, p_iban text DEFAULT NULL, p_name text DEFAULT NULL) RETURNS integer LANGUAGE plpgsql AS $f$
DECLARE v integer;
BEGIN
    INSERT INTO bank_transactions (transdate, valutadate, amount, remote_name, remote_account_number, purpose, local_bank_account_id, currency_id)
    VALUES (p_on, p_on, p_amount, p_name, p_iban, p_purpose, (SELECT id FROM bank_accounts WHERE chart_id = 12 ORDER BY id LIMIT 1), 1) RETURNING id INTO v;
    RETURN v;
END $f$;
DO $$
DECLARE
    v_p integer; v_owner integer; v_t integer; v_plot integer; v_bld integer; v_we integer; v_we2 integer;
    v_c integer; v_c2 integer; r jsonb; v_bt integer; v_bt2 integer; v_pay bigint; v_gl integer; v_x bigint;
BEGIN
    INSERT INTO parties_immo (party_type_code) VALUES ('natural_person') RETURNING id INTO v_p;
    INSERT INTO party_names_immo (party_id, name, valid_from) VALUES (v_p, 'Vermieter Gegenprobe', DATE '2015-01-01');
    INSERT INTO owners_immo (party_id, code, short_name, management_type_code, valid_from) VALUES (v_p, 'VP3B', 'VP3B Test', 'own', DATE '2015-01-01') RETURNING id INTO v_owner;
    INSERT INTO parties_immo (party_type_code) VALUES ('natural_person') RETURNING id INTO v_t;
    INSERT INTO party_names_immo (party_id, name, valid_from) VALUES (v_t, 'Mustermann', DATE '2020-01-01');
    INSERT INTO plots_immo (code, name, street, city, valid_from) VALUES ('VP3B-1', 'VP3B', 'Teststr. 1', 'Testort', DATE '2015-01-01') RETURNING id INTO v_plot;
    INSERT INTO buildings_immo (code, name, building_type_code, street, city, valid_from) VALUES ('VP3B-H', 'Haus', 'mixed_use', 'Teststr. 1', 'Testort', DATE '2015-01-01') RETURNING id INTO v_bld;
    INSERT INTO plot_buildings_immo (plot_id, building_id, valid_from) VALUES (v_plot, v_bld, DATE '2015-01-01');
    INSERT INTO units_immo (building_id, unit_no, name, unit_type_code, valid_from) VALUES (v_bld, 'WE1', 'Wohnung 1', 'apartment', DATE '2015-01-01') RETURNING id INTO v_we;
    INSERT INTO units_immo (building_id, unit_no, name, unit_type_code, valid_from) VALUES (v_bld, 'WE2', 'Wohnung 2', 'apartment', DATE '2015-01-01') RETURNING id INTO v_we2;

    -- Vertrag 1: 430 + 100 + 70 + 20 = 620 je Monat, Januar und Februar
    INSERT INTO contracts_immo (contract_type_code, title, owner_id, valid_from, due_rule_code, due_day) VALUES ('lease_residential', 'V1', v_owner, DATE '2026-01-01', 'in_advance_first', 1) RETURNING id INTO v_c;
    INSERT INTO contract_parties_immo (contract_id, party_id, role_type_code, is_primary, valid_from) VALUES (v_c, v_t, 'tenant', true, DATE '2026-01-01');
    INSERT INTO contract_objects_immo (contract_id, unit_id, object_role_code, valid_from) VALUES (v_c, v_we, 'main', DATE '2026-01-01');
    INSERT INTO contract_items_immo (contract_id, item_type_code, amount, valid_from) VALUES (v_c, 'net_cold_rent', 430, DATE '2026-01-01'), (v_c, 'prepayment_operating', 100, DATE '2026-01-01'),
        (v_c, 'prepayment_heating', 70, DATE '2026-01-01'), (v_c, 'prepayment_electricity', 20, DATE '2026-01-01');
    PERFORM immo_charges_generate(DATE '2026-01-01', DATE '2026-02-28', NULL, NULL, v_c, false, NULL, false, true);
    -- Vertrag 2 (zweite Wohnung, gleicher Eigentümer)
    INSERT INTO contracts_immo (contract_type_code, title, owner_id, valid_from, due_rule_code, due_day) VALUES ('lease_residential', 'V2', v_owner, DATE '2026-01-01', 'in_advance_first', 1) RETURNING id INTO v_c2;
    INSERT INTO contract_parties_immo (contract_id, party_id, role_type_code, is_primary, valid_from) VALUES (v_c2, v_t, 'tenant', true, DATE '2026-01-01');
    INSERT INTO contract_objects_immo (contract_id, unit_id, object_role_code, valid_from) VALUES (v_c2, v_we2, 'main', DATE '2026-01-01');
    INSERT INTO contract_items_immo (contract_id, item_type_code, amount, valid_from) VALUES (v_c2, 'net_cold_rent', 500, DATE '2026-01-01');
    PERFORM immo_charges_generate(DATE '2026-01-01', DATE '2026-02-28', NULL, NULL, v_c2, false, NULL, false, true);

    -- § 366 ohne Bestimmung: 310 von 620 (alle fällig, gleich alt): 430/620*310 = 215, 100/620*310 = 50, 70 -> 35, 20 -> 10 (der Reihe der Ältesten nach: Januar zuerst)
    r := immo_payment_plan(v_c, 310, DATE '2026-02-02', 'Zahlung');
    PERFORM pg_temp.assert_eq('p310_summe', (SELECT sum((l ->> 'amount')::numeric) FROM jsonb_array_elements(r -> 'lines') l), 310.00);
    PERFORM pg_temp.assert_eq('p310_miete', (SELECT (l ->> 'amount')::numeric FROM jsonb_array_elements(r -> 'lines') l WHERE l ->> 'kind' = 'rent'), 215.00);
    PERFORM pg_temp.assert_eq('p310_nk', (SELECT (l ->> 'amount')::numeric FROM jsonb_array_elements(r -> 'lines') l WHERE l ->> 'kind' = 'nk_advance'), 50.00);
    PERFORM pg_temp.assert_eq('p310_januar', (SELECT count(*)::int FROM jsonb_array_elements(r -> 'lines') l WHERE l ->> 'period_from' <> '2026-01-01'), 0);
    -- 100 von 620: Anteile 69,3548 / 16,1290 / 11,2903 / 3,2258; Abrunden ergibt 99,98, die zwei Cent gehen an die größten Reste (16,129 und 3,2258)
    r := immo_payment_plan(v_c, 100, DATE '2026-02-02', 'Zahlung');
    PERFORM pg_temp.assert_eq('p100_summe', (SELECT sum((l ->> 'amount')::numeric) FROM jsonb_array_elements(r -> 'lines') l), 100.00);
    PERFORM pg_temp.assert_eq('p100_miete', (SELECT (l ->> 'amount')::numeric FROM jsonb_array_elements(r -> 'lines') l WHERE l ->> 'kind' = 'rent'), 69.35);
    PERFORM pg_temp.assert_eq('p100_nk', (SELECT (l ->> 'amount')::numeric FROM jsonb_array_elements(r -> 'lines') l WHERE l ->> 'kind' = 'nk_advance'), 16.13);
    PERFORM pg_temp.assert_eq('p100_hk', (SELECT (l ->> 'amount')::numeric FROM jsonb_array_elements(r -> 'lines') l WHERE l ->> 'kind' = 'hk_advance'), 11.29);
    PERFORM pg_temp.assert_eq('p100_strom', (SELECT (l ->> 'amount')::numeric FROM jsonb_array_elements(r -> 'lines') l WHERE l ->> 'kind' = 'utility_advance'), 3.23);
    -- Gesamtschuld 1240 (beide Monate) plus 7,77 Überzahlung: Rest als Guthaben
    r := immo_payment_plan(v_c, 1247.77, DATE '2026-02-10', 'Zahlung');
    PERFORM pg_temp.assert_eq('ueber_rest', (r ->> 'remainder')::numeric, 7.77);
    PERFORM pg_temp.assert_eq('ueber_alloc', (r ->> 'allocated')::numeric, 1240.00);
    -- Nicht angelegt: Null und negativ
    PERFORM pg_temp.expect_fail(format('SELECT immo_payment_plan(%s, 0)', v_c), 'IMMO_AMOUNT_INVALID');
    PERFORM pg_temp.expect_fail(format('SELECT immo_payment_plan(%s, -5)', v_c), 'IMMO_AMOUNT_INVALID');
    PERFORM pg_temp.expect_fail('SELECT immo_payment_plan(999999, 5)', 'IMMO_NOT_FOUND');

    -- § 367: Zinsen und Kosten vor Hauptleistung. Mahnkosten 5,00 und Zinsen 12,34 fällig; Zahlung 500 geht zuerst auf beide, Rest auf Januar-Miete
    PERFORM immo_manual_charge_save(v_c, 'dunning_fee', DATE '2026-01-20', DATE '2026-01-20', DATE '2026-01-20', 5.00);
    PERFORM immo_manual_charge_save(v_c, 'late_interest', DATE '2026-01-20', DATE '2026-01-20', DATE '2026-01-20', 12.34);
    r := immo_payment_plan(v_c, 500, DATE '2026-02-02', 'Zahlung');
    PERFORM pg_temp.assert_eq('kosten_zuerst_gebuehr', (SELECT (l ->> 'amount')::numeric FROM jsonb_array_elements(r -> 'lines') l WHERE l ->> 'kind' = 'dunning_fee'), 5.00);
    PERFORM pg_temp.assert_eq('kosten_zuerst_zins', (SELECT (l ->> 'amount')::numeric FROM jsonb_array_elements(r -> 'lines') l WHERE l ->> 'kind' = 'late_interest'), 12.34);
    PERFORM pg_temp.assert_eq('kosten_dann_haupt', (SELECT sum((l ->> 'amount')::numeric) FROM jsonb_array_elements(r -> 'lines') l WHERE l ->> 'kind' NOT IN ('dunning_fee', 'late_interest')), 482.66);
    -- Tilgungsbestimmung des Zahlers geht vor: "Miete 02/2026" bedient Februar zuerst
    r := immo_payment_plan(v_c, 200, DATE '2026-02-02', 'Miete 02/2026');
    PERFORM pg_temp.assert_eq('bestimmung_feb', (SELECT count(*)::int FROM jsonb_array_elements(r -> 'lines') l WHERE l ->> 'period_from' = '2026-01-01' AND l ->> 'kind' IN ('rent', 'nk_advance', 'hk_advance', 'utility_advance')), 0);

    -- Doppelbuchung über Verträge hinweg: derselbe Umsatz darf nicht ein zweites Mal (für einen anderen Vertrag) gebucht werden
    v_bt := pg_temp.bt(500, DATE '2026-01-03', 'Miete Januar', 'TESTKONTO-9', 'Mustermann');
    r := immo_payment_book(v_bt, v_c2);
    PERFORM pg_temp.assert_eq('v2_gebucht', (SELECT sum(allocated_amount) FROM charges_immo WHERE contract_id = v_c2), 500.00);
    PERFORM pg_temp.expect_fail(format('SELECT immo_payment_book(%s, %s)', v_bt, v_c), 'IMMO_');
    PERFORM pg_temp.assert_eq('keine_zweite_zahlung', (SELECT count(*)::int FROM payments_immo WHERE bank_transaction_id = v_bt AND status_code <> 'reversed'), 1);
    PERFORM pg_temp.assert_eq('nichts_auf_v1', (SELECT COALESCE(sum(allocated_amount), 0) FROM charges_immo WHERE contract_id = v_c), 0.00);

    -- ein Umsatz, den das ERP selbst schon als erledigt führt (cleared), wird nicht noch einmal gebucht
    v_bt2 := pg_temp.bt(620, DATE '2026-01-03', 'Miete Januar', 'TESTKONTO-9', 'Mustermann');
    UPDATE bank_transactions SET cleared = true WHERE id = v_bt2;
    PERFORM pg_temp.expect_fail(format('SELECT immo_payment_book(%s, %s)', v_bt2, v_c), 'IMMO_');
    PERFORM pg_temp.assert_eq('cleared_keine_zahlung', (SELECT count(*)::int FROM payments_immo WHERE bank_transaction_id = v_bt2), 0);

    -- Rückgängig, dann erneut buchen: danach genau eine gültige Zahlung, Summe im Hauptbuch null
    SELECT id INTO v_pay FROM payments_immo WHERE bank_transaction_id = v_bt AND status_code <> 'reversed';
    PERFORM immo_payment_reverse(v_pay, 'Fehlzuordnung');
    PERFORM pg_temp.assert_eq('rev_offen', (SELECT COALESCE(sum(allocated_amount), 0) FROM charges_immo WHERE contract_id = v_c2), 0.00);
    r := immo_payment_book(v_bt, v_c);
    PERFORM pg_temp.assert_eq('neu_v1', (SELECT sum(allocated_amount) FROM charges_immo WHERE contract_id = v_c), 500.00);
    PERFORM pg_temp.assert_eq('neu_hauptbuch_null', (SELECT sum(amount) FROM acc_trans WHERE trans_id = (r ->> 'gl_id')::integer), 0.00);
    PERFORM pg_temp.assert_eq('hauptbuch_gesamt', (SELECT COALESCE(sum(a.amount), 0) FROM acc_trans a JOIN gl ON gl.id = a.trans_id WHERE gl.notes LIKE 'Immoabrechnung Zahlung%' OR gl.notes LIKE 'Storno zu Beleg%'), 0.00);

    -- Zehn-Tage-Regel (§ 11 Abs. 1 Satz 2 EStG): Zufluss und Fälligkeit beide zwischen 22.12. und 10.01.
    PERFORM pg_temp.assert_eq('zt_klassisch', immo_p3_tax_year(DATE '2026-12-28', DATE '2027-01-03', v_owner), 2027);
    PERFORM pg_temp.assert_eq('zt_grenze_22_12', immo_p3_tax_year(DATE '2026-12-22', DATE '2027-01-10', v_owner), 2027);
    PERFORM pg_temp.assert_eq('zt_zufluss_zu_frueh', immo_p3_tax_year(DATE '2026-12-21', DATE '2027-01-03', v_owner), 2026);
    PERFORM pg_temp.assert_eq('zt_faellig_zu_spaet', immo_p3_tax_year(DATE '2026-12-28', DATE '2027-01-11', v_owner), 2026);
    PERFORM pg_temp.assert_eq('zt_nachgezahlt', immo_p3_tax_year(DATE '2027-01-10', DATE '2026-12-31', v_owner), 2026);
    PERFORM pg_temp.assert_eq('zt_nachgezahlt_zu_spaet', immo_p3_tax_year(DATE '2027-01-11', DATE '2026-12-31', v_owner), 2027);
    PERFORM pg_temp.assert_eq('zt_gleiches_jahr', immo_p3_tax_year(DATE '2026-03-05', DATE '2026-03-03', v_owner), 2026);
    PERFORM pg_temp.assert_eq('zt_ohne_faelligkeit', immo_p3_tax_year(DATE '2026-12-30', NULL, v_owner), 2026);
    RAISE NOTICE 'OK 482-vp3-zahlung-nachgerechnet';
END $$;
ROLLBACK;
