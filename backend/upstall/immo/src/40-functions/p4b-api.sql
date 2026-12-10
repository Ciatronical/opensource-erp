-- ============================================================================
-- Paket 4 (Teil B): API-Aktionen der Domäne 60 (Gebäudetechnik, Energie, Betrieb, Versicherung, Aufträge, Übergabe, Neuvermietung)
-- Rechte: operations.read / operations.write; Bewerberdaten zusätzlich nur mit operations.write.
-- Namen und Mindestrollen: api_functions_immo.p4.csv
-- ============================================================================

-- Pflichtenkalender -----------------------------------------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION immo_api_immo_obligations_due(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
BEGIN PERFORM immo_p4_check('operations.read', p);
    RETURN immo_api_wrap(immo_obligations_due(COALESCE(immo_pj_date(p, 'as_of'), CURRENT_DATE), immo_pj_int(p, 'building_id'), COALESCE(immo_pj_int(p, 'horizon_days'), 365)), 'obligations');
END $$;
CREATE OR REPLACE FUNCTION immo_api_immo_obligation_record(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
BEGIN PERFORM immo_p4_check('operations.write', p, 'obligations_immo', immo_pj_bigint(p, 'obligation_id'));
    RETURN immo_api_wrap(immo_obligation_record(immo_pj_int(p, 'obligation_id'), COALESCE(immo_pj_date(p, 'done_on'), CURRENT_DATE), immo_pj_text(p, 'result_code'), COALESCE(p -> 'options', '{}'::jsonb)), 'record');
END $$;
CREATE OR REPLACE FUNCTION immo_api_immo_obligation_save(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE v jsonb := COALESCE(p -> 'obligation', immo_p4_obj(p));
BEGIN PERFORM immo_p4_check('operations.write', v, 'obligations_immo', immo_pj_bigint(v, 'id'));
    IF (v ->> 'id') IS NULL THEN v := jsonb_build_object('status_code', 'active', 'valid_from', CURRENT_DATE) || v; END IF;
    RETURN immo_ok(jsonb_build_object('obligation', immo_p4_save_row('obligations_immo', v)));
END $$;
CREATE OR REPLACE FUNCTION immo_api_immo_obligation_types(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
BEGIN PERFORM immo_api_check('operations.read', p, true);
    RETURN immo_ok(jsonb_build_object('types', COALESCE((SELECT jsonb_agg(to_jsonb(t) ORDER BY t.category_code, t.sort, t.code) FROM obligation_types_immo t
        WHERE t.active AND (immo_pj_text(p, 'category_code') IS NULL OR t.category_code = immo_pj_text(p, 'category_code'))
          AND t.valid_from <= COALESCE(immo_pj_date(p, 'as_of'), CURRENT_DATE) AND (t.valid_to IS NULL OR t.valid_to >= COALESCE(immo_pj_date(p, 'as_of'), CURRENT_DATE))), '[]'::jsonb)));
END $$;

-- Anlagen ---------------------------------------------------------------------------------------------------------------------
-- Versorgte Einheiten einer Anlage speichern: je Zeile genau ein Ziel (Einheit, sonst das ganze Haus)
CREATE OR REPLACE FUNCTION immo_p4_asset_units(p_asset integer, p_rows jsonb, p_from date) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE x jsonb; v_b integer; v_out jsonb := '[]'::jsonb;
BEGIN
    SELECT building_id INTO v_b FROM assets_immo WHERE id = p_asset;
    IF p_rows IS NULL OR jsonb_typeof(p_rows) <> 'array' THEN RETURN v_out; END IF;
    FOR x IN SELECT value FROM jsonb_array_elements(p_rows) LOOP
        x := x - 'building_id' || jsonb_build_object('asset_id', p_asset, 'valid_from', COALESCE(immo_pj_date(x, 'valid_from'), p_from));
        IF (x ->> 'unit_id') IS NULL THEN x := x || jsonb_build_object('building_id', v_b); END IF;
        v_out := v_out || jsonb_build_array(immo_p4_save_row('asset_units_immo', x));
    END LOOP;
    RETURN v_out;
END $$;
COMMENT ON FUNCTION immo_p4_asset_units(integer, jsonb, date) IS 'Versorgte Einheiten einer Anlage speichern (je Zeile Einheit oder das ganze Haus)';


CREATE OR REPLACE FUNCTION immo_api_immo_asset_save(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE v jsonb := COALESCE(p -> 'asset', immo_p4_obj(p) - 'energy_sources' - 'units' - 'propose_obligations'); a jsonb; v_id integer; v_prop jsonb;
BEGIN PERFORM immo_p4_check('operations.write', v, 'assets_immo', immo_pj_bigint(v, 'id'));
    IF (v ->> 'id') IS NULL AND (v ->> 'valid_from') IS NULL THEN v := v || jsonb_build_object('valid_from', CURRENT_DATE); END IF;
    a := immo_p4_save_row('assets_immo', v); v_id := (a ->> 'id')::integer;
    IF immo_pj_bool(p, 'propose_obligations') IS TRUE THEN v_prop := immo_asset_obligations_propose(v_id); END IF;
    RETURN immo_ok(jsonb_build_object('asset', a,
        'energy_sources', immo_p4_save_rows('asset_energy_sources_immo', p -> 'energy_sources', jsonb_build_object('asset_id', v_id, 'valid_from', COALESCE(immo_pj_date(a, 'valid_from'), CURRENT_DATE))),
        'units', immo_p4_asset_units(v_id, p -> 'units', COALESCE(immo_pj_date(a, 'valid_from'), CURRENT_DATE)),
        'proposals', v_prop));
END $$;
-- Änderung zum Stichtag: schließt Zeilen mit valid_to = Stichtag - 1, legt neue an (A5)
CREATE OR REPLACE FUNCTION immo_api_immo_asset_change(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE v_id integer := immo_pj_int(p, 'asset_id'); v_on date := immo_pj_date(p, 'change_on'); v_kind text := immo_pj_text(p, 'kind'); o assets_immo%ROWTYPE; v_new jsonb; v_nid integer; v_ids jsonb := jsonb_build_array(v_id); x jsonb;
BEGIN PERFORM immo_p4_check('operations.write', p, 'assets_immo', v_id);
    SELECT * INTO o FROM assets_immo WHERE id = v_id;
    IF NOT FOUND THEN PERFORM immo_raise('not_found', 'Die Anlage gibt es nicht', jsonb_build_object('asset_id', v_id)); END IF;
    IF v_on IS NULL THEN PERFORM immo_raise('param', 'Der Stichtag fehlt (change_on)'); END IF;
    IF v_kind IS NULL OR v_kind NOT IN ('replace', 'add_supply', 'remove_supply', 'decommission') THEN PERFORM immo_raise('param', 'Art der Änderung unbekannt', jsonb_build_object('kind', v_kind)); END IF;
    IF v_kind IN ('replace', 'decommission') THEN
        UPDATE assets_immo SET valid_to = v_on - 1 WHERE id = v_id AND (valid_to IS NULL OR valid_to >= v_on);
        UPDATE asset_units_immo SET valid_to = v_on - 1 WHERE asset_id = v_id AND (valid_to IS NULL OR valid_to >= v_on);
        UPDATE asset_energy_sources_immo SET valid_to = v_on - 1 WHERE asset_id = v_id AND (valid_to IS NULL OR valid_to >= v_on);
        UPDATE obligations_immo SET status_code = 'ended', valid_to = v_on - 1 WHERE asset_id = v_id AND status_code = 'active' AND (valid_to IS NULL OR valid_to >= v_on);
    END IF;
    IF v_kind = 'replace' THEN
        v_new := jsonb_strip_nulls(to_jsonb(o)) - 'id' - 'valid_to' - 'created_at' - 'created_by' - 'updated_at' - 'updated_by' || COALESCE(p -> 'new', '{}'::jsonb) || jsonb_build_object('valid_from', v_on);
        v_nid := (immo_p4_save_row('assets_immo', v_new) ->> 'id')::integer; v_ids := v_ids || to_jsonb(v_nid);
        INSERT INTO asset_units_immo (asset_id, unit_id, building_id, share_pct, valid_from) SELECT v_nid, unit_id, building_id, share_pct, v_on FROM asset_units_immo WHERE asset_id = v_id AND valid_to = v_on - 1;
        IF p -> 'new' -> 'energy_sources' IS NULL THEN
            INSERT INTO asset_energy_sources_immo (asset_id, energy_source_code, is_main, share_pct, valid_from) SELECT v_nid, energy_source_code, is_main, share_pct, v_on FROM asset_energy_sources_immo WHERE asset_id = v_id AND valid_to = v_on - 1;
        ELSE PERFORM immo_p4_save_rows('asset_energy_sources_immo', p -> 'new' -> 'energy_sources', jsonb_build_object('asset_id', v_nid, 'valid_from', v_on));
        END IF;
        IF immo_pj_bool(p, 'propose_obligations') IS TRUE THEN PERFORM immo_asset_obligations_propose(v_nid); END IF;
    ELSIF v_kind = 'add_supply' THEN
        PERFORM immo_p4_asset_units(v_id, p -> 'units', v_on);
    ELSIF v_kind = 'remove_supply' THEN
        UPDATE asset_units_immo SET valid_to = v_on - 1 WHERE asset_id = v_id AND (valid_to IS NULL OR valid_to >= v_on)
           AND (p -> 'unit_ids' IS NULL OR unit_id IN (SELECT value::integer FROM jsonb_array_elements_text(p -> 'unit_ids')));
    END IF;
    RETURN immo_ok(jsonb_build_object('asset_ids', v_ids, 'kind', v_kind, 'change_on', v_on));
END $$;
CREATE OR REPLACE FUNCTION immo_api_immo_asset_list(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE v_on date := COALESCE(immo_pj_date(p, 'as_of'), CURRENT_DATE);
BEGIN PERFORM immo_p4_check('operations.read', p);
    RETURN immo_ok(jsonb_build_object('assets', COALESCE((SELECT jsonb_agg(to_jsonb(a) || jsonb_build_object(
            'energy_sources', COALESCE((SELECT jsonb_agg(to_jsonb(e)) FROM asset_energy_sources_immo e WHERE e.asset_id = a.id AND e.valid_from <= v_on AND (e.valid_to IS NULL OR e.valid_to >= v_on)), '[]'::jsonb),
            'units', COALESCE((SELECT jsonb_agg(to_jsonb(u)) FROM asset_units_immo u WHERE u.asset_id = a.id AND u.valid_from <= v_on AND (u.valid_to IS NULL OR u.valid_to >= v_on)), '[]'::jsonb),
            'obligations', COALESCE((SELECT jsonb_agg(jsonb_build_object('id', o.id, 'type', o.obligation_type_code, 'next_due_on', o.next_due_on, 'last_done_on', o.last_done_on, 'status_code', o.status_code))
                                       FROM obligations_immo o WHERE o.asset_id = a.id AND o.status_code = 'active'), '[]'::jsonb),
            'age_years', CASE WHEN a.year_built IS NOT NULL THEN EXTRACT(year FROM v_on)::integer - a.year_built END) ORDER BY COALESCE(a.parent_asset_id, a.id), a.parent_asset_id NULLS FIRST, a.id)
        FROM assets_immo a WHERE a.building_id = immo_pj_int(p, 'building_id') AND a.valid_from <= v_on AND (a.valid_to IS NULL OR a.valid_to >= v_on)), '[]'::jsonb)));
END $$;

-- Merkmale --------------------------------------------------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION immo_p4_feature_table(p_scope text) RETURNS text LANGUAGE sql IMMUTABLE AS $$
    SELECT CASE p_scope WHEN 'building' THEN 'building_features_immo' WHEN 'unit' THEN 'unit_features_immo' WHEN 'plot' THEN 'plot_features_immo' END
$$;
CREATE OR REPLACE FUNCTION immo_api_immo_features_get(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE v_t text := immo_p4_feature_table(immo_pj_text(p, 'scope')); v_id integer := immo_pj_int(p, 'id'); v_on date := COALESCE(immo_pj_date(p, 'as_of'), CURRENT_DATE); v_res jsonb;
BEGIN
    IF v_t IS NULL THEN PERFORM immo_raise('param', 'Geltungsbereich unbekannt (building, unit, plot)'); END IF;
    PERFORM immo_api_check('operations.read', immo_p4_scope_row(jsonb_build_object(immo_pj_text(p, 'scope') || '_id', v_id)));
    EXECUTE format($q$SELECT COALESCE(jsonb_agg(jsonb_build_object('category_code', ft.category_code, 'feature_type_code', f.feature_type_code, 'name', ft.name, 'value_kind_code', ft.value_kind_code,
              'value', COALESCE(to_jsonb(f.value_bool), to_jsonb(f.value_num), to_jsonb(f.value_text), to_jsonb(f.value_date)), 'valid_from', f.valid_from, 'source_code', f.source_code, 'document_id', f.document_id)
              ORDER BY ft.category_code, ft.sort, f.feature_type_code), '[]'::jsonb)
         FROM %I f JOIN feature_types_immo ft ON ft.code = f.feature_type_code WHERE f.%I = $1 AND f.valid_from <= $2 AND (f.valid_to IS NULL OR f.valid_to >= $2)$q$, v_t, immo_pj_text(p, 'scope') || '_id') INTO v_res USING v_id, v_on;
    RETURN immo_ok(jsonb_build_object('scope', immo_pj_text(p, 'scope'), 'id', v_id, 'as_of', v_on, 'features', v_res));
END $$;
-- Speichern schließt Vorwerte am Vortag; ein unveränderter Wert bleibt, nichts wird doppelt geschrieben
CREATE OR REPLACE FUNCTION immo_api_immo_features_save(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE v_s text := immo_pj_text(p, 'scope'); v_t text := immo_p4_feature_table(v_s); v_id integer := immo_pj_int(p, 'id'); f jsonb; ft feature_types_immo%ROWTYPE; v_from date; v_val jsonb; v_old jsonb; v_n integer := 0; v_same integer := 0; v_row jsonb;
BEGIN
    IF v_t IS NULL THEN PERFORM immo_raise('param', 'Geltungsbereich unbekannt (building, unit, plot)'); END IF;
    PERFORM immo_api_check('operations.write', immo_p4_scope_row(jsonb_build_object(v_s || '_id', v_id)));
    FOR f IN SELECT value FROM jsonb_array_elements(COALESCE(p -> 'features', '[]'::jsonb)) LOOP
        SELECT * INTO ft FROM feature_types_immo WHERE code = f ->> 'feature_type_code';
        IF NOT FOUND THEN PERFORM immo_raise('param', 'Merkmalsart unbekannt', jsonb_build_object('feature_type_code', f ->> 'feature_type_code')); END IF;
        v_from := COALESCE(immo_pj_date(f, 'valid_from'), CURRENT_DATE); v_val := f -> 'value';
        EXECUTE format($q$SELECT COALESCE(to_jsonb(value_bool), to_jsonb(value_num), to_jsonb(value_text), to_jsonb(value_date)) FROM %I WHERE %I = $1 AND feature_type_code = $2 AND valid_to IS NULL ORDER BY valid_from DESC LIMIT 1$q$, v_t, v_s || '_id') INTO v_old USING v_id, ft.code;
        IF v_old IS NOT NULL AND v_old = v_val THEN v_same := v_same + 1; CONTINUE; END IF;
        EXECUTE format('UPDATE %I SET valid_to = $3 WHERE %I = $1 AND feature_type_code = $2 AND valid_to IS NULL AND valid_from < $3', v_t, v_s || '_id') USING v_id, ft.code, v_from - 1;
        v_row := jsonb_build_object(v_s || '_id', v_id, 'feature_type_code', ft.code, 'valid_from', v_from, 'source_code', COALESCE(immo_pj_text(f, 'source_code'), 'manual'), 'source_ref', immo_pj_text(f, 'source_ref'), 'document_id', immo_pj_int(f, 'document_id'),
            'measure_unit_code', ft.measure_unit_code);
        v_row := v_row || CASE ft.value_kind_code WHEN 'bool' THEN jsonb_build_object('value_bool', v_val) WHEN 'num' THEN jsonb_build_object('value_num', v_val) WHEN 'date' THEN jsonb_build_object('value_date', v_val)
                    WHEN 'number' THEN jsonb_build_object('value_num', v_val) WHEN 'choice' THEN jsonb_build_object('choice_id', v_val) WHEN 'boolean' THEN jsonb_build_object('value_bool', v_val) ELSE jsonb_build_object('value_text', v_val) END;
        PERFORM immo_p4_save_row(v_t, v_row); v_n := v_n + 1;
    END LOOP;
    RETURN immo_ok(jsonb_build_object('saved', v_n, 'unchanged', v_same));
END $$;

-- Energie ---------------------------------------------------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION immo_api_immo_energy_certificate_save(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE v jsonb := COALESCE(p -> 'certificate', immo_p4_obj(p)); c jsonb;
BEGIN PERFORM immo_p4_check('operations.write', v, 'energy_certificates_immo', immo_pj_bigint(v, 'id'));
    c := immo_p4_save_row('energy_certificates_immo', v);
    RETURN immo_ok(jsonb_build_object('certificate', c, 'status', immo_energy_certificate_status(immo_pj_int(c, 'building_id'), CURRENT_DATE)));
END $$;
CREATE OR REPLACE FUNCTION immo_api_immo_energy_certificate_status(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
BEGIN PERFORM immo_p4_check('operations.read', p);
    RETURN immo_api_wrap(immo_energy_certificate_status(immo_pj_int(p, 'building_id'), COALESCE(immo_pj_date(p, 'as_of'), CURRENT_DATE)), 'status');
END $$;
CREATE OR REPLACE FUNCTION immo_api_immo_energy_estimate(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
BEGIN PERFORM immo_p4_check(CASE WHEN COALESCE(immo_pj_bool(p, 'persist'), false) THEN 'operations.write' ELSE 'operations.read' END, p);
    RETURN immo_api_wrap(immo_energy_estimate(immo_pj_int(p, 'building_id'), COALESCE(immo_pj_int(p, 'years'), 3), p -> 'inputs', COALESCE(immo_pj_date(p, 'as_of'), CURRENT_DATE),
                                              COALESCE(immo_pj_bool(p, 'persist'), false), COALESCE(immo_pj_text(p, 'scope_code'), 'whole_building')), 'estimate');
END $$;
CREATE OR REPLACE FUNCTION immo_api_immo_climate_factors_import(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE r jsonb; v_n integer := 0;
BEGIN PERFORM immo_api_check('operations.write', p, true);
    IF jsonb_typeof(COALESCE(p -> 'rows', '[]'::jsonb)) <> 'array' THEN PERFORM immo_raise('param', 'rows muss eine Liste sein', jsonb_build_object('field', 'rows')); END IF;
    FOR r IN SELECT value FROM jsonb_array_elements(COALESCE(p -> 'rows', '[]'::jsonb)) LOOP
        IF jsonb_typeof(r) <> 'object' THEN PERFORM immo_raise('param', 'Jede Zeile muss ein Objekt sein', jsonb_build_object('field', 'rows')); END IF;
        IF NOT EXISTS (SELECT 1 FROM climate_factors_immo WHERE zip = r ->> 'zip' AND month_start = immo_pj_date(r, 'month_start')) THEN
            PERFORM immo_p4_save_row('climate_factors_immo', r || jsonb_build_object('source_code', COALESCE(immo_pj_text(p, 'source_code'), 'import'), 'source_ref', immo_pj_text(p, 'source_ref')));
            v_n := v_n + 1;
        END IF;
    END LOOP;
    RETURN immo_ok(jsonb_build_object('imported', v_n));
END $$;
CREATE OR REPLACE FUNCTION immo_api_immo_listing_energy_disclosure(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
BEGIN PERFORM immo_p4_check('operations.read', p, 'listings_immo', immo_pj_bigint(p, 'listing_id'));
    RETURN immo_api_wrap(immo_listing_energy_disclosure(immo_pj_int(p, 'listing_id')), 'disclosure');
END $$;

-- Bauakte ---------------------------------------------------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION immo_api_immo_permit_save(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE v jsonb := COALESCE(p -> 'permit', immo_p4_obj(p));
BEGIN PERFORM immo_p4_check('operations.write', v, 'building_permits_immo', immo_pj_bigint(v, 'id'));
    RETURN immo_ok(jsonb_build_object('permit', immo_p4_save_row('building_permits_immo', v)));
END $$;
-- Checkliste: alle Punkte der Art mit Stand der Prüfung; mit items werden Punkte gesetzt [{permit_item_id, status_code, done_on, result_text}]
CREATE OR REPLACE FUNCTION immo_api_immo_permit_checklist(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE v_id integer := immo_pj_int(p, 'permit_id'); x jsonb; v_t text; v_total integer; v_done integer;
BEGIN PERFORM immo_p4_check(CASE WHEN p -> 'items' IS NOT NULL THEN 'operations.write' ELSE 'operations.read' END, p, 'building_permits_immo', v_id);
    SELECT permit_type_code INTO v_t FROM building_permits_immo WHERE id = v_id;
    IF v_t IS NULL THEN PERFORM immo_raise('not_found', 'Der Vorgang gibt es nicht', jsonb_build_object('permit_id', v_id)); END IF;
    FOR x IN SELECT value FROM jsonb_array_elements(COALESCE(p -> 'items', '[]'::jsonb)) LOOP
        IF EXISTS (SELECT 1 FROM building_permit_checks_immo WHERE permit_id = v_id AND permit_item_id = (x ->> 'permit_item_id')::integer) THEN
            PERFORM immo_p4_save_row('building_permit_checks_immo', x || jsonb_build_object('id', (SELECT id FROM building_permit_checks_immo WHERE permit_id = v_id AND permit_item_id = (x ->> 'permit_item_id')::integer)));
        ELSE PERFORM immo_p4_save_row('building_permit_checks_immo', x || jsonb_build_object('permit_id', v_id));
        END IF;
    END LOOP;
    SELECT count(*), count(*) FILTER (WHERE c.status_code IN ('done', 'not_applicable')) INTO v_total, v_done FROM permit_checklist_items_immo i LEFT JOIN building_permit_checks_immo c ON c.permit_item_id = i.id AND c.permit_id = v_id WHERE i.permit_type_code = v_t AND i.active;
    RETURN immo_ok(jsonb_build_object('permit', (SELECT to_jsonb(b) FROM building_permits_immo b WHERE b.id = v_id), 'total', v_total, 'done', v_done,
        'progress_pct', CASE WHEN v_total > 0 THEN round(100.0 * v_done / v_total, 1) END,
        'items', COALESCE((SELECT jsonb_agg(jsonb_build_object('permit_item_id', i.id, 'code', i.code, 'name', i.name, 'area', i.area, 'legal_ref', i.legal_ref, 'status_code', COALESCE(c.status_code, 'open'), 'done_on', c.done_on, 'result_text', c.result_text) ORDER BY i.sort, i.id)
            FROM permit_checklist_items_immo i LEFT JOIN building_permit_checks_immo c ON c.permit_item_id = i.id AND c.permit_id = v_id WHERE i.permit_type_code = v_t AND i.active), '[]'::jsonb)));
END $$;

-- Gewährleistung, Versicherung -------------------------------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION immo_api_immo_warranty_deadlines(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
BEGIN PERFORM immo_p4_check('operations.read', p);
    RETURN immo_api_wrap(immo_warranty_deadlines(COALESCE(immo_pj_date(p, 'as_of'), CURRENT_DATE), COALESCE(immo_pj_int(p, 'horizon_days'), 365)), 'warranties');
END $$;
-- Mangel rügen: setzt defect_notified_on und Zustand
CREATE OR REPLACE FUNCTION immo_api_immo_warranty_notify_defect(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE v_id integer := immo_pj_int(p, 'warranty_id');
BEGIN PERFORM immo_p4_check('operations.write', p, 'warranties_immo', v_id);
    UPDATE warranties_immo SET defect_notified_on = COALESCE(immo_pj_date(p, 'notified_on'), CURRENT_DATE), status_code = 'defect_notified', note = COALESCE(immo_pj_text(p, 'note'), note) WHERE id = v_id;
    IF NOT FOUND THEN PERFORM immo_raise('not_found', 'Die Gewährleistung gibt es nicht', jsonb_build_object('warranty_id', v_id)); END IF;
    RETURN immo_ok(jsonb_build_object('warranty', (SELECT to_jsonb(w) FROM warranties_immo w WHERE w.id = v_id)));
END $$;
-- Versicherung in einer Transaktion: Vertrag (Typ insurance), Police, Bausteine, Prämienposition, Versicherer
CREATE OR REPLACE FUNCTION immo_api_immo_insurance_save(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE v_c integer := immo_pj_int(p, 'contract_id'); v_pol jsonb; v_pr jsonb := p -> 'premium'; v_from date := COALESCE(immo_pj_date(p, 'valid_from'), CURRENT_DATE); v_item integer;
BEGIN PERFORM immo_p4_check('operations.write', p, 'contracts_immo', v_c);
    IF v_c IS NULL THEN
        IF immo_pj_int(p, 'owner_id') IS NULL THEN PERFORM immo_raise('param', 'Der Eigentümer fehlt (owner_id)'); END IF;
        IF NOT EXISTS (SELECT 1 FROM owners_immo o WHERE o.id = immo_pj_int(p, 'owner_id')) THEN PERFORM immo_raise('owner_not_found', 'Eigentümer nicht gefunden', jsonb_build_object('owner_id', immo_pj_int(p, 'owner_id'))); END IF;
        INSERT INTO contracts_immo (contract_type_code, title, owner_id, valid_from) VALUES ('insurance', COALESCE(immo_pj_text(p, 'title'), 'Versicherung ' || COALESCE(immo_pj_text(p, 'policy_no'), '')), immo_pj_int(p, 'owner_id'), v_from) RETURNING id INTO v_c;
    END IF;
    v_pol := immo_p4_save_row('insurance_policies_immo', jsonb_strip_nulls(jsonb_build_object('contract_id', v_c, 'branch_code', immo_pj_text(p, 'branch_code'), 'policy_no', immo_pj_text(p, 'policy_no'),
        'payment_interval_code', immo_pj_text(p, 'payment_interval_code'), 'main_due_month', immo_pj_int(p, 'main_due_month'), 'main_due_day', immo_pj_int(p, 'main_due_day'))));
    IF immo_pj_int(p, 'insurer_party_id') IS NOT NULL AND NOT EXISTS (SELECT 1 FROM contract_parties_immo WHERE contract_id = v_c AND party_id = immo_pj_int(p, 'insurer_party_id') AND role_type_code = 'insurer') THEN
        INSERT INTO contract_parties_immo (contract_id, party_id, role_type_code, is_primary, valid_from) VALUES (v_c, immo_pj_int(p, 'insurer_party_id'), 'insurer', true, v_from);
    END IF;
    IF v_pr IS NOT NULL AND (v_pr ->> 'amount') IS NOT NULL THEN
        SELECT id INTO v_item FROM contract_items_immo WHERE contract_id = v_c AND item_type_code = 'insurance_premium' AND valid_to IS NULL ORDER BY valid_from DESC LIMIT 1;
        IF v_item IS NULL THEN
            INSERT INTO contract_items_immo (contract_id, item_type_code, amount, interval_code, valid_from) VALUES (v_c, 'insurance_premium', immo_p4_num(v_pr, 'amount'), COALESCE(immo_pj_text(v_pr, 'interval_code'), 'yearly'), COALESCE(immo_pj_date(v_pr, 'valid_from'), v_from));
        ELSE UPDATE contract_items_immo SET amount = immo_p4_num(v_pr, 'amount'), interval_code = COALESCE(immo_pj_text(v_pr, 'interval_code'), interval_code) WHERE id = v_item;
        END IF;
    END IF;
    RETURN immo_ok(jsonb_build_object('contract_id', v_c, 'policy', v_pol, 'coverages', immo_p4_save_rows('insurance_coverages_immo', p -> 'coverages', jsonb_build_object('policy_contract_id', v_c))));
END $$;
CREATE OR REPLACE FUNCTION immo_api_immo_insurance_deadlines(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
BEGIN PERFORM immo_p4_check('operations.read', p);
    RETURN immo_api_wrap(immo_insurance_deadlines(COALESCE(immo_pj_date(p, 'as_of'), CURRENT_DATE), COALESCE(immo_pj_int(p, 'horizon_days'), 365)), 'policies');
END $$;
CREATE OR REPLACE FUNCTION immo_api_immo_claim_save(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE v jsonb := COALESCE(p -> 'claim', immo_p4_obj(p));
BEGIN PERFORM immo_p4_check('claim.write', v, 'claims_immo', immo_pj_bigint(v, 'id'));
    RETURN immo_ok(jsonb_build_object('claim', immo_p4_save_row('claims_immo', v)));
END $$;

-- Aufträge, Angebote, Mängel ---------------------------------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION immo_api_immo_work_order_save(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE v jsonb := COALESCE(p -> 'work_order', immo_p4_obj(p));
BEGIN PERFORM immo_p4_check('operations.write', v, 'work_orders_immo', immo_pj_bigint(v, 'id'));
    RETURN immo_ok(jsonb_build_object('work_order', immo_p4_save_row('work_orders_immo', v)));
END $$;
-- Angebot speichern; Rang nach Nettobetrag, Differenz zum Budget
CREATE OR REPLACE FUNCTION immo_api_immo_quote_save(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE v jsonb := COALESCE(p -> 'quote', immo_p4_obj(p)); v_wo integer := immo_pj_int(v, 'work_order_id'); v_budget numeric; q jsonb;
BEGIN PERFORM immo_p4_check('operations.write', v, 'work_orders_immo', v_wo);
    q := immo_p4_save_row('quotes_immo', v);
    UPDATE quotes_immo x SET ranking = r.rk FROM (SELECT id, rank() OVER (ORDER BY net_amount) rk FROM quotes_immo WHERE work_order_id = v_wo) r WHERE r.id = x.id;
    SELECT budget_amount INTO v_budget FROM work_orders_immo WHERE id = v_wo;
    RETURN immo_ok(jsonb_build_object('quote', (SELECT to_jsonb(x) FROM quotes_immo x WHERE x.id = (q ->> 'id')::integer), 'budget', v_budget,
        'quotes', COALESCE((SELECT jsonb_agg(to_jsonb(x) || jsonb_build_object('diff_to_budget', x.net_amount - v_budget) ORDER BY x.ranking, x.id) FROM quotes_immo x WHERE x.work_order_id = v_wo), '[]'::jsonb)));
END $$;
CREATE OR REPLACE FUNCTION immo_api_immo_quote_accept(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE v_q integer := immo_pj_int(p, 'quote_id');
BEGIN PERFORM immo_p4_check('operations.write', p, 'quotes_immo', v_q);
    RETURN immo_api_wrap(immo_quote_accept(v_q, immo_pj_text(p, 'rejected_reason')), 'quote');
END $$;
-- Mangel: Antwortfrist wird aus dem Rechtsparameter defect.response_days gesetzt, wenn sie fehlt (ohne Parameter bleibt sie leer, nichts wird angenommen)
CREATE OR REPLACE FUNCTION immo_api_immo_defect_save(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE v jsonb := COALESCE(p -> 'defect', immo_p4_obj(p)); d jsonb; v_days integer;
BEGIN PERFORM immo_p4_check('operations.write', v, 'defects_immo', immo_pj_bigint(v, 'id'));
    IF (v ->> 'id') IS NULL THEN
        v := jsonb_build_object('reported_on', CURRENT_DATE, 'status_code', (SELECT code FROM defect_statuses_immo ORDER BY sort LIMIT 1)) || v;
        IF (v ->> 'response_due_on') IS NULL THEN
            BEGIN v_days := round(immo_p4_pnum('defect.response_days', immo_pj_date(v, 'reported_on'), NULL))::integer;
            EXCEPTION WHEN OTHERS THEN v_days := NULL;  -- Parameter nicht gepflegt: keine Frist geraten
            END;
            -- Kein Rechtsparameter: die Einstellung defect_response_days (kein Rechtswert, ohne Standard) des Mandanten
            IF v_days IS NULL THEN v_days := immo_setting_num('defect_response_days', immo_pj_int(v, 'owner_id'), immo_pj_int(v, 'building_id'))::integer; END IF;
            IF v_days IS NOT NULL THEN v := v || jsonb_build_object('response_due_on', immo_pj_date(v, 'reported_on') + v_days); END IF;
        END IF;
    END IF;
    d := immo_p4_save_row('defects_immo', v);
    RETURN immo_ok(jsonb_build_object('defect', d, 'response_due_on', d -> 'response_due_on'));
END $$;
CREATE OR REPLACE FUNCTION immo_api_immo_defect_board(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
BEGIN PERFORM immo_p4_check('operations.read', p);
    RETURN immo_ok(jsonb_build_object('board', COALESCE((SELECT jsonb_object_agg(s.code, COALESCE(x.items, '[]'::jsonb) ORDER BY s.sort) FROM defect_statuses_immo s
        LEFT JOIN LATERAL (SELECT jsonb_agg(to_jsonb(d) || jsonb_build_object('overdue', d.response_due_on < CURRENT_DATE AND d.acknowledged_on IS NULL) ORDER BY d.reported_on, d.id) items FROM defects_immo d
                            WHERE d.status_code = s.code AND (immo_pj_int(p, 'building_id') IS NULL OR d.building_id = immo_pj_int(p, 'building_id'))) x ON true
        WHERE immo_pj_text(p, 'status') IS NULL OR s.code = immo_pj_text(p, 'status')), '{}'::jsonb)));
END $$;

-- Übergabe, Schlüssel -----------------------------------------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION immo_api_immo_handover_create(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
BEGIN PERFORM immo_p4_check('operations.write', jsonb_build_object('unit_id', immo_pj_int(p, 'unit_id')));
    RETURN immo_api_wrap(immo_handover_create(immo_pj_int(p, 'unit_id'), immo_pj_text(p, 'kind_code'), COALESCE(immo_pj_date(p, 'handover_on'), CURRENT_DATE), immo_pj_int(p, 'contract_id'), immo_pj_int(p, 'party_id'),
        COALESCE(p -> 'attendees', '[]'::jsonb), COALESCE(p -> 'items', '[]'::jsonb), COALESCE(p -> 'readings', '[]'::jsonb), COALESCE(p -> 'keys', '[]'::jsonb), COALESCE(p -> 'options', '{}'::jsonb)), 'handover');
END $$;
CREATE OR REPLACE FUNCTION immo_api_immo_handover_get(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE v_id integer := immo_pj_int(p, 'handover_id'); v_t text;
BEGIN
    SELECT table_name INTO v_t FROM information_schema.tables WHERE table_schema = 'public' AND table_name = 'handovers_immo';
    IF v_t IS NULL THEN PERFORM immo_raise('not_found', 'Übergabeprotokolle sind in dieser Installation nicht vorhanden'); END IF;
    PERFORM immo_p4_check('operations.read', p, 'handovers_immo', v_id);
    RETURN immo_ok(jsonb_build_object('handover', (SELECT to_jsonb(h) FROM handovers_immo h WHERE h.id = v_id),
        'items', COALESCE((SELECT jsonb_agg(to_jsonb(i) ORDER BY i.id) FROM handover_items_immo i WHERE i.handover_id = v_id), '[]'::jsonb),
        'keys', COALESCE((SELECT jsonb_agg(to_jsonb(k) ORDER BY k.id) FROM key_handouts_immo k WHERE k.handover_id = v_id), '[]'::jsonb)));
END $$;
CREATE OR REPLACE FUNCTION immo_api_immo_key_save(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE v jsonb := COALESCE(p -> 'key', immo_p4_obj(p));
BEGIN PERFORM immo_p4_check('operations.write', v, 'keys_immo', immo_pj_bigint(v, 'id'));
    RETURN immo_ok(jsonb_build_object('key', immo_p4_save_row('keys_immo', v)));
END $$;
CREATE OR REPLACE FUNCTION immo_api_immo_key_issue(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE v_k integer := immo_pj_int(p, 'key_id'); v_on date := COALESCE(immo_pj_date(p, 'on'), CURRENT_DATE); h jsonb; v_st text;
BEGIN PERFORM immo_p4_check('operations.write', p, 'keys_immo', v_k);
    SELECT status_code INTO v_st FROM keys_immo WHERE id = v_k;
    IF v_st IS NULL THEN PERFORM immo_raise('not_found', 'Der Schlüssel gibt es nicht', jsonb_build_object('key_id', v_k)); END IF;
    IF EXISTS (SELECT 1 FROM key_handouts_immo WHERE key_id = v_k AND valid_to IS NULL) THEN PERFORM immo_raise('key_issued', 'Der Schlüssel ist noch ausgegeben', jsonb_build_object('key_id', v_k)); END IF;
    h := immo_p4_save_row('key_handouts_immo', jsonb_strip_nulls(jsonb_build_object('key_id', v_k, 'holder_party_id', immo_pj_int(p, 'party_id'), 'holder_text', immo_pj_text(p, 'holder_text'), 'contract_id', immo_pj_int(p, 'contract_id'),
        'handover_id', immo_pj_int(p, 'handover_id'), 'deposit_amount', immo_p4_num(p, 'deposit_amount'), 'valid_from', v_on)));
    UPDATE keys_immo SET status_code = 'issued' WHERE id = v_k;
    RETURN immo_ok(jsonb_build_object('handout', h));
END $$;
CREATE OR REPLACE FUNCTION immo_api_immo_key_return(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE v_k integer := immo_pj_int(p, 'key_id'); v_on date := COALESCE(immo_pj_date(p, 'on'), CURRENT_DATE); v_n integer;
BEGIN PERFORM immo_p4_check('operations.write', p, 'keys_immo', v_k);
    UPDATE key_handouts_immo SET valid_to = v_on WHERE key_id = v_k AND valid_to IS NULL;
    GET DIAGNOSTICS v_n = ROW_COUNT;
    IF v_n = 0 THEN PERFORM immo_raise('key_not_issued', 'Der Schlüssel ist nicht ausgegeben', jsonb_build_object('key_id', v_k)); END IF;
    UPDATE keys_immo SET status_code = CASE WHEN immo_pj_bool(p, 'lost') IS TRUE THEN 'lost' ELSE 'in_stock' END WHERE id = v_k;
    RETURN immo_ok(jsonb_build_object('handout', (SELECT to_jsonb(h) FROM key_handouts_immo h WHERE h.key_id = v_k ORDER BY h.valid_from DESC, h.id DESC LIMIT 1)));
END $$;

-- Neuvermietung ---------------------------------------------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION immo_api_immo_listing_save(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE v jsonb := COALESCE(p -> 'listing', immo_p4_obj(p));
BEGIN PERFORM immo_p4_check('operations.write', v, 'listings_immo', immo_pj_bigint(v, 'id'));
    IF (v ->> 'id') IS NULL THEN v := jsonb_build_object('status_code', (SELECT code FROM listing_statuses_immo ORDER BY sort LIMIT 1), 'valid_from', CURRENT_DATE) || v; END IF;
    RETURN immo_ok(jsonb_build_object('listing', immo_p4_save_row('listings_immo', v)));
END $$;
-- Veröffentlichen führt die Pflichtangaben-Prüfung nach § 87 GEG aus; fehlen Pflichtangaben, bleibt das Inserat Entwurf und die Befunde werden zurückgegeben
CREATE OR REPLACE FUNCTION immo_api_immo_listing_publish(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE v_l integer := immo_pj_int(p, 'listing_id'); d jsonb; v_pub boolean;
BEGIN PERFORM immo_p4_check('operations.write', p, 'listings_immo', v_l);
    d := immo_listing_energy_disclosure(v_l);
    v_pub := COALESCE((d ->> 'complete')::boolean, false) OR COALESCE(immo_pj_bool(p, 'force'), false);
    IF v_pub THEN UPDATE listings_immo SET status_code = 'published' WHERE id = v_l; END IF;
    RETURN immo_ok(jsonb_build_object('published', v_pub, 'disclosure', d, 'channels', COALESCE(p -> 'channels', '[]'::jsonb), 'listing', (SELECT to_jsonb(l) FROM listings_immo l WHERE l.id = v_l)));
END $$;
CREATE OR REPLACE FUNCTION immo_api_immo_applicant_save(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE v jsonb := COALESCE(p -> 'applicant', immo_p4_obj(p));
BEGIN PERFORM immo_p4_check('operations.write', v, 'applicants_immo', immo_pj_bigint(v, 'id'));
    IF (v ->> 'id') IS NULL THEN v := jsonb_build_object('status_code', (SELECT code FROM applicant_statuses_immo ORDER BY sort LIMIT 1), 'inquiry_on', CURRENT_DATE) || v; END IF;
    RETURN immo_ok(jsonb_build_object('applicant', immo_p4_save_row('applicants_immo', v)));
END $$;
CREATE OR REPLACE FUNCTION immo_api_immo_applicant_status(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
BEGIN PERFORM immo_p4_check('operations.write', p, 'applicants_immo', immo_pj_bigint(p, 'applicant_id'));
    RETURN immo_api_wrap(immo_applicant_set_status(immo_pj_int(p, 'applicant_id'), immo_pj_text(p, 'status_code'), immo_pj_text(p, 'decision_note')), 'applicant');
END $$;
CREATE OR REPLACE FUNCTION immo_api_immo_viewing_save(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE v jsonb := COALESCE(p -> 'viewing', immo_p4_obj(p));
BEGIN PERFORM immo_p4_check('operations.write', v, 'viewings_immo', immo_pj_bigint(v, 'id'));
    RETURN immo_ok(jsonb_build_object('viewing', immo_p4_save_row('viewings_immo', v)));
END $$;
CREATE OR REPLACE FUNCTION immo_api_immo_applicants_purge(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
BEGIN PERFORM immo_api_check('privacy.process', p, true);
    RETURN immo_api_wrap(immo_applicants_purge(COALESCE(immo_pj_date(p, 'as_of'), CURRENT_DATE)), 'purged');
END $$;

-- Empfehlungen der Domäne 60: nur lesend, direkt aus den Regelfunktionen (nichts wird angelegt); für das Anlegen gilt immoRecommendationsRefresh
CREATE OR REPLACE FUNCTION immo_api_immo_recommendations60(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE r record; v_res jsonb; v_out jsonb := '[]'::jsonb; i jsonb; v_b integer := immo_pj_int(p, 'building_id');
BEGIN PERFORM immo_p4_check('operations.read', p);
    FOR r IN SELECT code, trigger_function, name FROM recommendation_rules_immo WHERE active AND category_code IN ('energy', 'maintenance', 'insurance', 'legal_deadline')
              AND trigger_function ~ '^immo_[a-z0-9_]+$' AND to_regprocedure(trigger_function || '(integer,jsonb)') IS NOT NULL
              AND code IN ('energy_cert_expiring', 'energy_cert_missing', 'epc_missing_vacant', 'estimate_stale', 'obligation_overdue', 'obligation_due_soon', 'obligation_unknown_due', 'heating_inspection_60b',
                           'legionella_cycle', 'warranty_ending', 'insurance_notice_window', 'defect_overdue', 'work_order_over_budget', 'key_not_returned', 'permit_conditions_open') ORDER BY sort, id LOOP
        BEGIN
            EXECUTE format('SELECT to_jsonb(%I($1, $2))', r.trigger_function) INTO v_res USING immo_pj_int(p, 'owner_id'), COALESCE(p, '{}'::jsonb);
        EXCEPTION WHEN OTHERS THEN CONTINUE;
        END;
        IF v_res IS NULL OR jsonb_typeof(v_res) <> 'array' THEN CONTINUE; END IF;
        FOR i IN SELECT value FROM jsonb_array_elements(v_res) LOOP
            IF v_b IS NOT NULL AND i ->> 'entity_type' = 'building' AND (i ->> 'entity_id')::integer <> v_b THEN CONTINUE; END IF;
            v_out := v_out || jsonb_build_array(i || jsonb_build_object('rule_code', r.code, 'rule_name', r.name));
        END LOOP;
    END LOOP;
    RETURN immo_ok(jsonb_build_object('recommendations', v_out));
END $$;

COMMENT ON FUNCTION immo_api_immo_obligations_due(jsonb) IS 'API-Aktion (immoObligationsDue): Pflichtenkalender; prüft zuerst Recht und Geltungsbereich. @param jsonb p Nutzlast der Aktion. @testdata {"as_of": "2026-12-09", "building_id": 8, "horizon_days": 365}';
COMMENT ON FUNCTION immo_api_immo_obligation_record(jsonb) IS 'API-Aktion (immoObligationRecord): Erledigung einer Pflicht eintragen; prüft zuerst Recht und Geltungsbereich. @param jsonb p Nutzlast der Aktion. @testdata {"obligation_id": 5, "done_on": "2026-12-01", "result_code": "ok"}';
COMMENT ON FUNCTION immo_api_immo_obligation_save(jsonb) IS 'API-Aktion (immoObligationSave): Pflicht anlegen oder ändern; prüft zuerst Recht und Geltungsbereich. @param jsonb p Nutzlast der Aktion. @testdata {"obligation": {"obligation_type_code": "heating_check_60b", "building_id": 8}}';
COMMENT ON FUNCTION immo_api_immo_obligation_types(jsonb) IS 'API-Aktion (immoObligationTypes): Katalog der Pflichtarten mit Rechtsstand; prüft zuerst Recht und Geltungsbereich. @param jsonb p Nutzlast der Aktion. @testdata {"category_code": "heating"}';
COMMENT ON FUNCTION immo_api_immo_asset_save(jsonb) IS 'API-Aktion (immoAssetSave): Anlage mit Energieträgern und versorgten Einheiten speichern; prüft zuerst Recht und Geltungsbereich. @param jsonb p Nutzlast der Aktion. @testdata {"asset": {"building_id": 8, "asset_type_code": "gas_boiler", "name": "Kessel"}, "energy_sources": [], "units": [], "propose_obligations": true}';
COMMENT ON FUNCTION immo_api_immo_asset_change(jsonb) IS 'API-Aktion (immoAssetChange): Änderung einer Anlage zum Stichtag; prüft zuerst Recht und Geltungsbereich. @param jsonb p Nutzlast der Aktion. @testdata {"asset_id": 3, "change_on": "2027-01-01", "kind": "decommission"}';
COMMENT ON FUNCTION immo_api_immo_asset_list(jsonb) IS 'API-Aktion (immoAssetList): Anlagenbaum mit Versorgung und Pflichten; prüft zuerst Recht und Geltungsbereich. @param jsonb p Nutzlast der Aktion. @testdata {"building_id": 8}';
COMMENT ON FUNCTION immo_api_immo_features_get(jsonb) IS 'API-Aktion (immoFeaturesGet): Merkmale eines Objekts; prüft zuerst Recht und Geltungsbereich. @param jsonb p Nutzlast der Aktion. @testdata {"scope": "building", "id": 8}';
COMMENT ON FUNCTION immo_api_immo_features_save(jsonb) IS 'API-Aktion (immoFeaturesSave): Merkmale speichern (schließt Vorwerte); prüft zuerst Recht und Geltungsbereich. @param jsonb p Nutzlast der Aktion. @testdata {"scope": "building", "id": 8, "features": []}';
COMMENT ON FUNCTION immo_api_immo_energy_certificate_save(jsonb) IS 'API-Aktion (immoEnergyCertificateSave): Energieausweis speichern; prüft zuerst Recht und Geltungsbereich. @param jsonb p Nutzlast der Aktion. @testdata {"certificate": {"building_id": 8, "scope_code": "whole_building", "kind_code": "consumption"}}';
COMMENT ON FUNCTION immo_api_immo_energy_certificate_status(jsonb) IS 'API-Aktion (immoEnergyCertificateStatus): Ausweisstatus des Hauses; prüft zuerst Recht und Geltungsbereich. @param jsonb p Nutzlast der Aktion. @testdata {"building_id": 8}';
COMMENT ON FUNCTION immo_api_immo_energy_estimate(jsonb) IS 'API-Aktion (immoEnergyEstimate): inoffizieller Verbrauchskennwert (kein Energieausweis); prüft zuerst Recht und Geltungsbereich. @param jsonb p Nutzlast der Aktion. @testdata {"building_id": 8, "years": 3}';
COMMENT ON FUNCTION immo_api_immo_climate_factors_import(jsonb) IS 'API-Aktion (immoClimateFactorsImport): Klimafaktoren importieren; prüft zuerst Recht und Geltungsbereich. @param jsonb p Nutzlast der Aktion. @testdata {"source_ref": "DWD", "rows": [{"zip": "15366", "month_start": "2025-01-01", "kf": 1.1, "period_months": 1}]}';
COMMENT ON FUNCTION immo_api_immo_listing_energy_disclosure(jsonb) IS 'API-Aktion (immoListingEnergyDisclosure): Pflichtangaben im Inserat prüfen (§ 87 GEG); prüft zuerst Recht und Geltungsbereich. @param jsonb p Nutzlast der Aktion. @testdata {"listing_id": 4}';
COMMENT ON FUNCTION immo_api_immo_permit_save(jsonb) IS 'API-Aktion (immoPermitSave): Bauakte-Vorgang speichern; prüft zuerst Recht und Geltungsbereich. @param jsonb p Nutzlast der Aktion. @testdata {"permit": {"building_id": 8, "permit_type_code": "building_permit", "file_no": "B-1/26"}}';
COMMENT ON FUNCTION immo_api_immo_permit_checklist(jsonb) IS 'API-Aktion (immoPermitChecklist): Checkliste der Folgen eines Vorgangs; prüft zuerst Recht und Geltungsbereich. @param jsonb p Nutzlast der Aktion. @testdata {"permit_id": 2}';
COMMENT ON FUNCTION immo_api_immo_warranty_deadlines(jsonb) IS 'API-Aktion (immoWarrantyDeadlines): Gewährleistungsfristen; prüft zuerst Recht und Geltungsbereich. @param jsonb p Nutzlast der Aktion. @testdata {"as_of": "2026-12-09", "horizon_days": 365}';
COMMENT ON FUNCTION immo_api_immo_warranty_notify_defect(jsonb) IS 'API-Aktion (immoWarrantyNotifyDefect): Mangel rügen; prüft zuerst Recht und Geltungsbereich. @param jsonb p Nutzlast der Aktion. @testdata {"warranty_id": 2, "notified_on": "2026-12-09"}';
COMMENT ON FUNCTION immo_api_immo_insurance_save(jsonb) IS 'API-Aktion (immoInsuranceSave): Versicherung mit Police, Bausteinen und Prämie speichern; prüft zuerst Recht und Geltungsbereich. @param jsonb p Nutzlast der Aktion. @testdata {"owner_id": 1, "branch_code": "building", "policy_no": "P-1", "coverages": [], "premium": {"amount": 900, "interval_code": "yearly"}}';
COMMENT ON FUNCTION immo_api_immo_insurance_deadlines(jsonb) IS 'API-Aktion (immoInsuranceDeadlines): Versicherungsfristen; prüft zuerst Recht und Geltungsbereich. @param jsonb p Nutzlast der Aktion. @testdata {"as_of": "2026-12-09", "horizon_days": 365}';
COMMENT ON FUNCTION immo_api_immo_claim_save(jsonb) IS 'API-Aktion (immoClaimSave): Schaden oder Forderung speichern; prüft zuerst Recht und Geltungsbereich. @param jsonb p Nutzlast der Aktion. @testdata {"claim": {"owner_id": 1, "claim_type_code": "damage"}}';
COMMENT ON FUNCTION immo_api_immo_work_order_save(jsonb) IS 'API-Aktion (immoWorkOrderSave): Auftrag speichern; prüft zuerst Recht und Geltungsbereich. @param jsonb p Nutzlast der Aktion. @testdata {"work_order": {"building_id": 8, "title": "Dachrinne", "kind_code": "repair"}}';
COMMENT ON FUNCTION immo_api_immo_quote_save(jsonb) IS 'API-Aktion (immoQuoteSave): Angebot speichern, Rang und Abstand zum Budget; prüft zuerst Recht und Geltungsbereich. @param jsonb p Nutzlast der Aktion. @testdata {"quote": {"work_order_id": 3, "vendor_id": 5, "net_amount": 1500}}';
COMMENT ON FUNCTION immo_api_immo_quote_accept(jsonb) IS 'API-Aktion (immoQuoteAccept): Angebot annehmen; prüft zuerst Recht und Geltungsbereich. @param jsonb p Nutzlast der Aktion. @testdata {"quote_id": 6}';
COMMENT ON FUNCTION immo_api_immo_defect_save(jsonb) IS 'API-Aktion (immoDefectSave): Mangel melden oder ändern; prüft zuerst Recht und Geltungsbereich. @param jsonb p Nutzlast der Aktion. @testdata {"defect": {"building_id": 8, "category_code": "water", "description": "Feuchter Fleck"}}';
COMMENT ON FUNCTION immo_api_immo_defect_board(jsonb) IS 'API-Aktion (immoDefectBoard): Mängel nach Zustand; prüft zuerst Recht und Geltungsbereich. @param jsonb p Nutzlast der Aktion. @testdata {"building_id": 8}';
COMMENT ON FUNCTION immo_api_immo_handover_create(jsonb) IS 'API-Aktion (immoHandoverCreate): Übergabeprotokoll in einer Transaktion; prüft zuerst Recht und Geltungsbereich. @param jsonb p Nutzlast der Aktion. @testdata {"unit_id": 21, "kind_code": "move_in", "handover_on": "2026-12-09", "items": [], "readings": [], "keys": []}';
COMMENT ON FUNCTION immo_api_immo_handover_get(jsonb) IS 'API-Aktion (immoHandoverGet): Übergabeprotokoll lesen; prüft zuerst Recht und Geltungsbereich. @param jsonb p Nutzlast der Aktion. @testdata {"handover_id": 2}';
COMMENT ON FUNCTION immo_api_immo_key_save(jsonb) IS 'API-Aktion (immoKeySave): Schlüssel speichern; prüft zuerst Recht und Geltungsbereich. @param jsonb p Nutzlast der Aktion. @testdata {"key": {"building_id": 8, "key_no": "S1"}}';
COMMENT ON FUNCTION immo_api_immo_key_issue(jsonb) IS 'API-Aktion (immoKeyIssue): Schlüssel ausgeben; prüft zuerst Recht und Geltungsbereich. @param jsonb p Nutzlast der Aktion. @testdata {"key_id": 3, "party_id": 7, "on": "2026-12-09"}';
COMMENT ON FUNCTION immo_api_immo_key_return(jsonb) IS 'API-Aktion (immoKeyReturn): Schlüssel zurücknehmen; prüft zuerst Recht und Geltungsbereich. @param jsonb p Nutzlast der Aktion. @testdata {"key_id": 3, "on": "2026-12-31"}';
COMMENT ON FUNCTION immo_api_immo_listing_save(jsonb) IS 'API-Aktion (immoListingSave): Inserat speichern; prüft zuerst Recht und Geltungsbereich. @param jsonb p Nutzlast der Aktion. @testdata {"listing": {"unit_id": 21, "title": "2-Zimmer-Wohnung"}}';
COMMENT ON FUNCTION immo_api_immo_listing_publish(jsonb) IS 'API-Aktion (immoListingPublish): Inserat veröffentlichen (Prüfung der Energieangaben); prüft zuerst Recht und Geltungsbereich. @param jsonb p Nutzlast der Aktion. @testdata {"listing_id": 4, "channels": []}';
COMMENT ON FUNCTION immo_api_immo_applicant_save(jsonb) IS 'API-Aktion (immoApplicantSave): Bewerber speichern; prüft zuerst Recht und Geltungsbereich. @param jsonb p Nutzlast der Aktion. @testdata {"applicant": {"listing_id": 4, "contact_name": "Beispiel Interessent"}}';
COMMENT ON FUNCTION immo_api_immo_applicant_status(jsonb) IS 'API-Aktion (immoApplicantStatus): Bewerberstatus setzen, Löschfrist ableiten; prüft zuerst Recht und Geltungsbereich. @param jsonb p Nutzlast der Aktion. @testdata {"applicant_id": 9, "status_code": "declined_by_landlord"}';
COMMENT ON FUNCTION immo_api_immo_viewing_save(jsonb) IS 'API-Aktion (immoViewingSave): Besichtigung speichern; prüft zuerst Recht und Geltungsbereich. @param jsonb p Nutzlast der Aktion. @testdata {"viewing": {"unit_id": 21, "viewing_at": "2026-12-15T10:00:00"}}';
COMMENT ON FUNCTION immo_api_immo_applicants_purge(jsonb) IS 'API-Aktion (immoApplicantsPurge): Bewerberdaten nach Ablauf der Löschfrist anonymisieren (DSGVO); prüft zuerst Recht und Geltungsbereich. @param jsonb p Nutzlast der Aktion. @testdata {"as_of": "2026-12-09"}';
COMMENT ON FUNCTION immo_api_immo_recommendations60(jsonb) IS 'API-Aktion (immoRecommendations60): Empfehlungen des Gebäudebetriebs (nur lesend); prüft zuerst Recht und Geltungsbereich. @param jsonb p Nutzlast der Aktion. @testdata {"building_id": 8}';
COMMENT ON FUNCTION immo_p4_feature_table(text) IS 'Merkmalstabelle zum Geltungsbereich (building, unit, plot)';
