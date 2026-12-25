<?php
// backend/api/oserp_config/phone_forwarding.php
//
// Firmenkonfiguration → Telefon: zeitgesteuerte Rufweiterleitung und
// Einstellungen je Leitung (Klingeldauer, Ansagetext, klingelnde Telefone,
// Anrufbeantworter). Die Regeln stehen in phone_forwarding, die Leitungen in
// phone_line; was gerade gilt, entscheidet die Datenbank (CallLine) — dieselbe
// Abfrage stellt die Telefonanlage bei jedem eingehenden Anruf.
//
// Anrufbeantworter: Ist er an einer Leitung eingeschaltet, braucht die
// Telefonanlage ein Postfach dafür. OpensourceERP legt es über das Asterisk
// Manager Interface in der voicemail.conf an (Abschnitt [oserp], Name aus
// phone_line_mailbox) — Asterisk ändert seine Datei selbst, deshalb braucht es
// weder root noch Schreibrechte des Webservers. PIN und E-Mail-Adresse stehen
// nur dort; die PIN verlässt die Telefonanlage nie.

require_once __DIR__.'/../lib/asterisk_ami.php';
require_once __DIR__.'/phone_setup.php';  // phoneSetupUser(), phoneSetupPending()

/** Datei und Abschnitt, in dem OpensourceERP die Postfächer der Leitungen führt */
const PHONE_VOICEMAIL_FILE = 'voicemail.conf';
const PHONE_VOICEMAIL_CONTEXT = 'oserp';

/**
 * Lädt die Weiterleitungsregeln, die bekannten Leitungen mit Klingeldauer,
 * Ansagetext, klingelnden Telefonen, Anrufbeantworter und gerade geltender
 * Weiterleitung sowie Mobilnummer und E-Mail-Adresse der Firma als Vorschlag
 *
 * Leitungen sind die Namen, unter denen die Telefonanlage eingehende Anrufe
 * meldet (crmti_dst), ergänzt um die in Regeln genannten. mailbox ist der
 * Name des Postfachs der Leitung in der Telefonanlage, auch bei
 * ausgeschaltetem Anrufbeantworter. holiday_today nennt den heutigen
 * Feiertag, holiday_today_key dessen Schlüssel zum Übersetzen (leer bei
 * eigenen Tagen der Firma).
 *
 * @param array $data (keine Parameter benötigt)
 * @testdata {}
 */
function getPhoneForwardings($data) {
    $db = DbhCompany::begin();
    $row = $db->getOne(
        "WITH lines AS (
             SELECT DISTINCT ON (lower(name)) name
               FROM (
                     SELECT crmti_dst AS name FROM crmti
                      WHERE crmti_direction = 'E' AND crmti_init_time > now() - interval '1 year'
                     UNION ALL
                     SELECT line FROM phone_forwarding
                     UNION ALL
                     SELECT line FROM phone_line
                    ) n
              WHERE COALESCE(name, '') <> ''
              ORDER BY lower(name), name
         ),
         -- Leere Leitung: prüft Regeln für alle Leitungen auch ohne bekannte Leitung
         current AS (
             SELECT l.name, c.id, c.description, c.target_number, c.mode, c.delay_seconds
               FROM (SELECT name FROM lines UNION ALL SELECT '') l
              CROSS JOIN LATERAL phone_forwarding_current(l.name) c
         )
         SELECT json_build_object(
             'rules', (
                 SELECT COALESCE(json_agg(r ORDER BY r.position), '[]'::json)
                   FROM (
                         SELECT f.id, f.description, f.line, f.weekdays, f.holidays,
                                to_char(f.time_from, 'HH24:MI') AS time_from,
                                to_char(f.time_to, 'HH24:MI') AS time_to,
                                f.valid_from, f.valid_until, f.target_number, f.mode, f.delay_seconds, f.active,
                                EXISTS (SELECT 1 FROM current c WHERE c.id = f.id) AS active_now,
                                row_number() OVER (ORDER BY (f.valid_from IS NULL AND f.valid_until IS NULL), (COALESCE(f.line, '') = ''), f.id) AS position
                           FROM phone_forwarding f
                        ) r
             ),
             'lines', (
                 SELECT COALESCE(json_agg(json_build_object(
                            'name', l.name,
                            'ring_seconds', p.ring_seconds,
                            'announcement', p.announcement,
                            'devices', p.devices,
                            'voicemail', COALESCE(p.voicemail, false),
                            'voicemail_email', p.voicemail_email,
                            'mailbox', phone_line_mailbox(l.name),
                            'forwarding', (SELECT row_to_json(c) FROM current c WHERE c.name = l.name)
                        ) ORDER BY lower(l.name)), '[]'::json)
                   FROM lines l
                   LEFT JOIN phone_line p ON lower(p.line) = lower(l.name)
             ),
             'default_number', (SELECT value FROM defaults_oserp WHERE key = 'crmti_mobile_number'),
             'default_email', (SELECT NULLIF(btrim(value), '') FROM defaults_oserp WHERE key = 'email_address'),
             'holiday_today', holiday_name(CURRENT_DATE),
             'holiday_today_key', (SELECT h.key FROM holidays(CURRENT_DATE, CURRENT_DATE) h ORDER BY h.legal DESC, h.name LIMIT 1)
         ) AS overview"
    );
    resultInfo(true, '', json_decode($row['overview'], true));
}

