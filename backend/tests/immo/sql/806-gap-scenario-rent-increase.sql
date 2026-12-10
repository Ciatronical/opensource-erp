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
-- Treiber: erledigt alle erledigbaren Schritte (Untervorgänge werden gestartet und rekursiv abgearbeitet)
CREATE FUNCTION pg_temp.drive(p_process bigint, p_decisions jsonb DEFAULT '{}', p_stop text[] DEFAULT '{}', p_depth int DEFAULT 0) RETURNS int LANGUAGE plpgsql AS $f$
DECLARE r record; v_n int := 0; v_progress boolean := true; v_child bigint; v_guard int := 0;
BEGIN
    IF p_depth > 6 THEN RETURN 0; END IF;
    WHILE v_progress AND v_guard < 200 LOOP
        v_progress := false; v_guard := v_guard + 1;
        IF (SELECT status_code FROM processes_immo WHERE id = p_process) IN ('done','cancelled') THEN RETURN v_n; END IF;
        FOR r IN SELECT i.code, i.status_code, s.step_kind_code k, i.sub_process_id
                   FROM process_step_instances_immo i JOIN process_template_steps_immo s ON s.id = i.template_step_id
                  WHERE i.process_id = p_process AND i.is_current AND i.status_code IN ('open','in_progress','waiting','blocked')
                    AND NOT (i.code = ANY (p_stop))
                  ORDER BY i.step_no LOOP
            IF r.status_code = 'blocked' THEN CONTINUE; END IF;
            IF NOT immo_process_deps_done(p_process, (SELECT depends_on FROM process_template_steps_immo WHERE id=(SELECT template_step_id FROM process_step_instances_immo WHERE process_id=p_process AND code=r.code AND is_current)), (SELECT depends_any FROM process_template_steps_immo WHERE id=(SELECT template_step_id FROM process_step_instances_immo WHERE process_id=p_process AND code=r.code AND is_current))) THEN CONTINUE; END IF;
            IF r.k = 'sub_process' THEN
                IF r.sub_process_id IS NULL THEN v_child := immo_process_start_sub(p_process, r.code); ELSE v_child := r.sub_process_id; END IF;
                v_n := v_n + pg_temp.drive(v_child, p_decisions, p_stop, p_depth + 1);
                IF (SELECT status_code FROM processes_immo WHERE id = v_child) IN ('done','cancelled') THEN v_progress := true; END IF;
            ELSIF r.status_code = 'waiting' THEN CONTINUE;
            ELSE
                BEGIN
                    PERFORM immo_process_complete_step(p_process, r.code, NULL, NULL, COALESCE(p_decisions ->> r.code,
                        (SELECT e.key FROM process_template_steps_immo s2 JOIN process_step_instances_immo i2 ON i2.template_step_id = s2.id, jsonb_each_text(s2.next_rules) e
                          WHERE i2.process_id = p_process AND i2.code = r.code AND i2.is_current AND e.value NOT LIKE '@%' ORDER BY e.key LIMIT 1), 'go'));
                    v_n := v_n + 1; v_progress := true;
                EXCEPTION WHEN OTHERS THEN RAISE NOTICE 'drive %: % -> %', p_process, r.code, SQLERRM; CONTINUE;
                END;
            END IF;
            IF v_progress THEN EXIT; END IF;
        END LOOP;
    END LOOP;
    RETURN v_n;
END $f$;

