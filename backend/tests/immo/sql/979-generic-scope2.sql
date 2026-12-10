-- 979-generic-scope2.sql: Paket 8, zweite Prüfung des Geltungsbereichs: Dokumente und Dateiauslieferung, Zähler im Start, Suche über alle Typen,
-- Ändern zum Stichtag, Benutzer mit Zuordnung nur auf ein Haus, Benutzer ohne Schreibrecht, Nachschlagen mit festen Schlüsseln.
-- Frei erfundene Daten.
\set VERBOSITY terse
BEGIN;
CREATE FUNCTION pg_temp.fail_msg(p_sql text) RETURNS text LANGUAGE plpgsql AS $f$
BEGIN
    BEGIN
        EXECUTE p_sql;
    EXCEPTION WHEN OTHERS THEN
        RETURN SQLERRM;
    END;
    RAISE EXCEPTION 'Erwartete Ablehnung blieb aus: %', left(p_sql, 150);
END
$f$;
DO $$
DECLARE
    v jsonb; v_pa int; v_pb int; v_oa int; v_ob int; v_ba int; v_bb int; v_ua int; v_ub int; v_da int; v_db int; v_m text; v_fa int; v_fb int; v_a bigint; v_b bigint;
    v_dt text; v_before date;
BEGIN
    DELETE FROM user_scopes_immo;
    INSERT INTO parties_immo (party_type_code) VALUES ('company') RETURNING id INTO v_pa;
    INSERT INTO parties_immo (party_type_code) VALUES ('company') RETURNING id INTO v_pb;
    INSERT INTO party_names_immo (party_id, name, valid_from) VALUES (v_pa, 'P979 Alpha', '2000-01-01'), (v_pb, 'P979 Beta', '2000-01-01');
    INSERT INTO owners_immo (party_id, short_name, valid_from) VALUES (v_pa, 'P979 Eigentümer A', '2000-01-01') RETURNING id INTO v_oa;
    INSERT INTO owners_immo (party_id, short_name, valid_from) VALUES (v_pb, 'P979 Eigentümer B', '2000-01-01') RETURNING id INTO v_ob;
    INSERT INTO buildings_immo (name, building_type_code, valid_from) VALUES ('P979 Haus A', 'apartment_building', '2000-01-01') RETURNING id INTO v_ba;
    INSERT INTO buildings_immo (name, building_type_code, valid_from) VALUES ('P979 Haus B', 'apartment_building', '2000-01-01') RETURNING id INTO v_bb;
    INSERT INTO ownerships_immo (building_id, holder_owner_id, valid_from) VALUES (v_ba, v_oa, '2000-01-01'), (v_bb, v_ob, '2000-01-01');
    INSERT INTO units_immo (building_id, name, unit_type_code, valid_from) VALUES (v_ba, 'P979 Einheit A', 'apartment', '2000-01-01') RETURNING id INTO v_ua;
    INSERT INTO units_immo (building_id, name, unit_type_code, valid_from) VALUES (v_bb, 'P979 Einheit B', 'apartment', '2000-01-01') RETURNING id INTO v_ub;
    INSERT INTO documents_immo (title, original_name, stored_path, mime_type, file_size, file_hash, owner_id) VALUES ('P979 Dokument A', 'a.pdf', 'immo/documents/x/a.pdf', 'application/pdf', 10, repeat('a', 64), v_oa) RETURNING id INTO v_fa;
    INSERT INTO documents_immo (title, original_name, stored_path, mime_type, file_size, file_hash, owner_id) VALUES ('P979 Dokument B', 'b.pdf', 'immo/documents/x/b.pdf', 'application/pdf', 10, repeat('b', 64), v_ob) RETURNING id INTO v_fb;
    SELECT code INTO v_dt FROM deadline_types_immo ORDER BY code LIMIT 1;
    INSERT INTO deadlines_immo (entity_type, entity_id, owner_id, title, due_on, deadline_type_code, status_code) VALUES ('building', v_ba, v_oa, 'P979 Frist A', CURRENT_DATE - 1, v_dt, 'open') RETURNING id INTO v_da;
    INSERT INTO deadlines_immo (entity_type, entity_id, owner_id, title, due_on, deadline_type_code, status_code) VALUES ('building', v_bb, v_ob, 'P979 Frist B', CURRENT_DATE - 1, v_dt, 'open') RETURNING id INTO v_db;
    -- 1119: Sachbearbeiter für Eigentümer A; 1120: Nur-Lesen für B; 1121: Sachbearbeiter nur für Haus A (keine Eigentümer-Zuordnung)
    INSERT INTO user_scopes_immo (employee_id, role_code, owner_id, valid_from) VALUES (1119, 'clerk', v_oa, '2000-01-01'), (1120, 'readonly', v_ob, '2000-01-01');
    INSERT INTO user_scopes_immo (employee_id, role_code, building_id, valid_from) VALUES (1121, 'clerk', v_ba, '2000-01-01');

    -- Dokumente: Liste, Einzelabruf, Dateiauslieferung
    v := immo_api('immo_api_entity_list', '{"entity":"documents_immo","limit":500}'::jsonb, 1119);
    IF NOT EXISTS (SELECT 1 FROM jsonb_array_elements(v -> 'rows') r WHERE (r ->> 'key')::int = v_fa) THEN RAISE EXCEPTION 'A sieht Dokument A nicht'; END IF;
    IF EXISTS (SELECT 1 FROM jsonb_array_elements(v -> 'rows') r WHERE (r ->> 'key')::int = v_fb) THEN RAISE EXCEPTION 'A sieht Dokument B'; END IF;
    v_m := pg_temp.fail_msg(format($q$SELECT immo_api('immo_api_entity_get', '{"entity":"documents_immo","id":%s}'::jsonb, 1119)$q$, v_fb));
    IF v_m <> 'IMMO_NOT_FOUND' THEN RAISE EXCEPTION 'Dokument B lesbar: %', v_m; END IF;
    v := immo_api('immo_api_document_file', jsonb_build_object('document_id', v_fa, 'access', 'download'), 1119);
    IF v #>> '{document,stored_path}' <> 'immo/documents/x/a.pdf' OR v #>> '{document,file_hash}' <> repeat('a', 64) THEN RAISE EXCEPTION 'Dateiangaben A: %', v; END IF;
    v_m := pg_temp.fail_msg(format($q$SELECT immo_api('immo_api_document_file', '{"document_id":%s}'::jsonb, 1119)$q$, v_fb));
    IF v_m <> 'IMMO_NOT_FOUND' THEN RAISE EXCEPTION 'Datei von B lieferbar: %', v_m; END IF;
    v_m := pg_temp.fail_msg('SELECT immo_api(''immo_api_document_file'', ''{"document_id":"abc"}''::jsonb, 1119)');
    IF v_m !~ '^IMMO_[A-Z_]+$' THEN RAISE EXCEPTION 'Rohfehler: %', v_m; END IF;
    v_m := pg_temp.fail_msg(format($q$SELECT immo_api('immo_api_document_file', '{"document_id":%s}'::jsonb, 1120)$q$, v_fa));
    IF v_m <> 'IMMO_NOT_FOUND' THEN RAISE EXCEPTION 'Datei von A für Nur-Lesen-B lieferbar: %', v_m; END IF;
    -- gelöschte Dokumente werden nicht ausgeliefert
    UPDATE documents_immo SET deleted_at = now() WHERE id = v_fa;
    v_m := pg_temp.fail_msg(format($q$SELECT immo_api('immo_api_document_file', '{"document_id":%s}'::jsonb, 1119)$q$, v_fa));
    IF v_m <> 'IMMO_NOT_FOUND' THEN RAISE EXCEPTION 'gelöschtes Dokument lieferbar: %', v_m; END IF;
    UPDATE documents_immo SET deleted_at = NULL WHERE id = v_fa;
    -- Ablagepfad, Prüfsumme und Größe sind über die generische Schicht nicht änderbar
    v_m := pg_temp.fail_msg(format($q$SELECT immo_api('immo_api_entity_save', '{"entity":"documents_immo","id":%s,"values":{"stored_path":"../../config/settings.ini"}}'::jsonb, 1119)$q$, v_fa));
    IF v_m <> 'IMMO_READONLY' THEN RAISE EXCEPTION 'stored_path änderbar: %', v_m; END IF;
    v_m := pg_temp.fail_msg(format($q$SELECT immo_api('immo_api_entity_save', '{"entity":"documents_immo","id":%s,"values":{"file_hash":"%s"}}'::jsonb, 1119)$q$, v_fa, repeat('c', 64)));
    IF v_m <> 'IMMO_READONLY' THEN RAISE EXCEPTION 'file_hash änderbar: %', v_m; END IF;
    v_m := pg_temp.fail_msg($q$SELECT immo_api('immo_api_entity_save', '{"entity":"documents_immo","values":{"title":"x","stored_path":"immo/x","file_hash":"aa"}}'::jsonb, 1119)$q$);
    IF v_m <> 'IMMO_READONLY' THEN RAISE EXCEPTION 'Dokument über die generische Schicht anlegbar: %', v_m; END IF;
    IF (immo_api('immo_api_meta_entity', '{"entity":"documents_immo"}'::jsonb, 1119) #>> '{access,create}') <> 'false' THEN RAISE EXCEPTION 'Meta: Dokument anlegbar'; END IF;

    -- Start: Zähler und Verzeichnis nur aus dem eigenen Bereich
    v := immo_api('immo_api_boot', '{}'::jsonb, 1119);
    IF (v #>> '{counters,deadlines_overdue}')::int <> 1 THEN RAISE EXCEPTION 'Zähler überfällig für A: %', v -> 'counters'; END IF;
    v := immo_api('immo_api_boot', '{}'::jsonb, 1120);
    IF (v #>> '{counters,deadlines_overdue}')::int <> 1 THEN RAISE EXCEPTION 'Zähler überfällig für B: %', v -> 'counters'; END IF;
    -- Suche über alle Typen
    v := immo_api('immo_api_search', '{"text":"P979","limit":20}'::jsonb, 1119);
    IF v::text LIKE '%Dokument B%' OR v::text LIKE '%Frist B%' OR v::text LIKE '%Haus B%' OR v::text LIKE '%Beta%' OR v::text LIKE '%Eigentümer B%' THEN RAISE EXCEPTION 'Suche verrät B: %', left(v::text, 500); END IF;
    IF v::text NOT LIKE '%Dokument A%' OR v::text NOT LIKE '%Frist A%' THEN RAISE EXCEPTION 'Suche findet Dokument oder Frist von A nicht: %', left(v::text, 500); END IF;
    -- Nachschlagen mit festen Schlüsseln: fremde Schlüssel kommen nicht zurück
    v := immo_api('immo_api_entity_lookup', jsonb_build_object('entity', 'buildings_immo', 'ids', jsonb_build_array(v_ba, v_bb)), 1119);
    IF jsonb_array_length(v -> 'items') <> 1 OR (v #>> '{items,0,key}')::int <> v_ba THEN RAISE EXCEPTION 'Lookup ids verrät B: %', v; END IF;

    -- Ändern zum Stichtag: fremder Datensatz nicht auffindbar, Umhängen in fremdes Haus scheitert ohne Spur
    v_m := pg_temp.fail_msg(format($q$SELECT immo_api('immo_api_entity_change_from', '{"entity":"units_immo","id":%s,"effective_on":"2023-01-01","values":{"name":"x"}}'::jsonb, 1119)$q$, v_ub));
    IF v_m <> 'IMMO_NOT_FOUND' THEN RAISE EXCEPTION 'change_from fremde Einheit: %', v_m; END IF;
    v_m := pg_temp.fail_msg(format($q$SELECT immo_api('immo_api_entity_change_from', '{"entity":"units_immo","id":%s,"effective_on":"2023-01-01","values":{"building_id":%s}}'::jsonb, 1119)$q$, v_ua, v_bb));
    IF v_m NOT IN ('IMMO_FORBIDDEN', 'IMMO_REFERENCE') THEN RAISE EXCEPTION 'change_from ins fremde Haus: %', v_m; END IF;
    IF (SELECT count(*) FROM units_immo WHERE name = 'P979 Einheit A') <> 1 OR (SELECT valid_to FROM units_immo WHERE id = v_ua) IS NOT NULL THEN RAISE EXCEPTION 'Einheit A nach gescheitertem change_from verändert'; END IF;
    v := immo_api('immo_api_entity_change_from', jsonb_build_object('entity', 'units_immo', 'id', v_ua, 'effective_on', '2023-01-01', 'values', jsonb_build_object('name', 'P979 Einheit A neu')), 1119);
    IF (SELECT valid_to FROM units_immo WHERE id = v_ua) <> DATE '2022-12-31' THEN RAISE EXCEPTION 'alte Zeile nicht geschlossen'; END IF;

    -- Nur das Haus A zugeordnet (1121): Haus A und seine Einheiten ja, Haus B und Eigentümer nein
    v := immo_api('immo_api_entity_list', '{"entity":"buildings_immo","limit":500}'::jsonb, 1121);
    IF v::text LIKE '%P979 Haus B%' OR v::text NOT LIKE '%P979 Haus A%' THEN RAISE EXCEPTION 'Hauszuordnung: %', left(v::text, 300); END IF;
    v := immo_api('immo_api_entity_list', '{"entity":"units_immo","limit":500}'::jsonb, 1121);
    IF v::text LIKE '%Einheit B%' OR v::text NOT LIKE '%Einheit A%' THEN RAISE EXCEPTION 'Einheiten der Hauszuordnung: %', left(v::text, 300); END IF;
    v := immo_api('immo_api_entity_list', '{"entity":"owners_immo","limit":500}'::jsonb, 1121);
    IF v::text LIKE '%P979 Eigentümer B%' THEN RAISE EXCEPTION 'Hauszuordnung sieht Eigentümer B'; END IF;
    v_m := pg_temp.fail_msg(format($q$SELECT immo_api('immo_api_entity_save', '{"entity":"units_immo","id":%s,"values":{"building_id":%s}}'::jsonb, 1121)$q$, (SELECT id FROM units_immo WHERE building_id = v_ba AND valid_to IS NULL LIMIT 1), v_bb));
    IF v_m NOT IN ('IMMO_FORBIDDEN', 'IMMO_NOT_FOUND') THEN RAISE EXCEPTION 'Umhängen der Hauszuordnung: %', v_m; END IF;

    -- Benutzer ohne Schreibrecht: Anlegen, Ändern, Löschen, Ändern zum Stichtag
    v_m := pg_temp.fail_msg(format($q$SELECT immo_api('immo_api_entity_change_from', '{"entity":"units_immo","id":%s,"effective_on":"2023-01-01","values":{"name":"x"}}'::jsonb, 1120)$q$, v_ub));
    IF v_m <> 'IMMO_FORBIDDEN' THEN RAISE EXCEPTION 'Nur-Lesen change_from: %', v_m; END IF;
    v_m := pg_temp.fail_msg(format($q$SELECT immo_api('immo_api_entity_save', '{"entity":"units_immo","values":{"building_id":%s,"name":"x","unit_type_code":"apartment","valid_from":"2020-01-01"}}'::jsonb, 1120)$q$, v_bb));
    IF v_m <> 'IMMO_FORBIDDEN' THEN RAISE EXCEPTION 'Nur-Lesen legt an: %', v_m; END IF;
    v := immo_api('immo_api_meta_entity', '{"entity":"units_immo"}'::jsonb, 1120);
    IF v #>> '{access,create}' <> 'false' OR v #>> '{access,update}' <> 'false' OR v #>> '{access,delete}' <> 'false' THEN RAISE EXCEPTION 'Meta-Rechte Nur-Lesen: %', v -> 'access'; END IF;
    v := immo_api('immo_api_entity_get', jsonb_build_object('entity', 'units_immo', 'id', v_ub), 1120);
    IF v #>> '{access,update}' <> 'false' OR v #>> '{access,delete}' <> 'false' THEN RAISE EXCEPTION 'Datensatz-Rechte Nur-Lesen: %', v -> 'access'; END IF;
    RAISE NOTICE 'OK 979-generic-scope2';
END $$;
ROLLBACK;
