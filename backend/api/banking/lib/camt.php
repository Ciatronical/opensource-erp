<?php
// backend/api/banking/lib/camt.php
//
// CAMT-Kontoumsätze (ISO 20022) für den FinTS-Abruf über HKCAZ auswerten.
//
// Banken liefern je nach Angebot camt.052 (Rpt), camt.053 (Stmt) oder camt.054
// (Ntfctn) in wechselnden Versionen (.001.02 bis .001.08). Aufbau und Namen der
// hier gelesenen Elemente sind in allen gleich bis auf drei Stellen, die unten
// jeweils beide gelesen werden: Sts (Text oder Sts/Cd), der Name der Gegenseite
// (Dbtr/Nm oder Dbtr/Pty/Nm) und die BIC (BIC oder BICFI). Deshalb wird ohne
// festen Namensraum gelesen.

/**
 * Gebuchte Umsätze eines Kontos aus CAMT-Dokumenten lesen
 *
 * Liefert je Buchung (Ntry) eine Zeile im Format von importBankTransactionRows().
 * Übernommen wird nur, was auf dem gewählten Konto gebucht ist:
 *   - nur Buchungen mit Status BOOK — vorgemerkte (PDNG), angekündigte (FUTR)
 *     und rein informative (INFO) bleiben draußen
 *   - nur Berichte des gewählten Kontos — liefert die Bank mehrere Konten, fallen
 *     die anderen weg
 *   - nur Euro, wie beim MT940-Abruf
 *
 * Eine Sammelbuchung (ein Ntry mit mehreren TxDtls) bleibt EIN Umsatz mit dem
 * gebuchten Gesamtbetrag — so steht sie auch auf dem Kontoauszug, und nur so
 * stimmt der Kontostand.
 *
 * @param string[] $xmlDocuments  XML-Dokumente aus GetStatementOfAccountXML::getBookedXML()
 * @param string   $iban          IBAN des gewählten Kontos
 * @param string   $accountNumber Kontonummer des gewählten Kontos (für Berichte ohne IBAN)
 * @return array[] Umsatzzeilen in der Reihenfolge der Bank
 * @throws \RuntimeException wenn ein Dokument kein lesbares XML ist
 */
function camtBookedRows(array $xmlDocuments, string $iban, string $accountNumber = ''): array {
    $rows = [];
    $ownIban = camtNormalizeAccount($iban);
    $ownNumber = camtNormalizeAccount($accountNumber);

    foreach ($xmlDocuments as $xml) {
        $xml = trim((string)$xml);
        if ($xml === '') {
            continue;
        }
        $doc = new \DOMDocument();
        $previous = libxml_use_internal_errors(true);
        // LIBXML_NONET: keine Netzzugriffe aus dem Dokument heraus
        $loaded = $doc->loadXML($xml, LIBXML_NONET);
        libxml_clear_errors();
        libxml_use_internal_errors($previous);
        if (!$loaded) {
            throw new \RuntimeException('Die Bank hat ein CAMT-Dokument geliefert, das sich nicht lesen lässt');
        }
        $xp = new \DOMXPath($doc);

        $reports = camtPath('BkToCstmrAcctRpt/Rpt') . '|' . camtPath('BkToCstmrStmt/Stmt') . '|' . camtPath('BkToCstmrDbtCdtNtfctn/Ntfctn');
        foreach ($xp->query($reports) ?: [] as $report) {
            if (!camtReportIsForAccount($xp, $report, $ownIban, $ownNumber)) {
                continue;
            }
            foreach ($xp->query('./*[local-name()="Ntry"]', $report) ?: [] as $entry) {
                $row = camtEntryRow($xp, $entry);
                if ($row !== null) {
                    $rows[] = $row;
                }
            }
        }
    }
    return $rows;
}

