<?php
// tests/part_search/client.php
//
// Hilfsskript für erweiterung.mjs: wertet aus, was die Browser-Erweiterung bei
// der Suche im eigenen Browser mitgelesen hat — so wie partSearchSetUp() und
// readPartSearchCapture() es tun, nur ohne Datenbank.
//
// Aufruf: php tests/part_search/client.php learn <Mitschnitt.json> <Nummer> <Adresse>
//         php tests/part_search/client.php read  <Mitschnitt.json> <Nummer> <Adresse> <Rezept.json>
// Ausgabe: eine JSON-Zeile (learn: ok, recipe, job, offers, notes; read: offers)

const DLOG_ERR = 1, DLOG_WRN = 2;
function writeLog($text) { fwrite(STDERR, "  [log] $text\n"); }
class ApiError extends Exception {}

$root = dirname(__DIR__, 2);
foreach (['engine', 'extract', 'source', 'learn'] as $lib) require_once "$root/backend/api/part_search/lib/$lib.php";

$hints = [];
$csv = fopen("$root/backend/upstall/lxcars/company_data/part_search_hints_lxcars.csv", 'r');
fgetcsv($csv, null, ',', '"', '');
while ($r = fgetcsv($csv, null, ',', '"', '')) $hints[$r[1]][] = ['pattern' => $r[2], 'value' => $r[3]];
$context = ['hints' => $hints, 'rates' => ['PLN' => 4.0]];

[, $mode, $file, $number, $url] = $argv + [null, '', '', '', ''];
$capture = partSearchCapture((string)@file_get_contents($file));
if (!$capture) { echo json_encode(['ok' => false, 'notes' => ['capture_invalid']]), "\n"; exit(0); }

if ($mode === 'read') {
    $source = ['url' => $url, 'recipe' => json_decode((string)file_get_contents($argv[5]), true)];
    echo json_encode(['offers' => partSearchBrowserOffers($source, $capture, $number, $context)], JSON_UNESCAPED_UNICODE), "\n";
    exit(0);
}

$entries = partSearchEntries(['entries' => $capture['entries']]);
$learned = partSearchLearn($entries, ['index' => null, 'username' => '', 'password' => ''], $number, $hints, $capture['html']);
if (!$learned['recipe']) { echo json_encode(['ok' => false, 'notes' => $learned['notes']]), "\n"; exit(0); }
$learned['recipe']['steps'] = [];
$source = ['url' => $url, 'recipe' => $learned['recipe']];
$offers = partSearchBrowserOffers($source, $capture, $number, $context);
echo json_encode(['ok' => partSearchHasHit(['offers' => $offers]), 'recipe' => $learned['recipe'], 'job' => partSearchClientJob($source),
                  'offers' => $offers, 'notes' => $learned['notes']], JSON_UNESCAPED_UNICODE | JSON_UNESCAPED_SLASHES), "\n";
