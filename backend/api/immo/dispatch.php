<?php
// backend/api/immo/dispatch.php

/**
 * Versandarbeiter der Immoabrechnung: E-Mail, E-Brief (Briefdienst) und Selbstdruck
 *
 * Holt die wartenden Versandzeilen (status queued) in einer Abfrage, versendet sie über den vorhandenen Weg des ERP
 * (SMTP des Mandanten, Briefdienst aus postal_providers.php) und meldet das Ergebnis über immo_dispatch_status zurück.
 * PHP schreibt nichts in Fachtabellen.
 *
 * SICHERHEIT: Einstellung dispatch_mode (test | live, Standard test). Test erzwungen wird
 *   - in Datenbanken, deren Name mit oserp_immo_ beginnt,
 *   - wenn die Hintergrunddienste gesperrt sind (background_services_disabled, Test-Klone),
 *   - wenn die Einstellung fehlt oder einen anderen Wert hat.
 * Im Testmodus geht nichts hinaus: E-Mails werden als .eml-Datei, Briefe als PDF im Datenverzeichnis des Mandanten
 * (<data>/<db>/immo/dispatch_test/) abgelegt; die Versandzeile bleibt in der Warteschlange (provider_status "testversand"),
 * das Ereignis queued trägt {test: true}. Selbstdruck (post_manual) setzt provider_status "zu_drucken".
 *
 * Die Klasse enthält die Logik, damit keine Hilfsfunktion zur API-Aktion wird (api.call.php macht jede Funktion der
 * obersten Ebene zur Aktion). Aktionen: immoDispatchRun. CLI: tools/oserp-immo-dispatch.php.
 */
class ImmoDispatch {

    public const KANAELE = ['email', 'eletter', 'post_manual'];
    public const ST_TEST = 'testversand';
    public const ST_PRINT = 'zu_drucken';
    public const ST_NO_MAIL = 'E-Mail nicht eingerichtet';
    public const ST_NO_POST = 'Briefdienst nicht eingerichtet';
    /** Marke vor dem echten Versand: bleibt sie stehen (Absturz mitten im Versand), wird nie automatisch erneut gesendet */
    public const ST_SENDING = 'wird_gesendet';

    /**
     * Versandmodus der Firma (eine Abfrage)
     *
     * @param ApiDatabase $db
     * @return array {mode: test|live, forced: bool, reason: string, db: string}
     */
    public static function mode($db): array {
        $row = ImmoApi::guard(fn() => $db->getOne(
            "SELECT current_database() AS db,
                    (SELECT value FROM defaults_oserp WHERE key = 'background_services_disabled') AS bg,
                    CASE WHEN EXISTS (SELECT 1 FROM setting_definitions_immo WHERE code = 'dispatch_mode') THEN immo_setting('dispatch_mode') END AS mode"
        ));
        $dbName = (string)($row['db'] ?? '');
        $bg = in_array((string)($row['bg'] ?? ''), ['1', 't', 'true'], true);
        if (strncmp($dbName, 'oserp_immo_', 11) === 0) return ['mode' => 'test', 'forced' => true, 'reason' => 'Entwicklungs-Datenbank', 'db' => $dbName];
        if ($bg) return ['mode' => 'test', 'forced' => true, 'reason' => 'Hintergrunddienste gesperrt (Test-Klon)', 'db' => $dbName];
        if (($row['mode'] ?? null) !== 'live') return ['mode' => 'test', 'forced' => false, 'reason' => 'dispatch_mode ist nicht live', 'db' => $dbName];
        return ['mode' => 'live', 'forced' => false, 'reason' => '', 'db' => $dbName];
    }

    /**
     * Verzeichnis für Testversand (wird angelegt)
     *
     * @param string $dbName Datenbankname
     * @param string $sub    mail | letter
     * @return string
     * @throws ImmoApiFailure
     */
    public static function testDir(string $dbName, string $sub): string {
        require_once __DIR__.'/../customer_vendor/filemanager.php';
        $dir = fmDataDirForDb($dbName).'/immo/dispatch_test/'.$sub;
        if (!is_dir($dir) && !@mkdir($dir, 0775, true) && !is_dir($dir)) {
            throw new ImmoApiFailure('IMMO_DISPATCH_TESTDIR', 'Das Testversand-Verzeichnis kann nicht angelegt werden');
        }
        return $dir;
    }

