<?php
// backend/tests/immo/devstack/services/ai_lib.php
//
// Hilfen für die Prüf-Skripte des KI-Workers und des E-Rechnungs-Eingangs gegen die Entwicklungs-Umgebung (devstack):
// Anmeldung, immoCall, Upload, SQL (psql), synthetische Testdokumente ohne Personenbezug, Prüfzähler.
// Nur Wegwerf-Datenbanken (oserp_immo_*). Eigene Daten tragen das Kürzel K1.

const K1_DEV_DB  = 'oserp_immo_dev';
const K1_AUTH_DB = 'oserp_immo_auth';

$K1 = [
    'repo'  => dirname(__DIR__, 5),
    'work'  => getenv('DEVSTACK_WORK') ?: '/tmp/claude-1000/s/401206789902/scratchpad/immo/work/devstack',
    'k1'    => getenv('K1_WORK') ?: '/tmp/claude-1000/s/401206789902/scratchpad/immo/work/k1',
    'api'   => 'http://127.0.0.1:'.(getenv('DEVSTACK_API_PORT') ?: '8791'),
    'fails' => [],
    'n'     => 0,
    'cookie' => null,
];
@mkdir($K1['k1'], 0700, true);

/**
 * Prüft eine Bedingung und merkt Fehler
 *
 * @param string $name Bezeichnung
 * @param bool   $cond Ergebnis
 * @param string $info Zusatz bei Fehler
 */
function k1_check(string $name, bool $cond, string $info = ''): void {
    global $K1;
    $K1['n']++;
    if (!$cond) {
        $K1['fails'][] = $name.($info !== '' ? ' ('.$info.')' : '');
        echo "  FEHLER: $name".($info !== '' ? " ($info)" : '')."\n";
    } else {
        echo "  ok: $name\n";
    }
}

/**
 * Beendet mit Zusammenfassung
 */
function k1_finish(): void {
    global $K1;
    echo "\n".$K1['n']." Prüfungen, ".count($K1['fails'])." Fehler\n";
    if ($K1['fails']) {
        echo "FEHLER:\n - ".implode("\n - ", $K1['fails'])."\n";
        exit(1);
    }
    echo "OK\n";
}

/**
 * SQL gegen die Dev-Datenbank (psql, trennt Spalten mit |); gibt die Ausgabe ohne Zeilenumbruch am Ende zurück
 *
 * @param string $sql Anweisung
 * @param string $db  Datenbank (Namensschutz oserp_immo_)
 * @return string
 */
function k1_sql(string $sql, string $db = K1_DEV_DB): string {
    if (!preg_match('/^oserp_immo_[a-z0-9_]+$/', $db)) {
        throw new RuntimeException('Namensschutz verletzt');
    }
    $cmd = 'psql -h localhost -U postgres -X -q -A -t -v ON_ERROR_STOP=1 -d '.escapeshellarg($db).' -c '.escapeshellarg($sql).' 2>&1';
    return trim((string)shell_exec($cmd));
}

/**
 * Anmeldung als Testbenutzer; gibt den Pfad der Cookie-Datei zurück
 *
 * @return string
 */
function k1_login(): string {
    global $K1;
    if ($K1['cookie']) return $K1['cookie'];
    $jar = $K1['k1'].'/cookie.txt';
    file_put_contents($jar, '');
    $cid = k1_sql("SELECT id FROM auth.clients WHERE dbname = '".K1_DEV_DB."' LIMIT 1", K1_AUTH_DB);
    $ch = curl_init($K1['api'].'/api/');
    curl_setopt_array($ch, [CURLOPT_POST => true, CURLOPT_RETURNTRANSFER => true, CURLOPT_COOKIEJAR => $jar, CURLOPT_COOKIEFILE => $jar,
        CURLOPT_HTTPHEADER => ['Content-Type: application/json'],
        CURLOPT_POSTFIELDS => json_encode(['action' => 'login', 'username' => 'immotest', 'password' => 'immotest-Dev1', 'client' => (int)$cid])]);
    $out = json_decode((string)curl_exec($ch), true);
    curl_close($ch);
    if (!($out['success'] ?? false)) {
        throw new RuntimeException('Anmeldung fehlgeschlagen');
    }
    return $K1['cookie'] = $jar;
}

/**
 * Aufruf einer Aktion der Weiche /api/immo/
 *
 * @param string $action Aktionsname (immoCall, immoAiRun, ...)
 * @param array  $body   weitere Felder
 * @return array dekodierte Antwort
 */
