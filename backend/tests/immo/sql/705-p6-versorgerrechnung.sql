-- 705-p6-versorgerrechnung.sql: Paket 6, Versorgerrechnung (3200 kWh + Grundpreis, 01.11.-31.10.) -> Kostenbeleg-, Ablesungs- und Preisstand-Vorschläge; Übernahme; Unklares wird gefragt
\set VERBOSITY terse
BEGIN;
DO $$
DECLARE
    v_p integer; v_o integer; v_b integer; v_k integer; v_mp integer; v_dev integer; v_reg integer; v_dok integer; v_dok2 integer; v jsonb; v_x bigint;
    v_pr_arbeit integer; v_n integer; v_data jsonb; r record; v_ci bigint; v_price_new integer;
BEGIN
    PERFORM set_config('oserp.employee_id', '1119', true);
    INSERT INTO parties_immo (party_type_code) VALUES ('company') RETURNING id INTO v_p;
    INSERT INTO party_names_immo (party_id, name, valid_from) VALUES (v_p, 'Eigentümer Versorger (Test P6)', DATE '2020-01-01');
    INSERT INTO owners_immo (party_id, code, short_name, management_type_code, valid_from) VALUES (v_p, 'P6-EV', 'Eigentümer EV', 'own', DATE '2020-01-01') RETURNING id INTO v_o;
    INSERT INTO buildings_immo (name, building_type_code, street, zipcode, city, valid_from) VALUES ('Haus Versorger', 'apartment_building', 'Lindenweg 5', '15344', 'Strausberg', DATE '2000-01-01') RETURNING id INTO v_b;
    INSERT INTO contracts_immo (contract_type_code, title, owner_id, status_code, valid_from) VALUES ('utility_supply', 'Stromliefervertrag P6', v_o, 'active', DATE '2025-01-01') RETURNING id INTO v_k;
    INSERT INTO supply_contracts_immo (contract_id, medium_code, tariff_type_code, customer_no, contract_account) VALUES (v_k, 'electricity', 'special_contract', 'K-4711', 'VK-99');
    INSERT INTO meter_points_immo (name, medium_code, meter_class_code, point_kind_code, measure_mode_code, unit_code, building_id, cost_type_code, valid_from)
        VALUES ('Strom Haus', 'electricity', 'electricity_main', 'physical', 'cumulative', 'kwh', v_b, 'lighting_common', DATE '2000-01-01') RETURNING id INTO v_mp;
    INSERT INTO meter_devices_immo (meter_point_id, serial_no, valid_from) VALUES (v_mp, '1ESM0123456789', DATE '2020-01-01') RETURNING id INTO v_dev;
    INSERT INTO meter_registers_immo (device_id, register_type_code, unit_code, valid_from) VALUES (v_dev, 'total', 'kwh', DATE '2020-01-01') RETURNING id INTO v_reg;
    INSERT INTO supply_contract_points_immo (contract_id, meter_point_id, valid_from) VALUES (v_k, v_mp, DATE '2025-01-01');
    INSERT INTO supply_prices_immo (contract_id, price_kind_code, amount, valid_from, unit_code, is_gross, source_code) VALUES (v_k, 'work_price', 0.29, DATE '2025-01-01', 'kwh', false, 'manual') RETURNING id INTO v_pr_arbeit;

    v_dok := (immo_document_register(jsonb_build_object('file_hash', repeat('f1', 32), 'title', 'Stromrechnung 2025/26', 'document_type_code', 'utility_invoice', 'owner_id', v_o))->>'document_id')::integer;
    v_data := jsonb_build_object('vendor', jsonb_build_object('name', 'Stadtwerke Muster'), 'customer_no', 'K-4711', 'meter_number', '1ESM0123456789',
        'invoice', jsonb_build_object('number', 'R-2026-0815', 'date', '2026-11-12', 'service_from', '2025-11-01', 'service_to', '2026-10-31'),
        'amounts', jsonb_build_object('net', 1264.00, 'tax', 240.16, 'gross', 1504.16, 'tax_rate', 19),
        'positions', jsonb_build_array(
            jsonb_build_object('description', 'Arbeitspreis', 'quantity', 3200, 'unit', 'kWh', 'unit_price', 0.3200, 'net_amount', 1024.00, 'tax_rate', 19),
            jsonb_build_object('description', 'Grundpreis', 'quantity', 12, 'unit', 'MON', 'unit_price', 20.00, 'net_amount', 240.00, 'tax_rate', 19)),
        'readings', jsonb_build_array(jsonb_build_object('register_code', 'total', 'start_value', 10000, 'start_date', '2025-11-01', 'end_value', 13200, 'end_date', '2026-10-31', 'unit', 'kWh')));

    -- 1. Vorschläge: Kostenbeleg mit Menge, Ablesungen, Preisstände; Zuordnung über Kundennummer und Zählernummer
    v := immo_einvoice_propose(v_dok, v_data);
    IF NOT (v ->> 'ok')::boolean THEN RAISE EXCEPTION 'Vorschlag: %', v; END IF;
    v := COALESCE(v -> 'data', v);
    v_x := (v ->> 'extraction_id')::bigint;
    IF (v ->> 'supply_contract_id')::integer <> v_k OR (v ->> 'meter_point_id')::integer <> v_mp OR (v ->> 'building_id')::integer <> v_b THEN RAISE EXCEPTION 'Zuordnung: %', v; END IF;
    IF (v ->> 'prices')::int <> 2 OR (v ->> 'readings')::int <> 2 OR (v ->> 'quantity')::numeric <> 3200 OR v ->> 'quantity_unit_code' <> 'kwh' THEN RAISE EXCEPTION 'Umfang: %', v; END IF;
    IF jsonb_array_length(v -> 'issues') <> 0 THEN RAISE EXCEPTION 'Unerwartete Auffälligkeiten: %', v -> 'issues'; END IF;
    IF NOT EXISTS (SELECT 1 FROM ai_extraction_proposals_immo WHERE extraction_id = v_x AND target_table = 'cost_items_immo' AND write_mode_code = 'insert') THEN RAISE EXCEPTION 'Kostenbeleg-Vorschlag fehlt'; END IF;
    SELECT count(*) INTO v_n FROM ai_extraction_proposals_immo WHERE extraction_id = v_x AND target_table = 'supply_prices_immo';
    IF v_n <> 2 THEN RAISE EXCEPTION 'Preisstand-Vorschläge: %', v_n; END IF;
    IF NOT EXISTS (SELECT 1 FROM ai_extraction_proposals_immo WHERE extraction_id = v_x AND label LIKE 'Arbeitspreis%' AND write_mode_code = 'new_period' AND existing_id = v_pr_arbeit) THEN RAISE EXCEPTION 'Arbeitspreis muss neue Periode sein'; END IF;
    IF NOT EXISTS (SELECT 1 FROM ai_extraction_proposals_immo WHERE extraction_id = v_x AND label LIKE 'Grundpreis%' AND write_mode_code = 'insert') THEN RAISE EXCEPTION 'Grundpreis muss neu sein'; END IF;
    SELECT count(*) INTO v_n FROM reading_proposal_values_immo pv JOIN reading_proposals_immo rp ON rp.id = pv.proposal_id WHERE rp.ai_extraction_id = v_x AND pv.matched_register_id = v_reg;
    IF v_n <> 2 THEN RAISE EXCEPTION 'Ablesungsvorschläge: %', v_n; END IF;
    -- die Fachtabellen sind noch unberührt
    IF EXISTS (SELECT 1 FROM cost_items_immo WHERE building_id = v_b) OR (SELECT count(*) FROM supply_prices_immo WHERE contract_id = v_k) <> 1 OR EXISTS (SELECT 1 FROM meter_readings_immo WHERE register_id = v_reg) THEN
        RAISE EXCEPTION 'Fachdaten vor der Bestätigung verändert';
    END IF;
    RAISE NOTICE 'OK 705.1 Versorgerrechnung: Kostenbeleg, Ablesungen und Preisstand-Vorschläge, Fachdaten unberührt';

    -- 2. Übernahme: Kostenbeleg und Preise
    SELECT jsonb_agg(jsonb_build_object('field_id', f.id, 'decision', 'accepted')) INTO v FROM ai_extraction_fields_immo f
     WHERE f.extraction_id = v_x AND f.proposal_id IN (SELECT id FROM ai_extraction_proposals_immo WHERE extraction_id = v_x AND target_table IN ('cost_items_immo', 'supply_prices_immo'))
       AND NOT COALESCE((f.flags ->> 'fixed')::boolean, false);
    v := immo_extraction_apply(v_x, v);
    v := COALESCE(v -> 'data', v);
    IF jsonb_array_length(v -> 'failed') <> 0 THEN RAISE EXCEPTION 'Übernahme fehlgeschlagen: %', v; END IF;
    SELECT * INTO r FROM cost_items_immo WHERE building_id = v_b ORDER BY id DESC LIMIT 1;
    IF NOT FOUND OR r.period_from <> DATE '2025-11-01' OR r.period_to <> DATE '2026-10-31' OR r.amount_net <> 1264.00 OR r.quantity <> 3200 OR r.supply_contract_id <> v_k OR r.document_id <> v_dok THEN RAISE EXCEPTION 'Kostenbeleg: %', to_jsonb(r); END IF;
    IF r.cost_type_code IS NULL THEN RAISE EXCEPTION 'Kostenart fehlt'; END IF;
    IF NOT EXISTS (SELECT 1 FROM value_sources_immo WHERE target_table = 'cost_items_immo' AND target_id = r.id AND target_column = 'amount_net' AND source_code = 'ai_confirmed') THEN RAISE EXCEPTION 'Herkunft Kostenbeleg fehlt'; END IF;
    SELECT id INTO v_price_new FROM supply_prices_immo WHERE contract_id = v_k AND price_kind_code = 'work_price' AND valid_from = DATE '2025-11-01';
    IF v_price_new IS NULL OR (SELECT amount FROM supply_prices_immo WHERE id = v_price_new) <> 0.32 THEN RAISE EXCEPTION 'Neuer Arbeitspreis fehlt'; END IF;
    IF (SELECT valid_to FROM supply_prices_immo WHERE id = v_pr_arbeit) <> DATE '2025-10-31' THEN RAISE EXCEPTION 'Alter Arbeitspreis nicht abgeschlossen'; END IF;
    IF NOT EXISTS (SELECT 1 FROM supply_prices_immo WHERE contract_id = v_k AND price_kind_code = 'base_price' AND amount = 20 AND valid_from = DATE '2025-11-01') THEN RAISE EXCEPTION 'Grundpreis fehlt'; END IF;
    RAISE NOTICE 'OK 705.2 Übernahme: Kostenbeleg, neue Preisperiode (alter Stand geschlossen), Grundpreis, mit Herkunft';

    -- 3. Unklare Zuordnung wird gefragt, nicht angenommen
    v_dok2 := (immo_document_register(jsonb_build_object('file_hash', repeat('f2', 32), 'title', 'Unbekannte Rechnung', 'document_type_code', 'utility_invoice', 'owner_id', v_o))->>'document_id')::integer;
    v := immo_einvoice_propose(v_dok2, jsonb_build_object('vendor', jsonb_build_object('name', 'Fremd'), 'customer_no', 'K-0000',
        'invoice', jsonb_build_object('number', 'X-1', 'service_from', '2025-11-01', 'service_to', '2026-10-31'), 'amounts', jsonb_build_object('net', 100, 'gross', 119)));
    v := COALESCE(v -> 'data', v);
    IF jsonb_array_length(v -> 'issues') = 0 OR jsonb_array_length(v -> 'clarifications') = 0 OR v ->> 'supply_contract_id' IS NOT NULL THEN RAISE EXCEPTION 'Klärung statt Annahme: %', v; END IF;
    IF NOT EXISTS (SELECT 1 FROM clarifications_immo WHERE id = (v -> 'clarifications' ->> 0)::bigint AND status_code = 'open') THEN RAISE EXCEPTION 'Klärungspunkt fehlt'; END IF;
    RAISE NOTICE 'OK 705.3 Unklare Zuordnung wird ein Klärungspunkt';

    -- 4. Unplausible Rechnungsdaten werden abgelehnt
    BEGIN
        PERFORM immo_einvoice_propose(v_dok2, jsonb_build_object('invoice', jsonb_build_object('service_from', '2026-10-31', 'service_to', '2025-11-01'), 'amounts', jsonb_build_object('net', 1)));
        RAISE EXCEPTION 'Zeitraum rückwärts wurde angenommen';
    EXCEPTION WHEN OTHERS THEN
        IF SQLERRM NOT LIKE 'IMMO_PARAM%' THEN RAISE; END IF;
    END;
    RAISE NOTICE 'OK 705.4 Unplausibler Zeitraum abgelehnt';
END
$$;
ROLLBACK;
