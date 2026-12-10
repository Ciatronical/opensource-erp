-- ============================================================================
-- Paket 6d: Klärungspunkte (A20), Notizen, Fristen, Erinnerungen, Empfehlungen (Bereich 40)
-- Klärungspunkte sind offene Fragen statt stiller Annahmen; sperrende Klärungspunkte wirken über einen Compliance-Befund aufs Festschreiben
-- (Regel CLARIFICATION-BLOCKS-ENTITY). Erinnerungen werden nicht gespeichert, sondern berechnet; gespeichert sind nur Fristen,
-- Zurückstellungen, Empfehlungen und Klärungen. Quellfunktionen der Fachpakete werden spät gebunden: fehlt eine, wird sie übersprungen und gemeldet.
-- Vertrag einer Quellfunktion (reminder_sources_immo.function_name, sonst immo_due_<code>): f(p_as_of date, p_filter jsonb) liefert jsonb (Liste von Objekten)
-- oder eine Tabelle mit den Spalten entity_type, entity_id, due_on, priority, amount, text_key, params, action, owner_id, title.
-- ============================================================================

-- Sachen, deren sperrende Klärungspunkte eine Sache blockieren: die Sache selbst und nur die wirklich abhängigen Vorgänge.
-- Abrechnung: ihr Abrechnungskreis, die Häuser des Kreises, die Einheiten und Verträge ihrer Mieterzeilen (und direkte Einheiten des Kreises), Zählpunkte der Häuser.
-- Vertrag: nur er selbst (Klärung zu Haus, Einheit oder Eigentümer sperrt den Vertrag nicht). Mieterhöhung: sie selbst und ihr Vertrag. Alle anderen: nur sie selbst.
CREATE OR REPLACE FUNCTION immo_entity_scope_set(p_entity_type text, p_entity_id bigint) RETURNS TABLE (entity_type text, entity_id bigint) LANGUAGE plpgsql STABLE AS $$
BEGIN
    RETURN QUERY SELECT p_entity_type, p_entity_id;
    IF p_entity_type = 'settlement' THEN
        RETURN QUERY SELECT 'billing_group'::text, s.billing_group_id::bigint FROM settlements_immo s WHERE s.id = p_entity_id;
        RETURN QUERY SELECT 'building'::text, m.building_id::bigint FROM settlements_immo s JOIN billing_group_members_immo m ON m.billing_group_id = s.billing_group_id
                      WHERE s.id = p_entity_id AND m.building_id IS NOT NULL;
        RETURN QUERY SELECT 'unit'::text, st.unit_id::bigint FROM settlement_tenants_immo st WHERE st.settlement_id = p_entity_id AND st.unit_id IS NOT NULL;
        RETURN QUERY SELECT 'unit'::text, m.unit_id::bigint FROM settlements_immo s JOIN billing_group_members_immo m ON m.billing_group_id = s.billing_group_id
                      WHERE s.id = p_entity_id AND m.unit_id IS NOT NULL;
        RETURN QUERY SELECT 'contract'::text, st.contract_id::bigint FROM settlement_tenants_immo st WHERE st.settlement_id = p_entity_id AND st.contract_id IS NOT NULL;
        RETURN QUERY SELECT 'meter_point'::text, mp.id::bigint FROM settlements_immo s JOIN billing_group_members_immo m ON m.billing_group_id = s.billing_group_id
                      JOIN meter_points_immo mp ON mp.building_id = m.building_id WHERE s.id = p_entity_id;
    ELSIF p_entity_type = 'rent_increase' THEN
        RETURN QUERY SELECT 'contract'::text, r.contract_id::bigint FROM rent_increases_immo r WHERE r.id = p_entity_id;
    END IF;
END
$$;

-- Offene sperrende Klärungspunkte, die für eine Sache gelten (offen oder zurückgestellt: Zurückstellen blendet nur die Erinnerung aus, die Sperre bleibt)
CREATE OR REPLACE FUNCTION immo_clarification_blockers(p_entity_type text, p_entity_id bigint) RETURNS jsonb LANGUAGE sql STABLE AS $$
    SELECT COALESCE(jsonb_agg(jsonb_build_object('id', c.id, 'question', c.question, 'topic_code', c.topic_code, 'entity_type', c.entity_type, 'entity_id', c.entity_id,
                                                'status_code', c.status_code) ORDER BY c.id), '[]'::jsonb)
      FROM clarifications_immo c
     WHERE c.blocks_finalize AND c.status_code IN (SELECT code FROM clarification_statuses_immo WHERE is_open)
       AND EXISTS (SELECT 1 FROM immo_entity_scope_set(p_entity_type, p_entity_id) s WHERE s.entity_type = c.entity_type AND s.entity_id = c.entity_id)
$$;

-- Klärungspunkt anlegen. dedupe_key verhindert Doppelfragen (offene gleiche Frage wird zurückgegeben). Frage über question (Text) oder question_key mit
-- question_params (Übersetzung); fehlt beides, gilt der Name des Themas. Standardwerte (Priorität, Sperre, Antwortart) kommen aus dem Thema.
CREATE OR REPLACE FUNCTION immo_clarification_create(p_payload jsonb) RETURNS bigint LANGUAGE plpgsql AS $$
DECLARE
    v_topic text := COALESCE(immo_pj_text(p_payload, 'topic_code'), 'other');
    t clarification_topics_immo%ROWTYPE;
    v_id bigint;
    v_dedupe text := immo_pj_text(p_payload, 'dedupe_key');
    v_origin text := COALESCE(immo_pj_text(p_payload, 'origin_code'), 'manual');
    v_et text := immo_pj_text(p_payload, 'entity_type');
    v_ei bigint := immo_pj_bigint(p_payload, 'entity_id');
    v_owner integer := immo_pj_int(p_payload, 'owner_id');
    v_q text := immo_pj_text(p_payload, 'question');
    v_answer text;
    v_fk text := COALESCE(immo_pj_text(p_payload, 'follow_up_kind_code'), 'none');
    v_choices jsonb := p_payload -> 'choices';
BEGIN
    SELECT * INTO t FROM clarification_topics_immo WHERE code = v_topic AND active;
    IF NOT FOUND THEN PERFORM immo_raise('param', 'Unbekanntes Thema des Klärungspunkts', jsonb_build_object('topic_code', v_topic)); END IF;
    IF v_dedupe IS NOT NULL THEN
        SELECT c.id INTO v_id FROM clarifications_immo c WHERE c.dedupe_key = v_dedupe AND c.status_code IN ('open', 'snoozed');
        IF v_id IS NOT NULL THEN RETURN v_id; END IF;
    END IF;
    IF NOT EXISTS (SELECT 1 FROM clarification_origins_immo WHERE code = v_origin) THEN PERFORM immo_raise('param', 'Unbekannte Herkunft', jsonb_build_object('origin_code', v_origin)); END IF;
    IF NOT EXISTS (SELECT 1 FROM follow_up_kinds_immo WHERE code = v_fk) THEN PERFORM immo_raise('param', 'Unbekannte Folgeaktion', jsonb_build_object('follow_up_kind_code', v_fk)); END IF;
    v_answer := COALESCE(immo_pj_text(p_payload, 'answer_type_code'), t.default_answer_type_code, 'text');
    IF NOT EXISTS (SELECT 1 FROM answer_types_immo WHERE code = v_answer) THEN PERFORM immo_raise('param', 'Unbekannte Antwortart', jsonb_build_object('answer_type_code', v_answer)); END IF;
    IF v_answer IN ('choice', 'multi_choice') AND (v_choices IS NULL OR jsonb_typeof(v_choices) <> 'array' OR jsonb_array_length(v_choices) = 0) THEN
        PERFORM immo_raise('param', 'Für eine Auswahlfrage fehlen die Antworten (choices)', jsonb_build_object('field', 'choices'));
    END IF;
    IF v_q IS NULL AND immo_pj_text(p_payload, 'question_key') IS NULL THEN v_q := t.name; END IF;
    -- Verweise vorab prüfen: eine unbekannte Nummer ist ein Eingabefehler, kein Fremdschlüsselfehler der Datenbank
    IF immo_pj_bigint(p_payload, 'extraction_id') IS NOT NULL AND NOT EXISTS (SELECT 1 FROM ai_extractions_immo x WHERE x.id = immo_pj_bigint(p_payload, 'extraction_id')) THEN PERFORM immo_raise('not_found', 'Auslesung nicht gefunden', jsonb_build_object('extraction_id', immo_pj_bigint(p_payload, 'extraction_id'))); END IF;
    IF immo_pj_bigint(p_payload, 'ai_job_id') IS NOT NULL AND NOT EXISTS (SELECT 1 FROM ai_jobs_immo x WHERE x.id = immo_pj_bigint(p_payload, 'ai_job_id')) THEN PERFORM immo_raise('not_found', 'KI-Auftrag nicht gefunden', jsonb_build_object('ai_job_id', immo_pj_bigint(p_payload, 'ai_job_id'))); END IF;
    IF v_owner IS NOT NULL AND NOT EXISTS (SELECT 1 FROM owners_immo x WHERE x.id = v_owner) THEN PERFORM immo_raise('not_found', 'Eigentümer nicht gefunden', jsonb_build_object('owner_id', v_owner)); END IF;
    IF v_et IS NOT NULL AND NOT EXISTS (SELECT 1 FROM entity_types_immo e WHERE e.code = v_et) THEN PERFORM immo_raise('entity_type_unknown', 'Unbekannter Entitätstyp', jsonb_build_object('entity_type', v_et)); END IF;
    IF v_owner IS NULL AND v_et IS NOT NULL THEN v_owner := (immo_entity_scope(v_et, v_ei) ->> 'owner_id')::integer; END IF;
    INSERT INTO clarifications_immo (entity_type, entity_id, owner_id, topic_code, question, question_key, question_params, explanation, assumption_text, origin_code, origin_ref, ai_job_id, extraction_id,
            answer_type_code, choices, suggested_answer, priority_code, due_on, blocks_finalize, status_code, follow_up_kind_code, follow_up_target_table, follow_up_target_column, follow_up_target_id,
            follow_up_payload, follow_up_state_code, dedupe_key, process_step_instance_id, created_by)
    VALUES (v_et, v_ei, v_owner, v_topic, COALESCE(v_q, t.name), immo_pj_text(p_payload, 'question_key'), p_payload -> 'question_params', COALESCE(immo_pj_text(p_payload, 'explanation'), immo_pj_text(p_payload, 'note')),
            immo_pj_text(p_payload, 'assumption_text'), v_origin, immo_pj_text(p_payload, 'origin_ref'), immo_pj_bigint(p_payload, 'ai_job_id'), immo_pj_bigint(p_payload, 'extraction_id'),
            v_answer, v_choices, p_payload -> 'suggested_answer', COALESCE(immo_pj_text(p_payload, 'priority_code'), t.default_priority_code, 'normal'), immo_pj_date(p_payload, 'due_on'),
            COALESCE(CASE WHEN p_payload -> 'blocks_finalize' IS NOT NULL THEN immo_pj_bool(p_payload, 'blocks_finalize') END, t.blocks_finalize, false), 'open', v_fk,
            immo_pj_text(p_payload, 'follow_up_target_table'), immo_pj_text(p_payload, 'follow_up_target_column'), immo_pj_bigint(p_payload, 'follow_up_target_id'),
            p_payload -> 'follow_up_payload', 'none', v_dedupe, immo_pj_bigint(p_payload, 'process_step_instance_id'), immo_current_employee())
    RETURNING id INTO v_id;
    RETURN v_id;
