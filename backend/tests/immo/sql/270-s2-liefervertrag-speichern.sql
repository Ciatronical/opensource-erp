-- 270-s2-liefervertrag-speichern.sql: Liefervertrag speichern und lesen (Tarifart inkl. Grund- und Ersatzversorgung, MaLo/MeLo, Laufzeit, Kündigungsfrist, Preisgarantie,
-- Abschlag), Preisstände mit Gültigkeit, Wiederholbarkeit, Eingabefehler ohne Rohfehler, Messstellen-Konflikt, Liste. Frei erfundene Daten (Musterstrasse 1).
\set VERBOSITY terse
BEGIN;
CREATE FUNCTION pg_temp.s2_site(p_tag text, p_medium text, p_unit text, p_zip text) RETURNS jsonb LANGUAGE plpgsql AS $f$
DECLARE v_p integer; v_o integer; v_b integer; v_mp integer;
BEGIN
    INSERT INTO parties_immo (party_type_code) VALUES ('natural_person') RETURNING id INTO v_p;
    INSERT INTO party_names_immo (party_id, name, valid_from) VALUES (v_p, 'Eigentümer ' || p_tag, DATE '2020-01-01');
    INSERT INTO owners_immo (party_id, code, short_name, management_type_code, valid_from) VALUES (v_p, p_tag, 'Eigentümer ' || p_tag, 'own', DATE '2020-01-01') RETURNING id INTO v_o;
    INSERT INTO buildings_immo (name, building_type_code, street, zipcode, city, valid_from) VALUES ('Haus ' || p_tag, 'apartment_building', 'Musterstrasse 1', p_zip, 'Beispielstadt', DATE '2000-01-01') RETURNING id INTO v_b;
    INSERT INTO meter_points_immo (name, medium_code, unit_code, building_id, valid_from) VALUES ('Zähler ' || p_tag, p_medium, p_unit, v_b, DATE '2000-01-01') RETURNING id INTO v_mp;
    RETURN jsonb_build_object('owner_id', v_o, 'building_id', v_b, 'point_id', v_mp, 'party_id', v_p);
END $f$;
DO $$
DECLARE
    s jsonb := pg_temp.s2_site('S270', 'electricity', 'kwh', '10115'); v_o integer := (s ->> 'owner_id')::integer; v_mp integer := (s ->> 'point_id')::integer;
    v jsonb; v_c integer; r jsonb; v_n integer; v_ok boolean;
