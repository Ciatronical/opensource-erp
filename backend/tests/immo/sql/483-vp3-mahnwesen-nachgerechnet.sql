-- 483-vp3-mahnwesen-nachgerechnet.sql: Gegenprüfung Paket 3, Verzugszinsen (§ 288 BGB, act/365, Basiszins-Wechsel zum 01.07.2026) von Hand nachgerechnet,
-- Verbraucher/Unternehmer, Verzugspauschale, Rückstand über zwei AUFEINANDERFOLGENDE Termine (§ 543 Abs. 2 Nr. 3 BGB)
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
    v_p integer; v_owner integer; v_t integer; v_plot integer; v_bld integer; v_we integer; v_we2 integer; v_wg integer;
    v_c integer; v_g integer; r jsonb; v_ch bigint; v_d integer;
BEGIN
    -- reine Zinsrechnung: 1000 vom 01.06. bis 31.07.2026. Juni 30 Tage zu 6,27 %, Juli 31 Tage zu 6,52 % (Basiszins 1,27 bis 30.06., 1,52 ab 01.07.)
    -- 1000 * 0,0627 * 30 / 365 = 5,153425; 1000 * 0,0652 * 31 / 365 = 5,537534; Summe 10,690959 -> 10,69
    r := immo_interest_calc(1000, DATE '2026-06-01', DATE '2026-07-31', 5);
    PERFORM pg_temp.assert_eq('zins_verbraucher', (r ->> 'interest')::numeric, 10.69);
    PERFORM pg_temp.assert_eq('zins_tage', (r ->> 'days')::int, 61);
    PERFORM pg_temp.assert_eq('zins_zwei_teile', jsonb_array_length(r -> 'segments'), 2);
    PERFORM pg_temp.assert_eq('zins_teil1_tage', (r -> 'segments' -> 0 ->> 'days')::int, 30);
    PERFORM pg_temp.assert_eq('zins_teil1_satz', (r -> 'segments' -> 0 ->> 'rate_pct')::numeric, 6.27);
    PERFORM pg_temp.assert_eq('zins_teil2_satz', (r -> 'segments' -> 1 ->> 'rate_pct')::numeric, 6.52);
    -- Unternehmer 9 Punkte: 1000 * 0,1027 * 30 / 365 = 8,441096; 1000 * 0,1052 * 31 / 365 = 8,934795; Summe 17,375891 -> 17,38
    PERFORM pg_temp.assert_eq('zins_unternehmer', (immo_interest_calc(1000, DATE '2026-06-01', DATE '2026-07-31', 9) ->> 'interest')::numeric, 17.38);
    -- ein einzelner Tag: 1000 * 0,0627 / 365 = 0,171781 -> 0,17; Grenzen inklusive
    PERFORM pg_temp.assert_eq('zins_ein_tag', (immo_interest_calc(1000, DATE '2026-06-30', DATE '2026-06-30', 5) ->> 'interest')::numeric, 0.17);
    PERFORM pg_temp.assert_eq('zins_ein_tag_tage', (immo_interest_calc(1000, DATE '2026-06-30', DATE '2026-06-30', 5) ->> 'days')::int, 1);
    -- Wechsel genau am Stichtag: 30.06. (1 Tag zu 6,27) und 01.07. (1 Tag zu 6,52)
    PERFORM pg_temp.assert_eq('zins_wechseltag', (immo_interest_calc(10000, DATE '2026-06-30', DATE '2026-07-01', 5) ->> 'interest')::numeric, 3.50);   -- 10000*(0,0627+0,0652)/365 = 3,5041
    PERFORM pg_temp.expect_fail('SELECT immo_interest_calc(1000, DATE ''2010-01-01'', DATE ''2010-02-01'', 5)', 'IMMO_NO_BASE_RATE');
    PERFORM pg_temp.assert_eq('zins_null', (immo_interest_calc(NULL, DATE '2026-06-01', DATE '2026-06-30', 5) ->> 'interest')::numeric, 0.00);
    PERFORM pg_temp.assert_eq('zins_umgekehrt', (immo_interest_calc(1000, DATE '2026-06-30', DATE '2026-06-01', 5) ->> 'interest')::numeric, 0.00);

    INSERT INTO parties_immo (party_type_code) VALUES ('natural_person') RETURNING id INTO v_p;
    INSERT INTO party_names_immo (party_id, name, valid_from) VALUES (v_p, 'Vermieter Gegenprobe', DATE '2015-01-01');
    INSERT INTO owners_immo (party_id, code, short_name, management_type_code, valid_from) VALUES (v_p, 'VP3C', 'VP3C Test', 'own', DATE '2015-01-01') RETURNING id INTO v_owner;
    INSERT INTO parties_immo (party_type_code) VALUES ('natural_person') RETURNING id INTO v_t;
    INSERT INTO party_names_immo (party_id, name, valid_from) VALUES (v_t, 'Mustermann', DATE '2020-01-01');
    INSERT INTO plots_immo (code, name, street, city, valid_from) VALUES ('VP3C-1', 'VP3C', 'Teststr. 1', 'Testort', DATE '2015-01-01') RETURNING id INTO v_plot;
    INSERT INTO buildings_immo (code, name, building_type_code, street, city, valid_from) VALUES ('VP3C-H', 'Haus', 'mixed_use', 'Teststr. 1', 'Testort', DATE '2015-01-01') RETURNING id INTO v_bld;
    INSERT INTO plot_buildings_immo (plot_id, building_id, valid_from) VALUES (v_plot, v_bld, DATE '2015-01-01');
    INSERT INTO units_immo (building_id, unit_no, name, unit_type_code, valid_from) VALUES (v_bld, 'WE1', 'Wohnung 1', 'apartment', DATE '2015-01-01') RETURNING id INTO v_we;
    INSERT INTO units_immo (building_id, unit_no, name, unit_type_code, valid_from) VALUES (v_bld, 'WE2', 'Wohnung 2', 'apartment', DATE '2015-01-01') RETURNING id INTO v_we2;
    INSERT INTO units_immo (building_id, unit_no, name, unit_type_code, valid_from) VALUES (v_bld, 'GE1', 'Gewerbe', 'restaurant', DATE '2015-01-01') RETURNING id INTO v_wg;

    -- Gewerbe, Mieter ist eine natürliche Person (Einzelunternehmer): kein Verbraucher, also 9 Punkte, und die Verzugspauschale steht zu
    INSERT INTO contracts_immo (contract_type_code, title, owner_id, valid_from, due_rule_code, due_day) VALUES ('lease_commercial', 'G', v_owner, DATE '2026-01-01', 'in_advance_first', 1) RETURNING id INTO v_g;
    INSERT INTO contract_parties_immo (contract_id, party_id, role_type_code, is_primary, valid_from) VALUES (v_g, v_t, 'tenant', true, DATE '2026-01-01');
    INSERT INTO contract_objects_immo (contract_id, unit_id, object_role_code, valid_from) VALUES (v_g, v_wg, 'main', DATE '2026-01-01');
    INSERT INTO contract_items_immo (contract_id, item_type_code, amount, valid_from) VALUES (v_g, 'net_cold_rent', 1000, DATE '2026-01-01');
    PERFORM immo_charges_generate(DATE '2026-01-01', DATE '2026-03-31', NULL, NULL, v_g, false, NULL, false, true);
    PERFORM pg_temp.assert_eq('G_kein_verbraucher', immo_p3_debtor_consumer(v_g), false);
    PERFORM pg_temp.assert_eq('G_kein_wohnraum', immo_p3_is_residential(v_g), false);
    r := immo_dunning_candidates(NULL, v_g, DATE '2026-03-20');
    PERFORM pg_temp.assert_eq('G_regel', r -> 'items' -> 0 ->> 'interest_rule_code', 'commercial_288_2');
    -- Verzug ab dem Tag nach der Fälligkeit (1.1., 1.2., 1.3.): Tage 78, 47, 19 zu 10,27 %:
    -- 1000*0,1027*78/365 = 21,946 -> 21,95; 47 Tage = 13,224 -> 13,22; 19 Tage = 5,346 -> 5,35; Summe der gerundeten Posten 40,52
    PERFORM pg_temp.assert_eq('G_zins_jan', (SELECT (c ->> 'interest')::numeric FROM jsonb_array_elements(r -> 'items' -> 0 -> 'charges') c WHERE c ->> 'default_since' = '2026-01-02'), 21.95);
    PERFORM pg_temp.assert_eq('G_zins_feb', (SELECT (c ->> 'interest')::numeric FROM jsonb_array_elements(r -> 'items' -> 0 -> 'charges') c WHERE c ->> 'default_since' = '2026-02-02'), 13.22);
    PERFORM pg_temp.assert_eq('G_zins_mar', (SELECT (c ->> 'interest')::numeric FROM jsonb_array_elements(r -> 'items' -> 0 -> 'charges') c WHERE c ->> 'default_since' = '2026-03-02'), 5.35);
    PERFORM pg_temp.assert_eq('G_zins_summe', (r -> 'items' -> 0 ->> 'interest')::numeric, 40.52);
    r := immo_dunning_create(v_g, 'dunning_1', DATE '2026-03-20');
    PERFORM pg_temp.assert_eq('G_mahnung_zins', (r ->> 'interest')::numeric, 40.52);
    PERFORM pg_temp.assert_eq('G_mahnung_pauschale', (r ->> 'fee')::numeric, 40.00);
    PERFORM pg_temp.assert_eq('G_mahnung_summe', (r ->> 'total')::numeric, 3080.52);
    PERFORM pg_temp.assert_eq('G_wiederholung', (immo_dunning_create(v_g, 'dunning_1', DATE '2026-03-20') ->> 'already_exists')::boolean, true);
    PERFORM pg_temp.assert_eq('G_eine_mahnung', (SELECT count(*)::int FROM dunnings_immo WHERE contract_id = v_g), 1);
    -- zweite Mahnung 21 Tage später: Zinsen nur noch der Zuwachs, Pauschale nicht noch einmal. Jan 99 Tage = 27,856 -> 27,86 - 21,95 = 5,91;
    -- Feb 68 Tage = 19,133 -> 19,13 - 13,22 = 5,91; Mar 40 Tage = 11,255 -> 11,25 - 5,35 = 5,90; Summe 17,72
    r := immo_dunning_create(v_g, 'dunning_2', DATE '2026-04-10');
    PERFORM pg_temp.assert_eq('G_zweite_zins', (r ->> 'interest')::numeric, 17.72);
    PERFORM pg_temp.assert_eq('G_zweite_keine_zweite_pauschale', (SELECT count(*)::int FROM dunning_items_immo i JOIN dunnings_immo d ON d.id = i.dunning_id WHERE d.contract_id = v_g AND i.description LIKE 'Verzugspauschale%'), 1);

    -- Wohnraum: 5 Punkte, keine Pauschale. 500 je Monat; 1.1. -> 78 Tage zu 6,27 %: 500*0,0627*78/365 = 6,699 -> 6,70
    INSERT INTO contracts_immo (contract_type_code, title, owner_id, valid_from, due_rule_code, due_day) VALUES ('lease_residential', 'W', v_owner, DATE '2026-01-01', 'in_advance_first', 1) RETURNING id INTO v_c;
    INSERT INTO contract_parties_immo (contract_id, party_id, role_type_code, is_primary, valid_from) VALUES (v_c, v_t, 'tenant', true, DATE '2026-01-01');
    INSERT INTO contract_objects_immo (contract_id, unit_id, object_role_code, valid_from) VALUES (v_c, v_we, 'main', DATE '2026-01-01');
    INSERT INTO contract_items_immo (contract_id, item_type_code, amount, valid_from) VALUES (v_c, 'net_cold_rent', 500, DATE '2026-01-01');
    PERFORM immo_charges_generate(DATE '2026-01-01', DATE '2026-03-31', NULL, NULL, v_c, false, NULL, false, true);
    r := immo_dunning_create(v_c, 'dunning_1', DATE '2026-03-20');
    PERFORM pg_temp.assert_eq('W_verbraucher', (SELECT debtor_is_consumer FROM dunnings_immo WHERE id = (r ->> 'dunning_id')::int), true);
    PERFORM pg_temp.assert_eq('W_keine_pauschale', (r ->> 'fee')::numeric, 0.00);
    PERFORM pg_temp.assert_eq('W_zins_jan', (SELECT amount FROM dunning_items_immo WHERE dunning_id = (r ->> 'dunning_id')::int AND item_kind_code = 'interest' AND interest_from = DATE '2026-01-02'), 6.70);
    -- Rückstand drei aufeinanderfolgende Monate: Schwelle erreicht
    PERFORM pg_temp.assert_eq('W_schwelle', (immo_p3_arrears(v_c, DATE '2026-03-20') ->> 'threshold_reached')::boolean, true);

    -- Nicht aufeinanderfolgend: Januar 500 offen, Februar bezahlt, März 300 offen = 1,6 Monatsmieten (unter 2): keine Schwelle, weil nicht zwei AUFEINANDERFOLGENDE Termine
    INSERT INTO contracts_immo (contract_type_code, title, owner_id, valid_from, due_rule_code, due_day) VALUES ('lease_residential', 'W2', v_owner, DATE '2026-01-01', 'in_advance_first', 1) RETURNING id INTO v_d;
    INSERT INTO contract_parties_immo (contract_id, party_id, role_type_code, is_primary, valid_from) VALUES (v_d, v_t, 'tenant', true, DATE '2026-01-01');
    INSERT INTO contract_objects_immo (contract_id, unit_id, object_role_code, valid_from) VALUES (v_d, v_we2, 'main', DATE '2026-01-01');
    INSERT INTO contract_items_immo (contract_id, item_type_code, amount, valid_from) VALUES (v_d, 'net_cold_rent', 500, DATE '2026-01-01');
    PERFORM immo_charges_generate(DATE '2026-01-01', DATE '2026-03-31', NULL, NULL, v_d, false, NULL, false, true);
    UPDATE charges_immo SET allocated_amount = 500, settled_on = DATE '2026-02-03' WHERE contract_id = v_d AND period_from = DATE '2026-02-01';
    UPDATE charges_immo SET allocated_amount = 200 WHERE contract_id = v_d AND period_from = DATE '2026-03-01';
    r := immo_p3_arrears(v_d, DATE '2026-03-20');
    PERFORM pg_temp.assert_eq('W2_monate', (r ->> 'arrears_months')::numeric, 1.60);
    PERFORM pg_temp.assert_eq('W2_nicht_aufeinanderfolgend', (r ->> 'threshold_reached')::boolean, false);
    -- aufeinanderfolgend (Februar und März je 300 offen = 1,2 Monatsmieten, mehr als eine): Schwelle erreicht
    UPDATE charges_immo SET allocated_amount = 500 WHERE contract_id = v_d AND period_from = DATE '2026-01-01';
    UPDATE charges_immo SET allocated_amount = 200 WHERE contract_id = v_d AND period_from = DATE '2026-02-01';
    r := immo_p3_arrears(v_d, DATE '2026-03-20');
    PERFORM pg_temp.assert_eq('W2_monate_b', (r ->> 'arrears_months')::numeric, 1.20);
    PERFORM pg_temp.assert_eq('W2_aufeinanderfolgend', (r ->> 'threshold_reached')::boolean, true);
    RAISE NOTICE 'OK 483-vp3-mahnwesen-nachgerechnet';
END $$;
ROLLBACK;
