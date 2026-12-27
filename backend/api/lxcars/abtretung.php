<?php
// backend/api/lxcars/abtretung.php
//
// Abtretungserklärung von Schadenersatzansprüchen (Unfallschaden): der Knopf im
// Auftrag zeigt die Abtretungserklärungen des Fahrzeugs, fragt die Unfalldaten
// ab, speichert sie am Fahrzeug (car_abtretungen_lxcars, ein Eintrag je
// Unfall) und erzeugt das fertig ausgefüllte Formular über LaTeX. Kunde,
// Fahrzeug und Werkstatt kommen aus dem Auftrag bzw. dem Druckvorlagensatz
// der Firma.
//
// Jeder Aufruf fragt vor seiner eigentlichen Abfrage einmal existingTables():
// die Tabelle kommt erst mit dem Upstall, und eine Abfrage, die eine fehlende
// Tabelle nennt, scheitert schon beim Parsen.

require_once __DIR__ . '/../lib/mitarbeiter.php';
require_once __DIR__ . '/../print/template_engine.php';
require_once __DIR__ . '/../print/print.php';

// Mitgelieferte Vorlage; eine abtretungserklaerung.tex im Druckvorlagensatz
// der Firma hat Vorrang (eigener Wortlaut).
define('ABTRETUNG_VORLAGE', 'abtretungserklaerung.tex');
define('ABTRETUNG_VORLAGE_STANDARD', PRINT_MASTER_BASE . '/lxcars/standard/' . ABTRETUNG_VORLAGE);

// Textfelder einer Abtretungserklärung mit ihrer Höchstlänge
define('ABTRETUNG_TEXTFELDER', [
    'unfallort'           => 200,
    'unfallgegner'        => 200,
    'kennzeichen_gegner'  => 20,
    'versicherung'        => 200,
    'versicherungsnummer' => 60,
    'schadennummer'       => 60,
    'gutachtennummer'     => 60,
]);

/**
 * Prüft die Tabellen der Erweiterung und liefert den Ausdruck für das Gutachten.
 *
 * car_abtretungen_lxcars und gutachten_pruefung_lxcars kommen mit dem Upstall
 * der Erweiterung. Fehlt die erste (Schema noch nicht eingespielt), wird nur
 * gedruckt und nichts gespeichert; fehlt die zweite, gibt es keine
 * Vorbelegung aus dem Gutachten — die Abfragen bleiben dieselben.
 *
 * @return array ['tabelle' => bool, 'gutachten' => SQL]
 */
function _abtretungQuellen($db): array {
    $da = existingTables($db, ['car_abtretungen_lxcars', 'gutachten_pruefung_lxcars', 'oe_ext']);

    // Ohne oe_ext ist das LxCars-Schema nicht eingespielt
    if (!in_array('oe_ext', $da, true)) {
        throw new ApiError('LXCARS_INACTIVE', 'Die Erweiterung LxCars ist für diese Firma nicht eingerichtet');
    }

    // Jüngstes importiertes Gutachten des Auftrags: Schadentag, Versicherung,
    // Schadennummer und Gutachtennummer hat die KI schon ausgelesen
    $gutachten = in_array('gutachten_pruefung_lxcars', $da, true)
        ? "SELECT p.oe_id,
                  CASE WHEN p.extracted->'appraisal'->>'damage_date' ~ '^\\d{4}-\\d{2}-\\d{2}$'
                       THEN (p.extracted->'appraisal'->>'damage_date')::date END AS unfalltag,
                  NULLIF(p.extracted->'appraisal'->>'insurer', '')      AS versicherung,
                  NULLIF(p.extracted->'appraisal'->>'claim_number', '') AS schadennummer,
                  NULLIF(p.extracted->'appraisal'->>'number', '')       AS gutachtennummer
             FROM gutachten_pruefung_lxcars p
            WHERE p.oe_id = o.id
            ORDER BY p.id DESC
            LIMIT 1"
        : "SELECT NULL::integer AS oe_id, NULL::date AS unfalltag, NULL::text AS versicherung,
                  NULL::text AS schadennummer, NULL::text AS gutachtennummer
            WHERE false";

    return ['tabelle' => in_array('car_abtretungen_lxcars', $da, true), 'gutachten' => $gutachten];
}

