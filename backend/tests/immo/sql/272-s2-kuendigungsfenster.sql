-- 272-s2-kuendigungsfenster.sql: Kündigungsfenster je Vertragsart (Laufzeit, Verlängerung, Mindestlaufzeit, offen, Grund- und Ersatzversorgung),
-- Preisgarantie-Ende. Feste Stichtage; frei erfundene Daten.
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
CREATE FUNCTION pg_temp.s2_vt(p_tag text, p_ctype text, p_extra jsonb, p_owner integer DEFAULT NULL) RETURNS integer LANGUAGE plpgsql AS $f$
DECLARE s jsonb; v jsonb;
BEGIN
    s := pg_temp.s2_mk(p_tag, 'electricity', '10115', NULL, NULL, p_ctype, '[{"price_kind_code":"work_price","amount":0.40,"unit_code":"kwh","valid_from":"2024-01-01"}]'::jsonb, '{}'::jsonb, p_owner);
    UPDATE contracts_immo SET valid_from = DATE '2025-01-01' WHERE id = (s ->> 'contract_id')::integer;
    v := immo_supply_contract_save(p_extra || jsonb_build_object('contract_id', (s ->> 'contract_id')::integer));
    RETURN (s ->> 'contract_id')::integer;
END $f$;
DO $$
DECLARE c integer; n jsonb; v jsonb;
BEGIN
    -- 1. Automatische Verlängerung: Laufzeit ab 2025-01-01, 12 Monate, Frist 1 Monat -> Ende 31.12., letzter Kündigungstag 30.11.
    c := pg_temp.s2_vt('S272A', 'special_contract', '{"term_type_code":"auto_renew","renewal_months":12,"min_term_until":"2025-12-31","notice_months":1}'::jsonb);
    n := immo_tariff_notice(c, DATE '2025-06-01');
    IF n ->> 'latest_notice_on' <> '2025-11-30' OR n ->> 'earliest_end_on' <> '2025-12-31' OR n ->> 'earliest_switch_on' <> '2026-01-01' OR n ->> 'window_state' <> 'not_yet' THEN RAISE EXCEPTION '1 vor Fenster: %', n; END IF;
    n := immo_tariff_notice(c, DATE '2025-10-20');
    IF n ->> 'window_state' <> 'open' OR (n ->> 'days_to_deadline')::integer <> 41 OR n ->> 'window_opens_on' <> '2025-10-01' THEN RAISE EXCEPTION '1 im Fenster: %', n; END IF;
    -- Frist verpasst: Vertrag verlängert sich um 12 Monate, nächstes Ende 2026-12-31, Kündigung bis 2026-11-30 (Stichtag 2026-12-09 ist verpasst -> 2027)
    n := immo_tariff_notice(c, DATE '2026-12-09');
    IF n ->> 'earliest_end_on' <> '2027-12-31' OR n ->> 'latest_notice_on' <> '2027-11-30' OR NOT EXISTS (SELECT 1 FROM jsonb_array_elements(n -> 'hints') h WHERE h ->> 'code' = 'previous_term_missed') THEN RAISE EXCEPTION '1 verlängert: %', n; END IF;
    RAISE NOTICE 'OK 272.1 Auto-Verlängerung: Frist 30.11., Fenster öffnet 60 Tage vorher, verpasste Frist verlängert um 12 Monate mit Hinweis';

    -- 2. Befristet ohne Verlängerung (fixed_term): endet am Laufzeitende, kein Kündigungstermin nötig
    c := pg_temp.s2_vt('S272B', 'special_contract', '{"term_type_code":"fixed_term","valid_to":"2027-03-31"}'::jsonb);
    n := immo_tariff_notice(c, DATE '2026-12-09');
    IF n ->> 'window_state' <> 'expires' OR n ->> 'earliest_end_on' <> '2027-03-31' OR n ->> 'earliest_switch_on' <> '2027-04-01' THEN RAISE EXCEPTION '2: %', n; END IF;
    RAISE NOTICE 'OK 272.2 Befristeter Vertrag läuft zum Laufzeitende aus, Wechsel danach';

    -- 3. Mindestlaufzeit, danach offen: Mindestlaufzeit bis 2027-03-31, Frist 2 Monate -> letzter Tag 2027-01-31
    c := pg_temp.s2_vt('S272C', 'special_contract', '{"term_type_code":"min_term_then_open","min_term_until":"2027-03-31","notice_months":2}'::jsonb);
    n := immo_tariff_notice(c, DATE '2026-12-09');
    IF n ->> 'latest_notice_on' <> '2027-01-31' OR n ->> 'earliest_end_on' <> '2027-03-31' OR n ->> 'window_state' <> 'open' THEN RAISE EXCEPTION '3 vor Ablauf: %', n; END IF;
    -- nach dem Ablauf der Mindestlaufzeit jederzeit kündbar mit der Frist: 2027-04-10 + 2 Monate = 2027-06-10
    n := immo_tariff_notice(c, DATE '2027-04-10');
    IF n ->> 'window_state' <> 'anytime' OR n ->> 'earliest_end_on' <> '2027-06-10' THEN RAISE EXCEPTION '3 nach Ablauf: %', n; END IF;
    RAISE NOTICE 'OK 272.3 Mindestlaufzeit: Fenster bis 31.01.2027, danach jederzeit mit 2 Monaten Frist';

    -- 4. Unbefristet: Kündigung jederzeit, Ende = Zugang + Frist
    c := pg_temp.s2_vt('S272D', 'special_contract', '{"term_type_code":"open_ended","notice_months":1}'::jsonb);
    n := immo_tariff_notice(c, DATE '2026-12-09');
    IF n ->> 'window_state' <> 'anytime' OR n ->> 'earliest_end_on' <> '2027-01-09' THEN RAISE EXCEPTION '4: %', n; END IF;
    -- Frist in Tagen (notice_days im Zusatzfeld) zusätzlich
    RAISE NOTICE 'OK 272.4 Unbefristeter Vertrag: jederzeit kündbar, Ende 09.01.2027';

    -- 5. Grundversorgung: 2 Wochen Frist aus dem Rechtsparameter (14 Tage), jederzeit
    c := pg_temp.s2_vt('S272E', 'basic_supply', '{}'::jsonb);
    n := immo_tariff_notice(c, DATE '2026-12-09');
    IF n ->> 'mode' <> 'basic_supply' OR (n ->> 'notice_days')::integer <> 14 OR n ->> 'earliest_end_on' <> '2026-12-23' OR n ->> 'earliest_switch_on' <> '2026-12-24' OR n ->> 'window_state' <> 'anytime' THEN RAISE EXCEPTION '5: %', n; END IF;
    RAISE NOTICE 'OK 272.5 Grundversorgung: 2 Wochen Frist, frühestes Ende 23.12., Wechsel ab 24.12.';

    -- 6. Ersatzversorgung: ebenfalls 14 Tage, endet spätestens nach 3 Monaten (Hinweis mit Datum)
    c := pg_temp.s2_vt('S272F', 'ersatz_supply', '{}'::jsonb);
    UPDATE contracts_immo SET valid_from = DATE '2026-12-01' WHERE id = c;
    n := immo_tariff_notice(c, DATE '2026-12-09');
    IF (n ->> 'notice_days')::integer <> 14 OR n ->> 'term_end_on' <> '2027-03-01' OR NOT EXISTS (SELECT 1 FROM jsonb_array_elements(n -> 'hints') h WHERE h ->> 'code' = 'ersatz_supply_ends') THEN RAISE EXCEPTION '6: %', n; END IF;
    v := immo_tariff_check(c, DATE '2026-12-09', '{"persist":false}'::jsonb);
    IF v ->> 'ampel' <> 'red' OR NOT EXISTS (SELECT 1 FROM jsonb_array_elements(v -> 'flags') f WHERE f ->> 'code' = 'ersatz_supply') THEN RAISE EXCEPTION '6 Ampel: %', v -> 'flags'; END IF;
    RAISE NOTICE 'OK 272.6 Ersatzversorgung: 14 Tage Frist, Ende nach 3 Monaten (01.03.2027), Ampel rot';

    -- 7. Preisgarantie: endet in 30 Tagen -> Warnung price_guarantee_expired; weit entfernt -> keine; abgelaufen -> expired=true
    c := pg_temp.s2_vt('S272G', 'special_contract', '{"term_type_code":"open_ended","notice_months":1,"price_guarantee_until":"2027-01-08"}'::jsonb);
    v := immo_tariff_check(c, DATE '2026-12-09', '{"persist":false}'::jsonb);
    IF NOT EXISTS (SELECT 1 FROM jsonb_array_elements(v -> 'flags') f WHERE f ->> 'code' = 'price_guarantee_expired') THEN RAISE EXCEPTION '7 nah: %', v -> 'flags'; END IF;
    PERFORM immo_supply_contract_save(jsonb_build_object('contract_id', c, 'price_guarantee_until', '2028-01-01'));
    v := immo_tariff_check(c, DATE '2026-12-09', '{"persist":false}'::jsonb);
    IF EXISTS (SELECT 1 FROM jsonb_array_elements(v -> 'flags') f WHERE f ->> 'code' = 'price_guarantee_expired') THEN RAISE EXCEPTION '7 fern: %', v -> 'flags'; END IF;
    PERFORM immo_supply_contract_save(jsonb_build_object('contract_id', c, 'price_guarantee_until', '2026-11-01'));
    v := immo_tariff_check(c, DATE '2026-12-09', '{"persist":false}'::jsonb);
    IF NOT EXISTS (SELECT 1 FROM jsonb_array_elements(v -> 'flags') f WHERE f ->> 'code' = 'price_guarantee_expired') THEN RAISE EXCEPTION '7 abgelaufen: %', v -> 'flags'; END IF;
    RAISE NOTICE 'OK 272.7 Preisgarantie-Ende: Warnung innerhalb von 60 Tagen und nach Ablauf, keine bei fernem Datum';

    -- 8. Kündigung naht: Auto-Verlängerung, Stichtag 20 Tage vor dem letzten Kündigungstag -> Flag notice_soon, Ampel gelb
    c := pg_temp.s2_vt('S272H', 'special_contract', '{"term_type_code":"auto_renew","renewal_months":12,"min_term_until":"2026-12-31","notice_months":1}'::jsonb);
    v := immo_tariff_check(c, DATE '2026-11-10', '{"persist":false}'::jsonb);
    IF NOT EXISTS (SELECT 1 FROM jsonb_array_elements(v -> 'flags') f WHERE f ->> 'code' = 'notice_soon') OR v #>> '{notice,latest_notice_on}' <> '2026-11-30' THEN RAISE EXCEPTION '8: % %', v -> 'flags', v -> 'notice'; END IF;
    RAISE NOTICE 'OK 272.8 Kündigungstermin naht: Flag notice_soon, letzter Tag 30.11.2026';

    -- 9. Beendeter Vertrag: window_state ended
    c := pg_temp.s2_vt('S272I', 'special_contract', '{"term_type_code":"fixed_term","valid_to":"2026-06-30"}'::jsonb);
    n := immo_tariff_notice(c, DATE '2026-12-09');
    IF n ->> 'window_state' <> 'ended' THEN RAISE EXCEPTION '9: %', n; END IF;
    BEGIN PERFORM immo_tariff_notice(99999999, DATE '2026-12-09'); RAISE EXCEPTION 'unbekannter Vertrag';
    EXCEPTION WHEN OTHERS THEN IF SQLERRM NOT LIKE 'IMMO_NOT_FOUND%' THEN RAISE; END IF; END;
    RAISE NOTICE 'OK 272.9 Beendeter Vertrag: ended, unbekannter Vertrag: IMMO_NOT_FOUND';
    RAISE NOTICE 'OK 272 Kündigungsfenster';
END $$;
ROLLBACK;
