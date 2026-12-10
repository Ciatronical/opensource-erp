-- 707-p6-klaerung-fristen.sql: Paket 6, Klärungspunkte (sperrend, Antwort, Folgeaktion, Zurückstellen), Notizen, Fristen, Erinnerungen, Empfehlungen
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
-- Regelfunktion für den Empfehlungstest (nur in dieser Transaktion)
CREATE FUNCTION immo_rule_p6_test(p_owner integer, p_scope jsonb) RETURNS jsonb LANGUAGE sql AS $$
    SELECT jsonb_build_array(jsonb_build_object('entity_type', 'contract', 'entity_id', (p_scope ->> 'contract_id')::bigint, 'amount', 120, 'saving_per_year', 120, 'due_on', (CURRENT_DATE + 60)::text,
                                               'bucket', 'p6', 'evidence', jsonb_build_object('stand', p_scope ->> 'stand')))
$$;
DO $$
DECLARE
    v_p integer; v_o integer; v_c integer; v_cl bigint; v_cl2 bigint; v jsonb; v_n integer; v_dl bigint; v_dl2 bigint; v_rec integer; v_key text; r record; v_rule integer; v_note bigint;
BEGIN
    PERFORM set_config('oserp.employee_id', '1119', true);
    INSERT INTO parties_immo (party_type_code) VALUES ('natural_person') RETURNING id INTO v_p;
    INSERT INTO party_names_immo (party_id, name, valid_from) VALUES (v_p, 'Eigentümer Klärung (Test P6)', DATE '2020-01-01');
    INSERT INTO owners_immo (party_id, code, short_name, management_type_code, valid_from) VALUES (v_p, 'P6-KL', 'Eigentümer KL', 'own', DATE '2020-01-01') RETURNING id INTO v_o;
    INSERT INTO contracts_immo (contract_type_code, title, owner_id, valid_from, term_type_code) VALUES ('lease_residential', 'Vertrag Klärung', v_o, DATE '2020-01-01', 'open_ended') RETURNING id INTO v_c;

    -- 1. Sperrender Klärungspunkt sperrt das Festschreiben (Compliance-Tor), Zurückstellen hebt die Sperre nicht auf
    v_cl := immo_clarification_create(jsonb_build_object('entity_type', 'contract', 'entity_id', v_c, 'topic_code', 'data_conflict', 'question', 'Welche Miete gilt?',
            'answer_type_code', 'choice', 'choices', jsonb_build_array('A', 'B'), 'blocks_finalize', true, 'dedupe_key', 'p6test:1'));
    IF immo_clarification_create(jsonb_build_object('entity_type', 'contract', 'entity_id', v_c, 'topic_code', 'data_conflict', 'dedupe_key', 'p6test:1')) <> v_cl THEN RAISE EXCEPTION 'Doppelfrage'; END IF;
    v := immo_compliance_gate('contract', v_c);
    IF (v ->> 'can_finalize')::boolean OR NOT EXISTS (SELECT 1 FROM jsonb_array_elements(v -> 'blocking') b WHERE b ->> 'rule_code' = 'CLARIFICATION-BLOCKS-ENTITY') THEN RAISE EXCEPTION 'Sperre fehlt: %', left(v::text, 400); END IF;
    PERFORM immo_clarification_snooze(v_cl, CURRENT_DATE + 7);
    v := immo_compliance_gate('contract', v_c);
    IF NOT EXISTS (SELECT 1 FROM jsonb_array_elements(v -> 'blocking') b WHERE b ->> 'rule_code' = 'CLARIFICATION-BLOCKS-ENTITY') THEN RAISE EXCEPTION 'Zurückgestellt hebt Sperre auf'; END IF;
    PERFORM pg_temp.expect_fail(format($q$SELECT immo_clarification_snooze(%s, CURRENT_DATE - 1)$q$, v_cl), 'IMMO_PARAM');
    RAISE NOTICE 'OK 707.1 Sperrender Klärungspunkt blockiert das Festschreiben, Zurückstellen hebt nichts auf';

    -- 2. Falsche Antworten, richtige Antwort hebt die Sperre auf
    PERFORM pg_temp.expect_fail(format($q$SELECT immo_clarification_answer(%s, '{"value":"C"}'::jsonb)$q$, v_cl), 'IMMO_CHOICE_INVALID');
    PERFORM pg_temp.expect_fail(format($q$SELECT immo_clarification_answer(%s, '{"value":""}'::jsonb)$q$, v_cl), 'IMMO_ANSWER_INVALID');
    v := immo_clarification_answer(v_cl, '{"value":"B"}'::jsonb);
    IF NOT (v ->> 'ok')::boolean OR (SELECT answer_text FROM clarifications_immo WHERE id = v_cl) <> 'B' THEN RAISE EXCEPTION 'Antwort: %', v; END IF;
    v := immo_compliance_gate('contract', v_c);
    IF EXISTS (SELECT 1 FROM jsonb_array_elements(v -> 'blocking') b WHERE b ->> 'rule_code' = 'CLARIFICATION-BLOCKS-ENTITY') THEN RAISE EXCEPTION 'Sperre nach Antwort noch da'; END IF;
    PERFORM pg_temp.expect_fail(format($q$SELECT immo_clarification_answer(%s, '{"value":"A"}'::jsonb)$q$, v_cl), 'IMMO_NOT_OPEN');
    RAISE NOTICE 'OK 707.2 Antwortprüfung nach Antwortart, Antwort hebt die Sperre auf, nur einmal beantwortbar';

    -- 3. Folgeaktion: Wert setzen mit Herkunftsnachweis; Frist anlegen
    v_cl := immo_clarification_create(jsonb_build_object('entity_type', 'contract', 'entity_id', v_c, 'topic_code', 'data_conflict', 'question', 'Wann wurde unterschrieben?',
            'answer_type_code', 'date', 'follow_up_kind_code', 'set_field', 'follow_up_target_table', 'contracts_immo', 'follow_up_target_column', 'signed_on', 'follow_up_target_id', v_c));
    v := immo_clarification_answer(v_cl, '{"value":"15.02.2026"}'::jsonb);
    IF (SELECT signed_on FROM contracts_immo WHERE id = v_c) <> DATE '2026-02-15' OR v ->> 'follow_up_state_code' <> 'applied' THEN RAISE EXCEPTION 'Folgeaktion set_field: %', v; END IF;
    IF NOT EXISTS (SELECT 1 FROM value_sources_immo WHERE target_table = 'contracts_immo' AND target_id = v_c AND target_column = 'signed_on' AND source_code = 'manual') THEN RAISE EXCEPTION 'Herkunft fehlt'; END IF;
    v_cl := immo_clarification_create(jsonb_build_object('entity_type', 'contract', 'entity_id', v_c, 'topic_code', 'data_conflict', 'question', 'Zielspalte nicht vereinbart',
            'answer_type_code', 'text', 'follow_up_kind_code', 'set_field', 'follow_up_target_table', 'contracts_immo', 'follow_up_target_column', 'owner_id', 'follow_up_target_id', v_c));
    PERFORM pg_temp.expect_fail(format($q$SELECT immo_clarification_answer(%s, '"5"'::jsonb)$q$, v_cl), 'IMMO_TARGET_MISSING');
    IF (SELECT status_code FROM clarifications_immo WHERE id = v_cl) <> 'open' THEN RAISE EXCEPTION 'Fehlgeschlagene Folgeaktion hat den Punkt geschlossen'; END IF;
    RAISE NOTICE 'OK 707.3 Folgeaktion setzt nur vereinbarte Felder, mit Herkunftsnachweis; Fehler lässt die Frage offen';

    -- 4. Verwerfen nur mit Begründung; Liste
    PERFORM pg_temp.expect_fail(format($q$SELECT immo_clarification_dismiss(%s, 'kurz')$q$, v_cl), 'IMMO_REASON_REQUIRED');
    v := immo_clarification_dismiss(v_cl, 'Frage hat sich durch Rückruf erledigt');
    IF (SELECT status_code FROM clarifications_immo WHERE id = v_cl) <> 'dismissed' THEN RAISE EXCEPTION 'Verwerfen'; END IF;
    v_cl2 := immo_clarification_create(jsonb_build_object('entity_type', 'contract', 'entity_id', v_c, 'topic_code', 'data_conflict', 'question', 'Offene Frage', 'answer_type_code', 'text', 'blocks_finalize', true));
    v := immo_clarifications_list(jsonb_build_object('entity_type', 'contract', 'entity_id', v_c));
    IF (v -> 'clarifications' -> 0 ->> 'id')::bigint <> v_cl2 OR (v ->> 'blocking')::int <> 1 THEN RAISE EXCEPTION 'Liste: %', v; END IF;
    RAISE NOTICE 'OK 707.4 Verwerfen mit Begründung, Liste mit sperrenden zuerst';

    -- 5. Notizen
    v_note := immo_note_add('contract', v_c, 'info', 'Mieter bevorzugt E-Mail', jsonb_build_object('is_pinned', true));
    PERFORM immo_note_add('contract', v_c, 'info', 'Private Notiz', jsonb_build_object('visibility_code', 'author_only'));
    PERFORM pg_temp.expect_fail(format($q$SELECT immo_note_add('contract', %s, 'info', '  ')$q$, v_c), 'IMMO_PARAM');
    PERFORM pg_temp.expect_fail(format($q$SELECT immo_note_add('nichtda', %s, 'info', 'x')$q$, v_c), 'IMMO_NOTES_NOT_ALLOWED');
    v := immo_note_list('contract', v_c);
    IF jsonb_array_length(v -> 'notes') <> 2 OR (v -> 'notes' -> 0 ->> 'id')::bigint <> v_note THEN RAISE EXCEPTION 'Notizliste: %', v; END IF;
    PERFORM immo_note_update(v_note, 'Mieter bevorzugt Post');
    IF (SELECT body FROM notes_immo WHERE id = v_note) <> 'Mieter bevorzugt Post' THEN RAISE EXCEPTION 'Notiz ändern'; END IF;
    PERFORM set_config('oserp.employee_id', '1120', true);
    v := immo_note_list('contract', v_c);
    IF jsonb_array_length(v -> 'notes') <> 1 THEN RAISE EXCEPTION 'Persönliche Notiz sichtbar für Fremde: %', v; END IF;
    PERFORM pg_temp.expect_fail(format($q$SELECT immo_note_update(%s, 'fremd')$q$, v_note), 'IMMO_FORBIDDEN');
    PERFORM set_config('oserp.employee_id', '1119', true);
    RAISE NOTICE 'OK 707.5 Notizen: angeheftet zuerst, persönliche nur für den Verfasser, Änderung nur durch den Verfasser';

    -- 6. Fristen: Vorlauf aus dem Fristtyp, Regelberechnung, Wiederholung
    v_dl := immo_deadline_create(jsonb_build_object('entity_type', 'contract', 'entity_id', v_c, 'deadline_type_code', 'appointment', 'due_on', (CURRENT_DATE + 20)::text, 'repeat_rule_code', 'yearly'));
    SELECT * INTO r FROM deadlines_immo WHERE id = v_dl;
    IF r.lead_days <> 7 OR r.remind_on <> r.due_on - 7 OR r.status_code <> 'open' OR r.owner_id <> v_o THEN RAISE EXCEPTION 'Frist: %', to_jsonb(r); END IF;
    PERFORM pg_temp.expect_fail(format($q$SELECT immo_deadline_create('{"entity_type":"contract","entity_id":%s,"due_on":"2026-01-01","deadline_type_code":"unbekannt"}'::jsonb)$q$, v_c), 'IMMO_PARAM');
    PERFORM pg_temp.expect_fail(format($q$SELECT immo_deadline_create('{"entity_type":"contract","entity_id":%s}'::jsonb)$q$, v_c), 'IMMO_PARAM');
    PERFORM pg_temp.expect_fail(format($q$SELECT immo_deadline_create('{"entity_type":"contract","entity_id":%s,"due_on":"2026-01-01","repeat_rule_code":"custom_months"}'::jsonb)$q$, v_c), 'IMMO_PARAM');
    v := immo_deadline_done(v_dl, 'erledigt im Test');
    v_dl2 := (v ->> 'next_deadline_id')::bigint;
    IF v_dl2 IS NULL OR (SELECT due_on FROM deadlines_immo WHERE id = v_dl2) <> r.due_on + interval '12 months' OR (SELECT status_code FROM deadlines_immo WHERE id = v_dl) <> 'done' THEN RAISE EXCEPTION 'Wiederholung: %', v; END IF;
    PERFORM pg_temp.expect_fail(format($q$SELECT immo_deadline_done(%s)$q$, v_dl), 'IMMO_NOT_OPEN');
    v := immo_deadline_create_task(v_dl2);
    IF NOT (v ->> 'ok')::boolean THEN RAISE EXCEPTION 'Aufgabe: %', v; END IF;
    RAISE NOTICE 'OK 707.6 Fristen: Vorlauf aus dem Fristtyp, Wiederholung erzeugt die nächste, doppeltes Erledigen abgelehnt';

    -- 7. Erinnerungen: eigene Quellen, fehlende Quellen werden übersprungen und gemeldet, Zurückstellen und Quittieren
    v_dl2 := immo_deadline_create(jsonb_build_object('entity_type', 'contract', 'entity_id', v_c, 'due_on', (CURRENT_DATE + 3)::text, 'lead_days', 5, 'title', 'Bald fällig'));
    -- eine Quelle ohne Funktion (Testquelle) muss als übersprungen gemeldet werden
    INSERT INTO reminder_sources_immo (code, name, function_name, entity_type_code) VALUES ('zz_t707_missing', 'Testquelle ohne Funktion', 'immo_due_zz_t707_missing', 'contract');
    v := immo_reminders_all(CURRENT_DATE, jsonb_build_object('owner_id', v_o));
    IF NOT (v ->> 'ok')::boolean THEN RAISE EXCEPTION 'Erinnerungen: %', left(v::text, 300); END IF;
    v := COALESCE(v -> 'data', v);
    IF NOT EXISTS (SELECT 1 FROM jsonb_array_elements(v -> 'reminders') x WHERE x ->> 'source' = 'deadlines_table' AND (x ->> 'entity_id')::bigint = v_dl2) THEN RAISE EXCEPTION 'Frist fehlt in Erinnerungen: %', left(v::text, 600); END IF;
    IF NOT EXISTS (SELECT 1 FROM jsonb_array_elements(v -> 'reminders') x WHERE x ->> 'source' = 'clarifications_open' AND (x ->> 'entity_id')::bigint = v_cl2) THEN RAISE EXCEPTION 'Klärung fehlt in Erinnerungen'; END IF;
    IF jsonb_array_length(v -> 'skipped') = 0 THEN RAISE EXCEPTION 'Übersprungene Quellen müssen gemeldet werden'; END IF;
    IF NOT EXISTS (SELECT 1 FROM jsonb_array_elements(v -> 'skipped') s WHERE s ->> 'reason' IN ('function_missing', 'error')) THEN RAISE EXCEPTION 'Grund der Übersprungenen'; END IF;
    SELECT x ->> 'reminder_key' INTO v_key FROM jsonb_array_elements(v -> 'reminders') x WHERE x ->> 'source' = 'clarifications_open' AND (x ->> 'entity_id')::bigint = v_cl2;
    PERFORM immo_reminder_act(v_key, 'snoozed', CURRENT_DATE + 5);
    v := immo_reminders_all(CURRENT_DATE, jsonb_build_object('owner_id', v_o)); v := COALESCE(v -> 'data', v);
    IF EXISTS (SELECT 1 FROM jsonb_array_elements(v -> 'reminders') x WHERE x ->> 'reminder_key' = v_key) THEN RAISE EXCEPTION 'Zurückgestellte Erinnerung noch sichtbar'; END IF;
    v := immo_reminders_all(CURRENT_DATE + 6, jsonb_build_object('owner_id', v_o)); v := COALESCE(v -> 'data', v);
    IF NOT EXISTS (SELECT 1 FROM jsonb_array_elements(v -> 'reminders') x WHERE x ->> 'reminder_key' = v_key) THEN RAISE EXCEPTION 'Erinnerung kommt nach Ablauf nicht wieder'; END IF;
    PERFORM immo_reminder_act(v_key, 'dismissed', NULL, 'erledigt');
    v := immo_reminders_all(CURRENT_DATE + 6, jsonb_build_object('owner_id', v_o)); v := COALESCE(v -> 'data', v);
    IF EXISTS (SELECT 1 FROM jsonb_array_elements(v -> 'reminders') x WHERE x ->> 'reminder_key' = v_key) THEN RAISE EXCEPTION 'Verworfene Erinnerung noch sichtbar'; END IF;
    PERFORM pg_temp.expect_fail($q$SELECT immo_reminder_act('kaputt', 'dismissed')$q$, 'IMMO_PARAM');
    SELECT count(*) INTO v_n FROM immo_reminders(CURRENT_DATE, jsonb_build_object('owner_id', v_o));
    IF v_n < 1 THEN RAISE EXCEPTION 'Tabellenform liefert nichts'; END IF;
    RAISE NOTICE 'OK 707.7 Erinnerungen: Quellen gesammelt, fehlende gemeldet, Zurückstellen und Verwerfen je Schlüssel';

    -- 8. Empfehlungen: Regel (Daten) -> Empfehlung, Dublette, verworfen bleibt verworfen bis sich der Beleg ändert
    INSERT INTO recommendation_rules_immo (code, name, category_code, valid_from, trigger_function, text_key, priority_code, active, sort)
        VALUES ('p6_test', 'Testempfehlung', (SELECT category_code FROM recommendation_rules_immo LIMIT 1), DATE '2020-01-01', 'immo_rule_p6_test', 'immo.rec.p6_test', 'normal', true, 9999) RETURNING id INTO v_rule;
    v := immo_recommendations_refresh(v_o, jsonb_build_object('contract_id', v_c, 'stand', 'eins'));
    IF (v ->> 'created')::int <> 1 THEN RAISE EXCEPTION 'Erste Auswertung: %', v; END IF;
    IF jsonb_array_length(v -> 'missing_functions') = 0 THEN RAISE EXCEPTION 'Fehlende Regelfunktionen müssen gemeldet werden'; END IF;
    v := immo_recommendations_refresh(v_o, jsonb_build_object('contract_id', v_c, 'stand', 'eins'));
    IF (v ->> 'created')::int <> 0 OR (v ->> 'updated')::int <> 1 THEN RAISE EXCEPTION 'Dublette: %', v; END IF;
    SELECT id INTO v_rec FROM recommendations_immo WHERE rule_id = v_rule AND status_code = 'open';
    v := immo_recommendation_decide(v_rec, 'dismissed', 'Nicht sinnvoll');
    v := immo_recommendations_refresh(v_o, jsonb_build_object('contract_id', v_c, 'stand', 'eins'));
    IF (v ->> 'created')::int <> 0 THEN RAISE EXCEPTION 'Verworfene kommt wieder: %', v; END IF;
    v := immo_recommendations_refresh(v_o, jsonb_build_object('contract_id', v_c, 'stand', 'zwei'));
    IF (v ->> 'created')::int <> 1 OR (v ->> 'superseded')::int <> 1 THEN RAISE EXCEPTION 'Geänderter Beleg: %', v; END IF;
    SELECT id INTO v_rec FROM recommendations_immo WHERE rule_id = v_rule AND status_code = 'open';
    v := immo_recommendation_decide(v_rec, 'accepted');
    IF v ->> 'deadline_id' IS NULL THEN RAISE EXCEPTION 'Annahme legt keine Frist an: %', v; END IF;
    PERFORM pg_temp.expect_fail(format($q$SELECT immo_recommendation_decide(%s, 'accepted')$q$, v_rec), 'IMMO_NOT_OPEN');
    PERFORM pg_temp.expect_fail(format($q$SELECT immo_recommendation_decide(%s, 'vielleicht')$q$, v_rec + 1000), 'IMMO_NOT_FOUND');
    v := immo_recommendations_list(jsonb_build_object('status', jsonb_build_array('accepted', 'superseded'), 'owner_id', v_o));
    IF jsonb_array_length(COALESCE(v -> 'recommendations', v -> 'data' -> 'recommendations')) < 2 THEN RAISE EXCEPTION 'Empfehlungsliste: %', left(v::text, 300); END IF;
    RAISE NOTICE 'OK 707.8 Empfehlungen: Regel aus Daten, Dublette, verworfen bleibt verworfen bis der Beleg sich ändert, Annahme legt Frist an';
END
$$;
ROLLBACK;
