<?php
// backend/api/trading/lib/broker_kraken_futures.php

/**
 * Kraken Futures (Terminmarkt): Dauerkontrakte PF_*USD
 *
 * Dokumentation: https://docs.kraken.com/api/docs/guides/futures-rest und die
 * Referenz unter https://docs.kraken.com/api/docs/futures-api/trading/ — verwendet werden
 *   öffentlich  GET /derivatives/api/v3/instruments, /tickers, /tickers/{symbol}
 *   privat      GET /accounts, /openpositions, /openorders, /fills
 *               POST /sendorder, /cancelorder, /cancelallorders
 *
 * Anmeldung laut Dokumentation: Kopfzeilen APIKey, Nonce und
 *   Authent = Base64( HMAC-SHA512( SHA256(postData + Nonce + endpointPath), Base64-dekodiertes Secret ) )
 * endpointPath beginnt hinter /derivatives (Beispiel der Dokumentation: /api/v3/orderbook),
 * postData ist die URL-kodierte Parameterzeile, so wie sie gesendet wird.
 *
 * Was ein Dauerkontrakt ist: kein Coin, sondern eine Wette auf den Kurs mit
 * hinterlegter Sicherheit. Kaufen und Leerverkaufen sind gleichberechtigt, es
 * wird nichts geliehen; dafür fliesst stündlich die Finanzierungsrate zwischen
 * Käufern und Leerverkäufern. Die Kontrakte notieren in US-Dollar.
 *
 * Entscheidungen dieses Adapters:
 *   - Kein Hebel. Kraken verlangt nur 1–2 % Sicherheit; ohne Bremse wären 50-fach
 *     gehebelte Positionen möglich. Vor jeder Order, die eine Position vergrössert,
 *     liest der Adapter Kontowert und offene Positionen und lehnt ab, wenn der Wert
 *     aller Positionen danach über dem Kontowert bei Kraken läge (MAX_LEVERAGE = 1).
 *   - Jede Order, die abbauen soll, geht mit reduceOnly hinaus („orders that would
 *     increase a position are rejected“): ein Verkauf ohne open_short kann nie einen
 *     Leerverkauf eröffnen, eine Eindeckung nie eine Kaufposition.
 *   - Leerverkauf nur, wenn der Benutzer ihn an der Verbindung eingeschaltet hat
 *     (derselbe Schalter wie der Margin-Handel bei Kraken Spot).
 *   - Kurse in Euro: Das Handelssystem rechnet in Euro, die Kontrakte in Dollar.
 *     Umgerechnet wird mit dem Kraken-Kontrakt PF_EURUSD (Mark-Preis). Stückzahlen
 *     sind echte Coin-Mengen (Kontraktgrösse 1); nur Preise werden umgerechnet.
 *   - Orderstatus aus /openorders und /fills. /orders/status kennt abgeschlossene
 *     Orders laut Dokumentation nur fünf Sekunden lang und scheidet deshalb aus.
 *   - Gebühren und Finanzierungszahlungen stehen in keiner der benutzten Antworten
 *     (fills hat laut Referenz kein Gebührenfeld). Der Adapter meldet fee = 0; der
 *     tatsächliche Kontowert bei Kraken steht in marginStatus().
 *   - Umgebung „Testumgebung“: Die Dokumentation nennt demo-futures.kraken.com. Dieser
 *     Host leitete am 30.11.2026 jeden API-Aufruf auf eine Werbeseite um und wird
 *     deshalb NICHT benutzt. Stattdessen gilt wie bei Kraken Spot: gelesen wird am
 *     echten Konto, Orders werden vollständig geprüft, aber nicht gesendet.
 *
 * Gegen nachgestellte Antworten getestet, NICHT gegen ein echtes Konto.
 */
class TradingKrakenFuturesBroker implements TradingMarginBroker {
    const HOST = 'https://futures.kraken.com';

    /** Vor diesem Teil des Pfads endet, was in die Signatur eingeht */
    const PREFIX = '/derivatives';

    /** Kontrakt für die Umrechnung Dollar → Euro */
    const FX_SYMBOL = 'PF_EURUSD';

    /** Höchstes Verhältnis Positionswert / Kontowert bei Kraken; 1 = kein Hebel */
    const MAX_LEVERAGE = 1.0;

