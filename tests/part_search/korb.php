<?php
// tests/part_search/korb.php
//
// Prüft die Server-Aktionen zu Reihenfolge, Lieferzeit und Bestellkorb der
// Online-Teilesuche gegen eine Firmen-Datenbank — über dieselben Funktionen,
// die die Oberfläche aufruft (backend/api/part_search). Alles läuft in einer
// Transaktion, die am Ende zurückgerollt wird: in der Datenbank bleibt nichts.
//
// Aufruf: php tests/part_search/korb.php <Firmen-DB>
// Zugang wie bei psql: PGHOST, PGPORT, PGUSER, PGPASSWORD oder ~/.pgpass
//
// Voraussetzung: Schema der Erweiterung lxcars ist eingespielt; es gibt zwei
// Lieferanten ohne Onlinesuche und eine Steuerzone. Die Datenbankfunktionen
// selbst prüft korb.sql genauer.

const DLOG_ERR = 1, DLOG_WRN = 2;
const DB_AUTH_PASS = 'test';
function writeLog($text) { fwrite(STDERR, "  [log] $text\n"); }
function permit(...$rights) { return true; }
function isExtensionActive($db, $name) { return true; }
class ApiError extends Exception {
    private $id;
    public function __construct($id, $message) { parent::__construct($message); $this->id = $id; }
    public function getId() { return $this->id; }
}
$answer = null;
function resultInfo($success, $text = '', $data = null) { global $answer; $answer = ['success' => $success, 'text' => $text, 'payload' => $data]; }

$root = dirname(__DIR__, 2);
require_once "$root/backend/api/database.php";
require_once "$root/backend/api/lib/secrets.php";
require_once "$root/backend/api/lib/mitarbeiter.php";
foreach (['engine', 'extract', 'source', 'learn'] as $lib) require_once "$root/backend/api/part_search/lib/$lib.php";
require_once "$root/backend/api/part_search/part_search.php";
require_once "$root/backend/api/part_search/basket.php";

$database = $argv[1] ?? '';
if ($database === '') { fwrite(STDERR, "Aufruf: php tests/part_search/korb.php <Firmen-DB>\n"); exit(2); }
$host = getenv('PGHOST') ?: 'localhost';
$port = getenv('PGPORT') ?: '5432';
$user = getenv('PGUSER') ?: 'postgres';
$password = getenv('PGPASSWORD') ?: '';
if ($password === '') {
    foreach (@file((getenv('HOME') ?: '').'/.pgpass', FILE_IGNORE_NEW_LINES | FILE_SKIP_EMPTY_LINES) ?: [] as $line) {
        $f = explode(':', $line, 5);
        if (count($f) === 5 && in_array($f[0], [$host, '*'], true) && in_array($f[1], [$port, '*'], true)
            && in_array($f[2], [$database, '*'], true) && in_array($f[3], [$user, '*'], true)) { $password = $f[4]; break; }
    }
}
$pdo = new PDO("pgsql:host=$host;port=$port;dbname=$database", $user, $password, [PDO::ATTR_ERRMODE => PDO::ERRMODE_EXCEPTION]);
$db = DbhCompany::begin($pdo);

$failed = 0;
function check(string $what, bool $ok, $detail = ''): void {
    global $failed;
    if (!$ok) $failed++;
    echo $ok ? "  ok    $what\n" : "  FEHLER $what".($detail !== '' ? ' — '.(is_string($detail) ? $detail : json_encode($detail, JSON_UNESCAPED_UNICODE)) : '')."\n";
}
/** Ruft eine Aktion auf wie api.call.php und liefert die Antwort */
function call(string $action, array $data = []): array {
    global $answer, $pdo;
    $answer = null;
    // Eine abgewiesene Aktion bricht in der Datenbank ab; der Sicherungspunkt hält die Transaktion des Tests am Leben
    $pdo->exec('SAVEPOINT aktion');
    $action($data);
    $pdo->exec(($answer['success'] ?? null) === false ? 'ROLLBACK TO SAVEPOINT aktion' : 'RELEASE SAVEPOINT aktion');
    return $answer ?? ['success' => null, 'text' => 'keine Antwort', 'payload' => null];
}
$supplier = fn(array $basket, int $sourceId) => array_values(array_filter($basket['suppliers'] ?? [], fn($s) => $s['source_id'] === $sourceId))[0] ?? null;

