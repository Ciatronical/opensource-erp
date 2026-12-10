-- 275-s2-angebot-und-wechsel.sql: Angebotsvergleich und Wechsel-Ablauf (Zielfunktion der Vorlage Anbieterwechsel): Ersparnis mit und ohne Bonus,
-- Empfehlung, frühester Wechseltermin, Sonderkündigung, Protokoll, neuer Vertrag, Zählerstand anfordern, Wiederholung, Eingabefehler.
-- Daten relativ zu CURRENT_DATE (der Wechsel prüft gegen den heutigen Tag). Frei erfundene Daten.
\set VERBOSITY terse
BEGIN;
CREATE FUNCTION pg_temp.s2_mk(p_tag text, p_medium text, p_zip text, p_r1 numeric, p_r2 numeric, p_ctype text, p_prices jsonb, p_extra jsonb DEFAULT '{}'::jsonb, p_owner integer DEFAULT NULL) RETURNS jsonb LANGUAGE plpgsql AS $f$
DECLARE v_p integer; v_o integer := p_owner; v_b integer; v_mp integer; v_dev integer; v_reg integer; v jsonb;
BEGIN
    IF v_o IS NULL THEN
        INSERT INTO parties_immo (party_type_code) VALUES ('natural_person') RETURNING id INTO v_p;
        INSERT INTO party_names_immo (party_id, name, valid_from) VALUES (v_p, 'Eigentümer ' || p_tag, DATE '2020-01-01');
        INSERT INTO owners_immo (party_id, code, short_name, management_type_code, valid_from) VALUES (v_p, p_tag, 'Eigentümer ' || p_tag, 'own', DATE '2020-01-01') RETURNING id INTO v_o;
    END IF;
    INSERT INTO buildings_immo (name, building_type_code, street, zipcode, city, valid_from) VALUES ('Haus ' || p_tag, 'apartment_building', 'Musterstrasse 1', p_zip, 'Beispielstadt', DATE '2000-01-01') RETURNING id INTO v_b;
    INSERT INTO meter_points_immo (name, medium_code, meter_class_code, point_kind_code, measure_mode_code, unit_code, building_id, valid_from)
        VALUES ('Zähler ' || p_tag, p_medium, CASE p_medium WHEN 'gas' THEN 'gas_main' ELSE 'electricity_unit' END, 'physical', 'cumulative', 'kwh', v_b, DATE '2000-01-01') RETURNING id INTO v_mp;
    INSERT INTO meter_devices_immo (meter_point_id, serial_no, valid_from) VALUES (v_mp, 'SN-' || p_tag, DATE '2020-01-01') RETURNING id INTO v_dev;
    INSERT INTO meter_registers_immo (device_id, register_type_code, unit_code, valid_from) VALUES (v_dev, 'total', 'kwh', DATE '2020-01-01') RETURNING id INTO v_reg;
    IF p_r1 IS NOT NULL THEN PERFORM immo_save_reading(jsonb_build_object('register_id', v_reg, 'reading_date', '2025-12-09', 'value', p_r1)); END IF;
    IF p_r2 IS NOT NULL THEN PERFORM immo_save_reading(jsonb_build_object('register_id', v_reg, 'reading_date', '2026-12-09', 'value', p_r2)); END IF;
    v := immo_supply_contract_save(jsonb_build_object('owner_id', v_o, 'medium_code', p_medium, 'valid_from', '2024-01-01', 'tariff_type_code', p_ctype, 'tariff_name', 'Tarif ' || p_tag,
        'points', jsonb_build_array(jsonb_build_object('meter_point_id', v_mp, 'valid_from', '2024-01-01')), 'prices', p_prices) || '{}'::jsonb);
    IF p_extra <> '{}'::jsonb THEN PERFORM immo_supply_contract_save(p_extra || jsonb_build_object('contract_id', (v ->> 'contract_id')::integer)); END IF;
    RETURN jsonb_build_object('owner_id', v_o, 'building_id', v_b, 'point_id', v_mp, 'register_id', v_reg, 'contract_id', (v ->> 'contract_id')::integer);
