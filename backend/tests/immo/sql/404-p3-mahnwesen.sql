-- 404-p3-mahnwesen.sql: Verzugszinsen act/365 mit Basiszins-Zeitreihe, Mahnvorschläge, Mahnstufen, Pauschale nur Nichtverbraucher, Zahlungsplan, Zurückziehen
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
    v_p integer; v_owner integer; v_t integer; v_t2 integer; v_plot integer; v_bld integer; v_we integer; v_ge integer; v_c integer; v_cg integer; r jsonb; v_d integer;
BEGIN
    -- Zinsen: 1000 Euro vom 02.01. bis 31.03.2026, Basiszins 1,27 plus 5 Punkte, 89 Tage
    r := immo_interest_calc(1000, DATE '2026-01-02', DATE '2026-03-31', 5);
    PERFORM pg_temp.assert_eq('zins_q1', (r ->> 'interest')::numeric, 15.29);
    PERFORM pg_temp.assert_eq('zins_tage', (r ->> 'days')::int, 89);
    -- Zinssatzwechsel zum 01.07.2026 (1,27 auf 1,52): 16 Tage zu 6,27 und 15 Tage zu 6,52 Prozent
    r := immo_interest_calc(1000, DATE '2026-06-15', DATE '2026-07-15', 5);
    PERFORM pg_temp.assert_eq('zins_wechsel', (r ->> 'interest')::numeric, 5.43);
    PERFORM pg_temp.assert_eq('zins_segmente', jsonb_array_length(r -> 'segments'), 2);
    PERFORM pg_temp.assert_eq('zins_gewerbe', (immo_interest_calc(1000, DATE '2026-01-02', DATE '2026-03-31', 9) ->> 'interest')::numeric, round(1000 * 10.27 / 100 * 89 / 365.0, 2));
    PERFORM pg_temp.assert_eq('zins_null', (immo_interest_calc(1000, DATE '2026-02-01', DATE '2026-01-01', 5) ->> 'interest')::numeric, 0.00);
    PERFORM pg_temp.expect_fail('SELECT immo_interest_calc(1000, DATE ''1990-01-02'', DATE ''1990-01-31'', 5)', 'IMMO_NO_BASE_RATE');

    INSERT INTO parties_immo (party_type_code) VALUES ('natural_person') RETURNING id INTO v_p;
    INSERT INTO party_names_immo (party_id, name, valid_from) VALUES (v_p, 'Vermieter Mahn', DATE '2015-01-01');
    INSERT INTO owners_immo (party_id, code, short_name, management_type_code, valid_from) VALUES (v_p, 'P3D', 'P3D Test', 'own', DATE '2015-01-01') RETURNING id INTO v_owner;
    INSERT INTO parties_immo (party_type_code) VALUES ('natural_person') RETURNING id INTO v_t;
    INSERT INTO party_names_immo (party_id, name, valid_from) VALUES (v_t, 'Schuldner Wohnung', DATE '2020-01-01');
    INSERT INTO parties_immo (party_type_code) VALUES ('company') RETURNING id INTO v_t2;
    INSERT INTO party_names_immo (party_id, name, valid_from) VALUES (v_t2, 'Schuldner GmbH', DATE '2020-01-01');
    INSERT INTO plots_immo (code, name, street, city, valid_from) VALUES ('P3D-1', 'P3D', 'Teststr. 4', 'Testort', DATE '2015-01-01') RETURNING id INTO v_plot;
    INSERT INTO buildings_immo (code, name, building_type_code, street, city, valid_from) VALUES ('P3D-H', 'Haus', 'mixed_use', 'Teststr. 4', 'Testort', DATE '2015-01-01') RETURNING id INTO v_bld;
    INSERT INTO plot_buildings_immo (plot_id, building_id, valid_from) VALUES (v_plot, v_bld, DATE '2015-01-01');
    INSERT INTO units_immo (building_id, unit_no, name, unit_type_code, valid_from) VALUES (v_bld, 'WE1', 'W1', 'apartment', DATE '2015-01-01') RETURNING id INTO v_we;
    INSERT INTO units_immo (building_id, unit_no, name, unit_type_code, valid_from) VALUES (v_bld, 'GE1', 'G1', 'restaurant', DATE '2015-01-01') RETURNING id INTO v_ge;
    INSERT INTO contracts_immo (contract_type_code, title, owner_id, valid_from, due_rule_code, due_day) VALUES ('lease_residential', 'WV Mahn', v_owner, DATE '2026-01-01', 'in_advance_first', 1) RETURNING id INTO v_c;
    INSERT INTO contract_parties_immo (contract_id, party_id, role_type_code, is_primary, valid_from) VALUES (v_c, v_p, 'landlord', false, DATE '2026-01-01'), (v_c, v_t, 'tenant', true, DATE '2026-01-01');
    INSERT INTO contract_objects_immo (contract_id, unit_id, object_role_code, valid_from) VALUES (v_c, v_we, 'main', DATE '2026-01-01');
    INSERT INTO leases_immo (contract_id, usage_class_code) VALUES (v_c, 'residential');
    INSERT INTO contract_items_immo (contract_id, item_type_code, amount, valid_from) VALUES (v_c, 'net_cold_rent', 500, DATE '2026-01-01');
    INSERT INTO contracts_immo (contract_type_code, title, owner_id, valid_from, due_rule_code, due_day) VALUES ('lease_commercial', 'GV Mahn', v_owner, DATE '2026-01-01', 'in_advance_first', 1) RETURNING id INTO v_cg;
    INSERT INTO contract_parties_immo (contract_id, party_id, role_type_code, is_primary, valid_from) VALUES (v_cg, v_p, 'landlord', false, DATE '2026-01-01'), (v_cg, v_t2, 'tenant', true, DATE '2026-01-01');
    INSERT INTO contract_objects_immo (contract_id, unit_id, object_role_code, valid_from) VALUES (v_cg, v_ge, 'main', DATE '2026-01-01');
    INSERT INTO leases_immo (contract_id, usage_class_code) VALUES (v_cg, 'commercial');
    INSERT INTO contract_items_immo (contract_id, item_type_code, amount, valid_from) VALUES (v_cg, 'net_cold_rent', 1000, DATE '2026-01-01');
    PERFORM immo_charges_generate(DATE '2026-01-01', DATE '2026-03-31', v_owner, NULL, NULL, false, NULL, false, true);

    -- 20.02.2026: Januar und Februar offen: Erinnerung für beide Verträge
    r := immo_dunning_candidates(v_owner, NULL, DATE '2026-02-20');
    PERFORM pg_temp.assert_eq('cand_anzahl', (r ->> 'count')::int, 2);
    SELECT e INTO r FROM jsonb_array_elements(r -> 'items') e WHERE (e ->> 'contract_id')::int = v_c;
    PERFORM pg_temp.assert_eq('cand_stufe', r ->> 'level_code', 'reminder');
    PERFORM pg_temp.assert_eq('cand_offen', (r ->> 'open')::numeric, 1000.00);
    PERFORM pg_temp.assert_eq('cand_regel', r ->> 'interest_rule_code', 'consumer_288_1');
    PERFORM pg_temp.assert_eq('cand_basis', (r ->> 'base_rate_pct')::numeric, 1.27);
    -- Mahnung anlegen: Zinsen Januar 02.01. bis 20.02. (50 Tage) und Februar 02.02. bis 20.02. (19 Tage), je 500
    r := immo_dunning_create(v_c, 'reminder', DATE '2026-02-20');
    PERFORM pg_temp.assert_eq('mahn_zins', (r ->> 'interest')::numeric, round(500 * 6.27 / 100 * 50 / 365.0, 2) + round(500 * 6.27 / 100 * 19 / 365.0, 2));
    PERFORM pg_temp.assert_eq('mahn_haupt', (r ->> 'principal')::numeric, 1000.00);
    v_d := (r ->> 'dunning_id')::int;
    PERFORM pg_temp.assert_eq('mahn_wdh', immo_dunning_create(v_c, 'reminder', DATE '2026-02-20') ->> 'already_exists', 'true');
    PERFORM pg_temp.assert_eq('mahn_zinscharge', (SELECT count(*)::int FROM charges_immo WHERE dunning_id = v_d AND charge_kind_code = 'late_interest'), 1);
    -- zu früh für die nächste Stufe; danach nur der neue Zinsanteil (keine Doppelzählung)
    r := immo_dunning_candidates(v_owner, v_c, DATE '2026-02-25');
    PERFORM pg_temp.assert_eq('cand_zu_frueh', (r ->> 'count')::int, 0);
    r := immo_dunning_create(v_c, 'dunning_1', DATE '2026-03-10');
    PERFORM pg_temp.assert_eq('mahn2_zins_nur_neu', (r ->> 'interest')::numeric,
        round(500 * 6.27 / 100 * 68 / 365.0, 2) + round(500 * 6.27 / 100 * 37 / 365.0, 2) + round(500 * 6.27 / 100 * 9 / 365.0, 2) - (SELECT sum(amount) FROM dunning_items_immo WHERE dunning_id = v_d AND item_kind_code = 'interest'));
    PERFORM pg_temp.assert_eq('verzug_gesetzt', (SELECT count(*)::int FROM charges_immo WHERE contract_id = v_c AND in_default_since IS NOT NULL) >= 1, true);
    -- Wohnraum bekommt keine Verzugspauschale, Gewerbe schon
    PERFORM pg_temp.assert_eq('keine_pauschale_wohnraum', (SELECT count(*)::int FROM dunning_items_immo i JOIN dunnings_immo d ON d.id = i.dunning_id WHERE d.contract_id = v_c AND i.description LIKE 'Verzugspauschale%'), 0);
    r := immo_dunning_create(v_cg, 'dunning_1', DATE '2026-03-10');
    PERFORM pg_temp.assert_eq('pauschale_gewerbe', (SELECT count(*)::int FROM dunning_items_immo i WHERE i.dunning_id = (r ->> 'dunning_id')::int AND i.description LIKE 'Verzugspauschale%'), 1);
    PERFORM pg_temp.assert_eq('regel_gewerbe', (SELECT interest_rule_code FROM dunnings_immo WHERE id = (r ->> 'dunning_id')::int), 'commercial_288_2');
    -- Kündigungsschwelle Wohnraum: drei Monatsmieten an drei Terminen rückständig
    r := immo_p3_arrears(v_c, DATE '2026-03-10');
    PERFORM pg_temp.assert_eq('schwelle_monate', (r ->> 'arrears_months')::numeric, 3.00);
    PERFORM pg_temp.assert_eq('schwelle_erreicht', (r ->> 'threshold_reached')::boolean, true);
    -- strittiger Posten wird nicht gemahnt
    UPDATE charges_immo SET status_code = 'disputed' WHERE contract_id = v_cg AND period_from = DATE '2026-03-01';
    r := immo_dunning_candidates(v_owner, v_cg, DATE '2026-03-31');
    PERFORM pg_temp.assert_eq('strittig_gesperrt', jsonb_path_exists(r, '$.items[*].blocked[*] ? (@.blocked_by == "disputed")'), true);
    -- Zurückziehen: Zinssollstellung storniert
    r := immo_dunning_withdraw(v_d, 'Irrtum');
    PERFORM pg_temp.assert_eq('zurueck_status', (SELECT status_code FROM dunnings_immo WHERE id = v_d), 'cancelled');
    PERFORM pg_temp.assert_eq('zurueck_storno', (r ->> 'cancelled_charges')::int, 1);
    PERFORM pg_temp.expect_fail(format('SELECT immo_dunning_withdraw(%s, %L)', v_d, ''), 'IMMO_REASON_REQUIRED');

    -- Ratenplan über zwei Monate in zwei Raten; Posten gelten als gestundet und werden nicht gemahnt
    UPDATE charges_immo SET status_code = 'open' WHERE contract_id = v_cg AND status_code = 'disputed';
    r := immo_payment_plan_create(v_cg, 'installments', ARRAY(SELECT id FROM charges_immo WHERE contract_id = v_cg AND charge_kind_code = 'rent' AND period_from <= DATE '2026-02-01' ORDER BY id), 2, DATE '2026-04-01');
    PERFORM pg_temp.assert_eq('plan_summe', (r ->> 'principal')::numeric, 2000.00);
    PERFORM pg_temp.assert_eq('plan_rate', (r ->> 'installment_amount')::numeric, 1000.00);
    PERFORM pg_temp.assert_eq('plan_gestundet', (SELECT count(*)::int FROM charges_immo WHERE contract_id = v_cg AND status_code = 'deferred'), 2);
    PERFORM pg_temp.expect_fail(format('SELECT immo_dunning_create(%s, ''dunning_2'', DATE ''2026-04-20'')', v_cg), 'IMMO_PAYMENT_PLAN_ACTIVE');
    r := immo_payment_plan_check(NULL, DATE '2026-06-30');
    PERFORM pg_temp.assert_eq('plan_verfallen', r -> 'plans' -> 0 ->> 'status', 'defaulted');
    PERFORM pg_temp.assert_eq('plan_frei', (SELECT count(*)::int FROM charges_immo WHERE contract_id = v_cg AND status_code = 'deferred'), 0);
    RAISE NOTICE 'OK 404-p3-mahnwesen';
END $$;
ROLLBACK;
