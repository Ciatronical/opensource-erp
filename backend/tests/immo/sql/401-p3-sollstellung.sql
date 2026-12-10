-- 401-p3-sollstellung.sql: Sollstellung (Normalfall, Teilmonat, Staffel mitten im Monat, USt Gewerbe, Idempotenz, Werktage, Reparatur, Sperre)
-- Eigene Testdaten, alles in ROLLBACK.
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
    v_p integer; v_owner integer; v_t integer; v_t2 integer; v_plot integer; v_bld integer; v_we integer; v_ge integer;
    v_c integer; v_cg integer; r jsonb; v_n integer; v_sum numeric; v_due date; v_id bigint;
BEGIN
    INSERT INTO parties_immo (party_type_code) VALUES ('natural_person') RETURNING id INTO v_p;
    INSERT INTO party_names_immo (party_id, name, valid_from) VALUES (v_p, 'Vermieter Test', DATE '2015-01-01');
    INSERT INTO owners_immo (party_id, code, short_name, management_type_code, valid_from) VALUES (v_p, 'P3A', 'P3 Test', 'own', DATE '2015-01-01') RETURNING id INTO v_owner;
    INSERT INTO parties_immo (party_type_code) VALUES ('natural_person') RETURNING id INTO v_t;
    INSERT INTO party_names_immo (party_id, name, valid_from) VALUES (v_t, 'Mieter Eins', DATE '2020-01-01');
    INSERT INTO parties_immo (party_type_code) VALUES ('company') RETURNING id INTO v_t2;
    INSERT INTO party_names_immo (party_id, name, valid_from) VALUES (v_t2, 'Gewerbe GmbH', DATE '2020-01-01');
    INSERT INTO plots_immo (code, name, street, city, valid_from) VALUES ('P3A-1', 'P3A', 'Teststr. 1', 'Testort', DATE '2015-01-01') RETURNING id INTO v_plot;
    INSERT INTO buildings_immo (code, name, building_type_code, street, city, valid_from) VALUES ('P3A-H', 'Haus', 'mixed_use', 'Teststr. 1', 'Testort', DATE '2015-01-01') RETURNING id INTO v_bld;
    INSERT INTO plot_buildings_immo (plot_id, building_id, valid_from) VALUES (v_plot, v_bld, DATE '2015-01-01');
    INSERT INTO units_immo (building_id, unit_no, name, unit_type_code, valid_from) VALUES (v_bld, 'WE1', 'Wohnung', 'apartment', DATE '2015-01-01') RETURNING id INTO v_we;
    INSERT INTO units_immo (building_id, unit_no, name, unit_type_code, valid_from) VALUES (v_bld, 'GE1', 'Gewerbe', 'restaurant', DATE '2015-01-01') RETURNING id INTO v_ge;

    -- Wohnraum: Kaltmiete 430, Staffel ab 16.03. 460; NK-Vorauszahlung 100; Fälligkeit 3. Werktag
    INSERT INTO contracts_immo (contract_type_code, title, owner_id, valid_from, due_rule_code, due_day) VALUES ('lease_residential', 'WV Test', v_owner, DATE '2026-01-01', 'in_advance_working_day', 3) RETURNING id INTO v_c;
    INSERT INTO contract_parties_immo (contract_id, party_id, role_type_code, is_primary, valid_from) VALUES (v_c, v_p, 'landlord', false, DATE '2026-01-01');
    INSERT INTO contract_parties_immo (contract_id, party_id, role_type_code, is_primary, valid_from) VALUES (v_c, v_t, 'tenant', true, DATE '2026-01-01');
    INSERT INTO contract_objects_immo (contract_id, unit_id, object_role_code, valid_from) VALUES (v_c, v_we, 'main', DATE '2026-01-01');
    INSERT INTO contract_items_immo (contract_id, item_type_code, amount, valid_from, valid_to) VALUES (v_c, 'net_cold_rent', 430, DATE '2026-01-01', DATE '2026-03-15');
    INSERT INTO contract_items_immo (contract_id, item_type_code, amount, valid_from) VALUES (v_c, 'net_cold_rent', 460, DATE '2026-03-16');
    INSERT INTO contract_items_immo (contract_id, item_type_code, amount, valid_from) VALUES (v_c, 'prepayment_operating', 100, DATE '2026-01-01');

    r := immo_charges_generate(DATE '2026-01-01', DATE '2026-02-28', NULL, NULL, v_c, true, NULL, false, true);
    PERFORM pg_temp.assert_eq('probe_created', (r ->> 'created')::int, 4);
    PERFORM pg_temp.assert_eq('probe_nothing_written', (SELECT count(*)::int FROM charges_immo WHERE contract_id = v_c), 0);

    r := immo_charges_generate(DATE '2026-01-01', DATE '2026-03-31', NULL, NULL, v_c, false, NULL, false, true);
    RAISE NOTICE 'run: %', r - 'charges';
    PERFORM pg_temp.assert_eq('anzahl', (SELECT count(*)::int FROM charges_immo WHERE contract_id = v_c), 7);
    -- Teilmonat taggenau: 430 * 15/31 und 460 * 16/31
    PERFORM pg_temp.assert_eq('teil_alt', (SELECT gross_amount FROM charges_immo WHERE contract_id = v_c AND charge_kind_code = 'rent' AND period_from = DATE '2026-03-01'), round(430 * 15 / 31.0, 2));
    PERFORM pg_temp.assert_eq('teil_neu', (SELECT gross_amount FROM charges_immo WHERE contract_id = v_c AND charge_kind_code = 'rent' AND period_from = DATE '2026-03-16'), round(460 * 16 / 31.0, 2));
    PERFORM pg_temp.assert_eq('summe', (SELECT sum(gross_amount) FROM charges_immo WHERE contract_id = v_c), 1605.48);
    -- Fälligkeit: 3. Werktag (Januar 2026: 01.01. Feiertag, 02.01. Fr = 1, 05. = 2, 06. = 3 (Feiertag Heilige Drei Könige nur regional))
    SELECT due_date INTO v_due FROM charges_immo WHERE contract_id = v_c AND charge_kind_code = 'rent' AND period_from = DATE '2026-02-01';
    PERFORM pg_temp.assert_eq('faellig_feb', v_due, DATE '2026-02-04');   -- Mo 02.02., Di 03.02., Mi 04.02.
    -- Idempotenz
    r := immo_charges_generate(DATE '2026-01-01', DATE '2026-03-31', NULL, NULL, v_c, false, NULL, false, true);
    PERFORM pg_temp.assert_eq('idem_created', (r ->> 'created')::int, 0);
    PERFORM pg_temp.assert_eq('idem_skipped', (r ->> 'skipped')::int, 7);
    PERFORM pg_temp.assert_eq('idem_count', (SELECT count(*)::int FROM charges_immo WHERE contract_id = v_c), 7);
    -- Rückwirkende Änderung der Position: Korrekturbedarf, dann Reparatur
    UPDATE contract_items_immo SET amount = 110 WHERE contract_id = v_c AND item_type_code = 'prepayment_operating';
    r := immo_charges_generate(DATE '2026-01-01', DATE '2026-03-31', NULL, NULL, v_c, false, NULL, false, true);
    PERFORM pg_temp.assert_eq('korrektur_n', jsonb_array_length(r -> 'corrections_needed'), 3);
    r := immo_charges_generate(DATE '2026-01-01', DATE '2026-03-31', NULL, NULL, v_c, false, NULL, true, true);
    PERFORM pg_temp.assert_eq('repair_summe', (SELECT sum(gross_amount) FROM charges_immo WHERE contract_id = v_c AND charge_kind_code = 'nk_advance'), 330.00);
    r := immo_charges_generate(DATE '2026-01-01', DATE '2026-03-31', NULL, NULL, v_c, false, NULL, false, true);
    PERFORM pg_temp.assert_eq('repair_idem', jsonb_array_length(r -> 'corrections_needed'), 0);

    -- Gewerbe mit Option: 2750 netto + 19 % = 522,50 / 3272,50
    INSERT INTO contracts_immo (contract_type_code, title, owner_id, valid_from, vat_option, due_rule_code, due_day) VALUES ('lease_commercial', 'GV Test', v_owner, DATE '2026-01-01', true, 'in_advance_first', 1) RETURNING id INTO v_cg;
    INSERT INTO contract_parties_immo (contract_id, party_id, role_type_code, is_primary, valid_from) VALUES (v_cg, v_p, 'landlord', false, DATE '2026-01-01');
    INSERT INTO contract_parties_immo (contract_id, party_id, role_type_code, is_primary, valid_from) VALUES (v_cg, v_t2, 'tenant', true, DATE '2026-01-01');
    INSERT INTO contract_objects_immo (contract_id, unit_id, object_role_code, valid_from) VALUES (v_cg, v_ge, 'main', DATE '2026-01-01');
    INSERT INTO contract_items_immo (contract_id, item_type_code, amount, tax_rate, valid_from) VALUES (v_cg, 'net_cold_rent', 2750, 19, DATE '2026-01-01');
    r := immo_charges_generate(DATE '2026-04-01', DATE '2026-04-30', NULL, NULL, v_cg, false, NULL, false, true);
    PERFORM pg_temp.assert_eq('gew_created', (r ->> 'created')::int, 1);
    PERFORM pg_temp.assert_eq('gew_net', (SELECT net_amount FROM charges_immo WHERE contract_id = v_cg), 2750.00);
    PERFORM pg_temp.assert_eq('gew_tax', (SELECT tax_amount FROM charges_immo WHERE contract_id = v_cg), 522.50);
    PERFORM pg_temp.assert_eq('gew_gross', (SELECT gross_amount FROM charges_immo WHERE contract_id = v_cg), 3272.50);
    PERFORM pg_temp.assert_eq('gew_faellig', (SELECT due_date FROM charges_immo WHERE contract_id = v_cg), DATE '2026-04-01');

    -- Mietkonto und offene Posten
    r := immo_account_statement(v_c);
    PERFORM pg_temp.assert_eq('konto_open', (r -> 'balance' ->> 'open')::numeric, 1605.48 + 30);
    r := immo_open_items(v_owner, NULL, NULL, DATE '2026-12-31');
    PERFORM pg_temp.assert_eq('op_total', (r ->> 'total_open')::numeric, 1605.48 + 30 + 3272.50);

    -- Stornieren und Ausbuchen
    SELECT id INTO v_id FROM charges_immo WHERE contract_id = v_cg;
    r := immo_charge_write_off(v_id, 272.50, 'Kulanz', NULL, 'waiver_agreement');
    PERFORM pg_temp.assert_eq('wo_status', r ->> 'status', 'open');
    PERFORM pg_temp.assert_eq('wo_cache', (SELECT allocated_amount FROM charges_immo WHERE id = v_id), 272.50);
    PERFORM pg_temp.expect_fail(format('SELECT immo_charge_cancel(%s, ''Test'')', v_id), 'IMMO_CHARGE_ALLOCATED');
    PERFORM pg_temp.expect_fail(format('DELETE FROM charges_immo WHERE id = %s', v_id), 'IMMO_CHG_IMMUTABLE');
    PERFORM pg_temp.expect_fail(format('UPDATE charges_immo SET gross_amount = 1 WHERE id = %s', v_id), 'IMMO_CHG_IMMUTABLE');
    PERFORM pg_temp.expect_fail('SELECT immo_charges_generate(DATE ''2026-05-31'', DATE ''2026-05-01'')', 'IMMO_PERIOD_INVALID');
    SELECT id INTO v_id FROM charges_immo WHERE contract_id = v_c AND charge_kind_code = 'rent' AND period_from = DATE '2026-01-01';
    r := immo_charge_cancel(v_id, 'Fehlbuchung');
    PERFORM pg_temp.assert_eq('storno', (SELECT status_code FROM charges_immo WHERE id = v_id), 'cancelled');

    -- Periodensperre
    INSERT INTO period_closings_immo (owner_id, period_kind_code, period_from, period_to, status_code) VALUES (v_owner, 'month', DATE '2026-05-01', DATE '2026-05-31', 'closed');
    r := immo_charges_generate(DATE '2026-05-01', DATE '2026-05-31', NULL, NULL, v_c, false, NULL, false, true);
    PERFORM pg_temp.assert_eq('sperre_created', (r ->> 'created')::int, 0);
    PERFORM pg_temp.assert_eq('sperre_warn', r -> 'warnings' -> 0 ->> 'code', 'CLOSED_PERIOD');
    PERFORM pg_temp.expect_fail(format($q$INSERT INTO charges_immo (contract_id, owner_id, direction_code, charge_kind_code, period_from, period_to, due_date, gross_amount) VALUES (%s, %s, 'income', 'rent', DATE '2026-05-01', DATE '2026-05-31', DATE '2026-05-03', 5)$q$, v_c, v_owner), 'IMMO_PERIOD_CLOSED');
    RAISE NOTICE 'OK 401-p3-sollstellung';
END $$;
ROLLBACK;
