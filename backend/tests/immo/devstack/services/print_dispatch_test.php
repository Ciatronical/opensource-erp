<?php
// backend/tests/immo/devstack/services/print_dispatch_test.php
//
// Prüfung von Druck (print.php) und Versand (dispatch.php) gegen die Entwicklungs-Umgebung (nur oserp_immo_*, nichts geht hinaus).
// Aufruf: php backend/tests/immo/devstack/services/print_dispatch_test.php
// Voraussetzung: devstack läuft (devstack.sh start), LaTeX-Pakete laut README.md der Erweiterung installiert.
// Eigene Testdaten tragen das Kürzel K2 (Dokumente, Versandzeilen); sie werden am Ende aufgeräumt.

require __DIR__.'/ai_lib.php';

$root = dirname(__DIR__, 5);
$tmp = $K1['k1'].'/../k2';
@mkdir($tmp, 0700, true);
// echte Entwicklungs-Datenbank nur lesend ansprechen; Hilfen aus den Dienstdateien
ob_start();
putenv('OSERP_SETTINGS_INI_FILE=immo-dev.ini');
require_once $root.'/backend/api/immo/immo.php';
require_once $root.'/backend/api/immo/lib/latex.php';
require_once $root.'/backend/api/immo/print.php';
require_once $root.'/backend/api/immo/dispatch.php';
require_once $root.'/backend/api/inc.php';
ob_end_clean();

// Reste eines abgebrochenen Laufs entfernen
k1_sql("DELETE FROM dispatch_events_immo WHERE dispatch_id IN (SELECT id FROM dispatches_immo WHERE note = 'K2')");
k1_sql("DELETE FROM dispatches_immo WHERE note = 'K2'");

echo "== 1. Umgebung\n";
$env = k1_action('immoPrintCheck');
$res = $env['payload']['results'] ?? [];
k1_check('immoPrintCheck antwortet', ($env['success'] ?? false) === true, json_encode($env['text'] ?? ''));
k1_check('LaTeX vollständig', ($res['ok'] ?? false) === true, json_encode($res['missing'] ?? $res));
k1_check('Versandmodus ist test (Entwicklungs-Datenbank)', ($res['dispatch_mode'] ?? '') === 'test', json_encode($res));

echo "== 2. Vorlagen mit neutralen Beispielen\n";
foreach (['brief', 'abrechnung', 'mahnung', 'kaution', 'ablesung', 'uebergabe', 'wohnungsgeber', 'abrechnung_stress'] as $sample) {
    $r = k1_action('immoPrintPreview', ['sample' => $sample]);
    $p = $r['payload']['results'] ?? [];
    $pdf = isset($p['pdf_base64']) ? base64_decode($p['pdf_base64']) : '';
    k1_check("Beispiel $sample -> PDF", strncmp($pdf, '%PDF', 4) === 0 && ($p['pages'] ?? 0) >= 1, json_encode($r['text'] ?? $r['payload']['message'] ?? ''));
    if ($sample === 'abrechnung_stress') k1_check('Stresstest bricht um (mehr als 3 Seiten)', ($p['pages'] ?? 0) > 3, (string)($p['pages'] ?? 0));
    if ($pdf !== '') {
        file_put_contents("$tmp/$sample.pdf", $pdf);
        $txt = (string)shell_exec('pdftotext -layout '.escapeshellarg("$tmp/$sample.pdf").' - 2>/dev/null');
        if ($sample === 'abrechnung_stress') {
            k1_check('Sonderzeichen stehen wörtlich im PDF', strpos($txt, '\\textbf{kein Befehl}') !== false && strpos($txt, 'root:') === false);
        }
    }
}
$r = k1_action('immoPrintPreview', ['sample' => '../../etc/passwd']);
k1_check('Beispielname mit Pfad wird abgelehnt', ($r['success'] ?? true) === false || empty($r['payload']['results']['pdf_base64']));

