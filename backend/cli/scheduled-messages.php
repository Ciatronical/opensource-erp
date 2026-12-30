#!/usr/bin/env php
<?php
/**
 * CLI-Script: Geplante Nachrichten senden (Später senden)
 *
 * Durchlaeuft alle Firmen und sendet die faelligen geplanten E-Mails,
 * WhatsApp-, SMS- und Telegram-Nachrichten (Tabelle scheduled_messages) ueber die Sendefunktionen
 * der Kanaele — im Namen des Mitarbeiters, der geplant hat. Die Logik steht in
 * backend/api/scheduled/scheduled.php (scheduledProcessDue).
 *
 * Aufruf:
 *   php backend/cli/scheduled-messages.php            (alle Firmen)
 *   php backend/cli/scheduled-messages.php --client 3 (nur eine Firma)
 *
 * Cron (jede Minute):
 *   * * * * * cd /home/work/opensource-erp && php backend/cli/scheduled-messages.php >> log/scheduled-messages.log 2>&1
 */

if (php_sapi_name() !== 'cli') {
    die("Dieses Script darf nur ueber die Kommandozeile ausgefuehrt werden.\n");
}

$baseDir = dirname(__DIR__) . '/api';

// Nur ein Lauf zur Zeit: Ein Versand mit grossen Anhaengen kann laenger als eine Minute dauern
$lock = fopen(sys_get_temp_dir() . '/oserp-scheduled-messages-' . md5(__DIR__) . '.lock', 'c');
if (!$lock || !flock($lock, LOCK_EX | LOCK_NB)) exit(0);

// Sendefunktionen der Kanaele und das Modul laden; inc.php (am Ende von
// index.php) will einen HTTP-Request bedienen und meldet "keine Aktion" —
// das wird verschluckt.
ob_start();
require_once $baseDir . '/customer_vendor/filemanager.php';
require_once $baseDir . '/email/imap.class.php';
require_once $baseDir . '/email/smtp.class.php';
require_once $baseDir . '/email/email.php';
require_once $baseDir . '/email/autoconfig.php';
require_once $baseDir . '/whatsapp/whatsapp.php';
require_once $baseDir . '/sms/sms_lib.php';
require_once $baseDir . '/sms/sms.php';
require_once $baseDir . '/telegram/telegram_lib.php';
require_once $baseDir . '/telegram/telegram.php';
require_once $baseDir . '/scheduled/index.php';
ob_get_clean();

$onlyId = 0;
foreach ($argv as $i => $a) {
    if ($a === '--client' && isset($argv[$i + 1])) $onlyId = intval($argv[$i + 1]);
}

function scheduledClients(): array {
    $pdo = connectPDO(DB_HOST, DB_PORT, DB_AUTH_NAME, DB_AUTH_USER, DB_AUTH_PASS);
    return $pdo->query("SELECT id, name, dbhost, dbport, dbname, dbuser, dbpasswd FROM auth.clients ORDER BY id")->fetchAll(PDO::FETCH_ASSOC);
}
function scheduledInitDb(?PDO $pdo): void {
    $prop = (new ReflectionClass('DbhCompany'))->getProperty('instance');
    $prop->setAccessible(true);
    $prop->setValue(null, $pdo ? new ApiDatabase($pdo) : null);
}

$start = date('Y-m-d H:i:s');

try {
    $clients = scheduledClients();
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
        // Firmen ohne die Tabelle (Schema-Update noch nicht gelaufen) still ueberspringen
        $has = $pdo->query("SELECT to_regclass('public.scheduled_messages') IS NOT NULL AS ok")->fetch(PDO::FETCH_ASSOC);
        if (empty($has['ok'])) continue;
        scheduledInitDb($pdo);

        $r = scheduledProcessDue(DbhCompany::begin());
        if ($r['sent'] > 0 || $r['failed'] > 0) {
            echo "[" . date('Y-m-d H:i:s') . "] [{$label}] {$r['sent']} gesendet, {$r['failed']} fehlgeschlagen\n";
        }
    } catch (Throwable $e) {
        if (companyDbMissing($e)) continue; // Firma ohne Datenbank: still ueberspringen
        echo "[{$start}] [{$label}] Fehler: " . $e->getMessage() . "\n";
    } finally {
        scheduledInitDb(null);
    }
}
