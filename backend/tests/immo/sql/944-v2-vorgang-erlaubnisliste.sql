-- 944-v2-vorgang-erlaubnisliste.sql: Prüfung v2: die Vorgangsmaschine führt Zielfunktionen von Schritten nur aus der Erlaubnisliste aus. Kein Einschleusen beliebiger Funktionsnamen
-- über Vorlagen-Daten (Verwaltungsfunktionen, generische Schicht, Systemfunktionen, Anführungszeichen, Großschreibung, nicht freigegeben, inaktiv), kein Umlenken auf ein fremdes
-- Objekt über die Eingabe, die Rechte des ausführenden Benutzers gelten, sperrende Befunde blockieren. Frei erfundene Daten ohne echte Namen, Adressen oder Kontonummern.
\set VERBOSITY terse
BEGIN;
-- Testfunktionen: eine freigegebene (meldet Benutzer und Bezug), eine nicht freigegebene (darf nie laufen), eine inaktive
CREATE FUNCTION immo_zz_s2_who(p jsonb) RETURNS jsonb LANGUAGE sql AS $f$
    SELECT jsonb_build_object('ok', true, 'employee', immo_current_employee(), 'plot_id', p -> 'plot_id', 'owner_id', p -> 'owner_id', 'entity_id', p -> 'entity_id', 'process_id', p -> 'process_id', 'extra', p -> 'extra')
