-- ============================================================================
-- Paket 1, Schritt A: Zählerstand, Verbrauch, Zählerbaum (Bereich 20)
-- Funktionen: immo_reading_series, immo_reading_cumulative, immo_point_consumption, immo_meter_tree
--
-- Abweichungen vom Entwurf (Schema gewinnt):
--   * Die Reihe einer Messstelle entsteht aus ihren Ablesungen (meter_readings_immo) ohne verworfene Stände. Sie führt die
--     Stände in "kumulierter" Form: Startwert = erster Stand mal Faktor, danach nur Zuwächse. Gerätewechsel (install_start)
--     und Rücksetzung (correction_reset) setzen den Bezugsstand neu, ohne Verbrauch zu erzeugen.
--   * Befunde werden hier nur als Liste im Ergebnis geliefert ('findings', Regelcodes); gespeichert werden sie von
--     immo_plausibility über die Rechtsprüfung (compliance_findings_immo).
--   * Schwellenwerte kommen aus plausibility_rules_immo.threshold_value (Daten), nie aus dem Funktionstext; fehlt die Regelzeile,
--     entfällt die Prüfung.
-- ============================================================================

-- Sortierfolge der Ablesearten am selben Tag: Endstand des alten Geräts (Ausbau) vor dem Anfangsstand des neuen (Einbau)
CREATE OR REPLACE FUNCTION immo_reading_kind_order(p_kind text) RETURNS integer LANGUAGE sql IMMUTABLE AS $$
    SELECT CASE p_kind WHEN 'removal_end' THEN 0 WHEN 'install_start' THEN 1 WHEN 'correction_reset' THEN 2 WHEN 'period_start' THEN 3 ELSE 5 END
$$;

-- Schwellenwert einer Plausibilitätsregel (Daten); NULL, wenn die Regel fehlt oder abgeschaltet ist.
-- Gilt die Regel am Stichtag nicht (Datenqualität alter Zeiträume), zählt die heute gültige Fassung.
CREATE OR REPLACE FUNCTION immo_plaus_threshold(p_code text, p_on date DEFAULT CURRENT_DATE) RETURNS numeric LANGUAGE sql STABLE AS $$
    SELECT r.threshold_value FROM plausibility_rules_immo r
     WHERE r.code = p_code AND r.is_active
       AND ((r.valid_from <= COALESCE(p_on, CURRENT_DATE) AND (r.valid_to IS NULL OR r.valid_to >= COALESCE(p_on, CURRENT_DATE)))
            OR (r.valid_from <= CURRENT_DATE AND (r.valid_to IS NULL OR r.valid_to >= CURRENT_DATE)))
     ORDER BY (r.valid_from <= COALESCE(p_on, CURRENT_DATE) AND (r.valid_to IS NULL OR r.valid_to >= COALESCE(p_on, CURRENT_DATE))) DESC, r.valid_from DESC LIMIT 1
$$;

-- Ist die Plausibilitätsregel als Datenzeile vorhanden, aktiv und am Stichtag (sonst heute) gültig?
CREATE OR REPLACE FUNCTION immo_plaus_active(p_code text, p_on date DEFAULT CURRENT_DATE) RETURNS boolean LANGUAGE sql STABLE AS $$
    SELECT EXISTS (SELECT 1 FROM plausibility_rules_immo r WHERE r.code = p_code AND r.is_active
                      AND ((r.valid_from <= COALESCE(p_on, CURRENT_DATE) AND (r.valid_to IS NULL OR r.valid_to >= COALESCE(p_on, CURRENT_DATE)))
                           OR (r.valid_from <= CURRENT_DATE AND (r.valid_to IS NULL OR r.valid_to >= CURRENT_DATE))))
$$;

-- Tage zwischen zwei Daten einschließlich beider Enden
CREATE OR REPLACE FUNCTION immo_days_incl(p_from date, p_to date) RETURNS integer LANGUAGE sql IMMUTABLE AS $$
    SELECT GREATEST(0, (p_to - p_from) + 1)
$$;

-- Gradtagsanteil (Promille) eines Zeitraums (p_from exklusiv bis p_to einschließlich): Monatsanteil gleichmäßig auf die Tage des Monats
CREATE OR REPLACE FUNCTION immo_degree_share(p_from date, p_to date, p_on date DEFAULT CURRENT_DATE) RETURNS numeric LANGUAGE sql STABLE AS $$
    SELECT COALESCE(SUM(
        (SELECT s.permille FROM degree_day_shares_immo s
          WHERE extract(month FROM d)::int BETWEEN s.month_from AND s.month_to AND s.region_code IS NULL
            AND s.valid_from <= p_on AND (s.valid_to IS NULL OR s.valid_to >= p_on)
          ORDER BY s.valid_from DESC LIMIT 1)
        / extract(day FROM (date_trunc('month', d) + interval '1 month' - interval '1 day'))), 0)
      FROM generate_series(p_from + 1, p_to, interval '1 day') g(d)
$$;

-- Reihe der Stände einer Messstelle (optional eines Registers) in kumulierter Form.
-- Spalten: rid = Ablesung, rdate = Datum, kind = Art, raw = Rohstand, cum = kumulierter Stand (mit Faktor), est = geschätzt,
--          skipped = nicht in der Reihe (fallender Stand ohne Überlauf), why = Grund
CREATE OR REPLACE FUNCTION immo_reading_series(p_point_id integer, p_register_id integer DEFAULT NULL, p_as_of timestamptz DEFAULT NULL)
RETURNS TABLE (rid bigint, rdate date, kind text, raw numeric, cum numeric, dev integer, est boolean, skipped boolean, why text)
LANGUAGE plpgsql STABLE AS $$
DECLARE
    r        record;
    v_first  boolean := true;
    v_cum    numeric := 0;
    v_prev   numeric;
    v_delta  numeric;
    v_f      numeric;
    v_digits integer;
    v_over   numeric := immo_plaus_threshold('implausible_overflow');
    v_d2     numeric;
    v_reg_type text;
    v_dev    integer;
