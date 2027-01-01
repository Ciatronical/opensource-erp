#!/usr/bin/env php
<?php
/**
 * CLI-Script: Kontoumsätze über EBICS abrufen
 *
 * Durchläuft alle Firmen und ruft für jedes Bankkonto mit freigeschaltetem
 * EBICS-Zugang die Umsätze seit dem letzten Abruf ab. EBICS braucht dafür
 * weder PIN noch TAN, der Abruf läuft deshalb unbeaufsichtigt. Die Logik steht
 * in backend/api/banking/ebics.php (ebicsSyncAllAccounts).
 *
 * Aufruf:
 *   php backend/cli/ebics-sync.php            (alle Firmen)
 *   php backend/cli/ebics-sync.php --client 3 (nur eine Firma)
 *
 * Cron (werktags morgens, wenn die Tagesauszüge des Vortags bereitstehen):
 *   30 6 * * 1-6 cd /home/work/opensource-erp && php backend/cli/ebics-sync.php >> log/ebics-sync.log 2>&1
 */

if (php_sapi_name() !== 'cli') {
    die("Dieses Script darf nur ueber die Kommandozeile ausgefuehrt werden.\n");
}

$baseDir = dirname(__DIR__) . '/api';

// Nur ein Lauf zur Zeit
$lock = fopen(sys_get_temp_dir() . '/oserp-ebics-sync-' . md5(__DIR__) . '.lock', 'c');
if (!$lock || !flock($lock, LOCK_EX | LOCK_NB)) exit(0);

// Banking-Modul laden; inc.php (am Ende von index.php) will einen HTTP-Request
// bedienen und meldet "keine Aktion" — das wird verschluckt.
ob_start();
require_once $baseDir . '/banking/index.php';
ob_get_clean();

$onlyId = 0;
foreach ($argv as $i => $a) {
    if ($a === '--client' && isset($argv[$i + 1])) $onlyId = intval($argv[$i + 1]);
}

function ebicsSyncClients(): array {
    $pdo = connectPDO(DB_HOST, DB_PORT, DB_AUTH_NAME, DB_AUTH_USER, DB_AUTH_PASS);
    return $pdo->query("SELECT id, name, dbhost, dbport, dbname, dbuser, dbpasswd FROM auth.clients ORDER BY id")->fetchAll(PDO::FETCH_ASSOC);
}
function ebicsSyncInitDb(?PDO $pdo): void {
    $prop = (new ReflectionClass('DbhCompany'))->getProperty('instance');
    $prop->setAccessible(true);
    $prop->setValue(null, $pdo ? new ApiDatabase($pdo) : null);
}

$start = date('Y-m-d H:i:s');

try {
    $clients = ebicsSyncClients();
} catch (Throwable $e) {
    echo "[{$start}] [FEHLER] Auth-DB nicht erreichbar: " . $e->getMessage() . "\n";
    exit(1);
}

foreach ($clients as $client) {
    if ($onlyId && intval($client['id']) !== $onlyId) continue;
    $label = $client['name'] ?? ('ID ' . $client['id']);
    try {
        $pdo = connectPDO($client['dbhost'], $client['dbport'], $client['dbname'], $client['dbuser'], $client['dbpasswd']);
        if (backgroundServicesDisabled($pdo)) continue; // Test-DB: Dienste aus
        // Firmen ohne die Tabelle (Schema-Update noch nicht gelaufen) oder ohne EBICS-Zugang still überspringen
        $has = $pdo->query("SELECT to_regclass('public.bank_account_ebics') IS NOT NULL AS ok")->fetch(PDO::FETCH_ASSOC);
        if (empty($has['ok'])) continue;
        $any = $pdo->query("SELECT EXISTS(SELECT 1 FROM bank_account_ebics WHERE enabled AND status = 'active') AS ok")->fetch(PDO::FETCH_ASSOC);
        if (empty($any['ok'])) continue;
        if (!ebicsLoadLibrary()) {
            echo "[{$start}] [{$label}] EBICS-Bibliothek fehlt (composer install, PHP-Erweiterungen bcmath und zip)\n";
            continue;
        }
        ebicsSyncInitDb($pdo);

        foreach (ebicsSyncAllAccounts(DbhCompany::begin()) as $r) {
            if (isset($r['error'])) {
                echo "[" . date('Y-m-d H:i:s') . "] [{$label}] {$r['name']}: Fehler: {$r['error']}\n";
            } elseif ($r['imported_count'] > 0) {
                echo "[" . date('Y-m-d H:i:s') . "] [{$label}] {$r['name']}: {$r['imported_count']} neue Umsätze\n";
            }
        }
    } catch (Throwable $e) {
        if (companyDbMissing($e)) continue; // Firma ohne Datenbank: still überspringen
        echo "[{$start}] [{$label}] Fehler: " . $e->getMessage() . "\n";
    } finally {
        ebicsSyncInitDb(null);
    }
}