    /** sendStatus.status, bei denen eine Order angenommen wurde */
    const ACCEPTED = ['placed', 'partiallyFilled', 'filled'];

    private $key;
    private $secret;
    private $live;
    private $short;
    /** @var array|null Kontrakte [symbol => Eintrag], für die Dauer eines Laufs */
    private $instruments = null;
    /** @var array [float Kurs, int Zeit] des Umrechnungskurses */
    private $fx = [0.0, 0];

    public function __construct(string $key, string $secret, bool $live, bool $short = false) {
        $this->key = $key;
        $this->secret = $secret;
        $this->live = $live;
        $this->short = $short;
    }

    public function marginEnabled(): bool {
        return $this->short;
    }

    public function capabilities(string $venueSymbol = ''): array {
        return ['market', 'limit', 'stop', 'stop_limit', 'trailing_stop'];
    }

    /**
     * Signatur eines privaten Aufrufs
     *
     * @param string $endpointPath Pfad ab /api/v3, z. B. /api/v3/sendorder
     * @param string $nonce        Nonce
     * @param string $postData     URL-kodierte Parameterzeile (leer, wenn es keine Parameter gibt)
     * @param string $secret       API-Secret (Base64)
     * @return string Base64-Signatur für die Kopfzeile Authent
     */
    public static function sign(string $endpointPath, string $nonce, string $postData, string $secret): string {
        return base64_encode(hash_hmac('sha512', hash('sha256', $postData . $nonce . $endpointPath, true), base64_decode($secret), true));
    }

    /**
     * API-Aufruf
     *
     * @param string $method   GET | POST
     * @param string $endpoint z. B. sendorder
     * @param array  $params   Parameter (GET: in der Adresse, POST: im Rumpf)
     * @param bool   $private  true = signiert
     * @return array Dekodierte Antwort (result = success)
     * @throws RuntimeException bei einem Fehler der API
     */
    private function call(string $method, string $endpoint, array $params = [], bool $private = true): array {
        $path = '/api/v3/' . $endpoint;
        $postData = http_build_query($params, '', '&', PHP_QUERY_RFC3986);
        $headers = [];
        if ($private) {
            $nonce = (string)(int)(microtime(true) * 1000);
            $headers = ['APIKey: ' . $this->key, 'Nonce: ' . $nonce, 'Authent: ' . self::sign($path, $nonce, $postData, $this->secret)];
        }
        $url = self::HOST . self::PREFIX . $path;
        if ($method === 'GET') {
            [$code, $body] = TradingHttp::request('GET', $url . ($postData !== '' ? '?' . $postData : ''), $headers);
        } else {
            $headers[] = 'Content-Type: application/x-www-form-urlencoded';
            [$code, $body] = TradingHttp::request($method, $url, $headers, $postData);
        }
        $data = json_decode($body, true);
        if (!is_array($data)) throw new RuntimeException('Kraken Futures: unlesbare Antwort (HTTP ' . $code . ')');
        if (($data['result'] ?? '') !== 'success') {
            throw new RuntimeException('Kraken Futures: ' . (string)($data['error'] ?? ('HTTP ' . $code)));
        }
        return $data;
    }

    /**
     * Eintrag eines Kontrakts aus /instruments
     *
     * @param string $symbol z. B. PF_XBTUSD
     * @return array
     * @throws RuntimeException wenn der Kontrakt unbekannt oder nicht handelbar ist
     */
    private function instrument(string $symbol): array {
        if ($this->instruments === null) {
            $this->instruments = [];
            foreach ($this->call('GET', 'instruments', [], false)['instruments'] ?? [] as $i) {
                if (is_array($i) && isset($i['symbol'])) $this->instruments[$i['symbol']] = $i;
            }
        }
        $i = $this->instruments[$symbol] ?? null;
        if (!$i || empty($i['tradeable'])) throw new RuntimeException('Kraken Futures: ' . $symbol . ' ist nicht handelbar');
        // Stückzahlen sind nur dann Coin-Mengen, wenn ein Kontrakt genau ein Stück gross ist
        if ((float)($i['contractSize'] ?? 0) != 1.0) throw new RuntimeException('Kraken Futures: ' . $symbol . ' hat eine Kontraktgrösse ungleich 1');
        return $i;
    }

