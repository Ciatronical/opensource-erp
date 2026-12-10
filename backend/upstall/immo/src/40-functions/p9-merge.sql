-- ============================================================================
-- Zusammenführung Stufe 2 (Kürzel merge2): Verbindungsfunktionen zwischen den Paketen
--   * (immo_setup_building: ab Stufe 3 in p1d-structure.sql)
--   * Erinnerungsquellen (immo_due_*) der Pakete 1, 3 und 4, die die Sammelstelle immo_reminders_collect (P6) spät bindet
--   * immo_tick()  Taktgeber für Cron: fällige Vorgänge wecken, Auslöser prüfen, Sollstellung, Empfehlungen, Befund-Hinweise
-- Regeln wie in den Paketdateien: nur CREATE OR REPLACE FUNCTION, Fehler über immo_raise, Erfolg über immo_ok, kein ALTER TABLE.
-- ============================================================================

-- ---------------------------------------------------------------------------
-- Assistent -> Stammdaten
-- ---------------------------------------------------------------------------

-- immo_setup_building (Entwurf und jsonb) steht seit der Stufe 3 in p1d-structure.sql (Haus anlegen vollständig).

-- ---------------------------------------------------------------------------
-- Erinnerungsquellen der Pakete 1, 3 und 4 (Sammelstelle immo_reminders_collect bindet sie über reminder_sources_immo.function_name)
-- Jede Quelle: (Stichtag, Filter) -> jsonb-Liste mit entity_type, entity_id, reminder_type, due_on, priority, owner_id, params, action.
-- ---------------------------------------------------------------------------

-- Eigentümer eines Hauses am Stichtag (erster laut Zuordnung); Hilfe für Quellen, die nur das Haus kennen
CREATE OR REPLACE FUNCTION immo_p9_building_owner(p_building_id integer, p_on date DEFAULT CURRENT_DATE) RETURNS integer LANGUAGE sql STABLE AS $$
    SELECT bo.owner_id FROM building_owners_immo bo
     WHERE bo.building_id = p_building_id AND bo.valid_from <= p_on AND (bo.valid_to IS NULL OR bo.valid_to >= p_on)
     ORDER BY bo.valid_from DESC, bo.owner_id LIMIT 1
$$;

