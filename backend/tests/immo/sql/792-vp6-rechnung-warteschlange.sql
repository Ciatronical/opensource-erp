-- 792-vp6-rechnung-warteschlange.sql: Gegenprüfung Paket 6: Versorgerrechnung (Handrechnung), Dubletten, Stückzahl-Positionen, wartende KI-Aufträge, Vertrauen in Prozent
\set VERBOSITY terse
BEGIN;
CREATE FUNCTION pg_temp.expect_fail(p_sql text, p_fragment text DEFAULT NULL) RETURNS void LANGUAGE plpgsql AS $f$
BEGIN
    BEGIN
        EXECUTE p_sql;
    EXCEPTION WHEN OTHERS THEN
        IF p_fragment IS NOT NULL AND position(p_fragment IN SQLERRM) = 0 THEN
            RAISE EXCEPTION 'Falsche Ablehnung: % (erwartet: %)', SQLERRM, p_fragment;
        END IF;
        RETURN;
    END;
    RAISE EXCEPTION 'Erwartete Ablehnung blieb aus: %', left(p_sql, 200);
END
$f$;
DO $$
DECLARE
    v_p integer; v_o integer; v_b integer; v_k integer; v_mp integer; v_dev integer; v_dok integer; v_dok2 integer; v jsonb; v_x bigint; v_data jsonb; v_ext text; v_job bigint; v_n integer; r record;
    v_cons integer;
