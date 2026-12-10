<?php
// backend/tests/immo/devstack/services/w3_dispatch_test.php
//
// Sicherheitsprüfung des Versands (w3), nichts verlässt den Rechner:
//  - Testmodus: kein Netzwerkaufruf (lokaler Fang-Server bekommt nichts, Anbieter-URLs werden nicht erreicht)
//  - Livepfad im Prozess gegen einen lokalen SMTP-Fang-Server: zwei Läufe gleichzeitig senden genau eine E-Mail (Sperre je Sendung),
//    Fehler eines Empfängers blockiert die anderen, Status danach korrekt, zweiter Lauf sendet nichts mehr
//  - dispatch_mode live lässt sich in oserp_immo_* nie wirksam setzen
// Aufruf: php backend/tests/immo/devstack/services/w3_dispatch_test.php

require __DIR__.'/ai_lib.php';
$root = dirname(__DIR__, 5);
$tmp = '/tmp/claude-1000/s/401206789902/scratchpad/immo/work/w3';
@mkdir($tmp, 0700, true);
ob_start();
putenv('OSERP_SETTINGS_INI_FILE=immo-dev.ini');
require_once $root.'/backend/api/immo/immo.php';
require_once $root.'/backend/api/immo/lib/latex.php';
require_once $root.'/backend/api/immo/print.php';
require_once $root.'/backend/api/immo/dispatch.php';
require_once $root.'/backend/api/inc.php';
ob_end_clean();

k1_sql("DELETE FROM dispatch_events_immo WHERE dispatch_id IN (SELECT id FROM dispatches_immo WHERE note = 'W3')");
k1_sql("DELETE FROM dispatches_immo WHERE note = 'W3'");

$port = 18794;
@unlink("$tmp/smtp_count.txt"); @unlink("$tmp/smtp_rcpt.log");
$srv = proc_open([PHP_BINARY, __DIR__.'/w3_smtp_catcher.php', (string)$port, $tmp, '1500', 'bad@example.invalid'], [0 => ['file', '/dev/null', 'r'], 1 => ['file', "$tmp/catcher.log", 'a'], 2 => ['file', "$tmp/catcher.log", 'a']], $pp);
usleep(500000);
register_shutdown_function(function () use ($srv) { if (getenv("W3_KEEP")) return; @proc_terminate($srv); k1_sql("DELETE FROM dispatch_events_immo WHERE dispatch_id IN (SELECT id FROM dispatches_immo WHERE note = 'W3')"); k1_sql("DELETE FROM dispatches_immo WHERE note = 'W3'"); });
$count = fn() => (int)@file_get_contents("$tmp/smtp_count.txt");

