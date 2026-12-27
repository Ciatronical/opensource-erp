<?php
// tests/part_search/run.php
//
// Test der Online-Teilesuche gegen die nachgebauten Portale (portale.mjs):
// einrichten (Chrome ohne Fenster) → Rezept → suchen → Sitzung abgelaufen →
// falsches Passwort. Braucht keine Datenbank und spricht nur mit 127.0.0.1.
//
// Aufruf: php tests/part_search/run.php [Portal]
//
// Mit PART_SEARCH_RECORDINGS=<Ordner> lernt der Test statt aus dem Mitschnitt
// des Servers aus den Aufzeichnungen der Browser-Erweiterung (<Portal>.json,
// erzeugt von erweiterung.mjs).

putenv('OSERP_PART_SEARCH_ALLOW_LOOPBACK=1');
const DLOG_ERR = 1, DLOG_WRN = 2;
const DB_AUTH_PASS = 'test';
function writeLog($text) { fwrite(STDERR, "  [log] $text\n"); }
class ApiError extends Exception {}

$root = dirname(__DIR__, 2);
foreach (['engine', 'extract', 'source', 'learn', 'ai'] as $lib) require_once "$root/backend/api/part_search/lib/$lib.php";
require_once "$root/backend/api/part_search/part_search.php";
// Bausteine der Anwendung, die die KI-Stufe braucht (hier nachgestellt, es gibt keinen echten Aufruf)
function resolveAiModel($config, $assistant) { return 'test-modell'; }
function aiResponseText($data) { return trim(implode("\n", array_column(array_filter($data['content'] ?? [], fn($b) => ($b['type'] ?? '') === 'text'), 'text'))); }

$data = getenv('PART_SEARCH_DATA') ?: "$root/backend/upstall/lxcars/company_data";
$hints = [];
$csv = fopen("$data/part_search_hints_lxcars.csv", 'r');
fgetcsv($csv, null, ',', '"', '');
while ($r = fgetcsv($csv, null, ',', '"', '')) $hints[$r[1]][] = ['pattern' => $r[2], 'value' => $r[3]];
$context = ['hints' => $hints, 'rates' => ['PLN' => 4.0]];

$failed = 0;
function check(string $what, bool $ok, $detail = ''): void {
    global $failed;
    if (!$ok) $failed++;
    echo $ok ? "  ok    $what\n" : "  FEHLER $what".($detail !== '' ? ' — '.(is_string($detail) ? $detail : json_encode($detail, JSON_UNESCAPED_UNICODE)) : '')."\n";
}
function one(Generator $run, int $timeout = 60, array $cookies = []): array {
    $out = [];
    partSearchRunAll([['run' => $run, 'timeout' => $timeout, 'cookies' => $cookies]], function ($k, $r, $e, $c, $ms) use (&$out) { $out = [$r, $e, $c, $ms]; });
    return $out;
}
/** Aufzeichnung in der Form, in der Chrome und Firefox sie als HAR speichern */
function partSearchTestHar(array $entries): array {
    $pairs = fn($list) => array_map(fn($k, $v) => ['name' => ucwords((string)$k, '-'), 'value' => (string)$v], array_keys((array)$list), array_values((array)$list));
    return ['log' => ['version' => '1.2', 'entries' => array_map(fn($e) => [
        'request'  => ['method' => $e['method'], 'url' => $e['url'], 'headers' => $pairs($e['headers'])] + (isset($e['postData']) ? ['postData' => ['mimeType' => '', 'text' => $e['postData']]] : []),
        'response' => ['status' => $e['status'], 'headers' => array_map(fn($k, $v) => ['name' => 'Set-Cookie', 'value' => "$k=$v; Path=/"], array_keys((array)($e['cookies'] ?? [])), array_values((array)($e['cookies'] ?? []))),
                       'content' => ['mimeType' => $e['mime'].'; charset=utf-8', 'encoding' => 'base64', 'text' => base64_encode((string)$e['body'])]],
    ], $entries)]];
}
$port = getenv('PART_SEARCH_TEST_PORT') ?: '18111';
$base = "http://127.0.0.1:$port";
// Umleitung in eine Datei (php run.php > datei 2>&1): proc_open setzt die Schreibstelle der Datei auf die Stelle zurück, die der
// PHP-Strom STDERR selbst mitgezählt hat; die Ausgabe von echo und der Kinder überschriebe sich, die Datei wäre verstümmelt.
// Dann bekommen die Hilfsprozesse kein STDERR, sondern /dev/null (auf dem Bildschirm und in einer Pipe bleibt ihre Ausgabe sichtbar).
$childOut = (fstat(STDERR)['mode'] & 0170000) === 0100000 ? ['file', '/dev/null', 'a'] : STDERR;
$portal = proc_open(['node', __DIR__.'/portale.mjs', $port], [1 => $childOut, 2 => $childOut], $pipes);
register_shutdown_function(fn() => proc_terminate($portal));
for ($i = 0; $i < 50 && !@file_get_contents("$base/steuerung"); $i++) usleep(100000);
$stats = fn($q = '') => json_decode(file_get_contents("$base/steuerung$q"), true);

// ── Bausteine ──
echo "Bausteine\n";
foreach ([['1.234,56 €', 1234.56], ['1,234.56', 1234.56], ['45,20 zł', 45.2], ['12.5', 12.5], ['1.234 €', 1234.0], ['€ 7', 7.0], ["1'200,00", 1200.0], ['k. A.', null]] as [$text, $want]) {
    check("Preis „{$text}“", partSearchPrice($text) === $want, partSearchPrice($text));
}
foreach ([['nicht lieferbar', false], ['sofort lieferbar', true], ['brak', false], ['dostępny', true], ['> 10', true], ['0', false], [3, true], ['Out of stock', false], ['rückfragen', null], ['niedostępny', false]] as [$text, $want]) {
    check("Bestand „{$text}“", partSearchAvailability($text, $hints)['available'] === $want, partSearchAvailability($text, $hints));
}

// Lieferstaffeln: wann wie viele Stück zu haben sind (Donnerstag, 24.12.2026 als Bezugstag).
// Die ersten drei Texte stehen so im Portal von Hart.
$day = new DateTimeImmutable('2026-12-24');
foreach ([
    // Verneinungen: Mengen und Zeiten, die nicht kippen dürfen, und die Fälle der Prüfung
    ['2 Stück sofort, weitere in 3 Tagen', '', [['days' => 0, 'qty' => 2], ['days' => 3]], 2.0],
    ['sofort 2 Stück, weitere in 3 Tagen', '', [['days' => 0, 'qty' => 2], ['days' => 3]], 2.0],
    ['Nicht auf Lager – lieferbar in 5 Tagen', '', [['days' => 5, 'firm' => true]], null],
    ['Nicht sofort lieferbar', '', [], null],
    ['nicht mehr lieferbar', '', [], null],
    ['auf Lager', '', [['days' => 0]], null],
    ['Stand: für Morgen >10 Stück', '', [['days' => 1, 'qty' => 10, 'more' => true]], 10.0],
    ['in 6 Tagen 2 Stück', '', [['days' => 6, 'qty' => 2]], 2.0],
    // Eine Menge 0 gehört zu keiner Zeit-Staffel und streicht die Zeit, zu der sie gehört
    ['Verfügbare Ware in Ihrer Filiale 0 Stück für Morgen >10 Stück', '', [['days' => 1, 'qty' => 10, 'more' => true]], 10.0],
    ['für Morgen 0 Stück in 6 Tagen 2 Stück', '', [['days' => 6, 'qty' => 2]], 2.0],
    ['0 Stück sofort, 5 in 3 Tagen', '', [['days' => 3, 'qty' => 5]], null],
    // Stunden
    ['', 'Ships within 24 hours', [['days' => 1]], null],
    ['', 'Delivery in 48 hours', [['days' => 2, 'firm' => true]], null],
    ['', 'Lieferung in 2 Std.', [['days' => 1, 'firm' => true]], null],
    ['', 'Lieferung in 24 Stunden', [['days' => 1, 'firm' => true]], null],
    ['', 'dostawa 48 godz.', [['days' => 2, 'firm' => true]], null],
    ['', 'delivery in 25 hrs', [['days' => 2, 'firm' => true]], null],
    ['', 'Lieferung in 24-48 Stunden', [['days' => 2, 'firm' => true]], null],
    ['In stock', 'ships within 24 hours', [['days' => 1]], null],
    // Zeitangaben sind keine Stückzahl
    ['24h', '', [['days' => 1]], null],
    ['3 Tage', '', [['days' => 3]], null],
    ['1 Woche', '', [['days' => 7]], null],
    ['2 dni', '', [['days' => 2]], null],

    ['Stand: Verfügbare Ware in Ihrer Filiale 1 Stück für Morgen >10 Stück in 6 Tagen 2 Stück', '', [['days' => 0, 'qty' => 1], ['days' => 1, 'qty' => 10, 'more' => true], ['days' => 6, 'qty' => 2]], 1.0],
    ['Stand: für Morgen 2 Stück für Morgen >10 Stück', '', [['days' => 1, 'qty' => 2], ['days' => 1, 'qty' => 10, 'more' => true]], 2.0],
    ['Stand: für Morgen 1 Stück', '', [['days' => 1, 'qty' => 1]], 1.0],
    ['', '', [], null],
    ['12', '', [['days' => 0, 'qty' => 12]], 12.0],
    ['> 10', '', [['days' => 0, 'qty' => 10, 'more' => true]], 10.0],
    ['nicht auf Lager', '', [], null],
    ['nicht auf Lager, lieferbar in 5 Tagen', '', [['days' => 5, 'firm' => true]], null],
    ['auf Lager', '2-3 Werktage', [['days' => 3, 'workdays' => true, 'firm' => true]], null],
    ['4 Stück', 'Lieferung zwischen Mi, 30.12. und Sa, 02.01.', [['date' => '2027-01-02', 'firm' => true, 'qty' => 4]], 4.0],
    ['Sofort lieferbar', 'Versand heute', [['days' => 0]], null],
    ['lieferbar', 'Versandfertig in 1-2 Werktagen', [['days' => 2, 'workdays' => true]], null],
    ['lieferbar', 'Versandfertig in 24h, Lieferzeit 2-3 Werktage', [['days' => 3, 'workdays' => true, 'firm' => true]], null],
    ['lieferbar', 'Versandkostenfrei · 3 Werktage', [['days' => 3, 'workdays' => true, 'firm' => true]], null],
    ['3 Stück sofort, 10 Stück in 2 Tagen', '', [['days' => 0, 'qty' => 3], ['days' => 2, 'qty' => 10]], 3.0],
    ['dostępny jutro 5 szt.', '', [['days' => 1, 'qty' => 5]], 5.0],
    ['na stanie 3 szt., 2 dni robocze 20+ szt.', '', [['days' => 0, 'qty' => 3], ['days' => 2, 'workdays' => true, 'qty' => 20, 'more' => true]], 3.0],
    ['lieferbar ab 12.01.2027', '', [['date' => '2027-01-12', 'firm' => true]], null],
    ['', 'Lieferung Mittwoch', [['date' => '2026-12-30', 'firm' => true]], null],
    ['in stock', 'delivery in 3 to 5 business days', [['days' => 5, 'workdays' => true, 'firm' => true]], null],
    ['', 'Lieferung am 30. Dezember', [['date' => '2026-12-30', 'firm' => true]], null],
    ['übermorgen 4 Stück', '', [['days' => 2, 'qty' => 4]], 4.0],
] as [$text, $delivery, $want, $stock]) {
    $availability = partSearchAvailability($text, $hints);
    $tiers = partSearchTiers($availability, $delivery, $hints, $day);
    check('Staffeln „'.trim("$text | $delivery", ' |').'“', $tiers == $want && $availability['stock'] === $stock, [$availability['stock'], $tiers]);
}
// Verfügbarkeit: Verneinungen in Deutsch, Englisch und Polnisch — und was nicht kippen darf
foreach ([
    ['nicht mehr lieferbar', false], ['Nicht sofort lieferbar', false], ['nicht sofort verfügbar', false], ['derzeit nicht verfügbar', false],
    ['aktuell nicht verfügbar', false], ['momentan nicht verfügbar', false], ['zurzeit nicht verfügbar', false],
    ['nicht mehr auf Lager', false], ['nicht am Lager', false], ['Artikel nicht lagernd', false], ['Kein Lagerbestand', false],
    ['Lagerbestand: 0', false], ['0 Stück', false], ['nie ma na stanie', false], ['brak w magazynie', false],
    ['not currently available', false], ['currently unavailable', false], ['no stock', false], ['not immediately available', false],
    ['Nicht auf Lager – lieferbar in 5 Tagen', false],
    ['nicht ausverkauft', true], ['>10 Stück', true], ['1 Stück', true], ['auf Lager', true], ['10 Stück', true], ['100 Stück', true],
    ['Verfügbare Ware in Ihrer Filiale 1 Stück für Morgen >10 Stück', true], ['für Morgen >10 Stück', true], ['in 6 Tagen 2 Stück', true],
    ['2 Stück sofort, weitere in 3 Tagen', true], ['in stock', true],
    ['Auf Anfrage', null], ['Bestellware', null], ['auf Bestellung', null], ['na zamówienie', null], ['on request', null], ['available to order', null],
] as [$text, $want]) {
    check("Verfügbarkeit „{$text}“", partSearchAvailability($text, $hints)['available'] === $want, partSearchAvailability($text, $hints));
}
check('Verneinung ohne Staffel „sofort“', partSearchTiers(partSearchAvailability('Nicht sofort lieferbar', $hints), '', $hints, $day) === []);
check('„available to order“ ohne Staffel „sofort“', partSearchTiers(partSearchAvailability('available to order', $hints), '', $hints, $day) === []);
$long = str_repeat('nicht mehr sofort derzeit aktuell auf Lager ', 400);
$start = microtime(true);
partSearchAvailability($long, $hints);
partSearchTiers(partSearchAvailability($long, $hints), $long, $hints, $day);
check(sprintf('lange Texte bleiben schnell (%.2f s)', microtime(true) - $start), microtime(true) - $start < 2.0);
// Verfügbarkeit aus den Texten der Portale: 328 Texte mit Erwartung (Tabelle der dritten Prüfung, ohne die fünf
// Erwartungen, die der Auftraggeber anders entschieden hat: Auslaufartikel und „nicht nur auf Anfrage lieferbar“
// bleiben unbekannt, „Lieferzeit 1-2 Werktage“ allein ist keine Aussage über den Bestand; „Auf Lager. Nicht
// lieferbar nach Österreich“ ist lieferbar, denn eine Lieferbeschränkung sagt nichts über den Bestand). Im Zweifel unbekannt (null).
$table = [];
$add = function ($want, array $texts) use (&$table) { foreach ($texts as $text) $table[] = [$text, $want]; };
$add(true,['auf Lager','Auf Lager','AUF LAGER','sofort lieferbar','Sofort lieferbar','ab Lager','ab Lager lieferbar','>10 Stück','> 10 Stück','12 Stück','1 Stück','3 szt.','in stock','In Stock','IN STOCK','In stock (12)','dostępny','Dostępny','dostepny','w magazynie','na stanie','na stanie 5 szt.','lieferbar','verfügbar','verfuegbar','Verfügbar in Filiale Berlin','verfügbar in Filiale','available','Available','on hand','vorrätig','Vorratig','vorraetig','lagernd','Lieferbar: Ja','Verfügbar: Ja','Lager: ja','yes','ja','tak','grün','Lieferbar in 1-2 Werktagen','<span class="avail">Auf Lager</span>','<b>sofort</b> lieferbar','Auf&nbsp;Lager',"auf\nLager","sofort\r\nlieferbar",'Auf Lager (5)','Artikel ist auf Lager','Der Artikel ist sofort lieferbar','Ware auf Lager, Versand heute','nicht ausverkauft','Nicht ausverkauft','nicht vergriffen','Ware ist nicht ausverkauft','kein Versand am Wochenende, Ware auf Lager','Sofort lieferbar, nicht in Filiale Berlin','Nur noch 2 Stück – nicht mehr lange lieferbar','Nur noch 2 Stück','Nur 1 Stück verfügbar','Not sold out','not out of stock','nie wyprzedane','in stock, ships tomorrow','Currently available','available now','ab Lager lieferbar, nicht ausverkauft','Lagerbestand: 5','Lagerbestand 10','Bestand: 3','Bestand: 12 Stück','10 Stück','100 Stück','20 Stück auf Lager','Lieferbar, kein Mindestbestand','kein Mindestbestellwert, auf Lager','lieferbar ohne Aufpreis','nicht zu beanstanden, lieferbar','Verfügbarkeit: lieferbar','Verfügbarkeit: auf Lager','Availability: In Stock','Stock: yes','100','12','5 x','12 Stk','2 pcs','sofort verfügbar','sofort lieferbar (Lager Berlin)','verfügbar - 5 Stück','Auf Lager - Lieferzeit 1-3 Tage','Auf Lager. Nicht lieferbar nach Österreich']);
$add(false,['nicht lieferbar','Nicht lieferbar','NICHT LIEFERBAR','nicht mehr lieferbar','Nicht mehr lieferbar','ausverkauft','Ausverkauft','AUSVERKAUFT','vergriffen','derzeit nicht verfügbar','Derzeit nicht verfügbar','derzeit nicht lieferbar','zurzeit leider nicht auf Lager','zur Zeit nicht auf Lager','aktuell nicht verfügbar','momentan nicht lieferbar','momentan nicht auf Lager','nicht auf Lager','Nicht auf Lager','nicht vorrätig','nicht verfügbar','nicht verfuegbar','nicht mehr auf Lager','nicht am Lager','nicht ab Lager','nicht sofort lieferbar','kein Bestand','Kein Bestand','kein Lagerbestand','Kein Lagerbestand','keine Verfügbarkeit','keine Lagerware','Bestand: 0','Bestand 0','Lagerbestand: 0','Lagerbestand 0','0 Stück','0 Stk','0 Stk.','0 szt.','0 szt','0 pcs','0','Verfügbar: 0','Verfügbar: 0 Stück','Lager: 0','Lager: nein','Lieferbar: Nein','Verfügbar: Nein','Lieferbar: nein','nein','Nein','no','No','false','rot','out of stock','Out of stock','OUT OF STOCK','Out-of-stock','outofstock','sold out','Sold Out','sold-out','soldout','unavailable','Unavailable','not available','Not available','not in stock','Not in stock','not currently available','currently unavailable','Currently unavailable','no stock','No stock','no longer available','No longer available','not available for delivery','niedostępny','Niedostępny','niedostepny','brak','Brak','BRAK','brak w magazynie','Brak na stanie','nie ma na stanie','Nie ma na stanie','chwilowo niedostępny','chwilowo brak','wyprzedane','Artikel wird nicht mehr geführt','abgekündigt','discontinued','Discontinued','Artikel nicht mehr lieferbar','<span>nicht lieferbar</span>',"nicht\nlieferbar","nicht&nbsp;lieferbar",'nicht lieferbar!','Leider nicht lieferbar','Leider ausverkauft','Dieser Artikel ist leider nicht mehr lieferbar','Dieser Artikel ist nicht mehr verfügbar','Artikel derzeit nicht verfügbar','Artikel nicht verfügbar','Zurzeit nicht lieferbar','zur zeit nicht lieferbar','z.Zt. nicht lieferbar','Nicht lieferbar (Auslaufartikel)','nicht mehr im Sortiment','Produkt nicht mehr verfügbar','Produkt ist nicht verfügbar','Nicht verfügbar','Teil nicht lieferbar','Hersteller kann nicht liefern','vom Hersteller nicht lieferbar','nicht lieferbar - Nachfolger siehe unten','Lieferstopp','Liefersperre','Lieferung nicht möglich','nicht bestellbar','Nicht mehr bestellbar','keine Lieferung möglich','nicht erhältlich','Nicht erhältlich','nicht mehr erhältlich','not in stock - discontinued','is not in stock','currently not in stock','temporarily out of stock','Temporarily unavailable','item unavailable','no longer in stock','Nicht lagernd','nicht lagernd','Aktuell nicht lagernd','kein Lager','keinen Bestand','Bestand: keiner','verkauft','Verkauft','Out Of Stock - Notify me','Sold out - email me when available','Nicht verfügbar - lieferbar ab Hersteller','not available for delivery, pickup in store available','Not available for delivery','nicht lieferbar, Abholung in Filiale möglich','Lagerbestand: 0 Stück','Verfügbarkeit: nicht lieferbar','Availability: Out of Stock','0 Stück verfügbar','0 verfügbar','Verfügbar: 0 St.','Bestand: 0 Stück','Bestand : 0','verfügbar: nein','Lieferbar: Nein','available: no','in stock: no','In Stock: No','Stock: 0','stock 0','Stock: no','Verfügbar:Nein','Lagerbestand:0','nicht verfügbar im Lager','nie dostępny','Produkt niedostępny','produkt jest niedostępny','niedostępny w magazynie','brak towaru','Brak towaru','nie ma w magazynie','nie ma towaru','towar niedostępny','Obecnie niedostępny','chwilowo niedostępny','Brak w magazynie','brak na magazynie','Brak produktu']);
$add(null,['Auf Anfrage','auf Anfrage','AUF ANFRAGE','Bestellware','auf Bestellung','Auf Bestellung','na zamówienie','Na zamówienie','na zapytanie','on request','On request','available to order','Available to order','Verfügbarkeit prüfen','bitte anrufen','Bitte anrufen','Bitte anfragen','rückfragen','k. A.','n/a','','siehe Detailseite','Preis auf Anfrage','Lieferzeit auf Anfrage','nach Absprache','Lieferzeit: auf Anfrage','auf Bestellung lieferbar','lieferbar auf Anfrage','Lieferbar auf Bestellung','Verfügbar auf Bestellung','verfügbar auf Anfrage','Bestellartikel','Sonderbestellung','Streckengeschäft','Verfügbarkeit unbekannt','Verfügbarkeit: unbekannt','Verfügbarkeit wird geprüft','Verfügbarkeit bitte prüfen','Verfügbarkeit: bitte prüfen','prüfen','dostępny na zamówienie','dostępny na zapytanie','Dostępność: na zamówienie','Availability: on request','available on request','Available upon request','Lieferbar nach Rücksprache','Rückfrage erforderlich','Preis und Verfügbarkeit auf Anfrage','Verfügbarkeit auf Anfrage','Auslaufartikel','nicht nur auf Anfrage lieferbar','Lieferzeit 1-2 Werktage','Lieferzeit 3-5 Werktage']);
// Entscheidungen der Korrekturrunde in ihren eigenen Worten: Verneinung im Satzteil, Beschriftungen, „Verfügbarkeit“, neue Wörter
$add(false, ['Produkt nie jest dostępny', 'nie jest dostępny', 'nie mamy na stanie', 'Towar nie jest dostępny w magazynie', "isn't available", "isn't in stock",
             'not yet available', 'not readily available', 'No items in stock', 'no items available', 'none available', 'no longer available', 'no longer in stock',
             'Kein Artikel auf Lager', 'Keine Ware auf Lager', 'keine Ware verfügbar', 'nichts auf Lager', 'nirgends verfügbar', 'nicht direkt lieferbar',
             'nicht kurzfristig lieferbar', 'nicht bei uns auf Lager', 'n. lieferbar', 'wyprzedane', 'abgekündigt', 'discontinued', 'Lieferstopp', 'nicht erhältlich',
             'nicht bestellbar', 'wird nicht mehr geführt', 'kein Lager', 'keinen Bestand', 'Out-of-stock', 'sold-out',
             'Lieferbar: Nein', 'Verfügbar: Nein', 'Verfügbar: 0', '0 verfügbar', 'Verfügbar: 0 St.', 'available: no', 'available: 0', 'in stock: no', 'In stock: 0', '0 in stock',
             'Bestand: 0', 'Bestand 0', 'Lager: 0', 'Lager: nein', 'Stock: 0', 'Stock: no', 'nicht<br>lieferbar', 'nicht&#160;lieferbar', 'Kein&nbsp;Lagerbestand',
             'derzeit nicht verfügbar', 'zurzeit nicht verfügbar', 'momentan nicht verfügbar', 'nicht mehr auf Lager', '0 Stück', 'brak w magazynie', 'niedostępny',
             'not currently available', 'currently unavailable', 'no stock', 'Out of stock', 'sold out']);
$add(null, ['Verfügbarkeit: auf Anfrage', 'Verfügbarkeit auf Anfrage', 'Preis und Verfügbarkeit auf Anfrage', 'Verfügbarkeit prüfen', 'Verfügbarkeit: unbekannt',
            'Verfügbarkeit bitte prüfen', 'Verfügbarkeit anfragen', 'Available upon request', 'Dostępność: na zamówienie', 'Auslaufartikel', 'Verfügbar: auf Anfrage',
            'Lieferbar: auf Anfrage', 'Availability: on request', 'Auf Anfrage', 'Bestellware', 'auf Bestellung', 'na zamówienie', 'on request', 'available to order']);
$add(true, ['nicht ausverkauft', '>10 Stück', '1 Stück', 'auf Lager', 'für Morgen >10 Stück', 'in 6 Tagen 2 Stück', 'Sofort lieferbar, nicht in Filiale Berlin',
            'Nur noch 2 Stück – nicht mehr lange lieferbar', 'kein Versand am Wochenende, Ware auf Lager', 'Auf&nbsp;Lager', '<b>Auf</b>&nbsp;Lager', 'available, not for long',
            'Verfügbare Ware in Ihrer Filiale 0 Stück für Morgen >10 Stück', 'für Morgen 0 Stück in 6 Tagen 2 Stück', 'Lieferbar 0 Tage', 'Lieferbar: 3 Tage']);
$wrong = [];
foreach ($table as [$text, $want]) {
    $got = partSearchAvailability($text, $hints);
    if ($got['available'] !== $want) $wrong[] = [$text, $want, $got['available']];
    // unbekannt oder nicht lieferbar: keine Staffel aus dem Text allein (außer einer ausdrücklichen „Lieferzeit 3-5 Werktage“)
    if ($want !== true && !str_starts_with($text, 'Lieferzeit ') && partSearchTiers($got, '', $hints, $day) !== []) $wrong[] = [$text, 'keine Staffel', partSearchTiers($got, '', $hints, $day)];
}
check(count($table).' Verfügbarkeitstexte der Portale, alle wie erwartet', !$wrong, array_slice($wrong, 0, 8));
$stock160 = partSearchAvailability('nicht&#160;lieferbar', $hints);
check('„nicht&#160;lieferbar“ ist kein Bestand 160', $stock160['available'] === false && $stock160['stock'] === null && $stock160['text'] === 'nicht lieferbar', $stock160);
check('Texte werden vor dem Lesen bereinigt (Tags, Entitäten, geschützte Leerzeichen)',
      partSearchReadable("<p>nicht&nbsp;<b>lieferbar</b></p>\n&amp; 2&nbsp;Stück\u{00A0}x") === 'nicht lieferbar & 2 Stück x', partSearchReadable("<p>nicht&nbsp;<b>lieferbar</b></p>\n&amp; 2&nbsp;Stück\u{00A0}x"));

// Stückzahl nur mit Stückwort oder ohne Einheit
foreach ([['24h', null, null], ['48 h', null, null], ['3 Tage', null, null], ['1 Woche', null, null], ['2 dni', null, null], ['In stock - ships within 24 hours', true, null],
          ['12 szt.', true, 12.0], ['4 Stück', true, 4.0], ['10+', true, 10.0], ['5 pcs', true, 5.0], ['7', true, 7.0]] as [$text, $available, $stock]) {
    $a = partSearchAvailability($text, $hints);
    check("Stückzahl „{$text}“", $a['available'] === $available && $a['stock'] === $stock, $a);
}

// Ankunft und Deckung für eine Menge (wie part_search_qty_arrival_lxcars in der Datenbank)
$tiersA = [['days' => 0, 'qty' => 1, 'arrival' => '2026-12-28'], ['days' => 1, 'qty' => 10, 'more' => true, 'arrival' => '2026-12-29'], ['days' => 6, 'qty' => 2, 'arrival' => '2027-01-04']];
$tiersB = [['qty' => 2, 'arrival' => '2026-12-28'], ['qty' => 1, 'arrival' => '2026-12-31']];
foreach ([
    ['1 Stück in der Filiale', $tiersA, 1, ['2026-12-28', false, null]],
    ['4 Stück: die Staffel „mehr als 10“ reicht', $tiersA, 4, ['2026-12-29', false, null]],
    ['2 sofort + 1 später, Bedarf 3', $tiersB, 3, ['2026-12-31', false, 3.0]],
    ['2 sofort + 1 später, Bedarf 4: reicht nicht', $tiersB, 4, [null, true, 3.0]],
    ['Staffel ohne Menge reicht für jede Menge', [['arrival' => '2026-12-28']], 50, ['2026-12-28', false, null]],
    ['keine Staffel: unbekannt, nicht „reicht nicht“', [], 4, [null, false, null]],
    ['Ankunft unbekannt, Menge bekannt zu klein', [['qty' => 2]], 4, [null, true, 2.0]],
    ['Ankunft unbekannt, Menge reicht: unbekannt', [['qty' => 5]], 4, [null, false, 5.0]],
    ['nach Ankunft sortiert, nicht nach Reihenfolge', [['qty' => 3, 'arrival' => '2027-01-05'], ['qty' => 3, 'arrival' => '2026-12-30']], 4, ['2027-01-05', false, 6.0]],
] as [$what, $tiers, $qty, $want]) {
    $r = partSearchQtyArrival($tiers, $qty);
    check("Ankunft für Menge: $what", [$r['arrival'], $r['short'], $r['stock']] === $want, $r);
}
// Treffer-Regel: lieferbar, für die Menge gedeckt und rechtzeitig
$help = fn(array $offer, ?string $needed, float $qty = 1) => partSearchOfferHelps(partSearchArrivals(null, null, [$offer], $qty)[0], $needed, $qty);
foreach ([
    ['nicht lieferbar', ['available' => false, 'tiers' => [['arrival' => '2026-12-28']]], '2026-12-30', 1, false],
    ['gedeckt und rechtzeitig', ['available' => true, 'tiers' => [['qty' => 5, 'arrival' => '2026-12-28']]], '2026-12-30', 4, true],
    ['nicht gedeckt', ['available' => true, 'tiers' => [['qty' => 2, 'arrival' => '2026-12-28']]], '2026-12-30', 4, false],
    ['gedeckt, aber zu spät', ['available' => true, 'tiers' => [['qty' => 5, 'arrival' => '2027-01-05']]], '2026-12-30', 4, false],
    ['ohne Termin zählt jede bekannte Ankunft', ['available' => null, 'tiers' => [['arrival' => '2027-03-01']]], null, 1, true],
    ['Ankunft unbekannt, ausdrücklich lieferbar', ['available' => true, 'tiers' => []], '2026-12-30', 1, true],
    ['Ankunft unbekannt, Verfügbarkeit unbekannt', ['available' => null, 'tiers' => []], '2026-12-30', 1, false],
    ['ohne jede Angabe, ohne Termin', ['available' => null, 'tiers' => []], null, 1, false],
    ['Menge nur über spätere Staffel gedeckt', ['available' => true, 'tiers' => [['qty' => 1, 'arrival' => '2026-12-28'], ['qty' => 5, 'arrival' => '2027-01-05']]], '2026-12-30', 4, false],
    ['andere Nummer ist ein echter Treffer', ['available' => true, 'exact' => false, 'tiers' => [['arrival' => '2026-12-28']]], '2026-12-30', 1, true],
] as [$what, $offer, $needed, $qty, $want]) {
    check("Treffer-Regel: $what", $help($offer, $needed, (float)$qty) === $want);
}
$arrived = partSearchArrivals(null, null, [['available' => true, 'tiers' => [['qty' => 2, 'arrival' => '2026-12-28']]]], 4)[0];
check('Angebot trägt arrival, short und tiers_stock', $arrived['arrival'] === null && $arrived['short'] === true && $arrived['tiers_stock'] === 2.0 && $arrived['arrival_first'] === '2026-12-28', $arrived);
check('Menge der Anfrage: 1 bis 9999, Vorgabe 1', partSearchQty([]) === 1.0 && partSearchQty(['qty' => '4']) === 4.0 && partSearchQty(['qty' => 0]) === 1.0
      && partSearchQty(['qty' => 99999]) === 9999.0 && partSearchQty(['qty' => 'x']) === 1.0 && partSearchQty(['qty' => -3]) === 1.0);

// KI-Stufe mit nachgestellter Antwort: Fundstellen als sources (ohne Doppelte, höchstens 8, nur http/https, Titel gekürzt)
$hits = [];
foreach (range(1, 10) as $n) $hits[] = ['type' => 'web_search_result', 'url' => "https://www.shop$n.example/teil/$n", 'title' => $n === 1 ? str_repeat('Ä', 200) : "Seite $n"];
array_splice($hits, 1, 0, [['type' => 'web_search_result', 'url' => 'https://shop1.example/teil/1/', 'title' => 'Doppelt'], ['type' => 'web_search_result', 'url' => 'ftp://shop.example/x', 'title' => 'FTP']]);
$answer = json_encode(['part' => 'Bremsscheibe', 'numbers' => [['number' => '09.9772.11', 'brand' => 'BREMBO', 'oe' => false, 'note' => '']], 'notes' => '',
                        'offers' => [['shop' => 'Shop', 'number' => 'X1', 'price' => 10, 'currency' => 'EUR', 'gross' => true, 'available' => true, 'delivery' => '', 'url' => 'https://shop2.example/teil/2']]]);
$reply = ['status' => 200, 'body' => json_encode(['stop_reason' => 'end_turn', 'content' => [['type' => 'web_search_tool_result', 'content' => $hits], ['type' => 'text', 'text' => $answer]]])];
$ai = partSearchAi(['anthropic_api_key' => 'test'], 'Bremsscheibe vorne', ['marke' => 'VW'], $context + ['vat' => 19.0]);
$ai->current();
$ai->send($reply);
$aiResult = $ai->getReturn();
$urls = array_column($aiResult['sources'] ?? [], 'url');
check('KI: sources höchstens 8, ohne Doppelte, nur http/https', count($urls) === 8 && $urls[0] === 'https://www.shop1.example/teil/1' && !in_array('ftp://shop.example/x', $urls, true) && $urls === array_unique($urls), $urls);
check('KI: Titel auf 120 Zeichen gekürzt', mb_strlen($aiResult['sources'][0]['title'] ?? '') === 120 && ($aiResult['sources'][1]['title'] ?? '') === 'Seite 2', $aiResult['sources'][1] ?? null);
check('KI: Angebot und Nummern bleiben', count($aiResult['offers']) === 1 && $aiResult['offers'][0]['url'] === 'https://shop2.example/teil/2' && count($aiResult['numbers']) === 1, $aiResult);

