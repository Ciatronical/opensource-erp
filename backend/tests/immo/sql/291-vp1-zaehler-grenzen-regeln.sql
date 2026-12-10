-- 291-vp1-zaehler-grenzen-regeln.sql: Gegenprüfung Paket 1, Schritt A: Grenzfälle der Zeiträume (Schaltjahr, Einzeltag, Monatsende), unabhängig nachgerechnet,
-- Plausibilitätsregeln (Kommafehler, Sprung, Eichfrist, überlappende Geräte), Bestätigung eines Fotovorschlags und Stapel mit Fehlerzeilen. Frei erfundene Daten.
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
    RAISE EXCEPTION 'Erwartete Ablehnung blieb aus: %', left(p_sql, 150);
END
$f$;
CREATE FUNCTION pg_temp.eq(p_name text, p_is numeric, p_should numeric, p_tol numeric DEFAULT 0.005) RETURNS void LANGUAGE plpgsql AS $f$
BEGIN
    IF p_is IS NULL OR abs(p_is - p_should) > p_tol THEN RAISE EXCEPTION '% : ist % soll %', p_name, p_is, p_should; END IF;
END
$f$;
CREATE FUNCTION pg_temp.has_rule(p_scope text, p_id bigint, p_rule text) RETURNS boolean LANGUAGE sql AS $f$
    SELECT EXISTS (SELECT 1 FROM compliance_findings_immo f JOIN compliance_rules_immo r ON r.id = f.rule_id
                    WHERE f.entity_id = p_id AND r.code = p_rule AND f.status_code = 'open')
$f$;
DO $$
DECLARE
    v_b integer; v_p integer; v_d integer; v_r integer; v_c jsonb; v_res jsonb; v_x integer; v_dx integer; v_rd bigint; v_rx integer;
    v_prop jsonb; v_val bigint; v_round integer; v_y integer; v_dy1 integer; v_dy2 integer; v_z integer; v_dz integer; v_rid bigint;