    /**
     * Kleinster Hebel, mit dem sich der Kontrakt leerverkaufen lässt — hier immer 1 (kein Hebel)
     *
     * @param string $venueSymbol Kontrakt
     * @param string $side        buy | sell
     * @return int
     * @throws RuntimeException wenn der Kontrakt nicht handelbar ist
     */
    public function minLeverage(string $venueSymbol, string $side): int {
        $this->instrument($venueSymbol);
        return 1;
    }

    /**
     * US-Dollar je Euro (Mark-Preis von PF_EURUSD), höchstens eine Minute alt
     *
     * @return float
     * @throws RuntimeException ohne brauchbaren Kurs
     */
    public function fx(): float {
        if (time() - $this->fx[1] > 60) {
            $t = $this->call('GET', 'tickers/' . self::FX_SYMBOL, [], false)['ticker'] ?? [];
            $rate = (float)($t['markPrice'] ?? 0);
            // Schutz vor einem unsinnigen Kurs: alles ausserhalb 0,5–2 Dollar je Euro wird verworfen
            if ($rate < 0.5 || $rate > 2.0) throw new RuntimeException('Kraken Futures: kein brauchbarer Kurs für ' . self::FX_SYMBOL);
            $this->fx = [$rate, time()];
        }
        return $this->fx[0];
    }

    public function getQuote(string $venueSymbol): array {
        $t = $this->call('GET', 'tickers/' . rawurlencode($venueSymbol), [], false)['ticker'] ?? [];
        $bid = (float)($t['bid'] ?? 0);
        $ask = (float)($t['ask'] ?? 0);
        if ($bid <= 0 || $ask <= 0) throw new RuntimeException('Kraken Futures: kein Kurs für ' . $venueSymbol);
        $fx = $this->fx();
        return ['bid' => $bid / $fx, 'ask' => $ask / $fx, 'price' => ($bid + $ask) / 2 / $fx, 'ts' => time()];
    }

    /**
     * Sammelkonto mit mehreren Sicherheiten („flex“) — nur dort werden die PF-Kontrakte gehandelt
     *
     * @return array
     * @throws RuntimeException wenn Kraken kein solches Konto meldet
     */
    private function flex(): array {
        $flex = $this->call('GET', 'accounts')['accounts']['flex'] ?? null;
        if (!is_array($flex)) throw new RuntimeException('Kraken Futures: kein Multi-Collateral-Konto (flex) gefunden');
        return $flex;
    }

    public function getBalances(): array {
        $out = [];
        foreach ($this->flex()['currencies'] ?? [] as $currency => $c) {
            $out[(string)$currency] = (float)($c['quantity'] ?? 0);
        }
        return $out;
    }

    /**
     * Offene Positionen: [symbol => Stückzahl], negativ = leerverkauft
     *
     * @return array
     */
    private function positions(): array {
        $out = [];
        foreach ($this->call('GET', 'openpositions')['openPositions'] ?? [] as $p) {
            if (!is_array($p) || !isset($p['symbol'])) continue;
            $size = abs((float)($p['size'] ?? 0));
            $out[$p['symbol']] = ($out[$p['symbol']] ?? 0.0) + (($p['side'] ?? '') === 'short' ? -$size : $size);
        }
        return $out;
    }

    public function getPositionQty(string $venueSymbol): float {
        return max($this->positions()[$venueSymbol] ?? 0.0, 0.0);
    }

    public function getShortQty(string $venueSymbol): float {
        return max(-($this->positions()[$venueSymbol] ?? 0.0), 0.0);
    }

    /**
     * Wert aller offenen Positionen in Dollar (Beträge, zum Mark-Preis)
     *
     * @param array $positions [symbol => Stückzahl]
     * @return float
     * @throws RuntimeException wenn für eine Position kein Mark-Preis vorliegt
     */
    private function notional(array $positions): float {
        $positions = array_filter($positions, fn($q) => $q != 0.0);
        if (!$positions) return 0.0;
        $marks = [];
        foreach ($this->call('GET', 'tickers', [], false)['tickers'] ?? [] as $t) {
            if (is_array($t) && isset($t['symbol'], $t['markPrice'])) $marks[$t['symbol']] = (float)$t['markPrice'];
        }
        $sum = 0.0;
        foreach ($positions as $symbol => $qty) {
            if (empty($marks[$symbol])) throw new RuntimeException('Kraken Futures: kein Mark-Preis für ' . $symbol);
            $sum += abs($qty) * $marks[$symbol];
        }
        return $sum;
    }