// Dasselbe durch den Abruf hindurch, gegen die nachgebaute KI (/ki in portale.mjs): Fundstellen ohne die unbrauchbare und
// die doppelte, das Angebot mit Adresse; das Angebot, dessen Seite in keiner Fundstelle steht, fällt weg
putenv("OSERP_PART_SEARCH_AI_URL=$base/ki/v1/messages");
check('KI: Adresse lässt sich im Test auf den eigenen Rechner umbiegen', partSearchAiUrl() === "$base/ki/v1/messages", partSearchAiUrl());
[$viaPortal, $aiError] = one(partSearchAi(['anthropic_api_key' => 'test'], 'XY 4711', null, $context + ['vat' => 19.0]), 20);
// Die dritte Fundstelle („Doppelt“) hat denselben Pfad, aber eine andere Query: sie zählt als eigene Seite
check('KI über die nachgebaute Schnittstelle: 3 Fundstellen, 1 Angebot mit Adresse, 2 Nummern',
      !$aiError && array_column($viaPortal['sources'] ?? [], 'url') === ["$base/ki/seite/angebot?nr=XY%204711", "$base/ki/seite/forum", "$base/ki/seite/angebot/?nr=doppelt"]
      && count($viaPortal['offers']) === 1 && $viaPortal['offers'][0]['url'] === "$base/ki/seite/angebot?nr=XY%204711" && $viaPortal['offers'][0]['shop'] === 'Teile-Fuchs'
      && ($viaPortal['offers'][0]['available'] ?? null) === true && count($viaPortal['numbers']) === 2 && $stats()['ai']['calls'] === 1
      // Preis 23,80 brutto = 20 netto; Versand 4,90 brutto = 4,12 netto (das Feld shipping ist immer netto)
      && $viaPortal['offers'][0]['price'] === 20.0 && $viaPortal['offers'][0]['shipping'] === 4.12,
      $aiError ? $aiError->getMessage() : $viaPortal);
[$nothing, $aiError] = one(partSearchAi(['anthropic_api_key' => 'test'], 'NIX 1', null, $context + ['vat' => 19.0]), 20);
check('KI findet nichts: leer, kein Fehler', !$aiError && $nothing['offers'] === [] && $nothing['numbers'] === [] && $nothing['sources'] === [], $aiError ? $aiError->getMessage() : $nothing);
// Der Schlüssel darf nie an eine andere Adresse gehen: fremde Adresse, https am eigenen Rechner und fehlender Schalter gelten nicht
$real = [];
foreach (['https://example.com/v1/messages', 'http://127.0.0.1.example.com:80/v1/messages', "https://127.0.0.1:$port/ki/v1/messages", 'http://192.168.0.1:80/x'] as $other) {
    putenv("OSERP_PART_SEARCH_AI_URL=$other");
    $real[] = partSearchAiUrl();
}
putenv("OSERP_PART_SEARCH_AI_URL=$base/ki/v1/messages");
putenv('OSERP_PART_SEARCH_ALLOW_LOOPBACK=0');
$real[] = partSearchAiUrl();
putenv('OSERP_PART_SEARCH_ALLOW_LOOPBACK=1');
putenv('OSERP_PART_SEARCH_AI_URL');
$real[] = partSearchAiUrl();
check('KI: sonst immer die echte Adresse', array_unique($real) === [PART_SEARCH_AI_URL], $real);

// „nicht lieferbar“ wird nicht durch irgendeine Zeitangabe zu „lieferbar“: nur eine echte Lieferaussage kippt es
$offerOf = function (string $availability, string $delivery = '', array $recipe = [], array $extra = []) use ($hints, $day) {
    $o = partSearchOffers($recipe + ['gross' => false, 'currency' => 'EUR', 'result' => [['step' => 's', 'type' => 'json', 'rows' => ['items', '*'],
        'fields' => ['number' => ['n'], 'price' => ['p'], 'availability' => ['a'], 'delivery' => ['d'], 'shipping' => ['s']]]]],
        ['s' => ['body' => json_encode(['items' => [array_replace(['n' => 'ABC123', 'p' => 10, 'a' => $availability, 'd' => $delivery], $extra)]])]], 'ABC123', ['hints' => $hints, 'rates' => [], 'today' => $day]);
    return $o[0] ?? null;
};
$wrong = [];
foreach (['Ausverkauft seit 12.12.', 'Derzeit nicht lieferbar. Aktualisiert am 23.12.2026', 'Nicht verfügbar – Abholung morgen nicht möglich',
          'nicht lieferbar, Angebot gültig bis 31.12.', 'Out of stock - last seen in stock 3 days ago', 'nicht mehr lieferbar (seit 2 Wochen)', 'Currently unavailable. Check back tomorrow',
          'Ausverkauft vor 2 Wochen', 'nicht lieferbar, valid until 31.12.', 'sold out, updated 3 days ago'] as $text) {
    $o = $offerOf($text);
    if ($o['available'] !== false || $o['tiers'] !== [] || partSearchOfferHelps(partSearchArrivals(null, null, [$o])[0], null)) $wrong[] = [$text, $o['available'], $o['tiers']];
}
check('nicht lieferbar mit Zeitangabe, die etwas anderes meint: bleibt nicht lieferbar, keine Staffel, kein Treffer', !$wrong, $wrong);
foreach ([['Nicht auf Lager – lieferbar in 5 Tagen', [['days' => 5, 'firm' => true]]], ['nicht vorrätig, Lieferzeit 3 Tage', [['days' => 3, 'firm' => true]]],
          ['out of stock, ships in 5 days', [['days' => 5]]], ['Nicht auf Lager. Lieferbar ab Mittwoch', [['date' => '2026-12-30', 'firm' => true]]]] as [$text, $want]) {
    $o = $offerOf($text);
    check("nicht lieferbar, aber echte Lieferaussage „{$text}“ → lieferbar mit Staffel", $o['available'] === true && $o['tiers'] == $want, [$o['available'], $o['tiers']]);
}
$o = $offerOf('nicht lieferbar', 'Lieferzeit 3-5 Werktage');
check('nicht lieferbar bleibt es auch mit Standard-Lieferzeit im Liefertext des Portals', $o['available'] === false && $o['tiers'] === [], [$o['available'], $o['tiers']]);

// Wiederverfügbarkeit: „nicht lieferbar, aber wieder ab einem Tag“ ist ein Angebot mit später Ankunft (Staffel ohne Menge:
// der Händler sagt „frühestens ab“); Auslauf, Stand und Öffnungszeiten sind keine Wiederkehr
$wrong = [];
foreach ([['Zur Zeit nicht lieferbar, voraussichtlich ab 15.01.2027', ['date' => '2027-01-15']], ['Nicht auf Lager – wieder verfügbar ab 12.01.', ['date' => '2027-01-12']],
          ['Ausverkauft, Nachschub erwartet am 12.01.2027', ['date' => '2027-01-12']], ['Derzeit nicht lieferbar. Wareneingang voraussichtlich in 5 Tagen', ['days' => 5]],
          ['nicht vorrätig, wieder lieferbar in 2 Wochen', ['days' => 14]], ['out of stock, expected back 15.01.2027', ['date' => '2027-01-15']],
          ['Out of stock. Back in stock in 3 days', ['days' => 3]], ['sold out – restock in 2 weeks', ['days' => 14]], ['unavailable, ETA 5 days', ['days' => 5]],
          ['niedostępny, dostawa od 15.01.2027', ['date' => '2027-01-15']], ['brak w magazynie, dostępny za 3 dni', ['days' => 3]]] as [$text, $want]) {
    $o = $offerOf($text);
    $tier = $o['tiers'][0] ?? [];
    if ($o['available'] !== true || count($o['tiers']) !== 1 || array_intersect_key($tier, $want) != $want || isset($tier['qty'])) $wrong[] = [$text, $o['available'], $o['tiers']];
}
check('Wiederverfügbarkeit: „nicht lieferbar, wieder ab Tag X“ wird lieferbar mit Staffel ohne Menge', !$wrong, $wrong);
$wrong = [];
foreach (['Ausverkauft seit 12.12.', 'nicht lieferbar, Stand 20.12.2026', 'Zur Zeit nicht lieferbar', 'voraussichtlich nicht mehr lieferbar', 'nicht lieferbar, zuletzt verfügbar am 01.12.',
          'Nicht lieferbar. Öffnungszeiten ab 8 Uhr', 'nicht mehr lieferbar ab 01.01.2027', 'Liefertermin unbekannt', 'wieder verfügbar: unbekannt', 'Nicht lieferbar - nicht erwartet am 12.01.2027'] as $text) {
    $o = $offerOf($text);
    $a = partSearchAvailability($text, $hints);
    if ($o['available'] === true || $o['tiers'] !== [] || ($a['available'] === true)) $wrong[] = [$text, $o['available'], $o['tiers']];
}
check('Keine Wiederkehr: Stand, Vergangenheit, Auslauf, Öffnungszeiten, unbekannt bleiben ohne Staffel und nie lieferbar', !$wrong, $wrong);
check('Wiederkehr zählt als später zu spät für „gebraucht bis“: Ankunft liegt nach der Staffel', ($offerOf('Nicht auf Lager – wieder verfügbar ab 12.01.')['tiers'][0]['date'] ?? '') === '2027-01-12');

// Lieferbeschränkungen sind keine Aussage über den Bestand: allein unbekannt, ein positives Zeichen heben sie nicht auf
$wrong = [];
foreach ([['Auf Lager. Nicht lieferbar nach Österreich', true], ['Sofort lieferbar, kein Versand an Packstationen', true], ['lieferbar – keine Lieferung auf Inseln', true],
          ['In stock. Does not ship to Switzerland', true], ['available, no delivery to PO boxes', true], ['Auf Lager, Expressversand nicht möglich', true], ['Lagernd. Abholung nicht möglich', true],
          ['Nicht lieferbar nach Österreich', null], ['Kein Versand in die Schweiz', null], ['Lieferung nur innerhalb Deutschlands', null], ['Nicht lieferbar in die Schweiz', null], ['nicht lieferbar per Express', null],
          ['Nicht lieferbar', false], ['Nicht lieferbar. Versand nach Österreich möglich', false], ['Derzeit nicht lieferbar in dieser Ausführung', false], ['nicht lieferbar an Lager', false],
          ['Kein Lagerbestand', false], ['Lieferung nicht möglich', false], ['kann nicht geliefert werden', false], ['nicht lieferbar, Lieferung nach Österreich möglich', false]] as [$text, $want]) {
    $got = partSearchAvailability($text, $hints);
    if ($got['available'] !== $want || ($want !== true && partSearchTiers($got, '', $hints, $day) !== [])) $wrong[] = [$text, $want, $got['available']];
}
check('Lieferbeschränkungen: allein unbekannt, neben einem positiven Zeichen lieferbar, sonst unverändert', !$wrong, $wrong);
check('Datum in der Vergangenheit ist keine Staffel; ein Datum von heute oder später schon',
      partSearchTiers(['available' => true, 'stock' => null, 'text' => 'lieferbar ab 12.12.'], '', $hints, $day) === [['days' => 0]]
      && partSearchTiers(['available' => true, 'stock' => null, 'text' => 'lieferbar ab 24.12.2026'], '', $hints, $day) === [['date' => '2026-12-24', 'firm' => true]],
      partSearchTiers(['available' => true, 'stock' => null, 'text' => 'lieferbar ab 12.12.'], '', $hints, $day));

// Verneinte Mengen- und Lagerangaben: jedes Wort für Lager oder Verfügbarkeit, mit oder ohne Menge/Anzahl/Bestand,
// zusammen mit einem Nein-Wert oder 0 ist nicht lieferbar (Wortfeld mal Wertfeld) — und echte Mengen bleiben lieferbar
$stockWords = ['Lagernd', 'Vorrätig', 'Verfügbar', 'Lieferbar', 'Auf Lager', 'Im Lager', 'Am Lager', 'Lagerbestand', 'Bestand', 'Lager', 'Verfügbare Menge', 'Lieferbare Menge', 'Verfügbare Stückzahl',
               'Verfügbare Anzahl', 'Lagermenge', 'Available', 'In stock', 'Stock', 'Available quantity', 'Available qty', 'On hand', 'Dostępny', 'Dostępne', 'W magazynie', 'Na stanie', 'Na magazynie',
               'Dostępna ilość', 'Stan magazynowy', 'Verfügbarkeit', 'Availability', 'Lagerverfügbarkeit', 'Sofort lieferbar', 'Sofort verfügbar', 'Lieferbar ab Lager', 'Online verfügbar', 'Verfügbar im Lager',
               'Lieferbarkeit', 'In stock quantity', 'Stock on hand', 'Inventory'];
$noValues = ['nein', 'Nein', '0', 'keine', 'kein', 'none', 'no', 'No', 'nie', '-', '–', 'leer', 'out', 'false', 'nil', 'brak'];
$wrong = [];
foreach ($stockWords as $word) {
    foreach ($noValues as $value) {
        $got = partSearchAvailability("$word: $value", $hints);
        if ($got['available'] === true) $wrong[] = "$word: $value";
    }
}
check(count($stockWords).' Lager- und Verfügbarkeitswörter × '.count($noValues).' Nein-Werte: nie lieferbar', !$wrong, array_slice($wrong, 0, 8));
$wrong = [];
foreach (['Lagernd: nein', 'Lagernd: 0', 'Vorrätig: nein', 'Vorrätig: 0', 'Verfügbare Menge: 0', 'Lieferbare Menge: 0', 'Verfügbare Stückzahl: 0', 'Verfügbare Anzahl: 0', 'Available quantity: 0', 'Available quantity: none',
          'Available quantity: nil', 'Available qty: 0', 'Dostępna ilość: 0', 'On hand: 0', 'W magazynie: nein', 'Na stanie: 0', '0 units in stock', '0 Stück auf Lager', '0 pieces available', '0 szt. na stanie',
          'Verfügbar: keine', 'Auf Lager: leer', 'Dostępny: nie', 'Lagernd: out', 'Lagerbestand: kein', 'Verfügbar: –', 'Lager: -', 'Lagernd = nein', 'Inventory 0', 'Lieferbarkeit: nein'] as $text) {
    if (partSearchAvailability($text, $hints)['available'] !== false) $wrong[] = $text;
}
check('verneinte Mengen- und Lagerangaben sind nicht lieferbar („Lagernd: nein“, „Verfügbare Menge: 0“, „0 units in stock“ …)', !$wrong, $wrong);
$wrong = [];
foreach ([['Lagernd: 5', 5.0], ['Verfügbare Menge: 12', 12.0], ['On hand: 3', 3.0], ['Vorrätig: 7', 7.0], ['Available quantity: 20', 20.0], ['Na stanie: 5', 5.0], ['W magazynie: 5', 5.0], ['Auf Lager: ja', null], ['Lagernd: ja', null],
          ['Lieferbar: Ja', null], ['Verfügbar: yes', null], ['Auf Lager, keine Rückgabe', null], ['Lieferbar keine Versandkosten', null], ['Lagernd, kein Versand am Wochenende', null], ['In stock, no returns', null],
          ['Lagernd: 0 Tage', null], ['Lieferbar: 0 Werktage', null], ['Stock: 10 pcs', 10.0]] as [$text, $stock]) {
    $got = partSearchAvailability($text, $hints);
    if ($got['available'] !== true || $got['stock'] !== $stock) $wrong[] = [$text, $got['available'], $got['stock']];
}
check('echte Mengen und Ja-Werte bleiben lieferbar, mit Bestand', !$wrong, $wrong);
$wrong = [];
foreach (['Lagerbestand: keine Angabe', 'Bestand: keine Auskunft', 'Lagerbestand: unbekannt'] as $text) {
    if (partSearchAvailability($text, $hints)['available'] !== null) $wrong[] = [$text, partSearchAvailability($text, $hints)['available']];
}
check('„keine Angabe“ und „unbekannt“ sind keine Verneinung', !$wrong, $wrong);

// Noch nicht lieferbar: „bald“, „demnächst“, „in Kürze“, „soon“ ist nicht lieferbar, ohne Staffel (außer mit Zeitangabe);
// Vorbestellung und Rückstand sind unbekannt
$wrong = [];
foreach ([['Bald verfügbar', false], ['Bald lieferbar', false], ['In Kürze lieferbar', false], ['Demnächst verfügbar', false], ['Demnächst lieferbar', false], ['Wkrótce dostępny', false], ['Dostępny wkrótce', false],
          ['Available soon', false], ['Will be available soon', false], ['Coming soon', false], ['Nicht bald verfügbar', false], ['Verfügbar nach Vorbestellung', null], ['Lieferbar nach Vorbestellung', null],
          ['Lieferbar auf Vorbestellung', null], ['Available for pre-order', null], ['Pre-order', null], ['Backorder', null], ['Available on backorder', null], ['Na zamówienie', null], ['Dostępny na zamówienie', null],
          ['Sofort lieferbar', true], ['Verfügbar in 3 Tagen', true], ['Lieferbar, bald wieder Aktion', true], ['Verfügbar: bald nach Hause', true]] as [$text, $want]) {
    $got = partSearchAvailability($text, $hints);
    if ($got['available'] !== $want || ($want !== true && partSearchTiers($got, '', $hints, $day) !== [])) $wrong[] = [$text, $want, $got['available']];
}
check('„bald/demnächst/in Kürze verfügbar“ ist nicht lieferbar ohne Staffel; Vorbestellung und Rückstand unbekannt', !$wrong, $wrong);
foreach ([['Bald verfügbar ab 12.01.2027', ['date' => '2027-01-12']], ['Demnächst lieferbar in 5 Tagen', ['days' => 5]]] as [$text, $want]) {
    $got = partSearchAvailability($text, $hints);
    $tiers = partSearchTiers($got, '', $hints, $day, true);
    check("„{$text}“: nicht lieferbar, mit Zeitangabe wie eine Wiederverfügbarkeit", $got['available'] === false && count($tiers) === 1 && array_intersect_key($tiers[0], $want) == $want && !isset($tiers[0]['qty']), $tiers);
}

// Eine Zeitangabe mit einer Verneinung dahinter im selben Satzteil („Lieferung in 3 Tagen nicht möglich“) ist keine Lieferaussage;
// „erwartet“ zählt nur, wenn es sich auf die Ware bezieht
$tiersOf = fn(string $text) => partSearchTiers(partSearchAvailability($text, $hints), '', $hints, $day, true);
$wrong = [];
foreach (['nicht lieferbar, Lieferung in 3 Tagen nicht möglich', 'ausverkauft - Lieferung innerhalb von 3 Tagen leider nicht möglich', 'nicht lieferbar, Versand ab Lager in 3 Tagen nicht möglich',
          'Out of stock. Delivery within 3 days not possible', 'Out of stock, delivery in 5 days impossible', 'Brak, dostawa w 3 dni niemożliwa', 'ausverkauft, Lieferung am 15.01.2027 nicht garantiert',
          'Out of stock, shipping in 2 days isn\'t possible', 'ausverkauft, Nachfolger erwartet am 15.01.2027', 'Out of stock - price update expected 2027-01-10', 'ausverkauft, Preisaktion erwartet in 5 Tagen',
          'ausverkauft, Gutschrift erwartet in 3 Tagen', 'Sold out. Your order is expected on 28.12.', 'Out of stock, your previous order expected in 3 days', 'ausverkauft, Ihre Retoure erwartet in 3 Tagen',
          'nicht lieferbar, Preiserhöhung voraussichtlich ab 01.02.2027'] as $text) {
    if ($tiersOf($text) !== []) $wrong[] = [$text, $tiersOf($text)];
}
check('nachgestellte Verneinung und „erwartet“ ohne Bezug zur Ware ergeben keine Staffel', !$wrong, $wrong);
$wrong = [];
foreach ([['nicht lieferbar, Lieferung in 3 Tagen', ['days' => 3]], ['ausverkauft, Lieferung in 3 Tagen, nicht an Packstationen', ['days' => 3]], ['ausverkauft - Lieferung innerhalb von 3 Tagen', ['days' => 3]],
          ['Out of stock. Delivery within 3 days', ['days' => 3]], ['Brak, dostawa w 3 dni', ['days' => 3]], ['ausverkauft, erwartet am 15.01.2027', ['date' => '2027-01-15']],
          ['Out of stock, expected 2027-01-10', ['date' => '2027-01-10']], ['ausverkauft, Ware erwartet in 5 Tagen', ['days' => 5]], ['ausverkauft, voraussichtlich ab 18.01.2027', ['date' => '2027-01-18']],
          ['Brak - oczekiwane 05.02.2027', ['date' => '2027-02-05']], ['ausverkauft, Nachschub erwartet am 20.01.2027', ['date' => '2027-01-20']], ['sold out, new stock expected in 2 weeks', ['days' => 14]],
          ['nicht lieferbar, Lieferzeit ca. 3 Wochen', ['days' => 21]]] as [$text, $want]) {
    $tiers = $tiersOf($text);
    if (count($tiers) !== 1 || array_intersect_key($tiers[0], $want) != $want || isset($tiers[0]['qty'])) $wrong[] = [$text, $tiers];
}
check('Gegenfälle: echte Lieferaussagen und „erwartet“ bei der Ware bleiben Staffeln', !$wrong, $wrong);

// Abkürzungspunkte beenden den Satzteil nicht
$wrong = [];
foreach ([['ausverkauft, Lieferzeit ca. 3 Wochen', 21], ['ausverkauft, Lieferzeit ca. 3 Tage', 3], ['ausverkauft, Lieferzeit ca. 2 Wochen', 14], ['nicht lieferbar, Lieferzeit z. B. 3 Tage', 3], ['nicht lieferbar, Lieferzeit z.B. 3 Tage', 3],
          ['ausverkauft, Lieferzeit inkl. Versand 3 Tage', 3], ['ausverkauft, Lieferzeit max. 5 Tage', 5], ['ausverkauft, Lieferzeit min. 2 Tage', 2], ['ausverkauft, Lieferzeit etwa 4 Tage', 4], ['ausverkauft, Lieferzeit ca. 48 Std.', 2],
          ['ausverkauft, Lieferzeit zzgl. Versand 3 Tage', 3], ['Out of stock, delivery approx. 5 days', 5], ['Out of stock, delivery est. 5 days', 5], ['ausverkauft, Lieferzeit bzw. Wiederbeschaffung 3 Tage', 3],
          ['ausverkauft, Lieferzeit Nr. 3 ca. 3 Tage', 3]] as [$text, $days]) {
    $tiers = $tiersOf($text);
    if (count($tiers) !== 1 || ($tiers[0]['days'] ?? null) !== $days) $wrong[] = [$text, $tiers];
}
check('Abkürzungen mit Punkt („ca.“, „z. B.“, „inkl.“, „max.“, „approx.“ …) beenden den Satzteil nicht', !$wrong, $wrong);
$wrong = [];
foreach (['nicht lieferbar. Rückruf in 3 Tagen', 'ausverkauft. Öffnungszeiten ab 8 Uhr', 'ausverkauft, nicht erwartet am 12.01.2027'] as $text) {
    if ($tiersOf($text) !== []) $wrong[] = [$text, $tiersOf($text)];
}
foreach (['ausverkauft. Lieferung nicht möglich. Lieferung in 3 Tagen', 'nicht lieferbar. Lieferung in 3 Tagen. Abholung nicht möglich', 'Out of stock. No stock. Delivery in 3 days'] as $text) {
    if (($tiersOf($text)[0]['days'] ?? null) !== 3) $wrong[] = [$text, $tiersOf($text)];
}
check('Gegenfall: ein echtes Satzende bleibt ein Satzende (Verneinung im anderen Satz zählt nicht)', !$wrong, $wrong);

// Mengen gehören zu der Zeitangabe ihres eigenen Satzteils, auch ohne Stückwort
$wrong = [];
foreach ([
    ['5 auf Lager, 20 in 14 Tagen', [['days' => 0, 'qty' => 5], ['days' => 14, 'qty' => 20]]],
    ['5 sofort, 20 in 14 Tagen', [['days' => 0, 'qty' => 5], ['days' => 14, 'qty' => 20]]],
    ['5 in stock, 20 in 14 days', [['days' => 0, 'qty' => 5], ['days' => 14, 'qty' => 20]]],
    ['5 in stock now, 20 in 14 days', [['days' => 0, 'qty' => 5], ['days' => 14, 'qty' => 20]]],
    ['5 pcs now, 20 pcs in 2 weeks', [['days' => 0, 'qty' => 5], ['days' => 14, 'qty' => 20]]],
    ['3 pcs immediately, 10 pcs in 5 days', [['days' => 0, 'qty' => 3], ['days' => 5, 'qty' => 10]]],
    ['2 pcs right away, 8 pcs in 3 days', [['days' => 0, 'qty' => 2], ['days' => 3, 'qty' => 8]]],
    ['5 od ręki, 20 za 14 dni', [['days' => 0, 'qty' => 5], ['days' => 14, 'qty' => 20]]],
    ['Sofort 5 / 3 Tage 20 / 10 Tage 50', [['days' => 0, 'qty' => 5], ['days' => 3, 'qty' => 20], ['days' => 10, 'qty' => 50]]],
    ['Sofort 5, 3 Tage: 20, 10 Tage: 50', [['days' => 0, 'qty' => 5], ['days' => 3, 'qty' => 20], ['days' => 10, 'qty' => 50]]],
    ['5 auf Lager, 20 in 3 Wochen, 50 in 6 Wochen', [['days' => 0, 'qty' => 5], ['days' => 21, 'qty' => 20], ['days' => 42, 'qty' => 50]]],
    // eine Menge ohne Zeit daneben oder eine, die zu keiner Zeit passt, wird nicht geraten
    ['auf Lager, 20 in 14 Tagen', [['days' => 0], ['days' => 14, 'qty' => 20]]],
    ['Auf Lager 2 Stück, in 3 Tagen weitere 8 Stück', [['days' => 0, 'qty' => 2], ['days' => 3, 'qty' => 8]]],
    ['für Morgen 0 Stück in 6 Tagen 2 Stück', [['days' => 6, 'qty' => 2]]],
    ['Sofort: 3 Stück, 5 Tage: 10 Stück', [['days' => 0, 'qty' => 3], ['days' => 5, 'qty' => 10]]],
    ['Auf Lager (Art. 4711), in 14 Tagen', [['days' => 0], ['days' => 14]]],
    ['Auf Lager 100%, in 14 Tagen 20 Uhr', [['days' => 0], ['days' => 14]]],
    ['sofort, in 14 Tagen 3 Filialen', [['days' => 0], ['days' => 14]]],
    ['in stock now', [['days' => 0]]],
    ['Now back in stock', [['days' => 0]]],
    ['Sofort ab Lager lieferbar', [['days' => 0]]],
] as [$text, $want]) {
    $got = partSearchTiers(['available' => true, 'stock' => null, 'text' => $text], '', $hints, $day);
    $got = array_map(fn($t) => array_intersect_key($t, ['days' => 1, 'qty' => 1]), $got);
    if ($got != $want) $wrong[] = [$text, $got];
}
check('Mengen ohne Stückwort und mit „now“/„immediately“ gehören zu ihrer Zeit, nie zu einer früheren', !$wrong, $wrong);
$wrong = [];
foreach (['Order now', 'Buy now', 'Shop now', 'Call now for a quote'] as $text) {
    if (partSearchTiers(['available' => null, 'stock' => null, 'text' => $text], '', $hints, $day) !== []) $wrong[] = $text;
}
check('„now“ in einer Aufforderung („Order now“) ist keine Zeitangabe', !$wrong, $wrong);

// Lieferbeschränkung auf Englisch und Polnisch; abschwächende Wörter
$wrong = [];
foreach ([['In stock. Not available for delivery to Austria', true], ['Dostępny w magazynie, brak dostawy za granicę', true], ['Auf Lager, not available for shipping to Switzerland', true],
          ['Not available for delivery to PO boxes', null], ['Brak wysyłki do Austrii', null], ['Niedostępny do Austrii', null], ['Not available for shipping to Austria', null],
          ['Fast ausverkauft, noch 3 auf Lager', true], ['Bald ausverkauft, auf Lager', true], ['Soon sold out, 3 left', true], ['Almost sold out, 2 left', true], ['Beinahe ausverkauft', true], ['Nearly out of stock, 3 left', true], ['Nur noch wenige verfügbar', true],
          ['Auf Lager, nicht verfügbar in Rot', false], ['Auf Lager - Variante B ausverkauft', false], ['Not available for delivery in 3 days', false], ['Ausverkauft', false], ['Out of stock', false],
          ['Brak', false], ['Niedostępny', false]] as [$text, $want]) {
    if (partSearchAvailability($text, $hints)['available'] !== $want) $wrong[] = [$text, $want, partSearchAvailability($text, $hints)['available']];
}
check('Lieferbeschränkung (englisch/polnisch) sagt nichts über den Bestand; „fast ausverkauft“ ist noch zu haben', !$wrong, $wrong);
foreach ([['Fast ausverkauft, noch 3 auf Lager', 3.0], ['Almost sold out, 2 left', 2.0], ['Bestand: 2 (fast ausverkauft)', 2.0]] as [$text, $stock]) {
    check("„{$text}“ nennt den Bestand", partSearchAvailability($text, $hints)['stock'] === $stock, partSearchAvailability($text, $hints));
}

// Ein Datum ohne Jahr ist nie eine Menge; Vergangenes ist nicht lieferbar; Tippfehler „nich“
$wrong = [];
foreach ([['Zuletzt lieferbar am 01.12.', null], ['Zuletzt lieferbar am 1.12.', null], ['Zuletzt lieferbar am 01.12.2026', null], ['War lieferbar bis 20.12.', null], ['Lieferbar bis 20.12.', null],
          ['Lieferbar bis 20.12.2026', null], ['nich lieferbar', false], ['Nich verfügbar', false], ['nich auf Lager', false], ['Auf Lager bis 20.12.2026', null],
          ['Lieferbar bis 05.01.', true], ['Lieferbar bis 05.01.2027', true], ['lieferbar am 05.01.', true], ['Auf Lager', true], ['Lieferbar nicht nur Mo', true]] as [$text, $want]) {
    if (partSearchAvailability($text, $hints)['available'] !== $want) $wrong[] = [$text, $want, partSearchAvailability($text, $hints)['available']];
}
check('Vergangenes („zuletzt“, „war“, „bis“ + vergangener Tag) ist nicht lieferbar; „nich“ verneint', !$wrong, $wrong);
$wrong = [];
foreach (['Auf Lager (Stand: 12.12.2026)', 'Auf Lager - Stand 20.12.2026', 'Auf Lager seit 12.12.2026', 'Auf Lager. Preis gültig bis 31.12.2026', 'Auf Lager, aktualisiert am 1.12.', 'Lieferbar, Stand 03.12.'] as $text) {
    $got = partSearchAvailability($text, $hints);
    if ($got['available'] !== true || $got['stock'] !== null) $wrong[] = [$text, $got];
}
check('Ein Datum ist nie ein Bestand („Auf Lager seit 12.12.2026“ hat keinen Bestand 12)', !$wrong, $wrong);
check('Laufzeit: 100000 Zeichen mit neuen Mustern', (function () use ($hints, $day) {
    $start = microtime(true);
    foreach ([str_repeat('nicht ', 16000), str_repeat('5 auf Lager, 20 in 14 Tagen ', 4000), str_repeat('ca. ', 25000), str_repeat('Lagernd: ', 11000), str_repeat('fast ', 20000), str_repeat('Lieferung nicht möglich, ', 4000).' ausverkauft'] as $long) {
        $a = partSearchAvailability($long, $hints);
        partSearchTiers($a, $long, $hints, $day);
        partSearchTiers($a, '', $hints, $day, true);
    }
    return microtime(true) - $start < 0.5;
})());

check('Laufzeit: lange Texte mit Mengen im Zulauf, beim Hersteller und Bestandszahlen', (function () use ($hints, $day) {
    $start = microtime(true);
    foreach ([str_repeat('12 Stück im Zulauf, ', 5000), str_repeat('Auf Lager: 5, ', 7000), str_repeat('Herstellerlager: 12 Stück, auf Lager: 5 Stück, weitere in 3 Tagen ', 1500), str_repeat('Zulauf ', 14000),
              str_repeat('12 Stück ', 11000).'im Zulauf', str_repeat('weitere noch ', 8000).'12 Stück im Zulauf', 'Zulauf: '.str_repeat('1', 100000), str_repeat('ä', 50000).' 12 Stück im Zulauf',
              str_repeat('Auf Lager: 5 in 3 Tagen, ', 4000)] as $long) {
        $a = partSearchAvailability($long, $hints);
        partSearchTiers($a, $long, $hints, $day);
        partSearchTiers($a, '', $hints, $day, true);
    }
    return microtime(true) - $start < 0.5;
})());

// ── Bald/soon, Zulauf-Wörter, Vorbestellung, Abschwächer ──
$avail = fn(string $text) => partSearchAvailability($text, $hints);
$tiersDelivery = fn(string $text) => partSearchTiers(partSearchAvailability($text, $hints), '', $hints, $day, true);
$wrong = [];
foreach (['Bald vorrätig', 'Demnächst vorrätig', 'In Kürze vorrätig', 'Bald lagernd', 'Demnächst lagernd', 'Bald wieder vorrätig', 'Bald wieder auf Lager', 'Bald jetzt wieder lieferbar', 'Wkrótce w magazynie', 'Wkrótce na stanie',
          'Wkrótce na magazynie', 'Wkrótce będzie dostępny', 'Wkrótce ponownie dostępny', 'Soon back in stock', 'Soon again available', 'Soon to be available', 'Soon in stock', 'Back in stock soon', 'Back in stock very soon',
          'Available very soon', 'Shortly available', 'Soon very available', 'Dostępny wkrótce', 'Na stanie wkrótce', 'W magazynie wkrótce', 'Vorrätig bald', 'Lagernd demnächst', 'Bald auf Lager', 'Bald verfügbar'] as $text) {
    $got = $avail($text);
    if ($got['available'] !== false || $tiersDelivery($text) !== []) $wrong[] = [$text, $got['available']];
}
check('„bald/soon“ mit vorrätig, lagernd, w magazynie, back in stock, to be available (auch nachgestellt, mit Füllwörtern) ist nicht lieferbar', !$wrong, $wrong);
$wrong = [];
foreach (['Bald ausverkauft, auf Lager', 'Sofort lieferbar', 'Auf Lager, bald neue Ware', 'Vorrätig, bald wieder Aktion', 'Lagernd, soon sold out', 'Bald ausverkauft', 'Soon sold out, 3 left', 'Auf Lager. Bald Weihnachten'] as $text) {
    if ($avail($text)['available'] !== true) $wrong[] = [$text, $avail($text)['available']];
}
check('Gegenfälle zu „bald“: „Bald ausverkauft, auf Lager“ und „Sofort lieferbar“ bleiben lieferbar', !$wrong, $wrong);
foreach ([['Bald vorrätig ab 05.01.', '2027-01-05'], ['Soon back in stock from 2027-01-05', '2027-01-05'], ['Wkrótce w magazynie od 05.01.', '2027-01-05'], ['Demnächst lagernd ab 05.01.2027', '2027-01-05']] as [$text, $date]) {
    $t = $tiersDelivery($text);
    check("„{$text}“: nicht lieferbar, eine Staffel am Tag ohne Menge", $avail($text)['available'] === false && count($t) === 1 && ($t[0]['date'] ?? null) === $date && !isset($t[0]['qty']), $t);
}