END
$$;

-- Antwort prüfen (Antwortart) und als Wert vereinheitlichen: liefert jsonb-Wert; falsche Antwort ergibt IMMO_ANSWER_INVALID
CREATE OR REPLACE FUNCTION immo_clarification_check_answer(c clarifications_immo, p_answer jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
DECLARE
    v jsonb := CASE WHEN jsonb_typeof(p_answer) = 'object' THEN p_answer -> 'value' ELSE p_answer END;
    v_t text := CASE WHEN v IS NULL OR jsonb_typeof(v) IN ('null', 'object', 'array') THEN NULL ELSE btrim(v #>> '{}') END;
    n numeric;
    v_ok boolean := false;
    e jsonb;
BEGIN
    IF v IS NULL OR jsonb_typeof(v) = 'null' OR (jsonb_typeof(v) = 'string' AND v_t = '') THEN
        PERFORM immo_raise('answer_invalid', 'Die Antwort fehlt', jsonb_build_object('answer_type_code', c.answer_type_code));
    END IF;
    CASE c.answer_type_code
        WHEN 'text' THEN
            RETURN to_jsonb(v_t);
        WHEN 'yes_no' THEN
            IF lower(v_t) IN ('true', 'ja', 'yes', '1') THEN RETURN 'true'::jsonb; ELSIF lower(v_t) IN ('false', 'nein', 'no', '0') THEN RETURN 'false'::jsonb; END IF;
        WHEN 'choice' THEN
            FOR e IN SELECT value FROM jsonb_array_elements(COALESCE(c.choices, '[]'::jsonb)) LOOP
                IF (CASE WHEN jsonb_typeof(e) = 'object' THEN e ->> 'value' ELSE e #>> '{}' END) = v_t THEN RETURN to_jsonb(v_t); END IF;
            END LOOP;
            PERFORM immo_raise('choice_invalid', 'Die Antwort steht nicht unter den Auswahlmöglichkeiten', jsonb_build_object('answer', v_t));
        WHEN 'multi_choice' THEN
            IF jsonb_typeof(v) = 'array' AND jsonb_array_length(v) > 0 AND NOT EXISTS (
                   SELECT 1 FROM jsonb_array_elements_text(v) a WHERE NOT EXISTS (SELECT 1 FROM jsonb_array_elements(COALESCE(c.choices, '[]'::jsonb)) ch
                           WHERE (CASE WHEN jsonb_typeof(ch) = 'object' THEN ch ->> 'value' ELSE ch #>> '{}' END) = a)) THEN RETURN v; END IF;
            PERFORM immo_raise('choice_invalid', 'Die Antwort steht nicht unter den Auswahlmöglichkeiten', jsonb_build_object('answer', v));
        WHEN 'number', 'amount' THEN
            n := immo_parse_number(v_t);
            IF n IS NOT NULL THEN RETURN to_jsonb(n); END IF;
        WHEN 'date' THEN
            IF v_t ~ '^[0-9]{4}-[0-9]{2}-[0-9]{2}$' THEN BEGIN RETURN to_jsonb(v_t::date::text); EXCEPTION WHEN OTHERS THEN NULL; END; END IF;
            IF v_t ~ '^[0-9]{1,2}\.[0-9]{1,2}\.[0-9]{4}$' THEN BEGIN RETURN to_jsonb(to_date(v_t, 'DD.MM.YYYY')::text); EXCEPTION WHEN OTHERS THEN NULL; END; END IF;
        WHEN 'record_ref', 'party_ref' THEN
            IF v_t ~ '^[0-9]{1,9}$' THEN RETURN to_jsonb(v_t::integer); END IF;
        WHEN 'document_upload' THEN
            IF v_t ~ '^[0-9]{1,9}$' AND EXISTS (SELECT 1 FROM documents_immo WHERE id = v_t::integer AND deleted_at IS NULL) THEN RETURN to_jsonb(v_t::integer); END IF;
        ELSE NULL;
    END CASE;
    PERFORM immo_raise('answer_invalid', 'Die Antwort passt nicht zur Antwortart', jsonb_build_object('answer_type_code', c.answer_type_code, 'answer', v));
    RETURN NULL;
END
$$;

-- Klärungspunkt beantworten und die Folgeaktion ausführen. p_answer: {"value": ...} oder der Wert selbst.
-- Folgeaktionen: set_field (Wert in Zielspalte, mit Herkunftsnachweis manual), create_record, create_deadline, run_function (nur freigegebene API-Funktion),
-- open_form und attach_document (Hinweis an die Oberfläche), none. Die Antwort ist die ausdrückliche Entscheidung des Benutzers.
CREATE OR REPLACE FUNCTION immo_clarification_answer(p_id bigint, p_answer jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE
    c clarifications_immo%ROWTYPE;
    v_val jsonb;
    v_state text := 'none';
    v_res jsonb := '{}'::jsonb;
    v_old text;
    v_pk text;
    v_payload jsonb;
    v_fn text;
    v_k text;
    v_vals jsonb;
    v_tid bigint;
    v_dl bigint;
BEGIN
    SELECT * INTO c FROM clarifications_immo WHERE id = p_id FOR UPDATE;
    IF NOT FOUND THEN PERFORM immo_raise('not_found', 'Klärungspunkt nicht gefunden', jsonb_build_object('clarification_id', p_id)); END IF;
    IF NOT EXISTS (SELECT 1 FROM clarification_statuses_immo s WHERE s.code = c.status_code AND s.is_open) THEN
        PERFORM immo_raise('not_open', 'Der Klärungspunkt ist nicht mehr offen', jsonb_build_object('clarification_id', p_id, 'status_code', c.status_code));
    END IF;
    v_val := immo_clarification_check_answer(c, p_answer);
    UPDATE clarifications_immo SET answer_value = v_val, answer_text = CASE WHEN jsonb_typeof(v_val) = 'string' THEN v_val #>> '{}' ELSE v_val::text END,
           answered_by = immo_current_employee(), answered_at = now(), status_code = 'answered', snoozed_until = NULL WHERE id = p_id;

    IF c.follow_up_kind_code = 'set_field' THEN
        IF c.follow_up_target_table IS NULL OR c.follow_up_target_column IS NULL OR c.follow_up_target_id IS NULL
           OR NOT immo_extraction_target_allowed(c.follow_up_target_table, c.follow_up_target_column) THEN
            PERFORM immo_raise('target_missing', 'Das Ziel der Folgeaktion ist nicht vereinbart oder nicht vorhanden', jsonb_build_object('table', c.follow_up_target_table, 'column', c.follow_up_target_column));
        END IF;
        v_pk := immo_entity_pk(c.follow_up_target_table);
        EXECUTE format('SELECT t.%I::text FROM %I t WHERE t.%I = $1', c.follow_up_target_column, c.follow_up_target_table, v_pk) INTO v_old USING c.follow_up_target_id;
        EXECUTE format('UPDATE %1$I t SET %2$I = r.%2$I FROM jsonb_populate_record(NULL::%1$I, $1) r WHERE t.%3$I = $2', c.follow_up_target_table, c.follow_up_target_column, v_pk)
          USING jsonb_build_object(c.follow_up_target_column, v_val), c.follow_up_target_id;
        INSERT INTO value_sources_immo (target_table, target_id, target_column, source_code, value_text, previous_value_text, accepted_by, accepted_at, valid_from)
        VALUES (c.follow_up_target_table, c.follow_up_target_id, c.follow_up_target_column, 'manual', v_val #>> '{}', v_old, immo_current_employee(), now(), CURRENT_DATE)
        ON CONFLICT DO NOTHING;
        v_state := 'applied';
        v_res := jsonb_build_object('table', c.follow_up_target_table, 'id', c.follow_up_target_id, 'column', c.follow_up_target_column);
    ELSIF c.follow_up_kind_code = 'create_record' THEN
        IF c.follow_up_target_table IS NULL OR to_regclass(c.follow_up_target_table) IS NULL OR jsonb_typeof(c.follow_up_payload) <> 'object' THEN
            PERFORM immo_raise('target_missing', 'Die Folgeaktion beschreibt keine Zieltabelle mit Werten', jsonb_build_object('table', c.follow_up_target_table));
        END IF;
        v_vals := '{}'::jsonb;
        FOR v_k IN SELECT jsonb_object_keys(c.follow_up_payload) LOOP
            IF NOT immo_extraction_target_allowed(c.follow_up_target_table, v_k) THEN
                PERFORM immo_raise('target_missing', 'Zielspalte nicht vereinbart oder nicht vorhanden', jsonb_build_object('table', c.follow_up_target_table, 'column', v_k));
            END IF;
            v_vals := v_vals || jsonb_build_object(v_k, CASE WHEN c.follow_up_payload ->> v_k = '$answer' THEN v_val ELSE c.follow_up_payload -> v_k END);
        END LOOP;
        v_pk := immo_entity_pk(c.follow_up_target_table);
        EXECUTE format('INSERT INTO %1$I (%2$s) SELECT %2$s FROM jsonb_populate_record(NULL::%1$I, $1) RETURNING %3$I', c.follow_up_target_table,
                       (SELECT string_agg(quote_ident(k), ', ') FROM jsonb_object_keys(v_vals) k), v_pk) INTO v_tid USING v_vals;
        v_state := 'applied';
        v_res := jsonb_build_object('table', c.follow_up_target_table, 'id', v_tid);
    ELSIF c.follow_up_kind_code = 'create_deadline' THEN
        v_payload := COALESCE(c.follow_up_payload, '{}'::jsonb) || jsonb_build_object('entity_type', COALESCE(c.entity_type, 'clarification'), 'entity_id', COALESCE(c.entity_id, c.id));
        IF c.answer_type_code = 'date' THEN v_payload := v_payload || jsonb_build_object('due_on', v_val #>> '{}'); END IF;
        v_dl := immo_deadline_create(v_payload);
        v_state := 'applied';
        v_res := jsonb_build_object('deadline_id', v_dl);
    ELSIF c.follow_up_kind_code = 'run_function' THEN
        v_fn := c.follow_up_payload ->> 'function';
        IF v_fn IS NULL OR NOT EXISTS (SELECT 1 FROM api_functions_immo a WHERE a.function_name = v_fn AND a.active) OR to_regprocedure(v_fn || '(jsonb)') IS NULL THEN
            PERFORM immo_raise('function_unknown', 'Die Folgeaktion nennt keine freigegebene Funktion', jsonb_build_object('function', v_fn));
        END IF;
        EXECUTE format('SELECT %I($1)', v_fn) INTO v_res USING COALESCE(c.follow_up_payload -> 'payload', '{}'::jsonb) || jsonb_build_object('answer', v_val, 'clarification_id', c.id);
        v_state := 'applied';
    ELSIF c.follow_up_kind_code IN ('open_form', 'attach_document') THEN
        IF c.follow_up_kind_code = 'attach_document' AND c.answer_type_code = 'document_upload' THEN
            PERFORM immo_document_link((v_val #>> '{}')::integer, 'clarification', c.id, 'attachment');
            v_state := 'applied';
        ELSE
            v_state := 'proposed';
        END IF;
    END IF;
    UPDATE clarifications_immo SET follow_up_state_code = v_state, status_code = CASE WHEN v_state = 'applied' THEN 'applied' ELSE 'answered' END,
           applied_at = CASE WHEN v_state = 'applied' THEN now() END, applied_by = CASE WHEN v_state = 'applied' THEN immo_current_employee() END WHERE id = p_id;
    PERFORM immo_process_signal('clarification.answered', 'clarification', p_id, jsonb_build_object('topic_code', c.topic_code));
    RETURN immo_ok(jsonb_build_object('clarification_id', p_id, 'status_code', CASE WHEN v_state = 'applied' THEN 'applied' ELSE 'answered' END, 'follow_up_state_code', v_state, 'result', v_res));
END
$$;

-- Zurückstellen: blendet die Erinnerung bis zum Datum aus (die Sperre des Festschreibens bleibt)
CREATE OR REPLACE FUNCTION immo_clarification_snooze(p_id bigint, p_until date) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE
    c clarifications_immo%ROWTYPE;
BEGIN
    SELECT * INTO c FROM clarifications_immo WHERE id = p_id FOR UPDATE;
    IF NOT FOUND THEN PERFORM immo_raise('not_found', 'Klärungspunkt nicht gefunden', jsonb_build_object('clarification_id', p_id)); END IF;
    IF NOT EXISTS (SELECT 1 FROM clarification_statuses_immo s WHERE s.code = c.status_code AND s.is_open) THEN PERFORM immo_raise('not_open', 'Der Klärungspunkt ist nicht mehr offen'); END IF;
    IF p_until IS NULL OR p_until <= CURRENT_DATE THEN PERFORM immo_raise('param', 'Das Datum der Zurückstellung muss in der Zukunft liegen', jsonb_build_object('field', 'until')); END IF;
    UPDATE clarifications_immo SET status_code = 'snoozed', snoozed_until = p_until WHERE id = p_id;
    RETURN immo_ok(jsonb_build_object('clarification_id', p_id, 'snoozed_until', p_until));
END
$$;

CREATE OR REPLACE FUNCTION immo_clarification_dismiss(p_id bigint, p_reason text) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE
    c clarifications_immo%ROWTYPE;
BEGIN
    SELECT * INTO c FROM clarifications_immo WHERE id = p_id FOR UPDATE;
    IF NOT FOUND THEN PERFORM immo_raise('not_found', 'Klärungspunkt nicht gefunden', jsonb_build_object('clarification_id', p_id)); END IF;
    IF NOT EXISTS (SELECT 1 FROM clarification_statuses_immo s WHERE s.code = c.status_code AND s.is_open) THEN PERFORM immo_raise('not_open', 'Der Klärungspunkt ist nicht mehr offen'); END IF;
    IF p_reason IS NULL OR length(btrim(p_reason)) < COALESCE(immo_setting_num('compliance_reason_min_length'), 10) THEN
        PERFORM immo_raise('reason_required', 'Das Verwerfen verlangt eine Begründung', jsonb_build_object('min_length', COALESCE(immo_setting_num('compliance_reason_min_length'), 10)));
    END IF;
    UPDATE clarifications_immo SET status_code = 'dismissed', answer_text = p_reason, answered_by = immo_current_employee(), answered_at = now() WHERE id = p_id;
    RETURN immo_ok(jsonb_build_object('clarification_id', p_id, 'status_code', 'dismissed'));
END
$$;

-- Liste fürs Dashboard: offene und fällig zurückgestellte zuerst die sperrenden. Filter: owner_id, entity_type, entity_id, topic_code, status (Liste), blocking_only, include_snoozed, limit
CREATE OR REPLACE FUNCTION immo_clarifications_list(p_filter jsonb DEFAULT '{}'::jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
DECLARE
    v_owner integer := immo_pj_int(p_filter, 'owner_id');
    v_et text := immo_pj_text(p_filter, 'entity_type');
    v_ei bigint := immo_pj_bigint(p_filter, 'entity_id');
    v_topic text := immo_pj_text(p_filter, 'topic_code');
    v_status text[] := immo_pj_texts(p_filter, 'status');
    v_block boolean := immo_pj_bool(p_filter, 'blocking_only', false);
    v_snz boolean := immo_pj_bool(p_filter, 'include_snoozed', false);
    v_limit integer := GREATEST(LEAST(COALESCE(immo_pj_int(p_filter, 'limit'), 200), 1000), 1);
    v_emp integer := immo_current_employee();
    v_rows jsonb;
BEGIN
    SELECT COALESCE(jsonb_agg(to_jsonb(x) - 'weight' ORDER BY x.blocks_finalize DESC, x.weight DESC, x.due_on NULLS LAST, x.id), '[]'::jsonb) INTO v_rows FROM (
        SELECT c.id, c.entity_type, c.entity_id, immo_p9e_clar_owner(c.entity_type, c.entity_id, c.owner_id) AS owner_id, c.topic_code, immo_fmt_text(c.question) AS question, c.question_key, c.question_params, immo_fmt_text(c.explanation) AS explanation, immo_fmt_text(c.assumption_text) AS assumption_text, c.origin_code, c.answer_type_code, c.choices,
               c.suggested_answer, c.priority_code, c.due_on, c.blocks_finalize, c.status_code, c.snoozed_until, c.follow_up_kind_code, c.created_at, COALESCE(p.weight, 0) AS weight
          FROM clarifications_immo c LEFT JOIN priority_levels_immo p ON p.code = c.priority_code
         WHERE (CASE WHEN cardinality(v_status) > 0 THEN c.status_code = ANY (v_status)
                     ELSE c.status_code = 'open' OR (c.status_code = 'snoozed' AND (v_snz OR c.snoozed_until <= CURRENT_DATE)) END)
           AND (v_owner IS NULL OR immo_p9e_clar_owner(c.entity_type, c.entity_id, c.owner_id) = v_owner) AND (v_et IS NULL OR c.entity_type = v_et) AND (v_ei IS NULL OR c.entity_id = v_ei)
           AND (v_topic IS NULL OR c.topic_code = v_topic) AND (NOT v_block OR c.blocks_finalize)
           AND (v_emp IS NULL OR immo_p9e_clar_owner(c.entity_type, c.entity_id, c.owner_id) IS NULL OR immo_owner_visible(immo_p9e_clar_owner(c.entity_type, c.entity_id, c.owner_id), v_emp))
         LIMIT v_limit) x;
    -- total/blocking_total zählen ohne Begrenzung nach derselben Quelle wie die Zähler (immo_p9e_clar_count)
    RETURN immo_ok(jsonb_build_object('clarifications', v_rows, 'blocking', (SELECT count(*) FROM jsonb_array_elements(v_rows) r WHERE (r ->> 'blocks_finalize')::boolean),
        'total', immo_p9e_clar_count(v_owner, false), 'blocking_total', immo_p9e_clar_count(v_owner, true)));
END
$$;

-- ---------------------------------------------------------------------------------------------------------------------------------------
-- Notizen
-- ---------------------------------------------------------------------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION immo_note_add(p_entity_type text, p_entity_id bigint, p_kind text, p_body text, p_opts jsonb DEFAULT NULL) RETURNS bigint LANGUAGE plpgsql AS $$
DECLARE
    v_id bigint;
    v_kind text := COALESCE(NULLIF(btrim(p_kind), ''), 'info');
    v_vis text := COALESCE(immo_pj_text(p_opts, 'visibility_code'), 'internal');
BEGIN
    IF p_body IS NULL OR btrim(p_body) = '' THEN PERFORM immo_raise('param', 'Der Text der Notiz fehlt', jsonb_build_object('field', 'body')); END IF;
    IF NOT EXISTS (SELECT 1 FROM entity_types_immo e WHERE e.code = p_entity_type AND e.allow_notes) THEN
        PERFORM immo_raise('notes_not_allowed', 'An diesen Entitätstyp lassen sich keine Notizen hängen', jsonb_build_object('entity_type', p_entity_type));
    END IF;
    IF NOT EXISTS (SELECT 1 FROM note_kinds_immo WHERE code = v_kind) THEN PERFORM immo_raise('param', 'Unbekannte Notizart', jsonb_build_object('kind', v_kind)); END IF;
    IF NOT EXISTS (SELECT 1 FROM visibility_levels_immo WHERE code = v_vis) THEN PERFORM immo_raise('param', 'Unbekannte Sichtbarkeit', jsonb_build_object('visibility_code', v_vis)); END IF;
    INSERT INTO notes_immo (entity_type, entity_id, kind_code, title, body, noted_on, is_pinned, visibility_code, author_id, created_by)
    VALUES (p_entity_type, p_entity_id, v_kind, immo_pj_text(p_opts, 'title'), p_body, COALESCE(immo_pj_date(p_opts, 'noted_on'), CURRENT_DATE), immo_pj_bool(p_opts, 'is_pinned', false), v_vis,
            immo_current_employee(), immo_current_employee())
    RETURNING id INTO v_id;
    RETURN v_id;
END
$$;

CREATE OR REPLACE FUNCTION immo_note_update(p_id bigint, p_body text, p_opts jsonb DEFAULT NULL) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE
    n notes_immo%ROWTYPE;
BEGIN
    SELECT * INTO n FROM notes_immo WHERE id = p_id;
    IF NOT FOUND THEN PERFORM immo_raise('not_found', 'Notiz nicht gefunden', jsonb_build_object('note_id', p_id)); END IF;
    IF n.author_id IS NOT NULL AND immo_current_employee() IS NOT NULL AND n.author_id <> immo_current_employee() THEN
        PERFORM immo_raise('forbidden', 'Nur der Verfasser ändert eine Notiz');
    END IF;
    IF p_body IS NULL OR btrim(p_body) = '' THEN PERFORM immo_raise('param', 'Der Text der Notiz fehlt', jsonb_build_object('field', 'body')); END IF;
    UPDATE notes_immo SET body = p_body, title = COALESCE(immo_pj_text(p_opts, 'title'), title), is_pinned = COALESCE(CASE WHEN p_opts -> 'is_pinned' IS NOT NULL THEN immo_pj_bool(p_opts, 'is_pinned') END, is_pinned) WHERE id = p_id;
    RETURN immo_ok(jsonb_build_object('note_id', p_id));
END
$$;

-- Notizen einer Sache, angeheftete zuerst, dann neueste; persönliche Notizen (author_only) nur für den Verfasser
CREATE OR REPLACE FUNCTION immo_note_list(p_entity_type text, p_entity_id bigint, p_filter jsonb DEFAULT '{}'::jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
DECLARE
    v_emp integer := immo_current_employee();
    v_kind text := immo_pj_text(p_filter, 'kind');
    v_q text := immo_pj_text(p_filter, 'query');
BEGIN
    RETURN immo_ok(jsonb_build_object('notes', COALESCE((
        SELECT jsonb_agg(jsonb_build_object('id', n.id, 'kind_code', n.kind_code, 'title', n.title, 'body', n.body, 'noted_on', n.noted_on, 'is_pinned', n.is_pinned,
                         'visibility_code', n.visibility_code, 'author_id', n.author_id, 'created_at', n.created_at) ORDER BY n.is_pinned DESC, n.noted_on DESC, n.id DESC)
          FROM notes_immo n WHERE n.entity_type = p_entity_type AND n.entity_id = p_entity_id AND (n.visibility_code <> 'author_only' OR n.author_id IS NOT DISTINCT FROM v_emp)
           AND (v_kind IS NULL OR n.kind_code = v_kind) AND (v_q IS NULL OR n.body_tsv @@ websearch_to_tsquery('german', v_q))), '[]'::jsonb)));
END
$$;

-- ---------------------------------------------------------------------------------------------------------------------------------------
-- Fristen
-- ---------------------------------------------------------------------------------------------------------------------------------------

-- Frist anlegen. Vorlauf, Rechtsgrundlage, gesetzliche Frist und Priorität kommen aus dem Fristtyp; remind_on = due_on - lead_days.
CREATE OR REPLACE FUNCTION immo_deadline_create(p_payload jsonb) RETURNS bigint LANGUAGE plpgsql AS $$
DECLARE
    v_type text := COALESCE(immo_pj_text(p_payload, 'deadline_type_code'), 'follow_up');
    t deadline_types_immo%ROWTYPE;
    v_due date := immo_pj_date(p_payload, 'due_on');
    v_et text := immo_pj_text(p_payload, 'entity_type');
    v_ei bigint := immo_pj_bigint(p_payload, 'entity_id');
    v_lead integer;
    v_rep text := COALESCE(immo_pj_text(p_payload, 'repeat_rule_code'), 'none');
    v_id bigint;
    v_owner integer := immo_pj_int(p_payload, 'owner_id');
BEGIN
    SELECT * INTO t FROM deadline_types_immo WHERE code = v_type AND active;
    IF NOT FOUND THEN PERFORM immo_raise('param', 'Unbekannte Fristart', jsonb_build_object('deadline_type_code', v_type)); END IF;
    IF v_due IS NULL THEN PERFORM immo_raise('param', 'Das Fälligkeitsdatum fehlt', jsonb_build_object('field', 'due_on')); END IF;
    v_et := COALESCE(v_et, t.default_entity_type);
    IF v_et IS NULL OR v_ei IS NULL THEN PERFORM immo_raise('param', 'Die Sache der Frist (entity_type, entity_id) fehlt', jsonb_build_object('field', 'entity_id')); END IF;
    IF NOT EXISTS (SELECT 1 FROM entity_types_immo e WHERE e.code = v_et AND e.allow_deadlines) THEN
        PERFORM immo_raise('deadlines_not_allowed', 'An diesen Entitätstyp lassen sich keine Fristen hängen', jsonb_build_object('entity_type', v_et));
    END IF;
    IF NOT EXISTS (SELECT 1 FROM repeat_rules_immo WHERE code = v_rep) THEN PERFORM immo_raise('param', 'Unbekannte Wiederholungsregel', jsonb_build_object('repeat_rule_code', v_rep)); END IF;
    IF v_rep = 'custom_months' AND COALESCE(immo_pj_int(p_payload, 'repeat_interval'), 0) < 1 THEN PERFORM immo_raise('param', 'Für freie Wiederholung fehlt repeat_interval (Monate)', jsonb_build_object('field', 'repeat_interval')); END IF;
    v_lead := COALESCE(immo_pj_int(p_payload, 'lead_days'), t.default_lead_days, immo_setting_num('deadline_lead_days_default')::integer, 0);
    IF v_owner IS NULL THEN v_owner := (immo_entity_scope(v_et, v_ei) ->> 'owner_id')::integer; END IF;
    INSERT INTO deadlines_immo (entity_type, entity_id, owner_id, deadline_type_code, title, description, due_on, earliest_on, latest_on, lead_days, remind_on, repeat_rule_code, repeat_interval, repeat_until,
            status_code, priority_code, amount, legal_basis, is_legal_deadline, source_code, recommendation_id, assigned_employee_id, process_id, process_step_instance_id, note, created_by)
    VALUES (v_et, v_ei, v_owner, v_type, COALESCE(immo_pj_text(p_payload, 'title'), t.name), immo_pj_text(p_payload, 'description'), v_due, immo_pj_date(p_payload, 'earliest_on'), immo_pj_date(p_payload, 'latest_on'),
            v_lead, v_due - v_lead, v_rep, immo_pj_int(p_payload, 'repeat_interval'), immo_pj_date(p_payload, 'repeat_until'), 'open',
            COALESCE(immo_pj_text(p_payload, 'priority_code'), t.default_priority_code, 'normal'), NULLIF(immo_parse_number(p_payload ->> 'amount'), NULL),
            COALESCE(immo_pj_text(p_payload, 'legal_basis'), t.legal_basis), COALESCE(CASE WHEN p_payload -> 'is_legal_deadline' IS NOT NULL THEN immo_pj_bool(p_payload, 'is_legal_deadline') END, t.is_legal_deadline, false),
            COALESCE(immo_pj_text(p_payload, 'source_code'), 'manual'), immo_pj_int(p_payload, 'recommendation_id'), immo_pj_int(p_payload, 'assigned_employee_id'), immo_pj_bigint(p_payload, 'process_id'),
            immo_pj_bigint(p_payload, 'process_step_instance_id'), immo_pj_text(p_payload, 'note'), immo_current_employee())
    RETURNING id INTO v_id;
    RETURN v_id;
END
$$;

-- Frist aus einer Fristregel (Daten, §§ 187 ff. BGB und § 193 BGB über immo_deadline_compute): Fälligkeit = Regel(Ankerdatum)
CREATE OR REPLACE FUNCTION immo_deadline_create_from_rule(p_payload jsonb) RETURNS bigint LANGUAGE plpgsql AS $$
DECLARE
    v_rule text := immo_pj_text(p_payload, 'deadline_rule_code');
    v_anchor date := immo_pj_date(p_payload, 'anchor_on');
    v_due date;
    v_region text := COALESCE(immo_pj_text(p_payload, 'region_code'), immo_setting('default_region_code'));
BEGIN
    IF v_rule IS NULL OR v_anchor IS NULL THEN PERFORM immo_raise('param', 'Fristregel (deadline_rule_code) und Ankerdatum (anchor_on) sind nötig'); END IF;
    v_due := immo_deadline_compute(v_anchor, v_rule, NULLIF(v_region, ''));
    RETURN immo_deadline_create(p_payload || jsonb_build_object('due_on', v_due::text, 'source_code', COALESCE(immo_pj_text(p_payload, 'source_code'), 'calculation')));
END
$$;

-- Frist erledigen; bei Wiederholungsregel entsteht die nächste Frist; Kalendertermin der Frist wird mit erledigt (soweit im ERP vorhanden)
CREATE OR REPLACE FUNCTION immo_deadline_done(p_id bigint, p_note text DEFAULT NULL) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE
    dl deadlines_immo%ROWTYPE;
    v_months integer;
    v_next date;
    v_next_id bigint;
    v_anchor date;
    v_steps integer;
BEGIN
    SELECT * INTO dl FROM deadlines_immo WHERE id = p_id FOR UPDATE;
    IF NOT FOUND THEN PERFORM immo_raise('not_found', 'Frist nicht gefunden', jsonb_build_object('deadline_id', p_id)); END IF;
    IF dl.status_code <> 'open' THEN PERFORM immo_raise('not_open', 'Die Frist ist nicht mehr offen', jsonb_build_object('deadline_id', p_id, 'status_code', dl.status_code)); END IF;
    UPDATE deadlines_immo SET status_code = 'done', done_on = CURRENT_DATE, done_by = immo_current_employee(), done_note = p_note WHERE id = p_id;
    IF dl.repeat_rule_code IS NOT NULL AND dl.repeat_rule_code <> 'none' THEN
        SELECT CASE WHEN r.code = 'custom_months' THEN dl.repeat_interval ELSE r.months END INTO v_months FROM repeat_rules_immo r WHERE r.code = dl.repeat_rule_code;
        IF v_months IS NOT NULL THEN
            -- Ursprungsanker: jede Wiederholung wird vom ersten Fälligkeitstag aus gerechnet (31.01. -> 28.02. -> 31.03., nicht 28.03.)
            v_anchor := COALESCE(dl.repeat_anchor_on, dl.due_on);
            v_steps := GREATEST(((EXTRACT(year FROM dl.due_on) - EXTRACT(year FROM v_anchor)) * 12 + EXTRACT(month FROM dl.due_on) - EXTRACT(month FROM v_anchor))::integer, 0) + v_months;
            v_next := (v_anchor + make_interval(months => v_steps))::date;
            IF dl.repeat_until IS NULL OR v_next <= dl.repeat_until THEN
                INSERT INTO deadlines_immo (entity_type, entity_id, owner_id, deadline_type_code, title, description, due_on, earliest_on, latest_on, lead_days, remind_on, repeat_rule_code, repeat_interval,
                        repeat_until, repeat_anchor_on, status_code, priority_code, amount, legal_basis, is_legal_deadline, source_code, assigned_employee_id, note, created_by)
                VALUES (dl.entity_type, dl.entity_id, dl.owner_id, dl.deadline_type_code, dl.title, dl.description, v_next, NULL, NULL, dl.lead_days, v_next - COALESCE(dl.lead_days, 0), dl.repeat_rule_code,
                        dl.repeat_interval, dl.repeat_until, v_anchor, 'open', dl.priority_code, dl.amount, dl.legal_basis, dl.is_legal_deadline, dl.source_code, dl.assigned_employee_id, dl.note, immo_current_employee())
                RETURNING id INTO v_next_id;
            END IF;
        END IF;
    END IF;
    IF dl.calendar_event_id IS NOT NULL AND to_regclass('calendar_events') IS NOT NULL THEN
        UPDATE calendar_events SET title = CASE WHEN title LIKE '[erledigt] %' THEN title ELSE '[erledigt] ' || title END WHERE id = dl.calendar_event_id;
    END IF;
    RETURN immo_ok(jsonb_build_object('deadline_id', p_id, 'next_deadline_id', v_next_id));
END
$$;

-- Aufgabe aus einer Frist: Kalendereintrag im ERP (ganztägig am Fälligkeitstag), keine Pfade; ohne ERP-Kalender bleibt calendar_event_id leer
CREATE OR REPLACE FUNCTION immo_deadline_create_task(p_id bigint, p_employee_id integer DEFAULT NULL) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE
    dl deadlines_immo%ROWTYPE;
    v_emp integer := COALESCE(p_employee_id, dl.assigned_employee_id, immo_current_employee());
    v_ev integer;
BEGIN
    SELECT * INTO dl FROM deadlines_immo WHERE id = p_id FOR UPDATE;
    IF NOT FOUND THEN PERFORM immo_raise('not_found', 'Frist nicht gefunden', jsonb_build_object('deadline_id', p_id)); END IF;
    v_emp := COALESCE(p_employee_id, dl.assigned_employee_id, immo_current_employee());
    IF dl.calendar_event_id IS NOT NULL THEN RETURN immo_ok(jsonb_build_object('deadline_id', p_id, 'calendar_event_id', dl.calendar_event_id, 'created', false)); END IF;
    IF to_regclass('calendar_events') IS NULL OR v_emp IS NULL THEN
        RETURN immo_ok(jsonb_build_object('deadline_id', p_id, 'calendar_event_id', NULL, 'created', false, 'reason', CASE WHEN v_emp IS NULL THEN 'no_employee' ELSE 'no_calendar' END));
    END IF;
    INSERT INTO calendar_events (title, description, dtstart, dtend, "allDay", uid) VALUES (left(dl.title, 200), COALESCE(dl.description, dl.legal_basis), dl.due_on::timestamp, dl.due_on::timestamp, true, v_emp)
    RETURNING id INTO v_ev;
    UPDATE deadlines_immo SET calendar_event_id = v_ev, assigned_employee_id = COALESCE(assigned_employee_id, v_emp) WHERE id = p_id;
    RETURN immo_ok(jsonb_build_object('deadline_id', p_id, 'calendar_event_id', v_ev, 'created', true));
END
$$;

-- ---------------------------------------------------------------------------------------------------------------------------------------
-- Erinnerungen: eigene Quellen
-- ---------------------------------------------------------------------------------------------------------------------------------------

-- Zustand aus dem Abstand zum Fälligkeitstag nach dem Katalog reminder_horizons_immo: overdue, due, upcoming (bald und später)
CREATE OR REPLACE FUNCTION immo_reminder_state(p_due date, p_as_of date) RETURNS text LANGUAGE sql STABLE AS $$
    SELECT CASE WHEN p_due IS NULL THEN 'due'
                ELSE COALESCE((SELECT CASE h.code WHEN 'overdue' THEN 'overdue' WHEN 'due' THEN 'due' ELSE 'upcoming' END FROM reminder_horizons_immo h
                                WHERE h.active AND (p_due - p_as_of) >= COALESCE(h.days_from, -1000000) AND (p_due - p_as_of) <= COALESCE(h.days_to, 1000000) ORDER BY h.sort LIMIT 1),
                              CASE WHEN p_due < p_as_of THEN 'overdue' ELSE 'upcoming' END) END
$$;

CREATE OR REPLACE FUNCTION immo_due_deadlines_table(p_as_of date, p_filter jsonb DEFAULT '{}'::jsonb) RETURNS jsonb LANGUAGE sql STABLE AS $$
    SELECT COALESCE(jsonb_agg(jsonb_build_object('entity_type', 'deadline', 'entity_id', d.id, 'due_on', d.due_on, 'priority', d.priority_code, 'amount', d.amount, 'text_key', 'immo.reminder.deadline',
               'title', d.title, 'owner_id', d.owner_id, 'reminder_type', COALESCE(d.deadline_type_code, 'follow_up'),
               'params', jsonb_build_object('title', d.title, 'legal_basis', d.legal_basis, 'is_legal_deadline', d.is_legal_deadline, 'on_entity_type', d.entity_type, 'on_entity_id', d.entity_id),
               'action', jsonb_build_object('route', 'immo-deadline', 'entity_type', d.entity_type, 'entity_id', d.entity_id))), '[]'::jsonb)
      FROM deadlines_immo d
     WHERE d.status_code = 'open' AND (COALESCE(d.remind_on, d.due_on) <= p_as_of OR d.due_on <= p_as_of + COALESCE(immo_pj_int(p_filter, 'horizon_days'), 0))
$$;

CREATE OR REPLACE FUNCTION immo_due_recommendations_open(p_as_of date, p_filter jsonb DEFAULT '{}'::jsonb) RETURNS jsonb LANGUAGE sql STABLE AS $$
    SELECT COALESCE(jsonb_agg(jsonb_build_object('entity_type', 'recommendation', 'entity_id', r.id, 'due_on', COALESCE(r.due_on, r.earliest_on, r.created_at::date), 'priority', r.priority_code,
               'amount', COALESCE(r.saving_per_year, r.amount), 'text_key', COALESCE(r.text_key, 'immo.reminder.recommendation'), 'title', r.title, 'owner_id', r.owner_id,
               'params', COALESCE(r.text_params, '{}'::jsonb), 'action', jsonb_build_object('route', 'immo-recommendation', 'entity_type', r.entity_type, 'entity_id', r.entity_id))), '[]'::jsonb)
      FROM recommendations_immo r
     WHERE r.status_code = 'open' AND (r.snoozed_until IS NULL OR r.snoozed_until <= p_as_of) AND COALESCE(r.earliest_on, r.due_on, p_as_of) <= p_as_of + COALESCE(immo_pj_int(p_filter, 'horizon_days'), 90)
$$;

CREATE OR REPLACE FUNCTION immo_due_clarifications_open(p_as_of date, p_filter jsonb DEFAULT '{}'::jsonb) RETURNS jsonb LANGUAGE sql STABLE AS $$
    SELECT COALESCE(jsonb_agg(jsonb_build_object('entity_type', 'clarification', 'entity_id', c.id, 'due_on', COALESCE(c.due_on, c.created_at::date), 'priority', CASE WHEN c.blocks_finalize THEN 'high' ELSE c.priority_code END,
               'text_key', COALESCE(c.question_key, 'immo.reminder.clarification'), 'title', c.question, 'owner_id', c.owner_id, 'params', jsonb_build_object('blocks_finalize', c.blocks_finalize, 'topic_code', c.topic_code),
               'action', jsonb_build_object('route', 'immo-clarification', 'entity_type', 'clarification', 'entity_id', c.id))), '[]'::jsonb)
      FROM clarifications_immo c WHERE c.status_code = 'open' OR (c.status_code = 'snoozed' AND c.snoozed_until <= p_as_of)
$$;

-- Versendet mit Frist, aber ohne Nachweis des Zugangs (A13): ohne legal_receipt_at gilt die Frist als nicht gewahrt
CREATE OR REPLACE FUNCTION immo_due_dispatch_proof(p_as_of date, p_filter jsonb DEFAULT '{}'::jsonb) RETURNS jsonb LANGUAGE sql STABLE AS $$
    SELECT COALESCE(jsonb_agg(jsonb_build_object('entity_type', 'dispatch', 'entity_id', d.id, 'due_on', d.deadline_date, 'priority', 'high', 'text_key', 'immo.reminder.dispatch_proof_missing',
               'title', COALESCE(d.subject, 'Versand'), 'owner_id', d.owner_id, 'params', jsonb_build_object('channel_code', d.channel_code, 'sent_at', d.sent_at),
               'action', jsonb_build_object('route', 'immo-dispatch', 'entity_type', 'dispatch', 'entity_id', d.id))), '[]'::jsonb)
      FROM dispatches_immo d WHERE d.deadline_date IS NOT NULL AND d.status_code IN ('sent', 'delivered') AND d.legal_receipt_at IS NULL
$$;

-- Aufbewahrungsfrist endet: Dokumente, deren retention_until in den Vorlauf fällt (Löschung nur nach Prüfung)
CREATE OR REPLACE FUNCTION immo_due_retention_end(p_as_of date, p_filter jsonb DEFAULT '{}'::jsonb) RETURNS jsonb LANGUAGE sql STABLE AS $$
    SELECT COALESCE(jsonb_agg(jsonb_build_object('entity_type', 'document', 'entity_id', d.id, 'due_on', d.retention_until, 'priority', 'low', 'text_key', 'immo.reminder.retention_end',
               'title', d.title, 'owner_id', d.owner_id, 'params', jsonb_build_object('document_type_code', d.document_type_code, 'legal_hold', d.legal_hold),
               'action', jsonb_build_object('route', 'immo-document', 'entity_type', 'document', 'entity_id', d.id))), '[]'::jsonb)
      FROM documents_immo d
     WHERE d.deleted_at IS NULL AND d.retention_until IS NOT NULL AND NOT d.legal_hold AND d.retention_until <= p_as_of + COALESCE(immo_pj_int(p_filter, 'horizon_days'), 30)
$$;

-- Sammelstelle: alle Quellen der Fachpakete spät gebunden zusammenführen. Fehlt die Funktion einer Quelle (Paket nicht ausgeliefert) oder wirft sie einen Fehler,
-- wird die Quelle übersprungen und unter skipped gemeldet, nie als Fehler der Sammelstelle.
-- Filter: owner_id, entity_type, entity_id, types (Liste), horizon_days, employee_id, include_snoozed.
CREATE OR REPLACE FUNCTION immo_reminders_collect(p_as_of date DEFAULT CURRENT_DATE, p_filter jsonb DEFAULT '{}'::jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
DECLARE
    v_asof date := COALESCE(p_as_of, CURRENT_DATE);
    v_f jsonb := COALESCE(p_filter, '{}'::jsonb);
    s record;
    v_fn text;
    v_raw jsonb;
    e jsonb;
    x jsonb;
    v_items jsonb := '[]'::jsonb;
    v_skipped jsonb := '[]'::jsonb;
    v_types text[] := immo_pj_texts(v_f, 'types');
    v_emp integer := COALESCE(immo_pj_int(v_f, 'employee_id'), immo_current_employee());
    v_owner integer := immo_pj_int(v_f, 'owner_id');
    v_et text := immo_pj_text(v_f, 'entity_type');
    v_ei bigint := immo_pj_bigint(v_f, 'entity_id');
    v_snz boolean := immo_pj_bool(v_f, 'include_snoozed', false);
    v_due date;
    v_key text;
    v_type text;
    v_state text;
    d record;
    v_rows jsonb := '[]'::jsonb;
BEGIN
    FOR s IN SELECT * FROM reminder_sources_immo WHERE enabled AND active ORDER BY sort, code LOOP
        IF cardinality(v_types) > 0 AND NOT (s.code = ANY (v_types)) THEN CONTINUE; END IF;
        v_fn := COALESCE(s.function_name, 'immo_due_' || s.code);
        IF v_fn !~ '^immo_[a-z0-9_]+$' OR to_regprocedure(v_fn || '(date,jsonb)') IS NULL THEN
            v_skipped := v_skipped || jsonb_build_array(jsonb_build_object('source', s.code, 'function', v_fn, 'reason', 'function_missing'));
            CONTINUE;
        END IF;
        BEGIN
            EXECUTE format('SELECT COALESCE(jsonb_agg(to_jsonb(t)), ''[]''::jsonb) FROM %I($1, $2) t', v_fn) INTO v_raw USING v_asof, v_f;
        EXCEPTION WHEN OTHERS THEN
            v_skipped := v_skipped || jsonb_build_array(jsonb_build_object('source', s.code, 'function', v_fn, 'reason', 'error', 'message', SQLERRM));
            CONTINUE;
        END;
        FOR e IN SELECT value FROM jsonb_array_elements(v_raw) LOOP
            FOR x IN SELECT value FROM jsonb_array_elements(CASE WHEN jsonb_typeof(e) = 'array' THEN e ELSE jsonb_build_array(e) END) LOOP
                IF jsonb_typeof(x) <> 'object' THEN CONTINUE; END IF;
                v_due := CASE WHEN x ->> 'due_on' ~ '^[0-9]{4}-[0-9]{2}-[0-9]{2}$' THEN (x ->> 'due_on')::date END;
                v_type := COALESCE(NULLIF(x ->> 'reminder_type', ''), s.code);
                v_key := COALESCE(NULLIF(x ->> 'reminder_key', ''), s.code || ':' || COALESCE(x ->> 'entity_type', s.entity_type_code, '') || ':' || COALESCE(x ->> 'entity_id', '') || ':' || COALESCE(v_due::text, ''));
                v_items := v_items || jsonb_build_array(jsonb_build_object('reminder_key', v_key, 'reminder_type', v_type, 'source', s.code,
                        'entity_type', COALESCE(x ->> 'entity_type', s.entity_type_code), 'entity_id', (x ->> 'entity_id')::bigint, 'due_on', v_due,
                        'priority', COALESCE(NULLIF(x ->> 'priority', ''), s.default_priority_code, 'normal'), 'amount', (x ->> 'amount')::numeric,
                        'text_key', COALESCE(x ->> 'text_key', 'immo.reminder.' || s.code), 'title', COALESCE(x ->> 'title', s.name), 'params', COALESCE(x -> 'params', '{}'::jsonb),
                        'action', x -> 'action', 'owner_id', (x ->> 'owner_id')::integer,
                        'date_unknown', COALESCE((x ->> 'date_unknown')::boolean, false) AND v_due IS NULL,
                        'due_text', immo_fmt_date(v_due), 'is_deadline', NOT immo_p9e_reminder_is_work_list(s.code)));
            END LOOP;
        END LOOP;
    END LOOP;
    -- Filter, Zurückstellungen, Zustand
    FOR e IN SELECT value FROM jsonb_array_elements(v_items) LOOP
        IF v_owner IS NOT NULL AND (e ->> 'owner_id')::integer IS DISTINCT FROM v_owner THEN CONTINUE; END IF;
        IF v_et IS NOT NULL AND (e ->> 'entity_type' IS DISTINCT FROM v_et OR (v_ei IS NOT NULL AND (e ->> 'entity_id')::bigint IS DISTINCT FROM v_ei)) THEN
            IF NOT (COALESCE(e -> 'params' ->> 'on_entity_type', '') = v_et AND (v_ei IS NULL OR (e -> 'params' ->> 'on_entity_id')::bigint = v_ei)) THEN CONTINUE; END IF;
        END IF;
        IF (e ->> 'owner_id') IS NOT NULL AND v_emp IS NOT NULL AND NOT immo_owner_visible((e ->> 'owner_id')::integer, v_emp) THEN CONTINUE; END IF;
        v_due := (e ->> 'due_on')::date;
        v_state := CASE WHEN v_due IS NULL AND COALESCE((e ->> 'date_unknown')::boolean, false) THEN 'unknown' ELSE immo_reminder_state(v_due, v_asof) END;
        SELECT dm.kind_code, dm.snoozed_until INTO d FROM reminder_dismissals_immo dm WHERE dm.reminder_key = e ->> 'reminder_key' ORDER BY dm.acted_at DESC, dm.id DESC LIMIT 1;
        IF d.kind_code IN ('done', 'dismissed', 'followup_created') THEN CONTINUE; END IF;
        IF d.kind_code = 'snoozed' AND d.snoozed_until > v_asof THEN
            IF NOT v_snz THEN CONTINUE; END IF;
            v_state := 'snoozed';
        END IF;
        v_rows := v_rows || jsonb_build_array(e || jsonb_build_object('state', v_state, 'snoozed_until', CASE WHEN v_state = 'snoozed' THEN d.snoozed_until END));
    END LOOP;
    SELECT COALESCE(jsonb_agg(r ORDER BY CASE r ->> 'state' WHEN 'overdue' THEN 1 WHEN 'due' THEN 2 WHEN 'upcoming' THEN 3 WHEN 'unknown' THEN 4 ELSE 5 END,
                              COALESCE((SELECT p.sort FROM priority_levels_immo p WHERE p.code = r ->> 'priority'), 99), (r ->> 'due_on'), (r ->> 'reminder_key')), '[]'::jsonb)
      INTO v_rows FROM jsonb_array_elements(v_rows) r;
    RETURN jsonb_build_object('items', v_rows, 'skipped', v_skipped, 'as_of', v_asof);
END
$$;

-- Tabellenform für Abfragen aus SQL
CREATE OR REPLACE FUNCTION immo_reminders(p_as_of date DEFAULT CURRENT_DATE, p_filter jsonb DEFAULT '{}'::jsonb) RETURNS TABLE (
    reminder_key text, reminder_type text, entity_type text, entity_id bigint, due_on date, state text, priority text, amount numeric, text_key text, params jsonb, action jsonb, owner_id integer, title text)
LANGUAGE sql STABLE AS $$
    SELECT r ->> 'reminder_key', r ->> 'reminder_type', r ->> 'entity_type', (r ->> 'entity_id')::bigint, (r ->> 'due_on')::date, r ->> 'state', r ->> 'priority', (r ->> 'amount')::numeric,
           r ->> 'text_key', r -> 'params', r -> 'action', (r ->> 'owner_id')::integer, r ->> 'title'
      FROM jsonb_array_elements(immo_reminders_collect(p_as_of, p_filter) -> 'items') r
$$;

-- Dashboard-Karte: alle Erinnerungen, Zahl je Zustand, übersprungene Quellen und "Heute zu tun" der Vorgangsmaschine
CREATE OR REPLACE FUNCTION immo_reminders_all(p_as_of date DEFAULT CURRENT_DATE, p_filter jsonb DEFAULT '{}'::jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
DECLARE
    v jsonb := immo_reminders_collect(p_as_of, p_filter);
    v_today jsonb := '[]'::jsonb;
    v_over integer := 0;
BEGIN
    IF to_regprocedure('immo_process_today(jsonb)') IS NOT NULL AND immo_current_employee() IS NOT NULL THEN
        BEGIN
            EXECUTE 'SELECT immo_process_today($1)' INTO v_today USING jsonb_build_object('limit', 100);
            v_over := COALESCE((v_today ->> 'overdue')::integer, 0);
            v_today := COALESCE(v_today -> 'items', '[]'::jsonb);
        EXCEPTION WHEN OTHERS THEN
            v := jsonb_set(v, '{skipped}', (v -> 'skipped') || jsonb_build_array(jsonb_build_object('source', 'process_today', 'reason', 'error', 'message', SQLERRM)));
            v_today := '[]'::jsonb;
        END;
    END IF;
    RETURN immo_ok(jsonb_build_object('reminders', v -> 'items', 'skipped', v -> 'skipped', 'today', v_today, 'today_overdue', v_over,
        'counts', immo_p9e_reminder_counts(v -> 'items', p_as_of)));
END
$$;

-- Erinnerung zurückstellen oder verwerfen (je reminder_key; der jüngste Eintrag zählt, der Verlauf bleibt)
CREATE OR REPLACE FUNCTION immo_reminder_act(p_key text, p_kind text, p_until date DEFAULT NULL, p_reason text DEFAULT NULL) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE
    v_parts text[] := string_to_array(COALESCE(p_key, ''), ':');
    v_id bigint;
BEGIN
    IF p_key IS NULL OR cardinality(v_parts) < 4 THEN PERFORM immo_raise('param', 'Ungültiger Erinnerungsschlüssel', jsonb_build_object('field', 'reminder_key')); END IF;
    IF NOT EXISTS (SELECT 1 FROM dismissal_kinds_immo WHERE code = p_kind) THEN PERFORM immo_raise('param', 'Unbekannte Art der Quittierung', jsonb_build_object('kind', p_kind)); END IF;
    IF p_kind = 'snoozed' AND (p_until IS NULL OR p_until <= CURRENT_DATE) THEN PERFORM immo_raise('param', 'Das Datum der Zurückstellung muss in der Zukunft liegen', jsonb_build_object('field', 'until')); END IF;
    INSERT INTO reminder_dismissals_immo (reminder_key, kind_code, reminder_type, entity_type, entity_id, due_on, snoozed_until, employee_id, reason)
    VALUES (p_key, p_kind, v_parts[1], NULLIF(v_parts[2], ''), CASE WHEN v_parts[3] ~ '^[0-9]+$' THEN v_parts[3]::bigint END, CASE WHEN v_parts[4] ~ '^[0-9]{4}-[0-9]{2}-[0-9]{2}$' THEN v_parts[4]::date END,
            CASE WHEN p_kind = 'snoozed' THEN p_until END, immo_current_employee(), p_reason)
    RETURNING id INTO v_id;
    RETURN immo_ok(jsonb_build_object('dismissal_id', v_id, 'reminder_key', p_key, 'kind_code', p_kind));
END
$$;

-- ---------------------------------------------------------------------------------------------------------------------------------------
-- Empfehlungen (Daten von P4: recommendation_rules_immo mit trigger_function)
-- ---------------------------------------------------------------------------------------------------------------------------------------

-- Regeln auswerten und Empfehlungen anlegen oder fortschreiben. Die Regelfunktion immo_rule_<code>(p_owner_id integer, p_scope jsonb) liefert eine jsonb-Liste mit
-- entity_type, entity_id, amount, saving_per_year, due_on, earliest_on, bucket, text_params, evidence. Fehlt die Funktion, wird die Regel übersprungen und gemeldet.
-- Dubletten: dedupe_key; eine verworfene Empfehlung bleibt verworfen, bis sich der Beleg (evidence) ändert; dann wird sie ersetzt.
CREATE OR REPLACE FUNCTION immo_recommendations_refresh(p_owner_id integer, p_scope jsonb DEFAULT '{}'::jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE
    r recommendation_rules_immo%ROWTYPE;
    v_res jsonb;
    i jsonb;
    v_key text;
    v_ev text;
    v_old recommendations_immo%ROWTYPE;
    v_new integer;
    v_created integer := 0;
    v_updated integer := 0;
    v_super integer := 0;
    v_skipped integer := 0;
    v_errors jsonb := '[]'::jsonb;
    v_missing jsonb := '[]'::jsonb;
    v_advice boolean;
    v_et text;
    v_ei bigint;
BEGIN
    FOR r IN SELECT * FROM recommendation_rules_immo WHERE active AND valid_from <= CURRENT_DATE AND (valid_to IS NULL OR valid_to >= CURRENT_DATE) ORDER BY sort, id LOOP
        IF r.trigger_function IS NULL OR r.trigger_function !~ '^immo_[a-z0-9_]+$' OR to_regprocedure(r.trigger_function || '(integer,jsonb)') IS NULL THEN
            v_skipped := v_skipped + 1;
            v_missing := v_missing || to_jsonb(r.code);
            CONTINUE;
        END IF;
        BEGIN
            EXECUTE format('SELECT to_jsonb(%I($1, $2))', r.trigger_function) INTO v_res USING p_owner_id, COALESCE(p_scope, '{}'::jsonb);
        EXCEPTION WHEN OTHERS THEN
            v_errors := v_errors || jsonb_build_array(jsonb_build_object('rule', r.code, 'error', SQLERRM));
            CONTINUE;
        END;
        IF v_res IS NULL OR jsonb_typeof(v_res) <> 'array' THEN CONTINUE; END IF;
        FOR i IN SELECT value FROM jsonb_array_elements(v_res) LOOP
            v_et := i ->> 'entity_type'; v_ei := (i ->> 'entity_id')::bigint;
            IF v_et IS NULL OR v_ei IS NULL THEN CONTINUE; END IF;
            IF r.needs_market_data AND (i -> 'evidence' ->> 'market_value') IS NULL THEN
                v_skipped := v_skipped + 1;
                PERFORM immo_clarification_create(jsonb_build_object('entity_type', v_et, 'entity_id', v_ei, 'topic_code', 'data_conflict', 'origin_code', 'system',
                        'question', 'Für die Empfehlung "' || r.name || '" fehlt ein aktueller Marktwert (' || COALESCE(r.market_param_code, 'Markt') || ')',
                        'answer_type_code', 'text', 'dedupe_key', 'recommendation_market:' || r.code || ':' || v_et || ':' || v_ei));
                CONTINUE;
            END IF;
            v_key := md5(r.code || v_et || v_ei || COALESCE(i ->> 'bucket', extract(year FROM COALESCE((i ->> 'due_on')::date, CURRENT_DATE))::text));
            v_ev := md5(COALESCE(i -> 'evidence', '{}'::jsonb)::text);
            v_advice := COALESCE((i ->> 'needs_professional_advice')::boolean, r.legal_basis IS NOT NULL);
            SELECT * INTO v_old FROM recommendations_immo WHERE dedupe_key = v_key AND status_code <> 'superseded';
            IF FOUND THEN
                IF v_old.status_code IN ('dismissed', 'done') AND md5(COALESCE(v_old.evidence, '{}'::jsonb)::text) = v_ev THEN CONTINUE; END IF;
                IF v_old.status_code IN ('dismissed', 'done') THEN
                    -- Beleg hat sich wesentlich geändert: alte Empfehlung ersetzen
                    UPDATE recommendations_immo SET status_code = 'superseded', dedupe_key = NULL WHERE id = v_old.id;
                    v_super := v_super + 1;
                ELSE
                    UPDATE recommendations_immo SET amount = (i ->> 'amount')::numeric, saving_per_year = (i ->> 'saving_per_year')::numeric, due_on = (i ->> 'due_on')::date, earliest_on = (i ->> 'earliest_on')::date,
                           text_params = i -> 'text_params', evidence = i -> 'evidence', needs_professional_advice = v_advice WHERE id = v_old.id;
                    v_updated := v_updated + 1;
                    CONTINUE;
                END IF;
            END IF;
            INSERT INTO recommendations_immo (source_code, rule_id, category_code, entity_type, entity_id, owner_id, title, text_key, text_params, evidence, amount, saving_per_year, due_on, earliest_on,
                    priority_code, needs_professional_advice, status_code, dedupe_key, created_by)
            VALUES ('rule', r.id, r.category_code, v_et, v_ei, COALESCE(p_owner_id, (immo_entity_scope(v_et, v_ei) ->> 'owner_id')::integer), COALESCE(i ->> 'title', r.name), r.text_key, i -> 'text_params', i -> 'evidence',
                    (i ->> 'amount')::numeric, (i ->> 'saving_per_year')::numeric, (i ->> 'due_on')::date, (i ->> 'earliest_on')::date, COALESCE(r.priority_code, 'normal'), v_advice, 'open', v_key, immo_current_employee())
            RETURNING id INTO v_new;
            v_created := v_created + 1;
        END LOOP;
    END LOOP;
    RETURN immo_ok(jsonb_build_object('created', v_created, 'updated', v_updated, 'superseded', v_super, 'skipped', v_skipped, 'missing_functions', v_missing, 'errors', v_errors));
END
$$;

-- Empfehlungen auflisten. Filter: owner_id, category_code, status (Liste, Standard open), entity_type, entity_id, limit
CREATE OR REPLACE FUNCTION immo_recommendations_list(p_filter jsonb DEFAULT '{}'::jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
DECLARE
    v_status text[] := immo_pj_texts(p_filter, 'status');
    v_emp integer := immo_current_employee();
BEGIN
    IF cardinality(v_status) = 0 THEN v_status := ARRAY['open']; END IF;
    RETURN immo_ok(jsonb_build_object('recommendations', COALESCE((
        SELECT jsonb_agg(to_jsonb(r) ORDER BY COALESCE((SELECT p.sort FROM priority_levels_immo p WHERE p.code = r.priority_code), 99), r.due_on NULLS LAST, r.id)
          FROM recommendations_immo r
         WHERE r.status_code = ANY (v_status) AND (immo_pj_int(p_filter, 'owner_id') IS NULL OR r.owner_id = immo_pj_int(p_filter, 'owner_id'))
           AND (immo_pj_text(p_filter, 'category_code') IS NULL OR r.category_code = immo_pj_text(p_filter, 'category_code'))
           AND (immo_pj_text(p_filter, 'entity_type') IS NULL OR (r.entity_type = immo_pj_text(p_filter, 'entity_type') AND (immo_pj_bigint(p_filter, 'entity_id') IS NULL OR r.entity_id = immo_pj_bigint(p_filter, 'entity_id'))))
           AND (r.owner_id IS NULL OR v_emp IS NULL OR immo_owner_visible(r.owner_id, v_emp))), '[]'::jsonb)));
END
$$;

-- Entscheidung: accepted (legt auf Wunsch eine Frist an), dismissed, later (mit Datum). Eine KI-Empfehlung bleibt ein Vorschlag, keine Beratung.
CREATE OR REPLACE FUNCTION immo_recommendation_decide(p_id integer, p_decision text, p_note text DEFAULT NULL, p_until date DEFAULT NULL) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE
    r recommendations_immo%ROWTYPE;
    v_status text;
    v_dl bigint;
BEGIN
    SELECT * INTO r FROM recommendations_immo WHERE id = p_id FOR UPDATE;
    IF NOT FOUND THEN PERFORM immo_raise('not_found', 'Empfehlung nicht gefunden', jsonb_build_object('recommendation_id', p_id)); END IF;
    IF r.status_code NOT IN ('open', 'snoozed') THEN PERFORM immo_raise('not_open', 'Die Empfehlung ist nicht mehr offen', jsonb_build_object('status_code', r.status_code)); END IF;
    v_status := CASE p_decision WHEN 'accepted' THEN 'accepted' WHEN 'dismissed' THEN 'dismissed' WHEN 'later' THEN 'snoozed' ELSE NULL END;
    IF v_status IS NULL THEN PERFORM immo_raise('param', 'Unbekannte Entscheidung (accepted, dismissed, later)', jsonb_build_object('decision', p_decision)); END IF;
    IF v_status = 'snoozed' AND (p_until IS NULL OR p_until <= CURRENT_DATE) THEN PERFORM immo_raise('param', 'Für later fehlt ein Datum in der Zukunft', jsonb_build_object('field', 'until')); END IF;
    UPDATE recommendations_immo SET status_code = v_status, decided_by = immo_current_employee(), decided_at = now(), decision_note = p_note, snoozed_until = CASE WHEN v_status = 'snoozed' THEN p_until END WHERE id = p_id;
    IF v_status = 'accepted' AND r.due_on IS NOT NULL THEN
        v_dl := immo_deadline_create(jsonb_build_object('entity_type', r.entity_type, 'entity_id', r.entity_id, 'title', COALESCE(r.title, 'Empfehlung'), 'due_on', r.due_on::text,
                'recommendation_id', p_id, 'source_code', 'calculation', 'owner_id', r.owner_id));
    END IF;
    RETURN immo_ok(jsonb_build_object('recommendation_id', p_id, 'status_code', v_status, 'deadline_id', v_dl));
END
$$;

COMMENT ON FUNCTION immo_entity_scope_set(text, bigint) IS 'Sachen, deren sperrende Klärungspunkte eine Sache blockieren: sie selbst und nur abhängige Vorgänge (Abrechnung: Kreis, Häuser, Einheiten und Verträge ihrer Zeilen; Mieterhöhung: ihr Vertrag; Vertrag und Haus: nur sie selbst)';
COMMENT ON FUNCTION immo_clarification_blockers(text, bigint) IS 'Offene sperrende Klärungspunkte, die für eine Sache gelten (offen oder zurückgestellt)';
COMMENT ON FUNCTION immo_clarification_create(jsonb) IS 'Legt einen Klärungspunkt an (System, KI, Import, Einrichtung, manuell); dedupe_key verhindert Doppelfragen; Standardwerte aus dem Thema';
COMMENT ON FUNCTION immo_clarification_check_answer(clarifications_immo, jsonb) IS 'Prüft eine Antwort gegen die Antwortart und die Auswahlmöglichkeiten und liefert den vereinheitlichten Wert';
COMMENT ON FUNCTION immo_clarification_answer(bigint, jsonb) IS 'Beantwortet einen Klärungspunkt und führt die Folgeaktion aus (Feld setzen, Datensatz anlegen, Frist anlegen, freigegebene Funktion aufrufen)';
COMMENT ON FUNCTION immo_clarification_snooze(bigint, date) IS 'Stellt einen Klärungspunkt bis zu einem Datum zurück; die Sperre des Festschreibens bleibt';
COMMENT ON FUNCTION immo_clarification_dismiss(bigint, text) IS 'Verwirft einen Klärungspunkt mit Pflichtbegründung';
COMMENT ON FUNCTION immo_clarifications_list(jsonb) IS 'Liste der Klärungspunkte fürs Dashboard, sperrende zuerst';
COMMENT ON FUNCTION immo_note_add(text, bigint, text, text, jsonb) IS 'Legt eine Notiz an einer Sache an (prüft allow_notes, Art und Sichtbarkeit)';
COMMENT ON FUNCTION immo_note_update(bigint, text, jsonb) IS 'Ändert eine Notiz; nur der Verfasser';
COMMENT ON FUNCTION immo_note_list(text, bigint, jsonb) IS 'Notizen einer Sache, angeheftete zuerst; persönliche Notizen nur für den Verfasser';
COMMENT ON FUNCTION immo_deadline_create(jsonb) IS 'Legt eine Frist an (Vorlauf, Rechtsgrundlage und Priorität aus dem Fristtyp, Wiederholung nach Regel)';
COMMENT ON FUNCTION immo_deadline_create_from_rule(jsonb) IS 'Legt eine Frist aus einer Fristregel (Daten) und einem Ankerdatum an; Berechnung nach den §§ 187 ff. und 193 BGB';
COMMENT ON FUNCTION immo_deadline_done(bigint, text) IS 'Erledigt eine Frist; bei Wiederholungsregel entsteht die nächste Frist';
COMMENT ON FUNCTION immo_deadline_create_task(bigint, integer) IS 'Legt zur Frist einen ganztägigen Kalendereintrag im ERP an (ohne Pfade)';
COMMENT ON FUNCTION immo_reminder_state(date, date) IS 'Zustand einer Erinnerung (overdue, due, upcoming) nach dem Katalog reminder_horizons_immo';
COMMENT ON FUNCTION immo_due_deadlines_table(date, jsonb) IS 'Erinnerungsquelle: offene Fristen, deren Vorlauf erreicht ist';
COMMENT ON FUNCTION immo_due_recommendations_open(date, jsonb) IS 'Erinnerungsquelle: offene Empfehlungen';
COMMENT ON FUNCTION immo_due_clarifications_open(date, jsonb) IS 'Erinnerungsquelle: offene Klärungspunkte';
COMMENT ON FUNCTION immo_due_dispatch_proof(date, jsonb) IS 'Erinnerungsquelle: versendet mit Frist, aber ohne Nachweis des Zugangs';
COMMENT ON FUNCTION immo_due_retention_end(date, jsonb) IS 'Erinnerungsquelle: Aufbewahrungsfrist eines Dokuments endet';
COMMENT ON FUNCTION immo_reminders_collect(date, jsonb) IS 'Sammelt die Erinnerungen aller Quellen (spät gebunden), wendet Filter und Zurückstellungen an; fehlende oder fehlerhafte Quellen stehen unter skipped';
COMMENT ON FUNCTION immo_reminders(date, jsonb) IS 'Erinnerungen als Tabelle (Schlüssel, Art, Sache, Fälligkeit, Zustand, Priorität, Betrag, Textschlüssel, Aktion)';
COMMENT ON FUNCTION immo_reminders_all(date, jsonb) IS 'Dashboard-Karte: alle Erinnerungen mit Zähler je Zustand, übersprungenen Quellen und Heute zu tun der Vorgangsmaschine';
COMMENT ON FUNCTION immo_reminder_act(text, text, date, text) IS 'Quittiert eine Erinnerung (erledigt, zurückgestellt bis Datum, ausgeblendet); der Verlauf bleibt erhalten';
COMMENT ON FUNCTION immo_recommendations_refresh(integer, jsonb) IS 'Wertet die Empfehlungsregeln aus (Regelfunktionen spät gebunden), legt Empfehlungen dublettenfrei an oder schreibt sie fort';
COMMENT ON FUNCTION immo_recommendations_list(jsonb) IS 'Liste der Empfehlungen nach Zustand, Kategorie und Sache';
COMMENT ON FUNCTION immo_recommendation_decide(integer, text, text, date) IS 'Entscheidung zu einer Empfehlung: annehmen (legt eine Frist an), verwerfen, später';