BEGIN
    INSERT INTO buildings_immo (code, name, building_type_code, valid_from) VALUES ('VP1-291', 'Haus 291', 'apartment_building', DATE '2020-01-01') RETURNING id INTO v_b;
    -- Schaltjahr: Stände am 28.02. (100) und 01.03. (300) 2024; der 29.02. liegt genau in der Mitte (2 Tage Abstand, 1 Tag davon) -> 200
    INSERT INTO meter_points_immo (name, medium_code, unit_code, building_id, valid_from) VALUES ('Strom 291', 'electricity', 'kwh', v_b, DATE '2020-01-01') RETURNING id INTO v_p;
    INSERT INTO meter_devices_immo (meter_point_id, serial_no, factor, digits, valid_from) VALUES (v_p, 'T-291-1', 1, 6, DATE '2020-01-01') RETURNING id INTO v_d;
    INSERT INTO meter_registers_immo (device_id, register_type_code, unit_code, is_primary, valid_from) VALUES (v_d, 'total', 'kwh', true, DATE '2020-01-01') RETURNING id INTO v_r;
    INSERT INTO meter_readings_immo (meter_point_id, device_id, register_id, reading_date, value, unit_code) VALUES (v_p, v_d, v_r, DATE '2024-02-28', 100, 'kwh'), (v_p, v_d, v_r, DATE '2024-03-01', 300, 'kwh');
    v_c := immo_reading_cumulative(v_r, DATE '2024-02-29');
    PERFORM pg_temp.eq('Schaltjahr 29.02.', (v_c ->> 'value')::numeric, 200);
    -- Einzeltag-Zeitraum: Verbrauch vom 29.02. bis 29.02. = Stand 29.02. minus Stand 28.02. = 100
    v_c := immo_point_consumption(v_p, DATE '2024-02-29', DATE '2024-02-29');
    PERFORM pg_temp.eq('Einzeltag', (v_c ->> 'quantity')::numeric, 100);
    -- ganzer Zeitraum 29.02. bis 01.03.: Stand 01.03. (300) minus Stand 28.02. (100) = 200
    v_c := immo_point_consumption(v_p, DATE '2024-02-29', DATE '2024-03-01');
    PERFORM pg_temp.eq('Zeitraum über Monatsgrenze', (v_c ->> 'quantity')::numeric, 200);
    PERFORM pg_temp.expect_fail(format($q$SELECT immo_point_consumption(%s, DATE '2024-03-02', DATE '2024-03-01')$q$, v_p), 'IMMO_PARAM');
    PERFORM pg_temp.expect_fail($q$SELECT immo_point_consumption(NULL, DATE '2024-03-01', DATE '2024-03-01')$q$);
    PERFORM pg_temp.expect_fail($q$SELECT immo_point_consumption(99999999, DATE '2024-03-01', DATE '2024-03-02')$q$, 'IMMO_NOT_FOUND');
    PERFORM pg_temp.expect_fail(format($q$SELECT immo_point_consumption(%s, DATE '2024-03-01', DATE '2024-03-02', '{"profile":"x"}')$q$, v_p), 'IMMO_PARAM');

    -- Überlauf genau an der Grenze: sechsstellig, 999990 -> 10 ergibt +20
    INSERT INTO meter_readings_immo (meter_point_id, device_id, register_id, reading_date, value, unit_code) VALUES (v_p, v_d, v_r, DATE '2024-03-31', 999990, 'kwh'), (v_p, v_d, v_r, DATE '2024-04-30', 10, 'kwh');
    -- 300 -> 999990 ist ein Sprung von 999690, danach 20 über den Überlauf: Stand 30.04. = 300 + 999690 + 20 = 1000010
    v_c := immo_reading_cumulative(v_r, DATE '2024-04-30');
    PERFORM pg_temp.eq('Überlauf', (v_c ->> 'value')::numeric, 1000010);

    -- Kommafehler/Einheitenfehler: gleichmäßig 10 kWh je Tag, dann 10000 (Faktor 1000 zu viel)
    INSERT INTO meter_points_immo (name, medium_code, unit_code, building_id, valid_from) VALUES ('Strom Komma', 'electricity', 'kwh', v_b, DATE '2020-01-01') RETURNING id INTO v_x;
    INSERT INTO meter_devices_immo (meter_point_id, serial_no, factor, digits, valid_from) VALUES (v_x, 'T-291-X', 1, 9, DATE '2020-01-01') RETURNING id INTO v_dx;
    INSERT INTO meter_readings_immo (meter_point_id, reading_date, value) VALUES (v_x, DATE '2024-01-01', 0), (v_x, DATE '2024-01-11', 100), (v_x, DATE '2024-01-21', 200), (v_x, DATE '2024-01-31', 300);
    v_res := immo_save_reading(jsonb_build_object('meter_point_id', v_x, 'reading_date', '2024-02-10', 'value', 100300));
    v_rid := (v_res ->> 'reading_id')::bigint;
    IF NOT pg_temp.has_rule('meter_reading', v_rid, 'READING-UNIT-MISMATCH') THEN RAISE EXCEPTION 'Einheitenfehler nicht erkannt: %', v_res; END IF;
    -- normale Ablesung ohne Befund (10 kWh je Tag weiter)
    v_res := immo_save_reading(jsonb_build_object('meter_point_id', v_x, 'reading_date', '2024-01-31', 'value', 300, 'reading_kind_code', 'key_date'));
    IF jsonb_array_length(v_res -> 'findings') <> 0 THEN RAISE EXCEPTION 'unerwarteter Befund bei normaler Ablesung: %', v_res; END IF;
    -- Dublette je Tag und Art
    PERFORM pg_temp.expect_fail(format($q$SELECT immo_save_reading('{"meter_point_id":%s,"reading_date":"2024-01-31","value":300,"reading_kind_code":"key_date"}'::jsonb)$q$, v_x), 'IMMO_DUPLICATE');
    -- Zahlen mit Komma und Tausenderfehler: "1.234,5" ist keine gültige Zahl
    PERFORM pg_temp.expect_fail(format($q$SELECT immo_save_reading('{"meter_point_id":%s,"reading_date":"2024-03-01","value":"1.234,5"}'::jsonb)$q$, v_x), 'IMMO_PARAM');
    v_res := immo_save_reading(jsonb_build_object('meter_point_id', v_x, 'reading_date', '2024-03-01', 'value', '100315,5'));
    PERFORM pg_temp.eq('Dezimalkomma', (SELECT value FROM meter_readings_immo WHERE id = (v_res ->> 'reading_id')::bigint), 100315.5);
    PERFORM pg_temp.expect_fail(format($q$SELECT immo_save_reading('{"meter_point_id":%s,"reading_date":"2024-03-02","value":1,"document_id":99999999}'::jsonb)$q$, v_x), 'IMMO_PARAM');

    -- Eichfrist: Kaltwasserzähler (6 Jahre), Eichjahr 2015 -> Frist endet 31.12.2021; Ablesung 2022 mit Befund, 31.12.2021 ohne
    INSERT INTO meter_points_immo (name, medium_code, unit_code, building_id, valid_from) VALUES ('Wasser 291', 'water_cold', 'm3', v_b, DATE '2010-01-01') RETURNING id INTO v_y;
    INSERT INTO meter_devices_immo (meter_point_id, serial_no, factor, digits, valid_from, meter_type_code, calibration_year) VALUES (v_y, 'T-291-W', 1, 6, DATE '2010-01-01', 'water_cold_meter', 2015) RETURNING id INTO v_dy1;
    IF immo_p1_calibration_end(v_dy1) <> DATE '2021-12-31' THEN RAISE EXCEPTION 'Eichfrist-Ende: %', immo_p1_calibration_end(v_dy1); END IF;
    v_res := immo_save_reading(jsonb_build_object('meter_point_id', v_y, 'reading_date', '2021-12-31', 'value', 50));
    IF pg_temp.has_rule('meter_reading', (v_res ->> 'reading_id')::bigint, 'MET-CALIBRATION-EXPIRED') THEN RAISE EXCEPTION 'Eichfrist am letzten Tag ist noch gültig'; END IF;
    v_res := immo_save_reading(jsonb_build_object('meter_point_id', v_y, 'reading_date', '2022-01-01', 'value', 51));
    IF (SELECT count(*) FROM jsonb_array_elements(v_res -> 'findings') f WHERE f ->> 'rule_code' ILIKE '%CALIBRATION%') = 0 AND NOT EXISTS
       (SELECT 1 FROM compliance_findings_immo f JOIN compliance_rules_immo r ON r.id = f.rule_id WHERE f.entity_id = (v_res ->> 'reading_id')::bigint AND r.rule_function = 'immo_rule_met_calibration_expired') THEN
        RAISE EXCEPTION 'Eichfrist abgelaufen nicht erkannt: %', v_res;
    END IF;
    -- überlappende Geräte
    INSERT INTO meter_devices_immo (meter_point_id, serial_no, factor, digits, valid_from, meter_type_code) VALUES (v_y, 'T-291-W2', 1, 6, DATE '2021-06-01', 'water_cold_meter') RETURNING id INTO v_dy2;
    v_res := immo_plausibility('device', v_dy2);
    IF jsonb_array_length(v_res -> 'findings') = 0 THEN RAISE EXCEPTION 'überlappende Geräte nicht erkannt: %', v_res; END IF;

    -- Stapel mit Fehlerzeilen: gültige Zeilen werden gespeichert, kaputte melden Code (kein Abbruch, kein Rohfehler)
    v_res := immo_save_readings_batch(jsonb_build_object('readings', jsonb_build_array(
        jsonb_build_object('meter_point_id', v_y, 'reading_date', '2023-01-01', 'value', 60),
        jsonb_build_object('meter_point_id', 99999999, 'reading_date', '2023-01-01', 'value', 60),
        jsonb_build_object('meter_point_id', v_y, 'reading_date', 'kaputt', 'value', 60),
        '"x"'::jsonb,
        jsonb_build_object('meter_point_id', v_y, 'reading_date', '2023-02-01', 'value', 70))));
    IF (v_res #>> '{data,saved}')::int IS DISTINCT FROM 2 AND (v_res ->> 'saved')::int IS DISTINCT FROM 2 THEN RAISE EXCEPTION 'Stapel: %', v_res; END IF;

    -- Fotovorschlag bestätigen: Gerät über Seriennummer, Vorschlag ist noch keine Ablesung
    INSERT INTO meter_points_immo (name, medium_code, unit_code, building_id, valid_from) VALUES ('Wasser Foto', 'water_cold', 'm3', v_b, DATE '2020-01-01') RETURNING id INTO v_z;
    INSERT INTO meter_devices_immo (meter_point_id, serial_no, factor, digits, valid_from) VALUES (v_z, 'T-291-F', 1, 6, DATE '2020-01-01') RETURNING id INTO v_dz;
    INSERT INTO meter_registers_immo (device_id, register_type_code, unit_code, is_primary, valid_from) VALUES (v_dz, 'total', 'm3', true, DATE '2020-01-01') RETURNING id INTO v_rx;
    v_res := immo_create_reading_round(jsonb_build_object('building_id', v_b, 'key_date', '2024-12-31'));
    SELECT max(id) INTO v_round FROM reading_rounds_immo WHERE building_id = v_b;
    v_prop := immo_create_reading_proposal(jsonb_build_object('round_id', v_round, 'recognized_meter_no', 'T-291-F', 'building_id', v_b,
        'values', jsonb_build_array(jsonb_build_object('value', 12.5, 'key_date', '2024-12-31', 'unit_code', 'm3', 'confidence', 0.9, 'raw_text', '00012,5'))));
    SELECT id INTO v_val FROM reading_proposal_values_immo WHERE proposal_id = (SELECT max(id) FROM reading_proposals_immo);
    IF EXISTS (SELECT 1 FROM meter_readings_immo WHERE meter_point_id = v_z) THEN RAISE EXCEPTION 'Vorschlag hat schon eine Ablesung erzeugt'; END IF;
    v_res := immo_reading_proposal_confirm(v_val, NULL, '{}'::jsonb);
    PERFORM pg_temp.eq('bestätigter Stand', (SELECT value FROM meter_readings_immo WHERE meter_point_id = v_z), 12.5);
    IF (SELECT source_code FROM meter_readings_immo WHERE meter_point_id = v_z) <> 'photo_ai' THEN RAISE EXCEPTION 'Herkunft fehlt'; END IF;
    IF (SELECT proposal_status_code FROM reading_proposal_values_immo WHERE id = v_val) <> 'confirmed' THEN RAISE EXCEPTION 'Status Vorschlagswert'; END IF;
    PERFORM pg_temp.expect_fail(format('SELECT immo_reading_proposal_confirm(%s, NULL, ''{}''::jsonb)', v_val), 'IMMO_NOT_OPEN');
    PERFORM pg_temp.expect_fail('SELECT immo_reading_proposal_confirm(99999999, NULL, ''{}''::jsonb)', 'IMMO_NOT_FOUND');
    PERFORM pg_temp.expect_fail(format('SELECT immo_reading_proposal_reject(%s, NULL, NULL)', v_val), 'IMMO_NOT_OPEN');
    RAISE NOTICE 'OK 291-vp1-zaehler-grenzen-regeln';
END
$$;
ROLLBACK;
