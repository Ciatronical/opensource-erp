\set VERBOSITY terse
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
-- Unter-Vorgang eines Schritts (der jüngste)
CREATE FUNCTION pg_temp.child(p_parent bigint, p_step text) RETURNS bigint LANGUAGE sql AS $f$
    SELECT k.id FROM processes_immo k JOIN process_step_instances_immo i ON i.id = k.parent_step_instance_id
     WHERE k.parent_process_id = p_parent AND i.code = p_step ORDER BY k.id DESC LIMIT 1
$f$;
-- Zustand des aktuellen Schritts, Zustand und Ergebnis des Vorgangs
CREATE FUNCTION pg_temp.st(p_process bigint, p_step text) RETURNS text LANGUAGE sql AS $f$
    SELECT status_code FROM process_step_instances_immo WHERE process_id = p_process AND code = p_step AND is_current
$f$;
CREATE FUNCTION pg_temp.pst(p_process bigint) RETURNS text LANGUAGE sql AS $f$
    SELECT status_code || '/' || COALESCE(result_code, '-') FROM processes_immo WHERE id = p_process
$f$;
CREATE FUNCTION pg_temp.go(p_process bigint, p_step text, p_input jsonb DEFAULT NULL, p_result jsonb DEFAULT NULL, p_decision text DEFAULT NULL) RETURNS void LANGUAGE plpgsql AS $f$
BEGIN
    PERFORM immo_process_complete_step(p_process, p_step, p_input, p_result, p_decision);
END $f$;
CREATE FUNCTION pg_temp.go_all(p_process bigint, p_steps text[]) RETURNS void LANGUAGE plpgsql AS $f$
DECLARE s text;
BEGIN
    FOREACH s IN ARRAY p_steps LOOP PERFORM pg_temp.go(p_process, s); END LOOP;
END $f$;
-- Versand mit Zugangsnachweis (Vorlage dispatch_proof) durchspielen; Zugangsdatum wird Anker der Fristen im Elternvorgang
CREATE FUNCTION pg_temp.dispatch(p_process bigint, p_delivered date) RETURNS void LANGUAGE plpgsql AS $f$
BEGIN
    IF (SELECT template_code FROM processes_immo WHERE id = p_process) <> 'dispatch_proof' THEN RAISE EXCEPTION 'Vorgang % ist kein Versandvorgang', p_process; END IF;
    PERFORM pg_temp.go(p_process, 'channel', NULL, NULL, 'mail');
    PERFORM pg_temp.go(p_process, 'send_mail');
    PERFORM pg_temp.go(p_process, 'proof');
    PERFORM pg_temp.go(p_process, 'record', jsonb_build_object('delivered_on', p_delivered));
END $f$;
-- Bestand (frei erfunden)
INSERT INTO parties_immo (id,party_type_code) VALUES (98001,'natural_person');
INSERT INTO party_names_immo (party_id,name_kind_code,name,valid_from) VALUES (98001,'legal','Erika Mustermann','2000-01-01');
INSERT INTO owners_immo (id,party_id,short_name,valid_from) VALUES (98001,98001,'Verwaltung Mustermann','2000-01-01'),(98002,98001,'Zweite Verwaltung','2000-01-01');
INSERT INTO plots_immo (id,code,name,valid_from) VALUES (98001,'P98','Musterweg 1','2000-01-01');
INSERT INTO buildings_immo (id,code,name,building_type_code,valid_from) VALUES (98001,'B98','Haus Musterweg 1','mixed_use','2000-01-01');
INSERT INTO plot_buildings_immo (plot_id,building_id,is_main,valid_from) VALUES (98001,98001,true,'2000-01-01');
INSERT INTO ownerships_immo (plot_id,holder_owner_id,valid_from) VALUES (98001,98001,'2000-01-01');
INSERT INTO units_immo (id,building_id,unit_no,name,unit_type_code,valid_from) VALUES (98011,98001,'1','Wohnung 1','apartment','2000-01-01'),(98012,98001,'2','Wohnung 2','apartment','2000-01-01'),(98013,98001,'3','Wohnung 3','apartment','2000-01-01');
INSERT INTO contracts_immo (id,contract_type_code,owner_id,status_code,valid_from) VALUES
 (98021,'lease_residential',98001,'active','2020-01-01'),(98022,'lease_residential',98001,'draft','2026-09-01'),(98023,'lease_residential',98001,'active','2021-01-01'),(98024,'lease_residential',98001,'draft','2026-10-01');