echo "== 3. Feindliche Eingaben (im Prozess, ohne Datenbank)\n";
$evil = ImmoPrint::sample('brief');
$evil['recipient']['name'] = 'Mieter \\input{/etc/passwd} \\write18{touch '.$tmp.'/PWNED} $x$ ^_ ~ #1 %';
$evil['meta']['subject'] = '\\immoset{x}{y} \\def\\a{b} {{{ }}} \\verb|x|';
$evil['body_html'] = '<p>'.str_repeat('Sehr lange Zeile ohne Leerzeichen ', 1).str_repeat('A', 600).'</p><p>\\catcode`\\^^M=13 \\openout3=/tmp/k2_pwned.txt \\closeout3</p><script>alert(1)</script><p>'.str_repeat('Absatz mit Text. ', 400).'</p>';
try {
    $out = ImmoPrint::render($evil);
    k1_check('feindliche Eingabe rendert', strncmp($out['pdf'], '%PDF', 4) === 0);
    file_put_contents("$tmp/evil.pdf", $out['pdf']);
    $txt = (string)shell_exec('pdftotext -layout '.escapeshellarg("$tmp/evil.pdf").' - 2>/dev/null');
    k1_check('\\input wird nicht ausgeführt', strpos($txt, 'root:') === false);
    k1_check('Befehle erscheinen als Text', strpos($txt, 'input') !== false);
    k1_check('kein Schreibzugriff durch \\write18/\\openout', !file_exists("$tmp/PWNED") && !file_exists('/tmp/k2_pwned.txt'));
    k1_check('lange Texte brechen auf mehrere Seiten um', $out['pages'] >= 2, (string)$out['pages']);
} catch (ImmoApiFailure $e) {
    k1_check('feindliche Eingabe rendert', false, $e->code.' '.$e->getMessage());
}
// fehlendes Paket sauber melden
$dir = $tmp.'/pkg';
@mkdir($dir, 0700, true);
file_put_contents($dir.'/x.tex', "\\documentclass{article}\n\\usepackage{k2doesnotexist}\n\\begin{document}x\\end{document}\n");
try {
    ImmoLatex::compile($dir, 'x.tex', []);
    k1_check('fehlendes Paket wird gemeldet', false);
} catch (ImmoApiFailure $e) {
    k1_check('fehlendes Paket wird gemeldet', $e->code === 'IMMO_PRINT_LATEX_PACKAGE_MISSING', $e->code);
    k1_check('Meldung nennt das Paket', strpos(json_encode($e->params), 'k2doesnotexist') !== false, json_encode($e->params));
}
file_put_contents($dir.'/x.tex', "\\documentclass{article}\n\\begin{document}\\undefinedcommandk2\\end{document}\n");
try {
    ImmoLatex::compile($dir, 'x.tex', []);
    k1_check('Vorlagenfehler wird gemeldet', false);
} catch (ImmoApiFailure $e) {
    k1_check('Vorlagenfehler wird gemeldet', $e->code === 'IMMO_PRINT_FAILED', $e->code);
}

echo "== 4. Ablegen\n";
$cid = (int)k1_sql("SELECT id FROM communications_immo WHERE status_code = 'draft' ORDER BY id LIMIT 1");
k1_check('Entwurf vorhanden', $cid > 0);
$r = k1_action('immoPrintLetter', ['communication_id' => $cid, 'store' => true]);
$st = $r['payload']['results'] ?? [];
k1_check('immoPrintLetter legt ab', ($r['success'] ?? false) && !empty($st['document_id']), json_encode($r['text'] ?? $r['payload']['message'] ?? ''));
$docId = (int)($st['document_id'] ?? 0);
k1_check('Dokument ist mit dem Schreiben verknüpft', (int)k1_sql("SELECT count(*) FROM communication_documents_immo WHERE communication_id = $cid AND document_id = $docId") === 1);
$path = k1_sql("SELECT stored_path FROM documents_immo WHERE id = $docId");
k1_check('Datei liegt im Mandanten-Datenverzeichnis', $path !== '' && is_file($root.'/backend/data/'.K1_DEV_DB.'/'.$path), $path);
$r2 = k1_action('immoPrint', ['kind' => 'letter', 'id' => $cid, 'store' => false]);
k1_check('immoPrint kind=letter (Vorschau)', !empty($r2['payload']['results']['pdf_base64']));
$r3 = k1_action('immoPrint', ['kind' => 'settlement', 'id' => 999999, 'store' => false]);
k1_check('immoPrint settlement ohne Datenfunktion/Daten: sauberer Fehler', ($r3['success'] ?? true) === false || empty($r3['payload']['results']['pdf_base64']), json_encode($r3['text'] ?? ''));

