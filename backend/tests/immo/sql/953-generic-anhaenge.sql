-- 953-generic-anhaenge.sql: Paket 8, Tabelle mit polymorphem Bezug (Fristen, Notizen) und Anhänge am Datensatz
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
    v jsonb; v_e integer := 1119; v_f jsonb; v_b integer; v_u integer; v_d1 integer; v_n1 integer;
BEGIN
    DELETE FROM user_scopes_immo;
    v := immo_api('immo_api_entity_save', '{"entity":"buildings_immo","values":{"name":"P8 Anhangshaus","building_type_code":"apartment_building","street":"Beispielweg 1","valid_from":"2020-01-01"}}'::jsonb, v_e);
    v_b := (v ->> 'key')::integer;
    v := immo_api('immo_api_entity_save', jsonb_build_object('entity', 'units_immo', 'values', jsonb_build_object('building_id', v_b, 'name', 'P8 Wohnung 1', 'unit_type_code', 'apartment', 'valid_from', '2020-01-01')), v_e);
    v_u := (v ->> 'key')::integer;
    -- polymorphe Fristen über die generische Schicht anlegen
    v := immo_api('immo_api_entity_save', jsonb_build_object('entity', 'deadlines_immo', 'values', jsonb_build_object('entity_type', 'building', 'entity_id', v_b, 'title', 'P8 Dachprüfung', 'due_on', CURRENT_DATE + 3, 'deadline_type_code', 'follow_up', 'status_code', 'open')), v_e);
    v_d1 := (v ->> 'key')::integer;
    IF v #>> '{labels,entity_type}' IS NULL OR v ->> 'label' <> 'P8 Dachprüfung' THEN RAISE EXCEPTION 'Frist: %', v; END IF;
    v := immo_api('immo_api_entity_save', jsonb_build_object('entity', 'notes_immo', 'values', jsonb_build_object('entity_type', 'building', 'entity_id', v_b, 'body', 'P8 Notiz zum Haus')), v_e);
    v_n1 := (v ->> 'key')::integer;
    -- Verweis auf ein nicht vorhandenes Objekt: Meldung statt Rohfehler
    v_f := pg_temp.fail_params(format($q$SELECT immo_api('immo_api_entity_save', '{"entity":"deadlines_immo","values":{"entity_type":"building","entity_id":%s,"title":"x","due_on":"2030-01-01","deadline_type_code":"follow_up","status_code":"open"}}'::jsonb, 1119)$q$, v_b + 99999));
    IF v_f ->> 'message' <> 'IMMO_REFERENCE' THEN RAISE EXCEPTION 'nicht vorhandener Bezug: %', v_f; END IF;
    v_f := pg_temp.fail_params($q$SELECT immo_api('immo_api_entity_save', '{"entity":"deadlines_immo","values":{"entity_type":"gibt_es_nicht","entity_id":1,"title":"x","due_on":"2030-01-01","deadline_type_code":"follow_up","status_code":"open"}}'::jsonb, 1119)$q$);
    IF v_f ->> 'message' <> 'IMMO_REFERENCE' OR v_f #>> '{detail,params,field}' <> 'entity_type' THEN RAISE EXCEPTION 'unbekannter Entitätstyp: %', v_f; END IF;
    -- Anhänge am Datensatz
    v := immo_api('immo_api_entity_get', jsonb_build_object('entity', 'buildings_immo', 'id', v_b), v_e);
    IF v #>> '{attachments,entity_type}' <> 'building' OR (v #>> '{attachments,notes}')::integer <> 1 OR (v #>> '{attachments,deadlines_open}')::integer <> 1 THEN RAISE EXCEPTION 'Anhangszähler: %', v -> 'attachments'; END IF;
    IF NOT EXISTS (SELECT 1 FROM jsonb_array_elements(v -> 'children') c WHERE c ->> 'entity' = 'units_immo' AND (c ->> 'count')::integer = 1) THEN RAISE EXCEPTION 'Kind-Zähler Einheiten: %', v -> 'children'; END IF;
    -- Liste der Fristen eines Hauses über den polymorphen Bezug
    v := immo_api('immo_api_entity_list', jsonb_build_object('entity', 'deadlines_immo', 'filter', jsonb_build_array(jsonb_build_object('column', 'entity_type', 'value', 'building'), jsonb_build_object('column', 'entity_id', 'value', v_b))), v_e);
    IF (v ->> 'total')::integer <> 1 THEN RAISE EXCEPTION 'Fristenliste: %', left(v::text, 300); END IF;
    -- Einheit hat Anhänge, aber andere Zähler als das Haus
    v := immo_api('immo_api_entity_get', jsonb_build_object('entity', 'unit', 'id', v_u), v_e);
    IF (v #>> '{attachments,notes}')::integer <> 0 THEN RAISE EXCEPTION 'Einheit ohne Notizen: %', v -> 'attachments'; END IF;
    -- Löschen räumt die Anhänge auf (Aufräum-Trigger), Einheit zuerst (RESTRICT)
    v_f := pg_temp.fail_params(format($q$SELECT immo_api('immo_api_entity_delete', '{"entity":"buildings_immo","id":%s}'::jsonb, 1119)$q$, v_b));
    IF v_f ->> 'message' <> 'IMMO_IN_USE' THEN RAISE EXCEPTION 'Haus mit Einheit: %', v_f; END IF;
    PERFORM immo_api('immo_api_entity_delete', jsonb_build_object('entity', 'units_immo', 'id', v_u), v_e);
    v := immo_api('immo_api_entity_delete', jsonb_build_object('entity', 'buildings_immo', 'id', v_b), v_e);
    IF EXISTS (SELECT 1 FROM notes_immo WHERE id = v_n1) OR EXISTS (SELECT 1 FROM deadlines_immo WHERE id = v_d1) THEN RAISE EXCEPTION 'Anhänge nicht aufgeräumt'; END IF;
    RAISE NOTICE 'OK 953-generic-anhaenge';
END $$;
ROLLBACK;
