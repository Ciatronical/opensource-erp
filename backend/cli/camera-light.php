#!/usr/bin/env php
<?php
/**
 * CLI-Script: Lichtautomatik der Videoüberwachung
 *
 * Wird vom Kamera-Monitor (backend/services/camera-monitor/camera_monitor.py) aufgerufen:
 * sobald eine Kamera eine Person erkennt (und danach etwa alle 30 Sekunden, solange sie zu
 * sehen ist) und einmal zu Beginn jeder Alarmzeit. Welche Lichter angehen und wie lange,
 * entscheidet die Datenbank (camera_light_claim); geschaltet und protokolliert wird in
 * backend/api/camera/light.php.
 *
 * Aufruf:
 *   php backend/cli/camera-light.php --db=<Firmendatenbank> --camera=<Kamera-ID> [--zones=<a,b>] [--event=<Ereignis-ID>] [--probe]
 *   php backend/cli/camera-light.php --db=<Firmendatenbank> --sweep
 *
 * --zones  Alarmbereiche der Kamera, in denen die Person steht (zone_key, durch Komma getrennt)
 * --probe  Nachsehen ohne Bewegung im Bild: verlängert das Licht nur außerhalb der Alarmzeit
 * --sweep  Beginn der Alarmzeit: Lichter ausschalten, die ohne Zeitschaltung brennen
 *
 * Rückgabewert: 0 = erledigt (auch wenn nichts zu schalten war), 1 = Fehler
 */

if (php_sapi_name() !== 'cli') {
    die("Dieses Script darf nur über die Kommandozeile ausgeführt werden.\n");
}

$opts = getopt('', ['db:', 'camera:', 'zones:', 'event:', 'probe', 'sweep']);
$dbName = $opts['db'] ?? '';
$cameraId = (int)($opts['camera'] ?? 0);
$sweep = isset($opts['sweep']);
if ($dbName === '' || (!$sweep && $cameraId <= 0)) {
    fwrite(STDERR, "Aufruf: camera-light.php --db=<Firmendatenbank> --camera=<Kamera-ID> [--zones=<a,b>] [--event=<Ereignis-ID>] [--probe]\n"
                 ."        camera-light.php --db=<Firmendatenbank> --sweep\n");
    exit(1);
}
$zoneKeys = array_values(array_filter(array_map('trim', explode(',', $opts['zones'] ?? '')), fn($z) => $z !== ''));
$eventId = trim($opts['event'] ?? '');

$baseDir = dirname(__DIR__).'/api';

// Einzelne Komponenten laden (OHNE api.call.php, das dispatcht HTTP-Requests)
require_once $baseDir.'/error.php'; // resultInfo()
require_once $baseDir.'/config.php';
require_once $baseDir.'/logging.php';
require_once $baseDir.'/database.php';
require_once $baseDir.'/session.php';
require_once $baseDir.'/camera/light.php';

try {
    $auth = connectPDO(DB_HOST, DB_PORT, DB_AUTH_NAME, DB_AUTH_USER, DB_AUTH_PASS);
    $stmt = $auth->prepare("SELECT dbhost, dbport, dbname, dbuser, dbpasswd FROM auth.clients WHERE dbname = :dbname ORDER BY id LIMIT 1");
    $stmt->execute([':dbname' => $dbName]);
    $client = $stmt->fetch(PDO::FETCH_ASSOC);
    if (!$client) {
        echo "Firmendatenbank '{$dbName}' ist nicht bekannt\n";
        exit(1);
    }

    $pdo = connectPDO($client['dbhost'], $client['dbport'], $client['dbname'], $client['dbuser'], $client['dbpasswd']);

    // DbhCompany-Singleton ohne Sitzung initialisieren (wie camera-rule-action.php)
    $prop = (new ReflectionClass('DbhCompany'))->getProperty('instance');
    $prop->setAccessible(true);
    $prop->setValue(null, new ApiDatabase($pdo));

    $done = $sweep
        ? _cameraLightSweep()
        : _cameraLightPersonSeen($cameraId, $zoneKeys, $eventId !== '' ? $eventId : null, isset($opts['probe']));

    // Nur melden, was im Journal weiterhilft: Einschalten, Ausschalten und Fehler, keine Verlängerungen
    $failed = false;
    foreach ($done as $light) {
        if (!$light['success']) {
            $failed = true;
            echo "Licht '{$light['name']}': nicht geschaltet — {$light['message']}\n";
        } elseif ($sweep) {
            echo "Licht '{$light['name']}': zu Beginn der Alarmzeit ausgeschaltet\n";
        } elseif (!empty($light['announce'])) {
            echo "Licht '{$light['name']}': {$light['message']}\n";
        }
    }
    exit($failed ? 1 : 0);
} catch (Throwable $e) {
    while (ob_get_level() > 0) ob_end_clean();
    echo "Lichtautomatik: Fehler — ".$e->getMessage()."\n";
    exit(1);
}
