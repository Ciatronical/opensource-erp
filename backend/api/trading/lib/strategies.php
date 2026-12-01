<?php
// backend/api/trading/lib/strategies.php

/**
 * Strategiefamilien und ihr Parameterraum
 *
 * Eine Strategie ist ein Paar (Familie, Parameter). Die Familie bestimmt, wie
 * aus Kursen ein Rohsignal je Instrument entsteht (0 = draussen, 1 = investiert,
 * mit Leerverkauf zusätzlich −1 = leerverkauft);
 * gemeinsame Aufsätze (Overlays) formen daraus Zielgewichte:
 *
 *   vol_target   Positionsgrösse so, dass jedes Instrument etwa dieselbe
 *                Schwankung beiträgt (Ziel in % p. a., 0 = aus)
 *   regime_sma   nur handeln, wenn der Vergleichsmaßstab über seinem SMA liegt
 *                (0 = aus) — nimmt Strategien in Abwärtsmärkten vom Tisch
 *   atr_stop     nachgezogener Stopp in ATR-Vielfachen (0 = aus); Wiedereinstieg
 *                erst nach einem frischen Signal
 *   max_weight   Obergrenze je Instrument in %
 *   concentrate  1 = Kapital auf die gerade aktiven Signale verteilen,
 *                0 = fester Anteil je Instrument des Universums
 *   allow_short  1 = die Familie darf auch leerverkaufen: jede Regel gilt dann
 *                spiegelbildlich (Abwärtstrend, Ausbruch nach unten, überkauft).
 *                0 = nur Kauf und Verkauf. Der Marktphasenfilter lässt Käufe nur
 *                über, Leerverkäufe nur unter dem SMA des Vergleichsmaßstabs zu.
 *
 * Leerverkäufe sind zusätzlich durch die Risikogrenze max_short_exposure_pct
 * gedeckelt (0 = kein Leerverkauf, die Variante handelt dann wie mit allow_short = 0).
 *
 * Panel-Format (TradingMarketData::panel):
 *   ['ts' => [unix…], 'ids' => [instrument_id…], 'benchmark_id' => id,
 *    'open'|'high'|'low'|'close' => [instrument_id => [t => float|null]],
 *    'mood' => [t => float|null], 'funding' => [t => float|null]]
 * null steht bei Kursen nur vor der ersten Notierung eines Instruments, bei
 * der Stimmungsreihe (TradingMood, 0 = extreme Angst … 100 = extreme Gier)
 * und der Finanzierungsrate (Tagessumme des BTC-Dauerkontrakts in Basispunkten)
 * überall dort, wo kein höchstens drei Tage alter Wert vorliegt.
 */
class TradingStrategies {