    /**
     * Stand des Kontos, in Euro
     *
     * margin_level ist hier Kontowert / Wert aller Positionen in Prozent (100 = Positionen so gross wie der
     * Kontowert), null ohne offene Position — NICHT Krakens eigene Kennzahl: gemessen an der hinterlegten
     * Mindestsicherheit von 1–2 % sähe jedes Konto sicher aus.
     *
     * @return array equity, margin, free_margin, margin_level, unrealized_funding
     */
    public function marginStatus(): array {
        $flex = $this->flex();
        $fx = $this->fx();
        $equityUsd = (float)($flex['portfolioValue'] ?? 0);
        $notional = $this->notional($this->positions());
        return [
            'equity' => $equityUsd / $fx,
            'margin' => (float)($flex['initialMargin'] ?? 0) / $fx,
            'free_margin' => (float)($flex['availableMargin'] ?? 0) / $fx,
            'margin_level' => $notional > 0 ? $equityUsd / $notional * 100 : null,
            'unrealized_funding' => (float)($flex['unrealizedFunding'] ?? 0) / $fx,
        ];
    }

    /**
     * Rundet auf ein Raster ab
     *
     * @param float $value    Wert
     * @param int   $decimals Nachkommastellen
     * @return float
     */
    private static function floorTo(float $value, int $decimals): float {
        $f = 10 ** $decimals;
        return floor($value * $f + 1e-9) / $f;
    }

    /**
     * Preis in Euro → Dollar, auf die Preisstufe des Kontrakts gerundet
     *
     * @param mixed $eur  Preis in Euro
     * @param array $ins  Kontrakt
     * @return string
     */
    private function usd($eur, array $ins): string {
        $tick = (float)($ins['tickSize'] ?? 0);
        $price = (float)$eur * $this->fx();
        if ($tick > 0) $price = round($price / $tick) * $tick;
        return self::num($price);
    }

