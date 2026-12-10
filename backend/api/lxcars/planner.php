<?php
// backend/api/lxcars/planner.php
//
// Werkstattplaner: Aufträge je Mechaniker und Uhrzeit einplanen.
//
// Der Planer kommt ohne eigene Tabellen aus — alles liegt in vorhandenen:
//
//   Planungsblock   calendar_events: order_id = Auftrag, uid = Mechaniker,
//                   dtstart/dtend = Block im Kalender, duration = Planzeit
//                   (reine Arbeitszeit HH:MM, ohne die übersprungenen Pausen),
//                   category_id = Planer-Kategorie. Die ID dieser Kategorie
//                   steht in defaults_oserp.lxcars_planner_category und wird
//                   beim ersten Einplanen angelegt. Über die Kategorie (nicht
//                   über Farbe oder Titel) erkennt der Planer seine Blöcke.
//   Abwesenheit     calendar_events des Mechanikers (uid) in einer Kategorie
//                   aus defaults_oserp.lxcars_planner_absence_categories
//                   (Krankheit, Schulung …), dazu genehmigter Urlaub direkt
//                   aus hr_vacation_request_periods. Ganztägige Termine
//                   stehen wie im Kalender mit dem letzten Tag als Ende in
//                   der Tabelle; Serientermine (Berufsschule jeden Dienstag)
//                   zählen mit jedem Vorkommen.
//   Vormerkung      Mechaniker und Planzeit ohne Termin: employee_id und
//                   planned_minutes der offenen Arbeitsanweisungen.
//   Arbeitszeit     employee_config_oserp.lxcars_work_schedule (JSON je
//                   Wochentag: Beginn, Ende, Pausen); die Nettostunden gehen
//                   zusätzlich nach hr_work_hours, damit Urlaub und Leistung
//                   mit denselben Sollstunden rechnen.
//   Farbe           employee_config_oserp.lxcars_planner_color (#RRGGBB) je
//                   Mechaniker; ohne Eintrag vergibt die Oberfläche eine
//                   Farbe aus ihrer Palette.
//   Soll / Ist      Soll = Planzeit der Blöcke. Die ursprüngliche Planzeit
//                   ist der Stand am Ende des ersten Planungstages und wird
//                   aus der Historie nachgerechnet (Löschen und neu Setzen am
//                   selben Tag ist eine Korrektur, Nachplanen an einem
//                   späteren Tag eine Abweichung) — die Einträge der Historie
//                   dürfen deshalb nicht bereinigt werden.
//                   Ist = erfasste Zeit je Mechaniker aus den Timer-Sitzungen
//                   (oe_instruction_times_lxcars), sonst actual_minutes der
//                   Arbeitsanweisungen. Ist-Zeit eines Mechanikers ohne Block
//                   an diesem Auftrag (zum Beispiel nach einem
//                   Mechanikerwechsel) kommt als „unplanned" zurück.
//   Historie        record_history_oserp, je Bereich ein eigener record_table
//                   (damit die Belegchronik des Auftrags und ihre Zeitreise
//                   unberührt bleiben):
//                     lxcars_planner           record_id = Auftrag (Blöcke, Vormerkungen)
//                     lxcars_planner_absence   record_id = Mechaniker (im Planer eingetragene Abwesenheiten)
//                     lxcars_planner_schedule  record_id = Mechaniker (Arbeitszeitmodell)
//   Stand-Prüfung   Jeder Block trägt als version seine letzte Änderungszeit
//                   (mtime, sonst itime). Wer ändert oder ausplant, schickt die
//                   version mit, die er kennt; ist der Block inzwischen neuer,
//                   wird nichts gespeichert (BLOCK_CHANGED).
//
// Echtzeit: calendar_events hat bereits den Trigger calendar_events_notify
// (pg_notify 'calendar_change') — jede Änderung erreicht alle offenen Planer.
//
// Schalter: defaults_oserp.feature_werkstattplaner, nur mit Erweiterung LxCars.
// Hinweis zu den Parametern: der Mechaniker heißt hier überall mechanic_id,
// weil das Frontend jedem Aufruf automatisch employee_id (= angemeldeter
// Benutzer) mitgibt.

/**
 * Prüft Erweiterung LxCars und Schalter feature_werkstattplaner sowie, bei
 * schreibenden Funktionen, das Recht „darf planen".
 *
 * Planen darf: Systemadministrator, Mitglied der Gruppe lxcars_planner_group
 * oder der Gruppe lxcars_werkstattleitung_group. Ist lxcars_planner_group nicht
 * gesetzt (leer oder 0), darf jeder angemeldete Benutzer planen. Wer der
 * Aufrufer ist, kommt aus der Sitzung, nie aus den Anfragedaten.
 * Sendet bei „aus" bzw. fehlendem Recht selbst die Fehlerantwort.
 *
 * @param object $db   Firmen-Datenbank
 * @param string $mode 'read' (nur lesen) oder 'write' (verlangt das Recht „darf planen")
 * @return array|false ['plan' => bool], false = Antwort wurde bereits gesendet
 */
function _plannerGuard($db, $mode = 'read') {
    $tables = existingTables($db, ['extensions_oserp', 'defaults_oserp', 'calendar_events', 'event_category', 'oe_ext', 'oe_instructions_lxcars']);
    $row = count($tables) === 6
        ? $db->getOne(
            "SELECT (SELECT value FROM defaults_oserp WHERE key = 'lxcars_planner_group') AS planner_group,
                    (SELECT value FROM defaults_oserp WHERE key = 'lxcars_werkstattleitung_group') AS leitung_group
               FROM defaults_oserp d
              WHERE d.key = 'feature_werkstattplaner'
                AND d.value IN ('1', 'true', 't')
                AND EXISTS (SELECT 1 FROM extensions_oserp x WHERE x.extension = 'lxcars' AND x.active)",
            []
        )
        : false;
    if (!$row) {
        resultInfo(false, 'FEATURE_DISABLED', 'Der Werkstattplaner ist nicht eingeschaltet');
        return false;
    }
    // Nur „leer" oder 0 heißt „keine Gruppe gewählt" — ein unlesbarer Wert öffnet den Planer nicht für alle
    $groupText = trim((string)($row['planner_group'] ?? ''));
    $plannerGroup = intval($groupText);
    $auth = DbhAuth::begin();
    $auth->fetchSessionData();
    $plan = $groupText === '' || $groupText === '0'
        || isSystemAdmin($auth->getUserId(), $auth->getLogin())
        || isLoginInAuthGroups([$plannerGroup, intval($row['leitung_group'] ?? 0)]);
    if ($mode === 'write' && !$plan) {
        resultInfo(false, 'NO_PERMISSION', 'Keine Berechtigung zum Planen in der Werkstattplanung');
        return false;
    }
    return ['plan' => $plan];
}

/**
 * SQL-Bedingung „halber Urlaubstag": ein einzelner Tag mit 0,5 Urlaubstagen.
 * Die Oberfläche wertet ihn als „eine Tageshälfte frei" (sie kennt die
 * Arbeitszeit des Mechanikers); der Server blockiert beim Speichern deshalb nicht.
 *
 * @param string $alias Alias von hr_vacation_request_periods in der Abfrage
 * @return string
 */
function _plannerHalfDaySql($alias) {
    return "({$alias}.date_from = {$alias}.date_to AND {$alias}.days = 0.5)";
}

/**
 * SQL-Bausteine für Tabellen, die es nicht in jeder Firmen-DB gibt
 * (Personalmodul, Belegchronik). Fehlt eine Tabelle, darf ihr Name in der
 * Abfrage gar nicht vorkommen.
 *
 * @param object $db Firmen-Datenbank
 * @return array{vacation: bool, work_hours: bool, history: bool}
 */
function _plannerOptionalTables($db) {
    $present = existingTables($db, ['hr_vacation_requests', 'hr_vacation_request_periods', 'hr_work_hours', 'record_history_oserp', 'oe_instruction_times_lxcars']);
    return [
        'vacation'   => in_array('hr_vacation_requests', $present, true) && in_array('hr_vacation_request_periods', $present, true),
        'work_hours' => in_array('hr_work_hours', $present, true),
        'history'    => in_array('record_history_oserp', $present, true),
        'times'      => in_array('oe_instruction_times_lxcars', $present, true),
    ];
}

/**
 * FROM-Baustein: Kalendertermine der Abwesenheits-Kategorien, je Vorkommen
 * eine Zeile. Erwartet eine CTE p mit absence_cats und liefert die Aliase
 * ce (Termin), g (n = laufende Nummer des Vorkommens) und occ (s = Beginn,
 * e = Ende des Vorkommens, exklusiv).
 *
 *  - Ganztägige Termine speichert der Kalender mit dem letzten Tag als Ende
 *    (ein Tag: Ende = Beginn). Hier wird daraus der Folgetag 00:00.
 *  - Serientermine (freq, interval, repeat_end) werden bis $untilExpr
 *    aufgefächert; die Begrenzung über count setzt der Aufrufer mit
 *    _plannerAbsenceCountFilter().
 *
 * @param string $untilExpr SQL-Ausdruck (timestamp): bis hierhin werden Serien aufgefächert
 * @return string
 */
function _plannerAbsenceSource($untilExpr) {
    return "calendar_events ce
              JOIN p ON ce.category_id = ANY(p.absence_cats)
              CROSS JOIN LATERAL (
                  SELECT CASE WHEN ce.\"allDay\" THEN (COALESCE(ce.dtend, ce.dtstart)::date + 1)::timestamp
                              ELSE COALESCE(ce.dtend, ce.dtstart + interval '1 day') END - ce.dtstart AS len,
                         CASE ce.freq WHEN 'daily'   THEN make_interval(days   => GREATEST(COALESCE(ce.interval, 1), 1)::int)
                                      WHEN 'weekly'  THEN make_interval(weeks  => GREATEST(COALESCE(ce.interval, 1), 1)::int)
                                      WHEN 'monthly' THEN make_interval(months => GREATEST(COALESCE(ce.interval, 1), 1)::int)
                                      WHEN 'yearly'  THEN make_interval(years  => GREATEST(COALESCE(ce.interval, 1), 1)::int)
                                      ELSE interval '1 day' END AS every
              ) x
              CROSS JOIN LATERAL generate_series(
                  ce.dtstart,
                  -- Ende der Serie: bei fester Anzahl das letzte Vorkommen (das gespeicherte
                  -- repeat_end rechnet ohne Intervall und wäre bei zweiwöchigem Rhythmus zu früh),
                  -- sonst repeat_end; in jedem Fall höchstens bis zum gefragten Zeitraum
                  CASE WHEN ce.freq IN ('daily', 'weekly', 'monthly', 'yearly')
                       THEN LEAST(
                                CASE WHEN ce.count IS NOT NULL THEN ce.dtstart + x.every * GREATEST(ce.count - 1, 0)
                                     ELSE COALESCE(ce.repeat_end, 'infinity'::timestamp) END,
                                {$untilExpr})
                       ELSE ce.dtstart END,
                  x.every
              ) WITH ORDINALITY AS g(s, n)
              CROSS JOIN LATERAL (SELECT g.s AS s, g.s + x.len AS e) occ";
}

/**
 * WHERE-Baustein zu _plannerAbsenceSource(): Serien mit fester Anzahl enden nach count Vorkommen.
 *
 * @return string
 */
function _plannerAbsenceCountFilter() {
    return "(ce.freq IS NULL OR ce.count IS NULL OR g.n <= ce.count)";
}

/**
 * Gültiger Zeitstempel „YYYY-MM-DD HH:MM" (Sekunden optional)?
 *
 * @param mixed $value Eingabe
 * @return bool
 */
