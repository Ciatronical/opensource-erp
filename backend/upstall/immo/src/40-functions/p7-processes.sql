-- ============================================================================
-- Paket 7: Vorgänge (Vorgangsmaschine, Verjährungsvorschlag, Periodenabschluss)
-- Zweck: bereichsübergreifende Abläufe (Einzug, Auszug, Jahresabschluss, Ankauf, Wiedervorlagen) als Daten.
-- Eigentümer: Lücken-Einarbeitung (Teil 85 des Entwurfs, Fassung nach Kritik, Teil f). Nur diese Stufe ändert diese Datei.
-- Regeln (der Upstall-Parser in backend/api/update/update.php verlangt sie):
--   * nur CREATE OR REPLACE FUNCTION (Dollar-Quoting mit $$ oder eigenem Tag),
--     DROP VIEW IF EXISTS + CREATE VIEW, DROP TRIGGER IF EXISTS + CREATE TRIGGER
--   * kein ALTER TABLE, keine Kommentarzeichen (Zeilen- oder Blockkommentar) in Zeichenketten-Literalen
--   * kein "?"-Operator von jsonb (PDO liest ihn als Platzhalter): jsonb_exists(), jsonb_exists_any() oder @> nutzen
--   * Fachfehler nur über immo_raise(code, text, params); Erfolg über immo_ok(payload)
--   * Funktionsnamen beginnen mit immo_; jede Funktion bekommt COMMENT ON FUNCTION
--   * Funktionen laufen bei jedem Update erneut: idempotent schreiben
-- Reihenfolge der Dateien im Bau: 00-core.sql, dann p1 bis p7 (Namensreihenfolge).
--
-- Abweichungen vom Entwurf 85 (das Schema gewinnt):
--   * public_holidays_immo hat im Bestand (region_code, holiday_date) statt (state_code, holiday_on). Fristen rechnen mit
--     einem Gebiet aus regions_immo (Kürzel BB wird zu DE-BB aufgelöst); Feiertage gelten für das Gebiet und alle
--     übergeordneten Gebiete (immo_region_chain). Ohne Gebiet zählen die Feiertage der Wurzelgebiete (bundesweit).
--   * reserve_funds_immo entfällt (Dublette von reserve_accounts_immo, siehe README).
--   * Fehler laufen über immo_raise (Codes IMMO_PROCESS_*, IMMO_NOT_FOUND, IMMO_FORBIDDEN); die Funktionen der
--     Maschine mit Einzelparametern sind die Kerne, die Varianten (jsonb) sind die Einstiege für immo_api
--     (Sichtbarkeitsprüfung über immo_owner_visible und immo_building_visible, Benutzer aus oserp.employee_id).
--   * Trigger für Standardspalten hängt der Block am Ende von 00-core.sql automatisch an alle Tabellen mit
--     created_at, created_by, updated_at, updated_by; deshalb gibt es hier keine Einzelaufrufe.
--   * Nicht Teil dieser Datei: Taktgeber (Cron ruft immo_process_wake_due täglich) und Auslöser aus Fristen, Empfehlungen
--     und Ereignissen (Daten stehen in process_template_triggers_immo).
-- ============================================================================

-- ---------------------------------------------------------------------------
-- Hilfen
-- ---------------------------------------------------------------------------

-- Benutzer der Sitzung (immo_api setzt oserp.employee_id); ein ausdrücklich übergebener Wert gewinnt
CREATE OR REPLACE FUNCTION immo_process_employee(p_employee integer DEFAULT NULL) RETURNS integer LANGUAGE sql STABLE AS $$
    SELECT COALESCE(p_employee, NULLIF(current_setting('oserp.employee_id', true), '')::integer)
$$;

-- Sichtbarkeit eines Vorgangs oder Objekts über Eigentümer und Haus; ohne beides nur für Benutzer ohne Einschränkung
CREATE OR REPLACE FUNCTION immo_process_visible(p_owner_id integer, p_building_id integer, p_employee integer) RETURNS boolean LANGUAGE sql STABLE AS $$
    SELECT CASE
        WHEN p_owner_id IS NULL AND p_building_id IS NULL THEN
            -- gleiche Regel wie immo_owner_visible: offener Mandant oder uneingeschränkter Geltungsbereich
            p_employee IS NULL OR immo_rights_open()
            OR EXISTS (SELECT 1 FROM user_scopes_immo s
                        WHERE s.employee_id = p_employee AND s.valid_from <= CURRENT_DATE AND (s.valid_to IS NULL OR s.valid_to >= CURRENT_DATE)
                          AND s.owner_id IS NULL AND s.plot_id IS NULL AND s.building_id IS NULL)
        ELSE (p_owner_id IS NULL OR immo_owner_visible(p_owner_id, p_employee))
         AND (p_building_id IS NULL OR immo_building_visible(p_building_id, p_employee))
    END
$$;

-- Vorgang laden und Sichtbarkeit erzwingen; unsichtbare Vorgänge gelten als nicht vorhanden
CREATE OR REPLACE FUNCTION immo_process_assert_visible(p_process_id bigint, p_employee integer) RETURNS processes_immo LANGUAGE plpgsql STABLE AS $$
DECLARE v_p processes_immo%ROWTYPE;
BEGIN
    SELECT * INTO v_p FROM processes_immo WHERE id = p_process_id;
    IF NOT FOUND OR NOT immo_process_visible(v_p.owner_id, v_p.building_id, p_employee) THEN
        PERFORM immo_raise('not_found', 'Vorgang nicht gefunden', jsonb_build_object('process_id', p_process_id));
    END IF;
    RETURN v_p;
END
$$;

-- Bezug eines Objekts (Eigentümer, Haus, Grundstück, Einheit, Vertrag, Person, Erwerb) aus der Zeile des Entitätstyps;
-- fehlende Teile werden abgeleitet (Haus aus Einheit oder Vertragsgegenstand, Eigentümer aus Vertrag oder Haus)
CREATE OR REPLACE FUNCTION immo_process_scope(p_entity_type text, p_entity_id bigint) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
DECLARE
    v_table text; v_pk text; v_row jsonb; v_res jsonb; v_owner integer; v_building integer; v_unit integer; v_contract integer;
BEGIN
    SELECT e.table_name, COALESCE(e.pk_column, 'id') INTO v_table, v_pk FROM entity_types_immo e WHERE e.code = p_entity_type;
    IF v_table IS NULL THEN
        PERFORM immo_raise('not_found', 'Unbekannter Entitätstyp', jsonb_build_object('entity_type', p_entity_type));
    END IF;
    IF to_regclass(v_table) IS NULL THEN
        RETURN '{}'::jsonb;
    END IF;
    EXECUTE format('SELECT to_jsonb(t) FROM %I t WHERE t.%I::text = %L', v_table, v_pk, p_entity_id::text) INTO v_row;
    IF v_row IS NULL THEN
        PERFORM immo_raise('not_found', 'Objekt existiert nicht', jsonb_build_object('entity_type', p_entity_type, 'entity_id', p_entity_id));
    END IF;
    v_owner := (v_row ->> 'owner_id')::integer;
    v_building := (v_row ->> 'building_id')::integer;
    v_unit := (v_row ->> 'unit_id')::integer;
    v_contract := (v_row ->> 'contract_id')::integer;
    CASE p_entity_type
        WHEN 'owner' THEN v_owner := p_entity_id;
        WHEN 'building' THEN v_building := p_entity_id;
        WHEN 'unit' THEN v_unit := p_entity_id;
        WHEN 'contract' THEN v_contract := p_entity_id;
        ELSE NULL;
    END CASE;
    IF v_building IS NULL AND v_unit IS NOT NULL THEN
        SELECT u.building_id INTO v_building FROM units_immo u WHERE u.id = v_unit;
    END IF;
    IF v_building IS NULL AND v_contract IS NOT NULL THEN
        SELECT COALESCE(o.building_id, u.building_id) INTO v_building
          FROM contract_objects_immo o LEFT JOIN units_immo u ON u.id = o.unit_id
         WHERE o.contract_id = v_contract AND COALESCE(o.building_id, u.building_id) IS NOT NULL
         ORDER BY o.valid_from DESC, o.id LIMIT 1;
    END IF;
    IF v_owner IS NULL AND v_contract IS NOT NULL THEN
        SELECT c.owner_id INTO v_owner FROM contracts_immo c WHERE c.id = v_contract;
    END IF;
    IF v_owner IS NULL AND v_building IS NOT NULL THEN
        SELECT bo.owner_id INTO v_owner FROM building_owners_immo bo
         WHERE bo.building_id = v_building AND bo.valid_from <= CURRENT_DATE AND (bo.valid_to IS NULL OR bo.valid_to >= CURRENT_DATE)
         ORDER BY bo.valid_from DESC LIMIT 1;
    END IF;
    v_res := jsonb_strip_nulls(jsonb_build_object(
        'owner_id', v_owner, 'building_id', v_building, 'unit_id', v_unit, 'contract_id', v_contract,
        'plot_id', (v_row ->> 'plot_id')::integer, 'party_id', (v_row ->> 'party_id')::integer,
        'acquisition_id', (v_row ->> 'acquisition_id')::integer));
    IF p_entity_type = 'plot' THEN v_res := v_res || jsonb_build_object('plot_id', p_entity_id); END IF;
    IF p_entity_type = 'party' THEN v_res := v_res || jsonb_build_object('party_id', p_entity_id); END IF;
    IF p_entity_type = 'acquisition' THEN v_res := v_res || jsonb_build_object('acquisition_id', p_entity_id); END IF;
    RETURN v_res;
END
$$;

-- ---------------------------------------------------------------------------
-- Bedingungen und Fristen (Daten statt Programm)
-- ---------------------------------------------------------------------------