END $f$;
DO $$
DECLARE
    a jsonb; v jsonb; w jsonb; v_c integer; v_o integer; v_n integer; v_new integer; v_sw date := CURRENT_DATE + 30; r jsonb;
    v_offer jsonb := '{"tariff_name":"Strom Neu","tariff_type_code":"special_contract","bonus_amount":50,"price_guarantee_until":null,"term_type_code":"auto_renew","renewal_months":12,"notice_months":1,
        "prices":[{"price_kind_code":"work_price","amount":0.33,"unit_code":"kwh"},{"price_kind_code":"base_price","amount":10,"per_interval_code":"monthly"}]}';
BEGIN
    a := pg_temp.s2_mk('S275A', 'electricity', '10115', NULL, NULL, 'basic_supply',
        '[{"price_kind_code":"work_price","amount":0.45,"unit_code":"kwh","valid_from":"2024-01-01"},{"price_kind_code":"base_price","amount":12,"per_interval_code":"monthly","valid_from":"2024-01-01"}]'::jsonb);
    v_c := (a ->> 'contract_id')::integer; v_o := (a ->> 'owner_id')::integer;
    PERFORM immo_save_reading(jsonb_build_object('register_id', (a ->> 'register_id')::integer, 'reading_date', CURRENT_DATE - 365, 'value', 10000));
    PERFORM immo_save_reading(jsonb_build_object('register_id', (a ->> 'register_id')::integer, 'reading_date', CURRENT_DATE, 'value', 13000));

    -- 1. Vergleich: alt 1494,00; Angebot 3000*0,33 + 12*10 = 990 + 120 = 1110,00; Ersparnis 384,00; im ersten Jahr mit Bonus 50 = 434,00; Empfehlung Wechsel
    v := immo_tariff_compare(v_c, v_offer::jsonb, jsonb_build_object('on', CURRENT_DATE));
    IF (v #>> '{old,annual_cost}')::numeric <> 1494 OR (v #>> '{offer,annual_cost}')::numeric <> 1110 OR (v ->> 'saving_year')::numeric <> 384 OR (v ->> 'saving_first_year')::numeric <> 434
       OR v ->> 'recommendation' <> 'switch' THEN RAISE EXCEPTION '1 Vergleich: %', v - 'portals'; END IF;
    IF v ->> 'earliest_switch_on' <> (CURRENT_DATE + 15)::text THEN RAISE EXCEPTION '1 frühester Termin: % (erwartet %)', v ->> 'earliest_switch_on', CURRENT_DATE + 15; END IF;
    -- Wrapper mit Nutzlast
    w := immo_tariff_compare(jsonb_build_object('contract_id', v_c, 'offer', v_offer::jsonb));
    IF (w ->> 'saving_year')::numeric <> 384 THEN RAISE EXCEPTION '1 Wrapper: %', w - 'portals'; END IF;
    RAISE NOTICE 'OK 275.1 Angebot: 1494,00 gegen 1110,00, Ersparnis 384,00, im ersten Jahr 434,00, Empfehlung Wechsel, frühester Termin in 15 Tagen';

    -- 2. Teureres Angebot: Empfehlung bleiben; ohne Preise: Fehler
    v := immo_tariff_compare(v_c, '{"prices":[{"price_kind_code":"work_price","amount":0.60,"unit_code":"kwh"}]}'::jsonb, jsonb_build_object('on', CURRENT_DATE));
    IF v ->> 'recommendation' <> 'stay' OR (v ->> 'saving_year')::numeric >= 0 THEN RAISE EXCEPTION '2 teurer: %', v - 'portals'; END IF;
    RAISE NOTICE 'OK 275.2 Teureres Angebot: Empfehlung bleiben, negative Ersparnis';

    -- 3. Fehlerhafte Angebote: IMMO_PARAM, nie Rohfehler
    FOR r IN SELECT x FROM jsonb_array_elements('[{}, {"prices":[]}, {"prices":"x"}, {"prices":[5]}, {"prices":[{"price_kind_code":"work_price","amount":-1,"unit_code":"kwh"}]},
        {"prices":[{"price_kind_code":"work_price","amount":"viel","unit_code":"kwh"}]}, {"prices":[{"price_kind_code":"nix","amount":1}]}, {"prices":[{"price_kind_code":"work_price","amount":1,"unit_code":"nix"}]},
        {"prices":[{"price_kind_code":"base_price","amount":1,"per_interval_code":"nie"}]}, {"prices":[{"price_kind_code":"base_price","amount":1,"per_interval_code":"yearly"}]}]'::jsonb) x LOOP
        BEGIN
            v := immo_tariff_compare(v_c, r, jsonb_build_object('on', CURRENT_DATE));
            IF NOT (r -> 'prices' @> '[{"price_kind_code":"base_price","amount":1,"per_interval_code":"yearly"}]'::jsonb) THEN RAISE EXCEPTION 'Fehlerhaftes Angebot angenommen: %', r; END IF;
        EXCEPTION WHEN OTHERS THEN IF SQLERRM NOT LIKE 'IMMO\_%' ESCAPE '\' THEN RAISE EXCEPTION 'Rohfehler % bei %', SQLERRM, r; END IF; END;
    END LOOP;
    RAISE NOTICE 'OK 275.3 Fehlerhafte Angebote ergeben IMMO_*-Fehler';

    -- 4. Wechsel vor dem frühesten Termin ohne Sonderkündigung: IMMO_NOTICE_PERIOD; Sonderkündigung braucht eine Begründung
    BEGIN PERFORM immo_tariff_switch(jsonb_build_object('contract_id', v_c, 'offer', v_offer::jsonb, 'switch_date', CURRENT_DATE + 5)); RAISE EXCEPTION '4 Frist missachtet';
    EXCEPTION WHEN OTHERS THEN IF SQLERRM NOT LIKE 'IMMO_NOTICE_PERIOD%' THEN RAISE; END IF; END;
    BEGIN PERFORM immo_tariff_switch(jsonb_build_object('contract_id', v_c, 'offer', v_offer::jsonb, 'switch_date', CURRENT_DATE + 5, 'special_notice', true)); RAISE EXCEPTION '4 ohne Begründung';
    EXCEPTION WHEN OTHERS THEN IF SQLERRM NOT LIKE 'IMMO_PARAM%' THEN RAISE; END IF; END;
    IF (SELECT valid_to FROM contracts_immo WHERE id = v_c) IS NOT NULL OR EXISTS (SELECT 1 FROM supplier_switches_immo WHERE from_contract_id = v_c) THEN RAISE EXCEPTION '4 trotz Fehler verändert'; END IF;
    RAISE NOTICE 'OK 275.4 Wechsel vor dem frühesten Termin: IMMO_NOTICE_PERIOD, Sonderkündigung nur mit Begründung, nichts verändert';

    -- 5. Wechsel zum Termin in 30 Tagen: alter Vertrag endet am Vortag, neuer beginnt, Protokoll je Messstelle, Rundgang für den Zählerstand
    v := immo_tariff_switch(jsonb_build_object('contract_id', v_c, 'offer', v_offer::jsonb, 'switch_date', v_sw, 'reason', 'Grundversorgung zu teuer', 'portal_code', 'check24_strom', 'notice_sent_on', CURRENT_DATE));
    v_new := (v ->> 'new_contract_id')::integer;
    IF v_new IS NULL OR v_new = v_c OR (v ->> 'round_id') IS NULL OR jsonb_array_length(v -> 'switch_ids') <> 1 THEN RAISE EXCEPTION '5 Ergebnis: %', v - 'compare'; END IF;
    IF (SELECT valid_to FROM contracts_immo WHERE id = v_c) <> v_sw - 1 THEN RAISE EXCEPTION '5 alter Vertrag endet nicht am Vortag'; END IF;
    IF (SELECT valid_from FROM contracts_immo WHERE id = v_new) <> v_sw OR (SELECT tariff_name FROM supply_contracts_immo WHERE contract_id = v_new) <> 'Strom Neu' THEN RAISE EXCEPTION '5 neuer Vertrag'; END IF;
    IF (SELECT count(*) FROM supply_prices_immo WHERE contract_id = v_new) <> 2 OR (SELECT count(*) FROM supply_contract_points_immo WHERE contract_id = v_new) <> 1 THEN RAISE EXCEPTION '5 Preise/Messstelle neu'; END IF;
    IF (SELECT valid_to FROM supply_contract_points_immo WHERE contract_id = v_c LIMIT 1) <> v_sw - 1 THEN RAISE EXCEPTION '5 Messstelle alt'; END IF;
    SELECT * INTO STRICT v_n FROM (SELECT count(*) FROM supplier_switches_immo w WHERE w.from_contract_id = v_c AND w.to_contract_id = v_new AND w.switch_date = v_sw AND w.meter_point_id = (a ->> 'point_id')::integer
        AND w.comparison_portal_code = 'check24_strom' AND w.estimated_saving_year = 384 AND w.reason = 'Grundversorgung zu teuer') x;
    IF v_n <> 1 THEN RAISE EXCEPTION '5 Wechselhistorie: %', v_n; END IF;
    IF NOT EXISTS (SELECT 1 FROM reading_rounds_immo WHERE id = (v ->> 'round_id')::integer) THEN RAISE EXCEPTION '5 Rundgang fehlt'; END IF;
    IF (SELECT (c.valid_to - c.valid_from) FROM contracts_immo c WHERE c.id = v_c) IS NULL THEN RAISE EXCEPTION '5 Dauer'; END IF;
    RAISE NOTICE 'OK 275.5 Wechsel: alter Vertrag endet am Vortag, neuer Vertrag mit 2 Preisen und Messstelle, Historie mit Portal und Ersparnis, Ablese-Rundgang angelegt';

    -- 6. Wiederholung desselben Wechsels: IMMO_CONFLICT, keine zweite Historie
    BEGIN PERFORM immo_tariff_switch(jsonb_build_object('contract_id', v_c, 'offer', v_offer::jsonb, 'switch_date', v_sw)); RAISE EXCEPTION '6 doppelt';
    EXCEPTION WHEN OTHERS THEN IF SQLERRM NOT LIKE 'IMMO_CONFLICT%' THEN RAISE; END IF; END;
    IF (SELECT count(*) FROM supplier_switches_immo WHERE from_contract_id = v_c) <> 1 THEN RAISE EXCEPTION '6 Historie doppelt'; END IF;
    RAISE NOTICE 'OK 275.6 Wiederholter Wechsel wird abgelehnt (IMMO_CONFLICT)';

    -- 7. Eingabefehler beim Wechsel: nie Rohfehler
    FOR r IN SELECT x FROM jsonb_array_elements(jsonb_build_array(
        '{}'::jsonb, jsonb_build_object('contract_id', v_new), jsonb_build_object('contract_id', v_new, 'switch_date', 'kein-datum'), jsonb_build_object('contract_id', v_new, 'switch_date', CURRENT_DATE + 60),
        jsonb_build_object('contract_id', 99999999, 'switch_date', CURRENT_DATE + 60, 'offer', v_offer::jsonb), jsonb_build_object('contract_id', v_new, 'switch_date', '2000-01-01', 'offer', v_offer::jsonb),
        jsonb_build_object('contract_id', v_new, 'switch_date', CURRENT_DATE + 90, 'offer', v_offer::jsonb, 'portal_code', 'nix'),
        jsonb_build_object('contract_id', v_new, 'switch_date', CURRENT_DATE + 90, 'offer', v_offer::jsonb, 'document_id', 99999999),
        jsonb_build_object('contract_id', v_new, 'switch_date', CURRENT_DATE + 90, 'offer', '[]'::jsonb), jsonb_build_object('contract_id', v_c, 'switch_date', CURRENT_DATE + 90, 'offer', v_offer::jsonb))) x LOOP
        BEGIN
            PERFORM immo_tariff_switch(r);
            IF (r ->> 'contract_id')::integer = v_new AND r ? 'offer' AND jsonb_typeof(r -> 'offer') = 'object' AND (r ->> 'switch_date') = (CURRENT_DATE + 60)::text THEN NULL; ELSE RAISE EXCEPTION 'Fehlerhafter Wechsel angenommen: %', r - 'offer'; END IF;
        EXCEPTION WHEN OTHERS THEN IF SQLERRM NOT LIKE 'IMMO\_%' ESCAPE '\' THEN RAISE EXCEPTION 'Rohfehler % bei %', SQLERRM, r - 'offer'; END IF; END;
    END LOOP;
    RAISE NOTICE 'OK 275.7 Fehlerhafte Wechselanträge ergeben IMMO_*-Fehler';
    RAISE NOTICE 'OK 275 Angebot und Wechsel';
END $$;
ROLLBACK;
