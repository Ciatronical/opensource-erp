-- p4b-operations.sql: Paket P4, Teil B: Betreiberpflichten und Wartungskalender, Anlagen, Energieausweis und Verbrauchsschätzung, Gewährleistung, Versicherung,
-- Aufträge und Angebote, Übergabeprotokoll, Neuvermietung (Bewerber mit Löschfrist). Rechtswerte stehen in Katalogen und legal_params_immo, nicht im Code.
-- Abweichungen: Funktionen mit festem Rahmen {ok, warnings}; Fehler über immo_raise. Zählerstände aus dem Übergabeprotokoll werden gespeichert, die Plausibilität
-- und Übernahme in die Ablesungen (immo_reading_add) gibt es in diesem Stand nicht (Funktion fehlt), readings_created bleibt false.

-- A  Bedingungen und Betreiberpflichten ------------------------------------------------------------------------------------

-- Wertet applies_if einer Pflichtart aus. Rückgabe: true/false, null wenn nicht auswertbar (Daten fehlen)
CREATE OR REPLACE FUNCTION immo_applies_if(p_cond jsonb, p_building_id integer, p_asset_id integer, p_as_of date) RETURNS boolean LANGUAGE plpgsql STABLE AS $$
DECLARE
    v_n integer; v_min integer; v_types text; v_t text; v_ok boolean; v_unknown boolean := false; a assets_immo%ROWTYPE; v_water text; v_hp text;
BEGIN
    IF p_cond IS NULL OR p_cond = '{}'::jsonb THEN RETURN true; END IF;
    IF jsonb_exists(p_cond, 'min_dwellings') THEN
        IF p_building_id IS NULL THEN v_unknown := true;
        ELSE
            SELECT COUNT(*) INTO v_n FROM units_immo u JOIN unit_types_immo t ON t.code = u.unit_type_code
             WHERE u.building_id = p_building_id AND COALESCE(t.counts_as_dwelling, false) AND u.valid_from <= p_as_of AND (u.valid_to IS NULL OR u.valid_to >= p_as_of);
            v_min := (p_cond ->> 'min_dwellings')::integer;
            IF v_n < v_min THEN RETURN false; END IF;
        END IF;
    END IF;
    IF jsonb_exists(p_cond, 'requires_asset_type') THEN
        v_types := p_cond ->> 'requires_asset_type';
        IF p_building_id IS NULL AND p_asset_id IS NULL THEN v_unknown := true;
        ELSE
            v_ok := false;
            FOREACH v_t IN ARRAY string_to_array(v_types, '|') LOOP
                IF EXISTS (SELECT 1 FROM assets_immo x WHERE x.asset_type_code = v_t AND (x.id = p_asset_id OR x.building_id = p_building_id) AND x.valid_from <= p_as_of AND (x.valid_to IS NULL OR x.valid_to >= p_as_of)) THEN v_ok := true; END IF;
            END LOOP;
            IF NOT v_ok THEN RETURN false; END IF;
        END IF;
    END IF;
    IF jsonb_exists(p_cond, 'water_based') OR jsonb_exists(p_cond, 'not_heat_pump') THEN
        IF p_asset_id IS NULL THEN v_unknown := true;
        ELSE
            SELECT * INTO a FROM assets_immo WHERE id = p_asset_id;
            v_water := a.specs ->> 'water_based'; v_hp := a.specs ->> 'heat_pump';
            IF jsonb_exists(p_cond, 'water_based') AND v_water IS NULL THEN v_unknown := true;
            ELSIF jsonb_exists(p_cond, 'water_based') AND v_water::boolean <> (p_cond ->> 'water_based')::boolean THEN RETURN false; END IF;
            IF jsonb_exists(p_cond, 'not_heat_pump') AND v_hp IS NULL THEN v_unknown := true;
            ELSIF jsonb_exists(p_cond, 'not_heat_pump') AND (v_hp::boolean AND (p_cond ->> 'not_heat_pump')::boolean) THEN RETURN false; END IF;
        END IF;
    END IF;
    IF v_unknown THEN RETURN NULL; END IF;
    RETURN true;
END
$$;

-- Fällige Betreiberpflichten (Kalender). Rechenweg nach Entwurf 60 c1; schreibt nichts.
CREATE OR REPLACE FUNCTION immo_obligations_due(p_as_of date DEFAULT CURRENT_DATE, p_building_id integer DEFAULT NULL, p_horizon_days integer DEFAULT 365) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
DECLARE
    o record; t obligation_types_immo%ROWTYPE; a assets_immo%ROWTYPE; v_items jsonb := '[]'::jsonb; v_warn jsonb := '[]'::jsonb;
    v_applies boolean; v_int integer; v_basis date; v_due date; v_src text; v_state text; v_reason text; v_lead integer; v_last date; v_rec record; v_alt boolean; v_region text;
    v_cnt jsonb; v_bld integer; v_m integer; v_d integer; v_y integer; v_cand date; v_mun text;