/**
 * Lädt für den Dialog „Abtretungserklärung“ alles zu einem Auftrag: die
 * Abtretungserklärungen seines Fahrzeugs (neueste zuerst) und den Vorschlag
 * für eine neue.
 *
 * Jeder Eintrag nennt Auftrag und Kunde, für die er angelegt wurde;
 * anderer_kunde markiert Einträge eines früheren Halters.
 *
 * Der Vorschlag belegt Unfalltag, Versicherung, Schadennummer und
 * Gutachtennummer aus dem importierten Gutachten des Auftrags vor;
 * „vorsteuerabzugsberechtigt“ richtet sich danach, ob beim Kunden eine
 * USt-IdNr. hinterlegt ist.
 *
 * Gespeichert wird je Fahrzeug. speicherbar ist false, wenn der Auftrag kein
 * Fahrzeug hat (hinweis 'kein_fahrzeug') oder die Tabelle noch fehlt (hinweis
 * 'schema_fehlt') — dann lässt sich das Formular trotzdem erzeugen.
 *
 * @param int $data['oe_id'] ID des Auftrags
 * @testdata {"oe_id": 1}
 */
function getAbtretungserklaerungen($data) {
    permit('sales_order_edit');

    $oe_id = intval($data['oe_id'] ?? 0);
    if (!$oe_id) {
        throw new ApiError('VALIDATION_ERROR', 'oe_id erforderlich');
    }

    $db = DbhCompany::begin();
    $quellen = _abtretungQuellen($db);

    $liste = $quellen['tabelle']
        ? "COALESCE((
               SELECT json_agg(l ORDER BY l.itime DESC, l.id DESC)
                 FROM (
                       SELECT a.id,
                              a.oe_id,
                              COALESCE(ao.ordnumber, '')                       AS ordnumber,
                              COALESCE(ac.name, '')                            AS customer_name,
                              -- Halterwechsel: der Eintrag stammt aus einem Auftrag eines anderen Kunden
                              (ao.id IS NOT NULL AND ao.customer_id IS DISTINCT FROM o.customer_id) AS anderer_kunde,
                              COALESCE(to_char(a.unfalltag, 'YYYY-MM-DD'), '') AS unfalltag,
                              COALESCE(a.unfallort, '')                        AS unfallort,
                              COALESCE(a.unfallgegner, '')                     AS unfallgegner,
                              COALESCE(a.kennzeichen_gegner, '')               AS kennzeichen_gegner,
                              COALESCE(a.versicherung, '')                     AS versicherung,
                              COALESCE(a.versicherungsnummer, '')              AS versicherungsnummer,
                              COALESCE(a.schadennummer, '')                    AS schadennummer,
                              COALESCE(a.gutachtennummer, '')                  AS gutachtennummer,
                              COALESCE(a.vorsteuerabzug, false)                AS vorsteuerabzug,
                              COALESCE(em.name, '')                            AS employee_name,
                              a.itime,
                              a.mtime
                         FROM car_abtretungen_lxcars a
                         LEFT JOIN oe ao       ON ao.id = a.oe_id
                         LEFT JOIN customer ac ON ac.id = ao.customer_id
                         LEFT JOIN employee em ON em.id = a.employee_id
                        WHERE a.c_id = x.c_id
                      ) l
           ), '[]'::json)"
        : "'[]'::json";

    $row = $db->getOne("
        SELECT
            o.id                   AS oe_id,
            x.c_id,
            COALESCE(car.c_ln, '') AS kennzeichen,
            json_build_object(
                'unfalltag',       COALESCE(to_char(g.unfalltag, 'YYYY-MM-DD'), ''),
                'versicherung',    COALESCE(g.versicherung, ''),
                'schadennummer',   COALESCE(g.schadennummer, ''),
                'gutachtennummer', COALESCE(g.gutachtennummer, ''),
                'vorsteuerabzug',  NULLIF(trim(c.ustid), '') IS NOT NULL,
                'aus_gutachten',   g.oe_id IS NOT NULL
            ) AS vorschlag,
            {$liste} AS car_abtretungen_lxcars
        FROM oe o
        JOIN customer c ON c.id = o.customer_id
        LEFT JOIN oe_ext x ON x.oe_id = o.id
        LEFT JOIN cars_lxcars car ON car.c_id = x.c_id
        LEFT JOIN LATERAL ({$quellen['gutachten']}) g ON true
        WHERE o.id = :oe_id
    ", [':oe_id' => $oe_id]);

    if (!$row) {
        throw new ApiError('DATA_NOT_FOUND', 'Auftrag nicht gefunden');
    }

    $hinweis = !$quellen['tabelle'] ? 'schema_fehlt' : (empty($row['c_id']) ? 'kein_fahrzeug' : '');

    resultInfo(true, 'OK', [
        'oe_id'                  => $row['oe_id'],
        'c_id'                   => $row['c_id'],
        'kennzeichen'            => $row['kennzeichen'],
        'speicherbar'            => $hinweis === '',
        'hinweis'                => $hinweis,
        'vorschlag'              => json_decode($row['vorschlag'], true),
        'car_abtretungen_lxcars' => json_decode($row['car_abtretungen_lxcars'], true),
    ]);
}

