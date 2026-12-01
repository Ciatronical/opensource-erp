<?php
// backend/api/trading/lib/backtest.php

/**
 * Backtesting-Engine
 *
 * Simuliert Zielgewichte auf historischen Balken unter realistischen Bedingungen:
 *
 *  - Das Gewicht vom Schluss des Balkens t wird erst zur ERÖFFNUNG von t+1
 *    gehandelt — die Strategie kann den Kurs, auf den sie reagiert, nicht mehr
 *    bekommen.
 *  - Jeder Handel kostet Gebühr und Slippage (Kauf teurer, Verkauf billiger).
 *  - Negative Zielgewichte sind Leerverkäufe. Sie kosten zusätzlich eine tägliche
 *    Leihgebühr auf ihren Wert; die Summe aller Positionen (Beträge) übersteigt
 *    den Kontowert nicht. Fällt der Kontowert auf null, ist der Lauf beendet
 *    (Totalverlust) — Sprünge innerhalb eines Tages bildet der Tagesbalken nicht ab.
 *  - Kleine Abweichungen vom Ziel werden nicht gehandelt (Schwelle), sonst
 *    frässen die Kosten jeden Vorteil auf.
 *  - Käufe sind auf das vorhandene Guthaben begrenzt, kein Kredit.
 */
class TradingBacktest {