    /**
     * Wartende Versandzeilen mit Dokument (eine Abfrage)
     *
     * Aufgenommen sind Zeilen im Status queued der Kanäle E-Mail, E-Brief und Selbstdruck, die noch nicht bearbeitet wurden
     * (provider_status leer) oder auf eine Einrichtung warten; Testversand wird im Livemodus erneut aufgenommen.
     *
     * @param ApiDatabase $db
     * @param int         $limit
     * @param bool        $live  Livemodus (nimmt Testversand wieder auf)
     * @return array
     */
    public static function queue($db, int $limit, bool $live): array {
        return ImmoApi::guard(fn() => $db->getAll(
            "SELECT d.id, d.channel_code, d.recipient_name, d.recipient_email, d.recipient_address, d.subject, d.body_snapshot,
                    d.color, d.duplex, d.pages, d.owner_id, d.communication_id, d.provider_status, d.document_id,
                    doc.stored_path, doc.original_name, doc.file_hash
               FROM dispatches_immo d
               LEFT JOIN documents_immo doc ON doc.id = d.document_id
              WHERE d.status_code = 'queued' AND d.channel_code = ANY (CAST(:ch AS text[]))
                AND (d.provider_status IS NULL OR d.provider_status IN (:no_mail, :no_post) OR (CAST(:live AS boolean) AND d.provider_status = :test))
              ORDER BY d.id LIMIT CAST(:lim AS integer)",
            [':ch' => '{'.implode(',', self::KANAELE).'}', ':no_mail' => self::ST_NO_MAIL, ':no_post' => self::ST_NO_POST,
             ':live' => $live ? 'true' : 'false', ':test' => self::ST_TEST, ':lim' => max(1, min(200, $limit))]
        ));
    }

    /**
     * Meldet ein Ereignis an die Versandzeile zurück (immo_dispatch_status, eine Abfrage)
     *
     * @param ApiDatabase $db
     * @param int         $id    Versandzeile
     * @param array       $event event_code und Felder von immo_dispatch_status
     * @return array
     */
    public static function report($db, int $id, array $event): array {
        $row = ImmoApi::guard(fn() => $db->getOne(
            "SELECT immo_dispatch_status(CAST(:id AS bigint), CAST(:ev AS jsonb)) AS result",
            [':id' => $id, ':ev' => json_encode($event, JSON_UNESCAPED_UNICODE | JSON_UNESCAPED_SLASHES | JSON_INVALID_UTF8_SUBSTITUTE)]
        ));
        return ImmoApi::unwrap($row['result'] ?? null);
    }

    /**
     * Liest die PDF-Datei einer Versandzeile (nur unterhalb von <data>/<db>/immo/)
     *
     * @param string $dbName
     * @param array  $d      Zeile aus queue()
     * @return string Inhalt
     * @throws ImmoApiFailure
     */
    public static function pdf(string $dbName, array $d): string {
        $rel = (string)($d['stored_path'] ?? '');
        if ($rel === '') throw new ImmoApiFailure('IMMO_DISPATCH_NO_DOCUMENT', 'Zum Versand gehört kein Dokument');
        require_once __DIR__.'/../customer_vendor/filemanager.php';
        $base = realpath(fmDataDirForDb($dbName).'/immo');
        $full = ($base !== false && $rel[0] !== '/' && strpos($rel, '..') === false && strpos($rel, "\0") === false) ? realpath(fmDataDirForDb($dbName).'/'.$rel) : false;
        if ($full === false || strpos($full, $base.DIRECTORY_SEPARATOR) !== 0 || !is_file($full)) {
            throw new ImmoApiFailure('IMMO_DISPATCH_NO_DOCUMENT', 'Die Datei des Dokuments wurde nicht gefunden');
        }
        $bin = (string)file_get_contents($full);
        if (!empty($d['file_hash']) && strlen((string)$d['file_hash']) === 64 && !hash_equals((string)$d['file_hash'], hash('sha256', $bin))) {
            throw new ImmoApiFailure('IMMO_DISPATCH_HASH', 'Die Datei des Dokuments weicht von der gespeicherten Prüfsumme ab');
        }
        return $bin;
    }