BEGIN
    IF p_building_id IS NOT NULL AND NOT EXISTS (SELECT 1 FROM buildings_immo WHERE id = p_building_id) THEN PERFORM immo_raise('building_not_found', 'Haus nicht gefunden', jsonb_build_object('building_id', p_building_id)); END IF;
    FOR o IN SELECT ob.* FROM obligations_immo ob LEFT JOIN assets_immo ax ON ax.id = ob.asset_id
              WHERE ob.status_code = 'active' AND ob.valid_from <= p_as_of AND (ob.valid_to IS NULL OR ob.valid_to >= p_as_of)
                AND (p_building_id IS NULL OR COALESCE(ob.building_id, ax.building_id, (SELECT un.building_id FROM units_immo un WHERE un.id = ob.unit_id)) = p_building_id) ORDER BY ob.id
    LOOP
        SELECT * INTO t FROM obligation_types_immo WHERE code = o.obligation_type_code;
        IF NOT FOUND OR t.valid_from > p_as_of OR (t.valid_to IS NOT NULL AND t.valid_to < p_as_of) OR (t.status_code = 'repealed' AND t.valid_to < p_as_of) THEN CONTINUE; END IF;
        v_bld := COALESCE(o.building_id, (SELECT x.building_id FROM assets_immo x WHERE x.id = o.asset_id), (SELECT un.building_id FROM units_immo un WHERE un.id = o.unit_id));
        -- 1. Gebiet
        IF t.region_code IS NOT NULL THEN
            SELECT municipality_code INTO v_mun FROM buildings_immo WHERE id = v_bld;
            IF v_mun IS NULL OR NOT (t.region_code = ANY (immo_region_chain(v_mun))) THEN CONTINUE; END IF;
        END IF;
        -- 2. Bedingung
        v_applies := immo_applies_if(t.applies_if, v_bld, o.asset_id, p_as_of);
        IF v_applies IS FALSE THEN CONTINUE; END IF;
        v_reason := NULL; v_due := NULL; v_src := 'computed';
        v_int := COALESCE(o.interval_months, t.interval_months);
        SELECT MAX(r.done_on) INTO v_last FROM obligation_records_immo r WHERE r.obligation_id = o.id AND r.result_code <> 'skipped';
        v_last := COALESCE(v_last, o.last_done_on);
        -- 3. Alternativintervall nach dem letzten Messwert (alt_when: {key, op, value})
        IF t.interval_months_alt IS NOT NULL AND jsonb_exists(t.applies_if, 'alt_when') THEN
            SELECT r.measured_values INTO v_rec FROM obligation_records_immo r WHERE r.obligation_id = o.id ORDER BY r.done_on DESC, r.id DESC LIMIT 1;
            IF v_rec.measured_values IS NOT NULL THEN
                v_alt := CASE t.applies_if -> 'alt_when' ->> 'op' WHEN 'gte' THEN (v_rec.measured_values ->> (t.applies_if -> 'alt_when' ->> 'key'))::numeric >= (t.applies_if -> 'alt_when' ->> 'value')::numeric
                                                                  WHEN 'gt' THEN (v_rec.measured_values ->> (t.applies_if -> 'alt_when' ->> 'key'))::numeric > (t.applies_if -> 'alt_when' ->> 'value')::numeric ELSE false END;
                IF COALESCE(v_alt, false) THEN v_int := t.interval_months_alt; END IF;
            END IF;
        END IF;
        -- 4. Fälligkeit; due_basis 'unknown' = Termin unbekannt (kein erfundenes Datum), bis eine Erledigung oder ein Handtermin eingetragen ist
        IF o.due_basis = 'unknown' AND v_last IS NULL AND o.next_due_on IS NULL AND t.schedule_kind_code = 'from_last_done' THEN
            v_reason := 'DATE_UNKNOWN';
        ELSIF o.next_due_on IS NOT NULL AND (o.due_basis = 'manual' OR t.schedule_kind_code IN ('one_off_event', 'per_notice')) THEN
            v_due := o.next_due_on; v_src := CASE WHEN o.due_basis = 'manual' THEN 'manual' ELSE 'event' END;
        ELSIF t.schedule_kind_code = 'from_last_done' THEN
            IF v_int IS NULL THEN v_reason := 'MISSING_INTERVAL';
            ELSE v_due := CASE WHEN v_last IS NULL THEN o.valid_from ELSE immo_add_months(v_last, v_int) END; END IF;
        ELSIF t.schedule_kind_code = 'from_installation' THEN
            IF o.asset_id IS NULL THEN v_reason := 'NO_EVENT'; ELSE
                SELECT * INTO a FROM assets_immo WHERE id = o.asset_id;
                v_basis := COALESCE(a.installed_on, a.commissioned_on, a.valid_from);
                IF EXISTS (SELECT 1 FROM obligation_records_immo r WHERE r.obligation_id = o.id AND r.result_code IN ('passed', 'passed_with_findings')) AND t.applies_if ->> 'repeat' = 'false' THEN CONTINUE; END IF;
                IF t.cutoff_before_on IS NOT NULL AND v_basis < t.cutoff_before_on THEN v_due := t.cutoff_due_on;
                ELSIF v_int IS NULL THEN v_reason := 'MISSING_INTERVAL';
                ELSE v_due := immo_add_months(v_basis, v_int + COALESCE(t.grace_months, 0)); END IF;
            END IF;
        ELSIF t.schedule_kind_code = 'fixed_date' THEN
            IF v_last IS NOT NULL THEN CONTINUE; END IF;
            v_due := t.fixed_due_on; IF v_due IS NULL THEN v_reason := 'MISSING_INTERVAL'; END IF;
        ELSIF t.schedule_kind_code = 'one_off_event' THEN
            v_due := o.next_due_on; IF v_due IS NULL THEN v_reason := 'NO_EVENT'; END IF;
        ELSIF t.schedule_kind_code IN ('annual_anchor', 'seasonal') THEN
            v_m := COALESCE(o.anchor_month, NULL); v_d := COALESCE(o.anchor_day, 1);
            IF v_m IS NULL THEN v_reason := 'MISSING_INTERVAL'; ELSE
                v_y := EXTRACT(year FROM p_as_of)::integer; v_cand := make_date(v_y, v_m, LEAST(v_d, 28));
                IF v_cand < p_as_of THEN v_cand := make_date(v_y + 1, v_m, LEAST(v_d, 28)); END IF;
                v_due := v_cand;
            END IF;
        ELSIF t.schedule_kind_code = 'per_notice' THEN
            SELECT MAX(r.next_due_on) INTO v_due FROM obligation_records_immo r WHERE r.obligation_id = o.id;
            v_due := COALESCE(v_due, o.next_due_on); IF v_due IS NULL THEN v_reason := 'NO_NOTICE'; END IF;
        ELSIF t.schedule_kind_code = 'from_calibration_year' THEN
            v_reason := 'NO_EVENT'; v_due := o.next_due_on; IF v_due IS NOT NULL THEN v_reason := NULL; v_src := 'event'; END IF;
        ELSE
            v_reason := 'MISSING_INTERVAL';
        END IF;
        v_lead := COALESCE(o.lead_days, t.lead_days, 0);
        IF v_due IS NULL OR v_applies IS NULL THEN
            v_state := 'unknown'; v_reason := COALESCE(v_reason, 'APPLICABILITY_UNKNOWN');
            IF v_applies IS NULL THEN v_warn := v_warn || jsonb_build_object('code', 'APPLICABILITY_UNKNOWN', 'params', jsonb_build_object('obligation_id', o.id)); END IF;
        ELSIF v_due < p_as_of THEN v_state := 'overdue';
        ELSIF v_due - v_lead <= p_as_of THEN v_state := 'due';
        ELSIF v_due <= p_as_of + p_horizon_days THEN v_state := 'upcoming';
        ELSE CONTINUE; END IF;
        v_items := v_items || jsonb_build_object('obligation_id', o.id, 'type_code', o.obligation_type_code, 'name', t.name, 'building_id', v_bld, 'asset_id', o.asset_id, 'unit_id', o.unit_id,
            'due_on', v_due, 'days_left', CASE WHEN v_due IS NULL THEN NULL ELSE v_due - p_as_of END, 'state', v_state, 'reason', v_reason, 'lead_days', v_lead, 'last_done_on', v_last, 'source', v_src,
            'is_mandatory', t.is_mandatory, 'legal_ref', t.legal_ref, 'recoverable', COALESCE(o.is_recoverable, t.recoverable_default), 'betrkv_no', t.betrkv_no, 'vendor_id', o.vendor_id, 'responsible_party_id', o.responsible_party_id);
    END LOOP;
    SELECT jsonb_build_object('overdue', COUNT(*) FILTER (WHERE x ->> 'state' = 'overdue'), 'due', COUNT(*) FILTER (WHERE x ->> 'state' = 'due'),
                              'upcoming', COUNT(*) FILTER (WHERE x ->> 'state' = 'upcoming'), 'unknown', COUNT(*) FILTER (WHERE x ->> 'state' = 'unknown')) INTO v_cnt FROM jsonb_array_elements(v_items) x;
    SELECT COALESCE(jsonb_agg(x ORDER BY (x ->> 'due_on')::date NULLS LAST, x ->> 'state'), '[]'::jsonb) INTO v_items FROM jsonb_array_elements(v_items) x;
    RETURN jsonb_build_object('ok', true, 'as_of', p_as_of, 'horizon_days', p_horizon_days, 'counts', v_cnt, 'items', v_items, 'warnings', v_warn);
END
$$;

-- Erledigung einer Pflicht in einer Transaktion: Zeile in obligation_records, Nachführung von last_done_on und next_due_on, optional Auftrag bei Mängeln.
-- p_options: next_due_on, measured_values, ap_id, cost_amount, create_work_order, proof_document_id, vendor_id
CREATE OR REPLACE FUNCTION immo_obligation_record(p_obligation_id integer, p_done_on date, p_result_code text, p_options jsonb DEFAULT '{}') RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE
    o obligations_immo%ROWTYPE; t obligation_types_immo%ROWTYPE; v_rid integer; v_next date; v_wo integer; v_item jsonb; v_trade text; v_bld integer; v_opt jsonb := COALESCE(p_options, '{}'::jsonb);
BEGIN
    SELECT * INTO o FROM obligations_immo WHERE id = p_obligation_id;
    IF NOT FOUND THEN PERFORM immo_raise('obligation_not_found', 'Pflicht nicht gefunden', jsonb_build_object('obligation_id', p_obligation_id)); END IF;
    IF o.status_code = 'ended' THEN PERFORM immo_raise('obligation_ended', 'Die Pflicht ist beendet', jsonb_build_object('obligation_id', p_obligation_id)); END IF;
    IF p_done_on IS NULL OR p_done_on > CURRENT_DATE + 1 THEN PERFORM immo_raise('future_date', 'Das Erledigungsdatum liegt in der Zukunft', jsonb_build_object('done_on', p_done_on)); END IF;
    IF NOT EXISTS (SELECT 1 FROM obligation_results_immo WHERE code = p_result_code) THEN PERFORM immo_raise('param', 'Unbekanntes Ergebnis', jsonb_build_object('result_code', p_result_code)); END IF;
    SELECT * INTO t FROM obligation_types_immo WHERE code = o.obligation_type_code;
    v_next := immo_pj_date(v_opt, 'next_due_on');
    -- nächste Fälligkeit nach c1 nachrechnen (ohne Handeintrag zu überschreiben), sonst Plakette/Bescheid aus den Optionen
    IF v_next IS NULL AND COALESCE(o.due_basis, '') <> 'manual' AND t.schedule_kind_code IN ('from_last_done') AND COALESCE(o.interval_months, t.interval_months) IS NOT NULL AND p_result_code <> 'skipped' THEN
        v_next := immo_add_months(p_done_on, COALESCE(o.interval_months, t.interval_months));
    END IF;
    IF immo_pj_bool(v_opt, 'create_work_order', false) AND p_result_code IN ('failed', 'passed_with_findings') THEN
        v_bld := COALESCE(o.building_id, (SELECT x.building_id FROM assets_immo x WHERE x.id = o.asset_id));
        v_trade := (SELECT at.group_code FROM assets_immo x JOIN asset_types_immo at ON at.code = x.asset_type_code WHERE x.id = o.asset_id);
        INSERT INTO work_orders_immo (title, kind_code, trade_code, status_code, building_id, unit_id, asset_id, obligation_id, vendor_id, cost_bearer_code, valid_from)
        VALUES ('Mangel aus Prüfung: ' || t.name, 'repair', (SELECT code FROM trades_immo WHERE code = v_trade), (SELECT code FROM work_order_statuses_immo ORDER BY sort LIMIT 1), v_bld, o.unit_id, o.asset_id, p_obligation_id, o.vendor_id, 'landlord', p_done_on)
        RETURNING id INTO v_wo;
    END IF;
    INSERT INTO obligation_records_immo (obligation_id, due_on, done_on, result_code, measured_values, next_due_on, vendor_id, proof_document_id, work_order_id, ap_id, cost_amount, source_code)
    VALUES (p_obligation_id, o.next_due_on, p_done_on, p_result_code, v_opt -> 'measured_values', v_next, COALESCE(immo_pj_int(v_opt, 'vendor_id'), o.vendor_id), immo_pj_int(v_opt, 'proof_document_id'),
            v_wo, immo_pj_int(v_opt, 'ap_id'), immo_p4_num(v_opt, 'cost_amount'), 'manual') RETURNING id INTO v_rid;
    UPDATE obligations_immo SET last_done_on = GREATEST(COALESCE(last_done_on, p_done_on), p_done_on) WHERE id = p_obligation_id AND p_result_code <> 'skipped';
    IF v_next IS NOT NULL THEN UPDATE obligations_immo SET next_due_on = v_next WHERE id = p_obligation_id; END IF;
    PERFORM immo_process_signal('obligation.done', 'obligation', p_obligation_id::bigint, jsonb_build_object('record_id', v_rid, 'result_code', p_result_code, 'done_on', p_done_on));
    RETURN jsonb_build_object('ok', true, 'record_id', v_rid, 'next_due_on', COALESCE(v_next, (SELECT next_due_on FROM obligations_immo WHERE id = p_obligation_id)), 'work_order_id', v_wo, 'warnings', '[]'::jsonb);
