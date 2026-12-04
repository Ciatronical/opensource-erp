<?php
/**
 * Lieferantenimport: Artikel eines Lieferanten neu anlegen
 * ---------------------------------------------------------
 * Liest eine Artikeldatei (je Zeile ein JSON-Objekt) und legt die Artikel
 * darin vollständig für den Shop an: Stammdaten, Lieferantenzuordnung,
 * Versandangaben, Kanalzeile im HugoShop und Shop-Angaben. Die Arbeit
 * erledigt vendor_part_import_apply() (backend/upstall/shop/company_schema.sql,
 * Abschnitt LIEFERANTENIMPORT) — dort steht auch der Aufbau eines Artikels.
 *
 * Gegenstück zum Artikelabgleich (vendor-part-sync.php), der nur vorhandene
 * Artikel aktualisiert. Die Artikeldatei erzeugt die Aufbereitung im
 * Abrufprogramm (oserp-lieferanten-abruf, import/<lieferant>.mjs) aus der
 * Preisliste und der Webseite des Lieferanten.
 *
 * Aufruf:
 *   php backend/cli/vendor-part-import.php --db=<firmendatenbank>
 *       --vendor=<id | Lieferantennummer | Teil des Namens> --file=<artikel.jsonl>
 *       (--markup=<prozent> | --curve=<id der Preiskurve>) [--psych]
 *       [--delivery-days=<min>-<max> | --delivery-term=<id>] [--no-dropshipping]
 *       [--channel=<id>] [--buchungsgruppe=<id>] [--limit=<n>] [--commit]
 *
 * Ohne --commit ist es ein Probelauf: alles wird ausgeführt und geprüft, am
 * Ende aber zurückgenommen. Vorhandene Artikel (gleiche Artikelnummer) bleiben
 * unberührt; derselbe Aufruf lässt sich also wiederholen.
 *
 * Vorher die Bilder und Downloads einspielen, die die Artikel nennen:
 *   php tools/shop-media-import.php --db=<firmendatenbank> --images=<dir> --downloads=<dir>
 * Der Lauf meldet Dateien, die in der Medienbibliothek fehlen.
 *
 * Veröffentlicht wird nichts: nach dem Lauf im Shop „Alle veröffentlichen"
 * oder die Artikel einzeln. Preise und Verfügbarkeit hält danach der
 * Artikelabgleich des Lieferanten aktuell.
 */

if ('cli' !== PHP_SAPI) {
    fwrite(STDERR, "Nur auf der Kommandozeile.\n");
    exit(1);
}

require_once __DIR__.'/../api/config.php';
OserpConfig::init();
require_once __DIR__.'/../api/error.php';
require_once __DIR__.'/../api/logging.php';
require_once __DIR__.'/../api/database.php';

set_time_limit(0);

const VPI_BATCH_SIZE = 100;   // Artikel je Aufruf von vendor_part_import_apply()

$argumente = [];
foreach (array_slice($argv, 1) as $arg) {
    if (preg_match('/^--([a-z-]+)(?:=(.*))?$/', $arg, $treffer)) {
        $argumente[$treffer[1]] = $treffer[2] ?? true;
    }
}
$text = fn(string $name) => is_string($argumente[$name] ?? null) ? trim($argumente[$name]) : '';

$datenbank = $text('db');
$lieferant = $text('vendor');
$datei     = $text('file');
$schreiben = isset($argumente['commit']);
if ('' === $datenbank || '' === $lieferant || '' === $datei || ('' === $text('markup') && '' === $text('curve'))) {
    fwrite(STDERR, "Aufruf: php backend/cli/vendor-part-import.php --db=<firmendatenbank> --vendor=<id|nummer|name> --file=<artikel.jsonl>\n"
        ."        (--markup=<prozent> | --curve=<id>) [--psych] [--delivery-days=<min>-<max> | --delivery-term=<id>]\n"
        ."        [--no-dropshipping] [--channel=<id>] [--buchungsgruppe=<id>] [--limit=<n>] [--commit]\n"
        ."Ohne --commit Probelauf.\n");
    exit(1);
}
if (!is_file($datei) || !is_readable($datei)) {
    fwrite(STDERR, "Die Artikeldatei $datei ist nicht lesbar.\n");
    exit(1);
}

// ── Optionen für vendor_part_import_apply() ──

$optionen = ['dropshipping' => !isset($argumente['no-dropshipping']), 'psychological_prices' => isset($argumente['psych'])];
if ('' !== $text('markup')) {
    if (!is_numeric(str_replace(',', '.', $text('markup')))) {
        fwrite(STDERR, "--markup erwartet eine Zahl (Prozent).\n");
        exit(1);
    }
    $optionen['markup_percent'] = floatval(str_replace(',', '.', $text('markup')));
}
foreach (['curve' => 'markup_curve_id', 'delivery-term' => 'delivery_term_id', 'channel' => 'channel_id', 'buchungsgruppe' => 'buchungsgruppen_id'] as $name => $schluessel) {
    if ('' === $text($name)) continue;
    if (!ctype_digit($text($name))) {
        fwrite(STDERR, "--$name erwartet eine Kennung (Zahl).\n");
        exit(1);
    }
    $optionen[$schluessel] = intval($text($name));
}
if ('' !== $text('delivery-days')) {
    if (!preg_match('/^(\d{1,3})\s*[-–]\s*(\d{1,3})$/u', $text('delivery-days'), $tage) || intval($tage[1]) > intval($tage[2])) {
        fwrite(STDERR, "--delivery-days erwartet zwei Zahlen, etwa 5-10.\n");
        exit(1);
    }
    $optionen['delivery_days_min'] = intval($tage[1]);
    $optionen['delivery_days_max'] = intval($tage[2]);
}
$grenze = max(0, intval($argumente['limit'] ?? 0));

