-- 800-gap-schema.sql: Lücken-Einarbeitung (Teil 85): Schema, Seeds mit Fremdschlüsseln, Verzeichnisse, Sicht der unaufgelösten Verweise
\set VERBOSITY terse
BEGIN;

\echo '#G00-a Tabellenzahl: 572 Bestand plus 212 neue (218 aus dem Entwurf minus 6 Dubletten)'
DO $$
DECLARE v_n integer; v_missing text;
BEGIN
    SELECT count(*) INTO v_n FROM information_schema.tables WHERE table_schema = 'public' AND table_type = 'BASE TABLE' AND table_name LIKE '%\_immo';
    IF v_n < 784 THEN RAISE EXCEPTION 'erwartet mindestens 784 _immo-Tabellen, gefunden %', v_n; END IF;
    SELECT string_agg(t, ', ') INTO v_missing FROM unnest(ARRAY[
        'processes_immo','process_templates_immo','process_template_steps_immo','process_step_instances_immo','process_links_immo','deadline_rules_immo',
        'prospects_immo','prospect_calcs_immo','prospect_dd_items_immo','financing_offers_immo','transaction_conditions_immo','acquisition_lease_takeovers_immo',
        'claims_immo','limitation_rules_immo','legal_proceedings_immo','period_closings_immo','retention_holds_immo','tax_years_immo','tax_notices_immo',
        'tenant_requests_immo','warnings_immo','settlement_objections_immo','sepa_exports_immo','consumption_infos_immo','vat_options_immo','authority_cases_immo',
        'disposal_projects_immo','data_rooms_immo','export_packages_immo','inventories_immo','owner_result_shares_immo']) t
     WHERE to_regclass(t) IS NULL;
    IF v_missing IS NOT NULL THEN RAISE EXCEPTION 'Tabellen fehlen: %', v_missing; END IF;
END $$;

\echo '#G00-b Verworfene Dubletten wurden nicht neu angelegt, die Bestandstabellen sind erweitert'
DO $$
BEGIN
    IF to_regclass('reserve_funds_immo') IS NOT NULL THEN RAISE EXCEPTION 'reserve_funds_immo darf nicht existieren (Dublette von reserve_accounts_immo)'; END IF;
    IF NOT EXISTS (SELECT 1 FROM information_schema.columns WHERE table_name = 'reserve_accounts_immo' AND column_name = 'target_amount') THEN RAISE EXCEPTION 'reserve_accounts_immo.target_amount fehlt'; END IF;
    IF NOT EXISTS (SELECT 1 FROM information_schema.columns WHERE table_name = 'management_fee_rules_immo' AND column_name = 'retain_from_balance') THEN RAISE EXCEPTION 'management_fee_rules_immo.retain_from_balance fehlt'; END IF;
    IF NOT EXISTS (SELECT 1 FROM information_schema.columns WHERE table_name = 'public_holidays_immo' AND column_name = 'region_code') THEN RAISE EXCEPTION 'public_holidays_immo muss die Bestandsform behalten'; END IF;
    IF (SELECT count(*) FROM information_schema.columns WHERE table_name IN ('deadlines_immo') AND column_name IN ('process_id', 'process_step_instance_id')) <> 2 THEN RAISE EXCEPTION 'deadlines_immo ohne Spalten der Anbindung'; END IF;
    IF NOT EXISTS (SELECT 1 FROM information_schema.columns WHERE table_name = 'clarifications_immo' AND column_name = 'process_step_instance_id') THEN RAISE EXCEPTION 'clarifications_immo.process_step_instance_id fehlt'; END IF;
    IF NOT EXISTS (SELECT 1 FROM information_schema.columns WHERE table_name = 'recommendations_immo' AND column_name = 'process_id') THEN RAISE EXCEPTION 'recommendations_immo.process_id fehlt'; END IF;
    IF NOT EXISTS (SELECT 1 FROM information_schema.columns WHERE table_name = 'obligations_immo' AND column_name = 'process_template_code') THEN RAISE EXCEPTION 'obligations_immo.process_template_code fehlt'; END IF;
    IF (SELECT count(*) FROM information_schema.columns WHERE table_name = 'ledger_settings_immo' AND column_name IN ('sepa_creditor_id', 'enforce_period_lock')) <> 2 THEN RAISE EXCEPTION 'ledger_settings_immo ohne neue Spalten'; END IF;
END $$;