BEGIN
    -- 1. Neuer Sondervertrag mit Laufzeit, Frist, Preisgarantie, Abschlag, MaLo/MeLo, Messstelle und zwei Preisständen
    v := immo_supply_contract_save(jsonb_build_object('owner_id', v_o, 'medium_code', 'electricity', 'valid_from', '2025-01-01', 'title', 'Strom Haus S270', 'tariff_type_code', 'special_contract',
        'tariff_name', 'Strom Fix 12', 'supplier_party_id', (s ->> 'party_id')::integer, 'term_type_code', 'auto_renew', 'min_term_until', '2025-12-31', 'renewal_months', 12, 'notice_months', 1, 'notice_days', 0,
        'price_guarantee_until', '2025-12-31', 'malo_id', '500 0000 0000', 'melo_id', 'dextest00000000000000000000000001', 'supply_zipcode', '10115',
        'prepayment_amount', 100, 'prepayment_interval_code', 'monthly', 'prepayment_day', 15, 'expected_quantity', 3000, 'expected_unit_code', 'kwh',
        'points', jsonb_build_array(jsonb_build_object('meter_point_id', v_mp, 'valid_from', '2025-01-01')),
        'prices', jsonb_build_array(jsonb_build_object('price_kind_code', 'work_price', 'amount', 0.34, 'unit_code', 'kwh', 'valid_from', '2025-01-01', 'source_code', 'contract'),
                                    jsonb_build_object('price_kind_code', 'base_price', 'amount', 10, 'per_interval_code', 'monthly', 'valid_from', '2025-01-01'))));
    v_c := (v ->> 'contract_id')::integer;
    IF NOT (v ->> 'created')::boolean OR jsonb_array_length(v -> 'prices') <> 2 OR jsonb_array_length(v -> 'point_ids') <> 1 THEN RAISE EXCEPTION 'Anlegen: %', v; END IF;
    v := immo_supply_contract_get(v_c, DATE '2025-06-01');
    IF v #>> '{contract,tariff_type_code}' <> 'special_contract' OR v #>> '{contract,malo_id}' <> '50000000000' OR v #>> '{contract,melo_id}' <> 'DEXTEST00000000000000000000000001'
       OR (v #>> '{contract,notice_months}')::integer <> 1 OR v #>> '{contract,price_guarantee_until}' <> '2025-12-31' OR (v #>> '{contract,prepayment_amount}')::numeric <> 100
       OR v #>> '{contract,supplier_name}' <> 'Eigentümer S270' OR jsonb_array_length(v -> 'current_prices') <> 2 OR jsonb_array_length(v -> 'points') <> 1 THEN RAISE EXCEPTION 'Lesen: %', v; END IF;
    RAISE NOTICE 'OK 270.1 Liefervertrag mit Laufzeit, Frist, Preisgarantie, Abschlag und MaLo/MeLo gespeichert und gelesen';

    -- 2. Wiederholung ohne Doppelungen (gleiche Preisstände, gleiche Messstelle)
    v := immo_supply_contract_save(jsonb_build_object('contract_id', v_c, 'points', jsonb_build_array(jsonb_build_object('meter_point_id', v_mp, 'valid_from', '2025-01-01')),
        'prices', jsonb_build_array(jsonb_build_object('price_kind_code', 'work_price', 'amount', 0.34, 'unit_code', 'kwh', 'valid_from', '2025-01-01'),
                                    jsonb_build_object('price_kind_code', 'base_price', 'amount', 10, 'per_interval_code', 'monthly', 'valid_from', '2025-01-01'))));
    IF (SELECT count(*) FROM supply_prices_immo WHERE contract_id = v_c) <> 2 OR (SELECT count(*) FROM supply_contract_points_immo WHERE contract_id = v_c) <> 1 OR (v ->> 'created')::boolean THEN RAISE EXCEPTION 'Wiederholung doppelt: %', v; END IF;
    -- nur genannte Felder ändern sich
    v := immo_supply_contract_save(jsonb_build_object('contract_id', v_c, 'tariff_name', 'Strom Fix 24'));
    IF (SELECT tariff_name FROM supply_contracts_immo WHERE contract_id = v_c) <> 'Strom Fix 24' OR (SELECT prepayment_amount FROM supply_contracts_immo WHERE contract_id = v_c) <> 100 THEN RAISE EXCEPTION 'Teiländerung'; END IF;
    RAISE NOTICE 'OK 270.2 Wiederholung ohne Doppelungen, Teiländerung berührt nur genannte Felder';

    -- 3. Preisanpassung: neuer Arbeitspreis ab 2026-01-01 beendet den alten am Tag davor; am Stichtag gilt der jeweils gültige Stand
    PERFORM immo_supply_price_save(v_c, jsonb_build_object('price_kind_code', 'work_price', 'amount', 0.38, 'unit_code', 'kwh', 'valid_from', '2026-01-01', 'source_code', 'contract', 'note', 'Preisanpassungsschreiben'));
    IF (SELECT valid_to FROM supply_prices_immo WHERE contract_id = v_c AND price_kind_code = 'work_price' AND valid_from = DATE '2025-01-01') <> DATE '2025-12-31' THEN RAISE EXCEPTION 'alter Preis nicht beendet'; END IF;
    IF (SELECT amount FROM jsonb_to_recordset(immo_tariff_prices(v_c, DATE '2025-06-01')) x(price_kind_code text, amount numeric) WHERE price_kind_code = 'work_price') <> 0.34
       OR (SELECT amount FROM jsonb_to_recordset(immo_tariff_prices(v_c, DATE '2026-06-01')) x(price_kind_code text, amount numeric) WHERE price_kind_code = 'work_price') <> 0.38 THEN RAISE EXCEPTION 'Preis zum Stichtag'; END IF;
    -- gleicher Beginn: Aktualisierung statt Dublette
    PERFORM immo_supply_price_save(v_c, jsonb_build_object('price_kind_code', 'work_price', 'amount', 0.39, 'unit_code', 'kwh', 'valid_from', '2026-01-01'));
    IF (SELECT count(*) FROM supply_prices_immo WHERE contract_id = v_c AND price_kind_code = 'work_price') <> 2 OR (SELECT amount FROM supply_prices_immo WHERE contract_id = v_c AND valid_from = DATE '2026-01-01') <> 0.39 THEN RAISE EXCEPTION 'Preisstand doppelt'; END IF;
    RAISE NOTICE 'OK 270.3 Preisstände mit Gültigkeit: früherer Stand endet am Tag vor dem neuen, Wiederholung aktualisiert';

    -- 4. Eingabefehler ergeben IMMO_PARAM bzw. IMMO_CONFLICT, nie einen Rohfehler
    FOR r IN SELECT x FROM jsonb_array_elements(jsonb_build_array(
        jsonb_build_object('contract_id', v_c, 'tariff_type_code', 'gibt_es_nicht'),
        jsonb_build_object('contract_id', v_c, 'malo_id', '123'),
        jsonb_build_object('contract_id', v_c, 'melo_id', 'XX1'),
        jsonb_build_object('contract_id', v_c, 'supply_zipcode', '1011'),
        jsonb_build_object('contract_id', v_c, 'notice_months', 'abc'),
        jsonb_build_object('contract_id', v_c, 'notice_months', 999),
        jsonb_build_object('contract_id', v_c, 'valid_from', 'kein-datum'),
        jsonb_build_object('contract_id', v_c, 'valid_to', '2020-01-01'),
        jsonb_build_object('contract_id', v_c, 'prepayment_amount', -5),
        jsonb_build_object('contract_id', v_c, 'prepayment_interval_code', 'nie'),
        jsonb_build_object('contract_id', v_c, 'supplier_party_id', 99999999),
        jsonb_build_object('contract_id', v_c, 'medium_code', 'gas'),
        jsonb_build_object('contract_id', v_c, 'prices', 'text'),
        jsonb_build_object('contract_id', v_c, 'prices', jsonb_build_array(5)),
        jsonb_build_object('contract_id', v_c, 'prices', jsonb_build_array(jsonb_build_object('price_kind_code', 'work_price', 'amount', 'viel', 'valid_from', '2026-01-01'))),
        jsonb_build_object('contract_id', v_c, 'prices', jsonb_build_array(jsonb_build_object('price_kind_code', 'work_price', 'amount', -1, 'valid_from', '2026-01-01'))),
        jsonb_build_object('contract_id', v_c, 'prices', jsonb_build_array(jsonb_build_object('price_kind_code', 'work_price', 'amount', 1, 'valid_from', '2026-01-01', 'valid_to', '2025-01-01'))),
        jsonb_build_object('contract_id', v_c, 'prices', jsonb_build_array(jsonb_build_object('price_kind_code', 'work_price', 'amount', 1, 'valid_from', '2026-01-01', 'is_gross', false))),
        jsonb_build_object('contract_id', v_c, 'prices', jsonb_build_array(jsonb_build_object('price_kind_code', 'base_price', 'amount', 1, 'valid_from', '2026-02-01'))),
        jsonb_build_object('contract_id', v_c, 'prices', jsonb_build_array(jsonb_build_object('price_kind_code', 'work_price', 'amount', 1, 'valid_from', '2026-01-01', 'currency', 'USD'))),
        jsonb_build_object('contract_id', v_c, 'points', jsonb_build_array(jsonb_build_object('meter_point_id', 99999999))),
        jsonb_build_object('contract_id', v_c, 'points', 'x'),
        jsonb_build_object('owner_id', v_o, 'medium_code', 'electricity'),
        jsonb_build_object('owner_id', 99999999, 'medium_code', 'electricity', 'valid_from', '2025-01-01'),
        jsonb_build_object('owner_id', v_o, 'medium_code', 'nichts', 'valid_from', '2025-01-01'),
        jsonb_build_object('contract_id', 99999999))) x LOOP
        v_ok := false;
        BEGIN
            PERFORM immo_supply_contract_save(r);
        EXCEPTION WHEN OTHERS THEN
            IF SQLERRM NOT LIKE 'IMMO\_%' ESCAPE '\' THEN RAISE EXCEPTION 'Rohfehler % bei %', SQLERRM, r; END IF;
            v_ok := true;
        END;
        IF NOT v_ok THEN RAISE EXCEPTION 'Fehlerhafte Eingabe wurde angenommen: %', r; END IF;
    END LOOP;
    RAISE NOTICE 'OK 270.4 Fehlerhafte Eingaben ergeben IMMO_*-Fehler ohne Rohfehler';

    -- 5. Dieselbe Messstelle im selben Zeitraum bei einem zweiten laufenden Vertrag: Konflikt
    BEGIN
        PERFORM immo_supply_contract_save(jsonb_build_object('owner_id', v_o, 'medium_code', 'electricity', 'valid_from', '2025-06-01', 'points', jsonb_build_array(jsonb_build_object('meter_point_id', v_mp, 'valid_from', '2025-06-01'))));
        RAISE EXCEPTION 'Doppelversorgung wurde angenommen';
    EXCEPTION WHEN OTHERS THEN IF SQLERRM NOT LIKE 'IMMO_CONFLICT%' THEN RAISE; END IF; END;
    -- Messstelle mit falschem Medium
    BEGIN
        PERFORM immo_supply_contract_save(jsonb_build_object('owner_id', v_o, 'medium_code', 'gas', 'valid_from', '2025-06-01', 'points', jsonb_build_array(jsonb_build_object('meter_point_id', v_mp))));
        RAISE EXCEPTION 'falsches Medium wurde angenommen';
    EXCEPTION WHEN OTHERS THEN IF SQLERRM NOT LIKE 'IMMO_PARAM%' THEN RAISE; END IF; END;
    RAISE NOTICE 'OK 270.5 Doppelversorgung einer Messstelle und falsches Medium werden abgelehnt';

    -- 6. Grund- und Ersatzversorgung sind Tarifarten; Liste mit Auswahl
    v := immo_supply_contract_save(jsonb_build_object('owner_id', v_o, 'medium_code', 'gas', 'valid_from', '2026-03-01', 'tariff_type_code', 'ersatz_supply', 'tariff_name', 'Ersatzversorgung Gas'));
    v := immo_supply_contracts_list(jsonb_build_object('owner_id', v_o));
    IF jsonb_array_length(v -> 'contracts') <> 2 THEN RAISE EXCEPTION 'Liste: %', v; END IF;
    v := immo_supply_contracts_list(jsonb_build_object('owner_id', v_o, 'medium_code', 'gas'));
    IF jsonb_array_length(v -> 'contracts') <> 1 OR v #>> '{contracts,0,tariff_type_code}' <> 'ersatz_supply' THEN RAISE EXCEPTION 'Liste Gas: %', v; END IF;
    v := immo_supply_contracts_list(jsonb_build_object('building_id', (s ->> 'building_id')::integer));
    IF jsonb_array_length(v -> 'contracts') <> 1 THEN RAISE EXCEPTION 'Liste Haus: %', v; END IF;
    RAISE NOTICE 'OK 270.6 Grund- und Ersatzversorgung als Tarifart, Liste nach Eigentümer, Medium und Haus';
    RAISE NOTICE 'OK 270 Liefervertrag speichern, Preisstände, Eingabefehler';
END $$;
ROLLBACK;
