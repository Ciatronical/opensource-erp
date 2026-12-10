-- 706-p6-zaehlerfoto.sql: Paket 6, Zählerfoto mit 12 Zählern -> Ablesungs-Vorschläge mit Vertrauen; Mehrdeutigkeit wird ein Klärungspunkt, nichts wird geraten
\set VERBOSITY terse
BEGIN;
DO $$
DECLARE
    v_p integer; v_o integer; v_b integer; v_ext text; v jsonb; v_dok integer; v_job bigint; v_x bigint; v_n integer; v_mp integer; v_dev integer; i integer;
    v_meters jsonb := '[]'::jsonb; r record; v_cl bigint;
BEGIN
    PERFORM set_config('oserp.employee_id', '1119', true);
    INSERT INTO parties_immo (party_type_code) VALUES ('natural_person') RETURNING id INTO v_p;
    INSERT INTO party_names_immo (party_id, name, valid_from) VALUES (v_p, 'Eigentümer Zählerfoto (Test P6)', DATE '2020-01-01');
    INSERT INTO owners_immo (party_id, code, short_name, management_type_code, valid_from) VALUES (v_p, 'P6-ZF', 'Eigentümer ZF', 'own', DATE '2020-01-01') RETURNING id INTO v_o;
    INSERT INTO buildings_immo (name, building_type_code, street, zipcode, city, valid_from) VALUES ('Haus Zählerraum', 'apartment_building', 'Kellerweg 1', '15344', 'Strausberg', DATE '2000-01-01') RETURNING id INTO v_b;
    FOR i IN 1..12 LOOP
        INSERT INTO meter_points_immo (name, medium_code, meter_class_code, point_kind_code, measure_mode_code, unit_code, building_id, valid_from)
            VALUES ('Strom ' || i, 'electricity', 'electricity_unit', 'physical', 'cumulative', 'kwh', v_b, DATE '2000-01-01') RETURNING id INTO v_mp;
        INSERT INTO meter_devices_immo (meter_point_id, serial_no, valid_from) VALUES (v_mp, 'ZH2024' || lpad(i::text, 3, '0'), DATE '2020-01-01') RETURNING id INTO v_dev;
        INSERT INTO meter_registers_immo (device_id, register_type_code, unit_code, valid_from) VALUES (v_dev, 'total', 'kwh', DATE '2020-01-01');
    END LOOP;
    DELETE FROM settings_immo WHERE setting_code = 'ai_enabled';
    INSERT INTO settings_immo (setting_code, value_text, valid_from) VALUES ('ai_enabled', 'true', DATE '2020-01-01');
    SELECT code INTO v_ext FROM ai_providers_immo WHERE is_external AND active ORDER BY sort, code LIMIT 1;
    PERFORM immo_ai_consent_accept(v_o, 'document_upload', false, 'Test');
    PERFORM immo_ai_agreement_save(jsonb_build_object('owner_id', v_o, 'provider_code', v_ext, 'agreement_kind', 'avv', 'transfer_basis_code', 'scc', 'signed_on', '2026-01-01', 'valid_from', '2026-01-01'));
    v_dok := (immo_document_register(jsonb_build_object('file_hash', repeat('a7', 32), 'title', 'Foto Zählerwand', 'document_type_code', 'meter_photo', 'owner_id', v_o))->>'document_id')::integer;
    v := immo_ai_enqueue('meter_photo', ARRAY[v_dok], jsonb_build_object('owner_id', v_o, 'provider_code', v_ext, 'building_id', v_b));
    v_job := (v ->> 'job_id')::bigint;
    IF v_job IS NULL THEN RAISE EXCEPTION 'Auftrag: %', v; END IF;
    PERFORM immo_ai_claim('w1', 5);

    -- 12 erkannte Zähler: 10 exakt, einer mit typischer Verwechslung (O statt 0), einer unbekannt und mehrdeutig
    FOR i IN 1..10 LOOP
        v_meters := v_meters || jsonb_build_array(jsonb_build_object('meter_number', 'ZH2024' || lpad(i::text, 3, '0'), 'meter_kind', 'electricity', 'confidence', 0.95, 'page', 1,
            'registers', jsonb_build_array(jsonb_build_object('code', 'total', 'value', (1000 + i * 10)::text, 'unit', 'kWh', 'confidence', 0.93))));
    END LOOP;
    v_meters := v_meters || jsonb_build_array(jsonb_build_object('meter_number', 'ZH2O24O11', 'meter_kind', 'electricity', 'confidence', 0.9,
            'registers', jsonb_build_array(jsonb_build_object('code', 'total', 'value', '1110', 'unit', 'kWh'))));
    v_meters := v_meters || jsonb_build_array(jsonb_build_object('meter_number', 'ZH2024019', 'meter_kind', 'electricity', 'confidence', 0.7,
            'registers', jsonb_build_array(jsonb_build_object('code', 'total', 'value', '999', 'unit', 'kWh'))));
    v := immo_ai_finish(v_job, jsonb_build_object('ok', true, 'response', jsonb_build_object('meters', v_meters)), jsonb_build_object('model', 'claude-sonnet-5'));
    IF v ->> 'status_code' <> 'done' THEN RAISE EXCEPTION 'Abschluss: %', v; END IF;
    SELECT id INTO v_x FROM ai_extractions_immo WHERE job_id = v_job;

    -- 1. 12 Vorschläge mit Vertrauen, 11 zugeordnet
    SELECT count(*) INTO v_n FROM reading_proposals_immo WHERE ai_extraction_id = v_x;
    IF v_n <> 12 THEN RAISE EXCEPTION 'Anzahl Ablesungsvorschläge: %', v_n; END IF;
    SELECT count(*) INTO v_n FROM reading_proposals_immo WHERE ai_extraction_id = v_x AND matched_device_id IS NOT NULL AND match_confidence >= 0.8;
    IF v_n <> 11 THEN RAISE EXCEPTION 'Zugeordnet: % (erwartet 11)', v_n; END IF;
    SELECT count(*) INTO v_n FROM reading_proposal_values_immo pv JOIN reading_proposals_immo rp ON rp.id = pv.proposal_id WHERE rp.ai_extraction_id = v_x AND pv.confidence IS NOT NULL AND pv.value IS NOT NULL;
    IF v_n <> 12 THEN RAISE EXCEPTION 'Werte mit Vertrauen: %', v_n; END IF;
    -- Verwechslung O/0: zugeordnet, aber mit geringerer Sicherheit als exakt
    SELECT * INTO r FROM reading_proposals_immo WHERE ai_extraction_id = v_x AND recognized_meter_no = 'ZH2O24O11';
    IF r.matched_device_id IS NULL OR r.match_confidence >= 1 OR r.match_method <> 'serial_fuzzy' THEN RAISE EXCEPTION 'O/0-Verwechslung: %', to_jsonb(r); END IF;
    -- Werte sind Vorschläge: es gibt keine Ablesung
    IF EXISTS (SELECT 1 FROM meter_readings_immo mr JOIN meter_registers_immo g ON g.id = mr.register_id JOIN meter_devices_immo d ON d.id = g.device_id JOIN meter_points_immo m ON m.id = d.meter_point_id WHERE m.building_id = v_b) THEN
        RAISE EXCEPTION 'Ablesung ohne Bestätigung angelegt';
    END IF;
    RAISE NOTICE 'OK 706.1 Zählerfoto: 12 Vorschläge mit Vertrauen, 11 zugeordnet, Verwechslung O/0 unscharf erkannt';

    -- 2. Mehrdeutiger Zähler: kein Gerät geraten, Klärungspunkt mit Auswahl
    SELECT * INTO r FROM reading_proposals_immo WHERE ai_extraction_id = v_x AND recognized_meter_no = 'ZH2024019';
    IF r.matched_device_id IS NOT NULL OR r.candidates IS NULL OR jsonb_array_length(r.candidates) < 2 THEN RAISE EXCEPTION 'Mehrdeutigkeit: %', to_jsonb(r); END IF;
    SELECT id INTO v_cl FROM clarifications_immo WHERE extraction_id = v_x AND topic_code = 'meter_assignment';
    IF v_cl IS NULL THEN RAISE EXCEPTION 'Klärungspunkt fehlt'; END IF;
    IF (SELECT status_code FROM clarifications_immo WHERE id = v_cl) <> 'open' THEN RAISE EXCEPTION 'Klärungspunkt nicht offen'; END IF;
    SELECT count(*) INTO v_n FROM clarifications_immo WHERE extraction_id = v_x;
    IF v_n <> 1 THEN RAISE EXCEPTION 'Genau ein Klärungspunkt erwartet: %', v_n; END IF;
    RAISE NOTICE 'OK 706.2 Mehrdeutige Zählernummer wird ein Klärungspunkt, kein Gerät geraten';

    -- 3. Idempotent: zweiter Lauf legt nichts doppelt an
    PERFORM immo_meter_photo_proposals(v_x);
    SELECT count(*) INTO v_n FROM reading_proposals_immo WHERE ai_extraction_id = v_x;
    IF v_n <> 12 THEN RAISE EXCEPTION 'Doppelt angelegt: %', v_n; END IF;
    RAISE NOTICE 'OK 706.3 Zuordnung ist wiederholbar ohne Doppelungen';

    -- 4. Gerät außerhalb des Kontexts mit gleicher Nummer wird abgewertet
    v := immo_meter_match_device('ZH2024001', jsonb_build_object('building_id', -1));
    IF (v ->> 'confidence')::numeric >= 1 THEN RAISE EXCEPTION 'Kontextabwertung: %', v; END IF;
    v := immo_meter_match_device('ab', '{}'::jsonb);
    IF v ->> 'device_id' IS NOT NULL OR v ->> 'reason' <> 'serial_too_short' THEN RAISE EXCEPTION 'Zu kurze Nummer: %', v; END IF;
    RAISE NOTICE 'OK 706.4 Kontext und Mindestlänge';
END
$$;
ROLLBACK;