BEGIN
    PERFORM set_config('oserp.employee_id', '1119', true);
    DELETE FROM settings_immo WHERE setting_code IN ('ai_enabled', 'default_region_code');
    INSERT INTO settings_immo (setting_code, value_text, valid_from) VALUES ('ai_enabled', 'true', DATE '2020-01-01'), ('default_region_code', 'DE-BB', DATE '2020-01-01');
    INSERT INTO parties_immo (party_type_code) VALUES ('company') RETURNING id INTO v_p;
    INSERT INTO party_names_immo (party_id, name, valid_from) VALUES (v_p, 'Eigentümer Rechnung (Test vp6)', DATE '2020-01-01');
    INSERT INTO owners_immo (party_id, code, short_name, management_type_code, valid_from) VALUES (v_p, 'VP6-R', 'R', 'own', DATE '2020-01-01') RETURNING id INTO v_o;
    INSERT INTO buildings_immo (name, building_type_code, street, zipcode, city, valid_from) VALUES ('Haus R', 'apartment_building', 'Kiefernweg 3', '15344', 'Strausberg', DATE '2000-01-01') RETURNING id INTO v_b;
    INSERT INTO contracts_immo (contract_type_code, title, owner_id, status_code, valid_from) VALUES ('utility_supply', 'Strom vp6', v_o, 'active', DATE '2025-01-01') RETURNING id INTO v_k;
    INSERT INTO supply_contracts_immo (contract_id, medium_code, tariff_type_code, customer_no) VALUES (v_k, 'electricity', 'special_contract', 'K-VP6');
    INSERT INTO meter_points_immo (name, medium_code, meter_class_code, point_kind_code, measure_mode_code, unit_code, building_id, cost_type_code, valid_from)
        VALUES ('Strom R', 'electricity', 'electricity_main', 'physical', 'cumulative', 'kwh', v_b, 'lighting_common', DATE '2000-01-01') RETURNING id INTO v_mp;
    INSERT INTO supply_contract_points_immo (contract_id, meter_point_id, valid_from) VALUES (v_k, v_mp, DATE '2025-01-01');
    INSERT INTO supply_prices_immo (contract_id, price_kind_code, amount, valid_from, unit_code, is_gross, source_code) VALUES (v_k, 'work_price', 0.29, DATE '2025-01-01', 'kwh', false, 'manual');

    -- Handrechnung: 3200 kWh x 0,3150 = 1008,00; Grundpreis 12 Monate x 19,50 = 234,00; Zählermiete 1 Stück x 6,00 = 6,00 (keine kWh); netto 1248,00; USt 19 % = 237,12; brutto 1485,12
    v_dok := (immo_document_register(jsonb_build_object('file_hash', repeat('c1', 32), 'title', 'Strom 2025/26', 'document_type_code', 'utility_invoice', 'owner_id', v_o))->>'document_id')::integer;
    v_data := jsonb_build_object('vendor', jsonb_build_object('name', 'Stadtwerke Muster'), 'customer_no', 'K-VP6',
        'invoice', jsonb_build_object('number', 'R-VP6-1', 'date', '2026-11-05', 'service_from', '2025-11-01', 'service_to', '2026-10-31'),
        'amounts', jsonb_build_object('net', 1248.00, 'tax', 237.12, 'gross', 1485.12, 'tax_rate', 19),
        'positions', jsonb_build_array(
            jsonb_build_object('description', 'Arbeitspreis', 'quantity', 3200, 'unit', 'kWh', 'unit_price', 0.3150, 'net_amount', 1008.00),
            jsonb_build_object('description', 'Grundpreis', 'quantity', 12, 'unit', 'MON', 'unit_price', 19.50, 'net_amount', 234.00),
            jsonb_build_object('description', 'Zählermiete', 'quantity', 1, 'unit', 'C62', 'unit_price', 6.00, 'net_amount', 6.00)));
    v := immo_einvoice_propose(v_dok, v_data);
    v_x := (v ->> 'extraction_id')::bigint;
    IF (v ->> 'quantity')::numeric <> 3200 OR v ->> 'quantity_unit_code' <> 'kwh' THEN RAISE EXCEPTION 'Menge verfälscht durch Stückzahl: %', v; END IF;
    IF NOT (v -> 'issues') @> '"unit_not_priceable:C62"'::jsonb THEN RAISE EXCEPTION 'Stückposition nicht gemeldet: %', v -> 'issues'; END IF;
    IF (v ->> 'prices')::int <> 2 THEN RAISE EXCEPTION 'Preise: %', v; END IF;
    IF (v -> 'issues') @> '"positions_sum_differs"'::jsonb OR (v -> 'issues') @> '"amounts_inconsistent"'::jsonb THEN RAISE EXCEPTION 'Summenprüfung falsch: %', v -> 'issues'; END IF;
    IF (SELECT value_text::numeric FROM ai_extraction_fields_immo WHERE extraction_id = v_x AND field_key = 'amount' AND proposal_id IN (SELECT id FROM ai_extraction_proposals_immo WHERE extraction_id = v_x AND label LIKE 'Arbeitspreis%')) <> 0.3150 THEN
        RAISE EXCEPTION 'Arbeitspreis verfälscht'; END IF;
    RAISE NOTICE 'OK 792.1 Handrechnung: 3200 kWh, Stückposition ausgeklammert und gefragt, Summen stimmen (1248,00 + 237,12 = 1485,12)';

    -- Zweiter Lauf für dasselbe Dokument wird abgelehnt
    PERFORM pg_temp.expect_fail(format($q$SELECT immo_einvoice_propose(%s, %L::jsonb)$q$, v_dok, v_data::text), 'IMMO_EXTRACTION_EXISTS');
    -- Übernahme, dann dieselbe Rechnung als zweite Datei: Dublette wird gemeldet, bestehender Preisstand nicht verdoppelt
    SELECT jsonb_agg(jsonb_build_object('field_id', f.id, 'decision', 'accepted')) INTO v FROM ai_extraction_fields_immo f
     WHERE f.extraction_id = v_x AND f.proposal_id IN (SELECT id FROM ai_extraction_proposals_immo WHERE extraction_id = v_x AND target_table IN ('cost_items_immo', 'supply_prices_immo'))
       AND NOT COALESCE((f.flags ->> 'fixed')::boolean, false);
    v := immo_extraction_apply(v_x, v);
    IF jsonb_array_length(v -> 'failed') <> 0 THEN RAISE EXCEPTION 'Übernahme: %', v; END IF;
    IF (SELECT amount_gross FROM cost_items_immo WHERE building_id = v_b ORDER BY id DESC LIMIT 1) <> 1485.12 THEN RAISE EXCEPTION 'Brutto falsch'; END IF;
    v_dok2 := (immo_document_register(jsonb_build_object('file_hash', repeat('c2', 32), 'title', 'Strom 2025/26 Kopie', 'document_type_code', 'utility_invoice', 'owner_id', v_o))->>'document_id')::integer;
    v := immo_einvoice_propose(v_dok2, v_data);
    IF NOT (v -> 'issues') @> '"duplicate_invoice"'::jsonb OR NOT (v -> 'issues') @> '"price_already_recorded:work_price"'::jsonb THEN RAISE EXCEPTION 'Dublette nicht erkannt: %', v -> 'issues'; END IF;
    IF (v ->> 'prices')::int <> 0 THEN RAISE EXCEPTION 'Preise doppelt vorgeschlagen: %', v; END IF;
    RAISE NOTICE 'OK 792.2 Zweite Auslesung abgelehnt; Rechnungsdublette und vorhandener Preisstand gemeldet';

    -- Wartende KI-Aufträge laufen nach der Einwilligung weiter
    SELECT code INTO v_ext FROM ai_providers_immo WHERE is_external AND active ORDER BY sort, code LIMIT 1;
    v_cons := (immo_ai_consent_accept(v_o, 'document_upload', false, 'Test') -> 'data' ->> 'consent_id')::integer;
    IF v_cons IS NULL THEN v_cons := (SELECT id FROM ai_consents_immo WHERE owner_id = v_o ORDER BY id DESC LIMIT 1); END IF;
    PERFORM immo_ai_agreement_save(jsonb_build_object('owner_id', v_o, 'provider_code', v_ext, 'agreement_kind', 'avv', 'transfer_basis_code', 'scc', 'signed_on', '2026-01-01', 'valid_from', '2026-01-01'));
    UPDATE documents_immo SET text_content = 'Rechnung Strom' WHERE id = v_dok2;
    v := immo_ai_enqueue('extract', ARRAY[v_dok2], jsonb_build_object('owner_id', v_o, 'provider_code', v_ext));
    v_job := (v ->> 'job_id')::bigint;
    PERFORM immo_ai_consent_revoke(v_cons, 'Widerruf');
    v := immo_ai_claim('w1', 5);
    IF (SELECT status_code FROM ai_jobs_immo WHERE id = v_job) <> 'awaiting_consent' OR jsonb_array_length(v -> 'jobs') <> 0 THEN RAISE EXCEPTION 'Widerruf nicht beachtet: %', v; END IF;
    PERFORM immo_ai_consent_accept(v_o, 'document_upload', false, 'Neu');
    v := immo_ai_claim('w1', 5);
    IF jsonb_array_length(v -> 'jobs') <> 1 OR (SELECT status_code FROM ai_jobs_immo WHERE id = v_job) <> 'running' THEN RAISE EXCEPTION 'Auftrag läuft nach neuer Einwilligung nicht weiter: %', left(v::text, 300); END IF;
    -- Vertrauen als Prozentwert wird nicht zu 1,0 gekappt
    v := immo_ai_finish(v_job, jsonb_build_object('ok', true, 'response', jsonb_build_object('fields', jsonb_build_array(jsonb_build_object('key', 'invoice_no', 'value', 'X', 'confidence', 93)))), '{"model":"m"}'::jsonb);
    IF (SELECT max(confidence) FROM ai_extraction_fields_immo f JOIN ai_extractions_immo e ON e.id = f.extraction_id WHERE e.job_id = v_job) > 0.93 THEN RAISE EXCEPTION 'Vertrauen 93 wurde zu 1: %', v; END IF;
    RAISE NOTICE 'OK 792.3 Wartende Aufträge laufen nach neuer Einwilligung weiter, Vertrauen in Prozent umgerechnet';

    -- Abschluss mit kaputten Angaben des Anbieters ergibt einen Fachfehler, keinen Rohfehler
    v := immo_ai_enqueue('classify', ARRAY[v_dok2], jsonb_build_object('owner_id', v_o, 'provider_code', v_ext));
    v_job := (v ->> 'job_id')::bigint;
    PERFORM immo_ai_claim('w1', 5);
    v := immo_ai_finish(v_job, jsonb_build_object('ok', 'vielleicht', 'retry', 'weiss nicht'), jsonb_build_object('input_tokens', 'viel', 'model', 'm'));
    IF (v ->> 'status_code') NOT IN ('error', 'queued') THEN RAISE EXCEPTION 'Abschluss: %', v; END IF;
    RAISE NOTICE 'OK 792.4 Kaputte Rückmeldung des Anbieters ohne Rohfehler';
END
$$;
ROLLBACK;