    /**
     * Parameterraum je Familie: name => [min, max, schritt]
     *
     * @return array
     */
    public static function families(): array {
        return [
            // Trendfolge: schneller EMA über langsamem EMA
            'trend_ema'     => ['fast' => [5, 60, 5], 'slow' => [20, 250, 10]],
            // Ausbruch: neues n-Tage-Hoch kaufen, m-Tage-Tief verkaufen (Donchian)
            'donchian'      => ['entry' => [10, 120, 5], 'exit' => [5, 60, 5]],
            // Zeitreihen-Momentum: Rendite über den Rückblick über Schwelle
            'tsmom'         => ['lookback' => [10, 250, 10], 'threshold' => [0, 20, 2]],
            // Mehrere Horizonte stimmen ab: Gewicht = Anteil positiver Horizonte
            'multi_horizon' => ['short' => [5, 40, 5], 'mid' => [30, 120, 10], 'long' => [90, 300, 30]],
            // Relative Stärke: die besten k Instrumente des Universums halten
            'xsmom'         => ['lookback' => [10, 180, 10], 'top_k' => [1, 4, 1]],
            // Rücksetzer im Aufwärtstrend kaufen (RSI), Erholung verkaufen
            'rsi_revert'    => ['period' => [2, 21, 1], 'buy_below' => [10, 45, 5], 'sell_above' => [50, 80, 5], 'trend' => [0, 250, 50]],
            // Rückkehr zum Mittel: unter dem unteren Bollinger-Band kaufen
            'bollinger'     => ['period' => [10, 60, 5], 'width' => [10, 30, 2]],
            // Schwankungsausbruch: Schluss über EMA + k × ATR (Keltner)
            'keltner'       => ['period' => [10, 100, 10], 'width' => [10, 40, 5]],
            // Marktneutral: die relativ stärksten k Instrumente kaufen, die schwächsten k leerverkaufen —
            // gemessen am Abstand zum Durchschnitt des Universums, nicht an der Marktrichtung.
            // reverse = 1 dreht die Regel um (kurzfristige Umkehr: Verlierer kaufen, Gewinner leerverkaufen).
            // Ohne Leerverkauf bleibt nur die Kaufseite.
            'xs_neutral'    => ['lookback' => [5, 120, 5], 'top_k' => [1, 3, 1], 'reverse' => [0, 1, 1]],
            // Verhältnis zum Vergleichsmaßstab kehrt zum Mittel zurück: ist ein Instrument gegenüber dem
            // Vergleichsmaßstab ungewöhnlich billig (z-Wert des Kursverhältnisses unter −entry/10), wird es
            // gekauft und der Vergleichsmaßstab dagegen leerverkauft; ungewöhnlich teuer umgekehrt.
            // Ausstieg, wenn der z-Wert auf ±exit/10 zurückkommt.
            'ratio_revert'  => ['period' => [20, 120, 10], 'entry' => [10, 30, 5], 'exit' => [0, 10, 5]],
            // Stimmung gegen den Strich, vom Kurs bestätigt: kaufen, wenn die Stimmungsreihe extreme Angst
            // zeigt (Wert höchstens fear) UND der Schluss über seinem confirm-Tage-Durchschnitt liegt
            // (confirm = 0: ohne Bestätigung); verkaufen, sobald die Stimmung auf exit gestiegen ist.
            // Spiegelbild: bei extremer Gier (mindestens 100 − fear) unter dem Durchschnitt leerverkaufen,
            // eindecken bei 100 − exit. Ohne Stimmungswert: draussen.
            'mood_revert'   => ['fear' => [10, 40, 5], 'exit' => [40, 80, 10], 'confirm' => [0, 50, 10]],
            // Trend, den die Stimmung trägt: kaufen, wenn der Schluss über seinem period-Tage-Durchschnitt
            // liegt UND die Stimmung steigt (kurzer Durchschnitt mood_fast über langem mood_slow);
            // Spiegelbild für den Leerverkauf. Bei Widerspruch oder ohne Stimmungswert: draussen.
            'mood_trend'    => ['period' => [20, 200, 20], 'mood_fast' => [3, 15, 3], 'mood_slow' => [20, 60, 10]],
            // Überfüllte Wetten am Terminmarkt: die Finanzierungsrate des BTC-Dauerkontrakts zeigt, welche
            // Seite gehebelt ist. Ihr window-Tage-Durchschnitt wird an seiner eigenen Geschichte gemessen
            // (z-Wert über lookback Tage). Ungewöhnlich niedrig (z ≤ −entry/10: viele Leerverkäufer) → kaufen,
            // Ausstieg bei z ≥ −exit/10. Spiegelbild: ungewöhnlich hoch (viele gehebelte Käufer) → leerverkaufen.
            'funding_revert' => ['window' => [3, 21, 3], 'lookback' => [60, 240, 60], 'entry' => [10, 30, 5], 'exit' => [0, 10, 5]],
            // Gegen die Masse, vom Kurs bestätigt: Stimmung und Finanzierungsrate zusammen. Aus beiden wird je ein
            // z-Wert über lookback Tage gebildet und gemittelt. Liegt das Mittel bei −entry/10 oder darunter
            // (Angst UND viele Leerverkäufer) und der Schluss über seinem confirm-Tage-Durchschnitt → kaufen,
            // Ausstieg bei −exit/10. Spiegelbild für den Leerverkauf. Fehlt eine der Reihen: draussen.
            'crowd_revert'  => ['lookback' => [60, 240, 60], 'entry' => [10, 30, 5], 'exit' => [0, 10, 5], 'confirm' => [0, 50, 10]],
        ];
    }

    /**
     * Parameterraum der Aufsätze: name => [min, max, schritt]
     *
     * @return array
     */
    public static function overlays(): array {
        return [
            'vol_target'  => [0, 100, 10],
            'regime_sma'  => [0, 250, 50],
            'atr_stop'    => [0, 6, 1],
            'max_weight'  => [20, 100, 10],
            'concentrate' => [0, 1, 1],
            'allow_short' => [0, 1, 1],
        ];
    }

    /**
     * Gesamter Parameterraum einer Familie samt Aufsätzen
     *
     * @param string $family Name der Familie
     * @return array
     */
    public static function space(string $family): array {
        $families = self::families();
        if (!isset($families[$family])) {
            throw new InvalidArgumentException('Unbekannte Strategiefamilie: ' . $family);
        }
        return $families[$family] + self::overlays();
    }

    /**
     * Bringt Parameter auf das Raster und in die erlaubten Grenzen
     *
     * Jede Parameterquelle — Zufall, Mutation, KI-Vorschlag — läuft hier durch.
     * Ein Vorschlag ausserhalb des Raums kann so nichts Unvorhergesehenes auslösen.
     *
     * @param string $family Name der Familie
     * @param array  $params Rohparameter
     * @return array Bereinigte Parameter, vollständig
     */
    public static function normalize(string $family, array $params): array {
        $out = [];
        foreach (self::space($family) as $name => [$min, $max, $step]) {
            $v = isset($params[$name]) && is_numeric($params[$name]) ? (float)$params[$name] : $min;
            $v = $min + round(($v - $min) / $step) * $step;
            $out[$name] = (int)min(max($v, $min), $max);
        }
        // Abhängigkeiten zwischen Parametern
        if ($family === 'trend_ema' && $out['slow'] <= $out['fast']) {
            $out['slow'] = min(250, max(20, (int)(ceil($out['fast'] * 2 / 10) * 10)));
            if ($out['slow'] <= $out['fast']) $out['fast'] = max(5, $out['slow'] - 15);
        }
        if ($family === 'donchian' && $out['exit'] > $out['entry']) $out['exit'] = $out['entry'];
        if ($family === 'multi_horizon') {
            if ($out['mid'] <= $out['short']) $out['mid'] = min(120, $out['short'] + 10);
            if ($out['long'] <= $out['mid'])  $out['long'] = min(300, max(90, (int)(ceil(($out['mid'] + 30) / 30) * 30)));
        }
        if ($family === 'rsi_revert' && $out['sell_above'] <= $out['buy_below']) $out['sell_above'] = min(80, $out['buy_below'] + 20);
        ksort($out);
        return $out;
    }

