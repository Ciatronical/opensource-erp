-- Paket 1, Schritt C: Liefervertrag und Tarifcheck (A16).
--
-- Dateireihenfolge: p1c steht vor p2*, p3* ... und hinter p1a*. Alle Funktionen sind deshalb plpgsql (Aufrufe werden erst zur Laufzeit
-- gebunden); LANGUAGE sql nur dort, wo ausschliesslich Funktionen aus 00-core.sql oder aus früheren Dateien vorkommen.
--
-- Grundsätze
--   * Keine Rechtswerte im Code: Fristen der Grund- und Ersatzversorgung kommen aus immo_legal_param (fehlt ein Wert: IMMO_LEGAL_PARAM_MISSING),
--     Schwellen (Abweichung in Prozent, Vorlauf in Tagen, Mindestspanne, Alter der Referenz) aus plausibility_rules_immo.
--   * Preise stehen als Daten in supply_prices_immo (EUR oder ct je Einheit), Referenzpreise in reference_prices_immo mit Quelle und Stand.
--   * An ein Vergleichsportal gehen nur Postleitzahl und Verbrauch (Platzhalter {plz} {kwh}); jede andere Klammer in der Vorlage sperrt den Link.
--   * Befunde laufen über die Rechtsprüfung (compliance_findings_immo): idempotent, erledigen sich bei Entfall.
--
-- Fehlercodes: IMMO_PARAM, IMMO_NOT_FOUND, IMMO_LEGAL_PARAM_MISSING, IMMO_NOTICE_PERIOD, IMMO_CONFLICT.

-- ---------------------------------------------------------------------------------------------------------------------
-- A  Kleine Hilfen
-- ---------------------------------------------------------------------------------------------------------------------

-- Zahl aus einer Nutzlast: falscher Typ ergibt IMMO_PARAM statt eines Rohfehlers
CREATE OR REPLACE FUNCTION immo_p1c_num(p jsonb, k text) RETURNS numeric LANGUAGE plpgsql IMMUTABLE AS $$
DECLARE v_t text;
BEGIN
    IF p IS NULL OR jsonb_typeof(p) <> 'object' THEN RETURN NULL; END IF;
    v_t := NULLIF(btrim(p ->> k), '');
    IF v_t IS NULL THEN RETURN NULL; END IF;
    IF v_t !~ '^-?[0-9]{1,14}([.,][0-9]{1,8})?$' THEN
        PERFORM immo_raise('param', 'Der Wert muss eine Zahl sein', jsonb_build_object('field', k));
    END IF;
    RETURN replace(v_t, ',', '.')::numeric;
END
$$;

-- Prozentkodierung nach RFC 3986 (UTF-8, nur A-Z a-z 0-9 - _ . ~ bleiben)
CREATE OR REPLACE FUNCTION immo_p1c_urlenc(p_text text) RETURNS text LANGUAGE plpgsql IMMUTABLE AS $$
DECLARE
    v_b bytea;
    v_i integer;
    v_c integer;
    v_out text := '';
BEGIN
    IF p_text IS NULL THEN RETURN NULL; END IF;
    v_b := convert_to(p_text, 'UTF8');
    FOR v_i IN 0 .. length(v_b) - 1 LOOP
        v_c := get_byte(v_b, v_i);
        IF (v_c BETWEEN 48 AND 57) OR (v_c BETWEEN 65 AND 90) OR (v_c BETWEEN 97 AND 122) OR v_c IN (45, 46, 95, 126) THEN
            v_out := v_out || chr(v_c);
        ELSE
            v_out := v_out || '%' || upper(lpad(to_hex(v_c), 2, '0'));
        END IF;
    END LOOP;
    RETURN v_out;
END
$$;

-- Umrechnung zwischen zwei Einheiten derselben Grösse: wie viele p_from gehen auf eine p_to (kWh nach MWh: 1/1000)
CREATE OR REPLACE FUNCTION immo_p1c_unit_factor(p_from text, p_to text) RETURNS numeric LANGUAGE plpgsql STABLE AS $$
DECLARE a measure_units_immo%ROWTYPE; b measure_units_immo%ROWTYPE;
BEGIN
    IF p_from IS NULL OR p_to IS NULL THEN RETURN NULL; END IF;
    IF p_from = p_to THEN RETURN 1; END IF;
    SELECT * INTO a FROM measure_units_immo WHERE code = p_from;
    SELECT * INTO b FROM measure_units_immo WHERE code = p_to;
    IF a.code IS NULL OR b.code IS NULL THEN RETURN NULL; END IF;
    IF COALESCE(a.base_code, a.code) <> COALESCE(b.base_code, b.code) OR COALESCE(a.to_base, 0) = 0 OR COALESCE(b.to_base, 0) = 0 THEN RETURN NULL; END IF;
    RETURN b.to_base / a.to_base;
END
$$;

-- Zahlungen oder Preisstufen je Jahr aus dem Intervall (Monate laut billing_intervals_immo); einmalig und nach Nutzung: NULL
CREATE OR REPLACE FUNCTION immo_p1c_per_year(p_interval text) RETURNS numeric LANGUAGE sql STABLE AS $$
    SELECT CASE WHEN i.months IS NULL OR i.months <= 0 THEN NULL ELSE 12.0 / i.months END FROM billing_intervals_immo i WHERE i.code = p_interval
$$;

-- Prüft, ob ein Code im Katalog steht (Tabellenname nur aus dieser Datei); sonst IMMO_PARAM
CREATE OR REPLACE FUNCTION immo_p1c_chk(p_table text, p_value text, p_field text) RETURNS void LANGUAGE plpgsql STABLE AS $$
DECLARE v_ok boolean;
BEGIN
    IF p_value IS NULL THEN RETURN; END IF;
    IF p_table NOT IN ('media_immo', 'tariff_types_immo', 'measure_units_immo', 'billing_intervals_immo', 'price_kinds_immo', 'register_types_immo', 'data_sources_immo',
                       'term_types_immo', 'notice_terms_immo', 'contract_statuses_immo', 'comparison_portals_immo', 'reference_segments_immo') THEN
        PERFORM immo_raise('param', 'Unbekannter Katalog', jsonb_build_object('field', p_field));
    END IF;
    EXECUTE format('SELECT EXISTS (SELECT 1 FROM %I WHERE code = $1)', p_table) INTO v_ok USING p_value;
    IF NOT v_ok THEN PERFORM immo_raise('param', 'Unbekannter Wert', jsonb_build_object('field', p_field, 'value', p_value)); END IF;
END
$$;

-- Name einer Partei am Stichtag (jüngster gültiger Name)
CREATE OR REPLACE FUNCTION immo_p1c_party_name(p_party integer, p_on date DEFAULT CURRENT_DATE) RETURNS text LANGUAGE sql STABLE AS $$
    SELECT n.name FROM party_names_immo n WHERE n.party_id = p_party AND n.valid_from <= COALESCE(p_on, CURRENT_DATE)
     ORDER BY (n.valid_to IS NULL OR n.valid_to >= COALESCE(p_on, CURRENT_DATE)) DESC, n.valid_from DESC, n.id DESC LIMIT 1
$$;

-- Haus der Messstelle (direkt oder über die Einheit)
CREATE OR REPLACE FUNCTION immo_p1c_point_building(p_point integer) RETURNS integer LANGUAGE sql STABLE AS $$
    SELECT COALESCE(mp.building_id, (SELECT u.building_id FROM units_immo u WHERE u.id = mp.unit_id)) FROM meter_points_immo mp WHERE mp.id = p_point
$$;

-- Haus eines Liefervertrags (jüngste Zuordnung zuerst)
CREATE OR REPLACE FUNCTION immo_p1c_contract_building(p_contract integer) RETURNS integer LANGUAGE sql STABLE AS $$
    SELECT immo_p1c_point_building(cp.meter_point_id) FROM supply_contract_points_immo cp WHERE cp.contract_id = p_contract
     ORDER BY (cp.valid_to IS NULL) DESC, cp.valid_from DESC, cp.id LIMIT 1
$$;

-- ---------------------------------------------------------------------------------------------------------------------
-- B  Kündigungsfenster und frühester Wechseltermin
-- ---------------------------------------------------------------------------------------------------------------------
-- Ergebnis (Auszug): mode (basic_supply, fixed_term, auto_renew, min_term_then_open, open_ended, ended), window_state
--   (anytime, not_yet, open, expires, ended), latest_notice_on (letzter Zugang der Kündigung zum nächsten Laufzeitende), window_opens_on,
--   days_to_deadline, earliest_end_on (frühestes Vertragsende bei Kündigung ab dem Stichtag), earliest_switch_on (Tag danach), term_end_on.
CREATE OR REPLACE FUNCTION immo_tariff_notice(p_contract_id integer, p_on date DEFAULT CURRENT_DATE) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
DECLARE
    v_on     date := COALESCE(p_on, CURRENT_DATE);
    c        contracts_immo%ROWTYPE;
    s        supply_contracts_immo%ROWTYPE;
    v_mode   text;
    v_m      integer;
    v_d      integer;
    v_term   text;
    v_region text;
    v_thr    numeric := immo_plaus_threshold('tariff_notice_soon', v_on);
    v_e      date;
    v_last   date;
    v_end    date;
    v_raw    date;
    v_roll   integer := 0;
    v_ren    integer;
    v_hints  jsonb := '[]'::jsonb;
    v_state  text;
    v_days   integer;
    v_opens  date;
    v_auto_end date;
    v_gv_days integer;
    v_missed boolean := false;
BEGIN
    SELECT * INTO c FROM contracts_immo WHERE id = p_contract_id;
    SELECT * INTO s FROM supply_contracts_immo WHERE contract_id = p_contract_id;
    IF c.id IS NULL OR s.contract_id IS NULL THEN
        PERFORM immo_raise('not_found', 'Liefervertrag nicht gefunden', jsonb_build_object('contract_id', p_contract_id));
    END IF;
    v_region := COALESCE((SELECT b.municipality_code FROM buildings_immo b WHERE b.id = immo_p1c_contract_building(p_contract_id)), 'DE');
    v_m := c.notice_months;
    v_d := CASE WHEN COALESCE(c.extra ->> 'notice_days', '') ~ '^[0-9]{1,4}$' THEN (c.extra ->> 'notice_days')::integer END;
    v_term := c.notice_term_code;

    IF c.status_code IN ('ended', 'cancelled') OR (c.valid_to IS NOT NULL AND c.valid_to < v_on AND COALESCE(c.term_type_code, '') <> 'auto_renew') THEN
        RETURN jsonb_build_object('contract_id', p_contract_id, 'on', v_on, 'mode', 'ended', 'window_state', 'ended', 'hints', '[]'::jsonb);
    END IF;

    IF s.tariff_type_code IN ('basic_supply', 'ersatz_supply') THEN
        -- Grund- und Ersatzversorgung: Frist aus den Rechtsparametern, kein fester Termin
        v_mode := 'basic_supply';
        v_gv_days := immo_p4_preq('tariff.basic_supply_notice_days', v_on, c.owner_id, v_region)::integer;
        v_end := v_on + v_gv_days;
        IF s.tariff_type_code = 'ersatz_supply' THEN
            v_auto_end := immo_p2_add_months(c.valid_from, immo_p4_preq('tariff.ersatz_supply_max_months', v_on, c.owner_id, v_region)::integer);
            v_hints := v_hints || jsonb_build_array(jsonb_build_object('code', 'ersatz_supply_ends', 'date', v_auto_end));
        END IF;
        RETURN jsonb_build_object('contract_id', p_contract_id, 'on', v_on, 'mode', v_mode, 'window_state', 'anytime',
            'notice_days', v_gv_days, 'notice_months', NULL, 'notice_term_code', NULL, 'latest_notice_on', NULL, 'window_opens_on', NULL, 'days_to_deadline', NULL,
            'earliest_end_on', v_end, 'earliest_switch_on', v_end + 1, 'term_end_on', v_auto_end,
            'legal_ref', (immo_legal_param('tariff.basic_supply_notice_days', v_region, v_on, '', c.owner_id, false) ->> 'legal_ref'), 'hints', v_hints);
    END IF;

    v_mode := COALESCE(c.term_type_code, 'open_ended');
    IF v_mode NOT IN ('fixed_term', 'auto_renew', 'min_term_then_open', 'open_ended') THEN v_mode := 'open_ended'; END IF;
    IF v_mode <> 'fixed_term' AND v_m IS NULL AND v_d IS NULL THEN
        v_hints := v_hints || jsonb_build_array(jsonb_build_object('code', 'notice_unknown'));
    END IF;
    v_m := COALESCE(v_m, 0);
    v_d := COALESCE(v_d, 0);

    IF v_mode = 'fixed_term' THEN
        v_e := COALESCE(c.valid_to, c.min_term_until);
        IF v_e IS NULL THEN
            v_hints := v_hints || jsonb_build_array(jsonb_build_object('code', 'term_end_unknown'));
            RETURN jsonb_build_object('contract_id', p_contract_id, 'on', v_on, 'mode', v_mode, 'window_state', 'expires', 'latest_notice_on', NULL, 'earliest_end_on', NULL,
                'earliest_switch_on', NULL, 'term_end_on', NULL, 'hints', v_hints);
        END IF;
        IF v_e < v_on THEN v_hints := v_hints || jsonb_build_array(jsonb_build_object('code', 'term_expired', 'date', v_e)); END IF;
        RETURN jsonb_build_object('contract_id', p_contract_id, 'on', v_on, 'mode', v_mode, 'window_state', 'expires', 'latest_notice_on', NULL, 'window_opens_on', NULL,
            'days_to_deadline', NULL, 'earliest_end_on', v_e, 'earliest_switch_on', v_e + 1, 'term_end_on', v_e, 'hints', v_hints);
    END IF;

    IF v_mode = 'open_ended' OR (v_mode = 'min_term_then_open' AND (c.min_term_until IS NULL OR c.min_term_until < v_on)) THEN
        -- jederzeit kündbar: frühestes Ende = Zugang heute plus Frist, auf den Kündigungstermin gerastert
        v_raw := immo_p2_add_months(v_on + 1, v_m) - 1 + v_d;
        v_end := immo_p2_grid_next(v_raw, v_term, c.notice_ref_month, c.notice_ref_day);
        RETURN jsonb_build_object('contract_id', p_contract_id, 'on', v_on, 'mode', v_mode, 'window_state', 'anytime', 'notice_months', c.notice_months, 'notice_days', v_d,
            'notice_term_code', v_term, 'latest_notice_on', NULL, 'window_opens_on', NULL, 'days_to_deadline', NULL, 'earliest_end_on', v_end, 'earliest_switch_on', v_end + 1,
            'term_end_on', NULL, 'hints', v_hints);
    END IF;

    -- befristet mit Verlängerung oder Mindestlaufzeit: Ende der laufenden Laufzeit, Kündigung bis zum letzten Zugangstag
    v_ren := COALESCE(c.renewal_months, 12);
    IF v_mode = 'auto_renew' AND c.renewal_months IS NULL THEN v_hints := v_hints || jsonb_build_array(jsonb_build_object('code', 'renewal_unknown')); END IF;
    v_e := CASE WHEN v_mode = 'min_term_then_open' THEN c.min_term_until ELSE COALESCE(c.valid_to, c.min_term_until, immo_p2_add_months(c.valid_from, v_ren) - 1) END;
    v_last := immo_p2_add_months(v_e + 1, -v_m) - 1 - v_d;
    WHILE v_mode = 'auto_renew' AND v_last < v_on AND v_roll < 600 LOOP
        v_e := immo_p2_add_months(v_e + 1, v_ren) - 1;
        v_last := immo_p2_add_months(v_e + 1, -v_m) - 1 - v_d;
        v_roll := v_roll + 1; v_missed := true;
    END LOOP;
    IF v_mode = 'min_term_then_open' AND v_last < v_on THEN
        -- Frist zum Ende der Mindestlaufzeit verpasst: Kündigung dennoch möglich, wirkt erst nach dem Ende der Mindestlaufzeit mit der Frist
        v_end := GREATEST(v_e, immo_p2_grid_next(immo_p2_add_months(v_on + 1, v_m) - 1 + v_d, v_term, c.notice_ref_month, c.notice_ref_day));
        RETURN jsonb_build_object('contract_id', p_contract_id, 'on', v_on, 'mode', v_mode, 'window_state', 'anytime', 'notice_months', c.notice_months, 'notice_days', v_d, 'notice_term_code', v_term,
            'latest_notice_on', NULL, 'window_opens_on', NULL, 'days_to_deadline', NULL, 'earliest_end_on', v_end, 'earliest_switch_on', v_end + 1, 'term_end_on', v_e, 'hints', v_hints);
    END IF;
    v_days := v_last - v_on;
    v_opens := CASE WHEN v_thr IS NULL THEN NULL ELSE v_last - v_thr::integer END;
    v_state := CASE WHEN v_opens IS NOT NULL AND v_on < v_opens THEN 'not_yet' ELSE 'open' END;
    IF v_missed THEN v_hints := v_hints || jsonb_build_array(jsonb_build_object('code', 'previous_term_missed', 'periods', v_roll)); END IF;
    RETURN jsonb_build_object('contract_id', p_contract_id, 'on', v_on, 'mode', v_mode, 'window_state', v_state, 'notice_months', c.notice_months, 'notice_days', v_d, 'notice_term_code', v_term,
        'latest_notice_on', v_last, 'window_opens_on', v_opens, 'days_to_deadline', v_days, 'earliest_end_on', v_e, 'earliest_switch_on', v_e + 1, 'term_end_on', v_e, 'hints', v_hints);
END
$$;

-- ---------------------------------------------------------------------------------------------------------------------
-- C  Jahresverbrauch aus den Ablesungen
-- ---------------------------------------------------------------------------------------------------------------------
-- Je Messstelle des Liefervertrags: letzte Ablesung bis zum Stichtag und die Ablesung, die ein Jahr davor am nächsten liegt; Verbrauch
-- zwischen beiden (immo_point_consumption), bei kürzerer oder längerer Spanne auf 365 Tage hochgerechnet. Ohne brauchbare Ablesungen
-- ist basis = none (der Aufrufer fällt auf den Prognosewert zurück).
CREATE OR REPLACE FUNCTION immo_tariff_consumption(p_contract_id integer, p_on date DEFAULT CURRENT_DATE) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
DECLARE
    v_on     date := COALESCE(p_on, CURRENT_DATE);
    v_min    numeric := COALESCE(immo_plaus_threshold('tariff_consumption_min_days', v_on), 1);
    v_tol    numeric := COALESCE(immo_plaus_threshold('tariff_consumption_year_tolerance_days', v_on), 0);
    r        record;
    v_r2     date;
    v_r1     date;
    v_cons   jsonb;
    v_pts    jsonb := '[]'::jsonb;
    v_qty    numeric := 0;
    v_kwh    numeric := 0;
    v_kwh_ok boolean := true;
    v_n      integer := 0;
    v_span   integer;
    v_span_max integer := 0;
    v_span_min integer := NULL;
    v_unit   text;
    v_find   jsonb := '[]'::jsonb;
    v_factor numeric;
    v_from   date;
    v_to     date;