BEGIN
    SELECT COALESCE(p.register_type_code, 'total') INTO v_reg_type FROM meter_points_immo p WHERE p.id = p_point_id;
    FOR r IN
        SELECT m.id, m.reading_date, m.reading_kind_code AS kind, m.value, m.is_estimated, m.device_id, m.register_id, m.reading_kind_code
          FROM meter_readings_immo m
          LEFT JOIN meter_registers_immo g ON g.id = m.register_id
         WHERE m.meter_point_id = p_point_id AND m.quality_code <> 'rejected' AND m.value IS NOT NULL
           AND m.reading_kind_code <> 'period_total'
           AND (p_as_of IS NULL OR m.created_at <= p_as_of)
           AND (CASE WHEN p_register_id IS NOT NULL THEN m.register_id = p_register_id OR (m.register_id IS NULL AND (m.device_id IS NULL OR m.device_id = (SELECT g2.device_id FROM meter_registers_immo g2 WHERE g2.id = p_register_id)))
                     ELSE m.register_id IS NULL OR g.is_primary OR g.register_type_code = v_reg_type END)
         ORDER BY m.reading_date, immo_reading_kind_order(m.reading_kind_code), m.id
    LOOP
        -- Gerät: ausdrücklich oder das am Tag gültige der Messstelle
        v_dev := COALESCE(r.device_id, (SELECT d.id FROM meter_devices_immo d WHERE d.meter_point_id = p_point_id AND d.valid_from <= r.reading_date
                                           AND (d.valid_to IS NULL OR d.valid_to >= r.reading_date) ORDER BY d.valid_from DESC LIMIT 1));
        SELECT COALESCE(d.factor, 1) * COALESCE((SELECT g.factor FROM meter_registers_immo g WHERE g.id = r.register_id), 1), d.digits
          INTO v_f, v_digits FROM meter_devices_immo d WHERE d.id = v_dev;
        v_f := COALESCE(v_f, 1);
        rid := r.id; rdate := r.reading_date; kind := r.kind; raw := r.value; dev := v_dev; est := COALESCE(r.is_estimated, false) OR r.kind = 'estimated';
        skipped := false; why := NULL;
        IF v_first THEN
            v_cum := r.value * v_f; v_first := false;
        ELSIF r.kind IN ('install_start', 'correction_reset') THEN
            v_delta := 0;   -- neues Gerät beziehungsweise neuer Bezugsstand: kein Verbrauch
        ELSE
            v_delta := (r.value - v_prev) * v_f;
            IF r.value < v_prev THEN
                -- fallender Stand: Überlauf nur mit bekannter Stellenzahl und plausiblem Zuwachs
                v_d2 := NULL;
                IF v_digits IS NOT NULL AND v_over IS NOT NULL THEN
                    v_d2 := r.value + power(10::numeric, v_digits) - v_prev;
                END IF;
                IF v_d2 IS NOT NULL AND v_d2 <= v_prev * v_over / 100 THEN
                    v_delta := v_d2 * v_f; why := 'overflow';
                ELSE
                    skipped := true; v_delta := 0;
                    why := CASE WHEN v_d2 IS NULL THEN 'below_previous' ELSE 'implausible_overflow' END;
                END IF;
            END IF;
            v_cum := v_cum + v_delta;
        END IF;
        cum := v_cum;
        IF NOT skipped THEN v_prev := r.value; END IF;
        RETURN NEXT;
    END LOOP;
END
$$;

