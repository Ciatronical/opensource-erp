<?php
// backend/api/banking/tse.php
// TSE im Kassenbuch: Stand und Inbetriebnahme, Kassenbeleg mit QR-Code,
// Tagesabschluss und DSFinV-K-Export. Die Regeln liegen in der Datenbank
// (tse_*-Funktionen in backend/upstall/crm/company_schema.sql), der Abgleich
// mit der TSE in backend/api/lib/tse/tse.php.

require_once __DIR__.'/../lib/tse/tse.php';

// ── Hilfsfunktionen ──────────────────────────────────────────────────────────

/**
 * Zeitpunkt aus der Datenbank in Ortszeit, deutsch geschrieben.
 */
function _tse_zeit($value) {
    if (!$value) return '';
    try {
        $zeit = new \DateTimeImmutable((string)$value);
        return $zeit->setTimezone(new \DateTimeZone(date_default_timezone_get()))->format('d.m.Y H:i:s');
    } catch (\Throwable $e) {
        return (string)$value;
    }
}

/**
 * QR-Code als PNG (über qrencode, wie beim Giro-Code der Rechnung).
 *
 * @return string|null PNG-Bytes oder null, wenn qrencode fehlt
 */
function _tse_qrPng($text) {
    $desc = [0 => ['pipe', 'r'], 1 => ['pipe', 'w'], 2 => ['pipe', 'w']];
    $proc = @proc_open('qrencode -t PNG -l L -8 -s 4 -m 2 -o -', $desc, $pipes);
    if (!is_resource($proc)) return null;
    fwrite($pipes[0], $text);
    fclose($pipes[0]);
    $png = stream_get_contents($pipes[1]);
    fclose($pipes[1]);
    fclose($pipes[2]);
    if (proc_close($proc) !== 0 || $png === '' || substr($png, 1, 3) !== 'PNG') return null;
    return $png;
}

/**
 * Kassenbeleg als PDF (A5 hoch): Firma, Vorgang, Steuer, TSE-Angaben, QR-Code.
 *
 * @param array $r Ergebnis von tse_receipt()
 * @return string PDF-Bytes
 */
