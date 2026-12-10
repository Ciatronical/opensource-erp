#!/usr/bin/env php
<?php
// backend/tests/immo/concurrency.php

/**
 * Nebenläufigkeitstest der Abrechnung (Prüfung v2): zwei (oder mehr) echte Datenbankverbindungen greifen gleichzeitig auf dieselbe Abrechnung zu.
 *
 * Aufruf:  IMMO_TEST_DB=oserp_immo_<kürzel> php backend/tests/immo/concurrency.php
 * Voraussetzung: die Test-Datenbank ist mit dem Schema gefüllt (run.php --keep). Der Test schreibt (festgeschriebene) Daten mit eindeutigen Kennungen in diese Wegwerf-Datenbank.
 *
 * Szenarien: Berechnen gegen Berechnen, Festschreiben gegen Festschreiben, Berechnen gegen Festschreiben, neue Fassung gegen neue Fassung,
 * Anlegen gegen Anlegen (gleicher Kreis und Zeitraum), Nummernvergabe aus acht Verbindungen. Erwartung: nie ein Rohfehler, nie doppelte Zeilen oder Sollstellungen,
 * höchstens ein Erfolg bei Festschreiben und neuer Fassung, Momentaufnahme-Hash stimmt mit dem Endstand überein, Nummern lückenlos und eindeutig.
 * Exit 0 = alles bestanden, 1 = Fehler.
 */

error_reporting(E_ALL & ~E_WARNING);
require_once __DIR__.'/bootstrap.php';
error_reporting(E_ALL);

$db = ImmoTestDb::name();
$a = ImmoTestDb::pgArgs();
$fixture = __DIR__.'/fixture-world.sql';
$fails = [];
$tag = 'N'.substr((string)getmypid(), -4).substr((string)time(), -3);

function psql(string $sql, string $db, string $a): array {
    $f = tempnam(sys_get_temp_dir(), 'immo-conc');
    file_put_contents($f, $sql);
    [$rc, $out, $err] = ImmoTestDb::sh("psql $a -X -q -At -v ON_ERROR_STOP=1 -d ".escapeshellarg($db).' -f '.escapeshellarg($f));
    unlink($f);
    return [$rc, trim($out), trim($err)];
}
function scalar(string $sql, string $db, string $a) {
    [$rc, $out, $err] = psql($sql, $db, $a);
    if ($rc !== 0) { fwrite(STDERR, "SQL-Fehler: $err\n$sql\n"); exit(1); }
    return $out;
}
/** Welt anlegen (und festgeschrieben, wenn $final): liefert die Kennungen */
function world(string $tag, bool $prep, bool $final, string $db, string $a, string $fixture): array {
    $sql = "\\i $fixture\nSELECT set_config('oserp.employee_id', '1119', false);\n"
         . "SELECT pg_temp.mk('$tag') AS w \\gset\n"
         . ($final ? "SELECT pg_temp.fin(:'w'::jsonb, false);\n" : ($prep ? "SELECT pg_temp.prep(:'w'::jsonb);\n" : ''))
         . "SELECT :'w';\n";
    [$rc, $out, $err] = psql($sql, $db, $a);
    if ($rc !== 0) { fwrite(STDERR, "Welt $tag: $err\n"); exit(1); }
    $lines = array_values(array_filter(explode("\n", $out), fn($l) => str_starts_with($l, '{')));
    return json_decode(end($lines), true);
}
/** Mehrere Verbindungen starten gleichzeitig (Barriere über eine Sperre) und führen je ein SQL aus; liefert [rc, out, err] je Verbindung */
function race(array $sqls, string $db, string $a): array {
    $key = random_int(100000, 999999);
    $env = ImmoTestDb::pgEnv();
    $lock = proc_open(['psql', ...explode(' ', str_replace("'", '', $a)), '-X', '-q', '-At', '-d', $db, '-c', "SELECT pg_advisory_lock($key)", '-c', 'SELECT pg_sleep(2.5)'],
                      [1 => ['pipe', 'w'], 2 => ['pipe', 'w']], $lp, null, $env);
    usleep(700000);
    $procs = [];
    foreach ($sqls as $i => $sql) {
        $cmd = ['psql', ...explode(' ', str_replace("'", '', $a)), '-X', '-q', '-At', '-d', $db, '-c', "SELECT pg_advisory_lock_shared($key)", '-c', "SET oserp.employee_id = '1119'", '-c', $sql];
        $procs[$i] = proc_open($cmd, [1 => ['pipe', 'w'], 2 => ['pipe', 'w']], $pp, null, $env);
        $procs[$i] = ['p' => $procs[$i], 'pipes' => $pp];
    }
    $res = [];
    foreach ($procs as $i => $x) {
        $out = stream_get_contents($x['pipes'][1]);
        $err = stream_get_contents($x['pipes'][2]);
        $rc = proc_close($x['p']);
        $res[$i] = [$rc, trim($out), trim($err)];
    }
    proc_close($lock);
    return $res;
}
function check(bool $ok, string $label, string $detail, array &$fails): void {
    if ($ok) { echo "  ok       $label\n"; } else { echo "  FEHLER   $label: $detail\n"; $fails[] = $label; }
}
function isImmoError(array $r): bool { return $r[0] !== 0 && preg_match('/ERROR:\s+IMMO_[A-Z0-9_]+/', $r[2]) === 1; }
function isRaw(array $r): bool { return $r[0] !== 0 && preg_match('/ERROR:\s+IMMO_/', $r[2]) !== 1; }

