\set VERBOSITY terse
-- Gegenprüfung der Vorgangsmaschine (Kürzel vgap): harte Tests mit eigenen Wegwerf-Vorlagen
-- parallele Schritte, Abbruch des Unter-Vorgangs, Signal vor dem Warten, Fristen auf Wochenende und Feiertag,
-- Überspringen ohne Begründung, doppeltes Erledigen, neue Vorlagenfassung bei laufenden Vorgängen,
-- zwei Vorgänge am selben Vertrag, Benutzer ohne Sicht auf das Objekt.
BEGIN;
CREATE FUNCTION pg_temp.expect_fail(p_sql text, p_fragment text DEFAULT NULL) RETURNS void LANGUAGE plpgsql AS $f$
BEGIN
    EXECUTE p_sql;
    RAISE EXCEPTION 'Fehler erwartet, aber nicht aufgetreten: %', left(p_sql, 100);
EXCEPTION WHEN OTHERS THEN
    IF SQLERRM LIKE 'Fehler erwartet%' THEN RAISE; END IF;
    IF p_fragment IS NOT NULL AND SQLERRM NOT LIKE '%' || p_fragment || '%' THEN
        RAISE EXCEPTION 'falscher Fehler (erwartet %): %', p_fragment, SQLERRM;
    END IF;
END $f$;
CREATE FUNCTION pg_temp.assert_eq(p_name text, p_actual anyelement, p_expected anyelement) RETURNS void LANGUAGE plpgsql AS $f$
BEGIN
    IF p_actual IS DISTINCT FROM p_expected THEN RAISE EXCEPTION '% : erwartet %, erhalten %', p_name, p_expected, p_actual; END IF;
END $f$;
CREATE FUNCTION pg_temp.st(p_process bigint, p_step text) RETURNS text LANGUAGE sql AS $f$
    SELECT status_code FROM process_step_instances_immo WHERE process_id = p_process AND code = p_step AND is_current
$f$;
CREATE FUNCTION pg_temp.pst(p_process bigint) RETURNS text LANGUAGE sql AS $f$
    SELECT status_code || '/' || COALESCE(result_code, '-') FROM processes_immo WHERE id = p_process
$f$;
CREATE FUNCTION pg_temp.go(p_process bigint, p_step text, p_decision text DEFAULT NULL, p_result jsonb DEFAULT NULL) RETURNS void LANGUAGE plpgsql AS $f$
BEGIN
    PERFORM immo_process_complete_step(p_process, p_step, NULL, p_result, p_decision);
END $f$;
-- Vorlage anlegen: Schritte als Text "code:art:voraussetzungen(komma)" je Zeile
CREATE FUNCTION pg_temp.tpl(p_code text, p_version integer, p_steps text[], p_published boolean DEFAULT true, p_from date DEFAULT CURRENT_DATE) RETURNS void LANGUAGE plpgsql AS $f$
DECLARE s text; n integer := 0; a text[];
BEGIN
    INSERT INTO process_templates_immo (code, version, name, area_code, is_published, valid_from)
    VALUES (p_code, p_version, 'Test ' || p_code, 'tenancy', p_published, p_from);
    FOREACH s IN ARRAY p_steps LOOP
        n := n + 1;
        a := string_to_array(s, ':');
        INSERT INTO process_template_steps_immo (template_code, template_version, step_no, code, name, step_kind_code, depends_on, wait_event_code)
        VALUES (p_code, p_version, n, a[1], 'Schritt ' || a[1], a[2],
                CASE WHEN COALESCE(a[3], '') = '' THEN NULL ELSE string_to_array(a[3], ',') END,
                NULLIF(a[4], ''));
    END LOOP;
END $f$;

-- Bestand (frei erfunden)
INSERT INTO parties_immo (id,party_type_code) VALUES (99001,'natural_person');
INSERT INTO party_names_immo (party_id,name_kind_code,name,valid_from) VALUES (99001,'legal','Max Mustermann','2000-01-01');
INSERT INTO owners_immo (id,party_id,short_name,valid_from) VALUES (99001,99001,'Verwaltung Mustermann','2000-01-01'),(99002,99001,'Zweite Verwaltung','2000-01-01');
INSERT INTO plots_immo (id,code,name,valid_from) VALUES (99001,'P99','Musterweg 2','2000-01-01');
INSERT INTO buildings_immo (id,code,name,building_type_code,valid_from) VALUES (99001,'B99','Haus Musterweg 2','mixed_use','2000-01-01');
INSERT INTO plot_buildings_immo (plot_id,building_id,is_main,valid_from) VALUES (99001,99001,true,'2000-01-01');
INSERT INTO ownerships_immo (plot_id,holder_owner_id,valid_from) VALUES (99001,99001,'2000-01-01');
INSERT INTO units_immo (id,building_id,unit_no,name,unit_type_code,valid_from) VALUES (99011,99001,'1','Wohnung 1','apartment','2000-01-01');
INSERT INTO contracts_immo (id,contract_type_code,owner_id,status_code,valid_from) VALUES (99021,'lease_residential',99001,'active','2020-01-01');
INSERT INTO contract_objects_immo (contract_id,unit_id,object_role_code,valid_from) VALUES (99021,99011,'main','2020-01-01');
-- Benutzer 990001 sieht nur Eigentümer 99002, 990002 nur Eigentümer 99001, 990003 ist unbeschränkt
INSERT INTO user_scopes_immo (employee_id, role_code, owner_id, valid_from) VALUES (990001, 'clerk', 99002, '2020-01-01'), (990002, 'clerk', 99001, '2020-01-01');

