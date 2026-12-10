-- 683-vp5-rechte-geltungsbereich.sql: Gegenprüfung Paket 5, Prüf-Aktionen der API beachten den Geltungsbereich des Mitarbeiters (Eigentümer, Haus)
-- Fund: Lauf, Status und Bestätigung prüften nur das Recht an sich; Befunde fremder Eigentümer waren abrufbar. Frei erfundene Daten.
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
INSERT INTO api_functions_immo (function_name, name, min_role_code, writes, sort, is_system)
SELECT c.function_name, c.name, c.min_role_code, c.writes, c.sort, true FROM immo_platform_api_catalog() c ON CONFLICT (function_name) DO NOTHING;
CREATE FUNCTION immo_rule_v_always(p_id bigint, p_ctx jsonb) RETURNS jsonb LANGUAGE sql STABLE AS $f$
    SELECT jsonb_build_array(jsonb_build_object('message', 'Immer ein Warnbefund', 'fingerprint_parts', 'a'))
$f$;
DO $$
DECLARE
    v jsonb; v_pa integer; v_pb integer; v_oa integer; v_ob integer; v_ca integer; v_cb integer; v_ba integer; v_bb integer; v_e1 integer := 1119; v_e2 integer := 1120; v_f bigint;
BEGIN
    UPDATE compliance_rules_immo SET active = false WHERE code NOT LIKE 'V-%';
    INSERT INTO compliance_rules_immo (code, name, area_code, severity_code, applies_to_entity_type, rule_function, requires_reason, can_be_disabled, run_on_finalize, valid_from, is_system, status_code)
        VALUES ('V-ALWAYS', 'Immer', 'platform', 'warning', NULL, 'immo_rule_v_always', true, true, true, DATE '2020-01-01', false, 'verified');
    INSERT INTO parties_immo (party_type_code) VALUES ('company') RETURNING id INTO v_pa;
    INSERT INTO parties_immo (party_type_code) VALUES ('company') RETURNING id INTO v_pb;
    INSERT INTO owners_immo (party_id, short_name, valid_from) VALUES (v_pa, 'Eigentümer A', DATE '2020-01-01') RETURNING id INTO v_oa;
    INSERT INTO owners_immo (party_id, short_name, valid_from) VALUES (v_pb, 'Eigentümer B', DATE '2020-01-01') RETURNING id INTO v_ob;
    INSERT INTO contracts_immo (contract_type_code, owner_id, status_code, valid_from) VALUES ('lease_residential', v_oa, 'active', DATE '2020-01-01') RETURNING id INTO v_ca;
    INSERT INTO contracts_immo (contract_type_code, owner_id, status_code, valid_from) VALUES ('lease_residential', v_ob, 'active', DATE '2020-01-01') RETURNING id INTO v_cb;
    INSERT INTO buildings_immo (code, name, building_type_code, valid_from) VALUES ('VP5-A', 'Haus A', 'apartment_building', DATE '2020-01-01') RETURNING id INTO v_ba;
    INSERT INTO buildings_immo (code, name, building_type_code, valid_from) VALUES ('VP5-B', 'Haus B', 'apartment_building', DATE '2020-01-01') RETURNING id INTO v_bb;

    PERFORM immo_user_scope_save(v_e1, 'admin', NULL, NULL, NULL, DATE '2020-01-01', NULL);
    PERFORM set_config('oserp.employee_id', v_e1::text, true);
    PERFORM immo_user_scope_save(v_e2, 'manager', v_oa, NULL, NULL, DATE '2020-01-01', NULL);

    -- Mitarbeiter 2 darf nur Eigentümer A: eigener Vertrag ja, fremder nein (Lauf, Status)
    v := immo_api('immo_api_run_compliance', jsonb_build_object('entity_type', 'contract', 'entity_id', v_ca), v_e2);
    IF NOT (v ->> 'ok')::boolean THEN RAISE EXCEPTION 'eigener Vertrag: %', v; END IF;
    PERFORM pg_temp.expect_fail(format($q$SELECT immo_api('immo_api_run_compliance', '{"entity_type":"contract","entity_id":%s}'::jsonb, 1120)$q$, v_cb), 'IMMO_FORBIDDEN');
    PERFORM pg_temp.expect_fail(format($q$SELECT immo_api('immo_api_get_compliance_status', '{"entity_type":"contract","entity_id":%s}'::jsonb, 1120)$q$, v_cb), 'IMMO_FORBIDDEN');
    PERFORM pg_temp.expect_fail(format($q$SELECT immo_api('immo_api_run_compliance', '{"entity_type":"owner","entity_id":%s}'::jsonb, 1120)$q$, v_ob), 'IMMO_FORBIDDEN');
    -- Bestätigung: Befund am fremden Vertrag
    PERFORM immo_compliance_run('contract', v_cb, 'manual');
    SELECT id INTO v_f FROM compliance_findings_immo WHERE entity_type = 'contract' AND entity_id = v_cb AND rule_code = 'V-ALWAYS';
    IF v_f IS NULL THEN RAISE EXCEPTION 'kein Befund am fremden Vertrag'; END IF;
    PERFORM pg_temp.expect_fail(format($q$SELECT immo_api('immo_api_confirm_compliance_finding', '{"finding_id":%s,"reason":"Eine ausreichend lange Begründung"}'::jsonb, 1120)$q$, v_f), 'IMMO_FORBIDDEN');
    -- Administrator ohne Einschränkung darf beides
    v := immo_api('immo_api_get_compliance_status', jsonb_build_object('entity_type', 'contract', 'entity_id', v_cb), v_e1);
    IF NOT (v ->> 'ok')::boolean THEN RAISE EXCEPTION 'Administrator: %', v; END IF;
    v := immo_api('immo_api_confirm_compliance_finding', jsonb_build_object('finding_id', v_f, 'reason', 'Eine ausreichend lange Begründung'), v_e1);
    IF NOT (v ->> 'ok')::boolean THEN RAISE EXCEPTION 'Bestätigung Administrator: %', v; END IF;
    -- unbekannte Entität: definierter Fehler, nicht Rohfehler
    PERFORM pg_temp.expect_fail($q$SELECT immo_api('immo_api_run_compliance', '{"entity_type":"contract","entity_id":99999999}'::jsonb, 1120)$q$, 'IMMO_NOT_FOUND');
    PERFORM pg_temp.expect_fail($q$SELECT immo_api('immo_api_confirm_compliance_finding', '{"finding_id":99999999,"reason":"Eine ausreichend lange Begründung"}'::jsonb, 1120)$q$, 'IMMO_NOT_FOUND');
    -- Entität-Scope-Ableitung
    IF immo_entity_scope('contract', v_ca) <> jsonb_build_object('owner_id', v_oa) THEN RAISE EXCEPTION 'Scope Vertrag: %', immo_entity_scope('contract', v_ca); END IF;
    IF immo_entity_scope('building', v_bb) <> jsonb_build_object('building_id', v_bb) THEN RAISE EXCEPTION 'Scope Haus'; END IF;
    IF immo_entity_scope('gibt_es_nicht', 1) <> '{}'::jsonb OR immo_entity_scope(NULL, NULL) <> '{}'::jsonb THEN RAISE EXCEPTION 'Scope unbekannt'; END IF;
    RAISE NOTICE 'OK 683-vp5-rechte-geltungsbereich';
END
$$;
ROLLBACK;
