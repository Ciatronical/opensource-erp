-- 913-s4-empfehlungen-regeln.sql: Stufe 2 Lose Enden (d): die zehn fehlenden Empfehlungsregeln sind vorhanden, liefern Arrays, benennen Quelle und Rechnung;
-- Einzelfälle: Rücklage unter Zielbetrag, schlechte Effizienzklasse; Regeln laufen über immo_recommendations_refresh. Frei erfundene Daten.
\set VERBOSITY terse
BEGIN;
CREATE FUNCTION pg_temp.assert_eq(p_name text, p_actual anyelement, p_expected anyelement) RETURNS void LANGUAGE plpgsql AS $f$
BEGIN
    IF p_actual IS DISTINCT FROM p_expected THEN RAISE EXCEPTION 'FAIL %: erwartet %, erhalten %', p_name, p_expected, p_actual; END IF;
END $f$;
DO $$
DECLARE
    v_o integer; v_b integer; s text; r jsonb; v_acc integer; v_ref jsonb; v_n integer; v_fn text;
BEGIN
    INSERT INTO parties_immo (id, party_type_code) VALUES (98301, 'natural_person');
    INSERT INTO owners_immo (id, party_id, short_name, valid_from) VALUES (98301, 98301, 'Beispiel S4 Regeln', '2000-01-01');
    v_o := 98301;
    INSERT INTO buildings_immo (code, name, building_type_code, street, city, valid_from, year_built) VALUES ('S4-R', 'Haus Regeln', 'mixed_use', 'Teststr. 2', 'Testort', DATE '2015-01-01', 1975) RETURNING id INTO v_b;
    INSERT INTO ownerships_immo (holder_owner_id, building_id, valid_from) VALUES (v_o, v_b, DATE '2015-01-01');

    -- 1  jede der zehn Regeln ist angelegt, aktiv, hat eine vorhandene Funktion und liefert ein Array
    FOREACH s IN ARRAY ARRAY['loan_variable_review', 'own_use_low_rent', 'reserve_low', 'hydraulic_balance', 'heater_age', 'roof_inspection_storm', 'use_change_checklist', 'vacancy_no_listing', 'insurance_sum_vs_area', 'epc_class_poor'] LOOP
        SELECT trigger_function INTO v_fn FROM recommendation_rules_immo WHERE code = s AND active ORDER BY valid_from DESC LIMIT 1;
        IF v_fn IS NULL THEN RAISE EXCEPTION 'Regel % fehlt oder ist inaktiv', s; END IF;
        IF to_regprocedure(v_fn || '(integer,jsonb)') IS NULL THEN RAISE EXCEPTION 'Regelfunktion % fehlt', v_fn; END IF;
        EXECUTE format('SELECT %I($1, $2)', v_fn) INTO r USING v_o, '{}'::jsonb;
        PERFORM pg_temp.assert_eq('array_' || s, jsonb_typeof(r), 'array');
    END LOOP;

    -- 2  Rücklage unter Zielbetrag: Lücke = Zielbetrag - Bestand, mit Quelle und Rechnung
    INSERT INTO reserve_accounts_immo (owner_id, building_id, name, target_amount, valid_from) VALUES (v_o, v_b, 'Rücklage Haus S4', 5000, DATE '2020-01-01') RETURNING id INTO v_acc;
    r := immo_rule_reserve_low(v_o, '{}'::jsonb);
    PERFORM pg_temp.assert_eq('reserve_n', jsonb_array_length(r), 1);
    PERFORM pg_temp.assert_eq('reserve_luecke', (r -> 0 ->> 'amount')::numeric, 5000.00);
    IF r -> 0 -> 'evidence' ->> 'calculation' IS NULL OR r -> 0 -> 'evidence' ->> 'source' IS NULL THEN RAISE EXCEPTION 'Nachweis fehlt: %', r -> 0; END IF;
    INSERT INTO reserve_movements_immo (reserve_account_id, kind_code, movement_date, amount) VALUES (v_acc, 'transfer_in', DATE '2026-01-02', 6000);
    PERFORM pg_temp.assert_eq('reserve_gedeckt', jsonb_array_length(immo_rule_reserve_low(v_o, '{}'::jsonb)), 0);

    -- 3  schlechte Effizienzklasse laut Ausweis
    INSERT INTO energy_certificates_immo (building_id, efficiency_class_code, valid_from) VALUES (v_b, 'G', DATE '2020-01-01');
    r := immo_rule_epc_class_poor(v_o, '{}'::jsonb);
    PERFORM pg_temp.assert_eq('epc_n', jsonb_array_length(r), 1);
    PERFORM pg_temp.assert_eq('epc_klasse', r -> 0 -> 'text_params' ->> 'class', 'G');
    UPDATE energy_certificates_immo SET efficiency_class_code = 'B' WHERE building_id = v_b;
    PERFORM pg_temp.assert_eq('epc_gut', jsonb_array_length(immo_rule_epc_class_poor(v_o, '{}'::jsonb)), 0);
    UPDATE energy_certificates_immo SET efficiency_class_code = 'H' WHERE building_id = v_b;

    -- 4  Lauf über die Sammelstelle: Empfehlungen entstehen dublettenfrei
    v_ref := immo_recommendations_refresh(v_o, '{}'::jsonb);
    SELECT COUNT(*) INTO v_n FROM recommendations_immo WHERE owner_id = v_o AND rule_id = (SELECT id FROM recommendation_rules_immo WHERE code = 'epc_class_poor' ORDER BY valid_from DESC LIMIT 1);
    PERFORM pg_temp.assert_eq('refresh_epc', v_n, 1);
    PERFORM immo_recommendations_refresh(v_o, '{}'::jsonb);
    PERFORM pg_temp.assert_eq('refresh_dublettenfrei', (SELECT COUNT(*) FROM recommendations_immo WHERE owner_id = v_o AND rule_id = (SELECT id FROM recommendation_rules_immo WHERE code = 'epc_class_poor' ORDER BY valid_from DESC LIMIT 1))::integer, 1);
    RAISE NOTICE 'OK s4-empfehlungen-regeln';
END $$;
ROLLBACK;