    public function placeOrder(array $order): array {
        $types = ['market' => 'mkt', 'limit' => 'lmt', 'stop' => 'stp', 'stop_limit' => 'stp', 'trailing_stop' => 'trailing_stop'];
        if (!isset($types[$order['order_type']])) throw new RuntimeException('Kraken Futures: Orderart nicht unterstützt: ' . $order['order_type']);
        $symbol = (string)$order['venue_symbol'];
        $ins = $this->instrument($symbol);

        $effect = (string)($order['position_effect'] ?? '');
        if ($effect !== '') {
            if (!$this->short) throw new RuntimeException('Kraken Futures: Leerverkauf ist für diese Verbindung nicht eingeschaltet');
            if (!in_array([$effect, $order['side']], [['open_short', 'sell'], ['close_short', 'buy']], true)) {
                throw new RuntimeException('Kraken Futures: unzulässige Order (' . $effect . ' / ' . $order['side'] . ')');
            }
        }
        // Eine Position vergrössern nur zwei Orders: der Kauf ohne Kennzeichnung und der gekennzeichnete Leerverkauf.
        // Alles andere (Verkauf aus dem Bestand, Eindeckung, Schutzstopps) darf nur abbauen.
        $opens = ($order['side'] === 'buy' && $effect === '') || $effect === 'open_short';
        // Ein Stopp schützt immer eine bestehende Position
        if (in_array($order['order_type'], ['stop', 'stop_limit', 'trailing_stop'], true)) $opens = false;

        $size = self::floorTo((float)$order['qty'], (int)($ins['contractValueTradePrecision'] ?? 0));
        if ($size <= 0) throw new RuntimeException('Kraken Futures: Menge unter der kleinsten handelbaren Einheit von ' . $symbol);

        $params = ['orderType' => $types[$order['order_type']], 'symbol' => $symbol, 'side' => $order['side'], 'size' => self::num($size),
                   'cliOrdId' => (string)$order['client_order_id'], 'reduceOnly' => $opens ? 'false' : 'true'];
        switch ($order['order_type']) {
            case 'limit':      $params['limitPrice'] = $this->usd($order['limit_price'], $ins); break;
            case 'stop':       $params['stopPrice'] = $this->usd($order['stop_price'], $ins); $params['triggerSignal'] = 'mark'; break;
            case 'stop_limit': $params['stopPrice'] = $this->usd($order['stop_price'], $ins); $params['limitPrice'] = $this->usd($order['limit_price'], $ins);
                               $params['triggerSignal'] = 'mark'; break;
            case 'trailing_stop':
                $params['trailingStopMaxDeviation'] = self::num(min(max((float)$order['trail_percent'], 0.1), 50.0));
                $params['trailingStopDeviationUnit'] = 'PERCENT';
                $params['triggerSignal'] = 'mark';
                break;
        }

        // Kein Hebel: Wert aller Positionen nach dieser Order höchstens der Kontowert bei Kraken
        if ($opens) {
            $equity = (float)($this->flex()['portfolioValue'] ?? 0);
            $t = $this->call('GET', 'tickers/' . rawurlencode($symbol), [], false)['ticker'] ?? [];
            $mark = (float)($t['markPrice'] ?? 0);
            if ($mark <= 0) throw new RuntimeException('Kraken Futures: kein Mark-Preis für ' . $symbol);
            $after = $this->notional($this->positions()) + $size * $mark;
            if ($equity <= 0 || $after > $equity * self::MAX_LEVERAGE) {
                return ['broker_order_id' => '', 'status' => 'rejected', 'filled_qty' => 0.0, 'avg_price' => null, 'fee' => 0.0,
                        'message' => sprintf('Kein Hebel: Positionen wären %.0f USD bei %.0f USD Kontowert bei Kraken', $after, $equity)];
            }
        }

        if (!$this->live) {
            // Testumgebung: alles geprüft, nichts gesendet — es entsteht keine Order
            return ['broker_order_id' => '', 'status' => 'canceled', 'filled_qty' => 0.0, 'avg_price' => null, 'fee' => 0.0,
                    'message' => 'Geprüft, nicht gesendet (Testumgebung): ' . http_build_query($params, '', ' ')];
        }

        $data = $this->call('POST', 'sendorder', $params);
        $s = $data['sendStatus'] ?? null;
        if (!is_array($s) || !isset($s['status'])) throw new TradingHttpUncertain('Kraken Futures: Antwort ohne sendStatus');
        if (!in_array($s['status'], self::ACCEPTED, true)) {
            return ['broker_order_id' => (string)($s['order_id'] ?? ''), 'status' => 'rejected', 'filled_qty' => 0.0, 'avg_price' => null, 'fee' => 0.0,
                    'message' => 'Kraken Futures: ' . $s['status']];
        }
        $filled = 0.0;
        $cost = 0.0;
        foreach ($s['orderEvents'] ?? [] as $e) {
            if (!is_array($e) || ($e['type'] ?? '') !== 'EXECUTION') continue;
            $filled += (float)($e['amount'] ?? 0);
            $cost += (float)($e['amount'] ?? 0) * (float)($e['price'] ?? 0);
        }
        // Die Markt-Order ist bei Kraken sofort-oder-gar-nicht (mit 1 % Preisschutz): was nicht ausgeführt ist, verfällt
        $immediate = $order['order_type'] === 'market';
        $full = $filled >= $size - 1e-9;
        $status = $full ? 'filled' : ($immediate ? 'canceled' : ($filled > 0 ? 'partially_filled' : 'submitted'));
        return ['broker_order_id' => (string)($s['order_id'] ?? ''), 'status' => $status, 'filled_qty' => $filled,
                'avg_price' => $filled > 0 ? $cost / $filled / $this->fx() : null, 'fee' => 0.0,
                'message' => $immediate && !$full ? 'Nur teilweise ausgeführt, Rest verfallen' : '', 'qty' => $size];
    }