function _tse_receiptPdf(array $r) {
    require_once __DIR__.'/../lib/report_pdf.php';
    $de = fn($t) => ReportPdf::de($t);

    $pdf = new \FPDF('P', 'mm', 'A5');
    $pdf->SetMargins(14, 14, 14);
    $pdf->SetAutoPageBreak(true, 12);
    $pdf->AddPage();
    $breite = 148 - 28;

    $pdf->SetFont('Arial', 'B', 13);
    $pdf->Cell(0, 6, $de($r['company'] ?? ''), 0, 1);
    $pdf->SetFont('Arial', '', 8.5);
    $pdf->SetTextColor(70, 70, 70);
    foreach (array_filter(array_map('trim', explode("\n", (string)($r['address'] ?? '')))) as $zeile) {
        $pdf->Cell(0, 4.2, $de($zeile), 0, 1);
    }
    $steuer = array_filter([
        !empty($r['tax_number']) ? 'St.-Nr. ' . $r['tax_number'] : '',
        !empty($r['vat_id']) ? 'USt-IdNr. ' . $r['vat_id'] : '',
    ]);
    if ($steuer) $pdf->Cell(0, 4.2, $de(implode(' · ', $steuer)), 0, 1);
    $pdf->SetTextColor(0, 0, 0);
    $pdf->Ln(5);

    $storno = $r['kind'] === 'storno';
    $pdf->SetFont('Arial', 'B', 12);
    $pdf->Cell(0, 6, $de(($storno ? 'Stornobeleg' : 'Kassenbeleg') . ' Nr. ' . $r['bon_nr']), 0, 1);
    $pdf->SetFont('Arial', '', 9);
    $kopf = [
        'Datum'           => _bu_datum($r['transdate']),
        'Kasse'           => trim(($r['chart_description'] ?? '') . ' (Konto ' . ($r['chart_accno'] ?? '') . ')'),
        'Kassenbuch-Beleg' => $r['beleg'] ?? '',
        'Kunde/Lieferant' => $r['partner'] ?? '',
        'Bediener'        => $r['employee'] ?? '',
    ];
    if ($storno && !empty($r['storno_beleg'])) $kopf['Storno zu Beleg'] = 'Nr. ' . $r['storno_beleg'];
    foreach ($kopf as $label => $wert) {
        if ((string)$wert === '') continue;
        $pdf->Cell(36, 4.8, $de($label), 0, 0);
        $pdf->Cell(0, 4.8, $de($wert), 0, 1);
    }
    $pdf->Ln(3);

    // Positionen
    $pdf->SetFont('Arial', 'B', 8.5);
    $pdf->SetFillColor(232, 234, 238);
    $pdf->Cell($breite - 54, 5.5, $de('Vorgang'), 'TB', 0, 'L', true);
    $pdf->Cell(30, 5.5, $de('Geschäftsvorfall'), 'TB', 0, 'L', true);
    $pdf->Cell(24, 5.5, $de('Betrag EUR'), 'TB', 1, 'R', true);
    $pdf->SetFont('Arial', '', 8.5);
    foreach ($r['lines'] ?: [] as $l) {
        $text = (string)($l['text'] ?? '') ?: (string)($r['description'] ?? '');
        $pdf->Cell($breite - 54, 5, $de(mb_strimwidth($text, 0, 52, '...')), 0, 0);
        $pdf->Cell(30, 5, $de($l['gv_typ'] ?? ''), 0, 0);
        $pdf->Cell(24, 5, ReportPdf::money($l['brutto'] ?? 0), 0, 1, 'R');
    }
    $pdf->SetFont('Arial', 'B', 10);
    $pdf->Cell($breite - 24, 7, $de('Summe (bar)'), 'T', 0);
    $pdf->Cell(24, 7, ReportPdf::money($r['amount']), 'T', 1, 'R');

    // Steuer
    $pdf->SetFont('Arial', '', 8);
    $pdf->SetTextColor(70, 70, 70);
    foreach ($r['vat'] ?: [] as $v) {
        $satz = $v['rate'] !== null ? ReportPdf::money($v['rate'] * 100) . ' %' : $v['description'];
        $pdf->Cell(0, 4, $de($satz . ': netto ' . ReportPdf::money($v['netto']) . ' · USt '
            . ReportPdf::money($v['ust']) . ' · brutto ' . ReportPdf::money($v['brutto'])), 0, 1);
    }
    $pdf->SetTextColor(0, 0, 0);
    $pdf->Ln(4);

    // TSE
    $pdf->SetFont('Arial', 'B', 8.5);
    $pdf->Cell(0, 5, $de('Technische Sicherheitseinrichtung'), 0, 1);
    $pdf->SetFont('Arial', '', 7.5);
    if ($r['status'] === 'signed') {
        $top = $pdf->GetY();
        $qr  = !empty($r['qr']) ? _tse_qrPng($r['qr']) : null;
        $textBreite = $qr ? $breite - 44 : $breite;
        $angaben = [
            'Kassen-Seriennr.' => $r['kasse_id'] ?? '',
            'Transaktion'      => $r['transaction_number'],
            'Signaturzähler'   => $r['signature_counter'],
            'Beginn'           => _tse_zeit($r['started_at']),
            'Ende'             => _tse_zeit($r['finished_at']),
            'TSE-Seriennr.'    => $r['serial_number'] ?? '',
            'Signatur'         => $r['signature'] ?? '',
        ];
        foreach ($angaben as $label => $wert) {
            $pdf->Cell(24, 3.6, $de($label), 0, 0);
            // Lange Hex- und Base64-Werte haben keine Trennstelle: fest umbrechen
            $pdf->MultiCell($textBreite - 24, 3.6, $de(rtrim(chunk_split((string)$wert, 30, "\n"))), 0, 'L');
        }
        if ($qr) {
            $basis = tempnam(sys_get_temp_dir(), 'tseqr_');
            @unlink($basis);
            $datei = $basis . '.png';
            file_put_contents($datei, $qr);
            $pdf->Image($datei, 14 + $breite - 40, $top, 40, 40, 'PNG');
            @unlink($datei);
            if ($pdf->GetY() < $top + 42) $pdf->SetY($top + 42);
        }
        if (($r['driver'] ?? '') === 'test') {
            $pdf->Ln(2);
            $pdf->SetFont('Arial', 'B', 8);
            $pdf->MultiCell(0, 4, $de('Testbetrieb: Die Signatur stammt nicht von einer zertifizierten TSE.'), 0, 'L');
        }
    } elseif ($r['status'] === 'failed') {
        $pdf->SetFont('Arial', 'B', 8.5);
        $pdf->MultiCell(0, 4.4, $de('TSE ausgefallen. Dieser Vorgang konnte nicht signiert werden.'), 0, 'L');
        $pdf->SetFont('Arial', '', 7.5);
        $pdf->MultiCell(0, 3.8, $de('Aufgezeichnet am ' . _tse_zeit($r['itime'])
            . (!empty($r['error']) ? ' · Grund: ' . $r['error'] : '')), 0, 'L');
    } else {
        $pdf->MultiCell(0, 3.8, $de('Vorgang aus der Zeit vor Inbetriebnahme der TSE, ohne Signatur.'), 0, 'L');
    }

    return $pdf->Output('S');
}

