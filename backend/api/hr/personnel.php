<?php
// backend/api/hr/personnel.php
//
// Personalverwaltung: Personalfragebogen, Personalakte, Personalschreiben.
//
// * Personalfragebogen — Stammdaten je Mitarbeiter in hr_employee_data, als
//   PDF druckbar (ausgefüllt oder leer zum Mitgeben an neue Mitarbeiter).
// * Personalakte — Dokumente je Mitarbeiter (Einkommensteuernachweise,
//   Verträge, Krankmeldungen …). Die Datei liegt im Datenverzeichnis der
//   Firma unter personal/{employee_id}/, die Zeile in hr_documents trägt
//   Ablagefach, Titel, Datum und wer sie abgelegt hat.
// * Personalschreiben — Arbeitsvertrag, Abmahnung, Kündigung, Zeugnis … aus
//   Vorlagen (mitgeliefert in hr_document_template_defaults, von der Firma
//   angepasst in hr_document_templates). Eine Vorlage besteht aus Text mit
//   Bausteinen und aus Eingabefeldern (fields): Bausteine mit Stammdaten füllt
//   der Server (hrLetterValues), die Eingabefelder füllt die Oberfläche. Das
//   erzeugte PDF wandert in die Personalakte.
// * Einstellen — ein Aufruf legt Mitarbeiter, Stammdaten, Gehalt und
//   Urlaubsanspruch an (hirePersonnelEmployee).
// * Personalstammblatt — alle Stammdaten samt Vergütung auf einem Blatt.
//
// Alle Funktionen verlangen das Recht „hr_management" (Personalverwaltung):
// eine Personalakte mit Abmahnungen und Steuerdaten darf nicht jeder
// angemeldete Benutzer lesen. Das Recht „admin" taugt dafür nicht — es ist in
// gewachsenen Installationen an fast jede Gruppe vergeben.
require_once __DIR__.'/../lib/platform.php';

require_once __DIR__.'/../customer_vendor/filemanager.php';
require_once __DIR__.'/../print/print.php';
require_once __DIR__.'/../print/template_engine.php';
require_once __DIR__.'/personnel.pdf.php';

define('HR_DOC_MAX_FILESIZE', 25 * 1024 * 1024); // 25 MB

/** Erlaubte Dateiformate der Personalakte: MIME → Dateiendung */
const HR_DOC_TYPES = [
    'application/pdf' => 'pdf',
    'image/jpeg'      => 'jpg',
    'image/png'       => 'png',
    'image/webp'      => 'webp',
    'application/msword' => 'doc',
    'application/vnd.openxmlformats-officedocument.wordprocessingml.document' => 'docx',
    'application/vnd.oasis.opendocument.text' => 'odt',
];

/**
 * Spalten des Personalfragebogens mit ihrem Typ. Einzige Stelle, an der die
 * Feldliste steht — Speichern baut daraus INSERT und UPDATE.
 */
const HR_DATA_FIELDS = [
    'personnel_number' => 'text', 'salutation' => 'text', 'first_name' => 'text', 'last_name' => 'text',
    'birth_name' => 'text', 'birth_date' => 'date', 'birth_place' => 'text', 'birth_country' => 'text',
    'nationality' => 'text', 'gender' => 'text', 'marital_status' => 'text',
    'street' => 'text', 'zipcode' => 'text', 'city' => 'text', 'country' => 'text',
    'phone' => 'text', 'mobile' => 'text', 'email' => 'text', 'severely_disabled' => 'boolean',
    'iban' => 'text', 'bic' => 'text', 'bank_name' => 'text', 'account_holder' => 'text',
    'entry_date' => 'date', 'exit_date' => 'date', 'job_title' => 'text', 'employment_type' => 'text',
    'weekly_hours' => 'numeric', 'probation_end' => 'date', 'limited_until' => 'date', 'notice_period' => 'text',
    'main_employment' => 'boolean', 'other_employments' => 'text',
    'school_degree' => 'text', 'vocational_training' => 'text',
    'tax_id' => 'text', 'child_allowance' => 'numeric', 'denomination' => 'text',
    'sv_number' => 'text', 'health_insurance' => 'text', 'health_insurance_type' => 'text',
    'has_children' => 'boolean', 'children_count' => 'numeric',
    'emergency_name' => 'text', 'emergency_phone' => 'text', 'driving_license' => 'text', 'notes' => 'text',
    'department' => 'text', 'wage_type' => 'text', 'hourly_wage' => 'numeric',
    'vacation_days' => 'numeric', 'work_days' => 'numeric',
];

/**
 * Bausteine, die leer bleiben dürfen. Alle anderen erscheinen im Schreiben als
 * [Bezeichnung], wenn die Angabe in den Stammdaten fehlt — so fällt die Lücke
 * vor dem Drucken auf.
 */
const HR_OPTIONAL_PLACEHOLDERS = ['country', 'birth_name', 'department', 'signer_name', 'personnel_number', 'last_warning_date'];

/**
 * Recht für die Personalverwaltung (hr_management, siehe hr.php).
 */
function hrPersonnelPermit(): void {
    hrManagementPermit();
}

/**
 * Anmeldename des Aufrufers. Bewusst aus der Sitzung und nicht aus
 * employee_id der Anfrage: dort steht in diesem Modul der Mitarbeiter, dessen
 * Akte bearbeitet wird.
 */
function hrActorLogin(): string {
    $auth = DbhAuth::begin();
    $auth->fetchSessionData();
    return (string)$auth->getLogin();
}

/**
 * Ordner der Personalakte eines Mitarbeiters; legt ihn bei Bedarf an und
 * sperrt das Oberverzeichnis gegen direkten Abruf über den Webserver.
 *
 * @param int  $employeeId Mitarbeiter
 * @param bool $create     Ordner anlegen
 * @return string Absoluter Pfad
 */
function hrPersonnelDir(int $employeeId, bool $create = false): string {
    $base = fmDataDir() . '/personal';
    $dir  = $base . '/' . $employeeId;
    if ($create && !is_dir($dir)) {
        fmMkdir($dir);
        if (!is_file($base . '/.htaccess')) {
            @file_put_contents($base . '/.htaccess', "Require all denied\n");
        }
    }
    return $dir;
}

/** SQL für die Dokumentzeilen der Personalakte (Alias x = hr_documents) */
function hrDocumentSelectSql(string $where, string $source = 'hr_documents'): string {
    return "SELECT x.id, x.employee_id, x.category, x.title, x.filename, x.original_name, x.filesize,
                   x.doc_date, x.doc_year, x.notes, x.subject, (x.body IS NOT NULL) AS generated,
                   x.itime, c.name AS created_by_name
              FROM $source x
              LEFT JOIN employee c ON c.id = x.created_by
             WHERE $where";
}

// ============================================================================
// ÜBERSICHT UND PERSONALAKTE
// ============================================================================

/**
 * Personalübersicht: Mitarbeiter mit Kennzahlen ihrer Akte, anstehende
 * Termine (Probezeit, Befristung, Austritt, Geburtstag, Jubiläum),
 * Ablagefächer, Vorlagen und Vorschlagswerte für eine Einstellung — alles in
 * einer Abfrage.
 *
 * Mitarbeiter ist, wer sich anmelden kann oder über die Personalverwaltung
 * eingestellt wurde (Stammdaten vorhanden).
 *
 * @param bool $data['include_inactive'] Auch ausgeschiedene (gelöschte) Mitarbeiter
 * @testdata {"include_inactive": false}
 */