-- Bedingung auswerten. Formen: {"path":"a.b","op":"eq|ne|gt|ge|lt|le|in|exists","value":...}, {"all":[...]}, {"any":[...]}, {"not":{...}}
CREATE OR REPLACE FUNCTION immo_process_cond(p_ctx jsonb, p_cond jsonb) RETURNS boolean LANGUAGE plpgsql STABLE AS $$
DECLARE v jsonb; el jsonb; n numeric; m numeric;
BEGIN
    IF p_cond IS NULL OR p_cond = '{}'::jsonb OR p_cond = 'null'::jsonb THEN RETURN true; END IF;
    IF jsonb_exists(p_cond, 'all') THEN
        FOR el IN SELECT value FROM jsonb_array_elements(p_cond -> 'all') LOOP
            IF NOT immo_process_cond(p_ctx, el) THEN RETURN false; END IF;
        END LOOP;
        RETURN true;
    ELSIF jsonb_exists(p_cond, 'any') THEN
        FOR el IN SELECT value FROM jsonb_array_elements(p_cond -> 'any') LOOP
            IF immo_process_cond(p_ctx, el) THEN RETURN true; END IF;
        END LOOP;
        RETURN false;
    ELSIF jsonb_exists(p_cond, 'not') THEN
        RETURN NOT immo_process_cond(p_ctx, p_cond -> 'not');
    END IF;
    v := p_ctx #> string_to_array(p_cond ->> 'path', '.');
    CASE p_cond ->> 'op'
        WHEN 'exists' THEN RETURN v IS NOT NULL AND v <> 'null'::jsonb;
        WHEN 'eq' THEN RETURN COALESCE(v = p_cond -> 'value', false);
        WHEN 'ne' THEN RETURN v IS DISTINCT FROM p_cond -> 'value';
        WHEN 'in' THEN RETURN v IS NOT NULL AND COALESCE(p_cond -> 'value' @> jsonb_build_array(v), false);
        WHEN 'gt', 'ge', 'lt', 'le' THEN
            IF v IS NULL OR jsonb_typeof(v) <> 'number' THEN RETURN false; END IF;
            n := (v #>> '{}')::numeric; m := (p_cond ->> 'value')::numeric;
            RETURN CASE p_cond ->> 'op' WHEN 'gt' THEN n > m WHEN 'ge' THEN n >= m WHEN 'lt' THEN n < m ELSE n <= m END;
        ELSE
            PERFORM immo_raise('process_bad_condition', 'Unbekannter Operator in einer Bedingung', jsonb_build_object('op', p_cond ->> 'op'));
            RETURN false;
    END CASE;
END
$$;

-- Gebiet auflösen: Kürzel (BB) oder voller Code (DE-BB); ohne Angabe oder unbekannt: leer (dann zählen die Wurzelgebiete)
CREATE OR REPLACE FUNCTION immo_process_region(p_region text) RETURNS text LANGUAGE sql STABLE AS $$
    SELECT r.code FROM regions_immo r
     WHERE NULLIF(btrim(p_region), '') IS NOT NULL AND (r.code = btrim(p_region) OR r.code = upper(btrim(p_region)) OR r.code LIKE '%-' || upper(btrim(p_region)))
     ORDER BY (r.code = btrim(p_region)) DESC, length(r.code) LIMIT 1
$$;

-- Werktag? Samstag nur auf Wunsch (Fristregeln mit Samstag als Werktag); Feiertage des Gebiets und aller übergeordneten Gebiete
CREATE OR REPLACE FUNCTION immo_is_workday(p_day date, p_region text DEFAULT NULL, p_saturday boolean DEFAULT false) RETURNS boolean LANGUAGE sql STABLE AS $$
    SELECT (extract(isodow FROM p_day) < 6 OR (COALESCE(p_saturday, false) AND extract(isodow FROM p_day) = 6))
       AND NOT EXISTS (
            SELECT 1 FROM public_holidays_immo h
             WHERE h.holiday_date = p_day
               AND h.region_code = ANY (CASE WHEN immo_process_region(p_region) IS NULL
                                             THEN ARRAY(SELECT code FROM regions_immo WHERE parent_code IS NULL)
                                             ELSE immo_region_chain(immo_process_region(p_region)) END))
$$;

-- Frist rechnen: Anker (z. B. Zugang) plus Regel aus deadline_rules_immo; § 188 Abs. 2 und 3 BGB (gleicher Tag des Zielmonats,
-- sonst Monatsletzter), § 193 BGB (Ende auf Samstag, Sonntag oder Feiertag verschiebt sich auf den nächsten Werktag)
CREATE OR REPLACE FUNCTION immo_deadline_compute(p_anchor date, p_rule_code text, p_region text DEFAULT NULL) RETURNS date LANGUAGE plpgsql STABLE AS $$
DECLARE r deadline_rules_immo%ROWTYPE; d date; n integer; guard integer := 0;
BEGIN
    IF p_anchor IS NULL THEN RETURN NULL; END IF;
    SELECT * INTO r FROM deadline_rules_immo WHERE code = p_rule_code;
    IF NOT FOUND THEN
        PERFORM immo_raise('process_rule_unknown', 'Fristregel existiert nicht', jsonb_build_object('rule_code', p_rule_code));
    END IF;
    d := p_anchor + COALESCE(r.anchor_offset_days, 0);
    IF r.unit_code = 'day' THEN
        d := d + r.amount;
    ELSIF r.unit_code = 'week' THEN
        d := d + 7 * r.amount;
    ELSIF r.unit_code IN ('month', 'year') THEN
        n := CASE WHEN r.unit_code = 'year' THEN 12 * r.amount ELSE r.amount END;
        IF r.end_mode_code = 'month_end' THEN
            d := (date_trunc('month', d::timestamp) + make_interval(months => n + 1) - interval '1 day')::date;
        ELSIF r.end_mode_code = 'month_start' THEN
            d := (date_trunc('month', d::timestamp) + make_interval(months => n))::date;
        ELSE
            d := (d::timestamp + make_interval(months => n))::date;
        END IF;
    ELSIF r.unit_code IN ('workday', 'workday_sat') THEN
        n := r.amount;
        WHILE n > 0 LOOP
            d := d + 1;
            IF immo_is_workday(d, p_region, r.unit_code = 'workday_sat') THEN n := n - 1; END IF;
        END LOOP;
    ELSE
        PERFORM immo_raise('process_rule_unknown', 'Unbekannte Einheit der Fristregel', jsonb_build_object('rule_code', p_rule_code, 'unit_code', r.unit_code));
    END IF;
    IF r.shift_to_workday AND r.end_mode_code <> 'month_start' THEN
        WHILE NOT immo_is_workday(d, p_region, false) AND guard < 30 LOOP d := d + 1; guard := guard + 1; END LOOP;
    END IF;
    RETURN d;
END
$$;

-- Anker eines Schritts aus dem Kontext lesen: process.started oder <schritt>.result.<schlüssel> beziehungsweise <schritt>.input.<schlüssel> (mit oder ohne Präfix context.)
CREATE OR REPLACE FUNCTION immo_process_anchor(p_process_id bigint, p_anchor text) RETURNS date LANGUAGE plpgsql STABLE AS $$
DECLARE v_p processes_immo%ROWTYPE; v text;
BEGIN
    IF p_anchor IS NULL THEN RETURN NULL; END IF;
    SELECT * INTO v_p FROM processes_immo WHERE id = p_process_id;
    IF p_anchor = 'process.started' THEN RETURN v_p.started_on; END IF;
    -- Vorlagen dürfen 'context.<schritt>.input.<feld>' schreiben (Spaltenkommentar): das Präfix meint den Kontext selbst
    v := v_p.context #>> string_to_array(regexp_replace(p_anchor, '^context\.', ''), '.');
    IF v ~ '^\d{4}-\d{2}-\d{2}' THEN RETURN left(v, 10)::date; END IF;
    RETURN NULL;
END
$$;

-- Voraussetzungen eines Schritts erfüllt? Standard: alle Pflichtschritte unter den Voraussetzungen erledigt (freiwillige blockieren nicht);
-- bei depends_any genügt eine erledigte Voraussetzung (oder alle Voraussetzungen entfallen)
CREATE OR REPLACE FUNCTION immo_process_deps_done(p_process_id bigint, p_deps text[], p_any boolean DEFAULT false) RETURNS boolean LANGUAGE sql STABLE AS $$
    SELECT CASE
      WHEN p_deps IS NULL THEN true
      WHEN COALESCE(p_any, false) THEN
           EXISTS (SELECT 1 FROM process_step_instances_immo d WHERE d.process_id = p_process_id AND d.is_current AND d.code = ANY (p_deps) AND d.status_code IN ('done', 'skipped'))
        OR NOT EXISTS (SELECT 1 FROM process_step_instances_immo d WHERE d.process_id = p_process_id AND d.is_current AND d.code = ANY (p_deps) AND d.status_code NOT IN ('not_applicable', 'cancelled'))
      ELSE NOT EXISTS (SELECT 1 FROM process_step_instances_immo d JOIN process_step_statuses_immo ds ON ds.code = d.status_code
                         JOIN process_template_steps_immo ts ON ts.id = d.template_step_id
                        WHERE d.process_id = p_process_id AND d.is_current AND d.code = ANY (p_deps) AND NOT ds.is_done AND ts.is_mandatory)
    END
$$;

-- ---------------------------------------------------------------------------
-- Kern der Vorgangsmaschine (Einzelparameter; Einstiege für die API folgen weiter unten)
-- ---------------------------------------------------------------------------

-- Vorgang beenden (regulär oder per Verzweigung "@end:<ergebnis>"); aktive Unter-Vorgänge werden abgebrochen,
-- offene Schritte entfallen, der Elternvorgang wird benachrichtigt
CREATE OR REPLACE FUNCTION immo_process_finish(p_process_id bigint, p_result_code text DEFAULT NULL) RETURNS void LANGUAGE plpgsql AS $$
DECLARE v_kid bigint;
BEGIN
    UPDATE processes_immo SET status_code = 'done', finished_on = CURRENT_DATE,
           result_code = COALESCE(p_result_code, result_code, 'completed'), updated_at = now()
     WHERE id = p_process_id AND status_code NOT IN ('done', 'cancelled');
    IF NOT FOUND THEN RETURN; END IF;
    FOR v_kid IN SELECT id FROM processes_immo WHERE parent_process_id = p_process_id AND status_code NOT IN ('done', 'cancelled') LOOP
        PERFORM immo_process_cancel(v_kid, 'Elternvorgang beendet', 'superseded');
    END LOOP;
    UPDATE process_step_instances_immo SET status_code = 'not_applicable', done_at = now()
     WHERE process_id = p_process_id AND is_current AND status_code IN ('open', 'blocked', 'waiting', 'in_progress', 'failed');
    UPDATE deadlines_immo SET status_code = 'cancelled'
     WHERE process_id = p_process_id AND status_code = 'open'
       AND process_step_instance_id IN (SELECT id FROM process_step_instances_immo WHERE process_id = p_process_id AND status_code = 'not_applicable');
    PERFORM immo_process_notify_parent(p_process_id);
END
$$;

-- Ergebnis eines Kindes nach der result_map des Elternschritts (plus child_result und Objekt des Kindes)
CREATE OR REPLACE FUNCTION immo_process_child_result(p_child_id bigint, p_result_map jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
DECLARE v_c processes_immo%ROWTYPE; v_res jsonb; k text; v text;
BEGIN
    SELECT * INTO v_c FROM processes_immo WHERE id = p_child_id;
    v_res := jsonb_build_object('child_result', v_c.result_code, 'child_process_id', v_c.id, 'entity_type', v_c.entity_type, 'entity_id', v_c.entity_id);
    IF p_result_map IS NOT NULL THEN
        FOR k, v IN SELECT key, value FROM jsonb_each_text(p_result_map) LOOP
            v_res := v_res || jsonb_build_object(k, v_c.context #> string_to_array(v, '.'));
        END LOOP;
    END IF;
    RETURN v_res;
END
$$;

-- Elternschritt nachführen, wenn ein Unter-Vorgang endet: Ergebnis über result_map in den Kontext, Folgeaktion über on_child_result;
-- bei Schritten mit for_each_path (ein Kind je Mieter oder Vertrag) erst, wenn das letzte Kind fertig ist
CREATE OR REPLACE FUNCTION immo_process_notify_parent(p_child_id bigint) RETURNS void LANGUAGE plpgsql AS $$
DECLARE v_c processes_immo%ROWTYPE; v_pi process_step_instances_immo%ROWTYPE; v_s process_template_steps_immo%ROWTYPE;
        v_res jsonb; v_arr jsonb; v_action text;
BEGIN
    SELECT * INTO v_c FROM processes_immo WHERE id = p_child_id;
    IF v_c.parent_process_id IS NULL OR v_c.parent_step_instance_id IS NULL THEN RETURN; END IF;
    SELECT * INTO v_pi FROM process_step_instances_immo WHERE id = v_c.parent_step_instance_id;
    SELECT * INTO v_s FROM process_template_steps_immo WHERE id = v_pi.template_step_id;
    IF v_s.for_each_path IS NOT NULL THEN
        IF EXISTS (SELECT 1 FROM processes_immo k WHERE k.parent_step_instance_id = v_pi.id AND k.status_code NOT IN ('done', 'cancelled')) THEN RETURN; END IF;
        SELECT jsonb_agg(immo_process_child_result(k.id, v_s.result_map) ORDER BY k.id) INTO v_arr FROM processes_immo k WHERE k.parent_step_instance_id = v_pi.id;
        v_res := jsonb_build_object('children', COALESCE(v_arr, '[]'::jsonb),
                 'child_result', CASE WHEN EXISTS (SELECT 1 FROM processes_immo k WHERE k.parent_step_instance_id = v_pi.id
                                                      AND (k.status_code = 'cancelled' OR k.result_code <> 'completed'))
                                      THEN 'completed_with_findings' ELSE 'completed' END);
    ELSE
        v_res := immo_process_child_result(v_c.id, v_s.result_map);
    END IF;
    UPDATE process_step_instances_immo SET status_code = 'done', done_on = CURRENT_DATE, done_at = now(), sub_process_id = v_c.id, result = v_res
     WHERE id = v_pi.id AND status_code NOT IN ('done', 'skipped', 'not_applicable', 'cancelled');
    UPDATE processes_immo SET context = context || jsonb_build_object(v_pi.code, jsonb_build_object('result', v_res)), updated_at = now()
     WHERE id = v_c.parent_process_id;
    IF v_s.emits_event_code IS NOT NULL THEN
        PERFORM immo_process_signal(v_s.emits_event_code, NULL, NULL, v_res, v_c.parent_process_id);
    END IF;
    v_action := v_s.on_child_result ->> (v_res ->> 'child_result');
    IF v_action LIKE '@end:%' THEN
        PERFORM immo_process_finish(v_c.parent_process_id, substr(v_action, 6));
    ELSIF v_action LIKE '@cancel:%' THEN
        PERFORM immo_process_cancel(v_c.parent_process_id, 'Unter-Vorgang ' || v_c.template_code || ' endete mit ' || COALESCE(v_c.result_code, '?'), substr(v_action, 9));
    ELSE
        PERFORM immo_process_refresh(v_c.parent_process_id);
    END IF;
END
$$;

-- Zustand des Vorgangs nachziehen (wiederholt bis stabil): Bedingungen erst prüfen, wenn die Voraussetzungen erledigt sind;
-- Fristschritte aus Ankern rechnen; Unter-Vorgänge automatisch starten; auf Ereignisse wartende Schritte abschließen; Abschluss erkennen
CREATE OR REPLACE FUNCTION immo_process_refresh(p_process_id bigint) RETURNS void LANGUAGE plpgsql AS $$
DECLARE
    v_p processes_immo%ROWTYPE; v_open integer; n integer; v_changed boolean; v_guard integer := 0; r record;
    v_anchor date; v_due date; v_ev jsonb; v_region text;
BEGIN
    LOOP
        v_guard := v_guard + 1;
        EXIT WHEN v_guard > 25;
        v_changed := false;
        SELECT * INTO v_p FROM processes_immo WHERE id = p_process_id FOR UPDATE;
        IF NOT FOUND THEN
            PERFORM immo_raise('not_found', 'Vorgang nicht gefunden', jsonb_build_object('process_id', p_process_id));
        END IF;
        EXIT WHEN v_p.status_code IN ('done', 'cancelled');
        v_region := COALESCE(NULLIF(v_p.context ->> 'region_code', ''), NULLIF(v_p.context ->> 'state_code', ''));
        -- 1. Schritte, deren Bedingung nicht (mehr) zutrifft, entfallen
        UPDATE process_step_instances_immo i SET status_code = 'not_applicable', done_at = now()
          FROM process_template_steps_immo s
         WHERE i.process_id = p_process_id AND i.is_current AND s.id = i.template_step_id
           AND i.status_code IN ('open', 'blocked')
           AND NOT immo_process_cond(v_p.context, s.applies_when)
           AND immo_process_deps_done(p_process_id, s.depends_on, s.depends_any);
        GET DIAGNOSTICS n = ROW_COUNT;
        v_changed := v_changed OR n > 0;
        -- 2. Fristschritte: Anker bekannt, dann Frist rechnen und anlegen; Torschritte (is_gate) warten bis zum Fristende
        FOR r IN SELECT i.id AS iid, i.code AS icode, s.*
                   FROM process_step_instances_immo i JOIN process_template_steps_immo s ON s.id = i.template_step_id
                  WHERE i.process_id = p_process_id AND i.is_current AND i.status_code = 'open' AND s.step_kind_code = 'deadline'
                    AND immo_process_deps_done(p_process_id, s.depends_on, s.depends_any)
                    AND immo_process_cond(v_p.context, s.applies_when) LOOP
            v_anchor := immo_process_anchor(p_process_id, r.deadline_anchor);
            CONTINUE WHEN v_anchor IS NULL;
            IF r.deadline_rule_code IS NOT NULL THEN
                v_due := immo_deadline_compute(v_anchor, r.deadline_rule_code, v_region);
            ELSE
                v_due := v_anchor + COALESCE(r.deadline_offset_days, 0);
            END IF;
            INSERT INTO deadlines_immo (entity_type, entity_id, owner_id, deadline_type_code, title, due_on, legal_basis, is_legal_deadline, process_id, process_step_instance_id)
            VALUES (v_p.entity_type, v_p.entity_id, v_p.owner_id, COALESCE(r.deadline_type_code, 'follow_up'), r.name, v_due, r.legal_ref, r.legal_ref IS NOT NULL, v_p.id, r.iid);
            IF r.is_gate THEN
                UPDATE process_step_instances_immo SET status_code = 'waiting', due_on = v_due, wait_until = v_due, started_on = CURRENT_DATE WHERE id = r.iid;
            ELSE
                UPDATE process_step_instances_immo SET status_code = 'done', due_on = v_due, done_on = CURRENT_DATE, done_at = now(),
                       result = jsonb_build_object('ends_on', v_due, 'anchor_on', v_anchor) WHERE id = r.iid;
                UPDATE processes_immo SET context = context || jsonb_build_object(r.icode, jsonb_build_object('result', jsonb_build_object('ends_on', v_due, 'anchor_on', v_anchor)))
                 WHERE id = p_process_id;
                SELECT * INTO v_p FROM processes_immo WHERE id = p_process_id;
            END IF;
            v_changed := true;
        END LOOP;
        -- 3. Unter-Vorgänge mit auto_start_sub starten, sobald ihre Voraussetzungen erfüllt sind
        -- Fehlt das Zielobjekt noch im Kontext, darf das nicht das Beenden des Kindes verhindern, das den Elternvorgang weckt:
        -- der Schritt wird "fehlgeschlagen" mit Hinweis (sichtbar in "Heute zu tun") und bei jedem Nachziehen erneut versucht
        FOR r IN SELECT i.code AS icode FROM process_step_instances_immo i JOIN process_template_steps_immo s ON s.id = i.template_step_id
                  WHERE i.process_id = p_process_id AND i.is_current AND i.status_code IN ('open', 'failed') AND s.step_kind_code = 'sub_process' AND s.auto_start_sub
                    AND immo_process_deps_done(p_process_id, s.depends_on, s.depends_any) AND immo_process_cond(v_p.context, s.applies_when) LOOP
            BEGIN
                PERFORM immo_process_start_sub(p_process_id, r.icode);
            EXCEPTION WHEN OTHERS THEN
                IF SQLERRM NOT LIKE '%PROCESS_CONTEXT_MISSING%' THEN RAISE; END IF;
                UPDATE process_step_instances_immo SET status_code = 'failed', note = 'Unter-Vorgang nicht gestartet: ' || SQLERRM
                 WHERE process_id = p_process_id AND is_current AND code = r.icode;
                CONTINUE;
            END;
            v_changed := true;
            SELECT * INTO v_p FROM processes_immo WHERE id = p_process_id;
            EXIT WHEN v_p.status_code IN ('done', 'cancelled');
        END LOOP;
        EXIT WHEN v_p.status_code IN ('done', 'cancelled');
        -- 4. Schritte, die auf ein Ereignis warten: Ereignis eingetroffen, dann erledigt; sonst "wartet"
        FOR r IN SELECT i.id AS iid, i.code AS icode, s.wait_event_code AS ev_code
                   FROM process_step_instances_immo i JOIN process_template_steps_immo s ON s.id = i.template_step_id
                  WHERE i.process_id = p_process_id AND i.is_current AND i.status_code IN ('open', 'waiting') AND s.step_kind_code = 'wait_external'
                    AND s.wait_event_code IS NOT NULL
                    AND immo_process_deps_done(p_process_id, s.depends_on, s.depends_any) AND immo_process_cond(v_p.context, s.applies_when) LOOP
            v_ev := v_p.context #> ARRAY['_events', r.ev_code];
            IF v_ev IS NOT NULL THEN
                UPDATE process_step_instances_immo SET status_code = 'done', done_on = CURRENT_DATE, done_at = now(), result = v_ev WHERE id = r.iid;
                UPDATE processes_immo SET context = context || jsonb_build_object(r.icode, jsonb_build_object('result', v_ev)) WHERE id = p_process_id;
                SELECT * INTO v_p FROM processes_immo WHERE id = p_process_id;
                v_changed := true;
            ELSE
                UPDATE process_step_instances_immo SET status_code = 'waiting', started_on = COALESCE(started_on, CURRENT_DATE), wait_event_code = r.ev_code
                 WHERE id = r.iid AND status_code = 'open';
            END IF;
        END LOOP;
        -- 5. Abschluss: alle Pflichtschritte erledigt
        SELECT count(*) INTO v_open FROM process_step_instances_immo i
          JOIN process_template_steps_immo s ON s.id = i.template_step_id
          JOIN process_step_statuses_immo st ON st.code = i.status_code
         WHERE i.process_id = p_process_id AND i.is_current AND NOT st.is_done AND s.is_mandatory;
        IF v_open = 0 THEN
            PERFORM immo_process_finish(p_process_id, NULL);
            EXIT;
        ELSIF v_p.status_code = 'planned' THEN
            UPDATE processes_immo SET status_code = 'open', updated_at = now() WHERE id = p_process_id;
        END IF;
        EXIT WHEN NOT v_changed;
    END LOOP;
END
$$;

-- Vorgang starten: neueste freigegebene und gültige Fassung der Vorlage (Vorlage des Eigentümers vor Systemvorlage);
-- ein doppelter Start wird über den dedupe_key verhindert (liefert dann den laufenden Vorgang)
CREATE OR REPLACE FUNCTION immo_process_start(
    p_template_code text, p_entity_type text, p_entity_id bigint,
    p_owner_id integer DEFAULT NULL, p_context jsonb DEFAULT '{}'::jsonb, p_employee integer DEFAULT NULL,
    p_trigger_kind text DEFAULT 'manual', p_name text DEFAULT NULL, p_dedupe_key text DEFAULT NULL,
    p_parent_process_id bigint DEFAULT NULL, p_parent_step_instance_id bigint DEFAULT NULL
) RETURNS bigint LANGUAGE plpgsql AS $$
DECLARE v_t process_templates_immo%ROWTYPE; v_pid bigint; v_scope jsonb; v_owner integer; v_building integer;
BEGIN
    v_scope := immo_process_scope(p_entity_type, p_entity_id);
    v_owner := COALESCE(p_owner_id, (v_scope ->> 'owner_id')::integer);
    v_building := (v_scope ->> 'building_id')::integer;
    IF p_employee IS NOT NULL AND NOT immo_process_visible(v_owner, v_building, p_employee) THEN
        PERFORM immo_raise('forbidden', 'Kein Zugriff auf dieses Objekt', jsonb_build_object('entity_type', p_entity_type, 'entity_id', p_entity_id));
    END IF;
    SELECT * INTO v_t FROM process_templates_immo
     WHERE code = p_template_code AND active AND is_published
       AND valid_from <= CURRENT_DATE AND (valid_to IS NULL OR valid_to >= CURRENT_DATE)
       AND (owner_id IS NULL OR owner_id = v_owner)
     ORDER BY owner_id NULLS LAST, version DESC LIMIT 1;
    IF NOT FOUND THEN
        PERFORM immo_raise('process_template_not_startable', 'Vorlage ist nicht startbar (nicht vorhanden, nicht freigegeben oder nicht gültig)', jsonb_build_object('template_code', p_template_code));
    END IF;
    IF p_dedupe_key IS NOT NULL THEN
        SELECT id INTO v_pid FROM processes_immo WHERE dedupe_key = p_dedupe_key AND finished_on IS NULL;
        IF FOUND THEN RETURN v_pid; END IF;
    END IF;
    INSERT INTO processes_immo (template_code, template_version, name, owner_id, entity_type, entity_id, plot_id, building_id, unit_id, contract_id, party_id, acquisition_id,
                                status_code, trigger_kind_code, assigned_employee_id, priority_code, due_on, context, dedupe_key,
                                parent_process_id, parent_step_instance_id, created_by)
    VALUES (v_t.code, v_t.version, COALESCE(p_name, v_t.name), v_owner, p_entity_type, p_entity_id,
            (v_scope ->> 'plot_id')::integer, v_building, (v_scope ->> 'unit_id')::integer, (v_scope ->> 'contract_id')::integer,
            (v_scope ->> 'party_id')::integer, (v_scope ->> 'acquisition_id')::integer,
            'open', p_trigger_kind, p_employee, v_t.default_priority_code,
            CASE WHEN v_t.default_due_days IS NULL THEN NULL ELSE CURRENT_DATE + v_t.default_due_days END,
            COALESCE(p_context, '{}'::jsonb), p_dedupe_key, p_parent_process_id, p_parent_step_instance_id, p_employee)
    RETURNING id INTO v_pid;
    INSERT INTO process_step_instances_immo (process_id, template_step_id, step_no, code, due_on, assigned_employee_id, wait_event_code)
    SELECT v_pid, s.id, s.step_no, s.code,
           CASE WHEN s.step_kind_code <> 'deadline' AND s.deadline_offset_days IS NOT NULL AND s.deadline_anchor = 'process.started' THEN CURRENT_DATE + s.deadline_offset_days END,
           p_employee, s.wait_event_code
      FROM process_template_steps_immo s
     WHERE s.template_code = v_t.code AND s.template_version = v_t.version ORDER BY s.step_no;
    PERFORM immo_process_refresh(v_pid);
    RETURN v_pid;
END
$$;

-- Schritt abschließen (Eingabe, Ergebnis, Entscheidung). Verzweigung über next_rules: Schrittcode, "@end:<ergebnis>", "@cancel:<ergebnis>", "@repeat:<schritt>"
CREATE OR REPLACE FUNCTION immo_process_complete_step(
    p_process_id bigint, p_step_code text, p_input jsonb DEFAULT NULL, p_result jsonb DEFAULT NULL,
    p_decision text DEFAULT NULL, p_employee integer DEFAULT NULL
) RETURNS void LANGUAGE plpgsql AS $$
DECLARE v_i process_step_instances_immo%ROWTYPE; v_s process_template_steps_immo%ROWTYPE; v_target text; v_other text; v_status text; v_known text[]; v_auto jsonb;
BEGIN
    SELECT status_code INTO v_status FROM processes_immo WHERE id = p_process_id;
    IF v_status IS NULL THEN
        PERFORM immo_raise('not_found', 'Vorgang nicht gefunden', jsonb_build_object('process_id', p_process_id));
    END IF;
    IF v_status IN ('done', 'cancelled') THEN
        PERFORM immo_raise('process_finished', 'Der Vorgang ist beendet', jsonb_build_object('process_id', p_process_id));
    END IF;
    SELECT * INTO v_i FROM process_step_instances_immo WHERE process_id = p_process_id AND code = p_step_code AND is_current FOR UPDATE;
    IF NOT FOUND THEN
        PERFORM immo_raise('process_step_not_found', 'Schritt im Vorgang nicht gefunden', jsonb_build_object('process_id', p_process_id, 'step_code', p_step_code));
    END IF;
    IF v_i.status_code IN ('done', 'skipped', 'not_applicable', 'cancelled') THEN
        PERFORM immo_raise('process_step_closed', 'Der Schritt ist bereits abgeschlossen', jsonb_build_object('step_code', p_step_code, 'status_code', v_i.status_code));
    END IF;
    SELECT * INTO v_s FROM process_template_steps_immo WHERE id = v_i.template_step_id;
    IF NOT immo_process_deps_done(p_process_id, v_s.depends_on, v_s.depends_any) THEN
        PERFORM immo_raise('process_deps_open', 'Voraussetzungen des Schritts sind noch offen', jsonb_build_object('step_code', p_step_code, 'depends_on', v_s.depends_on));
    END IF;
    IF v_s.step_kind_code = 'decision' AND p_decision IS NULL THEN
        PERFORM immo_raise('process_decision_missing', 'Für diesen Schritt fehlt die Entscheidung', jsonb_build_object('step_code', p_step_code));
    END IF;
    -- Verzweigt die Vorlage über Bedingungen auf '<schritt>.decision' (z. B. Versandweg), muss die Entscheidung einer der dort genannten
    -- oder in next_rules aufgeführten Werte sein; sonst entfielen alle Zweige und der Vorgang liefe ohne Weg weiter. Schritte, die nur
    -- Ausstiege in next_rules nennen (der Normalfall "weiter" steht dort nicht), bleiben unverändert frei.
    IF v_s.step_kind_code = 'decision' AND p_decision IS NOT NULL THEN
        SELECT array_agg(DISTINCT w.v) INTO v_known
          FROM (SELECT o.value ->> 'value' AS v
                  FROM process_template_steps_immo t, jsonb_path_query(t.applies_when, 'strict $.**') o(value)
                 WHERE t.template_code = v_s.template_code AND t.template_version = v_s.template_version AND t.applies_when IS NOT NULL
                   AND jsonb_typeof(o.value) = 'object' AND o.value ->> 'path' = p_step_code || '.decision' AND o.value ->> 'op' = 'eq'
                UNION
                SELECT e.value
                  FROM process_template_steps_immo t, jsonb_path_query(t.applies_when, 'strict $.**') o(value), jsonb_array_elements_text(o.value -> 'value') e(value)
                 WHERE t.template_code = v_s.template_code AND t.template_version = v_s.template_version AND t.applies_when IS NOT NULL
                   AND jsonb_typeof(o.value) = 'object' AND o.value ->> 'path' = p_step_code || '.decision' AND o.value ->> 'op' = 'in'
                   AND jsonb_typeof(o.value -> 'value') = 'array') w(v)
         WHERE w.v IS NOT NULL;
        IF v_known IS NOT NULL THEN
            v_known := v_known || ARRAY(SELECT jsonb_object_keys(COALESCE(v_s.next_rules, '{}'::jsonb)));
            IF NOT (p_decision = ANY (v_known)) THEN
                PERFORM immo_raise('process_decision_invalid', 'Diese Entscheidung ist für den Schritt nicht vorgesehen',
                                   jsonb_build_object('step_code', p_step_code, 'decision', p_decision, 'allowed', to_jsonb(v_known)));
            END IF;
        END IF;
    END IF;
    IF v_s.step_kind_code = 'sub_process' AND v_i.sub_process_id IS NOT NULL
       AND EXISTS (SELECT 1 FROM processes_immo k WHERE k.parent_step_instance_id = v_i.id AND k.status_code NOT IN ('done', 'cancelled')) THEN
        PERFORM immo_raise('process_child_running', 'Der Unter-Vorgang läuft noch; erst beenden oder abbrechen', jsonb_build_object('step_code', p_step_code));
    END IF;
    -- Automatik: Rechtsprüfung der Regel des Schritts (sperrende Befunde verhindern das Erledigen) und Zielfunktion aus der Erlaubnisliste (p9b)
    IF v_s.rule_code IS NOT NULL OR v_s.target_function IS NOT NULL THEN
        v_auto := immo_process_step_automation(p_process_id, p_step_code, p_input, p_employee);
        IF v_auto IS NOT NULL AND v_auto <> '{}'::jsonb THEN
            p_result := CASE WHEN p_result IS NULL OR jsonb_typeof(p_result) = 'object' THEN COALESCE(p_result, '{}'::jsonb) || v_auto ELSE jsonb_build_object('value', p_result) || v_auto END;
        END IF;
    END IF;
    UPDATE process_step_instances_immo SET status_code = 'done', input = p_input, result = p_result, decision_code = p_decision,
           done_on = CURRENT_DATE, done_at = now(), done_by = p_employee WHERE id = v_i.id;
    UPDATE processes_immo SET context = context || jsonb_build_object(p_step_code,
           jsonb_strip_nulls(jsonb_build_object('input', p_input, 'result', p_result, 'decision', p_decision))),
           result_code = COALESCE(v_s.sets_result_code, result_code), updated_at = now()
     WHERE id = p_process_id;
    -- Verzweigung: nicht gewählte Zweige entfallen
    IF p_decision IS NOT NULL AND v_s.next_rules IS NOT NULL THEN
        v_target := v_s.next_rules ->> p_decision;
        FOR v_other IN SELECT DISTINCT value FROM jsonb_each_text(v_s.next_rules) WHERE value IS DISTINCT FROM v_target AND value NOT LIKE '@%' LOOP
            UPDATE process_step_instances_immo SET status_code = 'not_applicable', done_at = now()
             WHERE process_id = p_process_id AND is_current AND code = v_other AND status_code IN ('open', 'blocked');
        END LOOP;
        IF v_target LIKE '@end:%' THEN
            PERFORM immo_process_finish(p_process_id, substr(v_target, 6));
            RETURN;
        ELSIF v_target LIKE '@cancel:%' THEN
            PERFORM immo_process_cancel(p_process_id, 'Entscheidung ' || p_decision || ' im Schritt ' || p_step_code, substr(v_target, 9), p_employee);
            RETURN;
        ELSIF v_target LIKE '@repeat:%' THEN
            PERFORM immo_process_repeat_step(p_process_id, substr(v_target, 9), 'Entscheidung ' || p_decision || ' im Schritt ' || p_step_code, p_employee);
            RETURN;
        END IF;
    END IF;
    IF v_s.emits_event_code IS NOT NULL THEN
        PERFORM immo_process_signal(v_s.emits_event_code, NULL, NULL, COALESCE(p_result, '{}'::jsonb), p_process_id);
    END IF;
    PERFORM immo_process_refresh(p_process_id);
END
$$;

-- Schritt überspringen: nur mit Begründung
CREATE OR REPLACE FUNCTION immo_process_skip_step(p_process_id bigint, p_step_code text, p_reason text, p_employee integer DEFAULT NULL) RETURNS void LANGUAGE plpgsql AS $$
BEGIN
    IF p_reason IS NULL OR length(btrim(p_reason)) < 3 THEN
        PERFORM immo_raise('process_reason_required', 'Überspringen braucht eine Begründung', jsonb_build_object('step_code', p_step_code));
    END IF;
    IF NOT EXISTS (SELECT 1 FROM processes_immo WHERE id = p_process_id AND status_code NOT IN ('done', 'cancelled')) THEN
        PERFORM immo_raise('process_finished', 'Der Vorgang existiert nicht oder ist beendet', jsonb_build_object('process_id', p_process_id));
    END IF;
    UPDATE process_step_instances_immo SET status_code = 'skipped', skipped_reason = p_reason, skipped_by = p_employee, skipped_at = now(), done_on = CURRENT_DATE
     WHERE process_id = p_process_id AND is_current AND code = p_step_code AND status_code NOT IN ('done', 'skipped', 'not_applicable', 'cancelled');
    IF NOT FOUND THEN
        PERFORM immo_raise('process_step_closed', 'Der Schritt existiert nicht oder ist bereits abgeschlossen', jsonb_build_object('step_code', p_step_code));
    END IF;
    PERFORM immo_process_refresh(p_process_id);
END
$$;

-- Unter-Vorgang aus einem Schritt der Art sub_process starten (Kontext wird übernommen). target_entity der Schrittvorlage kann ein anderes
-- Objekt bestimmen (Mieterwechsel: Auszug am alten, Einzug am neuen Vertrag); mit for_each_path entsteht ein Kind je Element
-- (je Mieter eigener Zugang und eigene Fristen)
CREATE OR REPLACE FUNCTION immo_process_start_sub(p_process_id bigint, p_step_code text, p_employee integer DEFAULT NULL) RETURNS bigint LANGUAGE plpgsql AS $$
DECLARE
    v_p processes_immo%ROWTYPE; v_i process_step_instances_immo%ROWTYPE; v_s process_template_steps_immo%ROWTYPE;
    v_cid bigint; v_type text; v_id bigint; v_txt text; v_arr jsonb; v_el jsonb;
BEGIN
    SELECT * INTO v_p FROM processes_immo WHERE id = p_process_id;
    SELECT * INTO v_i FROM process_step_instances_immo WHERE process_id = p_process_id AND code = p_step_code AND is_current FOR UPDATE;
    IF NOT FOUND THEN
        PERFORM immo_raise('process_step_not_found', 'Schritt im Vorgang nicht gefunden', jsonb_build_object('process_id', p_process_id, 'step_code', p_step_code));
    END IF;
    SELECT * INTO v_s FROM process_template_steps_immo WHERE id = v_i.template_step_id;
    IF v_s.step_kind_code <> 'sub_process' OR v_s.sub_template_code IS NULL THEN
        PERFORM immo_raise('process_not_sub_step', 'Der Schritt startet keinen Unter-Vorgang', jsonb_build_object('step_code', p_step_code));
    END IF;
    UPDATE process_step_instances_immo SET status_code = 'in_progress', started_on = CURRENT_DATE
     WHERE id = v_i.id AND status_code NOT IN ('done', 'skipped', 'not_applicable', 'cancelled');
    IF v_s.for_each_path IS NOT NULL THEN
        v_arr := v_p.context #> string_to_array(v_s.for_each_path, '.');
        IF v_arr IS NULL OR jsonb_typeof(v_arr) <> 'array' THEN
            PERFORM immo_raise('process_context_missing', 'Die Liste für den Unter-Vorgang ist im Kontext noch nicht bekannt', jsonb_build_object('step_code', p_step_code, 'path', v_s.for_each_path));
        END IF;
        IF jsonb_array_length(v_arr) = 0 THEN
            UPDATE process_step_instances_immo SET status_code = 'done', done_on = CURRENT_DATE, done_at = now(),
                   result = jsonb_build_object('children', '[]'::jsonb, 'child_result', 'completed') WHERE id = v_i.id;
            PERFORM immo_process_refresh(p_process_id);
            RETURN NULL;
        END IF;
        FOR v_el IN SELECT value FROM jsonb_array_elements(v_arr) LOOP
            v_type := COALESCE(v_el ->> 'type', v_s.target_entity ->> 'type', v_p.entity_type);
            v_id := COALESCE(v_el ->> 'id', v_el #>> '{}')::bigint;
            v_cid := immo_process_start(v_s.sub_template_code, v_type, v_id, v_p.owner_id, v_p.context - '_events',
                                        COALESCE(p_employee, v_p.assigned_employee_id), 'parent_process', NULL, NULL, v_p.id, v_i.id);
        END LOOP;
        RETURN v_cid;
    END IF;
    v_type := v_p.entity_type;
    v_id := v_p.entity_id;
    IF v_s.target_entity IS NOT NULL THEN
        v_type := v_s.target_entity ->> 'type';
        v_txt := v_p.context #>> string_to_array(v_s.target_entity ->> 'path', '.');
        IF v_txt IS NULL THEN
            PERFORM immo_raise('process_context_missing', 'Das Zielobjekt des Unter-Vorgangs ist im Kontext noch nicht bekannt', jsonb_build_object('step_code', p_step_code, 'path', v_s.target_entity ->> 'path'));
        END IF;
        v_id := v_txt::bigint;
    END IF;
    v_cid := immo_process_start(v_s.sub_template_code, v_type, v_id, v_p.owner_id, v_p.context - '_events',
                                COALESCE(p_employee, v_p.assigned_employee_id), 'parent_process', NULL, NULL, v_p.id, v_i.id);
    UPDATE process_step_instances_immo SET sub_process_id = v_cid WHERE id = v_i.id;
    RETURN v_cid;
END
$$;

-- Vorgang abbrechen (mit Begründung): offene Schritte, Fristen und aktive Unter-Vorgänge werden mit beendet; der Elternschritt bekommt das Ergebnis
CREATE OR REPLACE FUNCTION immo_process_cancel(p_process_id bigint, p_reason text, p_result_code text DEFAULT 'rejected', p_employee integer DEFAULT NULL) RETURNS void LANGUAGE plpgsql AS $$
DECLARE v_kid bigint;
BEGIN
    IF p_reason IS NULL OR length(btrim(p_reason)) < 3 THEN
        PERFORM immo_raise('process_reason_required', 'Abbrechen braucht eine Begründung', jsonb_build_object('process_id', p_process_id));
    END IF;
    IF p_result_code IS NOT NULL AND NOT EXISTS (SELECT 1 FROM process_results_immo WHERE code = p_result_code) THEN
        PERFORM immo_raise('process_result_unknown', 'Unbekanntes Ergebnis des Vorgangs', jsonb_build_object('result_code', p_result_code));
    END IF;
    UPDATE processes_immo SET status_code = 'cancelled', finished_on = CURRENT_DATE, cancelled_reason = p_reason,
           result_code = COALESCE(p_result_code, 'rejected'), updated_by = p_employee, updated_at = now()
     WHERE id = p_process_id AND status_code NOT IN ('done', 'cancelled');
    IF NOT FOUND THEN RETURN; END IF;
    UPDATE process_step_instances_immo SET status_code = 'cancelled', done_at = now()
     WHERE process_id = p_process_id AND is_current AND status_code IN ('open', 'blocked', 'waiting', 'in_progress', 'failed');
    UPDATE deadlines_immo SET status_code = 'cancelled' WHERE process_id = p_process_id AND status_code = 'open';
    FOR v_kid IN SELECT id FROM processes_immo WHERE parent_process_id = p_process_id AND status_code NOT IN ('done', 'cancelled') LOOP
        PERFORM immo_process_cancel(v_kid, 'Elternvorgang abgebrochen: ' || p_reason, p_result_code, p_employee);
    END LOOP;
    PERFORM immo_process_notify_parent(p_process_id);
END
$$;

-- Schritt wiederholen (neue Runde): der Schritt und alle von ihm abhängigen Schritte bekommen eine neue Instanz, die alte bleibt als Verlauf
CREATE OR REPLACE FUNCTION immo_process_repeat_step(p_process_id bigint, p_step_code text, p_reason text, p_employee integer DEFAULT NULL) RETURNS void LANGUAGE plpgsql AS $$
DECLARE v_p processes_immo%ROWTYPE; r record; v_codes text[];
BEGIN
    IF p_reason IS NULL OR length(btrim(p_reason)) < 3 THEN
        PERFORM immo_raise('process_reason_required', 'Wiederholen braucht eine Begründung', jsonb_build_object('step_code', p_step_code));
    END IF;
    SELECT * INTO v_p FROM processes_immo WHERE id = p_process_id FOR UPDATE;
    IF NOT FOUND THEN
        PERFORM immo_raise('not_found', 'Vorgang nicht gefunden', jsonb_build_object('process_id', p_process_id));
    END IF;
    IF v_p.status_code IN ('done', 'cancelled') THEN
        PERFORM immo_raise('process_finished', 'Der Vorgang ist beendet; Nacharbeit läuft als neuer Vorgang', jsonb_build_object('process_id', p_process_id));
    END IF;
    WITH RECURSIVE dep AS (
        SELECT s.code FROM process_template_steps_immo s
         WHERE s.template_code = v_p.template_code AND s.template_version = v_p.template_version AND s.code = p_step_code
        UNION
        SELECT s.code FROM process_template_steps_immo s JOIN dep d ON d.code = ANY (s.depends_on)
         WHERE s.template_code = v_p.template_code AND s.template_version = v_p.template_version)
    SELECT array_agg(code) INTO v_codes FROM dep;
    IF v_codes IS NULL THEN
        PERFORM immo_raise('process_step_not_found', 'Schritt der Vorlage unbekannt', jsonb_build_object('step_code', p_step_code));
    END IF;
    FOR r IN SELECT * FROM process_step_instances_immo WHERE process_id = p_process_id AND is_current AND code = ANY (v_codes) LOOP
        UPDATE process_step_instances_immo SET is_current = false, superseded_reason = p_reason WHERE id = r.id;
        UPDATE deadlines_immo SET status_code = 'cancelled' WHERE process_step_instance_id = r.id AND status_code = 'open';
        INSERT INTO process_step_instances_immo (process_id, template_step_id, step_no, code, iteration, assigned_employee_id, wait_event_code, created_by)
        VALUES (r.process_id, r.template_step_id, r.step_no, r.code, r.iteration + 1, r.assigned_employee_id, r.wait_event_code, p_employee);
    END LOOP;
    UPDATE processes_immo SET context = context - v_codes - '_events', status_code = 'open', updated_by = p_employee, updated_at = now() WHERE id = p_process_id;
    PERFORM immo_process_refresh(p_process_id);
END
$$;

-- Erledigten oder übersprungenen Schritt zurücksetzen (Korrektur eines Versehens, ohne neue Runde): nur solange kein nachfolgender Schritt
-- erledigt ist; der Schritt wird wieder offen, sein Eintrag im Kontext und seine offenen Fristen entfallen, bei Entscheidungen werden die
-- durch den Zweig entfallenen Schritte wieder geöffnet
CREATE OR REPLACE FUNCTION immo_process_reset_step(p_process_id bigint, p_step_code text, p_reason text, p_employee integer DEFAULT NULL) RETURNS void LANGUAGE plpgsql AS $$
DECLARE v_p processes_immo%ROWTYPE; v_i process_step_instances_immo%ROWTYPE; v_s process_template_steps_immo%ROWTYPE; v_other text;
BEGIN
    IF p_reason IS NULL OR length(btrim(p_reason)) < 3 THEN
        PERFORM immo_raise('process_reason_required', 'Zurücksetzen braucht eine Begründung', jsonb_build_object('step_code', p_step_code));
    END IF;
    SELECT * INTO v_p FROM processes_immo WHERE id = p_process_id FOR UPDATE;
    IF NOT FOUND THEN
        PERFORM immo_raise('not_found', 'Vorgang nicht gefunden', jsonb_build_object('process_id', p_process_id));
    END IF;
    IF v_p.status_code IN ('done', 'cancelled') THEN
        PERFORM immo_raise('process_finished', 'Der Vorgang ist beendet; Nacharbeit läuft als neuer Vorgang', jsonb_build_object('process_id', p_process_id));
    END IF;
    SELECT * INTO v_i FROM process_step_instances_immo WHERE process_id = p_process_id AND code = p_step_code AND is_current FOR UPDATE;
    IF NOT FOUND THEN
        PERFORM immo_raise('process_step_not_found', 'Schritt im Vorgang nicht gefunden', jsonb_build_object('process_id', p_process_id, 'step_code', p_step_code));
    END IF;
    IF v_i.status_code NOT IN ('done', 'skipped') THEN
        PERFORM immo_raise('process_step_not_closed', 'Nur erledigte oder übersprungene Schritte lassen sich zurücksetzen', jsonb_build_object('step_code', p_step_code, 'status_code', v_i.status_code));
    END IF;
    IF v_i.sub_process_id IS NOT NULL OR EXISTS (SELECT 1 FROM processes_immo k WHERE k.parent_step_instance_id = v_i.id) THEN
        PERFORM immo_raise('process_step_has_child', 'Der Schritt hat einen Unter-Vorgang; stattdessen eine neue Runde starten', jsonb_build_object('step_code', p_step_code));
    END IF;
    IF EXISTS (SELECT 1 FROM process_step_instances_immo d
                 JOIN process_template_steps_immo ts ON ts.id = d.template_step_id
                WHERE d.process_id = p_process_id AND d.is_current AND d.status_code IN ('done', 'skipped') AND p_step_code = ANY (ts.depends_on)) THEN
        PERFORM immo_raise('process_step_has_followers', 'Nachfolgende Schritte sind schon erledigt; stattdessen eine neue Runde starten', jsonb_build_object('step_code', p_step_code));
    END IF;
    SELECT * INTO v_s FROM process_template_steps_immo WHERE id = v_i.template_step_id;
    UPDATE process_step_instances_immo SET status_code = 'open', done_on = NULL, done_at = NULL, done_by = NULL, result = NULL, input = NULL, decision_code = NULL,
           skipped_reason = NULL, skipped_by = NULL, skipped_at = NULL, note = COALESCE(note || E'\n', '') || 'Zurückgesetzt: ' || p_reason
     WHERE id = v_i.id;
    UPDATE deadlines_immo SET status_code = 'cancelled' WHERE process_step_instance_id = v_i.id AND status_code = 'open';
    IF v_s.next_rules IS NOT NULL THEN
        FOR v_other IN SELECT DISTINCT value FROM jsonb_each_text(v_s.next_rules) WHERE value NOT LIKE '@%' LOOP
            UPDATE process_step_instances_immo SET status_code = 'open', done_at = NULL
             WHERE process_id = p_process_id AND is_current AND code = v_other AND status_code = 'not_applicable';
        END LOOP;
    END IF;
    UPDATE processes_immo SET context = context - p_step_code, updated_by = p_employee, updated_at = now() WHERE id = p_process_id;
    PERFORM immo_process_refresh(p_process_id);
END
$$;

-- Ereignis melden: weckt Schritte, die darauf warten (gleicher Vorgangsbaum, gleiches Objekt oder gleicher Vertrag); Ereignisse vor dem
-- Erreichen des Schritts bleiben im Kontext gespeichert. Mit p_employee werden nur sichtbare Vorgänge geweckt.
CREATE OR REPLACE FUNCTION immo_process_signal(
    p_event text, p_entity_type text DEFAULT NULL, p_entity_id bigint DEFAULT NULL, p_payload jsonb DEFAULT '{}'::jsonb,
    p_origin_process bigint DEFAULT NULL, p_employee integer DEFAULT NULL
) RETURNS integer LANGUAGE plpgsql AS $$
DECLARE v_root bigint; r record; v_cnt integer := 0;
BEGIN
    IF p_origin_process IS NOT NULL THEN
        WITH RECURSIVE up AS (SELECT id, parent_process_id FROM processes_immo WHERE id = p_origin_process
                              UNION ALL SELECT p.id, p.parent_process_id FROM processes_immo p JOIN up ON p.id = up.parent_process_id)
        SELECT id INTO v_root FROM up WHERE parent_process_id IS NULL;
    END IF;
    FOR r IN
        WITH RECURSIVE tree AS (SELECT id FROM processes_immo WHERE id = v_root UNION ALL SELECT p.id FROM processes_immo p JOIN tree t ON p.parent_process_id = t.id)
        SELECT p.id, p.owner_id, p.building_id FROM processes_immo p
         WHERE p.status_code NOT IN ('done', 'cancelled')
           AND EXISTS (SELECT 1 FROM process_template_steps_immo s WHERE s.template_code = p.template_code AND s.template_version = p.template_version AND s.wait_event_code = p_event)
           AND (p.id IN (SELECT id FROM tree)
                OR (p_entity_type IS NOT NULL AND ((p.entity_type = p_entity_type AND p.entity_id = p_entity_id) OR (p_entity_type = 'contract' AND p.contract_id = p_entity_id)))) LOOP
        IF p_employee IS NOT NULL AND NOT immo_process_visible(r.owner_id, r.building_id, p_employee) THEN
            CONTINUE;
        END IF;
        UPDATE processes_immo SET context = jsonb_set(context, '{_events}', COALESCE(context -> '_events', '{}'::jsonb)
               || jsonb_build_object(p_event, COALESCE(p_payload, '{}'::jsonb) || jsonb_build_object('signalled_at', now())), true)
         WHERE id = r.id;
        PERFORM immo_process_refresh(r.id);
        v_cnt := v_cnt + 1;
    END LOOP;
    RETURN v_cnt;
END
$$;

-- Täglich (Cron): Torschritte und Wiedervorlagen, deren Frist abgelaufen ist, abschließen (z. B. Mindestfrist vor der Beurkundung)
CREATE OR REPLACE FUNCTION immo_process_wake_due(p_today date DEFAULT CURRENT_DATE) RETURNS integer LANGUAGE plpgsql AS $$
DECLARE r record; v_cnt integer := 0;
BEGIN
    FOR r IN SELECT i.id, i.process_id FROM process_step_instances_immo i JOIN processes_immo p ON p.id = i.process_id
              WHERE i.is_current AND i.status_code = 'waiting' AND i.wait_until IS NOT NULL AND i.wait_until <= p_today
                AND p.status_code NOT IN ('done', 'cancelled') ORDER BY i.wait_until, i.id LOOP
        UPDATE process_step_instances_immo SET status_code = 'done', done_on = p_today, done_at = now() WHERE id = r.id;
        UPDATE deadlines_immo SET status_code = 'done', done_on = p_today WHERE process_step_instance_id = r.id AND status_code = 'open';
        PERFORM immo_process_refresh(r.process_id);
        v_cnt := v_cnt + 1;
    END LOOP;
    RETURN v_cnt;
END
$$;

-- ---------------------------------------------------------------------------
-- Sichten des Vorgangs-Cockpits
-- ---------------------------------------------------------------------------

-- Fortschritt je Vorgang (nur aktuelle Runde der Schritte)
DROP VIEW IF EXISTS immo_process_progress_v CASCADE;

CREATE VIEW immo_process_progress_v AS
SELECT p.id AS process_id, p.template_code, p.template_version, p.name, p.owner_id, p.building_id, p.entity_type, p.entity_id, p.status_code,
       p.result_code, p.due_on, p.assigned_employee_id, p.parent_process_id,
       count(*) FILTER (WHERE s.is_mandatory) AS steps_mandatory,
       count(*) FILTER (WHERE s.is_mandatory AND st.is_done) AS steps_done,
       round(100.0 * count(*) FILTER (WHERE s.is_mandatory AND st.is_done) / NULLIF(count(*) FILTER (WHERE s.is_mandatory), 0), 0) AS percent_done,
       (SELECT i2.code FROM process_step_instances_immo i2 JOIN process_step_statuses_immo st2 ON st2.code = i2.status_code
         WHERE i2.process_id = p.id AND i2.is_current AND NOT st2.is_done ORDER BY i2.step_no LIMIT 1) AS next_step_code,
       (p.due_on IS NOT NULL AND p.due_on < CURRENT_DATE AND p.finished_on IS NULL) AS is_overdue
  FROM processes_immo p
  JOIN process_step_instances_immo i ON i.process_id = p.id AND i.is_current
  JOIN process_template_steps_immo s ON s.id = i.template_step_id
  JOIN process_step_statuses_immo st ON st.code = i.status_code
 GROUP BY p.id;

-- Schritte, die jemand erledigen muss (Grundlage von "Heute zu tun"): offen, Voraussetzungen erfüllt, Bedingung trifft zu, Vorgang aktiv
DROP VIEW IF EXISTS immo_process_todo_v CASCADE;

CREATE VIEW immo_process_todo_v AS
SELECT i.id AS step_instance_id, p.id AS process_id, p.name AS process_name, p.template_code, p.entity_type, p.entity_id, p.owner_id, p.building_id,
       i.code AS step_code, i.step_no, s.name AS step_name, s.step_kind_code, s.is_mandatory, s.assignee_role_code, i.status_code,
       COALESCE(i.due_on, p.due_on) AS due_on, COALESCE(i.assigned_employee_id, p.assigned_employee_id) AS employee_id,
       p.priority_code,
       immo_process_deps_done(p.id, s.depends_on, s.depends_any) AND immo_process_cond(p.context, s.applies_when) AS is_ready
  FROM process_step_instances_immo i
  JOIN processes_immo p ON p.id = i.process_id
  JOIN process_statuses_immo ps ON ps.code = p.status_code AND ps.is_active
  JOIN process_template_steps_immo s ON s.id = i.template_step_id
 WHERE i.is_current AND i.status_code IN ('open', 'in_progress', 'failed') AND s.step_kind_code NOT IN ('deadline', 'wait_external')
   AND NOT (s.step_kind_code = 'sub_process' AND s.auto_start_sub AND i.status_code = 'open');

-- Qualitätssicht: Verweise der Schrittvorlagen ohne Ziel (Prüfregel, Formular, Schreibenvorlage, SQL-Funktion, Unter-Vorlage).
-- Solche Schritte laufen als manuelle Bestätigung; vor der Freigabe einer Vorlage sind sie zu liefern.
DROP VIEW IF EXISTS immo_process_unresolved_refs_v CASCADE;

CREATE VIEW immo_process_unresolved_refs_v AS
SELECT s.template_code, s.template_version, s.code AS step_code, 'rule_code'::text AS ref_kind, s.rule_code AS ref_value
  FROM process_template_steps_immo s
 WHERE s.rule_code IS NOT NULL AND NOT EXISTS (SELECT 1 FROM compliance_rules_immo r WHERE r.code = s.rule_code)
UNION ALL
SELECT s.template_code, s.template_version, s.code, 'form_code', s.form_code
  FROM process_template_steps_immo s
 WHERE s.form_code IS NOT NULL AND NOT EXISTS (SELECT 1 FROM form_definitions_immo f WHERE f.code = s.form_code)
UNION ALL
SELECT s.template_code, s.template_version, s.code, 'letter_template_code', s.letter_template_code
  FROM process_template_steps_immo s
 WHERE s.letter_template_code IS NOT NULL AND NOT EXISTS (SELECT 1 FROM letter_templates_immo l WHERE l.code = s.letter_template_code)
UNION ALL
SELECT s.template_code, s.template_version, s.code, 'target_function', s.target_function
  FROM process_template_steps_immo s
 WHERE s.target_function IS NOT NULL AND NOT EXISTS (SELECT 1 FROM pg_proc p WHERE p.proname = s.target_function)
UNION ALL
SELECT s.template_code, s.template_version, s.code, 'sub_template_code', s.sub_template_code
  FROM process_template_steps_immo s
 WHERE s.sub_template_code IS NOT NULL AND NOT EXISTS (SELECT 1 FROM process_templates_immo t WHERE t.code = s.sub_template_code);

-- ---------------------------------------------------------------------------
-- Verjährung und Periodenabschluss (Forderungen, Festschreibung)
-- ---------------------------------------------------------------------------

-- Verjährungsende einer Forderung aus der Regel in limitation_rules_immo (Daten, mit Quelle). Hemmung und Neubeginn (§§ 203 ff. BGB)
-- sind nicht abgebildet; das Ergebnis ist ein Vorschlag. start_rule year_end = Beginn mit Ablauf des Jahres (§ 199 BGB), sonst Ereignistag.
CREATE OR REPLACE FUNCTION immo_claim_limitation_end(p_rule_code text, p_basis_on date) RETURNS date LANGUAGE plpgsql STABLE AS $$
DECLARE r limitation_rules_immo%ROWTYPE; d date;
BEGIN
    SELECT * INTO r FROM limitation_rules_immo WHERE code = p_rule_code AND active;
    IF NOT FOUND OR p_basis_on IS NULL THEN RETURN NULL; END IF;
    IF r.start_rule = 'year_end' THEN
        d := make_date(extract(year FROM p_basis_on)::int, 12, 31);
    ELSE
        d := p_basis_on;
    END IF;
    RETURN (d::timestamp + make_interval(years => COALESCE(r.years, 0), months => COALESCE(r.months, 0)))::date;
END
$$;

-- Ist der Zeitraum für den Eigentümer festgeschrieben? Buchungen und Änderungen dort sind zu verweigern (Schalter ledger_settings_immo.enforce_period_lock)
CREATE OR REPLACE FUNCTION immo_period_is_closed(p_owner_id integer, p_on date) RETURNS boolean LANGUAGE sql STABLE AS $$
    SELECT EXISTS (SELECT 1 FROM period_closings_immo
                    WHERE owner_id = p_owner_id AND status_code = 'closed' AND p_on BETWEEN period_from AND period_to)
$$;

-- Wiedereröffnung eines festgeschriebenen Zeitraums, nur mit Begründung (mindestens 10 Zeichen)
CREATE OR REPLACE FUNCTION immo_period_reopen(p_closing_id integer, p_reason text, p_employee integer DEFAULT NULL) RETURNS void LANGUAGE plpgsql AS $$
DECLARE v_owner integer;
BEGIN
    SELECT owner_id INTO v_owner FROM period_closings_immo WHERE id = p_closing_id;
    IF NOT FOUND OR NOT immo_owner_visible(v_owner, p_employee) THEN
        PERFORM immo_raise('not_found', 'Periodenabschluss nicht gefunden', jsonb_build_object('closing_id', p_closing_id));
    END IF;
    IF p_reason IS NULL OR length(btrim(p_reason)) < 10 THEN
        PERFORM immo_raise('process_reason_required', 'Die Wiedereröffnung braucht eine Begründung (mindestens 10 Zeichen)', jsonb_build_object('closing_id', p_closing_id));
    END IF;
    UPDATE period_closings_immo SET status_code = 'reopened', reopened_on = CURRENT_DATE, reopen_reason = p_reason, reopened_by = p_employee, updated_at = now()
     WHERE id = p_closing_id AND status_code = 'closed';
    IF NOT FOUND THEN
        PERFORM immo_raise('period_not_closed', 'Der Periodenabschluss ist nicht festgeschrieben', jsonb_build_object('closing_id', p_closing_id));
    END IF;
END
$$;

-- ---------------------------------------------------------------------------
-- Einstiege für immo_api (jsonb nach jsonb, Sichtbarkeitsprüfung, einheitliche Rückgabe)
-- ---------------------------------------------------------------------------

-- Pflichtangabe als Text lesen
CREATE OR REPLACE FUNCTION immo_process_arg(p_payload jsonb, p_key text, p_required boolean DEFAULT true) RETURNS text LANGUAGE plpgsql STABLE AS $$
DECLARE v text := NULLIF(btrim(p_payload ->> p_key), '');
BEGIN
    IF v IS NULL AND p_required THEN
        PERFORM immo_raise('invalid_input', 'Pflichtangabe fehlt', jsonb_build_object('field', p_key));
    END IF;
    RETURN v;
END
$$;

-- Pflichtangabe als Ganzzahl lesen
CREATE OR REPLACE FUNCTION immo_process_arg_int(p_payload jsonb, p_key text, p_required boolean DEFAULT true) RETURNS bigint LANGUAGE plpgsql STABLE AS $$
DECLARE v text := immo_process_arg(p_payload, p_key, p_required);
BEGIN
    RETURN v::bigint;
EXCEPTION WHEN invalid_text_representation OR numeric_value_out_of_range THEN
    PERFORM immo_raise('invalid_input', 'Keine gültige Zahl', jsonb_build_object('field', p_key));
    RETURN NULL;
END
$$;

-- Vorgang mit Fortschritt als Antwort
CREATE OR REPLACE FUNCTION immo_process_view(p_process_id bigint) RETURNS jsonb LANGUAGE sql STABLE AS $$
    SELECT COALESCE((SELECT to_jsonb(v) FROM immo_process_progress_v v WHERE v.process_id = p_process_id),
                    (SELECT jsonb_build_object('process_id', p.id, 'status_code', p.status_code, 'result_code', p.result_code) FROM processes_immo p WHERE p.id = p_process_id))
$$;

-- API: Vorgang starten {template_code, entity_type, entity_id, owner_id?, context?, name?, dedupe_key?, trigger_kind?}
CREATE OR REPLACE FUNCTION immo_process_start(p_payload jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE v_emp integer := immo_process_employee(); v_id bigint;
BEGIN
    v_id := immo_process_start(
        immo_process_arg(p_payload, 'template_code'), immo_process_arg(p_payload, 'entity_type'), immo_process_arg_int(p_payload, 'entity_id'),
        immo_process_arg_int(p_payload, 'owner_id', false)::integer, COALESCE(p_payload -> 'context', '{}'::jsonb), v_emp,
        COALESCE(immo_process_arg(p_payload, 'trigger_kind', false), 'manual'), immo_process_arg(p_payload, 'name', false),
        immo_process_arg(p_payload, 'dedupe_key', false), NULL, NULL);
    RETURN immo_ok(jsonb_build_object('process_id', v_id, 'process', immo_process_view(v_id)));
END
$$;

-- API: Schritt erledigen {process_id, step_code, input?, result?, decision?}
CREATE OR REPLACE FUNCTION immo_process_complete_step(p_payload jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE v_emp integer := immo_process_employee(); v_id bigint := immo_process_arg_int(p_payload, 'process_id');
BEGIN
    PERFORM immo_process_assert_visible(v_id, v_emp);
    PERFORM immo_process_complete_step(v_id, immo_process_arg(p_payload, 'step_code'), p_payload -> 'input', p_payload -> 'result',
                                       immo_process_arg(p_payload, 'decision', false), v_emp);
    RETURN immo_ok(jsonb_build_object('process_id', v_id, 'process', immo_process_view(v_id)));
END
$$;

-- API: Unter-Vorgang aus einem Schritt starten {process_id, step_code}
CREATE OR REPLACE FUNCTION immo_process_start_sub(p_payload jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE v_emp integer := immo_process_employee(); v_id bigint := immo_process_arg_int(p_payload, 'process_id'); v_child bigint;
BEGIN
    PERFORM immo_process_assert_visible(v_id, v_emp);
    v_child := immo_process_start_sub(v_id, immo_process_arg(p_payload, 'step_code'), v_emp);
    RETURN immo_ok(jsonb_build_object('process_id', v_id, 'sub_process_id', v_child, 'process', immo_process_view(v_id)));
END
$$;

-- API: Schritt überspringen {process_id, step_code, reason}
CREATE OR REPLACE FUNCTION immo_process_skip_step(p_payload jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE v_emp integer := immo_process_employee(); v_id bigint := immo_process_arg_int(p_payload, 'process_id');
BEGIN
    PERFORM immo_process_assert_visible(v_id, v_emp);
    PERFORM immo_process_skip_step(v_id, immo_process_arg(p_payload, 'step_code'), p_payload ->> 'reason', v_emp);
    RETURN immo_ok(jsonb_build_object('process_id', v_id, 'process', immo_process_view(v_id)));
END
$$;

-- API: Schritt zurücksetzen {process_id, step_code, reason}
CREATE OR REPLACE FUNCTION immo_process_reset_step(p_payload jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE v_emp integer := immo_process_employee(); v_id bigint := immo_process_arg_int(p_payload, 'process_id');
BEGIN
    PERFORM immo_process_assert_visible(v_id, v_emp);
    PERFORM immo_process_reset_step(v_id, immo_process_arg(p_payload, 'step_code'), p_payload ->> 'reason', v_emp);
    RETURN immo_ok(jsonb_build_object('process_id', v_id, 'process', immo_process_view(v_id)));
END
$$;

-- API: neue Runde ab einem Schritt {process_id, step_code, reason}
CREATE OR REPLACE FUNCTION immo_process_repeat_step(p_payload jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE v_emp integer := immo_process_employee(); v_id bigint := immo_process_arg_int(p_payload, 'process_id');
BEGIN
    PERFORM immo_process_assert_visible(v_id, v_emp);
    PERFORM immo_process_repeat_step(v_id, immo_process_arg(p_payload, 'step_code'), p_payload ->> 'reason', v_emp);
    RETURN immo_ok(jsonb_build_object('process_id', v_id, 'process', immo_process_view(v_id)));
END
$$;

-- API: Vorgang abbrechen {process_id, reason, result_code?}
CREATE OR REPLACE FUNCTION immo_process_cancel(p_payload jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE v_emp integer := immo_process_employee(); v_id bigint := immo_process_arg_int(p_payload, 'process_id');
BEGIN
    PERFORM immo_process_assert_visible(v_id, v_emp);
    PERFORM immo_process_cancel(v_id, p_payload ->> 'reason', COALESCE(immo_process_arg(p_payload, 'result_code', false), 'rejected'), v_emp);
    RETURN immo_ok(jsonb_build_object('process_id', v_id, 'process', immo_process_view(v_id)));
END
$$;

-- API: Ereignis melden {event, entity_type?, entity_id?, payload?}; weckt nur Vorgänge, die der Benutzer sehen darf
CREATE OR REPLACE FUNCTION immo_process_signal(p_payload jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE v_emp integer := immo_process_employee(); v_cnt integer;
BEGIN
    v_cnt := immo_process_signal(immo_process_arg(p_payload, 'event'), immo_process_arg(p_payload, 'entity_type', false),
                                 immo_process_arg_int(p_payload, 'entity_id', false), COALESCE(p_payload -> 'payload', '{}'::jsonb), NULL, v_emp);
    RETURN immo_ok(jsonb_build_object('woken', v_cnt));
END
$$;

-- API: ein Vorgang mit Schritten (aktuelle Runde und Verlauf), Unter-Vorgängen und Fristen {process_id}
CREATE OR REPLACE FUNCTION immo_process_get(p_payload jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
DECLARE v_emp integer := immo_process_employee(); v_p processes_immo%ROWTYPE;
BEGIN
    v_p := immo_process_assert_visible(immo_process_arg_int(p_payload, 'process_id'), v_emp);
    RETURN immo_ok(jsonb_build_object(
        'process', to_jsonb(v_p) - 'context',
        'context', v_p.context,
        'progress', immo_process_view(v_p.id),
        'steps', COALESCE((SELECT jsonb_agg(jsonb_build_object(
                    'id', i.id, 'step_no', i.step_no, 'code', i.code, 'name', s.name, 'step_kind_code', s.step_kind_code, 'is_mandatory', s.is_mandatory,
                    'status_code', i.status_code, 'iteration', i.iteration, 'is_current', i.is_current, 'due_on', i.due_on, 'wait_until', i.wait_until,
                    'decision_code', i.decision_code, 'done_on', i.done_on, 'skipped_reason', i.skipped_reason, 'sub_process_id', i.sub_process_id,
                    'legal_ref', s.legal_ref) ORDER BY i.step_no, i.iteration)
                  FROM process_step_instances_immo i JOIN process_template_steps_immo s ON s.id = i.template_step_id WHERE i.process_id = v_p.id), '[]'::jsonb),
        'children', COALESCE((SELECT jsonb_agg(immo_process_view(k.id) ORDER BY k.id) FROM processes_immo k WHERE k.parent_process_id = v_p.id), '[]'::jsonb),
        'deadlines', COALESCE((SELECT jsonb_agg(jsonb_build_object('id', d.id, 'title', d.title, 'due_on', d.due_on, 'status_code', d.status_code,
                    'deadline_type_code', d.deadline_type_code, 'legal_basis', d.legal_basis) ORDER BY d.due_on, d.id)
                  FROM deadlines_immo d WHERE d.process_id = v_p.id), '[]'::jsonb)));
END
$$;

-- API: Vorgänge auflisten {status_code?, template_code?, entity_type?, entity_id?, only_open?, limit?}; nur sichtbare Vorgänge
CREATE OR REPLACE FUNCTION immo_process_list(p_payload jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
DECLARE v_emp integer := immo_process_employee(); v_limit integer := LEAST(COALESCE(immo_process_arg_int(p_payload, 'limit', false), 100), 500); v_rows jsonb;
BEGIN
    SELECT COALESCE(jsonb_agg(to_jsonb(v) ORDER BY v.is_overdue DESC, v.due_on NULLS LAST, v.process_id), '[]'::jsonb) INTO v_rows
      FROM (SELECT * FROM immo_process_progress_v g
             WHERE immo_process_visible(g.owner_id, g.building_id, v_emp)
               AND (immo_process_arg(p_payload, 'status_code', false) IS NULL OR g.status_code = p_payload ->> 'status_code')
               AND (immo_process_arg(p_payload, 'template_code', false) IS NULL OR g.template_code = p_payload ->> 'template_code')
               AND (immo_process_arg(p_payload, 'entity_type', false) IS NULL OR g.entity_type = p_payload ->> 'entity_type')
               AND (immo_process_arg_int(p_payload, 'entity_id', false) IS NULL OR g.entity_id = (p_payload ->> 'entity_id')::bigint)
               AND (NOT COALESCE((p_payload ->> 'only_open')::boolean, false) OR g.status_code NOT IN ('done', 'cancelled'))
             ORDER BY g.process_id DESC LIMIT v_limit) v;
    RETURN immo_ok(jsonb_build_object('processes', v_rows));
END
$$;

-- API: "Heute zu tun" je Benutzer {employee_id?, include_unassigned?, due_until?, limit?}. Enthalten: bereite offene Schritte, die dem Benutzer
-- zugewiesen sind (Schritt oder Vorgang) oder seiner Rolle in user_scopes_immo entsprechen; überfällige zuerst. Nur sichtbare Vorgänge.
CREATE OR REPLACE FUNCTION immo_process_today(p_payload jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
DECLARE
    v_emp integer := COALESCE(immo_process_arg_int(p_payload, 'employee_id', false)::integer, immo_process_employee());
    v_unassigned boolean := COALESCE((p_payload ->> 'include_unassigned')::boolean, false);
    v_until date := COALESCE((p_payload ->> 'due_until')::date, NULL);
    v_limit integer := LEAST(COALESCE(immo_process_arg_int(p_payload, 'limit', false), 200), 1000);
    v_rows jsonb; v_over integer;
BEGIN
    IF immo_process_employee() IS NOT NULL AND v_emp IS DISTINCT FROM immo_process_employee()
       AND NOT immo_process_visible(NULL, NULL, immo_process_employee()) THEN
        PERFORM immo_raise('forbidden', 'Die Liste eines anderen Benutzers darf nur ein Benutzer ohne Einschränkung abrufen', NULL);
    END IF;
    WITH t AS (
        SELECT v.*, CASE WHEN v.due_on IS NOT NULL AND v.due_on < CURRENT_DATE THEN CURRENT_DATE - v.due_on ELSE 0 END AS overdue_days
          FROM immo_process_todo_v v
         WHERE v.is_ready AND immo_process_visible(v.owner_id, v.building_id, v_emp)
           AND (v.employee_id = v_emp
                OR (v.employee_id IS NULL AND v.assignee_role_code IS NOT NULL AND EXISTS (
                        SELECT 1 FROM user_scopes_immo s WHERE s.employee_id = v_emp AND s.role_code = v.assignee_role_code
                           AND s.valid_from <= CURRENT_DATE AND (s.valid_to IS NULL OR s.valid_to >= CURRENT_DATE)))
                OR (v.employee_id IS NULL AND v_unassigned))
           AND (v_until IS NULL OR v.due_on IS NULL OR v.due_on <= v_until)
    ), lim AS (SELECT * FROM t ORDER BY overdue_days DESC, due_on NULLS LAST, process_id, step_no LIMIT v_limit)
    SELECT COALESCE(jsonb_agg(to_jsonb(lim) - 'is_ready' - 'building_id' ORDER BY overdue_days DESC, due_on NULLS LAST, process_id, step_no), '[]'::jsonb),
           count(*) FILTER (WHERE overdue_days > 0)
      INTO v_rows, v_over FROM lim;
    RETURN immo_ok(jsonb_build_object('employee_id', v_emp, 'items', v_rows, 'overdue', v_over));
END
$$;

-- API: Verweise der Vorlagen ohne Ziel (Prüfregel, Formular, Schreibenvorlage, Funktion) als Zahl je Art und Liste {template_code?, only_counts?}
CREATE OR REPLACE FUNCTION immo_process_unresolved_refs(p_payload jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
DECLARE v_counts jsonb; v_rows jsonb := '[]'::jsonb; v_code text := immo_process_arg(p_payload, 'template_code', false);
BEGIN
    SELECT COALESCE(jsonb_object_agg(ref_kind, n), '{}'::jsonb) INTO v_counts
      FROM (SELECT ref_kind, count(*) AS n FROM immo_process_unresolved_refs_v WHERE v_code IS NULL OR template_code = v_code GROUP BY ref_kind) c;
    IF NOT COALESCE((p_payload ->> 'only_counts')::boolean, false) THEN
        SELECT COALESCE(jsonb_agg(to_jsonb(u) ORDER BY u.template_code, u.template_version, u.step_code), '[]'::jsonb) INTO v_rows
          FROM immo_process_unresolved_refs_v u WHERE v_code IS NULL OR u.template_code = v_code;
    END IF;
    RETURN immo_ok(jsonb_build_object('counts', v_counts, 'total', (SELECT COALESCE(sum(value::int), 0) FROM jsonb_each_text(v_counts)), 'refs', v_rows));
END
$$;

-- API: Verjährungsvorschlag einer Forderung {claim_id, apply?} oder frei {rule_code, basis_on}. Nur ein Vorschlag (Hemmung und Neubeginn
-- nach §§ 203 ff. BGB sind nicht abgebildet); mit apply = true wird claims_immo.limitation_ends_on gesetzt und die Fristart gemerkt.
CREATE OR REPLACE FUNCTION immo_claim_limitation_propose(p_payload jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE
    v_emp integer := immo_process_employee(); v_claim claims_immo%ROWTYPE; v_rule text; v_basis date; v_end date; v_owner integer; v_rule_row limitation_rules_immo%ROWTYPE;
BEGIN
    IF immo_process_arg_int(p_payload, 'claim_id', false) IS NOT NULL THEN
        SELECT * INTO v_claim FROM claims_immo WHERE id = (p_payload ->> 'claim_id')::bigint;
        IF NOT FOUND THEN
            PERFORM immo_raise('not_found', 'Forderung nicht gefunden', jsonb_build_object('claim_id', p_payload ->> 'claim_id'));
        END IF;
        v_owner := COALESCE(v_claim.owner_id, (SELECT c.owner_id FROM contracts_immo c WHERE c.id = v_claim.contract_id),
                            (SELECT a.owner_id FROM acquisitions_immo a WHERE a.id = v_claim.acquisition_id));
        IF NOT immo_process_visible(v_owner, NULL, v_emp) THEN
            PERFORM immo_raise('not_found', 'Forderung nicht gefunden', jsonb_build_object('claim_id', p_payload ->> 'claim_id'));
        END IF;
        v_rule := COALESCE(immo_process_arg(p_payload, 'rule_code', false), v_claim.limitation_rule_code);
        v_basis := COALESCE((p_payload ->> 'basis_on')::date, v_claim.limitation_basis_on, v_claim.arose_on);
    ELSE
        v_rule := immo_process_arg(p_payload, 'rule_code');
        v_basis := (immo_process_arg(p_payload, 'basis_on'))::date;
    END IF;
    IF v_rule IS NULL OR v_basis IS NULL THEN
        PERFORM immo_raise('invalid_input', 'Für den Vorschlag fehlen Regel oder Bezugsdatum', jsonb_build_object('rule_code', v_rule, 'basis_on', v_basis));
    END IF;
    SELECT * INTO v_rule_row FROM limitation_rules_immo WHERE code = v_rule AND active;
    IF NOT FOUND THEN
        PERFORM immo_raise('not_found', 'Verjährungsregel nicht gefunden', jsonb_build_object('rule_code', v_rule));
    END IF;
    v_end := immo_claim_limitation_end(v_rule, v_basis);
    IF v_claim.id IS NOT NULL AND COALESCE((p_payload ->> 'apply')::boolean, false) THEN
        UPDATE claims_immo SET limitation_rule_code = v_rule, limitation_basis_on = v_basis, limitation_ends_on = v_end, updated_at = now(), updated_by = v_emp
         WHERE id = v_claim.id;
    END IF;
    RETURN immo_ok(jsonb_build_object('claim_id', v_claim.id, 'rule_code', v_rule, 'rule_name', v_rule_row.name, 'legal_ref', v_rule_row.legal_ref,
        'basis_on', v_basis, 'limitation_ends_on', v_end, 'applied', v_claim.id IS NOT NULL AND COALESCE((p_payload ->> 'apply')::boolean, false),
        'is_suggestion', true, 'hint', 'Vorschlag: Hemmung und Neubeginn der Verjährung (§§ 203 ff. BGB) sind nicht berücksichtigt'));
END
$$;

-- API: Periodenabschluss wiedereröffnen {closing_id, reason}
CREATE OR REPLACE FUNCTION immo_period_reopen(p_payload jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE v_id integer := immo_process_arg_int(p_payload, 'closing_id')::integer;
BEGIN
    PERFORM immo_period_reopen(v_id, p_payload ->> 'reason', immo_process_employee());
    RETURN immo_ok(jsonb_build_object('closing_id', v_id, 'status_code', (SELECT status_code FROM period_closings_immo WHERE id = v_id)));
END
$$;

-- ---------------------------------------------------------------------------
-- Kommentare der Funktionen und Sichten
-- ---------------------------------------------------------------------------
COMMENT ON FUNCTION immo_process_employee(integer) IS 'Immo: Benutzer der Sitzung (oserp.employee_id aus immo_api); ein ausdrücklich übergebener Wert gewinnt';
COMMENT ON FUNCTION immo_process_visible(integer, integer, integer) IS 'Immo: Sichtbarkeit eines Vorgangs über Eigentümer und Haus (immo_owner_visible, immo_building_visible); ohne Eigentümer und Haus nur für Benutzer ohne Einschränkung';
COMMENT ON FUNCTION immo_process_assert_visible(bigint, integer) IS 'Immo: lädt einen Vorgang und wirft IMMO_NOT_FOUND, wenn er fehlt oder der Benutzer ihn nicht sehen darf';
COMMENT ON FUNCTION immo_process_scope(text, bigint) IS 'Immo: Bezug eines Objekts (Eigentümer, Haus, Grundstück, Einheit, Vertrag, Person, Erwerb) aus der Zeile des Entitätstyps; fehlende Teile werden abgeleitet; wirft IMMO_NOT_FOUND bei unbekanntem Typ oder Objekt';
COMMENT ON FUNCTION immo_process_cond(jsonb, jsonb) IS 'Immo: wertet eine Bedingung (jsonb) gegen den Vorgangskontext aus (eq, ne, gt, ge, lt, le, in, exists, all, any, not); Bedingungen der Vorlagen sind Daten';
COMMENT ON FUNCTION immo_process_region(text) IS 'Immo: löst ein Gebietskürzel (BB) oder einen Gebietscode (DE-BB) gegen regions_immo auf; NULL, wenn unbekannt';
COMMENT ON FUNCTION immo_is_workday(date, text, boolean) IS 'Immo: ist der Tag ein Werktag? Samstag nur auf Wunsch; Feiertage aus public_holidays_immo für das Gebiet und alle übergeordneten Gebiete (ohne Gebiet: Wurzelgebiete)';
COMMENT ON FUNCTION immo_deadline_compute(date, text, text) IS 'Immo: berechnet das Fristende aus Anker und Regel (deadline_rules_immo); § 188 Abs. 2 und 3 BGB, Verschiebung nach § 193 BGB; Ergebnis ist ein Vorschlag, die Rechtsprüfung bleibt beim Benutzer';
COMMENT ON FUNCTION immo_process_anchor(bigint, text) IS 'Immo: liest den Anker einer Frist aus dem Vorgang (process.started oder <schritt>.result.<schlüssel>); NULL, solange der Anker fehlt';
COMMENT ON FUNCTION immo_process_deps_done(bigint, text[], boolean) IS 'Immo: sind die Voraussetzungen eines Schritts erfüllt? Freiwillige Schritte blockieren nicht; bei depends_any genügt eine erledigte Voraussetzung';
COMMENT ON FUNCTION immo_process_finish(bigint, text) IS 'Immo: beendet einen Vorgang (Ergebnis, Abbruch der Unter-Vorgänge, offene Schritte entfallen) und meldet das Ergebnis dem Elternschritt';
COMMENT ON FUNCTION immo_process_child_result(bigint, jsonb) IS 'Immo: Ergebnis eines Unter-Vorgangs nach der result_map des Elternschritts';
COMMENT ON FUNCTION immo_process_notify_parent(bigint) IS 'Immo: führt den Elternschritt nach, wenn ein Unter-Vorgang endet (Ergebnis in den Kontext, Folgeaktion on_child_result, bei Schritten je Mieter erst nach dem letzten Kind)';
COMMENT ON FUNCTION immo_process_refresh(bigint) IS 'Immo: zieht den Vorgang nach (Bedingungen, Fristen aus Ankern, Unter-Vorgänge, Ereignisse, Abschluss); wiederholt, bis sich nichts mehr ändert';
COMMENT ON FUNCTION immo_process_start(text, text, bigint, integer, jsonb, integer, text, text, text, bigint, bigint) IS 'Immo: startet einen Vorgang aus der neuesten gültigen Fassung einer Vorlage (auch als Unter-Vorgang); legt alle Schrittinstanzen an; prüft Sichtbarkeit des Objekts';
COMMENT ON FUNCTION immo_process_complete_step(bigint, text, jsonb, jsonb, text, integer) IS 'Immo: schließt einen Schritt ab, schreibt Eingabe, Ergebnis und Entscheidung in den Kontext, verzweigt (auch Ende, Abbruch, Wiederholung) und zieht den Vorgang nach';
COMMENT ON FUNCTION immo_process_skip_step(bigint, text, text, integer) IS 'Immo: überspringt einen Schritt, nur mit Begründung (IMMO_PROCESS_REASON_REQUIRED)';
COMMENT ON FUNCTION immo_process_start_sub(bigint, text, integer) IS 'Immo: startet den Unter-Vorgang eines Schritts der Art sub_process (Zielobjekt aus target_entity, ein Kind je Element bei for_each_path)';
COMMENT ON FUNCTION immo_process_cancel(bigint, text, text, integer) IS 'Immo: bricht einen Vorgang ab (Begründung Pflicht), schließt Fristen und Unter-Vorgänge und meldet das Ergebnis dem Elternschritt';
COMMENT ON FUNCTION immo_process_repeat_step(bigint, text, text, integer) IS 'Immo: neue Runde ab einem Schritt (Nachverhandlung, Korrektur, Widerspruch); alte Instanzen bleiben als Verlauf (is_current = false)';
COMMENT ON FUNCTION immo_process_reset_step(bigint, text, text, integer) IS 'Immo: setzt einen erledigten oder übersprungenen Schritt zurück, solange kein Nachfolger erledigt ist; Begründung Pflicht';
COMMENT ON FUNCTION immo_process_signal(text, text, bigint, jsonb, bigint, integer) IS 'Immo: meldet ein Ereignis (z. B. settlement.delivered, handback.done) an wartende Schritte; Aufrufer sind Schritte mit emits_event_code und Fachfunktionen (Versand, Abrechnung, Zahlung)';
COMMENT ON FUNCTION immo_process_wake_due(date) IS 'Immo: Taktgeber (täglich per Cron) für Torschritte und Wiedervorlagen mit abgelaufener Frist; beendet die wartenden Schritte und zieht die Vorgänge nach';
COMMENT ON VIEW immo_process_progress_v IS 'Immo: Fortschritt, nächster Schritt und Überfälligkeit je Vorgang (Vorgangs-Cockpit); nur aktuelle Runde der Schritte';
COMMENT ON VIEW immo_process_todo_v IS 'Immo: offene, bereite Schritte aktiver Vorgänge mit zuständigem Benutzer und Rolle (Grundlage von Heute zu tun)';
COMMENT ON VIEW immo_process_unresolved_refs_v IS 'Immo: Schritte, deren Prüfregel, Formular, Schreibenvorlage, Funktion oder Unter-Vorlage (noch) nicht existiert; Qualitätsprüfung vor der Freigabe einer Vorlage, solche Schritte laufen als manuelle Bestätigung';
COMMENT ON FUNCTION immo_claim_limitation_end(text, date) IS 'Immo: Ende der Verjährungs- oder Ausschlussfrist nach Regeldatensatz (limitation_rules_immo); Hemmung und Neubeginn (§§ 203 ff. BGB) sind nicht abgebildet, das Ergebnis ist ein Vorschlag';
COMMENT ON FUNCTION immo_period_is_closed(integer, date) IS 'Immo: true, wenn ein festgeschriebener Periodenabschluss den Tag umfasst; Aufruf aus Fachfunktionen oder Triggern';
COMMENT ON FUNCTION immo_period_reopen(integer, text, integer) IS 'Immo: öffnet einen festgeschriebenen Zeitraum wieder; Begründung mit mindestens 10 Zeichen Pflicht';
COMMENT ON FUNCTION immo_process_arg(jsonb, text, boolean) IS 'Immo: liest eine Angabe der Nutzlast als Text; fehlende Pflichtangabe wirft IMMO_INVALID_INPUT';
COMMENT ON FUNCTION immo_process_arg_int(jsonb, text, boolean) IS 'Immo: liest eine Angabe der Nutzlast als Ganzzahl; ungültiger Wert wirft IMMO_INVALID_INPUT';
COMMENT ON FUNCTION immo_process_view(bigint) IS 'Immo: Fortschrittszeile eines Vorgangs als jsonb';
COMMENT ON FUNCTION immo_process_start(jsonb) IS 'Immo-API: startet einen Vorgang {template_code, entity_type, entity_id, owner_id?, context?, name?, dedupe_key?, trigger_kind?}';
COMMENT ON FUNCTION immo_process_complete_step(jsonb) IS 'Immo-API: erledigt einen Schritt {process_id, step_code, input?, result?, decision?}';
COMMENT ON FUNCTION immo_process_skip_step(jsonb) IS 'Immo-API: überspringt einen Schritt {process_id, step_code, reason}';
COMMENT ON FUNCTION immo_process_reset_step(jsonb) IS 'Immo-API: setzt einen Schritt zurück {process_id, step_code, reason}';
COMMENT ON FUNCTION immo_process_repeat_step(jsonb) IS 'Immo-API: neue Runde ab einem Schritt {process_id, step_code, reason}';
COMMENT ON FUNCTION immo_process_cancel(jsonb) IS 'Immo-API: bricht einen Vorgang ab {process_id, reason, result_code?}';
COMMENT ON FUNCTION immo_process_signal(jsonb) IS 'Immo-API: meldet ein Ereignis an sichtbare Vorgänge {event, entity_type?, entity_id?, payload?}';
COMMENT ON FUNCTION immo_process_get(jsonb) IS 'Immo-API: ein Vorgang mit Schritten, Verlauf der Runden, Unter-Vorgängen und Fristen {process_id}';
COMMENT ON FUNCTION immo_process_list(jsonb) IS 'Immo-API: sichtbare Vorgänge mit Fortschritt {status_code?, template_code?, entity_type?, entity_id?, only_open?, limit?}';
COMMENT ON FUNCTION immo_process_today(jsonb) IS 'Immo-API: Liste Heute zu tun je Benutzer {employee_id?, include_unassigned?, due_until?, limit?}; überfällige Schritte zuerst';
COMMENT ON FUNCTION immo_process_unresolved_refs(jsonb) IS 'Immo-API: Zahl und Liste der Verweise der Vorlagen ohne Ziel {template_code?, only_counts?}';
COMMENT ON FUNCTION immo_claim_limitation_propose(jsonb) IS 'Immo-API: Verjährungsvorschlag einer Forderung {claim_id, apply?} oder frei {rule_code, basis_on}; nur ein Vorschlag ohne Hemmung und Neubeginn';
COMMENT ON FUNCTION immo_period_reopen(jsonb) IS 'Immo-API: öffnet einen Periodenabschluss wieder {closing_id, reason}';

COMMENT ON FUNCTION immo_process_start_sub(jsonb) IS 'Immo-API: startet den Unter-Vorgang eines Schritts {process_id, step_code}';