/**
 * Tagesabschluss (Z-Bericht) als PDF.
 *
 * @param array $z Ergebnis von tse_closing_report()
 * @return string PDF-Bytes
 */
function _tse_closingPdf(array $z) {
    require_once __DIR__.'/../lib/report_pdf.php';
    $s = $z['summary'] ?: [];

    $pdf = new ReportPdf('P', 'mm', 'A4');
    $pdf->reportTitle = 'Tagesabschluss Nr. ' . $z['z_nr'];
    $pdf->reportLines = array_filter([
        $z['company'] ?? '',
        'Kasse: ' . ($z['chart_description'] ?? '') . ' (Konto ' . ($z['chart_accno'] ?? '') . ')'
            . (!empty($z['kasse_id']) ? ' · Seriennr. ' . $z['kasse_id'] : ''),
        'Abgeschlossen: ' . _tse_zeit($z['closed_at']) . (!empty($z['employee']) ? ' · ' . $z['employee'] : ''),
    ]);
    $pdf->footNote = 'Tagesabschluss ' . $z['z_nr'] . ' · ' . ($z['company'] ?? '');
    $pdf->SetMargins(15, 15, 15);
    $pdf->SetAutoPageBreak(true, 20);
    $pdf->AliasNbPages();

    // Geschäftsvorfälle
    $pdf->columns = [
        ['w' => 60, 'label' => 'Geschäftsvorfall'],
        ['w' => 30, 'label' => 'USt-Schlüssel', 'align' => 'R'],
        ['w' => 30, 'label' => 'Netto',  'align' => 'R'],
        ['w' => 30, 'label' => 'USt',    'align' => 'R'],
        ['w' => 30, 'label' => 'Brutto', 'align' => 'R'],
    ];
    $pdf->AddPage();
    foreach ($s['businesscases'] ?? [] as $g) {
        $pdf->row([
            $g['gv_typ'], (string)$g['ust_schluessel'],
            ReportPdf::money($g['netto']), ReportPdf::money($g['ust']), ReportPdf::money($g['brutto']),
        ]);
    }
    if (empty($s['businesscases'])) $pdf->row(['Keine Vorgänge seit dem letzten Abschluss.', '', '', '', '']);
    $pdf->totalRow(['Summe (' . (int)($s['count'] ?? 0) . ' Vorgänge)', '', '', '',
        ['text' => ReportPdf::money($s['total'] ?? 0), 'align' => 'R']]);

    // Bestand
    $pdf->Ln(6);
    $pdf->SetFont('Arial', '', 9.5);
    $zeilen = [
        'Einnahmen'                => ReportPdf::money($s['income'] ?? 0),
        'Ausgaben'                 => ReportPdf::money($s['expense'] ?? 0),
        'Bestand laut Kassenbuch'  => ReportPdf::money($z['expected_balance']),
        'Bestand laut Zählung'     => $z['counted_balance'] !== null ? ReportPdf::money($z['counted_balance']) : '-',
        'Differenz'                => $z['difference'] !== null ? ReportPdf::money($z['difference']) : '-',
        'Stornobelege'             => (string)(int)($s['stornos'] ?? 0),
        'Vorgänge ohne Signatur (TSE-Ausfall)' => (string)(int)($s['failed'] ?? 0),
    ];
    foreach ($zeilen as $label => $wert) {
        $pdf->Cell(80, 5.4, ReportPdf::de($label), 0, 0);
        $pdf->Cell(30, 5.4, ReportPdf::de($wert), 0, 1, 'R');
    }
    if (!empty($z['note'])) {
        $pdf->Ln(2);
        $pdf->MultiCell(0, 4.8, ReportPdf::de('Bemerkung: ' . $z['note']), 0, 'L');
    }

    // Zählprotokoll
    $counts = array_filter($z['counts'] ?: [], fn($c) => (int)($c['count'] ?? 0) > 0);
    if ($counts) {
        $pdf->Ln(4);
        $pdf->SetFont('Arial', 'B', 9.5);
        $pdf->Cell(0, 6, ReportPdf::de('Zählprotokoll'), 0, 1);
        $pdf->SetFont('Arial', '', 9);
        foreach ($counts as $c) {
            $pdf->Cell(30, 4.8, ReportPdf::de(ReportPdf::money($c['value']) . ' EUR'), 0, 0, 'R');
            $pdf->Cell(20, 4.8, ReportPdf::de('x ' . (int)$c['count']), 0, 0, 'R');
            $pdf->Cell(30, 4.8, ReportPdf::money($c['value'] * $c['count']), 0, 1, 'R');
        }
    }

    // Einzelne Vorgänge
    $pdf->columns = [
        ['w' => 14, 'label' => 'Bon', 'align' => 'R'],
        ['w' => 20, 'label' => 'Datum'],
        ['w' => 20, 'label' => 'Beleg-Nr.'],
        ['w' => 74, 'label' => 'Vorgang'],
        ['w' => 26, 'label' => 'TSE-Transaktion', 'align' => 'R'],
        ['w' => 26, 'label' => 'Betrag', 'align' => 'R'],
    ];
    $pdf->Ln(6);
    $pdf->tableHead();
    foreach ($z['transactions'] ?: [] as $t) {
        $text = trim(($t['kind'] === 'storno' ? 'Storno: ' : '') . ($t['description'] ?? '')
            . (!empty($t['partner']) ? ' · ' . $t['partner'] : ''));
        $pdf->row([
            (string)$t['bon_nr'], _bu_datum($t['transdate']), $t['beleg'] ?? '', $text,
            $t['status'] === 'signed' ? (string)$t['transaction_number'] : 'Ausfall',
            ReportPdf::money($t['amount']),
        ]);
    }

    $pdf->Ln(10);
    $pdf->SetFont('Arial', '', 8);
    $pdf->Cell(0, 5, ReportPdf::de('Datum, Unterschrift: ______________________________'), 0, 1);

    return $pdf->Output('S');
}

