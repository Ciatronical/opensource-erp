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

/**
 * Email-Config laden (Kaskade: Employee → Company)
 */
function _getEmailConfig(): array {
    $db = DbhCompany::begin();

    // 1. Firmenweite Config aus defaults_oserp
    $rows = $db->getAll("SELECT key, value FROM defaults_oserp WHERE key LIKE 'email_%'");
    $config = [];
    foreach ($rows as $row) {
        $config[$row['key']] = $row['value'];
    }

    // 2. Benutzerspezifische Config (überschreibt Firmen-Config)
    if (isset($_SESSION['employee_id']) && $_SESSION['employee_id']) {
        $empRows = $db->getAll(
            "SELECT key, value FROM employee_config_oserp WHERE employee_id = :eid AND key LIKE 'email_%'",
            [':eid' => $_SESSION['employee_id']]
        );
        foreach ($empRows as $row) {
            if (!empty($row['value'])) {
                $config[$row['key']] = $row['value'];
            }
        }
    }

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