// Das schwache Wiederkehrwort („erwartet“, „voraussichtlich ab“) behält die Staffel bei den üblichen Wörtern für die Ware
$wrong = [];
foreach (['Wiederverfügbarkeit', 'Verfügbar', 'Verfügbarkeit', 'Lieferbar', 'Lieferbarkeit', 'Zugang', 'Zulauf', 'Lagerzugang', 'Wareneingang', 'Rückkehr', 'Nachschub', 'Neuware', 'Lieferung', 'Artikel kommt', 'Availability',
          'Restock', 'Arrival', 'Delivery', 'Dostępność', 'Dostawa', 'Neuer Zugang', 'Der Zulauf'] as $word) {
    foreach (["Ausverkauft, $word voraussichtlich ab 05.01.", "Ausverkauft, $word erwartet am 05.01.", "Out of stock, $word expected 05.01."] as $text) {
        $t = $tiersDelivery($text);
        if (count($t) !== 1 || ($t[0]['date'] ?? null) !== '2027-01-05') $wrong[] = [$text, $t];
    }
}
check('„erwartet/expected/voraussichtlich ab“ nach Wörtern für die Ware (Zugang, Zulauf, Wiederverfügbarkeit …) behält die Staffel', !$wrong, array_slice($wrong, 0, 6));
$wrong = [];
foreach (['Preisaktion', 'Gutschrift', 'Nachfolger', 'Nachfolgemodell', 'Zahlung', 'Rückerstattung', 'Your order', 'Antwort', 'Rückruf', 'Preisänderung', 'Your payment', 'Retoure'] as $word) {
    foreach (["Ausverkauft, $word erwartet am 05.01.", "Ausverkauft, $word voraussichtlich ab 05.01.", "Out of stock, $word expected 05.01."] as $text) {
        if ($tiersDelivery($text) !== []) $wrong[] = $text;
    }
}
check('„erwartet“ nach Preisaktion, Gutschrift, Nachfolger, Zahlung, Rückerstattung, Your order … ergibt keine Staffel', !$wrong, array_slice($wrong, 0, 6));

// Polnische Vorbestellung ist unbekannt
$wrong = [];
foreach (['Dostępny na przedsprzedaż', 'Dostępny w przedsprzedaży', 'Dostępne do przedsprzedaży', 'Dostępny przy przedsprzedaży', 'Available for pre-order', 'Verfügbar nach Vorbestellung', 'Dostępny in preorder'] as $text) {
    if ($avail($text)['available'] !== null || $tiersDelivery($text) !== []) $wrong[] = [$text, $avail($text)['available']];
}
check('Vorbestellung („dostępny na przedsprzedaż“, „w przedsprzedaży“) ist unbekannt, auch ohne Staffel', !$wrong, $wrong);

// Der Abschwächer wirkt nur, wenn zwischen ihm und „ausverkauft“ nur Leerraum steht und kein „immer/always“
$wrong = [];
foreach ([['Soon: out of stock', false], ['Bald: ausverkauft', false], ['Fast: ausverkauft', false], ['Back soon: sold out', false], ['Nearly: sold out', false], ['Soon (out of stock)', false],
          ['Almost always sold out', false], ['Fast immer ausverkauft', false], ['Soon - sold out', false], ['Fast/ausverkauft', false], ['Bald, ausverkauft', false], ['Fastausverkauft', false], ['Almostsold out', false],
          ['Fast ausverkauft', true], ['Almost sold out', true], ['(fast ausverkauft)', true], ['Fast schon ausverkauft', true], ['Fast ausverkauft, noch 3 auf Lager', true], ['Bald ausverkauft', true], ['Nearly out of stock', true]] as [$text, $want]) {
    if ($avail($text)['available'] !== $want) $wrong[] = [$text, $want, $avail($text)['available']];
}
check('Abschwächer („fast“, „bald“, „almost“) nur ohne Doppelpunkt, Klammer, Strich, Schrägstrich und „immer/always“ dazwischen', !$wrong, $wrong);
check('„Fast ausverkauft, noch 3 auf Lager“ hat Bestand 3', $avail('Fast ausverkauft, noch 3 auf Lager')['stock'] === 3.0, $avail('Fast ausverkauft, noch 3 auf Lager'));

// „0x auf Lager“ ist nicht lieferbar; „keine Angabe“, „k. A.“, „n/a“, „unknown“ sind unbekannt
$wrong = [];
foreach (['0x auf Lager', '0 x lagernd', '0× verfügbar', '0x in stock', '0 x available', '0x vorrätig', '0 × lieferbar', '0x na stanie', '0x w magazynie'] as $text) {
    if ($avail($text)['available'] !== false) $wrong[] = [$text, $avail($text)['available']];
}
check('„0x auf Lager“, „0 x lagernd“, „0× verfügbar“ sind nicht lieferbar', !$wrong, $wrong);
foreach (['10x auf Lager' => true, '3x lagernd' => true] as $text => $want) {
    check("„{$text}“", $avail($text)['available'] === $want, $avail($text));
}
$wrong = [];
foreach (['Verfügbar: keine Angabe', 'Lieferbar: k. A.', 'Lieferbar: k.A.', 'Verfügbarkeit: unbekannt', 'Available: unknown', 'Stock: n/a', 'Stock: no information', 'Available quantity: unknown', 'Verfügbar: keine Auskunft',
          'Lagerbestand: keine Angabe', 'Bestand: n. a.', 'Dostępny: brak danych', 'Availability: no data', 'In stock: not specified', 'Sofort lieferbar: n/a', 'Lieferbar ab Lager: k. A.', 'Lagernd: unbekannt'] as $text) {
    if ($avail($text)['available'] !== null || $tiersDelivery($text) !== [] || partSearchTiers($avail($text), '', $hints, $day) !== []) $wrong[] = [$text, $avail($text)['available'], partSearchTiers($avail($text), '', $hints, $day)];
}
check('„keine Angabe“, „k. A.“, „unknown“, „n/a“ hinter Verfügbarkeit/Lager sind unbekannt, ohne Staffel', !$wrong, $wrong);
foreach (['Auf Lager (Lager No. 5)', 'Auf Lager, Lager 2', 'Auf Lager. Verfügbarkeit: ja'] as $text) {
    check("„{$text}“ ist lieferbar", $avail($text)['available'] === true, $avail($text));
}
// „No“ ist nur als Nummer geschrieben („No. 5“ mit Punkt) kein Nein: hinter „In stock: No“ steht in Tabellen oft die nächste Zelle (Preis, Menge, Frist)
$wrong = [];
foreach (['In stock: No 5,99 €', 'In stock: No 12 pcs min. order', 'Verfügbar: No 12,50 EUR', 'Lieferbar: no 2 Stück Mindestabnahme', 'In stock No 4.10', 'In stock: No 3 days', 'Available: No 5',
          'In stock: no 1', 'Stock: No 24h', 'Lieferbar: No 3-5 Werktage', 'Verfügbar: no 100'] as $text) {
    $got = $avail($text);
    $tiers = partSearchTiers($got, '', $hints, $day);
    if ($got['available'] !== false || array_filter($tiers, fn($tier) => ($tier['days'] ?? null) === 0)) $wrong[] = [$text, $got['available'], $tiers];
}
check('„In stock: No“ vor einer Zahl (Preis, Menge, Frist der nächsten Zelle) bleibt nicht lieferbar und nie sofort', !$wrong, $wrong);

// „Ausverkauft Verfügbar: keine Angabe“: die Beschriftung mit „keine Angabe“ ist unbekannt, ein Wort für „nicht lieferbar“ davor bleibt gültig
$wrong = [];
foreach (['Ausverkauft Verfügbar: keine Angabe', 'Nicht lieferbar Lagerbestand: unbekannt', 'Out of stock Availability: n/a', 'Sold out Stock: not specified', 'Currently unavailable Stock: n/a',
          'Leider ausverkauft Bestand: unbekannt', 'Nicht verfügbar Verfügbarkeit: keine Angabe'] as $text) {
    if ($avail($text)['available'] !== false) $wrong[] = [$text, $avail($text)['available']];
}
foreach (['Verfügbar: keine Angabe', 'Sofort verfügbar: keine Angabe', 'Aktuell Lagerbestand: n/a', 'Auf Lager: keine Angabe', 'Lieferbar ab Lager: n/a', 'Verfügbar im Lager: n/a'] as $text) {
    if ($avail($text)['available'] !== null || $tiersDelivery($text) !== [] || partSearchTiers($avail($text), '', $hints, $day) !== []) $wrong[] = [$text, $avail($text)['available'], partSearchTiers($avail($text), '', $hints, $day)];
}
check('Wort für „nicht lieferbar“ vor „Verfügbar: keine Angabe“ bleibt nicht lieferbar; ohne ein solches Wort bleibt es unbekannt und ohne Staffel', !$wrong, $wrong);

// „No“ hinter einer Beschriftung ist ein Nein, mit oder ohne Punkt, was immer dahinter steht; nur „Lager No. 5“ / „Stock no. 12“ ist eine Nummer
$wrong = [];
foreach (['In stock: No. 5,99 €', 'In stock: No. 3 days', 'In stock: No. 3-5 days', 'Available: No. 10 pcs', 'Available: No. 12.01.2027', "In stock\tNo.\t10 pcs", 'In stock: No. 5 left', 'In stock No. 5',
          'Lieferbar: No. 5', 'Stock: No. 5,99', 'Lager: No. 5', 'Lagerbestand No. 5', 'Auf Lager: No. 5', 'Verfügbar: No. 12.01.', 'In stock: No 5,99 €', 'Im Lager No. 5'] as $text) {
    $o = $offerOf($text);
    if ($avail($text)['available'] !== false || $o['available'] !== false || $o['tiers'] !== [] || $tiersDelivery($text) !== []) $wrong[] = [$text, $avail($text)['available'], $o['tiers']];
}
check('„No.“ hinter einer Verfügbarkeits-Beschriftung ist ein Nein, nie lieferbar und nie eine Staffel', !$wrong, $wrong);
$wrong = [];
foreach ([['Lager No. 5', null, null], ['Stock no. 12', null, null], ['Auf Lager (Lager No. 5)', true, null], ['<td>Lager</td><td>No. 5</td>', null, null]] as [$text, $want, $stock]) {
    if ($avail($text)['available'] !== $want || $avail($text)['stock'] !== $stock) $wrong[] = [$text, $avail($text)];
}
check('„Lager No. 5“ und „Stock no. 12“ (Nummer an einem Hauptwort, ohne Doppelpunkt) sind unbekannt, „Auf Lager (Lager No. 5)“ lieferbar ohne Bestand 5', !$wrong, $wrong);

// Vorbestellung zusammen mit einem Wort für lieferbar ist unbekannt, nie sofort
$wrong = [];
foreach (['Verfügbar (Vorbestellung)', 'Verfügbar zur Vorbestellung', 'Available as pre-order', 'Verfügbar als Vorbestellung', 'Vorbestellung verfügbar', 'Vorbestellung: lieferbar', 'Pre-order: in stock', 'Preorder: available',
          'Back-order available', 'Backorder: Verfügbar', 'Lieferbar - Vorbestellung', 'Dostępny (przedsprzedaż)', 'In Vorbestellung verfügbar', 'Available on pre-order', 'Lieferbar auf Vorbestellung',
          'Verfügbar nur als Vorbestellung', 'Verfügbar, nur Vorbestellung', 'Lieferbar (nur auf Vorbestellung)', 'Available by pre-order', 'Available [pre-order]', 'Dostępny, tylko przedsprzedaż', 'Lieferbar für Vorbestellung',
          'Status: Vorbestellung, verfügbar', 'Pre-order only, available', 'Vorbestellbar, verfügbar', 'Available, pre-order only', 'Pre-order available now', 'Pre-order: in stock now', 'Now available for pre-order',
          'Sofort verfügbar als Vorbestellung', 'Pre-order now available', 'Vorbestellung jetzt verfügbar'] as $text) {
    if ($avail($text)['available'] !== null || $tiersDelivery($text) !== [] || partSearchTiers($avail($text), '', $hints, $day) !== []) $wrong[] = [$text, $avail($text)['available'], partSearchTiers($avail($text), '', $hints, $day)];
}
foreach (['Auf Lager, auch als Vorbestellung', 'Sofort lieferbar. Vorbestellung für weitere Mengen möglich', 'Lieferbar, Vorbestellung möglich', 'Keine Vorbestellung, sofort lieferbar', 'No pre-order, in stock now'] as $text) {
    if ($avail($text)['available'] !== true || partSearchTiers($avail($text), '', $hints, $day) !== [['days' => 0]]) $wrong[] = [$text, $avail($text)['available']];
}
foreach (['Nicht lieferbar, Vorbestellung möglich', 'Ausverkauft, nur Vorbestellung', 'Out of stock - pre-order now',
          // ein verneintes Wort für lieferbar gehört nie zur Vorbestellungs-Aussage: sie darf kein Nein verschlucken
          'Nicht verfügbar (Vorbestellung)', 'Nicht lieferbar - Vorbestellung', 'Nicht verfügbar als Vorbestellung', 'Nicht lieferbar, nur Vorbestellung', 'Not available, pre-order only', 'Not available (pre-order)',
          'Not available, only pre-order', 'Nicht mehr verfügbar, nur als Vorbestellung', 'Nicht sofort verfügbar, nur Vorbestellung', 'Niedostępny, tylko przedsprzedaż', 'Nie jest dostępny (przedsprzedaż)',
          'No longer available, pre-order only', 'Leider nicht lieferbar (nur auf Vorbestellung)', 'Nicht lieferbar/Vorbestellung', 'Unavailable, pre-order only', 'Currently not available for pre-order',
          'Vorbestellung nicht verfügbar', 'Pre-order not available', 'Pre-order unavailable', 'Nicht auf Lager, verfügbar nur als Vorbestellung', 'Out of stock, available by pre-order'] as $text) {
    if ($avail($text)['available'] !== false || partSearchTiers($avail($text), '', $hints, $day, true) !== []) $wrong[] = [$text, $avail($text)['available']];
}
check('Vorbestellung mit „verfügbar“/„lieferbar“/„in stock“ (auch „nur als“, „only“, „now“) ist unbekannt ohne Staffel; „auf Lager, auch als Vorbestellung“ und „keine Vorbestellung, sofort lieferbar“ bleiben sofort lieferbar; mit „nicht“ davor („Nicht lieferbar, nur Vorbestellung“) bleibt es nicht lieferbar', !$wrong, $wrong);

// Vorbestellung, Jahreszeit, „ab Werk“ und Bedingung: die Fälle zu den drei Mustern aus tools/part-search-hint-patterns.php stehen in lesarten.php
$readings = require __DIR__.'/lesarten.php';
foreach ($readings['cases'] as $rule => $groups) {
    foreach ($groups as [$want, $what, $texts]) {
        $wrong = [];
        foreach ($texts as $text) {
            $got = $readings['reading']($avail($text)['available'], partSearchTiers($avail($text), '', $hints, $day), $tiersDelivery($text));
            if ($got !== $want) $wrong[] = [$text, $got];
        }
        check("$rule, Lesart „{$want}“: $what (".count($texts).' Texte)', !$wrong, array_slice($wrong, 0, 8));
    }
}

// Eine Zeitangabe im Satzteil mit einem Wort für das Ende der Lieferung ist keine Ankunft
$nextYear = (int)$day->format('Y') + 1;
$wrong = [];
foreach (['Ausverkauft, Lieferung eingestellt ab Januar', 'Nicht lieferbar, Lieferung eingestellt ab KW 3', 'Ausverkauft, Lieferung nur bis Ende Januar', 'Nicht lieferbar, Auslieferung gestoppt im Januar',
          'Sold out, delivery discontinued from January', 'Nicht lieferbar, Lieferung nicht möglich im Januar', 'Wyprzedany, dostawa niemożliwa w styczniu', "Ausverkauft, Lieferung eingestellt ab 1.1.$nextYear",
          "Ausverkauft, Lieferung nur noch bis 15.1.$nextYear", 'Ausverkauft, Lieferstopp im Januar', 'Out of stock, delivery suspended until January', 'Ausverkauft, Lieferung ab Januar unmöglich',
          'Ausverkauft, Lieferung nicht mehr möglich ab Januar', 'Ausverkauft, Lieferung endet im Januar', 'Ausverkauft, Lieferung läuft im Januar aus', 'Ausverkauft, Lieferung entfällt ab Januar',
          'Ausverkauft, Lieferung wird nicht mehr durchgeführt ab Januar', 'Nicht lieferbar, Artikel abgekündigt Lieferung ab KW 3', 'Ausverkauft, Auslaufartikel Lieferung bis Januar', 'Ausverkauft, Lieferung gestrichen ab Januar',
          'Out of stock, delivery stops in 2 weeks', 'Out of stock, delivery ends in January', 'Out of stock, delivery will cease in January', 'Out of stock, delivery cancelled in January', 'Out of stock, delivery terminated in January',
          'Out of stock, delivery no longer possible from January', 'Wyprzedany, dostawa zakończona w lutym', 'Wyprzedany, dostawa kończy się w styczniu', 'Wyprzedany, dostawa wycofana w styczniu',
          'Wyprzedany, dostawa zawieszona do stycznia', 'Wyprzedany, dostawa nie jest możliwa w styczniu'] as $text) {
    $o = $offerOf($text);
    if ($o['available'] !== false || $o['tiers'] !== [] || $tiersDelivery($text) !== []) $wrong[] = [$text, $o['available'], $o['tiers']];
}
check('„Ausverkauft, Lieferung eingestellt ab Januar“ (eingestellt, gestoppt, nur bis, nicht möglich, discontinued …): nicht lieferbar, keine Staffel', !$wrong, $wrong);
$wrong = [];
foreach (['Ausverkauft, Lieferung im Januar', 'Ausverkauft, wieder lieferbar ab KW 3', 'Nicht auf Lager, Lieferung nächste Woche', "Ausverkauft, Lieferung ab 15.1.$nextYear", 'Sold out, delivery from January', 'Sold out, back in stock Q1',
          "Out of stock, expected in week ending 15.01.$nextYear", 'Ausverkauft, Aktion beendet, wieder lieferbar ab KW 3', 'Nicht lieferbar, Lieferung läuft aus dem Zentrallager im Januar', 'Ausverkauft, Liefertermin KW 4'] as $text) {
    $o = $offerOf($text);
    if ($o['available'] !== true || count($o['tiers']) !== 1 || !isset($o['tiers'][0]['date'])) $wrong[] = [$text, $o['available'], $o['tiers']];
}
check('„Ausverkauft, Lieferung im Januar“ und „wieder lieferbar ab KW 3“ bleiben eine Staffel mit Datum', !$wrong, $wrong);
// Das Ende mit vollem Datum, „läuft … aus“ mit dem Datum dazwischen, storniert und abgesagt
$wrong = [];
foreach (["Ausverkauft, Lieferung läuft zum 31.01.$nextYear aus", 'Ausverkauft, Lieferung läuft am 31.01. aus', 'Ausverkauft, Lieferung läuft Ende Januar aus', "Ausverkauft, Lieferung am 15.01.$nextYear storniert",
          "Out of stock, delivery on 15.01.$nextYear cancelled", "Out of stock, delivery on 15.01.$nextYear canceled", "Ausverkauft, Lieferung am 15.01.$nextYear abgesagt", "Ausverkauft, Lieferung endet am 31.01.$nextYear",
          "Ausverkauft, Lieferungen enden am 31.01.$nextYear", "Ausverkauft, Lieferung endete am 31.01.$nextYear", "Out of stock, deliveries ended on 31.01.$nextYear", "Out of stock, deliveries halted until 31.01.$nextYear",
          "Ausverkauft, Lieferung zum 31.01.$nextYear beendet", "Ausverkauft, Lieferung ist am 31.01.$nextYear ausgelaufen"] as $text) {
    $o = $offerOf($text);
    if ($o['available'] !== false || $o['tiers'] !== [] || $tiersDelivery($text) !== []) $wrong[] = [$text, $o['available'], $o['tiers']];
}
check('„Lieferung läuft zum 31.01. aus“, „am 15.01. storniert/cancelled/abgesagt“, „endet am“, „ended on“, „halted until“: nicht lieferbar, keine Staffel', !$wrong, $wrong);
// Wörter, die nur so aussehen: Stornieren ist möglich, „non-stop“, der Auslaufartikel steht in einem anderen Satzteil
$wrong = [];
foreach ([['Ausverkauft, Lieferung in 3 Tagen (free cancellation)', 3], ['Ausverkauft, Lieferung in 3 Tagen, kann kostenlos storniert werden', 3], ['Ausverkauft, Lieferung in 3 Tagen - Bestellung kann storniert werden', 3],
          ['Out of stock, delivery in 3 days, cancel anytime', 3], ['Out of stock, delivery in 3 days - free cancellation', 3], ['Out of stock, non-stop delivery in 2 days', 2],
          ['Ausverkauft, Lieferzeit 2 Tage, Auslaufartikel', 2]] as [$text, $days]) {
    $o = $offerOf($text);
    if ($o['available'] !== true || $o['tiers'] !== [['days' => $days, 'firm' => true]]) $wrong[] = [$text, $o['available'], $o['tiers']];
}
check('„kann storniert werden“, „free cancellation“, „cancel anytime“, „non-stop delivery“ und ein Auslaufartikel im Nachbarsatz lassen die Staffel stehen', !$wrong, $wrong);
// Weitere Wörter für das Ende: das Datum ist das Lieferende, keine Ankunft – das Angebot bleibt „nicht lieferbar“
$wrong = [];
foreach (['Nicht lieferbar, Hersteller stellt Lieferung im Januar ein', "Nicht lieferbar, Hersteller stellt die Produktion zum 31.01.$nextYear ein", 'Ausverkauft, Lieferung wurde zum 01.02. gekündigt',
          "Nicht lieferbar - Lieferung gesperrt ab 10.01.$nextYear", 'Nicht lieferbar, letzte Lieferung im Januar', "Nicht lieferbar - letzter Liefertermin 15.01.$nextYear",
          'Nicht lieferbar - Lieferung fällt im Januar aus', 'Nicht lieferbar, Lieferung letztmalig im Februar', 'Ausverkauft, Lieferung letztmals in 5 Tagen', 'Out of stock, last delivery in January',
          'Out of stock, final shipment in January', 'Out of stock, delivery is called off for January', 'Out of stock, delivery contract expires in March', 'Brak towaru, zaprzestano dostaw od stycznia',
          'Brak towaru, dostawy ustały w styczniu', 'Wyprzedany, dostawa ustaje w styczniu', 'Brak towaru, dostawa odwołana na styczeń', 'Niedostępny, dostawa anulowana od stycznia',
          'Brak towaru, koniec dostaw w styczniu'] as $text) {
    $o = $offerOf($text);
    if ($o['available'] !== false || $o['tiers'] !== [] || $tiersDelivery($text) !== []) $wrong[] = [$text, $o['available'], $o['tiers']];
}
check('„stellt die Lieferung … ein“, „letzte Lieferung“, „letztmalig“, „gekündigt“, „gesperrt ab“, „fällt … aus“, „last delivery“, „expires“, „koniec dostaw“: nicht lieferbar, keine Staffel', !$wrong, $wrong);
// … und was nur so aussieht: gesperrt bis (danach wieder), die nächste Lieferung im Nachbarsatz, „stellt sich ein“, Stornieren als Angebot, festgelegter Termin
$wrong = [];
foreach (["Nicht lieferbar - Lieferung gesperrt bis 10.01.$nextYear", "Nicht lieferbar, letzte Lieferung am 12.12., nächste Lieferung am 15.01.$nextYear", "Nicht lieferbar, Lieferung stellt sich am 15.01.$nextYear ein",
          "Wyprzedany, dostawa 15.01.$nextYear (anulowanie bezpłatne)", "Wyprzedany, termin dostawy ustalony na 15.01.$nextYear", "Nicht lieferbar, nächste Lieferung am 15.01.$nextYear"] as $text) {
    $o = $offerOf($text);
    if ($o['available'] !== true || count($o['tiers']) !== 1 || !isset($o['tiers'][0]['date'])) $wrong[] = [$text, $o['available'], $o['tiers']];
}
check('„gesperrt bis“, „nächste Lieferung“ im Nachbarsatz, „stellt sich ein“, „anulowanie bezpłatne“ und „termin ustalony“ bleiben eine Staffel mit Datum', !$wrong, $wrong);
// Ohne „nicht lieferbar“ davor: das Lieferende ergibt auch dann keine Ankunft (Verfügbarkeit unbekannt, keine Staffel)
$wrong = [];
foreach (['Lieferung eingestellt ab Januar', 'Lieferung endet im Februar', "Lieferung läuft zum 31.01.$nextYear aus", 'Auslieferung storniert ab Januar', 'Shipping ends in March', 'Dostawa zakończona od stycznia',
          "Aktion endet am 31.01.$nextYear"] as $text) {
    $o = $offerOf($text);
    if ($o['available'] !== null || $o['tiers'] !== []) $wrong[] = [$text, $o['available'], $o['tiers']];
}
check('„Lieferung eingestellt ab Januar“ ohne „nicht lieferbar“ davor: unbekannt, keine Staffel', !$wrong, $wrong);
$wrong = [];
foreach ([['Lieferzeit 3 Tage, Auslaufartikel', ['days' => 3, 'firm' => true]], ['Lieferung in 3 Tagen (free cancellation)', ['days' => 3, 'firm' => true]],
          ["Lieferung bis 31.01.$nextYear", ['date' => "$nextYear-01-31", 'firm' => true]]] as [$text, $tier]) {
    $o = $offerOf($text);
    if ($o['available'] !== null || $o['tiers'] !== [$tier]) $wrong[] = [$text, $o['available'], $o['tiers']];
}
check('… eine Lieferzeit neben einem Auslaufartikel im Nachbarsatz und „Lieferung bis“ bleiben eine Staffel', !$wrong, $wrong);
// Die Frist einer Vorbestellung ist keine Ankunft
$wrong = [];
foreach (["Pre-order deadline 15.01.$nextYear", "Vorbestellung bis 31.01.$nextYear", "Vorbestellung möglich bis 31.01.$nextYear", "Przedsprzedaż do 15.01.$nextYear", "Pre-order by 15 Jan $nextYear",
          "Pre order until 15.01.$nextYear", "Vorbestellung endet am 14.01.$nextYear"] as $text) {
    $o = $offerOf($text);
    if ($o['available'] !== null || $o['tiers'] !== []) $wrong[] = [$text, $o['available'], $o['tiers']];
}
check('„Vorbestellung bis 31.01.“, „Pre-order deadline“, „Przedsprzedaż do“: die Frist der Vorbestellung ist keine Staffel', !$wrong, $wrong);
$wrong = [];
foreach (["Vorbestellung, Lieferung ab 15.01.$nextYear", "Vorbestellung möglich, Lieferung ab 15.01.$nextYear", "Out of stock, next delivery 15.01.$nextYear, pre-order until 14.01.$nextYear",
          "Nicht lieferbar, Lieferung am 15.01.$nextYear, Vorbestellung bis 14.01.$nextYear"] as $text) {
    $o = $offerOf($text);
    if (count($o['tiers']) !== 1 || ($o['tiers'][0]['date'] ?? '') !== "$nextYear-01-15") $wrong[] = [$text, $o['available'], $o['tiers']];
}
check('… der Liefertermin neben der Vorbestellung bleibt („Vorbestellung, Lieferung ab 15.01.“)', !$wrong, $wrong);
// fehlt die Wortliste (ältere Hinweisdaten), läuft der Code ohne Warnung wie bisher
$withoutStop = array_diff_key($hints, ['when_delivery_stop' => 1]);
$noWarning = true;
set_error_handler(function () use (&$noWarning) { $noWarning = false; return true; });
$stopTiers = partSearchTiers(partSearchAvailability('Ausverkauft, Lieferung eingestellt ab Januar', $withoutStop), '', $withoutStop, $day, true);
restore_error_handler();
check('ohne when_delivery_stop in den Hinweisdaten keine Warnung', $noWarning && is_array($stopTiers), $stopTiers);

// „nur bis 12 Uhr“ ist ein Bestellschluss, kein Ende der Lieferung: die Lieferzeit im selben Satzteil bleibt
$wrong = [];
foreach ([['Nicht auf Lager, Lieferung in 3 Tagen (Bestellung nur bis 12 Uhr)', true, 3], ['Nicht lieferbar, Lieferung in 3 Tagen bei Bestellung nur bis 12 Uhr', true, 3],
          ['Lieferung in 2 Tagen bei Bestellung nur bis 12:00', null, 2], ['Lieferung in 3 Tagen bei Bestellung nur noch bis 14.30 Uhr', null, 3], ['Delivery in 3 days if ordered only until 12:00', null, 3]] as [$text, $available, $days]) {
    $o = $offerOf($text);
    if ($o['available'] !== $available || $o['tiers'] !== [['days' => $days, 'firm' => true]]) $wrong[] = [$text, $o['available'], $o['tiers']];
}
foreach ([['Lieferung nur bis Ende Januar', null], ['Ausverkauft, Lieferung nur bis Ende Januar', false], ["Ausverkauft, Lieferung nur noch bis 15.1.$nextYear", false]] as [$text, $available]) {
    $o = $offerOf($text);
    if ($o['available'] !== $available || $o['tiers'] !== []) $wrong[] = [$text, $o['available'], $o['tiers']];
}
check('„nur bis 12 Uhr“ ist ein Bestellschluss und nimmt die Lieferzeit nicht weg; „Lieferung nur bis Ende Januar“ bleibt ohne Staffel', !$wrong, $wrong);

// Bei unbekannter Verfügbarkeit ist die Lieferzeit die Hauptaussage: ein Ende in einer Nebenangabe (Klammer, hinter „ / “) nimmt sie nicht weg
$wrong = [];
foreach ([['Lieferzeit 2-4 Tage (Aktion endet 31.01.)', 4], ['Lieferzeit 2-4 Tage / Aktion endet 31.01.', 4], ["Lieferung in 3 Tagen (Angebot endet am 31.01.$nextYear)", 3], ['Lieferzeit 3 Tage [Lieferung endet im Januar]', 3],
          ['Delivery in 3 days (sale ends 31.01.)', 3]] as [$text, $days]) {
    $o = $offerOf($text);
    if ($o['available'] !== null || $o['tiers'] !== [['days' => $days, 'firm' => true]]) $wrong[] = [$text, $o['available'], $o['tiers']];
}
// steht die Zeitangabe selbst in der Nebenangabe oder ist das Ende die Hauptaussage, bleibt es ohne Staffel; bei „nicht lieferbar“ zählt die Nebenangabe weiter
foreach ([['Lieferung eingestellt (ab Januar)', null], ['Lieferung (eingestellt ab Januar)', null], ['Nicht lieferbar, Lieferzeit 2-4 Tage (Aktion endet 31.01.)', false],
          ["Ausverkauft, Lieferung in 3 Tagen (Angebot endet am 31.01.$nextYear)", false]] as [$text, $available]) {
    $o = $offerOf($text);
    if ($o['available'] !== $available || $o['tiers'] !== []) $wrong[] = [$text, $o['available'], $o['tiers']];
}
check('Lieferende in einer Nebenangabe („Lieferzeit 2-4 Tage (Aktion endet 31.01.)“): bei unbekannter Verfügbarkeit bleibt die Lieferzeit, bei „nicht lieferbar“ und als Hauptaussage nicht', !$wrong, $wrong);
// fehlt when_stop_aside (ältere Hinweisdaten), gilt jedes Lieferende im Satzteil wie zuvor – ohne Warnung
$withoutAside = array_diff_key($hints, ['when_stop_aside' => 1]);
$noWarning = true;
set_error_handler(function () use (&$noWarning) { $noWarning = false; return true; });
$asideTiers = partSearchTiers(partSearchAvailability('Lieferzeit 2-4 Tage (Aktion endet 31.01.)', $withoutAside), '', $withoutAside, $day, true);
restore_error_handler();
check('ohne when_stop_aside in den Hinweisdaten: keine Warnung, die Nebenangabe zählt wie zuvor', $noWarning && $asideTiers === [], $asideTiers);

// „as soon as“ ist eine Bedingung, keine Abschwächung: das Wort für „nicht lieferbar“ dahinter bleibt
$wrong = [];
foreach ([['Ships as soon as sold out items are restocked', false], ['We will notify you as soon as out of stock items return', false], ['Soon sold out', true], ['Almost sold out', true],
          ['Fast schon ausverkauft', true], ['Almost always sold out', false]] as [$text, $want]) {
    if ($avail($text)['available'] !== $want) $wrong[] = [$text, $avail($text)['available']];
}
check('„as soon as sold out“ bleibt nicht lieferbar; „Soon sold out“, „Fast schon ausverkauft“ bleiben lieferbar', !$wrong, $wrong);

// Die Null am Etikett auch vor Punkt und Komma, „0 lagernd“ – nicht in „0,5 l“ und „0-2 Tage“
$wrong = [];
foreach ([['Lagernd: 0.', false], ['Bestand: 0.', false], ['In stock: 0.', false], ['Verfügbar: 0, Lieferzeit 3 Tage', false], ['Lagernd: 0. Lieferzeit 3 Tage', false], ['Verfügbar: 0; Lieferzeit 3 Tage', false],
          ['0 lagernd', false], ['0 na stanie', false], ['0 vorrätig', false], ['Lagernd 0', false], ['Lager: 0,5 l', null], ['Lieferbar: 0-2 Tage', true], ['Lieferbar: 0,5 Liter Gebinde', true],
          ['10 lagernd', true]] as [$text, $want]) {
    if ($avail($text)['available'] !== $want) $wrong[] = [$text, $avail($text)['available']];
}
// die Lieferzeit hinter der Null bleibt eine Lieferaussage
foreach (['Verfügbar: 0, Lieferzeit 3 Tage', 'Lagernd: 0. Lieferzeit 3 Tage'] as $text) {
    $o = $offerOf($text);
    if ($o['available'] !== true || $o['tiers'] !== [['days' => 3, 'firm' => true]]) $wrong[] = [$text, $o['available'], $o['tiers']];
}
check('„Lagernd: 0.“, „Verfügbar: 0, Lieferzeit 3 Tage“, „0 lagernd“ sind nicht lieferbar (mit Lieferzeit: später zu haben); „Lager: 0,5 l“ und „Lieferbar: 0-2 Tage“ nicht', !$wrong, $wrong);