END
$$;

-- Vorschläge für Pflichten aus dem Anlagentyp (is_default), prüft applies_if; legt nichts an
CREATE OR REPLACE FUNCTION immo_asset_obligations_propose(p_asset_id integer) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
DECLARE a assets_immo%ROWTYPE; v_p jsonb;
BEGIN
    SELECT * INTO a FROM assets_immo WHERE id = p_asset_id;
    IF NOT FOUND THEN PERFORM immo_raise('asset_not_found', 'Anlage nicht gefunden', jsonb_build_object('asset_id', p_asset_id)); END IF;
    SELECT COALESCE(jsonb_agg(jsonb_build_object('type_code', ao.obligation_type_code, 'name', t.name, 'interval_months', t.interval_months, 'schedule_kind_code', t.schedule_kind_code,
              'already_exists', EXISTS (SELECT 1 FROM obligations_immo o WHERE o.asset_id = p_asset_id AND o.obligation_type_code = ao.obligation_type_code AND o.status_code <> 'ended'),
              'applies', immo_applies_if(t.applies_if, a.building_id, p_asset_id, CURRENT_DATE)) ORDER BY ao.sort, ao.obligation_type_code), '[]'::jsonb) INTO v_p
      FROM asset_type_obligations_immo ao JOIN obligation_types_immo t ON t.code = ao.obligation_type_code
     WHERE ao.asset_type_code = a.asset_type_code AND ao.is_default AND t.active;
    RETURN jsonb_build_object('ok', true, 'asset_id', p_asset_id, 'proposals', v_p, 'warnings', '[]'::jsonb);
END
$$;

-- B  Energie: Verbrauchsschätzung (inoffiziell), Ausweisstatus, Anzeigepflichtangaben -----------------------------------------

-- Überschlägiger, inoffizieller Verbrauchskennwert (Entwurf 60 c3). p_inputs: Liste von Perioden oder Objekt {periods, living_area_m2, hot_water_kind_code, basement_heated, apply_vacancy}.
-- Jedes Ergebnis trägt is_unofficial = true und den Hinweistext. Rechtswerte: legal_params_immo (energy.*), Faktoren: energy_source_factors_immo, Klimafaktoren je Postleitzahl.
CREATE OR REPLACE FUNCTION immo_energy_estimate(p_building_id integer, p_years integer DEFAULT 3, p_inputs jsonb DEFAULT NULL, p_as_of date DEFAULT CURRENT_DATE, p_persist boolean DEFAULT true, p_scope_code text DEFAULT 'whole_building') RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE
    b buildings_immo%ROWTYPE; v_periods jsonb; v_opt jsonb := '{}'::jsonb; v_per jsonb; f energy_source_factors_immo%ROWTYPE; v_warn jsonb := '[]'::jsonb; v_reliable boolean := true;
    v_hi numeric; v_kf numeric; v_adj numeric; v_days integer; v_from date; v_to date; v_months numeric := 0; v_miss text; v_an numeric; v_an_src text; v_fac numeric; v_living numeric; v_hw text; v_flat boolean; v_flat_src text;
    v_sources jsonb := '{}'::jsonb; v_s text; v_rows jsonb := '[]'::jsonb; v_final numeric := 0; v_pe numeric := 0; v_co2 numeric := 0; v_sumE numeric; v_scale text; v_class text; v_hint numeric := 0;
    v_eid integer; v_notice text := 'Inoffizieller Verbrauchskennwert, kein Energieausweis im Sinne des Gebäudeenergiegesetzes'; v_maxend date := NULL; v_snap jsonb := '{}'::jsonb; v_tmp numeric; v_flatkwh numeric; v_keyl text; v_last_q jsonb := '{}'::jsonb;
    v_basement boolean; v_nper integer;
