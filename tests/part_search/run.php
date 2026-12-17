<?php
// tests/part_search/run.php
//
// Test der Online-Teilesuche gegen die nachgebauten Portale (portale.mjs):
// einrichten (Chrome ohne Fenster) → Rezept → suchen → Sitzung abgelaufen →
// falsches Passwort. Braucht keine Datenbank und spricht nur mit 127.0.0.1.
//
// Aufruf: php tests/part_search/run.php [Portal]

putenv('OSERP_PART_SEARCH_ALLOW_LOOPBACK=1');
const DLOG_ERR = 1, DLOG_WRN = 2;
const DB_AUTH_PASS = 'test';
function writeLog($text) { fwrite(STDERR, "  [log] $text\n"); }
class ApiError extends Exception {}

$root = dirname(__DIR__, 2);
foreach (['engine', 'extract', 'source', 'learn'] as $lib) require_once "$root/backend/api/part_search/lib/$lib.php";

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
$base = 'http://127.0.0.1:18111';
$portal = proc_open(['node', __DIR__.'/portale.mjs', '18111'], [1 => STDERR, 2 => STDERR], $pipes);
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
$portals = [
    'formular' => ['engine' => 'http', 'price' => 45.2, 'stock' => 6.0, 'login' => true],
    'html'     => ['engine' => 'http', 'price' => 45.2, 'stock' => null, 'login' => true],
    'token'    => ['engine' => 'http', 'price' => 45.2, 'stock' => null, 'login' => true],
    'signiert' => ['engine' => 'browser', 'price' => 45.2, 'stock' => 4.0, 'login' => false],
    'shop'     => ['engine' => 'http', 'price' => 89.9, 'stock' => null, 'login' => false],
];
foreach ($portals as $name => $want) {
    if (isset($argv[1]) && $argv[1] !== $name) continue;
    echo "\nPortal $name\n";
    $source = ['id' => 1, 'url' => "$base/$name/", 'username' => $want['login'] ? 'werkstatt' : '', 'password' => $want['login'] ? 'geheim#42' : '', 'params' => [], 'recipe' => null];
    [$captured, $error] = one((function () use ($source) { return partSearchBrowserResult(yield partSearchBrowserProcess('learn', $source, '1K0615301AA', 60)); })(), 70);
    check('Chrome meldet sich an und sucht', $captured && $captured['ok'], $error ? $error->getMessage() : ($captured['message'] ?? ''));
    if (!$captured) continue;

    if ($want['login']) {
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
        $before = $stats();
        [$r, $e] = one(partSearchRunSource(['password' => 'falsch', 'session_vars' => null] + $source, 'W712/95', $context), 20);
        check('falsches Passwort: login_failed nach einem Versuch', $e && $e->status === 'login_failed' && $stats()['logins'] === $before['logins'] + 1, [$e ? $e->status : $r, $before, $stats()]);
    }
}

echo "\n".($failed ? "$failed Prüfung(en) gescheitert\n" : "Alles in Ordnung\n");
exit($failed ? 1 : 0);
