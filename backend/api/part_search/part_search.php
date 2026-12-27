<?php
// backend/api/part_search/part_search.php
//
// Online-Teilesuche (LxCars): Suche im Auftrag, Einrichtung der Quellen und
// Übernahme eines Angebots als Artikel. Beschreibung: dev/teilesuche.md

const PART_SEARCH_SESSION_HOURS = 12;

// ── Grundlagen ──

/**
 * Bricht ab, wenn die Teilesuche hier nicht verfügbar ist
 *
 * Nur mit Erweiterung LxCars. Der Schalter feature_part_search ist an, solange
 * er nicht ausdrücklich ausgeschaltet wurde.
 */
function partSearchAssertEnabled($db): void {
    if (!isExtensionActive($db, 'lxcars')) throw new ApiError('PART_SEARCH_DISABLED', 'Die Teilesuche gehört zu LxCars.');
    $row = $db->getOne("SELECT to_regclass('public.part_search_sources_lxcars') AS t, to_regclass('public.part_search_basket_lxcars') AS basket,
                               (SELECT value FROM defaults_oserp WHERE key = 'feature_part_search') AS feature");
    if (empty($row['t'])) throw new ApiError('PART_SEARCH_SCHEMA_MISSING', 'Das Datenbank-Update für die Teilesuche steht noch aus.');
    partSearchTerms(!empty($row['basket']));
    if ($row['feature'] !== null && !in_array(strtolower((string)$row['feature']), ['1', 'true', 't'], true)) {
        throw new ApiError('PART_SEARCH_DISABLED', 'Die Teilesuche ist in der Firmenkonfiguration ausgeschaltet.');
    }
}

/**
 * Reihenfolge der Lieferanten, Lieferzeit und Bestellkorb kamen mit einem späteren
 * Datenbank-Update dazu. Bis es gelaufen ist (nächste Anmeldung), sucht die
 * Teilesuche ohne sie weiter.
 *
 * @param bool|null $set Stand merken (partSearchAssertEnabled)
 * @return bool Update ist gelaufen
 */
function partSearchTerms(?bool $set = null): bool {
    static $ready = false;
    if ($set !== null) $ready = $set;
    return $ready;
}

/** Spalten einer Quelle zu Reihenfolge und Lieferung; vor dem Datenbank-Update die Vorgaben */
function partSearchTermColumns(): string {
    return partSearchTerms()
        ? "s.priority, s.min_order, s.delivery_days, to_char(s.order_until, 'HH24:MI') AS order_until"
        : 'CAST(100 AS integer) AS priority, CAST(NULL AS numeric) AS min_order, CAST(NULL AS integer) AS delivery_days, CAST(NULL AS text) AS order_until';
}

/** Erkennungsmuster nach Feld, in der hinterlegten Reihenfolge */
function partSearchHints($db): array {
    $hints = [];
    foreach ($db->getAll('SELECT field, pattern, value FROM part_search_hints_lxcars ORDER BY id') as $row) {
        $hints[$row['field']][] = ['pattern' => $row['pattern'], 'value' => $row['value']];
    }
    return $hints;
}

/** Bereitet eine Zeile aus part_search_sources_lxcars für den Abruf auf */
function partSearchSource(array $row): array {
    $secret  = json_decode(secretDecrypt($row['secret'] ?? ''), true) ?: [];
    $session = json_decode(secretDecrypt($row['session'] ?? ''), true);
    $options = json_decode($row['options'] ?? '{}', true) ?: [];
    $recipe  = json_decode($row['recipe'] ?? '', true);
    return [
        'id'           => (int)$row['id'],
        'name'         => (string)($row['vendor_name'] ?? $row['name'] ?? ''),
        'vendor_id'    => $row['vendor_id'] ? (int)$row['vendor_id'] : null,
        'stage'        => (int)$row['stage'],
        // Reihenfolge: die kleinere Zahl zuerst; Mindestbestellwert netto in EUR
        'priority'     => (int)($row['priority'] ?? 100),
        'min_order'    => isset($row['min_order']) ? (float)$row['min_order'] : null,
        'url'          => (string)$row['url'],
        'username'     => (string)$row['username'],
        'password'     => (string)($secret['password'] ?? ''),
        'params'       => $secret['params'] ?? [],
        'preset'       => $row['preset'],
        'engine'       => $row['engine'],
        'recipe'       => is_array($recipe) ? array_merge($recipe, array_filter($options, fn($v) => $v !== null && $v !== '')) : null,
        'session_vars' => is_array($session) && isset($session['vars']) ? $session['vars'] : null,
        'cookies'      => is_array($session) ? ($session['cookies'] ?? []) : [],
        // Sitzung des Browsers ohne Fenster: erspart bei der nächsten Suche die Anmeldung
        'browser_cookies' => is_array($session) ? ($session['browser'] ?? []) : [],
        'last_status'  => $row['last_status'],
    ];
}

/** Liest Quellen in ihrer Reihenfolge; eine abgelaufene Sitzung zählt nicht mehr */
function partSearchLoadSources($db, string $where, array $params = []): array {
    $hours = PART_SEARCH_SESSION_HOURS;
    $terms = partSearchTermColumns();
    return array_map('partSearchSource', $db->getAll(
        "SELECT s.id, s.vendor_id, s.name, v.name AS vendor_name, s.stage, s.url, s.username, s.secret, s.preset, s.engine, s.options, s.last_status,
                {$terms}, COALESCE(s.recipe, p.recipe) AS recipe,
                CASE WHEN s.session_at > now() - interval '{$hours} hours' THEN s.session END AS session
           FROM part_search_sources_lxcars s
           LEFT JOIN vendor v ON v.id = s.vendor_id
           LEFT JOIN part_search_presets_lxcars p ON p.name = s.preset
          WHERE {$where}
          ORDER BY s.stage, priority, COALESCE(v.name, s.name)", $params));
}

/**
 * Ankunft und Deckung einer Menge aus den Staffeln eines Angebots
 *
 * Dieselbe Rechnung wie part_search_qty_arrival_lxcars und part_search_tiers_stock_lxcars
 * in der Datenbank: die Staffeln mit bekanntem Ankunftstag der Reihe nach (nach Ankunft,
 * dann Reihenfolge), bis die Menge beisammen ist. Eine Staffel ohne Menge oder mit „mehr als“
 * reicht für jede Menge. Reichen die Staffeln nicht, gibt es keinen Ankunftstag (null) und
 * das Angebot gilt als „reicht nicht“ (short).
 *
 * @param array $tiers Staffeln mit arrival (Datum oder null), qty, more
 * @param float $qty benötigte Menge
 * @return array arrival (Datum|null), short (bool), stock (float|null: Summe der Staffelmengen; null bei
 *               keiner Staffel, einer Staffel ohne Menge oder mit „mehr als“)
 */
function partSearchQtyArrival(array $tiers, float $qty = 1): array {
    $tiers = array_values(array_filter($tiers, 'is_array'));
    // Nur Zahlen der Form 123 oder 1.5 — wie die Datenbank und JavaScript (kein „5.“, „.5“, „1e3“, Vorzeichen, Leerraum)
    $amount = fn(array $t) => isset($t['qty']) && (is_int($t['qty']) || is_float($t['qty']) || is_string($t['qty']))
                              && preg_match('/^\d+(\.\d+)?$/D', (string)$t['qty']) ? (float)$t['qty'] : null;
    $stock = $tiers ? 0.0 : null;
    foreach ($tiers as $t) {
        if ($stock === null) break;
        $stock = $amount($t) === null || !empty($t['more']) ? null : $stock + $amount($t);
    }
    $known = [];
    foreach ($tiers as $i => $t) if (!empty($t['arrival'])) $known[] = [(string)$t['arrival'], $i, $t];
    usort($known, fn($a, $b) => [$a[0], $a[1]] <=> [$b[0], $b[1]]);
    $sum = 0.0;
    foreach ($known as [$arrival, , $t]) {
        $sum += $amount($t) ?? 0;
        if ($amount($t) === null || !empty($t['more']) || $sum >= $qty) return ['arrival' => $arrival, 'short' => false, 'stock' => $stock];
    }
    return ['arrival' => null, 'short' => $stock !== null && $stock < $qty, 'stock' => $stock];
}

/**
 * Trägt in die Angebote einer Quelle ein, wann die Ware in der Werkstatt ankommt
 *
 * Die Staffeln (wann der Lieferant wie viele Stück hat) liest partSearchTiers() aus
 * den Texten des Portals. Den Tag der Ankunft rechnet die Datenbank: Lieferzeit und
 * Bestellschluss der Quelle, Wochenenden und Feiertage (part_search_arrivals_lxcars).
 *
 * @param ApiDatabase $db Firmen-Datenbank
 * @param int|null $sourceId Quelle; null: Angebot ohne eingerichtete Quelle (KI-Websuche)
 * @param array $offers Angebote aus partSearchOffers()
 * @param float $qty benötigte Menge
 * @return array Angebote, jede Staffel mit arrival (Datum oder null); am Angebot arrival (Ankunft der Menge, null wenn
 *               unbekannt oder nicht gedeckt), arrival_first (früheste Staffel), short (Menge nicht gedeckt), tiers_stock
 */
function partSearchArrivals($db, ?int $sourceId, array $offers, float $qty = 1): array {
    $offers = array_values($offers);
    if ($offers && partSearchTerms()) {
        $row = $db->getOne('SELECT part_search_arrivals_lxcars(CAST(:id AS integer), CAST(:tiers AS jsonb)) AS tiers',
                           [':id' => $sourceId, ':tiers' => json_encode(array_map(fn($o) => array_values($o['tiers'] ?? []), $offers))]);
        $tiers = json_decode($row['tiers'] ?? '', true) ?: [];
        foreach ($offers as $i => $offer) {
            $offers[$i]['tiers'] = $tiers[$i] ?? array_map(fn($t) => $t + ['arrival' => null], $offer['tiers'] ?? []);
        }
    }
    foreach ($offers as $i => $offer) {
        $dates = array_filter(array_column($offer['tiers'] ?? [], 'arrival'));
        $result = partSearchQtyArrival($offers[$i]['tiers'] ?? [], $qty);
        $offers[$i] += ['arrival_first' => $dates ? min($dates) : null];
        $offers[$i]['arrival'] = $result['arrival'];
        $offers[$i]['short'] = $result['short'];
        $offers[$i]['tiers_stock'] = $result['stock'];
    }
    return $offers;
}

/**
 * Hilft das Angebot weiter? Nur, was lieferbar ist, für die Menge reicht und rechtzeitig da ist.
 *
 * 1. nicht als „nicht lieferbar“ erkannt (available !== false), und
 * 2. die Menge ist durch die Staffeln gedeckt (nicht short), und
 * 3. Ankunft für die Menge bekannt: sie liegt nicht nach „gebraucht bis“ (ohne Termin zählt jede bekannte
 *    Ankunft); Ankunft unbekannt: nur, wenn das Portal das Teil ausdrücklich als lieferbar ausweist
 *    (available === true). Ein Angebot ohne jede Angabe hilft nicht weiter.
 * Dass die Nummer der gesuchten gleicht, wird bewusst nicht verlangt: zu einer Originalnummer zeigen die
 * Portale Vergleichsteile anderer Marken.
 *
 * @param array $offer Angebot (tiers mit arrival, sonst arrival)
 * @param string|null $needed Tag, an dem das Teil da sein muss (JJJJ-MM-TT)
 * @param float $qty benötigte Menge
 */
function partSearchOfferHelps(array $offer, ?string $needed, float $qty = 1): bool {
    if (($offer['available'] ?? null) === false) return false;
    if (!empty($offer['tiers'])) {
        $result = partSearchQtyArrival($offer['tiers'], $qty);
        if ($result['short']) return false;
        $arrival = $result['arrival'];
    } else {
        $arrival = $offer['arrival'] ?? null;
    }
    if ($arrival === null) return ($offer['available'] ?? null) === true;
    return $needed === null || $arrival <= $needed;
}

/** Benötigte Menge aus der Anfrage: ganze Zahl von 1 bis 9999 (kaufmännisch gerundet: 2,5 → 3, 0,4 → 1), Vorgabe 1 */
function partSearchQty($data): float {
    $qty = $data['qty'] ?? 1;
    return is_numeric($qty) ? min(9999.0, max(1.0, round((float)$qty))) : 1.0;
}

/** Tag, bis zu dem das Teil gebraucht wird, aus der Anfrage (JJJJ-MM-TT) */
function partSearchNeeded($data): ?string {
    $needed = (string)($data['needed'] ?? '');
    return preg_match('/^\d{4}-\d{2}-\d{2}$/', $needed) ? $needed : null;
}

/**
 * Wechselkurse zu EUR (Referenzkurse der EZB), einmal am Tag geholt
 *
 * Ohne Antwort gilt der letzte bekannte Stand; fehlt auch der, zeigt die
 * Oberfläche den Preis in der Originalwährung.
 */
function partSearchRates($db): array {
    $row = $db->getOne("SELECT value FROM defaults_oserp WHERE key = 'part_search_rates'");
    $saved = json_decode($row['value'] ?? '', true) ?: ['date' => '', 'rates' => []];
    if ($saved['date'] === date('Y-m-d')) return $saved['rates'];

    $curl = curl_init('https://www.ecb.europa.eu/stats/eurofxref/eurofxref-daily.xml');
    curl_setopt_array($curl, [CURLOPT_RETURNTRANSFER => true, CURLOPT_CONNECTTIMEOUT => 2, CURLOPT_TIMEOUT => 4]);
    $xml = (string)curl_exec($curl);
    curl_close($curl);
    if (preg_match_all('/currency=[\'"]([A-Z]{3})[\'"]\s+rate=[\'"]([\d.]+)[\'"]/', $xml, $m)) {
        $saved['rates'] = array_combine($m[1], array_map('floatval', $m[2]));
    }
    // Auch ein Fehlversuch zählt für heute, sonst wartet jede Suche auf die EZB
    $saved['date'] = date('Y-m-d');
    $db->execute("INSERT INTO defaults_oserp (key, value, mtime) VALUES ('part_search_rates', :v, now())
                  ON CONFLICT (key) DO UPDATE SET value = EXCLUDED.value, mtime = now()", [':v' => json_encode($saved)]);
    return $saved['rates'];
}

/** Merkt sich Ergebnis und Sitzung einer Quelle */
function partSearchRemember($db, array $source, ?array $result, ?PartSearchError $error, array $cookies, int $ms): void {
    // „timeout“ und „cancelled“ sagen nichts über die Sitzung; nur ein Erfolg erneuert sie
    $session = null;
    if ($result && $source['engine'] === 'http' && ($cookies || !empty($result['vars']))) {
        $session = secretEncrypt(json_encode(['cookies' => $cookies, 'vars' => $result['vars'] ?? []]));
    } elseif ($result && $source['engine'] === 'browser' && !empty($result['browser_cookies'])) {
        $session = secretEncrypt(json_encode(['browser' => $result['browser_cookies']]));
    }
    $db->execute(
        "UPDATE part_search_sources_lxcars
            SET last_status = :status, last_message = :message, last_run_at = now(), last_ms = :ms,
                last_ok_at = CASE WHEN CAST(:ok AS boolean) THEN now() ELSE last_ok_at END,
                session = CASE WHEN CAST(:keep AS boolean) THEN session ELSE :session END,
                session_at = CASE WHEN CAST(:fresh AS boolean) THEN now() ELSE session_at END
          WHERE id = :id",
        [':status' => $error ? $error->status : 'ok', ':message' => $error ? mb_substr($error->getMessage(), 0, 500) : null, ':ms' => $ms,
         ':ok' => $error ? 'f' : 't', ':keep' => $session === null && (!$error || !in_array($error->status, ['login_failed', 'bot_blocked'], true)) ? 't' : 'f',
         ':session' => $session, ':fresh' => $session !== null && !empty($result['logged_in']) ? 't' : 'f', ':id' => $source['id']]
    );
}

// ── Suche im Auftrag ──

/**
 * Teil online suchen; die Antwort kommt zeilenweise (NDJSON), je Quelle sobald sie fertig ist
 *
 * Ablauf: eigener Bestand und alle Lieferanten gleichzeitig → dort nichts lieferbar
 * oder nicht rechtzeitig da: eBay, weitere Shops und die KI-Websuche gleichzeitig.
 * Eine Bezeichnung statt einer Nummer geht direkt an die KI, die mit den
 * Fahrzeugdaten passende Nummern ermittelt.
 *
 * Jedes Angebot nennt in tiers, wann wie viele Stück in der Werkstatt ankommen
 * (arrival); die Quellen kommen in ihrer Reihenfolge (priority). Wann ein Teil ankommt,
 * hängt von der Menge ab: arrival gilt für qty Stück; reichen die Staffeln dafür nicht,
 * ist arrival leer und short gesetzt. Ein Treffer ist nur, was lieferbar ist, für die Menge
 * reicht und rechtzeitig da ist (partSearchOfferHelps); eigener Bestand nur bei onhand >= qty.
 * Die KI-Stufe nennt ihre Fundstellen in sources ([{url, title}]).
 *
 * Zeilen: {type: start|source|stage|done, …}
 *
 * @param string $data['query'] Teilenummer oder Bezeichnung
 * @param int $data['c_id'] Fahrzeug des Auftrags (optional, für Bezeichnungen)
 * @param string $data['from'] 'web': gleich bei Shops und KI suchen, 'ai': nur die KI (optional)
 * @param string $data['needed'] Tag, an dem das Teil da sein muss (JJJJ-MM-TT, optional): was später käme, zählt nicht als Treffer
 * @param int $data['qty'] benötigte Menge (ganze Zahl von 1 bis 9999, Vorgabe 1; der Server rundet): Ankunft und Treffer gelten für diese Menge
 * @testdata {"query": "1K0615301AA", "c_id": 0, "needed": "", "qty": 1}
 */
function searchPartsOnline($data) {
    permit('sales_order_edit');
    $db = DbhCompany::begin();
    partSearchAssertEnabled($db);

    $query = partSearchText((string)($data['query'] ?? ''));
    $query = mb_substr($query, 0, 80);
    if (mb_strlen(partSearchNormalize($query)) < 3) {
        resultInfo(false, 'PART_SEARCH_TOO_SHORT', 'Mindestens drei Zeichen eingeben.');
        return;
    }
    // Teilenummern enthalten Ziffern und höchstens kurze Wörter; „Bremsscheibe 288 mm“ ist eine Bezeichnung
    $isNumber = preg_match('/\d/', $query) && !preg_match('/\p{L}{6,}/u', $query);
    $from = in_array($data['from'] ?? '', ['web', 'ai'], true) ? $data['from'] : '';
    $needed = partSearchNeeded($data);
    $qty = partSearchQty($data);

    // Chrome, mehrere Portale und die KI brauchen zusammen länger als das übliche Limit
    set_time_limit(240);
    while (ob_get_level()) ob_end_clean();
    header('Content-Type: application/x-ndjson; charset=utf-8');
    header('Cache-Control: no-store');
    header('X-Accel-Buffering: no');
    $emit = function (array $event) {
        // Auffüllen, damit Apache jede Zeile gleich weiterreicht statt zu sammeln
        echo str_pad(json_encode($event, JSON_UNESCAPED_UNICODE | JSON_INVALID_UTF8_SUBSTITUTE), 8192), "\n";
        flush();
    };

    $config = $db->fetchKeyValue("SELECT key, value FROM defaults_oserp WHERE key IN ('anthropic_api_key', 'part_search_ai_model', '".aiExternalConfigKey()."')");
    // Üblicher Aufschlag dieser Firma (Median), Vorschlag für den Verkaufspreis
    $tax = $db->getOne("SELECT (SELECT ROUND(MAX(rate) * 100) FROM tax WHERE rate < 0.3) AS vat,
                               (SELECT CASE WHEN count(*) >= 10 THEN round(CAST(percentile_cont(0.5) WITHIN GROUP (ORDER BY sellprice / lastcost) AS numeric) * 100 - 100) END
                                  FROM parts WHERE part_type = 'part' AND NOT COALESCE(obsolete, FALSE) AND lastcost > 0 AND sellprice > lastcost) AS markup");
    $context = ['hints' => partSearchHints($db), 'rates' => partSearchRates($db), 'vat' => (float)($tax['vat'] ?? 0)];
    $sources = $isNumber ? partSearchLoadSources($db, 's.active') : [];
    $suppliers = array_values(array_filter($sources, fn($s) => $s['stage'] === 1));
    $shops     = array_values(array_filter($sources, fn($s) => $s['stage'] !== 1));
    // client: Auftrag an die Browser-Erweiterung — diese Quelle schlägt der Browser des Benutzers nach
    $card = fn($s) => ['id' => $s['id'], 'name' => $s['name'], 'vendor_id' => $s['vendor_id'], 'stage' => $s['stage'],
                         'priority' => $s['priority'], 'min_order' => $s['min_order'], 'url' => $s['preset'] ? null : $s['url']]
                      + ($s['engine'] === 'client' ? ['client' => partSearchClientJob($s)] : []);
    $inBrowser = fn(array $list) => (bool)array_filter($list, fn($s) => $s['engine'] === 'client');

    $own = $from === '' ? partSearchOwnParts($db, $query, $isNumber) : [];
    $emit(['type' => 'start', 'query' => $query, 'qty' => (int)$qty, 'is_number' => $isNumber, 'own' => $own,
           'markup' => $tax['markup'] === null ? null : (float)$tax['markup'],
           'sources' => $from === '' ? array_map($card, $suppliers) : []]);

    $hit = $aiHit = false;
    // $extra: weitere Abrufe, die gleichzeitig laufen (die KI-Websuche)
    $run = function (array $list, array $extra = []) use ($db, $query, $context, $emit, $needed, $qty, &$hit, &$aiHit) {
        $jobs = $extra;
        foreach ($list as $source) {
            // Sucht der Browser des Benutzers; das Ergebnis kommt über readPartSearchCapture
            if ($source['engine'] === 'client') continue;
            // Nach abgelehnter Anmeldung nicht weiter probieren: das Portal würde den Zugang sperren.
            // Dasselbe gilt, wenn das Portal automatische Abfragen abweist
            if (in_array($source['last_status'], ['login_failed', 'bot_blocked'], true)) {
                $emit(['type' => 'source', 'id' => $source['id'], 'status' => $source['last_status'], 'offers' => [],
                       'message' => $source['last_status'] === 'login_failed'
                           ? 'Anmeldung zuletzt abgelehnt. Bitte Zugangsdaten prüfen und die Quelle neu testen.'
                           : 'Das Portal hat automatische Abfragen zuletzt abgewiesen. Bitte die Quelle neu testen.']);
                continue;
            }
            $jobs[$source['id']] = ['run' => partSearchRunSource($source, $query, $context), 'cookies' => $source['cookies'],
                                    'timeout' => $source['engine'] === 'browser' ? 45 : 20, 'source' => $source];
        }
        partSearchRunAll($jobs, function ($id, $result, $error, $cookies, $ms) use ($db, $jobs, $emit, $needed, $qty, &$hit, &$aiHit) {
            if ($error && $error->status === 'cancelled') return;
            if ($id === 'ai') {
                // Angebote der KI haben keine eingerichtete Quelle: die Ankunft steht nur fest, wenn die Seite sie nennt
                if ($result) $result['offers'] = partSearchArrivals($db, null, $result['offers'] ?? [], $qty);
                $aiHit = !empty($result['offers']) || !empty($result['numbers']);
                $emit(['type' => 'source', 'id' => 'ai', 'status' => $error ? $error->status : 'ok',
                       'message' => $error ? $error->getMessage() : '', 'ms' => $ms] + ($result ?? ['offers' => []]));
                return;
            }
            partSearchRemember($db, $jobs[$id]['source'], $result, $error, $cookies, $ms);
            $offers = partSearchArrivals($db, (int)$id, $result['offers'] ?? [], $qty);
            // Nicht Lieferbares, zu wenig und zu spät Kommendes hilft nicht weiter; ohne jede Angabe auch nicht
            foreach ($offers as $offer) if (partSearchOfferHelps($offer, $needed, $qty)) $hit = true;
            $emit(['type' => 'source', 'id' => $id, 'status' => $error ? $error->status : 'ok',
                   'message' => $error ? $error->getMessage() : '', 'offers' => $offers, 'ms' => $ms]);
        }, fn() => connection_aborted());
    };

    $aiPossible = trim($config['anthropic_api_key'] ?? '') !== '' && aiExternalEnabled($config);
    // Sucht in einer Stufe auch der Browser des Benutzers, steht hier noch nicht fest, ob sie etwas
    // gefunden hat: dann endet der Lauf, und die Oberfläche ruft die nächste Stufe (pending) selbst ab
    $done = function (?string $pending) use ($emit, &$hit, $aiPossible, $shops) {
        $emit(['type' => 'done', 'hit' => $hit, 'ai_possible' => $aiPossible, 'web_possible' => (bool)$shops, 'pending' => $pending]);
    };
    $webNext = $isNumber && $shops;

    // Stufe 1: Lieferanten
    if ($from === '' && $suppliers) $run($suppliers);
    $hit = $hit || (bool)array_filter($own, fn($p) => $isNumber && $p['onhand'] >= $qty);
    if (!$hit && $from === '' && $inBrowser($suppliers)) { $done($webNext ? 'web' : ($aiPossible ? 'ai' : null)); return; }

    // Stufe 2: eBay, weitere Shops und die KI-Websuche — gleichzeitig, damit niemand zweimal wartet
    $web = !$hit && $webNext && $from !== 'ai';
    $ai  = !$hit && $aiPossible;
    if (($web || $ai) && !connection_aborted()) {
        if ($web) $emit(['type' => 'stage', 'stage' => 'web', 'sources' => array_map($card, $shops)]);
        if ($ai)  $emit(['type' => 'stage', 'stage' => 'ai', 'sources' => [['id' => 'ai', 'name' => 'Claude', 'vendor_id' => null, 'stage' => 3]]]);
        $vehicle = $isNumber ? null : partSearchVehicle($db, (int)($data['c_id'] ?? 0));
        $run($web ? $shops : [], $ai ? ['ai' => ['run' => partSearchAi($config, $query, $vehicle, $context), 'timeout' => 150]] : []);
    }
    $hit = $hit || $aiHit;
    $done(null);
}

/**
 * Wertet aus, was die Browser-Erweiterung im Portal eines Lieferanten mitgelesen hat
 *
 * Für Quellen, die im Browser des Benutzers abgefragt werden (engine = client):
 * searchPartsOnline nennt der Oberfläche den Auftrag, die Erweiterung sucht im
 * Portal, und hier werden aus den Antworten des Portals die Angebote gelesen —
 * mit demselben Rezept wie bei allen anderen Quellen.
 *
 * @param int $data['id'] Quelle
 * @param string $data['query'] gesuchte Teilenummer
 * @param string $data['capture'] Mitschnitt als JSON: ok, entries, html, url, ms — oder ok = false mit status
 * @param string $data['needed'] Tag, an dem das Teil da sein muss (JJJJ-MM-TT, optional)
 * @param int $data['qty'] benötigte Menge (ganze Zahl von 1 bis 9999, Vorgabe 1; der Server rundet)
 * @testdata {"id": 0, "query": "1K0615301AA", "qty": 1, "capture": "{\"ok\": true, \"entries\": [], \"html\": \"\", \"url\": \"\", \"ms\": 0}"}
 */
function readPartSearchCapture($data) {
    permit(['sales_order_edit', 'customer_vendor_edit', 'customer_vendor_all_edit'], false);
    $db = DbhCompany::begin();
    partSearchAssertEnabled($db);
    $source  = partSearchLoadSources($db, "s.id = :id AND s.engine = 'client'", [':id' => (int)($data['id'] ?? 0)])[0] ?? null;
    $number  = mb_substr(partSearchText((string)($data['query'] ?? '')), 0, 80);
    $capture = partSearchCapture($data['capture'] ?? null);
    if (!$source || !$source['recipe']) { resultInfo(false, 'PART_SEARCH_NOT_CONFIGURED', 'Für diese Quelle ist keine Suche im eigenen Browser eingerichtet.'); return; }
    if (!$capture || mb_strlen(partSearchNormalize($number)) < 3) { resultInfo(false, 'PART_SEARCH_CAPTURE_INVALID', 'Der Mitschnitt der Erweiterung ist nicht lesbar.'); return; }

    if (!$capture['ok']) {
        // Die Erweiterung kam im Portal nicht bis zur Suche (nicht angemeldet, kein Suchfeld)
        $status = in_array($capture['status'], ['portal_login', 'search_field_missing', 'browser_error'], true) ? $capture['status'] : 'browser_error';
        $error = new PartSearchError($status, match ($status) {
            'portal_login'         => 'Im Portal ist in diesem Browser niemand angemeldet, oder es verlangt eine Sicherheitsprüfung.',
            'search_field_missing' => 'Auf der Seite des Portals wurde kein Suchfeld gefunden.',
            default                => $capture['message'] ?: 'Die Suche im Browser ist gescheitert.',
        });
        partSearchRemember($db, $source, null, $error, [], $capture['ms']);
        resultInfo(false, 'PART_SEARCH_CLIENT_FAILED', ['status' => $status, 'message' => $error->getMessage()]);
        return;
    }
    $vat = $db->getOne('SELECT ROUND(MAX(rate) * 100) AS vat FROM tax WHERE rate < 0.3');
    $context = ['hints' => partSearchHints($db), 'rates' => partSearchRates($db), 'vat' => (float)($vat['vat'] ?? 0)];
    $qty = partSearchQty($data);
    $offers = partSearchArrivals($db, $source['id'], partSearchBrowserOffers($source, $capture, $number, $context), $qty);
    partSearchRemember($db, $source, ['offers' => $offers], null, [], $capture['ms']);
    // hit: hilft eines der Angebote weiter? Sonst sucht die Oberfläche bei Shops und KI weiter
    $needed = partSearchNeeded($data);
    resultInfo(true, '', ['offers' => $offers, 'engine' => 'client', 'ms' => $capture['ms'],
                          'hit' => (bool)array_filter($offers, fn($o) => partSearchOfferHelps($o, $needed, $qty))]);
}

/** Eigene Artikel zu Nummer (auch Lieferanten-Artikelnummer) oder Bezeichnung */
function partSearchOwnParts($db, string $query, bool $isNumber): array {
    $condition = $isNumber
        ? "upper(regexp_replace(p.partnumber, '[^[:alnum:]]', '', 'g')) = :q
           OR EXISTS (SELECT 1 FROM makemodel m WHERE m.parts_id = p.id AND upper(regexp_replace(m.model, '[^[:alnum:]]', '', 'g')) = :q2)"
        : 'p.description ILIKE :q OR p.partnumber ILIKE :q2';
    $value = $isNumber ? partSearchNormalize($query) : '%'.addcslashes($query, '%_\\').'%';
    return array_map(fn($p) => ['onhand' => (float)$p['onhand']] + $p, $db->getAll(
        "SELECT p.id, p.partnumber, p.description, p.unit, p.sellprice, p.lastcost, COALESCE(p.onhand, 0) AS onhand
           FROM parts p WHERE NOT COALESCE(p.obsolete, FALSE) AND ({$condition})
          ORDER BY COALESCE(p.onhand, 0) DESC, p.id DESC LIMIT 8", [':q' => $value, ':q2' => $value]) ?: []);
}

/** Fahrzeugdaten für die KI — ohne Kennzeichen, FIN und Halter */
function partSearchVehicle($db, int $cId): array {
    if ($cId <= 0) return [];
    return $db->getOne(
        "SELECT COALESCE(k.marke, k.hersteller) AS marke, k.name AS modell, k.kraftstoff, k.leistung AS leistung_kw, k.hubraum AS hubraum_ccm,
                c.c_2 AS hsn, left(c.c_3, 3) AS tsn, c.c_mkb AS motorkennbuchstabe, to_char(c.c_d, 'MM/YYYY') AS erstzulassung,
                c.c_ktype AS tecdoc_ktype, c.c_ktype_desc AS typ
           FROM cars_lxcars c LEFT JOIN kba_lxcars k ON k.id = c.kba_id WHERE c.c_id = :id", [':id' => $cId]) ?: [];
}

// ── Übernahme ──

/**
 * Angebot als Artikel übernehmen: vorhandenen Artikel nehmen oder neu anlegen,
 * Einkaufspreis und Lieferanten-Artikelnummer nachtragen
 *
 * Liefert den Artikel in der Form der Artikelsuche, damit die Faktura ihn wie
 * einen ausgewählten Artikel in die Position setzt.
 *
 * @param string $data['number'] Teilenummer des Angebots
 * @param string $data['description'] Bezeichnung
 * @param float $data['cost'] Einkaufspreis netto in EUR
 * @param float $data['sellprice'] Verkaufspreis
 * @param float $data['qty'] Menge
 * @param int $data['vendor_id'] Lieferant (optional)
 * @param int $data['taxzone_id'] Steuerzone des Auftrags
 * @param string $data['transdate'] Datum des Auftrags (optional)
 * @testdata {"number": "TEST-0815", "description": "Bremsscheibe", "cost": 20, "sellprice": 35, "qty": 1, "taxzone_id": 4}
 */
function takePartSearchOffer($data) {
    permit(['part_service_assembly_edit', 'invoice_edit', 'sales_order_edit'], false);
    $db = DbhCompany::begin();
    partSearchAssertEnabled($db);

    $number = mb_substr(partSearchText((string)($data['number'] ?? '')), 0, 80);
    $description = mb_substr(partSearchText((string)($data['description'] ?? '')), 0, 300) ?: $number;
    if ($number === '' || $description === '') {
        resultInfo(false, 'PART_SEARCH_NO_NUMBER', 'Ohne Teilenummer lässt sich kein Artikel anlegen.');
        return;
    }
    $cost = round((float)($data['cost'] ?? 0), 5);

    // Einheit und Buchungsgruppe so, wie Teile in dieser Firma bisher geführt werden
    $row = $db->getOne(<<<'SQL'
        WITH input AS (
            SELECT CAST(:number AS text) AS number, CAST(:description AS text) AS description,
                   CAST(:cost AS numeric) AS cost, CAST(:sellprice AS numeric) AS sellprice,
                   (SELECT v.id FROM vendor v WHERE v.id = CAST(:vendor_id AS integer)) AS vendor_id
        ), usual AS (
            SELECT COALESCE(
                       (SELECT p.unit FROM parts p WHERE p.part_type = 'part' AND p.unit IS NOT NULL GROUP BY p.unit ORDER BY count(*) DESC LIMIT 1),
                       (SELECT u.name FROM units u ORDER BY u.sortkey LIMIT 1)) AS unit,
                   COALESCE(
                       (SELECT p.buchungsgruppen_id FROM parts p JOIN buchungsgruppen b ON b.id = p.buchungsgruppen_id
                         WHERE p.part_type = 'part' AND NOT COALESCE(b.obsolete, FALSE) GROUP BY p.buchungsgruppen_id ORDER BY count(*) DESC LIMIT 1),
                       (SELECT b.id FROM buchungsgruppen b WHERE NOT COALESCE(b.obsolete, FALSE) ORDER BY b.sortkey LIMIT 1)) AS buchungsgruppen_id
        ), known AS (
            SELECT p.id FROM parts p, input i
             WHERE NOT COALESCE(p.obsolete, FALSE)
               AND upper(regexp_replace(p.partnumber, '[^[:alnum:]]', '', 'g')) = upper(regexp_replace(i.number, '[^[:alnum:]]', '', 'g'))
             ORDER BY (p.partnumber = i.number) DESC, p.id LIMIT 1
        ), updated AS (
            UPDATE parts p SET lastcost = i.cost, mtime = now() FROM input i, known k WHERE p.id = k.id AND i.cost > 0 RETURNING p.id
        ), created AS (
            INSERT INTO parts (partnumber, description, part_type, buchungsgruppen_id, sellprice, lastcost, unit, notes, obsolete)
            SELECT i.number, i.description, 'part', u.buchungsgruppen_id, i.sellprice, i.cost, u.unit, '', FALSE
              FROM input i, usual u WHERE NOT EXISTS (SELECT 1 FROM known)
            RETURNING id, partnumber, description, part_type, unit, buchungsgruppen_id
        ), part AS (
            SELECT id, partnumber, description, part_type, unit, buchungsgruppen_id, TRUE AS created FROM created
            UNION ALL
            SELECT p.id, p.partnumber, p.description, p.part_type, p.unit, p.buchungsgruppen_id, FALSE FROM parts p JOIN known k ON k.id = p.id
        ), supplier AS (
            UPDATE makemodel m SET lastcost = i.cost, lastupdate = CURRENT_DATE, model = i.number, mtime = now()
              FROM input i, part WHERE m.parts_id = part.id AND m.make = i.vendor_id AND i.cost > 0 RETURNING m.id
        ), supplier_new AS (
            INSERT INTO makemodel (parts_id, make, model, lastcost, lastupdate, sortorder)
            SELECT part.id, i.vendor_id, i.number, i.cost, CURRENT_DATE,
                   COALESCE((SELECT max(m.sortorder) FROM makemodel m WHERE m.parts_id = part.id), 0) + 1
              FROM input i, part
             WHERE i.vendor_id IS NOT NULL AND NOT EXISTS (SELECT 1 FROM makemodel m WHERE m.parts_id = part.id AND m.make = i.vendor_id)
            RETURNING id
        )
        SELECT part.id, part.partnumber, part.description, part.part_type, part.unit, part.created,
               (SELECT row_to_json(b) FROM (
                    SELECT c.id AS income_chart_id, tk.tax_id, tx.chart_id AS tax_chart_id, tx.rate
                      FROM taxzone_charts tc
                      LEFT JOIN chart c ON c.id = tc.income_accno_id
                      LEFT JOIN taxkeys tk ON tk.chart_id = c.id AND tk.startdate <= COALESCE(CAST(NULLIF(:transdate, '') AS date), CURRENT_DATE)
                      LEFT JOIN tax tx ON tx.id = tk.tax_id
                     WHERE tc.buchungsgruppen_id = part.buchungsgruppen_id AND tc.taxzone_id = CAST(:taxzone_id AS integer)
                     ORDER BY tk.startdate DESC LIMIT 1) b) AS buchungsziel
          FROM part
        SQL, [
        ':number' => $number, ':description' => $description, ':cost' => $cost, ':sellprice' => round((float)($data['sellprice'] ?? 0), 5),
        ':vendor_id' => (int)($data['vendor_id'] ?? 0), ':taxzone_id' => (int)($data['taxzone_id'] ?? 0), ':transdate' => (string)($data['transdate'] ?? ''),
    ]);
    if (!$row) throw new ApiError('PART_SEARCH_TAKE_FAILED', 'Der Artikel ließ sich nicht anlegen.');

    resultInfo(true, '', ['article' => [
        'id' => (int)$row['id'], 'partnumber' => $row['partnumber'], 'description' => $description, 'part_type' => $row['part_type'],
        'classification_id' => null, 'unit' => $row['unit'], 'sellprice' => round((float)($data['sellprice'] ?? 0), 2),
        'qty' => max(0.01, (float)($data['qty'] ?? 1)), 'buchungsziel' => $row['buchungsziel'] ? json_decode($row['buchungsziel'], true) : null,
    ], 'created' => in_array($row['created'], [true, 't', '1', 1], true)]);
}

// ── Einrichtung ──

/**
 * Quellen in ihrer Reihenfolge mit Zustand und die Vorlagen laden; Passwörter bleiben auf dem Server
 *
 * terms: Reihenfolge, Mindestbestellwert, Lieferzeit und Bestellschluss lassen sich pflegen
 * (erst nach dem Datenbank-Update dazu).
 *
 * @param int $data['vendor_id'] nur die Quelle dieses Lieferanten (optional)
 * @testdata {}
 */
function getPartSearchSources($data) {
    permit(['customer_vendor_edit', 'customer_vendor_all_edit'], false);
    $db = DbhCompany::begin();
    partSearchAssertEnabled($db);
    $vendorId = (int)($data['vendor_id'] ?? 0);
    $terms = partSearchTermColumns();
    $rows = $db->getAll(
        "SELECT s.id, s.vendor_id, COALESCE(v.name, s.name) AS name, s.stage, s.active, s.url, s.username, s.secret, s.preset, s.engine, s.options,
                {$terms}, s.test_number, s.last_status, s.last_message, to_char(s.last_run_at, 'YYYY-MM-DD\"T\"HH24:MI:SS') AS last_run_at,
                to_char(s.last_ok_at, 'YYYY-MM-DD\"T\"HH24:MI:SS') AS last_ok_at, s.last_ms,
                (s.recipe IS NOT NULL OR s.preset IS NOT NULL) AS configured,
                CASE WHEN s.engine = 'client' THEN s.recipe END AS client
           FROM part_search_sources_lxcars s LEFT JOIN vendor v ON v.id = s.vendor_id
          WHERE CAST(:v AS integer) = 0 OR s.vendor_id = CAST(:v2 AS integer)
          ORDER BY s.stage, priority, COALESCE(v.name, s.name)", [':v' => $vendorId, ':v2' => $vendorId]);
    foreach ($rows as &$row) {
        $secret = json_decode(secretDecrypt($row['secret'] ?? ''), true) ?: [];
        unset($row['secret']);
        $row['has_password'] = ($secret['password'] ?? '') !== '';
        $row['has_params']   = array_keys(array_filter($secret['params'] ?? [], fn($v) => $v !== ''));
        $row['options']      = json_decode($row['options'], true) ?: (object)[];
        $row['priority']     = (int)$row['priority'];
        $row['min_order']    = $row['min_order'] === null ? null : (float)$row['min_order'];
        $row['delivery_days'] = $row['delivery_days'] === null ? null : (int)$row['delivery_days'];
        // Suche im eigenen Browser: Auftrag an die Erweiterung (zum Testen aus der Maske)
        $row['client']       = $row['client'] ? partSearchClientJob(['url' => $row['url'], 'recipe' => json_decode($row['client'], true)]) : null;
        foreach (['active', 'configured'] as $k) $row[$k] = in_array($row[$k], [true, 't', '1', 1], true);
    }
    unset($row);
    $presets = $db->getAll('SELECT name, title, stage, url, fields, options FROM part_search_presets_lxcars ORDER BY id');
    foreach ($presets as &$preset) foreach (['fields', 'options'] as $k) $preset[$k] = json_decode($preset[$k], true);
    unset($preset);
    $vendor = $vendorId ? $db->getOne('SELECT homepage, username, (COALESCE(user_password, \'\') <> \'\') AS has_password FROM vendor WHERE id = :id', [':id' => $vendorId]) : null;
    // Auswahl zum Hinzufügen, meistgenutzte Lieferanten zuerst
    $vendors = $vendorId ? [] : $db->getAll(
        "SELECT v.id, v.name FROM vendor v
           LEFT JOIN (SELECT vendor_id, count(*) AS n FROM ap WHERE transdate > CURRENT_DATE - 730 GROUP BY vendor_id) a ON a.vendor_id = v.id
          WHERE NOT COALESCE(v.obsolete, FALSE) AND NOT EXISTS (SELECT 1 FROM part_search_sources_lxcars s WHERE s.vendor_id = v.id)
          ORDER BY COALESCE(a.n, 0) DESC, v.name");
    resultInfo(true, '', ['sources' => $rows, 'presets' => $presets, 'vendor' => $vendor, 'vendors' => $vendors, 'terms' => partSearchTerms()]);
}

/**
 * Quelle anlegen oder ändern; leere Geheimnisse lassen die gespeicherten stehen
 *
 * @param int $data['id'] vorhandene Quelle (optional)
 * @param int $data['vendor_id'] Lieferant; ohne: weitere Quelle mit eigenem Namen
 * @param string $data['name'] Name der weiteren Quelle
 * @param bool $data['active'] Haken „Onlinesuche“
 * @param string $data['url'] Adresse des Portals
 * @param string $data['username'] Benutzername
 * @param string $data['password'] Passwort (leer = unverändert)
 * @param string $data['preset'] Vorlage einer offiziellen Schnittstelle (optional)
 * @param array $data['params'] Zugangsfelder der Vorlage (leer = unverändert)
 * @param array $data['options'] gross, vat, currency
 * @param string $data['test_number'] Teilenummer zum Testen
 * @param float $data['min_order'] Mindestbestellwert netto in EUR (leer = keiner; fehlt das Feld, bleibt der Wert)
 * @param int $data['delivery_days'] Arbeitstage vom Lager des Lieferanten bis in die Werkstatt (leer = Vorgabe)
 * @param string $data['order_until'] Bestellschluss als HH:MM (leer = keiner)
 * @testdata {"name": "Testshop", "active": false, "url": "https://example.com"}
 */
function savePartSearchSource($data) {
    permit(['customer_vendor_edit', 'customer_vendor_all_edit'], false);
    $db = DbhCompany::begin();
    partSearchAssertEnabled($db);
    $id       = (int)($data['id'] ?? 0);
    $vendorId = (int)($data['vendor_id'] ?? 0) ?: null;
    $name     = mb_substr(partSearchText((string)($data['name'] ?? '')), 0, 100);
    $url      = trim((string)($data['url'] ?? ''));
    if ($url !== '' && !preg_match('~^https?://~i', $url)) $url = 'https://'.$url;
    if ($url !== '' && !filter_var($url, FILTER_VALIDATE_URL)) { resultInfo(false, 'PART_SEARCH_INVALID_URL', 'Die Adresse ist ungültig.'); return; }
    if (!$vendorId && $name === '') { resultInfo(false, 'PART_SEARCH_NAME_MISSING', 'Name fehlt.'); return; }

    $preset = trim((string)($data['preset'] ?? '')) ?: null;
    $presetRow = $preset ? $db->getOne('SELECT url, options FROM part_search_presets_lxcars WHERE name = :n', [':n' => $preset]) : null;
    if ($preset && !$presetRow) { resultInfo(false, 'PART_SEARCH_PRESET_UNKNOWN', 'Unbekannte Vorlage.'); return; }

    $old = $db->getOne('SELECT id, url, username, secret, preset, options FROM part_search_sources_lxcars WHERE id = :id OR (vendor_id = :v AND vendor_id IS NOT NULL)', [':id' => $id, ':v' => $vendorId]);
    $secret = json_decode(secretDecrypt($old['secret'] ?? ''), true) ?: [];
    if (($data['password'] ?? '') !== '') $secret['password'] = (string)$data['password'];
    // Zugangsdaten, die schon beim Lieferanten stehen, muss niemand noch einmal tippen
    if (!$old && $vendorId && empty($secret['password']) && !empty($data['use_vendor_login'])) {
        $secret['password'] = (string)($db->getOne('SELECT user_password FROM vendor WHERE id = :id', [':id' => $vendorId])['user_password'] ?? '');
    }
    foreach ((array)($data['params'] ?? []) as $k => $v) {
        if (preg_match('/^[a-z_]{1,40}$/', (string)$k) && is_string($v) && trim($v) !== '') $secret['params'][$k] = trim($v);
    }
    $options = array_intersect_key((array)($data['options'] ?? []), array_flip(['gross', 'vat', 'currency']));
    if (isset($options['currency']) && !preg_match('/^[A-Z]{3}$/', (string)$options['currency'])) unset($options['currency']);
    if (!$old && $presetRow) $options += json_decode($presetRow['options'], true) ?: [];
    $username = trim((string)($data['username'] ?? ''));

    // Neue Zugangsdaten, Adresse oder Vorlage: alte Sitzung und Anmeldesperre verwerfen
    $changed = !$old || $secret !== (json_decode(secretDecrypt($old['secret'] ?? ''), true) ?: []) || (string)$old['username'] !== $username
        || (string)$old['url'] !== $url || $old['preset'] !== $preset;
    $params = [
        ':name' => $vendorId ? null : $name, ':active' => in_array($data['active'] ?? true, [true, 1, '1', 'true', 't'], true) ? 't' : 'f',
        ':url' => $url ?: ($presetRow['url'] ?? null), ':username' => $username, ':secret' => secretEncrypt(json_encode($secret)),
        ':preset' => $preset, ':options' => json_encode((object)$options), ':test_number' => mb_substr(partSearchText((string)($data['test_number'] ?? '')), 0, 80),
    ];
    // Mindestbestellwert, Lieferzeit und Bestellschluss: nur was die Maske mitschickt, wird geändert
    // (der Haken „Onlinesuche“ beim Lieferanten speichert die Quelle ohne diese Felder)
    $number = fn($v) => is_numeric(str_replace(',', '.', (string)$v)) ? (float)str_replace(',', '.', (string)$v) : null;
    $minOrder = $number($data['min_order'] ?? null);
    $days     = $number($data['delivery_days'] ?? null);
    $until    = preg_match('/^([01]?\d|2[0-3]):[0-5]\d$/', trim((string)($data['order_until'] ?? ''))) ? trim((string)$data['order_until']) : null;
    $termParams = !partSearchTerms() ? [] : [
        ':has_min' => array_key_exists('min_order', $data) ? 't' : 'f', ':min_order' => $minOrder !== null && $minOrder > 0 ? (string)round($minOrder, 2) : null,
        ':has_days' => array_key_exists('delivery_days', $data) ? 't' : 'f', ':delivery_days' => $days !== null && $days >= 0 ? (int)min(60, round($days)) : null,
        ':has_until' => array_key_exists('order_until', $data) ? 't' : 'f', ':order_until' => $until,
    ];
    if ($old) {
        $termSet = $termParams ? "min_order = CASE WHEN CAST(:has_min AS boolean) THEN CAST(:min_order AS numeric) ELSE min_order END,
                             delivery_days = CASE WHEN CAST(:has_days AS boolean) THEN CAST(:delivery_days AS integer) ELSE delivery_days END,
                             order_until = CASE WHEN CAST(:has_until AS boolean) THEN CAST(:order_until AS time) ELSE order_until END," : '';
        $db->execute("UPDATE part_search_sources_lxcars
                         SET name = :name, active = CAST(:active AS boolean), url = :url, username = :username, secret = :secret,
                             recipe = CASE WHEN CAST(:preset_set AS boolean) THEN NULL ELSE recipe END,
                             engine = CASE WHEN CAST(:preset_set2 AS boolean) THEN 'http' ELSE engine END,
                             {$termSet}
                             preset = :preset, options = CAST(:options AS jsonb), test_number = NULLIF(:test_number, ''), mtime = now()
                             ".($changed ? ', session = NULL, session_at = NULL, last_status = NULL, last_message = NULL' : '')."
                       WHERE id = :id", $params + $termParams + [':id' => $old['id'], ':preset_set' => $preset ? 't' : 'f', ':preset_set2' => $preset ? 't' : 'f']);
        $id = (int)$old['id'];
    } else {
        // Eine neue Quelle kommt ans Ende ihrer Gruppe
        [$termColumns, $termValues] = $termParams
            ? [', priority, min_order, delivery_days, order_until',
               ", COALESCE((SELECT MAX(x.priority) FROM part_search_sources_lxcars x WHERE x.stage = CAST(:stage2 AS integer)), 0) + 10,
                  CASE WHEN CAST(:has_min AS boolean) THEN CAST(:min_order AS numeric) END,
                  CASE WHEN CAST(:has_days AS boolean) THEN CAST(:delivery_days AS integer) END,
                  CASE WHEN CAST(:has_until AS boolean) THEN CAST(:order_until AS time) END"]
            : ['', ''];
        $row = $db->getOne("INSERT INTO part_search_sources_lxcars (vendor_id, name, stage, active, url, username, secret, preset, options, test_number, employee_id{$termColumns})
                            VALUES (:vendor_id, :name, :stage, CAST(:active AS boolean), :url, :username, :secret, :preset, CAST(:options AS jsonb), NULLIF(:test_number, ''), :employee{$termValues})
                            RETURNING id", $params + $termParams + ($termParams ? [':stage2' => $vendorId ? 1 : 2] : [])
                                           + [':vendor_id' => $vendorId, ':stage' => $vendorId ? 1 : 2, ':employee' => mitarbeiterId($data)]);
        $id = (int)$row['id'];
    }
    resultInfo(true, '', ['id' => $id]);
}

/**
 * Reihenfolge der Quellen speichern: was oben steht, wird in den Treffern zuerst
 * genannt und bei gleicher Lieferzeit empfohlen
 *
 * @param array $data['ids'] Quellen in der gewünschten Reihenfolge
 * @testdata {"ids": []}
 */
function sortPartSearchSources($data) {
    permit(['customer_vendor_edit', 'customer_vendor_all_edit'], false);
    $db = DbhCompany::begin();
    partSearchAssertEnabled($db);
    $ids = array_values(array_unique(array_filter(array_map('intval', (array)($data['ids'] ?? [])), fn($id) => $id > 0)));
    $db->execute('UPDATE part_search_sources_lxcars s SET priority = CAST(x.n AS integer) * 10, mtime = now()
                    FROM unnest(CAST(:ids AS integer[])) WITH ORDINALITY AS x(id, n)
                   WHERE s.id = x.id', [':ids' => '{'.implode(',', $ids).'}']);
    resultInfo(true);
}

/**
 * Weitere Quelle oder den Zugang eines Lieferanten entfernen
 *
 * @param int $data['id'] Quelle
 * @testdata {"id": 0}
 */
function deletePartSearchSource($data) {
    permit(['customer_vendor_edit', 'customer_vendor_all_edit'], false);
    $db = DbhCompany::begin();
    partSearchAssertEnabled($db);
    $db->execute('DELETE FROM part_search_sources_lxcars WHERE id = :id', [':id' => (int)($data['id'] ?? 0)]);
    resultInfo(true);
}

/**
 * Abruf einer Quelle einrichten
 *
 * Ohne Aufzeichnung öffnet der Server das Portal selbst (Chrome ohne Fenster),
 * meldet sich an und sucht die Testnummer. Mit Aufzeichnung (Browser-
 * Erweiterung oder HAR-Datei) wird der Ablauf daraus gelernt. In beiden Fällen
 * folgt die Gegenprobe: erst wenn der gelernte Abruf die Testnummer wirklich
 * findet, gilt die Quelle als eingerichtet. Die Aufzeichnung wird nicht gespeichert.
 *
 * Mit capture richtet sich die Quelle für die Suche im eigenen Browser ein: Die
 * Erweiterung hat die Testnummer im Portal gesucht, in dem der Benutzer
 * angemeldet ist, und der Server lernt nur, wo in den Antworten die Angebote stehen.
 *
 * @param int $data['id'] Quelle
 * @param string $data['test_number'] Teilenummer, die der Lieferant führt
 * @param string $data['recording'] Aufzeichnung als JSON (optional)
 * @param string $data['capture'] Mitschnitt der Suche im eigenen Browser als JSON (optional)
 * @testdata {"id": 0, "test_number": "1K0615301AA"}
 */
function learnPartSearchSource($data) {
    permit(['customer_vendor_edit', 'customer_vendor_all_edit'], false);
    $db = DbhCompany::begin();
    partSearchAssertEnabled($db);
    set_time_limit(240);
    $source = partSearchLoadSources($db, 's.id = :id', [':id' => (int)($data['id'] ?? 0)])[0] ?? null;
    $number = mb_substr(partSearchText((string)($data['test_number'] ?? '')), 0, 80);
    if (!$source) { resultInfo(false, 'PART_SEARCH_NOT_FOUND', 'Quelle nicht gefunden.'); return; }
    if (mb_strlen(partSearchNormalize($number)) < 3) { resultInfo(false, 'PART_SEARCH_TEST_NUMBER_MISSING', 'Bitte eine Teilenummer zum Testen angeben.'); return; }
    $recording = null;
    if (!empty($data['recording'])) {
        $recording = is_array($data['recording']) ? $data['recording'] : json_decode((string)$data['recording'], true);
        if (!is_array($recording)) { resultInfo(false, 'PART_SEARCH_RECORDING_INVALID', 'Die Aufzeichnung ist nicht lesbar.'); return; }
    }
    $capture = null;
    if (!empty($data['capture'])) {
        $capture = partSearchCapture($data['capture']);
        if (!$capture || !$capture['ok']) { resultInfo(false, 'PART_SEARCH_CAPTURE_INVALID', 'Der Mitschnitt der Erweiterung ist nicht lesbar.'); return; }
    }
    $done = partSearchSetUp($db, $source, $number, $recording, $capture);
    if ($done['ok']) resultInfo(true, '', $done['result']);
    else resultInfo(false, $done['code'], $done['error']);
}

/**
 * Richtet den Abruf einer Quelle ein und speichert ihn — gemeinsam für die
 * Oberfläche (learnPartSearchSource) und die Befehlszeile (cli/part-search-setup.php)
 *
 * @param ApiDatabase $db Firmen-Datenbank
 * @param array $source Quelle aus partSearchLoadSources()
 * @param string $number Teilenummer, die der Lieferant führt
 * @param array|null $recording Aufzeichnung (Erweiterung, HAR); null: der Server öffnet das Portal selbst
 * @param array|null $capture Mitschnitt aus partSearchCapture(): Suche im eigenen Browser einrichten
 * @return array ok, result (offers, engine, ms, notes, …) oder code + error (status, message, notes)
 */
function partSearchSetUp($db, array $source, string $number, ?array $recording, ?array $capture = null): array {
    $failed = fn(string $status, string $message, array $notes = []) =>
        ['ok' => false, 'code' => 'PART_SEARCH_LEARN_FAILED', 'error' => ['status' => $status, 'message' => $message, 'notes' => $notes]];
    $context = ['hints' => partSearchHints($db), 'rates' => partSearchRates($db)];
    $html = '';
    $viaBrowser = $recording === null && $capture === null;
    $captured = [];
    if ($capture !== null) {
        $recording = ['entries' => $capture['entries']];
        $html = $capture['html'];
    }
    if ($viaBrowser) {
        if ($source['url'] === '') return ['ok' => false, 'code' => 'PART_SEARCH_INVALID_URL', 'error' => 'Adresse des Portals fehlt.'];
        [$captured, $error] = partSearchRunOne((function () use ($source, $number) {
            return partSearchBrowserResult(yield partSearchBrowserProcess('learn', $source, $number, 75));
        })(), 80);
        if ($captured && !$captured['ok']) $error = new PartSearchError($captured['status'], $captured['message']);
        if ($error) return $failed($error->status, $error->getMessage());
        $recording = ['entries' => $captured['entries']];
        $html = (string)($captured['html'] ?? '');
    }

    $entries = partSearchEntries($recording);
    // Im eigenen Browser ist der Benutzer schon angemeldet: im Mitschnitt gibt es keine Anmeldung
    $login   = $capture !== null ? ['index' => null, 'username' => '', 'password' => '']
                                 : partSearchFindLogin($entries, $source['username'], $source['password'], $context['hints']);
    $learned = partSearchLearn($entries, $login, $number, $context['hints'], $html);
    if (!$learned['recipe']) {
        // Kam statt der Treffer die Prüfung gegen automatische Zugriffe, liegt es nicht an der Nummer
        if (!empty($captured['blocked'])) return $failed('bot_blocked', 'Das Portal weist automatische Abfragen ab (Schutz gegen Roboter).');
        return $failed('number_not_found', "In den Antworten des Portals kam die Nummer {$number} mit Preis nicht vor. Bitte eine Nummer nehmen, die der Lieferant sicher führt.", $learned['notes']);
    }

    // Beim Aufzeichnen getippte Zugangsdaten übernehmen, wenn noch keine hinterlegt sind
    $source['username'] = $source['username'] ?: $login['username'];
    $source['password'] = $source['password'] ?: $login['password'];
    $options = array_diff_key($source['recipe'] ?? [], array_flip(['version', 'vars', 'steps', 'result', 'browser', 'open']));
    if (isset($source['recipe']['browser'])) $learned['recipe']['browser'] = $source['recipe']['browser'];
    // Suchfeld schon ohne Anmeldung sichtbar: eine abgelaufene Sitzung fiele beim Suchen nicht auf
    if (!empty($captured['open'])) $learned['recipe']['open'] = true;
    // Im eigenen Browser sucht die Erweiterung; der Server braucht nur die Stellen mit den Angeboten
    if ($capture !== null) $learned['recipe']['steps'] = [];
    $source['recipe'] = $learned['recipe'] + $options;
    $source['session_vars'] = null;
    $source['cookies'] = [];
    $source['browser_cookies'] = [];

    // Gegenprobe: erst als einzelne Anfragen (schnell), sonst mit Chrome ohne Fenster
    $result = $error = null;
    $cookies = [];
    $ms = 0;
    if ($capture !== null) {
        // Suche im eigenen Browser: das Gelernte muss die Angebote aus dem Mitschnitt wieder herauslesen
        $source['engine'] = 'client';
        $result = ['offers' => partSearchBrowserOffers($source, $capture, $number, $context)];
        $ms = $capture['ms'];
    } elseif ($learned['replayable'] && $source['recipe']['steps']) {
        $source['engine'] = 'http';
        [$result, $error, $cookies, $ms] = partSearchRunOne(partSearchProve($source, $number, $context), 45);
        if (!empty($result['not_found_ok'])) foreach ($source['recipe']['steps'] as &$step) if ($step['role'] === 'search') $step['not_found_ok'] = true;
        unset($step);
    }
    // Nach abgelehnter Anmeldung kein zweiter Versuch mit denselben Daten
    if ($capture === null && !partSearchHasHit($result) && !($error && $error->status === 'login_failed' && !$viaBrowser) && $source['url'] !== '') {
        $source['engine'] = 'browser';
        [$result, $error, $cookies, $ms] = partSearchRunOne(partSearchBrowser($source, $number, $context), 60);
    }
    if (!partSearchHasHit($result)) {
        return $failed($error ? $error->status : 'verify_failed',
            $error ? $error->getMessage() : 'Der gelernte Abruf findet die Testnummer nicht wieder. Bitte den Ablauf noch einmal aufzeichnen.', $learned['notes']);
    }

    $db->execute(
        "UPDATE part_search_sources_lxcars SET recipe = CAST(:recipe AS jsonb), engine = :engine, preset = NULL, username = :username, secret = :secret,
                test_number = :number, session = NULL, session_at = NULL, mtime = now() WHERE id = :id",
        [':recipe' => json_encode(array_diff_key($source['recipe'], $options), JSON_UNESCAPED_UNICODE), ':engine' => $source['engine'], ':username' => $source['username'],
         ':secret' => secretEncrypt(json_encode(['password' => $source['password'], 'params' => $source['params']])), ':number' => $number, ':id' => $source['id']]);
    partSearchRemember($db, $source, $result, null, $cookies, $ms);
    return ['ok' => true, 'result' => ['offers' => $result['offers'], 'engine' => $source['engine'], 'ms' => $ms, 'notes' => $learned['notes'],
                                       'username' => $source['username'], 'has_password' => $source['password'] !== '',
                                       'client' => $source['engine'] === 'client' ? partSearchClientJob($source) : null]];
}

/**
 * Eingerichtete Quelle mit einer Nummer ausprobieren (hebt auch die Anmeldesperre auf)
 *
 * @param int $data['id'] Quelle
 * @param string $data['test_number'] Teilenummer
 * @testdata {"id": 0, "test_number": "1K0615301AA"}
 */
function testPartSearchSource($data) {
    permit(['customer_vendor_edit', 'customer_vendor_all_edit'], false);
    $db = DbhCompany::begin();
    partSearchAssertEnabled($db);
    set_time_limit(120);
    $source = partSearchLoadSources($db, 's.id = :id', [':id' => (int)($data['id'] ?? 0)])[0] ?? null;
    $number = mb_substr(partSearchText((string)($data['test_number'] ?? '')), 0, 80);
    if (!$source || !$source['recipe']) { resultInfo(false, 'PART_SEARCH_NOT_CONFIGURED', 'Für diese Quelle ist noch kein Abruf eingerichtet.'); return; }
    if (mb_strlen(partSearchNormalize($number)) < 3) { resultInfo(false, 'PART_SEARCH_TEST_NUMBER_MISSING', 'Bitte eine Teilenummer zum Testen angeben.'); return; }
    // Quellen im eigenen Browser testet die Oberfläche über die Erweiterung und readPartSearchCapture
    if ($source['engine'] === 'client') {
        resultInfo(false, 'PART_SEARCH_TEST_FAILED', ['status' => 'client_only', 'message' => 'Diese Quelle wird im Browser des Benutzers abgefragt, nicht vom Server.']);
        return;
    }
    $context = ['hints' => partSearchHints($db), 'rates' => partSearchRates($db)];
    [$result, $error, $cookies, $ms] = partSearchRunOne(partSearchRunSource($source, $number, $context), 60, $source['cookies']);
    partSearchRemember($db, $source, $result, $error, $cookies, $ms);
    if ($error) { resultInfo(false, 'PART_SEARCH_TEST_FAILED', ['status' => $error->status, 'message' => $error->getMessage()]); return; }
    resultInfo(true, '', ['offers' => $result['offers'], 'engine' => $source['engine'], 'ms' => $ms]);
}

/** Eine einzelne Quelle laufen lassen: [Ergebnis, Fehler, Cookies, Millisekunden] */
function partSearchRunOne(Generator $run, int $timeout, array $cookies = []): array {
    $out = [null, null, [], 0];
    partSearchRunAll([['run' => $run, 'timeout' => $timeout, 'cookies' => $cookies]], function ($k, $result, $error, $cookies, $ms) use (&$out) {
        $out = [$result, $error, $cookies, $ms];
    });
    return $out;
}

/**
 * Browser-Erweiterung (Aufzeichnen und Suche im eigenen Browser) als ZIP, zugeschnitten auf diese Adresse
 *
 * @param string $data['origin']  Adresse, unter der OSERP im Browser läuft
 * @param string $data['browser'] firefox oder chrome (auch Edge); Vorgabe chrome
 * @testdata {"origin": "https://erp.example.de", "browser": "firefox"}
 */
function downloadPartSearchExtension($data) {
    // Auch wer nur sucht, braucht die Erweiterung: Quellen im eigenen Browser gehen sonst nicht
    permit(['customer_vendor_edit', 'customer_vendor_all_edit', 'sales_order_edit'], false);
    partSearchAssertEnabled(DbhCompany::begin());
    $browser = ($data['browser'] ?? '') === 'firefox' ? 'firefox' : 'chrome';
    $zip = partSearchExtensionZip((string)($data['origin'] ?? ''), $browser);
    header('Content-Type: application/zip');
    header('Content-Disposition: attachment; filename="oserp-teilesuche-'.$browser.'.zip"');
    header('Content-Length: '.strlen($zip));
    echo $zip;
}

/**
 * Von Mozilla signierte Firefox-Fassung der Erweiterung: liegt sie bereit?
 *
 * Liest nur den Stand, den backend/cli/part-search-extension-sign.php ablegt (state.json).
 * Die Datei selbst liefert backend/webhook/part-search-extension.php ohne Sitzung aus.
 *
 * @param string $data['origin'] Adresse, unter der OSERP im Browser läuft
 * @testdata {"origin": "https://erp.example.de"}
 */
function getPartSearchExtension($data) {
    permit(['customer_vendor_edit', 'customer_vendor_all_edit', 'sales_order_edit'], false);
    partSearchAssertEnabled(DbhCompany::begin());
    try {
        [, $host] = partSearchExtensionOrigin((string)($data['origin'] ?? ''));
    } catch (ApiError $e) {
        resultInfo(false, 'PART_SEARCH_INVALID_URL', $e->getMessage());
        return;
    }
    $dir = partSearchExtensionHostDir($host);
    $state = $dir !== null ? partSearchExtensionState($dir) : null;
    $signed = $state !== null && $state['path'] !== null;
    resultInfo(true, '', ['results' => [
        'signed'         => $signed,
        'version'        => $signed ? (string)$state['version'] : null,
        'url'            => $signed ? '/webhook/part-search-extension.php?f=xpi&v='.rawurlencode((string)$state['version']) : null,
        'pending'        => $state !== null && !empty($state['pending']),
        'source_version' => partSearchExtensionSourceVersion(),
    ]]);
}
