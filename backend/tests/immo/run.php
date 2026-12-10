#!/usr/bin/env php
<?php
// backend/tests/immo/run.php

/**
 * Automatisierte Tests der Erweiterung "immo" (Immoabrechnung)
 *
 * Aufruf:  php backend/tests/immo/run.php [--keep] [--no-reset] [--only <muster>]
 *   --keep        Test-Datenbank am Ende behalten (Standard: sie wird nach dem Lauf gelöscht)
 *   --no-reset    vorhandene Test-Datenbank weiterverwenden, nur das Schema neu einspielen (schnelle Iteration);
 *                 die Datenbank bleibt dabei immer bestehen
 *   --only <m>    nur Testdateien, deren Name <m> enthält
 *
 * Ablauf: Wegwerf-Datenbank (IMMO_TEST_DB, Standard oserp_immo_test, Kopie von IMMO_TEST_TEMPLATE, Standard
 * vermietung) anlegen, company_schema.sql zweimal über updateDatabaseSchema() einspielen, danach
 * sql/*.sql in Namensreihenfolge per psql (ON_ERROR_STOP). Jede Testdatei läuft in BEGIN ... ROLLBACK, meldet
 * Fehler per RAISE EXCEPTION und Erfolg per RAISE NOTICE 'OK <name>'.
 * Exit 0 = alles bestanden, 1 = Fehler.
 */

error_reporting(E_ALL & ~E_WARNING);   // logging.php meldet sonst fehlende Schreibrechte auf das API-Log
require_once __DIR__.'/bootstrap.php';
error_reporting(E_ALL);

$opts = ['keep' => false, 'no-reset' => false, 'only' => null];
for ($i = 1; $i < $argc; $i++) {
    switch ($argv[$i]) {
        case '--keep': $opts['keep'] = true; break;
        case '--no-reset': $opts['no-reset'] = true; break;
        case '--only': $opts['only'] = $argv[++$i] ?? ''; break;
        default: fwrite(STDERR, "Unbekannte Option {$argv[$i]}\n"); exit(2);
    }
}

$name = ImmoTestDb::name();
$created = ImmoTestDb::create($name, !$opts['no-reset']);
echo $created ? "Test-Datenbank $name neu angelegt (Vorlage ".ImmoTestDb::template().")\n" : "Test-Datenbank $name wird weiterverwendet\n";
$db = ImmoTestDb::connect($name);

try {
    $runs = $created ? 2 : 1;
    for ($i = 1; $i <= $runs; $i++) {
        $r = ImmoTestDb::applySchema($db);
        $label = ($created && $i === 1) ? 'Erstlauf' : (($created) ? 'Folgelauf' : 'Schema-Lauf');
        printf("%-10s %6.1f s  %s\n", $label, $r['seconds'], json_encode(ImmoTestDb::messageTypes($r['result'])));
    }
} catch (Throwable $e) {
    fwrite(STDERR, 'FEHLER: '.$e->getMessage()."\n");
    exit(1);
}

$files = glob(__DIR__.'/sql/*.sql');
sort($files);
$ok = 0;
$failed = [];
foreach ($files as $f) {
    $base = basename($f, '.sql');
    if ($opts['only'] !== null && strpos($base, $opts['only']) === false) continue;
    $a = ImmoTestDb::pgArgs();
    [$rc, , $err] = ImmoTestDb::sh("psql $a -X -q -v ON_ERROR_STOP=1 -d ".escapeshellarg($name).' -f '.escapeshellarg($f));
    $hasOk = (bool)preg_match('/NOTICE:\s+OK\b/', $err);
    if ($rc === 0 && $hasOk) {
        $ok++;
        preg_match_all('/NOTICE:\s+(OK[^\n]*)/', $err, $m);
        printf("  bestanden    %s (%d Meldungen)\n", $base, count($m[1]));
    } else {
        $failed[] = $base;
        $msg = preg_replace('/^psql:[^:]+:\d+:\s*/m', '', trim($err));
        printf("  FEHLGESCHLAGEN %s\n%s\n", $base, preg_replace('/^/m', '      ', substr($msg, 0, 1500)));
    }
}
$keep = $opts['keep'] || $opts['no-reset'];
unset($db);
if (!$keep) ImmoTestDb::drop($name);
printf("\nZusammenfassung: %d bestanden, %d fehlgeschlagen (Datenbank %s %s)\n", $ok, count($failed), $name, $keep ? 'behalten' : 'gelöscht');
exit($failed ? 1 : 0);
