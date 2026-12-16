<?php
// backend/api/lib/office.php
//
// Office-Dokumente im Browser bearbeiten (wie in OpenCloud/Nextcloud):
// Anbindung von Collabora Online über das WOPI-Protokoll.
//
// Ablauf:
//   1. Der Benutzer öffnet im Dateimanager ein Dokument. officeOpen()
//      (customer_vendor/office.php, mit Sitzung) prüft den Zugriff und stellt
//      einen signierten Zugriffsschlüssel für genau diese Datei aus.
//   2. Der Browser lädt den Editor von Collabora in einen Rahmen und reicht
//      den Schlüssel durch.
//   3. Collabora holt und speichert die Datei selbst — ohne Sitzung, ohne
//      Cookie — über backend/webhook/wopi.php. Dort zählt nur der Schlüssel.
//
// Der Schlüssel ist zustandslos (HMAC-signiert, keine Tabelle): er nennt
// Mandant, Datei, Benutzer, Schreibrecht und Ablaufzeit. Signiert wird mit
// einem eigenen Zufallsgeheimnis dieser Installation (officeSecret) — bewusst
// nicht mit dem Datenbank-Passwort: wer einen Schlüssel sieht, könnte ein
// kurzes Passwort daraus zurückrechnen und Schlüssel für fremde Dateien bauen.
//
// Diese Datei braucht keine Datenbank und keinen API-Unterbau — der
// WOPI-Einstiegspunkt lädt sie allein.

/** Gültigkeit eines Zugriffsschlüssels: ein Arbeitstag. Collabora nutzt ihn für die ganze Bearbeitung. */
const OFFICE_TOKEN_TTL = 43200;

/** Adresse von Collabora Online, wenn in der Firmenkonfiguration nichts steht (Standard-Port am selben Rechner) */
const OFFICE_DEFAULT_SERVER_URL = 'http://127.0.0.1:9980';

/** Dateitypen für „Neues Dokument", wenn in der Firmenkonfiguration nichts steht */
const OFFICE_DEFAULT_NEW_EXTENSIONS = 'docx,xlsx,pptx';

/** … und mit dem Schalter „Freie Dateiformate für neue Dokumente" (office_free_formats): OpenDocument */
const OFFICE_FREE_NEW_EXTENSIONS = 'odt,ods,odp';

/** Wurzel aller Mandanten-Datenverzeichnisse (wie FM_DATA_BASE_DIR im Dateimanager) */
function officeDataBaseDir(): string {
    $dir = __DIR__ . '/../../data';
    return realpath($dir) ?: $dir;
}

/**
 * Datei mit dem Signier-Geheimnis: im Datenverzeichnis, weil der Webserver dort
 * in jeder Installation schreiben darf. Der Ordner wird nicht ausgeliefert, und
 * der Dateimanager reicht nur in die Unterordner der Mandanten.
 */
function officeSecretFile(): string {
    return officeDataBaseDir() . '/.office-wopi.key';
}

/**
 * Signier-Geheimnis dieser Installation: 64 zufällige Hex-Zeichen. Wird beim
 * ersten Öffnen eines Dokuments angelegt; lesbar nur für den Webserver-Benutzer
 * und seine Gruppe.
 *
 * @throws RuntimeException wenn das Geheimnis weder gelesen noch angelegt werden kann
 */
function officeSecret(): string {
    static $secret = null;
    if ($secret !== null) return $secret;

    $file = officeSecretFile();
    $read = function () use ($file): string {
        $value = is_readable($file) ? trim((string) @file_get_contents($file)) : '';
        return preg_match('/^[a-f0-9]{64}$/', $value) ? $value : '';
    };

    if (($value = $read()) === '' && !file_exists($file)) {
        // Daneben schreiben und per link() einhängen: das gelingt nur einem von
        // zwei gleichzeitigen Aufrufen, der andere liest danach dessen Wert.
        $tmp = $file . '.' . bin2hex(random_bytes(4)) . '.tmp';
        // Schon beim Anlegen nur für Besitzer und Gruppe lesbar, nicht erst nach dem chmod
        $oldUmask = umask(0137);
        $written = @file_put_contents($tmp, bin2hex(random_bytes(32)) . "\n");
        umask($oldUmask);
        if ($written !== false) {
            @chmod($tmp, 0640);
            @link($tmp, $file);
            @unlink($tmp);
        }
        $value = $read();
    }
    if ($value === '') {
        throw new RuntimeException('Office-Geheimnis nicht lesbar und nicht anlegbar: ' . $file);
    }
    return $secret = $value;
}

function officeKey(): string {
    return hash('sha256', officeSecret() . ':oserp_wopi_v2', true);
}

function officeB64Encode(string $raw): string {
    return rtrim(strtr(base64_encode($raw), '+/', '-_'), '=');
}