-- Stand an einem Tag aus der Reihe (kern): exakt, interpoliert, hochgerechnet oder keiner
CREATE OR REPLACE FUNCTION immo_reading_cum_core(p_point_id integer, p_register_id integer, p_date date, p_opts jsonb DEFAULT '{}'::jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
DECLARE
    v_pt     meter_points_immo%ROWTYPE;
    v_a      record;
    v_b      record;
    v_n      integer;
    v_as_of  timestamptz := NULLIF(p_opts ->> 'as_of', '')::timestamptz;
    v_method text;
    v_rate   numeric;
    v_val    numeric;
    v_ref    record;
    v_ref2   record;
    v_days   integer;
    v_find   jsonb := '[]'::jsonb;
    v_far    numeric := immo_plaus_threshold('reading_far_from_key_date', p_date);
    v_over   numeric := immo_plaus_threshold('extrapolated_over_days', p_date);
    v_depth  integer := COALESCE((p_opts ->> '_depth')::integer, 0);
    v_s1     numeric;
    v_s2     numeric;
    v_c1     jsonb;
    v_c2     jsonb;
    v_unit   text;
    v_ser    jsonb;
BEGIN
    SELECT * INTO v_pt FROM meter_points_immo WHERE id = p_point_id;
    IF NOT FOUND THEN PERFORM immo_raise('not_found', 'Messstelle nicht gefunden', jsonb_build_object('meter_point_id', p_point_id)); END IF;
    v_unit := COALESCE((SELECT g.unit_code FROM meter_registers_immo g WHERE g.id = p_register_id), v_pt.unit_code);
    -- Reihe einmal berechnen und im Speicher weiterverwenden (die Berechnung ist der teuerste Schritt)
    SELECT COALESCE(jsonb_agg(to_jsonb(x)), '[]'::jsonb) INTO v_ser FROM immo_reading_series(p_point_id, p_register_id, v_as_of) x;
    SELECT count(*) INTO v_n FROM jsonb_to_recordset(v_ser) AS s(rid bigint, rdate date, kind text, raw numeric, cum numeric, dev integer, est boolean, skipped boolean, why text) WHERE NOT s.skipped;
    IF v_n = 0 THEN
        RETURN jsonb_build_object('register_id', p_register_id, 'point_id', p_point_id, 'date', p_date, 'value', NULL, 'unit', v_unit, 'basis', 'none', 'is_estimated', false,
                                  'findings', jsonb_build_array('reading_missing_at_key_date'));
    END IF;
    -- Treffer, Vorgänger, Nachfolger
    SELECT s.* INTO v_a FROM jsonb_to_recordset(v_ser) AS s(rid bigint, rdate date, kind text, raw numeric, cum numeric, dev integer, est boolean, skipped boolean, why text) WHERE NOT s.skipped AND s.rdate <= p_date ORDER BY s.rdate DESC, immo_reading_kind_order(s.kind) DESC, s.rid DESC LIMIT 1;
    SELECT s.* INTO v_b FROM jsonb_to_recordset(v_ser) AS s(rid bigint, rdate date, kind text, raw numeric, cum numeric, dev integer, est boolean, skipped boolean, why text) WHERE NOT s.skipped AND s.rdate >= p_date ORDER BY s.rdate, immo_reading_kind_order(s.kind), s.rid LIMIT 1;
    IF v_a.rdate = p_date THEN
        RETURN jsonb_build_object('register_id', p_register_id, 'point_id', p_point_id, 'date', p_date, 'value', v_a.cum, 'unit', v_unit, 'basis', 'reading', 'is_estimated', v_a.est,
                                  'before', jsonb_build_object('reading_id', v_a.rid, 'date', v_a.rdate, 'value', v_a.cum), 'after', NULL, 'method', NULL, 'days_extrapolated', 0, 'findings', '[]'::jsonb);
    END IF;
    IF v_a.rdate IS NOT NULL AND v_b.rdate IS NOT NULL THEN
        -- Interpolation linear nach Tagen
        v_val := v_a.cum + (v_b.cum - v_a.cum) * (p_date - v_a.rdate)::numeric / (v_b.rdate - v_a.rdate)::numeric;
        IF v_far IS NOT NULL AND LEAST(p_date - v_a.rdate, v_b.rdate - p_date) > v_far THEN v_find := v_find || to_jsonb('reading_far_from_key_date'::text); END IF;
        RETURN jsonb_build_object('register_id', p_register_id, 'point_id', p_point_id, 'date', p_date, 'value', v_val, 'unit', v_unit, 'basis', 'interpolated', 'is_estimated', true,
                                  'before', jsonb_build_object('reading_id', v_a.rid, 'date', v_a.rdate, 'value', v_a.cum), 'after', jsonb_build_object('reading_id', v_b.rid, 'date', v_b.rdate, 'value', v_b.cum),
                                  'method', 'linear', 'days_extrapolated', 0, 'findings', v_find);
    END IF;
    -- Hochrechnung vor der ersten oder nach der letzten Ablesung
    v_method := COALESCE(v_pt.estimate_method_code, 'none');
    IF v_method IN ('none', 'average_units') THEN
        RETURN jsonb_build_object('register_id', p_register_id, 'point_id', p_point_id, 'date', p_date, 'value', NULL, 'unit', v_unit, 'basis', 'none', 'is_estimated', false,
                                  'before', CASE WHEN v_a.rdate IS NOT NULL THEN jsonb_build_object('reading_id', v_a.rid, 'date', v_a.rdate, 'value', v_a.cum) END,
                                  'after', CASE WHEN v_b.rdate IS NOT NULL THEN jsonb_build_object('reading_id', v_b.rid, 'date', v_b.rdate, 'value', v_b.cum) END,
                                  'findings', jsonb_build_array('reading_missing_at_key_date'));
    END IF;
    IF v_a.rdate IS NOT NULL THEN
        -- nach der letzten Ablesung: Bezug ist die letzte, Paar sind die letzten zwei verschiedenen Tage
        v_ref := v_a;
        SELECT s.* INTO v_ref2 FROM jsonb_to_recordset(v_ser) AS s(rid bigint, rdate date, kind text, raw numeric, cum numeric, dev integer, est boolean, skipped boolean, why text) WHERE NOT s.skipped AND s.rdate < v_a.rdate ORDER BY s.rdate DESC, s.rid DESC LIMIT 1;
        v_days := p_date - v_a.rdate;
    ELSE
        v_ref := v_b;
        SELECT s.* INTO v_ref2 FROM jsonb_to_recordset(v_ser) AS s(rid bigint, rdate date, kind text, raw numeric, cum numeric, dev integer, est boolean, skipped boolean, why text) WHERE NOT s.skipped AND s.rdate > v_b.rdate ORDER BY s.rdate, s.rid LIMIT 1;
        v_days := v_b.rdate - p_date;
    END IF;
    IF v_method = 'prior_year' AND v_depth < 2 THEN
        -- gleicher Zeitraum des Vorjahres (davor: ein Jahr später)
        IF v_a.rdate IS NOT NULL THEN
            v_c1 := immo_reading_cum_core(p_point_id, p_register_id, (p_date - interval '1 year')::date, p_opts || jsonb_build_object('_depth', v_depth + 1));
            v_c2 := immo_reading_cum_core(p_point_id, p_register_id, (v_a.rdate - interval '1 year')::date, p_opts || jsonb_build_object('_depth', v_depth + 1));
            IF (v_c1 ->> 'value') IS NOT NULL AND (v_c2 ->> 'value') IS NOT NULL THEN
                v_val := v_a.cum + ((v_c1 ->> 'value')::numeric - (v_c2 ->> 'value')::numeric);
            END IF;
        ELSE
            v_c1 := immo_reading_cum_core(p_point_id, p_register_id, (p_date + interval '1 year')::date, p_opts || jsonb_build_object('_depth', v_depth + 1));
            v_c2 := immo_reading_cum_core(p_point_id, p_register_id, (v_b.rdate + interval '1 year')::date, p_opts || jsonb_build_object('_depth', v_depth + 1));
            IF (v_c1 ->> 'value') IS NOT NULL AND (v_c2 ->> 'value') IS NOT NULL THEN
                v_val := v_b.cum - ((v_c2 ->> 'value')::numeric - (v_c1 ->> 'value')::numeric);
            END IF;
        END IF;
    ELSIF v_ref2.rdate IS NOT NULL THEN
        IF v_method = 'degree_days' THEN
            v_s1 := immo_degree_share(LEAST(v_ref.rdate, v_ref2.rdate), GREATEST(v_ref.rdate, v_ref2.rdate), p_date);
            IF v_s1 > 0 THEN
                v_s2 := immo_degree_share(LEAST(v_ref.rdate, p_date), GREATEST(v_ref.rdate, p_date), p_date);
                v_rate := abs(v_ref.cum - v_ref2.cum) / v_s1;
                v_val := v_ref.cum + CASE WHEN p_date > v_ref.rdate THEN 1 ELSE -1 END * v_rate * v_s2;
            END IF;
        END IF;
        IF v_val IS NULL THEN
            -- linear: mittlerer Tagesverbrauch des nächsten Ablesepaares
            v_rate := abs(v_ref.cum - v_ref2.cum) / abs(v_ref.rdate - v_ref2.rdate)::numeric;
            v_val := v_ref.cum + CASE WHEN p_date > v_ref.rdate THEN 1 ELSE -1 END * v_rate * v_days;
        END IF;
    END IF;
    IF v_val IS NULL THEN
        RETURN jsonb_build_object('register_id', p_register_id, 'point_id', p_point_id, 'date', p_date, 'value', NULL, 'unit', v_unit, 'basis', 'none', 'is_estimated', false,
                                  'findings', jsonb_build_array('reading_missing_at_key_date'));
    END IF;
    IF v_over IS NOT NULL AND v_days > v_over THEN v_find := v_find || to_jsonb('extrapolated_over_days'::text); END IF;
    RETURN jsonb_build_object('register_id', p_register_id, 'point_id', p_point_id, 'date', p_date, 'value', v_val, 'unit', v_unit, 'basis', 'extrapolated', 'is_estimated', true,
                              'before', CASE WHEN v_a.rdate IS NOT NULL THEN jsonb_build_object('reading_id', v_a.rid, 'date', v_a.rdate, 'value', v_a.cum) END,
                              'after', CASE WHEN v_b.rdate IS NOT NULL THEN jsonb_build_object('reading_id', v_b.rid, 'date', v_b.rdate, 'value', v_b.cum) END,
                              'method', v_method, 'days_extrapolated', v_days, 'findings', v_find);
END
$$;

-- Zählerstand eines Registers an einem Tag (Vertrag c1)
CREATE OR REPLACE FUNCTION immo_reading_cumulative(p_register_id integer, p_date date, p_opts jsonb DEFAULT '{}'::jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
DECLARE
    v_point integer;
BEGIN
    IF p_date IS NULL THEN PERFORM immo_raise('param', 'Das Datum fehlt', jsonb_build_object('field', 'date')); END IF;
    IF p_register_id IS NULL THEN PERFORM immo_raise('param', 'Das Register fehlt', jsonb_build_object('field', 'register_id')); END IF;
    SELECT d.meter_point_id INTO v_point FROM meter_registers_immo g JOIN meter_devices_immo d ON d.id = g.device_id WHERE g.id = p_register_id;
    IF v_point IS NULL THEN PERFORM immo_raise('not_found', 'Register nicht gefunden', jsonb_build_object('register_id', p_register_id)); END IF;
    RETURN immo_reading_cum_core(v_point, p_register_id, p_date, COALESCE(p_opts, '{}'::jsonb));
END
$$;

-- Umrechnungsfaktor einer Messstelle für einen Tag auf die Zieleinheit (Energie): Faktor oder Heizwert mal Zustandszahl; NULL ohne Umrechnung
CREATE OR REPLACE FUNCTION immo_conversion_factor(p_point_id integer, p_on date) RETURNS numeric LANGUAGE sql STABLE AS $$
    SELECT COALESCE(c.factor, c.calorific_value * COALESCE(c.state_factor, 1))
      FROM meter_conversions_immo c
     WHERE c.meter_point_id = p_point_id AND c.valid_from <= p_on AND (c.valid_to IS NULL OR c.valid_to >= p_on)
     ORDER BY c.valid_from DESC LIMIT 1
$$;

-- Menge einer physischen Messstelle zwischen zwei Standtagen (Rohmenge in der Einheit der Messstelle): Hilfsfunktion der Verbrauchsberechnung
CREATE OR REPLACE FUNCTION immo_point_raw_quantity(p_point_id integer, p_from date, p_to date, p_opts jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
DECLARE
    v_s jsonb; v_e jsonb; v_q numeric; v_find jsonb := '[]'::jsonb; v_est boolean;
BEGIN
    v_s := immo_reading_cum_core(p_point_id, NULL, p_from - 1, p_opts);
    v_e := immo_reading_cum_core(p_point_id, NULL, p_to, p_opts);
    IF (v_s ->> 'value') IS NULL OR (v_e ->> 'value') IS NULL THEN
        v_find := (SELECT COALESCE(jsonb_agg(DISTINCT x), '[]'::jsonb) FROM jsonb_array_elements(COALESCE(v_s -> 'findings', '[]'::jsonb) || COALESCE(v_e -> 'findings', '[]'::jsonb)) x);
        RETURN jsonb_build_object('quantity', NULL, 'start', v_s, 'end', v_e, 'basis', 'none', 'is_estimated', false, 'findings', v_find);
    END IF;
    v_q := (v_e ->> 'value')::numeric - (v_s ->> 'value')::numeric;
    v_est := (v_s ->> 'is_estimated')::boolean OR (v_e ->> 'is_estimated')::boolean;
    v_find := (SELECT COALESCE(jsonb_agg(DISTINCT x), '[]'::jsonb) FROM jsonb_array_elements(COALESCE(v_s -> 'findings', '[]'::jsonb) || COALESCE(v_e -> 'findings', '[]'::jsonb)) x);
    RETURN jsonb_build_object('quantity', v_q, 'start', v_s, 'end', v_e,
                              'basis', CASE WHEN v_s ->> 'basis' = 'extrapolated' OR v_e ->> 'basis' = 'extrapolated' THEN 'extrapolated'
                                            WHEN v_est THEN 'interpolated' ELSE 'reading' END,
                              'is_estimated', v_est, 'findings', v_find);
END
$$;

-- Verbrauch einer Messstelle im Zeitraum (Vertrag c2): physisch, virtuell (Terme), Ereignis, Bestand, Summenwert, skaliert
CREATE OR REPLACE FUNCTION immo_point_consumption(p_point_id integer, p_from date, p_to date, p_opts jsonb DEFAULT '{}'::jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
DECLARE
    v_opts    jsonb := COALESCE(p_opts, '{}'::jsonb);
    v_pt      meter_points_immo%ROWTYPE;
    v_profile text := COALESCE(NULLIF(v_opts ->> 'profile', ''), 'legal');
    v_depth   integer := COALESCE((v_opts ->> '_depth')::integer, 0);
    v_qty     numeric;
    v_kwh     numeric;
    v_basis   text;
    v_est     boolean := false;
    v_find    jsonb := '[]'::jsonb;
    v_terms   jsonb := '[]'::jsonb;
    v_start   jsonb;
    v_end     jsonb;
    t         record;
    c         record;
    v_c       jsonb;
    v_win_from date;
    v_win_to  date;
    v_sum_pos numeric := 0;
    v_resid   numeric;
    v_warn    numeric;
    v_raw     jsonb;
    v_conv    numeric;
    v_unit    text;
    v_base    text;
    v_tobase  numeric;
    v_needs   boolean;
    v_pair    record;
    v_pairs   record;
    v_days    numeric;
    v_target  numeric;
    v_params  jsonb;
    v_ps      date;
    v_ov      numeric;
    v_tot     numeric;
    v_lvl_s   numeric;
    v_lvl_e   numeric;
    v_deliv   numeric;
    v_as_of   timestamptz := NULLIF(v_opts ->> 'as_of', '')::timestamptz;
BEGIN
    IF p_from IS NULL OR p_to IS NULL THEN PERFORM immo_raise('param', 'Zeitraum fehlt', jsonb_build_object('field', 'from,to')); END IF;
    IF p_to < p_from THEN PERFORM immo_raise('param', 'Das Ende liegt vor dem Beginn', jsonb_build_object('from', p_from, 'to', p_to)); END IF;
    IF v_profile NOT IN ('legal', 'replica') THEN PERFORM immo_raise('param', 'Unbekanntes Rechenprofil', jsonb_build_object('profile', v_profile)); END IF;
    IF v_depth > 12 THEN PERFORM immo_raise('cycle', 'Die Zähler sind im Kreis miteinander verknüpft; bitte Haupt- und Unterzähler prüfen', jsonb_build_object('meter_point_id', p_point_id)); END IF;
    SELECT * INTO v_pt FROM meter_points_immo WHERE id = p_point_id;
    IF NOT FOUND THEN PERFORM immo_raise('not_found', 'Messstelle nicht gefunden', jsonb_build_object('meter_point_id', p_point_id)); END IF;
    v_unit := v_pt.unit_code;
    v_params := COALESCE(v_pt.estimate_params, '{}'::jsonb);

    IF v_pt.point_kind_code = 'virtual' THEN
        -- Summe aus Koeffizient mal Kind; Teilzeiträume nach Gültigkeit der Terme
        FOR t IN SELECT * FROM meter_terms_immo mt WHERE mt.parent_point_id = p_point_id AND mt.valid_from <= p_to AND (mt.valid_to IS NULL OR mt.valid_to >= p_from) ORDER BY mt.sort, mt.id LOOP
            v_win_from := GREATEST(p_from, t.valid_from);
            v_win_to := LEAST(p_to, COALESCE(t.valid_to, p_to));
            v_c := immo_point_consumption(t.child_point_id, v_win_from, v_win_to, v_opts || jsonb_build_object('_depth', v_depth + 1));
            IF (v_c ->> 'quantity') IS NULL THEN
                v_find := v_find || COALESCE(v_c -> 'findings', '[]'::jsonb);
                v_terms := v_terms || jsonb_build_object('child_point_id', t.child_point_id, 'coefficient', t.coefficient, 'quantity', NULL, 'is_estimated', false);
                v_qty := NULL;
                v_basis := 'none';
                EXIT;
            END IF;
            -- gleiche Einheit: Menge; sonst, wenn die Messstelle in kWh führt, die Energiemenge des Kindes
            IF (v_c ->> 'unit') = v_unit OR (v_c ->> 'quantity_kwh') IS NULL THEN
                v_tot := (v_c ->> 'quantity')::numeric;
            ELSE
                v_tot := (v_c ->> 'quantity_kwh')::numeric;
            END IF;
            v_qty := COALESCE(v_qty, 0) + t.coefficient * v_tot;
            IF t.coefficient > 0 THEN v_sum_pos := v_sum_pos + t.coefficient * v_tot; END IF;
            v_est := v_est OR COALESCE((v_c ->> 'is_estimated')::boolean, false);
            v_find := v_find || COALESCE(v_c -> 'findings', '[]'::jsonb);
            v_terms := v_terms || jsonb_build_object('child_point_id', t.child_point_id, 'coefficient', t.coefficient, 'quantity', (v_c ->> 'quantity')::numeric,
                                                    'is_estimated', COALESCE((v_c ->> 'is_estimated')::boolean, false), 'from', v_win_from, 'to', v_win_to);
            v_basis := 'virtual';
        END LOOP;
        IF v_basis IS NULL THEN v_basis := 'none'; END IF;
        IF v_qty IS NOT NULL AND v_qty < 0 THEN
            IF COALESCE(v_pt.negative_policy_code, 'warn') = 'error' THEN
                PERFORM immo_raise('negative_residual', 'Die Unterzähler zeigen zusammen mehr Verbrauch als der Hauptzähler; bitte die Ablesungen prüfen', jsonb_build_object('meter_point_id', p_point_id, 'quantity', v_qty));
            ELSIF v_pt.negative_policy_code = 'warn' THEN
                v_find := v_find || to_jsonb('negative_residual'::text);
            END IF;
            v_qty := 0;
        ELSIF v_qty IS NOT NULL AND v_sum_pos > 0 THEN
            v_resid := round(v_qty / v_sum_pos * 100, 2);
            v_warn := COALESCE(v_pt.warn_residual_pct, immo_plaus_threshold('residual_pct_high', p_to));
            IF v_warn IS NOT NULL AND v_resid > v_warn THEN v_find := v_find || to_jsonb('residual_pct_high'::text); END IF;
        END IF;
        v_kwh := CASE WHEN v_unit = 'kwh' THEN v_qty END;
        IF v_kwh IS NULL AND v_qty IS NOT NULL THEN
            SELECT u.base_code, u.to_base INTO v_base, v_tobase FROM measure_units_immo u WHERE u.code = v_unit;
            IF v_base = 'kwh' THEN v_kwh := v_qty * v_tobase; END IF;
        END IF;
        RETURN jsonb_build_object('point_id', p_point_id, 'from', p_from, 'to', p_to, 'unit', v_unit, 'quantity', v_qty, 'quantity_kwh', v_kwh,
                                  'basis', v_basis, 'is_estimated', v_est, 'terms', v_terms, 'residual_pct', v_resid,
                                  'findings', (SELECT COALESCE(jsonb_agg(DISTINCT x), '[]'::jsonb) FROM jsonb_array_elements(v_find) x));
    END IF;

    -- physisch: Summenwert über den Zeitraum (period_total), anteilig nach Tagen bei Überschneidung
    SELECT m.* INTO c FROM meter_readings_immo m
     WHERE m.meter_point_id = p_point_id AND m.reading_kind_code = 'period_total' AND m.quality_code <> 'rejected' AND m.value IS NOT NULL
       AND COALESCE(m.period_from, m.reading_date) <= p_to AND m.reading_date >= p_from
       AND (v_as_of IS NULL OR m.created_at <= v_as_of)
     ORDER BY (COALESCE(m.period_from, m.reading_date) <= p_from AND m.reading_date >= p_to) DESC, m.reading_date DESC LIMIT 1;
    IF FOUND THEN
        v_ps := COALESCE(c.period_from, c.reading_date);
        v_ov := immo_days_incl(GREATEST(v_ps, p_from), LEAST(c.reading_date, p_to));
        v_qty := c.value * v_ov / GREATEST(1, immo_days_incl(v_ps, c.reading_date));
        v_est := COALESCE(c.is_estimated, false) OR v_ov < immo_days_incl(p_from, p_to) OR v_ov < immo_days_incl(v_ps, c.reading_date);
        v_basis := 'stock_total';
        v_unit := COALESCE(c.unit_code, v_unit);
    ELSIF v_pt.measure_mode_code = 'increment' THEN
        -- Ereigniszähler: Zuwächse, deren Zeitraum den Abrechnungszeitraum schneidet, anteilig nach Tagen
        SELECT SUM(m.value * immo_days_incl(GREATEST(COALESCE(m.period_from, m.reading_date), p_from), LEAST(m.reading_date, p_to))::numeric
                       / GREATEST(1, immo_days_incl(COALESCE(m.period_from, m.reading_date), m.reading_date))) INTO v_qty
          FROM meter_readings_immo m
         WHERE m.meter_point_id = p_point_id AND m.quality_code <> 'rejected' AND m.value IS NOT NULL AND m.reading_kind_code <> 'period_total'
           AND COALESCE(m.period_from, m.reading_date) <= p_to AND m.reading_date >= p_from;
        v_basis := CASE WHEN v_qty IS NULL THEN 'none' ELSE 'increment' END;
        IF v_qty IS NULL THEN v_find := v_find || to_jsonb('reading_missing_at_key_date'::text); END IF;
    ELSIF v_pt.measure_mode_code = 'stock' THEN
        -- Tank: Anfangsbestand plus Lieferungen minus Endbestand; ohne Bestände Näherung über die Einkaufsmenge
        SELECT m.value INTO v_lvl_s FROM meter_readings_immo m WHERE m.meter_point_id = p_point_id AND m.quality_code <> 'rejected' AND m.value IS NOT NULL
           AND m.reading_date <= p_from - 1 ORDER BY m.reading_date DESC, m.id DESC LIMIT 1;
        SELECT m.value INTO v_lvl_e FROM meter_readings_immo m WHERE m.meter_point_id = p_point_id AND m.quality_code <> 'rejected' AND m.value IS NOT NULL
           AND m.reading_date <= p_to ORDER BY m.reading_date DESC, m.id DESC LIMIT 1;
        SELECT COALESCE(SUM(ci.quantity), 0) INTO v_deliv FROM cost_items_immo ci
         WHERE ci.source_point_id = p_point_id AND ci.status_code = 'confirmed' AND ci.quantity IS NOT NULL AND COALESCE(ci.invoice_date, ci.period_from) BETWEEN p_from AND p_to;
        IF v_lvl_s IS NOT NULL AND v_lvl_e IS NOT NULL THEN
            v_qty := v_lvl_s + v_deliv - v_lvl_e; v_basis := 'stock';
        ELSE
            v_qty := v_deliv; v_basis := 'stock'; v_est := true; v_find := v_find || to_jsonb('reading_missing_at_key_date'::text);
        END IF;
    ELSIF v_pt.estimate_method_code = 'scale_to_period' OR NULLIF(v_opts ->> 'target_days', '') IS NOT NULL THEN
        -- Skalierung: Differenz des Ablesepaares mit der größten Überschneidung auf die Zieltage (Rechenprofil replica: days_override)
        SELECT p.d1, p.c1, p.d2, p.c2 INTO v_pair
          FROM (SELECT s.rdate AS d1, s.cum AS c1, lead(s.rdate) OVER w AS d2, lead(s.cum) OVER w AS c2
                  FROM immo_reading_series(p_point_id, NULL, v_as_of) s WHERE NOT s.skipped
                WINDOW w AS (ORDER BY s.rdate, immo_reading_kind_order(s.kind), s.rid)) p
         WHERE p.d2 IS NOT NULL AND p.d2 > p.d1
         ORDER BY GREATEST(0, LEAST(p.d2, p_to) - GREATEST(p.d1, p_from)) DESC,
                  abs(CASE WHEN p.d2 < p_from THEN p_from - p.d2 WHEN p.d1 > p_to THEN p.d1 - p_to ELSE 0 END), p.d1 DESC
         LIMIT 1;
        IF v_pair.d1 IS NULL THEN
            v_basis := 'none'; v_find := v_find || to_jsonb('reading_missing_at_key_date'::text);
        ELSE
            IF jsonb_exists(v_params, 'span_months') THEN
                v_days := (v_params ->> 'span_months')::numeric;
                v_target := COALESCE((v_params ->> 'target_months')::numeric, 12);
            ELSE
                v_days := CASE WHEN v_profile = 'replica' AND jsonb_exists(v_params, 'days_override') THEN (v_params ->> 'days_override')::numeric ELSE (v_pair.d2 - v_pair.d1)::numeric END;
                v_target := COALESCE(NULLIF(v_opts ->> 'target_days', '')::numeric, (v_params ->> 'target_days')::numeric, immo_days_incl(p_from, p_to)::numeric);
            END IF;
            v_qty := (v_pair.c2 - v_pair.c1) / v_days * v_target;
            v_est := true; v_basis := 'scaled';
            -- Abweichung zwischen tatsächlichen Tagen und überschriebenen Tagen bleibt nachvollziehbar
            v_start := jsonb_build_object('date', v_pair.d1, 'value', v_pair.c1);
            v_end := jsonb_build_object('date', v_pair.d2, 'value', v_pair.c2, 'days_used', v_days, 'days_actual', (v_pair.d2 - v_pair.d1), 'target', v_target);
            IF v_pair.d2 < p_from OR v_pair.d1 > p_to THEN v_find := v_find || to_jsonb('estimated_reading_used'::text); END IF;
            IF v_days <> (v_pair.d2 - v_pair.d1) AND NOT jsonb_exists(v_params, 'span_months') THEN v_find := v_find || to_jsonb('reading_days_overridden'::text); END IF;
        END IF;
    ELSE
        -- Zählwerk: Stand am Ende minus Stand am Vortag des Beginns, je Umrechnungsfenster getrennt
        v_raw := immo_point_raw_quantity(p_point_id, p_from, p_to, v_opts);
        v_qty := (v_raw ->> 'quantity')::numeric;
        v_basis := v_raw ->> 'basis';
        v_est := COALESCE((v_raw ->> 'is_estimated')::boolean, false);
        v_find := v_find || COALESCE(v_raw -> 'findings', '[]'::jsonb);
        v_start := v_raw -> 'start'; v_end := v_raw -> 'end';
    END IF;

    -- Einheit umrechnen: Energie über Faktor, Heizwert mal Zustandszahl; sonst Basiseinheit der Einheitentabelle
    v_kwh := NULL;
    IF v_qty IS NOT NULL THEN
        SELECT u.base_code, u.to_base INTO v_base, v_tobase FROM measure_units_immo u WHERE u.code = v_unit;
        SELECT COALESCE(m.needs_conversion, false) INTO v_needs FROM media_immo m WHERE m.code = v_pt.medium_code;
        v_conv := immo_conversion_factor(p_point_id, p_to);
        IF v_conv IS NOT NULL THEN
            v_kwh := v_qty * v_conv;
        ELSIF (SELECT u.quantity_kind_code FROM measure_units_immo u WHERE u.code = v_unit) = 'energy' THEN
            v_kwh := v_qty * COALESCE(CASE WHEN v_base = 'kwh' THEN v_tobase END, 1);
        ELSIF COALESCE(v_needs, false) THEN
            v_find := v_find || to_jsonb('gas_conversion_missing'::text);
        END IF;
    END IF;
    RETURN jsonb_build_object('point_id', p_point_id, 'from', p_from, 'to', p_to, 'unit', v_unit, 'quantity', v_qty, 'quantity_kwh', v_kwh,
                              'start', v_start, 'end', v_end, 'basis', COALESCE(v_basis, 'none'), 'is_estimated', v_est,
                              'findings', (SELECT COALESCE(jsonb_agg(DISTINCT x), '[]'::jsonb) FROM jsonb_array_elements(v_find) x));
END
$$;

-- Zählerbaum ab einer Messstelle oder für alle Wurzeln eines Hauses (Vertrag c3); mit p_to zusätzlich die Verbräuche je Knoten
CREATE OR REPLACE FUNCTION immo_meter_tree_node(p_point_id integer, p_on date, p_to date, p_coef numeric, p_depth integer) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
DECLARE
    v_pt   meter_points_immo%ROWTYPE;
    v_kids jsonb := '[]'::jsonb;
    t      record;
    v_dev  jsonb;
    v_last jsonb;
    v_asg  jsonb;
    v_cons jsonb;
BEGIN
    IF p_depth > 12 THEN PERFORM immo_raise('cycle', 'Die Zähler sind im Kreis miteinander verknüpft; bitte Haupt- und Unterzähler prüfen', jsonb_build_object('meter_point_id', p_point_id)); END IF;
    SELECT * INTO v_pt FROM meter_points_immo WHERE id = p_point_id;
    IF NOT FOUND THEN PERFORM immo_raise('not_found', 'Messstelle nicht gefunden', jsonb_build_object('meter_point_id', p_point_id)); END IF;
    SELECT to_jsonb(d) || jsonb_build_object('registers', COALESCE((SELECT jsonb_agg(to_jsonb(g) ORDER BY g.sort, g.id) FROM meter_registers_immo g
                                                                       WHERE g.device_id = d.id AND g.valid_from <= p_on AND (g.valid_to IS NULL OR g.valid_to >= p_on)), '[]'::jsonb))
      INTO v_dev FROM meter_devices_immo d WHERE d.meter_point_id = p_point_id AND d.valid_from <= p_on AND (d.valid_to IS NULL OR d.valid_to >= p_on) ORDER BY d.valid_from DESC LIMIT 1;
    SELECT jsonb_build_object('reading_id', m.id, 'date', m.reading_date, 'value', m.value, 'unit', m.unit_code, 'kind', m.reading_kind_code, 'quality', m.quality_code)
      INTO v_last FROM meter_readings_immo m WHERE m.meter_point_id = p_point_id AND m.quality_code <> 'rejected' AND m.reading_date <= COALESCE(p_to, p_on)
     ORDER BY m.reading_date DESC, m.id DESC LIMIT 1;
    SELECT COALESCE(jsonb_agg(jsonb_build_object('target', a.target_code, 'unit_id', a.unit_id, 'building_id', a.building_id, 'weight', a.weight, 'price_mode', a.price_mode_code,
                                                  'cost_type_code', a.cost_type_code, 'fixed_tariff', a.fixed_tariff) ORDER BY a.id), '[]'::jsonb)
      INTO v_asg FROM meter_assignments_immo a WHERE a.meter_point_id = p_point_id AND a.valid_from <= p_on AND (a.valid_to IS NULL OR a.valid_to >= p_on);
    IF p_to IS NOT NULL THEN
        v_cons := immo_point_consumption(p_point_id, p_on, p_to, '{}'::jsonb);
    END IF;
    FOR t IN SELECT * FROM meter_terms_immo mt WHERE mt.parent_point_id = p_point_id AND mt.valid_from <= COALESCE(p_to, p_on) AND (mt.valid_to IS NULL OR mt.valid_to >= p_on) ORDER BY mt.sort, mt.id LOOP
        v_kids := v_kids || immo_meter_tree_node(t.child_point_id, p_on, p_to, t.coefficient, p_depth + 1);
    END LOOP;
    RETURN jsonb_build_object('point', to_jsonb(v_pt), 'coefficient', p_coef, 'device', v_dev, 'last_reading', v_last, 'assignments', v_asg, 'consumption', v_cons,
                              'contracts', COALESCE((SELECT jsonb_agg(jsonb_build_object('contract_id', sp.contract_id, 'supplier_party_id', sc.supplier_party_id, 'tariff_name', sc.tariff_name))
                                                       FROM supply_contract_points_immo sp JOIN supply_contracts_immo sc ON sc.contract_id = sp.contract_id
                                                      WHERE sp.meter_point_id = p_point_id AND sp.valid_from <= p_on AND (sp.valid_to IS NULL OR sp.valid_to >= p_on)), '[]'::jsonb),
                              'children', v_kids);
END
$$;

CREATE OR REPLACE FUNCTION immo_meter_tree(p_point_id integer, p_on date DEFAULT NULL, p_to date DEFAULT NULL, p_building_id integer DEFAULT NULL) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
DECLARE
    v_on date := COALESCE(p_on, CURRENT_DATE);
    v_roots jsonb := '[]'::jsonb;
    r record;
BEGIN
    IF p_point_id IS NULL AND p_building_id IS NULL THEN PERFORM immo_raise('param', 'Messstelle oder Haus fehlt', jsonb_build_object('field', 'point_id,building_id')); END IF;
    IF p_point_id IS NOT NULL THEN
        RETURN immo_ok(jsonb_build_object('tree', jsonb_build_array(immo_meter_tree_node(p_point_id, v_on, p_to, 1, 0))));
    END IF;
    -- Wurzeln: Messstellen des Hauses (auch über Einheiten), die in keinem Term als Kind gelten
    FOR r IN SELECT p.id FROM meter_points_immo p
              WHERE (p.building_id = p_building_id OR p.unit_id IN (SELECT u.id FROM units_immo u WHERE u.building_id = p_building_id)
                     OR p.plot_id IN (SELECT pb.plot_id FROM plot_buildings_immo pb WHERE pb.building_id = p_building_id))
                AND p.valid_from <= v_on AND (p.valid_to IS NULL OR p.valid_to >= v_on)
                AND NOT EXISTS (SELECT 1 FROM meter_terms_immo mt WHERE mt.child_point_id = p.id AND mt.valid_from <= v_on AND (mt.valid_to IS NULL OR mt.valid_to >= v_on))
              ORDER BY p.sort, p.id LOOP
        v_roots := v_roots || immo_meter_tree_node(r.id, v_on, p_to, 1, 0);
    END LOOP;
    RETURN immo_ok(jsonb_build_object('tree', v_roots));
END
$$;

COMMENT ON FUNCTION immo_reading_kind_order(text) IS 'Sortierfolge der Ablesearten am selben Tag: Endstand des alten Geräts (Ausbau) vor dem Anfangsstand des neuen (Einbau)';
COMMENT ON FUNCTION immo_plaus_threshold(text, date) IS 'Schwellenwert einer Plausibilitätsregel aus den Daten (plausibility_rules_immo); NULL, wenn die Regel fehlt oder abgeschaltet ist';
COMMENT ON FUNCTION immo_plaus_active(text, date) IS 'Ist die Plausibilitätsregel als Datenzeile vorhanden, aktiv und am Stichtag gültig?';
COMMENT ON FUNCTION immo_days_incl(date, date) IS 'Zahl der Tage zwischen zwei Daten einschließlich beider Enden (0, wenn das Ende vor dem Beginn liegt)';
COMMENT ON FUNCTION immo_degree_share(date, date, date) IS 'Gradtagsanteil in Promille für einen Zeitraum (Anfang ausgeschlossen, Ende eingeschlossen) aus degree_day_shares_immo, Monatsanteil gleichmäßig auf die Tage';
COMMENT ON FUNCTION immo_reading_series(integer, integer, timestamptz) IS 'Reihe der Stände einer Messstelle (optional eines Registers) in kumulierter Form: Gerätewechsel und Rücksetzung ohne Verbrauch, Überlauf nur mit bekannter Stellenzahl, fallende Stände werden übersprungen und gekennzeichnet';
COMMENT ON FUNCTION immo_reading_cum_core(integer, integer, date, jsonb) IS 'Kumulierter Stand einer Messstelle an einem Tag: exakt, interpoliert, hochgerechnet (linear, Gradtage, Vorjahr) oder keiner; liefert Befundcodes als Liste';
COMMENT ON FUNCTION immo_reading_cumulative(integer, date, jsonb) IS 'Zählerstand eines Registers zum Tag mit Interpolation, Überlauf, Zählerwechsel und gekennzeichneter Hochrechnung; ohne Ablesung basis none, kein Fehler';
COMMENT ON FUNCTION immo_conversion_factor(integer, date) IS 'Umrechnungsfaktor einer Messstelle auf Energie (kWh) am Tag: Faktor oder Heizwert mal Zustandszahl; NULL ohne Eintrag';
COMMENT ON FUNCTION immo_point_raw_quantity(integer, date, date, jsonb) IS 'Rohmenge eines Zählwerks zwischen Stand am Vortag des Beginns und Stand am Ende (Hilfsfunktion der Verbrauchsberechnung)';
COMMENT ON FUNCTION immo_point_consumption(integer, date, date, jsonb) IS 'Verbrauch einer Messstelle im Zeitraum: physisch (Zählwerk, Summenwert, Ereignis, Bestand, skaliert) und virtuell über Terme mit Koeffizient (Rest gleich Hauptzähler minus Unterzähler); negativer Rest nach Regel der Messstelle (IMMO_NEGATIVE_RESIDUAL, Befund oder Kappung)';
COMMENT ON FUNCTION immo_meter_tree_node(integer, date, date, numeric, integer) IS 'Ein Knoten des Zählerbaums mit Gerät, Registern, letztem Stand, Zuordnungen, Verträgen, optional Verbrauch und Kindern (Tiefe höchstens 12)';
COMMENT ON FUNCTION immo_meter_tree(integer, date, date, integer) IS 'Zählerbaum ab einer Messstelle oder für alle Wurzeln eines Hauses mit Geräten, Registern und Zuordnungen';