\echo '#G00-c Jede Tabelle hat einen Kommentar, jede Tabelle mit Standardspalten den Zeitstempel-Trigger'
DO $$
DECLARE v text;
BEGIN
    SELECT string_agg(c.relname, ', ') INTO v FROM pg_class c JOIN pg_namespace n ON n.oid = c.relnamespace
     WHERE n.nspname = 'public' AND c.relkind = 'r' AND c.relname LIKE '%\_immo' AND obj_description(c.oid, 'pg_class') IS NULL;
    IF v IS NOT NULL THEN RAISE EXCEPTION 'Tabellen ohne Kommentar: %', v; END IF;
    SELECT string_agg(t.table_name, ', ') INTO v FROM information_schema.columns t
     WHERE t.table_schema = 'public' AND t.table_name LIKE '%\_immo' AND t.column_name = 'updated_by'
       AND EXISTS (SELECT 1 FROM information_schema.columns x WHERE x.table_name = t.table_name AND x.column_name = 'created_at')
       AND EXISTS (SELECT 1 FROM information_schema.tables b WHERE b.table_name = t.table_name AND b.table_type = 'BASE TABLE')
       AND NOT EXISTS (SELECT 1 FROM pg_trigger g WHERE g.tgname = 'trg_' || t.table_name || '_touch');
    IF v IS NOT NULL THEN RAISE EXCEPTION 'Tabellen ohne Zeitstempel-Trigger: %', v; END IF;
END $$;

\echo '#G00-d Seeds geladen (mit Fremdschlüsseln): Zahlen der Vorgangsmaschine'
DO $$
DECLARE r record;
BEGIN
    FOR r IN SELECT * FROM (VALUES
        ('process_templates_immo', 40), ('process_template_steps_immo', 304), ('process_template_triggers_immo', 49), ('process_template_scopes_immo', 2),
        ('process_areas_immo', 19), ('process_step_kinds_immo', 14), ('process_step_statuses_immo', 9), ('process_results_immo', 9), ('deadline_rules_immo', 22),
        ('deadline_units_immo', 6), ('deadline_end_modes_immo', 3), ('dd_item_types_immo', 24), ('claim_types_immo', 18), ('limitation_rules_immo', 6)
    ) AS v(t, n) LOOP
        IF (SELECT (xpath('/row/c/text()', query_to_xml(format('SELECT count(*) AS c FROM %I', r.t), false, true, '')))[1]::text::integer) < r.n THEN
            RAISE EXCEPTION 'Seed % hat weniger als % Zeilen', r.t, r.n;
        END IF;
    END LOOP;
    -- 35 Vorlagencodes laut Entwurf (27 erste Fassung, 8 neu); Fassung 1 der fünf ersetzten Vorlagen ist nicht mehr veröffentlicht
    IF (SELECT count(DISTINCT code) FROM process_templates_immo WHERE is_system) <> 35 THEN RAISE EXCEPTION 'erwartet 35 Systemvorlagen'; END IF;
    IF (SELECT count(*) FROM process_templates_immo WHERE is_system AND version = 2) <> 5 THEN RAISE EXCEPTION 'erwartet 5 Vorlagen in Fassung 2'; END IF;
    IF (SELECT count(*) FROM process_templates_immo WHERE version = 1 AND NOT is_published AND code IN ('buy_property','acq_due_diligence','acq_closing','tenant_move_out','modernization_announcement')) <> 5 THEN
        RAISE EXCEPTION 'Fassung 1 der ersetzten Vorlagen muss unveröffentlicht sein';
    END IF;
    -- Datenkorrekturen der Fassung 1 (Patch der Kritik) sind eingearbeitet
    IF (SELECT deadline_rule_code FROM process_template_steps_immo WHERE template_code = 'rent_increase_558' AND template_version = 1 AND code = 'consent_dl') <> 'bgb_558b_consent' THEN
        RAISE EXCEPTION 'Patch der Fristregeln fehlt';
    END IF;
END $$;

