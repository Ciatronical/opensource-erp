<?php
// backend/api/email/mailer.php
//
// Gemeinsame Mail-Bausteine ohne API-Funktionen: Konfiguration, SMTP- und
// IMAP-Client, Journal. Hier getrennt von email.php, damit Module, die nur
// versenden wollen (wiederkehrende Rechnungen, Mahnwesen), die Bausteine
// einbinden können, ohne die API-Funktionen von email.php mitzuladen — die
// kollidieren sonst mit gleichnamigen Funktionen anderer Module
// (searchCvEmails gibt es in email.php und faktura.php).

require_once __DIR__.'/imap.class.php';
require_once __DIR__.'/smtp.class.php';
require_once __DIR__.'/../lib/secrets.php';

// SQL-Bedingung (beleg_quellen als q): ein weiteres Postfach der Firma — eine
// eingeschaltete E-Mail-Adresse mit eigenen Zugangsdaten. Jedes davon steht im
// E-Mail-Programm, gleich ob dort auch Rechnungen abgeholt werden.
const EMAIL_EXTRA_MAILBOX = "q.type = 'imap' AND q.active
            AND COALESCE(q.config->>'use_company_mailbox', 'false') NOT IN ('true', '1')
            AND COALESCE(q.config->>'host', '') <> '' AND COALESCE(q.config->>'username', '') <> ''";

// Schlüssel, die das eigene Postfach eines Mitarbeiters ausmachen (employee_config_oserp;
// Benutzereinstellungen → Mein Postfach). Sie überschreiben die gleichnamigen der Firma.
const EMAIL_OWN_MAILBOX_KEYS = ['email_address', 'email_username', 'email_password',
                                'email_imap_host', 'email_imap_port', 'email_imap_encryption',
                                'email_smtp_host', 'email_smtp_port', 'email_smtp_encryption'];

// Postfachwahl: das Hauptpostfach der Firma, auch wenn der Mitarbeiter ein eigenes hat
const EMAIL_ACCOUNT_COMPANY = -1;

/**
 * Postfach für diesen Aufruf wählen:
 *   EMAIL_ACCOUNT_COMPANY  das Hauptpostfach der Firma — der Stand ohne Wahl. Alle
 *                          Module außerhalb des E-Mail-Programms (Rechnungen, Mahnungen,
 *                          Briefe, Serienmails …) versenden deshalb über die Firma.
 *   0                      das Standardpostfach des angemeldeten Mitarbeiters: sein
 *                          eigenes (Benutzereinstellungen → Mein Postfach), sonst das
 *                          Hauptpostfach der Firma
 *   > 0                    eine weitere E-Mail-Adresse der Firma (beleg_quellen.id)
 * Ohne Angabe liefert die Funktion die aktuelle Wahl. Gesetzt wird sie nur vom
 * E-Mail-Programm (_emailApiCall, _emailEachAccount).
 */
function emailAccountUse(?int $id = null): int {
    static $current = EMAIL_ACCOUNT_COMPANY;
    if ($id !== null) $current = max(EMAIL_ACCOUNT_COMPANY, $id);
    return $current;
}

/**
 * Gespeichertes Postfach-Passwort lesbar machen: Das eigene Postfach eines Mitarbeiters
 * liegt verschlüsselt (Vorsatz „enc:" + secretEncrypt), ältere Werte stehen im Klartext.
 */
function emailPasswordPlain(?string $stored): string {
    $stored = (string)$stored;
    return str_starts_with($stored, 'enc:') ? secretDecrypt(substr($stored, 4)) : $stored;
}

/**
 * Zugangsdaten einer weiteren E-Mail-Adresse in der Form von _getEmailConfig().
 * Die übrigen E-Mail-Einstellungen der Firma (Größengrenzen usw.) gelten weiter.
 *
 * Ist kein Postausgang hinterlegt und liegt das Postfach auf demselben Server wie
 * das Firmenpostfach, gilt dessen Postausgang. Sonst bleibt er leer und wird beim
 * ersten Senden ermittelt (_emailAccountFindSmtp).
 */
