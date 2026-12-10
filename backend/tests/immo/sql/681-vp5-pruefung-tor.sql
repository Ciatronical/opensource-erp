-- 681-vp5-pruefung-tor.sql: Gegenprüfung Paket 5, Rechtsprüfung: Tor lässt sich nicht umgehen, Idempotenz, Schließen, abgeschaltete Regeln werden ausgewiesen
-- Frei erfundene Daten.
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
-- Testregeln auf einem Grundstück
CREATE FUNCTION immo_rule_v_state(p_id bigint, p_ctx jsonb) RETURNS jsonb LANGUAGE sql STABLE AS $f$
    SELECT CASE WHEN p.note LIKE 'bad%' THEN jsonb_build_array(jsonb_build_object('message', 'Zustand schlecht', 'fingerprint_parts', 'x')) ELSE '[]'::jsonb END
      FROM plots_immo p WHERE p.id = p_id
$f$;
CREATE FUNCTION immo_rule_v_boom(p_id bigint, p_ctx jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE AS $f$
BEGIN
    IF (SELECT note FROM plots_immo WHERE id = p_id) = 'boom' THEN RAISE EXCEPTION 'kaputt'; END IF;
    RETURN '[]'::jsonb;
END
$f$;
CREATE FUNCTION immo_rule_v_warn(p_id bigint, p_ctx jsonb) RETURNS jsonb LANGUAGE sql STABLE AS $f$
    SELECT CASE WHEN p.note LIKE 'warn%' THEN jsonb_build_array(jsonb_build_object('message', 'Warnung', 'fingerprint_parts', 'w')) ELSE '[]'::jsonb END
      FROM plots_immo p WHERE p.id = p_id
$f$;
DO $$
DECLARE
    v jsonb; v_plot integer; v_f bigint; v_rid integer; v_n integer; v_cnt1 integer; v_cnt2 integer;
BEGIN
    UPDATE compliance_rules_immo SET active = false WHERE code NOT LIKE 'V-%';
    INSERT INTO compliance_rules_immo (code, name, area_code, severity_code, applies_to_entity_type, rule_function, requires_reason, can_be_disabled, run_on_save, run_on_finalize, valid_from, is_system, status_code) VALUES
        ('V-BLOCK', 'Sperrend', 'platform', 'blocking', 'plot', 'immo_rule_v_state', true, false, true, true, DATE '2020-01-01', false, 'verified'),
        ('V-BOOM', 'Sperrend und kaputt', 'platform', 'blocking', 'plot', 'immo_rule_v_boom', true, false, true, true, DATE '2020-01-01', false, 'verified'),
        ('V-WARN', 'Warnend', 'platform', 'warning', 'plot', 'immo_rule_v_warn', true, true, false, true, DATE '2020-01-01', false, 'verified');
    PERFORM set_config('oserp.employee_id', '1119', true);
    INSERT INTO plots_immo (code, name, note, valid_from) VALUES ('VP5-1', 'Gegenprüfung', 'gut', DATE '2020-01-01') RETURNING id INTO v_plot;

    -- Normalfall: nichts auffällig, Tor offen, keine Dubletten bei Wiederholung
    v := immo_compliance_gate('plot', v_plot);
    IF NOT (v ->> 'can_finalize')::boolean THEN RAISE EXCEPTION 'Tor bei sauberem Stand: %', v; END IF;

    -- sperrender Befund: Tor zu, zweiter Lauf erzeugt keine zweite Zeile
    UPDATE plots_immo SET note = 'bad' WHERE id = v_plot;
    v := immo_compliance_gate('plot', v_plot);
    IF (v ->> 'can_finalize')::boolean OR jsonb_array_length(v -> 'blocking') <> 1 THEN RAISE EXCEPTION 'Tor offen trotz sperrendem Befund: %', v; END IF;
    SELECT count(*) INTO v_cnt1 FROM compliance_findings_immo WHERE entity_id = v_plot AND entity_type = 'plot';
    PERFORM immo_compliance_gate('plot', v_plot);
    PERFORM immo_compliance_run('plot', v_plot, 'manual');
    PERFORM immo_compliance_run('plot', v_plot, 'save');
    SELECT count(*) INTO v_cnt2 FROM compliance_findings_immo WHERE entity_id = v_plot AND entity_type = 'plot';
    IF v_cnt1 <> v_cnt2 OR v_cnt1 <> 1 THEN RAISE EXCEPTION 'Dubletten: % vs %', v_cnt1, v_cnt2; END IF;

    -- Umgehungsversuche: sperrender Befund ist nicht bestätigbar, auch nicht mit langer Begründung
    SELECT id INTO v_f FROM compliance_findings_immo WHERE entity_id = v_plot AND rule_code = 'V-BLOCK';
    PERFORM pg_temp.expect_fail(format($q$SELECT immo_compliance_confirm(%s, 'Eine ausreichend lange Begründung')$q$, v_f), 'IMMO_NOT_CONFIRMABLE');
    PERFORM pg_temp.expect_fail(format($q$SELECT immo_compliance_confirm(%s, 1119, 'Eine ausreichend lange Begründung')$q$, v_f), 'IMMO_NOT_CONFIRMABLE');
    -- die sperrende Regel lässt sich nicht abschalten
    PERFORM pg_temp.expect_fail(format($q$SELECT immo_compliance_rule_set_disabled(%s, true, 'Eine ausreichend lange Begründung')$q$, (SELECT id FROM compliance_rules_immo WHERE code = 'V-BLOCK')), 'IMMO_NOT_DISABLEABLE');
    -- Befund per Statusfeld schließen ist nicht Sache der API: ein erneuter Lauf stellt ihn wieder her
    UPDATE compliance_findings_immo SET status_code = 'resolved' WHERE id = v_f;
    v := immo_compliance_gate('plot', v_plot);
    IF (v ->> 'can_finalize')::boolean THEN RAISE EXCEPTION 'Tor nach manuellem Schließen offen: %', v; END IF;
    IF (SELECT status_code FROM compliance_findings_immo WHERE id = v_f) <> 'open' THEN RAISE EXCEPTION 'Befund nicht wieder offen'; END IF;

    -- Behebung: der Befund wird geschlossen (nicht gelöscht), Tor öffnet
    UPDATE plots_immo SET note = 'gut' WHERE id = v_plot;
    v := immo_compliance_gate('plot', v_plot);
    IF NOT (v ->> 'can_finalize')::boolean THEN RAISE EXCEPTION 'Tor nach Behebung zu: %', v; END IF;
    IF (SELECT status_code FROM compliance_findings_immo WHERE id = v_f) <> 'resolved' OR (SELECT resolved_at FROM compliance_findings_immo WHERE id = v_f) IS NULL THEN RAISE EXCEPTION 'Befund nicht geschlossen'; END IF;
    PERFORM pg_temp.expect_fail(format($q$SELECT immo_compliance_confirm(%s, 'Eine ausreichend lange Begründung')$q$, v_f), 'IMMO_NOT_OPEN');

    -- Regelfehler einer sperrenden Regel: Tor bleibt zu, der Befund ist nicht bestätigbar; nach Reparatur wird er geschlossen
    UPDATE plots_immo SET note = 'boom' WHERE id = v_plot;
    v := immo_compliance_gate('plot', v_plot);
    IF (v ->> 'can_finalize')::boolean THEN RAISE EXCEPTION 'Tor offen trotz Regelfehler: %', v; END IF;
    SELECT id INTO v_f FROM compliance_findings_immo WHERE entity_id = v_plot AND rule_code = 'V-BOOM';
    IF v_f IS NULL OR (SELECT severity_code FROM compliance_findings_immo WHERE id = v_f) <> 'blocking' THEN RAISE EXCEPTION 'Regelfehler nicht sperrend'; END IF;
    PERFORM pg_temp.expect_fail(format($q$SELECT immo_compliance_confirm(%s, 'Eine ausreichend lange Begründung')$q$, v_f), 'IMMO_NOT_CONFIRMABLE');
    UPDATE plots_immo SET note = 'gut' WHERE id = v_plot;
    v := immo_compliance_gate('plot', v_plot);
    IF NOT (v ->> 'can_finalize')::boolean THEN RAISE EXCEPTION 'Tor nach Reparatur zu: %', v; END IF;

    -- Warnung: Gate zu, bis begründet bestätigt; Bestätigung hält beim nächsten Lauf; nach Behebung und Wiederkehr wieder offen
    UPDATE plots_immo SET note = 'warn' WHERE id = v_plot;
    v := immo_compliance_gate('plot', v_plot);
    IF (v ->> 'can_finalize')::boolean OR jsonb_array_length(v -> 'warning_open') <> 1 THEN RAISE EXCEPTION 'Warnung sperrt nicht: %', v; END IF;
    SELECT id INTO v_f FROM compliance_findings_immo WHERE entity_id = v_plot AND rule_code = 'V-WARN';
    PERFORM pg_temp.expect_fail(format($q$SELECT immo_compliance_confirm(%s, 'kurz')$q$, v_f), 'IMMO_REASON_REQUIRED');
    PERFORM pg_temp.expect_fail(format($q$SELECT immo_compliance_confirm(%s, NULL)$q$, v_f), 'IMMO_REASON_REQUIRED');
    PERFORM immo_compliance_confirm(v_f, 'Mit dem Eigentümer abgestimmt, siehe Aktenvermerk');
    v := immo_compliance_gate('plot', v_plot);
    IF NOT (v ->> 'can_finalize')::boolean OR jsonb_array_length(v -> 'confirmed') <> 1 THEN RAISE EXCEPTION 'bestätigte Warnung: %', v; END IF;
    UPDATE plots_immo SET note = 'gut' WHERE id = v_plot;
    PERFORM immo_compliance_gate('plot', v_plot);
    IF (SELECT status_code FROM compliance_findings_immo WHERE id = v_f) <> 'resolved' THEN RAISE EXCEPTION 'bestätigter Befund nicht geschlossen'; END IF;
    UPDATE plots_immo SET note = 'warn' WHERE id = v_plot;
    v := immo_compliance_gate('plot', v_plot);
    IF (v ->> 'can_finalize')::boolean OR (SELECT confirmed_by FROM compliance_findings_immo WHERE id = v_f) IS NOT NULL THEN RAISE EXCEPTION 'alte Bestätigung gilt für wiederkehrenden Befund: %', v; END IF;

    -- abgeschaltete Regel wird ausgewiesen (Lauf, Tor, Status)
    SELECT id INTO v_rid FROM compliance_rules_immo WHERE code = 'V-WARN';
    PERFORM immo_compliance_rule_set_disabled(v_rid, true, 'Für dieses Objekt nicht anwendbar, geprüft');
    v := immo_compliance_gate('plot', v_plot);
    IF NOT (v ->> 'can_finalize')::boolean THEN RAISE EXCEPTION 'abgeschaltete Regel sperrt noch: %', v; END IF;
    IF NOT EXISTS (SELECT 1 FROM jsonb_array_elements(v -> 'disabled_rules') d WHERE d ->> 'code' = 'V-WARN' AND d ->> 'reason' LIKE 'Für dieses Objekt%') THEN RAISE EXCEPTION 'Gate weist abgeschaltete Regel nicht aus: %', v; END IF;
    v := immo_compliance_run('plot', v_plot, 'manual');
    IF NOT EXISTS (SELECT 1 FROM jsonb_array_elements(v -> 'disabled_rules') d WHERE d ->> 'code' = 'V-WARN') THEN RAISE EXCEPTION 'Lauf weist abgeschaltete Regel nicht aus'; END IF;
    v := immo_compliance_status('plot', v_plot);
    IF NOT EXISTS (SELECT 1 FROM jsonb_array_elements(v -> 'disabled_rules') d WHERE d ->> 'code' = 'V-WARN') THEN RAISE EXCEPTION 'Status weist abgeschaltete Regel nicht aus'; END IF;
    PERFORM immo_compliance_rule_set_disabled(v_rid, false, NULL);
    v := immo_compliance_status('plot', v_plot);
    IF jsonb_array_length(v -> 'disabled_rules') <> 0 THEN RAISE EXCEPTION 'Regel wieder an, aber noch ausgewiesen'; END IF;

    -- Fehlerfälle
    PERFORM pg_temp.expect_fail($q$SELECT immo_compliance_confirm(NULL, 'Eine ausreichend lange Begründung')$q$, 'IMMO_NOT_FOUND');
    PERFORM pg_temp.expect_fail($q$SELECT immo_compliance_run('plot', NULL)$q$, 'IMMO_PARAM');
    PERFORM pg_temp.expect_fail($q$SELECT immo_compliance_run(NULL, 1)$q$, 'IMMO_ENTITY_TYPE_UNKNOWN');
    PERFORM pg_temp.expect_fail($q$SELECT immo_compliance_gate('plot', 999999)$q$, 'IMMO_NOT_FOUND');
    PERFORM pg_temp.expect_fail($q$SELECT immo_compliance_status(NULL, 1)$q$, 'IMMO_ENTITY_TYPE_UNKNOWN');
    PERFORM pg_temp.expect_fail($q$SELECT immo_compliance_rule_set_disabled(NULL, true, 'Eine ausreichend lange Begründung')$q$, 'IMMO_NOT_FOUND');
    RAISE NOTICE 'OK 681-vp5-pruefung-tor';
END
$$;
ROLLBACK;
