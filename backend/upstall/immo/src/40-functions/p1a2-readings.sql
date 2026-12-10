-- ============================================================================
-- Paket 1, Schritt A: Ablesungen speichern, Ablese-Rundgang, Foto-Vorschläge (A22), Hilfen für Rechte und Nutzlasten
-- Funktionen: immo_p1_num, immo_p1_scope, immo_save_reading, immo_save_readings_batch, immo_create_reading_round, immo_get_reading_round,
--             immo_create_reading_proposal, immo_reading_proposal_confirm, immo_reading_proposal_reject
--
-- Regeln: Eine Ablesung wird nie durch einen Befund verändert oder verhindert; Befunde stehen in compliance_findings_immo.
-- Ein Vorschlag aus der Foto-Erkennung (reading_proposals_immo) ist nie ein Fakt: erst die Bestätigung erzeugt die Ablesung.
-- ============================================================================

-- Zahl aus der API-Nutzlast: falscher Typ ergibt IMMO_PARAM, nie einen Rohfehler
CREATE OR REPLACE FUNCTION immo_p1_num(p jsonb, k text) RETURNS numeric LANGUAGE plpgsql IMMUTABLE AS $$
DECLARE
    v_t text := NULLIF(btrim(p ->> k), '');
BEGIN
    IF v_t IS NULL THEN RETURN NULL; END IF;
    IF v_t !~ '^-?[0-9]{1,15}([.,][0-9]{1,9})?$' THEN
        PERFORM immo_raise('param', 'Der Wert muss eine Zahl sein', jsonb_build_object('field', k));
    END IF;
    RETURN replace(v_t, ',', '.')::numeric;
END
$$;

-- Geltungsbereich (Eigentümer, Haus, Grundstück) einer Entität des Bereichs 20 für die Rechteprüfung der API
CREATE OR REPLACE FUNCTION immo_p1_scope(p_type text, p_id bigint) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
DECLARE
    v_b integer; v_pl integer; v_o integer; v_u integer; v_g integer; v_c integer; v_tmp jsonb;
BEGIN
    IF p_id IS NULL THEN RETURN '{}'::jsonb; END IF;
    CASE p_type
        WHEN 'meter_point' THEN
            SELECT building_id, plot_id, unit_id, billing_group_id INTO v_b, v_pl, v_u, v_g FROM meter_points_immo WHERE id = p_id;
        WHEN 'meter_reading' THEN
            SELECT p.building_id, p.plot_id, p.unit_id, p.billing_group_id INTO v_b, v_pl, v_u, v_g FROM meter_readings_immo r JOIN meter_points_immo p ON p.id = r.meter_point_id WHERE r.id = p_id;
        WHEN 'meter_device' THEN
            SELECT p.building_id, p.plot_id, p.unit_id, p.billing_group_id INTO v_b, v_pl, v_u, v_g FROM meter_devices_immo d JOIN meter_points_immo p ON p.id = d.meter_point_id WHERE d.id = p_id;
        WHEN 'reading_proposal_value' THEN
            SELECT COALESCE(rp.context_building_id, ro.building_id), ro.billing_group_id INTO v_b, v_g
              FROM reading_proposal_values_immo v JOIN reading_proposals_immo rp ON rp.id = v.proposal_id LEFT JOIN reading_rounds_immo ro ON ro.id = rp.round_id WHERE v.id = p_id;
        WHEN 'reading_round' THEN
            SELECT building_id, billing_group_id INTO v_b, v_g FROM reading_rounds_immo WHERE id = p_id;
        WHEN 'billing_group' THEN v_g := p_id;
        WHEN 'settlement' THEN SELECT billing_group_id INTO v_g FROM settlements_immo WHERE id = p_id;
        WHEN 'settlement_tenant' THEN SELECT s.billing_group_id INTO v_g FROM settlement_tenants_immo t JOIN settlements_immo s ON s.id = t.settlement_id WHERE t.id = p_id;
        WHEN 'cost_item' THEN SELECT building_id, plot_id, billing_group_id, unit_id INTO v_b, v_pl, v_g, v_u FROM cost_items_immo WHERE id = p_id;
        WHEN 'alloc_rule' THEN SELECT building_id, plot_id, billing_group_id INTO v_b, v_pl, v_g FROM alloc_rules_immo WHERE id = p_id;
        WHEN 'heating_config' THEN SELECT building_id, plot_id, billing_group_id INTO v_b, v_pl, v_g FROM heating_configs_immo WHERE id = p_id;
        WHEN 'supply_contract' THEN SELECT owner_id INTO v_o FROM contracts_immo WHERE id = p_id;
        WHEN 'tariff_check' THEN SELECT c.owner_id INTO v_o FROM tariff_checks_immo t JOIN contracts_immo c ON c.id = t.contract_id WHERE t.id = p_id;
        ELSE
            RETURN immo_entity_scope(p_type, p_id);
    END CASE;
    IF v_b IS NULL AND v_u IS NOT NULL THEN SELECT building_id INTO v_b FROM units_immo WHERE id = v_u; END IF;
    IF v_g IS NOT NULL THEN
        SELECT g.owner_id INTO v_o FROM billing_groups_immo g WHERE g.id = v_g;
        IF v_b IS NULL AND v_pl IS NULL THEN
            SELECT COALESCE(m.building_id, (SELECT u.building_id FROM units_immo u WHERE u.id = m.unit_id)), m.plot_id INTO v_b, v_pl
              FROM billing_group_members_immo m WHERE m.billing_group_id = v_g ORDER BY m.valid_from DESC, m.id LIMIT 1;
        END IF;
    END IF;
    RETURN jsonb_strip_nulls(jsonb_build_object('owner_id', v_o, 'building_id', v_b, 'plot_id', v_pl));