function _emailAccountConfig(int $id): array {
    $row = DbhCompany::begin()->getOne(
        "SELECT q.config, q.secret,
                (SELECT jsonb_object_agg(d.key, d.value) FROM defaults_oserp d WHERE d.key LIKE 'email_%') AS company
           FROM beleg_quellen q
          WHERE q.id = :id AND " . EMAIL_EXTRA_MAILBOX,
        [':id' => $id]
    );
    if (!$row) {
        throw new ApiError('EMAIL_ACCOUNT_NOT_FOUND', 'Dieses Postfach ist nicht mehr eingerichtet oder ausgeschaltet.');
    }
    $account = json_decode($row['config'] ?? '{}', true) ?: [];
    $company = json_decode($row['company'] ?? '{}', true) ?: [];
    $smtp = [
        'email_smtp_host'       => trim((string)($account['smtp_host'] ?? '')),
        'email_smtp_port'       => $account['smtp_port'] ?? 465,
        'email_smtp_encryption' => $account['smtp_encryption'] ?? 'ssl',
    ];
    if ($smtp['email_smtp_host'] === '') {
        $sameServer = strcasecmp(trim((string)($account['host'] ?? '')), trim((string)($company['email_imap_host'] ?? ''))) === 0;
        $smtp = [
            'email_smtp_host'       => $sameServer ? trim((string)($company['email_smtp_host'] ?? '')) : '',
            'email_smtp_port'       => $sameServer ? ($company['email_smtp_port'] ?? 465) : 465,
            'email_smtp_encryption' => $sameServer ? ($company['email_smtp_encryption'] ?? 'ssl') : 'ssl',
        ];
    }
    return array_merge($company, [
        'email_address'         => $account['email'] ?? $account['username'] ?? '',
        'email_username'        => $account['username'] ?? '',
        'email_password'        => secretDecrypt($row['secret'] ?? ''),
        'email_imap_host'       => $account['host'] ?? '',
        'email_imap_port'       => $account['port'] ?? 993,
        'email_imap_encryption' => $account['encryption'] ?? 'ssl',
    ], $smtp);
}

/**
 * Postausgang einer weiteren E-Mail-Adresse ermitteln, für die keiner hinterlegt
 * ist (wie beim Einrichten: emailAutoconfigLookup), und an der Adresse merken —
 * so wird nur beim ersten Senden gesucht.
 *
 * @return array|null email_smtp_host, email_smtp_port, email_smtp_encryption — null, wenn nichts gefunden wurde
 */
function _emailAccountFindSmtp(int $id, string $address): ?array {
    require_once __DIR__.'/autoconfig.php';
    $smtp = filter_var($address, FILTER_VALIDATE_EMAIL) ? (emailAutoconfigLookup(strtolower($address))['smtp'] ?? null) : null;
    return empty($smtp['host']) ? null : _emailAccountStoreSmtp($id, $smtp);
}

/**
 * Ermittelten Postausgang (host, port, encryption) an der weiteren E-Mail-Adresse speichern
 *
 * @return array email_smtp_host, email_smtp_port, email_smtp_encryption
 */
function _emailAccountStoreSmtp(int $id, array $smtp): array {
    $found = [
        'smtp_host'       => (string)$smtp['host'],
        'smtp_port'       => (int)($smtp['port'] ?? 465) ?: 465,
        'smtp_encryption' => in_array($smtp['encryption'] ?? '', ['ssl', 'starttls', 'none'], true) ? $smtp['encryption'] : 'ssl',
    ];
    DbhCompany::begin()->execute(
        "UPDATE beleg_quellen SET config = config || CAST(:smtp AS jsonb), mtime = NOW() WHERE id = :id",
        [':smtp' => json_encode($found), ':id' => $id]
    );
    return ['email_smtp_host' => $found['smtp_host'], 'email_smtp_port' => $found['smtp_port'], 'email_smtp_encryption' => $found['smtp_encryption']];
}

/**
 * Email-Config des gewählten Postfachs laden (emailAccountUse): die Einstellungen
 * der Firma (defaults_oserp), beim Standardpostfach des Mitarbeiters überschrieben
 * von seinem eigenen Postfach (employee_config_oserp, EMAIL_OWN_MAILBOX_KEYS — leere
 * Werte überschreiben nichts, ein leerer Postausgang heißt also „der der Firma").
 */
