-- 976-generic-alltables.sql: Paket 8, Durchgang durch alle *_immo-Tabellen
--  (a) Verzeichnis: jede erreichbare Tabelle hat Metadaten (immo_api_meta_entity), jede lesbare eine Liste mit limit 1
--  (b) 40 Tabellen mit festem Startwert (md5 über Name und 'vp8-2026'): Datensatz über die generische Schicht anlegen (Pflichtfelder aus den
--      Metadaten, Verweise auf vorhandene oder selbst angelegte Zeilen), lesen, ändern, löschen; je Schritt ein Protokolleintrag mit Benutzer
-- Die Tabellen der Stichprobe stehen im NOTICE. Tabellen, deren Löschen ein Fachschutz verweigert (Verträge, Kautionsbuchungen, Erledigungen),
-- gelten als bestanden, wenn der Schutz mit seinem IMMO_*-Code greift. Frei erfundene Daten.
\set VERBOSITY terse
BEGIN;
-- füllt die Pflichtfelder aus den Metadaten; Verweise auf die erste vorhandene Zeile, sonst wird sie rekursiv angelegt
CREATE FUNCTION pg_temp.fill(p_table text, p_depth integer DEFAULT 0) RETURNS jsonb LANGUAGE plpgsql AS $f$
DECLARE m jsonb; c jsonb; vals jsonb := '{}'::jsonb; v jsonb; ref text; refcol text; opt text; id_ jsonb; r jsonb; n integer := 0;
BEGIN
    IF p_depth > 5 THEN RAISE EXCEPTION 'Verweiskette zu tief bei %', p_table; END IF;
    m := immo_api('immo_api_meta_entity', jsonb_build_object('entity', p_table), 1119) -> 'meta';
    FOR c IN SELECT * FROM jsonb_array_elements(m -> 'columns') LOOP
        CONTINUE WHEN NOT COALESCE((c ->> 'required')::boolean, false) OR COALESCE((c ->> 'readonly')::boolean, false);
        n := n + 1;
        IF c -> 'ref' IS NOT NULL AND c #>> '{ref,type}' <> 'external' THEN
            ref := c #>> '{ref,entity}'; refcol := c #>> '{ref,column}';
            EXECUTE format('SELECT to_jsonb(%I) FROM %I ORDER BY 1 LIMIT 1', refcol, ref) INTO v;
            IF v IS NULL THEN
                r := immo_api('immo_api_entity_save', jsonb_build_object('entity', ref, 'values', pg_temp.fill(ref, p_depth + 1)), 1119);
                v := r #> ARRAY['values', refcol];
            END IF;
            vals := vals || jsonb_build_object(c ->> 'name', v);
        ELSE
            v := CASE c ->> 'kind' WHEN 'integer' THEN '1'::jsonb WHEN 'number' THEN '1'::jsonb WHEN 'money' THEN '1'::jsonb WHEN 'percent' THEN '1'::jsonb
                    WHEN 'boolean' THEN 'false'::jsonb WHEN 'date' THEN to_jsonb(CURRENT_DATE) WHEN 'datetime' THEN to_jsonb(now()) WHEN 'time' THEN '"10:00"'::jsonb
                    WHEN 'json' THEN '{}'::jsonb WHEN 'list' THEN '[]'::jsonb ELSE to_jsonb('p976 ' || (c ->> 'name')) END;
            IF (c ->> 'max_length') IS NOT NULL AND c ->> 'kind' IN ('text', 'longtext') THEN v := to_jsonb(left('p976' || substr(md5(p_table || (c ->> 'name')), 1, 6), (c ->> 'max_length')::int)); END IF;
            IF c ->> 'name' = 'code' THEN v := to_jsonb('p976' || substr(md5(p_table), 1, 6)); END IF;
            vals := vals || jsonb_build_object(c ->> 'name', v);
        END IF;
    END LOOP;
    -- Tabellenregel "mindestens eines von": die erste Verweisspalte der Regel füllen
    FOR c IN SELECT * FROM jsonb_array_elements(COALESCE(m -> 'checks', '[]'::jsonb)) LOOP
        IF c ->> 'kind' IN ('one_of', 'exactly_one') AND NOT EXISTS (SELECT 1 FROM jsonb_array_elements_text(c -> 'columns') x WHERE jsonb_exists(vals, x)) THEN
            SELECT x INTO v FROM jsonb_array_elements(m -> 'columns') x WHERE x ->> 'name' IN (SELECT jsonb_array_elements_text(c -> 'columns')) AND x -> 'ref' IS NOT NULL ORDER BY x ->> 'name' LIMIT 1;
            CONTINUE WHEN v IS NULL;
            opt := v ->> 'name'; ref := v #>> '{ref,entity}'; refcol := v #>> '{ref,column}';
            EXECUTE format('SELECT to_jsonb(%I) FROM %I ORDER BY 1 LIMIT 1', refcol, ref) INTO id_;
            IF id_ IS NULL THEN
                r := immo_api('immo_api_entity_save', jsonb_build_object('entity', ref, 'values', pg_temp.fill(ref, p_depth + 1)), 1119);
                id_ := r #> ARRAY['values', refcol];
            END IF;
            vals := vals || jsonb_build_object(opt, id_);
        END IF;
    END LOOP;
    RETURN vals;
