<?php
// backend/api/lxcars/performance.php
//
// Leistungsdaten der Mechaniker für Personal → Leistung.
//
// Grundlage sind die Arbeitsanweisungen (oe_instructions_lxcars) mit
// Vorgabezeit und Ist-Zeit sowie die automatisch protokollierten
// Ausführungszeiten (oe_instruction_times_lxcars, je Timer-Sitzung und Tag).
// Ist-Zeit zählt am Tag des ARBEITSBEGINNS, nicht der Fertigstellung; eine
// Anweisung gehört zum Zeitraum ihres ersten Arbeitsbeginns. Für Altdaten
// ohne Protokoll wird der Beginn aus Fertigstellung minus Nettominuten
// geschätzt (Arbeitstage rückwärts, Wochenende übersprungen).
// Alles wird in EINER Abfrage für alle Mechaniker gleichzeitig berechnet,
// damit die Oberfläche zwischen den Mechanikern ohne Nachladen wechselt.

/**
 * Prüft, ob der angemeldete Benutzer die Leistungsdaten sehen darf:
 * kivitendo-Recht „Produktivität" (productivity) ODER Mitglied der in der
 * Firmenkonfiguration hinterlegten Werkstattleitungs-Gruppe.
 *
 * @param object $db Firmen-Datenbank
 * @return bool
 */
function _performanceAllowed($db) {
    if (checkPermissions('productivity')) {
        return true;
    }
    $row = $db->getOne(
        "SELECT value FROM defaults_oserp WHERE key = 'lxcars_werkstattleitung_group'",
        []
    );
    $groupId = intval($row['value'] ?? 0);
    if (!$groupId) {
        return false;
    }
    $auth = DbhAuth::begin();
    $auth->fetchSessionData();
    $login = $auth->getLogin();
    foreach ($auth->fetchClientGroups() as $group) {
        if (intval($group['id']) === $groupId && in_array($login, $group['logins'], true)) {
            return true;
        }
    }
    return false;
}

/**
 * Leistungsdaten aller Mechaniker für einen Zeitraum samt Vorperiode.
 *
 * Die Mechaniker kommen aus dem Frontend (Mitglieder der Mechaniker-Gruppe,
 * aufgelöst über die Mitarbeiterliste im Store). Ist die Liste leer, zählt
 * jeder Mitarbeiter, der im Zeitraum Anweisungen erledigt hat.
 *
 * Regelarbeitszeit (Soll) je Mechaniker und Tag: hinterlegte Stunden des
 * Wochentags (hr_work_hours), sonst der Firmenstandard (Mo–Fr Nettominuten aus
 * Arbeitsbeginn/-ende/Pausen der LxCars-Konfiguration, Sa/So frei). Genehmigte
 * Urlaubstage zählen 0, Tage in der Zukunft zählen noch nicht mit.
 * Verfügbare Zeit je Mechaniker = Summe der Regelarbeitszeit im Zeitraum.
 *
 * days liefert je Mechaniker und Tag Regelarbeitszeit (soll), Vorgabezeit
 * (planned) und benötigte Zeit (actual), order_days dasselbe je Auftrag und
 * Arbeitstag samt Tätigkeiten — daraus baut die Oberfläche die Auswertung pro
 * Tag/Woche/Monat/Fahrzeug und die Auftragsliste.
 *
 * Plausibilität: Jede Anweisung im Zeitraum kommt mit Vergleichswert und
 * Auffälligkeit zurück (items.flag: timer | high | low), dazu alle Tage über
 * der Netto-Arbeitszeit (long_days) und die Kopfdaten der Aufträge (orders),
 * damit die Oberfläche direkt in die Aufträge verzweigen kann.
 *
 * Arbeitslohn-Umsatz = Netto-Dienstleistungspositionen (parts.part_type =
 * 'service') des Auftrags, anteilig nach dem Ist-Minuten-Anteil des
 * Mechanikers an allen erfassten Minuten dieses Auftrags.
 *
 * @param array  $data['employee_ids']  Mitarbeiter-IDs der Mechaniker (leer = alle aktiven)
 * @param string $data['date_from']     Zeitraum von (YYYY-MM-DD)
 * @param string $data['date_to']       Zeitraum bis (YYYY-MM-DD)
 * @param string $data['prev_from']     Vorperiode von
 * @param string $data['prev_to']       Vorperiode bis
 * @param string $data['bucket']        Raster der Zeitreihe: day | week | month
 * @param string $data['arbeitsbeginn'] Konfiguration Arbeitsbeginn (HH:MM)
 * @param string $data['arbeitsende']   Konfiguration Arbeitsende (HH:MM)
 * @param string $data['pausen']        Konfiguration Pausen ("09:00-09:30, 12:00-12:30")
 * @testdata {"employee_ids": [1085, 145647], "date_from": "2026-09-01", "date_to": "2026-09-30", "prev_from": "2026-08-01", "prev_to": "2026-08-31", "bucket": "week", "arbeitsbeginn": "08:00", "arbeitsende": "17:00", "pausen": "10:00-10:30, 13:00-13:30"}
 */