function _getEmailConfig(): array {
    $account = emailAccountUse();
    if ($account > 0) return _emailAccountConfig($account);

    // Firma zuerst, dann die eigenen Werte des Mitarbeiters
    $rows = DbhCompany::begin()->getAll(
        "SELECT d.key, d.value, 0 AS rank FROM defaults_oserp d WHERE d.key LIKE 'email_%'
         UNION ALL
         SELECT c.key, c.value, 1 FROM employee_config_oserp c
          WHERE CAST(:own AS integer) = 1
            AND c.employee_id = nullif(current_setting('oserp.employee_id', true), '')::integer
            AND c.key = ANY(CAST(:keys AS text[])) AND coalesce(c.value, '') <> ''
          ORDER BY 3",
        [':own' => $account === 0 ? 1 : 0, ':keys' => '{' . implode(',', EMAIL_OWN_MAILBOX_KEYS) . '}']
    );
    $config = [];
    foreach ($rows as $row) {
        $config[$row['key']] = $row['value'];
    }
    if (isset($config['email_password'])) $config['email_password'] = emailPasswordPlain($config['email_password']);

    return $config;
}

/**
 * IMAP-Client erstellen und verbinden
 */
function _createImapClient(array $config = null): ImapClient {
    if (!$config) $config = _getEmailConfig();

    $host = $config['email_imap_host'] ?? '';
    $port = (int)($config['email_imap_port'] ?? 993);
    $encryption = $config['email_imap_encryption'] ?? 'ssl';
    $username = $config['email_username'] ?? '';
    $password = $config['email_password'] ?? '';

    if (empty($host) || empty($username) || empty($password)) {
        throw new ApiError('EMAIL_NOT_CONFIGURED', 'E-Mail-Client ist nicht konfiguriert. Bitte IMAP-Einstellungen in der Firmenkonfiguration hinterlegen.');
    }

    $imap = new ImapClient($host, $port, $encryption, $username, $password);
    $imap->connect();
    return $imap;
}

/**
 * SMTP-Client erstellen
 */
function _createSmtpClient(array $config = null): SmtpClient {
    if (!$config) $config = _getEmailConfig();
    // Weitere E-Mail-Adresse ohne hinterlegten Postausgang: jetzt ermitteln
    if (emailAccountUse() > 0 && ($config['email_smtp_host'] ?? '') === '') {
        $found = _emailAccountFindSmtp(emailAccountUse(), (string)($config['email_address'] ?? ''));
        if (!$found) {
            throw new ApiError('EMAIL_SMTP_MISSING', 'Für dieses Postfach ist kein Postausgangsserver hinterlegt. Bitte in der Firmenkonfiguration unter E-Mail → Weitere E-Mail-Adressen eintragen.');
        }
        $config = array_merge($config, $found);
    }

    $host = $config['email_smtp_host'] ?? '';
    $port = (int)($config['email_smtp_port'] ?? 465);
    $encryption = $config['email_smtp_encryption'] ?? 'ssl';
    $username = $config['email_username'] ?? '';
    $password = $config['email_password'] ?? '';

    if (empty($host) || empty($username) || empty($password)) {
        throw new ApiError('EMAIL_NOT_CONFIGURED', 'E-Mail-Client ist nicht konfiguriert. Bitte SMTP-Einstellungen in der Firmenkonfiguration hinterlegen.');
    }

    return new SmtpClient($host, $port, $encryption, $username, $password);
}

/**
 * Signatur mit Impressum unter eine ausgehende E-Mail setzen
 *
 * Vorlage und Firmenangaben kommen aus der Datenbank (email_signature, crm-Upstall).
 * Ergänzt wird, was da ist: den HTML-Teil, den Textteil oder beide. Fehlt die
 * Datenbankfunktion noch (Upstall steht aus), geht die E-Mail ohne Signatur hinaus —
 * der Versand darf daran nicht scheitern.
 *
 * @param string   $html       HTML-Teil (leer = reine Textmail)
 * @param string   $text       Textteil (leer = wird später aus dem HTML erzeugt)
 * @param int|null $employeeId Mitarbeiter; null = der angemeldete
 */
function emailAppendSignature(string &$html, string &$text, ?int $employeeId = null): void {
    $db = DbhCompany::begin();
    // Eigene Abfrage statt try/catch: ein Fehler bräche eine laufende Transaktion des Aufrufers ab
    if (empty($db->getOne("SELECT to_regprocedure('email_signature(integer, text)') IS NOT NULL AS ok")['ok'])) return;
    $row = $db->getOne(
        "SELECT email_signature(CAST(:employee_id AS integer), NULL)->>'html' AS html",
        [':employee_id' => $employeeId ?: null]
    );
    $signature = trim((string)($row['html'] ?? ''));
    $signatureText = emailHtmlToText($signature);
    if ($signatureText === '') return;

    if ($text !== '' || $html === '') $text = rtrim($text) . "\n\n-- \n" . $signatureText;
    if ($html !== '') {
        $block = '<div style="margin-top:20px;font-family:Arial,Helvetica,sans-serif;font-size:13px;line-height:1.45;color:#475569">' . $signature . '</div>';
        $end = strripos($html, '</body>');
        $html = $end === false ? $html . $block : substr($html, 0, $end) . $block . substr($html, $end);
    }
}

