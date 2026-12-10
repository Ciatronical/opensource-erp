#!/usr/bin/env php
<?php
// tools/oserp-immo-worker.php

/**
 * Worker der Immoabrechnung (Kommandozeile): KI-Warteschlange abarbeiten und Taktgeber auslösen
 *
 * Holt Aufträge über die SQL-Funktion immo_ai_claim (Einwilligung, Auftragsverarbeitung, Schalter und Typsperre
 * prüft die Datenbank), ruft die Anthropic Messages API mit den Dokumenten auf und gibt das Ergebnis über
 * immo_ai_finish zurück; dort entstehen die Vorschläge. Mit --tick läuft vorher der Taktgeber immo_tick
 * (Wiedervorlagen, Fristen, Sollstellung, Empfehlungen). Mandanten mit background_services_disabled (Test-Klone)
 * werden übersprungen.
 *
 * Aufruf:
 *   php tools/oserp-immo-worker.php --client 10 --once            Warteschlange einmal abarbeiten
 *   php tools/oserp-immo-worker.php --client 10 --once --tick     erst Taktgeber, dann Warteschlange (Cron)
 *   php tools/oserp-immo-worker.php --client 10                   Dauerlauf (systemd): alle 10 s nachsehen, Takt alle 15 Minuten
 *   php tools/oserp-immo-worker.php --once --tick                 alle Mandanten mit der Erweiterung
 *
 * Optionen:
 *   --client ID        nur dieser Mandant (sonst alle Mandanten mit der Erweiterung immo)
 *   --once             ein Durchlauf, dann Ende (ohne: Dauerlauf bis SIGTERM)
 *   --limit N          Höchstzahl der Aufträge je Durchlauf (Standard 10)
 *   --tick             Taktgeber immo_tick ausführen (bei Dauerlauf alle --tick-interval Sekunden)
 *   --tick-interval S  Abstand des Taktgebers im Dauerlauf (Standard 900)
 *   --max-seconds S    Zeitbudget je Durchlauf (Standard 240)
 *   --job ID           (aus der Oberfläche) bis dieser Auftrag nicht mehr wartet; übergeht die Sperre für Test-Datenbanken
 *   --source NAME      Herkunft des Laufs für die Meldung (cron, ui)
 *   --settings-file F  abweichende Datei in backend/config/ (Entwicklung)
 *   --help
 *
 * Schutz gegen Parallelläufe: Cron-Läufe nehmen eine Sperre der Datenbank (pg_try_advisory_lock); läuft schon einer,
 * endet der nächste sofort. Aufträge verteilt die Datenbank mit FOR UPDATE SKIP LOCKED, auch parallele Läufe der
 * Oberfläche bearbeiten nie denselben Auftrag. Die Ausgabe enthält nie Dokumentinhalte oder Zugangsdaten.
 *
 * Exit 0 = erfolgreich (auch ohne Aufträge), 1 = Fehler.
 */

if (PHP_SAPI !== 'cli') {
    fwrite(STDERR, "Nur auf der Kommandozeile ausführbar\n");
    exit(1);
}

$opt = getopt('', ['client:', 'once', 'limit:', 'tick', 'tick-interval:', 'max-seconds:', 'job:', 'source:', 'settings-file:', 'help']);
if ($opt === false || isset($opt['help'])) {
    fwrite(STDOUT, "Aufruf: php tools/oserp-immo-worker.php [--client ID] [--once] [--limit N] [--tick] [--tick-interval S] [--max-seconds S] [--job ID] [--settings-file DATEI]\n");
    exit($opt === false ? 1 : 0);
}
if (!empty($opt['settings-file'])) {
    if (!preg_match('/^[A-Za-z0-9._-]+$/', (string)$opt['settings-file'])) {
        fwrite(STDERR, "Ungültiger Name der Einstellungsdatei\n");
        exit(1);
    }
    putenv('OSERP_SETTINGS_INI_FILE='.$opt['settings-file']);
}

// Dokumente bis 24 MB werden als base64 in einer Anfrage versendet
if ((int)ini_get('memory_limit') !== -1 && (int)ini_get('memory_limit') < 512) {
    ini_set('memory_limit', '512M');
}

