-- 906-int-takt-ereignisse.sql: Prozessmaschine: Ereignisse der Fachfunktionen = Warteereignisse der Vorlagen, Taktgeber immo_tick (idempotent, Fristauslöser, Protokoll),
-- Zahl der offenen Verweise der Vorlagen. Frei erfundene Daten.
\set VERBOSITY terse
BEGIN;
CREATE FUNCTION pg_temp.assert_eq(p_name text, p_actual anyelement, p_expected anyelement) RETURNS void LANGUAGE plpgsql AS $f$
BEGIN
    IF p_actual IS DISTINCT FROM p_expected THEN RAISE EXCEPTION 'FAIL %: erwartet %, erhalten %', p_name, p_expected, p_actual; END IF;
END $f$;
DO $$
DECLARE
    ev text; v_n integer; r jsonb; r2 jsonb; v_o integer; v_dl integer; v_before integer; v_miss text := '';
BEGIN
    -- 1  jedes Warteereignis der Vorlagen wird von mindestens einer Fachfunktion gemeldet
    FOR ev IN SELECT DISTINCT wait_event_code FROM process_template_steps_immo WHERE wait_event_code IS NOT NULL LOOP
        IF NOT EXISTS (SELECT 1 FROM pg_proc p WHERE p.proname LIKE 'immo%' AND p.prosrc LIKE '%immo_process_signal(''' || ev || '''%')
           AND NOT EXISTS (SELECT 1 FROM process_template_steps_immo s WHERE s.emits_event_code = ev) THEN
            v_miss := v_miss || ev || ' ';
        END IF;
    END LOOP;
    IF v_miss <> '' THEN RAISE EXCEPTION 'Warteereignisse ohne Absender: %', v_miss; END IF;

    -- 2  offene Verweise: Zahl melden, Aufruf liefert Zählung
    r := immo_process_unresolved_refs(jsonb_build_object('only_counts', true));
    RAISE NOTICE 'offene Verweise: %', r;

    -- 3  Taktgeber: Frist mit Auslöser startet genau einen Vorgang, zweiter Lauf ändert nichts
    INSERT INTO parties_immo (id, party_type_code) VALUES (98001, 'natural_person');
    INSERT INTO owners_immo (id, party_id, short_name, valid_from) VALUES (98001, 98001, 'Beispiel Takt', '2000-01-01');
    v_o := 98001;
    INSERT INTO deadlines_immo (entity_type, entity_id, owner_id, deadline_type_code, title, due_on, status_code)
    VALUES ('owner', v_o, v_o, 'rent_index_due', 'Indexprüfung Beispiel', DATE '2026-09-30', 'open') RETURNING id INTO v_dl;
    r := immo_tick(jsonb_build_object('today', '2026-09-20', 'charges', false, 'recommendations', false));
    IF jsonb_array_length(COALESCE(r -> 'errors', '[]'::jsonb)) <> 0 THEN RAISE EXCEPTION 'Takt Fehler: %', r -> 'errors'; END IF;
    PERFORM pg_temp.assert_eq('vorgang_gestartet', (SELECT COUNT(*) FROM processes_immo WHERE dedupe_key = 'deadline:' || v_dl)::integer, 1);
    PERFORM pg_temp.assert_eq('frist_verknuepft', (SELECT process_id IS NOT NULL FROM deadlines_immo WHERE id = v_dl), true);
    SELECT COUNT(*) INTO v_before FROM processes_immo;
    r2 := immo_tick(jsonb_build_object('today', '2026-09-20', 'charges', false, 'recommendations', false));
    PERFORM pg_temp.assert_eq('takt_idempotent', (SELECT COUNT(*) FROM processes_immo)::integer, v_before);
    IF r2 ->> 'duration_ms' IS NULL THEN RAISE EXCEPTION 'Dauer fehlt: %', r2; END IF;
    PERFORM pg_temp.assert_eq('takt_protokoll', EXISTS (SELECT 1 FROM audit_logs_immo WHERE action_code = 'tick'), true);
    -- Frist liegt außerhalb des Vorlaufs: kein Start
    INSERT INTO deadlines_immo (entity_type, entity_id, owner_id, deadline_type_code, title, due_on, status_code)
    VALUES ('owner', v_o, v_o, 'rent_index_due', 'Indexprüfung spät', DATE '2027-06-30', 'open') RETURNING id INTO v_dl;
    PERFORM immo_tick(jsonb_build_object('today', '2026-09-20', 'charges', false, 'recommendations', false));
    PERFORM pg_temp.assert_eq('kein_fruehstart', (SELECT process_id IS NULL FROM deadlines_immo WHERE id = v_dl), true);
    RAISE NOTICE 'OK int-takt-ereignisse';
END $$;
ROLLBACK;
