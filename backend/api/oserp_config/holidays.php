<?php
// backend/api/oserp_config/holidays.php
//
// Firmenkonfiguration → Telefon → Feiertage: gesetzliche Feiertage des
// Bundeslands, übliche freie Tage zum Zuschalten und eigene Tage der Firma.
// Die Regeln stehen in holiday_rule; welcher Tag ein Feiertag ist, rechnet die
// Datenbank (holidays, is_holiday) — dieselbe Rechnung nutzt die
// Telefonanlage für Weiterleitungen mit „Feiertage".
//
// Das Bundesland ist ein gewöhnliches Feld der Firmenkonfiguration
// (defaults_oserp.holiday_region): leer = aus der Postleitzahl der
// Firmenanschrift, Kürzel = gewählt, none = nur eigene Tage.

/**
 * Lädt die Feiertage für die Auswahl in der Firmenkonfiguration
 *
 * Liefert die Bundesländer, das aus der Postleitzahl ermittelte und das für
 * diese Antwort verwendete Bundesland, die dafür in Frage kommenden Regeln mit
 * ihrem nächsten Termin und den Namen des heutigen Feiertags (heute zählt nach
 * dem gespeicherten Stand, nicht nach der Vorschau).
 *
 * @param string $data['region'] Vorschau für dieses Bundesland: Kürzel, none = nur eigene Tage, leer = aus der
 *                               Postleitzahl; fehlt die Angabe, gilt die gespeicherte Wahl
 * @testdata {"region": "BB"}
 */
function getHolidays($data) {
    $db = DbhCompany::begin();
    $row = $db->getOne(
        "WITH region AS (
             SELECT a.auto,
                    CASE WHEN i.wanted IS NULL THEN company_holiday_region()
                         WHEN i.wanted = 'none' THEN 'none'
                         WHEN EXISTS (SELECT 1 FROM holiday_region r WHERE r.code = i.wanted) THEN i.wanted
                         ELSE a.auto
                    END AS code
               FROM (SELECT btrim(CAST(:region AS text)) AS wanted) i
              CROSS JOIN (SELECT holiday_region_of_zipcode((SELECT to_jsonb(d) ->> 'address_zipcode' FROM defaults d LIMIT 1)) AS auto) a
         )
         SELECT json_build_object(
             'regions', (SELECT COALESCE(json_agg(json_build_object('code', r.code, 'name', r.name) ORDER BY r.name), '[]'::json)
                           FROM holiday_region r),
             'region_auto', region.auto,
             'region', region.code,
             'rules', (
                 SELECT COALESCE(json_agg(json_build_object(
                            'id', r.id,
                            'key', r.key,
                            'name', r.name,
                            'legal', r.legal,
                            'own', r.key IS NULL,
                            'active', COALESCE(r.active, r.legal),
                            'next_day', n.next_day,
                            'month', r.month,
                            'day', r.day,
                            'only_year', r.only_year
                        ) ORDER BY n.next_day NULLS LAST, r.name, r.id), '[]'::json)
                   FROM holiday_rule r
                        -- Nächster Termin ab heute; acht Jahre voraus reichen auch für den 29. Februar
                  CROSS JOIN LATERAL (
                            SELECT min(t.day) AS next_day
                              FROM generate_series(extract(year FROM CURRENT_DATE)::integer, extract(year FROM CURRENT_DATE)::integer + 8) AS y(year)
                             CROSS JOIN LATERAL (SELECT holiday_rule_day(r, y.year) AS day) t
                             WHERE t.day >= CURRENT_DATE
                        ) n
                        -- Eigene Tage immer; mitgelieferte nur, wenn sie im Bundesland gelten und noch einmal kommen
                  WHERE r.key IS NULL
                     OR (region.code IS DISTINCT FROM 'none'
                         AND (r.regions IS NULL OR region.code = ANY (r.regions))
                         AND n.next_day IS NOT NULL)
             ),
             'today', holiday_name(CURRENT_DATE),
             'today_key', (SELECT h.key FROM holidays(CURRENT_DATE, CURRENT_DATE) h ORDER BY h.legal DESC, h.name LIMIT 1)
         ) AS overview
           FROM region",
        [':region' => isset($data['region']) ? (string) $data['region'] : null]
    );
    resultInfo(true, '', json_decode($row['overview'], true));
}

/**
 * Schaltet einen Feiertag ein oder aus
 *
 * Entspricht die Wahl der Vorgabe (gesetzliche Feiertage zählen, übrige
 * nicht), wird nichts Eigenes gespeichert — der Tag folgt dann weiter der
 * Vorgabe, auch wenn ein Update ihn später zum gesetzlichen Feiertag macht.
 *
 * @param int  $data['id'] Regel aus getHolidays
 * @param bool $data['active'] Der Tag zählt als Feiertag
 * @testdata {"id": 0, "active": true}
 */