BEGIN
    SELECT * INTO b FROM buildings_immo WHERE id = p_building_id;
    IF NOT FOUND THEN PERFORM immo_raise('building_not_found', 'Haus nicht gefunden', jsonb_build_object('building_id', p_building_id)); END IF;
    IF p_inputs IS NOT NULL AND jsonb_typeof(p_inputs) NOT IN ('array', 'object', 'null') THEN PERFORM immo_raise('param', 'inputs muss eine Liste oder ein Objekt sein', jsonb_build_object('field', 'inputs')); END IF;
    IF p_inputs IS NULL THEN RETURN jsonb_build_object('ok', false, 'error', jsonb_build_object('code', 'NO_CONSUMPTION_SOURCE', 'params', '{}'::jsonb)); END IF;
    IF jsonb_typeof(p_inputs) = 'array' THEN v_periods := p_inputs; ELSE v_periods := COALESCE(p_inputs -> 'periods', '[]'::jsonb); v_opt := p_inputs - 'periods'; END IF;
    IF jsonb_array_length(v_periods) = 0 THEN RETURN jsonb_build_object('ok', false, 'error', jsonb_build_object('code', 'NO_CONSUMPTION_SOURCE', 'params', '{}'::jsonb)); END IF;
    -- 3. Klimafaktoren je Periode, 2. Heizwert
    FOR v_per IN SELECT x FROM jsonb_array_elements(v_periods) x LOOP
        v_from := (v_per ->> 'period_from')::date; v_to := (v_per ->> 'period_to')::date; v_days := v_to - v_from + 1;
        v_months := v_months + v_days / 30.4375; v_maxend := GREATEST(COALESCE(v_maxend, v_to), v_to);
        SELECT * INTO f FROM energy_source_factors_immo e WHERE e.energy_source_code = v_per ->> 'energy_source_code' AND e.valid_from <= p_as_of AND (e.valid_to IS NULL OR e.valid_to >= p_as_of) ORDER BY e.valid_from DESC LIMIT 1;
        IF NOT FOUND THEN RETURN jsonb_build_object('ok', false, 'error', jsonb_build_object('code', 'MISSING_FACTOR', 'params', jsonb_build_object('energy_source_code', v_per ->> 'energy_source_code'))); END IF;
        IF COALESCE((v_per ->> 'billed_on_hs')::boolean, false) THEN
            IF f.hs_to_hi_factor IS NULL THEN RETURN jsonb_build_object('ok', false, 'error', jsonb_build_object('code', 'MISSING_FACTOR', 'params', jsonb_build_object('energy_source_code', f.energy_source_code, 'field', 'hs_to_hi_factor'))); END IF;
            v_hi := (v_per ->> 'quantity')::numeric * f.hs_to_hi_factor;
        ELSIF COALESCE(v_per ->> 'measure_unit_code', 'kwh') = 'kwh' THEN v_hi := (v_per ->> 'quantity')::numeric;
        ELSE
            IF f.hi_per_unit_kwh IS NULL THEN RETURN jsonb_build_object('ok', false, 'error', jsonb_build_object('code', 'MISSING_FACTOR', 'params', jsonb_build_object('energy_source_code', f.energy_source_code, 'field', 'hi_per_unit_kwh'))); END IF;
            v_hi := (v_per ->> 'quantity')::numeric * f.hi_per_unit_kwh;
        END IF;
        -- fehlende Monate gesondert bestimmen
        SELECT string_agg(to_char(mm.m, 'YYYY-MM'), ', ') INTO v_miss FROM (SELECT DISTINCT date_trunc('month', d)::date AS m FROM generate_series(v_from, v_to, interval '1 day') d) mm
         WHERE NOT EXISTS (SELECT 1 FROM climate_factors_immo c WHERE c.zip = b.zipcode AND c.month_start = mm.m);
        IF v_miss IS NOT NULL THEN RETURN jsonb_build_object('ok', false, 'error', jsonb_build_object('code', 'MISSING_CLIMATE_FACTOR', 'params', jsonb_build_object('months', v_miss, 'zip', b.zipcode))); END IF;
        SELECT SUM(mm.w * k.kf) INTO v_kf FROM (SELECT date_trunc('month', d)::date AS m, COUNT(*)::numeric / v_days AS w FROM generate_series(v_from, v_to, interval '1 day') d GROUP BY 1) mm
          JOIN LATERAL (SELECT c.kf FROM climate_factors_immo c WHERE c.zip = b.zipcode AND c.month_start = mm.m ORDER BY c.period_months NULLS LAST LIMIT 1) k ON true;
        v_tmp := COALESCE((v_per ->> 'water_heating_kwh')::numeric, 0);
        v_adj := (v_hi - v_tmp) * v_kf + v_tmp;
        v_adj := v_adj * 365 / v_days;
        v_rows := v_rows || jsonb_build_object('energy_source_code', f.energy_source_code, 'period_from', v_from, 'period_to', v_to, 'quantity', (v_per ->> 'quantity')::numeric, 'hi_kwh', round(v_hi, 2), 'kf', round(v_kf, 4), 'annual_adjusted_kwh', round(v_adj, 2));
        v_sources := jsonb_set(v_sources, ARRAY[f.energy_source_code], to_jsonb(COALESCE((v_sources ->> f.energy_source_code)::numeric, 0) + v_adj));
        v_last_q := jsonb_set(v_last_q, ARRAY[f.energy_source_code], to_jsonb((v_per ->> 'quantity')::numeric));
        v_nper := COALESCE(v_nper, 0) + 1;
    END LOOP;
    -- Mittel je Energieträger: Summe der Jahreswerte geteilt durch die Zahl der Perioden des Trägers
    FOR v_s IN SELECT jsonb_object_keys(v_sources) LOOP
        v_sources := jsonb_set(v_sources, ARRAY[v_s], to_jsonb((v_sources ->> v_s)::numeric / (SELECT COUNT(*) FROM jsonb_array_elements(v_periods) x WHERE x ->> 'energy_source_code' = v_s)));
    END LOOP;
    -- 1. Zeitraum
    IF v_months < immo_p4_preq('energy.estimate_min_months', p_as_of) - 0.5 THEN v_reliable := false; v_warn := v_warn || jsonb_build_object('code', 'PERIOD_TOO_SHORT', 'params', jsonb_build_object('months', round(v_months, 1))); END IF;
    IF v_maxend < (p_as_of - make_interval(months => immo_p4_preq('energy.estimate_max_age_months', p_as_of)::integer)) THEN v_reliable := false; v_warn := v_warn || jsonb_build_object('code', 'DATA_TOO_OLD', 'params', jsonb_build_object('last_period_end', v_maxend)); END IF;
    v_warn := v_warn || jsonb_build_object('code', 'KF_ON_TOTAL', 'params', '{}'::jsonb);
    -- 5. Nutzfläche AN
    v_living := COALESCE(immo_p4_num(v_opt, 'living_area_m2'), immo_metric_value('living_area', p_as_of, p_building_id => p_building_id));
    SELECT bf.value_num INTO v_an FROM building_features_immo bf WHERE bf.building_id = p_building_id AND bf.feature_type_code = 'usable_floor_area_an' AND bf.valid_from <= p_as_of AND (bf.valid_to IS NULL OR bf.valid_to >= p_as_of) ORDER BY bf.valid_from DESC LIMIT 1;
    IF v_an IS NOT NULL THEN v_an_src := 'feature'; v_fac := NULL;
    ELSE
        SELECT c.net_floor_area_an INTO v_an FROM energy_certificates_immo c WHERE c.building_id = p_building_id AND COALESCE(c.scope_code, p_scope_code) = p_scope_code AND c.net_floor_area_an IS NOT NULL ORDER BY c.valid_from DESC LIMIT 1;
        IF v_an IS NOT NULL THEN v_an_src := 'certificate'; ELSE
            IF v_living IS NULL OR v_living <= 0 THEN RETURN jsonb_build_object('ok', false, 'error', jsonb_build_object('code', 'NO_LIVING_AREA', 'params', jsonb_build_object('building_id', p_building_id))); END IF;
            v_basement := COALESCE((v_opt ->> 'basement_heated')::boolean, false);
            v_fac := CASE WHEN v_basement THEN immo_p4_pnum('energy.an_factor_living_heated_basement', p_as_of) ELSE immo_p4_pnum('energy.an_factor_living', p_as_of) END;
            IF v_fac IS NULL THEN RETURN jsonb_build_object('ok', false, 'error', jsonb_build_object('code', 'MISSING_FACTOR', 'params', jsonb_build_object('field', 'an_factor_living'))); END IF;
            v_an := v_living * v_fac; v_an_src := 'living_area';
        END IF;
    END IF;
    -- 7. Warmwasser-Pauschale
    v_hw := v_opt ->> 'hot_water_kind_code';
    IF v_hw IS NOT NULL THEN
        SELECT adds_flat_rate, flat_rate_energy_source_code INTO v_flat, v_flat_src FROM hot_water_kinds_immo WHERE code = v_hw;
        IF COALESCE(v_flat, false) THEN
            IF v_flat_src IS NULL THEN v_reliable := false; v_warn := v_warn || jsonb_build_object('code', 'FLAT_RATE_SOURCE_MISSING', 'params', '{}'::jsonb);
            ELSE
                v_flatkwh := immo_p4_pnum('energy.hot_water_flat_kwh_m2', p_as_of) * v_an;
                v_sources := jsonb_set(v_sources, ARRAY[v_flat_src], to_jsonb(COALESCE((v_sources ->> v_flat_src)::numeric, 0) + v_flatkwh));
            END IF;
        END IF;
    END IF;
    -- 8. Kennwerte
    FOR v_s IN SELECT jsonb_object_keys(v_sources) LOOP
        SELECT * INTO f FROM energy_source_factors_immo e WHERE e.energy_source_code = v_s AND e.valid_from <= p_as_of AND (e.valid_to IS NULL OR e.valid_to >= p_as_of) ORDER BY e.valid_from DESC LIMIT 1;
        v_sumE := (v_sources ->> v_s)::numeric;
        v_final := v_final + v_sumE / v_an;
        IF f.pef_nren IS NULL OR f.co2_g_per_kwh IS NULL THEN v_warn := v_warn || jsonb_build_object('code', 'MISSING_FACTOR_FIELD', 'params', jsonb_build_object('energy_source_code', v_s)); v_pe := NULL; v_co2 := NULL;
        ELSE
            IF v_pe IS NOT NULL THEN v_pe := v_pe + v_sumE * f.pef_nren / v_an; v_co2 := v_co2 + v_sumE * f.co2_g_per_kwh / 1000 / v_an; END IF;
        END IF;
        v_snap := v_snap || jsonb_build_object(v_s, jsonb_build_object('pef_nren', f.pef_nren, 'co2_g_per_kwh', f.co2_g_per_kwh, 'status', f.status_code, 'valid_from', f.valid_from));
        IF f.co2_kostaufg_kg_per_kwh IS NOT NULL AND jsonb_exists(v_last_q, v_s) AND v_living > 0 THEN v_hint := v_hint + (v_last_q ->> v_s)::numeric * f.co2_kostaufg_kg_per_kwh / v_living; END IF;
    END LOOP;
    -- 9. Klasse
    SELECT s.code INTO v_scale FROM energy_scales_immo s WHERE s.usage_class_code = 'residential' AND s.valid_from <= p_as_of AND (s.valid_to IS NULL OR s.valid_to >= p_as_of) AND COALESCE(s.status_code, '') <> 'repealed' ORDER BY s.valid_from DESC LIMIT 1;
    IF p_scope_code = 'non_residential_part' THEN v_scale := NULL; v_warn := v_warn || jsonb_build_object('code', 'NON_RESIDENTIAL_SCALE_MISSING', 'params', '{}'::jsonb); END IF;
    IF v_scale IS NULL AND p_scope_code <> 'non_residential_part' THEN v_warn := v_warn || jsonb_build_object('code', 'NO_SCALE', 'params', '{}'::jsonb);
    ELSIF v_scale IS NOT NULL THEN
        SELECT c.class_code INTO v_class FROM energy_classes_immo c WHERE c.scale_code = v_scale AND (c.upper_limit_kwh_m2 IS NULL OR round(v_final, 2) <= c.upper_limit_kwh_m2) ORDER BY c.sort LIMIT 1;
    END IF;
    IF p_scope_code = 'mixed' THEN v_reliable := false; v_warn := v_warn || jsonb_build_object('code', 'MIXED_USE_UNSPLIT', 'params', '{}'::jsonb); END IF;
    -- 12. Speichern
    IF p_persist THEN
        INSERT INTO energy_estimates_immo (building_id, basis_from, basis_to, covered_months, hot_water_kind_code, living_area_m2, an_factor, an_m2, final_kwh_m2, pe_kwh_m2, co2_kg_m2, scale_code, efficiency_class_code, is_unofficial, notice_text, parameters_snapshot, result)
        VALUES (p_building_id, (SELECT MIN((x ->> 'period_from')::date) FROM jsonb_array_elements(v_periods) x), v_maxend, round(v_months)::integer, v_hw, v_living, v_fac, round(v_an, 2), round(v_final, 2), round(v_pe, 2), round(v_co2, 2),
                v_scale, v_class, true, v_notice, v_snap, jsonb_build_object('periods', v_rows, 'reliable', v_reliable)) RETURNING id INTO v_eid;
        INSERT INTO energy_estimate_inputs_immo (estimate_id, energy_source_code, period_from, period_to, quantity, measure_unit_code, billed_on_hs, hi_kwh, climate_zip, climate_factor, adjusted_kwh)
        SELECT v_eid, r ->> 'energy_source_code', (r ->> 'period_from')::date, (r ->> 'period_to')::date, (r ->> 'quantity')::numeric, COALESCE(pr ->> 'measure_unit_code', 'kwh'), COALESCE((pr ->> 'billed_on_hs')::boolean, false),
               (r ->> 'hi_kwh')::numeric, b.zipcode, (r ->> 'kf')::numeric, (r ->> 'annual_adjusted_kwh')::numeric
          FROM jsonb_array_elements(v_rows) WITH ORDINALITY q(r, i) JOIN jsonb_array_elements(v_periods) WITH ORDINALITY pp(pr, j) ON i = j;
    END IF;
    RETURN jsonb_build_object('ok', true, 'estimate_id', v_eid, 'is_unofficial', true, 'reliable', v_reliable, 'notice_key', 'immo.energy.unofficial_notice', 'notice_text', v_notice,
        'an_m2', round(v_an, 2), 'an_source', v_an_src, 'an_factor', v_fac, 'final_kwh_m2', round(v_final, 2), 'pe_kwh_m2', round(v_pe, 2), 'co2_kg_m2', round(v_co2, 2), 'scale_code', v_scale, 'efficiency_class_code', v_class,
        'per_source', (SELECT COALESCE(jsonb_agg(jsonb_build_object('energy_source_code', k, 'annual_kwh', round((v_sources ->> k)::numeric, 2), 'periods', (SELECT jsonb_agg(r) FROM jsonb_array_elements(v_rows) r WHERE r ->> 'energy_source_code' = k))), '[]'::jsonb) FROM jsonb_object_keys(v_sources) k),
        'co2_costaufg_hint_kg_per_m2_living', round(v_hint, 1), 'parameters_snapshot', v_snap, 'warnings', v_warn);