BEGIN
    FOR r IN SELECT cp.meter_point_id FROM supply_contract_points_immo cp
              WHERE cp.contract_id = p_contract_id AND cp.valid_from <= v_on AND (cp.valid_to IS NULL OR cp.valid_to >= v_on - 365)
              ORDER BY cp.is_primary DESC NULLS LAST, cp.id LOOP
        SELECT max(m.reading_date) INTO v_r2 FROM meter_readings_immo m
         WHERE m.meter_point_id = r.meter_point_id AND m.reading_date <= v_on AND m.value IS NOT NULL AND m.quality_code <> 'rejected';
        v_r1 := NULL;
        IF v_r2 IS NOT NULL THEN
            SELECT m.reading_date INTO v_r1 FROM meter_readings_immo m
             WHERE m.meter_point_id = r.meter_point_id AND m.reading_date < v_r2 AND m.value IS NOT NULL AND m.quality_code <> 'rejected'
             GROUP BY m.reading_date ORDER BY abs((v_r2 - 365) - m.reading_date), m.reading_date DESC LIMIT 1;
        END IF;
        IF v_r2 IS NULL OR v_r1 IS NULL THEN
            v_pts := v_pts || jsonb_build_array(jsonb_build_object('meter_point_id', r.meter_point_id, 'basis', 'none'));
            v_find := v_find || to_jsonb('reading_missing'::text);
            CONTINUE;
        END IF;
        v_span := v_r2 - v_r1;
        BEGIN
            v_cons := immo_point_consumption(r.meter_point_id, v_r1 + 1, v_r2, '{}'::jsonb);
        EXCEPTION WHEN OTHERS THEN
            v_cons := jsonb_build_object('quantity', NULL, 'basis', 'none', 'findings', jsonb_build_array('consumption_error'));
        END;
        IF (v_cons ->> 'quantity') IS NULL OR (v_cons ->> 'quantity')::numeric < 0 OR COALESCE(v_cons ->> 'basis', 'none') = 'none' THEN
            v_pts := v_pts || jsonb_build_array(jsonb_build_object('meter_point_id', r.meter_point_id, 'basis', 'none', 'findings', COALESCE(v_cons -> 'findings', '[]'::jsonb)));
            v_find := v_find || to_jsonb('reading_missing'::text);
            CONTINUE;
        END IF;
        v_n := v_n + 1;
        v_qty := v_qty + (v_cons ->> 'quantity')::numeric;
        IF (v_cons ->> 'quantity_kwh') IS NULL THEN v_kwh_ok := false; ELSE v_kwh := v_kwh + (v_cons ->> 'quantity_kwh')::numeric; END IF;
        v_unit := COALESCE(v_unit, v_cons ->> 'unit');
        v_span_max := GREATEST(v_span_max, v_span);
        v_span_min := LEAST(COALESCE(v_span_min, v_span), v_span);
        v_from := LEAST(COALESCE(v_from, v_r1), v_r1); v_to := GREATEST(COALESCE(v_to, v_r2), v_r2);
        v_pts := v_pts || jsonb_build_array(jsonb_build_object('meter_point_id', r.meter_point_id, 'basis', v_cons ->> 'basis', 'from', v_r1, 'to', v_r2, 'span_days', v_span,
                     'quantity', (v_cons ->> 'quantity')::numeric, 'quantity_kwh', (v_cons ->> 'quantity_kwh')::numeric, 'unit', v_cons ->> 'unit'));
        v_find := v_find || COALESCE(v_cons -> 'findings', '[]'::jsonb);
    END LOOP;

    IF v_n = 0 OR v_span_min < v_min THEN
        RETURN jsonb_build_object('basis', 'none', 'points', v_pts, 'span_days', v_span_min, 'min_span_days', v_min,
            'findings', (SELECT COALESCE(jsonb_agg(DISTINCT x), '[]'::jsonb) FROM jsonb_array_elements(v_find) x),
            'too_short', v_n > 0);
    END IF;
    v_factor := CASE WHEN abs(v_span_max - 365) <= v_tol THEN 1 ELSE 365.0 / v_span_max END;
    RETURN jsonb_build_object('basis', 'readings', 'points', v_pts, 'from', v_from, 'to', v_to, 'span_days', v_span_max, 'min_span_days', v_min,
        'raw_quantity', round(v_qty, 4), 'raw_quantity_kwh', CASE WHEN v_kwh_ok THEN round(v_kwh, 4) END,
        'unit', v_unit, 'factor', round(v_factor, 8), 'is_projected', v_factor <> 1,
        'annual_quantity', round(v_qty * v_factor, 4), 'annual_quantity_kwh', CASE WHEN v_kwh_ok THEN round(v_kwh * v_factor, 4) END,
        'findings', (SELECT COALESCE(jsonb_agg(DISTINCT x), '[]'::jsonb) FROM jsonb_array_elements(v_find) x));
END
$$;

-- ---------------------------------------------------------------------------------------------------------------------
-- D  Preisstände und Jahreskosten
-- ---------------------------------------------------------------------------------------------------------------------
-- Preisstände eines Vertrags, die am Stichtag gelten (dynamischer Tarif: Arbeitspreis als tagesgewichteter Mittelwert der letzten 365 Tage)
CREATE OR REPLACE FUNCTION immo_tariff_prices(p_contract_id integer, p_on date DEFAULT CURRENT_DATE) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
DECLARE
    v_on  date := COALESCE(p_on, CURRENT_DATE);
    v_dyn boolean;
    v_res jsonb;
BEGIN
    SELECT COALESCE(s.is_dynamic, false) OR COALESCE(t.is_dynamic, false) INTO v_dyn
      FROM supply_contracts_immo s LEFT JOIN tariff_types_immo t ON t.code = s.tariff_type_code WHERE s.contract_id = p_contract_id;
    SELECT COALESCE(jsonb_agg(jsonb_build_object('id', p.id, 'price_kind_code', p.price_kind_code, 'register_type_code', p.register_type_code, 'amount', p.amount, 'unit_code', p.unit_code,
               'per_interval_code', p.per_interval_code, 'is_gross', COALESCE(p.is_gross, true), 'tax_rate', p.tax_rate, 'currency', COALESCE(p.currency, 'EUR'), 'is_dynamic', COALESCE(p.is_dynamic, false),
               'valid_from', p.valid_from, 'valid_to', p.valid_to) ORDER BY p.price_kind_code, p.register_type_code NULLS FIRST, p.valid_from), '[]'::jsonb) INTO v_res
      FROM supply_prices_immo p
     WHERE p.contract_id = p_contract_id AND p.valid_from <= v_on AND (p.valid_to IS NULL OR p.valid_to >= v_on) AND NOT (COALESCE(v_dyn, false) AND COALESCE(p.is_dynamic, false));
    IF COALESCE(v_dyn, false) THEN
        -- Monatspreise: Mittelwert über die letzten 365 Tage, gewichtet mit den Tagen der Gültigkeit
        SELECT v_res || COALESCE(jsonb_agg(jsonb_build_object('price_kind_code', 'work_price', 'register_type_code', NULL, 'amount', round(x.avg_amount, 6), 'unit_code', x.unit_code,
                   'per_interval_code', NULL, 'is_gross', x.is_gross, 'tax_rate', x.tax_rate, 'currency', 'EUR', 'is_dynamic', true, 'day_weighted', true, 'days', x.days)), '[]'::jsonb) INTO v_res
          FROM (SELECT sum(w.amount_eur * w.days) / NULLIF(sum(w.days), 0) AS avg_amount, max(w.unit_code) AS unit_code, bool_and(w.is_gross) AS is_gross, max(w.tax_rate) AS tax_rate, sum(w.days) AS days
                  FROM (SELECT CASE WHEN COALESCE(p.currency, 'EUR') = 'ct' THEN p.amount / 100 ELSE p.amount END AS amount_eur, p.unit_code, COALESCE(p.is_gross, true) AS is_gross, p.tax_rate,
                               GREATEST(LEAST(COALESCE(p.valid_to, v_on), v_on) - GREATEST(p.valid_from, v_on - 364) + 1, 0) AS days
                          FROM supply_prices_immo p
                         WHERE p.contract_id = p_contract_id AND COALESCE(p.is_dynamic, false) AND p.price_kind_code = 'work_price'
                           AND p.valid_from <= v_on AND (p.valid_to IS NULL OR p.valid_to >= v_on - 364)) w WHERE w.days > 0) x
         WHERE x.avg_amount IS NOT NULL;
    END IF;
    RETURN v_res;
END
$$;

