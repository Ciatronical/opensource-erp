-- 273-s2-portale-und-referenz.sql: Portal-Links (korrekt kodiert, nur Postleitzahl und Verbrauch, keine personenbezogenen Daten), inaktive und gesperrte Portale,
-- veraltete oder fehlende Referenz. Feste Stichtage; frei erfundene Daten.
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
DECLARE s jsonb; v jsonb; p jsonb; x jsonb; v_c integer;
BEGIN
    -- 1. Kodierung nach RFC 3986 (UTF-8): Umlaut, Leerzeichen, Schrägstrich, kaufmännisches Und
    IF immo_p1c_urlenc('ä b/&~-_.Z9') <> '%C3%A4%20b%2F%26~-_.Z9' THEN RAISE EXCEPTION '1 Kodierung: %', immo_p1c_urlenc('ä b/&~-_.Z9'); END IF;
    IF immo_p1c_urlenc('') <> '' OR immo_p1c_urlenc('10115') <> '10115' THEN RAISE EXCEPTION '1 leer/Ziffern'; END IF;
    RAISE NOTICE 'OK 273.1 URL-Kodierung nach RFC 3986';

    -- 2. Portale mit Platzhaltern: PLZ und Verbrauch (gerundet) werden eingesetzt, inaktive Portale bleiben ohne Link nutzbar (Status inactive)
    p := immo_tariff_portals('electricity', '10115', 3499.6);
    x := (SELECT e FROM jsonb_array_elements(p) e WHERE e ->> 'code' = 'check24_strom');
    IF x ->> 'status' <> 'ready' OR x ->> 'url' NOT LIKE '%zipcode=10115%' OR x ->> 'url' NOT LIKE '%consumption=3500' THEN RAISE EXCEPTION '2 Link: %', x; END IF;
    IF (SELECT e ->> 'status' FROM jsonb_array_elements(p) e WHERE e ->> 'code' = 'remind_me') <> 'inactive' THEN RAISE EXCEPTION '2 inaktiv'; END IF;
    IF EXISTS (SELECT 1 FROM jsonb_array_elements(p) e WHERE e ->> 'code' IN ('check24_gas', 'gasvermittlung')) THEN RAISE EXCEPTION '2 Gasportal bei Strom'; END IF;
    RAISE NOTICE 'OK 273.2 Portal-Link mit PLZ und gerundetem Verbrauch, inaktive Portale ohne Link';

    -- 3. Ungültige Postleitzahl oder fehlender Verbrauch sperrt den Link, statt etwas Falsches zu senden
    p := immo_tariff_portals('electricity', '1011', 3500);
    IF (SELECT e ->> 'status' FROM jsonb_array_elements(p) e WHERE e ->> 'code' = 'check24_strom') <> 'blocked' OR (SELECT e ->> 'blocked_reason' FROM jsonb_array_elements(p) e WHERE e ->> 'code' = 'check24_strom') <> 'zipcode_missing' THEN RAISE EXCEPTION '3 PLZ'; END IF;
    p := immo_tariff_portals('electricity', '10115', NULL);
    IF (SELECT e ->> 'blocked_reason' FROM jsonb_array_elements(p) e WHERE e ->> 'code' = 'check24_strom') <> 'consumption_missing' THEN RAISE EXCEPTION '3 Verbrauch'; END IF;
    p := immo_tariff_portals('electricity', '10115 OR 1=1', 3500);
    IF (SELECT e ->> 'status' FROM jsonb_array_elements(p) e WHERE e ->> 'code' = 'check24_strom') <> 'blocked' THEN RAISE EXCEPTION '3 Einschleusen'; END IF;
    RAISE NOTICE 'OK 273.3 Ungültige PLZ, fehlender Verbrauch und eingeschleuste Zeichen sperren den Link';

    -- 4. Unbekannter Platzhalter (z. B. Name des Kunden) sperrt den Link: es geht nichts anderes als PLZ und Verbrauch hinaus
    INSERT INTO comparison_portals_immo (code, name, sort, active, medium_code, url_template, note) VALUES ('s2_test_name', 'Testportal', 999, true, 'electricity', 'https://beispiel.invalid/r?plz={plz}&name={name}', 'Test');
    p := immo_tariff_portals('electricity', '10115', 3500);
    x := (SELECT e FROM jsonb_array_elements(p) e WHERE e ->> 'code' = 's2_test_name');
    IF x ->> 'status' <> 'blocked' OR x ->> 'blocked_reason' <> 'unknown_placeholder' OR x -> 'url' <> 'null'::jsonb THEN RAISE EXCEPTION '4: %', x; END IF;
    RAISE NOTICE 'OK 273.4 Unbekannter Platzhalter sperrt den Link';

    -- 5. Im Tarifcheck enthält kein bereiter Link Name, Vertragsnummer, MaLo, MeLo oder Zählernummer
    s := pg_temp.s2_mk('S273A', 'electricity', '10115', 10000, 13500, 'special_contract', '[{"price_kind_code":"work_price","amount":0.45,"unit_code":"kwh","valid_from":"2024-01-01"}]'::jsonb,
        '{"contract_no":"VN-4711-GEHEIM","customer_no":"KD-0815-GEHEIM","malo_id":"50000000001","melo_id":"DEXTEST00000000000000000000000002"}'::jsonb);
    v := immo_tariff_check((s ->> 'contract_id')::integer, DATE '2026-12-09');
    IF NOT EXISTS (SELECT 1 FROM jsonb_array_elements(v -> 'portals') e WHERE e ->> 'status' = 'ready') THEN RAISE EXCEPTION '5 kein Link'; END IF;
    FOR x IN SELECT e FROM jsonb_array_elements(v -> 'portals') e WHERE e ->> 'status' = 'ready' LOOP
        IF x ->> 'url' ~* '(GEHEIM|50000000001|DEXTEST|S273A|Eigent|SN-)' THEN RAISE EXCEPTION '5 personenbezogene Daten im Link: %', x ->> 'url'; END IF;
        IF x ->> 'url' !~ '10115' OR x ->> 'url' !~ '3500' THEN RAISE EXCEPTION '5 PLZ/Verbrauch fehlen: %', x ->> 'url'; END IF;
    END LOOP;
    IF EXISTS (SELECT 1 FROM tariff_checks_immo t WHERE t.contract_id = (s ->> 'contract_id')::integer AND t.portal_url ~* '(GEHEIM|50000000001|DEXTEST)') THEN RAISE EXCEPTION '5 gespeicherter Link'; END IF;
    RAISE NOTICE 'OK 273.5 Portal-Link im Tarifcheck enthält nur PLZ (10115) und Verbrauch (3500), keine personenbezogenen Daten';

    -- 6. Veraltete Referenz: 2028-01-20 liegt über 400 Tage nach der Prüfung (2026-12-08) -> Hinweis reference_stale, Referenz wird dennoch genutzt
    v := immo_tariff_check((s ->> 'contract_id')::integer, DATE '2028-01-20', '{"persist":false,"quantity":3500,"unit":"kwh"}'::jsonb);
    IF NOT (v #>> '{reference,is_stale}')::boolean OR NOT EXISTS (SELECT 1 FROM jsonb_array_elements(v -> 'flags') f WHERE f ->> 'code' = 'reference_stale') THEN RAISE EXCEPTION '6 stale: % %', v -> 'reference', v -> 'flags'; END IF;
    v := immo_tariff_check((s ->> 'contract_id')::integer, DATE '2026-12-09', '{"persist":false}'::jsonb);
    IF (v #>> '{reference,is_stale}')::boolean THEN RAISE EXCEPTION '6 frisch gilt als veraltet'; END IF;
    RAISE NOTICE 'OK 273.6 Veraltete Referenz (über 400 Tage) gibt Hinweis, frische nicht';

    -- 7. Keine Referenz für den Stichtag (vor allen Referenzpreisen): Ampel grau, Urteil no_reference, kein Rechenfehler
    v := immo_tariff_check((s ->> 'contract_id')::integer, DATE '2025-01-15', '{"persist":false,"quantity":3500,"unit":"kwh"}'::jsonb);
    IF v ->> 'verdict_code' <> 'no_reference' OR v ->> 'ampel' <> 'grey' OR NOT EXISTS (SELECT 1 FROM jsonb_array_elements(v -> 'flags') f WHERE f ->> 'code' = 'reference_missing') THEN RAISE EXCEPTION '7: % % %', v ->> 'verdict_code', v ->> 'ampel', v -> 'flags'; END IF;
    RAISE NOTICE 'OK 273.7 Ohne Referenzpreis: keine Bewertung, Ampel grau';

    -- 8. Segment: Gewerbe vergleicht gegen commercial, bei fehlender Referenz dort kein Rechenfehler; Bestandskundenwert wird ausgewiesen
    v := immo_tariff_check((s ->> 'contract_id')::integer, DATE '2026-12-09', '{"persist":false,"segment_code":"existing_customer"}'::jsonb);
    IF (v #>> '{reference,value}')::numeric <> 0.3762 THEN RAISE EXCEPTION '8 Bestandskunde: %', v -> 'reference'; END IF;
    RAISE NOTICE 'OK 273.8 Segmentwahl: Bestandskundenreferenz 0,3762';
    RAISE NOTICE 'OK 273 Portale und Referenz';
END $$;
ROLLBACK;
