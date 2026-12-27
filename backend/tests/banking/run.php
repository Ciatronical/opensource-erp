#!/usr/bin/env php
<?php
// backend/tests/banking/run.php

/**
 * Automatisierte Tests des Bankmoduls: Kontostand, FinTS-Abruf, Import
 *
 * Aufruf:  php backend/tests/banking/run.php
 *
 * Läuft in einer eigenen Wegwerf-Datenbank (oserp_banking_test), nie in einer
 * Firmen-Datenbank. Das Schema kommt aus dem Repository: die k9o-Basis
 * (backend/upstall/skr03) und darauf die CRM-Erweiterung über denselben
 * Upstall-Code wie ein echtes Update.
 *
 * Die Bank ist eine Attrappe (BankAttrappe): sie verlangt je nach Drehbuch
 * eine TAN bei der Anmeldung und/oder beim Umsatzabruf und bietet die Umsätze
 * als MT940 (HKKAZ) oder nur als CAMT (HKCAZ) an. Die Anfrage an die Bank baut
 * dabei der echte Code der FinTS-Bibliothek, die Attrappe zeichnet sie auf.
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
require_once $apiDir.'/lib/ai_model.php';
require_once $apiDir.'/lib/extensions.php';
require_once $apiDir.'/lib/upstall.php';
require_once $apiDir.'/update/update.php';
require_once $apiDir.'/lib/kontenrahmen.php';
require_once $apiDir.'/banking/banking.php';
require_once $apiDir.'/banking/transactions.php';
require_once $apiDir.'/banking/transfers.php';
require_once $apiDir.'/banking/banking_utils.php';
require_once $apiDir.'/banking/fints.php';
require_once $apiDir.'/banking/lib/camt.php';
require_once $apiDir.'/accounting/dunning.php';
require_once $apiDir.'/faktura/recurring_sql.php';
require_once $apiDir.'/accounting/cockpit.php';
require_once dirname(__DIR__, 2).'/vendor/autoload.php';

const BANKING_TEST_DB = 'oserp_banking_test';
// fintsCreate() baut damit die Attrappe statt einer echten Bankverbindung
const OSERP_FINTS_TEST_CLASS = 'BankAttrappe';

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

/** Betrag vergleichen (auf den Cent) */
function gleich($ist, float $soll): bool {
    return $ist !== null && abs((float)$ist - $soll) < 0.005;
}

/** Ausgabe einer API-Funktion (resultInfo schreibt JSON) als Array */
function api(string $fn, array $data): array {
    ob_start();
    try {
        $fn($data);
    } catch (\Throwable $e) {
        // Im Betrieb fängt der Dispatcher (api.call.php) die Ausnahme genauso ab
        ob_end_clean();
        return ['success' => false, 'text' => get_class($e) . ': ' . $e->getMessage()];
    }
    return json_decode(ob_get_clean(), true) ?: [];
}

/** Sichtbarer Text eines FPDF-Dokuments (base64): alle Textstücke der Seiten */
function pdfText(string $base64): string {
    $pdf = base64_decode($base64);
    $text = '';
    if (preg_match_all('/stream\r?\n(.*?)\r?\nendstream/s', $pdf, $streams)) {
        foreach ($streams[1] as $stream) {
            $plain = @gzuncompress($stream);
            $plain = $plain === false ? $stream : $plain;
            if (preg_match_all('/\((.*?)(?<!\\\\)\)\s*Tj/s', $plain, $pieces)) {
                $text .= implode("\n", $pieces[1]) . "\n";
            }
        }
    }
    return mb_convert_encoding($text, 'UTF-8', 'Windows-1252');
}

// ── Bank-Attrappe ────────────────────────────────────────────────────────────

/** TAN-Abfrage der Attrappe */
class AttrappeTan implements \Fhp\Model\TanRequest {
    public function getProcessId(): string { return 'ATTRAPPE'; }
    public function getChallenge(): ?string { return 'Bitte TAN eingeben'; }
    public function getTanMediumName(): ?string { return 'Attrappe'; }
    public function getChallengeHhdUc(): ?\Fhp\Syntax\Bin { return null; }
}

/** Anmeldung an der Attrappe — ohne die Zugangsdaten der echten Anmeldung */
class AttrappeLogin extends \Fhp\Protocol\DialogInitialization {
    public static function neu(): self {
        return (new \ReflectionClass(self::class))->newInstanceWithoutConstructor();
    }
    public function __serialize(): array { return \Fhp\BaseAction::__serialize(); }
    public function __unserialize(array $serialized): void { \Fhp\BaseAction::__unserialize($serialized); }
}

/**
 * Simulierter FinTS-Zugang. Drehbuch und Aufzeichnung stehen statisch, weil
 * zwischen Abruf und TAN-Freigabe — wie im Betrieb — eine neue Instanz entsteht.
 */
class BankAttrappe extends \Fhp\FinTs {
    public const IBAN = 'DE02120300000000202051';

    /** Drehbuch: wann verlangt die Bank eine TAN, welchen Abrufweg bietet sie, was liefert sie */
    public static array $drehbuch = [];
    /** Aufzeichnung: jede Umsatzanfrage, wie die Bibliothek sie an die Bank schicken würde */
    public static array $anfragen = [];

    private ?\Fhp\Protocol\BPD $attrappeBpd = null;

    public static function neu(array $drehbuch): void {
        self::$drehbuch = $drehbuch + [
            'login_tan' => false, 'abruf_tan' => false, 'nur_camt' => false,
            'konto_nur_camt' => false, 'hkcaz_erlaubt' => true,
            'umsaetze' => [], 'camt' => [],
        ];
        self::$anfragen = [];
    }

    public static function new(\Fhp\Options\FinTsOptions $options, \Fhp\Options\Credentials $credentials, ?string $persistedInstance = null): \Fhp\FinTs {
        $fints = new static($options, $credentials);
        $fints->parameterAufbauen();
        return $fints;
    }

    /** BPD und UPD nach Drehbuch — echte Parameter-Segmente der Bibliothek */
    private function parameterAufbauen(): void {
        $d = self::$drehbuch;
        $bpd = new \Fhp\Protocol\BPD();
        if (!$d['nur_camt']) {
            $bpd->parameters['HIKAZS'][7] = \Fhp\Segment\KAZ\HIKAZSv7::parse("HIKAZS:23:7:4+1+1+1+90:N:N'");
        }
        $bpd->parameters['HICAZS'][1] = \Fhp\Segment\CAZ\HICAZSv1::parse(
            "HICAZS:24:1:4+1+1+1+450:N:N:urn?:iso?:std?:iso?:20022?:tech?:xsd?:camt.052.001.02'");
        $this->attrappeBpd = $bpd;

        $erlaubt = ['HKSPA'];
        if (!$d['nur_camt'] && !$d['konto_nur_camt']) $erlaubt[] = 'HKKAZ';
        if ($d['hkcaz_erlaubt']) $erlaubt[] = 'HKCAZ';
        $hiupd = \Fhp\Segment\HIUPD\HIUPDv6::createEmpty();
        $hiupd->iban = self::IBAN;
        $hiupd->kundenId = 'test';
        $hiupd->name1 = 'Testkonto';
        $hiupd->erlaubteGeschaeftsvorfaelle = array_map(function ($name) {
            $e = new \Fhp\Segment\HIUPD\ErlaubteGeschaeftsvorfaelleV2();
            $e->geschaeftsvorfall = $name;
            $e->anzahlBenoetigterSignaturen = 1;
            return $e;
        }, $erlaubt);
        $upd = new \Fhp\Protocol\UPD();
        $upd->hiupd = [$hiupd];
        // Die UPD hält die Bibliothek privat — dort liest sie auch fintsUseCamtStatements()
        \Closure::bind(function () use ($upd) { $this->upd = $upd; }, $this, \Fhp\FinTs::class)();
    }

