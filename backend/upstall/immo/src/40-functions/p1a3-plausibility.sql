-- ============================================================================
-- Paket 1, Schritt A: Plausibilität (Regelfunktionen für Ablesung, Verbrauch, Gerät, Tarif) und immo_plausibility
--
-- Aufbau: Die Prüfungen sind Regelfunktionen der Rechtsprüfung (Signatur (bigint, jsonb) liefert jsonb-Liste), also laufen sie über
-- immo_compliance_run: Fingerabdruck, Dublettenschutz, automatisches Auflösen und Bestätigung mit Begründung stammen aus dem
-- Plattformpaket. immo_plausibility(scope, id) ist die Eintrittsfunktion je Bereich. Schwellen stehen in plausibility_rules_immo
-- (Daten); ohne Regelzeile oder bei abgeschalteter Regel gibt es keine Prüfung. Keine Prüfung ändert je eine Ablesung.
--
-- Zeitraum der Verbrauchsprüfungen: Kontext 'from' und 'to'; ohne Angabe das letzte volle Kalenderjahr.
-- ============================================================================

-- Zeitraum aus dem Kontext (from, to) oder das vorige Kalenderjahr
CREATE OR REPLACE FUNCTION immo_p1_period(p_ctx jsonb, OUT p_from date, OUT p_to date) LANGUAGE plpgsql STABLE AS $$
BEGIN
    p_from := immo_try_date(p_ctx ->> 'from');
    p_to := immo_try_date(p_ctx ->> 'to');
    IF p_from IS NULL OR p_to IS NULL THEN
        p_from := (date_trunc('year', CURRENT_DATE) - interval '1 year')::date;
        p_to := (date_trunc('year', CURRENT_DATE) - interval '1 day')::date;
    END IF;
END
$$;