/**
 * Speichert eine Weiterleitungsregel (ohne id: neue Regel)
 *
 * Eine Regel braucht mindestens einen Wochentag oder „Feiertage". Mit
 * „Feiertage" gilt sie zusätzlich an jedem Feiertag der Firma
 * (Firmenkonfiguration → Telefon → Feiertage), auch wenn dessen Wochentag
 * nicht gewählt ist.
 *
 * @param int    $data['id'] Regel; leer = neu
 * @param string $data['description'] Bezeichnung
 * @param string $data['line'] Leitung; leer = alle Leitungen
 * @param int[]  $data['weekdays'] Wochentage, 1 = Montag … 7 = Sonntag; leer nur zusammen mit holidays
 * @param bool   $data['holidays'] Gilt außerdem an Feiertagen; fehlt die Angabe, bleibt der gespeicherte Wert
 * @param string $data['time_from'] Beginn HH:MM; leer = ganztägig
 * @param string $data['time_to'] Ende HH:MM; vor dem Beginn = bis zum nächsten Morgen
 * @param string $data['valid_from'] Erster Tag JJJJ-MM-TT; leer = ohne Beginn
 * @param string $data['valid_until'] Letzter Tag JJJJ-MM-TT; leer = ohne Ende
 * @param string $data['target_number'] Zielrufnummer
 * @param string $data['mode'] immediate, parallel oder no_answer
 * @param int    $data['delay_seconds'] Sekunden bis zur Weiterleitung bei no_answer
 * @param bool   $data['active'] Regel eingeschaltet
 * @testdata {"description": "Feierabend", "line": "", "weekdays": [1,2,3,4,5], "holidays": true, "time_from": "18:00", "time_to": "07:00", "valid_from": "", "valid_until": "", "target_number": "0170 1234567", "mode": "immediate", "delay_seconds": 20, "active": false}
 */
function savePhoneForwarding($data) {
    $db = DbhCompany::begin();
    $result = $db->getOne(
        "WITH d AS (
             SELECT x.id,
                    NULLIF(btrim(x.description), '') AS description,
                    NULLIF(btrim(x.line), '') AS line,
                    COALESCE(x.weekdays, '{1,2,3,4,5,6,7}') AS weekdays,
                    x.holidays,
                    CAST(NULLIF(x.time_from, '') AS time) AS time_from,
                    CAST(NULLIF(x.time_to, '') AS time) AS time_to,
                    CAST(NULLIF(x.valid_from, '') AS date) AS valid_from,
                    CAST(NULLIF(x.valid_until, '') AS date) AS valid_until,
                    btrim(x.target_number) AS target_number,
                    COALESCE(NULLIF(x.mode, ''), 'immediate') AS mode,
                    COALESCE(x.delay_seconds, 20) AS delay_seconds,
                    COALESCE(x.active, true) AS active
               FROM jsonb_to_record(CAST(:rule AS jsonb)) AS x(
                    id integer, description text, line text, weekdays integer[], holidays boolean,
                    time_from text, time_to text, valid_from text, valid_until text,
                    target_number text, mode text, delay_seconds integer, active boolean)
         ),
         -- Ohne Angabe zu den Feiertagen bleibt, was an der Regel gespeichert ist
         checked AS (
             SELECT d.*, COALESCE(d.holidays, f.holidays, false) AS holidays_new,
                    (d.id IS NULL OR f.id IS NOT NULL) AS found
               FROM d
               LEFT JOIN phone_forwarding f ON f.id = d.id
         ),
         valid AS (
             SELECT c.*
               FROM checked c
              WHERE c.found
                AND c.weekdays <@ CAST('{1,2,3,4,5,6,7}' AS integer[])
                AND (cardinality(c.weekdays) > 0 OR c.holidays_new)
         ),
         updated AS (
             UPDATE phone_forwarding f
                SET description = v.description, line = v.line, weekdays = v.weekdays, holidays = v.holidays_new,
                    time_from = v.time_from, time_to = v.time_to,
                    valid_from = v.valid_from, valid_until = v.valid_until,
                    target_number = v.target_number, mode = v.mode,
                    delay_seconds = v.delay_seconds, active = v.active, mtime = now()
               FROM valid v
              WHERE f.id = v.id
          RETURNING f.id
         ),
         inserted AS (
             INSERT INTO phone_forwarding (description, line, weekdays, holidays, time_from, time_to, valid_from, valid_until, target_number, mode, delay_seconds, active)
             SELECT v.description, v.line, v.weekdays, v.holidays_new, v.time_from, v.time_to, v.valid_from, v.valid_until, v.target_number, v.mode, v.delay_seconds, v.active
               FROM valid v
              WHERE v.id IS NULL
          RETURNING id
         )
         SELECT (SELECT c.found FROM checked c) AS found,
                (SELECT id FROM updated UNION ALL SELECT id FROM inserted) AS id",
        [':rule' => json_encode([
            'id'            => empty($data['id']) ? null : (int) $data['id'],
            'description'   => $data['description'] ?? '',
            'line'          => $data['line'] ?? '',
            'weekdays'      => array_values(array_map('intval', (array) ($data['weekdays'] ?? [1, 2, 3, 4, 5, 6, 7]))),
            'holidays'      => isset($data['holidays']) ? filter_var($data['holidays'], FILTER_VALIDATE_BOOLEAN) : null,
            'time_from'     => $data['time_from'] ?? '',
            'time_to'       => $data['time_to'] ?? '',
            'valid_from'    => $data['valid_from'] ?? '',
            'valid_until'   => $data['valid_until'] ?? '',
            'target_number' => $data['target_number'] ?? '',
            'mode'          => $data['mode'] ?? '',
            'delay_seconds' => isset($data['delay_seconds']) ? (int) $data['delay_seconds'] : null,
            'active'        => !isset($data['active']) || filter_var($data['active'], FILTER_VALIDATE_BOOLEAN),
        ])]
    );

    if (!$result['found']) {
        resultInfo(false, 'NOT_FOUND', 'Weiterleitungsregel nicht gefunden');
        return;
    }
    if (!$result['id']) {
        resultInfo(false, 'VALIDATION_ERROR', 'Die Regel braucht mindestens einen Wochentag (1 bis 7) oder „Feiertage"');
        return;
    }
    resultInfo(true, '', ['id' => $result['id']]);
}

