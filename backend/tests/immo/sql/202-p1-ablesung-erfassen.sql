-- 202-p1-ablesung-erfassen.sql: Paket 1 Schritt A, Ablesungen speichern (einzeln, Stapel), Rundgang, Fotovorschlag, Plausibilität
-- Frei erfundene Daten (Mustermann, Beispiel GmbH).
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
DO $$
DECLARE
    v_b integer; v_p integer; v_d integer; v_r integer; v_res jsonb; v_round integer; v_n integer; v_prop jsonb; v_val bigint;
BEGIN
    INSERT INTO buildings_immo (code, name, building_type_code, valid_from) VALUES ('P1-202', 'Haus 202', 'apartment_building', DATE '2020-01-01') RETURNING id INTO v_b;
    INSERT INTO meter_points_immo (name, medium_code, unit_code, building_id, valid_from) VALUES ('Wasser 202', 'water_cold', 'm3', v_b, DATE '2020-01-01') RETURNING id INTO v_p;
    INSERT INTO meter_devices_immo (meter_point_id, serial_no, factor, digits, valid_from) VALUES (v_p, 'T-202-1', 1, 5, DATE '2020-01-01') RETURNING id INTO v_d;
    INSERT INTO meter_registers_immo (device_id, register_type_code, unit_code, is_primary, valid_from) VALUES (v_d, 'total', 'm3', true, DATE '2020-01-01') RETURNING id INTO v_r;

    v_res := immo_save_reading(jsonb_build_object('register_id', v_r, 'reading_date', '2023-12-31', 'value', 100));
    IF v_res IS NULL THEN RAISE EXCEPTION 'Speichern liefert nichts'; END IF;
    PERFORM pg_temp.eq('1. Stand', (SELECT value FROM meter_readings_immo WHERE register_id = v_r AND reading_date = DATE '2023-12-31'), 100);
    PERFORM pg_temp.expect_fail(format($q$SELECT immo_save_reading('{"register_id":%s,"reading_date":"2023-12-31","value":101}'::jsonb)$q$, v_r), 'IMMO_DUPLICATE');
    PERFORM pg_temp.expect_fail(format($q$SELECT immo_save_reading('{"register_id":%s,"value":101}'::jsonb)$q$, v_r), 'IMMO_PARAM');
    PERFORM pg_temp.expect_fail(format($q$SELECT immo_save_reading('{"register_id":%s,"reading_date":"2024-01-31","value":-1}'::jsonb)$q$, v_r), 'IMMO_PARAM');
    PERFORM pg_temp.expect_fail($q$SELECT immo_save_reading('{"register_id":999999,"reading_date":"2024-01-31","value":1}'::jsonb)$q$, 'IMMO_NOT_FOUND');

    -- Stapel
    v_res := immo_save_readings_batch(jsonb_build_object('readings', jsonb_build_array(
        jsonb_build_object('register_id', v_r, 'reading_date', '2024-06-30', 'value', 150),
        jsonb_build_object('register_id', v_r, 'reading_date', '2024-12-31', 'value', 210))));
    SELECT count(*) INTO v_n FROM meter_readings_immo WHERE register_id = v_r;
    IF v_n <> 3 THEN RAISE EXCEPTION 'Stapel: % Zeilen statt 3: %', v_n, v_res; END IF;
    PERFORM pg_temp.eq('Verbrauch', (immo_point_consumption(v_p, DATE '2024-01-01', DATE '2024-12-31') ->> 'quantity')::numeric, 110);

    -- fallender Stand erzeugt Befund
    v_res := immo_save_reading(jsonb_build_object('register_id', v_r, 'reading_date', '2025-03-31', 'value', 50));
    IF NOT EXISTS (SELECT 1 FROM compliance_findings_immo f JOIN compliance_rules_immo r ON r.id = f.rule_id WHERE r.code IN ('READING-BELOW-PREVIOUS','IMPLAUSIBLE-OVERFLOW') AND f.status_code = 'open') THEN
        RAISE EXCEPTION 'Befund Stand fällt fehlt: %', v_res;
    END IF;

    -- Rundgang
    v_res := immo_create_reading_round(jsonb_build_object('building_id', v_b, 'key_date', '2024-12-31'));
    v_round := (SELECT max(id) FROM reading_rounds_immo WHERE building_id = v_b);
    IF v_round IS NULL THEN RAISE EXCEPTION 'Rundgang fehlt: %', v_res; END IF;
    v_res := immo_get_reading_round(jsonb_build_object('round_id', v_round));
    IF v_res IS NULL THEN RAISE EXCEPTION 'Rundgang lesen'; END IF;

    -- Fotovorschlag ablehnen
    v_prop := immo_create_reading_proposal(jsonb_build_object('round_id', v_round, 'recognized_meter_no', 'T-202-1', 'building_id', v_b,
        'values', jsonb_build_array(jsonb_build_object('value', 230, 'key_date', '2025-06-30', 'unit_code', 'm3', 'confidence', 0.95))));
    SELECT min(id) INTO v_val FROM reading_proposal_values_immo;
    IF v_val IS NULL THEN RAISE EXCEPTION 'Vorschlagswert fehlt: %', v_prop; END IF;
    v_res := immo_reading_proposal_reject(v_val, NULL, 'unleserlich');
    PERFORM pg_temp.expect_fail(format('SELECT immo_reading_proposal_reject(%s, NULL, NULL)', v_val), 'IMMO_NOT_OPEN');
    RAISE NOTICE 'OK 202-p1-ablesung-erfassen';
END
$$;
ROLLBACK;
