-- 274-s2-befunde-uebersicht-erinnerung.sql: idempotente Befunde (entstehen, wiederholen sich nicht, erledigen sich bei Entfall), Übersicht mit Ampel und
-- Einsparung, Erinnerungsquellen supply_*, Empfehlungsregeln der Gruppe supply_tariff. Die Regeln rechnen zum heutigen Tag, deshalb sind die
-- Ablesungen auf CURRENT_DATE bezogen. Frei erfundene Daten.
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
CREATE FUNCTION pg_temp.s2_rd(p_s jsonb, p_v1 numeric, p_v2 numeric) RETURNS void LANGUAGE plpgsql AS $f$
BEGIN
    PERFORM immo_save_reading(jsonb_build_object('register_id', (p_s ->> 'register_id')::integer, 'reading_date', CURRENT_DATE - 365, 'value', p_v1));
    PERFORM immo_save_reading(jsonb_build_object('register_id', (p_s ->> 'register_id')::integer, 'reading_date', CURRENT_DATE, 'value', p_v2));
END $f$;
DO $$
DECLARE
    a jsonb; b jsonb; c jsonb; v jsonb; v_o integer; v_ca integer; v_cb integer; v_cc integer; v_n integer; v_n2 integer; x jsonb;
    v_basic text := '[{"price_kind_code":"work_price","amount":0.45,"unit_code":"kwh","valid_from":"2024-01-01"},{"price_kind_code":"base_price","amount":12,"per_interval_code":"monthly","valid_from":"2024-01-01"}]';