/** Einfaches HTML in Text: Umbrüche und Absätze bleiben erhalten */
function emailHtmlToText(string $html): string {
    $html = preg_replace(['#<br\b[^>]*>#i', '#<div\b[^>]*>#i', '#</(p|div|li|h[1-6])>#i'], ["\n", "\n$0", "\n\n"], $html);
    $text = str_replace("\u{00a0}", ' ', html_entity_decode(strip_tags($html), ENT_QUOTES | ENT_HTML5, 'UTF-8'));
    return trim(preg_replace("/\n{3,}/", "\n\n", $text));
}

/**
 * Email-Journal-Eintrag erstellen (interne Hilfsfunktion)
 *
 * Mit $recordTable/$recordId wird der Eintrag wie in kivitendo über record_links
 * an den Beleg gehängt (from = Beleg, to = email_journal) — daraus speist sich
 * die Versandanzeige in der Faktura. Liefert die Journal-ID.
 */
function _logToEmailJournal(string $from, array $to, array $cc, string $subject, string $body, array $attachments, ?string $recordType, ?string $recordTable = null, ?int $recordId = null, ?int $employeeId = null): int {
    $db = DbhCompany::begin();

    // Empfaenger als kommaseparierte Liste
    $recipientList = [];
    foreach ($to as $r) {
        $recipientList[] = is_array($r) ? ($r['email'] ?? '') : $r;
    }
    foreach ($cc as $r) {
        $recipientList[] = is_array($r) ? ($r['email'] ?? '') : $r;
    }
    $recipients = implode(', ', array_filter($recipientList));

    // Sender-ID: Mitarbeiter aus dem Aufruf (Store), sonst aus der Session
    $senderId = $employeeId ?: null;
    if (!$senderId && isset($_SESSION['employee_id']) && $_SESSION['employee_id']) {
        $senderId = (int)$_SESSION['employee_id'];
    }

    $journalRow = $db->getOne(
        "INSERT INTO email_journal (sender_id, \"from\", recipients, subject, body, headers, extended_status, status, record_type)
         VALUES (:sender_id, :from, :recipients, :subject, :body, '', '', 'sent', :record_type)
         RETURNING id",
        [
            ':sender_id' => $senderId,
            ':from' => $from,
            ':recipients' => $recipients,
            ':subject' => $subject,
            ':body' => $body,
            ':record_type' => $recordType
        ]
    );
    $jid = (int)($journalRow['id'] ?? 0);

    // Verknüpfung zum Beleg (kivitendo-Konvention: from = Beleg, to = email_journal)
    if ($jid && $recordId && in_array($recordTable, ['oe', 'ar', 'ap', 'delivery_orders', 'letter'], true)) {
        $db->execute(
            "INSERT INTO record_links (from_table, from_id, to_table, to_id) VALUES (:ft, :fid, 'email_journal', :tid)",
            [':ft' => $recordTable, ':fid' => $recordId, ':tid' => $jid]
        );
    }

    // Anhaenge im Journal speichern
    if (!empty($attachments)) {
        if ($jid) {
            $pos = 0;
            foreach ($attachments as $att) {
                // Als Base64 übergeben und in der DB dekodieren: rohe Bytes
                // (PDF) als Textparameter lehnt PostgreSQL ab (kein gültiges UTF-8)
                $content = preg_replace('/\s+/', '', (string)($att['content_base64'] ?? ''));
                $db->execute(
                    "INSERT INTO email_journal_attachments (\"position\", email_journal_id, name, mime_type, content)
                     VALUES (:pos, :jid, :name, :mime_type, decode(:content, 'base64'))",
                    [
                        ':pos' => $pos++,
                        ':jid' => $jid,
                        ':name' => $att['filename'] ?? 'attachment',
                        ':mime_type' => $att['content_type'] ?? 'application/octet-stream',
                        ':content' => $content
                    ]
                );
            }
        }
    }

    return $jid;
}