END
$$;

-- Ausweisstatus je Geltungsbereich: aktueller Ausweis, Ablauf, geforderte Art (Bedarf oder Verbrauch), fehlende Registriernummer
CREATE OR REPLACE FUNCTION immo_energy_certificate_status(p_building_id integer, p_as_of date DEFAULT CURRENT_DATE) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
DECLARE
    b buildings_immo%ROWTYPE; v_n integer; v_max numeric; v_before date; v_req text := 'free'; v_items jsonb; v_exc boolean := false;
BEGIN
    SELECT * INTO b FROM buildings_immo WHERE id = p_building_id;
    IF NOT FOUND THEN PERFORM immo_raise('building_not_found', 'Haus nicht gefunden', jsonb_build_object('building_id', p_building_id)); END IF;
    SELECT COUNT(*) INTO v_n FROM units_immo u JOIN unit_types_immo t ON t.code = u.unit_type_code WHERE u.building_id = p_building_id AND COALESCE(t.counts_as_dwelling, false) AND u.valid_from <= p_as_of AND (u.valid_to IS NULL OR u.valid_to >= p_as_of);
    v_max := immo_p4_pnum('energy.demand_cert_max_dwellings', p_as_of); v_before := COALESCE(immo_p4_pdate('energy.demand_cert_application_before', p_as_of), NULLIF(immo_p4_ptext('energy.demand_cert_application_before', p_as_of), '')::date);
    IF v_n > 0 AND v_n < v_max AND b.year_built IS NOT NULL AND v_before IS NOT NULL AND b.year_built <= EXTRACT(year FROM v_before)::integer THEN
        v_req := 'demand'; v_exc := b.year_built = EXTRACT(year FROM v_before)::integer;
    END IF;
    SELECT COALESCE(jsonb_agg(x ORDER BY x ->> 'scope_code'), '[]'::jsonb) INTO v_items FROM (
        SELECT DISTINCT ON (COALESCE(c.scope_code, '')) jsonb_build_object('certificate_id', c.id, 'scope_code', c.scope_code, 'kind_code', c.kind_code, 'valid_from', c.valid_from, 'valid_to', c.valid_to,
               'days_to_expiry', c.valid_to - p_as_of, 'expired', COALESCE(c.valid_to < p_as_of, false), 'efficiency_class_code', c.efficiency_class_code, 'registry_no_missing', c.registry_no IS NULL,
               'kind_ok', CASE WHEN v_req = 'demand' THEN c.kind_code = 'demand' ELSE true END) AS x
          FROM energy_certificates_immo c WHERE c.building_id = p_building_id AND c.valid_from <= p_as_of ORDER BY COALESCE(c.scope_code, ''), c.valid_from DESC, c.id DESC) q;
    RETURN jsonb_build_object('ok', true, 'building_id', p_building_id, 'as_of', p_as_of, 'dwellings', v_n, 'kind_required', v_req, 'kind_required_uncertain', v_exc, 'certificates', v_items,
        'has_certificate', jsonb_array_length(v_items) > 0, 'warnings', (CASE WHEN v_exc THEN jsonb_build_array(jsonb_build_object('code', 'DEMAND_CERT_DATE_UNCERTAIN', 'params', '{}'::jsonb)) ELSE '[]'::jsonb END)
            -- § 80 Abs. 3 GEG kennt eine Ausnahme (Wärmeschutzverordnung 1977 erfüllt oder später modernisiert): die Pflicht ist nur ein Hinweis, keine Feststellung
            || (CASE WHEN v_req = 'demand' THEN jsonb_build_array(jsonb_build_object('code', 'DEMAND_CERT_EXCEPTION_CHECK', 'params', '{}'::jsonb)) ELSE '[]'::jsonb END));
END
$$;

-- Pflichtangaben der Anzeige nach § 87 GEG aus dem verknüpften Ausweis; schreibt das Abbild nach listings_immo
CREATE OR REPLACE FUNCTION immo_listing_energy_disclosure(p_listing_id integer) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE
    l listings_immo%ROWTYPE; c energy_certificates_immo%ROWTYPE; v_f jsonb := '{}'::jsonb; v_miss jsonb := '[]'::jsonb; v_res boolean; v_main text; v_bld integer;
