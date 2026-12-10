-- 701-p6-dokumente.sql: Paket 6, Dokumente (A18): Ablage, Dublette, Fassung, N:M-Verknüpfung, Liste, Checkliste, Suche, Löschschutz, Belegpaket, Zugriffsprotokoll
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
    v_p integer; v_o1 integer; v_o2 integer; v_b integer; v_u integer; v_c integer; v_t integer;
    v jsonb; v_d1 integer; v_d2 integer; v_d3 integer; v_dup integer; v_link bigint; v_n integer;
BEGIN
    PERFORM set_config('oserp.employee_id', '1119', true);
    INSERT INTO parties_immo (party_type_code) VALUES ('natural_person') RETURNING id INTO v_p;
    INSERT INTO party_names_immo (party_id, name, valid_from) VALUES (v_p, 'Mustermann (Test P6)', DATE '2020-01-01');
    INSERT INTO owners_immo (party_id, code, short_name, management_type_code, valid_from) VALUES (v_p, 'P6-O1', 'Eigentümer P6 eins', 'own', DATE '2020-01-01') RETURNING id INTO v_o1;
    INSERT INTO owners_immo (party_id, code, short_name, management_type_code, valid_from) VALUES (v_p, 'P6-O2', 'Eigentümer P6 zwei', 'own', DATE '2020-01-01') RETURNING id INTO v_o2;
    INSERT INTO buildings_immo (code, name, building_type_code, street, city, valid_from) VALUES ('P6-B1', 'Haus P6', 'apartment_building', 'Beispielweg 1', 'Beispielstadt', DATE '2020-01-01') RETURNING id INTO v_b;
    INSERT INTO units_immo (building_id, unit_no, name, unit_type_code, valid_from) VALUES (v_b, 'WE1', 'Wohnung 1', 'apartment', DATE '2020-01-01') RETURNING id INTO v_u;

    -- 1. Ablage mit Hash; Aufbewahrung aus dem Dokumenttyp
    v := immo_document_register(jsonb_build_object('file_hash', repeat('a1', 32), 'title', 'Rechnung Beispiel', 'document_type_code', 'utility_invoice', 'owner_id', v_o1,
            'doc_date', '2026-03-01', 'content_to', '2025-10-31', 'text_content', 'Strom Arbeitspreis 3200 kWh Grundpreis', 'main_entity_type', 'building', 'main_entity_id', v_b));
    v_d1 := (v ->> 'document_id')::integer;
    IF NOT (v ->> 'ok')::boolean OR (v ->> 'duplicate')::boolean OR v_d1 IS NULL THEN RAISE EXCEPTION 'Ablage: %', v; END IF;
    IF (v ->> 'retention_until') IS NULL THEN RAISE EXCEPTION 'Aufbewahrung fehlt: %', v; END IF;
    IF NOT EXISTS (SELECT 1 FROM document_links_immo WHERE document_id = v_d1 AND entity_type = 'building' AND entity_id = v_b) THEN RAISE EXCEPTION 'Hauptverknüpfung fehlt'; END IF;
    RAISE NOTICE 'OK 701.1 Ablage mit Aufbewahrungsfrist %', v ->> 'retention_until';

    -- 2. Dublette (gleicher Eigentümer, gleicher Hash): kein neuer Satz, Verweis; anderer Eigentümer darf dieselbe Datei haben
    v := immo_document_register(jsonb_build_object('file_hash', repeat('a1', 32), 'title', 'Noch einmal', 'document_type_code', 'utility_invoice', 'owner_id', v_o1));
    IF NOT (v ->> 'duplicate')::boolean OR (v ->> 'duplicate_of')::integer <> v_d1 THEN RAISE EXCEPTION 'Dublette: %', v; END IF;
    SELECT count(*) INTO v_n FROM documents_immo WHERE file_hash = repeat('a1', 32) AND owner_id = v_o1;
    IF v_n <> 1 THEN RAISE EXCEPTION 'Dublette angelegt: %', v_n; END IF;
    v := immo_document_register(jsonb_build_object('file_hash', repeat('a1', 32), 'title', 'Andere Firma', 'document_type_code', 'utility_invoice', 'owner_id', v_o2));
    IF (v ->> 'duplicate')::boolean THEN RAISE EXCEPTION 'Dublette über Eigentümer hinweg: %', v; END IF;
    RAISE NOTICE 'OK 701.2 Dublette erkannt, je Eigentümer eine';

    -- 3. Fehlerfälle
    PERFORM pg_temp.expect_fail($q$SELECT immo_document_register('{"title": "x"}'::jsonb)$q$, 'IMMO_PARAM');
    PERFORM pg_temp.expect_fail($q$SELECT immo_document_register('{"file_hash": "nichthex", "title": "x"}'::jsonb)$q$, 'IMMO_PARAM');
    PERFORM pg_temp.expect_fail($q$SELECT immo_document_register('{"file_hash": "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa", "title": "x", "document_type_code": "gibtsnicht"}'::jsonb)$q$, 'IMMO_DOCUMENT_TYPE_UNKNOWN');
    PERFORM pg_temp.expect_fail($q$SELECT immo_document_register('{"file_hash": "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa", "title": 5, "main_entity_type": "building"}'::jsonb)$q$, 'IMMO_PARAM');
    RAISE NOTICE 'OK 701.3 Fehlerfälle';

    -- 4. Neue Fassung ersetzt die alte als aktuelle
    v := immo_document_register(jsonb_build_object('file_hash', repeat('b2', 32), 'title', 'Rechnung Beispiel, korrigiert', 'document_type_code', 'utility_invoice', 'owner_id', v_o1, 'supersedes_id', v_d1));
    v_d2 := (v ->> 'document_id')::integer;
    IF (v ->> 'version_no')::integer <> 2 OR (SELECT is_current FROM documents_immo WHERE id = v_d1) OR NOT (SELECT is_current FROM documents_immo WHERE id = v_d2) THEN RAISE EXCEPTION 'Fassung: %', v; END IF;
    PERFORM pg_temp.expect_fail(format($q$SELECT immo_document_register('{"file_hash": "cccccccccccccccccccccccccccccccc", "title": "x", "supersedes_id": %s}'::jsonb)$q$, v_d1), 'IMMO_PARAM');
    RAISE NOTICE 'OK 701.4 Neue Fassung';

    -- 5. N:M-Verknüpfung (A18): ein Dokument an mehrere Sachen, idempotent, Lösen mit Nachweis
    v_link := immo_document_link(v_d2, 'unit', v_u, 'attachment');
    IF immo_document_link(v_d2, 'unit', v_u, 'attachment') <> v_link THEN RAISE EXCEPTION 'Verknüpfung nicht idempotent'; END IF;
    PERFORM immo_document_link(v_d2, 'owner', v_o1, 'attachment');
    SELECT count(*) INTO v_n FROM document_links_immo WHERE document_id = v_d2 AND valid_to IS NULL;
    IF v_n < 2 THEN RAISE EXCEPTION 'N:M: %', v_n; END IF;
    PERFORM pg_temp.expect_fail(format($q$SELECT immo_document_link(%s, 'gibtsnicht', 1, 'attachment')$q$, v_d2));
    v := immo_document_list('unit', v_u, '{}'::jsonb);
    IF jsonb_array_length(v -> 'documents') <> 1 THEN RAISE EXCEPTION 'Liste Einheit: %', v; END IF;
    -- Dokumente des Hauses samt Einheiten (with_related)
    v := immo_document_list('building', v_b, '{"with_related": true}'::jsonb);
    IF NOT EXISTS (SELECT 1 FROM jsonb_array_elements(v -> 'documents') x WHERE (x ->> 'id')::integer = v_d2) THEN RAISE EXCEPTION 'Liste mit Umfeld: %', v; END IF;
    v := immo_document_unlink(v_link);
    IF jsonb_array_length(immo_document_list('unit', v_u, '{}'::jsonb) -> 'documents') <> 0 THEN RAISE EXCEPTION 'Verknüpfung nicht gelöst'; END IF;
    IF NOT EXISTS (SELECT 1 FROM document_links_immo WHERE id = v_link) THEN RAISE EXCEPTION 'Verknüpfungszeile darf nicht verschwinden'; END IF;
    RAISE NOTICE 'OK 701.5 Verknüpfung N:M, idempotent, Lösen mit Nachweis';

    -- 6. Volltextsuche, Eigentümersicht
    v := immo_document_search('korrigiert', '{}'::jsonb);
    IF jsonb_array_length(v -> 'hits') < 1 THEN RAISE EXCEPTION 'Suche: %', v; END IF;
    RAISE NOTICE 'OK 701.6 Volltextsuche';

    -- 7. Löschschutz: Aufbewahrungsfrist und Rechtssperre
    PERFORM pg_temp.expect_fail(format($q$SELECT immo_document_delete(%s, 'weg damit')$q$, v_d2), 'IMMO_');
    UPDATE documents_immo SET legal_hold = true WHERE id = v_d1;
    PERFORM pg_temp.expect_fail(format($q$DELETE FROM documents_immo WHERE id = %s$q$, v_d1));
    PERFORM pg_temp.expect_fail(format($q$UPDATE documents_immo SET file_hash = repeat('f', 32) WHERE id = %s$q$, v_d1));
    RAISE NOTICE 'OK 701.7 Löschschutz und Rechtssperre';

    -- 8. Zugriffsprotokoll ohne Klartext
    IF NOT EXISTS (SELECT 1 FROM document_access_logs_immo WHERE document_id = v_d1 AND action_code = 'upload') THEN RAISE EXCEPTION 'Zugriffsprotokoll fehlt'; END IF;
    RAISE NOTICE 'OK 701.8 Zugriffsprotokoll';

    -- 9. Checkliste der Objektakte: Dokumenttypen der Ebene, vorhanden oder fehlend
    v := immo_document_checklist('building', v_b);
    IF v IS NULL OR jsonb_typeof(v -> 'items') <> 'array' THEN RAISE EXCEPTION 'Checkliste: %', v; END IF;
    RAISE NOTICE 'OK 701.9 Checkliste (% Zeilen)', jsonb_array_length(v -> 'items');
END
$$;
ROLLBACK;
