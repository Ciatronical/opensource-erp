<?php
// w3: ZUGFeRD-PDF mit eingebettetem XML: Positivkontrolle, XXE/Lacher im Anhang, Inflate-Bombe (Aufruf: php -d memory_limit=256M w3_pdf_test.php [fall])
if (php_sapi_name() !== 'cli') die("nur Kommandozeile\n");
$root = realpath(__DIR__.'/../../../../..');
ob_start(); require_once $root.'/backend/api/inc.php'; ob_end_clean();
require_once $root.'/backend/api/immo/immo.php';
require_once $root.'/backend/api/immo/einvoice.php';
$tmp = '/tmp/claude-1000/s/401206789902/scratchpad/immo/work/w3/xml'; @mkdir($tmp, 0700, true);
function pdfWith(string $xmlOrRaw, bool $raw = false): string {
    $data = $raw ? $xmlOrRaw : gzcompress($xmlOrRaw, 9);
    $objs = [];
    $objs[1] = "<< /Type /Catalog /Pages 2 0 R /Names << /EmbeddedFiles << /Names [(factur-x.xml) 5 0 R] >> >> /AF [5 0 R] >>";
    $objs[2] = "<< /Type /Pages /Kids [3 0 R] /Count 1 >>";
    $objs[3] = "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 200 200] >>";
    $objs[5] = "<< /Type /Filespec /F (factur-x.xml) /UF (factur-x.xml) /AFRelationship /Alternative /EF << /F 6 0 R /UF 6 0 R >> >>";
    $out = "%PDF-1.7\n"; $off = [];
    foreach ($objs as $n => $b) { $off[$n] = strlen($out); $out .= "$n 0 obj\n$b\nendobj\n"; }
    $off[6] = strlen($out);
    $out .= "6 0 obj\n<< /Type /EmbeddedFile /Subtype /text#2Fxml /Filter /FlateDecode /Length ".strlen($data)." >>\nstream\n".$data."\nendstream\nendobj\n";
    $x = strlen($out); $out .= "xref\n0 7\n0000000000 65535 f \n";
    for ($i = 1; $i <= 6; $i++) $out .= isset($off[$i]) ? sprintf("%010d 00000 n \n", $off[$i]) : "0000000000 65535 f \n";
    return $out."trailer\n<< /Size 7 /Root 1 0 R >>\nstartxref\n$x\n%%EOF\n";
}
$cii = fn(string $dt, string $v) => '<?xml version="1.0" encoding="UTF-8"?>'.$dt.'<rsm:CrossIndustryInvoice xmlns:rsm="urn:un:unece:uncefact:data:standard:CrossIndustryInvoice:100" xmlns:ram="urn:un:unece:uncefact:data:standard:ReusableAggregateBusinessInformationEntity:100" xmlns:udt="urn:un:unece:uncefact:data:standard:UnqualifiedDataType:100"><rsm:ExchangedDocumentContext><ram:GuidelineSpecifiedDocumentContextParameter><ram:ID>urn:cen.eu:en16931:2017#compliant#urn:xoev-de:kosit:standard:xrechnung_2.3</ram:ID></ram:GuidelineSpecifiedDocumentContextParameter></rsm:ExchangedDocumentContext><rsm:ExchangedDocument><ram:ID>'.$v.'</ram:ID><ram:TypeCode>380</ram:TypeCode><ram:IssueDateTime><udt:DateTimeString format="102">20261201</udt:DateTimeString></ram:IssueDateTime></rsm:ExchangedDocument><rsm:SupplyChainTradeTransaction><ram:ApplicableHeaderTradeAgreement><ram:SellerTradeParty><ram:Name>'.$v.'</ram:Name></ram:SellerTradeParty></ram:ApplicableHeaderTradeAgreement></rsm:SupplyChainTradeTransaction></rsm:CrossIndustryInvoice>';
$lol = '<!DOCTYPE lolz [<!ENTITY lol "lol">'; $p = 'lol';
for ($i = 1; $i <= 9; $i++) { $lol .= '<!ENTITY lol'.$i.' "'.str_repeat('&'.$p.';', 10).'">'; $p = 'lol'.$i; } $lol .= ']>';
file_put_contents("$tmp/geheim.txt", "GEHEIMNIS-W3-XML");
$cases = [
    'ok'      => fn() => pdfWith($cii('', 'RE-2026-1')),
    'xxe'     => fn() => pdfWith($cii('<!DOCTYPE r [<!ENTITY x SYSTEM "file://'.$tmp.'/geheim.txt">]>', '&x;')),
    'lol'     => fn() => pdfWith($cii($lol, '&lol9;')),
    'bomb'    => function () { $d = deflate_init(ZLIB_ENCODING_DEFLATE, ["level" => 9]); $z = ""; $chunk = str_repeat("\0", 1048576); for ($i = 0; $i < 400; $i++) $z .= deflate_add($d, $chunk, ZLIB_NO_FLUSH); $z .= deflate_add($d, "", ZLIB_FINISH); return pdfWith($z, true); },
];
$case = $argv[1] ?? 'ok';
$pdf = $cases[$case](); echo "Fall $case: PDF ".strlen($pdf)." Bytes\n";
$t0 = microtime(true);
try { $r = ImmoEinvoice::isCandidate('application/pdf', $pdf) ? ImmoEinvoice::read($pdf, 'application/pdf') : null; } catch (ImmoApiFailure $e) { $r = null; echo 'abgelehnt: '.$e->code.' '.json_encode($e->params)."\n"; }
echo 'candidate='.(ImmoEinvoice::isCandidate('application/pdf', $pdf) ? 'ja' : 'nein').' Ergebnis='.($r === null ? 'null' : substr(json_encode($r['invoice'] ?? $r, JSON_UNESCAPED_UNICODE), 0, 150)).' Zeit '.round(microtime(true) - $t0, 2)."s Spitze ".round(memory_get_peak_usage() / 1048576)." MB\n";
echo str_contains((string)json_encode($r), 'GEHEIMNIS') ? "LECK\n" : "kein Leck\n";