    /**
     * Eindeutiger Fingerabdruck einer Variante (Familie, Parameter, Universum)
     *
     * @param string $family        Name der Familie
     * @param array  $params        Parameter
     * @param array  $instrumentIds Universum
     * @return string
     */
    public static function hash(string $family, array $params, array $instrumentIds): string {
        $ids = array_map('intval', $instrumentIds);
        sort($ids);
        ksort($params);
        return sha1($family . '|' . json_encode($params) . '|' . implode(',', $ids));
    }

    /**
     * Zufällige Parameter aus dem Raum einer Familie
     *
     * @param string $family Name der Familie
     * @return array
     */
    public static function randomParams(string $family): array {
        $p = [];
        foreach (self::space($family) as $name => [$min, $max, $step]) {
            $p[$name] = $min + mt_rand(0, (int)(($max - $min) / $step)) * $step;
        }
        // Aufsätze starten überwiegend ausgeschaltet — einfache Varianten zuerst
        foreach (['vol_target', 'regime_sma', 'atr_stop', 'allow_short'] as $overlay) {
            if (mt_rand(0, 99) < 50) $p[$overlay] = 0;
        }
        return self::normalize($family, $p);
    }

    /**
     * Abwandlung: ein bis zwei Parameter um wenige Rasterschritte verschieben
     *
     * @param string $family Name der Familie
     * @param array  $params Ausgangsparameter
     * @return array
     */
    public static function mutate(string $family, array $params): array {
        $space = self::space($family);
        $names = array_keys($space);
        $count = mt_rand(1, 2);
        for ($i = 0; $i < $count; $i++) {
            $name = $names[mt_rand(0, count($names) - 1)];
            [$min, $max, $step] = $space[$name];
            $delta = (mt_rand(0, 1) ? 1 : -1) * mt_rand(1, 2) * $step;
            $params[$name] = ($params[$name] ?? $min) + $delta;
        }
        return self::normalize($family, $params);
    }

    /**
     * Kreuzung zweier Varianten derselben Familie: je Parameter von A oder B
     *
     * @param string $family Name der Familie
     * @param array  $a      Parameter A
     * @param array  $b      Parameter B
     * @return array
     */
    public static function crossover(string $family, array $a, array $b): array {
        $p = [];
        foreach (array_keys(self::space($family)) as $name) {
            $p[$name] = mt_rand(0, 1) ? ($a[$name] ?? null) : ($b[$name] ?? null);
        }
        return self::normalize($family, $p);
    }

    /**
     * Nachbarn im Parameterraum: je Parameter ein Schritt nach oben und unten
     *
     * Grundlage der Stabilitätsprüfung — eine belastbare Variante liegt auf
     * einem Plateau, nicht auf einer Einzelspitze.
     *
     * @param string $family Name der Familie
     * @param array  $params Ausgangsparameter
     * @return array Liste von Parametersätzen (ohne den Ausgangspunkt)
     */
    public static function neighbors(string $family, array $params): array {
        $out = [];
        $seen = [json_encode(self::normalize($family, $params)) => true];
        foreach (self::families()[$family] as $name => [$min, $max, $step]) {
            foreach ([-1, 1] as $dir) {
                $q = $params;
                $q[$name] = ($params[$name] ?? $min) + $dir * $step;
                $q = self::normalize($family, $q);
                $key = json_encode($q);
                if (!isset($seen[$key])) {
                    $seen[$key] = true;
                    $out[] = $q;
                }
            }
        }
        return $out;
    }