$pdo->beginTransaction();
try {
    echo "Bestellkorb über die Server-Aktionen ($database)\n";
    $vendors = $db->getAll("SELECT v.id, v.name FROM vendor v
                             WHERE NOT COALESCE(v.obsolete, FALSE) AND NOT EXISTS (SELECT 1 FROM part_search_sources_lxcars s WHERE s.vendor_id = v.id)
                             ORDER BY v.id LIMIT 2");
    $taxzone = $db->getOne('SELECT id FROM tax_zones ORDER BY sortkey, id LIMIT 1');
    if (count($vendors) < 2 || !$taxzone) throw new RuntimeException('Es braucht zwei Lieferanten ohne Onlinesuche und eine Steuerzone.');
    // Vorhandene Quellen stören die Prüfung der Reihenfolge nicht, zählen aber im Korb nicht mit
    $db->execute('UPDATE part_search_sources_lxcars SET active = FALSE');

    // ── Quellen: Mindestbestellwert, Lieferzeit, Bestellschluss, Reihenfolge ──
    $a = call('savePartSearchSource', ['vendor_id' => $vendors[0]['id'], 'active' => true, 'url' => 'https://a.example.com',
                                       'min_order' => '50', 'delivery_days' => '', 'order_until' => '15:00']);
    $b = call('savePartSearchSource', ['vendor_id' => $vendors[1]['id'], 'active' => true, 'url' => 'https://b.example.com']);
    check('zwei Quellen angelegt', $a['success'] && $b['success'], [$a, $b]);
    [$idA, $idB] = [(int)($a['payload']['id'] ?? 0), (int)($b['payload']['id'] ?? 0)];
    $rows = fn() => array_column(call('getPartSearchSources')['payload']['sources'] ?? [], null, 'id');
    $list = $rows();
    check('Mindestbestellwert, Lieferzeit und Bestellschluss gespeichert', ($list[$idA]['min_order'] ?? null) === 50.0 && $list[$idA]['delivery_days'] === null
          && $list[$idA]['order_until'] === '15:00' && $list[$idB]['min_order'] === null, $list[$idA] ?? null);
    check('neue Quelle steht am Ende ihrer Gruppe', $list[$idB]['priority'] > $list[$idA]['priority'], [$list[$idA]['priority'], $list[$idB]['priority']]);
    check('Antwort meldet, dass sich die Angaben pflegen lassen', (call('getPartSearchSources')['payload']['terms'] ?? null) === true);

    // Der Haken „Onlinesuche“ beim Lieferanten speichert ohne diese Felder: sie bleiben stehen
    call('savePartSearchSource', ['id' => $idA, 'vendor_id' => $vendors[0]['id'], 'active' => true, 'url' => 'https://a.example.com']);
    check('Speichern ohne die Felder lässt sie stehen', ($rows()[$idA]['min_order'] ?? null) === 50.0 && $rows()[$idA]['order_until'] === '15:00', $rows()[$idA] ?? null);
    call('savePartSearchSource', ['id' => $idA, 'vendor_id' => $vendors[0]['id'], 'active' => true, 'url' => 'https://a.example.com',
                                  'min_order' => '', 'delivery_days' => '2', 'order_until' => '']);
    check('geleerte Felder werden gelöscht, Lieferzeit gesetzt', $rows()[$idA]['min_order'] === null && $rows()[$idA]['delivery_days'] === 2 && $rows()[$idA]['order_until'] === null, $rows()[$idA]);
    call('savePartSearchSource', ['id' => $idA, 'vendor_id' => $vendors[0]['id'], 'active' => true, 'url' => 'https://a.example.com',
                                  'min_order' => '50,00', 'delivery_days' => null, 'order_until' => '15:00']);
    check('Betrag mit Komma', $rows()[$idA]['min_order'] === 50.0 && $rows()[$idA]['delivery_days'] === null, $rows()[$idA]);

    check('Reihenfolge speichern', call('sortPartSearchSources', ['ids' => [$idB, $idA]])['success'] === true);
    partSearchAssertEnabled($db);
    $loaded = partSearchLoadSources($db, 's.active');
    check('Suche fragt in der neuen Reihenfolge', array_column($loaded, 'id') === [$idB, $idA] && $loaded[1]['min_order'] === 50.0 && $loaded[0]['priority'] === 10,
          array_map(fn($s) => [$s['id'], $s['priority'], $s['min_order']], $loaded));
    call('sortPartSearchSources', ['ids' => [$idA, $idB]]);
    check('und wieder zurück', array_column(partSearchLoadSources($db, 's.active'), 'id') === [$idA, $idB]);

    // ── Ankunft ──
    $today = $db->getOne('SELECT CAST(CURRENT_DATE AS text) AS d, CAST(part_search_workday_lxcars(CURRENT_DATE + 1) AS text) AS next')['d'];
    $offers = partSearchArrivals($db, $idB, [
        ['available' => true, 'tiers' => [['days' => 1, 'qty' => 10, 'more' => true], ['days' => 6, 'qty' => 2]]],
        ['available' => true, 'tiers' => []],
        ['available' => true, 'tiers' => [['days' => 30]]],
    ]);
    // Erwartung aus dem Kalender (Lieferzeit und Bestellschluss der Quelle, heute): an jedem Tag des Jahres richtig, auch am Feiertag oder Wochenende
    $expected = fn(array $tier) => $db->getOne('SELECT CAST(part_search_arrival_lxcars(CAST(:t AS jsonb), t.delivery_days, t.order_until) AS text) AS a FROM part_search_terms_lxcars(:id) t',
                                               [':t' => json_encode($tier), ':id' => $idB])['a'];
    check('Ankunft je Staffel und früheste am Angebot', preg_match('/^\d{4}-\d{2}-\d{2}$/', (string)$offers[0]['arrival']) && $offers[0]['arrival'] > $today
          && $offers[0]['tiers'][0]['arrival'] === $offers[0]['arrival'] && $offers[0]['tiers'][0]['arrival'] === $expected(['days' => 1])
          && $offers[0]['tiers'][1]['arrival'] === $expected(['days' => 6]) && $offers[0]['tiers'][1]['arrival'] >= $offers[0]['arrival'], $offers[0]);
    check('ohne Staffeln ist die Ankunft unbekannt', $offers[1]['arrival'] === null && $offers[1]['tiers'] === [], $offers[1]);
    check('Treffer nur, was rechtzeitig käme', partSearchOfferHelps($offers[0], $offers[0]['arrival']) && !partSearchOfferHelps($offers[2], $offers[0]['arrival'])
          && partSearchOfferHelps($offers[1], $today) && partSearchOfferHelps($offers[2], null) && !partSearchOfferHelps(['available' => false, 'arrival' => $today], null));
    $unknown = partSearchArrivals($db, null, [['available' => true, 'tiers' => [['days' => 0], ['days' => 3, 'workdays' => true, 'firm' => true]]]]);
    check('ohne Quelle (KI): nur die feste Lieferangabe ergibt einen Tag', $unknown[0]['tiers'][0]['arrival'] === null && $unknown[0]['arrival'] === $unknown[0]['tiers'][1]['arrival']
          && $unknown[0]['arrival'] > $today, $unknown[0]);

    // ── Übernahme und Bestellkorb ──
    $number = 'KORBTEST-'.bin2hex(random_bytes(3));
    $take = call('takePartSearchOffer', ['number' => $number, 'description' => 'Ölfilter Test', 'cost' => 6.2, 'sellprice' => 12, 'qty' => 2,
                                         'vendor_id' => $vendors[0]['id'], 'taxzone_id' => $taxzone['id']]);
    $partsId = (int)($take['payload']['article']['id'] ?? 0);
    check('Angebot als Artikel übernommen', $take['success'] && $partsId > 0, $take);

    $tiers = [['days' => 1, 'qty' => 10, 'more' => true, 'arrival' => '2000-01-01', 'unsinn' => 'x']];
    $add = call('addPartSearchBasket', ['source_id' => $idA, 'parts_id' => $partsId, 'number' => $number, 'brand' => 'MANN', 'description' => 'Ölfilter Test',
        'qty' => 2, 'price' => 6.2, 'url' => 'https://a.example.com/p/1', 'tiers' => $tiers, 'needed_date' => $offers[0]['tiers'][1]['arrival'],
        'alternatives' => [['source_id' => $idB, 'supplier' => 'B', 'number' => $number, 'brand' => 'MANN', 'price' => 6.5, 'url' => 'https://b.example.com/p/1', 'tiers' => $tiers], 'kaputt']]);
    $line = $supplier($add['payload']['basket'] ?? [], $idA)['lines'][0] ?? null;
    $lineId = (int)($add['payload']['result']['id'] ?? 0);
    check('Teil liegt im Bestellkorb des Lieferanten', $add['success'] && $line && $line['id'] === $lineId && (float)$line['total'] === 12.4, $add);
    $group = $supplier($add['payload']['basket'], $idA);
    check('Mindestbestellwert: es fehlen 37,60 €', (float)$group['min_order'] === 50.0 && abs((float)$group['missing'] - 37.6) < 0.001, $group);
    check('Ausweichen wird vorgeschlagen', $line['suggest'] === 0 && ($line['alternatives'][0]['source_id'] ?? 0) === $idB && $line['alternatives'][0]['reaches'] === true, $line);
    $stored = $db->getOne('SELECT tiers, alternatives FROM part_search_basket_lxcars WHERE id = :id', [':id' => $lineId]);
    check('nur die Angaben der Staffeln werden gespeichert', json_decode($stored['tiers'], true) == [['days' => 1, 'qty' => 10, 'more' => true]]
          && count(json_decode($stored['alternatives'], true)) === 1, $stored);
    // Werte der Staffeln werden geprüft: Unmögliches (30. Februar), Unsinn und Fremdes fallen weg
    $dirty = [['date' => '2026-02-30', 'days' => 1, 'qty' => -3, 'workdays' => 'true', 'firm' => 'vielleicht', 'more' => false, 'fremd' => 1],
              ['date' => '2026-03-01', 'days' => '7', 'qty' => '2.5', 'firm' => 1], ['days' => 9999, 'qty' => 'viel'], ['days' => -1], 'kaputt'];
    check('Staffeln werden geprüft', partSearchBasketTiers($dirty) === [['days' => 1, 'workdays' => true, 'more' => false], ['date' => '2026-03-01', 'days' => 7, 'qty' => 2.5, 'firm' => true]], partSearchBasketTiers($dirty));
    // Sehr kleine Mengen gehen nicht in Exponentschreibweise hinaus (die Datenbank läse sie nicht als Zahl: „unbegrenzt“)
    $tiny = partSearchBasketTiers([['days' => 0, 'qty' => 0.0000001], ['days' => 1, 'qty' => 1.23456], ['days' => 2, 'qty' => '5'], ['days' => 3, 'qty' => 0.001]]);
    $tinyJson = json_encode($tiny);
    check('Staffelmengen auf 3 Stellen gerundet, ohne Exponent', $tiny === [['days' => 0, 'qty' => 0], ['days' => 1, 'qty' => 1.235], ['days' => 2, 'qty' => 5], ['days' => 3, 'qty' => 0.001]]
          && !preg_match('/[eE]/', $tinyJson), $tinyJson);
    $dirtyAdd = call('addPartSearchBasket', ['source_id' => $idA, 'number' => $number.'-D', 'price' => 1, 'tiers' => $dirty]);
    check('ungültiges Datum in den Staffeln bricht den Korb nicht ab', $dirtyAdd['success'] && call('getPartSearchBasket')['success'], $dirtyAdd);
    // Ein unmögliches Datum direkt in der Tabelle (an der PHP-Prüfung vorbei) bricht die Übersicht nicht ab
    $db->execute("UPDATE part_search_basket_lxcars SET tiers = '[{\"date\":\"2026-02-30\",\"days\":1}]' WHERE id = :id", [':id' => (int)($dirtyAdd['payload']['result']['id'] ?? 0)]);
    $viaTable = call('getPartSearchBasket');
    check('unmögliches Datum in der Tabelle bricht die Übersicht nicht ab', $viaTable['success'] && ($viaTable['payload']['basket']['count'] ?? 0) >= 1, $viaTable);
    call('deletePartSearchBasket', ['id' => (int)($dirtyAdd['payload']['result']['id'] ?? 0)]);

    // Datum der Staffeln: genau JJJJ-MM-TT, auch ohne angehängten Zeilenwechsel nicht (ohne den Modifikator D erlaubt $ ihn vor dem Ende)
    check('Datum der Staffeln mit angehängtem Zeilenwechsel oder Leerraum fällt weg', partSearchBasketTiers([['date' => "2026-03-01\n", 'days' => 1], ['date' => "2026-03-01\r\n"], ['date' => ' 2026-03-01'], ['date' => '2026-03-01 ']])
          === [['days' => 1]], partSearchBasketTiers([['date' => "2026-03-01\n", 'days' => 1]]));
    check('Datum der Staffeln ohne Zusatz bleibt', partSearchBasketTiers([['date' => '2026-03-01']]) === [['date' => '2026-03-01']]
          && partSearchBasketTiers([['date' => '2024-02-29', 'days' => 2]]) === [['date' => '2024-02-29', 'days' => 2]] && partSearchBasketTiers([['date' => '2026-02-29']]) === []);
    // Menge und Preis mit Leerraum außen gelten, in der Mitte nicht
    $ws = call('addPartSearchBasket', ['source_id' => $idA, 'number' => $number.'-WS', 'qty' => " 3 \t", 'price' => "\n 2,5 "]);
    $wsRow = $db->getOne('SELECT qty, price FROM part_search_basket_lxcars WHERE id = :id', [':id' => (int)($ws['payload']['result']['id'] ?? 0)]);
    check('Menge und Preis mit Leerraum außen: 3 und 2,50', $ws['success'] && (float)$wsRow['qty'] === 3.0 && (float)$wsRow['price'] === 2.5, [$ws, $wsRow]);
    $wsMid = call('addPartSearchBasket', ['source_id' => $idA, 'number' => $number.'-WM', 'qty' => '1 000', 'price' => 1]);
    check('Leerraum in der Mitte der Menge bleibt ungültig', $wsMid['success'] === false && $wsMid['payload'] === 'Die Menge ist ungültig.', $wsMid);
    call('deletePartSearchBasket', ['id' => (int)($ws['payload']['result']['id'] ?? 0)]);

    // Grenzen für Menge und Preis: lesbare Meldung statt eines Datenbankfehlers
    $bigQty = call('addPartSearchBasket', ['source_id' => $idA, 'number' => $number.'-Q', 'qty' => 100000, 'price' => 1]);
    check('Menge über 99999: lesbare Meldung', $bigQty['success'] === false && $bigQty['payload'] === 'Die Menge ist zu groß: höchstens 99999 sind möglich.', $bigQty);
    $bigPrice = call('addPartSearchBasket', ['source_id' => $idA, 'number' => $number.'-P', 'qty' => 1, 'price' => 10000000]);
    check('Preis über 9.999.999,99: lesbare Meldung', $bigPrice['success'] === false && $bigPrice['payload'] === 'Der Preis ist zu groß: höchstens 9.999.999,99 sind möglich.', $bigPrice);
    $limit = call('addPartSearchBasket', ['source_id' => $idA, 'number' => $number.'-L', 'qty' => 99999, 'price' => 9999999.99]);
    check('genau die Grenze geht', $limit['success'], $limit);
    $limitId = (int)($limit['payload']['result']['id'] ?? 0);
    $bigUpdate = call('updatePartSearchBasket', ['id' => $limitId, 'qty' => 100000]);
    check('Menge ändern über 99999: lesbare Meldung', $bigUpdate['success'] === false && $bigUpdate['payload'] === 'Die Menge ist zu groß: höchstens 99999 sind möglich.', $bigUpdate);
    $bigOrder = call('orderPartSearchBasket', ['ids' => [$limitId]]);
    check('riesige Summe beim Bestellen: lesbare Meldung statt Zahlenfehler', $bigOrder['success'] === false && str_starts_with((string)$bigOrder['payload'], 'Die Summe dieser Bestellung ist zu groß'), $bigOrder);
    call('deletePartSearchBasket', ['id' => $limitId]);

    // Quelle mit Vorlage: im Korb keine Adresse
    $db->execute("UPDATE part_search_sources_lxcars SET preset = 'intercars_api' WHERE id = :id", [':id' => $idA]);
    $withPreset = call('getPartSearchBasket');
    check('Vorlagen-Quelle liefert im Korb keine Portal-Adresse', $supplier($withPreset['payload']['basket'], $idA)['url'] === null, $supplier($withPreset['payload']['basket'], $idA));
    $db->execute('UPDATE part_search_sources_lxcars SET preset = NULL WHERE id = :id', [':id' => $idA]);
    check('ohne Vorlage bleibt sie', $supplier(call('getPartSearchBasket')['payload']['basket'], $idA)['url'] === 'https://a.example.com');
    $fields = $supplier($withPreset['payload']['basket'], $idA);
    check('Übersicht nennt Gruppe, Zählung und gemeinsamen Umzug', $fields['stage'] === 1 && $fields['short'] === 0 && array_key_exists('move_all', $fields)
          && array_key_exists('short', $fields['lines'][0]) && array_key_exists('stock', $fields['lines'][0])
          && array_key_exists('in_stock', $fields['lines'][0]['alternatives'][0]) && $fields['lines'][0]['alternatives'][0]['stage'] === 1, $fields);

    // Alle Vorschläge in einem Aufruf umstellen
    $bulk = call('movePartSearchBasketSuggested', ['ids' => [$lineId, 'x', 0, -4, 'abc']]);
    check('Vorschlag umstellen: ein Aufruf', $bulk['success'] && ($bulk['payload']['result']['moved'] ?? null) === 1 && $supplier($bulk['payload']['basket'], $idA) === null
          && ($supplier($bulk['payload']['basket'], $idB)['lines'][0]['id'] ?? 0) === $lineId, $bulk);
    $none = call('movePartSearchBasketSuggested', ['ids' => [$lineId]]);
    check('ohne Vorschlag bleibt die Zeile', $none['success'] && ($none['payload']['result']['moved'] ?? null) === 0, $none);
    check('ohne Zeilen: nichts umgestellt', (call('movePartSearchBasketSuggested', [])['payload']['result']['moved'] ?? null) === 0);
    try {
        call('movePartSearchBasketSuggested', ['ids' => range(1, 201)]);
        check('mehr als 200 Zeilen werden abgewiesen', false);
    } catch (ApiError $e) {
        check('mehr als 200 Zeilen werden abgewiesen', $e->getId() === 'PART_SEARCH_BASKET_TOO_MANY');
    }
    call('movePartSearchBasket', ['id' => $lineId, 'index' => 0]); // zurück zu A, wie vor dem Test

    check('Kalender mit Arbeitstagen', ($add['payload']['basket']['calendar']['today'] ?? '') === $today && count($add['payload']['basket']['calendar']['workdays'] ?? []) > 20);

    $get = call('getPartSearchBasket');
    check('Bestellkorb laden', $get['success'] && ($get['payload']['basket']['count'] ?? 0) >= 1 && $supplier($get['payload']['basket'], $idA) !== null);

    $move = call('movePartSearchBasket', ['id' => $lineId, 'index' => 0]);
    $moved = $supplier($move['payload']['basket'] ?? [], $idB)['lines'][0] ?? null;
    check('Ausweichen: Zeile liegt beim anderen Lieferanten, Preis 6,50 €', $move['success'] && $moved && (float)$moved['price'] === 6.5 && $supplier($move['payload']['basket'], $idA) === null, $move);
    check('Rückweg bleibt als Ausweichmöglichkeit', ($moved['alternatives'][0]['source_id'] ?? 0) === $idA, $moved);

    $numberBefore = $db->getOne('SELECT ponumber FROM defaults')['ponumber'];
    $order = call('orderPartSearchBasket', ['ids' => [$lineId]]);
    $po = (int)($order['payload']['result']['id'] ?? 0);
    check('Bestellen legt die Lieferantenbestellung an', $order['success'] && $po > 0 && ($order['payload']['result']['type'] ?? '') === 'purchase_order', $order);
    $head = $db->getOne("SELECT vendor_id, record_type, netamount, (SELECT count(*) FROM orderitems i WHERE i.trans_id = oe.id) AS n FROM oe WHERE id = :id", [':id' => $po]);
    check('Bestellung beim richtigen Lieferanten, netto 13,00 €', $head && (int)$head['vendor_id'] === (int)$vendors[1]['id'] && $head['record_type'] === 'purchase_order'
          && (float)$head['netamount'] === 13.0 && (int)$head['n'] === 1, $head);
    check('Korb ist leer, die Bestellung steht unter „zuletzt bestellt“', $supplier($order['payload']['basket'], $idB) === null
          && ($order['payload']['basket']['ordered'][0]['order_oe_id'] ?? 0) === $po, $order['payload']['basket']['ordered'] ?? null);
    $again = call('orderPartSearchBasket', ['ids' => [$lineId]]);
    check('zweites Bestellen wird abgewiesen, mit lesbarer Meldung', $again['success'] === false && $again['text'] === 'PART_SEARCH_BASKET'
          && $again['payload'] === 'Im Bestellkorb liegt dazu nichts mehr offen.', $again);

    $revert = call('revertPartSearchBasket', ['id' => $lineId]);
    check('Zurücknehmen löscht die Bestellung und legt die Zeile wieder in den Korb', $revert['success'] && ($revert['payload']['result']['deleted'] ?? false) === true
          && $supplier($revert['payload']['basket'], $idB) !== null && !$db->getOne('SELECT 1 AS x FROM oe WHERE id = :id', [':id' => $po]), $revert);
    check('Nummernkreis ist wieder frei', $db->getOne('SELECT ponumber FROM defaults')['ponumber'] === $numberBefore);

    $update = call('updatePartSearchBasket', ['id' => $lineId, 'qty' => 5, 'needed_date' => '']);
    $changed = $supplier($update['payload']['basket'] ?? [], $idB)['lines'][0] ?? null;
    check('Menge und Termin ändern', $update['success'] && $changed && (float)$changed['qty'] === 5.0 && $changed['needed_date'] === null, $update);
    $delete = call('deletePartSearchBasket', ['id' => $lineId]);
    check('Zeile entfernen', $delete['success'] && $supplier($delete['payload']['basket'], $idB) === null, $delete);
    $gone = call('updatePartSearchBasket', ['id' => $lineId, 'qty' => 1]);
    check('entfernte Zeile: lesbare Meldung', $gone['success'] === false && $gone['payload'] === 'Die Zeile liegt nicht mehr offen im Bestellkorb.', $gone);
    $empty = call('addPartSearchBasket', ['supplier' => 'Shop', 'number' => '']);
    check('ohne Teilenummer: lesbare Meldung', $empty['success'] === false && $empty['payload'] === 'Ohne Teilenummer lässt sich nichts bestellen.', $empty);

    // Meldung der Datenbank aus dem Fehlertext des Servers, unabhängig von dessen Sprache (ERROR, FEHLER, …)
    check('Meldung hinter dem englischen Präfix, ohne CONTEXT', partSearchBasketDbMessage("ERROR:  Die Zeile liegt nicht mehr offen.\nCONTEXT: PL/pgSQL function x() line 3 at RAISE") === 'Die Zeile liegt nicht mehr offen.');
    check('Meldung hinter dem deutschen Präfix, ohne KONTEXT', partSearchBasketDbMessage("FEHLER:  Die Zeile liegt nicht mehr offen.\nKONTEXT: PL/pgSQL-Funktion x() Zeile 3 bei RAISE") === 'Die Zeile liegt nicht mehr offen.');
    check('Meldung mit Doppelpunkt im Text und Windows-Zeilenende', partSearchBasketDbMessage("FEHLER:  Bei Q1: Menge 0.\r\nKONTEXT: x") === 'Bei Q1: Menge 0.');
    check('Meldung ohne weitere Zeilen', partSearchBasketDbMessage('ERROR:  Nur eine Zeile.') === 'Nur eine Zeile.');
    check('ohne erkennbaren Präfix: keine Meldung', partSearchBasketDbMessage('') === null && partSearchBasketDbMessage('irgendein Text ohne Doppelpunkt') === null
          && partSearchBasketDbMessage('Dieser Präfix ist viel zu lang für eine Meldungsart: Text') === null);
    check('Quelle aus der Anfrage: null, Zahl, Text, Unsinn', partSearchBasketSourceId(null) === null && partSearchBasketSourceId(7) === 7 && partSearchBasketSourceId('7') === 7
          && partSearchBasketSourceId('abc') === 0 && partSearchBasketSourceId(-3) === 0 && partSearchBasketSourceId(2.5) === 0 && partSearchBasketSourceId([1]) === 0);

    // Umstellen über die Server-Aktionen: wiederholungssicher (Quelle und Nummer der Zeile werden mitgeschickt)
    $addM = call('addPartSearchBasket', ['source_id' => $idA, 'number' => $number.'-M', 'qty' => 1, 'price' => 5,
        'alternatives' => [['source_id' => $idB, 'supplier' => 'B', 'number' => $number.'-Mb', 'price' => 4, 'url' => 'javascript:alert(1)', 'tiers' => [['days' => 0]]]]]);
    $mid = (int)($addM['payload']['result']['id'] ?? 0);
    $altUrl = json_decode($db->getOne('SELECT alternatives FROM part_search_basket_lxcars WHERE id = :id', [':id' => $mid])['alternatives'] ?? '[]', true);
    check('Adresse ohne http(s) der Ausweichmöglichkeit wird nicht gespeichert', $mid > 0 && !array_key_exists('url', $altUrl[0] ?? ['url' => 1]), $altUrl);
    $wrong = call('movePartSearchBasket', ['id' => $mid, 'index' => 0, 'from_number' => $number.'-M', 'from_source_id' => $idB]);
    check('Umstellen mit falscher Quelle: nichts, moved false', $wrong['success'] && ($wrong['payload']['result']['moved'] ?? null) === false
          && $supplier($wrong['payload']['basket'], $idA) !== null, $wrong);
    $stale = call('movePartSearchBasket', ['id' => $mid, 'index' => 0, 'from_number' => $number.'-M', 'from_source_id' => 'abc']);
    check('Umstellen mit unsinniger Quelle: nichts', ($stale['payload']['result']['moved'] ?? null) === false, $stale);
    $first = call('movePartSearchBasket', ['id' => $mid, 'index' => 0, 'from_number' => $number.'-M', 'from_source_id' => $idA]);
    check('Umstellen mit passender Quelle und Nummer: umgestellt, moved true', ($first['payload']['result']['moved'] ?? null) === true
          && ($supplier($first['payload']['basket'], $idB)['lines'][0]['id'] ?? 0) === $mid, $first);
    $second = call('movePartSearchBasket', ['id' => $mid, 'index' => 0, 'from_number' => $number.'-M', 'from_source_id' => $idA]);
    check('derselbe Aufruf noch einmal (Doppelklick): moved false, Zeile bleibt bei B', ($second['payload']['result']['moved'] ?? null) === false
          && ($supplier($second['payload']['basket'], $idB)['lines'][0]['id'] ?? 0) === $mid && $supplier($second['payload']['basket'], $idA) === null, $second);
    $legacy = call('movePartSearchBasket', ['id' => $mid, 'index' => 0]);
    check('ältere Oberfläche (ohne from_number): wie bisher umgestellt, moved true', ($legacy['payload']['result']['moved'] ?? null) === true
          && ($supplier($legacy['payload']['basket'], $idA)['lines'][0]['id'] ?? 0) === $mid, $legacy);
    $sugWrong = call('movePartSearchBasketSuggested', ['ids' => [$mid], 'from_source_id' => $idB]);
    check('Vorschlag mit falscher Ausgangsquelle: nichts umgestellt', ($sugWrong['payload']['result']['moved'] ?? null) === 0, $sugWrong);
    $sugTo = call('movePartSearchBasketSuggested', ['ids' => [$mid], 'from_source_id' => $idA, 'to_source_id' => 999999999]);
    check('Vorschlag mit fremder Zielquelle: nichts umgestellt', ($sugTo['payload']['result']['moved'] ?? null) === 0, $sugTo);
    $sug = call('movePartSearchBasketSuggested', ['ids' => [$mid], 'from_source_id' => $idA, 'to_source_id' => $idB]);
    check('Vorschlag mit passender Quelle und Ziel: umgestellt', ($sug['payload']['result']['moved'] ?? null) === 1 && $supplier($sug['payload']['basket'], $idA) === null, $sug);
    $sugAgain = call('movePartSearchBasketSuggested', ['ids' => [$mid], 'from_source_id' => $idA, 'to_source_id' => $idB]);
    check('derselbe Aufruf noch einmal: moved 0', ($sugAgain['payload']['result']['moved'] ?? null) === 0, $sugAgain);
    call('deletePartSearchBasket', ['id' => $mid]);

    // Steuerzeichen: das NUL-Zeichen kann die Datenbank nicht speichern, es wird an einer Stelle entfernt (auch geschachtelt)
    check('Steuerzeichen werden entfernt, Tabulator und Zeilenwechsel bleiben', partSearchBasketClean("a\0b\x01c\x1fd\x7fe\tf\ng\rh") === "abcde\tf\ng\rh"
          && partSearchBasketClean(["x\0" => ["y\0z", 5, null, true, 1.5, ["tiefer\0"]]]) === ['x' => ['yz', 5, null, true, 1.5, ['tiefer']]] && partSearchBasketClean("äöü ß €\0") === 'äöü ß €');
    $nul = call('addPartSearchBasket', ['source_id' => $idA, 'number' => $number."-N\0x", 'brand' => "M\0ANN", 'description' => "Öl\0filter", 'qty' => 1, 'price' => 1, 'url' => "https://a.example.com/p\0q",
        'tiers' => [['days' => 0]], 'alternatives' => [['source_id' => $idB, 'supplier' => "B\0", 'number' => $number."-Nb\0", 'price' => 2, 'url' => "https://b.example.com/\0x", 'tiers' => [['days' => 0]]]]]);
    $nid = (int)($nul['payload']['result']['id'] ?? 0);
    $nrow = $db->getOne('SELECT number, brand, description, url, alternatives FROM part_search_basket_lxcars WHERE id = :id', [':id' => $nid]);
    $nalt = json_decode($nrow['alternatives'] ?? '[]', true);
    check('NUL-Zeichen in allen Texten (auch in Alternativen): gespeichert ohne das Zeichen, keine rohe Datenbankmeldung',
          $nul['success'] && $nid > 0 && $nrow['number'] === $number.'-Nx' && $nrow['brand'] === 'MANN' && $nrow['description'] === 'Ölfilter' && $nrow['url'] === 'https://a.example.com/pq'
          && ($nalt[0]['number'] ?? '') === $number.'-Nb' && ($nalt[0]['url'] ?? '') === 'https://b.example.com/x' && ($nalt[0]['supplier'] ?? '') === 'B', [$nul, $nrow]);
    $nulUpd = call('updatePartSearchBasket', ['id' => $nid, 'qty' => "2\0", 'needed_date' => "2031-06-10\0"]);
    check('NUL-Zeichen beim Ändern: entfernt', $nulUpd['success'] && (float)$db->getOne('SELECT qty FROM part_search_basket_lxcars WHERE id = :id', [':id' => $nid])['qty'] === 2.0, $nulUpd);
    $nulEmpty = call('addPartSearchBasket', ['source_id' => $idA, 'number' => "\0\0", 'qty' => 1]);
    check('Nummer nur aus NUL-Zeichen: wie leer', $nulEmpty['success'] === false && $nulEmpty['payload'] === 'Ohne Teilenummer lässt sich nichts bestellen.', $nulEmpty);
    call('deletePartSearchBasket', ['id' => $nid]);

    // Adressen und Mengen über die Server-Aktionen (die Datenbank prüft, korb.sql zeigt die Einzelfälle)
    $adr = call('addPartSearchBasket', ['source_id' => $idA, 'number' => $number.'-U', 'qty' => '1,5', 'price' => '2,5', 'url' => 'https://a.example.com/'.str_repeat('a', 1000),
        'alternatives' => [['source_id' => $idB, 'number' => $number.'-Ub', 'price' => 1, 'url' => "https://b.example.com/x\r\nX: y"], ['source_id' => $idB, 'number' => $number.'-Uc', 'price' => 1, 'url' => 'https://']]]);
    $aid = (int)($adr['payload']['result']['id'] ?? 0);
    $arow = $db->getOne('SELECT qty, price, url, alternatives FROM part_search_basket_lxcars WHERE id = :id', [':id' => $aid]);
    $aalt = json_decode($arow['alternatives'] ?? '[]', true);
    check('zu lange oder unsaubere Adresse wird nicht gespeichert, Komma bei Menge und Preis', $adr['success'] && $arow['url'] === null && !array_key_exists('url', $aalt[0] ?? ['url' => 1])
          && !array_key_exists('url', $aalt[1] ?? ['url' => 1]) && (float)$arow['qty'] === 1.5 && (float)$arow['price'] === 2.5, [$adr, $arow]);
    $badQty = call('updatePartSearchBasket', ['id' => $aid, 'qty' => 'viel']);
    check('unlesbare Menge: lesbare Meldung', $badQty['success'] === false && $badQty['payload'] === 'Die Menge ist ungültig.', $badQty);
    $badQtyAdd = call('addPartSearchBasket', ['source_id' => $idA, 'number' => $number.'-V', 'qty' => ['x']]);
    check('unlesbare Menge beim Hineinlegen: lesbare Meldung', $badQtyAdd['success'] === false && $badQtyAdd['payload'] === 'Die Menge ist ungültig.', $badQtyAdd);
    $okQty = call('updatePartSearchBasket', ['id' => $aid, 'qty' => 3]);
    check('Zahl wie bisher', $okQty['success'] && (float)$db->getOne('SELECT qty FROM part_search_basket_lxcars WHERE id = :id', [':id' => $aid])['qty'] === 3.0, $okQty);
    call('deletePartSearchBasket', ['id' => $aid]);

    // Verklemmung und Sperrzeit: eine lesbare Meldung ohne SQL-Text (die Aktion wird dafür in dieser Transaktion durch eine ersetzt, die den Fehler wirft)
    $pdo->exec('SAVEPOINT ersatz');
    foreach (['40P01' => 'deadlock detected', '55P03' => 'canceling statement due to lock timeout'] as $state => $raw) {
        $db->execute("CREATE OR REPLACE FUNCTION part_search_basket_act_lxcars(p_action text, p_data jsonb, p_employee_id integer) RETURNS jsonb LANGUAGE plpgsql AS \$\$
                      BEGIN RAISE EXCEPTION '$raw' USING ERRCODE = '$state', DETAIL = 'Process 1 waits for ShareLock on transaction 2'; END; \$\$");
        $lock = call('deletePartSearchBasket', ['id' => 1]);
        check("SQLSTATE $state: lesbare Meldung, kein SQL-Text", $lock['success'] === false && $lock['text'] === 'PART_SEARCH_BASKET'
              && $lock['payload'] === 'Der Bestellkorb wurde gerade von jemand anderem geändert. Bitte noch einmal versuchen.', $lock);
    }
    $db->execute("CREATE OR REPLACE FUNCTION part_search_basket_act_lxcars(p_action text, p_data jsonb, p_employee_id integer) RETURNS jsonb LANGUAGE plpgsql AS \$\$
                  BEGIN PERFORM 1/0; RETURN NULL; END; \$\$");
    $other = null;
    try { call('deletePartSearchBasket', ['id' => 1]); } catch (PDOException $e) { $other = $e; }
    check('andere Datenbankfehler gehen weiter wie bisher (nicht verschluckt)', $other !== null && ($other->errorInfo[0] ?? '') === '22012', $other ? $other->getMessage() : 'kein Fehler');
    $pdo->exec('ROLLBACK TO SAVEPOINT ersatz');   // die echte Funktion gilt wieder

    // Menge und Datum beim Ändern
    $addQ = call('addPartSearchBasket', ['source_id' => $idA, 'number' => $number.'-Z', 'qty' => 0.0000001, 'price' => 5, 'needed_date' => '2031-06-10']);
    $qid = (int)($addQ['payload']['result']['id'] ?? 0);
    $q = fn() => $db->getOne('SELECT qty, needed_date FROM part_search_basket_lxcars WHERE id = :id', [':id' => $qid]);
    check('Menge, die gerundet 0 ergäbe: 1 (json_encode liefert 1.0e-7)', $addQ['success'] && (float)$q()['qty'] === 1.0, $q());
    $badDate = call('updatePartSearchBasket', ['id' => $qid, 'needed_date' => '2031-02-30']);
    check('ungültiges Datum beim Ändern: lesbare Meldung, Termin bleibt', $badDate['success'] === false && $badDate['payload'] === 'Das Datum ist ungültig.' && $q()['needed_date'] === '2031-06-10', $badDate);
    $clear = call('updatePartSearchBasket', ['id' => $qid, 'needed_date' => '']);
    check('leeres Datum löscht den Termin weiterhin', $clear['success'] && $q()['needed_date'] === null, $clear);
    call('deletePartSearchBasket', ['id' => $qid]);
} catch (Throwable $e) {
    $failed++;
    echo '  FEHLER Abbruch: '.$e->getMessage().' ('.basename($e->getFile()).':'.$e->getLine().")\n";
} finally {
    $pdo->rollBack();
}

// ── Zwei Sitzungen gleichzeitig (festgeschriebene Testdaten, am Ende in jedem Fall abgeräumt) ──
// Zwei psql-Prozesse laufen wirklich gleichzeitig: Sitzung 1 hält ihre Transaktion offen (pg_sleep), Sitzung 2 startet in der Zwischenzeit
// und muss an der Sperre warten. Dass sie gewartet hat, belegen die Zeitstempel (Ende von 2 nach dem Commit von 1).
echo "\nZwei gleichzeitige Sitzungen\n";
const KT = 'ZZKORB3';   // Kennzeichen aller Testdaten dieses Abschnitts
$psql = function (string $sql) use ($host, $port, $user, $password, $database) {
    $proc = proc_open(['psql', '-X', '-q', '-A', '-t', '-h', $host, '-p', $port, '-U', $user, '-d', $database, '-f', '-'],
                      [0 => ['pipe', 'r'], 1 => ['pipe', 'w'], 2 => ['pipe', 'w']], $pipes, null, ['PGPASSWORD' => $password, 'PATH' => getenv('PATH'), 'HOME' => getenv('HOME'), 'LC_MESSAGES' => 'C', 'PGOPTIONS' => (string)getenv('PGOPTIONS')]);
    if (!is_resource($proc)) throw new RuntimeException('psql lässt sich nicht starten');
    fwrite($pipes[0], $sql); fclose($pipes[0]);
    return [$proc, $pipes];
};
$finish = function (array $session): array {
    [$proc, $pipes] = $session;
    $out = stream_get_contents($pipes[1]); $err = stream_get_contents($pipes[2]);
    fclose($pipes[1]); fclose($pipes[2]); proc_close($proc);
    return [$out, $err];
};
$stamp = "SELECT '%s|' || extract(epoch from clock_timestamp());\n";
/** Zwei Sitzungen: 1 führt $first aus und hält $hold Sekunden, 2 startet nach $delay Sekunden mit $second. Liefert [Ausgabe 1, Fehler 1, Ausgabe 2, Fehler 2, Zeiten] */
$race = function (string $first, string $second, float $hold = 2.5, float $delay = 0.8) use ($psql, $finish, $stamp): array {
    $s1 = $psql("BEGIN;\n$first\nSELECT pg_sleep($hold);\nCOMMIT;\n".sprintf($stamp, 'T1commit'));
    usleep((int)($delay * 1e6));
    $s2 = $psql(sprintf($stamp, 'T2start').$second."\n".sprintf($stamp, 'T2end'));
    [$o1, $e1] = $finish($s1); [$o2, $e2] = $finish($s2);
    preg_match_all('/^(T\w+)\|([\d.]+)$/m', $o1.$o2, $m);
    $t = array_combine($m[1], array_map('floatval', $m[2]));
    return [$o1, $e1, $o2, $e2, $t];
};
$waited = fn(array $t) => isset($t['T1commit'], $t['T2start'], $t['T2end']) && $t['T2start'] < $t['T1commit'] && $t['T2end'] >= $t['T1commit'] - 0.05;
/** Beleg samt Positionen, Verknüpfungen, Terminen und Teileanfragen ausdrücklich löschen (nicht auf Kaskaden und Auslöser verlassen) */
function dropOe(PDO $pdo, int $id, bool $basket = true): void {
    $items = '(SELECT i.id FROM orderitems i WHERE i.trans_id = '.$id.')';
    if ($basket) $pdo->exec("DELETE FROM part_search_basket_lxcars WHERE oe_id = $id OR order_oe_id = $id OR orderitem_id IN $items");
    $pdo->exec("DELETE FROM oe_parts_requests_lxcars WHERE oe_id = $id OR orderitem_id IN $items");
    $pdo->exec("DELETE FROM record_links WHERE (from_table = 'oe' AND from_id = $id) OR (to_table = 'oe' AND to_id = $id)
                   OR (from_table = 'orderitems' AND from_id IN $items) OR (to_table = 'orderitems' AND to_id IN $items)");
    $pdo->exec("DELETE FROM calendar_events WHERE order_id = $id");
    $pdo->exec("DELETE FROM orderitems WHERE trans_id = $id");
    $pdo->exec("DELETE FROM oe WHERE id = $id");
}
$pdo2 = new PDO("pgsql:host=$host;port=$port;dbname=$database", $user, $password, [PDO::ATTR_ERRMODE => PDO::ERRMODE_EXCEPTION]);
$ponumberBefore = $pdo2->query('SELECT ponumber FROM defaults')->fetchColumn();
$cleanup = function () use ($pdo2, $ponumberBefore): void {
    $kt = KT.'%';
    $pdo2->prepare("DELETE FROM part_search_basket_lxcars WHERE number LIKE :k OR supplier LIKE :k OR source_id IN (SELECT id FROM part_search_sources_lxcars WHERE name LIKE :k)")->execute([':k' => $kt]);
    // Bestellungen, die ein Lauf angelegt hat (Lieferantenbestellung mit Bemerkung ZZKORB3), samt Artikelzuordnung beim Lieferanten
    $pos = $pdo2->query("SELECT id FROM oe WHERE ordnumber LIKE 'ZZKORB3%' OR notes = 'ZZKORB3' OR intnotes = 'ZZKORB3'")->fetchAll(PDO::FETCH_COLUMN);
    foreach ($pos as $po) {
        dropOe($pdo2, (int)$po);
    }
    $pdo2->exec("DELETE FROM makemodel WHERE model LIKE 'ZZKORB3%'");
    $pdo2->exec("DELETE FROM part_search_sources_lxcars WHERE name LIKE 'ZZKORB3%'");
    $pdo2->prepare('UPDATE defaults SET ponumber = :p')->execute([':p' => $ponumberBefore]);
};
$residue = function () use ($pdo2): array {
    $q = fn(string $sql) => (int)$pdo2->query($sql)->fetchColumn();
    return ['korb' => $q("SELECT count(*) FROM part_search_basket_lxcars WHERE number LIKE 'ZZKORB3%' OR supplier LIKE 'ZZKORB3%'"),
            'quellen' => $q("SELECT count(*) FROM part_search_sources_lxcars WHERE name LIKE 'ZZKORB3%'"),
            'auftraege' => $q("SELECT count(*) FROM oe WHERE ordnumber LIKE 'ZZKORB3%' OR notes = 'ZZKORB3' OR intnotes = 'ZZKORB3'"),
            'artikel' => $q("SELECT count(*) FROM makemodel WHERE model LIKE 'ZZKORB3%'")];
};
$cleanup();   // Reste eines abgebrochenen früheren Laufs
$rowsBefore = [
    'korb' => (int)$pdo2->query('SELECT count(*) FROM part_search_basket_lxcars')->fetchColumn(),
    'quellen' => (int)$pdo2->query('SELECT count(*) FROM part_search_sources_lxcars')->fetchColumn(),
    'oe' => (int)$pdo2->query('SELECT count(*) FROM oe')->fetchColumn(),
    'orderitems' => (int)$pdo2->query('SELECT count(*) FROM orderitems')->fetchColumn(),
    'makemodel' => (int)$pdo2->query('SELECT count(*) FROM makemodel')->fetchColumn(),
    'record_links' => (int)$pdo2->query('SELECT count(*) FROM record_links')->fetchColumn(),
    'anfragen' => (int)$pdo2->query('SELECT count(*) FROM oe_parts_requests_lxcars')->fetchColumn(),
    'ponumber' => $ponumberBefore,
];
try {
    $emp = (int)$pdo2->query('SELECT id FROM employee ORDER BY id LIMIT 1')->fetchColumn();
    $vend = $pdo2->query("SELECT v.id FROM vendor v WHERE NOT COALESCE(v.obsolete, FALSE) AND NOT EXISTS (SELECT 1 FROM part_search_sources_lxcars s WHERE s.vendor_id = v.id) ORDER BY v.id LIMIT 2")->fetchAll(PDO::FETCH_COLUMN);
    $part = $pdo2->query("SELECT p.id FROM parts p WHERE p.part_type = 'part' AND NOT COALESCE(p.obsolete, FALSE) AND p.buchungsgruppen_id IS NOT NULL
                           AND NOT EXISTS (SELECT 1 FROM makemodel m WHERE m.parts_id = p.id) ORDER BY p.id DESC LIMIT 1")->fetchColumn();
    $cust = $pdo2->query('SELECT id FROM customer WHERE NOT COALESCE(obsolete, FALSE) ORDER BY id LIMIT 1')->fetchColumn();
    if (count($vend) < 2 || !$part || !$cust || !$emp) throw new RuntimeException('Es braucht zwei Lieferanten ohne Onlinesuche, einen Artikel ohne Lieferantenzuordnung, einen Kunden und einen Mitarbeiter.');
    $one = fn(string $sql, array $p = []) => (function () use ($pdo2, $sql, $p) { $st = $pdo2->prepare($sql); $st->execute($p); return $st->fetchColumn(); })();
    $srcA = (int)$one("INSERT INTO part_search_sources_lxcars (name, vendor_id, stage, active, url, priority, delivery_days) VALUES ('ZZKORB3-A', :v, 1, TRUE, 'https://a.invalid', 1, 0) RETURNING id", [':v' => $vend[0]]);
    $srcB = (int)$one("INSERT INTO part_search_sources_lxcars (name, vendor_id, stage, active, url, priority, delivery_days) VALUES ('ZZKORB3-B', :v, 1, TRUE, 'https://b.invalid', 2, 0) RETURNING id", [':v' => $vend[1]]);
    // C hat einen Mindestbestellwert, den die Zeilen nicht erreichen: so haben sie einen Vorschlag (Umzug zu B)
    $srcC = (int)$one("INSERT INTO part_search_sources_lxcars (name, stage, active, url, priority, min_order) VALUES ('ZZKORB3-C', 1, TRUE, 'https://c.invalid', 0, 100) RETURNING id");
    $so = (int)$one("INSERT INTO oe (ordnumber, transdate, customer_id, taxzone_id, currency_id, record_type) VALUES ('ZZKORB3-AUF', CURRENT_DATE, :c, (SELECT taxzone_id FROM customer WHERE id = :c), (SELECT currency_id FROM defaults), 'sales_order') RETURNING id", [':c' => $cust]);
    $item = (int)$one("INSERT INTO orderitems (trans_id, parts_id, position, description, qty, sellprice, discount, unit) SELECT :o, p.id, 1, p.description, 1, 10, 0, p.unit FROM parts p WHERE p.id = :p RETURNING id", [':o' => $so, ':p' => $part]);
    $act = fn(string $action, array $data) => "SELECT 'R|' || (part_search_basket_act_lxcars('$action', '".str_replace("'", "''", json_encode($data))."'::jsonb, $emp)->'result')::text;";
    $result = fn(string $out) => preg_match('/^R\|(.*)$/m', $out, $m) ? json_decode($m[1], true) : null;
    $addLine = fn(string $number, int $source, ?int $alt = null, ?int $itemId = null, ?int $partId = null) => (int)$one(
        'SELECT part_search_basket_add_lxcars(CAST(:l AS jsonb), :e)',
        [':l' => json_encode(['source_id' => $source, 'number' => $number, 'qty' => 1, 'price' => 20, 'orderitem_id' => $itemId, 'parts_id' => $partId, 'tiers' => [['days' => 0]],
                              'alternatives' => $alt ? [['source_id' => $alt, 'supplier' => 'ZZKORB3-alt', 'number' => $number.'b', 'price' => 9, 'tiers' => [['days' => 0]]]] : []]), ':e' => $emp]);
    $lineOf = fn(int $id) => (function () use ($pdo2, $id) { $st = $pdo2->prepare('SELECT source_id, number, price FROM part_search_basket_lxcars WHERE id = :id'); $st->execute([':id' => $id]); return $st->fetch(PDO::FETCH_ASSOC); })();

    // K-1: zwei gleichzeitige „In den Korb“ für dieselbe Auftragsposition hinterlassen genau eine offene Zeile
    $addJson = ['source_id' => $srcA, 'number' => KT.'-K1', 'qty' => 1, 'price' => 20, 'orderitem_id' => $item, 'oe_id' => $so, 'parts_id' => (int)$part, 'tiers' => [['days' => 0]]];
    [$o1, $e1, $o2, $e2, $t] = $race($act('add', $addJson), $act('add', $addJson));
    $open = (int)$one('SELECT count(*) FROM part_search_basket_lxcars WHERE orderitem_id = :i', [':i' => $item]);
    check('gleichzeitig dieselbe Auftragsposition in den Korb: genau eine offene Zeile', $open === 1 && $result($o1) && $result($o2) && $e1.$e2 === '', [$open, $o1, $o2, $e1, $e2]);
    check('  (die zweite Sitzung hat an der Sperre gewartet)', $waited($t), $t);
    check('  (die Zeile der ersten wurde ersetzt)', ($result($o1)['id'] ?? 0) !== ($result($o2)['id'] ?? 0) && (int)$one('SELECT id FROM part_search_basket_lxcars WHERE orderitem_id = :i', [':i' => $item]) === ($result($o2)['id'] ?? -1), [$o1, $o2]);
    $pdo2->exec('DELETE FROM part_search_basket_lxcars WHERE orderitem_id = '.$item);

    // K-2: zwei gleichzeitige „Alle umstellen“ mit from_source_id: die erste stellt zwei Zeilen um, die zweite keine
    $s1 = $addLine(KT.'-S1', $srcC, $srcB); $s2 = $addLine(KT.'-S2', $srcC, $srcB);
    $sug = $act('move_suggested', ['ids' => [$s1, $s2], 'from_source_id' => $srcC]);
    [$o1, $e1, $o2, $e2, $t] = $race($sug, $sug);
    check('gleichzeitig alle umstellen (from_source_id): erste moved 2, zweite moved 0', ($result($o1)['moved'] ?? null) === 2 && ($result($o2)['moved'] ?? null) === 0 && $e1.$e2 === '', [$o1, $o2, $e1, $e2]);
    check('  (die Zeilen liegen beim neuen Lieferanten)', (int)$lineOf($s1)['source_id'] === $srcB && (int)$lineOf($s2)['source_id'] === $srcB, [$lineOf($s1), $lineOf($s2)]);
    check('  (die zweite Sitzung hat an der Sperre gewartet)', $waited($t), $t);
    $pdo2->exec("DELETE FROM part_search_basket_lxcars WHERE number LIKE 'ZZKORB3%'");

    // K-2: zwei gleichzeitige Umstellungen einer Zeile mit from_number: die zweite stellt nicht zurück
    $m1 = $addLine(KT.'-M1', $srcA, $srcB);
    $mv = $act('move', ['id' => $m1, 'index' => 0, 'from_number' => KT.'-M1', 'from_source_id' => $srcA]);
    [$o1, $e1, $o2, $e2, $t] = $race($mv, $mv);
    check('gleichzeitig dieselbe Zeile umstellen (from_number): erste moved true, zweite moved false', ($result($o1)['moved'] ?? null) === true && ($result($o2)['moved'] ?? null) === false && $e1.$e2 === '', [$o1, $o2, $e1, $e2]);
    check('  (die Zeile liegt beim neuen Lieferanten, nicht wieder beim alten)', (int)$lineOf($m1)['source_id'] === $srcB && $lineOf($m1)['number'] === KT.'-M1b', $lineOf($m1));
    check('  (die zweite Sitzung hat an der Sperre gewartet)', $waited($t), $t);
    $pdo2->exec("DELETE FROM part_search_basket_lxcars WHERE number LIKE 'ZZKORB3%'");

    // K-3: Umstellen gleichzeitig mit dem Bestellen: die bestellte Zeile bleibt unverändert, Meldung statt stillem Umstellen
    $b1 = $addLine(KT.'-B1', $srcA, $srcB, null, (int)$part);
    [$o1, $e1, $o2, $e2, $t] = $race($act('order', ['ids' => [$b1]]), $act('move', ['id' => $b1, 'index' => 0]), 3.0, 1.0);
    $po = (int)$one('SELECT order_oe_id FROM part_search_basket_lxcars WHERE id = :i', [':i' => $b1]);
    $pdo2->prepare("UPDATE oe SET intnotes = 'ZZKORB3' WHERE id = :id")->execute([':id' => $po]);   // zum Abräumen markieren (auch wenn eine Prüfung scheitert)
    $after = $lineOf($b1);
    check('gleichzeitig bestellen und umstellen: Umstellen meldet „nicht mehr offen“', str_contains($e2.$o2, 'Die Zeile liegt nicht mehr offen im Bestellkorb.') && $result($o2) === null, [$o2, $e2]);
    check('  (die bestellte Zeile liegt unverändert beim bestellten Lieferanten, Preis 20)', $po > 0 && (int)$after['source_id'] === $srcA && (float)$after['price'] === 20.0 && $after['number'] === KT.'-B1', [$po, $after]);
    check('  (die Bestellung steht beim Lieferanten der Zeile)', $po > 0 && (int)$one('SELECT vendor_id FROM oe WHERE id = :i', [':i' => $po]) === (int)$vend[0], $po);
    check('  (die zweite Sitzung hat an der Sperre gewartet)', $waited($t), $t);

    // Bestellungen dieses Abschnitts zum Abräumen markieren und wieder löschen (die Nummer geht auf den Stand vor dem Abschnitt zurück)
    $markOrders = function () use ($pdo2, $vend, $ponumberBefore): void {
        $st = $pdo2->prepare("UPDATE oe SET intnotes = 'ZZKORB3' WHERE record_type = 'purchase_order' AND ordnumber ~ '^[0-9]+$' AND CAST(ordnumber AS bigint) > :p
                                AND vendor_id IN (:a, :b) AND intnotes IS DISTINCT FROM 'ZZKORB3'");
        $st->execute([':p' => (int)$ponumberBefore, ':a' => $vend[0], ':b' => $vend[1]]);
    };
    $dropOrders = function () use ($pdo2, $markOrders, $ponumberBefore): void {
        $markOrders();
        $pdo2->exec("DELETE FROM part_search_basket_lxcars WHERE number LIKE 'ZZKORB3%'");
        foreach ($pdo2->query("SELECT id FROM oe WHERE intnotes = 'ZZKORB3'")->fetchAll(PDO::FETCH_COLUMN) as $po) {
            dropOe($pdo2, (int)$po);
        }
        $pdo2->exec("DELETE FROM makemodel WHERE model LIKE 'ZZKORB3%'");
        $pdo2->exec("DELETE FROM oe_parts_requests_lxcars WHERE orderitem_id IN (SELECT id FROM orderitems WHERE description LIKE 'ZZKORB3%')");
        $pdo2->prepare('UPDATE defaults SET ponumber = :p')->execute([':p' => $ponumberBefore]);
    };
    $state = fn(int $id) => (function () use ($pdo2, $id) { $st = $pdo2->prepare('SELECT qty, needed_date, ordered_at IS NOT NULL AS ordered, order_oe_id FROM part_search_basket_lxcars WHERE id = :id'); $st->execute([':id' => $id]); return $st->fetch(PDO::FETCH_ASSOC); })();

    // K-4: Bestellen gleichzeitig mit Entfernen, Ändern, Ersetzen: die bestellte Zeile bleibt unverändert (die Bestellung wäre sonst ohne Korbzeile)
    $d1 = $addLine(KT.'-D1', $srcA, $srcB, null, (int)$part);
    [$o1, $e1, $o2, $e2, $t] = $race($act('order', ['ids' => [$d1]]), $act('delete', ['id' => $d1]), 3.0, 1.0);
    $st = $state($d1);
    $markOrders();
    check('gleichzeitig bestellen und entfernen: die bestellte Zeile bleibt, die Bestellung steht', $st && $st['ordered'] && (int)$st['order_oe_id'] > 0 && $result($o1)['lines'] === 1 && $e1.$e2 === '', [$st, $o1, $o2, $e1, $e2]);
    check('  (die zweite Sitzung hat an der Sperre gewartet)', $waited($t), $t);
    $dropOrders();

    $d2 = $addLine(KT.'-D2', $srcA, $srcB, null, (int)$part);
    [$o1, $e1, $o2, $e2, $t] = $race($act('order', ['ids' => [$d2]]), $act('update', ['id' => $d2, 'qty' => 7]), 3.0, 1.0);
    $st = $state($d2);
    check('gleichzeitig bestellen und Menge ändern: Menge bleibt, Änderung abgewiesen', $st && $st['ordered'] && (float)$st['qty'] === 1.0 && str_contains($e2, 'Die Zeile liegt nicht mehr offen im Bestellkorb.') && $e1 === '', [$st, $o1, $o2, $e1, $e2]);
    [$ro, $re] = $finish($psql($act('revert', ['id' => $d2])));
    check('  (die Bestellung lässt sich danach zurücknehmen: Menge der Zeile und der Bestellung stimmen)', ($result($ro)['deleted'] ?? null) === true && $re === '', [$ro, $re]);
    $markOrders();
    check('  (die zweite Sitzung hat an der Sperre gewartet)', $waited($t), $t);
    $dropOrders();

    $d3 = $addLine(KT.'-D3', $srcA, $srcB, null, (int)$part);
    [$o1, $e1, $o2, $e2, $t] = $race($act('order', ['ids' => [$d3]]), $act('update', ['id' => $d3, 'needed_date' => '2031-06-10']), 3.0, 1.0);
    $st = $state($d3);
    $markOrders();
    check('gleichzeitig bestellen und „gebraucht bis“ ändern: Termin bleibt leer', $st && $st['ordered'] && $st['needed_date'] === null && str_contains($e2, 'nicht mehr offen'), [$st, $o2, $e2]);
    $dropOrders();

    // Ersetzen (erneutes „In den Korb“ für dieselbe Position) gleichzeitig mit dem Bestellen: die bestellte Zeile bleibt, die neue kommt dazu
    $d4 = $addLine(KT.'-D4', $srcA, $srcB, $item, (int)$part);
    $addAgain = ['source_id' => $srcA, 'number' => KT.'-D4n', 'qty' => 1, 'price' => 20, 'orderitem_id' => $item, 'oe_id' => $so, 'parts_id' => (int)$part, 'tiers' => [['days' => 0]]];
    [$o1, $e1, $o2, $e2, $t] = $race($act('order', ['ids' => [$d4]]), "SELECT 'A|' || part_search_basket_add_lxcars('".str_replace("'", "''", json_encode($addAgain))."'::jsonb, $emp);", 3.0, 1.0);
    $markOrders();
    $rows = $pdo2->query('SELECT id, number, ordered_at IS NOT NULL AS ordered FROM part_search_basket_lxcars WHERE orderitem_id = '.$item.' ORDER BY id')->fetchAll(PDO::FETCH_ASSOC);
    check('gleichzeitig bestellen und ersetzen: die bestellte Zeile bleibt, die neue liegt offen daneben', count($rows) === 2 && $rows[0]['number'] === KT.'-D4' && $rows[0]['ordered']
          && $rows[1]['number'] === KT.'-D4n' && !$rows[1]['ordered'] && $e1.$e2 === '', [$rows, $o1, $o2, $e1, $e2]);
    check('  (die zweite Sitzung hat an der Sperre gewartet)', $waited($t), $t);
    // …und die neue Zeile lässt sich bestellen, ohne dass die Position doppelt bestellt aussieht
    [$o3, $e3] = $finish($psql($act('order', ['ids' => [(int)$rows[1]['id']]])));
    $markOrders();
    check('  (die neue Zeile lässt sich bestellen: zwei Bestellungen, je eine Zeile)', $result($o3)['lines'] === 1 && $e3 === '' && (int)$pdo2->query("SELECT count(DISTINCT order_oe_id) FROM part_search_basket_lxcars WHERE orderitem_id = $item")->fetchColumn() === 2, [$o3, $e3]);
    $dropOrders();

    // Bestellen einer neuen Zeile gleichzeitig mit dem Zurücknehmen einer früheren Bestellung derselben Position: dieselbe Sperrreihenfolge, keine Verklemmung
    $dead = 0; $errors = []; $seen = [];
    for ($i = 0; $i < 40; $i++) {
        $x = $addLine(KT.'-X', $srcA, $srcB, $item, (int)$part);
        $pdo2->query($act('order', ['ids' => [$x]]))->fetchAll();
        $y = $addLine(KT.'-Y', $srcA, $srcB, $item, (int)$part);
        $s1 = $psql($act('order', ['ids' => [$y]]));
        $s2 = $psql($act('revert', ['id' => $x]));
        [$o1, $e1] = $finish($s1); [$o2, $e2] = $finish($s2);
        foreach ([$e1, $e2] as $err) { if (str_contains($err, 'deadlock')) $dead++; elseif ($err !== '') $errors[] = $err; }
        // Beide Reihenfolgen sind richtig: erst bestellen, dann zurücknehmen (x offen, y bestellt) oder erst zurücknehmen (x entfällt, weil y offen
        // liegt) und dann bestellen (y bestellt); nie x und y offen oder y nicht bestellt
        $mid = array_map('intval', $pdo2->query("SELECT count(*) FILTER (WHERE ordered_at IS NOT NULL), count(*), count(*) FILTER (WHERE id = $x) FROM part_search_basket_lxcars WHERE orderitem_id = $item")->fetch(PDO::FETCH_NUM));
        $dropped = (int)(($result($o2)['dropped'] ?? -1));
        if (!(($dropped === 0 && $mid === [1, 2, 1]) || ($dropped === 1 && $mid === [1, 1, 0]))) $errors[] = json_encode([$mid, $o1, $e1, $o2, $e2]);
        $seen[$dropped] = true;
        $markOrders();
        $dropOrders();
    }
    check('Bestellen (neue Zeile) und Zurücknehmen (alte Bestellung) gleichzeitig: in jeder Lage ein Ablauf nacheinander; 40 Läufe ohne Verklemmung und ohne andere Fehler', $dead === 0 && $errors === [], [$dead, array_slice($errors, 0, 2), array_keys($seen)]);

    // Zwei gleichzeitige „Zurücknehmen“ derselben Bestellung: eines nimmt zurück, das andere meldet, dass die Zeile nicht mehr bestellt ist; der Nummernkreis geht nur einmal zurück
    $v1 = $addLine(KT.'-V1', $srcA, $srcB, null, (int)$part);
    $pdo2->query($act('order', ['ids' => [$v1]]))->fetchAll();
    $beforeRevert = $pdo2->query('SELECT ponumber FROM defaults')->fetchColumn();
    [$o1, $e1, $o2, $e2, $t] = $race($act('revert', ['id' => $v1]), $act('revert', ['id' => $v1]), 3.0, 1.0);
    check('gleichzeitig zweimal zurücknehmen: das erste nimmt zurück, das zweite meldet „nicht als bestellt vermerkt“', ($result($o1)['deleted'] ?? null) === true && $e1 === ''
          && str_contains($e2, 'Diese Zeile ist nicht als bestellt vermerkt.') && (int)$pdo2->query('SELECT ponumber FROM defaults')->fetchColumn() === (int)$beforeRevert - 1, [$o1, $e1, $o2, $e2, $beforeRevert]);
    check('  (die zweite Sitzung hat an der Sperre gewartet)', $waited($t), $t);
    $dropOrders();

    // Zwei Bestellungen gleichzeitig, jede mit eigener Zeile, und Zurücknehmen einer dritten: ebenfalls ohne Verklemmung, Nummernkreis zählt je Bestellung eins
    $dead = 0; $errors = []; $numbersOk = true;
    for ($i = 0; $i < 12; $i++) {
        $p = $addLine(KT.'-P', $srcA, $srcB, null, (int)$part); $q = $addLine(KT.'-Q', $srcA, $srcB, null, (int)$part); $r = $addLine(KT.'-R', $srcA, $srcB, null, (int)$part);
        $pdo2->query($act('order', ['ids' => [$r]]))->fetchAll();
        $sessions = [$psql($act('order', ['ids' => [$p]])), $psql($act('order', ['ids' => [$q]])), $psql($act('revert', ['id' => $r]))];
        foreach ($sessions as $se) { [$o, $err] = $finish($se); if (str_contains($err, 'deadlock')) $dead++; elseif ($err !== '') $errors[] = $err; }
        // R wurde zuerst bestellt (Nummer +1); je nachdem, ob das Zurücknehmen vor oder nach den beiden anderen kommt, ist es die letzte Nummer oder nicht
        $now = (int)$pdo2->query('SELECT ponumber FROM defaults')->fetchColumn() - (int)$ponumberBefore;
        $po = $pdo2->query("SELECT count(DISTINCT order_oe_id) FROM part_search_basket_lxcars WHERE number IN ('ZZKORB3-P', 'ZZKORB3-Q') AND order_oe_id IS NOT NULL")->fetchColumn();
        $numbersOk = $numbersOk && in_array($now, [2, 3], true) && (int)$po === 2;
        $markOrders();
        $dropOrders();
    }
    check('zwei Bestellungen und ein Zurücknehmen gleichzeitig: keine Verklemmung, zwei verschiedene Bestellungen', $dead === 0 && $errors === [] && $numbersOk, [$dead, array_slice($errors, 0, 2), $numbersOk]);

    // Zwei gleichzeitige „Zurücknehmen“ auf verschiedene Zeilen derselben Bestellung, dazwischen bestellt eine dritte Sitzung eine der Zeilen neu:
    // das zweite Zurücknehmen darf die neue Bestellung nicht mitnehmen (es muss die Bestellung nach dem Sperren noch einmal mit der gelesenen vergleichen).
    // Wer nach dem Ende der ersten Sitzung zuerst an die Zeile kommt, ist nicht festgelegt: kommt das zweite Zurücknehmen zuerst, findet es die Zeile
    // schon offen („nicht als bestellt vermerkt“, ebenfalls richtig). Es läuft, bis der Fall mit der neuen Bestellung einmal eingetreten ist.
    $caught = 0; $other = []; $rounds = 0;
    while ($caught === 0 && $rounds < 12) {
        $rounds++;
        $ra = $addLine(KT.'-RA', $srcA, $srcB, null, (int)$part); $rb = $addLine(KT.'-RB', $srcA, $srcB, null, (int)$part);
        $pdo2->query($act('order', ['ids' => [$ra, $rb]]))->fetchAll();
        $poP = (int)$one('SELECT order_oe_id FROM part_search_basket_lxcars WHERE id = :i', [':i' => $rb]);
        $s1 = $psql("BEGIN;\n".$act('revert', ['id' => $ra])."\nSELECT pg_sleep(2.0);\nCOMMIT;\n");
        usleep(400000);
        $s3 = $psql($act('order', ['ids' => [$rb]]));
        usleep(300000);
        $s2 = $psql($act('revert', ['id' => $rb]));
        [$o1, $e1] = $finish($s1); [$o3, $e3] = $finish($s3); [$o2, $e2] = $finish($s2);
        $rbRow = $pdo2->query("SELECT order_oe_id, ordered_at IS NOT NULL AS ordered FROM part_search_basket_lxcars WHERE id = $rb")->fetch(PDO::FETCH_ASSOC);
        $poQ = (int)($result($o3)['id'] ?? 0);
        $stillThere = $poQ > 0 && $poQ !== $poP && (int)$rbRow['order_oe_id'] === $poQ && $rbRow['ordered'] && (int)$one('SELECT count(*) FROM oe WHERE id = :i', [':i' => $poQ]) === 1;
        $good = $result($o2) === null && $stillThere && $e1.$e3 === '';
        if ($good && str_contains($e2, 'von jemand anderem geändert')) $caught++;
        elseif (!($good && str_contains($e2, 'Diese Zeile ist nicht als bestellt vermerkt.'))) { $other[] = [$o1, $e1, $o3, $e3, $o2, $e2, $rbRow]; break; }
        $markOrders();
        $dropOrders();
    }
    check('gleichzeitig zwei Mal zurücknehmen und dazwischen neu bestellen: das zweite Zurücknehmen meldet die Änderung, die neue Bestellung bleibt', $caught === 1 && $other === [], [$rounds, $other]);
    $markOrders();
    $dropOrders();

    // Zwei Bestellvermerke (Shop, ohne Bestellung) derselben Auftragsposition, beide gleichzeitig zurückgenommen: danach liegt genau eine offene Zeile der Position
    // im Korb. Ohne Bestellung gibt es keine gemeinsame Sperre auf den Nummernkreis, und ohne Teileanfrage verbinden nur die Zeilen der Position die beiden Sitzungen.
    $srcS = (int)$one("INSERT INTO part_search_sources_lxcars (name, stage, active, url, priority) VALUES ('ZZKORB3-S', 2, TRUE, 'https://s.invalid', 3) RETURNING id");
    $t1 = $addLine(KT.'-T1', $srcS, null, $item, (int)$part);
    $pdo2->query($act('order', ['ids' => [$t1]]))->fetchAll();
    $t2 = $addLine(KT.'-T2', $srcS, null, $item, (int)$part);
    $pdo2->query($act('order', ['ids' => [$t2]]))->fetchAll();
    $pdo2->exec('DELETE FROM oe_parts_requests_lxcars WHERE orderitem_id = '.$item);
    [$o1, $e1, $o2, $e2, $t] = $race($act('revert', ['id' => $t1]), $act('revert', ['id' => $t2]), 3.0, 1.0);
    $left = $pdo2->query('SELECT id, ordered_at IS NOT NULL AS ordered FROM part_search_basket_lxcars WHERE orderitem_id = '.$item)->fetchAll(PDO::FETCH_ASSOC);
    check('zwei Bestellvermerke einer Position gleichzeitig zurücknehmen: genau eine offene Zeile bleibt', count($left) === 1 && !$left[0]['ordered'] && $e1.$e2 === ''
          && ($result($o1)['dropped'] ?? -1) + ($result($o2)['dropped'] ?? -1) === 1, [$left, $o1, $e1, $o2, $e2]);
    check('  (die zweite Sitzung hat an der Sperre gewartet)', $waited($t), $t);
    $dropOrders();

    // Eine Zeile, deren Bestellung von Hand gelöscht wurde, gleichzeitig mit dem Bestellen derselben Zeile: die Freigabe (cleanup) in der zweiten Sitzung
    // muss nach dem Sperren neu bestimmen, sonst gibt sie die inzwischen neu bestellte Zeile wieder frei
    $zo = $addLine(KT.'-ZO', $srcA, $srcB, null, (int)$part);
    $pdo2->query($act('order', ['ids' => [$zo]]))->fetchAll();
    $poZ = (int)$one('SELECT order_oe_id FROM part_search_basket_lxcars WHERE id = :i', [':i' => $zo]);
    dropOe($pdo2, $poZ, false);   // von Hand gelöscht: die Zeile verweist auf eine fehlende Bestellung
    $orphan = (int)$pdo2->query("SELECT count(*) FROM part_search_basket_lxcars WHERE id = $zo AND ordered_at IS NOT NULL AND order_oe_id IS NOT NULL AND NOT EXISTS (SELECT 1 FROM oe WHERE id = order_oe_id)")->fetchColumn();
    [$o1, $e1, $o2, $e2, $t] = $race($act('order', ['ids' => [$zo]]), $act('delete', ['id' => 0]), 3.0, 1.0);
    $markOrders();
    $zRow = $pdo2->query("SELECT order_oe_id, ordered_at IS NOT NULL AS ordered FROM part_search_basket_lxcars WHERE id = $zo")->fetch(PDO::FETCH_ASSOC);
    $poN = (int)($result($o1)['id'] ?? 0);
    check('verwaiste Zeile: gleichzeitig bestellen und eine andere Aktion (Freigabe läuft in beiden)', $orphan === 1 && $poN > 0 && $e1.$e2 === '', [$orphan, $o1, $e1, $o2, $e2]);
    check('  (die neu bestellte Zeile bleibt bestellt, die Bestellung steht)', $poN !== $poZ && (int)$zRow['order_oe_id'] === $poN && $zRow['ordered'] && (int)$one('SELECT count(*) FROM oe WHERE id = :i', [':i' => $poN]) === 1, [$poN, $zRow]);
    check('  (die zweite Sitzung hat an der Sperre gewartet)', $waited($t), $t);
    $dropOrders();
} catch (Throwable $e) {
    $failed++;
    echo '  FEHLER Abbruch: '.$e->getMessage().' ('.basename($e->getFile()).':'.$e->getLine().")\n";
} finally {
    $cleanup();
    $left = $residue();
    $rowsAfter = [
        'korb' => (int)$pdo2->query('SELECT count(*) FROM part_search_basket_lxcars')->fetchColumn(),
        'quellen' => (int)$pdo2->query('SELECT count(*) FROM part_search_sources_lxcars')->fetchColumn(),
        'oe' => (int)$pdo2->query('SELECT count(*) FROM oe')->fetchColumn(),
        'orderitems' => (int)$pdo2->query('SELECT count(*) FROM orderitems')->fetchColumn(),
        'makemodel' => (int)$pdo2->query('SELECT count(*) FROM makemodel')->fetchColumn(),
        'record_links' => (int)$pdo2->query('SELECT count(*) FROM record_links')->fetchColumn(),
        'anfragen' => (int)$pdo2->query('SELECT count(*) FROM oe_parts_requests_lxcars')->fetchColumn(),
        'ponumber' => $pdo2->query('SELECT ponumber FROM defaults')->fetchColumn(),
    ];
    check('nichts zurückgeblieben: Korbzeilen, Quellen, Aufträge, Bestellungen mit Positionen und Verknüpfungen, Teileanfragen, Artikelzuordnung, Nummernkreis wie vorher', array_sum($left) === 0 && $rowsAfter === $rowsBefore, [$left, $rowsBefore, $rowsAfter]);
}

echo "\n".($failed ? "$failed Prüfung(en) gescheitert\n" : "Alles in Ordnung\n");
exit($failed ? 1 : 0);