INSERT INTO contract_objects_immo (contract_id,unit_id,object_role_code,valid_from) VALUES (98021,98011,'main','2020-01-01'),(98022,98011,'main','2026-09-01'),(98023,98013,'main','2021-01-01'),(98024,98013,'main','2026-10-01');
INSERT INTO prospects_immo (id,title,owner_id,status_code) VALUES (98031,'Mehrfamilienhaus Beispielstadt',98001,'idea');
INSERT INTO acquisitions_immo (id,acquisition_kind_code,status_code,owner_id,title) VALUES (98041,'purchase','planned',98001,'Kauf Beispielstadt');

-- Fehlerfälle, Wiederholen/Zurücksetzen/Überspringen/Abbrechen, Sichtbarkeit und API der Vorgangsmaschine
INSERT INTO user_scopes_immo (employee_id, role_code, owner_id, valid_from) VALUES (970001, 'clerk', 98002, '2020-01-01'), (970002, 'clerk', 98001, '2020-01-01'), (970003, 'clerk', NULL, '2020-01-01');

DO $$
DECLARE p bigint; q bigint; c bigint; res jsonb; v_items jsonb; v_n int;
BEGIN
    -- Start: unbekannte Vorlage, unbekannter Objekttyp
    PERFORM pg_temp.expect_fail('SELECT immo_process_start(''gibt_es_nicht'', ''contract'', 98021, 98001)', 'PROCESS_TEMPLATE_NOT_STARTABLE');
    PERFORM pg_temp.expect_fail('SELECT immo_process_start(''dispatch_proof'', ''kein_typ'', 98021, 98001)');

    p := immo_process_start('dispatch_proof', 'contract', 98021, 98001);
    -- unbekannter Schritt, Voraussetzung offen, Entscheidung fehlt, doppelt erledigt
    PERFORM pg_temp.expect_fail(format('SELECT immo_process_complete_step(%s, ''gibt_es_nicht'')', p), 'PROCESS_STEP_NOT_FOUND');
    PERFORM pg_temp.expect_fail(format('SELECT immo_process_complete_step(%s, ''send_mail'')', p), 'PROCESS_DEPS_OPEN');
    PERFORM pg_temp.expect_fail(format('SELECT immo_process_complete_step(%s, ''channel'')', p), 'PROCESS_DECISION_MISSING');
    PERFORM pg_temp.go(p, 'channel', NULL, NULL, 'post');
    PERFORM pg_temp.assert_eq('nicht gewählte Wege entfallen', pg_temp.st(p, 'send_mail'), 'not_applicable');
    PERFORM pg_temp.expect_fail(format('SELECT immo_process_complete_step(%s, ''channel'', NULL, NULL, ''mail'')', p), 'PROCESS_STEP_CLOSED');
    PERFORM pg_temp.expect_fail(format('SELECT immo_process_complete_step(%s, ''send_mail'')', 0), 'NOT_FOUND');

    -- Zurücksetzen: nur mit Begründung, nur ohne erledigte Nachfolger; Verzweigung wird wieder geöffnet
    PERFORM pg_temp.expect_fail(format('SELECT immo_process_reset_step(%s, ''channel'', ''x'')', p), 'PROCESS_REASON_REQUIRED');
    PERFORM pg_temp.expect_fail(format('SELECT immo_process_reset_step(%s, ''send_post'', ''Fehler beim Erfassen'')', p), 'PROCESS_STEP_NOT_CLOSED');
    PERFORM immo_process_reset_step(p, 'channel', 'Falscher Weg gewählt');
    PERFORM pg_temp.assert_eq('Zurückgesetzt', pg_temp.st(p, 'channel'), 'open');
    PERFORM pg_temp.assert_eq('Weg wieder offen', pg_temp.st(p, 'send_mail'), 'open');
    PERFORM pg_temp.go(p, 'channel', NULL, NULL, 'mail');
    PERFORM pg_temp.go(p, 'send_mail');
    -- Folgeschritt erledigt: Zurücksetzen verboten, Wiederholungsrunde erlaubt
    PERFORM pg_temp.expect_fail(format('SELECT immo_process_reset_step(%s, ''channel'', ''doch anders'')', p), 'PROCESS_STEP_HAS_FOLLOWERS');
    PERFORM immo_process_repeat_step(p, 'channel', 'Zustellung gescheitert, neuer Versuch');
    PERFORM pg_temp.assert_eq('neue Runde', (SELECT iteration FROM process_step_instances_immo WHERE process_id = p AND code = 'channel' AND is_current), 2);
    PERFORM pg_temp.assert_eq('Nachfolger neu', pg_temp.st(p, 'send_mail'), 'open');
    PERFORM pg_temp.assert_eq('Verlauf bleibt', (SELECT count(*)::int FROM process_step_instances_immo WHERE process_id = p AND code = 'channel'), 2);
    PERFORM pg_temp.expect_fail(format('SELECT immo_process_repeat_step(%s, ''channel'', '''')', p), 'PROCESS_REASON_REQUIRED');

    -- Abbrechen: Begründung nötig, Unter-Vorgänge werden mitgenommen, danach ist alles gesperrt
    q := immo_process_start('tenant_change', 'contract', 98023, 98001);
    PERFORM pg_temp.go(q, 'notice');
    c := immo_process_start_sub(q, 'move_out');
    PERFORM pg_temp.expect_fail(format('SELECT immo_process_cancel(%s, '''')', q), 'PROCESS_REASON_REQUIRED');
    PERFORM immo_process_cancel(q, 'Mieter bleibt doch wohnen', 'rejected');
    PERFORM pg_temp.assert_eq('Wechsel abgebrochen', (SELECT status_code FROM processes_immo WHERE id = q), 'cancelled');
    PERFORM pg_temp.assert_eq('Kind mitgenommen', (SELECT status_code FROM processes_immo WHERE id = c), 'cancelled');
    PERFORM pg_temp.expect_fail(format('SELECT immo_process_complete_step(%s, ''readings'')', q), 'PROCESS_FINISHED');
    PERFORM pg_temp.expect_fail(format('SELECT immo_process_repeat_step(%s, ''notice'', ''nochmal'')', q), 'PROCESS_FINISHED');
    PERFORM pg_temp.expect_fail(format('SELECT immo_process_reset_step(%s, ''notice'', ''nochmal'')', q), 'PROCESS_FINISHED');

    -- Dublettenschutz ohne Sperre nach Ende: derselbe Schlüssel startet nach Abschluss neu
    PERFORM pg_temp.assert_eq('gleicher Schlüssel, gleicher Vorgang',
        immo_process_start('dispatch_proof', 'contract', 98021, 98001, '{}'::jsonb, NULL, 'manual', NULL, 'dup-1'),
        immo_process_start('dispatch_proof', 'contract', 98021, 98001, '{}'::jsonb, NULL, 'manual', NULL, 'dup-1'));
    PERFORM immo_process_cancel((SELECT id FROM processes_immo WHERE dedupe_key = 'dup-1'), 'Test beendet', 'rejected');
    IF immo_process_start('dispatch_proof', 'contract', 98021, 98001, '{}'::jsonb, NULL, 'manual', NULL, 'dup-1') = (SELECT id FROM processes_immo WHERE dedupe_key = 'dup-1' AND status_code = 'cancelled') THEN
        RAISE EXCEPTION 'Nach Abbruch muss ein neuer Vorgang entstehen';
    END IF;

    -- API über immo_api: Freigabeliste, Sichtbarkeit je Benutzer
    PERFORM pg_temp.expect_fail('SELECT immo_api(''immo_process_hack'', ''{}'', 970001)', 'FUNCTION_UNKNOWN');
    PERFORM pg_temp.expect_fail('SELECT immo_api(''immo_process_start'', ''{"template_code": "dispatch_proof", "entity_type": "contract"}'', 970002)', 'INVALID_INPUT');   -- entity_id fehlt
    -- Benutzer 970001 darf nur Eigentümer 98002 sehen: fremder Vertrag unzugänglich
    PERFORM pg_temp.expect_fail('SELECT immo_api(''immo_process_start'', ''{"template_code": "dispatch_proof", "entity_type": "contract", "entity_id": 98021}'', 970001)', 'FORBIDDEN');
    res := immo_api('immo_process_start', '{"template_code": "dispatch_proof", "entity_type": "contract", "entity_id": 98021}', 970002);
    PERFORM pg_temp.assert_eq('API Start ok', res ->> 'ok', 'true');
    q := (res -> 'data' ->> 'process_id')::bigint;
    IF q IS NULL THEN q := (res ->> 'process_id')::bigint; END IF;
    IF q IS NULL THEN RAISE EXCEPTION 'process_id fehlt in der Antwort: %', res; END IF;
    PERFORM pg_temp.expect_fail(format('SELECT immo_api(''immo_process_get'', ''{"process_id": %s}'', 970001)', q), 'NOT_FOUND');
    PERFORM pg_temp.expect_fail(format('SELECT immo_api(''immo_process_complete_step'', ''{"process_id": %s, "step_code": "proof"}'', 970001)', q), 'NOT_FOUND');
    res := immo_api('immo_process_get', jsonb_build_object('process_id', q), 970002);
    IF jsonb_array_length(COALESCE(res #> '{data,steps}', res -> 'steps')) < 6 THEN RAISE EXCEPTION 'get liefert die Schritte nicht: %', res; END IF;
    -- Liste: 970001 sieht den Vorgang nicht, 970002 und ein Benutzer ohne Einschränkung schon
    res := immo_api('immo_process_list', jsonb_build_object('entity_type', 'contract', 'entity_id', 98021), 970001);
    PERFORM pg_temp.assert_eq('Liste fremd leer', jsonb_array_length(COALESCE(res #> '{data,processes}', res -> 'processes')), 0);
    res := immo_api('immo_process_list', jsonb_build_object('entity_type', 'contract', 'entity_id', 98021, 'only_open', true), 970002);
    IF jsonb_array_length(COALESCE(res #> '{data,processes}', res -> 'processes')) < 1 THEN RAISE EXCEPTION 'Liste für Berechtigten leer: %', res; END IF;
    res := immo_api('immo_process_list', jsonb_build_object('entity_type', 'contract', 'entity_id', 98021, 'only_open', true), 970003);
    IF jsonb_array_length(COALESCE(res #> '{data,processes}', res -> 'processes')) < 1 THEN RAISE EXCEPTION 'Liste ohne Einschränkung leer'; END IF;
    -- Abbrechen über die API: Begründung Pflicht
    PERFORM pg_temp.expect_fail(format('SELECT immo_api(''immo_process_cancel'', ''{"process_id": %s}'', 970002)', q));
    res := immo_api('immo_process_cancel', jsonb_build_object('process_id', q, 'reason', 'Doppelt angelegt'), 970002);
    PERFORM pg_temp.assert_eq('API Abbruch', res ->> 'ok', 'true');

    -- "Heute zu tun": zugewiesene Schritte des Benutzers; fremde Listen nur ohne Einschränkung
    res := immo_api('immo_process_start', '{"template_code": "dispatch_proof", "entity_type": "contract", "entity_id": 98021}', 970002);
    res := immo_api('immo_process_today', '{}', 970002);
    v_items := COALESCE(res #> '{data,items}', res -> 'items');
    IF jsonb_array_length(v_items) < 1 THEN RAISE EXCEPTION 'Heute zu tun ist leer: %', res; END IF;
    PERFORM pg_temp.expect_fail('SELECT immo_api(''immo_process_today'', ''{"employee_id": 970002}'', 970001)', 'FORBIDDEN');
    res := immo_api('immo_process_today', '{"employee_id": 970002}', 970003);
    PERFORM pg_temp.assert_eq('Uneingeschränkter sieht Liste anderer', jsonb_array_length(COALESCE(res #> '{data,items}', res -> 'items')) >= 1, true);
    res := immo_api('immo_process_today', '{}', 970001);
    PERFORM pg_temp.assert_eq('970001 sieht nichts von Eigentümer 98001', (SELECT count(*)::int FROM jsonb_array_elements(COALESCE(res #> '{data,items}', res -> 'items')) e WHERE (e ->> 'owner_id')::int = 98001), 0);

    -- unaufgelöste Verweise: Sicht und API melden dieselbe Zahl
    res := immo_api('immo_process_unresolved_refs', '{"only_counts": true}', 970003);
    v_n := COALESCE((res #>> '{data,total}'), (res ->> 'total'))::int;
    PERFORM pg_temp.assert_eq('Zahl der unaufgelösten Verweise', v_n, (SELECT count(*)::int FROM immo_process_unresolved_refs_v));
    RAISE NOTICE 'Unaufgelöste Verweise der Vorlagen: %', v_n;
    RAISE NOTICE 'OK 802 Fehlerfälle, Zurücksetzen, Wiederholen, Abbrechen, Sichtbarkeit, API (% unaufgelöste Verweise)', v_n;
END $$;
ROLLBACK;
