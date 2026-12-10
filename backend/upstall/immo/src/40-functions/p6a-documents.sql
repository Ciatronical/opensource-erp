-- ============================================================================
-- Paket 6a: Dokumente (Bereich 40)
-- Ablage mit Hash und Dublettenerkennung, Aufbewahrung, Zugriffsprotokoll, N:M-Verknüpfung (A18), Listen je Messstelle, Haus, Vertrag,
-- Objektakte-Checkliste, Volltextsuche, Belegpaket einer Abrechnung. Die Datei liegt im Dateisystem, hier stehen nur Metadaten.
-- Abweichungen vom Entwurf 40: Dubletten melden immo_document_register nicht als Fehler, sondern als Ergebnis (duplicate = true,
-- duplicate_of), damit ein Upload-Stapel mit vielen Dateien nicht an einer Dublette abbricht.
-- ============================================================================

-- Zahl aus Anzeige oder Beleg lesen: Komma ist Dezimalzeichen, mehrfache Punkte sind Tausendertrenner, ein einzelner Punkt Dezimalpunkt.
-- Nicht lesbar ergibt NULL (der Aufrufer meldet das als Befund, nie als Rohfehler).
CREATE OR REPLACE FUNCTION immo_parse_number(p_text text) RETURNS numeric LANGUAGE plpgsql IMMUTABLE AS $$
DECLARE
    v text := regexp_replace(btrim(COALESCE(p_text, '')), '[[:space:]'']', '', 'g');
    v_commas integer;
    v_dots integer;
BEGIN
    IF v = '' OR v !~ '^[-+]?[0-9.,]+$' THEN RETURN NULL; END IF;
    v_commas := length(v) - length(replace(v, ',', ''));
    v_dots := length(v) - length(replace(v, '.', ''));
    IF v_commas > 0 AND v_dots > 0 THEN
        IF position(',' IN reverse(v)) < position('.' IN reverse(v)) THEN
            v := replace(replace(v, '.', ''), ',', '.');
        ELSE
            v := replace(v, ',', '');
        END IF;
    ELSIF v_commas > 1 THEN
        v := replace(v, ',', '');
    ELSIF v_commas = 1 THEN
        v := replace(v, ',', '.');
    ELSIF v_dots > 1 THEN
        v := replace(v, '.', '');
    END IF;
    IF v !~ '^[-+]?[0-9]+(\.[0-9]+)?$' THEN RETURN NULL; END IF;
    RETURN v::numeric;
END
$$;

-- Editierabstand zweier kurzer Zeichenfolgen (für den unscharfen Abgleich von Zählernummern)
CREATE OR REPLACE FUNCTION immo_levenshtein(p_a text, p_b text) RETURNS integer LANGUAGE plpgsql IMMUTABLE AS $$
DECLARE
    a text := COALESCE(p_a, '');
    b text := COALESCE(p_b, '');
    la integer := length(a);
    lb integer := length(b);
    prev integer[];
    cur integer[];
    i integer;
    j integer;
    cost integer;
BEGIN
    IF la = 0 THEN RETURN lb; END IF;
    IF lb = 0 THEN RETURN la; END IF;
    IF la > 64 OR lb > 64 THEN RETURN GREATEST(la, lb); END IF;
    prev := ARRAY(SELECT generate_series(0, lb));
    FOR i IN 1..la LOOP
        cur := ARRAY[i];
        FOR j IN 1..lb LOOP
            cost := CASE WHEN substr(a, i, 1) = substr(b, j, 1) THEN 0 ELSE 1 END;
            cur := cur || LEAST(prev[j + 1] + 1, cur[j] + 1, prev[j] + cost);
        END LOOP;
        prev := cur;
    END LOOP;
    RETURN prev[lb + 1];
END
$$;

-- Zugriffsprotokoll eines Dokuments (ohne Klartext des Inhalts; Titel und Hash als Metadaten, bleiben nach Löschung erhalten)
CREATE OR REPLACE FUNCTION immo_doc_log(p_document_id integer, p_action text, p_result text DEFAULT 'ok', p_note text DEFAULT NULL,
                                        p_provider text DEFAULT NULL, p_job_id bigint DEFAULT NULL, p_consent_id integer DEFAULT NULL) RETURNS bigint
LANGUAGE plpgsql AS $$
DECLARE
    v_id bigint;
BEGIN
    INSERT INTO document_access_logs_immo (document_id, document_hash, document_title, action_code, employee_id, result, provider_code, ai_job_id, consent_id, note)
    SELECT d.id, d.file_hash, left(COALESCE(d.title, d.original_name), 200), p_action, immo_current_employee(), p_result, p_provider, p_job_id, p_consent_id, p_note
      FROM documents_immo d WHERE d.id = p_document_id
    RETURNING id INTO v_id;
    RETURN v_id;
END
$$;

-- Volltextspalte und Schutz bei Rechtssperre
CREATE OR REPLACE FUNCTION immo_documents_before_write() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
    IF TG_OP = 'UPDATE' AND OLD.legal_hold AND (NEW.file_hash IS DISTINCT FROM OLD.file_hash OR NEW.stored_path IS DISTINCT FROM OLD.stored_path
                                              OR NEW.doc_date IS DISTINCT FROM OLD.doc_date) THEN
        PERFORM immo_raise('document_locked', 'Das Dokument unterliegt einer Rechtssperre (Hash, Ablage und Datum sind unveränderlich)', jsonb_build_object('document_id', OLD.id));
    END IF;
    NEW.text_tsv := to_tsvector('german', COALESCE(NEW.title, '') || ' ' || COALESCE(NEW.text_content, ''));
    RETURN NEW;