// Ein Wert am Etikett („Lager: 0“) ist eine Aussage für sich: eine Verneinung davor kehrt ihn nicht um
$wrong = [];
foreach ([['Nie dostępny: w magazynie: 0', false], ['Nicht verfügbar: Lager: 0', false], ['Kein Problem: Lager: 0', false], ['Nicht ausverkauft', true], ['Nicht ausverkauft, noch 3 auf Lager', true]] as [$text, $want]) {
    if ($avail($text)['available'] !== $want) $wrong[] = [$text, $avail($text)['available']];
}
check('„Nie dostępny: w magazynie: 0“ bleibt nicht lieferbar (Wert am Etikett wird nicht umgekehrt); „Nicht ausverkauft“ bleibt lieferbar', !$wrong, $wrong);

// ── Menge, die kein Bestand ist: Zulauf, Vorbestellung, Lager des Herstellers, Verpackungseinheit ──
// Die Menge an einer überlesenen Aussage oder an einem Wort für Ware, die nicht beim Händler liegt, zählt nicht als Bestand:
// vor dem Wort, hinter Doppelpunkt, in Klammern, mit Stückwort dahinter
$wrong = [];
foreach (['12 Stück im Zulauf', 'Zulauf: 12 Stück', 'Im Zulauf: 12 Stück', '12 Stück bestellt', 'Bestellt: 12 Stück', '12 Stück nachbestellt', '12 Stück erwartet', 'Nachschub: 12 Stück unterwegs', '12 Stück unterwegs',
          '12 pcs on backorder', 'Backorder: 20 pcs', '12 pcs on order', 'On order: 12 pcs', '12 pcs incoming', 'Incoming: 12 pcs', '12 pcs in transit', '12 szt. w drodze', 'W drodze: 12 szt.', 'Zamówione: 12 szt.',
          'Im Rückstand: 20 Stück', '12 Stück auf Vorbestellung (lieferbar)', 'Vorbestellung: 12 Stück', '12 Stück vorbestellbar', '12 Stück auf Bestellung', 'Auf Bestellung: 12 Stück',
          'Lieferbar ab Werk: 12 Stück', 'Lieferbar ab Werk (12 Stück)', 'Ab Werk lieferbar: 12 Stück', 'Ab Werk: 12 Stück', '12 Stück ab Werk', '12 Stück beim Hersteller', 'Verfügbar beim Hersteller: 12 Stück',
          'Available from supplier: 12 pcs', '12 pcs at the manufacturer', 'Dostępny u producenta: 12 szt.', '12 szt. u producenta', 'Lager des Herstellers: 12 Stück', 'Bestand des Lieferanten: 12 Stück',
          '12 Stück lieferbar, sobald Ware eintrifft'] as $text) {
    $a = $avail($text);
    if ($a['available'] !== null || $a['stock'] !== null || partSearchTiers($a, '', $hints, $day) !== []) $wrong[] = [$text, $a['available'], $a['stock'], partSearchTiers($a, '', $hints, $day)];
}
check('Menge an Zulauf, Bestellung, Vorbestellung und Lager des Herstellers („12 Stück im Zulauf“, „Lieferbar ab Werk: 12 Stück“) ist kein Bestand: unbekannt, keine Staffel', !$wrong, $wrong);
// … hinter einer überlesenen Aussage beginnt die nächste Mengenangabe neu: die überlesenen Wörter stehen ihr nicht im Weg
$wrong = [];
foreach (['Lieferbar ab Werk weitere 12 Stück im Zulauf', 'Lieferant: 40 Stk. verfügbar weitere 5 Stk. im Zulauf', 'Auf Bestellung weitere 5 Stk erwartet', '2 Stück lieferbar ab Frühjahr weitere 40 Stk. on backorder'] as $text) {
    $a = $avail($text);
    if ($a['available'] !== null || $a['stock'] !== null || partSearchTiers($a, '', $hints, $day) !== []) $wrong[] = [$text, $a['available'], $a['stock'], partSearchTiers($a, '', $hints, $day)];
}
check('hinter einer überlesenen Aussage beginnt die nächste Menge neu: „Lieferbar ab Werk weitere 12 Stück im Zulauf“ bleibt unbekannt', !$wrong, $wrong);
// … neben „0 auf Lager“ bleibt es nicht lieferbar, mit Termin ist die Menge die der späteren Staffel
$wrong = [];
foreach (['0 Stück auf Lager, 12 Stück im Zulauf', '0 Stück auf Lager, 12 Stück bestellt', 'Lager: 0, Zulauf: 12', 'In stock: 0, on order: 12', 'Nicht auf Lager, 12 Stück im Zulauf', 'Ausverkauft, 20 Stück bestellt'] as $text) {
    $o = $offerOf($text);
    if ($o['available'] !== false || $o['tiers'] !== []) $wrong[] = [$text, $o['available'], $o['tiers']];
}
foreach ([["0 Stück auf Lager, 12 Stück im Zulauf ab 15.01.$nextYear", true, [['date' => "$nextYear-01-15", 'qty' => 12]]], ["Zulauf: 12 Stück am 15.01.$nextYear", null, [['date' => "$nextYear-01-15", 'qty' => 12]]],
          ['12 Stück im Zulauf, Lieferung in 5 Tagen', null, [['days' => 5, 'qty' => 12, 'firm' => true]]], ['Herstellerlager: 12 Stück in 5 Tagen', null, [['days' => 5, 'qty' => 12]]],
          ["Nicht auf Lager, Zulauf am 15.01.$nextYear", true, [['date' => "$nextYear-01-15"]]], ['Ausverkauft, Zulauf erwartet in 5 Tagen', true, [['days' => 5]]],
          ["Out of stock, incoming 15.01.$nextYear", true, [['date' => "$nextYear-01-15"]]]] as [$text, $available, $tiers]) {
    $o = $offerOf($text);
    if ($o['available'] !== $available || $o['tiers'] != $tiers) $wrong[] = [$text, $o['available'], $o['tiers']];
}
check('„0 Stück auf Lager, 12 Stück im Zulauf“ ist nicht lieferbar; mit Termin („… ab 15.01.“, „Zulauf am 15.01.“) später zu haben, die Menge an der späteren Staffel', !$wrong, $wrong);
// … die Menge beim Händler bleibt, auch wenn die andere davor steht; eine Menge an „sofort“ kommt nie aus Zulauf oder Herstellerlager
$wrong = [];
foreach ([['5 Stück auf Lager, 12 Stück im Zulauf', 5.0, [['days' => 0, 'qty' => 5]]], ['5 Stück auf Lager und 12 Stück im Zulauf', 5.0, [['days' => 0, 'qty' => 5]]], ['Lager: 5 Stück, Zulauf: 0 Stück', 5.0, [['days' => 0, 'qty' => 5]]],
          ['3 pcs in stock and 12 pcs on order', 3.0, [['days' => 0, 'qty' => 3]]], ['3 Stück sofort lieferbar, weitere auf Vorbestellung', 3.0, [['days' => 0, 'qty' => 3]]],
          ['5 Stück verfügbar, Rest auf Vorbestellung', 5.0, [['days' => 0, 'qty' => 5]]], ['Auf Lager: 5 Stück, VPE 10 Stück', 5.0, [['days' => 0, 'qty' => 5]]], ['Min. order 12 pcs, in stock: 40 pcs', 40.0, [['days' => 0, 'qty' => 40]]],
          ['12 Stück', 12.0, [['days' => 0, 'qty' => 12]]], ['Zentrallager: 12 Stück', 12.0, [['days' => 0, 'qty' => 12]]], ['Außenlager: 12 Stück', 12.0, [['days' => 0, 'qty' => 12]]],
          ['Herstellerlager: 12 Stück, auf Lager: 5 Stück', 5.0, [['days' => 0, 'qty' => 5]]], ['12 Stück im Zulauf, 5 Stück auf Lager', 5.0, [['days' => 0, 'qty' => 5]]],
          ['Im Zulauf: 12 Stück. Sofort lieferbar: 5 Stück', 5.0, [['days' => 0, 'qty' => 5]]], ['Zulauf: 12 Stück, auf Lager: 5 Stück', 5.0, [['days' => 0, 'qty' => 5]]],
          ['Herstellerlager: 12 Stück, auf Lager: 5 Stück, weitere in 3 Tagen', 5.0, [['days' => 0, 'qty' => 5], ['days' => 3]]],
          ['5 Stück auf Lager, 12 Stück im Zulauf, Lieferung in 5 Tagen', 5.0, [['days' => 0, 'qty' => 5], ['days' => 5, 'qty' => 12, 'firm' => true]]],
          ['Auf Lager, Herstellerlager: 12 Stück', null, [['days' => 0]]], ['Auf Lager, Zulauf: 12 Stück', null, [['days' => 0]]], ['Auf Lager, 12 Stück bestellt', null, [['days' => 0]]],
          ['Auf Lager, VPE 10 Stück', null, [['days' => 0]]], ['Mindestabnahme: 12 Stück, auf Lager', null, [['days' => 0]]], ['Vorbestellt: 4 Stück, auf Lager', null, [['days' => 0]]]] as [$text, $stock, $tiers]) {
    $a = $avail($text);
    if ($a['available'] !== true || $a['stock'] !== $stock || partSearchTiers($a, '', $hints, $day) != $tiers) $wrong[] = [$text, $a['available'], $a['stock'], partSearchTiers($a, '', $hints, $day)];
}
check('die Menge beim Händler bleibt („5 Stück auf Lager, 12 Stück im Zulauf“ sind 5), auch hinter der anderen; „Auf Lager, Herstellerlager: 12 Stück“ ist lieferbar ohne Menge', !$wrong, $wrong);
// … Mindestabnahme, Verpackungseinheit und Inhalt sind keine Menge
$wrong = [];
foreach (['Mindestabnahme 12 Stück', 'Mindestbestellmenge: 3 Stk.', 'VPE 12 Stück', 'VPE: 10', 'Verpackungseinheit: 4 Stück', 'MOQ: 12 pcs', 'Inhalt: 4 Stück', 'Packungsinhalt 2 Stück', 'Pack of 4 pcs', 'Set of 2',
          'Min. order 12 pcs', 'Minimalne zamówienie: 5 szt.', 'Opakowanie 5 szt.'] as $text) {
    $a = $avail($text);
    if ($a['available'] !== null || $a['stock'] !== null) $wrong[] = [$text, $a['available'], $a['stock']];
}
check('Mindestabnahme, Verpackungseinheit und Inhalt („VPE 12 Stück“, „MOQ: 12 pcs“, „Pack of 4 pcs“) sind kein Bestand', !$wrong, $wrong);
// … eine Verneinung rückt nicht über die überlesenen Wörter an ein „nicht verfügbar“ heran
$wrong = [];
// (im letzten Text überdeckt „lieferbar … unbekannt“ das schon überlesene „Bestellware“: die Wörter beider Stellen zählen)
foreach (['brak auf Bestellung (1 Stk. ab Werk): Derzeit nicht verfügbar', 'Kein Herstellerlager: 12 Stück / derzeit nicht verfügbar', 'kein Zulauf 12 szt.: Ausverkauft', 'Not Vorbestellbar only available)',
          'Kein lieferbar Bestellware Bestellware unbekannt ausverkauft'] as $text) {
    if ($avail($text)['available'] !== false) $wrong[] = [$text, $avail($text)['available']];
}
check('überlesene Wörter und Mengen zählen bei der Reichweite einer Verneinung mit: „Kein Herstellerlager: 12 Stück / derzeit nicht verfügbar“ bleibt nicht lieferbar', !$wrong, $wrong);
// … eine Lieferzeit am Wort bleibt eine Lieferzeit, die Frist der Vorbestellung ist auch mit „ist … möglich“ keine.
// „Lieferant“ ist kein Lieferwort: seine Frist sagt, wann der Händler die Ware hat – der Weg in die Werkstatt kommt dazu (kein firm)
$wrong = [];
foreach ([['Lieferant: 3 Tage', [['days' => 3]]], ['Beim Lieferanten in 3 Tagen', [['days' => 3]]], ['Zulieferer: 5 Tage', [['days' => 5]]], ['Dostawca: 3 dni', [['days' => 3]]],
          ['Lieferumfang 2 Stück, in 3 Tagen', [['days' => 3]]], ['Lieferung in 3 Tagen', [['days' => 3, 'firm' => true]]], ['Dostawa: 3 dni', [['days' => 3, 'firm' => true]]],
          ['Lieferbar ab Werk: 5 Tage', [['days' => 5, 'firm' => true]]], ['Bestellt: 2 Tage Lieferzeit', [['days' => 2, 'firm' => true]]],
          ["Vorbestellung ist bis 31.01.$nextYear möglich", []], ["Pre-order is open until 31.01.$nextYear", []], ["Vorbestellung noch bis 31.01.$nextYear möglich", []],
          ["Vorbestellung nur noch bis 31.01.$nextYear", []]] as [$text, $tiers]) {
    $o = $offerOf($text);
    if ($o['available'] !== null || $o['tiers'] !== $tiers) $wrong[] = [$text, $o['available'], $o['tiers']];
}
check('„Lieferbar ab Werk: 5 Tage“ behält die Lieferzeit, „Lieferant: 3 Tage“ ist keine Ankunft beim Kunden; „Vorbestellung ist bis 31.01. möglich“ ergibt keine Staffel', !$wrong, $wrong);
// … die Texte von Hart bleiben, auch mit einer Menge im Zulauf davor
$hart = fn(string $text) => partSearchTiers($avail($text), '', $hints, $day);
check('Menge im Zulauf vor dem Text von Hart verschiebt dessen Staffeln nicht',
      $hart('10 Stk auf Vorbestellung | Stand: Verfügbare Ware in Ihrer Filiale 2 Stück für Morgen >10 Stück') == [['days' => 0, 'qty' => 2], ['days' => 1, 'qty' => 10, 'more' => true]]
      && $hart('12 Stück im Zulauf / Stand: Verfügbare Ware in Ihrer Filiale 0 Stück für Morgen >10 Stück in 6 Tagen 2 Stück') == [['days' => 1, 'qty' => 10, 'more' => true], ['days' => 6, 'qty' => 2]]
      && $hart('Stand: Verfügbare Ware in Ihrer Filiale 1 Stück für Morgen >10 Stück in 6 Tagen 2 Stück') == [['days' => 0, 'qty' => 1], ['days' => 1, 'qty' => 10, 'more' => true], ['days' => 6, 'qty' => 2]],
      [$hart('10 Stk auf Vorbestellung | Stand: Verfügbare Ware in Ihrer Filiale 2 Stück für Morgen >10 Stück'), $hart('12 Stück im Zulauf / Stand: Verfügbare Ware in Ihrer Filiale 0 Stück für Morgen >10 Stück in 6 Tagen 2 Stück')]);
// … fehlen die Felder (ältere Hinweisdaten), läuft der Code ohne Warnung wie zuvor: die Menge zählt dann als Bestand
$withoutQty = array_diff_key($hints, ['unknown_qty_word' => 1, 'unknown_qty_before' => 1, 'unknown_qty_after' => 1]);
$noWarning = true;
set_error_handler(function () use (&$noWarning) { $noWarning = false; return true; });
$old = partSearchAvailability('5 Stück auf Lager, 12 Stück im Zulauf', $withoutQty);
$oldTiers = partSearchTiers($old, '', $withoutQty, $day);
$oldIncoming = partSearchAvailability('12 Stück im Zulauf', $withoutQty);
restore_error_handler();
check('ohne unknown_qty_word, unknown_qty_before und unknown_qty_after in den Hinweisdaten: keine Warnung, Ergebnisse wie zuvor',
      $noWarning && $old['available'] === true && $old['stock'] === 5.0 && $oldTiers == [['days' => 0, 'qty' => 5]] && $oldIncoming['available'] === true && $oldIncoming['stock'] === 12.0, [$old, $oldTiers, $oldIncoming]);

// ── Bestandszahl ohne Stückwort an der Sofort-Staffel ──
// „Auf Lager: 5“ nennt fünf Stück: die Sofort-Staffel trägt sie, sonst reichte „sofort“ für jede Menge
$wrong = [];
foreach ([['Auf Lager: 5', [['days' => 0, 'qty' => 5]]], ['5 auf Lager', [['days' => 0, 'qty' => 5]]], ['Lagernd (5)', [['days' => 0, 'qty' => 5]]], ['In stock: 12', [['days' => 0, 'qty' => 12]]],
          ['Nur noch 2 auf Lager', [['days' => 0, 'qty' => 2]]], ['Only 3 left in stock', [['days' => 0, 'qty' => 3]]], ['Na stanie: 5', [['days' => 0, 'qty' => 5]]], ['4 St. auf Lager', [['days' => 0, 'qty' => 4]]],
          ['<td>Auf Lager</td><td>5</td>', [['days' => 0, 'qty' => 5]]], ['Auf Lager: 1.200', [['days' => 0, 'qty' => 1200]]],
          ['> 10 lagernd', [['days' => 0, 'qty' => 10, 'more' => true]]], ['Auf Lager: > 10', [['days' => 0, 'qty' => 10, 'more' => true]]], ['Auf Lager: 10+', [['days' => 0, 'qty' => 10, 'more' => true]]],
          // die Zahl steht nicht am Sofort-Wort, aber in einem Satzteil ohne Frist – die Frist im Satzteil davor stört nicht
          ['Bestand: 5, sofort lieferbar', [['days' => 0, 'qty' => 5]]], ['Sofort lieferbar, nur noch 3', [['days' => 0, 'qty' => 3]]], ['Lagerbestand: 15 - sofort lieferbar', [['days' => 0, 'qty' => 15]]],
          ['Nachschub in 5 Tagen; Bestand: 5, sofort lieferbar', [['days' => 5, 'firm' => true], ['days' => 0, 'qty' => 5]]], ['Lagerbestand: 5 – Versand heute', [['days' => 0, 'qty' => 5]]],
          ['Stock: 5, ships today', [['days' => 0, 'qty' => 5]]],
          // neben einer Frist: die Zahl am Sofort-Wort gehört zu „sofort“
          ['Auf Lager: 5, weitere in 3 Tagen', [['days' => 0, 'qty' => 5], ['days' => 3]]], ['Auf Lager: 5 (weitere in 3 Tagen)', [['days' => 0, 'qty' => 5], ['days' => 3]]],
          ['Auf Lager 2 / Nachschub in 5 Tagen', [['days' => 0, 'qty' => 2], ['days' => 5]]], ['Auf Lager: 5, weitere 20 Stück in 5 Tagen', [['days' => 0, 'qty' => 5], ['days' => 5, 'qty' => 20]]],
          ['Lagerbestand: 2, sofort lieferbar; weitere in 5 Tagen', [['days' => 0, 'qty' => 2], ['days' => 5, 'firm' => true]]],
          // unverändert: Stückwort, mehrere Zeiten mit Zahlen
          ['Auf Lager: 5 Stück', [['days' => 0, 'qty' => 5]]], ['5 auf Lager, 20 in 14 Tagen', [['days' => 0, 'qty' => 5], ['days' => 14, 'qty' => 20]]], ['Sofort 5, 3 Tage 20', [['days' => 0, 'qty' => 5], ['days' => 3, 'qty' => 20]]],
          // eine Stückzahl, die an keiner Staffel gelandet ist, gehört zur Sofort-Staffel
          ['2 Stück vorhanden, sofort lieferbar, weitere in 3 Tagen', [['days' => 0, 'qty' => 2], ['days' => 3, 'firm' => true]]],
          ['Bestand 2 Stück. Sofort lieferbar. Weitere in 3 Tagen', [['days' => 0, 'qty' => 2], ['days' => 3, 'firm' => true]]],
          ['4 Stück im Lager Hamburg, sofort versandfertig. Nachlieferung in 5 Tagen', [['days' => 0, 'qty' => 4], ['days' => 5, 'firm' => true]]],
          // … die Menge einer anderen Staffel zählt nicht doppelt; „Auf Lager – heute 3 Stück“ ist dieselbe Aussage zweimal und eine Staffel
          ['Auf Lager – heute 3 Stück', [['days' => 0, 'qty' => 3]]], ['In 5 Tagen. 20 Stück. Sofort lieferbar', [['days' => 5, 'qty' => 20, 'firm' => true], ['days' => 0]]],
          // keine Bestandszahl: die Staffel bleibt ohne Menge – auch bei „fast 0“ (eine 0 streicht hier keine Staffel)
          ['Auf Lager', [['days' => 0]]], ['Auf Lager, 12 Monate Garantie', [['days' => 0]]], ['Auf Lager (Lager No. 5)', [['days' => 0]]], ['Auf Lager, Art.-Nr. 4711', [['days' => 0]]],
          ['Fast 0 auf Lager', [['days' => 0]]],
          // die Zahl gehört zur Frist oder ist schon deren Menge
          ['Sofort lieferbar, in 5 Tagen noch 20', [['days' => 0], ['days' => 5, 'firm' => true]]], ['In 5 Tagen noch 20, sofort lieferbar', [['days' => 5, 'firm' => true], ['days' => 0]]],
          ['Sofort lieferbar, weitere 20 Stück in 5 Tagen', [['days' => 0], ['days' => 5, 'qty' => 20, 'firm' => true]]]] as [$text, $tiers]) {
    $got = partSearchTiers($avail($text), '', $hints, $day);
    if ($got != $tiers) $wrong[] = [$text, $got];
}
check('die Bestandszahl ohne Stückwort („Auf Lager: 5“, „5 auf Lager“, „Bestand: 5, sofort lieferbar“) ist die Menge der Sofort-Staffel – nicht, wenn sie zu einer Frist gehört', !$wrong, $wrong);
// … mit dem Liefertext des Portals wandert sie an dessen Frist, und für eine größere Menge reicht das Angebot nicht
$o = $offerOf('Auf Lager: 5', 'Lieferzeit 2-3 Werktage');
check('„Auf Lager: 5“ mit Liefertext: die Menge steht an der Frist des Liefertexts', $o['tiers'] == [['days' => 3, 'workdays' => true, 'firm' => true, 'qty' => 5]], $o['tiers']);
$covered = fn(string $text, float $qty) => partSearchQtyArrival(array_map(fn($t) => $t + ['arrival' => '2026-12-28'], $offerOf($text)['tiers']), $qty);
check('„Auf Lager: 2“ reicht für 2 Stück, für 4 nicht (short, Bestand 2); „Auf Lager“ ohne Zahl und „> 10 lagernd“ reichen für jede Menge',
      $covered('Auf Lager: 2', 2.0)['short'] === false && $covered('Auf Lager: 2', 4.0) == ['arrival' => null, 'short' => true, 'stock' => 2.0] && $covered('2 auf Lager', 4.0)['short'] === true
      && $covered('Auf Lager', 40.0)['short'] === false && $covered('> 10 lagernd', 40.0)['short'] === false && $covered('Auf Lager: 2, weitere in 3 Tagen', 4.0)['short'] === false,
      [$covered('Auf Lager: 2', 4.0), $covered('Auf Lager', 40.0), $covered('> 10 lagernd', 40.0), $covered('Auf Lager: 2, weitere in 3 Tagen', 4.0)]);
// … ein von Hand gebautes Ergebnis ohne stock_at (ältere Aufrufer) bleibt ohne Zuordnung
check('ohne stock_at bleibt die Sofort-Staffel ohne Menge', partSearchTiers(['available' => true, 'stock' => 5.0, 'text' => 'Auf Lager: 5'], '', $hints, $day) === [['days' => 0]]);

// ── Mengen an überlesenen Stellen: gesucht wird nur in den 64 Bytes davor und dahinter ──
// Am Rand des Ausschnitts ist nicht zu sehen, was davor oder dahinter steht: dort zählt die Menge nicht (sonst würde aus „112 St“ eine 12)
$edgeHints = ['unknown_qty_before' => [['pattern' => '(?:^|(?<=,))\\s*(?<q>\\d+ St)\\s+$', 'value' => '']], 'unknown_qty_after' => [['pattern' => '^\\s*:\\s*(?<q>\\d+)(?!\\d)', 'value' => '']]];
$edge = fn(string $text) => partSearchUnknownSpans($text, 'WORT', $edgeHints);
$wrong = [];
foreach ([['12 St WORT', [[6, 4, [[0, 5]]]]],
          // die Zahl beginnt vor dem Ausschnitt: keine Menge
          ['112 St'.str_repeat(' ', 59).'WORT', [[65, 4, []]]],
          // der Ausschnitt beginnt am Textanfang oder hinter einem Trennzeichen: die Menge zählt
          ['12 St'.str_repeat(' ', 59).'WORT', [[64, 4, [[0, 5]]]]], ['Lager, 12 St'.str_repeat(' ', 57).'WORT', [[69, 4, [[7, 5]]]]],
          // unmittelbar hinter der vorigen Stelle beginnt der Ausschnitt neu
          ['WORT 12 St WORT', [[0, 4, []], [11, 4, [[5, 5]]]]],
          ['WORT: 12', [[0, 4, [[6, 2]]]]],
          // die Zahl geht hinter dem Ausschnitt weiter: keine Menge
          ['WORT:'.str_repeat(' ', 61).'125 St', [[0, 4, []]]],
          // der Ausschnitt endet am Textende oder an der nächsten Stelle: die Menge zählt
          ['WORT:'.str_repeat(' ', 61).'12', [[0, 4, [[66, 2]]]]], ['WORT: 12WORT', [[0, 4, [[6, 2]]], [8, 4, []]]],
          // der Ausschnitt zerschneidet kein Zeichen aus mehreren Bytes
          [str_repeat('ä', 40).',  12 St WORT', [[89, 4, [[83, 5]]]]], ['WORT:  12 St '.str_repeat('ä', 40), [[0, 4, [[7, 2]]]]]] as [$text, $want]) {
    if ($edge($text) !== $want) $wrong[] = [$text, $edge($text)];
}
check('Menge an einer überlesenen Stelle: am Rand des 64-Byte-Ausschnitts zählt sie nicht, am Textanfang, hinter einem Trennzeichen und an der Nachbarstelle schon; Umlaute werden nicht zerschnitten', !$wrong, $wrong);

