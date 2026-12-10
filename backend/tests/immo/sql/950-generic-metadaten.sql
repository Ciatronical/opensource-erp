-- 950-generic-metadaten.sql: Paket 8, Verzeichnis und Feldbeschreibung der generischen Entitäten (drei sehr verschiedene Tabellen)
-- Frei erfundene Daten.
\set VERBOSITY terse
BEGIN;
CREATE FUNCTION pg_temp.expect_fail(p_sql text, p_fragment text DEFAULT NULL) RETURNS void LANGUAGE plpgsql AS $f$
BEGIN
    BEGIN
        EXECUTE p_sql;
    EXCEPTION WHEN OTHERS THEN
        IF p_fragment IS NOT NULL AND position(p_fragment IN SQLERRM) = 0 THEN
            RAISE EXCEPTION 'Falsche Ablehnung: % (erwartet: %)', SQLERRM, p_fragment;
        END IF;
        RETURN;
    END;
    RAISE EXCEPTION 'Erwartete Ablehnung blieb aus: %', left(p_sql, 150);
END
$f$;
DO $$
DECLARE
    v jsonb; v_e integer := 1119; v_n integer; v_tbl text; v_m jsonb; v_ver text; r record; v_col jsonb; v_cnt integer;
BEGIN
    DELETE FROM user_scopes_immo;
    -- 1. Verzeichnis
    v := immo_api('immo_api_meta_entities', '{}'::jsonb, v_e);
    IF NOT (v ->> 'ok')::boolean OR (v ->> 'unchanged')::boolean THEN RAISE EXCEPTION 'meta_entities: %', left(v::text, 300); END IF;
    SELECT count(*) INTO v_n FROM pg_class c WHERE c.relkind IN ('r', 'p') AND c.relnamespace = 'public'::regnamespace AND c.relname LIKE '%\_immo' AND c.relname <> 'audit_logs_immo';
    IF jsonb_array_length(v -> 'entities') <> v_n THEN RAISE EXCEPTION 'Verzeichnis vollständig? % von %', jsonb_array_length(v -> 'entities'), v_n; END IF;
    IF jsonb_array_length(v -> 'areas') < 10 THEN RAISE EXCEPTION 'Bereiche fehlen'; END IF;
    IF EXISTS (SELECT 1 FROM jsonb_array_elements(v -> 'entities') e WHERE e ->> 'area' NOT IN (SELECT a ->> 'code' FROM jsonb_array_elements(v -> 'areas') a)) THEN RAISE EXCEPTION 'Entität mit unbekanntem Bereich'; END IF;
    IF EXISTS (SELECT 1 FROM jsonb_array_elements(v -> 'entities') e WHERE e ->> 'entity' = 'audit_logs_immo') THEN RAISE EXCEPTION 'Protokoll darf nicht im Verzeichnis stehen'; END IF;
    IF EXISTS (SELECT 1 FROM jsonb_array_elements(v -> 'entities') e WHERE nullif(e ->> 'name', '') IS NULL) THEN RAISE EXCEPTION 'Entität ohne Namen'; END IF;
    IF NOT EXISTS (SELECT 1 FROM jsonb_array_elements(v -> 'entities') e WHERE e ->> 'entity' = 'buildings_immo' AND e ->> 'entity_type' = 'building' AND e ->> 'area' = 'master' AND NOT (e ->> 'catalog')::boolean) THEN RAISE EXCEPTION 'buildings_immo falsch eingeordnet'; END IF;
    IF NOT EXISTS (SELECT 1 FROM jsonb_array_elements(v -> 'entities') e WHERE e ->> 'entity' = 'unit_types_immo' AND (e ->> 'catalog')::boolean) THEN RAISE EXCEPTION 'unit_types_immo ist ein Katalog'; END IF;
    IF NOT EXISTS (SELECT 1 FROM jsonb_array_elements(v -> 'entities') e WHERE (e ->> 'is_child')::boolean AND e ->> 'parent' IS NOT NULL) THEN RAISE EXCEPTION 'keine Kind-Tabellen erkannt'; END IF;
    IF (SELECT count(*) FROM jsonb_array_elements(v -> 'entities') e WHERE (e ->> 'catalog')::boolean) < 300 THEN RAISE EXCEPTION 'zu wenige Kataloge'; END IF;
    -- unverändert mit bekannter Version
    v_ver := v ->> 'version';
    v := immo_api('immo_api_meta_entities', jsonb_build_object('known_version', v_ver), v_e);
    IF NOT (v ->> 'unchanged')::boolean OR v ? 'entities' THEN RAISE EXCEPTION 'known_version: %', left(v::text, 200); END IF;

    -- 2. jede Tabelle ist beschreibbar, listbar und hat Felder (Erreichbarkeit aller Tabellen)
    v_cnt := 0;
    FOR r IN SELECT c.relname::text AS t FROM pg_class c WHERE c.relkind IN ('r', 'p') AND c.relnamespace = 'public'::regnamespace AND c.relname LIKE '%\_immo' AND c.relname <> 'audit_logs_immo' ORDER BY 1 LOOP
        v := immo_api('immo_api_meta_entity', jsonb_build_object('entity', r.t), v_e);
        IF jsonb_array_length(v -> 'meta' -> 'columns') = 0 THEN RAISE EXCEPTION 'Tabelle % ohne Felder', r.t; END IF;
        v := immo_api('immo_api_entity_list', jsonb_build_object('entity', r.t, 'limit', 1), v_e);
        IF NOT (v ->> 'ok')::boolean THEN RAISE EXCEPTION 'Liste % : %', r.t, left(v::text, 200); END IF;
        v_cnt := v_cnt + 1;
    END LOOP;
    IF v_cnt < 780 THEN RAISE EXCEPTION 'nur % Tabellen erreichbar', v_cnt; END IF;

    -- 3a. Katalog (unit_types_immo)
    v := immo_api('immo_api_meta_entity', '{"entity":"unit_types_immo"}'::jsonb, v_e);
    v_m := v -> 'meta';
    IF NOT (v_m ->> 'catalog')::boolean OR v_m -> 'key' <> '["code"]'::jsonb OR (v_m ->> 'has_validity')::boolean THEN RAISE EXCEPTION 'Katalog-Meta: %', left(v_m::text, 300); END IF;
    IF jsonb_array_length(v_m -> 'children') <> 0 THEN RAISE EXCEPTION 'Kataloge haben keine Kind-Listen'; END IF;
    SELECT c INTO v_col FROM jsonb_array_elements(v_m -> 'columns') c WHERE c ->> 'name' = 'usage_class_code';
    IF v_col ->> 'kind' <> 'choice' OR v_col #>> '{ref,entity}' <> 'usage_classes_immo' OR v_col #>> '{ref,type}' <> 'catalog' THEN RAISE EXCEPTION 'choice-Feld: %', v_col; END IF;
    IF jsonb_array_length(v #> '{options,usage_classes_immo,options}') < 3 THEN RAISE EXCEPTION 'Katalogoptionen fehlen'; END IF;
    SELECT c INTO v_col FROM jsonb_array_elements(v_m -> 'columns') c WHERE c ->> 'name' = 'code';
    IF NOT (v_col ->> 'required')::boolean OR NOT (v_col ->> 'is_key')::boolean THEN RAISE EXCEPTION 'code muss Pflicht und Schlüssel sein: %', v_col; END IF;
    SELECT c INTO v_col FROM jsonb_array_elements(v_m -> 'columns') c WHERE c ->> 'name' = 'is_system';
    IF NOT (v_col ->> 'readonly')::boolean THEN RAISE EXCEPTION 'is_system muss schreibgeschützt sein'; END IF;
    SELECT c INTO v_col FROM jsonb_array_elements(v_m -> 'columns') c WHERE c ->> 'name' = 'active';
    IF v_col ->> 'kind' <> 'boolean' OR (v_col -> 'default') <> 'true'::jsonb THEN RAISE EXCEPTION 'active: %', v_col; END IF;

    -- 3b. Fachtabelle mit Zeitraum (contract_items_immo)
    v := immo_api('immo_api_meta_entity', '{"entity":"contract_items_immo"}'::jsonb, v_e);
    v_m := v -> 'meta';
    IF NOT (v_m ->> 'has_validity')::boolean OR (v_m ->> 'catalog')::boolean OR v_m -> 'key' <> '["id"]'::jsonb THEN RAISE EXCEPTION 'Zeitraum-Meta: %', left(v_m::text, 300); END IF;
    IF v_m #>> '{actions,read}' <> 'contract.read' OR v_m #>> '{actions,write}' <> 'contract.write' THEN RAISE EXCEPTION 'Aktionen: %', v_m -> 'actions'; END IF;
    SELECT c INTO v_col FROM jsonb_array_elements(v_m -> 'columns') c WHERE c ->> 'name' = 'amount';
    IF v_col ->> 'kind' <> 'money' OR NOT (v_col ->> 'required')::boolean OR (v_col ->> 'scale')::integer <> 2 OR nullif(v_col ->> 'help', '') IS NULL THEN RAISE EXCEPTION 'amount: %', v_col; END IF;
    SELECT c INTO v_col FROM jsonb_array_elements(v_m -> 'columns') c WHERE c ->> 'name' = 'tax_rate';
    IF v_col ->> 'kind' <> 'percent' THEN RAISE EXCEPTION 'tax_rate: %', v_col; END IF;
    SELECT c INTO v_col FROM jsonb_array_elements(v_m -> 'columns') c WHERE c ->> 'name' = 'contract_id';
    IF v_col ->> 'kind' <> 'reference' OR v_col #>> '{ref,entity}' <> 'contracts_immo' OR v_col #>> '{ref,search_action}' <> 'entityLookup' THEN RAISE EXCEPTION 'contract_id: %', v_col; END IF;
    SELECT c INTO v_col FROM jsonb_array_elements(v_m -> 'columns') c WHERE c ->> 'name' = 'valid_from';
    IF (v_col ->> 'required')::boolean OR NOT (v_col ->> 'default_today')::boolean THEN RAISE EXCEPTION 'valid_from: %', v_col; END IF;
    SELECT c INTO v_col FROM jsonb_array_elements(v_m -> 'columns') c WHERE c ->> 'name' = 'note';
    IF v_col ->> 'kind' <> 'longtext' THEN RAISE EXCEPTION 'note: %', v_col; END IF;
    SELECT c INTO v_col FROM jsonb_array_elements(v_m -> 'columns') c WHERE c ->> 'name' = 'extra';
    IF v_col ->> 'kind' <> 'json' THEN RAISE EXCEPTION 'extra: %', v_col; END IF;
    v := immo_api('immo_api_meta_entity', '{"entity":"rooms_immo"}'::jsonb, v_e);
    IF v #>> '{meta,parent,entity}' <> 'units_immo' OR v #>> '{meta,parent,column}' <> 'unit_id' THEN RAISE EXCEPTION 'Eltern: %', v #> '{meta,parent}'; END IF;
    IF jsonb_array_length(v_m -> 'list_columns') < 3 OR jsonb_array_length(v_m -> 'list_columns') > 8 THEN RAISE EXCEPTION 'Listenspalten: %', v_m -> 'list_columns'; END IF;
    IF v_m -> 'list_columns' ? 'id' OR v_m -> 'list_columns' ? 'created_at' THEN RAISE EXCEPTION 'technische Spalten in der Liste'; END IF;

    -- 3c. Tabelle mit polymorphen Anhängen (buildings_immo): Kind-Tabellen und Anhangserlaubnis
    v := immo_api('immo_api_meta_entity', '{"entity":"building"}'::jsonb, v_e);   -- auch über den Entitätstyp
    v_m := v -> 'meta';
    IF v_m ->> 'entity' <> 'buildings_immo' THEN RAISE EXCEPTION 'Auflösung über Entitätstyp: %', v_m ->> 'entity'; END IF;
    IF v_m #>> '{attachments,entity_type}' <> 'building' OR NOT (v_m #>> '{attachments,documents}')::boolean OR NOT (v_m #>> '{attachments,notes}')::boolean THEN RAISE EXCEPTION 'Anhänge: %', v_m -> 'attachments'; END IF;
    IF NOT EXISTS (SELECT 1 FROM jsonb_array_elements(v_m -> 'children') c WHERE c ->> 'entity' = 'units_immo' AND c ->> 'column' = 'building_id') THEN RAISE EXCEPTION 'Kind-Liste ohne Einheiten'; END IF;
    IF v_m ->> 'description' IS NULL THEN RAISE EXCEPTION 'Beschreibung aus dem Tabellenkommentar fehlt'; END IF;

    -- Version stabil und cachebar
    v := immo_api('immo_api_meta_entity', '{"entity":"buildings_immo"}'::jsonb, v_e);
    v_ver := v ->> 'version';
    v := immo_api('immo_api_meta_entity', jsonb_build_object('entity', 'buildings_immo', 'known_version', v_ver), v_e);
    IF NOT (v ->> 'unchanged')::boolean OR v ? 'meta' OR NOT v ? 'options' THEN RAISE EXCEPTION 'known_version Entität: %', left(v::text, 200); END IF;
    IF (immo_api('immo_api_meta_entity', '{"entity":"buildings_immo"}'::jsonb, v_e) ->> 'version') <> v_ver THEN RAISE EXCEPTION 'Version nicht stabil'; END IF;

    -- verborgene Spalten und gesperrte Tabellen
    FOR r IN SELECT t FROM (VALUES ('ai_extractions_immo'), ('data_rooms_immo'), ('documents_immo'), ('import_rows_immo')) x(t) LOOP
        v := immo_api('immo_api_meta_entity', jsonb_build_object('entity', r.t), v_e);
        IF EXISTS (SELECT 1 FROM jsonb_array_elements(v -> 'meta' -> 'columns') c WHERE c ->> 'name' IN ('raw_response', 'token_hash', 'text_tsv', 'raw_data')) THEN RAISE EXCEPTION 'verborgene Spalte in %', r.t; END IF;
    END LOOP;
    PERFORM pg_temp.expect_fail($q$SELECT immo_api('immo_api_meta_entity', '{"entity":"audit_logs_immo"}'::jsonb, 1119)$q$, 'IMMO_ENTITY_UNKNOWN');
    PERFORM pg_temp.expect_fail($q$SELECT immo_api('immo_api_meta_entity', '{"entity":"employee"}'::jsonb, 1119)$q$, 'IMMO_');
    PERFORM pg_temp.expect_fail($q$SELECT immo_api('immo_api_meta_entity', '{"entity":"ap_immo"}'::jsonb, 1119)$q$, 'IMMO_ENTITY_UNKNOWN');
    -- IBAN-Spalte als vertraulich gekennzeichnet
    v := immo_api('immo_api_meta_entity', '{"entity":"party_bank_accounts_immo"}'::jsonb, v_e);
    IF NOT EXISTS (SELECT 1 FROM jsonb_array_elements(v -> 'meta' -> 'columns') c WHERE c ->> 'name' = 'iban' AND (c ->> 'sensitive')::boolean) THEN RAISE EXCEPTION 'iban nicht vertraulich'; END IF;
    RAISE NOTICE 'OK 950-generic-metadaten';
END $$;
ROLLBACK;