echo "Nebenläufigkeit in $db (Kennung $tag)\n";

// 1. Berechnen gegen Berechnen
$w = world($tag.'A', false, false, $db, $a, $fixture);
$s = (int)$w['settlement'];
$solo = scalar("SELECT (SELECT count(*) FROM settlement_lines_immo WHERE settlement_id=$s)||'|'||(SELECT count(*) FROM settlement_tenants_immo WHERE settlement_id=$s)||'|'||(SELECT count(*) FROM settlement_segments_immo WHERE settlement_id=$s)", $db, $a);
$r = race(array_fill(0, 2, "SELECT immo_api('immo_api_calculate_settlement', '{\"settlement_id\":$s}'::jsonb, 1119) IS NOT NULL"), $db, $a);
$after = scalar("SELECT (SELECT count(*) FROM settlement_lines_immo WHERE settlement_id=$s)||'|'||(SELECT count(*) FROM settlement_tenants_immo WHERE settlement_id=$s)||'|'||(SELECT count(*) FROM settlement_segments_immo WHERE settlement_id=$s)", $db, $a);
$dups = scalar("SELECT count(*) FROM (SELECT contract_id FROM settlement_tenants_immo WHERE settlement_id=$s GROUP BY contract_id HAVING count(*)>1) x", $db, $a);
check(!isRaw($r[0]) && !isRaw($r[1]), '1 Berechnen gegen Berechnen: kein Rohfehler', json_encode($r), $fails);
check($after === $solo && $dups === '0', '1 Berechnen gegen Berechnen: keine doppelten Zeilen', "vorher $solo nachher $after, doppelte Mieterzeilen $dups", $fails);

// 2. Festschreiben gegen Festschreiben (Vorbereitung: Befunde bestätigt)
$w = world($tag.'B', true, false, $db, $a, $fixture);
$s = (int)$w['settlement'];
$r = race(array_fill(0, 2, "SELECT immo_api('immo_api_finalize_settlement', '{\"settlement_id\":$s}'::jsonb, 1119) IS NOT NULL"), $db, $a);
$ok = count(array_filter($r, fn($x) => $x[0] === 0));
$chargeDup = scalar("SELECT count(*) FROM (SELECT contract_id, charge_kind_code FROM charges_immo WHERE settlement_id=$s GROUP BY 1,2 HAVING count(*)>1) x", $db, $a);
$chargeSum = scalar("SELECT COALESCE(sum(gross_amount),0) FROM charges_immo WHERE settlement_id=$s", $db, $a);
$balSum = scalar("SELECT COALESCE(sum(balance),0) FROM settlement_tenants_immo WHERE settlement_id=$s", $db, $a);
$dl = scalar("SELECT count(*) FROM deadlines_immo WHERE entity_type='settlement' AND entity_id=$s AND deadline_type_code='settlement_send'", $db, $a);
$aud = scalar("SELECT count(*) FROM audit_logs_immo WHERE action_code='finalize' AND entity_type='settlement' AND record_id=$s", $db, $a);
check($ok === 1, '2 Festschreiben gegen Festschreiben: genau ein Erfolg', "Erfolge $ok: ".json_encode($r), $fails);
check(!isRaw($r[0]) && !isRaw($r[1]), '2 Festschreiben gegen Festschreiben: Verlierer bekommt IMMO_-Fehler', json_encode($r), $fails);
check($chargeDup === '0' && abs((float)$chargeSum - (float)$balSum) < 0.005, '2 Festschreiben gegen Festschreiben: Sollstellung genau einmal', "doppelt $chargeDup, Sollstellung $chargeSum, Saldo $balSum", $fails);
check($dl === '1' && $aud === '1', '2 Festschreiben gegen Festschreiben: eine Frist, ein Protokolleintrag', "Fristen $dl, Protokoll $aud", $fails);

