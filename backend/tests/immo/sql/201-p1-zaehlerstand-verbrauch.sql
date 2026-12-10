-- 201-p1-zaehlerstand-verbrauch.sql: Paket 1 Schritt A, Zählerstand und Verbrauch (immo_reading_cumulative, immo_point_consumption, immo_meter_tree)
-- Frei erfundene Daten (Mustermann, Beispiel GmbH); Rechenbeispiele nach Entwurf 20 (A1, A12) und den Beständen auf den Cent.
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
    v_b integer; v_p integer; v_d integer; v_r integer; v_c jsonb;
    v_main integer; v_k1 integer; v_k2 integer; v_k3 integer; v_rest integer; v_gas integer; v_inc integer; v_tank integer; v_dd integer; v_py integer;
    v_dev1 integer; v_dev2 integer; v_x integer; v_y integer;
BEGIN
    INSERT INTO buildings_immo (code, name, building_type_code, valid_from) VALUES ('P1-201', 'Haus 201', 'apartment_building', DATE '2020-01-01') RETURNING id INTO v_b;

    -- A: einfache Messstelle: exakter Treffer, Interpolation, keine Ablesung, Hochrechnung
    INSERT INTO meter_points_immo (name, medium_code, unit_code, building_id, valid_from, estimate_method_code) VALUES ('Strom linear', 'electricity', 'kwh', v_b, DATE '2020-01-01', 'linear') RETURNING id INTO v_p;
    INSERT INTO meter_devices_immo (meter_point_id, serial_no, factor, digits, valid_from) VALUES (v_p, 'T-201-1', 1, 5, DATE '2020-01-01') RETURNING id INTO v_d;
    INSERT INTO meter_registers_immo (device_id, register_type_code, unit_code, is_primary, valid_from) VALUES (v_d, 'total', 'kwh', true, DATE '2020-01-01') RETURNING id INTO v_r;
    v_c := immo_reading_cumulative(v_r, DATE '2024-03-01');
    IF v_c ->> 'basis' <> 'none' OR (v_c ->> 'value') IS NOT NULL THEN RAISE EXCEPTION 'ohne Ablesung: %', v_c; END IF;
    IF NOT (v_c -> 'findings') @> '"reading_missing_at_key_date"' THEN RAISE EXCEPTION 'Befund fehlt: %', v_c; END IF;
    INSERT INTO meter_readings_immo (meter_point_id, device_id, register_id, reading_date, value, unit_code) VALUES (v_p, v_d, v_r, DATE '2023-12-31', 1000, 'kwh');
    INSERT INTO meter_readings_immo (meter_point_id, device_id, register_id, reading_date, value, unit_code) VALUES (v_p, v_d, v_r, DATE '2024-12-31', 2000, 'kwh');
    v_c := immo_reading_cumulative(v_r, DATE '2024-12-31');
    IF v_c ->> 'basis' <> 'reading' OR (v_c ->> 'is_estimated')::boolean THEN RAISE EXCEPTION 'exakt: %', v_c; END IF;
    PERFORM pg_temp.eq('exakt', (v_c ->> 'value')::numeric, 2000);
    v_c := immo_reading_cumulative(v_r, DATE '2024-07-01');   -- 183 von 366 Tagen
    IF v_c ->> 'basis' <> 'interpolated' OR NOT (v_c ->> 'is_estimated')::boolean THEN RAISE EXCEPTION 'interpoliert: %', v_c; END IF;
    PERFORM pg_temp.eq('interpoliert', (v_c ->> 'value')::numeric, 1000 + 1000 * 183.0 / 366.0);
    -- Hochrechnung nach der letzten Ablesung: Tagesverbrauch 1000/366
    v_c := immo_reading_cumulative(v_r, DATE '2025-03-31');   -- 90 Tage danach
    IF v_c ->> 'basis' <> 'extrapolated' THEN RAISE EXCEPTION 'Hochrechnung: %', v_c; END IF;
    PERFORM pg_temp.eq('Hochrechnung', (v_c ->> 'value')::numeric, 2000 + 1000.0 / 366 * 90);
    IF NOT (v_c -> 'findings') @> '"extrapolated_over_days"' THEN RAISE EXCEPTION 'Befund 60 Tage fehlt: %', v_c; END IF;
    IF (v_c ->> 'days_extrapolated')::integer <> 90 THEN RAISE EXCEPTION 'Tage: %', v_c; END IF;
    -- vor der ersten Ablesung (kurz): ohne Befund
    v_c := immo_reading_cumulative(v_r, DATE '2023-12-21');
    IF v_c ->> 'basis' <> 'extrapolated' OR (v_c -> 'findings') @> '"extrapolated_over_days"' THEN RAISE EXCEPTION 'vor erster Ablesung: %', v_c; END IF;
    PERFORM pg_temp.eq('vorher', (v_c ->> 'value')::numeric, 1000 - 1000.0 / 366 * 10);
    -- Verbrauch 2024 aus Zählwerk
    v_c := immo_point_consumption(v_p, DATE '2024-01-01', DATE '2024-12-31');
    PERFORM pg_temp.eq('Verbrauch 2024', (v_c ->> 'quantity')::numeric, 1000);
    IF v_c ->> 'basis' <> 'reading' OR (v_c ->> 'is_estimated')::boolean THEN RAISE EXCEPTION 'Basis 2024: %', v_c; END IF;
    PERFORM pg_temp.eq('kWh', (v_c ->> 'quantity_kwh')::numeric, 1000);

    -- B: Überlauf (fünfstellig) und Zählerwechsel (A12)
    INSERT INTO meter_points_immo (name, medium_code, unit_code, building_id, valid_from) VALUES ('Strom Wechsel', 'electricity', 'kwh', v_b, DATE '2018-01-01') RETURNING id INTO v_x;
    INSERT INTO meter_devices_immo (meter_point_id, serial_no, factor, digits, valid_from, valid_to) VALUES (v_x, 'T-201-A', 1, 5, DATE '2018-01-01', DATE '2019-06-30') RETURNING id INTO v_dev1;
    INSERT INTO meter_devices_immo (meter_point_id, serial_no, factor, digits, valid_from) VALUES (v_x, 'T-201-B', 1, 5, DATE '2019-07-01') RETURNING id INTO v_dev2;
    INSERT INTO meter_readings_immo (meter_point_id, device_id, reading_date, value) VALUES (v_x, v_dev1, DATE '2018-12-31', 90000);
    INSERT INTO meter_readings_immo (meter_point_id, device_id, reading_date, value) VALUES (v_x, v_dev1, DATE '2019-03-31', 99500);
    INSERT INTO meter_readings_immo (meter_point_id, device_id, reading_date, value) VALUES (v_x, v_dev1, DATE '2019-05-31', 120);       -- Überlauf: +620
    INSERT INTO meter_readings_immo (meter_point_id, device_id, reading_date, value, reading_kind_code) VALUES (v_x, v_dev1, DATE '2019-06-30', 500, 'removal_end');   -- +380
    INSERT INTO meter_readings_immo (meter_point_id, device_id, reading_date, value, reading_kind_code) VALUES (v_x, v_dev2, DATE '2019-07-01', 4555, 'install_start');  -- 0
    INSERT INTO meter_readings_immo (meter_point_id, device_id, reading_date, value) VALUES (v_x, v_dev2, DATE '2019-12-31', 5055);                                      -- +500
    v_c := immo_point_consumption(v_x, DATE '2019-01-01', DATE '2019-12-31');
    -- Stand 31.12.2018: 90000; Stand 31.12.2019: 90000 + 9500 + 620 + 380 + 0 + 500 = 101000
    PERFORM pg_temp.eq('Zählerwechsel und Überlauf', (v_c ->> 'quantity')::numeric, 11000);
    -- fallender Stand ohne bekannte Stellenzahl: übersprungen, nie ein Überlauf
    INSERT INTO meter_points_immo (name, medium_code, unit_code, building_id, valid_from) VALUES ('Strom ohne Stellen', 'electricity', 'kwh', v_b, DATE '2018-01-01') RETURNING id INTO v_y;
    INSERT INTO meter_devices_immo (meter_point_id, serial_no, factor, valid_from) VALUES (v_y, 'T-201-C', 1, DATE '2018-01-01');
    INSERT INTO meter_readings_immo (meter_point_id, reading_date, value) VALUES (v_y, DATE '2024-01-31', 5000);
    INSERT INTO meter_readings_immo (meter_point_id, reading_date, value) VALUES (v_y, DATE '2024-02-29', 150);       -- Tippfehler
    INSERT INTO meter_readings_immo (meter_point_id, reading_date, value) VALUES (v_y, DATE '2024-03-31', 5300);
    v_c := immo_point_consumption(v_y, DATE '2024-02-01', DATE '2024-03-31');
    PERFORM pg_temp.eq('fallender Stand übersprungen', (v_c ->> 'quantity')::numeric, 300);
    IF (SELECT count(*) FROM immo_reading_series(v_y) WHERE skipped AND why = 'below_previous') <> 1 THEN RAISE EXCEPTION 'Kennzeichnung übersprungen fehlt'; END IF;

    -- C: Rest = Hauptzähler minus Zwischenzähler (A1) mit Skalierung (Profil replica 42 Tage, legal 43 Tage)
    INSERT INTO meter_points_immo (name, medium_code, unit_code, building_id, valid_from) VALUES ('Haupt', 'electricity', 'kwh', v_b, DATE '2024-01-01') RETURNING id INTO v_main;
    INSERT INTO meter_readings_immo (meter_point_id, reading_date, period_from, value, reading_kind_code) VALUES (v_main, DATE '2024-12-31', DATE '2024-01-01', 19907, 'period_total');
    INSERT INTO meter_points_immo (name, medium_code, unit_code, building_id, valid_from, estimate_method_code, estimate_params) VALUES ('Sub Süd', 'electricity', 'kwh', v_b, DATE '2024-01-01', 'scale_to_period', '{"days_override":42,"target_days":365}') RETURNING id INTO v_k1;
    INSERT INTO meter_points_immo (name, medium_code, unit_code, building_id, valid_from, estimate_method_code, estimate_params) VALUES ('Sub Nord', 'electricity', 'kwh', v_b, DATE '2024-01-01', 'scale_to_period', '{"days_override":42,"target_days":365}') RETURNING id INTO v_k2;
    INSERT INTO meter_points_immo (name, medium_code, unit_code, building_id, valid_from, estimate_method_code, estimate_params) VALUES ('Sub DG', 'electricity', 'kwh', v_b, DATE '2024-01-01', 'scale_to_period', '{"days_override":42,"target_days":365}') RETURNING id INTO v_k3;
    INSERT INTO meter_readings_immo (meter_point_id, reading_date, value) VALUES (v_k1, DATE '2025-10-15', 75208), (v_k1, DATE '2025-11-27', 75653);
    INSERT INTO meter_readings_immo (meter_point_id, reading_date, value) VALUES (v_k2, DATE '2025-10-15', 1929), (v_k2, DATE '2025-11-27', 1973);
    INSERT INTO meter_readings_immo (meter_point_id, reading_date, value) VALUES (v_k3, DATE '2025-10-15', 33058), (v_k3, DATE '2025-11-27', 33367);
    INSERT INTO meter_points_immo (name, medium_code, unit_code, building_id, valid_from, point_kind_code, negative_policy_code) VALUES ('Rest', 'electricity', 'kwh', v_b, DATE '2024-01-01', 'virtual', 'warn') RETURNING id INTO v_rest;
    INSERT INTO meter_terms_immo (parent_point_id, child_point_id, coefficient, valid_from) VALUES (v_rest, v_main, 1, DATE '2024-01-01'), (v_rest, v_k1, -1, DATE '2024-01-01'), (v_rest, v_k2, -1, DATE '2024-01-01'), (v_rest, v_k3, -1, DATE '2024-01-01');
    v_c := immo_point_consumption(v_k1, DATE '2024-01-01', DATE '2024-12-31', '{"profile":"replica"}');
    PERFORM pg_temp.eq('Sub Süd replica', (v_c ->> 'quantity')::numeric, 3867.26, 0.01);
    IF NOT (v_c -> 'findings') @> '"estimated_reading_used"' THEN RAISE EXCEPTION 'Befund Ablesung aus 2025 fehlt: %', v_c; END IF;
    v_c := immo_point_consumption(v_k1, DATE '2024-01-01', DATE '2024-12-31', '{"profile":"legal"}');
    PERFORM pg_temp.eq('Sub Süd legal 43 Tage', (v_c ->> 'quantity')::numeric, 445.0 / 43 * 365, 0.01);
    v_c := immo_point_consumption(v_rest, DATE '2024-01-01', DATE '2024-12-31', '{"profile":"replica"}');
    PERFORM pg_temp.eq('Rest replica', (v_c ->> 'quantity')::numeric, 12972.00, 0.01);
    IF NOT (v_c -> 'findings') @> '"residual_pct_high"' THEN RAISE EXCEPTION 'residual_pct_high fehlt: %', v_c; END IF;
    PERFORM pg_temp.eq('Restanteil', (v_c ->> 'residual_pct')::numeric, 65.16, 0.01);
    IF jsonb_array_length(v_c -> 'terms') <> 4 THEN RAISE EXCEPTION 'Terme: %', v_c; END IF;
    -- negativer Rest: Hauptzähler zu klein
    UPDATE meter_readings_immo SET value = 5000 WHERE meter_point_id = v_main AND reading_kind_code = 'period_total';
    v_c := immo_point_consumption(v_rest, DATE '2024-01-01', DATE '2024-12-31', '{"profile":"replica"}');
    PERFORM pg_temp.eq('negativer Rest warn', (v_c ->> 'quantity')::numeric, 0);
    IF NOT (v_c -> 'findings') @> '"negative_residual"' THEN RAISE EXCEPTION 'negative_residual fehlt: %', v_c; END IF;
    UPDATE meter_points_immo SET negative_policy_code = 'clamp' WHERE id = v_rest;
    v_c := immo_point_consumption(v_rest, DATE '2024-01-01', DATE '2024-12-31', '{"profile":"replica"}');
    PERFORM pg_temp.eq('negativer Rest clamp', (v_c ->> 'quantity')::numeric, 0);
    IF (v_c -> 'findings') @> '"negative_residual"' THEN RAISE EXCEPTION 'clamp ohne Befund: %', v_c; END IF;
    UPDATE meter_points_immo SET negative_policy_code = 'error' WHERE id = v_rest;
    PERFORM pg_temp.expect_fail(format($q$SELECT immo_point_consumption(%s, DATE '2024-01-01', DATE '2024-12-31', '{"profile":"replica"}')$q$, v_rest), 'IMMO_NEGATIVE_RESIDUAL');

    -- D: Gas in m3 mit Umrechnung (Heizwert mal Zustandszahl), Einheit bleibt in der Rohmenge
    INSERT INTO meter_points_immo (name, medium_code, unit_code, building_id, valid_from) VALUES ('Gas', 'gas', 'm3', v_b, DATE '2020-01-01') RETURNING id INTO v_gas;
    INSERT INTO meter_readings_immo (meter_point_id, reading_date, value) VALUES (v_gas, DATE '2023-12-31', 1000), (v_gas, DATE '2024-12-31', 3000);
    v_c := immo_point_consumption(v_gas, DATE '2024-01-01', DATE '2024-12-31');
    PERFORM pg_temp.eq('Gas m3', (v_c ->> 'quantity')::numeric, 2000);
    IF (v_c ->> 'quantity_kwh') IS NOT NULL OR NOT (v_c -> 'findings') @> '"gas_conversion_missing"' THEN RAISE EXCEPTION 'Gas ohne Umrechnung: %', v_c; END IF;
    INSERT INTO meter_conversions_immo (meter_point_id, target_unit_code, calorific_value, state_factor, valid_from) VALUES (v_gas, 'kwh', 10.0, 0.9635, DATE '2020-01-01');
    v_c := immo_point_consumption(v_gas, DATE '2024-01-01', DATE '2024-12-31');
    PERFORM pg_temp.eq('Gas kWh', (v_c ->> 'quantity_kwh')::numeric, 2000 * 10.0 * 0.9635, 0.01);

    -- E: Ereigniszähler, Tank, Gradtage, Vorjahr
    INSERT INTO meter_points_immo (name, medium_code, unit_code, building_id, valid_from, measure_mode_code) VALUES ('Müll', 'waste', 'piece', v_b, DATE '2020-01-01', 'increment') RETURNING id INTO v_inc;
    INSERT INTO meter_readings_immo (meter_point_id, reading_date, period_from, value) VALUES (v_inc, DATE '2024-06-30', DATE '2024-01-01', 26), (v_inc, DATE '2024-12-31', DATE '2024-07-01', 20), (v_inc, DATE '2025-03-31', DATE '2025-01-01', 90);
    v_c := immo_point_consumption(v_inc, DATE '2024-01-01', DATE '2024-12-31');
    PERFORM pg_temp.eq('Ereigniszähler', (v_c ->> 'quantity')::numeric, 46);
    v_c := immo_point_consumption(v_inc, DATE '2024-04-01', DATE '2024-06-30');
    PERFORM pg_temp.eq('Ereigniszähler anteilig', (v_c ->> 'quantity')::numeric, 26.0 * 91 / 182);
    INSERT INTO meter_points_immo (name, medium_code, unit_code, building_id, valid_from, measure_mode_code) VALUES ('Tank', 'oil', 'l', v_b, DATE '2020-01-01', 'stock') RETURNING id INTO v_tank;
    INSERT INTO meter_readings_immo (meter_point_id, reading_date, value) VALUES (v_tank, DATE '2023-12-31', 1500), (v_tank, DATE '2024-12-31', 800);
    INSERT INTO cost_items_immo (cost_type_code, building_id, source_point_id, invoice_date, period_from, period_to, amount_gross, quantity, quantity_unit_code, status_code)
        VALUES ('heating_fuel', v_b, v_tank, DATE '2024-03-15', DATE '2024-03-15', DATE '2024-03-15', 2000, 2500, 'l', 'confirmed');
    v_c := immo_point_consumption(v_tank, DATE '2024-01-01', DATE '2024-12-31');
    PERFORM pg_temp.eq('Tank', (v_c ->> 'quantity')::numeric, 1500 + 2500 - 800);
    -- Gradtage: Verbrauch im Winter, Hochrechnung auf Tage mit hohem Anteil
    INSERT INTO meter_points_immo (name, medium_code, unit_code, building_id, valid_from, estimate_method_code) VALUES ('Gradtage', 'gas', 'kwh', v_b, DATE '2020-01-01', 'degree_days') RETURNING id INTO v_dd;
    INSERT INTO meter_readings_immo (meter_point_id, reading_date, value) VALUES (v_dd, DATE '2024-01-31', 1000), (v_dd, DATE '2024-02-29', 1170);   -- Februar: 150 Promille -> 170 kWh
    v_c := immo_reading_cum_core(v_dd, NULL, DATE '2024-03-31', '{}');   -- März: 130 Promille
    PERFORM pg_temp.eq('Gradtage März', (v_c ->> 'value')::numeric, 1170 + 170.0 / 150 * 130, 0.01);
    -- Vorjahr: Verbrauch desselben Zeitraums des Vorjahres
    INSERT INTO meter_points_immo (name, medium_code, unit_code, building_id, valid_from, estimate_method_code) VALUES ('Vorjahr', 'electricity', 'kwh', v_b, DATE '2020-01-01', 'prior_year') RETURNING id INTO v_py;
    INSERT INTO meter_readings_immo (meter_point_id, reading_date, value) VALUES (v_py, DATE '2023-01-01', 0), (v_py, DATE '2023-07-01', 600), (v_py, DATE '2024-01-01', 1000);
    v_c := immo_reading_cum_core(v_py, NULL, DATE '2024-07-01', '{}');   -- nach der letzten Ablesung: wie 2023-01-01..2023-07-01 = 600
    PERFORM pg_temp.eq('Vorjahr', (v_c ->> 'value')::numeric, 1000 + 600, 0.01);

    -- F: Zählerbaum
    v_c := immo_meter_tree(v_rest, DATE '2024-06-01');
    IF jsonb_array_length(v_c #> '{tree,0,children}') <> 4 THEN RAISE EXCEPTION 'Baum: %', v_c; END IF;
    v_c := immo_meter_tree(NULL, DATE '2024-06-01', NULL, v_b);
    IF jsonb_array_length(v_c -> 'tree') < 5 THEN RAISE EXCEPTION 'Wurzeln des Hauses: %', v_c; END IF;

    -- G: Fehlerfälle
    PERFORM pg_temp.expect_fail($q$SELECT immo_reading_cumulative(999999, DATE '2024-01-01')$q$, 'IMMO_NOT_FOUND');
    PERFORM pg_temp.expect_fail($q$SELECT immo_reading_cumulative(NULL, DATE '2024-01-01')$q$, 'IMMO_PARAM');
    PERFORM pg_temp.expect_fail(format($q$SELECT immo_reading_cumulative(%s, NULL)$q$, v_r), 'IMMO_PARAM');
    PERFORM pg_temp.expect_fail($q$SELECT immo_point_consumption(999999, DATE '2024-01-01', DATE '2024-12-31')$q$, 'IMMO_NOT_FOUND');
    PERFORM pg_temp.expect_fail(format($q$SELECT immo_point_consumption(%s, DATE '2024-12-31', DATE '2024-01-01')$q$, v_p), 'IMMO_PARAM');
    PERFORM pg_temp.expect_fail(format($q$SELECT immo_point_consumption(%s, DATE '2024-01-01', DATE '2024-12-31', '{"profile":"x"}')$q$, v_p), 'IMMO_PARAM');
    -- Zyklus im Zählerbaum: Laufzeitsicherung
    INSERT INTO meter_points_immo (name, medium_code, unit_code, building_id, valid_from, point_kind_code) VALUES ('Zyklus A', 'electricity', 'kwh', v_b, DATE '2024-01-01', 'virtual') RETURNING id INTO v_x;
    INSERT INTO meter_points_immo (name, medium_code, unit_code, building_id, valid_from, point_kind_code) VALUES ('Zyklus B', 'electricity', 'kwh', v_b, DATE '2024-01-01', 'virtual') RETURNING id INTO v_y;
    INSERT INTO meter_terms_immo (parent_point_id, child_point_id, coefficient, valid_from) VALUES (v_x, v_y, 1, DATE '2024-01-01'), (v_y, v_x, 1, DATE '2024-01-01');
    PERFORM pg_temp.expect_fail(format($q$SELECT immo_point_consumption(%s, DATE '2024-01-01', DATE '2024-12-31')$q$, v_x), 'IMMO_CYCLE');
    RAISE NOTICE 'OK 201-p1-zaehlerstand-verbrauch';
END
$$;
ROLLBACK;
