-- ============================================================================
-- Paket 8: Generische Entitäts-Schicht (Metadaten, Listen, Formulare, Suche, Start)
-- Zweck: Alle *_immo-Tabellen werden über Metadaten der Datenbank selbst bedienbar: Verzeichnis der Entitäten,
--        Feldbeschreibung aus pg_catalog, Liste mit Filter und Sortierung, Lesen, Anlegen, Ändern, Löschen,
--        "zum Stichtag ändern", Verweis-Suche, globale Suche und ein Startaufruf (boot).
-- Eigentümer: Arbeitspaket 8. Nur dieses Paket ändert diese Datei.
--
-- Sicherheitsgrundsätze
--   * Entitäts- und Spaltennamen kommen nie ungeprüft in SQL: Tabellen nur aus pg_class (Schema public, Name endet auf _immo,
--     nicht in der Sperrliste), Spalten nur aus pg_attribute dieser Tabelle; Bezeichner immer über format('%I'), Werte über %L
--     oder USING. Operatoren und Sortierrichtungen stammen aus festen Listen. Der Aufrufer liefert nie SQL-Fragmente.
--   * Rechte: Aktion je Tabelle aus immo_gen_rules(); Geltungsbereich über die Eigentümer-, Grundstücks- und Haus-Verweise der
--     Tabelle (auch über Eltern-Tabellen). Beim Schreiben wird der NEUE Zustand erneut geprüft (kein Umhängen in Fremdes).
--   * Geheimnisse: Spalten wie raw_response, token_hash, text_tsv sind nie sichtbar; IBAN, BIC, Steuernummern, Geburtsdatum
--     erscheinen ohne das Recht party.read_sensitive nur maskiert.
--   * Fehler: nur IMMO_*-Fehler mit Feldbezug (params.fields); PostgreSQL-Rohfehler werden übersetzt.
-- Regeln des Upstall-Parsers: nur CREATE OR REPLACE FUNCTION, kein ALTER TABLE, kein "?"-Operator von jsonb, keine
-- Kommentarzeichen in Zeichenketten-Literalen.
-- ============================================================================

-- A  Regeln und Sperrlisten -----------------------------------------------------------------------------------------

-- Zuordnung Tabellenname (ohne _immo) -> Bereich, Lese- und Schreibaktion; die erste passende Regel (kleinste ord) gilt
CREATE OR REPLACE FUNCTION immo_gen_rules() RETURNS TABLE (ord integer, rx text, area_code text, read_action text, write_action text) LANGUAGE sql IMMUTABLE AS $$
    SELECT * FROM (VALUES
        (10,  '^(user_scopes|role_permissions|module_roles|permission_actions)$', 'platform', 'roles.manage', 'roles.manage'),
        (20,  '^(audit_|api_functions)', 'platform', 'audit.read', 'settings.manage'),
        (25,  '^(consent|party_consents|processing_activities|processors|data_breaches|ai_processing|ai_consent)', 'platform', 'masterdata.read', 'consent.manage'),
        (26,  '^erasure_', 'platform', 'privacy.process', 'privacy.process'),
        (27,  '^import_', 'platform', 'import.run', 'import.run'),
        (30,  '^(setting|number_|issued_numbers|legal_|notice_scopes|notice_acknowledgements|demo_runs|setup_|wizard_|retention_|permission)', 'platform', 'masterdata.read', 'settings.manage'),
        (40,  '^(compliance|integrity)', 'platform', 'compliance.view', 'legal_params.manage'),
        (45,  '^recommendation', 'processes', 'process.read', 'process.work'),
        (50,  '^(process|deadline|reminder)', 'processes', 'process.read', 'process.work'),
        (55,  '^period_', 'claims', 'claim.read', 'period.close'),
        (60,  '^(claim|receivable|limitation|legal_proceeding|proceeding|write_off|charge_write|party_legal|legal_event|setoff|dunning|payment_reservation)', 'claims', 'claim.read', 'claim.write'),
        (70,  '^(tax_year|tax_form|tax_notice|input_tax|vat_|withholding|construction_tax|authority_|einvoice|deposit_tax|grest)', 'tax', 'masterdata.read', 'tax_year.write'),
        (80,  '^(prospect|dd_|risk_|financing|funding|search_profile|calc_scenario|transaction_condition|acquisition|proration|settlement_responsible|settlement_duties|takeover|preemption|land_register|encumbrance|loan|collateral|market_|property_tax|depreciation|reserve_norm|repayment|interest_method|amortization|capital_exp|valuation|asset_energy)', 'finance', 'prospect.read', 'prospect.write'),
        (90,  '^(disposal|data_room|broker|division|reinvest|authorization|qualification|management_transfer|transfer_item|export_|offboarding|tenant_offboarding|external_statement|statement_mapping|inventor|owner_result|owner_special|import_reconciliation)', 'disposal', 'masterdata.read', 'disposal.write'),
        (100, '^(meter|reading|supply|supplier|tariff|heating|co2|degree|fuel_heating|comparison_portal|reference_price|reference_segment|price_kind|price_mode|measure_mode|consumption|utility_registration|price_change|time_bases|missing_meter|estimate_method|negative_polic|vacancy_mode|part_role|register_type|structure_change|setup_step|hot_water|ventilation)', 'meters', 'meter.read', 'meter.write'),
        (110, '^(settlement|cost|alloc|apportion|billing|distribution|forecast|prepayment|line_kind|adjustment|external_settlement|check_|plausib|recoverab|transfer_method|tenancy_split|rule_area|expected_cash|budget|supplier_statement|late_interest|fixed_split|expenditure)', 'costs', 'settlement.read', 'cost.write'),
        (120, '^(payment|charge|owner_statement|pl_|ledger|reserve|bank_|sepa|posting|profit_method|vat_reporting|payer|suggestion|remainder|reduction|rent_reduction|equity|owner_equity|receipt_rules|match_method)', 'payments', 'payment.read', 'charge.write'),
        (130, '^(document|ai_|form_|field_|note|clarification|communication|dispatch|generated_doc|letter|placeholder|text_source|media|party_channel|follow_up|answer_type|write_mode|value_source|apply_state|dismissal|extraction|visibility|delivery|holiday|public_holiday|data_transfer|source_status|template_kind)', 'documents', 'document.read', 'document.write'),
        (140, '^(asset|energy|insurance|damage|handover|key_|keys|viewing|listing|locking|obligation|warranty|warranties|defect|work_order|quote|maintenance|emergency|pv_|smoke|permit|building_permit|climate|checklist|feature|responsib|element_cond|priorit|urgency|trade|craft)', 'operations', 'masterdata.read', 'masterdata.write'),
        (150, '^(contract|lease|rent|deposit|termination|notice|modernization|clause|applicant|occupan|occupancy|registration_conf|tenant_request|request_|entry_|incident|warning|index_|restriction|option_|term_|agreement|cap_kind|rent_cap|hardship|justification|increase|comparative|land_lease|management_fee|fee_basis|fee_base|consent_status|permission_polic|service_charge|vat_option|unit_usage|due_rule|payment_method|change_reason|objection|inspection|declaration|decline|tenancy|vacancy|limit_reason|object_role)', 'contracts', 'contract.read', 'contract.write'),
        (160, '^(party|parties|owner|plot|parcel|building|unit|room|billing_group|region|measure|quantity|usage_class|land_use|address|contact|language|name_kind|tax_regime|vat_status|ownership|tenure|role_type|metric|data_source|management_type|bank_account_purpose|entity_type|param_data|account_role|chart_framework)', 'master', 'masterdata.read', 'masterdata.write')
    ) v (ord, rx, area_code, read_action, write_action)
$$;

CREATE OR REPLACE FUNCTION immo_gen_areas() RETURNS TABLE (code text, name text, sort integer) LANGUAGE sql IMMUTABLE AS $$
    SELECT * FROM (VALUES
        ('master', 'Stammdaten', 10), ('contracts', 'Verträge und Miete', 20), ('meters', 'Zähler und Verbrauch', 30),
        ('costs', 'Kosten und Abrechnung', 40), ('payments', 'Zahlungen und Buchhaltung', 50), ('claims', 'Forderungen, Verfahren und Abschluss', 60),
        ('documents', 'Dokumente, Kommunikation und KI', 70), ('operations', 'Gebäudebetrieb', 80), ('finance', 'Ankauf, Finanzierung und Grundstück', 90),
        ('tax', 'Steuer und Behörden', 100), ('disposal', 'Verkauf, Übergabe und Datenraum', 110), ('processes', 'Vorgänge und Fristen', 120),
        ('platform', 'Einstellungen und System', 130), ('other', 'Weitere', 999)
    ) v (code, name, sort)
$$;

-- Tabellen, die nie über die generische Schicht erreichbar sind (Protokoll: eigene API mit Recht audit.read)
CREATE OR REPLACE FUNCTION immo_gen_hidden_tables() RETURNS text[] LANGUAGE sql IMMUTABLE AS $$
    SELECT ARRAY['audit_logs_immo']::text[]
$$;

-- Tabellen, die generisch nur gelesen werden: Rechte, Zähler, Protokolle, Ergebnisse der Rechenwerke und der Vorgangsmaschine
-- (Änderungen laufen über die Fachfunktionen mit ihren Sperren und Prüfungen)
CREATE OR REPLACE FUNCTION immo_gen_readonly_tables() RETURNS text[] LANGUAGE sql IMMUTABLE AS $$
    SELECT ARRAY['api_functions_immo', 'user_scopes_immo', 'role_permissions_immo', 'module_roles_immo', 'permission_actions_immo',
                 'audit_tables_immo', 'number_counters_immo', 'issued_numbers_immo', 'number_ranges_immo', 'legal_params_immo', 'settings_immo',
                 'setting_definitions_immo', 'notice_acknowledgements_immo', 'demo_runs_immo', 'processes_immo', 'process_step_instances_immo',
                 'process_links_immo', 'document_access_logs_immo', 'ai_call_logs_immo', 'import_rows_immo', 'import_batches_immo',
                 'compliance_findings_immo', 'compliance_runs_immo', 'erasure_requests_immo', 'erasure_request_items_immo',
                 'settlements_immo', 'settlement_tenants_immo', 'settlement_lines_immo', 'settlement_segments_immo', 'settlement_cost_totals_immo',
                 'settlement_meter_values_immo', 'settlement_prepayments_immo', 'period_closings_immo']::text[]
$$;

-- Spalten, die nie ausgeliefert werden
CREATE OR REPLACE FUNCTION immo_gen_is_hidden_column(p_name text, p_type text) RETURNS boolean LANGUAGE sql IMMUTABLE AS $$
    SELECT p_type IN ('tsvector', 'bytea', 'tsquery', 'xml')
        OR p_name ~ '(secret|password|passwd|api_key|apikey|private_key|credential|token_hash|access_token|refresh_token)'
        OR p_name IN ('raw_response', 'raw_data', 'text_tsv')
$$;

-- Spalten, die das System pflegt: nie vom Aufrufer gesetzt
CREATE OR REPLACE FUNCTION immo_gen_is_system_column(p_name text) RETURNS boolean LANGUAGE sql IMMUTABLE AS $$
    SELECT p_name IN ('created_at', 'created_by', 'updated_at', 'updated_by', 'is_system', 'is_demo', 'seed_revision', 'anonymized_on', 'erasure_request_id',
                      'restricted_on', 'deleted_at', 'deleted_by', 'client_disabled', 'client_disabled_reason', 'client_disabled_by', 'client_disabled_at',
                      'is_locked', 'locked_at', 'locked_by', 'finalized_at', 'finalized_by', 'booked_at', 'booked_by', 'reversed_at', 'reversed_by',
                      'file_hash', 'stored_path', 'file_size', 'content_hash', 'document_sha256', 'sha256', 'state_hash', 'snapshot_hash', 'schema_hash', 'request_hash')
$$;

-- Maskierung vertraulicher Werte (IBAN: erste vier und letzte vier Zeichen)
CREATE OR REPLACE FUNCTION immo_gen_mask(p_value text) RETURNS text LANGUAGE sql IMMUTABLE AS $$
    SELECT CASE WHEN p_value IS NULL THEN NULL
                WHEN length(p_value) > 10 THEN left(p_value, 4) || ' **** ' || right(p_value, 4)
                ELSE '****' END
$$;

-- Eingabe prüfen: Nutzlast muss ein Objekt sein
CREATE OR REPLACE FUNCTION immo_gen_payload(p jsonb) RETURNS jsonb LANGUAGE plpgsql IMMUTABLE AS $$
BEGIN
    IF p IS NULL THEN RETURN '{}'::jsonb; END IF;
    IF jsonb_typeof(p) <> 'object' THEN
        PERFORM immo_raise('param', 'Die Nutzlast muss ein Objekt sein', jsonb_build_object('field', 'payload'));
    END IF;
    RETURN p;
END
$$;

-- Ganzzahl-Liste aus jsonb-Array
CREATE OR REPLACE FUNCTION immo_gen_ids(p_json jsonb, p_key text) RETURNS integer[] LANGUAGE sql IMMUTABLE AS $$
    SELECT COALESCE(ARRAY(SELECT jsonb_array_elements_text(p_json -> p_key)::integer), ARRAY[]::integer[])
$$;

-- Fehlerübersetzung: macht aus Datenbankfehlern verständliche IMMO_*-Fehler (IMMO_* bleiben unverändert)
-- p_op: save, delete, read; p_table: betroffene Tabelle (für Hinweise "wird noch verwendet von")
CREATE OR REPLACE FUNCTION immo_gen_translate_error(p_state text, p_msg text, p_detail text, p_column text, p_constraint text, p_ctable text, p_op text, p_table text) RETURNS void LANGUAGE plpgsql AS $$
DECLARE
    v_cols   text[];
    v_field  text;
    v_used   jsonb;
    v_ctype  "char";
    v_crel   regclass;
    v_cnt    bigint;
    v_name   text;
    v_j      jsonb;
BEGIN
    IF p_msg ~ '^IMMO_[A-Z0-9_]+$' THEN
        -- Verweisfehler der Polymorphie-Prüfung ohne Feldbezug: das Feld ist entity_id
        IF p_msg = 'IMMO_REFERENCE' AND p_table IS NOT NULL AND COALESCE(p_detail, '') ~ '^\{' THEN
            BEGIN
                v_j := p_detail::jsonb;
                IF v_j #>> '{params,field}' IS NULL AND EXISTS (SELECT 1 FROM pg_attribute a WHERE a.attrelid = to_regclass(format('public.%I', p_table)) AND a.attname = 'entity_id' AND NOT a.attisdropped) THEN
                    p_detail := jsonb_set(v_j, '{params}', COALESCE(v_j -> 'params', '{}'::jsonb) || jsonb_build_object('field', 'entity_id', 'fields', jsonb_build_object('entity_id', 'IMMO_REFERENCE')))::text;
                END IF;
            EXCEPTION WHEN OTHERS THEN
                NULL;
            END;
        END IF;
        RAISE EXCEPTION USING ERRCODE = 'P0001', MESSAGE = p_msg, DETAIL = p_detail;
    END IF;
    p_constraint := NULLIF(p_constraint, ''); p_column := NULLIF(p_column, ''); p_ctable := NULLIF(p_ctable, '');
    IF p_constraint IS NOT NULL THEN
        SELECT k.contype, k.conrelid::regclass, ARRAY(SELECT a.attname::text FROM unnest(k.conkey) u(n) JOIN pg_attribute a ON a.attrelid = k.conrelid AND a.attnum = u.n)
          INTO v_ctype, v_crel, v_cols
          FROM pg_constraint k WHERE k.conname = p_constraint AND k.connamespace = 'public'::regnamespace
           AND (p_ctable IS NULL OR k.conrelid = to_regclass(format('public.%I', p_ctable))) LIMIT 1;
    END IF;
    IF v_cols IS NULL AND p_constraint IS NOT NULL THEN
        -- eindeutiger Index ohne Constraint
        SELECT ARRAY(SELECT a.attname::text FROM unnest(i.indkey::int2[]) WITH ORDINALITY u(n, o) JOIN pg_attribute a ON a.attrelid = i.indrelid AND a.attnum = u.n WHERE u.n > 0 ORDER BY u.o)
          INTO v_cols FROM pg_index i JOIN pg_class ic ON ic.oid = i.indexrelid
         WHERE ic.relname = p_constraint AND ic.relnamespace = 'public'::regnamespace LIMIT 1;
    END IF;
    v_field := COALESCE(p_column, v_cols[1]);
    IF p_state = '23502' THEN
        PERFORM immo_raise('required', 'Das Feld ist ein Pflichtfeld', jsonb_build_object('field', v_field, 'fields', jsonb_build_object(COALESCE(v_field, '_'), 'IMMO_REQUIRED')));
    ELSIF p_state = '23505' THEN
        PERFORM immo_raise('duplicate', 'Dieser Wert ist bereits vergeben', jsonb_build_object('field', v_field, 'columns', to_jsonb(v_cols), 'fields', jsonb_build_object(COALESCE(v_field, '_'), 'IMMO_DUPLICATE')));
    ELSIF p_state = '23503' THEN
        IF p_op = 'delete' OR (v_crel IS NOT NULL AND v_crel::text <> p_table) THEN
            -- noch verwendet: Name und Zahl der verweisenden Zeilen nennen
            v_used := '[]'::jsonb;
            IF v_crel IS NOT NULL AND v_ctype = 'f' THEN
                SELECT COALESCE(NULLIF(substring(regexp_replace(COALESCE(obj_description(v_crel::oid, 'pg_class'), ''), '^Immo[^:]*:\s*', '') from '^[^;(,.]+'), ''), v_crel::text) INTO v_name;
                v_used := jsonb_build_array(jsonb_build_object('entity', v_crel::text, 'name', btrim(v_name), 'column', v_cols[1]));
            END IF;
            PERFORM immo_raise('in_use', 'Der Datensatz wird noch verwendet' || CASE WHEN v_name IS NOT NULL THEN ' von: ' || btrim(v_name) ELSE '' END,
                               jsonb_build_object('used_by', v_used));
        ELSE
            PERFORM immo_raise('reference', CASE WHEN p_constraint IS NULL AND COALESCE(p_msg, '') <> '' THEN p_msg ELSE 'Der verknüpfte Datensatz existiert nicht' END, jsonb_build_object('field', v_field, 'fields', jsonb_build_object(COALESCE(v_field, '_'), 'IMMO_REFERENCE')));
        END IF;
    ELSIF p_state = '23514' THEN
        PERFORM immo_raise('check', 'Der Wert verletzt eine Regel der Tabelle', jsonb_build_object('field', v_field, 'columns', to_jsonb(v_cols), 'rule', p_constraint, 'fields', jsonb_build_object(COALESCE(v_field, '_'), 'IMMO_CHECK')));
    ELSIF p_state = '23P01' THEN
        PERFORM immo_raise('overlap', COALESCE(NULLIF(p_msg, ''), 'Der Zeitraum überschneidet sich mit einem vorhandenen Datensatz'), NULL);
    ELSIF p_state IN ('22001', '22003', '22P02', '22007', '22008', '22012', '22023', '22P05', '22021', '22026', '22004', '22018', '22019', '22025', '2200B', '22000') OR p_state LIKE '22%' THEN
        PERFORM immo_raise('param', 'Ein Wert ist ungültig oder zu lang', jsonb_build_object('field', v_field, 'fields', jsonb_build_object(COALESCE(v_field, '_'), 'IMMO_PARAM')));
    ELSIF p_state IN ('40001', '40P01') THEN
        PERFORM immo_raise('conflict', 'Der Datensatz wurde gleichzeitig geändert; bitte erneut versuchen', NULL);
    ELSIF p_state = '42501' THEN
        PERFORM immo_raise('forbidden', 'Keine Berechtigung für diese Aktion', NULL);
    ELSIF p_state = 'P0001' THEN
        -- Sperrtrigger und Fachprüfungen anderer Pakete mit eigenem Text
        PERFORM immo_raise('rejected', COALESCE(NULLIF(p_msg, ''), 'Die Änderung wurde abgelehnt'), NULL);
    END IF;
    -- unbekannter Fehler: nur der Zustandscode, die Meldung nur mit Entwicklerschalter (set oserp.immo_debug = on)
    PERFORM immo_raise('db', 'Die Aktion konnte nicht ausgeführt werden',
                       jsonb_build_object('sqlstate', p_state) || CASE WHEN COALESCE(current_setting('oserp.immo_debug', true), '') = 'on' THEN jsonb_build_object('debug', p_msg, 'table', p_table) ELSE '{}'::jsonb END);
END
$$;

-- B  Entitäten auflösen, Tabellen- und Spalteninfo aus pg_catalog -----------------------------------------------------

-- Wandelt Entitätstyp (building) oder Tabellenname (buildings_immo) in einen geprüften Tabellennamen um; sonst IMMO_ENTITY_UNKNOWN
CREATE OR REPLACE FUNCTION immo_gen_resolve(p_entity text) RETURNS text LANGUAGE plpgsql STABLE AS $$
DECLARE
    v     text := lower(btrim(COALESCE(p_entity, '')));
    v_tbl text;
BEGIN
    IF v !~ '^[a-z][a-z0-9_]{1,62}$' THEN
        PERFORM immo_raise('param', 'Die Entität fehlt oder ist ungültig', jsonb_build_object('field', 'entity'));
    END IF;
    IF v ~ '_immo$' THEN
        v_tbl := v;
    ELSE
        SELECT e.table_name INTO v_tbl FROM entity_types_immo e WHERE e.code = v AND e.active;
    END IF;
    IF v_tbl IS NULL OR v_tbl = ANY(immo_gen_hidden_tables()) OR NOT EXISTS (
           SELECT 1 FROM pg_class c WHERE c.relnamespace = 'public'::regnamespace AND c.relkind IN ('r', 'p') AND c.relname = v_tbl AND c.relname LIKE '%\_immo') THEN
        PERFORM immo_raise('entity_unknown', 'Unbekannte Entität', jsonb_build_object('field', 'entity'));
    END IF;
    RETURN v_tbl;
END
$$;

-- Katalog = Tabelle mit dem Textschlüssel code als einzigem Primärschlüssel
CREATE OR REPLACE FUNCTION immo_gen_is_catalog(p_table text) RETURNS boolean LANGUAGE sql STABLE AS $$
    SELECT EXISTS (SELECT 1 FROM pg_constraint k
                    WHERE k.conrelid = to_regclass(format('public.%I', p_table)) AND k.contype = 'p' AND cardinality(k.conkey) = 1
                      AND (SELECT a.attname FROM pg_attribute a WHERE a.attrelid = k.conrelid AND a.attnum = k.conkey[1]) = 'code')
$$;

-- Primärschlüsselspalten in Schlüsselreihenfolge
CREATE OR REPLACE FUNCTION immo_gen_pk_columns(p_table text) RETURNS text[] LANGUAGE sql STABLE AS $$
    SELECT COALESCE((SELECT ARRAY(SELECT a.attname::text FROM unnest(k.conkey) WITH ORDINALITY u(n, o) JOIN pg_attribute a ON a.attrelid = k.conrelid AND a.attnum = u.n ORDER BY u.o)
                       FROM pg_constraint k WHERE k.conrelid = to_regclass(format('public.%I', p_table)) AND k.contype = 'p'), ARRAY[]::text[])
$$;

-- Anlegen über die generische Schicht möglich? Nein, wenn eine verborgene Spalte (Geheimnis, Prüfsumme, Zugriffsschlüssel) Pflicht ohne Vorgabe ist:
-- solche Datensätze entstehen nur über die Fachfunktion
CREATE OR REPLACE FUNCTION immo_gen_no_create_tables() RETURNS text[] LANGUAGE sql IMMUTABLE AS $$
    SELECT ARRAY['documents_immo']::text[]
$$;

CREATE OR REPLACE FUNCTION immo_gen_creatable(p_table text) RETURNS boolean LANGUAGE sql STABLE AS $$
    SELECT p_table <> ALL (immo_gen_no_create_tables()) AND NOT EXISTS (SELECT 1 FROM pg_attribute a
                        WHERE a.attrelid = to_regclass(format('public.%I', p_table)) AND a.attnum > 0 AND NOT a.attisdropped
                          AND a.attnotnull AND NOT a.atthasdef AND a.attidentity = '' AND a.attgenerated = ''
                          AND (immo_gen_is_hidden_column(a.attname::text, format_type(a.atttypid, NULL)) OR immo_gen_is_system_column(a.attname::text)))
$$;