/**
 * DSFinV-K-Paket bauen: je Tabelle der Strukturbeschreibung eine CSV-Datei,
 * dazu index.xml und DTD.
 *
 * Spalten, Reihenfolge, Trennzeichen und Nachkommastellen stehen nur in der
 * index.xml (lib/tse/dsfinvk) — sie ist die einzige Quelle, hier steht keine
 * Spaltenliste.
 *
 * @param array  $files   {Dateiname: [Zeilen]} aus tse_dsfinvk()
 * @param string $company Firmenname für den Kopf der index.xml
 * @return string Pfad der ZIP-Datei
 */
function _tse_dsfinvkZip(array $files, $company) {
    $dir = __DIR__.'/../lib/tse/dsfinvk';
    $xml = file_get_contents($dir.'/index.xml');
    $doc = new \DOMDocument();
    if ($xml === false || !$doc->loadXML($xml)) {
        throw new ApiError('EXPORT_FAILED', 'Strukturbeschreibung der DSFinV-K fehlt.');
    }

    $basis = tempnam(sys_get_temp_dir(), 'dsfinvk_');
    @unlink($basis);
    $zipDatei = $basis . '.zip';
    $zip = new \ZipArchive();
    if ($zip->open($zipDatei, \ZipArchive::CREATE | \ZipArchive::OVERWRITE) !== true) {
        throw new ApiError('EXPORT_FAILED', 'Export-Paket konnte nicht erstellt werden.');
    }

    $text = fn($node, $tag) => ($n = $node->getElementsByTagName($tag)->item(0)) ? $n->textContent : null;

    foreach ($doc->getElementsByTagName('Table') as $table) {
        $name      = $text($table, 'URL');
        $dezimal   = $text($table, 'DecimalSymbol') ?? ',';
        $trenner   = $text($table, 'ColumnDelimiter') ?? ';';
        $zeilenende = $text($table, 'RecordDelimiter') ?: "\r\n";
        $klammer   = $text($table, 'TextEncapsulator') ?? '"';

        $columns = [];
        foreach ($table->getElementsByTagName('VariableLength')->item(0)->childNodes as $col) {
            if ($col->nodeType !== XML_ELEMENT_NODE
                || !in_array($col->nodeName, ['VariableColumn', 'VariablePrimaryKey'], true)) continue;
            $numeric = $col->getElementsByTagName('Numeric')->item(0);
            $columns[] = [
                'name'     => $text($col, 'Name'),
                'numeric'  => (bool)$numeric,
                'accuracy' => $numeric ? intval($text($numeric, 'Accuracy') ?? 0) : 0,
                'length'   => intval($text($col, 'MaxLength') ?? 0),
            ];
        }

        $out = implode($trenner, array_column($columns, 'name')) . $zeilenende;
        foreach ($files[$name] ?? [] as $row) {
            $cells = [];
            foreach ($columns as $c) {
                $value = $row[$c['name']] ?? null;
                if ($c['numeric']) {
                    $cells[] = $value === null || $value === ''
                        ? ''
                        : number_format((float)$value, $c['accuracy'], $dezimal, '');
                } else {
                    $value = (string)($value ?? '');
                    if ($c['length'] > 0) $value = mb_substr($value, 0, $c['length']);
                    // Zeilenumbrüche würden den Datensatz zerreißen
                    $value = preg_replace('/\s+/u', ' ', $value);
                    $cells[] = $klammer . str_replace($klammer, $klammer . $klammer, $value) . $klammer;
                }
            }
            $out .= implode($trenner, $cells) . $zeilenende;
        }
        $zip->addFromString($name, $out);
    }

    // Kopf der index.xml: wer die Daten überlässt
    $supplier = $doc->getElementsByTagName('DataSupplier')->item(0);
    if ($supplier) {
        foreach (['Name' => (string)$company, 'Location' => 'OpensourceERP'] as $tag => $wert) {
            $node = $supplier->getElementsByTagName($tag)->item(0);
            if ($node) { $node->nodeValue = ''; $node->appendChild($doc->createTextNode($wert)); }
        }
    }
    $zip->addFromString('index.xml', $doc->saveXML());
    $zip->addFile($dir.'/gdpdu-01-09-2004.dtd', 'gdpdu-01-09-2004.dtd');
    $zip->close();

    return $zipDatei;
}

