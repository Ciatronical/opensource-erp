-- ============================================================================
-- Paket 6c: Übernahme von Auslesungen, Formular-Vorbefüllung, Zählerfoto (A22), Versorgerrechnung und E-Rechnung (A18)
-- Grundsatz: nichts wird ohne Entscheidung in Fachtabellen geschrieben. Jede Übernahme legt je Wert einen Herkunftsnachweis an
-- (value_sources_immo mit altem Wert). Ziele (Tabelle, Spalte) stehen als Daten in extraction_targets_immo, document_type_fields_immo
-- und form_fields_immo; zusätzlich wird gegen information_schema geprüft.
-- Abstimmung mit P1: Ablesungs-Vorschläge liegen in reading_proposals_immo und reading_proposal_values_immo (Besitzer P1, dort Plausibilität
-- und Bestätigung). Dieses Paket legt die Vorschläge an, bestätigt nie selbst.
-- ============================================================================

CREATE OR REPLACE FUNCTION immo_entity_pk(p_table text) RETURNS text LANGUAGE plpgsql STABLE AS $$
DECLARE
    v_pk text;
BEGIN
    SELECT COALESCE(e.pk_column, 'id') INTO v_pk FROM entity_types_immo e WHERE e.table_name = p_table LIMIT 1;
    IF v_pk IS NULL THEN
        SELECT a.attname INTO v_pk FROM pg_index i JOIN pg_attribute a ON a.attrelid = i.indrelid AND a.attnum = ANY (i.indkey)
         WHERE i.indrelid = to_regclass(p_table) AND i.indisprimary ORDER BY a.attnum LIMIT 1;
    END IF;
    RETURN COALESCE(v_pk, 'id');
END
$$;

-- Darf die Übernahme in diese Spalte schreiben? Nur Ziele, die als Daten vereinbart sind, und nur echte Spalten echter Tabellen
CREATE OR REPLACE FUNCTION immo_extraction_target_allowed(p_table text, p_column text) RETURNS boolean LANGUAGE sql STABLE AS $$
    SELECT p_table ~ '^[a-z_0-9]+$' AND p_column ~ '^[a-z_0-9]+$'
       AND EXISTS (SELECT 1 FROM information_schema.columns c WHERE c.table_schema = 'public' AND c.table_name = p_table AND c.column_name = p_column)
       AND (EXISTS (SELECT 1 FROM extraction_targets_immo t WHERE t.table_name = p_table AND t.column_name = p_column AND t.active)
         OR EXISTS (SELECT 1 FROM document_type_fields_immo f WHERE f.target_table = p_table AND f.target_column = p_column)
         OR EXISTS (SELECT 1 FROM form_fields_immo f WHERE f.target_table = p_table AND f.target_column = p_column))
$$;

-- Eine Vorschlagsgruppe in ihre Zieltabelle schreiben (Schreibmodus der Gruppe). Wirft bei jedem Fehler; der Aufrufer fängt je Gruppe ab (Teilblock).
-- Rückgabe: {table, id, columns, previous}
CREATE OR REPLACE FUNCTION immo_extraction_write_proposal(p_proposal_id bigint) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE
    p ai_extraction_proposals_immo%ROWTYPE;
    x ai_extractions_immo%ROWTYPE;
    v_vals jsonb := '{}'::jsonb;
    f record;
    v_cols text[] := ARRAY[]::text[];
    v_pk text;
    v_id bigint;
    v_prev jsonb := '{}'::jsonb;
    v_old jsonb;
    v_base jsonb;
    v_sql text;
    v_from date;
    v_fn text;
    v_res jsonb;
    v_ent text;
BEGIN
    SELECT * INTO p FROM ai_extraction_proposals_immo WHERE id = p_proposal_id;
    SELECT * INTO x FROM ai_extractions_immo WHERE id = p.extraction_id;
    IF p.write_mode_code IN ('suggest_only') OR p.target_table IS NULL AND p.write_mode_code <> 'handover' THEN
        RETURN jsonb_build_object('skipped', true);
    END IF;
    IF p.write_mode_code = 'handover' THEN
        SELECT t.apply_function INTO v_fn FROM document_types_immo t WHERE t.code = x.document_type_code;
        IF v_fn IS NULL OR v_fn !~ '^immo_[a-z0-9_]+$' OR to_regprocedure(v_fn || '(bigint,bigint)') IS NULL THEN
            PERFORM immo_raise('apply_function_missing', 'Für diesen Dokumenttyp ist keine Übergabefunktion vorhanden', jsonb_build_object('document_type_code', x.document_type_code, 'function', v_fn));
        END IF;
        EXECUTE format('SELECT %I($1, $2)', v_fn) INTO v_res USING x.id, p.id;
        RETURN COALESCE(v_res, '{}'::jsonb) || jsonb_build_object('table', p.target_table);
    END IF;
    IF p.write_mode_code = 'clarify' THEN
        RETURN jsonb_build_object('clarify', true);
    END IF;
    IF to_regclass(p.target_table) IS NULL THEN
        PERFORM immo_raise('target_missing', 'Die Zieltabelle gibt es nicht', jsonb_build_object('table', p.target_table));
    END IF;
    FOR f IN SELECT * FROM ai_extraction_fields_immo WHERE proposal_id = p.id AND decision_code IN ('accepted', 'edited') AND target_column IS NOT NULL ORDER BY row_no, id LOOP
        IF NOT immo_extraction_target_allowed(COALESCE(f.target_table, p.target_table), f.target_column) THEN
            PERFORM immo_raise('target_missing', 'Zielspalte nicht vereinbart oder nicht vorhanden', jsonb_build_object('table', COALESCE(f.target_table, p.target_table), 'column', f.target_column));
        END IF;
        v_vals := v_vals || jsonb_build_object(f.target_column, COALESCE(f.user_value, f.value_text));
        v_cols := array_append(v_cols, f.target_column);
    END LOOP;
    IF cardinality(v_cols) = 0 THEN RETURN jsonb_build_object('skipped', true); END IF;
    v_pk := immo_entity_pk(p.target_table);
    -- Geltungsbereich: die Übernahme darf nur Sachen ändern oder anlegen, die der Mitarbeiter sehen darf (vorhandener Satz und Verweise auf Haus, Einheit, Vertrag, Eigentümer)
    IF p.existing_id IS NOT NULL THEN
        SELECT e.code INTO v_ent FROM entity_types_immo e WHERE e.table_name = p.target_table ORDER BY e.code LIMIT 1;
        IF v_ent IS NOT NULL THEN PERFORM immo_api_check_entity('ai.apply', v_ent, p.existing_id); END IF;
    END IF;
    IF jsonb_exists(v_vals, 'building_id') AND immo_pj_int(v_vals, 'building_id') IS NOT NULL THEN PERFORM immo_api_check('ai.apply', jsonb_build_object('building_id', immo_pj_int(v_vals, 'building_id'))); END IF;
    IF jsonb_exists(v_vals, 'owner_id') AND immo_pj_int(v_vals, 'owner_id') IS NOT NULL THEN PERFORM immo_api_check('ai.apply', jsonb_build_object('owner_id', immo_pj_int(v_vals, 'owner_id'))); END IF;
    IF jsonb_exists(v_vals, 'unit_id') AND immo_pj_int(v_vals, 'unit_id') IS NOT NULL THEN PERFORM immo_api_check_entity('ai.apply', 'unit', immo_pj_int(v_vals, 'unit_id')); END IF;
    IF jsonb_exists(v_vals, 'supply_contract_id') AND immo_pj_int(v_vals, 'supply_contract_id') IS NOT NULL THEN PERFORM immo_api_check_entity('ai.apply', 'contract', immo_pj_int(v_vals, 'supply_contract_id')); END IF;
    IF jsonb_exists(v_vals, 'contract_id') AND immo_pj_int(v_vals, 'contract_id') IS NOT NULL THEN PERFORM immo_api_check_entity('ai.apply', 'contract', immo_pj_int(v_vals, 'contract_id')); END IF;

    IF p.write_mode_code = 'insert' THEN
        v_sql := format('INSERT INTO %1$I (%2$s) SELECT %2$s FROM jsonb_populate_record(NULL::%1$I, $1) RETURNING %3$I', p.target_table,
                        (SELECT string_agg(quote_ident(c), ', ') FROM unnest(v_cols) c), v_pk);
        EXECUTE v_sql INTO v_id USING v_vals;
    ELSIF p.write_mode_code = 'update' THEN
        IF p.existing_id IS NULL THEN PERFORM immo_raise('target_missing', 'Für die Änderung fehlt der vorhandene Datensatz', jsonb_build_object('proposal_id', p.id)); END IF;
        EXECUTE format('SELECT to_jsonb(t) FROM %I t WHERE t.%I = $1', p.target_table, v_pk) INTO v_old USING p.existing_id;
        IF v_old IS NULL THEN PERFORM immo_raise('target_missing', 'Der vorhandene Datensatz existiert nicht', jsonb_build_object('table', p.target_table, 'id', p.existing_id)); END IF;
        v_prev := v_old;
        v_sql := format('UPDATE %1$I t SET %2$s FROM jsonb_populate_record(NULL::%1$I, $1) r WHERE t.%3$I = $2', p.target_table,
                        (SELECT string_agg(format('%1$I = r.%1$I', c), ', ') FROM unnest(v_cols) c), v_pk);
        EXECUTE v_sql USING v_vals, p.existing_id;
        v_id := p.existing_id;
    ELSIF p.write_mode_code = 'new_period' THEN
        v_from := (v_vals ->> 'valid_from')::date;
        IF v_from IS NULL THEN PERFORM immo_raise('param', 'Für eine neue Periode fehlt valid_from', jsonb_build_object('proposal_id', p.id)); END IF;
        IF p.existing_id IS NOT NULL THEN
            EXECUTE format('SELECT to_jsonb(t) FROM %I t WHERE t.%I = $1', p.target_table, v_pk) INTO v_old USING p.existing_id;
            IF v_old IS NULL THEN PERFORM immo_raise('target_missing', 'Die bisherige Zeile existiert nicht', jsonb_build_object('table', p.target_table, 'id', p.existing_id)); END IF;
            IF (v_old ->> 'valid_from')::date >= v_from THEN
                PERFORM immo_raise('overlap', 'Die neue Periode überschneidet sich mit der bisherigen', jsonb_build_object('existing_valid_from', v_old ->> 'valid_from', 'new_valid_from', v_from));
            END IF;
            v_prev := v_old;
            EXECUTE format('UPDATE %I t SET valid_to = $2 WHERE t.%I = $1 AND (t.valid_to IS NULL OR t.valid_to >= $3)', p.target_table, v_pk) USING p.existing_id, v_from - 1, v_from;
            -- die neue Zeile erbt die übrigen Werte der bisherigen, überschrieben mit den bestätigten
            v_base := v_old - v_pk - 'created_at' - 'created_by' - 'updated_at' - 'updated_by' - 'valid_to';
            v_vals := v_base || v_vals;
            v_cols := ARRAY(SELECT k FROM jsonb_object_keys(v_vals) k);
        END IF;
        v_sql := format('INSERT INTO %1$I (%2$s) SELECT %2$s FROM jsonb_populate_record(NULL::%1$I, $1) RETURNING %3$I', p.target_table,
                        (SELECT string_agg(quote_ident(c), ', ') FROM unnest(v_cols) c), v_pk);
        EXECUTE v_sql INTO v_id USING v_vals;
    ELSIF p.write_mode_code = 'link_existing' THEN
        v_id := p.existing_id;
    ELSE
        PERFORM immo_raise('param', 'Unbekannter Schreibmodus', jsonb_build_object('write_mode_code', p.write_mode_code));
    END IF;
    RETURN jsonb_build_object('table', p.target_table, 'id', v_id, 'columns', to_jsonb(v_cols), 'previous', v_prev);
