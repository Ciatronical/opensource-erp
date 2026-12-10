-- 915-s4-vorgang-pruef-zielschritte.sql: Stufe 2 Lose Enden (a): die Vorgangsmaschine führt Prüf- und Zielschritte aus. Sperrender Befund -> IMMO_BLOCKED mit Liste;
-- Zielfunktion nur über die Erlaubnisliste; fehlende Zielfunktion -> Schritt bleibt manuell mit Hinweis; API-Hülle immo_process_start_sub. Frei erfundene Daten.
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
CREATE FUNCTION pg_temp.assert_eq(p_name text, p_actual anyelement, p_expected anyelement) RETURNS void LANGUAGE plpgsql AS $f$
BEGIN
    IF p_actual IS DISTINCT FROM p_expected THEN RAISE EXCEPTION 'FAIL %: erwartet %, erhalten %', p_name, p_expected, p_actual; END IF;
END $f$;
-- Testregel: sperrt, solange die Notiz des Grundstücks mit "bad" beginnt
CREATE FUNCTION immo_rule_t_s4_block(p_id bigint, p_ctx jsonb) RETURNS jsonb LANGUAGE sql STABLE AS $f$
    SELECT COALESCE(jsonb_agg(jsonb_build_object('message', 'Notiz ist schlecht', 'fingerprint_parts', 'note=' || p.note)), '[]'::jsonb) FROM plots_immo p WHERE p.id = p_id AND p.note LIKE 'bad%'
$f$;
-- Testziel: meldet zurück, was die Maschine übergeben hat
CREATE FUNCTION immo_zz_s4_target(p jsonb) RETURNS jsonb LANGUAGE sql AS $f$
    SELECT jsonb_build_object('ok', true, 'plot_id', p -> 'plot_id', 'step_code', p -> 'step_code', 'process_id', p -> 'process_id')
$f$;
DO $$
DECLARE
    v_o integer := 98501; v_plot integer; v_p bigint; v_proc bigint; v_res jsonb; v_det text; v_before integer; v_sub bigint;