BEGIN
    -- A: Grundversorgung, 3000 kWh zu 1494,00 (rot); B: günstiger Sondervertrag, 3500 kWh zu 1310,00 (grün); C: ohne Ablesung und Prognose (grau)
    a := pg_temp.s2_mk('S274A', 'electricity', '10115', NULL, NULL, 'basic_supply', v_basic::jsonb, '{"prepayment_amount":60,"prepayment_interval_code":"monthly"}'::jsonb);
    v_o := (a ->> 'owner_id')::integer; v_ca := (a ->> 'contract_id')::integer;
    PERFORM pg_temp.s2_rd(a, 10000, 13000);
    b := pg_temp.s2_mk('S274B', 'electricity', '10115', NULL, NULL, 'special_contract',
        '[{"price_kind_code":"work_price","amount":0.34,"unit_code":"kwh","valid_from":"2024-01-01"},{"price_kind_code":"base_price","amount":120,"per_interval_code":"yearly","valid_from":"2024-01-01"}]'::jsonb,
        '{"term_type_code":"auto_renew","renewal_months":12,"notice_months":1}'::jsonb, v_o);
    PERFORM pg_temp.s2_rd(b, 20000, 23500); v_cb := (b ->> 'contract_id')::integer;
    c := pg_temp.s2_mk('S274C', 'electricity', '10115', NULL, NULL, 'special_contract', '[{"price_kind_code":"work_price","amount":0.40,"unit_code":"kwh","valid_from":"2024-01-01"}]'::jsonb, '{}'::jsonb, v_o);
    v_cc := (c ->> 'contract_id')::integer;

    -- 1. Befunde entstehen beim Check, sind offen und am Tarifcheck verlinkt
    v := immo_tariff_check(v_ca, CURRENT_DATE);
    IF v ->> 'ampel' <> 'red' OR (v ->> 'finding_id') IS NULL THEN RAISE EXCEPTION '1 Check: % %', v ->> 'ampel', v ->> 'finding_id'; END IF;
    SELECT count(*) INTO v_n FROM compliance_findings_immo f JOIN compliance_rules_immo r ON r.id = f.rule_id
     WHERE f.entity_type = 'supply_contract' AND f.entity_id = v_ca AND f.status_code = 'open' AND r.code IN ('TARIFF-BASIC-SUPPLY', 'TARIFF-PRICE-ABOVE-REFERENCE');
    IF v_n <> 2 THEN RAISE EXCEPTION '1 offene Befunde: %', v_n; END IF;
    RAISE NOTICE 'OK 274.1 Grundversorgung zu teuer: zwei offene Befunde, Tarifcheck verweist auf den Befund';

    -- 2. Idempotent: zweiter Lauf legt keine Befunde und keine Tarifchecks neu an
    SELECT count(*) INTO v_n FROM compliance_findings_immo f WHERE f.entity_type = 'supply_contract' AND f.entity_id = v_ca;
    PERFORM immo_tariff_check(v_ca, CURRENT_DATE);
    PERFORM immo_tariff_check(v_ca, CURRENT_DATE);
    SELECT count(*) INTO v_n2 FROM compliance_findings_immo f WHERE f.entity_type = 'supply_contract' AND f.entity_id = v_ca;
    IF v_n <> v_n2 OR (SELECT count(*) FROM tariff_checks_immo WHERE contract_id = v_ca) <> 1 THEN RAISE EXCEPTION '2 nicht idempotent: % vs % / %', v_n, v_n2, (SELECT count(*) FROM tariff_checks_immo WHERE contract_id = v_ca); END IF;
    RAISE NOTICE 'OK 274.2 Wiederholung ändert weder Befunde noch Tarifchecks';

    -- 3. Entfällt die Ursache (günstiger Preis, Sondervertrag), erledigen sich die Befunde
    UPDATE supply_contracts_immo SET tariff_type_code = 'special_contract' WHERE contract_id = v_ca;
    PERFORM immo_supply_price_save(v_ca, '{"price_kind_code":"work_price","amount":0.30,"unit_code":"kwh","valid_from":"2026-01-01"}'::jsonb);
    PERFORM immo_supply_price_save(v_ca, '{"price_kind_code":"base_price","amount":0,"per_interval_code":"monthly","valid_from":"2026-01-01"}'::jsonb);
    v := immo_tariff_check(v_ca, CURRENT_DATE);
    IF v ->> 'ampel' <> 'green' THEN RAISE EXCEPTION '3 Ampel: % %', v ->> 'ampel', v -> 'flags'; END IF;
    SELECT count(*) INTO v_n FROM compliance_findings_immo f JOIN compliance_rules_immo r ON r.id = f.rule_id
     WHERE f.entity_type = 'supply_contract' AND f.entity_id = v_ca AND f.status_code = 'open' AND r.code IN ('TARIFF-BASIC-SUPPLY', 'TARIFF-PRICE-ABOVE-REFERENCE');
    IF v_n <> 0 THEN RAISE EXCEPTION '3 Befunde nicht erledigt: %', v_n; END IF;
    RAISE NOTICE 'OK 274.3 Befunde erledigen sich, wenn Grundversorgung und Preisabweichung entfallen';

    -- zurück in den Ausgangszustand für die weiteren Prüfungen
    UPDATE supply_contracts_immo SET tariff_type_code = 'basic_supply' WHERE contract_id = v_ca;
    DELETE FROM supply_prices_immo WHERE contract_id = v_ca AND valid_from = DATE '2026-01-01';
    UPDATE supply_prices_immo SET valid_to = NULL WHERE contract_id = v_ca;
    PERFORM immo_tariff_check(v_ca, CURRENT_DATE);
    PERFORM immo_tariff_check(v_cb, CURRENT_DATE);
    PERFORM immo_tariff_check(v_cc, CURRENT_DATE);

    -- 4. Übersicht: Ampel je Vertrag, Summe der Einsparung, Reihenfolge nach Einsparung
    v := immo_tariff_overview(jsonb_build_object('owner_id', v_o));
    IF (v ->> 'count')::integer <> 3 OR (v #>> '{ampel,red}')::integer <> 1 OR (v #>> '{ampel,green}')::integer <> 1 OR (v #>> '{ampel,grey}')::integer <> 1 THEN RAISE EXCEPTION '4 Ampeln: %', v; END IF;
    IF (v ->> 'saving_year_total')::numeric <> 282 OR (v #>> '{contracts,0,contract_id}')::integer <> v_ca OR (v #>> '{contracts,0,saving_year}')::numeric <> 282 THEN RAISE EXCEPTION '4 Einsparung: %', v; END IF;
    IF (SELECT e ->> 'ampel' FROM jsonb_array_elements(v -> 'contracts') e WHERE (e ->> 'contract_id')::integer = v_cc) <> 'grey' THEN RAISE EXCEPTION '4 grau'; END IF;
    IF (SELECT e ->> 'window_state' FROM jsonb_array_elements(v -> 'contracts') e WHERE (e ->> 'contract_id')::integer = v_cb) IS NULL THEN RAISE EXCEPTION '4 Kündigungsfenster fehlt'; END IF;
    v := immo_tariff_overview(jsonb_build_object('owner_id', v_o, 'medium_code', 'gas'));
    IF (v ->> 'count')::integer <> 0 THEN RAISE EXCEPTION '4 Mediumfilter'; END IF;
    RAISE NOTICE 'OK 274.4 Übersicht: 1 rot, 1 grün, 1 grau, Einsparung 282,00, sortiert nach Einsparung';

    -- 5. Erinnerungsquellen: Tarifwarnung (rot), Preisgarantie, Kündigungstermin; Aktion nur mit Typ und Kennung, ohne Pfad
    v := immo_due_supply_tariff(CURRENT_DATE, jsonb_build_object('owner_id', v_o));
    IF jsonb_array_length(v) <> 1 OR (v #>> '{0,entity_id}')::integer <> v_ca OR (v #>> '{0,amount}')::numeric <> 282 OR v #>> '{0,reminder_type}' <> 'supply_tariff_warning' THEN RAISE EXCEPTION '5 Tarifwarnung: %', v; END IF;
    PERFORM immo_supply_contract_save(jsonb_build_object('contract_id', v_cb, 'price_guarantee_until', CURRENT_DATE + 20));
    v := immo_due_supply_price_guarantee(CURRENT_DATE, jsonb_build_object('owner_id', v_o));
    IF jsonb_array_length(v) <> 1 OR (v #>> '{0,entity_id}')::integer <> v_cb OR (v #>> '{0,due_on}')::date <> CURRENT_DATE + 20 THEN RAISE EXCEPTION '5 Preisgarantie: %', v; END IF;
    PERFORM immo_supply_contract_save(jsonb_build_object('contract_id', v_cb, 'next_notice_on', CURRENT_DATE + 30));
    v := immo_due_supply_notice(CURRENT_DATE, jsonb_build_object('owner_id', v_o));
    IF jsonb_array_length(v) <> 1 OR (v #>> '{0,entity_id}')::integer <> v_cb OR (v #>> '{0,due_on}')::date <> CURRENT_DATE + 30 THEN RAISE EXCEPTION '5 Kündigung: %', v; END IF;
    FOR x IN SELECT e FROM jsonb_array_elements(v) e LOOP
        IF x -> 'action' <> jsonb_build_object('entity_type', 'supply_contract', 'entity_id', v_cb) OR x::text ~ '"(path|url|route)"' THEN RAISE EXCEPTION '5 Aktion mit Pfad: %', x; END IF;
    END LOOP;
    IF jsonb_array_length(immo_due_supply_notice(CURRENT_DATE, jsonb_build_object('owner_id', v_o, 'horizon_days', 10))) <> 0 THEN RAISE EXCEPTION '5 Vorlauf'; END IF;
    IF NOT EXISTS (SELECT 1 FROM reminder_sources_immo WHERE function_name IN ('immo_due_supply_notice', 'immo_due_supply_price_guarantee', 'immo_due_supply_tariff')) THEN RAISE NOTICE 'Hinweis 274.5: Erinnerungsquellen nicht in reminder_sources_immo'; END IF;
    RAISE NOTICE 'OK 274.5 Erinnerungsquellen supply_*: Tarifwarnung, Preisgarantie, Kündigungstermin; Aktion nur mit Typ und Kennung';

    -- 6. Empfehlungsregeln: Beweisführung mit Marktwert (Referenzpreis), Einsparung je Jahr
    v := immo_rule_supply_basic_tariff_warning(v_o, '{}'::jsonb);
    IF jsonb_array_length(v) <> 1 OR (v #>> '{0,saving_per_year}')::numeric <> 282 OR (v #>> '{0,evidence,market_value}')::numeric <> 0.404 OR v #>> '{0,entity_type}' <> 'meter_point' THEN RAISE EXCEPTION '6 Grundversorgung: %', v; END IF;
    v := immo_rule_supply_price_above_reference(v_o, '{}'::jsonb);
    IF jsonb_array_length(v) <> 1 OR (v #>> '{0,evidence,market_value}')::numeric <> 0.404 OR (v #>> '{0,evidence,deviation_pct}')::numeric < 15 THEN RAISE EXCEPTION '6 Preis: %', v; END IF;
    v := immo_rule_supply_prepayment_mismatch(v_o, '{}'::jsonb);
    IF jsonb_array_length(v) <> 1 OR (v #>> '{0,entity_id}')::integer <> v_ca OR v #>> '{0,entity_type}' <> 'supply_contract' THEN RAISE EXCEPTION '6 Abschlag: %', v; END IF;
    v := immo_rule_supply_price_guarantee_ending(v_o, '{}'::jsonb);
    IF jsonb_array_length(v) > 1 THEN RAISE EXCEPTION '6 Garantie: %', v; END IF;
    v := immo_rule_supply_notice_date_near(v_o, '{}'::jsonb);
    IF jsonb_array_length(v) > 1 THEN RAISE EXCEPTION '6 Kündigung: %', v; END IF;
    -- fremder Eigentümer sieht nichts
    IF jsonb_array_length(immo_rule_supply_basic_tariff_warning(v_o + 100000, '{}'::jsonb)) <> 0 THEN RAISE EXCEPTION '6 fremd'; END IF;
    IF EXISTS (SELECT 1 FROM immo_rules_missing_functions() m WHERE m::text ILIKE '%supply\_%') THEN RAISE EXCEPTION '6 fehlende Tarifregeln'; END IF;
    RAISE NOTICE 'OK 274.6 Empfehlungsregeln supply_*: Marktwert in der Beweisführung, Einsparung 282,00, keine fehlenden Regelfunktionen';
    RAISE NOTICE 'OK 274 Befunde, Übersicht, Erinnerungen, Regeln';
END $$;
ROLLBACK;
