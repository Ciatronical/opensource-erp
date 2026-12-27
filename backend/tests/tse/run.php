#!/usr/bin/env php
<?php
// backend/tests/tse/run.php

/**
 * Automatisierte Tests der TSE-Anbindung des Kassenbuchs
 *
 * Aufruf:  php backend/tests/tse/run.php
 *
 * Läuft in einer eigenen Wegwerf-Datenbank (oserp_tse_test), nie in einer
 * Firmen-Datenbank. Die Tabellen des Hauptbuchs werden so weit nachgebaut, wie
 * die TSE sie liest; eingespielt wird der TSE-Abschnitt der echten
 * company_schema.sql. Signiert wird mit dem Testtreiber.
 *
 * Exit 0 = alle Tests bestanden, 1 = Fehler.
 */

error_reporting(E_ALL & ~E_WARNING);   // logging.php meldet sonst fehlende Schreibrechte auf das API-Log
$apiDir = dirname(__DIR__, 2).'/api';
require_once $apiDir.'/error.php';
require_once $apiDir.'/config.php';
require_once $apiDir.'/logging.php';
require_once $apiDir.'/password.php';
require_once $apiDir.'/database.php';
require_once $apiDir.'/banking/banking_utils.php';
require_once $apiDir.'/banking/tse.php';
error_reporting(E_ALL);

const TSE_TEST_DB = 'oserp_tse_test';

$fehler = 0;
$anzahl = 0;

/** Eine Prüfung: Bezeichnung, Bedingung, bei Fehlschlag der abweichende Wert */
function pruefe(string $was, bool $ok, $ist = null): void {
    global $fehler, $anzahl;
    $anzahl++;
    if ($ok) { echo "  ok    $was\n"; return; }
    $fehler++;
    echo "  FEHLER $was" . ($ist !== null ? ' — ist: ' . (is_scalar($ist) ? $ist : json_encode($ist, JSON_UNESCAPED_UNICODE)) : '') . "\n";
}

/** Ausgabe einer API-Funktion (resultInfo schreibt JSON) als Array */
function api(string $fn, array $data): array {
    ob_start();
    try {
        $fn($data + ['employee_id' => 1]);
    } catch (\Throwable $e) {
        // Im Betrieb fängt der Dispatcher (api.call.php) die Ausnahme genauso ab
        ob_end_clean();
        return ['success' => false, 'text' => $e->getMessage()];
    }
    return json_decode(ob_get_clean(), true) ?: [];
}

// ── Datenbank ────────────────────────────────────────────────────────────────

$admin = connectPDO(DB_HOST, DB_PORT, 'postgres', DB_AUTH_USER, DB_AUTH_PASS);
$admin->exec('DROP DATABASE IF EXISTS "' . TSE_TEST_DB . '" WITH (FORCE)');
$admin->exec('CREATE DATABASE "' . TSE_TEST_DB . '"');
$pdo = connectPDO(DB_HOST, DB_PORT, TSE_TEST_DB, DB_AUTH_USER, DB_AUTH_PASS);