END
$$;

CREATE OR REPLACE FUNCTION immo_documents_before_delete() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
    -- Demo-Daten und die Aufräumjobs der Löschfristen dürfen entfernen; sonst schützen Rechtssperre und Aufbewahrungsfrist (GoBD, § 147 AO)
    IF OLD.is_demo THEN RETURN OLD; END IF;
    IF OLD.legal_hold OR (OLD.retention_until IS NOT NULL AND OLD.retention_until >= CURRENT_DATE) THEN
        PERFORM immo_raise('retention_deletion_blocked', 'Das Dokument darf wegen Rechtssperre oder Aufbewahrungsfrist nicht gelöscht werden',
                           jsonb_build_object('document_id', OLD.id, 'retention_until', OLD.retention_until, 'legal_hold', OLD.legal_hold));
    END IF;
    RETURN OLD;
END
$$;

DROP TRIGGER IF EXISTS trg_documents_immo_p6_write ON documents_immo;
CREATE TRIGGER trg_documents_immo_p6_write BEFORE INSERT OR UPDATE ON documents_immo FOR EACH ROW EXECUTE FUNCTION immo_documents_before_write();
DROP TRIGGER IF EXISTS trg_documents_immo_p6_delete ON documents_immo;
CREATE TRIGGER trg_documents_immo_p6_delete BEFORE DELETE ON documents_immo FOR EACH ROW EXECUTE FUNCTION immo_documents_before_delete();

CREATE OR REPLACE FUNCTION immo_notes_before_write() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
    NEW.body_tsv := to_tsvector('german', COALESCE(NEW.title, '') || ' ' || COALESCE(NEW.body, ''));
    RETURN NEW;
END
$$;

DROP TRIGGER IF EXISTS trg_notes_immo_p6_tsv ON notes_immo;
CREATE TRIGGER trg_notes_immo_p6_tsv BEFORE INSERT OR UPDATE ON notes_immo FOR EACH ROW EXECUTE FUNCTION immo_notes_before_write();

-- Ende der Aufbewahrungsfrist eines Dokuments: Anker und Jahre kommen aus dem Dokumenttyp (Daten), nie aus dem Code.
-- NULL = noch nicht bestimmbar (Anker Vertragsende ohne verknüpften Vertrag) oder unbegrenzt (forever, until_done, none).
CREATE OR REPLACE FUNCTION immo_document_retention_until(p_document_id integer) RETURNS date LANGUAGE plpgsql STABLE AS $$
DECLARE
    d documents_immo%ROWTYPE;
    t document_types_immo%ROWTYPE;
    v_base date;
BEGIN
    SELECT * INTO d FROM documents_immo WHERE id = p_document_id;
    IF NOT FOUND THEN RETURN NULL; END IF;
    SELECT * INTO t FROM document_types_immo WHERE code = d.document_type_code;
    IF NOT FOUND OR t.retention_years IS NULL OR t.retention_anchor_code IS NULL THEN RETURN NULL; END IF;
    v_base := CASE t.retention_anchor_code
        WHEN 'doc_year_end' THEN make_date(extract(year FROM COALESCE(d.doc_date, d.created_at::date, CURRENT_DATE))::integer, 12, 31)
        WHEN 'doc_date' THEN d.doc_date
        WHEN 'content_to' THEN d.content_to
        WHEN 'contract_end' THEN (SELECT max(COALESCE(c.valid_to, 'infinity'::date)) FROM document_links_immo l JOIN contracts_immo c ON l.entity_type = 'contract' AND l.entity_id = c.id
                                   WHERE l.document_id = d.id AND l.valid_to IS NULL)
        ELSE NULL END;
    IF v_base IS NULL OR v_base = 'infinity'::date THEN RETURN NULL; END IF;
    RETURN (v_base + make_interval(years => t.retention_years))::date;
END
$$;