BEGIN
    SELECT * INTO l FROM listings_immo WHERE id = p_listing_id;
    IF NOT FOUND THEN PERFORM immo_raise('listing_not_found', 'Inserat nicht gefunden', jsonb_build_object('listing_id', p_listing_id)); END IF;
    IF l.energy_certificate_id IS NULL THEN
        RETURN jsonb_build_object('ok', true, 'complete', false, 'fields', '{}'::jsonb, 'missing', jsonb_build_array('energy_certificate'), 'text', NULL, 'warnings', '[]'::jsonb);
    END IF;
    SELECT * INTO c FROM energy_certificates_immo WHERE id = l.energy_certificate_id;
    v_res := COALESCE((SELECT t.usage_class_code = 'residential' FROM units_immo u JOIN unit_types_immo t ON t.code = u.unit_type_code WHERE u.id = l.unit_id), true);
    SELECT string_agg(k.energy_source_code, ', ' ORDER BY k.energy_source_code) INTO v_main FROM energy_certificate_carriers_immo k WHERE k.energy_certificate_id = c.id AND k.is_main;
    v_f := jsonb_build_object('kind_code', c.kind_code, 'main_energy_sources', v_main);
    IF c.kind_code IS NULL THEN v_miss := v_miss || to_jsonb('kind_code'::text); END IF;
    IF v_main IS NULL THEN v_miss := v_miss || to_jsonb('main_energy_sources'::text); END IF;
    IF v_res THEN
        v_f := v_f || jsonb_build_object('final_energy_kwh_m2', c.final_energy_kwh_m2, 'building_year', c.building_year, 'efficiency_class_code', c.efficiency_class_code);
        IF c.final_energy_kwh_m2 IS NULL THEN v_miss := v_miss || to_jsonb('final_energy_kwh_m2'::text); END IF;
        IF c.building_year IS NULL THEN v_miss := v_miss || to_jsonb('building_year'::text); END IF;
        IF c.efficiency_class_code IS NULL THEN v_miss := v_miss || to_jsonb('efficiency_class_code'::text); END IF;
    ELSE
        v_f := v_f || jsonb_build_object('final_energy_heat_kwh_m2', c.final_energy_heat_kwh_m2, 'final_energy_electricity_kwh_m2', c.final_energy_electricity_kwh_m2);
        IF c.final_energy_heat_kwh_m2 IS NULL THEN v_miss := v_miss || to_jsonb('final_energy_heat_kwh_m2'::text); END IF;
        IF c.final_energy_electricity_kwh_m2 IS NULL THEN v_miss := v_miss || to_jsonb('final_energy_electricity_kwh_m2'::text); END IF;
    END IF;
    UPDATE listings_immo SET energy_disclosure = v_f, energy_disclosure_complete = (jsonb_array_length(v_miss) = 0) WHERE id = p_listing_id;
    RETURN jsonb_build_object('ok', true, 'complete', jsonb_array_length(v_miss) = 0, 'fields', v_f, 'missing', v_miss,
        'text', CASE WHEN jsonb_array_length(v_miss) = 0 THEN concat_ws(', ', 'Energieausweis: ' || c.kind_code, CASE WHEN v_res THEN 'Endenergie ' || c.final_energy_kwh_m2 || ' kWh/(m²a)' END, 'Energieträger ' || v_main,
                                                                              CASE WHEN v_res THEN 'Baujahr ' || c.building_year END, CASE WHEN v_res THEN 'Klasse ' || c.efficiency_class_code END) END,
        'warnings', CASE WHEN jsonb_array_length(v_miss) > 0 THEN jsonb_build_array(jsonb_build_object('code', 'LISTING-EPC-DISCLOSURE', 'params', jsonb_build_object('missing', v_miss))) ELSE '[]'::jsonb END);
END
$$;

-- C  Gewährleistung und Versicherung -------------------------------------------------------------------------------------

CREATE OR REPLACE FUNCTION immo_warranty_deadlines(p_as_of date DEFAULT CURRENT_DATE, p_horizon_days integer DEFAULT 365) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
DECLARE v_lead integer; v_items jsonb;
BEGIN
    SELECT COALESCE(lead_days, 90) INTO v_lead FROM obligation_types_immo WHERE code = 'warranty_expiry';
    SELECT COALESCE(jsonb_agg(x ORDER BY (x ->> 'ends_on')::date), '[]'::jsonb) INTO v_items FROM (
        SELECT jsonb_build_object('warranty_id', w.id, 'building_id', w.building_id, 'unit_id', w.unit_id, 'asset_id', w.asset_id, 'trade_code', w.trade_code, 'description', w.description, 'vendor_id', w.vendor_id,
               'ends_on', COALESCE(w.extended_to, w.valid_to), 'days_left', COALESCE(w.extended_to, w.valid_to) - p_as_of,
               'state', CASE WHEN COALESCE(w.extended_to, w.valid_to) < p_as_of THEN 'expired' WHEN COALESCE(w.extended_to, w.valid_to) - v_lead <= p_as_of THEN 'due' ELSE 'upcoming' END,
               'reminder_due', COALESCE(w.extended_to, w.valid_to) - v_lead <= p_as_of AND w.reminded_at IS NULL, 'status_code', w.status_code) AS x
          FROM warranties_immo w WHERE w.status_code IN ('running', 'defect_notified', 'extended') AND COALESCE(w.extended_to, w.valid_to) IS NOT NULL
           AND COALESCE(w.extended_to, w.valid_to) <= p_as_of + p_horizon_days) q;
    RETURN jsonb_build_object('ok', true, 'as_of', p_as_of, 'lead_days', v_lead, 'items', v_items, 'warnings', '[]'::jsonb);
END
$$;

CREATE OR REPLACE FUNCTION immo_insurance_deadlines(p_as_of date DEFAULT CURRENT_DATE, p_horizon_days integer DEFAULT 365) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
DECLARE v_items jsonb := '[]'::jsonb; i record; v_due date; v_notice date; v_y integer; v_months integer; v_comm boolean; v_warn jsonb := '[]'::jsonb;
BEGIN
    FOR i IN SELECT p.*, c.notice_months, c.title FROM insurance_policies_immo p JOIN contracts_immo c ON c.id = p.contract_id WHERE (c.valid_to IS NULL OR c.valid_to >= p_as_of) ORDER BY p.contract_id LOOP
        IF i.main_due_month IS NULL THEN CONTINUE; END IF;
        v_y := EXTRACT(year FROM p_as_of)::integer; v_due := make_date(v_y, i.main_due_month, LEAST(COALESCE(i.main_due_day, 1), 28));
        IF v_due < p_as_of THEN v_due := make_date(v_y + 1, i.main_due_month, LEAST(COALESCE(i.main_due_day, 1), 28)); END IF;
        v_months := COALESCE(i.notice_months, 3); v_notice := (v_due - make_interval(months => v_months))::date;
        v_comm := EXISTS (SELECT 1 FROM contract_objects_immo co JOIN units_immo u ON u.id = co.unit_id OR u.building_id = co.building_id JOIN unit_types_immo t ON t.code = u.unit_type_code
                           WHERE co.contract_id = i.contract_id AND t.usage_class_code = 'commercial');
        IF v_notice <= p_as_of + p_horizon_days THEN
            v_items := v_items || jsonb_build_object('contract_id', i.contract_id, 'title', i.title, 'branch_code', i.branch_code, 'policy_no', i.policy_no, 'main_due_on', v_due, 'notice_by', v_notice,
                'notice_days_left', v_notice - p_as_of, 'special_notice_after_claim_months', 1,
                'usage_not_notified', v_comm AND COALESCE(i.usage_declared, '') !~* '(gewerb|commercial)');
        END IF;
        IF v_comm AND COALESCE(i.usage_declared, '') !~* '(gewerb|commercial)' THEN v_warn := v_warn || jsonb_build_object('code', 'USAGE_NOT_NOTIFIED', 'params', jsonb_build_object('contract_id', i.contract_id)); END IF;
    END LOOP;
    RETURN jsonb_build_object('ok', true, 'as_of', p_as_of, 'items', v_items, 'warnings', v_warn);
END
$$;

-- D  Aufträge, Übergabe, Neuvermietung ---------------------------------------------------------------------------------

-- Angebot annehmen: andere Angebote des Auftrags werden abgelehnt, Auftrag auf approved mit Anbieter und Budget; Warnung bei Überschreitung
CREATE OR REPLACE FUNCTION immo_quote_accept(p_quote_id integer, p_rejected_reason text DEFAULT NULL) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE q quotes_immo%ROWTYPE; v_warn jsonb := '[]'::jsonb; v_budget numeric; v_appr text;
BEGIN
    SELECT * INTO q FROM quotes_immo WHERE id = p_quote_id;
    IF NOT FOUND THEN PERFORM immo_raise('quote_not_found', 'Angebot nicht gefunden', jsonb_build_object('quote_id', p_quote_id)); END IF;
    IF EXISTS (SELECT 1 FROM quotes_immo o WHERE o.work_order_id = q.work_order_id AND o.is_accepted AND o.id <> p_quote_id) THEN
        UPDATE quotes_immo SET is_accepted = false WHERE work_order_id = q.work_order_id AND is_accepted AND id <> p_quote_id;
    END IF;
    UPDATE quotes_immo SET is_accepted = true, accepted_on = CURRENT_DATE, rejected_reason = NULL WHERE id = p_quote_id;
    UPDATE quotes_immo SET is_accepted = false, rejected_reason = COALESCE(p_rejected_reason, 'anderes Angebot angenommen') WHERE work_order_id = q.work_order_id AND id <> p_quote_id;
    SELECT budget_amount INTO v_budget FROM work_orders_immo WHERE id = q.work_order_id;
    SELECT code INTO v_appr FROM work_order_statuses_immo WHERE code = 'approved';
    UPDATE work_orders_immo SET vendor_id = q.vendor_id, budget_amount = COALESCE(q.net_amount, budget_amount), status_code = COALESCE(v_appr, status_code), approved_on = CURRENT_DATE WHERE id = q.work_order_id;
    IF v_budget IS NOT NULL AND q.net_amount IS NOT NULL AND q.net_amount > v_budget THEN v_warn := v_warn || jsonb_build_object('code', 'OVER_BUDGET', 'params', jsonb_build_object('budget', v_budget, 'quote', q.net_amount)); END IF;
    RETURN jsonb_build_object('ok', true, 'quote_id', p_quote_id, 'work_order_id', q.work_order_id, 'warnings', v_warn);