END $f$;
CREATE FUNCTION pg_temp.audit_n(p_table text, p_action text) RETURNS bigint LANGUAGE sql AS $f$
    SELECT count(*) FROM audit_logs_immo a WHERE a.table_name = p_table AND a.action_code = p_action AND a.employee_id = 1119 AND a.transaction_id = txid_current()
$f$;
DO $do$
DECLARE
    t text; v jsonb; r jsonb; key jsonb; ver text; n_meta integer := 0; n_list integer := 0; n_ok integer := 0; n_guard integer := 0; n_skip integer := 0; bad text := ''; sample text[]; d text;
    a_i bigint; a_u bigint; a_d bigint; vals jsonb; mv jsonb; changed boolean; col jsonb;
BEGIN
    DELETE FROM user_scopes_immo;
    -- (a) Verzeichnis, Metadaten und Liste jeder Tabelle
    FOR t IN SELECT e ->> 'entity' FROM jsonb_array_elements(immo_api('immo_api_meta_entities', '{"only_allowed":false}'::jsonb, 1119) -> 'entities') e ORDER BY 1 LOOP
        BEGIN
            mv := immo_api('immo_api_meta_entity', jsonb_build_object('entity', t), 1119);
            IF mv #> '{meta,columns}' IS NULL OR jsonb_array_length(mv #> '{meta,columns}') = 0 THEN bad := bad || format(E'\n meta leer: %s', t); END IF;
            IF jsonb_typeof(mv #> '{meta,key}') <> 'array' OR (jsonb_array_length(mv #> '{meta,key}') = 0 AND NOT (mv #>> '{meta,readonly}')::boolean) THEN
                bad := bad || format(E'\n Tabelle ohne Schlüssel nicht schreibgeschützt: %s', t);
            END IF;
            n_meta := n_meta + 1;
            v := immo_api('immo_api_entity_list', jsonb_build_object('entity', t, 'limit', 1), 1119);
            IF jsonb_typeof(v -> 'rows') <> 'array' THEN bad := bad || format(E'\n Liste: %s', t); END IF;
            n_list := n_list + 1;
        EXCEPTION WHEN OTHERS THEN
            GET STACKED DIAGNOSTICS d = PG_EXCEPTION_DETAIL;
            bad := bad || format(E'\n %s: %s %s', t, SQLERRM, left(COALESCE(d, ''), 120));
        END;
    END LOOP;
    IF n_meta < 700 THEN RAISE EXCEPTION 'Zu wenige Tabellen im Verzeichnis: %', n_meta; END IF;
    -- (b) Stichprobe
    SELECT array_agg(x.t ORDER BY x.h) INTO sample FROM (
        SELECT e ->> 'entity' AS t, md5((e ->> 'entity') || 'vp8-2026') AS h FROM jsonb_array_elements(immo_api('immo_api_meta_entities', '{"only_allowed":false}'::jsonb, 1119) -> 'entities') e
         WHERE NOT (e ->> 'readonly')::boolean AND (e #>> '{access,create}')::boolean ORDER BY 2 LIMIT 40) x;
    RAISE NOTICE 'Stichprobe (40): %', array_to_string(sample, ' ');
    FOREACH t IN ARRAY sample LOOP
        BEGIN
            vals := pg_temp.fill(t);
            a_i := pg_temp.audit_n(t, 'insert');
            r := immo_api('immo_api_entity_save', jsonb_build_object('entity', t, 'values', vals), 1119);
            key := r -> 'key';
            IF key IS NULL OR jsonb_typeof(key) = 'null' THEN RAISE EXCEPTION 'kein Schlüssel nach Anlegen'; END IF;
            IF pg_temp.audit_n(t, 'insert') <> a_i + 1 THEN RAISE EXCEPTION 'kein Protokolleintrag (insert) mit Benutzer'; END IF;
            r := immo_api('immo_api_entity_get', jsonb_build_object('entity', t, 'id', key), 1119);
            IF r -> 'values' IS NULL THEN RAISE EXCEPTION 'Lesen ohne Werte'; END IF;
            -- ändern: ein beschreibbares Textfeld verändern, sonst die zurückgesendete Maske (unverändert)
            col := NULL;
            SELECT c INTO col FROM jsonb_array_elements(immo_api('immo_api_meta_entity', jsonb_build_object('entity', t), 1119) #> '{meta,columns}') c
             WHERE c ->> 'kind' = 'text' AND NOT COALESCE((c ->> 'readonly')::boolean, false) AND c -> 'ref' IS NULL AND NOT COALESCE((c ->> 'is_key')::boolean, false)
               AND NOT COALESCE((c ->> 'sensitive')::boolean, false) AND c ->> 'name' !~ '(code|status|kind|type)$' AND (c ->> 'max_length') IS NULL AND jsonb_typeof(r #> ARRAY['values', c ->> 'name']) = 'string' LIMIT 1;
            a_u := pg_temp.audit_n(t, 'update');
            IF col IS NOT NULL THEN
                v := immo_api('immo_api_entity_save', jsonb_build_object('entity', t, 'id', key, 'values', jsonb_build_object(col ->> 'name', 'p976 geändert'), 'version', r -> 'version'), 1119);
                IF v #>> ARRAY['values', col ->> 'name'] <> 'p976 geändert' THEN RAISE EXCEPTION 'Änderung nicht übernommen (%)', col ->> 'name'; END IF;
                IF pg_temp.audit_n(t, 'update') <> a_u + 1 THEN RAISE EXCEPTION 'kein Protokolleintrag (update) mit Benutzer'; END IF;
            ELSE
                v := immo_api('immo_api_entity_save', jsonb_build_object('entity', t, 'id', key, 'values', r -> 'values', 'version', r -> 'version'), 1119);
            END IF;
            -- löschen (ein Fachschutz darf mit seinem Code ablehnen)
            a_d := pg_temp.audit_n(t, 'delete');
            BEGIN
                v := immo_api('immo_api_entity_delete', jsonb_build_object('entity', t, 'id', key), 1119);
                IF pg_temp.audit_n(t, 'delete') <> a_d + 1 THEN RAISE EXCEPTION 'kein Protokolleintrag (delete) mit Benutzer'; END IF;
                IF (immo_api('immo_api_entity_list', jsonb_build_object('entity', t, 'filter', jsonb_build_array(jsonb_build_object('column', (immo_api('immo_api_meta_entity', jsonb_build_object('entity', t), 1119) #>> '{meta,key,0}'), 'op', 'eq', 'value', CASE WHEN jsonb_typeof(key) = 'object' THEN (key -> 0) ELSE key END)), 'limit', 1), 1119) ->> 'total')::int <> 0
                   AND jsonb_typeof(key) <> 'object' THEN
                    RAISE EXCEPTION 'Datensatz nach Löschen noch vorhanden';
                END IF;
            EXCEPTION WHEN OTHERS THEN
                IF SQLERRM IN ('IMMO_CONTRACT_NOT_DELETABLE', 'IMMO_DEPOSIT_TRANSACTION_IMMUTABLE', 'IMMO_RECORD_IMMUTABLE', 'IMMO_LOCKED', 'IMMO_IN_USE') THEN
                    n_guard := n_guard + 1;
                ELSE RAISE; END IF;
            END;
            n_ok := n_ok + 1;
        EXCEPTION WHEN OTHERS THEN
            GET STACKED DIAGNOSTICS d = PG_EXCEPTION_DETAIL;
            -- der Elterndatensatz ist nur über eine Fachfunktion anzulegbar (schreibgeschützte Tabelle): hier nicht prüfbar, wird gezählt
            IF SQLERRM = 'IMMO_READONLY' AND d::jsonb #>> '{params,entity}' <> t THEN
                n_skip := n_skip + 1;
                RAISE NOTICE 'übersprungen (Eltern nur über Fachfunktion: %): %', d::jsonb #>> '{params,entity}', t;
            ELSE
                bad := bad || format(E'\n %s: %s %s', t, SQLERRM, left(COALESCE(d, ''), 160));
            END IF;
        END;
    END LOOP;
    IF n_skip > 3 THEN RAISE EXCEPTION 'Zu viele übersprungene Tabellen: %', n_skip; END IF;
    IF bad <> '' THEN RAISE EXCEPTION 'Fehler:%', bad; END IF;
    RAISE NOTICE 'OK 976-generic-alltables (% Tabellen mit Metadaten und Liste, Stichprobe % vollständig, davon % mit Fachschutz beim Löschen, % übersprungen)', n_meta, n_ok, n_guard, n_skip;
END $do$;
ROLLBACK;
