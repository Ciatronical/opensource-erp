#!/usr/bin/env php
<?php
// backend/tests/immo/devstack/devstack-db.php
//
// Datenbank-Helfer der Entwicklungs-Umgebung (nur Kommandozeile, wird von devstack.sh aufgerufen).
// Arbeitet ausschliesslich auf der Wegwerf-Datenbank oserp_immo_dev (Namensschutz in ImmoTestDb).
// Die Zugangsdaten kommen wie beim Test-Bootstrap aus der echten settings.ini (nie ausgegeben).
//
//   create                    oserp_immo_dev neu anlegen (Kopie der Vorlage, Standard vermietung)
//   schema [Datei]            Schema der Erweiterung einspielen (Standard: IMMO_TEST_SCHEMA oder offizielle company_schema.sql)
//   activate                  Erweiterung immo aktivieren, lxcars deaktivieren
//   checksum                  Upstall-Prüfsummen (immo) setzen, damit der Login kein Update erzwingt
//   hash <login> <passwort>   PBKDF2-Hash im Format der Auth-Datenbank

if (PHP_SAPI !== 'cli') { exit(1); }
putenv('IMMO_TEST_DB='.(getenv('DEVSTACK_DEV_DB') ?: 'oserp_immo_dev'));
error_reporting(E_ALL & ~E_WARNING);
require_once dirname(__DIR__).'/bootstrap.php';
error_reporting(E_ALL);

$cmd  = $argv[1] ?? '';
$name = ImmoTestDb::name();   // bricht ab, wenn der Name nicht mit oserp_immo_ beginnt

switch ($cmd) {
    case 'create':
        ImmoTestDb::create($name, true);
        echo "Datenbank $name angelegt (Vorlage ".ImmoTestDb::template().")\n";
        break;

    case 'schema':
        if (!empty($argv[2])) putenv('IMMO_TEST_SCHEMA='.$argv[2]);
        $db = ImmoTestDb::connect($name);
        // Zuerst die CRM-Basis (wie ein echtes Update, damit der Login kein Update verlangt), dann immo
        $crm = upstallBaseDir().'/crm';
        $t = microtime(true);
        $rc = updateDatabaseSchema([$crm.'/company_schema.sql'], ['auth' => [], 'company' => glob($crm.'/company_data/*.csv') ?: []], false, $db);
        printf("CRM-Basis aktualisiert in %.1f s (%s)\n", microtime(true) - $t, $rc['success'] ? 'ok' : 'FEHLER: '.implode('; ', array_slice($rc['errors'], 0, 3)));
        echo 'Schema-Datei: '.ImmoTestDb::schemaFile()."\n";
        $r = ImmoTestDb::applySchema($db);
        printf("Schema eingespielt in %.1f s %s\n", $r['seconds'], json_encode(ImmoTestDb::messageTypes($r['result'])));
        break;

    case 'activate':
        $db = ImmoTestDb::connect($name);
        $db->execute("INSERT INTO extensions_oserp (extension, active) VALUES ('immo', true)
                      ON CONFLICT (extension) DO UPDATE SET active = true, mtime = now()");
        $db->execute("UPDATE extensions_oserp SET active = false, mtime = now() WHERE extension = 'lxcars' AND active");
        echo 'Aktive Erweiterungen: '.implode(', ', getActiveExtensions($db))."\n";
        break;

    case 'checksum':
        $db = ImmoTestDb::connect($name);
        upstallStoreChecksums($db, ['crm', 'immo']);
        echo 'Update nötig laut Login-Prüfung: '.(upstallUpdateNeeded($db) ? 'ja' : 'nein')."\n";
        break;

    case 'hash':
        if (empty($argv[2]) || !isset($argv[3])) { fwrite(STDERR, "hash <login> <passwort>\n"); exit(2); }
        echo generate_password_hash($argv[2], $argv[3], 'PBKDF2'), "\n";
        break;

    default:
        fwrite(STDERR, "Unbekannter Befehl: $cmd\n");
        exit(2);
}