/**
 * Speichert eine Abtretungserklärung am Fahrzeug des Auftrags und erzeugt das
 * ausgefüllte Formular als PDF.
 *
 * Mit id wird der vorhandene Eintrag des Fahrzeugs geändert, ohne id (oder
 * wenn es den Eintrag bei diesem Fahrzeug nicht mehr gibt) ein neuer
 * angelegt. Hat der Auftrag kein Fahrzeug, wird nur gedruckt.
 *
 * Mit nur_speichern entfällt die Ausgabe, die Antwort nennt nur die ID des
 * Eintrags. Scheitert sonst erst die Ausgabe, sind die Angaben schon
 * gespeichert: die Antwort trägt dann neben dem Fehlercode die ID des
 * Eintrags (payload.id).
 *
 * Mit printerId geht das Formular direkt an den Drucker, sonst kommt das PDF
 * zurück: als Rohdaten bei content-type application/pdf, andernfalls Base64
 * im JSON. Leere Felder bleiben im Formular zum Ausfüllen von Hand frei.
 *
 * @param int    $data['oe_id'] ID des Auftrags
 * @param int    $data['id'] Optional: ID der Abtretungserklärung, die geändert wird
 * @param array  $data['car_abtretungen_lxcars'] {unfalltag (YYYY-MM-DD), unfallort, unfallgegner, kennzeichen_gegner, versicherung, versicherungsnummer, schadennummer, gutachtennummer, vorsteuerabzug}
 * @param bool   $data['nur_speichern'] Optional: nur speichern, kein Formular erzeugen
 * @param int    $data['printerId'] Optional: Drucker aus der printers-Tabelle, dann wird gedruckt statt PDF geliefert
 * @param string $data['content-type'] Optional: 'application/pdf' für Binärausgabe
 * @testdata {"oe_id": 1, "car_abtretungen_lxcars": {"unfalltag": "2026-12-02", "unfallort": "Strausberg", "unfallgegner": "Max Muster", "kennzeichen_gegner": "B-MM 123", "versicherung": "Muster Versicherung", "versicherungsnummer": "300/123456", "schadennummer": "SN-4711", "gutachtennummer": "G-1", "vorsteuerabzug": false}}
 */