function getPersonnelOverview($data) {
    hrPersonnelPermit();
    $db = DbhCompany::begin();
    $row = $db->getOne(<<<SQL
        WITH p AS (SELECT :inactive::boolean AS inactive),
        staff AS (
            SELECT e.id AS employee_id, COALESCE(NULLIF(e.name, ''), e.login) AS name, e.login,
                   COALESCE(e.deleted, FALSE) AS deleted, d.id IS NOT NULL AS has_data,
                   d.personnel_number, d.job_title, d.employment_type, d.entry_date, d.exit_date,
                   d.probation_end, d.limited_until, d.birth_date,
                   (SELECT COUNT(*) FROM hr_documents h WHERE h.employee_id = e.id) AS document_count,
                   (SELECT COUNT(*) FROM hr_documents h WHERE h.employee_id = e.id AND h.category = 'warning') AS warning_count,
                   -- Angaben, ohne die Lohnabrechnung und Schreiben nicht auskommen
                   array_remove(ARRAY[
                       CASE WHEN d.salutation IS NULL THEN 'salutation' END,
                       CASE WHEN d.birth_date IS NULL THEN 'birth_date' END,
                       CASE WHEN d.street IS NULL OR d.city IS NULL THEN 'street' END,
                       CASE WHEN d.entry_date IS NULL THEN 'entry_date' END,
                       CASE WHEN d.tax_id IS NULL THEN 'tax_id' END,
                       CASE WHEN d.sv_number IS NULL THEN 'sv_number' END,
                       CASE WHEN d.health_insurance IS NULL THEN 'health_insurance' END,
                       CASE WHEN d.iban IS NULL THEN 'iban' END
                   ], NULL) AS missing
            FROM employee e
            LEFT JOIN hr_employee_data d ON d.employee_id = e.id, p
            WHERE ((e.login IS NOT NULL AND e.login <> '') OR d.id IS NOT NULL)
              AND (p.inactive OR e.deleted IS NOT TRUE)
              AND hr_is_staff(e.id)
        ),
        -- Nächster Jahrestag eines Datums (heute zählt mit)
        days AS (
            SELECT s.employee_id, s.name, s.probation_end, s.limited_until, s.exit_date, s.birth_date, s.entry_date,
                   bd.next AS birthday, an.next AS anniversary,
                   date_part('year', an.next)::int - date_part('year', s.entry_date)::int AS anniversary_years
            FROM staff s
            LEFT JOIN LATERAL (
                SELECT CASE WHEN (s.birth_date + make_interval(years => date_part('year', age(CURRENT_DATE, s.birth_date))::int))::date = CURRENT_DATE
                            THEN CURRENT_DATE
                            ELSE (s.birth_date + make_interval(years => date_part('year', age(CURRENT_DATE, s.birth_date))::int + 1))::date END AS next
            ) bd ON TRUE
            LEFT JOIN LATERAL (
                SELECT CASE WHEN s.entry_date > CURRENT_DATE THEN NULL
                            WHEN (s.entry_date + make_interval(years => date_part('year', age(CURRENT_DATE, s.entry_date))::int))::date = CURRENT_DATE
                            THEN CURRENT_DATE
                            ELSE (s.entry_date + make_interval(years => date_part('year', age(CURRENT_DATE, s.entry_date))::int + 1))::date END AS next
            ) an ON TRUE
            WHERE NOT s.deleted
        ),
        upcoming AS (
            SELECT employee_id, name, 'probation_end' AS kind, probation_end AS date, NULL::int AS years FROM days
             WHERE probation_end BETWEEN CURRENT_DATE AND CURRENT_DATE + 45
            UNION ALL
            SELECT employee_id, name, 'limited_until', limited_until, NULL FROM days
             WHERE limited_until BETWEEN CURRENT_DATE AND CURRENT_DATE + 120
            UNION ALL
            SELECT employee_id, name, 'exit_date', exit_date, NULL FROM days
             WHERE exit_date BETWEEN CURRENT_DATE AND CURRENT_DATE + 60
            UNION ALL
            SELECT employee_id, name, 'entry_date', entry_date, NULL FROM days
             WHERE entry_date BETWEEN CURRENT_DATE AND CURRENT_DATE + 60
            UNION ALL
            SELECT employee_id, name, 'birthday', birthday, date_part('year', age(birthday, birth_date))::int FROM days
             WHERE birthday BETWEEN CURRENT_DATE AND CURRENT_DATE + 14
            UNION ALL
            SELECT employee_id, name, 'anniversary', anniversary, anniversary_years FROM days
             WHERE anniversary BETWEEN CURRENT_DATE AND CURRENT_DATE + 30 AND anniversary_years > 0 AND anniversary_years % 5 = 0
        )
        SELECT json_build_object(
            'employees', COALESCE((SELECT json_agg(s ORDER BY s.deleted, s.name) FROM staff s), '[]'::json),
            'upcoming', COALESCE((SELECT json_agg(u ORDER BY u.date, u.name) FROM upcoming u), '[]'::json),
            -- Alle Benutzerkonten für die Auswahl „Wer ist Mitarbeiter?" — auch die
            -- ausgenommenen (Wandanzeige …), sonst ließen sie sich nicht zurückholen
            'accounts', COALESCE((
                SELECT json_agg(json_build_object(
                    'employee_id', e.id, 'name', COALESCE(NULLIF(e.name, ''), e.login), 'login', e.login,
                    'is_staff', hr_is_staff(e.id),
                    'has_data', EXISTS (SELECT 1 FROM hr_employee_data d WHERE d.employee_id = e.id)
                                OR EXISTS (SELECT 1 FROM hr_documents h WHERE h.employee_id = e.id)
                ) ORDER BY COALESCE(NULLIF(e.name, ''), e.login))
                FROM employee e
                WHERE e.deleted IS NOT TRUE AND e.login IS NOT NULL AND e.login <> ''
            ), '[]'::json),
            'categories', COALESCE((
                SELECT json_agg(c ORDER BY c.sortkey, c.name) FROM hr_document_categories c
            ), '[]'::json),
            'templates', COALESCE((
                SELECT json_agg(t ORDER BY t.sortkey, t.name)
                FROM (
                    SELECT t.id, t.default_key, t.category, t.name, t.description, t.subject, t.body,
                           t.signature_mode, t.receipt, t.fields, t.hiring, t.employment_types,
                           COALESCE(d.sortkey, 1000) AS sortkey
                    FROM hr_document_templates t
                    LEFT JOIN hr_document_template_defaults d ON d.key = t.default_key
                    UNION ALL
                    SELECT NULL, d.key, d.category, d.name, d.description, d.subject, d.body,
                           d.signature_mode, d.receipt, d.fields, d.hiring, d.employment_types, d.sortkey
                    FROM hr_document_template_defaults d
                    WHERE NOT EXISTS (SELECT 1 FROM hr_document_templates t WHERE t.default_key = d.key)
                ) t
            ), '[]'::json),
            -- Vorschlagswerte für „Mitarbeiter einstellen": nächste freie Personalnummer
            -- und die im Betrieb üblichen Werte
            'suggest', json_build_object(
                'personnel_number', (
                    SELECT COALESCE(MAX(personnel_number::bigint), 0) + 1
                    FROM hr_employee_data WHERE personnel_number ~ '^[0-9]{1,9}$'
                ),
                'vacation_days', COALESCE((SELECT mode() WITHIN GROUP (ORDER BY vacation_days) FROM hr_employee_data WHERE vacation_days IS NOT NULL), 30),
                'weekly_hours', COALESCE((SELECT mode() WITHIN GROUP (ORDER BY weekly_hours) FROM hr_employee_data WHERE weekly_hours IS NOT NULL AND employment_type = 'full_time'), 40),
                'work_days', COALESCE((SELECT mode() WITHIN GROUP (ORDER BY work_days) FROM hr_employee_data WHERE work_days IS NOT NULL), 5),
                'job_titles', COALESCE((
                    SELECT json_agg(j.job_title ORDER BY j.n DESC, j.job_title)
                    FROM (SELECT job_title, COUNT(*) AS n FROM hr_employee_data WHERE job_title IS NOT NULL GROUP BY job_title) j
                ), '[]'::json)
            )
        ) AS result
    SQL, [':inactive' => !empty($data['include_inactive']) ? 'true' : 'false']);
    resultInfo(true, '', ['results' => json_decode($row['result'], true)]);
}

/**
 * Personalakte eines Mitarbeiters: Stammdaten (Personalfragebogen) und
 * Dokumente. Ohne gespeicherten Fragebogen kommen Vor- und Nachname als
 * Vorschlag aus dem Benutzernamen.
 *
 * @param int $data['employee_id'] Mitarbeiter
 * @testdata {"employee_id": 861}
 */
function getPersonnelFile($data) {
    hrPersonnelPermit();
    $db = DbhCompany::begin();
    $docs = hrDocumentSelectSql('x.employee_id = (SELECT employee_id FROM p)');
    $row = $db->getOne(<<<SQL
        WITH p AS (SELECT :employee_id::int AS employee_id)
        SELECT json_build_object(
            'employee', (
                SELECT json_build_object('employee_id', e.id, 'name', COALESCE(NULLIF(e.name, ''), e.login),
                                         'login', e.login, 'deleted', COALESCE(e.deleted, FALSE))
                FROM employee e, p WHERE e.id = p.employee_id
            ),
            'data', COALESCE(
                (SELECT row_to_json(d) FROM hr_employee_data d, p WHERE d.employee_id = p.employee_id),
                (SELECT json_build_object(
                    'employee_id', e.id,
                    'first_name', NULLIF(regexp_replace(trim(COALESCE(e.name, '')), '\s+\S+$', ''), trim(COALESCE(e.name, ''))),
                    'last_name', NULLIF(regexp_replace(trim(COALESCE(e.name, '')), '^.*\s', ''), ''),
                    'main_employment', TRUE, 'severely_disabled', FALSE, 'has_children', FALSE)
                 FROM employee e, p WHERE e.id = p.employee_id)
            ),
            'salary', (SELECT json_build_object('brutto', s.brutto, 'steuerklasse', s.steuerklasse)
                       FROM hr_salary_settings s, p WHERE s.employee_id = p.employee_id),
            'documents', COALESCE((
                SELECT json_agg(x ORDER BY COALESCE(x.doc_date, x.itime::date) DESC, x.id DESC) FROM ($docs) x
            ), '[]'::json)
        ) AS result
    SQL, [':employee_id' => intval($data['employee_id'] ?? 0)]);
    $result = json_decode($row['result'], true);
    if (empty($result['employee'])) throw new ApiError('EMPLOYEE_NOT_FOUND', 'Mitarbeiter nicht gefunden');
    resultInfo(true, '', ['results' => $result]);
}

/**
 * Stammdaten eines Mitarbeiters schreiben. Geschrieben werden nur die
 * übergebenen Felder — so kann die Oberfläche auch eine einzelne Angabe
 * nachtragen (Anschrift im Schreiben-Dialog, Austrittsdatum nach einer
 * Kündigung), ohne den Rest zu überschreiben. Die Feldliste steht in
 * HR_DATA_FIELDS; leere Angaben werden als NULL gespeichert.
 *
 * @return array Die gespeicherte Zeile
 */