    /**
     * Berechnet die Zielgewichte je Balken und Instrument
     *
     * Das Gewicht an Stelle t benutzt ausschliesslich Daten bis einschliesslich
     * des Schlusskurses von t. Gehandelt wird es frühestens zur Eröffnung t+1.
     *
     * @param string $family Name der Familie
     * @param array  $params Parameter (normalisiert)
     * @param array  $panel  Kurspanel
     * @param float  $maxPositionPct Risikogrenze je Instrument in % — gilt zusätzlich zu max_weight,
     *                               damit Backtest und Handel dieselbe Obergrenze sehen
     * @param float  $maxShortPct    Risikogrenze für die Summe der Leerverkäufe in % des Kontowerts;
     *                               0 = kein Leerverkauf, auch wenn die Variante ihn vorsieht
     * @return array [t => [instrument_id => Gewicht −1 bis 1]], negativ = leerverkauft;
     *               Summe der Beträge je t höchstens 1
     */
    public static function weights(string $family, array $params, array $panel, float $maxPositionPct = 100.0, float $maxShortPct = 0.0): array {
        $params = self::normalize($family, $params);
        $n   = count($panel['ts']);
        $ids = $panel['ids'];
        $short = $params['allow_short'] > 0 && $maxShortPct > 0;

        // 1. Rohsignal je Instrument
        $signal = [];
        if ($family === 'xsmom') {
            $signal = self::signalCrossSection($params, $panel, $short);
        } elseif ($family === 'xs_neutral') {
            $signal = self::signalNeutral($params, $panel, $short);
        } elseif ($family === 'ratio_revert') {
            $signal = self::signalRatio($params, $panel, $short);
        } else {
            foreach ($ids as $iid) {
                $signal[$iid] = self::expand(self::signalSingle($family, $params, self::compact($panel, $iid), $short), $panel, $iid);
            }
        }

        // 2. Nachgezogener Stopp
        if ($params['atr_stop'] > 0) {
            foreach ($ids as $iid) {
                $signal[$iid] = self::applyAtrStop($signal[$iid], $panel, $iid, $params['atr_stop']);
            }
        }

        // 3. Schwankungsskalierung je Instrument
        $scale = [];
        foreach ($ids as $iid) {
            $scale[$iid] = $params['vol_target'] > 0 ? self::volScale($panel, $iid, $params['vol_target'] / 100) : null;
        }

        // 4. Marktphasenfilter am Vergleichsmaßstab
        // +1 = Markt über dem SMA (Käufe erlaubt), −1 = darunter (Leerverkäufe erlaubt), 0 = noch kein SMA
        $regimeOn = null;
        if ($params['regime_sma'] > 0 && isset($panel['close'][$panel['benchmark_id']])) {
            $series = self::compact($panel, $panel['benchmark_id']);
            $sma = TradingIndicators::sma($series['close'], $params['regime_sma']);
            $on = [];
            foreach ($sma as $i => $v) $on[$i] = $v === null ? 0.0 : ($series['close'][$i] > $v ? 1.0 : -1.0);
            $regimeOn = self::expand($on, $panel, $panel['benchmark_id']);
        }

        // 5. Gewichte bilden
        $maxW = min($params['max_weight'], $maxPositionPct) / 100;
        $maxShort = $maxShortPct / 100;
        $universe = count($ids);
        $weights = [];
        for ($t = 0; $t < $n; $t++) {
            $row = [];
            $active = 0;
            foreach ($ids as $iid) {
                if (($signal[$iid][$t] ?? 0) != 0) $active++;
            }
            $base = $params['concentrate'] ? ($active > 0 ? 1 / $active : 0) : 1 / $universe;
            $sum = 0.0;
            $shortSum = 0.0;
            foreach ($ids as $iid) {
                $s = $signal[$iid][$t] ?? 0;
                $w = 0.0;
                $phase = $regimeOn === null ? null : ($regimeOn[$t] ?? 0);
                if ($s != 0 && ($phase === null || ($s > 0 ? $phase > 0 : $phase < 0))) {
                    $w = abs($s) * $base;
                    if ($scale[$iid] !== null) $w *= $scale[$iid][$t] ?? 0;
                    $w = min($w, $maxW);
                    if ($s < 0) {
                        $shortSum += $w;
                        $w = -$w;
                    }
                }
                $row[$iid] = $w;
                $sum += abs($w);
            }
            // Leerverkäufe auf ihre Risikogrenze stutzen, danach die Summe der Beträge auf 1
            if ($shortSum > $maxShort && $shortSum > 0) {
                $f = $maxShort / $shortSum;
                foreach ($row as $iid => $w) {
                    if ($w < 0) {
                        $sum -= abs($w) * (1 - $f);
                        $row[$iid] = $w * $f;
                    }
                }
            }
            if ($sum > 1.0) {
                foreach ($row as $iid => $w) $row[$iid] = $w / $sum;
            }
            $weights[$t] = $row;
        }
        return $weights;
    }

    /**
     * Lückenlose Reihen eines Instruments ab seiner ersten Notierung
     *
     * @param array $panel Kurspanel
     * @param int   $iid   Instrument
     * @return array offset, open, high, low, close, mood, funding
     */
    private static function compact(array $panel, int $iid): array {
        $close = $panel['close'][$iid];
        $offset = 0;
        $n = count($close);
        while ($offset < $n && $close[$offset] === null) $offset++;
        return [
            'offset' => $offset,
            'open'   => array_slice($panel['open'][$iid], $offset),
            'high'   => array_slice($panel['high'][$iid], $offset),
            'low'    => array_slice($panel['low'][$iid], $offset),
            'close'  => array_slice($close, $offset),
            'mood'   => array_slice($panel['mood'] ?? array_fill(0, $n, null), $offset),
            'funding' => array_slice($panel['funding'] ?? array_fill(0, $n, null), $offset),
        ];
    }

    /**
     * Legt eine lückenlose Reihe zurück auf die Zeitachse des Panels
     *
     * @param array $values Werte ab der ersten Notierung
     * @param array $panel  Kurspanel
     * @param int   $iid    Instrument
     * @return array
     */
    private static function expand(array $values, array $panel, int $iid): array {
        $offset = self::compact($panel, $iid)['offset'];
        return $offset > 0 ? array_merge(array_fill(0, $offset, 0.0), $values) : $values;
    }

