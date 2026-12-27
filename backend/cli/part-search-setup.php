#!/usr/bin/env php
<?php
/**
 * Online-Teilesuche: Quellen von der Befehlszeile einrichten und prüfen.
 *
 * Macht dasselbe wie „Einrichten“ und „Testen“ in der Lieferantenmaske
 * (partSearchSetUp), zeigt aber jeden Schritt und kann Bildschirmfotos des
 * Browsers ohne Fenster ablegen. Gedacht für die Fehlersuche, wenn ein Portal
 * sich nicht von selbst einrichten lässt.
 *
 * Aufruf:
 *   php backend/cli/part-search-setup.php <dbname>                       Quellen auflisten
 *   php backend/cli/part-search-setup.php <dbname> <id>                  Quelle einrichten und speichern
 *   php backend/cli/part-search-setup.php <dbname> <id> --test           eingerichtete Quelle abfragen
 *   php backend/cli/part-search-setup.php <dbname> <id> --capture=<Datei> Suche im eigenen Browser aus einem
 *                                                                         gespeicherten Mitschnitt einrichten
 *
 * Optionen:
 *   --number=<Nr>   Teilenummer (Vorgabe: die hinterlegte Testnummer)
 *   --url=<Adresse> Adresse des Portals vorher ändern (wird gespeichert)
 *   --debug=<Ordner> Bildschirmfotos je Abschnitt dorthin schreiben
 *   --capture=<Datei> Mitschnitt der Browser-Erweiterung (Knopf „Mitschnitt speichern“ in der
 *                   Lieferantenmaske, wenn die Einrichtung im eigenen Browser scheitert)
 *
 * Jeder Lauf meldet sich höchstens einmal an. Nach einer abgelehnten Anmeldung
 * nicht wiederholen, sondern die Zugangsdaten prüfen: Portale sperren Zugänge.
 */

if (php_sapi_name() !== 'cli') {
    die("Nur über die Kommandozeile ausführbar.\n");
}

$baseDir = dirname(__DIR__).'/api';
require_once $baseDir.'/config.php';
require_once $baseDir.'/logging.php';
require_once $baseDir.'/database.php';
require_once $baseDir.'/lib/secrets.php';
foreach (['engine', 'extract', 'source', 'learn'] as $lib) require_once $baseDir.'/part_search/lib/'.$lib.'.php';
require_once $baseDir.'/part_search/part_search.php';

// ── Argumente ──
$dbname = null;
$id = null;
$options = ['number' => '', 'url' => '', 'debug' => '', 'capture' => ''];
$test = false;
foreach (array_slice($argv, 1) as $arg) {
    if ($arg === '--test') $test = true;
    elseif (preg_match('/^--(number|url|debug|capture)=(.*)$/', $arg, $m)) $options[$m[1]] = $m[2];
    elseif ($dbname === null) $dbname = $arg;
    elseif (ctype_digit($arg)) $id = (int)$arg;
}
if (!$dbname) {
    fwrite(STDERR, "Fehler: dbname fehlt.\n  php backend/cli/part-search-setup.php <dbname> [<id>] [--test] [--number=…] [--url=…] [--debug=<Ordner>] [--capture=<Datei>]\n");
    exit(1);
}

// ── DB-Verbindung (Company-DB direkt) ──
$pdo = connectPDO(DB_HOST, DB_PORT, $dbname, DB_AUTH_USER, DB_AUTH_PASS);
$ref = new ReflectionClass('DbhCompany');
$prop = $ref->getProperty('instance');
$prop->setAccessible(true);
$prop->setValue(null, new ApiDatabase($pdo));
$db = DbhCompany::begin();

$show = function (array $offers): void {
    foreach (array_slice($offers, 0, 8) as $o) {
        printf("  %-18s %-16s %-28s %8s %-3s  %s\n", mb_substr($o['number'], 0, 18), mb_substr($o['brand'], 0, 16), mb_substr($o['description'], 0, 28),
            $o['price_original'] !== null ? number_format($o['price_original'], 2, ',', '.') : '–', $o['currency'],
            $o['available'] === null ? 'Bestand unbekannt' : ($o['available'] ? 'lieferbar'.($o['stock'] !== null ? ' ('.$o['stock'].')' : '') : 'nicht lieferbar'));
    }
    if (count($offers) > 8) echo '  … und '.(count($offers) - 8)." weitere\n";
};