// ── API ──────────────────────────────────────────────────────────────────────

/**
 * Stand der TSE für eine Kasse: aktive TSE, Ausfall, offene Vorgänge seit dem
 * letzten Tagesabschluss, Ereignisse und die installierten Treiber. Holt dabei
 * liegen gebliebene Vorgänge nach.
 *
 * @param int $data['cash_register_id'] Kassakonto-ID (= chart.id)
 * @testdata {"cash_register_id": 1}
 */
function getTseOverview($data) {
    $db = DbhCompany::begin();
    $chartId = intval($data['cash_register_id'] ?? 0);

    tseSync($db, mitarbeiterId($data));

    $row = $db->getOne("SELECT tse_overview(:cid) AS overview", ['cid' => $chartId]);
    $overview = json_decode($row['overview'] ?? '{}', true) ?: [];

    $overview['drivers'] = [];
    foreach (tseDrivers() as $name => $class) {
        $overview['drivers'][] = ['name' => $name] + $class::meta();
    }

    resultInfo(true, '', $overview);
}

/**
 * TSE in Betrieb nehmen. Bestehende Kassenbewegungen werden als Vorbestand
 * übernommen, ab jetzt wird jede neue Bewegung signiert.
 *
 * @param string $data['driver']    Treibername (aus getTseOverview)
 * @param string $data['name']      Bezeichnung der TSE (optional)
 * @param array  $data['chart_ids'] abzusichernde Kassenkonten (chart.id)
 * @param array  $data['config']    Einstellungen des Treibers (optional)
 * @testdata {"driver": "test", "name": "Test-TSE", "chart_ids": [1], "config": {}}
 */
