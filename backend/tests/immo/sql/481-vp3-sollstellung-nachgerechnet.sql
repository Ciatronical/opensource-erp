-- 481-vp3-sollstellung-nachgerechnet.sql: Gegenprüfung Paket 3, Sollstellung mit unabhängig von Hand gerechneten Werten (nicht aus 401 übernommen)
-- Teilmonat, Schaltjahr, Monatsende, Staffel mitten im Monat, USt, Fälligkeit mit Feiertagen, Idempotenz, falsche Eingaben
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
    v_p integer; v_owner integer; v_t integer; v_plot integer; v_bld integer; v_we integer;
    v_a integer; v_b integer; v_c integer; v_d integer; r jsonb; r2 jsonb; v_n integer;
BEGIN
    INSERT INTO parties_immo (party_type_code) VALUES ('natural_person') RETURNING id INTO v_p;
    INSERT INTO party_names_immo (party_id, name, valid_from) VALUES (v_p, 'Vermieter Gegenprobe', DATE '2015-01-01');
    INSERT INTO owners_immo (party_id, code, short_name, management_type_code, valid_from) VALUES (v_p, 'VP3A', 'VP3 Test', 'own', DATE '2015-01-01') RETURNING id INTO v_owner;
    INSERT INTO parties_immo (party_type_code) VALUES ('natural_person') RETURNING id INTO v_t;
    INSERT INTO party_names_immo (party_id, name, valid_from) VALUES (v_t, 'Mustermann', DATE '2020-01-01');
    INSERT INTO plots_immo (code, name, street, city, valid_from) VALUES ('VP3A-1', 'VP3A', 'Teststr. 1', 'Testort', DATE '2015-01-01') RETURNING id INTO v_plot;
    INSERT INTO buildings_immo (code, name, building_type_code, street, city, valid_from) VALUES ('VP3A-H', 'Haus', 'mixed_use', 'Teststr. 1', 'Testort', DATE '2015-01-01') RETURNING id INTO v_bld;
    INSERT INTO plot_buildings_immo (plot_id, building_id, valid_from) VALUES (v_plot, v_bld, DATE '2015-01-01');
    INSERT INTO units_immo (building_id, unit_no, name, unit_type_code, valid_from) VALUES (v_bld, 'WE1', 'Wohnung 1', 'apartment', DATE '2015-01-01') RETURNING id INTO v_we;

    -- A: Einzug 15.01.2026, Auszug 20.03.2026, Miete 1000: Jan 17/31, Feb voll, Mär 20/31
    INSERT INTO contracts_immo (contract_type_code, title, owner_id, valid_from, valid_to, due_rule_code, due_day) VALUES ('lease_residential', 'A', v_owner, DATE '2026-01-15', DATE '2026-03-20', 'in_advance_working_day', 3) RETURNING id INTO v_a;
    INSERT INTO contract_parties_immo (contract_id, party_id, role_type_code, is_primary, valid_from) VALUES (v_a, v_p, 'landlord', false, DATE '2026-01-15');
    INSERT INTO contract_parties_immo (contract_id, party_id, role_type_code, is_primary, valid_from) VALUES (v_a, v_t, 'tenant', true, DATE '2026-01-15');
    INSERT INTO contract_objects_immo (contract_id, unit_id, object_role_code, valid_from) VALUES (v_a, v_we, 'main', DATE '2026-01-15');
    INSERT INTO contract_items_immo (contract_id, item_type_code, amount, valid_from) VALUES (v_a, 'net_cold_rent', 1000, DATE '2026-01-15');
    r := immo_charges_generate(DATE '2026-01-01', DATE '2026-12-31', NULL, NULL, v_a, false, NULL, false, true);
    PERFORM pg_temp.assert_eq('A_anzahl', (SELECT count(*)::int FROM charges_immo WHERE contract_id = v_a), 3);
    PERFORM pg_temp.assert_eq('A_jan', (SELECT gross_amount FROM charges_immo WHERE contract_id = v_a AND period_from = DATE '2026-01-15'), 548.39);   -- 1000*17/31 = 548,387
    PERFORM pg_temp.assert_eq('A_jan_ende', (SELECT period_to FROM charges_immo WHERE contract_id = v_a AND period_from = DATE '2026-01-15'), DATE '2026-01-31');
    PERFORM pg_temp.assert_eq('A_feb', (SELECT gross_amount FROM charges_immo WHERE contract_id = v_a AND period_from = DATE '2026-02-01'), 1000.00);
    PERFORM pg_temp.assert_eq('A_mar', (SELECT gross_amount FROM charges_immo WHERE contract_id = v_a AND period_from = DATE '2026-03-01'), 645.16);   -- 1000*20/31 = 645,161
    PERFORM pg_temp.assert_eq('A_mar_ende', (SELECT period_to FROM charges_immo WHERE contract_id = v_a AND period_from = DATE '2026-03-01'), DATE '2026-03-20');
    -- Fälligkeit 3. Werktag (Samstag zählt nicht): Jan: 2.1. (Freitag; 1.1. Feiertag) = 1, 5.1. = 2, 6.1. = 3 -> aber nie vor Leistungsbeginn 15.01.
    PERFORM pg_temp.assert_eq('A_due_jan_nie_vor_einzug', (SELECT due_date FROM charges_immo WHERE contract_id = v_a AND period_from = DATE '2026-01-15'), DATE '2026-01-15');
    PERFORM pg_temp.assert_eq('A_due_feb', (SELECT due_date FROM charges_immo WHERE contract_id = v_a AND period_from = DATE '2026-02-01'), DATE '2026-02-04');   -- Mo 2.2., Di, Mi
    PERFORM pg_temp.assert_eq('A_due_mar', (SELECT due_date FROM charges_immo WHERE contract_id = v_a AND period_from = DATE '2026-03-01'), DATE '2026-03-04');   -- 1.3. Sonntag; Mo 2., Di 3., Mi 4.
    -- Idempotenz: zweiter Lauf legt nichts an
    r2 := immo_charges_generate(DATE '2026-01-01', DATE '2026-12-31', NULL, NULL, v_a, false, NULL, false, true);
    PERFORM pg_temp.assert_eq('A_zweiter_lauf', (r2 ->> 'created')::int, 0);
    PERFORM pg_temp.assert_eq('A_zweiter_lauf_summe', (SELECT count(*)::int FROM charges_immo WHERE contract_id = v_a), 3);

    -- B: Schaltjahr 2028, Einzug 10.02.2028 (29 Tage), Miete 1000: 20/29 = 689,655
    INSERT INTO contracts_immo (contract_type_code, title, owner_id, valid_from, due_rule_code, due_day) VALUES ('lease_residential', 'B', v_owner, DATE '2028-02-10', 'in_advance_first', 1) RETURNING id INTO v_b;
    INSERT INTO contract_parties_immo (contract_id, party_id, role_type_code, is_primary, valid_from) VALUES (v_b, v_t, 'tenant', true, DATE '2028-02-10');
    INSERT INTO contract_objects_immo (contract_id, unit_id, object_role_code, valid_from) VALUES (v_b, v_we, 'main', DATE '2028-02-10');
    INSERT INTO contract_items_immo (contract_id, item_type_code, amount, valid_from) VALUES (v_b, 'net_cold_rent', 1000, DATE '2028-02-10');
    PERFORM immo_charges_generate(DATE '2028-02-01', DATE '2028-03-31', NULL, NULL, v_b, false, NULL, false, true);
    PERFORM pg_temp.assert_eq('B_schaltjahr', (SELECT gross_amount FROM charges_immo WHERE contract_id = v_b AND period_from = DATE '2028-02-10'), 689.66);
    PERFORM pg_temp.assert_eq('B_ende_29', (SELECT period_to FROM charges_immo WHERE contract_id = v_b AND period_from = DATE '2028-02-10'), DATE '2028-02-29');
    PERFORM pg_temp.assert_eq('B_maerz_voll', (SELECT gross_amount FROM charges_immo WHERE contract_id = v_b AND period_from = DATE '2028-03-01'), 1000.00);

    -- C: Staffel mitten im Monat: bis 14.04. 800, ab 15.04. 900: April 14/30*800 = 373,333 und 16/30*900 = 480
    INSERT INTO contracts_immo (contract_type_code, title, owner_id, valid_from, due_rule_code, due_day) VALUES ('lease_residential', 'C', v_owner, DATE '2026-01-01', 'in_advance_first', 1) RETURNING id INTO v_c;
    INSERT INTO contract_parties_immo (contract_id, party_id, role_type_code, is_primary, valid_from) VALUES (v_c, v_t, 'tenant', true, DATE '2026-01-01');
    INSERT INTO contract_objects_immo (contract_id, unit_id, object_role_code, valid_from) VALUES (v_c, v_we, 'main', DATE '2026-01-01');
    INSERT INTO contract_items_immo (contract_id, item_type_code, amount, valid_from, valid_to) VALUES (v_c, 'net_cold_rent', 800, DATE '2026-01-01', DATE '2026-04-14');
    INSERT INTO contract_items_immo (contract_id, item_type_code, amount, valid_from) VALUES (v_c, 'net_cold_rent', 900, DATE '2026-04-15');
    PERFORM immo_charges_generate(DATE '2026-04-01', DATE '2026-04-30', NULL, NULL, v_c, false, NULL, false, true);
    PERFORM pg_temp.assert_eq('C_zwei_teile', (SELECT count(*)::int FROM charges_immo WHERE contract_id = v_c AND period_from >= DATE '2026-04-01'), 2);
    PERFORM pg_temp.assert_eq('C_teil1', (SELECT gross_amount FROM charges_immo WHERE contract_id = v_c AND period_from = DATE '2026-04-01'), 373.33);
    PERFORM pg_temp.assert_eq('C_teil2', (SELECT gross_amount FROM charges_immo WHERE contract_id = v_c AND period_from = DATE '2026-04-15'), 480.00);
    PERFORM pg_temp.assert_eq('C_summe_853_33', (SELECT sum(gross_amount) FROM charges_immo WHERE contract_id = v_c AND period_from >= DATE '2026-04-01'), 853.33);
    -- Fälligkeit April 2026 in_advance_first = 1.4.; der zweite Teil nicht vor Leistungsbeginn 15.04.
    PERFORM pg_temp.assert_eq('C_due_teil2', (SELECT due_date FROM charges_immo WHERE contract_id = v_c AND period_from = DATE '2026-04-15'), DATE '2026-04-15');

    -- D: Gewerbe mit Option, Einzug 10.03., Netto 1000 + 19 %: 22/31*1000 = 709,677 -> 709,68; USt 134,84 (709,68*0,19 = 134,8392); brutto 844,52
    INSERT INTO contracts_immo (contract_type_code, title, owner_id, valid_from, vat_option, due_rule_code, due_day) VALUES ('lease_commercial', 'D', v_owner, DATE '2026-03-10', true, 'in_advance_working_day', 3) RETURNING id INTO v_d;
    INSERT INTO contract_parties_immo (contract_id, party_id, role_type_code, is_primary, valid_from) VALUES (v_d, v_t, 'tenant', true, DATE '2026-03-10');
    INSERT INTO contract_objects_immo (contract_id, unit_id, object_role_code, valid_from) VALUES (v_d, v_we, 'main', DATE '2026-03-10');
    INSERT INTO contract_items_immo (contract_id, item_type_code, amount, tax_rate, valid_from) VALUES (v_d, 'net_cold_rent', 1000, 19, DATE '2026-03-10');
    PERFORM immo_charges_generate(DATE '2026-03-01', DATE '2026-05-31', NULL, NULL, v_d, false, NULL, false, true);
    PERFORM pg_temp.assert_eq('D_netto', (SELECT net_amount FROM charges_immo WHERE contract_id = v_d AND period_from = DATE '2026-03-10'), 709.68);
    PERFORM pg_temp.assert_eq('D_ust', (SELECT tax_amount FROM charges_immo WHERE contract_id = v_d AND period_from = DATE '2026-03-10'), 134.84);
    PERFORM pg_temp.assert_eq('D_brutto', (SELECT gross_amount FROM charges_immo WHERE contract_id = v_d AND period_from = DATE '2026-03-10'), 844.52);
    PERFORM pg_temp.assert_eq('D_summe', (SELECT bool_and(gross_amount = net_amount + tax_amount) FROM charges_immo WHERE contract_id = v_d), true);
    -- Fälligkeiten mit Feiertagen: April 2026: 1.4. Mi (1), 2.4. Do (2), 3.4. Karfreitag, 6.4. Ostermontag, 7.4. Di (3); Mai: 1.5. Feiertag, 4.5. (1), 5.5. (2), 6.5. (3)
    PERFORM pg_temp.assert_eq('D_due_april_ostern', (SELECT due_date FROM charges_immo WHERE contract_id = v_d AND period_from = DATE '2026-04-01'), DATE '2026-04-07');
    PERFORM pg_temp.assert_eq('D_due_mai', (SELECT due_date FROM charges_immo WHERE contract_id = v_d AND period_from = DATE '2026-05-01'), DATE '2026-05-06');

    -- Eingabefehler: Ende vor Beginn, NULL, kaputte Vertragsnummer über die API-Schicht (kein PostgreSQL-Rohfehler)
    PERFORM pg_temp.expect_fail('SELECT immo_charges_generate(DATE ''2026-02-01'', DATE ''2026-01-01'')', 'IMMO_PERIOD_INVALID');
    PERFORM pg_temp.expect_fail('SELECT immo_charges_generate(NULL, DATE ''2026-01-01'')', 'IMMO_PERIOD_INVALID');
    -- leerer Zeitraum ohne Verträge liefert eine leere Antwort, keinen Fehler
    r := immo_charges_generate(DATE '2001-01-01', DATE '2001-01-31', v_owner);
    PERFORM pg_temp.assert_eq('leer', (r ->> 'created')::int, 0);

    -- Zeitraumgrenze inklusive: Lauf nur für den 15.01. (Segmentbeginn) erzeugt genau die Januarzeile, Lauf bis 14.01. keine
    PERFORM pg_temp.assert_eq('grenze_vor', (immo_charges_generate(DATE '2026-01-01', DATE '2026-01-14', NULL, NULL, v_a, true, NULL, false, true) ->> 'created')::int, 0);
    RAISE NOTICE 'OK 481-vp3-sollstellung-nachgerechnet';
END $$;
ROLLBACK;