    /**
     * Rohsignal einer Familie für ein einzelnes Instrument
     *
     * @param string $family Name der Familie
     * @param array  $p      Parameter
     * @param array  $s      Lückenlose Reihen (compact)
     * @param bool   $short  true = die Regeln gelten auch spiegelbildlich (−1 = leerverkauft)
     * @return array [i => −1 bis 1]
     */
    private static function signalSingle(string $family, array $p, array $s, bool $short = false): array {
        $close = $s['close'];
        $n = count($close);
        $sig = array_fill(0, $n, 0.0);
        if ($n === 0) return $sig;

        switch ($family) {
            case 'trend_ema':
                $fast = TradingIndicators::ema($close, $p['fast']);
                $slow = TradingIndicators::ema($close, $p['slow']);
                for ($i = 0; $i < $n; $i++) {
                    if ($slow[$i] === null) continue;
                    $sig[$i] = $fast[$i] > $slow[$i] ? 1.0 : ($short && $fast[$i] < $slow[$i] ? -1.0 : 0.0);
                }
                break;

            case 'donchian':
                $hi = TradingIndicators::priorMax($s['high'], $p['entry']);
                $lo = TradingIndicators::priorMin($s['low'], $p['exit']);
                // Spiegelbild: neues n-Tage-Tief leerverkaufen, m-Tage-Hoch eindecken
                $loEntry = $short ? TradingIndicators::priorMin($s['low'], $p['entry']) : null;
                $hiExit  = $short ? TradingIndicators::priorMax($s['high'], $p['exit']) : null;
                $pos = 0;
                for ($i = 0; $i < $n; $i++) {
                    if ($pos === 1 && $lo[$i] !== null && $close[$i] < $lo[$i]) $pos = 0;
                    elseif ($pos === -1 && $hiExit[$i] !== null && $close[$i] > $hiExit[$i]) $pos = 0;
                    if ($pos === 0) {
                        if ($hi[$i] !== null && $close[$i] > $hi[$i]) $pos = 1;
                        elseif ($short && $loEntry[$i] !== null && $close[$i] < $loEntry[$i]) $pos = -1;
                    }
                    $sig[$i] = (float)$pos;
                }
                break;

            case 'tsmom':
                $roc = TradingIndicators::roc($close, $p['lookback']);
                for ($i = 0; $i < $n; $i++) {
                    if ($roc[$i] === null) continue;
                    $sig[$i] = $roc[$i] > $p['threshold'] / 100 ? 1.0 : ($short && $roc[$i] < -$p['threshold'] / 100 ? -1.0 : 0.0);
                }
                break;

            case 'multi_horizon':
                $h = [TradingIndicators::roc($close, $p['short']), TradingIndicators::roc($close, $p['mid']), TradingIndicators::roc($close, $p['long'])];
                for ($i = 0; $i < $n; $i++) {
                    if ($h[2][$i] === null) continue;
                    $votes = 0;
                    $against = 0;
                    foreach ($h as $roc) {
                        if ($roc[$i] > 0) $votes++;
                        elseif ($roc[$i] < 0) $against++;
                    }
                    // Mit Leerverkauf zählt die Mehrheit: Überhang der fallenden Horizonte = leerverkauft
                    $sig[$i] = $short ? ($votes - $against) / 3 : $votes / 3;
                }
                break;

            case 'rsi_revert':
                $rsi = TradingIndicators::rsi($close, $p['period']);
                $trend = $p['trend'] > 0 ? TradingIndicators::sma($close, $p['trend']) : null;
                // Spiegelbild: Erholung im Abwärtstrend leerverkaufen (RSI über 100 − buy_below),
                // eindecken, sobald der RSI unter 100 − sell_above fällt
                $pos = 0;
                for ($i = 0; $i < $n; $i++) {
                    if ($rsi[$i] === null) continue;
                    $up = $trend === null || ($trend[$i] !== null && $close[$i] > $trend[$i]);
                    $down = $trend === null || ($trend[$i] !== null && $close[$i] < $trend[$i]);
                    if ($pos === 1 && $rsi[$i] > $p['sell_above']) $pos = 0;
                    elseif ($pos === -1 && $rsi[$i] < 100 - $p['sell_above']) $pos = 0;
                    if ($pos === 0) {
                        if ($rsi[$i] < $p['buy_below'] && $up) $pos = 1;
                        elseif ($short && $rsi[$i] > 100 - $p['buy_below'] && $down) $pos = -1;
                    }
                    $sig[$i] = (float)$pos;
                }
                break;

            case 'bollinger':
                $mid = TradingIndicators::sma($close, $p['period']);
                $sd  = TradingIndicators::stddev($close, $p['period']);
                // Spiegelbild: über dem oberen Band leerverkaufen, an der Mitte eindecken
                $pos = 0;
                for ($i = 0; $i < $n; $i++) {
                    if ($mid[$i] === null || $sd[$i] === null) continue;
                    if ($pos === 1 && $close[$i] >= $mid[$i]) $pos = 0;
                    elseif ($pos === -1 && $close[$i] <= $mid[$i]) $pos = 0;
                    if ($pos === 0) {
                        if ($close[$i] < $mid[$i] - $p['width'] / 10 * $sd[$i]) $pos = 1;
                        elseif ($short && $close[$i] > $mid[$i] + $p['width'] / 10 * $sd[$i]) $pos = -1;
                    }
                    $sig[$i] = (float)$pos;
                }
                break;

            case 'keltner':
                $ema = TradingIndicators::ema($close, $p['period']);
                $atr = TradingIndicators::atr($s['high'], $s['low'], $close, $p['period']);
                // Spiegelbild: Schluss unter EMA − k × ATR leerverkaufen, über dem EMA eindecken
                $pos = 0;
                for ($i = 0; $i < $n; $i++) {
                    if ($ema[$i] === null || $atr[$i] === null) continue;
                    if ($pos === 1 && $close[$i] < $ema[$i]) $pos = 0;
                    elseif ($pos === -1 && $close[$i] > $ema[$i]) $pos = 0;
                    if ($pos === 0) {
                        if ($close[$i] > $ema[$i] + $p['width'] / 10 * $atr[$i]) $pos = 1;
                        elseif ($short && $close[$i] < $ema[$i] - $p['width'] / 10 * $atr[$i]) $pos = -1;
                    }
                    $sig[$i] = (float)$pos;
                }
                break;

            case 'mood_revert':
                $mood = $s['mood'];
                $avg = $p['confirm'] > 0 ? TradingIndicators::sma($close, $p['confirm']) : null;
                $pos = 0;
                for ($i = 0; $i < $n; $i++) {
                    $m = $mood[$i] ?? null;
                    // Ohne aktuellen Stimmungswert keine Position
                    if ($m === null) { $pos = 0; continue; }
                    if ($pos === 1 && $m >= $p['exit']) $pos = 0;
                    elseif ($pos === -1 && $m <= 100 - $p['exit']) $pos = 0;
                    if ($pos === 0) {
                        $up = $avg === null || ($avg[$i] !== null && $close[$i] > $avg[$i]);
                        $down = $avg === null || ($avg[$i] !== null && $close[$i] < $avg[$i]);
                        if ($m <= $p['fear'] && $up) $pos = 1;
                        elseif ($short && $m >= 100 - $p['fear'] && $down) $pos = -1;
                    }
                    $sig[$i] = (float)$pos;
                }
                break;

            case 'mood_trend':
                $avg = TradingIndicators::sma($close, $p['period']);
                $fast = self::smaGaps($s['mood'], $p['mood_fast']);
                $slow = self::smaGaps($s['mood'], $p['mood_slow']);
                for ($i = 0; $i < $n; $i++) {
                    if ($avg[$i] === null || $fast[$i] === null || $slow[$i] === null) continue;
                    if ($close[$i] > $avg[$i] && $fast[$i] > $slow[$i]) $sig[$i] = 1.0;
                    elseif ($short && $close[$i] < $avg[$i] && $fast[$i] < $slow[$i]) $sig[$i] = -1.0;
                }
                break;

            case 'funding_revert':
            case 'crowd_revert':
                if ($family === 'funding_revert') {
                    $z = self::zGaps(self::smaGaps($s['funding'], $p['window']), $p['lookback']);
                    $avg = null;
                } else {
                    $zm = self::zGaps($s['mood'], $p['lookback']);
                    $zf = self::zGaps(self::smaGaps($s['funding'], 7), $p['lookback']);
                    $z = [];
                    for ($i = 0; $i < $n; $i++) $z[$i] = ($zm[$i] === null || $zf[$i] === null) ? null : ($zm[$i] + $zf[$i]) / 2;
                    $avg = $p['confirm'] > 0 ? TradingIndicators::sma($close, $p['confirm']) : null;
                }
                $pos = 0;
                for ($i = 0; $i < $n; $i++) {
                    // Ohne aktuellen Wert keine Position
                    if ($z[$i] === null) { $pos = 0; continue; }
                    if ($pos === 1 && $z[$i] >= -$p['exit'] / 10) $pos = 0;
                    elseif ($pos === -1 && $z[$i] <= $p['exit'] / 10) $pos = 0;
                    if ($pos === 0) {
                        $up = $avg === null || ($avg[$i] !== null && $close[$i] > $avg[$i]);
                        $down = $avg === null || ($avg[$i] !== null && $close[$i] < $avg[$i]);
                        if ($z[$i] <= -$p['entry'] / 10 && $up) $pos = 1;
                        elseif ($short && $z[$i] >= $p['entry'] / 10 && $down) $pos = -1;
                    }
                    $sig[$i] = (float)$pos;
                }
                break;

            default:
                throw new InvalidArgumentException('Unbekannte Strategiefamilie: ' . $family);
        }
        return $sig;
    }