-- Dokument ablegen. Pflicht: file_hash (SHA-256 hexadezimal) und Titel oder Originalname.
-- Optional: document_type_code, owner_id, main_entity_type, main_entity_id, source_code, doc_date, content_from, content_to, language, mime_type,
-- format_code, file_size, page_count, stored_path, text_content, text_source_code, pages (Liste von Seitentexten), meta, structured_data,
-- supersedes_id (neue Fassung eines vorhandenen Dokuments). Dublette (gleicher Eigentümer, gleicher Hash, aktuelle Fassung): kein neuer Satz.
CREATE OR REPLACE FUNCTION immo_document_register(p_meta jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE
    v_hash text := lower(immo_pj_text(p_meta, 'file_hash'));
    v_title text := COALESCE(immo_pj_text(p_meta, 'title'), immo_pj_text(p_meta, 'original_name'));
    v_type text := COALESCE(immo_pj_text(p_meta, 'document_type_code'), 'other');
    v_owner integer := immo_pj_int(p_meta, 'owner_id');
    v_met text := immo_pj_text(p_meta, 'main_entity_type');
    v_mei bigint := immo_pj_bigint(p_meta, 'main_entity_id');
    v_src text := COALESCE(immo_pj_text(p_meta, 'source_code'), 'upload');
    v_sup integer := immo_pj_int(p_meta, 'supersedes_id');
    v_fmt text := immo_pj_text(p_meta, 'format_code');
    v_txs text := immo_pj_text(p_meta, 'text_source_code');
    v_dup integer;
    t document_types_immo%ROWTYPE;
    v_old documents_immo%ROWTYPE;
    v_id integer;
    v_ver integer := 1;
    v_role text;
    v_pages jsonb := p_meta -> 'pages';
    v_ret date;
BEGIN
    IF v_hash IS NULL OR v_hash !~ '^[0-9a-f]{32,128}$' THEN
        PERFORM immo_raise('param', 'Der Hash der Datei fehlt oder ist keine Hexadezimalzahl', jsonb_build_object('field', 'file_hash'));
    END IF;
    IF v_title IS NULL THEN PERFORM immo_raise('param', 'Titel oder Originalname fehlt', jsonb_build_object('field', 'title')); END IF;
    SELECT * INTO t FROM document_types_immo WHERE code = v_type AND active;
    IF NOT FOUND THEN PERFORM immo_raise('document_type_unknown', 'Unbekannter Dokumenttyp', jsonb_build_object('document_type_code', v_type)); END IF;
    IF NOT EXISTS (SELECT 1 FROM document_sources_immo WHERE code = v_src) THEN
        PERFORM immo_raise('param', 'Unbekannte Herkunft des Dokuments', jsonb_build_object('field', 'source_code', 'value', v_src));
    END IF;
    IF v_fmt IS NOT NULL AND NOT EXISTS (SELECT 1 FROM document_formats_immo WHERE code = v_fmt) THEN
        PERFORM immo_raise('param', 'Unbekanntes Dateiformat', jsonb_build_object('field', 'format_code', 'value', v_fmt));
    END IF;
    IF v_txs IS NOT NULL AND NOT EXISTS (SELECT 1 FROM text_sources_immo WHERE code = v_txs) THEN
        PERFORM immo_raise('param', 'Unbekannte Herkunft des Textes', jsonb_build_object('field', 'text_source_code', 'value', v_txs));
    END IF;
    IF v_pages IS NOT NULL AND jsonb_typeof(v_pages) <> 'array' THEN
        PERFORM immo_raise('param', 'pages muss eine Liste von Seitentexten sein', jsonb_build_object('field', 'pages'));
    END IF;
    IF (v_met IS NULL) <> (v_mei IS NULL) THEN
        PERFORM immo_raise('param', 'main_entity_type und main_entity_id gehören zusammen', jsonb_build_object('field', 'main_entity_id'));
    END IF;

    SELECT d.id INTO v_dup FROM documents_immo d
     WHERE COALESCE(d.owner_id, 0) = COALESCE(v_owner, 0) AND d.file_hash = v_hash AND d.deleted_at IS NULL AND d.is_current LIMIT 1;
    IF v_dup IS NOT NULL THEN
        PERFORM immo_doc_log(v_dup, 'upload', 'duplicate', 'Dublette beim Ablegen erkannt');
        RETURN immo_ok(jsonb_build_object('duplicate', true, 'duplicate_of', v_dup, 'document_id', v_dup));
    END IF;

    IF v_sup IS NOT NULL THEN
        SELECT * INTO v_old FROM documents_immo WHERE id = v_sup AND deleted_at IS NULL;
        IF NOT FOUND THEN PERFORM immo_raise('not_found', 'Das zu ersetzende Dokument existiert nicht', jsonb_build_object('document_id', v_sup)); END IF;
        IF NOT v_old.is_current THEN
            PERFORM immo_raise('param', 'Das Dokument ist schon durch eine neuere Fassung ersetzt', jsonb_build_object('document_id', v_sup));
        END IF;
        v_ver := v_old.version_no + 1;
        UPDATE documents_immo SET is_current = false WHERE id = v_old.id;
    END IF;

    -- gleichzeitiger zweiter Upload derselben Datei: der eindeutige Index entscheidet, der Verlierer erhält das Ergebnis Dublette statt eines Rohfehlers
    BEGIN
        INSERT INTO documents_immo (document_type_code, title, original_name, stored_path, mime_type, format_code, file_size, file_hash, page_count,
                text_content, text_source_code, language, doc_date, content_from, content_to, status_code, source_code, version_no, supersedes_id,
                is_current, owner_id, main_entity_type, main_entity_id, ai_allowed, contains_personal_data, visibility_code, meta, structured_data,
                received_at, captured_at, created_by)
        VALUES (v_type, v_title, immo_pj_text(p_meta, 'original_name'), immo_pj_text(p_meta, 'stored_path'), immo_pj_text(p_meta, 'mime_type'), v_fmt,
                immo_pj_bigint(p_meta, 'file_size'), v_hash, immo_pj_int(p_meta, 'page_count'),
                immo_pj_text(p_meta, 'text_content'), v_txs, COALESCE(immo_pj_text(p_meta, 'language'), 'de'),
                immo_pj_date(p_meta, 'doc_date'), immo_pj_date(p_meta, 'content_from'), immo_pj_date(p_meta, 'content_to'),
                'uploaded', v_src, v_ver, v_sup, true, v_owner, v_met, v_mei,
                COALESCE(t.ai_allowed, true), COALESCE(t.contains_personal_data, true), COALESCE(t.default_visibility_code, 'internal'),
                p_meta -> 'meta', p_meta -> 'structured_data', immo_pj_ts(p_meta, 'received_at'), immo_pj_ts(p_meta, 'captured_at'), immo_current_employee())
        RETURNING id INTO v_id;
    EXCEPTION WHEN unique_violation THEN
        SELECT d.id INTO v_dup FROM documents_immo d WHERE COALESCE(d.owner_id, 0) = COALESCE(v_owner, 0) AND d.file_hash = v_hash AND d.deleted_at IS NULL LIMIT 1;
        IF v_dup IS NULL THEN RAISE; END IF;
        RETURN immo_ok(jsonb_build_object('duplicate', true, 'duplicate_of', v_dup, 'document_id', v_dup));
    END;

    IF v_pages IS NOT NULL THEN
        INSERT INTO document_pages_immo (document_id, page_no, text_content, text_source_code)
        SELECT v_id, o.n::integer, o.t, v_txs FROM jsonb_array_elements_text(v_pages) WITH ORDINALITY AS o(t, n);
        UPDATE documents_immo SET page_count = COALESCE(page_count, jsonb_array_length(v_pages)),
               text_content = COALESCE(text_content, (SELECT string_agg(text_content, E'\n' ORDER BY page_no) FROM document_pages_immo WHERE document_id = v_id))
         WHERE id = v_id;
    END IF;

    IF v_met IS NOT NULL THEN
        v_role := COALESCE(t.default_link_role_code, 'attachment');
        PERFORM immo_document_link(v_id, v_met, v_mei, v_role);
    END IF;
    v_ret := immo_document_retention_until(v_id);
    UPDATE documents_immo SET retention_until = v_ret WHERE id = v_id;
    PERFORM immo_doc_log(v_id, 'upload', 'ok', NULL);
    RETURN immo_ok(jsonb_build_object('duplicate', false, 'document_id', v_id, 'version_no', v_ver, 'retention_until', v_ret,
                                      'ai_allowed', COALESCE(t.ai_allowed, true)));
END
$$;

-- Dokument an eine beliebige Sache hängen (N:M). Idempotent: gleiche Verknüpfung (Dokument, Sache, Rolle) bleibt eine.
CREATE OR REPLACE FUNCTION immo_document_link(p_document_id integer, p_entity_type text, p_entity_id bigint, p_role text DEFAULT 'attachment',
                                              p_opts jsonb DEFAULT NULL) RETURNS bigint LANGUAGE plpgsql AS $$
DECLARE
    v_role text := COALESCE(NULLIF(btrim(p_role), ''), 'attachment');
    v_id bigint;
    v_ret date;
BEGIN
    IF NOT EXISTS (SELECT 1 FROM documents_immo WHERE id = p_document_id AND deleted_at IS NULL) THEN
        PERFORM immo_raise('not_found', 'Dokument nicht gefunden', jsonb_build_object('document_id', p_document_id));
    END IF;
    IF NOT EXISTS (SELECT 1 FROM entity_types_immo e WHERE e.code = p_entity_type AND e.active) THEN
        PERFORM immo_raise('entity_type_unknown', 'Unbekannter Entitätstyp', jsonb_build_object('entity_type', p_entity_type));
    END IF;
    IF NOT EXISTS (SELECT 1 FROM entity_types_immo e WHERE e.code = p_entity_type AND e.allow_documents) THEN
        PERFORM immo_raise('documents_not_allowed', 'An diesen Entitätstyp lassen sich keine Dokumente hängen', jsonb_build_object('entity_type', p_entity_type));
    END IF;
    IF NOT EXISTS (SELECT 1 FROM document_link_roles_immo WHERE code = v_role) THEN
        PERFORM immo_raise('param', 'Unbekannte Rolle der Verknüpfung', jsonb_build_object('field', 'role', 'value', v_role));
    END IF;
    SELECT l.id INTO v_id FROM document_links_immo l
     WHERE l.document_id = p_document_id AND l.entity_type = p_entity_type AND l.entity_id = p_entity_id AND l.role_code = v_role AND l.valid_to IS NULL LIMIT 1;
    IF v_id IS NOT NULL THEN RETURN v_id; END IF;
    INSERT INTO document_links_immo (document_id, entity_type, entity_id, role_code, page_from, page_to, note, created_by)
    VALUES (p_document_id, p_entity_type, p_entity_id, v_role, immo_pj_int(p_opts, 'page_from'), immo_pj_int(p_opts, 'page_to'), immo_pj_text(p_opts, 'note'), immo_current_employee())
    RETURNING id INTO v_id;
    IF p_entity_type = 'contract' THEN
        v_ret := immo_document_retention_until(p_document_id);
        IF v_ret IS NOT NULL THEN UPDATE documents_immo SET retention_until = v_ret WHERE id = p_document_id; END IF;
    END IF;
    RETURN v_id;
END
$$;

-- Verknüpfung lösen: setzt das Ende der Gültigkeit, die Zeile bleibt als Nachweis
CREATE OR REPLACE FUNCTION immo_document_unlink(p_link_id bigint) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE
    l document_links_immo%ROWTYPE;
BEGIN
    SELECT * INTO l FROM document_links_immo WHERE id = p_link_id;
    IF NOT FOUND THEN PERFORM immo_raise('not_found', 'Verknüpfung nicht gefunden', jsonb_build_object('link_id', p_link_id)); END IF;
    IF l.valid_to IS NULL THEN
        UPDATE document_links_immo SET valid_to = GREATEST(valid_from, CURRENT_DATE) WHERE id = p_link_id;
    END IF;
    RETURN immo_ok(jsonb_build_object('link_id', p_link_id, 'document_id', l.document_id));
END
$$;

-- Sachen, die fachlich zu einer Sache gehören (für "alle Belege dieses Hauses": Einheiten, Messstellen, Geräte, Verträge, Kostenposten)
CREATE OR REPLACE FUNCTION immo_entity_related(p_entity_type text, p_entity_id bigint) RETURNS TABLE (entity_type text, entity_id bigint) LANGUAGE plpgsql STABLE AS $$
BEGIN
    RETURN QUERY SELECT p_entity_type, p_entity_id;
    IF p_entity_type = 'building' THEN
        RETURN QUERY SELECT 'unit'::text, u.id::bigint FROM units_immo u WHERE u.building_id = p_entity_id;
        RETURN QUERY SELECT 'meter_point'::text, m.id::bigint FROM meter_points_immo m WHERE m.building_id = p_entity_id
                     OR m.unit_id IN (SELECT id FROM units_immo WHERE building_id = p_entity_id);
        RETURN QUERY SELECT 'meter_device'::text, d.id::bigint FROM meter_devices_immo d JOIN meter_points_immo m ON m.id = d.meter_point_id
                      WHERE m.building_id = p_entity_id OR m.unit_id IN (SELECT id FROM units_immo WHERE building_id = p_entity_id);
        RETURN QUERY SELECT 'contract'::text, o.contract_id::bigint FROM contract_objects_immo o
                      WHERE o.building_id = p_entity_id OR o.unit_id IN (SELECT id FROM units_immo WHERE building_id = p_entity_id);
        RETURN QUERY SELECT 'cost_item'::text, c.id::bigint FROM cost_items_immo c WHERE c.building_id = p_entity_id;
    ELSIF p_entity_type = 'unit' THEN
        RETURN QUERY SELECT 'meter_point'::text, m.id::bigint FROM meter_points_immo m WHERE m.unit_id = p_entity_id;
        RETURN QUERY SELECT 'contract'::text, o.contract_id::bigint FROM contract_objects_immo o WHERE o.unit_id = p_entity_id;
    ELSIF p_entity_type = 'meter_point' THEN
        RETURN QUERY SELECT 'meter_device'::text, d.id::bigint FROM meter_devices_immo d WHERE d.meter_point_id = p_entity_id;
        RETURN QUERY SELECT 'meter_reading'::text, r.id FROM meter_readings_immo r WHERE r.meter_point_id = p_entity_id;
        RETURN QUERY SELECT 'supply_contract'::text, s.contract_id::bigint FROM supply_contract_points_immo s WHERE s.meter_point_id = p_entity_id;
        RETURN QUERY SELECT 'cost_item'::text, c.id::bigint FROM cost_items_immo c WHERE c.source_point_id = p_entity_id;
    ELSIF p_entity_type = 'meter_device' THEN
        RETURN QUERY SELECT 'meter_reading'::text, r.id FROM meter_readings_immo r WHERE r.device_id = p_entity_id;
    ELSIF p_entity_type IN ('supply_contract', 'contract') THEN
        RETURN QUERY SELECT 'cost_item'::text, c.id::bigint FROM cost_items_immo c WHERE c.supply_contract_id = p_entity_id;
    END IF;
END
$$;

-- Dokumente einer Sache, chronologisch. Filter: document_type_code, role_code, from, to, with_related (auch Dokumente der zugehörigen Sachen),
-- order (asc, desc), limit, offset.
CREATE OR REPLACE FUNCTION immo_document_list(p_entity_type text, p_entity_id bigint, p_filter jsonb DEFAULT '{}'::jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
DECLARE
    v_type text := immo_pj_text(p_filter, 'document_type_code');
    v_role text := immo_pj_text(p_filter, 'role_code');
    v_from date := immo_pj_date(p_filter, 'from');
    v_to date := immo_pj_date(p_filter, 'to');
    v_rel boolean := immo_pj_bool(p_filter, 'with_related', false);
    v_desc boolean := lower(COALESCE(immo_pj_text(p_filter, 'order'), 'asc')) = 'desc';
    v_limit integer := GREATEST(LEAST(COALESCE(immo_pj_int(p_filter, 'limit'), 200), 1000), 1);
    v_off integer := GREATEST(COALESCE(immo_pj_int(p_filter, 'offset'), 0), 0);
    v_rows jsonb;
    v_total integer;
BEGIN
    IF p_entity_type IS NULL OR p_entity_id IS NULL THEN PERFORM immo_raise('param', 'Sache (Typ und Id) fehlt'); END IF;
    WITH ents AS (
        SELECT r.entity_type, r.entity_id FROM immo_entity_related(p_entity_type, p_entity_id) r WHERE v_rel OR (r.entity_type = p_entity_type AND r.entity_id = p_entity_id)
    ), hit AS (
        SELECT DISTINCT ON (d.id) d.id, d.title, d.document_type_code, d.doc_date, d.status_code, d.version_no, d.is_current, d.legal_hold, d.mime_type,
               d.file_size, d.page_count, d.created_at, l.id AS link_id, l.role_code, l.entity_type, l.entity_id,
               COALESCE(d.doc_date, d.created_at::date) AS sort_date
          FROM document_links_immo l JOIN ents e ON e.entity_type = l.entity_type AND e.entity_id = l.entity_id
          JOIN documents_immo d ON d.id = l.document_id AND d.deleted_at IS NULL
         WHERE l.valid_to IS NULL AND (v_type IS NULL OR d.document_type_code = v_type) AND (v_role IS NULL OR l.role_code = v_role)
           AND (v_from IS NULL OR COALESCE(d.doc_date, d.created_at::date) >= v_from) AND (v_to IS NULL OR COALESCE(d.doc_date, d.created_at::date) <= v_to)
         ORDER BY d.id, l.id
    ), pg AS (
        SELECT * FROM hit ORDER BY CASE WHEN v_desc THEN NULL ELSE sort_date END ASC, CASE WHEN v_desc THEN sort_date END DESC, id LIMIT v_limit OFFSET v_off
    )
    SELECT COALESCE(jsonb_agg(to_jsonb(pg) - 'sort_date' || jsonb_build_object('sort_date', pg.sort_date) ORDER BY CASE WHEN v_desc THEN NULL ELSE pg.sort_date END ASC,
                                                                                CASE WHEN v_desc THEN pg.sort_date END DESC, pg.id), '[]'::jsonb),
           (SELECT count(*) FROM hit)
      INTO v_rows, v_total FROM pg;
    RETURN immo_ok(jsonb_build_object('documents', v_rows, 'total', v_total));
END
$$;

-- Ein Dokument mit Verknüpfungen, Auszügen und Seitenzahl
CREATE OR REPLACE FUNCTION immo_document_get(p_document_id integer) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE
    v_doc jsonb;
BEGIN
    SELECT to_jsonb(d) - 'text_tsv' - 'text_content' INTO v_doc FROM documents_immo d WHERE d.id = p_document_id AND d.deleted_at IS NULL;
    IF v_doc IS NULL THEN PERFORM immo_raise('not_found', 'Dokument nicht gefunden', jsonb_build_object('document_id', p_document_id)); END IF;
    PERFORM immo_doc_log(p_document_id, 'view', 'ok', NULL);
    RETURN immo_ok(jsonb_build_object('document', v_doc,
        'links', COALESCE((SELECT jsonb_agg(to_jsonb(l) ORDER BY l.id) FROM document_links_immo l WHERE l.document_id = p_document_id AND l.valid_to IS NULL), '[]'::jsonb),
        'extractions', COALESCE((SELECT jsonb_agg(jsonb_build_object('id', x.id, 'status_code', x.status_code, 'kind_code', x.kind_code, 'created_at', x.created_at) ORDER BY x.id)
                                   FROM ai_extractions_immo x WHERE x.document_id = p_document_id), '[]'::jsonb)));
END
$$;

-- Objektakte-Checkliste: welche Dokumenttypen sind für diese Ebene vorgesehen, welche sind da, welche fehlen oder sind abgelaufen.
-- Quelle ist document_type_levels_immo (Daten); required_when wird als Hinweis (conditional) mitgegeben, nicht stillschweigend ausgewertet.
CREATE OR REPLACE FUNCTION immo_document_checklist(p_entity_type text, p_entity_id bigint) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
DECLARE
    v_items jsonb;
BEGIN
    IF NOT EXISTS (SELECT 1 FROM entity_types_immo WHERE code = p_entity_type) THEN
        PERFORM immo_raise('entity_type_unknown', 'Unbekannter Entitätstyp', jsonb_build_object('entity_type', p_entity_type));
    END IF;
    SELECT COALESCE(jsonb_agg(jsonb_build_object(
               'document_type_code', lv.document_type_code, 'name', dt.name, 'is_required', lv.is_required, 'conditional', lv.required_when IS NOT NULL,
               'present', x.doc_id IS NOT NULL, 'expired', COALESCE(x.content_to < CURRENT_DATE, false),
               'document_id', x.doc_id, 'doc_date', x.doc_date, 'content_to', x.content_to,
               'state', CASE WHEN x.doc_id IS NULL THEN CASE WHEN lv.is_required THEN 'missing' ELSE 'optional' END
                             WHEN x.content_to < CURRENT_DATE THEN 'expired' ELSE 'ok' END) ORDER BY lv.sort, dt.sort, lv.document_type_code), '[]'::jsonb)
      INTO v_items
      FROM document_type_levels_immo lv
      JOIN document_types_immo dt ON dt.code = lv.document_type_code
      LEFT JOIN LATERAL (
            SELECT d.id AS doc_id, d.doc_date, d.content_to FROM document_links_immo l JOIN documents_immo d ON d.id = l.document_id AND d.deleted_at IS NULL AND d.is_current
             WHERE l.entity_type = p_entity_type AND l.entity_id = p_entity_id AND l.valid_to IS NULL AND d.document_type_code = lv.document_type_code
             ORDER BY COALESCE(d.content_to, d.doc_date, d.created_at::date) DESC, d.id DESC LIMIT 1) x ON true
     WHERE lv.entity_type_code = p_entity_type;
    RETURN immo_ok(jsonb_build_object('entity_type', p_entity_type, 'entity_id', p_entity_id, 'items', v_items,
        'missing_required', (SELECT count(*) FROM jsonb_array_elements(v_items) i WHERE i ->> 'state' IN ('missing', 'expired') AND (i ->> 'is_required')::boolean)));
END
$$;

-- Volltextsuche (deutsch) über Titel und Text; Filter: document_type_code, from, to, entity_type und entity_id, limit.
-- Nur Dokumente, deren Eigentümer der Benutzer sehen darf.
CREATE OR REPLACE FUNCTION immo_document_search(p_query text, p_filter jsonb DEFAULT '{}'::jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
DECLARE
    v_q tsquery;
    v_emp integer := immo_current_employee();
    v_type text := immo_pj_text(p_filter, 'document_type_code');
    v_et text := immo_pj_text(p_filter, 'entity_type');
    v_ei bigint := immo_pj_bigint(p_filter, 'entity_id');
    v_from date := immo_pj_date(p_filter, 'from');
    v_to date := immo_pj_date(p_filter, 'to');
    v_limit integer := GREATEST(LEAST(COALESCE(immo_pj_int(p_filter, 'limit'), 50), 500), 1);
    v_hits jsonb;
BEGIN
    IF p_query IS NULL OR btrim(p_query) = '' THEN PERFORM immo_raise('param', 'Der Suchbegriff fehlt', jsonb_build_object('field', 'query')); END IF;
    v_q := websearch_to_tsquery('german', p_query);
    SELECT COALESCE(jsonb_agg(h ORDER BY (h ->> 'rank')::numeric DESC, (h ->> 'id')::integer), '[]'::jsonb) INTO v_hits FROM (
        SELECT jsonb_build_object('id', d.id, 'title', d.title, 'document_type_code', d.document_type_code, 'doc_date', d.doc_date,
                   'rank', round(ts_rank(d.text_tsv, v_q)::numeric, 4),
                   'excerpt', ts_headline('german', COALESCE(d.text_content, d.title, ''), v_q, 'MaxWords=25, MinWords=8, MaxFragments=1')) AS h
          FROM documents_immo d
         WHERE d.deleted_at IS NULL AND d.is_current AND (d.text_tsv @@ v_q OR d.title ILIKE '%' || replace(replace(p_query, '%', ''), '_', '') || '%')
           AND (v_type IS NULL OR d.document_type_code = v_type)
           AND (v_from IS NULL OR COALESCE(d.doc_date, d.created_at::date) >= v_from) AND (v_to IS NULL OR COALESCE(d.doc_date, d.created_at::date) <= v_to)
           AND (v_et IS NULL OR EXISTS (SELECT 1 FROM document_links_immo l WHERE l.document_id = d.id AND l.valid_to IS NULL AND l.entity_type = v_et AND l.entity_id = v_ei))
           AND (d.owner_id IS NULL OR v_emp IS NULL OR immo_owner_visible(d.owner_id, v_emp))
         LIMIT v_limit) s;
    RETURN immo_ok(jsonb_build_object('hits', v_hits));
END
$$;

-- Belegpaket einer Abrechnung für die Belegeinsicht (§ 259 BGB): je Kostenposten des Abrechnungskreises und -zeitraums die Belege
-- (Dokument am Kostenposten oder verknüpft), dazu die Dokumente an der Abrechnung selbst; Kostenposten ohne Beleg stehen unter missing.
CREATE OR REPLACE FUNCTION immo_settlement_evidence_package(p_settlement_id integer) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
DECLARE
    s settlements_immo%ROWTYPE;
    v_items jsonb;
    v_docs jsonb;
BEGIN
    SELECT * INTO s FROM settlements_immo WHERE id = p_settlement_id;
    IF NOT FOUND THEN PERFORM immo_raise('not_found', 'Abrechnung nicht gefunden', jsonb_build_object('settlement_id', p_settlement_id)); END IF;
    SELECT COALESCE(jsonb_agg(jsonb_build_object('cost_item_id', c.id, 'cost_type_code', c.cost_type_code, 'title', c.title, 'period_from', c.period_from,
               'period_to', c.period_to, 'amount_gross', c.amount_gross, 'amount_net', c.amount_net,
               'documents', COALESCE((SELECT jsonb_agg(jsonb_build_object('document_id', d.id, 'title', d.title, 'doc_date', d.doc_date, 'document_type_code', d.document_type_code) ORDER BY d.doc_date, d.id)
                                        FROM documents_immo d WHERE d.deleted_at IS NULL AND (d.id = c.document_id
                                           OR EXISTS (SELECT 1 FROM document_links_immo l WHERE l.document_id = d.id AND l.valid_to IS NULL AND l.entity_type = 'cost_item' AND l.entity_id = c.id))), '[]'::jsonb))
               ORDER BY c.cost_type_code, c.period_from, c.id), '[]'::jsonb)
      INTO v_items
      FROM cost_items_immo c
     WHERE c.status_code <> 'void' AND c.period_from <= s.period_to AND c.period_to >= s.period_from
       AND (c.billing_group_id = s.billing_group_id
            OR c.building_id IN (SELECT m.building_id FROM billing_group_members_immo m WHERE m.billing_group_id = s.billing_group_id AND m.building_id IS NOT NULL
                                     AND m.valid_from <= s.period_to AND (m.valid_to IS NULL OR m.valid_to >= s.period_from)));
    SELECT COALESCE(jsonb_agg(jsonb_build_object('document_id', d.id, 'title', d.title, 'role_code', l.role_code, 'doc_date', d.doc_date) ORDER BY d.doc_date, d.id), '[]'::jsonb)
      INTO v_docs
      FROM document_links_immo l JOIN documents_immo d ON d.id = l.document_id AND d.deleted_at IS NULL
     WHERE l.entity_type = 'settlement' AND l.entity_id = p_settlement_id AND l.valid_to IS NULL;
    RETURN immo_ok(jsonb_build_object('settlement_id', p_settlement_id, 'cost_items', v_items, 'settlement_documents', v_docs,
        'missing', COALESCE((SELECT jsonb_agg(jsonb_build_object('cost_item_id', i -> 'cost_item_id', 'name', COALESCE(i ->> 'title', i ->> 'cost_type_code'), 'cost_type_code', i -> 'cost_type_code',
                                                                  'amount_gross', i -> 'amount_gross')) FROM jsonb_array_elements(v_items) i WHERE jsonb_array_length(i -> 'documents') = 0), '[]'::jsonb)));
END
$$;

-- Dokument weich löschen; verweigert bei Rechtssperre oder laufender Aufbewahrungsfrist
CREATE OR REPLACE FUNCTION immo_document_delete(p_document_id integer, p_reason text DEFAULT NULL) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE
    d documents_immo%ROWTYPE;
BEGIN
    SELECT * INTO d FROM documents_immo WHERE id = p_document_id AND deleted_at IS NULL;
    IF NOT FOUND THEN PERFORM immo_raise('not_found', 'Dokument nicht gefunden', jsonb_build_object('document_id', p_document_id)); END IF;
    IF d.legal_hold OR (d.retention_until IS NOT NULL AND d.retention_until >= CURRENT_DATE AND NOT d.is_demo) THEN
        PERFORM immo_raise('retention_deletion_blocked', 'Das Dokument darf wegen Rechtssperre oder Aufbewahrungsfrist nicht gelöscht werden',
                           jsonb_build_object('document_id', d.id, 'retention_until', d.retention_until, 'legal_hold', d.legal_hold));
    END IF;
    UPDATE documents_immo SET deleted_at = now(), deleted_by = immo_current_employee(), status_code = 'deleted' WHERE id = p_document_id;
    PERFORM immo_doc_log(p_document_id, 'delete', 'ok', p_reason);
    RETURN immo_ok(jsonb_build_object('document_id', p_document_id));
END
$$;

COMMENT ON FUNCTION immo_parse_number(text) IS 'Liest eine Zahl aus Anzeige oder Beleg (Komma als Dezimalzeichen, mehrfache Punkte als Tausendertrenner); nicht lesbar ergibt NULL';
COMMENT ON FUNCTION immo_levenshtein(text, text) IS 'Editierabstand zweier kurzer Zeichenfolgen für den unscharfen Abgleich von Zählernummern';
COMMENT ON FUNCTION immo_doc_log(integer, text, text, text, text, bigint, integer) IS 'Schreibt einen Eintrag ins Zugriffsprotokoll eines Dokuments (ohne Klartext, mit Titel und Hash als Metadaten)';
COMMENT ON FUNCTION immo_documents_before_write() IS 'Trigger: pflegt den Volltextindex und schützt Hash, Ablage und Datum bei Rechtssperre';
COMMENT ON FUNCTION immo_documents_before_delete() IS 'Trigger: verbietet physisches Löschen bei Rechtssperre oder laufender Aufbewahrungsfrist (außer Demo-Daten)';
COMMENT ON FUNCTION immo_notes_before_write() IS 'Trigger: pflegt den Volltextindex der Notizen';
COMMENT ON FUNCTION immo_document_retention_until(integer) IS 'Ende der Aufbewahrungsfrist eines Dokuments aus Anker und Jahren des Dokumenttyps (Daten); NULL = unbegrenzt oder noch nicht bestimmbar';
COMMENT ON FUNCTION immo_document_register(jsonb) IS 'Legt ein Dokument ab (Metadaten, Hash, Aufbewahrung, Protokoll); Dublette je Eigentümer und Hash wird als Ergebnis gemeldet, neue Fassung über supersedes_id';
COMMENT ON FUNCTION immo_document_link(integer, text, bigint, text, jsonb) IS 'Hängt ein Dokument an eine beliebige Sache (N:M), idempotent; prüft Entitätstyp und Rolle';
COMMENT ON FUNCTION immo_document_unlink(bigint) IS 'Löst eine Dokumentverknüpfung durch Setzen des Gültigkeitsendes (die Zeile bleibt als Nachweis)';
COMMENT ON FUNCTION immo_entity_related(text, bigint) IS 'Sachen, die fachlich zu einer Sache gehören (Haus: Einheiten, Messstellen, Geräte, Verträge, Kostenposten); Grundlage der Belegliste je Haus';
COMMENT ON FUNCTION immo_document_list(text, bigint, jsonb) IS 'Dokumente einer Sache chronologisch, optional mit den Dokumenten der zugehörigen Sachen, Filter nach Typ, Rolle und Zeitraum';
COMMENT ON FUNCTION immo_document_get(integer) IS 'Ein Dokument mit Verknüpfungen und Auszügen; protokolliert die Ansicht';
COMMENT ON FUNCTION immo_document_checklist(text, bigint) IS 'Objektakte-Checkliste: vorgesehene Dokumenttypen der Ebene gegen vorhandene Dokumente (fehlt, abgelaufen, vorhanden)';
COMMENT ON FUNCTION immo_document_search(text, jsonb) IS 'Volltextsuche über Titel und Text der Dokumente (deutsch), begrenzt auf sichtbare Eigentümer';
COMMENT ON FUNCTION immo_settlement_evidence_package(integer) IS 'Belegpaket einer Abrechnung für die Belegeinsicht: Belege je Kostenposten und Dokumente an der Abrechnung, Lücken unter missing';
COMMENT ON FUNCTION immo_document_delete(integer, text) IS 'Löscht ein Dokument weich; verweigert bei Rechtssperre oder laufender Aufbewahrungsfrist';