function officeB64Decode(string $text) {
    return base64_decode(strtr($text, '-_', '+/'), true);
}

/**
 * Kennung einer Datei gegenüber Collabora.
 *
 * Muss für dieselbe Datei immer gleich sein: Collabora erkennt daran, dass
 * zwei Benutzer dasselbe Dokument öffnen, und lässt sie gemeinsam daran
 * arbeiten. Darum der echte Pfad (Symlinks aufgelöst) relativ zum
 * Datenverzeichnis des Mandanten — nicht der Weg, über den die Datei
 * erreicht wurde.
 */
function officeFileId(string $dbname, string $relPath): string {
    return substr(hash('sha256', $dbname . "\0" . $relPath), 0, 40);
}

/**
 * Echten Pfad einer Datei relativ zum Datenverzeichnis des Mandanten ermitteln.
 *
 * @return string|null relativer Pfad, oder null wenn die Datei nicht existiert
 *                     oder außerhalb des Mandanten-Verzeichnisses liegt
 */
function officeRelPath(string $dbname, string $absPath): ?string {
    if (!preg_match('/^[a-zA-Z0-9_-]+$/', $dbname)) return null;
    $base = realpath(officeDataBaseDir() . '/' . $dbname);
    $real = realpath($absPath);
    if ($base === false || $real === false || !is_file($real)) return null;
    if (strncmp($real, $base . '/', strlen($base) + 1) !== 0) return null;
    return substr($real, strlen($base) + 1);
}

/**
 * Absoluten Pfad zu einer Datei aus Mandant + relativem Pfad — mit derselben
 * Prüfung wie officeRelPath (kein Ausbruch aus dem Mandanten-Verzeichnis).
 */
function officeAbsPath(string $dbname, string $relPath): ?string {
    if (!preg_match('/^[a-zA-Z0-9_-]+$/', $dbname)) return null;
    $base = realpath(officeDataBaseDir() . '/' . $dbname);
    if ($base === false) return null;
    $real = realpath($base . '/' . $relPath);
    if ($real === false || !is_file($real)) return null;
    if (strncmp($real, $base . '/', strlen($base) + 1) !== 0) return null;
    return $real;
}

/**
 * Zugriffsschlüssel ausstellen.
 *
 * @param array $claims db (Mandanten-DB), path (relativ zum Mandanten-Verzeichnis),
 *                      uid (Benutzer-ID), name (Anzeigename), write (bool), origin (Adresse der Oberfläche)
 * @return array ['token' => string, 'expires' => int Unix-Zeit]
 */
function officeTokenCreate(array $claims): array {
    $expires = time() + OFFICE_TOKEN_TTL;
    $payload = officeB64Encode(json_encode([
        'd' => (string) $claims['db'],
        'p' => (string) $claims['path'],
        'u' => (string) $claims['uid'],
        'n' => (string) $claims['name'],
        'w' => !empty($claims['write']) ? 1 : 0,
        'o' => (string) ($claims['origin'] ?? ''),
        'e' => $expires,
    ], JSON_UNESCAPED_UNICODE | JSON_UNESCAPED_SLASHES));
    $signature = officeB64Encode(hash_hmac('sha256', $payload, officeKey(), true));
    return ['token' => $payload . '.' . $signature, 'expires' => $expires];
}

/**
 * Zugriffsschlüssel prüfen (Signatur + Ablaufzeit).
 *
 * @return array|null die Angaben aus dem Schlüssel, oder null wenn ungültig/abgelaufen
 */
function officeTokenVerify(string $token): ?array {
    $parts = explode('.', $token);
    if (count($parts) !== 2) return null;
    [$payload, $signature] = $parts;
    $expected = officeB64Encode(hash_hmac('sha256', $payload, officeKey(), true));
    if (!hash_equals($expected, $signature)) return null;
    $json = officeB64Decode($payload);
    $claims = $json === false ? null : json_decode($json, true);
    if (!is_array($claims) || empty($claims['d']) || !isset($claims['p'], $claims['e'])) return null;
    if ((int) $claims['e'] < time()) return null;
    return $claims;
}

/** Zeitstempel im Format, das Collabora für LastModifiedTime erwartet und zurückschickt */
function officeIsoTime(int $timestamp): string {
    return gmdate('Y-m-d\TH:i:s', $timestamp) . '.000000Z';
}

/**
 * Adresse ohne abschließenden Schrägstrich; nur http/https.
 *
 * @return string leere Zeichenkette bei ungültiger Adresse
 */
function officeCleanUrl(string $url): string {
    $url = rtrim(trim($url), '/');
    return preg_match('#^https?://[^\s/]+#i', $url) ? $url : '';
}