function k1_action(string $action, array $body = []): array {
    global $K1;
    $jar = k1_login();
    $ch = curl_init($K1['api'].'/api/immo/');
    curl_setopt_array($ch, [CURLOPT_POST => true, CURLOPT_RETURNTRANSFER => true, CURLOPT_COOKIEFILE => $jar, CURLOPT_TIMEOUT => 120,
        CURLOPT_HTTPHEADER => ['Content-Type: application/json'],
        CURLOPT_POSTFIELDS => json_encode(['action' => $action] + $body, JSON_UNESCAPED_UNICODE)]);
    $raw = (string)curl_exec($ch);
    curl_close($ch);
    $v = json_decode($raw, true);
    return is_array($v) ? $v : ['success' => false, 'text' => 'NO_JSON', 'raw' => substr($raw, 0, 300)];
}

/**
 * immoCall mit Nutzlast als Objekt
 *
 * @param string $fn      Aktionsname der Erlaubnisliste
 * @param array  $payload Nutzlast
 * @return array Antwort
 */
function k1_call(string $fn, array $payload = []): array {
    return k1_action('immoCall', ['fn' => $fn, 'payload' => $payload === [] ? new stdClass() : $payload]);
}

/**
 * Lädt eine Datei über immoDocumentUpload hoch
 *
 * @param string $content Dateiinhalt
 * @param string $name    Dateiname
 * @param array  $fields  Dokumentangaben (document_type_code, owner_id, title ...)
 * @return array Antwort
 */
function k1_upload(string $content, string $name, array $fields): array {
    global $K1;
    $tmp = $K1['k1'].'/up_'.bin2hex(random_bytes(4)).'_'.preg_replace('/[^A-Za-z0-9._-]/', '_', $name);
    file_put_contents($tmp, $content);
    $ch = curl_init($K1['api'].'/api/immo/');
    curl_setopt_array($ch, [CURLOPT_POST => true, CURLOPT_RETURNTRANSFER => true, CURLOPT_COOKIEFILE => k1_login(), CURLOPT_TIMEOUT => 120,
        CURLOPT_POSTFIELDS => ['action' => 'immoDocumentUpload', 'payload' => json_encode($fields), 'file' => new CURLFile($tmp, mime_content_type($tmp) ?: 'application/octet-stream', $name)]]);
    $raw = (string)curl_exec($ch);
    curl_close($ch);
    @unlink($tmp);
    $v = json_decode($raw, true);
    return is_array($v) ? $v : ['success' => false, 'text' => 'NO_JSON', 'raw' => substr($raw, 0, 300)];
}

/**
 * Setzt den Eigentümer des Prüflaufs (Person, Eigentümer K1) und gibt seine ID zurück
 *
 * @return int
 */
