<?php
// backend/tests/immo/devstack/services/ai_einvoice_test.php
//
// Prüfung des E-Rechnungs-Eingangs (backend/api/immo/einvoice.php) gegen die Entwicklungs-Umgebung (devstack.sh start):
// synthetische Rechnungen ohne Personenbezug (CII/XRechnung, ZUGFeRD-PDF, UBL) werden hochgeladen; der Upload liest sie ohne KI und legt über
// die Datenbank einen Vorschlag an (Kostenbeleg, Arbeits- und Grundpreis). Dazu: PDF ohne E-Rechnung, kaputtes XML, erneutes Einlesen
// (Dublette), Aktion immoEinvoiceRead, kein Aufruf des KI-Anbieters. Eigene Daten tragen das Kürzel K1.
//
// Aufruf: php backend/tests/immo/devstack/services/ai_einvoice_test.php       Ausgabe: am Ende "OK" oder die Liste der Fehler (Exit 1)

require_once __DIR__.'/ai_lib.php';
require_once $K1['repo'].'/backend/vendor/autoload.php';

use horstoeko\zugferd\ZugferdDocumentBuilder;
use horstoeko\zugferd\ZugferdDocumentPdfBuilder;
use horstoeko\zugferd\ZugferdProfiles;

/** Synthetische CII-Rechnung (EN 16931) einer Versorgerrechnung mit Abrechnungszeitraum */
function k1_cii(string $no, string $from = '2025-01-01', string $to = '2025-12-31'): string {
    return k1_cii_builder($no, $from, $to)->getContent();
}

/** Wie k1_cii, liefert aber den Aufbauer (für die Einbettung in ein PDF) */
function k1_cii_builder(string $no, string $from = '2025-01-01', string $to = '2025-12-31'): ZugferdDocumentBuilder {
    $d = ZugferdDocumentBuilder::createNew(ZugferdProfiles::PROFILE_EN16931);
    $d->setDocumentInformation($no, '380', new DateTime('2026-01-15'), 'EUR');
    $d->setDocumentSeller('Musterwerke Energie GmbH', '12345');
    $d->setDocumentSellerAddress('Musterstrasse 1', '', '', '12345', 'Musterstadt', 'DE');
    $d->addDocumentSellerTaxRegistration('VA', 'DE123456789');
    $d->setDocumentBuyer('Mieter A Hausverwaltung', 'K-1');
    $d->setDocumentBuyerAddress('Musterstrasse 2', '', '', '12345', 'Musterstadt', 'DE');
    $d->setDocumentBillingPeriod(new DateTime($from), new DateTime($to), 'Abrechnung');
    $d->addNewPosition('1');
    $d->setDocumentPositionProductDetails('Arbeitspreis Strom');
    $d->setDocumentPositionNetPrice(0.25);
    $d->setDocumentPositionQuantity(4000, 'KWH');
    $d->addDocumentPositionTax('S', 'VAT', 19);
    $d->setDocumentPositionLineSummation(1000.0);
    $d->addNewPosition('2');
    $d->setDocumentPositionProductDetails('Grundpreis');
    $d->setDocumentPositionNetPrice(10);
    $d->setDocumentPositionQuantity(12, 'MON');
    $d->addDocumentPositionTax('S', 'VAT', 19);
    $d->setDocumentPositionLineSummation(120.0);
    $d->addDocumentTax('S', 'VAT', 1120.0, 212.80, 19);
    $d->setDocumentSummation(1332.80, 1332.80, 1120.0, 0, 0, 1120.0, 212.80);
    $d->addDocumentPaymentTerm('Zahlbar in 14 Tagen', new DateTime('2026-01-29'));
    return $d;
}