// Lesarten der Mengen und Aussagen als Tabellen – je Zeile: Text, lieferbar (null = unbekannt), Bestand, Staffeln der Verfügbarkeit als JSON;
// „JJJJ“ steht für das Jahr nach dem Prüftag
$readings = function (array $rows) use ($avail, $tiersDelivery, $nextYear): array {
    $wrong = [];
    foreach ($rows as [$text, $available, $stock, $tiers]) {
        [$text, $tiers] = [str_replace('JJJJ', (string)$nextYear, $text), json_decode(str_replace('JJJJ', (string)$nextYear, $tiers), true)];
        $read = $avail($text);
        if ($read['available'] !== $available || $read['stock'] !== ($stock === null ? null : (float)$stock) || $tiersDelivery($text) != $tiers) {
            $wrong[] = [$text, $read['available'], $read['stock'], $tiersDelivery($text)];
        }
    }
    return $wrong;
};
$wrong = $readings([
    ['Zulauf: 12 Stück verfügbar', true, 12, '[{"days":0,"qty":12}]'], ['Zulauf: 12 verfügbar', true, 12, '[{"days":0,"qty":12}]'],
    ['Zulauf (12 Stück) lieferbar', true, 12, '[{"days":0,"qty":12}]'], ['Bestellt: 12 Stück lieferbar', true, 12, '[{"days":0,"qty":12}]'],
    ['Incoming: 12 pcs available', true, 12, '[{"days":0,"qty":12}]'], ['Auf Bestellung: 12 Stück verfügbar', true, 12, '[{"days":0,"qty":12}]'],
    ['Zulauf: 12 Stk. verfügbar', true, 12, '[{"days":0,"qty":12}]'], ['Incoming: 12 pcs. available', true, 12, '[{"days":0,"qty":12}]'],
    ['Erwartet: 5 Stück sofort lieferbar', true, 5, '[{"days":0,"qty":5}]'], ['Nachschub: 5 Stück auf Lager', true, 5, '[{"days":0,"qty":5}]'], ['Zulauf: 12 Stück', null, null, '[]'],
    ['Zulauf: 12 Stück Verfügbar: 5', true, 5, '[{"days":0,"qty":5}]'], ['Bestand: 5 | Zulauf: 12 | Verfügbar: 5', true, 5, '[{"days":0,"qty":5}]'],
    ['Zulauf: 12 Stück, verfügbar ab 15.01.JJJJ', true, null, '[{"date":"JJJJ-01-15","qty":12}]'], ['Zulauf: 12 Stück, sofort lieferbar', true, null, '[{"days":0}]'],
]);
check('eine Menge am Zulauf-Wort mit Lieferwort dahinter ist die Menge des Lieferworts („Zulauf: 12 Stück verfügbar“ sind 12 lieferbar), auch hinter dem Abkürzungspunkt; ohne Lieferwort, vor einem Etikett mit eigener Zahl und vor einem Komma bleibt sie beim Zulauf', !$wrong, $wrong);
$wrong = $readings([
    ['Lieferbar ohne Vorbestellung: 5 Stück', true, 5, '[{"days":0,"qty":5}]'], ['Ohne Vorbestellung: 5 Stück verfügbar', true, 5, '[{"days":0,"qty":5}]'],
    ['Available without pre-order: 5 pcs', true, 5, '[{"days":0,"qty":5}]'], ['Dostępny bez zamówienia: 5 szt.', true, 5, '[{"days":0,"qty":5}]'],
    ['Lieferbar ohne eine Vorbestellung: 5 Stück', true, 5, '[{"days":0,"qty":5}]'], ['nicht Zulauf 40 Stk., nur 5 in stock', true, 5, '[{"days":0,"qty":5}]'],
    ['Vorbestellung: 12 Stück', null, null, '[]'], ['Keine Vorbestellung: 12 Stück', null, null, '[]'],
]);
check('„ohne Vorbestellung“, „without pre-order“, „bez zamówienia“ sind kein Zulauf: die Menge dahinter ist Bestand; „Vorbestellung: 12 Stück“ und „Keine Vorbestellung: 12 Stück“ bleiben unbekannt', !$wrong, $wrong);
$wrong = $readings([
    ['Lieferant: 5 Stück sofort lieferbar', null, null, '[]'], ['Herstellerlager: 5 Stück sofort', null, null, '[]'], ['Herstellerlager: 5 Stück sofort lieferbar', null, null, '[]'],
    ['Supplier: 5 pcs available now', null, null, '[]'], ['Herstellerlager: sofort', null, null, '[]'], ['Herstellerlager: sofort verfügbar', null, null, '[]'],
    ['2 pcs beim Hersteller: Sofort lieferbar', null, null, '[]'], ['Lieferant: sofort lieferbar', null, null, '[]'], ['Ab Werk: sofort lieferbar', null, null, '[]'],
    ['Herstellerlager: 3 auf Lager', null, null, '[]'], ['Lieferant: 12 Stück lagernd', null, null, '[]'], ['Supplier stock: in stock', null, null, '[]'],
    ['Herstellerlager: 3 w magazynie', null, null, '[]'], ['Verfügbar beim Hersteller: sofort', null, null, '[]'], ['Verfügbar beim Hersteller: sofort lieferbar', null, null, '[]'],
    ['Verfügbar beim Hersteller: 5 Stück sofort lieferbar', null, null, '[]'], ['Available from supplier: in stock', null, null, '[]'], ['Lieferbar ab Werk: sofort', null, null, '[]'],
    ['Lieferant: Verfügbar: 5 Stück', null, null, '[]'], ['Hersteller-Lager: 10 pcs', null, null, '[]'], ['Hersteller - Lager: 10 pcs', true, 10, '[{"days":0,"qty":10}]'],
    ['Lieferbar ab Werk, sofort', true, null, '[{"days":0}]'], ['Lieferant: 3 Tage', null, null, '[{"days":3}]'],
]);
check('Etikett für das Lager des Herstellers („Herstellerlager: sofort lieferbar“, „Lieferant: 12 Stück lagernd“, „Verfügbar beim Hersteller: sofort“): was dahinter steht, ist kein Bestand beim Händler; „Hersteller - Lager: 10 pcs“ und „Lieferbar ab Werk, sofort“ bleiben lieferbar', !$wrong, $wrong);
$wrong = $readings([
    ['Herstellerlager: 12 Stück noch verfügbar', null, null, '[]'], ['Herstellerlager: noch 12 Stück verfügbar', null, null, '[]'], ['Herstellerlager: nur noch 3 Stück', null, null, '[]'],
    ['Lieferant: 5 Stück aktuell auf Lager', null, null, '[]'], ['Supplier: 5 pcs currently available', null, null, '[]'], ['Stan u producenta: jeszcze 4 szt.', null, null, '[]'],
    ['Beim Hersteller derzeit verfügbar', null, null, '[]'], ['Beim Hersteller noch 5 Stück verfügbar', null, null, '[]'], ['Lieferbar nur ab Werk', null, null, '[]'],
    ['Verfügbar nur beim Hersteller', null, null, '[]'], ['Available only from manufacturer', null, null, '[]'], ['Verfügbar: nur 3 Stück ab Werk', null, null, '[]'],
    ['Ab Werk 5 Stück lieferbar', null, null, '[]'], ['Lager: 3, beim Hersteller 5 Stück verfügbar', null, null, '[]'], ['Nur noch 2 Stück auf Lager', true, 2, '[{"days":0,"qty":2}]'],
    ['Noch 3 Stück auf Lager, weitere beim Hersteller verfügbar', true, 3, '[{"days":0,"qty":3}]'], ['10 Stk sind beim Hersteller 5 in stock', true, 5, '[{"days":0,"qty":5}]'],
    ['20 Stück beim Hersteller - 12 in stock', true, 12, '[{"days":0,"qty":12}]'], ['Derzeit lieferbar', true, null, '[{"days":0}]'],
    ['im Zulauf 40 Stück auf Lager', true, 40, '[{"days":0,"qty":40}]'], ['Im Zulauf: 3 Auf Lager: 3', true, 3, '[{"days":0,"qty":3}]'],
]);
check('Zustandswörter in der Herstelleraussage („Herstellerlager: noch 12 Stück“, „Lieferbar nur ab Werk“, „Beim Hersteller derzeit verfügbar“, „Ab Werk 5 Stück lieferbar“) – der Bestand beim Händler bleibt („Nur noch 2 Stück auf Lager“, „20 Stück beim Hersteller - 12 in stock“, „im Zulauf 40 Stück auf Lager“)', !$wrong, $wrong);
$wrong = $readings([
    ['3 Sätze auf Lager', true, 3, '[{"days":0,"qty":3}]'], ['8 Packungen auf Lager', true, 8, '[{"days":0,"qty":8}]'], ['2 Paar lieferbar', true, 2, '[{"days":0,"qty":2}]'],
    ['3 sets in stock', true, 3, '[{"days":0,"qty":3}]'], ['2 pary dostępne', true, 2, '[{"days":0,"qty":2}]'], ['5 kpl. na stanie', true, 5, '[{"days":0,"qty":5}]'],
    ['Inhalt 4 Stück pro Satz, 3 Sätze auf Lager', true, 3, '[{"days":0,"qty":3}]'], ['VE 4 Stück, 3 VE auf Lager', true, 3, '[{"days":0,"qty":3}]'],
    ['Lieferumfang: 2 Sätze Bremsbeläge, auf Lager', true, null, '[{"days":0}]'],
]);
check('Packungswörter zählen als Stückwort am Bestand („3 Sätze auf Lager“, „2 Paar lieferbar“, „5 kpl. na stanie“); die Menge im Lieferumfang ist kein Bestand', !$wrong, $wrong);
$wrong = $readings([
    ['Auf Lager: 3, 12 Stück im Zulauf', true, 3, '[{"days":0,"qty":3}]'], ['Auf Lager: 2. 100 Stück im Zulauf', true, 2, '[{"days":0,"qty":2}]'],
    ['Bestand: 3, 12 Stück bestellt', true, 3, '[{"days":0,"qty":3}]'], ['In stock: 2, 100 pcs on order', true, 2, '[{"days":0,"qty":2}]'],
    ['Na stanie: 2, 100 szt. w drodze', true, 2, '[{"days":0,"qty":2}]'], ['Lagernd: 5, 12 Stück beim Hersteller', true, 5, '[{"days":0,"qty":5}]'],
    ['Auf Lager 1,5 Stück im Zulauf', true, null, '[{"days":0}]'], ['Preis 3,50 Stück im Zulauf', null, null, '[]'],
]);
check('Komma oder Punkt hinter der Bestandszahl trennt sie von der Menge im Zulauf („Auf Lager: 3, 12 Stück im Zulauf“ sind 3); das Komma einer Dezimalzahl trennt nicht', !$wrong, $wrong);
$wrong = $readings([
    ['Sofort: 5 | 3 Tage: 20 | 10 Tage: 50', true, 5, '[{"days":0,"qty":5},{"days":3,"qty":20},{"days":10,"qty":50}]'],
    ['Sofort: 5 • 3 Tage: 20 • 10 Tage: 50', true, 5, '[{"days":0,"qty":5},{"days":3,"qty":20},{"days":10,"qty":50}]'],
    ['Sofort: 5 || 3 Tage: 20 || 10 Tage: 50', true, 5, '[{"days":0,"qty":5},{"days":3,"qty":20},{"days":10,"qty":50}]'],
    ['Sofort: 5 / 3 Tage: 20 / 10 Tage: 50', true, 5, '[{"days":0,"qty":5},{"days":3,"qty":20},{"days":10,"qty":50}]'],
    ['erwartet am 15.01.JJJJ | 1 in stock', true, 1, '[{"date":"JJJJ-01-15"},{"days":0,"qty":1}]'], ['3 Tage: 20 | Sofort: 5', true, 5, '[{"days":3,"qty":20},{"days":0,"qty":5}]'],
]);
check('Zellgrenzen „|“, „•“, „||“ und „ / “ trennen die Staffeln („Sofort: 5 | 3 Tage: 20 | 10 Tage: 50“)', !$wrong, $wrong);
$wrong = $readings([
    ['Lagernd: 1.200 Stück', true, 1200, '[{"days":0,"qty":1200}]'], ['1.200 Stück auf Lager', true, 1200, '[{"days":0,"qty":1200}]'],
    ['In stock: 1.200 pcs', true, 1200, '[{"days":0,"qty":1200}]'], ['Lagernd: 12.000 Stück', true, 12000, '[{"days":0,"qty":12000}]'],
    ['Auf Lager: 1.200 Stück, weitere 3.000 Stück in 5 Tagen', true, 1200, '[{"days":0,"qty":1200},{"days":5,"qty":3000}]'],
    ['Sofort: 1.200 / 3 Tage: 5.000', true, 1200, '[{"days":0,"qty":1200},{"days":3,"qty":5000}]'], ['1.200 Stück im Zulauf', null, null, '[]'],
    ['Auf Lager: 5, 1.200 Stück im Zulauf', true, 5, '[{"days":0,"qty":5}]'], ['Auf Lager: 1.5 Stück', true, null, '[{"days":0}]'], ['Auf Lager: 1.2000 Stück', true, null, '[{"days":0}]'],
    ['Auf Lager: 12.50 Stück', true, null, '[{"days":0}]'], ['Auf Lager: 1.200+', true, 1200, '[{"days":0,"qty":1200,"more":true}]'],
    ['1.200+ auf Lager', true, 1200, '[{"days":0,"qty":1200,"more":true}]'], ['1.200 auf Lager und weitere in 3 Tagen', true, 1200, '[{"days":0,"qty":1200},{"days":3}]'],
]);
check('Tausenderpunkt in der Menge („Lagernd: 1.200 Stück“ sind 1200, auch an der Staffel und mit „+“); „1.5“, „1.2000“ und „12.50“ sind keine Menge', !$wrong, $wrong);
$wrong = $readings([
    ['Min. Bestand 2, auf Lager: 5', true, 5, '[{"days":0,"qty":5}]'], ['Mindestbestand: 2, Lagerbestand: 5', true, 5, '[{"days":0,"qty":5}]'],
    ['Meldebestand 3, auf Lager 10', true, 10, '[{"days":0,"qty":10}]'], ['Safety stock 3, in stock: 10', true, 10, '[{"days":0,"qty":10}]'],
    ['Reorder level: 4, in stock: 9', true, 9, '[{"days":0,"qty":9}]'], ['Mindestbestand: 2', null, null, '[]'],
]);
check('Mindest- und Meldebestand sind kein Bestand („Min. Bestand 2, auf Lager: 5“ sind 5)', !$wrong, $wrong);
$wrong = $readings([
    ['Auf Lager: 5+', true, 5, '[{"days":0,"qty":5,"more":true}]'], ['Auf Lager: 5+ Stück', true, 5, '[{"days":0,"qty":5,"more":true}]'],
    ['Auf Lager: 5 +', true, 5, '[{"days":0,"qty":5,"more":true}]'], ['Lagernd (20+)', true, 20, '[{"days":0,"qty":20,"more":true}]'],
    ['Auf Lager: 5 + 10 Stück in 3 Tagen', true, 5, '[{"days":0,"qty":5},{"days":3,"qty":10}]'], ['Auf Lager: 5 +20 in 3 Tagen', true, 5, '[{"days":0,"qty":5},{"days":3}]'],
    ['Auf Lager: 5 + Zulauf 20', true, 5, '[{"days":0,"qty":5}]'], ['Auf Lager: 5 + Versand', true, 5, '[{"days":0,"qty":5}]'],
    ['Auf Lager: >5, sofort', true, 5, '[{"days":0,"qty":5,"more":true}]'],
]);
check('„5+“ heißt mehr als fünf; ein Plus vor einer weiteren Angabe nicht („Auf Lager: 5 + 10 Stück in 3 Tagen“)', !$wrong, $wrong);
$wrong = $readings([
    ['Auf Lager: 5; 20 Stück am 15.01.JJJJ', true, 5, '[{"days":0,"qty":5},{"date":"JJJJ-01-15","qty":20}]'],
    ['Auf Lager: 5, weitere 20 Stück am 15.01.', true, 5, '[{"days":0,"qty":5},{"date":"JJJJ-01-15","qty":20}]'],
    ['In stock: 5, 20 pcs on 15.01.', true, 5, '[{"days":0,"qty":5},{"date":"JJJJ-01-15","qty":20}]'],
    ['Auf Lager: 5, 20 Stück bis 15.01.', true, 5, '[{"days":0,"qty":5},{"date":"JJJJ-01-15","qty":20}]'],
    ['Auf Lager: 5, 20 Stück ab dem 15.01.', true, 5, '[{"days":0,"qty":5},{"date":"JJJJ-01-15","qty":20}]'],
    ['Na stanie: 5, 20 szt. od 15.01.', true, 5, '[{"days":0,"qty":5},{"date":"JJJJ-01-15","qty":20}]'],
    ['Na stanie: 5, 20 szt. do 15.01.', true, 5, '[{"days":0,"qty":5},{"date":"JJJJ-01-15","qty":20}]'],
    ['Auf Lager: 5 Stück, 20 Stück zum 15.01.JJJJ', true, 5, '[{"days":0,"qty":5},{"date":"JJJJ-01-15","qty":20}]'],
    ['Heute 2 Stück, 5 Stück bis morgen', true, 2, '[{"days":0,"qty":2},{"days":1,"qty":5}]'], ['Auf Lager: 5 Stück am 15.01.JJJJ', true, 5, '[{"days":0,"qty":5},{"date":"JJJJ-01-15"}]'],
    ['Auf Lager: 5 Stück bis 15.01.JJJJ', true, 5, '[{"days":0,"qty":5},{"date":"JJJJ-01-15"}]'], ['Auf Lager: 5 Stück ab 15.01.JJJJ', true, 5, '[{"days":0,"qty":5},{"date":"JJJJ-01-15"}]'],
    ['Auf Lager: 5 Stück in 3 Tagen', true, 5, '[{"days":0,"qty":5},{"days":3}]'], ['In stock: 5 pcs within 3 days', true, 5, '[{"days":0,"qty":5},{"days":3}]'],
    ['Auf Lager: 5, 20 Stück in 3 Tagen', true, 5, '[{"days":0,"qty":5},{"days":3,"qty":20}]'],
]);
check('die Menge vor einem Verhältniswort gehört zum Termin dahinter („Auf Lager: 5, 20 Stück am 15.01.“), die Zahl unmittelbar am Sofort-Wort bleibt dort („Auf Lager: 5 Stück am 15.01.“)', !$wrong, $wrong);
$wrong = $readings([
    ['Auf Lager: 5 Stück, sofort lieferbar', true, 5, '[{"days":0,"qty":5}]'], ['In stock - ships today (5 left)', true, 5, '[{"days":0,"qty":5}]'],
    ['Auf Lager – heute 3 Stück', true, 3, '[{"days":0,"qty":3}]'], ['Filiale Hamburg: 2 Stück sofort, Zentrallager: sofort lieferbar', true, 2, '[{"days":0,"qty":2},{"days":0}]'],
    ['2 Stück sofort, Rest sofort lieferbar', true, 2, '[{"days":0,"qty":2},{"days":0}]'], ['Auf Lager: 5 Stück, im Zentrallager sofort', true, 5, '[{"days":0,"qty":5},{"days":0}]'],
    ['Auf Lager: 5, bei Bestellung bis 14 Uhr Versand heute', true, 5, '[{"days":0,"qty":5}]'],
    ['5 Stück sofort, in 3 Tagen: 20 Stück', true, 5, '[{"days":0,"qty":5},{"days":3,"qty":20}]'], ['2 Stück sofort, morgen 5 Stück', true, 2, '[{"days":0,"qty":2},{"days":1,"qty":5}]'],
]);
check('dieselbe Aussage zweimal ergibt eine Sofort-Staffel („Auf Lager: 5 Stück, sofort lieferbar“), ein anderes Lager eine zweite; die Menge hinter der Frist gehört zur Frist („5 Stück sofort, in 3 Tagen: 20 Stück“)', !$wrong, $wrong);
$wrong = $readings([
    ['Auf Lager: 3 40 pcs ab Werk', true, 3, '[{"days":0,"qty":3}]'], ['Auf Lager: 3, derzeit MOQ: 2 Stk. / > 10 pcs', true, 3, '[{"days":0,"qty":3}]'],
    ['Auf Lager: 3 (Karton mit 40 Stück)', true, 3, '[{"days":0,"qty":3}]'], ['Auf Lager: 3 - 20 Stk', true, 3, '[{"days":0,"qty":3}]'],
    ['Lagernd (3) 40 Stück je Karton', true, 3, '[{"days":0,"qty":3}]'], ['Auf Lager: 2 – Mindestbestellmenge: 5 Stk 40 Stück on backorder', true, 2, '[{"days":0,"qty":2}]'],
    ['5 auf Lager - 40 Stück', true, 5, '[{"days":0,"qty":5}]'], ['Auf Lager: 12 (davon 5 Stück reserviert)', true, 12, '[{"days":0,"qty":5}]'],
    ['Bestand: 10 Stück, 3 Stück sofort lieferbar', true, 10, '[{"days":0,"qty":3}]'],
]);
check('die Zahl am Sofort-Wort ist die Obergrenze seiner Staffel („Auf Lager: 3 (Karton mit 40 Stück)“ sind 3); „Bestand: 10 Stück, 3 Stück sofort lieferbar“ sind sofort 3', !$wrong, $wrong);
$wrong = $readings([
    ['In stock: 20 pcs on order', true, 20, '[{"days":0,"qty":20}]'], ['Lagernd: 5 Stück bestellt', true, 5, '[{"days":0,"qty":5}]'],
    ['Auf Lager: 12 Stück ab Werk lieferbar', null, null, '[]'], ['In stock: 20 Stk. lieferbar ab Werk', true, 20, '[{"days":0,"qty":20}]'],
    ['Auf Lager: 5 Stück Bestellt: 12 Stück', true, 5, '[{"days":0,"qty":5}]'], ['Menge: 12 Stück ab Werk lieferbar', null, null, '[]'], ['Auf Lager: 12 Stück im Zulauf', null, null, '[]'],
    ['Bestand: 12 Stück im Zulauf', null, null, '[]'], ['Verfügbar: 12 Stück auf Vorbestellung', null, null, '[]'],
    ['0 Stück auf Lager: 3 Stück lieferbar, sobald Ware eintrifft', false, null, '[]'],
]);
check('die Menge unmittelbar am Lager-Etikett bleibt beim Etikett („In stock: 20 pcs on order“ sind 20, „Auf Lager: 5 Stück Bestellt: 12 Stück“ sind 5); mit dem Ort dahinter gehört sie zum Hersteller („Auf Lager: 12 Stück ab Werk lieferbar“)', !$wrong, $wrong);
$wrong = $readings([
    ['Auf Bestellung: 40 pcs. Lieferbar ab Werk (2 pcs)', null, null, '[]'], ['Lieferbar auf Anfrage: 3 pcs. Lieferbar ab Werk: 5 szt.', null, null, '[]'],
    ['Dostępny, 2 in stock – beim Hersteller verfügbar', true, 2, '[{"days":0,"qty":2}]'], ['Lieferbar – ab Werk', null, null, '[]'],
    ['Auf Lager – ab Werk lieferbar', true, null, '[{"days":0}]'], ['5 Stk. auf Lager – beim Hersteller verfügbar', true, 5, '[{"days":0,"qty":5}]'],
    ['Zulauf: 12 Stk. Lieferbar ab Werk', null, null, '[]'], ['1 Stück waren verfügbar 10 Stk. beim Hersteller', null, null, '[]'],
    ['Supplier stock: 12 pieces 20 Stk sofort lieferbar: Auf Bestellung: 3 Stk', true, 20, '[{"days":0,"qty":20}]'], ['Herstellerlager: 1 Stk. weitere 12 Stück im Zulauf', null, null, '[]'],
    ['Lieferbar ab Werk Auf Bestellung: 10 Stück - only Sofort lieferbar', true, null, '[{"days":0}]'], ['Today ob verfügbar | Vorbestell', null, null, '[]'],
    ['Heute, wenn verfügbar | Vorbestellung', null, null, '[]'],
]);
check('das Lieferwort einer anderen überlesenen Aussage zählt nicht als Lieferwort an der Menge („Auf Bestellung: 40 pcs. Lieferbar ab Werk (2 pcs)“ bleibt unbekannt); hinter einer überlesenen Aussage beginnt ein neuer Satzteil; Verfügbarkeit und Staffeln überlesen dasselbe', !$wrong, $wrong);

