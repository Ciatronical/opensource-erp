-- ============================================================================
-- Paket 4 (Teil A): API-Aktionen der Domäne 50 (Erwerb, Finanzierung, Steuer)
-- Jede Funktion: immo_api_<aktion>(p jsonb) returns jsonb; zuerst Recht und Geltungsbereich prüfen, dann genau eine Fachfunktion.
-- Rechte: finance.read / finance.write / finance.admin, für Ankauf prospect.read / prospect.write / acquisition.close.
-- Namen und Mindestrollen: api_functions_immo.p4.csv
-- ============================================================================

-- Geltungsbereich einer Zeile (Eigentümer, Grundstück, Haus), auch über Verweise (Darlehen, Erwerb, Einheit, Anlage, Inserat, Auftrag, Police)
CREATE OR REPLACE FUNCTION immo_p4_scope_of(p_table text, p_id bigint) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
DECLARE r jsonb; v_owner integer; v_bld integer; v_plot integer; v_id bigint;
BEGIN
    IF p_table IS NULL OR p_id IS NULL OR p_table !~ '^[a-z0-9_]+_immo$' OR to_regclass(p_table) IS NULL THEN RETURN '{}'::jsonb; END IF;
    IF NOT EXISTS (SELECT 1 FROM information_schema.columns WHERE table_schema = 'public' AND table_name = p_table AND column_name = 'id') THEN RETURN '{}'::jsonb; END IF;
    EXECUTE format('SELECT to_jsonb(t) FROM %I t WHERE t.id = $1', p_table) INTO r USING p_id;
    IF r IS NULL THEN RETURN '{}'::jsonb; END IF;
    RETURN immo_p4_scope_row(r);
END $$;