    /**
     * Dateiname für Anhang und Testdateien (ASCII, ohne Pfadanteile)
     *
     * @param array $d
     * @return string
     */
    public static function fileName(array $d): string {
        $n = (string)($d['original_name'] ?? '');
        $n = preg_replace('/[^A-Za-z0-9._-]+/', '_', basename($n !== '' ? $n : 'Schreiben.pdf'));
        $n = trim((string)$n, '._');
        if ($n === '' || !preg_match('/\.pdf$/i', $n)) $n = ($n !== '' ? $n : 'Schreiben').'.pdf';
        return substr($n, 0, 80);
    }

    /**
     * Absender und Zugang der E-Mail aus der Firmenkonfiguration
     *
     * @return array {config, from_email, from_name, problem}
     */
    public static function mailConfig(): array {
        require_once __DIR__.'/../email/mailer.php';
        $cfg = _getEmailConfig();
        $from = trim((string)($cfg['email_address'] ?? ($cfg['email_username'] ?? '')));
        $problem = null;
        foreach (['email_smtp_host', 'email_username', 'email_password'] as $k) {
            if (trim((string)($cfg[$k] ?? '')) === '') $problem = self::ST_NO_MAIL;
        }
        if ($from === '' || !filter_var($from, FILTER_VALIDATE_EMAIL)) $problem = self::ST_NO_MAIL;
        return ['config' => $cfg, 'from_email' => $from, 'from_name' => (string)($cfg['email_name'] ?? ($cfg['email_from_name'] ?? '')), 'problem' => $problem];
    }

    /**
     * Baut die E-Mail (Text, HTML, PDF als Anhang) als .eml-Text ohne SMTP-Verbindung
     *
     * SmtpClient::buildMessage ist privat; Reflection vermeidet eine zweite MIME-Implementierung.
     *
     * @return string RFC-822-Nachricht
     */
    public static function buildEml(string $fromEmail, string $fromName, string $to, string $subject, string $html, string $text, string $filename, string $pdf): string {
        require_once __DIR__.'/../email/mailer.php';
        $smtp = new SmtpClient('localhost', 25, 'none', 'x', 'x');
        $m = new ReflectionMethod($smtp, 'buildMessage');
        $m->setAccessible(true);
        $msg = $m->invoke($smtp, $fromEmail, $fromName, [['email' => $to]], $subject, $html, $text, [], [
            ['filename' => $filename, 'content_type' => 'application/pdf', 'content_base64' => base64_encode($pdf)],
        ], []);
        return str_replace("\r\n..", "\r\n.", $msg);
    }

    /**
     * Text und HTML des Anschreibens der E-Mail
     *
     * @param array $d
     * @return array [html, text]
     */
    public static function mailBody(array $d): array {
        $raw = trim((string)($d['body_snapshot'] ?? ''));
        $isHtml = $raw !== '' && $raw !== strip_tags($raw);
        $text = $isHtml ? trim(html_entity_decode(strip_tags(preg_replace('#<(br|/p|/li|/h[1-6])\b[^>]*>#i', "\n", $raw)), ENT_QUOTES, 'UTF-8')) : $raw;
        if ($text === '') $text = 'Guten Tag, im Anhang finden Sie unser Schreiben.';
        $html = $isHtml ? $raw : '<p>'.nl2br(htmlspecialchars($text, ENT_QUOTES, 'UTF-8')).'</p>';
        return [$html, $text];
    }