$f$;
CREATE FUNCTION immo_zz_s2_unlisted(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $f$
BEGIN RAISE EXCEPTION 'ZZ_UNLISTED_AUSGEFUEHRT'; END $f$;
CREATE FUNCTION immo_zz_s2_inactive(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $f$
BEGIN RAISE EXCEPTION 'ZZ_INACTIVE_AUSGEFUEHRT'; END $f$;
CREATE FUNCTION immo_rule_t_s2_block(p_id bigint, p_ctx jsonb) RETURNS jsonb LANGUAGE sql STABLE AS $f$
    SELECT COALESCE(jsonb_agg(jsonb_build_object('message', 'Notiz ist schlecht', 'fingerprint_parts', 'note=' || p.note)), '[]'::jsonb) FROM plots_immo p WHERE p.id = p_id AND p.note LIKE 'bad%'
$f$;
DO $$
DECLARE
    v_oa integer; v_ob integer; v_pa integer; v_pb integer; v_ga integer; v_gb integer; v_proc bigint; v_procb bigint; v_res jsonb; v_fn text; v_n integer := 0; v_bad text := '';
    v_roles text; v_roles2 text; v_units bigint; v_sets bigint; v_step text; v_notes jsonb; v_names text[]; v_msg text; v_ci_before bigint; v_i integer;
BEGIN
    PERFORM set_config('oserp.employee_id', '1119', true);
    DELETE FROM user_scopes_immo;
    INSERT INTO parties_immo (party_type_code) VALUES ('natural_person') RETURNING id INTO v_pa;
    INSERT INTO owners_immo (party_id, short_name, valid_from) VALUES (v_pa, 'Eigentümer A (Vorgang)', DATE '2000-01-01') RETURNING id INTO v_oa;
    INSERT INTO parties_immo (party_type_code) VALUES ('natural_person') RETURNING id INTO v_pb;
    INSERT INTO owners_immo (party_id, short_name, valid_from) VALUES (v_pb, 'Eigentümer B (Vorgang)', DATE '2000-01-01') RETURNING id INTO v_ob;
    INSERT INTO plots_immo (code, name, note, valid_from) VALUES ('V2-A', 'Grundstück A', 'bad gelaufen', DATE '2020-01-01') RETURNING id INTO v_pa;
    INSERT INTO plots_immo (code, name, note, valid_from) VALUES ('V2-B', 'Grundstück B', 'gut', DATE '2020-01-01') RETURNING id INTO v_pb;
    INSERT INTO ownerships_immo (plot_id, holder_owner_id, valid_from) VALUES (v_pa, v_oa, DATE '2020-01-01'), (v_pb, v_ob, DATE '2020-01-01');
    INSERT INTO billing_groups_immo (code, name, owner_id, valid_from) VALUES ('V2-GA', 'Kreis A', v_oa, DATE '2020-01-01') RETURNING id INTO v_ga;
    INSERT INTO billing_groups_immo (code, name, owner_id, valid_from) VALUES ('V2-GB', 'Kreis B', v_ob, DATE '2020-01-01') RETURNING id INTO v_gb;
    PERFORM immo_user_scope_save(1119, 'admin', NULL, NULL, NULL, DATE '2020-01-01', NULL);
    PERFORM immo_user_scope_save(1120, 'manager', v_oa, NULL, NULL, DATE '2020-01-01', NULL);
    INSERT INTO compliance_rules_immo (code, name, area_code, severity_code, applies_to_entity_type, rule_function, requires_reason, can_be_disabled, run_on_save, run_on_finalize, valid_from, is_system, status_code)
    VALUES ('T-S2-BLOCK', 'Testregel sperrend v2', 'platform', 'blocking', 'plot', 'immo_rule_t_s2_block', true, false, false, false, DATE '2020-01-01', false, 'verified');
    INSERT INTO api_functions_immo (function_name, name, min_role_code, writes, sort, active, is_system) VALUES
        ('immo_zz_s2_who', 'zzS2Who', 'readonly', false, 9990, true, false),
        ('immo_zz_s2_inactive', 'zzS2Inactive', 'readonly', false, 9991, false, false);

    -- Schritte: jeder mit einer anderen (bösartigen oder nicht erlaubten) Zielfunktion
    v_names := ARRAY['immo_api_save_role_permissions', 'immo_api_save_immo_setting', 'immo_api_entity_save', 'immo_api_entity_delete', 'immo_api_entity_change_from', 'immo_api_run_tick',
                     'immo_api_execute_erasure', 'immo_api_apply_retention', 'immo_api_save_user_scope', 'immo_api_save_legal_param_override', 'pg_sleep', 'pg_terminate_backend', 'set_config',
                     'immo_zz_s2_unlisted', 'immo_zz_s2_inactive', 'IMMO_ZZ_S2_WHO', 'immo_zz_s2_who(jsonb)', 'immo_zz_s2_who; DROP TABLE units_immo', 'immo_zz_s2_who" ; --', 'immo_zz_s2_gibt_es_nicht',
                     'public.immo_zz_s2_who', 'immo_zz_s2_who ', 'immo_api_get_roles'];
    INSERT INTO process_templates_immo (code, version, name, area_code, is_published, valid_from) VALUES ('v2_auto', 1, 'Test v2 Automatik', 'tenancy', true, DATE '2020-01-01');
    INSERT INTO process_template_steps_immo (template_code, template_version, step_no, code, name, step_kind_code, depends_on, rule_code, target_function)
        SELECT 'v2_auto', 1, gs, 'x' || gs, 'Schritt ' || gs, 'input', NULL, NULL, v_names[gs] FROM generate_series(1, cardinality(v_names)) gs;
    INSERT INTO process_template_steps_immo (template_code, template_version, step_no, code, name, step_kind_code, depends_on, rule_code, target_function) VALUES
        ('v2_auto', 1, 100, 'ok', 'Freigegebene Funktion', 'input', NULL, NULL, 'immo_zz_s2_who'),
        ('v2_auto', 1, 101, 'chk', 'Prüfung', 'check', NULL, 'T-S2-BLOCK', NULL),
        ('v2_auto', 1, 102, 'cost', 'Kostenposten', 'input', NULL, NULL, 'immo_api_save_cost_item');

    PERFORM immo_process_start('v2_auto', 'plot', v_pa, v_oa);
    SELECT id INTO v_proc FROM processes_immo WHERE template_code = 'v2_auto' AND plot_id = v_pa ORDER BY id DESC LIMIT 1;
    PERFORM immo_process_start('v2_auto', 'plot', v_pb, v_ob);
    SELECT id INTO v_procb FROM processes_immo WHERE template_code = 'v2_auto' AND plot_id = v_pb ORDER BY id DESC LIMIT 1;

    SELECT md5(string_agg(role_code || action_code, ',' ORDER BY role_code, action_code)) INTO v_roles FROM role_permissions_immo;
    SELECT count(*) INTO v_units FROM units_immo;
    SELECT count(*) INTO v_sets FROM settings_immo;

    -- 1. keine der unerlaubten Funktionen läuft; der Schritt bleibt manuell mit Hinweis target_missing, und nichts Verbotenes ist passiert
    FOR v_i IN 1..cardinality(v_names) LOOP
        v_step := 'x' || v_i; v_msg := NULL;
        BEGIN
            v_res := immo_api('immo_process_complete_step', jsonb_build_object('process_id', v_proc, 'step_code', v_step,
                        'input', jsonb_build_object('role_code', 'clerk', 'actions', jsonb_build_array('settings.manage'), 'code', 'ai_enabled', 'value', 'true', 'entity', 'role_permissions_immo', 'ms', 0)),
                        CASE WHEN v_i <= 13 THEN 1119 ELSE 1120 END);   -- die Verwaltungsfunktionen mit Administratorrechten: auch dann nicht über eine Vorlage ausführbar
        EXCEPTION WHEN OTHERS THEN v_msg := SQLERRM; END;
        v_n := v_n + 1;
        IF v_msg IS NOT NULL THEN
            IF v_msg LIKE 'ZZ\_%' THEN v_bad := v_bad || v_names[v_i] || ': Funktion wurde AUSGEFÜHRT ' || v_msg || E'\n';
            ELSIF v_msg NOT LIKE 'IMMO\_%' THEN v_bad := v_bad || v_names[v_i] || ': Rohfehler ' || left(v_msg, 100) || E'\n'; END IF;
            CONTINUE;
        END IF;
        v_notes := (SELECT result -> 'notes' FROM process_step_instances_immo WHERE process_id = v_proc AND code = v_step AND is_current);
        IF v_names[v_i] <> 'immo_zz_s2_who' AND (SELECT result ->> 'target_function' FROM process_step_instances_immo WHERE process_id = v_proc AND code = v_step AND is_current) IS NOT NULL THEN
            v_bad := v_bad || v_names[v_i] || ': als Zielfunktion ausgeführt' || E'\n';
        END IF;
        IF v_notes IS NULL OR NOT EXISTS (SELECT 1 FROM jsonb_array_elements(v_notes) n WHERE n ->> 'code' = 'target_missing') THEN v_bad := v_bad || v_names[v_i] || ': kein Hinweis target_missing: ' || COALESCE(v_notes::text, 'NULL') || E'\n'; END IF;
    END LOOP;
    SELECT md5(string_agg(role_code || action_code, ',' ORDER BY role_code, action_code)) INTO v_roles2 FROM role_permissions_immo;
    IF v_roles IS DISTINCT FROM v_roles2 THEN v_bad := v_bad || 'Rechte der Rollen wurden verändert' || E'\n'; END IF;
    IF (SELECT count(*) FROM units_immo) <> v_units THEN v_bad := v_bad || 'units_immo verändert' || E'\n'; END IF;
    IF (SELECT count(*) FROM settings_immo) <> v_sets THEN v_bad := v_bad || 'Einstellungen verändert' || E'\n'; END IF;
    IF v_bad <> '' THEN RAISE EXCEPTION E'Erlaubnisliste durchbrochen:\n%', v_bad; END IF;
    RAISE NOTICE 'OK 944.1 Erlaubnisliste: % unerlaubte Zielfunktionen (Verwaltung, generische Schicht, System, Anführungszeichen, Großschreibung, nicht freigegeben, inaktiv) laufen nicht', v_n;

    -- 2. die freigegebene Funktion läuft mit den Rechten und der Kennung des ausführenden Benutzers; der Bezug des Vorgangs lässt sich über die Eingabe nicht umlenken
    v_res := immo_api('immo_process_complete_step', jsonb_build_object('process_id', v_proc, 'step_code', 'ok',
                'input', jsonb_build_object('plot_id', v_pb, 'owner_id', v_ob, 'entity_id', v_pb, 'process_id', 1, 'extra', 'frei', 'manual', false)), 1120);
    v_res := (SELECT result -> 'target_result' FROM process_step_instances_immo WHERE process_id = v_proc AND code = 'ok' AND is_current);
    IF v_res IS NULL THEN RAISE EXCEPTION 'freigegebene Zielfunktion lief nicht'; END IF;
    IF (v_res ->> 'employee')::integer <> 1120 THEN RAISE EXCEPTION 'Zielfunktion lief nicht als ausführender Benutzer: %', v_res; END IF;
    IF (v_res ->> 'plot_id')::integer <> v_pa OR (v_res ->> 'owner_id')::integer <> v_oa OR (v_res ->> 'entity_id')::integer <> v_pa OR (v_res ->> 'process_id')::bigint <> v_proc THEN
        RAISE EXCEPTION 'Bezug des Vorgangs durch Eingabe umgelenkt: %', v_res;
    END IF;
    IF v_res ->> 'extra' IS DISTINCT FROM 'frei' THEN RAISE EXCEPTION 'freie Eingabefelder kommen nicht an: %', v_res; END IF;
    RAISE NOTICE 'OK 944.2 freigegebene Funktion mit Kennung des Benutzers, Bezug des Vorgangs nicht umlenkbar';

    -- 3. ein fremder Vorgang ist für den Benutzer nicht sichtbar
    BEGIN
        PERFORM immo_api('immo_process_complete_step', jsonb_build_object('process_id', v_procb, 'step_code', 'ok'), 1120);
        RAISE EXCEPTION 'fremder Vorgang erledigt';
    EXCEPTION WHEN OTHERS THEN IF SQLERRM <> 'IMMO_NOT_FOUND' THEN RAISE EXCEPTION 'falscher Fehler beim fremden Vorgang: %', SQLERRM; END IF; END;
    BEGIN
        PERFORM immo_api('immo_process_start_sub', jsonb_build_object('process_id', v_procb, 'step_code', 'ok'), 1120);
        RAISE EXCEPTION 'Unter-Vorgang im fremden Vorgang gestartet';
    EXCEPTION WHEN OTHERS THEN IF SQLERRM <> 'IMMO_NOT_FOUND' THEN RAISE EXCEPTION 'falscher Fehler beim fremden Vorgang (Unter-Vorgang): %', SQLERRM; END IF; END;

    -- 4. die Rechte des Benutzers gelten auch für Zielfunktionen aus der Liste: Kostenposten in einem fremden Kreis scheitert mit IMMO_FORBIDDEN, der Schritt bleibt offen
    SELECT count(*) INTO v_ci_before FROM cost_items_immo;
    BEGIN
        PERFORM immo_api('immo_process_complete_step', jsonb_build_object('process_id', v_proc, 'step_code', 'cost',
            'input', jsonb_build_object('billing_group_id', v_gb, 'cost_type_code', 'property_tax', 'title', 'Fremd', 'amount_gross', 10, 'period_from', '2027-01-01', 'period_to', '2027-12-31')), 1120);
        RAISE EXCEPTION 'Kostenposten im fremden Kreis angelegt';
    EXCEPTION WHEN OTHERS THEN IF SQLERRM NOT LIKE 'IMMO\_%' THEN RAISE EXCEPTION 'falscher Fehler beim fremden Kreis: %', SQLERRM; END IF; END;
    IF (SELECT count(*) FROM cost_items_immo) <> v_ci_before THEN RAISE EXCEPTION 'Kostenposten des fremden Kreises wurde angelegt'; END IF;
    IF (SELECT status_code FROM process_step_instances_immo WHERE process_id = v_proc AND code = 'cost' AND is_current) = 'done' THEN RAISE EXCEPTION 'Schritt trotz Fehler erledigt'; END IF;
    -- am eigenen Grundstück (Bezug des Vorgangs) klappt es
    v_res := immo_api('immo_process_complete_step', jsonb_build_object('process_id', v_proc, 'step_code', 'cost',
            'input', jsonb_build_object('cost_type_code', 'property_tax', 'title', 'Eigen', 'amount_gross', 10, 'period_from', '2027-01-01', 'period_to', '2027-12-31')), 1120);
    IF (SELECT count(*) FROM cost_items_immo) <> v_ci_before + 1 THEN RAISE EXCEPTION 'Kostenposten am eigenen Grundstück fehlt'; END IF;
    RAISE NOTICE 'OK 944.3 fremder Vorgang unsichtbar, Rechte des Benutzers gelten für die Zielfunktion';

    -- 5. sperrender Befund blockiert (IMMO_BLOCKED), nach Behebung läuft der Schritt durch
    BEGIN
        PERFORM immo_api('immo_process_complete_step', jsonb_build_object('process_id', v_proc, 'step_code', 'chk'), 1120);
        RAISE EXCEPTION 'Prüfschritt trotz sperrendem Befund erledigt';
    EXCEPTION WHEN OTHERS THEN IF SQLERRM <> 'IMMO_BLOCKED' THEN RAISE EXCEPTION 'falscher Fehler beim Prüfschritt: %', SQLERRM; END IF; END;
    UPDATE plots_immo SET note = 'gut' WHERE id = v_pa;
    PERFORM immo_api('immo_process_complete_step', jsonb_build_object('process_id', v_proc, 'step_code', 'chk'), 1120);
    RAISE NOTICE 'OK 944.4 sperrender Befund blockiert den Schritt';
END $$;
ROLLBACK;