function _plannerIsTimestamp($value) {
    return is_string($value)
        && preg_match('/^(\d{4}-\d{2}-\d{2})[ T]([01]\d|2[0-3]):[0-5]\d(:[0-5]\d)?$/', $value, $m) === 1
        && _plannerIsDate($m[1]);
}

/**
 * Gültiges Datum „YYYY-MM-DD", das es im Kalender auch gibt (kein 31.02.)?
 *
 * @param mixed $value Eingabe
 * @return bool
 */
function _plannerIsDate($value) {
    return is_string($value)
        && preg_match('/^(\d{4})-(\d{2})-(\d{2})$/', $value, $m) === 1
        && checkdate(intval($m[2]), intval($m[3]), intval($m[1]));
}

/**
 * Gültige Block-Version (Zeitstempel mit Sekunden und optionalen Sekundenbruchteilen,
 * so wie getWorkshopPlan sie als version liefert)? Leer = keine Stand-Prüfung.
 *
 * @param mixed $value Eingabe
 * @return bool
 */
function _plannerIsVersion($value) {
    return $value === ''
        || (is_string($value) && preg_match('/^\d{4}-\d{2}-\d{2}[ T]\d{2}:\d{2}:\d{2}(\.\d{1,6})?$/', $value) === 1);
}

/**
 * Werkstattplan für einen Zeitraum — alles, was die Oberfläche braucht, in einer Abfrage.
 *
 *  - blocks:   Planungsblöcke, die den Zeitraum berühren, samt Auftrag, Kunde,
 *              Fahrzeug, Soll (minutes), Ist des Mechanikers (actual_minutes)
 *              und version (Stand für die Prüfung beim Speichern).
 *              mechanic_scheduled ist das Soll des Mechanikers an diesem Auftrag
 *              über ALLE Blöcke — das Ist hat kein Datum, verglichen wird darum
 *              immer der ganze Auftrag. order_initial / mechanic_initial sind
 *              die ursprüngliche Planzeit: der Stand am Ende des ersten
 *              Planungstages (ohne Historie die heutige Planzeit). Ein Block
 *              zählt dabei für den Mechaniker, bei dem er heute steht, ein
 *              inzwischen ausgeplanter für den damaligen.
 *  - unplanned: Ist-Zeit von Mechanikern, die an dem Auftrag keinen Block
 *              (mehr) haben — etwa nach einem Mechanikerwechsel
 *  - orders:   offene Aufträge (wie im Mechaniker-Modus: nicht geschlossen,
 *              nicht im ausgeblendeten Status, mindestens eine offene Anweisung)
 *              mit Vorgabezeit, bereits eingeplanter Zeit und vorbelegtem
 *              Mechaniker — daraus entsteht die offene Planungsliste
 *  - absences: Abwesenheiten im Zeitraum (Kalendertermine der Abwesenheits-
 *              Kategorien und genehmigter Urlaub)
 *  - schedules / work_hours: Arbeitszeitmodelle und Sollstunden je Mitarbeiter
 *  - categories, planner_category, absence_categories: Kalenderkategorien
 *
 * Die Mechaniker selbst (Mitglieder der Mechaniker-Gruppe) und die
 * Firmen-Arbeitszeit stehen bereits im Store und werden nicht erneut geliefert.
 *
 * @param string $data['date_from'] erster Tag (YYYY-MM-DD)
 * @param string $data['date_to']   letzter Tag (YYYY-MM-DD)
 * @param int    $data['oe_id']     optional: Auftrag, dessen erster Block als focus_date zurückkommt;
 *                                  er steht außerdem immer in der offenen Planungsliste
 * @testdata {"date_from": "2026-12-07", "date_to": "2026-12-13", "oe_id": 0}
 */