-- Test-Vorlagen
SELECT pg_temp.tpl('vgap_par', 1, ARRAY['a:input', 'b:input:a', 'c:input:a', 'd:input:b,c', 'e:input:a']);
UPDATE process_template_steps_immo SET is_mandatory = false WHERE template_code = 'vgap_par' AND code = 'e';
SELECT pg_temp.tpl('vgap_child', 1, ARRAY['k1:input', 'k2:input:k1']);
SELECT pg_temp.tpl('vgap_parent', 1, ARRAY['p1:input', 's:sub_process:p1', 'after:input:s']);
UPDATE process_template_steps_immo SET sub_template_code = 'vgap_child', on_child_result = '{"rejected": "@cancel:rejected"}' WHERE template_code = 'vgap_parent' AND code = 's';
SELECT pg_temp.tpl('vgap_parent_plain', 1, ARRAY['p1:input', 's:sub_process:p1', 'after:input:s']);
UPDATE process_template_steps_immo SET sub_template_code = 'vgap_child' WHERE template_code = 'vgap_parent_plain' AND code = 's';
SELECT pg_temp.tpl('vgap_wait', 1, ARRAY['a:input', 'w:wait_external:a:vgap.event', 'z:input:w']);
SELECT pg_temp.tpl('vgap_ver', 1, ARRAY['a:input', 'b:input:a']);
SELECT pg_temp.tpl('vgap_auto', 1, ARRAY['a:input', 's1:sub_process:a', 's2:sub_process:s1', 'z:input:s2']);
UPDATE process_template_steps_immo SET sub_template_code = 'vgap_child', auto_start_sub = true WHERE template_code = 'vgap_auto' AND code IN ('s1', 's2');
UPDATE process_template_steps_immo SET target_entity = '{"path": "s1.result.child_contract_id", "type": "contract"}' WHERE template_code = 'vgap_auto' AND code = 's2';
SELECT pg_temp.tpl('vgap_gate', 1, ARRAY['a:input', 'g:deadline:a', 'h:deadline:a', 'z:input:g,h']);
UPDATE process_template_steps_immo SET is_gate = true, deadline_anchor = 'a.result.on', deadline_rule_code = 'bgb_548_6m' WHERE template_code = 'vgap_gate' AND code = 'g';
UPDATE process_template_steps_immo SET is_gate = false, deadline_anchor = 'a.result.on', deadline_offset_days = 3 WHERE template_code = 'vgap_gate' AND code = 'h';
SELECT pg_temp.tpl('vgap_dec', 1, ARRAY['pick:decision', 'x:input:pick', 'y:input:pick']);
UPDATE process_template_steps_immo SET next_rules = '{"stop": "@end:not_needed"}' WHERE template_code = 'vgap_dec' AND code = 'pick';
UPDATE process_template_steps_immo SET applies_when = '{"path": "pick.decision", "op": "eq", "value": "x"}' WHERE template_code = 'vgap_dec' AND code = 'x';
UPDATE process_template_steps_immo SET applies_when = '{"path": "pick.decision", "op": "in", "value": ["y", "y2"]}' WHERE template_code = 'vgap_dec' AND code = 'y';