function hrSaveData($db, int $employeeId, array $input): array {
    $columns = ['employee_id'];
    $values  = [':employee_id::int'];
    $updates = [];
    $params  = [':employee_id' => $employeeId];
    foreach (HR_DATA_FIELDS as $column => $type) {
        if (!array_key_exists($column, $input)) continue;
        $value = $input[$column];
        if ($type === 'boolean') {
            $params[':' . $column] = !empty($value) && $value !== 'false' ? 'true' : 'false';
            $values[] = ':' . $column . '::boolean';
        } else {
            $value = is_scalar($value) ? trim((string)$value) : '';
            if ($type === 'numeric') $value = str_replace(',', '.', $value);
            $params[':' . $column] = $value === '' ? null : $value;
            $values[] = 'NULLIF(:' . $column . ", '')::" . $type;
        }
        $columns[] = $column;
        $updates[] = $column . ' = EXCLUDED.' . $column;
    }
    $updates[] = 'mtime = NOW()';
    $columnList = implode(', ', $columns);
    $valueList  = implode(', ', $values);
    $updateList = implode(', ', $updates);
    $row = $db->getOne(
        "INSERT INTO hr_employee_data ($columnList) VALUES ($valueList)
         ON CONFLICT (employee_id) DO UPDATE SET $updateList
         RETURNING row_to_json(hr_employee_data) AS result",
        $params
    );
    return json_decode($row['result'], true);
}

/**
 * Stammdaten speichern (anlegen oder ändern). Nur die übergebenen Felder
 * werden geschrieben, siehe hrSaveData().
 *
 * @param int   $data['employee_id'] Mitarbeiter
 * @param array $data['data']        Felder der Stammdaten
 * @testdata {"employee_id": 861, "data": {"first_name": "Max", "last_name": "Mustermann", "birth_date": "1985-04-12", "tax_id": "12345678901"}}
 */
function savePersonnelData($data) {
    hrPersonnelPermit();
    $db = DbhCompany::begin();
    $employeeId = intval($data['employee_id'] ?? 0);
    $input = is_array($data['data'] ?? null) ? $data['data'] : [];
    if ($employeeId <= 0) throw new ApiError('VALIDATION_ERROR', 'employee_id ist erforderlich');
    resultInfo(true, 'SAVED', ['results' => hrSaveData($db, $employeeId, $input)]);
}

/**
 * Mitarbeiter einstellen: legt in einem Zug den Mitarbeiter, seine
 * Stammdaten, das Gehalt und den Urlaubsanspruch an.
 *
 * Der Mitarbeiter bekommt einen Anmeldenamen (vorname.nachname), aber kein
 * Benutzerkonto. Dadurch erscheint er sofort in Lohnabrechnung und
 * Urlaubsplanung; legt der Administrator später einen Benutzer mit diesem
 * Anmeldenamen an, gehört er automatisch zu dieser Akte.
 *
 * Urlaub: Im Eintrittsjahr ein Zwölftel je vollem Beschäftigungsmonat
 * (§ 5 BUrlG), auf halbe Tage aufgerundet; im Folgejahr der volle Anspruch.
 * Ohne Angabe einer Personalnummer wird die nächste freie vergeben.
 *
 * @param array  $data['data']         Stammdaten (first_name, last_name, entry_date, job_title, …)
 * @param number $data['brutto']       Monatliches Bruttogehalt (optional)
 * @param int    $data['steuerklasse'] Steuerklasse 1–6 (optional)
 * @testdata {"data": {"salutation": "mr", "first_name": "Max", "last_name": "Mustermann", "entry_date": "2027-01-01", "job_title": "Kfz-Mechatroniker", "employment_type": "full_time", "weekly_hours": 40, "vacation_days": 28}, "brutto": 3200, "steuerklasse": 1}
 */
function hirePersonnelEmployee($data) {
    hrPersonnelPermit();
    $db = DbhCompany::begin();
    $input = is_array($data['data'] ?? null) ? $data['data'] : [];
    $first = trim((string)($input['first_name'] ?? ''));
    $last  = trim((string)($input['last_name'] ?? ''));
    if ($first === '' || $last === '') throw new ApiError('VALIDATION_ERROR', 'Vorname und Nachname sind erforderlich');

    $db->beginTransaction();
    try {
        $row = $db->getOne(<<<SQL
            WITH p AS (
                SELECT :name::text AS name,
                       COALESCE(NULLIF(:entry_date, '')::date, CURRENT_DATE) AS entry_date,
                       NULLIF(:vacation_days, '')::numeric AS vacation_days,
                       -- Anmeldename: klein, Umlaute ausgeschrieben, sonst nur Buchstaben, Ziffern und Punkte
                       trim(both '.' from regexp_replace(
                           replace(replace(replace(replace(lower(:name), 'ä', 'ae'), 'ö', 'oe'), 'ü', 'ue'), 'ß', 'ss'),
                           '[^a-z0-9]+', '.', 'g')) AS login
            ),
            emp AS (
                INSERT INTO employee (login, name, sales, deleted, startdate)
                SELECT p.login || CASE WHEN n.used = 0 THEN '' ELSE (n.used + 1)::text END, p.name, FALSE, FALSE, p.entry_date
                FROM p, LATERAL (
                    SELECT COUNT(*) AS used FROM employee e WHERE e.login = p.login OR e.login ~ ('^' || p.login || '[0-9]+$')
                ) n
                RETURNING id, login
            ),
            sal AS (
                INSERT INTO hr_salary_settings (employee_id, brutto, steuerklasse)
                SELECT emp.id, COALESCE(NULLIF(:brutto, '')::numeric, 0), COALESCE(NULLIF(:steuerklasse, '')::smallint, 1) FROM emp
            ),
            vac AS (
                INSERT INTO hr_vacation_entitlements (employee_id, year, days_total)
                SELECT emp.id, y.year, y.days
                FROM emp, p, LATERAL (
                    SELECT date_part('year', p.entry_date)::smallint AS year,
                           ceil(p.vacation_days * (CASE WHEN date_part('day', p.entry_date) = 1 THEN 13 ELSE 12 END
                                                   - date_part('month', p.entry_date)) / 12.0 * 2) / 2 AS days
                    UNION ALL
                    SELECT (date_part('year', p.entry_date) + 1)::smallint, p.vacation_days
                ) y
                WHERE p.vacation_days IS NOT NULL
            )
            SELECT emp.id, emp.login,
                   (SELECT COALESCE(MAX(personnel_number::bigint), 0) + 1
                      FROM hr_employee_data WHERE personnel_number ~ '^[0-9]{1,9}$') AS next_number
            FROM emp
        SQL, [
            ':name' => $first . ' ' . $last,
            ':entry_date' => (string)($input['entry_date'] ?? ''),
            ':vacation_days' => str_replace(',', '.', trim((string)($input['vacation_days'] ?? ''))),
            ':brutto' => str_replace(',', '.', trim((string)($data['brutto'] ?? ''))),
            ':steuerklasse' => trim((string)($data['steuerklasse'] ?? '')),
        ]);
        if (trim((string)($input['personnel_number'] ?? '')) === '') $input['personnel_number'] = (string)$row['next_number'];
        $input += ['main_employment' => true];
        $saved = hrSaveData($db, intval($row['id']), $input);
        $db->commit();
    } catch (Throwable $e) {
        $db->rollback();
        throw $e;
    }
    resultInfo(true, 'SAVED', ['results' => ['employee_id' => intval($row['id']), 'login' => $row['login'], 'data' => $saved]]);
}

/**
 * Stammdaten aller Mitarbeiter als Tabelle — für die Übergabe an Lohnbüro
 * oder Steuerberater (die Oberfläche macht daraus eine CSV-Datei).
 *
 * @param bool $data['include_inactive'] Auch ausgeschiedene Mitarbeiter
 * @testdata {"include_inactive": false}
 */
function getPersonnelExport($data) {
    hrPersonnelPermit();
    $rows = DbhCompany::begin()->getAll(<<<SQL
        SELECT d.personnel_number, d.salutation, d.first_name, d.last_name, d.birth_name, d.birth_date,
               d.birth_place, d.birth_country, d.nationality, d.gender, d.marital_status,
               d.street, d.zipcode, d.city, d.country, d.phone, d.mobile, d.email, d.severely_disabled,
               d.entry_date, d.exit_date, d.job_title, d.department, d.employment_type, d.weekly_hours, d.work_days,
               d.probation_end, d.limited_until, d.notice_period, d.vacation_days, d.main_employment, d.other_employments,
               d.wage_type, s.brutto, d.hourly_wage, s.steuerklasse, d.tax_id, d.child_allowance, d.denomination,
               d.sv_number, d.health_insurance, d.health_insurance_type, d.has_children, d.children_count,
               d.iban, d.bic, d.bank_name, d.account_holder, d.school_degree, d.vocational_training
        FROM employee e
        JOIN hr_employee_data d ON d.employee_id = e.id
        LEFT JOIN hr_salary_settings s ON s.employee_id = e.id
        WHERE (:inactive::boolean OR e.deleted IS NOT TRUE) AND hr_is_staff(e.id)
        ORDER BY d.last_name, d.first_name
    SQL, [':inactive' => !empty($data['include_inactive']) ? 'true' : 'false']);
    resultInfo(true, '', ['results' => $rows ?: []]);
}

/**
 * Personalfragebogen als PDF — ausgefüllt mit den gespeicherten Angaben oder
 * leer zum Ausfüllen von Hand (neuer Mitarbeiter).
 *
 * @param int  $data['employee_id'] Mitarbeiter (bei blank optional)
 * @param bool $data['blank']       Leeres Formular
 * @testdata {"employee_id": 861, "blank": false}
 */