/** Synthetische UBL-Rechnung (Peppol BIS Billing 3.0), kleinster zulässiger Aufbau */
function k1_ubl(string $no): string {
    return '<?xml version="1.0" encoding="UTF-8"?>
<Invoice xmlns="urn:oasis:names:specification:ubl:schema:xsd:Invoice-2" xmlns:cac="urn:oasis:names:specification:ubl:schema:xsd:CommonAggregateComponents-2" xmlns:cbc="urn:oasis:names:specification:ubl:schema:xsd:CommonBasicComponents-2">
 <cbc:CustomizationID>urn:cen.eu:en16931:2017#compliant#urn:xeinkauf.de:kosit:xrechnung_3.0</cbc:CustomizationID>
 <cbc:ID>'.$no.'</cbc:ID>
 <cbc:IssueDate>2026-02-10</cbc:IssueDate>
 <cbc:DueDate>2026-02-24</cbc:DueDate>
 <cbc:InvoiceTypeCode>380</cbc:InvoiceTypeCode>
 <cbc:DocumentCurrencyCode>EUR</cbc:DocumentCurrencyCode>
 <cac:InvoicePeriod><cbc:StartDate>2025-01-01</cbc:StartDate><cbc:EndDate>2025-12-31</cbc:EndDate></cac:InvoicePeriod>
 <cac:AccountingSupplierParty><cac:Party><cac:PartyName><cbc:Name>Musterwasser AG</cbc:Name></cac:PartyName>
  <cac:PostalAddress><cbc:StreetName>Musterweg 3</cbc:StreetName><cbc:CityName>Musterstadt</cbc:CityName><cbc:PostalZone>12345</cbc:PostalZone><cac:Country><cbc:IdentificationCode>DE</cbc:IdentificationCode></cac:Country></cac:PostalAddress>
  <cac:PartyLegalEntity><cbc:RegistrationName>Musterwasser AG</cbc:RegistrationName></cac:PartyLegalEntity></cac:Party></cac:AccountingSupplierParty>
 <cac:AccountingCustomerParty><cac:Party><cac:PartyName><cbc:Name>Mieter A Hausverwaltung</cbc:Name></cac:PartyName>
  <cac:PartyLegalEntity><cbc:RegistrationName>Mieter A Hausverwaltung</cbc:RegistrationName></cac:PartyLegalEntity></cac:Party></cac:AccountingCustomerParty>
 <cac:TaxTotal><cbc:TaxAmount currencyID="EUR">20.37</cbc:TaxAmount>
  <cac:TaxSubtotal><cbc:TaxableAmount currencyID="EUR">290.97</cbc:TaxableAmount><cbc:TaxAmount currencyID="EUR">20.37</cbc:TaxAmount><cac:TaxCategory><cbc:ID>S</cbc:ID><cbc:Percent>7</cbc:Percent><cac:TaxScheme><cbc:ID>VAT</cbc:ID></cac:TaxScheme></cac:TaxCategory></cac:TaxSubtotal></cac:TaxTotal>
 <cac:LegalMonetaryTotal><cbc:LineExtensionAmount currencyID="EUR">290.97</cbc:LineExtensionAmount><cbc:TaxExclusiveAmount currencyID="EUR">290.97</cbc:TaxExclusiveAmount><cbc:TaxInclusiveAmount currencyID="EUR">311.34</cbc:TaxInclusiveAmount><cbc:PayableAmount currencyID="EUR">311.34</cbc:PayableAmount></cac:LegalMonetaryTotal>
 <cac:InvoiceLine><cbc:ID>1</cbc:ID><cbc:InvoicedQuantity unitCode="MTQ">120</cbc:InvoicedQuantity><cbc:LineExtensionAmount currencyID="EUR">240.00</cbc:LineExtensionAmount>
  <cac:Item><cbc:Name>Frischwasser Verbrauch</cbc:Name><cac:ClassifiedTaxCategory><cbc:ID>S</cbc:ID><cbc:Percent>7</cbc:Percent><cac:TaxScheme><cbc:ID>VAT</cbc:ID></cac:TaxScheme></cac:ClassifiedTaxCategory></cac:Item>
  <cac:Price><cbc:PriceAmount currencyID="EUR">2.00</cbc:PriceAmount></cac:Price></cac:InvoiceLine>
 <cac:InvoiceLine><cbc:ID>2</cbc:ID><cbc:InvoicedQuantity unitCode="MON">12</cbc:InvoicedQuantity><cbc:LineExtensionAmount currencyID="EUR">50.97</cbc:LineExtensionAmount>
  <cac:Item><cbc:Name>Grundgebühr</cbc:Name><cac:ClassifiedTaxCategory><cbc:ID>S</cbc:ID><cbc:Percent>7</cbc:Percent><cac:TaxScheme><cbc:ID>VAT</cbc:ID></cac:TaxScheme></cac:ClassifiedTaxCategory></cac:Item>
  <cac:Price><cbc:PriceAmount currencyID="EUR">4.2475</cbc:PriceAmount></cac:Price></cac:InvoiceLine>
</Invoice>';
}

