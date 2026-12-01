<?php
// backend/api/shop/lib/voucher.php
//
// Gutscheine aus dem Shop: ein Artikel wird zum Gutschein durch den Eintrag
// „gutschein“ in seinen Zusatzdaten (parts_ext.hugoshop_extra):
//
//   {"gutschein": {"wert": 110, "vorlage": "gutscheinkarte-100.pdf",
//                  "felder": {"nummer": [128, 60], "datum": [128, 76.5]},
//                  "schrift": 13}}
//
//   wert      Betrag, für den der Gutschein eingelöst wird (kann über dem
//             Kaufpreis liegen)
//   vorlage   PDF mit dem fertigen Gutschein, eine Seite, im Datenverzeichnis
//             des Mandanten unter voucher/. Wie der Gutschein aussieht,
//             bestimmt allein diese Datei
//   felder    wohin Gutscheinnummer und Ausstellungsdatum gedruckt werden:
//             x und y in mm ab der linken oberen Ecke, y ist die Grundlinie.
//             Ein Feld ohne Angabe wird nicht gedruckt
//   schrift   Schriftgröße in Punkt (Vorgabe 12)
//
// Sobald die Zahlung eingegangen ist (PayPal gebucht), geht je gekauftem
// Stück ein PDF per Mail an den Käufer. Die Gutscheinnummer ist die
// Rechnungsnummer mit laufender Nummer („4711-1“): daran findet die
// Werkstatt beim Einlösen die Rechnung wieder. Bei Kauf auf Rechnung geht
// nichts automatisch — der Gutschein folgt nach dem Zahlungseingang.

/**
 * Gutscheine einer Rechnung: je gekauftem Stück eine Zeile
 *
 * @param object $db Company-Datenbankverbindung
 * @param int $arId Rechnung
 * @return array nummer, description, wert, vorlage, felder, schrift
 */
function shopVoucherList($db, int $arId): array {
    $zeilen = $db->getAll(
        "SELECT ar.invnumber || '-' || row_number() OVER (ORDER BY i.position, i.id, n) AS nummer,
                i.description,
                pe.hugoshop_extra -> 'gutschein' ->> 'wert'    AS wert,
                pe.hugoshop_extra -> 'gutschein' ->> 'vorlage' AS vorlage,
                pe.hugoshop_extra -> 'gutschein' ->  'felder'  AS felder,
                pe.hugoshop_extra -> 'gutschein' ->> 'schrift' AS schrift
           FROM invoice i
           JOIN ar ON ar.id = i.trans_id
           JOIN parts_ext pe ON pe.parts_id = i.parts_id
          CROSS JOIN LATERAL generate_series(1, LEAST(GREATEST(CAST(TRUNC(i.qty) AS integer), 0), 50)) AS n
          WHERE i.trans_id = :ar_id
            AND jsonb_typeof(pe.hugoshop_extra -> 'gutschein') = 'object'
          ORDER BY i.position, i.id, n",
        [':ar_id' => $arId]
    ) ?: [];

    return array_map(fn(array $z) => [
        'nummer'      => (string)$z['nummer'],
        'description' => (string)$z['description'],
        'wert'        => (float)($z['wert'] ?? 0),
        'vorlage'     => basename((string)($z['vorlage'] ?? '')),
        'felder'      => json_decode((string)($z['felder'] ?? ''), true) ?: [],
        'schrift'     => (float)($z['schrift'] ?? 0) ?: 12.0,
    ], $zeilen);
}

/**
 * Verzeichnis der Gutscheinvorlagen des Mandanten
 *
 * @return string
 */
function shopVoucherDir(): string {
    return fmDataDir().'/voucher';
}

/**
 * Druckt Nummer und Datum in die Vorlage
 *
 * @param array $gutschein Zeile aus shopVoucherList()
 * @param string $datum Ausstellungsdatum, wie es gedruckt wird
 * @return string PDF
 * @throws ApiError VOUCHER_TEMPLATE_MISSING
 */