function k1_owner(): int {
    $id = k1_sql("SELECT id FROM owners_immo WHERE short_name = 'K1-Eigentümer' LIMIT 1");
    if ($id !== '') return (int)$id;
    k1_sql("DO \$\$ DECLARE p int; BEGIN INSERT INTO parties_immo (party_type_code) VALUES ('company') RETURNING id INTO p;
            INSERT INTO party_names_immo (party_id, name, valid_from) VALUES (p, 'K1-Testgesellschaft', '2000-01-01');
            INSERT INTO owners_immo (party_id, short_name, valid_from) VALUES (p, 'K1-Eigentümer', '2000-01-01'); END \$\$");
    return (int)k1_sql("SELECT id FROM owners_immo WHERE short_name = 'K1-Eigentümer' LIMIT 1");
}

/**
 * Schaltet KI für den Prüflauf frei: Schalter der Firmenkonfiguration, Modulschalter, Einwilligung und Vertrag
 *
 * @param int         $owner   Eigentümer
 * @param string|null $baseUrl Basis-URL des Schein-Anbieters (null = keine Umlenkung, echter Anbieter)
 * @return array vorheriger Zustand für k1_ai_restore
 */
function k1_ai_enable(int $owner, ?string $baseUrl): array {
    $prev = [
        'ext'  => k1_sql("SELECT value FROM defaults_oserp WHERE key = 'ai_external_enabled'"),
        'base' => k1_sql("SELECT value FROM defaults_oserp WHERE key = 'immo_ai_base_url'"),
        'to'   => k1_sql("SELECT value FROM defaults_oserp WHERE key = 'immo_ai_timeout_seconds'"),
    ];
    k1_sql("UPDATE defaults_oserp SET value = '1' WHERE key = 'ai_external_enabled'");
    k1_sql("DELETE FROM defaults_oserp WHERE key IN ('immo_ai_base_url', 'immo_ai_timeout_seconds')");
    if ($baseUrl !== null) {
        k1_sql("INSERT INTO defaults_oserp (key, value) VALUES ('immo_ai_base_url', '".$baseUrl."'), ('immo_ai_timeout_seconds', '5')");
    }
    k1_call('saveImmoSetting', ['code' => 'ai_enabled', 'value' => 'true', 'reason' => 'Prüflauf des KI-Workers (K1) in der Wegwerf-Datenbank']);
    k1_call('immoAiConsentAccept', ['owner_id' => $owner, 'scope' => 'all', 'note' => 'K1']);
    k1_call('immoAiAgreementSave', ['owner_id' => $owner, 'provider_code' => 'anthropic', 'agreement_kind' => 'avv', 'note' => 'K1']);
    return $prev;
}

/**
 * Stellt Einstellungen nach dem Prüflauf wieder her
 *
 * @param array $prev Ergebnis von k1_ai_enable
 */
function k1_ai_restore(array $prev): void {
    k1_sql("UPDATE defaults_oserp SET value = '".($prev['ext'] === '' ? '0' : $prev['ext'])."' WHERE key = 'ai_external_enabled'");
    k1_sql("DELETE FROM defaults_oserp WHERE key IN ('immo_ai_base_url', 'immo_ai_timeout_seconds')");
}

/**
 * Führt den Worker (Kommandozeile) für den Entwicklungs-Mandanten aus
 *
 * @param array $args zusätzliche Argumente
 * @return array [Ausgabe, Exit-Code]
 */
function k1_worker(array $args = ['--once']): array {
    global $K1;
    $cid = k1_sql("SELECT id FROM auth.clients WHERE dbname = '".K1_DEV_DB."' LIMIT 1", K1_AUTH_DB);
    $cmd = 'OSERP_SETTINGS_INI_FILE=immo-dev.ini '.escapeshellarg(PHP_BINARY).' '.escapeshellarg($K1['repo'].'/tools/oserp-immo-worker.php')
         .' --client '.(int)$cid.' --settings-file immo-dev.ini '.implode(' ', array_map('escapeshellarg', $args)).' 2>&1';
    $out = [];
    exec($cmd, $out, $rc);
    return [implode("\n", $out), $rc];
}

/**
 * Zustand eines Auftrags (Status, Fehlercode, Versuche, Auslesung)
 *
 * @param int $jobId Auftrag
 * @return array
 */
function k1_job(int $jobId): array {
    $row = k1_sql("SELECT status_code||'|'||COALESCE(error_code,'')||'|'||COALESCE(attempt,0)||'|'||COALESCE((SELECT id::text FROM ai_extractions_immo x WHERE x.job_id = j.id ORDER BY id DESC LIMIT 1),'')
                      ||'|'||COALESCE((next_attempt_at > now() + interval '10 seconds')::text,'') FROM ai_jobs_immo j WHERE id = ".$jobId);
    $p = explode('|', $row) + array_fill(0, 5, '');
    return ['status' => $p[0], 'error' => $p[1], 'attempt' => (int)$p[2], 'extraction' => $p[3] === '' ? null : (int)$p[3], 'waiting' => $p[4] === 'true'];
}

/**
 * Zeichnet ein synthetisches Zählerfoto mit Zählernummer und Zählerstand (ohne Personenbezug)
 *
 * @param string $serial   Zählernummer
 * @param string $reading  Zählerstand wie angezeigt
 * @param string|null $exifDate Aufnahmedatum für EXIF (JJJJ:MM:TT HH:MM:SS) oder null
 * @return string JPEG
 */
function k1_meter_jpeg(string $serial = '12345678', string $reading = '04711.5', ?string $exifDate = '2026:12:07 10:20:30'): string {
    $img = imagecreatetruecolor(1000, 700);
    $bg  = imagecolorallocate($img, 212, 216, 220);
    $white = imagecolorallocate($img, 245, 245, 240);
    $black = imagecolorallocate($img, 20, 20, 20);
    $red = imagecolorallocate($img, 180, 30, 30);
    imagefill($img, 0, 0, $bg);
    $font = '/usr/share/fonts/truetype/dejavu/DejaVuSansMono-Bold.ttf';
    imagefilledrectangle($img, 80, 80, 920, 620, $white);
    imagerectangle($img, 80, 80, 920, 620, $black);
    imagettftext($img, 26, 0, 120, 160, $black, $font, 'ELEKTRIZITAETSZAEHLER ZR1');
    imagettftext($img, 22, 0, 120, 215, $black, $font, 'Zaehler-Nr. '.$serial);
    imagefilledrectangle($img, 120, 280, 880, 420, $black);
    imagettftext($img, 74, 0, 150, 385, imagecolorallocate($img, 235, 235, 235), $font, $reading);
    imagettftext($img, 30, 0, 700, 470, $black, $font, 'kWh');
    imagettftext($img, 22, 0, 120, 540, $black, $font, 'Bezug 1.8.0   Eichjahr 2021');
    imagettftext($img, 18, 0, 120, 590, $red, $font, '230V 10(60)A 50Hz');
    imagettftext($img, 8, 0, 20, 690, imagecolorallocate($img, 190, 200, 205), $font, bin2hex(random_bytes(6)));   // je Aufruf andere Datei (keine Dublette)
    ob_start();
    imagejpeg($img, null, 90);
    $jpeg = (string)ob_get_clean();
    if ($exifDate === null) return $jpeg;
    $tiff = 'II'.pack('v', 42).pack('V', 8)
          .pack('v', 1).pack('vvVV', 0x8769, 4, 1, 26).pack('V', 0)
          .pack('v', 1).pack('vvVV', 0x9003, 2, 20, 44).pack('V', 0)
          .$exifDate."\0";
    $app1 = "Exif\0\0".$tiff;
    return substr($jpeg, 0, 2)."\xFF\xE1".pack('n', strlen($app1) + 2).$app1.substr($jpeg, 2);
}

/**
 * Erzeugt eine einfache Musterrechnung als PDF (Text, Helvetica; ohne Personenbezug)
 *
 * @param array $lines Textzeilen
 * @return string PDF
 */
function k1_pdf(array $lines): string {
    $esc = fn(string $s) => str_replace(['\\', '(', ')'], ['\\\\', '\\(', '\\)'], mb_convert_encoding($s, 'ISO-8859-1', 'UTF-8'));
    $y = 800;
    $stream = "BT\n/F1 12 Tf\n14 TL\n50 $y Td\n";
    foreach ($lines as $l) {
        $stream .= '('.$esc($l).") Tj T*\n";
    }
    $stream .= "ET";
    $objs = [
        '<< /Type /Catalog /Pages 2 0 R >>',
        '<< /Type /Pages /Kids [3 0 R] /Count 1 >>',
        '<< /Type /Page /Parent 2 0 R /MediaBox [0 0 595 842] /Contents 4 0 R /Resources << /Font << /F1 5 0 R >> >> >>',
        '<< /Length '.strlen($stream)." >>\nstream\n".$stream."\nendstream",
        '<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica /Encoding /WinAnsiEncoding >>',
    ];
    $pdf = "%PDF-1.4\n";
    $off = [];
    foreach ($objs as $i => $o) {
        $off[$i] = strlen($pdf);
        $pdf .= ($i + 1)." 0 obj\n".$o."\nendobj\n";
    }
    $xref = strlen($pdf);
    $pdf .= "xref\n0 ".(count($objs) + 1)."\n0000000000 65535 f \n";
    foreach ($off as $o) {
        $pdf .= sprintf("%010d 00000 n \n", $o);
    }
    $pdf .= "trailer\n<< /Size ".(count($objs) + 1)." /Root 1 0 R >>\nstartxref\n".$xref."\n%%EOF\n";
    return $pdf;
}

/**
 * Startet den Schein-Anbieter (php -S) und gibt [Prozess, Basis-URL] zurück
 *
 * @param int $port Port
 * @return array [resource, string]
 */
function k1_mock_start(int $port = 18792): array {
    global $K1;
    $env = ['AI_MOCK_DIR' => $K1['k1'], 'PATH' => getenv('PATH')];
    $proc = proc_open([PHP_BINARY, '-S', '127.0.0.1:'.$port, __DIR__.'/ai_mock_server.php'], [0 => ['file', '/dev/null', 'r'], 1 => ['file', $K1['k1'].'/mock.log', 'a'], 2 => ['file', $K1['k1'].'/mock.log', 'a']], $pipes, __DIR__, $env);
    for ($i = 0; $i < 40; $i++) {
        $s = @fsockopen('127.0.0.1', $port, $e, $es, 0.2);
        if ($s) { fclose($s); break; }
        usleep(100000);
    }
    return [$proc, 'http://127.0.0.1:'.$port.'/v1/messages'];
}

/**
 * Setzt das Verhalten des Schein-Anbieters
 *
 * @param array $control mode, values, meters, classify_to, sleep
 */
function k1_mock_control(array $control): void {
    global $K1;
    file_put_contents($K1['k1'].'/control.json', json_encode($control, JSON_UNESCAPED_UNICODE));
}

/**
 * Letzte Anfrage an den Schein-Anbieter (ohne Dateiinhalte)
 *
 * @return array
 */
function k1_mock_last(): array {
    global $K1;
    return json_decode((string)@file_get_contents($K1['k1'].'/last_request.json'), true) ?: [];
}

/**
 * Anzahl der Anfragen an den Schein-Anbieter seit Beginn
 *
 * @return int
 */
function k1_mock_count(): int {
    global $K1;
    return (int)@file_get_contents($K1['k1'].'/count.txt');
}