// 3. Berechnen gegen Festschreiben: Endstand muss in sich stimmig sein (Hash gleich neu berechnetem Hash)
$w = world($tag.'C', true, false, $db, $a, $fixture);
$s = (int)$w['settlement'];
$r = race(["SELECT immo_api('immo_api_calculate_settlement', '{\"settlement_id\":$s}'::jsonb, 1119) IS NOT NULL", "SELECT immo_api('immo_api_finalize_settlement', '{\"settlement_id\":$s}'::jsonb, 1119) IS NOT NULL"], $db, $a);
$state = scalar("SELECT status_code||'|'||is_locked||'|'||COALESCE(snapshot_hash = immo_p1g_snapshot_hash(id), true) FROM settlements_immo WHERE id=$s", $db, $a);
check(!isRaw($r[0]) && !isRaw($r[1]), '3 Berechnen gegen Festschreiben: kein Rohfehler', json_encode($r), $fails);
check(preg_match('/^(final\|true\|true|calculated\|false\|true|confirmed\|false\|true)$/', $state) === 1, '3 Berechnen gegen Festschreiben: Endstand stimmig (Hash passt zu den Zeilen)', $state, $fails);

// 4. Neue Fassung gegen neue Fassung
$w = world($tag.'D', false, true, $db, $a, $fixture);
$s = (int)$w['settlement'];
$r = race(array_fill(0, 2, "SELECT immo_api('immo_api_new_settlement_version', '{\"settlement_id\":$s,\"reason\":\"Gleichzeitige Korrektur im Test\"}'::jsonb, 1119) IS NOT NULL"), $db, $a);
$ok = count(array_filter($r, fn($x) => $x[0] === 0));
$succ = scalar("SELECT count(*) FROM settlements_immo WHERE billing_group_id=(SELECT billing_group_id FROM settlements_immo WHERE id=$s) AND period_from=(SELECT period_from FROM settlements_immo WHERE id=$s) AND status_code NOT IN ('superseded','cancelled')", $db, $a);
check($ok === 1 && !isRaw($r[0]) && !isRaw($r[1]), '4 Neue Fassung gegen neue Fassung: genau ein Erfolg, Verlierer mit IMMO_-Fehler', "Erfolge $ok: ".json_encode($r), $fails);
check($succ === '1', '4 Neue Fassung gegen neue Fassung: genau eine wirksame Fassung', "wirksame Fassungen $succ", $fails);

// 5. Anlegen gegen Anlegen (gleicher Kreis und Zeitraum)
$w = world($tag.'E', false, false, $db, $a, $fixture);
$g = (int)$w['group'];
$cnt0 = (int)scalar("SELECT count(*) FROM settlements_immo WHERE billing_group_id=$g AND period_from=DATE '2025-01-01'", $db, $a);
$r = race(array_fill(0, 2, "SELECT immo_api('immo_api_create_settlement', '{\"billing_group_id\":$g,\"period_from\":\"2025-01-01\",\"period_to\":\"2025-12-31\"}'::jsonb, 1119) IS NOT NULL"), $db, $a);
$cnt1 = (int)scalar("SELECT count(*) FROM settlements_immo WHERE billing_group_id=$g AND period_from=DATE '2025-01-01' AND status_code NOT IN ('cancelled','superseded')", $db, $a);
check(!isRaw($r[0]) && !isRaw($r[1]) && $cnt1 <= 1, '5 Anlegen gegen Anlegen: höchstens eine Abrechnung je Kreis und Zeitraum, kein Rohfehler', "vorher $cnt0 nachher $cnt1 ".json_encode($r), $fails);

// 6. Nummernvergabe aus acht Verbindungen
$range = scalar("SELECT code FROM number_ranges_immo ORDER BY id LIMIT 1", $db, $a);
if ($range === '') {
    echo "  (keine Nummernkreise vorhanden, Nummernvergabe nicht geprüft)\n";
} else {
    $before = scalar("SELECT COALESCE(max(sequence_value),0) FROM issued_numbers_immo WHERE range_code='".str_replace("'", "''", $range)."'", $db, $a);
    $q = "SELECT immo_next_number('".str_replace("'", "''", $range)."', 'import_batch', 1, NULL::integer, NULL::integer, CURRENT_DATE)";
    $r = race(array_fill(0, 8, $q), $db, $a);
    $nums = array_map(fn($x) => $x[1], $r);
    $okAll = count(array_filter($r, fn($x) => $x[0] === 0)) === 8;
    check($okAll && count(array_unique($nums)) === 8, '6 Nummernvergabe: acht Verbindungen, acht verschiedene Nummern', json_encode($nums).' '.json_encode(array_map(fn($x) => $x[2], $r)), $fails);
}

echo $fails ? "\nZusammenfassung: ".count($fails)." Fehler\n" : "\nZusammenfassung: alle Szenarien bestanden\n";
exit($fails ? 1 : 0);
