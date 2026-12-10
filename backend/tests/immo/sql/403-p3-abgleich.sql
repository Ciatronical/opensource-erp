-- 403-p3-abgleich.sql: Bankabgleich (Erkennung, sichere Fälle, alle sicheren buchen, Wiederholung, Ablehnen mit Lernen, manuelle Zuordnung, Vorschau)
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
    v_p integer; v_owner integer; v_t integer; v_t2 integer; v_plot integer; v_bld integer; v_we integer; v_we2 integer; v_c integer; v_c2 integer;
    r jsonb; v_b1 integer; v_b2 integer; v_b3 integer; v_b4 integer; v_s bigint; v_n integer;
BEGIN
    INSERT INTO parties_immo (party_type_code) VALUES ('natural_person') RETURNING id INTO v_p;
    INSERT INTO party_names_immo (party_id, name, valid_from) VALUES (v_p, 'Vermieter Abgleich', DATE '2015-01-01');
    INSERT INTO owners_immo (party_id, code, short_name, management_type_code, valid_from) VALUES (v_p, 'P3C', 'P3C Test', 'own', DATE '2015-01-01') RETURNING id INTO v_owner;
    INSERT INTO ledger_bank_accounts_immo (owner_id, purpose_code, bank_account_id, use_for_matching, valid_from) VALUES (v_owner, 'rent_collection', (SELECT id FROM bank_accounts WHERE chart_id = 12 ORDER BY id LIMIT 1), true, DATE '2015-01-01');
    INSERT INTO parties_immo (party_type_code) VALUES ('natural_person') RETURNING id INTO v_t;
    INSERT INTO party_names_immo (party_id, name, valid_from) VALUES (v_t, 'Erika Sonnenschein', DATE '2020-01-01');
    INSERT INTO parties_immo (party_type_code) VALUES ('natural_person') RETURNING id INTO v_t2;
    INSERT INTO party_names_immo (party_id, name, valid_from) VALUES (v_t2, 'Gustav Wiesenthal', DATE '2020-01-01');
    INSERT INTO plots_immo (code, name, street, city, valid_from) VALUES ('P3C-1', 'P3C', 'Teststr. 3', 'Testort', DATE '2015-01-01') RETURNING id INTO v_plot;
    INSERT INTO buildings_immo (code, name, building_type_code, street, city, valid_from) VALUES ('P3C-H', 'Haus', 'mixed_use', 'Teststr. 3', 'Testort', DATE '2015-01-01') RETURNING id INTO v_bld;
    INSERT INTO plot_buildings_immo (plot_id, building_id, valid_from) VALUES (v_plot, v_bld, DATE '2015-01-01');
    INSERT INTO units_immo (building_id, unit_no, name, unit_type_code, valid_from) VALUES (v_bld, 'WE1', 'W1', 'apartment', DATE '2015-01-01') RETURNING id INTO v_we;
    INSERT INTO units_immo (building_id, unit_no, name, unit_type_code, valid_from) VALUES (v_bld, 'WE2', 'W2', 'apartment', DATE '2015-01-01') RETURNING id INTO v_we2;
    INSERT INTO contracts_immo (contract_type_code, title, contract_no, payment_reference, owner_id, valid_from, due_rule_code, due_day) VALUES ('lease_residential', 'WV1', 'MV-1001', 'MIETE1001', v_owner, DATE '2026-01-01', 'in_advance_first', 1) RETURNING id INTO v_c;
    INSERT INTO contract_parties_immo (contract_id, party_id, role_type_code, is_primary, valid_from) VALUES (v_c, v_p, 'landlord', false, DATE '2026-01-01'), (v_c, v_t, 'tenant', true, DATE '2026-01-01');
    INSERT INTO contract_objects_immo (contract_id, unit_id, object_role_code, valid_from) VALUES (v_c, v_we, 'main', DATE '2026-01-01');
    INSERT INTO contract_items_immo (contract_id, item_type_code, amount, valid_from) VALUES (v_c, 'net_cold_rent', 400, DATE '2026-01-01'), (v_c, 'prepayment_operating', 100, DATE '2026-01-01');
    INSERT INTO contracts_immo (contract_type_code, title, contract_no, owner_id, valid_from, due_rule_code, due_day) VALUES ('lease_residential', 'WV2', 'MV-1002', v_owner, DATE '2026-01-01', 'in_advance_first', 1) RETURNING id INTO v_c2;
    INSERT INTO contract_parties_immo (contract_id, party_id, role_type_code, is_primary, valid_from) VALUES (v_c2, v_p, 'landlord', false, DATE '2026-01-01'), (v_c2, v_t2, 'tenant', true, DATE '2026-01-01');
    INSERT INTO contract_objects_immo (contract_id, unit_id, object_role_code, valid_from) VALUES (v_c2, v_we2, 'main', DATE '2026-01-01');
    INSERT INTO contract_items_immo (contract_id, item_type_code, amount, valid_from) VALUES (v_c2, 'net_cold_rent', 350, DATE '2026-01-01');
    PERFORM immo_charges_generate(DATE '2026-01-01', DATE '2026-03-31', v_owner, NULL, NULL, false, NULL, false, true);

    -- 1. Referenz im Zweck: sicher, passt auf Januar
    v_b1 := pg_temp.bt(500, DATE '2026-01-03', 'Miete MIETE1001 Januar', pg_temp.ib(1), 'H Sonnenschein');
    r := immo_payment_suggest(v_b1);
    PERFORM pg_temp.assert_eq('ref_method', r -> 'best' ->> 'method', 'reference');
    PERFORM pg_temp.assert_eq('ref_contract', (r -> 'best' ->> 'contract_id')::int, v_c);
    PERFORM pg_temp.assert_eq('ref_safe', (r -> 'best' ->> 'safe')::boolean, true);
    -- 2. Name unscharf ohne Referenz: nicht sicher (Vertrauen unter Schwelle)
    v_b2 := pg_temp.bt(350, DATE '2026-01-04', 'Miete', pg_temp.ib(2), 'Gustav Wiesenthal');
    r := immo_payment_suggest(v_b2);
    PERFORM pg_temp.assert_eq('fuzzy_contract', (r -> 'best' ->> 'contract_id')::int, v_c2);
    PERFORM pg_temp.assert_eq('fuzzy_method', r -> 'best' ->> 'method', 'name_fuzzy');
    PERFORM pg_temp.assert_eq('fuzzy_not_safe', (r -> 'best' ->> 'safe')::boolean, false);
    -- 3. Überzahlung ist nie sicher
    v_b3 := pg_temp.bt(5000, DATE '2026-01-05', 'MIETE1001', pg_temp.ib(1), 'H Sonnenschein');
    r := immo_payment_suggest(v_b3);
    PERFORM pg_temp.assert_eq('over_flag', r -> 'best' -> 'flags' ? 'overpaid', true);
    PERFORM pg_temp.assert_eq('over_not_safe', (r -> 'best' ->> 'safe')::boolean, false);
    -- Vorschau ohne zu buchen
    r := immo_payment_preview(v_b1, v_c);
    PERFORM pg_temp.assert_eq('preview_legs', jsonb_array_length(r -> 'legs'), 3);
    PERFORM pg_temp.assert_eq('preview_nichts_gebucht', (SELECT count(*)::int FROM payments_immo WHERE contract_id = v_c), 0);
    -- Alle sicheren buchen: nur v_b1 (die anderen sind unsicher)
    r := immo_payments_book_safe(v_owner, NULL, NULL, NULL, NULL, 100, false);
    PERFORM pg_temp.assert_eq('safe_booked', (r ->> 'booked_count')::int, 1);
    PERFORM pg_temp.assert_eq('safe_errors', jsonb_array_length(r -> 'errors'), 0);
    PERFORM pg_temp.assert_eq('safe_cleared', (SELECT cleared FROM bank_transactions WHERE id = v_b1), true);
    -- Wiederholung bucht nichts mehr
    r := immo_payments_book_safe(v_owner, NULL, NULL, NULL, NULL, 100, false);
    PERFORM pg_temp.assert_eq('safe_wdh', (r ->> 'booked_count')::int, 0);
    PERFORM pg_temp.assert_eq('safe_wdh_zahlungen', (SELECT count(*)::int FROM payments_immo WHERE bank_transaction_id = v_b1), 1);
    -- gelernte IBAN: nächste Zahlung dieser IBAN wird als Zahlerkonto erkannt
    v_b4 := pg_temp.bt(500, DATE '2026-02-03', 'Miete Februar', pg_temp.ib(1), 'Sonnenschein');
    r := immo_payment_suggest(v_b4);
    PERFORM pg_temp.assert_eq('gelernt', r -> 'best' ->> 'method', 'payer_account');
    PERFORM pg_temp.assert_eq('gelernt_sicher', (r -> 'best' ->> 'safe')::boolean, true);
    -- Ablehnen mit Lernen: Name Wiesenthal gehört nicht zu Vertrag 2
    v_s := (immo_payment_suggest(v_b2) -> 'best' ->> 'suggestion_id')::bigint;
    r := immo_payment_reject(v_s, 'ist ein anderer Gustav');
    PERFORM pg_temp.assert_eq('reject_status', (SELECT status_code FROM payment_suggestions_immo WHERE id = v_s), 'rejected');
    PERFORM pg_temp.assert_eq('reject_ausgeschlossen', jsonb_array_length(immo_payment_suggest(v_b2) -> 'suggestions'), 0);
    PERFORM pg_temp.expect_fail(format('SELECT immo_payment_book_suggestion(%s)', v_s), 'IMMO_SUGGESTION_REJECTED');
    -- Manuelle Zuordnung mit gewählter Zeile: Februar-Miete 350 auf Vertrag 2 (Teilbetrag 200, Rest Guthaben)
    r := immo_payment_assign(v_b2, v_c2, jsonb_build_array(jsonb_build_object('charge_id', (SELECT id FROM charges_immo WHERE contract_id = v_c2 AND period_from = DATE '2026-02-01'), 'amount', 200)));
    PERFORM pg_temp.assert_eq('assign_credit', (r ->> 'unallocated')::numeric, 0.00);
    PERFORM pg_temp.assert_eq('assign_feb', (SELECT allocated_amount FROM charges_immo WHERE contract_id = v_c2 AND period_from = DATE '2026-02-01'), 200.00);
    PERFORM pg_temp.assert_eq('assign_guthaben', (SELECT sum(a.amount) FROM payment_allocations_immo a JOIN payments_immo p ON p.id = a.payment_id WHERE p.contract_id = v_c2 AND a.allocation_kind_code = 'credit'), 150.00);
    PERFORM pg_temp.expect_fail(format('SELECT immo_payment_assign(%s, %s, ''[{"charge_id": %s, "amount": 9999}]''::jsonb)', pg_temp.bt(9999, DATE '2026-03-03', 'x'), v_c2,
        (SELECT id FROM charges_immo WHERE contract_id = v_c2 AND period_from = DATE '2026-03-01')), 'IMMO_AMOUNT_EXCEEDS_OPEN');
    -- Guthaben mit der offenen März-Miete verrechnen
    r := immo_credit_apply(v_c2, NULL, DATE '2026-03-05');
    PERFORM pg_temp.assert_eq('credit_applied', (r ->> 'applied')::numeric, 150.00);
    RAISE NOTICE 'OK 403-p3-abgleich';
END $$;
ROLLBACK;