-- Bereich, Aktionen und Eigenschaften einer Tabelle (benutzerunabhängig)
CREATE OR REPLACE FUNCTION immo_gen_table_info(p_table text) RETURNS jsonb LANGUAGE sql STABLE AS $$
    WITH s AS (SELECT regexp_replace(p_table, '_immo$', '') AS short),
         r AS (SELECT rr.* FROM s JOIN immo_gen_rules() rr ON s.short ~ rr.rx ORDER BY rr.ord LIMIT 1)
    SELECT jsonb_build_object(
               'table', p_table, 'area', COALESCE((SELECT area_code FROM r), 'other'),
               'read', COALESCE((SELECT read_action FROM r), 'masterdata.read'),
               'write', COALESCE((SELECT write_action FROM r), 'masterdata.write'),
               'delete', CASE WHEN COALESCE((SELECT area_code FROM r), 'other') = 'master' THEN 'masterdata.delete' ELSE COALESCE((SELECT write_action FROM r), 'masterdata.write') END,
               'catalog', immo_gen_is_catalog(p_table),
               'readonly', p_table = ANY(immo_gen_readonly_tables()) OR cardinality(immo_gen_pk_columns(p_table)) = 0,
               'creatable', immo_gen_creatable(p_table))
$$;

-- Spalten einer Tabelle mit Feldart, Pflicht, Verweisziel, Schutz (ohne verborgene Spalten)
CREATE OR REPLACE FUNCTION immo_gen_columns(p_table text) RETURNS TABLE (
    ord integer, name text, type_name text, type_full text, not_null boolean, has_default boolean, default_expr text, is_generated boolean,
    is_pk boolean, comment text, fk_table text, fk_column text, ref_is_catalog boolean, sensitive boolean, readonly boolean, kind text,
    max_length integer, num_scale integer, ref_cascade boolean) LANGUAGE sql STABLE AS $$
    WITH rel AS (SELECT to_regclass(format('public.%I', p_table)) AS oid),
    pk AS (SELECT COALESCE((SELECT k.conkey FROM pg_constraint k, rel WHERE k.conrelid = rel.oid AND k.contype = 'p'), ARRAY[]::int2[]) AS cols),
    fk AS (SELECT k.conkey[1] AS attnum, c2.relname::text AS ref_table, a2.attname::text AS ref_col, (k.confdeltype = 'c') AS casc
             FROM pg_constraint k JOIN rel ON k.conrelid = rel.oid
             JOIN pg_class c2 ON c2.oid = k.confrelid AND c2.relnamespace = 'public'::regnamespace AND c2.relname LIKE '%\_immo'
             JOIN pg_attribute a2 ON a2.attrelid = k.confrelid AND a2.attnum = k.confkey[1]
            WHERE k.contype = 'f' AND cardinality(k.conkey) = 1),
    base AS (
        SELECT a.attnum::integer AS ord, a.attname::text AS name, t.typname::text AS type_name, format_type(a.atttypid, a.atttypmod) AS type_full,
               a.attnotnull AS not_null, (a.atthasdef OR a.attidentity <> '') AS has_default, pg_get_expr(d.adbin, d.adrelid) AS default_expr,
               (a.attgenerated <> '') AS is_generated, (a.attnum = ANY(pk.cols)) AS is_pk,
               col_description(a.attrelid, a.attnum) AS comment, f.ref_table, f.ref_col, COALESCE(f.casc, false) AS ref_cascade,
               CASE WHEN a.atttypmod > 4 AND t.typname = 'varchar' THEN a.atttypmod - 4 END AS max_length,
               CASE WHEN t.typname = 'numeric' AND a.atttypmod > 4 THEN (a.atttypmod - 4) & 65535 END AS num_scale
          FROM rel CROSS JOIN pk JOIN pg_attribute a ON a.attrelid = rel.oid AND a.attnum > 0 AND NOT a.attisdropped
          JOIN pg_type t ON t.oid = a.atttypid
          LEFT JOIN pg_attrdef d ON d.adrelid = a.attrelid AND d.adnum = a.attnum
          LEFT JOIN fk f ON f.attnum = a.attnum)
    SELECT b.ord, b.name, b.type_name, b.type_full, b.not_null, b.has_default, b.default_expr, b.is_generated, b.is_pk, b.comment, b.ref_table, b.ref_col,
           CASE WHEN b.ref_table IS NOT NULL THEN immo_gen_is_catalog(b.ref_table) END AS ref_is_catalog,
           (b.type_name IN ('text', 'varchar', 'date') AND b.name ~ '(^|_)(iban|bic)$|^(birth_date|death_date|tax_id|vat_id|tax_number|tax_no|tax_ref|loan_account_no|account_no|account_number)$') AS sensitive,
           (b.is_generated OR immo_gen_is_system_column(b.name) OR (b.is_pk AND COALESCE(b.default_expr ~ '^nextval', false))) AS readonly,
           CASE
               WHEN b.ref_table IS NOT NULL THEN CASE WHEN immo_gen_is_catalog(b.ref_table) THEN 'choice' ELSE 'reference' END
               WHEN b.type_name = 'bool' THEN 'boolean'
               WHEN b.type_name IN ('int2', 'int4', 'int8') THEN 'integer'
               WHEN b.type_name = 'numeric' THEN
                   CASE WHEN b.name ~ '(pct|percent|prozent|_rate$|^rate$|ratio|quota)' AND b.name !~ 'amount' THEN 'percent'
                        WHEN b.num_scale = 2 AND b.name !~ '(area|quantity|factor|weight|volume|consumption|_m2|_m3|_kwh|latitude|longitude|share)'
                             AND (b.name ~ '(amount|price|cost|rent|fee|sum|total|balance|budget|premium|deposit|salary|payment|charge|interest|value|eur|tax|fine|surcharge|discount|credit|debit|prepay|advance|reserve)' OR COALESCE(b.comment, '') ~ '(EUR|Euro|Betrag)') THEN 'money'
                        ELSE 'number' END
               WHEN b.type_name = 'date' THEN 'date'
               WHEN b.type_name IN ('timestamp', 'timestamptz') THEN 'datetime'
               WHEN b.type_name = 'time' THEN 'time'
               WHEN b.type_name IN ('json', 'jsonb') THEN 'json'
               WHEN b.type_name IN ('text', 'varchar', 'bpchar', 'citext') THEN
                   CASE WHEN b.max_length > 255 OR b.name ~ '(^|_)(note|text|description|comment|body|content|remark|remarks|message|reason|summary|justification|explanation|question|details|answer)$' THEN 'longtext' ELSE 'text' END
               WHEN left(b.type_name, 1) = '_' THEN 'list'
               ELSE 'text' END AS kind,
           b.max_length::integer, b.num_scale::integer, b.ref_cascade
      FROM base b
     WHERE NOT immo_gen_is_hidden_column(b.name, b.type_name)
     ORDER BY b.ord
$$;

-- Spalten als jsonb-Objekt Name -> Beschreibung (für Prüfungen in der Laufzeit)
CREATE OR REPLACE FUNCTION immo_gen_colmap(p_table text) RETURNS jsonb LANGUAGE sql STABLE AS $$
    SELECT COALESCE(jsonb_object_agg(c.name, to_jsonb(c)), '{}'::jsonb) FROM immo_gen_columns(p_table) c
$$;

-- Bezeichnung des Datensatzes als SQL-Ausdruck (Alias p_alias); p_depth begrenzt die Zusammensetzung über Verweise.
-- Reihenfolge: Kennung (Nummer) und Name; fehlt beides (oder nur eine schwache Bezeichnung wie label), zusätzlich bis zu zwei
-- Verweise auf Datensätze, ein Katalogname und das erste Datum; zuletzt #Schlüssel.
CREATE OR REPLACE FUNCTION immo_gen_label_expr(p_table text, p_alias text, p_depth integer DEFAULT 1) RETURNS text LANGUAGE plpgsql STABLE AS $$
DECLARE
    v_oid   oid := to_regclass(format('public.%I', p_table));
    v_cols  text[];
    v_pk    text[] := immo_gen_pk_columns(p_table);
    v_lc    text;
    v_num   text;
    v_nam   text;
    v_parts text[] := ARRAY[]::text[];
    v_fallback text;
    r       record;
    v_rec   integer := 0;
    v_cat   integer := 0;
    v_date  text;