    public function getBpd(): \Fhp\Protocol\BPD { return $this->attrappeBpd; }
    public function persist(bool $minimal = false): string { return 'attrappe'; }
    public function loadPersistedInstance(string $persistedInstance) {}
    public function forgetDialog() {}
    public function getSelectedTanMode(): ?\Fhp\Model\TanMode { return null; }

    public function login(): \Fhp\Protocol\DialogInitialization {
        $login = AttrappeLogin::neu();
        if (self::$drehbuch['login_tan']) {
            $login->setTanRequest(new AttrappeTan());
        } else {
            self::erledigt($login);
        }
        return $login;
    }

    public function execute(\Fhp\BaseAction $action) {
        if ($action instanceof \Fhp\Action\GetSEPAAccounts) {
            $konto = (new \Fhp\Model\SEPAAccount())->setIban(self::IBAN)->setBic('BYLADEM1001')
                ->setAccountNumber('202051')->setBlz('12030000');
            // Ein zweites Konto desselben Zugangs — es darf nie gewählt werden
            $fremd = (new \Fhp\Model\SEPAAccount())->setIban('DE91100000000123456789')->setBic('MARKDEF1100')
                ->setAccountNumber('123456789')->setBlz('10000000');
            \Closure::bind(function () use ($konto, $fremd) { $this->accounts = [$fremd, $konto]; }, $action, \Fhp\Action\GetSEPAAccounts::class)();
            self::erledigt($action);
            return;
        }

        // Umsatzabruf: die Bibliothek baut die echte Anfrage. Bietet die Bank
        // den Geschäftsvorfall nicht an, scheitert sie hier wie im Betrieb.
        $upd = \Closure::bind(fn() => $this->upd, $this, \Fhp\FinTs::class)();
        $segmente = $action->getNextRequest($this->attrappeBpd, $upd);
        $segment = $segmente[0];
        // Die Segmentnummern vergibt im Betrieb der Nachrichtenaufbau der Bibliothek
        foreach ($segmente as $i => $s) $s->setSegmentNumber(3 + $i);
        $action->setRequestSegmentNumbers(array_map(fn($s) => $s->getSegmentNumber(), $segmente));
        $kto = $segment->kontoverbindungInternational ?? null;
        self::$anfragen[] = [
            'segment' => $segment->getName(),
            'von'     => $segment->vonDatum,
            'bis'     => $segment->bisDatum,
            'iban'    => $kto ? $kto->iban : null,
        ];

        if (self::$drehbuch['abruf_tan']) {
            $action->setTanRequest(new AttrappeTan());
            return;
        }
        self::liefern($action);
    }

    public function submitTan(\Fhp\BaseAction $action, string $tan) {
        if ($action instanceof AttrappeLogin) {
            self::erledigt($action);
            return;
        }
        self::liefern($action);
    }

    public function checkDecoupledSubmission(\Fhp\BaseAction $action): bool {
        $this->submitTan($action, '');
        return true;
    }

    /** Aktion als abgeschlossen markieren, TAN-Abfrage entfernen */
    private static function erledigt(\Fhp\BaseAction $action): void {
        \Closure::bind(function () { $this->isDone = true; $this->tanRequest = null; }, $action, \Fhp\BaseAction::class)();
    }

    /** Antwort der Bank auf den Umsatzabruf in die Aktion legen */
    private static function liefern(\Fhp\BaseAction $action): void {
        if ($action instanceof \Fhp\Action\GetStatementOfAccountXML) {
            $xml = self::$drehbuch['camt'];
            \Closure::bind(function () use ($xml) { $this->xml = $xml; }, $action, \Fhp\Action\GetStatementOfAccountXML::class)();
        } else {
            $auszug = new \Fhp\Model\StatementOfAccount\StatementOfAccount();
            $statements = self::$drehbuch['umsaetze'];
            \Closure::bind(function () use ($statements) { $this->statements = $statements; }, $auszug, \Fhp\Model\StatementOfAccount\StatementOfAccount::class)();
            \Closure::bind(function () use ($auszug) { $this->statement = $auszug; }, $action, \Fhp\Action\GetStatementOfAccount::class)();
        }
        self::erledigt($action);
    }
}

/** Ein MT940-Tagesauszug der Bibliothek aus Kurzangaben: [betrag, zweck, name, konto, e2e] je Umsatz */
function tagesauszug(string $datum, array $umsaetze): \Fhp\Model\StatementOfAccount\Statement {
    $statement = new \Fhp\Model\StatementOfAccount\Statement();
    $statement->setDate(new \DateTime($datum));
    foreach ($umsaetze as $u) {
        [$betrag, $zweck, $name, $konto] = $u;
        $t = new \Fhp\Model\StatementOfAccount\Transaction();
        $t->setBookingDate(new \DateTime($datum));
        $t->setValutaDate(new \DateTime($datum));
        $t->setAmount(abs($betrag));
        $t->setCreditDebit($betrag < 0
            ? \Fhp\Model\StatementOfAccount\Transaction::CD_DEBIT
            : \Fhp\Model\StatementOfAccount\Transaction::CD_CREDIT);
        $t->setBooked($u['gebucht'] ?? true);
        $t->setIsStorno(false);
        $t->setBookingCode('805');
        $t->setBookingText('Entgelt');
        $t->setDescription1($zweck);
        $t->setDescription2('');
        $t->setStructuredDescription(array_filter(['SVWZ' => $zweck, 'EREF' => $u[4] ?? '']));
        $t->setName($name);
        $t->setAccountNumber($konto);
        $t->setBankCode($konto === '' ? '' : 'BYLADEM1001');
        $t->setPN(0);
        $t->setTextKeyAddition(0);
        $statement->addTransaction($t);
    }
    return $statement;
}

/** Eine CAMT-Buchung (Ntry) als XML */
function camtNtry(string $datum, string $betrag, string $richtung, string $zweck, string $name, string $iban, array $o = []): string {
    $status = $o['status'] ?? 'BOOK';
    $sts = ($o['version'] ?? 2) >= 8 ? "<Sts><Cd>$status</Cd></Sts>" : "<Sts>$status</Sts>";
    $partei = $richtung === 'CRDT' ? 'Dbtr' : 'Cdtr';
    $nm = ($o['version'] ?? 2) >= 8 ? "<Pty><Nm>$name</Nm></Pty>" : "<Nm>$name</Nm>";
    $e2e = $o['e2e'] ?? 'NOTPROVIDED';
    $ccy = $o['ccy'] ?? 'EUR';
    $details = $o['details'] ?? "<NtryDtls><TxDtls><Refs><EndToEndId>$e2e</EndToEndId></Refs>"
        . "<RltdPties><$partei>$nm</$partei><{$partei}Acct><Id><IBAN>$iban</IBAN></Id></{$partei}Acct></RltdPties>"
        . "<RmtInf><Ustrd>$zweck</Ustrd></RmtInf></TxDtls></NtryDtls>";
    return "<Ntry><Amt Ccy=\"$ccy\">$betrag</Amt><CdtDbtInd>$richtung</CdtDbtInd>$sts"
        . "<BookgDt><Dt>$datum</Dt></BookgDt><ValDt><Dt>$datum</Dt></ValDt>"
        . "<BkTxCd><Prtry><Cd>NTRF+166+9243+997</Cd></Prtry></BkTxCd>$details"
        . "<AddtlNtryInf>" . ($o['buchungstext'] ?? 'SEPA-Überweisung') . "</AddtlNtryInf></Ntry>";
}