function shopVoucherPdf(array $gutschein, string $datum): string {
    require_once __DIR__.'/../../../vendor/autoload.php';

    $vorlage = shopVoucherDir().'/'.$gutschein['vorlage'];
    if ('' === $gutschein['vorlage'] || !is_file($vorlage)) {
        throw new ApiError('VOUCHER_TEMPLATE_MISSING', 'Gutscheinvorlage fehlt: '.$gutschein['vorlage']);
    }

    $pdf = new \setasign\Fpdi\Fpdi();
    $pdf->setSourceFile($vorlage);
    $seite = $pdf->importPage(1);
    $mass = $pdf->getTemplateSize($seite);
    $pdf->SetAutoPageBreak(false);
    $pdf->AddPage($mass['width'] > $mass['height'] ? 'L' : 'P', [$mass['width'], $mass['height']]);
    $pdf->useTemplate($seite, 0, 0, $mass['width'], $mass['height']);
    $pdf->SetFont('Helvetica', 'B', $gutschein['schrift']);
    $pdf->SetTextColor(47, 51, 49);

    foreach (['nummer' => $gutschein['nummer'], 'datum' => $datum] as $feld => $text) {
        $ort = $gutschein['felder'][$feld] ?? null;
        if (!is_array($ort) || 2 !== count($ort)) {
            continue;
        }
        // Die Standardschriften von FPDF kennen nur Windows-1252
        $pdf->Text((float)$ort[0], (float)$ort[1], (string)iconv('UTF-8', 'Windows-1252//TRANSLIT', $text));
    }
    return $pdf->Output('S');
}

/**
 * Schickt die Gutscheine einer bezahlten Rechnung an den Käufer
 *
 * Der Aufrufer ruft nur bei eingegangener Zahlung. Wirft nicht: die
 * Bestellung steht, ein Fehler hier darf sie nicht scheitern lassen. Was
 * schiefging, steht im Protokoll — dann schickt die Werkstatt den Gutschein
 * von Hand.
 *
 * @param object $db Company-Datenbankverbindung
 * @param int $arId Rechnung
 * @return int Zahl der verschickten Gutscheine, 0 = keine oder nicht versendet
 */
function shopSendVoucherMail($db, int $arId): int {
    try {
        $gutscheine = shopVoucherList($db, $arId);
        if (!$gutscheine) {
            return 0;
        }
        $rechnung = $db->getOne(
            "SELECT ar.invnumber, c.name, COALESCE(c.email, '') AS email,
                    (SELECT name FROM currencies WHERE id = ar.currency_id) AS currency,
                    (SELECT al.channel_id FROM ar_link_hugoshop al WHERE al.ar_id = ar.id LIMIT 1) AS kanal
               FROM ar JOIN customer c ON c.id = ar.customer_id
              WHERE ar.id = :ar_id",
            [':ar_id' => $arId]
        );
        if (!$rechnung || '' === trim((string)$rechnung['email'])) {
            writeLog('[SHOP] Gutschein zu Rechnung '.$arId.' nicht versendet: keine E-Mail-Adresse', true, DLOG_WRN);
            return 0;
        }

        $datum = date('d.m.Y');
        $anhaenge = [];
        foreach ($gutscheine as $gutschein) {
            $anhaenge[] = [
                'filename'     => 'Gutschein_'.$gutschein['nummer'].'.pdf',
                'content_type' => 'application/pdf',
                'content'      => shopVoucherPdf($gutschein, $datum),
            ];
        }

        $kanal = (int)($rechnung['kanal'] ?? 0);
        $mailer = portalMailer($db);
        $html = portalMailTemplate('voucher.de', [
            'name'       => $rechnung['name'],
            'invnumber'  => $rechnung['invnumber'],
            'currency'   => $rechnung['currency'],
            'gutscheine' => $gutscheine,
            'signatur'   => websiteValue($db, shopWebsiteOfChannel($db, $kanal), 'base_url'),
        ]);
        $mailer['client']->send(
            $mailer['from'], $mailer['from_name'],
            [$rechnung['email']],
            1 === count($gutscheine) ? 'Ihr Gutschein '.$gutscheine[0]['nummer'] : 'Ihre Gutscheine zur Rechnung '.$rechnung['invnumber'],
            $html, '', [], [], $anhaenge
        );
        writeLog('[SHOP] '.count($gutscheine).' Gutschein(e) zu Rechnung '.$rechnung['invnumber'].' versendet', true, DLOG_INFO);
        return count($gutscheine);
    } catch (Throwable $e) {
        writeLog('[SHOP] Gutschein zu Rechnung '.$arId.' nicht versendet: '.$e->getMessage(), true, DLOG_ERR);
        return 0;
    }
}