    /**
     * Gleitender Durchschnitt einer Reihe mit Lücken
     *
     * Enthält das Fenster eine Lücke (null), ist auch das Ergebnis null —
     * ein Durchschnitt über fehlende Tage wäre ein anderer Indikator.
     *
     * @param array $values Reihe [i => float|null]
     * @param int   $period Fensterlänge
     * @return array [i => float|null]
     */
    private static function smaGaps(array $values, int $period): array {
        $n = count($values);
        $out = array_fill(0, $n, null);
        $sum = 0.0;
        $gaps = 0;
        for ($i = 0; $i < $n; $i++) {
            if ($values[$i] === null) $gaps++; else $sum += $values[$i];
            if ($i >= $period) {
                if ($values[$i - $period] === null) $gaps--; else $sum -= $values[$i - $period];
            }
            if ($i >= $period - 1 && $gaps === 0) $out[$i] = $sum / $period;
        }
        return $out;
    }

    /**
     * z-Wert einer Reihe mit Lücken gegenüber ihren letzten $period Werten (der aktuelle eingeschlossen)
     *
     * Enthält das Fenster eine Lücke oder schwankt die Reihe darin nicht, ist das Ergebnis null.
     *
     * @param array $values Reihe [i => float|null]
     * @param int   $period Fensterlänge
     * @return array [i => float|null]
     */
    private static function zGaps(array $values, int $period): array {
        $n = count($values);
        $out = array_fill(0, $n, null);
        for ($i = $period - 1; $i < $n; $i++) {
            $sum = 0.0;
            $sq = 0.0;
            for ($k = $i - $period + 1; $k <= $i; $k++) {
                if ($values[$k] === null) continue 2;
                $sum += $values[$k];
                $sq += $values[$k] * $values[$k];
            }
            $mean = $sum / $period;
            $var = $sq / $period - $mean * $mean;
            if ($var > 1e-12) $out[$i] = ($values[$i] - $mean) / sqrt($var);
        }
        return $out;
    }