/** Ein CAMT-Dokument (camt.052) mit Berichten je Konto: [iban => [Ntry-XML, …]] */
function camtDokument(array $berichte, string $version = '02'): string {
    $xml = '<?xml version="1.0" encoding="UTF-8"?><Document xmlns="urn:iso:std:iso:20022:tech:xsd:camt.052.001.' . $version . '"><BkToCstmrAcctRpt>'
        . '<GrpHdr><MsgId>T1</MsgId><CreDtTm>2026-11-02T08:00:00</CreDtTm></GrpHdr>';
    foreach ($berichte as $iban => $eintraege) {
        $xml .= "<Rpt><Id>R1</Id><Acct><Id><IBAN>$iban</IBAN></Id></Acct>" . implode('', $eintraege) . '</Rpt>';
    }
    return $xml . '</BkToCstmrAcctRpt></Document>';
}

// ── Datenbank ────────────────────────────────────────────────────────────────

$admin = connectPDO(DB_HOST, DB_PORT, 'postgres', DB_AUTH_USER, DB_AUTH_PASS);
$admin->exec('DROP DATABASE IF EXISTS "' . BANKING_TEST_DB . '" WITH (FORCE)');
$admin->exec('CREATE DATABASE "' . BANKING_TEST_DB . '"');

// k9o-Basis: ein pg_dump, der den Suchpfad der Sitzung leert — deshalb in
// eigener Verbindung einspielen und danach neu verbinden.
$basis = connectPDO(DB_HOST, DB_PORT, BANKING_TEST_DB, DB_AUTH_USER, DB_AUTH_PASS);
$basis->exec(file_get_contents(dirname(__DIR__, 2).'/upstall/skr03/company_schema.sql'));
$basis = null;

$pdo = connectPDO(DB_HOST, DB_PORT, BANKING_TEST_DB, DB_AUTH_USER, DB_AUTH_PASS);
$db = DbhCompany::begin($pdo);
$schema = updateDatabaseSchema([dirname(__DIR__, 2).'/upstall/crm/company_schema.sql'], [], false, $db);
if (!$schema['success']) {
    echo "CRM-Schema ließ sich nicht einspielen: " . implode('; ', array_slice($schema['errors'], 0, 5)) . "\n";
    exit(1);
}
$db->execute("INSERT INTO defaults_oserp (key, value) VALUES ('fints_product_id', 'TESTPRODUKT') ON CONFLICT (key) DO UPDATE SET value = EXCLUDED.value", []);
$db->execute("UPDATE defaults SET company = 'Testwerkstatt GmbH'", []);

// Jedes Bankkonto braucht sein eigenes Sachkonto (bank_accounts.chart_id ist eindeutig)
$chartIds = array_map('intval', array_column($db->getAll("SELECT id FROM chart ORDER BY (accno = '1200') DESC, id"), 'id'));

/** Leeres Testkonto anlegen; liefert die ID */
function konto($db, string $name, ?string $startdatum = null, ?float $startsaldo = null, string $iban = BankAttrappe::IBAN): int {
    global $chartIds;
    static $sort = 0;
    $chartId = $chartIds[$sort];
    return intval($db->getOne(
        "INSERT INTO bank_accounts (name, iban, bic, bank, bank_code, account_number, chart_id, sortkey,
                                    reconciliation_starting_date, reconciliation_starting_balance)
         VALUES (:name, :iban, 'BYLADEM1001', 'Testbank', '12030000', '202051', :chart, :sort, :sd, :sb) RETURNING id",
        ['name' => $name, 'iban' => $iban, 'chart' => $chartId, 'sort' => ++$sort, 'sd' => $startdatum, 'sb' => $startsaldo]
    )['id']);
}

/** Umsatz direkt anlegen (wie ein früherer Import) */
function umsatz($db, int $konto, string $datum, float $betrag, string $zweck = 'Test', string $name = '', string $gegenkonto = ''): void {
    $db->execute(
        "WITH ins AS (
            INSERT INTO bank_transactions (local_bank_account_id, transdate, valutadate, amount, purpose, remote_name,
                                           remote_account_number, remote_bank_code, transaction_code, end_to_end_id, currency_id)
            VALUES (:k, :d, :d2, :a, :z, :n, :g, '', '', '', (SELECT id FROM currencies WHERE name = 'EUR')) RETURNING id)
         INSERT INTO bank_transactions_ext (bank_transaction_id, match_status) SELECT id, 'unmatched' FROM ins",
        ['k' => $konto, 'd' => $datum, 'd2' => $datum, 'a' => $betrag, 'z' => $zweck, 'n' => $name, 'g' => $gegenkonto]
    );
}

/** Anzahl und Summe der Umsätze eines Kontos */
function bestand($db, int $konto): array {
    $r = $db->getOne("SELECT COUNT(*)::int AS n, COALESCE(SUM(amount), 0) AS summe FROM bank_transactions WHERE local_bank_account_id = :k", ['k' => $konto]);
    return [intval($r['n']), (float)$r['summe']];
}

/** Kontostand zum Stichtag über den gemeinsamen SQL-Ausdruck */
function stand($db, int $konto, ?string $stichtag): ?float {
    $sql = bankBalanceSql(':tag');
    $r = $db->getOne("SELECT {$sql} AS saldo FROM bank_accounts ba WHERE ba.id = :id", ['tag' => $stichtag, 'id' => $konto]);
    return $r ? (float)$r['saldo'] : null;
}

/** Letzter Eintrag des Importprotokolls eines Kontos */
function protokoll($db, int $konto): array {
    return $db->getOne("SELECT from_date, to_date, transaction_count, import_source FROM bank_import_log WHERE bank_account_id = :k ORDER BY id DESC LIMIT 1", ['k' => $konto]) ?: [];
}

/** FinTS-Zugang für ein Testkonto einrichten */
function fintsZugang($db, int $konto, ?string $syncFrom): void {
    $db->execute(
        "INSERT INTO bank_account_fints (bank_account_id, fints_url, fints_bank_code, fints_username, sync_from_date)
         VALUES (:k, 'https://bank.invalid/fints', '12030000', 'tester', :sf)",
        ['k' => $konto, 'sf' => $syncFrom]
    );
}

// ═════════════════════════════════════════════════════════════════════════════
echo "\n#5 Kontostand: Startsaldo gilt zum Startdatum\n";
// ═════════════════════════════════════════════════════════════════════════════