// Zuordnung der Mengen zu den Zeiten, Mengen ohne Bestand, Spannen, Klammerformen, Etiketten, Ober- und Untergrenzen
$wrong = $readings([
    ['2 Stück sofort, morgen 5 Stück, in 3 Tagen 10 Stück', true, 2, '[{"days":0,"qty":2},{"days":1,"qty":5},{"days":3,"qty":10}]'],
    ['2 Stück sofort, morgen: 5 Stück, in 3 Tagen: 10 Stück', true, 2, '[{"days":0,"qty":2},{"days":1,"qty":5},{"days":3,"qty":10}]'],
    ['1 Stück sofort, für morgen 10 Stück, in 6 Tagen 2 Stück', true, 1, '[{"days":0,"qty":1},{"days":1,"qty":10},{"days":6,"qty":2}]'],
    ['3 Stück sofort, 10 Stück in 2 Tagen, 20 Stück in 5 Tagen', true, 3, '[{"days":0,"qty":3},{"days":2,"qty":10},{"days":5,"qty":20}]'],
    ['2 pcs now, tomorrow 5 pcs, in 3 days 10 pcs', true, 2, '[{"days":0,"qty":2},{"days":1,"qty":5},{"days":3,"qty":10}]'],
    ['2 szt. od ręki, jutro 5 szt., za 3 dni 10 szt.', true, 2, '[{"days":0,"qty":2},{"days":1,"qty":5},{"days":3,"qty":10}]'],
    ['Sofort 2 Stück, morgen 5 Stück, in 3 Tagen 10 Stück', true, 2, '[{"days":0,"qty":2},{"days":1,"qty":5},{"days":3,"qty":10}]'],
    ['2 Stück sofort, 5 Stück morgen, in 3 Tagen 10 Stück', true, 2, '[{"days":0,"qty":2},{"days":1,"qty":5},{"days":3,"qty":10}]'],
    ['Lieferzeit 3 Tage, 5 Stück auf Lager', true, 5, '[{"days":3,"qty":5,"firm":true}]'], ['5 Stück auf Lager, Lieferzeit 3 Tage', true, 5, '[{"days":3,"qty":5,"firm":true}]'],
    ['2 Stück sofort, weitere in 3 Tagen', true, 2, '[{"days":0,"qty":2},{"days":3}]'],
    ['Auf Lager 2 Stück. In 3 Tagen 5 Stück. In 7 Tagen 10 Stück.', true, 2, '[{"days":0,"qty":2},{"days":3,"qty":5},{"days":7,"qty":10}]'],
    ['2 Stück sofort | 5 Stück morgen | 10 Stück in 3 Tagen', true, 2, '[{"days":0,"qty":2},{"days":1,"qty":5},{"days":3,"qty":10}]'],
    ['morgen 5 Stück, 2 Stück sofort', true, 5, '[{"days":1,"qty":5},{"days":0,"qty":2}]'], ['10 Stück in 3 Tagen, sofort 2 Stück', true, 10, '[{"days":3,"qty":10},{"days":0,"qty":2}]'],
    ['1 Stück heute, morgen >10 Stück, 2 Stück in 6 Tagen', true, 1, '[{"days":0,"qty":1},{"days":1,"qty":10,"more":true},{"days":6,"qty":2}]'],
    ['Verfügbare Ware in Ihrer Filiale 1 Stück für Morgen >10 Stück in 6 Tagen 2 Stück', true, 1, '[{"days":0,"qty":1},{"days":1,"qty":10,"more":true},{"days":6,"qty":2}]'],
    ['Stand: Verfügbare Ware in Ihrer Filiale 0 Stück für Morgen >10 Stück in 6 Tagen 2 Stück', true, 10, '[{"days":1,"qty":10,"more":true},{"days":6,"qty":2}]'],
    ['2 Stück sofort morgen 5 Stück in 3 Tagen 10 Stück', true, 2, '[{"days":0,"qty":2},{"days":1,"qty":5},{"days":3,"qty":10}]'],
    ['5 Stück sofort in 3 Tagen: 20 Stück', true, 5, '[{"days":0,"qty":5},{"days":3,"qty":20}]'],
]);
check('steht jede Menge mit genau einer Zeit allein in ihrem Satzteil, gehört sie zu dieser Zeit – gleich, ob sie davor oder dahinter steht („2 Stück sofort, morgen 5 Stück, in 3 Tagen 10 Stück“); sonst entscheidet die Reihenfolge im Text („Verfügbare Ware in Ihrer Filiale 1 Stück für Morgen >10 Stück in 6 Tagen 2 Stück“)', !$wrong, $wrong);
$wrong = $readings([
    ['2 auf Lager, morgen 5, in 3 Tagen 10', true, 2, '[{"days":0,"qty":2},{"days":1,"qty":5},{"days":3,"qty":10}]'],
    ['5 auf Lager, in 3 Tagen 20', true, 5, '[{"days":0,"qty":5},{"days":3,"qty":20}]'], ['Sofort lieferbar, 20 morgen', true, null, '[{"days":0},{"days":1,"qty":20,"firm":true}]'],
    ['5 sofort, 20 in 3 Tagen, in 7 Tagen 50', true, 5, '[{"days":0,"qty":5},{"days":3,"qty":20},{"days":7,"qty":50}]'],
    ['In 3 Tagen 20, 5 auf Lager', true, 5, '[{"days":3,"qty":20},{"days":0,"qty":5}]'], ['Sofort 5, 3 Filialen', true, 5, '[{"days":0,"qty":5}]'],
    ['5 auf Lager, in 3 Tagen 20 €', true, 5, '[{"days":0,"qty":5},{"days":3}]'], ['12 V, sofort 5, morgen 10', true, 5, '[{"days":0,"qty":5},{"days":1,"qty":10}]'],
    ['5 in stock, in 3 days 20', true, 5, '[{"days":0,"qty":5},{"days":3,"qty":20}]'], ['5 w magazynie, za 3 dni 20', true, 5, '[{"days":0,"qty":5},{"days":3,"qty":20}]'],
]);
check('Zahlen ohne Stückwort hängen an der Zeit, an der sie unmittelbar stehen („2 auf Lager, morgen 5, in 3 Tagen 10“); „3 Filialen“, ein Preis und „12 V“ sind keine Menge', !$wrong, $wrong);
$wrong = $readings([
    ['Zusätzlich 12 Stück im Zulauf', null, null, '[]'], ['Insgesamt 12 Stück unterwegs', null, null, '[]'], ['Wir haben noch 12 Stück nachbestellt', null, null, '[]'],
    ['Leider nur 2 Stück unterwegs', null, null, '[]'], ['Obecnie 5 szt. w drodze', null, null, '[]'], ['Kolejne 20 szt. w drodze', null, null, '[]'],
    ['about another 20 pcs on order', null, null, '[]'], ['Berlin 5 Stück im Zulauf', null, null, '[]'], ['Wir erwarten 12 Stück im Zulauf', null, null, '[]'],
    ['Sobald Ware eintrifft 40 Stück auf Lager', null, null, '[]'], ['Sofort lieferbar, leider nur 2 Stück unterwegs', true, null, '[{"days":0}]'],
    ['Auf Lager – insgesamt 12 Stück unterwegs', true, null, '[{"days":0}]'], ['In stock, another 20 pcs on order', true, null, '[{"days":0}]'],
    ['W magazynie, kolejne 20 szt. w drodze', true, null, '[{"days":0}]'], ['Auf Lager: 5 Stück, ca. weitere 20 Stück im Zulauf', true, 5, '[{"days":0,"qty":5}]'],
    ['Nicht lieferbar, zusätzlich 5 Stück im Zulauf', false, null, '[]'], ['Filiale Hamburg 5 Stück im Zulauf', true, 5, '[{"days":0,"qty":5}]'],
    ['Lager Hamburg 12 Stück im Zulauf', true, 12, '[{"days":0,"qty":12}]'], ['Bestand 5 Stück im Zulauf', true, 5, '[{"days":0,"qty":5}]'],
    ['Vorrat 5 Stück im Zulauf', true, 5, '[{"days":0,"qty":5}]'], ['Zentrallager 5 Stück im Zulauf', true, 5, '[{"days":0,"qty":5}]'],
    ['Heute 5 Stück im Zulauf 10 Stück', true, 5, '[{"days":0,"qty":5}]'], ['Hamburg 5 Stück Zulauf 10 Stück', true, 5, '[{"days":0,"qty":5}]'],
    ['Ab 100 Stück Vorbestellung', true, 100, '[{"days":0,"qty":100}]'], ['Auf Lager. Für Mengen ab 100 Stück Vorbestellung', true, 100, '[{"days":0,"qty":100}]'],
    ['Mengen über 100 Stück auf Vorbestellung', true, 100, '[{"days":0,"qty":100}]'], ['Bei Abnahme von 5 Stück Vorbestellung nötig', true, 5, '[{"days":0,"qty":5}]'],
    ['Kein 5 Stück im Zulauf', false, null, '[]'], ['Don\'t 5 pcs on order', false, null, '[]'], ['Bestand: 10 5 Stk sind im Zulauf', true, 10, '[{"days":0,"qty":10}]'],
    ['Auf Lager: 20 2 Stk beim Hersteller', true, 20, '[{"days":0,"qty":20}]'], ['Auf Lager (Filiale) 12 Stück im Zulauf', true, null, '[{"days":0}]'],
    ['VPE: 12 5 pcs on backorder', null, null, '[]'], ['Zulauf: 12 Stück 5 Stück nachbestellt', null, null, '[]'], ['Vorbestellung: 5 Stück 2 Stück unterwegs', null, null, '[]'],
    ['12 Stück vorbestellbar 1 Stück lieferbar ab Frühjahr', null, null, '[]'], ['3 pieces on backorder 10 pcs available from spring', null, null, '[]'],
    ['0 Stück auf Lager - 20 Stück waren verfügbar – Zulauf 12 Stück', false, null, '[]'], ['Lager des Herstellers: 12 pieces weitere 10 pieces im Zulauf', null, null, '[]'],
    ['3 pieces auf Bestellung weitere 5 Stück im Zulauf', null, null, '[]'], ['Bestellt: 20 Stück 5 Stück erwartet: 10 Stück', null, null, '[]'],
]);
check('Menge an einem Wort für Ware, die nicht da ist, auch hinter einem anderen Wort („Zusätzlich 12 Stück im Zulauf“, „Kolejne 20 szt. w drodze“) – nicht hinter Lager-, Filial-, Bestands- oder Zeitwort, Schwelle oder Verneinung und nicht, wenn hinter dem Wort eine eigene Menge steht („Hamburg 5 Stück Zulauf 10 Stück“)', !$wrong, $wrong);
$wrong = $readings([
    ['Zulauf: 3-5 Stück', null, null, '[]'], ['Nachschub: 12 bis 15 Stück', null, null, '[]'], ['3-5 Stück im Zulauf', null, null, '[]'], ['ca. 3–5 Stück unterwegs', null, null, '[]'],
    ['10 bis 20 Stück bestellt', null, null, '[]'], ['On order: 10-20 pcs', null, null, '[]'], ['10 to 20 pcs on order', null, null, '[]'], ['W drodze: 5-10 szt.', null, null, '[]'],
    ['5 do 10 szt. w drodze', null, null, '[]'], ['Im Zulauf (3-5 Stück)', null, null, '[]'], ['3-5 Stück auf Bestellung', null, null, '[]'],
    ['Auf Bestellung (3-5 Stück)', null, null, '[]'], ['Lieferbar ab Werk: 3-5 Stück', null, null, '[]'], ['Auf Lager, Zulauf: 3-5 Stück', true, null, '[{"days":0}]'],
    ['Auf Lager: 2 Stück, Zulauf: 3-5 Stück', true, 2, '[{"days":0,"qty":2}]'], ['10-20 Stück auf Lager, 5-10 Stück im Zulauf', true, 10, '[{"days":0,"qty":10}]'],
    ['3-5 Stück', true, 3, '[{"days":0,"qty":3}]'], ['1-3 Stk.', true, 1, '[{"days":0,"qty":1}]'], ['5 bis 10 Stück', true, 5, '[{"days":0,"qty":5}]'],
    ['3-5 Stück auf Lager', true, 3, '[{"days":0,"qty":3}]'], ['Auf Lager: 3-5 Stück', true, 3, '[{"days":0,"qty":3}]'], ['Bestand 3-5 Stück', true, 3, '[{"days":0,"qty":3}]'],
    ['3-5 Stück verfügbar', true, 3, '[{"days":0,"qty":3}]'], ['3–5 Stück sofort lieferbar', true, 3, '[{"days":0,"qty":3}]'],
    ['Sofort lieferbar: 3-5 Stück', true, 3, '[{"days":0,"qty":3}]'], ['3-5 auf Lager', true, 3, '[{"days":0,"qty":3}]'], ['5 bis 10 Stück auf Lager', true, 5, '[{"days":0,"qty":5}]'],
    ['10 to 20 pcs in stock', true, 10, '[{"days":0,"qty":10}]'], ['5 do 10 szt. dostępne', true, 5, '[{"days":0,"qty":5}]'], ['Noch 1-2 Stück verfügbar', true, 1, '[{"days":0,"qty":1}]'],
    ['Sofort 3-5 Stück, in 2 Tagen 10-20 Stück', true, 3, '[{"days":0,"qty":3},{"days":2,"qty":10}]'],
    ['3-5 Stück sofort, 10 Stück in 3 Tagen', true, 3, '[{"days":0,"qty":3},{"days":3,"qty":10}]'],
    ['Verfügbare Ware in Ihrer Filiale 3-5 Stück für Morgen >10 Stück', true, 3, '[{"days":0,"qty":3},{"days":1,"qty":10,"more":true}]'], ['3-5', null, null, '[]'],
    ['Lieferzeit 3-5 Tage', null, null, '[{"days":5,"firm":true}]'], ['Zulauf: 3-5 Tage', null, null, '[{"days":5}]'], ['Zulauf: 12.-15.01.JJJJ', null, null, '[{"date":"JJJJ-01-15"}]'],
    ['Lieferbar ab Werk: 3 bis 5 Tage', null, null, '[{"days":5,"firm":true}]'], ['Lieferzeit 3-5 Tage, 2-4 Stück auf Lager', true, 2, '[{"days":5,"qty":2,"firm":true}]'],
    ['Art.-Nr. 0815-4 Stück auf Lager', true, null, '[{"days":0}]'], ['12-01 5 Stück auf Lager', true, 5, '[{"days":0,"qty":5}]'], ['5 – 10 Stück', true, 10, '[{"days":0,"qty":10}]'],
    ['3 - 5 Stück im Zulauf', null, null, '[]'], ['2 bis 3 Tage, 5 Stück auf Lager', true, 5, '[{"days":3},{"days":0,"qty":5}]'], ['Lagerbestand: 10-20', true, 10, '[{"days":0,"qty":10}]'],
    ['Bestand: 3-5', true, 3, '[{"days":0,"qty":3}]'], ['Verfügbar (Mindestbestellmenge: 40–47 pieces)', true, null, '[{"days":0}]'],
    ['Auf Lager, VPE 10 bis 12 Stück', true, null, '[{"days":0}]'], ['Keine 10 bis 20 Stück auf Lager', false, null, '[]'], ['Keine 10 Stück auf Lager', false, null, '[]'],
    ['Derzeit nicht 3 bis 5 Stück lieferbar', false, null, '[]'], ['Leider keine 2 to 4 pcs in stock', false, null, '[]'], ['Kein Lieferant: 20 bis 27 Stück verfügbar', false, null, '[]'],
    ['Kein Lieferant: 20 Stück verfügbar', false, null, '[]'],
]);
check('Spannen: am Bestand zählt die untere Grenze („3-5 Stück auf Lager“ sind 3), an Zulauf und Bestellung wird die ganze Spanne überlesen; Zeit, Datum, Artikelnummer und nackte Spanne sind keine Menge; die obere Grenze zählt nicht als Wort vor einer Verneinung („Keine 10 bis 20 Stück auf Lager“)', !$wrong, $wrong);
$wrong = $readings([
    ['Verfügbar (auf Bestellung)', null, null, '[]'], ['Lieferbar [auf Anfrage]', null, null, '[]'], ['Lieferbar(auf Bestellung)', null, null, '[]'],
    ['Available (to order)', null, null, '[]'], ['Available (on request)', null, null, '[]'], ['Dostępny (na zamówienie)', null, null, '[]'],
    ['Lieferbar (nach Rücksprache)', null, null, '[]'], ['Verfügbar (Bestellware)', null, null, '[]'], ['Verfügbar: Bestellware', null, null, '[]'],
    ['Lieferbar – auf Bestellung', null, null, '[]'], ['Lieferbar — auf Bestellung', null, null, '[]'], ['Lieferbar, auf Bestellung', null, null, '[]'],
    ['Lieferbar / auf Bestellung', null, null, '[]'], ['Lieferbar, auf Anfrage.', null, null, '[]'], ['Lieferbar (auf Bestellung beim Hersteller)', null, null, '[]'],
    ['12 Stück lieferbar (auf Bestellung)', null, null, '[]'], ['10 verfügbar (auf Bestellung)', null, null, '[]'], ['Verfügbar (auf Bestellung) 1 pieces auf Bestellung', null, null, '[]'],
    ['Verfügbarkeit: lieferbar (auf Anfrage)', null, null, '[]'], ['Kein Lagerartikel, lieferbar (auf Bestellung)', null, null, '[]'],
    ['Lieferbar (auf Bestellung) in 2 Tagen', null, null, '[{"days":2,"firm":true}]'], ['Lieferbar (auf Bestellung, 3 Tage)', null, null, '[{"days":3,"firm":true}]'],
    ['Lieferbar, auf Bestellung, 3 Tage', null, null, '[{"days":3,"firm":true}]'], ['Lieferbar (Preis auf Anfrage)', true, null, '[{"days":0}]'],
    ['Lieferbar, Preis auf Anfrage', true, null, '[{"days":0}]'], ['Lieferbar, auf Anfrage auch größere Mengen', true, null, '[{"days":0}]'],
    ['Lieferbar, weitere auf Bestellung', true, null, '[{"days":0}]'], ['Auf Lager (auf Bestellung weitere)', true, null, '[{"days":0}]'],
    ['In stock (more on request)', true, null, '[{"days":0}]'], ['Verfügbar (auf Lager)', true, null, '[{"days":0}]'],
    ['Verfügbar (auf Bestellung), 5 Stück auf Lager', true, 5, '[{"days":0,"qty":5}]'], ['Lieferbar (auf Anfrage) – 5 Stück auf Lager', true, 5, '[{"days":0,"qty":5}]'],
    ['Lieferbar. Auf Bestellung.', true, null, '[{"days":0}]'], ['Lieferbar; auf Bestellung', true, null, '[{"days":0}]'],
    ['Lieferbar in 2 Tagen (auf Bestellung)', true, null, '[{"days":2,"firm":true}]'], ['Nicht lieferbar (auf Anfrage)', false, null, '[]'],
    ['Derzeit nicht verfügbar (auf Anfrage)', false, null, '[]'], ['Nicht mehr lieferbar – auf Anfrage', false, null, '[]'], ['Nicht lieferbar auf Anfrage', false, null, '[]'],
    ['Not available to order', false, null, '[]'], ['No longer available (on request)', false, null, '[]'], ['Isn\'t available (to order)', false, null, '[]'],
    ['Unavailable (on request)', false, null, '[]'], ['Niedostępny (na zamówienie)', false, null, '[]'], ['Nie dostępny (na zamówienie)', false, null, '[]'],
    ['0 verfügbar (auf Bestellung)', false, null, '[]'], ['0 Stück lieferbar (auf Anfrage)', false, null, '[]'], ['0 lieferbar auf Anfrage', false, null, '[]'],
    ['Lieferbar: 0 (auf Anfrage)', false, null, '[]'], ['10 Stück waren verfügbar (auf Bestellung)', null, null, '[]'], ['Zuletzt verfügbar (auf Anfrage)', null, null, '[]'],
    ['nicht nur auf Anfrage lieferbar', null, null, '[]'],
]);
check('„Verfügbar (auf Bestellung)“, „Lieferbar – auf Anfrage“, „Verfügbar: Bestellware“ sagen nichts über den Bestand; ein Lager-Wort, ein anderes Wort dazwischen oder ein eigener Satz lassen „lieferbar“ stehen; das verneinte, vergangene oder mit 0 gezählte Lieferwort bleibt, was es ist', !$wrong, $wrong);
$wrong = $readings([
    ['Stand: Verfügbare Ware in Ihrer Filiale 0 Stück für Morgen >10 Stück in 6 Tagen 2 Stück Vorbestellung möglich', true, 10, '[{"days":1,"qty":10,"more":true},{"days":6,"qty":2}]'],
    ['Stand: Verfügbare Ware in Ihrer Filiale 0 Stück für Morgen >10 Stück in 6 Tagen 2 Stück im Zulauf (5 pcs ab Werk)', true, 10, '[{"days":1,"qty":10,"more":true},{"days":6,"qty":2}]'],
    ['Stand: Verfügbare Ware in Ihrer Filiale 0 Stück für Morgen >10 Stück in 6 Tagen 2 Stück Herstellerlager: 2 szt.', true, 10, '[{"days":1,"qty":10,"more":true},{"days":6,"qty":2}]'],
    ['Verfügbare Ware in Ihrer Filiale 1 Stück für Morgen 3 Stück in 6 Tagen 2 Stück Vorbestellung möglich', true, 1, '[{"days":0,"qty":1},{"days":1,"qty":3},{"days":6,"qty":2}]'],
    ['1 pieces beim Hersteller lieferbar in 5 Tagen: 3 pcs sofort lieferbar', true, 3, '[{"days":5,"qty":1,"firm":true},{"days":0,"qty":3}]'],
    ['In stock: 1 Stk.; 40 Stk. expected: 0 Stück auf Lager', true, 1, '[{"days":0,"qty":1}]'], ['Herstellerlager: 12 Stück, auf Lager: 5 Stück', true, 5, '[{"days":0,"qty":5}]'],
    ['Herstellerlager: 12 Stück in 5 Tagen', null, null, '[{"days":5,"qty":12}]'], ['Sofort 5 Stück, 12 Stück im Zulauf in 3 Tagen', true, 5, '[{"days":0,"qty":5},{"days":3,"qty":12}]'],
    ['lieferbar in 5 Tagen 12 Stk. beim Hersteller', true, null, '[{"days":5,"qty":12,"firm":true}]'],
    ['in 6 Tagen 2 Stück im Zulauf, morgen 5 Stück', true, 5, '[{"days":6,"qty":2},{"days":1,"qty":5}]'],
]);
check('eine überlesene Menge, die an einer Frist landet, bleibt bei der Zuordnung der übrigen stehen („… für Morgen >10 Stück in 6 Tagen 2 Stück Vorbestellung möglich“ behält die >10 Stück für morgen); an „sofort“ zählt sie nie', !$wrong, $wrong);
$wrong = $readings([
    ['Lieferumfang: 2 Stück', null, null, '[]'], ['Lieferumfang 2 Stück', null, null, '[]'], ['Im Lieferumfang 2 Stück enthalten', null, null, '[]'],
    ['Lieferumfang (2 Stück)', null, null, '[]'], ['Lieferumfang: 2 Stück, in 3 Tagen', null, null, '[{"days":3}]'], ['Lieferumfang: 2 Stück. Auf Lager', true, null, '[{"days":0}]'],
    ['Lieferumfang: 2 Stück, auf Lager: 5 Stück', true, 5, '[{"days":0,"qty":5}]'], ['Auf Lager: 5, Lieferumfang: 2 Stück', true, 5, '[{"days":0,"qty":5}]'],
    ['Scope of delivery: 2 pcs', null, null, '[]'], ['Contents: 2 pcs, in stock', true, null, '[{"days":0}]'], ['Package contents 4 pcs', null, null, '[]'],
    ['Zawartość: 2 szt.', null, null, '[]'], ['W zestawie: 2 szt., dostępny', true, null, '[{"days":0}]'], ['Inhalt (2 Stück), auf Lager', true, null, '[{"days":0}]'],
    ['VPE (12 Stück)', null, null, '[]'], ['Auf Lager, VPE [12]', true, null, '[{"days":0}]'],
]);
check('„Lieferumfang: 2 Stück“, „Contents: 2 pcs“, „VPE (12 Stück)“: die Zahl am Etikett ist kein Bestand – auch in Klammern', !$wrong, $wrong);
$wrong = $readings([
    ['<5', true, 1, '[{"days":0,"qty":1}]'], ['< 5 Stück', true, 1, '[{"days":0,"qty":1}]'], ['< 5 Stück auf Lager', true, 1, '[{"days":0,"qty":1}]'],
    ['Auf Lager: < 5', true, 1, '[{"days":0,"qty":1}]'], ['Auf Lager (<5)', true, 1, '[{"days":0,"qty":1}]'], ['Auf Lager (< 5 Stück)', true, 1, '[{"days":0,"qty":1}]'],
    ['Bestand: <5', true, 1, '[{"days":0,"qty":1}]'], ['Lagerbestand: ≤ 3', true, 1, '[{"days":0,"qty":1}]'], ['Stock: < 10 pcs', true, 1, '[{"days":0,"qty":1}]'],
    ['Verfügbar: <5', true, 1, '[{"days":0,"qty":1}]'], ['≤ 5 Stück', true, 1, '[{"days":0,"qty":1}]'], ['<= 5 Stück', true, 1, '[{"days":0,"qty":1}]'],
    ['=< 5 Stück', true, 1, '[{"days":0,"qty":1}]'], ['weniger als 5 Stück auf Lager', true, 1, '[{"days":0,"qty":1}]'],
    ['Nur noch weniger als 5 Stück verfügbar', true, 1, '[{"days":0,"qty":1}]'], ['unter 10 lagernd', true, 1, '[{"days":0,"qty":1}]'],
    ['unter 5 Stück auf Lager', true, 1, '[{"days":0,"qty":1}]'], ['less than 5 in stock', true, 1, '[{"days":0,"qty":1}]'], ['fewer than 5 pcs available', true, 1, '[{"days":0,"qty":1}]'],
    ['under 5 pcs in stock', true, 1, '[{"days":0,"qty":1}]'], ['below 5 pcs in stock', true, 1, '[{"days":0,"qty":1}]'], ['mniej niż 5 szt.', true, 1, '[{"days":0,"qty":1}]'],
    ['poniżej 5 szt. na stanie', true, 1, '[{"days":0,"qty":1}]'], ['weniger als 2 Stück', true, 1, '[{"days":0,"qty":1}]'], ['0-5 Stück auf Lager', true, null, '[{"days":0,"qty":1}]'],
    ['0–5 Stück auf Lager', true, 1, '[{"days":0,"qty":1}]'], ['0 - 5 Stück auf Lager', true, 1, '[{"days":0,"qty":1}]'], ['0 bis 5 Stück auf Lager', true, 1, '[{"days":0,"qty":1}]'],
    ['0 to 5 pcs in stock', true, 1, '[{"days":0,"qty":1}]'], ['0 do 5 szt. dostępne', true, 1, '[{"days":0,"qty":1}]'],
    ['Sofort < 5 Stück, in 3 Tagen > 10 Stück', true, 1, '[{"days":0,"qty":1},{"days":3,"qty":10,"more":true}]'],
    ['morgen weniger als 5 Stück, in 3 Tagen 20 Stück', true, 1, '[{"days":1,"qty":1},{"days":3,"qty":20}]'],
    ['Verfügbare Ware in Ihrer Filiale <5 Stück für Morgen >10 Stück', true, 1, '[{"days":0,"qty":1},{"days":1,"qty":10,"more":true}]'],
    ['sofort 0 Stück, morgen < 5 Stück', true, 1, '[{"days":1,"qty":1}]'], ['< 5 Stück sofort, 20 Stück in 2 Tagen', true, 1, '[{"days":0,"qty":1},{"days":2,"qty":20}]'],
    ['Sofort <5 / 3 Tage 20', true, 1, '[{"days":0,"qty":1},{"days":3,"qty":20}]'], ['weniger als 10 Stück auf Lager, Nachschub in 5 Tagen', true, 1, '[{"days":0,"qty":1},{"days":5}]'],
    ['< 10+ Stück in 3 Tagen', null, null, '[{"days":3,"qty":1}]'], ['nicht weniger als 5 Stück auf Lager', true, 5, '[{"days":0,"qty":5}]'],
    ['Lieferzeit unter 5 Tagen', null, null, '[{"days":5,"firm":true}]'], ['Lieferzeit: < 3 Tage', null, null, '[{"days":3,"firm":true}]'],
    ['darunter 5 Stück sofort', true, 5, '[{"days":0,"qty":5}]'], ['1-5 Stück auf Lager', true, 1, '[{"days":0,"qty":1}]'], ['10-5 Stück auf Lager', true, 10, '[{"days":0,"qty":10}]'],
    ['Auf Lager: 0 – 5 Stück', false, null, '[]'], ['10 - 12 Stück auf Lager', true, 12, '[{"days":0,"qty":12}]'], ['Preis < 5 Euro, 3 Stück auf Lager', true, 3, '[{"days":0,"qty":3}]'],
    ['5 Stück auf Lager, Preis unter 10 Euro', true, 5, '[{"days":0,"qty":5}]'], ['Unter 5 Stück im Zulauf', null, null, '[]'], ['5 Stück auf Lager', true, 5, '[{"days":0,"qty":5}]'],
    ['~5 Stück', true, 5, '[{"days":0,"qty":5}]'], ['nicht weniger als 5 auf Lager', true, 5, '[{"days":0,"qty":5}]'], ['not less than 5 in stock', true, 5, '[{"days":0,"qty":5}]'],
    ['no fewer than 5 pcs available', true, 5, '[{"days":0,"qty":5}]'], ['no less than 5 in stock', true, 5, '[{"days":0,"qty":5}]'],
    ['Nie mniej niż 5 szt.', true, 5, '[{"days":0,"qty":5}]'], ['Not fewer than 5 in stock', true, 5, '[{"days":0,"qty":5}]'],
    ['Auf Lager: < 5 Stück am 15.01.', true, 1, '[{"days":0,"qty":1},{"date":"JJJJ-01-15"}]'], ['ääääääääääääääääääää weniger als 5 Stück auf Lager', true, 1, '[{"days":0,"qty":1}]'],
]);
check('Obergrenze: „< 5 Stück“, „weniger als 5 Stück“, „0-5 Stück“ sind höchstens fünf – sicher ist ein Stück, auch an einer Staffel; „nicht weniger als 5“ sind mindestens fünf; „Lieferzeit unter 5 Tagen“, „1-5 Stück“ und „Preis < 5 Euro“ sind keine Obergrenze des Bestands', !$wrong, $wrong);
$wrong = $readings([
    ['Lagerbestand: 2 (Preis >100 EUR)', true, 2, '[{"days":0,"qty":2}]'], ['2 Stück verfügbar, 2+1 Aktion', true, 2, '[{"days":0,"qty":2}]'],
    ['3 Stück auf Lager (2 + 1 gratis)', true, 3, '[{"days":0,"qty":3}]'], ['Auf Lager: 2 Stück (Mindestbestellwert > 50 €)', true, 2, '[{"days":0,"qty":2}]'],
    ['Auf Lager: 2 Stück + Versand', true, 2, '[{"days":0,"qty":2}]'], ['2 Stück lagernd -> Details', true, 2, '[{"days":0,"qty":2}]'],
    ['Hauptlager: 2 Stück, Filiale: > 10 Stück', true, 2, '[{"days":0,"qty":2}]'], ['Hauptlager: 2 Stück, Filiale: 20 Stück', true, 2, '[{"days":0,"qty":2}]'],
    ['>5', true, 5, '[{"days":0,"qty":5,"more":true}]'], ['> 5 Stück verfügbar', true, 5, '[{"days":0,"qty":5,"more":true}]'], ['Verfügbar: >5', true, 5, '[{"days":0,"qty":5,"more":true}]'],
    ['Verfügbar: 5+', true, 5, '[{"days":0,"qty":5,"more":true}]'], ['5+ verfügbar', true, 5, '[{"days":0,"qty":5,"more":true}]'], ['5+', true, 5, '[{"days":0,"qty":5,"more":true}]'],
    ['10 +', true, 10, '[{"days":0,"qty":10,"more":true}]'], ['≥ 10', true, 10, '[{"days":0,"qty":10,"more":true}]'], ['10+ Stk.', true, 10, '[{"days":0,"qty":10,"more":true}]'],
    ['> 10 Stk', true, 10, '[{"days":0,"qty":10,"more":true}]'], ['Lieferbar: 1+ Stück', true, 1, '[{"days":0,"qty":1,"more":true}]'],
    ['Bestand: >10', true, 10, '[{"days":0,"qty":10,"more":true}]'], ['Lagerbestand: > 10', true, 10, '[{"days":0,"qty":10,"more":true}]'],
    ['Stock: >5', true, 5, '[{"days":0,"qty":5,"more":true}]'], ['Bestand: ≥ 5', true, 5, '[{"days":0,"qty":5,"more":true}]'], ['Bestand: ~5', true, 5, '[{"days":0,"qty":5}]'],
    ['Bestand: 5', true, 5, '[{"days":0,"qty":5}]'], ['Hauptlager: > 10 Stück, Filiale: 2 Stück', true, 10, '[{"days":0,"qty":10,"more":true}]'],
    ['Auf Lager: >10', true, 10, '[{"days":0,"qty":10,"more":true}]'], ['Auf Lager: 10+', true, 10, '[{"days":0,"qty":10,"more":true}]'],
    ['Auf Lager (10+)', true, 10, '[{"days":0,"qty":10,"more":true}]'], ['> 5 Stück auf Lager', true, 5, '[{"days":0,"qty":5,"more":true}]'],
    ['5+ Stück auf Lager', true, 5, '[{"days":0,"qty":5,"more":true}]'], ['~10', true, 10, '[{"days":0,"qty":10}]'], ['mehr als 5 Stück verfügbar', true, 5, '[{"days":0,"qty":5}]'],
    ['10 + Stk.', true, 10, '[{"days":0,"qty":10}]'],
]);
check('„mehr“ gilt nur unmittelbar an der Bestandszahl („Bestand: >10“, „5+“): ein „>“ oder „+“ an anderer Stelle macht aus zwei Stück nicht „mehr als zwei“ („Lagerbestand: 2 (Preis >100 EUR)“, „2 Stück verfügbar, 2+1 Aktion“)', !$wrong, $wrong);
$wrong = $readings([
    ['2 Stück auf Lager. Sofort lieferbar.', true, 2, '[{"days":0,"qty":2}]'], ['2 Stück auf Lager - sofort lieferbar ab Lager Hamburg', true, 2, '[{"days":0,"qty":2}]'],
    ['2 Stück auf Lager. Sofort lieferbar (VPE 1 Stück)', true, 2, '[{"days":0,"qty":2}]'], ['2 Stück auf Lager. Sofort lieferbar mit Expressversand', true, 2, '[{"days":0,"qty":2}]'],
    ['2 Stück sofort verfügbar, sofort lieferbar per Tagestour', true, 2, '[{"days":0,"qty":2}]'], ['2 in stock - available now for pickup', true, 2, '[{"days":0,"qty":2}]'],
    ['In stock: 2 pcs. Ships today.', true, 2, '[{"days":0,"qty":2}]'], ['Na stanie: 2 szt. Dostępny od ręki, wysyłka dzisiaj', true, 2, '[{"days":0,"qty":2}]'],
    ['Auf Lager: 2 Stück. Der Artikel ist sofort lieferbar.', true, 2, '[{"days":0,"qty":2}]'], ['Bestand: 2 Stück, Lieferstatus: sofort lieferbar', true, 2, '[{"days":0,"qty":2}]'],
    ['Sofort lieferbar mit Expressversand. 2 Stück auf Lager', true, 2, '[{"days":0,"qty":2}]'], ['Sofort lieferbar. Filiale Berlin: 2 Stück auf Lager', true, 2, '[{"days":0,"qty":2}]'],
    ['Filiale Hamburg: 2 Stück sofort / sofort lieferbar per Tagestour', true, 2, '[{"days":0,"qty":2}]'], ['5 Stück auf Lager, ab Lager sofort lieferbar', true, 5, '[{"days":0,"qty":5}]'],
    ['Auf Lager: 5, bei Bestellung bis 14 Uhr Versand heute', true, 5, '[{"days":0,"qty":5}]'], ['5 Stück auf Lager – wieder verfügbar', true, 5, '[{"days":0,"qty":5}]'],
    ['In stock: 2 Stk; Auf Lager (Herstellerlager: 5 Stück)', true, 2, '[{"days":0,"qty":2}]'],
    ['Auf Lager: 2 Stück, Versand ab Zentrallager, sofort lieferbar', true, 2, '[{"days":0,"qty":2}]'],
    ['Filiale: 2 Stück sofort, Zentrallager: sofort lieferbar', true, 2, '[{"days":0,"qty":2},{"days":0}]'],
    ['Filiale: 2 Stück sofort, Zentrallager sofort', true, 2, '[{"days":0,"qty":2},{"days":0}]'],
    ['Zentrallager: sofort lieferbar, Filiale Hamburg: 2 Stück sofort', true, 2, '[{"days":0},{"days":0,"qty":2}]'],
    ['Lager 1: 2 Stück sofort / Lager 2: sofort', true, 2, '[{"days":0,"qty":2},{"days":0}]'],
    ['Filiale: 2 Stück sofort, Außenlager sofort lieferbar', true, 2, '[{"days":0,"qty":2},{"days":0}]'],
    ['2 Stück auf Lager, weitere sofort lieferbar', true, 2, '[{"days":0,"qty":2},{"days":0}]'], ['2 Stück auf Lager, mehr sofort bestellbar', true, 2, '[{"days":0,"qty":2},{"days":0}]'],
    ['Auf Lager: 5 / Zentrallager: sofort', true, 5, '[{"days":0,"qty":5},{"days":0}]'],
    ['Branch: 2 pcs in stock, central warehouse: available now', true, 2, '[{"days":0,"qty":2},{"days":0}]'], ['2 in stock, more available now', true, 2, '[{"days":0,"qty":2},{"days":0}]'],
    ['Oddział: 2 szt. od ręki, magazyn centralny: dostępny od ręki', true, 2, '[{"days":0,"qty":2},{"days":0}]'],
    ['Verkaufshaus: 2 Stk. sofort | Zentrallager: sofort', true, 2, '[{"days":0,"qty":2},{"days":0}]'],
    ['Auf Lager: 2 Stück, Filiale sofort lieferbar', true, 2, '[{"days":0,"qty":2},{"days":0}]'],
    ['Auf Lager: 2 Stück, Niederlassung Berlin sofort lieferbar', true, 2, '[{"days":0,"qty":2},{"days":0}]'],
    ['Auf Lager: 2 Stück, Zweigstelle sofort lieferbar', true, 2, '[{"days":0,"qty":2},{"days":0}]'],
    ['Auf Lager: 2 Stück, anderer Standort sofort lieferbar', true, 2, '[{"days":0,"qty":2},{"days":0}]'],
    ['Auf Lager: 2 Stück, Verkaufshaus sofort lieferbar', true, 2, '[{"days":0,"qty":2},{"days":0}]'],
    ['Auf Lager: 2 Stück, Zentrale sofort lieferbar', true, 2, '[{"days":0,"qty":2},{"days":0}]'], ['Auf Lager: 2 Stück, Depot sofort lieferbar', true, 2, '[{"days":0,"qty":2},{"days":0}]'],
    ['Auf Lager: 2 Stück, Logistikzentrum sofort lieferbar', true, 2, '[{"days":0,"qty":2},{"days":0}]'],
    ['In stock: 2 pcs, Warehouse 2: available immediately', true, 2, '[{"days":0,"qty":2},{"days":0}]'],
    ['In stock: 2 pcs, Warehouse Leeds: available immediately', true, 2, '[{"days":0,"qty":2},{"days":0}]'],
    ['In stock: 2 pcs, other branches available immediately', true, 2, '[{"days":0,"qty":2},{"days":0}]'],
    ['In stock: 2 pcs, outlet available immediately', true, 2, '[{"days":0,"qty":2},{"days":0}]'],
    ['Na stanie: 2 szt., oddział Kraków dostępne od ręki', true, 2, '[{"days":0,"qty":2},{"days":0}]'],
    ['Na stanie: 2 szt., hurtownia dostępne od ręki', true, 2, '[{"days":0,"qty":2},{"days":0}]'],
    ['Na stanie: 2 szt., centrala dostępne od ręki', true, 2, '[{"days":0,"qty":2},{"days":0}]'],
    ['Auf Lager: 2 Stück, zusätzlich sofort lieferbar', true, 2, '[{"days":0,"qty":2},{"days":0}]'],
    ['Auf Lager: 2 Stück, außerdem sofort lieferbar', true, 2, '[{"days":0,"qty":2},{"days":0}]'],
    ['Auf Lager: 2 Stück, darüber hinaus sofort lieferbar', true, 2, '[{"days":0,"qty":2},{"days":0}]'],
    ['In stock: 2 pcs, further available immediately', true, 2, '[{"days":0,"qty":2},{"days":0}]'],
    ['In stock: 2 pcs, additional available immediately', true, 2, '[{"days":0,"qty":2},{"days":0}]'],
    ['In stock: 2 pcs, remaining available immediately', true, 2, '[{"days":0,"qty":2},{"days":0}]'],
    ['In stock: 2 pcs, remainder available immediately', true, 2, '[{"days":0,"qty":2},{"days":0}]'],
    ['In stock: 2 pcs, the rest available immediately', true, 2, '[{"days":0,"qty":2},{"days":0}]'],
    ['Na stanie: 2 szt., kolejne dostępne od ręki', true, 2, '[{"days":0,"qty":2},{"days":0}]'], ['Na stanie: 2 szt., więcej dostępne od ręki', true, 2, '[{"days":0,"qty":2},{"days":0}]'],
    ['Na stanie: 2 szt., pozostałe dostępne od ręki', true, 2, '[{"days":0,"qty":2},{"days":0}]'], ['Na stanie: 2 szt., reszta dostępne od ręki', true, 2, '[{"days":0,"qty":2},{"days":0}]'],
    ['Auf Lager: 2 Stück, Lager Berlin: sofort lieferbar', true, 2, '[{"days":0,"qty":2},{"days":0}]'],
    ['Auf Lager: 2 Stück, Lager 2: sofort lieferbar', true, 2, '[{"days":0,"qty":2},{"days":0}]'],
    ['Na stanie: 2 szt., dodatkowo dostępne od ręki', true, 2, '[{"days":0,"qty":2},{"days":0}]'], ['Auf Lager: 2 Stück, Bukarest sofort lieferbar', true, 2, '[{"days":0,"qty":2}]'],
    ['Auf Lager: 2 Stück, ab Werkslager sofort lieferbar', true, 2, '[{"days":0,"qty":2}]'], ['Auf Lager: 2 Stück, Gesamtlagerbestand sofort lieferbar', true, 2, '[{"days":0,"qty":2}]'],
    ['Auf Lager: 2 Stück, Lager Berlin sofort lieferbar', true, 2, '[{"days":0,"qty":2}]'], ['Auf Lager: 2 Stück. Lager des Herstellers: sofort lieferbar', true, 2, '[{"days":0,"qty":2}]'],
    ['Auf Lager: 2 Stück, in der Filiale sofort lieferbar', true, 2, '[{"days":0,"qty":2}]'], ['Auf Lager: 2 Stück, nach Einlagerung sofort lieferbar', true, 2, '[{"days":0,"qty":2}]'],
    ['Auf Lager, sofort lieferbar', true, null, '[{"days":0},{"days":0}]'], ['Sofort lieferbar, 5 Stück in 3 Tagen', true, 5, '[{"days":0},{"days":3,"qty":5,"firm":true}]'],
    ['> 10 Stück auf Lager, sofort lieferbar', true, 10, '[{"days":0,"qty":10,"more":true}]'],
]);
check('eine zweite Sofort-Angabe ohne Menge meint dieselbe Ware („2 Stück auf Lager. Sofort lieferbar mit Expressversand“ sind zwei Stück) – außer vor ihr steht ein eigenes Lager oder weitere Ware („Zentrallager: sofort lieferbar“, „weitere sofort lieferbar“); was hinter ihr steht, zählt nicht', !$wrong, $wrong);
$wrong = $readings([
    ['2 Stück auf Lager, Lieferzeit 1-2 Tage', true, 2, '[{"days":2,"qty":2,"firm":true}]'],
    ['Nur noch 2 Stück auf Lager - Lieferzeit 1-2 Tage', true, 2, '[{"days":2,"qty":2,"firm":true}]'],
    ['2 Stück auf Lager. Lieferzeit: 1-2 Werktage', true, 2, '[{"days":2,"workdays":true,"qty":2,"firm":true}]'],
    ['Auf Lager: 2 Stück - Lieferung in 1-2 Werktagen', true, 2, '[{"days":2,"workdays":true,"qty":2,"firm":true}]'],
    ['2 Stück sofort lieferbar, Lieferzeit 1-3 Tage', true, 2, '[{"days":3,"qty":2,"firm":true}]'],
    ['2 Stück auf Lager, heute bestellt – morgen geliefert', true, 2, '[{"days":1,"qty":2,"firm":true}]'],
    ['2 Stück auf Lager, Zustellung morgen', true, 2, '[{"days":1,"qty":2,"firm":true}]'], ['In stock: 2 pcs. Delivery in 2-3 days.', true, 2, '[{"days":3,"qty":2,"firm":true}]'],
    ['In stock: 2 – ships within 24 hours', true, 2, '[{"days":1,"qty":2}]'], ['Na stanie: 2 szt. Dostawa w 24h', true, 2, '[{"days":1,"qty":2,"firm":true}]'],
    ['Na stanie 2 szt., wysyłka jutro', true, 2, '[{"days":1,"qty":2}]'], ['2 Stück auf Lager, lieferbar in 3 Tagen', true, 2, '[{"days":3,"qty":2,"firm":true}]'],
    ['2 Stück auf Lager. Sofort versandfertig, Lieferzeit 1-2 Tage', true, 2, '[{"days":2,"qty":2,"firm":true}]'],
    ['Auf Lager: 2 Stück, Versand in 24h, Lieferzeit 2-3 Tage', true, 2, '[{"days":3,"qty":2,"firm":true}]'],
    ['2 Stück auf Lager, Lieferung bis 15.01.', true, 2, '[{"date":"JJJJ-01-15","qty":2,"firm":true}]'],
    ['Auf Lager (2 Stück) - Lieferung voraussichtlich Di., 19.01.', true, 2, '[{"date":"JJJJ-01-19","qty":2,"firm":true}]'],
    ['2 Stück auf Lager. Erwartete Lieferung: 2-3 Tage', true, 2, '[{"days":3,"qty":2,"firm":true}]'],
    ['In stock: 2 pcs. Expected delivery: 2-3 days', true, 2, '[{"days":3,"qty":2,"firm":true}]'],
    ['2 Stück auf Lager. Bestellung bis 12 Uhr: Lieferung morgen', true, 2, '[{"days":1,"qty":2,"firm":true}]'],
    ['> 10 Stück auf Lager, Lieferzeit 1-2 Tage', true, 10, '[{"days":2,"qty":10,"more":true,"firm":true}]'],
    ['Na stanie: 2 szt. Oczekiwana dostawa: 3 dni', true, 2, '[{"days":3,"qty":2,"firm":true}]'], ['2 Stück auf Lager, weitere in 3 Tagen', true, 2, '[{"days":0,"qty":2},{"days":3}]'],
    ['2 Stück sofort, Rest in 3 Tagen', true, 2, '[{"days":0,"qty":2},{"days":3}]'], ['2 Stück sofort, Nachschub in 5 Tagen', true, 2, '[{"days":0,"qty":2},{"days":5}]'],
    ['2 Stück auf Lager, Nachlieferung in 5 Tagen', true, 2, '[{"days":0,"qty":2},{"days":5,"firm":true}]'],
    ['Auf Lager: 2 Stück, Zentrallager: 1-2 Tage', true, 2, '[{"days":0,"qty":2},{"days":2}]'], ['Filiale: 2 Stück sofort, Zentrallager: morgen', true, 2, '[{"days":0,"qty":2},{"days":1}]'],
    ['2 Stück auf Lager, größere Mengen in 3 Tagen', true, 2, '[{"days":0,"qty":2},{"days":3}]'],
    ['2 Stück auf Lager, in 5 Tagen wieder lieferbar', true, 2, '[{"days":0,"qty":2},{"days":5,"firm":true}]'],
    ['2 Stück auf Lager, Nachschub: Lieferung in 5 Tagen', true, 2, '[{"days":0,"qty":2},{"days":5,"firm":true}]'],
    ['2 Stück auf Lager, Lager Berlin: Lieferung morgen', true, 2, '[{"days":0,"qty":2},{"days":1,"firm":true}]'],
    ['2 Stück sofort, sonst Lieferzeit 3 Tage', true, 2, '[{"days":0,"qty":2},{"days":3,"firm":true}]'],
    ['2 Stück sofort lieferbar, Bestellware: Lieferzeit 5 Tage', true, 2, '[{"days":0,"qty":2},{"days":5,"firm":true}]'],
    ['2 in stock, back in stock in 5 days', true, 2, '[{"days":0,"qty":2},{"days":5}]'],
    ['2 Stück auf Lager, Lieferung erwartet am 15.01.', true, 2, '[{"days":0,"qty":2},{"date":"JJJJ-01-15","firm":true}]'],
    ['Auf Lager: 5 Stück in 3 Tagen', true, 5, '[{"days":0,"qty":5},{"days":3}]'],
    ['Auf Lager: 2 Stück. Lieferzeit 1-3 Werktage innerhalb Deutschlands, Ausland 5-7 Werktage', true, 2, '[{"days":3,"workdays":true,"qty":2,"firm":true}]'],
    ['2 Stück auf Lager, Folgelieferung in 5 Tagen', true, 2, '[{"days":0,"qty":2},{"days":5,"firm":true}]'],
    ['2 Stück auf Lager, Nachbestellung: Lieferzeit 5 Tage', true, 2, '[{"days":0,"qty":2},{"days":5,"firm":true}]'],
    ['2 Stück auf Lager, ansonsten Lieferzeit 5 Tage', true, 2, '[{"days":0,"qty":2},{"days":5,"firm":true}]'],
    ['2 Stück auf Lager, andernfalls Lieferzeit 5 Tage', true, 2, '[{"days":0,"qty":2},{"days":5,"firm":true}]'],
    ['2 Stück auf Lager, größere Mengen Lieferzeit 5 Tage', true, 2, '[{"days":0,"qty":2},{"days":5,"firm":true}]'],
    ['2 pcs in stock, otherwise delivery in 5 days', true, 2, '[{"days":0,"qty":2},{"days":5,"firm":true}]'],
    ['2 pcs in stock, larger quantities delivery in 5 days', true, 2, '[{"days":0,"qty":2},{"days":5,"firm":true}]'],
    ['2 Stück auf Lager, wird in 3 Tagen verschickt', true, 2, '[{"days":3,"qty":2}]'], ['2 Stück auf Lager, Abholbereit in 3 Tagen', true, 2, '[{"days":3,"qty":2}]'],
    ['2 pcs in stock, shipping 3 days', true, 2, '[{"days":3,"qty":2}]'], ['2 Stück sofort lieferbar, Lieferzeit 3 Tage', true, 2, '[{"days":3,"qty":2,"firm":true}]'],
    ['Sofort 2 Stück, Lieferzeit 1-2 Tage', true, 2, '[{"days":2,"qty":2,"firm":true}]'],
    ['2 Stück auf Lager, Lieferzeit 3 Tage. Nachschub ist bestellt.', true, 2, '[{"days":3,"qty":2,"firm":true}]'],
    ['2 Stück auf Lager, Lieferzeit 3 Tage. Nachschub in 10 Tagen.', true, 2, '[{"days":3,"qty":2,"firm":true},{"days":10,"firm":true}]'],
    ['Filiale Hamburg 2 Stück sofort Lieferzeit 1-2 Tage', true, 2, '[{"days":2,"qty":2,"firm":true}]'],
    ['2 Stück auf Lager, Lieferung ab Lager in 3 Tagen', true, 2, '[{"days":3,"qty":2,"firm":true}]'],
    ['2 Stück auf Lager, Rest ab Lager: Lieferzeit 3 Tage', true, 2, '[{"days":0,"qty":2},{"days":0},{"days":3,"firm":true}]'],
    ['2 Stück auf Lager, was nicht da ist: Lieferung in 5 Tagen', true, 2, '[{"days":0,"qty":2},{"days":5,"firm":true}]'],
    ['2 Stück auf Lager, erwartet: Lieferung in 3 Tagen', true, 2, '[{"days":3,"qty":2,"firm":true}]'],
    ['2 Stück auf Lager. Expected: delivery in 3 days', true, 2, '[{"days":3,"qty":2,"firm":true}]'],
    ['2 Stück auf Lager, erwartet wird die Lieferung in 5 Tagen', true, 2, '[{"days":0,"qty":2},{"days":5,"firm":true}]'],
    ['2 pcs in stock, expected by courier delivery in 5 days', true, 2, '[{"days":0,"qty":2},{"days":5,"firm":true}]'],
    ['2 Stück auf Lager, Lieferzeit 4 Werktage, Speditionsversand 5 Tage', true, 2, '[{"days":4,"workdays":true,"qty":2,"firm":true}]'],
    ['2 Stück auf Lager, Lieferzeit 2 Tage, 10 Stück in 5 Tagen', true, 2, '[{"days":2,"qty":2,"firm":true},{"days":5,"qty":10,"firm":true}]'],
    ['2 Stück auf Lager, Versand in 1-2 Tagen, 10 Stück in 5 Tagen, Ausland 14 Tage', true, 2, '[{"days":2,"qty":2},{"days":5,"qty":10},{"days":14}]'],
    ['Sofort lieferbar, Lieferzeit 1-2 Tage', true, null, '[{"days":0},{"days":2,"firm":true}]'], ['Auf Lager, Lieferzeit 1-2 Tage', true, null, '[{"days":0},{"days":2,"firm":true}]'],
    ['2 Stück, Lieferzeit 1-2 Tage', true, 2, '[{"days":2,"qty":2,"firm":true}]'],
]);
check('eine Frist ohne Menge mit einem Wort für Lieferung oder Versand ist der Weg derselben Ware („Nur noch 2 Stück auf Lager - Lieferzeit 1-2 Tage“ sind zwei Stück in zwei Tagen) – außer vor ihr steht ein eigenes Lager, weitere Ware oder eine Wiederkehr („weitere in 3 Tagen“, „in 5 Tagen wieder lieferbar“)', !$wrong, $wrong);

