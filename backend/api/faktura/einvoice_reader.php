<?php
// backend/api/faktura/einvoice_reader.php

require_once __DIR__.'/../../vendor/autoload.php';

use horstoeko\zugferd\ZugferdDocumentPdfReader;
use horstoeko\zugferd\ZugferdDocumentReader;

/**
 * Versucht, aus einem PDF oder XML-Dokument die strukturierten ZUGFeRD/XRechnung-Daten
 * zu extrahieren. Gibt null zurück, wenn das Dokument keine E-Rechnung ist.
 *
 * Das Rückgabeformat ist kompatibel zur bestehenden Claude-KI-Extraktion in
 * invoice_upload.php (vendor, invoice, amounts, positions, booking_suggestion,
 * confidence, notes) — so ersetzt die XML-Extraktion nur den KI-Call, der
 * Rest des Upload-Flows bleibt unverändert.
 */
function extractEInvoiceData(string $fileContent, string $mimeType): ?array {
    $reader = null;
    try {
        if (str_contains($mimeType, 'pdf')) {
            $reader = ZugferdDocumentPdfReader::readAndGuessFromContent($fileContent);
        } elseif (str_contains($mimeType, 'xml')) {
            $reader = ZugferdDocumentReader::readAndGuessFromContent($fileContent);
        }
    } catch (\Throwable $e) {
        $reader = null;
    }
    if (!$reader instanceof ZugferdDocumentReader) {
        // Kein CII (ZUGFeRD/Factur-X/XRechnung-CII): XRechnung in der UBL-Syntax versuchen.
        return str_contains($mimeType, 'xml') ? extractUblInvoiceData($fileContent) : null;
    }

    // Header
    $invNo = $docType = $currency = $taxCurrency = $docName = $docLang = null;
    $invDate = $periodDate = null;
    $reader->getDocumentInformation($invNo, $docType, $invDate, $currency, $taxCurrency, $docName, $docLang, $periodDate);

    // Seller
    $sellerName = $sellerDesc = null; $sellerId = [];
    $reader->getDocumentSeller($sellerName, $sellerId, $sellerDesc);

    $sellerStreet = $sellerStreet2 = $sellerStreet3 = $sellerZip = $sellerCity = $sellerCountry = null;
    $sellerSubDiv = [];
    $reader->getDocumentSellerAddress($sellerStreet, $sellerStreet2, $sellerStreet3, $sellerZip, $sellerCity, $sellerCountry, $sellerSubDiv);

    $sellerTaxReg = [];
    $reader->getDocumentSellerTaxRegistration($sellerTaxReg);
    $sellerVatId = $sellerTaxReg['VA'] ?? null;
    $sellerTaxNo = $sellerTaxReg['FC'] ?? null;

    $sellerContactEmail = $sellerUriScheme = null;
    $sellerUri = null;
    $reader->getDocumentSellerCommunication($sellerUriScheme, $sellerUri);
    if ($sellerUriScheme === 'EM') {
        $sellerContactEmail = $sellerUri;
    }

    $sellerIban = null; $sellerBic = null;
    try {
        if ($reader->firstDocumentPaymentMeans()) {
            do {
                $typeCode = $info = $cardType = $cardId = $cardHolder = $buyerIban = $payeeIban = $payeeAccount = $payeePropId = $payeeBic = null;
                $reader->getDocumentPaymentMeans($typeCode, $info, $cardType, $cardId, $cardHolder, $buyerIban, $payeeIban, $payeeAccount, $payeePropId, $payeeBic);
                if (!empty($payeeIban)) {
                    $sellerIban = $payeeIban;
                    $sellerBic  = $payeeBic;
                    break;
                }
            } while ($reader->nextDocumentPaymentMeans());
        }
    } catch (\Throwable $e) {
        // Payment Means optional
    }

    // Summation
    $grandTotal = $duePayable = $lineTotal = $chargeTotal = $allowanceTotal = $taxBasisTotal = $taxTotal = $rounding = $prepaid = null;
    $reader->getDocumentSummation($grandTotal, $duePayable, $lineTotal, $chargeTotal, $allowanceTotal, $taxBasisTotal, $taxTotal, $rounding, $prepaid);

    // Tax-Breakdown (dominanter Steuersatz für booking_suggestion)
    $dominantRate = 0.0;
    try {
        if ($reader->firstDocumentTax()) {
            $maxBasis = 0.0;
            do {
                $category = $typeCode = $reason = $reasonCode = null;
                $basis = $calc = $rate = $lineBasis = $allowanceBasis = null;
                $taxPoint = $dueDateCode = null;
                $reader->getDocumentTax($category, $typeCode, $basis, $calc, $rate, $reason, $reasonCode, $lineBasis, $allowanceBasis, $taxPoint, $dueDateCode);
                if (($basis ?? 0) > $maxBasis) {
                    $maxBasis = $basis;
                    $dominantRate = floatval($rate ?? 0);
                }
            } while ($reader->nextDocumentTax());
        }
    } catch (\Throwable $e) {
        // Tax optional — wir haben Summen aus der Summation
    }

    // Due date
    $dueDate = null;
    try {
        if ($reader->firstDocumentPaymentTerms()) {
            $description = $mandate = null;
            $dueDt = null;
            $reader->getDocumentPaymentTerm($description, $dueDt, $mandate);
            if ($dueDt instanceof DateTime) {
                $dueDate = $dueDt->format('Y-m-d');
            }
        }
    } catch (\Throwable $e) {
        // optional
    }

    // Lieferdatum und Leistungszeitraum (z. B. Abrechnungszeitraum einer Versorgerrechnung)
    $deliveryDate = $serviceFrom = $serviceTo = null;
    try {
        $deliveryDt = null;
        $reader->getDocumentSupplyChainEvent($deliveryDt);
        if ($deliveryDt instanceof DateTime) {
            $deliveryDate = $deliveryDt->format('Y-m-d');
        }
    } catch (\Throwable $e) {
        // optional
    }
    try {
        $periodStart = $periodEnd = null;
        $reader->getDocumentBillingPeriod($periodStart, $periodEnd);
        if ($periodStart instanceof DateTime) $serviceFrom = $periodStart->format('Y-m-d');
        if ($periodEnd instanceof DateTime)   $serviceTo   = $periodEnd->format('Y-m-d');
    } catch (\Throwable $e) {
        // optional
    }

    // Positionen
    $positions = [];
    try {
        if ($reader->firstDocumentPosition()) {
            $idx = 0;
            do {
                $idx++;
                $lineid = $lineStatusCode = $lineStatusReasonCode = null;
                $reader->getDocumentPositionGenerals($lineid, $lineStatusCode, $lineStatusReasonCode);

                $prodName = $prodDesc = $prodSellerId = $prodBuyerId = $prodGlobalId = $prodGlobalIdType = null;
                $reader->getDocumentPositionProductDetails($prodName, $prodDesc, $prodSellerId, $prodBuyerId, $prodGlobalIdType, $prodGlobalId);

                $qty = $unit = null;
                $freeQty = $freeUnit = $packQty = $packUnit = null;
                $reader->getDocumentPositionQuantity($qty, $unit, $freeQty, $freeUnit, $packQty, $packUnit);

                $netPrice = $netBasisQty = $netBasisUnit = null;
                $reader->getDocumentPositionNetPrice($netPrice, $netBasisQty, $netBasisUnit);

                $posLineSum = $posAllowanceCharge = null;
                $reader->getDocumentPositionLineSummation($posLineSum, $posAllowanceCharge);

                $posCat = $posType = $posRate = null;
                try {
                    if ($reader->firstDocumentPositionTax()) {
                        $posCat = $posType = $posTaxAmount = null;
                        $posExReason = $posExReasonCode = null;
                        $reader->getDocumentPositionTax($posCat, $posType, $posRate, $posTaxAmount, $posExReason, $posExReasonCode);
                    }
                } catch (\Throwable $e) {
                    // tax pro Position optional
                }

                $positions[] = [
                    'description' => $prodName ?? $prodDesc ?? '',
                    'quantity'    => floatval($qty ?? 0),
                    'unit'        => $unit ?? '',
                    'unit_price'  => floatval($netPrice ?? 0),
                    'net_amount'  => floatval($posLineSum ?? 0),
                    'tax_rate'    => floatval($posRate ?? 0),
                    'gross_amount'=> floatval($posLineSum ?? 0) * (1 + floatval($posRate ?? 0) / 100),
                ];
            } while ($reader->nextDocumentPosition());
        }
    } catch (\Throwable $e) {
        // Positionen optional — Summen reichen für Buchung
    }

    $gross = floatval($grandTotal ?? 0);
    $net   = floatval($taxBasisTotal ?? $lineTotal ?? 0);
    $tax   = floatval($taxTotal ?? ($gross - $net));

    $taxKey = 0;
    if (abs($dominantRate - 19) < 0.01) $taxKey = 9;
    elseif (abs($dominantRate - 7) < 0.01) $taxKey = 8;

    return [
        'vendor' => [
            'name'      => $sellerName ?? '',
            'street'    => $sellerStreet ?? '',
            'zipcode'   => $sellerZip ?? '',
            'city'      => $sellerCity ?? '',
            'country'   => $sellerCountry ?? 'DE',
            'taxnumber' => $sellerTaxNo ?? '',
            'ustid'     => $sellerVatId ?? '',
            'iban'      => $sellerIban ?? '',
            'bic'       => $sellerBic ?? '',
            'email'     => $sellerContactEmail ?? '',
        ],
        'invoice' => [
            'number'        => $invNo ?? '',
            'date'          => ($invDate instanceof DateTime) ? $invDate->format('Y-m-d') : null,
            'due_date'      => $dueDate,
            'delivery_date' => $deliveryDate,
            'service_from'  => $serviceFrom,
            'service_to'    => $serviceTo,
        ],
        'amounts' => [
            'gross'    => $gross,
            'net'      => $net,
            'tax'      => $tax,
            'tax_rate' => $dominantRate,
            'currency' => $currency ?? 'EUR',
        ],
        'positions' => $positions,
        'booking_suggestion' => [
            'debit_account'  => '4980',
            'credit_account' => '1600',
            'tax_key'        => $taxKey,
            'description'    => ($sellerName ?? 'Eingangsrechnung') . ' - ' . ($invNo ?? ''),
        ],
        'confidence' => 1.0,
        'source'     => 'einvoice',
        'notes'      => 'Strukturierte ZUGFeRD/XRechnung-Daten aus dem Dokument extrahiert.',
    ];
}

