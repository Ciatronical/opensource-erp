-- ============================================================================
-- Paket 6g: API-Aktionen der Domäne 40 (Dokumente, KI, Fristen, Erinnerungen, Klärungen, Schriftverkehr)
-- Jede Funktion: immo_api_<aktion>(p jsonb) returns jsonb; zuerst Recht und Geltungsbereich prüfen, dann genau eine Fachfunktion aufrufen.
-- Die Namen (camelCase) und Rechte stehen in api_functions_immo (Erlaubnisliste, Datei api_functions_immo.p6.csv).
-- ============================================================================

-- Eigentümer einer Sache für die Rechteprüfung (NULL = nicht ermittelbar, dann prüft der Aufruf nur das Recht an sich)
CREATE OR REPLACE FUNCTION immo_p6_owner(p_kind text, p_id bigint) RETURNS integer LANGUAGE sql STABLE AS $$
    SELECT CASE p_kind
        WHEN 'document' THEN (SELECT owner_id FROM documents_immo WHERE id = p_id)
        WHEN 'communication' THEN (SELECT owner_id FROM communications_immo WHERE id = p_id)
        WHEN 'batch' THEN (SELECT owner_id FROM communication_batches_immo WHERE id = p_id)
        WHEN 'dispatch' THEN (SELECT owner_id FROM dispatches_immo WHERE id = p_id)
        WHEN 'clarification' THEN (SELECT owner_id FROM clarifications_immo WHERE id = p_id)
        WHEN 'deadline' THEN (SELECT owner_id FROM deadlines_immo WHERE id = p_id)
        WHEN 'recommendation' THEN (SELECT owner_id FROM recommendations_immo WHERE id = p_id)
        WHEN 'template' THEN (SELECT owner_id FROM letter_templates_immo WHERE id = p_id)
        WHEN 'job' THEN (SELECT d.owner_id FROM ai_jobs_immo j JOIN documents_immo d ON d.id = j.document_id WHERE j.id = p_id)
        WHEN 'extraction' THEN (SELECT d.owner_id FROM ai_extractions_immo e JOIN documents_immo d ON d.id = e.document_id WHERE e.id = p_id)
    END
$$;

CREATE OR REPLACE FUNCTION immo_api_p6_check(p_action text, p_kind text, p_id bigint, p jsonb) RETURNS void LANGUAGE plpgsql STABLE AS $$
BEGIN
    PERFORM immo_api_check(p_action, jsonb_build_object('owner_id', COALESCE(immo_p6_owner(p_kind, p_id), immo_pj_int(p, 'owner_id'))));
END
$$;

-- Rechteprüfung für eine Liste von Dokumenten: jedes Dokument muss im Geltungsbereich liegen (die Angabe des Eigentümers in der Nutzlast zählt nie allein)
CREATE OR REPLACE FUNCTION immo_api_p6_check_documents(p_action text, p_ids integer[]) RETURNS void LANGUAGE plpgsql STABLE AS $$
DECLARE
    v_owner integer;
BEGIN
    FOR v_owner IN SELECT DISTINCT d.owner_id FROM documents_immo d WHERE d.id = ANY (p_ids) AND d.owner_id IS NOT NULL LOOP
        PERFORM immo_api_check(p_action, jsonb_build_object('owner_id', v_owner));
    END LOOP;
END
$$;
COMMENT ON FUNCTION immo_api_p6_check_documents(text, integer[]) IS 'Prüft Recht und Geltungsbereich für jedes Dokument einer Liste (Eigentümer aus dem Dokument, nicht aus der Nutzlast)';