$k5 = konto($db, 'Saldo-Test', '2026-10-01', 10000);
umsatz($db, $k5, '2026-09-10', 2000, 'Gutschrift September');   // im Startsaldo schon enthalten
umsatz($db, $k5, '2026-10-15', -300, 'Belastung Oktober');

pruefe('Stand Ende Oktober 9.700', gleich(stand($db, $k5, '2026-10-31'), 9700), stand($db, $k5, '2026-10-31'));
pruefe('Stand Anfang Oktober (Ende 30.09.) 10.000', gleich(stand($db, $k5, '2026-09-30'), 10000), stand($db, $k5, '2026-09-30'));
pruefe('Stand am Startdatum 10.000', gleich(stand($db, $k5, '2026-10-01'), 10000), stand($db, $k5, '2026-10-01'));
pruefe('Rückrechnung: Stand 31.08. 8.000', gleich(stand($db, $k5, '2026-08-31'), 8000), stand($db, $k5, '2026-08-31'));
pruefe('Stand 10.09. (nach der Gutschrift) 10.000', gleich(stand($db, $k5, '2026-09-10'), 10000), stand($db, $k5, '2026-09-10'));
pruefe('Stand 09.09. (vor der Gutschrift) 8.000', gleich(stand($db, $k5, '2026-09-09'), 8000), stand($db, $k5, '2026-09-09'));
pruefe('Stand heute (ohne Stichtag) 9.700', gleich(stand($db, $k5, null), 9700), stand($db, $k5, null));

$r = api('getBankingOverview', []);
$zeile = current(array_filter($r['payload']['accounts'] ?? [], fn($a) => $a['id'] === $k5)) ?: [];
pruefe('Kontenübersicht 9.700', gleich($zeile['balance'] ?? null, 9700), $zeile['balance'] ?? $r);

$r = api('getBankTransactions', ['bank_account_id' => $k5, 'from_date' => '2026-10-01', 'to_date' => '2026-10-31']);
pruefe('Monatsansicht Oktober: Stand 9.700', gleich($r['payload']['balance_to'] ?? null, 9700), $r['payload']['balance_to'] ?? $r);
$r = api('getBankTransactions', ['bank_account_id' => $k5, 'from_date' => '2026-09-01', 'to_date' => '2026-09-30']);
pruefe('Monatsansicht September: Stand 10.000', gleich($r['payload']['balance_to'] ?? null, 10000), $r['payload']['balance_to'] ?? $r);
$r = api('getBankTransactions', ['bank_account_id' => $k5, 'from_date' => '2026-08-01', 'to_date' => '2026-08-31']);
pruefe('Monatsansicht August: Stand 8.000', gleich($r['payload']['balance_to'] ?? null, 8000), $r['payload']['balance_to'] ?? $r);

$r = api('getBankAccountStats', ['bank_account_id' => $k5]);
pruefe('Kontostatistik 9.700', gleich($r['payload']['stats']['balance'] ?? null, 9700), $r['payload']['stats']['balance'] ?? $r);
pruefe('Kontostatistik zählt weiter beide Umsätze', ($r['payload']['stats']['total_transactions'] ?? null) === 2, $r['payload']['stats'] ?? $r);

$r = api('exportTransactionsPdf', ['bank_account_id' => $k5, 'from_date' => '2026-10-01', 'to_date' => '2026-10-31']);
$text = pdfText($r['payload']['data'] ?? '');
pruefe('PDF Oktober: Anfangssaldo 10.000,00', str_contains($text, '10.000,00'), $r['success'] ?? $r);
pruefe('PDF Oktober: Endsaldo 9.700,00', str_contains($text, '9.700,00'));
pruefe('PDF Oktober: nirgends 12.000,00 oder 11.700,00', !str_contains($text, '12.000,00') && !str_contains($text, '11.700,00'));
$r = api('exportTransactionsPdf', ['bank_account_id' => $k5, 'from_date' => '2026-09-01', 'to_date' => '2026-09-30']);
$text = pdfText($r['payload']['data'] ?? '');
pruefe('PDF September: Anfangssaldo 8.000,00, Endsaldo 10.000,00', str_contains($text, '8.000,00') && str_contains($text, '10.000,00'), $r['success'] ?? $r);
$r = api('exportTransactionsPdf', ['bank_account_id' => $k5]);
$text = pdfText($r['payload']['data'] ?? '');
pruefe('PDF ohne Zeitraum: beginnt bei 8.000,00, endet bei 9.700,00', str_contains($text, '8.000,00') && str_contains($text, '9.700,00') && !str_contains($text, '11.700,00'), $r['success'] ?? $r);

$r = api('getBankingAlerts', ['bank_account_id' => $k5, 'balance_threshold' => 9800]);
$warnung = current(array_filter($r['payload']['alerts'] ?? [], fn($a) => $a['type'] === 'low_balance')) ?: [];
pruefe('Warnung niedriger Kontostand rechnet mit 9.700,00', str_contains($warnung['message'] ?? '', '9.700,00'), $r);
$r = api('getBankingAlerts', ['bank_account_id' => $k5, 'balance_threshold' => 9600]);
pruefe('Keine Warnung bei Schwelle 9.600', !array_filter($r['payload']['alerts'] ?? [['type' => 'low_balance']], fn($a) => $a['type'] === 'low_balance'), $r);

$r = api('getLiquidityForecast', ['bank_account_id' => $k5, 'days' => 7]);
pruefe('Liquiditätsprognose startet bei 9.700', gleich($r['payload']['start_balance'] ?? null, 9700), $r['payload']['start_balance'] ?? $r);

$r = api('getAccountingCockpit', ['as_of' => '2026-10-31']);
$cockpit = null;
array_walk_recursive($r, function ($wert, $schluessel) use (&$cockpit) { if ($schluessel === 'bank_balance') $cockpit = $wert; });
pruefe('Cockpit: Bankstand zum 31.10. 9.700', gleich($cockpit, 9700), $cockpit ?? $r);

// Umsatz am Startdatum selbst: steckt im Startsaldo (Endstand des Tages)
umsatz($db, $k5, '2026-10-01', 50, 'Am Stichtag');
umsatz($db, $k5, '2026-10-02', 7, 'Tag danach');
pruefe('Umsatz am Startdatum ändert den Stand des Startdatums nicht (10.000)', gleich(stand($db, $k5, '2026-10-01'), 10000), stand($db, $k5, '2026-10-01'));
pruefe('Vortag des Startdatums: 10.000 − 50 = 9.950', gleich(stand($db, $k5, '2026-09-30'), 9950), stand($db, $k5, '2026-09-30'));
pruefe('Tag nach dem Startdatum: 10.007', gleich(stand($db, $k5, '2026-10-02'), 10007), stand($db, $k5, '2026-10-02'));
pruefe('Stand heute: 9.707', gleich(stand($db, $k5, null), 9707), stand($db, $k5, null));
pruefe('31.08.: 7.950', gleich(stand($db, $k5, '2026-08-31'), 7950), stand($db, $k5, '2026-08-31'));