/**
 * Löscht eine Weiterleitungsregel
 *
 * @param int $data['id'] Regel
 * @testdata {"id": 0}
 */
function deletePhoneForwarding($data) {
    if (empty($data['id'])) {
        resultInfo(false, 'VALIDATION_ERROR', 'ID ist erforderlich');
        return;
    }

    $db = DbhCompany::begin();
    $db->execute("DELETE FROM phone_forwarding WHERE id = :id", [':id' => (int) $data['id']]);
    resultInfo(true, '');
}

/**
 * Speichert Klingeldauer, Ansagetext, klingelnde Telefone und Anrufbeantworter einer Leitung
 *
 * Leere Angaben löschen den Wert; dann gilt wieder, was im Wählplan der
 * Telefonanlage steht.
 *
 * Mit eingeschaltetem Anrufbeantworter wird zuerst das Postfach der Leitung in
 * der Telefonanlage angelegt bzw. abgeglichen; erst wenn es dort steht, wird
 * gespeichert. Beim Ausschalten wird gespeichert und das Postfach danach
 * entfernt. payload.warning nennt, was trotz Speichern offen blieb:
 * VOICEMAIL_SETUP_OUTDATED (der Wählplan der Telefonanlage kennt den
 * Anrufbeantworter noch nicht — Einrichtung am Server erneuern) oder
 * VOICEMAIL_CLEANUP_FAILED (das alte Postfach ließ sich nicht entfernen).
 *
 * @param string   $data['line'] Leitung, wie getPhoneForwardings sie nennt
 * @param int      $data['ring_seconds'] Klingeldauer in Sekunden; leer = wie im Wählplan (mit Anrufbeantworter 30)
 * @param string   $data['announcement'] Ansagetext, höchstens 600 Zeichen, {name} = Name des Anrufers; leer = Ansage aus dem Wählplan
 * @param string[] $data['devices'] Telefone, die klingeln (Namen der SIP-Zugänge); leer = wie im Wählplan
 * @param bool     $data['voicemail'] Anrufbeantworter der Leitung eingeschaltet; verlangt Ansagetext und E-Mail-Adresse.
 *                                    Fehlt die Angabe, bleiben Anrufbeantworter und Adresse, wie sie gespeichert sind
 *                                    (ein eingeschalteter verlangt auch dann seinen Ansagetext)
 * @param string   $data['voicemail_email'] Adresse, an die der Anrufbeantworter die Nachrichten schickt
 * @testdata {"line": "Testleitung", "ring_seconds": 30, "announcement": "Guten Tag {name}. Bitte sprechen Sie nach dem Signalton.", "devices": ["test_fon"], "voicemail": false, "voicemail_email": ""}
 */