-- Dokumente
CREATE OR REPLACE FUNCTION immo_api_immo_documents_upload(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
BEGIN PERFORM immo_api_check('document.write', p);
    IF immo_pj_text(p, 'main_entity_type') IS NOT NULL AND immo_pj_bigint(p, 'main_entity_id') IS NOT NULL THEN
        PERFORM immo_api_check_entity('document.write', immo_pj_text(p, 'main_entity_type'), immo_pj_bigint(p, 'main_entity_id'));
    END IF;
    RETURN immo_document_register(p);
EXCEPTION WHEN foreign_key_violation OR check_violation OR not_null_violation OR unique_violation OR invalid_text_representation OR numeric_value_out_of_range
              OR datetime_field_overflow OR invalid_datetime_format OR string_data_right_truncation OR invalid_parameter_value THEN
    -- Datenbankfehler wegen falscher Verweise oder Werte der Nutzlast werden zum Fachfehler (ein Rohfehler der Datenbank erreicht nie die Oberfläche)
    PERFORM immo_raise('reference_invalid', 'Eine Angabe verweist auf etwas, das es nicht gibt, oder ist bereits vergeben', jsonb_build_object('detail', left(SQLERRM, 240)));
END $$;
CREATE OR REPLACE FUNCTION immo_api_immo_documents_list(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
BEGIN PERFORM immo_api_check_entity('document.read', immo_pj_text(p, 'entity_type'), immo_pj_bigint(p, 'entity_id'));
    RETURN immo_api_wrap(immo_document_list(immo_pj_text(p, 'entity_type'), immo_pj_bigint(p, 'entity_id'), COALESCE(p -> 'filter', '{}'::jsonb) || jsonb_build_object('limit', immo_pj_int(p, 'limit'), 'offset', immo_pj_int(p, 'offset'))), 'documents');
EXCEPTION WHEN foreign_key_violation OR check_violation OR not_null_violation OR unique_violation OR invalid_text_representation OR numeric_value_out_of_range
              OR datetime_field_overflow OR invalid_datetime_format OR string_data_right_truncation OR invalid_parameter_value THEN
    -- Datenbankfehler wegen falscher Verweise oder Werte der Nutzlast werden zum Fachfehler (ein Rohfehler der Datenbank erreicht nie die Oberfläche)
    PERFORM immo_raise('reference_invalid', 'Eine Angabe verweist auf etwas, das es nicht gibt, oder ist bereits vergeben', jsonb_build_object('detail', left(SQLERRM, 240)));
END $$;
CREATE OR REPLACE FUNCTION immo_api_immo_documents_get(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
BEGIN PERFORM immo_api_p6_check('document.read', 'document', immo_pj_bigint(p, 'id'), p);
    RETURN immo_api_wrap(immo_document_get(immo_pj_int(p, 'id')), 'document');
EXCEPTION WHEN foreign_key_violation OR check_violation OR not_null_violation OR unique_violation OR invalid_text_representation OR numeric_value_out_of_range
              OR datetime_field_overflow OR invalid_datetime_format OR string_data_right_truncation OR invalid_parameter_value THEN
    -- Datenbankfehler wegen falscher Verweise oder Werte der Nutzlast werden zum Fachfehler (ein Rohfehler der Datenbank erreicht nie die Oberfläche)
    PERFORM immo_raise('reference_invalid', 'Eine Angabe verweist auf etwas, das es nicht gibt, oder ist bereits vergeben', jsonb_build_object('detail', left(SQLERRM, 240)));
END $$;
CREATE OR REPLACE FUNCTION immo_api_immo_documents_link(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
BEGIN PERFORM immo_api_p6_check('document.write', 'document', immo_pj_bigint(p, 'document_id'), p);
    PERFORM immo_api_check_entity('document.write', immo_pj_text(p, 'entity_type'), immo_pj_bigint(p, 'entity_id'));
    RETURN immo_ok(jsonb_build_object('link_id', immo_document_link(immo_pj_int(p, 'document_id'), immo_pj_text(p, 'entity_type'), immo_pj_bigint(p, 'entity_id'), COALESCE(immo_pj_text(p, 'role'), 'attachment'), p -> 'opts')));
EXCEPTION WHEN foreign_key_violation OR check_violation OR not_null_violation OR unique_violation OR invalid_text_representation OR numeric_value_out_of_range
              OR datetime_field_overflow OR invalid_datetime_format OR string_data_right_truncation OR invalid_parameter_value THEN
    -- Datenbankfehler wegen falscher Verweise oder Werte der Nutzlast werden zum Fachfehler (ein Rohfehler der Datenbank erreicht nie die Oberfläche)
    PERFORM immo_raise('reference_invalid', 'Eine Angabe verweist auf etwas, das es nicht gibt, oder ist bereits vergeben', jsonb_build_object('detail', left(SQLERRM, 240)));
END $$;
CREATE OR REPLACE FUNCTION immo_api_immo_documents_unlink(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
BEGIN PERFORM immo_api_check('document.write', jsonb_build_object('owner_id', (SELECT d.owner_id FROM document_links_immo l JOIN documents_immo d ON d.id = l.document_id WHERE l.id = immo_pj_bigint(p, 'link_id'))));
    RETURN immo_api_wrap(immo_document_unlink(immo_pj_bigint(p, 'link_id')), 'link');
EXCEPTION WHEN foreign_key_violation OR check_violation OR not_null_violation OR unique_violation OR invalid_text_representation OR numeric_value_out_of_range
              OR datetime_field_overflow OR invalid_datetime_format OR string_data_right_truncation OR invalid_parameter_value THEN
    -- Datenbankfehler wegen falscher Verweise oder Werte der Nutzlast werden zum Fachfehler (ein Rohfehler der Datenbank erreicht nie die Oberfläche)
    PERFORM immo_raise('reference_invalid', 'Eine Angabe verweist auf etwas, das es nicht gibt, oder ist bereits vergeben', jsonb_build_object('detail', left(SQLERRM, 240)));
END $$;
CREATE OR REPLACE FUNCTION immo_api_immo_documents_search(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
BEGIN PERFORM immo_api_check('document.read', p);
    RETURN immo_api_wrap(immo_document_search(immo_pj_text(p, 'query'), COALESCE(p -> 'filter', '{}'::jsonb)), 'hits');
EXCEPTION WHEN foreign_key_violation OR check_violation OR not_null_violation OR unique_violation OR invalid_text_representation OR numeric_value_out_of_range
              OR datetime_field_overflow OR invalid_datetime_format OR string_data_right_truncation OR invalid_parameter_value THEN
    -- Datenbankfehler wegen falscher Verweise oder Werte der Nutzlast werden zum Fachfehler (ein Rohfehler der Datenbank erreicht nie die Oberfläche)
    PERFORM immo_raise('reference_invalid', 'Eine Angabe verweist auf etwas, das es nicht gibt, oder ist bereits vergeben', jsonb_build_object('detail', left(SQLERRM, 240)));
END $$;
CREATE OR REPLACE FUNCTION immo_api_immo_documents_checklist(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
BEGIN PERFORM immo_api_check_entity('document.read', immo_pj_text(p, 'entity_type'), immo_pj_bigint(p, 'entity_id'));
    RETURN immo_api_wrap(immo_document_checklist(immo_pj_text(p, 'entity_type'), immo_pj_bigint(p, 'entity_id')), 'items');
EXCEPTION WHEN foreign_key_violation OR check_violation OR not_null_violation OR unique_violation OR invalid_text_representation OR numeric_value_out_of_range
              OR datetime_field_overflow OR invalid_datetime_format OR string_data_right_truncation OR invalid_parameter_value THEN
    -- Datenbankfehler wegen falscher Verweise oder Werte der Nutzlast werden zum Fachfehler (ein Rohfehler der Datenbank erreicht nie die Oberfläche)
    PERFORM immo_raise('reference_invalid', 'Eine Angabe verweist auf etwas, das es nicht gibt, oder ist bereits vergeben', jsonb_build_object('detail', left(SQLERRM, 240)));
END $$;
CREATE OR REPLACE FUNCTION immo_api_immo_documents_delete(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
BEGIN PERFORM immo_api_p6_check('document.write', 'document', immo_pj_bigint(p, 'id'), p);
    RETURN immo_api_wrap(immo_document_delete(immo_pj_int(p, 'id'), immo_pj_text(p, 'reason')), 'document');
EXCEPTION WHEN foreign_key_violation OR check_violation OR not_null_violation OR unique_violation OR invalid_text_representation OR numeric_value_out_of_range
              OR datetime_field_overflow OR invalid_datetime_format OR string_data_right_truncation OR invalid_parameter_value THEN
    -- Datenbankfehler wegen falscher Verweise oder Werte der Nutzlast werden zum Fachfehler (ein Rohfehler der Datenbank erreicht nie die Oberfläche)
    PERFORM immo_raise('reference_invalid', 'Eine Angabe verweist auf etwas, das es nicht gibt, oder ist bereits vergeben', jsonb_build_object('detail', left(SQLERRM, 240)));
END $$;
CREATE OR REPLACE FUNCTION immo_api_immo_settlement_evidence(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
BEGIN PERFORM immo_api_check_entity('document.read', 'settlement', immo_pj_bigint(p, 'settlement_id'));
    RETURN immo_api_wrap(immo_settlement_evidence_package(immo_pj_int(p, 'settlement_id')), 'evidence');
EXCEPTION WHEN foreign_key_violation OR check_violation OR not_null_violation OR unique_violation OR invalid_text_representation OR numeric_value_out_of_range
              OR datetime_field_overflow OR invalid_datetime_format OR string_data_right_truncation OR invalid_parameter_value THEN
    -- Datenbankfehler wegen falscher Verweise oder Werte der Nutzlast werden zum Fachfehler (ein Rohfehler der Datenbank erreicht nie die Oberfläche)
    PERFORM immo_raise('reference_invalid', 'Eine Angabe verweist auf etwas, das es nicht gibt, oder ist bereits vergeben', jsonb_build_object('detail', left(SQLERRM, 240)));
END $$;

CREATE OR REPLACE FUNCTION immo_api_immo_einvoice_propose(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
BEGIN PERFORM immo_api_p6_check('document.write', 'document', immo_pj_bigint(p, 'document_id'), p);
    RETURN immo_einvoice_propose(immo_pj_int(p, 'document_id'), COALESCE(p -> 'data', '{}'::jsonb), COALESCE(p -> 'context', '{}'::jsonb));
EXCEPTION WHEN foreign_key_violation OR check_violation OR not_null_violation OR unique_violation OR invalid_text_representation OR numeric_value_out_of_range
              OR datetime_field_overflow OR invalid_datetime_format OR string_data_right_truncation OR invalid_parameter_value THEN
    -- Datenbankfehler wegen falscher Verweise oder Werte der Nutzlast werden zum Fachfehler (ein Rohfehler der Datenbank erreicht nie die Oberfläche)
    PERFORM immo_raise('reference_invalid', 'Eine Angabe verweist auf etwas, das es nicht gibt, oder ist bereits vergeben', jsonb_build_object('detail', left(SQLERRM, 240)));
END $$;

-- KI: Einwilligung, Aufträge, Auslesungen
CREATE OR REPLACE FUNCTION immo_api_immo_ai_consent_get(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
BEGIN PERFORM immo_api_check('ai.use', p);
    RETURN immo_ai_consent_get(immo_pj_int(p, 'owner_id'), COALESCE(immo_pj_text(p, 'scope'), 'document_upload'), immo_pj_text(p, 'provider_code'));
EXCEPTION WHEN foreign_key_violation OR check_violation OR not_null_violation OR unique_violation OR invalid_text_representation OR numeric_value_out_of_range
              OR datetime_field_overflow OR invalid_datetime_format OR string_data_right_truncation OR invalid_parameter_value THEN
    -- Datenbankfehler wegen falscher Verweise oder Werte der Nutzlast werden zum Fachfehler (ein Rohfehler der Datenbank erreicht nie die Oberfläche)
    PERFORM immo_raise('reference_invalid', 'Eine Angabe verweist auf etwas, das es nicht gibt, oder ist bereits vergeben', jsonb_build_object('detail', left(SQLERRM, 240)));
END $$;
CREATE OR REPLACE FUNCTION immo_api_immo_ai_consent_accept(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
BEGIN PERFORM immo_api_check('consent.manage', p, COALESCE(immo_pj_bool(p, 'tenant_wide', false), false));
    RETURN immo_ai_consent_accept(immo_pj_int(p, 'owner_id'), COALESCE(immo_pj_text(p, 'scope'), 'document_upload'), COALESCE(immo_pj_bool(p, 'tenant_wide', false), false), immo_pj_text(p, 'note'));
EXCEPTION WHEN foreign_key_violation OR check_violation OR not_null_violation OR unique_violation OR invalid_text_representation OR numeric_value_out_of_range
              OR datetime_field_overflow OR invalid_datetime_format OR string_data_right_truncation OR invalid_parameter_value THEN
    -- Datenbankfehler wegen falscher Verweise oder Werte der Nutzlast werden zum Fachfehler (ein Rohfehler der Datenbank erreicht nie die Oberfläche)
    PERFORM immo_raise('reference_invalid', 'Eine Angabe verweist auf etwas, das es nicht gibt, oder ist bereits vergeben', jsonb_build_object('detail', left(SQLERRM, 240)));
END $$;
CREATE OR REPLACE FUNCTION immo_api_immo_ai_consent_revoke(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
BEGIN PERFORM immo_api_check('consent.manage', p, true);
    RETURN immo_ai_consent_revoke(immo_pj_int(p, 'consent_id'), immo_pj_text(p, 'note'));
EXCEPTION WHEN foreign_key_violation OR check_violation OR not_null_violation OR unique_violation OR invalid_text_representation OR numeric_value_out_of_range
              OR datetime_field_overflow OR invalid_datetime_format OR string_data_right_truncation OR invalid_parameter_value THEN
    -- Datenbankfehler wegen falscher Verweise oder Werte der Nutzlast werden zum Fachfehler (ein Rohfehler der Datenbank erreicht nie die Oberfläche)
    PERFORM immo_raise('reference_invalid', 'Eine Angabe verweist auf etwas, das es nicht gibt, oder ist bereits vergeben', jsonb_build_object('detail', left(SQLERRM, 240)));
END $$;
-- Liste ganzer Zahlen aus der Nutzlast; falsche Typen ergeben IMMO_PARAM statt eines PostgreSQL-Rohfehlers
CREATE OR REPLACE FUNCTION immo_p6_int_array(p jsonb, k text) RETURNS integer[] LANGUAGE plpgsql IMMUTABLE AS $$
DECLARE
    v_out integer[] := ARRAY[]::integer[];
    e jsonb;
BEGIN
    IF jsonb_typeof(p) IS DISTINCT FROM 'object' OR p -> k IS NULL OR jsonb_typeof(p -> k) = 'null' THEN RETURN v_out; END IF;
    IF jsonb_typeof(p -> k) <> 'array' THEN PERFORM immo_raise('param', 'Erwartet wird eine Liste ganzer Zahlen', jsonb_build_object('field', k)); END IF;
    FOR e IN SELECT value FROM jsonb_array_elements(p -> k) LOOP
        IF jsonb_typeof(e) <> 'number' OR (e #>> '{}') !~ '^[0-9]{1,9}$' THEN
            PERFORM immo_raise('param', 'Erwartet wird eine Liste ganzer Zahlen', jsonb_build_object('field', k));
        END IF;
        v_out := v_out || (e #>> '{}')::integer;
    END LOOP;
    RETURN v_out;
END $$;
COMMENT ON FUNCTION immo_p6_int_array(jsonb, text) IS 'Liest eine Liste ganzer Zahlen aus der Nutzlast; falsche Typen ergeben IMMO_PARAM';
CREATE OR REPLACE FUNCTION immo_api_immo_ai_agreement_save(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
BEGIN PERFORM immo_api_check('consent.manage', p, true);
    RETURN immo_ai_agreement_save(p);
EXCEPTION WHEN foreign_key_violation OR check_violation OR not_null_violation OR unique_violation OR invalid_text_representation OR numeric_value_out_of_range
              OR datetime_field_overflow OR invalid_datetime_format OR string_data_right_truncation OR invalid_parameter_value THEN
    -- Datenbankfehler wegen falscher Verweise oder Werte der Nutzlast werden zum Fachfehler (ein Rohfehler der Datenbank erreicht nie die Oberfläche)
    PERFORM immo_raise('reference_invalid', 'Eine Angabe verweist auf etwas, das es nicht gibt, oder ist bereits vergeben', jsonb_build_object('detail', left(SQLERRM, 240)));
END $$;
CREATE OR REPLACE FUNCTION immo_api_immo_ai_enqueue(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE
    v_docs integer[] := immo_p6_int_array(p, 'document_ids');
BEGIN PERFORM immo_api_check('ai.use', jsonb_build_object('owner_id', COALESCE(immo_pj_int(p -> 'context', 'owner_id'), immo_pj_int(p, 'owner_id'), immo_p6_owner('document', v_docs[1]))));
    PERFORM immo_api_p6_check_documents('ai.use', v_docs);
    RETURN immo_ai_enqueue(immo_pj_text(p, 'kind'), v_docs, COALESCE(p -> 'context', '{}'::jsonb) || CASE WHEN immo_pj_int(p, 'owner_id') IS NOT NULL THEN jsonb_build_object('owner_id', immo_pj_int(p, 'owner_id')) ELSE '{}'::jsonb END,
                           immo_pj_text(p, 'form_code'));
EXCEPTION WHEN foreign_key_violation OR check_violation OR not_null_violation OR unique_violation OR invalid_text_representation OR numeric_value_out_of_range
              OR datetime_field_overflow OR invalid_datetime_format OR string_data_right_truncation OR invalid_parameter_value THEN
    -- Datenbankfehler wegen falscher Verweise oder Werte der Nutzlast werden zum Fachfehler (ein Rohfehler der Datenbank erreicht nie die Oberfläche)
    PERFORM immo_raise('reference_invalid', 'Eine Angabe verweist auf etwas, das es nicht gibt, oder ist bereits vergeben', jsonb_build_object('detail', left(SQLERRM, 240)));
END $$;
CREATE OR REPLACE FUNCTION immo_api_immo_ai_job_get(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
BEGIN PERFORM immo_api_p6_check('ai.use', 'job', immo_pj_bigint(p, 'job_id'), p);
    RETURN immo_ai_job_get(immo_pj_bigint(p, 'job_id'));
EXCEPTION WHEN foreign_key_violation OR check_violation OR not_null_violation OR unique_violation OR invalid_text_representation OR numeric_value_out_of_range
              OR datetime_field_overflow OR invalid_datetime_format OR string_data_right_truncation OR invalid_parameter_value THEN
    -- Datenbankfehler wegen falscher Verweise oder Werte der Nutzlast werden zum Fachfehler (ein Rohfehler der Datenbank erreicht nie die Oberfläche)
    PERFORM immo_raise('reference_invalid', 'Eine Angabe verweist auf etwas, das es nicht gibt, oder ist bereits vergeben', jsonb_build_object('detail', left(SQLERRM, 240)));
END $$;
CREATE OR REPLACE FUNCTION immo_api_immo_ai_extraction_get(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
BEGIN PERFORM immo_api_p6_check('ai.use', 'extraction', immo_pj_bigint(p, 'extraction_id'), p);
    RETURN immo_extraction_get(immo_pj_bigint(p, 'extraction_id'));
EXCEPTION WHEN foreign_key_violation OR check_violation OR not_null_violation OR unique_violation OR invalid_text_representation OR numeric_value_out_of_range
              OR datetime_field_overflow OR invalid_datetime_format OR string_data_right_truncation OR invalid_parameter_value THEN
    -- Datenbankfehler wegen falscher Verweise oder Werte der Nutzlast werden zum Fachfehler (ein Rohfehler der Datenbank erreicht nie die Oberfläche)
    PERFORM immo_raise('reference_invalid', 'Eine Angabe verweist auf etwas, das es nicht gibt, oder ist bereits vergeben', jsonb_build_object('detail', left(SQLERRM, 240)));
END $$;
CREATE OR REPLACE FUNCTION immo_api_immo_ai_extraction_apply(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
BEGIN PERFORM immo_api_p6_check('ai.apply', 'extraction', immo_pj_bigint(p, 'extraction_id'), p);
    RETURN immo_extraction_apply(immo_pj_bigint(p, 'extraction_id'), COALESCE(p -> 'decisions', '[]'::jsonb));
EXCEPTION WHEN foreign_key_violation OR check_violation OR not_null_violation OR unique_violation OR invalid_text_representation OR numeric_value_out_of_range
              OR datetime_field_overflow OR invalid_datetime_format OR string_data_right_truncation OR invalid_parameter_value THEN
    -- Datenbankfehler wegen falscher Verweise oder Werte der Nutzlast werden zum Fachfehler (ein Rohfehler der Datenbank erreicht nie die Oberfläche)
    PERFORM immo_raise('reference_invalid', 'Eine Angabe verweist auf etwas, das es nicht gibt, oder ist bereits vergeben', jsonb_build_object('detail', left(SQLERRM, 240)));
END $$;
-- Arbeiter der KI-Anbindung (PHP transportiert nur): Aufträge abholen und Ergebnis zurückgeben
CREATE OR REPLACE FUNCTION immo_api_immo_ai_claim(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
BEGIN PERFORM immo_api_check('ai.use', p, true);
    RETURN immo_ai_claim(COALESCE(immo_pj_text(p, 'worker'), 'worker'), COALESCE(immo_pj_int(p, 'limit'), 1));
EXCEPTION WHEN foreign_key_violation OR check_violation OR not_null_violation OR unique_violation OR invalid_text_representation OR numeric_value_out_of_range
              OR datetime_field_overflow OR invalid_datetime_format OR string_data_right_truncation OR invalid_parameter_value THEN
    -- Datenbankfehler wegen falscher Verweise oder Werte der Nutzlast werden zum Fachfehler (ein Rohfehler der Datenbank erreicht nie die Oberfläche)
    PERFORM immo_raise('reference_invalid', 'Eine Angabe verweist auf etwas, das es nicht gibt, oder ist bereits vergeben', jsonb_build_object('detail', left(SQLERRM, 240)));
END $$;
CREATE OR REPLACE FUNCTION immo_api_immo_ai_finish(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
BEGIN PERFORM immo_api_check('ai.use', p, true);
    RETURN immo_ai_finish(immo_pj_bigint(p, 'job_id'), p -> 'result', p -> 'usage');
EXCEPTION WHEN foreign_key_violation OR check_violation OR not_null_violation OR unique_violation OR invalid_text_representation OR numeric_value_out_of_range
              OR datetime_field_overflow OR invalid_datetime_format OR string_data_right_truncation OR invalid_parameter_value THEN
    -- Datenbankfehler wegen falscher Verweise oder Werte der Nutzlast werden zum Fachfehler (ein Rohfehler der Datenbank erreicht nie die Oberfläche)
    PERFORM immo_raise('reference_invalid', 'Eine Angabe verweist auf etwas, das es nicht gibt, oder ist bereits vergeben', jsonb_build_object('detail', left(SQLERRM, 240)));
END $$;
CREATE OR REPLACE FUNCTION immo_api_immo_forms_prefill(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE
    v_docs integer[] := immo_p6_int_array(p, 'document_ids');
BEGIN PERFORM immo_api_check('document.read', p);
    PERFORM immo_api_p6_check_documents('document.read', v_docs);
    RETURN immo_form_prefill(immo_pj_text(p, 'form_code'), COALESCE(p -> 'entity', '{}'::jsonb), v_docs);
EXCEPTION WHEN foreign_key_violation OR check_violation OR not_null_violation OR unique_violation OR invalid_text_representation OR numeric_value_out_of_range
              OR datetime_field_overflow OR invalid_datetime_format OR string_data_right_truncation OR invalid_parameter_value THEN
    -- Datenbankfehler wegen falscher Verweise oder Werte der Nutzlast werden zum Fachfehler (ein Rohfehler der Datenbank erreicht nie die Oberfläche)
    PERFORM immo_raise('reference_invalid', 'Eine Angabe verweist auf etwas, das es nicht gibt, oder ist bereits vergeben', jsonb_build_object('detail', left(SQLERRM, 240)));
END $$;

-- Empfehlungen, Erinnerungen, Fristen, Notizen
CREATE OR REPLACE FUNCTION immo_api_immo_recommendations_list(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
BEGIN PERFORM immo_api_check('masterdata.read', p);
    RETURN immo_recommendations_list(p);
EXCEPTION WHEN foreign_key_violation OR check_violation OR not_null_violation OR unique_violation OR invalid_text_representation OR numeric_value_out_of_range
              OR datetime_field_overflow OR invalid_datetime_format OR string_data_right_truncation OR invalid_parameter_value THEN
    -- Datenbankfehler wegen falscher Verweise oder Werte der Nutzlast werden zum Fachfehler (ein Rohfehler der Datenbank erreicht nie die Oberfläche)
    PERFORM immo_raise('reference_invalid', 'Eine Angabe verweist auf etwas, das es nicht gibt, oder ist bereits vergeben', jsonb_build_object('detail', left(SQLERRM, 240)));
END $$;
CREATE OR REPLACE FUNCTION immo_api_immo_recommendations_refresh(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
BEGIN PERFORM immo_api_check('masterdata.write', p);
    RETURN immo_recommendations_refresh(immo_pj_int(p, 'owner_id'), COALESCE(p -> 'scope', '{}'::jsonb));
EXCEPTION WHEN foreign_key_violation OR check_violation OR not_null_violation OR unique_violation OR invalid_text_representation OR numeric_value_out_of_range
              OR datetime_field_overflow OR invalid_datetime_format OR string_data_right_truncation OR invalid_parameter_value THEN
    -- Datenbankfehler wegen falscher Verweise oder Werte der Nutzlast werden zum Fachfehler (ein Rohfehler der Datenbank erreicht nie die Oberfläche)
    PERFORM immo_raise('reference_invalid', 'Eine Angabe verweist auf etwas, das es nicht gibt, oder ist bereits vergeben', jsonb_build_object('detail', left(SQLERRM, 240)));
END $$;
CREATE OR REPLACE FUNCTION immo_api_immo_recommendations_decide(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
BEGIN PERFORM immo_api_p6_check('masterdata.write', 'recommendation', immo_pj_bigint(p, 'id'), p);
    RETURN immo_recommendation_decide(immo_pj_int(p, 'id'), immo_pj_text(p, 'decision'), immo_pj_text(p, 'note'), immo_pj_date(p, 'until'));
EXCEPTION WHEN foreign_key_violation OR check_violation OR not_null_violation OR unique_violation OR invalid_text_representation OR numeric_value_out_of_range
              OR datetime_field_overflow OR invalid_datetime_format OR string_data_right_truncation OR invalid_parameter_value THEN
    -- Datenbankfehler wegen falscher Verweise oder Werte der Nutzlast werden zum Fachfehler (ein Rohfehler der Datenbank erreicht nie die Oberfläche)
    PERFORM immo_raise('reference_invalid', 'Eine Angabe verweist auf etwas, das es nicht gibt, oder ist bereits vergeben', jsonb_build_object('detail', left(SQLERRM, 240)));
END $$;
CREATE OR REPLACE FUNCTION immo_api_immo_reminders_list(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE v jsonb;
BEGIN PERFORM immo_api_check('masterdata.read', p);
    v := immo_reminders_all(COALESCE(immo_pj_date(p, 'as_of'), CURRENT_DATE), COALESCE(p -> 'filter', '{}'::jsonb));
    -- place: worum es geht, als Kurzname der Wohnung mit Mieter statt Vertragsnummer; title ohne die angehängte Vertragsnummer
    RETURN v || jsonb_build_object('reminders', COALESCE((
        SELECT jsonb_agg(r.x || jsonb_build_object(
                   'place', COALESCE(
                       -- Fragen und Empfehlungen nennen das Haus oder die Wohnung, um die es geht (nicht sich selbst)
                       CASE r.x ->> 'entity_type'
                           WHEN 'clarification' THEN (SELECT immo_short_entity(c.entity_type, c.entity_id) FROM clarifications_immo c WHERE c.id = (r.x ->> 'entity_id')::bigint)
                           WHEN 'recommendation' THEN (SELECT immo_short_entity(c.entity_type, c.entity_id) FROM recommendations_immo c WHERE c.id = (r.x ->> 'entity_id')::bigint) END,
                       immo_short_entity(COALESCE(r.x -> 'params' ->> 'on_entity_type', r.x ->> 'entity_type'), COALESCE(r.x -> 'params' ->> 'on_entity_id', r.x ->> 'entity_id')::bigint)),
                   'title', CASE WHEN r.x ->> 'entity_type' IN ('contract', 'unit') THEN regexp_replace(r.x ->> 'title', '\s*\([^)]*\)\s*$', '') ELSE r.x ->> 'title' END) ORDER BY r.n)
          FROM jsonb_array_elements(v -> 'reminders') WITH ORDINALITY r(x, n)), '[]'::jsonb));
EXCEPTION WHEN foreign_key_violation OR check_violation OR not_null_violation OR unique_violation OR invalid_text_representation OR numeric_value_out_of_range
              OR datetime_field_overflow OR invalid_datetime_format OR string_data_right_truncation OR invalid_parameter_value THEN
    -- Datenbankfehler wegen falscher Verweise oder Werte der Nutzlast werden zum Fachfehler (ein Rohfehler der Datenbank erreicht nie die Oberfläche)
    PERFORM immo_raise('reference_invalid', 'Eine Angabe verweist auf etwas, das es nicht gibt, oder ist bereits vergeben', jsonb_build_object('detail', left(SQLERRM, 240)));
END $$;
CREATE OR REPLACE FUNCTION immo_api_immo_reminders_snooze(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
BEGIN PERFORM immo_api_check('masterdata.read', p);
    RETURN immo_reminder_act(immo_pj_text(p, 'reminder_key'), 'snoozed', immo_pj_date(p, 'until'), immo_pj_text(p, 'reason'));
EXCEPTION WHEN foreign_key_violation OR check_violation OR not_null_violation OR unique_violation OR invalid_text_representation OR numeric_value_out_of_range
              OR datetime_field_overflow OR invalid_datetime_format OR string_data_right_truncation OR invalid_parameter_value THEN
    -- Datenbankfehler wegen falscher Verweise oder Werte der Nutzlast werden zum Fachfehler (ein Rohfehler der Datenbank erreicht nie die Oberfläche)
    PERFORM immo_raise('reference_invalid', 'Eine Angabe verweist auf etwas, das es nicht gibt, oder ist bereits vergeben', jsonb_build_object('detail', left(SQLERRM, 240)));
END $$;
CREATE OR REPLACE FUNCTION immo_api_immo_reminders_dismiss(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
BEGIN PERFORM immo_api_check('masterdata.read', p);
    RETURN immo_reminder_act(immo_pj_text(p, 'reminder_key'), COALESCE(immo_pj_text(p, 'kind'), 'dismissed'), NULL, immo_pj_text(p, 'reason'));
EXCEPTION WHEN foreign_key_violation OR check_violation OR not_null_violation OR unique_violation OR invalid_text_representation OR numeric_value_out_of_range
              OR datetime_field_overflow OR invalid_datetime_format OR string_data_right_truncation OR invalid_parameter_value THEN
    -- Datenbankfehler wegen falscher Verweise oder Werte der Nutzlast werden zum Fachfehler (ein Rohfehler der Datenbank erreicht nie die Oberfläche)
    PERFORM immo_raise('reference_invalid', 'Eine Angabe verweist auf etwas, das es nicht gibt, oder ist bereits vergeben', jsonb_build_object('detail', left(SQLERRM, 240)));
END $$;
CREATE OR REPLACE FUNCTION immo_api_immo_deadlines_save(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
BEGIN PERFORM immo_api_check_entity('masterdata.write', immo_pj_text(p, 'entity_type'), immo_pj_bigint(p, 'entity_id'));
    RETURN immo_ok(jsonb_build_object('id', CASE WHEN immo_pj_text(p, 'deadline_rule_code') IS NOT NULL THEN immo_deadline_create_from_rule(p) ELSE immo_deadline_create(p) END));
EXCEPTION WHEN foreign_key_violation OR check_violation OR not_null_violation OR unique_violation OR invalid_text_representation OR numeric_value_out_of_range
              OR datetime_field_overflow OR invalid_datetime_format OR string_data_right_truncation OR invalid_parameter_value THEN
    -- Datenbankfehler wegen falscher Verweise oder Werte der Nutzlast werden zum Fachfehler (ein Rohfehler der Datenbank erreicht nie die Oberfläche)
    PERFORM immo_raise('reference_invalid', 'Eine Angabe verweist auf etwas, das es nicht gibt, oder ist bereits vergeben', jsonb_build_object('detail', left(SQLERRM, 240)));
END $$;
CREATE OR REPLACE FUNCTION immo_api_immo_deadlines_done(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
BEGIN PERFORM immo_api_p6_check('masterdata.write', 'deadline', immo_pj_bigint(p, 'id'), p);
    RETURN immo_deadline_done(immo_pj_bigint(p, 'id'), immo_pj_text(p, 'note'));
EXCEPTION WHEN foreign_key_violation OR check_violation OR not_null_violation OR unique_violation OR invalid_text_representation OR numeric_value_out_of_range
              OR datetime_field_overflow OR invalid_datetime_format OR string_data_right_truncation OR invalid_parameter_value THEN
    -- Datenbankfehler wegen falscher Verweise oder Werte der Nutzlast werden zum Fachfehler (ein Rohfehler der Datenbank erreicht nie die Oberfläche)
    PERFORM immo_raise('reference_invalid', 'Eine Angabe verweist auf etwas, das es nicht gibt, oder ist bereits vergeben', jsonb_build_object('detail', left(SQLERRM, 240)));
END $$;
CREATE OR REPLACE FUNCTION immo_api_immo_deadlines_create_task(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
BEGIN PERFORM immo_api_p6_check('masterdata.write', 'deadline', immo_pj_bigint(p, 'id'), p);
    RETURN immo_deadline_create_task(immo_pj_bigint(p, 'id'), immo_pj_int(p, 'employee_id'));
EXCEPTION WHEN foreign_key_violation OR check_violation OR not_null_violation OR unique_violation OR invalid_text_representation OR numeric_value_out_of_range
              OR datetime_field_overflow OR invalid_datetime_format OR string_data_right_truncation OR invalid_parameter_value THEN
    -- Datenbankfehler wegen falscher Verweise oder Werte der Nutzlast werden zum Fachfehler (ein Rohfehler der Datenbank erreicht nie die Oberfläche)
    PERFORM immo_raise('reference_invalid', 'Eine Angabe verweist auf etwas, das es nicht gibt, oder ist bereits vergeben', jsonb_build_object('detail', left(SQLERRM, 240)));
END $$;
CREATE OR REPLACE FUNCTION immo_api_immo_notes_save(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
BEGIN PERFORM immo_api_check_entity('masterdata.write', immo_pj_text(p, 'entity_type'), immo_pj_bigint(p, 'entity_id'));
    IF immo_pj_bigint(p, 'id') IS NOT NULL THEN RETURN immo_note_update(immo_pj_bigint(p, 'id'), p ->> 'body', p); END IF;
    RETURN immo_ok(jsonb_build_object('id', immo_note_add(immo_pj_text(p, 'entity_type'), immo_pj_bigint(p, 'entity_id'), COALESCE(immo_pj_text(p, 'kind'), 'info'), p ->> 'body', p)));
EXCEPTION WHEN foreign_key_violation OR check_violation OR not_null_violation OR unique_violation OR invalid_text_representation OR numeric_value_out_of_range
              OR datetime_field_overflow OR invalid_datetime_format OR string_data_right_truncation OR invalid_parameter_value THEN
    -- Datenbankfehler wegen falscher Verweise oder Werte der Nutzlast werden zum Fachfehler (ein Rohfehler der Datenbank erreicht nie die Oberfläche)
    PERFORM immo_raise('reference_invalid', 'Eine Angabe verweist auf etwas, das es nicht gibt, oder ist bereits vergeben', jsonb_build_object('detail', left(SQLERRM, 240)));
END $$;
CREATE OR REPLACE FUNCTION immo_api_immo_notes_list(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
BEGIN PERFORM immo_api_check_entity('masterdata.read', immo_pj_text(p, 'entity_type'), immo_pj_bigint(p, 'entity_id'));
    RETURN immo_note_list(immo_pj_text(p, 'entity_type'), immo_pj_bigint(p, 'entity_id'), COALESCE(p -> 'filter', '{}'::jsonb));
EXCEPTION WHEN foreign_key_violation OR check_violation OR not_null_violation OR unique_violation OR invalid_text_representation OR numeric_value_out_of_range
              OR datetime_field_overflow OR invalid_datetime_format OR string_data_right_truncation OR invalid_parameter_value THEN
    -- Datenbankfehler wegen falscher Verweise oder Werte der Nutzlast werden zum Fachfehler (ein Rohfehler der Datenbank erreicht nie die Oberfläche)
    PERFORM immo_raise('reference_invalid', 'Eine Angabe verweist auf etwas, das es nicht gibt, oder ist bereits vergeben', jsonb_build_object('detail', left(SQLERRM, 240)));
END $$;

-- Klärungspunkte
CREATE OR REPLACE FUNCTION immo_api_immo_clarifications_list(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
BEGIN PERFORM immo_api_check('masterdata.read', p);
    RETURN immo_clarifications_list(COALESCE(p -> 'filter', '{}'::jsonb) || CASE WHEN immo_pj_int(p, 'owner_id') IS NOT NULL THEN jsonb_build_object('owner_id', immo_pj_int(p, 'owner_id')) ELSE '{}'::jsonb END);
EXCEPTION WHEN foreign_key_violation OR check_violation OR not_null_violation OR unique_violation OR invalid_text_representation OR numeric_value_out_of_range
              OR datetime_field_overflow OR invalid_datetime_format OR string_data_right_truncation OR invalid_parameter_value THEN
    -- Datenbankfehler wegen falscher Verweise oder Werte der Nutzlast werden zum Fachfehler (ein Rohfehler der Datenbank erreicht nie die Oberfläche)
    PERFORM immo_raise('reference_invalid', 'Eine Angabe verweist auf etwas, das es nicht gibt, oder ist bereits vergeben', jsonb_build_object('detail', left(SQLERRM, 240)));
END $$;
CREATE OR REPLACE FUNCTION immo_api_immo_clarifications_answer(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
BEGIN PERFORM immo_api_p6_check('clarification.answer', 'clarification', immo_pj_bigint(p, 'id'), p);
    RETURN immo_clarification_answer(immo_pj_bigint(p, 'id'), p -> 'answer');
EXCEPTION WHEN foreign_key_violation OR check_violation OR not_null_violation OR unique_violation OR invalid_text_representation OR numeric_value_out_of_range
              OR datetime_field_overflow OR invalid_datetime_format OR string_data_right_truncation OR invalid_parameter_value THEN
    -- Datenbankfehler wegen falscher Verweise oder Werte der Nutzlast werden zum Fachfehler (ein Rohfehler der Datenbank erreicht nie die Oberfläche)
    PERFORM immo_raise('reference_invalid', 'Eine Angabe verweist auf etwas, das es nicht gibt, oder ist bereits vergeben', jsonb_build_object('detail', left(SQLERRM, 240)));
END $$;
CREATE OR REPLACE FUNCTION immo_api_immo_clarifications_snooze(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
BEGIN PERFORM immo_api_p6_check('clarification.answer', 'clarification', immo_pj_bigint(p, 'id'), p);
    RETURN immo_clarification_snooze(immo_pj_bigint(p, 'id'), immo_pj_date(p, 'until'));
EXCEPTION WHEN foreign_key_violation OR check_violation OR not_null_violation OR unique_violation OR invalid_text_representation OR numeric_value_out_of_range
              OR datetime_field_overflow OR invalid_datetime_format OR string_data_right_truncation OR invalid_parameter_value THEN
    -- Datenbankfehler wegen falscher Verweise oder Werte der Nutzlast werden zum Fachfehler (ein Rohfehler der Datenbank erreicht nie die Oberfläche)
    PERFORM immo_raise('reference_invalid', 'Eine Angabe verweist auf etwas, das es nicht gibt, oder ist bereits vergeben', jsonb_build_object('detail', left(SQLERRM, 240)));
END $$;
CREATE OR REPLACE FUNCTION immo_api_immo_clarifications_dismiss(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
BEGIN PERFORM immo_api_p6_check('clarification.answer', 'clarification', immo_pj_bigint(p, 'id'), p);
    RETURN immo_clarification_dismiss(immo_pj_bigint(p, 'id'), immo_pj_text(p, 'reason'));
EXCEPTION WHEN foreign_key_violation OR check_violation OR not_null_violation OR unique_violation OR invalid_text_representation OR numeric_value_out_of_range
              OR datetime_field_overflow OR invalid_datetime_format OR string_data_right_truncation OR invalid_parameter_value THEN
    -- Datenbankfehler wegen falscher Verweise oder Werte der Nutzlast werden zum Fachfehler (ein Rohfehler der Datenbank erreicht nie die Oberfläche)
    PERFORM immo_raise('reference_invalid', 'Eine Angabe verweist auf etwas, das es nicht gibt, oder ist bereits vergeben', jsonb_build_object('detail', left(SQLERRM, 240)));
END $$;
CREATE OR REPLACE FUNCTION immo_api_immo_clarifications_create(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
BEGIN PERFORM immo_api_check('clarification.answer', p);
    IF immo_pj_text(p, 'entity_type') IS NOT NULL AND immo_pj_bigint(p, 'entity_id') IS NOT NULL THEN
        PERFORM immo_api_check_entity('clarification.answer', immo_pj_text(p, 'entity_type'), immo_pj_bigint(p, 'entity_id'));
    END IF;
    RETURN immo_ok(jsonb_build_object('id', immo_clarification_create(p)));
EXCEPTION WHEN foreign_key_violation OR check_violation OR not_null_violation OR unique_violation OR invalid_text_representation OR numeric_value_out_of_range
              OR datetime_field_overflow OR invalid_datetime_format OR string_data_right_truncation OR invalid_parameter_value THEN
    -- Datenbankfehler wegen falscher Verweise oder Werte der Nutzlast werden zum Fachfehler (ein Rohfehler der Datenbank erreicht nie die Oberfläche)
    PERFORM immo_raise('reference_invalid', 'Eine Angabe verweist auf etwas, das es nicht gibt, oder ist bereits vergeben', jsonb_build_object('detail', left(SQLERRM, 240)));
END $$;

-- Schriftverkehr
CREATE OR REPLACE FUNCTION immo_api_immo_communication_draft(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
BEGIN PERFORM immo_api_check('letter.write', jsonb_build_object('owner_id', COALESCE(immo_pj_int(p, 'owner_id'), immo_pj_int(p -> 'entity', 'owner_id'),
                                                                                    (SELECT c.owner_id FROM contracts_immo c WHERE c.id = immo_pj_int(p -> 'entity', 'contract_id')))));
    RETURN immo_communication_draft(p);
EXCEPTION WHEN foreign_key_violation OR check_violation OR not_null_violation OR unique_violation OR invalid_text_representation OR numeric_value_out_of_range
              OR datetime_field_overflow OR invalid_datetime_format OR string_data_right_truncation OR invalid_parameter_value THEN
    -- Datenbankfehler wegen falscher Verweise oder Werte der Nutzlast werden zum Fachfehler (ein Rohfehler der Datenbank erreicht nie die Oberfläche)
    PERFORM immo_raise('reference_invalid', 'Eine Angabe verweist auf etwas, das es nicht gibt, oder ist bereits vergeben', jsonb_build_object('detail', left(SQLERRM, 240)));
END $$;
CREATE OR REPLACE FUNCTION immo_api_immo_communication_update(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
BEGIN PERFORM immo_api_p6_check('letter.write', 'communication', immo_pj_bigint(p, 'communication_id'), p);
    RETURN immo_communication_update(p);
EXCEPTION WHEN foreign_key_violation OR check_violation OR not_null_violation OR unique_violation OR invalid_text_representation OR numeric_value_out_of_range
              OR datetime_field_overflow OR invalid_datetime_format OR string_data_right_truncation OR invalid_parameter_value THEN
    -- Datenbankfehler wegen falscher Verweise oder Werte der Nutzlast werden zum Fachfehler (ein Rohfehler der Datenbank erreicht nie die Oberfläche)
    PERFORM immo_raise('reference_invalid', 'Eine Angabe verweist auf etwas, das es nicht gibt, oder ist bereits vergeben', jsonb_build_object('detail', left(SQLERRM, 240)));
END $$;
CREATE OR REPLACE FUNCTION immo_api_immo_communication_send(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
BEGIN PERFORM immo_api_p6_check('letter.send', 'communication', immo_pj_bigint(p, 'communication_id'), p);
    RETURN immo_communication_send(p);
EXCEPTION WHEN foreign_key_violation OR check_violation OR not_null_violation OR unique_violation OR invalid_text_representation OR numeric_value_out_of_range
              OR datetime_field_overflow OR invalid_datetime_format OR string_data_right_truncation OR invalid_parameter_value THEN
    -- Datenbankfehler wegen falscher Verweise oder Werte der Nutzlast werden zum Fachfehler (ein Rohfehler der Datenbank erreicht nie die Oberfläche)
    PERFORM immo_raise('reference_invalid', 'Eine Angabe verweist auf etwas, das es nicht gibt, oder ist bereits vergeben', jsonb_build_object('detail', left(SQLERRM, 240)));
END $$;
CREATE OR REPLACE FUNCTION immo_api_immo_communication_list(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
BEGIN PERFORM immo_api_check_entity('masterdata.read', immo_pj_text(p, 'entity_type'), immo_pj_bigint(p, 'entity_id'));
    RETURN immo_correspondence_file(immo_pj_text(p, 'entity_type'), immo_pj_bigint(p, 'entity_id'), p);
EXCEPTION WHEN foreign_key_violation OR check_violation OR not_null_violation OR unique_violation OR invalid_text_representation OR numeric_value_out_of_range
              OR datetime_field_overflow OR invalid_datetime_format OR string_data_right_truncation OR invalid_parameter_value THEN
    -- Datenbankfehler wegen falscher Verweise oder Werte der Nutzlast werden zum Fachfehler (ein Rohfehler der Datenbank erreicht nie die Oberfläche)
    PERFORM immo_raise('reference_invalid', 'Eine Angabe verweist auf etwas, das es nicht gibt, oder ist bereits vergeben', jsonb_build_object('detail', left(SQLERRM, 240)));
END $$;
CREATE OR REPLACE FUNCTION immo_api_immo_communication_get(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
BEGIN PERFORM immo_api_p6_check('masterdata.read', 'communication', immo_pj_bigint(p, 'communication_id'), p);
    RETURN immo_communication_get(immo_pj_bigint(p, 'communication_id'));
EXCEPTION WHEN foreign_key_violation OR check_violation OR not_null_violation OR unique_violation OR invalid_text_representation OR numeric_value_out_of_range
              OR datetime_field_overflow OR invalid_datetime_format OR string_data_right_truncation OR invalid_parameter_value THEN
    -- Datenbankfehler wegen falscher Verweise oder Werte der Nutzlast werden zum Fachfehler (ein Rohfehler der Datenbank erreicht nie die Oberfläche)
    PERFORM immo_raise('reference_invalid', 'Eine Angabe verweist auf etwas, das es nicht gibt, oder ist bereits vergeben', jsonb_build_object('detail', left(SQLERRM, 240)));
END $$;
CREATE OR REPLACE FUNCTION immo_api_immo_communication_batch(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE
    v_res jsonb;
BEGIN
    IF immo_pj_int(p, 'batch_id') IS NOT NULL THEN
        PERFORM immo_api_p6_check('letter.send', 'batch', immo_pj_bigint(p, 'batch_id'), p);
        RETURN immo_communication_batch_send(immo_pj_int(p, 'batch_id'), p);
    END IF;
    PERFORM immo_api_check('letter.write', p);
    v_res := immo_communication_draft(p || jsonb_build_object('serial', true));
    RETURN v_res;
EXCEPTION WHEN foreign_key_violation OR check_violation OR not_null_violation OR unique_violation OR invalid_text_representation OR numeric_value_out_of_range
              OR datetime_field_overflow OR invalid_datetime_format OR string_data_right_truncation OR invalid_parameter_value THEN
    -- Datenbankfehler wegen falscher Verweise oder Werte der Nutzlast werden zum Fachfehler (ein Rohfehler der Datenbank erreicht nie die Oberfläche)
    PERFORM immo_raise('reference_invalid', 'Eine Angabe verweist auf etwas, das es nicht gibt, oder ist bereits vergeben', jsonb_build_object('detail', left(SQLERRM, 240)));
END $$;
CREATE OR REPLACE FUNCTION immo_api_immo_communication_receive(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
BEGIN PERFORM immo_api_check('letter.write', jsonb_build_object('owner_id', COALESCE(immo_pj_int(p, 'owner_id'), (SELECT c.owner_id FROM contracts_immo c WHERE c.id = immo_pj_int(p -> 'entity', 'contract_id')))));
    RETURN immo_communication_receive(p);
EXCEPTION WHEN foreign_key_violation OR check_violation OR not_null_violation OR unique_violation OR invalid_text_representation OR numeric_value_out_of_range
              OR datetime_field_overflow OR invalid_datetime_format OR string_data_right_truncation OR invalid_parameter_value THEN
    -- Datenbankfehler wegen falscher Verweise oder Werte der Nutzlast werden zum Fachfehler (ein Rohfehler der Datenbank erreicht nie die Oberfläche)
    PERFORM immo_raise('reference_invalid', 'Eine Angabe verweist auf etwas, das es nicht gibt, oder ist bereits vergeben', jsonb_build_object('detail', left(SQLERRM, 240)));
END $$;
CREATE OR REPLACE FUNCTION immo_api_immo_dispatch_status(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
BEGIN PERFORM immo_api_p6_check('letter.send', 'dispatch', immo_pj_bigint(p, 'dispatch_id'), p);
    IF p -> 'event' IS NULL THEN RETURN immo_dispatch_get(immo_pj_bigint(p, 'dispatch_id')); END IF;
    RETURN immo_dispatch_status(immo_pj_bigint(p, 'dispatch_id'), p -> 'event');
EXCEPTION WHEN foreign_key_violation OR check_violation OR not_null_violation OR unique_violation OR invalid_text_representation OR numeric_value_out_of_range
              OR datetime_field_overflow OR invalid_datetime_format OR string_data_right_truncation OR invalid_parameter_value THEN
    -- Datenbankfehler wegen falscher Verweise oder Werte der Nutzlast werden zum Fachfehler (ein Rohfehler der Datenbank erreicht nie die Oberfläche)
    PERFORM immo_raise('reference_invalid', 'Eine Angabe verweist auf etwas, das es nicht gibt, oder ist bereits vergeben', jsonb_build_object('detail', left(SQLERRM, 240)));
END $$;
CREATE OR REPLACE FUNCTION immo_api_immo_dispatch_receipt(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
BEGIN PERFORM immo_api_p6_check('letter.send', 'dispatch', immo_pj_bigint(p, 'dispatch_id'), p);
    RETURN immo_legal_receipt(immo_pj_bigint(p, 'dispatch_id'), COALESCE(p -> 'proof', '{}'::jsonb));
EXCEPTION WHEN foreign_key_violation OR check_violation OR not_null_violation OR unique_violation OR invalid_text_representation OR numeric_value_out_of_range
              OR datetime_field_overflow OR invalid_datetime_format OR string_data_right_truncation OR invalid_parameter_value THEN
    -- Datenbankfehler wegen falscher Verweise oder Werte der Nutzlast werden zum Fachfehler (ein Rohfehler der Datenbank erreicht nie die Oberfläche)
    PERFORM immo_raise('reference_invalid', 'Eine Angabe verweist auf etwas, das es nicht gibt, oder ist bereits vergeben', jsonb_build_object('detail', left(SQLERRM, 240)));
END $$;
CREATE OR REPLACE FUNCTION immo_api_immo_party_channel_save(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
BEGIN PERFORM immo_api_check('masterdata.write', p);
    RETURN immo_party_channel_save(p);
EXCEPTION WHEN foreign_key_violation OR check_violation OR not_null_violation OR unique_violation OR invalid_text_representation OR numeric_value_out_of_range
              OR datetime_field_overflow OR invalid_datetime_format OR string_data_right_truncation OR invalid_parameter_value THEN
    -- Datenbankfehler wegen falscher Verweise oder Werte der Nutzlast werden zum Fachfehler (ein Rohfehler der Datenbank erreicht nie die Oberfläche)
    PERFORM immo_raise('reference_invalid', 'Eine Angabe verweist auf etwas, das es nicht gibt, oder ist bereits vergeben', jsonb_build_object('detail', left(SQLERRM, 240)));
END $$;
CREATE OR REPLACE FUNCTION immo_api_immo_templates_list(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
BEGIN PERFORM immo_api_check('masterdata.read', p);
    RETURN immo_templates_list(p);
EXCEPTION WHEN foreign_key_violation OR check_violation OR not_null_violation OR unique_violation OR invalid_text_representation OR numeric_value_out_of_range
              OR datetime_field_overflow OR invalid_datetime_format OR string_data_right_truncation OR invalid_parameter_value THEN
    -- Datenbankfehler wegen falscher Verweise oder Werte der Nutzlast werden zum Fachfehler (ein Rohfehler der Datenbank erreicht nie die Oberfläche)
    PERFORM immo_raise('reference_invalid', 'Eine Angabe verweist auf etwas, das es nicht gibt, oder ist bereits vergeben', jsonb_build_object('detail', left(SQLERRM, 240)));
END $$;
CREATE OR REPLACE FUNCTION immo_api_immo_templates_save(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
BEGIN PERFORM immo_api_check('templates.manage', p, true);
    RETURN immo_ok(jsonb_build_object('id', immo_template_save(p)));
EXCEPTION WHEN foreign_key_violation OR check_violation OR not_null_violation OR unique_violation OR invalid_text_representation OR numeric_value_out_of_range
              OR datetime_field_overflow OR invalid_datetime_format OR string_data_right_truncation OR invalid_parameter_value THEN
    -- Datenbankfehler wegen falscher Verweise oder Werte der Nutzlast werden zum Fachfehler (ein Rohfehler der Datenbank erreicht nie die Oberfläche)
    PERFORM immo_raise('reference_invalid', 'Eine Angabe verweist auf etwas, das es nicht gibt, oder ist bereits vergeben', jsonb_build_object('detail', left(SQLERRM, 240)));
END $$;
CREATE OR REPLACE FUNCTION immo_api_immo_templates_review(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
BEGIN PERFORM immo_api_check('templates.manage', p, true);
    RETURN immo_template_review(immo_pj_int(p, 'template_id'), immo_pj_text(p, 'reviewed_by'));
EXCEPTION WHEN foreign_key_violation OR check_violation OR not_null_violation OR unique_violation OR invalid_text_representation OR numeric_value_out_of_range
              OR datetime_field_overflow OR invalid_datetime_format OR string_data_right_truncation OR invalid_parameter_value THEN
    -- Datenbankfehler wegen falscher Verweise oder Werte der Nutzlast werden zum Fachfehler (ein Rohfehler der Datenbank erreicht nie die Oberfläche)
    PERFORM immo_raise('reference_invalid', 'Eine Angabe verweist auf etwas, das es nicht gibt, oder ist bereits vergeben', jsonb_build_object('detail', left(SQLERRM, 240)));
END $$;
CREATE OR REPLACE FUNCTION immo_api_immo_templates_preview(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
BEGIN PERFORM immo_api_check('masterdata.read', p);
    RETURN immo_letter_render_data(COALESCE(immo_pj_int(p, 'template_id'), immo_letter_template_id(immo_pj_text(p, 'template_code'), COALESCE(immo_pj_text(p, 'language'), 'de'), immo_pj_int(p, 'owner_id'),
                                                                                              COALESCE(immo_pj_date(p, 'as_of'), CURRENT_DATE))),
                                   COALESCE(p -> 'entity', '{}'::jsonb), COALESCE(immo_pj_date(p, 'as_of'), CURRENT_DATE));
EXCEPTION WHEN foreign_key_violation OR check_violation OR not_null_violation OR unique_violation OR invalid_text_representation OR numeric_value_out_of_range
              OR datetime_field_overflow OR invalid_datetime_format OR string_data_right_truncation OR invalid_parameter_value THEN
    -- Datenbankfehler wegen falscher Verweise oder Werte der Nutzlast werden zum Fachfehler (ein Rohfehler der Datenbank erreicht nie die Oberfläche)
    PERFORM immo_raise('reference_invalid', 'Eine Angabe verweist auf etwas, das es nicht gibt, oder ist bereits vergeben', jsonb_build_object('detail', left(SQLERRM, 240)));
END $$;

COMMENT ON FUNCTION immo_p6_owner(text, bigint) IS 'Eigentümer einer Sache (Dokument, Schreiben, Versand, Klärungspunkt, Frist, Empfehlung, Vorlage, KI-Auftrag) für die Rechteprüfung';
COMMENT ON FUNCTION immo_api_p6_check(text, text, bigint, jsonb) IS 'Prüft Recht und Geltungsbereich anhand des Eigentümers einer Sache (Dokument, Schreiben, Versand, Klärungspunkt, Frist, Empfehlung, KI-Auftrag)';
COMMENT ON FUNCTION immo_api_immo_documents_upload(jsonb) IS 'API-Aktion immoDocumentsUpload: legt ein Dokument mit Prüfwert und Dublettenprüfung ab; prüft zuerst das Recht';
COMMENT ON FUNCTION immo_api_immo_documents_list(jsonb) IS 'API-Aktion immoDocumentsList: Dokumente einer Sache; prüft zuerst das Recht';
COMMENT ON FUNCTION immo_api_immo_documents_get(jsonb) IS 'API-Aktion immoDocumentsGet: ein Dokument mit Verknüpfungen und Auszügen; prüft zuerst das Recht';
COMMENT ON FUNCTION immo_api_immo_documents_link(jsonb) IS 'API-Aktion immoDocumentsLink: hängt ein Dokument an eine Sache; prüft zuerst das Recht';
COMMENT ON FUNCTION immo_api_immo_documents_unlink(jsonb) IS 'API-Aktion immoDocumentsUnlink: löst eine Verknüpfung; prüft zuerst das Recht';
COMMENT ON FUNCTION immo_api_immo_documents_search(jsonb) IS 'API-Aktion immoDocumentsSearch: Volltextsuche; prüft zuerst das Recht';
COMMENT ON FUNCTION immo_api_immo_documents_checklist(jsonb) IS 'API-Aktion immoDocumentsChecklist: Pflichtdokumente einer Ebene; prüft zuerst das Recht';
COMMENT ON FUNCTION immo_api_immo_documents_delete(jsonb) IS 'API-Aktion immoDocumentsDelete: löscht ein Dokument weich, sofern keine Frist oder Sperre besteht; prüft zuerst das Recht';
COMMENT ON FUNCTION immo_api_immo_settlement_evidence(jsonb) IS 'API-Aktion immoSettlementEvidence: Belegpaket einer Abrechnung; prüft zuerst das Recht';
COMMENT ON FUNCTION immo_api_immo_ai_consent_get(jsonb) IS 'API-Aktion immoAiConsentGet: Einwilligungstext und Lage; prüft zuerst das Recht';
COMMENT ON FUNCTION immo_api_immo_ai_consent_accept(jsonb) IS 'API-Aktion immoAiConsentAccept: erteilt die Einwilligung; prüft zuerst das Recht';
COMMENT ON FUNCTION immo_api_immo_ai_consent_revoke(jsonb) IS 'API-Aktion immoAiConsentRevoke: widerruft die Einwilligung; prüft zuerst das Recht';
COMMENT ON FUNCTION immo_api_immo_ai_agreement_save(jsonb) IS 'API-Aktion immoAiAgreementSave: trägt den Auftragsverarbeitungsvertrag ein; prüft zuerst das Recht';
COMMENT ON FUNCTION immo_api_immo_ai_enqueue(jsonb) IS 'API-Aktion immoAiEnqueue: reiht einen KI-Auftrag ein, nur mit Einwilligung, Vertrag, Schalter und erlaubtem Dokumenttyp; prüft zuerst das Recht';
COMMENT ON FUNCTION immo_api_immo_ai_job_get(jsonb) IS 'API-Aktion immoAiJobGet: Zustand eines KI-Auftrags; prüft zuerst das Recht';
COMMENT ON FUNCTION immo_api_immo_ai_extraction_get(jsonb) IS 'API-Aktion immoAiExtractionGet: Auslesung mit Feldern für den Bestätigungsschirm; prüft zuerst das Recht';
COMMENT ON FUNCTION immo_api_immo_ai_extraction_apply(jsonb) IS 'API-Aktion immoAiExtractionApply: übernimmt bestätigte Felder mit Herkunftsnachweis; prüft zuerst das Recht';
COMMENT ON FUNCTION immo_api_immo_ai_claim(jsonb) IS 'API-Aktion immoAiClaim: Arbeiter holt KI-Aufträge ab; prüft zuerst das Recht';
COMMENT ON FUNCTION immo_api_immo_ai_finish(jsonb) IS 'API-Aktion immoAiFinish: Arbeiter gibt das Ergebnis eines KI-Auftrags zurück; prüft zuerst das Recht';
COMMENT ON FUNCTION immo_api_immo_forms_prefill(jsonb) IS 'API-Aktion immoFormsPrefill: Vorbefüllung eines Formulars aus Bestand und Auszügen; prüft zuerst das Recht';
COMMENT ON FUNCTION immo_api_immo_recommendations_list(jsonb) IS 'API-Aktion immoRecommendationsList: Empfehlungen; prüft zuerst das Recht';
COMMENT ON FUNCTION immo_api_immo_recommendations_refresh(jsonb) IS 'API-Aktion immoRecommendationsRefresh: wertet die Empfehlungsregeln aus; prüft zuerst das Recht';
COMMENT ON FUNCTION immo_api_immo_recommendations_decide(jsonb) IS 'API-Aktion immoRecommendationsDecide: entscheidet eine Empfehlung; prüft zuerst das Recht';
COMMENT ON FUNCTION immo_api_immo_reminders_list(jsonb) IS 'API-Aktion immoRemindersList: Erinnerungen aller Quellen und Heute zu tun, je Zeile mit place (Kurzname der Wohnung statt Vertragsnummer); prüft zuerst das Recht';
COMMENT ON FUNCTION immo_api_immo_reminders_snooze(jsonb) IS 'API-Aktion immoRemindersSnooze: stellt eine Erinnerung zurück; prüft zuerst das Recht';
COMMENT ON FUNCTION immo_api_immo_reminders_dismiss(jsonb) IS 'API-Aktion immoRemindersDismiss: blendet eine Erinnerung aus oder erledigt sie; prüft zuerst das Recht';
COMMENT ON FUNCTION immo_api_immo_deadlines_save(jsonb) IS 'API-Aktion immoDeadlinesSave: legt eine Frist an (auch aus einer Fristregel); prüft zuerst das Recht';
COMMENT ON FUNCTION immo_api_immo_deadlines_done(jsonb) IS 'API-Aktion immoDeadlinesDone: erledigt eine Frist; prüft zuerst das Recht';
COMMENT ON FUNCTION immo_api_immo_deadlines_create_task(jsonb) IS 'API-Aktion immoDeadlinesCreateTask: legt zur Frist einen Kalendereintrag an; prüft zuerst das Recht';
COMMENT ON FUNCTION immo_api_immo_notes_save(jsonb) IS 'API-Aktion immoNotesSave: legt eine Notiz an oder ändert sie; prüft zuerst das Recht';
COMMENT ON FUNCTION immo_api_immo_notes_list(jsonb) IS 'API-Aktion immoNotesList: Notizen einer Sache; prüft zuerst das Recht';
COMMENT ON FUNCTION immo_api_immo_clarifications_list(jsonb) IS 'API-Aktion immoClarificationsList: offene Klärungspunkte; prüft zuerst das Recht';
COMMENT ON FUNCTION immo_api_immo_clarifications_answer(jsonb) IS 'API-Aktion immoClarificationsAnswer: beantwortet einen Klärungspunkt und führt die Folgeaktion aus; prüft zuerst das Recht';
COMMENT ON FUNCTION immo_api_immo_clarifications_snooze(jsonb) IS 'API-Aktion immoClarificationsSnooze: stellt einen Klärungspunkt zurück; prüft zuerst das Recht';
COMMENT ON FUNCTION immo_api_immo_clarifications_dismiss(jsonb) IS 'API-Aktion immoClarificationsDismiss: verwirft einen Klärungspunkt mit Begründung; prüft zuerst das Recht';
COMMENT ON FUNCTION immo_api_immo_clarifications_create(jsonb) IS 'API-Aktion immoClarificationsCreate: legt einen Klärungspunkt an; prüft zuerst das Recht';
COMMENT ON FUNCTION immo_api_immo_communication_draft(jsonb) IS 'API-Aktion immoCommunicationDraft: legt ein Schreiben oder einen Serienbrief als Entwurf an; prüft zuerst das Recht';
COMMENT ON FUNCTION immo_api_immo_communication_update(jsonb) IS 'API-Aktion immoCommunicationUpdate: ändert einen Entwurf; prüft zuerst das Recht';
COMMENT ON FUNCTION immo_api_immo_communication_send(jsonb) IS 'API-Aktion immoCommunicationSend: versendet ein Schreiben nach Rechtsprüfung; prüft zuerst das Recht';
COMMENT ON FUNCTION immo_api_immo_einvoice_propose(jsonb) IS 'API-Aktion immoEinvoicePropose: übersetzt strukturierte Rechnungsdaten in einen Vorschlag (Kostenbeleg, Preisstand, Ablesungen); prüft zuerst das Recht';
COMMENT ON FUNCTION immo_api_immo_communication_list(jsonb) IS 'API-Aktion immoCommunicationList: Schriftverkehrsakte einer Sache; prüft zuerst das Recht';
COMMENT ON FUNCTION immo_api_immo_communication_get(jsonb) IS 'API-Aktion immoCommunicationGet: ein Schreiben mit Versand; prüft zuerst das Recht';
COMMENT ON FUNCTION immo_api_immo_communication_batch(jsonb) IS 'API-Aktion immoCommunicationBatch: legt einen Serienbrief an oder versendet eine Sammlung; prüft zuerst das Recht';
COMMENT ON FUNCTION immo_api_immo_communication_receive(jsonb) IS 'API-Aktion immoCommunicationReceive: erfasst ein eingehendes Schreiben; prüft zuerst das Recht';
COMMENT ON FUNCTION immo_api_immo_dispatch_status(jsonb) IS 'API-Aktion immoDispatchStatus: liefert oder meldet den Stand eines Versands; prüft zuerst das Recht';
COMMENT ON FUNCTION immo_api_immo_dispatch_receipt(jsonb) IS 'API-Aktion immoDispatchReceipt: berechnet den Zugang aus dem Nachweis; prüft zuerst das Recht';
COMMENT ON FUNCTION immo_api_immo_party_channel_save(jsonb) IS 'API-Aktion immoPartyChannelSave: Kanalvorgabe und Einwilligung einer Person; prüft zuerst das Recht';
COMMENT ON FUNCTION immo_api_immo_templates_list(jsonb) IS 'API-Aktion immoTemplatesList: gültige Vorlagen; prüft zuerst das Recht';
COMMENT ON FUNCTION immo_api_immo_templates_save(jsonb) IS 'API-Aktion immoTemplatesSave: speichert eine Vorlage als neue Fassung; prüft zuerst das Recht';
COMMENT ON FUNCTION immo_api_immo_templates_review(jsonb) IS 'API-Aktion immoTemplatesReview: vermerkt die rechtliche Prüfung einer Vorlage; prüft zuerst das Recht';
COMMENT ON FUNCTION immo_api_immo_templates_preview(jsonb) IS 'API-Aktion immoTemplatesPreview: Vorschau einer Vorlage mit nicht aufgelösten Platzhaltern; prüft zuerst das Recht';