function getPersonnelQuestionnairePdf($data) {
    hrPersonnelPermit();
    $db = DbhCompany::begin();
    $blank = !empty($data['blank']);
    $row = $db->getOne(hrQuestionnaireSql(), [':employee_id' => $blank ? 0 : intval($data['employee_id'] ?? 0)]);
    $values = json_decode($row['result'] ?? '{}', true) ?: [];
    if (!$blank && empty($values['employee_id'])) throw new ApiError('EMPLOYEE_NOT_FOUND', 'Mitarbeiter nicht gefunden');

    $pdf  = hrQuestionnairePdf($values, $blank);
    $name = 'Personalfragebogen' . ($blank ? '' : '_' . preg_replace('/[^A-Za-z0-9._-]+/', '_', ReportPdf::de($values['full_name'] ?? ''))) . '.pdf';
    resultInfo(true, '', ['results' => ['pdf' => base64_encode($pdf), 'filename' => $name]]);
}

/**
 * Personalstammblatt als PDF: alle Stammdaten samt Vergütung, Steuer und
 * Sozialversicherung auf einem Blatt — für die Akte und für das Lohnbüro.
 * Mit file = true wird das Blatt zusätzlich in der Personalakte abgelegt.
 *
 * @param int  $data['employee_id'] Mitarbeiter
 * @param bool $data['file']        In der Personalakte ablegen
 * @testdata {"employee_id": 861, "file": false}
 */
function getPersonnelMasterSheetPdf($data) {
    hrPersonnelPermit();
    $db = DbhCompany::begin();
    $employeeId = intval($data['employee_id'] ?? 0);
    $row = $db->getOne(hrQuestionnaireSql(), [':employee_id' => $employeeId]);
    $values = json_decode($row['result'] ?? '{}', true) ?: [];
    if (empty($values['employee_id'])) throw new ApiError('EMPLOYEE_NOT_FOUND', 'Mitarbeiter nicht gefunden');

    $pdf  = hrMasterSheetPdf($values);
    $stem = 'Personalstammblatt_' . trim(preg_replace('/[^A-Za-z0-9._-]+/', '_', ReportPdf::de($values['full_name'] ?? '')), '_');
    $document = null;
    if (!empty($data['file'])) {
        $name = hrStoreFile($employeeId, $stem, 'pdf', $pdf);
        try {
            $document = hrInsertDocument($db, [
                ':employee_id' => $employeeId, ':category' => 'questionnaire', ':title' => 'Personalstammblatt',
                ':filename' => $name, ':original_name' => $name, ':filesize' => strlen($pdf),
                ':doc_date' => date('Y-m-d'), ':doc_year' => '', ':notes' => '', ':subject' => null, ':body' => null,
            ]);
        } catch (Throwable $e) {
            @unlink(hrPersonnelDir($employeeId) . '/' . $name);
            throw $e;
        }
    }
    resultInfo(true, '', ['results' => ['pdf' => base64_encode($pdf), 'filename' => $stem . '.pdf', 'document' => $document]]);
}

// ============================================================================
// DOKUMENTE DER PERSONALAKTE
// ============================================================================

/**
 * Lädt ein Dokument in die Personalakte (multipart/form-data, Feld „file").
 * Erlaubt sind PDF, Bilder (JPEG, PNG, WebP) und Textdokumente bis 25 MB.
 *
 * @param int    $data['employee_id'] Mitarbeiter
 * @param string $data['category']    Ablagefach (hr_document_categories.key)
 * @param string $data['title']       Bezeichnung (optional, sonst Dateiname)
 * @param string $data['doc_date']    Datum des Dokuments (YYYY-MM-DD, optional)
 * @param int    $data['doc_year']    Kalenderjahr (z. B. Lohnsteuerbescheinigung, optional)
 * @param string $data['notes']       Bemerkung (optional)
 * @testdata {"employee_id": 861, "category": "income_tax", "title": "Lohnsteuerbescheinigung", "doc_year": 2025}
 */
function uploadPersonnelDocument($data) {
    hrPersonnelPermit();
    $db = DbhCompany::begin();
    $employeeId = intval($data['employee_id'] ?? 0);
    $category   = trim((string)($data['category'] ?? ''));
    if ($employeeId <= 0 || $category === '') throw new ApiError('VALIDATION_ERROR', 'Mitarbeiter und Ablagefach sind erforderlich');

    $file = $_FILES['file'] ?? null;
    if (!$file || ($file['error'] ?? UPLOAD_ERR_NO_FILE) !== UPLOAD_ERR_OK) {
        $tooLarge = in_array($file['error'] ?? 0, [UPLOAD_ERR_INI_SIZE, UPLOAD_ERR_FORM_SIZE], true);
        throw new ApiError($tooLarge ? 'FILE_TOO_LARGE' : 'NO_FILE', $tooLarge ? 'Datei überschreitet die maximale Servergröße' : 'Keine Datei empfangen');
    }
    if (intval($file['size']) > HR_DOC_MAX_FILESIZE) throw new ApiError('FILE_TOO_LARGE', 'Datei ist größer als 25 MB');
    $mime = (new finfo(FILEINFO_MIME_TYPE))->file($file['tmp_name']);
    $ext  = HR_DOC_TYPES[$mime] ?? null;
    if ($ext === null) throw new ApiError('FILE_TYPE_NOT_ALLOWED', 'Erlaubt sind PDF, JPEG, PNG, WebP, DOC, DOCX und ODT');

    $original = basename((string)$file['name']);
    $stem = preg_replace('/[^A-Za-z0-9_-]+/', '_', pathinfo(ReportPdf::de($original), PATHINFO_FILENAME));
    $name = hrStoreFile($employeeId, trim($stem, '_') ?: 'dokument', $ext, null, $file['tmp_name']);

    $title = trim((string)($data['title'] ?? ''));
    try {
        $row = hrInsertDocument($db, [
            ':employee_id' => $employeeId, ':category' => $category,
            ':title' => $title !== '' ? $title : pathinfo($original, PATHINFO_FILENAME),
            ':filename' => $name, ':original_name' => $original, ':filesize' => intval($file['size']),
            ':doc_date' => (string)($data['doc_date'] ?? ''), ':doc_year' => (string)($data['doc_year'] ?? ''),
            ':notes' => (string)($data['notes'] ?? ''), ':subject' => null, ':body' => null,
        ]);
    } catch (Throwable $e) {
        // Keine Zeile, keine Datei: sonst läge ein Dokument ohne Zuordnung in der Akte
        @unlink(hrPersonnelDir($employeeId) . '/' . $name);
        throw $e;
    }
    resultInfo(true, 'SAVED', ['results' => $row]);
}

/**
 * Legt eine Datei im Aktenordner ab — entweder ein hochgeladenes Original
 * ($uploadTmp) oder erzeugten Inhalt ($content). Der Name bekommt einen
 * Zeitstempel, damit nichts überschrieben wird.
 *
 * @return string Dateiname im Aktenordner
 */
function hrStoreFile(int $employeeId, string $stem, string $ext, ?string $content, ?string $uploadTmp = null): string {
    $dir = hrPersonnelDir($employeeId, true);
    if (!is_writable($dir)) throw new ApiError('DIR_NOT_WRITABLE', 'Keine Schreibrechte im Ordner der Personalakte – bitte Dateirechte prüfen');
    $base = date('Ymd-His') . '_' . substr($stem, 0, 80);
    $name = $base . '.' . $ext;
    for ($i = 2; file_exists($dir . '/' . $name) && $i < 1000; $i++) {
        $name = $base . '_' . $i . '.' . $ext;
    }
    $ok = $uploadTmp !== null
        ? move_uploaded_file($uploadTmp, $dir . '/' . $name)
        : file_put_contents($dir . '/' . $name, $content) !== false;
    if (!$ok) throw new ApiError('SAVE_FAILED', 'Datei konnte nicht gespeichert werden');
    $cfg = fmGetDirConfig();
    if (!empty($cfg['group'])) @chgrp($dir . '/' . $name, $cfg['group']);
    @chmod($dir . '/' . $name, 0660);
    return $name;
}

/**
 * Dokumentzeile anlegen; liefert sie so, wie die Akte sie anzeigt.
 */
function hrInsertDocument($db, array $params): array {
    $params[':login'] = hrActorLogin();
    return $db->getOne(
        "WITH ins AS (
            INSERT INTO hr_documents (employee_id, category, title, filename, original_name, filesize,
                                      doc_date, doc_year, notes, subject, body, created_by)
            VALUES (:employee_id::int, :category, :title, :filename, :original_name, :filesize::int,
                    NULLIF(:doc_date, '')::date, NULLIF(:doc_year, '')::smallint, NULLIF(:notes, ''),
                    :subject, :body, (SELECT id FROM employee WHERE login = :login))
            RETURNING *
         ) " . hrDocumentSelectSql('TRUE', 'ins'),
        $params
    );
}

/**
 * Ändert Ablagefach, Bezeichnung, Datum, Jahr und Bemerkung eines Dokuments.
 *
 * @param int    $data['id']       Dokument
 * @param string $data['category'] Ablagefach
 * @param string $data['title']    Bezeichnung
 * @param string $data['doc_date'] Datum (YYYY-MM-DD, optional)
 * @param int    $data['doc_year'] Kalenderjahr (optional)
 * @param string $data['notes']    Bemerkung (optional)
 * @testdata {"id": 1, "category": "income_tax", "title": "Lohnsteuerbescheinigung 2025", "doc_year": 2025}
 */
