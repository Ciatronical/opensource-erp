-- 605-plattform-protokoll.sql: Paket 5, Änderungsprotokoll (Trigger, Maskierung von Personendaten, Schreibschutz, Bereinigung, Abruf)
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
    v jsonb; v_p integer; v_n integer; v_id integer; v_log audit_logs_immo%ROWTYPE; v_cnt bigint;
BEGIN
    PERFORM set_config('oserp.employee_id', '1119', true);
    PERFORM set_config('oserp.audit_reason', 'Testlauf', true);
    -- Anlegen, Ändern, Löschen einer geführten Tabelle
    INSERT INTO plots_immo (code, name, valid_from) VALUES ('P5-A1', 'Auditgrundstück', DATE '2020-01-01') RETURNING id INTO v_id;
    SELECT * INTO v_log FROM audit_logs_immo WHERE table_name = 'plots_immo' AND record_id = v_id AND action_code = 'insert';
    IF v_log.id IS NULL OR v_log.employee_id <> 1119 OR v_log.reason <> 'Testlauf' OR v_log.entity_type <> 'plot' OR v_log.new_data ->> 'name' <> 'Auditgrundstück' OR v_log.transaction_id IS NULL THEN
        RAISE EXCEPTION 'Anlegen nicht korrekt protokolliert: %', to_jsonb(v_log);
    END IF;
    UPDATE plots_immo SET name = 'Auditgrundstück neu', note = 'n' WHERE id = v_id;
    SELECT * INTO v_log FROM audit_logs_immo WHERE table_name = 'plots_immo' AND record_id = v_id AND action_code = 'update';
    IF v_log.changed_columns IS DISTINCT FROM ARRAY['name', 'note'] OR v_log.old_data ->> 'name' <> 'Auditgrundstück' OR v_log.new_data ->> 'name' <> 'Auditgrundstück neu'
       OR jsonb_exists(v_log.old_data, 'code') THEN RAISE EXCEPTION 'Ändern: %', to_jsonb(v_log); END IF;
    -- nur ignorierte Spalten geändert: kein Eintrag (updated_at wird vom Trigger ohnehin gesetzt)
    SELECT count(*) INTO v_cnt FROM audit_logs_immo WHERE table_name = 'plots_immo' AND record_id = v_id;
    UPDATE plots_immo SET updated_by = 5 WHERE id = v_id;
    IF (SELECT count(*) FROM audit_logs_immo WHERE table_name = 'plots_immo' AND record_id = v_id) <> v_cnt THEN RAISE EXCEPTION 'Ignorierte Spalte erzeugte Eintrag'; END IF;
    -- unveränderte Zeile: kein Eintrag
    UPDATE plots_immo SET name = name WHERE id = v_id;
    IF (SELECT count(*) FROM audit_logs_immo WHERE table_name = 'plots_immo' AND record_id = v_id) <> v_cnt THEN RAISE EXCEPTION 'Leeres Update erzeugte Eintrag'; END IF;
    DELETE FROM plots_immo WHERE id = v_id;
    SELECT * INTO v_log FROM audit_logs_immo WHERE table_name = 'plots_immo' AND record_id = v_id AND action_code = 'delete';
    IF v_log.id IS NULL OR v_log.old_data ->> 'name' <> 'Auditgrundstück neu' THEN RAISE EXCEPTION 'Löschen: %', to_jsonb(v_log); END IF;

    -- Personendaten stehen nie im Klartext im Protokoll
    INSERT INTO parties_immo (party_type_code, tax_id, birth_date) VALUES ('natural_person', '12345678901', DATE '1980-05-05') RETURNING id INTO v_p;
    INSERT INTO party_names_immo (party_id, name, last_name, first_name, valid_from) VALUES (v_p, 'Erika Mustermann', 'Mustermann', 'Erika', DATE '2020-01-01');
    INSERT INTO party_addresses_immo (party_id, street, city, valid_from) VALUES (v_p, 'Musterweg 1', 'Musterstadt', DATE '2020-01-01');
    INSERT INTO party_bank_accounts_immo (party_id, iban, valid_from) VALUES (v_p, 'TESTKONTO-1', DATE '2020-01-01');
    UPDATE party_names_immo SET name = 'Erika Beispiel', last_name = 'Beispiel' WHERE party_id = v_p;
    IF EXISTS (SELECT 1 FROM audit_logs_immo WHERE table_name LIKE 'part%' AND (new_data::text ~ '(Mustermann|Beispiel|Musterweg|TESTKONTO|12345678901|1980)' OR old_data::text ~ '(Mustermann|Beispiel|Musterweg|TESTKONTO|12345678901|1980)')) THEN
        RAISE EXCEPTION 'Personendaten im Klartext im Protokoll';
    END IF;
    IF NOT EXISTS (SELECT 1 FROM audit_logs_immo WHERE table_name = 'party_names_immo' AND action_code = 'update' AND changed_columns @> ARRAY['name']) THEN RAISE EXCEPTION 'Namensänderung nicht protokolliert (nur Spaltennamen)'; END IF;

    -- Schreibschutz: weder ändern noch löschen
    PERFORM pg_temp.expect_fail($q$UPDATE audit_logs_immo SET reason = 'x'$q$, 'IMMO_AUDIT_READONLY');
    PERFORM pg_temp.expect_fail($q$DELETE FROM audit_logs_immo$q$, 'IMMO_AUDIT_READONLY');

    -- Ereignisse (Fassung 70 und 99)
    v_id := immo_audit_event('finalize', 'settlement', 55, 'Abrechnung festgeschrieben', jsonb_build_object('table', 'settlements_immo', 'version', 1));
    IF NOT EXISTS (SELECT 1 FROM audit_logs_immo WHERE id = v_id AND action_code = 'finalize' AND table_name = 'settlements_immo' AND record_id = 55 AND entity_type = 'settlement') THEN RAISE EXCEPTION 'Ereignis'; END IF;
    v_id := immo_audit('export', 'unbekannter_typ', 1, NULL);
    IF (SELECT entity_type FROM audit_logs_immo WHERE id = v_id) IS NOT NULL OR (SELECT table_name FROM audit_logs_immo WHERE id = v_id) <> 'api' THEN RAISE EXCEPTION 'Fassung 99 / unbekannter Typ'; END IF;

    -- Anbindung wiederholbar, ein- und ausschalten über die Konfiguration
    IF immo_attach_audit_all() < 60 THEN RAISE EXCEPTION 'attach_all'; END IF;
    UPDATE audit_tables_immo SET active = false WHERE code = 'plots_immo';
    PERFORM immo_attach_audit('plots_immo');
    IF EXISTS (SELECT 1 FROM pg_trigger WHERE tgname = 'trg_plots_immo_audit') THEN RAISE EXCEPTION 'Trigger bleibt nach Abschalten'; END IF;
    UPDATE audit_tables_immo SET active = true WHERE code = 'plots_immo';
    PERFORM immo_attach_audit('plots_immo');
    IF NOT EXISTS (SELECT 1 FROM pg_trigger WHERE tgname = 'trg_plots_immo_audit') THEN RAISE EXCEPTION 'Trigger fehlt nach Einschalten'; END IF;
    -- Schalter für Massenläufe
    PERFORM set_config('oserp.audit_off', 'on', true);
    SELECT count(*) INTO v_cnt FROM audit_logs_immo;
    INSERT INTO plots_immo (code, name, valid_from) VALUES ('P5-A2', 'ohne Protokoll', DATE '2020-01-01');
    IF (SELECT count(*) FROM audit_logs_immo) <> v_cnt THEN RAISE EXCEPTION 'audit_off wirkt nicht'; END IF;
    PERFORM set_config('oserp.audit_off', 'off', true);

    -- Abruf mit Filtern
    v := immo_audit_list('plot', NULL, 1119, NULL, NULL, 50);
    IF jsonb_array_length(v) < 1 THEN RAISE EXCEPTION 'Abruf ohne Treffer'; END IF;
    v := immo_audit_list(NULL, NULL, NULL, now() + interval '1 day', NULL, 10);
    IF jsonb_array_length(v) <> 0 THEN RAISE EXCEPTION 'Zeitfilter'; END IF;
    v := immo_audit_list(NULL, NULL, NULL, NULL, NULL, 2);
    IF jsonb_array_length(v) <> 2 THEN RAISE EXCEPTION 'Limit'; END IF;

    -- Bereinigung: Aufbewahrungsfrist des Protokolls (RET-AUDIT-LOG, 120 Monate) schützt
    PERFORM pg_temp.expect_fail($q$SELECT immo_audit_purge(CURRENT_DATE, false)$q$, 'IMMO_RETENTION_ACTIVE');
    PERFORM set_config('oserp.employee_id', '', true);   -- Systemzeile ändert nur die Wartung
    UPDATE retention_rules_immo SET retention_months = 1 WHERE code = 'RET-AUDIT-LOG';
    PERFORM set_config('oserp.employee_id', '1119', true);
    UPDATE audit_logs_immo SET occurred_at = occurred_at WHERE false;
    PERFORM set_config('oserp.immo_audit_purge', 'on', true);
    INSERT INTO audit_logs_immo (table_name, action_code, occurred_at) VALUES ('altlast', 'insert', now() - interval '3 months');
    PERFORM set_config('oserp.immo_audit_purge', 'off', true);
    v := immo_audit_purge((CURRENT_DATE - 60), true);
    IF (v ->> 'count')::integer <> 1 OR NOT (v ->> 'dry_run')::boolean THEN RAISE EXCEPTION 'Trockenlauf: %', v; END IF;
    IF NOT EXISTS (SELECT 1 FROM audit_logs_immo WHERE table_name = 'altlast') THEN RAISE EXCEPTION 'Trockenlauf löschte'; END IF;
    v := immo_audit_purge((CURRENT_DATE - 60), false);
    IF EXISTS (SELECT 1 FROM audit_logs_immo WHERE table_name = 'altlast') THEN RAISE EXCEPTION 'Bereinigung löschte nicht'; END IF;
    IF NOT EXISTS (SELECT 1 FROM audit_logs_immo WHERE action_code = 'delete' AND new_data ->> 'table' = 'audit_logs_immo') THEN RAISE EXCEPTION 'Bereinigung nicht protokolliert'; END IF;
    PERFORM pg_temp.expect_fail($q$UPDATE audit_logs_immo SET reason = 'x'$q$, 'IMMO_AUDIT_READONLY');   -- Sperre nach der Bereinigung wieder aktiv

    RAISE NOTICE 'OK 605-plattform-protokoll';
END
$$;
ROLLBACK;