-- Verbrauch einer Messstelle ohne Rohfehler: bei Fehler Fehlercode statt Ausnahme
CREATE OR REPLACE FUNCTION immo_p1_consumption_safe(p_point integer, p_from date, p_to date, p_opts jsonb DEFAULT '{}'::jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
BEGIN
    RETURN immo_point_consumption(p_point, p_from, p_to, p_opts);
EXCEPTION WHEN OTHERS THEN
    IF SQLERRM = 'IMMO_NEGATIVE_RESIDUAL' THEN
        RETURN jsonb_build_object('quantity', 0, 'findings', jsonb_build_array('negative_residual'), 'error', SQLERRM);
    END IF;
    RETURN jsonb_build_object('quantity', NULL, 'findings', '[]'::jsonb, 'error', SQLERRM);
END
$$;

-- gemeinsamer Rumpf der Regeln, die einen Befundcode der Verbrauchsberechnung einer Messstelle ausweisen
CREATE OR REPLACE FUNCTION immo_p1_point_code_rule(p_id bigint, p_ctx jsonb, p_code text, p_text text) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
DECLARE
    v_from date; v_to date; v_c jsonb; v_pt meter_points_immo%ROWTYPE;
BEGIN
    IF NOT immo_plaus_active(p_code) THEN RETURN '[]'::jsonb; END IF;
    SELECT * INTO v_pt FROM meter_points_immo WHERE id = p_id;
    IF NOT FOUND THEN RETURN '[]'::jsonb; END IF;
    SELECT p_from, p_to INTO v_from, v_to FROM immo_p1_period(p_ctx);
    v_c := immo_p1_consumption_safe(p_id::integer, v_from, v_to, jsonb_build_object('profile', COALESCE(p_ctx ->> 'profile', 'legal')));
    IF NOT (COALESCE(v_c -> 'findings', '[]'::jsonb) @> to_jsonb(p_code)) THEN RETURN '[]'::jsonb; END IF;
    RETURN jsonb_build_array(jsonb_build_object(
        'message', p_text || ': ' || v_pt.name || ' (' || to_char(v_from, 'DD.MM.YYYY') || ' bis ' || to_char(v_to, 'DD.MM.YYYY') || ')',
        'details', jsonb_build_object('meter_point_id', p_id, 'from', v_from, 'to', v_to, 'consumption', v_c),
        'fingerprint_parts', v_from::text || v_to::text, 'meter_point_id', p_id, 'period_from', v_from, 'period_to', v_to));
END
$$;

CREATE OR REPLACE FUNCTION immo_rule_negative_residual(p_id bigint, p_ctx jsonb) RETURNS jsonb LANGUAGE sql STABLE AS $$
    SELECT immo_p1_point_code_rule(p_id, p_ctx, 'negative_residual', 'Die Unterzähler zeigen zusammen mehr Verbrauch als der Hauptzähler; bitte die Ablesungen prüfen')
$$;
CREATE OR REPLACE FUNCTION immo_rule_residual_pct_high(p_id bigint, p_ctx jsonb) RETURNS jsonb LANGUAGE sql STABLE AS $$
    SELECT immo_p1_point_code_rule(p_id, p_ctx, 'residual_pct_high', 'Der Restverbrauch ist hoch (enthält Allgemeinverbrauch, Verluste und Messdifferenzen)')
$$;
CREATE OR REPLACE FUNCTION immo_rule_gas_conversion_missing(p_id bigint, p_ctx jsonb) RETURNS jsonb LANGUAGE sql STABLE AS $$
    SELECT immo_p1_point_code_rule(p_id, p_ctx, 'gas_conversion_missing', 'Umrechnung in kWh fehlt')
$$;
CREATE OR REPLACE FUNCTION immo_rule_extrapolated_over_days(p_id bigint, p_ctx jsonb) RETURNS jsonb LANGUAGE sql STABLE AS $$
    SELECT immo_p1_point_code_rule(p_id, p_ctx, 'extrapolated_over_days', 'Der Stand wurde über mehr als die Schwelle an Tagen hochgerechnet')
$$;
CREATE OR REPLACE FUNCTION immo_rule_reading_missing_at_key_date(p_id bigint, p_ctx jsonb) RETURNS jsonb LANGUAGE sql STABLE AS $$
    SELECT immo_p1_point_code_rule(p_id, p_ctx, 'reading_missing_at_key_date', 'Zum Stichtag liegt kein Stand vor')
$$;

-- Verbrauch weicht vom Vorjahreszeitraum ab
CREATE OR REPLACE FUNCTION immo_rule_consumption_deviation_prior_year(p_id bigint, p_ctx jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
DECLARE
    v_from date; v_to date; v_thr numeric := immo_plaus_threshold('consumption_deviation_prior_year'); v_a jsonb; v_b jsonb; v_dev numeric;
BEGIN
    IF v_thr IS NULL THEN RETURN '[]'::jsonb; END IF;
    SELECT p_from, p_to INTO v_from, v_to FROM immo_p1_period(p_ctx);
    v_a := immo_p1_consumption_safe(p_id::integer, v_from, v_to);
    v_b := immo_p1_consumption_safe(p_id::integer, (v_from - interval '1 year')::date, (v_to - interval '1 year')::date);
    IF (v_a ->> 'quantity') IS NULL OR (v_b ->> 'quantity') IS NULL OR (v_b ->> 'quantity')::numeric = 0 THEN RETURN '[]'::jsonb; END IF;
    v_dev := ((v_a ->> 'quantity')::numeric - (v_b ->> 'quantity')::numeric) / (v_b ->> 'quantity')::numeric * 100;
    IF abs(v_dev) <= v_thr THEN RETURN '[]'::jsonb; END IF;
    RETURN jsonb_build_array(jsonb_build_object('message', format('Verbrauch weicht um %s Prozent vom Vorjahreszeitraum ab', round(v_dev, 1)),
        'details', jsonb_build_object('current', v_a ->> 'quantity', 'prior', v_b ->> 'quantity', 'deviation_pct', round(v_dev, 2), 'threshold_pct', v_thr),
        'fingerprint_parts', v_from::text, 'meter_point_id', p_id, 'period_from', v_from, 'period_to', v_to));
END
$$;

-- Einheit vermietet, aber kein Verbrauch
CREATE OR REPLACE FUNCTION immo_rule_zero_consumption_occupied(p_id bigint, p_ctx jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
DECLARE
    v_pt meter_points_immo%ROWTYPE; v_from date; v_to date; v_c jsonb;
BEGIN
    IF NOT immo_plaus_active('zero_consumption_occupied') THEN RETURN '[]'::jsonb; END IF;
    SELECT * INTO v_pt FROM meter_points_immo WHERE id = p_id;
    IF NOT FOUND OR v_pt.unit_id IS NULL OR v_pt.point_kind_code = 'virtual' THEN RETURN '[]'::jsonb; END IF;
    SELECT p_from, p_to INTO v_from, v_to FROM immo_p1_period(p_ctx);
    IF NOT (COALESCE((SELECT o.is_let FROM occupancy_statuses_immo o WHERE o.code = immo_unit_status(v_pt.unit_id, v_from)), false)
            AND COALESCE((SELECT o.is_let FROM occupancy_statuses_immo o WHERE o.code = immo_unit_status(v_pt.unit_id, v_to)), false)) THEN RETURN '[]'::jsonb; END IF;
    v_c := immo_p1_consumption_safe(p_id::integer, v_from, v_to);
    IF (v_c ->> 'quantity') IS NULL OR (v_c ->> 'quantity')::numeric <> 0 THEN RETURN '[]'::jsonb; END IF;
    RETURN jsonb_build_array(jsonb_build_object('message', 'Die Einheit ist vermietet, der Zähler zeigt keinen Verbrauch: ' || v_pt.name, 'details', jsonb_build_object('meter_point_id', p_id),
        'fingerprint_parts', v_from::text, 'meter_point_id', p_id, 'unit_id', v_pt.unit_id, 'period_from', v_from, 'period_to', v_to));
END
$$;

-- Einheit leer, aber Verbrauch: der Anteil trägt der Eigentümer
CREATE OR REPLACE FUNCTION immo_rule_consumption_while_vacant(p_id bigint, p_ctx jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
DECLARE
    v_pt meter_points_immo%ROWTYPE; v_from date; v_to date; v_c jsonb;
BEGIN
    IF NOT immo_plaus_active('consumption_while_vacant') THEN RETURN '[]'::jsonb; END IF;
    SELECT * INTO v_pt FROM meter_points_immo WHERE id = p_id;
    IF NOT FOUND OR v_pt.unit_id IS NULL OR v_pt.point_kind_code = 'virtual' THEN RETURN '[]'::jsonb; END IF;
    SELECT p_from, p_to INTO v_from, v_to FROM immo_p1_period(p_ctx);
    IF NOT (COALESCE((SELECT o.counts_as_vacancy FROM occupancy_statuses_immo o WHERE o.code = immo_unit_status(v_pt.unit_id, v_from)), false)
            AND COALESCE((SELECT o.counts_as_vacancy FROM occupancy_statuses_immo o WHERE o.code = immo_unit_status(v_pt.unit_id, v_to)), false)) THEN RETURN '[]'::jsonb; END IF;
    v_c := immo_p1_consumption_safe(p_id::integer, v_from, v_to);
    IF (v_c ->> 'quantity') IS NULL OR (v_c ->> 'quantity')::numeric <= 0 THEN RETURN '[]'::jsonb; END IF;
    RETURN jsonb_build_array(jsonb_build_object('message', 'Die Einheit steht leer, der Zähler zeigt Verbrauch: ' || v_pt.name, 'details', jsonb_build_object('meter_point_id', p_id, 'quantity', v_c ->> 'quantity'),
        'fingerprint_parts', v_from::text, 'meter_point_id', p_id, 'unit_id', v_pt.unit_id, 'period_from', v_from, 'period_to', v_to));
END
$$;

-- Bandbreiten je m2 und je Person: Grenzen stehen als Daten in params der Regelzeile (min, max, metric); ohne Pflege ist die Regel aus
CREATE OR REPLACE FUNCTION immo_p1_band_rule(p_id bigint, p_ctx jsonb, p_code text, p_default_metric text) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
DECLARE
    v_r plausibility_rules_immo%ROWTYPE; v_pt meter_points_immo%ROWTYPE; v_from date; v_to date; v_c jsonb; v_metric text; v_m numeric; v_spec numeric; v_min numeric; v_max numeric;
BEGIN
    SELECT * INTO v_r FROM plausibility_rules_immo r WHERE r.code = p_code AND r.is_active ORDER BY r.valid_from DESC LIMIT 1;
    IF NOT FOUND OR v_r.params IS NULL OR NOT jsonb_exists(v_r.params, 'min') AND NOT jsonb_exists(v_r.params, 'max') THEN RETURN '[]'::jsonb; END IF;
    IF v_r.medium_code IS NOT NULL THEN
        SELECT * INTO v_pt FROM meter_points_immo WHERE id = p_id;
        IF v_pt.medium_code IS DISTINCT FROM v_r.medium_code THEN RETURN '[]'::jsonb; END IF;
    ELSE
        SELECT * INTO v_pt FROM meter_points_immo WHERE id = p_id;
    END IF;
    IF NOT FOUND OR v_pt.unit_id IS NULL THEN RETURN '[]'::jsonb; END IF;
    SELECT p_from, p_to INTO v_from, v_to FROM immo_p1_period(p_ctx);
    v_metric := COALESCE(v_r.params ->> 'metric', p_default_metric);
    v_m := immo_metric_value(v_metric, v_to, v_pt.unit_id);
    IF v_m IS NULL OR v_m = 0 THEN RETURN '[]'::jsonb; END IF;
    v_c := immo_p1_consumption_safe(p_id::integer, v_from, v_to);
    IF (v_c ->> 'quantity') IS NULL THEN RETURN '[]'::jsonb; END IF;
    v_spec := (v_c ->> 'quantity')::numeric / v_m;
    v_min := (v_r.params ->> 'min')::numeric; v_max := (v_r.params ->> 'max')::numeric;
    IF (v_min IS NULL OR v_spec >= v_min) AND (v_max IS NULL OR v_spec <= v_max) THEN RETURN '[]'::jsonb; END IF;
    RETURN jsonb_build_array(jsonb_build_object('message', format('Spezifischer Verbrauch %s je %s liegt außerhalb der gepflegten Bandbreite', round(v_spec, 2), v_metric),
        'details', jsonb_build_object('specific', round(v_spec, 4), 'metric', v_metric, 'min', v_min, 'max', v_max, 'source', v_r.source),
        'fingerprint_parts', v_from::text, 'meter_point_id', p_id, 'unit_id', v_pt.unit_id, 'period_from', v_from, 'period_to', v_to));
END
$$;
CREATE OR REPLACE FUNCTION immo_rule_consumption_band_per_m2(p_id bigint, p_ctx jsonb) RETURNS jsonb LANGUAGE sql STABLE AS $$
    SELECT immo_p1_band_rule(p_id, p_ctx, 'consumption_band_per_m2', 'living_area')
$$;
CREATE OR REPLACE FUNCTION immo_rule_consumption_band_per_person(p_id bigint, p_ctx jsonb) RETURNS jsonb LANGUAGE sql STABLE AS $$
    SELECT immo_p1_band_rule(p_id, p_ctx, 'consumption_band_per_person', 'persons')
$$;

-- ---------------------------------------------------------------------------------------------------------------------
-- Ablesung
-- ---------------------------------------------------------------------------------------------------------------------

-- Zeile der Reihe zur Ablesung und Vorgängerzeile (nicht übersprungen)
CREATE OR REPLACE FUNCTION immo_p1_reading_context(p_id bigint) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
DECLARE
    v_m meter_readings_immo%ROWTYPE; v_cur record; v_prev record; v_first record; v_rate_last numeric; v_rate_hist numeric; v_ser jsonb;
BEGIN
    SELECT * INTO v_m FROM meter_readings_immo WHERE id = p_id;
    IF NOT FOUND THEN RETURN NULL; END IF;
    -- die Reihe wird einmal berechnet und dreimal gelesen
    SELECT COALESCE(jsonb_agg(to_jsonb(x)), '[]'::jsonb) INTO v_ser FROM immo_reading_series(v_m.meter_point_id, v_m.register_id) x;
    SELECT * INTO v_cur FROM jsonb_to_recordset(v_ser) AS s(rid bigint, rdate date, kind text, raw numeric, cum numeric, dev integer, est boolean, skipped boolean, why text) WHERE s.rid = p_id;
    IF NOT FOUND THEN RETURN jsonb_build_object('reading_id', p_id, 'in_series', false); END IF;
    SELECT * INTO v_prev FROM jsonb_to_recordset(v_ser) AS s(rid bigint, rdate date, kind text, raw numeric, cum numeric, dev integer, est boolean, skipped boolean, why text) WHERE NOT s.skipped AND s.rid <> p_id AND (s.rdate < v_cur.rdate OR (s.rdate = v_cur.rdate AND s.rid < p_id)) ORDER BY s.rdate DESC, s.rid DESC LIMIT 1;
    IF v_prev.rid IS NOT NULL THEN
        SELECT * INTO v_first FROM jsonb_to_recordset(v_ser) AS s(rid bigint, rdate date, kind text, raw numeric, cum numeric, dev integer, est boolean, skipped boolean, why text) WHERE NOT s.skipped AND s.rdate < v_prev.rdate ORDER BY s.rdate, s.rid LIMIT 1;
        IF v_cur.rdate > v_prev.rdate AND NOT v_cur.skipped THEN v_rate_last := (v_cur.cum - v_prev.cum) / (v_cur.rdate - v_prev.rdate); END IF;
        IF v_first.rid IS NOT NULL AND v_prev.rdate > v_first.rdate THEN v_rate_hist := (v_prev.cum - v_first.cum) / (v_prev.rdate - v_first.rdate); END IF;
    END IF;
    RETURN jsonb_build_object('reading_id', p_id, 'in_series', true, 'skipped', v_cur.skipped, 'why', v_cur.why, 'kind', v_cur.kind, 'date', v_cur.rdate, 'raw', v_cur.raw,
        'prev_id', v_prev.rid, 'prev_date', v_prev.rdate, 'prev_raw', v_prev.raw, 'rate_last', v_rate_last, 'rate_hist', v_rate_hist);
END
$$;

CREATE OR REPLACE FUNCTION immo_rule_reading_below_previous(p_id bigint, p_ctx jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
DECLARE v_c jsonb := immo_p1_reading_context(p_id); v_pt integer;
BEGIN
    IF NOT immo_plaus_active('reading_below_previous') OR v_c IS NULL OR v_c ->> 'why' IS DISTINCT FROM 'below_previous' THEN RETURN '[]'::jsonb; END IF;
    SELECT meter_point_id INTO v_pt FROM meter_readings_immo WHERE id = p_id;
    RETURN jsonb_build_array(jsonb_build_object('message', format('Der Stand %s ist kleiner als der vorherige Stand %s (kein Überlauf, kein Zählerwechsel)', v_c ->> 'raw', v_c ->> 'prev_raw'),
        'details', v_c, 'fingerprint_parts', 'below', 'meter_point_id', v_pt));
END
$$;

CREATE OR REPLACE FUNCTION immo_rule_implausible_overflow(p_id bigint, p_ctx jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
DECLARE v_c jsonb := immo_p1_reading_context(p_id); v_pt integer;
BEGIN
    IF NOT immo_plaus_active('implausible_overflow') OR v_c IS NULL OR v_c ->> 'why' IS DISTINCT FROM 'implausible_overflow' THEN RETURN '[]'::jsonb; END IF;
    SELECT meter_point_id INTO v_pt FROM meter_readings_immo WHERE id = p_id;
    RETURN jsonb_build_array(jsonb_build_object('message', format('Der Stand %s sinkt; ein Überlauf wäre nicht plausibel, vermutlich ein Tippfehler', v_c ->> 'raw'),
        'details', v_c, 'fingerprint_parts', 'overflow', 'meter_point_id', v_pt));
END
$$;

-- Sprung gegenüber dem bisherigen mittleren Tagesverbrauch (Schwelle in Prozent über dem Durchschnitt)
CREATE OR REPLACE FUNCTION immo_rule_reading_jump(p_id bigint, p_ctx jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
DECLARE
    v_c jsonb := immo_p1_reading_context(p_id); v_thr numeric := immo_plaus_threshold('reading_jump'); v_unit numeric := immo_plaus_threshold('reading_unit_mismatch'); v_ratio numeric; v_pt integer; v_f numeric;
BEGIN
    IF v_thr IS NULL OR v_c IS NULL OR (v_c ->> 'rate_last') IS NULL OR (v_c ->> 'rate_hist') IS NULL THEN RETURN '[]'::jsonb; END IF;
    IF (v_c ->> 'kind') IN ('install_start', 'correction_reset') OR (v_c ->> 'rate_hist')::numeric <= 0 THEN RETURN '[]'::jsonb; END IF;
    v_ratio := (v_c ->> 'rate_last')::numeric / (v_c ->> 'rate_hist')::numeric;
    -- Einheiten- oder Kommafehler hat eine eigene Regel
    IF v_unit IS NOT NULL THEN
        FOREACH v_f IN ARRAY ARRAY[10, 100, 1000]::numeric[] LOOP
            IF abs(v_ratio / v_f - 1) * 100 <= v_unit OR abs(v_ratio * v_f - 1) * 100 <= v_unit THEN RETURN '[]'::jsonb; END IF;
        END LOOP;
    END IF;
    IF v_ratio * 100 <= 100 + v_thr THEN RETURN '[]'::jsonb; END IF;
    SELECT meter_point_id INTO v_pt FROM meter_readings_immo WHERE id = p_id;
    RETURN jsonb_build_array(jsonb_build_object('message', format('Der Verbrauch seit der letzten Ablesung liegt beim %s-fachen des bisherigen Tagesdurchschnitts', round(v_ratio, 1)),
        'details', v_c || jsonb_build_object('ratio', round(v_ratio, 3), 'threshold_pct', v_thr), 'fingerprint_parts', 'jump', 'meter_point_id', v_pt));
END
$$;

-- Einheiten- oder Kommafehler (MWh statt kWh): Verbrauch weicht um etwa den Faktor 10, 100 oder 1000 vom Erwartungswert ab
CREATE OR REPLACE FUNCTION immo_rule_reading_unit_mismatch(p_id bigint, p_ctx jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
DECLARE
    v_c jsonb := immo_p1_reading_context(p_id); v_thr numeric := immo_plaus_threshold('reading_unit_mismatch'); v_ratio numeric; v_pt integer; v_f numeric; v_hit numeric;
BEGIN
    IF v_thr IS NULL OR v_c IS NULL OR (v_c ->> 'rate_last') IS NULL OR (v_c ->> 'rate_hist') IS NULL OR (v_c ->> 'rate_hist')::numeric <= 0 OR (v_c ->> 'rate_last')::numeric <= 0 THEN RETURN '[]'::jsonb; END IF;
    IF (v_c ->> 'kind') IN ('install_start', 'correction_reset') THEN RETURN '[]'::jsonb; END IF;
    v_ratio := (v_c ->> 'rate_last')::numeric / (v_c ->> 'rate_hist')::numeric;
    FOREACH v_f IN ARRAY ARRAY[10, 100, 1000]::numeric[] LOOP
        IF abs(v_ratio / v_f - 1) * 100 <= v_thr THEN v_hit := v_f; EXIT; END IF;
        IF abs(v_ratio * v_f - 1) * 100 <= v_thr THEN v_hit := 1 / v_f; EXIT; END IF;
    END LOOP;
    IF v_hit IS NULL THEN RETURN '[]'::jsonb; END IF;
    SELECT meter_point_id INTO v_pt FROM meter_readings_immo WHERE id = p_id;
    RETURN jsonb_build_array(jsonb_build_object('message', format('Der Verbrauch weicht um etwa den Faktor %s vom bisherigen Verbrauch ab (Einheiten- oder Kommafehler?)', trim_scale(v_hit)),
        'details', v_c || jsonb_build_object('ratio', round(v_ratio, 3), 'factor', v_hit), 'fingerprint_parts', 'unit', 'meter_point_id', v_pt));
END
$$;

-- Stand weit vom Stichtag des Durchgangs entfernt
CREATE OR REPLACE FUNCTION immo_rule_reading_far_from_key_date(p_id bigint, p_ctx jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
DECLARE
    v_thr numeric := immo_plaus_threshold('reading_far_from_key_date'); v_m meter_readings_immo%ROWTYPE; v_key date;
BEGIN
    IF v_thr IS NULL THEN RETURN '[]'::jsonb; END IF;
    SELECT * INTO v_m FROM meter_readings_immo WHERE id = p_id;
    IF NOT FOUND OR v_m.round_id IS NULL THEN RETURN '[]'::jsonb; END IF;
    SELECT key_date INTO v_key FROM reading_rounds_immo WHERE id = v_m.round_id;
    IF v_key IS NULL OR abs(v_m.reading_date - v_key) <= v_thr THEN RETURN '[]'::jsonb; END IF;
    RETURN jsonb_build_array(jsonb_build_object('message', format('Der Stand liegt %s Tage vom Stichtag entfernt', abs(v_m.reading_date - v_key)),
        'details', jsonb_build_object('reading_date', v_m.reading_date, 'key_date', v_key), 'fingerprint_parts', 'far', 'meter_point_id', v_m.meter_point_id));
END
$$;

-- Ende der Eichfrist eines Geräts: ausdrücklich gespeichert, sonst Ende des Kalenderjahres der Eichung plus Frist
CREATE OR REPLACE FUNCTION immo_p1_calibration_end(p_device_id integer) RETURNS date LANGUAGE sql STABLE AS $$
    SELECT COALESCE(d.calibration_valid_until,
                    CASE WHEN d.calibration_year IS NOT NULL AND COALESCE(d.calibration_years, (SELECT t.calibration_years FROM meter_types_immo t WHERE t.code = d.meter_type_code)) IS NOT NULL
                         THEN make_date(d.calibration_year + COALESCE(d.calibration_years, (SELECT t.calibration_years FROM meter_types_immo t WHERE t.code = d.meter_type_code)), 12, 31) END)
      FROM meter_devices_immo d WHERE d.id = p_device_id
$$;

-- Ablesung mit abgelaufener Eichfrist (Beweisrisiko, nicht automatisch unverwertbar)
CREATE OR REPLACE FUNCTION immo_rule_met_calibration_expired(p_id bigint, p_ctx jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
DECLARE
    v_m meter_readings_immo%ROWTYPE; v_dev integer; v_end date;
BEGIN
    SELECT * INTO v_m FROM meter_readings_immo WHERE id = p_id;
    IF NOT FOUND THEN RETURN '[]'::jsonb; END IF;
    v_dev := COALESCE(v_m.device_id, (SELECT d.id FROM meter_devices_immo d WHERE d.meter_point_id = v_m.meter_point_id AND d.valid_from <= v_m.reading_date AND (d.valid_to IS NULL OR d.valid_to >= v_m.reading_date) ORDER BY d.valid_from DESC LIMIT 1));
    IF v_dev IS NULL THEN RETURN '[]'::jsonb; END IF;
    v_end := immo_p1_calibration_end(v_dev);
    IF v_end IS NULL OR v_end >= v_m.reading_date THEN RETURN '[]'::jsonb; END IF;
    RETURN jsonb_build_array(jsonb_build_object('message', format('Die Eichfrist des Geräts endete am %s, die Ablesung stammt vom %s', to_char(v_end, 'DD.MM.YYYY'), to_char(v_m.reading_date, 'DD.MM.YYYY')),
        'details', jsonb_build_object('device_id', v_dev, 'calibration_valid_until', v_end), 'fingerprint_parts', v_dev::text, 'meter_point_id', v_m.meter_point_id));
END
$$;

-- ---------------------------------------------------------------------------------------------------------------------
-- Gerät
-- ---------------------------------------------------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION immo_rule_device_calibration_expired(p_id bigint, p_ctx jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
DECLARE
    v_d meter_devices_immo%ROWTYPE; v_end date;
BEGIN
    IF NOT immo_plaus_active('device_calibration_expired') THEN RETURN '[]'::jsonb; END IF;
    SELECT * INTO v_d FROM meter_devices_immo WHERE id = p_id;
    IF NOT FOUND OR (v_d.valid_to IS NOT NULL AND v_d.valid_to < CURRENT_DATE) THEN RETURN '[]'::jsonb; END IF;
    v_end := immo_p1_calibration_end(p_id::integer);
    IF v_end IS NULL OR v_end >= CURRENT_DATE THEN RETURN '[]'::jsonb; END IF;
    RETURN jsonb_build_array(jsonb_build_object('message', format('Die Eichfrist des Geräts %s ist am %s abgelaufen', COALESCE(v_d.serial_no, v_d.id::text), to_char(v_end, 'DD.MM.YYYY')),
        'details', jsonb_build_object('device_id', p_id, 'calibration_valid_until', v_end), 'fingerprint_parts', v_end::text, 'meter_point_id', v_d.meter_point_id));
END
$$;

CREATE OR REPLACE FUNCTION immo_rule_device_calibration_soon(p_id bigint, p_ctx jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
DECLARE
    v_d meter_devices_immo%ROWTYPE; v_end date; v_months numeric := immo_plaus_threshold('device_calibration_soon');
BEGIN
    IF v_months IS NULL THEN RETURN '[]'::jsonb; END IF;
    SELECT * INTO v_d FROM meter_devices_immo WHERE id = p_id;
    IF NOT FOUND OR (v_d.valid_to IS NOT NULL AND v_d.valid_to < CURRENT_DATE) THEN RETURN '[]'::jsonb; END IF;
    v_end := immo_p1_calibration_end(p_id::integer);
    IF v_end IS NULL OR v_end < CURRENT_DATE OR v_end > (CURRENT_DATE + make_interval(months => v_months::integer))::date THEN RETURN '[]'::jsonb; END IF;
    RETURN jsonb_build_array(jsonb_build_object('message', format('Die Eichfrist des Geräts %s läuft am %s ab', COALESCE(v_d.serial_no, v_d.id::text), to_char(v_end, 'DD.MM.YYYY')),
        'details', jsonb_build_object('device_id', p_id, 'calibration_valid_until', v_end), 'fingerprint_parts', v_end::text, 'meter_point_id', v_d.meter_point_id));
END
$$;

CREATE OR REPLACE FUNCTION immo_rule_device_without_final_reading(p_id bigint, p_ctx jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
DECLARE
    v_d meter_devices_immo%ROWTYPE;
BEGIN
    IF NOT immo_plaus_active('device_without_final_reading') THEN RETURN '[]'::jsonb; END IF;
    SELECT * INTO v_d FROM meter_devices_immo WHERE id = p_id;
    IF NOT FOUND OR v_d.valid_to IS NULL THEN RETURN '[]'::jsonb; END IF;
    IF EXISTS (SELECT 1 FROM meter_readings_immo m WHERE m.meter_point_id = v_d.meter_point_id AND m.quality_code <> 'rejected' AND m.value IS NOT NULL
                  AND m.reading_date = v_d.valid_to AND (m.device_id IS NULL OR m.device_id = p_id)) THEN RETURN '[]'::jsonb; END IF;
    RETURN jsonb_build_array(jsonb_build_object('message', format('Das Gerät %s hat ein Ausbaudatum (%s), aber keinen Endstand an diesem Tag', COALESCE(v_d.serial_no, v_d.id::text), to_char(v_d.valid_to, 'DD.MM.YYYY')),
        'details', jsonb_build_object('device_id', p_id, 'valid_to', v_d.valid_to), 'fingerprint_parts', v_d.valid_to::text, 'meter_point_id', v_d.meter_point_id));
END
$$;

-- mehrere Geräte gleichzeitig an einer Messstelle (außer Heizkostenverteilern, die mehrfach vorkommen dürfen)
CREATE OR REPLACE FUNCTION immo_rule_overlapping_devices(p_id bigint, p_ctx jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
DECLARE
    v_d meter_devices_immo%ROWTYPE; v_o record;
BEGIN
    IF NOT immo_plaus_active('overlapping_devices') THEN RETURN '[]'::jsonb; END IF;
    SELECT * INTO v_d FROM meter_devices_immo WHERE id = p_id;
    IF NOT FOUND OR COALESCE((SELECT t.is_heat_cost_allocator FROM meter_types_immo t WHERE t.code = v_d.meter_type_code), false) THEN RETURN '[]'::jsonb; END IF;
    SELECT o.* INTO v_o FROM meter_devices_immo o WHERE o.meter_point_id = v_d.meter_point_id AND o.id <> p_id
       AND o.valid_from <= COALESCE(v_d.valid_to, 'infinity'::date) AND COALESCE(o.valid_to, 'infinity'::date) >= v_d.valid_from
       AND NOT COALESCE((SELECT t.is_heat_cost_allocator FROM meter_types_immo t WHERE t.code = o.meter_type_code), false) ORDER BY o.id LIMIT 1;
    IF NOT FOUND THEN RETURN '[]'::jsonb; END IF;
    RETURN jsonb_build_array(jsonb_build_object('message', format('Die Geräte %s und %s sind gleichzeitig aktiv', COALESCE(v_d.serial_no, v_d.id::text), COALESCE(v_o.serial_no, v_o.id::text)),
        'details', jsonb_build_object('device_id', p_id, 'other_device_id', v_o.id), 'fingerprint_parts', LEAST(p_id, v_o.id)::text || '-' || GREATEST(p_id, v_o.id)::text, 'meter_point_id', v_d.meter_point_id));
END
$$;

-- Fernablesung fehlt: Heizungskonfiguration mit Nachrüstfrist (Daten), Gerät der Wärmeerfassung nicht fernablesbar
CREATE OR REPLACE FUNCTION immo_rule_remote_read_missing(p_id bigint, p_ctx jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
DECLARE
    v_d meter_devices_immo%ROWTYPE; v_pt meter_points_immo%ROWTYPE; v_deadline date; v_b integer;
BEGIN
    IF NOT immo_plaus_active('remote_read_missing') THEN RETURN '[]'::jsonb; END IF;
    SELECT * INTO v_d FROM meter_devices_immo WHERE id = p_id;
    IF NOT FOUND OR COALESCE(v_d.remote_readable, false) OR (v_d.valid_to IS NOT NULL AND v_d.valid_to < CURRENT_DATE) THEN RETURN '[]'::jsonb; END IF;
    SELECT * INTO v_pt FROM meter_points_immo WHERE id = v_d.meter_point_id;
    IF v_pt.meter_class_code IS NULL OR v_pt.meter_class_code NOT IN ('heat_energy', 'heat_allocator', 'water_hot') THEN RETURN '[]'::jsonb; END IF;
    v_b := COALESCE(v_pt.building_id, (SELECT u.building_id FROM units_immo u WHERE u.id = v_pt.unit_id));
    SELECT COALESCE(hc.remote_retrofit_by, immo_legal_date('heating.remote_retrofit_deadline', 'DE', CURRENT_DATE)) INTO v_deadline
      FROM heating_configs_immo hc WHERE hc.building_id = v_b AND hc.heizkostenv_applies AND hc.valid_from <= CURRENT_DATE AND (hc.valid_to IS NULL OR hc.valid_to >= CURRENT_DATE) ORDER BY hc.valid_from DESC LIMIT 1;
    IF v_deadline IS NULL OR v_deadline >= CURRENT_DATE THEN RETURN '[]'::jsonb; END IF;
    RETURN jsonb_build_array(jsonb_build_object('message', format('Das Gerät %s ist nicht fernablesbar; die Frist zur Nachrüstung endete am %s', COALESCE(v_d.serial_no, v_d.id::text), to_char(v_deadline, 'DD.MM.YYYY')),
        'details', jsonb_build_object('device_id', p_id, 'deadline', v_deadline), 'fingerprint_parts', v_deadline::text, 'meter_point_id', v_d.meter_point_id));
END
$$;

-- ---------------------------------------------------------------------------------------------------------------------
-- Tarif (Liefervertrag): gespeist aus dem letzten Tarifcheck und den Vertragsdaten
-- ---------------------------------------------------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION immo_p1_last_tariff_check(p_contract integer) RETURNS tariff_checks_immo LANGUAGE sql STABLE AS $$
    SELECT * FROM tariff_checks_immo t WHERE t.contract_id = p_contract ORDER BY t.verified_on DESC, t.id DESC LIMIT 1
$$;

CREATE OR REPLACE FUNCTION immo_rule_tariff_basic_supply(p_id bigint, p_ctx jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
DECLARE v_t text;
BEGIN
    SELECT tariff_type_code INTO v_t FROM supply_contracts_immo WHERE contract_id = p_id;
    IF v_t IS DISTINCT FROM 'basic_supply' THEN RETURN '[]'::jsonb; END IF;
    RETURN jsonb_build_array(jsonb_build_object('message', 'Der Liefervertrag ist ein Grundversorgungstarif; ein Sondervertrag ist oft günstiger', 'fingerprint_parts', 'basic', 'contract_id', p_id));
END
$$;

CREATE OR REPLACE FUNCTION immo_rule_tariff_ersatz_supply(p_id bigint, p_ctx jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
DECLARE v_t text;
BEGIN
    SELECT tariff_type_code INTO v_t FROM supply_contracts_immo WHERE contract_id = p_id;
    IF v_t IS DISTINCT FROM 'ersatz_supply' THEN RETURN '[]'::jsonb; END IF;
    RETURN jsonb_build_array(jsonb_build_object('message', 'Der Liefervertrag ist eine Ersatzversorgung: zeitlich begrenzt und teuer, zügig einen Vertrag abschließen', 'fingerprint_parts', 'ersatz', 'contract_id', p_id));
END
$$;

CREATE OR REPLACE FUNCTION immo_rule_tariff_no_price_stand(p_id bigint, p_ctx jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
BEGIN
    IF EXISTS (SELECT 1 FROM supply_prices_immo p WHERE p.contract_id = p_id AND p.valid_from <= CURRENT_DATE AND (p.valid_to IS NULL OR p.valid_to >= CURRENT_DATE)) THEN RETURN '[]'::jsonb; END IF;
    RETURN jsonb_build_array(jsonb_build_object('message', 'Für den Liefervertrag fehlt ein gültiger Preisstand; Tarifcheck nicht möglich', 'fingerprint_parts', 'noprice', 'contract_id', p_id));
END
$$;

CREATE OR REPLACE FUNCTION immo_rule_tariff_notice_soon(p_id bigint, p_ctx jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
DECLARE v_thr numeric := immo_plaus_threshold('tariff_notice_soon'); v_n date;
BEGIN
    IF v_thr IS NULL THEN RETURN '[]'::jsonb; END IF;
    SELECT COALESCE(next_notice_on, next_notice_calc_on) INTO v_n FROM supply_contracts_immo WHERE contract_id = p_id;
    IF v_n IS NULL OR v_n < CURRENT_DATE OR v_n > CURRENT_DATE + v_thr::integer THEN RETURN '[]'::jsonb; END IF;
    RETURN jsonb_build_array(jsonb_build_object('message', format('Der nächste Kündigungstermin ist der %s', to_char(v_n, 'DD.MM.YYYY')), 'details', jsonb_build_object('next_notice_on', v_n), 'fingerprint_parts', v_n::text, 'contract_id', p_id));
END
$$;

CREATE OR REPLACE FUNCTION immo_rule_tariff_price_guarantee_expired(p_id bigint, p_ctx jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
DECLARE v_thr numeric := immo_plaus_threshold('tariff_price_guarantee_expired'); v_g date;
BEGIN
    IF v_thr IS NULL THEN RETURN '[]'::jsonb; END IF;
    SELECT price_guarantee_until INTO v_g FROM supply_contracts_immo WHERE contract_id = p_id;
    IF v_g IS NULL OR v_g > CURRENT_DATE + v_thr::integer THEN RETURN '[]'::jsonb; END IF;
    RETURN jsonb_build_array(jsonb_build_object('message', CASE WHEN v_g < CURRENT_DATE THEN format('Die Preisgarantie ist am %s abgelaufen', to_char(v_g, 'DD.MM.YYYY')) ELSE format('Die Preisgarantie läuft am %s ab', to_char(v_g, 'DD.MM.YYYY')) END,
        'details', jsonb_build_object('price_guarantee_until', v_g), 'fingerprint_parts', v_g::text, 'contract_id', p_id));
END
$$;

CREATE OR REPLACE FUNCTION immo_rule_tariff_price_above_reference(p_id bigint, p_ctx jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
DECLARE v_thr numeric := immo_plaus_threshold('tariff_price_above_reference'); v_t tariff_checks_immo%ROWTYPE;
BEGIN
    IF v_thr IS NULL THEN RETURN '[]'::jsonb; END IF;
    v_t := immo_p1_last_tariff_check(p_id::integer);
    IF v_t.id IS NULL OR v_t.reference_value IS NULL OR v_t.deviation_pct IS NULL OR v_t.deviation_pct <= v_thr THEN RETURN '[]'::jsonb; END IF;
    RETURN jsonb_build_array(jsonb_build_object('message', format('Der effektive Preis liegt %s Prozent über dem Referenzpreis (Ersparnis etwa %s EUR im Jahr)', round(v_t.deviation_pct, 1), round(COALESCE(v_t.estimated_saving_year, 0), 2)),
        'details', jsonb_build_object('tariff_check_id', v_t.id, 'effective_price', v_t.effective_price, 'reference_value', v_t.reference_value), 'fingerprint_parts', v_t.verified_on::text, 'contract_id', p_id));
END
$$;

CREATE OR REPLACE FUNCTION immo_rule_tariff_reference_missing(p_id bigint, p_ctx jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
DECLARE v_t tariff_checks_immo%ROWTYPE;
BEGIN
    v_t := immo_p1_last_tariff_check(p_id::integer);
    IF v_t.id IS NULL OR v_t.verdict_code IS DISTINCT FROM 'no_reference' THEN RETURN '[]'::jsonb; END IF;
    RETURN jsonb_build_array(jsonb_build_object('message', 'Für Medium und Segment ist kein Referenzpreis gepflegt; nur Tarifart und Fristen werden geprüft', 'fingerprint_parts', 'noref', 'contract_id', p_id));
END
$$;

CREATE OR REPLACE FUNCTION immo_rule_tariff_prepayment_mismatch(p_id bigint, p_ctx jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
DECLARE
    v_thr numeric := immo_plaus_threshold('tariff_prepayment_mismatch'); v_t tariff_checks_immo%ROWTYPE; v_sc supply_contracts_immo%ROWTYPE; v_cost numeric; v_pay numeric; v_dev numeric; v_n integer;
BEGIN
    IF v_thr IS NULL THEN RETURN '[]'::jsonb; END IF;
    SELECT * INTO v_sc FROM supply_contracts_immo WHERE contract_id = p_id;
    v_t := immo_p1_last_tariff_check(p_id::integer);
    IF v_sc.prepayment_amount IS NULL OR v_t.id IS NULL OR v_t.effective_price IS NULL OR v_t.annual_quantity IS NULL THEN RETURN '[]'::jsonb; END IF;
    v_n := CASE v_sc.prepayment_interval_code WHEN 'monthly' THEN 12 WHEN 'quarterly' THEN 4 WHEN 'half_yearly' THEN 2 WHEN 'yearly' THEN 1 ELSE NULL END;
    IF v_n IS NULL THEN RETURN '[]'::jsonb; END IF;
    v_cost := v_t.effective_price * v_t.annual_quantity; v_pay := v_sc.prepayment_amount * v_n;
    IF v_cost = 0 THEN RETURN '[]'::jsonb; END IF;
    v_dev := (v_pay - v_cost) / v_cost * 100;
    IF abs(v_dev) <= v_thr THEN RETURN '[]'::jsonb; END IF;
    RETURN jsonb_build_array(jsonb_build_object('message', format('Die Abschläge (%s EUR im Jahr) weichen um %s Prozent von den erwarteten Jahreskosten (%s EUR) ab', round(v_pay, 2), round(v_dev, 1), round(v_cost, 2)),
        'details', jsonb_build_object('payments_year', round(v_pay, 2), 'expected_cost', round(v_cost, 2), 'deviation_pct', round(v_dev, 2)), 'fingerprint_parts', v_t.verified_on::text, 'contract_id', p_id));
END
$$;

-- ---------------------------------------------------------------------------------------------------------------------
-- Eintrittsfunktion
-- ---------------------------------------------------------------------------------------------------------------------
-- Prüft einen Gegenstand über die Rechtsprüfung und liefert nur die Befunde der Regeln dieses Gegenstandstyps (Plattformregeln ohne Typ bleiben außen vor)
CREATE OR REPLACE FUNCTION immo_plausibility(p_scope text, p_id bigint, p_opts jsonb DEFAULT '{}'::jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE
    v_type  text;
    v_ctx   jsonb := COALESCE(p_opts, '{}'::jsonb);
    v_run   jsonb;
    v_run_id bigint;
    v_f     jsonb;
    v_counts jsonb;
    v_created integer;
    v_resolved integer;
    v_ids   bigint[];
    v_total jsonb := '[]'::jsonb;
    r       record;
    v_res   jsonb;
BEGIN
    IF p_id IS NULL THEN PERFORM immo_raise('param', 'Die Kennung fehlt', jsonb_build_object('field', 'id')); END IF;
    v_type := CASE p_scope WHEN 'reading' THEN 'meter_reading' WHEN 'device' THEN 'meter_device' WHEN 'point' THEN 'meter_point' WHEN 'contract' THEN 'supply_contract'
                           WHEN 'settlement' THEN 'settlement' WHEN 'proposal_value' THEN 'reading_proposal_value' WHEN 'house' THEN 'house' WHEN 'cost_item' THEN 'cost_item' END;
    IF v_type IS NULL THEN PERFORM immo_raise('param', 'Unbekannter Bereich der Plausibilität', jsonb_build_object('scope', p_scope)); END IF;
    IF v_type = 'house' THEN
        IF NOT EXISTS (SELECT 1 FROM buildings_immo WHERE id = p_id) THEN PERFORM immo_raise('not_found', 'Haus nicht gefunden', jsonb_build_object('building_id', p_id)); END IF;
        FOR r IN SELECT mp.id AS pid, 'point'::text AS sc FROM meter_points_immo mp WHERE mp.building_id = p_id OR mp.unit_id IN (SELECT u.id FROM units_immo u WHERE u.building_id = p_id)
                 UNION ALL SELECT d.id, 'device' FROM meter_devices_immo d JOIN meter_points_immo mp ON mp.id = d.meter_point_id WHERE mp.building_id = p_id OR mp.unit_id IN (SELECT u.id FROM units_immo u WHERE u.building_id = p_id) LOOP
            v_res := immo_plausibility(r.sc, r.pid, v_ctx);
            v_total := v_total || COALESCE(v_res -> 'findings', '[]'::jsonb);
        END LOOP;
        RETURN immo_ok(jsonb_build_object('scope', p_scope, 'id', p_id, 'findings', v_total,
            'open', jsonb_build_object('blocking', (SELECT count(*) FROM jsonb_array_elements(v_total) f WHERE f ->> 'status_code' = 'open' AND f ->> 'severity_code' = 'blocking'),
                                       'warning', (SELECT count(*) FROM jsonb_array_elements(v_total) f WHERE f ->> 'status_code' = 'open' AND f ->> 'severity_code' = 'warning'),
                                       'info', (SELECT count(*) FROM jsonb_array_elements(v_total) f WHERE f ->> 'status_code' = 'open' AND f ->> 'severity_code' = 'info'))));
    END IF;
    IF v_type = 'reading_proposal_value' THEN
        -- Vorschlagswerte haben keine eigenen Regeln: geprüft wird die Ablesung, die entstünde (Aufruf aus der Bestätigung)
        RETURN immo_ok(jsonb_build_object('scope', p_scope, 'id', p_id, 'findings', '[]'::jsonb, 'open', jsonb_build_object('blocking', 0, 'warning', 0, 'info', 0)));
    END IF;
    v_run := immo_compliance_run(v_type, p_id, 'manual', v_ctx);
    v_run_id := (v_run ->> 'run_id')::bigint;
    SELECT COALESCE(jsonb_agg(f), '[]'::jsonb) INTO v_f
      FROM jsonb_array_elements(v_run -> 'findings') f
      JOIN compliance_rules_immo cr ON cr.id = (f ->> 'rule_id')::integer
     WHERE cr.applies_to_entity_type = v_type;
    SELECT count(*) FILTER (WHERE x.first_run_id = v_run_id), count(*) FILTER (WHERE x.status_code = 'resolved' AND x.last_run_id = v_run_id)
      INTO v_created, v_resolved
      FROM compliance_findings_immo x JOIN compliance_rules_immo cr ON cr.id = x.rule_id
     WHERE x.entity_type = v_type AND x.entity_id = p_id AND cr.applies_to_entity_type = v_type;
    RETURN immo_ok(jsonb_build_object('scope', p_scope, 'id', p_id, 'created', v_created, 'resolved', v_resolved,
        'open', jsonb_build_object(
            'blocking', (SELECT count(*) FROM jsonb_array_elements(v_f) x WHERE x ->> 'status_code' = 'open' AND x ->> 'severity_code' = 'blocking'),
            'warning', (SELECT count(*) FROM jsonb_array_elements(v_f) x WHERE x ->> 'status_code' = 'open' AND x ->> 'severity_code' = 'warning'),
            'info', (SELECT count(*) FROM jsonb_array_elements(v_f) x WHERE x ->> 'status_code' = 'open' AND x ->> 'severity_code' = 'info')),
        'findings', v_f, 'not_checked', v_run -> 'not_checked'));
END
$$;

COMMENT ON FUNCTION immo_p1_period(jsonb) IS 'Zeitraum aus dem Prüfkontext (from, to); ohne Angabe das vorige Kalenderjahr';
COMMENT ON FUNCTION immo_p1_consumption_safe(integer, date, date, jsonb) IS 'Verbrauch einer Messstelle ohne Rohfehler (Fehlercode im Ergebnis; negativer Rest wird als Befund gemeldet)';
COMMENT ON FUNCTION immo_p1_point_code_rule(bigint, jsonb, text, text) IS 'Gemeinsamer Rumpf der Regeln, die einen Befundcode der Verbrauchsberechnung einer Messstelle ausweisen';
COMMENT ON FUNCTION immo_rule_negative_residual(bigint, jsonb) IS 'Regel: Rest aus Hauptzähler minus Unterzähler ist negativ';
COMMENT ON FUNCTION immo_rule_residual_pct_high(bigint, jsonb) IS 'Regel: Restverbrauch übersteigt die Warnschwelle in Prozent des Hauptverbrauchs';
COMMENT ON FUNCTION immo_rule_gas_conversion_missing(bigint, jsonb) IS 'Regel: Gaszähler in m3 ohne gültige Umrechnung in kWh';
COMMENT ON FUNCTION immo_rule_extrapolated_over_days(bigint, jsonb) IS 'Regel: Stand über mehr als die Schwelle an Tagen hochgerechnet';
COMMENT ON FUNCTION immo_rule_reading_missing_at_key_date(bigint, jsonb) IS 'Regel: zum Stichtag liegt kein Stand vor';
COMMENT ON FUNCTION immo_rule_consumption_deviation_prior_year(bigint, jsonb) IS 'Regel: Verbrauch weicht um mehr als die Schwelle vom Vorjahreszeitraum ab';
COMMENT ON FUNCTION immo_rule_zero_consumption_occupied(bigint, jsonb) IS 'Regel: Einheit vermietet, Zähler zeigt keinen Verbrauch';
COMMENT ON FUNCTION immo_rule_consumption_while_vacant(bigint, jsonb) IS 'Regel: Einheit steht leer, Zähler zeigt Verbrauch (Anteil trägt der Eigentümer)';
COMMENT ON FUNCTION immo_p1_band_rule(bigint, jsonb, text, text) IS 'Gemeinsamer Rumpf der Bandbreitenregeln: Grenzen (min, max, metric) stehen als Daten in der Regelzeile, ohne Pflege ist die Regel aus';
COMMENT ON FUNCTION immo_rule_consumption_band_per_m2(bigint, jsonb) IS 'Regel: spezifischer Verbrauch je m2 außerhalb der gepflegten Bandbreite';
COMMENT ON FUNCTION immo_rule_consumption_band_per_person(bigint, jsonb) IS 'Regel: spezifischer Verbrauch je Person außerhalb der gepflegten Bandbreite';
COMMENT ON FUNCTION immo_p1_reading_context(bigint) IS 'Lage einer Ablesung in der Reihe: übersprungen, Vorgänger, mittlerer Tagesverbrauch zuletzt und bisher (Grundlage der Ablesungsregeln)';
COMMENT ON FUNCTION immo_rule_reading_below_previous(bigint, jsonb) IS 'Regel: Stand kleiner als der vorherige ohne Überlauf, Wechsel oder Rücksetzung';
COMMENT ON FUNCTION immo_rule_implausible_overflow(bigint, jsonb) IS 'Regel: Stand sinkt, die Überlaufannahme ist nicht plausibel (Tippfehler)';
COMMENT ON FUNCTION immo_rule_reading_jump(bigint, jsonb) IS 'Regel: Verbrauch seit der letzten Ablesung liegt weit über dem bisherigen Tagesdurchschnitt';
COMMENT ON FUNCTION immo_rule_reading_unit_mismatch(bigint, jsonb) IS 'Regel: Verbrauch weicht um etwa den Faktor 10, 100 oder 1000 ab (Einheiten- oder Kommafehler)';
COMMENT ON FUNCTION immo_rule_reading_far_from_key_date(bigint, jsonb) IS 'Regel: Stand liegt weit vom Stichtag des Ablese-Durchgangs entfernt';
COMMENT ON FUNCTION immo_p1_calibration_end(integer) IS 'Ende der Eichfrist eines Geräts: gespeichert oder Ende des Kalenderjahres von Eichjahr plus Frist (Gerät oder Gerätetyp)';
COMMENT ON FUNCTION immo_rule_met_calibration_expired(bigint, jsonb) IS 'Regel: Ablesung mit abgelaufener Eichfrist des Geräts (Beweisrisiko)';
COMMENT ON FUNCTION immo_rule_device_calibration_expired(bigint, jsonb) IS 'Regel: Eichfrist des Geräts abgelaufen';
COMMENT ON FUNCTION immo_rule_device_calibration_soon(bigint, jsonb) IS 'Regel: Eichfrist des Geräts läuft innerhalb der Warnfrist (Monate aus der Regelzeile) ab';
COMMENT ON FUNCTION immo_rule_device_without_final_reading(bigint, jsonb) IS 'Regel: Gerät mit Ausbaudatum ohne Endstand an diesem Tag';
COMMENT ON FUNCTION immo_rule_overlapping_devices(bigint, jsonb) IS 'Regel: mehrere Geräte gleichzeitig an einer Messstelle (ohne Heizkostenverteiler)';
COMMENT ON FUNCTION immo_rule_remote_read_missing(bigint, jsonb) IS 'Regel: Wärmeerfassungsgerät nicht fernablesbar, Nachrüstfrist abgelaufen (Kürzungsrecht 3 Prozent nach § 12 HeizkostenV)';
COMMENT ON FUNCTION immo_p1_last_tariff_check(integer) IS 'Letzter Tarifcheck eines Liefervertrags';
COMMENT ON FUNCTION immo_rule_tariff_basic_supply(bigint, jsonb) IS 'Regel: Liefervertrag ist Grundversorgung';
COMMENT ON FUNCTION immo_rule_tariff_ersatz_supply(bigint, jsonb) IS 'Regel: Liefervertrag ist Ersatzversorgung';
COMMENT ON FUNCTION immo_rule_tariff_no_price_stand(bigint, jsonb) IS 'Regel: kein gültiger Preisstand, Tarifcheck nicht möglich';
COMMENT ON FUNCTION immo_rule_tariff_notice_soon(bigint, jsonb) IS 'Regel: nächster Kündigungstermin innerhalb der Schwelle';
COMMENT ON FUNCTION immo_rule_tariff_price_guarantee_expired(bigint, jsonb) IS 'Regel: Preisgarantie abgelaufen oder läuft innerhalb der Schwelle ab';
COMMENT ON FUNCTION immo_rule_tariff_price_above_reference(bigint, jsonb) IS 'Regel: effektiver Preis liegt über dem Referenzpreis (nur mit gepflegter Referenz)';
COMMENT ON FUNCTION immo_rule_tariff_reference_missing(bigint, jsonb) IS 'Regel: für Medium und Segment ist kein Referenzpreis gepflegt';
COMMENT ON FUNCTION immo_rule_tariff_prepayment_mismatch(bigint, jsonb) IS 'Regel: Abschläge weichen von den erwarteten Jahreskosten ab';
COMMENT ON FUNCTION immo_plausibility(text, bigint, jsonb) IS 'Plausibilitätsprüfung eines Gegenstands (Ablesung, Gerät, Messstelle, Liefervertrag, Abrechnung, Haus) über die Rechtsprüfung; Befunde in compliance_findings_immo, ändert nie eine Ablesung';