    /**
     * Bearbeitet eine Versandzeile; im Livemodus unter einer Sperre je Sendung
     *
     * Zwei gleichzeitige Läufe (Cron und Klick) holen dieselbe Zeile aus der Warteschlange. Die Sperre (Sitzungssperre der
     * Datenbank, nicht blockierend) und das erneute Lesen des Standes nach dem Sperren verhindern, dass die Zeile zweimal
     * hinausgeht: wer die Sperre nicht bekommt oder eine inzwischen bearbeitete Zeile sieht, überspringt sie.
     * Fehler einer Zeile blockieren die anderen nicht (process() ruft je Zeile einzeln auf).
     *
     * @param ApiDatabase $db
     * @param array       $d    Zeile aus queue()
     * @param array       $ctx  {live: bool, db: string, mail: array|null, postal: array|null, reason: string}
     * @return string Ergebnis: test | sent | print | not_configured | failed | skipped
     */
    public static function one($db, array $d, array &$ctx): string {
        if (empty($ctx['live']) || ($d['channel_code'] ?? '') === 'post_manual') {
            return self::doOne($db, $d, $ctx);
        }
        $id = (int)$d['id'];
        $locked = false;
        try {
            $row = $db->getOne("SELECT pg_try_advisory_lock(hashtext('immo_dispatch'), CAST(:id AS integer)) AS ok", [':id' => $id]);
            $locked = is_array($row) && in_array($row['ok'], [true, 't', '1', 1], true);
            if (!$locked) return 'skipped';
            $cur = $db->getOne("SELECT status_code, provider_status FROM dispatches_immo WHERE id = :id", [':id' => $id]);
            $ps = $cur['provider_status'] ?? null;
            if (!is_array($cur) || ($cur['status_code'] ?? '') !== 'queued' || !($ps === null || $ps === '' || $ps === self::ST_NO_MAIL || $ps === self::ST_NO_POST || $ps === self::ST_TEST)) {
                return 'skipped';
            }
            $d['provider_status'] = $ps === '' ? null : $ps;
            return self::doOne($db, $d, $ctx);
        } catch (\Throwable $e) {
            return 'failed';
        } finally {
            if ($locked) {
                try { $db->getOne("SELECT pg_advisory_unlock(hashtext('immo_dispatch'), CAST(:id AS integer))", [':id' => $id]); } catch (\Throwable $e) { /* Verbindung endet ohnehin */ }
            }
        }
    }