function getWorkshopPlan($data) {
    $db = DbhCompany::begin();
    $guard = _plannerGuard($db, 'read');
    if (!$guard) return;

    $dateFrom = $data['date_from'] ?? date('Y-m-d');
    $dateTo   = $data['date_to'] ?? $dateFrom;
    foreach ([$dateFrom, $dateTo] as $d) {
        if (!_plannerIsDate($d)) {
            resultInfo(false, 'VALIDATION_ERROR', 'Ungültiges Datum');
            return;
        }
    }

    $opt = _plannerOptionalTables($db);

    // Genehmigter Urlaub; die dazu vom Personalmodul angelegten Kalendertermine
    // zählen nicht noch einmal, falls ihre Kategorie als Abwesenheit markiert ist
    $halfDay = _plannerHalfDaySql('vp');
    $vacationUnion = $opt['vacation']
        ? "UNION ALL
           SELECT NULL::int, r.employee_id, vp.date_from::timestamp, (vp.date_to + 1)::timestamp, TRUE,
                  NULL::int, NULL::text, NULL::text, 'vacation',
                  {$halfDay}, FALSE
             FROM hr_vacation_request_periods vp
             JOIN hr_vacation_requests r ON r.id = vp.request_id
             CROSS JOIN p
            WHERE r.status = 'approved' AND vp.date_from <= p.d_to AND vp.date_to >= p.d_from"
        : "";
    $vacationEventFilter = $opt['vacation']
        ? "AND NOT EXISTS (SELECT 1 FROM hr_vacation_request_periods hv WHERE hv.calendar_event_id = ce.id)"
        : "";
    // Ist-Zeit zählt für den, der sie erfasst hat (Timer-Sitzung), wie in der
    // Leistungsauswertung; Anweisungen ohne Sitzung zählen für ihren Mechaniker
    $actual = $opt['times']
        ? "SELECT w.oe_id, w.mechanic_id, SUM(w.minutes)::int AS actual
             FROM (
                 SELECT i.oe_id, COALESCE(t.employee_id, i.employee_id) AS mechanic_id, t.minutes
                   FROM oe_instruction_times_lxcars t
                   JOIN oe_instructions_lxcars i ON i.id = t.instruction_id
                  WHERE i.oe_id IN (SELECT oe_id FROM vis)
                 UNION ALL
                 SELECT i.oe_id, i.employee_id, i.actual_minutes
                   FROM oe_instructions_lxcars i
                  WHERE i.oe_id IN (SELECT oe_id FROM vis) AND i.actual_minutes > 0
                    AND NOT EXISTS (SELECT 1 FROM oe_instruction_times_lxcars t WHERE t.instruction_id = i.id)
             ) w
            WHERE w.mechanic_id IS NOT NULL
            GROUP BY w.oe_id, w.mechanic_id"
        : "SELECT i.oe_id, i.employee_id AS mechanic_id, COALESCE(SUM(i.actual_minutes), 0)::int AS actual
             FROM oe_instructions_lxcars i
            WHERE i.oe_id IN (SELECT oe_id FROM vis) AND i.employee_id IS NOT NULL
            GROUP BY i.oe_id, i.employee_id";
    // Ursprüngliche Planzeit: Stand der Blöcke am Ende des ersten Planungstages,
    // aus der Historie nachgerechnet. Erster Planungstag = Tag des ersten
    // Einplanens, das nicht noch am selben Tag wieder ausgeplant wurde.
    $initial = $opt['history']
        ? "hist AS (
            SELECT h.id, h.record_id AS oe_id, h.row_id, h.action, h.itime, h.changes
              FROM record_history_oserp h
             WHERE h.record_table = 'lxcars_planner' AND h.table_name = 'calendar_events'
               AND h.row_id IS NOT NULL
               AND h.record_id IN (SELECT oe_id FROM cand)
        ),
        day0 AS (
            SELECT i.oe_id, MIN(i.itime::date) AS d
              FROM hist i
             WHERE i.action = 'INSERT'
               AND NOT EXISTS (SELECT 1 FROM hist x
                                WHERE x.row_id = i.row_id AND x.action = 'DELETE' AND x.itime::date = i.itime::date)
             GROUP BY i.oe_id
        ),
        init AS (
            SELECT s.oe_id, s.id,
                   CASE WHEN s.mechanic ~ '^[0-9]+$' THEN s.mechanic::int END AS mechanic_id,
                   split_part(s.duration, ':', 1)::int * 60 + split_part(s.duration, ':', 2)::int AS minutes
              FROM (
                  SELECT DISTINCT ON (h.row_id) h.oe_id, h.row_id AS id, h.action,
                         (SELECT d.changes->'duration'->>'new' FROM hist d
                           WHERE d.row_id = h.row_id AND d.itime < day0.d + 1 AND jsonb_exists(d.changes, 'duration')
                           ORDER BY d.itime DESC, d.id DESC LIMIT 1) AS duration,
                         (SELECT m.changes->'mechanic_id'->>'new' FROM hist m
                           WHERE m.row_id = h.row_id AND m.itime < day0.d + 1 AND jsonb_exists(m.changes, 'mechanic_id')
                           ORDER BY m.itime DESC, m.id DESC LIMIT 1) AS mechanic
                    FROM hist h
                    JOIN day0 ON day0.oe_id = h.oe_id
                   WHERE h.itime < day0.d + 1
                   ORDER BY h.row_id, h.itime DESC, h.id DESC
              ) s
             WHERE s.action <> 'DELETE' AND s.duration ~ '^[0-9]{1,3}:[0-9]{2}$'
        )"
        : "day0 AS (SELECT NULL::int AS oe_id, NULL::date AS d WHERE FALSE),
        init AS (SELECT NULL::int AS oe_id, NULL::int AS id, NULL::int AS mechanic_id, NULL::int AS minutes WHERE FALSE)";
    $absenceSource = _plannerAbsenceSource('(p.d_to + 1)::timestamp');
    $absenceCount  = _plannerAbsenceCountFilter();
    $workHours = $opt['work_hours']
        ? "COALESCE((SELECT json_object_agg(w.employee_id, json_build_array(
                        w.hours_mon, w.hours_tue, w.hours_wed, w.hours_thu, w.hours_fri, w.hours_sat, w.hours_sun))
                       FROM hr_work_hours w), '{}'::json)"
        : "'{}'::json";

    $row = $db->getOne(
        "WITH p AS (
            SELECT :d_from::date AS d_from,
                   :d_to::date   AS d_to,
                   :focus::int   AS focus,
                   (SELECT NULLIF(regexp_replace(COALESCE(value, ''), '[^0-9]', '', 'g'), '')::int
                      FROM defaults_oserp WHERE key = 'lxcars_planner_category') AS cat,
                   COALESCE((SELECT array_remove(string_to_array(regexp_replace(COALESCE(value, ''), '[^0-9,]', '', 'g'), ','), '')::int[]
                      FROM defaults_oserp WHERE key = 'lxcars_planner_absence_categories'), '{}'::int[]) AS absence_cats,
                   COALESCE((SELECT value FROM defaults_oserp WHERE key = 'lxcars_order_hide_status'), '') AS hide_status
        ),
        -- alle Planungsblöcke; Planzeit aus duration, sonst die Blocklänge
        blk AS (
            SELECT ce.id, ce.order_id AS oe_id, ce.uid AS mechanic_id, ce.dtstart,
                   COALESCE(ce.dtend, ce.dtstart + interval '1 hour') AS dtend,
                   COALESCE(ce.mtime, ce.itime) AS version,
                   COALESCE(
                       CASE WHEN ce.duration ~ '^[0-9]{1,3}:[0-9]{2}$'
                            THEN split_part(ce.duration, ':', 1)::int * 60 + split_part(ce.duration, ':', 2)::int END,
                       (EXTRACT(EPOCH FROM (COALESCE(ce.dtend, ce.dtstart + interval '1 hour') - ce.dtstart)) / 60)::int
                   ) AS minutes
              FROM calendar_events ce
              JOIN p ON ce.category_id = p.cat
             WHERE ce.order_id IS NOT NULL
        ),
        vis AS (
            SELECT b.* FROM blk b CROSS JOIN p
             WHERE b.dtstart < p.d_to + 1 AND b.dtend > p.d_from
        ),
        open_oe AS (
            SELECT o.id AS oe_id
              FROM oe o
              LEFT JOIN oe_ext ext ON ext.oe_id = o.id
              CROSS JOIN p
             WHERE o.closed IS NOT TRUE
               AND o.customer_id IS NOT NULL
               AND o.record_type NOT IN ('sales_quotation', 'request_quotation')
               -- der aus dem Auftrag heraus aufgerufene Auftrag steht immer in der Liste,
               -- auch ohne offene Arbeitsanweisung
               AND (o.id = p.focus
                    OR ((ext.status IS NULL OR ext.status <> p.hide_status)
                        AND EXISTS (SELECT 1 FROM oe_instructions_lxcars i WHERE i.oe_id = o.id AND i.done = false)))
        ),
        cand AS (
            SELECT oe_id FROM vis UNION SELECT oe_id FROM open_oe
        ),
        ins AS (
            SELECT i.oe_id,
                   COALESCE(SUM(i.planned_minutes), 0)::int AS planned,
                   COALESCE(SUM(i.actual_minutes), 0)::int  AS actual,
                   COUNT(*)::int                             AS total,
                   (COUNT(*) FILTER (WHERE i.done))::int     AS done,
                   (ARRAY_AGG(i.description ORDER BY i.sort_order, i.id))[1] AS description,
                   MODE() WITHIN GROUP (ORDER BY i.employee_id)
                       FILTER (WHERE i.employee_id IS NOT NULL AND i.done IS NOT TRUE) AS mechanic_id
              FROM oe_instructions_lxcars i
             WHERE i.oe_id IN (SELECT oe_id FROM cand)
             GROUP BY i.oe_id
        ),
        -- Ist-Zeit je Auftrag und Mechaniker (für den Soll-Ist-Vergleich am Block)
        act AS (
            {$actual}
        ),
        {$initial},
        -- ursprüngliche Planzeit je Auftrag und je Auftrag + Mechaniker: ein Block zählt für den
        -- Mechaniker, bei dem er heute steht, ein inzwischen ausgeplanter für den damaligen
        isum AS (
            SELECT i.oe_id, SUM(i.minutes)::int AS minutes FROM init i GROUP BY i.oe_id
        ),
        imech AS (
            SELECT i.oe_id, COALESCE(b.mechanic_id, i.mechanic_id) AS mechanic_id, SUM(i.minutes)::int AS minutes
              FROM init i
              LEFT JOIN blk b ON b.id = i.id
             GROUP BY i.oe_id, COALESCE(b.mechanic_id, i.mechanic_id)
        ),
        -- Soll je Auftrag und je Auftrag + Mechaniker über alle Blöcke (auch außerhalb des Zeitraums)
        sch AS (
            SELECT b.oe_id, SUM(b.minutes)::int AS minutes, COUNT(*)::int AS n
              FROM blk b
             WHERE b.oe_id IN (SELECT oe_id FROM cand)
             GROUP BY b.oe_id
        ),
        msch AS (
            SELECT b.oe_id, b.mechanic_id, SUM(b.minutes)::int AS minutes
              FROM blk b
             WHERE b.oe_id IN (SELECT oe_id FROM vis)
             GROUP BY b.oe_id, b.mechanic_id
        ),
        ord AS (
            SELECT o.id AS oe_id, o.ordnumber, o.transdate, COALESCE(o.closed, FALSE) AS closed,
                   o.customer_id, cu.name AS customer_name,
                   COALESCE(NULLIF(ext.kennzeichen, ''), car.c_ln) AS kennzeichen,
                   car.c_id,
                   NULLIF(TRIM(CONCAT_WS(' ', kba.hersteller, kba.d2)), '') AS vehicle,
                   ext.status, ext.bringetermin, ext.fertigstellung,
                   COALESCE(ins.planned, 0) AS planned_minutes,
                   COALESCE(ins.actual, 0)  AS actual_minutes,
                   COALESCE(ins.total, 0)   AS instructions_total,
                   COALESCE(ins.done, 0)    AS instructions_done,
                   ins.description, ins.mechanic_id,
                   COALESCE(sch.minutes, 0) AS scheduled_minutes,
                   CASE WHEN day0.oe_id IS NOT NULL THEN COALESCE(isum.minutes, 0)
                        ELSE COALESCE(sch.minutes, 0) END AS initial_minutes,
                   (day0.oe_id IS NOT NULL) AS has_initial,
                   COALESCE(sch.n, 0)       AS block_count,
                   EXISTS (SELECT 1 FROM open_oe x WHERE x.oe_id = o.id) AS open
              FROM cand
              JOIN oe o ON o.id = cand.oe_id
              LEFT JOIN customer cu     ON cu.id = o.customer_id
              LEFT JOIN oe_ext ext      ON ext.oe_id = o.id
              LEFT JOIN cars_lxcars car ON car.c_id = ext.c_id
              LEFT JOIN kba_lxcars kba  ON kba.id = car.kba_id
              LEFT JOIN ins ON ins.oe_id = o.id
              LEFT JOIN sch ON sch.oe_id = o.id
              LEFT JOIN day0 ON day0.oe_id = o.id
              LEFT JOIN isum ON isum.oe_id = o.id
        ),
        absent AS (
            SELECT ce.id, ce.uid AS mechanic_id, occ.s AS dtstart, occ.e AS dtend,
                   COALESCE(ce.\"allDay\", FALSE) AS all_day, ce.category_id, ce.title, ce.description AS note,
                   'event' AS source, FALSE AS half_day, (ce.freq IS NOT NULL) AS recurring
              FROM {$absenceSource}
             WHERE {$absenceCount}
               AND occ.s < p.d_to + 1
               AND occ.e > p.d_from
               {$vacationEventFilter}
            {$vacationUnion}
        )
        SELECT json_build_object(
            'date_from', (SELECT d_from FROM p),
            'date_to',   (SELECT d_to FROM p),
            'blocks', COALESCE((
                SELECT json_agg(json_build_object(
                           'id', v.id, 'oe_id', v.oe_id, 'mechanic_id', v.mechanic_id,
                           'dtstart', v.dtstart, 'dtend', v.dtend, 'minutes', v.minutes,
                           'version', v.version,
                           'actual_minutes', COALESCE(act.actual, 0),
                           'mechanic_scheduled', COALESCE(msch.minutes, v.minutes),
                           'mechanic_initial', CASE WHEN o.has_initial THEN COALESCE(imech.minutes, 0)
                                                    ELSE COALESCE(msch.minutes, v.minutes) END,
                           'ordnumber', o.ordnumber, 'customer_id', o.customer_id, 'customer_name', o.customer_name,
                           'kennzeichen', o.kennzeichen, 'c_id', o.c_id, 'vehicle', o.vehicle,
                           'status', o.status, 'closed', o.closed, 'description', o.description,
                           'bringetermin', o.bringetermin, 'fertigstellung', o.fertigstellung,
                           'order_planned', o.planned_minutes, 'order_actual', o.actual_minutes,
                           'order_scheduled', o.scheduled_minutes, 'order_initial', o.initial_minutes,
                           'block_count', o.block_count,
                           'instructions_total', o.instructions_total, 'instructions_done', o.instructions_done
                       ) ORDER BY v.dtstart, v.id)
                  FROM vis v
                  JOIN ord o ON o.oe_id = v.oe_id
                  LEFT JOIN act ON act.oe_id = v.oe_id AND act.mechanic_id = v.mechanic_id
                  LEFT JOIN msch ON msch.oe_id = v.oe_id AND msch.mechanic_id = v.mechanic_id
                  LEFT JOIN imech ON imech.oe_id = v.oe_id AND imech.mechanic_id = v.mechanic_id
            ), '[]'::json),
            'unplanned', COALESCE((
                SELECT json_agg(json_build_object('oe_id', a.oe_id, 'mechanic_id', a.mechanic_id, 'actual_minutes', a.actual)
                                ORDER BY a.oe_id, a.mechanic_id)
                  FROM act a
                 WHERE a.actual > 0
                   AND NOT EXISTS (SELECT 1 FROM blk b WHERE b.oe_id = a.oe_id AND b.mechanic_id = a.mechanic_id)
            ), '[]'::json),
            'orders', COALESCE((
                SELECT json_agg(json_build_object(
                           'oe_id', o.oe_id, 'ordnumber', o.ordnumber, 'transdate', o.transdate,
                           'customer_id', o.customer_id, 'customer_name', o.customer_name,
                           'kennzeichen', o.kennzeichen, 'c_id', o.c_id, 'vehicle', o.vehicle,
                           'status', o.status, 'description', o.description,
                           'bringetermin', o.bringetermin, 'fertigstellung', o.fertigstellung,
                           'planned_minutes', o.planned_minutes, 'actual_minutes', o.actual_minutes,
                           'scheduled_minutes', o.scheduled_minutes, 'block_count', o.block_count,
                           'mechanic_id', o.mechanic_id,
                           'instructions_total', o.instructions_total, 'instructions_done', o.instructions_done
                       ) ORDER BY o.bringetermin NULLS LAST, o.transdate, o.oe_id)
                  FROM ord o WHERE o.open
            ), '[]'::json),
            'absences', COALESCE((
                SELECT json_agg(json_build_object(
                           'id', a.id, 'mechanic_id', a.mechanic_id, 'dtstart', a.dtstart, 'dtend', a.dtend,
                           'all_day', a.all_day, 'category_id', a.category_id, 'title', a.title,
                           'note', a.note, 'source', a.source, 'half_day', a.half_day,
                           'recurring', a.recurring
                       ) ORDER BY a.dtstart)
                  FROM absent a
            ), '[]'::json),
            'schedules', COALESCE((
                SELECT json_object_agg(c.employee_id, c.value)
                  FROM employee_config_oserp c
                 WHERE c.key = 'lxcars_work_schedule' AND COALESCE(c.value, '') <> ''
            ), '{}'::json),
            'colors', COALESCE((
                SELECT json_object_agg(c.employee_id, c.value)
                  FROM employee_config_oserp c
                 WHERE c.key = 'lxcars_planner_color' AND c.value ~ '^#[0-9A-Fa-f]{6}$'
            ), '{}'::json),
            'work_hours', {$workHours},
            'categories', COALESCE((
                SELECT json_agg(json_build_object('id', ec.id, 'label', ec.label, 'color', ec.color)
                                ORDER BY ec.cat_order, ec.id)
                  FROM event_category ec
            ), '[]'::json),
            'planner_category', (SELECT cat FROM p),
            'absence_categories', (SELECT to_json(absence_cats) FROM p),
            'focus_date', (SELECT MIN(b.dtstart)::date FROM blk b JOIN p ON b.oe_id = p.focus)
        ) AS result",
        [':d_from' => $dateFrom, ':d_to' => $dateTo, ':focus' => intval($data['oe_id'] ?? 0)]
    );

    $result = $row ? json_decode($row['result'], true) : null;
    if ($result) {
        $result['permissions'] = ['plan' => $guard['plan']];
    }
    resultInfo(true, 'OK', ['result' => $result]);
}