echo "Vorbereitung\n";
$owner = k1_owner();
$tag   = bin2hex(random_bytes(3));
$costBefore = (int)k1_sql("SELECT count(*) FROM ai_jobs_immo WHERE kind_code = 'e_invoice_parse'");
// Der KI-Anbieter darf bei der E-Rechnung nie gefragt werden: Schalter der Firmenkonfiguration aus, Umlenkung auf einen toten Port
$prev = k1_ai_enable($owner, 'http://127.0.0.1:1/never');
register_shutdown_function(function () use ($prev) { k1_ai_restore($prev); });
$up = fn(string $content, string $name, string $type = 'utility_invoice') => k1_upload($content, $name, ['document_type_code' => $type, 'owner_id' => $owner, 'title' => 'K1 '.$name]);
$fieldsOf = fn(int $ext) => k1_sql("SELECT string_agg(field_key||'='||COALESCE(value_text,''), ';' ORDER BY id) FROM ai_extraction_fields_immo WHERE extraction_id = $ext");

echo "\n1. CII / XRechnung als XML-Datei\n";
$r = $up(k1_cii('R-K1-'.$tag.'-A'), 'cii.xml');
$e = $r['payload']['results']['einvoice'] ?? [];
k1_check('Upload gelungen', ($r['success'] ?? false) === true, json_encode($r));
k1_check('E-Rechnung erkannt und Vorschlag angelegt', ($e['status'] ?? '') === 'proposed' && !empty($e['extraction_id']), json_encode($e));
$ext = (int)($e['extraction_id'] ?? 0);
$f = $fieldsOf($ext);
k1_check('Kostenbeleg: Rechnungsnummer', str_contains($f, 'invoice_no=R-K1-'.$tag.'-A'), $f);
k1_check('Kostenbeleg: Zeitraum', str_contains($f, 'period_from=2025-01-01') && str_contains($f, 'period_to=2025-12-31'), $f);
k1_check('Kostenbeleg: Netto, Brutto, Steuersatz', str_contains($f, 'amount_net=1120') && str_contains($f, 'amount_gross=1332.8') && str_contains($f, 'tax_rate=19'), $f);
k1_check('Auslesung ohne KI (Modell structured, Auftrag lokal)', k1_sql("SELECT x.model||'|'||j.provider_code FROM ai_extractions_immo x JOIN ai_jobs_immo j ON j.id = x.job_id WHERE x.id = $ext") === 'structured|local');
k1_check('Ohne Zuordnung entsteht ein Klärungspunkt statt einer Annahme', !empty($e['issues']) && in_array('contract_unmatched', $e['issues'], true), json_encode($e['issues'] ?? []));
k1_check('nichts wurde ohne Bestätigung übernommen', (int)k1_sql("SELECT count(*) FROM cost_items_immo WHERE invoice_no = 'R-K1-".$tag."-A'") === 0);
k1_check('Dokument-Status extrahiert', k1_sql("SELECT status_code FROM documents_immo WHERE id = ".(int)$r['payload']['results']['document_id']) === 'extracted');

echo "\n2. ZUGFeRD / Factur-X im PDF\n";
$no = 'R-K1-'.$tag.'-B';
$pdfBase = k1_pdf(['Musterwerke Energie GmbH', 'Rechnung '.$no, 'Abrechnung 2025']);
$zug = ZugferdDocumentPdfBuilder::fromPdfString(k1_cii_builder($no), $pdfBase);
$zug->generateDocument();
$r = $up($zug->downloadString(), 'zugferd.pdf');
$e = $r['payload']['results']['einvoice'] ?? [];
k1_check('ZUGFeRD-PDF erkannt, Vorschlag angelegt', ($e['status'] ?? '') === 'proposed', json_encode($e));
k1_check('Kostenbeleg als Vorschlag', (int)k1_sql("SELECT count(*) FROM ai_extraction_proposals_immo WHERE extraction_id = ".(int)($e['extraction_id'] ?? 0)." AND target_table = 'cost_items_immo'") === 1);
$docZug = (int)($r['payload']['results']['document_id'] ?? 0);

