-- ============================================================================
-- Paket 5: Plattform und API
-- Zweck: immo_api-Verteiler, Einstellungen, Rechtsparameter, Rechteprüfung, Assistent (Bereich 70).
-- Eigentümer: Arbeitspaket 5. Nur dieses Paket ändert diese Datei; Fremdes bleibt unberührt
-- (Funktionen anderer Pakete nur aufrufen, nicht umdefinieren).
-- Regeln (der Upstall-Parser in backend/api/update/update.php verlangt sie):
--   * nur CREATE OR REPLACE FUNCTION (Dollar-Quoting mit $$ oder eigenem Tag),
--     DROP VIEW IF EXISTS + CREATE VIEW, DROP TRIGGER IF EXISTS + CREATE TRIGGER
--   * kein ALTER TABLE, keine Kommentarzeichen (Zeilen- oder Blockkommentar) in Zeichenketten-Literalen
--   * kein "?"-Operator von jsonb (PDO liest ihn als Platzhalter): jsonb_exists(), jsonb_exists_any() oder @> nutzen
--   * Fachfehler nur über immo_raise(code, text, params); Erfolg über immo_ok(payload)
--   * Funktionsnamen beginnen mit immo_; jede Funktion bekommt COMMENT ON FUNCTION
--   * Funktionen laufen bei jedem Update erneut: idempotent schreiben
-- Reihenfolge der Dateien im Bau: 00-core.sql, dann p1 bis p7 (Namensreihenfolge).
-- ============================================================================
--
-- Inhalt (Reihenfolge der Abschnitte):
--   A  Hilfen (Sitzung, Rechtestatus)
--   B  Rechtsparameter: immo_legal_param (Vererbung Gemeinde, Kreis, Land, Bund), Wrapper, Liste, Überschreibung, Prüffälligkeit
--   C  Einstellungen: immo_setting, immo_setting_set, typisierte Leser, Liste
--   D  Nummernkreise: immo_next_number, Vorschau, Stornierung, Pflege
--   E  Rechte: immo_user_can, immo_require, Rollen, Geltungsbereiche, getMyPermissions
--   F  Änderungsprotokoll: Trigger immo_audit, Anbindung, Ereignisse, Bereinigung, Abruf
--   G  Schutz der Systemzeilen
--   H  Rechtsprüfung (A14): Lauf, Befunde, Gate, Bestätigung, Regeln abschalten, allgemeine Regelfunktionen
--   I  Datenschutz und Aufbewahrung: Anonymisierung, Betroffenenanfragen, Export, Fristen
--   J  Import (Stapel, Zuordnung, Prüfung, Übernahme, Rücknahme)
--   K  Assistenten-Entwürfe und Vorlagen
--   L  Rechtshinweise, Beispieldaten, Selbstprüfung
--   M  API-Anbindung: Funktionen immo_api_* (jsonb nach jsonb) für immo_api(), Katalog immo_platform_api_catalog()
--
-- Abweichungen von den Entwurfsdokumenten (das Schema und 00-core.sql gewinnen):
--   * Tabellennamen laut Endfassung: audit_logs_immo (nicht audit_log_immo), setup_draft_details_immo (nicht setup_draft_meta_immo).
--   * Funktionsverträge 70 (Abschnitt c) und 99 (Abschnitt b) nennen für einige Funktionen unterschiedliche Parameterreihenfolgen
--     (immo_legal_param, immo_user_can, immo_require, immo_next_number, immo_setting_set, immo_compliance_confirm). Beide
--     Fassungen sind als Überladungen vorhanden; sie unterscheiden sich in den Parametertypen und sind deshalb eindeutig.
--     Ausnahme: ein untypisiertes Textliteral als zweites Argument von immo_legal_param wird als Region gelesen, ein Datum
--     also immer als DATE übergeben.
--   * immo_audit existiert als Trigger-Funktion ohne Argumente (Vertrag 70) und als Ereignisfunktion
--     immo_audit(action, entity_type, id, details) (Vertrag 99).
--   * Rechte im Eigenbetrieb: Es gibt zwei Auslöser der Rechteprüfung. Ist die Einstellung rights_enforced aus UND existiert
--     im Mandanten keine einzige Zeile in user_scopes_immo, darf jeder angemeldete Mitarbeiter alles ("offener Mandant").
--     Sobald die erste Geltungsbereichs-Zeile angelegt wird (oder rights_enforced an ist), braucht jeder Mitarbeiter eine
--     gültige Zeile mit Rolle; fehlt sie, darf er nichts (IMMO_FORBIDDEN). Abgelaufene Zeilen öffnen den Mandanten nicht wieder.
--     Gegen Aussperren: die erste Zeile muss die Rolle admin ohne Einschränkung haben (und dem anlegenden Benutzer gehören),
--     die letzte uneingeschränkte Administratorzeile ist nicht löschbar, und solange es keine uneingeschränkte
--     Administratorzeile gibt, darf jeder die Pflege von Rollen und Einstellungen aufrufen (Notzugang).
--     HINWEIS an die Integration: immo_owner_visible/immo_building_visible aus 00-core.sql sehen einen Mitarbeiter ohne
--     eigene Zeile als uneingeschränkt (Regel je Mitarbeiter, nicht je Mandant). Die API-Funktionen dieses Pakets prüfen
--     deshalb zuerst immo_require (Regel je Mandant) und filtern danach über die Sichtbarkeitsfunktionen.
--   * Sperrende Befunde sind nur bestätigbar, wenn die Regel in params {"allow_confirm_blocking": true} trägt (das Schema hat dafür
--     keine eigene Spalte).
--   * Nummernkreise je Eigentümer oder Haus ohne {OWNER}- bzw. {BUILDING}-Platzhalter im Muster würden in der eindeutigen
--     Nummernliste kollidieren; issued_numbers_immo.range_code erhält dann das Suffix #owner:<id> bzw. #building:<id>.
--   * Aufbewahrungsfristen: das Datum je Ereignis (retention_events_immo) wird aus der ersten vorhandenen Spalte einer
--     technischen Kandidatenliste der Tabelle der Entität bestimmt; retention_rules_immo.extra->>'date_column' überschreibt sie.
--
-- A  Hilfen --------------------------------------------------------------------------------------------------------

CREATE OR REPLACE FUNCTION immo_current_employee() RETURNS integer LANGUAGE sql STABLE AS $$
    SELECT NULLIF(btrim(COALESCE(current_setting('oserp.employee_id', true), '')), '')::integer
$$;

CREATE OR REPLACE FUNCTION immo_blank(p_text text) RETURNS boolean LANGUAGE sql IMMUTABLE AS $$
    SELECT p_text IS NULL OR btrim(p_text) = ''
$$;

-- Wert einer Jahres-/Datumsangabe als Datum lesen, ohne bei Müll zu scheitern (Nutzereingaben aus der API)
CREATE OR REPLACE FUNCTION immo_try_date(p_text text) RETURNS date LANGUAGE plpgsql IMMUTABLE AS $$
BEGIN
    IF immo_blank(p_text) THEN RETURN NULL; END IF;
    RETURN p_text::date;
EXCEPTION WHEN OTHERS THEN
    RETURN NULL;
END
$$;

CREATE OR REPLACE FUNCTION immo_try_numeric(p_text text) RETURNS numeric LANGUAGE plpgsql IMMUTABLE AS $$
BEGIN
    IF immo_blank(p_text) THEN RETURN NULL; END IF;
    RETURN btrim(p_text)::numeric;
EXCEPTION WHEN OTHERS THEN
    RETURN NULL;
END
$$;

-- B  Rechtsparameter ------------------------------------------------------------------------------------------------

-- Wert eines Parameters als jsonb in der Spalte, die der Datentyp vorsieht
CREATE OR REPLACE FUNCTION immo_param_value_json(p_data_type text, p_row jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
DECLARE
    v_col text;
    v_val jsonb;
BEGIN
    SELECT t.value_column INTO v_col FROM param_data_types_immo t WHERE t.code = p_data_type;
    IF v_col IS NOT NULL THEN
        v_val := p_row -> v_col;
        IF v_val IS NOT NULL AND jsonb_typeof(v_val) <> 'null' THEN
            IF jsonb_typeof(v_val) = 'number' THEN RETURN to_jsonb(trim_scale((p_row ->> v_col)::numeric)); END IF;
            RETURN v_val;
        END IF;
    END IF;
    -- Rückfall: erste belegte Wertspalte (Typ passt nicht zur Zeile)
    FOREACH v_col IN ARRAY ARRAY['value_numeric', 'value_text', 'value_bool', 'value_date', 'value_json'] LOOP
        v_val := p_row -> v_col;
        IF v_val IS NOT NULL AND jsonb_typeof(v_val) <> 'null' THEN
            IF jsonb_typeof(v_val) = 'number' THEN RETURN to_jsonb(trim_scale((p_row ->> v_col)::numeric)); END IF;
            RETURN v_val;
        END IF;
    END LOOP;
    RETURN NULL;
END
$$;

-- Rückfallwert (Text) des Parametertyps in den Datentyp wandeln
CREATE OR REPLACE FUNCTION immo_param_default_json(p_data_type text, p_default text) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
DECLARE
    v_col text;
BEGIN
    IF p_default IS NULL THEN RETURN NULL; END IF;
    SELECT t.value_column INTO v_col FROM param_data_types_immo t WHERE t.code = p_data_type;
    IF v_col = 'value_numeric' THEN RETURN to_jsonb(trim_scale(p_default::numeric)); END IF;
    IF v_col = 'value_bool' THEN RETURN to_jsonb(lower(p_default) IN ('true', 't', '1', 'ja', 'yes')); END IF;
    IF v_col = 'value_json' THEN RETURN p_default::jsonb; END IF;
    RETURN to_jsonb(p_default);
END
$$;

CREATE OR REPLACE FUNCTION immo_legal_param(p_key text, p_region text DEFAULT 'DE', p_date date DEFAULT CURRENT_DATE, p_param_key text DEFAULT '', p_owner integer DEFAULT NULL, p_allow_draft boolean DEFAULT false) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
DECLARE
    v_type   legal_param_types_immo%ROWTYPE;
    v_chain  text[];
    v_region text := COALESCE(NULLIF(btrim(p_region), ''), 'DE');
    v_date   date := COALESCE(p_date, CURRENT_DATE);
    v_pkey   text := COALESCE(p_param_key, '');
    v_draft  boolean;
    v_row    record;
    v_review integer;
    v_value  jsonb;
    v_level  text;
    v_review_due boolean;
BEGIN
    SELECT * INTO v_type FROM legal_param_types_immo t WHERE t.code = p_key;
    IF NOT FOUND THEN
        PERFORM immo_raise('legal_param_unknown', 'Unbekannter Rechtsparameter', jsonb_build_object('key', p_key));
    END IF;
    v_chain := immo_region_chain(v_region);
    IF cardinality(v_chain) = 0 THEN
        PERFORM immo_raise('region_unknown', 'Unbekanntes Gebiet', jsonb_build_object('region_code', v_region));
    END IF;
    -- Entwürfe nur in der Vorschau: Aufrufer verlangt sie UND der Mandant erlaubt sie (Einstellung legal_params_use_draft)
    v_draft := COALESCE(p_allow_draft, false) AND COALESCE(immo_setting_bool('legal_params_use_draft'), false);

    SELECT p.*, array_position(v_chain, p.region_code) AS chain_pos, s.needs_review AS status_needs_review INTO v_row
      FROM legal_params_immo p
      JOIN source_statuses_immo s ON s.code = p.status_code
     WHERE p.param_type_code = p_key
       AND p.region_code = ANY (v_chain)
       AND p.param_key = v_pkey
       AND p.valid_from <= v_date AND (p.valid_to IS NULL OR p.valid_to >= v_date)
       AND (s.usable OR (v_draft AND p.status_code = 'draft'))
       AND (p.is_system OR NOT immo_blank(p.override_reason))
       AND (p.owner_id IS NULL OR p.owner_id IS NOT DISTINCT FROM p_owner)
     ORDER BY array_position(v_chain, p.region_code), (p.owner_id IS NOT NULL) DESC, (NOT p.is_system) DESC, p.valid_from DESC, p.id DESC
     LIMIT 1;

    IF NOT FOUND THEN
        v_value := immo_param_default_json(v_type.data_type_code, v_type.default_value);
        RETURN jsonb_build_object('found', false, 'key', p_key, 'param_key', v_pkey, 'value', v_value,
            'value_numeric', CASE WHEN jsonb_typeof(v_value) = 'number' THEN v_value ELSE NULL END,
            'value_text', CASE WHEN jsonb_typeof(v_value) = 'string' THEN v_value #>> '{}' ELSE NULL END,
            'value_bool', CASE WHEN jsonb_typeof(v_value) = 'boolean' THEN v_value ELSE NULL END,
            'from_default', v_value IS NOT NULL, 'needs_review', false, 'data_type_code', v_type.data_type_code,
            'unit', v_type.unit, 'legal_ref', v_type.legal_ref);
    END IF;

    v_value := immo_param_value_json(v_type.data_type_code, to_jsonb(v_row));
    SELECT g.region_type_code INTO v_level FROM regions_immo g WHERE g.code = v_row.region_code;
    v_review := COALESCE(v_type.review_months, immo_setting_num('legal_param_review_months')::integer);
    v_review_due := v_row.verified_on IS NULL
                    OR (COALESCE(v_review, 0) > 0 AND (v_row.verified_on + make_interval(months => v_review))::date < CURRENT_DATE);
    RETURN jsonb_build_object(
        'found', true, 'key', p_key, 'param_key', v_pkey, 'value', v_value,
        'value_numeric', trim_scale(v_row.value_numeric), 'value_text', v_row.value_text, 'value_bool', v_row.value_bool,
        'value_date', v_row.value_date, 'value_json', v_row.value_json,
        'region_code', v_row.region_code, 'region_level', v_level, 'status_code', v_row.status_code,
        'legal_ref', COALESCE(v_row.legal_ref, v_type.legal_ref), 'source_name', v_row.source_name, 'source_url', v_row.source_url,
        'verified_on', v_row.verified_on, 'valid_from', v_row.valid_from, 'valid_to', v_row.valid_to,
        'is_override', NOT v_row.is_system, 'is_system', v_row.is_system, 'owner_id', v_row.owner_id,
        'param_id', v_row.id, 'from_default', false, 'is_draft', v_row.status_code = 'draft',
        'needs_review', v_row.status_needs_review OR v_review_due,
        'data_type_code', v_type.data_type_code, 'unit', v_type.unit);
END
$$;

-- Fassung des Konsolidierungsdokuments 99: (Schlüssel, Stichtag, Gebiet, Eigentümer)
CREATE OR REPLACE FUNCTION immo_legal_param(p_key text, p_on date, p_region text DEFAULT NULL, p_owner integer DEFAULT NULL) RETURNS jsonb LANGUAGE sql STABLE AS $$
    SELECT immo_legal_param(p_key, COALESCE(p_region, 'DE'), p_on, '', p_owner, false)
$$;

CREATE OR REPLACE FUNCTION immo_legal_num(p_key text, p_region text DEFAULT 'DE', p_date date DEFAULT CURRENT_DATE, p_param_key text DEFAULT '', p_owner integer DEFAULT NULL) RETURNS numeric LANGUAGE sql STABLE AS $$
    SELECT (immo_legal_param(p_key, p_region, p_date, p_param_key, p_owner) ->> 'value_numeric')::numeric
$$;

CREATE OR REPLACE FUNCTION immo_legal_text(p_key text, p_region text DEFAULT 'DE', p_date date DEFAULT CURRENT_DATE, p_param_key text DEFAULT '', p_owner integer DEFAULT NULL) RETURNS text LANGUAGE sql STABLE AS $$
    SELECT immo_legal_param(p_key, p_region, p_date, p_param_key, p_owner) ->> 'value_text'
$$;

CREATE OR REPLACE FUNCTION immo_legal_bool(p_key text, p_region text DEFAULT 'DE', p_date date DEFAULT CURRENT_DATE, p_param_key text DEFAULT '', p_owner integer DEFAULT NULL) RETURNS boolean LANGUAGE sql STABLE AS $$
    SELECT (immo_legal_param(p_key, p_region, p_date, p_param_key, p_owner) ->> 'value_bool')::boolean
$$;

CREATE OR REPLACE FUNCTION immo_legal_date(p_key text, p_region text DEFAULT 'DE', p_date date DEFAULT CURRENT_DATE, p_param_key text DEFAULT '', p_owner integer DEFAULT NULL) RETURNS date LANGUAGE sql STABLE AS $$
    SELECT (immo_legal_param(p_key, p_region, p_date, p_param_key, p_owner) ->> 'value_date')::date
$$;

-- Liste für den Bildschirm: je Parametertyp (und je vorhandenem Schlüssel) der am Stichtag geltende Wert
CREATE OR REPLACE FUNCTION immo_legal_param_list(p_region text DEFAULT 'DE', p_date date DEFAULT CURRENT_DATE, p_area text DEFAULT NULL, p_owner integer DEFAULT NULL) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
DECLARE
    v_chain text[] := immo_region_chain(COALESCE(NULLIF(btrim(p_region), ''), 'DE'));
    v_res   jsonb;
BEGIN
    IF cardinality(v_chain) = 0 THEN
        PERFORM immo_raise('region_unknown', 'Unbekanntes Gebiet', jsonb_build_object('region_code', p_region));
    END IF;
    SELECT COALESCE(jsonb_agg(x.item ORDER BY x.area_code, x.sort, x.code, x.param_key), '[]'::jsonb) INTO v_res FROM (
        SELECT t.code, t.area_code, t.sort, k.param_key,
               jsonb_build_object('key', t.code, 'name', t.name, 'area_code', t.area_code, 'unit', t.unit, 'data_type_code', t.data_type_code,
                                  'key_label', t.key_label, 'region_level_code', t.region_level_code, 'review_months', t.review_months)
               || immo_legal_param(t.code, COALESCE(NULLIF(btrim(p_region), ''), 'DE'), p_date, k.param_key, p_owner) AS item
          FROM legal_param_types_immo t
          CROSS JOIN LATERAL (
              SELECT DISTINCT p.param_key FROM legal_params_immo p
               WHERE p.param_type_code = t.code AND p.region_code = ANY (v_chain)
              UNION SELECT ''
          ) k
         WHERE t.active AND (p_area IS NULL OR t.area_code = p_area)
           AND (k.param_key <> '' OR NOT EXISTS (SELECT 1 FROM legal_params_immo p2 WHERE p2.param_type_code = t.code AND p2.region_code = ANY (v_chain) AND p2.param_key <> ''))
    ) x;
    RETURN v_res;
END
$$;

-- Mandantenzeile anlegen oder aktualisieren; die Systemzeile bleibt unberührt. Begründung ist Pflicht.
CREATE OR REPLACE FUNCTION immo_legal_param_override(p_key text, p_region text, p_value jsonb, p_valid_from date, p_owner integer, p_reason text, p_param_key text DEFAULT '') RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE
    v_type   legal_param_types_immo%ROWTYPE;
    v_col    text;
    v_min    integer := COALESCE(immo_setting_num('compliance_reason_min_length')::integer, 10);
    v_from   date := COALESCE(p_valid_from, CURRENT_DATE);
    v_pkey   text := COALESCE(p_param_key, '');
    v_region text := COALESCE(NULLIF(btrim(p_region), ''), 'DE');
    v_num    numeric; v_txt text; v_bool boolean; v_dat date; v_json jsonb;
    v_prev   integer;
    v_id     integer;
    v_next   date;
BEGIN
    SELECT * INTO v_type FROM legal_param_types_immo t WHERE t.code = p_key;
    IF NOT FOUND THEN PERFORM immo_raise('legal_param_unknown', 'Unbekannter Rechtsparameter', jsonb_build_object('key', p_key)); END IF;
    IF char_length(btrim(COALESCE(p_reason, ''))) < v_min THEN
        PERFORM immo_raise('reason_required', 'Für die Abweichung ist eine Begründung nötig', jsonb_build_object('min_length', v_min));
    END IF;
    IF NOT EXISTS (SELECT 1 FROM regions_immo g WHERE g.code = v_region) THEN
        PERFORM immo_raise('region_unknown', 'Unbekanntes Gebiet', jsonb_build_object('region_code', v_region));
    END IF;
    IF p_owner IS NOT NULL AND NOT EXISTS (SELECT 1 FROM owners_immo o WHERE o.id = p_owner) THEN
        PERFORM immo_raise('not_found', 'Eigentümer nicht gefunden', jsonb_build_object('owner_id', p_owner));
    END IF;
    IF p_value IS NULL OR jsonb_typeof(p_value) = 'null' THEN
        PERFORM immo_raise('param', 'Wert fehlt', jsonb_build_object('key', p_key));
    END IF;
    SELECT t.value_column INTO v_col FROM param_data_types_immo t WHERE t.code = v_type.data_type_code;
    CASE v_col
        WHEN 'value_numeric' THEN
            IF jsonb_typeof(p_value) NOT IN ('number', 'string') OR immo_try_numeric(p_value #>> '{}') IS NULL THEN
                PERFORM immo_raise('param', 'Der Wert muss eine Zahl sein', jsonb_build_object('key', p_key));
            END IF;
            v_num := immo_try_numeric(p_value #>> '{}');
            IF (v_type.min_value IS NOT NULL AND v_num < v_type.min_value) OR (v_type.max_value IS NOT NULL AND v_num > v_type.max_value) THEN
                PERFORM immo_raise('param_range', 'Wert außerhalb der zulässigen Grenzen',
                    jsonb_build_object('key', p_key, 'value', v_num, 'min', v_type.min_value, 'max', v_type.max_value));
            END IF;
        WHEN 'value_bool' THEN
            IF jsonb_typeof(p_value) <> 'boolean' THEN PERFORM immo_raise('param', 'Der Wert muss Ja oder Nein sein', jsonb_build_object('key', p_key)); END IF;
            v_bool := (p_value)::text::boolean;
        WHEN 'value_date' THEN
            v_dat := immo_try_date(p_value #>> '{}');
            IF v_dat IS NULL THEN PERFORM immo_raise('param', 'Der Wert muss ein Datum sein', jsonb_build_object('key', p_key)); END IF;
        WHEN 'value_json' THEN
            v_json := p_value;
        ELSE
            v_txt := p_value #>> '{}';
    END CASE;

    -- gleiche Mandantenzeile am selben Stichtag: aktualisieren
    SELECT p.id INTO v_prev FROM legal_params_immo p
     WHERE p.param_type_code = p_key AND p.region_code = v_region AND p.param_key = v_pkey AND NOT p.is_system
       AND p.owner_id IS NOT DISTINCT FROM p_owner AND p.valid_from = v_from;
    IF v_prev IS NOT NULL THEN
        UPDATE legal_params_immo SET value_numeric = v_num, value_text = v_txt, value_bool = v_bool, value_date = v_dat, value_json = v_json,
               override_reason = p_reason, source_name = 'Mandantenüberschreibung', verified_on = CURRENT_DATE, status_code = 'verified'
         WHERE id = v_prev;
        v_id := v_prev;
    ELSE
        -- vorherige Mandantenzeile derselben Reihe beenden, nächste später beginnende Zeile begrenzt die neue
        UPDATE legal_params_immo SET valid_to = v_from - 1
         WHERE param_type_code = p_key AND region_code = v_region AND param_key = v_pkey AND NOT is_system
           AND owner_id IS NOT DISTINCT FROM p_owner AND valid_from < v_from AND (valid_to IS NULL OR valid_to >= v_from);
        SELECT min(p.valid_from) - 1 INTO v_next FROM legal_params_immo p
         WHERE p.param_type_code = p_key AND p.region_code = v_region AND p.param_key = v_pkey AND NOT p.is_system
           AND p.owner_id IS NOT DISTINCT FROM p_owner AND p.valid_from > v_from;
        INSERT INTO legal_params_immo (param_type_code, region_code, param_key, value_numeric, value_text, value_bool, value_date, value_json,
                                       valid_from, valid_to, owner_id, override_reason, legal_ref, source_name, verified_on, status_code, is_system)
        VALUES (p_key, v_region, v_pkey, v_num, v_txt, v_bool, v_dat, v_json, v_from, v_next, p_owner, p_reason, v_type.legal_ref,
                'Mandantenüberschreibung', CURRENT_DATE, 'verified', false)
        RETURNING id INTO v_id;
    END IF;
    PERFORM immo_audit_event('update', NULL, v_id, p_reason, jsonb_build_object('table', 'legal_params_immo', 'key', p_key, 'region_code', v_region, 'value', p_value, 'valid_from', v_from));
    RETURN immo_ok(jsonb_build_object('param_id', v_id, 'param', immo_legal_param(p_key, v_region, v_from, v_pkey, p_owner)));
END
$$;

-- Parameter, deren Prüfung überfällig ist (verified_on älter als review_months) oder die noch keinen Prüfstand haben
CREATE OR REPLACE FUNCTION immo_legal_review_due(p_date date DEFAULT CURRENT_DATE) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
-- plpgsql: die Einstellung (Abschnitt C) ist weiter unten definiert, SQL-Funktionen lösen Namen schon beim Anlegen auf
BEGIN
    RETURN (SELECT COALESCE(jsonb_agg(jsonb_build_object(
               'param_id', p.id, 'key', p.param_type_code, 'name', t.name, 'region_code', p.region_code, 'param_key', p.param_key,
               'status_code', p.status_code, 'verified_on', p.verified_on, 'legal_ref', COALESCE(p.legal_ref, t.legal_ref),
               'due_since', CASE WHEN p.verified_on IS NULL THEN NULL ELSE (p.verified_on + make_interval(months => COALESCE(t.review_months, immo_setting_num('legal_param_review_months')::integer, 0)))::date END,
               'reason', CASE WHEN p.status_code = 'to_verify' THEN 'to_verify' WHEN p.verified_on IS NULL THEN 'no_verified_on' ELSE 'overdue' END)
           ORDER BY t.area_code, p.param_type_code, p.region_code, p.param_key), '[]'::jsonb)
      FROM legal_params_immo p
      JOIN legal_param_types_immo t ON t.code = p.param_type_code
      JOIN source_statuses_immo s ON s.code = p.status_code
     WHERE p.valid_from <= p_date AND (p.valid_to IS NULL OR p.valid_to >= p_date) AND s.usable
       AND (p.is_system OR NOT immo_blank(p.override_reason))
       AND (s.needs_review OR p.verified_on IS NULL
            OR (COALESCE(t.review_months, immo_setting_num('legal_param_review_months')::integer, 0) > 0 AND (p.verified_on + make_interval(months => COALESCE(t.review_months, immo_setting_num('legal_param_review_months')::integer, 0)))::date < p_date)));
END
$$;

-- C  Einstellungen --------------------------------------------------------------------------------------------------

CREATE OR REPLACE FUNCTION immo_setting_source(p_code text, p_owner integer DEFAULT NULL, p_building integer DEFAULT NULL, p_date date DEFAULT CURRENT_DATE) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
DECLARE
    v_def   setting_definitions_immo%ROWTYPE;
    v_owner integer := p_owner;
    v_row   settings_immo%ROWTYPE;
    v_text  text;
    v_dkey  text;
    v_date  date := COALESCE(p_date, CURRENT_DATE);
BEGIN
    SELECT * INTO v_def FROM setting_definitions_immo d WHERE d.code = p_code;
    IF NOT FOUND THEN
        PERFORM immo_raise('setting_unknown', 'Unbekannte Einstellung', jsonb_build_object('code', p_code));
    END IF;
    -- Haus: eigene Zeile des Hauses
    IF v_def.allow_building_scope AND p_building IS NOT NULL THEN
        SELECT * INTO v_row FROM settings_immo s WHERE s.setting_code = p_code AND s.building_id = p_building
           AND s.valid_from <= v_date AND (s.valid_to IS NULL OR s.valid_to >= v_date) ORDER BY s.valid_from DESC, s.id DESC LIMIT 1;
        IF FOUND THEN RETURN jsonb_build_object('level', 'building', 'row', to_jsonb(v_row)); END IF;
    END IF;
    -- Eigentümer: angegeben oder (eindeutig) aus dem Haus abgeleitet
    IF v_def.allow_owner_scope THEN
        IF v_owner IS NULL AND p_building IS NOT NULL THEN
            SELECT min(bo.owner_id) INTO v_owner FROM building_owners_immo bo
             WHERE bo.building_id = p_building AND bo.valid_from <= v_date AND (bo.valid_to IS NULL OR bo.valid_to >= v_date)
            HAVING count(DISTINCT bo.owner_id) = 1;
        END IF;
        IF v_owner IS NOT NULL THEN
            SELECT * INTO v_row FROM settings_immo s WHERE s.setting_code = p_code AND s.owner_id = v_owner
               AND s.valid_from <= v_date AND (s.valid_to IS NULL OR s.valid_to >= v_date) ORDER BY s.valid_from DESC, s.id DESC LIMIT 1;
            IF FOUND THEN RETURN jsonb_build_object('level', 'owner', 'row', to_jsonb(v_row)); END IF;
        END IF;
    END IF;
    SELECT * INTO v_row FROM settings_immo s WHERE s.setting_code = p_code AND s.owner_id IS NULL AND s.building_id IS NULL
       AND s.valid_from <= v_date AND (s.valid_to IS NULL OR s.valid_to >= v_date) ORDER BY s.valid_from DESC, s.id DESC LIMIT 1;
    IF FOUND THEN RETURN jsonb_build_object('level', 'global', 'row', to_jsonb(v_row)); END IF;
    -- Vorgabe des ERP (defaults_oserp, nur lesend), dann Vorgabe der Definition
    v_dkey := 'immo_' || regexp_replace(p_code, '^immo[._]', '');
    SELECT d.value INTO v_text FROM defaults_oserp d WHERE d.key = v_dkey;
    IF v_text IS NOT NULL THEN RETURN jsonb_build_object('level', 'erp_default', 'value', v_text); END IF;
    RETURN jsonb_build_object('level', 'default', 'value', v_def.default_value);
END
$$;

CREATE OR REPLACE FUNCTION immo_setting(p_code text, p_owner integer DEFAULT NULL, p_building integer DEFAULT NULL, p_date date DEFAULT CURRENT_DATE) RETURNS text LANGUAGE sql STABLE AS $$
    SELECT COALESCE(s -> 'row' ->> 'value_text', s -> 'row' -> 'value_json' #>> '{}', s ->> 'value')
      FROM (SELECT immo_setting_source(p_code, p_owner, p_building, p_date) AS s) x
$$;

CREATE OR REPLACE FUNCTION immo_setting_num(p_code text, p_owner integer DEFAULT NULL, p_building integer DEFAULT NULL, p_date date DEFAULT CURRENT_DATE) RETURNS numeric LANGUAGE sql STABLE AS $$
    SELECT immo_try_numeric(immo_setting(p_code, p_owner, p_building, p_date))
$$;

CREATE OR REPLACE FUNCTION immo_setting_bool(p_code text, p_owner integer DEFAULT NULL, p_building integer DEFAULT NULL, p_date date DEFAULT CURRENT_DATE) RETURNS boolean LANGUAGE sql STABLE AS $$
    SELECT CASE WHEN v IS NULL THEN NULL ELSE lower(btrim(v)) IN ('true', 't', '1', 'yes', 'ja', 'on') END
      FROM (SELECT immo_setting(p_code, p_owner, p_building, p_date) AS v) x
$$;

-- Wert gegen den Datentyp der Definition prüfen und normalisieren; liefert den zu speichernden Text
CREATE OR REPLACE FUNCTION immo_setting_normalize(p_code text, p_value text) RETURNS text LANGUAGE plpgsql STABLE AS $$
DECLARE
    v_def setting_definitions_immo%ROWTYPE;
    v_col text;
    v_num numeric;
    v_val text := btrim(p_value);
BEGIN
    SELECT * INTO v_def FROM setting_definitions_immo d WHERE d.code = p_code;
    SELECT t.value_column INTO v_col FROM param_data_types_immo t WHERE t.code = v_def.data_type_code;
    IF v_col = 'value_numeric' THEN
        v_num := immo_try_numeric(v_val);
        IF v_num IS NULL OR (v_def.data_type_code IN ('integer', 'months', 'days', 'years') AND v_num <> trunc(v_num)) THEN
            PERFORM immo_raise('setting_value', 'Der Wert hat nicht die erwartete Form', jsonb_build_object('code', p_code, 'type', v_def.data_type_code, 'value', p_value));
        END IF;
        v_val := trim_scale(v_num)::text;
    ELSIF v_col = 'value_bool' THEN
        IF lower(v_val) IN ('true', 't', '1', 'yes', 'ja', 'on') THEN v_val := 'true';
        ELSIF lower(v_val) IN ('false', 'f', '0', 'no', 'nein', 'off') THEN v_val := 'false';
        ELSE PERFORM immo_raise('setting_value', 'Der Wert muss Ja oder Nein sein', jsonb_build_object('code', p_code, 'value', p_value)); END IF;
    ELSIF v_col = 'value_date' THEN
        IF immo_try_date(v_val) IS NULL THEN PERFORM immo_raise('setting_value', 'Der Wert muss ein Datum sein', jsonb_build_object('code', p_code, 'value', p_value)); END IF;
    ELSIF v_col = 'value_json' THEN
        BEGIN PERFORM v_val::jsonb; EXCEPTION WHEN OTHERS THEN
            PERFORM immo_raise('setting_value', 'Der Wert muss gültiges JSON sein', jsonb_build_object('code', p_code));
        END;
    END IF;
    IF v_def.allowed_values IS NOT NULL AND jsonb_typeof(v_def.allowed_values) = 'array'
       AND NOT EXISTS (SELECT 1 FROM jsonb_array_elements_text(v_def.allowed_values) a(v) WHERE a.v = v_val) THEN
        PERFORM immo_raise('setting_value', 'Der Wert ist nicht erlaubt', jsonb_build_object('code', p_code, 'value', p_value, 'allowed', v_def.allowed_values));
    END IF;
    RETURN v_val;
END
$$;

CREATE OR REPLACE FUNCTION immo_setting_set(p_code text, p_value text, p_owner integer, p_building integer, p_valid_from date, p_reason text) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE
    v_def   setting_definitions_immo%ROWTYPE;
    v_from  date := COALESCE(p_valid_from, CURRENT_DATE);
    v_min   integer := COALESCE(immo_setting_num('compliance_reason_min_length')::integer, 10);
    v_val   text;
    v_same  integer;
    v_next  date;
    v_id    integer;
    v_locked integer;
BEGIN
    SELECT * INTO v_def FROM setting_definitions_immo d WHERE d.code = p_code;
    IF NOT FOUND THEN PERFORM immo_raise('setting_unknown', 'Unbekannte Einstellung', jsonb_build_object('code', p_code)); END IF;
    IF p_owner IS NOT NULL AND p_building IS NOT NULL THEN
        PERFORM immo_raise('setting_scope', 'Eine Einstellung gilt je Eigentümer oder je Haus, nicht für beide zugleich', jsonb_build_object('code', p_code));
    END IF;
    IF (p_owner IS NOT NULL AND NOT v_def.allow_owner_scope) OR (p_building IS NOT NULL AND NOT v_def.allow_building_scope) THEN
        PERFORM immo_raise('setting_scope', 'Diese Einstellung gibt es nicht auf dieser Ebene', jsonb_build_object('code', p_code, 'owner_id', p_owner, 'building_id', p_building));
    END IF;
    IF v_def.is_legal_relevant AND char_length(btrim(COALESCE(p_reason, ''))) < v_min THEN
        PERFORM immo_raise('reason_required', 'Für diese rechtlich relevante Einstellung ist eine Begründung nötig', jsonb_build_object('code', p_code, 'min_length', v_min));
    END IF;
    -- nie rückwirkend in festgeschriebene Abrechnungen hinein
    IF v_def.is_legal_relevant THEN
        SELECT s.id INTO v_locked FROM settlements_immo s
         WHERE s.is_locked AND s.period_to >= v_from
           AND (p_owner IS NULL OR s.owner_id = p_owner)
           AND (p_building IS NULL OR EXISTS (SELECT 1 FROM billing_group_members_immo m WHERE m.billing_group_id = s.billing_group_id AND m.building_id = p_building))
         LIMIT 1;
        IF v_locked IS NOT NULL THEN
            PERFORM immo_raise('setting_retroactive', 'Die Änderung würde eine fertiggestellte Abrechnung berühren', jsonb_build_object('code', p_code, 'settlement_id', v_locked, 'valid_from', v_from));
        END IF;
    END IF;

    IF p_value IS NULL THEN
        -- Zurücksetzen auf die Vorgabe: offene Zeile dieser Ebene beenden
        UPDATE settings_immo SET valid_to = v_from - 1, reason = COALESCE(p_reason, reason)
         WHERE setting_code = p_code AND owner_id IS NOT DISTINCT FROM p_owner AND building_id IS NOT DISTINCT FROM p_building
           AND valid_from < v_from AND (valid_to IS NULL OR valid_to >= v_from);
        PERFORM immo_audit_event('update', NULL, NULL, p_reason, jsonb_build_object('table', 'settings_immo', 'code', p_code, 'reset', true, 'valid_from', v_from));
        RETURN immo_ok(jsonb_build_object('code', p_code, 'reset', true, 'value', immo_setting(p_code, p_owner, p_building, v_from)));
    END IF;

    v_val := immo_setting_normalize(p_code, p_value);
    SELECT s.id INTO v_same FROM settings_immo s
     WHERE s.setting_code = p_code AND s.owner_id IS NOT DISTINCT FROM p_owner AND s.building_id IS NOT DISTINCT FROM p_building AND s.valid_from = v_from;
    IF v_same IS NOT NULL THEN
        UPDATE settings_immo SET value_text = v_val, reason = p_reason WHERE id = v_same;
        v_id := v_same;
    ELSE
        UPDATE settings_immo SET valid_to = v_from - 1
         WHERE setting_code = p_code AND owner_id IS NOT DISTINCT FROM p_owner AND building_id IS NOT DISTINCT FROM p_building
           AND valid_from < v_from AND (valid_to IS NULL OR valid_to >= v_from);
        SELECT min(s.valid_from) - 1 INTO v_next FROM settings_immo s
         WHERE s.setting_code = p_code AND s.owner_id IS NOT DISTINCT FROM p_owner AND s.building_id IS NOT DISTINCT FROM p_building AND s.valid_from > v_from;
        INSERT INTO settings_immo (setting_code, owner_id, building_id, value_text, valid_from, valid_to, reason)
        VALUES (p_code, p_owner, p_building, v_val, v_from, v_next, p_reason) RETURNING id INTO v_id;
    END IF;
    PERFORM immo_audit_event('update', NULL, v_id, p_reason, jsonb_build_object('table', 'settings_immo', 'code', p_code, 'value', CASE WHEN v_def.is_secret THEN '***' ELSE v_val END, 'valid_from', v_from));
    RETURN immo_ok(jsonb_build_object('id', v_id, 'code', p_code, 'value', v_val, 'valid_from', v_from, 'valid_to', v_next));
END
$$;

-- Fassung des Konsolidierungsdokuments 99: (Schlüssel, Wert, Eigentümer, Mitarbeiter)
CREATE OR REPLACE FUNCTION immo_setting_set(p_code text, p_value text, p_owner integer, p_employee integer) RETURNS jsonb LANGUAGE plpgsql AS $$
BEGIN
    IF p_employee IS NOT NULL THEN PERFORM set_config('oserp.employee_id', p_employee::text, true); END IF;
    RETURN immo_setting_set(p_code, p_value, p_owner, NULL::integer, CURRENT_DATE, 'Änderung über Mitarbeiter ' || COALESCE(p_employee::text, '-'));
END
$$;

CREATE OR REPLACE FUNCTION immo_setting_list(p_owner integer DEFAULT NULL, p_building integer DEFAULT NULL, p_date date DEFAULT CURRENT_DATE) RETURNS jsonb LANGUAGE sql STABLE AS $$
    SELECT COALESCE(jsonb_agg(jsonb_build_object(
               'code', d.code, 'name', d.name, 'group_code', d.group_code, 'data_type_code', d.data_type_code, 'default_value', d.default_value,
               'allowed_values', d.allowed_values, 'allowed_value_labels', d.allowed_value_labels, 'allow_owner_scope', d.allow_owner_scope, 'allow_building_scope', d.allow_building_scope,
               'is_legal_relevant', d.is_legal_relevant, 'is_secret', d.is_secret, 'description', d.description,
               'level', src ->> 'level',
               'value', CASE WHEN d.is_secret THEN '***' ELSE COALESCE(src -> 'row' ->> 'value_text', src -> 'row' -> 'value_json' #>> '{}', src ->> 'value') END,
               -- Bezeichnung des gewählten Werts: Auswahlwerte aus allowed_value_labels, Ja/Nein bei Schaltern; sonst null (Oberfläche zeigt den Wert selbst)
               'value_label', CASE WHEN d.is_secret THEN NULL
                                   ELSE COALESCE(d.allowed_value_labels ->> COALESCE(src -> 'row' ->> 'value_text', src -> 'row' -> 'value_json' #>> '{}', src ->> 'value'),
                                                 CASE WHEN d.data_type_code = 'boolean' THEN CASE lower(COALESCE(src -> 'row' ->> 'value_text', src -> 'row' -> 'value_json' #>> '{}', src ->> 'value'))
                                                      WHEN 'true' THEN 'Ja' WHEN 'false' THEN 'Nein' END END) END,
               'valid_from', src -> 'row' ->> 'valid_from', 'reason', src -> 'row' ->> 'reason') ORDER BY d.group_code, d.sort, d.code), '[]'::jsonb)
      FROM setting_definitions_immo d
      CROSS JOIN LATERAL (SELECT immo_setting_source(d.code, p_owner, p_building, p_date) AS src) s
     WHERE d.active
$$;

-- D  Nummernkreise --------------------------------------------------------------------------------------------------

-- Kreis wählen: Zeile mit Code, gültig am Stichtag; Zeile des Eigentümers vor der allgemeinen Zeile
CREATE OR REPLACE FUNCTION immo_number_range(p_range_code text, p_owner integer, p_date date) RETURNS number_ranges_immo LANGUAGE sql STABLE AS $$
    SELECT r.* FROM number_ranges_immo r
     WHERE r.code = p_range_code AND r.active AND r.valid_from <= p_date AND (r.valid_to IS NULL OR r.valid_to >= p_date)
       AND (r.owner_id IS NULL OR r.owner_id = p_owner)
     ORDER BY (r.owner_id IS NOT NULL) DESC, r.valid_from DESC, r.id DESC LIMIT 1
$$;

-- Zählerschlüssel nach Rücksetzmodus: Zeitraum | owner:<id> | building:<id>, leer = fortlaufend
CREATE OR REPLACE FUNCTION immo_number_counter_key(p_mode text, p_owner integer, p_building integer, p_date date) RETURNS text LANGUAGE plpgsql STABLE AS $$
DECLARE
    v_mode number_reset_modes_immo%ROWTYPE;
    v_parts text[] := ARRAY[]::text[];
BEGIN
    SELECT * INTO v_mode FROM number_reset_modes_immo m WHERE m.code = p_mode;
    IF NOT FOUND THEN PERFORM immo_raise('reset_mode_unknown', 'Unbekannter Rücksetzmodus', jsonb_build_object('reset_mode_code', p_mode)); END IF;
    IF v_mode.period_code = 'year' THEN v_parts := v_parts || to_char(p_date, 'YYYY');
    ELSIF v_mode.period_code = 'month' THEN v_parts := v_parts || to_char(p_date, 'YYYY-MM'); END IF;
    IF v_mode.per_owner THEN
        IF p_owner IS NULL THEN PERFORM immo_raise('owner_required', 'Die Nummern werden je Eigentümer vergeben; bitte einen Eigentümer angeben', jsonb_build_object('reset_mode_code', p_mode)); END IF;
        v_parts := v_parts || ('owner:' || p_owner);
    END IF;
    IF v_mode.per_building THEN
        IF p_building IS NULL THEN PERFORM immo_raise('building_required', 'Die Nummern werden je Haus vergeben; bitte ein Haus angeben', jsonb_build_object('reset_mode_code', p_mode)); END IF;
        v_parts := v_parts || ('building:' || p_building);
    END IF;
    RETURN array_to_string(v_parts, '|');
END
$$;

-- Muster füllen: {YYYY} {YY} {MM} {OWNER} {BUILDING} {N<k>} (Laufnummer mit k Stellen, führende Nullen)
CREATE OR REPLACE FUNCTION immo_number_format(p_pattern text, p_seq bigint, p_date date, p_owner integer, p_building integer) RETURNS text LANGUAGE plpgsql STABLE AS $$
DECLARE
    v_out text := p_pattern;
    v_m   text[];
    v_own text;
    v_bld text;
BEGIN
    IF p_pattern LIKE '%{OWNER}%' THEN
        SELECT COALESCE(NULLIF(btrim(o.code), ''), o.id::text) INTO v_own FROM owners_immo o WHERE o.id = p_owner;
        IF v_own IS NULL THEN PERFORM immo_raise('owner_required', 'Für diese Nummernvergabe muss ein Eigentümer angegeben sein', jsonb_build_object('pattern', p_pattern)); END IF;
        v_out := replace(v_out, '{OWNER}', v_own);
    END IF;
    IF p_pattern LIKE '%{BUILDING}%' THEN
        SELECT COALESCE(NULLIF(btrim(b.code), ''), b.id::text) INTO v_bld FROM buildings_immo b WHERE b.id = p_building;
        IF v_bld IS NULL THEN PERFORM immo_raise('building_required', 'Für diese Nummernvergabe muss ein Haus angegeben sein', jsonb_build_object('pattern', p_pattern)); END IF;
        v_out := replace(v_out, '{BUILDING}', v_bld);
    END IF;
    v_out := replace(replace(replace(v_out, '{YYYY}', to_char(p_date, 'YYYY')), '{YY}', to_char(p_date, 'YY')), '{MM}', to_char(p_date, 'MM'));
    LOOP
        v_m := regexp_match(v_out, '\{N([0-9]{1,2})\}');
        EXIT WHEN v_m IS NULL;
        -- lpad würde zu lange Nummern rechts abschneiden (12345 wird zu 1234 bei {N4}) und so Nummern doppelt vergeben: nie kürzen
        v_out := regexp_replace(v_out, '\{N' || v_m[1] || '\}',
                     CASE WHEN length(p_seq::text) >= v_m[1]::integer THEN p_seq::text ELSE lpad(p_seq::text, v_m[1]::integer, '0') END);
    END LOOP;
    RETURN v_out;
END
$$;

-- Pflichten des Musters prüfen (sonst entstünden doppelte Nummern)
CREATE OR REPLACE FUNCTION immo_number_pattern_check(p_pattern text, p_reset_mode text) RETURNS void LANGUAGE plpgsql STABLE AS $$
DECLARE
    v_mode number_reset_modes_immo%ROWTYPE;
BEGIN
    IF p_pattern IS NULL OR p_pattern !~ '\{N[0-9]{1,2}\}' THEN
        PERFORM immo_raise('pattern_invalid', 'Das Muster braucht eine Laufnummer, zum Beispiel {N4}', jsonb_build_object('pattern', p_pattern));
    END IF;
    IF regexp_replace(p_pattern, '\{(YYYY|YY|MM|OWNER|BUILDING|N[0-9]{1,2})\}', '', 'g') ~ '[{}]' THEN
        PERFORM immo_raise('pattern_invalid', 'Das Muster enthält einen unbekannten Platzhalter', jsonb_build_object('pattern', p_pattern));
    END IF;
    SELECT * INTO v_mode FROM number_reset_modes_immo m WHERE m.code = p_reset_mode;
    IF NOT FOUND THEN PERFORM immo_raise('reset_mode_unknown', 'Unbekannter Rücksetzmodus', jsonb_build_object('reset_mode_code', p_reset_mode)); END IF;
    IF (v_mode.period_code = 'year' AND p_pattern !~ '\{YY(YY)?\}')
       OR (v_mode.period_code = 'month' AND (p_pattern !~ '\{YY(YY)?\}' OR p_pattern !~ '\{MM\}')) THEN
        PERFORM immo_raise('pattern_invalid', 'Das Muster muss den Zeitraum enthalten, nach dem die Zählung neu beginnt (zum Beispiel das Jahr)', jsonb_build_object('pattern', p_pattern, 'reset_mode_code', p_reset_mode));
    END IF;
END
$$;

CREATE OR REPLACE FUNCTION immo_next_number(p_range_code text, p_entity_type text DEFAULT NULL, p_entity_id bigint DEFAULT NULL, p_owner integer DEFAULT NULL, p_building integer DEFAULT NULL, p_date date DEFAULT CURRENT_DATE) RETURNS text LANGUAGE plpgsql AS $$
DECLARE
    v_range  number_ranges_immo%ROWTYPE;
    v_mode   number_reset_modes_immo%ROWTYPE;
    v_date   date := COALESCE(p_date, CURRENT_DATE);
    v_key    text;
    v_seq    bigint;
    v_fmt    text;
    v_code   text;
BEGIN
    v_range := immo_number_range(p_range_code, p_owner, v_date);
    IF v_range.id IS NULL THEN
        PERFORM immo_raise('number_range_unknown', 'Kein gültiger Nummernkreis', jsonb_build_object('range_code', p_range_code, 'date', v_date));
    END IF;
    v_key := immo_number_counter_key(v_range.reset_mode_code, p_owner, p_building, v_date);
    v_fmt := immo_number_format(v_range.pattern, 1, v_date, p_owner, p_building);   -- prüft Eigentümer/Haus vor dem Verbrauch
    -- Atomar: gleiche Transaktion wie der Beleg; ein Rollback nimmt die Nummer zurück (lückenlos). Der Konfliktzweig sperrt die Zeile.
    INSERT INTO number_counters_immo (range_id, counter_key, last_value)
    VALUES (v_range.id, v_key, COALESCE(v_range.start_value, 1))
    ON CONFLICT (range_id, counter_key) DO UPDATE SET last_value = number_counters_immo.last_value + COALESCE(v_range.step, 1), updated_at = now()
    RETURNING last_value INTO v_seq;
    v_fmt := immo_number_format(v_range.pattern, v_seq, v_date, p_owner, p_building);
    SELECT * INTO v_mode FROM number_reset_modes_immo m WHERE m.code = v_range.reset_mode_code;
    v_code := v_range.code;
    IF v_mode.per_owner AND v_range.pattern NOT LIKE '%{OWNER}%' THEN v_code := v_code || '#owner:' || p_owner; END IF;
    IF v_mode.per_building AND v_range.pattern NOT LIKE '%{BUILDING}%' THEN v_code := v_code || '#building:' || p_building; END IF;
    INSERT INTO issued_numbers_immo (range_id, range_code, counter_key, sequence_value, formatted, entity_type, entity_id, issued_by)
    VALUES (v_range.id, v_code, v_key, v_seq, v_fmt, COALESCE(p_entity_type, v_range.entity_type), p_entity_id, immo_current_employee());
    RETURN v_fmt;
END
$$;

-- Fassung des Konsolidierungsdokuments 99: (Kreis, Eigentümer, Stichtag)
CREATE OR REPLACE FUNCTION immo_next_number(p_range text, p_owner integer, p_on date) RETURNS text LANGUAGE sql AS $$
    SELECT immo_next_number(p_range, NULL::text, NULL::bigint, p_owner, NULL::integer, p_on)
$$;

-- Vorschau ohne Verbrauch: die Nummer, die der nächste Aufruf vergäbe
CREATE OR REPLACE FUNCTION immo_number_preview(p_range_code text, p_owner integer DEFAULT NULL, p_building integer DEFAULT NULL, p_date date DEFAULT CURRENT_DATE) RETURNS text LANGUAGE plpgsql STABLE AS $$
DECLARE
    v_range number_ranges_immo%ROWTYPE;
    v_date  date := COALESCE(p_date, CURRENT_DATE);
    v_key   text;
    v_last  bigint;
BEGIN
    v_range := immo_number_range(p_range_code, p_owner, v_date);
    IF v_range.id IS NULL THEN
        PERFORM immo_raise('number_range_unknown', 'Kein gültiger Nummernkreis', jsonb_build_object('range_code', p_range_code, 'date', v_date));
    END IF;
    v_key := immo_number_counter_key(v_range.reset_mode_code, p_owner, p_building, v_date);
    SELECT c.last_value INTO v_last FROM number_counters_immo c WHERE c.range_id = v_range.id AND c.counter_key = v_key;
    RETURN immo_number_format(v_range.pattern, CASE WHEN v_last IS NULL THEN COALESCE(v_range.start_value, 1) ELSE v_last + COALESCE(v_range.step, 1) END, v_date, p_owner, p_building);
END
$$;

-- Nummer stornieren: bleibt belegt (nie wiederverwendet), wird als storniert markiert
CREATE OR REPLACE FUNCTION immo_void_number(p_range_code text, p_formatted text, p_reason text) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE
    v_ids bigint[];
BEGIN
    IF immo_blank(p_reason) THEN PERFORM immo_raise('reason_required', 'Für die Stornierung ist eine Begründung nötig'); END IF;
    SELECT array_agg(i.id) INTO v_ids FROM issued_numbers_immo i
     WHERE (i.range_code = p_range_code OR i.range_code LIKE p_range_code || '#%') AND i.formatted = p_formatted;
    IF v_ids IS NULL THEN PERFORM immo_raise('not_found', 'Nummer nicht gefunden', jsonb_build_object('range_code', p_range_code, 'formatted', p_formatted)); END IF;
    IF cardinality(v_ids) > 1 THEN PERFORM immo_raise('ambiguous', 'Die Nummer ist in mehreren Zählergruppen vergeben', jsonb_build_object('range_code', p_range_code, 'formatted', p_formatted)); END IF;
    UPDATE issued_numbers_immo SET is_void = true, void_reason = p_reason, voided_at = now() WHERE id = v_ids[1] AND NOT is_void;
    PERFORM immo_audit_event('update', NULL, v_ids[1], p_reason, jsonb_build_object('table', 'issued_numbers_immo', 'formatted', p_formatted, 'void', true));
    RETURN immo_ok(jsonb_build_object('id', v_ids[1], 'formatted', p_formatted, 'is_void', true));
END
$$;

CREATE OR REPLACE FUNCTION immo_number_range_save(p_code text, p_pattern text, p_reset_mode text, p_owner integer, p_start_value bigint, p_valid_from date, p_name text DEFAULT NULL, p_entity_type text DEFAULT NULL, p_step integer DEFAULT 1) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE
    v_from date := COALESCE(p_valid_from, CURRENT_DATE);
    v_id   integer;
    v_used boolean;
    v_old  number_ranges_immo%ROWTYPE;
    v_prev text;
BEGIN
    IF immo_blank(p_code) OR p_code !~ '^[a-z][a-z0-9_]{1,40}$' THEN
        PERFORM immo_raise('param', 'Der Code des Nummernkreises besteht aus Kleinbuchstaben, Ziffern und Unterstrichen', jsonb_build_object('code', p_code));
    END IF;
    PERFORM immo_number_pattern_check(p_pattern, COALESCE(p_reset_mode, 'yearly'));
    IF COALESCE(p_step, 1) < 1 OR COALESCE(p_start_value, 1) < 0 THEN PERFORM immo_raise('param', 'Schrittweite und Startwert müssen positiv sein'); END IF;
    IF p_owner IS NOT NULL AND NOT EXISTS (SELECT 1 FROM owners_immo o WHERE o.id = p_owner) THEN
        PERFORM immo_raise('not_found', 'Eigentümer nicht gefunden', jsonb_build_object('owner_id', p_owner));
    END IF;
    SELECT * INTO v_old FROM number_ranges_immo r WHERE r.code = p_code AND r.owner_id IS NOT DISTINCT FROM p_owner AND r.valid_from = v_from;
    IF FOUND THEN
        -- schon vergebene Nummern ändern sich nicht: Muster und Rücksetzmodus bleiben nach der ersten Vergabe fest
        SELECT EXISTS (SELECT 1 FROM issued_numbers_immo i WHERE i.range_id = v_old.id) INTO v_used;
        IF v_used AND (v_old.pattern <> p_pattern OR v_old.reset_mode_code <> COALESCE(p_reset_mode, 'yearly')) THEN
            PERFORM immo_raise('number_range_in_use', 'Aus diesem Nummernkreis wurden schon Nummern vergeben; er lässt sich nicht mehr ändern. Bitte einen neuen Nummernkreis mit späterem Beginn anlegen.', jsonb_build_object('range_id', v_old.id));
        END IF;
        UPDATE number_ranges_immo SET pattern = p_pattern, reset_mode_code = COALESCE(p_reset_mode, 'yearly'), start_value = COALESCE(p_start_value, 1),
               step = COALESCE(p_step, 1), name = COALESCE(p_name, name), entity_type = COALESCE(p_entity_type, entity_type), active = true WHERE id = v_old.id;
        v_id := v_old.id;
    ELSE
        UPDATE number_ranges_immo SET valid_to = v_from - 1 WHERE code = p_code AND owner_id IS NOT DISTINCT FROM p_owner AND valid_from < v_from AND (valid_to IS NULL OR valid_to >= v_from);
        INSERT INTO number_ranges_immo (code, name, owner_id, entity_type, pattern, start_value, step, reset_mode_code, valid_from)
        VALUES (p_code, COALESCE(p_name, p_code), p_owner, p_entity_type, p_pattern, COALESCE(p_start_value, 1), COALESCE(p_step, 1), COALESCE(p_reset_mode, 'yearly'), v_from)
        RETURNING id INTO v_id;
    END IF;
    -- Vorschau nur, wenn das Muster ohne weitere Angaben (Eigentümer, Haus) auskommt
    BEGIN
        v_prev := immo_number_preview(p_code, p_owner, NULL, GREATEST(v_from, CURRENT_DATE));
    EXCEPTION WHEN SQLSTATE 'P0001' THEN
        v_prev := NULL;
    END;
    RETURN immo_ok(jsonb_build_object('id', v_id, 'code', p_code, 'pattern', p_pattern, 'preview', v_prev));
END
$$;

CREATE OR REPLACE FUNCTION immo_number_range_list() RETURNS jsonb LANGUAGE sql STABLE AS $$
    SELECT COALESCE(jsonb_agg(jsonb_build_object(
               'id', r.id, 'code', r.code, 'name', r.name, 'owner_id', r.owner_id, 'entity_type', r.entity_type, 'pattern', r.pattern,
               'start_value', r.start_value, 'step', r.step, 'reset_mode_code', r.reset_mode_code, 'valid_from', r.valid_from, 'valid_to', r.valid_to,
               'active', r.active, 'issued_count', (SELECT count(*) FROM issued_numbers_immo i WHERE i.range_id = r.id),
               'last_formatted', (SELECT i.formatted FROM issued_numbers_immo i WHERE i.range_id = r.id ORDER BY i.id DESC LIMIT 1))
           ORDER BY r.code, r.owner_id NULLS FIRST, r.valid_from), '[]'::jsonb)
      FROM number_ranges_immo r
$$;

-- E  Rechte ---------------------------------------------------------------------------------------------------------

-- Offener Mandant: Rechteprüfung aus und keine einzige Geltungsbereichszeile angelegt (Eigenbetrieb)
CREATE OR REPLACE FUNCTION immo_rights_open() RETURNS boolean LANGUAGE sql STABLE AS $$
    SELECT NOT COALESCE(immo_setting_bool('rights_enforced'), false) AND NOT EXISTS (SELECT 1 FROM user_scopes_immo)
$$;

CREATE OR REPLACE FUNCTION immo_scope_of(p_employee integer DEFAULT NULL, p_on date DEFAULT CURRENT_DATE) RETURNS TABLE (role_code text, owner_id integer, plot_id integer, building_id integer) LANGUAGE sql STABLE AS $$
    SELECT s.role_code, s.owner_id, s.plot_id, s.building_id
      FROM user_scopes_immo s
     WHERE s.employee_id = COALESCE(p_employee, immo_current_employee()) AND s.valid_from <= p_on AND (s.valid_to IS NULL OR s.valid_to >= p_on)
$$;

-- Gibt es mindestens einen uneingeschränkten Administrator (gültig heute)?
CREATE OR REPLACE FUNCTION immo_has_global_admin() RETURNS boolean LANGUAGE sql STABLE AS $$
    SELECT EXISTS (SELECT 1 FROM user_scopes_immo s WHERE s.role_code = 'admin' AND s.owner_id IS NULL AND s.plot_id IS NULL AND s.building_id IS NULL
                      AND s.valid_from <= CURRENT_DATE AND (s.valid_to IS NULL OR s.valid_to >= CURRENT_DATE))
$$;

-- Fassung des Vertrags 99: (Mitarbeiter, Aktion, Eigentümer, Haus). Ohne Mitarbeiter (Wartung, Update, Cron) gilt die Prüfung als bestanden:
-- die PHP-Schicht reicht immer die Sitzungs-Benutzerkennung durch und die API-Funktionen verlangen sie (immo_require_user).
CREATE OR REPLACE FUNCTION immo_user_can(p_employee integer, p_action text, p_owner integer DEFAULT NULL, p_building integer DEFAULT NULL, p_plot integer DEFAULT NULL) RETURNS boolean LANGUAGE plpgsql STABLE AS $$
DECLARE
    v_emp integer := COALESCE(p_employee, immo_current_employee());
    v_any boolean := p_owner IS NULL AND p_building IS NULL AND p_plot IS NULL;
BEGIN
    IF v_emp IS NULL OR immo_rights_open() THEN RETURN true; END IF;
    IF NOT EXISTS (SELECT 1 FROM permission_actions_immo a WHERE a.code = p_action AND a.active) THEN RETURN false; END IF;
    -- Notzugang: gibt es keinen uneingeschränkten Administrator, darf jeder Rollen und Einstellungen pflegen (sonst Aussperrung)
    IF p_action IN ('roles.manage', 'settings.manage') AND NOT immo_has_global_admin() THEN RETURN true; END IF;
    RETURN EXISTS (
        SELECT 1
          FROM user_scopes_immo s
          JOIN module_roles_immo r ON r.code = s.role_code AND r.active AND NOT r.is_portal
          JOIN role_permissions_immo rp ON rp.role_code = s.role_code AND rp.action_code = p_action
         WHERE s.employee_id = v_emp AND s.valid_from <= CURRENT_DATE AND (s.valid_to IS NULL OR s.valid_to >= CURRENT_DATE)
           AND (
                (s.owner_id IS NULL AND s.plot_id IS NULL AND s.building_id IS NULL)
                OR v_any
                OR (p_owner IS NOT NULL AND s.owner_id = p_owner)
                OR (p_building IS NOT NULL AND (
                        s.building_id = p_building
                        OR (s.plot_id IS NOT NULL AND EXISTS (SELECT 1 FROM plot_buildings_immo pb WHERE pb.plot_id = s.plot_id AND pb.building_id = p_building))
                        OR (s.owner_id IS NOT NULL AND EXISTS (SELECT 1 FROM building_owners_immo bo WHERE bo.building_id = p_building AND bo.owner_id = s.owner_id
                               AND bo.valid_from <= CURRENT_DATE AND (bo.valid_to IS NULL OR bo.valid_to >= CURRENT_DATE)))))
                OR (p_plot IS NOT NULL AND (
                        s.plot_id = p_plot
                        OR (s.owner_id IS NOT NULL AND EXISTS (SELECT 1 FROM ownerships_immo o WHERE o.plot_id = p_plot AND o.holder_owner_id = s.owner_id
                               AND o.valid_from <= CURRENT_DATE AND (o.valid_to IS NULL OR o.valid_to >= CURRENT_DATE)))))
           ));
END
$$;

-- Fassung des Vertrags 70: (Aktion, Mitarbeiter, Eigentümer, Grundstück, Haus)
CREATE OR REPLACE FUNCTION immo_user_can(p_action text, p_employee integer DEFAULT NULL, p_owner integer DEFAULT NULL, p_plot integer DEFAULT NULL, p_building integer DEFAULT NULL) RETURNS boolean LANGUAGE sql STABLE AS $$
    SELECT immo_user_can(p_employee, p_action, p_owner, p_building, p_plot)
$$;

-- Wirft IMMO_FORBIDDEN; sensible Aktionen werden einmal je Transaktion protokolliert (read_sensitive)
CREATE OR REPLACE FUNCTION immo_require(p_employee integer, p_action text, p_owner integer DEFAULT NULL, p_building integer DEFAULT NULL, p_plot integer DEFAULT NULL) RETURNS void LANGUAGE plpgsql AS $$
DECLARE
    v_emp integer := COALESCE(p_employee, immo_current_employee());
BEGIN
    IF NOT immo_user_can(v_emp, p_action, p_owner, p_building, p_plot) THEN
        PERFORM immo_raise('forbidden', 'Keine Berechtigung für diese Aktion', jsonb_build_object('action', p_action, 'employee_id', v_emp, 'owner_id', p_owner, 'building_id', p_building, 'plot_id', p_plot));
    END IF;
    IF v_emp IS NOT NULL AND EXISTS (SELECT 1 FROM permission_actions_immo a WHERE a.code = p_action AND a.is_sensitive)
       AND NOT EXISTS (SELECT 1 FROM audit_logs_immo l WHERE l.transaction_id = txid_current() AND l.action_code = 'read_sensitive'
                          AND l.employee_id = v_emp AND l.reason = p_action) THEN
        PERFORM immo_audit_event('read_sensitive', NULL, NULL, p_action, jsonb_build_object('action', p_action, 'owner_id', p_owner, 'building_id', p_building, 'plot_id', p_plot));
    END IF;
END
$$;

CREATE OR REPLACE FUNCTION immo_require(p_action text, p_employee integer DEFAULT NULL, p_owner integer DEFAULT NULL, p_plot integer DEFAULT NULL, p_building integer DEFAULT NULL) RETURNS void LANGUAGE sql AS $$
    SELECT immo_require(p_employee, p_action, p_owner, p_building, p_plot)
$$;

-- Aktionen ohne Objektbezug (Einstellungen, Rechtsparameter, Protokoll, Rollen ...) verlangen einen uneingeschränkten Geltungsbereich
CREATE OR REPLACE FUNCTION immo_require_global(p_action text) RETURNS void LANGUAGE plpgsql AS $$
DECLARE
    v_emp integer := immo_current_employee();
BEGIN
    PERFORM immo_require_user();
    IF immo_rights_open() OR p_action IN ('roles.manage', 'settings.manage') AND NOT immo_has_global_admin() THEN
        RETURN;
    END IF;
    IF NOT EXISTS (
        SELECT 1 FROM user_scopes_immo s
          JOIN module_roles_immo r ON r.code = s.role_code AND r.active AND NOT r.is_portal
          JOIN role_permissions_immo rp ON rp.role_code = s.role_code AND rp.action_code = p_action
         WHERE s.employee_id = v_emp AND s.valid_from <= CURRENT_DATE AND (s.valid_to IS NULL OR s.valid_to >= CURRENT_DATE)
           AND s.owner_id IS NULL AND s.plot_id IS NULL AND s.building_id IS NULL) THEN
        PERFORM immo_raise('forbidden', 'Keine uneingeschränkte Berechtigung für diese Aktion', jsonb_build_object('action', p_action, 'employee_id', v_emp));
    END IF;
    PERFORM immo_require(v_emp, p_action);
END
$$;

CREATE OR REPLACE FUNCTION immo_require_user() RETURNS integer LANGUAGE plpgsql STABLE AS $$
DECLARE
    v_emp integer := immo_current_employee();
BEGIN
    IF v_emp IS NULL THEN
        PERFORM immo_raise('forbidden', 'Keine Benutzerkennung in der Sitzung');
    END IF;
    RETURN v_emp;
END
$$;

CREATE OR REPLACE FUNCTION immo_my_permissions(p_employee integer DEFAULT NULL) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
DECLARE
    v_emp  integer := COALESCE(p_employee, immo_current_employee());
    v_open boolean := immo_rights_open();
BEGIN
    RETURN jsonb_build_object(
        'employee_id', v_emp, 'rights_open', v_open, 'rights_enforced', COALESCE(immo_setting_bool('rights_enforced'), false),
        'scopes', COALESCE((SELECT jsonb_agg(jsonb_build_object('role_code', s.role_code, 'owner_id', s.owner_id, 'plot_id', s.plot_id, 'building_id', s.building_id,
                                                               'valid_from', s.valid_from, 'valid_to', s.valid_to) ORDER BY s.id)
                              FROM user_scopes_immo s WHERE s.employee_id = v_emp AND s.valid_from <= CURRENT_DATE AND (s.valid_to IS NULL OR s.valid_to >= CURRENT_DATE)), '[]'::jsonb),
        'actions', COALESCE((SELECT jsonb_agg(a.code ORDER BY a.sort)
                               FROM permission_actions_immo a WHERE a.active AND (v_open OR v_emp IS NULL OR immo_user_can(v_emp, a.code))), '[]'::jsonb));
END
$$;

CREATE OR REPLACE FUNCTION immo_roles_list() RETURNS jsonb LANGUAGE sql STABLE AS $$
    SELECT COALESCE(jsonb_agg(jsonb_build_object(
               'code', r.code, 'name', r.name, 'description', r.description, 'is_system', r.is_system, 'is_portal', r.is_portal, 'active', r.active,
               'actions', COALESCE((SELECT jsonb_agg(rp.action_code ORDER BY a.sort) FROM role_permissions_immo rp JOIN permission_actions_immo a ON a.code = rp.action_code WHERE rp.role_code = r.code), '[]'::jsonb))
           ORDER BY r.sort, r.code), '[]'::jsonb)
      FROM module_roles_immo r
$$;

-- Rechte einer Mandantenrolle setzen (Systemrollen sind fest); legt die Rolle an, wenn sie fehlt und ein Name angegeben ist
CREATE OR REPLACE FUNCTION immo_role_permissions_save(p_role_code text, p_actions text[], p_name text DEFAULT NULL) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE
    v_role module_roles_immo%ROWTYPE;
    v_bad  text[];
BEGIN
    IF immo_blank(p_role_code) THEN PERFORM immo_raise('param', 'Der Rollencode fehlt'); END IF;
    SELECT * INTO v_role FROM module_roles_immo r WHERE r.code = p_role_code;
    IF NOT FOUND THEN
        IF immo_blank(p_name) OR p_role_code !~ '^[a-z][a-z0-9_]{2,30}$' THEN
            PERFORM immo_raise('not_found', 'Rolle nicht gefunden; zum Anlegen Name und Code (Kleinbuchstaben, Ziffern, Unterstrich) angeben', jsonb_build_object('role_code', p_role_code));
        END IF;
        INSERT INTO module_roles_immo (code, name, sort, active, is_system, is_portal) VALUES (p_role_code, p_name, 900, true, false, false);
    ELSIF v_role.is_system THEN
        PERFORM immo_raise('system_row', 'Systemrollen sind fest; für abweichende Rechte eine eigene Rolle anlegen', jsonb_build_object('role_code', p_role_code));
    END IF;
    SELECT array_agg(x) INTO v_bad FROM unnest(COALESCE(p_actions, ARRAY[]::text[])) x WHERE NOT EXISTS (SELECT 1 FROM permission_actions_immo a WHERE a.code = x AND a.active);
    IF v_bad IS NOT NULL THEN PERFORM immo_raise('action_unknown', 'Unbekannte Aktion', jsonb_build_object('actions', v_bad)); END IF;
    DELETE FROM role_permissions_immo WHERE role_code = p_role_code AND action_code <> ALL (COALESCE(p_actions, ARRAY[]::text[]));
    INSERT INTO role_permissions_immo (role_code, action_code, is_system)
    SELECT p_role_code, x, false FROM (SELECT DISTINCT unnest(COALESCE(p_actions, ARRAY[]::text[])) AS x) q
     WHERE NOT EXISTS (SELECT 1 FROM role_permissions_immo rp WHERE rp.role_code = p_role_code AND rp.action_code = q.x);
    PERFORM immo_audit_event('update', NULL, NULL, p_role_code, jsonb_build_object('table', 'role_permissions_immo', 'role_code', p_role_code, 'actions', to_jsonb(p_actions)));
    RETURN immo_ok(jsonb_build_object('role_code', p_role_code, 'actions', to_jsonb(COALESCE(p_actions, ARRAY[]::text[]))));
END
$$;

CREATE OR REPLACE FUNCTION immo_user_scope_list(p_employee integer DEFAULT NULL) RETURNS jsonb LANGUAGE sql STABLE AS $$
    SELECT COALESCE(jsonb_agg(jsonb_build_object(
               'id', s.id, 'employee_id', s.employee_id, 'employee_name', e.name, 'role_code', s.role_code, 'role_name', r.name,
               'owner_id', s.owner_id, 'plot_id', s.plot_id, 'building_id', s.building_id, 'valid_from', s.valid_from, 'valid_to', s.valid_to, 'note', s.note)
           ORDER BY s.employee_id, s.valid_from, s.id), '[]'::jsonb)
      FROM user_scopes_immo s
      JOIN module_roles_immo r ON r.code = s.role_code
      LEFT JOIN employee e ON e.id = s.employee_id
     WHERE p_employee IS NULL OR s.employee_id = p_employee
$$;

CREATE OR REPLACE FUNCTION immo_user_scope_save(p_employee integer, p_role_code text, p_owner integer, p_plot integer, p_building integer, p_valid_from date, p_valid_to date, p_id integer DEFAULT NULL, p_note text DEFAULT NULL) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE
    v_id    integer;
    v_first boolean := NOT EXISTS (SELECT 1 FROM user_scopes_immo);
    v_from  date := COALESCE(p_valid_from, CURRENT_DATE);
    v_caller integer := immo_current_employee();
    v_old   user_scopes_immo%ROWTYPE;
BEGIN
    IF NOT EXISTS (SELECT 1 FROM employee e WHERE e.id = p_employee AND COALESCE(e.deleted, false) = false) THEN
        PERFORM immo_raise('not_found', 'Mitarbeiter nicht gefunden', jsonb_build_object('employee_id', p_employee));
    END IF;
    IF NOT EXISTS (SELECT 1 FROM module_roles_immo r WHERE r.code = p_role_code AND r.active AND NOT r.is_portal) THEN
        PERFORM immo_raise('role_unknown', 'Unbekannte oder nicht vergebbare Rolle', jsonb_build_object('role_code', p_role_code));
    END IF;
    IF num_nonnulls(p_owner, p_plot, p_building) > 1 THEN
        PERFORM immo_raise('scope', 'Eine Berechtigung gilt für höchstens einen Eigentümer, ein Grundstück oder ein Haus', jsonb_build_object('employee_id', p_employee));
    END IF;
    IF p_valid_to IS NOT NULL AND p_valid_to < v_from THEN PERFORM immo_raise('param', 'Das Ende liegt vor dem Beginn'); END IF;
    -- Gegen Aussperren: die erste Zeile gehört dem Anlegenden und ist ein uneingeschränkter Administrator
    IF v_first AND (p_role_code <> 'admin' OR num_nonnulls(p_owner, p_plot, p_building) > 0 OR (v_caller IS NOT NULL AND p_employee <> v_caller)) THEN
        PERFORM immo_raise('first_scope', 'Die erste Berechtigung muss an Sie selbst gehen: als Administrator ohne Einschränkung', jsonb_build_object('employee_id', p_employee));
    END IF;
    IF p_id IS NOT NULL THEN
        SELECT * INTO v_old FROM user_scopes_immo WHERE id = p_id;
        IF NOT FOUND THEN PERFORM immo_raise('not_found', 'Zuordnung nicht gefunden', jsonb_build_object('id', p_id)); END IF;
        UPDATE user_scopes_immo SET employee_id = p_employee, role_code = p_role_code, owner_id = p_owner, plot_id = p_plot, building_id = p_building,
               valid_from = v_from, valid_to = p_valid_to, note = p_note WHERE id = p_id;
        v_id := p_id;
        PERFORM immo_guard_last_admin();
    ELSE
        INSERT INTO user_scopes_immo (employee_id, role_code, owner_id, plot_id, building_id, valid_from, valid_to, note)
        VALUES (p_employee, p_role_code, p_owner, p_plot, p_building, v_from, p_valid_to, p_note) RETURNING id INTO v_id;
    END IF;
    PERFORM immo_audit_event('update', NULL, v_id, p_role_code, jsonb_build_object('table', 'user_scopes_immo', 'employee_id', p_employee, 'role_code', p_role_code));
    RETURN immo_ok(jsonb_build_object('id', v_id));
END
$$;

-- Nach Änderungen: bleiben Zeilen übrig, muss mindestens ein uneingeschränkter Administrator bestehen
CREATE OR REPLACE FUNCTION immo_guard_last_admin() RETURNS void LANGUAGE plpgsql AS $$
BEGIN
    IF EXISTS (SELECT 1 FROM user_scopes_immo) AND NOT immo_has_global_admin() THEN
        PERFORM immo_raise('last_admin', 'Es muss mindestens ein Administrator ohne Einschränkung bleiben');
    END IF;
END
$$;

CREATE OR REPLACE FUNCTION immo_user_scope_delete(p_id integer) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE
    v_old user_scopes_immo%ROWTYPE;
BEGIN
    SELECT * INTO v_old FROM user_scopes_immo WHERE id = p_id;
    IF NOT FOUND THEN PERFORM immo_raise('not_found', 'Zuordnung nicht gefunden', jsonb_build_object('id', p_id)); END IF;
    DELETE FROM user_scopes_immo WHERE id = p_id;
    PERFORM immo_guard_last_admin();
    PERFORM immo_audit_event('delete', NULL, p_id, v_old.role_code, jsonb_build_object('table', 'user_scopes_immo', 'employee_id', v_old.employee_id));
    RETURN immo_ok(jsonb_build_object('id', p_id));
END
$$;

-- F  Änderungsprotokoll ---------------------------------------------------------------------------------------------

-- Spalten, deren Werte im Protokoll nicht im Klartext stehen (Personendaten); gilt nur für die Personentabellen
CREATE OR REPLACE FUNCTION immo_audit_mask(p_table text, p_data jsonb) RETURNS jsonb LANGUAGE plpgsql IMMUTABLE AS $$
DECLARE
    v_cols text[] := ARRAY['name', 'last_name', 'first_name', 'title', 'care_of', 'street', 'address_line2', 'zipcode', 'city', 'value', 'label',
                           'iban', 'bic', 'bank_name', 'account_holder', 'holder_name', 'name_pattern', 'contact_name', 'contact_email', 'contact_phone', 'decision_note',
                           'birth_date', 'death_date', 'tax_id', 'vat_id', 'trade_register', 'note'];
    v_k text;
BEGIN
    IF p_data IS NULL OR NOT (p_table = 'parties_immo' OR p_table LIKE 'party\_%' OR p_table IN ('applicants_immo', 'payer_accounts_immo', 'sepa_mandates_immo')) THEN RETURN p_data; END IF;
    FOREACH v_k IN ARRAY v_cols LOOP
        IF p_data -> v_k IS NOT NULL AND jsonb_typeof(p_data -> v_k) <> 'null' THEN
            p_data := jsonb_set(p_data, ARRAY[v_k], '"***"'::jsonb);
        END IF;
    END LOOP;
    RETURN p_data;
END
$$;

CREATE OR REPLACE FUNCTION immo_audit() RETURNS trigger LANGUAGE plpgsql AS $$
DECLARE
    v_cfg     audit_tables_immo%ROWTYPE;
    v_key     text;
    v_old     jsonb;
    v_new     jsonb;
    v_changed text[];
    v_action  text;
    v_rid     text;
    v_row     jsonb;
BEGIN
    IF COALESCE(current_setting('oserp.audit_off', true), '') = 'on' THEN RETURN NULL; END IF;
    SELECT * INTO v_cfg FROM audit_tables_immo c WHERE c.code = TG_TABLE_NAME AND c.active;
    IF NOT FOUND THEN RETURN NULL; END IF;
    v_key := COALESCE(NULLIF(TG_ARGV[0], ''), v_cfg.key_column, 'id');
    IF TG_OP = 'INSERT' THEN
        IF NOT v_cfg.log_insert THEN RETURN NULL; END IF;
        v_action := 'insert'; v_new := to_jsonb(NEW); v_row := v_new;
    ELSIF TG_OP = 'DELETE' THEN
        IF NOT v_cfg.log_delete THEN RETURN NULL; END IF;
        v_action := 'delete'; v_old := to_jsonb(OLD); v_row := v_old;
    ELSE
        IF NOT v_cfg.log_update THEN RETURN NULL; END IF;
        v_action := 'update';
        SELECT array_agg(k ORDER BY k) INTO v_changed FROM jsonb_object_keys(to_jsonb(NEW)) k
         WHERE (to_jsonb(NEW) -> k) IS DISTINCT FROM (to_jsonb(OLD) -> k) AND k <> ALL (COALESCE(v_cfg.ignore_columns, ARRAY[]::text[]));
        IF v_changed IS NULL THEN RETURN NULL; END IF;   -- nur ignorierte Spalten geändert
        v_row := to_jsonb(NEW);
        IF v_cfg.store_full_row THEN
            v_old := to_jsonb(OLD); v_new := to_jsonb(NEW);
        ELSE
            SELECT jsonb_object_agg(k, to_jsonb(OLD) -> k), jsonb_object_agg(k, to_jsonb(NEW) -> k) INTO v_old, v_new FROM unnest(v_changed) k;
        END IF;
    END IF;
    v_rid := v_row ->> v_key;
    INSERT INTO audit_logs_immo (table_name, entity_type, record_id, record_key, action_code, changed_columns, old_data, new_data, employee_id, origin, reason, transaction_id, request_id, client_ip)
    VALUES (TG_TABLE_NAME, v_cfg.entity_type, CASE WHEN v_rid ~ '^[0-9]{1,18}$' THEN v_rid::bigint END, CASE WHEN v_rid !~ '^[0-9]{1,18}$' THEN v_rid END,
            v_action, v_changed, immo_audit_mask(TG_TABLE_NAME, v_old), immo_audit_mask(TG_TABLE_NAME, v_new), immo_current_employee(),
            COALESCE(NULLIF(current_setting('oserp.audit_origin', true), ''), 'db'), NULLIF(current_setting('oserp.audit_reason', true), ''),
            txid_current(), NULLIF(current_setting('oserp.request_id', true), ''), NULLIF(current_setting('oserp.client_ip', true), ''));
    RETURN NULL;
END
$$;

CREATE OR REPLACE FUNCTION immo_audit_readonly() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
    IF COALESCE(current_setting('oserp.immo_audit_purge', true), '') = 'on' THEN
        RETURN COALESCE(OLD, NEW);
    END IF;
    RAISE EXCEPTION USING ERRCODE = 'P0001', MESSAGE = 'IMMO_AUDIT_READONLY',
        DETAIL = jsonb_build_object('text', 'Das Änderungsprotokoll ist nur lesbar')::text;
END
$$;

-- Hängt den Protokoll-Trigger an (oder entfernt ihn, wenn die Tabelle nicht aktiv geführt wird); wiederholbar
CREATE OR REPLACE FUNCTION immo_attach_audit(p_table text) RETURNS void LANGUAGE plpgsql AS $$
DECLARE
    v_cfg    audit_tables_immo%ROWTYPE;
    v_events text[];
BEGIN
    IF to_regclass(p_table) IS NULL THEN RETURN; END IF;
    SELECT * INTO v_cfg FROM audit_tables_immo c WHERE c.code = p_table;
    EXECUTE format('DROP TRIGGER IF EXISTS %I ON %I', 'trg_' || p_table || '_audit', p_table);
    IF NOT FOUND OR NOT v_cfg.active THEN RETURN; END IF;
    v_events := ARRAY[]::text[];
    IF v_cfg.log_insert THEN v_events := array_append(v_events, 'INSERT'); END IF;
    IF v_cfg.log_update THEN v_events := array_append(v_events, 'UPDATE'); END IF;
    IF v_cfg.log_delete THEN v_events := array_append(v_events, 'DELETE'); END IF;
    IF cardinality(v_events) = 0 THEN RETURN; END IF;
    EXECUTE format('CREATE TRIGGER %I AFTER %s ON %I FOR EACH ROW EXECUTE FUNCTION immo_audit(%L)',
                   'trg_' || p_table || '_audit', array_to_string(v_events, ' OR '), p_table, COALESCE(v_cfg.key_column, 'id'));
END
$$;

CREATE OR REPLACE FUNCTION immo_attach_audit_all() RETURNS integer LANGUAGE plpgsql AS $$
DECLARE
    r record;
    v_n integer := 0;
BEGIN
    FOR r IN SELECT c.code FROM audit_tables_immo c ORDER BY c.sort, c.code LOOP
        PERFORM immo_attach_audit(r.code);
        IF to_regclass(r.code) IS NOT NULL THEN v_n := v_n + 1; END IF;
    END LOOP;
    RETURN v_n;
END
$$;

-- Ereignis ohne Zeilenänderung ins Protokoll (Finalisieren, Export, Bestätigung ...); p_details->>'table' benennt die betroffene Tabelle
CREATE OR REPLACE FUNCTION immo_audit_event(p_action text, p_entity_type text, p_id bigint, p_reason text, p_details jsonb DEFAULT NULL) RETURNS bigint LANGUAGE plpgsql AS $$
DECLARE
    v_id bigint;
BEGIN
    INSERT INTO audit_logs_immo (table_name, entity_type, record_id, action_code, new_data, employee_id, origin, reason, transaction_id, request_id, client_ip)
    VALUES (COALESCE(p_details ->> 'table', 'api'),
            (SELECT e.code FROM entity_types_immo e WHERE e.code = p_entity_type), p_id, p_action, p_details, immo_current_employee(),
            COALESCE(NULLIF(current_setting('oserp.audit_origin', true), ''), 'api'), p_reason, txid_current(),
            NULLIF(current_setting('oserp.request_id', true), ''), NULLIF(current_setting('oserp.client_ip', true), ''))
    RETURNING id INTO v_id;
    RETURN v_id;
END
$$;

-- Fassung des Vertrags 99: immo_audit(Aktion, Entitätstyp, Id, Einzelheiten)
CREATE OR REPLACE FUNCTION immo_audit(p_action text, p_entity_type text, p_entity_id bigint, p_details jsonb DEFAULT NULL) RETURNS bigint LANGUAGE sql AS $$
    SELECT immo_audit_event(p_action, p_entity_type, p_entity_id, NULL, p_details)
$$;

-- Bereinigung des Protokolls: nur außerhalb der Aufbewahrungsfrist (Regel RET-AUDIT-LOG), standardmäßig als Trockenlauf
CREATE OR REPLACE FUNCTION immo_audit_purge(p_before date, p_dry_run boolean DEFAULT true) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE
    v_months integer;
    v_min    date;
    v_n      bigint;
BEGIN
    SELECT r.retention_months INTO v_months FROM retention_rules_immo r WHERE r.code = 'RET-AUDIT-LOG' AND r.active;
    IF v_months IS NOT NULL THEN
        v_min := (CURRENT_DATE - make_interval(months => v_months))::date;
        IF p_before > v_min THEN
            PERFORM immo_raise('retention_active', 'Das Protokoll unterliegt der Aufbewahrungsfrist', jsonb_build_object('latest_allowed', v_min, 'requested', p_before));
        END IF;
    END IF;
    SELECT count(*) INTO v_n FROM audit_logs_immo WHERE occurred_at < p_before;
    IF NOT COALESCE(p_dry_run, true) AND v_n > 0 THEN
        PERFORM set_config('oserp.immo_audit_purge', 'on', true);
        DELETE FROM audit_logs_immo WHERE occurred_at < p_before;
        PERFORM set_config('oserp.immo_audit_purge', 'off', true);
        PERFORM immo_audit_event('delete', NULL, NULL, 'Protokollbereinigung', jsonb_build_object('table', 'audit_logs_immo', 'before', p_before, 'deleted', v_n));
    END IF;
    RETURN immo_ok(jsonb_build_object('dry_run', COALESCE(p_dry_run, true), 'count', v_n, 'before', p_before));
END
$$;

CREATE OR REPLACE FUNCTION immo_audit_list(p_entity_type text DEFAULT NULL, p_record_id bigint DEFAULT NULL, p_employee integer DEFAULT NULL, p_from timestamptz DEFAULT NULL, p_to timestamptz DEFAULT NULL, p_limit integer DEFAULT 200, p_table text DEFAULT NULL) RETURNS jsonb LANGUAGE sql STABLE AS $$
    SELECT COALESCE(jsonb_agg(to_jsonb(x) ORDER BY x.occurred_at DESC, x.id DESC), '[]'::jsonb)
      FROM (
        SELECT l.id, l.occurred_at, l.table_name, l.entity_type, l.record_id, l.record_key, l.action_code, a.name AS action_name, l.changed_columns,
               l.old_data, l.new_data, l.employee_id, e.name AS employee_name, l.origin, l.reason, l.transaction_id
          FROM audit_logs_immo l
          JOIN audit_actions_immo a ON a.code = l.action_code
          LEFT JOIN employee e ON e.id = l.employee_id
         WHERE (p_entity_type IS NULL OR l.entity_type = p_entity_type)
           AND (p_table IS NULL OR l.table_name = p_table)
           AND (p_record_id IS NULL OR l.record_id = p_record_id)
           AND (p_employee IS NULL OR l.employee_id = p_employee)
           AND (p_from IS NULL OR l.occurred_at >= p_from) AND (p_to IS NULL OR l.occurred_at < p_to)
         ORDER BY l.occurred_at DESC, l.id DESC
         LIMIT LEAST(GREATEST(COALESCE(p_limit, 200), 1), 1000)
      ) x
$$;

DROP TRIGGER IF EXISTS trg_audit_logs_immo_readonly ON audit_logs_immo;

CREATE TRIGGER trg_audit_logs_immo_readonly BEFORE UPDATE OR DELETE ON audit_logs_immo FOR EACH ROW EXECUTE FUNCTION immo_audit_readonly();

-- G  Schutz der Systemzeilen ---------------------------------------------------------------------------------------

-- Systemzeilen ändert nur das Update (ohne Benutzerkennung) oder der Seed (oserp.immo_seed = on). Ausnahme für Benutzer:
-- die Abschaltspalten einer Prüfregel (nur bei can_be_disabled).
CREATE OR REPLACE FUNCTION immo_protect_system_rows() RETURNS trigger LANGUAGE plpgsql AS $$
DECLARE
    v_allowed text[] := ARRAY['client_disabled', 'client_disabled_reason', 'client_disabled_by', 'client_disabled_at', 'updated_at', 'updated_by'];
BEGIN
    IF NOT COALESCE(OLD.is_system, false) THEN
        RETURN CASE WHEN TG_OP = 'DELETE' THEN OLD ELSE NEW END;
    END IF;
    IF immo_current_employee() IS NULL OR COALESCE(current_setting('oserp.immo_seed', true), '') = 'on' THEN
        RETURN CASE WHEN TG_OP = 'DELETE' THEN OLD ELSE NEW END;
    END IF;
    -- (Feldzugriffe über jsonb, weil der Trigger an Tabellen mit verschiedenen Spalten hängt)
    IF TG_TABLE_NAME = 'compliance_rules_immo' AND TG_OP = 'UPDATE'
       AND (to_jsonb(NEW) - v_allowed) = (to_jsonb(OLD) - v_allowed)
       AND (COALESCE((to_jsonb(NEW) ->> 'client_disabled')::boolean, false) = false
            OR (COALESCE((to_jsonb(OLD) ->> 'can_be_disabled')::boolean, false) AND to_jsonb(OLD) ->> 'severity_code' <> 'blocking')) THEN
        RETURN NEW;
    END IF;
    RAISE EXCEPTION USING ERRCODE = 'P0001', MESSAGE = 'IMMO_SYSTEM_ROW',
        DETAIL = jsonb_build_object('text', 'Systemzeilen sind geschützt; für eine Abweichung eine eigene Zeile mit Begründung anlegen', 'table', TG_TABLE_NAME)::text;
END
$$;

DO $$
DECLARE r record;
BEGIN
    FOR r IN SELECT unnest(ARRAY['legal_params_immo', 'compliance_rules_immo', 'retention_rules_immo', 'legal_notices_immo', 'setup_templates_immo', 'setting_definitions_immo', 'import_mappings_immo']) AS t LOOP
        EXECUTE format('DROP TRIGGER IF EXISTS %I ON %I', 'trg_' || r.t || '_protect', r.t);
        EXECUTE format('CREATE TRIGGER %I BEFORE UPDATE OR DELETE ON %I FOR EACH ROW EXECUTE FUNCTION immo_protect_system_rows()', 'trg_' || r.t || '_protect', r.t);
    END LOOP;
END
$$;

-- H  Rechtsprüfung (A14) ---------------------------------------------------------------------------------------------

-- Name der Regelfunktion: Spalte rule_function, sonst abgeleitet aus dem Code (Bindestrich und Punkt werden Unterstrich)
CREATE OR REPLACE FUNCTION immo_rule_function_name(p_code text, p_rule_function text) RETURNS text LANGUAGE sql IMMUTABLE AS $$
    SELECT CASE WHEN n ~ '^immo_[a-z0-9_]+$' THEN n ELSE NULL END
      FROM (SELECT COALESCE(NULLIF(btrim(p_rule_function), ''), 'immo_rule_' || lower(regexp_replace(p_code, '[^A-Za-z0-9]+', '_', 'g'))) AS n) x
$$;

-- Gibt es die Regelfunktion (bigint, jsonb)? Späte Bindung: sie darf von einem späteren Fachpaket kommen
CREATE OR REPLACE FUNCTION immo_rule_function_exists(p_name text) RETURNS boolean LANGUAGE sql STABLE AS $$
    SELECT p_name IS NOT NULL AND to_regprocedure(p_name || '(bigint,jsonb)') IS NOT NULL
$$;

CREATE OR REPLACE FUNCTION immo_rules_missing_functions() RETURNS TABLE (code text, rule_function text) LANGUAGE sql STABLE AS $$
    SELECT r.code, immo_rule_function_name(r.code, r.rule_function)
      FROM compliance_rules_immo r
     WHERE r.active AND NOT immo_rule_function_exists(immo_rule_function_name(r.code, r.rule_function))
     ORDER BY r.code
$$;

CREATE OR REPLACE FUNCTION immo_compliance_findings_json(p_entity_type text, p_entity_id bigint, p_statuses text[] DEFAULT NULL) RETURNS jsonb LANGUAGE sql STABLE AS $$
    SELECT COALESCE(jsonb_agg(jsonb_build_object(
               'id', f.id, 'rule_id', f.rule_id, 'rule_code', f.rule_code, 'rule_name', r.name, 'area_code', r.area_code,
               'severity_code', f.severity_code, 'status_code', f.status_code, 'message', f.message, 'details', f.details,
               'legal_ref', f.legal_ref, 'consequence', f.consequence, 'is_deviation', f.is_deviation, 'blocks_finalize', f.blocks_finalize,
               'subject_entity_type', f.subject_entity_type, 'subject_entity_id', f.subject_entity_id,
               'confirmable', (s.requires_confirmation OR COALESCE(r.params ->> 'allow_confirm_blocking', '') = 'true'),
               'requires_reason', r.requires_reason, 'confirmed_by', f.confirmed_by, 'confirmed_at', f.confirmed_at,
               'confirmation_reason', f.confirmation_reason, 'print_in_document', f.print_in_document,
               'detected_at', f.detected_at, 'last_seen_at', f.last_seen_at)
           ORDER BY s.level DESC, f.id), '[]'::jsonb)
      FROM compliance_findings_immo f
      JOIN compliance_rules_immo r ON r.id = f.rule_id
      JOIN compliance_severities_immo s ON s.code = f.severity_code
     WHERE f.entity_type = p_entity_type AND f.entity_id = p_entity_id
       AND (p_statuses IS NULL OR f.status_code = ANY (p_statuses))
$$;

-- Zähler des Standes einer Entität (alle nicht abgeschlossenen Befunde, unabhängig davon, welche Regeln im letzten Lauf liefen)
CREATE OR REPLACE FUNCTION immo_compliance_counts(p_entity_type text, p_entity_id bigint) RETURNS jsonb LANGUAGE sql STABLE AS $$
    SELECT jsonb_build_object(
        'blocking', count(*) FILTER (WHERE st.counts_as_open AND s.blocks_finalize),
        'warning_open', count(*) FILTER (WHERE st.counts_as_open AND NOT s.blocks_finalize AND s.requires_confirmation),
        'warning_confirmed', count(*) FILTER (WHERE f.status_code = 'confirmed'),
        'info', count(*) FILTER (WHERE st.counts_as_open AND NOT s.blocks_finalize AND NOT s.requires_confirmation))
      FROM compliance_findings_immo f
      JOIN compliance_finding_statuses_immo st ON st.code = f.status_code
      JOIN compliance_severities_immo s ON s.code = f.severity_code
     WHERE f.entity_type = p_entity_type AND f.entity_id = p_entity_id
$$;

-- Gibt es die Entität (polymorpher Verweis über entity_types_immo)? Ohne bekannte Tabelle gilt sie als vorhanden.
CREATE OR REPLACE FUNCTION immo_entity_exists(p_entity_type text, p_entity_id bigint) RETURNS boolean LANGUAGE plpgsql STABLE AS $$
DECLARE
    v_table text;
    v_pk    text;
    v_found integer;
BEGIN
    SELECT e.table_name, COALESCE(e.pk_column, 'id') INTO v_table, v_pk FROM entity_types_immo e WHERE e.code = p_entity_type;
    IF v_table IS NULL OR to_regclass(v_table) IS NULL THEN RETURN true; END IF;
    EXECUTE format('SELECT 1 FROM %I t WHERE t.%I::text = $1::text LIMIT 1', v_table, v_pk) INTO v_found USING p_entity_id;
    RETURN v_found IS NOT NULL;
END
$$;

-- Abgeschaltete Regeln, die für den Entitätstyp gelten (mit Begründung): sie werden im Ergebnis ausgewiesen, nie stillschweigend übergangen
CREATE OR REPLACE FUNCTION immo_compliance_disabled_rules(p_entity_type text) RETURNS jsonb LANGUAGE sql STABLE AS $$
    SELECT COALESCE(jsonb_agg(jsonb_build_object('rule_id', r.id, 'code', r.code, 'name', r.name, 'severity_code', r.severity_code,
                                                 'reason', r.client_disabled_reason, 'disabled_at', r.client_disabled_at) ORDER BY r.code), '[]'::jsonb)
      FROM compliance_rules_immo r
     WHERE r.active AND COALESCE(r.client_disabled, false) AND (r.applies_to_entity_type IS NULL OR r.applies_to_entity_type = p_entity_type)
$$;

CREATE OR REPLACE FUNCTION immo_compliance_run(p_entity_type text, p_entity_id bigint, p_trigger text DEFAULT 'manual', p_context jsonb DEFAULT NULL) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE
    v_trigger   text := COALESCE(NULLIF(btrim(p_trigger), ''), 'manual');
    v_started   timestamptz := clock_timestamp();
    v_run_id    bigint;
    r           record;
    v_fn        text;
    v_res       jsonb;
    v_item      jsonb;
    v_ctx       jsonb;
    v_sev       text;
    v_subj_type text;
    v_subj_id   bigint;
    v_fp        text;
    v_fid       bigint;
    v_seen      bigint[];
    v_rule_seen bigint[];
    v_ok_rules  integer[] := ARRAY[]::integer[];
    v_all_seen  bigint[] := ARRAY[]::bigint[];
    v_unchecked jsonb := '[]'::jsonb;
    v_checked   integer := 0;
    v_total     integer := 0;
    v_blocks    boolean;
    v_counts    jsonb;
    v_can       boolean;
    v_msg       text;
    v_errsev    text;
    v_errblocks boolean;
BEGIN
    IF v_trigger NOT IN ('manual', 'save', 'finalize', 'send') THEN
        PERFORM immo_raise('param', 'Unbekannter Auslöser der Rechtsprüfung', jsonb_build_object('trigger', p_trigger));
    END IF;
    IF NOT EXISTS (SELECT 1 FROM entity_types_immo e WHERE e.code = p_entity_type) THEN
        PERFORM immo_raise('entity_type_unknown', 'Unbekannter Entitätstyp', jsonb_build_object('entity_type', p_entity_type));
    END IF;
    IF p_entity_id IS NULL THEN PERFORM immo_raise('param', 'Die Id der Entität fehlt'); END IF;
    IF NOT immo_entity_exists(p_entity_type, p_entity_id) THEN
        PERFORM immo_raise('not_found', 'Entität nicht gefunden', jsonb_build_object('entity_type', p_entity_type, 'entity_id', p_entity_id));
    END IF;
    IF v_trigger = 'save' AND NOT COALESCE(immo_setting_bool('compliance_run_on_save'), true) THEN
        RETURN immo_ok(jsonb_build_object('skipped', true, 'reason', 'compliance_run_on_save aus'));
    END IF;

    INSERT INTO compliance_runs_immo (entity_type, entity_id, trigger_code, context, run_by)
    VALUES (p_entity_type, p_entity_id, v_trigger, p_context, immo_current_employee()) RETURNING id INTO v_run_id;

    FOR r IN
        SELECT cr.* FROM compliance_rules_immo cr
         WHERE cr.active AND NOT COALESCE(cr.client_disabled, false)
           AND cr.valid_from <= CURRENT_DATE AND (cr.valid_to IS NULL OR cr.valid_to >= CURRENT_DATE)
           AND (cr.applies_to_entity_type IS NULL OR cr.applies_to_entity_type = p_entity_type)
           AND (v_trigger = 'manual' OR (v_trigger = 'save' AND cr.run_on_save) OR (v_trigger = 'finalize' AND cr.run_on_finalize) OR (v_trigger = 'send' AND cr.run_on_send))
           AND (p_context IS NULL OR NOT jsonb_exists(p_context, 'only_rules') OR cr.code IN (SELECT jsonb_array_elements_text(p_context -> 'only_rules')))
         ORDER BY cr.sort, cr.id
    LOOP
        v_total := v_total + 1;
        v_fn := immo_rule_function_name(r.code, r.rule_function);
        IF NOT immo_rule_function_exists(v_fn) THEN
            -- Checkliste: keine Regelfunktion, also nicht automatisch geprüft (nie als bestanden ausweisen)
            v_unchecked := v_unchecked || jsonb_build_object('rule_id', r.id, 'code', r.code, 'name', r.name, 'severity_code', r.severity_code, 'legal_ref', r.legal_ref, 'rule_function', v_fn);
            CONTINUE;
        END IF;
        v_checked := v_checked + 1;
        v_ctx := COALESCE(p_context, '{}'::jsonb) || jsonb_build_object('entity_type', p_entity_type, 'trigger', v_trigger, 'rule_code', r.code, 'rule_params', r.params);
        v_rule_seen := ARRAY[]::bigint[];
        BEGIN
            EXECUTE format('SELECT %I($1, $2)', v_fn) INTO v_res USING p_entity_id, v_ctx;
            IF v_res IS NULL OR jsonb_typeof(v_res) = 'null' THEN v_res := '[]'::jsonb;
            ELSIF jsonb_typeof(v_res) = 'object' THEN v_res := jsonb_build_array(v_res);
            ELSIF jsonb_typeof(v_res) <> 'array' THEN
                RAISE EXCEPTION 'Regelfunktion % lieferte weder Liste noch Objekt', v_fn;
            END IF;
            FOR v_item IN SELECT value FROM jsonb_array_elements(v_res) LOOP
                v_sev := COALESCE(NULLIF(v_item ->> 'severity_code', ''), r.severity_code);
                IF NOT EXISTS (SELECT 1 FROM compliance_severities_immo s WHERE s.code = v_sev) THEN v_sev := r.severity_code; END IF;
                SELECT s.blocks_finalize INTO v_blocks FROM compliance_severities_immo s WHERE s.code = v_sev;
                v_subj_type := COALESCE(NULLIF(v_item ->> 'subject_entity_type', ''), p_entity_type);
                IF NOT EXISTS (SELECT 1 FROM entity_types_immo e WHERE e.code = v_subj_type) THEN v_subj_type := p_entity_type; END IF;
                v_subj_id := COALESCE((v_item ->> 'subject_entity_id')::bigint, p_entity_id);
                v_msg := COALESCE(NULLIF(v_item ->> 'message', ''), r.name);
                v_fp := md5(r.code || '|' || v_subj_type || ':' || v_subj_id || '|' || COALESCE(v_item ->> 'fingerprint_parts', v_msg));
                v_msg := immo_fmt_text(v_msg);   -- Beträge und Daten deutsch (nach dem Fingerabdruck, damit er stabil bleibt)
                INSERT INTO compliance_findings_immo AS f (rule_id, rule_code, entity_type, entity_id, subject_entity_type, subject_entity_id, fingerprint, severity_code,
                        status_code, message, details, legal_ref, consequence, is_deviation, first_run_id, last_run_id, last_seen_at, blocks_finalize,
                        cost_type_code, unit_id, contract_id, meter_point_id, period_from, period_to)
                VALUES (r.id, r.code, p_entity_type, p_entity_id, v_subj_type, v_subj_id, v_fp, v_sev, 'open', v_msg, v_item -> 'details',
                        COALESCE(NULLIF(v_item ->> 'legal_ref', ''), r.legal_ref), COALESCE(NULLIF(v_item ->> 'consequence', ''), r.consequence), r.is_deviation,
                        v_run_id, v_run_id, now(), v_blocks,
                        NULLIF(v_item ->> 'cost_type_code', ''), (v_item ->> 'unit_id')::integer, (v_item ->> 'contract_id')::integer, (v_item ->> 'meter_point_id')::integer,
                        (v_item ->> 'period_from')::date, (v_item ->> 'period_to')::date)
                ON CONFLICT (entity_type, entity_id, rule_id, fingerprint) DO UPDATE SET
                    last_seen_at = now(), last_run_id = v_run_id, message = EXCLUDED.message, details = EXCLUDED.details,
                    severity_code = EXCLUDED.severity_code, blocks_finalize = EXCLUDED.blocks_finalize,
                    legal_ref = EXCLUDED.legal_ref, consequence = EXCLUDED.consequence,
                    -- ein behobener Befund, der wiederkehrt, ist wieder offen und braucht erneut eine Bestätigung
                    status_code = CASE WHEN f.status_code IN ('resolved', 'obsolete', 'dismissed') THEN 'open' ELSE f.status_code END,
                    resolved_at = CASE WHEN f.status_code IN ('resolved', 'obsolete', 'dismissed') THEN NULL ELSE f.resolved_at END,
                    confirmed_by = CASE WHEN f.status_code IN ('resolved', 'obsolete', 'dismissed') THEN NULL ELSE f.confirmed_by END,
                    confirmed_at = CASE WHEN f.status_code IN ('resolved', 'obsolete', 'dismissed') THEN NULL ELSE f.confirmed_at END,
                    confirmation_reason = CASE WHEN f.status_code IN ('resolved', 'obsolete', 'dismissed') THEN NULL ELSE f.confirmation_reason END,
                    print_in_document = CASE WHEN f.status_code IN ('resolved', 'obsolete', 'dismissed') THEN false ELSE f.print_in_document END
                RETURNING f.id INTO v_fid;
                v_rule_seen := v_rule_seen || v_fid;
            END LOOP;
            v_ok_rules := v_ok_rules || r.id;
            v_all_seen := v_all_seen || v_rule_seen;
        EXCEPTION WHEN OTHERS THEN
            -- Fehler in einer Regel: als Befund melden (nie verschlucken); die bisherigen Befunde dieser Regel bleiben unverändert
            -- eine sperrende Regel, die nicht prüfbar ist, darf nicht zur bestätigbaren Warnung werden (sonst ließe sich das Tor umgehen)
            SELECT COALESCE((SELECT s.code FROM compliance_severities_immo s WHERE s.code = r.severity_code AND s.blocks_finalize), 'warning') INTO v_errsev;
            SELECT s.blocks_finalize INTO v_errblocks FROM compliance_severities_immo s WHERE s.code = v_errsev;
            v_msg := 'Regel ' || r.code || ' konnte nicht geprüft werden: ' || SQLERRM;
            v_fp := md5(r.code || '|rule_error|' || SQLERRM);
            INSERT INTO compliance_findings_immo AS f (rule_id, rule_code, entity_type, entity_id, subject_entity_type, subject_entity_id, fingerprint, severity_code,
                    status_code, message, details, legal_ref, is_deviation, first_run_id, last_run_id, last_seen_at, blocks_finalize)
            VALUES (r.id, r.code, p_entity_type, p_entity_id, p_entity_type, p_entity_id, v_fp, v_errsev, 'open', v_msg,
                    jsonb_build_object('rule_error', true, 'sqlstate', SQLSTATE, 'message', SQLERRM), r.legal_ref, false, v_run_id, v_run_id, now(), v_errblocks)
            ON CONFLICT (entity_type, entity_id, rule_id, fingerprint) DO UPDATE SET last_seen_at = now(), last_run_id = v_run_id,
                status_code = CASE WHEN f.status_code IN ('resolved', 'obsolete', 'dismissed') THEN 'open' ELSE f.status_code END
            RETURNING f.id INTO v_fid;
            v_all_seen := v_all_seen || v_fid;
        END;
    END LOOP;

    -- Befunde der erfolgreich geprüften Regeln, die nicht mehr auftreten: behoben
    UPDATE compliance_findings_immo f SET status_code = 'resolved', resolved_at = now(), last_run_id = v_run_id
     WHERE f.entity_type = p_entity_type AND f.entity_id = p_entity_id AND f.rule_id = ANY (v_ok_rules)
       AND f.status_code IN ('open', 'confirmed') AND NOT (f.id = ANY (v_all_seen));

    v_counts := immo_compliance_counts(p_entity_type, p_entity_id);
    v_can := (v_counts ->> 'blocking')::integer = 0 AND (v_counts ->> 'warning_open')::integer = 0;
    UPDATE compliance_runs_immo SET rules_checked = v_checked, blocking_count = (v_counts ->> 'blocking')::integer,
           warning_open_count = (v_counts ->> 'warning_open')::integer, warning_confirmed_count = (v_counts ->> 'warning_confirmed')::integer,
           info_count = (v_counts ->> 'info')::integer, can_finalize = v_can,
           ruleset_revision = (SELECT max(cr.seed_revision) FROM compliance_rules_immo cr WHERE cr.active),
           duration_ms = (extract(milliseconds FROM clock_timestamp() - v_started))::integer
     WHERE id = v_run_id;
    RETURN immo_ok(jsonb_build_object('run_id', v_run_id, 'can_finalize', v_can, 'counts', v_counts, 'rules_total', v_total, 'rules_checked', v_checked,
                                      'not_checked', v_unchecked, 'disabled_rules', immo_compliance_disabled_rules(p_entity_type),
                                      'findings', immo_compliance_findings_json(p_entity_type, p_entity_id, ARRAY['open', 'confirmed'])));
END
$$;

-- Tor für Finalisieren und Versand: frischer Lauf mit Auslöser finalize; die Fachfunktion bricht bei can_finalize = false ab
CREATE OR REPLACE FUNCTION immo_compliance_gate(p_entity_type text, p_entity_id bigint) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE
    v_run jsonb := immo_compliance_run(p_entity_type, p_entity_id, 'finalize', NULL);
    v_f   jsonb := immo_compliance_findings_json(p_entity_type, p_entity_id, ARRAY['open', 'confirmed']);
BEGIN
    RETURN jsonb_build_object(
        'can_finalize', (v_run ->> 'can_finalize')::boolean,
        'run_id', (v_run ->> 'run_id')::bigint,
        'blocking', COALESCE((SELECT jsonb_agg(x) FROM jsonb_array_elements(v_f) x WHERE x ->> 'status_code' = 'open' AND (x ->> 'blocks_finalize')::boolean), '[]'::jsonb),
        'warning_open', COALESCE((SELECT jsonb_agg(x) FROM jsonb_array_elements(v_f) x WHERE x ->> 'status_code' = 'open' AND NOT (x ->> 'blocks_finalize')::boolean
                                     AND EXISTS (SELECT 1 FROM compliance_severities_immo s WHERE s.code = x ->> 'severity_code' AND s.requires_confirmation)), '[]'::jsonb),
        'confirmed', COALESCE((SELECT jsonb_agg(x) FROM jsonb_array_elements(v_f) x WHERE x ->> 'status_code' = 'confirmed'), '[]'::jsonb),
        'not_checked', v_run -> 'not_checked', 'disabled_rules', v_run -> 'disabled_rules');
END
$$;

CREATE OR REPLACE FUNCTION immo_compliance_confirm(p_finding_id bigint, p_reason text) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE
    v_f     compliance_findings_immo%ROWTYPE;
    v_r     compliance_rules_immo%ROWTYPE;
    v_sev   compliance_severities_immo%ROWTYPE;
    v_emp   integer := immo_current_employee();
    v_min   integer := COALESCE(immo_setting_num('compliance_reason_min_length')::integer, 10);
    v_role  text;
    v_bld   integer;
BEGIN
    SELECT * INTO v_f FROM compliance_findings_immo WHERE id = p_finding_id FOR UPDATE;
    IF NOT FOUND THEN PERFORM immo_raise('not_found', 'Befund nicht gefunden', jsonb_build_object('finding_id', p_finding_id)); END IF;
    SELECT * INTO v_r FROM compliance_rules_immo WHERE id = v_f.rule_id;
    SELECT * INTO v_sev FROM compliance_severities_immo WHERE code = v_f.severity_code;
    IF v_f.status_code <> 'open' THEN
        PERFORM immo_raise('not_open', 'Nur offene Punkte lassen sich bestätigen', jsonb_build_object('finding_id', p_finding_id, 'status_code', v_f.status_code));
    END IF;
    IF NOT (v_sev.requires_confirmation OR (v_sev.blocks_finalize AND COALESCE(v_r.params ->> 'allow_confirm_blocking', '') = 'true')) THEN
        PERFORM immo_raise('not_confirmable', 'Dieser Punkt lässt sich nicht bestätigen; er muss behoben werden', jsonb_build_object('finding_id', p_finding_id, 'severity_code', v_f.severity_code));
    END IF;
    -- Recht: Bezug über Einheit oder Vertrag auf das Haus
    v_bld := COALESCE((SELECT u.building_id FROM units_immo u WHERE u.id = v_f.unit_id),
                      (SELECT u.building_id FROM contract_objects_immo co JOIN units_immo u ON u.id = co.unit_id WHERE co.contract_id = v_f.contract_id AND co.unit_id IS NOT NULL ORDER BY co.id LIMIT 1));
    PERFORM immo_require(v_emp, 'compliance.confirm_deviation', NULL, v_bld);
    IF v_r.requires_reason AND char_length(btrim(COALESCE(p_reason, ''))) < v_min THEN
        PERFORM immo_raise('reason_required', 'Die Begründung ist zu kurz', jsonb_build_object('min_length', v_min));
    END IF;
    SELECT s.role_code INTO v_role FROM user_scopes_immo s JOIN role_permissions_immo rp ON rp.role_code = s.role_code AND rp.action_code = 'compliance.confirm_deviation'
     WHERE s.employee_id = v_emp AND s.valid_from <= CURRENT_DATE AND (s.valid_to IS NULL OR s.valid_to >= CURRENT_DATE) ORDER BY s.id LIMIT 1;
    UPDATE compliance_findings_immo SET status_code = 'confirmed', confirmed_by = v_emp, confirmed_at = now(), confirmation_reason = p_reason,
           confirmation_role_code = v_role, print_in_document = COALESCE(v_r.is_deviation, false)
     WHERE id = p_finding_id;
    PERFORM immo_audit_event('confirm_deviation', v_f.entity_type, v_f.entity_id, p_reason,
        jsonb_build_object('table', 'compliance_findings_immo', 'finding_id', p_finding_id, 'rule_code', v_f.rule_code, 'severity_code', v_f.severity_code));
    RETURN immo_ok(jsonb_build_object('finding_id', p_finding_id, 'status_code', 'confirmed', 'print_in_document', COALESCE(v_r.is_deviation, false),
                                      'counts', immo_compliance_counts(v_f.entity_type, v_f.entity_id)));
END
$$;

-- Fassung des Vertrags 99: mit Mitarbeiter
CREATE OR REPLACE FUNCTION immo_compliance_confirm(p_finding_id bigint, p_employee integer, p_reason text) RETURNS jsonb LANGUAGE plpgsql AS $$
BEGIN
    IF p_employee IS NOT NULL THEN PERFORM set_config('oserp.employee_id', p_employee::text, true); END IF;
    RETURN immo_compliance_confirm(p_finding_id, p_reason);
END
$$;

CREATE OR REPLACE FUNCTION immo_compliance_status(p_entity_type text, p_entity_id bigint) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
DECLARE
    v_run  compliance_runs_immo%ROWTYPE;
BEGIN
    IF NOT EXISTS (SELECT 1 FROM entity_types_immo e WHERE e.code = p_entity_type) THEN
        PERFORM immo_raise('entity_type_unknown', 'Unbekannter Entitätstyp', jsonb_build_object('entity_type', p_entity_type));
    END IF;
    SELECT * INTO v_run FROM compliance_runs_immo r WHERE r.entity_type = p_entity_type AND r.entity_id = p_entity_id ORDER BY r.id DESC LIMIT 1;
    RETURN immo_ok(jsonb_build_object(
        'entity_type', p_entity_type, 'entity_id', p_entity_id,
        'counts', immo_compliance_counts(p_entity_type, p_entity_id),
        'can_finalize', (SELECT (c ->> 'blocking')::integer = 0 AND (c ->> 'warning_open')::integer = 0 FROM (SELECT immo_compliance_counts(p_entity_type, p_entity_id) AS c) q),
        'last_run', CASE WHEN v_run.id IS NULL THEN NULL ELSE jsonb_build_object('run_id', v_run.id, 'trigger_code', v_run.trigger_code, 'run_at', v_run.run_at, 'rules_checked', v_run.rules_checked, 'can_finalize', v_run.can_finalize) END,
        'findings', immo_compliance_findings_json(p_entity_type, p_entity_id, ARRAY['open', 'confirmed']),
        'disabled_rules', immo_compliance_disabled_rules(p_entity_type),
        'resolved_count', (SELECT count(*) FROM compliance_findings_immo f WHERE f.entity_type = p_entity_type AND f.entity_id = p_entity_id AND f.status_code IN ('resolved', 'obsolete', 'dismissed')),
        'not_checked', COALESCE((SELECT jsonb_agg(jsonb_build_object('code', r.code, 'name', r.name, 'severity_code', r.severity_code) ORDER BY r.code)
                                   FROM compliance_rules_immo r
                                  WHERE r.active AND NOT COALESCE(r.client_disabled, false) AND (r.applies_to_entity_type IS NULL OR r.applies_to_entity_type = p_entity_type)
                                    AND NOT immo_rule_function_exists(immo_rule_function_name(r.code, r.rule_function))), '[]'::jsonb)));
END
$$;

-- Bestätigte Abweichungen für den Ausdruck (Abrechnung, Schreiben)
CREATE OR REPLACE FUNCTION immo_compliance_document_notes(p_entity_type text, p_entity_id bigint) RETURNS jsonb LANGUAGE sql STABLE AS $$
    SELECT COALESCE(jsonb_agg(jsonb_build_object(
               'legal_ref', f.legal_ref, 'message', f.message, 'consequence', f.consequence, 'confirmation_reason', f.confirmation_reason,
               'confirmed_by_name', e.name, 'confirmed_at', f.confirmed_at) ORDER BY f.confirmed_at, f.id), '[]'::jsonb)
      FROM compliance_findings_immo f
      LEFT JOIN employee e ON e.id = f.confirmed_by
     WHERE f.entity_type = p_entity_type AND f.entity_id = p_entity_id AND f.status_code = 'confirmed' AND f.print_in_document
$$;

CREATE OR REPLACE FUNCTION immo_compliance_rule_list(p_area text DEFAULT NULL, p_entity_type text DEFAULT NULL) RETURNS jsonb LANGUAGE sql STABLE AS $$
    SELECT COALESCE(jsonb_agg(jsonb_build_object(
               'id', r.id, 'code', r.code, 'name', r.name, 'description', r.description, 'area_code', r.area_code, 'legal_ref', r.legal_ref, 'legal_ref_url', r.legal_ref_url,
               'severity_code', r.severity_code, 'applies_to_entity_type', r.applies_to_entity_type, 'is_system', r.is_system, 'can_be_disabled', r.can_be_disabled,
               'requires_reason', r.requires_reason, 'is_deviation', r.is_deviation, 'run_on_save', r.run_on_save, 'run_on_finalize', r.run_on_finalize, 'run_on_send', r.run_on_send,
               'status_code', r.status_code, 'verified_on', r.verified_on, 'active', r.active,
               'rule_function', immo_rule_function_name(r.code, r.rule_function),
               'has_function', immo_rule_function_exists(immo_rule_function_name(r.code, r.rule_function)),
               'client_disabled', COALESCE(r.client_disabled, false), 'client_disabled_reason', r.client_disabled_reason, 'client_disabled_at', r.client_disabled_at,
               'open_findings', (SELECT count(*) FROM compliance_findings_immo f WHERE f.rule_id = r.id AND f.status_code = 'open'))
           ORDER BY r.area_code, r.sort, r.code), '[]'::jsonb)
      FROM compliance_rules_immo r
     WHERE (p_area IS NULL OR r.area_code = p_area) AND (p_entity_type IS NULL OR r.applies_to_entity_type = p_entity_type)
$$;

-- Prüfregel abschalten oder wieder einschalten: nur bei can_be_disabled, nie sperrende Regeln, Begründung Pflicht, protokolliert
CREATE OR REPLACE FUNCTION immo_compliance_rule_set_disabled(p_rule_id integer, p_disabled boolean, p_reason text) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE
    v_r   compliance_rules_immo%ROWTYPE;
    v_min integer := COALESCE(immo_setting_num('compliance_reason_min_length')::integer, 10);
BEGIN
    SELECT * INTO v_r FROM compliance_rules_immo WHERE id = p_rule_id;
    IF NOT FOUND THEN PERFORM immo_raise('not_found', 'Regel nicht gefunden', jsonb_build_object('rule_id', p_rule_id)); END IF;
    IF COALESCE(p_disabled, true) THEN
        IF NOT v_r.can_be_disabled OR v_r.severity_code = 'blocking' THEN
            PERFORM immo_raise('not_disableable', 'Diese Regel ist gesetzlich vorgegeben und nicht abschaltbar', jsonb_build_object('rule_id', p_rule_id, 'code', v_r.code));
        END IF;
        IF char_length(btrim(COALESCE(p_reason, ''))) < v_min THEN
            PERFORM immo_raise('reason_required', 'Zum Abschalten ist eine Begründung nötig', jsonb_build_object('min_length', v_min));
        END IF;
        UPDATE compliance_rules_immo SET client_disabled = true, client_disabled_reason = p_reason, client_disabled_by = immo_current_employee(), client_disabled_at = now() WHERE id = p_rule_id;
        -- offene Befunde der abgeschalteten Regel gelten als "nicht anwendbar (begründet)" und sperren nicht mehr
        UPDATE compliance_findings_immo SET status_code = 'dismissed', resolved_at = now(), note = p_reason WHERE rule_id = p_rule_id AND status_code IN ('open', 'confirmed');
    ELSE
        UPDATE compliance_rules_immo SET client_disabled = false, client_disabled_reason = NULL, client_disabled_by = NULL, client_disabled_at = NULL WHERE id = p_rule_id;
    END IF;
    PERFORM immo_audit_event('update', NULL, p_rule_id, p_reason, jsonb_build_object('table', 'compliance_rules_immo', 'code', v_r.code, 'client_disabled', COALESCE(p_disabled, true)));
    RETURN immo_ok(jsonb_build_object('rule_id', p_rule_id, 'code', v_r.code, 'client_disabled', COALESCE(p_disabled, true)));
END
$$;

-- Allgemeine Regelfunktionen (nur aus Plattformdaten prüfbar) ------------------------------------------------------

CREATE OR REPLACE FUNCTION immo_rule_plat_param_review_due(p_entity_id bigint, p_context jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
DECLARE
    v_keys text[];
    v_due  jsonb;
    v_n    integer;
BEGIN
    IF jsonb_typeof(p_context -> 'param_keys') = 'array' THEN
        SELECT array_agg(x) INTO v_keys FROM jsonb_array_elements_text(p_context -> 'param_keys') x;
    END IF;
    SELECT COALESCE(jsonb_agg(d), '[]'::jsonb) INTO v_due FROM jsonb_array_elements(immo_legal_review_due(CURRENT_DATE)) d
     WHERE v_keys IS NULL OR d ->> 'key' = ANY (v_keys);
    v_n := jsonb_array_length(v_due);
    IF v_n = 0 THEN RETURN '[]'::jsonb; END IF;
    RETURN jsonb_build_array(jsonb_build_object(
        'message', v_n || ' Rechtsparameter sind zur Prüfung fällig (Stand der Quelle prüfen); der Rechenweg bleibt gültig',
        'details', jsonb_build_object('count', v_n, 'sample', (SELECT jsonb_agg(x -> 'key') FROM (SELECT x FROM jsonb_array_elements(v_due) x LIMIT 10) q)),
        'fingerprint_parts', v_n::text));
END
$$;

CREATE OR REPLACE FUNCTION immo_rule_plat_param_unverified_used(p_entity_id bigint, p_context jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
DECLARE
    v_key  text;
    v_p    jsonb;
    v_list text[] := ARRAY[]::text[];
BEGIN
    -- die verwendeten Parameter nennt der Aufrufer im Kontext (param_keys, region_code, date); ohne Angabe gibt es nichts zu prüfen
    IF jsonb_typeof(p_context -> 'param_keys') <> 'array' THEN RETURN '[]'::jsonb; END IF;
    FOR v_key IN SELECT jsonb_array_elements_text(p_context -> 'param_keys') LOOP
        IF EXISTS (SELECT 1 FROM legal_param_types_immo t WHERE t.code = v_key) THEN
            v_p := immo_legal_param(v_key, COALESCE(p_context ->> 'region_code', 'DE'), COALESCE(immo_try_date(p_context ->> 'date'), CURRENT_DATE));
            IF (v_p ->> 'found')::boolean AND v_p ->> 'status_code' = 'to_verify' THEN v_list := v_list || v_key; END IF;
        END IF;
    END LOOP;
    IF cardinality(v_list) = 0 THEN RETURN '[]'::jsonb; END IF;
    RETURN jsonb_build_array(jsonb_build_object(
        'message', 'Der Rechenweg verwendet Rechtsparameter, deren Quelle nicht abschließend bestätigt ist: ' || array_to_string(v_list, ', '),
        'details', jsonb_build_object('keys', to_jsonb(v_list)), 'fingerprint_parts', array_to_string(v_list, ',')));
END
$$;

CREATE OR REPLACE FUNCTION immo_rule_plat_override_without_reason(p_entity_id bigint, p_context jsonb) RETURNS jsonb LANGUAGE sql STABLE AS $$
    SELECT COALESCE(jsonb_agg(jsonb_build_object(
               'message', 'Abweichender Rechtsparameter ' || p.param_type_code || ' (' || p.region_code || ') hat keine Begründung und wird nicht verwendet',
               'details', jsonb_build_object('param_id', p.id, 'key', p.param_type_code, 'region_code', p.region_code),
               'fingerprint_parts', 'param:' || p.id) ORDER BY p.id), '[]'::jsonb)
      FROM legal_params_immo p
     WHERE NOT p.is_system AND immo_blank(p.override_reason) AND (p.valid_to IS NULL OR p.valid_to >= CURRENT_DATE)
$$;

CREATE OR REPLACE FUNCTION immo_rule_gdpr_erasure_deadline(p_entity_id bigint, p_context jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
DECLARE
    v_req erasure_requests_immo%ROWTYPE;
    v_due date;
BEGIN
    SELECT * INTO v_req FROM erasure_requests_immo WHERE id = p_entity_id;
    IF NOT FOUND OR EXISTS (SELECT 1 FROM erasure_statuses_immo s WHERE s.code = v_req.status_code AND s.is_final) THEN RETURN '[]'::jsonb; END IF;
    v_due := COALESCE(v_req.due_on, (v_req.received_on + make_interval(months => immo_legal_num('dsgvo.response_months')::integer))::date);
    IF v_due IS NULL OR v_due >= CURRENT_DATE THEN RETURN '[]'::jsonb; END IF;   -- ohne hinterlegte Frist (Rechtsparameter) keine Fristprüfung
    RETURN jsonb_build_array(jsonb_build_object(
        'message', 'Die Antwortfrist der Betroffenenanfrage ist am ' || to_char(v_due, 'DD.MM.YYYY') || ' abgelaufen',
        'details', jsonb_build_object('request_id', v_req.id, 'due_on', v_due, 'received_on', v_req.received_on),
        'fingerprint_parts', 'due:' || v_due, 'subject_entity_type', 'erasure_request', 'subject_entity_id', v_req.id));
END
$$;

CREATE OR REPLACE FUNCTION immo_rule_party_customer_and_vendor(p_entity_id bigint, p_context jsonb) RETURNS jsonb LANGUAGE sql STABLE AS $$
    SELECT COALESCE(jsonb_agg(jsonb_build_object(
               'message', 'Die Person ist zugleich als Kunde und als Lieferant im ERP verknüpft; Zahlungen und Belege beider Seiten getrennt prüfen',
               'details', jsonb_build_object('customer_id', p.customer_id, 'vendor_id', p.vendor_id),
               'fingerprint_parts', p.customer_id || '/' || p.vendor_id)), '[]'::jsonb)
      FROM parties_immo p WHERE p.id = p_entity_id AND p.customer_id IS NOT NULL AND p.vendor_id IS NOT NULL
$$;

-- Einstellungen ohne wirksamen Wert (keine Vorgabe, keine Zeile): der Mandant muss sie setzen
CREATE OR REPLACE FUNCTION immo_settings_missing() RETURNS jsonb LANGUAGE sql STABLE AS $$
    SELECT COALESCE(jsonb_agg(jsonb_build_object('code', d.code, 'name', d.name, 'group_code', d.group_code) ORDER BY d.group_code, d.sort, d.code), '[]'::jsonb)
      FROM setting_definitions_immo d
     WHERE d.active AND NOT d.is_optional AND immo_blank(immo_setting(d.code))
$$;

CREATE OR REPLACE FUNCTION immo_rule_plat_setting_missing(p_entity_id bigint, p_context jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
DECLARE
    v_m jsonb := immo_settings_missing();
BEGIN
    IF jsonb_array_length(v_m) = 0 THEN RETURN '[]'::jsonb; END IF;
    RETURN jsonb_build_array(jsonb_build_object(
        'message', 'Es fehlen Einstellungen ohne Vorgabewert: ' || (SELECT string_agg(x ->> 'code', ', ') FROM jsonb_array_elements(v_m) x),
        'details', jsonb_build_object('settings', v_m),
        'fingerprint_parts', (SELECT string_agg(x ->> 'code', ',') FROM jsonb_array_elements(v_m) x)));
END
$$;

-- I  Datenschutz und Aufbewahrung ------------------------------------------------------------------------------------

-- Spalte mit dem Fristbeginn eines Ereignisses in der Tabelle: Überschreibung in retention_rules_immo.extra, sonst erste vorhandene
-- Spalte einer technischen Kandidatenliste je Ereignis (die Spaltennamen sind Schema, kein Rechtswert)
CREATE OR REPLACE FUNCTION immo_retention_date_column(p_table text, p_event text, p_override text DEFAULT NULL) RETURNS text LANGUAGE plpgsql STABLE AS $$
DECLARE
    v_cands text[];
    v_col   text;
BEGIN
    IF p_override IS NOT NULL THEN
        IF EXISTS (SELECT 1 FROM information_schema.columns c WHERE c.table_schema = 'public' AND c.table_name = p_table AND c.column_name = p_override) THEN RETURN p_override; END IF;
        RETURN NULL;
    END IF;
    v_cands := CASE p_event
        WHEN 'document_date' THEN ARRAY['document_date', 'invoice_date', 'booking_date', 'entry_date', 'sent_at', 'accessed_at', 'occurred_at', 'called_at', 'created_at']
        WHEN 'contract_end' THEN ARRAY['valid_to', 'end_date', 'ended_on']
        WHEN 'settlement_delivered' THEN ARRAY['delivered_on', 'delivered_at', 'sent_on', 'sent_at', 'finalized_at']
        WHEN 'loan_repaid' THEN ARRAY['repaid_on', 'valid_to', 'end_date']
        WHEN 'building_disposal' THEN ARRAY['disposal_date', 'valid_to']
        WHEN 'application_rejected' THEN ARRAY['decision_on', 'rejected_on', 'decided_on', 'decided_at']
        WHEN 'case_closed' THEN ARRAY['closed_on', 'resolved_at', 'completed_on', 'done_at', 'decided_at', 'executed_on']
        WHEN 'valid_until' THEN ARRAY['valid_until', 'valid_to']
        ELSE ARRAY[]::text[]
    END;
    SELECT c.column_name INTO v_col FROM information_schema.columns c, unnest(v_cands) WITH ORDINALITY u(n, o)
     WHERE c.table_schema = 'public' AND c.table_name = p_table AND c.column_name = u.n ORDER BY u.o LIMIT 1;
    RETURN v_col;
END
$$;

-- Fällige Datensätze: je Datensatz gewinnt die längste Frist aller passenden Regeln (bei Gleichstand die kleinere priority)
CREATE OR REPLACE FUNCTION immo_retention_due(p_as_of date DEFAULT CURRENT_DATE) RETURNS TABLE (rule_id integer, entity_type text, record_id bigint, due_on date, action_code text) LANGUAGE plpgsql STABLE AS $$
DECLARE
    r       record;
    v_col   text;
    v_pk    text;
    v_table text;
    v_sql   text := '';
    v_base  text;
BEGIN
    FOR r IN
        SELECT x.*, ev.uses_year_end FROM retention_rules_immo x JOIN retention_events_immo ev ON ev.code = x.start_event_code
         WHERE x.active AND x.entity_type IS NOT NULL AND x.retention_months IS NOT NULL AND x.action_code NOT IN ('keep', 'keep_forever')
           AND x.valid_from <= p_as_of AND (x.valid_to IS NULL OR x.valid_to >= p_as_of) ORDER BY x.id
    LOOP
        SELECT e.table_name, COALESCE(e.pk_column, 'id') INTO v_table, v_pk FROM entity_types_immo e WHERE e.code = r.entity_type;
        IF v_table IS NULL OR to_regclass(v_table) IS NULL THEN CONTINUE; END IF;
        v_col := immo_retention_date_column(v_table, r.start_event_code, r.extra ->> 'date_column');
        IF v_col IS NULL OR NOT EXISTS (SELECT 1 FROM information_schema.columns c WHERE c.table_schema = 'public' AND c.table_name = v_table AND c.column_name = v_pk
                                           AND c.data_type IN ('integer', 'bigint', 'smallint')) THEN CONTINUE; END IF;
        v_base := CASE WHEN r.uses_year_end THEN format('make_date(extract(year FROM t.%I)::integer, 12, 31)', v_col) ELSE format('t.%I::date', v_col) END;
        v_sql := v_sql || CASE WHEN v_sql = '' THEN '' ELSE ' UNION ALL ' END ||
                 format('SELECT %s::integer AS rule_id, %L::text AS entity_type, t.%I::bigint AS record_id, (%s + make_interval(months => %s))::date AS due_on, %L::text AS action_code, %s::integer AS prio FROM %I t WHERE t.%I IS NOT NULL',
                        r.id, r.entity_type, v_pk, v_base, r.retention_months, r.action_code, COALESCE(r.priority, 100), v_table, v_col);
    END LOOP;
    IF v_sql = '' THEN RETURN; END IF;
    RETURN QUERY EXECUTE 'SELECT d.rule_id, d.entity_type, d.record_id, d.due_on, d.action_code FROM (SELECT DISTINCT ON (u.entity_type, u.record_id) u.* FROM ('
        || v_sql || ') u ORDER BY u.entity_type, u.record_id, u.due_on DESC, u.prio ASC) d WHERE d.due_on <= $1 ORDER BY d.entity_type, d.record_id' USING p_as_of;
END
$$;

CREATE OR REPLACE FUNCTION immo_retention_apply(p_rule_id integer, p_dry_run boolean DEFAULT true, p_confirm boolean DEFAULT false) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE
    v_rule  retention_rules_immo%ROWTYPE;
    v_act   retention_actions_immo%ROWTYPE;
    v_table text;
    v_pk    text;
    v_ids   bigint[];
    v_done  bigint[] := ARRAY[]::bigint[];
    v_block jsonb := '[]'::jsonb;
    v_id    bigint;
    v_cols  text[];
    v_dry   boolean := COALESCE(p_dry_run, true);
    v_unsupported text := NULL;
BEGIN
    SELECT * INTO v_rule FROM retention_rules_immo WHERE id = p_rule_id;
    IF NOT FOUND THEN PERFORM immo_raise('not_found', 'Aufbewahrungsregel nicht gefunden', jsonb_build_object('rule_id', p_rule_id)); END IF;
    SELECT * INTO v_act FROM retention_actions_immo WHERE code = v_rule.action_code;
    SELECT e.table_name, COALESCE(e.pk_column, 'id') INTO v_table, v_pk FROM entity_types_immo e WHERE e.code = v_rule.entity_type;
    SELECT COALESCE(array_agg(d.record_id ORDER BY d.record_id), ARRAY[]::bigint[]) INTO v_ids FROM immo_retention_due(CURRENT_DATE) d WHERE d.rule_id = p_rule_id;
    IF NOT v_dry AND v_act.irreversible AND NOT COALESCE(p_confirm, false) AND cardinality(v_ids) > 0 THEN
        PERFORM immo_raise('confirm_required', 'Die Maßnahme ist nicht umkehrbar und verlangt eine Bestätigung', jsonb_build_object('rule_id', p_rule_id, 'action_code', v_rule.action_code, 'count', cardinality(v_ids)));
    END IF;
    IF v_dry OR cardinality(v_ids) = 0 OR v_rule.action_code IN ('review', 'keep', 'keep_forever') THEN
        RETURN immo_ok(jsonb_build_object('dry_run', v_dry, 'rule_code', v_rule.code, 'action_code', v_rule.action_code, 'due_count', cardinality(v_ids),
            'applied_count', 0, 'record_ids', to_jsonb(v_ids[1:200]),
            'note', CASE WHEN v_rule.action_code = 'review' THEN 'Nur Vorlage zur Prüfung; es wird nichts verändert' ELSE NULL END));
    END IF;
    FOREACH v_id IN ARRAY v_ids LOOP
        BEGIN
            IF v_rule.action_code = 'delete' THEN
                EXECUTE format('DELETE FROM %I WHERE %I = $1', v_table, v_pk) USING v_id;
            ELSIF v_rule.action_code = 'block' THEN
                IF NOT EXISTS (SELECT 1 FROM information_schema.columns c WHERE c.table_schema = 'public' AND c.table_name = v_table AND c.column_name = 'restricted_on') THEN
                    v_unsupported := 'Die Tabelle ' || v_table || ' kennt keinen Sperrvermerk (restricted_on)'; EXIT;
                END IF;
                EXECUTE format('UPDATE %I SET restricted_on = COALESCE(restricted_on, CURRENT_DATE) WHERE %I = $1', v_table, v_pk) USING v_id;
            ELSIF v_rule.action_code = 'anonymize' THEN
                IF v_rule.entity_type <> 'party' THEN v_unsupported := 'Anonymisieren ist nur für Personen vorgesehen'; EXIT; END IF;
                PERFORM immo_anonymize_party(v_id::integer, NULL);
            ELSIF v_rule.action_code = 'clear_field' THEN
                IF jsonb_typeof(v_rule.extra -> 'clear_columns') <> 'array' THEN v_unsupported := 'Für clear_field fehlt extra.clear_columns in der Regel'; EXIT; END IF;
                SELECT array_agg(format('%I = NULL', x)) INTO v_cols FROM jsonb_array_elements_text(v_rule.extra -> 'clear_columns') x;
                EXECUTE format('UPDATE %I SET %s WHERE %I = $1', v_table, array_to_string(v_cols, ', '), v_pk) USING v_id;
            ELSE
                v_unsupported := 'Maßnahme ' || v_rule.action_code || ' wird nicht unterstützt'; EXIT;
            END IF;
            v_done := v_done || v_id;
        EXCEPTION WHEN foreign_key_violation OR restrict_violation THEN
            v_block := v_block || jsonb_build_object('record_id', v_id, 'reason', 'Es bestehen noch abhängige Datensätze');
        END;
    END LOOP;
    IF cardinality(v_done) > 0 THEN
        PERFORM immo_audit_event('erase', v_rule.entity_type, NULL, v_rule.code, jsonb_build_object('table', v_table, 'rule_code', v_rule.code, 'action_code', v_rule.action_code, 'count', cardinality(v_done)));
    END IF;
    RETURN immo_ok(jsonb_build_object('dry_run', false, 'rule_code', v_rule.code, 'action_code', v_rule.action_code, 'due_count', cardinality(v_ids),
        'applied_count', cardinality(v_done), 'blocked', v_block, 'unsupported', v_unsupported));
END
$$;

-- Aufbewahrungshorizont einer Person: Datum, vor dem nichts gelöscht werden darf, und Hindernisse ohne Ende (laufende Verträge, aktive Eigentümerschaft)
CREATE OR REPLACE FUNCTION immo_party_retention_horizon(p_party_id integer) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
DECLARE
    v_block    jsonb := '[]'::jsonb;
    v_until    date := NULL;
    v_src      jsonb := '[]'::jsonb;
    v_end      date;
    r          record;
    q          record;
    v_due      date;
    v_cnt      bigint;
    v_n        integer;
BEGIN
    -- laufende Eigentümerschaft
    SELECT count(*) INTO v_n FROM owners_immo o WHERE o.party_id = p_party_id AND (o.valid_to IS NULL OR o.valid_to >= CURRENT_DATE);
    IF v_n > 0 THEN v_block := v_block || jsonb_build_object('kind', 'active_owner', 'count', v_n); END IF;
    -- laufende Verträge
    SELECT count(*) INTO v_n FROM contract_parties_immo cp JOIN contracts_immo c ON c.id = cp.contract_id
     WHERE cp.party_id = p_party_id AND c.status_code NOT IN ('draft', 'offered', 'cancelled', 'ended') AND (c.valid_to IS NULL OR c.valid_to >= CURRENT_DATE);
    IF v_n > 0 THEN v_block := v_block || jsonb_build_object('kind', 'active_contract', 'count', v_n); END IF;
    -- Frist je Regel für Personen: Beginn mit Vertragsende
    SELECT max(COALESCE(c.valid_to, c.updated_at::date, CURRENT_DATE)) INTO v_end FROM contract_parties_immo cp JOIN contracts_immo c ON c.id = cp.contract_id
     WHERE cp.party_id = p_party_id AND c.status_code NOT IN ('draft', 'offered', 'cancelled');
    FOR r IN SELECT x.*, ev.uses_year_end FROM retention_rules_immo x JOIN retention_events_immo ev ON ev.code = x.start_event_code
              WHERE x.active AND x.entity_type = 'party' AND x.start_event_code = 'contract_end' AND x.retention_months IS NOT NULL
                AND x.valid_from <= CURRENT_DATE AND (x.valid_to IS NULL OR x.valid_to >= CURRENT_DATE)
    LOOP
        IF v_end IS NOT NULL THEN
            v_due := ((CASE WHEN r.uses_year_end THEN make_date(extract(year FROM v_end)::integer, 12, 31) ELSE v_end END) + make_interval(months => r.retention_months))::date;
            v_src := v_src || jsonb_build_object('rule_id', r.id, 'rule_code', r.code, 'due_on', v_due);
            v_until := GREATEST(v_until, v_due);
        END IF;
    END LOOP;
    -- Fristen der Tabellen, die auf die Person verweisen (Belege, Zahlungen ...) über deren Aufbewahrungsregeln
    FOR r IN
        SELECT c.conrelid::regclass::text AS tbl, a.attname AS col
          FROM pg_constraint c JOIN pg_attribute a ON a.attrelid = c.conrelid AND a.attnum = c.conkey[1]
         WHERE c.confrelid = 'parties_immo'::regclass AND c.contype = 'f' AND cardinality(c.conkey) = 1
           AND c.conrelid <> 'erasure_requests_immo'::regclass   -- das Protokoll der Anfrage selbst hält die Anonymisierung nicht auf
    LOOP
        EXECUTE format('SELECT count(*) FROM %I WHERE %I = $1', r.tbl, r.col) INTO v_cnt USING p_party_id;
        CONTINUE WHEN v_cnt = 0;
        FOR q IN
            SELECT x.id AS rule_id, x.retention_months AS months, ev.uses_year_end AS year_end, immo_retention_date_column(r.tbl, x.start_event_code, x.extra ->> 'date_column') AS dcol
              FROM retention_rules_immo x
              JOIN retention_events_immo ev ON ev.code = x.start_event_code
              JOIN entity_types_immo e ON e.code = x.entity_type AND e.table_name = r.tbl
             WHERE x.active AND x.retention_months IS NOT NULL AND x.valid_from <= CURRENT_DATE AND (x.valid_to IS NULL OR x.valid_to >= CURRENT_DATE)
        LOOP
            CONTINUE WHEN q.dcol IS NULL;
            -- Frist = späteste Fälligkeit über die Zeilen der Person
            EXECUTE format('SELECT max((CASE WHEN $2 THEN make_date(extract(year FROM t.%I)::integer, 12, 31) ELSE t.%I::date END + make_interval(months => $3))::date) FROM %I t WHERE t.%I = $1 AND t.%I IS NOT NULL',
                           q.dcol, q.dcol, r.tbl, r.col, q.dcol) INTO v_due USING p_party_id, q.year_end, q.months;
            IF v_due IS NOT NULL THEN
                v_src := v_src || jsonb_build_object('rule_id', q.rule_id, 'table', r.tbl, 'due_on', v_due);
                v_until := GREATEST(v_until, v_due);
            END IF;
        END LOOP;
    END LOOP;
    RETURN jsonb_build_object('blocked_until', v_until, 'blockers', v_block, 'sources', v_src,
                              'can_anonymize_now', jsonb_array_length(v_block) = 0 AND (v_until IS NULL OR v_until < CURRENT_DATE));
END
$$;

-- Personenbezogene Textspalten in Tabellen, die auf die Person verweisen (Mandate, Zahlungspartner, Zustellungen, Notizen ...).
-- Die Liste ist Schema (welche Spalte einen Namen oder eine Kontoverbindung hält), kein Rechtswert. Je Tabelle in einer eigenen
-- Teiltransaktion: sperrt ein Schutz-Trigger eine Tabelle, bleibt sie in "skipped" sichtbar, die übrige Anonymisierung gelingt.
-- Spalten mit NOT NULL erhalten einen Platzhalter, alle anderen werden geleert. Belegbezüge, Beträge und Nummern bleiben.
CREATE OR REPLACE FUNCTION immo_anonymize_party_links(p_party_id integer) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE
    v_spec  jsonb := jsonb_build_array(
        jsonb_build_array('applicant_persons_immo', 'party_id', jsonb_build_array('name', 'relation_text', 'note')),
        jsonb_build_array('handover_attendees_immo', 'party_id', jsonb_build_array('name', 'signature_ref', 'refused_reason')),
        jsonb_build_array('key_handouts_immo', 'holder_party_id', jsonb_build_array('holder_text', 'note')),
        jsonb_build_array('payer_accounts_immo', 'party_id', jsonb_build_array('iban', 'bic', 'holder_name', 'name_pattern', 'purpose_pattern', 'reference_text', 'note')),
        jsonb_build_array('sepa_mandates_immo', 'party_id', jsonb_build_array('iban', 'bic', 'account_holder', 'note')),
        jsonb_build_array('payments_immo', 'payer_party_id', jsonb_build_array('counterparty_iban', 'counterparty_name')),
        jsonb_build_array('settlement_tenants_immo', 'party_id', jsonb_build_array('recipient_name', 'recipient_address')),
        jsonb_build_array('dispatches_immo', 'party_id', jsonb_build_array('recipient_name', 'recipient_email', 'recipient_address')),
        jsonb_build_array('communications_immo', 'sender_party_id', jsonb_build_array('sender_name')),
        jsonb_build_array('handovers_immo', 'party_id', jsonb_build_array('next_address')),
        jsonb_build_array('party_legal_events_immo', 'party_id', jsonb_build_array('file_no', 'scope_text', 'note')),
        jsonb_build_array('party_members_immo', 'party_id', jsonb_build_array('note')),
        jsonb_build_array('party_channels_immo', 'party_id', jsonb_build_array('note')));
    v_item  jsonb;
    v_tbl   text;
    v_pcol  text;
    v_sets  text;
    v_n     integer;
    v_cnt   jsonb := '{}'::jsonb;
    v_skip  jsonb := '[]'::jsonb;
    v_prev  text := COALESCE(current_setting('oserp.allow_locked_write', true), '');
BEGIN
    FOR v_item IN SELECT value FROM jsonb_array_elements(v_spec) LOOP
        v_tbl := v_item ->> 0;
        v_pcol := v_item ->> 1;
        CONTINUE WHEN to_regclass(v_tbl) IS NULL;
        SELECT string_agg(format('%I = %s', c.column_name, CASE WHEN c.is_nullable = 'NO' THEN quote_literal('[gelöscht]') ELSE 'NULL' END), ', ' ORDER BY c.ordinal_position)
          INTO v_sets
          FROM information_schema.columns c
         WHERE c.table_schema = 'public' AND c.table_name = v_tbl
           AND c.column_name IN (SELECT jsonb_array_elements_text(v_item -> 2))
           AND EXISTS (SELECT 1 FROM information_schema.columns k WHERE k.table_schema = 'public' AND k.table_name = v_tbl AND k.column_name = v_pcol);
        CONTINUE WHEN v_sets IS NULL;
        BEGIN
            -- festgeschriebene Abrechnungen sind schreibgeschützt; die Frist ist hier schon abgelaufen (Aufbewahrungshorizont geprüft)
            PERFORM set_config('oserp.allow_locked_write', 'on', true);
            EXECUTE format('UPDATE %I SET %s WHERE %I = $1', v_tbl, v_sets, v_pcol) USING p_party_id;
            GET DIAGNOSTICS v_n = ROW_COUNT;
            IF v_n > 0 THEN v_cnt := v_cnt || jsonb_build_object(v_tbl, v_n); END IF;
        EXCEPTION WHEN OTHERS THEN
            v_skip := v_skip || jsonb_build_object('table', v_tbl, 'error', SQLERRM);
        END;
        PERFORM set_config('oserp.allow_locked_write', v_prev, true);
    END LOOP;
    -- Notizen zur Person und ihren Bankverbindungen: Text weg, Verweis bleibt (der Eintrag selbst ist kein Beleg)
    UPDATE notes_immo SET title = NULL, body = '[gelöscht]', note = NULL, extra = NULL
     WHERE (entity_type = 'party' AND entity_id = p_party_id)
        OR (entity_type = 'party_bank_account' AND entity_id IN (SELECT id FROM party_bank_accounts_immo WHERE party_id = p_party_id));
    GET DIAGNOSTICS v_n = ROW_COUNT;
    IF v_n > 0 THEN v_cnt := v_cnt || jsonb_build_object('notes_immo', v_n); END IF;
    RETURN jsonb_build_object('counts', v_cnt, 'skipped', v_skip);
END
$$;

-- Anonymisieren statt Löschen: Namen, Anschriften, Kontakte und Bankverbindungen werden unkenntlich, Zahlen und Belege bleiben stehen.
-- Greift noch eine Aufbewahrungspflicht oder läuft ein Vertrag, wird die Person nur gesperrt (restricted_on).
CREATE OR REPLACE FUNCTION immo_anonymize_party(p_party_id integer, p_request_id integer DEFAULT NULL) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE
    v_h     jsonb;
    v_label text := 'Gelöscht (Nr. ' || p_party_id || ')';
    v_cust  integer;
    v_vend  integer;
    v_cnt   jsonb := '{}'::jsonb;
    v_n     integer;
    v_links jsonb;
BEGIN
    SELECT customer_id, vendor_id INTO v_cust, v_vend FROM parties_immo WHERE id = p_party_id;
    IF NOT FOUND THEN PERFORM immo_raise('not_found', 'Person nicht gefunden', jsonb_build_object('party_id', p_party_id)); END IF;
    IF EXISTS (SELECT 1 FROM parties_immo WHERE id = p_party_id AND anonymized_on IS NOT NULL) THEN
        RETURN immo_ok(jsonb_build_object('anonymized', true, 'already', true, 'party_id', p_party_id));
    END IF;
    v_h := immo_party_retention_horizon(p_party_id);
    IF NOT (v_h ->> 'can_anonymize_now')::boolean THEN
        UPDATE parties_immo SET restricted_on = COALESCE(restricted_on, CURRENT_DATE), erasure_request_id = COALESCE(p_request_id, erasure_request_id) WHERE id = p_party_id;
        RETURN immo_ok(jsonb_build_object('anonymized', false, 'restricted', true, 'blocked_until', v_h -> 'blocked_until', 'blockers', v_h -> 'blockers'));
    END IF;
    UPDATE party_names_immo SET name = v_label, last_name = NULL, first_name = NULL, title = NULL, reason = NULL, note = NULL, extra = NULL, anonymized_on = CURRENT_DATE WHERE party_id = p_party_id;
    GET DIAGNOSTICS v_n = ROW_COUNT; v_cnt := v_cnt || jsonb_build_object('party_names_immo', v_n);
    UPDATE party_addresses_immo SET care_of = NULL, street = NULL, address_line2 = NULL, zipcode = NULL, city = NULL, municipality_code = NULL, note = NULL, extra = NULL, anonymized_on = CURRENT_DATE WHERE party_id = p_party_id;
    GET DIAGNOSTICS v_n = ROW_COUNT; v_cnt := v_cnt || jsonb_build_object('party_addresses_immo', v_n);
    UPDATE party_contacts_immo SET value = '[gelöscht]', label = NULL, note = NULL, extra = NULL, anonymized_on = CURRENT_DATE WHERE party_id = p_party_id;
    GET DIAGNOSTICS v_n = ROW_COUNT; v_cnt := v_cnt || jsonb_build_object('party_contacts_immo', v_n);
    -- die IBAN bleibt je Zeile eindeutig (Überlappungssperre auf party_id, iban)
    UPDATE party_bank_accounts_immo SET iban = 'ANONYMISIERT-' || id, bic = NULL, bank_name = NULL, account_holder = NULL, note = NULL, extra = NULL, anonymized_on = CURRENT_DATE WHERE party_id = p_party_id;
    GET DIAGNOSTICS v_n = ROW_COUNT; v_cnt := v_cnt || jsonb_build_object('party_bank_accounts_immo', v_n);
    UPDATE applicants_immo SET contact_name = v_label, contact_email = NULL, contact_phone = NULL, decision_note = NULL, note = NULL, anonymized_on = CURRENT_DATE WHERE party_id = p_party_id;
    GET DIAGNOSTICS v_n = ROW_COUNT; v_cnt := v_cnt || jsonb_build_object('applicants_immo', v_n);
    v_links := immo_anonymize_party_links(p_party_id);
    v_cnt := v_cnt || (v_links -> 'counts');
    UPDATE owners_immo SET short_name = v_label, letterhead_ref = NULL, code = NULL, note = NULL WHERE party_id = p_party_id;
    UPDATE parties_immo SET birth_date = NULL, death_date = NULL, tax_id = NULL, vat_id = NULL, trade_register = NULL, note = NULL, extra = NULL,
           customer_id = NULL, vendor_id = NULL, active = false, anonymized_on = CURRENT_DATE, restricted_on = COALESCE(restricted_on, CURRENT_DATE),
           erasure_request_id = COALESCE(p_request_id, erasure_request_id)
     WHERE id = p_party_id;
    PERFORM immo_audit_event('erase', 'party', p_party_id, 'Anonymisiert', jsonb_build_object('table', 'parties_immo', 'request_id', p_request_id, 'counts', v_cnt));
    RETURN immo_ok(jsonb_build_object('anonymized', true, 'party_id', p_party_id, 'counts', v_cnt, 'skipped', v_links -> 'skipped', 'unlinked_customer_id', v_cust, 'unlinked_vendor_id', v_vend));
END
$$;

CREATE OR REPLACE FUNCTION immo_erasure_open(p_party_id integer, p_type text, p_scope jsonb DEFAULT NULL) RETURNS integer LANGUAGE plpgsql AS $$
DECLARE
    v_id    integer;
    v_months integer;
BEGIN
    IF NOT EXISTS (SELECT 1 FROM parties_immo WHERE id = p_party_id) THEN PERFORM immo_raise('not_found', 'Person nicht gefunden', jsonb_build_object('party_id', p_party_id)); END IF;
    IF NOT EXISTS (SELECT 1 FROM erasure_request_types_immo t WHERE t.code = p_type AND t.active) THEN
        PERFORM immo_raise('request_type_unknown', 'Unbekannte Art der Anfrage', jsonb_build_object('type', p_type));
    END IF;
    v_months := immo_legal_num('dsgvo.response_months')::integer;
    INSERT INTO erasure_requests_immo (party_id, request_type_code, status_code, received_on, due_on, requester_name, channel, scope,
                                       identity_verified_on, identity_verified_by)
    VALUES (p_party_id, p_type, 'received', COALESCE(immo_try_date(p_scope ->> 'received_on'), CURRENT_DATE),
            (COALESCE(immo_try_date(p_scope ->> 'received_on'), CURRENT_DATE) + make_interval(months => v_months))::date,
            p_scope ->> 'requester_name', p_scope ->> 'channel', p_scope,
            CASE WHEN COALESCE(p_scope ->> 'identity_verified', '') = 'true' THEN CURRENT_DATE END,
            CASE WHEN COALESCE(p_scope ->> 'identity_verified', '') = 'true' THEN immo_current_employee() END)
    RETURNING id INTO v_id;
    PERFORM immo_audit_event('insert', 'erasure_request', v_id, NULL, jsonb_build_object('table', 'erasure_requests_immo', 'type', p_type));
    RETURN v_id;
END
$$;

CREATE OR REPLACE FUNCTION immo_erasure_plan(p_request_id integer) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE
    v_req   erasure_requests_immo%ROWTYPE;
    v_h     jsonb;
    v_items jsonb := '[]'::jsonb;
    r       record;
    v_cnt   bigint;
    v_pers  text[] := ARRAY['party_names_immo', 'party_addresses_immo', 'party_contacts_immo', 'party_bank_accounts_immo'];
    v_act   text;
    v_until date;
BEGIN
    SELECT * INTO v_req FROM erasure_requests_immo WHERE id = p_request_id;
    IF NOT FOUND THEN PERFORM immo_raise('not_found', 'Anfrage nicht gefunden', jsonb_build_object('request_id', p_request_id)); END IF;
    v_h := immo_party_retention_horizon(v_req.party_id);
    v_until := (v_h ->> 'blocked_until')::date;
    FOR r IN
        SELECT c.conrelid::regclass::text AS tbl, a.attname AS col
          FROM pg_constraint c JOIN pg_attribute a ON a.attrelid = c.conrelid AND a.attnum = c.conkey[1]
         WHERE c.confrelid = 'parties_immo'::regclass AND c.contype = 'f' AND cardinality(c.conkey) = 1 AND c.conrelid <> 'erasure_requests_immo'::regclass
         ORDER BY 1, 2
    LOOP
        EXECUTE format('SELECT count(*) FROM %I WHERE %I = $1', r.tbl, r.col) INTO v_cnt USING v_req.party_id;
        CONTINUE WHEN v_cnt = 0;
        IF r.tbl = ANY (v_pers) THEN
            v_act := CASE WHEN NOT (v_h ->> 'can_anonymize_now')::boolean THEN 'block' ELSE 'anonymize' END;
        ELSE
            v_act := 'keep';   -- Verweis ohne Personendaten (Zahlen, Verträge, Belege): bleibt stehen
        END IF;
        v_items := v_items || jsonb_build_object('table_name', r.tbl, 'column', r.col, 'count', v_cnt, 'action_code', v_act,
                       'blocked_until', CASE WHEN v_act = 'block' THEN v_until END);
    END LOOP;
    RETURN immo_ok(jsonb_build_object('request_id', p_request_id, 'party_id', v_req.party_id, 'request_type_code', v_req.request_type_code,
        'status_code', v_req.status_code, 'due_on', v_req.due_on, 'blocked_until', v_until, 'blockers', v_h -> 'blockers', 'sources', v_h -> 'sources',
        'can_anonymize_now', (v_h ->> 'can_anonymize_now')::boolean, 'items', v_items));
END
$$;

CREATE OR REPLACE FUNCTION immo_erasure_export(p_request_id integer) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE
    v_req    erasure_requests_immo%ROWTYPE;
    v_tables jsonb := '{}'::jsonb;
    r        record;
    v_rows   jsonb;
    v_counts jsonb := '{}'::jsonb;
BEGIN
    SELECT * INTO v_req FROM erasure_requests_immo WHERE id = p_request_id;
    IF NOT FOUND THEN PERFORM immo_raise('not_found', 'Anfrage nicht gefunden', jsonb_build_object('request_id', p_request_id)); END IF;
    FOR r IN
        SELECT c.conrelid::regclass::text AS tbl, a.attname AS col
          FROM pg_constraint c JOIN pg_attribute a ON a.attrelid = c.conrelid AND a.attnum = c.conkey[1]
         WHERE c.confrelid = 'parties_immo'::regclass AND c.contype = 'f' AND cardinality(c.conkey) = 1 AND c.conrelid <> 'erasure_requests_immo'::regclass
         ORDER BY 1, 2
    LOOP
        EXECUTE format('SELECT COALESCE(jsonb_agg(to_jsonb(t)), ''[]''::jsonb) FROM %I t WHERE t.%I = $1', r.tbl, r.col) INTO v_rows USING v_req.party_id;
        IF jsonb_array_length(v_rows) > 0 THEN
            v_tables := v_tables || jsonb_build_object(r.tbl || '.' || r.col, v_rows);
            v_counts := v_counts || jsonb_build_object(r.tbl || '.' || r.col, jsonb_array_length(v_rows));
        END IF;
    END LOOP;
    PERFORM immo_audit_event('export', 'party', v_req.party_id, 'Auskunft/Datenübertragbarkeit', jsonb_build_object('table', 'erasure_requests_immo', 'request_id', p_request_id, 'counts', v_counts));
    RETURN immo_ok(jsonb_build_object('request_id', p_request_id, 'party_id', v_req.party_id, 'exported_at', now(),
        'party', (SELECT to_jsonb(p) FROM parties_immo p WHERE p.id = v_req.party_id), 'tables', v_tables, 'counts', v_counts));
END
$$;

CREATE OR REPLACE FUNCTION immo_erasure_execute(p_request_id integer, p_confirm boolean DEFAULT false) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE
    v_req    erasure_requests_immo%ROWTYPE;
    v_plan   jsonb;
    v_anon   jsonb;
    v_item   jsonb;
    v_status text;
    v_emp    integer := immo_current_employee();
    v_result jsonb;
    v_exp    jsonb;
BEGIN
    SELECT * INTO v_req FROM erasure_requests_immo WHERE id = p_request_id FOR UPDATE;
    IF NOT FOUND THEN PERFORM immo_raise('not_found', 'Anfrage nicht gefunden', jsonb_build_object('request_id', p_request_id)); END IF;
    IF EXISTS (SELECT 1 FROM erasure_statuses_immo s WHERE s.code = v_req.status_code AND s.is_final) THEN
        PERFORM immo_raise('already_final', 'Die Anfrage ist bereits abgeschlossen', jsonb_build_object('request_id', p_request_id, 'status_code', v_req.status_code));
    END IF;
    IF v_req.request_type_code IN ('access', 'portability') THEN
        v_exp := immo_erasure_export(p_request_id);
        v_result := jsonb_build_object('counts', v_exp -> 'counts');
        UPDATE erasure_requests_immo SET status_code = 'executed', executed_on = CURRENT_DATE, decided_on = CURRENT_DATE, decided_by = v_emp, result = v_result WHERE id = p_request_id;
        RETURN immo_ok(jsonb_build_object('request_id', p_request_id, 'status_code', 'executed', 'result', v_result));
    END IF;
    IF v_req.request_type_code NOT IN ('erasure', 'restriction') THEN
        PERFORM immo_raise('not_executable', 'Diese Art der Anfrage wird manuell bearbeitet', jsonb_build_object('type', v_req.request_type_code));
    END IF;
    IF NOT COALESCE(p_confirm, false) THEN
        PERFORM immo_raise('confirm_required', 'Anonymisieren und Sperren sind nicht umkehrbar und verlangen eine Bestätigung', jsonb_build_object('request_id', p_request_id));
    END IF;
    IF v_req.identity_verified_on IS NULL THEN
        PERFORM immo_raise('identity_not_verified', 'Die Identität des Anfragenden ist nicht geprüft', jsonb_build_object('request_id', p_request_id));
    END IF;
    v_plan := immo_erasure_plan(p_request_id);

    IF v_req.request_type_code = 'restriction' THEN
        UPDATE parties_immo SET restricted_on = COALESCE(restricted_on, CURRENT_DATE), erasure_request_id = p_request_id WHERE id = v_req.party_id;
        v_status := 'executed';
        v_result := jsonb_build_object('restricted', true);
    ELSIF jsonb_array_length(COALESCE(v_plan -> 'blockers', '[]'::jsonb)) > 0 THEN
        -- laufender Vertrag oder aktive Eigentümerschaft: begründet ablehnen, nichts verändern
        UPDATE erasure_requests_immo SET status_code = 'rejected', decided_on = CURRENT_DATE, decided_by = v_emp,
               decision_reason = 'Verarbeitung ist zur Vertragserfüllung erforderlich (Art. 17 Abs. 3 DSGVO); erneut nach Vertragsende stellen', result = v_plan
         WHERE id = p_request_id;
        PERFORM immo_audit_event('update', 'erasure_request', p_request_id, 'abgelehnt', jsonb_build_object('table', 'erasure_requests_immo', 'status_code', 'rejected'));
        RETURN immo_ok(jsonb_build_object('request_id', p_request_id, 'status_code', 'rejected', 'blockers', v_plan -> 'blockers'));
    ELSE
        v_anon := immo_anonymize_party(v_req.party_id, p_request_id);
        v_status := CASE WHEN (v_anon ->> 'anonymized')::boolean THEN 'executed' ELSE 'partially_executed' END;
        v_result := v_anon;
    END IF;

    FOR v_item IN SELECT value FROM jsonb_array_elements(COALESCE(v_plan -> 'items', '[]'::jsonb)) LOOP
        INSERT INTO erasure_request_items_immo (request_id, table_name, action_code, retention_rule_id, blocked_until, performed_at, performed_by, result_note)
        VALUES (p_request_id, v_item ->> 'table_name',
                CASE WHEN v_req.request_type_code = 'restriction' THEN 'block' WHEN v_item ->> 'action_code' = 'anonymize' AND v_status = 'partially_executed' THEN 'block' ELSE v_item ->> 'action_code' END,
                (SELECT (s ->> 'rule_id')::integer FROM jsonb_array_elements(COALESCE(v_plan -> 'sources', '[]'::jsonb)) s ORDER BY s ->> 'due_on' DESC LIMIT 1),
                CASE WHEN v_status = 'partially_executed' THEN (v_plan ->> 'blocked_until')::date END, now(), v_emp, (v_item ->> 'count') || ' Zeilen');
    END LOOP;
    UPDATE erasure_requests_immo SET status_code = v_status, executed_on = CURRENT_DATE, decided_on = CURRENT_DATE, decided_by = v_emp, result = v_result WHERE id = p_request_id;
    RETURN immo_ok(jsonb_build_object('request_id', p_request_id, 'status_code', v_status, 'result', v_result));
END
$$;

-- J  Import ---------------------------------------------------------------------------------------------------------
-- Ablauf: start (Idempotenz) -> load (Zuordnung und Umwandlung) -> validate (Pflicht, Typ, Katalog, Dublette) -> apply (Vorschau, dann
-- Übernahme in einer Transaktion) -> rollback (nur selbst angelegte Datensätze, nur ohne abhängige Vorgänge).
-- Die Übernahme je Zielart steht in immo_import_apply_<art>(batch_id, dry_run); dieses Paket liefert parties, buildings und units,
-- die übrigen Zielarten kommen von den Fachpaketen (bis dahin IMMO_NOT_IMPLEMENTED).

-- Einen Rohwert nach der Umwandlung der Zuordnung lesen: {ok, value} oder {ok:false, code}
CREATE OR REPLACE FUNCTION immo_import_parse_value(p_value text, p_transform text, p_decimal text, p_date_format text) RETURNS jsonb LANGUAGE plpgsql IMMUTABLE AS $$
DECLARE
    v_t    text := btrim(COALESCE(p_value, ''));
    v_fmt  text;
    v_num  text;
    v_date date;
    v_tr   text := lower(COALESCE(NULLIF(btrim(p_transform), ''), 'text'));
BEGIN
    IF v_t = '' THEN RETURN jsonb_build_object('ok', true, 'value', NULL); END IF;
    IF v_tr IN ('text', 'trim') OR v_tr LIKE 'catalog:%' THEN RETURN jsonb_build_object('ok', true, 'value', to_jsonb(v_t)); END IF;
    IF v_tr = 'upper' THEN RETURN jsonb_build_object('ok', true, 'value', to_jsonb(upper(v_t))); END IF;
    IF v_tr = 'lower' THEN RETURN jsonb_build_object('ok', true, 'value', to_jsonb(lower(v_t))); END IF;
    IF v_tr = 'date' THEN
        v_fmt := replace(replace(replace(replace(COALESCE(p_date_format, 'dd.MM.yyyy'), 'yyyy', 'YYYY'), 'yy', 'YY'), 'dd', 'DD'), 'ss', 'SS');
        BEGIN
            v_date := to_date(v_t, v_fmt);
            IF to_char(v_date, v_fmt) <> v_t AND to_char(v_date, v_fmt) <> lpad(v_t, length(to_char(v_date, v_fmt)), '0') THEN
                RETURN jsonb_build_object('ok', false, 'code', 'invalid_date');
            END IF;
        EXCEPTION WHEN OTHERS THEN
            RETURN jsonb_build_object('ok', false, 'code', 'invalid_date');
        END;
        RETURN jsonb_build_object('ok', true, 'value', to_jsonb(v_date::text));
    END IF;
    IF v_tr IN ('number', 'integer') THEN
        v_num := regexp_replace(v_t, '(EUR|€|\s)', '', 'gi');
        IF COALESCE(p_decimal, ',') = ',' THEN v_num := replace(replace(v_num, '.', ''), ',', '.'); ELSE v_num := replace(v_num, ',', ''); END IF;
        IF v_num !~ '^-?[0-9]+(\.[0-9]+)?$' THEN RETURN jsonb_build_object('ok', false, 'code', 'invalid_' || v_tr); END IF;
        IF v_tr = 'integer' AND v_num::numeric <> trunc(v_num::numeric) THEN RETURN jsonb_build_object('ok', false, 'code', 'invalid_integer'); END IF;
        RETURN jsonb_build_object('ok', true, 'value', to_jsonb(trim_scale(v_num::numeric)));
    END IF;
    IF v_tr = 'boolean' THEN
        IF lower(v_t) IN ('1', 'x', 'ja', 'j', 'true', 'wahr', 'yes', 'y') THEN RETURN jsonb_build_object('ok', true, 'value', 'true'::jsonb); END IF;
        IF lower(v_t) IN ('0', 'nein', 'n', 'false', 'falsch', 'no') THEN RETURN jsonb_build_object('ok', true, 'value', 'false'::jsonb); END IF;
        RETURN jsonb_build_object('ok', false, 'code', 'invalid_boolean');
    END IF;
    RETURN jsonb_build_object('ok', false, 'code', 'transform_unknown');
END
$$;

CREATE OR REPLACE FUNCTION immo_import_options(p_batch_id integer) RETURNS jsonb LANGUAGE sql STABLE AS $$
    SELECT jsonb_build_object('decimal_separator', immo_setting('import_decimal_separator'), 'date_format', immo_setting('import_date_format'))
           || COALESCE((SELECT m.options FROM import_mappings_immo m WHERE m.id = b.mapping_id), '{}'::jsonb) || COALESCE(b.options, '{}'::jsonb)
      FROM import_batches_immo b WHERE b.id = p_batch_id
$$;

CREATE OR REPLACE FUNCTION immo_import_start(p_target text, p_format text, p_mapping_id integer, p_file_hash text, p_owner integer, p_building integer, p_options jsonb DEFAULT NULL, p_filename text DEFAULT NULL) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE
    v_key    text;
    v_exist  integer;
    v_id     integer;
    v_map    import_mappings_immo%ROWTYPE;
    v_number text;
BEGIN
    IF NOT EXISTS (SELECT 1 FROM import_target_kinds_immo k WHERE k.code = p_target AND k.active) THEN
        PERFORM immo_raise('import_kind_unknown', 'Unbekannte Zielart des Imports', jsonb_build_object('target_kind_code', p_target));
    END IF;
    IF NOT EXISTS (SELECT 1 FROM import_formats_immo f WHERE f.code = p_format AND f.active) THEN
        PERFORM immo_raise('import_format_unknown', 'Unbekanntes Importformat', jsonb_build_object('format_code', p_format));
    END IF;
    IF p_mapping_id IS NOT NULL THEN
        SELECT * INTO v_map FROM import_mappings_immo m WHERE m.id = p_mapping_id;
        IF NOT FOUND THEN PERFORM immo_raise('not_found', 'Zuordnung nicht gefunden', jsonb_build_object('mapping_id', p_mapping_id)); END IF;
        IF v_map.target_kind_code <> p_target THEN
            PERFORM immo_raise('mapping_mismatch', 'Die Spaltenzuweisung gehört zu einer anderen Art von Import', jsonb_build_object('mapping_id', p_mapping_id, 'target_kind_code', v_map.target_kind_code));
        END IF;
    END IF;
    IF p_owner IS NOT NULL AND NOT EXISTS (SELECT 1 FROM owners_immo o WHERE o.id = p_owner) THEN PERFORM immo_raise('not_found', 'Eigentümer nicht gefunden', jsonb_build_object('owner_id', p_owner)); END IF;
    IF p_building IS NOT NULL AND NOT EXISTS (SELECT 1 FROM buildings_immo b WHERE b.id = p_building) THEN PERFORM immo_raise('not_found', 'Haus nicht gefunden', jsonb_build_object('building_id', p_building)); END IF;
    -- dieselbe Datei zweimal: den vorhandenen Lauf liefern (solange er nicht zurückgenommen wurde)
    IF NOT immo_blank(p_file_hash) THEN
        v_key := md5(p_file_hash || '|' || p_target || '|' || COALESCE(p_owner, 0));
        SELECT b.id INTO v_exist FROM import_batches_immo b WHERE b.idempotency_key = v_key AND b.rolled_back_at IS NULL;
        IF v_exist IS NOT NULL THEN
            RETURN immo_ok(jsonb_build_object('batch_id', v_exist, 'existing', true, 'status_code', (SELECT status_code FROM import_batches_immo WHERE id = v_exist)));
        END IF;
    END IF;
    INSERT INTO import_batches_immo (target_kind_code, format_code, mapping_id, owner_id, building_id, source_filename, file_hash, idempotency_key, options, uploaded_by)
    VALUES (p_target, p_format, p_mapping_id, p_owner, p_building, p_filename, p_file_hash, v_key, p_options, immo_current_employee()) RETURNING id INTO v_id;
    -- Laufnummer, wenn ein Nummernkreis für Importe besteht
    BEGIN
        v_number := immo_next_number('import', 'import_batch', v_id, p_owner, NULL, CURRENT_DATE);
        UPDATE import_batches_immo SET summary = jsonb_build_object('number', v_number) WHERE id = v_id;
    EXCEPTION WHEN SQLSTATE 'P0001' THEN
        v_number := NULL;
    END;
    RETURN immo_ok(jsonb_build_object('batch_id', v_id, 'existing', false, 'status_code', 'uploaded', 'number', v_number));
END
$$;

CREATE OR REPLACE FUNCTION immo_import_load(p_batch_id integer, p_rows jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE
    v_b      import_batches_immo%ROWTYPE;
    v_map    jsonb;
    v_opts   jsonb;
    v_max    integer := COALESCE(immo_setting_num('import_max_rows')::integer, 5000);
    v_cur    integer;
    v_no     integer;
    v_row    jsonb;
    v_col    jsonb;
    v_mapped jsonb;
    v_msgs   jsonb;
    v_p      jsonb;
    v_n      integer := 0;
BEGIN
    SELECT * INTO v_b FROM import_batches_immo WHERE id = p_batch_id FOR UPDATE;
    IF NOT FOUND THEN PERFORM immo_raise('not_found', 'Importlauf nicht gefunden', jsonb_build_object('batch_id', p_batch_id)); END IF;
    IF v_b.status_code NOT IN ('uploaded', 'mapped', 'validated', 'ready') THEN
        PERFORM immo_raise('import_status', 'In diesen Import können keine Zeilen mehr geladen werden', jsonb_build_object('batch_id', p_batch_id, 'status_code', v_b.status_code));
    END IF;
    IF p_rows IS NULL OR jsonb_typeof(p_rows) <> 'array' THEN PERFORM immo_raise('param', 'Die Zeilen müssen als Liste von Objekten übergeben werden'); END IF;
    SELECT count(*), COALESCE(max(row_no), 0) INTO v_cur, v_no FROM import_rows_immo WHERE batch_id = p_batch_id;
    IF v_cur + jsonb_array_length(p_rows) > v_max THEN
        PERFORM immo_raise('import_too_large', 'Die Datei hat zu viele Zeilen für einen Import', jsonb_build_object('max_rows', v_max, 'rows', v_cur + jsonb_array_length(p_rows)));
    END IF;
    v_map := (SELECT m.mapping -> 'columns' FROM import_mappings_immo m WHERE m.id = v_b.mapping_id);
    v_opts := immo_import_options(p_batch_id);
    FOR v_row IN SELECT value FROM jsonb_array_elements(p_rows) LOOP
        v_no := v_no + 1; v_n := v_n + 1;
        v_mapped := '{}'::jsonb; v_msgs := '[]'::jsonb;
        IF jsonb_typeof(v_row) = 'object' THEN
            IF v_map IS NULL THEN
                -- ohne Zuordnung gelten die Spaltennamen der Datei als Zielfelder (Text)
                FOR v_col IN SELECT jsonb_build_object('source', k, 'target', k, 'transform', COALESCE((SELECT CASE WHEN d ->> 'type' LIKE 'catalog:%' THEN 'text' ELSE d ->> 'type' END
                                    FROM import_target_kinds_immo tk, jsonb_array_elements(tk.field_defs -> 'fields') d WHERE tk.code = v_b.target_kind_code AND d ->> 'name' = k LIMIT 1), 'text')) FROM jsonb_object_keys(v_row) k LOOP
                    v_p := immo_import_parse_value(v_row ->> (v_col ->> 'source'), v_col ->> 'transform', v_opts ->> 'decimal_separator', v_opts ->> 'date_format');
                    IF (v_p ->> 'ok')::boolean THEN
                        v_mapped := v_mapped || jsonb_build_object(v_col ->> 'target', v_p -> 'value');
                    ELSE
                        v_msgs := v_msgs || jsonb_build_object('phase', 'parse', 'severity', 'error', 'field', v_col ->> 'target', 'code', v_p ->> 'code', 'value', v_row ->> (v_col ->> 'source'));
                    END IF;
                END LOOP;
            ELSE
                FOR v_col IN SELECT value FROM jsonb_array_elements(v_map) LOOP
                    v_p := immo_import_parse_value(v_row ->> (v_col ->> 'source'), v_col ->> 'transform', v_opts ->> 'decimal_separator', v_opts ->> 'date_format');
                    IF (v_p ->> 'ok')::boolean THEN
                        v_mapped := v_mapped || jsonb_build_object(v_col ->> 'target', v_p -> 'value');
                    ELSE
                        v_msgs := v_msgs || jsonb_build_object('phase', 'parse', 'severity', 'error', 'field', v_col ->> 'target', 'code', v_p ->> 'code', 'value', v_row ->> (v_col ->> 'source'));
                    END IF;
                END LOOP;
            END IF;
        ELSE
            v_msgs := v_msgs || jsonb_build_object('phase', 'parse', 'severity', 'error', 'code', 'row_not_object');
        END IF;
        INSERT INTO import_rows_immo (batch_id, row_no, status_code, raw_data, mapped_data, messages)
        VALUES (p_batch_id, v_no, 'row_pending', v_row, v_mapped, v_msgs);
    END LOOP;
    UPDATE import_batches_immo SET status_code = 'mapped', row_count = (SELECT count(*) FROM import_rows_immo WHERE batch_id = p_batch_id) WHERE id = p_batch_id;
    RETURN immo_ok(jsonb_build_object('batch_id', p_batch_id, 'loaded', v_n, 'row_count', v_cur + v_n, 'status_code', 'mapped'));
END
$$;

-- Hook je Zielart: gibt es den Datensatz schon? (immo_import_exists_<art>(batch_id, mapped))
CREATE OR REPLACE FUNCTION immo_import_exists(p_kind text, p_batch_id integer, p_mapped jsonb) RETURNS boolean LANGUAGE plpgsql STABLE AS $$
DECLARE
    v_fn  text := 'immo_import_exists_' || p_kind;
    v_res boolean;
BEGIN
    IF p_kind !~ '^[a-z0-9_]+$' OR to_regprocedure(v_fn || '(integer,jsonb)') IS NULL THEN RETURN false; END IF;
    EXECUTE format('SELECT %I($1, $2)', v_fn) INTO v_res USING p_batch_id, p_mapped;
    RETURN COALESCE(v_res, false);
END
$$;

CREATE OR REPLACE FUNCTION immo_import_validate(p_batch_id integer) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE
    v_b      import_batches_immo%ROWTYPE;
    v_defs   jsonb;
    v_keys   text[];
    r        record;
    f        jsonb;
    v_name   text;
    v_type   text;
    v_val    jsonb;
    v_mapped jsonb;
    v_msgs   jsonb;
    v_status text;
    v_nk     text;
    v_tbl    text;
    v_code   text;
    v_seen   text[] := ARRAY[]::text[];
    v_valid integer := 0; v_warn integer := 0; v_err integer := 0; v_dup integer := 0;
BEGIN
    SELECT * INTO v_b FROM import_batches_immo WHERE id = p_batch_id FOR UPDATE;
    IF NOT FOUND THEN PERFORM immo_raise('not_found', 'Importlauf nicht gefunden', jsonb_build_object('batch_id', p_batch_id)); END IF;
    IF v_b.status_code NOT IN ('uploaded', 'mapped', 'validated', 'ready') THEN
        PERFORM immo_raise('import_status', 'Dieser Import ist abgeschlossen', jsonb_build_object('batch_id', p_batch_id, 'status_code', v_b.status_code));
    END IF;
    SELECT k.field_defs -> 'fields', string_to_array(k.key_fields, ',') INTO v_defs, v_keys FROM import_target_kinds_immo k WHERE k.code = v_b.target_kind_code;
    v_defs := COALESCE(v_defs, '[]'::jsonb);
    FOR r IN SELECT * FROM import_rows_immo WHERE batch_id = p_batch_id AND status_code NOT IN ('row_applied', 'row_skipped') ORDER BY row_no LOOP
        v_mapped := COALESCE(r.mapped_data, '{}'::jsonb);
        v_msgs := COALESCE((SELECT jsonb_agg(m) FROM jsonb_array_elements(COALESCE(r.messages, '[]'::jsonb)) m WHERE m ->> 'phase' = 'parse'), '[]'::jsonb);
        FOR f IN SELECT value FROM jsonb_array_elements(v_defs) LOOP
            v_name := f ->> 'name'; v_type := COALESCE(f ->> 'type', 'text'); v_val := v_mapped -> v_name;
            IF v_val IS NULL OR jsonb_typeof(v_val) = 'null' THEN
                IF COALESCE((f ->> 'required')::boolean, false) AND NOT EXISTS (SELECT 1 FROM jsonb_array_elements(v_msgs) m WHERE m ->> 'field' = v_name) THEN
                    v_msgs := v_msgs || jsonb_build_object('phase', 'validate', 'severity', 'error', 'field', v_name, 'code', 'required');
                END IF;
                CONTINUE;
            END IF;
            IF v_type = 'integer' AND (jsonb_typeof(v_val) <> 'number' OR (v_val #>> '{}')::numeric <> trunc((v_val #>> '{}')::numeric)) THEN
                v_msgs := v_msgs || jsonb_build_object('phase', 'validate', 'severity', 'error', 'field', v_name, 'code', 'invalid_integer', 'value', v_val);
            ELSIF v_type = 'number' AND jsonb_typeof(v_val) <> 'number' THEN
                v_msgs := v_msgs || jsonb_build_object('phase', 'validate', 'severity', 'error', 'field', v_name, 'code', 'invalid_number', 'value', v_val);
            ELSIF v_type = 'date' AND (jsonb_typeof(v_val) <> 'string' OR immo_try_date(v_val #>> '{}') IS NULL) THEN
                v_msgs := v_msgs || jsonb_build_object('phase', 'validate', 'severity', 'error', 'field', v_name, 'code', 'invalid_date', 'value', v_val);
            ELSIF v_type = 'boolean' AND jsonb_typeof(v_val) <> 'boolean' THEN
                v_msgs := v_msgs || jsonb_build_object('phase', 'validate', 'severity', 'error', 'field', v_name, 'code', 'invalid_boolean', 'value', v_val);
            ELSIF v_type LIKE 'catalog:%' THEN
                v_tbl := substr(v_type, 9);
                IF v_tbl !~ '^[a-z0-9_]+_immo$' OR to_regclass(v_tbl) IS NULL THEN
                    v_msgs := v_msgs || jsonb_build_object('phase', 'validate', 'severity', 'error', 'field', v_name, 'code', 'catalog_missing', 'value', v_tbl);
                ELSE
                    EXECUTE format('SELECT t.code FROM %I t WHERE lower(t.code) = lower($1) OR lower(t.name) = lower($1) ORDER BY (lower(t.code) = lower($1)) DESC LIMIT 1', v_tbl) INTO v_code USING v_val #>> '{}';
                    IF v_code IS NULL THEN
                        v_msgs := v_msgs || jsonb_build_object('phase', 'validate', 'severity', 'error', 'field', v_name, 'code', 'catalog_unknown', 'value', v_val);
                    ELSE
                        v_mapped := v_mapped || jsonb_build_object(v_name, v_code);
                    END IF;
                END IF;
            END IF;
        END LOOP;
        -- Felder, die die Zielart nicht kennt: Warnung (werden nicht übernommen)
        FOR v_name IN SELECT k FROM jsonb_object_keys(v_mapped) k WHERE NOT EXISTS (SELECT 1 FROM jsonb_array_elements(v_defs) d WHERE d ->> 'name' = k) LOOP
            v_msgs := v_msgs || jsonb_build_object('phase', 'validate', 'severity', 'warning', 'field', v_name, 'code', 'unknown_field');
        END LOOP;
        -- natürlicher Schlüssel und Dubletten (im Lauf und im Bestand)
        v_nk := NULL;
        IF v_keys IS NOT NULL THEN
            SELECT NULLIF(string_agg(lower(COALESCE(v_mapped ->> btrim(k), '')), '|' ORDER BY ord), repeat('|', cardinality(v_keys) - 1)) INTO v_nk FROM unnest(v_keys) WITH ORDINALITY u(k, ord);
        END IF;
        v_status := CASE WHEN EXISTS (SELECT 1 FROM jsonb_array_elements(v_msgs) m WHERE m ->> 'severity' = 'error') THEN 'row_error'
                         WHEN EXISTS (SELECT 1 FROM jsonb_array_elements(v_msgs) m WHERE m ->> 'severity' = 'warning') THEN 'row_warning' ELSE 'row_valid' END;
        IF v_status <> 'row_error' AND v_nk IS NOT NULL THEN
            IF v_nk = ANY (v_seen) THEN
                v_status := 'row_duplicate'; v_msgs := v_msgs || jsonb_build_object('phase', 'validate', 'severity', 'warning', 'code', 'duplicate_in_batch');
            ELSIF immo_import_exists(v_b.target_kind_code, p_batch_id, v_mapped) THEN
                v_status := 'row_duplicate'; v_msgs := v_msgs || jsonb_build_object('phase', 'validate', 'severity', 'warning', 'code', 'duplicate_existing');
            END IF;
            v_seen := array_append(v_seen, v_nk);
        END IF;
        UPDATE import_rows_immo SET status_code = v_status, mapped_data = v_mapped, messages = v_msgs, natural_key = v_nk, planned_action = NULL WHERE id = r.id;
        IF v_status = 'row_error' THEN v_err := v_err + 1; ELSIF v_status = 'row_duplicate' THEN v_dup := v_dup + 1;
        ELSIF v_status = 'row_warning' THEN v_warn := v_warn + 1; v_valid := v_valid + 1; ELSE v_valid := v_valid + 1; END IF;
    END LOOP;
    UPDATE import_batches_immo SET valid_count = v_valid, warning_count = v_warn, error_count = v_err, skipped_count = v_dup, validated_at = now(),
           row_count = (SELECT count(*) FROM import_rows_immo WHERE batch_id = p_batch_id),
           status_code = CASE WHEN v_err = 0 THEN 'ready' ELSE 'validated' END WHERE id = p_batch_id;
    RETURN immo_ok(jsonb_build_object('batch_id', p_batch_id, 'valid', v_valid, 'warning', v_warn, 'error', v_err, 'duplicate', v_dup,
                                      'status_code', CASE WHEN v_err = 0 THEN 'ready' ELSE 'validated' END));
END
$$;

CREATE OR REPLACE FUNCTION immo_import_apply(p_batch_id integer, p_dry_run boolean DEFAULT true) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE
    v_b     import_batches_immo%ROWTYPE;
    v_fn    text;
    v_dry   boolean := COALESCE(p_dry_run, true);
    v_skip  boolean;
    v_res   jsonb;
    v_ins   integer; v_upd integer; v_skp integer; v_fail integer;
BEGIN
    SELECT * INTO v_b FROM import_batches_immo WHERE id = p_batch_id FOR UPDATE;
    IF NOT FOUND THEN PERFORM immo_raise('not_found', 'Importlauf nicht gefunden', jsonb_build_object('batch_id', p_batch_id)); END IF;
    IF v_b.status_code NOT IN ('validated', 'ready') THEN
        PERFORM immo_raise('import_status', 'Der Import ist noch nicht geprüft oder schon abgeschlossen', jsonb_build_object('batch_id', p_batch_id, 'status_code', v_b.status_code));
    END IF;
    v_skip := COALESCE((immo_import_options(p_batch_id) ->> 'skip_errors')::boolean, false);
    IF v_b.error_count > 0 AND NOT v_skip THEN
        PERFORM immo_raise('import_has_errors', 'Der Import enthält fehlerhafte Zeilen; bitte beheben oder die fehlerhaften Zeilen überspringen', jsonb_build_object('batch_id', p_batch_id, 'error_count', v_b.error_count));
    END IF;
    SELECT k.target_function INTO v_fn FROM import_target_kinds_immo k WHERE k.code = v_b.target_kind_code;
    IF v_fn IS NULL OR v_fn !~ '^immo_[a-z0-9_]+$' OR to_regprocedure(v_fn || '(integer,boolean)') IS NULL THEN
        PERFORM immo_raise('not_implemented', 'Die Übernahme dieser Zielart ist noch nicht verfügbar', jsonb_build_object('target_kind_code', v_b.target_kind_code, 'function', v_fn));
    END IF;
    EXECUTE format('SELECT %I($1, $2)', v_fn) INTO v_res USING p_batch_id, v_dry;
    IF NOT v_dry THEN
        UPDATE import_rows_immo SET status_code = CASE WHEN planned_action = 'skip' THEN 'row_skipped' ELSE 'row_applied' END
         WHERE batch_id = p_batch_id AND status_code IN ('row_valid', 'row_warning') AND planned_action IS NOT NULL;
        UPDATE import_rows_immo SET status_code = 'row_skipped' WHERE batch_id = p_batch_id AND status_code = 'row_duplicate';
    END IF;
    SELECT count(*) FILTER (WHERE planned_action = 'insert'), count(*) FILTER (WHERE planned_action = 'update'),
           count(*) FILTER (WHERE planned_action = 'skip' OR status_code = 'row_duplicate'), count(*) FILTER (WHERE status_code = 'row_error')
      INTO v_ins, v_upd, v_skp, v_fail FROM import_rows_immo WHERE batch_id = p_batch_id;
    IF NOT v_dry THEN
        UPDATE import_batches_immo SET status_code = CASE WHEN v_fail > 0 THEN 'partially_applied' ELSE 'applied' END, applied_at = now(), applied_by = immo_current_employee(),
               applied_count = v_ins + v_upd, skipped_count = v_skp WHERE id = p_batch_id;
        PERFORM immo_audit_event('import_apply', 'import_batch', p_batch_id, NULL, jsonb_build_object('table', 'import_batches_immo', 'target_kind_code', v_b.target_kind_code, 'inserted', v_ins, 'updated', v_upd, 'skipped', v_skp));
    END IF;
    RETURN immo_ok(jsonb_build_object('batch_id', p_batch_id, 'dry_run', v_dry, 'insert', v_ins, 'update', v_upd, 'skip', v_skp, 'error', v_fail,
        'status_code', CASE WHEN v_dry THEN v_b.status_code WHEN v_fail > 0 THEN 'partially_applied' ELSE 'applied' END,
        'rows', COALESCE((SELECT jsonb_agg(jsonb_build_object('row_no', x.row_no, 'action', COALESCE(x.planned_action, CASE WHEN x.status_code = 'row_duplicate' THEN 'skip' END), 'status_code', x.status_code, 'target_table', x.target_table, 'target_id', x.target_id) ORDER BY x.row_no)
                            FROM (SELECT * FROM import_rows_immo WHERE batch_id = p_batch_id ORDER BY row_no LIMIT 500) x), '[]'::jsonb)));
END
$$;

-- Zurücknehmen: löscht nur selbst angelegte Datensätze; hängt schon etwas daran, bleibt alles stehen und die Hindernisse werden genannt
CREATE OR REPLACE FUNCTION immo_import_rollback(p_batch_id integer) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE
    v_b     import_batches_immo%ROWTYPE;
    r       record;
    v_block jsonb := '[]'::jsonb;
    v_n     integer := 0;
    v_hook  text;
BEGIN
    SELECT * INTO v_b FROM import_batches_immo WHERE id = p_batch_id FOR UPDATE;
    IF NOT FOUND THEN PERFORM immo_raise('not_found', 'Importlauf nicht gefunden', jsonb_build_object('batch_id', p_batch_id)); END IF;
    IF v_b.status_code NOT IN ('applied', 'partially_applied') THEN
        PERFORM immo_raise('import_status', 'Nur übernommene Importe lassen sich zurücknehmen', jsonb_build_object('batch_id', p_batch_id, 'status_code', v_b.status_code));
    END IF;
    BEGIN
        v_hook := 'immo_import_rollback_' || v_b.target_kind_code;
        IF v_hook ~ '^immo_[a-z0-9_]+$' AND to_regprocedure(v_hook || '(integer)') IS NOT NULL THEN EXECUTE format('SELECT %I($1)', v_hook) USING p_batch_id; END IF;
        FOR r IN SELECT i.id, i.row_no, i.target_table, i.target_id FROM import_rows_immo i WHERE i.batch_id = p_batch_id AND i.was_created AND i.target_id IS NOT NULL ORDER BY i.id DESC LOOP
            IF r.target_table !~ '^[a-z0-9_]+_immo$' OR to_regclass(r.target_table) IS NULL THEN CONTINUE; END IF;
            BEGIN
                EXECUTE format('DELETE FROM %I WHERE id = $1', r.target_table) USING r.target_id;
                v_n := v_n + 1;
            EXCEPTION WHEN foreign_key_violation OR restrict_violation THEN
                v_block := v_block || jsonb_build_object('row_no', r.row_no, 'target_table', r.target_table, 'target_id', r.target_id, 'reason', 'Es bestehen abhängige Vorgänge');
            END;
        END LOOP;
        IF jsonb_array_length(v_block) > 0 THEN
            RAISE EXCEPTION USING ERRCODE = 'P0001', MESSAGE = 'IMMO_IMPORT_ROLLBACK_BLOCKED', DETAIL = v_block::text;
        END IF;
    EXCEPTION WHEN SQLSTATE 'P0001' THEN
        IF SQLERRM <> 'IMMO_IMPORT_ROLLBACK_BLOCKED' THEN RAISE; END IF;
        -- alle bisherigen Löschungen dieses Blocks sind damit zurückgerollt
        RETURN jsonb_build_object('ok', false, 'code', 'IMMO_IMPORT_ROLLBACK_BLOCKED', 'blockers', v_block, 'batch_id', p_batch_id);
    END;
    UPDATE import_rows_immo SET status_code = 'row_skipped', target_id = NULL WHERE batch_id = p_batch_id AND was_created;
    UPDATE import_batches_immo SET status_code = 'rolled_back', rolled_back_at = now(), rolled_back_by = immo_current_employee() WHERE id = p_batch_id;
    PERFORM immo_audit_event('import_rollback', 'import_batch', p_batch_id, NULL, jsonb_build_object('table', 'import_batches_immo', 'deleted', v_n));
    RETURN immo_ok(jsonb_build_object('batch_id', p_batch_id, 'deleted', v_n, 'status_code', 'rolled_back'));
END
$$;

CREATE OR REPLACE FUNCTION immo_import_batch_get(p_batch_id integer, p_status text DEFAULT NULL, p_limit integer DEFAULT 200) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
DECLARE
    v_b import_batches_immo%ROWTYPE;
BEGIN
    SELECT * INTO v_b FROM import_batches_immo WHERE id = p_batch_id;
    IF NOT FOUND THEN PERFORM immo_raise('not_found', 'Importlauf nicht gefunden', jsonb_build_object('batch_id', p_batch_id)); END IF;
    RETURN immo_ok(jsonb_build_object(
        'batch', jsonb_build_object('id', v_b.id, 'target_kind_code', v_b.target_kind_code, 'format_code', v_b.format_code, 'status_code', v_b.status_code, 'owner_id', v_b.owner_id,
            'building_id', v_b.building_id, 'mapping_id', v_b.mapping_id, 'source_filename', v_b.source_filename, 'row_count', v_b.row_count, 'valid_count', v_b.valid_count,
            'warning_count', v_b.warning_count, 'error_count', v_b.error_count, 'applied_count', v_b.applied_count, 'skipped_count', v_b.skipped_count,
            'uploaded_at', v_b.uploaded_at, 'applied_at', v_b.applied_at, 'rolled_back_at', v_b.rolled_back_at, 'summary', v_b.summary, 'options', v_b.options),
        'rows', COALESCE((SELECT jsonb_agg(jsonb_build_object('id', x.id, 'row_no', x.row_no, 'status_code', x.status_code, 'raw_data', x.raw_data, 'mapped_data', x.mapped_data,
                          'messages', x.messages, 'planned_action', x.planned_action, 'target_table', x.target_table, 'target_id', x.target_id) ORDER BY x.row_no)
                            FROM (SELECT * FROM import_rows_immo r WHERE r.batch_id = p_batch_id AND (p_status IS NULL OR r.status_code = p_status) ORDER BY r.row_no
                                   LIMIT LEAST(GREATEST(COALESCE(p_limit, 200), 1), 2000)) x), '[]'::jsonb)));
END
$$;

CREATE OR REPLACE FUNCTION immo_import_mapping_save(p_code text, p_name text, p_target text, p_format text, p_mapping jsonb, p_options jsonb DEFAULT NULL, p_owner integer DEFAULT NULL, p_id integer DEFAULT NULL) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE
    v_id integer;
    v_old import_mappings_immo%ROWTYPE;
BEGIN
    IF NOT EXISTS (SELECT 1 FROM import_target_kinds_immo k WHERE k.code = p_target AND k.active) THEN PERFORM immo_raise('import_kind_unknown', 'Unbekannte Zielart des Imports', jsonb_build_object('target_kind_code', p_target)); END IF;
    IF NOT EXISTS (SELECT 1 FROM import_formats_immo f WHERE f.code = p_format AND f.active) THEN PERFORM immo_raise('import_format_unknown', 'Unbekanntes Importformat', jsonb_build_object('format_code', p_format)); END IF;
    IF p_mapping IS NULL OR jsonb_typeof(p_mapping -> 'columns') <> 'array' OR jsonb_array_length(p_mapping -> 'columns') = 0 THEN
        PERFORM immo_raise('param', 'Die Zuordnung braucht eine Liste columns mit source, target und transform');
    END IF;
    IF EXISTS (SELECT 1 FROM jsonb_array_elements(p_mapping -> 'columns') c WHERE immo_blank(c ->> 'source') OR immo_blank(c ->> 'target')) THEN
        PERFORM immo_raise('param', 'Jede Spalte der Zuordnung braucht source und target');
    END IF;
    IF immo_blank(p_code) OR immo_blank(p_name) THEN PERFORM immo_raise('param', 'Code und Name der Zuordnung fehlen'); END IF;
    IF p_id IS NOT NULL THEN
        SELECT * INTO v_old FROM import_mappings_immo WHERE id = p_id;
        IF NOT FOUND THEN PERFORM immo_raise('not_found', 'Zuordnung nicht gefunden', jsonb_build_object('id', p_id)); END IF;
        IF v_old.is_system THEN PERFORM immo_raise('system_row', 'Systemvorlagen sind fest; Kopie unter eigenem Code speichern', jsonb_build_object('id', p_id)); END IF;
        UPDATE import_mappings_immo SET code = p_code, name = p_name, target_kind_code = p_target, format_code = p_format, mapping = p_mapping, options = p_options, owner_id = p_owner WHERE id = p_id;
        v_id := p_id;
    ELSE
        INSERT INTO import_mappings_immo (code, name, target_kind_code, format_code, mapping, options, owner_id, is_system) VALUES (p_code, p_name, p_target, p_format, p_mapping, p_options, p_owner, false) RETURNING id INTO v_id;
    END IF;
    RETURN immo_ok(jsonb_build_object('id', v_id));
END
$$;

CREATE OR REPLACE FUNCTION immo_import_kinds() RETURNS jsonb LANGUAGE sql STABLE AS $$
    SELECT COALESCE(jsonb_agg(jsonb_build_object('code', k.code, 'name', k.name, 'field_defs', k.field_defs, 'key_fields', k.key_fields, 'target_function', k.target_function,
               'implemented', k.target_function IS NOT NULL AND to_regprocedure(k.target_function || '(integer,boolean)') IS NOT NULL,
               'formats', (SELECT jsonb_agg(jsonb_build_object('code', f.code, 'name', f.name, 'is_tabular', f.is_tabular, 'needs_ai', f.needs_ai) ORDER BY f.sort) FROM import_formats_immo f WHERE f.active))
           ORDER BY k.sort), '[]'::jsonb) FROM import_target_kinds_immo k WHERE k.active
$$;

CREATE OR REPLACE FUNCTION immo_import_mapping_list(p_target text DEFAULT NULL) RETURNS jsonb LANGUAGE sql STABLE AS $$
    SELECT COALESCE(jsonb_agg(jsonb_build_object('id', m.id, 'code', m.code, 'name', m.name, 'target_kind_code', m.target_kind_code, 'format_code', m.format_code, 'mapping', m.mapping,
               'options', m.options, 'owner_id', m.owner_id, 'is_system', m.is_system) ORDER BY m.target_kind_code, m.code), '[]'::jsonb)
      FROM import_mappings_immo m WHERE m.active AND (p_target IS NULL OR m.target_kind_code = p_target)
$$;

-- Übernahme je Zielart (Rückgrat) ------------------------------------------------------------------------------------

CREATE OR REPLACE FUNCTION immo_import_exists_parties(p_batch_id integer, p_mapped jsonb) RETURNS boolean LANGUAGE sql STABLE AS $$
    SELECT EXISTS (SELECT 1 FROM parties_current_immo p WHERE lower(p.name) = lower(btrim(concat_ws(' ', p_mapped ->> 'first_name', p_mapped ->> 'name'))))
$$;

CREATE OR REPLACE FUNCTION immo_import_apply_parties(p_batch_id integer, p_dry_run boolean) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE
    r      record;
    m      jsonb;
    v_id   integer;
    v_from date := COALESCE(immo_try_date(immo_import_options(p_batch_id) ->> 'valid_from'), CURRENT_DATE);
    v_cust integer;
    v_full text;
    v_n    integer := 0;
BEGIN
    FOR r IN SELECT * FROM import_rows_immo WHERE batch_id = p_batch_id AND status_code IN ('row_valid', 'row_warning') ORDER BY row_no LOOP
        m := r.mapped_data;
        v_full := btrim(concat_ws(' ', m ->> 'first_name', m ->> 'name'));
        IF immo_import_exists_parties(p_batch_id, m) THEN
            UPDATE import_rows_immo SET planned_action = 'skip' WHERE id = r.id;
        ELSIF p_dry_run THEN
            UPDATE import_rows_immo SET planned_action = 'insert' WHERE id = r.id; v_n := v_n + 1;
        ELSE
            v_cust := NULL;
            IF NOT immo_blank(m ->> 'customer_number') THEN SELECT c.id INTO v_cust FROM customer c WHERE c.customernumber = m ->> 'customer_number' LIMIT 1; END IF;
            INSERT INTO parties_immo (party_type_code, customer_id, note) VALUES (CASE WHEN immo_blank(m ->> 'first_name') THEN 'company' ELSE 'natural_person' END, v_cust, 'Import ' || p_batch_id) RETURNING id INTO v_id;
            INSERT INTO party_names_immo (party_id, name_kind_code, name, last_name, first_name, valid_from) VALUES (v_id, 'legal', v_full, m ->> 'name', m ->> 'first_name', v_from);
            IF NOT (immo_blank(m ->> 'street') AND immo_blank(m ->> 'city') AND immo_blank(m ->> 'zipcode')) THEN
                INSERT INTO party_addresses_immo (party_id, address_type_code, street, zipcode, city, valid_from) VALUES (v_id, 'main', m ->> 'street', m ->> 'zipcode', m ->> 'city', v_from);
            END IF;
            IF NOT immo_blank(m ->> 'email') THEN INSERT INTO party_contacts_immo (party_id, contact_type_code, value, valid_from) VALUES (v_id, 'email', m ->> 'email', v_from); END IF;
            IF NOT immo_blank(m ->> 'phone') THEN INSERT INTO party_contacts_immo (party_id, contact_type_code, value, valid_from) VALUES (v_id, 'phone', m ->> 'phone', v_from); END IF;
            UPDATE import_rows_immo SET planned_action = 'insert', target_table = 'parties_immo', target_id = v_id, was_created = true WHERE id = r.id; v_n := v_n + 1;
        END IF;
    END LOOP;
    RETURN jsonb_build_object('planned', v_n);
END
$$;

CREATE OR REPLACE FUNCTION immo_import_exists_buildings(p_batch_id integer, p_mapped jsonb) RETURNS boolean LANGUAGE sql STABLE AS $$
    SELECT EXISTS (SELECT 1 FROM buildings_immo b WHERE lower(b.name) = lower(p_mapped ->> 'name') OR lower(b.code) = lower(p_mapped ->> 'name'))
$$;

CREATE OR REPLACE FUNCTION immo_import_apply_buildings(p_batch_id integer, p_dry_run boolean) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE
    r      record;
    m      jsonb;
    v_id   integer;
    v_b    import_batches_immo%ROWTYPE;
    v_from date := COALESCE(immo_try_date(immo_import_options(p_batch_id) ->> 'valid_from'), CURRENT_DATE);
    v_type text := COALESCE(immo_import_options(p_batch_id) ->> 'default_building_type_code', 'apartment_building');
    v_n    integer := 0;
BEGIN
    SELECT * INTO v_b FROM import_batches_immo WHERE id = p_batch_id;
    FOR r IN SELECT * FROM import_rows_immo WHERE batch_id = p_batch_id AND status_code IN ('row_valid', 'row_warning') ORDER BY row_no LOOP
        m := r.mapped_data;
        IF immo_import_exists_buildings(p_batch_id, m) THEN
            UPDATE import_rows_immo SET planned_action = 'skip' WHERE id = r.id;
        ELSIF p_dry_run THEN
            UPDATE import_rows_immo SET planned_action = 'insert' WHERE id = r.id; v_n := v_n + 1;
        ELSE
            INSERT INTO buildings_immo (code, name, building_type_code, street, zipcode, city, year_built, valid_from, note)
            VALUES (m ->> 'name', m ->> 'name', COALESCE(m ->> 'building_type_code', v_type), m ->> 'street', m ->> 'zipcode', m ->> 'city', (m ->> 'year_built')::integer, v_from, 'Import ' || p_batch_id)
            RETURNING id INTO v_id;
            IF v_b.owner_id IS NOT NULL THEN
                INSERT INTO ownerships_immo (building_id, holder_owner_id, valid_from, note) VALUES (v_id, v_b.owner_id, v_from, 'import:' || p_batch_id);
            END IF;
            UPDATE import_rows_immo SET planned_action = 'insert', target_table = 'buildings_immo', target_id = v_id, was_created = true WHERE id = r.id; v_n := v_n + 1;
        END IF;
    END LOOP;
    RETURN jsonb_build_object('planned', v_n);
END
$$;

CREATE OR REPLACE FUNCTION immo_import_rollback_buildings(p_batch_id integer) RETURNS void LANGUAGE sql AS $$
    DELETE FROM ownerships_immo WHERE note = 'import:' || p_batch_id AND building_id IN (SELECT target_id FROM import_rows_immo WHERE batch_id = p_batch_id AND was_created)
$$;

CREATE OR REPLACE FUNCTION immo_import_building_id(p_batch_id integer, p_name text) RETURNS integer LANGUAGE sql STABLE AS $$
    SELECT b.id FROM buildings_immo b
     WHERE (lower(b.name) = lower(p_name) OR lower(b.code) = lower(p_name))
       AND (b.id = (SELECT building_id FROM import_batches_immo WHERE id = p_batch_id) OR (SELECT building_id FROM import_batches_immo WHERE id = p_batch_id) IS NULL)
     ORDER BY b.id LIMIT 1
$$;

CREATE OR REPLACE FUNCTION immo_import_exists_units(p_batch_id integer, p_mapped jsonb) RETURNS boolean LANGUAGE sql STABLE AS $$
    SELECT EXISTS (SELECT 1 FROM units_immo u WHERE u.building_id = immo_import_building_id(p_batch_id, p_mapped ->> 'building_name') AND lower(u.unit_no) = lower(p_mapped ->> 'unit_no'))
$$;

CREATE OR REPLACE FUNCTION immo_import_apply_units(p_batch_id integer, p_dry_run boolean) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE
    r      record;
    m      jsonb;
    v_id   integer;
    v_bld  integer;
    k      text;
    v_t    text;
    v_n    integer := 0;
BEGIN
    FOR r IN SELECT * FROM import_rows_immo WHERE batch_id = p_batch_id AND status_code IN ('row_valid', 'row_warning') ORDER BY row_no LOOP
        m := r.mapped_data;
        v_bld := immo_import_building_id(p_batch_id, m ->> 'building_name');
        IF v_bld IS NULL THEN
            UPDATE import_rows_immo SET status_code = 'row_error', messages = COALESCE(messages, '[]'::jsonb) || jsonb_build_object('phase', 'apply', 'severity', 'error', 'field', 'building_name', 'code', 'building_not_found', 'value', m ->> 'building_name') WHERE id = r.id;
        ELSIF immo_import_exists_units(p_batch_id, m) THEN
            UPDATE import_rows_immo SET planned_action = 'skip' WHERE id = r.id;
        ELSIF p_dry_run THEN
            UPDATE import_rows_immo SET planned_action = 'insert' WHERE id = r.id; v_n := v_n + 1;
        ELSE
            INSERT INTO units_immo (building_id, unit_no, name, unit_type_code, floor_label, valid_from, note)
            VALUES (v_bld, m ->> 'unit_no', m ->> 'name', m ->> 'unit_type_code', m ->> 'floor_label',
                    COALESCE(immo_try_date(m ->> 'valid_from'), immo_try_date(immo_import_options(p_batch_id) ->> 'valid_from'), CURRENT_DATE), 'Import ' || p_batch_id)
            RETURNING id INTO v_id;
            -- Flächen und Personen als Kennzahlen; Zuordnung Feld -> Kennzahlart: gleichnamige Kennzahlart der Kataloge
            FOREACH k IN ARRAY ARRAY['living_area', 'usable_area', 'heated_area', 'persons'] LOOP
                IF NOT immo_blank(m ->> k) AND EXISTS (SELECT 1 FROM metric_types_immo t WHERE t.code = k) THEN
                    SELECT t.measure_unit_code INTO v_t FROM metric_types_immo t WHERE t.code = k;
                    INSERT INTO unit_metrics_immo (metric_type_code, unit_id, value, measure_unit_code, source_code, source_ref, valid_from)
                    VALUES (k, v_id, (m ->> k)::numeric, v_t, 'import', 'import:' || p_batch_id, COALESCE(immo_try_date(m ->> 'valid_from'), immo_try_date(immo_import_options(p_batch_id) ->> 'valid_from'), CURRENT_DATE));
                END IF;
            END LOOP;
            UPDATE import_rows_immo SET planned_action = 'insert', target_table = 'units_immo', target_id = v_id, was_created = true WHERE id = r.id; v_n := v_n + 1;
        END IF;
    END LOOP;
    RETURN jsonb_build_object('planned', v_n);
END
$$;

CREATE OR REPLACE FUNCTION immo_import_rollback_units(p_batch_id integer) RETURNS void LANGUAGE sql AS $$
    DELETE FROM unit_metrics_immo WHERE source_ref = 'import:' || p_batch_id AND unit_id IN (SELECT target_id FROM import_rows_immo WHERE batch_id = p_batch_id AND was_created)
$$;

-- K  Assistent (Entwürfe, Vorlagen) ---------------------------------------------------------------------------------
-- Ein Entwurf (setup_drafts_immo + setup_draft_details_immo) sammelt je Schritt die Angaben; die Übernahme in Stammdaten macht
-- immo_setup_building(draft_id) des Fachpakets (bis dahin IMMO_NOT_IMPLEMENTED). Entwürfe verfallen nach wizard_session_ttl_days.

CREATE OR REPLACE FUNCTION immo_template_list(p_mode text DEFAULT NULL, p_country text DEFAULT NULL) RETURNS jsonb LANGUAGE sql STABLE AS $$
    SELECT COALESCE(jsonb_agg(jsonb_build_object('id', t.id, 'code', t.code, 'name', t.name, 'description', t.description, 'mode_code', t.mode_code,
               'change_type_code', t.change_type_code, 'building_type_code', t.building_type_code, 'country', t.country, 'version', t.version,
               'is_system', t.is_system, 'tags', t.tags, 'definition', t.definition) ORDER BY t.sort, t.code), '[]'::jsonb)
      FROM setup_templates_immo t
     WHERE t.active AND (p_mode IS NULL OR t.mode_code = p_mode) AND (p_country IS NULL OR t.country IS NULL OR t.country = p_country)
$$;

CREATE OR REPLACE FUNCTION immo_template_save(p_code text, p_name text, p_mode text, p_definition jsonb, p_description text DEFAULT NULL, p_building_type text DEFAULT NULL, p_country text DEFAULT 'DE', p_change_type text DEFAULT NULL) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE
    v_old setup_templates_immo%ROWTYPE;
    v_id  integer;
BEGIN
    IF immo_blank(p_code) OR immo_blank(p_name) THEN PERFORM immo_raise('param', 'Code und Name der Vorlage fehlen'); END IF;
    IF p_definition IS NULL OR jsonb_typeof(p_definition) <> 'object' THEN PERFORM immo_raise('param', 'Die Vorlage braucht eine Definition als Objekt'); END IF;
    IF NOT EXISTS (SELECT 1 FROM wizard_modes_immo m WHERE m.code = p_mode AND m.active) THEN PERFORM immo_raise('param', 'Unbekannter Assistentenmodus', jsonb_build_object('mode_code', p_mode)); END IF;
    SELECT * INTO v_old FROM setup_templates_immo t WHERE t.code = p_code ORDER BY t.id DESC LIMIT 1 FOR UPDATE;
    IF FOUND THEN
        IF v_old.is_system THEN PERFORM immo_raise('system_row', 'Systemvorlagen sind fest; Kopie unter eigenem Code speichern', jsonb_build_object('code', p_code)); END IF;
        UPDATE setup_templates_immo SET name = p_name, mode_code = p_mode, definition = p_definition, description = p_description, building_type_code = p_building_type,
               country = p_country, change_type_code = p_change_type, version = COALESCE(version, 1) + 1, active = true WHERE id = v_old.id;
        v_id := v_old.id;
    ELSE
        INSERT INTO setup_templates_immo (code, name, mode_code, definition, description, building_type_code, country, change_type_code, is_system)
        VALUES (p_code, p_name, p_mode, p_definition, p_description, p_building_type, p_country, p_change_type, false) RETURNING id INTO v_id;
    END IF;
    RETURN immo_ok(jsonb_build_object('id', v_id, 'version', (SELECT version FROM setup_templates_immo WHERE id = v_id)));
END
$$;

CREATE OR REPLACE FUNCTION immo_wizard_get(p_draft_id integer) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
DECLARE
    v_d setup_drafts_immo%ROWTYPE;
    v_x setup_draft_details_immo%ROWTYPE;
BEGIN
    SELECT * INTO v_d FROM setup_drafts_immo WHERE id = p_draft_id;
    IF NOT FOUND THEN PERFORM immo_raise('not_found', 'Entwurf nicht gefunden', jsonb_build_object('draft_id', p_draft_id)); END IF;
    SELECT * INTO v_x FROM setup_draft_details_immo WHERE draft_id = p_draft_id;
    RETURN immo_ok(jsonb_build_object('draft', to_jsonb(v_d), 'details', to_jsonb(v_x),
        'expired', COALESCE(v_x.expires_at < now() AND NOT v_d.is_completed, false)));
END
$$;

CREATE OR REPLACE FUNCTION immo_wizard_start(p_mode text DEFAULT 'create_building', p_template_code text DEFAULT NULL, p_owner integer DEFAULT NULL, p_building integer DEFAULT NULL,
                                             p_name text DEFAULT NULL, p_effective_from date DEFAULT NULL, p_change_type text DEFAULT NULL) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE
    v_tpl   setup_templates_immo%ROWTYPE;
    v_id    integer;
    v_step  text;
    v_ttl   numeric := COALESCE(immo_setting_num('wizard_session_ttl_days', p_owner, p_building), 30);
BEGIN
    IF NOT EXISTS (SELECT 1 FROM wizard_modes_immo m WHERE m.code = p_mode AND m.active) THEN PERFORM immo_raise('param', 'Unbekannter Assistentenmodus', jsonb_build_object('mode_code', p_mode)); END IF;
    IF p_mode = 'change_building' AND p_building IS NULL THEN PERFORM immo_raise('building_required', 'Für eine Änderung am Haus muss das Haus angegeben werden'); END IF;
    IF p_mode = 'change_building' AND p_change_type IS NOT NULL AND NOT EXISTS (SELECT 1 FROM structure_change_types_immo c WHERE c.code = p_change_type) THEN
        PERFORM immo_raise('param', 'Unbekannte Art der Änderung', jsonb_build_object('change_type_code', p_change_type));
    END IF;
    IF p_owner IS NOT NULL AND NOT EXISTS (SELECT 1 FROM owners_immo o WHERE o.id = p_owner) THEN PERFORM immo_raise('not_found', 'Eigentümer nicht gefunden', jsonb_build_object('owner_id', p_owner)); END IF;
    IF p_building IS NOT NULL AND NOT EXISTS (SELECT 1 FROM buildings_immo b WHERE b.id = p_building) THEN PERFORM immo_raise('not_found', 'Haus nicht gefunden', jsonb_build_object('building_id', p_building)); END IF;
    IF p_template_code IS NOT NULL THEN
        SELECT * INTO v_tpl FROM setup_templates_immo t WHERE t.code = p_template_code AND t.active AND t.mode_code = p_mode ORDER BY t.id DESC LIMIT 1;
        IF NOT FOUND THEN PERFORM immo_raise('not_found', 'Vorlage nicht gefunden', jsonb_build_object('template_code', p_template_code, 'mode_code', p_mode)); END IF;
    END IF;
    SELECT s.code INTO v_step FROM setup_steps_immo s WHERE s.active ORDER BY s.sort LIMIT 1;
    INSERT INTO setup_drafts_immo (name, building_id, current_step_code, payload)
    VALUES (COALESCE(p_name, v_tpl.name, 'Entwurf'), p_building, v_step, jsonb_build_object('template', v_tpl.definition, 'steps', '{}'::jsonb)) RETURNING id INTO v_id;
    INSERT INTO setup_draft_details_immo (draft_id, mode_code, change_type_code, template_id, template_code, employee_id, owner_id, effective_from, expires_at)
    VALUES (v_id, p_mode, COALESCE(p_change_type, v_tpl.change_type_code), v_tpl.id, v_tpl.code, immo_current_employee(), p_owner, COALESCE(p_effective_from, CURRENT_DATE), now() + make_interval(days => v_ttl::integer));
    RETURN immo_ok(jsonb_build_object('draft_id', v_id, 'current_step_code', v_step, 'revision', 1));
END
$$;

CREATE OR REPLACE FUNCTION immo_wizard_save(p_draft_id integer, p_step text, p_data jsonb, p_revision integer DEFAULT NULL) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE
    v_d setup_drafts_immo%ROWTYPE;
    v_x setup_draft_details_immo%ROWTYPE;
    v_ttl numeric;
BEGIN
    SELECT * INTO v_d FROM setup_drafts_immo WHERE id = p_draft_id FOR UPDATE;
    IF NOT FOUND THEN PERFORM immo_raise('not_found', 'Entwurf nicht gefunden', jsonb_build_object('draft_id', p_draft_id)); END IF;
    SELECT * INTO v_x FROM setup_draft_details_immo WHERE draft_id = p_draft_id FOR UPDATE;
    IF v_d.is_completed THEN PERFORM immo_raise('wizard_completed', 'Der Entwurf ist bereits übernommen', jsonb_build_object('draft_id', p_draft_id)); END IF;
    IF v_x.expires_at IS NOT NULL AND v_x.expires_at < now() THEN PERFORM immo_raise('wizard_expired', 'Der Entwurf ist abgelaufen', jsonb_build_object('draft_id', p_draft_id, 'expires_at', v_x.expires_at)); END IF;
    IF NOT EXISTS (SELECT 1 FROM setup_steps_immo s WHERE s.code = p_step) THEN PERFORM immo_raise('param', 'Unbekannter Schritt', jsonb_build_object('step', p_step)); END IF;
    IF p_data IS NULL OR jsonb_typeof(p_data) NOT IN ('object', 'array') THEN PERFORM immo_raise('param', 'Die Angaben des Schritts müssen ein Objekt oder eine Liste sein'); END IF;
    IF p_revision IS NOT NULL AND p_revision <> v_x.revision THEN
        PERFORM immo_raise('revision_conflict', 'Der Entwurf wurde zwischenzeitlich geändert', jsonb_build_object('draft_id', p_draft_id, 'expected', p_revision, 'actual', v_x.revision));
    END IF;
    v_ttl := COALESCE(immo_setting_num('wizard_session_ttl_days', v_x.owner_id, v_d.building_id), 30);
    UPDATE setup_drafts_immo SET payload = jsonb_set(payload, ARRAY['steps', p_step], p_data, true), current_step_code = p_step WHERE id = p_draft_id;
    UPDATE setup_draft_details_immo SET revision = revision + 1, expires_at = now() + make_interval(days => v_ttl::integer) WHERE draft_id = p_draft_id;
    RETURN immo_ok(jsonb_build_object('draft_id', p_draft_id, 'revision', v_x.revision + 1, 'current_step_code', p_step));
END
$$;

CREATE OR REPLACE FUNCTION immo_wizard_validate(p_draft_id integer) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE
    v_d    setup_drafts_immo%ROWTYPE;
    v_x    setup_draft_details_immo%ROWTYPE;
    v_st   jsonb;
    v_err  jsonb := '[]'::jsonb;
    v_warn jsonb := '[]'::jsonb;
    v_u    jsonb;
    v_i    integer := 0;
BEGIN
    SELECT * INTO v_d FROM setup_drafts_immo WHERE id = p_draft_id;
    IF NOT FOUND THEN PERFORM immo_raise('not_found', 'Entwurf nicht gefunden', jsonb_build_object('draft_id', p_draft_id)); END IF;
    SELECT * INTO v_x FROM setup_draft_details_immo WHERE draft_id = p_draft_id;
    v_st := COALESCE(v_d.payload -> 'steps', '{}'::jsonb);
    IF v_x.mode_code = 'create_building' THEN
        IF immo_blank(v_st #>> '{master,name}') THEN v_err := v_err || jsonb_build_object('step', 'master', 'field', 'name', 'code', 'required'); END IF;
        IF immo_blank(v_st #>> '{master,building_type_code}') THEN
            v_err := v_err || jsonb_build_object('step', 'master', 'field', 'building_type_code', 'code', 'required');
        ELSIF NOT EXISTS (SELECT 1 FROM building_types_immo b WHERE b.code = v_st #>> '{master,building_type_code}') THEN
            v_err := v_err || jsonb_build_object('step', 'master', 'field', 'building_type_code', 'code', 'catalog_unknown');
        END IF;
        IF jsonb_typeof(v_st -> 'units') IS DISTINCT FROM 'array' OR jsonb_array_length(v_st -> 'units') = 0 THEN
            v_err := v_err || jsonb_build_object('step', 'units', 'field', 'units', 'code', 'required');
        ELSE
            FOR v_u IN SELECT value FROM jsonb_array_elements(v_st -> 'units') LOOP
                v_i := v_i + 1;
                IF immo_blank(v_u ->> 'name') THEN v_err := v_err || jsonb_build_object('step', 'units', 'field', 'name', 'index', v_i, 'code', 'required'); END IF;
                IF NOT immo_blank(v_u ->> 'unit_type_code') AND NOT EXISTS (SELECT 1 FROM unit_types_immo t WHERE t.code = v_u ->> 'unit_type_code') THEN
                    v_err := v_err || jsonb_build_object('step', 'units', 'field', 'unit_type_code', 'index', v_i, 'code', 'catalog_unknown');
                END IF;
            END LOOP;
        END IF;
    ELSE
        IF v_x.change_type_code IS NULL THEN v_err := v_err || jsonb_build_object('step', 'summary', 'field', 'change_type_code', 'code', 'required'); END IF;
        IF v_d.building_id IS NULL THEN v_err := v_err || jsonb_build_object('step', 'master', 'field', 'building_id', 'code', 'required'); END IF;
    END IF;
    -- Schritte ohne Angaben: nur Hinweis
    SELECT COALESCE(jsonb_agg(jsonb_build_object('step', s.code, 'code', 'step_empty') ORDER BY s.sort), '[]'::jsonb) INTO v_warn
      FROM setup_steps_immo s WHERE s.active AND s.code <> 'summary' AND NOT jsonb_exists(v_st, s.code);
    UPDATE setup_drafts_immo SET warnings = v_warn WHERE id = p_draft_id;
    RETURN immo_ok(jsonb_build_object('draft_id', p_draft_id, 'valid', jsonb_array_length(v_err) = 0, 'errors', v_err, 'warnings', v_warn));
END
$$;

CREATE OR REPLACE FUNCTION immo_wizard_apply(p_draft_id integer, p_dry_run boolean DEFAULT true) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE
    v_d   setup_drafts_immo%ROWTYPE;
    v_x   setup_draft_details_immo%ROWTYPE;
    v_val jsonb;
    v_res jsonb;
BEGIN
    SELECT * INTO v_d FROM setup_drafts_immo WHERE id = p_draft_id FOR UPDATE;
    IF NOT FOUND THEN PERFORM immo_raise('not_found', 'Entwurf nicht gefunden', jsonb_build_object('draft_id', p_draft_id)); END IF;
    SELECT * INTO v_x FROM setup_draft_details_immo WHERE draft_id = p_draft_id;
    IF v_d.is_completed THEN PERFORM immo_raise('wizard_completed', 'Der Entwurf ist bereits übernommen', jsonb_build_object('draft_id', p_draft_id)); END IF;
    IF v_x.expires_at IS NOT NULL AND v_x.expires_at < now() THEN PERFORM immo_raise('wizard_expired', 'Der Entwurf ist abgelaufen', jsonb_build_object('draft_id', p_draft_id)); END IF;
    v_val := immo_wizard_validate(p_draft_id);
    IF NOT (v_val ->> 'valid')::boolean THEN
        PERFORM immo_raise('wizard_invalid', 'Der Entwurf ist unvollständig', jsonb_build_object('draft_id', p_draft_id, 'errors', v_val -> 'errors'));
    END IF;
    IF COALESCE(p_dry_run, true) THEN
        RETURN immo_ok(jsonb_build_object('draft_id', p_draft_id, 'dry_run', true, 'warnings', v_val -> 'warnings'));
    END IF;
    IF to_regprocedure('immo_setup_building(integer)') IS NULL THEN
        PERFORM immo_raise('not_implemented', 'Die Übernahme des Assistenten ist noch nicht verfügbar', jsonb_build_object('function', 'immo_setup_building'));
    END IF;
    EXECUTE 'SELECT immo_setup_building($1)' INTO v_res USING p_draft_id;
    UPDATE setup_drafts_immo SET is_completed = true, completed_at = now(), result = v_res WHERE id = p_draft_id;
    PERFORM immo_audit_event('wizard_apply', 'setup_draft', p_draft_id, NULL, jsonb_build_object('table', 'setup_drafts_immo'));
    RETURN immo_ok(jsonb_build_object('draft_id', p_draft_id, 'dry_run', false, 'result', v_res));
END
$$;

-- Verfallene, nicht übernommene Entwürfe entfernen (Entwürfe sind flüchtig; übernommene bleiben)
CREATE OR REPLACE FUNCTION immo_wizard_expire() RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE
    v_n integer;
BEGIN
    WITH d AS (
        DELETE FROM setup_drafts_immo s USING setup_draft_details_immo x
         WHERE x.draft_id = s.id AND NOT s.is_completed AND x.expires_at IS NOT NULL AND x.expires_at < now() RETURNING s.id)
    SELECT count(*) INTO v_n FROM d;
    RETURN immo_ok(jsonb_build_object('removed', v_n));
END
$$;

-- M  API-Anbindung (jsonb nach jsonb), eingetragen in api_functions_immo; Aufruf über immo_api(function, payload, employee) ----------------

-- Eingabe-Leser der API: falsche Typen aus der Oberfläche ergeben IMMO_PARAM statt eines PostgreSQL-Rohfehlers
CREATE OR REPLACE FUNCTION immo_pj_bigint(p jsonb, k text) RETURNS bigint LANGUAGE plpgsql IMMUTABLE AS $$
DECLARE
    v_t text := NULLIF(btrim(p ->> k), '');
BEGIN
    IF v_t IS NULL THEN RETURN NULL; END IF;
    IF v_t !~ '^-?[0-9]{1,18}(\.0+)?$' THEN
        PERFORM immo_raise('param', 'Der Wert muss eine ganze Zahl sein', jsonb_build_object('field', k));
    END IF;
    RETURN v_t::numeric::bigint;
END
$$;
CREATE OR REPLACE FUNCTION immo_pj_int(p jsonb, k text) RETURNS integer LANGUAGE plpgsql IMMUTABLE AS $$
DECLARE
    v_n bigint := immo_pj_bigint(p, k);
BEGIN
    IF v_n IS NOT NULL AND v_n NOT BETWEEN -2147483648 AND 2147483647 THEN
        PERFORM immo_raise('param', 'Die Zahl ist zu groß', jsonb_build_object('field', k));
    END IF;
    RETURN v_n::integer;
END
$$;
CREATE OR REPLACE FUNCTION immo_pj_date(p jsonb, k text) RETURNS date LANGUAGE plpgsql IMMUTABLE AS $$
DECLARE
    v_t text := NULLIF(btrim(p ->> k), '');
BEGIN
    IF v_t IS NULL THEN RETURN NULL; END IF;
    BEGIN
        RETURN v_t::date;
    EXCEPTION WHEN OTHERS THEN
        PERFORM immo_raise('param', 'Der Wert muss ein Datum sein (JJJJ-MM-TT)', jsonb_build_object('field', k));
    END;
    RETURN NULL;
END
$$;
CREATE OR REPLACE FUNCTION immo_pj_ts(p jsonb, k text) RETURNS timestamptz LANGUAGE plpgsql STABLE AS $$
DECLARE
    v_t text := NULLIF(btrim(p ->> k), '');
BEGIN
    IF v_t IS NULL THEN RETURN NULL; END IF;
    BEGIN
        RETURN v_t::timestamptz;
    EXCEPTION WHEN OTHERS THEN
        PERFORM immo_raise('param', 'Der Wert muss ein Zeitpunkt sein', jsonb_build_object('field', k));
    END;
    RETURN NULL;
END
$$;
-- Liste von Texten aus einem JSON-Array; kein Array (oder verschachtelte Werte) ergibt IMMO_PARAM
CREATE OR REPLACE FUNCTION immo_pj_texts(p jsonb, k text) RETURNS text[] LANGUAGE plpgsql IMMUTABLE AS $$
DECLARE
    v_a text[];
BEGIN
    IF p -> k IS NULL OR jsonb_typeof(p -> k) = 'null' THEN RETURN ARRAY[]::text[]; END IF;
    IF jsonb_typeof(p -> k) <> 'array' OR EXISTS (SELECT 1 FROM jsonb_array_elements(p -> k) e WHERE jsonb_typeof(e) NOT IN ('string', 'number', 'boolean')) THEN
        PERFORM immo_raise('param', 'Der Wert muss eine Liste von Texten sein', jsonb_build_object('field', k));
    END IF;
    SELECT COALESCE(array_agg(e), ARRAY[]::text[]) INTO v_a FROM jsonb_array_elements_text(p -> k) e;
    RETURN v_a;
END
$$;
CREATE OR REPLACE FUNCTION immo_pj_bool(p jsonb, k text, p_default boolean DEFAULT false) RETURNS boolean LANGUAGE sql IMMUTABLE AS $$
    SELECT COALESCE(CASE WHEN jsonb_typeof(p -> k) = 'boolean' THEN (p -> k)::text::boolean ELSE lower(NULLIF(btrim(p ->> k), '')) IN ('true', 't', '1', 'ja') END, p_default)
$$;
CREATE OR REPLACE FUNCTION immo_pj_text(p jsonb, k text) RETURNS text LANGUAGE sql IMMUTABLE AS $$ SELECT NULLIF(btrim(p ->> k), '') $$;

-- Rückgabe vereinheitlichen: Objekte mit ok bleiben, alles andere wird unter dem Schlüssel verpackt
CREATE OR REPLACE FUNCTION immo_api_wrap(p_value jsonb, p_key text) RETURNS jsonb LANGUAGE sql IMMUTABLE AS $$
    SELECT CASE WHEN jsonb_typeof(p_value) = 'object' AND jsonb_exists(p_value, 'ok') THEN p_value ELSE immo_ok(jsonb_build_object(p_key, p_value)) END
$$;

-- Recht und Geltungsbereich prüfen: ohne Objektbezug über alle Geltungsbereiche (irgendein Bereich genügt), mit Objektbezug gezielt
CREATE OR REPLACE FUNCTION immo_api_check(p_action text, p_payload jsonb, p_global boolean DEFAULT false) RETURNS void LANGUAGE plpgsql AS $$
BEGIN
    PERFORM immo_require_user();
    IF p_global THEN
        PERFORM immo_require_global(p_action);
    ELSE
        PERFORM immo_require(immo_current_employee(), p_action, immo_pj_int(p_payload, 'owner_id'), immo_pj_int(p_payload, 'building_id'), immo_pj_int(p_payload, 'plot_id'));
    END IF;
END
$$;

-- Geltungsbereich einer Entität (Eigentümer, Grundstück, Haus), abgeleitet aus ihrer Tabelle: die Rechteprüfung der Prüf-Aktionen
-- soll Befunde fremder Objekte nicht preisgeben. Unbekannte Tabellen oder Zeilen ergeben {} (dann prüft der Aufruf nur das Recht an sich).
CREATE OR REPLACE FUNCTION immo_entity_scope(p_entity_type text, p_entity_id bigint) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
DECLARE
    v_table text;
    v_pk    text;
    v_cols  text[];
    v_row   jsonb;
    v_owner integer;
    v_bld   integer;
    v_plot  integer;
BEGIN
    IF p_entity_type IS NULL OR p_entity_id IS NULL THEN RETURN '{}'::jsonb; END IF;
    SELECT e.table_name, COALESCE(e.pk_column, 'id') INTO v_table, v_pk FROM entity_types_immo e WHERE e.code = p_entity_type;
    IF v_table IS NULL OR to_regclass(v_table) IS NULL THEN RETURN '{}'::jsonb; END IF;
    IF v_table = 'buildings_immo' THEN RETURN jsonb_build_object('building_id', p_entity_id); END IF;
    IF v_table = 'plots_immo' THEN RETURN jsonb_build_object('plot_id', p_entity_id); END IF;
    IF v_table = 'owners_immo' THEN RETURN jsonb_build_object('owner_id', p_entity_id); END IF;
    SELECT array_agg(c.column_name::text) INTO v_cols FROM information_schema.columns c
     WHERE c.table_schema = 'public' AND c.table_name = v_table AND c.column_name IN ('owner_id', 'building_id', 'plot_id', 'unit_id', 'contract_id');
    IF v_cols IS NULL OR v_pk NOT IN (SELECT column_name FROM information_schema.columns WHERE table_schema = 'public' AND table_name = v_table) THEN RETURN '{}'::jsonb; END IF;
    EXECUTE format('SELECT (SELECT jsonb_object_agg(k, v) FROM jsonb_each(to_jsonb(t)) j(k, v) WHERE k = ANY ($2)) FROM %I t WHERE t.%I::text = $1::text LIMIT 1', v_table, v_pk)
       INTO v_row USING p_entity_id, v_cols;
    IF v_row IS NULL THEN RETURN '{}'::jsonb; END IF;
    v_owner := NULLIF(v_row ->> 'owner_id', '')::integer;
    v_bld   := NULLIF(v_row ->> 'building_id', '')::integer;
    v_plot  := NULLIF(v_row ->> 'plot_id', '')::integer;
    IF v_bld IS NULL AND v_row ->> 'unit_id' IS NOT NULL THEN SELECT u.building_id INTO v_bld FROM units_immo u WHERE u.id = (v_row ->> 'unit_id')::integer; END IF;
    IF v_owner IS NULL AND v_bld IS NULL AND v_row ->> 'contract_id' IS NOT NULL THEN SELECT c.owner_id INTO v_owner FROM contracts_immo c WHERE c.id = (v_row ->> 'contract_id')::integer; END IF;
    RETURN jsonb_strip_nulls(jsonb_build_object('owner_id', v_owner, 'building_id', v_bld, 'plot_id', v_plot));
END
$$;

-- Recht und Geltungsbereich einer Entität prüfen (Prüf-Aktionen)
CREATE OR REPLACE FUNCTION immo_api_check_entity(p_action text, p_entity_type text, p_entity_id bigint) RETURNS void LANGUAGE plpgsql AS $$
BEGIN
    PERFORM immo_api_check(p_action, immo_entity_scope(p_entity_type, p_entity_id));
END
$$;

-- Rechtsparameter
CREATE OR REPLACE FUNCTION immo_api_get_legal_params(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
BEGIN PERFORM immo_api_check('masterdata.read', p);
    RETURN immo_ok(jsonb_build_object('params', immo_legal_param_list(COALESCE(immo_pj_text(p, 'region_code'), 'DE'), COALESCE(immo_pj_date(p, 'date'), CURRENT_DATE), immo_pj_text(p, 'area_code'), immo_pj_int(p, 'owner_id'))));
END $$;
CREATE OR REPLACE FUNCTION immo_api_get_legal_param(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
BEGIN PERFORM immo_api_check('masterdata.read', p);
    RETURN immo_ok(jsonb_build_object('param', immo_legal_param(immo_pj_text(p, 'key'), COALESCE(immo_pj_text(p, 'region_code'), 'DE'), COALESCE(immo_pj_date(p, 'date'), CURRENT_DATE), COALESCE(p ->> 'param_key', ''), immo_pj_int(p, 'owner_id'), immo_pj_bool(p, 'allow_draft'))));
END $$;
CREATE OR REPLACE FUNCTION immo_api_save_legal_param_override(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
BEGIN PERFORM immo_api_check('legal_params.manage', p, true);
    RETURN immo_api_wrap(immo_legal_param_override(immo_pj_text(p, 'key'), COALESCE(immo_pj_text(p, 'region_code'), 'DE'), p -> 'value', COALESCE(immo_pj_date(p, 'valid_from'), CURRENT_DATE), immo_pj_int(p, 'owner_id'), p ->> 'reason', COALESCE(p ->> 'param_key', '')), 'override');
END $$;
CREATE OR REPLACE FUNCTION immo_api_get_legal_review_due(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
BEGIN PERFORM immo_api_check('legal_params.manage', p, true);
    RETURN immo_ok(jsonb_build_object('due', immo_legal_review_due(COALESCE(immo_pj_date(p, 'date'), CURRENT_DATE))));
END $$;

-- Einstellungen
CREATE OR REPLACE FUNCTION immo_api_get_immo_settings(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
BEGIN PERFORM immo_api_check('settings.manage', p, true);
    RETURN immo_api_wrap(immo_setting_list(immo_pj_int(p, 'owner_id'), immo_pj_int(p, 'building_id'), COALESCE(immo_pj_date(p, 'date'), CURRENT_DATE)), 'settings');
END $$;
CREATE OR REPLACE FUNCTION immo_api_save_immo_setting(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
BEGIN PERFORM immo_api_check('settings.manage', p, true);
    RETURN immo_api_wrap(immo_setting_set(p ->> 'code', p ->> 'value', immo_pj_int(p, 'owner_id'), immo_pj_int(p, 'building_id'), COALESCE(immo_pj_date(p, 'valid_from'), CURRENT_DATE), p ->> 'reason'), 'setting');
END $$;

-- Rechtsprüfung
CREATE OR REPLACE FUNCTION immo_api_get_compliance_rules(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
BEGIN PERFORM immo_api_check('compliance.view', p);
    RETURN immo_api_wrap(immo_compliance_rule_list(immo_pj_text(p, 'area_code'), immo_pj_text(p, 'entity_type')), 'rules');
END $$;
CREATE OR REPLACE FUNCTION immo_api_set_compliance_rule_disabled(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
BEGIN PERFORM immo_api_check('legal_params.manage', p, true);
    RETURN immo_api_wrap(immo_compliance_rule_set_disabled(immo_pj_int(p, 'rule_id'), immo_pj_bool(p, 'disabled', true), p ->> 'reason'), 'rule');
END $$;
CREATE OR REPLACE FUNCTION immo_api_run_compliance(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
BEGIN PERFORM immo_api_check_entity('compliance.view', p ->> 'entity_type', immo_pj_bigint(p, 'entity_id'));
    RETURN immo_api_wrap(immo_compliance_run(p ->> 'entity_type', immo_pj_bigint(p, 'entity_id'), COALESCE(immo_pj_text(p, 'trigger'), 'manual'), p -> 'context'), 'run');
END $$;
CREATE OR REPLACE FUNCTION immo_api_get_compliance_status(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
BEGIN PERFORM immo_api_check_entity('compliance.view', p ->> 'entity_type', immo_pj_bigint(p, 'entity_id'));
    RETURN immo_api_wrap(immo_compliance_status(p ->> 'entity_type', immo_pj_bigint(p, 'entity_id')), 'status');
END $$;
CREATE OR REPLACE FUNCTION immo_api_confirm_compliance_finding(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
BEGIN PERFORM immo_api_check_entity('compliance.confirm_deviation', (SELECT f.entity_type FROM compliance_findings_immo f WHERE f.id = immo_pj_bigint(p, 'finding_id')),
                                        (SELECT f.entity_id FROM compliance_findings_immo f WHERE f.id = immo_pj_bigint(p, 'finding_id')));
    RETURN immo_api_wrap(immo_compliance_confirm(immo_pj_bigint(p, 'finding_id'), p ->> 'reason'), 'finding');
END $$;

-- Rollen und Rechte
CREATE OR REPLACE FUNCTION immo_api_get_roles(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
BEGIN PERFORM immo_api_check('roles.manage', p, true); RETURN immo_api_wrap(immo_roles_list(), 'roles'); END $$;
CREATE OR REPLACE FUNCTION immo_api_save_role_permissions(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
BEGIN PERFORM immo_api_check('roles.manage', p, true);
    RETURN immo_api_wrap(immo_role_permissions_save(p ->> 'role_code', immo_pj_texts(p, 'actions'), immo_pj_text(p, 'name')), 'role');
END $$;
CREATE OR REPLACE FUNCTION immo_api_get_user_scopes(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
BEGIN PERFORM immo_api_check('roles.manage', p, true); RETURN immo_api_wrap(immo_user_scope_list(immo_pj_int(p, 'employee_id')), 'scopes'); END $$;
CREATE OR REPLACE FUNCTION immo_api_save_user_scope(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
BEGIN PERFORM immo_api_check('roles.manage', p, true);
    RETURN immo_api_wrap(immo_user_scope_save(immo_pj_int(p, 'employee_id'), p ->> 'role_code', immo_pj_int(p, 'owner_id'), immo_pj_int(p, 'plot_id'), immo_pj_int(p, 'building_id'),
                         COALESCE(immo_pj_date(p, 'valid_from'), CURRENT_DATE), immo_pj_date(p, 'valid_to'), immo_pj_int(p, 'id'), immo_pj_text(p, 'note')), 'scope');
END $$;
CREATE OR REPLACE FUNCTION immo_api_delete_user_scope(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
BEGIN PERFORM immo_api_check('roles.manage', p, true); RETURN immo_api_wrap(immo_user_scope_delete(immo_pj_int(p, 'id')), 'scope'); END $$;
CREATE OR REPLACE FUNCTION immo_api_get_my_permissions(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
BEGIN PERFORM immo_require_user(); RETURN immo_api_wrap(immo_my_permissions(NULL), 'permissions'); END $$;

-- Protokoll
CREATE OR REPLACE FUNCTION immo_api_get_audit_log(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
BEGIN PERFORM immo_api_check('audit.read', p, true);
    RETURN immo_api_wrap(immo_audit_list(immo_pj_text(p, 'entity_type'), immo_pj_bigint(p, 'record_id'), immo_pj_int(p, 'employee_id'),
                         immo_pj_ts(p, 'from'), immo_pj_ts(p, 'to'), COALESCE(immo_pj_int(p, 'limit'), 200), immo_pj_text(p, 'table')), 'entries');
END $$;

-- Nummernkreise
CREATE OR REPLACE FUNCTION immo_api_get_number_ranges(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
BEGIN PERFORM immo_api_check('numbers.manage', p, true); RETURN immo_api_wrap(immo_number_range_list(), 'ranges'); END $$;
CREATE OR REPLACE FUNCTION immo_api_save_number_range(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
BEGIN PERFORM immo_api_check('numbers.manage', p, true);
    RETURN immo_api_wrap(immo_number_range_save(p ->> 'code', p ->> 'pattern', COALESCE(immo_pj_text(p, 'reset_mode_code'), 'never'), immo_pj_int(p, 'owner_id'), immo_pj_bigint(p, 'start_value'),
                         COALESCE(immo_pj_date(p, 'valid_from'), CURRENT_DATE), immo_pj_text(p, 'name'), immo_pj_text(p, 'entity_type'), COALESCE(immo_pj_int(p, 'step'), 1)), 'range');
END $$;
CREATE OR REPLACE FUNCTION immo_api_preview_number(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
BEGIN PERFORM immo_api_check('numbers.manage', p, true);
    RETURN immo_ok(jsonb_build_object('preview', immo_number_preview(p ->> 'range_code', immo_pj_int(p, 'owner_id'), immo_pj_int(p, 'building_id'), COALESCE(immo_pj_date(p, 'date'), CURRENT_DATE))));
END $$;

-- Import
CREATE OR REPLACE FUNCTION immo_api_get_import_kinds(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
BEGIN PERFORM immo_api_check('import.run', p); RETURN immo_ok(jsonb_build_object('kinds', immo_import_kinds())); END $$;
CREATE OR REPLACE FUNCTION immo_api_get_import_mappings(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
BEGIN PERFORM immo_api_check('import.run', p); RETURN immo_ok(jsonb_build_object('mappings', immo_import_mapping_list(immo_pj_text(p, 'target_kind_code')))); END $$;
CREATE OR REPLACE FUNCTION immo_api_save_import_mapping(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
BEGIN PERFORM immo_api_check('import.run', p);
    RETURN immo_api_wrap(immo_import_mapping_save(p ->> 'code', p ->> 'name', p ->> 'target_kind_code', p ->> 'format_code', p -> 'mapping', p -> 'options', immo_pj_int(p, 'owner_id'), immo_pj_int(p, 'id')), 'mapping');
END $$;
CREATE OR REPLACE FUNCTION immo_api_start_import(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
BEGIN PERFORM immo_api_check('import.run', p);
    RETURN immo_import_start(p ->> 'target_kind_code', p ->> 'format_code', immo_pj_int(p, 'mapping_id'), p ->> 'file_hash', immo_pj_int(p, 'owner_id'), immo_pj_int(p, 'building_id'), p -> 'options', immo_pj_text(p, 'filename'));
END $$;
CREATE OR REPLACE FUNCTION immo_api_import_scope(p jsonb) RETURNS jsonb LANGUAGE sql STABLE AS $$
    SELECT jsonb_build_object('owner_id', b.owner_id, 'building_id', b.building_id) FROM import_batches_immo b WHERE b.id = immo_pj_int(p, 'batch_id')
$$;
CREATE OR REPLACE FUNCTION immo_api_load_import_rows(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
BEGIN PERFORM immo_api_check('import.run', COALESCE(immo_api_import_scope(p), '{}'::jsonb)); RETURN immo_import_load(immo_pj_int(p, 'batch_id'), p -> 'rows'); END $$;
CREATE OR REPLACE FUNCTION immo_api_validate_import(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
BEGIN PERFORM immo_api_check('import.run', COALESCE(immo_api_import_scope(p), '{}'::jsonb)); RETURN immo_import_validate(immo_pj_int(p, 'batch_id')); END $$;
CREATE OR REPLACE FUNCTION immo_api_apply_import(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
BEGIN PERFORM immo_api_check('import.run', COALESCE(immo_api_import_scope(p), '{}'::jsonb)); RETURN immo_import_apply(immo_pj_int(p, 'batch_id'), immo_pj_bool(p, 'dry_run', true)); END $$;
CREATE OR REPLACE FUNCTION immo_api_rollback_import(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
BEGIN PERFORM immo_api_check('import.run', COALESCE(immo_api_import_scope(p), '{}'::jsonb)); RETURN immo_import_rollback(immo_pj_int(p, 'batch_id')); END $$;
CREATE OR REPLACE FUNCTION immo_api_get_import_batch(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
BEGIN PERFORM immo_api_check('import.run', COALESCE(immo_api_import_scope(p), '{}'::jsonb));
    RETURN immo_import_batch_get(immo_pj_int(p, 'batch_id'), immo_pj_text(p, 'status_code'), COALESCE(immo_pj_int(p, 'limit'), 200)); END $$;

-- Assistent
CREATE OR REPLACE FUNCTION immo_api_wizard_scope(p jsonb) RETURNS jsonb LANGUAGE sql STABLE AS $$
    SELECT jsonb_build_object('owner_id', x.owner_id, 'building_id', d.building_id) FROM setup_drafts_immo d JOIN setup_draft_details_immo x ON x.draft_id = d.id WHERE d.id = immo_pj_int(p, 'draft_id')
$$;
CREATE OR REPLACE FUNCTION immo_api_get_setup_templates(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
BEGIN PERFORM immo_api_check('wizard.use', p); RETURN immo_ok(jsonb_build_object('templates', immo_template_list(immo_pj_text(p, 'mode'), immo_pj_text(p, 'country')))); END $$;
CREATE OR REPLACE FUNCTION immo_api_start_wizard(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
BEGIN PERFORM immo_api_check('wizard.use', p);
    RETURN immo_wizard_start(COALESCE(immo_pj_text(p, 'mode'), 'create_building'), immo_pj_text(p, 'template_code'), immo_pj_int(p, 'owner_id'), immo_pj_int(p, 'building_id'), immo_pj_text(p, 'name'), immo_pj_date(p, 'effective_from'), immo_pj_text(p, 'change_type'));
END $$;
CREATE OR REPLACE FUNCTION immo_api_get_wizard(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
BEGIN PERFORM immo_api_check('wizard.use', COALESCE(immo_api_wizard_scope(p), '{}'::jsonb)); RETURN immo_wizard_get(immo_pj_int(p, 'draft_id')); END $$;
CREATE OR REPLACE FUNCTION immo_api_save_wizard_step(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
BEGIN PERFORM immo_api_check('wizard.use', COALESCE(immo_api_wizard_scope(p), '{}'::jsonb));
    RETURN immo_wizard_save(immo_pj_int(p, 'draft_id'), p ->> 'step', p -> 'payload', immo_pj_int(p, 'expected_revision')); END $$;
CREATE OR REPLACE FUNCTION immo_api_validate_wizard(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
BEGIN PERFORM immo_api_check('wizard.use', COALESCE(immo_api_wizard_scope(p), '{}'::jsonb)); RETURN immo_wizard_validate(immo_pj_int(p, 'draft_id')); END $$;
CREATE OR REPLACE FUNCTION immo_api_apply_wizard(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
BEGIN PERFORM immo_api_check('wizard.use', COALESCE(immo_api_wizard_scope(p), '{}'::jsonb)); RETURN immo_wizard_apply(immo_pj_int(p, 'draft_id'), immo_pj_bool(p, 'dry_run', false)); END $$;
CREATE OR REPLACE FUNCTION immo_api_save_setup_template(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE
    v_def  jsonb := p -> 'definition';
    v_mode text := COALESCE(immo_pj_text(p, 'mode'), 'create_building');
BEGIN
    PERFORM immo_api_check('templates.manage', p, true);
    IF v_def IS NULL AND immo_pj_int(p, 'draft_id') IS NOT NULL THEN
        SELECT COALESCE(d.payload -> 'template', '{}'::jsonb) || COALESCE(d.payload -> 'steps', '{}'::jsonb), x.mode_code INTO v_def, v_mode
          FROM setup_drafts_immo d JOIN setup_draft_details_immo x ON x.draft_id = d.id WHERE d.id = immo_pj_int(p, 'draft_id');
    END IF;
    RETURN immo_template_save(p ->> 'code', p ->> 'name', v_mode, v_def, immo_pj_text(p, 'description'), immo_pj_text(p, 'building_type_code'), COALESCE(immo_pj_text(p, 'country'), 'DE'), immo_pj_text(p, 'change_type_code'));
END $$;

-- Hinweise
CREATE OR REPLACE FUNCTION immo_api_get_legal_notices(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
BEGIN PERFORM immo_require_user();
    RETURN immo_ok(jsonb_build_object('notices', immo_notice_get(immo_pj_text(p, 'scope_code'), COALESCE(immo_pj_date(p, 'date'), CURRENT_DATE), COALESCE(immo_pj_text(p, 'language'), 'de'), COALESCE(immo_pj_text(p, 'country'), 'DE'))));
END $$;
CREATE OR REPLACE FUNCTION immo_api_acknowledge_legal_notice(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
BEGIN PERFORM immo_require_user(); RETURN immo_notice_acknowledge(immo_pj_int(p, 'notice_id'), immo_pj_int(p, 'owner_id'), immo_pj_text(p, 'note')); END $$;

-- Datenschutz und Aufbewahrung
CREATE OR REPLACE FUNCTION immo_api_create_erasure_request(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
BEGIN PERFORM immo_api_check('privacy.process', p, true);
    RETURN immo_ok(jsonb_build_object('request_id', immo_erasure_open(immo_pj_int(p, 'party_id'), COALESCE(immo_pj_text(p, 'type'), 'erasure'), p -> 'scope')));
END $$;
CREATE OR REPLACE FUNCTION immo_api_get_erasure_plan(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
BEGIN PERFORM immo_api_check('privacy.process', p, true); RETURN immo_api_wrap(immo_erasure_plan(immo_pj_int(p, 'request_id')), 'plan'); END $$;
CREATE OR REPLACE FUNCTION immo_api_execute_erasure(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
BEGIN PERFORM immo_api_check('privacy.process', p, true); RETURN immo_api_wrap(immo_erasure_execute(immo_pj_int(p, 'request_id'), immo_pj_bool(p, 'confirm')), 'result'); END $$;
CREATE OR REPLACE FUNCTION immo_api_export_person_data(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
BEGIN PERFORM immo_api_check('privacy.process', p, true); RETURN immo_api_wrap(immo_erasure_export(immo_pj_int(p, 'request_id')), 'export'); END $$;
CREATE OR REPLACE FUNCTION immo_api_get_retention_due(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
BEGIN PERFORM immo_api_check('privacy.process', p, true);
    RETURN immo_ok(jsonb_build_object('due', COALESCE((SELECT jsonb_agg(to_jsonb(d)) FROM immo_retention_due(COALESCE(immo_pj_date(p, 'as_of'), CURRENT_DATE)) d), '[]'::jsonb)));
END $$;
CREATE OR REPLACE FUNCTION immo_api_apply_retention(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
BEGIN PERFORM immo_api_check('privacy.process', p, true); RETURN immo_api_wrap(immo_retention_apply(immo_pj_int(p, 'rule_id'), immo_pj_bool(p, 'dry_run', true), immo_pj_bool(p, 'confirm')), 'result'); END $$;

-- Demodaten und Selbstprüfung
CREATE OR REPLACE FUNCTION immo_api_create_demo_data(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
BEGIN PERFORM immo_api_check('demo.manage', p, true); RETURN immo_demo_create(COALESCE(immo_pj_text(p, 'scenario'), 'standard')); END $$;
CREATE OR REPLACE FUNCTION immo_api_remove_demo_data(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
BEGIN PERFORM immo_api_check('demo.manage', p, true); RETURN immo_demo_remove(immo_pj_int(p, 'run_id'), immo_pj_bool(p, 'dry_run', true)); END $$;
CREATE OR REPLACE FUNCTION immo_api_get_platform_selfcheck(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
BEGIN PERFORM immo_api_check('settings.manage', p, true); RETURN immo_platform_selfcheck(); END $$;

-- Katalog der Aktionen (Quelle für die Seed-Zeilen von api_functions_immo)
CREATE OR REPLACE FUNCTION immo_platform_api_catalog() RETURNS TABLE (function_name text, name text, min_role_code text, writes boolean, sort integer) LANGUAGE sql IMMUTABLE AS $$
    SELECT v.f, v.n, v.r, v.w, 7000 + row_number() OVER (ORDER BY v.f)::integer FROM (VALUES
        ('immo_api_get_legal_params', 'getLegalParams', 'readonly', false), ('immo_api_get_legal_param', 'getLegalParam', 'readonly', false),
        ('immo_api_save_legal_param_override', 'saveLegalParamOverride', 'admin', true), ('immo_api_get_legal_review_due', 'getLegalReviewDue', 'admin', false),
        ('immo_api_get_immo_settings', 'getImmoSettings', 'admin', false), ('immo_api_save_immo_setting', 'saveImmoSetting', 'admin', true),
        ('immo_api_get_compliance_rules', 'getComplianceRules', 'readonly', false), ('immo_api_set_compliance_rule_disabled', 'setComplianceRuleDisabled', 'admin', true),
        ('immo_api_run_compliance', 'runCompliance', 'readonly', true), ('immo_api_get_compliance_status', 'getComplianceStatus', 'readonly', false),
        ('immo_api_confirm_compliance_finding', 'confirmComplianceFinding', 'manager', true),
        ('immo_api_get_roles', 'getRoles', 'admin', false), ('immo_api_save_role_permissions', 'saveRolePermissions', 'admin', true),
        ('immo_api_get_user_scopes', 'getUserScopes', 'admin', false), ('immo_api_save_user_scope', 'saveUserScope', 'admin', true),
        ('immo_api_delete_user_scope', 'deleteUserScope', 'admin', true), ('immo_api_get_my_permissions', 'getMyPermissions', 'readonly', false),
        ('immo_api_get_audit_log', 'getAuditLog', 'admin', false),
        ('immo_api_get_number_ranges', 'getNumberRanges', 'admin', false), ('immo_api_save_number_range', 'saveNumberRange', 'admin', true), ('immo_api_preview_number', 'previewNumber', 'admin', false),
        ('immo_api_get_import_kinds', 'getImportKinds', 'clerk', false), ('immo_api_get_import_mappings', 'getImportMappings', 'clerk', false), ('immo_api_save_import_mapping', 'saveImportMapping', 'clerk', true),
        ('immo_api_start_import', 'startImport', 'clerk', true), ('immo_api_load_import_rows', 'loadImportRows', 'clerk', true), ('immo_api_validate_import', 'validateImport', 'clerk', true),
        ('immo_api_apply_import', 'applyImport', 'clerk', true), ('immo_api_rollback_import', 'rollbackImport', 'clerk', true), ('immo_api_get_import_batch', 'getImportBatch', 'clerk', false),
        ('immo_api_get_setup_templates', 'getSetupTemplates', 'clerk', false), ('immo_api_start_wizard', 'startWizard', 'clerk', true), ('immo_api_get_wizard', 'getWizard', 'clerk', false),
        ('immo_api_save_wizard_step', 'saveWizardStep', 'clerk', true), ('immo_api_validate_wizard', 'validateWizard', 'clerk', true), ('immo_api_apply_wizard', 'applyWizard', 'clerk', true),
        ('immo_api_save_setup_template', 'saveSetupTemplate', 'manager', true),
        ('immo_api_get_legal_notices', 'getLegalNotices', 'readonly', false), ('immo_api_acknowledge_legal_notice', 'acknowledgeLegalNotice', 'readonly', true),
        ('immo_api_create_erasure_request', 'createErasureRequest', 'admin', true), ('immo_api_get_erasure_plan', 'getErasurePlan', 'admin', false),
        ('immo_api_execute_erasure', 'executeErasure', 'admin', true), ('immo_api_export_person_data', 'exportPersonData', 'admin', false),
        ('immo_api_get_retention_due', 'getRetentionDue', 'admin', false), ('immo_api_apply_retention', 'applyRetention', 'admin', true),
        ('immo_api_create_demo_data', 'createDemoData', 'admin', true), ('immo_api_remove_demo_data', 'removeDemoData', 'admin', true),
        ('immo_api_get_platform_selfcheck', 'getPlatformSelfcheck', 'admin', false)
    ) v(f, n, r, w)
$$;

-- L  Rechtliche Hinweise, Demodaten, Selbstprüfung --------------------------------------------------------------------

CREATE OR REPLACE FUNCTION immo_notice_get(p_scope text DEFAULT NULL, p_date date DEFAULT CURRENT_DATE, p_language text DEFAULT 'de', p_country text DEFAULT 'DE') RETURNS jsonb LANGUAGE sql STABLE AS $$
    SELECT COALESCE(jsonb_agg(jsonb_build_object('id', n.id, 'code', n.code, 'version', n.version, 'scope_code', n.scope_code, 'letter_type_code', n.letter_type_code,
               'title', n.title, 'body_text', n.body_text, 'requires_acknowledgement', n.requires_acknowledgement, 'status_code', n.status_code, 'verified_on', n.verified_on,
               'acknowledged', EXISTS (SELECT 1 FROM notice_acknowledgements_immo a WHERE a.notice_id = n.id AND a.employee_id IS NOT DISTINCT FROM immo_current_employee()))
               ORDER BY n.scope_code, n.code), '[]'::jsonb)
      FROM (SELECT DISTINCT ON (x.code) x.* FROM legal_notices_immo x
             WHERE x.active AND (p_scope IS NULL OR x.scope_code = p_scope) AND x.language = COALESCE(p_language, 'de') AND (x.country IS NULL OR x.country = COALESCE(p_country, 'DE'))
               AND x.valid_from <= COALESCE(p_date, CURRENT_DATE) AND (x.valid_to IS NULL OR x.valid_to >= COALESCE(p_date, CURRENT_DATE))
             ORDER BY x.code, x.version DESC) n
$$;

CREATE OR REPLACE FUNCTION immo_notice_acknowledge(p_notice_id integer, p_owner integer DEFAULT NULL, p_note text DEFAULT NULL) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE
    v_emp integer := immo_require_user();
    v_id  bigint;
BEGIN
    IF NOT EXISTS (SELECT 1 FROM legal_notices_immo n WHERE n.id = p_notice_id AND n.active) THEN PERFORM immo_raise('not_found', 'Hinweis nicht gefunden', jsonb_build_object('notice_id', p_notice_id)); END IF;
    SELECT a.id INTO v_id FROM notice_acknowledgements_immo a WHERE a.notice_id = p_notice_id AND a.employee_id = v_emp AND a.owner_id IS NOT DISTINCT FROM p_owner LIMIT 1;
    IF v_id IS NOT NULL THEN RETURN immo_ok(jsonb_build_object('id', v_id, 'existing', true)); END IF;
    INSERT INTO notice_acknowledgements_immo (notice_id, employee_id, owner_id, note) VALUES (p_notice_id, v_emp, p_owner, p_note) RETURNING id INTO v_id;
    RETURN immo_ok(jsonb_build_object('id', v_id, 'existing', false));
END
$$;

-- Demodaten ------------------------------------------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION immo_demo_create(p_scenario text DEFAULT 'standard') RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE
    v_run   integer;
    v_op    integer; v_tp integer; v_owner integer; v_bld integer; v_u1 integer; v_u2 integer;
    v_from  date := make_date(EXTRACT(year FROM CURRENT_DATE)::integer - 3, 1, 1);
    v_tag   text;
BEGIN
    IF NOT COALESCE(immo_setting_bool('demo_allowed'), false) THEN PERFORM immo_raise('demo_not_allowed', 'Demodaten sind in den Einstellungen nicht erlaubt'); END IF;
    INSERT INTO demo_runs_immo (scenario_code) VALUES (COALESCE(p_scenario, 'standard')) RETURNING id INTO v_run;
    v_tag := 'DEMO-' || v_run;
    INSERT INTO parties_immo (party_type_code, is_demo, note) VALUES ('company', true, v_tag) RETURNING id INTO v_op;
    INSERT INTO party_names_immo (party_id, name_kind_code, name, valid_from) VALUES (v_op, 'legal', 'Beispiel Hausverwaltung Demo ' || v_run, v_from);
    INSERT INTO parties_immo (party_type_code, is_demo, note) VALUES ('natural_person', true, v_tag) RETURNING id INTO v_tp;
    INSERT INTO party_names_immo (party_id, name_kind_code, name, last_name, first_name, valid_from) VALUES (v_tp, 'legal', 'Erika Mustermann', 'Mustermann', 'Erika', v_from);
    INSERT INTO owners_immo (party_id, short_name, is_demo, valid_from, note) VALUES (v_op, 'Demo-Eigentümer ' || v_run, true, v_from, v_tag) RETURNING id INTO v_owner;
    INSERT INTO buildings_immo (code, name, building_type_code, street, zipcode, city, is_demo, valid_from, note)
    VALUES (v_tag, 'Demohaus Beispielstraße 1', 'apartment_building', 'Beispielstraße 1', '00000', 'Beispielstadt', true, v_from, v_tag) RETURNING id INTO v_bld;
    INSERT INTO ownerships_immo (building_id, holder_owner_id, valid_from, note) VALUES (v_bld, v_owner, v_from, v_tag);
    INSERT INTO units_immo (building_id, unit_no, name, unit_type_code, is_demo, valid_from, note) VALUES (v_bld, '1', 'Demo-Wohnung 1', 'apartment', true, v_from, v_tag) RETURNING id INTO v_u1;
    INSERT INTO units_immo (building_id, unit_no, name, unit_type_code, is_demo, valid_from, note) VALUES (v_bld, '2', 'Demo-Wohnung 2', 'apartment', true, v_from, v_tag) RETURNING id INTO v_u2;
    IF EXISTS (SELECT 1 FROM metric_types_immo WHERE code = 'living_area') THEN
        INSERT INTO unit_metrics_immo (metric_type_code, unit_id, value, measure_unit_code, source_code, source_ref, valid_from)
        SELECT 'living_area', u, a, (SELECT measure_unit_code FROM metric_types_immo WHERE code = 'living_area'), 'manual', v_tag, v_from FROM (VALUES (v_u1, 54.5), (v_u2, 71)) x(u, a);
    END IF;
    UPDATE demo_runs_immo SET owner_id = v_owner, counts = jsonb_build_object('parties', 2, 'owners', 1, 'buildings', 1, 'units', 2) WHERE id = v_run;
    PERFORM immo_audit_event('demo_create', 'demo_run', v_run, NULL, jsonb_build_object('table', 'demo_runs_immo'));
    RETURN immo_ok(jsonb_build_object('run_id', v_run, 'owner_id', v_owner, 'building_id', v_bld, 'counts', jsonb_build_object('parties', 2, 'owners', 1, 'buildings', 1, 'units', 2)));
END
$$;

-- Planung des Entfernens: sammelt Zeilen (Kinder vor Eltern); Zeilen echter Daten, die auf Demodaten zeigen, werden als Hindernis gemeldet
CREATE OR REPLACE FUNCTION immo_demo_collect(p_table text, p_ctids tid[], p_depth integer) RETURNS void LANGUAGE plpgsql AS $$
DECLARE
    f      record;
    v_ids  tid[];
    v_new  tid[];
    v_bad  bigint;
    v_dem  boolean;
BEGIN
    IF p_depth > 25 THEN RETURN; END IF;
    SELECT COALESCE(array_agg(c), ARRAY[]::tid[]) INTO v_new FROM unnest(p_ctids) c WHERE NOT EXISTS (SELECT 1 FROM immo_demo_visited v WHERE v.tbl = p_table AND v.ctid_ = c);
    IF cardinality(v_new) = 0 THEN RETURN; END IF;
    INSERT INTO immo_demo_visited (tbl, ctid_) SELECT p_table, c FROM unnest(v_new) c;
    FOR f IN
        SELECT c.conrelid::regclass::text AS child, ca.attname AS ccol, pa.attname AS pcol
          FROM pg_constraint c
          JOIN pg_attribute ca ON ca.attrelid = c.conrelid AND ca.attnum = c.conkey[1]
          JOIN pg_attribute pa ON pa.attrelid = c.confrelid AND pa.attnum = c.confkey[1]
         WHERE c.contype = 'f' AND c.confrelid = p_table::regclass AND cardinality(c.conkey) = 1 AND c.confdeltype IN ('a', 'r', 'c')
           AND c.conrelid::regclass::text ~ '^[a-z0-9_]+$'
    LOOP
        v_dem := EXISTS (SELECT 1 FROM information_schema.columns WHERE table_name = f.child AND column_name = 'is_demo' AND table_schema = current_schema());
        IF v_dem THEN
            EXECUTE format('SELECT count(*) FROM %I c WHERE c.%I IN (SELECT p.%I FROM %I p WHERE p.ctid = ANY($1)) AND NOT COALESCE(c.is_demo, false)', f.child, f.ccol, f.pcol, p_table) INTO v_bad USING v_new;
            IF v_bad > 0 THEN
                INSERT INTO immo_demo_plan (tbl, ctid_, blocker, reason) VALUES (f.child, NULL, true, v_bad || ' echte Datensätze hängen an Demodaten');
            END IF;
            EXECUTE format('SELECT array_agg(c.ctid) FROM %I c WHERE c.%I IN (SELECT p.%I FROM %I p WHERE p.ctid = ANY($1)) AND COALESCE(c.is_demo, false)', f.child, f.ccol, f.pcol, p_table) INTO v_ids USING v_new;
        ELSE
            EXECUTE format('SELECT array_agg(c.ctid) FROM %I c WHERE c.%I IN (SELECT p.%I FROM %I p WHERE p.ctid = ANY($1))', f.child, f.ccol, f.pcol, p_table) INTO v_ids USING v_new;
        END IF;
        IF v_ids IS NOT NULL THEN PERFORM immo_demo_collect(f.child, v_ids, p_depth + 1); END IF;
    END LOOP;
    INSERT INTO immo_demo_plan (tbl, ctid_, blocker) SELECT p_table, c, false FROM unnest(v_new) c;
END
$$;

CREATE OR REPLACE FUNCTION immo_demo_remove(p_run_id integer DEFAULT NULL, p_dry_run boolean DEFAULT true) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE
    t       record;
    v_ids   tid[];
    v_block jsonb;
    v_cnt   jsonb;
    r       record;
    v_dry   boolean := COALESCE(p_dry_run, true);
    v_n     integer := 0;
BEGIN
    CREATE TEMP TABLE IF NOT EXISTS immo_demo_visited (tbl text, ctid_ tid) ON COMMIT DROP;
    CREATE TEMP TABLE IF NOT EXISTS immo_demo_plan (seq serial, tbl text, ctid_ tid, blocker boolean, reason text) ON COMMIT DROP;
    TRUNCATE immo_demo_visited, immo_demo_plan;
    FOR t IN SELECT c.table_name FROM information_schema.columns c JOIN information_schema.tables tb ON tb.table_name = c.table_name AND tb.table_schema = c.table_schema AND tb.table_type = 'BASE TABLE'
              WHERE c.column_name = 'is_demo' AND c.table_schema = current_schema() AND c.table_name LIKE '%\_immo' ORDER BY c.table_name LOOP
        EXECUTE format('SELECT array_agg(ctid) FROM %I WHERE COALESCE(is_demo, false)', t.table_name) INTO v_ids;
        IF v_ids IS NOT NULL THEN PERFORM immo_demo_collect(t.table_name, v_ids, 0); END IF;
    END LOOP;
    SELECT COALESCE(jsonb_agg(DISTINCT jsonb_build_object('table', tbl, 'reason', reason)), '[]'::jsonb) INTO v_block FROM immo_demo_plan WHERE blocker;
    SELECT COALESCE(jsonb_object_agg(tbl, n), '{}'::jsonb) INTO v_cnt FROM (SELECT tbl, count(*) n FROM immo_demo_plan WHERE NOT blocker GROUP BY tbl) x;
    IF jsonb_array_length(v_block) > 0 THEN
        RETURN jsonb_build_object('ok', false, 'code', 'IMMO_DEMO_BLOCKED', 'blockers', v_block, 'counts', v_cnt);
    END IF;
    IF NOT v_dry THEN
        FOR r IN SELECT tbl, ctid_ FROM immo_demo_plan WHERE NOT blocker ORDER BY seq LOOP
            EXECUTE format('DELETE FROM %I WHERE ctid = $1', r.tbl) USING r.ctid_;
            v_n := v_n + 1;
        END LOOP;
        UPDATE demo_runs_immo SET removed_at = now(), removed_by = immo_current_employee(), remove_result = v_cnt WHERE removed_at IS NULL AND (p_run_id IS NULL OR id = p_run_id);
        PERFORM immo_audit_event('demo_remove', 'demo_run', COALESCE(p_run_id, 0), NULL, jsonb_build_object('table', 'demo_runs_immo', 'deleted', v_n));
    END IF;
    RETURN immo_ok(jsonb_build_object('dry_run', v_dry, 'counts', v_cnt, 'deleted', CASE WHEN v_dry THEN 0 ELSE v_n END));
END
$$;

-- Selbstprüfung -----------------------------------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION immo_platform_selfcheck() RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
DECLARE
    v_c   jsonb := '[]'::jsonb;
    v_x   jsonb;
    v_n   integer;
    r     record;
BEGIN
    -- Einstellungen ohne Wert
    v_x := immo_settings_missing();
    v_c := v_c || jsonb_build_object('check', 'settings', 'ok', jsonb_array_length(COALESCE(v_x, '[]'::jsonb)) = 0, 'details', v_x);
    -- Prüfregeln ohne Funktion
    SELECT COALESCE(jsonb_agg(jsonb_build_object('code', m.code, 'rule_function', m.rule_function)), '[]'::jsonb) INTO v_x FROM immo_rules_missing_functions() m;
    v_c := v_c || jsonb_build_object('check', 'rule_functions', 'ok', jsonb_array_length(COALESCE(v_x, '[]'::jsonb)) = 0, 'details', v_x);
    -- freigegebene API-Funktionen ohne Datenbankfunktion
    SELECT COALESCE(jsonb_agg(a.function_name), '[]'::jsonb) INTO v_x FROM api_functions_immo a WHERE a.active AND to_regprocedure(a.function_name || '(jsonb)') IS NULL;
    v_c := v_c || jsonb_build_object('check', 'api_functions', 'ok', jsonb_array_length(v_x) = 0, 'details', v_x);
    -- Rechte: ohne Administrator ist das Modul offen (Notzugang)
    v_c := v_c || jsonb_build_object('check', 'rights', 'ok', true, 'details', jsonb_build_object('open', immo_rights_open(), 'global_admin', immo_has_global_admin()));
    -- Rechtsparameter zur Prüfung fällig
    v_x := immo_legal_review_due(CURRENT_DATE);
    v_c := v_c || jsonb_build_object('check', 'legal_review', 'ok', jsonb_array_length(v_x) = 0, 'details', v_x);
    -- Sequenzen hinter dem größten Wert (stille Dubletten nach Massenladen)
    v_x := '[]'::jsonb;
    FOR r IN SELECT c.relname AS tbl, a.attname AS col, pg_get_serial_sequence(quote_ident(c.relname), a.attname) AS seq
               FROM pg_class c JOIN pg_namespace n ON n.oid = c.relnamespace AND n.nspname = current_schema()
               JOIN pg_attribute a ON a.attrelid = c.oid AND a.attnum > 0 AND NOT a.attisdropped
              WHERE c.relkind = 'r' AND c.relname LIKE '%\_immo' AND pg_get_serial_sequence(quote_ident(c.relname), a.attname) IS NOT NULL LOOP
        EXECUTE format('SELECT COALESCE(max(%I), 0) FROM %I', r.col, r.tbl) INTO v_n;
        IF v_n > 0 AND v_n > (SELECT CASE WHEN s.last_value IS NULL THEN 0 ELSE s.last_value END FROM pg_sequences s WHERE s.schemaname || '.' || s.sequencename = r.seq OR s.sequencename = split_part(r.seq, '.', 2) LIMIT 1) THEN
            v_x := v_x || jsonb_build_object('table', r.tbl, 'max_id', v_n);
        END IF;
    END LOOP;
    v_c := v_c || jsonb_build_object('check', 'sequences', 'ok', jsonb_array_length(v_x) = 0, 'details', v_x);
    -- Protokoll-Trigger
    SELECT count(*) INTO v_n FROM pg_trigger WHERE tgname LIKE 'trg\_%\_audit' AND NOT tgisinternal;
    v_c := v_c || jsonb_build_object('check', 'audit_triggers', 'ok', v_n > 0, 'details', jsonb_build_object('count', v_n));
    RETURN immo_ok(jsonb_build_object('ok_all', NOT EXISTS (SELECT 1 FROM jsonb_array_elements(v_c) e WHERE NOT (e ->> 'ok')::boolean), 'checks', v_c));
END
$$;

-- Protokoll-Trigger an alle aktiv geführten Tabellen hängen (wiederholbar)
SELECT immo_attach_audit_all();

-- Kommentare (Deutsch) ------------------------------------------------------------------------------------------------
COMMENT ON FUNCTION immo_anonymize_party(p_party_id integer, p_request_id integer) IS 'Anonymisiert eine Person (Namen, Anschriften, Kontakte), lässt Beträge, Belege und Nummern unverändert und protokolliert den Vorgang';
COMMENT ON FUNCTION immo_api_acknowledge_legal_notice(p jsonb) IS 'API-Aktion (jsonb nach jsonb, über immo_api): Bestätigt einen Hinweistext; prüft zuerst das Recht';
COMMENT ON FUNCTION immo_api_apply_import(p jsonb) IS 'API-Aktion (jsonb nach jsonb, über immo_api): Übernimmt einen Importlauf (Vorschau oder Ausführung); prüft zuerst das Recht';
COMMENT ON FUNCTION immo_api_apply_retention(p jsonb) IS 'API-Aktion (jsonb nach jsonb, über immo_api): Wendet eine Aufbewahrungsregel an; prüft zuerst das Recht';
COMMENT ON FUNCTION immo_api_apply_wizard(p jsonb) IS 'API-Aktion (jsonb nach jsonb, über immo_api): Übernimmt einen Assistentenentwurf; prüft zuerst das Recht';
COMMENT ON FUNCTION immo_api_check(p_action text, p_payload jsonb, p_global boolean) IS 'Prüft Recht und Geltungsbereich für eine API-Aktion (global oder mit Objektbezug aus der Nutzlast)';
COMMENT ON FUNCTION immo_api_confirm_compliance_finding(p jsonb) IS 'API-Aktion (jsonb nach jsonb, über immo_api): Bestätigt eine Abweichung eines Befunds; prüft zuerst das Recht';
COMMENT ON FUNCTION immo_api_create_demo_data(p jsonb) IS 'API-Aktion (jsonb nach jsonb, über immo_api): Legt Beispieldaten an; prüft zuerst das Recht';
COMMENT ON FUNCTION immo_api_create_erasure_request(p jsonb) IS 'API-Aktion (jsonb nach jsonb, über immo_api): Legt eine Betroffenenanfrage an; prüft zuerst das Recht';
COMMENT ON FUNCTION immo_api_delete_user_scope(p jsonb) IS 'API-Aktion (jsonb nach jsonb, über immo_api): Entfernt eine Benutzerzuordnung; prüft zuerst das Recht';
COMMENT ON FUNCTION immo_api_execute_erasure(p jsonb) IS 'API-Aktion (jsonb nach jsonb, über immo_api): Führt eine Betroffenenanfrage aus; prüft zuerst das Recht';
COMMENT ON FUNCTION immo_api_export_person_data(p jsonb) IS 'API-Aktion (jsonb nach jsonb, über immo_api): Liefert den Auskunftsexport einer Person; prüft zuerst das Recht';
COMMENT ON FUNCTION immo_api_get_audit_log(p jsonb) IS 'API-Aktion (jsonb nach jsonb, über immo_api): Liest das Änderungsprotokoll; prüft zuerst das Recht';
COMMENT ON FUNCTION immo_api_get_compliance_rules(p jsonb) IS 'API-Aktion (jsonb nach jsonb, über immo_api): Listet die Prüfregeln; prüft zuerst das Recht';
COMMENT ON FUNCTION immo_api_get_compliance_status(p jsonb) IS 'API-Aktion (jsonb nach jsonb, über immo_api): Liefert den Prüfstand eines Vorgangs; prüft zuerst das Recht';
COMMENT ON FUNCTION immo_api_get_erasure_plan(p jsonb) IS 'API-Aktion (jsonb nach jsonb, über immo_api): Liefert den Plan einer Löschanfrage; prüft zuerst das Recht';
COMMENT ON FUNCTION immo_api_get_immo_settings(p jsonb) IS 'API-Aktion (jsonb nach jsonb, über immo_api): Listet die Einstellungen; prüft zuerst das Recht';
COMMENT ON FUNCTION immo_api_get_import_batch(p jsonb) IS 'API-Aktion (jsonb nach jsonb, über immo_api): Liefert einen Importlauf mit Zeilen; prüft zuerst das Recht';
COMMENT ON FUNCTION immo_api_get_import_kinds(p jsonb) IS 'API-Aktion (jsonb nach jsonb, über immo_api): Listet die Zielarten des Imports; prüft zuerst das Recht';
COMMENT ON FUNCTION immo_api_get_import_mappings(p jsonb) IS 'API-Aktion (jsonb nach jsonb, über immo_api): Listet Spaltenzuordnungen; prüft zuerst das Recht';
COMMENT ON FUNCTION immo_api_get_legal_notices(p jsonb) IS 'API-Aktion (jsonb nach jsonb, über immo_api): Liefert die gültigen Hinweistexte; prüft zuerst das Recht';
COMMENT ON FUNCTION immo_api_get_legal_params(p jsonb) IS 'API-Aktion (jsonb nach jsonb, über immo_api): Listet Rechtsparameter; prüft zuerst das Recht';
COMMENT ON FUNCTION immo_api_get_legal_param(p jsonb) IS 'API-Aktion (jsonb nach jsonb, über immo_api): Liefert einen Rechtsparameter zum Stichtag; prüft zuerst das Recht';
COMMENT ON FUNCTION immo_api_get_legal_review_due(p jsonb) IS 'API-Aktion (jsonb nach jsonb, über immo_api): Listet fällige Prüfungen von Rechtsparametern; prüft zuerst das Recht';
COMMENT ON FUNCTION immo_api_get_my_permissions(p jsonb) IS 'API-Aktion (jsonb nach jsonb, über immo_api): Liefert die Rechte des Benutzers; prüft zuerst das Recht';
COMMENT ON FUNCTION immo_api_get_number_ranges(p jsonb) IS 'API-Aktion (jsonb nach jsonb, über immo_api): Listet Nummernkreise; prüft zuerst das Recht';
COMMENT ON FUNCTION immo_api_get_platform_selfcheck(p jsonb) IS 'API-Aktion (jsonb nach jsonb, über immo_api): Liefert die Selbstprüfung der Plattform; prüft zuerst das Recht';
COMMENT ON FUNCTION immo_api_get_retention_due(p jsonb) IS 'API-Aktion (jsonb nach jsonb, über immo_api): Listet abgelaufene Aufbewahrungsfristen; prüft zuerst das Recht';
COMMENT ON FUNCTION immo_api_get_roles(p jsonb) IS 'API-Aktion (jsonb nach jsonb, über immo_api): Listet Rollen und Rechte; prüft zuerst das Recht';
COMMENT ON FUNCTION immo_api_get_setup_templates(p jsonb) IS 'API-Aktion (jsonb nach jsonb, über immo_api): Listet Assistentenvorlagen; prüft zuerst das Recht';
COMMENT ON FUNCTION immo_api_get_user_scopes(p jsonb) IS 'API-Aktion (jsonb nach jsonb, über immo_api): Listet Benutzerzuordnungen; prüft zuerst das Recht';
COMMENT ON FUNCTION immo_api_get_wizard(p jsonb) IS 'API-Aktion (jsonb nach jsonb, über immo_api): Liefert einen Assistentenentwurf; prüft zuerst das Recht';
COMMENT ON FUNCTION immo_api_import_scope(p jsonb) IS 'Liefert Eigentümer und Haus eines Importlaufs für die Rechteprüfung';
COMMENT ON FUNCTION immo_api_load_import_rows(p jsonb) IS 'API-Aktion (jsonb nach jsonb, über immo_api): Lädt Zeilen in einen Importlauf; prüft zuerst das Recht';
COMMENT ON FUNCTION immo_api_preview_number(p jsonb) IS 'API-Aktion (jsonb nach jsonb, über immo_api): Zeigt die nächste Nummer ohne Vergabe; prüft zuerst das Recht';
COMMENT ON FUNCTION immo_api_remove_demo_data(p jsonb) IS 'API-Aktion (jsonb nach jsonb, über immo_api): Entfernt Beispieldaten; prüft zuerst das Recht';
COMMENT ON FUNCTION immo_api_rollback_import(p jsonb) IS 'API-Aktion (jsonb nach jsonb, über immo_api): Nimmt einen Importlauf zurück; prüft zuerst das Recht';
COMMENT ON FUNCTION immo_api_run_compliance(p jsonb) IS 'API-Aktion (jsonb nach jsonb, über immo_api): Führt die Rechtsprüfung eines Vorgangs aus; prüft zuerst das Recht';
COMMENT ON FUNCTION immo_api_save_immo_setting(p jsonb) IS 'API-Aktion (jsonb nach jsonb, über immo_api): Speichert eine Einstellung; prüft zuerst das Recht';
COMMENT ON FUNCTION immo_api_save_import_mapping(p jsonb) IS 'API-Aktion (jsonb nach jsonb, über immo_api): Speichert eine Spaltenzuordnung; prüft zuerst das Recht';
COMMENT ON FUNCTION immo_api_save_legal_param_override(p jsonb) IS 'API-Aktion (jsonb nach jsonb, über immo_api): Legt eine Abweichung eines Rechtsparameters an; prüft zuerst das Recht';
COMMENT ON FUNCTION immo_api_save_number_range(p jsonb) IS 'API-Aktion (jsonb nach jsonb, über immo_api): Speichert einen Nummernkreis; prüft zuerst das Recht';
COMMENT ON FUNCTION immo_api_save_role_permissions(p jsonb) IS 'API-Aktion (jsonb nach jsonb, über immo_api): Speichert die Rechte einer Rolle; prüft zuerst das Recht';
COMMENT ON FUNCTION immo_api_save_setup_template(p jsonb) IS 'API-Aktion (jsonb nach jsonb, über immo_api): Speichert eine Vorlage; prüft zuerst das Recht';
COMMENT ON FUNCTION immo_api_save_user_scope(p jsonb) IS 'API-Aktion (jsonb nach jsonb, über immo_api): Speichert eine Benutzerzuordnung; prüft zuerst das Recht';
COMMENT ON FUNCTION immo_api_save_wizard_step(p jsonb) IS 'API-Aktion (jsonb nach jsonb, über immo_api): Speichert einen Schritt des Entwurfs; prüft zuerst das Recht';
COMMENT ON FUNCTION immo_api_set_compliance_rule_disabled(p jsonb) IS 'API-Aktion (jsonb nach jsonb, über immo_api): Schaltet eine Prüfregel ab oder an; prüft zuerst das Recht';
COMMENT ON FUNCTION immo_api_start_import(p jsonb) IS 'API-Aktion (jsonb nach jsonb, über immo_api): Startet einen Importlauf; prüft zuerst das Recht';
COMMENT ON FUNCTION immo_api_start_wizard(p jsonb) IS 'API-Aktion (jsonb nach jsonb, über immo_api): Startet einen Assistentenentwurf; prüft zuerst das Recht';
COMMENT ON FUNCTION immo_api_validate_import(p jsonb) IS 'API-Aktion (jsonb nach jsonb, über immo_api): Prüft einen Importlauf; prüft zuerst das Recht';
COMMENT ON FUNCTION immo_api_validate_wizard(p jsonb) IS 'API-Aktion (jsonb nach jsonb, über immo_api): Prüft einen Assistentenentwurf; prüft zuerst das Recht';
COMMENT ON FUNCTION immo_api_wizard_scope(p jsonb) IS 'Liefert Eigentümer und Haus eines Assistentenentwurfs für die Rechteprüfung';
COMMENT ON FUNCTION immo_api_wrap(p_value jsonb, p_key text) IS 'Vereinheitlicht Rückgaben: Objekte mit ok bleiben, alles andere wird unter einem Schlüssel verpackt';
COMMENT ON FUNCTION immo_attach_audit_all() IS 'Hängt den Protokoll-Trigger an alle konfigurierten Tabellen';
COMMENT ON FUNCTION immo_attach_audit(p_table text) IS 'Hängt den Protokoll-Trigger an eine Tabelle, soweit die Protokollkonfiguration es vorsieht';
COMMENT ON FUNCTION immo_audit_event(p_action text, p_entity_type text, p_id bigint, p_reason text, p_details jsonb) IS 'Schreibt ein fachliches Ereignis (Aktion, Objekt, Grund) ins Änderungsprotokoll';
COMMENT ON FUNCTION immo_audit_list(p_entity_type text, p_record_id bigint, p_employee integer, p_from timestamp with time zone, p_to timestamp with time zone, p_limit integer, p_table text) IS 'Liest das Änderungsprotokoll gefiltert nach Objekt, Datensatz, Benutzer und Zeitraum';
COMMENT ON FUNCTION immo_audit_mask(p_table text, p_data jsonb) IS 'Maskiert personenbezogene Felder in Protokolldaten';
COMMENT ON FUNCTION immo_audit_purge(p_before date, p_dry_run boolean) IS 'Löscht Protokolleinträge vor einem Stichtag, nur wenn keine Aufbewahrungsfrist entgegensteht (zuerst als Vorschau)';
COMMENT ON FUNCTION immo_audit_readonly() IS 'Trigger: das Änderungsprotokoll ist nur anfügbar und nicht änderbar';
COMMENT ON FUNCTION immo_audit() IS 'Trigger: schreibt Änderungen mit alten und neuen Werten ins Änderungsprotokoll, personenbezogene Felder maskiert';
COMMENT ON FUNCTION immo_audit(p_action text, p_entity_type text, p_entity_id bigint, p_details jsonb) IS 'Trigger: schreibt Änderungen mit alten und neuen Werten ins Änderungsprotokoll, personenbezogene Felder maskiert';
COMMENT ON FUNCTION immo_blank(p_text text) IS 'Wahr, wenn der Text leer ist oder nur aus Leerzeichen besteht';
COMMENT ON FUNCTION immo_compliance_confirm(p_finding_id bigint, p_employee integer, p_reason text) IS 'Bestätigt eine Abweichung eines Befunds mit Pflichtbegründung und hält Benutzer und Zeitpunkt fest';
COMMENT ON FUNCTION immo_compliance_confirm(p_finding_id bigint, p_reason text) IS 'Bestätigt eine Abweichung eines Befunds mit Pflichtbegründung und hält Benutzer und Zeitpunkt fest';
COMMENT ON FUNCTION immo_compliance_counts(p_entity_type text, p_entity_id bigint) IS 'Zählt offene, bestätigte und sperrende Befunde eines Vorgangs';
COMMENT ON FUNCTION immo_compliance_document_notes(p_entity_type text, p_entity_id bigint) IS 'Liefert die bestätigten Abweichungen eines Vorgangs als Hinweistexte für Belege';
COMMENT ON FUNCTION immo_compliance_findings_json(p_entity_type text, p_entity_id bigint, p_statuses text[]) IS 'Liefert die Befunde eines Vorgangs als JSON, optional nach Status gefiltert';
COMMENT ON FUNCTION immo_compliance_gate(p_entity_type text, p_entity_id bigint) IS 'Prüft, ob ein Vorgang finalisiert werden darf: frischer Lauf, keine offenen sperrenden Befunde';
COMMENT ON FUNCTION immo_compliance_rule_list(p_area text, p_entity_type text) IS 'Listet die Prüfregeln mit Bereich, Schwere, Rechtsgrundlage und Vorhandensein der Regelfunktion';
COMMENT ON FUNCTION immo_compliance_rule_set_disabled(p_rule_id integer, p_disabled boolean, p_reason text) IS 'Schaltet eine abschaltbare Prüfregel für den Mandanten ab oder an (mit Begründung, protokolliert)';
COMMENT ON FUNCTION immo_compliance_run(p_entity_type text, p_entity_id bigint, p_trigger text, p_context jsonb) IS 'Führt alle Regeln für einen Vorgang aus; Befunde werden über einen Fingerabdruck dublettenfrei fortgeschrieben';
COMMENT ON FUNCTION immo_compliance_status(p_entity_type text, p_entity_id bigint) IS 'Liefert den Prüfstand eines Vorgangs: letzter Lauf, Befunde nach Schwere und Torzustand';
COMMENT ON FUNCTION immo_current_employee() IS 'Liefert die Benutzerkennung der Sitzung (oserp.employee_id) oder NULL';
COMMENT ON FUNCTION immo_demo_collect(p_table text, p_ctids tid[], p_depth integer) IS 'Hilfsfunktion: sammelt Demodatensätze samt abhängiger Zeilen für das Entfernen und meldet Hindernisse';
COMMENT ON FUNCTION immo_demo_create(p_scenario text) IS 'Legt Beispieldaten (Eigentümer, Haus, Einheiten, Kennzahlen) an, alle mit is_demo markiert';
COMMENT ON FUNCTION immo_demo_remove(p_run_id integer, p_dry_run boolean) IS 'Entfernt alle Beispieldaten samt abhängiger Zeilen; echte Daten, die daran hängen, verhindern das Entfernen (Vorschau zuerst)';
COMMENT ON FUNCTION immo_entity_exists(p_entity_type text, p_entity_id bigint) IS 'Prüft, ob ein Vorgang der angegebenen Objektart existiert';
COMMENT ON FUNCTION immo_erasure_execute(p_request_id integer, p_confirm boolean) IS 'Führt eine Betroffenenanfrage aus: anonymisiert statt zu löschen, mit Bestätigung und Protokoll';
COMMENT ON FUNCTION immo_erasure_export(p_request_id integer) IS 'Erzeugt den Auskunftsexport aller zu einer Person gespeicherten Daten';
COMMENT ON FUNCTION immo_erasure_open(p_party_id integer, p_type text, p_scope jsonb) IS 'Legt eine Betroffenenanfrage (Auskunft, Löschung) mit Frist an';
COMMENT ON FUNCTION immo_erasure_plan(p_request_id integer) IS 'Zeigt, was bei einer Löschanfrage gelöscht, anonymisiert oder gesperrt wird und warum';
COMMENT ON FUNCTION immo_guard_last_admin() IS 'Trigger: verhindert, dass der letzte uneingeschränkte Administrator entfernt wird';
COMMENT ON FUNCTION immo_has_global_admin() IS 'Wahr, wenn es mindestens einen uneingeschränkten Administrator gibt';
COMMENT ON FUNCTION immo_import_apply_buildings(p_batch_id integer, p_dry_run boolean) IS 'Übernahme der Zielart Häuser (Vorschau oder Anlegen samt Eigentumszuordnung)';
COMMENT ON FUNCTION immo_import_apply_parties(p_batch_id integer, p_dry_run boolean) IS 'Übernahme der Zielart Personen (Person mit Namen, Anschrift und Kontakten)';
COMMENT ON FUNCTION immo_import_apply_units(p_batch_id integer, p_dry_run boolean) IS 'Übernahme der Zielart Einheiten (Einheit und Flächenkennzahlen)';
COMMENT ON FUNCTION immo_import_apply(p_batch_id integer, p_dry_run boolean) IS 'Übernimmt einen geprüften Importlauf (Vorschau oder Ausführung), ruft die Übernahmefunktion der Zielart auf';
COMMENT ON FUNCTION immo_import_batch_get(p_batch_id integer, p_status text, p_limit integer) IS 'Liefert einen Importlauf mit seinen Zeilen, optional nach Zeilenstatus gefiltert';
COMMENT ON FUNCTION immo_import_building_id(p_batch_id integer, p_name text) IS 'Findet das Haus zu einem Namen im Rahmen des Importlaufs';
COMMENT ON FUNCTION immo_import_exists_buildings(p_batch_id integer, p_mapped jsonb) IS 'Wahr, wenn ein Haus mit diesem Namen oder Code besteht';
COMMENT ON FUNCTION immo_import_exists_parties(p_batch_id integer, p_mapped jsonb) IS 'Wahr, wenn eine Person mit diesem Namen besteht';
COMMENT ON FUNCTION immo_import_exists_units(p_batch_id integer, p_mapped jsonb) IS 'Wahr, wenn die Einheit im Haus bereits besteht';
COMMENT ON FUNCTION immo_import_exists(p_kind text, p_batch_id integer, p_mapped jsonb) IS 'Fragt über die Hilfsfunktion der Zielart, ob ein Datensatz bereits im Bestand ist';
COMMENT ON FUNCTION immo_import_kinds() IS 'Liefert die Zielarten des Imports mit Feldern, Schlüsseln und Formaten';
COMMENT ON FUNCTION immo_import_load(p_batch_id integer, p_rows jsonb) IS 'Lädt Zeilen in einen Importlauf und wandelt sie nach der Zuordnung um (Zahl, Datum, Text)';
COMMENT ON FUNCTION immo_import_mapping_list(p_target text) IS 'Listet gespeicherte Spaltenzuordnungen, optional je Zielart';
COMMENT ON FUNCTION immo_import_mapping_save(p_code text, p_name text, p_target text, p_format text, p_mapping jsonb, p_options jsonb, p_owner integer, p_id integer) IS 'Speichert eine Spaltenzuordnung (Systemvorlagen sind fest)';
COMMENT ON FUNCTION immo_import_options(p_batch_id integer) IS 'Liefert die wirksamen Optionen eines Importlaufs (Einstellungen, Zuordnung, Lauf)';
COMMENT ON FUNCTION immo_import_parse_value(p_value text, p_transform text, p_decimal text, p_date_format text) IS 'Wandelt einen Rohwert nach der gewählten Umwandlung (Text, Zahl, Datum, Wahrheitswert) um';
COMMENT ON FUNCTION immo_import_rollback_buildings(p_batch_id integer) IS 'Entfernt die Eigentumszuordnungen der Häuser eines Importlaufs vor der Rücknahme';
COMMENT ON FUNCTION immo_import_rollback_units(p_batch_id integer) IS 'Entfernt die Kennzahlen der Einheiten eines Importlaufs vor der Rücknahme';
COMMENT ON FUNCTION immo_import_rollback(p_batch_id integer) IS 'Nimmt einen Importlauf zurück: löscht nur selbst angelegte Datensätze; hängt etwas daran, bleibt alles stehen und die Hindernisse werden genannt';
COMMENT ON FUNCTION immo_import_start(p_target text, p_format text, p_mapping_id integer, p_file_hash text, p_owner integer, p_building integer, p_options jsonb, p_filename text) IS 'Legt einen Importlauf an; dieselbe Datei für dieselbe Zielart liefert den vorhandenen Lauf (Idempotenz)';
COMMENT ON FUNCTION immo_import_validate(p_batch_id integer) IS 'Prüft die Zeilen eines Importlaufs auf Pflichtfelder, Typen, Kataloge und Dubletten';
COMMENT ON FUNCTION immo_legal_bool(p_key text, p_region text, p_date date, p_param_key text, p_owner integer) IS 'Liest einen Rechtsparameter als Wahrheitswert';
COMMENT ON FUNCTION immo_legal_date(p_key text, p_region text, p_date date, p_param_key text, p_owner integer) IS 'Liest einen Rechtsparameter als Datum';
COMMENT ON FUNCTION immo_legal_num(p_key text, p_region text, p_date date, p_param_key text, p_owner integer) IS 'Liest einen Rechtsparameter als Zahl';
COMMENT ON FUNCTION immo_legal_param_list(p_region text, p_date date, p_area text, p_owner integer) IS 'Listet die Rechtsparameter einer Region zum Stichtag mit Herkunft und Prüfstand';
COMMENT ON FUNCTION immo_legal_param_override(p_key text, p_region text, p_value jsonb, p_valid_from date, p_owner integer, p_reason text, p_param_key text) IS 'Legt eine Abweichung eines Rechtsparameters mit Pflichtbegründung an (protokolliert)';
COMMENT ON FUNCTION immo_legal_param(p_key text, p_on date, p_region text, p_owner integer) IS 'Liest einen Rechtsparameter zum Stichtag mit Vererbung von der Gemeinde über Land zum Bund und Abweichungen des Eigentümers';
COMMENT ON FUNCTION immo_legal_param(p_key text, p_region text, p_date date, p_param_key text, p_owner integer, p_allow_draft boolean) IS 'Liest einen Rechtsparameter zum Stichtag mit Vererbung von der Gemeinde über Land zum Bund und Abweichungen des Eigentümers';
COMMENT ON FUNCTION immo_legal_review_due(p_date date) IS 'Listet Rechtsparameter, die geprüft werden müssen (ungeprüft oder überfällig)';
COMMENT ON FUNCTION immo_legal_text(p_key text, p_region text, p_date date, p_param_key text, p_owner integer) IS 'Liest einen Rechtsparameter als Text';
COMMENT ON FUNCTION immo_my_permissions(p_employee integer) IS 'Liefert die Rechte und Geltungsbereiche des Benutzers';
COMMENT ON FUNCTION immo_next_number(p_range text, p_owner integer, p_on date) IS 'Vergibt die nächste lückenlose Nummer eines Nummernkreises (gesperrt, nebenläufig sicher)';
COMMENT ON FUNCTION immo_next_number(p_range_code text, p_entity_type text, p_entity_id bigint, p_owner integer, p_building integer, p_date date) IS 'Vergibt die nächste lückenlose Nummer eines Nummernkreises (gesperrt, nebenläufig sicher)';
COMMENT ON FUNCTION immo_notice_acknowledge(p_notice_id integer, p_owner integer, p_note text) IS 'Hält die Bestätigung eines Hinweistextes durch den Benutzer fest (idempotent)';
COMMENT ON FUNCTION immo_notice_get(p_scope text, p_date date, p_language text, p_country text) IS 'Liefert die zum Stichtag gültigen Hinweistexte mit Bestätigungsstand';
COMMENT ON FUNCTION immo_number_counter_key(p_mode text, p_owner integer, p_building integer, p_date date) IS 'Bildet den Zählerschlüssel eines Nummernkreises nach Rücksetzmodus';
COMMENT ON FUNCTION immo_number_format(p_pattern text, p_seq bigint, p_date date, p_owner integer, p_building integer) IS 'Setzt Muster und laufende Nummer zu einer Nummer zusammen';
COMMENT ON FUNCTION immo_number_pattern_check(p_pattern text, p_reset_mode text) IS 'Prüft ein Nummernmuster auf Platzhalter und Rücksetzmodus';
COMMENT ON FUNCTION immo_number_preview(p_range_code text, p_owner integer, p_building integer, p_date date) IS 'Berechnet die nächste Nummer, ohne sie zu vergeben';
COMMENT ON FUNCTION immo_number_range_list() IS 'Listet die Nummernkreise mit Muster, Zählerstand und Vorschau';
COMMENT ON FUNCTION immo_number_range_save(p_code text, p_pattern text, p_reset_mode text, p_owner integer, p_start_value bigint, p_valid_from date, p_name text, p_entity_type text, p_step integer) IS 'Legt einen Nummernkreis an oder ändert ihn (Muster geprüft, Startwert)';
COMMENT ON FUNCTION immo_number_range(p_range_code text, p_owner integer, p_date date) IS 'Findet den gültigen Nummernkreis für Code, Eigentümer und Datum';
COMMENT ON FUNCTION immo_param_default_json(p_data_type text, p_default text) IS 'Wandelt den Vorgabewert eines Parametertyps in JSON um';
COMMENT ON FUNCTION immo_param_value_json(p_data_type text, p_row jsonb) IS 'Wandelt den gespeicherten Wert eines Rechtsparameters in JSON um';
COMMENT ON FUNCTION immo_party_retention_horizon(p_party_id integer) IS 'Berechnet, bis wann Daten einer Person aufbewahrt werden müssen';
COMMENT ON FUNCTION immo_pj_bool(p jsonb, k text, p_default boolean) IS 'Liest einen Wahrheitswert aus der API-Nutzlast';
COMMENT ON FUNCTION immo_pj_date(p jsonb, k text) IS 'Liest ein Datum aus der API-Nutzlast; falscher Typ ergibt IMMO_PARAM';
COMMENT ON FUNCTION immo_pj_int(p jsonb, k text) IS 'Liest eine ganze Zahl aus der API-Nutzlast; falscher Typ ergibt IMMO_PARAM';
COMMENT ON FUNCTION immo_pj_text(p jsonb, k text) IS 'Liest einen Text aus der API-Nutzlast (leer gilt als nicht angegeben)';
COMMENT ON FUNCTION immo_platform_api_catalog() IS 'Katalog der API-Aktionen der Plattform (Quelle der Zeilen für api_functions_immo)';
COMMENT ON FUNCTION immo_platform_selfcheck() IS 'Selbstprüfung: Einstellungen, Regelfunktionen, API-Freigaben, Rechte, Rechtsparameter, Sequenzen und Protokoll-Trigger';
COMMENT ON FUNCTION immo_protect_system_rows() IS 'Trigger: verhindert, dass ein Benutzer Systemzeilen ändert oder löscht (das Update ohne Benutzerkennung darf)';
COMMENT ON FUNCTION immo_require_global(p_action text) IS 'Verlangt für eine Aktion ohne Objektbezug einen uneingeschränkten Geltungsbereich';
COMMENT ON FUNCTION immo_require_user() IS 'Verlangt eine Benutzerkennung in der Sitzung und liefert sie';
COMMENT ON FUNCTION immo_require(p_action text, p_employee integer, p_owner integer, p_plot integer, p_building integer) IS 'Wirft IMMO_FORBIDDEN ohne Recht; sensible Aktionen werden einmal je Transaktion protokolliert';
COMMENT ON FUNCTION immo_require(p_employee integer, p_action text, p_owner integer, p_building integer, p_plot integer) IS 'Wirft IMMO_FORBIDDEN ohne Recht; sensible Aktionen werden einmal je Transaktion protokolliert';
COMMENT ON FUNCTION immo_retention_apply(p_rule_id integer, p_dry_run boolean, p_confirm boolean) IS 'Wendet eine Aufbewahrungsregel an: Anonymisieren statt Löschen, zuerst Vorschau, dann mit Bestätigung';
COMMENT ON FUNCTION immo_retention_date_column(p_table text, p_event text, p_override text) IS 'Bestimmt die Datumsspalte einer Tabelle für den Fristbeginn einer Aufbewahrungsregel';
COMMENT ON FUNCTION immo_retention_due(p_as_of date) IS 'Listet Datensätze, deren Aufbewahrungsfrist zum Stichtag abgelaufen ist';
COMMENT ON FUNCTION immo_rights_open() IS 'Wahr, solange die Rechteprüfung nicht erzwungen ist und keine Zuordnung besteht (offener Mandant)';
COMMENT ON FUNCTION immo_role_permissions_save(p_role_code text, p_actions text[], p_name text) IS 'Speichert die Rechte einer eigenen Rolle (Systemrollen sind fest)';
COMMENT ON FUNCTION immo_roles_list() IS 'Listet die Rollen mit ihren Rechten';
COMMENT ON FUNCTION immo_rule_function_exists(p_name text) IS 'Wahr, wenn die Regelfunktion in der Datenbank vorhanden ist';
COMMENT ON FUNCTION immo_rule_function_name(p_code text, p_rule_function text) IS 'Bildet den Namen der Regelfunktion aus Regelcode oder hinterlegtem Namen';
COMMENT ON FUNCTION immo_rule_gdpr_erasure_deadline(p_entity_id bigint, p_context jsonb) IS 'Regel: offene Betroffenenanfragen nahe oder nach der Frist';
COMMENT ON FUNCTION immo_rule_party_customer_and_vendor(p_entity_id bigint, p_context jsonb) IS 'Regel: Person ist zugleich Kunde und Lieferant (Hinweis auf Dublette)';
COMMENT ON FUNCTION immo_rule_plat_override_without_reason(p_entity_id bigint, p_context jsonb) IS 'Regel: Abweichung eines Rechtsparameters ohne Begründung';
COMMENT ON FUNCTION immo_rule_plat_param_review_due(p_entity_id bigint, p_context jsonb) IS 'Regel: Rechtsparameter mit fälliger Prüfung im Einsatz';
COMMENT ON FUNCTION immo_rule_plat_param_unverified_used(p_entity_id bigint, p_context jsonb) IS 'Regel: ungeprüfter Rechtsparameter wird verwendet';
COMMENT ON FUNCTION immo_rule_plat_setting_missing(p_entity_id bigint, p_context jsonb) IS 'Regel: Einstellung ohne Wert';
COMMENT ON FUNCTION immo_rules_missing_functions() IS 'Listet aktive Prüfregeln, deren Regelfunktion fehlt';
COMMENT ON FUNCTION immo_scope_of(p_employee integer, p_on date) IS 'Liefert die Geltungsbereiche eines Benutzers zum Stichtag';
COMMENT ON FUNCTION immo_setting_bool(p_code text, p_owner integer, p_building integer, p_date date) IS 'Liest eine Einstellung als Wahrheitswert';
COMMENT ON FUNCTION immo_setting_list(p_owner integer, p_building integer, p_date date) IS 'Listet die Einstellungen mit Definition, Wert und Herkunftsebene';
COMMENT ON FUNCTION immo_setting_normalize(p_code text, p_value text) IS 'Prüft einen Einstellungswert gegen den Datentyp der Definition und normalisiert ihn';
COMMENT ON FUNCTION immo_setting_num(p_code text, p_owner integer, p_building integer, p_date date) IS 'Liest eine Einstellung als Zahl';
COMMENT ON FUNCTION immo_setting_set(p_code text, p_value text, p_owner integer, p_building integer, p_valid_from date, p_reason text) IS 'Setzt eine Einstellung mit Gültigkeit und Begründung (protokolliert)';
COMMENT ON FUNCTION immo_setting_set(p_code text, p_value text, p_owner integer, p_employee integer) IS 'Setzt eine Einstellung mit Gültigkeit und Begründung (protokolliert)';
COMMENT ON FUNCTION immo_setting_source(p_code text, p_owner integer, p_building integer, p_date date) IS 'Liefert Wert und Ebene einer Einstellung (Haus, Eigentümer, Mandant, ERP-Vorgabe, Definition)';
COMMENT ON FUNCTION immo_settings_missing() IS 'Listet Einstellungen ohne Wert';
COMMENT ON FUNCTION immo_setting(p_code text, p_owner integer, p_building integer, p_date date) IS 'Liest eine Einstellung als Text (Haus vor Eigentümer vor Mandant vor Vorgabe)';
COMMENT ON FUNCTION immo_template_list(p_mode text, p_country text) IS 'Listet die Assistentenvorlagen, optional nach Modus und Land';
COMMENT ON FUNCTION immo_template_save(p_code text, p_name text, p_mode text, p_definition jsonb, p_description text, p_building_type text, p_country text, p_change_type text) IS 'Speichert eine eigene Vorlage (Version wird erhöht, Systemvorlagen sind fest)';
COMMENT ON FUNCTION immo_try_date(p_text text) IS 'Wandelt Text in ein Datum oder liefert NULL';
COMMENT ON FUNCTION immo_try_numeric(p_text text) IS 'Wandelt Text in eine Zahl oder liefert NULL';
COMMENT ON FUNCTION immo_user_can(p_action text, p_employee integer, p_owner integer, p_plot integer, p_building integer) IS 'Prüft das Recht eines Mitarbeiters für eine Aktion im Geltungsbereich (Eigentümer, Haus, Grundstück)';
COMMENT ON FUNCTION immo_user_can(p_employee integer, p_action text, p_owner integer, p_building integer, p_plot integer) IS 'Prüft das Recht eines Mitarbeiters für eine Aktion im Geltungsbereich (Eigentümer, Haus, Grundstück)';
COMMENT ON FUNCTION immo_user_scope_delete(p_id integer) IS 'Entfernt eine Benutzerzuordnung (der letzte Administrator bleibt geschützt)';
COMMENT ON FUNCTION immo_user_scope_list(p_employee integer) IS 'Listet die Benutzerzuordnungen mit Rolle und Geltungsbereich';
COMMENT ON FUNCTION immo_user_scope_save(p_employee integer, p_role_code text, p_owner integer, p_plot integer, p_building integer, p_valid_from date, p_valid_to date, p_id integer, p_note text) IS 'Legt eine Benutzerzuordnung an oder ändert sie (Aussperrschutz bei der ersten Zeile)';
COMMENT ON FUNCTION immo_void_number(p_range_code text, p_formatted text, p_reason text) IS 'Entwertet eine vergebene Nummer mit Begründung, ohne Lücke zu verbergen';
COMMENT ON FUNCTION immo_wizard_apply(p_draft_id integer, p_dry_run boolean) IS 'Übernimmt einen geprüften Assistentenentwurf in die Stammdaten (Vorschau oder Ausführung)';
COMMENT ON FUNCTION immo_wizard_expire() IS 'Entfernt verfallene, nicht übernommene Entwürfe';
COMMENT ON FUNCTION immo_wizard_get(p_draft_id integer) IS 'Liefert einen Assistentenentwurf mit Details';
COMMENT ON FUNCTION immo_wizard_save(p_draft_id integer, p_step text, p_data jsonb, p_revision integer) IS 'Speichert die Angaben eines Schritts im Entwurf (Revisionsprüfung, Ablauf verlängert)';
COMMENT ON FUNCTION immo_wizard_start(p_mode text, p_template_code text, p_owner integer, p_building integer, p_name text, p_effective_from date, p_change_type text) IS 'Legt einen Assistentenentwurf an, optional aus einer Vorlage';
COMMENT ON FUNCTION immo_wizard_validate(p_draft_id integer) IS 'Prüft den Entwurf auf Pflichtangaben und Katalogwerte';
COMMENT ON FUNCTION immo_pj_bigint(p jsonb, k text) IS 'Liest eine ganze Zahl (bigint) aus der API-Nutzlast; falscher Typ ergibt IMMO_PARAM statt eines Rohfehlers';
COMMENT ON FUNCTION immo_pj_ts(p jsonb, k text) IS 'Liest einen Zeitpunkt aus der API-Nutzlast; falscher Typ ergibt IMMO_PARAM';
COMMENT ON FUNCTION immo_pj_texts(p jsonb, k text) IS 'Liest eine Liste von Texten (JSON-Array) aus der API-Nutzlast; kein Array ergibt IMMO_PARAM';
COMMENT ON FUNCTION immo_compliance_disabled_rules(p_entity_type text) IS 'Abgeschaltete Prüfregeln, die für den Entitätstyp gelten, mit Begründung (für Prüfergebnis und Status)';
COMMENT ON FUNCTION immo_anonymize_party_links(p_party_id integer) IS 'Anonymisiert personenbezogene Textspalten in Tabellen, die auf die Person verweisen (Mandate, Zahlungspartner, Zustellungen, Notizen); je Tabelle in einer Teiltransaktion, gesperrte Tabellen werden gemeldet';
COMMENT ON FUNCTION immo_entity_scope(p_entity_type text, p_entity_id bigint) IS 'Leitet Eigentümer, Grundstück und Haus einer Entität aus ihrer Tabelle ab (für die Rechteprüfung der Prüf-Aktionen); unbekannt ergibt {}';
COMMENT ON FUNCTION immo_api_check_entity(p_action text, p_entity_type text, p_entity_id bigint) IS 'Prüft Recht und Geltungsbereich für eine Entität (Rechtsprüfung über die API)';