// ── Artikeldatei ──

$artikel = [];
$unlesbar = 0;
foreach (file($datei, FILE_IGNORE_NEW_LINES | FILE_SKIP_EMPTY_LINES) as $zeile) {
    $eintrag = json_decode($zeile, true);
    if (is_array($eintrag)) {
        $artikel[] = $eintrag;
    } else {
        $unlesbar++;
    }
}
if ($grenze > 0) {
    $artikel = array_slice($artikel, 0, $grenze);
}
if (!$artikel) {
    fwrite(STDERR, "Die Artikeldatei enthält keine Artikel.\n");
    exit(1);
}

// ── Verbindung zum Mandanten ──

try {
    $authPdo = new PDO(
        sprintf('pgsql:host=%s;port=%s;dbname=%s', DB_HOST, DB_PORT, DB_AUTH_NAME),
        DB_AUTH_USER, DB_AUTH_PASS,
        [PDO::ATTR_ERRMODE => PDO::ERRMODE_EXCEPTION]
    );
    $abfrage = $authPdo->prepare("SELECT dbhost, dbport, dbname, dbuser, dbpasswd FROM auth.clients WHERE dbname = :dbname ORDER BY id LIMIT 1");
    $abfrage->execute([':dbname' => $datenbank]);
    $mandant = $abfrage->fetch(PDO::FETCH_ASSOC);
    if (!$mandant) {
        fwrite(STDERR, "Kein Mandant mit der Datenbank $datenbank.\n");
        exit(1);
    }
    DbhCompany::begin(new PDO(
        sprintf('pgsql:host=%s;port=%s;dbname=%s', $mandant['dbhost'], $mandant['dbport'], $mandant['dbname']),
        $mandant['dbuser'], $mandant['dbpasswd'],
        [PDO::ATTR_ERRMODE => PDO::ERRMODE_EXCEPTION]
    ));
    $db = DbhCompany::begin();
} catch (Throwable $e) {
    fwrite(STDERR, "Die Datenbank ist nicht erreichbar: ".$e->getMessage()."\n");
    exit(1);
}