/**
 * Legt einen Planungsblock an oder ändert ihn (Einplanen, Verschieben,
 * Mechanikerwechsel, Dauer ändern) — eine Anweisung für alles:
 *
 *  1. Konflikte ermitteln: andere Blöcke desselben Mechanikers im Zeitraum,
 *     Abwesenheiten (Kalender und genehmigter Urlaub).
 *  2. Gibt es Konflikte und force ist nicht gesetzt, wird NICHTS gespeichert;
 *     die Konflikte kommen zurück und der Benutzer entscheidet.
 *  3. Sonst: Block speichern, offene Arbeitsanweisungen des Auftrags dem
 *     Mechaniker zuordnen (unbelegte und die des bisherigen Mechanikers —
 *     damit steht der Auftrag auch im Mechaniker-Modus), Historie schreiben.
 *     Begonnene Anweisungen (erfasste Zeit oder laufender Timer) behalten
 *     ihren Mechaniker, ebenso die des bisherigen Mechanikers, solange er
 *     noch einen anderen Block an diesem Auftrag hat.
 *
 * Blöcke abgeschlossener Aufträge, die noch in der Zukunft liegen, zählen
 * nicht als Belegung. Beim ersten Block überhaupt entsteht die
 * Planer-Kategorie des Kalenders. Gibt es den Block nicht mehr (inzwischen
 * von jemand anderem ausgeplant) oder ist er neuer als expected_version
 * (inzwischen von jemand anderem geändert), kommt BLOCK_CHANGED zurück und
 * nichts wird gespeichert.
 *
 * @param int    $data['id']             Block-ID (leer = neuer Block)
 * @param int    $data['oe_id']          Auftrag (nur beim Anlegen nötig)
 * @param int    $data['mechanic_id']    Mechaniker (employee.id)
 * @param string $data['dtstart']        Beginn „YYYY-MM-DD HH:MM"
 * @param string $data['dtend']          Ende „YYYY-MM-DD HH:MM" (Beginn + Planzeit + übersprungene Pausen)
 * @param int    $data['minutes']        Planzeit in Minuten (reine Arbeitszeit)
 * @param bool   $data['force']          Überschneidung bewusst zulassen
 * @param string $data['category_label'] Name der Planer-Kategorie, falls sie erst angelegt wird
 * @param string $data['expected_version'] Stand des Blocks, den der Aufrufer kennt (version aus getWorkshopPlan); leer = ohne Prüfung
 * @testdata {"oe_id": 1, "mechanic_id": 1085, "dtstart": "2026-12-08 08:00", "dtend": "2026-12-08 10:30", "minutes": 120, "force": false, "category_label": "Werkstattplanung", "expected_version": ""}
 */
function saveWorkshopPlanBlock($data) {
    $db = DbhCompany::begin();
    if (!_plannerGuard($db, 'write')) return;

    $id       = intval($data['id'] ?? 0);
    $oeId     = intval($data['oe_id'] ?? 0);
    $mechanic = intval($data['mechanic_id'] ?? 0);
    $minutes  = intval($data['minutes'] ?? 0);
    $start    = $data['dtstart'] ?? '';
    $end      = $data['dtend'] ?? '';
    $force    = in_array($data['force'] ?? false, [true, 1, '1', 'true'], true);
    $label    = trim((string)($data['category_label'] ?? '')) ?: 'Werkstattplanung';
    $expected = trim((string)($data['expected_version'] ?? ''));

    if ($mechanic <= 0 || ($id <= 0 && $oeId <= 0) || !_plannerIsTimestamp($start) || !_plannerIsTimestamp($end)
        || $minutes < 5 || $minutes > 6000 || strtotime($end) <= strtotime($start) || !_plannerIsVersion($expected)) {
        resultInfo(false, 'VALIDATION_ERROR', 'Auftrag, Mechaniker, Beginn, Ende und Planzeit erforderlich');
        return;
    }

    $opt = _plannerOptionalTables($db);
    $absenceSource = _plannerAbsenceSource('p.e');
    $absenceCount  = _plannerAbsenceCountFilter();
    $halfDay = _plannerHalfDaySql('vp');
    $vacationConflicts = $opt['vacation']
        ? "UNION ALL
           SELECT 'vacation', NULL::int, NULL::int, NULL::text, vp.date_from::timestamp, (vp.date_to + 1)::timestamp, NULL::text
             FROM hr_vacation_request_periods vp
             JOIN hr_vacation_requests r ON r.id = vp.request_id
             CROSS JOIN p
            WHERE r.status = 'approved' AND r.employee_id = p.mechanic
              AND NOT {$halfDay}
              AND vp.date_from::timestamp < p.e AND (vp.date_to + 1)::timestamp > p.s"
        : "";
    $vacationEventFilter = $opt['vacation']
        ? "AND NOT EXISTS (SELECT 1 FROM hr_vacation_request_periods hv WHERE hv.calendar_event_id = ce.id)"
        : "";
    $history = $opt['history']
        ? ", hist AS (
            INSERT INTO record_history_oserp
                   (record_table, record_id, table_name, row_id, row_label, action, changes, employee_id, source)
            SELECT 'lxcars_planner', s.order_id, 'calendar_events', s.id, s.title,
                   CASE WHEN old.id IS NULL THEN 'INSERT' ELSE 'UPDATE' END,
                   jsonb_strip_nulls(jsonb_build_object(
                       'dtstart', CASE WHEN old.dtstart IS DISTINCT FROM s.dtstart
                                       THEN jsonb_build_object('old', old.dtstart, 'new', s.dtstart) END,
                       'dtend', CASE WHEN old.dtend IS DISTINCT FROM s.dtend
                                     THEN jsonb_build_object('old', old.dtend, 'new', s.dtend) END,
                       'mechanic_id', CASE WHEN old.uid IS DISTINCT FROM s.uid
                                           THEN jsonb_build_object('old', old.uid, 'new', s.uid) END,
                       'duration', CASE WHEN old.duration IS DISTINCT FROM s.duration
                                        THEN jsonb_build_object('old', old.duration, 'new', s.duration) END,
                       'forced', CASE WHEN p.force AND EXISTS (SELECT 1 FROM conflicts)
                                      THEN jsonb_build_object('old', NULL, 'new', TRUE) END
                   )),
                   p.actor, NULLIF(current_setting('oserp.source', true), '')
              FROM saved s
              CROSS JOIN p
              LEFT JOIN old ON TRUE
             WHERE old.id IS NULL
                OR (old.dtstart, old.dtend, old.uid, old.duration) IS DISTINCT FROM (s.dtstart, s.dtend, s.uid, s.duration)
        )"
        : "";

    $row = $db->getOne(
        "WITH p AS (
            SELECT NULLIF(:id::int, 0)    AS id,
                   NULLIF(:oe_id::int, 0) AS oe_id,
                   :mechanic::int         AS mechanic,
                   :s::timestamp          AS s,
                   :e::timestamp          AS e,
                   :minutes::int          AS minutes,
                   :force::boolean        AS force,
                   :label::text           AS label,
                   NULLIF(:expected::text, '')::timestamp AS expected,
                   NULLIF(current_setting('oserp.employee_id', true), '')::int AS actor,
                   (SELECT NULLIF(regexp_replace(COALESCE(value, ''), '[^0-9]', '', 'g'), '')::int
                      FROM defaults_oserp WHERE key = 'lxcars_planner_category') AS cfg_cat,
                   COALESCE((SELECT array_remove(string_to_array(regexp_replace(COALESCE(value, ''), '[^0-9,]', '', 'g'), ','), '')::int[]
                      FROM defaults_oserp WHERE key = 'lxcars_planner_absence_categories'), '{}'::int[]) AS absence_cats
        ),
        -- Planer-Kategorie: anlegen, wenn sie fehlt (erster Block oder Kategorie gelöscht)
        new_cat AS (
            INSERT INTO event_category (label, color, cat_order)
            SELECT p.label, '#1565C0', COALESCE((SELECT MAX(cat_order) FROM event_category), 0) + 1
              FROM p
             WHERE NOT EXISTS (SELECT 1 FROM event_category ec WHERE ec.id = p.cfg_cat)
            RETURNING id
        ),
        set_cat AS (
            INSERT INTO defaults_oserp (key, value)
            SELECT 'lxcars_planner_category', id::text FROM new_cat
            ON CONFLICT (key) DO UPDATE SET value = EXCLUDED.value, mtime = now()
            RETURNING value
        ),
        cat AS (
            SELECT COALESCE((SELECT id FROM new_cat), (SELECT cfg_cat FROM p)) AS id
        ),
        old AS (
            SELECT ce.* FROM calendar_events ce
              JOIN p ON ce.id = p.id
              JOIN cat ON ce.category_id = cat.id
        ),
        target AS (
            SELECT COALESCE((SELECT order_id FROM old), p.oe_id) AS oe_id FROM p
        ),
        conflicts AS (
            SELECT 'block' AS kind, ce.id, ce.order_id AS oe_id, o.ordnumber, ce.dtstart, ce.dtend, ce.title
              FROM calendar_events ce
              CROSS JOIN p
              JOIN cat ON ce.category_id = cat.id
              LEFT JOIN oe o ON o.id = ce.order_id
             WHERE ce.uid = p.mechanic
               AND ce.order_id IS NOT NULL
               AND ce.id IS DISTINCT FROM p.id
               AND ce.dtstart < p.e
               AND COALESCE(ce.dtend, ce.dtstart + interval '1 hour') > p.s
               AND NOT (o.closed IS TRUE AND ce.dtstart > LOCALTIMESTAMP)
            UNION ALL
            SELECT 'absence', ce.id, NULL::int, NULL::text, occ.s, occ.e, ce.title
              FROM {$absenceSource}
             WHERE ce.uid = p.mechanic
               AND {$absenceCount}
               AND occ.s < p.e
               AND occ.e > p.s
               {$vacationEventFilter}
            {$vacationConflicts}
        ),
        src AS (
            SELECT o.id AS oe_id, o.customer_id, cu.name AS customer_name,
                   CONCAT_WS(' · ', NULLIF(o.ordnumber, ''), NULLIF(cu.name, ''),
                             NULLIF(COALESCE(NULLIF(ext.kennzeichen, ''), car.c_ln), '')) AS title,
                   (SELECT i.description FROM oe_instructions_lxcars i
                     WHERE i.oe_id = o.id ORDER BY i.sort_order, i.id LIMIT 1) AS description
              FROM target
              JOIN oe o ON o.id = target.oe_id
                       -- neu eingeplant werden nur offene Kundenaufträge; ein vorhandener
                       -- Block bleibt verschiebbar, auch wenn der Auftrag inzwischen zu ist
                       AND ((SELECT id FROM p) IS NOT NULL
                            OR (o.closed IS NOT TRUE AND o.customer_id IS NOT NULL
                                AND COALESCE(o.record_type::text, '') NOT IN ('sales_quotation', 'request_quotation')))
              LEFT JOIN customer cu     ON cu.id = o.customer_id
              LEFT JOIN oe_ext ext      ON ext.oe_id = o.id
              LEFT JOIN cars_lxcars car ON car.c_id = ext.c_id
        ),
        ins AS (
            INSERT INTO calendar_events
                   (title, description, dtstart, dtend, \"allDay\", prio, visibility,
                    uid, cvp_id, cvp_name, cvp_type, order_id, category_id, duration)
            SELECT src.title, src.description, p.s, p.e, FALSE, 1, -1,
                   p.mechanic, src.customer_id, src.customer_name, 'C', src.oe_id, cat.id,
                   LPAD((p.minutes / 60)::text, 2, '0') || ':' || LPAD((p.minutes % 60)::text, 2, '0')
              FROM p
              CROSS JOIN cat
              JOIN src ON TRUE
             WHERE p.id IS NULL
               AND (p.force OR NOT EXISTS (SELECT 1 FROM conflicts))
            RETURNING *
        ),
        upd AS (
            UPDATE calendar_events ce
               SET dtstart = p.s, dtend = p.e, uid = p.mechanic, title = src.title, description = src.description,
                   duration = LPAD((p.minutes / 60)::text, 2, '0') || ':' || LPAD((p.minutes % 60)::text, 2, '0'),
                   mtime = now()
              FROM p
              JOIN old ON TRUE
              JOIN src ON TRUE
             WHERE ce.id = old.id
               AND (p.force OR NOT EXISTS (SELECT 1 FROM conflicts))
               -- Stand-Prüfung direkt an der Zeile: wartet die Anweisung auf eine gleichzeitige
               -- Änderung, gilt danach deren neuer Stand
               AND (p.expected IS NULL OR COALESCE(ce.mtime, ce.itime) = p.expected)
            RETURNING ce.*
        ),
        saved AS (
            SELECT * FROM ins UNION ALL SELECT * FROM upd
        ),
        assign AS (
            UPDATE oe_instructions_lxcars i
               SET employee_id = s.uid
              FROM saved s
              LEFT JOIN old ON TRUE
             WHERE i.oe_id = s.order_id
               AND i.done IS NOT TRUE
               AND COALESCE(i.actual_minutes, 0) = 0
               AND i.timer_started_at IS NULL
               AND (i.employee_id IS NULL
                    OR (i.employee_id = old.uid
                        AND NOT EXISTS (SELECT 1 FROM calendar_events x
                                         WHERE x.order_id = s.order_id AND x.uid = old.uid
                                           AND x.category_id = s.category_id AND x.id <> s.id)))
               AND i.employee_id IS DISTINCT FROM s.uid
            RETURNING i.id
        )
        {$history}
        SELECT json_build_object(
            'saved', (SELECT json_build_object('id', s.id, 'oe_id', s.order_id, 'mechanic_id', s.uid,
                                               'dtstart', s.dtstart, 'dtend', s.dtend,
                                               'version', COALESCE(s.mtime, s.itime)) FROM saved s),
            'conflicts', COALESCE((SELECT json_agg(json_build_object(
                             'kind', c.kind, 'id', c.id, 'oe_id', c.oe_id, 'ordnumber', c.ordnumber,
                             'dtstart', c.dtstart, 'dtend', c.dtend, 'title', c.title
                         ) ORDER BY c.dtstart) FROM conflicts c), '[]'::json),
            'planner_category', (SELECT id FROM cat),
            'assigned_instructions', (SELECT COUNT(*) FROM assign),
            'found', EXISTS (SELECT 1 FROM src),
            'gone', (SELECT p.id IS NOT NULL AND NOT EXISTS (SELECT 1 FROM old) FROM p),
            'stale', (SELECT p.expected IS NOT NULL
                             AND EXISTS (SELECT 1 FROM old o WHERE COALESCE(o.mtime, o.itime) <> p.expected) FROM p)
        ) AS result",
        [
            ':id' => $id, ':oe_id' => $oeId, ':mechanic' => $mechanic,
            ':s' => $start, ':e' => $end, ':minutes' => $minutes,
            ':force' => $force, ':label' => $label, ':expected' => $expected,
        ]
    );

    $result = $row ? json_decode($row['result'], true) : null;
    if ($result && (!empty($result['gone']) || !empty($result['stale']))) {
        resultInfo(false, 'BLOCK_CHANGED', 'Der Planungsblock wurde inzwischen von jemand anderem geändert oder entfernt');
        return;
    }
    if (!$result || empty($result['found'])) {
        resultInfo(false, 'NOT_FOUND', 'Auftrag oder Planungsblock nicht gefunden');
        return;
    }
    // Nichts gespeichert, obwohl kein Konflikt dagegen spricht (oder er zugelassen war):
    // eine gleichzeitige Änderung ist dieser Anweisung zuvorgekommen
    if (!$result['saved'] && ($force || empty($result['conflicts']))) {
        resultInfo(false, 'BLOCK_CHANGED', 'Der Planungsblock wurde inzwischen von jemand anderem geändert oder entfernt');
        return;
    }
    // Nichts gespeichert = Konflikt, über den der Benutzer entscheidet (kein Fehler)
    resultInfo(true, $result['saved'] ? 'SAVED' : 'CONFLICT', ['result' => $result]);
}