$cid = (int)k1_sql("SELECT id FROM communications_immo WHERE status_code = 'draft' ORDER BY id LIMIT 1");
$r = k1_action('immoPrintLetter', ['communication_id' => $cid, 'store' => true]);
$docId = (int)($r['payload']['results']['document_id'] ?? 0);
k1_check('Dokument für den Versand vorhanden', $docId > 0, json_encode($r['text'] ?? ''));
$owner = k1_sql("SELECT owner_id FROM communications_immo WHERE id = $cid");
$seq = 0;
$mk = function (string $mail, string $ch = 'email') use ($cid, $docId, $owner, &$seq): int {
    $eids = array_map('intval', explode("\n", k1_sql("SELECT c.id FROM communications_immo c WHERE NOT EXISTS (SELECT 1 FROM dispatches_immo d WHERE d.entity_type = 'communication' AND d.entity_id = c.id AND d.channel_code = 'email') ORDER BY c.id LIMIT 4")));
    $eid = $eids[$seq++];
    $owner = k1_sql("SELECT owner_id FROM communications_immo WHERE id = $eid");
    $id = (int)k1_sql("INSERT INTO dispatches_immo (entity_type, entity_id, owner_id, communication_id, document_id, channel_code, status_code, recipient_name, recipient_email, recipient_address, subject, body_snapshot, note)
        VALUES ('communication', $eid, $owner, $eid, $docId, '$ch', 'draft', 'Mieter A', '$mail', 'Musterstrasse 1, 12345 Musterstadt', 'W3 Test', 'Guten Tag', 'W3') RETURNING id");
    k1_action('immoCall', ['fn' => 'immoDispatchStatus', 'payload' => ['dispatch_id' => $id, 'event' => ['event_code' => 'queued']]]);
    return $id;
};

echo "== 1. Testmodus: nichts geht hinaus\n";
$a = $mk('w3-a@example.invalid');
$run = k1_action('immoDispatchRun', ['limit' => 50]);
$s = $run['payload']['results'] ?? [];
k1_check('Testmodus erzwungen', ($s['mode'] ?? '') === 'test' && !empty($s['forced']), json_encode($s));
k1_check('Fang-Server hat nichts erhalten', $count() === 0);
k1_check('Zeile nicht als gesendet markiert', k1_sql("SELECT status_code||'|'||COALESCE(sent_at::text,'') FROM dispatches_immo WHERE id = $a") === 'queued|');
$src = file_get_contents($root.'/backend/api/immo/dispatch.php');
k1_check('Livezweig (SMTP/Briefdienst) steht im Code erst hinter if (!$live)-Rückkehr', strpos($src, '$smtp = _createSmtpClient') > strpos($src, 'if (!$live) {'));
k1_sql("UPDATE dispatches_immo SET provider_status = NULL WHERE id = $a");

echo "== 2. Livepfad gegen lokalen Fang-Server: zwei Läufe gleichzeitig\n";
$bad = $mk('bad@example.invalid');
$ok2 = $mk('w3-c@example.invalid');
// Der Kindprozess ist ein kleines Skript, das die Verbindung wie der Worker aufbaut (Auth-Daten des Mandanten)
$childFile = "$tmp/w3_child.php";
file_put_contents($childFile, <<<'PHP'
<?php
ob_start();
putenv('OSERP_SETTINGS_INI_FILE=immo-dev.ini');
$root = $argv[1]; $port = (int)$argv[2]; $ids = array_map('intval', explode(',', $argv[3]));
require_once $root.'/backend/api/immo/immo.php';
require_once $root.'/backend/api/immo/dispatch.php';
require_once $root.'/backend/api/inc.php';
ob_end_clean();
$a = connectPDO(DB_HOST, DB_PORT, DB_AUTH_NAME, DB_AUTH_USER, DB_AUTH_PASS);
$cl = $a->query("SELECT dbhost, dbport, dbname, dbuser, dbpasswd FROM auth.clients WHERE dbname = 'oserp_immo_dev' LIMIT 1")->fetch(PDO::FETCH_ASSOC);
if (!$cl || strncmp($cl['dbname'], 'oserp_immo_', 11) !== 0) { fwrite(STDERR, "Namensschutz\n"); exit(2); }
$prop = (new ReflectionClass('DbhCompany'))->getProperty('instance'); $prop->setAccessible(true);
$prop->setValue(null, new ApiDatabase(connectPDO($cl['dbhost'], $cl['dbport'], $cl['dbname'], $cl['dbuser'], $cl['dbpasswd'])));
$db = DbhCompany::begin();
$ctx = ['live' => true, 'db' => 'oserp_immo_dev', 'mail' => ['problem' => null, 'from_email' => 'absender@example.invalid', 'from_name' => 'W3',
    'config' => ['email_smtp_host' => '127.0.0.1', 'email_smtp_port' => $port, 'email_smtp_encryption' => 'none', 'email_username' => 'u', 'email_password' => 'p']], 'postal' => null];
$res = [];
foreach (ImmoDispatch::queue($db, 200, true) as $d) {
    if (!in_array((int)$d['id'], $ids, true)) continue;
    $res[$d['id']] = ImmoDispatch::one($db, $d, $ctx);
}
echo json_encode($res);
PHP);
$ids = "$bad,$ok2";
$mkp = function () use ($childFile, $root, $port, $ids) { $p = proc_open([PHP_BINARY, $childFile, $root, (string)$port, $ids], [0 => ['file', '/dev/null', 'r'], 1 => ['pipe', 'w'], 2 => ['pipe', 'w']], $pi); return [$p, $pi]; };
$reap = function ($x) { $o = stream_get_contents($x[1][1]).stream_get_contents($x[1][2]); proc_close($x[0]); return $o; };
$x1 = $mkp(); $x2 = $mkp();
$o1 = $reap($x1); $o2 = $reap($x2);
echo "  Lauf 1: $o1\n  Lauf 2: $o2\n";
k1_check('genau eine E-Mail für die gültige Adresse (nicht doppelt)', $count() === 1, (string)$count());
$stat = k1_sql("SELECT string_agg(recipient_email||':'||status_code||':'||COALESCE(provider_status,''), ' ' ORDER BY id) FROM dispatches_immo WHERE id IN ($ids)");
k1_check('Empfängerfehler blockiert den anderen nicht, Status korrekt', str_contains($stat, 'bad@example.invalid:failed') && str_contains($stat, 'w3-c@example.invalid:sent:'), $stat);
k1_check('gültige Zeile: sent_at gesetzt, ein sent-Ereignis', (int)k1_sql("SELECT count(*) FROM dispatch_events_immo WHERE dispatch_id = $ok2 AND event_code = 'sent'") === 1);
k1_check('fehlerhafte Zeile: Fehlertext gespeichert, kein sent', k1_sql("SELECT COALESCE(error,'') FROM dispatches_immo WHERE id = $bad") !== '' && (int)k1_sql("SELECT count(*) FROM dispatch_events_immo WHERE dispatch_id = $bad AND event_code = 'sent'") === 0);
$o3 = $reap($mkp());
k1_check('weiterer Lauf sendet nichts mehr', $count() === 1, $o3.' '.$count());

echo "== 3. dispatch_mode live nur mit Verwaltungsrecht und nie in oserp_immo_*\n";
$r = k1_call('saveImmoSetting', ['code' => 'dispatch_mode', 'value' => 'live', 'reason' => 'W3 Prüfung']);
echo '  saveImmoSetting live (Administrator, Wegwerf-DB): '.json_encode($r['text'] ?? $r['success'])."\n";
$m = k1_action('immoDispatchRun', ['limit' => 1]);
k1_check('auch mit dispatch_mode=live bleibt der Lauf in oserp_immo_* im Testmodus', ($m['payload']['results']['mode'] ?? '') === 'test' && !empty($m['payload']['results']['forced']), json_encode($m['payload']['results'] ?? $m));
k1_call('saveImmoSetting', ['code' => 'dispatch_mode', 'value' => 'test', 'reason' => 'W3 Prüfung zurück']);
k1_finish();