try {
    // Lieferant: Kennung, Lieferantennummer oder Teil des Namens — genau einer
    $gefunden = $db->getAll(
        "SELECT id, vendornumber, name FROM vendor
          WHERE CAST(id AS text) = :wert OR vendornumber = :wert OR name ILIKE '%' || :wert || '%'
          ORDER BY (CAST(id AS text) = :wert OR vendornumber = :wert) DESC, name
          LIMIT 5",
        [':wert' => $lieferant]
    );
    $genau = array_values(array_filter($gefunden, fn($v) => (string)$v['id'] === $lieferant || (string)$v['vendornumber'] === $lieferant));
    if ($genau) {
        $gefunden = [$genau[0]];
    }
    if (1 !== count($gefunden)) {
        fwrite(STDERR, $gefunden
            ? "Mehrere Lieferanten passen auf „{$lieferant}“: ".implode(', ', array_map(fn($v) => $v['name'].' (ID '.$v['id'].')', $gefunden))."\n"
            : "Keinen Lieferanten „{$lieferant}“ gefunden — bitte zuerst in OSERP anlegen.\n");
        exit(1);
    }
    $vendor = $gefunden[0];

    echo ($schreiben ? 'Neuanlage' : 'PROBELAUF (ohne --commit wird nichts gespeichert)'), "\n";
    echo "Datenbank {$datenbank}, Lieferant {$vendor['name']} (ID {$vendor['id']}), ", count($artikel), " Artikel aus ", basename($datei),
         $unlesbar ? ", $unlesbar unlesbare Zeilen übergangen" : '', "\n";

    // ── Anlegen, stapelweise, in einer Transaktion ──

    $db->beginTransaction();
    $ergebnis = [];
    foreach (array_chunk($artikel, VPI_BATCH_SIZE) as $nummer => $stapel) {
        $zeile = $db->getOne(
            "SELECT CAST(vendor_part_import_apply(CAST(:vendor AS integer), CAST(:items AS jsonb), CAST(:options AS jsonb)) AS text) AS result",
            [
                ':vendor'  => $vendor['id'],
                ':items'   => json_encode($stapel, JSON_UNESCAPED_UNICODE | JSON_UNESCAPED_SLASHES),
                ':options' => json_encode($optionen, JSON_FORCE_OBJECT),
            ]
        );
        $ergebnis = array_merge($ergebnis, json_decode($zeile['result'] ?? '[]', true) ?: []);
        echo "  Stapel ", $nummer + 1, ": ", count($ergebnis), " von ", count($artikel), "\n";
    }

    // Bericht aus der Datenbank, solange die neuen Artikel in der Transaktion stehen:
    // Preise, Lieferzeit und Medien, die in der Bibliothek fehlen
    $neu = array_values(array_filter($ergebnis, fn($e) => 'created' === ($e['status'] ?? '')));
    $bericht = $db->getOne(
        "WITH neu AS (
             SELECT p.id, p.partnumber, p.sellprice, p.lastcost, e.hugoshop_images, e.hugoshop_downloads
               FROM parts p JOIN parts_ext e ON e.parts_id = p.id
              WHERE p.id IN (SELECT CAST(x AS integer) FROM jsonb_array_elements_text(CAST(:ids AS jsonb)) x)
         )
         SELECT (SELECT count(*) FROM neu) AS artikel,
                (SELECT round(min(sellprice), 2) FROM neu) AS preis_min,
                (SELECT round(max(sellprice), 2) FROM neu) AS preis_max,
                (SELECT count(*) FROM neu n, LATERAL shop_part_delivery(n.id, shop_first_channel_id('hugoshop')) d WHERE d.missing) AS ohne_lieferzeit,
                (SELECT string_agg(DISTINCT b.name, ', ' ORDER BY b.name)
                   FROM neu n, LATERAL jsonb_array_elements_text(n.hugoshop_images) b(name)
                  WHERE NOT EXISTS (SELECT 1 FROM media_shop m WHERE m.kind = 'image' AND m.filename = b.name)) AS bilder_fehlen,
                (SELECT string_agg(DISTINCT d.value, ', ' ORDER BY d.value)
                   FROM neu n, LATERAL jsonb_each_text(n.hugoshop_downloads) d
                  WHERE NOT EXISTS (SELECT 1 FROM media_shop m WHERE m.kind = 'download' AND m.filename = d.value)) AS downloads_fehlen,
                (SELECT COALESCE(lower(btrim(value)) IN ('t', 'true', '1', 'y', 'yes'), false)
                   FROM defaults_oserp WHERE key = 'shop_tax_included') AS brutto",
        [':ids' => json_encode(array_map(fn($e) => intval($e['parts_id']), $neu))]
    );

    if ($schreiben) {
        $db->commit();
    } else {
        $db->rollBack();
    }
} catch (Throwable $e) {
    try { $db->rollBack(); } catch (Throwable $ignoriert) { /* keine offene Transaktion */ }
    fwrite(STDERR, "Abgebrochen, nichts gespeichert: ".$e->getMessage()."\n");
    exit(1);
}

// ── Ergebnis ──

$zahl = ['created' => 0, 'exists' => 0, 'error' => 0];
foreach ($ergebnis as $e) {
    $zahl[$e['status'] ?? 'error'] = ($zahl[$e['status'] ?? 'error'] ?? 0) + 1;
}
echo "\n", $schreiben ? 'Angelegt' : 'Würden angelegt', ": {$zahl['created']}, schon vorhanden: {$zahl['exists']}, Fehler: {$zahl['error']}\n";
if ($zahl['created'] > 0) {
    echo "Verkaufspreise {$bericht['preis_min']} bis {$bericht['preis_max']} (",
         in_array($bericht['brutto'], [true, 't', 'true', '1', 1], true) ? 'brutto' : 'netto', " laut shop_tax_included)\n";
    if (intval($bericht['ohne_lieferzeit']) > 0) {
        echo "ACHTUNG: {$bericht['ohne_lieferzeit']} Artikel ohne Lieferzeit — sie werden nicht veröffentlicht.\n";
    }
    if ($bericht['bilder_fehlen']) {
        echo "Bilder fehlen in der Medienbibliothek: {$bericht['bilder_fehlen']}\n";
    }
    if ($bericht['downloads_fehlen']) {
        echo "Downloads fehlen in der Medienbibliothek: {$bericht['downloads_fehlen']}\n";
    }
    if ($bericht['bilder_fehlen'] || $bericht['downloads_fehlen']) {
        echo "  → php tools/shop-media-import.php --db={$datenbank} --images=<dir> --downloads=<dir>\n";
    }
}
$fehler = array_values(array_filter($ergebnis, fn($e) => 'error' === ($e['status'] ?? '')));
foreach (array_slice($fehler, 0, 40) as $e) {
    echo "  FEHLER ", $e['partnumber'] ?: '(ohne Nummer)', ": ", $e['message'] ?? '', "\n";
}
if (count($fehler) > 40) {
    echo "  … und ", count($fehler) - 40, " weitere\n";
}
if (!$schreiben) {
    echo "\nProbelauf beendet, nichts gespeichert. Mit --commit wird angelegt.\n";
} elseif ($zahl['created'] > 0) {
    echo "\nVeröffentlicht ist noch nichts: im Shop die neuen Artikel veröffentlichen.\n";
}
exit($zahl['error'] > 0 ? 2 : 0);