if ($id === null) {
    foreach ($db->getAll("SELECT s.id, COALESCE(v.name, s.name) AS name, s.url, s.engine, s.test_number, s.last_status, s.last_ms, s.last_ok_at,
                                 (s.recipe IS NOT NULL OR s.preset IS NOT NULL) AS configured
                            FROM part_search_sources_lxcars s LEFT JOIN vendor v ON v.id = s.vendor_id ORDER BY s.id") as $row) {
        printf("%3d  %-24s %-44s %-8s %-18s %s\n", $row['id'], mb_substr((string)$row['name'], 0, 24), mb_substr((string)$row['url'], 0, 44),
            $row['configured'] ? $row['engine'] : '–', $row['configured'] ? ($row['last_status'] ?: 'eingerichtet') : 'nicht eingerichtet',
            $row['last_ms'] ? $row['last_ms'].' ms' : '');
    }
    exit(0);
}

if ($options['debug'] !== '') {
    if (!is_dir($options['debug']) && !mkdir($options['debug'], 0700, true)) { fwrite(STDERR, "Ordner für Bildschirmfotos lässt sich nicht anlegen.\n"); exit(1); }
    putenv('OSERP_PART_SEARCH_DEBUG='.realpath($options['debug']));
}
if ($options['url'] !== '') {
    $db->execute('UPDATE part_search_sources_lxcars SET url = :url, mtime = now() WHERE id = :id', [':url' => $options['url'], ':id' => $id]);
}
$source = partSearchLoadSources($db, 's.id = :id', [':id' => $id])[0] ?? null;
if (!$source) { fwrite(STDERR, "Quelle {$id} gibt es nicht.\n"); exit(1); }
$number = $options['number'];
if ($number === '') $number = (string)($db->getOne('SELECT test_number FROM part_search_sources_lxcars WHERE id = :id', [':id' => $id])['test_number'] ?? '');
if (mb_strlen(partSearchNormalize($number)) < 3) { fwrite(STDERR, "Bitte eine Teilenummer angeben: --number=…\n"); exit(1); }
echo "{$source['name']} — {$source['url']} — Nummer {$number}\n";

if ($test) {
    if (!$source['recipe']) { fwrite(STDERR, "Für diese Quelle ist noch kein Abruf eingerichtet.\n"); exit(1); }
    if ($source['engine'] === 'client') { fwrite(STDERR, "Diese Quelle wird im Browser des Benutzers abgefragt. Testen: „Testen“ in der Lieferantenmaske.\n"); exit(1); }
    $context = ['hints' => partSearchHints($db), 'rates' => partSearchRates($db)];
    [$result, $error, $cookies, $ms] = partSearchRunOne(partSearchRunSource($source, $number, $context), 90, $source['cookies']);
    partSearchRemember($db, $source, $result, $error, $cookies, $ms);
    if ($error) { echo "Fehler ({$error->status}): {$error->getMessage()}\n"; exit(2); }
    echo "Weg: {$source['engine']}, {$ms} ms, ".count($result['offers']).' Angebote'.(empty($result['logged_in']) ? ', ohne neue Anmeldung' : ', mit Anmeldung')."\n";
    $show($result['offers']);
    exit(0);
}

$capture = null;
if ($options['capture'] !== '') {
    $capture = partSearchCapture((string)@file_get_contents($options['capture']));
    if (!$capture || !$capture['ok']) { fwrite(STDERR, "Der Mitschnitt ist nicht lesbar: {$options['capture']}\n"); exit(1); }
    echo count($capture['entries']).' Antworten im Mitschnitt, Seite '.strlen($capture['html'])." Zeichen\n";
}
$done = partSearchSetUp($db, $source, $number, null, $capture);
if (!$done['ok']) {
    $error = is_array($done['error']) ? $done['error'] : ['status' => $done['code'], 'message' => $done['error']];
    echo "Nicht eingerichtet ({$error['status']}): {$error['message']}\n";
    if (!empty($error['notes'])) echo 'Hinweise: '.implode(', ', $error['notes'])."\n";
    exit(2);
}
echo "Eingerichtet. Weg: {$done['result']['engine']}, {$done['result']['ms']} ms, ".count($done['result']['offers'])." Angebote\n";
if ($done['result']['notes']) echo 'Hinweise: '.implode(', ', $done['result']['notes'])."\n";
$show($done['result']['offers']);