function getMechanicPerformance($data) {
    $db = DbhCompany::begin();

    if (!_performanceAllowed($db)) {
        resultInfo(false, 'NO_PERMISSION', 'Keine Berechtigung für die Leistungsdaten');
        return;
    }

    $dateFrom = $data['date_from'] ?? date('Y-m-01');
    $dateTo   = $data['date_to'] ?? date('Y-m-t');
    $prevFrom = $data['prev_from'] ?? $dateFrom;
    $prevTo   = $data['prev_to'] ?? $dateTo;
    foreach ([$dateFrom, $dateTo, $prevFrom, $prevTo] as $d) {
        if (!preg_match('/^\d{4}-\d{2}-\d{2}$/', $d)) {
            resultInfo(false, 'VALIDATION_ERROR', 'Ungültiges Datum');
            return;
        }
    }
    $bucket = in_array($data['bucket'] ?? '', ['day', 'week', 'month'], true) ? $data['bucket'] : 'week';

    $ids = array_values(array_filter(array_map('intval', (array)($data['employee_ids'] ?? [])), fn($v) => $v > 0));
    $idsLiteral = '{' . implode(',', $ids) . '}';

    $availPerDay = _availableMinutesPerDay(
        $data['arbeitsbeginn'] ?? '08:00',
        $data['arbeitsende'] ?? '17:00',
        $data['pausen'] ?? ''
    );

    // Regelarbeitszeit je Mitarbeiter; fehlt die Tabelle (Schema-Update noch
    // nicht gelaufen), gilt für alle der Firmenstandard
    $whCte = existingTables($db, ['hr_work_hours'])
        ? "SELECT employee_id,
                  ARRAY[hours_mon, hours_tue, hours_wed, hours_thu, hours_fri, hours_sat, hours_sun] AS h
           FROM hr_work_hours"
        : "SELECT NULL::int AS employee_id, NULL::numeric[] AS h WHERE false";

    $row = $db->getOne(
        "WITH p AS (
            SELECT :ids::int[]        AS ids,
                   :d_from::date      AS d_from,
                   :d_to::date        AS d_to,
                   :p_from::date      AS p_from,
                   :p_to::date        AS p_to,
                   :bucket::text      AS bucket,
                   :avail::int        AS avail_per_day
        ),
        -- Jede erfasste Arbeitszeit: protokollierte Sitzung (je Tag) oder, für
        -- Altdaten ohne Protokoll, eine Schätzung ab Fertigstellung rückwärts.
        -- is_first markiert den ersten Arbeitsbeginn einer Anweisung: dort
        -- zählen Vorgabezeit, Erledigung und Tätigkeitsvergleich genau einmal.
        work_raw AS MATERIALIZED (
            SELECT t.instruction_id AS id, t.id AS sid, t.employee_id, t.started_at, t.minutes
            FROM oe_instruction_times_lxcars t
            UNION ALL
            SELECT i.id, 0, i.employee_id,
                   CASE EXTRACT(isodow FROM est.ts)::int
                       WHEN 7 THEN est.ts - interval '2 days'
                       WHEN 6 THEN est.ts - interval '1 day'
                       ELSE est.ts
                   END,
                   i.actual_minutes
            FROM oe_instructions_lxcars i
            CROSS JOIN p
            CROSS JOIN LATERAL (
                SELECT i.done_at
                       - make_interval(days => i.actual_minutes / GREATEST(p.avail_per_day, 60))
                       - make_interval(mins => i.actual_minutes % GREATEST(p.avail_per_day, 60)) AS ts
            ) est
            WHERE i.done = true AND i.actual_minutes > 0 AND i.done_at IS NOT NULL
              AND NOT EXISTS (SELECT 1 FROM oe_instruction_times_lxcars t WHERE t.instruction_id = i.id)
        ),
        work AS MATERIALIZED (
            SELECT i.id, i.oe_id,
                   -- Die Zeit zählt für den, der sie erfasst hat (Timer-Sitzung) — auch wenn
                   -- im Auftrag ein anderer Mechaniker als „Erledigt von“ steht, etwa weil
                   -- einer ausbaut und ein anderer am nächsten Tag wieder einbaut
                   COALESCE(w.employee_id, i.employee_id) AS employee_id,
                   i.employee_id AS done_by_id,
                   i.description, i.planned_minutes, i.actual_minutes, i.done, i.done_at,
                   w.started_at, w.minutes,
                   ROW_NUMBER() OVER (PARTITION BY i.id ORDER BY w.started_at, w.sid) = 1 AS is_first
            FROM work_raw w
            JOIN oe_instructions_lxcars i ON i.id = w.id
            WHERE w.minutes > 0
        ),
        -- Sitzungen im Zeitraum und in der Vorperiode
        base AS MATERIALIZED (
            SELECT w.*, (w.started_at::date BETWEEN p.d_from AND p.d_to) AS in_cur
            FROM work w, p
            WHERE w.started_at::date BETWEEN LEAST(p.d_from, p.p_from) AND GREATEST(p.d_to, p.p_to)
              AND (w.started_at::date BETWEEN p.d_from AND p.d_to
                   OR w.started_at::date BETWEEN p.p_from AND p.p_to)
              AND (cardinality(p.ids) = 0 OR w.employee_id = ANY(p.ids))
        ),
        cur  AS MATERIALIZED (SELECT * FROM base WHERE in_cur),
        prev AS MATERIALIZED (SELECT * FROM base WHERE NOT in_cur),
        -- Eine Zeile je Anweisung, deren Arbeit im Zeitraum BEGANN (volle Ist-Zeit)
        cur_i AS MATERIALIZED (SELECT * FROM cur WHERE is_first),
        -- Mechaniker: konfigurierte Gruppe, sonst jeder mit Erledigungen
        mech AS MATERIALIZED (
            SELECT e.id, e.name, e.login
            FROM employee e, p
            WHERE e.deleted = false
              AND ((cardinality(p.ids) > 0 AND e.id = ANY(p.ids))
                   OR (cardinality(p.ids) = 0 AND EXISTS (SELECT 1 FROM cur WHERE cur.employee_id = e.id)))
        ),
        -- Hinterlegte Regelarbeitszeit: Stunden je Wochentag (Index 1 = Montag)
        wh AS MATERIALIZED (
            $whCte
        ),
        -- Regelarbeitszeit (Minuten) je Mechaniker und Tag, bis einschließlich heute
        soll_days AS MATERIALIZED (
            SELECT m.id AS employee_id, d::date AS day,
                   CASE WHEN EXISTS (
                            SELECT 1 FROM hr_vacation_requests v
                            JOIN hr_vacation_request_periods vp ON vp.request_id = v.id
                            WHERE v.employee_id = m.id AND v.status = 'approved'
                              AND d::date BETWEEN vp.date_from AND vp.date_to
                        ) THEN 0
                        ELSE COALESCE(
                            ROUND(wh.h[EXTRACT(isodow FROM d)::int] * 60)::int,
                            CASE WHEN EXTRACT(isodow FROM d) <= 5 THEN p.avail_per_day ELSE 0 END
                        )
                   END AS soll
            FROM p
            CROSS JOIN mech m
            CROSS JOIN generate_series(p.d_from, LEAST(p.d_to, CURRENT_DATE), '1 day') AS d
            LEFT JOIN wh ON wh.employee_id = m.id
        ),
        -- Arbeitstage Mo–Fr im Zeitraum
        workdays AS MATERIALIZED (
            SELECT COUNT(*) AS n
            FROM p, generate_series(p.d_from, p.d_to, '1 day') AS d
            WHERE EXTRACT(isodow FROM d) <= 5
        ),
        -- Genehmigte Urlaubstage (Mo–Fr) je Mechaniker im Zeitraum
        vacation AS MATERIALIZED (
            SELECT v.employee_id, COUNT(*) AS days
            FROM hr_vacation_requests v
            JOIN hr_vacation_request_periods vp ON vp.request_id = v.id
            CROSS JOIN p,
                 generate_series(GREATEST(vp.date_from, p.d_from), LEAST(vp.date_to, p.d_to), '1 day') AS d
            WHERE v.status = 'approved'
              AND vp.date_from <= p.d_to AND vp.date_to >= p.d_from
              AND EXTRACT(isodow FROM d) <= 5
            GROUP BY v.employee_id
        ),
        -- Dienstleistungsumsatz (netto) je Auftrag und Gesamtminuten des Auftrags
        order_labor AS MATERIALIZED (
            SELECT o.id AS oe_id,
                   COALESCE(SUM(oi.qty * oi.sellprice * (1 - COALESCE(oi.discount, 0))), 0) AS labor_net,
                   (SELECT COALESCE(SUM(actual_minutes), 0) FROM oe_instructions_lxcars x WHERE x.oe_id = o.id) AS total_minutes
            FROM oe o
            JOIN orderitems oi ON oi.trans_id = o.id
            JOIN parts pa ON pa.id = oi.parts_id AND pa.part_type = 'service'
            WHERE o.id IN (SELECT DISTINCT oe_id FROM cur)
            GROUP BY o.id
        ),
        kpi_cur AS MATERIALIZED (
            SELECT employee_id,
                   SUM(minutes)                                          AS actual,
                   COALESCE(SUM(planned_minutes) FILTER (WHERE is_first), 0) AS planned,
                   COUNT(DISTINCT id) FILTER (WHERE is_first AND done)   AS done,
                   COUNT(DISTINCT oe_id)                                 AS orders,
                   MAX(started_at)                                       AS last_done_at,
                   COUNT(DISTINCT started_at::date)                      AS active_days
            FROM cur GROUP BY employee_id
        ),
        kpi_prev AS MATERIALIZED (
            SELECT employee_id,
                   SUM(minutes)                                          AS actual,
                   COALESCE(SUM(planned_minutes) FILTER (WHERE is_first), 0) AS planned,
                   COUNT(DISTINCT id) FILTER (WHERE is_first AND done)   AS done,
                   COUNT(DISTINCT oe_id)                                 AS orders
            FROM prev GROUP BY employee_id
        ),
        labor AS MATERIALIZED (
            SELECT c.employee_id,
                   SUM(ol.labor_net * c.minutes / NULLIF(ol.total_minutes, 0)) AS labor_revenue
            FROM cur c
            JOIN order_labor ol ON ol.oe_id = c.oe_id
            GROUP BY c.employee_id
        ),
        running AS MATERIALIZED (
            SELECT i.timer_employee_id AS employee_id,
                   json_build_object(
                       'description', i.description,
                       'ordnumber', o.ordnumber,
                       'oe_id', o.id,
                       'kennzeichen', COALESCE(ext.kennzeichen, car.c_ln),
                       'started_at', i.timer_started_at
                   ) AS info
            FROM oe_instructions_lxcars i
            JOIN oe o ON o.id = i.oe_id
            LEFT JOIN oe_ext ext ON ext.oe_id = o.id
            LEFT JOIN cars_lxcars car ON car.c_id = ext.c_id
            WHERE i.timer_started_at IS NOT NULL AND i.timer_employee_id IS NOT NULL
        ),
        mechanics AS (
            SELECT m.id AS employee_id, m.name, m.login,
                   COALESCE(k.actual, 0)  AS actual,
                   COALESCE(k.planned, 0) AS planned,
                   COALESCE(k.done, 0)    AS done,
                   COALESCE(k.orders, 0)  AS orders,
                   COALESCE(k.active_days, 0) AS active_days,
                   k.last_done_at,
                   ROUND(COALESCE(l.labor_revenue, 0)::numeric, 2) AS labor_revenue,
                   COALESCE(v.days, 0) AS vacation_days,
                   COALESCE((SELECT SUM(s.soll) FROM soll_days s WHERE s.employee_id = m.id), 0) AS avail_minutes,
                   (SELECT to_json(wh.h) FROM wh WHERE wh.employee_id = m.id) AS work_hours,
                   json_build_object(
                       'actual',  COALESCE(kp.actual, 0),
                       'planned', COALESCE(kp.planned, 0),
                       'done',    COALESCE(kp.done, 0),
                       'orders',  COALESCE(kp.orders, 0)
                   ) AS prev,
                   (SELECT r.info FROM running r WHERE r.employee_id = m.id LIMIT 1) AS running
            FROM mech m
            LEFT JOIN kpi_cur k   ON k.employee_id = m.id
            LEFT JOIN kpi_prev kp ON kp.employee_id = m.id
            LEFT JOIN labor l     ON l.employee_id = m.id
            LEFT JOIN vacation v  ON v.employee_id = m.id
        ),
        -- Zeitreihe je Mechaniker im gewählten Raster (nach Arbeitsbeginn)
        series AS (
            SELECT employee_id,
                   date_trunc((SELECT bucket FROM p), started_at)::date AS bucket,
                   SUM(minutes)                                          AS actual,
                   COALESCE(SUM(planned_minutes) FILTER (WHERE is_first), 0) AS planned,
                   COUNT(DISTINCT id) FILTER (WHERE is_first AND done)   AS done
            FROM cur
            GROUP BY employee_id, 2
            ORDER BY 2
        ),
        -- Je Mechaniker und Tag: Regelarbeitszeit, Vorgabezeit, benötigte Zeit
        day_work AS MATERIALIZED (
            SELECT employee_id, started_at::date AS day,
                   SUM(minutes)                                              AS actual,
                   COALESCE(SUM(planned_minutes) FILTER (WHERE is_first), 0) AS planned
            FROM cur
            WHERE employee_id IN (SELECT id FROM mech)
            GROUP BY employee_id, started_at::date
        ),
        days AS (
            SELECT employee_id, day,
                   COALESCE(s.soll, 0)    AS soll,
                   COALESCE(w.planned, 0) AS planned,
                   COALESCE(w.actual, 0)  AS actual
            FROM soll_days s
            FULL JOIN day_work w USING (employee_id, day)
            WHERE COALESCE(s.soll, 0) > 0 OR COALESCE(w.actual, 0) > 0
        ),
        -- Je Mechaniker, Auftrag (Fahrzeug) und Arbeitstag: benötigte Zeit dieses
        -- Tages, Vorgabezeit (am ersten Arbeitstag der Anweisung) und Tätigkeiten.
        -- Grundlage der Auftragsliste: auch angefangene, noch nicht erledigte
        -- Arbeiten erscheinen an jedem Tag, an dem daran gearbeitet wurde
        order_days AS (
            SELECT employee_id, oe_id, started_at::date AS day,
                   SUM(minutes)                                              AS actual,
                   COALESCE(SUM(planned_minutes) FILTER (WHERE is_first), 0) AS planned,
                   array_agg(DISTINCT description)                           AS tasks,
                   -- Im Auftrag steht ein anderer Mechaniker als „Erledigt von“
                   COALESCE(array_agg(DISTINCT done_by_id) FILTER (
                       WHERE done_by_id IS NOT NULL AND done_by_id <> employee_id), '{}') AS done_by
            FROM cur
            WHERE employee_id IN (SELECT id FROM mech)
            GROUP BY employee_id, oe_id, started_at::date
        ),
        -- Team-Durchschnitt je Tätigkeit (mind. 3 Erledigungen, 2 Mechaniker)
        team_task AS MATERIALIZED (
            SELECT description,
                   AVG(actual_minutes)  AS team_avg,
                   AVG(planned_minutes) AS team_planned,
                   COUNT(*)             AS team_n,
                   COUNT(DISTINCT employee_id) AS team_mechanics
            FROM cur_i
            GROUP BY description
        ),
        tasks AS (
            SELECT c.employee_id, c.description,
                   COUNT(*)                        AS n,
                   ROUND(AVG(c.actual_minutes), 1) AS avg_actual,
                   ROUND(AVG(c.planned_minutes), 1) AS avg_planned,
                   SUM(c.actual_minutes)           AS total_actual,
                   ROUND(tt.team_avg, 1)           AS team_avg,
                   tt.team_n,
                   tt.team_mechanics
            FROM cur_i c
            JOIN team_task tt ON tt.description = c.description
            GROUP BY c.employee_id, c.description, tt.team_avg, tt.team_n, tt.team_mechanics
            ORDER BY c.employee_id, COUNT(*) DESC, SUM(c.actual_minutes) DESC
        ),
        -- Aktivitätsprofil: Arbeitsbeginne je Wochentag und Stunde
        heat AS (
            SELECT employee_id,
                   EXTRACT(isodow FROM started_at)::int AS dow,
                   EXTRACT(hour FROM started_at)::int   AS hour,
                   COUNT(*)                             AS cnt,
                   SUM(minutes)                         AS minutes
            FROM cur
            GROUP BY employee_id, 2, 3
        ),
        -- Streuung im Team je Tätigkeit: schnellster und langsamster Mechaniker
        per_mech_task AS MATERIALIZED (
            SELECT c.employee_id, m.name, c.description,
                   COUNT(*) AS n, AVG(c.actual_minutes) AS avg_actual
            FROM cur_i c JOIN mech m ON m.id = c.employee_id
            GROUP BY c.employee_id, m.name, c.description
            HAVING COUNT(*) >= 3
        ),
        spread AS (
            SELECT t.description,
                   tt.team_n AS n,
                   ROUND(tt.team_avg, 1) AS team_avg,
                   ROUND(tt.team_planned, 1) AS team_planned,
                   (SELECT json_build_object('employee_id', x.employee_id, 'name', x.name, 'avg', ROUND(x.avg_actual, 1), 'n', x.n)
                      FROM per_mech_task x WHERE x.description = t.description ORDER BY x.avg_actual ASC LIMIT 1) AS fastest,
                   (SELECT json_build_object('employee_id', x.employee_id, 'name', x.name, 'avg', ROUND(x.avg_actual, 1), 'n', x.n)
                      FROM per_mech_task x WHERE x.description = t.description ORDER BY x.avg_actual DESC LIMIT 1) AS slowest,
                   (SELECT MAX(x.avg_actual) / NULLIF(MIN(x.avg_actual), 0)
                      FROM per_mech_task x WHERE x.description = t.description) AS ratio
            FROM (SELECT DISTINCT description FROM per_mech_task) t
            JOIN team_task tt ON tt.description = t.description
            WHERE tt.team_n >= 5 AND tt.team_mechanics >= 2
              AND (SELECT COUNT(*) FROM per_mech_task x WHERE x.description = t.description) >= 2
            ORDER BY (SELECT MAX(x.avg_actual) / NULLIF(MIN(x.avg_actual), 0)
                      FROM per_mech_task x WHERE x.description = t.description) DESC NULLS LAST
            LIMIT 8
        ),
        -- ─── Plausibilität ───
        -- Vergleichswert je Tätigkeit: Median der letzten 365 Tage, ohne Einträge
        -- über einem ganzen Arbeitstag (vergessene Timer verfälschen sonst den Wert)
        task_ref AS MATERIALIZED (
            SELECT x.description,
                   percentile_cont(0.5) WITHIN GROUP (ORDER BY x.actual_minutes) AS median
            FROM oe_instructions_lxcars x, p
            WHERE x.done = true AND x.actual_minutes > 0
              AND x.actual_minutes <= GREATEST(p.avail_per_day, 60)
              AND x.done_at >= p.d_to - 365 AND x.done_at < p.d_to + 1
              AND x.description IN (SELECT description FROM team_task)
            GROUP BY x.description
            HAVING COUNT(*) >= 5
        ),
        -- Jede erledigte Anweisung im Zeitraum mit Vergleichswert und Auffälligkeit:
        --   timer = mehr Ist-Zeit als ein ganzer Arbeitstag und kein passender
        --           Vergleichswert, der das erklärt (Timer vergessen?)
        --   high  = mindestens 3× Vergleichswert und 30 min darüber
        --   low   = höchstens ein Drittel des Vergleichswerts (ab 20 min Vergleich)
        -- Vergleichswert = Vorgabezeit, ohne Vorgabe der Team-Median der Tätigkeit
        items AS MATERIALIZED (
            SELECT r.*,
                   CASE
                       WHEN r.actual > GREATEST(p.avail_per_day, 60)
                            AND (r.ref IS NULL OR r.ref = 0 OR r.actual >= 2 * r.ref) THEN 'timer'
                       WHEN r.ref > 0 AND r.actual >= 3 * r.ref AND r.actual - r.ref >= 30 THEN 'high'
                       WHEN r.ref >= 20 AND r.actual * 3 <= r.ref THEN 'low'
                   END AS flag
            FROM p, (
                SELECT c.id, c.oe_id, c.employee_id, c.description,
                       c.planned_minutes AS planned, c.actual_minutes AS actual,
                       c.done_at, c.started_at::date AS day,
                       CASE WHEN c.planned_minutes > 0 THEN c.planned_minutes ELSE ROUND(tr.median)::int END AS ref,
                       CASE WHEN c.planned_minutes > 0 THEN 'planned' WHEN tr.median IS NOT NULL THEN 'median' END AS ref_source
                FROM cur_i c
                LEFT JOIN task_ref tr ON tr.description = c.description
            ) r
        ),
        -- Tage, an denen ein Mechaniker mehr als die Netto-Arbeitszeit erfasst hat
        -- (Summe der Sitzungen je Tag). Geschätzte Altdaten plausibler
        -- Mehrtagesarbeiten (über einem Arbeitstag, aber passend zur Vorgabe)
        -- zählen nicht: sie liegen ungeteilt am geschätzten Beginn
        long_days AS (
            SELECT c.employee_id, c.started_at::date AS day,
                   SUM(c.minutes)        AS minutes,
                   COUNT(DISTINCT c.id)  AS n,
                   array_agg(DISTINCT c.oe_id) AS oe_ids
            FROM cur c
            LEFT JOIN items it ON it.id = c.id, p
            WHERE c.minutes <= GREATEST(p.avail_per_day, 60) OR it.flag IS NOT NULL
            GROUP BY c.employee_id, c.started_at::date, p.avail_per_day
            HAVING SUM(c.minutes) > GREATEST(p.avail_per_day, 60)
        ),
        -- Kopfdaten der bearbeiteten Aufträge für die Auftragsliste
        orders AS (
            SELECT o.id AS oe_id, o.ordnumber,
                   COALESCE(ext.kennzeichen, car.c_ln) AS kennzeichen,
                   cu.name AS customer
            FROM oe o
            LEFT JOIN oe_ext ext       ON ext.oe_id = o.id
            LEFT JOIN cars_lxcars car  ON car.c_id = ext.c_id
            LEFT JOIN customer cu      ON cu.id = o.customer_id
            WHERE o.id IN (SELECT oe_id FROM cur)
        )
        SELECT json_build_object(
            'range', json_build_object(
                'date_from', (SELECT d_from FROM p),
                'date_to',   (SELECT d_to FROM p),
                'prev_from', (SELECT p_from FROM p),
                'prev_to',   (SELECT p_to FROM p),
                'bucket',    (SELECT bucket FROM p),
                'work_days', (SELECT n FROM workdays),
                'avail_per_day', (SELECT avail_per_day FROM p)
            ),
            'mechanics', COALESCE((SELECT json_agg(m ORDER BY m.actual DESC, m.name) FROM mechanics m), '[]'::json),
            'series',    COALESCE((SELECT json_agg(s ORDER BY s.bucket) FROM series s), '[]'::json),
            'days',      COALESCE((SELECT json_agg(d ORDER BY d.day) FROM days d), '[]'::json),
            'order_days', COALESCE((SELECT json_agg(v ORDER BY v.day DESC) FROM order_days v), '[]'::json),
            'tasks',     COALESCE((SELECT json_agg(t) FROM tasks t), '[]'::json),
            'heatmap',   COALESCE((SELECT json_agg(h) FROM heat h), '[]'::json),
            'spread',    COALESCE((SELECT json_agg(s) FROM spread s), '[]'::json),
            'items',     COALESCE((SELECT json_agg(json_build_object(
                             'id', i.id, 'oe_id', i.oe_id, 'employee_id', i.employee_id,
                             'description', i.description, 'planned', i.planned, 'actual', i.actual,
                             'done_at', i.done_at, 'day', i.day, 'ref', i.ref,
                             'ref_source', i.ref_source, 'flag', i.flag
                         ) ORDER BY i.done_at DESC) FROM items i), '[]'::json),
            'long_days', COALESCE((SELECT json_agg(d ORDER BY d.day DESC, d.minutes DESC) FROM long_days d), '[]'::json),
            'orders',    COALESCE((SELECT json_object_agg(o.oe_id, json_build_object(
                             'ordnumber', o.ordnumber, 'kennzeichen', o.kennzeichen, 'customer', o.customer
                         )) FROM orders o), '{}'::json)
        ) AS result",
        [
            ':ids'    => $idsLiteral,
            ':d_from' => $dateFrom,
            ':d_to'   => $dateTo,
            ':p_from' => $prevFrom,
            ':p_to'   => $prevTo,
            ':bucket' => $bucket,
            ':avail'  => $availPerDay,
        ]
    );

    $result = $row ? json_decode($row['result'], true) : null;
    resultInfo(true, 'OK', ['result' => $result]);
}