END
$$;

-- Übergabeprotokoll in einer Transaktion (Entwurf 60 c4). Zählerstände werden gespeichert; die Übernahme in die Ablesungen ist in diesem Stand nicht verdrahtet.
CREATE OR REPLACE FUNCTION immo_handover_create(p_unit_id integer, p_kind_code text, p_handover_on date, p_contract_id integer DEFAULT NULL, p_party_id integer DEFAULT NULL,
    p_attendees jsonb DEFAULT '[]', p_items jsonb DEFAULT '[]', p_readings jsonb DEFAULT '[]', p_keys jsonb DEFAULT '[]', p_options jsonb DEFAULT '{}') RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE
    k handover_kinds_immo%ROWTYPE; u units_immo%ROWTYPE; v_hid integer; v_it jsonb; v_did integer; v_defs jsonb := '[]'::jsonb; v_cond boolean; v_kid integer; v_issued integer := 0; v_ret integer := 0; v_miss jsonb := '[]'::jsonb;
    v_warn jsonb := '[]'::jsonb; v_reg date; v_rd jsonb; v_reads jsonb := '[]'::jsonb; v_opt jsonb := COALESCE(p_options, '{}'::jsonb); v_stat text; v_returned integer[] := ARRAY[]::integer[]; v_key jsonb; v_occ text; v_cat text;
BEGIN
    SELECT * INTO u FROM units_immo WHERE id = p_unit_id;
    IF NOT FOUND THEN PERFORM immo_raise('unit_not_found', 'Wohnung nicht gefunden', jsonb_build_object('unit_id', p_unit_id)); END IF;
    SELECT * INTO k FROM handover_kinds_immo WHERE code = p_kind_code;
    IF NOT FOUND THEN PERFORM immo_raise('kind_not_found', 'Übergabeart nicht gefunden', jsonb_build_object('kind_code', p_kind_code)); END IF;
    IF p_handover_on IS NULL THEN PERFORM immo_raise('param', 'Übergabedatum fehlt', jsonb_build_object('field', 'handover_on')); END IF;
    IF p_contract_id IS NOT NULL AND NOT EXISTS (SELECT 1 FROM contract_objects_immo co WHERE co.contract_id = p_contract_id AND co.unit_id = p_unit_id AND co.valid_from <= p_handover_on AND (co.valid_to IS NULL OR co.valid_to >= p_handover_on)) THEN
        PERFORM immo_raise('contract_unit_mismatch', 'Die Wohnung gehört am Übergabetag nicht zu diesem Vertrag', jsonb_build_object('contract_id', p_contract_id, 'unit_id', p_unit_id));
    END IF;
    IF EXISTS (SELECT 1 FROM handovers_immo h WHERE h.unit_id = p_unit_id AND h.kind_code = p_kind_code AND h.handover_on = p_handover_on AND h.status_code <> 'void') THEN
        PERFORM immo_raise('duplicate_handover', 'Für diese Wohnung gibt es am selben Tag schon eine Übergabe dieser Art', jsonb_build_object('unit_id', p_unit_id, 'kind_code', p_kind_code));
    END IF;
    v_stat := CASE WHEN immo_pj_bool(v_opt, 'complete', false) THEN 'completed' ELSE 'draft' END;
    v_reg := CASE WHEN k.registration_notice_required THEN p_handover_on + COALESCE(k.registration_days, 14) END;
    INSERT INTO handovers_immo (unit_id, contract_id, kind_code, status_code, handover_on, party_id, registration_due_on) VALUES (p_unit_id, p_contract_id, p_kind_code, v_stat, p_handover_on, p_party_id, v_reg) RETURNING id INTO v_hid;
    INSERT INTO handover_attendees_immo (handover_id, party_id, name, role_type_code) SELECT v_hid, immo_pj_int(a, 'party_id'), a ->> 'name', a ->> 'role_type_code' FROM jsonb_array_elements(COALESCE(p_attendees, '[]'::jsonb)) a;
    FOR v_it IN SELECT x FROM jsonb_array_elements(COALESCE(p_items, '[]'::jsonb)) x LOOP
        INSERT INTO handover_items_immo (handover_id, room_id, element_code, condition_code, description, claimed_from_tenant, estimated_cost, sort)
        VALUES (v_hid, immo_pj_int(v_it, 'room_id'), v_it ->> 'element_code', v_it ->> 'condition_code', v_it ->> 'description', COALESCE((v_it ->> 'claimed_from_tenant')::boolean, false), immo_p4_num(v_it, 'estimated_cost'),
                (SELECT COALESCE(MAX(sort), 0) + 10 FROM handover_items_immo WHERE handover_id = v_hid)) RETURNING id INTO v_kid;
        SELECT COALESCE(is_defect, false) INTO v_cond FROM element_conditions_immo WHERE code = v_it ->> 'condition_code';
        IF COALESCE(v_cond, false) AND immo_pj_bool(v_opt, 'create_defects', false) THEN
            v_cat := COALESCE(v_it ->> 'defect_category_code', 'other');
            INSERT INTO defects_immo (unit_id, building_id, contract_id, reported_on, category_code, title, description, cost_bearer_code, status_code)
            VALUES (p_unit_id, u.building_id, p_contract_id, p_handover_on, v_cat, COALESCE(v_it ->> 'element_code', 'Mangel') || ' (Übergabe)', v_it ->> 'description', 'to_clarify', (SELECT code FROM defect_statuses_immo ORDER BY sort LIMIT 1)) RETURNING id INTO v_did;
            UPDATE handover_items_immo SET defect_id = v_did WHERE id = v_kid;
            v_defs := v_defs || to_jsonb(v_did);
        END IF;
    END LOOP;
    FOR v_rd IN SELECT x FROM jsonb_array_elements(COALESCE(p_readings, '[]'::jsonb)) x LOOP
        INSERT INTO handover_readings_immo (handover_id, meter_point_id, meter_no, reading_value, measure_unit_code, reading_on, photo_document_id)
        VALUES (v_hid, immo_pj_int(v_rd, 'meter_point_id'), v_rd ->> 'meter_no', immo_p4_num(v_rd, 'reading_value'), v_rd ->> 'measure_unit_code', COALESCE(immo_pj_date(v_rd, 'reading_on'), p_handover_on), immo_pj_int(v_rd, 'photo_document_id'));
        v_reads := v_reads || jsonb_build_object('meter_no', v_rd ->> 'meter_no', 'plausibility', 'not_checked');
    END LOOP;
    FOR v_key IN SELECT x FROM jsonb_array_elements(COALESCE(p_keys, '[]'::jsonb)) x LOOP
        v_kid := immo_pj_int(v_key, 'key_id');
        IF NOT EXISTS (SELECT 1 FROM keys_immo WHERE id = v_kid) THEN PERFORM immo_raise('key_not_found', 'Schlüssel nicht gefunden', jsonb_build_object('key_id', v_kid)); END IF;
        IF p_kind_code = 'move_out' THEN
            IF COALESCE((v_key ->> 'returned')::boolean, true) THEN
                UPDATE key_handouts_immo SET valid_to = p_handover_on WHERE key_id = v_kid AND valid_to IS NULL;
                UPDATE keys_immo SET status_code = 'in_stock' WHERE id = v_kid; v_ret := v_ret + 1; v_returned := v_returned || v_kid;
            END IF;
        ELSE
            INSERT INTO key_handouts_immo (key_id, holder_party_id, contract_id, handover_id, valid_from) VALUES (v_kid, p_party_id, p_contract_id, v_hid, p_handover_on);
            UPDATE keys_immo SET status_code = 'issued' WHERE id = v_kid; v_issued := v_issued + 1;
        END IF;
    END LOOP;
    IF p_kind_code = 'move_out' THEN
        SELECT COALESCE(jsonb_agg(ky.id ORDER BY ky.id), '[]'::jsonb) INTO v_miss FROM keys_immo ky WHERE ky.unit_id = p_unit_id AND ky.status_code = 'issued' AND NOT (ky.id = ANY (v_returned))
           AND EXISTS (SELECT 1 FROM key_handouts_immo h WHERE h.key_id = ky.id AND h.valid_to IS NULL);
        IF jsonb_array_length(v_miss) > 0 THEN v_warn := v_warn || jsonb_build_object('code', 'KEY_NOT_RETURNED', 'params', jsonb_build_object('keys', v_miss)); END IF;
    END IF;
    IF v_reg IS NOT NULL AND EXISTS (SELECT 1 FROM obligation_types_immo WHERE code = 'registration_notice') THEN
        INSERT INTO obligations_immo (obligation_type_code, unit_id, status_code, next_due_on, due_basis, is_auto_created, valid_from) VALUES ('registration_notice', p_unit_id, 'active', v_reg, 'event', true, p_handover_on);
    END IF;
    v_occ := CASE p_kind_code WHEN 'move_in' THEN 'occupied' WHEN 'move_out' THEN 'vacant' ELSE NULL END;
    PERFORM immo_process_signal('handover.done', 'handover', v_hid::bigint, jsonb_build_object('unit_id', p_unit_id, 'kind_code', p_kind_code, 'handover_on', p_handover_on));
    IF p_kind_code = 'move_out' THEN
        PERFORM immo_process_signal('handback.done', 'handover', v_hid::bigint, jsonb_build_object('unit_id', p_unit_id, 'handover_on', p_handover_on));
    END IF;
    RETURN jsonb_build_object('ok', true, 'handover_id', v_hid, 'defects_created', v_defs, 'readings', v_reads, 'keys', jsonb_build_object('issued', v_issued, 'returned', v_ret, 'missing', v_miss),
        'registration_due_on', v_reg, 'occupancy_suggestion', CASE WHEN v_occ IS NULL THEN NULL ELSE jsonb_build_object('unit_id', p_unit_id, 'status', v_occ, 'from', p_handover_on) END, 'warnings', v_warn);
