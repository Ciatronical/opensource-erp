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
    $row = $db->getOne("SELECT to_regclass('public.part_search_sources_lxcars') AS t,
                               (SELECT value FROM defaults_oserp WHERE key = 'feature_part_search') AS feature");
    if (empty($row['t'])) throw new ApiError('PART_SEARCH_SCHEMA_MISSING', 'Das Datenbank-Update für die Teilesuche steht noch aus.');
    if ($row['feature'] !== null && !in_array(strtolower((string)$row['feature']), ['1', 'true', 't'], true)) {
        throw new ApiError('PART_SEARCH_DISABLED', 'Die Teilesuche ist in der Firmenkonfiguration ausgeschaltet.');
    }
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
        'url'          => (string)$row['url'],
        'username'     => (string)$row['username'],
        'password'     => (string)($secret['password'] ?? ''),
        'params'       => $secret['params'] ?? [],
        'preset'       => $row['preset'],
        'engine'       => $row['engine'],
        'recipe'       => is_array($recipe) ? array_merge($recipe, array_filter($options, fn($v) => $v !== null && $v !== '')) : null,
        'session_vars' => is_array($session) ? ($session['vars'] ?? []) : null,
        'cookies'      => is_array($session) ? ($session['cookies'] ?? []) : [],
        'last_status'  => $row['last_status'],
    ];
}