function savePhoneLine($data) {
    $line = trim((string) ($data['line'] ?? ''));
    $ring_seconds = trim((string) ($data['ring_seconds'] ?? ''));
    $announcement = trim((string) ($data['announcement'] ?? ''));
    // Eine noch geladene ältere Oberfläche kennt den Anrufbeantworter nicht: Sie darf ihn nicht ausschalten
    $keep_voicemail = !array_key_exists('voicemail', (array) $data);
    $voicemail = !$keep_voicemail && filter_var($data['voicemail'], FILTER_VALIDATE_BOOLEAN);
    $email = trim((string) ($data['voicemail_email'] ?? ''));

    // Die Adresse steht später wörtlich in der voicemail.conf: dort trennen , und | die Felder.
    // Bei ausgeschaltetem Anrufbeantworter wird eine unbrauchbare Adresse nicht gespeichert.
    if (!preg_match('/^[A-Za-z0-9._%+-]{1,64}@[A-Za-z0-9.-]{1,100}\.[A-Za-z]{2,24}$/', $email)) $email = '';

    // Der Ansagetext reist bei jedem Anruf mit den übrigen Einstellungen zur Telefonanlage;
    // ein überlanger Text verdrängte dort, was nach ihm kommt (Telefone, Postfach)
    $invalid = $line === ''
        || ($ring_seconds !== '' && (!ctype_digit($ring_seconds) || (int) $ring_seconds < 5 || (int) $ring_seconds > 300))
        || mb_strlen($announcement) > 600
        || ($voicemail && ($email === '' || $announcement === ''));
    if ($invalid) {
        resultInfo(false, 'VALIDATION_ERROR', 'Angaben zur Leitung sind unvollständig oder ungültig');
        return;
    }

    $db = DbhCompany::begin();

    $lock = phoneLineLock();

    // Erst prüfen, ob die Telefonanlage den Anrufbeantworter überhaupt kann
    $socket = null;
    $sync = ['warning' => null];
    if ($voicemail) {
        [$socket, $code] = phoneSystemConnect($db);
        if ($socket) {
            $sync = phoneVoicemailPrepare($socket, $line);
            $code = $sync['error'];
        }
        if ($code !== null) {
            if ($socket) asteriskAmiClose($socket);
            resultInfo(false, $code, phoneVoicemailMessage($code));
            return;
        }
    }

    $db->beginTransaction();
    try {
        // Eine Leitung heißt überall gleich, egal in welcher Schreibweise sie ankommt
        $saved = $db->getOne(
            "WITH i AS (
                 SELECT CAST(:line AS text) AS line,
                        CAST(NULLIF(:ring_seconds, '') AS integer) AS ring_seconds,
                        NULLIF(:announcement, '') AS announcement,
                        -- Ohne Namen ergibt array_agg NULL: dann gilt wieder der Wählplan
                        (SELECT array_agg(d.name ORDER BY d.position)
                           FROM json_array_elements_text(CAST(:devices AS json)) WITH ORDINALITY AS d(name, position)
                          WHERE d.name ~ '^[A-Za-z0-9_-]{1,40}$') AS devices,
                        CAST(:voicemail AS boolean) AS voicemail,
                        NULLIF(:voicemail_email, '') AS voicemail_email,
                        CAST(:keep_voicemail AS boolean) AS keep_voicemail
             ),
             old AS (
                 SELECT p.line, p.voicemail, p.voicemail_email
                   FROM phone_line p, i
                  WHERE lower(p.line) = lower(i.line)
                  ORDER BY (p.line = i.line) DESC
                  LIMIT 1
             ),
             saved AS (
                 INSERT INTO phone_line (line, ring_seconds, announcement, devices, voicemail, voicemail_email)
                 SELECT COALESCE((SELECT o.line FROM old o), i.line), i.ring_seconds, i.announcement, i.devices,
                        CASE WHEN i.keep_voicemail THEN COALESCE((SELECT o.voicemail FROM old o), false) ELSE i.voicemail END,
                        CASE WHEN i.keep_voicemail THEN (SELECT o.voicemail_email FROM old o) ELSE i.voicemail_email END
                   FROM i
                  -- Bleibt der Anrufbeantworter eingeschaltet, braucht er weiter seinen Ansagetext
                  WHERE NOT (i.keep_voicemail AND i.announcement IS NULL AND COALESCE((SELECT o.voicemail FROM old o), false))
                 ON CONFLICT (line) DO UPDATE
                    SET ring_seconds = EXCLUDED.ring_seconds, announcement = EXCLUDED.announcement,
                        devices = EXCLUDED.devices, voicemail = EXCLUDED.voicemail,
                        voicemail_email = EXCLUDED.voicemail_email, mtime = now()
              RETURNING line
             )
             SELECT phone_line_mailbox(s.line) AS mailbox,
                    COALESCE((SELECT o.voicemail FROM old o), false) AS was_voicemail
               FROM saved s",
            [
                ':line'            => $line,
                ':ring_seconds'    => $ring_seconds,
                ':announcement'    => $announcement,
                ':devices'         => json_encode(array_values(array_unique(array_map('strval', (array) ($data['devices'] ?? []))))),
                ':voicemail'       => $voicemail,
                ':voicemail_email' => $email,
                ':keep_voicemail'  => $keep_voicemail,
            ]
        );

        if (!$saved) {
            // Nichts gespeichert: Der Anrufbeantworter der Leitung ist eingeschaltet, der Ansagetext kam leer an
            $db->rollBack();
            resultInfo(false, 'VALIDATION_ERROR', 'Angaben zur Leitung sind unvollständig oder ungültig');
            return;
        }

        if ($voicemail) {
            $code = phoneVoicemailWrite($socket, $sync, $saved['mailbox'], $line, $email);
            asteriskAmiClose($socket);
            $socket = null;
            if ($code !== null) {
                $db->rollBack();
                resultInfo(false, $code, phoneVoicemailMessage($code));
                return;
            }
        }
        $db->commit();
    } catch (Throwable $e) {
        if ($socket) asteriskAmiClose($socket);
        if ($db->getPDO()->inTransaction()) $db->rollBack();
        throw $e;
    }

    $warning = $sync['warning'];
    if (!$keep_voicemail && !$voicemail && $saved['was_voicemail'] && !phoneVoicemailRemove($db, $saved['mailbox'])) {
        $warning = 'VOICEMAIL_CLEANUP_FAILED';
    }
    resultInfo(true, '', ['warning' => $warning]);
}