// Angebot: ein Termin am Zulauf macht aus „nicht lieferbar“ ein Angebot zu diesem Tag – nicht, wenn der Zulauf verneint ist
$wrong = [];
foreach ([['Nicht lieferbar, Zulauf ab 05.01.', true, [['date' => "$nextYear-01-05", 'firm' => true]]], ['Nicht lieferbar, kein Zulauf ab 05.01.', false, []],
          ['Nicht lieferbar, Zulauf nicht vor 05.01.', false, []], ['Lieferung in 3 Tagen nicht am Wochenende', null, [['days' => 3, 'firm' => true]]],
          ['Nicht lieferbar, Lieferung in 3 Tagen nicht am Wochenende', false, []], ['Lieferung in 3 Tagen nicht möglich', null, []]] as [$text, $available, $tiers]) {
    $o = $offerOf($text);
    if ($o['available'] !== $available || $o['tiers'] != $tiers) $wrong[] = [$text, $o['available'], $o['tiers']];
}
check('„Nicht lieferbar, Zulauf ab 05.01.“ ist zum Termin zu haben, „kein Zulauf ab 05.01.“ und „Zulauf nicht vor 05.01.“ nicht; „in 3 Tagen nicht am Wochenende“ behält die Frist nur ohne „nicht lieferbar“', !$wrong, $wrong);

// ohne Bestandszahl im Text gibt es keine Stelle dafür
check('„Auf Lager“ ohne Zahl nennt keine Stelle für den Bestand, „Auf Lager: 5“ die der Zahl', !array_key_exists('stock_at', $avail('Auf Lager')) && ($avail('Auf Lager: 5')['stock_at'] ?? null) === 11,
    [$avail('Auf Lager'), $avail('Auf Lager: 5')]);

// Überlesen in einem Durchgang für Verfügbarkeit und Staffeln; die Vorausschau zeigt die Wörter der überlesenen Aussagen als „#“
$text = 'Auf Bestellung: 40 pcs. Lieferbar ab Werk (2 pcs)';
[$plain, $marked, $unknownSpans, $asideSpans] = partSearchOverread($text, $hints);
check('Vorausschau: die Wörter der überlesenen Aussagen stehen als „#“ da, Mengen und Satzzeichen bleiben',
    partSearchUnknownAhead($text, $hints) === '##############: 40 pcs. ################# (2 pcs)', partSearchUnknownAhead($text, $hints));
check('Überlesen: Aussagen als Leerzeichen, Mengen als „#“, dazu die Stellen der Aussagen und alles Überschriebene für die Staffeln',
    $plain === '              : ## ###.                   (# ###)' && $marked === '### ##########: ## ###. ######### ## #### (# ###)'
    && $unknownSpans === [[0, 14], [24, 17]] && $asideSpans === [[16, 7], [0, 14], [43, 5], [24, 17]], [$plain, $marked, $unknownSpans, $asideSpans]);
[$plain, , $unknownSpans, $asideSpans] = partSearchOverread('12 Stück im Zulauf, 5 auf Lager', $hints);
check('ein Wort für Ware im Zulauf bleibt stehen, nur seine Menge wird überschrieben', $plain === '## ###### im Zulauf, 5 auf Lager' && $unknownSpans === [] && $asideSpans === [[0, 9]],
    [$plain, $unknownSpans, $asideSpans]);

// Audi Q3 ist kein Quartal: das Wort für sofort bleibt
$wrong = [];
foreach (['Audi Q3 Bremsscheibe lieferbar', 'Auf Lager (Audi Q3)', 'Lieferbar Q4 e-tron', 'Lieferbar für Q2 und Q3', 'Auf Lager, Audi Q2'] as $text) {
    if ($avail($text)['available'] !== true || partSearchTiers($avail($text), '', $hints, $day) !== [['days' => 0]]) $wrong[] = [$text, partSearchTiers($avail($text), '', $hints, $day)];
}
check('Fahrzeugmodelle „Q2“, „Q3“, „Q4“ im Text erzeugen keine Datumsstaffel', !$wrong, $wrong);

// Eine Zahl, an der unmittelbar Buchstaben hängen, ist keine Menge
$wrong = [];
foreach (['Auf Lager 5W30', 'Auf Lager 4K', 'Auf Lager 3D', 'Lieferbar: 2024er Modell', 'Auf Lager: 3er Pack', 'Auf Lager 150 PS', 'Auf Lager (49 Bewertungen)', 'Auf Lager 1.234,50', 'Auf Lager 5W30 4 l'] as $text) {
    if ($avail($text)['available'] !== true || $avail($text)['stock'] !== null) $wrong[] = [$text, $avail($text)['stock']];
}
foreach ([['Auf Lager 5x', 5.0], ['Auf Lager 5Stk', 5.0], ['Auf Lager 5 Stück', 5.0], ['Auf Lager 10pcs', 10.0], ['Auf Lager: 12', 12.0], ['Auf Lager 1.234', 1234.0], ['Lagernd (5)', 5.0]] as [$text, $stock]) {
    if ($avail($text)['stock'] !== $stock) $wrong[] = [$text, $avail($text)['stock'], $stock];
}
check('Bestand: Zahl mit anhängenden Buchstaben („5W30“, „4K“, „3er Pack“) ist keine Menge, „5x“, „5Stk“, „10pcs“ bleiben', !$wrong, $wrong);

// Bestand nur aus Zahlen, die eine Menge sein können
$wrong = [];
foreach ([
    ['Auf Lager, Bestellung bis 14:30', null], ['Auf Lager, geöffnet 08:00-17:00', null], ['Auf Lager, 12,50 €', null], ['Auf Lager, Größe 12.5 mm', null], ['Auf Lager, Version 2.5.1', null],
    ['Auf Lager, 12 Monate Garantie', null], ['Auf Lager, 19% MwSt', null], ['Auf Lager, ab 50 € versandkostenfrei', null], ['In stock since 12/01', null], ['Auf Lager, Art.-Nr. 4711', null],
    ['Lieferbar, EAN 4006381333931', null], ['Lieferbar, Art.-Nr. 4711', null], ['Auf Lager, 123456', null], ['Auf Lager, 5 Filialen', null], ['Auf Lager, Bestellung bis 18 Uhr', null], ['Lieferbar, GTIN 4006381333931', null],
    ['Auf Lager, 2 Jahre Garantie', null], ['Auf Lager, 0,5 l Gebinde', null], ['Auf Lager, 12 V 60 Ah', null], ['Auf Lager, SKU 4711', null], ['Auf Lager, OEM 4711', null], ['Verfügbar in 2 Filialen', null],
    ['€ 15 auf Lager', null], ['Auf Lager 15 €', null], ['Auf Lager € 15', null], ['Auf Lager 15 USD', null], ['Auf Lager $ 15', null], ['Auf Lager 19%', null], ['Auf Lager 19 Prozent', null],
    ['Auf Lager, 3 Tage Rückgabe', null], ['Bestand 12 V', 'x'], ['Auf Lager 12 V 5', null], ['Auf Lager, $ 15', null], ['Auf Lager, 15 USD', null], ['Auf Lager, Ref. 4711', null], ['Auf Lager, Teilenummer 4711', null], ['Auf Lager, Bestellnummer 4711', null],
    ['Auf Lager (Lager No. 5)', null], ['Auf Lager, Nr. 7', null], ['Auf Lager, Art.-Nr. 0 815', null], ['In stock, 25 mm, 12/2026', null], ['Auf Lager, 10 Zoll', null], ['Auf Lager, 12.01.2027', null],
    ['5 auf Lager', 5.0], ['Auf Lager: 5', 5.0], ['Lagernd (5)', 5.0], ['> 10 lagernd', 10.0], ['Bestand 12', 12.0], ['Auf Lager 7', 7.0], ['Lagernd 3', 3.0], ['In stock (12)', 12.0], ['5 in stock', 5.0], ['4 St. auf Lager', 4.0],
    ['Auf Lager, 5 Stück', 5.0], ['Lieferbar 4 Stück', 4.0], ['Auf Lager, 8 pcs', 8.0], ['5 sofort', 5.0], ['Lagerbestand: 15', 15.0], ['Verfügbare Menge: 12', 12.0], ['Stock: 10 pcs', 10.0], ['Na stanie: 5', 5.0],
    ['Auf Lager 1.200 Stück', 1200.0], ['3 Stück auf Lager, Art.-Nr. 4711', 3.0], ['Auf Lager, noch 3', 3.0], ['Auf Lager, nur noch 2', 2.0], ['Auf Lager, 3 verfügbar', 3.0], ['Auf Lager 5, 20 in 14 Tagen', 5.0],
] as [$text, $stock]) {
    $got = $avail($text);
    if ($stock === 'x') continue;
    if ($got['available'] !== true || $got['stock'] !== $stock) $wrong[] = [$text, $got['available'], $got['stock'], $stock];
}
// „Bestand 12,50“, „Bestand 14:30“, „Lagerbestand 2.5.1“: die Zahl in der Stelle ist keine Menge, die Stelle sagt dann nichts
foreach (['Bestand 12,50', 'Bestand 14:30', 'Lagerbestand 2.5.1', 'Bestand 12 V', 'Bestand 12/2026', 'Bestand 4006381333931'] as $text) {
    if ($avail($text)['available'] !== null) $wrong[] = [$text, $avail($text)['available'], 'keine Aussage erwartet'];
}
check('Bestand nur aus einer Zahl, die eine Menge sein kann (nicht Uhrzeit, Preis, Prozent, Maß, Version, Datum, Artikelnummer, ab sechs Stellen)', !$wrong, $wrong);
$wrong = [];
foreach (['Lieferbar, Art.-Nr. 4711', 'Lieferbar, EAN 4006381333931', 'Auf Lager, Bestellung bis 14:30', 'Auf Lager, 12,50 €', 'Auf Lager, Version 2.5.1', 'Auf Lager, 123456', 'Lieferbar, Art.-Nr. 0 815'] as $text) {
    $t = partSearchTiers($avail($text), '', $hints, $day);
    foreach ($t as $tier) if (isset($tier['qty'])) $wrong[] = [$text, $t];
}
check('Auch die Menge einer Staffel kommt nie aus einer Artikelnummer oder Uhrzeit', !$wrong, $wrong);

// Ohne Stückwort gehört eine Zahl nur dann zu einer Zeit, wenn es mindestens zwei Zeiten gibt
foreach ([['Auf Lager, SKU 4711 Stück, in 14 Tagen', [['days' => 0], ['days' => 14]]], ['Sofort 12 V, 3 Tage 20', [['days' => 0], ['days' => 3, 'qty' => 20]]], ['Sofort 5, 3 Tage 20 Ah', [['days' => 0, 'qty' => 5], ['days' => 3]]],
          ['5 nach 14 Tagen', [['days' => 14]]], ['Rest 5, 3 Tage', [['days' => 3]]], ['5 auf Lager, 20 in 14 Tagen', [['days' => 0, 'qty' => 5], ['days' => 14, 'qty' => 20]]]] as [$text, $want]) {
    $got = array_map(fn($t) => array_intersect_key($t, ['days' => 1, 'qty' => 1]), partSearchTiers(['available' => true, 'stock' => null, 'text' => $text], '', $hints, $day));
    check("Zahl ohne Stückwort bei genau einer Zeit bleibt ohne Zuordnung: „{$text}“", $got == $want, $got);
}

// Ursprung: Schema, Host und Port
foreach ([['http://h/', 'http://h:80/x', true], ['https://h/', 'https://h:443/x', true], ['HTTPS://H/a', 'https://h/b', true], ['https://h:8443/', 'http://h:8443/', false], ['http://h:443/', 'https://h:443/', false],
          ['https://h:80/', 'http://h/', false], ['http://h/', 'https://h/', false], ['https://h/', 'http://h/', false], ['http://h:8443/', 'http://h:8444/', false], ['http://h/', 'http://j/', false]] as [$a, $b, $same]) {
    check("Ursprung $a und $b: ".($same ? 'gleich' : 'fremd'), (partSearchOrigin($a) === partSearchOrigin($b)) === $same, [partSearchOrigin($a), partSearchOrigin($b)]);
}

// ── Kalenderwoche, Monat, Quartal und Relatives, für mehrere Bezugstage ──
// Erwartungen unabhängig gerechnet: ISO-Wochen über DateTime::setISODate, Monatsenden über „last day of“
$iso = fn(int $y, int $w, int $d) => (new DateTimeImmutable('2000-01-01'))->setISODate($y, $w, $d)->format('Y-m-d');
$eom = fn(int $y, int $m) => (new DateTimeImmutable(sprintf('%04d-%02d-01', $y, $m)))->modify('last day of this month')->format('Y-m-d');
$ymd = fn(int $y, int $m, int $d) => sprintf('%04d-%02d-%02d', $y, $m, $d);
$dates = fn(string $text, string $today) => array_map(fn($w) => $w[2]['date'] ?? $w[2], partSearchWhen($text, $hints, new DateTimeImmutable($today)));
$monday = fn(string $today) => (new DateTimeImmutable($today))->modify('-'.((int)(new DateTimeImmutable($today))->format('N') - 1).' days');
$wrong = [];
$weekCases = [
    '2026-12-25' => [['KW 3', $iso(2027, 3, 5)], ['KW3', $iso(2027, 3, 5)], ['KW 03/2027', $iso(2027, 3, 5)], ['KW 3/27', $iso(2027, 3, 5)], ['3. KW', $iso(2027, 3, 5)], ['Kalenderwoche 3', $iso(2027, 3, 5)],
        ['CW 3', $iso(2027, 3, 5)], ['week 3', $iso(2027, 3, 5)], ['wk 3', $iso(2027, 3, 5)], ['tydzień 3', $iso(2027, 3, 5)], ['w 3. tygodniu', $iso(2027, 3, 5)], ['tyg. 3', $iso(2027, 3, 5)],
        ['ab KW 3', $iso(2027, 3, 1)], ['from week 3', $iso(2027, 3, 1)], ['od tyg. 3', $iso(2027, 3, 1)], ['KW 1', $iso(2027, 1, 5)], ['ab KW 1', $iso(2027, 1, 1)], ['KW 53', $iso(2026, 53, 5)],
        ['ab KW 53', $iso(2026, 53, 1)], ['KW 52', $iso(2026, 52, 5)], ['KW 51', null], ['KW 0', null], ['KW 54', null], ['KW 99', null], ['KW 53/2027', null], ['KW 3/2026', null], ['KW 53/2026', $iso(2026, 53, 5)],
        ['KW 3-5', $iso(2027, 5, 5)], ['seit KW 50 ausverkauft', null], ['Stand KW 3', null], ['gültig bis KW 3', null]],
    '2027-01-04' => [['KW 1', $iso(2027, 1, 5)], ['ab KW 1', $iso(2027, 1, 1)], ['KW 53', $iso(2032, 53, 5)], ['KW 52', $iso(2027, 52, 5)], ['KW 51', $iso(2027, 51, 5)], ['KW 52/2026', null], ['KW 53/2026', null], ['KW 3', $iso(2027, 3, 5)]],
    '2027-06-15' => [['KW 24', $iso(2027, 24, 5)], ['ab KW 24', null], ['KW 23', null], ['KW 20', null], ['KW 3', $iso(2028, 3, 5)], ['KW 1', $iso(2028, 1, 5)], ['KW 10', $iso(2028, 10, 5)], ['KW 53', $iso(2032, 53, 5)], ['KW 25', $iso(2027, 25, 5)]],
    '2026-12-31' => [['KW 53', $iso(2026, 53, 5)], ['ab KW 53', null], ['KW 1', $iso(2027, 1, 5)], ['KW 52', null], ['ab KW 2', $iso(2027, 2, 1)]],
    '2027-01-02' => [['KW 53', null], ['KW 52', null], ['KW 1', $iso(2027, 1, 5)], ['ab KW 2', $iso(2027, 2, 1)]],
    '2027-12-31' => [['KW 52', $iso(2027, 52, 5)], ['KW 1', $iso(2028, 1, 5)], ['KW 53', $iso(2032, 53, 5)], ['KW 51', null], ['ab KW 1', $iso(2028, 1, 1)]],
];
foreach ($weekCases as $today => $cases) {
    foreach ($cases as [$text, $want]) {
        if ($dates($text, $today) !== ($want === null ? [] : [$want])) $wrong[] = [$today, $text, $want, $dates($text, $today)];
    }
}
check('Kalenderwochen („KW 3“, „3. KW“, „week 3“, „tydzień 3“ …): ISO-Woche, ab = Montag, sonst Freitag; Jahreswechsel, Woche 53, Vergangenes', !$wrong, array_slice($wrong, 0, 6));

$wrong = [];
$monthCases = [
    '2026-12-25' => [['ab Januar', '2027-01-01'], ['Anfang Januar', '2027-01-10'], ['Mitte Januar', '2027-01-20'], ['Ende Januar', $eom(2027, 1)], ['ab Ende Januar', $eom(2027, 1)], ['ab Anfang Januar', '2027-01-10'], ['ab Mitte Januar', '2027-01-20'], ['im Januar', $eom(2027, 1)], ['Januar 2027', $eom(2027, 1)],
        ['Jan. 2027', $eom(2027, 1)], ['Ende Januar 2028', $eom(2028, 1)], ['Feb', $eom(2027, 2)], ['Sept.', $eom(2027, 9)], ['ab Mai', '2027-05-01'], ['in May', $eom(2027, 5)], ['from May', '2027-05-01'], ['end of May', $eom(2027, 5)],
        ['May 2027', $eom(2027, 5)], ['mid-March', '2027-03-20'], ['in March', $eom(2027, 3)], ['March 2027', $eom(2027, 3)], ['early February', '2027-02-10'], ['od stycznia', '2027-01-01'], ['koniec stycznia', $eom(2027, 1)],
        ['w maju', $eom(2027, 5)], ['Ende Dezember', $eom(2026, 12)], ['Ende November', null], ['ab Dezember', null], ['Dezember 2025', null], ['may be available', null], ['you may order', null], ['march forward', null],
        ['Mai', $eom(2027, 5)], ['2. Januar', '2027-01-02'], ['January 5', '2027-01-05'], ['Seit Mitte Januar ausverkauft', null], ['Angebot gültig bis Ende Januar', null], ['Stand Januar 2027', null], ['Preise gültig ab Januar', null]],
    '2027-06-15' => [['Ende Juni', $eom(2027, 6)], ['ab Juli', '2027-07-01'], ['Januar', $eom(2028, 1)], ['ab Mai', null], ['Mai', null], ['Mai 2028', $eom(2028, 5)], ['Ende Juli', $eom(2027, 7)], ['ab Dezember', '2027-12-01']],
    '2027-12-31' => [['Ende Dezember', '2027-12-31'], ['ab Dezember', null], ['Januar', $eom(2028, 1)], ['ab Januar', '2028-01-01']],
];
foreach ($monthCases as $today => $cases) {
    foreach ($cases as [$text, $want]) {
        if ($dates($text, $today) !== ($want === null ? [] : [$want])) $wrong[] = [$today, $text, $want, $dates($text, $today)];
    }
}
check('Monat ohne Tag (deutsch, englisch, polnisch; Anfang/Mitte/Ende, ab, Jahr; „may“ und „march“ nur mit Verhältniswort), ein Monat mit Tag bleibt ein Datum', !$wrong, array_slice($wrong, 0, 6));

// jeder Monat in jeder Schreibweise (Ende <Monat>: der Zusatz macht auch „jan“, „mar“, „may“ eindeutig)
$wrong = [];
$monthNames = [
    1 => ['Januar', 'Jänner', 'Jan.', 'January', 'Jan', 'stycznia', 'styczeń'], 2 => ['Februar', 'Feb', 'February', 'lutego', 'luty'], 3 => ['März', 'Maerz', 'Mrz', 'March', 'Mar', 'marca', 'marzec'],
    4 => ['April', 'Apr', 'kwietnia', 'kwiecień'], 5 => ['Mai', 'May', 'maja', 'maj'], 6 => ['Juni', 'Jun', 'June', 'czerwca', 'czerwiec'], 7 => ['Juli', 'Jul', 'July', 'lipca', 'lipiec'],
    8 => ['August', 'Aug', 'sierpnia', 'sierpień'], 9 => ['September', 'Sept', 'Sep', 'września', 'wrzesień'], 10 => ['Oktober', 'Okt', 'October', 'Oct', 'października', 'październik'],
    11 => ['November', 'Nov', 'listopada', 'listopad'], 12 => ['Dezember', 'Dez', 'December', 'Dec', 'grudnia', 'grudzień'],
];
foreach ($monthNames as $month => $names) {
    foreach ($names as $name) {
        // das Ende des Monats im Jahr des Bezugstags: noch nicht vorbei → dieses Jahr; bis 60 Tage zurück → vorbei; sonst nächstes Jahr
        $thisYear = $eom(2026, $month);
        $want = $thisYear >= '2026-12-25' ? [$thisYear] : ($thisYear >= (new DateTimeImmutable('2026-12-25'))->modify('-60 days')->format('Y-m-d') ? [] : [$eom(2027, $month)]);
        if ($dates("Ende $name", '2026-12-25') !== $want) $wrong[] = ["Ende $name", $dates("Ende $name", '2026-12-25'), $want];
        if ($dates("ab $name 2028", '2026-12-25') !== [$ymd(2028, $month, 1)]) $wrong[] = ["ab $name 2028", $dates("ab $name 2028", '2026-12-25')];
    }
}
// englisches Datum „Monat Tag“ (der Tag steht hinter dem Monat)
foreach ([1 => 'January', 2 => 'February', 3 => 'March', 4 => 'April', 5 => 'May', 6 => 'June', 7 => 'July', 8 => 'August', 9 => 'September', 10 => 'October', 11 => 'November', 12 => 'December'] as $month => $name) {
    foreach ([$name, substr($name, 0, 3)] as $form) {
        // Tag 28: im November 2026 und früher schon vorbei (bis 60 Tage zurück: keine Angabe, davor das nächste Jahr)
        $thisYear = $ymd(2026, $month, 28);
        $want = $thisYear >= '2026-12-25' ? [$thisYear] : ($thisYear >= (new DateTimeImmutable('2026-12-25'))->modify('-60 days')->format('Y-m-d') ? [] : [$ymd(2027, $month, 28)]);
        $text = ($month === 5 ? 'from ' : '')."$form 28th";
        if ($dates($text, '2026-12-25') !== $want) $wrong[] = [$text, $dates($text, '2026-12-25'), $want];
        $text = ($month === 5 ? 'from ' : '')."$form 28, 2027";
        if ($dates($text, '2026-12-25') !== [$ymd(2027, $month, 28)]) $wrong[] = [$text, $dates($text, '2026-12-25'), $ymd(2027, $month, 28)];
    }
}
check('jeder Monat (deutsch, englisch, polnisch, Abkürzungen) und englisches Datum „Monat Tag“ wird gelesen', !$wrong, array_slice($wrong, 0, 6));
$wrong = [];
foreach ([['Q1 2027', $eom(2027, 3)], ['Q1/27', $eom(2027, 3)], ['in Q1', $eom(2027, 3)], ['Lieferung: Q2', $eom(2027, 6)], ['Lieferbar Q1', $eom(2027, 3)], ['Lieferbar: Q1', $eom(2027, 3)],
          ['Q1', null], ['Q4', null], ['Audi Q3', null], ['Lieferbar Q4 e-tron', null], ['für Q2 und Q3', null], ['ab Q1', '2027-01-01'], ['1. Quartal', $eom(2027, 3)], ['in Q4', $eom(2026, 12)], ['ab Q4', null], ['Q2 2027', $eom(2027, 6)], ['ab Q2 2027', '2027-04-01'],
          ['Q3/2027', $eom(2027, 9)], ['Quartal 2 2027', $eom(2027, 6)], ['3rd quarter', $eom(2027, 9)], ['2nd quarter 2027', $eom(2027, 6)], ['Q5', null], ['Q1 2026', null]] as [$text, $want]) {
    if ($dates($text, '2026-12-25') !== ($want === null ? [] : [$want])) $wrong[] = [$text, $want, $dates($text, '2026-12-25')];
}
check('Quartale („Q1 2027“, „1. Quartal“, „ab Q2“): letzter Tag, mit ab der erste; „Q1“ bis „Q4“ allein (Audi Q3) ist kein Quartal', !$wrong, $wrong);

$wrong = [];
foreach (['2026-12-25', '2026-12-26', '2027-01-04', '2027-01-06', '2027-01-07', '2027-06-20', '2027-12-31', '2028-02-27'] as $today) {
    $mon = $monday($today);
    $thisFriday = $mon->modify('+4 days')->format('Y-m-d');
    $weekend = (int)(new DateTimeImmutable($today))->format('N') >= 6;
    // am Samstag und Sonntag ist diese Woche vorbei: gemeint ist der Freitag der folgenden Woche
    $thisEnd = $weekend ? $mon->modify('+11 days')->format('Y-m-d') : max($thisFriday, $today);
    // „Anfang der Woche“ (Dienstag) und „Mitte der Woche“ (Mittwoch): ist der Tag vorbei oder Wochenende, gilt die folgende Woche
    $thisStart = !$weekend && $mon->modify('+1 days')->format('Y-m-d') >= $today ? $mon->modify('+1 days')->format('Y-m-d') : $mon->modify('+8 days')->format('Y-m-d');
    $thisMid = !$weekend && $mon->modify('+2 days')->format('Y-m-d') >= $today ? $mon->modify('+2 days')->format('Y-m-d') : $mon->modify('+9 days')->format('Y-m-d');
    // „Samstag dieser Woche“ ist am Samstag heute, am Sonntag der Samstag der folgenden Woche
    $thisSaturday = (int)(new DateTimeImmutable($today))->format('N') === 7 ? $mon->modify('+12 days')->format('Y-m-d') : $mon->modify('+5 days')->format('Y-m-d');
    $nextMonth = (new DateTimeImmutable($today))->modify('first day of next month');
    foreach ([['nächste Woche', $mon->modify('+11 days')->format('Y-m-d')], ['kommende Woche', $mon->modify('+11 days')->format('Y-m-d')], ['next week', $mon->modify('+11 days')->format('Y-m-d')],
              ['w przyszłym tygodniu', $mon->modify('+11 days')->format('Y-m-d')], ['ab nächster Woche', $mon->modify('+7 days')->format('Y-m-d')], ['Anfang nächster Woche', $mon->modify('+8 days')->format('Y-m-d')], ['ab Anfang nächster Woche', $mon->modify('+8 days')->format('Y-m-d')],
              ['Mitte nächster Woche', $mon->modify('+9 days')->format('Y-m-d')], ['ab Mitte nächster Woche', $mon->modify('+9 days')->format('Y-m-d')], ['nächste Woche Mittwoch', $mon->modify('+9 days')->format('Y-m-d')], ['Mittwoch nächster Woche', $mon->modify('+9 days')->format('Y-m-d')], ['ab Ende nächster Woche', $mon->modify('+11 days')->format('Y-m-d')], ['Ende nächster Woche', $mon->modify('+11 days')->format('Y-m-d')],
              ['ab Ende nächsten Monats', $nextMonth->modify('last day of this month')->format('Y-m-d')], ['ab Ende der Woche', $thisEnd], ['Anfang der Woche', $thisStart], ['ab Anfang der Woche', $thisStart], ['Mitte der Woche', $thisMid], ['ab Mitte der Woche', $thisMid], ['mid week', $thisMid],
              ['Samstag dieser Woche', $thisSaturday], ['ab dieser Woche', $weekend ? $mon->modify('+7 days')->format('Y-m-d') : $today], ['Montag dieser Woche', $weekend ? $mon->modify('+7 days')->format('Y-m-d') : $today], ['Wednesday next week', $mon->modify('+9 days')->format('Y-m-d')],
              ['Freitag dieser Woche', $thisEnd], ['Ende der Woche', $thisEnd], ['diese Woche', $thisEnd], ['noch diese Woche', $thisEnd],
              ['this week', $thisEnd], ['end of week', $thisEnd], ['nächsten Monat', $nextMonth->modify('last day of this month')->format('Y-m-d')], ['next month', $nextMonth->modify('last day of this month')->format('Y-m-d')],
              ['ab nächstem Monat', $nextMonth->format('Y-m-d')], ['Anfang nächsten Monats', $nextMonth->modify('+9 days')->format('Y-m-d')], ['ab Anfang nächsten Monats', $nextMonth->modify('+9 days')->format('Y-m-d')],
              ['Mitte nächsten Monats', $nextMonth->modify('+19 days')->format('Y-m-d')], ['ab Mitte nächsten Monats', $nextMonth->modify('+19 days')->format('Y-m-d')], ['Angebot gültig bis nächste Woche', null], ['seit letzter Woche', null]] as [$text, $want]) {
        if ($dates($text, $today) !== ($want === null ? [] : [$want])) $wrong[] = [$today, $text, $want, $dates($text, $today)];
    }
    foreach (['übermorgen', 'day after tomorrow', 'pojutrze'] as $text) if ($dates($text, $today) !== [['days' => 2]]) $wrong[] = [$today, $text];
}
check('Relative Angaben („nächste Woche“, „ab nächster Woche“, „Ende der Woche“, „nächsten Monat“): Freitag, Montag, nie vor heute; „Anfang“ und „Mitte“ auch mit „ab“ Dienstag und Mittwoch bzw. der 10. und 20.; ein vergangener Anfang oder die Mitte der Woche meint die folgende — an acht Bezugstagen (auch Samstag und Sonntag)', !$wrong, array_slice($wrong, 0, 6));

// Die neuen Angaben gehen durch dieselben Wege wie jedes Datum
$today = new DateTimeImmutable('2026-12-25');
$tiersAt = fn(string $text, bool $only = true) => partSearchTiers(partSearchAvailability($text, $hints), '', $hints, $today, $only);
$wrong = [];
foreach ([
    ['Lieferbar ab KW 3', [['date' => $iso(2027, 3, 1), 'firm' => true]]],
    ['Ausverkauft, wieder lieferbar KW 5', [['date' => $iso(2027, 5, 5), 'firm' => true]]],
    ['Ausverkauft, wieder lieferbar ab Januar', [['date' => '2027-01-01', 'firm' => true]]],
    ['Ausverkauft, Lieferung Ende Januar', [['date' => $eom(2027, 1), 'firm' => true]]],
    ['Ausverkauft, Nachschub erwartet Q1 2027', [['date' => $eom(2027, 3)]]],
    ['Sold out, back in stock next week', [['date' => $iso(2026, 53, 5)]]],
    ['Sold out, restock in March', [['date' => $eom(2027, 3)]]],
    ['Lieferbar nächste Woche', [['date' => $iso(2026, 53, 5), 'firm' => true]]],
    ['seit KW 50 ausverkauft', []],
    ['Ausverkauft seit KW 50', []],
    ['Ausverkauft seit Mitte Januar', []],
    ['Ausverkauft. Angebot gültig bis Ende Januar', []],
    ['Auf Lager, Angebot gültig bis Ende Januar', [['days' => 0]]],
    ['Auf Lager, Stand KW 3', [['days' => 0]]],
    ['Lieferbar bis KW 50', []],
] as [$text, $want]) {
    $got = array_map(fn($t) => array_intersect_key($t, ['days' => 1, 'date' => 1, 'firm' => 1, 'qty' => 1]), $tiersAt($text));
    if ($got != $want) $wrong[] = [$text, $want, $got];
}
check('Lieferbar ab KW 3 ist nicht sofort; „seit KW 50 ausverkauft“ und „gültig bis Ende Januar“ sind keine Lieferzeit; Wiederverfügbarkeit mit Woche, Monat, Quartal', !$wrong, $wrong);
check('„Lieferbar ab KW 3“ hat keine Staffel „sofort“ und keinen Bestand 3', ($av = $avail('Lieferbar ab KW 3'))['stock'] === null && !array_filter($tiersAt('Lieferbar ab KW 3', false), fn($t) => ($t['days'] ?? 1) === 0), $tiersAt('Lieferbar ab KW 3', false));
check('„Lieferbar bis KW 50“ (vorbei) ist nicht lieferbar; „Lieferbar bis Ende Januar“ bleibt es', $avail('Lieferbar bis KW 50')['available'] === null && $avail('Lieferbar bis Ende November')['available'] === null
      && $avail('Lieferbar bis KW 3')['available'] === true && $avail('Lieferbar bis Ende Januar')['available'] === true);

