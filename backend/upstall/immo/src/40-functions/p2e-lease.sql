-- P2e: Mietvertrag als Ganzes lesen und speichern (eine Nutzlast), Vertragsprüfung, Indexwerte
-- Der Speicherweg ist idempotent: Zeilen mit id werden geändert, Zeilen ohne id über ihren natürlichen Schlüssel gefunden
-- (Position: Positionsart, Positionsnummer, Beginn; Beteiligte: Person und Rolle; Gegenstände: Einheit und Rolle).

-- Zeile einer erlaubten Tabelle speichern: nur Spalten, die in der Nutzlast stehen und in der Tabelle vorkommen; id und Prüfspalten nie
CREATE OR REPLACE FUNCTION immo_p2_save_row(p_table text, p_id integer, p_row jsonb, p_fixed jsonb DEFAULT '{}'::jsonb, p_pk text DEFAULT 'id') RETURNS integer LANGUAGE plpgsql AS $$
DECLARE
    v_cols  text[];
    v_row   jsonb := (COALESCE(p_row, '{}'::jsonb) - 'id' - 'client_key' - 'delete' - 'created_at' - 'created_by' - 'updated_at' - 'updated_by') || COALESCE(p_fixed, '{}'::jsonb);
    v_set   text;
    v_ins   text;
    v_new   integer;
BEGIN
    IF p_table NOT IN ('contracts_immo', 'contract_parties_immo', 'contract_objects_immo', 'leases_immo', 'lease_terms_immo', 'contract_items_immo',
                       'lease_steps_immo', 'lease_index_clauses_immo', 'lease_options_immo') THEN
        PERFORM immo_raise('param', 'Tabelle nicht erlaubt', jsonb_build_object('table', p_table));
    END IF;
    SELECT array_agg(c.column_name::text ORDER BY c.ordinal_position) INTO v_cols
      FROM information_schema.columns c
     WHERE c.table_schema = 'public' AND c.table_name = p_table AND (c.column_name <> p_pk OR p_pk <> 'id')
       AND c.column_name NOT IN ('created_at', 'created_by', 'updated_at', 'updated_by')
       AND jsonb_exists(v_row, c.column_name);
    IF v_cols IS NULL THEN v_cols := ARRAY[]::text[]; END IF;
    IF p_id IS NOT NULL THEN
        -- Eine Kennung aus der Nutzlast darf nur eine Zeile des eigenen Vertrags treffen (sonst würden Zeilen fremder Verträge geändert oder umgehängt)
        IF p_table <> 'contracts_immo' AND p_pk = 'id' AND jsonb_exists(p_fixed, 'contract_id') THEN
            EXECUTE format('SELECT count(*) FROM %I WHERE id = $1 AND contract_id = $2', p_table) INTO v_new USING p_id, (p_fixed ->> 'contract_id')::integer;
            IF v_new = 0 THEN
                PERFORM immo_raise('param', 'Die Zeile gehört nicht zu diesem Vertrag', jsonb_build_object('table', p_table, 'id', p_id));
            END IF;
        END IF;
        IF cardinality(v_cols) > 0 THEN
            SELECT string_agg(format('%I = r.%I', x, x), ', ') INTO v_set FROM unnest(v_cols) x WHERE x NOT IN ('contract_id') OR p_pk <> 'contract_id';
            EXECUTE format('UPDATE %I t SET %s FROM jsonb_populate_record(NULL::%I, $1) r WHERE t.%I = $2', p_table, v_set, p_table, p_pk) USING v_row, p_id;
        END IF;
        RETURN p_id;
    END IF;
    IF cardinality(v_cols) = 0 THEN
        EXECUTE format('INSERT INTO %I DEFAULT VALUES RETURNING %I', p_table, p_pk) INTO v_new;
        RETURN v_new;
    END IF;
    SELECT string_agg(format('%I', x), ', '), string_agg(format('r.%I', x), ', ') INTO v_ins, v_set FROM unnest(v_cols) x;
    EXECUTE format('INSERT INTO %I (%s) SELECT %s FROM jsonb_populate_record(NULL::%I, $1) r RETURNING %I', p_table, v_ins, v_set, p_table, p_pk) INTO v_new USING v_row;
    RETURN v_new;
END
$$;