DO $$
DECLARE p bigint; q bigint; c bigint; r bigint; res jsonb; v_n integer; d date;
BEGIN
    -- 1. Parallele Schritte: b und c hängen an a, d braucht beide, e ist freiwillig
    p := immo_process_start('vgap_par', 'contract', 99021, 99001);
    PERFORM pg_temp.assert_eq('a offen', pg_temp.st(p, 'a'), 'open');
    PERFORM pg_temp.expect_fail(format('SELECT immo_process_complete_step(%s, ''b'')', p), 'PROCESS_DEPS_OPEN');
    PERFORM pg_temp.go(p, 'a');
    PERFORM pg_temp.go(p, 'c');                              -- Reihenfolge der Zweige ist frei
    PERFORM pg_temp.expect_fail(format('SELECT immo_process_complete_step(%s, ''d'')', p), 'PROCESS_DEPS_OPEN');
    PERFORM pg_temp.assert_eq('Vorgang läuft', pg_temp.pst(p), 'open/-');
    PERFORM pg_temp.go(p, 'b');
    PERFORM pg_temp.go(p, 'd');
    -- freiwilliger Schritt e ist noch offen und hält den Vorgang nicht auf
    PERFORM pg_temp.assert_eq('Pflichtschritte fertig = Vorgang fertig', pg_temp.pst(p), 'done/completed');
    PERFORM pg_temp.assert_eq('freiwilliger Schritt entfällt beim Abschluss', pg_temp.st(p, 'e'), 'not_applicable');
    PERFORM pg_temp.assert_eq('Fortschritt 100 %', (SELECT percent_done FROM immo_process_progress_v WHERE process_id = p), 100::numeric);

    -- 2. Unter-Vorgang bricht ab
    -- 2a. mit Abbildung {"rejected": "@cancel:rejected"}: der Elternvorgang wird mit abgebrochen
    p := immo_process_start('vgap_parent', 'contract', 99021, 99001);
    PERFORM pg_temp.go(p, 'p1');
    c := (SELECT id FROM processes_immo WHERE parent_process_id = p);
    IF c IS NULL THEN c := immo_process_start_sub(p, 's'); END IF;
    PERFORM pg_temp.assert_eq('Kind läuft', (SELECT status_code FROM processes_immo WHERE id = c), 'open');
    PERFORM pg_temp.expect_fail(format('SELECT immo_process_complete_step(%s, ''s'')', p), 'PROCESS_CHILD_RUNNING');
    PERFORM immo_process_cancel(c, 'Kind abgebrochen', 'rejected');
    PERFORM pg_temp.assert_eq('Eltern mit abgebrochen', pg_temp.pst(p), 'cancelled/rejected');
    PERFORM pg_temp.assert_eq('Folgeschritt abgebrochen', pg_temp.st(p, 'after'), 'cancelled');
    PERFORM pg_temp.assert_eq('keine offenen Schritte mehr', (SELECT count(*)::int FROM process_step_instances_immo WHERE process_id = p AND status_code IN ('open', 'waiting', 'in_progress', 'blocked')), 0);
    -- 2b. ohne Abbildung: der Elternschritt endet, das Ergebnis des Kindes steht im Kontext (Entscheidung liegt beim Folgeschritt)
    p := immo_process_start('vgap_parent_plain', 'contract', 99021, 99001);
    PERFORM pg_temp.go(p, 'p1');
    c := (SELECT id FROM processes_immo WHERE parent_process_id = p);
    IF c IS NULL THEN c := immo_process_start_sub(p, 's'); END IF;
    PERFORM immo_process_cancel(c, 'Kind abgebrochen', 'rejected');
    PERFORM pg_temp.assert_eq('Eltern läuft weiter', pg_temp.pst(p), 'open/-');
    PERFORM pg_temp.assert_eq('Ergebnis des Kindes im Kontext', (SELECT context #>> '{s,result,child_result}' FROM processes_immo WHERE id = p), 'rejected');
    -- 2c. Eltern bricht ab: Kind und dessen Schritte werden mitgenommen, keine Endlosschleife
    p := immo_process_start('vgap_parent_plain', 'contract', 99021, 99001);
    PERFORM pg_temp.go(p, 'p1');
    c := (SELECT id FROM processes_immo WHERE parent_process_id = p);
    IF c IS NULL THEN c := immo_process_start_sub(p, 's'); END IF;
    PERFORM pg_temp.go(c, 'k1');
    PERFORM immo_process_cancel(p, 'Elternvorgang hinfällig', 'rejected');
    PERFORM pg_temp.assert_eq('Kind mit abgebrochen', pg_temp.pst(c), 'cancelled/rejected');
    PERFORM pg_temp.assert_eq('Schritt des Kindes abgebrochen', pg_temp.st(c, 'k2'), 'cancelled');
    -- 2d. Kind regulär fertig: Elternschritt erledigt
    p := immo_process_start('vgap_parent_plain', 'contract', 99021, 99001);
    PERFORM pg_temp.go(p, 'p1');
    c := (SELECT id FROM processes_immo WHERE parent_process_id = p);
    IF c IS NULL THEN c := immo_process_start_sub(p, 's'); END IF;
    PERFORM pg_temp.go(c, 'k1'); PERFORM pg_temp.go(c, 'k2');
    PERFORM pg_temp.assert_eq('Elternschritt erledigt', pg_temp.st(p, 's'), 'done');
    PERFORM pg_temp.assert_eq('Ergebnis completed', (SELECT context #>> '{s,result,child_result}' FROM processes_immo WHERE id = p), 'completed');
    PERFORM pg_temp.go(p, 'after');
    PERFORM pg_temp.assert_eq('Eltern fertig', pg_temp.pst(p), 'done/completed');

    -- 3. Signal trifft vor dem Warten ein
    p := immo_process_start('vgap_wait', 'contract', 99021, 99001);
    PERFORM pg_temp.assert_eq('Signal vor dem Schritt', immo_process_signal('vgap.event', 'contract', 99021, '{"x": 1}'::jsonb), 1);
    PERFORM pg_temp.assert_eq('Schritt wartet noch nicht (a offen)', pg_temp.st(p, 'w'), 'open');
    PERFORM pg_temp.go(p, 'a');
    PERFORM pg_temp.assert_eq('gespeichertes Signal weckt sofort', pg_temp.st(p, 'w'), 'done');
    PERFORM pg_temp.assert_eq('Nutzlast im Ergebnis', (SELECT result ->> 'x' FROM process_step_instances_immo WHERE process_id = p AND code = 'w'), '1');
    PERFORM pg_temp.go(p, 'z');
    PERFORM pg_temp.assert_eq('Vorgang fertig', pg_temp.pst(p), 'done/completed');
    -- Signal nach dem Warten, zweites Signal ist harmlos, fremdes Objekt und unbekanntes Ereignis wecken nichts
    p := immo_process_start('vgap_wait', 'contract', 99021, 99001);
    PERFORM pg_temp.go(p, 'a');
    PERFORM pg_temp.assert_eq('wartet', pg_temp.st(p, 'w'), 'waiting');
    PERFORM pg_temp.assert_eq('anderes Objekt', immo_process_signal('vgap.event', 'contract', 99999), 0);
    PERFORM pg_temp.assert_eq('anderes Ereignis', immo_process_signal('vgap.anderes', 'contract', 99021), 0);
    PERFORM pg_temp.assert_eq('wartet weiter', pg_temp.st(p, 'w'), 'waiting');
    PERFORM immo_process_signal('vgap.event', 'contract', 99021);
    PERFORM pg_temp.assert_eq('geweckt', pg_temp.st(p, 'w'), 'done');
    PERFORM immo_process_signal('vgap.event', 'contract', 99021);   -- Vorgang noch aktiv, Schritt schon erledigt: kein Fehler, kein Rückschritt
    PERFORM pg_temp.assert_eq('bleibt erledigt', pg_temp.st(p, 'w'), 'done');
    -- Wiederholen des Wartens: das alte Signal darf die neue Runde nicht sofort wecken
    PERFORM immo_process_repeat_step(p, 'a', 'Neue Runde, Ereignis erneut abwarten');
    PERFORM pg_temp.go(p, 'a');
    PERFORM pg_temp.assert_eq('neue Runde wartet auf neues Signal', pg_temp.st(p, 'w'), 'waiting');
    -- Signal zu beendetem Vorgang: nichts zu wecken
    PERFORM immo_process_cancel(p, 'Test beendet', 'rejected');
    PERFORM pg_temp.assert_eq('beendeter Vorgang', immo_process_signal('vgap.event', 'contract', 99021), 0);

    -- 4. Fristen: Sonnabend, Sonntag, Feiertag, Monatsende (§§ 187 bis 193 BGB)
    -- 31.08.2025 + 6 Monate = 28.02.2026 (Sonnabend) -> Montag 02.03.2026
    PERFORM pg_temp.assert_eq('§ 188 Abs. 3 + § 193', immo_deadline_compute(DATE '2025-08-31', 'bgb_548_6m'), DATE '2026-03-02');
    -- 15.01.2026 + 6 Monate = 15.07.2026 (Mittwoch): unverändert
    PERFORM pg_temp.assert_eq('Werktag bleibt', immo_deadline_compute(DATE '2026-01-15', 'bgb_548_6m'), DATE '2026-07-15');
    -- Zustimmungsfrist: Zugang 15.01.2026 -> Ablauf des zweiten Folgemonats = 31.03.2026 (Dienstag)
    PERFORM pg_temp.assert_eq('§ 558b Abs. 2', immo_deadline_compute(DATE '2026-01-15', 'bgb_558b_consent'), DATE '2026-03-31');
    -- Zugang 30.12.2025 -> 28.02.2026 (Sonnabend) -> 02.03.2026
    PERFORM pg_temp.assert_eq('Monatsende auf Sonnabend', immo_deadline_compute(DATE '2025-12-31', 'bgb_558b_consent'), DATE '2026-03-02');
    -- Beginn des dritten Monats: kein Verschieben (Beginn ist keine Frist, die endet), 01.04.2026 ist Mittwoch
    PERFORM pg_temp.assert_eq('Beginn des Monats', immo_deadline_compute(DATE '2026-01-15', 'bgb_558b_effective'), DATE '2026-04-01');
    -- 7.12.2026 + 14 Tage = 21.12.2026 (Montag); 11.12.2026 + 14 = 25.12.2026 (1. Weihnachtstag) -> Montag 28.12.2026
    PERFORM pg_temp.assert_eq('Feiertag und Wochenende', immo_deadline_compute(DATE '2026-12-11', 'bmg_19_confirmation'), DATE '2026-12-28');
    PERFORM pg_temp.assert_eq('Werktag', immo_deadline_compute(DATE '2026-12-07', 'bmg_19_confirmation'), DATE '2026-12-21');
    -- Schaltjahr: 29.02.2020 + 6 Jahre = 28.02.2026 (Sonnabend); die Eichfrist verschiebt nicht (Regel ohne § 193)
    PERFORM pg_temp.assert_eq('Schalttag', immo_deadline_compute(DATE '2020-02-29', 'meter_calibration_6y'), DATE '2026-02-28');
    -- Karfreitag 2026-04-03: Anker 20.03.2026 + 14 Tage = 03.04.2026 -> Ostermontag 06.04. ist auch Feiertag -> Dienstag 07.04.2026
    PERFORM pg_temp.assert_eq('Ostern', immo_deadline_compute(DATE '2026-03-20', 'bmg_19_confirmation'), DATE '2026-04-07');
    -- Werktagsfristen (Eigenregel): zwei Werktage ab Donnerstag 24.12.2026 -> 25. und 26. Feiertag, 27. Sonntag -> 28. und 29. = Dienstag 29.12.
    INSERT INTO deadline_rules_immo (code, name, unit_code, amount, end_mode_code, shift_to_workday) VALUES ('vgap_2wd', 'Zwei Werktage', 'workday', 2, 'exact', true);
    PERFORM pg_temp.assert_eq('Werktage über Feiertage', immo_deadline_compute(DATE '2026-12-24', 'vgap_2wd'), DATE '2026-12-29');
    PERFORM pg_temp.assert_eq('ohne Anker keine Frist', immo_deadline_compute(NULL, 'vgap_2wd'), NULL::date);
    PERFORM pg_temp.expect_fail('SELECT immo_deadline_compute(DATE ''2026-01-01'', ''gibt_es_nicht'')', 'PROCESS_RULE_UNKNOWN');
    -- Gebietsfeiertag: Ostersonntag im Gebiet DE-BB ist ohnehin Sonntag; Reformationstag Brandenburg 31.10.2026 (Sonnabend) prüft die Gebietskette
    INSERT INTO public_holidays_immo (region_code, holiday_date, name) VALUES ('DE-BB', DATE '2026-11-02', 'Testfeiertag Brandenburg');
    PERFORM pg_temp.assert_eq('Gebietsfeiertag zählt im Gebiet', immo_is_workday(DATE '2026-11-02', 'DE-BB'), false);
    PERFORM pg_temp.assert_eq('Kürzel BB wird aufgelöst', immo_is_workday(DATE '2026-11-02', 'BB'), false);
    PERFORM pg_temp.assert_eq('Gebietsfeiertag zählt anderswo nicht', immo_is_workday(DATE '2026-11-02', 'DE-BE'), true);
    PERFORM pg_temp.assert_eq('ohne Gebiet nur bundesweit', immo_is_workday(DATE '2026-11-02'), true);
    PERFORM pg_temp.assert_eq('Sonnabend als Werktag auf Wunsch', immo_is_workday(DATE '2026-11-07', NULL, true), true);
    PERFORM pg_temp.assert_eq('Sonnabend sonst nicht', immo_is_workday(DATE '2026-11-07'), false);

    -- 5. Überspringen: ohne Begründung nie, auch nicht mit Leerraum; Zustand bleibt unverändert
    p := immo_process_start('vgap_par', 'contract', 99021, 99001);
    PERFORM pg_temp.expect_fail(format('SELECT immo_process_skip_step(%s, ''a'', NULL)', p), 'PROCESS_REASON_REQUIRED');
    PERFORM pg_temp.expect_fail(format('SELECT immo_process_skip_step(%s, ''a'', '''')', p), 'PROCESS_REASON_REQUIRED');
    PERFORM pg_temp.expect_fail(format('SELECT immo_process_skip_step(%s, ''a'', ''   '')', p), 'PROCESS_REASON_REQUIRED');
    PERFORM pg_temp.expect_fail(format('SELECT immo_process_skip_step(%s, ''a'', ''ab'')', p), 'PROCESS_REASON_REQUIRED');
    PERFORM pg_temp.assert_eq('unverändert', pg_temp.st(p, 'a'), 'open');
    PERFORM immo_process_skip_step(p, 'a', 'Nicht nötig, Mieter nicht erreichbar');
    PERFORM pg_temp.assert_eq('übersprungen', pg_temp.st(p, 'a'), 'skipped');
    PERFORM pg_temp.assert_eq('Begründung gespeichert', (SELECT skipped_reason FROM process_step_instances_immo WHERE process_id = p AND code = 'a'), 'Nicht nötig, Mieter nicht erreichbar');
    PERFORM pg_temp.assert_eq('Nachfolger frei', (SELECT immo_process_deps_done(p, ARRAY['a'])), true);
    PERFORM pg_temp.expect_fail(format('SELECT immo_process_skip_step(%s, ''a'', ''noch einmal begründet'')', p), 'PROCESS_STEP_CLOSED');
    PERFORM pg_temp.expect_fail(format('SELECT immo_process_complete_step(%s, ''a'')', p), 'PROCESS_STEP_CLOSED');
    PERFORM pg_temp.expect_fail(format('SELECT immo_process_skip_step(%s, ''gibt_es_nicht'', ''begründet genug'')', p), 'PROCESS_STEP_CLOSED');
    -- Zurücksetzen des Übersprungenen bringt den Schritt zurück
    PERFORM immo_process_reset_step(p, 'a', 'Versehen beim Überspringen');
    PERFORM pg_temp.assert_eq('wieder offen', pg_temp.st(p, 'a'), 'open');
    PERFORM pg_temp.assert_eq('Begründung gelöscht', (SELECT skipped_reason FROM process_step_instances_immo WHERE process_id = p AND code = 'a'), NULL::text);

    -- 6. Doppeltes Erledigen und Erledigen nach Ende
    PERFORM pg_temp.go(p, 'a');
    PERFORM pg_temp.expect_fail(format('SELECT immo_process_complete_step(%s, ''a'')', p), 'PROCESS_STEP_CLOSED');
    PERFORM pg_temp.assert_eq('einmaliger Eintrag im Kontext', (SELECT jsonb_typeof(context -> 'a') FROM processes_immo WHERE id = p), 'object');
    PERFORM pg_temp.go(p, 'b'); PERFORM pg_temp.go(p, 'c'); PERFORM pg_temp.go(p, 'd');
    PERFORM pg_temp.assert_eq('fertig', pg_temp.pst(p), 'done/completed');
    PERFORM pg_temp.expect_fail(format('SELECT immo_process_complete_step(%s, ''e'')', p), 'PROCESS_FINISHED');
    PERFORM pg_temp.expect_fail(format('SELECT immo_process_skip_step(%s, ''e'', ''zu spät begründet'')', p), 'PROCESS_FINISHED');
    PERFORM immo_process_cancel(p, 'zu spät abgebrochen', 'rejected');
    PERFORM pg_temp.assert_eq('bleibt fertig', pg_temp.pst(p), 'done/completed');

    -- 7. Neue Fassung der Vorlage bei laufenden Vorgängen
    p := immo_process_start('vgap_ver', 'contract', 99021, 99001);
    PERFORM pg_temp.assert_eq('Fassung 1', (SELECT template_version FROM processes_immo WHERE id = p), 1);
    PERFORM pg_temp.tpl('vgap_ver', 2, ARRAY['a:input', 'b:input:a', 'extra:input:b']);
    PERFORM pg_temp.tpl('vgap_ver', 3, ARRAY['a:input'], false);                              -- nicht freigegeben
    PERFORM pg_temp.tpl('vgap_ver', 4, ARRAY['a:input'], true, CURRENT_DATE + 30);            -- noch nicht gültig
    q := immo_process_start('vgap_ver', 'contract', 99021, 99001);
    PERFORM pg_temp.assert_eq('neuer Vorgang nimmt Fassung 2', (SELECT template_version FROM processes_immo WHERE id = q), 2);
    PERFORM pg_temp.assert_eq('Fassung 2 hat drei Schritte', (SELECT count(*)::int FROM process_step_instances_immo WHERE process_id = q), 3);
    PERFORM pg_temp.assert_eq('laufender Vorgang bleibt bei Fassung 1', (SELECT count(*)::int FROM process_step_instances_immo WHERE process_id = p), 2);
    PERFORM pg_temp.go(p, 'a');
    PERFORM immo_process_repeat_step(p, 'a', 'Wiederholung während neuer Fassung');
    PERFORM pg_temp.assert_eq('Wiederholung bleibt bei Fassung 1', (SELECT count(*)::int FROM process_step_instances_immo WHERE process_id = p AND is_current), 2);
    PERFORM pg_temp.go(p, 'a'); PERFORM pg_temp.go(p, 'b');
    PERFORM pg_temp.assert_eq('alter Vorgang endet ohne extra', pg_temp.pst(p), 'done/completed');
    PERFORM pg_temp.assert_eq('neuer Vorgang braucht extra', pg_temp.pst(q), 'open/-');
    PERFORM pg_temp.go(q, 'a'); PERFORM pg_temp.go(q, 'b'); PERFORM pg_temp.go(q, 'extra');
    PERFORM pg_temp.assert_eq('neuer Vorgang fertig', pg_temp.pst(q), 'done/completed');
    -- Vorlage des Eigentümers hat Vorrang vor der Systemvorlage, auch bei niedrigerer Fassung
    -- (code, version) ist eindeutig; eine eigene Vorlage braucht eine eigene Fassung
    INSERT INTO process_templates_immo (code, version, name, area_code, owner_id) VALUES ('vgap_ver', 9, 'Eigene Fassung', 'tenancy', 99001);
    INSERT INTO process_template_steps_immo (template_code, template_version, step_no, code, name, step_kind_code) VALUES ('vgap_ver', 9, 1, 'only', 'Einziger Schritt', 'input');
    q := immo_process_start('vgap_ver', 'contract', 99021, 99001);
    PERFORM pg_temp.assert_eq('Eigentümervorlage zuerst', (SELECT template_version FROM processes_immo WHERE id = q), 9);
    -- und für den anderen Eigentümer gilt sie nicht
    INSERT INTO contracts_immo (id,contract_type_code,owner_id,status_code,valid_from) VALUES (99022,'lease_residential',99002,'active','2020-01-01');
    q := immo_process_start('vgap_ver', 'contract', 99022, 99002);
    PERFORM pg_temp.assert_eq('fremde Eigentümervorlage gilt nicht', (SELECT template_version FROM processes_immo WHERE id = q), 2);

    -- 8. Zwei Vorgänge am selben Vertrag (gleiche und verschiedene Vorlagen)
    p := immo_process_start('vgap_par', 'contract', 99021, 99001);
    q := immo_process_start('vgap_par', 'contract', 99021, 99001);
    IF p = q THEN RAISE EXCEPTION 'ohne Schlüssel müssen zwei Vorgänge entstehen'; END IF;
    PERFORM pg_temp.go(p, 'a');
    PERFORM pg_temp.assert_eq('Vorgang q unberührt', pg_temp.st(q, 'a'), 'open');
    PERFORM pg_temp.assert_eq('Kontext getrennt', (SELECT context ? 'a' FROM processes_immo WHERE id = q), false);
    r := immo_process_start('vgap_wait', 'contract', 99021, 99001);
    PERFORM pg_temp.go(r, 'a');
    -- ein Signal zum Vertrag weckt nur die wartenden Vorgänge, beide Wartenden zugleich
    c := immo_process_start('vgap_wait', 'contract', 99021, 99001);
    PERFORM pg_temp.go(c, 'a');
    PERFORM pg_temp.assert_eq('Signal weckt beide Wartenden', immo_process_signal('vgap.event', 'contract', 99021), 2);
    PERFORM pg_temp.assert_eq('r geweckt', pg_temp.st(r, 'w'), 'done');
    PERFORM pg_temp.assert_eq('c geweckt', pg_temp.st(c, 'w'), 'done');
    PERFORM pg_temp.assert_eq('p unberührt von fremdem Signal', pg_temp.st(p, 'b'), 'open');
    -- Dublettenschlüssel: gleicher Schlüssel, gleicher Vorgang; verschiedene Schlüssel, verschiedene Vorgänge
    PERFORM pg_temp.assert_eq('Schlüssel',
        immo_process_start('vgap_par', 'contract', 99021, 99001, '{}'::jsonb, NULL, 'manual', NULL, 'vgap-k1'),
        immo_process_start('vgap_par', 'contract', 99021, 99001, '{}'::jsonb, NULL, 'manual', NULL, 'vgap-k1'));
    IF immo_process_start('vgap_par', 'contract', 99021, 99001, '{}'::jsonb, NULL, 'manual', NULL, 'vgap-k2')
       = immo_process_start('vgap_par', 'contract', 99021, 99001, '{}'::jsonb, NULL, 'manual', NULL, 'vgap-k1') THEN
        RAISE EXCEPTION 'verschiedene Schlüssel dürfen nicht zusammenfallen';
    END IF;

    -- 9. Benutzer ohne Sicht auf das Objekt (Eigentümer 99001 gehört 990002 und dem Unbeschränkten, nicht 990001)
    PERFORM set_config('oserp.employee_id', '990001', true);
    PERFORM pg_temp.expect_fail('SELECT immo_process_start(''{"template_code": "vgap_par", "entity_type": "contract", "entity_id": 99021}''::jsonb)', 'FORBIDDEN');
    PERFORM pg_temp.expect_fail(format('SELECT immo_process_get(''{"process_id": %s}''::jsonb)', p), 'NOT_FOUND');
    PERFORM pg_temp.expect_fail(format('SELECT immo_process_complete_step(''{"process_id": %s, "step_code": "b"}''::jsonb)', p), 'NOT_FOUND');
    PERFORM pg_temp.expect_fail(format('SELECT immo_process_skip_step(''{"process_id": %s, "step_code": "b", "reason": "unbefugt versucht"}''::jsonb)', p), 'NOT_FOUND');
    PERFORM pg_temp.expect_fail(format('SELECT immo_process_reset_step(''{"process_id": %s, "step_code": "a", "reason": "unbefugt versucht"}''::jsonb)', p), 'NOT_FOUND');
    PERFORM pg_temp.expect_fail(format('SELECT immo_process_repeat_step(''{"process_id": %s, "step_code": "a", "reason": "unbefugt versucht"}''::jsonb)', p), 'NOT_FOUND');
    PERFORM pg_temp.expect_fail(format('SELECT immo_process_cancel(''{"process_id": %s, "reason": "unbefugt versucht"}''::jsonb)', p), 'NOT_FOUND');
    PERFORM pg_temp.assert_eq('Signal weckt nichts Fremdes', (immo_process_signal('{"event": "vgap.event", "entity_type": "contract", "entity_id": 99021}'::jsonb) ->> 'woken')::int, 0);
    PERFORM pg_temp.assert_eq('Liste leer', jsonb_array_length(immo_process_list('{"entity_type": "contract", "entity_id": 99021}'::jsonb) -> 'processes'), 0);
    PERFORM pg_temp.assert_eq('Heute zu tun leer', (SELECT count(*)::int FROM jsonb_array_elements(immo_process_today('{}'::jsonb) -> 'items') e WHERE (e ->> 'owner_id')::int = 99001), 0);
    PERFORM pg_temp.assert_eq('Vorgang unverändert', pg_temp.st(p, 'b'), 'open');
    -- der Berechtigte sieht und bearbeitet
    PERFORM set_config('oserp.employee_id', '990002', true);
    res := immo_process_get(format('{"process_id": %s}', p)::jsonb);
    PERFORM pg_temp.assert_eq('Berechtigter sieht', res ->> 'ok', 'true');
    res := immo_process_complete_step(format('{"process_id": %s, "step_code": "b"}', p)::jsonb);
    PERFORM pg_temp.assert_eq('Berechtigter erledigt', pg_temp.st(p, 'b'), 'done');
    -- Wiederöffnung des Periodenabschlusses nur für sichtbare Eigentümer
    INSERT INTO period_closings_immo (id, owner_id, period_kind_code, period_from, period_to, status_code)
    SELECT 99901, 99001, k.code, DATE '2025-01-01', DATE '2025-12-31', 'closed' FROM period_kinds_immo k ORDER BY k.sort LIMIT 1;
    PERFORM set_config('oserp.employee_id', '990001', true);
    PERFORM pg_temp.expect_fail('SELECT immo_period_reopen(99901, ''Nachbuchung nötig, Beleg fehlte'', 990001)', 'NOT_FOUND');
    PERFORM pg_temp.assert_eq('bleibt festgeschrieben', immo_period_is_closed(99001, DATE '2025-06-30'), true);
    PERFORM set_config('oserp.employee_id', '990002', true);
    PERFORM pg_temp.expect_fail('SELECT immo_period_reopen(99901, ''kurz'', 990002)', 'PROCESS_REASON_REQUIRED');
    PERFORM immo_period_reopen(99901, 'Nachbuchung nötig, Beleg fehlte', 990002);
    PERFORM pg_temp.assert_eq('wieder offen', immo_period_is_closed(99001, DATE '2025-06-30'), false);
    PERFORM pg_temp.expect_fail('SELECT immo_period_reopen(99901, ''Nachbuchung nötig, Beleg fehlte'', 990002)', 'PERIOD_NOT_CLOSED');
    PERFORM set_config('oserp.employee_id', '', true);

    -- 10. Entscheidung außerhalb der Zweige wird abgelehnt (sonst entfielen alle Zweige und der Vorgang liefe ohne Weg weiter)
    p := immo_process_start('vgap_dec', 'contract', 99021, 99001);
    PERFORM pg_temp.expect_fail(format('SELECT immo_process_complete_step(%s, ''pick'', NULL, NULL, ''irgendwas'')', p), 'PROCESS_DECISION_INVALID');
    PERFORM pg_temp.assert_eq('Entscheidung bleibt offen', pg_temp.st(p, 'pick'), 'open');
    PERFORM pg_temp.go(p, 'pick', 'stop');    -- Ausstieg aus next_rules ist erlaubt
    PERFORM pg_temp.assert_eq('Entscheidung mit Ende', pg_temp.pst(p), 'done/not_needed');
    p := immo_process_start('vgap_dec', 'contract', 99021, 99001);
    PERFORM pg_temp.go(p, 'pick', 'y');
    PERFORM pg_temp.assert_eq('anderer Zweig entfällt', pg_temp.st(p, 'x'), 'not_applicable');
    PERFORM pg_temp.assert_eq('gewählter Zweig offen', pg_temp.st(p, 'y'), 'open');
    -- unbekanntes Ergebnis beim Abbrechen: Fachfehler statt Fremdschlüsselfehler
    PERFORM pg_temp.expect_fail(format('SELECT immo_process_cancel(%s, ''Grund genannt'', ''gibtsnicht'')', p), 'PROCESS_RESULT_UNKNOWN');
    PERFORM pg_temp.assert_eq('Abbruch unverändert offen', pg_temp.pst(p), 'open/-');

    -- 11. Zielobjekt des automatisch startenden Unter-Vorgangs fehlt im Kontext: kein Fehler beim Beenden des Kindes
    p := immo_process_start('vgap_auto', 'contract', 99021, 99001);
    PERFORM pg_temp.go(p, 'a');
    c := (SELECT id FROM processes_immo WHERE parent_process_id = p);
    IF c IS NULL THEN RAISE EXCEPTION 'erstes Kind startet automatisch'; END IF;
    PERFORM pg_temp.go(c, 'k1');
    PERFORM pg_temp.go(c, 'k2');                             -- darf nicht an s2 scheitern
    PERFORM pg_temp.assert_eq('Kind fertig', pg_temp.pst(c), 'done/completed');
    PERFORM pg_temp.assert_eq('s1 erledigt', pg_temp.st(p, 's1'), 'done');
    PERFORM pg_temp.assert_eq('s2 fehlgeschlagen mit Hinweis', pg_temp.st(p, 's2'), 'failed');
    PERFORM pg_temp.assert_eq('Hinweis gespeichert', (SELECT note LIKE '%nicht gestartet%' FROM process_step_instances_immo WHERE process_id = p AND code = 's2'), true);
    PERFORM pg_temp.assert_eq('fehlgeschlagener Schritt erscheint in Heute zu tun',
        (SELECT count(*)::int FROM immo_process_todo_v WHERE process_id = p AND step_code = 's2'), 1);
    PERFORM pg_temp.assert_eq('Vorgang läuft weiter', pg_temp.pst(p), 'open/-');

    -- 12. Fristschritte: Tor wartet bis zum Fristende, Taktgeber weckt idempotent; Anker fehlt = keine Frist
    p := immo_process_start('vgap_gate', 'contract', 99021, 99001, '{"region_code": "BB"}'::jsonb);
    PERFORM pg_temp.go(p, 'a', NULL, '{"on": "2025-08-31"}'::jsonb);
    PERFORM pg_temp.assert_eq('Tor wartet', pg_temp.st(p, 'g'), 'waiting');
    PERFORM pg_temp.assert_eq('Frist nach § 188 Abs. 3 und § 193', (SELECT due_on FROM process_step_instances_immo WHERE process_id = p AND code = 'g'), DATE '2026-03-02');
    PERFORM pg_temp.assert_eq('freier Fristschritt sofort erledigt', pg_temp.st(p, 'h'), 'done');
    PERFORM pg_temp.assert_eq('Fristen als Datensätze (Tor und freie Frist)', (SELECT count(*)::int FROM deadlines_immo WHERE process_id = p AND status_code = 'open'), 2);
    PERFORM pg_temp.assert_eq('Tor nicht vor dem Tag', immo_process_wake_due(DATE '2026-03-01') >= 0, true);
    PERFORM pg_temp.assert_eq('Tor wartet weiter', pg_temp.st(p, 'g'), 'waiting');
    PERFORM pg_temp.expect_fail(format('SELECT immo_process_complete_step(%s, ''z'')', p), 'PROCESS_DEPS_OPEN');
    v_n := immo_process_wake_due(DATE '2026-03-02');
    IF v_n < 1 THEN RAISE EXCEPTION 'Taktgeber hat nichts geweckt'; END IF;
    PERFORM pg_temp.assert_eq('Tor geöffnet', pg_temp.st(p, 'g'), 'done');
    PERFORM pg_temp.assert_eq('Frist des Tors erledigt, freie Frist läuft weiter', (SELECT count(*)::int FROM deadlines_immo WHERE process_id = p AND status_code = 'open'), 1);
    PERFORM pg_temp.assert_eq('zweiter Lauf weckt nichts mehr', immo_process_wake_due(DATE '2026-03-02'), 0);
    PERFORM pg_temp.assert_eq('Vorgang offen bis z', pg_temp.pst(p), 'open/-');
    PERFORM pg_temp.go(p, 'z');
    PERFORM pg_temp.assert_eq('Vorgang fertig', pg_temp.pst(p), 'done/completed');
    -- ohne Anker bleibt der Schritt offen und erzeugt keine Frist
    p := immo_process_start('vgap_gate', 'contract', 99021, 99001);
    PERFORM pg_temp.go(p, 'a');
    PERFORM pg_temp.assert_eq('ohne Anker offen', pg_temp.st(p, 'g'), 'open');
    PERFORM pg_temp.assert_eq('ohne Anker keine Frist', (SELECT count(*)::int FROM deadlines_immo WHERE process_id = p), 0);
    -- Beenden des Vorgangs schließt offene Fristen
    p := immo_process_start('vgap_gate', 'contract', 99021, 99001);
    PERFORM pg_temp.go(p, 'a', NULL, '{"on": "2026-01-15"}'::jsonb);
    PERFORM immo_process_cancel(p, 'Vorgang entfällt', 'not_needed');
    PERFORM pg_temp.assert_eq('Fristen geschlossen', (SELECT count(*)::int FROM deadlines_immo WHERE process_id = p AND status_code = 'open'), 0);
    PERFORM pg_temp.assert_eq('keine Weckung abgebrochener Vorgänge', (SELECT count(*)::int FROM process_step_instances_immo WHERE process_id = p AND status_code = 'waiting'), 0);

    RAISE NOTICE 'OK 880 Vorgangsmaschine: parallele Schritte, Abbruch, Signale, Fristen, Überspringen, Fassungen, mehrere Vorgänge, Sichtbarkeit';
END $$;
ROLLBACK;