    /**
     * Rohsignal der relativen Stärke über das ganze Universum
     *
     * @param array $p     Parameter
     * @param array $panel Kurspanel
     * @param bool  $short true = zusätzlich die schwächsten k Instrumente leerverkaufen
     * @return array [instrument_id => [t => −1|0|1]]
     */
    private static function signalCrossSection(array $p, array $panel, bool $short = false): array {
        $n = count($panel['ts']);
        $roc = [];
        $sig = [];
        foreach ($panel['ids'] as $iid) {
            $series = self::compact($panel, $iid);
            $roc[$iid] = self::expandNull(TradingIndicators::roc($series['close'], $p['lookback']), $series['offset']);
            $sig[$iid] = array_fill(0, $n, 0.0);
        }
        for ($t = 0; $t < $n; $t++) {
            $rank = [];
            $weak = [];
            foreach ($panel['ids'] as $iid) {
                // Nur Instrumente mit positivem eigenem Momentum (absolutes Momentum)
                if ($roc[$iid][$t] !== null && $roc[$iid][$t] > 0) $rank[$iid] = $roc[$iid][$t];
                // Leerverkauf nur bei negativem eigenem Momentum
                elseif ($short && $roc[$iid][$t] !== null && $roc[$iid][$t] < 0) $weak[$iid] = $roc[$iid][$t];
            }
            arsort($rank);
            foreach (array_slice(array_keys($rank), 0, $p['top_k']) as $iid) {
                $sig[$iid][$t] = 1.0;
            }
            asort($weak);
            foreach (array_slice(array_keys($weak), 0, $p['top_k']) as $iid) {
                $sig[$iid][$t] = -1.0;
            }
        }
        return $sig;
    }

    /**
     * Rohsignal der marktneutralen relativen Stärke
     *
     * Rang nach der Rendite über den Rückblick, unabhängig davon, ob der Markt
     * steigt oder fällt: die obersten k = +1, die untersten k = −1 (reverse
     * vertauscht beide). Gehandelt wird nur, wenn mindestens 2·k + 1 Instrumente
     * eine Rendite haben — sonst wäre Rang gleich Zufall.
     *
     * @param array $p     Parameter (lookback, top_k, reverse)
     * @param array $panel Kurspanel
     * @param bool  $short false = nur die Kaufseite
     * @return array [instrument_id => [t => −1|0|1]]
     */
    private static function signalNeutral(array $p, array $panel, bool $short = false): array {
        $n = count($panel['ts']);
        $roc = [];
        $sig = [];
        foreach ($panel['ids'] as $iid) {
            $series = self::compact($panel, $iid);
            $roc[$iid] = self::expandNull(TradingIndicators::roc($series['close'], $p['lookback']), $series['offset']);
            $sig[$iid] = array_fill(0, $n, 0.0);
        }
        $k = (int)$p['top_k'];
        for ($t = 0; $t < $n; $t++) {
            $rank = [];
            foreach ($panel['ids'] as $iid) {
                if ($roc[$iid][$t] !== null) $rank[$iid] = $roc[$iid][$t];
            }
            if (count($rank) < 2 * $k + 1) continue;
            arsort($rank);
            $order = array_keys($rank);
            $top = array_slice($order, 0, $k);
            $bottom = array_slice($order, -$k);
            foreach ($p['reverse'] ? $bottom : $top as $iid) $sig[$iid][$t] = 1.0;
            if ($short) foreach ($p['reverse'] ? $top : $bottom as $iid) $sig[$iid][$t] = -1.0;
        }
        return $sig;
    }