END
$$;

-- Bewerber: Löschfrist setzen, wenn der Endzustand erreicht ist (Frist in Monaten aus der Aufbewahrungsregel; fehlt sie, bleibt die Frist leer und wird gemeldet)
CREATE OR REPLACE FUNCTION immo_applicant_set_status(p_applicant_id integer, p_status_code text, p_decision_note text DEFAULT NULL) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE s record; v_days integer; v_del date; v_warn jsonb := '[]'::jsonb;
BEGIN
    IF NOT EXISTS (SELECT 1 FROM applicants_immo WHERE id = p_applicant_id) THEN PERFORM immo_raise('applicant_not_found', 'Bewerber nicht gefunden', jsonb_build_object('applicant_id', p_applicant_id)); END IF;
    SELECT * INTO s FROM applicant_statuses_immo WHERE code = p_status_code;
    IF NOT FOUND THEN PERFORM immo_raise('param', 'Unbekannter Status', jsonb_build_object('status_code', p_status_code)); END IF;
    SELECT retention_months INTO v_days FROM retention_rules_immo WHERE entity_type = 'applicant' AND active AND valid_from <= CURRENT_DATE AND (valid_to IS NULL OR valid_to >= CURRENT_DATE) ORDER BY priority NULLS LAST, id LIMIT 1;
    IF COALESCE(s.starts_retention, false) THEN
        IF v_days IS NULL THEN v_warn := v_warn || jsonb_build_object('code', 'RETENTION_RULE_MISSING', 'params', '{}'::jsonb);
        ELSE v_del := immo_add_months(CURRENT_DATE, v_days); END IF;
    END IF;
    UPDATE applicants_immo SET status_code = p_status_code, decision_on = CASE WHEN COALESCE(s.is_final, false) THEN CURRENT_DATE ELSE decision_on END, decision_note = COALESCE(p_decision_note, decision_note),
        delete_after = COALESCE(v_del, delete_after) WHERE id = p_applicant_id;
    RETURN jsonb_build_object('ok', true, 'applicant_id', p_applicant_id, 'status_code', p_status_code, 'delete_after', v_del, 'warnings', v_warn);
END
$$;

-- DSGVO-Löschung: anonymisiert fällige Bewerber (Kontaktfelder, Notiz, Selbstauskunft), idempotent
CREATE OR REPLACE FUNCTION immo_applicants_purge(p_as_of date DEFAULT CURRENT_DATE) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE v_n integer;
BEGIN
    UPDATE applicants_immo SET contact_name = NULL, contact_email = NULL, contact_phone = NULL, decision_note = NULL, self_disclosure_document_id = NULL, consent_ref = NULL, party_id = NULL, anonymized_on = p_as_of
     WHERE delete_after IS NOT NULL AND delete_after <= p_as_of AND anonymized_on IS NULL;
    GET DIAGNOSTICS v_n = ROW_COUNT;
    RETURN jsonb_build_object('ok', true, 'as_of', p_as_of, 'purged', v_n, 'warnings', '[]'::jsonb);
END
$$;

COMMENT ON FUNCTION immo_applies_if(jsonb, integer, integer, date) IS 'Immo: wertet die Bedingung applies_if einer Pflichtart aus (true, false, null = nicht auswertbar)';
COMMENT ON FUNCTION immo_obligations_due(date, integer, integer) IS 'Immo: Pflichtenkalender (überfällig, fällig, anstehend) nach Fälligkeitsart der Pflichtart; schreibt nichts';
COMMENT ON FUNCTION immo_obligation_record(integer, date, text, jsonb) IS 'Immo: Erledigung einer Betreiberpflicht, führt Fälligkeit nach, optional Auftrag bei Mängeln';
COMMENT ON FUNCTION immo_asset_obligations_propose(integer) IS 'Immo: Vorschläge für Pflichten einer Anlage aus dem Anlagentyp';
COMMENT ON FUNCTION immo_energy_estimate(integer, integer, jsonb, date, boolean, text) IS 'Immo: inoffizieller Verbrauchskennwert (witterungsbereinigt), kein Energieausweis, immer mit Hinweistext';
COMMENT ON FUNCTION immo_energy_certificate_status(integer, date) IS 'Immo: Ausweisstatus je Geltungsbereich mit geforderter Art (Bedarf oder Verbrauch)';
COMMENT ON FUNCTION immo_listing_energy_disclosure(integer) IS 'Immo: Pflichtangaben der Anzeige zum Energieausweis (§ 87 GEG) und Abbild im Inserat';
COMMENT ON FUNCTION immo_warranty_deadlines(date, integer) IS 'Immo: Gewährleistungsfristen mit Erinnerung';
COMMENT ON FUNCTION immo_insurance_deadlines(date, integer) IS 'Immo: Versicherungsfristen (Hauptfälligkeit, Kündigungstermin) und Nutzungsanzeige';
COMMENT ON FUNCTION immo_quote_accept(integer, text) IS 'Immo: Angebot annehmen, andere ablehnen, Auftrag freigeben';
COMMENT ON FUNCTION immo_handover_create(integer, text, date, integer, integer, jsonb, jsonb, jsonb, jsonb, jsonb) IS 'Immo: Übergabeprotokoll in einer Transaktion (Positionen, Mängel, Zähler, Schlüssel, Meldepflicht)';
COMMENT ON FUNCTION immo_applicant_set_status(integer, text, text) IS 'Immo: Bewerberstatus setzen und Löschfrist ableiten';
COMMENT ON FUNCTION immo_applicants_purge(date) IS 'Immo: anonymisiert Bewerber nach Ablauf der Löschfrist (DSGVO)';

-- Wächter: Verbrauchsschätzungen bleiben inoffiziell; Erledigungen sind unveränderlich (Storno nur als neue Zeile mit Ergebnis skipped)
CREATE OR REPLACE FUNCTION immo_guard_energy_estimate() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
    IF NEW.is_unofficial IS DISTINCT FROM true THEN PERFORM immo_raise('estimate_unofficial', 'Eine Verbrauchsschätzung ist immer inoffiziell', NULL); END IF;
    RETURN NEW;
END
$$;
DROP TRIGGER IF EXISTS trg_energy_estimates_immo_guard ON energy_estimates_immo;
CREATE TRIGGER trg_energy_estimates_immo_guard BEFORE INSERT OR UPDATE ON energy_estimates_immo FOR EACH ROW EXECUTE FUNCTION immo_guard_energy_estimate();
CREATE OR REPLACE FUNCTION immo_guard_obligation_record() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
    PERFORM immo_raise('record_immutable', 'Erledigte Einträge lassen sich nicht ändern; bitte stattdessen einen neuen Eintrag als übersprungen erfassen', NULL);
    RETURN NULL;
END
$$;
DROP TRIGGER IF EXISTS trg_obligation_records_immo_guard ON obligation_records_immo;
CREATE TRIGGER trg_obligation_records_immo_guard BEFORE UPDATE OR DELETE ON obligation_records_immo FOR EACH ROW EXECUTE FUNCTION immo_guard_obligation_record();
COMMENT ON FUNCTION immo_guard_energy_estimate() IS 'Trigger: Verbrauchsschätzungen bleiben inoffiziell (is_unofficial kann nie false werden)';
COMMENT ON FUNCTION immo_guard_obligation_record() IS 'Trigger: Erledigungen von Betreiberpflichten sind unveränderlich (Storno nur als neue Zeile)';