-- Geltungsbereich aus einer Zeile (jsonb)
CREATE OR REPLACE FUNCTION immo_p4_scope_row(r jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
DECLARE v_owner integer := immo_pj_int(r, 'owner_id'); v_bld integer := immo_pj_int(r, 'building_id'); v_plot integer := immo_pj_int(r, 'plot_id'); v_c integer;
BEGIN
    IF v_bld IS NULL AND r ->> 'unit_id' IS NOT NULL THEN SELECT u.building_id INTO v_bld FROM units_immo u WHERE u.id = immo_pj_int(r, 'unit_id'); END IF;
    IF v_bld IS NULL AND r ->> 'asset_id' IS NOT NULL THEN SELECT a.building_id, COALESCE(v_plot, a.plot_id) INTO v_bld, v_plot FROM assets_immo a WHERE a.id = immo_pj_int(r, 'asset_id'); END IF;
    IF v_bld IS NULL AND r ->> 'listing_id' IS NOT NULL THEN SELECT u.building_id INTO v_bld FROM listings_immo l JOIN units_immo u ON u.id = l.unit_id WHERE l.id = immo_pj_int(r, 'listing_id'); END IF;
    IF v_bld IS NULL AND r ->> 'work_order_id' IS NOT NULL THEN SELECT w.building_id INTO v_bld FROM work_orders_immo w WHERE w.id = immo_pj_int(r, 'work_order_id'); END IF;
    IF v_bld IS NULL AND r ->> 'permit_id' IS NOT NULL THEN SELECT w.building_id INTO v_bld FROM building_permits_immo w WHERE w.id = immo_pj_int(r, 'permit_id'); END IF;
    IF v_owner IS NULL THEN
        v_c := COALESCE(immo_pj_int(r, 'loan_id'), immo_pj_int(r, 'policy_contract_id'), immo_pj_int(r, 'contract_id'));
        IF v_c IS NOT NULL THEN SELECT c.owner_id INTO v_owner FROM contracts_immo c WHERE c.id = v_c; END IF;
    END IF;
    IF v_owner IS NULL AND r ->> 'acquisition_id' IS NOT NULL THEN SELECT a.owner_id INTO v_owner FROM acquisitions_immo a WHERE a.id = immo_pj_int(r, 'acquisition_id'); END IF;
    IF v_owner IS NULL AND r ->> 'prospect_id' IS NOT NULL THEN SELECT a.owner_id INTO v_owner FROM prospects_immo a WHERE a.id = immo_pj_int(r, 'prospect_id'); END IF;
    RETURN jsonb_strip_nulls(jsonb_build_object('owner_id', v_owner, 'building_id', v_bld, 'plot_id', v_plot));
END $$;

-- Nutzlast als Objekt (ohne das Feld action); alles andere (null, Liste, Zahl, Text) ist ein Eingabefehler statt eines Rohfehlers
CREATE OR REPLACE FUNCTION immo_p4_obj(p jsonb) RETURNS jsonb LANGUAGE plpgsql IMMUTABLE AS $$
BEGIN
    IF p IS NULL OR jsonb_typeof(p) <> 'object' THEN PERFORM immo_raise('param', 'Die Nutzlast muss ein Objekt sein'); END IF;
    RETURN p - 'action';
END $$;
COMMENT ON FUNCTION immo_p4_obj(jsonb) IS 'Liefert die Nutzlast ohne das Feld action; wirft IMMO_PARAM, wenn die Nutzlast kein Objekt ist';

-- Alle Zeilen, auf die eine Nutzlast verweist (Schlüsselfeld -> Tabelle). Jede einzelne muss im Geltungsbereich des Benutzers liegen, sonst
-- genügte es, den eigenen Eigentümer als owner_id mitzuschicken und eine fremde Zeile per Id anzusprechen.
CREATE OR REPLACE FUNCTION immo_p4_scope_refs(r jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
DECLARE
    v_map jsonb := '{"loan_id":"contracts_immo","contract_id":"contracts_immo","policy_contract_id":"contracts_immo","acquisition_id":"acquisitions_immo","prospect_id":"prospects_immo",
        "base_id":"depreciation_bases_immo","capex_id":"capital_expenditures_immo","expenditure_id":"capital_expenditures_immo","asset_id":"assets_immo","unit_id":"units_immo",
        "listing_id":"listings_immo","work_order_id":"work_orders_immo","permit_id":"building_permits_immo","handover_id":"handovers_immo","key_id":"keys_immo","quote_id":"quotes_immo",
        "defect_id":"defects_immo","obligation_id":"obligations_immo","claim_id":"claims_immo","warranty_id":"warranties_immo","viewing_id":"viewings_immo","applicant_id":"applicants_immo",
        "sheet_id":"land_register_sheets_immo","valuation_id":"valuations_immo","assessment_id":"property_tax_assessments_immo","term_id":"loan_terms_immo"}';
    k text; v_out jsonb := '[]'::jsonb; v_id integer; v_sc jsonb; e text;
BEGIN
    IF r IS NULL OR jsonb_typeof(r) <> 'object' THEN RETURN v_out; END IF;
    FOR k IN SELECT jsonb_object_keys(v_map) LOOP
        IF jsonb_exists(r, k) AND jsonb_typeof(r -> k) IN ('number', 'string') THEN
            v_id := immo_pj_int(r, k);
            IF v_id IS NOT NULL THEN
                v_sc := immo_p4_scope_of(v_map ->> k, v_id);
                IF v_sc <> '{}'::jsonb THEN v_out := v_out || jsonb_build_array(v_sc); END IF;
            END IF;
        END IF;
    END LOOP;
    -- Listen von Kandidaten (Vergleich)
    IF jsonb_typeof(r -> 'prospect_ids') = 'array' THEN
        FOR e IN SELECT jsonb_array_elements_text(r -> 'prospect_ids') LOOP
            IF e ~ '^[0-9]{1,9}$' THEN
                v_sc := immo_p4_scope_of('prospects_immo', e::bigint);
                IF v_sc <> '{}'::jsonb THEN v_out := v_out || jsonb_build_array(v_sc); END IF;
            END IF;
        END LOOP;
    END IF;
    RETURN v_out;
END $$;
COMMENT ON FUNCTION immo_p4_scope_refs(jsonb) IS 'Geltungsbereiche aller Zeilen, auf die eine Nutzlast per Id verweist (Darlehen, Erwerb, Kandidat, Anlage, Inserat und weitere)';

-- Recht prüfen: Geltungsbereich aus Nutzlast und (falls angegeben) der betroffenen Zeile, dazu jede in der Nutzlast per Id angesprochene Zeile
CREATE OR REPLACE FUNCTION immo_p4_check(p_action text, p jsonb, p_table text DEFAULT NULL, p_id bigint DEFAULT NULL) RETURNS void LANGUAGE plpgsql AS $$
DECLARE v_sc jsonb;
BEGIN
    PERFORM immo_api_check(p_action, immo_p4_scope_row(COALESCE(p, '{}'::jsonb)) || COALESCE(immo_p4_scope_of(p_table, p_id), '{}'::jsonb));
    FOR v_sc IN SELECT jsonb_array_elements(immo_p4_scope_refs(p)) LOOP
        PERFORM immo_api_check(p_action, v_sc);
    END LOOP;
END $$;

-- Zeile speichern (Einfügen ohne id, Ändern mit id); nur Spalten, die es gibt; Schlüssel, Zeitstempel und Bearbeiter werden nie übernommen.
-- Zugelassen sind ausschließlich die Tabellen der Domänen 50 und 60 (Liste in der Funktion), nie freie Tabellennamen.
CREATE OR REPLACE FUNCTION immo_p4_save_row(p_table text, p_row jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE
    v_ok   text[] := ARRAY['acquisitions_immo', 'acquisition_objects_immo', 'acquisition_costs_immo', 'land_register_sheets_immo', 'land_register_parcels_immo', 'land_register_entries_immo',
        'encumbrances_immo', 'loans_immo', 'loan_terms_immo', 'loan_disbursements_immo', 'loan_events_immo', 'loan_balances_immo', 'loan_collaterals_immo', 'loan_object_shares_immo', 'market_rates_immo',
        'capital_expenditures_immo', 'depreciation_bases_immo', 'valuations_immo', 'comparative_rents_immo', 'property_tax_assessments_immo', 'prospects_immo',
        'assets_immo', 'asset_energy_sources_immo', 'asset_units_immo', 'building_features_immo', 'unit_features_immo', 'plot_features_immo', 'energy_certificates_immo', 'building_permits_immo',
        'building_permit_checks_immo', 'warranties_immo', 'insurance_policies_immo', 'insurance_coverages_immo', 'claims_immo', 'work_orders_immo', 'quotes_immo', 'defects_immo', 'keys_immo',
        'key_handouts_immo', 'listings_immo', 'applicants_immo', 'viewings_immo', 'obligations_immo', 'climate_factors_immo'];
    v_skip text[] := ARRAY['id', 'created_at', 'created_by', 'updated_at', 'updated_by'];
    v_pk   text := CASE p_table WHEN 'loans_immo' THEN 'contract_id' WHEN 'insurance_policies_immo' THEN 'contract_id' ELSE 'id' END;
    v_cols text[]; v_id text; v_new jsonb; v_exists boolean := false; v_sets text; v_list text;
BEGIN
    IF NOT (p_table = ANY (v_ok)) OR to_regclass(p_table) IS NULL THEN PERFORM immo_raise('param', 'Tabelle nicht zugelassen', jsonb_build_object('table', p_table)); END IF;
    IF p_row IS NULL OR jsonb_typeof(p_row) <> 'object' THEN PERFORM immo_raise('param', 'Die Zeile fehlt', jsonb_build_object('table', p_table)); END IF;
    BEGIN
        v_id := p_row ->> v_pk;
        SELECT array_agg(c.column_name::text ORDER BY c.ordinal_position) INTO v_cols FROM information_schema.columns c
         WHERE c.table_schema = 'public' AND c.table_name = p_table AND jsonb_exists(p_row, c.column_name::text) AND NOT (c.column_name::text = ANY (v_skip)) AND NOT (c.column_name::text = v_pk AND v_pk = 'id');
        IF v_cols IS NULL THEN v_cols := ARRAY[]::text[]; END IF;
        IF v_id IS NOT NULL THEN EXECUTE format('SELECT EXISTS (SELECT 1 FROM %I WHERE %I::text = $1)', p_table, v_pk) INTO v_exists USING v_id; END IF;
        IF v_exists THEN
            v_cols := array_remove(v_cols, v_pk);
            IF cardinality(v_cols) > 0 THEN
                SELECT string_agg(format('%I = r.%I', c, c), ', ') INTO v_sets FROM unnest(v_cols) c;
                EXECUTE format('UPDATE %I t SET %s FROM jsonb_populate_record(NULL::%I, $1) r WHERE t.%I::text = $2', p_table, v_sets, p_table, v_pk) USING p_row, v_id;
            END IF;
        ELSE
            -- Pflicht-Gültigkeitsbeginn ohne Vorgabe: heute (nichts anderes wird geraten)
            IF NOT jsonb_exists(p_row, 'valid_from') AND EXISTS (SELECT 1 FROM information_schema.columns c WHERE c.table_schema = 'public' AND c.table_name = p_table AND c.column_name = 'valid_from' AND c.is_nullable = 'NO' AND c.column_default IS NULL) THEN
                p_row := p_row || jsonb_build_object('valid_from', CURRENT_DATE); v_cols := v_cols || 'valid_from'::text;
            END IF;
            IF v_pk <> 'id' AND v_id IS NOT NULL THEN v_cols := array_prepend(v_pk, array_remove(v_cols, v_pk)); END IF;
            IF cardinality(v_cols) = 0 THEN PERFORM immo_raise('param', 'Keine Felder zum Speichern', jsonb_build_object('table', p_table)); END IF;
            SELECT string_agg(format('%I', c), ', ') INTO v_list FROM unnest(v_cols) c;
            EXECUTE format('INSERT INTO %I (%s) SELECT %s FROM jsonb_populate_record(NULL::%I, $1) r RETURNING %I::text', p_table, v_list, (SELECT string_agg(format('r.%I', c), ', ') FROM unnest(v_cols) c), p_table, v_pk) INTO v_id USING p_row;
        END IF;
    EXCEPTION
        WHEN data_exception OR not_null_violation OR check_violation OR foreign_key_violation OR unique_violation OR invalid_text_representation THEN
            -- Datenbankfehler wegen falscher Eingabe sind Eingabefehler, kein Rohfehler (Fremdschlüssel, Pflichtfelder, Typen, Wertebereiche)
            PERFORM immo_raise('param', 'Die Zeile kann nicht gespeichert werden: ' || SQLERRM, jsonb_build_object('table', p_table, 'sqlstate', SQLSTATE));
    END;
    EXECUTE format('SELECT to_jsonb(t) FROM %I t WHERE t.%I::text = $1', p_table, v_pk) INTO v_new USING v_id;
    RETURN v_new;
END $$;

-- Mehrere Zeilen mit festem Bezug speichern (z. B. Gegenstände eines Erwerbs): p_fk = {spalte: wert} wird jeder Zeile aufgeprägt
CREATE OR REPLACE FUNCTION immo_p4_save_rows(p_table text, p_rows jsonb, p_fk jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE x jsonb; v_out jsonb := '[]'::jsonb;
BEGIN
    IF p_rows IS NULL OR jsonb_typeof(p_rows) <> 'array' THEN RETURN v_out; END IF;
    FOR x IN SELECT value FROM jsonb_array_elements(p_rows) LOOP
        v_out := v_out || jsonb_build_array(immo_p4_save_row(p_table, x || p_fk));
    END LOOP;
    RETURN v_out;
END $$;

-- Ankauf -----------------------------------------------------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION immo_api_get_immo_prospects(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
BEGIN PERFORM immo_p4_check('prospect.read', p);
    RETURN immo_ok(jsonb_build_object('prospects', COALESCE((SELECT jsonb_agg(to_jsonb(x) ORDER BY x.id DESC) FROM prospects_immo x
        WHERE (immo_pj_int(p, 'owner_id') IS NULL OR x.owner_id = immo_pj_int(p, 'owner_id')) AND (immo_pj_text(p, 'status_code') IS NULL OR x.status_code = immo_pj_text(p, 'status_code'))
          AND (x.owner_id IS NULL OR immo_owner_visible(x.owner_id, immo_current_employee()))), '[]'::jsonb)));
END $$;
CREATE OR REPLACE FUNCTION immo_api_save_immo_prospect(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE v jsonb := COALESCE(p -> 'prospect', p);
BEGIN PERFORM immo_p4_check('prospect.write', v, 'prospects_immo', immo_pj_bigint(v, 'id'));
    RETURN immo_ok(jsonb_build_object('prospect', immo_p4_save_row('prospects_immo', v)));
END $$;
CREATE OR REPLACE FUNCTION immo_api_calc_immo_prospect(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
BEGIN PERFORM immo_p4_check('prospect.read', p, 'prospects_immo', immo_pj_bigint(p, 'prospect_id'));
    RETURN immo_api_wrap(immo_prospect_calc(p), 'calculation');
END $$;
CREATE OR REPLACE FUNCTION immo_api_get_immo_prospect_costs(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
BEGIN PERFORM immo_p4_check('prospect.read', p, 'prospects_immo', immo_pj_bigint(p, 'prospect_id'));
    RETURN immo_api_wrap(immo_prospect_costs(p), 'costs');
END $$;
CREATE OR REPLACE FUNCTION immo_api_compare_immo_prospects(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
BEGIN PERFORM immo_p4_check('prospect.read', p);
    RETURN immo_api_wrap(immo_prospect_compare(p), 'comparison');
END $$;
CREATE OR REPLACE FUNCTION immo_api_init_immo_prospect_dd(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
BEGIN PERFORM immo_p4_check('prospect.write', p, 'prospects_immo', immo_pj_bigint(p, 'prospect_id'));
    RETURN immo_api_wrap(immo_prospect_dd_init(p), 'items');
END $$;
CREATE OR REPLACE FUNCTION immo_api_set_immo_prospect_dd(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
BEGIN PERFORM immo_p4_check('prospect.write', p);
    RETURN immo_api_wrap(immo_prospect_dd_set(p), 'item');
END $$;
CREATE OR REPLACE FUNCTION immo_api_get_immo_prospect_risk_report(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
BEGIN PERFORM immo_p4_check('prospect.read', p, 'prospects_immo', immo_pj_bigint(p, 'prospect_id'));
    RETURN immo_api_wrap(immo_prospect_risk_report(p), 'report');
END $$;
CREATE OR REPLACE FUNCTION immo_api_compare_immo_financing(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
BEGIN PERFORM immo_p4_check('prospect.read', p);
    RETURN immo_api_wrap(immo_financing_compare(p), 'offers');
END $$;
CREATE OR REPLACE FUNCTION immo_api_reject_immo_prospect(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
BEGIN PERFORM immo_p4_check('prospect.write', p, 'prospects_immo', immo_pj_bigint(p, 'prospect_id'));
    RETURN immo_api_wrap(immo_prospect_reject(p), 'prospect');
END $$;
CREATE OR REPLACE FUNCTION immo_api_convert_immo_prospect(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
BEGIN PERFORM immo_p4_check('acquisition.close', p, 'prospects_immo', immo_pj_bigint(p, 'prospect_id'));
    RETURN immo_api_wrap(immo_prospect_convert(p), 'acquisition');
END $$;
CREATE OR REPLACE FUNCTION immo_api_check_immo_acquisition_closing(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
BEGIN PERFORM immo_p4_check('prospect.read', p, 'acquisitions_immo', immo_pj_bigint(p, 'acquisition_id'));
    RETURN immo_api_wrap(immo_acquisition_closing_check(p), 'check');
END $$;
CREATE OR REPLACE FUNCTION immo_api_prepare_immo_takeover(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
BEGIN PERFORM immo_p4_check('acquisition.close', p, 'acquisitions_immo', immo_pj_bigint(p, 'acquisition_id'));
    RETURN immo_api_wrap(immo_acquisition_takeover_prepare(p), 'takeover');
END $$;
CREATE OR REPLACE FUNCTION immo_api_get_immo_acquisition_proration(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
BEGIN PERFORM immo_p4_check('finance.read', p, 'acquisitions_immo', immo_pj_bigint(p, 'acquisition_id'));
    RETURN immo_api_wrap(immo_acquisition_proration(p), 'proration');
END $$;

-- Erwerb -----------------------------------------------------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION immo_api_get_immo_acquisitions(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
BEGIN PERFORM immo_p4_check('finance.read', p);
    RETURN immo_ok(jsonb_build_object('acquisitions', COALESCE((
        SELECT jsonb_agg(to_jsonb(a) || jsonb_build_object('speculation', immo_speculation_check(a.id, CURRENT_DATE)) ORDER BY a.deed_date DESC NULLS LAST, a.id DESC)
          FROM acquisitions_immo a
         WHERE (immo_pj_int(p, 'owner_id') IS NULL OR a.owner_id = immo_pj_int(p, 'owner_id'))
           AND (immo_pj_int(p, 'plot_id') IS NULL OR EXISTS (SELECT 1 FROM acquisition_objects_immo o WHERE o.acquisition_id = a.id AND o.plot_id = immo_pj_int(p, 'plot_id')))
           AND (a.owner_id IS NULL OR immo_owner_visible(a.owner_id, immo_current_employee()))), '[]'::jsonb)));
END $$;
CREATE OR REPLACE FUNCTION immo_api_get_immo_acquisition(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE v integer := immo_pj_int(p, 'acquisition_id');
BEGIN PERFORM immo_p4_check('finance.read', p, 'acquisitions_immo', v);
    RETURN immo_ok(jsonb_build_object('acquisition', (SELECT to_jsonb(a) FROM acquisitions_immo a WHERE a.id = v),
        'objects', COALESCE((SELECT jsonb_agg(to_jsonb(o) ORDER BY o.id) FROM acquisition_objects_immo o WHERE o.acquisition_id = v), '[]'::jsonb),
        'costs', COALESCE((SELECT jsonb_agg(to_jsonb(c) ORDER BY c.id) FROM acquisition_costs_immo c WHERE c.acquisition_id = v), '[]'::jsonb),
        'basis', immo_acquisition_basis(v), 'speculation', immo_speculation_check(v, CURRENT_DATE), 'ank_15pct', immo_ank_15pct(v, CURRENT_DATE)));
END $$;
CREATE OR REPLACE FUNCTION immo_api_save_immo_acquisition(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE v jsonb := COALESCE(p -> 'acquisition', '{}'::jsonb); a jsonb; v_id integer; v_obj jsonb; v_cost jsonb;
BEGIN PERFORM immo_p4_check('finance.write', v, 'acquisitions_immo', immo_pj_bigint(v, 'id'));
    a := immo_p4_save_row('acquisitions_immo', v); v_id := (a ->> 'id')::integer;
    v_obj := immo_p4_save_rows('acquisition_objects_immo', p -> 'objects', jsonb_build_object('acquisition_id', v_id));
    v_cost := immo_p4_save_rows('acquisition_costs_immo', p -> 'costs', jsonb_build_object('acquisition_id', v_id));
    RETURN immo_ok(jsonb_build_object('acquisition', a, 'objects', v_obj, 'costs', v_cost, 'basis', immo_acquisition_basis(v_id)));
END $$;
CREATE OR REPLACE FUNCTION immo_api_suggest_immo_price_split(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
BEGIN PERFORM immo_p4_check('finance.read', p, 'acquisitions_immo', immo_pj_bigint(p, 'acquisition_id'));
    RETURN immo_api_wrap(immo_price_split_suggest(p), 'split');
END $$;
CREATE OR REPLACE FUNCTION immo_api_apply_immo_price_split(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
BEGIN PERFORM immo_p4_check('finance.write', p, 'acquisitions_immo', immo_pj_bigint(p, 'acquisition_id'));
    RETURN immo_api_wrap(immo_price_split_apply(p), 'split');
END $$;

-- Grundbuch --------------------------------------------------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION immo_api_get_immo_land_register(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
BEGIN PERFORM immo_p4_check('finance.read', p);
    RETURN immo_api_wrap(immo_land_register_read(p), 'sheets');
END $$;
CREATE OR REPLACE FUNCTION immo_api_save_immo_land_register_sheet(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE v jsonb := COALESCE(p -> 'sheet', '{}'::jsonb); s jsonb;
BEGIN PERFORM immo_p4_check('finance.write', v, 'land_register_sheets_immo', immo_pj_bigint(v, 'id'));
    s := immo_p4_save_row('land_register_sheets_immo', v);
    RETURN immo_ok(jsonb_build_object('sheet', s, 'parcels', immo_p4_save_rows('land_register_parcels_immo', p -> 'parcels', jsonb_build_object('sheet_id', (s ->> 'id')::integer))));
END $$;
CREATE OR REPLACE FUNCTION immo_api_save_immo_land_register_entry(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE v jsonb := COALESCE(p -> 'entry', '{}'::jsonb);
BEGIN PERFORM immo_p4_check('finance.write', p, 'land_register_entries_immo', immo_pj_bigint(v, 'id'));
    RETURN immo_ok(jsonb_build_object('entry', immo_p4_save_row('land_register_entries_immo', v)));
END $$;
CREATE OR REPLACE FUNCTION immo_api_save_immo_encumbrance(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE v jsonb := COALESCE(p -> 'encumbrance', '{}'::jsonb);
BEGIN PERFORM immo_p4_check('finance.write', v, 'encumbrances_immo', immo_pj_bigint(v, 'id'));
    RETURN immo_ok(jsonb_build_object('encumbrance', immo_p4_save_row('encumbrances_immo', v)));
END $$;

-- Darlehen ---------------------------------------------------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION immo_api_get_immo_loans(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
BEGIN PERFORM immo_p4_check('finance.read', p);
    RETURN immo_api_wrap(immo_loans_overview(p), 'loans');
END $$;
CREATE OR REPLACE FUNCTION immo_api_get_immo_loan(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE v integer := immo_pj_int(p, 'loan_id');
BEGIN PERFORM immo_p4_check('finance.read', jsonb_build_object('loan_id', v));
    IF NOT EXISTS (SELECT 1 FROM loans_immo WHERE contract_id = v) THEN PERFORM immo_raise('not_found', 'Das Darlehen gibt es nicht', jsonb_build_object('loan_id', v)); END IF;
    RETURN immo_ok(jsonb_build_object('loan', (SELECT to_jsonb(l) FROM loans_immo l WHERE l.contract_id = v),
        'terms', COALESCE((SELECT jsonb_agg(to_jsonb(t) ORDER BY t.valid_from, t.id) FROM loan_terms_immo t WHERE t.loan_id = v), '[]'::jsonb),
        'disbursements', COALESCE((SELECT jsonb_agg(to_jsonb(d) ORDER BY d.disbursed_on, d.id) FROM loan_disbursements_immo d WHERE d.loan_id = v), '[]'::jsonb),
        'events', COALESCE((SELECT jsonb_agg(to_jsonb(e) ORDER BY e.event_date, e.id) FROM loan_events_immo e WHERE e.loan_id = v), '[]'::jsonb),
        'collaterals', COALESCE((SELECT jsonb_agg(to_jsonb(c) ORDER BY c.id) FROM loan_collaterals_immo c WHERE c.loan_id = v), '[]'::jsonb),
        'shares', COALESCE((SELECT jsonb_agg(to_jsonb(s) ORDER BY s.id) FROM loan_object_shares_immo s WHERE s.loan_id = v), '[]'::jsonb),
        'status', immo_loan_status(jsonb_build_object('loan_id', v)), 'balance', immo_loan_balance(v, COALESCE(immo_pj_date(p, 'on'), CURRENT_DATE))));
END $$;
CREATE OR REPLACE FUNCTION immo_api_save_immo_loan(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE v jsonb := COALESCE(p -> 'loan', '{}'::jsonb) || jsonb_build_object('contract_id', COALESCE(immo_pj_int(p, 'contract_id'), immo_pj_int(p -> 'loan', 'contract_id'))); v_id integer; v_loan jsonb; v_terms jsonb; v_disb jsonb;
BEGIN PERFORM immo_p4_check('finance.write', jsonb_build_object('loan_id', immo_pj_int(v, 'contract_id')));
    IF (v ->> 'contract_id') IS NULL THEN PERFORM immo_raise('param', 'Der Vertrag fehlt (contract_id)'); END IF;
    v_id := immo_pj_int(v, 'contract_id');
    v_loan := immo_p4_save_row('loans_immo', v);
    v_terms := immo_p4_save_rows('loan_terms_immo', p -> 'terms', jsonb_build_object('loan_id', v_id));
    v_disb := immo_p4_save_rows('loan_disbursements_immo', p -> 'disbursements', jsonb_build_object('loan_id', v_id));
    -- Lesende Fachfunktionen sind STABLE und sehen Schreibvorgänge desselben Ausdrucks nicht: Status erst nach dem Speichern abfragen
    RETURN immo_ok(jsonb_build_object('loan', v_loan, 'terms', v_terms, 'disbursements', v_disb, 'status', immo_loan_status(jsonb_build_object('loan_id', v_id))));
END $$;
-- Neue Phase: die laufende Phase endet am Vortag
CREATE OR REPLACE FUNCTION immo_api_save_immo_loan_term(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE v_l integer := immo_pj_int(p, 'loan_id'); t jsonb := COALESCE(p -> 'term', '{}'::jsonb); v_from date; v_row jsonb;
BEGIN PERFORM immo_p4_check('finance.write', jsonb_build_object('loan_id', v_l));
    v_from := immo_pj_date(t, 'valid_from');
    IF (t ->> 'id') IS NULL THEN
        IF v_from IS NULL THEN PERFORM immo_raise('param', 'Beginn der Phase fehlt (valid_from)'); END IF;
        UPDATE loan_terms_immo SET valid_to = v_from - 1 WHERE loan_id = v_l AND valid_to IS NULL AND valid_from < v_from;
        t := t || jsonb_build_object('phase_no', COALESCE(immo_pj_int(t, 'phase_no'), (SELECT COALESCE(MAX(phase_no), 0) + 1 FROM loan_terms_immo WHERE loan_id = v_l)));
    END IF;
    v_row := immo_p4_save_row('loan_terms_immo', t || jsonb_build_object('loan_id', v_l));
    RETURN immo_ok(jsonb_build_object('term', v_row, 'status', immo_loan_status(jsonb_build_object('loan_id', v_l))));
END $$;
CREATE OR REPLACE FUNCTION immo_api_add_immo_loan_event(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE v_l integer := immo_pj_int(p, 'loan_id'); v_row jsonb; v_d date := COALESCE(immo_pj_date(p, 'event_date'), CURRENT_DATE);
BEGIN
    PERFORM immo_p4_check(CASE WHEN immo_pj_text(p, 'event_type_code') ~ 'terminat|cancel|notice' THEN 'finance.admin' ELSE 'finance.write' END, jsonb_build_object('loan_id', v_l));
    v_row := immo_p4_save_row('loan_events_immo', jsonb_strip_nulls(jsonb_build_object('loan_id', v_l, 'event_type_code', immo_pj_text(p, 'event_type_code'), 'event_date', v_d,
        'effective_date', immo_pj_date(p, 'effective_date'), 'amount', immo_p4_num(p, 'amount'), 'note', immo_pj_text(p, 'note'), 'document_id', immo_pj_int(p, 'document_id'),
        'is_planned', COALESCE(immo_pj_bool(p, 'is_planned'), false), 'source_code', COALESCE(immo_pj_text(p, 'source_code'), 'manual'))));
    RETURN immo_ok(jsonb_build_object('event', v_row, 'balance', immo_loan_balance(v_l, v_d), 'special_window', immo_loan_special_window(jsonb_build_object('loan_id', v_l, 'on', v_d))));
END $$;
CREATE OR REPLACE FUNCTION immo_api_get_immo_loan_schedule(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
BEGIN PERFORM immo_p4_check('finance.read', jsonb_build_object('loan_id', immo_pj_int(p, 'loan_id')));
    RETURN immo_api_wrap(immo_loan_schedule(immo_pj_int(p, 'loan_id'), immo_pj_date(p, 'until'), COALESCE(immo_pj_bool(p, 'include_planned'), true)), 'schedule');
END $$;
CREATE OR REPLACE FUNCTION immo_api_get_immo_loan_balance(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
BEGIN PERFORM immo_p4_check('finance.read', jsonb_build_object('loan_id', immo_pj_int(p, 'loan_id')));
    RETURN immo_api_wrap(immo_loan_balance(immo_pj_int(p, 'loan_id'), COALESCE(immo_pj_date(p, 'on'), CURRENT_DATE)), 'balance');
END $$;
CREATE OR REPLACE FUNCTION immo_api_get_immo_loan489(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
BEGIN PERFORM immo_p4_check('finance.read', jsonb_build_object('loan_id', immo_pj_int(p, 'loan_id')));
    RETURN immo_api_wrap(immo_loan_489_date(immo_pj_int(p, 'loan_id'), immo_pj_text(p, 'mode'), COALESCE(immo_pj_date(p, 'on'), CURRENT_DATE)), 'termination');
END $$;
CREATE OR REPLACE FUNCTION immo_api_get_immo_loan_interest_year(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
BEGIN PERFORM immo_p4_check('finance.read', jsonb_build_object('loan_id', immo_pj_int(p, 'loan_id')));
    RETURN immo_api_wrap(immo_loan_interest_year(immo_pj_int(p, 'loan_id'), immo_pj_int(p, 'year'), COALESCE(immo_pj_text(p, 'basis'), 'auto')), 'interest');
END $$;
CREATE OR REPLACE FUNCTION immo_api_match_immo_loan_payment(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
BEGIN PERFORM immo_p4_check('finance.read', jsonb_build_object('loan_id', immo_pj_int(p, 'loan_id')));
    RETURN immo_api_wrap(immo_loan_split_payment(immo_pj_int(p, 'loan_id'), immo_pj_date(p, 'paid_on'), immo_p4_num(p, 'amount'), immo_p4_num(p, 'tolerance')), 'split');
END $$;
CREATE OR REPLACE FUNCTION immo_api_confirm_immo_loan_installment(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
BEGIN PERFORM immo_p4_check('finance.write', jsonb_build_object('loan_id', immo_pj_int(p, 'loan_id')));
    RETURN immo_api_wrap(immo_loan_installment_confirm(immo_pj_int(p, 'loan_id'), immo_pj_date(p, 'paid_on'), immo_p4_num(p, 'amount'), immo_pj_int(p, 'bank_transaction_id'), COALESCE(immo_pj_bool(p, 'special_repay'), false)), 'installment');
END $$;
CREATE OR REPLACE FUNCTION immo_api_save_immo_loan_balance(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE v_l integer := immo_pj_int(p, 'loan_id'); v_row jsonb; v_plan jsonb;
BEGIN PERFORM immo_p4_check('finance.write', jsonb_build_object('loan_id', v_l));
    v_row := immo_p4_save_row('loan_balances_immo', (immo_p4_obj(p)) || jsonb_build_object('source_code', COALESCE(immo_pj_text(p, 'source_code'), 'manual')));
    v_plan := immo_loan_balance(v_l, (v_row ->> 'balance_date')::date);
    RETURN immo_ok(jsonb_build_object('balance', v_row, 'plan', v_plan, 'difference', (v_row ->> 'balance')::numeric - COALESCE((v_plan ->> 'balance')::numeric, 0)));
END $$;
CREATE OR REPLACE FUNCTION immo_api_save_immo_loan_collateral(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
BEGIN PERFORM immo_p4_check('finance.write', jsonb_build_object('loan_id', immo_pj_int(p, 'loan_id')));
    RETURN immo_ok(jsonb_build_object('collateral', immo_p4_save_row('loan_collaterals_immo', immo_p4_obj(p))));
END $$;
-- Zuordnung eines Darlehens zu Objekten und Zwecken; die Anteile je Zweck müssen 100 ergeben (sonst Warnung, nicht Fehler)
CREATE OR REPLACE FUNCTION immo_api_save_immo_loan_object_shares(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE v_l integer := immo_pj_int(p, 'loan_id'); v_rows jsonb; v_sum numeric; v_w jsonb := '[]'::jsonb;
BEGIN PERFORM immo_p4_check('finance.write', jsonb_build_object('loan_id', v_l));
    v_rows := immo_p4_save_rows('loan_object_shares_immo', p -> 'shares', jsonb_build_object('loan_id', v_l));
    SELECT COALESCE(SUM(share_pct), 0) INTO v_sum FROM loan_object_shares_immo WHERE loan_id = v_l AND (valid_to IS NULL OR valid_to >= CURRENT_DATE);
    IF v_sum <> 100 THEN v_w := jsonb_build_array(jsonb_build_object('code', 'SHARES_SUM', 'text', 'Die Anteile ergeben ' || v_sum || ' statt 100 Prozent', 'sum', v_sum)); END IF;
    RETURN immo_ok(jsonb_build_object('shares', v_rows, 'sum_pct', v_sum, 'warnings', v_w));
END $$;
CREATE OR REPLACE FUNCTION immo_api_get_immo_loan_fix_radar(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
BEGIN PERFORM immo_p4_check('finance.read', p);
    RETURN immo_api_wrap(immo_loan_fix_radar(p), 'radar');
END $$;
CREATE OR REPLACE FUNCTION immo_api_get_immo_loan_refinance_compare(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
BEGIN PERFORM immo_p4_check('finance.read', jsonb_build_object('loan_id', immo_pj_int(p, 'loan_id')));
    RETURN immo_api_wrap(immo_loan_refinance_compare(p), 'comparison');
END $$;
CREATE OR REPLACE FUNCTION immo_api_get_immo_loan_special_window(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
BEGIN PERFORM immo_p4_check('finance.read', jsonb_build_object('loan_id', immo_pj_int(p, 'loan_id')));
    RETURN immo_api_wrap(immo_loan_special_window(p), 'window');
END $$;

-- Marktzins, Bewertung, Vergleichsmiete ---------------------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION immo_api_get_immo_market_rates(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
BEGIN PERFORM immo_api_check('finance.read', p, true);
    RETURN immo_ok(jsonb_build_object('rates', COALESCE((SELECT jsonb_agg(to_jsonb(m) ORDER BY m.rate_type_code, m.rate_date DESC) FROM market_rates_immo m
        WHERE (immo_pj_text(p, 'rate_type_code') IS NULL OR m.rate_type_code = immo_pj_text(p, 'rate_type_code')) AND (immo_pj_date(p, 'from') IS NULL OR m.rate_date >= immo_pj_date(p, 'from'))), '[]'::jsonb)));
END $$;
CREATE OR REPLACE FUNCTION immo_api_save_immo_market_rate(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
BEGIN PERFORM immo_api_check('finance.write', p, true);
    RETURN immo_ok(jsonb_build_object('rate', immo_p4_save_row('market_rates_immo', (immo_p4_obj(p)) || jsonb_build_object('source_code', COALESCE(immo_pj_text(p, 'source_code'), 'manual')))));
END $$;
CREATE OR REPLACE FUNCTION immo_api_get_immo_valuations(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
BEGIN PERFORM immo_p4_check('finance.read', p);
    RETURN immo_ok(jsonb_build_object('valuations', COALESCE((SELECT jsonb_agg(to_jsonb(v) ORDER BY v.id DESC) FROM valuations_immo v
        WHERE (immo_pj_int(p, 'building_id') IS NULL OR v.building_id = immo_pj_int(p, 'building_id')) AND (immo_pj_int(p, 'plot_id') IS NULL OR v.plot_id = immo_pj_int(p, 'plot_id'))
          AND (immo_pj_int(p, 'unit_id') IS NULL OR v.unit_id = immo_pj_int(p, 'unit_id'))), '[]'::jsonb)));
END $$;
CREATE OR REPLACE FUNCTION immo_api_save_immo_valuation(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE v jsonb := COALESCE(p -> 'valuation', immo_p4_obj(p));
BEGIN PERFORM immo_p4_check('finance.write', v, 'valuations_immo', immo_pj_bigint(v, 'id'));
    RETURN immo_ok(jsonb_build_object('valuation', immo_p4_save_row('valuations_immo', v)));
END $$;
CREATE OR REPLACE FUNCTION immo_api_save_immo_local_rent(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE v jsonb := COALESCE(p -> 'rent', immo_p4_obj(p));
BEGIN PERFORM immo_p4_check('finance.write', v, 'comparative_rents_immo', immo_pj_bigint(v, 'id'));
    RETURN immo_ok(jsonb_build_object('rent', immo_p4_save_row('comparative_rents_immo', v)));
END $$;

-- Investitionen, Abschreibung --------------------------------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION immo_api_get_immo_capex(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
BEGIN PERFORM immo_p4_check('finance.read', p);
    RETURN immo_ok(jsonb_build_object('capex', COALESCE((SELECT jsonb_agg(to_jsonb(c) ORDER BY c.paid_on DESC NULLS LAST, c.id DESC) FROM capital_expenditures_immo c
            WHERE (immo_pj_int(p, 'building_id') IS NULL OR c.building_id = immo_pj_int(p, 'building_id')) AND (immo_pj_int(p, 'acquisition_id') IS NULL OR c.acquisition_id = immo_pj_int(p, 'acquisition_id'))
              AND (immo_pj_int(p, 'owner_id') IS NULL OR c.owner_id = immo_pj_int(p, 'owner_id'))), '[]'::jsonb),
        'ank_15pct', CASE WHEN immo_pj_int(p, 'acquisition_id') IS NOT NULL THEN immo_ank_15pct(immo_pj_int(p, 'acquisition_id'), COALESCE(immo_pj_date(p, 'on'), CURRENT_DATE)) END));
END $$;
-- Vorschlag der Einordnung (suggested_class_code) aus der Art der Maßnahme; die Entscheidung trifft der Benutzer (confirmImmoCapexClass)
CREATE OR REPLACE FUNCTION immo_api_save_immo_capex(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE v jsonb := COALESCE(p -> 'capex', immo_p4_obj(p)); v_row jsonb; v_sug text;
BEGIN PERFORM immo_p4_check('finance.write', v, 'capital_expenditures_immo', immo_pj_bigint(v, 'id'));
    IF (v ->> 'suggested_class_code') IS NULL THEN
        v_sug := CASE WHEN COALESCE(immo_pj_bool(v, 'is_extension'), false) THEN 'production_cost'
                      WHEN COALESCE(immo_pj_bool(v, 'is_recurring_maintenance'), false) THEN 'immediate_deduction'
                      WHEN (v ->> 'class_code') IS NOT NULL THEN v ->> 'class_code' END;
        IF v_sug IS NOT NULL THEN v := v || jsonb_build_object('suggested_class_code', v_sug); END IF;
    END IF;
    v_row := immo_p4_save_row('capital_expenditures_immo', v);
    RETURN immo_ok(jsonb_build_object('capex', v_row, 'suggested_class_code', v_row -> 'suggested_class_code'));
END $$;
-- Einordnung bestätigen; erzeugt der Typ einen Abschreibungsstrang (Katalog expenditure_classes_immo.creates_depreciation_base), wird er angelegt
CREATE OR REPLACE FUNCTION immo_api_confirm_immo_capex_class(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE v_id integer := immo_pj_int(p, 'capex_id'); c capital_expenditures_immo%ROWTYPE; k expenditure_classes_immo%ROWTYPE; v_cls text := immo_pj_text(p, 'class_code'); v_base integer; v_cy integer;
BEGIN PERFORM immo_p4_check('finance.admin', p, 'capital_expenditures_immo', v_id);
    SELECT * INTO c FROM capital_expenditures_immo WHERE id = v_id;
    IF NOT FOUND THEN PERFORM immo_raise('not_found', 'Die Maßnahme gibt es nicht', jsonb_build_object('capex_id', v_id)); END IF;
    SELECT * INTO k FROM expenditure_classes_immo WHERE code = v_cls;
    IF NOT FOUND THEN PERFORM immo_raise('param', 'Die Einordnung ist unbekannt', jsonb_build_object('class_code', v_cls)); END IF;
    UPDATE capital_expenditures_immo SET class_code = v_cls, classification_source_code = 'manual' WHERE id = v_id;
    IF k.creates_depreciation_base AND NOT EXISTS (SELECT 1 FROM depreciation_bases_immo WHERE capital_expenditure_id = v_id) THEN
        SELECT COALESCE(EXTRACT(year FROM c.performed_to)::integer, EXTRACT(year FROM c.paid_on)::integer) INTO v_cy;
        INSERT INTO depreciation_bases_immo (owner_id, building_id, plot_id, unit_id, asset_id, capital_expenditure_id, acquisition_id, label, asset_type_code, method_code, base_amount, completion_year, start_date, source_code, valid_from)
        VALUES (c.owner_id, c.building_id, c.plot_id, c.unit_id, c.asset_id, v_id, c.acquisition_id, c.title, COALESCE(k.depreciation_asset_type_code, 'building'),
                CASE WHEN k.depreciation_asset_type_code IN ('movable', 'outdoor') THEN 'movable_linear' ELSE 'linear_7_4' END,
                COALESCE(c.amount_net, 0) - COALESCE(c.subsidy_amount, 0), v_cy, COALESCE(c.performed_to, c.paid_on, CURRENT_DATE), 'manual', COALESCE(c.performed_to, c.paid_on, CURRENT_DATE))
        RETURNING id INTO v_base;
    END IF;
    RETURN immo_ok(jsonb_build_object('capex', (SELECT to_jsonb(x) FROM capital_expenditures_immo x WHERE x.id = v_id), 'depreciation_base_id', v_base));
END $$;
CREATE OR REPLACE FUNCTION immo_api_distribute_immo_capex(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
BEGIN PERFORM immo_p4_check('finance.read', p, 'capital_expenditures_immo', immo_pj_bigint(p, 'expenditure_id'));
    RETURN immo_api_wrap(immo_expenditure_distribute(p), 'distribution');
END $$;
CREATE OR REPLACE FUNCTION immo_api_get_immo_depreciation(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
BEGIN PERFORM immo_p4_check('finance.read', CASE immo_pj_text(p, 'entity_type') WHEN 'building' THEN jsonb_build_object('building_id', immo_pj_int(p, 'entity_id')) WHEN 'plot' THEN jsonb_build_object('plot_id', immo_pj_int(p, 'entity_id'))
                                                  WHEN 'owner' THEN jsonb_build_object('owner_id', immo_pj_int(p, 'entity_id')) ELSE p END);
    RETURN immo_api_wrap(immo_depreciation_year(immo_pj_text(p, 'entity_type'), immo_pj_int(p, 'entity_id'), COALESCE(immo_pj_int(p, 'year'), EXTRACT(year FROM CURRENT_DATE)::integer)), 'depreciation');
END $$;
CREATE OR REPLACE FUNCTION immo_api_save_immo_depreciation_base(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE v jsonb := COALESCE(p -> 'base', immo_p4_obj(p));
BEGIN PERFORM immo_p4_check('finance.write', v, 'depreciation_bases_immo', immo_pj_bigint(v, 'id'));
    RETURN immo_ok(jsonb_build_object('base', immo_p4_save_row('depreciation_bases_immo', v)));
END $$;
CREATE OR REPLACE FUNCTION immo_api_lock_immo_depreciation_year(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
BEGIN PERFORM immo_p4_check('finance.admin', p, 'depreciation_bases_immo', immo_pj_bigint(p, 'base_id'));
    RETURN immo_api_wrap(immo_depreciation_lock_year(immo_pj_int(p, 'base_id'), immo_pj_int(p, 'tax_year'), immo_p4_num(p, 'amount')), 'entry');
END $$;
CREATE OR REPLACE FUNCTION immo_api_run_immo_depreciation(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
BEGIN PERFORM immo_p4_check(CASE WHEN COALESCE(immo_pj_bool(p, 'lock'), false) THEN 'finance.admin' ELSE 'finance.read' END, p);
    RETURN immo_api_wrap(immo_depreciation_run(p), 'depreciation');
END $$;

-- Grundsteuer, Kennzahlen, Steuer, Übersicht -------------------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION immo_api_get_immo_property_tax(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
BEGIN PERFORM immo_p4_check('finance.read', p);
    RETURN immo_ok(jsonb_build_object('assessments', COALESCE((SELECT jsonb_agg(to_jsonb(a) || jsonb_build_object('installments', COALESCE((SELECT jsonb_agg(to_jsonb(i) ORDER BY i.due_on) FROM property_tax_installments_immo i WHERE i.assessment_id = a.id), '[]'::jsonb)) ORDER BY a.valid_from DESC, a.id DESC)
            FROM property_tax_assessments_immo a WHERE (immo_pj_int(p, 'plot_id') IS NULL OR a.plot_id = immo_pj_int(p, 'plot_id'))
              AND (immo_pj_int(p, 'year') IS NULL OR (EXTRACT(year FROM a.valid_from) <= immo_pj_int(p, 'year') AND (a.valid_to IS NULL OR EXTRACT(year FROM a.valid_to) >= immo_pj_int(p, 'year'))))), '[]'::jsonb)));
END $$;
CREATE OR REPLACE FUNCTION immo_api_save_immo_property_tax(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE v jsonb := COALESCE(p -> 'assessment', immo_p4_obj(p)); a jsonb;
BEGIN PERFORM immo_p4_check('finance.write', v, 'property_tax_assessments_immo', immo_pj_bigint(v, 'id'));
    a := immo_p4_save_row('property_tax_assessments_immo', v);
    RETURN immo_ok(jsonb_build_object('assessment', a, 'installments', immo_property_tax_generate_installments((a ->> 'id')::integer)));
END $$;
CREATE OR REPLACE FUNCTION immo_api_get_immo_kpis(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
BEGIN PERFORM immo_p4_check('finance.read', CASE immo_pj_text(p, 'entity_type') WHEN 'building' THEN jsonb_build_object('building_id', immo_pj_int(p, 'entity_id')) WHEN 'plot' THEN jsonb_build_object('plot_id', immo_pj_int(p, 'entity_id'))
                                                  WHEN 'owner' THEN jsonb_build_object('owner_id', immo_pj_int(p, 'entity_id')) ELSE p END);
    RETURN immo_api_wrap(immo_kpis(immo_pj_text(p, 'entity_type'), immo_pj_int(p, 'entity_id'), COALESCE(immo_pj_int(p, 'year'), EXTRACT(year FROM CURRENT_DATE)::integer), p -> 'params'), 'kpis');
END $$;
CREATE OR REPLACE FUNCTION immo_api_get_immo_finance_dashboard(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
BEGIN PERFORM immo_p4_check('finance.read', p);
    RETURN immo_api_wrap(immo_finance_dashboard(p), 'dashboard');
END $$;
CREATE OR REPLACE FUNCTION immo_api_get_immo_tax_annex_v(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
BEGIN PERFORM immo_p4_check('finance.read', p);
    RETURN immo_api_wrap(immo_tax_annex_v(p), 'annex_v');
END $$;
CREATE OR REPLACE FUNCTION immo_api_calculate_immo_tax_form(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
BEGIN PERFORM immo_p4_check(CASE WHEN COALESCE(immo_pj_bool(p, 'save'), false) THEN 'finance.write' ELSE 'finance.read' END, p);
    RETURN immo_api_wrap(immo_tax_form_calculate(p), 'form');
END $$;
CREATE OR REPLACE FUNCTION immo_api_get_immo_speculation_check(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
BEGIN PERFORM immo_p4_check('finance.read', p, 'acquisitions_immo', immo_pj_bigint(p, 'acquisition_id'));
    RETURN immo_api_wrap(immo_speculation_check(immo_pj_int(p, 'acquisition_id'), COALESCE(immo_pj_date(p, 'on'), CURRENT_DATE), immo_p4_num(p, 'sale_price')), 'speculation');
END $$;
CREATE OR REPLACE FUNCTION immo_api_get_immo_own_use_rent_check(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
BEGIN PERFORM immo_p4_check('finance.read', p);
    RETURN immo_api_wrap(immo_own_use_rent_check(immo_pj_int(p, 'contract_id'), COALESCE(immo_pj_date(p, 'on'), CURRENT_DATE)), 'check');
END $$;

COMMENT ON FUNCTION immo_api_get_immo_prospects(jsonb) IS 'API-Aktion (getImmoProspects): Ankaufskandidaten auflisten; prüft zuerst Recht und Geltungsbereich. @param jsonb p Nutzlast der Aktion. @testdata {"owner_id": 1, "status_code": "open"}';
COMMENT ON FUNCTION immo_api_save_immo_prospect(jsonb) IS 'API-Aktion (saveImmoProspect): Ankaufskandidat anlegen oder ändern; prüft zuerst Recht und Geltungsbereich. @param jsonb p Nutzlast der Aktion. @testdata {"prospect": {"owner_id": 1, "name": "Mehrfamilienhaus Beispielstraße 1"}}';
COMMENT ON FUNCTION immo_api_calc_immo_prospect(jsonb) IS 'API-Aktion (calcImmoProspect): Ankaufsrechnung mit Szenarien (Rendite, Kapitaldienst, Gesamtkosten); prüft zuerst Recht und Geltungsbereich. @param jsonb p Nutzlast der Aktion. @testdata {"prospect_id": 1}';
COMMENT ON FUNCTION immo_api_get_immo_prospect_costs(jsonb) IS 'API-Aktion (getImmoProspectCosts): Kaufnebenkosten eines Kandidaten; prüft zuerst Recht und Geltungsbereich. @param jsonb p Nutzlast der Aktion. @testdata {"prospect_id": 1}';
COMMENT ON FUNCTION immo_api_compare_immo_prospects(jsonb) IS 'API-Aktion (compareImmoProspects): Kandidaten nebeneinander vergleichen; prüft zuerst Recht und Geltungsbereich. @param jsonb p Nutzlast der Aktion. @testdata {"prospect_ids": [1, 2]}';
COMMENT ON FUNCTION immo_api_init_immo_prospect_dd(jsonb) IS 'API-Aktion (initImmoProspectDd): Prüfliste (Due Diligence) anlegen; prüft zuerst Recht und Geltungsbereich. @param jsonb p Nutzlast der Aktion. @testdata {"prospect_id": 1}';
COMMENT ON FUNCTION immo_api_set_immo_prospect_dd(jsonb) IS 'API-Aktion (setImmoProspectDd): Punkt der Prüfliste setzen; prüft zuerst Recht und Geltungsbereich. @param jsonb p Nutzlast der Aktion. @testdata {"dd_item_id": 1, "status_code": "done", "finding_text": "in Ordnung"}';
COMMENT ON FUNCTION immo_api_get_immo_prospect_risk_report(jsonb) IS 'API-Aktion (getImmoProspectRiskReport): Risikobericht aus der Prüfliste; prüft zuerst Recht und Geltungsbereich. @param jsonb p Nutzlast der Aktion. @testdata {"prospect_id": 1}';
COMMENT ON FUNCTION immo_api_compare_immo_financing(jsonb) IS 'API-Aktion (compareImmoFinancing): Finanzierungsangebote vergleichen; prüft zuerst Recht und Geltungsbereich. @param jsonb p Nutzlast der Aktion. @testdata {"prospect_id": 1}';
COMMENT ON FUNCTION immo_api_reject_immo_prospect(jsonb) IS 'API-Aktion (rejectImmoProspect): Kandidaten ablehnen (mit Grund und Wiedervorlage); prüft zuerst Recht und Geltungsbereich. @param jsonb p Nutzlast der Aktion. @testdata {"prospect_id": 1, "rejection_reason_code": "price"}';
COMMENT ON FUNCTION immo_api_convert_immo_prospect(jsonb) IS 'API-Aktion (convertImmoProspect): Kandidaten in den Bestand überführen (legt Erwerb an); prüft zuerst Recht und Geltungsbereich. @param jsonb p Nutzlast der Aktion. @testdata {"prospect_id": 1, "deed_date": "2026-12-01"}';
COMMENT ON FUNCTION immo_api_check_immo_acquisition_closing(jsonb) IS 'API-Aktion (checkImmoAcquisitionClosing): Abschlussprüfung des Erwerbs; prüft zuerst Recht und Geltungsbereich. @param jsonb p Nutzlast der Aktion. @testdata {"acquisition_id": 1}';
COMMENT ON FUNCTION immo_api_prepare_immo_takeover(jsonb) IS 'API-Aktion (prepareImmoTakeover): Eintritt in Mietverhältnisse (§ 566 BGB) vorbereiten; prüft zuerst Recht und Geltungsbereich. @param jsonb p Nutzlast der Aktion. @testdata {"acquisition_id": 1}';
COMMENT ON FUNCTION immo_api_get_immo_acquisition_proration(jsonb) IS 'API-Aktion (getImmoAcquisitionProration): Abgrenzung von Lasten und Nutzungen zum Übergang; prüft zuerst Recht und Geltungsbereich. @param jsonb p Nutzlast der Aktion. @testdata {"acquisition_id": 1}';
COMMENT ON FUNCTION immo_api_get_immo_acquisitions(jsonb) IS 'API-Aktion (getImmoAcquisitions): Erwerbsvorgänge mit Spekulationsfrist; prüft zuerst Recht und Geltungsbereich. @param jsonb p Nutzlast der Aktion. @testdata {"owner_id": 1, "plot_id": 5}';
COMMENT ON FUNCTION immo_api_get_immo_acquisition(jsonb) IS 'API-Aktion (getImmoAcquisition): Erwerb mit Gegenständen, Kosten, Anschaffungskosten und Fristen; prüft zuerst Recht und Geltungsbereich. @param jsonb p Nutzlast der Aktion. @testdata {"acquisition_id": 3}';
COMMENT ON FUNCTION immo_api_save_immo_acquisition(jsonb) IS 'API-Aktion (saveImmoAcquisition): Erwerb mit Gegenständen und Kosten speichern; prüft zuerst Recht und Geltungsbereich. @param jsonb p Nutzlast der Aktion. @testdata {"acquisition": {"owner_id": 1, "acquisition_kind_code": "purchase", "purchase_price": 400000}, "objects": [], "costs": []}';
COMMENT ON FUNCTION immo_api_suggest_immo_price_split(jsonb) IS 'API-Aktion (suggestImmoPriceSplit): Kaufpreisaufteilung vorschlagen (nicht übernommen); prüft zuerst Recht und Geltungsbereich. @param jsonb p Nutzlast der Aktion. @testdata {"acquisition_id": 3}';
COMMENT ON FUNCTION immo_api_apply_immo_price_split(jsonb) IS 'API-Aktion (applyImmoPriceSplit): Kaufpreisaufteilung übernehmen; prüft zuerst Recht und Geltungsbereich. @param jsonb p Nutzlast der Aktion. @testdata {"acquisition_id": 3, "valuation_id": 9}';
COMMENT ON FUNCTION immo_api_get_immo_land_register(jsonb) IS 'API-Aktion (getImmoLandRegister): Grundbuchblätter mit Eintragungen und Darlehensverknüpfung; prüft zuerst Recht und Geltungsbereich. @param jsonb p Nutzlast der Aktion. @testdata {"plot_id": 5}';
COMMENT ON FUNCTION immo_api_save_immo_land_register_sheet(jsonb) IS 'API-Aktion (saveImmoLandRegisterSheet): Grundbuchblatt mit Flurstücken speichern; prüft zuerst Recht und Geltungsbereich. @param jsonb p Nutzlast der Aktion. @testdata {"sheet": {"owner_id": 1}, "parcels": []}';
COMMENT ON FUNCTION immo_api_save_immo_land_register_entry(jsonb) IS 'API-Aktion (saveImmoLandRegisterEntry): Grundbucheintragung speichern; prüft zuerst Recht und Geltungsbereich. @param jsonb p Nutzlast der Aktion. @testdata {"entry": {"sheet_id": 1}}';
COMMENT ON FUNCTION immo_api_save_immo_encumbrance(jsonb) IS 'API-Aktion (saveImmoEncumbrance): Last oder Beschränkung speichern; prüft zuerst Recht und Geltungsbereich. @param jsonb p Nutzlast der Aktion. @testdata {"encumbrance": {"plot_id": 5}}';
COMMENT ON FUNCTION immo_api_get_immo_loans(jsonb) IS 'API-Aktion (getImmoLoans): Darlehensübersicht mit Restschuld, Zinsbindung und Ampel; prüft zuerst Recht und Geltungsbereich. @param jsonb p Nutzlast der Aktion. @testdata {"owner_id": 1, "status": "active"}';
COMMENT ON FUNCTION immo_api_get_immo_loan(jsonb) IS 'API-Aktion (getImmoLoan): Darlehen mit Phasen, Auszahlungen, Ereignissen, Sicherheiten und Kennzahlen; prüft zuerst Recht und Geltungsbereich. @param jsonb p Nutzlast der Aktion. @testdata {"loan_id": 12}';
COMMENT ON FUNCTION immo_api_save_immo_loan(jsonb) IS 'API-Aktion (saveImmoLoan): Darlehen mit Phasen und Auszahlungen speichern; prüft zuerst Recht und Geltungsbereich. @param jsonb p Nutzlast der Aktion. @testdata {"contract_id": 12, "loan": {"loan_type_code": "annuity_loan", "nominal_amount": 200000}, "terms": [], "disbursements": []}';
COMMENT ON FUNCTION immo_api_save_immo_loan_term(jsonb) IS 'API-Aktion (saveImmoLoanTerm): Darlehensphase speichern (schließt die vorherige zum Vortag); prüft zuerst Recht und Geltungsbereich. @param jsonb p Nutzlast der Aktion. @testdata {"loan_id": 12, "term": {"valid_from": "2027-01-01", "rate_nominal": 3.5}}';
COMMENT ON FUNCTION immo_api_add_immo_loan_event(jsonb) IS 'API-Aktion (addImmoLoanEvent): Darlehensereignis erfassen (z. B. Sondertilgung); prüft zuerst Recht und Geltungsbereich. @param jsonb p Nutzlast der Aktion. @testdata {"loan_id": 12, "event_type_code": "special_repayment", "event_date": "2026-12-31", "amount": 5000}';
COMMENT ON FUNCTION immo_api_get_immo_loan_schedule(jsonb) IS 'API-Aktion (getImmoLoanSchedule): Tilgungsplan; prüft zuerst Recht und Geltungsbereich. @param jsonb p Nutzlast der Aktion. @testdata {"loan_id": 12, "until": "2030-12-31"}';
COMMENT ON FUNCTION immo_api_get_immo_loan_balance(jsonb) IS 'API-Aktion (getImmoLoanBalance): Restschuld zum Stichtag (Plan und Ist); prüft zuerst Recht und Geltungsbereich. @param jsonb p Nutzlast der Aktion. @testdata {"loan_id": 12, "on": "2026-12-31"}';
COMMENT ON FUNCTION immo_api_get_immo_loan489(jsonb) IS 'API-Aktion (getImmoLoan489): Kündigung nach § 489 BGB in beiden Lesarten; prüft zuerst Recht und Geltungsbereich. @param jsonb p Nutzlast der Aktion. @testdata {"loan_id": 12, "mode": "early"}';
COMMENT ON FUNCTION immo_api_get_immo_loan_interest_year(jsonb) IS 'API-Aktion (getImmoLoanInterestYear): Zinsen eines Jahres für die Steuer; prüft zuerst Recht und Geltungsbereich. @param jsonb p Nutzlast der Aktion. @testdata {"loan_id": 12, "year": 2026}';
COMMENT ON FUNCTION immo_api_match_immo_loan_payment(jsonb) IS 'API-Aktion (matchImmoLoanPayment): Bankzahlung auf Zins, Tilgung und Sondertilgung aufteilen (Vorschlag); prüft zuerst Recht und Geltungsbereich. @param jsonb p Nutzlast der Aktion. @testdata {"loan_id": 12, "paid_on": "2026-04-15", "amount": 1400}';
COMMENT ON FUNCTION immo_api_confirm_immo_loan_installment(jsonb) IS 'API-Aktion (confirmImmoLoanInstallment): Rate bestätigen und buchen; prüft zuerst Recht und Geltungsbereich. @param jsonb p Nutzlast der Aktion. @testdata {"loan_id": 12, "paid_on": "2026-04-15", "amount": 1400}';
COMMENT ON FUNCTION immo_api_save_immo_loan_balance(jsonb) IS 'API-Aktion (saveImmoLoanBalance): Saldenbestätigung speichern, Abweichung zum Plan; prüft zuerst Recht und Geltungsbereich. @param jsonb p Nutzlast der Aktion. @testdata {"loan_id": 12, "balance_date": "2026-12-31", "balance": 280000, "interest_year": 10698.4}';
COMMENT ON FUNCTION immo_api_save_immo_loan_collateral(jsonb) IS 'API-Aktion (saveImmoLoanCollateral): Darlehenssicherheit speichern; prüft zuerst Recht und Geltungsbereich. @param jsonb p Nutzlast der Aktion. @testdata {"loan_id": 12, "collateral_type_code": "land_charge", "land_register_entry_id": 4}';
COMMENT ON FUNCTION immo_api_save_immo_loan_object_shares(jsonb) IS 'API-Aktion (saveImmoLoanObjectShares): Darlehen Objekten und Zwecken zuordnen (Summenprüfung); prüft zuerst Recht und Geltungsbereich. @param jsonb p Nutzlast der Aktion. @testdata {"loan_id": 12, "shares": [{"building_id": 8, "share_pct": 100, "purpose_code": "acquisition", "valid_from": "2026-01-01"}]}';
COMMENT ON FUNCTION immo_api_get_immo_loan_fix_radar(jsonb) IS 'API-Aktion (getImmoLoanFixRadar): Zinsbindungsenden mit Restschuld und Vorlauf; prüft zuerst Recht und Geltungsbereich. @param jsonb p Nutzlast der Aktion. @testdata {"owner_id": 1, "months": 36}';
COMMENT ON FUNCTION immo_api_get_immo_loan_refinance_compare(jsonb) IS 'API-Aktion (getImmoLoanRefinanceCompare): Anschlussfinanzierung gegen Vorfälligkeit vergleichen (unverbindliche Schätzung); prüft zuerst Recht und Geltungsbereich. @param jsonb p Nutzlast der Aktion. @testdata {"loan_id": 12, "new_rate": 3.4}';
COMMENT ON FUNCTION immo_api_get_immo_loan_special_window(jsonb) IS 'API-Aktion (getImmoLoanSpecialWindow): Sondertilgungsfenster und Restrecht; prüft zuerst Recht und Geltungsbereich. @param jsonb p Nutzlast der Aktion. @testdata {"loan_id": 12, "on": "2026-12-09"}';
COMMENT ON FUNCTION immo_api_get_immo_market_rates(jsonb) IS 'API-Aktion (getImmoMarketRates): Marktzinsreihe; prüft zuerst Recht und Geltungsbereich. @param jsonb p Nutzlast der Aktion. @testdata {"rate_type_code": "building_loan_10y"}';
COMMENT ON FUNCTION immo_api_save_immo_market_rate(jsonb) IS 'API-Aktion (saveImmoMarketRate): Marktzins speichern; prüft zuerst Recht und Geltungsbereich. @param jsonb p Nutzlast der Aktion. @testdata {"rate_type_code": "building_loan_10y", "rate_date": "2026-12-01", "value": 3.4}';
COMMENT ON FUNCTION immo_api_get_immo_valuations(jsonb) IS 'API-Aktion (getImmoValuations): Bewertungen; prüft zuerst Recht und Geltungsbereich. @param jsonb p Nutzlast der Aktion. @testdata {"building_id": 8}';
COMMENT ON FUNCTION immo_api_save_immo_valuation(jsonb) IS 'API-Aktion (saveImmoValuation): Bewertung speichern; prüft zuerst Recht und Geltungsbereich. @param jsonb p Nutzlast der Aktion. @testdata {"valuation": {"building_id": 8}}';
COMMENT ON FUNCTION immo_api_save_immo_local_rent(jsonb) IS 'API-Aktion (saveImmoLocalRent): ortsübliche Vergleichsmiete speichern; prüft zuerst Recht und Geltungsbereich. @param jsonb p Nutzlast der Aktion. @testdata {"unit_id": 21, "rent_per_m2_mid": 8.0, "valid_from": "2026-01-01"}';
COMMENT ON FUNCTION immo_api_get_immo_capex(jsonb) IS 'API-Aktion (getImmoCapex): Investitionen mit 15-Prozent-Stand; prüft zuerst Recht und Geltungsbereich. @param jsonb p Nutzlast der Aktion. @testdata {"building_id": 8, "acquisition_id": 3}';
COMMENT ON FUNCTION immo_api_save_immo_capex(jsonb) IS 'API-Aktion (saveImmoCapex): Maßnahme speichern, Einordnung wird vorgeschlagen; prüft zuerst Recht und Geltungsbereich. @param jsonb p Nutzlast der Aktion. @testdata {"capex": {"owner_id": 1, "building_id": 8, "title": "Dachsanierung", "amount_net": 20000}}';
COMMENT ON FUNCTION immo_api_confirm_immo_capex_class(jsonb) IS 'API-Aktion (confirmImmoCapexClass): Einordnung bestätigen, Abschreibungsstrang anlegen; prüft zuerst Recht und Geltungsbereich. @param jsonb p Nutzlast der Aktion. @testdata {"capex_id": 7, "class_code": "production_cost"}';
COMMENT ON FUNCTION immo_api_distribute_immo_capex(jsonb) IS 'API-Aktion (distributeImmoCapex): Verteilung nach § 82b EStDV; prüft zuerst Recht und Geltungsbereich. @param jsonb p Nutzlast der Aktion. @testdata {"expenditure_id": 7, "distribution_years": 5}';
COMMENT ON FUNCTION immo_api_get_immo_depreciation(jsonb) IS 'API-Aktion (getImmoDepreciation): Abschreibung eines Jahres; prüft zuerst Recht und Geltungsbereich. @param jsonb p Nutzlast der Aktion. @testdata {"entity_type": "building", "entity_id": 8, "year": 2026}';
COMMENT ON FUNCTION immo_api_save_immo_depreciation_base(jsonb) IS 'API-Aktion (saveImmoDepreciationBase): Abschreibungsstrang speichern; prüft zuerst Recht und Geltungsbereich. @param jsonb p Nutzlast der Aktion. @testdata {"base": {"owner_id": 1, "building_id": 8, "base_amount": 300000}}';
COMMENT ON FUNCTION immo_api_lock_immo_depreciation_year(jsonb) IS 'API-Aktion (lockImmoDepreciationYear): Abschreibungsjahr festschreiben; prüft zuerst Recht und Geltungsbereich. @param jsonb p Nutzlast der Aktion. @testdata {"base_id": 4, "tax_year": 2025, "amount": 6694.2}';
COMMENT ON FUNCTION immo_api_run_immo_depreciation(jsonb) IS 'API-Aktion (runImmoDepreciation): Abschreibung eines Jahres berechnen (optional festschreiben); prüft zuerst Recht und Geltungsbereich. @param jsonb p Nutzlast der Aktion. @testdata {"owner_id": 1, "tax_year": 2026}';
COMMENT ON FUNCTION immo_api_get_immo_property_tax(jsonb) IS 'API-Aktion (getImmoPropertyTax): Grundsteuerbescheide mit Raten; prüft zuerst Recht und Geltungsbereich. @param jsonb p Nutzlast der Aktion. @testdata {"plot_id": 5, "year": 2026}';
COMMENT ON FUNCTION immo_api_save_immo_property_tax(jsonb) IS 'API-Aktion (saveImmoPropertyTax): Grundsteuerbescheid speichern, Raten erzeugen; prüft zuerst Recht und Geltungsbereich. @param jsonb p Nutzlast der Aktion. @testdata {"assessment": {"plot_id": 5, "annual_amount": 1200, "valid_from": "2025-01-01"}}';
COMMENT ON FUNCTION immo_api_get_immo_kpis(jsonb) IS 'API-Aktion (getImmoKpis): Kennzahlen (Rendite, LTV, DSCR); prüft zuerst Recht und Geltungsbereich. @param jsonb p Nutzlast der Aktion. @testdata {"entity_type": "building", "entity_id": 8, "year": 2026}';
COMMENT ON FUNCTION immo_api_get_immo_finance_dashboard(jsonb) IS 'API-Aktion (getImmoFinanceDashboard): Kacheln zur Finanzierung; prüft zuerst Recht und Geltungsbereich. @param jsonb p Nutzlast der Aktion. @testdata {"owner_id": 1}';
COMMENT ON FUNCTION immo_api_get_immo_tax_annex_v(jsonb) IS 'API-Aktion (getImmoTaxAnnexV): Zuarbeit für die Anlage V; prüft zuerst Recht und Geltungsbereich. @param jsonb p Nutzlast der Aktion. @testdata {"owner_id": 1, "tax_year": 2026}';
COMMENT ON FUNCTION immo_api_calculate_immo_tax_form(jsonb) IS 'API-Aktion (calculateImmoTaxForm): Steuerformular berechnen (optional speichern); prüft zuerst Recht und Geltungsbereich. @param jsonb p Nutzlast der Aktion. @testdata {"owner_id": 1, "tax_year": 2026}';
COMMENT ON FUNCTION immo_api_get_immo_speculation_check(jsonb) IS 'API-Aktion (getImmoSpeculationCheck): Spekulationsfrist prüfen; prüft zuerst Recht und Geltungsbereich. @param jsonb p Nutzlast der Aktion. @testdata {"acquisition_id": 3, "on": "2026-12-09"}';
COMMENT ON FUNCTION immo_api_get_immo_own_use_rent_check(jsonb) IS 'API-Aktion (getImmoOwnUseRentCheck): Prüfung verbilligte Überlassung; prüft zuerst Recht und Geltungsbereich. @param jsonb p Nutzlast der Aktion. @testdata {"contract_id": 12}';
COMMENT ON FUNCTION immo_p4_scope_of(text, bigint) IS 'Geltungsbereich (Eigentümer, Haus, Grundstück) einer Zeile';
COMMENT ON FUNCTION immo_p4_scope_row(jsonb) IS 'Geltungsbereich aus einer Zeile oder Nutzlast, auch über Verweise';
COMMENT ON FUNCTION immo_p4_check(text, jsonb, text, bigint) IS 'Recht für die Aktion mit dem Geltungsbereich der Nutzlast und der betroffenen Zeile prüfen';
COMMENT ON FUNCTION immo_p4_save_row(text, jsonb) IS 'Speichert eine Zeile in einer zugelassenen Tabelle der Domänen 50 und 60 (Einfügen ohne id, Ändern mit id); nur vorhandene Spalten';
COMMENT ON FUNCTION immo_p4_save_rows(text, jsonb, jsonb) IS 'Speichert mehrere Zeilen mit festem Bezug';