echo "\n3. UBL (Peppol BIS Billing 3.0)\n";
$r = $up(k1_ubl('R-K1-'.$tag.'-C'), 'ubl.xml');
$e = $r['payload']['results']['einvoice'] ?? [];
k1_check('UBL erkannt, Vorschlag angelegt', ($e['status'] ?? '') === 'proposed', json_encode($e));
$f = $fieldsOf((int)($e['extraction_id'] ?? 0));
k1_check('UBL: Nummer, Netto, Zeitraum', str_contains($f, 'invoice_no=R-K1-'.$tag.'-C') && str_contains($f, 'amount_net=290.97') && str_contains($f, 'period_from=2025-01-01'), $f);

echo "\n4. Keine E-Rechnung, kaputtes oder unvollständiges XML\n";
$r = $up(k1_pdf(['Normaler Brief', 'Kennung '.$tag]), 'brief.pdf', 'other');
k1_check('gewöhnliches PDF: not_einvoice, Upload gelingt', ($r['success'] ?? false) && ($r['payload']['results']['einvoice']['status'] ?? '') === 'not_einvoice', json_encode($r['payload']['results']['einvoice'] ?? $r));
$r = $up('<?xml version="1.0"?><Invoice xmlns="urn:oasis:names:specification:ubl:schema:xsd:Invoice-2"><cbc:ID xmlns:cbc="x">'.$tag.'</Invoice>', 'kaputt.xml');
k1_check('kaputtes XML: Upload gelingt, kein Vorschlag', ($r['success'] ?? false) && in_array($r['payload']['results']['einvoice']['status'] ?? '', ['not_einvoice', 'error'], true), json_encode($r['payload']['results']['einvoice'] ?? $r));
$r = $up(k1_cii('R-K1-'.$tag.'-D', '2025-12-31', '2025-01-01'), 'zeitraum-falsch.xml');
$e = $r['payload']['results']['einvoice'] ?? [];
k1_check('Zeitraum unplausibel: SQL lehnt ab, Upload gelingt, Fehlercode gemeldet', ($r['success'] ?? false) && ($e['status'] ?? '') === 'error' && str_starts_with((string)($e['code'] ?? ''), 'IMMO_'), json_encode($e));
k1_check('kein Vorschlag bei Ablehnung', (int)k1_sql("SELECT count(*) FROM ai_extractions_immo x JOIN documents_immo d ON d.id = x.document_id WHERE d.id = ".(int)($r['payload']['results']['document_id'] ?? 0)) === 0);
$r = $up(k1_cii('R-K1-'.$tag.'-E'), 'tabelle.csv', 'other');
k1_check('der Inhalt zählt, nicht die Endung', ($r['payload']['results']['einvoice']['status'] ?? '') === 'proposed', json_encode($r['payload']['results']['einvoice'] ?? $r));
$csvExt = (int)($r['payload']['results']['einvoice']['extraction_id'] ?? 0);

