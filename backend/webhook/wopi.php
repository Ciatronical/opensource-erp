<?php
// backend/webhook/wopi.php
//
// WOPI-Gegenstelle für Collabora Online (Office-Dokumente im Browser bearbeiten).
// KEIN Session-Check — hier ruft der Collabora-Server an, nicht der Browser.
// Zugang gibt allein der signierte Zugriffsschlüssel, den officeOpen()
// (backend/api/customer_vendor/office.php) für genau eine Datei ausstellt.
// Ohne Datenbank: Mandant, Datei, Benutzer und Schreibrecht stehen im Schlüssel.
//
// Adressen (PATH_INFO hinter dem Dateinamen):
//   GET  /webhook/wopi.php/files/<kennung>            Angaben zur Datei (CheckFileInfo)
//   GET  /webhook/wopi.php/files/<kennung>/contents   Datei holen (GetFile)
//   POST /webhook/wopi.php/files/<kennung>/contents   Datei speichern (PutFile)
// jeweils mit ?access_token=<schlüssel>
//
// Härtung: Signatur + Ablaufzeit des Schlüssels, die Kennung in der Adresse
// muss zur Datei im Schlüssel passen, realpath muss im Datenverzeichnis des
// Mandanten liegen (kein Path-Traversal), Speichern nur mit Schreibrecht.

require_once __DIR__.'/../api/config.php';
require_once __DIR__.'/../api/lib/office.php';

/** Antwort als JSON senden und beenden */
function wopiJson(int $status, array $body = []): void {
    http_response_code($status);
    header('Content-Type: application/json; charset=utf-8');
    header('Cache-Control: no-store');
    echo json_encode($body, JSON_UNESCAPED_UNICODE | JSON_UNESCAPED_SLASHES);
    exit;
}

if (OSERP_SETUP_MODE) wopiJson(503);
OserpConfig::init();

// ─────────────────────────── Adresse und Schlüssel ───────────────────────────

$pathInfo = (string) ($_SERVER['PATH_INFO'] ?? '');
if (!preg_match('#^/files/([a-f0-9]{40})(/contents)?$#', $pathInfo, $m)) wopiJson(404);
$fileId = $m[1];
$isContents = !empty($m[2]);
$method = $_SERVER['REQUEST_METHOD'] ?? 'GET';

try {
    $claims = officeTokenVerify((string) ($_GET['access_token'] ?? ''));
} catch (Throwable $e) {
    // Signier-Geheimnis nicht lesbar — kein Schlüssel kann geprüft werden
    error_log('wopi.php: ' . $e->getMessage());
    wopiJson(503);
}
if ($claims === null) wopiJson(401);

$dbname = (string) $claims['d'];
$relPath = (string) $claims['p'];
// Der Schlüssel gilt nur für die Datei, für die er ausgestellt wurde
if (!hash_equals(officeFileId($dbname, $relPath), $fileId)) wopiJson(401);

$file = officeAbsPath($dbname, $relPath);
if ($file === null) wopiJson(404);

$canWrite = !empty($claims['w']) && is_writable($file);

// ──────────────────────────────── CheckFileInfo ──────────────────────────────

if (!$isContents && $method === 'GET') {
    clearstatcache(true, $file);
    wopiJson(200, [
        'BaseFileName' => basename($file),
        'Size' => filesize($file),
        'OwnerId' => $dbname,
        'UserId' => (string) $claims['u'],
        'UserFriendlyName' => (string) $claims['n'],
        'UserCanWrite' => $canWrite,
        // „Speichern unter" würde eine zweite WOPI-Operation brauchen — Kopien legt der Dateimanager an
        'UserCanNotWriteRelative' => true,
        'LastModifiedTime' => officeIsoTime(filemtime($file)),
        // Nur diese Adresse darf dem Editor-Rahmen Nachrichten schicken (Schließen, Speichern)
        'PostMessageOrigin' => (string) ($claims['o'] ?? ''),
        'SupportsLocks' => false,
        'SupportsUpdate' => true,
        'EnableOwnerTermination' => false,
    ]);
}

// ─────────────────────────────────── GetFile ─────────────────────────────────

if ($isContents && $method === 'GET') {
    header('Content-Type: application/octet-stream');
    header('Content-Length: ' . filesize($file));
    header('Cache-Control: no-store');
    readfile($file);
    exit;
}

// ─────────────────────────────────── PutFile ─────────────────────────────────

if ($isContents && $method === 'POST') {
    if (!$canWrite) wopiJson(401);

    // Collabora schickt mit, welchen Stand es geladen hat. Wurde die Datei
    // inzwischen von anderer Stelle geändert (neu hochgeladen, per Samba
    // überschrieben), nicht stillschweigend überschreiben: 409 + Statuscode
    // 1010 lässt den Editor den Benutzer fragen.
    clearstatcache(true, $file);
    $loaded = (string) ($_SERVER['HTTP_X_COOL_WOPI_TIMESTAMP'] ?? $_SERVER['HTTP_X_LOOL_WOPI_TIMESTAMP'] ?? '');
    if ($loaded !== '') {
        $loadedTime = strtotime($loaded);
        if ($loadedTime !== false && $loadedTime !== filemtime($file)) {
            wopiJson(409, ['COOLStatusCode' => 1010, 'LOOLStatusCode' => 1010]);
        }
    }

    // Collabora nennt die Länge vorab. Ohne sie ließe sich eine abgebrochene
    // Übertragung nicht von einer vollständigen unterscheiden.
    $expected = (string) ($_SERVER['CONTENT_LENGTH'] ?? '');
    if (!ctype_digit($expected)) wopiJson(411);

    // Immer erst vollständig in eine Zwischendatei schreiben — nie direkt in
    // das Original: bricht die Übertragung ab, bleibt es unversehrt. Die
    // Zwischendatei liegt daneben (dann ist das Umbenennen ein einziger
    // Schritt); darf der Webserver im Ordner nichts anlegen, im Temp-Verzeichnis.
    $dir = dirname($file);
    $beside = is_writable($dir);
    $tmp = $beside
        ? $dir . '/.' . basename($file) . '.' . bin2hex(random_bytes(4)) . '.tmp'
        : tempnam(sys_get_temp_dir(), 'wopi');
    if (!$tmp) wopiJson(500);

    $in = fopen('php://input', 'rb');
    $out = @fopen($tmp, 'wb');
    if (!$in || !$out) {
        @unlink($tmp);
        wopiJson(500);
    }
    $written = stream_copy_to_stream($in, $out);
    $ok = $written !== false && fflush($out);
    fclose($out);
    fclose($in);

    if (!$ok || (int) $expected !== (int) $written) {
        @unlink($tmp);
        wopiJson($ok ? 400 : 500);
    }

    if ($beside) {
        // Rechte und Gruppe des Originals behalten
        @chmod($tmp, fileperms($file) & 0777);
        @chgrp($tmp, filegroup($file));
        $ok = rename($tmp, $file);
    } else {
        // Ordner nicht beschreibbar, Datei schon: Inhalt der vollständig
        // empfangenen Zwischendatei in das Original kopieren
        $ok = copy($tmp, $file);
    }
    @unlink($tmp);
    if (!$ok) wopiJson(500);

    clearstatcache(true, $file);
    wopiJson(200, ['LastModifiedTime' => officeIsoTime(filemtime($file))]);
}

// Sperren, „Speichern unter", Umbenennen: nicht angeboten (siehe CheckFileInfo)
wopiJson(501);