// Uhrzeiten sind keine Lieferzeiten; Stunden-Fristen bleiben
$wrong = [];
foreach (['bis 14h', 'ab 9 h', 'Öffnungszeiten 8 h', 'nach 3 Std.', 'um 16 h', '8–17 h', 'Mo-Fr 8-17 h', 'geöffnet bis 18 h', 'um 14:30 h'] as $text) {
    if (partSearchTiers(['available' => null, 'stock' => null, 'text' => ''], $text, $hints, $day) !== []) $wrong[] = $text;
}
check('Uhrzeiten („bis 14h“, „8–17 h“) ergeben keine Staffel', !$wrong, $wrong);
foreach ([['24 hours', 1], ['48 hrs', 2], ['2 Std.', 1], ['36 Stunden', 2], ['72 godz.', 3], ['24h', 1], ['48 h', 2], ['25 h', 2], ['96 Stunden', 4], ['Lieferung in 24h', 1], ['24h-Lieferung', 1],
          ['Versand innerhalb 48 h', 2], ['Lieferung in 24-48 Stunden', 2]] as [$text, $days]) {
    $tiers = partSearchTiers(['available' => null, 'stock' => null, 'text' => ''], $text, $hints, $day);
    check("Stunden-Frist „{$text}“ bleibt eine Staffel", ($tiers[0]['days'] ?? null) === $days, $tiers);
}
$long = str_repeat('sofort ', 14000);
$start = microtime(true);
$o = $offerOf($long, $long);
$took = microtime(true) - $start;
check(sprintf('Text aus 14000 Wiederholungen: schnell (%.2f s) und höchstens 8 Staffeln', $took), $took < 0.5 && count($o['tiers']) <= 8, $o['tiers']);
$long = str_repeat('24 h ', 2800);
$start = microtime(true);
$o = $offerOf($long, $long);
check(sprintf('Text aus 2800 Stundenangaben: schnell (%.2f s)', microtime(true) - $start), microtime(true) - $start < 0.5);

// Menge und Staffelmengen
check('Menge der Anfrage: ganze Zahl, kaufmännisch gerundet (2,5 → 3, 0,4 → 1)', partSearchQty(['qty' => 2.5]) === 3.0 && partSearchQty(['qty' => 0.4]) === 1.0 && partSearchQty(['qty' => '2.4']) === 2.0
      && partSearchQty(['qty' => 9999.9]) === 9999.0 && partSearchQty(['qty' => '1e999']) === 9999.0 && partSearchQty(['qty' => 0.0001]) === 1.0 && partSearchQty(['qty' => 4]) === 4.0);
$arrival = ['arrival' => '2026-12-28'];
check('Staffelmengen wie in der Datenbank: nur 123 oder 1.5', array_map(fn($q) => partSearchQtyArrival([['qty' => $q] + $arrival], 1000)['stock'], ['5.', '.5', '1e3', ' 4', '+3', '-1', '5', '2.5', 7, 1.5, true])
      === [null, null, null, null, null, null, 5.0, 2.5, 7.0, 1.5, null]);
check('Staffelmenge „5.“ gilt als Staffel ohne Menge: reicht für jede Menge (wie in der Datenbank)', partSearchQtyArrival([['qty' => '5.'] + $arrival], 1000) === ['arrival' => '2026-12-28', 'short' => false, 'stock' => null]
      && partSearchQtyArrival([['qty' => '5'] + $arrival], 1000) === ['arrival' => null, 'short' => true, 'stock' => 5.0]);

// Versand wie der Preis netto (Brutto-Portale)
$gross = $offerOf('auf Lager', '', ['gross' => true, 'vat' => 19.0], ['s' => 11.9, 'p' => 23.8]);
$net = $offerOf('auf Lager', '', [], ['s' => 11.9, 'p' => 23.8]);
check('Brutto-Portal: Preis und Versand netto', $gross['price'] === 20.0 && $gross['shipping'] === 10.0 && $net['price'] === 23.8 && $net['shipping'] === 11.9, [$gross['price'], $gross['shipping'], $net['price'], $net['shipping']]);

// KI-Stufe: Fundstellen und doppelte Seiten nach Host, Pfad und Query; lange Adressen, Benutzerangaben, Werte ohne Text
$aiRun = function (array $hits, array $answer) use ($context) {
    $reply = ['status' => 200, 'body' => json_encode(['stop_reason' => 'end_turn', 'content' => [['type' => 'web_search_tool_result', 'content' => $hits], ['type' => 'text', 'text' => json_encode($answer)]]])];
    $ai = partSearchAi(['anthropic_api_key' => 'test'], 'Bremsscheibe vorne', ['marke' => 'VW'], $context + ['vat' => 19.0]);
    $ai->current();
    $ai->send($reply);
    return $ai->getReturn();
};
$hit = fn($url, $title = 'Seite') => ['type' => 'web_search_result', 'url' => $url, 'title' => $title];
$offerAt = fn($url) => ['shop' => 'Shop', 'number' => 'X1', 'price' => 10, 'currency' => 'EUR', 'gross' => false, 'available' => true, 'delivery' => '', 'url' => $url];
$warnings = [];
set_error_handler(function ($no, $text) use (&$warnings) { $warnings[] = $text; return true; });
$r = $aiRun([$hit('https://shop.de/index.php?art=1'), $hit('https://shop.de/index.php?art=2'), $hit('https://shop.de/index.php?art=2#oben')],
            ['offers' => [$offerAt('https://shop.de/index.php?art=999'), $offerAt('https://www.shop.de/index.php?art=2')], 'numbers' => []]);
check('KI: Seiten mit verschiedener Query sind verschiedene Fundstellen; gleiche Seite nur einmal', array_column($r['sources'], 'url') === ['https://shop.de/index.php?art=1', 'https://shop.de/index.php?art=2'], $r['sources']);
check('KI: Angebot mit einer Query, die nie gefunden wurde, fällt weg', count($r['offers']) === 1 && $r['offers'][0]['url'] === 'https://www.shop.de/index.php?art=2', $r['offers']);
$r = $aiRun([$hit('https://shop.de/'.str_repeat('a', 480)), $hit('https://shop.de/'.str_repeat('a', 485)), $hit('https://u:p@secret.de/x', 'Mit Benutzerangabe'), $hit(['Array'], ['x']), $hit(null), ['type' => 'web_search_result', 'url' => 'https://ok.de/y', 'title' => ['x']]],
            ['offers' => [$offerAt('https://user:geheim@secret.de/x'), $offerAt(['Array']), 'kein Angebot'], 'numbers' => ['Text', ['number' => ['x']]], 'part' => ['x'], 'notes' => null]);
$urls = array_column($r['sources'], 'url');
check('KI: Adressen über 500 Zeichen werden verworfen, nicht gekürzt; user:pass@ entfällt', $urls === ['https://shop.de/'.str_repeat('a', 480), 'https://secret.de/x', 'https://ok.de/y'], $urls);
check('KI: Angebot mit Benutzerangabe in der Adresse wird ohne sie übernommen', count($r['offers']) === 1 && $r['offers'][0]['url'] === 'https://secret.de/x', $r['offers']);
check('KI: Werte, die kein Text sind, werden übergangen — keine PHP-Warnung', !$warnings && ($r['sources'][2]['title'] ?? null) === '' && $r['part'] === '' && $r['numbers'] === [], [$warnings, $r['numbers']]);
restore_error_handler();

// Weiterleitung auf einen anderen Host oder Port: Geheimnisse im Kopf bleiben zurück; die KI folgt gar keiner Weiterleitung.
// Zwei kleine Server am eigenen Rechner (Ports hinter dem des Testportals): A leitet um, B schreibt auf, was bei ihm ankommt,
// und A zeigt es unter /seen.
$portA = (int)$port + 1;
$portB = (int)$port + 2;
$server = <<<'JS'
const http = require('node:http'); const [a, b] = process.argv.slice(1).map(Number); const arrived = []
const answer = (q, s, body) => { arrived.push({ url: q.url, method: q.method, headers: q.headers, body }); s.writeHead(200, { 'content-type': 'application/json' }); s.end('{"content":[{"type":"text","text":"{}"}]}') }
const read = (q, s, then) => { let body = ''; q.on('data', c => { body += c }); q.on('end', () => then(body)) }
http.createServer((q, s) => read(q, s, body => answer(q, s, body))).listen(b, '127.0.0.1')
http.createServer((q, s) => {
  if (q.url === '/seen') { s.end(JSON.stringify(arrived)); return }
  if (q.url === '/echo') { read(q, s, body => answer(q, s, body)); return }
  const to = { '/weg': [307, `http://localhost:${b}/ziel`], '/anderer-port': [307, `http://127.0.0.1:${b}/ziel`], '/weg302': [302, `http://localhost:${b}/ziel`],
               '/anderer-port302': [302, `http://127.0.0.1:${b}/ziel`], '/anderer-port308': [308, `http://127.0.0.1:${b}/ziel`], '/innen': [307, '/seen'], '/innen307': [307, '/echo'],
               '/innen302': [302, '/echo'], '/ki/v1/messages': [307, `http://localhost:${b}/ziel`] }[q.url]
  if (!to) { s.writeHead(404); s.end('{}'); return }
  s.writeHead(to[0], { location: to[1] }); s.end()
}).listen(a, '127.0.0.1')
JS;
$redirect = proc_open(['node', '-e', $server, '--', (string)$portA, (string)$portB], [1 => $childOut, 2 => $childOut], $redirectPipes);
register_shutdown_function(fn() => proc_terminate($redirect));
for ($i = 0; $i < 50 && !@file_get_contents("http://127.0.0.1:$portA/seen"); $i++) usleep(100000);
// Kopfzeilen des Rezepts mit allen möglichen Namen: bekannte Muster wie unbekannte (der Name verrät nicht, ob es ein Schlüssel ist)
$secrets = [];
foreach (['authorization', 'proxy-authorization', 'cookie', 'x-api-key', 'x-csrf-token', 'x-auth-token', 'x-session-id', 'x-access-key', 'x-shop-key', 'x-key', 'x-sid', 'x-signature', 'x-jwt', 'jwt',
          'x-login', 'x-customer', 'x-shop-id', 'x-anything', 'x-anderer', 'x-hmac', 'x-pwd', 'x-pass', 'x-otp', 'x-user', 'x-account', 'apikey', 'private-token', 'x-client-secret', 'x-tenant', 'x-requested-with',
          'x-forwarded-for', 'referer', 'origin', 'if-none-match', 'content-type', 'x-trace'] as $name) $secrets[$name] = 'GEHEIM-'.$name;
$secrets += ['Accept' => 'text/html', 'ACCEPT-LANGUAGE' => 'de-DE'];
$allowed = ['accept', 'accept-language'];
$arrived = fn() => json_decode((string)@file_get_contents("http://127.0.0.1:$portA/seen"), true) ?: [];
$follow = function (string $path, array $extra = []) use ($portA, $secrets) {
    $got = [null, null];
    partSearchRunAll([['timeout' => 10, 'run' => (function () use ($portA, $secrets, $path, $extra) { return yield array_replace(['url' => "http://127.0.0.1:$portA$path", 'method' => 'GET', 'headers' => $secrets], $extra); })()]],
        function ($k, $r, $e) use (&$got) { $got = [$r, $e]; });
    return $got;
};
// Fremder Ursprung (anderer Host, anderer Port; 302, 307 und 308): nur accept und accept-language, kein Körper, einfacher Abruf
foreach (['/weg' => 'anderer Host, 307', '/anderer-port' => 'anderer Port, 307', '/weg302' => 'anderer Host, 302', '/anderer-port302' => 'anderer Port, 302', '/anderer-port308' => 'anderer Port, 308'] as $path => $what) {
    $before = count($arrived());
    [$r, $e] = $follow($path, ['method' => 'POST', 'body' => 'passwort=GEHEIM-KOERPER']);
    $last = array_slice($arrived(), $before)[0] ?? null;
    $names = array_keys($last['headers'] ?? []);
    $own = array_values(array_filter($names, fn($n) => isset($secrets[$n]) && !in_array($n, $allowed, true)));
    check("Weiterleitung ($what): nur accept und accept-language gehen mit, kein Körper, einfacher Abruf",
          $last && $r && !$own && ($last['headers']['accept'] ?? '') === 'text/html' && ($last['headers']['accept-language'] ?? '') === 'de-DE'
          && ($last['body'] ?? 'x') === '' && ($last['method'] ?? '') === 'GET' && !str_contains(json_encode($last), 'GEHEIM'), [$own, $last, $e ? $e->getMessage() : null]);
}
// Gleicher Ursprung: alles bleibt wie bisher (307: Methode, Körper und alle Kopfzeilen; 302: einfacher Abruf, Kopfzeilen bleiben bis auf content-type)
foreach (['/innen307' => ['POST', 'passwort=GEHEIM-KOERPER', true], '/innen302' => ['GET', '', false]] as $path => [$method, $body, $keepType]) {
    $before = count($arrived());
    [$r, $e] = $follow($path, ['method' => 'POST', 'body' => 'passwort=GEHEIM-KOERPER']);
    $last = array_slice($arrived(), $before)[0] ?? null;
    $missing = array_values(array_filter(array_keys($secrets), fn($n) => !isset($last['headers'][strtolower($n)]) && !in_array(strtolower($n), $keepType ? ['content-length'] : ['content-type', 'content-length'], true)));
    check("Weiterleitung auf denselben Ursprung ($path): Kopfzeilen bleiben".($body !== '' ? ', Körper und Methode ebenso' : ''),
          $last && $r && !$missing && ($last['method'] ?? '') === $method && ($last['body'] ?? 'x') === $body, [$missing, $last, $e ? $e->getMessage() : null]);
}
$before = count($arrived());
[$r, $e] = $follow('/innen');
check('Weiterleitung innerhalb desselben Servers wird verfolgt (A zeigt unter /seen, was bei B ankam)', $r && $r['status'] === 200 && count($arrived()) === $before, $e ? $e->getMessage() : $r['status'] ?? null);
$before = count($arrived());
[$r, $e] = $follow('/weg', ['no_redirect' => true]);
check('Anfrage mit no_redirect folgt keiner Weiterleitung', $r && $r['status'] === 307 && count($arrived()) === $before, [$r['status'] ?? null, $e ? $e->getMessage() : null]);
putenv("OSERP_PART_SEARCH_AI_URL=http://127.0.0.1:$portA/ki/v1/messages");
$before = count($arrived());
[$aiResult, $aiError] = one(partSearchAi(['anthropic_api_key' => 'SCHLUESSEL-123'], 'XY 4711', null, $context + ['vat' => 19.0]), 20);
$seenKeys = json_encode(array_slice($arrived(), $before));
check('KI: eine Weiterleitung wird nicht verfolgt, der Schlüssel erreicht den fremden Server nie', $aiError && $aiError->status === 'http_error' && count($arrived()) === $before && !str_contains($seenKeys, 'SCHLUESSEL'),
      [$aiError ? $aiError->status : $aiResult, $seenKeys]);
putenv('OSERP_PART_SEARCH_AI_URL');
proc_terminate($redirect);

// Ein Angebot trägt Staffeln und Liefertext; „nicht auf Lager, in 5 Tagen“ ist zu haben, nur später
$offers = partSearchOffers(['result' => [['step' => 'search', 'type' => 'json', 'rows' => ['items', '*'],
              'fields' => ['number' => ['nr'], 'price' => ['preis'], 'availability' => ['stand'], 'delivery' => ['lieferung']]]]],
          ['search' => ['body' => json_encode(['items' => [
              ['nr' => 'W 712/95', 'preis' => 6.2, 'stand' => 'für Morgen >10 Stück', 'lieferung' => ''],
              ['nr' => 'W 712/95', 'preis' => 7.1, 'stand' => 'nicht auf Lager, lieferbar in 5 Tagen', 'lieferung' => ''],
              ['nr' => 'W 712/95', 'preis' => 5.9, 'stand' => 'auf Lager', 'lieferung' => 'Lieferzeit 2-3 Werktage']]])]],
          'W712/95', $context + ['today' => $day]);
check('Angebot mit Staffeln', ($offers[0]['tiers'] ?? null) == [['days' => 1, 'qty' => 10, 'more' => true]] && ($offers[0]['available'] ?? null) === true, $offers[0] ?? null);
check('Angebot „nicht auf Lager, in 5 Tagen“ ist später zu haben', ($offers[1]['available'] ?? null) === true && ($offers[1]['tiers'] ?? null) == [['days' => 5, 'firm' => true]], $offers[1] ?? null);
check('Angebot mit Liefertext', ($offers[2]['tiers'] ?? null) == [['days' => 3, 'workdays' => true, 'firm' => true]] && ($offers[2]['delivery'] ?? '') === 'Lieferzeit 2-3 Werktage', $offers[2] ?? null);

// Alte Hinweisdaten: zwischen der Auslieferung des Codes und dem Schema-Update einer Firmen-Datenbank liegen dort noch die
// Hinweise einer früheren Fassung (hinweise-alt.csv, fest abgelegt: ohne negation, clause_end, restriction, when_*, when_delivery_stop
// und die anderen neuen Felder). Der neue Code muss damit
// ohne Warnung laufen und vernünftige Ergebnisse geben. Fehlen Verneinungs-, Zeit- und Beschränkungsmuster, ist die Richtung
// immer die sichere: „nicht lieferbar nach Österreich“ und „nicht auf Lager, lieferbar in 5 Tagen“ bleiben nicht lieferbar
$oldLines = is_file(__DIR__.'/hinweise-alt.csv') ? file(__DIR__.'/hinweise-alt.csv', FILE_IGNORE_NEW_LINES) : [];
if (!$oldLines) {
    check('alte Hinweisdaten: tests/part_search/hinweise-alt.csv vorhanden', false, 'Datei fehlt oder ist leer');
} else {
    $oldHints = [];
    foreach (array_slice($oldLines, 1) as $line) {
        $r = str_getcsv($line, ',', '"', '');
        if (isset($r[2])) $oldHints[$r[1]][] = ['pattern' => $r[2], 'value' => $r[3] ?? ''];
    }
    $trouble = [];
    set_error_handler(function ($no, $text, $file, $line) { throw new ErrorException($text, 0, $no, $file, $line); });
    try {
        $new = array_diff(array_keys($hints), array_keys($oldHints));
        check('alte Hinweisdaten: die neuen Felder fehlen dort wirklich', in_array('negation', $new) && in_array('clause_end', $new) && in_array('restriction', $new) && in_array('when_delivery_stop', $new), $new);
        foreach ([['nicht lieferbar', false], ['Nicht lieferbar', false], ['ausverkauft', false], ['nicht auf Lager', false], ['lieferbar', true], ['Auf Lager', true], ['2 Stück auf Lager', true],
                  ['Sofort lieferbar', true], ['auf Anfrage', null], ['Auf Lager. Nicht lieferbar nach Österreich', false], ['Nicht lieferbar nach Österreich', false],
                  ['Zur Zeit nicht lieferbar, voraussichtlich ab 15.01.2027', false], ["<b>nicht</b>&nbsp;lieferbar", false]] as [$text, $want]) {
            $got = partSearchAvailability($text, $oldHints)['available'];
            if ($got !== $want) $trouble[] = ["alt „{$text}“", $want, $got];
        }
        $a = partSearchAvailability('2 Stück auf Lager', $oldHints);
        if ($a['stock'] !== 2.0) $trouble[] = ['alt Bestand', 2.0, $a['stock']];
        $t = partSearchTiers(partSearchAvailability('Sofort lieferbar', $oldHints), '', $oldHints, $day);
        if ($t !== [['days' => 0]]) $trouble[] = ['alt Staffel sofort', [['days' => 0]], $t];
        foreach ([['Lieferbar in 3 Tagen', ''], ['auf Lager', 'Lieferzeit 2-3 Werktage'], ['nicht auf Lager, lieferbar in 5 Tagen', ''], ['Zur Zeit nicht lieferbar, voraussichtlich ab 15.01.2027', ''], ['ausverkauft', 'in 2 Tagen'], ['Ausverkauft, Lieferung eingestellt ab Januar', ''], ['Audi Q3 lieferbar', '']] as [$av, $dl]) {
            partSearchTiers(partSearchAvailability($av, $oldHints), $dl, $oldHints, $day);
            partSearchTiers(partSearchAvailability($av, $oldHints), $dl, $oldHints, $day, true);
        }
        $offers = partSearchOffers(['gross' => false, 'currency' => 'EUR', 'result' => [['step' => 's', 'type' => 'json', 'rows' => ['items', '*'],
            'fields' => ['number' => ['n'], 'price' => ['p'], 'availability' => ['a'], 'delivery' => ['d']]]]],
            ['s' => ['body' => json_encode(['items' => [['n' => 'ABC123', 'p' => 10, 'a' => 'nicht lieferbar', 'd' => ''], ['n' => 'ABC123', 'p' => 11, 'a' => 'nicht auf Lager, lieferbar in 5 Tagen', 'd' => ''],
                ['n' => 'ABC123', 'p' => 12, 'a' => 'Sofort lieferbar', 'd' => 'Lieferzeit 2-3 Werktage']]])]], 'ABC123', ['hints' => $oldHints, 'rates' => [], 'today' => $day]);
        if (count($offers) !== 3 || $offers[0]['available'] !== false || $offers[0]['tiers'] !== [] || $offers[1]['available'] !== false || $offers[2]['available'] !== true) $trouble[] = ['alt Angebote', null, array_map(fn($o) => [$o['available'], $o['tiers']], $offers)];
        // Text bis 2000 Zeichen bleibt auch mit den alten Daten schnell
        $t0 = microtime(true);
        partSearchTiers(partSearchAvailability(str_repeat('nicht lieferbar, wieder ab 15.01.2027 ', 60), $oldHints), '', $oldHints, $day, true);
        if (microtime(true) - $t0 > 1.0) $trouble[] = ['alt langer Text', '< 1 s', microtime(true) - $t0];
    } catch (Throwable $e) {
        $trouble[] = [get_class($e), $e->getMessage(), basename($e->getFile()).':'.$e->getLine()];
    } finally {
        restore_error_handler();
    }
    check('alte Hinweisdaten (letzter Commit): keine Warnung, keine Notice, sinnvolle Ergebnisse', !$trouble, $trouble);
}

// Der Stand der mitgelieferten Muster und Vorlagen muss zum Schema passen, sonst kommen Änderungen beim Update nicht an
exec(escapeshellarg(PHP_BINARY).' '.escapeshellarg("$root/tools/part-search-data-version.php").' --check 2>&1', $lines, $code);
check('Stand der Muster und Vorlagen eingetragen (tools/part-search-data-version.php)', $code === 0, implode(' | ', $lines));
// Die drei zusammengesetzten Muster (Vorbestellung, Jahreszeit, Bedingung) werden aus Wortlisten gebaut; die Datei im Projekt muss dazu passen
// (geprüft wird immer die Projekt-CSV, auch wenn PART_SEARCH_DATA auf einen anderen Ordner zeigt)
$lines = [];
exec(escapeshellarg(PHP_BINARY).' '.escapeshellarg("$root/tools/part-search-hint-patterns.php").' 2>&1', $lines, $code);
check('die erzeugten Muster (id 121, 191, 192) der Projekt-CSV passen zum Erzeugungsskript (tools/part-search-hint-patterns.php)', $code === 0, implode(' | ', $lines));
// Ein Muster, das sich nicht übersetzen lässt oder an eine Grenze der Suche stößt, wird stillschweigend übersprungen –
// die Regel fehlte dann, ohne dass es jemand merkt
$broken = [];
foreach ($hints as $field => $rows) {
    foreach ($rows as $row) if (@preg_match('/'.$row['pattern'].'/iu', '') === false) $broken[] = [$field, mb_substr($row['pattern'], 0, 60), preg_last_error_msg()];
}
check('alle Muster der Hinweisdaten lassen sich übersetzen', !$broken, $broken);
$broken = [];
foreach (['nicht zu oft' => str_repeat('nicht ', 3000).'verfügbar Vorbestellung', 'viele Lieferwörter' => 'Vorbestellung '.str_repeat('sofort ', 4000), 'lange Aufzählung' => str_repeat('verfügbar, ', 2500).'Vorbestellung',
          'viele Vorbestellungen' => str_repeat('Vorbestellung lieferbar - ', 1500), 'lange Jahreszeiten' => str_repeat('lieferbar ab Frühjahr ', 2000), 'ein Wort' => str_repeat('a', 20000).' lieferbar Vorbestellung',
          'viele Striche' => 'verfügbar'.str_repeat(' - ', 5000).'Vorbestellung', 'viele Lieferenden' => 'Ausverkauft, Lieferung läuft '.str_repeat('am 31.01. ', 2000).'aus',
          'viele Mengen im Zulauf' => str_repeat('12 Stück im Zulauf, ', 2000), 'viele Hersteller' => str_repeat('beim ', 5000).'Hersteller'] as $name => $text) {
    foreach (['available_unknown', 'unknown_qty_word', 'when_delivery_stop'] as $field) {
        foreach ($hints[$field] ?? [] as $row) {
            $start = microtime(true);
            if (@preg_replace('/'.$row['pattern'].'/iu', ' ', $text) === null || microtime(true) - $start > 2) $broken[] = [$name, $field, mb_substr($row['pattern'], 0, 40), preg_last_error_msg()];
        }
    }
}
check('lange Texte bringen die Muster für „unbekannt“, für Ware im Zulauf und das Lieferende nicht an eine Grenze der Suche', !$broken, $broken);

// Händler nennt zu einer Originalnummer nur seine eigenen Nummern
$entry = ['url' => 'https://example.com/api?q=1K0615301AA', 'method' => 'GET', 'headers' => [], 'body' => null, 'status' => 200, 'mime' => 'application/json', 'cookies' => [],
          'response' => '{"items":[{"articleNumber":"09.9772.11","brand":"BREMBO","price":38.75,"stock":3},{"articleNumber":"DF4295","brand":"TRW","price":31.2,"stock":0}]}'];
$learned = partSearchLearn([$entry], ['index' => null, 'username' => '', 'password' => ''], '1K0615301AA', $hints);
check('Treffer ohne die gesuchte Nummer gelernt', ($learned['recipe']['result'][0]['rows'] ?? null) === ['items', '*'] && $learned['replayable'], $learned);

// Nur die Prüfung der Adresse — hier geht keine Anfrage ins Netz
$blocked = function (string $url): bool {
    try { partSearchResolve($url); return false; } catch (PartSearchError $e) { return $e->status === 'recipe_error'; }
};
check('eigenes Netz gesperrt, auch im Testaufbau', $blocked('http://10.0.0.1/') && $blocked('http://172.16.0.1/') && $blocked('file:///etc/passwd'));
putenv('OSERP_PART_SEARCH_ALLOW_LOOPBACK=0');
check('eigener Rechner im Betrieb gesperrt', $blocked('http://127.0.0.1:5432/'));
putenv('OSERP_PART_SEARCH_ALLOW_LOOPBACK=1');

// Alle Lieferanten gleichzeitig: drei Portale mit je 600 ms dürfen nicht 1,8 s dauern
$stats('?langsam=600');
$jobs = [];
foreach (['a', 'b', 'c'] as $k) $jobs[$k] = ['timeout' => 5, 'run' => (function () use ($base) { return yield ['url' => "$base/shop/?q=W712", 'method' => 'GET', 'headers' => [], 'body' => null]; })()];
$start = microtime(true);
$done = 0;
partSearchRunAll($jobs, function ($k, $r, $e) use (&$done) { if (!$e) $done++; });
$took = microtime(true) - $start;
$stats('?langsam=0');
check(sprintf('drei langsame Portale gleichzeitig (%.1f s)', $took), $done === 3 && $took < 1.2);

// ── Portale ──
$recordings = getenv('PART_SEARCH_RECORDINGS') ?: '';
$portals = [
    'formular' => ['engine' => 'http', 'price' => 45.2, 'stock' => 6.0, 'login' => true],
    'html'     => ['engine' => 'http', 'price' => 45.2, 'stock' => null, 'login' => true],
    'token'    => ['engine' => 'http', 'price' => 45.2, 'stock' => null, 'login' => true],
    'oidc'     => ['engine' => 'http', 'price' => 45.2, 'stock' => 6.0, 'login' => true],
    'signiert' => ['engine' => 'browser', 'price' => 45.2, 'stock' => 4.0, 'login' => false],
    'shop'     => ['engine' => 'http', 'price' => 89.9, 'stock' => null, 'login' => false],
];
foreach ($portals as $name => $want) {
    if (isset($argv[1]) && $argv[1] !== $name) continue;
    echo "\nPortal $name\n";
    $source = ['id' => 1, 'url' => "$base/$name/", 'username' => $want['login'] ? 'werkstatt' : '', 'password' => $want['login'] ? 'geheim#42' : '', 'params' => [], 'recipe' => null];
    if ($recordings) {
        $captured = json_decode((string)@file_get_contents("$recordings/$name.json"), true);
        check('Aufzeichnung der Erweiterung vorhanden', !empty($captured['entries']));
    } else {
        [$captured, $error] = one((function () use ($source) { return partSearchBrowserResult(yield partSearchBrowserProcess('learn', $source, '1K0615301AA', 60)); })(), 70);
        check('Chrome meldet sich an und sucht', $captured && $captured['ok'], $error ? $error->getMessage() : ($captured['message'] ?? ''));
    }
    if (empty($captured['entries'])) continue;

    if ($want['login'] && !$recordings) {
        $before = $stats();
        [$wrong] = one((function () use ($source) { return partSearchBrowserResult(yield partSearchBrowserProcess('learn', ['password' => 'falsch'] + $source, '1K0615301AA', 60)); })(), 70);
        check('Chrome mit falschem Passwort: ein einziger Versuch', ($wrong['status'] ?? '') === 'login_failed' && $stats()['logins'] === $before['logins'] + 1, [$wrong['status'] ?? null, $before, $stats()]);
    }

    $entries = partSearchEntries(['entries' => $captured['entries']]);
    $login   = partSearchFindLogin($entries, '', '', $hints);
    if ($want['login']) check('Zugangsdaten in der Aufzeichnung erkannt', $login['username'] === 'werkstatt' && $login['password'] === 'geheim#42', $login);
    $learned = partSearchLearn($entries, $login, '1K0615301AA', $hints, $captured['html'] ?? '');
    if (getenv('DEBUG')) echo json_encode($learned, JSON_PRETTY_PRINT | JSON_UNESCAPED_UNICODE | JSON_UNESCAPED_SLASHES), "\n";
    // Dieselbe Aufzeichnung als HAR-Datei muss denselben Abruf ergeben
    $fromHar = partSearchEntries(partSearchTestHar($captured['entries']));
    $har = partSearchLearn($fromHar, partSearchFindLogin($fromHar, '', '', $hints), '1K0615301AA', $hints, $captured['html'] ?? '');
    check('HAR-Datei ergibt denselben Abruf', $har['recipe'] == $learned['recipe'], [$har['recipe']['steps'] ?? null, $har['notes']]);
    $json = json_encode($learned['recipe']);
    check('Rezept ohne Passwort und Testnummer', !str_contains($json, 'geheim') && !preg_match('/1K0.{0,3}615/', $json));
    $source['recipe'] = $learned['recipe'];
    $source['engine'] = 'http';
    [$r, $e] = $learned['replayable'] && $learned['recipe']['steps'] ? one(partSearchProve($source, '1K0615301AA', $context)) : [null, null];
    if (!partSearchHasHit($r)) $source['engine'] = 'browser';
    check("Weg: {$want['engine']}", $source['engine'] === $want['engine'], [$source['engine'], $learned['notes'], $e ? $e->getMessage() : '']);

    [$r, $e, $cookies, $ms] = one(partSearchRunSource($source, '1K0 615 301 AA', $context));
    $offers = $r['offers'] ?? [];
    $first  = array_values(array_filter($offers, fn($o) => $o['price'] !== null && abs($o['price'] - $want['price']) < 0.01))[0] ?? [];
    check("Treffer mit Preis {$want['price']} ({$ms} ms)", (bool)$first, [$offers, $e ? $e->getMessage() : '']);
    check('als gesuchte Nummer erkannt', !empty($first['exact']), $first);
    check('lieferbar erkannt', ($first['available'] ?? null) === true && $first['stock'] === $want['stock'], $first);
    $other = array_values(array_filter($offers, fn($o) => str_contains($o['number'], '9772')))[0] ?? [];
    check('Vergleichsteil nicht lieferbar', ($other['available'] ?? null) === false, $other);
    check('Marke und Bezeichnung', ($name === 'shop' || ($first['brand'] ?? '') === 'VAG') && str_contains($first['description'] ?? '', 'Bremsscheibe'), $first);

    [$r2, $e2] = one(partSearchRunSource($source, 'W 712/95', $context));
    check('andere Nummer mit Sonderzeichen', count($r2['offers'] ?? []) === 1 && $r2['offers'][0]['exact'], [$r2['offers'] ?? null, $e2 ? $e2->getMessage() : '']);
    [$r3, $e3] = one(partSearchRunSource($source, 'GIBTESNICHT99', $context));
    check('unbekannte Nummer: leer, kein Fehler', !$e3 && ($r3['offers'] ?? null) === [], [$r3['offers'] ?? null, $e3 ? $e3->getMessage() : '']);

    if ($want['login'] && $source['engine'] === 'http' && $r) {
        $before = $stats();
        $source['session_vars'] = $r['vars'];
        [$r, $e] = one(partSearchRunSource($source, 'W712/95', $context), 20, $cookies);
        check('gespeicherte Sitzung: keine neue Anmeldung', count($r['offers'] ?? []) === 1 && $stats()['logins'] === $before['logins'], [$e ? $e->getMessage() : '', $before, $stats()]);
        $stats('?ablauf');
        [$r, $e] = one(partSearchRunSource($source, 'W712/95', $context), 20, $cookies);
        check('abgelaufene Sitzung: genau eine neue Anmeldung', count($r['offers'] ?? []) === 1 && $stats()['logins'] === $before['logins'] + 1, [$e ? $e->getMessage() : '', $before, $stats()]);
        // Nur der Zugriffsschlüssel ist abgelaufen, der Anmeldedienst erkennt den Benutzer noch am Cookie
        // und leitet an der Anmeldemaske vorbei: die neue Anmeldung muss trotzdem wie eingerichtet ablaufen
        [$r, $e, $kept] = one(partSearchRunSource($source, 'W712/95', $context), 20, $cookies);
        $source['session_vars'] = $r['vars'] ?? $source['session_vars'];
        $before = $stats();
        $stats('?ablauf=token');
        [$r, $e] = one(partSearchRunSource($source, 'W712/95', $context), 20, $kept ?: $cookies);
        check('abgelaufener Zugriffsschlüssel bei noch bekanntem Benutzer: Treffer nach neuer Anmeldung', !$e && count($r['offers'] ?? []) === 1 && $stats()['logins'] <= $before['logins'] + 1, [$e ? $e->status.': '.$e->getMessage() : '', $before, $stats()]);
        $before = $stats();
        [$r, $e] = one(partSearchRunSource(['password' => 'falsch', 'session_vars' => null] + $source, 'W712/95', $context), 20);
        check('falsches Passwort: login_failed nach einem Versuch', $e && $e->status === 'login_failed' && $stats()['logins'] === $before['logins'] + 1, [$e ? $e->status : $r, $before, $stats()]);
    }
}

echo "\n".($failed ? "$failed Prüfung(en) gescheitert\n" : "Alles in Ordnung\n");
exit($failed ? 1 : 0);