function activateTse($data) {
    $db = DbhCompany::begin();

    $name     = trim((string)($data['driver'] ?? ''));
    $chartIds = array_values(array_filter(array_map('intval', (array)($data['chart_ids'] ?? []))));
    $config   = is_array($data['config'] ?? null) ? $data['config'] : [];

    $drivers = tseDrivers();
    if (!isset($drivers[$name])) { resultInfo(false, 'VALIDATION_ERROR', 'TSE-Treiber unbekannt'); return; }
    if (!$chartIds)              { resultInfo(false, 'VALIDATION_ERROR', 'Keine Kasse ausgewählt'); return; }

    $driver = tseDriver($name, $config, []);
    try {
        $stamm = $driver->setup();
    } catch (\Throwable $e) {
        resultInfo(false, 'TSE_SETUP_FAILED', $e->getMessage());
        return;
    }

    $row = $db->getOne("SELECT tse_activate(:p::jsonb) AS result", ['p' => json_encode($stamm + [
        'driver'      => $name,
        'name'        => trim((string)($data['name'] ?? '')) ?: $drivers[$name]::meta()['label'],
        'config'      => $config ?: new \stdClass(),
        'state'       => $driver->state() ?: new \stdClass(),
        'chart_ids'   => $chartIds,
        'employee_id' => mitarbeiterId($data),
    ])]);

    resultInfo(true, '', json_decode($row['result'] ?? '{}', true));
}

/**
 * TSE außer Betrieb nehmen. Aufzeichnungen bleiben erhalten, neue Bewegungen
 * werden nicht mehr signiert.
 *
 * @testdata {}
 */
function deactivateTse($data) {
    $db = DbhCompany::begin();
    $row = $db->getOne("SELECT tse_deactivate(:eid) AS result", ['eid' => mitarbeiterId($data)]);
    resultInfo(true, '', json_decode($row['result'] ?? '{}', true));
}

