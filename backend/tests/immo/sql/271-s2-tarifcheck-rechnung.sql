-- 271-s2-tarifcheck-rechnung.sql: Tarifcheck mit von Hand nachgerechneten Zahlen. Strom Grundversorgung (teurer als Referenz), Sondervertrag günstig (grün),
-- Gas, Rückfall auf den Prognosewert bei fehlenden Ablesungen, Abschlag-Plausibilität, Hochrechnung. Feste Stichtage; frei erfundene Daten.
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
DECLARE s jsonb; v jsonb; v_c integer; v_on date := DATE '2026-12-09';
BEGIN
    -- A. Grundversorgung Strom: 0,45 EUR/kWh brutto + 12 EUR/Monat, Ablesungen 10000 -> 13000 in 365 Tagen
    --    Verbrauch 3000 kWh; Kosten 3000*0,45 + 12*12 = 1350 + 144 = 1494,00; effektiv 1494/3000 = 0,498; Referenz Neukunden ab 2026-12-01 0,404;
    --    Abweichung (0,498-0,404)/0,404 = 23,2673 %; Ersparnis (0,498-0,404)*3000 = 282,00
    s := pg_temp.s2_mk('S271A', 'electricity', '10115', 10000, 13000, 'basic_supply',
        '[{"price_kind_code":"work_price","amount":0.45,"unit_code":"kwh","valid_from":"2024-01-01"},{"price_kind_code":"base_price","amount":12,"per_interval_code":"monthly","valid_from":"2024-01-01"}]'::jsonb);
    v_c := (s ->> 'contract_id')::integer;
    v := immo_tariff_check(v_c, v_on);
    IF (v #>> '{quantity,annual}')::numeric <> 3000 OR v #>> '{quantity,basis}' <> 'readings' THEN RAISE EXCEPTION 'A Menge: %', v -> 'quantity'; END IF;
    IF (v #>> '{cost,total_cost}')::numeric <> 1494 OR (v #>> '{cost,effective_price}')::numeric <> 0.498 THEN RAISE EXCEPTION 'A Kosten: %', v -> 'cost'; END IF;
    IF (v #>> '{reference,value}')::numeric <> 0.404 OR (v #>> '{reference,segment_code}') <> 'new_customer' THEN RAISE EXCEPTION 'A Referenz: %', v -> 'reference'; END IF;
    IF round((v #>> '{flags,1,deviation_pct}')::numeric, 4) <> 23.2673 OR (v #>> '{flags,1,saving_year}')::numeric <> 282 THEN RAISE EXCEPTION 'A Abweichung: %', v -> 'flags'; END IF;
    IF v ->> 'ampel' <> 'red' OR v ->> 'verdict_code' <> 'basic_supply' THEN RAISE EXCEPTION 'A Ampel: % %', v ->> 'ampel', v ->> 'verdict_code'; END IF;
    RAISE NOTICE 'OK 271.1 Grundversorgung teurer als Referenz: Kosten 1494,00, effektiv 0,498, Abweichung 23,27 %%, Einsparung 282,00, Ampel rot';

    -- B. Sondervertrag günstig: 0,34 + 120 EUR/Jahr bei 3500 kWh = 1190 + 120 = 1310; effektiv 0,374286; Referenz 0,404; Ersparnis negativ (-104)
    s := pg_temp.s2_mk('S271B', 'electricity', '10115', 20000, 23500, 'special_contract',
        '[{"price_kind_code":"work_price","amount":0.34,"unit_code":"kwh","valid_from":"2024-01-01"},{"price_kind_code":"base_price","amount":120,"per_interval_code":"yearly","valid_from":"2024-01-01"}]'::jsonb);
    v := immo_tariff_check((s ->> 'contract_id')::integer, v_on);
    IF (v #>> '{cost,total_cost}')::numeric <> 1310 THEN RAISE EXCEPTION 'B Kosten: %', v -> 'cost'; END IF;
    IF v ->> 'ampel' <> 'green' OR v ->> 'verdict_code' <> 'ok' OR jsonb_array_length(v -> 'flags') <> 0 THEN RAISE EXCEPTION 'B Ampel: % % %', v ->> 'ampel', v ->> 'verdict_code', v -> 'flags'; END IF;
    IF round((v ->> 'saving_year')::numeric, 2) > 0 THEN RAISE EXCEPTION 'B Ersparnis: %', v ->> 'saving_year'; END IF;
    RAISE NOTICE 'OK 271.2 Günstiger Sondervertrag: Kosten 1310,00, keine Warnung, Ampel grün';

    -- C. Gas (Messstelle in kWh): 0,17 + 180 EUR/Jahr bei 20000 kWh = 3400 + 180 = 3580; effektiv 0,179; Referenz Neukunden 0,148;
    --    Abweichung (0,179-0,148)/0,148 = 20,9459 %; Ersparnis 0,031*20000 = 620,00
    s := pg_temp.s2_mk('S271C', 'gas', '10115', 5000, 25000, 'special_contract',
        '[{"price_kind_code":"work_price","amount":0.17,"unit_code":"kwh","valid_from":"2024-01-01"},{"price_kind_code":"base_price","amount":180,"per_interval_code":"yearly","valid_from":"2024-01-01"}]'::jsonb);
    v := immo_tariff_check((s ->> 'contract_id')::integer, v_on);
    IF (v #>> '{cost,total_cost}')::numeric <> 3580 OR (v #>> '{reference,value}')::numeric <> 0.148 THEN RAISE EXCEPTION 'C Kosten: % %', v -> 'cost', v -> 'reference'; END IF;
    IF round((v #>> '{flags,0,deviation_pct}')::numeric, 4) <> 20.9459 OR (v #>> '{flags,0,saving_year}')::numeric <> 620 OR v ->> 'ampel' <> 'red' THEN RAISE EXCEPTION 'C Abweichung: % %', v -> 'flags', v ->> 'ampel'; END IF;
    IF NOT EXISTS (SELECT 1 FROM jsonb_array_elements(v -> 'portals') x WHERE x ->> 'code' = 'check24_gas' AND x ->> 'status' = 'ready') THEN RAISE EXCEPTION 'C Portal'; END IF;
    RAISE NOTICE 'OK 271.3 Gas: Kosten 3580,00, Abweichung 20,95 %%, Einsparung 620,00';

    -- D. Fehlende Ablesungen: Rückfall auf den Prognosewert (expected_quantity) plus Hinweis; ohne Prognose: grau, no_data
    s := pg_temp.s2_mk('S271D', 'electricity', '10115', NULL, NULL, 'special_contract',
        '[{"price_kind_code":"work_price","amount":0.40,"unit_code":"kwh","valid_from":"2024-01-01"}]'::jsonb, '{"expected_quantity":2000,"expected_unit_code":"kwh"}'::jsonb);
    v := immo_tariff_check((s ->> 'contract_id')::integer, v_on);
    IF v #>> '{quantity,basis}' <> 'expected' OR (v #>> '{quantity,annual}')::numeric <> 2000 OR (v #>> '{cost,total_cost}')::numeric <> 800 THEN RAISE EXCEPTION 'D Prognose: % %', v -> 'quantity', v -> 'cost'; END IF;
    IF NOT EXISTS (SELECT 1 FROM jsonb_array_elements(v -> 'flags') h WHERE h ->> 'code' = 'consumption_estimated') THEN RAISE EXCEPTION 'D Hinweis fehlt: %', v -> 'flags'; END IF;
    IF NOT EXISTS (SELECT 1 FROM tariff_checks_immo t WHERE t.contract_id = (s ->> 'contract_id')::integer) THEN RAISE EXCEPTION 'D nicht gespeichert'; END IF;
    s := pg_temp.s2_mk('S271E', 'electricity', '10115', NULL, NULL, 'special_contract',
        '[{"price_kind_code":"work_price","amount":0.40,"unit_code":"kwh","valid_from":"2024-01-01"}]'::jsonb);
    v := immo_tariff_check((s ->> 'contract_id')::integer, v_on);
    IF v ->> 'ampel' <> 'grey' OR v ->> 'verdict_code' <> 'no_data' THEN RAISE EXCEPTION 'E ohne Daten: % %', v ->> 'ampel', v ->> 'verdict_code'; END IF;
    RAISE NOTICE 'OK 271.4 Fehlende Ablesungen: Rückfall auf Prognose mit Hinweis; ohne Prognose grau (keine Daten)';

    -- F. Hochrechnung: Ablesungen über nur 182 Tage (2026-06-10 bis 2026-12-09 ist kürzer als ein Jahr) werden auf 12 Monate hochgerechnet
    s := pg_temp.s2_mk('S271F', 'electricity', '10115', NULL, NULL, 'special_contract', '[{"price_kind_code":"work_price","amount":0.40,"unit_code":"kwh","valid_from":"2024-01-01"}]'::jsonb);
    PERFORM immo_save_reading(jsonb_build_object('register_id', (s ->> 'register_id')::integer, 'reading_date', '2026-06-10', 'value', 100));
    PERFORM immo_save_reading(jsonb_build_object('register_id', (s ->> 'register_id')::integer, 'reading_date', '2026-12-09', 'value', 1100));
    v := immo_tariff_consumption((s ->> 'contract_id')::integer, v_on);
    IF (v ->> 'span_days')::integer <> 182 OR (v ->> 'raw_quantity')::numeric <> 1000 OR (v ->> 'is_projected')::boolean IS NOT TRUE
       OR round((v ->> 'annual_quantity')::numeric, 2) <> round(1000 * 365 / 182.0, 2) THEN RAISE EXCEPTION 'F Hochrechnung: %', v; END IF;
    RAISE NOTICE 'OK 271.5 Verbrauch aus 182 Tagen auf 365 Tage hochgerechnet (1000 -> %)', round((v ->> 'annual_quantity')::numeric, 2);

    -- G. Abschlag: erwartet 1494/12 = 124,50 je Monat. 60 je Monat weicht um -51,8 % ab (Warnung), 100 je Monat um -19,7 % (keine Warnung)
    s := pg_temp.s2_mk('S271G', 'electricity', '10115', 10000, 13000, 'special_contract',
        '[{"price_kind_code":"work_price","amount":0.45,"unit_code":"kwh","valid_from":"2024-01-01"},{"price_kind_code":"base_price","amount":12,"per_interval_code":"monthly","valid_from":"2024-01-01"}]'::jsonb,
        '{"prepayment_amount":60,"prepayment_interval_code":"monthly"}'::jsonb);
    v := immo_tariff_check((s ->> 'contract_id')::integer, v_on);
    IF NOT EXISTS (SELECT 1 FROM jsonb_array_elements(v -> 'flags') f WHERE f ->> 'code' = 'prepayment_mismatch') THEN RAISE EXCEPTION 'G Abschlag 60 ohne Warnung: %', v -> 'flags'; END IF;
    PERFORM immo_supply_contract_save(jsonb_build_object('contract_id', (s ->> 'contract_id')::integer, 'prepayment_amount', 100));
    v := immo_tariff_check((s ->> 'contract_id')::integer, v_on);
    IF EXISTS (SELECT 1 FROM jsonb_array_elements(v -> 'flags') f WHERE f ->> 'code' = 'prepayment_mismatch') THEN RAISE EXCEPTION 'G Abschlag 100 mit Warnung: %', v -> 'flags'; END IF;
    RAISE NOTICE 'OK 271.6 Abschlag-Plausibilität: 60 je Monat warnt, 100 je Monat nicht';

    -- H. Wiederholbarkeit: gleiche Eingabe, gleicher Stichtag -> eine Zeile je Vertrag und Stichtag
    PERFORM immo_tariff_check((s ->> 'contract_id')::integer, v_on);
    IF (SELECT count(*) FROM tariff_checks_immo WHERE contract_id = (s ->> 'contract_id')::integer AND verified_on = v_on) <> 1 THEN RAISE EXCEPTION 'H doppelt gespeichert'; END IF;
    v := immo_tariff_check((s ->> 'contract_id')::integer, v_on, '{"persist":false}'::jsonb);
    IF (v ->> 'persisted')::boolean THEN RAISE EXCEPTION 'H persist=false hat gespeichert'; END IF;
    RAISE NOTICE 'OK 271.7 Tarifcheck wiederholbar, persist=false rechnet nur';
    RAISE NOTICE 'OK 271 Tarifcheck-Rechnung';
END $$;
ROLLBACK;