/**
 * Nimmt einen Planungsblock aus dem Kalender (der Auftrag steht danach wieder
 * in der offenen Planungsliste). Die Mechaniker-Zuordnung der Arbeitsanweisungen
 * bleibt bestehen. Ist der Block neuer als expected_version (inzwischen von
 * jemand anderem geändert), bleibt er stehen und BLOCK_CHANGED kommt zurück.
 *
 * @param int    $data['id']               Block-ID
 * @param string $data['expected_version'] Stand des Blocks, den der Aufrufer kennt (version aus getWorkshopPlan); leer = ohne Prüfung
 * @testdata {"id": 1, "expected_version": ""}
 */
function deleteWorkshopPlanBlock($data) {
    $db = DbhCompany::begin();
    if (!_plannerGuard($db, 'write')) return;

    $id = intval($data['id'] ?? 0);
    $expected = trim((string)($data['expected_version'] ?? ''));
    if ($id <= 0 || !_plannerIsVersion($expected)) {
        resultInfo(false, 'VALIDATION_ERROR', 'Block-ID erforderlich');
        return;
    }

    $history = _plannerOptionalTables($db)['history']
        ? ", hist AS (
            INSERT INTO record_history_oserp
                   (record_table, record_id, table_name, row_id, row_label, action, changes, employee_id, source)
            SELECT 'lxcars_planner', d.order_id, 'calendar_events', d.id, d.title, 'DELETE',
                   jsonb_build_object(
                       'dtstart', jsonb_build_object('old', d.dtstart, 'new', NULL),
                       'dtend', jsonb_build_object('old', d.dtend, 'new', NULL),
                       'mechanic_id', jsonb_build_object('old', d.uid, 'new', NULL),
                       'duration', jsonb_build_object('old', d.duration, 'new', NULL)),
                   NULLIF(current_setting('oserp.employee_id', true), '')::int,
                   NULLIF(current_setting('oserp.source', true), '')
              FROM del d
        )"
        : "";

    $row = $db->getOne(
        "WITH p AS (
            SELECT :id::int AS id,
                   NULLIF(:expected::text, '')::timestamp AS expected,
                   (SELECT NULLIF(regexp_replace(COALESCE(value, ''), '[^0-9]', '', 'g'), '')::int
                      FROM defaults_oserp WHERE key = 'lxcars_planner_category') AS cat
        ),
        cur AS (
            SELECT ce.id FROM calendar_events ce
              JOIN p ON ce.id = p.id AND ce.category_id = p.cat
             WHERE ce.order_id IS NOT NULL
        ),
        del AS (
            DELETE FROM calendar_events ce
             USING p
             WHERE ce.id = p.id
               AND ce.order_id IS NOT NULL
               AND ce.category_id = p.cat
               AND (p.expected IS NULL OR COALESCE(ce.mtime, ce.itime) = p.expected)
            RETURNING ce.*
        )
        {$history}
        SELECT (SELECT COUNT(*) FROM del) AS deleted, (SELECT COUNT(*) FROM cur) AS found",
        [':id' => $id, ':expected' => $expected]
    );

    if (!$row || intval($row['found']) === 0) {
        resultInfo(false, 'NOT_FOUND', 'Planungsblock nicht gefunden');
        return;
    }
    if (intval($row['deleted']) === 0) {
        resultInfo(false, 'BLOCK_CHANGED', 'Der Planungsblock wurde inzwischen von jemand anderem geändert');
        return;
    }
    resultInfo(true, 'DELETED', ['id' => $id]);
}

/**
 * Sucht offene Aufträge für den Dialog „Einplanen" — auch solche, die nicht in
 * der offenen Planungsliste stehen (noch ohne Arbeitsanweisung, schon ganz
 * eingeplant oder in einem ausgeblendeten Status). Gesucht wird in
 * Auftragsnummer, Kundenname und Kennzeichen (Kennzeichen auch ohne
 * Bindestrich und Leerzeichen). Die Zeilen sind aufgebaut wie orders in
 * getWorkshopPlan.
 *
 * @param string $data['q'] Suchtext (mindestens 2 Zeichen)
 * @testdata {"q": "2539"}
 */
function searchWorkshopPlanOrders($data) {
    $db = DbhCompany::begin();
    if (!_plannerGuard($db, 'read')) return;

    $q = trim((string)($data['q'] ?? ''));
    if (mb_strlen($q) < 2) {
        resultInfo(true, 'OK', ['orders' => []]);
        return;
    }

    $row = $db->getOne(
        "WITH p AS (
            SELECT '%' || :q::text || '%' AS q,
                   '%' || NULLIF(regexp_replace(upper(:plate::text), '[^A-Z0-9]', '', 'g'), '') || '%' AS plate,
                   (SELECT NULLIF(regexp_replace(COALESCE(value, ''), '[^0-9]', '', 'g'), '')::int
                      FROM defaults_oserp WHERE key = 'lxcars_planner_category') AS cat
        ),
        hit AS (
            SELECT o.id AS oe_id, o.ordnumber, o.transdate, o.customer_id, cu.name AS customer_name,
                   COALESCE(NULLIF(ext.kennzeichen, ''), car.c_ln) AS kennzeichen, car.c_id,
                   NULLIF(TRIM(CONCAT_WS(' ', kba.hersteller, kba.d2)), '') AS vehicle,
                   ext.status, ext.bringetermin, ext.fertigstellung
              FROM oe o
              CROSS JOIN p
              LEFT JOIN customer cu     ON cu.id = o.customer_id
              LEFT JOIN oe_ext ext      ON ext.oe_id = o.id
              LEFT JOIN cars_lxcars car ON car.c_id = ext.c_id
              LEFT JOIN kba_lxcars kba  ON kba.id = car.kba_id
             WHERE o.closed IS NOT TRUE
               AND o.customer_id IS NOT NULL
               AND o.record_type NOT IN ('sales_quotation', 'request_quotation')
               AND (o.ordnumber ILIKE p.q OR cu.name ILIKE p.q
                    OR regexp_replace(upper(COALESCE(NULLIF(ext.kennzeichen, ''), car.c_ln, '')), '[^A-Z0-9]', '', 'g') LIKE p.plate)
             ORDER BY o.transdate DESC, o.id DESC
             LIMIT 30
        )
        SELECT COALESCE(json_agg(json_build_object(
                   'oe_id', h.oe_id, 'ordnumber', h.ordnumber, 'transdate', h.transdate,
                   'customer_id', h.customer_id, 'customer_name', h.customer_name,
                   'kennzeichen', h.kennzeichen, 'c_id', h.c_id, 'vehicle', h.vehicle,
                   'status', h.status, 'description', ins.description,
                   'bringetermin', h.bringetermin, 'fertigstellung', h.fertigstellung,
                   'planned_minutes', COALESCE(ins.planned, 0), 'actual_minutes', COALESCE(ins.actual, 0),
                   'scheduled_minutes', COALESCE(sch.minutes, 0), 'block_count', COALESCE(sch.n, 0),
                   'mechanic_id', ins.mechanic_id,
                   'instructions_total', COALESCE(ins.total, 0), 'instructions_done', COALESCE(ins.done, 0)
               ) ORDER BY h.transdate DESC, h.oe_id DESC), '[]'::json) AS result
          FROM hit h
          LEFT JOIN LATERAL (
              SELECT COALESCE(SUM(i.planned_minutes), 0)::int AS planned,
                     COALESCE(SUM(i.actual_minutes), 0)::int  AS actual,
                     COUNT(*)::int                             AS total,
                     (COUNT(*) FILTER (WHERE i.done))::int     AS done,
                     (ARRAY_AGG(i.description ORDER BY i.sort_order, i.id))[1] AS description,
                     MODE() WITHIN GROUP (ORDER BY i.employee_id)
                         FILTER (WHERE i.employee_id IS NOT NULL AND i.done IS NOT TRUE) AS mechanic_id
                FROM oe_instructions_lxcars i
               WHERE i.oe_id = h.oe_id
          ) ins ON TRUE
          LEFT JOIN LATERAL (
              SELECT COUNT(*)::int AS n,
                     SUM(COALESCE(
                         CASE WHEN ce.duration ~ '^[0-9]{1,3}:[0-9]{2}$'
                              THEN split_part(ce.duration, ':', 1)::int * 60 + split_part(ce.duration, ':', 2)::int END,
                         (EXTRACT(EPOCH FROM (COALESCE(ce.dtend, ce.dtstart + interval '1 hour') - ce.dtstart)) / 60)::int
                     ))::int AS minutes
                FROM calendar_events ce
                JOIN p ON ce.category_id = p.cat
               WHERE ce.order_id = h.oe_id
          ) sch ON TRUE",
        [':q' => addcslashes($q, '%_\\'), ':plate' => $q]
    );

    resultInfo(true, 'OK', ['orders' => $row ? (json_decode($row['result'], true) ?: []) : []]);
}

