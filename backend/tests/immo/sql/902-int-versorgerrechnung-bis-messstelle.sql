-- 902-int-versorgerrechnung-bis-messstelle.sql: Integration (b) Versorger-E-Rechnung (P6) -> Kostenbeleg und Ablesungen (P1) -> Verbrauch der Messstelle,
-- Belegliste der Messstelle. Die Abrechnung selbst (Paket 1 Schritt B) fehlt noch: geprüft wird, dass der Kostenbeleg samt Menge, Zeitraum und
-- Zuordnung zu Haus, Liefervertrag und Messstelle für sie bereitsteht. Frei erfundene Daten.
\set VERBOSITY terse
BEGIN;
DO $$
DECLARE
    v_p integer; v_o integer; v_b integer; v_k integer; v_mp integer; v_dev integer; v_reg integer; v_dok integer; v jsonb; v_x bigint; v_n integer; v_data jsonb; r record; v_ci record;
    v_val bigint; v_cons jsonb; v_docs jsonb;
BEGIN
    PERFORM set_config('oserp.employee_id', '1119', true);
    INSERT INTO parties_immo (party_type_code) VALUES ('company') RETURNING id INTO v_p;
    INSERT INTO party_names_immo (party_id, name, valid_from) VALUES (v_p, 'Beispiel Eigentümer Rechnung', DATE '2020-01-01');
    INSERT INTO owners_immo (party_id, code, short_name, management_type_code, valid_from) VALUES (v_p, 'INT-B', 'Eigentümer INT-B', 'own', DATE '2020-01-01') RETURNING id INTO v_o;
    INSERT INTO buildings_immo (name, building_type_code, street, zipcode, city, valid_from) VALUES ('Haus Versorger INT', 'apartment_building', 'Lindenweg 5', '00000', 'Beispielstadt', DATE '2000-01-01') RETURNING id INTO v_b;
    INSERT INTO contracts_immo (contract_type_code, title, owner_id, status_code, valid_from) VALUES ('utility_supply', 'Stromliefervertrag INT', v_o, 'active', DATE '2025-01-01') RETURNING id INTO v_k;
    INSERT INTO supply_contracts_immo (contract_id, medium_code, tariff_type_code, customer_no, contract_account) VALUES (v_k, 'electricity', 'special_contract', 'K-4712', 'VK-98');
    INSERT INTO meter_points_immo (name, medium_code, meter_class_code, point_kind_code, measure_mode_code, unit_code, building_id, cost_type_code, valid_from)
        VALUES ('Strom Haus INT', 'electricity', 'electricity_main', 'physical', 'cumulative', 'kwh', v_b, 'lighting_common', DATE '2000-01-01') RETURNING id INTO v_mp;
    INSERT INTO meter_devices_immo (meter_point_id, serial_no, valid_from) VALUES (v_mp, '1ESM0987654321', DATE '2020-01-01') RETURNING id INTO v_dev;
    INSERT INTO meter_registers_immo (device_id, register_type_code, unit_code, valid_from) VALUES (v_dev, 'total', 'kwh', DATE '2020-01-01') RETURNING id INTO v_reg;
    INSERT INTO supply_contract_points_immo (contract_id, meter_point_id, valid_from) VALUES (v_k, v_mp, DATE '2025-01-01');
    INSERT INTO supply_prices_immo (contract_id, price_kind_code, amount, valid_from, unit_code, is_gross, source_code) VALUES (v_k, 'work_price', 0.29, DATE '2025-01-01', 'kwh', false, 'manual');

    v_dok := (immo_document_register(jsonb_build_object('file_hash', repeat('c3', 32), 'title', 'Stromrechnung INT', 'document_type_code', 'utility_invoice', 'owner_id', v_o))->>'document_id')::integer;
    v_data := jsonb_build_object('vendor', jsonb_build_object('name', 'Stadtwerke Muster'), 'customer_no', 'K-4712', 'meter_number', '1ESM0987654321',
        'invoice', jsonb_build_object('number', 'R-2026-0900', 'date', '2026-11-12', 'service_from', '2025-11-01', 'service_to', '2026-10-31'),
        'amounts', jsonb_build_object('net', 1264.00, 'tax', 240.16, 'gross', 1504.16, 'tax_rate', 19),
        'positions', jsonb_build_array(
            jsonb_build_object('description', 'Arbeitspreis', 'quantity', 3200, 'unit', 'kWh', 'unit_price', 0.3200, 'net_amount', 1024.00, 'tax_rate', 19),
            jsonb_build_object('description', 'Grundpreis', 'quantity', 12, 'unit', 'MON', 'unit_price', 20.00, 'net_amount', 240.00, 'tax_rate', 19)),
        'readings', jsonb_build_array(jsonb_build_object('register_code', 'total', 'start_value', 10000, 'start_date', '2025-10-31', 'end_value', 13200, 'end_date', '2026-10-31', 'unit', 'kWh')));

    -- Vorschlag (P6) und Übernahme des Kostenbelegs
    v := immo_einvoice_propose(v_dok, v_data);
    v := COALESCE(v -> 'data', v);
    v_x := (v ->> 'extraction_id')::bigint;
    SELECT jsonb_agg(jsonb_build_object('field_id', f.id, 'decision', 'accepted')) INTO v FROM ai_extraction_fields_immo f
     WHERE f.extraction_id = v_x AND f.proposal_id IN (SELECT id FROM ai_extraction_proposals_immo WHERE extraction_id = v_x AND target_table IN ('cost_items_immo', 'supply_prices_immo'))
       AND NOT COALESCE((f.flags ->> 'fixed')::boolean, false);
    v := immo_extraction_apply(v_x, v);
    v := COALESCE(v -> 'data', v);
    SELECT * INTO v_ci FROM cost_items_immo WHERE building_id = v_b ORDER BY id DESC LIMIT 1;
    IF NOT FOUND OR v_ci.amount_net <> 1264.00 OR v_ci.quantity <> 3200 OR v_ci.period_from <> DATE '2025-11-01' OR v_ci.period_to <> DATE '2026-10-31' OR v_ci.document_id <> v_dok THEN
        RAISE EXCEPTION 'Kostenbeleg: %', to_jsonb(v_ci);
    END IF;
    RAISE NOTICE 'OK 902.1 Kostenbeleg aus der E-Rechnung übernommen (Betrag, Menge, Zeitraum, Beleg)';

    -- Ablesungen (P6 Vorschlag -> P1 Bestätigung): Anfangs- und Endstand der Rechnung
    SELECT count(*) INTO v_n FROM reading_proposal_values_immo pv JOIN reading_proposals_immo rp ON rp.id = pv.proposal_id WHERE rp.ai_extraction_id = v_x AND pv.matched_register_id = v_reg;
    IF v_n <> 2 THEN RAISE EXCEPTION 'Ablesungsvorschläge: %', v_n; END IF;
    FOR r IN SELECT pv.id FROM reading_proposal_values_immo pv JOIN reading_proposals_immo rp ON rp.id = pv.proposal_id
              WHERE rp.ai_extraction_id = v_x AND pv.matched_register_id = v_reg ORDER BY pv.id LOOP
        v := immo_reading_proposal_confirm(r.id, 1119, '{"confirm_reason":"Stand laut Versorgerrechnung"}'::jsonb);
        IF NOT COALESCE((v ->> 'ok')::boolean, true) THEN RAISE EXCEPTION 'Bestätigung: %', v; END IF;
    END LOOP;
    SELECT count(*) INTO v_n FROM meter_readings_immo WHERE register_id = v_reg;
    IF v_n <> 2 THEN RAISE EXCEPTION 'Ablesungen nach Bestätigung: %', v_n; END IF;
    v_cons := immo_point_consumption(v_mp, DATE '2025-11-01', DATE '2026-10-31');
    IF (v_cons ->> 'quantity')::numeric <> 3200 THEN RAISE EXCEPTION 'Verbrauch laut Messstelle: %', v_cons; END IF;
    IF (v_ci.quantity <> (v_cons ->> 'quantity')::numeric) THEN RAISE EXCEPTION 'Beleg und Zählerverbrauch weichen ab'; END IF;
    RAISE NOTICE 'OK 902.2 Ablesungen bestätigt, Verbrauch der Messstelle 3200 kWh gleich Menge des Kostenbelegs';

    -- Belegliste der Messstelle und des Hauses
    v_docs := immo_document_list('meter_point', v_mp, '{"with_related": true}'::jsonb);
    IF NOT EXISTS (SELECT 1 FROM jsonb_array_elements(COALESCE(v_docs -> 'documents', v_docs -> 'items', v_docs)) d WHERE (d ->> 'id')::integer = v_dok OR (d ->> 'document_id')::integer = v_dok) THEN
        RAISE EXCEPTION 'Beleg fehlt in der Belegliste der Messstelle: %', left(v_docs::text, 300);
    END IF;
    RAISE NOTICE 'OK 902.3 Beleg steht in der Belegliste der Messstelle';
END $$;
ROLLBACK;