/**
 * Was der Collabora-Server kann: je Dateiendung Anwendung, Aktionen und Editor-Pfad.
 *
 * Liest /hosting/discovery (WOPI-Discovery) und merkt das Ergebnis kurz in
 * einer Datei im Datenverzeichnis (nicht in /tmp — dort könnte jeder Benutzer
 * des Rechners eine Datei unterschieben). Die Liste ändert sich nur bei einem
 * Collabora-Update. Auch ein Fehlschlag wird gemerkt (kürzer), damit ein
 * abgeschalteter Editor nicht jede Anfrage um die Wartezeit des
 * Verbindungsversuchs verlängert. install/collabora-setup.sh löscht die Datei.
 *
 * @param string $serverUrl Adresse, unter der dieser Server Collabora erreicht
 * @return array|null ['docx' => ['app' => 'writer', 'edit' => true, 'new' => true, 'path' => '/browser/abc/cool.html?'], …]
 *                    oder null, wenn kein Editor erreichbar ist
 */
function officeDiscovery(string $serverUrl): ?array {
    $serverUrl = officeCleanUrl($serverUrl);
    if ($serverUrl === '') return null;

    $cacheFile = officeDataBaseDir() . '/.office-discovery-' . md5($serverUrl) . '.json';
    if (is_file($cacheFile)) {
        $cached = json_decode((string) @file_get_contents($cacheFile), true);
        if (is_array($cached) && is_array($cached['extensions'] ?? null)
            && isset($cached['until']) && $cached['until'] > time()) {
            return $cached['extensions'] ?: null;
        }
    }

    $extensions = officeParseDiscovery(officeHttpGet($serverUrl . '/hosting/discovery'));
    // Kurz merken: nach einem Collabora-Update ändert sich der Editor-Pfad
    $ttl = $extensions ? 120 : 60;
    @file_put_contents($cacheFile, json_encode(['until' => time() + $ttl, 'extensions' => $extensions]), LOCK_EX);
    return $extensions ?: null;
}

/**
 * WOPI-Discovery-XML auswerten.
 *
 * Je Endung zählt die erste Editor-Adresse; „edit" heißt bearbeitbar, „editnew"
 * heißt: eine leere Datei dieser Endung wird als neues Dokument geöffnet.
 *
 * @return array leeres Array bei unlesbarer Antwort
 */
function officeParseDiscovery(?string $xml): array {
    if ($xml === null || $xml === '') return [];
    $previous = libxml_use_internal_errors(true);
    $doc = simplexml_load_string($xml);
    libxml_clear_errors();
    libxml_use_internal_errors($previous);
    if ($doc === false) return [];

    $extensions = [];
    foreach ($doc->xpath('//app') ?: [] as $app) {
        $appName = (string) $app['name'];
        foreach ($app->action as $action) {
            $ext = strtolower((string) $action['ext']);
            $urlsrc = (string) $action['urlsrc'];
            if ($ext === '' || $urlsrc === '') continue;

            // Nur Pfad + Query übernehmen: Rechnername und Protokoll in der Antwort
            // sind die aus Sicht von Collabora, nicht die für den Browser.
            $path = (string) parse_url($urlsrc, PHP_URL_PATH);
            $query = (string) parse_url($urlsrc, PHP_URL_QUERY);
            if ($path === '') continue;

            if (!isset($extensions[$ext])) {
                $extensions[$ext] = ['app' => $appName, 'edit' => false, 'new' => false, 'path' => $path . '?' . $query];
            }
            $name = (string) $action['name'];
            if ($name === 'edit') $extensions[$ext]['edit'] = true;
            if ($name === 'editnew') $extensions[$ext]['new'] = true;
        }
    }
    return $extensions;
}

/**
 * Kurzer HTTP-Abruf am eigenen Netz (Discovery). Kurze Wartezeiten: der Editor
 * steht daneben oder ist aus.
 */
function officeHttpGet(string $url): ?string {
    // Collabora am selben Rechner läuft häufig mit selbst ausgestelltem
    // Zertifikat — nur dort wird es nicht geprüft. Ein entfernter Editor muss
    // ein gültiges Zertifikat haben, sonst ließe sich seine Antwort fälschen.
    $host = trim((string) parse_url($url, PHP_URL_HOST), '[]');
    $local = in_array($host, ['127.0.0.1', 'localhost', '::1'], true);

    $ch = curl_init($url);
    curl_setopt_array($ch, [
        CURLOPT_RETURNTRANSFER => true,
        CURLOPT_CONNECTTIMEOUT => 2,
        CURLOPT_TIMEOUT => 5,
        CURLOPT_FOLLOWLOCATION => false,
        CURLOPT_SSL_VERIFYPEER => !$local,
        CURLOPT_SSL_VERIFYHOST => $local ? 0 : 2,
    ]);
    $body = curl_exec($ch);
    $status = curl_getinfo($ch, CURLINFO_HTTP_CODE);
    curl_close($ch);
    return (is_string($body) && $status === 200) ? $body : null;
}