/**
 * Sperrt Änderungen an Leitungen und ihren Postfächern für andere Aufrufe
 *
 * Immer nur eine Änderung zugleich: Zwei gleichzeitige Aufrufe würden sich
 * sonst in der voicemail.conf überschreiben. Wer die Sperre hält, behält den
 * Rückgabewert in einer Variablen; sie endet, sobald diese verfällt.
 *
 * @return resource|false
 */
function phoneLineLock() {
    $lock = fopen(sys_get_temp_dir() . '/oserp-phone-line.lock', 'c');
    if ($lock) flock($lock, LOCK_EX);
    return $lock;
}

/**
 * Prüft, ob die Telefonanlage erreichbar ist und die Einstellungen abfragt
 *
 * Fragt Asterisk über das Manager Interface: Gibt es die Abfragefunktion
 * ODBC_CALLLINE, welche Leitungen rufen im Wählplan oserp-klingeln auf (nur
 * für sie gelten die Einstellungen), welche Telefone stehen dort als Vorgabe,
 * welche Leitungen sprechen den Ansagetext in ihrem eigenen Wählplan (sie
 * haben dort ihren Anrufbeantworter), gibt es die Kontexte für Leitungen und
 * Telefone ohne eigenen Eintrag im Wählplan, und kann die Telefonanlage den
 * Anrufbeantworter aus OpensourceERP?
 *
 * voicemail_problems nennt, was dem Anrufbeantworter fehlt: macro und query =
 * Einrichtung am Server veraltet (install/asterisk/weiterleitung-einrichten.sh
 * erneut ausführen), module = der Telefonanlage fehlt VoiceMail() oder AGI()
 * (Module app_voicemail, res_agi), config = voicemail.conf fehlt oder ist für
 * den AMI-Benutzer nicht lesbar. mailboxes sind die Postfächer, die es im
 * Abschnitt [oserp] gibt. setup_pending sagt, ob am Server etwas einzurichten
 * ist (true auch nach einem Update, das den Wählplan erneuert; null = nicht
 * feststellbar), setup_user ist der Benutzer am Server, den die Oberfläche
 * dafür vorschlägt (setupPhoneSystem).
 *
 * @param array $data (keine Parameter benötigt)
 * @testdata {}
 */
function getPhoneSystemStatus($data) {
    $db = DbhCompany::begin();
    $access = phoneSystemAccess($db);

    $status = [
        'configured' => $access['configured'], 'reachable' => false, 'authenticated' => false, 'function_ready' => false,
        'connected_lines' => [], 'announcement_lines' => [], 'line_devices' => (object) [], 'generic_ready' => false,
        'voicemail_ready' => false, 'voicemail_problems' => [], 'mailboxes' => [],
        'setup_user' => phoneSetupUser(), 'setup_pending' => phoneSetupPending(),
    ];
    if (!$status['configured']) {
        resultInfo(true, '', $status);
        return;
    }

    $ami = asteriskAmiOpen($access['host'], $access['secret']);
    $status['reachable'] = $ami['reachable'];
    $status['authenticated'] = $ami['authenticated'];
    if (!$ami['socket']) {
        resultInfo(true, '', $status);
        return;
    }

    // Unbekanntes meldet Asterisk in der letzten Zeile mit „Command '…' failed."
    $function = asteriskAmiCommand($ami['socket'], 'core show function ODBC_CALLLINE');
    $status['function_ready'] = $function && !preg_match("/^Command '.*' failed\.$/", end($function));

    $dialplan = phoneSystemDialplan(asteriskAmiCommand($ami['socket'], 'dialplan show'));
    $status['connected_lines'] = $dialplan['connected_lines'];
    $status['announcement_lines'] = $dialplan['announcement_lines'];
    // Leer als {} statt [] ausliefern
    $status['line_devices'] = (object) $dialplan['line_devices'];
    $status['generic_ready'] = $dialplan['generic_ready'];

    $voicemail = phoneVoicemailState($ami['socket'], $dialplan['voicemail_macro']);
    asteriskAmiClose($ami['socket']);

    $status['voicemail_problems'] = $voicemail['problems'];
    $status['voicemail_ready'] = !$voicemail['problems'];
    $status['mailboxes'] = array_keys($voicemail['mailboxes']);

    resultInfo(true, '', $status);
}

/**
 * Zugang zur Telefonanlage aus der Firmenkonfiguration (wie Click-to-Call)
 *
 * @param DbhCompany $db
 * @return array configured, host, secret
 */
function phoneSystemAccess($db) {
    $config = $db->getOne(
        "SELECT (SELECT value FROM defaults_oserp WHERE key = 'ip_asterisk') AS ip_asterisk,
                (SELECT value FROM defaults_oserp WHERE key = 'asterisk_passwd') AS asterisk_passwd"
    );
    $host = trim($config['ip_asterisk'] ?? '');
    $secret = $config['asterisk_passwd'] ?? '';
    return ['configured' => $host !== '' && $secret !== '', 'host' => $host, 'secret' => $secret];
}

