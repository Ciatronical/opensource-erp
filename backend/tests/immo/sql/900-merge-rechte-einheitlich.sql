-- 900-merge-rechte-einheitlich.sql: Zusammenführung, Sichtbarkeit (immo_owner_visible, immo_building_visible) und Plattform-Rechteprüfung (immo_user_can)
-- folgen derselben Regel: offener Mandant (keine Geltungsbereiche) = jeder angemeldete Mitarbeiter darf alles; sobald Geltungsbereiche
-- existieren, gilt nur noch der Geltungsbereich. Frei erfundene Daten.
\set VERBOSITY terse
BEGIN;
DO $$
DECLARE
    v_pa integer; v_pb integer; v_oa integer; v_ob integer; v_ba integer; v_bb integer; v_e_free integer := 1119; v_e_a integer := 1120; v_e_none integer := 1121;
    v_emp integer; v_o integer; v_b integer; v_vis boolean; v_can boolean; v_n integer := 0;
BEGIN
    DELETE FROM user_scopes_immo;
    DELETE FROM settings_immo WHERE setting_code = 'rights_enforced';
    INSERT INTO parties_immo (party_type_code) VALUES ('company') RETURNING id INTO v_pa;
    INSERT INTO parties_immo (party_type_code) VALUES ('company') RETURNING id INTO v_pb;
    INSERT INTO owners_immo (party_id, short_name, valid_from) VALUES (v_pa, 'Eigentümer A', DATE '2020-01-01') RETURNING id INTO v_oa;
    INSERT INTO owners_immo (party_id, short_name, valid_from) VALUES (v_pb, 'Eigentümer B', DATE '2020-01-01') RETURNING id INTO v_ob;
    INSERT INTO buildings_immo (code, name, building_type_code, valid_from) VALUES ('M2-A', 'Haus A', 'apartment_building', DATE '2020-01-01') RETURNING id INTO v_ba;
    INSERT INTO buildings_immo (code, name, building_type_code, valid_from) VALUES ('M2-B', 'Haus B', 'apartment_building', DATE '2020-01-01') RETURNING id INTO v_bb;
    INSERT INTO ownerships_immo (building_id, holder_owner_id, valid_from) VALUES (v_ba, v_oa, DATE '2020-01-01'), (v_bb, v_ob, DATE '2020-01-01');

    -- 1. offener Mandant: alle sehen alles, Rechteprüfung stimmt überein
    IF NOT immo_rights_open() THEN RAISE EXCEPTION 'Mandant müsste offen sein'; END IF;
    IF NOT immo_owner_visible(v_ob, v_e_none) OR NOT immo_building_visible(v_bb, v_e_none) OR NOT immo_user_can(v_e_none, 'contract.read', v_ob, v_bb) THEN
        RAISE EXCEPTION 'offener Mandant: Vollzugriff erwartet';
    END IF;

    -- 2. erste Zuordnung: Administrator ohne Einschränkung und Mitarbeiter 2 nur für Eigentümer A
    PERFORM immo_user_scope_save(v_e_free, 'admin', NULL, NULL, NULL, DATE '2020-01-01', NULL);
    PERFORM set_config('oserp.employee_id', v_e_free::text, true);
    PERFORM immo_user_scope_save(v_e_a, 'manager', v_oa, NULL, NULL, DATE '2020-01-01', NULL);
    IF immo_rights_open() THEN RAISE EXCEPTION 'Mandant darf nicht mehr offen sein'; END IF;

    -- 3. Mitarbeiter ohne Zuordnung sieht nichts (früher: alles, weil keine eigene Zeile) und darf nichts
    IF immo_owner_visible(v_oa, v_e_none) OR immo_building_visible(v_ba, v_e_none) OR immo_user_can(v_e_none, 'contract.read', v_oa, v_ba) THEN
        RAISE EXCEPTION 'Mitarbeiter ohne Geltungsbereich darf nichts sehen';
    END IF;
    -- 4. Mitarbeiter A: nur Eigentümer A und dessen Haus
    IF NOT immo_owner_visible(v_oa, v_e_a) OR immo_owner_visible(v_ob, v_e_a) OR NOT immo_building_visible(v_ba, v_e_a) OR immo_building_visible(v_bb, v_e_a) THEN
        RAISE EXCEPTION 'Mitarbeiter A sieht falsch';
    END IF;
    -- 5. Administrator ohne Einschränkung sieht alles
    IF NOT immo_owner_visible(v_ob, v_e_free) OR NOT immo_building_visible(v_bb, v_e_free) THEN RAISE EXCEPTION 'Administrator sieht nicht alles'; END IF;
    -- 6. Übereinstimmung mit der Rechteprüfung für alle Kombinationen (Lesen eines Vertrags im Geltungsbereich)
    FOREACH v_emp IN ARRAY ARRAY[v_e_free, v_e_a, v_e_none] LOOP
        FOREACH v_o IN ARRAY ARRAY[v_oa, v_ob] LOOP
            v_vis := immo_owner_visible(v_o, v_emp); v_can := immo_user_can(v_emp, 'contract.read', v_o, NULL);
            IF v_vis IS DISTINCT FROM v_can THEN RAISE EXCEPTION 'Eigentümer %, Mitarbeiter %: sichtbar % aber Recht %', v_o, v_emp, v_vis, v_can; END IF;
            v_n := v_n + 1;
        END LOOP;
        FOREACH v_b IN ARRAY ARRAY[v_ba, v_bb] LOOP
            v_vis := immo_building_visible(v_b, v_emp); v_can := immo_user_can(v_emp, 'contract.read', NULL, v_b);
            IF v_vis IS DISTINCT FROM v_can THEN RAISE EXCEPTION 'Haus %, Mitarbeiter %: sichtbar % aber Recht %', v_b, v_emp, v_vis, v_can; END IF;
            v_n := v_n + 1;
        END LOOP;
    END LOOP;
    -- 7. Wartung und Cron (kein Mitarbeiter): immer sichtbar
    IF NOT immo_owner_visible(v_ob, NULL) OR NOT immo_building_visible(v_bb, NULL) THEN RAISE EXCEPTION 'Ohne Mitarbeiter muss die Prüfung bestehen'; END IF;
    -- 8. Vorgangsmaschine nutzt dieselbe Regel
    IF immo_process_visible(v_oa, v_ba, v_e_none) OR NOT immo_process_visible(v_oa, v_ba, v_e_a) OR immo_process_visible(v_ob, v_bb, v_e_a) THEN RAISE EXCEPTION 'Vorgangsmaschine sieht anders'; END IF;
    RAISE NOTICE 'OK 900-merge-rechte-einheitlich (% Kombinationen)', v_n;
END $$;
ROLLBACK;