function updatePersonnelDocument($data) {
    hrPersonnelPermit();
    $db = DbhCompany::begin();
    $title = trim((string)($data['title'] ?? ''));
    $category = trim((string)($data['category'] ?? ''));
    if ($title === '' || $category === '') throw new ApiError('VALIDATION_ERROR', 'Bezeichnung und Ablagefach sind erforderlich');
    $row = $db->getOne(
        "WITH upd AS (
            UPDATE hr_documents
               SET category = :category, title = :title, doc_date = NULLIF(:doc_date, '')::date,
                   doc_year = NULLIF(:doc_year, '')::smallint, notes = NULLIF(:notes, ''), mtime = NOW()
             WHERE id = :id::int
            RETURNING *
         ) " . hrDocumentSelectSql('TRUE', 'upd'),
        [
            ':id' => intval($data['id'] ?? 0), ':category' => $category, ':title' => $title,
            ':doc_date' => (string)($data['doc_date'] ?? ''), ':doc_year' => (string)($data['doc_year'] ?? ''),
            ':notes' => (string)($data['notes'] ?? ''),
        ]
    );
    if (!$row) throw new ApiError('DOCUMENT_NOT_FOUND', 'Dokument nicht gefunden');
    resultInfo(true, 'SAVED', ['results' => $row]);
}

/**
 * Löscht ein Dokument aus der Personalakte (Zeile und Datei).
 *
 * @param int $data['id'] Dokument
 * @testdata {"id": 1}
 */
function deletePersonnelDocument($data) {
    hrPersonnelPermit();
    $db = DbhCompany::begin();
    $row = $db->getOne(
        "DELETE FROM hr_documents WHERE id = :id::int RETURNING employee_id, filename",
        [':id' => intval($data['id'] ?? 0)]
    );
    if (!$row) throw new ApiError('DOCUMENT_NOT_FOUND', 'Dokument nicht gefunden');
    @unlink(hrPersonnelDir(intval($row['employee_id'])) . '/' . basename($row['filename']));
    resultInfo(true, 'DELETED');
}

/**
 * Streamt ein Dokument der Personalakte (binär), per GET im neuen Tab nutzbar.
 *
 * @param int $data['id']       Dokument
 * @param int $data['download'] 1 = als Download statt Anzeige
 * @testdata {"id": 1}
 */
function getPersonnelDocument($data) {
    hrPersonnelPermit();
    $db = DbhCompany::begin();
    $row = $db->getOne(
        "SELECT employee_id, filename, title FROM hr_documents WHERE id = :id::int",
        [':id' => intval($data['id'] ?? 0)]
    );
    $abs = $row ? hrPersonnelDir(intval($row['employee_id'])) . '/' . basename($row['filename']) : '';
    if (!$row || !is_file($abs)) {
        http_response_code(404);
        header('Content-Type: text/plain; charset=utf-8');
        echo 'Dokument nicht gefunden';
        exit;
    }
    $ext  = pathinfo($abs, PATHINFO_EXTENSION);
    $name = preg_replace('/[^A-Za-z0-9._-]+/', '_', ReportPdf::de($row['title'])) . '.' . $ext;
    header('Content-Type: ' . fmGetMimeType(basename($abs)));
    header('Content-Length: ' . filesize($abs));
    header('Content-Disposition: ' . (!empty($data['download']) ? 'attachment' : 'inline') . '; filename="' . $name . '"');
    header('Cache-Control: private, no-store');
    readfile($abs);
    exit;
}

/**
 * Mehrere PDF-Dokumente der Personalakte als ein PDF — zum Drucken in einem
 * Rutsch (z. B. alle Unterlagen einer Einstellung). Reihenfolge wie übergeben;
 * Dokumente, die kein PDF sind, werden übersprungen. Auf Wunsch hängt der
 * vorausgefüllte Personalfragebogen eines Mitarbeiters an — er wird nicht
 * abgelegt, der Mitarbeiter ergänzt und unterschreibt ihn erst.
 *
 * @param array $data['ids']                       Dokumente (hr_documents.id)
 * @param int   $data['questionnaire_employee_id'] Fragebogen dieses Mitarbeiters anhängen (optional)
 * @testdata {"ids": [1, 2], "questionnaire_employee_id": 0}
 */
function getPersonnelDocumentsPdf($data) {
    hrPersonnelPermit();
    $db  = DbhCompany::begin();
    $ids = array_values(array_filter(array_map('intval', is_array($data['ids'] ?? null) ? $data['ids'] : [])));
    $questionnaireFor = intval($data['questionnaire_employee_id'] ?? 0);
    if (!$ids && !$questionnaireFor) throw new ApiError('VALIDATION_ERROR', 'Keine Dokumente gewählt');
    $rows = !$ids ? [] : $db->getAll(
        "SELECT h.employee_id, h.filename
           FROM hr_documents h
           JOIN unnest(string_to_array(:ids, ',')::int[]) WITH ORDINALITY AS w(id, pos) ON w.id = h.id
          WHERE h.filename ILIKE '%.pdf'
          ORDER BY w.pos",
        [':ids' => implode(',', $ids)]
    );
    $files = [];
    foreach ($rows ?: [] as $row) {
        $abs = hrPersonnelDir(intval($row['employee_id'])) . '/' . basename($row['filename']);
        if (is_file($abs)) $files[] = $abs;
    }
    $temporary = null;
    if ($questionnaireFor) {
        $row = $db->getOne(hrQuestionnaireSql(), [':employee_id' => $questionnaireFor]);
        $values = json_decode($row['result'] ?? '{}', true) ?: [];
        if (!empty($values['employee_id'])) {
            $temporary = tempnam(sys_get_temp_dir(), 'hrqst');
            file_put_contents($temporary, hrQuestionnairePdf($values, false));
            $files[] = $temporary;
        }
    }
    if (!$files) throw new ApiError('DOCUMENT_NOT_FOUND', 'Keine druckbaren Dokumente gefunden');
    if (count($files) === 1) {
        $pdf = file_get_contents($files[0]);
    } else {
        $target = tempnam(sys_get_temp_dir(), 'hrpdf');
        $lauf = Platform::run(array_merge([Platform::bin('pdfunite') ?: 'pdfunite'], $files, [$target]));
        $status = $lauf['code'];
        $output = $lauf['lines'];
        $pdf = $status === 0 ? file_get_contents($target) : false;
        @unlink($target);
        if ($pdf === false || $pdf === '') {
            if ($temporary) @unlink($temporary);
            throw new ApiError('PDF_ERROR', 'Die Dokumente konnten nicht zusammengefügt werden (pdfunite): ' . implode(' ', $output));
        }
    }
    if ($temporary) @unlink($temporary);
    resultInfo(true, '', ['results' => ['pdf' => base64_encode($pdf), 'filename' => 'Personalunterlagen.pdf', 'count' => count($files)]]);
}

// ============================================================================
// VORLAGEN FÜR PERSONALSCHREIBEN
// ============================================================================

/**
 * Vorlage anlegen oder ändern. Wird eine mitgelieferte Vorlage geändert
 * (default_key ohne id), entsteht eine Firmenfassung, die sie überschreibt.
 *
 * @param int    $data['id']               Vorhandene Firmenvorlage (optional)
 * @param string $data['default_key']      Schlüssel der mitgelieferten Vorlage (optional)
 * @param string $data['category']         Ablagefach, in dem das Schreiben landet
 * @param string $data['name']             Anzeigename
 * @param string $data['description']      Wofür die Vorlage gedacht ist (optional)
 * @param string $data['subject']          Betreff
 * @param string $data['body']             Text (HTML mit Bausteinen)
 * @param string $data['signature_mode']   letter | contract | certificate
 * @param bool   $data['receipt']          Empfangsbestätigung anfügen
 * @param array  $data['fields']           Eingabefelder [{key, label, type, required, default, hint, options, text, if, sets, context}]
 * @param bool   $data['hiring']           Beim Einstellen anbieten
 * @param string $data['employment_types'] Beschäftigungsarten, für die sie vorgewählt ist (kommagetrennt)
 * @testdata {"category": "warning", "name": "Abmahnung Rauchverbot", "subject": "Abmahnung", "body": "<p>Sehr geehrte …</p>", "signature_mode": "letter", "receipt": true, "fields": [{"key": "incident_date", "label": "Datum des Vorfalls", "type": "date", "required": true}]}
 */
