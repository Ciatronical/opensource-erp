-- 708-p6-schreiben-versand.sql: Paket 6, Schriftverkehr: Platzhalter, offener Platzhalter sperrt den Versand, Serienbrief (ein Schreiben je Empfänger), Formerfordernis,
-- KI-Entwurf nur nach Freigabe, Zugang nach Regel aus Daten, Eingang, Akte, Kanalvorgabe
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
CREATE FUNCTION pg_temp.mk_tenant(p_name text, p_email boolean, p_street text DEFAULT 'Mieterweg 1') RETURNS integer LANGUAGE plpgsql AS $f$
DECLARE v_id integer;
BEGIN
    INSERT INTO parties_immo (party_type_code) VALUES ('natural_person') RETURNING id INTO v_id;
    INSERT INTO party_names_immo (party_id, name, valid_from) VALUES (v_id, p_name, DATE '2020-01-01');
    IF p_street IS NOT NULL THEN
        INSERT INTO party_addresses_immo (party_id, address_type_code, street, zipcode, city, valid_from) VALUES (v_id, 'main', p_street, '15344', 'Strausberg', DATE '2020-01-01');
    END IF;
    IF p_email THEN INSERT INTO party_contacts_immo (party_id, contact_type_code, value, valid_from) VALUES (v_id, 'email', lower(replace(p_name, ' ', '.')) || '@example.org', DATE '2020-01-01'); END IF;
    RETURN v_id;
END
$f$;
DO $$
DECLARE
    v_op integer; v_o integer; v_b integer; v_u integer; v_t1 integer; v_t2 integer; v_t3 integer; v_t4 integer; v_c1 integer; v_c2 integer; v_c3 integer; v_c4 integer; v_tpl bigint; v jsonb;
    v_com bigint; v_did bigint; v_n integer; v_batch integer; r record; v_ids jsonb; v_tpl_w bigint; v_com2 bigint; v_in bigint; v_ai bigint;