/**
 * Merkt einen Auftrag vor, ohne ihn zu terminieren: Mechaniker und Planzeit
 * stehen fest, der Ausführungstag noch nicht. Der Auftrag bleibt (oder kommt)
 * in die offene Planungsliste und wird später in den Kalender gezogen.
 *
 * Gespeichert wird an den offenen Arbeitsanweisungen des Auftrags — dort, wo
 * auch der Auftrag selbst Mechaniker und Vorgabezeit führt:
 *
 *  - Mechaniker: employee_id aller offenen, noch nicht begonnenen Anweisungen
 *    (begonnene behalten den, der daran arbeitet). mechanic_id 0 = Zuordnung
 *    nicht ändern.
 *  - Planzeit (minutes) = die noch einzuplanende Zeit des Auftrags. Die
 *    Vorgabezeiten der offenen Anweisungen werden im bisherigen Verhältnis so
 *    angepasst, dass genau diese Zeit offen bleibt (bereits eingeplante Blöcke
 *    und erledigte Anweisungen eingerechnet). minutes 0 = Zeiten nicht ändern.
 *  - Hat der Auftrag keine offene Anweisung, entsteht eine mit dem Text
 *    description — sonst könnte er nicht in der offenen Liste stehen.
 *
 * Die Vormerkung steht in der Planungshistorie des Auftrags.
 *
 * @param int    $data['oe_id']       Auftrag
 * @param int    $data['mechanic_id'] Mechaniker (employee.id), 0 = nicht ändern
 * @param int    $data['minutes']     Noch einzuplanende Zeit in Minuten, 0 = nicht ändern
 * @param string $data['description'] Text der neuen Arbeitsanweisung, falls der Auftrag keine offene hat
 * @testdata {"oe_id": 1, "mechanic_id": 1085, "minutes": 180, "description": "Inspektion"}
 */
function saveWorkshopPlanReservation($data) {
    $db = DbhCompany::begin();
    if (!_plannerGuard($db, 'write')) return;

    $oeId     = intval($data['oe_id'] ?? 0);
    $mechanic = intval($data['mechanic_id'] ?? 0);
    $minutes  = intval($data['minutes'] ?? 0);
    $text     = mb_substr(trim((string)($data['description'] ?? '')), 0, 500);

    if ($oeId <= 0 || ($mechanic <= 0 && $minutes <= 0) || $minutes < 0 || $minutes > 6000) {
        resultInfo(false, 'VALIDATION_ERROR', 'Auftrag sowie Mechaniker oder Planzeit erforderlich');
        return;
    }

    $history = _plannerOptionalTables($db)['history']
        ? ", hist AS (
            INSERT INTO record_history_oserp
                   (record_table, record_id, table_name, row_id, row_label, action, changes, employee_id, source)
            SELECT 'lxcars_planner', o.id, 'oe_instructions_lxcars', NULL, o.ordnumber, 'UPDATE',
                   jsonb_strip_nulls(jsonb_build_object(
                       'reserved', jsonb_build_object('old', NULL, 'new', TRUE),
                       'mechanic_id', CASE WHEN p.mechanic IS NOT NULL
                                           THEN jsonb_build_object('old', cur.mechanic_id, 'new', p.mechanic) END,
                       'planned', CASE WHEN p.minutes IS NOT NULL
                                       THEN jsonb_build_object(
                                                'old', GREATEST(0, cur.done_planned + cur.open_planned - (SELECT minutes FROM sch)),
                                                'new', p.minutes) END
                   )),
                   NULLIF(current_setting('oserp.employee_id', true), '')::int,
                   NULLIF(current_setting('oserp.source', true), '')
              FROM o
              CROSS JOIN p
              CROSS JOIN cur
             WHERE EXISTS (SELECT 1 FROM upd) OR EXISTS (SELECT 1 FROM neu)
        )"
        : "";

    $row = $db->getOne(
        "WITH p AS (
            SELECT :oe_id::int                  AS oe_id,
                   NULLIF(:mechanic::int, 0)    AS mechanic,
                   NULLIF(:minutes::int, 0)     AS minutes,
                   NULLIF(:text::text, '')      AS text,
                   (SELECT NULLIF(regexp_replace(COALESCE(value, ''), '[^0-9]', '', 'g'), '')::int
                      FROM defaults_oserp WHERE key = 'lxcars_planner_category') AS cat
        ),
        o AS (
            SELECT oe.id, oe.ordnumber
              FROM oe
              JOIN p ON oe.id = p.oe_id
             WHERE oe.closed IS NOT TRUE
               AND oe.customer_id IS NOT NULL
               AND oe.record_type NOT IN ('sales_quotation', 'request_quotation')
        ),
        -- bereits eingeplant (Blöcke) und bereits erledigt (Vorgabezeit erledigter Anweisungen)
        sch AS (
            SELECT COUNT(*)::int AS n,
                   COALESCE(SUM(COALESCE(
                       CASE WHEN ce.duration ~ '^[0-9]{1,3}:[0-9]{2}$'
                            THEN split_part(ce.duration, ':', 1)::int * 60 + split_part(ce.duration, ':', 2)::int END,
                       (EXTRACT(EPOCH FROM (COALESCE(ce.dtend, ce.dtstart + interval '1 hour') - ce.dtstart)) / 60)::int
                   )), 0)::int AS minutes
              FROM calendar_events ce
              JOIN p ON ce.category_id = p.cat AND ce.order_id = p.oe_id
        ),
        open_i AS (
            SELECT i.id, COALESCE(i.planned_minutes, 0) AS pm, i.employee_id,
                   (COALESCE(i.actual_minutes, 0) = 0 AND i.timer_started_at IS NULL) AS untouched,
                   ROW_NUMBER() OVER (ORDER BY i.sort_order, i.id) AS rn,
                   SUM(COALESCE(i.planned_minutes, 0)) OVER () AS total
              FROM oe_instructions_lxcars i
              JOIN o ON i.oe_id = o.id
             WHERE i.done IS NOT TRUE
        ),
        cur AS (
            SELECT (SELECT COALESCE(SUM(i.planned_minutes), 0)::int FROM oe_instructions_lxcars i JOIN o ON i.oe_id = o.id WHERE i.done) AS done_planned,
                   (SELECT COALESCE(SUM(pm), 0)::int FROM open_i) AS open_planned,
                   (SELECT MODE() WITHIN GROUP (ORDER BY employee_id) FILTER (WHERE employee_id IS NOT NULL) FROM open_i) AS mechanic_id
        ),
        -- Zielsumme der offenen Anweisungen: gewünschte Restzeit + schon Eingeplantes − schon Erledigtes
        goal AS (
            SELECT CASE WHEN p.minutes IS NULL THEN NULL
                        ELSE GREATEST(0, p.minutes + (SELECT minutes FROM sch) - cur.done_planned) END AS open_total
              FROM p CROSS JOIN cur
        ),
        part AS (
            SELECT oi.id, oi.rn,
                   CASE WHEN goal.open_total IS NULL THEN oi.pm
                        WHEN oi.total > 0 THEN FLOOR(oi.pm::numeric * goal.open_total / oi.total)::int
                        ELSE 0 END AS pm
              FROM open_i oi CROSS JOIN goal
        ),
        fin AS (
            SELECT part.id,
                   part.pm + CASE WHEN part.rn = 1 AND goal.open_total IS NOT NULL
                                  THEN goal.open_total - (SELECT SUM(pm) FROM part) ELSE 0 END AS pm
              FROM part CROSS JOIN goal
        ),
        upd AS (
            UPDATE oe_instructions_lxcars i
               SET planned_minutes = fin.pm,
                   employee_id = CASE WHEN p.mechanic IS NOT NULL AND oi.untouched THEN p.mechanic ELSE i.employee_id END
              FROM fin
              JOIN open_i oi ON oi.id = fin.id
              CROSS JOIN p
             WHERE i.id = fin.id
            RETURNING i.id
        ),
        neu AS (
            INSERT INTO oe_instructions_lxcars (oe_id, description, done, sort_order, planned_minutes, employee_id)
            SELECT o.id, p.text, FALSE,
                   COALESCE((SELECT MAX(i.sort_order) FROM oe_instructions_lxcars i WHERE i.oe_id = o.id), 0) + 1,
                   COALESCE(goal.open_total, 0), p.mechanic
              FROM o
              CROSS JOIN p
              CROSS JOIN goal
             WHERE p.text IS NOT NULL
               AND NOT EXISTS (SELECT 1 FROM open_i)
            RETURNING id
        )
        {$history}
        SELECT json_build_object(
            'found', EXISTS (SELECT 1 FROM o),
            'needs_description', EXISTS (SELECT 1 FROM o) AND NOT EXISTS (SELECT 1 FROM open_i) AND (SELECT text IS NULL FROM p),
            'updated', (SELECT COUNT(*) FROM upd),
            'created', (SELECT COUNT(*) FROM neu)
        ) AS result",
        [':oe_id' => $oeId, ':mechanic' => $mechanic, ':minutes' => $minutes, ':text' => $text]
    );

    $result = $row ? json_decode($row['result'], true) : null;
    if (!$result || empty($result['found'])) {
        resultInfo(false, 'NOT_FOUND', 'Offener Auftrag nicht gefunden');
        return;
    }
    if (!empty($result['needs_description'])) {
        resultInfo(false, 'DESCRIPTION_REQUIRED', 'Der Auftrag hat keine offene Arbeitsanweisung — bitte die Arbeit benennen');
        return;
    }
    resultInfo(true, 'SAVED', ['result' => $result]);
}

/**
 * Änderungshistorie der Planung eines Auftrags (einplanen, verschieben,
 * Mechaniker wechseln, Dauer ändern, ausplanen) — neueste zuerst.
 *
 * @param int $data['oe_id'] Auftrag
 * @testdata {"oe_id": 1}
 */
function getWorkshopPlanHistory($data) {
    $db = DbhCompany::begin();
    if (!_plannerGuard($db, 'read')) return;

    $oeId = intval($data['oe_id'] ?? 0);
    $available = _plannerOptionalTables($db)['history'];
    if ($oeId <= 0 || !$available) {
        // available = false: die Firmen-DB hat (noch) kein Änderungsprotokoll
        resultInfo(true, 'OK', ['history' => [], 'available' => $available]);
        return;
    }

    $rows = $db->getAll(
        "SELECT h.id, h.itime, h.row_id AS block_id, h.action, h.changes,
                h.employee_id AS actor_id, e.name AS actor_name
           FROM record_history_oserp h
           LEFT JOIN employee e ON e.id = h.employee_id
          WHERE h.record_table = 'lxcars_planner' AND h.record_id = :oe_id
          ORDER BY h.itime DESC, h.id DESC
          LIMIT 200",
        [':oe_id' => $oeId]
    );
    foreach ($rows as &$r) {
        $r['changes'] = json_decode($r['changes'] ?? '{}', true);
    }
    unset($r);
    resultInfo(true, 'OK', ['history' => $rows ?: [], 'available' => true]);
}