/** Liest Quellen; eine abgelaufene Sitzung zählt nicht mehr */
function partSearchLoadSources($db, string $where, array $params = []): array {
    $hours = PART_SEARCH_SESSION_HOURS;
    return array_map('partSearchSource', $db->getAll(
        "SELECT s.id, s.vendor_id, s.name, v.name AS vendor_name, s.stage, s.url, s.username, s.secret, s.preset, s.engine, s.options, s.last_status,
                COALESCE(s.recipe, p.recipe) AS recipe,
                CASE WHEN s.session_at > now() - interval '{$hours} hours' THEN s.session END AS session
           FROM part_search_sources_lxcars s
           LEFT JOIN vendor v ON v.id = s.vendor_id
           LEFT JOIN part_search_presets_lxcars p ON p.name = s.preset
          WHERE {$where}
          ORDER BY s.stage, COALESCE(v.name, s.name)", $params));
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
    $session = $result && $source['engine'] === 'http' && ($cookies || !empty($result['vars']))
        ? secretEncrypt(json_encode(['cookies' => $cookies, 'vars' => $result['vars'] ?? []])) : null;
    $db->execute(
        "UPDATE part_search_sources_lxcars
            SET last_status = :status, last_message = :message, last_run_at = now(), last_ms = :ms,
                last_ok_at = CASE WHEN CAST(:ok AS boolean) THEN now() ELSE last_ok_at END,
                session = CASE WHEN CAST(:keep AS boolean) THEN session ELSE :session END,
                session_at = CASE WHEN CAST(:fresh AS boolean) THEN now() ELSE session_at END
          WHERE id = :id",
        [':status' => $error ? $error->status : 'ok', ':message' => $error ? mb_substr($error->getMessage(), 0, 500) : null, ':ms' => $ms,
         ':ok' => $error ? 'f' : 't', ':keep' => $session === null && (!$error || $error->status !== 'login_failed') ? 't' : 'f',
         ':session' => $session, ':fresh' => $session !== null && !empty($result['logged_in']) ? 't' : 'f', ':id' => $source['id']]
    );
}

// ── Suche im Auftrag ──

/**
 * Teil online suchen; die Antwort kommt zeilenweise (NDJSON), je Quelle sobald sie fertig ist
 *
 * Ablauf: eigener Bestand und alle Lieferanten gleichzeitig → nichts lieferbar:
 * eBay und weitere Shops gleichzeitig → nichts gefunden: KI-Websuche. Eine
 * Bezeichnung statt einer Nummer geht direkt an die KI, die mit den
 * Fahrzeugdaten passende Nummern ermittelt.
 *
 * Zeilen: {type: start|source|stage|done, …}
 *
 * @param string $data['query'] Teilenummer oder Bezeichnung
 * @param int $data['c_id'] Fahrzeug des Auftrags (optional, für Bezeichnungen)
 * @param string $data['from'] 'web' oder 'ai': erst ab dieser Stufe suchen (optional)
 * @testdata {"query": "1K0615301AA", "c_id": 0}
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
    $card = fn($s) => ['id' => $s['id'], 'name' => $s['name'], 'vendor_id' => $s['vendor_id'], 'stage' => $s['stage'],
                         'url' => $s['preset'] ? null : $s['url']];

    $own = $from === '' ? partSearchOwnParts($db, $query, $isNumber) : [];
    $emit(['type' => 'start', 'query' => $query, 'is_number' => $isNumber, 'own' => $own,
           'markup' => $tax['markup'] === null ? null : (float)$tax['markup'],
           'sources' => $from === '' ? array_map($card, $suppliers) : []]);

    $hit = $aiHit = false;
    $run = function (array $list) use ($db, $query, $context, $emit, &$hit) {
        $jobs = [];
        foreach ($list as $source) {
            // Nach abgelehnter Anmeldung nicht weiter probieren: das Portal würde den Zugang sperren
            if ($source['last_status'] === 'login_failed') {
                $emit(['type' => 'source', 'id' => $source['id'], 'status' => 'login_failed', 'offers' => [],
                       'message' => 'Anmeldung zuletzt abgelehnt. Bitte Zugangsdaten prüfen und die Quelle neu testen.']);
                continue;
            }
            $jobs[$source['id']] = ['run' => partSearchRunSource($source, $query, $context), 'cookies' => $source['cookies'],
                                    'timeout' => $source['engine'] === 'browser' ? 45 : 20, 'source' => $source];
        }
        partSearchRunAll($jobs, function ($id, $result, $error, $cookies, $ms) use ($db, $jobs, $emit, &$hit) {
            if ($error && $error->status === 'cancelled') return;
            partSearchRemember($db, $jobs[$id]['source'], $result, $error, $cookies, $ms);
            $offers = $result['offers'] ?? [];
            // Ausverkauftes hilft nicht weiter; ohne Angabe zum Bestand entscheidet der Benutzer
            foreach ($offers as $offer) if ($offer['available'] !== false) $hit = true;
            $emit(['type' => 'source', 'id' => $id, 'status' => $error ? $error->status : 'ok',
                   'message' => $error ? $error->getMessage() : '', 'offers' => $offers, 'ms' => $ms]);
        }, fn() => connection_aborted());
    };

    // Stufe 1: Lieferanten
    if ($from === '' && $suppliers) $run($suppliers);
    $hit = $hit || (bool)array_filter($own, fn($p) => $isNumber && $p['onhand'] > 0);

    // Stufe 2: eBay und weitere Shops
    if (!$hit && $isNumber && $from !== 'ai' && $shops && !connection_aborted()) {
        $emit(['type' => 'stage', 'stage' => 'web', 'sources' => array_map($card, $shops)]);
        $run($shops);
    }

    // Stufe 3: KI-Websuche
    $aiPossible = trim($config['anthropic_api_key'] ?? '') !== '' && aiExternalEnabled($config);
    if (!$hit && $aiPossible && !connection_aborted()) {
        $vehicle = $isNumber ? null : partSearchVehicle($db, (int)($data['c_id'] ?? 0));
        $emit(['type' => 'stage', 'stage' => 'ai', 'sources' => [['id' => 'ai', 'name' => 'Claude', 'vendor_id' => null, 'stage' => 3]]]);
        partSearchRunAll(['ai' => ['run' => partSearchAi($config, $query, $vehicle, $context), 'timeout' => 150]],
            function ($id, $result, $error, $cookies, $ms) use ($emit, &$aiHit) {
                $aiHit = !empty($result['offers']) || !empty($result['numbers']);
                $emit(['type' => 'source', 'id' => 'ai', 'status' => $error ? $error->status : 'ok',
                       'message' => $error ? $error->getMessage() : '', 'ms' => $ms] + ($result ?? ['offers' => []]));
            },
            fn() => connection_aborted());
    }
    $emit(['type' => 'done', 'hit' => $hit || $aiHit, 'ai_possible' => $aiPossible, 'web_possible' => (bool)$shops]);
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
 * Quellen mit Zustand und die Vorlagen laden; Passwörter bleiben auf dem Server
 *
 * @param int $data['vendor_id'] nur die Quelle dieses Lieferanten (optional)
 * @testdata {}
 */
function getPartSearchSources($data) {
    permit(['customer_vendor_edit', 'customer_vendor_all_edit'], false);
    $db = DbhCompany::begin();
    partSearchAssertEnabled($db);
    $vendorId = (int)($data['vendor_id'] ?? 0);
    $rows = $db->getAll(
        "SELECT s.id, s.vendor_id, COALESCE(v.name, s.name) AS name, s.stage, s.active, s.url, s.username, s.secret, s.preset, s.engine, s.options,
                s.test_number, s.last_status, s.last_message, to_char(s.last_run_at, 'YYYY-MM-DD\"T\"HH24:MI:SS') AS last_run_at,
                to_char(s.last_ok_at, 'YYYY-MM-DD\"T\"HH24:MI:SS') AS last_ok_at, s.last_ms,
                (s.recipe IS NOT NULL OR s.preset IS NOT NULL) AS configured
           FROM part_search_sources_lxcars s LEFT JOIN vendor v ON v.id = s.vendor_id
          WHERE CAST(:v AS integer) = 0 OR s.vendor_id = CAST(:v2 AS integer)
          ORDER BY s.stage, COALESCE(v.name, s.name)", [':v' => $vendorId, ':v2' => $vendorId]);
    foreach ($rows as &$row) {
        $secret = json_decode(secretDecrypt($row['secret'] ?? ''), true) ?: [];
        unset($row['secret']);
        $row['has_password'] = ($secret['password'] ?? '') !== '';
        $row['has_params']   = array_keys(array_filter($secret['params'] ?? [], fn($v) => $v !== ''));
        $row['options']      = json_decode($row['options'], true) ?: (object)[];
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
    resultInfo(true, '', ['sources' => $rows, 'presets' => $presets, 'vendor' => $vendor, 'vendors' => $vendors]);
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
    if ($old) {
        $db->execute("UPDATE part_search_sources_lxcars
                         SET name = :name, active = CAST(:active AS boolean), url = :url, username = :username, secret = :secret,
                             recipe = CASE WHEN CAST(:preset_set AS boolean) THEN NULL ELSE recipe END,
                             engine = CASE WHEN CAST(:preset_set2 AS boolean) THEN 'http' ELSE engine END,
                             preset = :preset, options = CAST(:options AS jsonb), test_number = NULLIF(:test_number, ''), mtime = now()
                             ".($changed ? ', session = NULL, session_at = NULL, last_status = NULL, last_message = NULL' : '')."
                       WHERE id = :id", $params + [':id' => $old['id'], ':preset_set' => $preset ? 't' : 'f', ':preset_set2' => $preset ? 't' : 'f']);
        $id = (int)$old['id'];
    } else {
        $row = $db->getOne("INSERT INTO part_search_sources_lxcars (vendor_id, name, stage, active, url, username, secret, preset, options, test_number, employee_id)
                            VALUES (:vendor_id, :name, :stage, CAST(:active AS boolean), :url, :username, :secret, :preset, CAST(:options AS jsonb), NULLIF(:test_number, ''), :employee)
                            RETURNING id", $params + [':vendor_id' => $vendorId, ':stage' => $vendorId ? 1 : 2, ':employee' => mitarbeiterId($data)]);
        $id = (int)$row['id'];
    }
    resultInfo(true, '', ['id' => $id]);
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
 * @param int $data['id'] Quelle
 * @param string $data['test_number'] Teilenummer, die der Lieferant führt
 * @param string $data['recording'] Aufzeichnung als JSON (optional)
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

    $context = ['hints' => partSearchHints($db), 'rates' => partSearchRates($db)];
    $html = '';
    $viaBrowser = empty($data['recording']);
    if ($viaBrowser) {
        if ($source['url'] === '') { resultInfo(false, 'PART_SEARCH_INVALID_URL', 'Adresse des Portals fehlt.'); return; }
        [$captured, $error] = partSearchRunOne((function () use ($source, $number) {
            return partSearchBrowserResult(yield partSearchBrowserProcess('learn', $source, $number, 75));
        })(), 80);
        if ($captured && !$captured['ok']) $error = new PartSearchError($captured['status'], $captured['message']);
        if ($error) { resultInfo(false, 'PART_SEARCH_LEARN_FAILED', ['status' => $error->status, 'message' => $error->getMessage()]); return; }
        $recording = ['entries' => $captured['entries']];
        $html = (string)($captured['html'] ?? '');
    } else {
        $recording = is_array($data['recording']) ? $data['recording'] : json_decode((string)$data['recording'], true);
        if (!is_array($recording)) { resultInfo(false, 'PART_SEARCH_RECORDING_INVALID', 'Die Aufzeichnung ist nicht lesbar.'); return; }
    }

    $entries = partSearchEntries($recording);
    $login   = partSearchFindLogin($entries, $source['username'], $source['password'], $context['hints']);
    $learned = partSearchLearn($entries, $login, $number, $context['hints'], $html);
    if (!$learned['recipe']) {
        resultInfo(false, 'PART_SEARCH_LEARN_FAILED', ['status' => 'number_not_found', 'notes' => $learned['notes'],
            'message' => "In den Antworten des Portals kam die Nummer {$number} mit Preis nicht vor. Bitte eine Nummer nehmen, die der Lieferant sicher führt."]);
        return;
    }

    // Beim Aufzeichnen getippte Zugangsdaten übernehmen, wenn noch keine hinterlegt sind
    $source['username'] = $source['username'] ?: $login['username'];
    $source['password'] = $source['password'] ?: $login['password'];
    $options = array_diff_key($source['recipe'] ?? [], array_flip(['version', 'vars', 'steps', 'result', 'browser']));
    if (isset($source['recipe']['browser'])) $learned['recipe']['browser'] = $source['recipe']['browser'];
    $source['recipe'] = $learned['recipe'] + $options;
    $source['session_vars'] = null;
    $source['cookies'] = [];

    // Gegenprobe: erst als einzelne Anfragen (schnell), sonst mit Chrome ohne Fenster
    $result = $error = null;
    $cookies = [];
    $ms = 0;
    if ($learned['replayable'] && $source['recipe']['steps']) {
        $source['engine'] = 'http';
        [$result, $error, $cookies, $ms] = partSearchRunOne(partSearchProve($source, $number, $context), 45);
        if (!empty($result['not_found_ok'])) foreach ($source['recipe']['steps'] as &$step) if ($step['role'] === 'search') $step['not_found_ok'] = true;
        unset($step);
    }
    // Nach abgelehnter Anmeldung kein zweiter Versuch mit denselben Daten
    if (!partSearchHasHit($result) && !($error && $error->status === 'login_failed' && !$viaBrowser) && $source['url'] !== '') {
        $source['engine'] = 'browser';
        [$result, $error, $cookies, $ms] = partSearchRunOne(partSearchBrowser($source, $number, $context), 60);
    }
    if (!partSearchHasHit($result)) {
        resultInfo(false, 'PART_SEARCH_LEARN_FAILED', ['status' => $error ? $error->status : 'verify_failed', 'notes' => $learned['notes'],
            'message' => $error ? $error->getMessage() : 'Der gelernte Abruf findet die Testnummer nicht wieder. Bitte den Ablauf noch einmal aufzeichnen.']);
        return;
    }

    $db->execute(
        "UPDATE part_search_sources_lxcars SET recipe = CAST(:recipe AS jsonb), engine = :engine, preset = NULL, username = :username, secret = :secret,
                test_number = :number, session = NULL, session_at = NULL, mtime = now() WHERE id = :id",
        [':recipe' => json_encode(array_diff_key($source['recipe'], $options), JSON_UNESCAPED_UNICODE), ':engine' => $source['engine'], ':username' => $source['username'],
         ':secret' => secretEncrypt(json_encode(['password' => $source['password'], 'params' => $source['params']])), ':number' => $number, ':id' => $source['id']]);
    partSearchRemember($db, $source, $result, null, $cookies, $ms);
    resultInfo(true, '', ['offers' => $result['offers'], 'engine' => $source['engine'], 'ms' => $ms, 'notes' => $learned['notes'],
                          'username' => $source['username'], 'has_password' => $source['password'] !== '']);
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
 * Browser-Erweiterung zum Aufzeichnen als ZIP, zugeschnitten auf diese Adresse
 *
 * @testdata {}
 */
function downloadPartSearchExtension($data) {
    permit(['customer_vendor_edit', 'customer_vendor_all_edit'], false);
    partSearchAssertEnabled(DbhCompany::begin());
    $zip = partSearchExtensionZip((string)($data['origin'] ?? ''));
    header('Content-Type: application/zip');
    header('Content-Disposition: attachment; filename="oserp-teilesuche-erweiterung.zip"');
    header('Content-Length: '.strlen($zip));
    echo $zip;
}