function createAbtretungserklaerung($data) {
    permit('sales_order_edit');

    $oe_id = intval($data['oe_id'] ?? 0);
    if (!$oe_id) {
        throw new ApiError('VALIDATION_ERROR', 'oe_id erforderlich');
    }
    $gewaehlt     = intval($data['id'] ?? 0);
    $printerId    = intval($data['printerId'] ?? 0);
    $isPdfRequest = ($data['content-type'] ?? '') === 'application/pdf';
    $nur_speichern = !empty($data['nur_speichern']);

    $eingabe = is_array($data['car_abtretungen_lxcars'] ?? null) ? $data['car_abtretungen_lxcars'] : [];

    // Leer ist erlaubt (Feld bleibt zum Ausfüllen frei), ein unlesbares Datum
    // nicht — es würde sonst ein gespeichertes still überschreiben
    $unfalltag = trim((string)($eingabe['unfalltag'] ?? ''));
    if ($unfalltag !== ''
        && (!preg_match('/^(\d{4})-(\d{2})-(\d{2})$/', $unfalltag, $m) || !checkdate((int)$m[2], (int)$m[3], (int)$m[1]))) {
        throw new ApiError('VALIDATION_ERROR', 'unfalltag muss ein Datum im Format JJJJ-MM-TT sein');
    }

    $params = [
        ':oe_id'          => $oe_id,
        ':id'             => $gewaehlt ?: null,
        ':unfalltag'      => $unfalltag,
        ':vorsteuerabzug' => !empty($eingabe['vorsteuerabzug']) ? 'true' : 'false',
        ':printer_id'     => $printerId,
    ];
    foreach (ABTRETUNG_TEXTFELDER as $feld => $laenge) {
        $params[':' . $feld] = mb_substr(trim((string)($eingabe[$feld] ?? '')), 0, $laenge);
    }

    $db = DbhCompany::begin();
    $quellen = _abtretungQuellen($db);

    // Speichern und Druckdaten in einer Abfrage. Gespeichert wird am Fahrzeug
    // des Auftrags: der gewählte Eintrag wird geändert, sonst entsteht ein
    // neuer. Fehlt die Tabelle noch (Schema nicht eingespielt) oder hat der
    // Auftrag kein Fahrzeug, wird nur gedruckt.
    $speichern   = '';
    $gespeichert = 'NULL::integer';
    if ($quellen['tabelle']) {
        $params[':employee_id'] = mitarbeiterId($data);
        $speichern = ",
        geaendert AS (
            UPDATE car_abtretungen_lxcars a SET
                   unfalltag           = e.unfalltag,
                   unfallort           = e.unfallort,
                   unfallgegner        = e.unfallgegner,
                   kennzeichen_gegner  = e.kennzeichen_gegner,
                   versicherung        = e.versicherung,
                   versicherungsnummer = e.versicherungsnummer,
                   schadennummer       = e.schadennummer,
                   gutachtennummer     = e.gutachtennummer,
                   vorsteuerabzug      = e.vorsteuerabzug,
                   mtime               = now()
              FROM eingabe e
             WHERE a.id = e.id
               AND a.c_id = e.c_id
            RETURNING a.id
        ),
        angelegt AS (
            INSERT INTO car_abtretungen_lxcars
                   (c_id, oe_id, unfalltag, unfallort, unfallgegner, kennzeichen_gegner, versicherung,
                    versicherungsnummer, schadennummer, gutachtennummer, vorsteuerabzug, employee_id)
            SELECT e.c_id, e.oe_id, e.unfalltag, e.unfallort, e.unfallgegner, e.kennzeichen_gegner, e.versicherung,
                   e.versicherungsnummer, e.schadennummer, e.gutachtennummer, e.vorsteuerabzug,
                   CAST(:employee_id AS integer)
              FROM eingabe e
             WHERE e.c_id IS NOT NULL
               AND NOT EXISTS (SELECT 1 FROM geaendert)
            RETURNING id
        )";
        $gespeichert = '(SELECT id FROM geaendert UNION ALL SELECT id FROM angelegt LIMIT 1)';
    }

    $row = $db->getOne("
        WITH roh AS (
            SELECT CAST(:oe_id AS integer)                            AS oe_id,
                   CAST(:id AS integer)                               AS id,
                   CAST(NULLIF(CAST(:unfalltag AS text), '') AS date) AS unfalltag,
                   CAST(:unfallort AS text)                           AS unfallort,
                   CAST(:unfallgegner AS text)                        AS unfallgegner,
                   CAST(:kennzeichen_gegner AS text)                  AS kennzeichen_gegner,
                   CAST(:versicherung AS text)                        AS versicherung,
                   CAST(:versicherungsnummer AS text)                 AS versicherungsnummer,
                   CAST(:schadennummer AS text)                       AS schadennummer,
                   CAST(:gutachtennummer AS text)                     AS gutachtennummer,
                   CAST(:vorsteuerabzug AS boolean)                   AS vorsteuerabzug,
                   CAST(:printer_id AS integer)                       AS printer_id
        ),
        -- Eingabe samt Fahrzeug des Auftrags. Ohne Auftrag mit Kunde keine
        -- Zeile — dann speichern auch die folgenden Schritte nichts.
        eingabe AS (
            SELECT r.*, x.c_id
              FROM roh r
              JOIN oe o ON o.id = r.oe_id
              JOIN customer c ON c.id = o.customer_id
              LEFT JOIN oe_ext x ON x.oe_id = o.id
        ){$speichern}
        SELECT
            {$gespeichert} AS id,
            o.ordnumber,
            c.name,
            COALESCE(c.street, '')  AS street,
            COALESCE(c.zipcode, '') AS zipcode,
            COALESCE(c.city, '')    AS city,
            COALESCE(c.phone, '')   AS customer_phone,
            COALESCE(to_char(e.unfalltag, 'DD.MM.YYYY'), '') AS unfalltag,
            e.unfallort,
            e.unfallgegner,
            e.kennzeichen_gegner,
            e.versicherung,
            e.versicherungsnummer,
            e.schadennummer,
            e.gutachtennummer,
            e.vorsteuerabzug,
            COALESCE(car.c_ln, '') AS kennzeichen,
            -- Hersteller und Typ wie überall in LxCars: KBA-Stammdaten, sonst die Angaben am Fahrzeug
            trim(regexp_replace(concat_ws(' ',
                COALESCE(NULLIF(trim(k.marke), ''), NULLIF(trim(k.hersteller), ''), NULLIF(trim(car.c_m), '')),
                COALESCE(NULLIF(trim(k.d3), ''), NULLIF(trim(k.name), ''), NULLIF(trim(car.c_mt), ''))
            ), '\\s+', ' ', 'g')) AS fahrzeugtyp,
            to_char(current_date, 'DD.MM.YYYY') AS datum,
            COALESCE((SELECT to_jsonb(d)->>'address_city' FROM defaults d LIMIT 1), '') AS ort,
            COALESCE((SELECT value FROM defaults_oserp WHERE key = 'company_name'), '') AS employee_company,
            p.printer_command,
            p.printer_description
        FROM eingabe e
        JOIN oe o ON o.id = e.oe_id
        JOIN customer c ON c.id = o.customer_id
        LEFT JOIN cars_lxcars car ON car.c_id = e.c_id
        LEFT JOIN kba_lxcars k ON k.id = car.kba_id
        LEFT JOIN printers p ON p.id = e.printer_id
    ", $params);

    if (!$row) {
        throw new ApiError('DATA_NOT_FOUND', 'Auftrag nicht gefunden');
    }
    $id = $row['id'] !== null ? intval($row['id']) : null;
    unset($row['id']);

    // Nur speichern: kein Formular. Ohne Fahrzeug oder ohne Tabelle gibt es
    // nichts zu speichern — das ist hier ein Fehler, kein stiller Erfolg.
    if ($nur_speichern) {
        if ($id === null) {
            throw new ApiError('NOT_SAVED', 'Die Angaben lassen sich nicht speichern: am Auftrag hängt kein Fahrzeug oder das Datenbank-Update steht aus');
        }
        // Immer JSON, auch wenn die Anfrage ein PDF verlangt hat
        header('Content-Type: application/json');
        resultInfo(true, 'SAVED', ['id' => $id]);
        return;
    }

    // Die Angaben sind jetzt gespeichert. Scheitert die Ausgabe (Vorlage,
    // LaTeX, Drucker — oder irgendetwas Unerwartetes), geht die ID des
    // Eintrags mit der Fehlermeldung zurück: der nächste Versuch ändert dann
    // diesen Eintrag, statt einen weiteren anzulegen.
    try {
        _abtretungAusgeben($db, $row, $id, $printerId, $isPdfRequest);
    } catch (\Throwable $e) {
        $bekannt = $e instanceof ApiError;
        if (!$bekannt) {
            debugLog('Abtretungserklärung: ' . $e->getMessage() . ' in ' . basename($e->getFile()) . ':' . $e->getLine(), DLOG_ERR);
        }
        header('Content-Type: application/json');
        resultInfo(false, $bekannt ? $e->getId() : 'API_INTERNAL_ERROR', ['id' => $id, 'message' => $e->getMessage()]);
    }
}

/**
 * Setzt das Formular über LaTeX und gibt es aus: an den Drucker, als
 * PDF-Rohdaten oder Base64 im JSON.
 *
 * @param array    $row          Druckdaten aus createAbtretungserklaerung (Vorlagenvariablen, printer_command, printer_description)
 * @param int|null $id           ID des gespeicherten Eintrags, null wenn nicht gespeichert wurde
 * @param int      $printerId    Drucker oder 0
 * @param bool     $isPdfRequest PDF-Rohdaten statt JSON
 * @throws ApiError PRINTER_ERROR, TEMPLATE_ERROR, PDF_ERROR, PRINT_ERROR
 */
function _abtretungAusgeben($db, array $row, ?int $id, int $printerId, bool $isPdfRequest): void {
    if ($printerId && empty($row['printer_command'])) {
        throw new ApiError('PRINTER_ERROR', 'Drucker nicht gefunden oder kein Druckbefehl hinterlegt');
    }

    // Briefkopf, Logo und Firmenangaben kommen aus dem Druckvorlagensatz der
    // Firma. Bringt der Satz das Grundgerüst nicht mit, gilt der Standardsatz.
    $templateDir = getTemplateDir(getTemplateSet($db));
    if (!is_file($templateDir . '/inheaders.tex') || !is_file($templateDir . '/insettings.tex')) {
        $templateDir = PRINT_MASTER_BASE . '/Standard';
    }
    $vorlage = is_file($templateDir . '/' . ABTRETUNG_VORLAGE)
        ? $templateDir . '/' . ABTRETUNG_VORLAGE
        : ABTRETUNG_VORLAGE_STANDARD;
    $inhalt = @file_get_contents($vorlage);
    if ($inhalt === false) {
        throw new ApiError('TEMPLATE_ERROR', 'Vorlage ' . ABTRETUNG_VORLAGE . ' nicht gefunden');
    }

    $printer_command     = $row['printer_command'];
    $printer_description = $row['printer_description'];
    unset($row['printer_command'], $row['printer_description']);

    $engine = new LaTeXTemplateEngine($templateDir);
    $engine->setVariables(array_merge($row, [
        'language_code'  => 'DE',
        'currency'       => 'EUR',
        'media'          => 'printer',
        'vorsteuerabzug' => !empty($row['vorsteuerabzug']) ? '1' : '',
    ]));

    $latex   = $engine->parseString($inhalt);
    $pdfPath = $latex === false ? false : $engine->compile($latex);
    if ($pdfPath === false) {
        debugLog('Abtretungserklärung: ' . $engine->getError(), DLOG_ERR);
        throw new ApiError('PDF_ERROR', 'LaTeX-Kompilierung fehlgeschlagen');
    }

    $filename = 'Abtretungserklaerung_' . preg_replace('/[^A-Za-z0-9_-]/', '', (string)$row['ordnumber']) . '.pdf';

    // Direkt an den Drucker
    if ($printerId) {
        $output = [];
        $returnCode = 0;
        exec(sprintf('%s %s 2>&1', $printer_command, escapeshellarg($pdfPath)), $output, $returnCode);
        $engine->cleanup($pdfPath);
        if ($returnCode !== 0) {
            throw new ApiError('PRINT_ERROR', 'Druckbefehl fehlgeschlagen: ' . implode("\n", $output));
        }
        // Die Druckbestätigung ist immer JSON, auch wenn die Anfrage ein PDF verlangt hat
        header('Content-Type: application/json');
        resultInfo(true, 'PRINTED', ['id' => $id, 'printer' => $printer_description, 'filename' => $filename]);
        return;
    }

    $pdfContent = file_get_contents($pdfPath);
    $engine->cleanup($pdfPath);

    if ($isPdfRequest) {
        header('Content-Length: ' . strlen($pdfContent));
        header('Content-Disposition: inline; filename="' . $filename . '"');
        echo $pdfContent;
    } else {
        resultInfo(true, 'OK', ['id' => $id, 'pdf' => base64_encode($pdfContent), 'filename' => $filename]);
    }
}

/**
 * Löscht eine Abtretungserklärung des Fahrzeugs, das am Auftrag hängt.
 *
 * Der Auftrag gehört in den Aufruf, damit nur Einträge des gerade geöffneten
 * Fahrzeugs gelöscht werden können.
 *
 * @param int $data['oe_id'] ID des Auftrags
 * @param int $data['id'] ID der Abtretungserklärung
 * @testdata {"oe_id": 1, "id": 1}
 */
function deleteAbtretungserklaerung($data) {
    permit('sales_order_edit');

    $oe_id = intval($data['oe_id'] ?? 0);
    $id    = intval($data['id'] ?? 0);
    if (!$oe_id || !$id) {
        throw new ApiError('VALIDATION_ERROR', 'oe_id und id erforderlich');
    }

    $db = DbhCompany::begin();
    if (!_abtretungQuellen($db)['tabelle']) {
        throw new ApiError('DATA_NOT_FOUND', 'Abtretungserklärung nicht gefunden');
    }

    $geloescht = $db->getOne("
        DELETE FROM car_abtretungen_lxcars a
         USING oe_ext x
         WHERE a.id = :id
           AND x.oe_id = :oe_id
           AND a.c_id = x.c_id
        RETURNING a.id
    ", [':id' => $id, ':oe_id' => $oe_id]);

    if (!$geloescht) {
        throw new ApiError('DATA_NOT_FOUND', 'Abtretungserklärung nicht gefunden');
    }

    resultInfo(true, 'DELETED', ['id' => intval($geloescht['id'])]);
}