/**
 * XPath zu einem Element unabhängig vom Namensraum: 'A/B' sucht B unter A.
 * Ohne $relative von überall im Dokument (//), sonst ab dem Kontextknoten (./).
 */
function camtPath(string $path, bool $relative = false): string {
    $steps = array_map(fn($name) => '*[local-name()="' . $name . '"]', explode('/', $path));
    return ($relative ? './' : '//') . implode('/', $steps);
}

/** Erster Textwert unter einem der Pfade (relativ zum Knoten), sonst '' */
function camtText(\DOMXPath $xp, \DOMNode $node, string ...$paths): string {
    foreach ($paths as $path) {
        $found = $xp->query(camtPath($path, true), $node);
        if ($found && $found->length > 0) {
            $value = trim(preg_replace('/\s+/u', ' ', (string)$found->item(0)->textContent));
            if ($value !== '') {
                return $value;
            }
        }
    }
    return '';
}

/** Kontonummer oder IBAN vergleichbar machen: nur Buchstaben und Ziffern, groß */
function camtNormalizeAccount(string $account): string {
    return strtoupper(preg_replace('/[^A-Za-z0-9]/', '', $account));
}

/** Gehört der Bericht (Rpt/Stmt/Ntfctn) zum gewählten Konto? */
function camtReportIsForAccount(\DOMXPath $xp, \DOMNode $report, string $ownIban, string $ownNumber): bool {
    $iban = camtNormalizeAccount(camtText($xp, $report, 'Acct/Id/IBAN'));
    if ($iban !== '') {
        // Ohne eigene IBAN lässt sich nichts ausschließen — dann zählt die Kontonummer in der IBAN
        if ($ownIban !== '') {
            return $iban === $ownIban;
        }
        return $ownNumber === '' || str_ends_with($iban, $ownNumber);
    }
    $other = camtNormalizeAccount(camtText($xp, $report, 'Acct/Id/Othr/Id'));
    if ($other !== '' && $ownNumber !== '') {
        return ltrim($other, '0') === ltrim($ownNumber, '0');
    }
    // Bericht nennt kein Konto: die Bank hat nur das angefragte geliefert
    return true;
}

/**
 * Eine Buchung (Ntry) als Umsatzzeile; NULL, wenn sie nicht übernommen wird
 */