function savePersonnelTemplate($data) {
    hrPersonnelPermit();
    $db   = DbhCompany::begin();
    $name = trim((string)($data['name'] ?? ''));
    $category = trim((string)($data['category'] ?? ''));
    if ($name === '' || $category === '') throw new ApiError('VALIDATION_ERROR', 'Name und Ablagefach sind erforderlich');
    $mode = (string)($data['signature_mode'] ?? '');
    $row = $db->getOne(<<<SQL
        INSERT INTO hr_document_templates AS t (id, default_key, category, name, description, subject, body, signature_mode,
                                                receipt, fields, hiring, employment_types, employee_id)
        OVERRIDING SYSTEM VALUE
        VALUES (COALESCE(NULLIF(:id::int, 0), nextval(pg_get_serial_sequence('hr_document_templates', 'id'))),
                NULLIF(:default_key, ''), :category, :name, NULLIF(:description, ''), :subject, :body, :signature_mode,
                :receipt::boolean, :fields::jsonb, :hiring::boolean, NULLIF(:employment_types, ''),
                (SELECT id FROM employee WHERE login = :login))
        ON CONFLICT (id) DO UPDATE
            SET category = EXCLUDED.category, name = EXCLUDED.name, description = EXCLUDED.description,
                subject = EXCLUDED.subject, body = EXCLUDED.body,
                signature_mode = EXCLUDED.signature_mode, receipt = EXCLUDED.receipt, fields = EXCLUDED.fields,
                hiring = EXCLUDED.hiring, employment_types = EXCLUDED.employment_types, mtime = NOW()
        RETURNING id
    SQL, [
        ':id' => intval($data['id'] ?? 0), ':default_key' => (string)($data['default_key'] ?? ''),
        ':category' => $category, ':name' => $name, ':description' => trim((string)($data['description'] ?? '')),
        ':subject' => (string)($data['subject'] ?? ''), ':body' => (string)($data['body'] ?? ''),
        ':signature_mode' => in_array($mode, ['contract', 'certificate'], true) ? $mode : 'letter',
        ':receipt' => !empty($data['receipt']) ? 'true' : 'false',
        ':fields' => json_encode(array_values(is_array($data['fields'] ?? null) ? $data['fields'] : []), JSON_UNESCAPED_UNICODE),
        ':hiring' => !empty($data['hiring']) ? 'true' : 'false',
        ':employment_types' => trim((string)($data['employment_types'] ?? '')),
        ':login' => hrActorLogin(),
    ]);
    resultInfo(true, 'SAVED', ['results' => ['id' => intval($row['id'])]]);
}

/**
 * Firmenvorlage löschen. War sie die angepasste Fassung einer mitgelieferten
 * Vorlage, gilt danach wieder das Original.
 *
 * @param int $data['id'] Vorlage
 * @testdata {"id": 1}
 */
function deletePersonnelTemplate($data) {
    hrPersonnelPermit();
    DbhCompany::begin()->execute("DELETE FROM hr_document_templates WHERE id = :id::int", [':id' => intval($data['id'] ?? 0)]);
    resultInfo(true, 'DELETED');
}

/**
 * Legt fest, ob ein Benutzerkonto ein Mitarbeiter ist. Konten ohne
 * Arbeitsverhältnis (Wandanzeige, Werkstatt-Tablet …) verschwinden aus
 * Personalakten, Lohn und Urlaub; ihre Daten bleiben erhalten.
 *
 * @param int  $data['employee_id'] Benutzerkonto
 * @param bool $data['is_staff']    true = Mitarbeiter, false = kein Mitarbeiter
 * @testdata {"employee_id": 861, "is_staff": false}
 */
function savePersonnelStaff($data) {
    hrPersonnelPermit();
    $db = DbhCompany::begin();
    $auth = DbhAuth::begin();
    $auth->fetchSessionData();
    $row = $db->getOne(<<<SQL
        WITH p AS (
            SELECT e.id AS employee_id, :is_staff::boolean AS is_staff
            FROM employee e WHERE e.id = :employee_id::int
        ),
        removed AS (
            DELETE FROM hr_non_staff n USING p WHERE p.is_staff AND n.employee_id = p.employee_id
        ),
        added AS (
            INSERT INTO hr_non_staff (employee_id, created_by)
            SELECT p.employee_id, (SELECT id FROM employee WHERE login = :login) FROM p WHERE NOT p.is_staff
            ON CONFLICT (employee_id) DO NOTHING
        )
        SELECT employee_id, is_staff FROM p
    SQL, [
        ':employee_id' => intval($data['employee_id'] ?? 0),
        ':is_staff'    => !empty($data['is_staff']) ? 'true' : 'false',
        ':login'       => (string)$auth->getLogin(),
    ]);
    if (!$row) throw new ApiError('EMPLOYEE_NOT_FOUND', 'Mitarbeiter nicht gefunden');
    resultInfo(true, 'SAVED', ['results' => ['employee_id' => intval($row['employee_id']), 'is_staff' => (bool)$row['is_staff']]]);
}

// ============================================================================
// PERSONALSCHREIBEN
// ============================================================================

/**
 * Werte für die Bausteine eines Personalschreibens: Mitarbeiter (Stammdaten,
 * sonst Benutzername), Vergütung, Urlaub, Kündigungsfrist, Firma,
 * Unterzeichner. Anrede, Namen, Datums- und Zahlenformat entstehen in SQL.
 *
 * values: fertige Texte für den Druck (Schlüssel = Baustein).
 * raw:    dieselben Angaben maschinenlesbar (ISO-Datum, Zahl) — Vorgabewerte
 *         der Eingabefelder einer Vorlage ("default": "=notice_end").
 *
 * Ohne Mitarbeiter (id 0) kommen alle Schlüssel leer zurück: die Liste der
 * Bausteine für den Vorlageneditor.
 *
 * @param int    $employeeId Mitarbeiter
 * @param string $receipt    Zugang der Kündigung (YYYY-MM-DD), Grundlage der Kündigungsfrist; leer = heute
 * @return array ['values' => [...], 'raw' => [...], 'template_set' => ...]
 */
