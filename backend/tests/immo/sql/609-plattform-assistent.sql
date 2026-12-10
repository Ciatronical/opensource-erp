-- 609-plattform-assistent.sql: Paket 5, Assistent, Hinweise, Demodaten, Selbstprüfung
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
DO $$
DECLARE
    v jsonb; v_d integer; v_rev integer; v_n integer; v_notice integer; v_run integer; v_bld integer; v_cnt_before integer; v_cnt_after integer; v_tpl text;
BEGIN
    PERFORM set_config('oserp.employee_id', '1119', true);
    -- Vorlagen
    SELECT code INTO v_tpl FROM setup_templates_immo WHERE mode_code = 'create_building' AND active ORDER BY sort LIMIT 1;
    IF jsonb_array_length(immo_template_list('create_building')) < 1 THEN RAISE EXCEPTION 'Vorlagen fehlen'; END IF;
    PERFORM pg_temp.expect_fail($q$SELECT immo_template_save('P5-TPL', 'x', 'nix', '{}'::jsonb)$q$, 'IMMO_PARAM');
    PERFORM pg_temp.expect_fail(format($q$SELECT immo_template_save(%L, 'x', 'create_building', '{}'::jsonb)$q$, v_tpl), 'IMMO_SYSTEM_ROW');
    v := immo_template_save('P5-TPL', 'Testvorlage', 'create_building', '{"media":[]}'::jsonb);
    v := immo_template_save('P5-TPL', 'Testvorlage 2', 'create_building', '{"media":[]}'::jsonb);
    IF (v ->> 'version')::integer <> 2 THEN RAISE EXCEPTION 'Version: %', v; END IF;

    -- Entwurf
    PERFORM pg_temp.expect_fail($q$SELECT immo_wizard_start('change_building')$q$, 'IMMO_BUILDING_REQUIRED');
    PERFORM pg_temp.expect_fail($q$SELECT immo_wizard_start('create_building', 'gibtsnicht')$q$, 'IMMO_NOT_FOUND');
    v := immo_wizard_start('create_building', 'P5-TPL');
    v_d := (v ->> 'draft_id')::integer;
    v := immo_wizard_validate(v_d);
    IF (v ->> 'valid')::boolean THEN RAISE EXCEPTION 'leer darf nicht gültig sein'; END IF;
    v := immo_wizard_save(v_d, 'master', '{"name":"P5 Assistentenhaus","building_type_code":"apartment_building"}'::jsonb, 1);
    v_rev := (v ->> 'revision')::integer;
    IF v_rev <> 2 THEN RAISE EXCEPTION 'Revision %', v; END IF;
    PERFORM pg_temp.expect_fail(format($q$SELECT immo_wizard_save(%s, 'master', '{}'::jsonb, 1)$q$, v_d), 'IMMO_REVISION_CONFLICT');
    PERFORM pg_temp.expect_fail(format($q$SELECT immo_wizard_save(%s, 'nix', '{}'::jsonb)$q$, v_d), 'IMMO_PARAM');
    PERFORM immo_wizard_save(v_d, 'units', '[{"name":"W1","unit_type_code":"apartment"},{"name":"W2","unit_type_code":"falsch"}]'::jsonb);
    v := immo_wizard_validate(v_d);
    IF (v ->> 'valid')::boolean OR jsonb_array_length(v -> 'errors') <> 1 THEN RAISE EXCEPTION 'Katalogfehler erwartet: %', v; END IF;
    PERFORM immo_wizard_save(v_d, 'units', '[{"name":"W1","unit_type_code":"apartment"}]'::jsonb);
    v := immo_wizard_apply(v_d, true);
    IF (v ->> 'dry_run')::boolean IS NOT TRUE THEN RAISE EXCEPTION 'Vorschau %', v; END IF;
    IF to_regprocedure('immo_setup_building(integer)') IS NULL THEN
        PERFORM pg_temp.expect_fail(format($q$SELECT immo_wizard_apply(%s, false)$q$, v_d), 'IMMO_NOT_IMPLEMENTED');
    END IF;
    -- Ablauf
    UPDATE setup_draft_details_immo SET expires_at = now() - interval '1 day' WHERE draft_id = v_d;
    PERFORM pg_temp.expect_fail(format($q$SELECT immo_wizard_save(%s, 'master', '{}'::jsonb)$q$, v_d), 'IMMO_WIZARD_EXPIRED');
    v := immo_wizard_expire();
    IF (v ->> 'removed')::integer < 1 THEN RAISE EXCEPTION 'expire %', v; END IF;
    PERFORM pg_temp.expect_fail(format($q$SELECT immo_wizard_get(%s)$q$, v_d), 'IMMO_NOT_FOUND');

    -- Hinweise
    v := immo_notice_get('activation');
    IF jsonb_array_length(v) <> 1 THEN RAISE EXCEPTION 'Hinweis: %', v; END IF;
    v_notice := (v -> 0 ->> 'id')::integer;
    IF (v -> 0 ->> 'acknowledged')::boolean THEN RAISE EXCEPTION 'noch nicht bestätigt'; END IF;
    v := immo_notice_acknowledge(v_notice);
    IF (v ->> 'existing')::boolean THEN RAISE EXCEPTION 'neu erwartet'; END IF;
    v := immo_notice_acknowledge(v_notice);
    IF NOT (v ->> 'existing')::boolean THEN RAISE EXCEPTION 'idempotent erwartet'; END IF;
    IF NOT (immo_notice_get('activation') -> 0 ->> 'acknowledged')::boolean THEN RAISE EXCEPTION 'bestätigt erwartet'; END IF;
    PERFORM pg_temp.expect_fail($q$SELECT immo_notice_acknowledge(-1)$q$, 'IMMO_NOT_FOUND');

    -- Demodaten
    SELECT count(*) INTO v_cnt_before FROM buildings_immo;
    v := immo_demo_create();
    v_run := (v ->> 'run_id')::integer; v_bld := (v ->> 'building_id')::integer;
    IF (SELECT count(*) FROM buildings_immo WHERE is_demo) <> 1 THEN RAISE EXCEPTION 'Demohaus fehlt'; END IF;
    -- echter Vorgang an Demodaten blockiert das Entfernen
    INSERT INTO units_immo (building_id, unit_no, name, unit_type_code, valid_from) VALUES (v_bld, 'R', 'Echte Einheit', 'apartment', DATE '2020-01-01');
    v := immo_demo_remove(v_run, false);
    IF (v ->> 'ok')::boolean IS NOT FALSE OR v ->> 'code' <> 'IMMO_DEMO_BLOCKED' THEN RAISE EXCEPTION 'Sperre erwartet: %', v; END IF;
    IF NOT EXISTS (SELECT 1 FROM buildings_immo WHERE id = v_bld) THEN RAISE EXCEPTION 'Sperre hat gelöscht'; END IF;
    DELETE FROM units_immo WHERE building_id = v_bld AND unit_no = 'R';
    v := immo_demo_remove(v_run, true);
    IF (v ->> 'deleted')::integer <> 0 OR NOT EXISTS (SELECT 1 FROM buildings_immo WHERE id = v_bld) THEN RAISE EXCEPTION 'Vorschau schreibt: %', v; END IF;
    v := immo_demo_remove(v_run, false);
    IF (v ->> 'ok')::boolean IS NOT TRUE THEN RAISE EXCEPTION 'Entfernen %', v; END IF;
    SELECT count(*) INTO v_cnt_after FROM buildings_immo;
    IF v_cnt_after <> v_cnt_before OR EXISTS (SELECT 1 FROM parties_immo WHERE is_demo) THEN RAISE EXCEPTION 'Demodaten übrig'; END IF;
    IF (SELECT removed_at FROM demo_runs_immo WHERE id = v_run) IS NULL THEN RAISE EXCEPTION 'Lauf nicht markiert'; END IF;
    -- gesperrt durch Einstellung
    PERFORM immo_setting_set('demo_allowed', 'false', NULL, NULL, CURRENT_DATE, 'Test');
    PERFORM pg_temp.expect_fail($q$SELECT immo_demo_create()$q$, 'IMMO_DEMO_NOT_ALLOWED');

    -- Selbstprüfung
    v := immo_platform_selfcheck();
    IF jsonb_array_length(v -> 'checks') < 6 THEN RAISE EXCEPTION 'Selbstprüfung: %', v; END IF;
    IF NOT (SELECT (e ->> 'ok')::boolean FROM jsonb_array_elements(v -> 'checks') e WHERE e ->> 'check' = 'sequences') THEN RAISE EXCEPTION 'Sequenzen: %', v; END IF;
    RAISE NOTICE 'OK 609-plattform-assistent';
END $$;
ROLLBACK;