END
$$;

-- Ablesung speichern (einzeln): Register oder Messstelle, Datum, Stand; danach sofortige Plausibilität (Befunde, nie Verhinderung)
CREATE OR REPLACE FUNCTION immo_save_reading(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE
    v_reg   integer := immo_pj_int(p, 'register_id');
    v_pt    integer := immo_pj_int(p, 'meter_point_id');
    v_dev   integer;
    v_date  date := immo_pj_date(p, 'reading_date');
    v_val   numeric := immo_p1_num(p, 'value');
    v_kind  text := COALESCE(immo_pj_text(p, 'reading_kind_code'), 'read');
    v_src   text := COALESCE(immo_pj_text(p, 'source_code'), 'manual');
    v_qual  text := COALESCE(immo_pj_text(p, 'quality_code'), 'ok');
    v_unit  text;
    v_id    bigint;
    v_pf    date := immo_pj_date(p, 'period_from');
    v_contract integer := immo_pj_int(p, 'contract_id');
    v_res   jsonb;
    v_pnt   meter_points_immo%ROWTYPE;
BEGIN
    IF v_reg IS NOT NULL THEN
        SELECT d.meter_point_id, g.device_id, g.unit_code INTO v_pt, v_dev, v_unit FROM meter_registers_immo g JOIN meter_devices_immo d ON d.id = g.device_id WHERE g.id = v_reg;
        IF v_pt IS NULL THEN PERFORM immo_raise('not_found', 'Register nicht gefunden', jsonb_build_object('register_id', v_reg)); END IF;
    END IF;
    IF v_pt IS NULL THEN PERFORM immo_raise('param', 'Register oder Messstelle fehlt', jsonb_build_object('field', 'register_id,meter_point_id')); END IF;
    SELECT * INTO v_pnt FROM meter_points_immo WHERE id = v_pt;
    IF NOT FOUND THEN PERFORM immo_raise('not_found', 'Messstelle nicht gefunden', jsonb_build_object('meter_point_id', v_pt)); END IF;
    IF v_pnt.point_kind_code = 'virtual' THEN PERFORM immo_raise('param', 'Für eine virtuelle Messstelle gibt es keine Ablesung', jsonb_build_object('meter_point_id', v_pt)); END IF;
    IF v_date IS NULL THEN PERFORM immo_raise('param', 'Das Ablesedatum fehlt', jsonb_build_object('field', 'reading_date')); END IF;
    IF v_val IS NULL AND immo_pj_text(p, 'raw_text') IS NULL THEN PERFORM immo_raise('param', 'Der Stand fehlt', jsonb_build_object('field', 'value')); END IF;
    IF v_val IS NOT NULL AND v_val < 0 THEN PERFORM immo_raise('param', 'Der Stand darf nicht negativ sein', jsonb_build_object('field', 'value')); END IF;
    IF NOT EXISTS (SELECT 1 FROM reading_kinds_immo WHERE code = v_kind AND active) THEN PERFORM immo_raise('param', 'Unbekannte Ableseart', jsonb_build_object('reading_kind_code', v_kind)); END IF;
    IF NOT EXISTS (SELECT 1 FROM reading_sources_immo WHERE code = v_src AND active) THEN PERFORM immo_raise('param', 'Unbekannte Herkunft', jsonb_build_object('source_code', v_src)); END IF;
    IF NOT EXISTS (SELECT 1 FROM reading_qualities_immo WHERE code = v_qual AND active) THEN PERFORM immo_raise('param', 'Unbekannte Qualität', jsonb_build_object('quality_code', v_qual)); END IF;
    IF v_kind IN ('period_total') AND v_pf IS NULL THEN PERFORM immo_raise('param', 'Ein Summenwert braucht den Beginn des Zeitraums', jsonb_build_object('field', 'period_from')); END IF;
    IF v_pf IS NOT NULL AND v_pf > v_date THEN PERFORM immo_raise('param', 'Der Beginn liegt nach dem Ablesedatum', jsonb_build_object('field', 'period_from')); END IF;
    v_unit := COALESCE(immo_pj_text(p, 'unit_code'), v_unit, v_pnt.unit_code);
    IF NOT EXISTS (SELECT 1 FROM measure_units_immo WHERE code = v_unit) THEN PERFORM immo_raise('param', 'Unbekannte Einheit', jsonb_build_object('unit_code', v_unit)); END IF;
    IF v_dev IS NULL THEN v_dev := immo_pj_int(p, 'device_id'); END IF;
    BEGIN
        INSERT INTO meter_readings_immo (meter_point_id, device_id, register_id, reading_date, period_from, value, unit_code, raw_text, raw_value, raw_unit_code, conversion_factor,
                reading_kind_code, source_code, quality_code, is_estimated, contract_id, round_id, read_by, document_id, proposal_value_id, confidence, note)
        VALUES (v_pt, v_dev, v_reg, v_date, v_pf, v_val, v_unit, immo_pj_text(p, 'raw_text'), immo_p1_num(p, 'raw_value'), immo_pj_text(p, 'raw_unit_code'), immo_p1_num(p, 'conversion_factor'),
                v_kind, v_src, v_qual, immo_pj_bool(p, 'is_estimated', false) OR v_kind = 'estimated' OR v_src = 'estimate', v_contract, immo_pj_int(p, 'round_id'), immo_pj_text(p, 'read_by'),
                immo_pj_int(p, 'document_id'), immo_pj_bigint(p, 'proposal_value_id'), immo_p1_num(p, 'confidence'), immo_pj_text(p, 'note'))
        RETURNING id INTO v_id;
    EXCEPTION WHEN unique_violation THEN
        PERFORM immo_raise('duplicate', 'Für diesen Tag und diese Art gibt es bereits eine Ablesung', jsonb_build_object('meter_point_id', v_pt, 'reading_date', v_date, 'reading_kind_code', v_kind));
    WHEN foreign_key_violation OR check_violation OR numeric_value_out_of_range OR string_data_right_truncation THEN
        -- verweist auf Unbekanntes (Gerät, Durchgang, Vertrag, Beleg) oder passt nicht ins Feld: fachlicher Fehler statt Rohfehler
        PERFORM immo_raise('param', 'Die Ablesung enthält einen unbekannten Verweis oder einen unzulässigen Wert', jsonb_build_object('detail', left(SQLERRM, 200)));
    END;
    -- Zwischenablesung beim Mieterwechsel: Vorgänge, die darauf warten, werden benachrichtigt
    IF v_kind = 'interim_tenant' AND v_contract IS NOT NULL THEN
        PERFORM immo_process_signal('interim_reading.done', 'contract', v_contract::bigint, jsonb_build_object('reading_id', v_id, 'meter_point_id', v_pt, 'reading_date', v_date), NULL, NULL);
    END IF;
    v_res := immo_plausibility('reading', v_id, '{}'::jsonb);
    RETURN immo_ok(jsonb_build_object('reading_id', v_id, 'meter_point_id', v_pt, 'findings', v_res -> 'findings', 'open', v_res -> 'open'));
END
$$;

-- Stapel speichern: je Zeile ein eigener Teilschritt, Fehler einer Zeile stoppen die übrigen nicht
CREATE OR REPLACE FUNCTION immo_save_readings_batch(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE
    v_rows jsonb := p -> 'readings';
    v_i    integer := 0;
    v_row  jsonb;
    v_out  jsonb := '[]'::jsonb;
    v_res  jsonb;
    v_ok   integer := 0;
    v_round integer := immo_pj_int(p, 'round_id');
    v_det  text;
BEGIN
    IF jsonb_typeof(v_rows) IS DISTINCT FROM 'array' THEN PERFORM immo_raise('param', 'Die Ablesungen fehlen oder sind keine Liste', jsonb_build_object('field', 'readings')); END IF;
    FOR v_row IN SELECT value FROM jsonb_array_elements(v_rows) LOOP
        v_i := v_i + 1;
        BEGIN
            v_res := immo_save_reading(CASE WHEN v_round IS NOT NULL AND NOT jsonb_exists(v_row, 'round_id') THEN v_row || jsonb_build_object('round_id', v_round) ELSE v_row END);
            v_out := v_out || jsonb_build_object('index', v_i, 'ok', true, 'reading_id', v_res ->> 'reading_id', 'findings', v_res -> 'findings');
            v_ok := v_ok + 1;
        EXCEPTION WHEN OTHERS THEN
            GET STACKED DIAGNOSTICS v_det = PG_EXCEPTION_DETAIL;
            v_out := v_out || jsonb_build_object('index', v_i, 'ok', false, 'code', SQLERRM, 'detail', COALESCE(NULLIF(left(v_det, 400), ''), ''));
        END;
    END LOOP;
    RETURN immo_ok(jsonb_build_object('saved', v_ok, 'failed', v_i - v_ok, 'results', v_out));
END
$$;

-- Ablese-Rundgang anlegen
CREATE OR REPLACE FUNCTION immo_create_reading_round(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE
    v_b integer := immo_pj_int(p, 'building_id');
    v_g integer := immo_pj_int(p, 'billing_group_id');
    v_id integer;
BEGIN
    IF v_b IS NULL AND v_g IS NULL THEN PERFORM immo_raise('param', 'Haus oder Abrechnungskreis fehlt', jsonb_build_object('field', 'building_id,billing_group_id')); END IF;
    IF immo_pj_date(p, 'key_date') IS NULL THEN PERFORM immo_raise('param', 'Der Stichtag fehlt', jsonb_build_object('field', 'key_date')); END IF;
    INSERT INTO reading_rounds_immo (name, building_id, billing_group_id, key_date, planned_for, note)
    VALUES (COALESCE(immo_pj_text(p, 'name'), 'Ablesung ' || to_char(immo_pj_date(p, 'key_date'), 'DD.MM.YYYY')), v_b, v_g, immo_pj_date(p, 'key_date'), immo_pj_date(p, 'planned_for'), immo_pj_text(p, 'note'))
    RETURNING id INTO v_id;
    RETURN immo_ok(jsonb_build_object('round_id', v_id));
END
$$;

-- Ablese-Rundgang lesen: Zähler des Hauses mit vorigem Stand, Stand dieses Durchgangs und Vorschläge; fehlende Zähler sind sichtbar
CREATE OR REPLACE FUNCTION immo_get_reading_round(p jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
DECLARE
    v_r reading_rounds_immo%ROWTYPE;
    v_id integer := immo_pj_int(p, 'round_id');
    v_pts jsonb;
    v_props jsonb;
BEGIN
    SELECT * INTO v_r FROM reading_rounds_immo WHERE id = v_id;
    IF NOT FOUND THEN PERFORM immo_raise('not_found', 'Ablese-Rundgang nicht gefunden', jsonb_build_object('round_id', v_id)); END IF;
    SELECT COALESCE(jsonb_agg(jsonb_build_object(
               'meter_point_id', mp.id, 'name', mp.name, 'medium_code', mp.medium_code, 'unit_code', mp.unit_code, 'unit_id', mp.unit_id,
               'serial_no', (SELECT d.serial_no FROM meter_devices_immo d WHERE d.meter_point_id = mp.id AND d.valid_from <= COALESCE(v_r.key_date, CURRENT_DATE) AND (d.valid_to IS NULL OR d.valid_to >= COALESCE(v_r.key_date, CURRENT_DATE)) ORDER BY d.valid_from DESC LIMIT 1),
               'previous', (SELECT jsonb_build_object('reading_id', m.id, 'date', m.reading_date, 'value', m.value) FROM meter_readings_immo m
                             WHERE m.meter_point_id = mp.id AND m.quality_code <> 'rejected' AND m.value IS NOT NULL AND m.reading_date < COALESCE(v_r.key_date, CURRENT_DATE) AND m.round_id IS DISTINCT FROM v_r.id
                             ORDER BY m.reading_date DESC, m.id DESC LIMIT 1),
               'current', (SELECT jsonb_build_object('reading_id', m.id, 'date', m.reading_date, 'value', m.value, 'quality', m.quality_code) FROM meter_readings_immo m
                            WHERE m.meter_point_id = mp.id AND m.round_id = v_r.id ORDER BY m.id DESC LIMIT 1),
               'photo_proposal', EXISTS (SELECT 1 FROM reading_proposal_values_immo v JOIN reading_proposals_immo rp ON rp.id = v.proposal_id
                                          WHERE rp.round_id = v_r.id AND (rp.context_meter_point_id = mp.id OR rp.matched_device_id IN (SELECT d2.id FROM meter_devices_immo d2 WHERE d2.meter_point_id = mp.id)))
           ) ORDER BY mp.sort, mp.id), '[]'::jsonb) INTO v_pts
      FROM meter_points_immo mp
     WHERE mp.point_kind_code = 'physical' AND COALESCE(mp.valid_to, 'infinity'::date) >= COALESCE(v_r.key_date, CURRENT_DATE) AND mp.valid_from <= COALESCE(v_r.key_date, CURRENT_DATE)
       AND (mp.building_id = v_r.building_id OR mp.unit_id IN (SELECT u.id FROM units_immo u WHERE u.building_id = v_r.building_id)
            OR mp.billing_group_id = v_r.billing_group_id
            OR mp.unit_id IN (SELECT m.unit_id FROM billing_group_members_immo m WHERE m.billing_group_id = v_r.billing_group_id AND m.unit_id IS NOT NULL)
            OR mp.building_id IN (SELECT m.building_id FROM billing_group_members_immo m WHERE m.billing_group_id = v_r.billing_group_id AND m.building_id IS NOT NULL));
    SELECT COALESCE(jsonb_agg(jsonb_build_object('proposal_id', rp.id, 'recognized_meter_no', rp.recognized_meter_no, 'matched_device_id', rp.matched_device_id, 'status', rp.proposal_status_code,
               'overall_confidence', rp.overall_confidence, 'candidates', rp.candidates,
               'values', (SELECT COALESCE(jsonb_agg(jsonb_build_object('value_id', v.id, 'register_type_code', v.register_type_code, 'matched_register_id', v.matched_register_id, 'raw_text', v.raw_text,
                              'value', v.value, 'unit_code', v.unit_code, 'confidence', v.confidence, 'status', v.proposal_status_code, 'reading_id', v.reading_id) ORDER BY v.display_order, v.id), '[]'::jsonb)
                            FROM reading_proposal_values_immo v WHERE v.proposal_id = rp.id)) ORDER BY rp.overall_confidence DESC NULLS LAST, rp.id), '[]'::jsonb) INTO v_props
      FROM reading_proposals_immo rp WHERE rp.round_id = v_r.id;
    RETURN immo_ok(jsonb_build_object('round', to_jsonb(v_r), 'points', v_pts, 'proposals', v_props));
END
$$;

-- Vorschlag aus einer Foto-Erkennung anlegen (die Erkennung selbst läuft im Dokumentenpaket); Gerät wird über die Seriennummer zugeordnet
CREATE OR REPLACE FUNCTION immo_create_reading_proposal(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE
    v_round integer := immo_pj_int(p, 'round_id');
    v_serial text := immo_pj_text(p, 'recognized_meter_no');
    v_b integer := immo_pj_int(p, 'building_id');
    v_dev integer;
    v_method text;
    v_cands jsonb := '[]'::jsonb;
    v_id bigint;
    v_val jsonb;
    v_n integer := 0;
    v_reg integer;
    v_rt text;
    v_ncand integer;
BEGIN
    IF v_round IS NOT NULL AND NOT EXISTS (SELECT 1 FROM reading_rounds_immo WHERE id = v_round) THEN PERFORM immo_raise('not_found', 'Ablese-Rundgang nicht gefunden', jsonb_build_object('round_id', v_round)); END IF;
    IF v_b IS NULL AND v_round IS NOT NULL THEN SELECT building_id INTO v_b FROM reading_rounds_immo WHERE id = v_round; END IF;
    IF v_serial IS NOT NULL THEN
        SELECT count(*) INTO v_ncand FROM meter_devices_immo d JOIN meter_points_immo mp ON mp.id = d.meter_point_id
         WHERE lower(d.serial_no) = lower(v_serial) AND d.valid_to IS NULL AND (v_b IS NULL OR mp.building_id = v_b OR mp.unit_id IN (SELECT u.id FROM units_immo u WHERE u.building_id = v_b));
        IF v_ncand = 1 THEN
            SELECT d.id INTO v_dev FROM meter_devices_immo d JOIN meter_points_immo mp ON mp.id = d.meter_point_id
             WHERE lower(d.serial_no) = lower(v_serial) AND d.valid_to IS NULL AND (v_b IS NULL OR mp.building_id = v_b OR mp.unit_id IN (SELECT u.id FROM units_immo u WHERE u.building_id = v_b));
            v_method := 'serial_exact';
        ELSE
            -- keine eindeutige Zuordnung: Kandidaten mit gleichem Seriennummern-Ende
            SELECT COALESCE(jsonb_agg(jsonb_build_object('device_id', d.id, 'serial_no', d.serial_no, 'meter_point_id', d.meter_point_id, 'name', mp.name) ORDER BY d.id), '[]'::jsonb) INTO v_cands
              FROM meter_devices_immo d JOIN meter_points_immo mp ON mp.id = d.meter_point_id
             WHERE d.valid_to IS NULL AND d.serial_no IS NOT NULL AND length(v_serial) >= 3 AND (lower(d.serial_no) LIKE '%' || lower(right(v_serial, 4)) OR lower(v_serial) LIKE '%' || lower(right(d.serial_no, 4)))
               AND (v_b IS NULL OR mp.building_id = v_b OR mp.unit_id IN (SELECT u.id FROM units_immo u WHERE u.building_id = v_b));
        END IF;
    END IF;
    BEGIN
    INSERT INTO reading_proposals_immo (round_id, document_id, ai_extraction_id, source_code, recognized_meter_no, recognized_type, recognized_manufacturer, recognized_calibration_year,
            photo_taken_at, photo_taken_source, context_meter_point_id, context_unit_id, context_building_id, matched_device_id, match_method, match_confidence, candidates,
            suggest_new_device, suggest_exchange, display_error, overall_confidence)
    VALUES (v_round, immo_pj_int(p, 'document_id'), immo_pj_bigint(p, 'ai_extraction_id'), COALESCE(immo_pj_text(p, 'source_code'), 'photo_ai'), v_serial, immo_pj_text(p, 'recognized_type'),
            immo_pj_text(p, 'recognized_manufacturer'), immo_pj_int(p, 'recognized_calibration_year'), immo_pj_ts(p, 'photo_taken_at'), immo_pj_text(p, 'photo_taken_source'),
            immo_pj_int(p, 'context_meter_point_id'), immo_pj_int(p, 'context_unit_id'), v_b, v_dev, v_method, CASE WHEN v_dev IS NOT NULL THEN 1 END, v_cands,
            v_dev IS NULL AND v_serial IS NOT NULL, immo_pj_bool(p, 'suggest_exchange', false), immo_pj_text(p, 'display_error'), immo_p1_num(p, 'overall_confidence'))
    RETURNING id INTO v_id;
    IF jsonb_typeof(p -> 'values') = 'array' THEN
        FOR v_val IN SELECT value FROM jsonb_array_elements(p -> 'values') LOOP
            v_n := v_n + 1;
            v_rt := NULLIF(v_val ->> 'register_type_code', '');
            v_reg := NULL;
            IF v_dev IS NOT NULL THEN
                SELECT g.id INTO v_reg FROM meter_registers_immo g WHERE g.device_id = v_dev AND (v_rt IS NULL OR g.register_type_code = v_rt) ORDER BY g.is_primary DESC, g.sort, g.id LIMIT 1;
            END IF;
            INSERT INTO reading_proposal_values_immo (proposal_id, register_type_code, matched_register_id, raw_text, raw_value, raw_unit_code, value, unit_code, key_date, reading_kind_code, confidence, display_order)
            VALUES (v_id, v_rt, v_reg, NULLIF(v_val ->> 'raw_text', ''), immo_p1_num(v_val, 'raw_value'), NULLIF(v_val ->> 'raw_unit_code', ''), immo_p1_num(v_val, 'value'),
                    NULLIF(v_val ->> 'unit_code', ''), immo_pj_date(v_val, 'key_date'), COALESCE(NULLIF(v_val ->> 'reading_kind_code', ''), 'read'), immo_p1_num(v_val, 'confidence'), v_n);
        END LOOP;
    END IF;
    EXCEPTION WHEN foreign_key_violation OR check_violation OR numeric_value_out_of_range OR string_data_right_truncation THEN
        PERFORM immo_raise('param', 'Der Vorschlag enthält einen unbekannten Verweis oder einen unzulässigen Wert', jsonb_build_object('detail', left(SQLERRM, 200)));
    END;
    RETURN immo_ok(jsonb_build_object('proposal_id', v_id, 'matched_device_id', v_dev, 'match_method', v_method, 'candidates', v_cands, 'values', v_n));
END
$$;

-- Durchgang schließen, wenn alle Vorschlagswerte erledigt sind
CREATE OR REPLACE FUNCTION immo_reading_round_autoclose(p_round_id integer) RETURNS boolean LANGUAGE plpgsql AS $$
BEGIN
    IF p_round_id IS NULL THEN RETURN false; END IF;
    IF EXISTS (SELECT 1 FROM reading_proposal_values_immo v JOIN reading_proposals_immo rp ON rp.id = v.proposal_id WHERE rp.round_id = p_round_id AND v.proposal_status_code = 'proposed') THEN RETURN false; END IF;
    IF NOT EXISTS (SELECT 1 FROM reading_proposals_immo WHERE round_id = p_round_id) THEN RETURN false; END IF;
    UPDATE reading_rounds_immo SET is_closed = true, closed_at = now() WHERE id = p_round_id AND NOT is_closed;
    RETURN true;
END
$$;

-- Foto-Vorschlag bestätigen: erst jetzt entsteht die Ablesung; Plausibilität vor dem Speichern, offene Befunde brauchen eine Begründung
CREATE OR REPLACE FUNCTION immo_reading_proposal_confirm(p_proposal_value_id bigint, p_user_id integer, p_overrides jsonb DEFAULT '{}'::jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE
    v      reading_proposal_values_immo%ROWTYPE;
    rp     reading_proposals_immo%ROWTYPE;
    o      jsonb := COALESCE(p_overrides, '{}'::jsonb);
    v_reg  integer;
    v_pt   integer;
    v_dev  integer;
    v_val  numeric;
    v_date date;
    v_kind text;
    v_unit text;
    v_reason text := immo_pj_text(o, 'confirm_reason');
    v_res  jsonb;
    v_pay  jsonb;
    v_find jsonb;
    v_need jsonb;
    v_rid  bigint;
    v_f    record;
BEGIN
    SELECT * INTO v FROM reading_proposal_values_immo WHERE id = p_proposal_value_id FOR UPDATE;
    IF NOT FOUND THEN PERFORM immo_raise('not_found', 'Vorschlagswert nicht gefunden', jsonb_build_object('proposal_value_id', p_proposal_value_id)); END IF;
    SELECT * INTO rp FROM reading_proposals_immo WHERE id = v.proposal_id;
    IF v.proposal_status_code NOT IN ('proposed', 'reviewed') THEN
        PERFORM immo_raise('not_open', 'Der Vorschlagswert ist bereits erledigt', jsonb_build_object('proposal_value_id', p_proposal_value_id, 'status', v.proposal_status_code));
    END IF;
    IF p_user_id IS NOT NULL THEN PERFORM set_config('oserp.employee_id', p_user_id::text, true); END IF;
    v_reg := COALESCE(immo_pj_int(o, 'register_id'), v.matched_register_id);
    IF v_reg IS NULL AND immo_pj_int(o, 'meter_point_id') IS NULL AND rp.context_meter_point_id IS NULL THEN
        PERFORM immo_raise('not_matched', 'Der Vorschlag ist keinem Gerät oder Register zugeordnet', jsonb_build_object('proposal_value_id', p_proposal_value_id));
    END IF;
    v_pt := COALESCE(immo_pj_int(o, 'meter_point_id'), rp.context_meter_point_id);
    v_val := COALESCE(immo_p1_num(o, 'value'), v.value);
    v_date := COALESCE(immo_pj_date(o, 'reading_date'), v.key_date, rp.photo_taken_at::date);
    v_kind := COALESCE(immo_pj_text(o, 'reading_kind_code'), v.reading_kind_code, 'read');
    v_unit := COALESCE(immo_pj_text(o, 'unit_code'), v.unit_code);
    IF v_val IS NULL THEN PERFORM immo_raise('param', 'Der Stand fehlt: Wert im Vorschlag leer und nicht überschrieben', jsonb_build_object('proposal_value_id', p_proposal_value_id)); END IF;
    IF v_date IS NULL THEN PERFORM immo_raise('param', 'Das Datum fehlt: weder Vorschlag noch Überschreibung', jsonb_build_object('proposal_value_id', p_proposal_value_id)); END IF;
    -- Gerätewechsel nur nach ausdrücklicher Bestätigung
    IF rp.suggest_exchange AND NOT immo_pj_bool(o, 'exchange', false) AND NOT immo_pj_bool(o, 'exchange_declined', false) THEN
        PERFORM immo_raise('needs_confirmation', 'Der Vorschlag meldet einen Gerätewechsel: ausdrücklich bestätigen oder ablehnen', jsonb_build_object('proposal_value_id', p_proposal_value_id, 'exchange', true));
    END IF;
    v_pay := jsonb_strip_nulls(jsonb_build_object('register_id', v_reg, 'meter_point_id', CASE WHEN v_reg IS NULL THEN v_pt END, 'reading_date', v_date, 'value', v_val, 'unit_code', v_unit,
                'reading_kind_code', v_kind, 'source_code', COALESCE(immo_pj_text(o, 'source_code'), 'photo_ai'), 'document_id', rp.document_id, 'proposal_value_id', v.id,
                'confidence', v.confidence, 'raw_text', v.raw_text, 'raw_value', v.raw_value, 'raw_unit_code', v.raw_unit_code, 'round_id', rp.round_id, 'note', immo_pj_text(o, 'note')));
    -- Plausibilität vor dem Speichern: Ablesung probeweise speichern, Befunde lesen, bei fehlender Begründung zurückrollen
    BEGIN
        v_res := immo_save_reading(v_pay);
        v_rid := (v_res ->> 'reading_id')::bigint;
        v_find := COALESCE(v_res -> 'findings', '[]'::jsonb);
        SELECT COALESCE(jsonb_agg(f), '[]'::jsonb) INTO v_need FROM jsonb_array_elements(v_find) f WHERE f ->> 'status_code' = 'open' AND f ->> 'severity_code' IN ('blocking', 'warning');
        IF jsonb_array_length(v_need) > 0 AND v_reason IS NULL THEN
            RAISE EXCEPTION USING ERRCODE = 'P0001', MESSAGE = 'IMMO_NEEDS_CONFIRMATION', DETAIL = v_need::text;
        END IF;
    EXCEPTION WHEN OTHERS THEN
        IF SQLERRM = 'IMMO_NEEDS_CONFIRMATION' THEN
            PERFORM immo_raise('needs_confirmation', 'Die Ablesung ist auffällig: zur Übernahme eine Begründung angeben (confirm_reason)', jsonb_build_object('proposal_value_id', p_proposal_value_id, 'findings', v_need));
        END IF;
        RAISE;
    END;
    -- Befunde mit Begründung bestätigen (Abweichung festgehalten)
    IF v_reason IS NOT NULL THEN
        FOR v_f IN SELECT (x ->> 'id')::bigint AS id FROM jsonb_array_elements(v_find) x WHERE x ->> 'status_code' = 'open' AND x ->> 'severity_code' IN ('blocking', 'warning') LOOP
            PERFORM immo_compliance_confirm(v_f.id, v_reason);
        END LOOP;
    END IF;
    UPDATE meter_readings_immo SET confirmed_by = p_user_id, confirmed_at = now() WHERE id = v_rid;
    UPDATE reading_proposal_values_immo SET proposal_status_code = 'confirmed', reading_id = v_rid, finding_count = jsonb_array_length(v_find) WHERE id = v.id;
    UPDATE reading_proposals_immo SET proposal_status_code = 'confirmed', reviewed_by = p_user_id, reviewed_at = now() WHERE id = rp.id
       AND NOT EXISTS (SELECT 1 FROM reading_proposal_values_immo x WHERE x.proposal_id = rp.id AND x.proposal_status_code IN ('proposed', 'reviewed'));
    PERFORM immo_reading_round_autoclose(rp.round_id);
    RETURN immo_ok(jsonb_build_object('reading_id', v_rid, 'proposal_value_id', v.id, 'findings', v_find, 'confirmed_findings', CASE WHEN v_reason IS NOT NULL THEN jsonb_array_length(v_need) ELSE 0 END,
                                      'exchange', immo_pj_bool(o, 'exchange', false)));
END
$$;

-- Foto-Vorschlag ablehnen (Grund wird im Vermerk festgehalten, die Fotodaten bleiben als Beleg)
CREATE OR REPLACE FUNCTION immo_reading_proposal_reject(p_proposal_value_id bigint, p_user_id integer, p_reason text DEFAULT NULL) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE
    v reading_proposal_values_immo%ROWTYPE;
    v_round integer;
BEGIN
    SELECT * INTO v FROM reading_proposal_values_immo WHERE id = p_proposal_value_id FOR UPDATE;
    IF NOT FOUND THEN PERFORM immo_raise('not_found', 'Vorschlagswert nicht gefunden', jsonb_build_object('proposal_value_id', p_proposal_value_id)); END IF;
    IF v.proposal_status_code NOT IN ('proposed', 'reviewed') THEN
        PERFORM immo_raise('not_open', 'Der Vorschlagswert ist bereits erledigt', jsonb_build_object('proposal_value_id', p_proposal_value_id, 'status', v.proposal_status_code));
    END IF;
    UPDATE reading_proposal_values_immo SET proposal_status_code = 'rejected', note = COALESCE(NULLIF(btrim(p_reason), ''), note) WHERE id = v.id;
    UPDATE reading_proposals_immo SET proposal_status_code = 'rejected', reviewed_by = p_user_id, reviewed_at = now() WHERE id = v.proposal_id
       AND NOT EXISTS (SELECT 1 FROM reading_proposal_values_immo x WHERE x.proposal_id = v.proposal_id AND x.proposal_status_code IN ('proposed', 'reviewed', 'confirmed'));
    SELECT round_id INTO v_round FROM reading_proposals_immo WHERE id = v.proposal_id;
    PERFORM immo_reading_round_autoclose(v_round);
    RETURN immo_ok(jsonb_build_object('proposal_value_id', v.id, 'status', 'rejected'));
END
$$;

COMMENT ON FUNCTION immo_p1_num(jsonb, text) IS 'Liest eine Zahl aus der API-Nutzlast (Komma oder Punkt); falscher Typ ergibt IMMO_PARAM statt eines Rohfehlers';
COMMENT ON FUNCTION immo_p1_scope(text, bigint) IS 'Geltungsbereich (Eigentümer, Haus, Grundstück) einer Entität des Bereichs Zähler und Abrechnung für die Rechteprüfung der API';
COMMENT ON FUNCTION immo_save_reading(jsonb) IS 'Speichert eine Ablesung (Register oder Messstelle, Datum, Stand, Art, Herkunft) und führt sofort die Plausibilität aus; Befunde verändern oder verhindern die Ablesung nie; Dublette ergibt IMMO_DUPLICATE';
COMMENT ON FUNCTION immo_save_readings_batch(jsonb) IS 'Speichert Ablesungen im Stapel (optional zu einem Durchgang); jede Zeile hat ein eigenes Ergebnis, Fehler stoppen die übrigen nicht';
COMMENT ON FUNCTION immo_create_reading_round(jsonb) IS 'Legt einen Ablese-Rundgang für ein Haus oder einen Abrechnungskreis zu einem Stichtag an';
COMMENT ON FUNCTION immo_get_reading_round(jsonb) IS 'Liefert einen Ablese-Rundgang: alle Zähler mit vorigem Stand, aktuellem Stand und Foto-Vorschlag, dazu die Vorschläge; fehlende Zähler sind sichtbar';
COMMENT ON FUNCTION immo_create_reading_proposal(jsonb) IS 'Legt einen Foto-Ablesevorschlag mit Werten an und ordnet das Gerät über die Seriennummer zu (eindeutig oder Kandidatenliste); der Vorschlag ist nie ein Fakt';
COMMENT ON FUNCTION immo_reading_round_autoclose(integer) IS 'Schließt einen Durchgang, sobald kein Vorschlagswert mehr offen ist';
COMMENT ON FUNCTION immo_reading_proposal_confirm(bigint, integer, jsonb) IS 'Übernimmt einen Foto-Vorschlag als Ablesung (Foto als Beleg): Plausibilität vor dem Speichern, offene Befunde nur mit Begründung (IMMO_NEEDS_CONFIRMATION), Gerätewechsel nur nach ausdrücklicher Bestätigung, ohne Zuordnung IMMO_NOT_MATCHED';
COMMENT ON FUNCTION immo_reading_proposal_reject(bigint, integer, text) IS 'Lehnt einen Foto-Vorschlagswert ab; es entsteht keine Ablesung';
