#!/usr/bin/env php
<?php
// tools/oserp-immo-dispatch.php

/**
 * Versandarbeiter der Immoabrechnung (Kommandozeile): E-Mail, E-Brief und Selbstdruck
 *
 * Arbeitet die wartenden Versandzeilen ab (siehe backend/api/immo/dispatch.php). SICHERHEIT: Im Testmodus (Standard; erzwungen
 * in Datenbanken oserp_immo_* und bei gesperrten Hintergrunddiensten) geht nichts hinaus, E-Mails werden als .eml, Briefe als
 * PDF im Datenverzeichnis des Mandanten abgelegt.
 *
 * Aufruf:
 *   php tools/oserp-immo-dispatch.php --client 10 [--limit 20] [--force-test] [--settings-file F]
 *   php tools/oserp-immo-dispatch.php                alle Mandanten mit der Erweiterung
 * Cron-Beispiel: * * * * * cd /var/www/opensource-erp && php tools/oserp-immo-dispatch.php >> log/immo-dispatch.log 2>&1
 *
 * Exit 0 = erfolgreich (auch ohne Aufträge), 1 = Fehler.
 */

if (PHP_SAPI !== 'cli') {
    fwrite(STDERR, "Nur auf der Kommandozeile ausführbar\n");
    exit(1);
}
$opt = getopt('', ['client:', 'limit:', 'force-test', 'settings-file:', 'help']);
if ($opt === false || isset($opt['help'])) {
    fwrite(STDOUT, "Aufruf: php tools/oserp-immo-dispatch.php [--client ID] [--limit N] [--force-test] [--settings-file DATEI]\n");
    exit($opt === false ? 1 : 0);
}
if (!empty($opt['settings-file'])) {
    if (!preg_match('/^[A-Za-z0-9._-]+$/', (string)$opt['settings-file'])) {
        fwrite(STDERR, "Ungültiger Name der Einstellungsdatei\n");
        exit(1);
    }
    putenv('OSERP_SETTINGS_INI_FILE='.$opt['settings-file']);
}
$apiDir = dirname(__DIR__).'/backend/api';
ob_start();
require_once $apiDir.'/immo/immo.php';
require_once $apiDir.'/immo/dispatch.php';
require_once $apiDir.'/inc.php';
ob_end_clean();

try {
    $pdo = connectPDO(DB_HOST, DB_PORT, DB_AUTH_NAME, DB_AUTH_USER, DB_AUTH_PASS);
    $st = $pdo->prepare('SELECT id, name, dbhost, dbport, dbname, dbuser, dbpasswd FROM auth.clients WHERE (CAST(:id AS integer) IS NULL OR id = CAST(:id2 AS integer)) ORDER BY id');
    $only = isset($opt['client']) ? (int)$opt['client'] : null;
    $st->execute([':id' => $only, ':id2' => $only]);
    $clients = $st->fetchAll(PDO::FETCH_ASSOC);
} catch (\Throwable $e) {
    fwrite(STDERR, "Auth-Datenbank nicht erreichbar\n");
    exit(1);
}
if (!$clients) {
    fwrite(STDERR, "Kein Mandant gefunden\n");
    exit(1);
}
if (count($clients) > 1) {
    // je Mandant ein eigener Prozess (Singleton der Datenbankverbindung)
    $exit = 0;
    foreach ($clients as $c) {
        $cmd = escapeshellarg(PHP_BINARY).' '.escapeshellarg(__FILE__).' --client '.(int)$c['id'];
        foreach (['limit', 'settings-file'] as $k) if (isset($opt[$k])) $cmd .= ' --'.$k.' '.escapeshellarg((string)$opt[$k]);
        if (isset($opt['force-test'])) $cmd .= ' --force-test';
        passthru($cmd, $rc);
        if ($rc !== 0) $exit = 1;
    }
    exit($exit);
}
$c = $clients[0];
$name = (string)($c['name'] ?? ('ID '.$c['id']));
try {
    $pdo = connectPDO($c['dbhost'], $c['dbport'], $c['dbname'], $c['dbuser'], $c['dbpasswd']);
} catch (PDOException $e) {
    echo '['.date('Y-m-d H:i:s')."] [$name] übersprungen: Datenbank nicht erreichbar\n";
    exit(0);
}
$has = $pdo->query("SELECT to_regclass('public.dispatches_immo') IS NOT NULL")->fetchColumn();
if (!in_array($has, [true, 't', '1', 1], true)) {
    exit(0);   // Mandant ohne die Erweiterung
}
$prop = (new ReflectionClass('DbhCompany'))->getProperty('instance');
$prop->setAccessible(true);
$prop->setValue(null, new ApiDatabase($pdo));
DbhCompany::setActor(DbhCompany::begin(), null, 'cron:immo-dispatch');
try {
    $sum = ImmoDispatch::process(DbhCompany::begin(), (int)($opt['limit'] ?? 20), ['force_test' => isset($opt['force-test'])]);
    if ($sum['processed'] > 0 || $sum['not_configured'] > 0 || $sum['failed'] > 0) {
        echo '['.date('Y-m-d H:i:s')."] [$name] Versand ({$sum['mode']}".($sum['reason'] !== '' ? ': '.$sum['reason'] : '').'): '
            .json_encode(array_diff_key($sum, ['mode' => 1, 'forced' => 1, 'reason' => 1]), JSON_UNESCAPED_UNICODE)."\n";
    }
    exit($sum['failed'] > 0 ? 1 : 0);
} catch (\Throwable $e) {
    echo '['.date('Y-m-d H:i:s')."] [$name] Fehler: ".mb_substr($e->getMessage(), 0, 300)."\n";
    exit(1);
}
