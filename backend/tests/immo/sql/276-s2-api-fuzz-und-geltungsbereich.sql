-- 276-s2-api-fuzz-und-geltungsbereich.sql: jede s2-API-Aktion mit kaputten Nutzlasten (nur IMMO_-Fehler, nie Rohfehler) und der Geltungsbereich:
-- ein Manager nur für Eigentümer A sieht und ändert nichts von Eigentümer B (Verträge, Preise, Tarifcheck, Vergleich, Wechsel, Übersicht).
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
CREATE FUNCTION pg_temp.expect_fail(p_sql text, p_fragment text DEFAULT NULL) RETURNS void LANGUAGE plpgsql AS $f$
BEGIN
    BEGIN
        EXECUTE p_sql;
    EXCEPTION WHEN OTHERS THEN
        IF p_fragment IS NOT NULL AND position(p_fragment IN SQLERRM) = 0 THEN RAISE EXCEPTION 'Falsche Ablehnung: % (erwartet: %)', SQLERRM, p_fragment; END IF;
        RETURN;
    END;
    RAISE EXCEPTION 'Erwartete Ablehnung blieb aus: %', left(p_sql, 160);
END
$f$;
DO $$
DECLARE
    a jsonb; b jsonb; v jsonb; r record; pl jsonb; v_msg text; v_n int := 0; v_oa integer; v_ob integer; v_ca integer; v_cb integer; v_pa integer; v_pb integer;
    v_offer text := '{"tariff_name":"Neu","prices":[{"price_kind_code":"work_price","amount":0.30,"unit_code":"kwh"}]}';
    pls jsonb[];