/**
 * Öffnet die Verbindung zur Telefonanlage
 *
 * @param DbhCompany $db
 * @return array [Angemeldete AMI-Verbindung oder null, Fehlercode oder null]:
 *               PHONE_CONFIG_MISSING, AMI_CONNECTION_FAILED, AMI_AUTH_FAILED
 */
function phoneSystemConnect($db) {
    $access = phoneSystemAccess($db);
    if (!$access['configured']) return [null, 'PHONE_CONFIG_MISSING'];

    $ami = asteriskAmiOpen($access['host'], $access['secret']);
    if (!$ami['socket']) return [null, $ami['reachable'] ? 'AMI_AUTH_FAILED' : 'AMI_CONNECTION_FAILED'];
    return [$ami['socket'], null];
}

/**
 * Liest aus dem Wählplan, welche Leitungen die Einstellungen aus OpensourceERP nutzen
 *
 * Je Nebenstelle des Wählplans ('name' => 1. …): ruft sie
 * Gosub(oserp-klingeln,~~s~~,1(Leitung,Telefone,Amt,Dauer)) auf, ist die
 * Leitung eingebunden und „Telefone" ihre Vorgabe; nutzt sie danach
 * ${oserp_ansage}, spricht sie den Ansagetext selbst und hat ihren
 * Anrufbeantworter im Wählplan. Der Kontext für neue Leitungen übergibt als
 * Leitung die gewählte Nebenstelle (${EXTEN}). Steht in oserp-klingeln selbst
 * ein VoiceMail(), kennt die Einrichtung den Anrufbeantworter aus OpensourceERP.
 *
 * @param string[] $rows Ausgabe von „dialplan show"
 * @return array connected_lines, announcement_lines, line_devices (Leitung → Telefone), generic_ready, voicemail_macro
 */
function phoneSystemDialplan(array $rows) {
    $result = ['connected_lines' => [], 'announcement_lines' => [], 'line_devices' => [], 'generic_ready' => false, 'voicemail_macro' => false];

    $context = null;
    $line = null;
    foreach ($rows as $row) {
        if (preg_match("/^\[ Context '([^']*)'/", $row, $m)) {
            $context = $m[1];
            $line = null;
        }
        if (preg_match("/^\s*'[^']*'\s+=>/", $row)) $line = null;
        if ($context === 'oserp-klingeln' && strpos($row, 'VoiceMail(') !== false) $result['voicemail_macro'] = true;

        if (preg_match('/Gosub\(oserp-klingeln,[^(]*\(([^,)]+),([^,)]*),/', $row, $m)) {
            if (strpos($m[1], '${') !== false) {
                $result['generic_ready'] = true;
                continue;
            }
            $line = trim($m[1]);
            $result['connected_lines'][] = $line;
            preg_match_all('#(?:^|&)SIP/([A-Za-z0-9_-]+)#', $m[2], $devices);
            $result['line_devices'][$line] = $devices[1];
        }
        if ($line !== null && strpos($row, '${oserp_ansage}') !== false) $result['announcement_lines'][] = $line;
    }
    $result['connected_lines'] = array_values(array_unique($result['connected_lines']));
    $result['announcement_lines'] = array_values(array_unique($result['announcement_lines']));

    return $result;
}

/**
 * Kann die Telefonanlage den Anrufbeantworter aus OpensourceERP, und welche Postfächer gibt es?
 *
 * @param resource $socket Angemeldete AMI-Verbindung
 * @param bool     $macro  Der Wählplan (oserp-klingeln) ruft den Anrufbeantworter auf
 * @return array problems (Teilmenge von macro, query, module, config), mailboxes (Name → Eintrag in [oserp]),
 *               has_context ([oserp] vorhanden), general_from (fromstring aus [general])
 */
function phoneVoicemailState($socket, $macro) {
    $state = ['problems' => [], 'mailboxes' => [], 'has_context' => false, 'general_from' => ''];
    if (!$macro) $state['problems'][] = 'macro';

    // Ohne „exec" zeigt die Telefonanlage nur die Abfrage, die sie stellen würde:
    // liefert sie alle Spalten von CallLine, kommt auch das Postfach an
    $query = implode(' ', asteriskAmiCommand($socket, 'odbc read ODBC_CALLLINE oserp,0'));
    if (!preg_match('/SELECT\s+\*|\bmailbox\b/i', $query)) $state['problems'][] = 'query';

    // Der Wählplan ruft AGI() und VoiceMail() auf; fehlt eine der Anwendungen, bräche der Anruf an der Stelle ab.
    // Unbekanntes meldet Asterisk in der letzten Zeile mit „Command '…' failed."
    foreach (['AGI', 'VoiceMail'] as $application) {
        $output = asteriskAmiCommand($socket, "core show application $application");
        if (!$output || preg_match("/^Command '.*' failed\.$/", end($output))) {
            $state['problems'][] = 'module';
            break;
        }
    }

    $sections = asteriskAmiGetConfig($socket, PHONE_VOICEMAIL_FILE);
    if ($sections === null) {
        $state['problems'][] = 'config';
        return $state;
    }
    foreach ($sections as $section) {
        if (strcasecmp($section['name'], 'general') === 0) {
            foreach ($section['values'] as [$key, $value]) {
                if (strcasecmp($key, 'fromstring') === 0) $state['general_from'] = $value;
            }
        }
        if (strcasecmp($section['name'], PHONE_VOICEMAIL_CONTEXT) !== 0) continue;
        $state['has_context'] = true;
        foreach ($section['values'] as [$key, $value]) $state['mailboxes'][$key] = $value;
    }
    return $state;
}