    /**
     * Zustand einer Order aus offenen Orders und Ausführungen
     *
     * @param array $order Zeile aus my_orders_trading (client_order_id, broker_order_id, qty, submitted_at)
     * @return array|null Einheitlicher Zustand; null, wenn Kraken weder eine offene Order noch eine Ausführung kennt
     */
    private function lookup(array $order): ?array {
        $cli = (string)($order['client_order_id'] ?? '');
        $oid = (string)($order['broker_order_id'] ?? '');
        $mine = fn(array $r) => ($oid !== '' && ($r['order_id'] ?? '') === $oid) || ($cli !== '' && ($r['cliOrdId'] ?? '') === $cli);

        // Ausführungen: jüngste zuerst, je Abruf 100; zurückblättern bis vor die Aufgabe der Order
        $since = !empty($order['submitted_at']) ? strtotime($order['submitted_at'] . ' UTC') - 3600 : time() - 7 * 86400;
        $filled = 0.0;
        $cost = 0.0;
        $params = [];
        for ($page = 0; $page < 5; $page++) {
            $fills = $this->call('GET', 'fills', $params)['fills'] ?? [];
            $oldest = null;
            foreach ($fills as $f) {
                if (!is_array($f)) continue;
                $oldest = (string)($f['fillTime'] ?? '');
                if ($mine($f)) {
                    $oid = $oid !== '' ? $oid : (string)($f['order_id'] ?? '');
                    $filled += (float)($f['size'] ?? 0);
                    $cost += (float)($f['size'] ?? 0) * (float)($f['price'] ?? 0);
                }
            }
            if (count($fills) < 100 || $oldest === null || $oldest === '' || strtotime($oldest) < $since) break;
            $params = ['lastFillTime' => $oldest];
        }
        $avg = $filled > 0 ? $cost / $filled / $this->fx() : null;

        foreach ($this->call('GET', 'openorders')['openOrders'] ?? [] as $o) {
            if (!is_array($o) || !$mine($o)) continue;
            return ['broker_order_id' => (string)($o['order_id'] ?? $oid), 'status' => $filled > 0 ? 'partially_filled' : 'submitted',
                    'filled_qty' => $filled, 'avg_price' => $avg, 'fee' => 0.0, 'message' => ''];
        }
        if ($filled <= 0) return null;
        // Nicht mehr offen: vollständig ausgeführt, oder der Rest ist storniert/verfallen
        $full = $filled >= (float)($order['qty'] ?? 0) * 0.999;
        return ['broker_order_id' => $oid, 'status' => $full ? 'filled' : 'canceled', 'filled_qty' => $filled, 'avg_price' => $avg, 'fee' => 0.0,
                'message' => $full ? '' : 'Rest nicht ausgeführt'];
    }

    public function getOrder(array $order): array {
        // Weder offen noch ausgeführt: die Order besteht nicht mehr (storniert, ausgelöst und verfallen, abgelehnt)
        return $this->lookup($order) ?? ['broker_order_id' => (string)($order['broker_order_id'] ?? ''), 'status' => 'canceled', 'filled_qty' => 0.0,
                                         'avg_price' => null, 'fee' => 0.0, 'message' => 'Bei Kraken Futures weder offen noch ausgeführt'];
    }

    public function findOrder(array $order): ?array {
        return $this->lookup(['broker_order_id' => ''] + $order);
    }

    public function cancelOrder(array $order): bool {
        $params = !empty($order['broker_order_id']) ? ['order_id' => $order['broker_order_id']] : ['cliOrdId' => (string)$order['client_order_id']];
        return ($this->call('POST', 'cancelorder', $params)['cancelStatus']['status'] ?? '') === 'cancelled';
    }

    public function cancelAll(): int {
        return count($this->call('POST', 'cancelallorders')['cancelStatus']['cancelledOrders'] ?? []);
    }

    public function getOpenOrders(): array {
        return $this->call('GET', 'openorders')['openOrders'] ?? [];
    }

    public function getOrderHistory(int $since): array {
        $out = [];
        $params = [];
        for ($page = 0; $page < 10; $page++) {
            $fills = $this->call('GET', 'fills', $params)['fills'] ?? [];
            $oldest = null;
            foreach ($fills as $f) {
                if (!is_array($f)) continue;
                $oldest = (string)($f['fillTime'] ?? '');
                if ($oldest !== '' && strtotime($oldest) >= $since) $out[] = $f;
            }
            if (count($fills) < 100 || $oldest === null || $oldest === '' || strtotime($oldest) < $since) break;
            $params = ['lastFillTime' => $oldest];
        }
        return $out;
    }

    /**
     * Zahl ohne Exponentialschreibweise
     *
     * @param mixed $v Wert
     * @return string
     */
    private static function num($v): string {
        return rtrim(rtrim(number_format((float)$v, 10, '.', ''), '0'), '.');
    }
}
