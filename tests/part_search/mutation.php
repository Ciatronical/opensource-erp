<?php
// tests/part_search/mutation.php
//
// Online-Teilesuche: hat jedes Wort der Wortlisten einen Testfall?
//
// Die Muster für Vorbestellung und Jahreszeit (Zeilen 121 und 191 der Hinweisdaten) baut
// tools/part-search-hint-patterns.php aus Wortlisten. Hier wird jedes Wort einmal weggelassen:
// mindestens ein Text aus lesarten.php muss dann anders gelesen werden. Bleibt alles gleich,
// ist das Wort ungetestet oder überflüssig – dann fehlt in lesarten.php ein Text, in dem es zählt.
//
// Aufruf: php tests/part_search/mutation.php     (etwa eine halbe Minute, braucht keine Datenbank)

putenv('OSERP_PART_SEARCH_ALLOW_LOOPBACK=1');
const DLOG_ERR = 1, DLOG_WRN = 2;
const DB_AUTH_PASS = 'test';
function writeLog($text) {}
class ApiError extends Exception {}

$root = dirname(__DIR__, 2);
foreach (['engine', 'extract', 'source', 'learn', 'ai'] as $lib) require_once "$root/backend/api/part_search/lib/$lib.php";
require_once "$root/backend/api/part_search/part_search.php";
require_once "$root/tools/part-search-hint-patterns.php";

// Wörter, deren Fehlen sich nicht bemerkbar machen kann – jedes mit Begründung
$equivalent = [
    'negation' => ['brak' => '„brak“ heißt für sich schon „nicht lieferbar“ – ob das Lieferwort daneben stehen bleibt, ändert die Lesart nicht'],
];

$rows = [];
$csv = fopen("$root/backend/upstall/lxcars/company_data/part_search_hints_lxcars.csv", 'r');
fgetcsv($csv, null, ',', '"', '');
while ($r = fgetcsv($csv, null, ',', '"', '')) $rows[] = $r;
$readings = require __DIR__.'/lesarten.php';
$day = new DateTimeImmutable('2026-12-24');
$cases = [];
foreach ($readings['cases'] as $groups) {
    foreach ($groups as [$want, $what, $texts]) foreach ($texts as $text) $cases[] = [$want, $text];
}

/** Erster Text, der mit diesen Mustern anders gelesen wird als verlangt (null: alle stimmen) */
$firstWrong = function (array $patterns) use ($rows, $cases, $readings, $day): ?array {
    $hints = [];
    foreach ($rows as $r) $hints[$r[1]][] = ['pattern' => $patterns[$r[0]] ?? $r[2], 'value' => $r[3]];
    foreach ($cases as [$want, $text]) {
        $availability = partSearchAvailability($text, $hints);
        $got = $readings['reading']($availability['available'], partSearchTiers($availability, '', $hints, $day), partSearchTiers($availability, '', $hints, $day, true));
        if ($got !== $want) return [$text, $want, $got];
    }
    return null;
};

$base = partSearchHintPatterns();
$words = partSearchHintWords();
if ($wrong = $firstWrong($base)) {
    echo "FEHLER Die Fälle stimmen schon ohne Veränderung nicht: „{$wrong[0]}“ soll „{$wrong[1]}“ sein, ist {$wrong[2]} – erst php tests/part_search/run.php in Ordnung bringen\n";
    exit(1);
}
echo count($cases).' Texte, '.array_sum(array_map('count', $words)).' Wörter in '.count($words)." Listen\n";

$failed = 0;
foreach ($words as $list => $entries) {
    $trouble = [];
    foreach ($entries as $i => $entry) {
        $less = $words;
        unset($less[$list][$i]);
        $less[$list] = array_values($less[$list]);
        if (!$less[$list]) continue;
        $patterns = partSearchHintPatterns($less);
        if ($patterns === $base) {
            $trouble[] = "„{$entry}“ steht in keinem Muster";
            continue;
        }
        foreach ($patterns as $pattern) {
            if (@preg_match('/'.$pattern.'/iu', '') === false) {
                $trouble[] = "ohne „{$entry}“ lässt sich das Muster nicht übersetzen";
                continue 2;
            }
        }
        if ($firstWrong($patterns) === null && !isset($equivalent[$list][$entry])) $trouble[] = "ohne „{$entry}“ wird kein Text anders gelesen";
    }
    $failed += count($trouble);
    echo $trouble ? "  FEHLER $list — ".implode('; ', $trouble)."\n" : "  ok    $list (".count($entries)." Wörter)\n";
}
foreach ($equivalent as $list => $entries) {
    foreach ($entries as $entry => $why) {
        if (!in_array($entry, $words[$list] ?? [], true)) {
            $failed++;
            echo "  FEHLER Ausnahme „{$entry}“ ($list) gibt es in den Wortlisten nicht mehr\n";
        }
    }
}
echo $failed ? "\n$failed Wörter ohne Testfall – in tests/part_search/lesarten.php einen Text ergänzen, in dem das Wort zählt\n" : "\nAlles in Ordnung\n";
exit($failed ? 1 : 0);