function hrLetterValues($db, int $employeeId, string $receipt = ''): array {
    $row = $db->getOne(<<<SQL
        WITH p AS (
            SELECT :employee_id::int AS employee_id, :login::text AS login,
                   COALESCE(NULLIF(:receipt, '')::date, CURRENT_DATE) AS receipt
        ),
        n AS (
            SELECT p.receipt, e.id AS employee_id,
                   COALESCE(NULLIF(trim(COALESCE(d.first_name, '') || ' ' || COALESCE(d.last_name, '')), ''), e.name, '') AS full_name,
                   COALESCE(d.first_name, '') AS first_name,
                   COALESCE(NULLIF(d.last_name, ''), regexp_replace(trim(COALESCE(e.name, '')), '^.*\s', ''), '') AS last_name,
                   CASE d.salutation WHEN 'mr' THEN 'Herr' WHEN 'mrs' THEN 'Frau' ELSE '' END AS salutation,
                   d.salutation IS NOT DISTINCT FROM 'mrs' AS female,
                   d.birth_name, d.birth_date, d.birth_place, d.nationality, d.street, d.zipcode, d.city, d.country,
                   d.personnel_number, d.job_title, d.department, d.employment_type, d.entry_date, d.exit_date,
                   d.probation_end, d.limited_until, d.weekly_hours, d.work_days, d.vacation_days, d.notice_period,
                   d.wage_type, d.hourly_wage, d.tax_id, d.sv_number, d.health_insurance, d.iban,
                   s.brutto, s.steuerklasse,
                   nt.end_date AS notice_end, nt.period_text AS notice_text, nt.tenure_years,
                   COALESCE(ve.days_total, d.vacation_days) AS vacation_total,
                   COALESCE(vr.days_used, 0) AS vacation_taken,
                   w.warning_count, w.last_warning_date
            FROM p
            LEFT JOIN employee e ON e.id = p.employee_id
            LEFT JOIN hr_employee_data d ON d.employee_id = e.id
            LEFT JOIN hr_salary_settings s ON s.employee_id = e.id
            LEFT JOIN LATERAL hr_notice(d.entry_date, p.receipt, d.probation_end) nt ON TRUE
            LEFT JOIN hr_vacation_entitlements ve ON ve.employee_id = e.id AND ve.year = date_part('year', p.receipt)
            LEFT JOIN LATERAL (
                SELECT SUM(r.days) AS days_used FROM hr_vacation_requests r
                 WHERE r.employee_id = e.id AND r.status = 'approved' AND date_part('year', r.date_from) = date_part('year', p.receipt)
            ) vr ON TRUE
            LEFT JOIN LATERAL (
                SELECT COUNT(*) AS warning_count, MAX(COALESCE(h.doc_date, h.itime::date)) AS last_warning_date
                  FROM hr_documents h WHERE h.employee_id = e.id AND h.category = 'warning'
            ) w ON TRUE
        ),
        f AS (
            SELECT n.*,
                   CASE WHEN n.wage_type = 'hourly' THEN n.hourly_wage ELSE NULLIF(n.brutto, 0) END AS wage,
                   n.vacation_total - n.vacation_taken AS vacation_remaining,
                   (date_part('year', age(n.probation_end + 1, n.entry_date)) * 12
                    + date_part('month', age(n.probation_end + 1, n.entry_date)))::int AS probation_months
            FROM n
        )
        SELECT json_build_object(
            'employee_id', f.employee_id,
            'template_set', (SELECT templates FROM defaults LIMIT 1),
            'values', json_build_object(
                'greeting', CASE f.salutation
                                WHEN 'Herr' THEN 'Sehr geehrter Herr ' || f.last_name || ','
                                WHEN 'Frau' THEN 'Sehr geehrte Frau ' || f.last_name || ','
                                ELSE 'Guten Tag ' || f.full_name || ',' END,
                'salutation', f.salutation,
                'title_name', trim(f.salutation || ' ' || f.last_name),
                'full_name', f.full_name,
                'first_name', f.first_name,
                'last_name', f.last_name,
                'birth_name', COALESCE(f.birth_name, ''),
                'birth_date', COALESCE(to_char(f.birth_date, 'DD.MM.YYYY'), ''),
                'birth_place', COALESCE(f.birth_place, ''),
                'nationality', COALESCE(f.nationality, ''),
                'street', COALESCE(f.street, ''),
                'zipcode', COALESCE(f.zipcode, ''),
                'city', COALESCE(f.city, ''),
                'country', COALESCE(f.country, ''),
                -- Fürwörter für Zeugnisse und Bescheinigungen in der dritten Person
                'pron_er', CASE WHEN f.female THEN 'sie' ELSE 'er' END,
                'pron_er_cap', CASE WHEN f.female THEN 'Sie' ELSE 'Er' END,
                'pron_sein', CASE WHEN f.female THEN 'ihr' ELSE 'sein' END,
                'pron_sein_cap', CASE WHEN f.female THEN 'Ihr' ELSE 'Sein' END,
                'pron_ihm', CASE WHEN f.female THEN 'ihr' ELSE 'ihm' END,
                'pron_ihn', CASE WHEN f.female THEN 'sie' ELSE 'ihn' END,
                'personnel_number', COALESCE(f.personnel_number, ''),
                'job_title', COALESCE(f.job_title, ''),
                'department', COALESCE(f.department, ''),
                'employment_type', COALESCE(CASE f.employment_type
                                       WHEN 'full_time' THEN 'Vollzeit' WHEN 'part_time' THEN 'Teilzeit'
                                       WHEN 'minijob' THEN 'geringfügige Beschäftigung' WHEN 'trainee' THEN 'Ausbildung'
                                       WHEN 'working_student' THEN 'Werkstudent' WHEN 'temporary' THEN 'Aushilfe' END, ''),
                'entry_date', COALESCE(to_char(f.entry_date, 'DD.MM.YYYY'), ''),
                'exit_date', COALESCE(to_char(f.exit_date, 'DD.MM.YYYY'), ''),
                'probation_end', COALESCE(to_char(f.probation_end, 'DD.MM.YYYY'), ''),
                'probation_months', COALESCE(f.probation_months::text, ''),
                'limited_until', COALESCE(to_char(f.limited_until, 'DD.MM.YYYY'), ''),
                'weekly_hours', COALESCE(hr_number(f.weekly_hours), ''),
                'work_days', COALESCE(hr_number(f.work_days), ''),
                'vacation_days', COALESCE(hr_number(f.vacation_days), ''),
                'vacation_total', COALESCE(hr_number(f.vacation_total), ''),
                'vacation_taken', COALESCE(hr_number(f.vacation_taken), ''),
                'vacation_remaining', COALESCE(hr_number(f.vacation_remaining), ''),
                'notice_period', COALESCE(f.notice_period, ''),
                'brutto', COALESCE(hr_money(NULLIF(f.brutto, 0)), ''),
                'hourly_wage', COALESCE(hr_money(f.hourly_wage), ''),
                'remuneration', COALESCE(CASE WHEN f.wage_type = 'hourly'
                                              THEN 'einen Stundenlohn von ' || hr_money(f.wage) || ' EUR brutto'
                                              ELSE 'ein monatliches Bruttogehalt von ' || hr_money(f.wage) || ' EUR' END, ''),
                'steuerklasse', COALESCE(f.steuerklasse::text, ''),
                'tax_id', COALESCE(f.tax_id, ''),
                'sv_number', COALESCE(f.sv_number, ''),
                'health_insurance', COALESCE(f.health_insurance, ''),
                'iban', COALESCE(f.iban, '')
            ),
            -- json_build_object nimmt höchstens 100 Argumente: zweiter Teil der Bausteine
            'values_more', json_build_object(
                'tenure_years', COALESCE(f.tenure_years::text, ''),
                'notice_end', COALESCE(to_char(f.notice_end, 'DD.MM.YYYY'), ''),
                'notice_text', COALESCE(f.notice_text, ''),
                'last_warning_date', COALESCE(to_char(f.last_warning_date, 'DD.MM.YYYY'), ''),
                'date', to_char(CURRENT_DATE, 'DD.MM.YYYY'),
                'company', COALESCE((SELECT company FROM defaults LIMIT 1), ''),
                'company_street', COALESCE((SELECT address_street1 FROM defaults LIMIT 1), ''),
                'company_zipcode', COALESCE((SELECT address_zipcode FROM defaults LIMIT 1), ''),
                'company_city', COALESCE((SELECT address_city FROM defaults LIMIT 1), ''),
                'signer_name', COALESCE((SELECT s.name FROM employee s, p WHERE s.login = p.login), '')
            ),
            'raw', json_build_object(
                'today', CURRENT_DATE, 'receipt', f.receipt,
                'entry_date', f.entry_date, 'exit_date', f.exit_date, 'probation_end', f.probation_end,
                'limited_until', f.limited_until, 'notice_end', f.notice_end, 'notice_text', f.notice_text,
                'tenure_years', f.tenure_years, 'last_warning_date', f.last_warning_date,
                'weekly_hours', f.weekly_hours, 'work_days', f.work_days, 'vacation_days', f.vacation_days,
                'vacation_total', f.vacation_total, 'vacation_taken', f.vacation_taken,
                'vacation_remaining', f.vacation_remaining, 'probation_months', f.probation_months,
                'brutto', NULLIF(f.brutto, 0), 'hourly_wage', f.hourly_wage, 'wage', f.wage,
                'job_title', f.job_title, 'department', f.department, 'notice_period', f.notice_period,
                'warning_count', f.warning_count, 'salutation', f.salutation,
                'year', date_part('year', f.receipt)::int,
                'company_city', (SELECT address_city FROM defaults LIMIT 1),
                'signer_name', (SELECT s.name FROM employee s, p WHERE s.login = p.login)
            )
        ) AS result
        FROM f
    SQL, [':employee_id' => $employeeId, ':login' => hrActorLogin(), ':receipt' => $receipt]);
    $result = $row ? json_decode($row['result'], true) : null;
    if (!$result || ($employeeId > 0 && empty($result['employee_id']))) throw new ApiError('EMPLOYEE_NOT_FOUND', 'Mitarbeiter nicht gefunden');
    $result['values'] += $result['values_more'];
    unset($result['values_more']);
    return $result;
}

/**
 * Bausteine ersetzen — als Baustein des Editors
 * (<span data-placeholder="key">Bezeichnung</span>) und als <%key%>.
 *
 * Fehlt die Angabe in den Stammdaten, bleibt [Bezeichnung] stehen, damit die
 * Lücke vor dem Drucken auffällt (Ausnahme: HR_OPTIONAL_PLACEHOLDERS).
 * Bausteine aus $keep (Eingabefelder der Vorlage) bleiben unverändert — sie
 * füllt die Oberfläche. Alle übrigen unbekannten Bausteine entfallen.
 */
function hrFillPlaceholders(string $text, array $values, array $keep = []): string {
    return preg_replace_callback(
        '/<span[^>]*data-placeholder="([^"]*)"[^>]*>(.*?)<\/span>|(?:<|&lt;)%([a-z0-9_]+)%(?:>|&gt;)/su',
        function ($m) use ($values, $keep) {
            $key = $m[1] !== '' ? $m[1] : ($m[3] ?? '');
            if (in_array($key, $keep, true)) return $m[0];
            if (!array_key_exists($key, $values) || (!is_scalar($values[$key]) && $values[$key] !== null)) return '';
            $value = (string)$values[$key];
            if ($value === '') {
                if (in_array($key, HR_OPTIONAL_PLACEHOLDERS, true)) return '';
                $label = trim(strip_tags($m[2] ?? ''));
                return '[' . ($label !== '' ? $label : $key) . ']';
            }
            return htmlspecialchars($value, ENT_NOQUOTES);
        },
        $text
    );
}

/**
 * Liste der Bausteine für den Vorlageneditor (Schlüssel in der Reihenfolge
 * von hrLetterValues).
 *
 * @testdata {}
 */
function getPersonnelPlaceholders($data) {
    hrPersonnelPermit();
    $result = hrLetterValues(DbhCompany::begin(), 0);
    resultInfo(true, '', ['results' => array_keys($result['values'])]);
}

/**
 * Entwurf eines Personalschreibens: Vorlage mit eingesetzten Stammdaten des
 * Mitarbeiters und den Eingabefeldern der Vorlage. Die Oberfläche zeigt die
 * Felder als Formular und setzt die Eingaben in den Text ein.
 *
 * Vorgabewerte der Felder, die mit „=" beginnen, verweisen auf eine
 * Stammdaten-Angabe (raw in hrLetterValues) und kommen aufgelöst zurück.
 *
 * @param int    $data['employee_id']  Mitarbeiter
 * @param int    $data['template_id']  Firmenvorlage (optional)
 * @param string $data['default_key']  Mitgelieferte Vorlage (optional)
 * @param string $data['receipt_date'] Zugang der Kündigung (YYYY-MM-DD, optional) — Grundlage der Kündigungsfrist
 * @testdata {"employee_id": 861, "default_key": "warning_late"}
 */