BEGIN
    PERFORM set_config('oserp.employee_id', '1119', true);
    INSERT INTO parties_immo (id, party_type_code) VALUES (98501, 'natural_person');
    INSERT INTO owners_immo (id, party_id, short_name, valid_from) VALUES (98501, 98501, 'Beispiel S4 Vorgang', '2000-01-01');
    INSERT INTO plots_immo (code, name, note, valid_from) VALUES ('S4-V', 'Grundstück Vorgang', 'bad gelaufen', DATE '2020-01-01') RETURNING id INTO v_plot;
    INSERT INTO ownerships_immo (plot_id, holder_owner_id, valid_from) VALUES (v_plot, v_o, DATE '2020-01-01');
    INSERT INTO compliance_rules_immo (code, name, area_code, severity_code, applies_to_entity_type, rule_function, requires_reason, can_be_disabled, run_on_save, run_on_finalize, valid_from, is_system, status_code)
    VALUES ('T-S4-BLOCK', 'Testregel sperrend S4', 'platform', 'blocking', 'plot', 'immo_rule_t_s4_block', true, false, false, false, DATE '2020-01-01', false, 'verified');
    INSERT INTO api_functions_immo (function_name, name, min_role_code, writes, sort, active, is_system) VALUES ('immo_zz_s4_target', 'zzS4Target', 'readonly', false, 9998, true, false);

    INSERT INTO process_templates_immo (code, version, name, area_code, is_published, valid_from) VALUES ('s4_auto', 1, 'Test S4 Automatik', 'tenancy', true, DATE '2020-01-01'),
                                                                                                       ('s4_child', 1, 'Test S4 Unter', 'tenancy', true, DATE '2020-01-01');
    INSERT INTO process_template_steps_immo (template_code, template_version, step_no, code, name, step_kind_code, depends_on, rule_code, target_function) VALUES
        ('s4_auto', 1, 1, 'chk', 'Prüfung', 'check', NULL, 'T-S4-BLOCK', NULL),
        ('s4_auto', 1, 2, 'tgt', 'Ziel', 'input', ARRAY['chk'], NULL, 'immo_zz_s4_target'),
        ('s4_auto', 1, 3, 'miss', 'Fehlendes Ziel', 'input', ARRAY['tgt'], NULL, 'immo_zz_s4_gibt_es_nicht'),
        ('s4_auto', 1, 4, 'sub', 'Teilvorgang', 'sub_process', ARRAY['miss'], NULL, NULL),
        ('s4_child', 1, 1, 'k1', 'Unterschritt', 'input', NULL, NULL, NULL);
    UPDATE process_template_steps_immo SET sub_template_code = 's4_child' WHERE template_code = 's4_auto' AND code = 'sub';

    v_res := immo_process_start('s4_auto', 'plot', v_plot, v_o);
    v_proc := (SELECT id FROM processes_immo WHERE template_code = 's4_auto' ORDER BY id DESC LIMIT 1);

    -- 1  sperrender Befund: IMMO_BLOCKED mit Liste, Schritt bleibt offen
    BEGIN
        PERFORM immo_process_complete_step(v_proc, 'chk', NULL, NULL, NULL);
        RAISE EXCEPTION 'Prüfschritt trotz sperrendem Befund erledigt';
    EXCEPTION WHEN OTHERS THEN
        IF SQLERRM <> 'IMMO_BLOCKED' THEN RAISE EXCEPTION 'falscher Fehler: %', SQLERRM; END IF;
        GET STACKED DIAGNOSTICS v_det = PG_EXCEPTION_DETAIL;
        IF v_det NOT LIKE '%T-S4-BLOCK%' OR v_det NOT LIKE '%findings%' THEN RAISE EXCEPTION 'Liste der Befunde fehlt: %', v_det; END IF;
    END;
    PERFORM pg_temp.assert_eq('schritt_offen', (SELECT status_code FROM process_step_instances_immo WHERE process_id = v_proc AND code = 'chk' AND is_current) <> 'done', true);

    -- 2  Befund behoben: Prüfschritt läuft durch, Lauf steht im Ergebnis
    UPDATE plots_immo SET note = 'gut' WHERE id = v_plot;
    PERFORM immo_process_complete_step(v_proc, 'chk', NULL, NULL, NULL);
    PERFORM pg_temp.assert_eq('pruefschritt_done', (SELECT status_code FROM process_step_instances_immo WHERE process_id = v_proc AND code = 'chk' AND is_current), 'done');
    PERFORM pg_temp.assert_eq('befund_geschlossen', (SELECT COUNT(*) FROM compliance_findings_immo WHERE rule_code = 'T-S4-BLOCK' AND entity_id = v_plot AND status_code = 'open')::integer, 0);

    -- 3  Zielfunktion über die Erlaubnisliste: bekommt Bezug des Vorgangs, Antwort im Ergebnis des Schritts
    PERFORM immo_process_complete_step(v_proc, 'tgt', NULL, NULL, NULL);
    v_res := (SELECT result FROM process_step_instances_immo WHERE process_id = v_proc AND code = 'tgt' AND is_current);
    PERFORM pg_temp.assert_eq('ziel_aufgerufen', v_res ->> 'target_function', 'immo_zz_s4_target');
    PERFORM pg_temp.assert_eq('ziel_bezug', (v_res -> 'target_result' ->> 'plot_id')::integer, v_plot);
    PERFORM pg_temp.assert_eq('ziel_schritt', v_res -> 'target_result' ->> 'step_code', 'tgt');

    -- 4  nicht freigegebene oder fehlende Zielfunktion: Schritt bleibt manuell erledigbar, mit Hinweis
    PERFORM immo_process_complete_step(v_proc, 'miss', NULL, NULL, NULL);
    PERFORM pg_temp.assert_eq('manuell_done', (SELECT status_code FROM process_step_instances_immo WHERE process_id = v_proc AND code = 'miss' AND is_current), 'done');
    v_res := (SELECT result FROM process_step_instances_immo WHERE process_id = v_proc AND code = 'miss' AND is_current);
    IF v_res::text NOT LIKE '%target_missing%' THEN RAISE EXCEPTION 'Hinweis fehlt: %', v_res; END IF;

    -- 5  API-Hülle immo_process_start_sub: über die Erlaubnisliste, startet den Unter-Vorgang
    INSERT INTO api_functions_immo (function_name, name, min_role_code, writes, sort, active, is_system) VALUES ('immo_process_start_sub', 'startSubProcess', 'clerk', true, 7100, true, true) ON CONFLICT (function_name) DO NOTHING;
    SELECT COUNT(*) INTO v_before FROM processes_immo WHERE parent_process_id = v_proc;
    v_res := immo_api('immo_process_start_sub', jsonb_build_object('process_id', v_proc, 'step_code', 'sub'), 1119);
    PERFORM pg_temp.assert_eq('sub_gestartet', (SELECT COUNT(*) FROM processes_immo WHERE parent_process_id = v_proc)::integer, v_before + 1);
    IF (v_res ->> 'ok')::boolean IS NOT TRUE THEN RAISE EXCEPTION 'Antwort: %', v_res; END IF;
    RAISE NOTICE 'OK s4-vorgang-pruef-zielschritte';
END $$;
ROLLBACK;