/**
 * Liest eine E-Rechnung in der UBL-Syntax (XRechnung-UBL, Peppol BIS Billing 3.0;
 * Invoice und CreditNote). Gibt dieselbe Struktur wie extractEInvoiceData() zurück,
 * null, wenn das XML keine UBL-Rechnung ist.
 *
 * @param string $xml Inhalt der XML-Datei
 */
function extractUblInvoiceData(string $xml): ?array {
    if (!class_exists('DOMDocument') || trim($xml) === '') {
        return null;
    }
    $dom = new DOMDocument();
    $previous = libxml_use_internal_errors(true);
    $loaded = $dom->loadXML($xml, LIBXML_NONET);
    libxml_clear_errors();
    libxml_use_internal_errors($previous);
    if (!$loaded || !$dom->documentElement) {
        return null;
    }
    $root = $dom->documentElement;
    $kind = $root->localName;
    $rootNs = (string) $root->namespaceURI;
    if (!in_array($kind, ['Invoice', 'CreditNote'], true) || !str_contains($rootNs, 'oasis:names:specification:ubl')) {
        return null;
    }

    $xp = new DOMXPath($dom);
    $xp->registerNamespace('cac', 'urn:oasis:names:specification:ubl:schema:xsd:CommonAggregateComponents-2');
    $xp->registerNamespace('cbc', 'urn:oasis:names:specification:ubl:schema:xsd:CommonBasicComponents-2');

    $text = function (string $path, ?DOMNode $ctx = null) use ($xp, $root): ?string {
        $nodes = $xp->query($path, $ctx ?? $root);
        if ($nodes === false || $nodes->length === 0) {
            return null;
        }
        $value = trim($nodes->item(0)->textContent);
        return $value === '' ? null : $value;
    };
    $num = function (string $path, ?DOMNode $ctx = null) use ($text): ?float {
        $value = $text($path, $ctx);
        return ($value !== null && is_numeric($value)) ? floatval($value) : null;
    };
    $date = function (string $path, ?DOMNode $ctx = null) use ($text): ?string {
        $value = $text($path, $ctx);
        if ($value === null || !preg_match('/^(\d{4})-(\d{2})-(\d{2})/', $value, $m)) {
            return null;
        }
        return checkdate((int) $m[2], (int) $m[3], (int) $m[1]) ? "$m[1]-$m[2]-$m[3]" : null;
    };

    $party = 'cac:AccountingSupplierParty/cac:Party';
    $sellerName = $text("$party/cac:PartyLegalEntity/cbc:RegistrationName")
        ?? $text("$party/cac:PartyName/cbc:Name");

    // Steuernummern: Schema VAT = USt-IdNr., sonst (FC o. ä.) Steuernummer
    $sellerVatId = $sellerTaxNo = null;
    foreach ($xp->query("$party/cac:PartyTaxScheme", $root) ?: [] as $scheme) {
        $company = $text('cbc:CompanyID', $scheme);
        $schemeId = strtoupper((string) $text('cac:TaxScheme/cbc:ID', $scheme));
        if ($company === null) {
            continue;
        }
        if ($schemeId === 'VAT') {
            $sellerVatId = $sellerVatId ?? $company;
        } else {
            $sellerTaxNo = $sellerTaxNo ?? $company;
        }
    }

    $sellerEmail = $text("$party/cac:Contact/cbc:ElectronicMail");
    if ($sellerEmail === null) {
        $endpoint = $xp->query("$party/cbc:EndpointID", $root);
        if ($endpoint !== false && $endpoint->length > 0
            && strtoupper((string) $endpoint->item(0)->attributes?->getNamedItem('schemeID')?->nodeValue) === 'EM') {
            $sellerEmail = trim($endpoint->item(0)->textContent) ?: null;
        }
    }

    $sellerIban = $sellerBic = null;
    foreach ($xp->query('cac:PaymentMeans/cac:PayeeFinancialAccount', $root) ?: [] as $account) {
        $iban = $text('cbc:ID', $account);
        if ($iban !== null) {
            $sellerIban = str_replace(' ', '', $iban);
            $sellerBic = $text('cac:FinancialInstitutionBranch/cbc:ID', $account);
            break;
        }
    }

    // Summen
    $sum = 'cac:LegalMonetaryTotal';
    $gross = $num("$sum/cbc:TaxInclusiveAmount") ?? $num("$sum/cbc:PayableAmount") ?? 0.0;
    $net = $num("$sum/cbc:TaxExclusiveAmount") ?? $num("$sum/cbc:LineExtensionAmount") ?? 0.0;
    $currency = $text('cbc:DocumentCurrencyCode') ?? 'EUR';
    $tax = null;
    foreach ($xp->query('cac:TaxTotal/cbc:TaxAmount', $root) ?: [] as $taxNode) {
        $taxCurrency = (string) $taxNode->attributes?->getNamedItem('currencyID')?->nodeValue;
        if ($taxCurrency === '' || $taxCurrency === $currency) {
            $tax = floatval(trim($taxNode->textContent));
            break;
        }
    }
    $tax = $tax ?? ($gross - $net);

    $dominantRate = 0.0;
    $maxBasis = 0.0;
    foreach ($xp->query('cac:TaxTotal/cac:TaxSubtotal', $root) ?: [] as $subtotal) {
        $basis = $num('cbc:TaxableAmount', $subtotal) ?? 0.0;
        if (abs($basis) > $maxBasis) {
            $maxBasis = abs($basis);
            $dominantRate = $num('cac:TaxCategory/cbc:Percent', $subtotal) ?? 0.0;
        }
    }

    // Positionen
    $lineTag = $kind === 'CreditNote' ? 'cac:CreditNoteLine' : 'cac:InvoiceLine';
    $qtyTag = $kind === 'CreditNote' ? 'cbc:CreditedQuantity' : 'cbc:InvoicedQuantity';
    $positions = [];
    foreach ($xp->query($lineTag, $root) ?: [] as $line) {
        $qtyNodes = $xp->query($qtyTag, $line);
        $qty = null;
        $unit = '';
        if ($qtyNodes !== false && $qtyNodes->length > 0) {
            $qty = floatval(trim($qtyNodes->item(0)->textContent));
            $unit = (string) $qtyNodes->item(0)->attributes?->getNamedItem('unitCode')?->nodeValue;
        }
        $lineNet = $num('cbc:LineExtensionAmount', $line) ?? 0.0;
        $price = $num('cac:Price/cbc:PriceAmount', $line) ?? 0.0;
        $baseQty = $num('cac:Price/cbc:BaseQuantity', $line);
        if ($baseQty !== null && $baseQty > 0 && abs($baseQty - 1) > 0.000001) {
            $price = $price / $baseQty;
        }
        $rate = $num('cac:Item/cac:ClassifiedTaxCategory/cbc:Percent', $line) ?? 0.0;
        $positions[] = [
            'description'  => $text('cac:Item/cbc:Name', $line) ?? $text('cac:Item/cbc:Description', $line) ?? '',
            'quantity'     => floatval($qty ?? 0),
            'unit'         => $unit,
            'unit_price'   => $price,
            'net_amount'   => $lineNet,
            'tax_rate'     => $rate,
            'gross_amount' => $lineNet * (1 + $rate / 100),
        ];
    }

    $taxKey = 0;
    if (abs($dominantRate - 19) < 0.01) $taxKey = 9;
    elseif (abs($dominantRate - 7) < 0.01) $taxKey = 8;

    $invNo = $text('cbc:ID');
    $address = "$party/cac:PostalAddress";

    return [
        'vendor' => [
            'name'      => $sellerName ?? '',
            'street'    => $text("$address/cbc:StreetName") ?? '',
            'zipcode'   => $text("$address/cbc:PostalZone") ?? '',
            'city'      => $text("$address/cbc:CityName") ?? '',
            'country'   => $text("$address/cac:Country/cbc:IdentificationCode") ?? 'DE',
            'taxnumber' => $sellerTaxNo ?? '',
            'ustid'     => $sellerVatId ?? '',
            'iban'      => $sellerIban ?? '',
            'bic'       => $sellerBic ?? '',
            'email'     => $sellerEmail ?? '',
        ],
        'invoice' => [
            'number'        => $invNo ?? '',
            'date'          => $date('cbc:IssueDate'),
            'due_date'      => $date('cbc:DueDate') ?? $date('cac:PaymentMeans/cbc:PaymentDueDate'),
            'delivery_date' => $date('cac:Delivery/cbc:ActualDeliveryDate'),
            'service_from'  => $date('cac:InvoicePeriod/cbc:StartDate'),
            'service_to'    => $date('cac:InvoicePeriod/cbc:EndDate'),
        ],
        'amounts' => [
            'gross'    => $gross,
            'net'      => $net,
            'tax'      => $tax,
            'tax_rate' => $dominantRate,
            'currency' => $currency,
        ],
        'positions' => $positions,
        'booking_suggestion' => [
            'debit_account'  => '4980',
            'credit_account' => '1600',
            'tax_key'        => $taxKey,
            'description'    => ($sellerName ?? 'Eingangsrechnung') . ' - ' . ($invNo ?? ''),
        ],
        'confidence' => 1.0,
        'source'     => 'einvoice',
        'notes'      => $kind === 'CreditNote'
            ? 'Strukturierte Daten aus einer XRechnung-Gutschrift (UBL) extrahiert.'
            : 'Strukturierte Daten aus einer XRechnung (UBL) extrahiert.',
    ];
}