    /**
     * Führt einen Backtest über einen Abschnitt des Panels aus
     *
     * @param array $panel   Kurspanel (TradingMarketData::panel)
     * @param array $weights Zielgewichte [t => [instrument_id => Gewicht]] über das GANZE Panel
     * @param int   $from    Erste Stelle des Abschnitts (einschliesslich)
     * @param int   $to      Letzte Stelle des Abschnitts (ausschliesslich)
     * @param array $costs   fee_bps, slippage_bps, short_borrow_bps_day, rebalance_threshold_pct, capital
     * @return array Kennzahlen, Kapitalkurve ('equity'), Tagesrenditen ('returns')
     */
    public static function run(array $panel, array $weights, int $from, int $to, array $costs): array {
        $fee    = ($costs['fee_bps'] ?? 0) / 10000;
        $slip   = ($costs['slippage_bps'] ?? 0) / 10000;
        $thresh = ($costs['rebalance_threshold_pct'] ?? 0) / 100;
        $capital = (float)($costs['capital'] ?? 10000);
        $ppy    = (float)($panel['periods_per_year'] ?? 365);
        $ids    = $panel['ids'];
        $from   = max($from, 1);
        $to     = min($to, count($panel['ts']));

        $borrow = ($costs['short_borrow_bps_day'] ?? 0) / 10000;

        $cash = $capital;
        $qty  = array_fill_keys($ids, 0.0);   // negativ = leerverkauft
        $cost = array_fill_keys($ids, 0.0);   // Einstandswert des Bestands; leerverkauft: erhaltener Erlös
        $equity = [$capital];
        $feesPaid = 0.0;
        $borrowPaid = 0.0;
        $traded = 0.0;
        $trades = 0;
        $wins = 0;
        $closed = 0;
        $grossProfit = 0.0;
        $grossLoss = 0.0;
        $exposureSum = 0.0;
        $ruined = false;

        // Ein Handel: $dq > 0 kauft, $dq < 0 verkauft. Schliesst zuerst den Gegenbestand,
        // der Rest eröffnet. Bucht Guthaben, Einstand, Gebühr und die Bilanz geschlossener Geschäfte.
        $trade = function (int $iid, float $dq, float $open) use (&$cash, &$qty, &$cost, &$feesPaid, &$traded, &$trades,
                                                                 &$wins, &$closed, &$grossProfit, &$grossLoss, $fee, $slip) {
            if (abs($dq) < 1e-12) return;
            $buy = $dq > 0;
            $price = $open * ($buy ? 1 + $slip : 1 - $slip);
            $q0 = $qty[$iid];
            $closeQty = ($q0 != 0.0 && ($q0 > 0) !== $buy) ? min(abs($dq), abs($q0)) : 0.0;
            $openQty = abs($dq) - $closeQty;

            if ($closeQty > 0) {
                $value = $closeQty * $price;
                $f = $value * $fee;
                $basis = $cost[$iid] * $closeQty / abs($q0);
                // Bestand verkauft: Erlös − Einstand. Leerverkauf eingedeckt: damaliger Erlös − Rückkauf.
                $pnl = $buy ? $basis - ($value + $f) : ($value - $f) - $basis;
                if ($pnl >= 0) { $wins++; $grossProfit += $pnl; } else { $grossLoss -= $pnl; }
                $closed++;
                $cash += $buy ? -($value + $f) : $value - $f;
                $cost[$iid] -= $basis;
                $qty[$iid] += $buy ? $closeQty : -$closeQty;
                if (abs($qty[$iid]) < 1e-12) { $qty[$iid] = 0.0; $cost[$iid] = 0.0; }
                $feesPaid += $f;
                $traded += $value;
            }
            if ($openQty > 1e-12) {
                $value = $openQty * $price;
                $f = $value * $fee;
                $cash += $buy ? -($value + $f) : $value - $f;
                $cost[$iid] += $buy ? $value + $f : $value - $f;
                $qty[$iid] += $buy ? $openQty : -$openQty;
                $feesPaid += $f;
                $traded += $value;
            }
            $trades++;
        };

        for ($t = $from; $t < $to; $t++) {
            if ($ruined) {
                $equity[] = 0.0;
                continue;
            }
            $target = $weights[$t - 1] ?? [];

            // Kontowert zur Eröffnung (Leerverkäufe zählen als Schuld)
            $eqOpen = $cash;
            foreach ($ids as $iid) {
                $o = $panel['open'][$iid][$t];
                if ($o !== null) $eqOpen += $qty[$iid] * $o;
            }

            // Erst alles, was Bestand abbaut (Verkauf, Eindeckung), dann alles, was aufbaut —
            // so ist das Guthaben für die Käufe da und der Spielraum für neue Positionen bekannt
            $opens = [];
            foreach ($ids as $iid) {
                $o = $panel['open'][$iid][$t];
                if ($o === null || $o <= 0) continue;
                $cur  = $qty[$iid] * $o;
                $want = ($target[$iid] ?? 0.0) * $eqOpen;
                $diff = $want - $cur;
                // Ganz aussteigen immer; sonst nur oberhalb der Schwelle
                if (!($want == 0.0 && $cur != 0.0) && abs($diff) < $thresh * $eqOpen) continue;
                if (abs($diff) < 1e-9) continue;

                // Abbau: so viel vom Bestand, wie er über dem Ziel derselben Richtung liegt
                if ($cur > 0 && $want < $cur) {
                    $trade($iid, $want <= 0 ? -$qty[$iid] : $diff / $o, $o);
                } elseif ($cur < 0 && $want > $cur) {
                    $trade($iid, $want >= 0 ? -$qty[$iid] : $diff / $o, $o);
                }
                // Aufbau: was danach bis zum Ziel fehlt
                $rest = $want - $qty[$iid] * $o;
                if (abs($rest) > 1e-9 && ($rest > 0) === ($want > 0)) $opens[$iid] = $rest;
            }

            // Spielraum: Summe aller Positionen (Beträge) höchstens der Kontowert, kein Kredit
            $gross = 0.0;
            foreach ($ids as $iid) {
                $o = $panel['open'][$iid][$t];
                if ($o !== null) $gross += abs($qty[$iid]) * $o;
            }
            $room = max($eqOpen - $gross, 0.0);
            foreach ($opens as $iid => $rest) {
                $o = $panel['open'][$iid][$t];
                $value = min(abs($rest), $room);
                // Käufe zusätzlich auf das vorhandene Guthaben begrenzt
                if ($rest > 0) $value = min($value, $cash / (1 + $fee));
                if ($value <= 1e-9) continue;
                $room -= $value;
                $price = $o * ($rest > 0 ? 1 + $slip : 1 - $slip);
                $trade($iid, ($rest > 0 ? 1 : -1) * $value / $price, $o);
            }

            // Kontowert zum Schluss; Leihgebühr auf den Wert der Leerverkäufe
            $posValue = 0.0;
            $grossValue = 0.0;
            $shortValue = 0.0;
            foreach ($ids as $iid) {
                $c = $panel['close'][$iid][$t];
                if ($c === null) continue;
                $posValue += $qty[$iid] * $c;
                $grossValue += abs($qty[$iid]) * $c;
                if ($qty[$iid] < 0) $shortValue -= $qty[$iid] * $c;
            }
            if ($shortValue > 0 && $borrow > 0) {
                $cash -= $shortValue * $borrow;
                $borrowPaid += $shortValue * $borrow;
            }
            $eqClose = $cash + $posValue;
            if ($eqClose <= 0) {
                // Leerverkauf hat das Konto aufgezehrt: Totalverlust, kein Weiterhandeln
                $eqClose = 0.0;
                $ruined = true;
            }
            $equity[] = $eqClose;
            $exposureSum += $eqClose > 0 ? $grossValue / $eqClose : 0.0;
        }

        $bars = count($equity) - 1;
        $m = TradingStats::equityMetrics($equity, $ppy);
        $avgEquity = TradingStats::mean($equity);
        $years = max($bars / $ppy, 1e-9);

        return [
            'bars'          => $bars,
            'total_return'  => $m['total_return'],
            'cagr'          => $m['cagr'],
            'volatility'    => $m['volatility'],
            'sharpe'        => $m['sharpe'],
            'sortino'       => $m['sortino'],
            'max_drawdown'  => $m['max_drawdown'],
            'trades'        => $trades,
            'win_rate'      => $closed > 0 ? $wins / $closed : 0.0,
            'profit_factor' => $grossLoss > 0 ? $grossProfit / $grossLoss : ($grossProfit > 0 ? 99.0 : 0.0),
            'fees_paid'     => $feesPaid + $borrowPaid,
            'turnover'      => $avgEquity > 0 ? $traded / $avgEquity / $years : 0.0,
            'exposure'      => $bars > 0 ? $exposureSum / $bars : 0.0,
            'equity'        => $equity,
            'returns'       => $m['returns'],
        ];
    }