// Hauptbuch, soweit die TSE es liest
$pdo->exec("
    CREATE SEQUENCE glid;
    CREATE TABLE defaults (company text, address_street1 text, address_street2 text, address_zipcode text, address_city text,
                           address_country text, taxnumber text, co_ustid text, coa text);
    CREATE TABLE employee (id integer PRIMARY KEY, login text, name text);
    CREATE TABLE chart (id integer PRIMARY KEY, accno text, description text, charttype char(1) DEFAULT 'A',
                        category char(1), link text DEFAULT '');
    CREATE TABLE tax (id integer PRIMARY KEY, chart_id integer, rate numeric(15,5), taxkey integer, taxdescription text);
    CREATE TABLE customer (id integer PRIMARY KEY, name text);
    CREATE TABLE vendor (id integer PRIMARY KEY, name text);
    CREATE TABLE gl (id integer PRIMARY KEY DEFAULT nextval('glid'), reference text, description text,
                     transdate date, employee_id integer, storno boolean DEFAULT false);
    CREATE TABLE ar (id integer PRIMARY KEY DEFAULT nextval('glid'), invnumber text, customer_id integer,
                     transdate date, amount numeric(15,5), paid numeric(15,5) DEFAULT 0, storno boolean DEFAULT false);
    CREATE TABLE ap (id integer PRIMARY KEY DEFAULT nextval('glid'), invnumber text, vendor_id integer,
                     transdate date, amount numeric(15,5), paid numeric(15,5) DEFAULT 0, storno boolean DEFAULT false);
    CREATE TABLE acc_trans (acc_trans_id bigserial PRIMARY KEY, trans_id integer, chart_id integer,
                            amount numeric(15,5), transdate date, gldate date DEFAULT current_date, source text, memo text,
                            taxkey integer DEFAULT 0, tax_id integer DEFAULT 0, chart_link text DEFAULT '',
                            ob_transaction boolean, cb_transaction boolean, itime timestamp DEFAULT now());

    INSERT INTO defaults VALUES ('Testwerkstatt GmbH', 'Hauptstraße 1', NULL, '12345', 'Musterstadt', 'Deutschland', '12/345/67890', 'DE123456789', 'Germany-DATEV-SKR03EU');
    INSERT INTO employee VALUES (1, 'chef', 'Chef');
    INSERT INTO chart (id, accno, description, category, link) VALUES
        (1000, '1000', 'Kasse', 'A', 'AR_paid:AP_paid'),
        (1010, '1010', 'Nebenkasse', 'A', 'AR_paid:AP_paid'),
        (1200, '1200', 'Bank', 'A', 'AR_paid:AP_paid'),
        (1360, '1360', 'Geldtransit', 'A', ''),
        (1400, '1400', 'Forderungen', 'A', 'AR'),
        (1576, '1576', 'Vorsteuer 19 %', 'A', 'AP_tax'),
        (1600, '1600', 'Verbindlichkeiten', 'L', 'AP'),
        (1771, '1771', 'Umsatzsteuer 7 %', 'L', 'AR_tax'),
        (1776, '1776', 'Umsatzsteuer 19 %', 'L', 'AR_tax'),
        (1890, '1890', 'Privateinlagen', 'Q', ''),
        (4930, '4930', 'Bürobedarf', 'E', 'AP_amount'),
        (8300, '8300', 'Erlöse 7 %', 'I', 'AR_amount'),
        (8400, '8400', 'Erlöse 19 %', 'I', 'AR_amount');
    INSERT INTO tax VALUES (1, 1776, 0.19, 3, 'USt 19 %'), (2, 1771, 0.07, 2, 'USt 7 %'), (3, 1576, 0.19, 9, 'VSt 19 %');
    INSERT INTO customer VALUES (1, 'Erika Mustermann');
    INSERT INTO vendor VALUES (1, 'Teilehandel Nord');
");

// TSE-Abschnitt der echten Schema-Datei
$schema = file_get_contents(dirname(__DIR__, 2).'/upstall/crm/company_schema.sql');
$start  = strpos($schema, '-- TSE — technische Sicherheitseinrichtung');
if ($start === false) { echo "TSE-Abschnitt in company_schema.sql nicht gefunden\n"; exit(1); }
$pdo->exec(substr($schema, $start));
// Zweites Einspielen muss ohne Fehler durchlaufen (jede Anmeldung kann es auslösen)
$pdo->exec(substr($schema, $start));

$db = DbhCompany::begin($pdo);

/** Buchung ins Hauptbuch: [chart_id, betrag, tax_id] je Bein; liefert gl.id */
function bucheGl($db, string $beleg, string $text, array $beine, string $datum = '2026-12-22'): int {
    $id = intval($db->getOne("INSERT INTO gl (reference, description, transdate, employee_id) VALUES (:r, :d, :t, 1) RETURNING id",
        ['r' => $beleg, 'd' => $text, 't' => $datum])['id']);
    foreach ($beine as $b) {
        $db->execute("INSERT INTO acc_trans (trans_id, chart_id, amount, transdate, source, tax_id) VALUES (:tid, :c, :a, :t, :s, :x)",
            ['tid' => $id, 'c' => $b[0], 'a' => $b[1], 't' => $datum, 's' => $beleg, 'x' => $b[2] ?? 0]);
    }
    return $id;
}

/** Letzte Aufzeichnungen der TSE, jüngste zuerst */
function letzte($db, int $n = 1): array {
    $rows = $db->getAll("SELECT * FROM tse_transactions ORDER BY id DESC LIMIT " . intval($n));
    foreach ($rows as &$r) $r['lines'] = json_decode($r['lines'], true);
    return $rows;
}

// ── Vor der Inbetriebnahme ───────────────────────────────────────────────────
echo "Vor der Inbetriebnahme\n";

// Saldenvortrag und eine alte Buchung
$db->execute("INSERT INTO acc_trans (trans_id, chart_id, amount, transdate, source, ob_transaction) VALUES (0, 1000, -200, '2026-01-01', 'EB', true)");
bucheGl($db, '1', 'Alte Bareinnahme', [[1000, -50], [8400, 42.02, 1], [1776, 7.98, 1]], '2026-06-01');

pruefe('ohne TSE ist nichts abzusichern', $db->getOne("SELECT tse_pending() AS p")['p'] === '[]');
pruefe('Abgleich ohne TSE tut nichts', tseSync($db, 1) === ['signed' => 0, 'failed' => 0]);

$overview = api('getTseOverview', ['cash_register_id' => 1000]);
pruefe('Übersicht meldet: nicht abgesichert', ($overview['payload']['secured'] ?? null) === false);
pruefe('Testtreiber wird angeboten', in_array('test', array_column($overview['payload']['drivers'] ?? [], 'name'), true));

// ── Inbetriebnahme ───────────────────────────────────────────────────────────
echo "Inbetriebnahme\n";

$r = api('activateTse', ['driver' => 'gibtsnicht', 'chart_ids' => [1000]]);
pruefe('unbekannter Treiber wird abgelehnt', ($r['success'] ?? true) === false);

$r = api('activateTse', ['driver' => 'test', 'name' => 'Test-TSE', 'chart_ids' => [1000]]);
pruefe('TSE in Betrieb genommen', ($r['success'] ?? false) === true, $r);

$device = $db->getOne("SELECT * FROM tse_devices WHERE active");
pruefe('Seriennummer ist SHA-256 des Schlüssels', strlen($device['serial_number'] ?? '') === 64
    && hash('sha256', base64_decode($device['public_key'])) === $device['serial_number']);
pruefe('Kasse hat eine Seriennummer', $db->getOne("SELECT kasse_id FROM tse_registers WHERE chart_id = 1000")['kasse_id'] === 'OSERP-1000');
pruefe('alte Buchung ist Vorbestand, Saldenvortrag nicht',
    intval($db->getOne("SELECT count(*) AS n FROM tse_transactions WHERE kind = 'vorbestand'")['n']) === 1);
pruefe('nach der Inbetriebnahme ist nichts offen', $db->getOne("SELECT tse_pending() AS p")['p'] === '[]');

$overview = api('getTseOverview', ['cash_register_id' => 1000])['payload'];
pruefe('Übersicht meldet: abgesichert', $overview['secured'] === true);
pruefe('Zustand des Treibers erreicht die Oberfläche nicht', strpos(json_encode($overview), 'PRIVATE KEY') === false);
pruefe('Bestand ab Saldenvortrag', abs($overview['balance'] - 250) < 0.005, $overview['balance']);

// ── Signieren ────────────────────────────────────────────────────────────────
echo "Signieren\n";

// Bareinnahme mit 19 % und 7 % (Splitbuchung)
$glSplit = bucheGl($db, '2', 'Barverkauf', [[1000, -226], [8400, 100, 1], [1776, 19, 1], [8300, 100, 2], [1771, 7, 2]]);
pruefe('Abgleich signiert die neue Buchung', tseSync($db, 1) === ['signed' => 1, 'failed' => 0]);
$t = letzte($db)[0];
pruefe('Vorgangsdaten mit Brutto je Steuersatz', $t['process_data'] === 'Beleg^119.00_107.00_0.00_0.00_0.00^226.00:Bar', $t['process_data']);
pruefe('zwei Geschäftsvorfälle Umsatz', array_column($t['lines'], 'gv_typ') === ['Umsatz', 'Umsatz']
    && array_column($t['lines'], 'ust_schluessel') === [1, 2], $t['lines']);
pruefe('Transaktionsnummer 1, Bon 1', intval($t['transaction_number']) === 1 && intval($t['bon_nr']) === 1);

// Signatur mit dem öffentlichen Schlüssel der TSE nachprüfen
$punkt = base64_decode($device['public_key']);
$der = hex2bin('3059301306072a8648ce3d020106082a8648ce3d030107034200') . $punkt;
$pem = "-----BEGIN PUBLIC KEY-----\n" . chunk_split(base64_encode($der), 64, "\n") . "-----END PUBLIC KEY-----\n";
$sig = base64_decode($t['signature']);
$int = function (string $v) { $v = ltrim($v, "\0"); if ($v === '' || ord($v[0]) & 0x80) $v = "\0" . $v; return "\x02" . chr(strlen($v)) . $v; };
$seq = $int(substr($sig, 0, 32)) . $int(substr($sig, 32));
$sigDer = "\x30" . chr(strlen($seq)) . $seq;
$zeit = fn($v) => (new DateTimeImmutable($v))->setTimezone(new DateTimeZone('UTC'))->format('Y-m-d\TH:i:s.v\Z');
$nachricht = implode("\x1f", ['Kassenbeleg-V1', $t['process_data'], 'OSERP-1000', $device['serial_number'],
    $t['transaction_number'], $t['signature_counter'], $zeit($t['started_at']), $zeit($t['finished_at'])]);
pruefe('Signatur ist 64 Byte und mit dem öffentlichen Schlüssel gültig',
    strlen($sig) === 64 && openssl_verify($nachricht, $sigDer, $pem, OPENSSL_ALGO_SHA256) === 1);

pruefe('zweiter Abgleich signiert nichts doppelt', tseSync($db, 1) === ['signed' => 0, 'failed' => 0]);

// Rechnung bar bezahlt
$arId = intval($db->getOne("INSERT INTO ar (invnumber, customer_id, transdate, amount) VALUES ('R-100', 1, '2026-12-20', 119) RETURNING id")['id']);
$zahle = function ($betrag, $beleg) use ($db, $arId) {
    $db->execute("INSERT INTO acc_trans (trans_id, chart_id, amount, transdate, source, chart_link) VALUES (:t, 1400, :a, '2026-12-22', 'R-100', 'AR')", ['t' => $arId, 'a' => $betrag]);
    $db->execute("INSERT INTO acc_trans (trans_id, chart_id, amount, transdate, source, chart_link) VALUES (:t, 1000, :a, '2026-12-22', :s, 'AR_paid')", ['t' => $arId, 'a' => -$betrag, 's' => $beleg]);
};
$zahle(119, '3');
tseSync($db, 1);
$t = letzte($db)[0];
pruefe('Barzahlung an der Rechnung: Forderungsauflösung, nicht steuerbar',
    $t['lines'][0]['gv_typ'] === 'Forderungsaufloesung' && $t['process_data'] === 'Beleg^0.00_0.00_0.00_0.00_119.00^119.00:Bar', $t['process_data']);
pruefe('Kunde und Rechnungsnummer am Vorgang', $t['partner'] === 'Erika Mustermann' && $t['description'] === 'Rechnung R-100');

// Barausgabe mit Vorsteuer
$glAusgabe = bucheGl($db, '4', 'Büromaterial', [[1000, 59.50], [4930, -50, 3], [1576, -9.50, 3]]);
tseSync($db, 1);
$t = letzte($db)[0];
pruefe('Barausgabe: Auszahlung, negativ', $t['lines'][0]['gv_typ'] === 'Auszahlung'
    && $t['process_data'] === 'Beleg^0.00_0.00_0.00_0.00_-59.50^-59.50:Bar', $t['process_data']);

// Geld zur Bank, Privateinlage
bucheGl($db, '5', 'Einzahlung Bank', [[1000, 100], [1360, -100]]);
bucheGl($db, '6', 'Privateinlage', [[1000, -30], [1890, 30]]);
pruefe('zwei Buchungen in einem Abgleich', tseSync($db, 1) === ['signed' => 2, 'failed' => 0]);
$zwei = letzte($db, 2);
pruefe('Bank: Geldtransit, Privatkonto: Privateinlage',
    $zwei[1]['lines'][0]['gv_typ'] === 'Geldtransit' && $zwei[0]['lines'][0]['gv_typ'] === 'Privateinlage', [$zwei[1]['lines'], $zwei[0]['lines']]);

// Nicht abgesicherte Kasse bleibt außen vor
bucheGl($db, 'N1', 'Nebenkasse', [[1010, -10], [8400, 8.40, 1], [1776, 1.60, 1]]);
pruefe('Nebenkasse ohne TSE wird nicht signiert', tseSync($db, 1) === ['signed' => 0, 'failed' => 0]);

// ── Änderungen an gebuchten Vorgängen ────────────────────────────────────────
echo "Änderungen an gebuchten Vorgängen\n";

// Faktura-Editor: Zahlung löschen und unverändert neu schreiben (neue acc_trans_id)
$db->execute("DELETE FROM acc_trans WHERE trans_id = :t", ['t' => $arId]);
$zahle(119, '3');
pruefe('unverändert neu geschriebene Zahlung löst nichts aus', tseSync($db, 1) === ['signed' => 0, 'failed' => 0]);

// Betrag der Zahlung geändert: Storno des alten Vorgangs, neuer Vorgang
$db->execute("DELETE FROM acc_trans WHERE trans_id = :t", ['t' => $arId]);
$zahle(100, '3');
pruefe('geänderter Betrag: Storno und neuer Beleg', tseSync($db, 1) === ['signed' => 2, 'failed' => 0]);
$zwei = letzte($db, 2);
pruefe('Stornobeleg mit Gegenbetrag und Verweis', $zwei[1]['kind'] === 'storno' && floatval($zwei[1]['amount']) === -119.0
    && $zwei[1]['process_data'] === 'Beleg^0.00_0.00_0.00_0.00_-119.00^-119.00:Bar' && !empty($zwei[1]['storno_of']), $zwei[1]);
pruefe('neuer Beleg über 100,00', $zwei[0]['kind'] === 'beleg' && floatval($zwei[0]['amount']) === 100.0);

// Buchung gelöscht
$db->execute("DELETE FROM acc_trans WHERE trans_id = :t", ['t' => $glAusgabe]);
$db->execute("DELETE FROM gl WHERE id = :t", ['t' => $glAusgabe]);
pruefe('gelöschte Buchung bekommt einen Stornobeleg', tseSync($db, 1) === ['signed' => 1, 'failed' => 0]);
$t = letzte($db)[0];
pruefe('Storno der Ausgabe ist positiv', $t['kind'] === 'storno' && floatval($t['amount']) === 59.5 && $t['description'] === 'Büromaterial', $t);
pruefe('danach ist nichts mehr offen', $db->getOne("SELECT tse_pending() AS p")['p'] === '[]');

// Aufzeichnungen sind unveränderlich
$geaendert = true;
try { $db->execute("UPDATE tse_transactions SET amount = 1 WHERE id = :id", ['id' => $t['id']]); }
catch (\Throwable $e) { $geaendert = false; }
pruefe('Aufzeichnung lässt sich nicht ändern', !$geaendert);
$geloescht = true;
try { $db->execute("DELETE FROM tse_transactions WHERE id = :id", ['id' => $t['id']]); }
catch (\Throwable $e) { $geloescht = false; }
pruefe('Aufzeichnung lässt sich nicht löschen', !$geloescht);

// ── Ausfall der TSE ──────────────────────────────────────────────────────────
echo "Ausfall der TSE\n";

api('setTseOutageSimulation', ['enabled' => true]);
$glAusfall = bucheGl($db, '7', 'Verkauf bei Ausfall', [[1000, -11.90], [8400, 10, 1], [1776, 1.90, 1]]);
pruefe('bei Ausfall wird aufgezeichnet, nicht signiert', tseSync($db, 1) === ['signed' => 0, 'failed' => 1]);
$t = letzte($db)[0];
pruefe('Vorgang trägt Status und Grund', $t['status'] === 'failed' && $t['signature'] === null && strpos($t['error'], 'Ausfall') !== false, $t);
pruefe('fehlgeschlagener Vorgang wird nicht endlos wiederholt', tseSync($db, 1) === ['signed' => 0, 'failed' => 0]);
$overview = api('getTseOverview', ['cash_register_id' => 1000])['payload'];
pruefe('Übersicht meldet den Ausfall', !empty($overview['outage']['since']), $overview['outage']);

api('setTseOutageSimulation', ['enabled' => false]);
bucheGl($db, '8', 'Verkauf nach Ausfall', [[1000, -23.80], [8400, 20, 1], [1776, 3.80, 1]]);
pruefe('nach dem Ausfall wird wieder signiert', tseSync($db, 1) === ['signed' => 1, 'failed' => 0]);
$events = array_column($db->getAll("SELECT event FROM tse_events ORDER BY id"), 'event');
pruefe('Protokoll: aktiviert, Ausfall-Beginn, Ausfall-Ende', $events === ['aktiviert', 'ausfall_beginn', 'ausfall_ende'], $events);
$overview = api('getTseOverview', ['cash_register_id' => 1000])['payload'];
pruefe('Übersicht: Ausfall beendet', empty($overview['outage']));
pruefe('Signaturzähler lückenlos (2 je Vorgang)',
    intval($db->getOne("SELECT max(signature_counter) AS m FROM tse_transactions")['m'])
    === 2 * intval($db->getOne("SELECT count(*) AS n FROM tse_transactions WHERE status = 'signed'")['n']));

// ── Beleg ────────────────────────────────────────────────────────────────────
echo "Beleg\n";

$signiert = $db->getOne("SELECT id FROM tse_transactions WHERE trans_id = :t", ['t' => $glSplit])['id'];
$beleg = json_decode($db->getOne("SELECT tse_receipt(:id) AS r", ['id' => $signiert])['r'], true);
$qr = explode(';', $beleg['qr']);
pruefe('QR-Inhalt: zwölf Felder, Version, Kasse, Vorgangsart', count($qr) === 12 && $qr[0] === 'V0' && $qr[1] === 'OSERP-1000' && $qr[2] === 'Kassenbeleg-V1', $beleg['qr']);
pruefe('QR-Inhalt: Algorithmus, Signatur, Schlüssel', $qr[8] === 'ecdsa-plain-SHA256' && $qr[10] === $beleg['signature'] && $qr[11] === $device['public_key']);
$pdf = api('getTseReceiptPdf', ['id' => $signiert]);
pruefe('Beleg-PDF wird erzeugt', substr(base64_decode($pdf['payload']['data'] ?? ''), 0, 4) === '%PDF');
if (_tse_qrPng('test') !== null) {
    pruefe('QR-Code als Bild im Beleg', strpos(base64_decode($pdf['payload']['data']), '/Subtype /Image') !== false);
} else {
    echo "  (qrencode nicht installiert — Beleg ohne QR-Bild)\n";
}
$ausfall = $db->getOne("SELECT id FROM tse_transactions WHERE trans_id = :t", ['t' => $glAusfall])['id'];
$pdf = api('getTseReceiptPdf', ['id' => $ausfall]);
pruefe('Beleg eines Ausfall-Vorgangs wird erzeugt', substr(base64_decode($pdf['payload']['data'] ?? ''), 0, 4) === '%PDF');
pruefe('Ausfall-Beleg hat keinen QR-Inhalt',
    json_decode($db->getOne("SELECT tse_receipt(:id) AS r", ['id' => $ausfall])['r'], true)['qr'] === null);

$sig = api('getTseSignatures', ['cash_register_id' => 1000, 'from_date' => '2026-12-01', 'to_date' => '2026-12-31'])['payload']['signatures'];
pruefe('Signaturliste enthält nur geltende Vorgänge',
    !in_array($glAusgabe, array_column($sig, 'trans_id'), true) && in_array($glSplit, array_column($sig, 'trans_id'), true), $sig);

// ── Tagesabschluss ───────────────────────────────────────────────────────────
echo "Tagesabschluss\n";

$r = api('closeCashDay', ['cash_register_id' => 1010]);
pruefe('Abschluss einer nicht abgesicherten Kasse wird abgelehnt', empty($r['payload']['closing']));

$soll = floatval($db->getOne("SELECT tse_cash_balance(1000) AS b")['b']);
$z = api('closeCashDay', ['cash_register_id' => 1000, 'counted_balance' => $soll - 0.5,
    'counts' => [['value' => 50, 'count' => 5], ['value' => 0.5, 'count' => 3]], 'note' => 'Wechselgeld'])['payload']['closing'] ?? null;
$bewegungen = floatval($db->getOne("SELECT sum(amount) AS s FROM tse_transactions WHERE chart_id = 1000 AND kind <> 'vorbestand'")['s']);
pruefe('erster Abschluss hat Nummer 1', intval($z['z_nr'] ?? 0) === 1, $z);
pruefe('Abschluss umfasst alle Vorgänge', intval($z['summary']['count']) === count($z['transactions']) && count($z['transactions']) === 10, $z['summary']);
pruefe('Summe der Vorgänge stimmt', abs(floatval($z['summary']['total']) - $bewegungen) < 0.005, $z['summary']['total']);
pruefe('Geschäftsvorfälle ergeben die Summe',
    abs(array_sum(array_column($z['summary']['businesscases'], 'brutto')) - $bewegungen) < 0.005, $z['summary']['businesscases']);
pruefe('Soll-Bestand und Differenz', abs(floatval($z['expected_balance']) - $soll) < 0.005 && abs(floatval($z['difference']) + 0.5) < 0.005);
pruefe('Ausfall und Stornos sind gezählt', intval($z['summary']['failed']) === 1 && intval($z['summary']['stornos']) === 2);

$pdf = api('getCashClosingPdf', ['id' => $z['id']]);
pruefe('Z-Bericht als PDF', substr(base64_decode($pdf['payload']['data'] ?? ''), 0, 4) === '%PDF');

bucheGl($db, '9', 'Verkauf am nächsten Tag', [[1000, -119], [8400, 100, 1], [1776, 19, 1]]);
$z2 = api('closeCashDay', ['cash_register_id' => 1000])['payload']['closing'];
pruefe('zweiter Abschluss: Nummer 2, ein Vorgang, ohne Zählung', intval($z2['z_nr']) === 2 && count($z2['transactions']) === 1 && $z2['counted_balance'] === null, $z2);
$z3 = api('closeCashDay', ['cash_register_id' => 1000])['payload']['closing'];
pruefe('Abschluss ohne Vorgänge ist möglich', intval($z3['z_nr']) === 3 && count($z3['transactions']) === 0, $z3);
pruefe('nach einem Abschluss ohne Vorgänge ist nichts offen',
    intval(api('getTseOverview', ['cash_register_id' => 1000])['payload']['open']['count']) === 0);
pruefe('Liste der Abschlüsse, jüngster zuerst',
    array_column(api('getCashClosings', ['cash_register_id' => 1000])['payload']['closings'], 'z_nr') === [3, 2, 1]);

// ── DSFinV-K ─────────────────────────────────────────────────────────────────
echo "DSFinV-K\n";

$r = api('getDsfinvkExport', ['cash_register_id' => 1000, 'from_date' => '2020-01-01', 'to_date' => '2020-12-31']);
pruefe('Export ohne Abschluss im Zeitraum wird abgelehnt', ($r['success'] ?? true) === false);

$r = api('getDsfinvkExport', ['cash_register_id' => 1000]);
pruefe('Export wird erzeugt', ($r['success'] ?? false) === true && intval($r['payload']['closings'] ?? 0) === 3, $r['text'] ?? null);
$dir = sys_get_temp_dir() . '/tse_test_' . getmypid();
@mkdir($dir);
file_put_contents($dir . '/export.zip', base64_decode($r['payload']['data'] ?? ''));
$zip = new ZipArchive();
$zip->open($dir . '/export.zip');
$zip->extractTo($dir);
$namen = [];
for ($i = 0; $i < $zip->numFiles; $i++) $namen[] = $zip->getNameIndex($i);
$zip->close();
pruefe('Paket enthält 20 Tabellen, index.xml und DTD', count($namen) === 22 && in_array('index.xml', $namen, true) && in_array('gdpdu-01-09-2004.dtd', $namen, true), $namen);

$doc = new DOMDocument();
$doc->load($dir . '/index.xml');
libxml_use_internal_errors(true);
pruefe('index.xml ist gegen die DTD gültig', $doc->validate(), array_map(fn($e) => trim($e->message), libxml_get_errors()));
pruefe('Firma steht im Kopf der index.xml', $doc->getElementsByTagName('DataSupplier')->item(0)->getElementsByTagName('Name')->item(0)->textContent === 'Testwerkstatt GmbH');

/** CSV einer Tabelle des Pakets als Liste von Zeilen (Spaltenname => Wert) */
$csv = function (string $name) use ($dir): array {
    $zeilen = array_filter(explode("\r\n", file_get_contents($dir . '/' . $name)), 'strlen');
    $kopf = str_getcsv(array_shift($zeilen), ';', '"', '');
    return array_map(fn($z) => array_combine($kopf, str_getcsv($z, ';', '"', '')), array_values($zeilen));
};
// Jede Datei hat genau die Spalten der Strukturbeschreibung
$spaltenOk = true;
foreach ($doc->getElementsByTagName('Table') as $table) {
    $datei = $table->getElementsByTagName('URL')->item(0)->textContent;
    $soll = [];
    foreach ($table->getElementsByTagName('VariableColumn') as $c) $soll[] = $c->getElementsByTagName('Name')->item(0)->textContent;
    $kopf = str_getcsv(explode("\r\n", file_get_contents($dir . '/' . $datei))[0], ';', '"', '');
    if ($kopf !== $soll) { $spaltenOk = false; echo "    Spalten weichen ab: $datei\n"; }
}
pruefe('alle Dateien haben die Spalten der index.xml', $spaltenOk);

$bons = $csv('transactions.csv');
pruefe('Bonkopf: elf Vorgänge in drei Abschlüssen', count($bons) === 11 && count($csv('cashpointclosing.csv')) === 3, count($bons));
pruefe('Bonkopf: Betrag mit Dezimalkomma', in_array('226,00', array_column($bons, 'UMS_BRUTTO'), true), array_column($bons, 'UMS_BRUTTO'));
pruefe('Bonkopf: zwei Stornobelege gekennzeichnet', count(array_filter($bons, fn($b) => $b['BON_STORNO'] === '1')) === 2);
$tse = $csv('transactions_tse.csv');
pruefe('TSE-Daten je Bon, ein Ausfall mit Grund',
    count($tse) === 11 && count(array_filter($tse, fn($x) => $x['TSE_TA_SIG'] === '' && $x['TSE_TA_FEHLER'] !== '')) === 1);
pruefe('Stammdaten der TSE', ($csv('tse.csv')[0]['TSE_SERIAL'] ?? '') === $device['serial_number'] && $csv('tse.csv')[0]['TSE_SIG_ALGO'] === 'ecdsa-plain-SHA256');
$ust = $csv('transactions_vat.csv');
$split = array_values(array_filter($ust, fn($x) => $x['BON_ID'] === (string)$signiert));
pruefe('Umsatzsteuer je Bon: 19 % und 7 %', count($split) === 2 && $split[0]['BON_BRUTTO'] === '119,00000' && $split[0]['BON_UST'] === '19,00000'
    && $split[1]['BON_NETTO'] === '100,00000', $split);
pruefe('Positionen und Zahlarten je Bon', count($csv('lines.csv')) === 12 && count($csv('datapayment.csv')) === 11, count($csv('lines.csv')));
$ref = $csv('references.csv');
pruefe('Verweise: Stornos auf den Ursprungsbeleg, Barzahlung auf die Rechnung',
    count(array_filter($ref, fn($x) => $x['REF_TYP'] === 'Transaktion')) === 2
    && count(array_filter($ref, fn($x) => $x['REF_TYP'] === 'ExterneRechnung' && $x['REF_NAME'] === 'R-100')) === 3, $ref);
$gv = $csv('businesscases.csv');
pruefe('Geschäftsvorfälle des ersten Abschlusses ergeben dessen Summe',
    abs(array_sum(array_map(fn($x) => $x['Z_NR'] === '1' ? floatval(str_replace(',', '.', $x['Z_UMS_BRUTTO'])) : 0, $gv)) - $bewegungen) < 0.005);
pruefe('Kassenstammdaten', $csv('cashregister.csv')[0]['KASSE_SERIENNR'] === 'OSERP-1000' && $csv('cashpointclosing.csv')[0]['PLZ'] === '12345'
    && $csv('cashpointclosing.csv')[0]['ORT'] === 'Musterstadt', $csv('cashpointclosing.csv')[0]);

array_map('unlink', glob($dir . '/*'));
@rmdir($dir);

// ── Ablösung ─────────────────────────────────────────────────────────────────
echo "Ablösung der TSE\n";

api('activateTse', ['driver' => 'test', 'name' => 'Zweite TSE', 'chart_ids' => [1000, 1010]]);
pruefe('nur eine TSE ist aktiv', intval($db->getOne("SELECT count(*) AS n FROM tse_devices WHERE active")['n']) === 1
    && intval($db->getOne("SELECT count(*) AS n FROM tse_devices")['n']) === 2);
pruefe('Nebenkasse ist jetzt abgesichert, ihre alte Buchung ist Vorbestand',
    intval($db->getOne("SELECT count(*) AS n FROM tse_transactions WHERE chart_id = 1010 AND kind = 'vorbestand'")['n']) === 1);
pruefe('Ablösung löst keine Nachsignatur aus', $db->getOne("SELECT tse_pending() AS p")['p'] === '[]');
bucheGl($db, '10', 'Verkauf mit neuer TSE', [[1000, -119], [8400, 100, 1], [1776, 19, 1]]);
tseSync($db, 1);
$t = letzte($db)[0];
pruefe('neue TSE zählt von vorn, Bon-Nummer läuft weiter', intval($t['transaction_number']) === 1 && intval($t['bon_nr']) === 12, [$t['transaction_number'], $t['bon_nr']]);

api('deactivateTse', []);
bucheGl($db, '11', 'Verkauf ohne TSE', [[1000, -5], [8400, 4.20, 1], [1776, 0.80, 1]]);
pruefe('nach der Außerbetriebnahme wird nichts mehr signiert', tseSync($db, 1) === ['signed' => 0, 'failed' => 0]);

// ── Ergebnis ─────────────────────────────────────────────────────────────────
echo "\n" . ($anzahl - $fehler) . " von $anzahl Prüfungen bestanden\n";
$pdo = null;
exit($fehler ? 1 : 0);
