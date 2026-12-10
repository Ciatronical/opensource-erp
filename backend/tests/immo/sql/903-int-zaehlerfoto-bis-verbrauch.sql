-- 903-int-zaehlerfoto-bis-verbrauch.sql: Integration (c) Zählerfoto-Ergebnis der KI (P6) -> Ablesungs-Vorschlag -> Bestätigung (P1) -> Verbrauch der Messstelle.
-- Unbestätigte Vorschläge verändern keinen Verbrauch; ein abgelehnter Vorschlag legt keine Ablesung an. Frei erfundene Daten.
\set VERBOSITY terse
BEGIN;
DO $$
DECLARE
    v_p integer; v_o integer; v_b integer; v_ext text; v jsonb; v_dok integer; v_job bigint; v_x bigint; v_n integer; v_mp integer[] := ARRAY[]::integer[]; v_dev integer; v_reg integer[] := ARRAY[]::integer[];
    i integer; v_meters jsonb := '[]'::jsonb; v_pv bigint[] := ARRAY[]::bigint[]; v_one bigint; v_cons jsonb; r jsonb;
BEGIN
    PERFORM set_config('oserp.employee_id', '1119', true);
    INSERT INTO parties_immo (party_type_code) VALUES ('natural_person') RETURNING id INTO v_p;
    INSERT INTO party_names_immo (party_id, name, valid_from) VALUES (v_p, 'Beispiel Eigentümer Foto', DATE '2020-01-01');
    INSERT INTO owners_immo (party_id, code, short_name, management_type_code, valid_from) VALUES (v_p, 'INT-C', 'Eigentümer INT-C', 'own', DATE '2020-01-01') RETURNING id INTO v_o;
    INSERT INTO buildings_immo (name, building_type_code, street, zipcode, city, valid_from) VALUES ('Haus Zählerraum INT', 'apartment_building', 'Kellerweg 1', '00000', 'Beispielstadt', DATE '2000-01-01') RETURNING id INTO v_b;
    FOR i IN 1..3 LOOP
        INSERT INTO meter_points_immo (name, medium_code, meter_class_code, point_kind_code, measure_mode_code, unit_code, building_id, valid_from)
            VALUES ('Strom INT ' || i, 'electricity', 'electricity_unit', 'physical', 'cumulative', 'kwh', v_b, DATE '2000-01-01') RETURNING id INTO v_n;
        v_mp := v_mp || v_n;
        INSERT INTO meter_devices_immo (meter_point_id, serial_no, valid_from) VALUES (v_n, 'ZI2026' || lpad(i::text, 3, '0'), DATE '2020-01-01') RETURNING id INTO v_dev;
        INSERT INTO meter_registers_immo (device_id, register_type_code, unit_code, valid_from) VALUES (v_dev, 'total', 'kwh', DATE '2020-01-01') RETURNING id INTO v_n;
        v_reg := v_reg || v_n;
        -- Vorjahresstand
        r := immo_save_reading(jsonb_build_object('register_id', v_n, 'reading_date', '2025-12-31', 'value', 750 + i * 10));
        v_meters := v_meters || jsonb_build_array(jsonb_build_object('meter_number', 'ZI2026' || lpad(i::text, 3, '0'), 'meter_kind', 'electricity', 'confidence', 0.95, 'page', 1,
            'registers', jsonb_build_array(jsonb_build_object('code', 'total', 'value', (1000 + i * 10)::text, 'unit', 'kWh', 'confidence', 0.93))));
    END LOOP;
    DELETE FROM settings_immo WHERE setting_code = 'ai_enabled';
    INSERT INTO settings_immo (setting_code, value_text, valid_from) VALUES ('ai_enabled', 'true', DATE '2020-01-01');
    SELECT code INTO v_ext FROM ai_providers_immo WHERE is_external AND active ORDER BY sort, code LIMIT 1;
    PERFORM immo_ai_consent_accept(v_o, 'document_upload', false, 'Test');
    PERFORM immo_ai_agreement_save(jsonb_build_object('owner_id', v_o, 'provider_code', v_ext, 'agreement_kind', 'avv', 'transfer_basis_code', 'scc', 'signed_on', '2026-01-01', 'valid_from', '2026-01-01'));
    v_dok := (immo_document_register(jsonb_build_object('file_hash', repeat('b9', 32), 'title', 'Foto Zählerwand INT', 'document_type_code', 'meter_photo', 'owner_id', v_o))->>'document_id')::integer;
    v := immo_ai_enqueue('meter_photo', ARRAY[v_dok], jsonb_build_object('owner_id', v_o, 'provider_code', v_ext, 'building_id', v_b));
    v_job := (v ->> 'job_id')::bigint;
    PERFORM immo_ai_claim('w1', 5);
    v := immo_ai_finish(v_job, jsonb_build_object('ok', true, 'response', jsonb_build_object('meters', v_meters)), jsonb_build_object('model', 'claude-sonnet-5'));
    IF v ->> 'status_code' <> 'done' THEN RAISE EXCEPTION 'KI-Abschluss: %', v; END IF;
    SELECT id INTO v_x FROM ai_extractions_immo WHERE job_id = v_job;

    -- 1. Vorschläge vorhanden, Ablesungen noch nicht, Verbrauch unverändert (nur Vorjahresstand)
    SELECT array_agg(pv.id ORDER BY pv.id) INTO v_pv FROM reading_proposal_values_immo pv JOIN reading_proposals_immo rp ON rp.id = pv.proposal_id WHERE rp.ai_extraction_id = v_x;
    IF cardinality(v_pv) <> 3 THEN RAISE EXCEPTION 'Vorschlagswerte: %', v_pv; END IF;
    IF (SELECT count(*) FROM meter_readings_immo WHERE register_id = ANY (v_reg)) <> 3 THEN RAISE EXCEPTION 'Ablesungen vor Bestätigung'; END IF;
    RAISE NOTICE 'OK 903.1 Drei Vorschläge, noch keine neue Ablesung';

    -- 2. Datum fehlt im Foto-Vorschlag: ohne Überschreibung wird nichts geraten
    BEGIN
        PERFORM immo_reading_proposal_confirm(v_pv[1], 1119, '{}'::jsonb);
        RAISE EXCEPTION 'Bestätigung ohne Datum wurde angenommen';
    EXCEPTION WHEN OTHERS THEN
        IF SQLERRM NOT LIKE 'IMMO_PARAM%' THEN RAISE; END IF;
    END;
    -- 3. Bestätigung mit Datum für Zähler 1 und 2, Ablehnung für Zähler 3
    v := immo_reading_proposal_confirm(v_pv[1], 1119, '{"reading_date":"2026-12-31"}'::jsonb);
    IF v ->> 'reading_id' IS NULL THEN RAISE EXCEPTION 'Bestätigung 1: %', v; END IF;
    v := immo_reading_proposal_confirm(v_pv[2], 1119, '{"reading_date":"2026-12-31"}'::jsonb);
    v := immo_reading_proposal_reject(v_pv[3], 1119, 'Foto unscharf');
    IF (SELECT count(*) FROM meter_readings_immo WHERE register_id = ANY (v_reg)) <> 5 THEN RAISE EXCEPTION 'Ablesungen nach Bestätigung'; END IF;
    IF (SELECT proposal_status_code FROM reading_proposal_values_immo WHERE id = v_pv[3]) <> 'rejected' THEN RAISE EXCEPTION 'Ablehnung nicht vermerkt'; END IF;
    IF (SELECT source_code FROM meter_readings_immo WHERE id = (SELECT reading_id FROM reading_proposal_values_immo WHERE id = v_pv[1])) <> 'photo_ai' THEN RAISE EXCEPTION 'Herkunft der Ablesung'; END IF;
    IF (SELECT document_id FROM meter_readings_immo WHERE id = (SELECT reading_id FROM reading_proposal_values_immo WHERE id = v_pv[1])) <> v_dok THEN RAISE EXCEPTION 'Beleg der Ablesung fehlt'; END IF;
    -- 4. Verbrauch 2026: (1010 - 760) = 250 und (1020 - 770) = 250; Zähler 3 ohne neuen Stand: kein Wert, Befund
    v_cons := immo_point_consumption(v_mp[1], DATE '2026-01-01', DATE '2026-12-31');
    IF (v_cons ->> 'quantity')::numeric <> 250 THEN RAISE EXCEPTION 'Verbrauch Zähler 1: %', v_cons; END IF;
    v_cons := immo_point_consumption(v_mp[2], DATE '2026-01-01', DATE '2026-12-31');
    IF (v_cons ->> 'quantity')::numeric <> 250 THEN RAISE EXCEPTION 'Verbrauch Zähler 2: %', v_cons; END IF;
    v_cons := immo_point_consumption(v_mp[3], DATE '2026-01-01', DATE '2026-12-31');
    IF v_cons ->> 'basis' <> 'none' OR NOT (v_cons -> 'findings') @> '"reading_missing_at_key_date"'::jsonb THEN RAISE EXCEPTION 'Zähler 3 ohne Endstand muss einen Befund liefern: %', v_cons; END IF;
    -- 5. Zweites Bestätigen desselben Vorschlags wird abgelehnt
    BEGIN
        PERFORM immo_reading_proposal_confirm(v_pv[1], 1119, '{"reading_date":"2026-12-31"}'::jsonb);
        RAISE EXCEPTION 'Doppelte Bestätigung wurde angenommen';
    EXCEPTION WHEN OTHERS THEN
        IF SQLERRM NOT LIKE 'IMMO_NOT_OPEN%' THEN RAISE; END IF;
    END;
    RAISE NOTICE 'OK 903 Zählerfoto -> Vorschlag -> Bestätigung -> Verbrauch';
END $$;
ROLLBACK;
