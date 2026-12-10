-- 485-vp3-api-fuzz.sql: Gegenprüfung Paket 3, jede API-Aktion des Bereichs 30 mit kaputten Eingaben (falsche Typen, NULL, fremde Formen) gegen ECHTE Bezüge
-- (Vertrag, Sollstellung, Zahlung, Bankumsatz, Eigentümer): erlaubt sind nur IMMO_-Fehler, nie ein PostgreSQL-Rohfehler. Dazu der Rechtepfad (Eigentümer A sieht und ändert nichts von Eigentümer B).
\set VERBOSITY terse
BEGIN;
CREATE FUNCTION pg_temp.expect_fail(p_sql text, p_fragment text DEFAULT NULL) RETURNS void LANGUAGE plpgsql AS $f$
BEGIN
    BEGIN EXECUTE p_sql;
    EXCEPTION WHEN OTHERS THEN
        IF p_fragment IS NOT NULL AND position(p_fragment IN SQLERRM) = 0 THEN RAISE EXCEPTION 'Falsche Ablehnung: % (erwartet: %)', SQLERRM, p_fragment; END IF;
        RETURN;
    END;
    RAISE EXCEPTION 'Erwartete Ablehnung blieb aus: %', left(p_sql, 150);
END
$f$;
INSERT INTO api_functions_immo (function_name, name, min_role_code, writes, sort, is_system)
SELECT c.function_name, c.name, c.min_role_code, c.writes, c.sort, true FROM immo_platform_api_catalog() c ON CONFLICT (function_name) DO NOTHING;
DO $$
DECLARE
    r record; pl jsonb; t text; v_msg text; v_n int := 0; v_bad int := 0;
    v_pa integer; v_pb integer; v_oa integer; v_ob integer; v_ca integer; v_cb integer; v_t integer; v_bt integer; v_chb bigint; v_pay bigint; v_rr integer; res jsonb; v_pls text[];
