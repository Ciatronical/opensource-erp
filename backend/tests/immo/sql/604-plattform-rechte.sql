-- 604-plattform-rechte.sql: Paket 5, Rechte (offener Mandant, Rollen, Geltungsbereiche, Aussperrschutz, Sichtbarkeit, Aktionen)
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
    v jsonb; v_e1 integer := 1119; v_e2 integer := 1120; v_e3 integer := 3920;
    v_party integer; v_o1 integer; v_o2 integer; v_plot integer; v_b1 integer; v_b2 integer; v_s integer;
BEGIN
    INSERT INTO parties_immo (party_type_code) VALUES ('company') RETURNING id INTO v_party;
    INSERT INTO owners_immo (party_id, short_name, valid_from) VALUES (v_party, 'Beispiel Eins', DATE '2020-01-01') RETURNING id INTO v_o1;
    INSERT INTO owners_immo (party_id, short_name, valid_from) VALUES (v_party, 'Beispiel Zwei', DATE '2020-01-01') RETURNING id INTO v_o2;
    INSERT INTO plots_immo (code, name, valid_from) VALUES ('P5-R1', 'Testgrundstück', DATE '2020-01-01') RETURNING id INTO v_plot;
    INSERT INTO buildings_immo (code, name, building_type_code, valid_from) VALUES ('P5-R1-H1', 'Haus 1', 'apartment_building', DATE '2020-01-01') RETURNING id INTO v_b1;
    INSERT INTO buildings_immo (code, name, building_type_code, valid_from) VALUES ('P5-R1-H2', 'Haus 2', 'apartment_building', DATE '2020-01-01') RETURNING id INTO v_b2;
    INSERT INTO plot_buildings_immo (plot_id, building_id, valid_from) VALUES (v_plot, v_b1, DATE '2020-01-01');
    INSERT INTO ownerships_immo (plot_id, holder_owner_id, valid_from) VALUES (v_plot, v_o1, DATE '2020-01-01');
    INSERT INTO ownerships_immo (building_id, holder_owner_id, valid_from) VALUES (v_b2, v_o2, DATE '2020-01-01');
    DELETE FROM user_scopes_immo;   -- Ausgangslage: frischer Mandant

    -- 1. Offener Mandant (keine Zeile, rights_enforced aus): jeder darf alles
    IF NOT immo_rights_open() THEN RAISE EXCEPTION 'Mandant nicht offen'; END IF;
    IF NOT immo_user_can(v_e1, 'settlement.finalize') OR NOT immo_user_can('roles.manage', v_e2) THEN RAISE EXCEPTION 'offener Mandant: kein Vollzugriff'; END IF;
    IF immo_user_can(v_e1, 'gibt.es.nicht') AND NOT immo_rights_open() THEN RAISE EXCEPTION 'unbekannte Aktion'; END IF;
    v := immo_my_permissions(v_e1);
    IF NOT (v ->> 'rights_open')::boolean OR jsonb_array_length(v -> 'actions') <> (SELECT count(*) FROM permission_actions_immo WHERE active) THEN RAISE EXCEPTION 'getMyPermissions offen: %', v; END IF;
    PERFORM immo_require(v_e1, 'settlement.finalize');

    -- 2. Erste Zeile: nur uneingeschränkter Administrator, dem Anlegenden selbst (Aussperrschutz)
    PERFORM set_config('oserp.employee_id', v_e1::text, true);
    PERFORM pg_temp.expect_fail(format($q$SELECT immo_user_scope_save(%s, 'clerk', NULL, NULL, NULL, DATE '2020-01-01', NULL)$q$, v_e1), 'IMMO_FIRST_SCOPE');
    PERFORM pg_temp.expect_fail(format($q$SELECT immo_user_scope_save(%s, 'admin', %s, NULL, NULL, DATE '2020-01-01', NULL)$q$, v_e1, v_o1), 'IMMO_FIRST_SCOPE');
    PERFORM pg_temp.expect_fail(format($q$SELECT immo_user_scope_save(%s, 'admin', NULL, NULL, NULL, DATE '2020-01-01', NULL)$q$, v_e2), 'IMMO_FIRST_SCOPE');
    v := immo_user_scope_save(v_e1, 'admin', NULL, NULL, NULL, DATE '2020-01-01', NULL);
    v_s := (v ->> 'id')::integer;
    IF immo_rights_open() THEN RAISE EXCEPTION 'Mandant bleibt offen'; END IF;

    -- 3. Jetzt zählt die Mandantenregel: Mitarbeiter ohne Zeile dürfen nichts
    IF NOT immo_user_can(v_e1, 'settlement.finalize') THEN RAISE EXCEPTION 'Administrator darf nicht'; END IF;
    IF immo_user_can(v_e2, 'masterdata.read') THEN RAISE EXCEPTION 'Mitarbeiter ohne Zuordnung darf lesen'; END IF;
    PERFORM set_config('oserp.employee_id', v_e2::text, true);
    PERFORM pg_temp.expect_fail($q$SELECT immo_require('masterdata.read')$q$, 'IMMO_FORBIDDEN');
    PERFORM pg_temp.expect_fail($q$SELECT immo_require_global('audit.read')$q$, 'IMMO_FORBIDDEN');
    IF jsonb_array_length((immo_my_permissions(v_e2)) -> 'actions') <> 0 THEN RAISE EXCEPTION 'getMyPermissions ohne Zuordnung'; END IF;
    PERFORM set_config('oserp.employee_id', v_e1::text, true);

    -- 4. Rollen: Systemrollen fest, eigene Rolle anlegen
    PERFORM pg_temp.expect_fail($q$SELECT immo_role_permissions_save('clerk', ARRAY['masterdata.read'])$q$, 'IMMO_SYSTEM_ROW');
    PERFORM pg_temp.expect_fail($q$SELECT immo_role_permissions_save('meine_rolle', ARRAY['masterdata.read'])$q$, 'IMMO_NOT_FOUND');
    PERFORM pg_temp.expect_fail($q$SELECT immo_role_permissions_save('meine_rolle', ARRAY['gibt.es.nicht'], 'Meine Rolle')$q$, 'IMMO_ACTION_UNKNOWN');
    v := immo_role_permissions_save('meine_rolle', ARRAY['masterdata.read', 'contract.read', 'settlement.read'], 'Meine Rolle');
    IF jsonb_array_length(v -> 'actions') <> 3 THEN RAISE EXCEPTION 'Rolle: %', v; END IF;
    v := immo_role_permissions_save('meine_rolle', ARRAY['masterdata.read', 'document.read']);
    IF (SELECT count(*) FROM role_permissions_immo WHERE role_code = 'meine_rolle') <> 2 THEN RAISE EXCEPTION 'Rolle ersetzen'; END IF;
    IF NOT EXISTS (SELECT 1 FROM jsonb_array_elements(immo_roles_list()) r WHERE r ->> 'code' = 'meine_rolle' AND NOT (r ->> 'is_system')::boolean) THEN RAISE EXCEPTION 'Rollenliste'; END IF;
    IF jsonb_array_length((SELECT r -> 'actions' FROM jsonb_array_elements(immo_roles_list()) r WHERE r ->> 'code' = 'admin')) <> (SELECT count(*) FROM permission_actions_immo) THEN RAISE EXCEPTION 'Admin hat nicht alle Aktionen'; END IF;

    -- 5. Geltungsbereiche: Eigentümer, Grundstück, Haus, Zeitraum
    PERFORM immo_user_scope_save(v_e2, 'manager', v_o1, NULL, NULL, DATE '2020-01-01', NULL);
    PERFORM immo_user_scope_save(v_e3, 'meine_rolle', NULL, NULL, v_b2, DATE '2020-01-01', NULL);
    IF NOT immo_user_can(v_e2, 'contract.write', v_o1) THEN RAISE EXCEPTION 'Verwalter Eigentümer 1 darf nicht'; END IF;
    IF immo_user_can(v_e2, 'contract.write', v_o2) THEN RAISE EXCEPTION 'Verwalter Eigentümer 1 darf Eigentümer 2'; END IF;
    IF NOT immo_user_can(v_e2, 'contract.write', NULL, v_b1) THEN RAISE EXCEPTION 'Haus 1 gehört über das Grundstück zu Eigentümer 1'; END IF;
    IF immo_user_can(v_e2, 'contract.write', NULL, v_b2) THEN RAISE EXCEPTION 'Haus 2 gehört Eigentümer 2'; END IF;
    IF NOT immo_user_can(v_e2, 'contract.write', NULL, NULL, v_plot) THEN RAISE EXCEPTION 'Grundstück von Eigentümer 1'; END IF;
    IF immo_user_can(v_e2, 'settlement.reopen', v_o1) AND NOT EXISTS (SELECT 1 FROM role_permissions_immo WHERE role_code = 'manager' AND action_code = 'settlement.reopen') THEN RAISE EXCEPTION 'Rolle ohne Aktion'; END IF;
    IF immo_user_can(v_e2, 'roles.manage', v_o1) THEN RAISE EXCEPTION 'Verwalter darf Rollen pflegen'; END IF;
    -- Aktion ohne Bezug: irgendwo berechtigt; Rolle ohne die Aktion: nein
    IF NOT immo_user_can(v_e2, 'contract.write') THEN RAISE EXCEPTION 'irgendwo berechtigt'; END IF;
    IF NOT immo_user_can(v_e3, 'masterdata.read', NULL, v_b2) OR immo_user_can(v_e3, 'masterdata.read', NULL, v_b1) THEN RAISE EXCEPTION 'Hausbereich'; END IF;
    IF immo_user_can(v_e3, 'masterdata.write', NULL, v_b2) THEN RAISE EXCEPTION 'eigene Rolle ohne Schreibrecht'; END IF;
    -- Eigentümer 1 gilt für Haus 1 nur im gültigen Zeitraum
    UPDATE user_scopes_immo SET valid_to = CURRENT_DATE - 1 WHERE employee_id = v_e2;
    IF immo_user_can(v_e2, 'contract.write', v_o1) THEN RAISE EXCEPTION 'abgelaufene Zuordnung gilt noch'; END IF;
    IF immo_rights_open() THEN RAISE EXCEPTION 'abgelaufene Zeilen öffnen den Mandanten'; END IF;
    UPDATE user_scopes_immo SET valid_to = NULL WHERE employee_id = v_e2;
    -- Portalrollen haben keine Rechte
    UPDATE module_roles_immo SET active = true WHERE code = 'tenant_portal';
    INSERT INTO role_permissions_immo (role_code, action_code) VALUES ('tenant_portal', 'masterdata.read');
    INSERT INTO user_scopes_immo (employee_id, role_code, valid_from) VALUES (1123, 'tenant_portal', DATE '2020-01-01');
    IF immo_user_can(1123, 'masterdata.read') THEN RAISE EXCEPTION 'Portalrolle hat Rechte'; END IF;

    -- 6. Sichtbarkeit und Zuordnungspflege
    PERFORM pg_temp.expect_fail($q$SELECT immo_user_scope_save(999999, 'admin', NULL, NULL, NULL, CURRENT_DATE, NULL)$q$, 'IMMO_NOT_FOUND');
    PERFORM pg_temp.expect_fail(format($q$SELECT immo_user_scope_save(%s, 'gibt_es_nicht', NULL, NULL, NULL, CURRENT_DATE, NULL)$q$, v_e2), 'IMMO_ROLE_UNKNOWN');
    PERFORM pg_temp.expect_fail(format($q$SELECT immo_user_scope_save(%s, 'admin', %s, %s, NULL, CURRENT_DATE, NULL)$q$, v_e2, v_o1, v_plot), 'IMMO_SCOPE');
    IF jsonb_array_length(immo_user_scope_list(v_e2)) <> 1 THEN RAISE EXCEPTION 'Zuordnungsliste'; END IF;
    v := immo_user_scope_save(v_e2, 'clerk', v_o1, NULL, NULL, DATE '2020-01-01', NULL, (immo_user_scope_list(v_e2) -> 0 ->> 'id')::integer);
    IF (SELECT role_code FROM user_scopes_immo WHERE employee_id = v_e2 AND owner_id = v_o1) <> 'clerk' THEN RAISE EXCEPTION 'Zuordnung ändern'; END IF;

    -- 7. Letzte Administratorzeile nicht löschbar, solange andere Zeilen bestehen
    PERFORM pg_temp.expect_fail(format($q$SELECT immo_user_scope_delete(%s)$q$, v_s), 'IMMO_LAST_ADMIN');
    PERFORM pg_temp.expect_fail(format($q$SELECT immo_user_scope_save(%s, 'readonly', NULL, NULL, NULL, DATE '2020-01-01', NULL, %s)$q$, v_e1, v_s), 'IMMO_LAST_ADMIN');
    -- Notzugang: gibt es keinen uneingeschränkten Administrator mehr (Altbestand), darf jeder Rollen pflegen
    ALTER TABLE user_scopes_immo DISABLE TRIGGER USER;
    UPDATE user_scopes_immo SET valid_to = CURRENT_DATE - 1 WHERE id = v_s;
    ALTER TABLE user_scopes_immo ENABLE TRIGGER USER;
    IF NOT immo_user_can(v_e2, 'roles.manage') THEN RAISE EXCEPTION 'Notzugang fehlt'; END IF;
    IF immo_user_can(v_e2, 'settlement.finalize') THEN RAISE EXCEPTION 'Notzugang zu weit'; END IF;
    UPDATE user_scopes_immo SET valid_to = NULL WHERE id = v_s;

    -- 8. Sensible Aktion wird protokolliert (einmal je Transaktion)
    PERFORM immo_require(v_e1, 'settlement.finalize');
    PERFORM immo_require(v_e1, 'settlement.finalize');
    IF (SELECT count(*) FROM audit_logs_immo WHERE action_code = 'read_sensitive' AND reason = 'settlement.finalize' AND employee_id = v_e1) <> 1 THEN
        RAISE EXCEPTION 'read_sensitive nicht genau einmal';
    END IF;
    PERFORM immo_require(v_e1, 'masterdata.read');
    IF EXISTS (SELECT 1 FROM audit_logs_immo WHERE action_code = 'read_sensitive' AND reason = 'masterdata.read') THEN RAISE EXCEPTION 'unsensible Aktion protokolliert'; END IF;

    -- 9. Löschen der Zeile eines normalen Mitarbeiters
    v := immo_user_scope_delete((immo_user_scope_list(v_e3) -> 0 ->> 'id')::integer);
    IF jsonb_array_length(immo_user_scope_list(v_e3)) <> 0 THEN RAISE EXCEPTION 'Zuordnung löschen'; END IF;

    -- 10. rights_enforced erzwingt die Prüfung auch ohne Zeilen
    DELETE FROM user_scopes_immo;
    IF NOT immo_rights_open() THEN RAISE EXCEPTION 'leer: offen'; END IF;
    PERFORM immo_setting_set('rights_enforced', 'true', NULL, NULL, CURRENT_DATE, NULL);
    IF immo_rights_open() THEN RAISE EXCEPTION 'rights_enforced ignoriert'; END IF;
    IF immo_user_can(v_e1, 'masterdata.read') THEN RAISE EXCEPTION 'ohne Zeile mit rights_enforced darf niemand lesen'; END IF;
    IF NOT immo_user_can(v_e1, 'roles.manage') THEN RAISE EXCEPTION 'Notzugang bei rights_enforced fehlt'; END IF;
    -- Wartung ohne Benutzerkennung (Update, Cron) wird nicht ausgesperrt
    PERFORM set_config('oserp.employee_id', '', true);
    IF NOT immo_user_can('masterdata.read') THEN RAISE EXCEPTION 'Systemkontext ausgesperrt'; END IF;
    PERFORM pg_temp.expect_fail($q$SELECT immo_require_user()$q$, 'IMMO_FORBIDDEN');

    RAISE NOTICE 'OK 604-plattform-rechte';
END
$$;
ROLLBACK;