-- Szenario 4: Mieterhöhung nach § 558 BGB und Mindestfrist vor der Beurkundung (Teil f.5 des Entwurfs 85)
DO $$
DECLARE p bigint; snd bigint; r bigint; v_wait date; v_due date;
BEGIN
    -- Mieterhöhung: Zugang 10.12.2026, Zustimmungsfrist bis 01.03.2027 (28.02. ist ein Sonntag), danach zwei Monate Klagefrist
    p := immo_process_start('rent_increase_558', 'contract', 98021, 98001);
    PERFORM pg_temp.go_all(p, ARRAY['eligible', 'cap', 'justify', 'letter', 'review']);
    snd := immo_process_start_sub(p, 'send');
    PERFORM pg_temp.dispatch(snd, DATE '2026-12-10');
    SELECT due_on, wait_until INTO v_due, v_wait FROM process_step_instances_immo WHERE process_id = p AND code = 'consent_dl' AND is_current;
    PERFORM pg_temp.assert_eq('Zustimmungsfrist', COALESCE(v_wait, v_due), DATE '2027-03-01');
    -- Frist abwarten und Antwort "keine"
    PERFORM immo_process_wake_due(DATE '2027-03-01');
    PERFORM pg_temp.assert_eq('Zustimmungsfrist vorbei', pg_temp.st(p, 'consent_dl'), 'done');
    PERFORM pg_temp.go(p, 'answer', NULL, NULL, 'none');
    PERFORM pg_temp.assert_eq('Zustimmung entfällt', pg_temp.st(p, 'effective'), 'not_applicable');
    SELECT due_on, wait_until INTO v_due, v_wait FROM process_step_instances_immo WHERE process_id = p AND code = 'suit_dl' AND is_current;
    PERFORM pg_temp.assert_eq('Klagefrist', COALESCE(v_wait, v_due), DATE '2027-06-01');

    -- Zustimmung statt Ablehnung: zweiter Vorgang, zweiter Weg der Verzweigung
    r := immo_process_start('rent_increase_558', 'contract', 98023, 98001);
    PERFORM pg_temp.go_all(r, ARRAY['eligible', 'cap', 'justify', 'letter', 'review']);
    PERFORM pg_temp.dispatch(immo_process_start_sub(r, 'send'), DATE '2026-03-15');
    SELECT due_on, wait_until INTO v_due, v_wait FROM process_step_instances_immo WHERE process_id = r AND code = 'consent_dl' AND is_current;
    PERFORM pg_temp.assert_eq('Zustimmungsfrist 2', COALESCE(v_wait, v_due), DATE '2026-06-01');
    PERFORM immo_process_wake_due(DATE '2026-06-01');
    PERFORM pg_temp.go(r, 'answer', NULL, NULL, 'agree');
    PERFORM pg_temp.assert_eq('Klagefrist entfällt', pg_temp.st(r, 'suit_dl'), 'not_applicable');
    PERFORM pg_temp.go(r, 'effective');
    PERFORM pg_temp.assert_eq('Zustimmung gebucht', pg_temp.st(r, 'effective'), 'done');

    -- Beurkundung: Entwurf am 10.12.2026 erhalten, Notar erst nach 14 Tagen Frist (24.12.2026)
    p := immo_process_start('acq_contract_review', 'acquisition', 98041, 98001);
    PERFORM pg_temp.go(p, 'draft', NULL, '{"received_on": "2026-12-10"}');
    SELECT due_on, wait_until INTO v_due, v_wait FROM process_step_instances_immo WHERE process_id = p AND code = 'wait14' AND is_current;
    PERFORM pg_temp.assert_eq('Mindestfrist', COALESCE(v_wait, v_due), DATE '2026-12-24');
    PERFORM pg_temp.go(p, 'review');
    PERFORM pg_temp.go(p, 'financing');
    PERFORM pg_temp.expect_fail(format('SELECT immo_process_complete_step(%s, ''notary'')', p), 'PROCESS_DEPS_OPEN');
    PERFORM immo_process_wake_due(DATE '2026-12-23');
    PERFORM pg_temp.assert_eq('Tor am 23.12. zu', pg_temp.st(p, 'wait14'), 'waiting');
    PERFORM immo_process_wake_due(DATE '2026-12-24');
    PERFORM pg_temp.assert_eq('Tor am 24.12. offen', pg_temp.st(p, 'wait14'), 'done');
    PERFORM pg_temp.go(p, 'notary');
    PERFORM pg_temp.go(p, 'signed', NULL, '{"signed_on": "2026-12-28"}');
    PERFORM pg_temp.assert_eq('Beurkundung abgeschlossen', (SELECT status_code FROM processes_immo WHERE id = p), 'done');
    RAISE NOTICE 'OK 806 Mieterhöhung 558 und Beurkundungsfrist';
END $$;
ROLLBACK;