BEGIN
    INSERT INTO parties_immo (party_type_code) VALUES ('company') RETURNING id INTO v_pa;
    INSERT INTO parties_immo (party_type_code) VALUES ('company') RETURNING id INTO v_pb;
    INSERT INTO owners_immo (party_id, short_name, valid_from) VALUES (v_pa, 'Eigentümer A', DATE '2020-01-01') RETURNING id INTO v_oa;
    INSERT INTO owners_immo (party_id, short_name, valid_from) VALUES (v_pb, 'Eigentümer B', DATE '2020-01-01') RETURNING id INTO v_ob;
    INSERT INTO parties_immo (party_type_code) VALUES ('natural_person') RETURNING id INTO v_t;
    INSERT INTO party_names_immo (party_id, name, valid_from) VALUES (v_t, 'Mustermann', DATE '2020-01-01');
    INSERT INTO contracts_immo (contract_type_code, owner_id, status_code, valid_from, due_rule_code, due_day) VALUES ('lease_residential', v_oa, 'active', DATE '2026-01-01', 'in_advance_first', 1) RETURNING id INTO v_ca;
    INSERT INTO contracts_immo (contract_type_code, owner_id, status_code, valid_from, due_rule_code, due_day) VALUES ('lease_residential', v_ob, 'active', DATE '2026-01-01', 'in_advance_first', 1) RETURNING id INTO v_cb;
    INSERT INTO contract_parties_immo (contract_id, party_id, role_type_code, is_primary, valid_from) VALUES (v_cb, v_t, 'tenant', true, DATE '2026-01-01');
    INSERT INTO contract_items_immo (contract_id, item_type_code, amount, valid_from) VALUES (v_cb, 'net_cold_rent', 500, DATE '2026-01-01');
    PERFORM immo_charges_generate(DATE '2026-01-01', DATE '2026-03-31', NULL, NULL, v_cb, false, NULL, false, true);
    SELECT id INTO v_chb FROM charges_immo WHERE contract_id = v_cb ORDER BY id LIMIT 1;
    INSERT INTO bank_transactions (transdate, valutadate, amount, remote_name, purpose, local_bank_account_id, currency_id)
    VALUES (DATE '2026-01-03', DATE '2026-01-03', 500, 'Mustermann', 'Miete', (SELECT id FROM bank_accounts WHERE chart_id = 12 ORDER BY id LIMIT 1), 1) RETURNING id INTO v_bt;
    INSERT INTO rent_reductions_immo (contract_id, reduction_kind_code, base_code, percent, valid_from, status_code) VALUES (v_cb, 'percent', 'gross_rent', 10, DATE '2026-01-01', 'announced') RETURNING id INTO v_rr;
    PERFORM immo_user_scope_save(1119, 'admin', NULL, NULL, NULL, DATE '2020-01-01', NULL);
    PERFORM set_config('oserp.employee_id', '1119', true);
    PERFORM immo_user_scope_save(1120, 'manager', v_oa, NULL, NULL, DATE '2020-01-01', NULL);
    res := immo_payment_book(v_bt, v_cb);
    SELECT id INTO v_pay FROM payments_immo WHERE contract_id = v_cb LIMIT 1;

    -- Nutzlasten mit echten Bezügen; :c Vertrag, :bt Umsatz, :ch Sollstellung, :pay Zahlung, :o Eigentümer, :rr Minderung
    v_pls := ARRAY[
'{}','null','[]','"x"','5','{"owner_id":"abc"}','{"contract_id":"abc"}','{"contract_id":[1]}','{"contract_id":{"a":1}}','{"payment_id":"z"}','{"charge_id":"z"}','{"dunning_id":"z"}','{"bank_transaction_id":"q"}','{"suggestion_id":"x"}',
'{"contract_id"::c,"period_from":"2026-13-45","period_to":"2026-01-01"}','{"contract_id"::c,"period_from":"2026-05-01","period_to":"2026-01-01"}','{"owner_id":99999999,"period_from":"2026-01-01","period_to":"2026-01-31"}',
'{"contract_id":99999999,"period_from":"2026-01-01","period_to":"2026-01-31"}','{"building_id":99999999,"period_from":"2026-01-01","period_to":"2026-01-31"}','{"contract_id"::c,"period_from":"2026-01-01","period_to":"2026-01-31","dry_run":"x"}',
'{"contract_id"::c,"amount":"abc"}','{"charge_id"::ch,"amount":"abc","reason":"Begründung ok"}','{"charge_id"::ch,"amount":[1],"reason":"Begründung ok"}','{"charge_id"::ch,"amount":-5,"reason":"Begründung ok"}','{"charge_id"::ch,"amount":1e30,"reason":"Begründung ok"}',
'{"contract_id"::c,"gross_amount":"abc","charge_kind_code":"rent","period_from":"2026-01-01","period_to":"2026-01-02"}','{"contract_id"::c,"gross_amount":1e400,"charge_kind_code":"rent","period_from":"2026-01-01","period_to":"2026-01-02"}',
'{"contract_id"::c,"gross_amount":5,"tax_rate":"x","charge_kind_code":"rent","period_from":"2026-01-01","period_to":"2026-01-02"}','{"contract_id"::c,"gross_amount":5,"tax_rate":-300,"charge_kind_code":"rent","period_from":"2026-01-01","period_to":"2026-01-02"}',
'{"contract_id"::c,"gross_amount":5,"charge_kind_code":null,"period_from":"2026-01-01","period_to":"2026-01-02"}','{"contract_id"::c,"gross_amount":5,"charge_kind_code":5,"period_from":"2026-01-01","period_to":"2026-01-02"}',
'{"contract_id"::c,"fee":"x","level_code":"dunning_1"}','{"contract_id"::c,"level_code":5}','{"contract_id"::c,"level_code":"dunning_1","charge_ids":"x"}','{"contract_id"::c,"level_code":"dunning_1","charge_ids":["a"]}','{"contract_id"::c,"level_code":"dunning_1","charge_ids":[1,null]}','{"contract_id"::c,"level_code":"dunning_1","charge_ids":{"a":1}}',
'{"contract_id"::c,"level_code":"dunning_1","pay_days":"x"}','{"contract_id"::c,"level_code":"dunning_1","pay_days":-5}','{"contract_id"::c,"level_code":"dunning_1","on":"x"}',
'{"payment_id"::pay,"bank_transaction_id":"x"}','{"payment_id"::pay,"bank_transaction_id"::bt,"fee":"x"}','{"payment_id"::pay,"bank_transaction_id":99999999}','{"payment_id"::pay,"reason":5}','{"payment_id":99999999,"reason":"Begründung ok"}',
'{"bank_transaction_id"::bt,"parts":"x"}','{"bank_transaction_id"::bt,"parts":[1,2]}','{"bank_transaction_id"::bt,"parts":[{"contract_id":"a"}]}','{"bank_transaction_id"::bt,"parts":[{"contract_id"::c,"amount":"b"}]}','{"bank_transaction_id"::bt,"parts":[{"contract_id"::c,"amount":-5}]}','{"bank_transaction_id"::bt,"parts":[{"contract_id"::c}]}','{"bank_transaction_id"::bt,"parts":[]}','{"bank_transaction_id"::bt,"parts":[null]}',
'{"bank_transaction_id"::bt,"contract_id"::c,"lines":"x"}','{"bank_transaction_id"::bt,"contract_id"::c,"lines":[1]}','{"bank_transaction_id"::bt,"contract_id"::c,"lines":[{"charge_id":"a","amount":"b"}]}','{"bank_transaction_id"::bt,"contract_id"::c,"lines":[{"charge_id"::ch}]}','{"bank_transaction_id"::bt,"contract_id"::c,"lines":[{"charge_id"::ch,"amount":-5}]}',
'{"bank_transaction_id"::bt,"contract_id"::c,"lines":[{"charge_id"::ch,"amount":99999}]}','{"bank_transaction_id"::bt,"contract_id"::c,"lines":[{"charge_id":null,"amount":5}]}','{"bank_transaction_id"::bt,"contract_id"::c,"payer_role":5}','{"bank_transaction_id"::bt,"contract_id"::c,"remainder":5}','{"bank_transaction_id"::bt,"contract_id"::c,"remainder":"x"}',
'{"bank_transaction_id":99999999,"contract_id"::c}','{"suggestion_id":99999999}','{"suggestion_id":99999999,"reason":"Begründung ok"}',
'{"contract_id"::c,"charge_ids":[:ch],"installments":"x"}','{"contract_id"::c,"charge_ids":[:ch],"installments":0}','{"contract_id"::c,"charge_ids":[:ch],"installments":99999}','{"contract_id"::c,"charge_ids":[:ch],"first_due":"x"}','{"contract_id"::c,"charge_ids":[:ch],"interest_rate_pct":"x"}','{"contract_id"::c,"charge_ids":[:ch],"kind_code":"nope"}','{"contract_id"::c,"charge_ids":"x"}','{"contract_id"::c,"charge_ids":["a"]}','{"contract_id"::c,"charge_ids":{"a":1}}',
'{"payment_plan_id":"x"}','{"payment_plan_id":999999}','{"payment_plan_id":999999,"cancel":true,"reason":"Begründung ok"}',
'{"contract_id"::c,"percent":"x","valid_from":"2026-01-01"}','{"contract_id"::c,"percent":500,"valid_from":"2026-01-01"}','{"contract_id"::c,"percent":-5,"valid_from":"2026-01-01"}','{"contract_id"::c,"reduction_kind_code":"fixed_amount","fixed_amount":"x","valid_from":"2026-01-01"}','{"contract_id"::c,"reduction_kind_code":"nope","valid_from":"2026-01-01"}',
'{"contract_id"::c,"percent":5,"valid_from":"x"}','{"contract_id"::c,"percent":5,"valid_from":"2026-01-01","valid_to":"2025-01-01"}','{"rent_reduction_id":"x"}','{"rent_reduction_id":99999999}','{"rent_reduction_id"::rr}',
'{"owner_id"::o,"from":"x"}','{"owner_id"::o,"from":"2026-01-01","to":"2025-01-01"}','{"owner_id"::o,"from":"2026-01-01","to":"2026-12-31","basis":5}','{"owner_id"::o,"from":"2026-01-01","to":"2026-12-31","basis":"x"}','{"owner_id"::o,"from":"2026-01-01","to":"2026-12-31","compare_prev":"x"}','{"owner_id"::o,"from":"2026-01-01","to":"2026-12-31","forecast":[1]}',
'{"owner_id"::o,"months":"x"}','{"owner_id"::o,"months":-5}','{"owner_id"::o,"months":99999}','{"owner_id"::o,"opening":"x"}','{"owner_id"::o,"year":"x"}','{"owner_id"::o,"year":99999}','{"owner_id"::o,"year":-1}','{"owner_id"::o,"on":"x"}','{"owner_id"::o,"stichtag":"x"}','{"owner_id":99999999,"year":2026}',
'{"owner_id"::o,"min_days":"x"}','{"owner_id"::o,"limit":"x"}','{"owner_id"::o,"limit":-1}','{"owner_id"::o,"min_open":"x"}',
'{"owner_id"::o,"amount_gross":"x","category_code":"a","period_from":"2026-01-01"}','{"owner_id"::o,"amount_net":"x","amount_gross":1,"category_code":"a","period_from":"2026-01-01"}','{"owner_id"::o,"owner_share_pct":"x","amount_gross":1,"category_code":"a","period_from":"2026-01-01"}','{"owner_id"::o,"amount_gross":1,"category_code":"nope","period_from":"2026-01-01"}',
'{"owner_id"::o,"amount_gross":1,"category_code":5,"period_from":"2026-01-01"}','{"owner_id"::o,"amount_gross":1,"category_code":"a","period_from":"x"}','{"amount_gross":1,"category_code":"a","period_from":"2026-01-01"}','{"owner_id"::o,"id":"x"}','{"owner_id"::o,"id":999999999,"amount_gross":1,"category_code":"a","period_from":"2026-01-01"}','{"id":999999999}',
'{"owner_id"::o,"auto_book_min_confidence":"x"}','{"owner_id"::o,"auto_book_min_confidence":5}','{"owner_id"::o,"amount_tolerance":-1}','{"owner_id"::o,"charge_horizon_months":"x"}','{"owner_id"::o,"charge_horizon_months":9999}','{"owner_id"::o,"posting_mode_code":"nope"}','{"owner_id"::o,"valid_from":"x"}','{"owner_id"::o,"apply_ten_day_rule":"vielleicht"}',
'{"claim_id":"x"}','{"contract_id"::c,"amount":-1,"limitation_basis_on":"2026-01-01"}','{"contract_id"::c,"amount":5}','{"contract_id"::c,"amount":5,"arose_on":"x"}','{"contract_id"::c,"amount":5,"arose_on":"2026-01-01","limitation_rule_code":"nope"}','{"contract_id"::c,"amount":5,"arose_on":"2026-01-01","claim_type_code":"nope"}','{"within_days":"x"}','{"within_days":-5}',
'{"reserve_account_id":"x"}','{"reserve_account_id":99999999,"amount":5,"kind_code":"withdrawal"}','{"reserve_account_id":99999999,"amount":"x","kind_code":"withdrawal"}','{"owner_id":99999999}',
'{"contract_id"::c,"from":"2026-01-01","to":"2026-12-31"}','{"contract_id"::c,"from":"x","to":"2026-12-31"}','{"contract_id"::c,"from":"2026-12-31","to":"2026-01-01"}','{"contract_id"::c,"basis":5}','{"contract_id"::c,"basis":"x"}','{"contract_id"::c,"stichtag":"2026-02-01"}',
'{"statement_id":"x"}','{"statement_id":999999}','{"owner_id"::o,"from":"2026-01-01","to":"2026-03-31","contract_id":"x"}'];
    FOR r IN SELECT function_name FROM api_functions_immo WHERE (sort BETWEEN 3000 AND 3399) OR function_name IN ('immo_payment_match', 'immo_charges_preview') ORDER BY 1 LOOP
        FOREACH t IN ARRAY v_pls LOOP
            -- je Nutzlast zweimal: mit eigenem Bezug (Eigentümer B, Administrator) und mit leerem Rechtepfad (Mitarbeiter 1120 darf nur Eigentümer A)
            pl := replace(replace(replace(replace(replace(replace(t, ':ch', v_chb::text), ':c', v_cb::text), ':bt', v_bt::text), ':pay', v_pay::text), ':rr', v_rr::text), ':o', v_ob::text)::jsonb;
            v_n := v_n + 1;
            BEGIN
                PERFORM immo_api(r.function_name, pl, 1119);
            EXCEPTION WHEN OTHERS THEN
                v_msg := SQLERRM;
                IF v_msg NOT LIKE 'IMMO\_%' THEN v_bad := v_bad + 1; RAISE EXCEPTION 'Rohfehler statt IMMO_-Fehler: % % -> [%] %', r.function_name, pl, SQLSTATE, left(v_msg, 120); END IF;
            END;
        END LOOP;
    END LOOP;
    IF v_n < 5000 THEN RAISE EXCEPTION 'Fuzz zu klein: % Aufrufe', v_n; END IF;
    RAISE NOTICE 'Fuzz: % Aufrufe ohne Rohfehler', v_n;

    -- Rechtepfad: Mitarbeiter 1120 (Verwalter nur für Eigentümer A) darf an Eigentümer B nichts lesen und nichts ändern
    pl := jsonb_build_object('contract_id', v_cb, 'period_from', '2026-01-01', 'period_to', '2026-03-31', 'from', '2026-01-01', 'to', '2026-12-31');
    FOREACH t IN ARRAY ARRAY['immo_api_account_statement', 'immo_api_open_items', 'immo_api_charges_generate', 'immo_api_dunning_proposals', 'immo_api_dunning_create', 'immo_api_payment_plan_save', 'immo_api_manual_charge_save', 'immo_api_rent_reduction_save', 'immo_api_management_fee'] LOOP
        PERFORM pg_temp.expect_fail(format('SELECT immo_api(%L, %L::jsonb, 1120)', t, pl::text || ''), 'IMMO_FORBIDDEN');
    END LOOP;
    FOREACH t IN ARRAY ARRAY['immo_api_pl', 'immo_api_profit_badge', 'immo_api_liquidity', 'immo_api_deposit_check', 'immo_api_owner_statement_get', 'immo_api_owner_statement_save', 'immo_api_ledger_settings_get', 'immo_api_ledger_settings_save', 'immo_api_reserves', 'immo_api_receivables_due', 'immo_api_payment_inbox', 'immo_api_payment_refresh', 'immo_api_payment_book_batch', 'immo_api_pl_entry_save', 'immo_api_pl_booking_save', 'immo_api_open_items', 'immo_api_charges_generate', 'immo_payment_match', 'immo_charges_preview'] LOOP
        PERFORM pg_temp.expect_fail(format('SELECT immo_api(%L, %L::jsonb, 1120)', t, jsonb_build_object('owner_id', v_ob, 'from', '2026-01-01', 'to', '2026-12-31', 'year', 2026, 'period_from', '2026-01-01', 'period_to', '2026-03-31', 'amount_gross', 1, 'category_code', 'x')::text), 'IMMO_FORBIDDEN');
    END LOOP;
    FOREACH t IN ARRAY ARRAY['immo_api_payment_unbook', 'immo_api_payment_chargeback'] LOOP
        PERFORM pg_temp.expect_fail(format('SELECT immo_api(%L, %L::jsonb, 1120)', t, jsonb_build_object('payment_id', v_pay, 'reason', 'Begründung ok', 'bank_transaction_id', v_bt)::text), 'IMMO_FORBIDDEN');
    END LOOP;
    FOREACH t IN ARRAY ARRAY['immo_api_charge_cancel', 'immo_api_charge_write_off'] LOOP
        PERFORM pg_temp.expect_fail(format('SELECT immo_api(%L, %L::jsonb, 1120)', t, jsonb_build_object('charge_id', v_chb, 'reason', 'Begründung ok')::text), 'IMMO_FORBIDDEN');
    END LOOP;
    PERFORM pg_temp.expect_fail(format('SELECT immo_api(%L, %L::jsonb, 1120)', 'immo_api_rent_reduction_apply', jsonb_build_object('rent_reduction_id', v_rr)::text), 'IMMO_FORBIDDEN');
    -- eigener Eigentümer A: erlaubt
    res := immo_api('immo_api_open_items', jsonb_build_object('owner_id', v_oa), 1120);
    IF NOT (res ->> 'ok')::boolean THEN RAISE EXCEPTION 'Eigentümer A darf nicht: %', res; END IF;
    res := immo_api('immo_api_pl', jsonb_build_object('owner_id', v_oa, 'from', '2026-01-01', 'to', '2026-12-31'), 1120);
    IF NOT (res ->> 'ok')::boolean THEN RAISE EXCEPTION 'Ergebnis Eigentümer A: %', res; END IF;
    RAISE NOTICE 'OK 485-vp3-api-fuzz';
END $$;
ROLLBACK;
