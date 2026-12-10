-- 910-s4-erinnerungsquellen.sql: Stufe 2 Lose Enden (c): fehlende Erinnerungsquellen (Wohnungsgeberbestätigung, Abrechnungsfrist mit Ampel, Ablesung, Plausibilität,
-- Bankumsätze, Sonderkündigung § 489, Spekulationsfrist, Grundsteuer, Gewährleistung, Versicherung) und Sammelstelle mit Wochen- und Monatszähler. Frei erfundene Daten.
\set VERBOSITY terse
BEGIN;
CREATE FUNCTION pg_temp.assert_eq(p_name text, p_actual anyelement, p_expected anyelement) RETURNS void LANGUAGE plpgsql AS $f$
BEGIN
    IF p_actual IS DISTINCT FROM p_expected THEN RAISE EXCEPTION 'FAIL %: erwartet %, erhalten %', p_name, p_expected, p_actual; END IF;
END $f$;
DO $$
DECLARE
    v_o integer; v_b integer; v_u integer; v_c integer; v_loan integer; v_bg integer; v_set integer; v_plot integer; v_as integer; v_mp integer; v_round integer;
    v_asof date := DATE '2027-12-28'; r jsonb; it jsonb; s text; v_n integer; v_all jsonb; v_skipped text;
BEGIN
    INSERT INTO parties_immo (id, party_type_code) VALUES (98201, 'natural_person');
    INSERT INTO owners_immo (id, party_id, short_name, valid_from) VALUES (98201, 98201, 'Beispiel S4 Quellen', '2000-01-01');
    v_o := 98201;
    INSERT INTO buildings_immo (code, name, building_type_code, street, city, valid_from) VALUES ('S4-Q', 'Haus Quellen', 'mixed_use', 'Teststr. 1', 'Testort', DATE '2015-01-01') RETURNING id INTO v_b;
    INSERT INTO ownerships_immo (holder_owner_id, building_id, valid_from) VALUES (v_o, v_b, DATE '2015-01-01');
    INSERT INTO units_immo (building_id, unit_no, name, unit_type_code, valid_from) VALUES (v_b, '1', 'WE 1', 'apartment', DATE '2015-01-01') RETURNING id INTO v_u;
    INSERT INTO contracts_immo (contract_type_code, title, owner_id, valid_from) VALUES ('lease_residential', 'Miete S4', v_o, '2027-12-01') RETURNING id INTO v_c;

    -- leere Quellen: alle liefern ein Array, keine wirft
    FOREACH s IN ARRAY ARRAY['registration_confirmation', 'utility_statement', 'meter_reading', 'plausibility', 'bank_unmatched', 'loan_special_termination', 'speculation_end', 'property_tax', 'warranty', 'insurance_notice'] LOOP
        EXECUTE format('SELECT immo_due_%s($1, $2)', s) INTO r USING v_asof, jsonb_build_object('owner_id', v_o);
        PERFORM pg_temp.assert_eq('leer_' || s, jsonb_typeof(r), 'array');
    END LOOP;

    -- Wohnungsgeberbestätigung: Frist gesetzt, nicht erledigt -> Eintrag am Vertrag; erledigt -> weg
    INSERT INTO handovers_immo (unit_id, contract_id, kind_code, handover_on, registration_due_on) VALUES (v_u, v_c, 'move_in', DATE '2027-12-01', DATE '2027-12-15');
    r := immo_due_registration_confirmation(v_asof, jsonb_build_object('owner_id', v_o));
    PERFORM pg_temp.assert_eq('wgb_n', jsonb_array_length(r), 1);
    PERFORM pg_temp.assert_eq('wgb_vertrag', (r -> 0 ->> 'entity_id')::integer, v_c);
    PERFORM pg_temp.assert_eq('wgb_rot', r -> 0 -> 'params' ->> 'traffic_light', 'red');
    UPDATE handovers_immo SET registration_done_on = DATE '2027-12-20' WHERE contract_id = v_c;
    PERFORM pg_temp.assert_eq('wgb_erledigt', jsonb_array_length(immo_due_registration_confirmation(v_asof, jsonb_build_object('owner_id', v_o))), 0);

    -- Abrechnungsfrist (§ 556 Abs. 3): Ampel je Gruppe und Jahr; Frist 31.12.2027
    INSERT INTO billing_groups_immo (code, name, billing_group_type_code, owner_id, valid_from) VALUES ('S4-BG', 'Abrechnungskreis S4', 'building', v_o, DATE '2015-01-01') RETURNING id INTO v_bg;
    INSERT INTO settlements_immo (billing_group_id, settlement_kind_code, owner_id, period_from, period_to, deadline_on) VALUES (v_bg, 'operating_costs', v_o, DATE '2026-01-01', DATE '2026-12-31', DATE '2027-12-31') RETURNING id INTO v_set;
    r := immo_due_utility_statement(v_asof, jsonb_build_object('owner_id', v_o));
    SELECT x INTO it FROM jsonb_array_elements(r) x WHERE (x -> 'params' ->> 'year')::integer = 2026 AND (x -> 'params' ->> 'billing_group_id')::integer = v_bg;
    IF it IS NULL THEN RAISE EXCEPTION 'Abrechnungsfrist 2026 fehlt: %', r; END IF;
    PERFORM pg_temp.assert_eq('bk_orange', it -> 'params' ->> 'traffic_light', 'orange');
    PERFORM pg_temp.assert_eq('bk_faellig', (it ->> 'due_on')::date, DATE '2027-12-31');
    r := immo_due_utility_statement(DATE '2028-01-10', jsonb_build_object('owner_id', v_o));
    PERFORM pg_temp.assert_eq('bk_rot', (SELECT x -> 'params' ->> 'traffic_light' FROM jsonb_array_elements(r) x WHERE (x -> 'params' ->> 'year')::integer = 2026 AND (x -> 'params' ->> 'billing_group_id')::integer = v_bg), 'red');
    r := immo_due_utility_statement(DATE '2027-06-01', jsonb_build_object('owner_id', v_o));
    PERFORM pg_temp.assert_eq('bk_noch_nicht', (SELECT COUNT(*) FROM jsonb_array_elements(r) x WHERE (x -> 'params' ->> 'year')::integer = 2026 AND (x -> 'params' ->> 'billing_group_id')::integer = v_bg)::integer, 0);
    -- endgültig abgeschlossen: kein Eintrag mehr
    UPDATE settlements_immo SET status_code = 'final' WHERE id = v_set;
    r := immo_due_utility_statement(v_asof, jsonb_build_object('owner_id', v_o));
    PERFORM pg_temp.assert_eq('bk_final', (SELECT COUNT(*) FROM jsonb_array_elements(r) x WHERE (x -> 'params' ->> 'year')::integer = 2026 AND (x -> 'params' ->> 'billing_group_id')::integer = v_bg)::integer, 0);

    -- Bankumsätze ohne Zuordnung
    INSERT INTO payments_immo (owner_id, direction_code, transdate, amount, unallocated_amount, status_code) VALUES (v_o, 'income', DATE '2027-12-01', 800, 800, 'recorded'), (v_o, 'income', DATE '2027-12-10', 100, 100, 'recorded'), (v_o, 'income', DATE '2027-12-11', 50, 0, 'recorded');
    r := immo_due_bank_unmatched(v_asof, jsonb_build_object('owner_id', v_o));
    PERFORM pg_temp.assert_eq('bank_ein_eintrag', jsonb_array_length(r), 1);
    PERFORM pg_temp.assert_eq('bank_summe', (r -> 0 ->> 'amount')::numeric, 900.00);
    PERFORM pg_temp.assert_eq('bank_anzahl', (r -> 0 -> 'params' ->> 'payments')::integer, 2);

    -- Grundsteuer
    INSERT INTO plots_immo (name, valid_from) VALUES ('Flurstück S4', DATE '2015-01-01') RETURNING id INTO v_plot;
    INSERT INTO property_tax_assessments_immo (plot_id, owner_id, valid_from) VALUES (v_plot, v_o, DATE '2025-01-01') RETURNING id INTO v_as;
    INSERT INTO property_tax_installments_immo (assessment_id, due_on, amount) VALUES (v_as, DATE '2027-12-30', 120), (v_as, DATE '2027-12-01', 120), (v_as, DATE '2028-06-30', 120);
    UPDATE property_tax_installments_immo SET paid_on = DATE '2027-12-02', paid_amount = 120 WHERE assessment_id = v_as AND due_on = DATE '2027-12-01';
    r := immo_due_property_tax(v_asof, jsonb_build_object('owner_id', v_o));
    PERFORM pg_temp.assert_eq('grundsteuer_offen', jsonb_array_length(r), 1);
    PERFORM pg_temp.assert_eq('grundsteuer_datum', (r -> 0 ->> 'due_on')::date, DATE '2027-12-30');

    -- Gewährleistung
    INSERT INTO warranties_immo (building_id, description, status_code, valid_from, valid_to) VALUES (v_b, 'Dach S4', 'running', DATE '2022-01-01', DATE '2028-01-20');
    r := immo_due_warranty(v_asof, jsonb_build_object('owner_id', v_o));
    PERFORM pg_temp.assert_eq('gewaehrleistung', jsonb_array_length(r), 1);
    PERFORM pg_temp.assert_eq('gewaehrleistung_datum', (r -> 0 ->> 'due_on')::date, DATE '2028-01-20');

    -- Ablesung: offene Ablesebitte mit Erwartungsdatum
    INSERT INTO meter_points_immo (name, medium_code, unit_code, valid_from, building_id, unit_id, billing_group_id) VALUES ('Kaltwasser S4', 'water_cold', 'm3', DATE '2015-01-01', NULL, v_u, NULL) RETURNING id INTO v_mp;
    INSERT INTO reading_rounds_immo (name, building_id, billing_group_id, key_date, planned_for) VALUES ('Jahresablesung S4', v_b, v_bg, DATE '2027-12-31', DATE '2028-01-05') RETURNING id INTO v_round;
    INSERT INTO reading_requests_immo (round_id, meter_point_id, token_hash, token_valid_until, status_code, expected_by) VALUES (v_round, v_mp, repeat('a', 64), now() + interval '30 days', 'open', DATE '2027-12-27');
    r := immo_due_meter_reading(v_asof, jsonb_build_object('owner_id', v_o));
    PERFORM pg_temp.assert_eq('ablesung', jsonb_array_length(r), 1);
    PERFORM pg_temp.assert_eq('ablesung_messstelle', (r -> 0 ->> 'entity_id')::integer, v_mp);
    PERFORM pg_temp.assert_eq('ablesung_rot', r -> 0 -> 'params' ->> 'traffic_light', 'red');

    -- Sonderkündigung § 489: Auszahlung 15.03.2017, zehn Jahre = 15.03.2027 ... spätester Kündigungstermin liegt davor
    INSERT INTO contracts_immo (contract_type_code, title, owner_id, valid_from) VALUES ('loan_in', 'Darlehen S4', v_o, '2017-03-15') RETURNING id INTO v_loan;
    INSERT INTO loans_immo (contract_id, loan_type_code, nominal_amount, first_instalment_on) VALUES (v_loan, 'annuity_loan', 200000, '2017-04-15');
    INSERT INTO loan_terms_immo (loan_id, rate_nominal, interest_method_code, repayment_type_code, initial_repayment_pct, instalment_interval_code, valid_from)
    VALUES (v_loan, 3.0, 'thirty_360', 'annuity', 2.0, 'monthly', '2017-03-15');
    INSERT INTO loan_disbursements_immo (loan_id, disbursed_on, amount) VALUES (v_loan, '2017-03-15', 200000);
    r := immo_due_loan_special_termination(DATE '2026-09-01', jsonb_build_object('owner_id', v_o));
    PERFORM pg_temp.assert_eq('sonderkuendigung', jsonb_array_length(r), 1);
    PERFORM pg_temp.assert_eq('sonderkuendigung_loan', (r -> 0 ->> 'entity_id')::integer, v_loan);
    IF (r -> 0 ->> 'due_on')::date > DATE '2027-03-15' THEN RAISE EXCEPTION 'Kündigungstermin nach Ablauf: %', r -> 0; END IF;

    -- Sammelstelle: neue Quellen laufen mit, nichts wird übersprungen, Wochen- und Monatszähler
    v_all := immo_reminders_all(v_asof, jsonb_build_object('owner_id', v_o));
    v_skipped := (SELECT string_agg(x ->> 'source', ',') FROM jsonb_array_elements(COALESCE(v_all -> 'skipped', '[]'::jsonb)) x
                   WHERE x ->> 'source' IN ('registration_confirmation', 'utility_statement', 'meter_reading_due', 'plausibility_open', 'bank_unmatched', 'loan_special_termination', 'speculation_end', 'property_tax_due', 'warranty_end', 'insurance_notice'));
    IF v_skipped IS NOT NULL THEN RAISE EXCEPTION 'Quellen übersprungen: % (%)', v_skipped, v_all -> 'skipped'; END IF;
    IF v_all -> 'counts' -> 'this_week' IS NULL OR v_all -> 'counts' -> 'this_month' IS NULL THEN RAISE EXCEPTION 'Zähler fehlen: %', v_all -> 'counts'; END IF;
    IF (v_all -> 'counts' ->> 'this_month')::integer < (v_all -> 'counts' ->> 'this_week')::integer THEN RAISE EXCEPTION 'Monat kleiner als Woche: %', v_all -> 'counts'; END IF;
    IF (v_all -> 'counts' ->> 'overdue')::integer < 1 THEN RAISE EXCEPTION 'überfällige fehlen: %', v_all -> 'counts'; END IF;
    RAISE NOTICE 'OK s4-erinnerungsquellen';
END $$;
ROLLBACK;