/**
 * Änderungsprotokoll eines Mechanikers für Abwesenheiten oder Arbeitszeitmodell
 * — neueste zuerst. Protokolliert wird, was im Planer eingetragen wird; Urlaub
 * (Personalmodul), Termine aus dem normalen Kalender und die Farbe stehen
 * nicht darin.
 *
 * @param string $data['kind']        'absence' (Abwesenheiten) oder 'schedule' (Arbeitszeitmodell)
 * @param int    $data['mechanic_id'] Mechaniker (employee.id)
 * @param int    $data['id']          nur bei 'absence': Termin-ID, dann nur die Änderungen dieser Abwesenheit
 * @testdata {"kind": "absence", "mechanic_id": 1085, "id": 0}
 */
function getWorkshopPlanChanges($data) {
    $db = DbhCompany::begin();
    // wie die Dialoge, in denen das Protokoll steht: nur mit dem Recht „darf planen"
    if (!_plannerGuard($db, 'write')) return;

    $kind     = ($data['kind'] ?? '') === 'schedule' ? 'schedule' : 'absence';
    $mechanic = intval($data['mechanic_id'] ?? 0);
    $id       = $kind === 'absence' ? intval($data['id'] ?? 0) : 0;
    $available = _plannerOptionalTables($db)['history'];
    if (($mechanic <= 0 && $id <= 0) || !$available) {
        resultInfo(true, 'OK', ['history' => [], 'available' => $available]);
        return;
    }

    $rows = $db->getAll(
        "SELECT h.id, h.itime, h.row_id, h.row_label, h.action, h.changes,
                h.record_id AS mechanic_id, h.employee_id AS actor_id, e.name AS actor_name
           FROM record_history_oserp h
           LEFT JOIN employee e ON e.id = h.employee_id
          WHERE h.record_table = :record_table
            AND CASE WHEN :id::int > 0 THEN h.row_id = :id2::int
                     -- auch Abwesenheiten, die von diesem Mechaniker auf einen anderen umgetragen wurden
                     ELSE h.record_id = :mechanic::int OR h.changes->'mechanic_id'->>'old' = :mechanic_text::text END
          ORDER BY h.itime DESC, h.id DESC
          LIMIT 100",
        [
            ':record_table' => 'lxcars_planner_' . $kind,
            ':id' => $id, ':id2' => $id, ':mechanic' => $mechanic, ':mechanic_text' => (string)$mechanic,
        ]
    );
    foreach ($rows as &$r) {
        $r['changes'] = json_decode($r['changes'] ?? '{}', true);
    }
    unset($r);
    resultInfo(true, 'OK', ['history' => $rows ?: [], 'available' => true]);
}

/**
 * Speichert das Arbeitszeitmodell eines Mechanikers (Beginn, Ende und Pausen
 * je Wochentag). Die Nettostunden je Wochentag gehen zugleich nach
 * hr_work_hours, damit Urlaubsvorschlag und Leistungsauswertung dieselben
 * Sollstunden verwenden.
 *
 * schedule.days hat sieben Einträge Mo–So: null = Firmenstandard,
 * {"off": true} = kein Arbeitstag, {"start": "07:00", "end": "16:00", "breaks": "12:00-12:30"}.
 * Ist schedule leer (null), gilt wieder überall der Firmenstandard.
 * Ändert sich das Modell, steht das im Änderungsprotokoll des Mechanikers
 * (getWorkshopPlanChanges, kind 'schedule'); die Farbe wird nicht protokolliert.
 *
 * @param int    $data['mechanic_id'] Mitarbeiter-ID
 * @param array  $data['schedule']    Arbeitszeitmodell oder null
 * @param array  $data['hours']       Sieben Nettostunden Mo–So (null = Firmenstandard, 0 = frei)
 * @param string $data['color']       Farbe des Mechanikers im Planer (#RRGGBB); leer = automatisch.
 *                                    Fehlt der Schlüssel, bleibt die Farbe unverändert.
 * @testdata {"mechanic_id": 1085, "schedule": {"days": [{"start": "07:00", "end": "16:00", "breaks": "12:00-12:30"}, null, null, null, {"start": "07:00", "end": "13:00", "breaks": ""}, {"off": true}, {"off": true}]}, "hours": [8.5, null, null, null, 6, 0, 0], "color": "#1E88E5"}
 */
function saveMechanicSchedule($data) {
    $db = DbhCompany::begin();
    if (!_plannerGuard($db, 'write')) return;

    $mechanic = intval($data['mechanic_id'] ?? 0);
    $schedule = $data['schedule'] ?? null;
    $hours    = array_values((array)($data['hours'] ?? []));
    if ($mechanic <= 0 || count($hours) !== 7) {
        resultInfo(false, 'VALIDATION_ERROR', 'Mitarbeiter und sieben Wochentagswerte erforderlich');
        return;
    }

    // Farbe: nur anfassen, wenn sie mitgeschickt wird
    $colorSet = array_key_exists('color', $data);
    $color    = $colorSet ? trim((string)($data['color'] ?? '')) : '';
    if ($color !== '' && !preg_match('/^#[0-9A-Fa-f]{6}$/', $color)) {
        resultInfo(false, 'VALIDATION_ERROR', 'Farbe muss als #RRGGBB angegeben werden');
        return;
    }
    $color = $color === '' ? null : strtoupper($color);

    $json = null;
    if ($schedule !== null && !(is_array($schedule) && isset($schedule['days']) && is_array($schedule['days']) && count($schedule['days']) === 7)) {
        resultInfo(false, 'VALIDATION_ERROR', 'Das Arbeitszeitmodell braucht sieben Wochentage');
        return;
    }
    if (is_array($schedule) && isset($schedule['days']) && is_array($schedule['days']) && count($schedule['days']) === 7) {
        $days = [];
        $any = false;
        foreach (array_values($schedule['days']) as $day) {
            if (!is_array($day)) { $days[] = null; continue; }
            $any = true;
            if (!empty($day['off'])) { $days[] = ['off' => true]; continue; }
            $start = (string)($day['start'] ?? '');
            $end   = (string)($day['end'] ?? '');
            if (!preg_match('/^\d{2}:\d{2}$/', $start) || !preg_match('/^\d{2}:\d{2}$/', $end) || $end <= $start) {
                resultInfo(false, 'VALIDATION_ERROR', 'Arbeitsbeginn und -ende müssen gültige Uhrzeiten sein');
                return;
            }
            $days[] = ['start' => $start, 'end' => $end, 'breaks' => mb_substr(trim((string)($day['breaks'] ?? '')), 0, 200)];
        }
        if ($any) $json = json_encode(['days' => $days], JSON_UNESCAPED_UNICODE);
    }

    $params = [':mechanic' => $mechanic, ':schedule' => $json, ':color_set' => $colorSet ? '1' : '0', ':color' => $color];
    foreach (['mon', 'tue', 'wed', 'thu', 'fri', 'sat', 'sun'] as $i => $day) {
        $v = $hours[$i];
        if ($v === null || $v === '') {
            $params[':' . $day] = null;
            continue;
        }
        if (!is_numeric($v) || $v < 0 || $v > 24) {
            resultInfo(false, 'VALIDATION_ERROR', 'Stunden müssen zwischen 0 und 24 liegen');
            return;
        }
        $params[':' . $day] = (string)round(floatval($v), 2);
    }

    $opt = _plannerOptionalTables($db);
    // Protokoll nur bei geänderter Arbeitszeit; alt und neu als Text des Modells
    $history = $opt['history']
        ? ", hist AS (
            INSERT INTO record_history_oserp
                   (record_table, record_id, table_name, row_id, row_label, action, changes, employee_id, source)
            SELECT 'lxcars_planner_schedule', p.mechanic, 'employee_config_oserp', NULL, NULL, 'UPDATE',
                   jsonb_build_object('schedule', jsonb_build_object('old', (SELECT value FROM old), 'new', p.schedule)),
                   NULLIF(current_setting('oserp.employee_id', true), '')::int,
                   NULLIF(current_setting('oserp.source', true), '')
              FROM p
             WHERE (SELECT value FROM old) IS DISTINCT FROM p.schedule
            RETURNING id
        )"
        : "";
    $workHours = $opt['work_hours']
        ? ", wh AS (
            INSERT INTO hr_work_hours
                   (employee_id, hours_mon, hours_tue, hours_wed, hours_thu, hours_fri, hours_sat, hours_sun)
            SELECT p.mechanic, p.mon, p.tue, p.wed, p.thu, p.fri, p.sat, p.sun FROM p
            ON CONFLICT (employee_id) DO UPDATE SET
                hours_mon = EXCLUDED.hours_mon, hours_tue = EXCLUDED.hours_tue,
                hours_wed = EXCLUDED.hours_wed, hours_thu = EXCLUDED.hours_thu,
                hours_fri = EXCLUDED.hours_fri, hours_sat = EXCLUDED.hours_sat,
                hours_sun = EXCLUDED.hours_sun, mtime = NOW()
            RETURNING id
        )"
        : "";

    $db->getOne(
        "WITH p AS (
            SELECT :mechanic::int AS mechanic, :schedule::text AS schedule,
                   :mon::numeric AS mon, :tue::numeric AS tue, :wed::numeric AS wed, :thu::numeric AS thu,
                   :fri::numeric AS fri, :sat::numeric AS sat, :sun::numeric AS sun,
                   :color_set::boolean AS color_set, :color::text AS color
        ),
        old AS (
            SELECT NULLIF(c.value, '') AS value
              FROM employee_config_oserp c
              JOIN p ON c.employee_id = p.mechanic
             WHERE c.key = 'lxcars_work_schedule'
        ),
        cfg AS (
            INSERT INTO employee_config_oserp (employee_id, key, value)
            SELECT p.mechanic, 'lxcars_work_schedule', p.schedule FROM p WHERE p.schedule IS NOT NULL
            ON CONFLICT (employee_id, key) DO UPDATE SET value = EXCLUDED.value, mtime = now()
            RETURNING id
        ),
        del AS (
            DELETE FROM employee_config_oserp c
             USING p
             WHERE p.schedule IS NULL AND c.employee_id = p.mechanic AND c.key = 'lxcars_work_schedule'
            RETURNING c.id
        ),
        col AS (
            INSERT INTO employee_config_oserp (employee_id, key, value)
            SELECT p.mechanic, 'lxcars_planner_color', p.color FROM p WHERE p.color_set AND p.color IS NOT NULL
            ON CONFLICT (employee_id, key) DO UPDATE SET value = EXCLUDED.value, mtime = now()
            RETURNING id
        ),
        coldel AS (
            DELETE FROM employee_config_oserp c
             USING p
             WHERE p.color_set AND p.color IS NULL AND c.employee_id = p.mechanic AND c.key = 'lxcars_planner_color'
            RETURNING c.id
        )
        {$workHours}
        {$history}
        SELECT (SELECT COUNT(*) FROM cfg) + (SELECT COUNT(*) FROM del) AS changed,
               -- alle offenen Planer rechnen sofort mit der neuen Arbeitszeit (wie eine Kalenderänderung)
               pg_notify('calendar_change', json_build_object(
                   'action', 'UPDATE', 'id', 0, 'uid', (SELECT mechanic FROM p), 'visibility', -1)::text)",
        $params
    );

    $result = ['mechanic_id' => $mechanic, 'schedule' => $json ? json_decode($json, true) : null];
    if ($colorSet) $result['color'] = $color;
    resultInfo(true, 'SAVED', $result);
}

