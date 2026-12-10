-- 970-generic-start-suche.sql: Paket 8, Start (boot) und globale Suche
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
-- Fehler mit Feldbezug: liefert Meldung und Parameter des Fehlers (DETAIL) als jsonb
CREATE FUNCTION pg_temp.fail_params(p_sql text) RETURNS jsonb LANGUAGE plpgsql AS $f$
DECLARE v_d text;
BEGIN
    BEGIN
        EXECUTE p_sql;
    EXCEPTION WHEN OTHERS THEN
        GET STACKED DIAGNOSTICS v_d = PG_EXCEPTION_DETAIL;
        RETURN jsonb_build_object('message', SQLERRM, 'detail', CASE WHEN v_d ~ '^\{' THEN v_d::jsonb END);
    END;
    RAISE EXCEPTION 'Erwartete Ablehnung blieb aus: %', left(p_sql, 150);
END
$f$;
DO $$
DECLARE
    v jsonb; v2 jsonb; v_p integer; v_o integer; v_b integer; k text; v_f jsonb;
BEGIN
    DELETE FROM user_scopes_immo;
    v := immo_api('immo_api_boot', '{}'::jsonb, 1119);
    FOREACH k IN ARRAY ARRAY['today','employee_id','permissions','settings','areas','entities','entities_version','catalogs','counters','sensitive_visible'] LOOP
        IF NOT jsonb_exists(v, k) THEN RAISE EXCEPTION 'boot ohne %', k; END IF;
    END LOOP;
    IF (v ->> 'employee_id')::integer <> 1119 OR (v ->> 'today')::date <> CURRENT_DATE THEN RAISE EXCEPTION 'boot Kopf: %', left(v::text, 200); END IF;
    IF jsonb_array_length(v -> 'entities') < 700 THEN RAISE EXCEPTION 'Verzeichnis zu klein: %', jsonb_array_length(v -> 'entities'); END IF;
    IF jsonb_array_length(v -> 'areas') < 10 THEN RAISE EXCEPTION 'Bereiche: %', jsonb_array_length(v -> 'areas'); END IF;
    IF jsonb_typeof(v -> 'catalogs') <> 'object' OR NOT jsonb_exists(v -> 'catalogs', 'unit_types_immo') THEN RAISE EXCEPTION 'Kataloge fehlen: %', (SELECT string_agg(k, ',') FROM jsonb_object_keys(v -> 'catalogs') k LIMIT 5); END IF;
    IF v ->> 'entities_version' <> immo_api('immo_api_meta_entities', '{"slim":true}'::jsonb, 1119) ->> 'version' THEN RAISE EXCEPTION 'Verzeichnisversion weicht ab'; END IF;
    -- keine geheimen Einstellungen oder Schlüssel im Start
    IF v ->> 'settings' ~* '(password|passwort|secret|token|api_key)' THEN RAISE EXCEPTION 'Geheimnis in den Einstellungen'; END IF;
    -- Verzeichnis mit bekannter Version: nichts erneut senden
    v2 := immo_api('immo_api_meta_entities', jsonb_build_object('slim', true, 'known_version', v ->> 'entities_version'), 1119);
    IF (v2 ->> 'unchanged')::boolean IS NOT TRUE THEN RAISE EXCEPTION 'known_version ohne unchanged: %', left(v2::text, 200); END IF;
    -- eingeschränkter Benutzer: Zugriffskennzeichen und Maskierung
    INSERT INTO parties_immo (party_type_code) VALUES ('company') RETURNING id INTO v_p;
    INSERT INTO party_names_immo (party_id, name, valid_from) VALUES (v_p, 'P8 Gamma Verwaltung', '2000-01-01');
    INSERT INTO owners_immo (party_id, short_name, valid_from) VALUES (v_p, 'P8 Gamma Eigentümer', '2000-01-01') RETURNING id INTO v_o;
    INSERT INTO buildings_immo (name, building_type_code, valid_from) VALUES ('P8 Gamma Haus', 'apartment_building', '2000-01-01') RETURNING id INTO v_b;
    INSERT INTO ownerships_immo (building_id, holder_owner_id, valid_from) VALUES (v_b, v_o, '2000-01-01');
    INSERT INTO user_scopes_immo (employee_id, role_code, owner_id, valid_from) VALUES (1119, 'readonly', v_o, '2000-01-01');
    v := immo_api('immo_api_boot', '{}'::jsonb, 1119);
    IF (v ->> 'sensitive_visible')::boolean THEN RAISE EXCEPTION 'Sensibles sichtbar für Nur-Lesen'; END IF;
    IF NOT EXISTS (SELECT 1 FROM jsonb_array_elements(v -> 'entities') e WHERE e ->> 'entity' = 'buildings_immo' AND (e #>> '{access,read}')::boolean AND NOT (e #>> '{access,update}')::boolean) THEN RAISE EXCEPTION 'Zugriffskennzeichen Nur-Lesen falsch'; END IF;
    -- globale Suche: findet im Sichtbereich, gruppiert, mit Ziel
    v := immo_api('immo_api_search', '{"text":"P8 Gamma"}'::jsonb, 1119);
    IF jsonb_array_length(v -> 'items') < 3 THEN RAISE EXCEPTION 'Suche findet zu wenig: %', left(v::text, 400); END IF;
    IF NOT EXISTS (SELECT 1 FROM jsonb_array_elements(v -> 'items') i WHERE i ->> 'type' = 'building' AND i #>> '{target,type}' IS NOT NULL AND i #>> '{target,id}' IS NOT NULL) THEN RAISE EXCEPTION 'Suchziel fehlt: %', left(v::text, 400); END IF;
    IF NOT EXISTS (SELECT 1 FROM jsonb_array_elements(v -> 'groups') g WHERE g ->> 'type' = 'party') THEN RAISE EXCEPTION 'Gruppe Personen fehlt'; END IF;
    -- Typenfilter und kurze Eingabe
    v := immo_api('immo_api_search', '{"text":"P8 Gamma","types":["building"]}'::jsonb, 1119);
    IF EXISTS (SELECT 1 FROM jsonb_array_elements(v -> 'items') i WHERE i ->> 'type' <> 'building') OR jsonb_array_length(v -> 'items') <> 1 THEN RAISE EXCEPTION 'Typenfilter: %', left(v::text, 300); END IF;
    v := immo_api('immo_api_search', '{"text":"P"}'::jsonb, 1119);
    IF jsonb_array_length(v -> 'items') <> 0 THEN RAISE EXCEPTION 'Zu kurze Eingabe liefert Treffer'; END IF;
    -- Begrenzung je Gruppe
    v := immo_api('immo_api_search', '{"text":"a","limit":1000}'::jsonb, 1119);
    IF EXISTS (SELECT 1 FROM jsonb_array_elements(v -> 'groups') g WHERE (g ->> 'count')::integer > 20) THEN RAISE EXCEPTION 'Gruppe über Obergrenze'; END IF;
    -- ohne Benutzer kein Zugriff
    v_f := pg_temp.fail_params($q$SELECT immo_api('immo_api_boot', '{}'::jsonb, NULL)$q$);
    IF v_f ->> 'message' <> 'IMMO_FORBIDDEN' THEN RAISE EXCEPTION 'boot ohne Benutzer: %', v_f; END IF;
    RAISE NOTICE 'OK 970-generic-start-suche';
END $$;
ROLLBACK;