/**
 * Ausfall der Test-TSE ein- oder ausschalten, um die Ausfallbehandlung zu
 * prüfen. Wirkt nur beim Testtreiber.
 *
 * @param bool $data['enabled'] true = die TSE verweigert jede Signatur
 * @testdata {"enabled": true}
 */
function setTseOutageSimulation($data) {
    $db = DbhCompany::begin();
    $db->execute(
        "UPDATE tse_devices
            SET config = config || jsonb_build_object('simulate_outage', :enabled::boolean)
          WHERE active AND driver = 'test'",
        ['enabled' => !empty($data['enabled']) ? 'true' : 'false']
    );
    resultInfo(true, '', []);
}

/**
 * Signaturstand der Kassenbuchzeilen eines Zeitraums.
 *
 * @param int    $data['cash_register_id'] Kassakonto-ID (= chart.id)
 * @param string $data['from_date']        Von-Datum (optional)
 * @param string $data['to_date']          Bis-Datum (optional)
 * @testdata {"cash_register_id": 1, "from_date": "2026-01-01", "to_date": "2026-12-31"}
 */
function getTseSignatures($data) {
    $db = DbhCompany::begin();
    $row = $db->getOne("SELECT tse_signatures(:cid, :from::date, :to::date) AS signatures", [
        'cid'  => intval($data['cash_register_id'] ?? 0),
        'from' => !empty($data['from_date']) ? $data['from_date'] : null,
        'to'   => !empty($data['to_date'])   ? $data['to_date']   : null,
    ]);
    resultInfo(true, '', ['signatures' => json_decode($row['signatures'] ?? '[]', true)]);
}

/**
 * Kassenbeleg eines abgesicherten Vorgangs als PDF, mit TSE-Angaben und QR-Code.
 *
 * @param int $data['id'] tse_transactions.id
 * @testdata {"id": 1}
 */
function getTseReceiptPdf($data) {
    $db = DbhCompany::begin();
    $row = $db->getOne("SELECT tse_receipt(:id) AS receipt", ['id' => intval($data['id'] ?? 0)]);
    $receipt = json_decode($row['receipt'] ?? 'null', true);
    if (!$receipt) { resultInfo(false, 'NOT_FOUND', 'Beleg nicht gefunden'); return; }

    resultInfo(true, '', [
        'filename' => 'Kassenbeleg_' . ($receipt['kasse_id'] ?? '') . '_' . $receipt['bon_nr'] . '.pdf',
        'mime'     => 'application/pdf',
        'data'     => base64_encode(_tse_receiptPdf($receipt)),
    ]);
}

/**
 * Tagesabschluss der Kasse: fasst alle Vorgänge seit dem letzten Abschluss
 * zusammen und hält den gezählten Bestand mit Zählprotokoll fest.
 *
 * @param int    $data['cash_register_id'] Kassakonto-ID (= chart.id)
 * @param float  $data['counted_balance']  gezählter Bestand (optional)
 * @param array  $data['counts']           Zählprotokoll [{value, count}] (optional)
 * @param string $data['note']             Bemerkung, z. B. Grund einer Differenz (optional)
 * @testdata {"cash_register_id": 1, "counted_balance": 150.00, "counts": [{"value": 50, "count": 3}], "note": ""}
 */
function closeCashDay($data) {
    $db = DbhCompany::begin();

    $chartId = intval($data['cash_register_id'] ?? 0);
    if ($chartId <= 0) { resultInfo(false, 'VALIDATION_ERROR', 'Kassenbuch-ID fehlt'); return; }

    // Erst alles absichern, was noch offen ist — der Abschluss muss es enthalten
    tseSync($db, mitarbeiterId($data));

    $counted = $data['counted_balance'] ?? null;
    $row = $db->getOne("SELECT tse_close_day(:p::jsonb) AS closing", ['p' => json_encode([
        'chart_id'        => $chartId,
        'counted_balance' => ($counted === null || $counted === '') ? null : round(floatval($counted), 2),
        'counts'          => is_array($data['counts'] ?? null) ? array_values($data['counts']) : [],
        'note'            => (string)($data['note'] ?? ''),
        'employee_id'     => mitarbeiterId($data),
    ])]);

    resultInfo(true, '', ['closing' => json_decode($row['closing'] ?? 'null', true)]);
}