/**
 * Prüft vor dem Speichern, ob die Leitung einen Anrufbeantworter aus OpensourceERP bekommen kann
 *
 * @param resource $socket Angemeldete AMI-Verbindung
 * @param string   $line   Leitung
 * @return array error (Fehlercode oder null), warning (VOICEMAIL_SETUP_OUTDATED oder null), state (phoneVoicemailState)
 */
function phoneVoicemailPrepare($socket, $line) {
    $dialplan = phoneSystemDialplan(asteriskAmiCommand($socket, 'dialplan show'));
    $state = phoneVoicemailState($socket, $dialplan['voicemail_macro']);
    $result = ['error' => null, 'warning' => null, 'state' => $state];

    // Die Leitung nimmt in ihrem eigenen Wählplan schon Nachrichten auf — ein zweiter Anrufbeantworter käme davor
    if (in_array(mb_strtolower($line), array_map('mb_strtolower', $dialplan['announcement_lines']), true)) {
        $result['error'] = 'VOICEMAIL_IN_DIALPLAN';
    } elseif (array_intersect(['module', 'config'], $state['problems'])) {
        $result['error'] = 'VOICEMAIL_UNAVAILABLE';
    } elseif ($state['problems']) {
        // Postfach anlegen geht, aber der Wählplan ruft es noch nicht auf
        $result['warning'] = 'VOICEMAIL_SETUP_OUTDATED';
    }
    return $result;
}

/**
 * Text für die Postfachzeile: nur Buchstaben, Ziffern, Leerzeichen, Punkt, Binde- und Unterstrich
 *
 * In der voicemail.conf trennen , und | die Felder, ; beginnt einen Kommentar,
 * und den Absender (fromstring) wertet Asterisk als Ausdruck aus — ${…} darin
 * würde ausgeführt. Was nicht in die Liste passt, wird zum Leerzeichen.
 *
 * @param string $text  Name der Leitung oder Absender
 * @param int    $bytes Höchste Länge in Bytes (die Telefonanlage schneidet sonst mitten im Zeichen ab)
 * @return string
 */
function phoneVoicemailLabel($text, $bytes) {
    $label = trim(preg_replace('/\s+/u', ' ', preg_replace('/[^\p{L}\p{N} ._-]+/u', ' ', (string) $text) ?? ''));
    return trim(mb_strcut($label, 0, $bytes, 'UTF-8'));
}

/**
 * Legt das Postfach einer Leitung in der voicemail.conf an oder gleicht es ab und lädt die Postfächer neu
 *
 * Eintrag: PIN, Name der Leitung, E-Mail-Adresse, Optionen. Die Nachricht geht
 * als Anhang an die Adresse und bleibt zusätzlich in der Telefonanlage liegen.
 * Eine vorhandene PIN bleibt — auch eine, die am Telefon geändert wurde —,
 * eine neue wird ausgewürfelt; sie wird nie ausgegeben.
 *
 * @param resource $socket  Angemeldete AMI-Verbindung
 * @param array    $sync    Ergebnis von phoneVoicemailPrepare
 * @param string   $mailbox Name des Postfachs (phone_line_mailbox)
 * @param string   $line    Leitung
 * @param string   $email   Geprüfte E-Mail-Adresse
 * @return string|null Fehlercode (VOICEMAIL_SAVE_FAILED, VOICEMAIL_VERIFY_FAILED) oder null
 */