-- Überfällige Sollstellungen: je Vertrag eine Erinnerung mit dem ältesten Fälligkeitstag und dem offenen Betrag (Einnahmenseite)
CREATE OR REPLACE FUNCTION immo_due_charges_overdue(p_as_of date, p_filter jsonb DEFAULT '{}'::jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
DECLARE
    v_owner integer := immo_pj_int(p_filter, 'owner_id');
BEGIN
    RETURN COALESCE((
        SELECT jsonb_agg(jsonb_build_object('entity_type', 'contract', 'entity_id', g.contract_id, 'reminder_type', 'charges_overdue', 'due_on', g.oldest_due,
                 'priority', CASE WHEN p_as_of - g.oldest_due > 30 THEN 'high' ELSE 'normal' END, 'amount', g.open, 'text_key', 'immo.reminder.charges_overdue',
                 'title', 'Offene Posten überfällig', 'owner_id', g.owner_id, 'params', jsonb_build_object('contract_id', g.contract_id, 'charges', g.n, 'days_overdue', p_as_of - g.oldest_due),
                 'action', jsonb_build_object('route', 'immo-contract', 'entity_type', 'contract', 'entity_id', g.contract_id)) ORDER BY g.oldest_due)
          FROM (SELECT ch.contract_id, ch.owner_id, min(ch.due_date) AS oldest_due, sum(ch.gross_amount - COALESCE(ch.allocated_amount, 0)) AS open, count(*) AS n
                  FROM charges_immo ch JOIN charge_statuses_immo st ON st.code = ch.status_code
                 WHERE ch.cancelled_at IS NULL AND st.counts_as_receivable AND ch.direction_code = 'income' AND ch.contract_id IS NOT NULL
                   AND ch.due_date < p_as_of AND ch.gross_amount - COALESCE(ch.allocated_amount, 0) > 0
                   AND (v_owner IS NULL OR ch.owner_id = v_owner)
                 GROUP BY ch.contract_id, ch.owner_id) g), '[]'::jsonb);
END
$$;

-- Zinsbindung endet im Vorlauf (Zinsbindungs-Radar des Pakets 4, Vorlauf aus Einstellung oder Filter in Monaten)
CREATE OR REPLACE FUNCTION immo_due_loan_fixed_rate_end(p_as_of date, p_filter jsonb DEFAULT '{}'::jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
DECLARE
    v_months integer := GREATEST(COALESCE(immo_pj_int(p_filter, 'horizon_days'), 365) / 30, 1);
    v_res jsonb;
BEGIN
    SELECT COALESCE(jsonb_agg(jsonb_build_object('entity_type', 'loan', 'entity_id', (l ->> 'loan_id')::integer, 'reminder_type', 'loan_fixed_rate_end',
             'due_on', (l ->> 'fixed_rate_until')::date, 'priority', CASE WHEN l ->> 'status' IN ('expired', 'urgent') THEN 'high' ELSE 'normal' END,
             'amount', (l ->> 'balance')::numeric, 'text_key', 'immo.reminder.loan_fixed_rate_end', 'title', 'Zinsbindung endet (' || COALESCE(l ->> 'title', '#' || (l ->> 'loan_id')) || ')',
             'owner_id', (l ->> 'owner_id')::integer, 'params', jsonb_build_object('loan_id', (l ->> 'loan_id')::integer, 'rate_nominal', (l ->> 'rate_nominal')::numeric, 'forward_window_open', l -> 'forward_window_open'),
             'action', jsonb_build_object('route', 'immo-loan', 'entity_type', 'loan', 'entity_id', (l ->> 'loan_id')::integer))), '[]'::jsonb)
      INTO v_res
      FROM jsonb_array_elements(immo_loan_fix_radar(jsonb_build_object('months', v_months, 'on', p_as_of, 'owner_id', immo_pj_int(p_filter, 'owner_id'))) -> 'loans') l;
    RETURN v_res;
END
$$;

-- Betreiberpflichten (Prüfungen, Wartungen): fällige und überfällige Einträge des Pakets 4; Pflichten mit unbekanntem letzten Termin (DATE_UNKNOWN) stehen als Zustand
-- unknown ("Termin fehlt") ohne Datum und zählen nicht als überfällig, andere Pflichten ohne Termin (fehlendes Intervall) bleiben ausgeblendet
CREATE OR REPLACE FUNCTION immo_due_obligation(p_as_of date, p_filter jsonb DEFAULT '{}'::jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
DECLARE
    v_h integer := COALESCE(immo_pj_int(p_filter, 'horizon_days'), 60);
    v_res jsonb;
BEGIN
    SELECT COALESCE(jsonb_agg(jsonb_build_object('entity_type', 'obligation', 'entity_id', (o ->> 'obligation_id')::integer, 'reminder_type', 'obligation_due',
             'due_on', (o ->> 'due_on')::date, 'date_unknown', o ->> 'state' = 'unknown',
             'priority', CASE WHEN o ->> 'state' = 'unknown' THEN 'normal' WHEN o ->> 'state' = 'overdue' OR (o ->> 'is_mandatory')::boolean THEN 'high' ELSE 'normal' END, 'amount', NULL,
             'text_key', 'immo.reminder.obligation_due', 'title', COALESCE(o ->> 'name', 'Pflicht'), 'owner_id', immo_p9_building_owner((o ->> 'building_id')::integer, p_as_of),
             'params', jsonb_build_object('obligation_id', (o ->> 'obligation_id')::integer, 'state', o ->> 'state', 'legal_ref', o ->> 'legal_ref', 'building_id', (o ->> 'building_id')::integer),
             'action', jsonb_build_object('route', 'immo-obligation', 'entity_type', 'obligation', 'entity_id', (o ->> 'obligation_id')::integer))), '[]'::jsonb)
      INTO v_res
      FROM jsonb_array_elements(immo_obligations_due(p_as_of, NULL, v_h) -> 'items') o
     WHERE (o ->> 'state' IN ('overdue', 'due', 'upcoming') AND o ->> 'due_on' IS NOT NULL) OR (o ->> 'state' = 'unknown' AND o ->> 'reason' = 'DATE_UNKNOWN');
    RETURN v_res;
END
$$;

-- Eichfrist eines Zählers läuft ab (Ende der Eichfrist im Vorlauf oder schon überschritten, Gerät noch eingebaut)
CREATE OR REPLACE FUNCTION immo_due_meter_calibration(p_as_of date, p_filter jsonb DEFAULT '{}'::jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
DECLARE
    v_h integer := COALESCE(immo_pj_int(p_filter, 'horizon_days'), 90);
BEGIN
    RETURN COALESCE((
        SELECT jsonb_agg(jsonb_build_object('entity_type', 'meter_device', 'entity_id', x.id, 'reminder_type', 'meter_calibration', 'due_on', x.cal_end,
                 'priority', CASE WHEN x.cal_end < p_as_of THEN 'high' ELSE 'normal' END, 'text_key', 'immo.reminder.meter_calibration',
                 'title', 'Eichfrist endet (' || COALESCE(x.point_name, '#' || x.id) || ')', 'owner_id', x.owner_id,
                 'params', jsonb_build_object('device_id', x.id, 'meter_point_id', x.meter_point_id, 'serial_no', x.serial_no),
                 'action', jsonb_build_object('route', 'immo-meters', 'entity_type', 'meter_device', 'entity_id', x.id)) ORDER BY x.cal_end)
          FROM (SELECT d.id, d.meter_point_id, d.serial_no, p.name AS point_name, immo_p1_calibration_end(d.id) AS cal_end,
                       immo_p9_building_owner(COALESCE(p.building_id, (SELECT u.building_id FROM units_immo u WHERE u.id = p.unit_id)), p_as_of) AS owner_id
                  FROM meter_devices_immo d JOIN meter_points_immo p ON p.id = d.meter_point_id
                 WHERE d.valid_from <= p_as_of AND (d.valid_to IS NULL OR d.valid_to >= p_as_of)) x
         WHERE x.cal_end IS NOT NULL AND x.cal_end <= p_as_of + v_h
           AND (immo_pj_int(p_filter, 'owner_id') IS NULL OR x.owner_id = immo_pj_int(p_filter, 'owner_id'))), '[]'::jsonb);
END
$$;

-- Energieausweis läuft ab (zehn Jahre Gültigkeit laut valid_to), im Vorlauf oder abgelaufen
CREATE OR REPLACE FUNCTION immo_due_energy_cert(p_as_of date, p_filter jsonb DEFAULT '{}'::jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
DECLARE
    v_h integer := COALESCE(immo_pj_int(p_filter, 'horizon_days'), 180);
BEGIN
    RETURN COALESCE((
        SELECT jsonb_agg(jsonb_build_object('entity_type', 'energy_certificate', 'entity_id', e.id, 'reminder_type', 'energy_cert_expiry', 'due_on', e.valid_to,
                 'priority', CASE WHEN e.valid_to < p_as_of THEN 'high' ELSE 'normal' END, 'text_key', 'immo.reminder.energy_cert_expiry', 'title', 'Energieausweis läuft ab',
                 'owner_id', immo_p9_building_owner(e.building_id, p_as_of), 'params', jsonb_build_object('certificate_id', e.id, 'building_id', e.building_id),
                 'action', jsonb_build_object('route', 'immo-energy-certificate', 'entity_type', 'energy_certificate', 'entity_id', e.id)) ORDER BY e.valid_to)
          FROM energy_certificates_immo e
         WHERE e.valid_to IS NOT NULL AND e.valid_to <= p_as_of + v_h
           AND NOT EXISTS (SELECT 1 FROM energy_certificates_immo n WHERE n.building_id = e.building_id AND COALESCE(n.unit_id, 0) = COALESCE(e.unit_id, 0) AND n.id <> e.id
                              AND n.valid_from > e.valid_from)
           AND (immo_pj_int(p_filter, 'owner_id') IS NULL OR immo_p9_building_owner(e.building_id, p_as_of) = immo_pj_int(p_filter, 'owner_id'))), '[]'::jsonb);
END
$$;

COMMENT ON FUNCTION immo_p9_building_owner(integer, date) IS 'Eigentümer eines Hauses am Stichtag (Hilfe der Erinnerungsquellen)';
COMMENT ON FUNCTION immo_due_charges_overdue(date, jsonb) IS 'Erinnerungsquelle: überfällige Sollstellungen je Vertrag mit ältestem Fälligkeitstag und offenem Betrag';
COMMENT ON FUNCTION immo_due_loan_fixed_rate_end(date, jsonb) IS 'Erinnerungsquelle: Zinsbindung eines Darlehens endet im Vorlauf (Zinsbindungs-Radar)';
COMMENT ON FUNCTION immo_due_obligation(date, jsonb) IS 'Erinnerungsquelle: fällige und überfällige Betreiberpflichten (Prüfungen, Wartungen)';
COMMENT ON FUNCTION immo_due_meter_calibration(date, jsonb) IS 'Erinnerungsquelle: Eichfrist eines eingebauten Zählers endet im Vorlauf oder ist abgelaufen';
COMMENT ON FUNCTION immo_due_energy_cert(date, jsonb) IS 'Erinnerungsquelle: Energieausweis läuft im Vorlauf ab oder ist abgelaufen (ohne Nachfolger)';

-- ---------------------------------------------------------------------------
-- Taktgeber
-- ---------------------------------------------------------------------------

-- Von Cron aufzurufen (täglich genügt, minütlich schadet nicht): SELECT immo_tick();  Optionen {today?, charges?, recommendations?, processes?}.
-- Jeder Schritt läuft in einer eigenen Teiltransaktion; ein Fehler bricht die übrigen nicht ab und steht im Ergebnis unter errors.
-- Idempotent: Sollstellung bucht nichts doppelt (Schlüssel Position und Periodenbeginn), Vorgänge starten höchstens einmal je Frist
-- (dedupe_key), Wiedervorlagen werden nur einmal erledigt. Ein Advisory-Lock verhindert parallele Läufe (zweiter Aufruf: skipped).
-- Protokoll: ein Eintrag je Lauf im Änderungsprotokoll (Aktion tick) mit den Zahlen.
CREATE OR REPLACE FUNCTION immo_tick(p_payload jsonb DEFAULT '{}'::jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE
    v_p       jsonb := COALESCE(p_payload, '{}'::jsonb);
    v_today   date := COALESCE(immo_pj_date(v_p, 'today'), CURRENT_DATE);
    v_t0      timestamptz := clock_timestamp();
    v_steps   jsonb := '{}'::jsonb;
    v_errors  jsonb := '[]'::jsonb;
    v_n       integer;
    v_res     jsonb;
    v_created integer := 0;
    v_started integer := 0;
    v_do_ch   boolean := COALESCE(immo_pj_bool(v_p, 'charges', NULL), COALESCE(immo_setting_bool('tick_charges_auto'), true));
    v_do_rec  boolean := COALESCE(immo_pj_bool(v_p, 'recommendations', NULL), COALESCE(immo_setting_bool('tick_recommendations_auto'), true));
    v_do_proc boolean := COALESCE(immo_pj_bool(v_p, 'processes', NULL), COALESCE(immo_setting_bool('tick_processes_auto'), true));
    r         record;
    v_pid     bigint;
BEGIN
    IF NOT pg_try_advisory_xact_lock(hashtext('immo_tick')) THEN
        RETURN immo_ok(jsonb_build_object('skipped', true, 'reason', 'tick_running'));
    END IF;

    -- 1  Wiedervorlagen und Torschritte, deren Frist abgelaufen ist
    BEGIN
        v_n := immo_process_wake_due(v_today);
        v_steps := v_steps || jsonb_build_object('processes_woken', v_n);
    EXCEPTION WHEN OTHERS THEN
        v_errors := v_errors || jsonb_build_object('step', 'wake_due', 'message', SQLERRM);
    END;

    -- 2  Auslöser: Fristen mit Vorlauf starten Vorgänge, deren Vorlage einen Auslöser mit auto_start hat
    IF v_do_proc THEN
        FOR r IN
            SELECT d.id AS deadline_id, d.entity_type, d.entity_id, d.owner_id, d.title, tr.template_code
              FROM deadlines_immo d
              JOIN process_template_triggers_immo tr ON tr.trigger_kind_code = 'deadline' AND tr.auto_start AND tr.deadline_type_code = d.deadline_type_code
              JOIN process_templates_immo pt ON pt.code = tr.template_code AND pt.version = tr.template_version AND pt.active AND pt.is_published
             WHERE d.status_code = 'open' AND d.process_id IS NULL AND d.entity_type IS NOT NULL AND d.entity_id IS NOT NULL
               AND d.due_on - COALESCE(tr.lead_days, 0) <= v_today
             ORDER BY d.due_on, d.id
        LOOP
            BEGIN
                v_pid := immo_process_start(r.template_code, r.entity_type, r.entity_id, r.owner_id, jsonb_build_object('deadline_id', r.deadline_id), NULL, 'deadline',
                                            NULL, 'deadline:' || r.deadline_id, NULL, NULL);
                UPDATE deadlines_immo SET process_id = v_pid WHERE id = r.deadline_id AND process_id IS NULL;
                v_started := v_started + 1;
            EXCEPTION WHEN OTHERS THEN
                v_errors := v_errors || jsonb_build_object('step', 'process_start', 'deadline_id', r.deadline_id, 'template_code', r.template_code, 'message', SQLERRM);
            END;
        END LOOP;
        v_steps := v_steps || jsonb_build_object('processes_started', v_started);
    END IF;

    -- 3  Sollstellung des laufenden Monats je Eigentümer mit laufenden Verträgen
    IF v_do_ch THEN
        FOR r IN SELECT DISTINCT c.owner_id FROM contracts_immo c WHERE c.status_code = 'active' AND c.owner_id IS NOT NULL ORDER BY c.owner_id LOOP
            BEGIN
                v_res := immo_charges_generate(date_trunc('month', v_today)::date, (date_trunc('month', v_today) + interval '1 month - 1 day')::date, r.owner_id, NULL, NULL, false, NULL);
                v_created := v_created + COALESCE((v_res ->> 'created')::integer, 0);
            EXCEPTION WHEN OTHERS THEN
                v_errors := v_errors || jsonb_build_object('step', 'charges', 'owner_id', r.owner_id, 'message', SQLERRM);
            END;
            -- reichen offene Bankumsätze weiter zurück als das Soll, die fehlenden Monate nachholen (sonst würden Mieten als Überzahlung vorgeschlagen)
            BEGIN
                v_res := immo_charges_backfill_for_bank(r.owner_id, NULL);
                v_created := v_created + COALESCE((v_res ->> 'created')::integer, 0);
            EXCEPTION WHEN OTHERS THEN
                v_errors := v_errors || jsonb_build_object('step', 'charges_backfill', 'owner_id', r.owner_id, 'message', SQLERRM);
            END;
        END LOOP;
        v_steps := v_steps || jsonb_build_object('charges_created', v_created);
    END IF;

    -- 4  Empfehlungen je Eigentümer auffrischen
    IF v_do_rec THEN
        v_n := 0;
        FOR r IN SELECT o.id FROM owners_immo o WHERE o.valid_to IS NULL OR o.valid_to >= v_today ORDER BY o.id LOOP
            BEGIN
                PERFORM immo_recommendations_refresh(r.id, '{}'::jsonb);
                v_n := v_n + 1;
            EXCEPTION WHEN OTHERS THEN
                v_errors := v_errors || jsonb_build_object('step', 'recommendations', 'owner_id', r.id, 'message', SQLERRM);
            END;
        END LOOP;
        v_steps := v_steps || jsonb_build_object('recommendations_owners', v_n);
    END IF;

    -- 5  Hinweise: fällige Rechtsprüfungen, abgelaufene Aufbewahrung, verfallene Entwürfe, Erinnerungen
    BEGIN
        v_steps := v_steps || jsonb_build_object('legal_review_due', jsonb_array_length(immo_legal_review_due(v_today)));
    EXCEPTION WHEN OTHERS THEN
        v_errors := v_errors || jsonb_build_object('step', 'legal_review', 'message', SQLERRM);
    END;
    BEGIN
        SELECT count(*) INTO v_n FROM immo_retention_due(v_today);
        v_steps := v_steps || jsonb_build_object('retention_due', v_n);
    EXCEPTION WHEN OTHERS THEN
        v_errors := v_errors || jsonb_build_object('step', 'retention', 'message', SQLERRM);
    END;
    BEGIN
        v_res := immo_wizard_expire();
        v_steps := v_steps || jsonb_build_object('wizard_drafts_removed', COALESCE((v_res ->> 'removed')::integer, 0));
    EXCEPTION WHEN OTHERS THEN
        v_errors := v_errors || jsonb_build_object('step', 'wizard_expire', 'message', SQLERRM);
    END;
    BEGIN
        v_res := immo_reminders_collect(v_today, '{}'::jsonb);
        v_steps := v_steps || jsonb_build_object('reminders', jsonb_array_length(v_res -> 'items'), 'reminder_sources_missing', jsonb_array_length(v_res -> 'skipped'));
    EXCEPTION WHEN OTHERS THEN
        v_errors := v_errors || jsonb_build_object('step', 'reminders', 'message', SQLERRM);
    END;

    v_res := jsonb_build_object('today', v_today, 'steps', v_steps, 'errors', v_errors,
                                'duration_ms', round(extract(epoch FROM clock_timestamp() - v_t0) * 1000)::integer);
    PERFORM immo_audit_event('tick', NULL, NULL, NULL, v_res || jsonb_build_object('table', 'tick'));
    RETURN immo_ok(v_res);
END
$$;

COMMENT ON FUNCTION immo_tick(jsonb) IS 'Taktgeber für Cron (täglich): Wiedervorlagen wecken, Vorgänge aus Fristen starten, Sollstellung des Monats, Empfehlungen, Hinweise (Rechtsprüfung, Aufbewahrung, Erinnerungen); idempotent, je Schritt eigene Teiltransaktion, Protokoll im Änderungsprotokoll';

-- ---------------------------------------------------------------------------
-- Periodenabschluss (Festschreibung); die Sperre selbst wirkt über immo_period_is_closed in den Triggern der Sollstellung
-- ---------------------------------------------------------------------------

-- Schreibt einen Zeitraum eines Eigentümers fest. Vorschau (Standard) zeigt Prüfliste und Stand, ohne zu schreiben. Eine Wiedereröffnung
-- verlangt eine Begründung (immo_period_reopen). Prüfliste: Zahl und Summe der Sollstellungen, offene Posten zum Periodenende.
CREATE OR REPLACE FUNCTION immo_period_close(p_owner_id integer, p_period_from date, p_period_to date, p_kind text DEFAULT 'month', p_dry_run boolean DEFAULT true) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE
    v_n      integer;
    v_gross  numeric;
    v_open   numeric;
    v_check  jsonb;
    v_hash   text;
    v_id     integer;
    v_prev   period_closings_immo%ROWTYPE;
BEGIN
    IF p_owner_id IS NULL OR p_period_from IS NULL OR p_period_to IS NULL OR p_period_to < p_period_from THEN
        PERFORM immo_raise('param', 'Eigentümer und ein gültiger Zeitraum sind nötig', jsonb_build_object('owner_id', p_owner_id, 'period_from', p_period_from, 'period_to', p_period_to));
    END IF;
    IF NOT EXISTS (SELECT 1 FROM period_kinds_immo WHERE code = p_kind) THEN PERFORM immo_raise('param', 'Unbekannte Zeitraumart', jsonb_build_object('period_kind_code', p_kind)); END IF;
    IF NOT immo_owner_visible(p_owner_id, immo_current_employee()) OR NOT immo_user_can(immo_current_employee(), 'period.close', p_owner_id) THEN
        PERFORM immo_raise('forbidden', 'Keine Berechtigung für diesen Eigentümer', jsonb_build_object('owner_id', p_owner_id));
    END IF;
    IF EXISTS (SELECT 1 FROM period_closings_immo WHERE owner_id = p_owner_id AND status_code = 'closed' AND p_period_from <= period_to AND p_period_to >= period_from) THEN
        PERFORM immo_raise('period_closed', 'Der Zeitraum überschneidet einen festgeschriebenen Zeitraum', jsonb_build_object('owner_id', p_owner_id, 'period_from', p_period_from, 'period_to', p_period_to));
    END IF;
    SELECT count(*), COALESCE(sum(ch.gross_amount), 0) INTO v_n, v_gross FROM charges_immo ch
     WHERE ch.owner_id = p_owner_id AND ch.cancelled_at IS NULL AND ch.period_from BETWEEN p_period_from AND p_period_to;
    SELECT COALESCE(sum(ch.gross_amount - COALESCE(ch.allocated_amount, 0)), 0) INTO v_open FROM charges_immo ch JOIN charge_statuses_immo st ON st.code = ch.status_code
     WHERE ch.owner_id = p_owner_id AND ch.cancelled_at IS NULL AND st.counts_as_receivable AND ch.due_date <= p_period_to AND ch.gross_amount - COALESCE(ch.allocated_amount, 0) > 0;
    v_check := jsonb_build_object('charges', v_n, 'charges_gross', v_gross, 'open_receivables_at_end', v_open);
    v_hash := md5(p_owner_id || '|' || p_period_from || '|' || p_period_to || '|' || v_n || '|' || v_gross);
    IF p_dry_run THEN
        RETURN immo_ok(jsonb_build_object('dry_run', true, 'owner_id', p_owner_id, 'period_from', p_period_from, 'period_to', p_period_to, 'checklist', v_check, 'state_hash', v_hash));
    END IF;
    SELECT * INTO v_prev FROM period_closings_immo WHERE owner_id = p_owner_id AND period_kind_code = p_kind AND period_from = p_period_from FOR UPDATE;
    IF FOUND THEN
        UPDATE period_closings_immo SET status_code = 'closed', period_to = p_period_to, closed_on = CURRENT_DATE, closed_by = immo_current_employee(), closing_checklist = v_check,
               state_hash = v_hash, reopened_on = NULL, reopen_reason = NULL, reopened_by = NULL WHERE id = v_prev.id RETURNING id INTO v_id;
    ELSE
        INSERT INTO period_closings_immo (owner_id, period_kind_code, period_from, period_to, status_code, closed_on, closed_by, closing_checklist, state_hash)
        VALUES (p_owner_id, p_kind, p_period_from, p_period_to, 'closed', CURRENT_DATE, immo_current_employee(), v_check, v_hash) RETURNING id INTO v_id;
    END IF;
    PERFORM immo_audit_event('finalize', NULL, v_id, NULL, jsonb_build_object('table', 'period_closings_immo', 'owner_id', p_owner_id, 'period_from', p_period_from, 'period_to', p_period_to));
    RETURN immo_ok(jsonb_build_object('dry_run', false, 'closing_id', v_id, 'owner_id', p_owner_id, 'checklist', v_check, 'state_hash', v_hash));
END
$$;

COMMENT ON FUNCTION immo_period_close(integer, date, date, text, boolean) IS 'Schreibt einen Zeitraum eines Eigentümers fest (Vorschau mit Prüfliste oder Festschreiben); danach sperrt die Periodensperre Sollstellungen und Buchungen im Zeitraum';

-- ---------------------------------------------------------------------------
-- Einstiege für immo_api (jsonb nach jsonb, Recht zuerst)
-- ---------------------------------------------------------------------------

-- Taktgeber von Hand anstoßen {today?, charges?, recommendations?, processes?}; verlangt das Recht, Einstellungen zu verwalten, ohne Einschränkung
CREATE OR REPLACE FUNCTION immo_api_run_tick(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
BEGIN
    PERFORM immo_api_check('settings.manage', p, true);
    RETURN immo_tick(p);
END
$$;

-- Zeitraum festschreiben oder Vorschau {owner_id, period_from, period_to, period_kind_code?, dry_run?}
CREATE OR REPLACE FUNCTION immo_api_close_period(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
BEGIN
    PERFORM immo_api_check('period.close', p);
    RETURN immo_period_close(immo_pj_int(p, 'owner_id'), immo_pj_date(p, 'period_from'), immo_pj_date(p, 'period_to'), COALESCE(immo_pj_text(p, 'period_kind_code'), 'month'), immo_pj_bool(p, 'dry_run', true));
END
$$;

COMMENT ON FUNCTION immo_api_run_tick(jsonb) IS 'API-Aktion (jsonb nach jsonb, über immo_api): Stößt den Taktgeber an {today?, charges?, recommendations?, processes?}; prüft zuerst das Recht';
COMMENT ON FUNCTION immo_api_close_period(jsonb) IS 'API-Aktion (jsonb nach jsonb, über immo_api): Schreibt einen Zeitraum fest oder zeigt die Vorschau {owner_id, period_from, period_to, period_kind_code?, dry_run?}; prüft zuerst das Recht';