/**
 * Tagesabschlüsse einer Kasse, jüngster zuerst.
 *
 * @param int $data['cash_register_id'] Kassakonto-ID (= chart.id)
 * @testdata {"cash_register_id": 1}
 */
function getCashClosings($data) {
    $db = DbhCompany::begin();
    $row = $db->getOne("SELECT tse_closings_list(:cid) AS closings",
        ['cid' => intval($data['cash_register_id'] ?? 0)]);
    resultInfo(true, '', ['closings' => json_decode($row['closings'] ?? '[]', true)]);
}

/**
 * Tagesabschluss (Z-Bericht) als PDF.
 *
 * @param int $data['id'] tse_closings.id
 * @testdata {"id": 1}
 */
function getCashClosingPdf($data) {
    $db = DbhCompany::begin();
    $row = $db->getOne("SELECT tse_closing_report(:id) AS closing", ['id' => intval($data['id'] ?? 0)]);
    $closing = json_decode($row['closing'] ?? 'null', true);
    if (!$closing) { resultInfo(false, 'NOT_FOUND', 'Tagesabschluss nicht gefunden'); return; }

    resultInfo(true, '', [
        'filename' => 'Tagesabschluss_' . ($closing['chart_accno'] ?? '') . '_' . $closing['z_nr'] . '.pdf',
        'mime'     => 'application/pdf',
        'data'     => base64_encode(_tse_closingPdf($closing)),
    ]);
}

/**
 * DSFinV-K-Export (ZIP) der Tagesabschlüsse eines Zeitraums für Kassen-Nachschau
 * und Betriebsprüfung. Enthält nur abgeschlossene Tage.
 *
 * @param int    $data['cash_register_id'] Kassakonto-ID (optional, sonst alle Kassen)
 * @param string $data['from_date']        Von-Datum (optional)
 * @param string $data['to_date']          Bis-Datum (optional)
 * @testdata {"cash_register_id": 1, "from_date": "2026-01-01", "to_date": "2026-12-31"}
 */
function getDsfinvkExport($data) {
    $db = DbhCompany::begin();

    $version = json_decode((string)@file_get_contents(__DIR__.'/../../../version.json'), true)['version'] ?? '';
    $row = $db->getOne(
        "SELECT tse_dsfinvk(:cid, :from::date, :to::date, :version) AS files,
                (SELECT company FROM defaults LIMIT 1) AS company",
        [
            'cid'     => intval($data['cash_register_id'] ?? 0) ?: null,
            'from'    => !empty($data['from_date']) ? $data['from_date'] : null,
            'to'      => !empty($data['to_date'])   ? $data['to_date']   : null,
            'version' => (string)$version,
        ]
    );
    $files = json_decode($row['files'] ?? '{}', true) ?: [];
    if (empty($files['cashpointclosing.csv'])) {
        resultInfo(false, 'NO_CLOSINGS', 'Im gewählten Zeitraum gibt es keinen Tagesabschluss.');
        return;
    }

    $zipDatei = _tse_dsfinvkZip($files, $row['company'] ?? '');
    $inhalt = file_get_contents($zipDatei);
    @unlink($zipDatei);

    resultInfo(true, '', [
        'filename' => 'DSFinV-K_' . date('Y-m-d') . '.zip',
        'mime'     => 'application/zip',
        'data'     => base64_encode($inhalt),
        'closings' => count($files['cashpointclosing.csv']),
    ]);
}