\echo '#G00-e Verzeichnisse: Entitätstypen, Änderungsprotokoll, Rechte, Erlaubnisliste der API'
DO $$
DECLARE v text;
BEGIN
    SELECT string_agg(e.code, ', ') INTO v FROM entity_types_immo e WHERE e.table_name LIKE '%\_immo' AND to_regclass(e.table_name) IS NULL;
    IF v IS NOT NULL THEN RAISE EXCEPTION 'Entitätstypen ohne Tabelle: %', v; END IF;
    IF (SELECT count(*) FROM entity_types_immo WHERE code IN ('prospect','process','claim','legal_proceeding','disposal_project','period_closing','tenant_request','incident','warning',
        'authority_case','data_room','prospect_calc','financing_offer','consumption_info','vat_option','preemption_case','export_package')) <> 17 THEN
        RAISE EXCEPTION 'Entitätstypen des Teils 85 fehlen';
    END IF;
    SELECT string_agg(a.code, ', ') INTO v FROM audit_tables_immo a WHERE to_regclass(a.code) IS NULL;
    IF v IS NOT NULL THEN RAISE EXCEPTION 'Änderungsprotokoll für unbekannte Tabellen: %', v; END IF;
    IF (SELECT count(*) FROM audit_tables_immo WHERE code IN ('process_templates_immo','processes_immo','claims_immo','period_closings_immo','export_packages_immo')) <> 5 THEN
        RAISE EXCEPTION 'Änderungsprotokoll der neuen Tabellen fehlt';
    END IF;
    IF (SELECT count(*) FROM role_permissions_immo WHERE action_code LIKE 'process.%' OR action_code LIKE 'claim.%') < 8 THEN RAISE EXCEPTION 'Rechte der Vorgänge fehlen'; END IF;
    -- jede freigegebene API-Funktion der Vorgänge existiert als (jsonb) und ist über immo_api erreichbar
    SELECT string_agg(f.function_name, ', ') INTO v FROM api_functions_immo f WHERE f.function_name IN
        (SELECT function_name FROM api_functions_immo WHERE function_name LIKE 'immo\_process\_%' OR function_name LIKE 'immo\_claim\_%' OR function_name LIKE 'immo\_period\_%')
        AND to_regprocedure(f.function_name || '(jsonb)') IS NULL;
    IF v IS NOT NULL THEN RAISE EXCEPTION 'freigegebene Funktionen ohne Implementierung: %', v; END IF;
    IF (SELECT count(*) FROM api_functions_immo WHERE function_name LIKE 'immo\_process\_%') < 10 THEN RAISE EXCEPTION 'Erlaubnisliste der Vorgänge unvollständig'; END IF;
END $$;

\echo '#G00-f Sicht der unaufgelösten Verweise: Zahl je Art (Prüfregel, Formular, Funktion) wird ausgegeben'
DO $$
DECLARE r record; v_total integer;
BEGIN
    SELECT count(*) INTO v_total FROM immo_process_unresolved_refs_v;
    FOR r IN SELECT ref_kind, count(*) AS n FROM immo_process_unresolved_refs_v GROUP BY ref_kind ORDER BY ref_kind LOOP
        RAISE NOTICE 'unaufgelöste Verweise %: %', r.ref_kind, r.n;
    END LOOP;
    RAISE NOTICE 'unaufgelöste Verweise insgesamt: %', v_total;
    IF v_total = 0 THEN RAISE EXCEPTION 'Die Vorlagen verweisen auf noch nicht gelieferte Regeln; null Verweise sind nicht plausibel'; END IF;
    -- die API-Variante liefert dieselbe Zahl
    IF (immo_process_unresolved_refs('{"only_counts":true}'::jsonb) ->> 'total')::integer <> v_total THEN RAISE EXCEPTION 'API und Sicht weichen ab'; END IF;
END $$;

\echo '#G00-g Fristregeln und Vorlagen verweisen nur auf vorhandene Kataloge (Fremdschlüssel greifen)'
DO $$
BEGIN
    IF EXISTS (SELECT 1 FROM process_template_steps_immo s WHERE s.deadline_type_code IS NOT NULL AND NOT EXISTS (SELECT 1 FROM deadline_types_immo d WHERE d.code = s.deadline_type_code)) THEN RAISE EXCEPTION 'Fristart ohne Katalogzeile'; END IF;
    BEGIN
        INSERT INTO process_template_steps_immo (template_code, template_version, step_no, code, name, step_kind_code) VALUES ('buy_property', 2, 999, 'x', 'x', 'gibt_es_nicht');
        RAISE EXCEPTION 'Fremdschlüssel auf process_step_kinds_immo greift nicht';
    EXCEPTION WHEN foreign_key_violation THEN NULL;
    END;
END $$;

DO $$ BEGIN RAISE NOTICE 'OK 800-gap-schema'; END $$;
ROLLBACK;
