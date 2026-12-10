-- 606-plattform-rechtspruefung.sql: Paket 5, Rechtsprüfung (A14): Lauf, Idempotenz, Gate, Bestätigung, Abschalten, späte Bindung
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
-- Testregelfunktionen (Fachpakete liefern später eigene); die Entität ist ein Grundstück
CREATE FUNCTION immo_rule_t_block(p_id bigint, p_ctx jsonb) RETURNS jsonb LANGUAGE sql STABLE AS $f$
    SELECT COALESCE(jsonb_agg(jsonb_build_object('message', 'Notiz ist schlecht', 'fingerprint_parts', 'note=' || p.note, 'details', jsonb_build_object('note', p.note))), '[]'::jsonb)
      FROM plots_immo p WHERE p.id = p_id AND p.note LIKE 'bad%'
$f$;
CREATE FUNCTION immo_rule_t_warn(p_id bigint, p_ctx jsonb) RETURNS jsonb LANGUAGE sql STABLE AS $f$
    SELECT COALESCE(jsonb_agg(jsonb_build_object('message', 'Name enthält warn: ' || p.name, 'fingerprint_parts', 'name=' || p.name)), '[]'::jsonb)
      FROM plots_immo p WHERE p.id = p_id AND p.name LIKE '%warn%'
$f$;
CREATE FUNCTION immo_rule_t_info(p_id bigint, p_ctx jsonb) RETURNS jsonb LANGUAGE sql STABLE AS $f$
    SELECT jsonb_build_array(jsonb_build_object('message', 'Nur ein Hinweis', 'fingerprint_parts', 'x'))