function phoneVoicemailWrite($socket, array $sync, $mailbox, $line, $email) {
    $state = $sync['state'];
    // Der Name kommt aus der Datenbank; steht hier etwas anderes als erwartet, wird nichts geschrieben
    if (!preg_match('/^[a-z0-9-]{1,60}$/', $mailbox)) return 'VOICEMAIL_SAVE_FAILED';

    $old = $state['mailboxes'][$mailbox] ?? null;
    // Ein „-" vor der PIN heißt in der voicemail.conf: am Telefon nicht änderbar
    $pin = $old !== null && preg_match('/^(-?[0-9]+),/', $old, $m) ? $m[1] : sprintf('%08d', random_int(0, 99999999));

    $name = phoneVoicemailLabel($line, 79);
    if ($name === '') $name = 'Leitung';
    $from = phoneVoicemailLabel($state['general_from'], 50);
    $from = phoneVoicemailLabel(($from !== '' ? $from . ' - ' : '') . $name, 99);
    $entry = "$pin,$name,$email,,attach=yes|delete=no|maxmsg=9999|fromstring=$from";

    if ($old !== $entry) {
        $actions = [];
        if (!$state['has_context']) $actions[] = ['Action' => 'NewCat', 'Cat' => PHONE_VOICEMAIL_CONTEXT];
        // „>" vor dem Wert: Asterisk schreibt den Eintrag als „name => wert", wie in der voicemail.conf üblich
        $actions[] = ['Action' => $old === null ? 'Append' : 'Update', 'Cat' => PHONE_VOICEMAIL_CONTEXT, 'Var' => $mailbox, 'Value' => '>' . $entry];
        if (!phoneVoicemailUpdate($socket, $actions)) return 'VOICEMAIL_SAVE_FAILED';
    }

    // Erst wenn die Telefonanlage das Postfach kennt, nimmt der Wählplan dafür Nachrichten auf.
    // Steht es nur in der Datei, hilft ein erneutes Laden der Postfächer.
    $loaded = fn() => (bool) preg_grep(
        '/^' . PHONE_VOICEMAIL_CONTEXT . '\s+' . preg_quote($mailbox, '/') . '\s/',
        asteriskAmiCommand($socket, 'voicemail show users for ' . PHONE_VOICEMAIL_CONTEXT)
    );
    if ($loaded()) return null;
    asteriskAmiCommand($socket, 'voicemail reload');
    return $loaded() ? null : 'VOICEMAIL_VERIFY_FAILED';
}

/**
 * Entfernt das Postfach einer Leitung aus der voicemail.conf
 *
 * Aufgenommene Nachrichten bleiben auf der Telefonanlage liegen.
 *
 * @param DbhCompany $db
 * @param string     $mailbox Name des Postfachs (phone_line_mailbox)
 * @return bool false, wenn das Postfach noch dasteht
 */
function phoneVoicemailRemove($db, $mailbox) {
    [$socket] = phoneSystemConnect($db);
    if (!$socket) return false;

    $removed = false;
    $sections = asteriskAmiGetConfig($socket, PHONE_VOICEMAIL_FILE);
    if ($sections !== null) {
        $exists = false;
        foreach ($sections as $section) {
            if (strcasecmp($section['name'], PHONE_VOICEMAIL_CONTEXT) !== 0) continue;
            foreach ($section['values'] as [$key]) {
                if ($key === $mailbox) $exists = true;
            }
        }
        $removed = !$exists || phoneVoicemailUpdate($socket, [
            ['Action' => 'Delete', 'Cat' => PHONE_VOICEMAIL_CONTEXT, 'Var' => $mailbox, 'Options' => 'ignoreerror'],
        ]);
    }
    asteriskAmiClose($socket);
    return $removed;
}

/**
 * Schreibt Änderungen in die voicemail.conf und lädt die Postfächer neu
 *
 * Asterisk übernimmt alle Änderungen eines Aufrufs oder keine. Eine
 * Sicherungskopie über das AMI gibt es hier bewusst nicht: die voicemail.conf
 * enthält PINs, und Asterisk würde die Kopie für alle lesbar anlegen. Den
 * Stand vor der ersten Änderung sichert die Einrichtung am Server.
 *
 * @param resource $socket  Angemeldete AMI-Verbindung
 * @param array    $actions [[Action, Cat, Var, Value, Options], …] wie bei AMI UpdateConfig
 * @return bool
 */
function phoneVoicemailUpdate($socket, array $actions) {
    $request = ['Action' => 'UpdateConfig', 'SrcFilename' => PHONE_VOICEMAIL_FILE, 'DstFilename' => PHONE_VOICEMAIL_FILE];
    foreach ($actions as $index => $action) {
        $number = sprintf('%06d', $index);
        foreach ($action as $key => $value) $request["$key-$number"] = $value;
    }
    if (!in_array('Response: Success', asteriskAmiAction($socket, $request), true)) return false;

    asteriskAmiCommand($socket, 'voicemail reload');
    return true;
}

/**
 * Deutscher Klartext zu einem Fehlercode des Anrufbeantworters (nur fürs Protokoll; die Oberfläche übersetzt den Code)
 *
 * @param string $code
 * @return string
 */
function phoneVoicemailMessage($code) {
    $messages = [
        'PHONE_CONFIG_MISSING'    => 'Adresse oder Passwort der Telefonanlage fehlen',
        'AMI_CONNECTION_FAILED'   => 'Die Telefonanlage ist nicht erreichbar',
        'AMI_AUTH_FAILED'         => 'Die Telefonanlage lehnt die Anmeldung ab',
        'VOICEMAIL_UNAVAILABLE'   => 'Die Telefonanlage hat keinen Anrufbeantworter (voicemail.conf fehlt, Modul nicht geladen oder Recht „config" des AMI-Benutzers fehlt)',
        'VOICEMAIL_IN_DIALPLAN'   => 'Die Leitung hat schon einen Anrufbeantworter im Wählplan der Telefonanlage',
        'VOICEMAIL_SAVE_FAILED'   => 'Die Telefonanlage hat die Änderung an der voicemail.conf abgelehnt',
        'VOICEMAIL_VERIFY_FAILED' => 'Das Postfach ist nach dem Schreiben in der Telefonanlage nicht vorhanden',
    ];
    return $messages[$code] ?? $code;
}