    /**
     * Bearbeitet eine Versandzeile (ohne Sperre, siehe one())
     *
     * @param ApiDatabase $db
     * @param array       $d    Zeile aus queue()
     * @param array       $ctx  {live: bool, db: string, mail: array|null, postal: array|null, reason: string}
     * @return string Ergebnis: test | sent | print | not_configured | failed | skipped
     */
    protected static function doOne($db, array $d, array &$ctx): string {
        $id = (int)$d['id'];
        $ch = (string)$d['channel_code'];
        $live = $ctx['live'];
        try {
            if ($ch === 'post_manual') {
                if (($d['provider_status'] ?? null) === self::ST_PRINT) return 'skipped';
                self::report($db, $id, ['event_code' => 'queued', 'provider_status' => self::ST_PRINT, 'note' => 'Zum Selbstdruck bereit', 'document_id' => (int)$d['document_id']]);
                return 'print';
            }
            if ($ch === 'email') {
                $mail = $ctx['mail'] ??= self::mailConfig();
                $to = trim((string)($d['recipient_email'] ?? ''));
                if ($to === '' || !filter_var($to, FILTER_VALIDATE_EMAIL) || preg_match('/[\r\n]/', $to)) {
                    self::report($db, $id, ['event_code' => 'failed', 'error' => 'Empfänger-Adresse fehlt oder ist ungültig']);
                    return 'failed';
                }
                if ($mail['problem'] !== null && $live) {
                    if (($d['provider_status'] ?? null) !== self::ST_NO_MAIL) {
                        self::report($db, $id, ['event_code' => 'queued', 'provider_status' => self::ST_NO_MAIL, 'note' => 'E-Mail-Konto des Mandanten ist nicht eingerichtet']);
                    }
                    return 'not_configured';
                }
                $pdf = self::pdf($ctx['db'], $d);
                [$html, $text] = self::mailBody($d);
                $subject = trim(preg_replace('/[\r\n]+/', ' ', (string)($d['subject'] ?? ''))) ?: 'Schreiben';
                $from = $mail['from_email'] !== '' ? $mail['from_email'] : 'absender@example.invalid';
                if (!$live) {
                    $eml = self::buildEml($from, $mail['from_name'], $to, $subject, $html, $text, self::fileName($d), $pdf);
                    $file = self::testDir($ctx['db'], 'mail').'/'.sprintf('%06d_%s.eml', $id, date('Ymd_His'));
                    file_put_contents($file, $eml);
                    self::report($db, $id, ['event_code' => 'queued', 'provider_status' => self::ST_TEST, 'test' => true, 'note' => 'Testversand: E-Mail als Datei abgelegt'.($mail['problem'] !== null ? ' ('.$mail['problem'].')' : ''), 'file' => basename($file)]);
                    return 'test';
                }
                // Marke vor dem echten Versand: nach einem Absturz mitten im Versand geht die Zeile nie ein zweites Mal hinaus
                self::report($db, $id, ['event_code' => 'queued', 'provider_status' => self::ST_SENDING, 'note' => 'Versand läuft']);
                require_once __DIR__.'/../email/mailer.php';
                $smtp = _createSmtpClient($mail['config']);
                $smtp->send($from, $mail['from_name'], [['email' => $to]], $subject, $html, $text, [], [], [
                    ['filename' => self::fileName($d), 'content_type' => 'application/pdf', 'content_base64' => base64_encode($pdf)],
                ]);
                self::report($db, $id, ['event_code' => 'sent', 'provider_status' => 'smtp_ok']);
                return 'sent';
            }
            // E-Brief
            $pdf = self::pdf($ctx['db'], $d);
            if (!$live) {
                $file = self::testDir($ctx['db'], 'letter').'/'.sprintf('%06d_%s.pdf', $id, date('Ymd_His'));
                file_put_contents($file, $pdf);
                self::report($db, $id, ['event_code' => 'queued', 'provider_status' => self::ST_TEST, 'test' => true, 'note' => 'Testversand: Brief als PDF abgelegt', 'file' => basename($file)]);
                return 'test';
            }
            require_once __DIR__.'/../letters/postal_providers.php';
            $cfg = $ctx['postal'] ??= postalConfig($db);
            $problem = postalConfigProblem($cfg);
            if ($problem !== null) {
                if (($d['provider_status'] ?? null) !== self::ST_NO_POST) {
                    self::report($db, $id, ['event_code' => 'queued', 'provider_status' => self::ST_NO_POST, 'note' => $problem]);
                }
                return 'not_configured';
            }
            $color = $d['color'] === null ? $cfg['color'] : in_array($d['color'], [true, 't', '1', 1], true);
            $duplex = $d['duplex'] === null ? $cfg['duplex'] : in_array($d['duplex'], [true, 't', '1', 1], true);
            $name = self::fileName($d);
            self::report($db, $id, ['event_code' => 'queued', 'provider_status' => self::ST_SENDING, 'note' => 'Versand läuft']);
            if ($cfg['provider'] === 'letterxpress') {
                $lxp = new LetterXpressClient($cfg['lxp_username'], $cfg['lxp_apikey'], $cfg['lxp_mode']);
                $job = $lxp->submit($pdf, $color, $duplex, 'national', null, $name, mb_substr((string)($d['subject'] ?? ''), 0, 120));
                self::report($db, $id, ['event_code' => 'sent', 'provider_job_id' => isset($job['id']) ? (string)$job['id'] : null,
                    'provider_status' => (string)($job['status'] ?? 'queue'), 'cost_net' => $job['price'] ?? null]);
            } else {
                $fn = preg_replace('/\.pdf$/i', '', $name).'_d'.$id.'.pdf';
                postalSftpUpload($cfg, $cfg['folder'], $fn, $pdf);
                self::report($db, $id, ['event_code' => 'sent', 'provider_status' => 'uploaded', 'provider_job_id' => rtrim($cfg['folder'], '/').'/'.$fn]);
            }
            return 'sent';
        } catch (ImmoApiFailure $f) {
            $msg = $f->getMessage();
        } catch (\Throwable $e) {
            $msg = mb_substr($e->getMessage(), 0, 300);
        }
        try {
            self::report($db, $id, ['event_code' => 'failed', 'error' => mb_substr($msg, 0, 300)]);
        } catch (\Throwable $e) {
            // Meldung ist best effort; der Fehler steht im Ergebnis
        }
        return 'failed';
    }