$apiDir = dirname(__DIR__).'/backend/api';

// inc.php definiert resultInfo/ApiError und lädt Konfiguration, Datenbank und Sitzung; ohne 'action' gibt api.call.php
// einmal API_ACTION_NOT_SPECIFIED aus, das hier verworfen wird.
ob_start();
require_once $apiDir.'/immo/immo.php';
require_once $apiDir.'/immo/documents.php';
require_once $apiDir.'/immo/ai.php';
require_once $apiDir.'/immo/einvoice.php';
require_once $apiDir.'/immo/worker.php';
require_once $apiDir.'/inc.php';
ob_end_clean();

/**
 * Meldung mit Zeitstempel
 *
 * @param string $client Bezeichnung des Mandanten
 * @param string $msg    Meldung (ohne Inhalte)
 */
function immoWorkerSay(string $client, string $msg): void {
    echo '['.date('Y-m-d H:i:s').'] ['.$client.'] '.$msg."\n";
}

/**
 * Mandanten aus der Auth-Datenbank (optional nur einer)
 *
 * @param int|null $only Mandanten-ID
 * @return array
 */
function immoWorkerClients(?int $only): array {
    $pdo = connectPDO(DB_HOST, DB_PORT, DB_AUTH_NAME, DB_AUTH_USER, DB_AUTH_PASS);
    $st  = $pdo->prepare('SELECT id, name, dbhost, dbport, dbname, dbuser, dbpasswd FROM auth.clients WHERE (CAST(:id AS integer) IS NULL OR id = CAST(:id2 AS integer)) ORDER BY id');
    $st->execute([':id' => $only, ':id2' => $only]);
    return $st->fetchAll(PDO::FETCH_ASSOC);
}

/**
 * Setzt die Firmen-Datenbank der Singleton-Klasse (kein Anmelden im Kommandozeilenbetrieb)
 *
 * @param PDO $pdo Verbindung
 */
function immoWorkerSetDb(PDO $pdo): void {
    $prop = (new ReflectionClass('DbhCompany'))->getProperty('instance');
    $prop->setAccessible(true);
    $prop->setValue(null, new ApiDatabase($pdo));
    DbhCompany::setActor(DbhCompany::begin(), null, 'cron:immo-worker');
}

/**
 * Ein Durchlauf für einen Mandanten
 *
 * @param array $client Zeile aus auth.clients
 * @param array $opt    Optionen der Kommandozeile
 * @param bool  $tick   Taktgeber ausführen
 * @return bool true ohne Fehler
 */