function camtEntryRow(\DOMXPath $xp, \DOMNode $entry): ?array {
    // Status: bis Version .001.06 als Text, danach als Sts/Cd
    if (strtoupper(camtText($xp, $entry, 'Sts/Cd', 'Sts')) !== 'BOOK') {
        return null;
    }

    $amountNode = $xp->query('./*[local-name()="Amt"]', $entry)->item(0);
    $amountText = $amountNode ? trim($amountNode->textContent) : '';
    if (!preg_match('/^\d+(\.\d+)?$/', $amountText)) {
        return null;
    }
    $currency = $amountNode instanceof \DOMElement ? strtoupper($amountNode->getAttribute('Ccy')) : '';
    if ($currency !== '' && $currency !== 'EUR') {
        return null;
    }

    // CdtDbtInd nennt die Richtung DIESER Buchung. Eine Stornobuchung
    // (RvslInd = true) ist schon in der umgekehrten Richtung gebucht, das
    // Vorzeichen wird deshalb nicht noch einmal gedreht.
    $direction = strtoupper(camtText($xp, $entry, 'CdtDbtInd'));
    if ($direction !== 'CRDT' && $direction !== 'DBIT') {
        return null;
    }
    $isCredit = $direction === 'CRDT';

    $transdate = camtDate(camtText($xp, $entry, 'BookgDt/Dt', 'BookgDt/DtTm', 'ValDt/Dt', 'ValDt/DtTm'));
    if ($transdate === null) {
        return null;
    }
    $valutadate = camtDate(camtText($xp, $entry, 'ValDt/Dt', 'ValDt/DtTm')) ?? $transdate;

    $bookingText = camtText($xp, $entry, 'AddtlNtryInf');
    $details = $xp->query(camtPath('NtryDtls/TxDtls', true), $entry);
    $detailCount = $details ? $details->length : 0;

    $remoteName = $remoteAccount = $remoteBic = $endToEndId = '';
    if ($detailCount === 1) {
        $tx = $details->item(0);
        // Gegenseite: bei einer Gutschrift der Zahler (Dbtr), bei einer Belastung der Empfänger (Cdtr)
        $party = $isCredit ? 'Dbtr' : 'Cdtr';
        $remoteName = camtText($xp, $tx, "RltdPties/{$party}/Nm", "RltdPties/{$party}/Pty/Nm");
        $remoteAccount = camtNormalizeAccount(camtText($xp, $tx, "RltdPties/{$party}Acct/Id/IBAN", "RltdPties/{$party}Acct/Id/Othr/Id"));
        $remoteBic = camtText($xp, $tx, "RltdAgts/{$party}Agt/FinInstnId/BICFI", "RltdAgts/{$party}Agt/FinInstnId/BIC");
        $endToEndId = camtText($xp, $tx, 'Refs/EndToEndId');
        if (strtoupper($endToEndId) === 'NOTPROVIDED') {
            $endToEndId = '';
        }

        $lines = [];
        foreach ($xp->query(camtPath('RmtInf/Ustrd', true), $tx) ?: [] as $line) {
            $text = trim(preg_replace('/\s+/u', ' ', (string)$line->textContent));
            if ($text !== '') {
                $lines[] = $text;
            }
        }
        $purpose = implode(' ', $lines);
        if ($purpose === '') {
            $purpose = camtText($xp, $tx, 'RmtInf/Strd/CdtrRefInf/Ref', 'AddtlTxInf');
        }
        if ($purpose === '') {
            $purpose = $bookingText;
        }
    } else {
        // Sammelbuchung oder Buchung ohne Einzelangaben: Buchungstext der Bank
        $purpose = $bookingText;
        if ($detailCount > 1) {
            $purpose = trim($purpose . ' (' . $detailCount . ' Posten)');
        }
    }

    return [
        'transdate'             => $transdate,
        'valutadate'            => $valutadate,
        'amount'                => ($isCredit ? '' : '-') . $amountText,
        'remote_name'           => $remoteName,
        'remote_bank_code'      => $remoteBic,
        'remote_account_number' => $remoteAccount,
        'purpose'               => $purpose,
        'transaction_code'      => camtTransactionCode($xp, $entry),
        'end_to_end_id'         => $endToEndId,
    ];
}

/** Datum aus ISODate oder ISODateTime als YYYY-MM-DD; NULL, wenn keines dasteht */
function camtDate(string $value): ?string {
    return preg_match('/^(\d{4}-\d{2}-\d{2})/', $value, $m) && checkdate((int)substr($m[1], 5, 2), (int)substr($m[1], 8, 2), (int)substr($m[1], 0, 4))
        ? $m[1]
        : null;
}

/**
 * Geschäftsvorfallcode der Buchung — derselbe dreistellige Schlüssel, den der
 * MT940-Abruf liefert. Deutsche Banken schreiben ihn als zweiten Teil in
 * BkTxCd/Prtry/Cd ("NTRF+166+9243+997"); fehlt er, bleibt der ISO-Code.
 */
function camtTransactionCode(\DOMXPath $xp, \DOMNode $entry): string {
    $proprietary = camtText($xp, $entry, 'BkTxCd/Prtry/Cd');
    $parts = explode('+', $proprietary);
    if (isset($parts[1]) && preg_match('/^\d{3}$/', $parts[1])) {
        return $parts[1];
    }
    if ($proprietary !== '') {
        return $proprietary;
    }
    return camtText($xp, $entry, 'BkTxCd/Domn/Fmly/SubFmlyCd', 'BkTxCd/Domn/Cd');
}