BEGIN
    PERFORM immo_user_scope_save(1119, 'admin', NULL, NULL, NULL, DATE '2020-01-01', NULL);
    a := pg_temp.s2_mk('S276A', 'electricity', '10115', 10000, 13000, 'basic_supply', '[{"price_kind_code":"work_price","amount":0.45,"unit_code":"kwh","valid_from":"2024-01-01"}]'::jsonb);
    b := pg_temp.s2_mk('S276B', 'electricity', '10115', 10000, 13000, 'basic_supply', '[{"price_kind_code":"work_price","amount":0.45,"unit_code":"kwh","valid_from":"2024-01-01"}]'::jsonb);
    v_oa := (a ->> 'owner_id')::integer; v_ob := (b ->> 'owner_id')::integer; v_ca := (a ->> 'contract_id')::integer; v_cb := (b ->> 'contract_id')::integer;
    v_pa := (a ->> 'point_id')::integer; v_pb := (b ->> 'point_id')::integer;

    -- 1. Fuzz als Administrator: alle acht Aktionen, viele kaputte Nutzlasten
    pls := ARRAY['{}','null','[]','"x"','5','{"contract_id":"abc"}','{"contract_id":1.5}','{"contract_id":[1]}','{"contract_id":-1}','{"contract_id":99999999}','{"contract_id":2147483648}',
      '{"owner_id":"x"}','{"owner_id":99999999}','{"owner_id":{"a":1}}','{"building_id":"x"}','{"medium_code":5}','{"medium_code":"nichts","owner_id":1}','{"on":"kein-datum"}','{"on":5}',
      '{"offer":"x"}','{"offer":5,"contract_id":1}','{"offer":{"prices":"x"},"contract_id":1}','{"switch_date":"morgen","contract_id":1}','{"segment_code":{"a":1},"contract_id":1}',
      '{"ht_share":"viel","contract_id":1}','{"quantity":"x","contract_id":1}','{"quantity":1e400,"contract_id":1}','{"persist":"vielleicht","contract_id":1}','{"price_kind_code":"nix","contract_id":1}',
      '{"amount":"x","contract_id":1,"price_kind_code":"work_price"}','{"points":"x","owner_id":1,"medium_code":"electricity","valid_from":"2025-01-01"}','{"points":[1,"a",null,[]],"owner_id":1,"medium_code":"electricity"}',
      '{"points":[{"meter_point_id":"x"}],"owner_id":1}','{"prices":[{"amount":"x"}],"contract_id":1}','{"malo_id":{"a":1},"contract_id":1}','{"prepayment_amount":"x","contract_id":1}',
      '{"notice_months":[1],"contract_id":1}','{"valid_from":"2025-02-30","owner_id":1,"medium_code":"gas"}','{"tariff_type_code":["x"],"contract_id":1}']::jsonb[];
    pls := pls || ARRAY[jsonb_build_object('contract_id', v_ca), jsonb_build_object('contract_id', v_ca, 'offer', v_offer::jsonb), jsonb_build_object('contract_id', v_ca, 'offer', 'null'::jsonb, 'switch_date', '2030-01-01'),
        jsonb_build_object('contract_id', v_ca, 'on', '1900-01-01'), jsonb_build_object('contract_id', v_ca, 'on', '9999-12-31'), jsonb_build_object('owner_id', v_oa, 'on', '2026-12-09'),
        jsonb_build_object('contract_id', v_ca, 'price_kind_code', 'work_price', 'amount', 1e12, 'valid_from', '2030-01-01'), jsonb_build_object('contract_id', v_ca, 'valid_to', '1999-01-01')]::jsonb[];
    FOR r IN SELECT function_name FROM api_functions_immo WHERE function_name IN ('immo_api_get_supply_contracts','immo_api_get_supply_contract','immo_api_save_supply_contract','immo_api_save_supply_price','immo_api_check_tariff','immo_api_get_tariff_overview','immo_api_compare_tariff','immo_api_switch_supplier') ORDER BY 1 LOOP
        FOREACH pl IN ARRAY pls LOOP
            v_n := v_n + 1;
            BEGIN
                PERFORM immo_api(r.function_name, pl, 1119);
            EXCEPTION WHEN OTHERS THEN
                v_msg := SQLERRM;
                IF v_msg NOT LIKE 'IMMO\_%' THEN RAISE EXCEPTION 'Rohfehler statt IMMO_-Fehler: % % -> [%] %', r.function_name, pl, SQLSTATE, left(v_msg, 140); END IF;
            END;
        END LOOP;
    END LOOP;
    IF v_n < 300 THEN RAISE EXCEPTION 'Fuzz: nur % Aufrufe', v_n; END IF;
    IF v_n <> 8 * array_length(pls, 1) THEN RAISE EXCEPTION 'nicht alle 8 Aktionen eingetragen'; END IF;
    RAISE NOTICE 'OK 276.1 API-Fuzz: % Aufrufe, nur IMMO_-Fehler', v_n;

    -- 2. Geltungsbereich: Manager 1120 nur für Eigentümer A
    PERFORM immo_user_scope_save(1120, 'manager', v_oa, NULL, NULL, DATE '2020-01-01', NULL);
    v := immo_api('immo_api_get_supply_contract', jsonb_build_object('contract_id', v_ca), 1120);
    IF NOT (v ->> 'ok')::boolean THEN RAISE EXCEPTION '2 eigener Vertrag: %', v; END IF;
    v := immo_api('immo_api_check_tariff', jsonb_build_object('contract_id', v_ca, 'on', '2026-12-09'), 1120);
    IF NOT (v ->> 'ok')::boolean THEN RAISE EXCEPTION '2 eigener Check: %', v; END IF;
    v := immo_api('immo_api_get_tariff_overview', jsonb_build_object('owner_id', v_oa), 1120);
    IF NOT (v ->> 'ok')::boolean THEN RAISE EXCEPTION '2 eigene Übersicht: %', v; END IF;
    v := immo_api('immo_api_save_supply_price', jsonb_build_object('contract_id', v_ca, 'price_kind_code', 'work_price', 'amount', 0.46, 'unit_code', 'kwh', 'valid_from', '2026-06-01'), 1120);
    IF NOT (v ->> 'ok')::boolean THEN RAISE EXCEPTION '2 eigener Preis: %', v; END IF;
    PERFORM pg_temp.expect_fail(format($q$SELECT immo_api('immo_api_get_supply_contract', '{"contract_id":%s}'::jsonb, 1120)$q$, v_cb), 'IMMO_FORBIDDEN');
    PERFORM pg_temp.expect_fail(format($q$SELECT immo_api('immo_api_save_supply_contract', '{"contract_id":%s,"tariff_name":"Fremd"}'::jsonb, 1120)$q$, v_cb), 'IMMO_FORBIDDEN');
    PERFORM pg_temp.expect_fail(format($q$SELECT immo_api('immo_api_save_supply_contract', '{"owner_id":%s,"medium_code":"gas","valid_from":"2025-01-01"}'::jsonb, 1120)$q$, v_ob), 'IMMO_FORBIDDEN');
    PERFORM pg_temp.expect_fail(format($q$SELECT immo_api('immo_api_save_supply_contract', '{"owner_id":%s,"medium_code":"electricity","valid_from":"2025-01-01","points":[{"meter_point_id":%s}]}'::jsonb, 1120)$q$, v_oa, v_pb), 'IMMO_FORBIDDEN');
    PERFORM pg_temp.expect_fail(format($q$SELECT immo_api('immo_api_save_supply_price', '{"contract_id":%s,"price_kind_code":"work_price","amount":0.1,"unit_code":"kwh","valid_from":"2027-01-01"}'::jsonb, 1120)$q$, v_cb), 'IMMO_FORBIDDEN');
    PERFORM pg_temp.expect_fail(format($q$SELECT immo_api('immo_api_check_tariff', '{"contract_id":%s}'::jsonb, 1120)$q$, v_cb), 'IMMO_FORBIDDEN');
    PERFORM pg_temp.expect_fail(format($q$SELECT immo_api('immo_api_compare_tariff', '{"contract_id":%s,"offer":%s}'::jsonb, 1120)$q$, v_cb, quote_literal(v_offer)), NULL);
    PERFORM pg_temp.expect_fail(format($q$SELECT immo_api('immo_api_switch_supplier', jsonb_build_object('contract_id', %s, 'switch_date', '2030-01-01', 'offer', %L::jsonb), 1120)$q$, v_cb, v_offer), 'IMMO_FORBIDDEN');
    PERFORM pg_temp.expect_fail(format($q$SELECT immo_api('immo_api_get_tariff_overview', '{"owner_id":%s}'::jsonb, 1120)$q$, v_ob), 'IMMO_FORBIDDEN');
    PERFORM pg_temp.expect_fail(format($q$SELECT immo_api('immo_api_get_supply_contracts', '{"owner_id":%s}'::jsonb, 1120)$q$, v_ob), 'IMMO_FORBIDDEN');
    -- fremder Vertrag blieb unverändert
    IF (SELECT tariff_name FROM supply_contracts_immo WHERE contract_id = v_cb) = 'Fremd' OR (SELECT count(*) FROM supply_prices_immo WHERE contract_id = v_cb) <> 1
       OR EXISTS (SELECT 1 FROM tariff_checks_immo WHERE contract_id = v_cb) THEN RAISE EXCEPTION '2 fremder Vertrag verändert'; END IF;
    -- Wechsel verlangt mindestens Manager: ein Sachbearbeiter für Eigentümer A darf lesen, aber nicht wechseln
    PERFORM immo_user_scope_save(1121, 'clerk', v_oa, NULL, NULL, DATE '2020-01-01', NULL);
    v := immo_api('immo_api_get_supply_contract', jsonb_build_object('contract_id', v_ca), 1121);
    IF NOT (v ->> 'ok')::boolean THEN RAISE EXCEPTION '2 Sachbearbeiter liest: %', v; END IF;
    PERFORM pg_temp.expect_fail(format($q$SELECT immo_api('immo_api_switch_supplier', jsonb_build_object('contract_id', %s, 'switch_date', '2030-01-01', 'offer', %L::jsonb), 1121)$q$, v_ca, v_offer), 'IMMO_FORBIDDEN');
    RAISE NOTICE 'OK 276.2 Geltungsbereich: Manager für A sieht und ändert nichts von B, Sachbearbeiter darf nicht wechseln';
    RAISE NOTICE 'OK 276 API-Fuzz und Geltungsbereich';
END $$;
ROLLBACK;