function getPersonnelLetterDraft($data) {
    hrPersonnelPermit();
    $db = DbhCompany::begin();
    $receipt = (string)($data['receipt_date'] ?? '');
    $result  = hrLetterValues($db, intval($data['employee_id'] ?? 0), preg_match('/^\d{4}-\d{2}-\d{2}$/', $receipt) ? $receipt : '');
    $values  = $result['values'];
    $raw     = $result['raw'];
    $tpl = $db->getOne(<<<SQL
        WITH p AS (SELECT NULLIF(:template_id::int, 0) AS template_id, NULLIF(:default_key, '') AS default_key)
        SELECT t.category, t.name, t.subject, t.body, t.signature_mode, t.receipt, t.fields
        FROM hr_document_templates t, p WHERE t.id = p.template_id
        UNION ALL
        SELECT d.category, d.name, d.subject, d.body, d.signature_mode, d.receipt, d.fields
        FROM hr_document_template_defaults d, p WHERE p.template_id IS NULL AND d.key = p.default_key
        LIMIT 1
    SQL, [':template_id' => intval($data['template_id'] ?? 0), ':default_key' => (string)($data['default_key'] ?? '')]);
    if (!$tpl) throw new ApiError('TEMPLATE_NOT_FOUND', 'Vorlage nicht gefunden');

    $fields = json_decode((string)($tpl['fields'] ?? '[]'), true) ?: [];
    $keep   = array_column($fields, 'key');
    foreach ($fields as &$field) {
        $default = $field['default'] ?? null;
        if (is_string($default) && str_starts_with($default, '=')) $default = $raw[substr($default, 1)] ?? null;
        $field['default'] = $default;
        if (isset($field['text'])) $field['text'] = hrFillPlaceholders((string)$field['text'], $values, $keep);
        foreach ($field['options'] ?? [] as $i => $option) {
            if (isset($option['text'])) $field['options'][$i]['text'] = hrFillPlaceholders((string)$option['text'], $values, $keep);
        }
    }
    unset($field);

    resultInfo(true, '', ['results' => [
        'category'       => $tpl['category'],
        'title'          => $tpl['name'],
        'subject'        => strip_tags(hrFillPlaceholders((string)$tpl['subject'], $values)),
        'body'           => hrFillPlaceholders((string)$tpl['body'], $values, $keep),
        'signature_mode' => $tpl['signature_mode'],
        'receipt'        => !empty($tpl['receipt']),
        'fields'         => $fields,
        'raw'            => $raw,
        'date'           => date('Y-m-d'),
        'address_missing' => $values['street'] === '' || $values['city'] === '',
        'salutation_missing' => $values['salutation'] === '',
    ]]);
}

/**
 * Personalschreiben als PDF rendern (Vorlage hr_document.tex im Vorlagensatz
 * der Firma, sonst die Master-Vorlage).
 *
 * @param array $letter  subject, body, date, signature_mode, receipt
 * @param bool  $preview Aufdruck VORSCHAU
 * @return string PDF-Inhalt
 */
function hrLetterRenderPdf($db, array $result, array $letter, bool $preview): string {
    $values = $result['values'];
    $date = !empty($letter['date']) && strtotime($letter['date']) ? date('d.m.Y', strtotime($letter['date'])) : date('d.m.Y');
    $mode = (string)($letter['signature_mode'] ?? '');
    $mode = in_array($mode, ['contract', 'certificate'], true) ? $mode : 'letter';
    $variables = [
        'language_code'    => 'DE',
        'currency'         => 'EUR',
        'media'            => 'printer',
        'employee_company' => $values['company'],
        'template_meta'    => ['language' => ['template_code' => 'DE'], 'formname' => 'hr_document'],
        'formname'         => 'hr_document',
        'letter_date'      => $date,
        'subject'          => strip_tags(hrFillPlaceholders((string)($letter['subject'] ?? ''), $values)),
        'body'             => hrFillPlaceholders((string)($letter['body'] ?? ''), $values),
        'name'             => trim($values['salutation'] . ' ' . $values['full_name']),
        'street'           => $values['street'],
        'zipcode'          => $values['zipcode'],
        'city'             => $values['city'],
        'country'          => $values['country'],
        'personnel_number' => $values['personnel_number'],
        'signer_name'      => $values['signer_name'],
        'company'          => $values['company'],
        'company_city'     => $values['company_city'],
        'full_name'        => $values['full_name'],
        'contract'         => $mode === 'contract' ? '1' : '',
        'certificate'      => $mode === 'certificate' ? '1' : '',
        'letter_mode'      => $mode === 'letter' ? '1' : '',
        'window'           => $mode === 'letter' ? '1' : '',
        'receipt'          => !empty($letter['receipt']) ? '1' : '',
        'preview'          => $preview ? '1' : '',
    ];

    $templateSet = $result['template_set'] ?? null;
    if (!$templateSet || resolveTemplateDir($templateSet) === false) {
        $templateSet = getTemplateSet($db);
    }
    $templateDir = getTemplateDir($templateSet);
    $source = null;
    foreach ([$templateDir . '/hr_document.tex', PRINT_MASTER_BASE . '/RB/hr_document.tex'] as $file) {
        if (is_file($file)) { $source = file_get_contents($file); break; }
    }
    if ($source === null) throw new ApiError('TEMPLATE_NOT_FOUND', 'Keine Vorlage für Personalschreiben (hr_document.tex) gefunden');

    $engine = new LaTeXTemplateEngine($templateDir);
    $engine->setVariables($variables);
    $latex = $engine->parseString($source);
    if ($latex === false) throw new ApiError('PDF_ERROR', 'PDF konnte nicht erzeugt werden: ' . $engine->getError());
    $pdfPath = $engine->compile($latex);
    if ($pdfPath === false) throw new ApiError('PDF_ERROR', 'PDF konnte nicht erzeugt werden: ' . $engine->getError());
    $pdf = file_get_contents($pdfPath);
    $engine->cleanup($pdfPath);
    return $pdf;
}

/**
 * Vorschau eines Personalschreibens als PDF (wird nicht gespeichert).
 *
 * @param int   $data['employee_id'] Mitarbeiter
 * @param array $data['letter']      subject, body, date, signature_mode, receipt
 * @testdata {"employee_id": 861, "letter": {"subject": "Abmahnung", "body": "<p>Sehr geehrter Herr Mustermann,</p><p>…</p>", "signature_mode": "letter", "receipt": true}}
 */
function getPersonnelLetterPdf($data) {
    hrPersonnelPermit();
    $db = DbhCompany::begin();
    $letter = is_array($data['letter'] ?? null) ? $data['letter'] : [];
    $pdf = hrLetterRenderPdf($db, hrLetterValues($db, intval($data['employee_id'] ?? 0)), $letter, true);
    resultInfo(true, '', ['results' => ['pdf' => base64_encode($pdf), 'filename' => 'Vorschau.pdf']]);
}

/**
 * Personalschreiben erzeugen und in der Personalakte ablegen: das PDF als
 * Datei, Betreff und Text in der Dokumentzeile (für spätere Nachvollziehbarkeit).
 *
 * Mit apply übernimmt das Schreiben Angaben in die Stammdaten — eine Vorlage
 * kennzeichnet solche Eingabefelder mit „sets" (z. B. das Beendigungsdatum
 * einer Kündigung als Austrittsdatum).
 *
 * @param int    $data['employee_id'] Mitarbeiter
 * @param string $data['category']    Ablagefach
 * @param string $data['title']       Bezeichnung in der Akte
 * @param array  $data['letter']      subject, body, date, signature_mode, receipt
 * @param array  $data['apply']       Stammdaten, die mitgeschrieben werden (optional)
 * @testdata {"employee_id": 861, "category": "warning", "title": "Abmahnung", "letter": {"subject": "Abmahnung", "body": "<p>…</p>", "date": "2026-11-17", "signature_mode": "letter", "receipt": true}}
 */
function savePersonnelLetter($data) {
    hrPersonnelPermit();
    $db = DbhCompany::begin();
    $employeeId = intval($data['employee_id'] ?? 0);
    $category   = trim((string)($data['category'] ?? ''));
    $title      = trim((string)($data['title'] ?? ''));
    $letter     = is_array($data['letter'] ?? null) ? $data['letter'] : [];
    $apply      = is_array($data['apply'] ?? null) ? array_intersect_key($data['apply'], HR_DATA_FIELDS) : [];
    if ($category === '' || $title === '') throw new ApiError('VALIDATION_ERROR', 'Ablagefach und Bezeichnung sind erforderlich');

    $result = hrLetterValues($db, $employeeId);
    $values = $result['values'];
    $pdf    = hrLetterRenderPdf($db, $result, $letter, false);
    $stem   = trim(preg_replace('/[^A-Za-z0-9_-]+/', '_', ReportPdf::de($title)), '_') ?: 'schreiben';
    $name   = hrStoreFile($employeeId, $stem, 'pdf', $pdf);
    $date   = !empty($letter['date']) && strtotime($letter['date']) ? date('Y-m-d', strtotime($letter['date'])) : date('Y-m-d');
    try {
        $row = hrInsertDocument($db, [
            ':employee_id' => $employeeId, ':category' => $category, ':title' => $title,
            ':filename' => $name, ':original_name' => $name, ':filesize' => strlen($pdf),
            ':doc_date' => $date, ':doc_year' => '', ':notes' => '',
            ':subject' => strip_tags(hrFillPlaceholders((string)($letter['subject'] ?? ''), $values)),
            ':body' => hrFillPlaceholders((string)($letter['body'] ?? ''), $values),
        ]);
        if ($apply) hrSaveData($db, $employeeId, $apply);
    } catch (Throwable $e) {
        @unlink(hrPersonnelDir($employeeId) . '/' . $name);
        throw $e;
    }
    resultInfo(true, 'SAVED', ['results' => ['document' => $row, 'pdf' => base64_encode($pdf), 'filename' => $name]]);
}