/**
 * Speichert die Regelarbeitszeit (Sollstunden) eines Mitarbeiters je Wochentag.
 *
 * Ein leerer Wert (null) bedeutet Firmenstandard, 0 bedeutet „kein Arbeitstag".
 * Sind alle sieben Werte leer, gilt wieder überall der Firmenstandard.
 *
 * @param int   $data['employee_id'] Mitarbeiter-ID
 * @param array $data['hours']       Sieben Werte Mo–So in Stunden (null = Firmenstandard)
 * @testdata {"employee_id": 1112, "hours": [0, null, null, null, null, null, null]}
 */
function saveEmployeeWorkHours($data) {
    $db = DbhCompany::begin();

    if (!_performanceAllowed($db)) {
        resultInfo(false, 'NO_PERMISSION', 'Keine Berechtigung für die Leistungsdaten');
        return;
    }
    if (!existingTables($db, ['hr_work_hours'])) {
        resultInfo(false, 'SCHEMA_UPDATE_REQUIRED', 'Tabelle hr_work_hours fehlt – bitte das Datenbank-Update ausführen');
        return;
    }

    $employeeId = intval($data['employee_id'] ?? 0);
    $hours = array_values((array)($data['hours'] ?? []));
    if ($employeeId <= 0 || count($hours) !== 7) {
        resultInfo(false, 'VALIDATION_ERROR', 'Mitarbeiter und sieben Wochentagswerte erforderlich');
        return;
    }
    $params = [':eid' => $employeeId];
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
        $params[':' . $day] = round(floatval($v), 2);
    }

    $db->execute(
        "INSERT INTO hr_work_hours
             (employee_id, hours_mon, hours_tue, hours_wed, hours_thu, hours_fri, hours_sat, hours_sun)
         VALUES (:eid, :mon, :tue, :wed, :thu, :fri, :sat, :sun)
         ON CONFLICT (employee_id) DO UPDATE SET
             hours_mon = EXCLUDED.hours_mon, hours_tue = EXCLUDED.hours_tue,
             hours_wed = EXCLUDED.hours_wed, hours_thu = EXCLUDED.hours_thu,
             hours_fri = EXCLUDED.hours_fri, hours_sat = EXCLUDED.hours_sat,
             hours_sun = EXCLUDED.hours_sun, mtime = NOW()",
        $params
    );
    resultInfo(true, 'OK', ['employee_id' => $employeeId]);
}