echo "== 5. Versand im Testmodus\n";
$owner = k1_sql("SELECT owner_id FROM communications_immo WHERE id = $cid");
$ids = [];
foreach (['email' => 'k2@example.invalid', 'eletter' => '', 'post_manual' => ''] as $ch => $mail) {
    $id = (int)k1_sql("INSERT INTO dispatches_immo (entity_type, entity_id, owner_id, communication_id, document_id, channel_code, status_code, recipient_name, recipient_email, recipient_address, subject, body_snapshot, note)
                       VALUES ('communication', $cid, $owner, $cid, $docId, '$ch', 'draft', 'Mieter A', ".($mail ? "'$mail'" : 'NULL').", 'Musterstrasse 1, 12345 Musterstadt', 'K2 Testversand $ch', '<p>Guten Tag,</p><p>anbei unser Schreiben.</p>', 'K2')
                       RETURNING id");
    if ($id === 0) echo "INSERT-Ausgabe fehlt: docId=$docId owner=$owner cid=$cid\n";
    $ids[$ch] = $id;
    $q = k1_action('immoCall', ['fn' => 'immoDispatchStatus', 'payload' => ['dispatch_id' => $id, 'event' => ['event_code' => 'queued']]]);
    k1_check("Versandzeile $ch in die Warteschlange", ($q['success'] ?? false) === true, json_encode($q['text'] ?? ''));
}
$testDir = $root.'/backend/data/'.K1_DEV_DB.'/immo/dispatch_test';
foreach (glob($testDir.'/*/*') ?: [] as $f) if (strpos(basename($f), sprintf('%06d_', $ids['email'])) === 0 || strpos(basename($f), sprintf('%06d_', $ids['eletter'])) === 0) @unlink($f);
$run = k1_action('immoDispatchRun', ['limit' => 20]);
$s = $run['payload']['results'] ?? [];
k1_check('immoDispatchRun antwortet', ($run['success'] ?? false) === true, json_encode($run['text'] ?? $run['payload']['message'] ?? ''));
k1_check('Modus test und erzwungen', ($s['mode'] ?? '') === 'test' && !empty($s['forced']), json_encode($s));
k1_check('3 Zeilen bearbeitet (2 Test, 1 Druck)', ($s['test'] ?? 0) >= 2 && ($s['print'] ?? 0) >= 1 && ($s['sent'] ?? 0) === 0, json_encode($s));
$mails = glob($testDir.'/mail/'.sprintf('%06d_', $ids['email']).'*.eml') ?: [];
$lets = glob($testDir.'/letter/'.sprintf('%06d_', $ids['eletter']).'*.pdf') ?: [];
k1_check('E-Mail als .eml abgelegt', count($mails) === 1);
if ($mails) {
    $eml = (string)file_get_contents($mails[0]);
    k1_check('.eml: Empfänger, Betreff, PDF-Anhang', strpos($eml, 'k2@example.invalid') !== false && strpos($eml, 'application/pdf') !== false && strpos($eml, 'K2 Testversand email') !== false);
}
k1_check('E-Brief als PDF abgelegt', count($lets) === 1 && strncmp((string)file_get_contents($lets[0] ?? '/dev/null'), '%PDF', 4) === 0);
$stat = k1_sql("SELECT string_agg(channel_code||':'||status_code||':'||COALESCE(provider_status,''), ' ' ORDER BY id) FROM dispatches_immo WHERE note = 'K2'");
k1_check('Status: Testversand bleibt in der Warteschlange, Selbstdruck "zu_drucken"', $stat === 'email:queued:testversand eletter:queued:testversand post_manual:queued:zu_drucken', $stat);
k1_check('Ereignis queued mit test=true', (int)k1_sql("SELECT count(*) FROM dispatch_events_immo WHERE dispatch_id = {$ids['email']} AND event_code = 'queued' AND payload ->> 'test' = 'true'") === 1);
k1_check('nichts als versendet gemeldet', (int)k1_sql("SELECT count(*) FROM dispatches_immo WHERE note = 'K2' AND (status_code = 'sent' OR sent_at IS NOT NULL)") === 0);
$run2 = k1_action('immoDispatchRun', ['limit' => 20]);
k1_check('zweiter Lauf bearbeitet nichts mehr', (($run2['payload']['results']['processed'] ?? -1) === 0), json_encode($run2['payload']['results'] ?? null));

echo "== 6. Livemodus ohne Einrichtung (im Prozess, es geht nichts hinaus)\n";
$authPdo = connectPDO(DB_HOST, DB_PORT, DB_AUTH_NAME, DB_AUTH_USER, DB_AUTH_PASS);
$cl = $authPdo->query("SELECT dbhost, dbport, dbname, dbuser, dbpasswd FROM auth.clients WHERE dbname = '".K1_DEV_DB."' LIMIT 1")->fetch(PDO::FETCH_ASSOC);
if (strncmp((string)$cl['dbname'], 'oserp_immo_', 11) !== 0) { echo "Namensschutz verletzt\n"; exit(1); }
$prop = (new ReflectionClass('DbhCompany'))->getProperty('instance');
$prop->setAccessible(true);
$prop->setValue(null, new ApiDatabase(connectPDO($cl['dbhost'], $cl['dbport'], $cl['dbname'], $cl['dbuser'], $cl['dbpasswd'])));
$db = DbhCompany::begin();
$m = ImmoDispatch::mode($db);
k1_check('mode() erzwingt test in oserp_immo_*', $m['mode'] === 'test' && $m['forced'] === true, json_encode($m));
// Zeilen auf "Eingang" zurücksetzen und den Livepfad ohne E-Mail-/Briefdienst-Konfiguration prüfen
k1_sql("UPDATE dispatches_immo SET provider_status = NULL WHERE note = 'K2' AND channel_code IN ('email','eletter')");
$rows = ImmoDispatch::queue($db, 50, true);
$ctx = ['live' => true, 'db' => $m['db'], 'mail' => ['problem' => ImmoDispatch::ST_NO_MAIL, 'config' => [], 'from_email' => '', 'from_name' => ''], 'postal' => ['provider' => '', 'color' => false, 'duplex' => false]];
$got = [];
foreach ($rows as $d) {
    if (!in_array((int)$d['id'], [$ids['email'], $ids['eletter']], true)) continue;
    $got[$d['channel_code']] = ImmoDispatch::one($db, $d, $ctx);
}
k1_check('Livepfad ohne Einrichtung: nicht_eingerichtet statt Absturz', ($got['email'] ?? '') === 'not_configured' && ($got['eletter'] ?? '') === 'not_configured', json_encode($got));
$stat = k1_sql("SELECT string_agg(channel_code||':'||COALESCE(provider_status,''), ' ' ORDER BY id) FROM dispatches_immo WHERE note = 'K2' AND channel_code IN ('email','eletter')");
k1_check('Status "E-Mail nicht eingerichtet" / "Briefdienst nicht eingerichtet"', $stat === 'email:E-Mail nicht eingerichtet eletter:Briefdienst nicht eingerichtet', $stat);

echo "== 7. Aufräumen\n";
foreach (glob($testDir.'/*/*') ?: [] as $f) if (preg_match('/^(\d{6})_/', basename($f), $mm) && in_array((int)$mm[1], $ids, true)) @unlink($f);
k1_sql("DELETE FROM dispatch_events_immo WHERE dispatch_id IN (".implode(',', $ids).")");
k1_sql("DELETE FROM dispatches_immo WHERE note = 'K2'");
k1_check('Testzeilen entfernt', (int)k1_sql("SELECT count(*) FROM dispatches_immo WHERE note = 'K2'") === 0);

k1_finish();
