#!/usr/bin/env php
<?php
/**
 * Online-Teilesuche: Tabelle der Lesarten pflegen
 *
 * tests/part_search/lesetabelle.php hält fest, wie die Texte der Portale gelesen
 * werden: je Zeile ein Text, ob er „lieferbar“ sagt (null = unbekannt), der Bestand
 * und die Staffeln (wann wie viele Stück zu haben sind). tests/part_search/run.php
 * prüft jede Zeile. Ändert eine neue Leseregel eine Zeile, fällt das dort auf –
 * mit Absicht geänderte Zeilen schreibt dieses Werkzeug neu.
 *
 *   php tools/part-search-readings.php            zeigt die Zeilen, die der Arbeitsstand anders liest; endet dann mit 1
 *   php tools/part-search-readings.php --write    schreibt die Tabelle mit den heutigen Lesarten neu
 *   php tools/part-search-readings.php "Text" …   liest einzelne Texte und zeigt sie als Tabellenzeile (schreibt nichts)
 *
 * Neue Texte: als Zeile ['Text', null, null, '[]'] in eine Gruppe hängen (oder
 * eine neue Gruppe anlegen: Schlüssel = was sie festhält), dann --write. Vor dem
 * Commit jede gemeldete Zeile lesen: Die Tabelle hält fest, was gelesen WIRD –
 * ob das richtig ist, entscheidet, wer die Zeile aufnimmt. Im Zweifel gilt
 * „unbekannt“ vor „lieferbar“ (siehe dev/teilesuche.md, „Lesen der Texte“).
 *
 * Gelesen wird am festen Bezugstag der Tests (24.12.2026); „JJJJ“ steht für das
 * Jahr danach. „Text ||| Liefertext“: der Liefertext steht im Portal in einem
 * eigenen Feld. Braucht keine Datenbank.
 */

putenv('OSERP_PART_SEARCH_ALLOW_LOOPBACK=1');
const DLOG_ERR = 1, DLOG_WRN = 2;
const DB_AUTH_PASS = 'test';
function writeLog($text) {}
class ApiError extends Exception {}

$root = dirname(__DIR__);
foreach (['engine', 'extract', 'source', 'learn', 'ai'] as $lib) require_once "$root/backend/api/part_search/lib/$lib.php";

$hints = [];
$csv = fopen("$root/backend/upstall/lxcars/company_data/part_search_hints_lxcars.csv", 'r');
fgetcsv($csv, null, ',', '"', '');
while ($r = fgetcsv($csv, null, ',', '"', '')) $hints[$r[1]][] = ['pattern' => $r[2], 'value' => $r[3]];
fclose($csv);

$file  = "$root/tests/part_search/lesetabelle.php";
$day   = new DateTimeImmutable('2026-12-24');
$year  = (string)((int)$day->format('Y') + 1);
$write = in_array('--write', $argv, true);
$texts = array_values(array_filter(array_slice($argv, 1), fn($a) => !str_starts_with($a, '--')));

/** Liest einen Text und gibt die Tabellenzeile zurück: [Text, lieferbar, Bestand, Staffeln als JSON] */
$read = function (string $text) use ($hints, $day, $year): array {
    [$real, $delivery] = array_pad(explode(' ||| ', str_replace('JJJJ', $year, $text), 2), 2, '');
    $availability = partSearchAvailability($real, $hints);
    $tiers = json_encode(partSearchTiers($availability, $delivery, $hints, $day, true), JSON_UNESCAPED_UNICODE);
    $stock = $availability['stock'] === null ? null : (float)$availability['stock'];
    if ($stock !== null && $stock == (int)$stock) $stock = (int)$stock;
    return [$text, $availability['available'], $stock, str_replace($year, 'JJJJ', $tiers)];
};
$quote = fn(string $s) => "'".str_replace(['\\', "'"], ['\\\\', "\\'"], $s)."'";
$cell  = fn(array $row) => '['.$quote($row[0]).', '.json_encode($row[1]).', '.json_encode($row[2]).', '.$quote($row[3]).']';

if ($texts) {
    foreach ($texts as $text) echo '    ', $cell($read($text)), ",\n";
    exit(0);
}

$table = require $file;
$out = "<?php\n"
     ."// tests/part_search/lesetabelle.php\n"
     ."//\n"
     ."// Online-Teilesuche: Lesarten der Verfügbarkeits- und Liefertexte als Tabelle. Je Gruppe eine Prüfung in run.php\n"
     ."// (der Schlüssel sagt, was sie festhält); je Zeile: Text, lieferbar (null = unbekannt), Bestand, Staffeln der\n"
     ."// Verfügbarkeit als JSON. Bezugstag 24.12.2026; „JJJJ“ steht für das Jahr nach dem Prüftag; „Text ||| Liefertext“:\n"
     ."// der Liefertext steht im Portal in einem eigenen Feld.\n"
     ."//\n"
     ."// Pflege: php tools/part-search-readings.php zeigt, welche Zeilen der Arbeitsstand anders liest; --write schreibt\n"
     ."// die Datei neu. Neue Texte als ['Text', null, null, '[]'] anhängen, --write, und das Ergebnis lesen.\n"
     ."\nreturn [\n";
$changed = 0; $rows = 0; $seen = [];
foreach ($table as $what => $group) {
    $out .= '  '.$quote((string)$what)." => [\n";
    foreach ($group as $row) {
        [$text, $available, $stock, $tiers] = $row;
        $now = $read($text);
        $rows++;
        if (isset($seen[$text])) echo "doppelt: {$text}\n";
        $seen[$text] = true;
        if ($now[1] !== $available || $now[2] != $stock || ($now[2] === null) !== ($stock === null) || json_decode($now[3], true) != json_decode($tiers, true)) {
            $changed++;
            echo $text, "\n    Tabelle: ", json_encode($available), ' / ', json_encode($stock), ' / ', $tiers, "\n    heute:   ", json_encode($now[1]), ' / ', json_encode($now[2]), ' / ', $now[3], "\n";
        }
        $out .= '    '.$cell($now).",\n";
    }
    $out .= "  ],\n";
}
$out .= "];\n";

if ($write) file_put_contents($file, $out);
echo count($table), ' Gruppen, ', $rows, ' Zeilen, ', $changed, ' anders gelesen', $write ? ' – Tabelle neu geschrieben' : ($changed ? ' – mit --write übernehmen (vorher jede Zeile lesen)' : ''), "\n";
exit($changed && !$write ? 1 : 0);