echo "\n5. Aktion immoEinvoiceRead (bereits abgelegtes Dokument)\n";
$r = k1_action('immoEinvoiceRead', ['document_id' => $docZug]);
k1_check('erneutes Einlesen: Dublette wird von SQL abgewiesen', ($r['success'] ?? true) === false && ($r['text'] ?? '') === 'IMMO_EXTRACTION_EXISTS', json_encode($r));
$brief = (int)k1_sql("SELECT id FROM documents_immo WHERE title = 'K1 brief.pdf' ORDER BY id DESC LIMIT 1");
$r = k1_action('immoEinvoiceRead', ['document_id' => $brief]);
k1_check('Dokument ohne E-Rechnung: einvoice=false', ($r['success'] ?? false) && ($r['payload']['results']['einvoice'] ?? null) === false && ($r['payload']['results']['reason'] ?? '') === 'NOT_EINVOICE', json_encode($r));
// ein E-Rechnungs-XML, das ohne den Hook als "other" abgelegt wurde (Endung csv), über die Aktion einlesen
$csv = (int)k1_sql("SELECT id FROM documents_immo WHERE title = 'K1 tabelle.csv' ORDER BY id DESC LIMIT 1");
k1_sql("UPDATE ai_extractions_immo SET status_code = 'rejected' WHERE id = $csvExt");   // verworfen: neues Einlesen ist wieder erlaubt
$r = k1_action('immoEinvoiceRead', ['document_id' => $csv]);
k1_check('Aktion liest die E-Rechnung eines abgelegten Dokuments ein', ($r['success'] ?? false) && ($r['payload']['results']['einvoice'] ?? false) === true && !empty($r['payload']['results']['extraction_id']), json_encode($r));
$r = k1_action('immoEinvoiceRead', ['document_id' => $csv, 'supply_contract_id' => 999999]);
k1_check('Zuordnungshilfe auf nicht vorhandenen Vertrag: Dublette hat Vorrang, kein Rohfehler', ($r['success'] ?? true) === false && str_starts_with((string)($r['text'] ?? ''), 'IMMO_') && !str_contains(json_encode($r), 'SQLSTATE'), json_encode($r));
// Mit Liefervertrag aus der Zuordnungshilfe: Arbeits- und Grundpreis werden als Preisstand vorgeschlagen
k1_sql("INSERT INTO contracts_immo (contract_type_code, valid_from) SELECT 'utility_supply', '2020-01-01' WHERE NOT EXISTS (SELECT 1 FROM supply_contracts_immo WHERE customer_no = 'K1-KUNDE')");
k1_sql("INSERT INTO supply_contracts_immo (contract_id, medium_code, customer_no) SELECT (SELECT max(id) FROM contracts_immo WHERE contract_type_code = 'utility_supply' AND id NOT IN (SELECT contract_id FROM supply_contracts_immo)), 'electricity', 'K1-KUNDE' WHERE NOT EXISTS (SELECT 1 FROM supply_contracts_immo WHERE customer_no = 'K1-KUNDE')");
$sc = (int)k1_sql("SELECT contract_id FROM supply_contracts_immo WHERE customer_no = 'K1-KUNDE' LIMIT 1");
k1_check('Liefervertrag für den Test vorhanden', $sc > 0);
$r = $up(k1_cii('R-K1-'.$tag.'-F'), 'mit-vertrag.xml');
$extF = (int)($r['payload']['results']['einvoice']['extraction_id'] ?? 0);
$docF = (int)($r['payload']['results']['document_id'] ?? 0);
k1_sql("UPDATE ai_extractions_immo SET status_code = 'rejected' WHERE id = $extF");
$r = k1_action('immoEinvoiceRead', ['document_id' => $docF, 'supply_contract_id' => $sc]);
k1_check('Zuordnung über Vertrag aus der Aufrufangabe', ($r['success'] ?? false) && (int)($r['payload']['results']['supply_contract_id'] ?? 0) === $sc, json_encode($r));
$pf = (int)($r['payload']['results']['extraction_id'] ?? 0);
k1_check('Preisstände vorgeschlagen (Arbeitspreis und Grundpreis)', (int)k1_sql("SELECT count(*) FROM ai_extraction_proposals_immo WHERE extraction_id = $pf AND target_table = 'supply_prices_immo'") === 2, json_encode($r['payload']['results'] ?? $r));
k1_check('Arbeitspreis 0,25 je kWh', str_contains($fieldsOf($pf), 'amount=0.25') && str_contains($fieldsOf($pf), 'price_kind_code=work_price'), $fieldsOf($pf));
k1_check('Verbrauchsmenge 4000 kWh am Kostenbeleg', str_contains($fieldsOf($pf), 'quantity=4000'), $fieldsOf($pf));
k1_sql("UPDATE ai_extractions_immo SET status_code = 'rejected' WHERE id = $pf");
$r = k1_action('immoEinvoiceRead', ['document_id' => 'abc']);
k1_check('ungültige Dokumentnummer', ($r['text'] ?? '') === 'IMMO_BAD_REQUEST');
$r = k1_action('immoEinvoiceRead', ['document_id' => 99999999]);
k1_check('unbekanntes Dokument', ($r['success'] ?? true) === false && str_starts_with((string)($r['text'] ?? ''), 'IMMO_'), json_encode($r));
$r = k1_action('immoEinvoiceRead', ['document_id' => $brief, 'stored_path' => '../../../etc/passwd']);
k1_check('Pfad vom Aufrufer wird ignoriert', ($r['success'] ?? false) && ($r['payload']['results']['reason'] ?? '') === 'NOT_EINVOICE');

echo "\n6. Kein Aufruf des KI-Anbieters\n";
k1_check('keine KI-Aufträge für die E-Rechnungen (nur lokale Auslesungen)', (int)k1_sql("SELECT count(*) FROM ai_jobs_immo WHERE kind_code = 'e_invoice_parse' AND provider_code <> 'local'") === 0);
k1_check('kein Aufruflog beim Anbieter für diese Läufe', (int)k1_sql("SELECT count(*) FROM ai_call_logs_immo WHERE purpose_code = 'e_invoice_parse'") === 0);

k1_finish();