    /**
     * Rohsignal der Rückkehr des Kursverhältnisses zum Vergleichsmaßstab
     *
     * z-Wert von ln(Kurs / Kurs des Vergleichsmaßstabs) gegen Mittel und Streuung der
     * letzten period Tage. Die Gegenposition im Vergleichsmaßstab ist das negative
     * Mittel der Einzelsignale — sie nimmt die Marktrichtung aus dem Ergebnis.
     *
     * @param array $p     Parameter (period, entry, exit — entry/exit in Zehntel-Standardabweichungen)
     * @param array $panel Kurspanel
     * @param bool  $short false = nur „billig kaufen“, keine Gegenposition
     * @return array [instrument_id => [t => −1 bis 1]]
     */
    private static function signalRatio(array $p, array $panel, bool $short = false): array {
        $n = count($panel['ts']);
        $bid = $panel['benchmark_id'] ?? null;
        $sig = [];
        foreach ($panel['ids'] as $iid) $sig[$iid] = array_fill(0, $n, 0.0);
        if ($bid === null || !isset($panel['close'][$bid])) return $sig;
        $entry = $p['entry'] / 10;
        $exit = min($p['exit'] / 10, $entry - 0.5);

        $others = array_values(array_filter($panel['ids'], fn($iid) => $iid !== $bid));
        foreach ($others as $iid) {
            $ratio = [];
            $first = null;
            for ($t = 0; $t < $n; $t++) {
                $a = $panel['close'][$iid][$t] ?? null;
                $b = $panel['close'][$bid][$t] ?? null;
                if ($a === null || $b === null || $a <= 0 || $b <= 0) continue;
                if ($first === null) $first = $t;
                $ratio[] = log($a / $b);
            }
            if ($first === null) continue;
            $mean = TradingIndicators::sma($ratio, $p['period']);
            $sd = TradingIndicators::stddev($ratio, $p['period']);
            $state = 0.0;
            foreach ($ratio as $i => $r) {
                if ($mean[$i] === null || $sd[$i] === null || $sd[$i] <= 0) { $state = 0.0; continue; }
                $z = ($r - $mean[$i]) / $sd[$i];
                if ($state == 0.0) {
                    if ($z < -$entry) $state = 1.0;
                    elseif ($z > $entry && $short) $state = -1.0;
                } elseif (($state > 0 && $z > -$exit) || ($state < 0 && $z < $exit)) {
                    $state = 0.0;
                }
                $sig[$iid][$first + $i] = $state;
            }
        }
        // Gegenposition im Vergleichsmaßstab
        if ($short && $others) {
            for ($t = 0; $t < $n; $t++) {
                $net = 0.0;
                $active = 0;
                foreach ($others as $iid) {
                    if ($sig[$iid][$t] != 0.0) { $net += $sig[$iid][$t]; $active++; }
                }
                if ($active > 0 && ($panel['close'][$bid][$t] ?? null) !== null) $sig[$bid][$t] = -$net / $active;
            }
        }
        return $sig;
    }

    /**
     * Wie expand(), füllt den Vorlauf aber mit null
     *
     * @param array $values Werte ab der ersten Notierung
     * @param int   $offset Stellen vor der ersten Notierung
     * @return array
     */
    private static function expandNull(array $values, int $offset): array {
        return $offset > 0 ? array_merge(array_fill(0, $offset, null), $values) : $values;
    }

    /**
     * Nachgezogener Stopp: Signal auf 0, sobald der Schluss k × ATR unter dem
     * höchsten Schluss seit Einstieg liegt (leerverkauft: über dem tiefsten);
     * Wiedereinstieg erst nach frischem Signal
     *
     * @param array $signal Rohsignal auf der Panel-Zeitachse
     * @param array $panel  Kurspanel
     * @param int   $iid    Instrument
     * @param float $k      ATR-Vielfaches
     * @return array
     */
    private static function applyAtrStop(array $signal, array $panel, int $iid, float $k): array {
        $series = self::compact($panel, $iid);
        $atr = self::expandNull(TradingIndicators::atr($series['high'], $series['low'], $series['close'], 14), $series['offset']);
        $close = $panel['close'][$iid];
        $dir = 0;          // Richtung der laufenden Position: 1, −1 oder 0
        $stopped = 0;      // Richtung, in der ausgestoppt wurde
        $peak = 0.0;       // günstigster Schluss seit Einstieg
        foreach ($signal as $t => $s) {
            $d = $s > 0 ? 1 : ($s < 0 ? -1 : 0);
            if ($d === 0) {
                $dir = 0;
                $stopped = 0;
                continue;
            }
            if ($stopped === $d) {
                $signal[$t] = 0.0;
                continue;
            }
            $stopped = 0;
            if ($dir !== $d) {
                $dir = $d;
                $peak = $close[$t];
            }
            $peak = $d > 0 ? max($peak, $close[$t]) : min($peak, $close[$t]);
            $hit = $d > 0 ? $close[$t] < $peak - $k * $atr[$t] : $close[$t] > $peak + $k * $atr[$t];
            if ($atr[$t] !== null && $hit) {
                $stopped = $d;
                $dir = 0;
                $signal[$t] = 0.0;
            }
        }
        return $signal;
    }

    /**
     * Skalierung auf eine Zielschwankung: min(1, Ziel / realisierte Schwankung)
     *
     * @param array $panel  Kurspanel
     * @param int   $iid    Instrument
     * @param float $target Zielschwankung p. a. als Anteil (0,4 = 40 %)
     * @return array [t => 0–1]
     */
    private static function volScale(array $panel, int $iid, float $target): array {
        $series = self::compact($panel, $iid);
        $sd = TradingIndicators::stddev(TradingIndicators::returns($series['close']), 20);
        $ppy = $panel['periods_per_year'] ?? 365;
        $out = [];
        foreach ($sd as $i => $v) {
            $out[$i] = ($v === null || $v <= 0) ? 0.0 : min(1.0, $target / ($v * sqrt($ppy)));
        }
        return self::expand($out, $panel, $iid);
    }
}