// Ohne Startdatum bleibt es beim bisherigen Verhalten: Startsaldo vor dem ersten Umsatz
$k5b = konto($db, 'Ohne Startdatum', null, 500, 'DE91100000000123456789');
umsatz($db, $k5b, '2026-09-10', 100);
pruefe('Ohne Startdatum: vor dem Umsatz 500, danach 600', gleich(stand($db, $k5b, '2026-09-09'), 500) && gleich(stand($db, $k5b, '2026-09-10'), 600) && gleich(stand($db, $k5b, null), 600));
$k5c = konto($db, 'Ohne Startsaldo', null, null, 'DE91100000000123456780');
pruefe('Ohne Startsaldo und ohne Umsätze: 0', gleich(stand($db, $k5c, null), 0), stand($db, $k5c, null));

// ═════════════════════════════════════════════════════════════════════════════
echo "\n#8 Import: Dublettenprüfung zählt, statt den ersten Treffer zu nehmen\n";
// ═════════════════════════════════════════════════════════════════════════════

$k8 = konto($db, 'Dubletten-Test', null, null, 'DE00100000000000000008');
$auszug = [tagesauszug('2026-10-15', [
    [-10, 'Gebühr', 'Empfänger A', 'DE11100000000000000001'],
    [-10, 'Gebühr', 'Empfänger B', 'DE22100000000000000002'],
])];
$n = importFintsStatements($db, $k8, $auszug, '2026-10-01', '2026-10-31');
pruefe('Erster Import: 2 Umsätze', $n === 2, $n);
pruefe('Bestand: 2 Buchungen, zusammen −20', bestand($db, $k8) === [2, -20.0], bestand($db, $k8));
$n = importFintsStatements($db, $k8, $auszug, '2026-10-01', '2026-10-31');
pruefe('Zweiter Import desselben Auszugs: 0 neue', $n === 0, $n);
pruefe('Bestand unverändert', bestand($db, $k8) === [2, -20.0], bestand($db, $k8));
$p = protokoll($db, $k8);
pruefe('Importprotokoll: Zeitraum und Anzahl', ($p['from_date'] ?? '') === '2026-10-01' && ($p['to_date'] ?? '') === '2026-10-31' && intval($p['transaction_count']) === 0, $p);
$ext = $db->getOne("SELECT COUNT(*)::int AS n FROM bank_transactions bt JOIN bank_transactions_ext e ON e.bank_transaction_id = bt.id WHERE bt.local_bank_account_id = :k AND e.match_status = 'unmatched'", ['k' => $k8]);
pruefe('Jeder Umsatz hat seinen Abstimmungsstatus', intval($ext['n']) === 2, $ext);

// Überlappender Abruf: derselbe Tag kommt mit einem weiteren Zeitraum noch einmal
$ueberlappend = [
    tagesauszug('2026-10-15', [
        [-10, 'Gebühr', 'Empfänger A', 'DE11100000000000000001'],
        [-10, 'Gebühr', 'Empfänger B', 'DE22100000000000000002'],
    ]),
    tagesauszug('2026-11-03', [[250, 'Rechnung 4711', 'Kunde Nord', 'DE33100000000000000003']]),
];
$n = importFintsStatements($db, $k8, $ueberlappend, '2026-10-10', '2026-11-05');
pruefe('Überlappender Zeitraum: nur der neue Tag kommt dazu (1)', $n === 1, $n);
pruefe('Bestand: 3 Buchungen, zusammen 230', bestand($db, $k8) === [3, 230.0], bestand($db, $k8));

// Mehrere echte Zahlungen mit völlig identischen sichtbaren Merkmalen
$k8b = konto($db, 'Identische Zahlungen', null, null, 'DE00100000000000000009');
$drei = [tagesauszug('2026-10-20', [
    [-4.9, 'Kontoführung', '', ''],
    [-4.9, 'Kontoführung', '', ''],
    [-4.9, 'Kontoführung', '', ''],
])];
$n = importFintsStatements($db, $k8b, $drei, '2026-10-20', '2026-10-20');
pruefe('Drei identische Buchungen: alle drei angelegt', $n === 3 && bestand($db, $k8b) === [3, -14.7], [$n, bestand($db, $k8b)]);
$n = importFintsStatements($db, $k8b, $drei, '2026-10-20', '2026-10-20');
pruefe('Erneuter Abruf: keine vierte', $n === 0 && bestand($db, $k8b)[0] === 3, [$n, bestand($db, $k8b)]);

// Am selben Tag kommt später eine gleich aussehende Zahlung an einen anderen Empfänger dazu:
// angelegt werden muss genau die neue (C) — nicht eine zweite an A oder B.
$spaeter = [tagesauszug('2026-10-15', [
    [-10, 'Gebühr', 'Empfänger C', 'DE44100000000000000004'],
    [-10, 'Gebühr', 'Empfänger A', 'DE11100000000000000001'],
    [-10, 'Gebühr', 'Empfänger B', 'DE22100000000000000002'],
])];
$n = importFintsStatements($db, $k8, $spaeter, '2026-10-15', '2026-10-15');
$namen = array_column($db->getAll("SELECT remote_name FROM bank_transactions WHERE local_bank_account_id = :k AND transdate = '2026-10-15' ORDER BY remote_name", ['k' => $k8]), 'remote_name');
pruefe('Nachgebuchte Zahlung an C: genau C kommt dazu', $n === 1 && $namen === ['Empfänger A', 'Empfänger B', 'Empfänger C'], [$n, $namen]);

// Zweite echte Zahlung an denselben Empfänger A am selben Tag
$zweiteAnA = [tagesauszug('2026-10-15', [
    [-10, 'Gebühr', 'Empfänger A', 'DE11100000000000000001'],
    [-10, 'Gebühr', 'Empfänger A', 'DE11100000000000000001'],
    [-10, 'Gebühr', 'Empfänger B', 'DE22100000000000000002'],
    [-10, 'Gebühr', 'Empfänger C', 'DE44100000000000000004'],
])];
$n = importFintsStatements($db, $k8, $zweiteAnA, '2026-10-15', '2026-10-15');
$anA = $db->getOne("SELECT COUNT(*)::int AS n FROM bank_transactions WHERE local_bank_account_id = :k AND remote_name = 'Empfänger A'", ['k' => $k8]);
pruefe('Zweite Zahlung an A: eine neue, A steht zweimal', $n === 1 && intval($anA['n']) === 2, [$n, $anA]);

// Altbestand mit anders geschriebenem Gegenkonto darf beim nächsten Abruf nicht doppelt entstehen
$k8c = konto($db, 'Altbestand', null, null, 'DE00100000000000000010');
umsatz($db, $k8c, '2026-10-22', 99, 'Miete Oktober', 'MUELLER, HANS', '0123456789');
$n = importFintsStatements($db, $k8c, [tagesauszug('2026-10-22', [[99, 'Miete Oktober', 'Hans Müller', 'DE55100000000123456789']])], '2026-10-22', '2026-10-22');
pruefe('Altbestand mit abweichendem Gegenkonto: keine Dublette', $n === 0 && bestand($db, $k8c)[0] === 1, [$n, bestand($db, $k8c)]);