    /**
     * Rendite von Kaufen-und-Halten eines Instruments über einen Abschnitt
     *
     * Gleiche Annahme wie im Backtest: Einstieg zur Eröffnung der ersten Stelle.
     *
     * @param array $panel Kurspanel
     * @param int   $iid   Instrument
     * @param int   $from  Erste Stelle (einschliesslich)
     * @param int   $to    Letzte Stelle (ausschliesslich)
     * @return float|null null, wenn das Instrument im Abschnitt nicht notiert
     */
    public static function buyAndHold(array $panel, int $iid, int $from, int $to): ?float {
        $from = max($from, 1);
        $to = min($to, count($panel['ts']));
        $start = $panel['open'][$iid][$from] ?? null;
        $end = $panel['close'][$iid][$to - 1] ?? null;
        return ($start && $end) ? $end / $start - 1 : null;
    }

    /**
     * Marktrenditen je Stelle und Instrument für den Timing-Test
     *
     * @param array $panel Kurspanel
     * @param int   $from  Erste Stelle (einschliesslich)
     * @param int   $to    Letzte Stelle (ausschliesslich)
     * @return array [k => [instrument_id => Rendite]]
     */
    public static function assetReturns(array $panel, int $from, int $to): array {
        $out = [];
        for ($t = max($from, 1); $t < $to; $t++) {
            $row = [];
            foreach ($panel['ids'] as $iid) {
                $a = $panel['close'][$iid][$t - 1];
                $b = $panel['close'][$iid][$t];
                $row[$iid] = ($a !== null && $b !== null && $a > 0) ? $b / $a - 1 : 0.0;
            }
            $out[] = $row;
        }
        return $out;
    }
}
