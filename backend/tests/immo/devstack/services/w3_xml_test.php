<?php
// backend/tests/immo/devstack/services/w3_xml_test.php
//
// Bösartiges XML im E-Rechnungs-Eingang (w3): XXE (Datei, Netz), Milliarden-Lacher, tiefe Verschachtelung, riesige Dateien,
// UTF-16, Entität in UBL und CII. Geprüft wird ImmoEinvoice::isCandidate/read (wie afterUpload sie benutzt) mit Zeit- und Speichergrenze.
// Aufruf: php -d memory_limit=256M w3_xml_test.php
if (php_sapi_name() !== 'cli') die("nur Kommandozeile\n");
$root = realpath(__DIR__.'/../../../../..');
ob_start();
require_once $root.'/backend/api/inc.php';
ob_end_clean();
require_once $root.'/backend/api/immo/immo.php';
require_once $root.'/backend/api/immo/einvoice.php';
$tmp = '/tmp/claude-1000/s/401206789902/scratchpad/immo/work/w3/xml';
@mkdir($tmp, 0700, true);
file_put_contents("$tmp/geheim.txt", "GEHEIMNIS-W3-XML");
$fails = [];
$check = function (string $name, bool $ok, string $info = '') use (&$fails) { echo ($ok ? '  ok: ' : '  FEHLER: ').$name.($info !== '' ? " ($info)" : '')."\n"; if (!$ok) $fails[] = $name; };

$cii = function (string $doctype, string $name = '&x;') {
    return '<?xml version="1.0" encoding="UTF-8"?>'.$doctype.'<rsm:CrossIndustryInvoice xmlns:rsm="urn:un:unece:uncefact:data:standard:CrossIndustryInvoice:100" xmlns:ram="urn:un:unece:uncefact:data:standard:ReusableAggregateBusinessInformationEntity:100" xmlns:udt="urn:un:unece:uncefact:data:standard:UnqualifiedDataType:100">'
    .'<rsm:ExchangedDocumentContext><ram:GuidelineSpecifiedDocumentContextParameter><ram:ID>urn:cen.eu:en16931:2017#compliant#urn:xoev-de:kosit:standard:xrechnung_2.3</ram:ID></ram:GuidelineSpecifiedDocumentContextParameter></rsm:ExchangedDocumentContext>'
    .'<rsm:ExchangedDocument><ram:ID>'.$name.'</ram:ID><ram:TypeCode>380</ram:TypeCode><ram:IssueDateTime><udt:DateTimeString format="102">20261201</udt:DateTimeString></ram:IssueDateTime></rsm:ExchangedDocument>'
    .'<rsm:SupplyChainTradeTransaction><ram:ApplicableHeaderTradeAgreement><ram:SellerTradeParty><ram:Name>'.$name.'</ram:Name></ram:SellerTradeParty></ram:ApplicableHeaderTradeAgreement></rsm:SupplyChainTradeTransaction></rsm:CrossIndustryInvoice>';
};
$ubl = fn(string $doctype, string $v = '&x;') => '<?xml version="1.0" encoding="UTF-8"?>'.$doctype.'<Invoice xmlns="urn:oasis:names:specification:ubl:schema:xsd:Invoice-2" xmlns:cbc="urn:oasis:names:specification:ubl:schema:xsd:CommonBasicComponents-2" xmlns:cac="urn:oasis:names:specification:ubl:schema:xsd:CommonAggregateComponents-2"><cbc:ID>'.$v.'</cbc:ID><cbc:IssueDate>2026-12-01</cbc:IssueDate><cac:AccountingSupplierParty><cac:Party><cac:PartyName><cbc:Name>'.$v.'</cbc:Name></cac:PartyName></cac:Party></cac:AccountingSupplierParty></Invoice>';