BEGIN
    PERFORM set_config('oserp.employee_id', '1119', true);
    DELETE FROM settings_immo WHERE setting_code = 'default_region_code';
    INSERT INTO settings_immo (setting_code, value_text, valid_from) VALUES ('default_region_code', 'DE-BB', DATE '2020-01-01');
    v_op := pg_temp.mk_tenant('Eigentümer Schreiben GmbH', true, 'Verwalterstraße 9');
    INSERT INTO owners_immo (party_id, code, short_name, management_type_code, valid_from) VALUES (v_op, 'P6-SV', 'Eigentümer SV', 'own', DATE '2020-01-01') RETURNING id INTO v_o;
    INSERT INTO buildings_immo (name, building_type_code, street, zipcode, city, valid_from) VALUES ('Haus Schreiben', 'apartment_building', 'Lindenweg 5', '15344', 'Strausberg', DATE '2000-01-01') RETURNING id INTO v_b;
    INSERT INTO units_immo (building_id, name, unit_type_code, valid_from) VALUES (v_b, 'WE 1', 'apartment', DATE '2000-01-01') RETURNING id INTO v_u;
    v_t1 := pg_temp.mk_tenant('Anna Muster', true);
    v_t2 := pg_temp.mk_tenant('Bernd Beispiel', false);
    v_t3 := pg_temp.mk_tenant('Clara Probe', true, NULL);
    v_t4 := pg_temp.mk_tenant('Dieter Leer', true);
    INSERT INTO contracts_immo (contract_type_code, title, owner_id, status_code, valid_from, term_type_code) VALUES ('lease_residential', 'Vertrag 1', v_o, 'active', DATE '2025-01-01', 'open_ended') RETURNING id INTO v_c1;
    INSERT INTO contracts_immo (contract_type_code, title, owner_id, status_code, valid_from, term_type_code) VALUES ('lease_residential', 'Vertrag 2', v_o, 'active', DATE '2025-01-01', 'open_ended') RETURNING id INTO v_c2;
    INSERT INTO contracts_immo (contract_type_code, title, owner_id, status_code, valid_from, term_type_code) VALUES ('lease_residential', 'Vertrag 3', v_o, 'active', DATE '2025-01-01', 'open_ended') RETURNING id INTO v_c3;
    INSERT INTO contracts_immo (contract_type_code, title, owner_id, status_code, valid_from, term_type_code) VALUES ('lease_residential', 'Vertrag 4 ohne Mieter', v_o, 'active', DATE '2025-01-01', 'open_ended') RETURNING id INTO v_c4;
    INSERT INTO contract_parties_immo (contract_id, party_id, role_type_code, is_primary, valid_from) VALUES (v_c1, v_t1, 'tenant', true, DATE '2025-01-01'), (v_c2, v_t2, 'tenant', true, DATE '2025-01-01'), (v_c3, v_t3, 'tenant', true, DATE '2025-01-01');
    INSERT INTO contract_objects_immo (contract_id, unit_id, object_role_code, valid_from) VALUES (v_c1, v_u, 'main', DATE '2025-01-01'), (v_c2, v_u, 'main', DATE '2025-01-01'), (v_c3, v_u, 'main', DATE '2025-01-01'), (v_c4, v_u, 'main', DATE '2025-01-01');

    -- Vorlage mit Baustein, Platzhaltern und einem Platzhalter ohne Datenquelle
    v_tpl := immo_template_save(jsonb_build_object('code', 'p6_hinweis', 'name', 'Hinweis P6', 'letter_type_code', 'circular', 'owner_id', v_o,
        'subject', 'Hinweis für <%tenant_name%>',
        'body', '<%block:block_salutation%><p>Wir informieren Sie zu <%unit_label%>. Frist bis <%consent_deadline%>. Anmerkung: <%free_note%></p>'));

    -- 1. Platzhalter werden aus den Daten aufgelöst; was ohne Quelle bleibt, bleibt sichtbar offen (nie geraten)
    v := immo_communication_draft(jsonb_build_object('template_id', v_tpl, 'entity', jsonb_build_object('contract_id', v_c1)));
    IF NOT (v ->> 'ok')::boolean THEN RAISE EXCEPTION 'Entwurf: %', v; END IF;
    v_com := (v ->> 'communication_id')::bigint;
    SELECT * INTO r FROM communications_immo WHERE id = v_com;
    IF r.status_code <> 'draft' OR r.subject <> 'Hinweis für Anna Muster' OR r.body_html NOT LIKE '%WE 1%' THEN RAISE EXCEPTION 'Rendering: %', to_jsonb(r); END IF;
    IF r.body_html NOT LIKE '%Anna Muster%' OR r.body_html LIKE '%block:%' THEN RAISE EXCEPTION 'Baustein nicht eingesetzt: %', r.body_html; END IF;
    v := immo_letter_unresolved(v_com);
    IF NOT (v ? 'consent_deadline' OR v @> '["consent_deadline"]'::jsonb) AND position('consent_deadline' IN v::text) = 0 THEN RAISE EXCEPTION 'Offener Platzhalter fehlt: %', v; END IF;
    RAISE NOTICE 'OK 708.1 Platzhalter und Bausteine aufgelöst, Offenes bleibt sichtbar';

    -- 2. Offener Platzhalter sperrt den Versand (Tor), es entsteht keine Versandzeile in Status sent/queued
    v := immo_communication_send(jsonb_build_object('communication_id', v_com, 'channel_code', 'eletter'));
    IF (v ->> 'sent')::boolean OR NOT (v ->> 'blocked')::boolean OR NOT EXISTS (SELECT 1 FROM jsonb_array_elements(v -> 'blocking') b WHERE b ->> 'rule_code' = 'LETTER-PLACEHOLDER-UNRESOLVED') THEN
        RAISE EXCEPTION 'Versand trotz offenem Platzhalter: %', left(v::text, 500);
    END IF;
    IF EXISTS (SELECT 1 FROM dispatches_immo WHERE communication_id = v_com AND status_code <> 'draft') THEN RAISE EXCEPTION 'Versandzeile trotz Sperre'; END IF;
    IF (SELECT status_code FROM communications_immo WHERE id = v_com) <> 'draft' THEN RAISE EXCEPTION 'Schreiben nicht mehr Entwurf'; END IF;
    RAISE NOTICE 'OK 708.2 Offener Platzhalter sperrt den Versand';

    -- 3. Werte nachtragen, dann geht der Versand (Kanal mit Zustellnachweis des Anbieters): Versandzeile queued
    v := immo_communication_update(jsonb_build_object('communication_id', v_com, 'values', jsonb_build_object('consent_deadline', '2027-03-31', 'free_note', 'Bitte <b>beachten</b>')));
    SELECT body_html INTO r FROM communications_immo WHERE id = v_com;
    IF r.body_html NOT LIKE '%31.03.2027%' THEN RAISE EXCEPTION 'Datumsformat: %', r.body_html; END IF;
    IF r.body_html LIKE '%<b>beachten</b>%' OR r.body_html NOT LIKE '%&lt;b&gt;%' THEN RAISE EXCEPTION 'Wert nicht HTML-sicher: %', r.body_html; END IF;
    v := immo_communication_send(jsonb_build_object('communication_id', v_com, 'channel_code', 'eletter'));
    IF NOT (v ->> 'ok')::boolean OR (v ->> 'blocked')::boolean OR NOT (v ->> 'queued')::boolean THEN RAISE EXCEPTION 'Versand: %', left(v::text, 600); END IF;
    v_did := (v ->> 'dispatch_id')::bigint;
    IF (SELECT status_code FROM dispatches_immo WHERE id = v_did) <> 'queued' OR (SELECT status_code FROM communications_immo WHERE id = v_com) <> 'ready' THEN RAISE EXCEPTION 'Zustand nach Versand'; END IF;
    PERFORM pg_temp.expect_fail(format($q$SELECT immo_communication_update('{"communication_id":%s,"subject":"neu"}'::jsonb)$q$, v_com), 'IMMO_COMMUNICATION_STATUS');
    RAISE NOTICE 'OK 708.3 Nachgetragene Werte (HTML-sicher) lösen die Sperre, Versand wird eingereiht';

    -- 4. Rückmeldungen und Zugang nach Regel (eletter: Zustelldatum laut Anbieter)
    PERFORM immo_dispatch_status(v_did, jsonb_build_object('event_code', 'sent', 'event_at', '2026-12-04T10:00:00+01'));
    v := immo_dispatch_status(v_did, jsonb_build_object('event_code', 'delivered', 'event_at', '2026-12-05T08:30:00+01'));
    IF v -> 'legal_receipt' ->> 'rule_code' <> 'delivery_date_provider' OR (v -> 'legal_receipt' ->> 'legal_receipt_at')::timestamptz <> '2026-12-05T08:30:00+01'::timestamptz THEN RAISE EXCEPTION 'Zugang eletter: %', v -> 'legal_receipt'; END IF;
    IF (SELECT status_code FROM communications_immo WHERE id = v_com) <> 'sent' THEN RAISE EXCEPTION 'Schreiben nicht auf sent'; END IF;
    PERFORM pg_temp.expect_fail(format($q$UPDATE dispatches_immo SET recipient_name = 'Fälschung' WHERE id = %s$q$, v_did), 'IMMO_LOCKED');
    UPDATE dispatches_immo SET cost_net = 1.20 WHERE id = v_did;
    RAISE NOTICE 'OK 708.4 Zustellung rechnet den Zugang nach Regel; versendete Zeile ist unveränderlich (Nachweise ergänzbar)';

    -- 5. Zugang als Datenregel: E-Mail = nächster Werktag nach Absendung (Freitag -> Montag); Regel in der Tabelle ändern ändert das Ergebnis
    PERFORM immo_party_channel_save(jsonb_build_object('party_id', v_t1, 'channel_code', 'email', 'consent_status_code', 'given', 'consent_source', 'Mietvertrag'));
    v_com2 := (immo_communication_draft(jsonb_build_object('body', '<p>Kurze Mitteilung</p>', 'subject', 'Mitteilung', 'letter_type_code', 'circular', 'entity', jsonb_build_object('contract_id', v_c1)))->>'communication_id')::bigint;
    v := immo_communication_send(jsonb_build_object('communication_id', v_com2, 'channel_code', 'email', 'mark_sent', true, 'sent_at', '2026-12-04T10:00:00+01'));
    IF NOT (v ->> 'sent')::boolean THEN RAISE EXCEPTION 'E-Mail-Versand: %', left(v::text, 500); END IF;
    v_did := (v ->> 'dispatch_id')::bigint;
    UPDATE dispatches_immo SET deadline_date = DATE '2026-12-07' WHERE id = v_did;
    v := immo_legal_receipt(v_did);
    IF (v ->> 'legal_receipt_at')::timestamptz::date <> DATE '2026-12-07' OR v ->> 'rule_code' <> 'next_working_day' OR NOT (v ->> 'within_deadline')::boolean THEN RAISE EXCEPTION 'Zugang E-Mail: %', v; END IF;
    UPDATE receipt_rule_params_immo SET working_days = 2 WHERE rule_code = 'next_working_day';
    v := immo_legal_receipt(v_did);
    IF (v ->> 'legal_receipt_at')::timestamptz::date <> DATE '2026-12-08' OR (v ->> 'within_deadline')::boolean THEN RAISE EXCEPTION 'Regel aus Daten wirkt nicht: %', v; END IF;
    UPDATE receipt_rule_params_immo SET working_days = 1 WHERE rule_code = 'next_working_day';
    RAISE NOTICE 'OK 708.5 Zugangsdatum nach Regel aus Daten (Werktage), Fristvergleich';

    v_com2 := (immo_communication_draft(jsonb_build_object('body', '<p>Mit Frist</p>', 'subject', 'Mit Frist', 'letter_type_code', 'circular', 'entity', jsonb_build_object('contract_id', v_c1)))->>'communication_id')::bigint;
    v := immo_communication_send(jsonb_build_object('communication_id', v_com2, 'channel_code', 'email', 'deadline_date', '2026-12-31'));
    IF (v ->> 'sent')::boolean OR NOT (v ->> 'blocked')::boolean OR NOT EXISTS (SELECT 1 FROM jsonb_array_elements(v -> 'blocking') b WHERE b ->> 'rule_code' = 'DISPATCH-PROOF-MISSING-FOR-DEADLINE-LETTER') THEN
        RAISE EXCEPTION 'Fristbrief ohne Nachweis darf nicht raus: %', left(v::text, 400);
    END IF;
    -- 6. Ohne belegbaren Zugang (Brief ohne Nachweis): kein erfundenes Datum
    v_com2 := (immo_communication_draft(jsonb_build_object('body', '<p>Brief</p>', 'subject', 'Brief', 'letter_type_code', 'circular', 'entity', jsonb_build_object('contract_id', v_c1)))->>'communication_id')::bigint;
    v := immo_communication_send(jsonb_build_object('communication_id', v_com2, 'channel_code', 'post_manual', 'mark_sent', true));
    IF NOT (v ->> 'sent')::boolean THEN RAISE EXCEPTION 'Briefversand: %', left(v::text, 500); END IF;
    PERFORM pg_temp.expect_fail(format($q$SELECT immo_legal_receipt(%s)$q$, v ->> 'dispatch_id'), 'IMMO_PROOF_MISSING');
    -- mit Zeugenerklärung (Datum aus dem Nachweis)
    v := immo_legal_receipt((v ->> 'dispatch_id')::bigint, jsonb_build_object('proof_code', 'witness_statement', 'receipt_on', '2026-12-10'));
    IF (v ->> 'legal_receipt_at')::timestamptz::date <> DATE '2026-12-10' THEN RAISE EXCEPTION 'Zeugenerklärung: %', v; END IF;
    RAISE NOTICE 'OK 708.6 Ohne Nachweis kein Zugangsdatum (IMMO_PROOF_MISSING), mit Zeugenerklärung nach Regel';

    -- 7. Serienbrief: ein Schreiben je Empfänger in einer Sammlung; Vertrag ohne Mieter wird gemeldet, nicht verschluckt
    v := immo_communication_draft(jsonb_build_object('template_id', v_tpl, 'selection', jsonb_build_object('contract_ids', jsonb_build_array(v_c1, v_c2, v_c3, v_c4)),
                'entity', jsonb_build_object('values', jsonb_build_object('consent_deadline', '2027-06-30', 'free_note', 'keine'))));
    IF (v ->> 'recipient_count')::int <> 3 OR jsonb_array_length(v -> 'communication_ids') <> 3 OR v ->> 'batch_id' IS NULL THEN RAISE EXCEPTION 'Serienbrief: %', left(v::text, 600); END IF;
    IF jsonb_array_length(v -> 'skipped') <> 1 OR v -> 'skipped' -> 0 ->> 'contract_id' <> v_c4::text THEN RAISE EXCEPTION 'Übersprungene: %', v -> 'skipped'; END IF;
    v_batch := (v ->> 'batch_id')::integer;
    SELECT count(DISTINCT recipient_summary) INTO v_n FROM communications_immo WHERE batch_id = v_batch;
    IF v_n <> 3 OR (SELECT count(*) FROM communications_immo WHERE batch_id = v_batch) <> 3 THEN RAISE EXCEPTION 'Je Empfänger ein Schreiben: %', v_n; END IF;
    IF EXISTS (SELECT 1 FROM communications_immo WHERE batch_id = v_batch AND body_html NOT LIKE '%' || split_part(recipient_summary, ' ', 1) || '%') THEN RAISE EXCEPTION 'Anrede passt nicht zum Empfänger'; END IF;
    RAISE NOTICE 'OK 708.7 Serienbrief: ein Schreiben je Empfänger, Vertrag ohne Mieter gemeldet';

    -- 8. Sammelversand: jedes einzeln durch Vorprüfung und Tor; Empfänger ohne Anschrift und ohne E-Mail bleibt Entwurf
    v := immo_communication_batch_send(v_batch, jsonb_build_object('channel_code', 'eletter'));
    v := COALESCE(v -> 'data', v);
    IF (v ->> 'sent_or_queued')::int <> 2 OR (v ->> 'blocked')::int <> 1 THEN RAISE EXCEPTION 'Sammelversand: %', left(v::text, 700); END IF;
    IF NOT EXISTS (SELECT 1 FROM communications_immo c JOIN jsonb_array_elements(v -> 'results') x ON (x ->> 'communication_id')::bigint = c.id WHERE c.status_code = 'draft' AND c.recipient_summary LIKE 'Clara%') THEN
        RAISE EXCEPTION 'Empfänger ohne Anschrift muss Entwurf bleiben: %', v;
    END IF;
    RAISE NOTICE 'OK 708.8 Sammelversand je Schreiben einzeln: Empfänger ohne Anschrift bleibt Entwurf';

    -- 9. Formerfordernis: Kündigung verlangt Schriftform, E-Mail erfüllt sie nicht, Übergabe von Hand schon
    v := immo_communication_draft(jsonb_build_object('template_code', 'termination_landlord', 'entity', jsonb_build_object('contract_id', v_c1, 'owner_id', v_o),
                'channel_code', 'email', 'as_of', CURRENT_DATE::text,
                'body', NULL));
    v_tpl_w := (v ->> 'communication_id')::bigint;
    v := immo_dispatch_prepare(jsonb_build_object('communication_id', v_tpl_w));
    IF v ->> 'form_requirement_code' <> 'written_form' OR NOT EXISTS (SELECT 1 FROM jsonb_array_elements(v -> 'blocking') b WHERE b ->> 'code' = 'form_not_satisfied') THEN RAISE EXCEPTION 'Formprüfung: %', v; END IF;
    v := immo_communication_send(jsonb_build_object('communication_id', v_tpl_w, 'channel_code', 'email'));
    IF (v ->> 'sent')::boolean OR NOT (v ->> 'blocked')::boolean THEN RAISE EXCEPTION 'Kündigung per E-Mail darf nicht raus: %', left(v::text, 400); END IF;
    v := immo_dispatch_prepare(jsonb_build_object('communication_id', v_tpl_w, 'channel_code', 'hand_delivery'));
    IF jsonb_array_length(v -> 'blocking') <> 0 THEN RAISE EXCEPTION 'Übergabe von Hand muss die Schriftform erfüllen: %', v -> 'blocking'; END IF;
    RAISE NOTICE 'OK 708.9 Schriftform: E-Mail abgelehnt, Übergabe von Hand zulässig';

    -- 10. KI-Entwurf ist nur ein Vorschlag bis zur Freigabe
    v := immo_communication_draft(jsonb_build_object('body', '<p>Entwurf der KI</p>', 'subject', 'KI-Entwurf', 'letter_type_code', 'circular', 'ai', true, 'entity', jsonb_build_object('contract_id', v_c1)));
    v_ai := (v ->> 'communication_id')::bigint;
    v := immo_communication_send(jsonb_build_object('communication_id', v_ai, 'channel_code', 'eletter'));
    IF (v ->> 'sent')::boolean OR NOT (v ->> 'blocked')::boolean OR NOT EXISTS (SELECT 1 FROM jsonb_array_elements(v -> 'blocking') b WHERE b ->> 'rule_code' = 'LET-AI-DRAFT-REVIEWED') THEN RAISE EXCEPTION 'KI-Entwurf ohne Freigabe: %', left(v::text, 400); END IF;
    PERFORM immo_communication_update(jsonb_build_object('communication_id', v_ai, 'ai_reviewed', true));
    v := immo_communication_send(jsonb_build_object('communication_id', v_ai, 'channel_code', 'eletter'));
    IF (v ->> 'blocked')::boolean THEN RAISE EXCEPTION 'Freigegebener KI-Entwurf: %', left(v::text, 400); END IF;
    RAISE NOTICE 'OK 708.10 KI-Entwurf: ohne Freigabe gesperrt, nach Freigabe versendbar';

    -- 11. Eingang, Akte, Kanalvorgabe
    v := immo_communication_receive(jsonb_build_object('type_code', 'letter', 'subject', 'Widerspruch des Mieters', 'body_text', 'Ich widerspreche.', 'entity', jsonb_build_object('contract_id', v_c1),
            'sender_party_id', v_t1, 'is_legally_relevant', true, 'answer_due_on', (CURRENT_DATE + 14)::text, 'in_reply_to_id', v_com));
    v_in := (v ->> 'communication_id')::bigint;
    IF v ->> 'deadline_id' IS NULL THEN RAISE EXCEPTION 'Antwortfrist fehlt: %', v; END IF;
    IF (SELECT thread_id FROM communications_immo WHERE id = v_in) <> (SELECT thread_id FROM communications_immo WHERE id = v_com) THEN RAISE EXCEPTION 'Faden'; END IF;
    v := immo_correspondence_file('contract', v_c1);
    v := COALESCE(v -> 'data', v);
    IF (v ->> 'total')::int < 3 OR NOT EXISTS (SELECT 1 FROM jsonb_array_elements(v -> 'communications') x WHERE x ->> 'direction_code' = 'in') OR NOT EXISTS (SELECT 1 FROM jsonb_array_elements(v -> 'communications') x WHERE x ->> 'direction_code' = 'out' AND x -> 'dispatch' IS NOT NULL) THEN RAISE EXCEPTION 'Akte: %', left(v::text, 400); END IF;
    v := immo_correspondence_file('contract', v_c1, jsonb_build_object('direction', 'in'));
    IF (COALESCE(v -> 'data', v) ->> 'total')::int <> 1 THEN RAISE EXCEPTION 'Akte Eingang: %', v; END IF;
    v := immo_party_channel_save(jsonb_build_object('party_id', v_t2, 'channel_code', 'email', 'is_preferred', true, 'consent_status_code', 'given', 'consent_source', 'Mietvertrag'));
    IF NOT (v ->> 'ok')::boolean THEN RAISE EXCEPTION 'Kanalvorgabe: %', v; END IF;
    RAISE NOTICE 'OK 708.11 Eingang mit Antwortfrist und Faden, Akte beider Richtungen, Kanalvorgabe';
END
$$;
ROLLBACK;
