<?php
// backend/webhook/part-search-extension.php
//
// Öffentliche Auslieferung der von Mozilla signierten Firefox-Erweiterung der Teilesuche.
// KEINE Sitzung, KEINE Datenbank — Firefox fragt Aktualisierungen ohne Cookies ab.
// Die Datei kommt von backend/cli/part-search-extension-sign.php und liegt in
// backend/data/part-search-extension/<host>/.
//
// Zwei Formen:
//   ?f=updates        Aktualisierungs-Manifest (JSON), das Firefox über gecko.update_url holt
//   ?f=xpi[&v=<v>]    die signierte Datei; Content-Type application/x-xpinstall ohne
//                     Content-Disposition, sonst lädt Firefox herunter statt zu installieren
//
// Härtung: nur der Host der Anfrage (streng geprüft) wählt das Verzeichnis, ausgeliefert wird
// ausschließlich die in state.json genannte Datei (Namensmuster, realpath im Verzeichnis).
// Von der Anfrage zählt kein Pfad und kein Dateiname; v ist nur ein Hinweis zum Zwischenspeichern.

require_once __DIR__.'/../api/part_search/lib/extension.php';

$form = $_GET['f'] ?? '';
if (!is_string($form) || !in_array($form, ['updates', 'xpi'], true)) {
    http_response_code(400);
    exit;
}
if (isset($_GET['v']) && (!is_string($_GET['v']) || !preg_match('/^\d{1,9}(\.\d{1,9}){0,3}$/', $_GET['v']))) {
    http_response_code(400);
    exit;
}

// Host ohne Port, in Kleinbuchstaben; alles andere (auch Adressen in eckigen Klammern) ist ungültig
$host = strtolower((string)preg_replace('/:\d{1,5}$/', '', is_string($_SERVER['HTTP_HOST'] ?? null) ? $_SERVER['HTTP_HOST'] : ''));
if (!partSearchExtensionValidHost($host)) {
    http_response_code(400);
    exit;
}

$name  = partSearchExtensionHostDir($host);
$state = $name !== null ? partSearchExtensionState($name) : null;

// Die Datei einmal öffnen und nur über das Handle weiterarbeiten: räumt der Signier-Befehl die alte
// Datei gerade weg, liefert die Anfrage entweder alles oder gar nichts (404 bzw. leeres Manifest)
$handle = $state !== null && $state['path'] !== null ? @fopen($state['path'], 'rb') : false;

if ('updates' === $form) {
    header('Content-Type: application/json; charset=utf-8');
    header('Cache-Control: no-cache');
    if ($handle === false) {
        echo '{"addons": {}}';
        exit;
    }
    fclose($handle);
    // Adresse der Installation, wie sie beim Signieren war (Port, hinter einem Proxy der öffentliche Name)
    $origin = (string)($state['origin'] ?? '');
    if (!preg_match('~^https?://[a-z0-9.-]+(:\d{1,5})?$~', $origin)) $origin = 'https://'.$host;
    echo json_encode(['addons' => [(string)$state['id'] => ['updates' => [[
        'version'     => (string)$state['version'],
        'update_link' => $origin.'/webhook/part-search-extension.php?f=xpi&v='.rawurlencode((string)$state['version']),
        'update_hash' => 'sha256:'.$state['sha256'],
        'applications' => ['gecko' => ['strict_min_version' => PART_SEARCH_EXTENSION_MIN_FIREFOX]],
    ]]]]], JSON_UNESCAPED_SLASHES);
    exit;
}

$stat = $handle !== false ? fstat($handle) : false;
if ($handle === false || $stat === false) {
    http_response_code(404);
    exit;
}
header('Content-Type: application/x-xpinstall');
header('Content-Length: '.$stat['size']);
header('Cache-Control: no-cache');
header('X-Content-Type-Options: nosniff');
fpassthru($handle);
fclose($handle);