// Schreibweise des Gegenkontos (Leerzeichen, Groß/Klein) macht keinen neuen Umsatz
$k8d = konto($db, 'Schreibweise', null, null, 'DE00100000000000000011');
importFintsStatements($db, $k8d, [tagesauszug('2026-10-23', [[12, 'Erstattung', 'Kunde  Süd', 'DE66 1000 0000 0000 0000 06']])], null, null);
$n = importFintsStatements($db, $k8d, [tagesauszug('2026-10-23', [[12, 'Erstattung', 'kunde süd', 'de66100000000000000006']])], null, null);
pruefe('Gleiche Zahlung, andere Schreibweise des Gegenkontos: keine Dublette', $n === 0, $n);

// Unterschiedliche End-to-End-ID = unterschiedliche Zahlungen; vorgemerkte Umsätze bleiben draußen
$k8e = konto($db, 'E2E', null, null, 'DE00100000000000000012');
$n = importFintsStatements($db, $k8e, [tagesauszug('2026-10-24', [
    [30, 'Abschlag', 'Kunde', 'DE77100000000000000007', 'E2E-1'],
    [30, 'Abschlag', 'Kunde', 'DE77100000000000000007', 'E2E-2'],
    [30, 'Abschlag', 'Kunde', 'DE77100000000000000007', 'E2E-3', 'gebucht' => false],
])], null, null);
pruefe('Zwei End-to-End-IDs: zwei Umsätze, der vorgemerkte nicht', $n === 2, $n);
$n = importFintsStatements($db, $k8e, [], '2026-10-25', '2026-10-25');
pruefe('Leerer Abruf: 0 Umsätze, Protokoll trotzdem geschrieben', $n === 0 && (protokoll($db, $k8e)['from_date'] ?? '') === '2026-10-25', protokoll($db, $k8e));

// ═════════════════════════════════════════════════════════════════════════════
echo "\n#6 FinTS: Abrufzeitraum übersteht jede TAN-Freigabe\n";
// ═════════════════════════════════════════════════════════════════════════════

$oktober = [tagesauszug('2026-10-12', [[120, 'Rechnung 1', 'Kunde Ost', 'DE88100000000000000008']])];
$wunsch = ['pin' => '12345', 'from_date' => '2026-10-01', 'to_date' => '2026-10-31'];

/** Prüft Anfrage an die Bank und Importprotokoll auf den Zeitraum 01.10.–31.10.2026 */
function pruefeOktober($db, int $konto, string $fall, int $anfragen = 1, string $segment = 'HKKAZ'): void {
    $a = BankAttrappe::$anfragen;
    pruefe("$fall: genau $anfragen Umsatzanfrage(n) an die Bank", count($a) === $anfragen, $a);
    $ok = $a && !array_filter($a, fn($x) => $x['von'] !== '20261001' || $x['bis'] !== '20261031' || $x['segment'] !== $segment || $x['iban'] !== BankAttrappe::IBAN);
    pruefe("$fall: Anfrage $segment für 01.10.–31.10.2026 und das gewählte Konto", $ok, $a);
    $p = protokoll($db, $konto);
    pruefe("$fall: Importprotokoll 01.10.–31.10.2026", ($p['from_date'] ?? null) === '2026-10-01' && ($p['to_date'] ?? null) === '2026-10-31', $p);
}

// a) ohne TAN
$k6a = konto($db, 'TAN keine');
fintsZugang($db, $k6a, '2026-09-01');
BankAttrappe::neu(['umsaetze' => $oktober]);
$r = api('fintsSyncTransactions', $wunsch + ['bank_account_id' => $k6a]);
pruefe('Ohne TAN: synchronisiert, 1 Umsatz', ($r['success'] ?? false) && ($r['payload']['imported_count'] ?? null) === 1, $r);
pruefe('Ohne TAN: Antwort nennt den Zeitraum', ($r['payload']['from_date'] ?? '') === '2026-10-01' && ($r['payload']['to_date'] ?? '') === '2026-10-31', $r);
pruefeOktober($db, $k6a, 'Ohne TAN');

// b) TAN bei der Anmeldung
$k6b = konto($db, 'TAN Login');
fintsZugang($db, $k6b, '2026-09-01');
BankAttrappe::neu(['login_tan' => true, 'umsaetze' => $oktober]);
$r = api('fintsSyncTransactions', $wunsch + ['bank_account_id' => $k6b]);
pruefe('Login-TAN: TAN wird verlangt, noch keine Anfrage', ($r['text'] ?? '') === 'TAN_REQUIRED' && BankAttrappe::$anfragen === [], $r);
$r = api('fintsSubmitTan', ['pin' => '12345', 'tan' => '111111', 'bank_account_id' => $k6b]);
pruefe('Login-TAN: nach Freigabe synchronisiert, 1 Umsatz', ($r['success'] ?? false) && ($r['payload']['imported_count'] ?? null) === 1, $r);
pruefe('Login-TAN: Antwort nennt den Zeitraum', ($r['payload']['from_date'] ?? '') === '2026-10-01' && ($r['payload']['to_date'] ?? '') === '2026-10-31', $r);
pruefeOktober($db, $k6b, 'Login-TAN');
pruefe('Login-TAN: Zwischenstand aus der Session entfernt', empty($_SESSION['fints_action']) && empty($_SESSION['fints_from_date']), array_keys($_SESSION ?? []));

// c) TAN nur für den Umsatzabruf
$k6c = konto($db, 'TAN Abruf');
fintsZugang($db, $k6c, '2026-09-01');
BankAttrappe::neu(['abruf_tan' => true, 'umsaetze' => $oktober]);
$r = api('fintsSyncTransactions', $wunsch + ['bank_account_id' => $k6c]);
pruefe('Abruf-TAN: TAN wird verlangt', ($r['text'] ?? '') === 'TAN_REQUIRED', $r);
$r = api('fintsSubmitTan', ['pin' => '12345', 'tan' => '222222', 'bank_account_id' => $k6c]);
pruefe('Abruf-TAN: nach Freigabe synchronisiert, 1 Umsatz', ($r['success'] ?? false) && ($r['payload']['imported_count'] ?? null) === 1, $r);
pruefeOktober($db, $k6c, 'Abruf-TAN');

// d) beide TAN-Abfragen nacheinander
$k6d = konto($db, 'TAN beide');
fintsZugang($db, $k6d, '2026-09-01');
BankAttrappe::neu(['login_tan' => true, 'abruf_tan' => true, 'umsaetze' => $oktober]);
$r = api('fintsSyncTransactions', $wunsch + ['bank_account_id' => $k6d]);
pruefe('Zwei TANs: erste Abfrage (Anmeldung)', ($r['text'] ?? '') === 'TAN_REQUIRED', $r);
$r = api('fintsSubmitTan', ['pin' => '12345', 'tan' => '333333', 'bank_account_id' => $k6d]);
pruefe('Zwei TANs: zweite Abfrage (Abruf)', ($r['text'] ?? '') === 'TAN_REQUIRED' && count(BankAttrappe::$anfragen) === 1, $r);
$r = api('fintsSubmitTan', ['pin' => '12345', 'tan' => '444444', 'bank_account_id' => $k6d]);
pruefe('Zwei TANs: danach synchronisiert, 1 Umsatz', ($r['success'] ?? false) && ($r['payload']['imported_count'] ?? null) === 1, $r);
pruefeOktober($db, $k6d, 'Zwei TANs');
$r = api('fintsSubmitTan', ['pin' => '12345', 'tan' => '555555', 'bank_account_id' => $k6d]);
pruefe('Zwei TANs: keine dritte Runde möglich', ($r['text'] ?? '') === 'NO_PENDING_ACTION', $r);