-- Vertrag als eine Nutzlast: Kopf, Mietvertragsdaten, Konditionen, Beteiligte, Gegenstände, Positionen, Staffeln, Indexklauseln, Optionen, Kaution,
-- dazu Miete zum Stichtag, offene Mieterhöhungen und Kündigungen
CREATE OR REPLACE FUNCTION immo_lease_get(p_contract integer, p_as_of date DEFAULT CURRENT_DATE) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
DECLARE
    c   contracts_immo%ROWTYPE := immo_p2_contract(p_contract);
BEGIN
    RETURN immo_ok(jsonb_build_object(
        'contract', to_jsonb(c),
        'lease', (SELECT to_jsonb(l) FROM leases_immo l WHERE l.contract_id = p_contract),
        'terms', COALESCE((SELECT jsonb_agg(to_jsonb(t) ORDER BY t.valid_from) FROM lease_terms_immo t WHERE t.contract_id = p_contract), '[]'::jsonb),
        'parties', COALESCE((SELECT jsonb_agg(to_jsonb(x) || jsonb_build_object('name', (SELECT n.name FROM party_names_immo n WHERE n.party_id = x.party_id ORDER BY n.valid_from DESC LIMIT 1))
                                              ORDER BY x.is_primary DESC NULLS LAST, x.id) FROM contract_parties_immo x WHERE x.contract_id = p_contract), '[]'::jsonb),
        'objects', COALESCE((SELECT jsonb_agg(to_jsonb(o) ORDER BY o.valid_from, o.id) FROM contract_objects_immo o WHERE o.contract_id = p_contract), '[]'::jsonb),
        'items', COALESCE((SELECT jsonb_agg(to_jsonb(i) || jsonb_build_object('is_current', i.valid_from <= p_as_of AND (i.valid_to IS NULL OR i.valid_to >= p_as_of))
                                            ORDER BY i.item_type_code, i.position_no, i.valid_from) FROM contract_items_immo i WHERE i.contract_id = p_contract), '[]'::jsonb),
        'steps', COALESCE((SELECT jsonb_agg(to_jsonb(s) ORDER BY s.item_type_code, s.position_no, s.step_no) FROM lease_steps_immo s WHERE s.contract_id = p_contract), '[]'::jsonb),
        'index_clauses', COALESCE((SELECT jsonb_agg(to_jsonb(k) ORDER BY k.id) FROM lease_index_clauses_immo k WHERE k.contract_id = p_contract), '[]'::jsonb),
        'options', COALESCE((SELECT jsonb_agg(to_jsonb(o) ORDER BY o.valid_from, o.id) FROM lease_options_immo o WHERE o.contract_id = p_contract), '[]'::jsonb),
        'deposits', COALESCE((SELECT jsonb_agg(immo_deposit_status(d.id, p_as_of) - 'ok' ORDER BY d.id) FROM deposits_immo d WHERE d.contract_id = p_contract), '[]'::jsonb),
        'rent', immo_rent_at(p_contract, p_as_of),
        'rent_increases', COALESCE((SELECT jsonb_agg(jsonb_build_object('id', r.id, 'increase_kind_code', r.increase_kind_code, 'status_code', r.status_code, 'requested_amount', r.requested_amount,
                                      'effective_from', r.effective_from, 'requested_effective_from', r.requested_effective_from) ORDER BY r.id)
                                    FROM rent_increases_immo r WHERE r.contract_id = p_contract), '[]'::jsonb),
        'terminations', COALESCE((SELECT jsonb_agg(jsonb_build_object('id', t.id, 'termination_kind_code', t.termination_kind_code, 'side_code', t.side_code, 'status_code', t.status_code,
                                      'received_on', t.received_on, 'end_date', t.end_date) ORDER BY t.id) FROM terminations_immo t WHERE t.contract_id = p_contract), '[]'::jsonb),
        'as_of', p_as_of));
END
$$;