function setHolidayActive($data) {
    $db = DbhCompany::begin();
    $result = $db->getOne(
        "UPDATE holiday_rule
            SET active = NULLIF(CAST(:active AS boolean), legal), mtime = now()
          WHERE id = :id
      RETURNING id",
        [
            ':id'     => (int) ($data['id'] ?? 0),
            ':active' => filter_var($data['active'] ?? false, FILTER_VALIDATE_BOOLEAN),
        ]
    );

    if (!$result) {
        resultInfo(false, 'NOT_FOUND', 'Feiertag nicht gefunden');
        return;
    }
    resultInfo(true, '');
}

/**
 * Speichert einen eigenen Tag der Firma (ohne id: neuer Tag)
 *
 * Mitgelieferte Feiertage lassen sich nicht ändern, nur ein- und ausschalten.
 * Der 29. Februar ohne Jahr gilt nur in Schaltjahren.
 *
 * @param int    $data['id'] Eigener Tag; leer = neu
 * @param string $data['name'] Bezeichnung, höchstens 60 Zeichen
 * @param int    $data['month'] Monat 1–12
 * @param int    $data['day'] Tag im Monat
 * @param int    $data['only_year'] Nur in diesem Jahr (2000–2100); leer = jedes Jahr
 * @testdata {"name": "Betriebsferien", "month": 7, "day": 19, "only_year": null}
 */
function saveHoliday($data) {
    $db = DbhCompany::begin();
    $only_year = $data['only_year'] ?? null;
    $result = $db->getOne(
        "WITH d AS (
             SELECT x.id, btrim(x.name) AS name, x.month, x.day, x.only_year
               FROM jsonb_to_record(CAST(:holiday AS jsonb)) AS x(id integer, name text, month integer, day integer, only_year integer)
         ),
         valid AS (
             SELECT d.*
               FROM d
              WHERE d.name <> '' AND char_length(d.name) <= 60
                AND d.month BETWEEN 1 AND 12
                AND d.day BETWEEN 1 AND CASE WHEN d.month = 2 THEN 29 WHEN d.month IN (4, 6, 9, 11) THEN 30 ELSE 31 END
                    -- Mit festem Jahr muss es den Tag in diesem Jahr geben
                AND (d.only_year IS NULL
                     OR (d.only_year BETWEEN 2000 AND 2100
                         AND (d.month <> 2 OR d.day < 29 OR d.only_year % 400 = 0 OR (d.only_year % 4 = 0 AND d.only_year % 100 <> 0))))
         ),
         updated AS (
             UPDATE holiday_rule r
                SET name = v.name, month = v.month, day = v.day, only_year = v.only_year, mtime = now()
               FROM valid v
              WHERE r.id = v.id AND r.key IS NULL
          RETURNING r.id
         ),
         inserted AS (
             INSERT INTO holiday_rule (name, month, day, only_year, legal, active)
             SELECT v.name, v.month, v.day, v.only_year, false, true
               FROM valid v
              WHERE v.id IS NULL
          RETURNING id
         )
         SELECT (SELECT count(*) FROM valid) AS valid,
                (SELECT id FROM updated UNION ALL SELECT id FROM inserted) AS id",
        [':holiday' => json_encode([
            'id'        => empty($data['id']) ? null : (int) $data['id'],
            'name'      => (string) ($data['name'] ?? ''),
            'month'     => (int) ($data['month'] ?? 0),
            'day'       => (int) ($data['day'] ?? 0),
            'only_year' => $only_year === null || $only_year === '' ? null : (int) $only_year,
        ])]
    );

    if (!$result['valid']) {
        resultInfo(false, 'VALIDATION_ERROR', 'Bezeichnung, Tag oder Jahr sind ungültig');
        return;
    }
    if (!$result['id']) {
        resultInfo(false, 'NOT_FOUND', 'Eigener Tag nicht gefunden');
        return;
    }
    resultInfo(true, '', ['id' => $result['id']]);
}

/**
 * Löscht einen eigenen Tag der Firma
 *
 * Mitgelieferte Feiertage bleiben; sie lassen sich nur ausschalten.
 *
 * @param int $data['id'] Eigener Tag
 * @testdata {"id": 0}
 */
function deleteHoliday($data) {
    $db = DbhCompany::begin();
    $result = $db->getOne(
        "WITH target AS (
             SELECT id, key FROM holiday_rule WHERE id = :id
         ),
         deleted AS (
             DELETE FROM holiday_rule r
              USING target t
              WHERE r.id = t.id AND t.key IS NULL
          RETURNING r.id
         )
         SELECT (SELECT count(*) FROM target) AS found, (SELECT count(*) FROM deleted) AS deleted",
        [':id' => (int) ($data['id'] ?? 0)]
    );

    if (!$result['found']) {
        resultInfo(false, 'NOT_FOUND', 'Feiertag nicht gefunden');
        return;
    }
    if (!$result['deleted']) {
        resultInfo(false, 'HOLIDAY_PROTECTED', 'Mitgelieferte Feiertage lassen sich nur ausschalten');
        return;
    }
    resultInfo(true, '');
}