// e) ohne Angabe gilt das Ab-Datum der Konfiguration bis heute — auch über die Login-TAN
$k6e = konto($db, 'Standardzeitraum');
fintsZugang($db, $k6e, '2026-09-01');
BankAttrappe::neu(['login_tan' => true, 'umsaetze' => $oktober]);
api('fintsSyncTransactions', ['pin' => '12345', 'bank_account_id' => $k6e, 'from_date' => null, 'to_date' => null]);
$r = api('fintsSubmitTan', ['pin' => '12345', 'tan' => '1', 'bank_account_id' => $k6e]);
$a = BankAttrappe::$anfragen[0] ?? [];
pruefe('Ohne Zeitraum: 01.09.2026 bis heute', ($a['von'] ?? '') === '20260901' && ($a['bis'] ?? '') === date('Ymd') && (protokoll($db, $k6e)['from_date'] ?? '') === '2026-09-01', [$a, protokoll($db, $k6e), $r]);

// f) ungültige Zeiträume werden abgewiesen, bevor die Bank angesprochen wird
BankAttrappe::neu(['umsaetze' => $oktober]);
$r = api('fintsSyncTransactions', ['pin' => '12345', 'bank_account_id' => $k6e, 'from_date' => '2026-10-31', 'to_date' => '2026-10-01']);
pruefe('Von nach Bis: abgewiesen', ($r['text'] ?? '') === 'VALIDATION_ERROR' && BankAttrappe::$anfragen === [], $r);
$r = api('fintsSyncTransactions', ['pin' => '12345', 'bank_account_id' => $k6e, 'from_date' => '31.10.2026']);
pruefe('Falsches Datumsformat: abgewiesen', ($r['text'] ?? '') === 'VALIDATION_ERROR' && BankAttrappe::$anfragen === [], $r);

// ═════════════════════════════════════════════════════════════════════════════
echo "\n#7 FinTS: CAMT-Umsätze über HKCAZ\n";
// ═════════════════════════════════════════════════════════════════════════════

$eigen = BankAttrappe::IBAN;
$camt = [camtDokument([
    $eigen => [
        camtNtry('2026-10-05', '150.00', 'CRDT', 'Rechnung 2026-0815', 'Kunde West', 'DE10100000000000000010', ['e2e' => 'E2E-WEST']),
        camtNtry('2026-10-07', '10.00', 'DBIT', 'Gebühr', 'Empfänger A', 'DE11100000000000000001'),
        camtNtry('2026-10-07', '10.00', 'DBIT', 'Gebühr', 'Empfänger B', 'DE22100000000000000002'),
        camtNtry('2026-10-09', '99.00', 'CRDT', 'Vorgemerkt', 'Kunde Vormerkung', 'DE12100000000000000012', ['status' => 'PDNG']),
        camtNtry('2026-10-10', '33.00', 'DBIT', '', '', '', ['buchungstext' => 'Sammelüberweisung', 'details' =>
            '<NtryDtls><Btch><NbOfTxs>2</NbOfTxs></Btch><TxDtls><RmtInf><Ustrd>Teil 1</Ustrd></RmtInf></TxDtls><TxDtls><RmtInf><Ustrd>Teil 2</Ustrd></RmtInf></TxDtls></NtryDtls>']),
        camtNtry('2026-10-11', '5.00', 'CRDT', 'Fremdwährung', 'Kunde USD', 'DE13100000000000000013', ['ccy' => 'USD']),
    ],
    // Ein anderes Konto desselben Zugangs im selben Dokument
    'DE91100000000123456789' => [
        camtNtry('2026-10-06', '777.00', 'CRDT', 'Fremdes Konto', 'Niemand', 'DE14100000000000000014'),
    ],
])];

$zeilen = camtBookedRows($camt, $eigen, '202051');
pruefe('CAMT: 4 gebuchte Euro-Umsätze des gewählten Kontos', count($zeilen) === 4, $zeilen);
pruefe('CAMT: Gutschrift mit Zahler, IBAN, Zweck, End-to-End-ID',
    ($zeilen[0] ?? []) == ['transdate' => '2026-10-05', 'valutadate' => '2026-10-05', 'amount' => '150.00', 'remote_name' => 'Kunde West',
        'remote_bank_code' => '', 'remote_account_number' => 'DE10100000000000000010', 'purpose' => 'Rechnung 2026-0815',
        'transaction_code' => '166', 'end_to_end_id' => 'E2E-WEST'], $zeilen[0] ?? null);
pruefe('CAMT: Belastung negativ, Empfänger als Gegenseite, NOTPROVIDED leer',
    ($zeilen[1]['amount'] ?? '') === '-10.00' && ($zeilen[1]['remote_name'] ?? '') === 'Empfänger A' && ($zeilen[1]['end_to_end_id'] ?? 'x') === '', $zeilen[1] ?? null);
pruefe('CAMT: Sammelbuchung bleibt ein Umsatz mit dem gebuchten Betrag',
    ($zeilen[3]['amount'] ?? '') === '-33.00' && ($zeilen[3]['purpose'] ?? '') === 'Sammelüberweisung (2 Posten)' && ($zeilen[3]['remote_name'] ?? 'x') === '', $zeilen[3] ?? null);
$v8 = camtBookedRows([camtDokument([$eigen => [camtNtry('2026-10-05', '1.50', 'CRDT', 'Neu', 'Kunde Acht', 'DE10100000000000000010', ['version' => 8])]], '08')], $eigen);
pruefe('CAMT Version .08 (Sts/Cd, Pty/Nm) wird gelesen', count($v8) === 1 && $v8[0]['remote_name'] === 'Kunde Acht', $v8);
// camt.053 (Stmt) und camt.054 (Ntfctn) haben denselben Aufbau unter einem anderen Rahmen; BIC als BICFI
$ntry53 = camtNtry('2026-10-05', '20.00', 'CRDT', 'Auszug', 'Kunde Auszug', 'DE10100000000000000010', ['details' =>
    '<NtryDtls><TxDtls><RltdPties><Dbtr><Nm>Kunde Auszug</Nm></Dbtr><DbtrAcct><Id><IBAN>DE10100000000000000010</IBAN></Id></DbtrAcct></RltdPties>'
    . '<RltdAgts><DbtrAgt><FinInstnId><BICFI>MARKDEF1100</BICFI></FinInstnId></DbtrAgt></RltdAgts><RmtInf><Ustrd>Auszug</Ustrd><Ustrd>Zeile 2</Ustrd></RmtInf></TxDtls></NtryDtls>']);