END
$$;

-- Entscheidungen des Benutzers übernehmen und bestätigte Felder in die Zieltabellen schreiben.
-- p_decisions: [{"field_id": 1, "decision": "accepted|edited|rejected|skipped|clarify", "user_value": "..."}, {"proposal_id": 2, "decision": "rejected"}]
-- Nichts wird ohne ausdrückliche Entscheidung geschrieben (auch nicht bei hohem Vertrauen). Je Gruppe ein Teilblock: ein Fehler rollt nur diese Gruppe zurück.
CREATE OR REPLACE FUNCTION immo_extraction_apply(p_extraction_id bigint, p_decisions jsonb DEFAULT '[]'::jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE
    x ai_extractions_immo%ROWTYPE;
    e jsonb;
    fl ai_extraction_fields_immo%ROWTYPE;
    p ai_extraction_proposals_immo%ROWTYPE;
    v_dec text;
    v_applied integer := 0;
    v_skipped integer := 0;
    v_failed jsonb := '[]'::jsonb;
    v_created jsonb := '[]'::jsonb;
    v_clar jsonb := '[]'::jsonb;
    v_res jsonb;
    v_cid bigint;
    v_col text;
    v_total integer;
    v_done integer;
    v_open integer;
    v_ent text;
    v_emp integer := immo_current_employee();
    v_ftype text;
BEGIN
    SELECT * INTO x FROM ai_extractions_immo WHERE id = p_extraction_id FOR UPDATE;
    IF NOT FOUND THEN PERFORM immo_raise('not_found', 'Auslesung nicht gefunden', jsonb_build_object('extraction_id', p_extraction_id)); END IF;
    IF x.status_code NOT IN ('proposed', 'in_review', 'partially_applied') THEN
        PERFORM immo_raise('extraction_state', 'Die Auslesung nimmt keine Entscheidungen mehr an', jsonb_build_object('extraction_id', x.id, 'status_code', x.status_code));
    END IF;
    IF p_decisions IS NULL THEN p_decisions := '[]'::jsonb; END IF;
    IF jsonb_typeof(p_decisions) <> 'array' THEN PERFORM immo_raise('param', 'decisions muss eine Liste sein', jsonb_build_object('field', 'decisions')); END IF;

    -- 1. Entscheidungen festhalten
    FOR e IN SELECT value FROM jsonb_array_elements(p_decisions) LOOP
        IF jsonb_typeof(e) <> 'object' THEN PERFORM immo_raise('param', 'Eine Entscheidung ist kein Objekt', jsonb_build_object('field', 'decisions')); END IF;
        v_dec := immo_pj_text(e, 'decision');
        IF v_dec IS NULL OR NOT EXISTS (SELECT 1 FROM field_decisions_immo WHERE code = v_dec AND code <> 'pending') THEN
            PERFORM immo_raise('param', 'Unbekannte Entscheidung', jsonb_build_object('decision', v_dec));
        END IF;
        IF immo_pj_bigint(e, 'field_id') IS NOT NULL THEN
            SELECT * INTO fl FROM ai_extraction_fields_immo WHERE id = immo_pj_bigint(e, 'field_id') AND extraction_id = x.id;
            IF NOT FOUND THEN PERFORM immo_raise('not_found', 'Feld gehört nicht zu dieser Auslesung', jsonb_build_object('field_id', e -> 'field_id')); END IF;
            IF fl.apply_state_code = 'applied' THEN CONTINUE; END IF;
            IF v_dec = 'edited' AND immo_pj_text(e, 'user_value') IS NULL THEN PERFORM immo_raise('param', 'Bei edited fehlt user_value', jsonb_build_object('field_id', fl.id)); END IF;
            IF v_dec = 'edited' THEN
                SELECT n ->> 'ok' INTO v_ftype FROM (SELECT immo_ai_normalize_value(fl.data_type_code, e ->> 'user_value') n) q;
                IF v_ftype = 'false' THEN PERFORM immo_raise('param', 'Der geänderte Wert passt nicht zum Datentyp', jsonb_build_object('field_id', fl.id, 'data_type_code', fl.data_type_code)); END IF;
            END IF;
            UPDATE ai_extraction_fields_immo SET decision_code = v_dec, decided_by = v_emp, decided_at = now(),
                   user_value = CASE WHEN v_dec = 'edited' THEN (immo_ai_normalize_value(data_type_code, e ->> 'user_value')) ->> 'value' ELSE NULL END,
                   apply_state_code = CASE WHEN v_dec IN ('rejected', 'skipped') THEN 'rejected' ELSE apply_state_code END
             WHERE id = fl.id;
        ELSIF immo_pj_bigint(e, 'proposal_id') IS NOT NULL THEN
            SELECT * INTO p FROM ai_extraction_proposals_immo WHERE id = immo_pj_bigint(e, 'proposal_id') AND extraction_id = x.id;
            IF NOT FOUND THEN PERFORM immo_raise('not_found', 'Gruppe gehört nicht zu dieser Auslesung', jsonb_build_object('proposal_id', e -> 'proposal_id')); END IF;
            IF v_dec NOT IN ('rejected', 'skipped') THEN PERFORM immo_raise('param', 'Für ganze Gruppen sind nur rejected und skipped möglich'); END IF;
            UPDATE ai_extraction_proposals_immo SET decision_code = v_dec WHERE id = p.id;
            UPDATE ai_extraction_fields_immo SET decision_code = v_dec, decided_by = v_emp, decided_at = now(), apply_state_code = 'rejected'
             WHERE proposal_id = p.id AND apply_state_code <> 'applied' AND NOT COALESCE((flags ->> 'fixed')::boolean, false);
        ELSE
            PERFORM immo_raise('param', 'Eine Entscheidung braucht field_id oder proposal_id');
        END IF;
    END LOOP;

    -- 2. Klärungspunkte für Felder mit Entscheidung clarify
    FOR fl IN SELECT * FROM ai_extraction_fields_immo WHERE extraction_id = x.id AND decision_code = 'clarify' AND apply_state_code <> 'applied' AND apply_state_code <> 'rejected' LOOP
        v_cid := immo_clarification_create(jsonb_build_object('entity_type', 'ai_extraction', 'entity_id', x.id, 'topic_code', 'data_conflict', 'origin_code', 'ai',
                    'question', 'Bitte den Wert prüfen: ' || fl.field_key || ' = ' || COALESCE(fl.value_text, 'leer'), 'extraction_id', x.id,
                    'dedupe_key', 'extraction_field:' || fl.id, 'answer_type_code', 'text'));
        v_clar := v_clar || to_jsonb(v_cid);
        UPDATE ai_extraction_fields_immo SET apply_state_code = 'rejected' WHERE id = fl.id;
    END LOOP;

    -- 3. Gruppen schreiben, je Gruppe ein Teilblock
    FOR p IN SELECT * FROM ai_extraction_proposals_immo pp WHERE pp.extraction_id = x.id AND pp.resulting_id IS NULL
                AND EXISTS (SELECT 1 FROM ai_extraction_fields_immo f WHERE f.proposal_id = pp.id AND f.decision_code IN ('accepted', 'edited') AND f.apply_state_code NOT IN ('applied', 'rejected')
                              AND NOT COALESCE((f.flags ->> 'fixed')::boolean, false))
              ORDER BY pp.sort, pp.id LOOP
        BEGIN
            v_res := immo_extraction_write_proposal(p.id);
            IF COALESCE((v_res ->> 'skipped')::boolean, false) OR COALESCE((v_res ->> 'clarify')::boolean, false) THEN
                v_skipped := v_skipped + 1;
                CONTINUE;
            END IF;
            UPDATE ai_extraction_proposals_immo SET resulting_id = NULLIF(v_res ->> 'id', '')::bigint, applied_at = now(), decision_code = 'accepted' WHERE id = p.id;
            UPDATE ai_extraction_fields_immo SET apply_state_code = 'applied', applied_at = now(), apply_error = NULL, target_id = NULLIF(v_res ->> 'id', '')::bigint
             WHERE proposal_id = p.id AND decision_code IN ('accepted', 'edited') AND NOT COALESCE((flags ->> 'fixed')::boolean, false);
            UPDATE ai_extraction_fields_immo SET apply_state_code = 'applied', applied_at = now() WHERE proposal_id = p.id AND COALESCE((flags ->> 'fixed')::boolean, false);
            v_applied := v_applied + (SELECT count(*) FROM ai_extraction_fields_immo WHERE proposal_id = p.id AND decision_code IN ('accepted', 'edited') AND NOT COALESCE((flags ->> 'fixed')::boolean, false));
            IF v_res ->> 'id' IS NOT NULL AND p.write_mode_code <> 'handover' THEN
                v_created := v_created || jsonb_build_array(jsonb_build_object('table', v_res ->> 'table', 'id', (v_res ->> 'id')::bigint, 'proposal_id', p.id));
                -- Herkunftsnachweis je geschriebenem Wert, mit altem Wert
                FOR fl IN SELECT * FROM ai_extraction_fields_immo WHERE proposal_id = p.id AND decision_code IN ('accepted', 'edited') AND target_column IS NOT NULL LOOP
                    INSERT INTO value_sources_immo (target_table, target_id, target_column, source_code, extraction_field_id, document_id, page, quote, value_text, previous_value_text,
                                                    confidence, accepted_by, accepted_at, valid_from)
                    VALUES (COALESCE(fl.target_table, p.target_table), (v_res ->> 'id')::bigint, fl.target_column, 'ai_confirmed', fl.id, x.document_id, fl.source_page, fl.source_quote,
                            COALESCE(fl.user_value, fl.value_text), v_res -> 'previous' ->> fl.target_column, fl.confidence, v_emp, now(), CURRENT_DATE);
                END LOOP;
                SELECT e2.code INTO v_ent FROM entity_types_immo e2 WHERE e2.table_name = (v_res ->> 'table') AND e2.allow_documents AND COALESCE(e2.pk_column, 'id') = immo_entity_pk(v_res ->> 'table') LIMIT 1;
                IF v_ent IS NOT NULL AND x.document_id IS NOT NULL THEN
                    PERFORM immo_document_link(x.document_id, v_ent, (v_res ->> 'id')::bigint, 'data_source');
                END IF;
            END IF;
        EXCEPTION WHEN OTHERS THEN
            v_failed := v_failed || jsonb_build_array(jsonb_build_object('proposal_id', p.id, 'error', SQLERRM));
            UPDATE ai_extraction_fields_immo SET apply_state_code = 'failed', apply_error = left(SQLERRM, 500)
             WHERE proposal_id = p.id AND decision_code IN ('accepted', 'edited') AND NOT COALESCE((flags ->> 'fixed')::boolean, false);
        END;
    END LOOP;

    -- 4. Zustände
    SELECT count(*) FILTER (WHERE NOT COALESCE((flags ->> 'fixed')::boolean, false) AND target_column IS NOT NULL),
           count(*) FILTER (WHERE apply_state_code = 'applied' AND NOT COALESCE((flags ->> 'fixed')::boolean, false) AND target_column IS NOT NULL),
           count(*) FILTER (WHERE apply_state_code IN ('proposed', 'failed', 'none') AND decision_code = 'pending' AND NOT COALESCE((flags ->> 'fixed')::boolean, false))
      INTO v_total, v_done, v_open FROM ai_extraction_fields_immo WHERE extraction_id = x.id;
    UPDATE ai_extractions_immo SET reviewed_by = v_emp, reviewed_at = now(),
           status_code = CASE WHEN v_total > 0 AND v_done = v_total THEN 'applied'
                              WHEN v_done > 0 THEN 'partially_applied'
                              WHEN v_total > 0 AND NOT EXISTS (SELECT 1 FROM ai_extraction_fields_immo f WHERE f.extraction_id = x.id AND f.decision_code = 'pending'
                                                               AND NOT COALESCE((f.flags ->> 'fixed')::boolean, false)) THEN 'rejected'
                              ELSE 'in_review' END,
           applied_at = CASE WHEN v_done > 0 THEN now() ELSE applied_at END
     WHERE id = x.id;
    IF v_done > 0 AND x.document_id IS NOT NULL THEN
        UPDATE documents_immo SET status_code = 'confirmed' WHERE id = x.document_id AND status_code <> 'deleted';
        PERFORM immo_doc_log(x.document_id, 'apply', 'ok', 'Auslesung ' || x.id, NULL, x.job_id);
    END IF;
    IF v_done > 0 THEN PERFORM immo_process_signal('extraction.applied', 'ai_extraction', x.id, jsonb_build_object('applied', v_applied)); END IF;
    RETURN immo_ok(jsonb_build_object('applied', v_applied, 'skipped', v_skipped, 'failed', v_failed, 'created', v_created, 'clarifications', v_clar,
                                      'partial', jsonb_array_length(v_failed) > 0, 'status_code', (SELECT status_code FROM ai_extractions_immo WHERE id = x.id)));
END
$$;

-- Formular vorbefüllen: Bestand (Tabelle und Spalte des Feldes, Zeile aus p_entity.id), Vorschläge aus den Auslesungen der Dokumente.
-- Herkunft je Feld; rechtskritische Felder und schwache Vorschläge verlangen Bestätigung. Gibt es keine Auslesung, wird (bei Freigabe) ein Auftrag eingereiht.
CREATE OR REPLACE FUNCTION immo_form_prefill(p_form_code text, p_entity jsonb DEFAULT '{}'::jsonb, p_document_ids integer[] DEFAULT NULL) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE
    fd form_definitions_immo%ROWTYPE;
    ff record;
    v_ids integer[] := COALESCE(p_document_ids, ARRAY[]::integer[]);
    v_fields jsonb := '[]'::jsonb;
    v_missing jsonb := '[]'::jsonb;
    v_val text;
    v_src text;
    v_conf numeric;
    v_quote text;
    v_page integer;
    v_cur text;
    v_ex record;
    v_pk text;
    v_job jsonb;
    v_threshold numeric := COALESCE(immo_setting_num('ai_confirm_min_confidence'), 0.9);
    v_eid bigint := immo_pj_bigint(p_entity, 'id');
    v_have boolean := false;
    v_options jsonb;
BEGIN
    SELECT * INTO fd FROM form_definitions_immo WHERE code = p_form_code AND active AND valid_from <= CURRENT_DATE AND (valid_to IS NULL OR valid_to >= CURRENT_DATE) ORDER BY valid_from DESC LIMIT 1;
    IF NOT FOUND THEN PERFORM immo_raise('param', 'Unbekanntes Formular', jsonb_build_object('form_code', p_form_code)); END IF;
    FOR ff IN SELECT * FROM form_fields_immo f WHERE f.form_id = fd.id AND f.valid_from <= CURRENT_DATE AND (f.valid_to IS NULL OR f.valid_to >= CURRENT_DATE) ORDER BY f.sort, f.id LOOP
        v_val := NULL; v_src := NULL; v_conf := NULL; v_quote := NULL; v_page := NULL; v_cur := NULL;
        -- Bestand
        IF ff.target_table IS NOT NULL AND ff.target_column IS NOT NULL AND v_eid IS NOT NULL AND to_regclass(ff.target_table) IS NOT NULL
           AND EXISTS (SELECT 1 FROM information_schema.columns c WHERE c.table_schema = 'public' AND c.table_name = ff.target_table AND c.column_name = ff.target_column) THEN
            v_pk := immo_entity_pk(ff.target_table);
            EXECUTE format('SELECT t.%I::text FROM %I t WHERE t.%I = $1', ff.target_column, ff.target_table, v_pk) INTO v_cur USING v_eid;
        END IF;
        v_val := v_cur;
        IF v_cur IS NOT NULL THEN v_src := 'current'; END IF;
        -- Vorschlag aus Auslesung (jüngste nicht verworfene Auslesung der Dokumente, Feld nach Formularfeld oder Zielspalte)
        IF COALESCE(ff.is_ai_fillable, true) AND cardinality(v_ids) > 0 THEN
            SELECT af.value_text, af.confidence, af.source_quote, af.source_page, af.extraction_id INTO v_ex
              FROM ai_extraction_fields_immo af JOIN ai_extractions_immo ae ON ae.id = af.extraction_id
             WHERE ae.document_id = ANY (v_ids) AND ae.status_code NOT IN ('rejected', 'superseded', 'failed') AND af.decision_code NOT IN ('rejected', 'skipped') AND af.value_text IS NOT NULL
               AND (af.form_field_id = ff.id OR af.field_key = ff.field_key OR (af.target_table = ff.target_table AND af.target_column = ff.target_column AND ff.target_column IS NOT NULL))
             ORDER BY ae.id DESC, af.id DESC LIMIT 1;
            IF v_ex.value_text IS NOT NULL THEN
                v_val := v_ex.value_text; v_src := 'extraction:' || v_ex.extraction_id; v_conf := v_ex.confidence; v_quote := v_ex.source_quote; v_page := v_ex.source_page; v_have := true;
            END IF;
        END IF;
        v_options := COALESCE(ff.enum_values, CASE WHEN ff.enum_catalog IS NOT NULL THEN (SELECT jsonb_agg(c.code) FROM immo_ai_catalog_codes(ff.enum_catalog) c) END);
        v_fields := v_fields || jsonb_build_array(jsonb_strip_nulls(jsonb_build_object('key', ff.field_key, 'label', ff.label, 'data_type', ff.data_type_code, 'value', v_val, 'source', v_src,
                'confidence', v_conf, 'quote', v_quote, 'page', v_page, 'current_value', v_cur, 'differs_from_current', (v_cur IS NOT NULL AND v_val IS DISTINCT FROM v_cur),
                'needs_confirmation', (ff.is_legal_critical OR (v_src LIKE 'extraction:%' AND COALESCE(v_conf, 0) < v_threshold)), 'is_legal_critical', ff.is_legal_critical,
                'options', v_options, 'ai_fillable', COALESCE(ff.is_ai_fillable, true))));
        IF v_val IS NULL AND ff.is_required THEN v_missing := v_missing || to_jsonb(ff.field_key); END IF;
    END LOOP;
    -- Kein Auszug vorhanden: Auftrag einreihen, wenn KI freigegeben und erlaubt (Fehlen von Einwilligung ist hier kein Fehler, sondern Hinweis)
    IF NOT v_have AND cardinality(v_ids) > 0 AND fd.ai_allowed THEN
        BEGIN
            v_job := immo_ai_enqueue('form_fill', v_ids, COALESCE(p_entity, '{}'::jsonb), p_form_code);
        EXCEPTION WHEN OTHERS THEN
            v_job := jsonb_build_object('ok', false, 'error', SQLERRM);
        END;
    END IF;
    RETURN immo_ok(jsonb_build_object('form', jsonb_build_object('code', fd.code, 'name', fd.name, 'entity_type', fd.entity_type_code, 'save_function', fd.save_function),
                                      'fields', v_fields, 'missing', v_missing, 'job_id', v_job ->> 'job_id', 'job', v_job));
END
$$;

-- ---------------------------------------------------------------------------------------------------------------------------------------
-- Zählerfoto (A22): Gerät finden (unscharfer Nummernabgleich mit Kontext), Ablesungs-Vorschläge anlegen, Mehrdeutigkeit als Klärungspunkt
-- ---------------------------------------------------------------------------------------------------------------------------------------

-- Zählernummer vergleichbar machen: Großschreibung, nur Buchstaben und Ziffern, typische Verwechslungen der Texterkennung (O/0, I/L/1, S/5, B/8) vereinheitlichen
CREATE OR REPLACE FUNCTION immo_serial_norm(p_serial text, p_strip_zeros boolean DEFAULT false) RETURNS text LANGUAGE sql IMMUTABLE AS $$
    SELECT CASE WHEN p_strip_zeros THEN regexp_replace(x, '^0+', '') ELSE x END
      FROM (SELECT translate(upper(regexp_replace(COALESCE(p_serial, ''), '[^A-Za-z0-9]', '', 'g')), 'OILSB', '01158') AS x) q
$$;

-- Gerät zu einer erkannten Zählernummer suchen. p_ctx: building_id, unit_id, meter_point_id, on (Datum). Ergebnis: device_id (nur bei eindeutigem Treffer über der
-- Mindestsicherheit), confidence, method (serial_exact, serial_fuzzy, context), candidates, ambiguous.
CREATE OR REPLACE FUNCTION immo_meter_match_device(p_serial text, p_ctx jsonb DEFAULT '{}'::jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
DECLARE
    v_raw text := upper(regexp_replace(COALESCE(p_serial, ''), '[^A-Za-z0-9]', '', 'g'));
    v_n text := immo_serial_norm(p_serial);
    v_n0 text := immo_serial_norm(p_serial, true);
    v_on date := COALESCE(immo_pj_date(p_ctx, 'on'), CURRENT_DATE);
    v_min numeric := COALESCE(immo_setting_num('ai_match_min_confidence'), 0.8);
    v_bld integer := immo_pj_int(p_ctx, 'building_id');
    v_unit integer := immo_pj_int(p_ctx, 'unit_id');
    v_mp integer := immo_pj_int(p_ctx, 'meter_point_id');
    v_has_ctx boolean;
    v_cands jsonb;
    v_top jsonb;
    v_second jsonb;
    v_ambiguous boolean := false;
BEGIN
    IF length(v_n) < 3 THEN RETURN jsonb_build_object('device_id', NULL, 'confidence', 0, 'method', NULL, 'candidates', '[]'::jsonb, 'ambiguous', false, 'reason', 'serial_too_short'); END IF;
    v_has_ctx := v_bld IS NOT NULL OR v_unit IS NOT NULL OR v_mp IS NOT NULL;
    WITH dev AS (
        SELECT d.id AS device_id, d.meter_point_id, d.serial_no, immo_serial_norm(d.serial_no) AS sn, immo_serial_norm(d.serial_no, true) AS sn0,
               upper(regexp_replace(COALESCE(d.serial_no, ''), '[^A-Za-z0-9]', '', 'g')) AS sraw,
               (NOT v_has_ctx OR m.id = v_mp OR m.unit_id = v_unit OR m.building_id = v_bld
                   OR m.unit_id IN (SELECT u.id FROM units_immo u WHERE u.building_id = v_bld)) AS in_ctx
          FROM meter_devices_immo d JOIN meter_points_immo m ON m.id = d.meter_point_id
         WHERE d.serial_no IS NOT NULL AND d.valid_from <= v_on AND (d.valid_to IS NULL OR d.valid_to >= v_on)
    ), sc AS (
        SELECT dev.*, CASE WHEN sraw = v_raw THEN 1.00 WHEN sn = v_n THEN 0.95 WHEN sn0 = v_n0 AND v_n0 <> '' THEN 0.92
                           WHEN length(v_n) >= 5 AND immo_levenshtein(sn, v_n) = 1 THEN 0.80 WHEN length(v_n) >= 5 AND immo_levenshtein(sn, v_n) = 2 THEN 0.60 END AS base
          FROM dev
    ), cand AS (
        SELECT device_id, meter_point_id, serial_no, in_ctx, round(base * CASE WHEN in_ctx THEN 1 ELSE 0.85 END, 3) AS score,
               CASE WHEN base = 1.00 THEN 'serial_exact' ELSE 'serial_fuzzy' END AS method
          FROM sc WHERE base IS NOT NULL
    )
    SELECT COALESCE(jsonb_agg(to_jsonb(cand) ORDER BY score DESC, device_id), '[]'::jsonb) INTO v_cands FROM cand;
    v_top := v_cands -> 0;
    v_second := v_cands -> 1;
    IF v_top IS NULL THEN
        RETURN jsonb_build_object('device_id', NULL, 'confidence', 0, 'method', NULL, 'candidates', '[]'::jsonb, 'ambiguous', false, 'reason', 'no_candidate');
    END IF;
    IF v_second IS NOT NULL AND (v_top ->> 'score')::numeric - (v_second ->> 'score')::numeric < 0.05 THEN v_ambiguous := true; END IF;
    IF (v_top ->> 'score')::numeric < v_min THEN
        RETURN jsonb_build_object('device_id', NULL, 'confidence', (v_top ->> 'score')::numeric, 'method', v_top ->> 'method', 'candidates', v_cands, 'ambiguous', true, 'reason', 'below_threshold');
    END IF;
    IF v_ambiguous THEN
        RETURN jsonb_build_object('device_id', NULL, 'confidence', (v_top ->> 'score')::numeric, 'method', v_top ->> 'method', 'candidates', v_cands, 'ambiguous', true, 'reason', 'several_candidates');
    END IF;
    RETURN jsonb_build_object('device_id', (v_top ->> 'device_id')::integer, 'confidence', (v_top ->> 'score')::numeric,
                              'method', CASE WHEN (v_top ->> 'method') = 'serial_exact' AND v_has_ctx AND (v_top ->> 'in_ctx')::boolean THEN 'serial_exact' ELSE v_top ->> 'method' END,
                              'candidates', v_cands, 'ambiguous', false);
END
$$;

-- Gruppen eines Zählerfotos in Ablesungs-Vorschläge übersetzen (idempotent je Auslesung). Legt je erkanntem Zähler einen Vorschlag mit Vertrauen an;
-- ist die Zuordnung mehrdeutig oder zu unsicher, bleibt das Gerät leer und es entsteht ein Klärungspunkt statt einer Annahme.
CREATE OR REPLACE FUNCTION immo_meter_photo_proposals(p_extraction_id bigint) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE
    x ai_extractions_immo%ROWTYPE;
    j ai_jobs_immo%ROWTYPE;
    d documents_immo%ROWTYPE;
    p ai_extraction_proposals_immo%ROWTYPE;
    v_serial text;
    v_ctx jsonb;
    v_match jsonb;
    v_rp bigint;
    v_kind text;
    v_manu text;
    v_cal integer;
    v_taken timestamptz;
    v_taken_src text;
    v_conf numeric;
    v_dev integer;
    v_matched integer := 0;
    v_amb integer := 0;
    v_none integer := 0;
    v_made integer := 0;
    v_clar jsonb := '[]'::jsonb;
    v_cid bigint;
    r record;
    v_reg meter_registers_immo%ROWTYPE;
    v_unit_raw text;
    v_unit_code text;
    v_raw numeric;
    v_regtype text;
    v_snap date;
    v_dec integer;
    v_to numeric;
    v_from numeric;
    v_disp integer;
    v_choices jsonb;
BEGIN
    SELECT * INTO x FROM ai_extractions_immo WHERE id = p_extraction_id;
    IF NOT FOUND THEN PERFORM immo_raise('not_found', 'Auslesung nicht gefunden', jsonb_build_object('extraction_id', p_extraction_id)); END IF;
    SELECT * INTO j FROM ai_jobs_immo WHERE id = x.job_id;
    IF x.document_id IS NOT NULL THEN SELECT * INTO d FROM documents_immo WHERE id = x.document_id; END IF;
    v_ctx := jsonb_strip_nulls(jsonb_build_object('building_id', COALESCE(immo_pj_int(j.params, 'building_id'), CASE WHEN j.entity_type = 'building' THEN j.entity_id::integer END),
                                                  'unit_id', COALESCE(immo_pj_int(j.params, 'unit_id'), CASE WHEN j.entity_type = 'unit' THEN j.entity_id::integer END),
                                                  'meter_point_id', COALESCE(immo_pj_int(j.params, 'meter_point_id'), CASE WHEN j.entity_type = 'meter_point' THEN j.entity_id::integer END)));
    v_taken := COALESCE((d.meta ->> 'taken_at')::timestamptz, d.captured_at);
    v_taken_src := CASE WHEN v_taken IS NOT NULL THEN 'document_meta' END;
    FOR p IN SELECT * FROM ai_extraction_proposals_immo WHERE extraction_id = x.id AND target_table = 'reading_proposals_immo' ORDER BY sort, id LOOP
        IF EXISTS (SELECT 1 FROM reading_proposals_immo rp WHERE rp.ai_extraction_id = x.id AND rp.extra ->> 'proposal_id' = p.id::text) THEN CONTINUE; END IF;
        SELECT f.value_text, f.confidence INTO v_serial, v_conf FROM ai_extraction_fields_immo f WHERE f.proposal_id = p.id AND f.field_key = 'meter_number' ORDER BY f.id LIMIT 1;
        SELECT f.value_text INTO v_kind FROM ai_extraction_fields_immo f WHERE f.proposal_id = p.id AND f.field_key = 'meter_kind' LIMIT 1;
        SELECT f.value_text INTO v_manu FROM ai_extraction_fields_immo f WHERE f.proposal_id = p.id AND f.field_key = 'manufacturer_model' LIMIT 1;
        SELECT NULLIF(f.value_text, '')::integer INTO v_cal FROM ai_extraction_fields_immo f WHERE f.proposal_id = p.id AND f.field_key = 'calibration_year' AND f.value_text ~ '^[0-9]{4}$' LIMIT 1;
        v_match := immo_meter_match_device(v_serial, v_ctx || jsonb_build_object('on', COALESCE(v_taken::date, CURRENT_DATE)));
        v_dev := (v_match ->> 'device_id')::integer;
        INSERT INTO reading_proposals_immo (document_id, ai_extraction_id, source_code, recognized_meter_no, recognized_type, recognized_manufacturer, recognized_calibration_year, photo_taken_at,
                photo_taken_source, context_meter_point_id, context_unit_id, context_building_id, matched_device_id, match_method, match_confidence, candidates, proposal_status_code,
                suggest_new_device, overall_confidence, display_error, extra, created_by)
        VALUES (x.document_id, x.id, 'photo_ai', v_serial, v_kind, v_manu, v_cal, v_taken, v_taken_src, immo_pj_int(v_ctx, 'meter_point_id'), immo_pj_int(v_ctx, 'unit_id'),
                immo_pj_int(v_ctx, 'building_id'), v_dev, CASE WHEN v_dev IS NOT NULL THEN v_match ->> 'method' END,
                CASE WHEN (v_match ->> 'confidence')::numeric > 0 THEN (v_match ->> 'confidence')::numeric END, v_match -> 'candidates', 'proposed',
                v_dev IS NULL AND jsonb_array_length(COALESCE(v_match -> 'candidates', '[]'::jsonb)) = 0, v_conf,
                (SELECT f.value_text FROM ai_extraction_fields_immo f WHERE f.proposal_id = p.id AND f.field_key = 'error_code' LIMIT 1),
                jsonb_build_object('proposal_id', p.id, 'match', v_match - 'candidates'), immo_current_employee())
        RETURNING id INTO v_rp;
        v_made := v_made + 1;
        v_disp := 0;
        FOR r IN SELECT f.row_no,
                        max(f.value_text) FILTER (WHERE f.field_key = 'register_code') AS code,
                        max(f.value_text) FILTER (WHERE f.field_key = 'register_value') AS val,
                        max(f.raw_text) FILTER (WHERE f.field_key = 'register_value') AS raw_text,
                        max(f.raw_unit) FILTER (WHERE f.field_key = 'register_value') AS unit,
                        max(f.confidence) FILTER (WHERE f.field_key = 'register_value') AS conf,
                        max(f.value_text) FILTER (WHERE f.field_key = 'register_snapshot_date') AS snap,
                        max(f.flags ->> 'decimals') FILTER (WHERE f.field_key = 'register_value') AS decimals
                   FROM ai_extraction_fields_immo f WHERE f.proposal_id = p.id AND f.field_key IN ('register_code', 'register_value', 'register_snapshot_date') GROUP BY f.row_no ORDER BY f.row_no LOOP
            v_disp := v_disp + 1;
            v_raw := immo_parse_number(r.val);
            v_unit_raw := r.unit;
            SELECT m.code INTO v_unit_code FROM measure_units_immo m WHERE lower(m.code) = lower(COALESCE(v_unit_raw, '')) OR lower(m.symbol) = lower(COALESCE(v_unit_raw, ''))
               OR lower(m.name) = lower(COALESCE(v_unit_raw, '')) LIMIT 1;
            IF v_unit_code IS NULL AND v_unit_raw IS NOT NULL THEN
                SELECT a.measure_unit_code INTO v_unit_code FROM unit_aliases_immo a WHERE a.alias = lower(btrim(v_unit_raw)) AND a.active;
            END IF;
            v_reg := NULL; v_regtype := NULL;
            IF v_dev IS NOT NULL THEN
                SELECT * INTO v_reg FROM meter_registers_immo mr
                 WHERE mr.device_id = v_dev AND (mr.valid_to IS NULL OR mr.valid_to >= COALESCE(v_taken::date, CURRENT_DATE))
                   AND (lower(COALESCE(mr.obis_code, '')) = lower(COALESCE(r.code, '#')) OR lower(COALESCE(mr.label, '')) = lower(COALESCE(r.code, '#')) OR mr.register_type_code = lower(COALESCE(r.code, '#')))
                 ORDER BY mr.is_primary DESC NULLS LAST, mr.id LIMIT 1;
                IF NOT FOUND AND (SELECT count(*) FROM meter_registers_immo mr WHERE mr.device_id = v_dev AND mr.valid_to IS NULL) = 1 THEN
                    SELECT * INTO v_reg FROM meter_registers_immo mr WHERE mr.device_id = v_dev AND mr.valid_to IS NULL;
                END IF;
            END IF;
            v_regtype := COALESCE(v_reg.register_type_code, (SELECT rt.code FROM register_types_immo rt WHERE rt.code = lower(COALESCE(r.code, '#'))));
            v_snap := CASE WHEN r.snap ~ '^[0-9]{4}-[0-9]{2}-[0-9]{2}$' THEN r.snap::date END;
            v_dec := CASE WHEN r.decimals ~ '^[0-9]+$' THEN r.decimals::integer END;
            -- Umrechnung in die Einheit des Registers, wenn beide Einheiten vom gleichen Typ sind (Faktoren aus measure_units_immo)
            v_to := NULL;
            IF v_raw IS NOT NULL AND v_reg.unit_code IS NOT NULL AND v_unit_code IS NOT NULL THEN
                IF v_reg.unit_code = v_unit_code THEN v_to := v_raw;
                ELSE
                    SELECT v_raw * a.to_base / NULLIF(b.to_base, 0) INTO v_to FROM measure_units_immo a, measure_units_immo b
                     WHERE a.code = v_unit_code AND b.code = v_reg.unit_code AND COALESCE(a.base_code, a.code) = COALESCE(b.base_code, b.code) AND a.quantity_kind_code = b.quantity_kind_code;
                END IF;
            ELSIF v_raw IS NOT NULL AND v_unit_code IS NOT NULL THEN
                v_to := v_raw;
            END IF;
            INSERT INTO reading_proposal_values_immo (proposal_id, register_type_code, matched_register_id, raw_text, raw_value, raw_unit_code, value, unit_code, decimals_hint, key_date, reading_kind_code,
                    confidence, proposal_status_code, display_order, note, created_by)
            VALUES (v_rp, v_regtype, v_reg.id, COALESCE(r.raw_text, r.val), v_raw, v_unit_code, v_to, COALESCE(v_reg.unit_code, v_unit_code), v_dec, v_snap,
                    CASE WHEN v_snap IS NOT NULL THEN 'key_date' ELSE 'read' END,
                    LEAST(COALESCE(r.conf, v_conf), COALESCE(NULLIF((v_match ->> 'confidence')::numeric, 0), 1)), 'proposed', v_disp,
                    CASE WHEN v_raw IS NULL THEN 'Wert nicht lesbar' WHEN v_unit_code IS NULL THEN 'Einheit unbekannt: ' || COALESCE(v_unit_raw, 'ohne Einheit') END, immo_current_employee());
        END LOOP;
        UPDATE ai_extraction_proposals_immo SET existing_id = v_dev, match_confidence = NULLIF((v_match ->> 'confidence')::numeric, 0), match_reason = v_match ->> 'method' WHERE id = p.id;
        IF v_dev IS NOT NULL THEN
            v_matched := v_matched + 1;
        ELSIF jsonb_array_length(COALESCE(v_match -> 'candidates', '[]'::jsonb)) > 0 THEN
            v_amb := v_amb + 1;
            SELECT COALESCE(jsonb_agg(c ->> 'serial_no' || ' (Messstelle ' || (c ->> 'meter_point_id') || ')'), '[]'::jsonb) INTO v_choices FROM jsonb_array_elements(v_match -> 'candidates') c;
            v_cid := immo_clarification_create(jsonb_build_object('entity_type', 'ai_extraction', 'entity_id', x.id, 'topic_code', 'meter_assignment', 'origin_code', 'ai',
                'question', 'Zu welchem Zähler gehört die erkannte Nummer ' || COALESCE(v_serial, '?') || '?', 'answer_type_code', 'choice', 'choices', v_choices,
                'explanation', 'Die erkannte Zählernummer passt zu mehreren Geräten oder nur unsicher (Sicherheit ' || COALESCE(v_match ->> 'confidence', '0') || ').',
                'extraction_id', x.id, 'dedupe_key', 'meter_match:' || x.id || ':' || p.id, 'blocks_finalize', false, 'follow_up_kind_code', 'none'));
            v_clar := v_clar || to_jsonb(v_cid);
        ELSE
            v_none := v_none + 1;
        END IF;
    END LOOP;
    RETURN jsonb_build_object('created', v_made, 'matched', v_matched, 'ambiguous', v_amb, 'unmatched', v_none, 'clarifications', v_clar);
END
$$;

-- Übergabefunktion der Dokumenttypen meter_photo und utility_invoice (apply_function): die Ablesungs-Vorschläge liegen bereits vor (P1 bestätigt sie),
-- die Übergabe hält fest, dass die Gruppe übernommen wurde, und legt fehlende Vorschläge nach
CREATE OR REPLACE FUNCTION immo_meter_photo_handover(p_extraction_id bigint, p_proposal_id bigint) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE
    v_id bigint;
BEGIN
    PERFORM immo_meter_photo_proposals(p_extraction_id);
    SELECT rp.id INTO v_id FROM reading_proposals_immo rp WHERE rp.ai_extraction_id = p_extraction_id AND rp.extra ->> 'proposal_id' = p_proposal_id::text;
    IF v_id IS NULL THEN PERFORM immo_raise('target_missing', 'Zu dieser Gruppe gibt es keinen Ablesungsvorschlag', jsonb_build_object('proposal_id', p_proposal_id)); END IF;
    RETURN jsonb_build_object('id', v_id, 'handover', 'reading_proposal');
END
$$;

CREATE OR REPLACE FUNCTION immo_utility_invoice_handover(p_extraction_id bigint, p_proposal_id bigint) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE
    v_id bigint;
BEGIN
    SELECT rp.id INTO v_id FROM reading_proposals_immo rp WHERE rp.ai_extraction_id = p_extraction_id AND rp.extra ->> 'proposal_id' = p_proposal_id::text;
    IF v_id IS NULL THEN PERFORM immo_raise('target_missing', 'Zu dieser Gruppe gibt es keinen Ablesungsvorschlag', jsonb_build_object('proposal_id', p_proposal_id)); END IF;
    RETURN jsonb_build_object('id', v_id, 'handover', 'reading_proposal');
END
$$;

-- ---------------------------------------------------------------------------------------------------------------------------------------
-- Versorgerrechnung und E-Rechnung (A18): strukturierte Daten (Form von backend/api/faktura/einvoice_reader.php) in einen Vorschlag übersetzen
-- ---------------------------------------------------------------------------------------------------------------------------------------

-- Einheit einer Rechnungsposition einordnen: Mengeneinheit (Arbeitspreis) oder Zeitraum (Grundpreis); Quelle ist unit_aliases_immo, dann measure_units_immo
CREATE OR REPLACE FUNCTION immo_invoice_unit(p_unit text) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
DECLARE
    v text := lower(btrim(COALESCE(p_unit, '')));
    a unit_aliases_immo%ROWTYPE;
    v_mu text;
BEGIN
    IF v = '' THEN RETURN jsonb_build_object('kind', 'unknown'); END IF;
    SELECT * INTO a FROM unit_aliases_immo WHERE alias = v AND active;
    IF FOUND THEN
        RETURN CASE WHEN a.interval_code IS NOT NULL THEN jsonb_build_object('kind', 'interval', 'interval_code', a.interval_code)
                    ELSE jsonb_build_object('kind', 'quantity', 'measure_unit_code', a.measure_unit_code) END;
    END IF;
    SELECT m.code INTO v_mu FROM measure_units_immo m WHERE lower(m.code) = v OR lower(m.symbol) = v OR lower(m.name) = v OR lower(COALESCE(m.erp_unit_name, '')) = v LIMIT 1;
    IF v_mu IS NOT NULL THEN
        IF EXISTS (SELECT 1 FROM measure_units_immo m WHERE m.code = v_mu AND m.quantity_kind_code = 'time') THEN RETURN jsonb_build_object('kind', 'time_unit', 'measure_unit_code', v_mu); END IF;
        RETURN jsonb_build_object('kind', 'quantity', 'measure_unit_code', v_mu);
    END IF;
    RETURN jsonb_build_object('kind', 'unknown');
END
$$;

-- Rechnungsdaten in einen Vorschlag übersetzen: Kostenbeleg (insert), Preisstand je Position (neue Periode des Liefervertrags) und Ablesungs-Vorschläge.
-- p_data: vendor, invoice (number, date, service_from, service_to), amounts (net, tax, gross, tax_rate), positions (description, quantity, unit, unit_price, net_amount, tax_rate)
--         und optional customer_no, contract_account, malo_id, meter_number, delivery_address {street, zipcode, city}, readings [{register_code, start_value, start_date,
--         end_value, end_date, unit}].
-- p_context: supply_contract_id, meter_point_id, building_id (Vorgaben, die den Abgleich ersetzen).
-- Die Zuordnung zu Messstelle (Zählernummer, Vertragskonto, Kundennummer) und Haus (Lieferadresse) läuft über die Stammdaten; ist sie nicht eindeutig, entsteht ein
-- Klärungspunkt statt einer Annahme. Es wird nichts in Fachtabellen geschrieben; die Übernahme läuft über immo_extraction_apply.
CREATE OR REPLACE FUNCTION immo_einvoice_propose(p_document_id integer, p_data jsonb, p_context jsonb DEFAULT '{}'::jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE
    d documents_immo%ROWTYPE;
    v_inv jsonb := COALESCE(p_data -> 'invoice', '{}'::jsonb);
    v_am jsonb := COALESCE(p_data -> 'amounts', '{}'::jsonb);
    v_ven jsonb := COALESCE(p_data -> 'vendor', '{}'::jsonb);
    v_ctx jsonb := COALESCE(p_context, '{}'::jsonb);
    v_from date := immo_pj_date(v_inv, 'service_from');
    v_to date := immo_pj_date(v_inv, 'service_to');
    v_net numeric := immo_parse_number(v_am ->> 'net');
    v_gross numeric := immo_parse_number(v_am ->> 'gross');
    v_tax numeric := immo_parse_number(v_am ->> 'tax');
    v_rate numeric := immo_parse_number(v_am ->> 'tax_rate');
    v_sc integer := immo_pj_int(v_ctx, 'supply_contract_id');
    v_mp integer := immo_pj_int(v_ctx, 'meter_point_id');
    v_bld integer := immo_pj_int(v_ctx, 'building_id');
    v_cost_type text;
    v_cno text := immo_pj_text(p_data, 'customer_no');
    v_acct text := immo_pj_text(p_data, 'contract_account');
    v_malo text := immo_pj_text(p_data, 'malo_id');
    v_serial text := immo_pj_text(p_data, 'meter_number');
    v_match jsonb;
    v_how text := CASE WHEN immo_pj_int(v_ctx, 'supply_contract_id') IS NOT NULL THEN 'context' END;
    v_n integer;
    v_job bigint;
    v_ext bigint;
    v_prop bigint;
    v_pos jsonb;
    v_i integer := 0;
    v_u jsonb;
    v_work_qty numeric := 0;
    v_work_unit text;
    v_sum_net numeric := 0;
    v_clar jsonb := '[]'::jsonb;
    v_cid bigint;
    v_kind text;
    v_cur_price integer;
    v_rd jsonb;
    v_rp bigint;
    v_dev integer;
    v_issues text[] := ARRAY[]::text[];
    v_title text;
    v_conf numeric := 1.0;
    v_prices integer := 0;
    v_readings integer := 0;
    v_addr jsonb := p_data -> 'delivery_address';
    v_reg meter_registers_immo%ROWTYPE;
    v_k text;
    v_val numeric;
    v_dt date;
    v_unit_code text;
    v_is_count boolean;
BEGIN
    SELECT * INTO d FROM documents_immo WHERE id = p_document_id AND deleted_at IS NULL;
    IF NOT FOUND THEN PERFORM immo_raise('not_found', 'Dokument nicht gefunden', jsonb_build_object('document_id', p_document_id)); END IF;
    IF p_data IS NULL OR jsonb_typeof(p_data) <> 'object' THEN PERFORM immo_raise('param', 'Die Rechnungsdaten müssen ein Objekt sein', jsonb_build_object('field', 'data')); END IF;
    IF v_from IS NULL OR v_to IS NULL OR v_to < v_from THEN
        PERFORM immo_raise('param', 'Der Leistungszeitraum (service_from, service_to) fehlt oder ist unplausibel', jsonb_build_object('service_from', v_inv ->> 'service_from', 'service_to', v_inv ->> 'service_to'));
    END IF;
    IF jsonb_typeof(COALESCE(p_data -> 'positions', '[]'::jsonb)) <> 'array' THEN PERFORM immo_raise('param', 'positions muss eine Liste sein', jsonb_build_object('field', 'positions')); END IF;
    IF v_net IS NULL AND v_gross IS NULL THEN PERFORM immo_raise('param', 'Weder Netto- noch Bruttobetrag vorhanden', jsonb_build_object('field', 'amounts')); END IF;

    IF EXISTS (SELECT 1 FROM ai_extractions_immo x WHERE x.document_id = d.id AND x.kind_code = 'e_invoice_parse' AND x.status_code IN ('proposed', 'in_review', 'partially_applied', 'applied')) THEN
        PERFORM immo_raise('extraction_exists', 'Zu diesem Dokument gibt es schon eine offene oder übernommene Rechnungsauslesung', jsonb_build_object('document_id', d.id));
    END IF;
    -- Zuordnung zum Liefervertrag: Vorgabe, Kundennummer, Vertragskonto, Marktlokation, Zählernummer (jeweils eindeutig oder gar nicht)
    IF v_sc IS NULL THEN
        FOR v_k IN SELECT unnest(ARRAY['customer_no', 'contract_account', 'malo_id']) LOOP
            EXIT WHEN v_sc IS NOT NULL;
            SELECT count(*), min(s.contract_id) INTO v_n, v_sc FROM supply_contracts_immo s
             WHERE (v_k = 'customer_no' AND v_cno IS NOT NULL AND s.customer_no = v_cno) OR (v_k = 'contract_account' AND v_acct IS NOT NULL AND s.contract_account = v_acct)
                OR (v_k = 'malo_id' AND v_malo IS NOT NULL AND s.malo_id = v_malo);
            IF v_n = 1 THEN v_how := v_k; ELSIF v_n > 1 THEN v_sc := NULL; v_issues := array_append(v_issues, 'ambiguous_' || v_k); END IF;
            IF v_n <> 1 THEN v_sc := NULL; END IF;
        END LOOP;
    END IF;
    IF v_serial IS NOT NULL THEN
        v_match := immo_meter_match_device(v_serial, jsonb_build_object('on', v_to));
        IF v_mp IS NULL AND v_match ->> 'device_id' IS NOT NULL THEN
            SELECT md.meter_point_id INTO v_mp FROM meter_devices_immo md WHERE md.id = (v_match ->> 'device_id')::integer;
        END IF;
        IF v_sc IS NULL AND v_mp IS NOT NULL THEN
            SELECT count(*), min(scp.contract_id) INTO v_n, v_sc FROM supply_contract_points_immo scp WHERE scp.meter_point_id = v_mp AND scp.valid_from <= v_to AND (scp.valid_to IS NULL OR scp.valid_to >= v_from);
            IF v_n <> 1 THEN v_sc := NULL; ELSE v_how := 'meter_number'; END IF;
        END IF;
    END IF;
    IF v_mp IS NULL AND v_sc IS NOT NULL THEN
        SELECT count(*), min(scp.meter_point_id) INTO v_n, v_mp FROM supply_contract_points_immo scp WHERE scp.contract_id = v_sc AND scp.valid_from <= v_to AND (scp.valid_to IS NULL OR scp.valid_to >= v_from);
        IF v_n <> 1 THEN v_mp := NULL; END IF;
    END IF;
    IF v_mp IS NOT NULL THEN
        SELECT mp.cost_type_code, COALESCE(v_bld, mp.building_id, (SELECT u.building_id FROM units_immo u WHERE u.id = mp.unit_id)) INTO v_cost_type, v_bld FROM meter_points_immo mp WHERE mp.id = v_mp;
        IF v_cost_type IS NULL THEN
            SELECT ma.cost_type_code INTO v_cost_type FROM meter_assignments_immo ma
             WHERE ma.meter_point_id = v_mp AND ma.cost_type_code IS NOT NULL AND ma.valid_from <= v_to AND (ma.valid_to IS NULL OR ma.valid_to >= v_to) ORDER BY ma.valid_from DESC LIMIT 1;
        END IF;
    END IF;
    -- Haus über die Lieferadresse (Straße und Postleitzahl), nur wenn eindeutig
    IF v_bld IS NULL AND v_addr IS NOT NULL AND jsonb_typeof(v_addr) = 'object' AND immo_pj_text(v_addr, 'zipcode') IS NOT NULL THEN
        SELECT count(*), min(b.id) INTO v_n, v_bld FROM buildings_immo b
         WHERE b.zipcode = immo_pj_text(v_addr, 'zipcode') AND immo_pj_text(v_addr, 'street') IS NOT NULL
           AND lower(regexp_replace(COALESCE(b.street, ''), '[[:space:].]', '', 'g')) = lower(regexp_replace(v_addr ->> 'street', '[[:space:].]', '', 'g'));
        IF v_n <> 1 THEN v_bld := NULL; END IF;
    END IF;
    IF immo_pj_text(v_inv, 'number') IS NOT NULL AND EXISTS (SELECT 1 FROM cost_items_immo c WHERE c.invoice_no = immo_pj_text(v_inv, 'number')
                 AND c.period_from = v_from AND c.period_to = v_to AND c.status_code <> 'void' AND (v_sc IS NULL OR c.supply_contract_id IS NOT DISTINCT FROM v_sc)) THEN
        v_issues := array_append(v_issues, 'duplicate_invoice');
    END IF;
    IF v_sc IS NULL THEN v_issues := array_append(v_issues, 'contract_unmatched'); END IF;
    IF v_mp IS NULL THEN v_issues := array_append(v_issues, 'meter_point_unmatched'); END IF;
    IF v_bld IS NULL THEN v_issues := array_append(v_issues, 'building_unmatched'); END IF;
    IF v_cost_type IS NULL THEN v_issues := array_append(v_issues, 'cost_type_unmatched'); END IF;

    -- Auftrag (strukturiert gelesen, lokal, ohne Übermittlung) und Auslesung
    INSERT INTO ai_jobs_immo (kind_code, status_code, assistant, provider_code, document_id, entity_type, entity_id, document_type_code, params, employee_id, queued_at, started_at, finished_at, created_by)
    VALUES ('e_invoice_parse', 'done', 'einvoice_reader', 'local', d.id, d.main_entity_type, d.main_entity_id, d.document_type_code,
            jsonb_build_object('source', 'structured', 'supply_contract_id', v_sc, 'meter_point_id', v_mp, 'building_id', v_bld), immo_current_employee(), now(), now(), now(), immo_current_employee())
    RETURNING id INTO v_job;
    INSERT INTO ai_extractions_immo (job_id, document_id, document_type_code, kind_code, status_code, overall_confidence, raw_response, model, created_by)
    VALUES (v_job, d.id, d.document_type_code, 'e_invoice_parse', 'proposed', v_conf, p_data, 'structured', immo_current_employee()) RETURNING id INTO v_ext;

    -- Kostenbeleg
    v_title := left(COALESCE(NULLIF(v_ven ->> 'name', ''), 'Versorger') || ' ' || COALESCE(v_inv ->> 'number', ''), 200);
    v_prop := immo_ai_proposal(v_ext, 'cost_items_immo:cost_item#1', 'cost_items_immo', 'insert', 'Kostenbeleg ' || COALESCE(v_inv ->> 'number', ''), NULL, NULL, NULL, 'cost_item');
    PERFORM immo_ai_add_field(v_ext, v_prop, 'title', 1, v_title, NULL, 1, NULL, NULL, NULL, NULL, 'cost_items_immo', 'title', false, 'text');
    PERFORM immo_ai_add_field(v_ext, v_prop, 'invoice_no', 1, v_inv ->> 'number', NULL, 1, NULL, NULL, NULL, NULL, 'cost_items_immo', 'invoice_no', false, 'text');
    PERFORM immo_ai_add_field(v_ext, v_prop, 'invoice_date', 1, v_inv ->> 'date', NULL, 1, NULL, NULL, NULL, NULL, 'cost_items_immo', 'invoice_date', false, 'date');
    PERFORM immo_ai_add_field(v_ext, v_prop, 'period_from', 1, v_from::text, NULL, 1, NULL, NULL, NULL, NULL, 'cost_items_immo', 'period_from', true, 'date');
    PERFORM immo_ai_add_field(v_ext, v_prop, 'period_to', 1, v_to::text, NULL, 1, NULL, NULL, NULL, NULL, 'cost_items_immo', 'period_to', true, 'date');
    IF v_net IS NOT NULL THEN PERFORM immo_ai_add_field(v_ext, v_prop, 'amount_net', 1, v_net::text, NULL, 1, NULL, NULL, NULL, NULL, 'cost_items_immo', 'amount_net', true, 'money'); END IF;
    IF v_gross IS NOT NULL THEN PERFORM immo_ai_add_field(v_ext, v_prop, 'amount_gross', 1, v_gross::text, NULL, 1, NULL, NULL, NULL, NULL, 'cost_items_immo', 'amount_gross', true, 'money'); END IF;
    IF v_rate IS NOT NULL THEN PERFORM immo_ai_add_field(v_ext, v_prop, 'tax_rate', 1, v_rate::text, NULL, 1, NULL, NULL, NULL, NULL, 'cost_items_immo', 'tax_rate', false, 'percent'); END IF;
    IF v_tax IS NOT NULL THEN PERFORM immo_ai_add_field(v_ext, v_prop, 'tax_amount', 1, v_tax::text, NULL, 1, NULL, NULL, NULL, NULL, 'cost_items_immo', 'tax_amount', false, 'money'); END IF;
    IF v_cost_type IS NOT NULL THEN PERFORM immo_ai_add_field(v_ext, v_prop, 'cost_type_code', 1, v_cost_type, NULL, 1, NULL, NULL, NULL, NULL, 'cost_items_immo', 'cost_type_code', false, 'text'); END IF;
    IF v_bld IS NOT NULL THEN PERFORM immo_ai_add_field(v_ext, v_prop, 'building_id', 1, v_bld::text, NULL, 1, NULL, NULL, NULL, NULL, 'cost_items_immo', 'building_id', false, 'int'); END IF;
    IF v_sc IS NOT NULL THEN PERFORM immo_ai_add_field(v_ext, v_prop, 'supply_contract_id', 1, v_sc::text, NULL, 1, NULL, NULL, NULL, NULL, 'cost_items_immo', 'supply_contract_id', false, 'int'); END IF;
    IF v_mp IS NOT NULL THEN PERFORM immo_ai_add_field(v_ext, v_prop, 'source_point_id', 1, v_mp::text, NULL, 1, NULL, NULL, NULL, NULL, 'cost_items_immo', 'source_point_id', false, 'int'); END IF;

    -- Positionen: Arbeitspreis (Mengeneinheit) und Grundpreis (Zeitraum), Prüfsumme der Nettobeträge
    FOR v_pos IN SELECT value FROM jsonb_array_elements(COALESCE(p_data -> 'positions', '[]'::jsonb)) LOOP
        v_i := v_i + 1;
        IF jsonb_typeof(v_pos) <> 'object' THEN PERFORM immo_raise('param', 'Eine Position ist kein Objekt', jsonb_build_object('position', v_i)); END IF;
        v_u := immo_invoice_unit(v_pos ->> 'unit');
        v_sum_net := v_sum_net + COALESCE(immo_parse_number(v_pos ->> 'net_amount'), 0);
        -- Verbrauchsmenge: nur Positionen mit einer Mengeneinheit, die keine Stückzahl ist (Zählermiete je Stück ist keine kWh); gemischte Einheiten werden gefragt
        v_is_count := v_u ->> 'kind' = 'quantity' AND EXISTS (SELECT 1 FROM measure_units_immo m WHERE m.code = v_u ->> 'measure_unit_code' AND m.quantity_kind_code = 'count');
        IF v_u ->> 'kind' = 'quantity' AND NOT v_is_count THEN
            v_work_unit := COALESCE(v_work_unit, v_u ->> 'measure_unit_code');
            IF v_work_unit = v_u ->> 'measure_unit_code' THEN
                v_work_qty := v_work_qty + COALESCE(immo_parse_number(v_pos ->> 'quantity'), 0);
            ELSE
                v_issues := array_append(v_issues, 'mixed_units');
            END IF;
        ELSIF v_is_count THEN
            v_issues := array_append(v_issues, 'unit_not_priceable:' || COALESCE(v_pos ->> 'unit', ''));
        END IF;
        IF v_u ->> 'kind' IN ('quantity', 'interval') AND NOT v_is_count AND v_sc IS NOT NULL AND immo_parse_number(v_pos ->> 'unit_price') IS NOT NULL THEN
            v_kind := CASE WHEN v_u ->> 'kind' = 'quantity' THEN 'work_price' ELSE 'base_price' END;
            IF EXISTS (SELECT 1 FROM supply_prices_immo sp WHERE sp.contract_id = v_sc AND sp.price_kind_code = v_kind AND sp.valid_from = v_from
                          AND COALESCE(sp.unit_code, '') = COALESCE(CASE WHEN v_u ->> 'kind' = 'quantity' THEN v_u ->> 'measure_unit_code' END, '')) THEN
                v_issues := array_append(v_issues, 'price_already_recorded:' || v_kind);
                CONTINUE;
            END IF;
            SELECT sp.id INTO v_cur_price FROM supply_prices_immo sp
             WHERE sp.contract_id = v_sc AND sp.price_kind_code = v_kind AND sp.valid_to IS NULL AND sp.valid_from < v_from ORDER BY sp.valid_from DESC LIMIT 1;
            v_prop := immo_ai_proposal(v_ext, 'supply_prices_immo:price#' || v_i, 'supply_prices_immo', CASE WHEN v_cur_price IS NULL THEN 'insert' ELSE 'new_period' END,
                                       CASE WHEN v_kind = 'work_price' THEN 'Arbeitspreis' ELSE 'Grundpreis' END || ' ' || COALESCE(v_pos ->> 'description', ''), v_cur_price, NULL, NULL, 'supply_price');
            PERFORM immo_ai_add_field(v_ext, v_prop, 'price_kind_code', 1, v_kind, NULL, 1, NULL, NULL, NULL, '{"fixed": true}', 'supply_prices_immo', 'price_kind_code', false, 'text');
            PERFORM immo_ai_add_field(v_ext, v_prop, 'contract_id', 1, v_sc::text, NULL, 1, NULL, NULL, NULL, '{"fixed": true}', 'supply_prices_immo', 'contract_id', false, 'int');
            PERFORM immo_ai_add_field(v_ext, v_prop, 'is_gross', 1, 'false', NULL, 1, NULL, NULL, NULL, '{"fixed": true}', 'supply_prices_immo', 'is_gross', false, 'bool');
            PERFORM immo_ai_add_field(v_ext, v_prop, 'source_code', 1, 'document', NULL, 1, NULL, NULL, NULL, '{"fixed": true}', 'supply_prices_immo', 'source_code', false, 'text');
            PERFORM immo_ai_add_field(v_ext, v_prop, 'document_id', 1, d.id::text, NULL, 1, NULL, NULL, NULL, '{"fixed": true}', 'supply_prices_immo', 'document_id', false, 'int');
            PERFORM immo_ai_add_field(v_ext, v_prop, 'amount', 1, (v_pos ->> 'unit_price'), v_pos ->> 'unit', 1, NULL, NULL, NULL, NULL, 'supply_prices_immo', 'amount', true, 'decimal');
            PERFORM immo_ai_add_field(v_ext, v_prop, 'valid_from', 1, v_from::text, NULL, 1, NULL, NULL, NULL, NULL, 'supply_prices_immo', 'valid_from', true, 'date');
            IF v_u ->> 'kind' = 'quantity' THEN
                PERFORM immo_ai_add_field(v_ext, v_prop, 'unit_code', 1, v_u ->> 'measure_unit_code', NULL, 1, NULL, NULL, NULL, NULL, 'supply_prices_immo', 'unit_code', false, 'text');
            ELSE
                PERFORM immo_ai_add_field(v_ext, v_prop, 'per_interval_code', 1, v_u ->> 'interval_code', NULL, 1, NULL, NULL, NULL, NULL, 'supply_prices_immo', 'per_interval_code', false, 'text');
            END IF;
            IF immo_parse_number(v_pos ->> 'tax_rate') IS NOT NULL THEN
                PERFORM immo_ai_add_field(v_ext, v_prop, 'tax_rate', 1, v_pos ->> 'tax_rate', NULL, 1, NULL, NULL, NULL, NULL, 'supply_prices_immo', 'tax_rate', false, 'percent');
            END IF;
            v_prices := v_prices + 1;
        ELSIF v_u ->> 'kind' = 'unknown' THEN
            v_issues := array_append(v_issues, 'unit_unknown:' || COALESCE(v_pos ->> 'unit', ''));
        END IF;
    END LOOP;
    IF v_work_unit IS NOT NULL AND v_work_qty > 0 THEN
        SELECT p.id INTO v_prop FROM ai_extraction_proposals_immo p WHERE p.extraction_id = v_ext AND p.target_table = 'cost_items_immo';
        PERFORM immo_ai_add_field(v_ext, v_prop, 'quantity', 1, v_work_qty::text, v_work_unit, 1, NULL, NULL, NULL, NULL, 'cost_items_immo', 'quantity', false, 'quantity');
        PERFORM immo_ai_add_field(v_ext, v_prop, 'quantity_unit_code', 1, v_work_unit, NULL, 1, NULL, NULL, NULL, NULL, 'cost_items_immo', 'quantity_unit_code', false, 'text');
    END IF;
    SELECT p.id INTO v_prop FROM ai_extraction_proposals_immo p WHERE p.extraction_id = v_ext AND p.target_table = 'cost_items_immo';
    PERFORM immo_ai_add_field(v_ext, v_prop, 'document_id', 1, d.id::text, NULL, 1, NULL, NULL, NULL, '{"fixed": true}', 'cost_items_immo', 'document_id', false, 'int');
    PERFORM immo_ai_add_field(v_ext, v_prop, 'status_code', 1, 'draft', NULL, 1, NULL, NULL, NULL, '{"fixed": true}', 'cost_items_immo', 'status_code', false, 'text');
    PERFORM immo_ai_add_field(v_ext, v_prop, 'source_code', 1, 'document', NULL, 1, NULL, NULL, NULL, '{"fixed": true}', 'cost_items_immo', 'source_code', false, 'text');
    PERFORM immo_ai_add_field(v_ext, v_prop, 'ai_extraction_id', 1, v_ext::text, NULL, 1, NULL, NULL, NULL, '{"fixed": true}', 'cost_items_immo', 'ai_extraction_id', false, 'int');
    IF v_i > 0 AND v_net IS NOT NULL AND abs(v_sum_net - v_net) > 0.01 THEN v_issues := array_append(v_issues, 'positions_sum_differs'); END IF;
    IF v_net IS NOT NULL AND v_tax IS NOT NULL AND v_gross IS NOT NULL AND abs(v_net + v_tax - v_gross) > 0.01 THEN v_issues := array_append(v_issues, 'amounts_inconsistent'); END IF;

    -- Ablesungen aus der Rechnung (Anfangs- und Endstand je Zähler) als Vorschläge der Ablesung
    IF jsonb_typeof(COALESCE(p_data -> 'readings', '[]'::jsonb)) <> 'array' THEN PERFORM immo_raise('param', 'readings muss eine Liste sein', jsonb_build_object('field', 'readings')); END IF;
    IF jsonb_array_length(COALESCE(p_data -> 'readings', '[]'::jsonb)) > 0 THEN
        v_dev := COALESCE((v_match ->> 'device_id')::integer, (SELECT md.id FROM meter_devices_immo md WHERE md.meter_point_id = v_mp AND md.valid_from <= v_to AND (md.valid_to IS NULL OR md.valid_to >= v_to) ORDER BY md.valid_from DESC LIMIT 1));
        INSERT INTO reading_proposals_immo (document_id, ai_extraction_id, source_code, recognized_meter_no, context_meter_point_id, context_building_id, matched_device_id, match_method, match_confidence,
                candidates, proposal_status_code, suggest_new_device, overall_confidence, extra, created_by)
        VALUES (d.id, v_ext, 'supplier_invoice', v_serial, v_mp, v_bld, v_dev, CASE WHEN v_dev IS NOT NULL THEN COALESCE(v_match ->> 'method', 'context') END,
                CASE WHEN v_dev IS NOT NULL THEN COALESCE((v_match ->> 'confidence')::numeric, 0.9) END, v_match -> 'candidates', 'proposed', v_dev IS NULL, 1.0,
                jsonb_build_object('invoice_no', v_inv ->> 'number'), immo_current_employee())
        RETURNING id INTO v_rp;
        v_prop := immo_ai_proposal(v_ext, 'reading_proposals_immo:reading#1', 'reading_proposals_immo', 'handover', 'Ablesungen laut Rechnung', v_dev, NULL, NULL, 'reading_proposal_value');
        UPDATE reading_proposals_immo SET extra = extra || jsonb_build_object('proposal_id', v_prop) WHERE id = v_rp;
        v_i := 0;
        FOR v_rd IN SELECT value FROM jsonb_array_elements(p_data -> 'readings') LOOP
            FOREACH v_k IN ARRAY ARRAY['start', 'end'] LOOP
                v_val := immo_parse_number(v_rd ->> (v_k || '_value'));
                v_dt := CASE WHEN v_rd ->> (v_k || '_date') ~ '^[0-9]{4}-[0-9]{2}-[0-9]{2}$' THEN (v_rd ->> (v_k || '_date'))::date ELSE CASE WHEN v_k = 'start' THEN v_from - 1 ELSE v_to END END;   -- Stände gelten zum Tagesende (Paket 1): der Anfangsstand ist der Stand vom Vortag des Leistungsbeginns
                IF v_val IS NULL THEN CONTINUE; END IF;
                v_i := v_i + 1;
                v_reg := NULL;
                IF v_dev IS NOT NULL THEN
                    SELECT * INTO v_reg FROM meter_registers_immo mr WHERE mr.device_id = v_dev AND (mr.valid_to IS NULL OR mr.valid_to >= v_dt)
                       AND (mr.register_type_code = lower(COALESCE(v_rd ->> 'register_code', '#')) OR lower(COALESCE(mr.obis_code, '')) = lower(COALESCE(v_rd ->> 'register_code', '#')))
                     ORDER BY mr.is_primary DESC NULLS LAST, mr.id LIMIT 1;
                    IF NOT FOUND AND (SELECT count(*) FROM meter_registers_immo mr WHERE mr.device_id = v_dev AND mr.valid_to IS NULL) = 1 THEN
                        SELECT * INTO v_reg FROM meter_registers_immo mr WHERE mr.device_id = v_dev AND mr.valid_to IS NULL;
                    END IF;
                END IF;
                v_unit_code := COALESCE((SELECT m.code FROM measure_units_immo m WHERE lower(m.code) = lower(COALESCE(v_rd ->> 'unit', '#')) OR lower(m.symbol) = lower(COALESCE(v_rd ->> 'unit', '#')) LIMIT 1),
                                        (SELECT a.measure_unit_code FROM unit_aliases_immo a WHERE a.alias = lower(COALESCE(v_rd ->> 'unit', '#'))), v_reg.unit_code);
                INSERT INTO reading_proposal_values_immo (proposal_id, register_type_code, matched_register_id, raw_text, raw_value, raw_unit_code, value, unit_code, key_date, reading_kind_code,
                        confidence, proposal_status_code, display_order, created_by)
                VALUES (v_rp, v_reg.register_type_code, v_reg.id, v_rd ->> (v_k || '_value'), v_val, v_unit_code, v_val, COALESCE(v_reg.unit_code, v_unit_code), v_dt,
                        CASE WHEN v_k = 'start' THEN 'period_start' ELSE 'period_end' END, 1.0, 'proposed', v_i, immo_current_employee());
                v_readings := v_readings + 1;
            END LOOP;
        END LOOP;
        PERFORM immo_ai_add_field(v_ext, v_prop, 'reading_count', 1, v_readings::text, NULL, 1, NULL, NULL, NULL, '{"info": true, "fixed": true}', NULL, NULL, false, 'int');
    END IF;

    -- Unklares wird gefragt, nicht angenommen
    IF cardinality(v_issues) > 0 THEN
        v_cid := immo_clarification_create(jsonb_build_object('entity_type', 'ai_extraction', 'entity_id', v_ext, 'topic_code', CASE WHEN 'positions_sum_differs' = ANY (v_issues) OR 'amounts_inconsistent' = ANY (v_issues) THEN 'data_conflict' ELSE 'meter_assignment' END,
                'origin_code', 'import', 'question', 'Die Rechnung ' || COALESCE(v_inv ->> 'number', '') || ' lässt sich nicht vollständig zuordnen oder prüfen: ' || array_to_string(v_issues, ', '),
                'answer_type_code', 'text', 'extraction_id', v_ext, 'dedupe_key', 'einvoice:' || v_ext, 'follow_up_kind_code', 'none', 'explanation',
                'Ohne Zuordnung (Vertrag, Messstelle, Haus) kann der Kostenbeleg nicht übernommen werden.'));
        v_clar := v_clar || to_jsonb(v_cid);
    END IF;
    UPDATE documents_immo SET status_code = 'extracted' WHERE id = d.id AND status_code IN ('uploaded', 'classified');
    RETURN immo_ok(jsonb_build_object('extraction_id', v_ext, 'job_id', v_job, 'supply_contract_id', v_sc, 'meter_point_id', v_mp, 'building_id', v_bld, 'matched_by', v_how,
                                      'prices', v_prices, 'readings', v_readings, 'issues', to_jsonb(v_issues), 'clarifications', v_clar,
                                      'quantity', v_work_qty, 'quantity_unit_code', v_work_unit));
END
$$;

COMMENT ON FUNCTION immo_entity_pk(text) IS 'Schlüsselspalte einer Tabelle (aus entity_types_immo oder dem Primärschlüssel)';
COMMENT ON FUNCTION immo_extraction_target_allowed(text, text) IS 'Prüft, ob die Übernahme in diese Spalte schreiben darf: als Ziel vereinbart (Daten) und als Spalte vorhanden';
COMMENT ON FUNCTION immo_extraction_write_proposal(bigint) IS 'Schreibt eine bestätigte Vorschlagsgruppe gemäß Schreibmodus (insert, update, new_period, link_existing, handover); wirft bei Fehlern, der Aufrufer fängt je Gruppe ab';
COMMENT ON FUNCTION immo_extraction_apply(bigint, jsonb) IS 'Übernimmt bestätigte Felder einer Auslesung in die Zieltabellen mit Herkunftsnachweis; ohne ausdrückliche Entscheidung wird nichts geschrieben; je Gruppe ein Teilblock';
COMMENT ON FUNCTION immo_form_prefill(text, jsonb, integer[]) IS 'Liefert für ein Formular die Feldvorschläge aus Bestand und Auslesungen der Dokumente mit Herkunft; reiht bei Bedarf einen KI-Auftrag ein';
COMMENT ON FUNCTION immo_serial_norm(text, boolean) IS 'Macht Zählernummern vergleichbar (Großschreibung, nur Buchstaben und Ziffern, typische Verwechslungen der Texterkennung vereinheitlicht)';
COMMENT ON FUNCTION immo_meter_match_device(text, jsonb) IS 'Sucht das Gerät zu einer erkannten Zählernummer (exakt, unscharf, mit Kontext); mehrdeutige oder unsichere Treffer liefern kein Gerät, sondern Kandidaten';
COMMENT ON FUNCTION immo_meter_photo_proposals(bigint) IS 'Übersetzt die Gruppen eines Zählerfotos in Ablesungs-Vorschläge mit Vertrauen; Mehrdeutigkeit wird ein Klärungspunkt; bestätigt wird in P1';
COMMENT ON FUNCTION immo_meter_photo_handover(bigint, bigint) IS 'Übergabefunktion des Dokumenttyps meter_photo: liefert den Ablesungsvorschlag der Gruppe';
COMMENT ON FUNCTION immo_utility_invoice_handover(bigint, bigint) IS 'Übergabefunktion des Dokumenttyps utility_invoice: liefert den Ablesungsvorschlag der Gruppe';
COMMENT ON FUNCTION immo_invoice_unit(text) IS 'Ordnet das Einheitenkürzel einer Rechnungsposition einer Mengeneinheit (Arbeitspreis) oder einem Zeitraum (Grundpreis) zu';
COMMENT ON FUNCTION immo_einvoice_propose(integer, jsonb, jsonb) IS 'Übersetzt strukturierte Rechnungsdaten einer Versorgerrechnung in einen Vorschlag: Kostenbeleg, Preisstand je Position, Ablesungen; Zuordnung über Kundennummer, Vertragskonto, Marktlokation, Zählernummer und Lieferadresse, Unklares wird Klärungspunkt';