-- Vertrag speichern. Nutzlast: contract_id (fehlt bei Neuanlage), contract{}, lease{}, terms{} (eine Zeile) oder terms_list[], parties[], objects[], items[], steps[],
-- index_clauses[], options[], deposit{}; je Zeile id oder client_key; "delete": true entfernt eine Zeile.
-- Antwort: contract_id, ids je Liste (mit client_key), Prüfstand. Verträge, die bereits beendet sind, bleiben unverändert (gesperrt).
CREATE OR REPLACE FUNCTION immo_lease_save(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE
    v_id    integer := immo_pj_int(p, 'contract_id');
    v_c     jsonb := COALESCE(p -> 'contract', '{}'::jsonb);
    v_fix   jsonb;
    x       jsonb;
    v_rid   integer;
    v_tid   integer;
    v_map   jsonb := '{}'::jsonb;
    v_list  jsonb;
    v_run   jsonb;
    v_new   boolean := false;
    v_t     text;
    v_tbl   text;
    v_key   text;
    v_hints jsonb := '[]'::jsonb;
BEGIN
    IF v_id IS NULL THEN
        v_new := true;
        IF immo_pj_text(v_c, 'contract_type_code') IS NULL OR immo_pj_int(v_c, 'owner_id') IS NULL OR immo_pj_date(v_c, 'valid_from') IS NULL THEN
            PERFORM immo_raise('param', 'Für einen neuen Vertrag fehlen Vertragsart, Eigentümer oder Beginn', jsonb_build_object('fields', jsonb_build_array('contract_type_code', 'owner_id', 'valid_from')));
        END IF;
        v_id := immo_p2_save_row('contracts_immo', NULL, v_c);
    ELSE
        PERFORM immo_p2_contract(v_id);
        IF (SELECT status_code FROM contracts_immo WHERE id = v_id) IN ('ended', 'cancelled') THEN
            PERFORM immo_raise('locked', 'Ein beendeter Vertrag wird nicht mehr geändert', jsonb_build_object('contract_id', v_id));
        END IF;
        PERFORM immo_p2_save_row('contracts_immo', v_id, v_c - 'owner_id' - 'contract_type_code');
    END IF;
    v_fix := jsonb_build_object('contract_id', v_id);

    -- Laufzeitart: ohne Enddatum und ohne Angabe unbefristet; mit Enddatum ohne Angabe nur ein einfacher Hinweis (nie automatisch befristet)
    UPDATE contracts_immo SET term_type_code = 'open_ended'
     WHERE id = v_id AND term_type_code IS NULL AND valid_to IS NULL AND min_term_until IS NULL
       AND EXISTS (SELECT 1 FROM term_types_immo WHERE code = 'open_ended');
    IF EXISTS (SELECT 1 FROM contracts_immo WHERE id = v_id AND term_type_code IS NULL AND (valid_to IS NOT NULL OR min_term_until IS NOT NULL)) THEN
        v_hints := v_hints || jsonb_build_array(jsonb_build_object('code', 'TERM-TYPE-MISSING', 'severity', 'info',
            'message', 'Der Vertrag hat ein Ende, aber keine Laufzeitart. Bitte Laufzeitart wählen (befristet, Mindestlaufzeit, unbefristet).'));
    END IF;

    -- Mietvertragsdaten (Schlüssel ist der Vertrag)
    IF jsonb_typeof(p -> 'lease') = 'object' THEN
        IF EXISTS (SELECT 1 FROM leases_immo WHERE contract_id = v_id) THEN
            PERFORM immo_p2_save_row('leases_immo', v_id, p -> 'lease', '{}'::jsonb, 'contract_id');
        ELSE
            PERFORM immo_p2_save_row('leases_immo', NULL, p -> 'lease', v_fix, 'contract_id');
        END IF;
    END IF;

    -- Konditionen: eine Zeile (terms) oder mehrere (terms_list)
    v_list := COALESCE(p -> 'terms_list', CASE WHEN jsonb_typeof(p -> 'terms') = 'object' THEN jsonb_build_array(p -> 'terms') END, '[]'::jsonb);
    FOR x IN SELECT * FROM jsonb_array_elements(v_list) LOOP
        v_rid := COALESCE(immo_pj_int(x, 'id'), (SELECT t.id FROM lease_terms_immo t WHERE t.contract_id = v_id AND t.valid_from = COALESCE(immo_pj_date(x, 'valid_from'), (SELECT valid_from FROM contracts_immo WHERE id = v_id))));
        v_rid := immo_p2_save_row('lease_terms_immo', v_rid, x || CASE WHEN jsonb_exists(x, 'valid_from') THEN '{}'::jsonb ELSE jsonb_build_object('valid_from', (SELECT valid_from FROM contracts_immo WHERE id = v_id)) END, v_fix);
        v_map := jsonb_set(v_map, '{terms}', COALESCE(v_map -> 'terms', '[]'::jsonb) || jsonb_build_array(jsonb_build_object('id', v_rid, 'client_key', x -> 'client_key')));
    END LOOP;

    -- Listen mit natürlichem Schlüssel
    FOREACH v_t IN ARRAY ARRAY['parties', 'objects', 'items', 'steps', 'index_clauses', 'options'] LOOP
        IF jsonb_typeof(p -> v_t) <> 'array' THEN CONTINUE; END IF;
        v_tbl := CASE v_t WHEN 'parties' THEN 'contract_parties_immo' WHEN 'objects' THEN 'contract_objects_immo' WHEN 'items' THEN 'contract_items_immo'
                          WHEN 'steps' THEN 'lease_steps_immo' WHEN 'index_clauses' THEN 'lease_index_clauses_immo' ELSE 'lease_options_immo' END;
        FOR x IN SELECT * FROM jsonb_array_elements(p -> v_t) LOOP
            v_rid := immo_pj_int(x, 'id');
            IF v_rid IS NULL THEN
                v_rid := CASE v_t
                    WHEN 'parties' THEN (SELECT t.id FROM contract_parties_immo t WHERE t.contract_id = v_id AND t.party_id = immo_pj_int(x, 'party_id') AND t.role_type_code = immo_pj_text(x, 'role_type_code') ORDER BY t.id LIMIT 1)
                    WHEN 'objects' THEN (SELECT t.id FROM contract_objects_immo t WHERE t.contract_id = v_id AND t.unit_id IS NOT DISTINCT FROM immo_pj_int(x, 'unit_id') AND t.building_id IS NOT DISTINCT FROM immo_pj_int(x, 'building_id')
                                            AND t.plot_id IS NOT DISTINCT FROM immo_pj_int(x, 'plot_id') AND t.object_role_code IS NOT DISTINCT FROM immo_pj_text(x, 'object_role_code') ORDER BY t.id LIMIT 1)
                    WHEN 'items' THEN (SELECT t.id FROM contract_items_immo t WHERE t.contract_id = v_id AND t.item_type_code = immo_pj_text(x, 'item_type_code') AND t.position_no IS NOT DISTINCT FROM COALESCE(immo_pj_int(x, 'position_no'), 1)
                                          AND t.valid_from = immo_pj_date(x, 'valid_from') ORDER BY t.id LIMIT 1)
                    WHEN 'steps' THEN (SELECT t.id FROM lease_steps_immo t WHERE t.contract_id = v_id AND t.item_type_code = immo_pj_text(x, 'item_type_code') AND t.position_no IS NOT DISTINCT FROM COALESCE(immo_pj_int(x, 'position_no'), 1)
                                          AND t.step_no = immo_pj_int(x, 'step_no') ORDER BY t.id LIMIT 1)
                    WHEN 'index_clauses' THEN (SELECT t.id FROM lease_index_clauses_immo t WHERE t.contract_id = v_id AND t.item_type_code IS NOT DISTINCT FROM immo_pj_text(x, 'item_type_code')
                                                  AND t.valid_from IS NOT DISTINCT FROM immo_pj_date(x, 'valid_from') ORDER BY t.id LIMIT 1)
                    ELSE (SELECT t.id FROM lease_options_immo t WHERE t.contract_id = v_id AND t.option_type_code = immo_pj_text(x, 'option_type_code') AND t.valid_from IS NOT DISTINCT FROM immo_pj_date(x, 'valid_from') ORDER BY t.id LIMIT 1)
                END;
            END IF;
            IF immo_pj_bool(x, 'delete') THEN
                IF v_rid IS NOT NULL THEN EXECUTE format('DELETE FROM %I WHERE id = $1 AND contract_id = $2', v_tbl) USING v_rid, v_id; END IF;
                CONTINUE;
            END IF;
            v_rid := immo_p2_save_row(v_tbl, v_rid, x, v_fix);
            v_map := jsonb_set(v_map, ARRAY[v_t], COALESCE(v_map -> v_t, '[]'::jsonb) || jsonb_build_array(jsonb_build_object('id', v_rid, 'client_key', x -> 'client_key')));
        END LOOP;
    END LOOP;

    -- Kaution
    IF jsonb_typeof(p -> 'deposit') = 'object' THEN
        v_rid := immo_deposit_upsert(v_id, COALESCE(p -> 'deposit', '{}'::jsonb) || CASE WHEN jsonb_exists(p -> 'deposit', 'id') THEN '{}'::jsonb
                                                                                      ELSE COALESCE((SELECT jsonb_build_object('id', d.id) FROM deposits_immo d WHERE d.contract_id = v_id ORDER BY d.id DESC LIMIT 1), '{}'::jsonb) END);
        v_map := jsonb_set(v_map, '{deposit}', jsonb_build_object('id', v_rid));
    END IF;

    v_run := immo_compliance_run('contract', v_id, 'save', NULL);
    RETURN immo_ok(jsonb_build_object('contract_id', v_id, 'created', v_new, 'ids', v_map, 'counts', v_run -> 'counts', 'findings', v_run -> 'findings', 'hints', v_hints));
END
$$;

-- Vertragsprüfung (§ 550, § 575, § 557a, § 557b, § 556d, § 551): führt die Regeln der Vertragsprüfung aus
CREATE OR REPLACE FUNCTION immo_contract_check(p_contract integer) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE c contracts_immo%ROWTYPE := immo_p2_contract(p_contract); v_run jsonb;
BEGIN
    v_run := immo_compliance_run('contract', p_contract, 'manual', NULL);
    RETURN immo_ok(jsonb_build_object('contract_id', p_contract, 'counts', v_run -> 'counts', 'findings', v_run -> 'findings', 'not_checked', v_run -> 'not_checked',
                                      'can_finalize', (v_run ->> 'can_finalize')::boolean));
END
$$;

-- Indexwert speichern (Verbraucherpreisindex u. a.); fehlt ein Monat, liefert die Berechnung NULL und einen Befund, nie einen geschätzten Wert
CREATE OR REPLACE FUNCTION immo_index_value_save(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE
    v_series text := immo_pj_text(p, 'series_code');
    v_month  date := immo_p2_first_of(immo_pj_date(p, 'ref_month'));
    v_val    numeric := immo_p2_pj_num(p, 'value');
    v_id     integer;
BEGIN
    IF v_series IS NULL OR v_month IS NULL OR v_val IS NULL OR v_val <= 0 THEN
        PERFORM immo_raise('param', 'Reihe, Monat und ein Wert größer null sind nötig', jsonb_build_object('fields', jsonb_build_array('series_code', 'ref_month', 'value')));
    END IF;
    IF NOT EXISTS (SELECT 1 FROM index_series_immo WHERE code = v_series) THEN
        PERFORM immo_raise('index_series_unknown', 'Indexreihe unbekannt', jsonb_build_object('series_code', v_series));
    END IF;
    INSERT INTO index_values_immo (series_code, ref_month, value, is_provisional, published_on, source, note)
    VALUES (v_series, v_month, v_val, COALESCE(immo_pj_bool(p, 'is_provisional'), false), immo_pj_date(p, 'published_on'), immo_pj_text(p, 'source'), immo_pj_text(p, 'note'))
    ON CONFLICT (series_code, ref_month) DO UPDATE SET value = EXCLUDED.value, is_provisional = EXCLUDED.is_provisional, published_on = EXCLUDED.published_on,
        source = COALESCE(EXCLUDED.source, index_values_immo.source), note = COALESCE(EXCLUDED.note, index_values_immo.note)
    RETURNING id INTO v_id;
    RETURN immo_ok(jsonb_build_object('id', v_id, 'series_code', v_series, 'ref_month', v_month, 'value', v_val));
END
$$;

COMMENT ON FUNCTION immo_p2_save_row(text, integer, jsonb, jsonb, text) IS 'Immo Verträge: speichert eine Zeile einer erlaubten Vertragstabelle aus einer Nutzlast; nur vorhandene Spalten, nie id oder Prüfspalten';
COMMENT ON FUNCTION immo_lease_get(integer, date) IS 'Immo Verträge: der ganze Vertrag in einer Nutzlast (Kopf, Mietdaten, Konditionen, Beteiligte, Gegenstände, Positionen, Staffeln, Indexklauseln, Optionen, Kaution, Miete zum Stichtag, Mieterhöhungen, Kündigungen)';
COMMENT ON FUNCTION immo_lease_save(jsonb) IS 'Immo Verträge: speichert den ganzen Vertrag in einem Aufruf, wiederholbar ohne Doppelungen; liefert die Kennungen je Liste und den Prüfstand der Vertragsregeln';
COMMENT ON FUNCTION immo_contract_check(integer) IS 'Immo Verträge: Vertragsprüfung (Schriftform § 550, Befristung § 575, Staffel § 557a, Index § 557b, Mietpreisbremse § 556d, Kaution § 551)';
COMMENT ON FUNCTION immo_index_value_save(jsonb) IS 'Immo Verträge: speichert den Wert einer Indexreihe für einen Monat (Daten, nie im Code); ein fehlender Monat bleibt NULL';