$c53 = '<Document xmlns="urn:iso:std:iso:20022:tech:xsd:camt.053.001.08"><BkToCstmrStmt><Stmt><Id>S1</Id><Acct><Id><IBAN>' . $eigen . '</IBAN></Id></Acct>' . $ntry53 . '</Stmt></BkToCstmrStmt></Document>';
$c54 = '<Document xmlns="urn:iso:std:iso:20022:tech:xsd:camt.054.001.02"><BkToCstmrDbtCdtNtfctn><Ntfctn><Id>N1</Id><Acct><Id><IBAN>' . $eigen . '</IBAN></Id></Acct>' . $ntry53 . '</Ntfctn></BkToCstmrDbtCdtNtfctn></Document>';
$z53 = camtBookedRows([$c53, '', $c54], $eigen);
pruefe('camt.053 und camt.054 werden gelesen, BIC aus BICFI, mehrzeiliger Zweck',
    count($z53) === 2 && $z53[0]['remote_bank_code'] === 'MARKDEF1100' && $z53[0]['purpose'] === 'Auszug Zeile 2' && $z53[1]['amount'] === '20.00', $z53);
pruefe('CAMT: Bericht eines anderen Kontos ergibt nichts', camtBookedRows([$c53], 'DE91100000000123456789') === []);

$kaputt = null;
try { camtBookedRows(['<Document><kaputt'], $eigen); } catch (\RuntimeException $e) { $kaputt = $e->getMessage(); }
pruefe('CAMT: unlesbares Dokument wird gemeldet statt still übergangen', $kaputt !== null, $kaputt);

// a) Bank bietet kein HKKAZ, nur HKCAZ — ohne TAN
$k7a = konto($db, 'CAMT ohne TAN');
fintsZugang($db, $k7a, '2026-09-01');
BankAttrappe::neu(['nur_camt' => true, 'camt' => $camt]);
$r = api('fintsSyncTransactions', $wunsch + ['bank_account_id' => $k7a]);
pruefe('CAMT ohne TAN: synchronisiert, 4 Umsätze', ($r['success'] ?? false) && ($r['payload']['imported_count'] ?? null) === 4, $r);
pruefeOktober($db, $k7a, 'CAMT ohne TAN', 1, 'HKCAZ');
pruefe('CAMT ohne TAN: Bestand 150 − 10 − 10 − 33 = 97', bestand($db, $k7a) === [4, 97.0], bestand($db, $k7a));
$fremd = $db->getOne("SELECT COUNT(*)::int AS n FROM bank_transactions WHERE purpose IN ('Fremdes Konto', 'Vorgemerkt', 'Fremdwährung')");
pruefe('CAMT: nichts vom fremden Konto, nichts Vorgemerktes', intval($fremd['n']) === 0, $fremd);
BankAttrappe::neu(['nur_camt' => true, 'camt' => $camt]);
$r = api('fintsSyncTransactions', $wunsch + ['bank_account_id' => $k7a]);
pruefe('CAMT erneut abgerufen: 0 neue, Bestand unverändert', ($r['payload']['imported_count'] ?? null) === 0 && bestand($db, $k7a) === [4, 97.0], [$r, bestand($db, $k7a)]);

// b) dasselbe mit TAN bei der Anmeldung
$k7b = konto($db, 'CAMT Login-TAN');
fintsZugang($db, $k7b, '2026-09-01');
BankAttrappe::neu(['nur_camt' => true, 'login_tan' => true, 'camt' => $camt]);
$r = api('fintsSyncTransactions', $wunsch + ['bank_account_id' => $k7b]);
pruefe('CAMT Login-TAN: TAN wird verlangt', ($r['text'] ?? '') === 'TAN_REQUIRED', $r);
$r = api('fintsSubmitTan', ['pin' => '12345', 'tan' => '666666', 'bank_account_id' => $k7b]);
pruefe('CAMT Login-TAN: nach Freigabe 4 Umsätze', ($r['success'] ?? false) && ($r['payload']['imported_count'] ?? null) === 4, $r);
pruefeOktober($db, $k7b, 'CAMT Login-TAN', 1, 'HKCAZ');

// c) TAN bei Anmeldung und beim CAMT-Abruf
$k7c = konto($db, 'CAMT zwei TANs');
fintsZugang($db, $k7c, '2026-09-01');
BankAttrappe::neu(['nur_camt' => true, 'login_tan' => true, 'abruf_tan' => true, 'camt' => $camt]);
api('fintsSyncTransactions', $wunsch + ['bank_account_id' => $k7c]);
$r = api('fintsSubmitTan', ['pin' => '12345', 'tan' => '1', 'bank_account_id' => $k7c]);
pruefe('CAMT zwei TANs: zweite Abfrage', ($r['text'] ?? '') === 'TAN_REQUIRED', $r);
$r = api('fintsSubmitTan', ['pin' => '12345', 'tan' => '2', 'bank_account_id' => $k7c]);
pruefe('CAMT zwei TANs: danach 4 Umsätze', ($r['success'] ?? false) && ($r['payload']['imported_count'] ?? null) === 4, $r);
pruefeOktober($db, $k7c, 'CAMT zwei TANs', 1, 'HKCAZ');

// d) Bank bietet beides: es bleibt bei MT940
$k7d = konto($db, 'Beides angeboten');
fintsZugang($db, $k7d, '2026-09-01');
BankAttrappe::neu(['umsaetze' => $oktober, 'camt' => $camt]);
$r = api('fintsSyncTransactions', $wunsch + ['bank_account_id' => $k7d]);
pruefe('Bank bietet HKKAZ und HKCAZ: Abruf bleibt bei HKKAZ', (BankAttrappe::$anfragen[0]['segment'] ?? '') === 'HKKAZ' && ($r['payload']['imported_count'] ?? null) === 1, [$r, BankAttrappe::$anfragen]);

// e) Bank bietet beides, das Konto darf laut UPD aber nur HKCAZ
$k7e = konto($db, 'Konto nur CAMT');
fintsZugang($db, $k7e, '2026-09-01');
BankAttrappe::neu(['konto_nur_camt' => true, 'umsaetze' => $oktober, 'camt' => $camt]);
$r = api('fintsSyncTransactions', $wunsch + ['bank_account_id' => $k7e]);
pruefe('Konto darf nur HKCAZ: Abruf über HKCAZ', (BankAttrappe::$anfragen[0]['segment'] ?? '') === 'HKCAZ' && ($r['payload']['imported_count'] ?? null) === 4, [$r, BankAttrappe::$anfragen]);

// f) Bank bietet nur CAMT, das Konto darf HKCAZ aber nicht: klare Fehlermeldung, nichts importiert
$k7f = konto($db, 'CAMT nicht erlaubt');
fintsZugang($db, $k7f, '2026-09-01');
BankAttrappe::neu(['nur_camt' => true, 'hkcaz_erlaubt' => false, 'camt' => $camt]);
$r = api('fintsSyncTransactions', $wunsch + ['bank_account_id' => $k7f]);
pruefe('Konto ohne HKCAZ-Freigabe: FinTS-Fehler, kein Import', ($r['success'] ?? true) === false && ($r['text'] ?? '') === 'FINTS_ERROR' && bestand($db, $k7f)[0] === 0, $r);

// ── Aufräumen ────────────────────────────────────────────────────────────────

$db = null;
$pdo = null;
echo "\n$anzahl Prüfungen, $fehler Fehler\n";
if ($fehler === 0) {
    // Bei Fehlern bleibt die Datenbank zum Nachsehen stehen
    $admin->exec('DROP DATABASE IF EXISTS "' . BANKING_TEST_DB . '" WITH (FORCE)');
}
exit($fehler === 0 ? 0 : 1);