-- Jahreskosten aus einer Preisliste (Felder wie in immo_tariff_prices) und einer Jahresmenge in der Einheit des Arbeitspreises.
-- Alles brutto, soweit der Steuersatz bekannt ist (is_gross = false im Ergebnis, wenn nicht). p_opts: ht_share (0 bis 1), dynamic_markup.
CREATE OR REPLACE FUNCTION immo_tariff_cost(p_prices jsonb, p_quantity numeric, p_opts jsonb DEFAULT '{}'::jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
DECLARE
    pr       jsonb;
    v_amt    numeric;
    v_g      numeric;
    v_cost   numeric;
    v_work   numeric := 0;
    v_base   numeric := 0;
    v_other  numeric := 0;
    v_gross  boolean := true;
    v_flags  jsonb := '[]'::jsonb;
    v_lines  jsonb := '[]'::jsonb;
    v_ht     numeric;
    v_nt     numeric;
    v_tot    numeric;
    v_unit   text;
    v_share  numeric := immo_p1c_num(COALESCE(p_opts, '{}'::jsonb), 'ht_share');
    v_py     numeric;
    v_wp     numeric;
    v_markup numeric := immo_p1c_num(COALESCE(p_opts, '{}'::jsonb), 'dynamic_markup');
    v_has_total boolean := false;
BEGIN
    IF p_prices IS NULL OR jsonb_typeof(p_prices) <> 'array' THEN p_prices := '[]'::jsonb; END IF;
    FOR pr IN SELECT x FROM jsonb_array_elements(p_prices) x LOOP
        v_amt := (pr ->> 'amount')::numeric;
        IF v_amt IS NULL THEN CONTINUE; END IF;
        IF COALESCE(pr ->> 'currency', 'EUR') = 'ct' THEN v_amt := v_amt / 100; END IF;
        IF COALESCE((pr ->> 'is_gross')::boolean, true) THEN
            v_g := 1;
        ELSIF (pr ->> 'tax_rate') IS NOT NULL THEN
            v_g := 1 + (pr ->> 'tax_rate')::numeric / 100;
        ELSE
            v_g := 1; v_gross := false;
            v_flags := v_flags || jsonb_build_array(jsonb_build_object('code', 'tax_rate_missing', 'price_kind_code', pr ->> 'price_kind_code'));
        END IF;
        IF pr ->> 'price_kind_code' = 'work_price' THEN v_unit := COALESCE(v_unit, pr ->> 'unit_code'); END IF;
        CASE pr ->> 'price_kind_code'
            WHEN 'work_price' THEN
                IF COALESCE(pr ->> 'register_type_code', 'total') = 'ht' THEN v_ht := v_amt * v_g;
                ELSIF pr ->> 'register_type_code' = 'nt' THEN v_nt := v_amt * v_g;
                ELSE v_tot := COALESCE(v_tot, 0) + v_amt * v_g; v_has_total := true; END IF;
            WHEN 'base_price', 'meter_fee' THEN
                v_py := immo_p1c_per_year(pr ->> 'per_interval_code');
                IF v_py IS NULL THEN
                    v_flags := v_flags || jsonb_build_array(jsonb_build_object('code', 'interval_unknown', 'price_kind_code', pr ->> 'price_kind_code'));
                ELSE
                    v_cost := v_amt * v_g * v_py; v_base := v_base + v_cost;
                    v_lines := v_lines || jsonb_build_array(jsonb_build_object('price_kind_code', pr ->> 'price_kind_code', 'amount', v_amt, 'per_year', v_py, 'cost_gross', round(v_cost, 4)));
                END IF;
            WHEN 'grid_fee', 'dynamic_markup' THEN
                v_cost := v_amt * v_g * COALESCE(p_quantity, 0); v_other := v_other + v_cost;
                v_lines := v_lines || jsonb_build_array(jsonb_build_object('price_kind_code', pr ->> 'price_kind_code', 'amount', v_amt, 'cost_gross', round(v_cost, 4)));
            WHEN 'power_price' THEN
                v_flags := v_flags || jsonb_build_array(jsonb_build_object('code', 'power_price_ignored'));
            ELSE NULL;
        END CASE;
    END LOOP;
    -- Arbeitspreis: Gesamtpreis, sonst HT und NT (Anteil aus ht_share, sonst gleich gewichtet mit Hinweis)
    IF v_has_total THEN
        v_wp := v_tot;
    ELSIF v_ht IS NOT NULL AND v_nt IS NOT NULL THEN
        IF v_share IS NULL THEN
            v_share := 0.5; v_flags := v_flags || jsonb_build_array(jsonb_build_object('code', 'ht_nt_split_assumed'));
        ELSIF v_share < 0 OR v_share > 1 THEN
            PERFORM immo_raise('param', 'Der Anteil Hochtarif muss zwischen 0 und 1 liegen', jsonb_build_object('field', 'ht_share'));
        END IF;
        v_wp := v_ht * v_share + v_nt * (1 - v_share);
    ELSE
        v_wp := COALESCE(v_ht, v_nt);
    END IF;
    IF v_markup IS NOT NULL AND v_wp IS NOT NULL THEN v_wp := v_wp + v_markup; END IF;
    IF v_wp IS NOT NULL THEN
        v_work := v_wp * COALESCE(p_quantity, 0);
        v_lines := v_lines || jsonb_build_array(jsonb_build_object('price_kind_code', 'work_price', 'amount', round(v_wp, 6), 'quantity', p_quantity, 'cost_gross', round(v_work, 4)));
    END IF;
    RETURN jsonb_build_object('work_price', round(v_wp, 6), 'work_cost', round(v_work, 4), 'base_cost', round(v_base, 4), 'other_cost', round(v_other, 4),
        'total_cost', round(v_work + v_base + v_other, 4), 'quantity', p_quantity, 'unit_code', v_unit, 'is_gross', v_gross,
        'effective_price', CASE WHEN COALESCE(p_quantity, 0) > 0 AND v_wp IS NOT NULL THEN round((v_work + v_base + v_other) / p_quantity, 6) END,
        'has_work_price', v_wp IS NOT NULL, 'flags', v_flags, 'lines', v_lines);
END
$$;

-- ---------------------------------------------------------------------------------------------------------------------
-- E  Referenzpreis
-- ---------------------------------------------------------------------------------------------------------------------
-- Treffer in reference_prices_immo: Medium, Preisart Arbeitspreis, Segment, Gebiet (genauestes zuerst), Verbrauchsband, am Stichtag gültig.
-- Preis in die Einheit p_unit umgerechnet. Alter: Prüfdatum (sonst Beginn der Gültigkeit) gegen die Schwelle tariff_reference_stale.
CREATE OR REPLACE FUNCTION immo_tariff_reference(p_medium text, p_segment text, p_region text, p_quantity numeric, p_unit text, p_on date DEFAULT CURRENT_DATE, p_basis text DEFAULT 'all_in') RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
DECLARE
    v_on    date := COALESCE(p_on, CURRENT_DATE);
    v_chain text[] := immo_region_chain(COALESCE(NULLIF(p_region, ''), 'DE'));
    r       reference_prices_immo%ROWTYPE;
    v_f     numeric;
    v_stale numeric := immo_plaus_threshold('tariff_reference_stale', v_on);
    v_qty_ref numeric;
BEGIN
    IF v_chain IS NULL OR cardinality(v_chain) = 0 THEN v_chain := ARRAY['DE']; END IF;
    FOR r IN SELECT x.* FROM reference_prices_immo x
              WHERE x.medium_code = p_medium AND x.price_kind_code = 'work_price' AND x.segment_code = p_segment
                AND (x.region_code IS NULL OR x.region_code = ANY (v_chain))
                AND x.valid_from <= v_on AND (x.valid_to IS NULL OR x.valid_to >= v_on)
                AND COALESCE(x.extra ->> 'basis', 'all_in') = p_basis
              ORDER BY COALESCE(array_position(v_chain, x.region_code), 99), x.valid_from DESC, x.id DESC LOOP
        v_f := immo_p1c_unit_factor(r.unit_code, p_unit);     -- Einheiten des Referenzpreises je p_unit
        IF v_f IS NULL THEN CONTINUE; END IF;
        -- Verbrauchsband in der Einheit des Referenzpreises
        v_qty_ref := CASE WHEN p_quantity IS NULL THEN NULL ELSE p_quantity * v_f END;
        IF v_qty_ref IS NOT NULL AND ((r.consumption_from IS NOT NULL AND v_qty_ref < r.consumption_from) OR (r.consumption_to IS NOT NULL AND v_qty_ref > r.consumption_to)) THEN CONTINUE; END IF;
        RETURN jsonb_build_object('found', true, 'id', r.id, 'value', round(r.value * v_f, 6), 'value_original', r.value, 'unit_code', p_unit, 'unit_original', r.unit_code,
            'is_gross', COALESCE(r.is_gross, true), 'segment_code', r.segment_code, 'region_code', r.region_code, 'source', r.source, 'source_url', r.source_url,
            'verified_on', r.verified_on, 'valid_from', r.valid_from, 'valid_to', r.valid_to, 'basis', COALESCE(r.extra ->> 'basis', 'all_in'),
            'age_days', v_on - COALESCE(r.verified_on, r.valid_from), 'is_stale', v_stale IS NOT NULL AND (v_on - COALESCE(r.verified_on, r.valid_from)) > v_stale, 'note', r.note);
    END LOOP;
    RETURN jsonb_build_object('found', false);
END
$$;

-- ---------------------------------------------------------------------------------------------------------------------
-- F  Links zu Vergleichsportalen (nur Postleitzahl und Verbrauch)
-- ---------------------------------------------------------------------------------------------------------------------
-- Platzhalter: {plz}, {kwh} (auch {verbrauch_kwh}), {ht_kwh}, {nt_kwh}. Jede andere Klammer sperrt den Link (nichts anderes darf hinausgehen).
CREATE OR REPLACE FUNCTION immo_tariff_portals(p_medium text, p_zip text, p_kwh numeric, p_ht_kwh numeric DEFAULT NULL, p_nt_kwh numeric DEFAULT NULL) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
DECLARE
    r      comparison_portals_immo%ROWTYPE;
    v_url  text;
    v_res  jsonb := '[]'::jsonb;
    v_zip  text := NULLIF(btrim(p_zip), '');
    v_ok   boolean;
    v_reason text;
    v_rest text;
BEGIN
    FOR r IN SELECT * FROM comparison_portals_immo x WHERE (x.medium_code IS NULL OR x.medium_code = p_medium) ORDER BY (x.medium_code IS NULL), x.sort, x.code LOOP
        v_url := r.url_template; v_ok := v_url IS NOT NULL; v_reason := NULL;
        IF v_url IS NOT NULL THEN
            v_rest := regexp_replace(v_url, '\{(plz|kwh|verbrauch_kwh|ht_kwh|nt_kwh)\}', '', 'g');
            IF v_rest ~ '[{}]' THEN v_ok := false; v_reason := 'unknown_placeholder'; END IF;
            IF v_ok AND v_url ~ '\{plz\}' AND (v_zip IS NULL OR v_zip !~ '^[0-9]{5}$') THEN v_ok := false; v_reason := 'zipcode_missing'; END IF;
            IF v_ok AND v_url ~ '\{(kwh|verbrauch_kwh)\}' AND (p_kwh IS NULL OR p_kwh <= 0) THEN v_ok := false; v_reason := 'consumption_missing'; END IF;
            IF v_ok AND v_url ~ '\{ht_kwh\}' AND p_ht_kwh IS NULL THEN v_ok := false; v_reason := 'ht_nt_missing'; END IF;
            IF v_ok AND v_url ~ '\{nt_kwh\}' AND p_nt_kwh IS NULL THEN v_ok := false; v_reason := 'ht_nt_missing'; END IF;
            IF v_ok THEN
                v_url := replace(v_url, '{plz}', immo_p1c_urlenc(v_zip));
                v_url := replace(v_url, '{kwh}', immo_p1c_urlenc(round(COALESCE(p_kwh, 0))::bigint::text));
                v_url := replace(v_url, '{verbrauch_kwh}', immo_p1c_urlenc(round(COALESCE(p_kwh, 0))::bigint::text));
                v_url := replace(v_url, '{ht_kwh}', immo_p1c_urlenc(round(COALESCE(p_ht_kwh, 0))::bigint::text));
                v_url := replace(v_url, '{nt_kwh}', immo_p1c_urlenc(round(COALESCE(p_nt_kwh, 0))::bigint::text));
            ELSE
                v_url := NULL;
            END IF;
        END IF;
        v_res := v_res || jsonb_build_array(jsonb_build_object('code', r.code, 'name', r.name, 'url', v_url, 'active', COALESCE(r.active, false),
            'parametrized', r.url_template IS NOT NULL AND r.url_template ~ '\{(plz|kwh|verbrauch_kwh)\}', 'medium_code', r.medium_code, 'blocked_reason', v_reason,
            'supports_commercial', COALESCE(r.supports_commercial, false), 'supports_ht_nt', COALESCE(r.supports_ht_nt, false), 'note', r.note,
            'status', CASE WHEN NOT COALESCE(r.active, false) THEN 'inactive' WHEN v_url IS NULL THEN 'blocked' ELSE 'ready' END));
    END LOOP;
    RETURN v_res;
END
$$;

-- ---------------------------------------------------------------------------------------------------------------------
-- G  Der Tarifvergleich (nur lesend)
-- ---------------------------------------------------------------------------------------------------------------------
-- Schwere eines Hinweises aus der Datenzeile der Plausibilitätsregel (Standard info)
CREATE OR REPLACE FUNCTION immo_p1c_flag(p_code text, p_rule text, p_data jsonb DEFAULT '{}'::jsonb, p_on date DEFAULT CURRENT_DATE) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
DECLARE v_sev text;
BEGIN
    SELECT r.severity_code INTO v_sev FROM plausibility_rules_immo r
     WHERE r.code = p_rule AND r.is_active AND r.valid_from <= COALESCE(p_on, CURRENT_DATE) AND (r.valid_to IS NULL OR r.valid_to >= COALESCE(p_on, CURRENT_DATE))
     ORDER BY r.valid_from DESC LIMIT 1;
    RETURN jsonb_build_object('code', p_code, 'rule', p_rule, 'severity', COALESCE(v_sev, 'info')) || COALESCE(p_data, '{}'::jsonb);
END
$$;

-- Tarifvergleich eines Liefervertrags zum Stichtag, ohne etwas zu speichern (Grundlage von Check, Übersicht und Angebotsvergleich).
-- p_opts: prices (Preisliste statt der gespeicherten), quantity und unit (Jahresmenge vorgeben), segment_code, ht_share, no_portals.
CREATE OR REPLACE FUNCTION immo_tariff_calc(p_contract_id integer, p_on date DEFAULT CURRENT_DATE, p_opts jsonb DEFAULT '{}'::jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
DECLARE
    v_on      date := COALESCE(p_on, CURRENT_DATE);
    v_opts    jsonb := CASE WHEN jsonb_typeof(p_opts) = 'object' THEN p_opts ELSE '{}'::jsonb END;
    c         contracts_immo%ROWTYPE;
    s         supply_contracts_immo%ROWTYPE;
    v_bld     integer;
    v_region  text;
    v_zip     text;
    v_prices  jsonb;
    v_unit    text;
    v_cons    jsonb;
    v_qty     numeric;
    v_qty_basis text := 'none';
    v_qty_unit text;
    v_cq      numeric;
    v_f       numeric;
    v_cost    jsonb;
    v_total   numeric;
    v_eff     numeric;
    v_bonus   numeric;
    v_seg     text;
    v_ref     jsonb;
    v_ref_own jsonb;
    v_ref_val numeric;
    v_dev     numeric;
    v_save    numeric;
    v_thr     numeric;
    v_thr_g   numeric;
    v_flags   jsonb := '[]'::jsonb;
    v_notice  jsonb;
    v_verdict text;
    v_ampel   text;
    v_has_work boolean;
    v_expensive boolean := false;
    v_pp      jsonb;
    v_pp_n    numeric;
    v_pp_year numeric;
    v_pp_dev  numeric;
    v_pp_thr  numeric;
    v_kwh     numeric;
    v_portals jsonb := '[]'::jsonb;
    v_p0      jsonb;
    v_hints   jsonb := '[]'::jsonb;
    v_share   numeric;
    v_guar    date;
    v_nd      integer;
    v_cost_opts jsonb;
    v_is_basic boolean;
    v_ersatz  boolean;
    v_warn    boolean;
BEGIN
    SELECT * INTO c FROM contracts_immo WHERE id = p_contract_id;
    SELECT * INTO s FROM supply_contracts_immo WHERE contract_id = p_contract_id;
    IF c.id IS NULL OR s.contract_id IS NULL THEN
        PERFORM immo_raise('not_found', 'Liefervertrag nicht gefunden', jsonb_build_object('contract_id', p_contract_id));
    END IF;
    v_bld := immo_p1c_contract_building(p_contract_id);
    SELECT COALESCE(b.municipality_code, 'DE'), b.zipcode INTO v_region, v_zip FROM buildings_immo b WHERE b.id = v_bld;
    v_region := COALESCE(v_region, 'DE');
    v_zip := COALESCE(NULLIF(btrim(s.supply_zipcode), ''), v_zip);
    v_is_basic := s.tariff_type_code IN ('basic_supply', 'ersatz_supply');
    v_ersatz := s.tariff_type_code = 'ersatz_supply';

    -- Preisliste: vorgegeben (Angebot) oder gespeichert
    v_prices := CASE WHEN jsonb_typeof(v_opts -> 'prices') = 'array' THEN v_opts -> 'prices' ELSE immo_tariff_prices(p_contract_id, v_on) END;
    SELECT x ->> 'unit_code' INTO v_unit FROM jsonb_array_elements(v_prices) x WHERE x ->> 'price_kind_code' = 'work_price' AND x ->> 'unit_code' IS NOT NULL LIMIT 1;
    v_has_work := EXISTS (SELECT 1 FROM jsonb_array_elements(v_prices) x WHERE x ->> 'price_kind_code' = 'work_price' AND x ->> 'amount' IS NOT NULL);
    IF NOT v_has_work THEN v_flags := v_flags || jsonb_build_array(immo_p1c_flag('no_price_stand', 'tariff_no_price_stand', '{}'::jsonb, v_on)); END IF;

    -- Jahresmenge: vorgegeben, Ablesungen (hochgerechnet), sonst Prognose des Versorgers
    IF immo_p1c_num(v_opts, 'quantity') IS NOT NULL THEN
        v_qty := immo_p1c_num(v_opts, 'quantity'); v_qty_unit := COALESCE(NULLIF(v_opts ->> 'unit', ''), v_unit); v_qty_basis := 'given';
        v_cons := jsonb_build_object('basis', 'given');
        IF v_unit IS NOT NULL AND v_qty_unit IS DISTINCT FROM v_unit THEN
            v_f := immo_p1c_unit_factor(v_qty_unit, v_unit);
            v_qty := CASE WHEN v_f IS NULL THEN NULL ELSE v_qty / v_f END;
        END IF;
    ELSE
        v_cons := immo_tariff_consumption(p_contract_id, v_on);
        IF v_cons ->> 'basis' = 'readings' THEN
            v_unit := COALESCE(v_unit, v_cons ->> 'unit');
            IF (v_cons ->> 'unit') = v_unit THEN v_qty := (v_cons ->> 'annual_quantity')::numeric;
            ELSIF (v_cons ->> 'annual_quantity_kwh') IS NOT NULL AND immo_p1c_unit_factor('kwh', v_unit) IS NOT NULL THEN
                v_qty := (v_cons ->> 'annual_quantity_kwh')::numeric / immo_p1c_unit_factor('kwh', v_unit);
            ELSIF immo_p1c_unit_factor(v_cons ->> 'unit', v_unit) IS NOT NULL THEN
                v_qty := (v_cons ->> 'annual_quantity')::numeric / immo_p1c_unit_factor(v_cons ->> 'unit', v_unit);
            END IF;
            IF v_qty IS NOT NULL THEN v_qty_basis := CASE WHEN (v_cons ->> 'is_projected')::boolean THEN 'projected' ELSE 'readings' END; END IF;
        END IF;
        IF v_qty IS NULL AND s.expected_quantity IS NOT NULL THEN
            v_unit := COALESCE(v_unit, s.expected_unit_code);
            v_f := immo_p1c_unit_factor(s.expected_unit_code, v_unit);
            IF v_f IS NOT NULL THEN
                v_qty := s.expected_quantity / v_f; v_qty_basis := 'expected';
                v_flags := v_flags || jsonb_build_array(immo_p1c_flag('consumption_estimated', 'tariff_consumption_estimated',
                    jsonb_build_object('basis', 'expected', 'reading_findings', COALESCE(v_cons -> 'findings', '[]'::jsonb), 'too_short', COALESCE((v_cons ->> 'too_short')::boolean, false)), v_on));
            END IF;
        END IF;
        IF v_qty IS NULL THEN
            v_flags := v_flags || jsonb_build_array(immo_p1c_flag('consumption_missing', 'tariff_consumption_estimated', jsonb_build_object('basis', 'none'), v_on));
        END IF;
    END IF;

    -- Kosten
    v_share := COALESCE(immo_p1c_num(v_opts, 'ht_share'), CASE WHEN COALESCE(s.extra ->> 'ht_share', '') ~ '^[0-9.]{1,8}$' THEN (s.extra ->> 'ht_share')::numeric END);
    v_cost_opts := jsonb_build_object('ht_share', v_share);
    IF s.is_dynamic AND s.dynamic_markup IS NOT NULL AND NOT jsonb_exists(v_opts, 'prices') THEN v_cost_opts := v_cost_opts || jsonb_build_object('dynamic_markup', s.dynamic_markup); END IF;
    v_cost := immo_tariff_cost(v_prices, v_qty, v_cost_opts);
    v_flags := v_flags || COALESCE((SELECT jsonb_agg(immo_p1c_flag(f ->> 'code', 'tariff_' || (f ->> 'code'), f - 'code', v_on)) FROM jsonb_array_elements(v_cost -> 'flags') f), '[]'::jsonb);
    v_total := (v_cost ->> 'total_cost')::numeric;
    v_bonus := NULL;
    IF v_has_work AND v_qty IS NOT NULL AND v_qty > 0 THEN
        IF s.bonus_amount IS NOT NULL AND s.bonus_amount <> 0 AND NOT jsonb_exists(v_opts, 'prices') AND v_on < immo_p2_add_months(c.valid_from, 12) THEN
            v_bonus := s.bonus_amount; v_total := v_total - v_bonus;
        ELSIF (v_opts -> 'bonus') IS NOT NULL AND immo_p1c_num(v_opts, 'bonus') IS NOT NULL THEN
            v_bonus := immo_p1c_num(v_opts, 'bonus'); v_total := v_total - v_bonus;
        END IF;
        v_eff := v_total / v_qty;
    ELSE
        v_total := NULL;
    END IF;

    -- Referenzpreis (Segment der Gegenüberstellung: Neukunden bzw. Gewerbe; zusätzlich der eigene Segmentdurchschnitt)
    v_seg := COALESCE(NULLIF(v_opts ->> 'segment_code', ''), CASE WHEN s.tariff_type_code = 'commercial' THEN 'commercial' ELSE 'new_customer' END);
    v_ref := jsonb_build_object('found', false);
    IF v_unit IS NOT NULL THEN
        v_ref := immo_tariff_reference(s.medium_code, v_seg, v_region, v_qty, v_unit, v_on, 'all_in');
        IF NOT (v_ref ->> 'found')::boolean THEN
            v_ref := immo_tariff_reference(s.medium_code, v_seg, v_region, v_qty, v_unit, v_on, 'work_only');
        END IF;
        v_ref_own := immo_tariff_reference(s.medium_code, CASE WHEN v_is_basic THEN 'basic_supply' ELSE 'existing_customer' END, v_region, v_qty, v_unit, v_on, 'all_in');
    ELSE
        v_ref_own := jsonb_build_object('found', false);
    END IF;
    v_dev := NULL; v_save := NULL;
    IF (v_ref ->> 'found')::boolean AND v_eff IS NOT NULL THEN
        v_ref_val := (v_ref ->> 'value')::numeric;
        IF (v_ref ->> 'basis') = 'work_only' THEN
            v_eff := (v_cost ->> 'work_price')::numeric; v_total := v_eff * v_qty;
        END IF;
        IF NOT COALESCE((v_cost ->> 'is_gross')::boolean, true) AND COALESCE((v_ref ->> 'is_gross')::boolean, true) THEN
            v_flags := v_flags || jsonb_build_array(immo_p1c_flag('gross_net_mismatch', 'tariff_reference_missing', '{}'::jsonb, v_on));
            v_ref := jsonb_build_object('found', false, 'reason', 'gross_net_mismatch');
        ELSIF v_ref_val > 0 THEN
            v_dev := round((v_eff - v_ref_val) / v_ref_val * 100, 4);
            v_save := round(v_total - v_ref_val * v_qty, 2);
        END IF;
    END IF;
    IF v_dev IS NOT NULL AND (v_ref ->> 'is_stale')::boolean THEN
        v_flags := v_flags || jsonb_build_array(immo_p1c_flag('reference_stale', 'tariff_reference_stale', jsonb_build_object('age_days', (v_ref ->> 'age_days')::integer), v_on));
    END IF;
    IF v_has_work AND v_qty IS NOT NULL AND NOT (v_ref ->> 'found')::boolean AND (v_ref ->> 'reason') IS NULL THEN
        v_flags := v_flags || jsonb_build_array(immo_p1c_flag('reference_missing', 'tariff_reference_missing', '{}'::jsonb, v_on));
    END IF;

    -- Tarifart, Preisgarantie, Kündigung
    IF s.tariff_type_code = 'basic_supply' THEN v_flags := v_flags || jsonb_build_array(immo_p1c_flag('basic_supply', 'tariff_basic_supply', '{}'::jsonb, v_on)); END IF;
    IF v_ersatz THEN v_flags := v_flags || jsonb_build_array(immo_p1c_flag('ersatz_supply', 'tariff_ersatz_supply', '{}'::jsonb, v_on)); END IF;
    v_thr := immo_plaus_threshold('tariff_price_above_reference', v_on);
    IF v_thr IS NOT NULL AND v_dev IS NOT NULL AND v_dev > v_thr THEN
        v_expensive := true;
        v_flags := v_flags || jsonb_build_array(immo_p1c_flag('expensive', 'tariff_price_above_reference', jsonb_build_object('deviation_pct', v_dev, 'saving_year', v_save, 'threshold_pct', v_thr), v_on));
    END IF;
    v_thr_g := immo_plaus_threshold('tariff_price_guarantee_expired', v_on);
    v_guar := s.price_guarantee_until;
    IF v_thr_g IS NOT NULL AND v_guar IS NOT NULL AND v_guar <= v_on + v_thr_g::integer THEN
        v_flags := v_flags || jsonb_build_array(immo_p1c_flag('price_guarantee_expired', 'tariff_price_guarantee_expired',
            jsonb_build_object('price_guarantee_until', v_guar, 'expired', v_guar < v_on, 'days', v_guar - v_on), v_on));
    END IF;
    v_notice := immo_tariff_notice(p_contract_id, v_on);
    v_nd := (v_notice ->> 'days_to_deadline')::integer;
    IF v_nd IS NOT NULL AND v_nd >= 0 AND immo_plaus_threshold('tariff_notice_soon', v_on) IS NOT NULL AND v_nd <= immo_plaus_threshold('tariff_notice_soon', v_on) THEN
        v_flags := v_flags || jsonb_build_array(immo_p1c_flag('notice_soon', 'tariff_notice_soon', jsonb_build_object('latest_notice_on', v_notice -> 'latest_notice_on', 'days', v_nd), v_on));
    END IF;
    v_hints := COALESCE(v_notice -> 'hints', '[]'::jsonb);

    -- Abschlag gegen die erwarteten Jahreskosten
    v_pp := jsonb_build_object('checked', false);
    IF s.prepayment_amount IS NOT NULL AND s.prepayment_interval_code IS NOT NULL AND v_total IS NOT NULL AND v_total > 0 THEN
        v_pp_n := immo_p1c_per_year(s.prepayment_interval_code);
        IF v_pp_n IS NOT NULL THEN
            v_pp_year := s.prepayment_amount * v_pp_n;
            v_pp_dev := round((v_pp_year - v_total) / v_total * 100, 2);
            v_pp_thr := immo_plaus_threshold('tariff_prepayment_mismatch', v_on);
            v_pp := jsonb_build_object('checked', true, 'prepayment_amount', s.prepayment_amount, 'interval_code', s.prepayment_interval_code, 'payments_year', round(v_pp_year, 2),
                'expected_cost_year', round(v_total, 2), 'deviation_pct', v_pp_dev, 'threshold_pct', v_pp_thr, 'suggested_amount', round(v_total / v_pp_n, 2),
                'mismatch', v_pp_thr IS NOT NULL AND abs(v_pp_dev) > v_pp_thr);
            IF (v_pp ->> 'mismatch')::boolean THEN
                v_flags := v_flags || jsonb_build_array(immo_p1c_flag('prepayment_mismatch', 'tariff_prepayment_mismatch', v_pp - 'checked', v_on));
            END IF;
        END IF;
    END IF;

    -- Urteil und Ampel
    v_verdict := CASE
        WHEN v_is_basic THEN 'basic_supply'
        WHEN NOT v_has_work OR v_qty IS NULL THEN 'no_data'
        WHEN v_expensive THEN 'expensive'
        WHEN EXISTS (SELECT 1 FROM jsonb_array_elements(v_flags) f WHERE f ->> 'code' = 'price_guarantee_expired') THEN 'guarantee_expired'
        WHEN EXISTS (SELECT 1 FROM jsonb_array_elements(v_flags) f WHERE f ->> 'code' = 'notice_soon') THEN 'notice_soon'
        WHEN NOT (v_ref ->> 'found')::boolean THEN 'no_reference'
        ELSE 'ok' END;
    v_ampel := CASE
        WHEN v_expensive OR v_ersatz THEN 'red'
        WHEN EXISTS (SELECT 1 FROM jsonb_array_elements(v_flags) f WHERE f ->> 'code' IN ('basic_supply', 'price_guarantee_expired', 'notice_soon', 'prepayment_mismatch')) THEN 'yellow'
        WHEN v_verdict IN ('no_data', 'no_reference') THEN 'grey'
        ELSE 'green' END;
    SELECT COALESCE(t.is_warning, false) INTO v_warn FROM tariff_verdicts_immo t WHERE t.code = v_verdict;

    -- Links zu Vergleichsportalen: nur Postleitzahl und Verbrauch in kWh
    IF NOT COALESCE((v_opts ->> 'no_portals')::boolean, false) THEN
        v_kwh := CASE WHEN v_cons ->> 'basis' = 'readings' AND (v_cons ->> 'annual_quantity_kwh') IS NOT NULL THEN (v_cons ->> 'annual_quantity_kwh')::numeric
                      WHEN v_qty IS NOT NULL AND immo_p1c_unit_factor(v_unit, 'kwh') IS NOT NULL THEN v_qty / immo_p1c_unit_factor(v_unit, 'kwh') END;
        IF v_kwh IS NOT NULL AND v_unit = 'kwh' THEN v_kwh := v_qty; END IF;
        v_portals := immo_tariff_portals(s.medium_code, v_zip, v_kwh);
    END IF;
    SELECT x INTO v_p0 FROM jsonb_array_elements(v_portals) x WHERE x ->> 'status' = 'ready' AND (x ->> 'parametrized')::boolean LIMIT 1;

    RETURN jsonb_build_object('contract_id', p_contract_id, 'on', v_on, 'medium_code', s.medium_code, 'tariff_type_code', s.tariff_type_code, 'tariff_name', s.tariff_name,
        'building_id', v_bld, 'region_code', v_region, 'zipcode', v_zip,
        'verdict_code', v_verdict, 'is_warning', COALESCE(v_warn, false), 'ampel', v_ampel, 'flags', v_flags,
        'quantity', jsonb_build_object('annual', round(v_qty, 4), 'unit_code', v_unit, 'basis', v_qty_basis, 'details', v_cons),
        'prices', v_prices, 'cost', v_cost, 'bonus_deducted', v_bonus,
        'annual_cost', round(v_total, 2), 'effective_price', round(v_eff, 6),
        'segment_code', v_seg, 'reference', v_ref, 'reference_own_segment', v_ref_own,
        'deviation_pct', v_dev, 'saving_year', CASE WHEN v_save IS NULL THEN NULL ELSE GREATEST(v_save, 0) END, 'saving_signed', v_save,
        'notice', v_notice, 'price_guarantee_until', v_guar, 'prepayment', v_pp,
        'portals', v_portals, 'portal_code', v_p0 ->> 'code', 'portal_url', v_p0 ->> 'url', 'hints', v_hints);
END
$$;

-- ---------------------------------------------------------------------------------------------------------------------
-- H  Tarifcheck mit Speichern (c8)
-- ---------------------------------------------------------------------------------------------------------------------
-- Rechnet den Vergleich, speichert das Ergebnis in tariff_checks_immo (ein Satz je Vertrag und Stichtag, wiederholbar), führt die
-- Prüfregeln des Liefervertrags aus (Befunde idempotent, erledigen sich bei Entfall) und rechnet die Kündigungsfrist des Vertrags nach.
-- p_opts: persist = false rechnet nur (dann entsteht kein Satz und kein Befund); weitere Angaben wie immo_tariff_calc.
CREATE OR REPLACE FUNCTION immo_tariff_check(p_contract_id integer, p_on date DEFAULT CURRENT_DATE, p_opts jsonb DEFAULT '{}'::jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE
    v_on     date := COALESCE(p_on, CURRENT_DATE);
    v_opts   jsonb := CASE WHEN jsonb_typeof(p_opts) = 'object' THEN p_opts ELSE '{}'::jsonb END;
    v_calc   jsonb;
    v_id     bigint;
    v_pt     integer;
    v_fid    bigint;
    v_pl     jsonb;
    v_ref_id integer;
    v_extra  jsonb;
    v_last   date;
BEGIN
    v_calc := immo_tariff_calc(p_contract_id, v_on, v_opts);
    IF NOT COALESCE((v_opts ->> 'persist')::boolean, true) THEN
        RETURN immo_ok(v_calc || jsonb_build_object('persisted', false));
    END IF;
    SELECT cp.meter_point_id INTO v_pt FROM supply_contract_points_immo cp WHERE cp.contract_id = p_contract_id
     ORDER BY (cp.valid_from <= v_on AND (cp.valid_to IS NULL OR cp.valid_to >= v_on)) DESC, cp.is_primary DESC NULLS LAST, cp.id LIMIT 1;
    v_ref_id := CASE WHEN (v_calc -> 'reference' ->> 'found')::boolean THEN (v_calc -> 'reference' ->> 'id')::integer END;
    v_extra := jsonb_build_object('flags', v_calc -> 'flags', 'ampel', v_calc ->> 'ampel', 'quantity_basis', v_calc -> 'quantity' ->> 'basis', 'segment_code', v_calc ->> 'segment_code',
        'reference_stale', COALESCE((v_calc -> 'reference' ->> 'is_stale')::boolean, false), 'cost', v_calc -> 'cost', 'notice', v_calc -> 'notice', 'prepayment', v_calc -> 'prepayment',
        'annual_cost', v_calc -> 'annual_cost', 'region_code', v_calc ->> 'region_code', 'saving_signed', v_calc -> 'saving_signed');
    SELECT t.id INTO v_id FROM tariff_checks_immo t WHERE t.contract_id = p_contract_id AND t.verified_on = v_on ORDER BY t.id DESC LIMIT 1;
    IF v_id IS NULL THEN
        INSERT INTO tariff_checks_immo (contract_id, meter_point_id, verified_on, period_from, period_to, annual_quantity, quantity_unit_code, effective_price, reference_price_id, reference_value,
                deviation_pct, estimated_saving_year, verdict_code, comparison_portal_code, portal_url, extra)
        VALUES (p_contract_id, v_pt, v_on, NULLIF(v_calc -> 'quantity' -> 'details' ->> 'from', '')::date, NULLIF(v_calc -> 'quantity' -> 'details' ->> 'to', '')::date,
                (v_calc -> 'quantity' ->> 'annual')::numeric, v_calc -> 'quantity' ->> 'unit_code', (v_calc ->> 'effective_price')::numeric, v_ref_id,
                (v_calc -> 'reference' ->> 'value')::numeric, (v_calc ->> 'deviation_pct')::numeric, (v_calc ->> 'saving_year')::numeric, v_calc ->> 'verdict_code',
                v_calc ->> 'portal_code', v_calc ->> 'portal_url', v_extra) RETURNING id INTO v_id;
    ELSE
        UPDATE tariff_checks_immo SET meter_point_id = v_pt, period_from = NULLIF(v_calc -> 'quantity' -> 'details' ->> 'from', '')::date, period_to = NULLIF(v_calc -> 'quantity' -> 'details' ->> 'to', '')::date,
               annual_quantity = (v_calc -> 'quantity' ->> 'annual')::numeric, quantity_unit_code = v_calc -> 'quantity' ->> 'unit_code', effective_price = (v_calc ->> 'effective_price')::numeric,
               reference_price_id = v_ref_id, reference_value = (v_calc -> 'reference' ->> 'value')::numeric, deviation_pct = (v_calc ->> 'deviation_pct')::numeric,
               estimated_saving_year = (v_calc ->> 'saving_year')::numeric, verdict_code = v_calc ->> 'verdict_code', comparison_portal_code = v_calc ->> 'portal_code',
               portal_url = v_calc ->> 'portal_url', extra = v_extra, updated_at = now()
         WHERE id = v_id;
    END IF;
    -- gerechnete Kündigungsfrist am Vertrag nachführen (die Eingabe next_notice_on des Benutzers bleibt unberührt)
    UPDATE supply_contracts_immo SET next_notice_calc_on = NULLIF(v_calc -> 'notice' ->> 'latest_notice_on', '')::date
     WHERE contract_id = p_contract_id AND next_notice_calc_on IS DISTINCT FROM NULLIF(v_calc -> 'notice' ->> 'latest_notice_on', '')::date;
    -- Prüfbefunde (Rechtsprüfung): Regeln der Gruppe Tarif lesen den soeben gespeicherten Satz
    SELECT max(t.verified_on) INTO v_last FROM tariff_checks_immo t WHERE t.contract_id = p_contract_id;
    v_pl := immo_plausibility('contract', p_contract_id);
    SELECT f.id INTO v_fid FROM compliance_findings_immo f JOIN compliance_rules_immo r ON r.id = f.rule_id
     WHERE f.entity_type = 'supply_contract' AND f.entity_id = p_contract_id AND r.code = 'TARIFF-PRICE-ABOVE-REFERENCE' AND f.status_code = 'open' ORDER BY f.id DESC LIMIT 1;
    UPDATE tariff_checks_immo SET finding_id = v_fid WHERE id = v_id AND finding_id IS DISTINCT FROM v_fid;
    RETURN immo_ok(v_calc || jsonb_build_object('persisted', true, 'tariff_check_id', v_id, 'finding_id', v_fid, 'compliance', jsonb_build_object('created', v_pl -> 'created', 'resolved', v_pl -> 'resolved', 'open', v_pl -> 'open'), 'is_latest', v_last = v_on));
END
$$;

-- Regeln der Gruppe Tarif, die der Tarifcheck mitliefert
CREATE OR REPLACE FUNCTION immo_rule_tariff_reference_stale(p_id bigint, p_ctx jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
DECLARE v_t tariff_checks_immo%ROWTYPE;
BEGIN
    v_t := immo_p1_last_tariff_check(p_id::integer);
    IF v_t.id IS NULL OR NOT COALESCE((v_t.extra ->> 'reference_stale')::boolean, false) THEN RETURN '[]'::jsonb; END IF;
    RETURN jsonb_build_array(jsonb_build_object('message', 'Der Referenzpreis ist veraltet; der Vergleich mit dem Preis sollte nach einer Aktualisierung der Referenz wiederholt werden',
        'details', jsonb_build_object('reference_price_id', v_t.reference_price_id), 'fingerprint_parts', COALESCE(v_t.reference_price_id::text, 'ref'), 'contract_id', p_id));
END
$$;

CREATE OR REPLACE FUNCTION immo_rule_tariff_consumption_estimated(p_id bigint, p_ctx jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
DECLARE v_t tariff_checks_immo%ROWTYPE; v_b text;
BEGIN
    v_t := immo_p1_last_tariff_check(p_id::integer);
    v_b := v_t.extra ->> 'quantity_basis';
    IF v_t.id IS NULL OR v_b IS NULL OR v_b NOT IN ('expected', 'none') THEN RETURN '[]'::jsonb; END IF;
    RETURN jsonb_build_array(jsonb_build_object('message', CASE WHEN v_b = 'expected' THEN 'Der Tarifcheck rechnet mit dem Prognosewert des Versorgers, weil keine zwei brauchbaren Ablesungen vorliegen'
                                                                ELSE 'Für den Tarifcheck liegt weder eine brauchbare Ablesung noch eine Prognose vor' END,
        'details', jsonb_build_object('basis', v_b), 'fingerprint_parts', v_b, 'contract_id', p_id));
END
$$;

-- ---------------------------------------------------------------------------------------------------------------------
-- I  Liefervertrag speichern und lesen
-- ---------------------------------------------------------------------------------------------------------------------
-- Einen Preisstand speichern: ohne id wird ein Satz mit gleichem Beginn aktualisiert, sonst neu angelegt; ein früherer offener oder
-- überlappender Preisstand derselben Art (Preisart, Zählwerk) endet am Tag davor. Fehler: IMMO_PARAM.
CREATE OR REPLACE FUNCTION immo_supply_price_save(p_contract_id integer, p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE
    v_id     integer := immo_pj_int(p, 'id');
    v_kind   text := immo_pj_text(p, 'price_kind_code');
    v_reg    text := immo_pj_text(p, 'register_type_code');
    v_from   date := immo_pj_date(p, 'valid_from');
    v_to     date := immo_pj_date(p, 'valid_to');
    v_amt    numeric := immo_p1c_num(p, 'amount');
    v_unit   text := immo_pj_text(p, 'unit_code');
    v_int    text := immo_pj_text(p, 'per_interval_code');
    v_cur    text := COALESCE(immo_pj_text(p, 'currency'), 'EUR');
    v_gross  boolean := immo_pj_bool(p, 'is_gross', true);
    v_tax    numeric := immo_p1c_num(p, 'tax_rate');
    v_src    text := immo_pj_text(p, 'source_code');
    v_closed integer;
    v_row    supply_prices_immo%ROWTYPE;
    v_new    boolean := false;
BEGIN
    IF v_kind IS NULL OR v_amt IS NULL OR v_from IS NULL THEN
        PERFORM immo_raise('param', 'Preisart, Betrag und Beginn der Gültigkeit sind Pflicht', jsonb_build_object('field', 'price_kind_code,amount,valid_from'));
    END IF;
    PERFORM immo_p1c_chk('price_kinds_immo', v_kind, 'price_kind_code');
    PERFORM immo_p1c_chk('register_types_immo', v_reg, 'register_type_code');
    PERFORM immo_p1c_chk('measure_units_immo', v_unit, 'unit_code');
    PERFORM immo_p1c_chk('billing_intervals_immo', v_int, 'per_interval_code');
    PERFORM immo_p1c_chk('data_sources_immo', v_src, 'source_code');
    IF v_cur NOT IN ('EUR', 'ct') THEN PERFORM immo_raise('param', 'Die Währung muss EUR oder ct sein', jsonb_build_object('field', 'currency')); END IF;
    IF v_amt < 0 THEN PERFORM immo_raise('param', 'Der Betrag darf nicht negativ sein', jsonb_build_object('field', 'amount')); END IF;
    IF abs(v_amt) >= 100000000 THEN PERFORM immo_raise('param', 'Der Betrag ist zu groß', jsonb_build_object('field', 'amount')); END IF;
    IF v_to IS NOT NULL AND v_to < v_from THEN PERFORM immo_raise('param', 'Das Ende der Gültigkeit liegt vor dem Beginn', jsonb_build_object('field', 'valid_to')); END IF;
    IF NOT v_gross AND v_tax IS NULL THEN PERFORM immo_raise('param', 'Bei einem Nettopreis ist der Steuersatz Pflicht', jsonb_build_object('field', 'tax_rate')); END IF;
    IF v_tax IS NOT NULL AND (v_tax < 0 OR v_tax > 100) THEN PERFORM immo_raise('param', 'Der Steuersatz muss zwischen 0 und 100 liegen', jsonb_build_object('field', 'tax_rate')); END IF;
    IF (SELECT k.is_per_period FROM price_kinds_immo k WHERE k.code = v_kind) AND v_int IS NULL THEN
        PERFORM immo_raise('param', 'Für diese Preisart ist das Intervall Pflicht', jsonb_build_object('field', 'per_interval_code'));
    END IF;
    IF immo_pj_int(p, 'document_id') IS NOT NULL AND NOT EXISTS (SELECT 1 FROM documents_immo d WHERE d.id = immo_pj_int(p, 'document_id')) THEN
        PERFORM immo_raise('param', 'Der Beleg wurde nicht gefunden', jsonb_build_object('field', 'document_id'));
    END IF;

    IF v_id IS NOT NULL THEN
        SELECT * INTO v_row FROM supply_prices_immo WHERE id = v_id AND contract_id = p_contract_id;
        IF NOT FOUND THEN PERFORM immo_raise('not_found', 'Preisstand nicht gefunden', jsonb_build_object('price_id', v_id)); END IF;
    ELSE
        SELECT * INTO v_row FROM supply_prices_immo x WHERE x.contract_id = p_contract_id AND x.price_kind_code = v_kind AND x.register_type_code IS NOT DISTINCT FROM v_reg AND x.valid_from = v_from
         ORDER BY x.id LIMIT 1;
        v_id := v_row.id;
    END IF;
    IF v_id IS NULL THEN
        -- früherer Stand derselben Art endet am Tag vor dem Beginn
        UPDATE supply_prices_immo x SET valid_to = v_from - 1, updated_at = now()
         WHERE x.contract_id = p_contract_id AND x.price_kind_code = v_kind AND x.register_type_code IS NOT DISTINCT FROM v_reg AND x.valid_from < v_from
           AND (x.valid_to IS NULL OR x.valid_to >= v_from) AND COALESCE(x.is_dynamic, false) = immo_pj_bool(p, 'is_dynamic', false);
        GET DIAGNOSTICS v_closed = ROW_COUNT;
        INSERT INTO supply_prices_immo (contract_id, price_kind_code, register_type_code, amount, unit_code, per_interval_code, is_gross, tax_rate, currency, is_dynamic, announced_on, source_code, document_id, valid_from, valid_to, note)
        VALUES (p_contract_id, v_kind, v_reg, v_amt, v_unit, v_int, v_gross, v_tax, v_cur, immo_pj_bool(p, 'is_dynamic', false), immo_pj_date(p, 'announced_on'), v_src, immo_pj_int(p, 'document_id'), v_from, v_to, immo_pj_text(p, 'note'))
        RETURNING id INTO v_id;
        v_new := true;
    ELSE
        v_closed := 0;
        UPDATE supply_prices_immo SET price_kind_code = v_kind, register_type_code = v_reg, amount = v_amt, unit_code = v_unit, per_interval_code = v_int, is_gross = v_gross, tax_rate = v_tax, currency = v_cur,
               is_dynamic = immo_pj_bool(p, 'is_dynamic', COALESCE(v_row.is_dynamic, false)), announced_on = immo_pj_date(p, 'announced_on'), source_code = v_src, document_id = immo_pj_int(p, 'document_id'),
               valid_from = v_from, valid_to = v_to, note = immo_pj_text(p, 'note'), updated_at = now()
         WHERE id = v_id;
    END IF;
    RETURN jsonb_build_object('price_id', v_id, 'created', v_new, 'closed_previous', v_closed);
END
$$;

-- Liefervertrag anlegen oder ändern (Kopf, Versorgungsdaten, Messstellen, Preisstände) in einem Aufruf, wiederholbar.
-- p: contract_id (Änderung) oder owner_id und medium_code und valid_from (neu); nur genannte Felder werden geändert.
-- Kopf: title, contract_no, status_code, valid_from, valid_to, signed_on, term_type_code, min_term_until, notice_months, notice_days, notice_term_code,
--   renewal_months, note. Versorgung: supplier_party_id, tariff_name, tariff_type_code, customer_no, contract_account, malo_id, melo_id,
--   network_operator_party_id, metering_operator_party_id, supply_zipcode, price_guarantee_until, price_guarantee_note, next_notice_on,
--   expected_quantity, expected_unit_code, prepayment_amount, prepayment_interval_code, prepayment_day, bonus_amount, bonus_note, is_green,
--   green_label, has_ht_nt, is_dynamic, dynamic_index, dynamic_markup, billing_month. points[] {meter_point_id, valid_from, valid_to, is_primary, remove},
--   prices[] {Felder von immo_supply_price_save}.
CREATE OR REPLACE FUNCTION immo_supply_contract_save(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE
    v_id     integer := immo_pj_int(p, 'contract_id');
    v_create boolean := false;
    c        contracts_immo%ROWTYPE;
    s        supply_contracts_immo%ROWTYPE;
    v_k      text;
    v_ty     text;
    v_head   jsonb := '{}'::jsonb;
    v_sup    jsonb := '{}'::jsonb;
    v_val    text;
    v_cols   jsonb := jsonb_build_object(
        'title', 'text', 'contract_no', 'text', 'status_code', 'text', 'valid_from', 'date', 'valid_to', 'date', 'signed_on', 'date', 'term_type_code', 'text', 'min_term_until', 'date',
        'notice_months', 'int', 'notice_term_code', 'text', 'renewal_months', 'int', 'note', 'text');
    v_scols  jsonb := jsonb_build_object(
        'supplier_party_id', 'int', 'tariff_name', 'text', 'tariff_type_code', 'text', 'customer_no', 'text', 'contract_account', 'text', 'malo_id', 'text', 'melo_id', 'text',
        'network_operator_party_id', 'int', 'metering_operator_party_id', 'int', 'supply_zipcode', 'text', 'price_guarantee_until', 'date', 'price_guarantee_note', 'text',
        'next_notice_on', 'date', 'expected_quantity', 'num', 'expected_unit_code', 'text', 'prepayment_amount', 'num', 'prepayment_interval_code', 'text', 'prepayment_day', 'int',
        'bonus_amount', 'num', 'bonus_note', 'text', 'is_green', 'bool', 'green_label', 'text', 'has_ht_nt', 'bool', 'is_dynamic', 'bool', 'dynamic_index', 'text', 'dynamic_markup', 'num',
        'billing_month', 'int');
    pt       jsonb;
    pr       jsonb;
    v_pt     integer;
    v_pf     date;
    v_ptt    date;
    v_med    text;
    v_pids   jsonb := '[]'::jsonb;
    v_prids  jsonb := '[]'::jsonb;
    v_res    jsonb;
    v_days   integer;
    v_owner  integer := immo_pj_int(p, 'owner_id');
    v_pid    integer;
BEGIN
    IF p IS NULL OR jsonb_typeof(p) <> 'object' THEN PERFORM immo_raise('param', 'Die Eingabe muss ein Objekt sein'); END IF;
    IF v_id IS NOT NULL THEN
        SELECT * INTO c FROM contracts_immo WHERE id = v_id;
        SELECT * INTO s FROM supply_contracts_immo WHERE contract_id = v_id;
        IF c.id IS NULL OR s.contract_id IS NULL THEN PERFORM immo_raise('not_found', 'Liefervertrag nicht gefunden', jsonb_build_object('contract_id', v_id)); END IF;
    ELSE
        v_create := true;
        IF v_owner IS NULL OR immo_pj_text(p, 'medium_code') IS NULL OR immo_pj_date(p, 'valid_from') IS NULL THEN
            PERFORM immo_raise('param', 'Eigentümer, Medium und Beginn sind Pflicht', jsonb_build_object('field', 'owner_id,medium_code,valid_from'));
        END IF;
        IF NOT EXISTS (SELECT 1 FROM owners_immo o WHERE o.id = v_owner) THEN PERFORM immo_raise('param', 'Der Eigentümer wurde nicht gefunden', jsonb_build_object('field', 'owner_id')); END IF;
        PERFORM immo_p1c_chk('media_immo', immo_pj_text(p, 'medium_code'), 'medium_code');
    END IF;
    IF NOT v_create AND jsonb_exists(p, 'medium_code') AND immo_pj_text(p, 'medium_code') IS DISTINCT FROM s.medium_code THEN
        PERFORM immo_raise('param', 'Das Medium eines Vertrags ändert sich nicht', jsonb_build_object('field', 'medium_code'));
    END IF;

    -- Werte lesen und prüfen (nur genannte Felder)
    FOR v_k, v_ty IN SELECT key, value #>> '{}' FROM jsonb_each(v_cols) LOOP
        IF NOT jsonb_exists(p, v_k) THEN CONTINUE; END IF;
        v_head := v_head || jsonb_build_object(v_k, CASE v_ty WHEN 'date' THEN to_jsonb(immo_pj_date(p, v_k)) WHEN 'int' THEN to_jsonb(immo_pj_int(p, v_k)) ELSE to_jsonb(immo_pj_text(p, v_k)) END);
    END LOOP;
    FOR v_k, v_ty IN SELECT key, value #>> '{}' FROM jsonb_each(v_scols) LOOP
        IF NOT jsonb_exists(p, v_k) THEN CONTINUE; END IF;
        v_sup := v_sup || jsonb_build_object(v_k, CASE v_ty WHEN 'date' THEN to_jsonb(immo_pj_date(p, v_k)) WHEN 'int' THEN to_jsonb(immo_pj_int(p, v_k)) WHEN 'num' THEN to_jsonb(immo_p1c_num(p, v_k))
                                                            WHEN 'bool' THEN to_jsonb(immo_pj_bool(p, v_k)) ELSE to_jsonb(immo_pj_text(p, v_k)) END);
    END LOOP;
    IF jsonb_exists(v_head, 'status_code') THEN PERFORM immo_p1c_chk('contract_statuses_immo', v_head ->> 'status_code', 'status_code'); END IF;
    IF jsonb_exists(v_head, 'term_type_code') THEN PERFORM immo_p1c_chk('term_types_immo', v_head ->> 'term_type_code', 'term_type_code'); END IF;
    IF jsonb_exists(v_head, 'notice_term_code') THEN PERFORM immo_p1c_chk('notice_terms_immo', v_head ->> 'notice_term_code', 'notice_term_code'); END IF;
    IF jsonb_exists(v_sup, 'tariff_type_code') THEN PERFORM immo_p1c_chk('tariff_types_immo', v_sup ->> 'tariff_type_code', 'tariff_type_code'); END IF;
    IF jsonb_exists(v_sup, 'expected_unit_code') THEN PERFORM immo_p1c_chk('measure_units_immo', v_sup ->> 'expected_unit_code', 'expected_unit_code'); END IF;
    IF jsonb_exists(v_sup, 'prepayment_interval_code') THEN PERFORM immo_p1c_chk('billing_intervals_immo', v_sup ->> 'prepayment_interval_code', 'prepayment_interval_code'); END IF;
    FOREACH v_k IN ARRAY ARRAY['supplier_party_id', 'network_operator_party_id', 'metering_operator_party_id'] LOOP
        IF jsonb_exists(v_sup, v_k) AND v_sup ->> v_k IS NOT NULL AND NOT EXISTS (SELECT 1 FROM parties_immo x WHERE x.id = (v_sup ->> v_k)::integer) THEN
            PERFORM immo_raise('param', 'Die Partei wurde nicht gefunden', jsonb_build_object('field', v_k));
        END IF;
    END LOOP;
    IF jsonb_exists(v_sup, 'malo_id') AND replace(COALESCE(v_sup ->> 'malo_id', ''), ' ', '') <> '' AND replace(v_sup ->> 'malo_id', ' ', '') !~ '^[0-9]{11}$' THEN
        PERFORM immo_raise('param', 'Die Marktlokations-ID hat elf Ziffern', jsonb_build_object('field', 'malo_id'));
    END IF;
    IF jsonb_exists(v_sup, 'melo_id') AND replace(COALESCE(v_sup ->> 'melo_id', ''), ' ', '') <> '' AND upper(replace(v_sup ->> 'melo_id', ' ', '')) !~ '^[A-Z]{2}[A-Z0-9]{31}$' THEN
        PERFORM immo_raise('param', 'Die Messlokations-ID hat 33 Zeichen (zwei Buchstaben, 31 Buchstaben oder Ziffern)', jsonb_build_object('field', 'melo_id'));
    END IF;
    IF jsonb_exists(v_sup, 'supply_zipcode') AND v_sup ->> 'supply_zipcode' IS NOT NULL AND v_sup ->> 'supply_zipcode' !~ '^[0-9]{5}$' THEN
        PERFORM immo_raise('param', 'Die Postleitzahl hat fünf Ziffern', jsonb_build_object('field', 'supply_zipcode'));
    END IF;
    IF jsonb_exists(v_head, 'notice_months') AND (v_head ->> 'notice_months') IS NOT NULL AND ((v_head ->> 'notice_months')::integer NOT BETWEEN 0 AND 120) THEN PERFORM immo_raise('param', 'Die Kündigungsfrist in Monaten liegt außerhalb des zulässigen Bereichs', jsonb_build_object('field', 'notice_months')); END IF;
    IF jsonb_exists(v_head, 'renewal_months') AND (v_head ->> 'renewal_months') IS NOT NULL AND ((v_head ->> 'renewal_months')::integer NOT BETWEEN 1 AND 120) THEN PERFORM immo_raise('param', 'Die Verlängerung in Monaten liegt außerhalb des zulässigen Bereichs', jsonb_build_object('field', 'renewal_months')); END IF;
    IF jsonb_exists(v_sup, 'billing_month') AND (v_sup ->> 'billing_month') IS NOT NULL AND ((v_sup ->> 'billing_month')::integer NOT BETWEEN 1 AND 12) THEN PERFORM immo_raise('param', 'Der Abrechnungsmonat liegt zwischen 1 und 12', jsonb_build_object('field', 'billing_month')); END IF;
    IF jsonb_exists(v_sup, 'prepayment_day') AND (v_sup ->> 'prepayment_day') IS NOT NULL AND ((v_sup ->> 'prepayment_day')::integer NOT BETWEEN 1 AND 31) THEN PERFORM immo_raise('param', 'Der Abschlagstag liegt zwischen 1 und 31', jsonb_build_object('field', 'prepayment_day')); END IF;
    IF jsonb_exists(v_sup, 'prepayment_amount') AND (v_sup ->> 'prepayment_amount') IS NOT NULL AND (v_sup ->> 'prepayment_amount')::numeric < 0 THEN PERFORM immo_raise('param', 'Der Abschlag darf nicht negativ sein', jsonb_build_object('field', 'prepayment_amount')); END IF;
    IF jsonb_exists(v_sup, 'expected_quantity') AND (v_sup ->> 'expected_quantity') IS NOT NULL AND (v_sup ->> 'expected_quantity')::numeric < 0 THEN PERFORM immo_raise('param', 'Die Prognosemenge darf nicht negativ sein', jsonb_build_object('field', 'expected_quantity')); END IF;
    IF jsonb_exists(p, 'notice_days') THEN
        v_days := immo_pj_int(p, 'notice_days');
        IF v_days IS NOT NULL AND v_days NOT BETWEEN 0 AND 3650 THEN PERFORM immo_raise('param', 'Die Kündigungsfrist in Tagen liegt außerhalb des zulässigen Bereichs', jsonb_build_object('field', 'notice_days')); END IF;
    END IF;
    IF jsonb_exists(p, 'prices') AND jsonb_typeof(p -> 'prices') <> 'array' THEN PERFORM immo_raise('param', 'Die Preisliste muss eine Liste sein', jsonb_build_object('field', 'prices')); END IF;
    IF jsonb_exists(p, 'points') AND jsonb_typeof(p -> 'points') <> 'array' THEN PERFORM immo_raise('param', 'Die Messstellenliste muss eine Liste sein', jsonb_build_object('field', 'points')); END IF;
    IF jsonb_exists(p, 'prices') AND jsonb_array_length(p -> 'prices') > 200 THEN PERFORM immo_raise('param', 'Zu viele Preisstände in einem Aufruf', jsonb_build_object('field', 'prices')); END IF;
    IF jsonb_exists(p, 'points') AND jsonb_array_length(p -> 'points') > 50 THEN PERFORM immo_raise('param', 'Zu viele Messstellen in einem Aufruf', jsonb_build_object('field', 'points')); END IF;
    IF jsonb_exists(v_head, 'valid_from') AND v_head ->> 'valid_from' IS NULL THEN PERFORM immo_raise('param', 'Der Beginn darf nicht leer sein', jsonb_build_object('field', 'valid_from')); END IF;
    IF jsonb_exists(v_head, 'valid_to') OR jsonb_exists(v_head, 'valid_from') THEN
        IF COALESCE(NULLIF(v_head ->> 'valid_to', '')::date, c.valid_to) IS NOT NULL
           AND COALESCE(NULLIF(v_head ->> 'valid_to', '')::date, c.valid_to) < COALESCE(NULLIF(v_head ->> 'valid_from', '')::date, c.valid_from, immo_pj_date(p, 'valid_from')) THEN
            PERFORM immo_raise('param', 'Das Ende liegt vor dem Beginn', jsonb_build_object('field', 'valid_to'));
        END IF;
    END IF;

    IF v_create THEN
        INSERT INTO contracts_immo (contract_type_code, owner_id, status_code, valid_from, title)
        VALUES ('utility_supply', v_owner, COALESCE(NULLIF(v_head ->> 'status_code', ''), 'active'), (v_head ->> 'valid_from')::date, v_head ->> 'title') RETURNING id INTO v_id;
        INSERT INTO supply_contracts_immo (contract_id, medium_code) VALUES (v_id, immo_pj_text(p, 'medium_code'));
        v_head := v_head - 'valid_from' - 'status_code' - 'title';
    ELSIF c.contract_type_code <> 'utility_supply' THEN
        PERFORM immo_raise('param', 'Der Vertrag ist kein Liefervertrag', jsonb_build_object('contract_id', v_id));
    END IF;
    FOR v_k IN SELECT key FROM jsonb_each(v_head) LOOP
        EXECUTE format('UPDATE contracts_immo SET %I = (jsonb_populate_record(NULL::contracts_immo, $1)).%I, updated_at = now() WHERE id = $2', v_k, v_k) USING v_head, v_id;
    END LOOP;
    FOR v_k IN SELECT key FROM jsonb_each(v_sup) LOOP
        EXECUTE format('UPDATE supply_contracts_immo SET %I = (jsonb_populate_record(NULL::supply_contracts_immo, $1)).%I, updated_at = now() WHERE contract_id = $2', v_k, v_k) USING v_sup, v_id;
    END LOOP;
    IF jsonb_exists(v_sup, 'malo_id') THEN UPDATE supply_contracts_immo SET malo_id = NULLIF(replace(malo_id, ' ', ''), '') WHERE contract_id = v_id; END IF;
    IF jsonb_exists(v_sup, 'melo_id') THEN UPDATE supply_contracts_immo SET melo_id = NULLIF(upper(replace(melo_id, ' ', '')), '') WHERE contract_id = v_id; END IF;
    IF jsonb_exists(p, 'notice_days') THEN
        UPDATE contracts_immo SET extra = CASE WHEN v_days IS NULL THEN NULLIF(COALESCE(extra, '{}'::jsonb) - 'notice_days', '{}'::jsonb) ELSE COALESCE(extra, '{}'::jsonb) || jsonb_build_object('notice_days', v_days) END
         WHERE id = v_id;
    END IF;
    SELECT * INTO c FROM contracts_immo WHERE id = v_id;
    SELECT medium_code INTO v_med FROM supply_contracts_immo WHERE contract_id = v_id;

    -- Messstellen
    IF jsonb_typeof(p -> 'points') = 'array' THEN
        FOR pt IN SELECT x FROM jsonb_array_elements(p -> 'points') x LOOP
            IF jsonb_typeof(pt) <> 'object' THEN PERFORM immo_raise('param', 'Eine Messstelle muss ein Objekt sein', jsonb_build_object('field', 'points')); END IF;
            v_pt := immo_pj_int(pt, 'meter_point_id');
            IF v_pt IS NULL THEN PERFORM immo_raise('param', 'Die Messstelle fehlt', jsonb_build_object('field', 'points.meter_point_id')); END IF;
            IF NOT EXISTS (SELECT 1 FROM meter_points_immo m WHERE m.id = v_pt) THEN PERFORM immo_raise('param', 'Die Messstelle wurde nicht gefunden', jsonb_build_object('field', 'points.meter_point_id', 'value', v_pt)); END IF;
            IF (SELECT m.medium_code FROM meter_points_immo m WHERE m.id = v_pt) IS DISTINCT FROM v_med THEN
                PERFORM immo_raise('param', 'Das Medium der Messstelle passt nicht zum Liefervertrag', jsonb_build_object('field', 'points.meter_point_id', 'value', v_pt));
            END IF;
            v_pf := COALESCE(immo_pj_date(pt, 'valid_from'), c.valid_from);
            v_ptt := immo_pj_date(pt, 'valid_to');
            IF v_ptt IS NOT NULL AND v_ptt < v_pf THEN PERFORM immo_raise('param', 'Das Ende der Zuordnung liegt vor dem Beginn', jsonb_build_object('field', 'points.valid_to')); END IF;
            IF immo_pj_bool(pt, 'remove', false) THEN
                DELETE FROM supply_contract_points_immo WHERE contract_id = v_id AND meter_point_id = v_pt AND valid_from = v_pf;
                CONTINUE;
            END IF;
            -- eine Messstelle wird zur selben Zeit von höchstens einem laufenden Vertrag versorgt
            IF EXISTS (SELECT 1 FROM supply_contract_points_immo o JOIN contracts_immo oc ON oc.id = o.contract_id
                        WHERE o.meter_point_id = v_pt AND o.contract_id <> v_id AND oc.status_code NOT IN ('cancelled', 'draft')
                          AND o.valid_from <= COALESCE(v_ptt, 'infinity'::date) AND COALESCE(o.valid_to, 'infinity'::date) >= v_pf) THEN
                PERFORM immo_raise('conflict', 'Die Messstelle wird im selben Zeitraum schon von einem anderen Liefervertrag versorgt', jsonb_build_object('meter_point_id', v_pt));
            END IF;
            UPDATE supply_contract_points_immo SET valid_to = v_ptt, is_primary = immo_pj_bool(pt, 'is_primary', true), note = immo_pj_text(pt, 'note'), updated_at = now()
             WHERE contract_id = v_id AND meter_point_id = v_pt AND valid_from = v_pf RETURNING id INTO v_pid;
            IF v_pid IS NULL THEN
                INSERT INTO supply_contract_points_immo (contract_id, meter_point_id, is_primary, valid_from, valid_to, note)
                VALUES (v_id, v_pt, immo_pj_bool(pt, 'is_primary', true), v_pf, v_ptt, immo_pj_text(pt, 'note')) RETURNING id INTO v_pid;
            END IF;
            v_pids := v_pids || to_jsonb(v_pid);
            v_pid := NULL;
        END LOOP;
    END IF;
    -- Preisstände
    IF jsonb_typeof(p -> 'prices') = 'array' THEN
        FOR pr IN SELECT x FROM jsonb_array_elements(p -> 'prices') x LOOP
            IF jsonb_typeof(pr) <> 'object' THEN PERFORM immo_raise('param', 'Ein Preisstand muss ein Objekt sein', jsonb_build_object('field', 'prices')); END IF;
            v_res := immo_supply_price_save(v_id, pr);
            v_prids := v_prids || jsonb_build_array(v_res);
        END LOOP;
    END IF;
    UPDATE supply_contracts_immo SET next_notice_calc_on = NULLIF(immo_tariff_notice(v_id, CURRENT_DATE) ->> 'latest_notice_on', '')::date WHERE contract_id = v_id;
    RETURN immo_ok(jsonb_build_object('contract_id', v_id, 'created', v_create, 'point_ids', v_pids, 'prices', v_prids, 'contract', immo_supply_contract_get(v_id, CURRENT_DATE) -> 'contract'));
END
$$;

-- Ein Liefervertrag mit Versorgungsdaten, Messstellen, Preisständen, Kündigungsfrist, letztem Tarifcheck und Wechselhistorie
CREATE OR REPLACE FUNCTION immo_supply_contract_get(p_contract_id integer, p_on date DEFAULT CURRENT_DATE) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
DECLARE
    v_on date := COALESCE(p_on, CURRENT_DATE);
    c    contracts_immo%ROWTYPE;
    s    supply_contracts_immo%ROWTYPE;
    v_last tariff_checks_immo%ROWTYPE;
BEGIN
    SELECT * INTO c FROM contracts_immo WHERE id = p_contract_id;
    SELECT * INTO s FROM supply_contracts_immo WHERE contract_id = p_contract_id;
    IF c.id IS NULL OR s.contract_id IS NULL THEN PERFORM immo_raise('not_found', 'Liefervertrag nicht gefunden', jsonb_build_object('contract_id', p_contract_id)); END IF;
    v_last := immo_p1_last_tariff_check(p_contract_id);
    RETURN immo_ok(jsonb_build_object(
        'contract', jsonb_build_object('contract_id', c.id, 'owner_id', c.owner_id, 'title', c.title, 'contract_no', c.contract_no, 'status_code', c.status_code, 'valid_from', c.valid_from, 'valid_to', c.valid_to,
            'signed_on', c.signed_on, 'term_type_code', c.term_type_code, 'min_term_until', c.min_term_until, 'notice_months', c.notice_months, 'notice_days', NULLIF(c.extra ->> 'notice_days', '')::integer,
            'notice_term_code', c.notice_term_code, 'renewal_months', c.renewal_months, 'note', c.note,
            'medium_code', s.medium_code, 'supplier_party_id', s.supplier_party_id, 'supplier_name', immo_p1c_party_name(s.supplier_party_id, v_on), 'tariff_name', s.tariff_name,
            'tariff_type_code', s.tariff_type_code, 'customer_no', s.customer_no, 'contract_account', s.contract_account, 'malo_id', s.malo_id, 'melo_id', s.melo_id,
            'network_operator_party_id', s.network_operator_party_id, 'metering_operator_party_id', s.metering_operator_party_id, 'supply_zipcode', s.supply_zipcode,
            'price_guarantee_until', s.price_guarantee_until, 'price_guarantee_note', s.price_guarantee_note, 'next_notice_on', s.next_notice_on, 'next_notice_calc_on', s.next_notice_calc_on,
            'expected_quantity', s.expected_quantity, 'expected_unit_code', s.expected_unit_code, 'prepayment_amount', s.prepayment_amount, 'prepayment_interval_code', s.prepayment_interval_code,
            'prepayment_day', s.prepayment_day, 'bonus_amount', s.bonus_amount, 'bonus_note', s.bonus_note, 'is_green', s.is_green, 'green_label', s.green_label, 'has_ht_nt', s.has_ht_nt,
            'is_dynamic', s.is_dynamic, 'dynamic_index', s.dynamic_index, 'dynamic_markup', s.dynamic_markup, 'billing_month', s.billing_month),
        'points', COALESCE((SELECT jsonb_agg(jsonb_build_object('id', cp.id, 'meter_point_id', cp.meter_point_id, 'name', mp.name, 'is_primary', cp.is_primary, 'valid_from', cp.valid_from, 'valid_to', cp.valid_to,
                    'building_id', immo_p1c_point_building(cp.meter_point_id)) ORDER BY cp.valid_from, cp.id)
                FROM supply_contract_points_immo cp JOIN meter_points_immo mp ON mp.id = cp.meter_point_id WHERE cp.contract_id = p_contract_id), '[]'::jsonb),
        'prices', COALESCE((SELECT jsonb_agg(jsonb_build_object('id', x.id, 'price_kind_code', x.price_kind_code, 'register_type_code', x.register_type_code, 'amount', x.amount, 'unit_code', x.unit_code,
                    'per_interval_code', x.per_interval_code, 'is_gross', x.is_gross, 'tax_rate', x.tax_rate, 'currency', x.currency, 'is_dynamic', x.is_dynamic, 'announced_on', x.announced_on,
                    'source_code', x.source_code, 'valid_from', x.valid_from, 'valid_to', x.valid_to, 'note', x.note) ORDER BY x.price_kind_code, x.register_type_code NULLS FIRST, x.valid_from)
                FROM supply_prices_immo x WHERE x.contract_id = p_contract_id), '[]'::jsonb),
        'current_prices', immo_tariff_prices(p_contract_id, v_on),
        'notice', immo_tariff_notice(p_contract_id, v_on),
        'last_check', CASE WHEN v_last.id IS NULL THEN NULL ELSE jsonb_build_object('tariff_check_id', v_last.id, 'verified_on', v_last.verified_on, 'verdict_code', v_last.verdict_code,
                    'effective_price', v_last.effective_price, 'reference_value', v_last.reference_value, 'deviation_pct', v_last.deviation_pct, 'estimated_saving_year', v_last.estimated_saving_year,
                    'ampel', v_last.extra ->> 'ampel') END,
        'switches', COALESCE((SELECT jsonb_agg(jsonb_build_object('id', w.id, 'meter_point_id', w.meter_point_id, 'from_contract_id', w.from_contract_id, 'to_contract_id', w.to_contract_id, 'switch_date', w.switch_date,
                    'reason', w.reason, 'estimated_saving_year', w.estimated_saving_year, 'actual_saving_year', w.actual_saving_year, 'confirmed_on', w.confirmed_on) ORDER BY w.switch_date DESC, w.id)
                FROM supplier_switches_immo w WHERE w.from_contract_id = p_contract_id OR w.to_contract_id = p_contract_id), '[]'::jsonb)));
END
$$;

-- Lieferverträge einer Auswahl (Haus, Eigentümer, Medium) mit Versorger, Tarifart, Preisgarantie, Kündigungstermin und Stand des letzten Checks.
-- Es erscheinen nur Verträge sichtbarer Eigentümer. p: owner_id, building_id, medium_code, include_ended.
CREATE OR REPLACE FUNCTION immo_supply_contracts_list(p jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
DECLARE
    v_owner integer := immo_pj_int(p, 'owner_id');
    v_bld   integer := immo_pj_int(p, 'building_id');
    v_med   text := immo_pj_text(p, 'medium_code');
    v_all   boolean := immo_pj_bool(p, 'include_ended', false);
    v_res   jsonb;
BEGIN
    SELECT COALESCE(jsonb_agg(row_to_json(x)::jsonb ORDER BY x.medium_code, x.valid_from DESC, x.contract_id), '[]'::jsonb) INTO v_res
      FROM (SELECT c.id AS contract_id, c.owner_id, c.title, c.status_code, c.valid_from, c.valid_to, s.medium_code, s.tariff_type_code, s.tariff_name, s.supplier_party_id,
                   immo_p1c_party_name(s.supplier_party_id) AS supplier_name, s.price_guarantee_until, COALESCE(s.next_notice_on, s.next_notice_calc_on) AS next_notice_on,
                   s.prepayment_amount, s.prepayment_interval_code, immo_p1c_contract_building(c.id) AS building_id,
                   t.verified_on AS last_check_on, t.verdict_code AS last_verdict_code, t.estimated_saving_year AS last_saving_year, t.extra ->> 'ampel' AS last_ampel
              FROM contracts_immo c JOIN supply_contracts_immo s ON s.contract_id = c.id
              LEFT JOIN LATERAL (SELECT * FROM tariff_checks_immo z WHERE z.contract_id = c.id ORDER BY z.verified_on DESC, z.id DESC LIMIT 1) t ON true
             WHERE c.contract_type_code = 'utility_supply'
               AND (v_all OR c.status_code NOT IN ('ended', 'cancelled'))
               AND (v_owner IS NULL OR c.owner_id = v_owner)
               AND (v_med IS NULL OR s.medium_code = v_med)
               AND (v_bld IS NULL OR EXISTS (SELECT 1 FROM supply_contract_points_immo cp WHERE cp.contract_id = c.id AND immo_p1c_point_building(cp.meter_point_id) = v_bld))
               AND (c.owner_id IS NULL OR immo_owner_visible(c.owner_id, immo_current_employee()))) x;
    RETURN immo_ok(jsonb_build_object('contracts', v_res));
END
$$;

-- ---------------------------------------------------------------------------------------------------------------------
-- J  Übersicht für Dashboard und Erinnerungen
-- ---------------------------------------------------------------------------------------------------------------------
-- Laufende Lieferverträge (Status laufend oder gekündigt, am Stichtag nicht abgelaufen) eines Eigentümers oder Hauses; Sichtbarkeit nach Geltungsbereich
CREATE OR REPLACE FUNCTION immo_p1c_active_contracts(p_owner integer, p_building integer, p_medium text, p_on date) RETURNS SETOF integer LANGUAGE plpgsql STABLE AS $$
BEGIN
    RETURN QUERY
    SELECT c.id FROM contracts_immo c JOIN supply_contracts_immo s ON s.contract_id = c.id
     WHERE c.contract_type_code = 'utility_supply' AND c.status_code IN ('active', 'terminated') AND c.valid_from <= COALESCE(p_on, CURRENT_DATE)
       AND (c.valid_to IS NULL OR c.valid_to >= COALESCE(p_on, CURRENT_DATE))
       AND (p_owner IS NULL OR c.owner_id = p_owner) AND (p_medium IS NULL OR s.medium_code = p_medium)
       AND (p_building IS NULL OR EXISTS (SELECT 1 FROM supply_contract_points_immo cp WHERE cp.contract_id = c.id AND immo_p1c_point_building(cp.meter_point_id) = p_building))
       AND (c.owner_id IS NULL OR immo_owner_visible(c.owner_id, immo_current_employee()))
     ORDER BY c.id;
END
$$;

-- Alle laufenden Lieferverträge mit Ampel, Einsparung, nächstem Kündigungstermin und Preisgarantie (für Dashboard und Erinnerungen).
-- p: owner_id, building_id, medium_code, on. Rechnet live (ohne zu speichern); die Summe weist die Einsparung aller Verträge aus.
CREATE OR REPLACE FUNCTION immo_tariff_overview(p jsonb DEFAULT '{}'::jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
DECLARE
    v_on    date := COALESCE(immo_pj_date(p, 'on'), CURRENT_DATE);
    v_id    integer;
    v_calc  jsonb;
    c       contracts_immo%ROWTYPE;
    s       supply_contracts_immo%ROWTYPE;
    v_items jsonb := '[]'::jsonb;
    v_save  numeric := 0;
    v_n     jsonb := jsonb_build_object('red', 0, 'yellow', 0, 'green', 0, 'grey', 0);
BEGIN
    FOR v_id IN SELECT x FROM immo_p1c_active_contracts(immo_pj_int(p, 'owner_id'), immo_pj_int(p, 'building_id'), immo_pj_text(p, 'medium_code'), v_on) x LOOP
        -- Filter Einheit und Grundstück über die Messstellen des Liefervertrags
        IF immo_pj_int(p, 'unit_id') IS NOT NULL AND NOT EXISTS (SELECT 1 FROM supply_contract_points_immo cp JOIN meter_points_immo mp ON mp.id = cp.meter_point_id
                                                                  WHERE cp.contract_id = v_id AND mp.unit_id = immo_pj_int(p, 'unit_id')) THEN CONTINUE; END IF;
        IF immo_pj_int(p, 'plot_id') IS NOT NULL AND NOT EXISTS (SELECT 1 FROM supply_contract_points_immo cp JOIN meter_points_immo mp ON mp.id = cp.meter_point_id
                                                                  WHERE cp.contract_id = v_id AND mp.plot_id = immo_pj_int(p, 'plot_id')) THEN CONTINUE; END IF;
        SELECT * INTO c FROM contracts_immo WHERE id = v_id;
        SELECT * INTO s FROM supply_contracts_immo WHERE contract_id = v_id;
        v_calc := immo_tariff_calc(v_id, v_on, '{"no_portals": true}'::jsonb);
        v_n := jsonb_set(v_n, ARRAY[v_calc ->> 'ampel'], to_jsonb((v_n ->> (v_calc ->> 'ampel'))::integer + 1));
        v_save := v_save + COALESCE((v_calc ->> 'saving_year')::numeric, 0);
        v_items := v_items || jsonb_build_array(jsonb_build_object('contract_id', v_id, 'owner_id', c.owner_id, 'title', c.title, 'building_id', v_calc -> 'building_id',
            'medium_code', s.medium_code, 'tariff_type_code', s.tariff_type_code, 'tariff_name', s.tariff_name, 'supplier_party_id', s.supplier_party_id, 'supplier_name', immo_p1c_party_name(s.supplier_party_id, v_on),
            'ampel', v_calc ->> 'ampel', 'verdict_code', v_calc ->> 'verdict_code', 'is_warning', v_calc -> 'is_warning', 'saving_year', v_calc -> 'saving_year', 'effective_price', v_calc -> 'effective_price',
            'reference_value', v_calc -> 'reference' -> 'value', 'deviation_pct', v_calc -> 'deviation_pct', 'annual_cost', v_calc -> 'annual_cost', 'annual_quantity', v_calc -> 'quantity' -> 'annual',
            'unit_code', v_calc -> 'quantity' -> 'unit_code', 'quantity_basis', v_calc -> 'quantity' -> 'basis',
            'next_notice_on', COALESCE(s.next_notice_on, NULLIF(v_calc -> 'notice' ->> 'latest_notice_on', '')::date), 'window_state', v_calc -> 'notice' -> 'window_state',
            'earliest_switch_on', v_calc -> 'notice' -> 'earliest_switch_on', 'price_guarantee_until', s.price_guarantee_until,
            'energy_price', (SELECT jsonb_build_object('amount', x.amount, 'unit_code', x.unit_code, 'is_gross', COALESCE(x.is_gross, true), 'valid_from', x.valid_from)
                               FROM supply_prices_immo x WHERE x.contract_id = v_id AND x.price_kind_code = 'work_price' AND x.valid_from <= v_on AND (x.valid_to IS NULL OR x.valid_to >= v_on)
                              ORDER BY x.valid_from DESC, x.id DESC LIMIT 1),
            'base_price', (SELECT x.amount FROM supply_prices_immo x WHERE x.contract_id = v_id AND x.price_kind_code = 'base_price' AND x.valid_from <= v_on AND (x.valid_to IS NULL OR x.valid_to >= v_on)
                              ORDER BY x.valid_from DESC, x.id DESC LIMIT 1),
            'base_price_interval', (SELECT x.per_interval_code FROM supply_prices_immo x WHERE x.contract_id = v_id AND x.price_kind_code = 'base_price' AND x.valid_from <= v_on AND (x.valid_to IS NULL OR x.valid_to >= v_on)
                              ORDER BY x.valid_from DESC, x.id DESC LIMIT 1),
            'notice_summary', jsonb_build_object('next_notice_on', COALESCE(s.next_notice_on, NULLIF(v_calc -> 'notice' ->> 'latest_notice_on', '')::date), 'notice_months', c.notice_months,
                              'notice_term_code', c.notice_term_code, 'window_state', v_calc -> 'notice' -> 'window_state', 'earliest_switch_on', v_calc -> 'notice' -> 'earliest_switch_on'),
            'flags', (SELECT COALESCE(jsonb_agg(f ->> 'code'), '[]'::jsonb) FROM jsonb_array_elements(v_calc -> 'flags') f)));
    END LOOP;
    SELECT COALESCE(jsonb_agg(i ORDER BY COALESCE((i ->> 'saving_year')::numeric, 0) DESC, (i ->> 'contract_id')::integer), '[]'::jsonb) INTO v_items FROM jsonb_array_elements(v_items) i;
    RETURN immo_ok(jsonb_build_object('on', v_on, 'contracts', v_items, 'count', jsonb_array_length(v_items), 'ampel', v_n, 'saving_year_total', round(v_save, 2)));
END
$$;

-- ---------------------------------------------------------------------------------------------------------------------
-- K  Angebot vergleichen und Anbieter wechseln (Zielfunktion der Vorgangsvorlage provider_change)
-- ---------------------------------------------------------------------------------------------------------------------
-- Vergleicht den laufenden Vertrag mit einem Angebot bei gleicher Jahresmenge. p_offer: tariff_name, supplier_party_id, tariff_type_code, prices[],
-- bonus_amount, price_guarantee_until, switch_date (gewünschter Wechsel), term_type_code, notice_months. p_opts: on, special_notice.
-- Ergebnis: Jahreskosten alt und neu, Ersparnis je Jahr (ohne Bonus) und im ersten Jahr (mit Bonus), frühester Wechseltermin, Empfehlung (switch, stay, unclear).
CREATE OR REPLACE FUNCTION immo_tariff_compare(p_contract_id integer, p_offer jsonb, p_opts jsonb DEFAULT '{}'::jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
DECLARE
    v_on     date := COALESCE(immo_pj_date(p_opts, 'on'), CURRENT_DATE);
    v_offer  jsonb := CASE WHEN jsonb_typeof(p_offer) = 'object' THEN p_offer ELSE '{}'::jsonb END;
    v_old    jsonb;
    v_new    jsonb;
    v_qty    numeric;
    v_unit   text;
    v_sw     date := immo_pj_date(v_offer, 'switch_date');
    v_oc     numeric;
    v_nc     numeric;
    v_save   numeric;
    v_first  numeric;
    v_bonus  numeric := immo_p1c_num(v_offer, 'bonus_amount');
    v_min    numeric := immo_plaus_threshold('tariff_switch_min_saving', v_on);
    v_rec    text;
    v_warn   jsonb := '[]'::jsonb;
    v_earl   date;
    v_special boolean := immo_pj_bool(p_opts, 'special_notice', false);
BEGIN
    IF jsonb_typeof(v_offer -> 'prices') IS DISTINCT FROM 'array' OR jsonb_array_length(v_offer -> 'prices') = 0 THEN
        PERFORM immo_raise('param', 'Das Angebot braucht mindestens einen Preis', jsonb_build_object('field', 'offer.prices'));
    END IF;
    IF jsonb_array_length(v_offer -> 'prices') > 50 THEN PERFORM immo_raise('param', 'Zu viele Preise im Angebot', jsonb_build_object('field', 'offer.prices')); END IF;
    v_old := immo_tariff_calc(p_contract_id, v_on, '{}'::jsonb);
    v_qty := (v_old -> 'quantity' ->> 'annual')::numeric;
    v_unit := v_old -> 'quantity' ->> 'unit_code';
    IF v_qty IS NULL THEN
        PERFORM immo_raise('param', 'Ohne Jahresverbrauch (Ablesungen oder Prognose) ist kein Vergleich möglich', jsonb_build_object('field', 'quantity'));
    END IF;
    -- jede Preiszeile des Angebots vorab prüfen (gleiche Regeln wie beim Speichern)
    PERFORM 1 FROM jsonb_array_elements(v_offer -> 'prices') x WHERE jsonb_typeof(x) <> 'object';
    IF FOUND THEN PERFORM immo_raise('param', 'Ein Preis des Angebots muss ein Objekt sein', jsonb_build_object('field', 'offer.prices')); END IF;
    PERFORM immo_p1c_chk('price_kinds_immo', x ->> 'price_kind_code', 'offer.price_kind_code') FROM jsonb_array_elements(v_offer -> 'prices') x;
    PERFORM immo_p1c_chk('measure_units_immo', x ->> 'unit_code', 'offer.unit_code') FROM jsonb_array_elements(v_offer -> 'prices') x;
    PERFORM immo_p1c_chk('billing_intervals_immo', x ->> 'per_interval_code', 'offer.per_interval_code') FROM jsonb_array_elements(v_offer -> 'prices') x;
    PERFORM immo_p1c_num(x, 'amount') FROM jsonb_array_elements(v_offer -> 'prices') x;
    IF EXISTS (SELECT 1 FROM jsonb_array_elements(v_offer -> 'prices') x WHERE immo_p1c_num(x, 'amount') IS NULL OR immo_p1c_num(x, 'amount') < 0) THEN
        PERFORM immo_raise('param', 'Jeder Preis des Angebots braucht einen Betrag von mindestens null', jsonb_build_object('field', 'offer.prices.amount'));
    END IF;
    v_new := immo_tariff_calc(p_contract_id, v_on, jsonb_build_object('prices', v_offer -> 'prices', 'quantity', v_qty, 'unit', v_unit, 'no_portals', true));
    v_oc := (v_old -> 'cost' ->> 'total_cost')::numeric;
    v_nc := (v_new -> 'cost' ->> 'total_cost')::numeric;
    IF v_oc IS NOT NULL AND v_nc IS NOT NULL AND (v_old -> 'cost' ->> 'has_work_price')::boolean AND (v_new -> 'cost' ->> 'has_work_price')::boolean THEN
        v_save := round(v_oc - v_nc, 2);
        v_first := round(v_save + COALESCE(v_bonus, 0), 2);
    END IF;
    IF COALESCE((v_old -> 'cost' ->> 'is_gross')::boolean, true) <> COALESCE((v_new -> 'cost' ->> 'is_gross')::boolean, true) THEN
        v_warn := v_warn || jsonb_build_array(jsonb_build_object('code', 'gross_net_mismatch')); v_save := NULL; v_first := NULL;
    END IF;
    v_earl := NULLIF(v_old -> 'notice' ->> 'earliest_switch_on', '')::date;
    IF v_sw IS NOT NULL AND v_earl IS NOT NULL AND v_sw < v_earl AND v_sw >= v_on AND NOT v_special THEN
        v_warn := v_warn || jsonb_build_array(jsonb_build_object('code', 'switch_before_notice', 'switch_date', v_sw, 'earliest_switch_on', v_earl));
    END IF;
    IF v_sw IS NOT NULL AND v_sw >= v_on AND v_earl IS NULL THEN v_warn := v_warn || jsonb_build_array(jsonb_build_object('code', 'earliest_switch_unknown')); END IF;
    v_rec := CASE WHEN v_save IS NULL THEN 'unclear' WHEN v_save >= COALESCE(v_min, 0) AND v_save > 0 THEN 'switch' ELSE 'stay' END;
    RETURN immo_ok(jsonb_build_object('contract_id', p_contract_id, 'on', v_on, 'recommendation', v_rec,
        'quantity', v_old -> 'quantity', 'old', jsonb_build_object('annual_cost', round(v_oc, 2), 'effective_price', v_old -> 'effective_price', 'tariff_name', v_old -> 'tariff_name',
            'verdict_code', v_old ->> 'verdict_code', 'ampel', v_old ->> 'ampel', 'bonus_deducted', v_old -> 'bonus_deducted'),
        'offer', jsonb_build_object('annual_cost', round(v_nc, 2), 'effective_price', round(CASE WHEN v_qty > 0 THEN v_nc / v_qty END, 6), 'tariff_name', v_offer ->> 'tariff_name', 'bonus_amount', v_bonus,
            'deviation_pct', v_new -> 'deviation_pct', 'reference_value', v_new -> 'reference' -> 'value', 'price_guarantee_until', v_offer ->> 'price_guarantee_until', 'flags', v_new -> 'cost' -> 'flags'),
        'saving_year', v_save, 'saving_first_year', v_first, 'min_saving', v_min,
        'notice', v_old -> 'notice', 'earliest_switch_on', v_earl, 'switch_date', v_sw, 'warnings', v_warn, 'portals', v_old -> 'portals', 'portal_code', v_old ->> 'portal_code'));
END
$$;

CREATE OR REPLACE FUNCTION immo_tariff_compare(p jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
BEGIN
    RETURN immo_tariff_compare(immo_pj_int(p, 'contract_id'), p -> 'offer', COALESCE(p -> 'opts', '{}'::jsonb) || jsonb_build_object('on', immo_pj_date(p, 'on'), 'special_notice', immo_pj_bool(p, 'special_notice', false)));
END
$$;

-- Wechsel vollziehen und protokollieren: alter Vertrag endet am Tag vor dem Wechsel, neuer Vertrag beginnt zum Wechseltermin mit den Preisen des Angebots,
-- Eintrag in der Wechselhistorie je Messstelle, Ablese-Rundgang für den Zählerstand zum Wechseltag. Vor dem frühesten Termin nur mit Sonderkündigung
-- (special_notice mit Begründung). p: contract_id, offer, switch_date, reason, special_notice, special_notice_reason, notice_sent_on, confirmed_on, document_id, portal_code.
CREATE OR REPLACE FUNCTION immo_tariff_switch(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE
    v_id     integer := immo_pj_int(p, 'contract_id');
    v_sw     date := immo_pj_date(p, 'switch_date');
    v_offer  jsonb := p -> 'offer';
    v_today  date := CURRENT_DATE;
    c        contracts_immo%ROWTYPE;
    s        supply_contracts_immo%ROWTYPE;
    v_cmp    jsonb;
    v_earl   date;
    v_special boolean := immo_pj_bool(p, 'special_notice', false);
    v_pay    jsonb;
    v_pts    jsonb;
    v_prices jsonb;
    v_new    jsonb;
    v_nid    integer;
    v_conf   date := immo_pj_date(p, 'confirmed_on');
    v_portal text := immo_pj_text(p, 'portal_code');
    v_bld    integer;
    v_round  jsonb;
    v_sw_ids jsonb := '[]'::jsonb;
    v_sid    integer;
    r        record;
    v_qty    numeric;
BEGIN
    IF v_id IS NULL OR v_sw IS NULL THEN PERFORM immo_raise('param', 'Vertrag und Wechseltermin sind Pflicht', jsonb_build_object('field', 'contract_id,switch_date')); END IF;
    IF jsonb_typeof(v_offer) IS DISTINCT FROM 'object' THEN PERFORM immo_raise('param', 'Das Angebot fehlt', jsonb_build_object('field', 'offer')); END IF;
    SELECT * INTO c FROM contracts_immo WHERE id = v_id;
    SELECT * INTO s FROM supply_contracts_immo WHERE contract_id = v_id;
    IF c.id IS NULL OR s.contract_id IS NULL THEN PERFORM immo_raise('not_found', 'Liefervertrag nicht gefunden', jsonb_build_object('contract_id', v_id)); END IF;
    IF c.status_code IN ('ended', 'cancelled', 'draft') THEN PERFORM immo_raise('conflict', 'Der Vertrag läuft nicht (mehr) und kann nicht gewechselt werden', jsonb_build_object('status_code', c.status_code)); END IF;
    IF v_sw <= c.valid_from THEN PERFORM immo_raise('param', 'Der Wechseltermin muss nach dem Beginn des alten Vertrags liegen', jsonb_build_object('field', 'switch_date')); END IF;
    IF c.valid_to IS NOT NULL AND c.valid_to < v_sw - 1 THEN PERFORM immo_raise('conflict', 'Der alte Vertrag endet schon vor dem Wechseltermin', jsonb_build_object('valid_to', c.valid_to)); END IF;
    IF EXISTS (SELECT 1 FROM supplier_switches_immo w WHERE w.from_contract_id = v_id AND w.switch_date = v_sw) THEN
        PERFORM immo_raise('conflict', 'Der Wechsel zu diesem Termin ist schon protokolliert', jsonb_build_object('switch_date', v_sw));
    END IF;
    IF v_special AND immo_pj_text(p, 'special_notice_reason') IS NULL THEN
        PERFORM immo_raise('param', 'Für eine Sonderkündigung ist eine Begründung Pflicht', jsonb_build_object('field', 'special_notice_reason'));
    END IF;
    IF v_conf IS NOT NULL AND v_conf < immo_pj_date(p, 'notice_sent_on') THEN PERFORM immo_raise('param', 'Die Bestätigung liegt vor der Kündigung', jsonb_build_object('field', 'confirmed_on')); END IF;
    PERFORM immo_p1c_chk('comparison_portals_immo', v_portal, 'portal_code');
    IF immo_pj_int(p, 'document_id') IS NOT NULL AND NOT EXISTS (SELECT 1 FROM documents_immo d WHERE d.id = immo_pj_int(p, 'document_id')) THEN
        PERFORM immo_raise('param', 'Der Beleg wurde nicht gefunden', jsonb_build_object('field', 'document_id'));
    END IF;

    v_cmp := immo_tariff_compare(v_id, v_offer, jsonb_build_object('on', LEAST(v_today, v_sw), 'special_notice', v_special));
    v_earl := NULLIF(v_cmp ->> 'earliest_switch_on', '')::date;
    IF v_sw >= v_today AND v_earl IS NOT NULL AND v_sw < v_earl AND NOT v_special THEN
        PERFORM immo_raise('notice_period', 'Der Wechsel liegt vor dem frühesten Termin; ohne Sonderkündigungsrecht ist er nicht möglich', jsonb_build_object('switch_date', v_sw, 'earliest_switch_on', v_earl));
    END IF;
    v_qty := (v_cmp -> 'quantity' ->> 'annual')::numeric;

    -- Messstellen des alten Vertrags, die am Tag vor dem Wechsel versorgt werden
    SELECT COALESCE(jsonb_agg(jsonb_build_object('meter_point_id', cp.meter_point_id, 'valid_from', v_sw, 'is_primary', cp.is_primary) ORDER BY cp.id), '[]'::jsonb) INTO v_pts
      FROM supply_contract_points_immo cp WHERE cp.contract_id = v_id AND cp.valid_from <= v_sw - 1 AND (cp.valid_to IS NULL OR cp.valid_to >= v_sw - 1);
    IF jsonb_array_length(v_pts) = 0 THEN PERFORM immo_raise('conflict', 'Der alte Vertrag hat am Tag vor dem Wechsel keine Messstelle', jsonb_build_object('contract_id', v_id)); END IF;
    SELECT COALESCE(jsonb_agg(x || jsonb_build_object('valid_from', v_sw, 'valid_to', NULL, 'id', NULL)), '[]'::jsonb) INTO v_prices FROM jsonb_array_elements(v_offer -> 'prices') x;

    -- alten Vertrag beenden
    UPDATE contracts_immo SET valid_to = v_sw - 1, status_code = CASE WHEN v_sw - 1 < v_today THEN 'ended' ELSE 'terminated' END, updated_at = now() WHERE id = v_id;
    UPDATE supply_contract_points_immo SET valid_to = v_sw - 1, updated_at = now() WHERE contract_id = v_id AND valid_from <= v_sw - 1 AND (valid_to IS NULL OR valid_to > v_sw - 1);
    UPDATE supply_prices_immo SET valid_to = v_sw - 1, updated_at = now() WHERE contract_id = v_id AND valid_from <= v_sw - 1 AND (valid_to IS NULL OR valid_to > v_sw - 1);

    -- neuen Vertrag anlegen
    v_pay := jsonb_build_object('owner_id', c.owner_id, 'medium_code', s.medium_code, 'valid_from', v_sw,
        'title', COALESCE(immo_pj_text(v_offer, 'title'), immo_pj_text(v_offer, 'tariff_name'), c.title),
        'status_code', CASE WHEN v_conf IS NOT NULL OR v_sw <= v_today THEN 'active' ELSE 'offered' END,
        'supplier_party_id', COALESCE(immo_pj_int(v_offer, 'supplier_party_id'), s.supplier_party_id), 'tariff_name', immo_pj_text(v_offer, 'tariff_name'),
        'tariff_type_code', COALESCE(immo_pj_text(v_offer, 'tariff_type_code'), 'special_contract'), 'customer_no', immo_pj_text(v_offer, 'customer_no'),
        'malo_id', s.malo_id, 'melo_id', s.melo_id, 'network_operator_party_id', s.network_operator_party_id, 'metering_operator_party_id', s.metering_operator_party_id,
        'supply_zipcode', s.supply_zipcode, 'expected_quantity', v_qty, 'expected_unit_code', v_cmp -> 'quantity' ->> 'unit_code', 'has_ht_nt', s.has_ht_nt, 'is_dynamic', COALESCE(immo_pj_bool(v_offer, 'is_dynamic', s.is_dynamic), false),
        'is_green', immo_pj_bool(v_offer, 'is_green', COALESCE(s.is_green, false)), 'price_guarantee_until', immo_pj_date(v_offer, 'price_guarantee_until'),
        'bonus_amount', immo_p1c_num(v_offer, 'bonus_amount'), 'prepayment_amount', immo_p1c_num(v_offer, 'prepayment_amount'), 'prepayment_interval_code', immo_pj_text(v_offer, 'prepayment_interval_code'),
        'term_type_code', immo_pj_text(v_offer, 'term_type_code'), 'min_term_until', immo_pj_date(v_offer, 'min_term_until'), 'notice_months', immo_pj_int(v_offer, 'notice_months'),
        'notice_days', immo_pj_int(v_offer, 'notice_days'), 'notice_term_code', immo_pj_text(v_offer, 'notice_term_code'), 'renewal_months', immo_pj_int(v_offer, 'renewal_months'),
        'points', v_pts, 'prices', v_prices);
    v_new := immo_supply_contract_save(v_pay);
    v_nid := (v_new ->> 'contract_id')::integer;

    -- Wechselhistorie je Messstelle
    FOR r IN SELECT x ->> 'meter_point_id' AS pid FROM jsonb_array_elements(v_pts) x LOOP
        INSERT INTO supplier_switches_immo (meter_point_id, from_contract_id, to_contract_id, switch_date, reason, comparison_portal_code, estimated_saving_year, notice_sent_on, confirmed_on, document_id, note, extra)
        VALUES (r.pid::integer, v_id, v_nid, v_sw, immo_pj_text(p, 'reason'), v_portal, (v_cmp ->> 'saving_year')::numeric, immo_pj_date(p, 'notice_sent_on'), v_conf, immo_pj_int(p, 'document_id'), immo_pj_text(p, 'note'),
                jsonb_build_object('special_notice', v_special, 'special_notice_reason', immo_pj_text(p, 'special_notice_reason'), 'recommendation', v_cmp ->> 'recommendation',
                    'old_annual_cost', v_cmp -> 'old' -> 'annual_cost', 'new_annual_cost', v_cmp -> 'offer' -> 'annual_cost', 'earliest_switch_on', v_earl))
        RETURNING id INTO v_sid;
        v_sw_ids := v_sw_ids || to_jsonb(v_sid);
    END LOOP;

    -- Zählerstand zum Wechseltag anfordern
    v_bld := immo_p1c_contract_building(v_nid);
    IF v_bld IS NOT NULL THEN
        v_round := immo_create_reading_round(jsonb_build_object('building_id', v_bld, 'key_date', v_sw, 'planned_for', GREATEST(v_sw, v_today),
            'name', 'Zählerstand Anbieterwechsel ' || to_char(v_sw, 'DD.MM.YYYY'), 'note', 'Schlussstand des alten und Anfangsstand des neuen Liefervertrags'));
    END IF;
    RETURN immo_ok(jsonb_build_object('old_contract_id', v_id, 'new_contract_id', v_nid, 'switch_ids', v_sw_ids, 'switch_date', v_sw, 'round_id', v_round -> 'round_id',
        'old_status_code', (SELECT status_code FROM contracts_immo WHERE id = v_id), 'compare', v_cmp - 'ok', 'earliest_switch_on', v_earl));
END
$$;

-- ---------------------------------------------------------------------------------------------------------------------
-- L  Erinnerungsquellen (reminder_sources_immo supply_*)
-- ---------------------------------------------------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION immo_p1c_reminder_item(p_type text, p_contract integer, p_due date, p_priority text, p_title text, p_params jsonb) RETURNS jsonb LANGUAGE sql STABLE AS $$
    SELECT jsonb_build_object('entity_type', 'supply_contract', 'entity_id', p_contract, 'reminder_type', p_type, 'due_on', p_due, 'priority', p_priority, 'text_key', 'immo.reminder.' || p_type,
        'title', p_title, 'owner_id', c.owner_id, 'params', COALESCE(p_params, '{}'::jsonb) || jsonb_build_object('contract_id', p_contract),
        'action', jsonb_build_object('entity_type', 'supply_contract', 'entity_id', p_contract)) FROM contracts_immo c WHERE c.id = p_contract
$$;

-- Letzter Tag der Kündigung zum nächsten Laufzeitende im Vorlauf (horizon_days, sonst Schwelle tariff_notice_soon)
CREATE OR REPLACE FUNCTION immo_due_supply_notice(p_as_of date, p_filter jsonb DEFAULT '{}'::jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
DECLARE
    v_on date := COALESCE(p_as_of, CURRENT_DATE);
    v_h  integer := COALESCE(immo_pj_int(p_filter, 'horizon_days'), immo_plaus_threshold('tariff_notice_soon', v_on)::integer, 60);
    v_id integer; v_n jsonb; v_last date; v_res jsonb := '[]'::jsonb; s supply_contracts_immo%ROWTYPE;
BEGIN
    FOR v_id IN SELECT x FROM immo_p1c_active_contracts(immo_pj_int(p_filter, 'owner_id'), immo_pj_int(p_filter, 'building_id'), NULL, v_on) x LOOP
        v_n := immo_tariff_notice(v_id, v_on);
        v_last := COALESCE((SELECT sc.next_notice_on FROM supply_contracts_immo sc WHERE sc.contract_id = v_id AND sc.next_notice_on >= v_on), NULLIF(v_n ->> 'latest_notice_on', '')::date);
        IF v_last IS NULL OR v_last < v_on OR v_last > v_on + v_h THEN CONTINUE; END IF;
        SELECT * INTO s FROM supply_contracts_immo WHERE contract_id = v_id;
        v_res := v_res || jsonb_build_array(immo_p1c_reminder_item('supply_notice', v_id, v_last, CASE WHEN v_last - v_on <= 14 THEN 'high' ELSE 'normal' END,
            'Kündigungstermin Liefervertrag (' || COALESCE(s.tariff_name, '#' || v_id::text) || ')',
            jsonb_build_object('days', v_last - v_on, 'earliest_end_on', v_n -> 'earliest_end_on', 'tariff_type_code', s.tariff_type_code, 'medium_code', s.medium_code)));
    END LOOP;
    RETURN v_res;
END
$$;

-- Preisgarantie läuft im Vorlauf aus (horizon_days, sonst Schwelle tariff_price_guarantee_expired)
CREATE OR REPLACE FUNCTION immo_due_supply_price_guarantee(p_as_of date, p_filter jsonb DEFAULT '{}'::jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
DECLARE
    v_on date := COALESCE(p_as_of, CURRENT_DATE);
    v_h  integer := COALESCE(immo_pj_int(p_filter, 'horizon_days'), immo_plaus_threshold('tariff_price_guarantee_expired', v_on)::integer, 60);
    v_id integer; s supply_contracts_immo%ROWTYPE; v_res jsonb := '[]'::jsonb;
BEGIN
    FOR v_id IN SELECT x FROM immo_p1c_active_contracts(immo_pj_int(p_filter, 'owner_id'), immo_pj_int(p_filter, 'building_id'), NULL, v_on) x LOOP
        SELECT * INTO s FROM supply_contracts_immo WHERE contract_id = v_id;
        IF s.price_guarantee_until IS NULL OR s.price_guarantee_until < v_on OR s.price_guarantee_until > v_on + v_h THEN CONTINUE; END IF;
        v_res := v_res || jsonb_build_array(immo_p1c_reminder_item('supply_price_guarantee', v_id, s.price_guarantee_until, CASE WHEN s.price_guarantee_until - v_on <= 14 THEN 'high' ELSE 'normal' END,
            'Preisgarantie endet (' || COALESCE(s.tariff_name, '#' || v_id::text) || ')', jsonb_build_object('days', s.price_guarantee_until - v_on, 'medium_code', s.medium_code)));
    END LOOP;
    RETURN v_res;
END
$$;

-- Tarifwarnung (rote Ampel des letzten gespeicherten Tarifchecks: zu teuer oder Ersatzversorgung), fällig am Stichtag
CREATE OR REPLACE FUNCTION immo_due_supply_tariff(p_as_of date, p_filter jsonb DEFAULT '{}'::jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
DECLARE
    v_on date := COALESCE(p_as_of, CURRENT_DATE);
    v_id integer; t tariff_checks_immo%ROWTYPE; s supply_contracts_immo%ROWTYPE; v_res jsonb := '[]'::jsonb; v_item jsonb;
BEGIN
    FOR v_id IN SELECT x FROM immo_p1c_active_contracts(immo_pj_int(p_filter, 'owner_id'), immo_pj_int(p_filter, 'building_id'), NULL, v_on) x LOOP
        t := immo_p1_last_tariff_check(v_id);
        IF t.id IS NULL OR COALESCE(t.extra ->> 'ampel', '') <> 'red' THEN CONTINUE; END IF;
        SELECT * INTO s FROM supply_contracts_immo WHERE contract_id = v_id;
        v_item := immo_p1c_reminder_item('supply_tariff_warning', v_id, v_on, 'high', 'Tarif prüfen (' || COALESCE(s.tariff_name, '#' || v_id::text) || ')',
            jsonb_build_object('verdict_code', t.verdict_code, 'saving_year', t.estimated_saving_year, 'verified_on', t.verified_on, 'meter_point_id', t.meter_point_id));
        v_item := v_item || jsonb_build_object('amount', t.estimated_saving_year);
        v_res := v_res || jsonb_build_array(v_item);
    END LOOP;
    RETURN v_res;
END
$$;

-- ---------------------------------------------------------------------------------------------------------------------
-- M  Regeln der Empfehlungen (Gruppe supply_tariff), Signatur (Eigentümer, Umfang) wie bei den anderen Empfehlungsregeln
-- ---------------------------------------------------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION immo_p1c_rule_param(p_rule text, p_key text) RETURNS numeric LANGUAGE sql STABLE AS $$
    SELECT NULLIF(r.params ->> p_key, '')::numeric FROM recommendation_rules_immo r WHERE r.code = p_rule ORDER BY r.valid_from DESC LIMIT 1
$$;

-- Grundversorgung ist meist teurer als ein Sondertarif: nur mit Referenzpreis (Marktwert in der Beweisführung), Einsparung gegen den Neukundenpreis
CREATE OR REPLACE FUNCTION immo_rule_supply_basic_tariff_warning(p_owner_id integer, p_scope jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
DECLARE v_id integer; v_c jsonb; v_pt integer; v_out jsonb := '[]'::jsonb;
BEGIN
    FOR v_id IN SELECT x FROM immo_p1c_active_contracts(p_owner_id, immo_pj_int(p_scope, 'building_id'), NULL, CURRENT_DATE) x
                 WHERE EXISTS (SELECT 1 FROM supply_contracts_immo s WHERE s.contract_id = x AND s.tariff_type_code IN ('basic_supply', 'ersatz_supply')) LOOP
        v_c := immo_tariff_calc(v_id, CURRENT_DATE, '{"no_portals": true}'::jsonb);
        IF NOT (v_c -> 'reference' ->> 'found')::boolean OR v_c ->> 'saving_year' IS NULL THEN CONTINUE; END IF;
        SELECT cp.meter_point_id INTO v_pt FROM supply_contract_points_immo cp WHERE cp.contract_id = v_id ORDER BY (cp.valid_to IS NULL) DESC, cp.is_primary DESC NULLS LAST, cp.id LIMIT 1;
        IF v_pt IS NULL THEN CONTINUE; END IF;
        v_out := v_out || jsonb_build_object('entity_type', 'meter_point', 'entity_id', v_pt, 'bucket', 'y' || EXTRACT(year FROM CURRENT_DATE)::integer, 'title', 'Grundversorgung: Sondertarif prüfen',
            'amount', (v_c ->> 'annual_cost')::numeric, 'saving_per_year', (v_c ->> 'saving_year')::numeric,
            'text_params', jsonb_build_object('contract_id', v_id, 'tariff_type_code', v_c ->> 'tariff_type_code'),
            'evidence', jsonb_build_object('source', 'tariff_checks_immo', 'contract_id', v_id, 'effective_price', v_c -> 'effective_price', 'market_value', v_c -> 'reference' -> 'value',
                'reference_source', v_c -> 'reference' ->> 'source', 'reference_verified_on', v_c -> 'reference' ->> 'verified_on'));
    END LOOP;
    RETURN v_out;
END $$;

-- Arbeitspreis liegt über dem Referenzpreis (Schwelle aus den Regeldaten, sonst aus der Plausibilitätsschwelle)
CREATE OR REPLACE FUNCTION immo_rule_supply_price_above_reference(p_owner_id integer, p_scope jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
DECLARE v_id integer; v_c jsonb; v_pt integer; v_out jsonb := '[]'::jsonb; v_thr numeric;
BEGIN
    v_thr := COALESCE(immo_p1c_rule_param('supply_price_above_reference', 'max_over_pct'), immo_plaus_threshold('tariff_price_above_reference'));
    IF v_thr IS NULL THEN RETURN v_out; END IF;
    FOR v_id IN SELECT x FROM immo_p1c_active_contracts(p_owner_id, immo_pj_int(p_scope, 'building_id'), NULL, CURRENT_DATE) x LOOP
        v_c := immo_tariff_calc(v_id, CURRENT_DATE, '{"no_portals": true}'::jsonb);
        IF NOT (v_c -> 'reference' ->> 'found')::boolean OR v_c ->> 'deviation_pct' IS NULL OR (v_c ->> 'deviation_pct')::numeric <= v_thr THEN CONTINUE; END IF;
        SELECT cp.meter_point_id INTO v_pt FROM supply_contract_points_immo cp WHERE cp.contract_id = v_id ORDER BY (cp.valid_to IS NULL) DESC, cp.is_primary DESC NULLS LAST, cp.id LIMIT 1;
        IF v_pt IS NULL THEN CONTINUE; END IF;
        v_out := v_out || jsonb_build_object('entity_type', 'meter_point', 'entity_id', v_pt, 'bucket', 'y' || EXTRACT(year FROM CURRENT_DATE)::integer, 'title', 'Strom- oder Gaspreis über dem Referenzpreis',
            'amount', (v_c ->> 'annual_cost')::numeric, 'saving_per_year', (v_c ->> 'saving_year')::numeric,
            'text_params', jsonb_build_object('contract_id', v_id, 'deviation_pct', v_c -> 'deviation_pct'),
            'evidence', jsonb_build_object('source', 'tariff_checks_immo', 'contract_id', v_id, 'effective_price', v_c -> 'effective_price', 'market_value', v_c -> 'reference' -> 'value',
                'deviation_pct', v_c -> 'deviation_pct', 'threshold_pct', v_thr, 'reference_source', v_c -> 'reference' ->> 'source'));
    END LOOP;
    RETURN v_out;
END $$;

CREATE OR REPLACE FUNCTION immo_rule_supply_price_guarantee_ending(p_owner_id integer, p_scope jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
DECLARE v_id integer; s supply_contracts_immo%ROWTYPE; v_days integer; v_b text; v_out jsonb := '[]'::jsonb;
BEGIN
    FOR v_id IN SELECT x FROM immo_p1c_active_contracts(p_owner_id, immo_pj_int(p_scope, 'building_id'), NULL, CURRENT_DATE) x LOOP
        SELECT * INTO s FROM supply_contracts_immo WHERE contract_id = v_id;
        IF s.price_guarantee_until IS NULL OR s.price_guarantee_until < CURRENT_DATE THEN CONTINUE; END IF;
        v_days := s.price_guarantee_until - CURRENT_DATE; v_b := immo_p4_bucket('supply_price_guarantee_ending', v_days);
        IF v_b IS NULL THEN CONTINUE; END IF;
        v_out := v_out || jsonb_build_object('entity_type', 'supply_contract', 'entity_id', v_id, 'due_on', s.price_guarantee_until, 'bucket', v_b, 'title', 'Preisgarantie endet: ' || COALESCE(s.tariff_name, 'Liefervertrag'),
            'text_params', jsonb_build_object('price_guarantee_until', s.price_guarantee_until, 'days', v_days),
            'evidence', jsonb_build_object('source', 'supply_contracts_immo.price_guarantee_until', 'price_guarantee_until', s.price_guarantee_until));
    END LOOP;
    RETURN v_out;
END $$;

CREATE OR REPLACE FUNCTION immo_rule_supply_notice_date_near(p_owner_id integer, p_scope jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
DECLARE v_id integer; v_n jsonb; v_last date; v_days integer; v_b text; v_out jsonb := '[]'::jsonb; s supply_contracts_immo%ROWTYPE;
BEGIN
    FOR v_id IN SELECT x FROM immo_p1c_active_contracts(p_owner_id, immo_pj_int(p_scope, 'building_id'), NULL, CURRENT_DATE) x LOOP
        v_n := immo_tariff_notice(v_id, CURRENT_DATE);
        v_last := NULLIF(v_n ->> 'latest_notice_on', '')::date;
        IF v_last IS NULL OR v_last < CURRENT_DATE THEN CONTINUE; END IF;
        v_days := v_last - CURRENT_DATE; v_b := immo_p4_bucket('supply_notice_date_near', v_days);
        IF v_b IS NULL THEN CONTINUE; END IF;
        SELECT * INTO s FROM supply_contracts_immo WHERE contract_id = v_id;
        v_out := v_out || jsonb_build_object('entity_type', 'supply_contract', 'entity_id', v_id, 'due_on', v_last, 'earliest_on', NULLIF(v_n ->> 'earliest_switch_on', '')::date, 'bucket', v_b,
            'title', 'Kündigungstermin naht: ' || COALESCE(s.tariff_name, 'Liefervertrag'), 'text_params', jsonb_build_object('latest_notice_on', v_last, 'days', v_days),
            'evidence', jsonb_build_object('source', 'immo_tariff_notice', 'mode', v_n ->> 'mode', 'latest_notice_on', v_last, 'earliest_switch_on', v_n -> 'earliest_switch_on'));
    END LOOP;
    RETURN v_out;
END $$;

CREATE OR REPLACE FUNCTION immo_rule_supply_prepayment_mismatch(p_owner_id integer, p_scope jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
DECLARE v_id integer; v_c jsonb; v_thr numeric; v_out jsonb := '[]'::jsonb;
BEGIN
    v_thr := COALESCE(immo_p1c_rule_param('supply_prepayment_mismatch', 'max_dev_pct'), immo_plaus_threshold('tariff_prepayment_mismatch'));
    IF v_thr IS NULL THEN RETURN v_out; END IF;
    FOR v_id IN SELECT x FROM immo_p1c_active_contracts(p_owner_id, immo_pj_int(p_scope, 'building_id'), NULL, CURRENT_DATE) x LOOP
        v_c := immo_tariff_calc(v_id, CURRENT_DATE, '{"no_portals": true}'::jsonb);
        IF NOT COALESCE((v_c -> 'prepayment' ->> 'checked')::boolean, false) OR abs((v_c -> 'prepayment' ->> 'deviation_pct')::numeric) <= v_thr THEN CONTINUE; END IF;
        v_out := v_out || jsonb_build_object('entity_type', 'supply_contract', 'entity_id', v_id, 'bucket', 'y' || EXTRACT(year FROM CURRENT_DATE)::integer, 'title', 'Abschlag passt nicht zum Verbrauch',
            'amount', (v_c -> 'prepayment' ->> 'suggested_amount')::numeric, 'text_params', v_c -> 'prepayment',
            'evidence', jsonb_build_object('source', 'immo_tariff_calc', 'payments_year', v_c -> 'prepayment' -> 'payments_year', 'expected_cost_year', v_c -> 'prepayment' -> 'expected_cost_year',
                'deviation_pct', v_c -> 'prepayment' -> 'deviation_pct', 'threshold_pct', v_thr, 'quantity_basis', v_c -> 'quantity' -> 'basis'));
    END LOOP;
    RETURN v_out;
END $$;

-- ---------------------------------------------------------------------------------------------------------------------
-- N  API-Hüllen (Eintrag in api_functions_immo.s2.csv): erst Recht und Geltungsbereich, dann genau eine Fachfunktion
-- ---------------------------------------------------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION immo_api_get_supply_contracts(p jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
BEGIN
    PERFORM immo_api_check('contract.read', p);
    RETURN immo_api_wrap(immo_supply_contracts_list(p), 'contracts');
END $$;

CREATE OR REPLACE FUNCTION immo_api_get_supply_contract(p jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
BEGIN
    PERFORM immo_api_check('contract.read', immo_p1_scope('supply_contract', immo_pj_bigint(p, 'contract_id')));
    RETURN immo_api_wrap(immo_supply_contract_get(immo_pj_int(p, 'contract_id'), immo_pj_date(p, 'on')), 'contract');
END $$;

CREATE OR REPLACE FUNCTION immo_api_save_supply_contract(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE pt jsonb;
BEGIN
    IF immo_pj_bigint(p, 'contract_id') IS NOT NULL THEN
        PERFORM immo_api_check('contract.write', immo_p1_scope('supply_contract', immo_pj_bigint(p, 'contract_id')));
    ELSE
        PERFORM immo_api_check('contract.write', jsonb_build_object('owner_id', immo_pj_int(p, 'owner_id')));
    END IF;
    IF jsonb_typeof(p -> 'points') = 'array' THEN
        FOR pt IN SELECT x FROM jsonb_array_elements(p -> 'points') x WHERE jsonb_typeof(x) = 'object' LOOP
            PERFORM immo_api_check('contract.write', immo_p1_scope('meter_point', immo_pj_bigint(pt, 'meter_point_id')));
        END LOOP;
    END IF;
    RETURN immo_api_wrap(immo_supply_contract_save(p), 'contract');
END $$;

CREATE OR REPLACE FUNCTION immo_api_save_supply_price(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
BEGIN
    PERFORM immo_api_check('contract.write', immo_p1_scope('supply_contract', immo_pj_bigint(p, 'contract_id')));
    IF NOT EXISTS (SELECT 1 FROM supply_contracts_immo s WHERE s.contract_id = immo_pj_int(p, 'contract_id')) THEN
        PERFORM immo_raise('not_found', 'Liefervertrag nicht gefunden', jsonb_build_object('contract_id', immo_pj_int(p, 'contract_id')));
    END IF;
    RETURN immo_ok(immo_supply_price_save(immo_pj_int(p, 'contract_id'), p));
END $$;

CREATE OR REPLACE FUNCTION immo_api_check_tariff(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
BEGIN
    -- nur das Speichern eines Prüfergebnisses braucht Schreibrecht; ohne persist (Ansicht mit Portal-Links) genügt das Leserecht
    PERFORM immo_api_check(CASE WHEN COALESCE(immo_pj_bool(p, 'persist', true), true) THEN 'contract.write' ELSE 'contract.read' END, immo_p1_scope('supply_contract', immo_pj_bigint(p, 'contract_id')));
    RETURN immo_api_wrap(immo_tariff_check(immo_pj_int(p, 'contract_id'), COALESCE(immo_pj_date(p, 'on'), CURRENT_DATE),
        jsonb_strip_nulls(jsonb_build_object('persist', immo_pj_bool(p, 'persist', true), 'segment_code', immo_pj_text(p, 'segment_code'), 'ht_share', immo_p1c_num(p, 'ht_share'),
            'quantity', immo_p1c_num(p, 'quantity'), 'unit', immo_pj_text(p, 'unit')))), 'tariff');
END $$;

CREATE OR REPLACE FUNCTION immo_api_get_tariff_overview(p jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
BEGIN
    PERFORM immo_api_check('contract.read', p);
    RETURN immo_api_wrap(immo_tariff_overview(p), 'overview');
END $$;

CREATE OR REPLACE FUNCTION immo_api_compare_tariff(p jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
BEGIN
    PERFORM immo_api_check('contract.read', immo_p1_scope('supply_contract', immo_pj_bigint(p, 'contract_id')));
    RETURN immo_api_wrap(immo_tariff_compare(p) || jsonb_build_object('portals', immo_tariff_calc(immo_pj_int(p, 'contract_id'), COALESCE(immo_pj_date(p, 'on'), CURRENT_DATE), '{}'::jsonb) -> 'portals'), 'compare');
END $$;

CREATE OR REPLACE FUNCTION immo_api_switch_supplier(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
BEGIN
    PERFORM immo_api_check('contract.terminate', immo_p1_scope('supply_contract', immo_pj_bigint(p, 'contract_id')));
    RETURN immo_api_wrap(immo_tariff_switch(p), 'switch');
END $$;

-- ---------------------------------------------------------------------------------------------------------------------
-- O  Kommentare
-- ---------------------------------------------------------------------------------------------------------------------
COMMENT ON FUNCTION immo_p1c_num(jsonb, text) IS 'Zahl aus einer Nutzlast; falscher Typ ergibt IMMO_PARAM statt eines Rohfehlers';
COMMENT ON FUNCTION immo_p1c_urlenc(text) IS 'Prozentkodierung nach RFC 3986 (UTF-8; nur Buchstaben, Ziffern und - _ . ~ bleiben), für Vergleichsportal-Links';
COMMENT ON FUNCTION immo_p1c_unit_factor(text, text) IS 'Wie viele Einheiten p_from gehen auf eine Einheit p_to (gleiche Grösse laut measure_units_immo); sonst NULL';
COMMENT ON FUNCTION immo_p1c_per_year(text) IS 'Zahl der Zahlungen oder Preisstufen je Jahr aus den Monaten des Intervalls; einmalig und nach Nutzung: NULL';
COMMENT ON FUNCTION immo_p1c_chk(text, text, text) IS 'Prüft, ob ein Code im Katalog steht, sonst IMMO_PARAM (nur Kataloge dieses Pakets)';
COMMENT ON FUNCTION immo_p1c_party_name(integer, date) IS 'Name einer Partei am Stichtag';
COMMENT ON FUNCTION immo_p1c_point_building(integer) IS 'Haus einer Messstelle (direkt oder über die Einheit)';
COMMENT ON FUNCTION immo_p1c_contract_building(integer) IS 'Haus eines Liefervertrags über seine Messstellen';
COMMENT ON FUNCTION immo_tariff_notice(integer, date) IS 'Kündigungsfenster eines Liefervertrags: letzter Zugangstag, Öffnung des Fensters, frühestes Vertragsende und frühester Wechseltermin aus Laufzeit, Verlängerung und Frist; Grund- und Ersatzversorgung mit der Frist aus den Rechtsparametern (IMMO_LEGAL_PARAM_MISSING, wenn sie fehlt)';
COMMENT ON FUNCTION immo_tariff_consumption(integer, date) IS 'Jahresverbrauch eines Liefervertrags aus den Ablesungen seiner Messstellen, bei kürzerer oder längerer Spanne auf 365 Tage hochgerechnet; ohne brauchbare Ablesungen basis none';
COMMENT ON FUNCTION immo_tariff_prices(integer, date) IS 'Preisstände eines Liefervertrags am Stichtag; bei dynamischem Tarif der Arbeitspreis als tagesgewichteter Mittelwert der letzten 365 Tage';
COMMENT ON FUNCTION immo_tariff_cost(jsonb, numeric, jsonb) IS 'Jahreskosten aus einer Preisliste und einer Jahresmenge (Arbeitspreis, Grund- und Messpreis, HT und NT); brutto, soweit der Steuersatz bekannt ist; effektiver Preis je Einheit';
COMMENT ON FUNCTION immo_tariff_reference(text, text, text, numeric, text, date, text) IS 'Referenzpreis für Medium, Segment, Gebiet und Verbrauchsband am Stichtag mit Quelle, Stand und Kennzeichen veraltet; in die Einheit des Aufrufers umgerechnet';
COMMENT ON FUNCTION immo_tariff_portals(text, text, numeric, numeric, numeric) IS 'Links zu Vergleichsportalen aus den URL-Vorlagen; es gehen nur Postleitzahl und Verbrauch hinaus (kodiert), jede andere Klammer sperrt den Link; inaktive Portale sind gekennzeichnet';
COMMENT ON FUNCTION immo_p1c_flag(text, text, jsonb, date) IS 'Hinweis des Tarifchecks mit Schwere aus der Datenzeile der Plausibilitätsregel';
COMMENT ON FUNCTION immo_tariff_calc(integer, date, jsonb) IS 'Tarifvergleich eines Liefervertrags zum Stichtag ohne zu speichern: Jahresverbrauch, Jahreskosten, effektiver Preis, Referenzpreis, Abweichung, Einsparung, Warnstufen, Kündigungsfenster, Abschlag, Portal-Links, Urteil und Ampel';
COMMENT ON FUNCTION immo_tariff_check(integer, date, jsonb) IS 'Vertrag c8: Tarifcheck mit Speichern in tariff_checks_immo (ein Satz je Vertrag und Stichtag, wiederholbar), Prüfbefunde über die Rechtsprüfung (erledigen sich bei Entfall) und Nachführung der Kündigungsfrist';
COMMENT ON FUNCTION immo_rule_tariff_reference_stale(bigint, jsonb) IS 'Regel: Referenzpreis des Tarifchecks ist älter als die Schwelle';
COMMENT ON FUNCTION immo_rule_tariff_consumption_estimated(bigint, jsonb) IS 'Regel: Tarifcheck rechnet mit Prognosewert oder ohne Verbrauch, weil keine brauchbaren Ablesungen vorliegen';
COMMENT ON FUNCTION immo_supply_price_save(integer, jsonb) IS 'Speichert einen Preisstand eines Liefervertrags mit Gültigkeit; ein früherer offener Stand derselben Art endet am Tag davor; wiederholbar (gleicher Beginn aktualisiert)';
COMMENT ON FUNCTION immo_supply_contract_save(jsonb) IS 'Legt einen Liefervertrag an oder ändert ihn: Kopf, Versorgungsdaten (Tarifart, MaLo, MeLo, Laufzeit, Frist, Preisgarantie, Abschlag), Messstellen und Preisstände in einem Aufruf; nur genannte Felder werden geändert';
COMMENT ON FUNCTION immo_supply_contract_get(integer, date) IS 'Ein Liefervertrag mit Versorgungsdaten, Messstellen, Preisständen, Kündigungsfenster, letztem Tarifcheck und Wechselhistorie';
COMMENT ON FUNCTION immo_supply_contracts_list(jsonb) IS 'Lieferverträge einer Auswahl (Eigentümer, Haus, Medium) mit Versorger, Tarifart, Preisgarantie, Kündigungstermin und Stand des letzten Checks; nur sichtbare Eigentümer';
COMMENT ON FUNCTION immo_p1c_active_contracts(integer, integer, text, date) IS 'Laufende Lieferverträge einer Auswahl im Geltungsbereich des Benutzers';
COMMENT ON FUNCTION immo_tariff_overview(jsonb) IS 'Alle laufenden Lieferverträge mit Ampel, Einsparung, nächstem Kündigungstermin und Preisgarantie für Dashboard und Erinnerungen';
COMMENT ON FUNCTION immo_tariff_compare(integer, jsonb, jsonb) IS 'Zielfunktion der Vorlage Anbieterwechsel: vergleicht den Vertrag mit einem Angebot bei gleicher Jahresmenge (Ersparnis je Jahr und im ersten Jahr, frühester Wechseltermin, Empfehlung)';
COMMENT ON FUNCTION immo_tariff_compare(jsonb) IS 'Angebotsvergleich mit einer Nutzlast {contract_id, offer, on, special_notice}';
COMMENT ON FUNCTION immo_tariff_switch(jsonb) IS 'Vollzieht und protokolliert einen Anbieterwechsel: alter Vertrag endet am Tag davor, neuer Vertrag zum Wechseltermin, Eintrag in der Wechselhistorie, Ablese-Rundgang für den Zählerstand; vor dem frühesten Termin nur mit begründeter Sonderkündigung (IMMO_NOTICE_PERIOD)';
COMMENT ON FUNCTION immo_p1c_reminder_item(text, integer, date, text, text, jsonb) IS 'Erinnerung zu einem Liefervertrag im Format der Sammelstelle';
COMMENT ON FUNCTION immo_due_supply_notice(date, jsonb) IS 'Erinnerungsquelle: letzter Tag der Kündigung eines Liefervertrags im Vorlauf';
COMMENT ON FUNCTION immo_due_supply_price_guarantee(date, jsonb) IS 'Erinnerungsquelle: Preisgarantie eines Liefervertrags endet im Vorlauf';
COMMENT ON FUNCTION immo_due_supply_tariff(date, jsonb) IS 'Erinnerungsquelle: Tarifwarnung (rote Ampel des letzten Tarifchecks)';
COMMENT ON FUNCTION immo_p1c_rule_param(text, text) IS 'Zahl aus den Parametern einer Empfehlungsregel';
COMMENT ON FUNCTION immo_rule_supply_basic_tariff_warning(integer, jsonb) IS 'Empfehlungsregel: Grund- oder Ersatzversorgung, Sondertarif prüfen (nur mit Referenzpreis)';
COMMENT ON FUNCTION immo_rule_supply_price_above_reference(integer, jsonb) IS 'Empfehlungsregel: Preis liegt über dem Referenzpreis um mehr als die Schwelle';
COMMENT ON FUNCTION immo_rule_supply_price_guarantee_ending(integer, jsonb) IS 'Empfehlungsregel: Preisgarantie endet im Vorlauf';
COMMENT ON FUNCTION immo_rule_supply_notice_date_near(integer, jsonb) IS 'Empfehlungsregel: Kündigungstermin eines Liefervertrags naht';
COMMENT ON FUNCTION immo_rule_supply_prepayment_mismatch(integer, jsonb) IS 'Empfehlungsregel: Abschlag weicht um mehr als die Schwelle von den erwarteten Jahreskosten ab';
COMMENT ON FUNCTION immo_api_get_supply_contracts(jsonb) IS 'API-Aktion (getSupplyContracts): Lieferverträge einer Auswahl {owner_id?, building_id?, medium_code?, include_ended?}; prüft zuerst das Recht';
COMMENT ON FUNCTION immo_api_get_supply_contract(jsonb) IS 'API-Aktion (getSupplyContract): ein Liefervertrag {contract_id, on?} mit Messstellen, Preisständen, Kündigungsfenster; prüft zuerst Recht und Geltungsbereich';
COMMENT ON FUNCTION immo_api_save_supply_contract(jsonb) IS 'API-Aktion (saveSupplyContract): Liefervertrag anlegen oder ändern {contract_id? oder owner_id, medium_code, valid_from; Felder; points[], prices[]}; prüft zuerst Recht und Geltungsbereich (auch der Messstellen)';
COMMENT ON FUNCTION immo_api_save_supply_price(jsonb) IS 'API-Aktion (saveSupplyPrice): Preisstand {contract_id, price_kind_code, amount, valid_from, ...}; prüft zuerst Recht und Geltungsbereich';
COMMENT ON FUNCTION immo_api_check_tariff(jsonb) IS 'API-Aktion (checkTariff): Tarifcheck {contract_id, on?, persist?, segment_code?, quantity?, unit?, ht_share?} mit Urteil, Ersparnis, Warnstufen und Portal-Links; prüft zuerst Recht und Geltungsbereich';
COMMENT ON FUNCTION immo_api_get_tariff_overview(jsonb) IS 'API-Aktion (getTariffOverview): alle laufenden Lieferverträge {owner_id?, building_id?, medium_code?, on?} mit Ampel, Einsparung und Kündigungstermin';
COMMENT ON FUNCTION immo_api_compare_tariff(jsonb) IS 'API-Aktion (compareTariff): Angebot gegen laufenden Vertrag {contract_id, offer{prices[]...}, on?}; prüft zuerst Recht und Geltungsbereich';
COMMENT ON FUNCTION immo_api_switch_supplier(jsonb) IS 'API-Aktion (switchSupplier): Anbieterwechsel vollziehen {contract_id, offer, switch_date, reason?, special_notice?}; prüft zuerst Recht (Vertrag beenden) und Geltungsbereich';