BEGIN
    IF v_oid IS NULL THEN RETURN quote_literal(''); END IF;
    SELECT array_agg(a.attname::text) INTO v_cols FROM pg_attribute a WHERE a.attrelid = v_oid AND a.attnum > 0 AND NOT a.attisdropped;
    IF cardinality(v_pk) = 1 THEN
        v_fallback := format('''#'' || %I.%I::text', p_alias, v_pk[1]);
    ELSIF cardinality(v_pk) > 1 THEN
        v_fallback := '''#'' || ' || (SELECT string_agg(format('%I.%I::text', p_alias, k), ' || ''/'' || ') FROM unnest(v_pk) k);
    ELSE
        v_fallback := '''''';
    END IF;
    IF p_table = 'parties_immo' THEN
        RETURN format('COALESCE(immo_party_name(%I.id), %s)', p_alias, v_fallback);
    END IF;
    IF p_table = 'obligations_immo' THEN
        RETURN format('COALESCE(concat_ws('' · '', (SELECT ot.name FROM obligation_types_immo ot WHERE ot.code = %1$I.obligation_type_code), immo_label_building(COALESCE(%1$I.building_id, (SELECT u.building_id FROM units_immo u WHERE u.id = %1$I.unit_id), (SELECT x.building_id FROM assets_immo x WHERE x.id = %1$I.asset_id)))), %2$s)', p_alias, v_fallback);
    END IF;
    IF p_table = 'settlements_immo' THEN
        RETURN format('COALESCE(immo_label_settlement(%I.id), %s)', p_alias, v_fallback);
    END IF;
    IF p_table = 'units_immo' THEN
        RETURN format('COALESCE(immo_short_unit(%I.id), %s)', p_alias, v_fallback);
    END IF;
    IF p_table = 'buildings_immo' THEN
        RETURN format('COALESCE(immo_short_building(%I.id), %s)', p_alias, v_fallback);
    END IF;
    IF p_table = 'contracts_immo' THEN
        -- Vertrag: Nummer, Mieter und die Wohnung im Kurznamen; der gespeicherte Titel (oft mit alten Kürzeln) nur, solange weder Mieter noch Wohnung feststehen
        RETURN format('COALESCE(NULLIF(concat_ws('' · '', NULLIF(%1$I.contract_no, ''''), COALESCE(NULLIF(concat_ws('' · '', (SELECT string_agg(DISTINCT immo_party_name(lp.party_id), '', '') FROM contract_parties_immo lp WHERE lp.contract_id = %1$I.id AND lp.role_type_code IN (''tenant'', ''co_tenant'', ''lessee'')), (SELECT string_agg(DISTINCT immo_short_unit(lo.unit_id), '', '') FROM contract_objects_immo lo WHERE lo.contract_id = %1$I.id AND lo.unit_id IS NOT NULL)), ''''), NULLIF(%1$I.title, ''''))), ''''), %2$s)', p_alias, v_fallback);
    END IF;
    SELECT c INTO v_num FROM unnest(ARRAY['contract_no', 'unit_no', 'serial_no', 'claim_no', 'file_no', 'file_ref', 'sheet_no', 'entry_no', 'invoice_no', 'number', 'reference']) c WHERE c = ANY(v_cols) LIMIT 1;
    SELECT e.label_column INTO v_lc FROM entity_types_immo e WHERE e.table_name = p_table AND e.label_column = ANY(v_cols) LIMIT 1;
    SELECT c INTO v_nam FROM unnest(ARRAY['name', 'title', 'label', 'short_name', 'code']) c WHERE c = ANY(v_cols) LIMIT 1;
    IF v_lc IS NOT NULL AND v_lc IS DISTINCT FROM v_num THEN v_nam := v_lc; END IF;
    IF v_num IS NOT NULL THEN v_parts := v_parts || format('NULLIF(%I.%I::text, '''')', p_alias, v_num); END IF;
    IF v_nam IS NOT NULL THEN v_parts := v_parts || format('NULLIF(%I.%I::text, '''')', p_alias, v_nam); END IF;
    IF (v_nam IS NULL OR v_nam = 'label') AND v_num IS NULL AND p_depth > 0 THEN
        FOR r IN SELECT c.name, c.fk_table, c.fk_column, c.ref_is_catalog FROM immo_gen_columns(p_table) c
                  WHERE c.fk_table IS NOT NULL AND c.fk_table <> p_table ORDER BY c.ord LOOP
            IF r.ref_is_catalog THEN
                IF v_cat = 0 AND EXISTS (SELECT 1 FROM pg_attribute a WHERE a.attrelid = to_regclass(format('public.%I', r.fk_table)) AND a.attname = 'name' AND NOT a.attisdropped) THEN
                    v_parts := v_parts || format('(SELECT NULLIF(%3$I.name::text, '''') FROM %1$I %3$I WHERE %3$I.code = %2$I.%4$I)', r.fk_table, p_alias, p_alias || 'c', r.name);
                    v_cat := v_cat + 1;
                END IF;
            ELSIF v_rec < 2 THEN
                v_parts := v_parts || format('(SELECT %1$s FROM %2$I %6$I WHERE %6$I.%3$I = %4$I.%5$I)', immo_gen_label_expr(r.fk_table, p_alias || 'r', p_depth - 1), r.fk_table, r.fk_column, p_alias, r.name, p_alias || 'r');
                v_rec := v_rec + 1;
            END IF;
        END LOOP;
        SELECT c INTO v_date FROM unnest(ARRAY['valid_from', 'due_on', 'reading_date', 'read_on', 'booked_at', 'created_at']) c WHERE c = ANY(v_cols) LIMIT 1;
        IF v_date IS NOT NULL AND cardinality(v_parts) > 0 THEN v_parts := v_parts || format('to_char(%I.%I, ''DD.MM.YYYY'')', p_alias, v_date); END IF;
    END IF;
    IF cardinality(v_parts) = 0 THEN RETURN v_fallback; END IF;
    RETURN format('COALESCE(NULLIF(concat_ws('' · '', %s), ''''), %s)', array_to_string(v_parts, ', '), v_fallback);
END
$$;

-- Elterntabelle einer reinen Kind-Tabelle: Pflichtverweis mit ON DELETE CASCADE auf eine Nicht-Katalog-Tabelle
CREATE OR REPLACE FUNCTION immo_gen_parent(p_table text) RETURNS jsonb LANGUAGE sql STABLE AS $$
    SELECT jsonb_build_object('entity', c.fk_table, 'column', c.name)
      FROM immo_gen_columns(p_table) c
     WHERE c.fk_table IS NOT NULL AND c.fk_table <> p_table AND c.not_null AND c.ref_cascade AND NOT c.ref_is_catalog
     ORDER BY c.ord LIMIT 1
$$;

-- C  Geltungsbereich -------------------------------------------------------------------------------------------------

-- Geltungsbereich polymorpher Bezüge: Tabellen mit entity_type (Textcode aus entity_types_immo) und entity_id. Je vorhandenem Entitätstyp ein
-- Zweig; Ziele ohne eigenen Bezug zu Eigentümer, Grundstück oder Haus sowie Ziele außerhalb der _immo-Tabellen sind nicht eingeschränkt,
-- Nur Entitätstypen, die in der Tabelle vorkommen, erhalten einen Zweig. NULL, wenn die Tabelle keine solchen Spalten hat oder keine Zeile existiert.
CREATE OR REPLACE FUNCTION immo_gen_poly_scope_expr(p_table text, p_alias text) RETURNS text LANGUAGE plpgsql STABLE AS $$
DECLARE
    v_oid   oid := to_regclass(format('public.%I', p_table));
    v_tcol  text;
    v_icol  text;
    r       record;
    v_sub   text;
    v_parts text[] := ARRAY[]::text[];
    v_n     integer := 0;
    v_a     text;
BEGIN
    IF v_oid IS NULL THEN RETURN NULL; END IF;
    SELECT a.attname::text INTO v_tcol FROM pg_attribute a
     WHERE a.attrelid = v_oid AND a.attname = 'entity_type' AND NOT a.attisdropped AND a.atttypid = 'text'::regtype;
    SELECT a.attname::text INTO v_icol FROM pg_attribute a
     WHERE a.attrelid = v_oid AND a.attname = 'entity_id' AND NOT a.attisdropped AND a.atttypid IN ('bigint'::regtype, 'integer'::regtype);
    IF v_tcol IS NULL OR v_icol IS NULL THEN RETURN NULL; END IF;
    FOR r IN EXECUTE format('SELECT DISTINCT x.%I AS code FROM %I x ORDER BY 1', v_tcol, p_table) LOOP
        v_n := v_n + 1;
        EXIT WHEN v_n > 60;
        SELECT e.table_name INTO v_sub FROM entity_types_immo e WHERE e.code = r.code AND COALESCE(e.pk_column, 'id') = 'id' AND e.table_name LIKE '%\_immo';
        CONTINUE WHEN v_sub IS NULL OR v_sub = p_table;
        v_a := p_alias || 'p' || v_n::text;
        v_sub := immo_gen_scope_expr(v_sub, v_a, 2, ARRAY[p_table]);
        CONTINUE WHEN v_sub IS NULL;
        v_parts := v_parts || format('WHEN %L THEN EXISTS (SELECT 1 FROM %I %I WHERE %I.id = %I.%I AND %s)',
                                     r.code, (SELECT e.table_name FROM entity_types_immo e WHERE e.code = r.code), v_a, v_a, p_alias, v_icol, v_sub);
    END LOOP;
    IF cardinality(v_parts) = 0 THEN RETURN NULL; END IF;
    -- Typen, die zwar vorkommen, aber keinen Bezug haben, bleiben sichtbar: nur die oben aufgeführten Typen werden geprüft
    RETURN format('(CASE %I.%I %s ELSE true END)', p_alias, v_tcol, array_to_string(v_parts, ' '));
END
$$;

-- Sichtbare Eigentümer, Häuser und Grundstücke des Mitarbeiters für eine Aktion; {"all": true} = uneingeschränkt
CREATE OR REPLACE FUNCTION immo_gen_user_scope(p_action text, p_employee integer DEFAULT NULL) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
DECLARE
    v_emp integer := COALESCE(p_employee, immo_current_employee());
    v_all boolean;
    v_own integer[];
    v_bld integer[];
    v_plt integer[];
    v_bld2 integer[];
    v_plt2 integer[];
BEGIN
    IF v_emp IS NULL OR immo_rights_open() OR (p_action IN ('roles.manage', 'settings.manage') AND NOT immo_has_global_admin()) THEN
        RETURN jsonb_build_object('all', true, 'owners', '[]'::jsonb, 'buildings', '[]'::jsonb, 'plots', '[]'::jsonb);
    END IF;
    WITH s AS (
        SELECT s.owner_id, s.plot_id, s.building_id
          FROM user_scopes_immo s
          JOIN module_roles_immo r ON r.code = s.role_code AND r.active AND NOT r.is_portal
          JOIN role_permissions_immo rp ON rp.role_code = s.role_code AND rp.action_code = p_action
         WHERE s.employee_id = v_emp AND s.valid_from <= CURRENT_DATE AND (s.valid_to IS NULL OR s.valid_to >= CURRENT_DATE))
    SELECT COALESCE(bool_or(s.owner_id IS NULL AND s.plot_id IS NULL AND s.building_id IS NULL), false),
           COALESCE(array_agg(DISTINCT s.owner_id) FILTER (WHERE s.owner_id IS NOT NULL), ARRAY[]::integer[]),
           COALESCE(array_agg(DISTINCT s.building_id) FILTER (WHERE s.building_id IS NOT NULL), ARRAY[]::integer[]),
           COALESCE(array_agg(DISTINCT s.plot_id) FILTER (WHERE s.plot_id IS NOT NULL), ARRAY[]::integer[])
      INTO v_all, v_own, v_bld, v_plt FROM s;
    IF v_all THEN
        RETURN jsonb_build_object('all', true, 'owners', '[]'::jsonb, 'buildings', '[]'::jsonb, 'plots', '[]'::jsonb);
    END IF;
    -- Häuser: eigene, über Grundstücke und über Eigentümer; Grundstücke: eigene, im Eigentum der Eigentümer und unter den Häusern
    SELECT COALESCE(array_agg(DISTINCT b), ARRAY[]::integer[]) INTO v_bld2 FROM (
        SELECT unnest(v_bld) AS b
        UNION SELECT pb.building_id FROM plot_buildings_immo pb WHERE pb.plot_id = ANY(v_plt) AND pb.valid_from <= CURRENT_DATE AND (pb.valid_to IS NULL OR pb.valid_to >= CURRENT_DATE)
        UNION SELECT bo.building_id FROM building_owners_immo bo WHERE bo.owner_id = ANY(v_own) AND bo.valid_from <= CURRENT_DATE AND (bo.valid_to IS NULL OR bo.valid_to >= CURRENT_DATE)) x;
    SELECT COALESCE(array_agg(DISTINCT p), ARRAY[]::integer[]) INTO v_plt2 FROM (
        SELECT unnest(v_plt) AS p
        UNION SELECT o.plot_id FROM ownerships_immo o WHERE o.holder_owner_id = ANY(v_own) AND o.plot_id IS NOT NULL AND o.valid_from <= CURRENT_DATE AND (o.valid_to IS NULL OR o.valid_to >= CURRENT_DATE)
        UNION SELECT pb.plot_id FROM plot_buildings_immo pb WHERE pb.building_id = ANY(v_bld2) AND pb.valid_from <= CURRENT_DATE AND (pb.valid_to IS NULL OR pb.valid_to >= CURRENT_DATE)) x;
    RETURN jsonb_build_object('all', false, 'owners', to_jsonb(v_own), 'buildings', to_jsonb(v_bld2), 'plots', to_jsonb(v_plt2));
END
$$;

-- SQL-Ausdruck "Zeile ist im Geltungsbereich" (Platzhalter $1 = Eigentümer, $2 = Häuser, $3 = Grundstücke als integer[]);
-- NULL, wenn die Tabelle keinen Bezug zu Eigentümer, Grundstück oder Haus hat (dann gilt nur das Recht an sich).
-- Maßgeblich sind die Fremdschlüssel auf owners/buildings/plots (alle vorhandenen Bezüge müssen passen, mindestens einer gesetzt sein),
-- dazu Einheit und Vertrag; ohne eigene Bezüge der erste Fremdschlüssel auf eine Tabelle mit Bezug (Tiefe höchstens drei).
CREATE OR REPLACE FUNCTION immo_gen_scope_expr(p_table text, p_alias text, p_depth integer DEFAULT 3, p_seen text[] DEFAULT ARRAY[]::text[]) RETURNS text LANGUAGE plpgsql STABLE AS $$
DECLARE
    v_oid   oid := to_regclass(format('public.%I', p_table));
    r       record;
    v_conds text[] := ARRAY[]::text[];
    v_nn    text[] := ARRAY[]::text[];
    v_sub   text;
    v_ref   text;
    v_a     text := p_alias || 'x' || p_depth::text;
    v_has_nn boolean := false;
    v_chain text;
    v_anchor text;
    v_res   text;
    v_poly  text;
BEGIN
    IF v_oid IS NULL OR p_depth < 0 OR p_table = ANY(p_seen) OR immo_gen_is_catalog(p_table) THEN RETURN NULL; END IF;
    IF p_table = 'owners_immo' THEN RETURN format('%I.id = ANY($1)', p_alias); END IF;
    IF p_table = 'buildings_immo' THEN RETURN format('%I.id = ANY($2)', p_alias); END IF;
    IF p_table = 'plots_immo' THEN RETURN format('%I.id = ANY($3)', p_alias); END IF;
    IF p_table = 'contracts_immo' THEN
        RETURN format('(%1$I.owner_id = ANY($1) OR EXISTS (SELECT 1 FROM contract_objects_immo %2$I WHERE %2$I.contract_id = %1$I.id AND (%2$I.building_id = ANY($2) OR %2$I.unit_id IN (SELECT u.id FROM units_immo u WHERE u.building_id = ANY($2)))))', p_alias, v_a);
    END IF;
    IF p_table = 'parties_immo' THEN
        RETURN format('((NOT EXISTS (SELECT 1 FROM contract_parties_immo cp WHERE cp.party_id = %1$I.id) AND NOT EXISTS (SELECT 1 FROM owners_immo o WHERE o.party_id = %1$I.id))'
                      ' OR EXISTS (SELECT 1 FROM owners_immo o WHERE o.party_id = %1$I.id AND o.id = ANY($1))'
                      ' OR EXISTS (SELECT 1 FROM contract_parties_immo cp JOIN contracts_immo %2$I ON %2$I.id = cp.contract_id WHERE cp.party_id = %1$I.id AND %3$s))',
                      p_alias, v_a, immo_gen_scope_expr('contracts_immo', v_a, p_depth - 1, p_seen || p_table));
    END IF;
    FOR r IN
        SELECT a.attname::text AS col, a.attnum, a.attnotnull AS nn,
               (SELECT c2.relname::text FROM pg_constraint k JOIN pg_class c2 ON c2.oid = k.confrelid
                 WHERE k.conrelid = v_oid AND k.contype = 'f' AND k.conkey = ARRAY[a.attnum]::int2[] LIMIT 1) AS ref,
               (SELECT a2.attname::text FROM pg_constraint k JOIN pg_attribute a2 ON a2.attrelid = k.confrelid AND a2.attnum = k.confkey[1]
                 WHERE k.conrelid = v_oid AND k.contype = 'f' AND k.conkey = ARRAY[a.attnum]::int2[] LIMIT 1) AS refcol
          FROM pg_attribute a WHERE a.attrelid = v_oid AND a.attnum > 0 AND NOT a.attisdropped ORDER BY a.attnum
    LOOP
        v_ref := COALESCE(r.ref, CASE r.col WHEN 'owner_id' THEN 'owners_immo' WHEN 'building_id' THEN 'buildings_immo' WHEN 'plot_id' THEN 'plots_immo'
                                            WHEN 'unit_id' THEN 'units_immo' WHEN 'contract_id' THEN 'contracts_immo' END);
        IF v_ref IS NULL OR v_ref = p_table THEN CONTINUE; END IF;
        IF v_ref = 'owners_immo' AND COALESCE(r.refcol, 'id') = 'id' THEN
            v_conds := v_conds || format('(%1$I.%2$I IS NULL OR %1$I.%2$I = ANY($1))', p_alias, r.col); v_nn := v_nn || format('%I.%I IS NOT NULL', p_alias, r.col); v_has_nn := v_has_nn OR r.nn;
        ELSIF v_ref = 'buildings_immo' AND COALESCE(r.refcol, 'id') = 'id' THEN
            v_conds := v_conds || format('(%1$I.%2$I IS NULL OR %1$I.%2$I = ANY($2))', p_alias, r.col); v_nn := v_nn || format('%I.%I IS NOT NULL', p_alias, r.col); v_has_nn := v_has_nn OR r.nn;
        ELSIF v_ref = 'plots_immo' AND COALESCE(r.refcol, 'id') = 'id' THEN
            v_conds := v_conds || format('(%1$I.%2$I IS NULL OR %1$I.%2$I = ANY($3))', p_alias, r.col); v_nn := v_nn || format('%I.%I IS NOT NULL', p_alias, r.col); v_has_nn := v_has_nn OR r.nn;
        ELSIF v_ref IN ('units_immo', 'contracts_immo') AND COALESCE(r.refcol, 'id') = 'id' AND p_depth > 0 THEN
            v_sub := immo_gen_scope_expr(v_ref, v_a, p_depth - 1, p_seen || p_table);
            IF v_sub IS NOT NULL THEN
                v_conds := v_conds || format('(%1$I.%2$I IS NULL OR EXISTS (SELECT 1 FROM %3$I %4$I WHERE %4$I.id = %1$I.%2$I AND %5$s))', p_alias, r.col, v_ref, v_a, v_sub);
                v_nn := v_nn || format('%I.%I IS NOT NULL', p_alias, r.col); v_has_nn := v_has_nn OR r.nn;
            END IF;
        END IF;
    END LOOP;
    IF (cardinality(v_conds) = 0 OR NOT v_has_nn) AND p_depth > 0 THEN
        FOR r IN
            SELECT a.attname::text AS col, c2.relname::text AS ref, a2.attname::text AS refcol
              FROM pg_attribute a
              JOIN pg_constraint k ON k.conrelid = v_oid AND k.contype = 'f' AND k.conkey = ARRAY[a.attnum]::int2[]
              JOIN pg_class c2 ON c2.oid = k.confrelid AND c2.relnamespace = 'public'::regnamespace AND c2.relname LIKE '%\_immo'
              JOIN pg_attribute a2 ON a2.attrelid = k.confrelid AND a2.attnum = k.confkey[1]
             WHERE a.attrelid = v_oid AND a.attnum > 0 AND NOT a.attisdropped AND c2.relname <> p_table
             ORDER BY a.attnotnull DESC, a.attnum
        LOOP
            v_sub := immo_gen_scope_expr(r.ref, v_a, p_depth - 1, p_seen || p_table);
            IF v_sub IS NOT NULL THEN
                v_chain := format('(EXISTS (SELECT 1 FROM %1$I %2$I WHERE %2$I.%4$I = %5$I.%6$I AND %3$s))', r.ref, v_a, v_sub, r.refcol, p_alias, r.col);
                EXIT;
            END IF;
        END LOOP;
    END IF;
    IF cardinality(v_conds) > 0 THEN
        v_anchor := '(' || array_to_string(v_conds, ' AND ') || ' AND (' || array_to_string(v_nn, ' OR ') || '))';
        IF v_chain IS NULL OR v_has_nn THEN
            v_res := v_anchor;
        ELSE
            -- alle Bezüge optional: sind alle leer, entscheidet der Weg über den Eltern-Datensatz
            v_res := '(' || v_anchor || ' OR (NOT (' || array_to_string(v_nn, ' OR ') || ') AND ' || v_chain || '))';
        END IF;
    ELSE
        v_res := v_chain;
    END IF;
    -- polymorphe Bezüge (entity_type + entity_id, z. B. Notizen): zusätzlich muss das Ziel im Geltungsbereich liegen
    IF cardinality(p_seen) = 0 THEN
        v_poly := immo_gen_poly_scope_expr(p_table, p_alias);
        IF v_poly IS NOT NULL THEN
            v_res := CASE WHEN v_res IS NULL THEN v_poly ELSE '(' || v_res || ' AND ' || v_poly || ')' END;
        END IF;
    END IF;
    RETURN v_res;
END
$$;

-- Zeilenbedingung für Lesen und Schreiben: feste Sperren (immer, auch ohne Einschränkung) und, bei eingeschränktem Bereich, der Geltungsbereich;
-- NULL = keine Einschränkung. Feste Sperre: geheime Einstellungen (setting_definitions_immo.is_secret) sind nie über die generische Schicht sichtbar.
CREATE OR REPLACE FUNCTION immo_gen_row_expr(p_table text, p_alias text, p_scope jsonb) RETURNS text LANGUAGE plpgsql STABLE AS $$
DECLARE
    v_parts text[] := ARRAY[]::text[];
    v_scope text;
BEGIN
    IF p_table = 'settings_immo' THEN
        v_parts := v_parts || format('NOT EXISTS (SELECT 1 FROM setting_definitions_immo sd WHERE sd.code = %I.setting_code AND sd.is_secret)', p_alias);
    END IF;
    IF NOT COALESCE((p_scope ->> 'all')::boolean, false) THEN
        v_scope := immo_gen_scope_expr(p_table, p_alias);
        IF v_scope IS NOT NULL THEN v_parts := v_parts || v_scope; END IF;
    END IF;
    IF cardinality(v_parts) = 0 THEN RETURN NULL; END IF;
    RETURN '(' || array_to_string(v_parts, ' AND ') || ')';
END
$$;

-- Schlüsselbedingung "t.pk = Wert" aus dem Schlüssel des Aufrufers (Zahl, Text oder Objekt bei zusammengesetztem Schlüssel);
-- jeder Wert wird gegen den Spaltentyp geprüft (sonst IMMO_PARAM mit Feld id)
CREATE OR REPLACE FUNCTION immo_gen_key_pred(p_table text, p_alias text, p_key jsonb) RETURNS text LANGUAGE plpgsql STABLE AS $$
DECLARE
    v_pk   text[] := immo_gen_pk_columns(p_table);
    v_col  text;
    v_val  jsonb;
    v_type text;
    v_parts text[] := ARRAY[]::text[];
BEGIN
    IF cardinality(v_pk) = 0 THEN
        PERFORM immo_raise('param', 'Dieser Datensatz hat keinen Schlüssel', jsonb_build_object('field', 'id'));
    END IF;
    IF p_key IS NULL OR jsonb_typeof(p_key) = 'null' THEN
        PERFORM immo_raise('param', 'Der Schlüssel fehlt', jsonb_build_object('field', 'id'));
    END IF;
    FOREACH v_col IN ARRAY v_pk LOOP
        IF cardinality(v_pk) = 1 AND jsonb_typeof(p_key) IN ('string', 'number') THEN
            v_val := p_key;
        ELSIF jsonb_typeof(p_key) = 'object' THEN
            v_val := p_key -> v_col;
        ELSE
            PERFORM immo_raise('param', 'Der Schlüssel hat die falsche Form', jsonb_build_object('field', 'id'));
        END IF;
        IF v_val IS NULL OR jsonb_typeof(v_val) NOT IN ('string', 'number') THEN
            PERFORM immo_raise('param', 'Der Schlüssel ist ungültig', jsonb_build_object('field', 'id'));
        END IF;
        SELECT format_type(a.atttypid, a.atttypmod) INTO v_type FROM pg_attribute a WHERE a.attrelid = to_regclass(format('public.%I', p_table)) AND a.attname = v_col;
        BEGIN
            EXECUTE format('SELECT %L::%s', v_val #>> '{}', v_type);
        EXCEPTION WHEN OTHERS THEN
            PERFORM immo_raise('param', 'Der Schlüssel ist ungültig', jsonb_build_object('field', 'id'));
        END;
        v_parts := v_parts || format('%I.%I = %L::%s', p_alias, v_col, v_val #>> '{}', v_type);
    END LOOP;
    RETURN array_to_string(v_parts, ' AND ');
END
$$;

-- Schlüssel einer Zeile (jsonb der Zeile) als Schlüsselwert: Skalar oder Objekt
CREATE OR REPLACE FUNCTION immo_gen_row_key(p_table text, p_row jsonb) RETURNS jsonb LANGUAGE sql STABLE AS $$
    SELECT CASE WHEN cardinality(pk.cols) = 0 THEN NULL
                WHEN cardinality(pk.cols) = 1 THEN p_row -> pk.cols[1]
                ELSE (SELECT jsonb_object_agg(k, p_row -> k) FROM unnest(pk.cols) k) END
      FROM (SELECT immo_gen_pk_columns(p_table) AS cols) pk
$$;

-- Rechte je Tabelle: Aktion verlangen (irgendein Geltungsbereich genügt); Katalog-Schreibzugriff braucht einen uneingeschränkten Bereich.
-- p_op: read, create, update, delete. Liefert den Geltungsbereich der Aktion.
CREATE OR REPLACE FUNCTION immo_gen_require(p_info jsonb, p_op text) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
DECLARE
    v_emp    integer := immo_require_user();
    v_action text := CASE p_op WHEN 'read' THEN p_info ->> 'read' WHEN 'delete' THEN p_info ->> 'delete' ELSE p_info ->> 'write' END;
    v_scope  jsonb;
BEGIN
    IF p_op <> 'read' AND (p_info ->> 'readonly')::boolean THEN
        PERFORM immo_raise('readonly', 'Diese Daten werden nur über ihre eigenen Funktionen geändert', jsonb_build_object('entity', p_info ->> 'table'));
    END IF;
    IF NOT immo_user_can(v_emp, v_action) THEN
        PERFORM immo_raise('forbidden', 'Keine Berechtigung für diese Aktion', jsonb_build_object('action', v_action, 'employee_id', v_emp));
    END IF;
    v_scope := immo_gen_user_scope(v_action, v_emp);
    IF p_op <> 'read' AND (p_info ->> 'catalog')::boolean AND NOT (v_scope ->> 'all')::boolean THEN
        PERFORM immo_raise('forbidden', 'Kataloge pflegt nur ein Benutzer ohne Einschränkung auf Objekte', jsonb_build_object('action', v_action, 'employee_id', v_emp));
    END IF;
    IF p_op = 'read' AND immo_blank(NULL) THEN NULL; END IF;
    RETURN v_scope;
END
$$;

-- D  Werte prüfen, Zeilen aufbereiten ----------------------------------------------------------------------------------

-- Form eines Datums-, Zeitpunkt- oder Zeitwerts: nur ISO 8601 (unabhängig von der Datumsdarstellung der Sitzung)
CREATE OR REPLACE FUNCTION immo_gen_shape_ok(p_kind text, p_text text) RETURNS boolean LANGUAGE sql IMMUTABLE AS $$
    SELECT CASE p_kind
        WHEN 'date' THEN p_text ~ '^[0-9]{4}-[0-9]{2}-[0-9]{2}$'
        WHEN 'datetime' THEN p_text ~ '^[0-9]{4}-[0-9]{2}-[0-9]{2}([T ][0-9]{2}:[0-9]{2}(:[0-9]{2}(\.[0-9]{1,6})?)?(Z|[+-][0-9]{2}(:?[0-9]{2})?)?)?$'
        WHEN 'time' THEN p_text ~ '^[0-9]{2}:[0-9]{2}(:[0-9]{2}(\.[0-9]{1,6})?)?$'
        ELSE true END
$$;

-- Prüft und normalisiert die Eingabewerte eines Formulars gegen die Spalten der Tabelle.
-- p_op: insert oder update; p_old: bisherige Zeile (jsonb) bei update; p_system_row: Systemzeile (nur wenige Felder änderbar).
-- Ergebnis: Objekt Spalte -> typgerechter Wert. Fehler als IMMO_PARAM / IMMO_REQUIRED / IMMO_READONLY / IMMO_SYSTEM_ROW mit params.field und params.fields.
CREATE OR REPLACE FUNCTION immo_gen_prepare_values(p_table text, p_values jsonb, p_op text, p_old jsonb DEFAULT NULL, p_system_row boolean DEFAULT false) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
DECLARE
    v_cols   jsonb := immo_gen_colmap(p_table);
    v_out    jsonb := '{}'::jsonb;
    v_err    jsonb := '{}'::jsonb;
    v_code   text;
    v_field  text;
    k        text;
    v        jsonb;
    c        jsonb;
    v_norm   jsonb;
    v_kind   text;
    v_typ    text;
    v_num    numeric;
    v_sys    text[] := ARRAY['active', 'sort', 'note', 'extra'];

BEGIN
    IF p_values IS NULL OR jsonb_typeof(p_values) <> 'object' THEN
        PERFORM immo_raise('param', 'Die Werte müssen ein Objekt sein', jsonb_build_object('field', 'values'));
    END IF;
    FOR k, v IN SELECT * FROM jsonb_each(p_values) LOOP
        c := v_cols -> k;
        IF c IS NULL THEN
            v_err := v_err || jsonb_build_object(k, 'param'); v_code := COALESCE(v_code, 'param'); v_field := COALESCE(v_field, k);
            CONTINUE;
        END IF;
        v_kind := c ->> 'kind';
        v_typ := jsonb_typeof(v);
        -- Systempflegte Spalten und der Schlüssel bei Änderung: unveränderte Rückgabe aus dem Formular ist erlaubt, Änderung nicht
        IF (c ->> 'readonly')::boolean OR (p_op = 'update' AND (c ->> 'is_pk')::boolean) THEN
            IF (p_op = 'update' AND p_old IS NOT NULL AND (p_old ->> k) IS NOT DISTINCT FROM (v #>> '{}'))
               OR (p_op = 'insert' AND (v_typ = 'null' OR (c ->> 'name') IN ('is_system', 'is_demo') AND (v #>> '{}') = 'false')) THEN
                CONTINUE;
            END IF;
            v_err := v_err || jsonb_build_object(k, 'readonly'); v_code := COALESCE(v_code, 'readonly'); v_field := COALESCE(v_field, k);
            CONTINUE;
        END IF;
        IF p_system_row AND k <> ALL (v_sys) THEN
            IF p_old IS NOT NULL AND (p_old ->> k) IS NOT DISTINCT FROM (v #>> '{}') THEN CONTINUE; END IF;
            v_err := v_err || jsonb_build_object(k, 'system_row'); v_code := COALESCE(v_code, 'system_row'); v_field := COALESCE(v_field, k);
            CONTINUE;
        END IF;
        -- maskierte Werte (aus der Anzeige zurückgeschickt) bedeuten "unverändert"
        IF (c ->> 'sensitive')::boolean AND v_typ = 'string' AND (v #>> '{}') LIKE '%*%' THEN
            IF p_op = 'update' THEN CONTINUE; END IF;
            v_err := v_err || jsonb_build_object(k, 'param'); v_code := COALESCE(v_code, 'param'); v_field := COALESCE(v_field, k);
            CONTINUE;
        END IF;
        -- Form des JSON-Werts je Feldart
        IF v_typ <> 'null' AND NOT (
               CASE WHEN v_kind IN ('integer', 'number', 'money', 'percent') THEN v_typ IN ('number', 'string')
                    WHEN v_kind = 'boolean' THEN v_typ IN ('boolean', 'string')
                    WHEN v_kind IN ('date', 'datetime', 'time') THEN v_typ = 'string'
                    WHEN v_kind IN ('text', 'longtext', 'choice', 'reference') THEN v_typ IN ('string', 'number')
                    WHEN v_kind = 'list' THEN v_typ = 'array'
                    ELSE true END) THEN
            v_err := v_err || jsonb_build_object(k, 'param'); v_code := COALESCE(v_code, 'param'); v_field := COALESCE(v_field, k);
            CONTINUE;
        END IF;
        IF v_typ = 'string' AND v_kind IN ('date', 'datetime', 'time') AND btrim(v #>> '{}') <> '' AND NOT immo_gen_shape_ok(v_kind, btrim(v #>> '{}')) THEN
            v_err := v_err || jsonb_build_object(k, 'param'); v_code := COALESCE(v_code, 'param'); v_field := COALESCE(v_field, k);
            CONTINUE;
        END IF;
        IF v_typ = 'string' AND btrim(v #>> '{}') = '' AND (v_kind NOT IN ('text', 'longtext', 'json') OR NOT (c ->> 'not_null')::boolean) THEN
            v := 'null'::jsonb; v_typ := 'null';
        END IF;
        IF v_typ <> 'null' AND v_kind = 'integer' THEN
            BEGIN
                v_num := (v #>> '{}')::numeric;
                IF v_num <> trunc(v_num) THEN RAISE EXCEPTION 'no integer'; END IF;
                v := to_jsonb(trunc(v_num));
            EXCEPTION WHEN OTHERS THEN
                v_err := v_err || jsonb_build_object(k, 'param'); v_code := COALESCE(v_code, 'param'); v_field := COALESCE(v_field, k);
                CONTINUE;
            END;
        END IF;
        -- Probeumwandlung in den Spaltentyp (fängt Typ-, Längen- und Bereichsfehler mit Feldbezug)
        BEGIN
            EXECUTE format('SELECT to_jsonb((jsonb_populate_record(NULL::%I, jsonb_build_object($1::text, $2::jsonb))).%I)', p_table, k) INTO v_norm USING k, v;
        EXCEPTION WHEN OTHERS THEN
            v_err := v_err || jsonb_build_object(k, 'param'); v_code := COALESCE(v_code, 'param'); v_field := COALESCE(v_field, k);
            CONTINUE;
        END;
        IF v_norm IS NULL OR jsonb_typeof(v_norm) = 'null' THEN
            IF (c ->> 'not_null')::boolean THEN
                IF p_op = 'insert' AND (c ->> 'has_default')::boolean THEN CONTINUE; END IF;
                v_err := v_err || jsonb_build_object(k, 'required'); v_code := COALESCE(v_code, 'required'); v_field := COALESCE(v_field, k);
                CONTINUE;
            END IF;
            v_norm := 'null'::jsonb;
        END IF;
        v_out := v_out || jsonb_build_object(k, v_norm);
    END LOOP;
    IF p_op = 'insert' THEN
        FOR k, c IN SELECT * FROM jsonb_each(v_cols) LOOP
            IF (c ->> 'not_null')::boolean AND NOT (c ->> 'has_default')::boolean AND NOT (c ->> 'readonly')::boolean AND NOT (c ->> 'is_generated')::boolean
               AND NOT jsonb_exists(v_out, k) AND NOT jsonb_exists(v_err, k) THEN
                IF k = 'valid_from' AND c ->> 'kind' = 'date' THEN
                    v_out := v_out || jsonb_build_object(k, CURRENT_DATE);
                ELSE
                    v_err := v_err || jsonb_build_object(k, 'required'); v_code := COALESCE(v_code, 'required'); v_field := COALESCE(v_field, k);
                END IF;
            END IF;
        END LOOP;
    END IF;
    IF v_code IS NOT NULL THEN
        PERFORM immo_raise(v_code, CASE v_code WHEN 'required' THEN 'Pflichtfeld nicht ausgefüllt: ' WHEN 'readonly' THEN 'Dieses Feld ist schreibgeschützt: '
                                               WHEN 'system_row' THEN 'Systemzeile: dieses Feld ist nicht änderbar: ' ELSE 'Ungültiger Wert oder unbekanntes Feld: ' END || v_field,
                           jsonb_build_object('field', v_field, 'fields', (SELECT jsonb_object_agg(e.key, 'IMMO_' || upper(e.value #>> '{}')) FROM jsonb_each(v_err) e)));
    END IF;
    RETURN v_out;
END
$$;

-- Zeile für die Ausgabe: verborgene Spalten entfernt, vertrauliche Spalten maskiert (ohne Recht party.read_sensitive)
CREATE OR REPLACE FUNCTION immo_gen_public_row(p_table text, p_row jsonb, p_can_sensitive boolean) RETURNS jsonb LANGUAGE sql STABLE AS $$
    SELECT COALESCE(jsonb_object_agg(c.name, CASE WHEN c.sensitive AND NOT p_can_sensitive AND jsonb_typeof(p_row -> c.name) = 'string' THEN to_jsonb(immo_gen_mask(p_row ->> c.name)) ELSE p_row -> c.name END), '{}'::jsonb)
      FROM immo_gen_columns(p_table) c WHERE jsonb_exists(p_row, c.name)
$$;

-- Darf der Benutzer vertrauliche Personendaten (IBAN, Steuernummer, Geburtsdatum) lesen?
CREATE OR REPLACE FUNCTION immo_gen_can_sensitive() RETURNS boolean LANGUAGE sql STABLE AS $$
    SELECT immo_user_can(immo_current_employee(), 'party.read_sensitive')
$$;

-- Anzeige-Texte der Verweis- und Katalogspalten einer Zeile
CREATE OR REPLACE FUNCTION immo_gen_labels(p_table text, p_row jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
DECLARE
    r      record;
    v_out  jsonb := '{}'::jsonb;
    v_lab  text;
    v_type text;
BEGIN
    FOR r IN SELECT c.name, c.fk_table, c.fk_column, c.ref_is_catalog FROM immo_gen_columns(p_table) c
              WHERE c.fk_table IS NOT NULL AND p_row -> c.name IS NOT NULL AND jsonb_typeof(p_row -> c.name) <> 'null' LOOP
        SELECT format_type(a.atttypid, a.atttypmod) INTO v_type FROM pg_attribute a WHERE a.attrelid = to_regclass(format('public.%I', r.fk_table)) AND a.attname = r.fk_column;
        EXECUTE format('SELECT %s FROM %I r WHERE r.%I = %L::%s', immo_gen_label_expr(r.fk_table, 'r', 1), r.fk_table, r.fk_column, p_row ->> r.name, v_type) INTO v_lab;
        IF v_lab IS NOT NULL THEN v_out := v_out || jsonb_build_object(r.name, v_lab); END IF;
    END LOOP;
    -- Verweise auf Tabellen des ERP-Kerns
    FOR r IN SELECT a.attname::text AS name, c2.relname::text AS tbl FROM pg_constraint k JOIN pg_attribute a ON a.attrelid = k.conrelid AND a.attnum = k.conkey[1]
               JOIN pg_class c2 ON c2.oid = k.confrelid AND c2.relnamespace = 'public'::regnamespace
              WHERE k.contype = 'f' AND k.conrelid = to_regclass(format('public.%I', p_table)) AND cardinality(k.conkey) = 1
                AND c2.relname IN (SELECT x.tbl FROM immo_gen_external_tables() x)
                AND jsonb_typeof(p_row -> a.attname::text) = 'number' LOOP
        v_lab := immo_gen_external_label(r.tbl, (p_row ->> r.name)::bigint);
        IF v_lab IS NOT NULL THEN v_out := v_out || jsonb_build_object(r.name, v_lab); END IF;
    END LOOP;
    -- Verweis auf eine beliebige Sache (Spaltenpaar …entity_type und …entity_id): Kurzname der Wohnung, des Hauses oder "Wohnung · Mieter" des Vertrags
    IF to_regprocedure('immo_short_entity(text,bigint)') IS NOT NULL THEN
        FOR r IN SELECT k.key AS name, left(k.key, length(k.key) - 2) || 'type' AS tname FROM jsonb_each(p_row) k
                  WHERE k.key ~ '(^|_)entity_id$' AND jsonb_typeof(k.value) = 'number' LOOP
            IF jsonb_typeof(p_row -> r.tname) = 'string' THEN
                v_lab := immo_short_entity(p_row ->> r.tname, (p_row ->> r.name)::bigint);
                IF v_lab IS NOT NULL THEN v_out := v_out || jsonb_build_object(r.name, v_lab); END IF;
            END IF;
        END LOOP;
    END IF;
    RETURN v_out;
END
$$;

-- Tabellen, die mit einem Fremdschlüssel auf diese Tabelle zeigen (Kind-Tabellen / Verwendung)
CREATE OR REPLACE FUNCTION immo_gen_referrers(p_table text) RETURNS TABLE (child text, col text, refcol text, cascade boolean, required boolean) LANGUAGE sql STABLE AS $$
    SELECT c.relname::text, a.attname::text, a2.attname::text, (k.confdeltype = 'c'), a.attnotnull
      FROM pg_constraint k
      JOIN pg_class c ON c.oid = k.conrelid AND c.relnamespace = 'public'::regnamespace AND c.relname LIKE '%\_immo' AND c.relkind IN ('r', 'p')
      JOIN pg_attribute a ON a.attrelid = k.conrelid AND a.attnum = k.conkey[1]
      JOIN pg_attribute a2 ON a2.attrelid = k.confrelid AND a2.attnum = k.confkey[1]
     WHERE k.contype = 'f' AND k.confrelid = to_regclass(format('public.%I', p_table)) AND cardinality(k.conkey) = 1
       AND c.relname <> ALL (immo_gen_hidden_tables())
     ORDER BY c.relname, a.attname
$$;

-- Kurzname einer Tabelle (aus dem Tabellenkommentar: Text nach "Immo ...:" bis zum ersten Trennzeichen)
CREATE OR REPLACE FUNCTION immo_gen_table_name(p_table text) RETURNS text LANGUAGE sql STABLE AS $$
    SELECT COALESCE(
        (SELECT e.name FROM entity_types_immo e WHERE e.table_name = p_table AND COALESCE(e.pk_column, 'id') = 'id' ORDER BY e.sort LIMIT 1),
        NULLIF(left(btrim(regexp_replace(regexp_replace(COALESCE(obj_description(to_regclass(format('public.%I', p_table)), 'pg_class'), ''), '^Immo[^:]*:\s*', ''), '\s*([;(]|\. |, ).*$', '')), 80), ''),
        replace(regexp_replace(p_table, '_immo$', ''), '_', ' '))
$$;

-- Zähler der polymorphen Anhänge (Dokumente, Notizen, Fristen, Mitteilungen, Klärungspunkte) einer Entität
CREATE OR REPLACE FUNCTION immo_gen_attachment_counts(p_table text, p_id bigint) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
DECLARE
    v_e  entity_types_immo%ROWTYPE;
    v_out jsonb := '{}'::jsonb;
    v_n  bigint;
BEGIN
    SELECT * INTO v_e FROM entity_types_immo e WHERE e.table_name = p_table AND COALESCE(e.pk_column, 'id') = 'id' ORDER BY e.sort LIMIT 1;
    IF NOT FOUND OR p_id IS NULL THEN RETURN '{}'::jsonb; END IF;
    v_out := jsonb_build_object('entity_type', v_e.code);
    IF v_e.allow_documents THEN
        v_out := v_out || jsonb_build_object('documents', immo_gen_scoped_count('document_links_immo', format('t.entity_type = %L AND t.entity_id = %s', v_e.code, p_id)));
    END IF;
    IF v_e.allow_notes THEN
        v_out := v_out || jsonb_build_object('notes', immo_gen_scoped_count('notes_immo', format('t.entity_type = %L AND t.entity_id = %s', v_e.code, p_id)));
    END IF;
    IF v_e.allow_deadlines THEN
        v_out := v_out || jsonb_build_object('deadlines_open', immo_gen_scoped_count('deadlines_immo', format('t.entity_type = %L AND t.entity_id = %s AND t.status_code = %L', v_e.code, p_id, 'open')));
    END IF;
    IF v_e.allow_communications THEN
        v_out := v_out || jsonb_build_object('communications', immo_gen_scoped_count('communication_links_immo', format('t.entity_type = %L AND t.entity_id = %s', v_e.code, p_id)));
    END IF;
    v_out := v_out || jsonb_build_object('clarifications_open', immo_gen_scoped_count('clarifications_immo',
        format('t.entity_type = %L AND t.entity_id = %s AND t.status_code IN (SELECT s.code FROM clarification_statuses_immo s WHERE s.is_open)', v_e.code, p_id)));
    v_out := v_out || jsonb_build_object('findings_open', immo_gen_scoped_count('compliance_findings_immo',
        format('t.entity_type = %L AND t.entity_id = %s AND t.status_code IN (SELECT s.code FROM compliance_finding_statuses_immo s WHERE s.counts_as_open)', v_e.code, p_id)));
    RETURN v_out;
END
$$;

-- Protokoll: Tabellen mit aktivem Protokoll-Trigger schreiben selbst; für alle anderen wird ein Ereignis eingetragen
CREATE OR REPLACE FUNCTION immo_gen_audit(p_table text, p_action text, p_key jsonb, p_details jsonb) RETURNS void LANGUAGE plpgsql AS $$
DECLARE
    v_type text;
    v_id   bigint;
BEGIN
    IF EXISTS (SELECT 1 FROM audit_tables_immo a WHERE a.code = p_table AND a.active)
       AND EXISTS (SELECT 1 FROM pg_trigger t WHERE t.tgrelid = to_regclass(format('public.%I', p_table)) AND t.tgname = 'trg_' || p_table || '_audit') THEN
        RETURN;
    END IF;
    SELECT e.code INTO v_type FROM entity_types_immo e WHERE e.table_name = p_table AND COALESCE(e.pk_column, 'id') = 'id' ORDER BY e.sort LIMIT 1;
    v_id := CASE WHEN jsonb_typeof(p_key) = 'number' THEN (p_key #>> '{}')::bigint END;
    PERFORM immo_audit_event(p_action, v_type, v_id, 'Generische Bearbeitung',
                             jsonb_build_object('table', p_table, 'key', p_key, 'values', immo_audit_mask(p_table, p_details)));
END
$$;

-- E  Liste, Lesen, Verweis-Suche -----------------------------------------------------------------------------------------

-- Standard-Listenspalten (höchstens acht): Kennung und Name zuerst, dann Status, Zeitraum, Verweise, Beträge und Daten
CREATE OR REPLACE FUNCTION immo_gen_list_columns(p_table text) RETURNS text[] LANGUAGE sql STABLE AS $$
    SELECT COALESCE(ARRAY(
        SELECT x.name FROM (
            SELECT g.name, g.ord, g.grp FROM (
                SELECT c.name, c.ord,
                       CASE WHEN c.name IN ('contract_no', 'unit_no', 'serial_no', 'claim_no', 'file_no', 'file_ref', 'sheet_no', 'entry_no', 'invoice_no', 'number', 'reference', 'name', 'title', 'label', 'short_name', 'code') THEN 0
                            WHEN c.name ~ 'status' THEN 1
                            WHEN c.name IN ('valid_from', 'valid_to') THEN 2
                            WHEN c.kind IN ('reference', 'choice') THEN 3
                            WHEN c.kind IN ('money', 'date', 'percent') THEN 4
                            ELSE 5 END AS grp
                  FROM immo_gen_columns(p_table) c
                 WHERE c.kind NOT IN ('json', 'longtext', 'list') AND NOT c.sensitive
                   AND NOT (c.is_pk AND c.name <> 'code' AND COALESCE(c.default_expr ~ '^nextval', false))
                   AND c.name NOT IN ('created_at', 'created_by', 'updated_at', 'updated_by', 'is_demo', 'is_system', 'extra', 'note', 'sort', 'currency')) g
             ORDER BY g.grp, g.ord LIMIT 8) x
         ORDER BY (x.grp > 0), x.ord), ARRAY[]::text[])
$$;

-- Suchspalten: Textspalten ohne Katalog- und Verweiscodes (bei Katalogen auch code), höchstens acht
CREATE OR REPLACE FUNCTION immo_gen_search_columns(p_table text) RETURNS text[] LANGUAGE sql STABLE AS $$
    SELECT COALESCE(ARRAY(
        SELECT c.name FROM immo_gen_columns(p_table) c
         WHERE c.kind = 'text' AND NOT c.sensitive AND c.fk_table IS NULL AND (c.name !~ '_code$' OR c.name = 'code')
           AND c.name NOT IN ('currency', 'country', 'language', 'mime_type', 'stored_path', 'file_hash')
         ORDER BY (c.name IN ('name', 'title', 'label', 'short_name', 'code', 'contract_no', 'unit_no', 'serial_no')) DESC, c.ord LIMIT 8), ARRAY[]::text[])
$$;

-- Suchbedingung für einen Suchtext (Wörter mit UND; jedes Wort in einer der Suchspalten oder als Schlüssel); NULL ohne Suchtext
CREATE OR REPLACE FUNCTION immo_gen_search_sql(p_table text, p_alias text, p_text text) RETURNS text LANGUAGE plpgsql STABLE AS $$
DECLARE
    v_tok   text;
    v_pat   text;
    v_cols  text[] := immo_gen_search_columns(p_table);
    v_pk    text[] := immo_gen_pk_columns(p_table);
    v_or    text[];
    v_and   text[] := ARRAY[]::text[];
    v_n     integer := 0;
BEGIN
    IF p_text IS NULL OR btrim(p_text) = '' THEN RETURN NULL; END IF;
    FOR v_tok IN SELECT w FROM regexp_split_to_table(btrim(left(p_text, 200)), '\s+') w WHERE w <> '' LOOP
        v_n := v_n + 1;
        EXIT WHEN v_n > 6;
        v_pat := '%' || replace(replace(replace(left(v_tok, 60), '\', '\\'), '%', '\%'), '_', '\_') || '%';
        v_or := ARRAY[]::text[];
        IF cardinality(v_cols) > 0 THEN
            v_or := ARRAY(SELECT format('%I.%I ILIKE %L', p_alias, c, v_pat) FROM unnest(v_cols) c);
        ELSIF p_table <> 'parties_immo' THEN
            v_or := ARRAY[format('%s ILIKE %L', immo_gen_label_expr(p_table, p_alias, 1), v_pat)];
        END IF;
        IF cardinality(v_pk) = 1 THEN
            v_or := v_or || format('%I.%I::text = %L', p_alias, v_pk[1], left(v_tok, 60));
        END IF;
        IF p_table = 'parties_immo' THEN
            v_or := v_or || format('EXISTS (SELECT 1 FROM party_names_immo pn WHERE pn.party_id = %I.id AND (pn.name ILIKE %L OR pn.last_name ILIKE %L OR pn.first_name ILIKE %L))', p_alias, v_pat, v_pat, v_pat);
            IF to_regclass('public.customer') IS NOT NULL THEN
                v_or := v_or || format('EXISTS (SELECT 1 FROM customer cu WHERE cu.id = %I.customer_id AND cu.name ILIKE %L)', p_alias, v_pat);
            END IF;
            IF to_regclass('public.vendor') IS NOT NULL THEN
                v_or := v_or || format('EXISTS (SELECT 1 FROM vendor ve WHERE ve.id = %I.vendor_id AND ve.name ILIKE %L)', p_alias, v_pat);
            END IF;
        END IF;
        IF cardinality(v_or) > 0 THEN v_and := v_and || ('(' || array_to_string(v_or, ' OR ') || ')'); END IF;
    END LOOP;
    IF cardinality(v_and) = 0 THEN RETURN NULL; END IF;
    RETURN '(' || array_to_string(v_and, ' AND ') || ')';
END
$$;

-- SQL-Literal eines Filterwerts, geprüft gegen den Spaltentyp (IMMO_PARAM mit Feldbezug bei falschem Wert)
CREATE OR REPLACE FUNCTION immo_gen_literal(p_col jsonb, p_val jsonb, p_field text) RETURNS text LANGUAGE plpgsql STABLE AS $$
DECLARE
    v_type text := p_col ->> 'type_full';
    v_text text;
BEGIN
    IF p_val IS NULL OR jsonb_typeof(p_val) NOT IN ('string', 'number', 'boolean') THEN
        PERFORM immo_raise('param', 'Der Filterwert ist ungültig', jsonb_build_object('field', p_field));
    END IF;
    v_text := p_val #>> '{}';
    IF p_col ->> 'kind' IN ('date', 'datetime', 'time') AND NOT immo_gen_shape_ok(p_col ->> 'kind', btrim(v_text)) THEN
        PERFORM immo_raise('param', 'Der Filterwert muss ein Datum im Format JJJJ-MM-TT sein', jsonb_build_object('field', p_field));
    END IF;
    IF left(v_type, 7) = 'numeric' OR v_type IN ('integer', 'bigint', 'smallint') THEN
        IF v_text !~ '^-?[0-9]{1,30}(\.[0-9]{1,15})?$' THEN
            PERFORM immo_raise('param', 'Der Filterwert muss eine Zahl sein', jsonb_build_object('field', p_field));
        END IF;
    END IF;
    BEGIN
        EXECUTE format('SELECT %L::%s', v_text, v_type);
    EXCEPTION WHEN OTHERS THEN
        PERFORM immo_raise('param', 'Der Filterwert passt nicht zum Feld', jsonb_build_object('field', p_field));
    END;
    RETURN format('%L::%s', v_text, v_type);
END
$$;

-- Filter (Liste von {column, op, value} oder Objekt Spalte -> Wert) in eine SQL-Bedingung übersetzen; nur Spalten der Tabelle und feste Operatoren
CREATE OR REPLACE FUNCTION immo_gen_filter_sql(p_table text, p_alias text, p_filter jsonb, p_can_sensitive boolean) RETURNS text LANGUAGE plpgsql STABLE AS $$
DECLARE
    v_cols  jsonb := immo_gen_colmap(p_table);
    v_items jsonb;
    v_it    jsonb;
    v_i     integer := 0;
    v_col   jsonb;
    v_name  text;
    v_op    text;
    v_val   jsonb;
    v_f     text;
    v_ref   text;
    v_parts text[] := ARRAY[]::text[];
    v_lits  text[];
    v_e     jsonb;
    v_pat   text;
BEGIN
    IF p_filter IS NULL OR jsonb_typeof(p_filter) = 'null' THEN RETURN NULL; END IF;
    IF jsonb_typeof(p_filter) = 'object' THEN
        v_items := (SELECT COALESCE(jsonb_agg(jsonb_build_object('column', e.key, 'op', CASE WHEN jsonb_typeof(e.value) = 'array' THEN 'in' WHEN jsonb_typeof(e.value) = 'null' THEN 'is_null' ELSE 'eq' END, 'value', e.value)), '[]'::jsonb) FROM jsonb_each(p_filter) e);
    ELSIF jsonb_typeof(p_filter) = 'array' THEN
        v_items := p_filter;
    ELSE
        PERFORM immo_raise('param', 'Der Filter muss eine Liste oder ein Objekt sein', jsonb_build_object('field', 'filter'));
    END IF;
    IF jsonb_array_length(v_items) > 20 THEN
        PERFORM immo_raise('param', 'Höchstens 20 Filter erlaubt', jsonb_build_object('field', 'filter'));
    END IF;
    FOR v_it IN SELECT * FROM jsonb_array_elements(v_items) LOOP
        v_f := format('filter[%s]', v_i); v_i := v_i + 1;
        IF jsonb_typeof(v_it) <> 'object' THEN
            PERFORM immo_raise('param', 'Ein Filtereintrag muss ein Objekt sein', jsonb_build_object('field', v_f));
        END IF;
        v_name := v_it ->> 'column';
        v_col := v_cols -> v_name;
        IF v_name IS NULL OR v_col IS NULL OR (NOT p_can_sensitive AND (v_col ->> 'sensitive')::boolean) THEN
            PERFORM immo_raise('param', 'Unbekanntes Filterfeld', jsonb_build_object('field', v_f || '.column'));
        END IF;
        v_op := lower(COALESCE(v_it ->> 'op', 'eq'));
        v_val := v_it -> 'value';
        v_ref := format('%I.%I', p_alias, v_name);
        IF v_op NOT IN ('eq', 'ne', 'lt', 'lte', 'gt', 'gte', 'contains', 'starts', 'ends', 'in', 'not_in', 'is_null', 'not_null', 'between') THEN
            PERFORM immo_raise('param', 'Unbekannter Filteroperator', jsonb_build_object('field', v_f || '.op'));
        END IF;
        IF v_op IN ('is_null', 'not_null') THEN
            v_parts := v_parts || format('%s IS %sNULL', v_ref, CASE WHEN v_op = 'not_null' THEN 'NOT ' ELSE '' END);
        ELSIF v_op IN ('in', 'not_in') THEN
            IF v_val IS NULL OR jsonb_typeof(v_val) <> 'array' OR jsonb_array_length(v_val) = 0 OR jsonb_array_length(v_val) > 200 THEN
                PERFORM immo_raise('param', 'Für in ist eine Liste von höchstens 200 Werten nötig', jsonb_build_object('field', v_f || '.value'));
            END IF;
            v_lits := ARRAY[]::text[];
            FOR v_e IN SELECT * FROM jsonb_array_elements(v_val) LOOP v_lits := v_lits || immo_gen_literal(v_col, v_e, v_f || '.value'); END LOOP;
            v_parts := v_parts || format('%s %s (%s)', v_ref, CASE WHEN v_op = 'not_in' THEN 'NOT IN' ELSE 'IN' END, array_to_string(v_lits, ', '));
        ELSIF v_op = 'between' THEN
            IF v_val IS NULL OR jsonb_typeof(v_val) <> 'array' OR jsonb_array_length(v_val) <> 2 THEN
                PERFORM immo_raise('param', 'Für between sind genau zwei Werte nötig', jsonb_build_object('field', v_f || '.value'));
            END IF;
            v_parts := v_parts || format('%s BETWEEN %s AND %s', v_ref, immo_gen_literal(v_col, v_val -> 0, v_f || '.value'), immo_gen_literal(v_col, v_val -> 1, v_f || '.value'));
        ELSIF v_op IN ('contains', 'starts', 'ends') THEN
            IF v_val IS NULL OR jsonb_typeof(v_val) NOT IN ('string', 'number') THEN
                PERFORM immo_raise('param', 'Der Filterwert muss ein Text sein', jsonb_build_object('field', v_f || '.value'));
            END IF;
            v_pat := replace(replace(replace(left(v_val #>> '{}', 100), '\', '\\'), '%', '\%'), '_', '\_');
            v_parts := v_parts || format('%s::text ILIKE %L', v_ref, CASE v_op WHEN 'contains' THEN '%' || v_pat || '%' WHEN 'starts' THEN v_pat || '%' ELSE '%' || v_pat END);
        ELSE
            IF v_val IS NOT NULL AND jsonb_typeof(v_val) = 'null' AND v_op IN ('eq', 'ne') THEN
                v_parts := v_parts || format('%s IS %sNULL', v_ref, CASE WHEN v_op = 'ne' THEN 'NOT ' ELSE '' END);
            ELSE
                v_parts := v_parts || format('%s %s %s', v_ref, CASE v_op WHEN 'eq' THEN '=' WHEN 'ne' THEN '<>' WHEN 'lt' THEN '<' WHEN 'lte' THEN '<=' WHEN 'gt' THEN '>' ELSE '>=' END,
                                             immo_gen_literal(v_col, v_val, v_f || '.value'));
            END IF;
        END IF;
    END LOOP;
    IF cardinality(v_parts) = 0 THEN RETURN NULL; END IF;
    RETURN '(' || array_to_string(v_parts, ' AND ') || ')';
END
$$;

-- Sortierung (Text "name", "-name", "name desc", Objekt {column, dir} oder Liste davon); Spalte aus der Tabelle, Richtung asc oder desc
CREATE OR REPLACE FUNCTION immo_gen_order_sql(p_table text, p_alias text, p_sort jsonb, p_can_sensitive boolean) RETURNS text LANGUAGE plpgsql STABLE AS $$
DECLARE
    v_cols  jsonb := immo_gen_colmap(p_table);
    v_items jsonb;
    v_it    jsonb;
    v_i     integer := 0;
    v_name  text;
    v_dir   text;
    v_s     text;
    v_parts text[] := ARRAY[]::text[];
    v_used  text[] := ARRAY[]::text[];
    v_pk    text[] := immo_gen_pk_columns(p_table);
    k       text;
BEGIN
    IF p_sort IS NULL OR jsonb_typeof(p_sort) = 'null' OR p_sort = '[]'::jsonb OR p_sort = '""'::jsonb THEN
        v_items := '[]'::jsonb;
    ELSIF jsonb_typeof(p_sort) = 'array' THEN
        v_items := p_sort;
    ELSIF jsonb_typeof(p_sort) IN ('string', 'object') THEN
        v_items := jsonb_build_array(p_sort);
    ELSE
        PERFORM immo_raise('param', 'Die Sortierung hat die falsche Form', jsonb_build_object('field', 'sort'));
    END IF;
    IF jsonb_array_length(v_items) > 5 THEN
        PERFORM immo_raise('param', 'Höchstens 5 Sortierfelder erlaubt', jsonb_build_object('field', 'sort'));
    END IF;
    FOR v_it IN SELECT * FROM jsonb_array_elements(v_items) LOOP
        v_i := v_i + 1;
        IF jsonb_typeof(v_it) = 'string' THEN
            v_s := btrim(v_it #>> '{}');
            v_dir := CASE WHEN left(v_s, 1) = '-' THEN 'desc' ELSE 'asc' END;
            v_s := ltrim(v_s, '-+');
            IF v_s ~* '^[a-z0-9_]+[ :](asc|desc)$' THEN
                v_dir := lower(substring(v_s from '(asc|desc)$')); v_s := substring(v_s from '^[a-z0-9_]+');
            END IF;
            v_name := v_s;
        ELSIF jsonb_typeof(v_it) = 'object' THEN
            v_name := v_it ->> 'column'; v_dir := lower(COALESCE(v_it ->> 'dir', 'asc'));
        ELSE
            PERFORM immo_raise('param', 'Ein Sortiereintrag ist ungültig', jsonb_build_object('field', format('sort[%s]', v_i - 1)));
        END IF;
        IF v_name IS NULL OR v_cols -> v_name IS NULL OR (NOT p_can_sensitive AND (v_cols -> v_name ->> 'sensitive')::boolean) THEN
            PERFORM immo_raise('param', 'Unbekanntes Sortierfeld', jsonb_build_object('field', format('sort[%s]', v_i - 1)));
        END IF;
        IF v_dir NOT IN ('asc', 'desc') THEN
            PERFORM immo_raise('param', 'Die Sortierrichtung ist ungültig', jsonb_build_object('field', format('sort[%s]', v_i - 1)));
        END IF;
        IF v_name <> ALL (v_used) THEN
            v_parts := v_parts || format('%I.%I %s NULLS LAST', p_alias, v_name, upper(v_dir));
            v_used := v_used || v_name;
        END IF;
    END LOOP;
    IF cardinality(v_parts) = 0 THEN
        FOREACH k IN ARRAY ARRAY['sort', 'name', 'title', 'label', 'short_name', 'contract_no', 'unit_no', 'serial_no'] LOOP
            IF jsonb_exists(v_cols, k) AND k <> ALL (v_used) AND (v_cols -> k ->> 'kind') IN ('text', 'integer', 'number') THEN
                v_parts := v_parts || format('%I.%I ASC NULLS LAST', p_alias, k);
                v_used := v_used || k;
                EXIT WHEN k <> 'sort';
            END IF;
        END LOOP;
    END IF;
    FOREACH k IN ARRAY v_pk LOOP
        IF k <> ALL (v_used) THEN v_parts := v_parts || format('%I.%I ASC', p_alias, k); END IF;
    END LOOP;
    IF cardinality(v_parts) = 0 THEN RETURN '1'; END IF;
    RETURN array_to_string(v_parts, ', ');
END
$$;

-- Liste: serverseitig gefiltert, durchsucht, sortiert, seitenweise, mit Anzeige-Texten und Gesamtzahl
-- p: {filter, search, sort, limit, offset, on_date, columns}; p_scope: Ergebnis von immo_gen_user_scope für die Leseaktion
CREATE OR REPLACE FUNCTION immo_gen_list(p_table text, p jsonb, p_scope jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
DECLARE
    v_cols   jsonb := immo_gen_colmap(p_table);
    v_sens   boolean := immo_gen_can_sensitive();
    v_limit  integer := LEAST(GREATEST(COALESCE(immo_pj_int(p, 'limit'), 50), 1), 500);
    v_offset integer := GREATEST(COALESCE(immo_pj_int(p, 'offset'), 0), 0);
    v_on     date := immo_pj_date(p, 'on_date');
    v_where  text[] := ARRAY[]::text[];
    v_w      text;
    v_scope_expr text;
    v_names  text[];
    v_sel    text[] := ARRAY[]::text[];
    v_lab    text[] := ARRAY[]::text[];
    v_name   text;
    v_c      jsonb;
    v_order  text;
    v_keyexp text;
    v_pk     text[] := immo_gen_pk_columns(p_table);
    v_total  bigint;
    v_rows   jsonb;
    v_own    integer[] := immo_gen_ids(p_scope, 'owners');
    v_bld    integer[] := immo_gen_ids(p_scope, 'buildings');
    v_plt    integer[] := immo_gen_ids(p_scope, 'plots');
    v_from   text := format('%I t', p_table);
    v_has_validity boolean := jsonb_exists(v_cols, 'valid_from') AND jsonb_exists(v_cols, 'valid_to');
BEGIN
    IF p ->> 'search' IS NOT NULL AND jsonb_typeof(p -> 'search') NOT IN ('string', 'number') THEN
        PERFORM immo_raise('param', 'Der Suchtext muss ein Text sein', jsonb_build_object('field', 'search'));
    END IF;
    -- Bedingungen
    v_scope_expr := immo_gen_row_expr(p_table, 't', p_scope);
    IF v_scope_expr IS NOT NULL THEN v_where := v_where || v_scope_expr; END IF;
    IF v_on IS NOT NULL AND v_has_validity THEN
        v_where := v_where || format('(t.valid_from <= %L::date AND (t.valid_to IS NULL OR t.valid_to >= %L::date))', v_on, v_on);
    END IF;
    v_w := immo_gen_filter_sql(p_table, 't', p -> 'filter', v_sens);
    IF v_w IS NOT NULL THEN v_where := v_where || v_w; END IF;
    v_w := immo_gen_search_sql(p_table, 't', immo_pj_text(p, 'search'));
    IF v_w IS NOT NULL THEN v_where := v_where || v_w; END IF;
    v_order := immo_gen_order_sql(p_table, 't', p -> 'sort', v_sens);
    -- Spalten der Ausgabe
    IF p -> 'columns' IS NOT NULL AND jsonb_typeof(p -> 'columns') <> 'null' THEN
        IF jsonb_typeof(p -> 'columns') <> 'array' OR jsonb_array_length(p -> 'columns') > 40 THEN
            PERFORM immo_raise('param', 'Die Spaltenliste ist ungültig', jsonb_build_object('field', 'columns'));
        END IF;
        v_names := ARRAY(SELECT jsonb_array_elements_text(p -> 'columns'));
    ELSE
        v_names := immo_gen_list_columns(p_table);
    END IF;
    FOREACH v_name IN ARRAY v_names LOOP
        v_c := v_cols -> v_name;
        IF v_c IS NULL THEN
            PERFORM immo_raise('param', 'Unbekannte Spalte', jsonb_build_object('field', 'columns'));
        END IF;
        v_sel := v_sel || quote_literal(v_name) || CASE
                     WHEN (v_c ->> 'sensitive')::boolean AND NOT v_sens THEN format('CASE WHEN t.%I IS NULL THEN NULL ELSE to_jsonb(immo_gen_mask(t.%I::text)) END', v_name, v_name)
                     ELSE format('to_jsonb(t.%I)', v_name) END;
        IF v_c ->> 'fk_table' IS NOT NULL THEN
            v_lab := v_lab || quote_literal(v_name) || format('(SELECT %s FROM %I r WHERE r.%I = t.%I)', immo_gen_label_expr(v_c ->> 'fk_table', 'r', 1), v_c ->> 'fk_table', v_c ->> 'fk_column', v_name);
        END IF;
        -- Verweis auf eine beliebige Sache (…entity_type und …entity_id): Kurzname der Wohnung, des Hauses oder "Wohnung · Mieter" des Vertrags
        IF v_name ~ '(^|_)entity_id$' AND v_cols -> (left(v_name, length(v_name) - 2) || 'type') IS NOT NULL AND to_regprocedure('immo_short_entity(text,bigint)') IS NOT NULL THEN
            v_lab := v_lab || quote_literal(v_name) || format('immo_short_entity(t.%I, t.%I::bigint)', left(v_name, length(v_name) - 2) || 'type', v_name);
        END IF;
    END LOOP;
    v_keyexp := CASE WHEN cardinality(v_pk) = 0 THEN 'NULL::jsonb'
                     WHEN cardinality(v_pk) = 1 THEN format('to_jsonb(t.%I)', v_pk[1])
                     ELSE 'jsonb_build_object(' || (SELECT string_agg(format('%L, to_jsonb(t.%I)', k, k), ', ') FROM unnest(v_pk) k) || ')' END;
    v_w := CASE WHEN cardinality(v_where) = 0 THEN 'true' ELSE array_to_string(v_where, ' AND ') END;
    EXECUTE format('SELECT count(*) FROM %s WHERE %s', v_from, v_w) INTO v_total USING v_own, v_bld, v_plt;
    EXECUTE format(
        'SELECT COALESCE(jsonb_agg(jsonb_build_object(''key'', %1$s, ''label'', %2$s, ''values'', jsonb_build_object(%3$s), ''labels'', jsonb_strip_nulls(jsonb_build_object(%4$s))) ORDER BY t._n), ''[]''::jsonb)
           FROM (SELECT t0.*, row_number() OVER () AS _n FROM (SELECT t.* FROM %5$s WHERE %6$s ORDER BY %7$s LIMIT %8$s OFFSET %9$s) t0) t',
        v_keyexp, immo_gen_label_expr(p_table, 't', 1), array_to_string(v_sel, ', '), COALESCE(NULLIF(array_to_string(v_lab, ', '), ''), ''),
        v_from, v_w, v_order, v_limit, v_offset) INTO v_rows USING v_own, v_bld, v_plt;
    RETURN jsonb_build_object('entity', p_table, 'columns', to_jsonb(v_names), 'rows', v_rows, 'total', v_total, 'limit', v_limit, 'offset', v_offset,
                              'on_date', CASE WHEN v_has_validity THEN to_jsonb(v_on) END);
END
$$;

-- Einen Datensatz lesen (Rohzeile als jsonb, im Geltungsbereich; optional zur Änderung gesperrt); NULL, wenn nicht vorhanden oder nicht sichtbar
CREATE OR REPLACE FUNCTION immo_gen_fetch(p_table text, p_key jsonb, p_scope jsonb, p_lock boolean DEFAULT false) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE
    v_expr text;
    v_row  jsonb;
    v_sql  text;
BEGIN
    v_expr := immo_gen_row_expr(p_table, 't', p_scope);
    v_sql := format('SELECT to_jsonb(t) FROM %I t WHERE %s%s%s', p_table, immo_gen_key_pred(p_table, 't', p_key),
                    CASE WHEN v_expr IS NOT NULL THEN ' AND ' || v_expr ELSE '' END, CASE WHEN p_lock THEN ' FOR UPDATE OF t' ELSE '' END);
    EXECUTE v_sql INTO v_row USING immo_gen_ids(p_scope, 'owners'), immo_gen_ids(p_scope, 'buildings'), immo_gen_ids(p_scope, 'plots');
    RETURN v_row;
END
$$;

-- Zähler der Kind-Datensätze je verweisender Tabelle (nur Tabellen, die der Benutzer lesen darf; Kataloge haben keine Kinder)
CREATE OR REPLACE FUNCTION immo_gen_child_counts(p_table text, p_row jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
DECLARE
    r      record;
    v_out  jsonb := '[]'::jsonb;
    v_n    bigint;
    v_ci   jsonb;
    v_lit  text;
    v_sc   jsonb;
    v_ex   text;
    v_cache jsonb := '{}'::jsonb;
BEGIN
    IF immo_gen_is_catalog(p_table) THEN RETURN v_out; END IF;
    FOR r IN SELECT * FROM immo_gen_referrers(p_table) LOOP
        v_ci := immo_gen_table_info(r.child);
        CONTINUE WHEN NOT immo_user_can(immo_current_employee(), v_ci ->> 'read');
        v_lit := p_row ->> r.refcol;
        CONTINUE WHEN v_lit IS NULL;
        -- nur Kinder im Geltungsbereich des Benutzers zählen (sonst verrät die Zahl fremde Datensätze)
        IF NOT jsonb_exists(v_cache, v_ci ->> 'read') THEN
            v_cache := v_cache || jsonb_build_object(v_ci ->> 'read', immo_gen_user_scope(v_ci ->> 'read'));
        END IF;
        v_sc := v_cache -> (v_ci ->> 'read');
        v_ex := immo_gen_row_expr(r.child, 'c', v_sc);
        EXECUTE format('SELECT count(*) FROM %I c WHERE c.%I::text = %L%s', r.child, r.col, v_lit, CASE WHEN v_ex IS NOT NULL THEN ' AND ' || v_ex ELSE '' END) INTO v_n
            USING immo_gen_ids(v_sc, 'owners'), immo_gen_ids(v_sc, 'buildings'), immo_gen_ids(v_sc, 'plots');
        v_out := v_out || jsonb_build_array(jsonb_build_object('entity', r.child, 'name', immo_gen_table_name(r.child), 'column', r.col, 'count', v_n, 'cascade', r.cascade));
    END LOOP;
    RETURN v_out;
END
$$;

-- Externe Verweisziele: Tabellen des ERP-Kerns, auf die *_immo-Spalten zeigen (Kunde, Lieferant, Projekt, Abteilung, Bankkonto, Konto, Steuer).
-- Nur Auswahl und Anzeigetext über entityLookup; Ändern geht nur im ERP selbst. Je Tabelle: Anzeigetext, Suchspalten, Bedingung "aktiv".
CREATE OR REPLACE FUNCTION immo_gen_external_tables() RETURNS TABLE (tbl text, label_sql text, search_cols text[], active_sql text, order_sql text) LANGUAGE sql IMMUTABLE AS $$
    SELECT * FROM (VALUES
        ('customer', 'concat_ws('' · '', NULLIF(t.customernumber::text, ''''), NULLIF(t.name::text, ''''))', ARRAY['name', 'customernumber'], 'NOT COALESCE(t.obsolete, false)', 't.name'),
        ('vendor', 'concat_ws('' · '', NULLIF(t.vendornumber::text, ''''), NULLIF(t.name::text, ''''))', ARRAY['name', 'vendornumber'], 'NOT COALESCE(t.obsolete, false)', 't.name'),
        ('project', 'concat_ws('' · '', NULLIF(t.projectnumber::text, ''''), NULLIF(t.description::text, ''''))', ARRAY['projectnumber', 'description'], 'COALESCE(t.valid, true)', 't.projectnumber'),
        ('department', 'COALESCE(NULLIF(t.description::text, ''''), ''#'' || t.id::text)', ARRAY['description'], 'true', 't.description'),
        ('bank_accounts', 'concat_ws('' · '', NULLIF(t.name::text, ''''), NULLIF(t.bank::text, ''''), immo_gen_mask(t.iban::text))', ARRAY['name', 'bank'], 'NOT COALESCE(t.obsolete, false)', 't.name'),
        ('chart', 'concat_ws('' '', NULLIF(t.accno::text, ''''), NULLIF(t.description::text, ''''))', ARRAY['accno', 'description'], 'NOT COALESCE(t.invalid, false)', 't.accno'),
        ('tax', 'concat_ws('' · '', t.taxkey::text, NULLIF(t.taxdescription::text, ''''), (t.rate * 100)::text || '' %'')', ARRAY['taxdescription'], 'true', 't.taxkey')
    ) v (tbl, label_sql, search_cols, active_sql, order_sql)
$$;

-- Anzeigetext eines externen Datensatzes; NULL, wenn die Tabelle nicht zugelassen ist oder der Datensatz fehlt
CREATE OR REPLACE FUNCTION immo_gen_external_label(p_table text, p_id bigint) RETURNS text LANGUAGE plpgsql STABLE AS $$
DECLARE
    v_sql text;
    v_out text;
BEGIN
    SELECT x.label_sql INTO v_sql FROM immo_gen_external_tables() x WHERE x.tbl = p_table;
    IF v_sql IS NULL OR to_regclass(format('public.%I', p_table)) IS NULL THEN RETURN NULL; END IF;
    EXECUTE format('SELECT %s FROM %I t WHERE t.id = $1', v_sql, p_table) INTO v_out USING p_id;
    RETURN v_out;
EXCEPTION WHEN OTHERS THEN
    RETURN NULL;
END
$$;

-- Auswahl über ein externes Verweisziel: {search?, limit?, ids?, include_inactive?}; Recht masterdata.read
CREATE OR REPLACE FUNCTION immo_gen_external_lookup(p_table text, p jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
DECLARE
    x       record;
    v_limit integer := LEAST(GREATEST(COALESCE(immo_pj_int(p, 'limit'), 20), 1), 100);
    v_where text[] := ARRAY[]::text[];
    v_tok   text;
    v_pat   text;
    v_or    text[];
    v_n     integer := 0;
    v_ids   bigint[];
    v_rows  jsonb;
    v_text  text := immo_pj_text(p, 'search');
BEGIN
    SELECT * INTO x FROM immo_gen_external_tables() e WHERE e.tbl = p_table;
    IF x.tbl IS NULL OR to_regclass(format('public.%I', p_table)) IS NULL THEN
        PERFORM immo_raise('entity_unknown', 'Unbekannte Entität', jsonb_build_object('field', 'entity'));
    END IF;
    IF NOT immo_user_can(immo_require_user(), 'masterdata.read') THEN
        PERFORM immo_raise('forbidden', 'Keine Berechtigung für diese Aktion', jsonb_build_object('action', 'masterdata.read'));
    END IF;
    IF p -> 'ids' IS NOT NULL AND jsonb_typeof(p -> 'ids') = 'array' THEN
        IF jsonb_array_length(p -> 'ids') > 100 THEN
            PERFORM immo_raise('param', 'Höchstens 100 Schlüssel erlaubt', jsonb_build_object('field', 'ids'));
        END IF;
        v_ids := ARRAY(SELECT e.value::bigint FROM jsonb_array_elements_text(p -> 'ids') e(value) WHERE e.value ~ '^[0-9]{1,18}$');
        v_where := v_where || format('t.id = ANY(%L::bigint[])', v_ids);
    ELSE
        IF NOT immo_pj_bool(p, 'include_inactive', false) THEN v_where := v_where || x.active_sql; END IF;
        IF v_text IS NOT NULL AND btrim(v_text) <> '' THEN
            FOR v_tok IN SELECT w FROM regexp_split_to_table(btrim(left(v_text, 200)), '\s+') w WHERE w <> '' LOOP
                v_n := v_n + 1;
                EXIT WHEN v_n > 6;
                v_pat := '%' || replace(replace(replace(left(v_tok, 60), '\', '\\'), '%', '\%'), '_', '\_') || '%';
                v_or := ARRAY(SELECT format('t.%I::text ILIKE %L', c, v_pat) FROM unnest(x.search_cols) c);
                IF v_tok ~ '^[0-9]{1,18}$' THEN v_or := v_or || format('t.id = %s', v_tok); END IF;
                v_where := v_where || ('(' || array_to_string(v_or, ' OR ') || ')');
            END LOOP;
        END IF;
    END IF;
    EXECUTE format('SELECT COALESCE(jsonb_agg(jsonb_build_object(''key'', to_jsonb(s.id), ''label'', s.lab) ORDER BY s._n), ''[]''::jsonb)
                      FROM (SELECT q.id, q.lab, row_number() OVER () AS _n FROM (SELECT t.id, %s AS lab FROM %I t WHERE %s ORDER BY %s, t.id LIMIT %s) q) s',
                   x.label_sql, p_table, CASE WHEN cardinality(v_where) = 0 THEN 'true' ELSE array_to_string(v_where, ' AND ') END, x.order_sql, v_limit + 1) INTO v_rows;
    RETURN jsonb_build_object('entity', p_table, 'external', true, 'items',
        COALESCE((SELECT jsonb_agg(e.value ORDER BY e.ordinality) FROM jsonb_array_elements(v_rows) WITH ORDINALITY e(value, ordinality) WHERE e.ordinality <= v_limit), '[]'::jsonb),
        'more', jsonb_array_length(v_rows) > v_limit);
END
$$;

-- Verweis-Suche: [{key, label}] für Auswahlfelder; Suchtext, feste Schlüssel (ids), nur aktive und gültige Zeilen
-- p: {search, limit, ids, include_inactive, extra_columns (nur intern)}
CREATE OR REPLACE FUNCTION immo_gen_lookup(p_table text, p jsonb, p_scope jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
DECLARE
    v_cols   jsonb := immo_gen_colmap(p_table);
    v_limit  integer := LEAST(GREATEST(COALESCE(immo_pj_int(p, 'limit'), 20), 1), 100);
    v_where  text[] := ARRAY[]::text[];
    v_w      text;
    v_pk     text[] := immo_gen_pk_columns(p_table);
    v_own    integer[] := immo_gen_ids(p_scope, 'owners');
    v_bld    integer[] := immo_gen_ids(p_scope, 'buildings');
    v_plt    integer[] := immo_gen_ids(p_scope, 'plots');
    v_ids    text[];
    v_order  text[] := ARRAY[]::text[];
    v_k      text;
    v_rows   jsonb;
    v_more   boolean;
    v_keyexp text;
    v_incl   boolean := immo_pj_bool(p, 'include_inactive', false);
BEGIN
    IF cardinality(v_pk) <> 1 THEN
        PERFORM immo_raise('param', 'Für diese Entität gibt es keine Auswahl', jsonb_build_object('field', 'entity'));
    END IF;
    v_w := immo_gen_row_expr(p_table, 't', p_scope);
    IF v_w IS NOT NULL THEN v_where := v_where || v_w; END IF;
    IF p -> 'ids' IS NOT NULL AND jsonb_typeof(p -> 'ids') = 'array' THEN
        IF jsonb_array_length(p -> 'ids') > 100 THEN
            PERFORM immo_raise('param', 'Höchstens 100 Schlüssel erlaubt', jsonb_build_object('field', 'ids'));
        END IF;
        v_ids := ARRAY(SELECT jsonb_array_elements_text(p -> 'ids'));
        v_where := v_where || format('t.%I::text = ANY(%L::text[])', v_pk[1], v_ids);
    ELSE
        IF NOT v_incl THEN
            IF jsonb_exists(v_cols, 'active') AND (v_cols -> 'active' ->> 'kind') = 'boolean' THEN v_where := array_append(v_where, 't.active'); END IF;
            IF jsonb_exists(v_cols, 'valid_to') AND (v_cols -> 'valid_to' ->> 'kind') = 'date' THEN v_where := array_append(v_where, '(t.valid_to IS NULL OR t.valid_to >= CURRENT_DATE)'); END IF;
        END IF;
        v_w := immo_gen_search_sql(p_table, 't', immo_pj_text(p, 'search'));
        IF v_w IS NOT NULL THEN v_where := v_where || v_w; END IF;
    END IF;
    FOREACH v_k IN ARRAY ARRAY['sort', 'name', 'title', 'label', 'short_name', 'contract_no', 'unit_no', 'serial_no'] LOOP
        IF jsonb_exists(v_cols, v_k) AND (v_cols -> v_k ->> 'kind') IN ('text', 'integer', 'number') THEN
            v_order := v_order || format('t.%I ASC NULLS LAST', v_k);
        END IF;
    END LOOP;
    v_order := v_order || format('t.%I ASC', v_pk[1]);
    v_keyexp := format('to_jsonb(t.%I)', v_pk[1]);
    EXECUTE format('SELECT COALESCE(jsonb_agg(jsonb_build_object(''key'', %1$s, ''label'', %2$s) ORDER BY t._n), ''[]''::jsonb), count(*) > %3$s
                      FROM (SELECT t0.*, row_number() OVER () AS _n FROM (SELECT t.* FROM %4$I t WHERE %5$s ORDER BY %6$s LIMIT %7$s) t0) t',
                   v_keyexp, immo_gen_label_expr(p_table, 't', 1), v_limit, p_table,
                   CASE WHEN cardinality(v_where) = 0 THEN 'true' ELSE array_to_string(v_where, ' AND ') END, array_to_string(v_order, ', '), v_limit + 1)
       INTO v_rows, v_more USING v_own, v_bld, v_plt;
    -- die Zusatzzeile (limit + 1) nur zum Erkennen weiterer Treffer; nicht ausliefern
    IF jsonb_array_length(v_rows) > v_limit THEN
        v_rows := (SELECT jsonb_agg(e.value ORDER BY e.ordinality) FROM jsonb_array_elements(v_rows) WITH ORDINALITY e(value, ordinality) WHERE e.ordinality <= v_limit);
        v_more := true;
    ELSE
        v_more := false;
    END IF;
    RETURN jsonb_build_object('entity', p_table, 'items', v_rows, 'more', v_more);
END
$$;

-- F  Lesen eines Datensatzes, Anlegen, Ändern, Löschen, Ändern zum Stichtag ---------------------------------------------------

-- Ausgabeform eines Datensatzes: Werte (maskiert), Anzeige-Texte, Kind-Zähler, Anhänge, Rechte, Versionskennung
CREATE OR REPLACE FUNCTION immo_gen_record(p_table text, p_row jsonb, p_info jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE
    v_key   jsonb := immo_gen_row_key(p_table, p_row);
    v_label text;
    v_emp   integer := immo_current_employee();
    v_sys   boolean := COALESCE((p_row ->> 'is_system')::boolean, false);
    v_wr    boolean;
    v_del   boolean;
    v_glob  boolean;
    v_att   jsonb := '{}'::jsonb;
BEGIN
    IF cardinality(immo_gen_pk_columns(p_table)) > 0 THEN
        EXECUTE format('SELECT %s FROM %I t WHERE %s', immo_gen_label_expr(p_table, 't', 1), p_table, immo_gen_key_pred(p_table, 't', v_key)) INTO v_label;
    END IF;
    v_glob := (immo_gen_user_scope(p_info ->> 'write', v_emp) ->> 'all')::boolean;
    v_wr := NOT (p_info ->> 'readonly')::boolean AND immo_user_can(v_emp, p_info ->> 'write') AND (NOT (p_info ->> 'catalog')::boolean OR v_glob);
    v_del := NOT (p_info ->> 'readonly')::boolean AND NOT v_sys AND immo_user_can(v_emp, p_info ->> 'delete')
             AND (NOT (p_info ->> 'catalog')::boolean OR (immo_gen_user_scope(p_info ->> 'delete', v_emp) ->> 'all')::boolean);
    IF jsonb_typeof(v_key) = 'number' THEN v_att := immo_gen_attachment_counts(p_table, (v_key #>> '{}')::bigint); END IF;
    RETURN jsonb_build_object(
        'entity', p_table, 'key', v_key, 'label', v_label,
        'values', immo_gen_public_row(p_table, p_row, immo_gen_can_sensitive()),
        'labels', immo_gen_labels(p_table, p_row),
        'children', immo_gen_child_counts(p_table, p_row),
        'attachments', v_att,
        'access', jsonb_build_object('update', v_wr, 'delete', v_del, 'system_row', v_sys),
        'version', p_row ->> 'updated_at');
END
$$;

-- Anlegen oder Ändern. p_key NULL = anlegen. Prüft Recht, Geltungsbereich (vorher und nachher), Systemzeile, Version, Werte.
CREATE OR REPLACE FUNCTION immo_gen_save(p_table text, p_key jsonb, p_values jsonb, p_version text DEFAULT NULL) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE
    v_info  jsonb := immo_gen_table_info(p_table);
    v_op    text := CASE WHEN p_key IS NULL OR jsonb_typeof(p_key) = 'null' THEN 'create' ELSE 'update' END;
    v_scope jsonb := immo_gen_require(v_info, v_op);
    v_old   jsonb;
    v_vals  jsonb;
    v_row   jsonb;
    v_key   jsonb;
    v_cols  text;
    v_chg   jsonb := '{}'::jsonb;
    k       text;
    v       jsonb;
    v_ok    integer;
    v_expr  text;
BEGIN
    IF v_op = 'create' THEN
        IF NOT (v_info ->> 'creatable')::boolean THEN
            PERFORM immo_raise('readonly', 'Diese Datensätze werden nur über ihre eigene Funktion angelegt', jsonb_build_object('entity', p_table));
        END IF;
        IF p_table IN ('owners_immo', 'buildings_immo', 'plots_immo') AND NOT (v_scope ->> 'all')::boolean THEN
            PERFORM immo_raise('forbidden', 'Neue Eigentümer, Häuser und Grundstücke legt nur ein Benutzer ohne Einschränkung auf Objekte an', jsonb_build_object('entity', p_table));
        END IF;
        v_vals := immo_gen_prepare_values(p_table, p_values, 'insert', NULL, false);
        IF v_vals = '{}'::jsonb THEN
            EXECUTE format('INSERT INTO %I AS t DEFAULT VALUES RETURNING to_jsonb(t)', p_table) INTO v_row;
        ELSE
            SELECT string_agg(format('%I', x.key), ', ') INTO v_cols FROM jsonb_each(v_vals) x;
            EXECUTE format('INSERT INTO %1$I AS t (%2$s) SELECT %2$s FROM jsonb_populate_record(NULL::%1$I, $1) AS r RETURNING to_jsonb(t)', p_table, v_cols) INTO v_row USING v_vals;
        END IF;
        v_chg := v_vals;
    ELSE
        v_old := immo_gen_fetch(p_table, p_key, v_scope, true);
        IF v_old IS NULL THEN
            PERFORM immo_raise('not_found', 'Datensatz nicht gefunden', jsonb_build_object('entity', p_table, 'id', p_key));
        END IF;
        IF p_version IS NOT NULL AND (v_old ->> 'updated_at') IS DISTINCT FROM p_version THEN
            PERFORM immo_raise('conflict', 'Der Datensatz wurde inzwischen geändert; bitte neu laden', jsonb_build_object('entity', p_table, 'id', p_key));
        END IF;
        v_vals := immo_gen_prepare_values(p_table, p_values, 'update', v_old, COALESCE((v_old ->> 'is_system')::boolean, false));
        FOR k, v IN SELECT * FROM jsonb_each(v_vals) LOOP
            IF (v_old -> k) IS DISTINCT FROM v THEN v_chg := v_chg || jsonb_build_object(k, v); END IF;
        END LOOP;
        IF v_chg = '{}'::jsonb THEN
            RETURN jsonb_build_object('changed', false) || immo_gen_record(p_table, v_old, v_info);
        END IF;
        SELECT string_agg(format('%I = r.%I', x.key, x.key), ', ') INTO v_cols FROM jsonb_each(v_chg) x;
        EXECUTE format('UPDATE %1$I AS t SET %2$s FROM jsonb_populate_record(NULL::%1$I, $1) AS r WHERE %3$s RETURNING to_jsonb(t)', p_table, v_cols, immo_gen_key_pred(p_table, 't', p_key))
            INTO v_row USING v_chg;
    END IF;
    v_key := immo_gen_row_key(p_table, v_row);
    -- der NEUE Zustand muss im Geltungsbereich liegen (kein Umhängen in fremde Objekte)
    IF NOT (v_scope ->> 'all')::boolean AND cardinality(immo_gen_pk_columns(p_table)) > 0 THEN
        v_expr := immo_gen_scope_expr(p_table, 't');
        IF v_expr IS NOT NULL THEN
            EXECUTE format('SELECT 1 FROM %I t WHERE %s AND %s', p_table, immo_gen_key_pred(p_table, 't', v_key), v_expr) INTO v_ok
                USING immo_gen_ids(v_scope, 'owners'), immo_gen_ids(v_scope, 'buildings'), immo_gen_ids(v_scope, 'plots');
            IF v_ok IS NULL THEN
                PERFORM immo_raise('forbidden', 'Der Datensatz würde außerhalb deines Zuständigkeitsbereichs liegen', jsonb_build_object('entity', p_table));
            END IF;
        END IF;
    END IF;
    PERFORM immo_gen_audit(p_table, CASE WHEN v_op = 'create' THEN 'insert' ELSE 'update' END, v_key,
                           CASE WHEN v_op = 'create' THEN v_chg ELSE (SELECT jsonb_object_agg(x.key, jsonb_build_object('old', v_old -> x.key, 'new', x.value)) FROM jsonb_each(v_chg) x) END);
    RETURN jsonb_build_object('changed', true, 'created', v_op = 'create') || immo_gen_record(p_table, v_row, v_info);
END
$$;

-- Löschen: Recht, Geltungsbereich, Systemzeile; Fremdschlüsselsperren werden vom Aufrufer übersetzt (IMMO_IN_USE)
CREATE OR REPLACE FUNCTION immo_gen_delete(p_table text, p_key jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE
    v_info  jsonb := immo_gen_table_info(p_table);
    v_scope jsonb := immo_gen_require(v_info, 'delete');
    v_old   jsonb;
    v_casc  jsonb;
BEGIN
    v_old := immo_gen_fetch(p_table, p_key, v_scope, true);
    IF v_old IS NULL THEN
        PERFORM immo_raise('not_found', 'Datensatz nicht gefunden', jsonb_build_object('entity', p_table, 'id', p_key));
    END IF;
    IF COALESCE((v_old ->> 'is_system')::boolean, false) THEN
        PERFORM immo_raise('system_row', 'Systemzeilen lassen sich nicht löschen; sie können deaktiviert werden', jsonb_build_object('entity', p_table, 'id', p_key));
    END IF;
    SELECT COALESCE(jsonb_agg(c), '[]'::jsonb) INTO v_casc FROM jsonb_array_elements(immo_gen_child_counts(p_table, v_old)) c WHERE (c ->> 'cascade')::boolean AND (c ->> 'count')::bigint > 0;
    EXECUTE format('DELETE FROM %I t WHERE %s', p_table, immo_gen_key_pred(p_table, 't', p_key));
    PERFORM immo_gen_audit(p_table, 'delete', immo_gen_row_key(p_table, v_old), immo_gen_public_row(p_table, v_old, false) || jsonb_build_object('_cascaded', v_casc));
    RETURN jsonb_build_object('deleted', true, 'entity', p_table, 'key', immo_gen_row_key(p_table, v_old), 'cascaded', v_casc);
END
$$;

-- Zum Stichtag ändern (Tabellen mit valid_from und valid_to): die bisherige Zeile endet am Tag vor dem Stichtag, eine neue Zeile
-- mit den geänderten Werten beginnt am Stichtag und endet, wann die alte endete
CREATE OR REPLACE FUNCTION immo_gen_change_from(p_table text, p_key jsonb, p_on date, p_values jsonb, p_version text DEFAULT NULL) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE
    v_info   jsonb := immo_gen_table_info(p_table);
    v_scope  jsonb := immo_gen_require(v_info, 'update');
    v_cols   jsonb := immo_gen_colmap(p_table);
    v_old    jsonb;
    v_vals   jsonb;
    v_new    jsonb;
    v_row    jsonb;
    v_gen    text[];
    v_pk     text[] := immo_gen_pk_columns(p_table);
    v_list   text;
    v_expr   text;
    v_ok     integer;
    v_okey   jsonb;
    k        text;
    c        jsonb;
BEGIN
    IF NOT (jsonb_exists(v_cols, 'valid_from') AND jsonb_exists(v_cols, 'valid_to')) OR cardinality(v_pk) <> 1 OR (v_cols -> v_pk[1] ->> 'readonly')::boolean IS NOT TRUE THEN
        PERFORM immo_raise('param', 'Diese Entität kennt kein Ändern zum Stichtag', jsonb_build_object('field', 'entity'));
    END IF;
    IF p_on IS NULL THEN
        PERFORM immo_raise('param', 'Der Stichtag fehlt', jsonb_build_object('field', 'effective_on'));
    END IF;
    IF p_values IS NULL OR jsonb_typeof(p_values) <> 'object' THEN
        PERFORM immo_raise('param', 'Die Werte müssen ein Objekt sein', jsonb_build_object('field', 'values'));
    END IF;
    IF jsonb_exists(p_values, 'valid_from') OR jsonb_exists(p_values, 'valid_to') THEN
        PERFORM immo_raise('param', 'Der Zeitraum ergibt sich aus dem Stichtag', jsonb_build_object('field', CASE WHEN jsonb_exists(p_values, 'valid_from') THEN 'valid_from' ELSE 'valid_to' END));
    END IF;
    v_old := immo_gen_fetch(p_table, p_key, v_scope, true);
    IF v_old IS NULL THEN
        PERFORM immo_raise('not_found', 'Datensatz nicht gefunden', jsonb_build_object('entity', p_table, 'id', p_key));
    END IF;
    IF COALESCE((v_old ->> 'is_system')::boolean, false) THEN
        PERFORM immo_raise('system_row', 'Systemzeilen lassen sich nicht zum Stichtag ändern', jsonb_build_object('entity', p_table, 'id', p_key));
    END IF;
    IF p_version IS NOT NULL AND (v_old ->> 'updated_at') IS DISTINCT FROM p_version THEN
        PERFORM immo_raise('conflict', 'Der Datensatz wurde inzwischen geändert; bitte neu laden', jsonb_build_object('entity', p_table, 'id', p_key));
    END IF;
    IF p_on <= (v_old ->> 'valid_from')::date OR (v_old ->> 'valid_to' IS NOT NULL AND p_on > (v_old ->> 'valid_to')::date) THEN
        PERFORM immo_raise('param', 'Der Stichtag muss nach dem Beginn und innerhalb des Zeitraums der Zeile liegen', jsonb_build_object('field', 'effective_on', 'valid_from', v_old ->> 'valid_from', 'valid_to', v_old ->> 'valid_to'));
    END IF;
    v_vals := immo_gen_prepare_values(p_table, p_values, 'update', v_old, false);
    -- neue Zeile aus der alten: Schlüssel, Systemspalten und berechnete Spalten weglassen
    SELECT COALESCE(array_agg(a.attname::text), ARRAY[]::text[]) INTO v_gen FROM pg_attribute a WHERE a.attrelid = to_regclass(format('public.%I', p_table)) AND a.attnum > 0 AND NOT a.attisdropped AND a.attgenerated <> '';
    v_new := v_old;
    FOR k, c IN SELECT * FROM jsonb_each(v_cols) LOOP
        IF (c ->> 'readonly')::boolean OR (c ->> 'is_pk')::boolean THEN v_new := v_new - k; END IF;
    END LOOP;
    v_new := (v_new - v_gen - 'text_tsv') || v_vals || jsonb_build_object('valid_from', p_on, 'valid_to', v_old -> 'valid_to');
    -- alte Zeile schließen
    EXECUTE format('UPDATE %I t SET valid_to = $1 WHERE %s', p_table, immo_gen_key_pred(p_table, 't', p_key)) USING p_on - 1;
    SELECT string_agg(format('%I', x.key), ', ') INTO v_list FROM jsonb_each(v_new) x;
    EXECUTE format('INSERT INTO %1$I AS t (%2$s) SELECT %2$s FROM jsonb_populate_record(NULL::%1$I, $1) AS r RETURNING to_jsonb(t)', p_table, v_list) INTO v_row USING v_new;
    -- beide Zeilen im Geltungsbereich
    IF NOT (v_scope ->> 'all')::boolean THEN
        v_expr := immo_gen_scope_expr(p_table, 't');
        IF v_expr IS NOT NULL THEN
            EXECUTE format('SELECT 1 FROM %I t WHERE %s AND %s', p_table, immo_gen_key_pred(p_table, 't', immo_gen_row_key(p_table, v_row)), v_expr) INTO v_ok
                USING immo_gen_ids(v_scope, 'owners'), immo_gen_ids(v_scope, 'buildings'), immo_gen_ids(v_scope, 'plots');
            IF v_ok IS NULL THEN
                PERFORM immo_raise('forbidden', 'Der Datensatz würde außerhalb deines Zuständigkeitsbereichs liegen', jsonb_build_object('entity', p_table));
            END IF;
        END IF;
    END IF;
    v_okey := immo_gen_row_key(p_table, v_old);
    PERFORM immo_gen_audit(p_table, 'update', v_okey, jsonb_build_object('valid_to', jsonb_build_object('old', v_old -> 'valid_to', 'new', p_on - 1), '_change_from', p_on));
    PERFORM immo_gen_audit(p_table, 'insert', immo_gen_row_key(p_table, v_row), v_vals || jsonb_build_object('valid_from', p_on, '_predecessor', v_okey));
    RETURN jsonb_build_object('changed', true, 'effective_on', p_on, 'old_key', v_okey, 'old_valid_to', p_on - 1) || immo_gen_record(p_table, v_row, v_info);
END
$$;

-- G  Metadaten: Verzeichnis und Feldbeschreibung ----------------------------------------------------------------------------

-- Vorgabewert einer Spalte als jsonb (nur einfache Literale; Funktionen wie now() und Folgen ergeben NULL)
CREATE OR REPLACE FUNCTION immo_gen_default_json(p_expr text, p_kind text) RETURNS jsonb LANGUAGE sql IMMUTABLE AS $$
    SELECT CASE
        WHEN p_expr IS NULL THEN NULL
        WHEN p_expr IN ('true', 'false') THEN to_jsonb(p_expr::boolean)
        WHEN p_expr ~ '^-?[0-9]+(\.[0-9]+)?$' THEN to_jsonb(p_expr::numeric)
        WHEN p_expr ~ '^''[^'']*''::[a-z ]+$' AND p_kind IN ('text', 'longtext', 'choice') THEN to_jsonb(substring(p_expr from '^''([^'']*)'''))
        ELSE NULL END
$$;

-- Bezeichnung einer Spalte: Anfang des Spaltenkommentars (bis zum ersten Trenner), sonst aus dem Spaltennamen
CREATE OR REPLACE FUNCTION immo_gen_column_label(p_name text, p_comment text) RETURNS text LANGUAGE sql IMMUTABLE AS $$
    SELECT COALESCE(NULLIF(left(btrim(regexp_replace(COALESCE(p_comment, ''), '\s*([;(:]|\. |, ).*$', '')), 60), ''),
                    initcap(replace(regexp_replace(p_name, '_(code|id)$', ''), '_', ' ')))
$$;

-- Feldbeschreibung einer Tabelle (benutzerunabhängig, stabil); Katalogoptionen stehen getrennt in immo_gen_catalog_options
CREATE OR REPLACE FUNCTION immo_gen_meta(p_table text) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
DECLARE
    v_info   jsonb := immo_gen_table_info(p_table);
    v_cols   jsonb;
    v_pk     text[] := immo_gen_pk_columns(p_table);
    v_et     entity_types_immo%ROWTYPE;
    v_desc   text := NULLIF(btrim(regexp_replace(COALESCE(obj_description(to_regclass(format('public.%I', p_table)), 'pg_class'), ''), '^Immo[^:]*:\s*', '')), '');
    v_children jsonb;
    v_names  text[];
    v_checks jsonb;
    v_ext    jsonb;
    v_comp   jsonb;
BEGIN
    SELECT * INTO v_et FROM entity_types_immo e WHERE e.table_name = p_table AND COALESCE(e.pk_column, 'id') = 'id' ORDER BY e.sort LIMIT 1;
    -- Tabellenregeln (CHECK): num_nonnulls(a, b) >= 1 heißt "mindestens eines von"; andere Regeln nennen nur ihre Spalten
    SELECT COALESCE(jsonb_agg(jsonb_build_object('name', k.conname, 'columns', to_jsonb(k.cols),
               'kind', CASE WHEN k.m[2] = '>=' AND k.m[3] = '1' THEN 'one_of' WHEN k.m[2] = '=' AND k.m[3] = '1' THEN 'exactly_one' WHEN k.m[2] = '<=' AND k.m[3] = '1' THEN 'at_most_one' ELSE 'check' END) ORDER BY k.conname), '[]'::jsonb)
      INTO v_checks FROM (
        SELECT c2.conname::text AS conname, regexp_match(pg_get_constraintdef(c2.oid), 'num_nonnulls\(([^)]*)\)\)? *(>=|=|<=) *([0-9]+)') AS m,
               CASE WHEN pg_get_constraintdef(c2.oid) ~ 'num_nonnulls\(' THEN ARRAY(SELECT btrim(x) FROM unnest(string_to_array((regexp_match(pg_get_constraintdef(c2.oid), 'num_nonnulls\(([^)]*)\)'))[1], ',')) x)
                    ELSE ARRAY(SELECT a.attname::text FROM unnest(c2.conkey) u(n) JOIN pg_attribute a ON a.attrelid = c2.conrelid AND a.attnum = u.n) END AS cols
          FROM pg_constraint c2 WHERE c2.conrelid = to_regclass(format('public.%I', p_table)) AND c2.contype = 'c') k
     WHERE cardinality(k.cols) > 0;
    SELECT COALESCE(jsonb_agg(jsonb_strip_nulls(jsonb_build_object(
               'name', c.name, 'kind', c.kind, 'label', immo_gen_column_label(c.name, c.comment), 'help', c.comment,
               'required', c.not_null AND NOT c.has_default AND NOT c.readonly AND NOT c.is_generated AND NOT (c.name = 'valid_from' AND c.kind = 'date'),
               'readonly', c.readonly OR c.is_generated, 'is_key', c.is_pk, 'sensitive', c.sensitive,
               'max_length', c.max_length, 'scale', c.num_scale,
               'default', immo_gen_default_json(c.default_expr, c.kind),
               'default_today', (c.name = 'valid_from' AND c.kind = 'date') OR (c.default_expr ~* '^(CURRENT_DATE|now\(\))' AND c.kind IN ('date', 'datetime')),
               'item_kind', CASE WHEN c.kind = 'list' THEN 'text' END,
               'ref', CASE WHEN c.fk_table IS NOT NULL THEN jsonb_build_object('entity', c.fk_table, 'column', c.fk_column, 'type', CASE WHEN c.ref_is_catalog THEN 'catalog' ELSE 'record' END,
                                                                               'search_action', 'entityLookup') END)) ORDER BY c.ord), '[]'::jsonb)
      INTO v_cols FROM immo_gen_columns(p_table) c;
    -- zusammengesetzte Verweise (mehrere Spalten zeigen gemeinsam auf einen Datensatz, z. B. Vorlage und Version)
    SELECT COALESCE(jsonb_agg(jsonb_build_object('columns', x.cols, 'entity', x.ref, 'ref_columns', x.refcols) ORDER BY x.conname), '[]'::jsonb) INTO v_comp FROM (
        SELECT k.conname::text AS conname, c2.relname::text AS ref,
               ARRAY(SELECT a.attname::text FROM unnest(k.conkey) WITH ORDINALITY u(n, o) JOIN pg_attribute a ON a.attrelid = k.conrelid AND a.attnum = u.n ORDER BY u.o) AS cols,
               ARRAY(SELECT a.attname::text FROM unnest(k.confkey) WITH ORDINALITY u(n, o) JOIN pg_attribute a ON a.attrelid = k.confrelid AND a.attnum = u.n ORDER BY u.o) AS refcols
          FROM pg_constraint k JOIN pg_class c2 ON c2.oid = k.confrelid AND c2.relnamespace = 'public'::regnamespace AND c2.relname LIKE '%\_immo'
         WHERE k.contype = 'f' AND k.conrelid = to_regclass(format('public.%I', p_table)) AND cardinality(k.conkey) > 1) x;
    -- Verweise auf Tabellen des ERP-Kerns: Auswahl über entityLookup mit dem Tabellennamen des Kerns
    SELECT COALESCE(jsonb_object_agg(a.attname::text, c2.relname::text), '{}'::jsonb) INTO v_ext
      FROM pg_constraint k JOIN pg_attribute a ON a.attrelid = k.conrelid AND a.attnum = k.conkey[1]
      JOIN pg_class c2 ON c2.oid = k.confrelid AND c2.relnamespace = 'public'::regnamespace
     WHERE k.contype = 'f' AND k.conrelid = to_regclass(format('public.%I', p_table)) AND cardinality(k.conkey) = 1
       AND c2.relname IN (SELECT x.tbl FROM immo_gen_external_tables() x);
    IF v_ext <> '{}'::jsonb THEN
        SELECT jsonb_agg(CASE WHEN jsonb_exists(v_ext, e ->> 'name')
                              THEN (e - 'kind') || jsonb_build_object('kind', 'reference', 'ref', jsonb_build_object('entity', v_ext ->> (e ->> 'name'), 'column', 'id', 'type', 'external', 'search_action', 'entityLookup'))
                              ELSE e END ORDER BY o) INTO v_cols FROM jsonb_array_elements(v_cols) WITH ORDINALITY x(e, o);
    END IF;
    SELECT COALESCE(jsonb_agg(jsonb_build_object('entity', r.child, 'name', immo_gen_table_name(r.child), 'column', r.col, 'cascade', r.cascade, 'required', r.required) ORDER BY r.child, r.col), '[]'::jsonb)
      INTO v_children FROM immo_gen_referrers(p_table) r WHERE NOT immo_gen_is_catalog(p_table) AND r.child <> p_table;
    RETURN jsonb_build_object(
        'entity', p_table, 'entity_type', v_et.code, 'name', immo_gen_table_name(p_table), 'description', v_desc,
        'area', v_info ->> 'area', 'catalog', (v_info ->> 'catalog')::boolean, 'creatable', (v_info ->> 'creatable')::boolean,
        'key', to_jsonb(v_pk), 'has_validity', jsonb_path_exists(v_cols, '$[*] ? (@.name == "valid_from")') AND jsonb_path_exists(v_cols, '$[*] ? (@.name == "valid_to")'),
        'readonly', (v_info ->> 'readonly')::boolean, 'actions', jsonb_build_object('read', v_info ->> 'read', 'write', v_info ->> 'write', 'delete', v_info ->> 'delete'),
        'columns', v_cols, 'list_columns', to_jsonb(immo_gen_list_columns(p_table)), 'search_columns', to_jsonb(immo_gen_search_columns(p_table)),
        'children', v_children, 'parent', immo_gen_parent(p_table), 'checks', v_checks, 'composite_refs', v_comp,
        'attachments', CASE WHEN v_et.code IS NULL THEN '{}'::jsonb ELSE jsonb_build_object('entity_type', v_et.code, 'documents', v_et.allow_documents, 'notes', v_et.allow_notes,
                                'deadlines', v_et.allow_deadlines, 'communications', v_et.allow_communications, 'ai', v_et.allow_ai, 'clarifications', true, 'compliance', true) END);
END
$$;

-- Optionen der Katalog-Spalten einer Tabelle: nur Kataloge bis 100 Zeilen werden mitgeliefert (sonst Suche über entityLookup)
CREATE OR REPLACE FUNCTION immo_gen_catalog_options(p_table text) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
DECLARE
    r      record;
    v_out  jsonb := '{}'::jsonb;
    v_n    bigint;
    v_opts jsonb;
    v_cols jsonb;
    v_act  text;
    v_ord  text;
    v_lab  text;
BEGIN
    FOR r IN SELECT DISTINCT c.fk_table FROM immo_gen_columns(p_table) c WHERE c.ref_is_catalog LOOP
        EXECUTE format('SELECT count(*) FROM %I', r.fk_table) INTO v_n;
        IF v_n > 100 THEN
            v_out := v_out || jsonb_build_object(r.fk_table, jsonb_build_object('lookup', true, 'count', v_n));
            CONTINUE;
        END IF;
        v_cols := immo_gen_colmap(r.fk_table);
        v_act := CASE WHEN jsonb_exists(v_cols, 'active') THEN 't.active' ELSE 'true' END;
        v_ord := CASE WHEN jsonb_exists(v_cols, 'sort') THEN 't.sort, ' ELSE '' END;
        v_lab := CASE WHEN jsonb_exists(v_cols, 'name') THEN 't.name::text' ELSE 't.code::text' END;
        EXECUTE format('SELECT COALESCE(jsonb_agg(jsonb_build_object(''value'', t.code, ''label'', %s, ''active'', %s) ORDER BY %s t.code), ''[]''::jsonb) FROM %I t', v_lab, v_act, v_ord, r.fk_table) INTO v_opts;
        v_out := v_out || jsonb_build_object(r.fk_table, jsonb_build_object('lookup', false, 'options', v_opts));
    END LOOP;
    RETURN v_out;
END
$$;

-- Rechte-Landkarte des Benutzers: je Aktion "irgendein Bereich" und "uneingeschränkter Bereich" (letzteres nur für Schreibaktionen)
CREATE OR REPLACE FUNCTION immo_gen_can_map(p_employee integer DEFAULT NULL) RETURNS jsonb LANGUAGE sql STABLE AS $$
    WITH e AS (SELECT COALESCE(p_employee, immo_current_employee()) AS emp),
         w AS (SELECT DISTINCT x.act FROM (SELECT r.write_action AS act FROM immo_gen_rules() r UNION SELECT 'masterdata.write' UNION SELECT 'masterdata.delete') x)
    SELECT jsonb_build_object(
        'any', (SELECT COALESCE(jsonb_object_agg(a.code, immo_user_can(e.emp, a.code)), '{}'::jsonb) FROM permission_actions_immo a, e WHERE a.active),
        'global', (SELECT COALESCE(jsonb_object_agg(w.act, (immo_gen_user_scope(w.act, e.emp) ->> 'all')::boolean), '{}'::jsonb) FROM w, e))
$$;

-- Verzeichnis aller bedienbaren Entitäten mit Bereich, Katalog-Kennzeichen, Eltern, Rechten des Benutzers (eine Abfrage für alle Tabellen)
-- p_only_allowed: nur lesbare Entitäten; p_slim: ohne Beschreibung
CREATE OR REPLACE FUNCTION immo_gen_directory(p_only_allowed boolean DEFAULT true, p_slim boolean DEFAULT false) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
DECLARE
    v_can   jsonb := immo_gen_can_map();
    v_ro    text[] := immo_gen_readonly_tables();
    v_rows  jsonb;
BEGIN
    WITH tbl AS (
        SELECT c.relname::text AS t, c.oid, regexp_replace(c.relname, '_immo$', '') AS short, obj_description(c.oid, 'pg_class') AS cmt FROM pg_class c
         WHERE c.relkind IN ('r', 'p') AND c.relnamespace = 'public'::regnamespace AND c.relname LIKE '%\_immo' AND c.relname <> ALL (immo_gen_hidden_tables())),
    cat AS (
        SELECT k.conrelid AS oid FROM pg_constraint k JOIN pg_attribute a ON a.attrelid = k.conrelid AND a.attnum = k.conkey[1]
         WHERE k.contype = 'p' AND cardinality(k.conkey) = 1 AND a.attname = 'code'),
    par AS (
        SELECT DISTINCT ON (k.conrelid) k.conrelid AS oid, pc.relname::text AS parent, a.attname::text AS col
          FROM pg_constraint k JOIN pg_class pc ON pc.oid = k.confrelid AND pc.relname LIKE '%\_immo' JOIN pg_attribute a ON a.attrelid = k.conrelid AND a.attnum = k.conkey[1]
         WHERE k.contype = 'f' AND cardinality(k.conkey) = 1 AND k.confdeltype = 'c' AND a.attnotnull AND k.confrelid <> k.conrelid AND k.confrelid NOT IN (SELECT oid FROM cat)
         ORDER BY k.conrelid, k.conkey[1]),
    nopk AS (
        SELECT c.oid FROM pg_class c WHERE c.relkind IN ('r', 'p') AND c.relnamespace = 'public'::regnamespace AND c.relname LIKE '%\_immo'
           AND NOT EXISTS (SELECT 1 FROM pg_constraint k WHERE k.conrelid = c.oid AND k.contype = 'p')),
    blocked AS (
        SELECT c.oid FROM pg_class c WHERE c.relnamespace = 'public'::regnamespace AND c.relname = ANY (immo_gen_no_create_tables())
        UNION
        SELECT DISTINCT a.attrelid AS oid FROM pg_attribute a JOIN pg_class c ON c.oid = a.attrelid AND c.relnamespace = 'public'::regnamespace AND c.relname LIKE '%\_immo'
         WHERE a.attnum > 0 AND NOT a.attisdropped AND a.attnotnull AND NOT a.atthasdef AND a.attidentity = '' AND a.attgenerated = ''
           AND (immo_gen_is_hidden_column(a.attname::text, format_type(a.atttypid, NULL)) OR immo_gen_is_system_column(a.attname::text))),
    et AS (
        SELECT DISTINCT ON (e.table_name) e.table_name, e.code, e.name FROM entity_types_immo e WHERE COALESCE(e.pk_column, 'id') = 'id' ORDER BY e.table_name, e.sort),
    x AS (
        SELECT t.t, t.cmt, (t.oid IN (SELECT oid FROM cat)) AS is_cat, par.parent, par.col, et.code AS et_code,
               COALESCE(et.name, NULLIF(left(btrim(regexp_replace(regexp_replace(COALESCE(t.cmt, ''), '^Immo[^:]*:\s*', ''), '\s*([;(]|\. |, ).*$', '')), 80), ''), replace(t.short, '_', ' ')) AS nm,
               COALESCE(rr.area_code, 'other') AS area, COALESCE(rr.read_action, 'masterdata.read') AS rd, COALESCE(rr.write_action, 'masterdata.write') AS wr,
               (t.t = ANY (v_ro) OR t.oid IN (SELECT oid FROM nopk)) AS ro, (t.oid NOT IN (SELECT oid FROM blocked)) AS creatable
          FROM tbl t LEFT JOIN par ON par.oid = t.oid LEFT JOIN et ON et.table_name = t.t
          LEFT JOIN LATERAL (SELECT r.area_code, r.read_action, r.write_action FROM immo_gen_rules() r WHERE t.short ~ r.rx ORDER BY r.ord LIMIT 1) rr ON true),
    y AS (
        SELECT x.*, CASE WHEN x.area = 'master' THEN 'masterdata.delete' ELSE x.wr END AS del FROM x),
    z AS (
        SELECT y.*, COALESCE((v_can -> 'any' ->> y.rd)::boolean, false) AS can_read,
               NOT y.ro AND COALESCE((v_can -> 'any' ->> y.wr)::boolean, false) AND (NOT y.is_cat OR COALESCE((v_can -> 'global' ->> y.wr)::boolean, false)) AS can_write,
               NOT y.ro AND COALESCE((v_can -> 'any' ->> y.del)::boolean, false) AND (NOT y.is_cat OR COALESCE((v_can -> 'global' ->> y.del)::boolean, false)) AS can_delete
          FROM y)
    SELECT COALESCE(jsonb_agg(jsonb_strip_nulls(jsonb_build_object(
               'entity', z.t, 'entity_type', z.et_code, 'name', z.nm, 'area', z.area, 'catalog', z.is_cat, 'readonly', z.ro,
               'parent', z.parent, 'parent_column', z.col, 'is_child', z.parent IS NOT NULL,
               'description', CASE WHEN p_slim THEN NULL ELSE NULLIF(left(btrim(regexp_replace(COALESCE(z.cmt, ''), '^Immo[^:]*:\s*', '')), 400), '') END,
               'access', jsonb_build_object('read', z.can_read, 'create', z.can_write AND z.creatable, 'update', z.can_write, 'delete', z.can_delete)))
               ORDER BY ar.sort, z.is_cat, z.nm, z.t), '[]'::jsonb)
      INTO v_rows FROM z JOIN immo_gen_areas() ar ON ar.code = z.area WHERE z.can_read OR NOT p_only_allowed;
    RETURN v_rows;
END
$$;

-- H  Zähler und Suche (intern) ---------------------------------------------------------------------------------------------

-- Zahl der Zeilen einer Tabelle, die eine feste (interne) Bedingung erfüllen, im Geltungsbereich des Benutzers; NULL bei fehlender Tabelle oder Recht
CREATE OR REPLACE FUNCTION immo_gen_scoped_count(p_table text, p_cond text) RETURNS bigint LANGUAGE plpgsql STABLE AS $$
DECLARE
    v_info  jsonb;
    v_scope jsonb;
    v_expr  text;
    v_n     bigint;
BEGIN
    IF to_regclass(format('public.%I', p_table)) IS NULL THEN RETURN NULL; END IF;
    v_info := immo_gen_table_info(p_table);
    IF NOT immo_user_can(immo_current_employee(), v_info ->> 'read') THEN RETURN NULL; END IF;
    v_scope := immo_gen_user_scope(v_info ->> 'read');
    v_expr := immo_gen_row_expr(p_table, 't', v_scope);
    EXECUTE format('SELECT count(*) FROM %I t WHERE (%s)%s', p_table, p_cond, CASE WHEN v_expr IS NOT NULL THEN ' AND ' || v_expr ELSE '' END) INTO v_n
        USING immo_gen_ids(v_scope, 'owners'), immo_gen_ids(v_scope, 'buildings'), immo_gen_ids(v_scope, 'plots');
    RETURN v_n;
EXCEPTION WHEN OTHERS THEN
    RETURN NULL;
END
$$;

-- Zähler fürs Dashboard; jede Quelle fehlertolerant (fehlt sie oder schlägt sie fehl, steht null)
CREATE OR REPLACE FUNCTION immo_gen_counters() RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
DECLARE
    v_today jsonb;
    v_items integer;
    v_over  integer;
BEGIN
    BEGIN
        IF to_regprocedure('immo_process_today(jsonb)') IS NOT NULL THEN
            EXECUTE 'SELECT immo_process_today($1)' INTO v_today USING '{"limit":1000}'::jsonb;
            v_items := jsonb_array_length(COALESCE(v_today -> 'items', '[]'::jsonb));
            v_over := NULLIF(v_today ->> 'overdue', '')::integer;
        END IF;
    EXCEPTION WHEN OTHERS THEN
        v_items := NULL; v_over := NULL;
    END;
    RETURN jsonb_build_object(
        -- gleiche Quelle wie die Liste der Klärungspunkte (aktiv = offen oder fällig zurückgestellt, Eigentümer über die Sache abgeleitet); NULL ohne Leserecht
        'open_clarifications', CASE WHEN immo_gen_scoped_count('clarifications_immo', 'false') IS NULL THEN NULL ELSE immo_p9e_clar_count(NULL, false) END,
        'open_clarifications_by_owner', CASE WHEN immo_gen_scoped_count('clarifications_immo', 'false') IS NULL THEN NULL ELSE immo_p9e_clar_count_by_owner() END,
        'process_steps_today', v_items,
        'process_steps_overdue', v_over,
        'open_findings', immo_gen_scoped_count('compliance_findings_immo', 't.severity_code <> ''info'' AND t.rule_id NOT IN (SELECT r.id FROM compliance_rules_immo r WHERE r.code = ''CLARIFICATION-BLOCKS-ENTITY'') AND t.status_code IN (SELECT s.code FROM compliance_finding_statuses_immo s WHERE s.counts_as_open)'),
        'blocking_findings', immo_gen_scoped_count('compliance_findings_immo', 't.severity_code = ''blocking'' AND t.rule_id NOT IN (SELECT r.id FROM compliance_rules_immo r WHERE r.code = ''CLARIFICATION-BLOCKS-ENTITY'') AND t.status_code IN (SELECT s.code FROM compliance_finding_statuses_immo s WHERE s.counts_as_open)'),
        'deadlines_due', immo_gen_scoped_count('deadlines_immo', 't.status_code IN (SELECT s.code FROM deadline_statuses_immo s WHERE s.is_open) AND t.due_on <= CURRENT_DATE + 7'),
        'deadlines_overdue', immo_gen_scoped_count('deadlines_immo', 't.status_code IN (SELECT s.code FROM deadline_statuses_immo s WHERE s.is_open) AND t.due_on < CURRENT_DATE'));
END
$$;

-- I  API-Aktionen (jsonb nach jsonb, über immo_api) --------------------------------------------------------------------------

-- Verzeichnis aller bedienbaren Entitäten: {only_allowed?, slim?, known_version?}
CREATE OR REPLACE FUNCTION immo_api_meta_entities(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE
    v_dir  jsonb;
    v_ver  text;
    v_d text; v_c text; v_k text; v_t text;
BEGIN
    p := immo_gen_payload(p);
    PERFORM immo_require_user();
    v_dir := immo_gen_directory(immo_pj_bool(p, 'only_allowed', true), immo_pj_bool(p, 'slim', false));
    v_ver := md5((SELECT COALESCE(jsonb_agg(e - 'access' ORDER BY ord), '[]'::jsonb) FROM jsonb_array_elements(v_dir) WITH ORDINALITY x(e, ord))::text);
    IF immo_pj_text(p, 'known_version') = v_ver THEN
        RETURN immo_ok(jsonb_build_object('version', v_ver, 'unchanged', true, 'access', (SELECT jsonb_object_agg(e ->> 'entity', e -> 'access') FROM jsonb_array_elements(v_dir) e)));
    END IF;
    RETURN immo_ok(jsonb_build_object('version', v_ver, 'unchanged', false,
        'areas', (SELECT jsonb_agg(jsonb_build_object('code', a.code, 'name', a.name, 'sort', a.sort) ORDER BY a.sort) FROM immo_gen_areas() a),
        'entities', v_dir));
EXCEPTION WHEN OTHERS THEN
    GET STACKED DIAGNOSTICS v_d = PG_EXCEPTION_DETAIL, v_c = COLUMN_NAME, v_k = CONSTRAINT_NAME, v_t = TABLE_NAME;
    PERFORM immo_gen_translate_error(SQLSTATE, SQLERRM, v_d, v_c, v_k, v_t, 'read', NULL);
    RETURN NULL;
END
$$;

-- Feldbeschreibung einer Entität: {entity, known_version?}; stabil, mit Versionskennung (Optionen der Kataloge getrennt und immer frisch)
CREATE OR REPLACE FUNCTION immo_api_meta_entity(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE
    v_table text;
    v_info  jsonb;
    v_meta  jsonb;
    v_ver   text;
    v_can   jsonb;
    v_access jsonb;
    v_d text; v_c text; v_k text; v_t text;
BEGIN
    p := immo_gen_payload(p);
    v_table := immo_gen_resolve(p ->> 'entity');
    v_info := immo_gen_table_info(v_table);
    PERFORM immo_gen_require(v_info, 'read');
    v_can := immo_gen_can_map();
    v_access := jsonb_build_object('read', true,
        'create', NOT (v_info ->> 'readonly')::boolean AND (v_info ->> 'creatable')::boolean AND COALESCE((v_can -> 'any' ->> (v_info ->> 'write'))::boolean, false) AND (NOT (v_info ->> 'catalog')::boolean OR COALESCE((v_can -> 'global' ->> (v_info ->> 'write'))::boolean, false)),
        'delete', NOT (v_info ->> 'readonly')::boolean AND COALESCE((v_can -> 'any' ->> (v_info ->> 'delete'))::boolean, false) AND (NOT (v_info ->> 'catalog')::boolean OR COALESCE((v_can -> 'global' ->> (v_info ->> 'delete'))::boolean, false)));
    v_access := v_access || jsonb_build_object('update', NOT (v_info ->> 'readonly')::boolean AND COALESCE((v_can -> 'any' ->> (v_info ->> 'write'))::boolean, false) AND (NOT (v_info ->> 'catalog')::boolean OR COALESCE((v_can -> 'global' ->> (v_info ->> 'write'))::boolean, false)), 'sensitive', immo_gen_can_sensitive());
    v_meta := immo_gen_meta(v_table);
    v_ver := md5(v_meta::text);
    IF immo_pj_text(p, 'known_version') = v_ver THEN
        RETURN immo_ok(jsonb_build_object('version', v_ver, 'unchanged', true, 'access', v_access, 'options', immo_gen_catalog_options(v_table)));
    END IF;
    RETURN immo_ok(jsonb_build_object('version', v_ver, 'unchanged', false, 'meta', v_meta, 'access', v_access, 'options', immo_gen_catalog_options(v_table)));
EXCEPTION WHEN OTHERS THEN
    GET STACKED DIAGNOSTICS v_d = PG_EXCEPTION_DETAIL, v_c = COLUMN_NAME, v_k = CONSTRAINT_NAME, v_t = TABLE_NAME;
    PERFORM immo_gen_translate_error(SQLSTATE, SQLERRM, v_d, v_c, v_k, v_t, 'read', v_table);
    RETURN NULL;
END
$$;

-- Liste: {entity, filter?, search?, sort?, limit?, offset?, on_date?, columns?}
CREATE OR REPLACE FUNCTION immo_api_entity_list(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE
    v_table text;
    v_info  jsonb;
    v_scope jsonb;
    v_d text; v_c text; v_k text; v_t text;
BEGIN
    p := immo_gen_payload(p);
    v_table := immo_gen_resolve(p ->> 'entity');
    v_info := immo_gen_table_info(v_table);
    v_scope := immo_gen_require(v_info, 'read');
    RETURN immo_ok(immo_gen_list(v_table, p, v_scope));
EXCEPTION WHEN OTHERS THEN
    GET STACKED DIAGNOSTICS v_d = PG_EXCEPTION_DETAIL, v_c = COLUMN_NAME, v_k = CONSTRAINT_NAME, v_t = TABLE_NAME;
    PERFORM immo_gen_translate_error(SQLSTATE, SQLERRM, v_d, v_c, v_k, v_t, 'read', v_table);
    RETURN NULL;
END
$$;

-- Ein Datensatz: {entity, id}; id ist die Zahl oder der Text des Schlüssels, bei zusammengesetztem Schlüssel ein Objekt
CREATE OR REPLACE FUNCTION immo_api_entity_get(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE
    v_table text;
    v_info  jsonb;
    v_scope jsonb;
    v_row   jsonb;
    v_d text; v_c text; v_k text; v_t text;
BEGIN
    p := immo_gen_payload(p);
    v_table := immo_gen_resolve(p ->> 'entity');
    v_info := immo_gen_table_info(v_table);
    v_scope := immo_gen_require(v_info, 'read');
    v_row := immo_gen_fetch(v_table, p -> 'id', v_scope);
    IF v_row IS NULL THEN
        PERFORM immo_raise('not_found', 'Datensatz nicht gefunden', jsonb_build_object('entity', v_table, 'id', p -> 'id'));
    END IF;
    RETURN immo_ok(immo_gen_record(v_table, v_row, v_info));
EXCEPTION WHEN OTHERS THEN
    GET STACKED DIAGNOSTICS v_d = PG_EXCEPTION_DETAIL, v_c = COLUMN_NAME, v_k = CONSTRAINT_NAME, v_t = TABLE_NAME;
    PERFORM immo_gen_translate_error(SQLSTATE, SQLERRM, v_d, v_c, v_k, v_t, 'read', v_table);
    RETURN NULL;
END
$$;

-- Auswahl für Verweisfelder: {entity, search?, limit?, ids?, include_inactive?}
CREATE OR REPLACE FUNCTION immo_api_entity_lookup(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE
    v_table text;
    v_info  jsonb;
    v_scope jsonb;
    v_d text; v_c text; v_k text; v_t text;
BEGIN
    p := immo_gen_payload(p);
    IF EXISTS (SELECT 1 FROM immo_gen_external_tables() x WHERE x.tbl = lower(btrim(COALESCE(p ->> 'entity', '')))) THEN
        RETURN immo_ok(immo_gen_external_lookup(lower(btrim(p ->> 'entity')), p));
    END IF;
    v_table := immo_gen_resolve(p ->> 'entity');
    v_info := immo_gen_table_info(v_table);
    v_scope := immo_gen_require(v_info, 'read');
    RETURN immo_ok(immo_gen_lookup(v_table, p, v_scope));
EXCEPTION WHEN OTHERS THEN
    GET STACKED DIAGNOSTICS v_d = PG_EXCEPTION_DETAIL, v_c = COLUMN_NAME, v_k = CONSTRAINT_NAME, v_t = TABLE_NAME;
    PERFORM immo_gen_translate_error(SQLSTATE, SQLERRM, v_d, v_c, v_k, v_t, 'read', v_table);
    RETURN NULL;
END
$$;

-- Anlegen (ohne id) oder Ändern (mit id): {entity, id?, values, version?}
CREATE OR REPLACE FUNCTION immo_api_entity_save(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE
    v_table text;
    v_d text; v_c text; v_k text; v_t text;
BEGIN
    p := immo_gen_payload(p);
    v_table := immo_gen_resolve(p ->> 'entity');
    RETURN immo_ok(immo_gen_save(v_table, p -> 'id', p -> 'values', immo_pj_text(p, 'version')));
EXCEPTION WHEN OTHERS THEN
    GET STACKED DIAGNOSTICS v_d = PG_EXCEPTION_DETAIL, v_c = COLUMN_NAME, v_k = CONSTRAINT_NAME, v_t = TABLE_NAME;
    PERFORM immo_gen_translate_error(SQLSTATE, SQLERRM, v_d, v_c, v_k, v_t, 'save', v_table);
    RETURN NULL;
END
$$;

-- Löschen: {entity, id}
CREATE OR REPLACE FUNCTION immo_api_entity_delete(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE
    v_table text;
    v_d text; v_c text; v_k text; v_t text;
BEGIN
    p := immo_gen_payload(p);
    v_table := immo_gen_resolve(p ->> 'entity');
    RETURN immo_ok(immo_gen_delete(v_table, p -> 'id'));
EXCEPTION WHEN OTHERS THEN
    GET STACKED DIAGNOSTICS v_d = PG_EXCEPTION_DETAIL, v_c = COLUMN_NAME, v_k = CONSTRAINT_NAME, v_t = TABLE_NAME;
    PERFORM immo_gen_translate_error(SQLSTATE, SQLERRM, v_d, v_c, v_k, v_t, 'delete', v_table);
    RETURN NULL;
END
$$;

-- Zum Stichtag ändern: {entity, id, effective_on, values, version?}
CREATE OR REPLACE FUNCTION immo_api_entity_change_from(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE
    v_table text;
    v_d text; v_c text; v_k text; v_t text;
BEGIN
    p := immo_gen_payload(p);
    v_table := immo_gen_resolve(p ->> 'entity');
    RETURN immo_ok(immo_gen_change_from(v_table, p -> 'id', immo_pj_date(p, 'effective_on'), p -> 'values', immo_pj_text(p, 'version')));
EXCEPTION WHEN OTHERS THEN
    GET STACKED DIAGNOSTICS v_d = PG_EXCEPTION_DETAIL, v_c = COLUMN_NAME, v_k = CONSTRAINT_NAME, v_t = TABLE_NAME;
    PERFORM immo_gen_translate_error(SQLSTATE, SQLERRM, v_d, v_c, v_k, v_t, 'save', v_table);
    RETURN NULL;
END
$$;

-- Dokumentdatei zum Ausliefern: {document_id, access?}; Recht document.read und Geltungsbereich (Eigentümer des Dokuments), Zugriffsprotokoll.
-- Liefert nur, was PHP zum Ausliefern braucht (Ablagepfad relativ, Prüfsumme, Name, Typ); der Pfad kommt nie vom Aufrufer.
CREATE OR REPLACE FUNCTION immo_api_document_file(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE
    v_info  jsonb;
    v_scope jsonb;
    v_row   jsonb;
    v_id    jsonb;
    v_act   text;
    v_d text; v_c text; v_k text; v_t text;
BEGIN
    p := immo_gen_payload(p);
    v_info := immo_gen_table_info('documents_immo');
    v_scope := immo_gen_require(v_info, 'read');
    v_id := p -> 'document_id';
    v_row := immo_gen_fetch('documents_immo', v_id, v_scope);
    IF v_row IS NULL OR v_row ->> 'deleted_at' IS NOT NULL OR NULLIF(v_row ->> 'stored_path', '') IS NULL THEN
        PERFORM immo_raise('not_found', 'Dokument nicht gefunden', jsonb_build_object('entity', 'documents_immo', 'id', v_id));
    END IF;
    v_act := CASE WHEN immo_pj_text(p, 'access') = 'view' THEN 'view' ELSE 'download' END;
    IF to_regprocedure('immo_doc_log(integer,text,text,text,text,bigint,integer)') IS NOT NULL THEN
        PERFORM immo_doc_log((v_row ->> 'id')::integer, v_act, 'ok', NULL);
    END IF;
    RETURN immo_ok(jsonb_build_object('document', jsonb_build_object('id', v_row -> 'id', 'original_name', v_row ->> 'original_name', 'title', v_row ->> 'title',
        'mime_type', v_row ->> 'mime_type', 'stored_path', v_row ->> 'stored_path', 'file_hash', v_row ->> 'file_hash', 'file_size', v_row -> 'file_size')));
EXCEPTION WHEN OTHERS THEN
    GET STACKED DIAGNOSTICS v_d = PG_EXCEPTION_DETAIL, v_c = COLUMN_NAME, v_k = CONSTRAINT_NAME, v_t = TABLE_NAME;
    PERFORM immo_gen_translate_error(SQLSTATE, SQLERRM, v_d, v_c, v_k, v_t, 'read', 'documents_immo');
    RETURN NULL;
END
$$;

-- Globale Suche über Personen, Eigentümer, Grundstücke, Häuser, Einheiten, Verträge, Zähler, Dokumente, Vorgänge und Fristen: {text, limit?, types?}
CREATE OR REPLACE FUNCTION immo_api_search(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE
    v_text  text;
    v_lim   integer;
    v_types text[];
    v_emp   integer;
    r       record;
    v_info  jsonb;
    v_res   jsonb;
    v_items jsonb := '[]'::jsonb;
    v_groups jsonb := '[]'::jsonb;
    v_et    text;
    v_d text; v_c text; v_k text; v_t text;
BEGIN
    p := immo_gen_payload(p);
    v_emp := immo_require_user();
    v_text := immo_pj_text(p, 'text');
    v_lim := LEAST(GREATEST(COALESCE(immo_pj_int(p, 'limit'), 5), 1), 20);
    v_types := CASE WHEN p -> 'types' IS NULL OR jsonb_typeof(p -> 'types') = 'null' THEN NULL ELSE immo_pj_texts(p, 'types') END;
    IF v_text IS NULL OR length(v_text) < 2 THEN
        RETURN immo_ok(jsonb_build_object('items', '[]'::jsonb, 'groups', '[]'::jsonb, 'min_length', 2));
    END IF;
    FOR r IN SELECT * FROM (VALUES
                ('party', 'Personen', 'parties_immo', 10), ('owner', 'Eigentümer', 'owners_immo', 20), ('plot', 'Grundstücke', 'plots_immo', 30),
                ('building', 'Häuser', 'buildings_immo', 40), ('unit', 'Einheiten', 'units_immo', 50), ('contract', 'Verträge', 'contracts_immo', 60),
                ('meter_device', 'Zähler', 'meter_devices_immo', 70), ('meter_point', 'Zählpunkte', 'meter_points_immo', 75), ('document', 'Dokumente', 'documents_immo', 80),
                ('process', 'Vorgänge', 'processes_immo', 90), ('deadline', 'Fristen', 'deadlines_immo', 100)) v (type, name, tbl, sort) ORDER BY sort LOOP
        CONTINUE WHEN v_types IS NOT NULL AND r.type <> ALL (v_types);
        CONTINUE WHEN to_regclass(format('public.%I', r.tbl)) IS NULL;
        v_info := immo_gen_table_info(r.tbl);
        CONTINUE WHEN NOT immo_user_can(v_emp, v_info ->> 'read');
        BEGIN
            v_res := immo_gen_lookup(r.tbl, jsonb_build_object('search', v_text, 'limit', v_lim, 'include_inactive', true), immo_gen_user_scope(v_info ->> 'read', v_emp));
        EXCEPTION WHEN OTHERS THEN
            CONTINUE;
        END;
        SELECT e.code INTO v_et FROM entity_types_immo e WHERE e.table_name = r.tbl AND COALESCE(e.pk_column, 'id') = 'id' ORDER BY e.sort LIMIT 1;
        IF jsonb_array_length(v_res -> 'items') > 0 THEN
            v_items := v_items || (SELECT jsonb_agg(jsonb_build_object('type', r.type, 'type_name', r.name, 'entity', r.tbl, 'entity_type', v_et, 'key', i ->> 'key', 'label', i ->> 'label',
                                                                      'target', jsonb_build_object('type', COALESCE(v_et, r.type), 'id', i -> 'key'))) FROM jsonb_array_elements(v_res -> 'items') i);
            v_groups := v_groups || jsonb_build_array(jsonb_build_object('type', r.type, 'name', r.name, 'count', jsonb_array_length(v_res -> 'items'), 'more', (v_res ->> 'more')::boolean));
        END IF;
    END LOOP;
    RETURN immo_ok(jsonb_build_object('items', v_items, 'groups', v_groups, 'min_length', 2));
EXCEPTION WHEN OTHERS THEN
    GET STACKED DIAGNOSTICS v_d = PG_EXCEPTION_DETAIL, v_c = COLUMN_NAME, v_k = CONSTRAINT_NAME, v_t = TABLE_NAME;
    PERFORM immo_gen_translate_error(SQLSTATE, SQLERRM, v_d, v_c, v_k, v_t, 'read', NULL);
    RETURN NULL;
END
$$;

-- Start der Oberfläche: Rechte, Einstellungen, kleine Kataloge, Verzeichnis und Zähler in einem Aufruf: {catalogs?, with_entities?, slim?}
CREATE OR REPLACE FUNCTION immo_api_boot(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE
    v_emp    integer;
    v_perm   jsonb;
    v_set    jsonb := '{}'::jsonb;
    v_dir    jsonb;
    v_cat    jsonb := '{}'::jsonb;
    v_names  text[];
    v_n      text;
    v_nm     text;
    v_cnt    bigint;
    v_opts   jsonb;
    v_cols   jsonb;
    v_ver    text;
    v_d text; v_c text; v_k text; v_t text;
BEGIN
    p := immo_gen_payload(p);
    v_emp := immo_require_user();
    v_perm := immo_my_permissions(v_emp);
    BEGIN
        SELECT COALESCE(jsonb_object_agg(s ->> 'code', s -> 'value'), '{}'::jsonb) INTO v_set FROM jsonb_array_elements(immo_setting_list()) s WHERE NOT COALESCE((s ->> 'is_secret')::boolean, false);
    EXCEPTION WHEN OTHERS THEN
        v_set := '{}'::jsonb;
    END;
    IF p -> 'catalogs' IS NOT NULL AND jsonb_typeof(p -> 'catalogs') <> 'null' THEN
        v_names := immo_pj_texts(p, 'catalogs');
        IF cardinality(v_names) > 60 THEN
            PERFORM immo_raise('param', 'Höchstens 60 Kataloge je Aufruf', jsonb_build_object('field', 'catalogs'));
        END IF;
    ELSE
        -- Standard: Kataloge, auf die mindestens fünf Spalten verweisen
        SELECT COALESCE(array_agg(x.cat ORDER BY x.n DESC, x.cat), ARRAY[]::text[]) INTO v_names FROM (
            SELECT c2.relname::text AS cat, count(*) AS n
              FROM pg_constraint k JOIN pg_class c2 ON c2.oid = k.confrelid AND c2.relname LIKE '%\_immo' AND c2.relnamespace = 'public'::regnamespace
              JOIN pg_attribute a2 ON a2.attrelid = k.confrelid AND a2.attnum = k.confkey[1] AND a2.attname = 'code'
              JOIN pg_class c1 ON c1.oid = k.conrelid AND c1.relname LIKE '%\_immo'
             WHERE k.contype = 'f' GROUP BY c2.relname HAVING count(*) >= 5) x;
    END IF;
    FOREACH v_nm IN ARRAY v_names LOOP
        BEGIN
            v_n := immo_gen_resolve(v_nm);
            CONTINUE WHEN NOT immo_gen_is_catalog(v_n);
            CONTINUE WHEN NOT immo_user_can(v_emp, immo_gen_table_info(v_n) ->> 'read');
            EXECUTE format('SELECT count(*) FROM %I', v_n) INTO v_cnt;
            CONTINUE WHEN v_cnt > 60;
            v_cols := immo_gen_colmap(v_n);
            EXECUTE format('SELECT COALESCE(jsonb_agg(jsonb_build_object(''value'', t.code, ''label'', %s, ''active'', %s) ORDER BY %s t.code), ''[]''::jsonb) FROM %I t',
                           CASE WHEN jsonb_exists(v_cols, 'name') THEN 't.name::text' ELSE 't.code::text' END,
                           CASE WHEN jsonb_exists(v_cols, 'active') THEN 't.active' ELSE 'true' END,
                           CASE WHEN jsonb_exists(v_cols, 'sort') THEN 't.sort, ' ELSE '' END, v_n) INTO v_opts;
            v_cat := v_cat || jsonb_build_object(v_n, v_opts);
        EXCEPTION WHEN OTHERS THEN
            CONTINUE;
        END;
    END LOOP;
    IF immo_pj_bool(p, 'with_entities', true) THEN
        v_dir := immo_gen_directory(true, immo_pj_bool(p, 'slim', true));
        v_ver := md5((SELECT COALESCE(jsonb_agg(e - 'access' ORDER BY ord), '[]'::jsonb) FROM jsonb_array_elements(v_dir) WITH ORDINALITY x(e, ord))::text);
    END IF;
    RETURN immo_ok(jsonb_build_object(
        'today', CURRENT_DATE, 'employee_id', v_emp, 'company_owner_id', immo_company_owner_id(), 'permissions', v_perm, 'settings', v_set,
        'areas', (SELECT jsonb_agg(jsonb_build_object('code', a.code, 'name', a.name, 'sort', a.sort) ORDER BY a.sort) FROM immo_gen_areas() a),
        'entities', v_dir, 'entities_version', v_ver, 'catalogs', v_cat, 'counters', immo_gen_counters(),
        'sensitive_visible', immo_gen_can_sensitive()));
EXCEPTION WHEN OTHERS THEN
    GET STACKED DIAGNOSTICS v_d = PG_EXCEPTION_DETAIL, v_c = COLUMN_NAME, v_k = CONSTRAINT_NAME, v_t = TABLE_NAME;
    PERFORM immo_gen_translate_error(SQLSTATE, SQLERRM, v_d, v_c, v_k, v_t, 'read', NULL);
    RETURN NULL;
END
$$;

-- Funktionskommentare ------------------------------------------------------------------------------------------------------
COMMENT ON FUNCTION immo_gen_rules() IS 'Zuordnung Tabellenname (ohne _immo) -> Bereich, Lese- und Schreibaktion; die erste passende Regel (kleinste ord) gilt';
COMMENT ON FUNCTION immo_gen_areas() IS 'Die Bereiche (Stammdaten, Verträge, Zähler usw.), in die das Verzeichnis der Entitäten gegliedert ist';
COMMENT ON FUNCTION immo_gen_hidden_tables() IS 'Tabellen, die nie über die generische Schicht erreichbar sind (Protokoll: eigene API mit Recht audit.read)';
COMMENT ON FUNCTION immo_gen_readonly_tables() IS 'Tabellen, die generisch nur gelesen werden: Rechte, Zähler, Protokolle, Ergebnisse der Rechenwerke und der Vorgangsmaschine (Änderungen laufen über die Fachfunktionen mit ihren Sperren und Prüfungen)';
COMMENT ON FUNCTION immo_gen_is_hidden_column(p_name text, p_type text) IS 'Spalten, die nie ausgeliefert werden';
COMMENT ON FUNCTION immo_gen_is_system_column(p_name text) IS 'Spalten, die das System pflegt: nie vom Aufrufer gesetzt';
COMMENT ON FUNCTION immo_gen_mask(p_value text) IS 'Maskierung vertraulicher Werte (IBAN: erste vier und letzte vier Zeichen)';
COMMENT ON FUNCTION immo_gen_payload(p jsonb) IS 'Eingabe prüfen: Nutzlast muss ein Objekt sein';
COMMENT ON FUNCTION immo_gen_ids(p_json jsonb, p_key text) IS 'Ganzzahl-Liste aus jsonb-Array';
COMMENT ON FUNCTION immo_gen_translate_error(p_state text, p_msg text, p_detail text, p_column text, p_constraint text, p_ctable text, p_op text, p_table text) IS 'Fehlerübersetzung: macht aus Datenbankfehlern verständliche IMMO_*-Fehler (IMMO_* bleiben unverändert) p_op: save, delete, read; p_table: betroffene Tabelle (für Hinweise "wird noch verwendet von")';
COMMENT ON FUNCTION immo_gen_resolve(p_entity text) IS 'Wandelt Entitätstyp (building) oder Tabellenname (buildings_immo) in einen geprüften Tabellennamen um; sonst IMMO_ENTITY_UNKNOWN';
COMMENT ON FUNCTION immo_gen_is_catalog(p_table text) IS 'Katalog = Tabelle mit dem Textschlüssel code als einzigem Primärschlüssel';
COMMENT ON FUNCTION immo_gen_pk_columns(p_table text) IS 'Primärschlüsselspalten in Schlüsselreihenfolge';
COMMENT ON FUNCTION immo_gen_table_info(p_table text) IS 'Bereich, Aktionen und Eigenschaften einer Tabelle (benutzerunabhängig)';
COMMENT ON FUNCTION immo_gen_columns(p_table text) IS 'Spalten einer Tabelle mit Feldart, Pflicht, Verweisziel, Schutz (ohne verborgene Spalten)';
COMMENT ON FUNCTION immo_gen_colmap(p_table text) IS 'Spalten als jsonb-Objekt Name -> Beschreibung (für Prüfungen in der Laufzeit)';
COMMENT ON FUNCTION immo_gen_label_expr(p_table text, p_alias text, p_depth integer) IS 'Bezeichnung des Datensatzes als SQL-Ausdruck (Alias p_alias); p_depth begrenzt die Zusammensetzung über Verweise. Reihenfolge: Kennung (Nummer) und Name; fehlt beides (oder nur eine schwache Bezeichnung wie label), zusätzlich bis zu zwei Verweise auf Datensätze, ein Katalogname und das erste Datum; zuletzt #Schlüssel.';
COMMENT ON FUNCTION immo_gen_parent(p_table text) IS 'Elterntabelle einer reinen Kind-Tabelle: Pflichtverweis mit ON DELETE CASCADE auf eine Nicht-Katalog-Tabelle';
COMMENT ON FUNCTION immo_gen_user_scope(p_action text, p_employee integer) IS 'Sichtbare Eigentümer, Häuser und Grundstücke des Mitarbeiters für eine Aktion; {"all": true} = uneingeschränkt';
COMMENT ON FUNCTION immo_gen_poly_scope_expr(p_table text, p_alias text) IS 'Geltungsbereich polymorpher Bezüge (entity_type und entity_id): je vorhandenem Entitätstyp ein Zweig über den Geltungsbereich der Zieltabelle';
COMMENT ON FUNCTION immo_gen_scope_expr(p_table text, p_alias text, p_depth integer, p_seen text[]) IS 'SQL-Ausdruck "Zeile ist im Geltungsbereich" (Platzhalter $1 = Eigentümer, $2 = Häuser, $3 = Grundstücke als integer[]); NULL, wenn die Tabelle keinen Bezug zu Eigentümer, Grundstück oder Haus hat (dann gilt nur das Recht an sich). Maßgeblich sind die Fremdschlüssel auf owners/buildings/plots (alle vorhandenen Bezüge müssen passen, mindestens einer gesetzt sein), dazu Einheit und Vertrag; ohne eigene Bezüge der erste Fremdschlüssel auf eine Tabelle mit Bezug (Tiefe höchstens drei).';
COMMENT ON FUNCTION immo_gen_row_expr(p_table text, p_alias text, p_scope jsonb) IS 'Zeilenbedingung für Lesen und Schreiben: feste Sperren (geheime Einstellungen) und bei eingeschränktem Bereich der Geltungsbereich; NULL = keine Einschränkung';
COMMENT ON FUNCTION immo_gen_no_create_tables() IS 'Tabellen, deren Datensätze nur über die Fachfunktion entstehen (Dokumente: Datei, Prüfsumme, Dublette, Aufbewahrung und Zugriffsprotokoll)';
COMMENT ON FUNCTION immo_gen_creatable(p_table text) IS 'Anlegen über die generische Schicht möglich? Nein, wenn eine verborgene Spalte Pflicht ohne Vorgabe ist: solche Datensätze entstehen nur über die Fachfunktion';
COMMENT ON FUNCTION immo_gen_external_tables() IS 'Externe Verweisziele: Tabellen des ERP-Kerns (Kunde, Lieferant, Projekt, Abteilung, Bankkonto, Konto, Steuer) mit Anzeigetext und Suchspalten; nur Auswahl über entityLookup';
COMMENT ON FUNCTION immo_gen_external_label(p_table text, p_id bigint) IS 'Anzeigetext eines externen Datensatzes; NULL, wenn die Tabelle nicht zugelassen ist oder der Datensatz fehlt';
COMMENT ON FUNCTION immo_gen_external_lookup(p_table text, p jsonb) IS 'Auswahl über ein externes Verweisziel: {search, limit, ids, include_inactive}; Recht masterdata.read';
COMMENT ON FUNCTION immo_gen_key_pred(p_table text, p_alias text, p_key jsonb) IS 'Schlüsselbedingung "t.pk = Wert" aus dem Schlüssel des Aufrufers (Zahl, Text oder Objekt bei zusammengesetztem Schlüssel); jeder Wert wird gegen den Spaltentyp geprüft (sonst IMMO_PARAM mit Feld id)';
COMMENT ON FUNCTION immo_gen_row_key(p_table text, p_row jsonb) IS 'Schlüssel einer Zeile (jsonb der Zeile) als Schlüsselwert: Skalar oder Objekt';
COMMENT ON FUNCTION immo_gen_require(p_info jsonb, p_op text) IS 'Rechte je Tabelle: Aktion verlangen (irgendein Geltungsbereich genügt); Katalog-Schreibzugriff braucht einen uneingeschränkten Bereich. p_op: read, create, update, delete. Liefert den Geltungsbereich der Aktion.';
COMMENT ON FUNCTION immo_gen_shape_ok(p_kind text, p_text text) IS 'Form eines Datums-, Zeitpunkt- oder Zeitwerts: nur ISO 8601 (unabhängig von der Datumsdarstellung der Sitzung)';
COMMENT ON FUNCTION immo_gen_prepare_values(p_table text, p_values jsonb, p_op text, p_old jsonb, p_system_row boolean) IS 'Prüft und normalisiert die Eingabewerte eines Formulars gegen die Spalten der Tabelle. p_op: insert oder update; p_old: bisherige Zeile (jsonb) bei update; p_system_row: Systemzeile (nur wenige Felder änderbar). Ergebnis: Objekt Spalte -> typgerechter Wert. Fehler als IMMO_PARAM / IMMO_REQUIRED / IMMO_READONLY / IMMO_SYSTEM_ROW mit params.field und params.fields.';
COMMENT ON FUNCTION immo_gen_public_row(p_table text, p_row jsonb, p_can_sensitive boolean) IS 'Zeile für die Ausgabe: verborgene Spalten entfernt, vertrauliche Spalten maskiert (ohne Recht party.read_sensitive)';
COMMENT ON FUNCTION immo_gen_can_sensitive() IS 'Darf der Benutzer vertrauliche Personendaten (IBAN, Steuernummer, Geburtsdatum) lesen?';
COMMENT ON FUNCTION immo_gen_labels(p_table text, p_row jsonb) IS 'Anzeige-Texte der Verweis- und Katalogspalten einer Zeile';
COMMENT ON FUNCTION immo_gen_referrers(p_table text) IS 'Tabellen, die mit einem Fremdschlüssel auf diese Tabelle zeigen (Kind-Tabellen / Verwendung)';
COMMENT ON FUNCTION immo_gen_table_name(p_table text) IS 'Kurzname einer Tabelle (aus dem Tabellenkommentar: Text nach "Immo ...:" bis zum ersten Trennzeichen)';
COMMENT ON FUNCTION immo_gen_attachment_counts(p_table text, p_id bigint) IS 'Zähler der polymorphen Anhänge (Dokumente, Notizen, Fristen, Mitteilungen, Klärungspunkte) einer Entität';
COMMENT ON FUNCTION immo_gen_audit(p_table text, p_action text, p_key jsonb, p_details jsonb) IS 'Protokoll: Tabellen mit aktivem Protokoll-Trigger schreiben selbst; für alle anderen wird ein Ereignis eingetragen';
COMMENT ON FUNCTION immo_gen_list_columns(p_table text) IS 'Standard-Listenspalten (höchstens acht): Kennung und Name zuerst, dann Status, Zeitraum, Verweise, Beträge und Daten';
COMMENT ON FUNCTION immo_gen_search_columns(p_table text) IS 'Suchspalten: Textspalten ohne Katalog- und Verweiscodes (bei Katalogen auch code), höchstens acht';
COMMENT ON FUNCTION immo_gen_search_sql(p_table text, p_alias text, p_text text) IS 'Suchbedingung für einen Suchtext (Wörter mit UND; jedes Wort in einer der Suchspalten oder als Schlüssel); NULL ohne Suchtext';
COMMENT ON FUNCTION immo_gen_literal(p_col jsonb, p_val jsonb, p_field text) IS 'SQL-Literal eines Filterwerts, geprüft gegen den Spaltentyp (IMMO_PARAM mit Feldbezug bei falschem Wert)';
COMMENT ON FUNCTION immo_gen_filter_sql(p_table text, p_alias text, p_filter jsonb, p_can_sensitive boolean) IS 'Filter (Liste von {column, op, value} oder Objekt Spalte -> Wert) in eine SQL-Bedingung übersetzen; nur Spalten der Tabelle und feste Operatoren';
COMMENT ON FUNCTION immo_gen_order_sql(p_table text, p_alias text, p_sort jsonb, p_can_sensitive boolean) IS 'Sortierung (Text "name", "-name", "name desc", Objekt {column, dir} oder Liste davon); Spalte aus der Tabelle, Richtung asc oder desc';
COMMENT ON FUNCTION immo_gen_list(p_table text, p jsonb, p_scope jsonb) IS 'Liste: serverseitig gefiltert, durchsucht, sortiert, seitenweise, mit Anzeige-Texten und Gesamtzahl p: {filter, search, sort, limit, offset, on_date, columns}; p_scope: Ergebnis von immo_gen_user_scope für die Leseaktion';
COMMENT ON FUNCTION immo_gen_fetch(p_table text, p_key jsonb, p_scope jsonb, p_lock boolean) IS 'Einen Datensatz lesen (Rohzeile als jsonb, im Geltungsbereich; optional zur Änderung gesperrt); NULL, wenn nicht vorhanden oder nicht sichtbar';
COMMENT ON FUNCTION immo_gen_child_counts(p_table text, p_row jsonb) IS 'Zähler der Kind-Datensätze je verweisender Tabelle (nur Tabellen, die der Benutzer lesen darf; Kataloge haben keine Kinder)';
COMMENT ON FUNCTION immo_gen_lookup(p_table text, p jsonb, p_scope jsonb) IS 'Verweis-Suche: [{key, label}] für Auswahlfelder; Suchtext, feste Schlüssel (ids), nur aktive und gültige Zeilen p: {search, limit, ids, include_inactive, extra_columns (nur intern)}';
COMMENT ON FUNCTION immo_gen_record(p_table text, p_row jsonb, p_info jsonb) IS 'Ausgabeform eines Datensatzes: Werte (maskiert), Anzeige-Texte, Kind-Zähler, Anhänge, Rechte, Versionskennung';
COMMENT ON FUNCTION immo_gen_save(p_table text, p_key jsonb, p_values jsonb, p_version text) IS 'Anlegen oder Ändern. p_key NULL = anlegen. Prüft Recht, Geltungsbereich (vorher und nachher), Systemzeile, Version, Werte.';
COMMENT ON FUNCTION immo_gen_delete(p_table text, p_key jsonb) IS 'Löschen: Recht, Geltungsbereich, Systemzeile; Fremdschlüsselsperren werden vom Aufrufer übersetzt (IMMO_IN_USE)';
COMMENT ON FUNCTION immo_gen_change_from(p_table text, p_key jsonb, p_on date, p_values jsonb, p_version text) IS 'Zum Stichtag ändern (Tabellen mit valid_from und valid_to): die bisherige Zeile endet am Tag vor dem Stichtag, eine neue Zeile mit den geänderten Werten beginnt am Stichtag und endet, wann die alte endete';
COMMENT ON FUNCTION immo_gen_default_json(p_expr text, p_kind text) IS 'Vorgabewert einer Spalte als jsonb (nur einfache Literale; Funktionen wie now() und Folgen ergeben NULL)';
COMMENT ON FUNCTION immo_gen_column_label(p_name text, p_comment text) IS 'Bezeichnung einer Spalte: Anfang des Spaltenkommentars (bis zum ersten Trenner), sonst aus dem Spaltennamen';
COMMENT ON FUNCTION immo_gen_meta(p_table text) IS 'Feldbeschreibung einer Tabelle (benutzerunabhängig, stabil); Katalogoptionen stehen getrennt in immo_gen_catalog_options';
COMMENT ON FUNCTION immo_gen_catalog_options(p_table text) IS 'Optionen der Katalog-Spalten einer Tabelle: nur Kataloge bis 100 Zeilen werden mitgeliefert (sonst Suche über entityLookup)';
COMMENT ON FUNCTION immo_gen_can_map(p_employee integer) IS 'Rechte-Landkarte des Benutzers: je Aktion "irgendein Bereich" und "uneingeschränkter Bereich" (letzteres nur für Schreibaktionen)';
COMMENT ON FUNCTION immo_gen_directory(p_only_allowed boolean, p_slim boolean) IS 'Verzeichnis aller bedienbaren Entitäten mit Bereich, Katalog-Kennzeichen, Eltern, Rechten des Benutzers (eine Abfrage für alle Tabellen) p_only_allowed: nur lesbare Entitäten; p_slim: ohne Beschreibung';
COMMENT ON FUNCTION immo_gen_scoped_count(p_table text, p_cond text) IS 'Zahl der Zeilen einer Tabelle, die eine feste (interne) Bedingung erfüllen, im Geltungsbereich des Benutzers; NULL bei fehlender Tabelle oder Recht';
COMMENT ON FUNCTION immo_gen_counters() IS 'Zähler fürs Dashboard; jede Quelle fehlertolerant (fehlt sie oder schlägt sie fehl, steht null)';
COMMENT ON FUNCTION immo_api_meta_entities(p jsonb) IS 'Verzeichnis aller bedienbaren Entitäten: {only_allowed?, slim?, known_version?}';
COMMENT ON FUNCTION immo_api_meta_entity(p jsonb) IS 'Feldbeschreibung einer Entität: {entity, known_version?}; stabil, mit Versionskennung (Optionen der Kataloge getrennt und immer frisch)';
COMMENT ON FUNCTION immo_api_entity_list(p jsonb) IS 'Liste: {entity, filter?, search?, sort?, limit?, offset?, on_date?, columns?}';
COMMENT ON FUNCTION immo_api_entity_get(p jsonb) IS 'Ein Datensatz: {entity, id}; id ist die Zahl oder der Text des Schlüssels, bei zusammengesetztem Schlüssel ein Objekt';
COMMENT ON FUNCTION immo_api_entity_lookup(p jsonb) IS 'Auswahl für Verweisfelder: {entity, search?, limit?, ids?, include_inactive?}';
COMMENT ON FUNCTION immo_api_entity_save(p jsonb) IS 'Anlegen (ohne id) oder Ändern (mit id): {entity, id?, values, version?}';
COMMENT ON FUNCTION immo_api_entity_delete(p jsonb) IS 'Löschen: {entity, id}';
COMMENT ON FUNCTION immo_api_entity_change_from(p jsonb) IS 'Zum Stichtag ändern: {entity, id, effective_on, values, version?}';
COMMENT ON FUNCTION immo_api_search(p jsonb) IS 'Globale Suche über Personen, Eigentümer, Grundstücke, Häuser, Einheiten, Verträge, Zähler, Dokumente, Vorgänge und Fristen: {text, limit?, types?}';
COMMENT ON FUNCTION immo_api_boot(p jsonb) IS 'Start der Oberfläche: Rechte, Einstellungen, kleine Kataloge, Verzeichnis und Zähler in einem Aufruf: {catalogs?, with_entities?, slim?}';
COMMENT ON FUNCTION immo_api_document_file(p jsonb) IS 'Dokumentdatei zum Ausliefern: {document_id, access?}; prüft Recht und Eigentümer-Geltungsbereich, protokolliert den Zugriff und liefert Ablagepfad, Prüfsumme, Namen und Typ für die PHP-Weiche';