$lol = '<!DOCTYPE lolz [<!ENTITY lol "lol">';
$prev = 'lol';
for ($i = 1; $i <= 9; $i++) { $lol .= '<!ENTITY lol'.$i.' "'.str_repeat('&'.$prev.';', 10).'">'; $prev = 'lol'.$i; }
$lol .= ']>';
$cases = [
    'XXE Datei (CII)'            => [$cii('<!DOCTYPE r [<!ENTITY x SYSTEM "file://'.$tmp.'/geheim.txt">]>'), 'xml'],
    'XXE Datei (UBL)'            => [$ubl('<!DOCTYPE r [<!ENTITY x SYSTEM "file://'.$tmp.'/geheim.txt">]>'), 'xml'],
    'XXE /etc/passwd (UBL)'      => [$ubl('<!DOCTYPE r [<!ENTITY x SYSTEM "file:///etc/passwd">]>'), 'xml'],
    'XXE Netz (CII)'             => [$cii('<!DOCTYPE r [<!ENTITY x SYSTEM "http://127.0.0.1:18795/xxe">]>'), 'xml'],
    'XXE Parameterentität (UBL)' => [$ubl('<!DOCTYPE r [<!ENTITY % p SYSTEM "http://127.0.0.1:18795/dtd"> %p;]>', 'x'), 'xml'],
    'Milliarden-Lacher (CII)'    => [$cii($lol, '&lol9;'), 'xml'],
    'Milliarden-Lacher (UBL)'    => [$ubl($lol, '&lol9;'), 'xml'],
    'quadratische Entität (UBL)' => [$ubl('<!DOCTYPE r [<!ENTITY a "'.str_repeat('a', 50000).'">]>', str_repeat('&a;', 50000)), 'xml'],
    'tiefe Verschachtelung'      => [$ubl('', str_repeat('<a>', 200000).str_repeat('</a>', 200000)), 'xml'],
    'viele Attribute'            => [$ubl('', '<a '.implode(' ', array_map(fn($n) => "a$n=\"1\"", range(1, 60000))).'/>'), 'xml'],
    'UTF-16 mit Entität'         => [mb_convert_encoding($ubl('<!DOCTYPE r [<!ENTITY x SYSTEM "file://'.$tmp.'/geheim.txt">]>'), 'UTF-16LE', 'UTF-8'), 'xml'],
    'große Datei 24 MB Text'     => [$ubl('', str_repeat('Zeile ', 4000000)), 'xml'],
    'große Datei 24 MB Elemente' => [$ubl('', str_repeat('<b>1</b>', 3000000)), 'xml'],
    'kein XML mit CII-Wort'      => ['CrossIndustryInvoice '.str_repeat("\x00\xff", 100000), 'xml'],
];
// ein Fang-Server für Netzaufrufe
$hits = "$tmp/net_hits.txt"; @unlink($hits);
$srv = proc_open([PHP_BINARY, '-r', '$s=stream_socket_server("tcp://127.0.0.1:18795"); while(true){$c=@stream_socket_accept($s,3600); if($c){file_put_contents("'.$hits.'","hit\n",FILE_APPEND); fclose($c);}}'], [0 => ['file', '/dev/null', 'r'], 1 => ['file', '/dev/null', 'w'], 2 => ['file', '/dev/null', 'w']], $pp);
usleep(300000);
foreach ($cases as $name => [$xml, $mime]) {
    $t0 = microtime(true); $m0 = memory_get_peak_usage();
    $res = null; $err = '';
    try {
        $res = ImmoEinvoice::isCandidate($mime === 'xml' ? 'application/xml' : $mime, $xml) ? ImmoEinvoice::read($xml, 'application/xml') : null;
    } catch (ImmoApiFailure $e) { $err = $e->code.' '.json_encode($e->params); } catch (\Throwable $e) { $err = get_class($e); }
    $dt = round(microtime(true) - $t0, 2); $mem = round((memory_get_peak_usage() - $m0) / 1048576);
    $dump = json_encode($res, JSON_UNESCAPED_UNICODE);
    $leak = $dump !== false && (str_contains($dump, 'GEHEIMNIS-W3') || preg_match('/root:.*:0:0/', $dump));
    $check("$name: kein Inhalt fremder Dateien, Zeit {$dt}s, Speicher {$mem} MB".($err ? ", $err" : '').($res === null ? ', abgelehnt' : ', gelesen'), !$leak && $dt < 12);
}
$check('kein Netzaufruf durch Entitäten', !is_file($hits), is_file($hits) ? 'Aufruf angekommen' : '');
@proc_terminate($srv);
echo $fails ? "FEHLER: ".implode('; ', $fails)."\n" : "OK\n";
exit($fails ? 1 : 0);