function immoWorkerPass(array $client, array $opt, bool $tick): bool {
    $name = (string)($client['name'] ?? ('ID '.$client['id']));
    try {
        $pdo = connectPDO($client['dbhost'], $client['dbport'], $client['dbname'], $client['dbuser'], $client['dbpasswd']);
    } catch (PDOException $e) {
        immoWorkerSay($name, 'übersprungen: Datenbank nicht erreichbar');
        return true;
    }
    $viaJob = isset($opt['job']);
    // Test-Klone: keine Hintergrunddienste (ausser dem ausdrücklichen Klick in der Oberfläche)
    if (!$viaJob && backgroundServicesDisabled($pdo)) {
        return true;
    }
    $has = $pdo->query("SELECT to_regclass('public.ai_jobs_immo') IS NOT NULL AND to_regprocedure('immo_tick(jsonb)') IS NOT NULL")->fetchColumn();
    if (!in_array($has, [true, 't', '1', 1], true)) {
        return true;   // Mandant ohne die Erweiterung
    }
    immoWorkerSetDb($pdo);
    $db = DbhCompany::begin();
    $ok = true;
    $locked = false;
    try {
        if (!$viaJob) {
            if (!ImmoWorker::lock($db)) {
                immoWorkerSay($name, 'läuft bereits (Sperre der Datenbank), übersprungen');
                return true;
            }
            $locked = true;
        }
        if ($tick) {
            $t = ImmoWorker::tick($db);
            if (!empty($t['skipped'])) {
                immoWorkerSay($name, 'Takt übersprungen: '.($t['reason'] ?? 'läuft schon'));
            } else {
                $errs = is_array($t['errors'] ?? null) ? $t['errors'] : [];
                immoWorkerSay($name, 'Takt: '.json_encode($t['steps'] ?? new stdClass(), JSON_UNESCAPED_UNICODE).' in '.(int)($t['duration_ms'] ?? 0).' ms'
                    .($errs ? ', Fehler in '.count($errs).' Schritt(en): '.implode(', ', array_map(fn($e) => (string)($e['step'] ?? '?'), $errs)) : ''));
                if ($errs) $ok = false;
            }
        }
        $sum = ImmoWorker::runQueue($db, [
            'limit'       => (int)($opt['limit'] ?? 10),
            'max_seconds' => (int)($opt['max-seconds'] ?? 240),
            'job'         => $viaJob ? (int)$opt['job'] : null,
            'log'         => fn(string $m) => immoWorkerSay($name, $m),
        ]);
        if ($sum['processed'] > 0) {
            immoWorkerSay($name, sprintf('Warteschlange: %d bearbeitet (%d fertig, %d Fehler, %d zur Wiederholung)', $sum['processed'], $sum['done'], $sum['error'], $sum['retry']));
        }
    } catch (ImmoApiFailure $f) {
        immoWorkerSay($name, 'Fehler '.$f->code.': '.$f->getMessage());
        $ok = false;
    } catch (\Throwable $e) {
        immoWorkerSay($name, 'Fehler '.get_class($e).': '.mb_substr($e->getMessage(), 0, 300));
        $ok = false;
    } finally {
        if ($locked) {
            try { ImmoWorker::unlock($db); } catch (\Throwable $e) { /* Verbindung endet ohnehin */ }
        }
    }
    return $ok;
}

// --- Hauptprogramm ---

try {
    $clients = immoWorkerClients(isset($opt['client']) ? (int)$opt['client'] : null);
} catch (\Throwable $e) {
    fwrite(STDERR, "Auth-Datenbank nicht erreichbar\n");
    exit(1);
}
if (!$clients) {
    fwrite(STDERR, "Kein Mandant gefunden\n");
    exit(1);
}

$once = isset($opt['once']);
$tickOpt = isset($opt['tick']);
if (!$once && count($clients) > 1) {
    fwrite(STDERR, "Der Dauerlauf verlangt --client (eine Datenbankverbindung je Prozess)\n");
    exit(1);
}

$exit = 0;
if ($once) {
    if (count($clients) > 1) {
        // je Mandant ein eigener Prozess: Ablageverzeichnis und Verbindung werden je Prozess zwischengespeichert
        foreach ($clients as $c) {
            $cmd = escapeshellarg(PHP_BINARY).' '.escapeshellarg(__FILE__).' --client '.(int)$c['id'].' --once';
            foreach (['limit', 'max-seconds', 'settings-file'] as $k) {
                if (isset($opt[$k])) $cmd .= ' --'.$k.' '.escapeshellarg((string)$opt[$k]);
            }
            if ($tickOpt) $cmd .= ' --tick';
            passthru($cmd, $rc);
            if ($rc !== 0) $exit = 1;
        }
        exit($exit);
    }
    if (!immoWorkerPass($clients[0], $opt, $tickOpt)) $exit = 1;
    exit($exit);
}

// Dauerlauf für einen Mandanten
$stop = false;
if (function_exists('pcntl_signal')) {
    pcntl_async_signals(true);
    foreach ([SIGTERM, SIGINT] as $sig) {
        pcntl_signal($sig, function () use (&$stop) { $stop = true; });
    }
}
$interval = max(60, (int)($opt['tick-interval'] ?? 900));
$lastTick = 0;
while (!$stop) {
    $doTick = $tickOpt && (time() - $lastTick >= $interval);
    if (!immoWorkerPass($clients[0], $opt, $doTick)) $exit = 1;
    if ($doTick) $lastTick = time();
    for ($i = 0; $i < 10 && !$stop; $i++) {
        sleep(1);
    }
}
exit($exit);