    /**
     * Arbeitet die Warteschlange ab
     *
     * @param ApiDatabase $db
     * @param int         $limit
     * @param array       $opt   force_test: bool (nur Testmodus erzwingen)
     * @return array {mode, forced, reason, processed, test, sent, print, not_configured, failed, skipped}
     */
    public static function process($db, int $limit = 20, array $opt = []): array {
        $m = self::mode($db);
        $live = $m['mode'] === 'live' && empty($opt['force_test']);
        $sum = ['mode' => $live ? 'live' : 'test', 'forced' => $m['forced'], 'reason' => $m['reason'], 'processed' => 0,
                'test' => 0, 'sent' => 0, 'print' => 0, 'not_configured' => 0, 'failed' => 0, 'skipped' => 0];
        $ctx = ['live' => $live, 'db' => $m['db'], 'mail' => null, 'postal' => null];
        foreach (self::queue($db, $limit, $live) as $d) {
            $r = self::one($db, $d, $ctx);
            $sum[$r]++;
            if ($r !== 'skipped' && $r !== 'not_configured') $sum['processed']++;
        }
        return $sum;
    }
}

/**
 * Versandwarteschlange abarbeiten (für CLI und Cron: tools/oserp-immo-dispatch.php)
 *
 * Wird sie mit einem Array aufgerufen (als API-Aktion), gilt immoDispatchRun mit Rechteprüfung.
 *
 * @param int $limit Höchstzahl der Versandzeilen je Lauf
 * @return array Zusammenfassung (mode, processed, test, sent, print, not_configured, failed)
 */
function immoDispatchProcessQueue($limit = 20) {
    if (is_array($limit)) {
        immoDispatchRun($limit);
        return [];
    }
    return ImmoDispatch::process(ImmoApi::db(), (int)$limit);
}

/**
 * Versand jetzt anstossen: wartende E-Mails, E-Briefe und Selbstdruck-Aufträge abarbeiten
 *
 * Im Testmodus (Standard, immer in Entwicklungs- und Test-Datenbanken) geht nichts hinaus: E-Mails werden als .eml-Datei,
 * Briefe als PDF im Testverzeichnis des Mandanten abgelegt. Recht: letter.send.
 *
 * @param int $data['limit'] Höchstzahl der Versandzeilen (Standard 20, höchstens 200)
 * @testdata {"limit": 20}
 */
function immoDispatchRun($data) {
    try {
        $db = ImmoApi::db();
        // Rechteprüfung über die Erlaubnisliste (letter.send): ein Abruf ohne Versandzeile besteht die Prüfung und endet mit "nicht gefunden"
        try {
            ImmoApi::call($db, 'immoDispatchStatus', '{"dispatch_id": 0}');
        } catch (ImmoApiFailure $f) {
            if (!in_array($f->code, ['IMMO_NOT_FOUND', 'IMMO_NOTFOUND'], true) && stripos($f->code, 'NOT_FOUND') === false) throw $f;
        }
        $limit = filter_var($data['limit'] ?? 20, FILTER_VALIDATE_INT, ['options' => ['min_range' => 1, 'max_range' => 200]]);
        resultInfo(true, '', ['results' => ImmoDispatch::process($db, $limit === false ? 20 : $limit)]);
    } catch (ImmoApiFailure $f) {
        ImmoApi::fail($f);
    }
}