/**
 * Trägt eine Abwesenheit eines Mechanikers ein oder ändert sie (Krankheit,
 * Schulung, Berufsschule …). Gespeichert wird ein Kalendertermin des
 * Mechanikers in einer Abwesenheits-Kategorie; er erscheint damit auch im
 * normalen Kalender. Eine neue Art (category_label) legt die Kategorie an und
 * markiert sie als Abwesenheit.
 *
 * Urlaub läuft über Personal → Urlaub (Antrag und Genehmigung) und erscheint
 * von dort automatisch im Planer.
 *
 * Eintragen und Ändern stehen im Änderungsprotokoll des Mechanikers
 * (getWorkshopPlanChanges, kind 'absence').
 *
 * @param int    $data['id']             Termin-ID (leer = neu)
 * @param int    $data['mechanic_id']    Mechaniker (employee.id)
 * @param int    $data['category_id']    Abwesenheits-Kategorie (event_category.id)
 * @param string $data['category_label'] Neue Art, wenn keine Kategorie gewählt ist
 * @param string $data['dtstart']        Beginn „YYYY-MM-DD HH:MM" (ganztägig: 00:00)
 * @param string $data['dtend']          Ende „YYYY-MM-DD HH:MM" (ganztägig: Folgetag 00:00, exklusiv);
 *                                       gespeichert wird ganztägig wie im Kalender der letzte Tag
 * @param bool   $data['all_day']        Ganztägig
 * @param string $data['note']           Bemerkung (optional)
 * @testdata {"mechanic_id": 1085, "category_label": "Krankheit", "dtstart": "2026-12-09 00:00", "dtend": "2026-12-11 00:00", "all_day": true, "note": ""}
 */
function saveWorkshopAbsence($data) {
    $db = DbhCompany::begin();
    if (!_plannerGuard($db, 'write')) return;

    $id       = intval($data['id'] ?? 0);
    $mechanic = intval($data['mechanic_id'] ?? 0);
    $category = intval($data['category_id'] ?? 0);
    $label    = trim((string)($data['category_label'] ?? ''));
    $start    = $data['dtstart'] ?? '';
    $end      = $data['dtend'] ?? '';
    $allDay   = in_array($data['all_day'] ?? false, [true, 1, '1', 'true'], true);
    $note     = trim((string)($data['note'] ?? ''));

    if ($mechanic <= 0 || ($category <= 0 && $label === '') || !_plannerIsTimestamp($start) || !_plannerIsTimestamp($end)
        || strtotime($end) <= strtotime($start)
        || ($allDay && substr($end, 0, 10) <= substr($start, 0, 10))) {
        resultInfo(false, 'VALIDATION_ERROR', 'Mechaniker, Art und Zeitraum erforderlich');
        return;
    }

    $pair = function ($old, $new) {
        return "CASE WHEN {$old} IS DISTINCT FROM {$new} THEN jsonb_build_object('old', {$old}, 'new', {$new}) END";
    };
    $history = _plannerOptionalTables($db)['history']
        ? ", hist AS (
            INSERT INTO record_history_oserp
                   (record_table, record_id, table_name, row_id, row_label, action, changes, employee_id, source)
            SELECT 'lxcars_planner_absence', s.uid, 'calendar_events', s.id, s.title,
                   CASE WHEN old.id IS NULL THEN 'INSERT' ELSE 'UPDATE' END,
                   -- is_all_day: wie dtstart/dtend zu lesen sind (ganztägig = erster und letzter Tag)
                   jsonb_strip_nulls(jsonb_build_object(
                       'is_all_day', COALESCE(s.\"allDay\", FALSE),
                       'dtstart', " . $pair('old.dtstart', 's.dtstart') . ",
                       'dtend', " . $pair('old.dtend', 's.dtend') . ",
                       'all_day', " . $pair('old."allDay"', 's."allDay"') . ",
                       'mechanic_id', " . $pair('old.uid', 's.uid') . ",
                       'kind', " . $pair('old.kind', 'cat.label') . ",
                       'note', " . $pair('old.description', 's.description') . "
                   )),
                   NULLIF(current_setting('oserp.employee_id', true), '')::int,
                   NULLIF(current_setting('oserp.source', true), '')
              FROM saved s
              JOIN cat ON TRUE
              LEFT JOIN old ON TRUE
             WHERE old.id IS NULL
                OR (old.dtstart, old.dtend, old.\"allDay\", old.uid, old.category_id, old.description)
                   IS DISTINCT FROM (s.dtstart, s.dtend, s.\"allDay\", s.uid, s.category_id, s.description)
        )"
        : "";

    $row = $db->getOne(
        "WITH p AS (
            SELECT NULLIF(:id::int, 0)       AS id,
                   :mechanic::int            AS mechanic,
                   NULLIF(:category::int, 0) AS category,
                   NULLIF(:label::text, '')  AS label,
                   :s::timestamp             AS s,
                   CASE WHEN :all_day::boolean THEN ((:e::timestamp)::date - 1)::timestamp
                        ELSE :e2::timestamp END AS e,
                   :all_day2::boolean        AS all_day,
                   NULLIF(:note::text, '')   AS note,
                   COALESCE((SELECT regexp_replace(COALESCE(value, ''), '[^0-9,]', '', 'g')
                      FROM defaults_oserp WHERE key = 'lxcars_planner_absence_categories'), '') AS list
        ),
        new_cat AS (
            INSERT INTO event_category (label, color, cat_order)
            SELECT p.label, '#E53935', COALESCE((SELECT MAX(cat_order) FROM event_category), 0) + 1
              FROM p
             WHERE p.category IS NULL AND p.label IS NOT NULL
            RETURNING id, label
        ),
        cat AS (
            SELECT id, label FROM new_cat
            UNION ALL
            SELECT ec.id, ec.label FROM event_category ec JOIN p ON ec.id = p.category
        ),
        flag AS (
            INSERT INTO defaults_oserp (key, value)
            SELECT 'lxcars_planner_absence_categories', CONCAT_WS(',', NULLIF(p.list, ''), cat.id::text)
              FROM cat
              CROSS JOIN p
             WHERE NOT (cat.id::text = ANY(string_to_array(p.list, ',')))
            ON CONFLICT (key) DO UPDATE SET value = EXCLUDED.value, mtime = now()
            RETURNING value
        ),
        who AS (
            SELECT e.id, COALESCE(NULLIF(e.name, ''), e.login) AS name
              FROM employee e JOIN p ON e.id = p.mechanic
        ),
        old AS (
            SELECT ce.id, ce.dtstart, ce.dtend, ce.\"allDay\", ce.uid, ce.category_id, ce.description,
                   (SELECT ec.label FROM event_category ec WHERE ec.id = ce.category_id) AS kind
              FROM calendar_events ce
              JOIN p ON ce.id = p.id
        ),
        ins AS (
            INSERT INTO calendar_events (title, description, dtstart, dtend, \"allDay\", prio, visibility, uid, category_id)
            SELECT cat.label || ' ' || who.name, p.note, p.s, p.e, p.all_day, 1, -1, who.id, cat.id
              FROM p
              JOIN cat ON TRUE
              JOIN who ON TRUE
             WHERE p.id IS NULL
            RETURNING id, title, description, dtstart, dtend, \"allDay\", uid, category_id
        ),
        upd AS (
            UPDATE calendar_events ce
               SET title = cat.label || ' ' || who.name, description = p.note,
                   dtstart = p.s, dtend = p.e, \"allDay\" = p.all_day,
                   uid = who.id, category_id = cat.id, mtime = now()
              FROM p
              JOIN cat ON TRUE
              JOIN who ON TRUE
             WHERE ce.id = p.id
               AND ce.order_id IS NULL
               AND ce.freq IS NULL
               AND ce.category_id::text = ANY(string_to_array(p.list, ','))
            RETURNING ce.id, ce.title, ce.description, ce.dtstart, ce.dtend, ce.\"allDay\", ce.uid, ce.category_id
        ),
        saved AS (
            SELECT * FROM ins UNION ALL SELECT * FROM upd
        )
        {$history}
        SELECT json_build_object(
            'id', (SELECT id FROM saved),
            'category_id', (SELECT id FROM cat),
            'absence_categories', COALESCE((SELECT value FROM flag), (SELECT list FROM p))
        ) AS result",
        [
            ':id' => $id, ':mechanic' => $mechanic, ':category' => $category, ':label' => $label,
            ':s' => $start, ':e' => $end, ':e2' => $end, ':all_day' => $allDay, ':all_day2' => $allDay, ':note' => $note,
        ]
    );

    $result = $row ? json_decode($row['result'], true) : null;
    if (!$result || empty($result['id'])) {
        resultInfo(false, 'NOT_FOUND', 'Abwesenheit konnte nicht gespeichert werden');
        return;
    }
    resultInfo(true, 'SAVED', ['result' => $result]);
}

/**
 * Löscht eine im Planer eingetragene Abwesenheit. Urlaub aus dem
 * Personalmodul lässt sich hier nicht löschen (dort den Antrag ändern),
 * ebenso wenig ein Serientermin (der gehört in den Kalender). Das Löschen
 * steht im Änderungsprotokoll des Mechanikers.
 *
 * @param int $data['id'] Termin-ID
 * @testdata {"id": 1}
 */
function deleteWorkshopAbsence($data) {
    $db = DbhCompany::begin();
    if (!_plannerGuard($db, 'write')) return;

    $id = intval($data['id'] ?? 0);
    if ($id <= 0) {
        resultInfo(false, 'VALIDATION_ERROR', 'Termin-ID erforderlich');
        return;
    }

    $opt = _plannerOptionalTables($db);
    $vacationFilter = $opt['vacation']
        ? "AND NOT EXISTS (SELECT 1 FROM hr_vacation_request_periods hv WHERE hv.calendar_event_id = ce.id)"
        : "";
    $history = $opt['history']
        ? ", hist AS (
            INSERT INTO record_history_oserp
                   (record_table, record_id, table_name, row_id, row_label, action, changes, employee_id, source)
            SELECT 'lxcars_planner_absence', d.uid, 'calendar_events', d.id, d.title, 'DELETE',
                   jsonb_strip_nulls(jsonb_build_object(
                       'is_all_day', COALESCE(d.\"allDay\", FALSE),
                       'dtstart', jsonb_build_object('old', d.dtstart),
                       'dtend', jsonb_build_object('old', d.dtend),
                       'kind', jsonb_build_object('old', (SELECT ec.label FROM event_category ec WHERE ec.id = d.category_id)),
                       'note', CASE WHEN d.description IS NOT NULL THEN jsonb_build_object('old', d.description) END
                   )),
                   NULLIF(current_setting('oserp.employee_id', true), '')::int,
                   NULLIF(current_setting('oserp.source', true), '')
              FROM del d
             WHERE d.uid IS NOT NULL
        )"
        : "";

    $row = $db->getOne(
        "WITH del AS (
            DELETE FROM calendar_events ce
             WHERE ce.id = :id
               AND ce.order_id IS NULL
               AND ce.freq IS NULL
               AND ce.category_id::text = ANY(string_to_array(
                       COALESCE((SELECT regexp_replace(COALESCE(value, ''), '[^0-9,]', '', 'g')
                                   FROM defaults_oserp WHERE key = 'lxcars_planner_absence_categories'), ''), ','))
               {$vacationFilter}
            RETURNING ce.*
        )
        {$history}
        SELECT (SELECT COUNT(*) FROM del) AS deleted",
        [':id' => $id]
    );

    if (!$row || intval($row['deleted']) === 0) {
        resultInfo(false, 'NOT_FOUND', 'Abwesenheit nicht gefunden');
        return;
    }
    resultInfo(true, 'DELETED', ['id' => $id]);
}