$f$;
CREATE FUNCTION immo_rule_t_err(p_id bigint, p_ctx jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE AS $f$
BEGIN RAISE EXCEPTION 'Regel kaputt'; END
$f$;
CREATE FUNCTION immo_rule_t_two(p_id bigint, p_ctx jsonb) RETURNS jsonb LANGUAGE sql STABLE AS $f$
    SELECT jsonb_build_array(jsonb_build_object('message', 'Erster', 'fingerprint_parts', 'a'), jsonb_build_object('message', 'Zweiter', 'fingerprint_parts', 'b', 'severity_code', 'info'))
$f$;
CREATE FUNCTION immo_rule_t_ctx(p_id bigint, p_ctx jsonb) RETURNS jsonb LANGUAGE sql STABLE AS $f$
    SELECT CASE WHEN p_ctx ->> 'trigger' = 'finalize' AND p_ctx ->> 'wunsch' = 'ja' AND p_ctx ->> 'entity_type' = 'plot' THEN jsonb_build_object('message', 'Kontext angekommen') ELSE NULL END
$f$;
DO $$
DECLARE
    v jsonb; v_plot integer; v_f bigint; v_n integer; v_id1 bigint; v_rid integer; v_e1 integer := 1119; v_run bigint;
BEGIN
    UPDATE compliance_rules_immo SET active = false WHERE code NOT LIKE 'T-%';
    INSERT INTO compliance_rules_immo (code, name, area_code, severity_code, applies_to_entity_type, rule_function, requires_reason, is_deviation, can_be_disabled, run_on_save, run_on_finalize, valid_from, is_system, status_code) VALUES
        ('T-BLOCK', 'Testregel sperrend', 'platform', 'blocking', 'plot', 'immo_rule_t_block', true, false, false, true, true, DATE '2020-01-01', false, 'verified'),
        ('T-WARN', 'Testregel warnend', 'platform', 'warning', 'plot', 'immo_rule_t_warn', true, true, true, false, true, DATE '2020-01-01', false, 'verified'),
        ('T-INFO', 'Testregel Hinweis', 'platform', 'info', 'plot', 'immo_rule_t_info', false, false, true, false, true, DATE '2020-01-01', false, 'verified'),
        ('T-NOFN', 'Testregel ohne Funktion', 'platform', 'blocking', 'plot', NULL, true, false, false, false, true, DATE '2020-01-01', false, 'verified'),
        ('T-OTHER', 'Regel für anderen Typ', 'platform', 'blocking', 'unit', 'immo_rule_t_block', true, false, false, false, true, DATE '2020-01-01', false, 'verified');
    INSERT INTO plots_immo (code, name, note, valid_from) VALUES ('P5-C1', 'Prüfgrundstück', 'gut', DATE '2020-01-01') RETURNING id INTO v_plot;

    -- 1. Lauf ohne Befund: Regeln ohne Funktion sind "nicht geprüft", nie bestanden
    v := immo_compliance_run('plot', v_plot, 'finalize');
    IF NOT (v ->> 'can_finalize')::boolean OR (v ->> 'rules_checked')::integer <> 3 OR (v ->> 'rules_total')::integer <> 4 THEN RAISE EXCEPTION 'Lauf 1: %', v; END IF;
    IF NOT EXISTS (SELECT 1 FROM jsonb_array_elements(v -> 'not_checked') n WHERE n ->> 'code' = 'T-NOFN') THEN RAISE EXCEPTION 'T-NOFN nicht ausgewiesen: %', v -> 'not_checked'; END IF;
    IF EXISTS (SELECT 1 FROM compliance_findings_immo WHERE rule_code = 'T-NOFN') THEN RAISE EXCEPTION 'Befund für Regel ohne Funktion'; END IF;
    IF NOT EXISTS (SELECT 1 FROM immo_rules_missing_functions() m WHERE m.code = 'T-NOFN') THEN RAISE EXCEPTION 'missing_functions'; END IF;
    -- Info-Befund zählt nicht gegen can_finalize
    IF (v -> 'counts' ->> 'info')::integer <> 1 THEN RAISE EXCEPTION 'info: %', v -> 'counts'; END IF;

    -- 2. Sperrender Befund, Idempotenz, Gate
    UPDATE plots_immo SET note = 'bad 1' WHERE id = v_plot;
    v := immo_compliance_run('plot', v_plot, 'manual');
    IF (v ->> 'can_finalize')::boolean OR (v -> 'counts' ->> 'blocking')::integer <> 1 THEN RAISE EXCEPTION 'Lauf 2: %', v; END IF;
    SELECT id INTO v_id1 FROM compliance_findings_immo WHERE rule_code = 'T-BLOCK' AND entity_id = v_plot;
    IF (SELECT blocks_finalize FROM compliance_findings_immo WHERE id = v_id1) IS NOT TRUE OR (SELECT status_code FROM compliance_findings_immo WHERE id = v_id1) <> 'open' THEN RAISE EXCEPTION 'Befund nicht offen/sperrend'; END IF;
    v := immo_compliance_run('plot', v_plot, 'manual');
    v := immo_compliance_run('plot', v_plot, 'finalize');
    SELECT count(*) INTO v_n FROM compliance_findings_immo WHERE rule_code = 'T-BLOCK' AND entity_id = v_plot;
    IF v_n <> 1 THEN RAISE EXCEPTION 'Befund doppelt angelegt: %', v_n; END IF;
    IF (SELECT last_run_id FROM compliance_findings_immo WHERE id = v_id1) <> (v ->> 'run_id')::bigint THEN RAISE EXCEPTION 'last_run_id nicht gesetzt'; END IF;
    IF (SELECT first_run_id FROM compliance_findings_immo WHERE id = v_id1) = (v ->> 'run_id')::bigint THEN RAISE EXCEPTION 'first_run_id verändert'; END IF;
    v := immo_compliance_gate('plot', v_plot);
    IF (v ->> 'can_finalize')::boolean OR jsonb_array_length(v -> 'blocking') <> 1 OR jsonb_array_length(v -> 'confirmed') <> 0 OR (v ->> 'run_id') IS NULL THEN RAISE EXCEPTION 'Gate sperrt nicht: %', v; END IF;
    IF (SELECT trigger_code FROM compliance_runs_immo WHERE id = (v ->> 'run_id')::bigint) <> 'finalize' THEN RAISE EXCEPTION 'Gate-Lauf ohne Auslöser finalize'; END IF;
    IF (SELECT can_finalize FROM compliance_runs_immo WHERE id = (v ->> 'run_id')::bigint) THEN RAISE EXCEPTION 'Lauf can_finalize'; END IF;
    -- sperrende Befunde sind nicht bestätigbar
    PERFORM pg_temp.expect_fail(format($q$SELECT immo_compliance_confirm(%s, 'Ich weiß es besser, wirklich')$q$, v_id1), 'IMMO_NOT_CONFIRMABLE');
    -- ... außer die Regel lässt es ausdrücklich zu
    UPDATE compliance_rules_immo SET params = '{"allow_confirm_blocking": true}'::jsonb WHERE code = 'T-BLOCK';
    v := immo_compliance_confirm(v_id1, 'Bewusst so belassen, Mieter einverstanden');
    IF (v ->> 'status_code') <> 'confirmed' THEN RAISE EXCEPTION 'Bestätigung sperrend mit Zulassung: %', v; END IF;
    v := immo_compliance_gate('plot', v_plot);
    IF NOT (v ->> 'can_finalize')::boolean OR jsonb_array_length(v -> 'confirmed') <> 1 THEN RAISE EXCEPTION 'Gate nach Bestätigung: %', v; END IF;
    UPDATE compliance_rules_immo SET params = NULL WHERE code = 'T-BLOCK';
    -- 3. Behoben: Befund wird geschlossen
    UPDATE plots_immo SET note = 'gut' WHERE id = v_plot;
    v := immo_compliance_run('plot', v_plot, 'finalize');
    IF (SELECT status_code FROM compliance_findings_immo WHERE id = v_id1) <> 'resolved' OR (SELECT resolved_at FROM compliance_findings_immo WHERE id = v_id1) IS NULL THEN RAISE EXCEPTION 'nicht geschlossen'; END IF;
    -- Wiederkehr: gleicher Fingerabdruck, wieder offen, Bestätigung gelöscht
    UPDATE plots_immo SET note = 'bad 1' WHERE id = v_plot;
    PERFORM immo_compliance_run('plot', v_plot, 'finalize');
    IF (SELECT status_code FROM compliance_findings_immo WHERE id = v_id1) <> 'open' OR (SELECT confirmed_at FROM compliance_findings_immo WHERE id = v_id1) IS NOT NULL OR (SELECT resolved_at FROM compliance_findings_immo WHERE id = v_id1) IS NOT NULL THEN
        RAISE EXCEPTION 'Wiederkehr nicht wieder offen';
    END IF;
    -- geänderter Sachverhalt (andere Fingerabdruck-Teile): neuer Befund, alter behoben
    UPDATE plots_immo SET note = 'bad 2' WHERE id = v_plot;
    PERFORM immo_compliance_run('plot', v_plot, 'finalize');
    IF (SELECT count(*) FROM compliance_findings_immo WHERE rule_code = 'T-BLOCK' AND entity_id = v_plot) <> 2 OR (SELECT status_code FROM compliance_findings_immo WHERE id = v_id1) <> 'resolved' THEN RAISE EXCEPTION 'neuer Sachverhalt'; END IF;
    UPDATE plots_immo SET note = 'gut' WHERE id = v_plot;
    PERFORM immo_compliance_run('plot', v_plot, 'finalize');

    -- 4. Warnender Befund: Bestätigung mit Begründung, Ausdruck, Beständigkeit
    UPDATE plots_immo SET name = 'warn eins' WHERE id = v_plot;
    v := immo_compliance_gate('plot', v_plot);
    IF (v ->> 'can_finalize')::boolean OR jsonb_array_length(v -> 'warning_open') <> 1 THEN RAISE EXCEPTION 'unbestätigte Warnung sperrt nicht: %', v; END IF;
    SELECT id INTO v_f FROM compliance_findings_immo WHERE rule_code = 'T-WARN' AND entity_id = v_plot AND status_code = 'open';
    PERFORM pg_temp.expect_fail(format($q$SELECT immo_compliance_confirm(%s, 'kurz')$q$, v_f), 'IMMO_REASON_REQUIRED');
    PERFORM pg_temp.expect_fail($q$SELECT immo_compliance_confirm(999999, 'Begründung lang genug')$q$, 'IMMO_NOT_FOUND');
    PERFORM set_config('oserp.employee_id', v_e1::text, true);
    v := immo_compliance_confirm(v_f, 'Mit dem Mieter besprochen und schriftlich vereinbart');
    IF NOT (v ->> 'print_in_document')::boolean OR (SELECT confirmed_by FROM compliance_findings_immo WHERE id = v_f) <> v_e1 THEN RAISE EXCEPTION 'Bestätigung: %', v; END IF;
    PERFORM pg_temp.expect_fail(format($q$SELECT immo_compliance_confirm(%s, 'Zweite Bestätigung gleicher Befund')$q$, v_f), 'IMMO_NOT_OPEN');
    IF NOT EXISTS (SELECT 1 FROM audit_logs_immo WHERE action_code = 'confirm_deviation' AND new_data ->> 'finding_id' = v_f::text) THEN RAISE EXCEPTION 'Bestätigung nicht protokolliert'; END IF;
    v := immo_compliance_gate('plot', v_plot);
    IF NOT (v ->> 'can_finalize')::boolean OR jsonb_array_length(v -> 'confirmed') <> 1 THEN RAISE EXCEPTION 'Gate nach Warnbestätigung: %', v; END IF;
    v := immo_compliance_document_notes('plot', v_plot);
    IF jsonb_array_length(v) <> 1 OR v -> 0 ->> 'confirmation_reason' NOT LIKE 'Mit dem Mieter%' OR v -> 0 ->> 'confirmed_by_name' IS NULL THEN RAISE EXCEPTION 'Ausdruckshinweise: %', v; END IF;
    -- erneuter Lauf: Bestätigung bleibt
    PERFORM immo_compliance_run('plot', v_plot, 'finalize');
    IF (SELECT status_code FROM compliance_findings_immo WHERE id = v_f) <> 'confirmed' THEN RAISE EXCEPTION 'Bestätigung verloren'; END IF;
    -- Sachverhalt ändert sich: neue Bestätigungspflicht
    UPDATE plots_immo SET name = 'warn zwei' WHERE id = v_plot;
    v := immo_compliance_gate('plot', v_plot);
    IF (v ->> 'can_finalize')::boolean THEN RAISE EXCEPTION 'neue Warnung braucht neue Bestätigung: %', v; END IF;
    IF jsonb_array_length(immo_compliance_document_notes('plot', v_plot)) <> 0 THEN RAISE EXCEPTION 'überholte Abweichung im Ausdruck'; END IF;
    UPDATE plots_immo SET name = 'Prüfgrundstück' WHERE id = v_plot;
    PERFORM immo_compliance_run('plot', v_plot, 'finalize');

    -- 5. Mehrere Befunde je Regel, Schwere je Befund, Fehler einer Regel werden gemeldet
    UPDATE compliance_rules_immo SET active = true WHERE code = 'T-OTHER';   -- für anderen Entitätstyp: läuft nicht
    INSERT INTO compliance_rules_immo (code, name, area_code, severity_code, applies_to_entity_type, rule_function, run_on_finalize, valid_from, is_system, status_code) VALUES
        ('T-TWO', 'Zwei Befunde', 'platform', 'warning', 'plot', 'immo_rule_t_two', true, DATE '2020-01-01', false, 'verified'),
        ('T-ERR', 'Kaputte Regel', 'platform', 'blocking', 'plot', 'immo_rule_t_err', true, DATE '2020-01-01', false, 'verified'),
        ('T-CTX', 'Kontext', 'platform', 'info', 'plot', 'immo_rule_t_ctx', true, DATE '2020-01-01', false, 'verified');
    v := immo_compliance_run('plot', v_plot, 'finalize', '{"wunsch": "ja"}'::jsonb);
    IF (SELECT count(*) FROM compliance_findings_immo WHERE rule_code = 'T-TWO' AND entity_id = v_plot AND status_code = 'open') <> 2 THEN RAISE EXCEPTION 'zwei Befunde einer Regel'; END IF;
    IF (SELECT severity_code FROM compliance_findings_immo WHERE rule_code = 'T-TWO' AND message = 'Zweiter') <> 'info' THEN RAISE EXCEPTION 'Schwere je Befund'; END IF;
    SELECT * INTO v_f, v_n FROM (SELECT id, 1 FROM compliance_findings_immo WHERE rule_code = 'T-ERR' AND entity_id = v_plot) q;
    IF v_f IS NULL THEN RAISE EXCEPTION 'Fehler der Regel wurde verschluckt'; END IF;
    -- Gegenprüfung: eine sperrende Regel, die nicht prüfbar ist, bleibt sperrend (sonst wäre sie als Warnung bestätigbar und das Tor umgehbar)
    IF (SELECT severity_code FROM compliance_findings_immo WHERE id = v_f) <> 'blocking' OR (SELECT message FROM compliance_findings_immo WHERE id = v_f) NOT LIKE '%Regel kaputt%' THEN RAISE EXCEPTION 'Fehlerbefund'; END IF;
    IF NOT EXISTS (SELECT 1 FROM compliance_findings_immo WHERE rule_code = 'T-CTX' AND entity_id = v_plot AND message = 'Kontext angekommen') THEN RAISE EXCEPTION 'Kontext kommt nicht an'; END IF;
    IF (SELECT count(*) FROM compliance_findings_immo WHERE rule_code = 'T-OTHER') <> 0 THEN RAISE EXCEPTION 'Regel anderer Entität lief'; END IF;
    -- die anderen Regeln liefen weiter (Befund bleibt)
    IF (v ->> 'rules_checked')::integer < 6 THEN RAISE EXCEPTION 'Lauf brach nach Regelfehler ab: %', v ->> 'rules_checked'; END IF;

    -- 6. Auslöser: save läuft nur Regeln mit run_on_save; die Einstellung kann es abschalten
    v := immo_compliance_run('plot', v_plot, 'save');
    IF (v ->> 'rules_checked')::integer <> 1 THEN RAISE EXCEPTION 'save: nur T-BLOCK: %', v ->> 'rules_checked'; END IF;
    PERFORM immo_setting_set('compliance_run_on_save', 'false', NULL, NULL, CURRENT_DATE, NULL);
    v := immo_compliance_run('plot', v_plot, 'save');
    IF NOT (v ->> 'skipped')::boolean THEN RAISE EXCEPTION 'save nicht übersprungen'; END IF;
    PERFORM pg_temp.expect_fail($q$SELECT immo_compliance_run('plot', 1, 'irgendwann')$q$, 'IMMO_PARAM');
    PERFORM pg_temp.expect_fail($q$SELECT immo_compliance_run('gibt_es_nicht', 1, 'manual')$q$, 'IMMO_ENTITY_TYPE_UNKNOWN');
    PERFORM pg_temp.expect_fail($q$SELECT immo_compliance_run('plot', 999999, 'manual')$q$, 'IMMO_NOT_FOUND');

    -- 7. Regeln abschalten: nur wo erlaubt, mit Begründung, nie sperrend
    SELECT id INTO v_rid FROM compliance_rules_immo WHERE code = 'T-INFO';
    PERFORM pg_temp.expect_fail(format($q$SELECT immo_compliance_rule_set_disabled(%s, true, 'zu kurz')$q$, v_rid), 'IMMO_REASON_REQUIRED');
    PERFORM pg_temp.expect_fail(format($q$SELECT immo_compliance_rule_set_disabled(%s, true, 'Begründung ist lang genug')$q$, (SELECT id FROM compliance_rules_immo WHERE code = 'T-BLOCK')), 'IMMO_NOT_DISABLEABLE');
    v := immo_compliance_rule_set_disabled(v_rid, true, 'Für dieses Objekt nicht relevant, geprüft');
    IF NOT (SELECT client_disabled FROM compliance_rules_immo WHERE id = v_rid) OR (SELECT client_disabled_at FROM compliance_rules_immo WHERE id = v_rid) IS NULL THEN RAISE EXCEPTION 'abschalten'; END IF;
    IF NOT EXISTS (SELECT 1 FROM audit_logs_immo WHERE new_data ->> 'code' = 'T-INFO' AND new_data ->> 'table' = 'compliance_rules_immo') THEN RAISE EXCEPTION 'Abschalten nicht protokolliert'; END IF;
    v := immo_compliance_run('plot', v_plot, 'finalize');
    IF EXISTS (SELECT 1 FROM jsonb_array_elements(v -> 'findings') f WHERE f ->> 'rule_code' = 'T-INFO' AND f ->> 'status_code' = 'open') THEN RAISE EXCEPTION 'abgeschaltete Regel läuft noch'; END IF;
    v := immo_compliance_rule_set_disabled(v_rid, false, NULL);
    IF (SELECT client_disabled FROM compliance_rules_immo WHERE id = v_rid) THEN RAISE EXCEPTION 'einschalten'; END IF;
    -- Systemregeln: Benutzer dürfen nur die Abschaltspalten ändern, und nur wo erlaubt
    UPDATE compliance_rules_immo SET is_system = true WHERE code IN ('T-INFO', 'T-BLOCK');
    PERFORM set_config('oserp.employee_id', v_e1::text, true);
    v := immo_compliance_rule_set_disabled(v_rid, true, 'Systemregel mit Begründung abgeschaltet');
    PERFORM pg_temp.expect_fail($q$UPDATE compliance_rules_immo SET severity_code = 'warning' WHERE code = 'T-INFO'$q$, 'IMMO_SYSTEM_ROW');
    PERFORM pg_temp.expect_fail($q$UPDATE compliance_rules_immo SET client_disabled = true WHERE code = 'T-BLOCK'$q$, 'IMMO_SYSTEM_ROW');
    PERFORM pg_temp.expect_fail($q$DELETE FROM compliance_rules_immo WHERE code = 'T-INFO'$q$, 'IMMO_SYSTEM_ROW');

    -- 8. Status und Regelliste
    v := immo_compliance_status('plot', v_plot);
    IF NOT jsonb_exists(v, 'counts') OR jsonb_array_length(v -> 'findings') < 1 OR (v -> 'last_run') IS NULL OR jsonb_array_length(v -> 'not_checked') < 1 THEN RAISE EXCEPTION 'Status: %', v; END IF;
    v := immo_compliance_rule_list('platform', 'plot');
    IF NOT EXISTS (SELECT 1 FROM jsonb_array_elements(v) r WHERE r ->> 'code' = 'T-BLOCK' AND (r ->> 'has_function')::boolean) OR NOT EXISTS (SELECT 1 FROM jsonb_array_elements(v) r WHERE r ->> 'code' = 'T-NOFN' AND NOT (r ->> 'has_function')::boolean) THEN RAISE EXCEPTION 'Regelliste: %', v; END IF;

    -- 9. Allgemeine Plattformregeln
    v := immo_rule_plat_param_review_due(v_plot, '{}'::jsonb);
    IF jsonb_array_length(v) <> 1 OR (v -> 0 -> 'details' ->> 'count')::integer < 1 THEN RAISE EXCEPTION 'plat_param_review_due: %', v; END IF;
    v := immo_rule_plat_param_review_due(v_plot, '{"param_keys": ["dsgvo.response_months"]}'::jsonb);
    IF jsonb_array_length(v) > 1 THEN RAISE EXCEPTION 'plat_param_review_due eingeschränkt'; END IF;
    IF jsonb_array_length(immo_rule_plat_param_unverified_used(v_plot, '{}'::jsonb)) <> 0 THEN RAISE EXCEPTION 'unverified ohne Kontext'; END IF;
    v := immo_rule_plat_param_unverified_used(v_plot, '{"param_keys": ["immo.558.cap_boundary_conservative", "immo.558.cap_pct"], "region_code": "DE", "date": "2026-03-01"}'::jsonb);
    IF jsonb_array_length(v) <> 1 OR v -> 0 ->> 'message' NOT LIKE '%cap_boundary_conservative%' OR v -> 0 ->> 'message' LIKE '%cap_pct,%' THEN RAISE EXCEPTION 'unverified_used: %', v; END IF;
    IF jsonb_array_length(immo_rule_party_customer_and_vendor(1, '{}'::jsonb)) <> 0 THEN RAISE EXCEPTION 'party_customer_and_vendor ohne Treffer'; END IF;

    RAISE NOTICE 'OK 606-plattform-rechtspruefung';
END
$$;
ROLLBACK;
