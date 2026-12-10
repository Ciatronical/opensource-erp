-- 406-p3-regeln.sql: Prüfregeln CHG, DUN, PAY, PL, RED laufen auf echten Datensätzen fehlerfrei und melden die erwarteten Befunde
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
    v_p integer; v_owner integer; v_t integer; v_plot integer; v_bld integer; v_we integer; v_c integer; r jsonb; v_d integer; v_n integer := 0; x record; v_def integer; v_pay jsonb; v_bt integer; f text;
BEGIN
    INSERT INTO parties_immo (party_type_code) VALUES ('natural_person') RETURNING id INTO v_p;
    INSERT INTO party_names_immo (party_id, name, valid_from) VALUES (v_p, 'Vermieter Regel', DATE '2015-01-01');
    INSERT INTO owners_immo (party_id, code, short_name, management_type_code, valid_from) VALUES (v_p, 'P3R', 'P3R Test', 'own', DATE '2015-01-01') RETURNING id INTO v_owner;
    INSERT INTO parties_immo (party_type_code) VALUES ('natural_person') RETURNING id INTO v_t;
    INSERT INTO party_names_immo (party_id, name, valid_from) VALUES (v_t, 'Mieter Regel', DATE '2020-01-01');
    INSERT INTO plots_immo (code, name, street, city, valid_from) VALUES ('P3R-1', 'P3R', 'Teststr. 6', 'Testort', DATE '2015-01-01') RETURNING id INTO v_plot;
    INSERT INTO buildings_immo (code, name, building_type_code, street, city, valid_from) VALUES ('P3R-H', 'Haus', 'mixed_use', 'Teststr. 6', 'Testort', DATE '2015-01-01') RETURNING id INTO v_bld;
    INSERT INTO plot_buildings_immo (plot_id, building_id, valid_from) VALUES (v_plot, v_bld, DATE '2015-01-01');
    INSERT INTO units_immo (building_id, unit_no, name, unit_type_code, valid_from) VALUES (v_bld, 'WE1', 'W1', 'apartment', DATE '2015-01-01') RETURNING id INTO v_we;
    INSERT INTO contracts_immo (contract_type_code, title, owner_id, valid_from, due_rule_code, due_day) VALUES ('lease_residential', 'WV Regel', v_owner, DATE '2026-01-01', 'in_advance_first', 1) RETURNING id INTO v_c;
    INSERT INTO contract_parties_immo (contract_id, party_id, role_type_code, is_primary, valid_from) VALUES (v_c, v_p, 'landlord', false, DATE '2026-01-01'), (v_c, v_t, 'tenant', true, DATE '2026-01-01');
    INSERT INTO contract_objects_immo (contract_id, unit_id, object_role_code, valid_from) VALUES (v_c, v_we, 'main', DATE '2026-01-01');
    INSERT INTO leases_immo (contract_id, usage_class_code) VALUES (v_c, 'residential');
    INSERT INTO contract_items_immo (contract_id, item_type_code, amount, valid_from) VALUES (v_c, 'net_cold_rent', 500, DATE '2026-01-01');
    PERFORM immo_charges_generate(DATE '2026-01-01', DATE '2026-03-31', v_owner, NULL, NULL, false, NULL, false, true);
    r := immo_dunning_create(v_c, 'reminder', DATE '2026-02-20');
    v_d := (r ->> 'dunning_id')::int;
    v_bt := pg_temp.bt(500, DATE '2026-02-10', 'Miete Januar 2026', pg_temp.ib(6), 'Mieter Regel');
    PERFORM immo_payment_book_suggestion(((immo_payment_suggest(v_bt) -> 'best') ->> 'suggestion_id')::bigint);

    -- Alle Regeln auf alle Datensätze: kein Laufzeitfehler, Ergebnis ist ein Array
    FOR x IN SELECT cr.rule_function, cr.applies_to_entity_type FROM compliance_rules_immo cr WHERE cr.rule_function ~ '^immo_rule_(chg|dun|pay|pl|red)_' LOOP
        FOR f IN SELECT id::text FROM (
            SELECT id FROM charges_immo WHERE x.applies_to_entity_type = 'charge' AND owner_id = v_owner
            UNION ALL SELECT id FROM dunnings_immo WHERE x.applies_to_entity_type = 'dunning' AND owner_id = v_owner
            UNION ALL SELECT id FROM payments_immo WHERE x.applies_to_entity_type = 'payment' AND owner_id = v_owner
            UNION ALL SELECT id FROM pl_bookings_immo WHERE x.applies_to_entity_type = 'pl_booking' AND owner_id = v_owner
            UNION ALL SELECT id FROM defects_immo WHERE x.applies_to_entity_type = 'defect'
            UNION ALL SELECT 0) q LOOP
            EXECUTE format('SELECT %I(%L::bigint, ''{}''::jsonb)', x.rule_function, f) INTO r;
            IF jsonb_typeof(r) <> 'array' THEN RAISE EXCEPTION 'Regel % liefert kein Array', x.rule_function; END IF;
            v_n := v_n + 1;
        END LOOP;
    END LOOP;
    PERFORM pg_temp.assert_eq('regeln_gelaufen', v_n > 25, true);

    -- fehlende Regelfunktionen im eigenen Bereich
    PERFORM pg_temp.assert_eq('regeln_vollstaendig', (SELECT count(*)::int FROM compliance_rules_immo cr WHERE cr.rule_function ~ '^immo_rule_(chg|dun|pay|pl|red)_'
        AND NOT EXISTS (SELECT 1 FROM pg_proc p WHERE p.proname = cr.rule_function)), 0);

    -- Befund: Umsatzsteuer auf Wohnraum
    UPDATE charges_immo SET tax_amount = 95, gross_amount = net_amount + 95 WHERE id = (SELECT max(id) FROM charges_immo WHERE contract_id = v_c AND charge_kind_code = 'rent');
    PERFORM pg_temp.assert_eq('befund_ust_wohnraum', jsonb_array_length(immo_rule_chg_vat_residential((SELECT max(id) FROM charges_immo WHERE contract_id = v_c AND charge_kind_code = 'rent'), '{}')), 1);
    RAISE NOTICE 'OK 406-p3-regeln (% Regelläufe)', v_n;
END $$;
ROLLBACK;
