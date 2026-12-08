<?php
// backend/api/trading/lib/engine.php

/**
 * Hauptschleife des Handelssystems
 *
 * Ein Lauf (alle paar Minuten per Cron, backend/cli/trading-engine.php):
 *
 *   1. Marktdaten nachholen und prüfen (gemeinsam), danach je Mitarbeiter
 *      mit eigenem Handelssystem:
 *   2. je Konto: offene Orders mit dem Broker abgleichen
 *   3. je Konto: bei neuem Tagesbalken Zielgewichte bilden und umschichten
 *   4. Konten bewerten, Risiko überwachen
 *   5. fällige Arbeiten: Lebenszyklus der Strategien, Kapitalverteilung,
 *      Forschungszyklus, Tagesbericht
 *
 * Der Lauf ist wiederholbar: bricht er an beliebiger Stelle ab (Absturz,
 * Neustart), setzt der nächste Lauf dort auf — offene Orders werden
 * abgeglichen, bereits getroffene Entscheidungen erzeugen wegen der
 * eindeutigen client_order_id keine zweite Order.
 */
class TradingEngine {

    /** @var callable|null Wartefunktion (Sekunden) — in Tests ersetzt */
    public static $sleep = null;

    /**
     * Führt einen Lauf aus: Marktdaten einmal, danach jeder Benutzer für sich
     *
     * Jeder Mitarbeiter mit eigenem Handelssystem (users_trading) wird getrennt
     * bearbeitet; ein Fehler bei einem Benutzer hält die übrigen nicht auf.
     *
     * @param object $db   ApiDatabase
     * @param array  $opts force_research (bool), skip_research (bool), skip_report (bool),
     *                     only_user (int) — nur dieser Mitarbeiter
     * @return array Zusammenfassung des Laufs (Summen über alle Benutzer, Einzelheiten unter "users")
     */
    public static function run($db, array $opts = []): array {
        // Nie zwei Läufe gleichzeitig auf derselben Firmen-Datenbank
        $lock = $db->getOne("SELECT pg_try_advisory_lock(hashtext('oserp_trading_engine')) AS ok", []);
        if (!$lock || !$lock['ok']) {
            return ['skipped' => 'already_running'];
        }

        $before = TradingScope::id($db);
        $summary = ['bars' => 0, 'orders' => 0, 'errors' => [], 'users' => []];
        $users = [];
        try {
            $users = TradingScope::users($db);
            if (!empty($opts['only_user'])) {
                $users = array_values(array_intersect($users, [(int)$opts['only_user']]));
            }
            if (!$users) {
                $summary['skipped'] = 'no_users';
                return $summary;
            }
            TradingState::setGlobal($db, 'engine_heartbeat', gmdate('c'));

            // 1. Marktdaten (gemeinsam für alle Benutzer)
            $md = TradingMarketData::update($db);
            $summary['bars'] = $md['inserted'];
            $notices = [];
            foreach ($md['errors'] as $err) {
                $summary['errors'][] = 'Marktdaten: ' . $err;
                $notices[] = ['update_error', $err];
            }
            // 1a. Stimmungsreihe (gemeinsam): fehlt sie, gehen nur die Familien mood_* aus dem Markt
            $mood = TradingMood::update($db);
            if ($mood !== null && $mood['error'] !== null) {
                $summary['errors'][] = $mood['error'];
                $notices[] = ['update_error', $mood['error']];
            } elseif ($mood !== null) {
                $summary['mood'] = $mood['inserted'];
            }
            $funding = TradingMood::updateFunding($db);
            if ($funding !== null && $funding['error'] !== null) {
                $summary['errors'][] = $funding['error'];
                $notices[] = ['update_error', $funding['error']];
            } elseif ($funding !== null) {
                $summary['funding'] = $funding['inserted'];
            }
            // 1b. Nachrichtenlage (gemeinsam): ein Ausfall hält den Handel nicht auf
            try {
                $news = TradingNews::update($db, !empty($opts['force_news']));
                if ($news !== null) $summary['news'] = $news;
            } catch (Throwable $e) {
                $summary['news'] = ['fetched' => 0, 'errors' => [$e->getMessage()], 'assessment' => null];
            }

            $panel = TradingMarketData::panel($db);
            if (count($panel['ts']) < 50) {
                $summary['skipped'] = 'no_market_data';
                return $summary;
            }
            $quotes = [];
            try {
                $quotes = TradingMarketData::quotes($db);
            } catch (Throwable $e) {
                $summary['errors'][] = 'Kurse: ' . $e->getMessage();
                $notices[] = ['quotes_error', $e->getMessage()];
            }

            foreach ($users as $uid) {
                TradingScope::set($db, $uid);
                try {
                    // Störungen der Marktdaten gehören in das Protokoll jedes Benutzers
                    foreach ($notices as [$event, $message]) {
                        TradingAudit::log($db, 'marketdata', $event, ['message' => $message], 'warning');
                    }
                    $result = self::runUser($db, $panel, $quotes, $opts);
                } catch (Throwable $e) {
                    $result = ['orders' => 0, 'errors' => [$e->getMessage()]];
                }
                $summary['orders'] += (int)($result['orders'] ?? 0);
                foreach ($result['errors'] ?? [] as $err) {
                    $summary['errors'][] = 'Benutzer ' . $uid . ': ' . $err;
                }
                foreach (['research', 'report', 'lifecycle'] as $k) {
                    if (isset($result[$k])) $summary[$k] = true;
                }
                $summary['users'][$uid] = $result;
            }
        } finally {
            TradingScope::set($db, $before ?: null);
            // Offene Ansichten laden nach jedem Lauf neu (Kurse, Kontostand, Nachrichtenlage)
            if (!empty($users)) TradingLive::notify($db, 'engine');
            $db->execute("SELECT pg_advisory_unlock(hashtext('oserp_trading_engine'))", []);
        }
        return $summary;
    }

    /**
     * Bearbeitet das Handelssystem des Mitarbeiters der Sitzung
     *
     * @param object $db     ApiDatabase (Sitzung steht auf dem Mitarbeiter, TradingScope::set)
     * @param array  $panel  Kurspanel
     * @param array  $quotes Aktuelle Kurse
     * @param array  $opts   wie run()
     * @return array orders, errors und — wenn gelaufen — lifecycle, research, report
     */
    public static function runUser($db, array $panel, array $quotes, array $opts = []): array {
        TradingScope::requireId($db);
        $settings = TradingConfig::settings($db);
        if (($settings['engine_enabled'] ?? '1') !== '1') {
            return ['skipped' => 'engine_disabled'];
        }
        $summary = ['orders' => 0, 'errors' => []];
        $lastBar = end($panel['ts']);
        $dataFresh = (time() - $lastBar) < 4 * 86400;

        // 5a. Lebenszyklus und Kapitalverteilung einmal je Tag, VOR dem Handel:
        // eine heute ausgemusterte Strategie soll heute nicht mehr kaufen
        if (TradingState::get($db, 'lifecycle_day') !== gmdate('Y-m-d')) {
            $summary['lifecycle'] = TradingResearch::lifecycle($db);
            TradingState::set($db, 'lifecycle_day', gmdate('Y-m-d'));
        }
        TradingPortfolio::ensureAccounts($db);
        TradingPortfolio::allocate($db);

        // 2.–4. Konten
        foreach (TradingPortfolio::accounts($db) as $account) {
            try {
                $summary['orders'] += self::processAccount($db, $account, $panel, $quotes, $lastBar, $dataFresh);
            } catch (Throwable $e) {
                $summary['errors'][] = $account['name'] . ': ' . $e->getMessage();
                if (in_array($account['kind'], TradingPortfolio::BROKER_KINDS, true)) {
                    TradingRisk::recordError($db, $account['name'] . ': ' . $e->getMessage());
                } else {
                    TradingAudit::log($db, 'engine', 'account_error', ['message' => $e->getMessage()], 'warning', (int)$account['id']);
                }
            }
        }
        TradingRisk::monitor($db);
        if (!$summary['errors']) TradingRisk::recordSuccess($db);

        // 5b. Forschung
        $researchDue = ($settings['research_enabled'] ?? '1') === '1'
            && (time() - (int)TradingState::get($db, 'research_last_ts', '0')) >= (float)($settings['research_interval_hours'] ?? 24) * 3600;
        if (empty($opts['skip_research']) && ($researchDue || !empty($opts['force_research']))) {
            TradingState::set($db, 'research_last_ts', (string)time());
            $summary['research'] = TradingResearch::cycle($db, $panel, (array)($opts['research_families'] ?? []));
            TradingPortfolio::ensureAccounts($db);
        }

        // 5c. Tagesbericht
        if (empty($opts['skip_report']) && (int)gmdate('G') >= (int)($settings['report_hour'] ?? 6)
            && TradingState::get($db, 'report_day') !== gmdate('Y-m-d')) {
            TradingReport::generate($db, $panel);
            TradingState::set($db, 'report_day', gmdate('Y-m-d'));
            $summary['report'] = true;
        }
        return $summary;
    }

    /**
     * Bearbeitet ein Konto: abgleichen, umschichten, absichern, bewerten
     *
     * @param object $db        ApiDatabase
     * @param array  $account   Zeile aus TradingPortfolio::accounts
     * @param array  $panel     Kurspanel
     * @param array  $quotes    Aktuelle Kurse
     * @param int    $lastBar   Unix-Zeit des letzten abgeschlossenen Balkens
     * @param bool   $dataFresh false, wenn die Marktdaten veraltet sind
     * @return int Zahl der neu aufgegebenen Orders
     */
    public static function processAccount($db, array $account, array $panel, array $quotes, int $lastBar, bool $dataFresh): int {
        $broker = TradingBrokers::forAccount($db, $account, $quotes);
        $usesBroker = in_array($account['kind'], TradingPortfolio::BROKER_KINDS, true);
        TradingOrders::sync($db, $account, $broker);

        $orders = 0;
        $lastSignal = $account['last_signal_ts'] ? strtotime($account['last_signal_ts'] . ' UTC') : 0;
        if ($lastBar > $lastSignal && $quotes && $dataFresh) {
            $blocked = TradingRisk::tradingBlocked($db, $account);
            if ($blocked === null) {
                // Leihgebühr: auf Papierkonten die Annahme der Simulation; auf Margin-Konten dieselbe
                // Annahme als Schätzung, damit die Buchführung nicht günstiger rechnet als der Broker
                self::chargeShortBorrow($db, $account, $panel, $quotes, $lastSignal, $lastBar);
                $orders = self::rebalance($db, $account, $broker, $panel, $quotes, $lastBar);
                $db->execute("UPDATE my_accounts_trading SET last_signal_ts = to_timestamp(:ts) AT TIME ZONE 'UTC' WHERE id = :id",
                    [':ts' => $lastBar, ':id' => $account['id']]);
                // Die Umschichtung hat die Nachrichtenlage von jetzt schon berücksichtigt
                $risk = TradingNews::effectiveRisk($db);
                TradingState::set($db, 'news_applied_' . $account['id'], $risk ? $risk['market'] . ':' . $risk['instrument'] : '0:0');
            }
        } elseif ($lastSignal > 0 && $quotes && $dataFresh) {
            $orders = self::newsReduce($db, $account, $broker, $panel, $quotes, $lastBar);
        }
        if ($usesBroker && $quotes && TradingRisk::tradingBlocked($db, $account) === null) {
            self::protectiveStops($db, $account, $broker, $quotes);
        }
        if ($usesBroker) self::marginWatch($db, $account, $broker);
        TradingPortfolio::snapshot($db, (int)$account['id'], TradingPortfolio::value($db, $account, $quotes, $panel));
        return $orders;
    }

    /**
     * Verkleinert die Bestände sofort, wenn das Nachrichtenrisiko zwischen zwei Tagesbalken springt
     *
     * Umgeschichtet wird sonst nur einmal je Tagesbalken; ohne diesen Schritt wirkte
     * eine Nachricht erst am nächsten Tag. Ausgelöst wird, wenn der wirksame
     * Risikowert (Markt oder ein einzelnes Instrument) über 50 liegt und seit der
     * letzten Umschichtung um mindestens news_jump_points gestiegen ist. Es entstehen
     * ausschliesslich Teilverkäufe und Teileindeckungen auf die gedämpften
     * Zielgewichte — nie ein Kauf, nie ein neuer Leerverkauf. Fällt das Risiko
     * wieder, wachsen die Bestände erst mit der nächsten regulären Umschichtung.
     *
     * @param object        $db      ApiDatabase
     * @param array         $account Kontozeile
     * @param TradingBroker $broker  Adapter
     * @param array         $panel   Kurspanel
     * @param array         $quotes  Aktuelle Kurse
     * @param int           $lastBar Unix-Zeit des letzten Tagesbalkens
     * @return int Zahl der aufgegebenen Orders
     */
    public static function newsReduce($db, array $account, TradingBroker $broker, array $panel, array $quotes, int $lastBar): int {
        $settings = TradingConfig::settings($db);
        if ((float)($settings['news_max_reduction_pct'] ?? 0) <= 0) return 0;
        $risk = TradingNews::effectiveRisk($db);
        if ($risk === null) return 0;
        $key = 'news_applied_' . $account['id'];
        $applied = array_map('intval', explode(':', TradingState::get($db, $key, '0:0') . ':0'));
        $jump = max(1.0, (float)($settings['news_jump_points'] ?? 10));
        $up = fn(int $now, int $before) => $now > TradingNews::RISK_NEUTRAL && $now - $before >= $jump;
        if (!$up($risk['market'], $applied[0]) && !$up($risk['instrument'], $applied[1])) return 0;
        if (TradingRisk::tradingBlocked($db, $account) !== null) return 0;

        $suffix = 'n' . $risk['market'] . 'i' . $risk['instrument'];
        $orders = self::rebalance($db, $account, $broker, $panel, $quotes, $lastBar, $suffix);
        // Auch ohne Order merken (kein Bestand, Mindestordergrösse): sonst prüft jeder Minutenlauf dasselbe erneut
        TradingState::set($db, $key, max($risk['market'], $applied[0]) . ':' . max($risk['instrument'], $applied[1]));
        TradingAudit::log($db, 'engine', 'news_reduction',
            ['market_risk' => $risk['market'], 'instrument_risk' => $risk['instrument'], 'before' => $applied[0] . ':' . $applied[1], 'orders' => $orders],
            'warning', (int)$account['id']);
        return $orders;
    }

    /**
     * Überwacht die Sicherheiten eines Margin-Kontos
     *
     * Liegt der Margin-Stand beim Broker unter min_margin_level_pct, eröffnet die
     * Risk-Engine keine Leerverkäufe mehr (TradingRisk::checkOrder); hier entsteht
     * dazu einmal je Tag eine kritische Meldung. Eindeckungen und Schutzstopps
     * bleiben möglich — eine Sperre würde gerade sie verhindern.
     *
     * @param object        $db      ApiDatabase
     * @param array         $account Kontozeile
     * @param TradingBroker $broker  Adapter
     */
    public static function marginWatch($db, array $account, TradingBroker $broker): void {
        if (!($broker instanceof TradingMarginBroker) || !$broker->marginEnabled() || !TradingPortfolio::marginEnabled($db, $account)) return;
        if (!$db->getOne("SELECT 1 AS x FROM my_positions_trading WHERE account_id = :a AND qty < 0 LIMIT 1", [':a' => $account['id']])) return;
        $status = $broker->marginStatus();
        TradingState::set($db, 'margin_status_' . $account['id'], json_encode($status + ['ts' => gmdate('c')]));
        $min = (float)(TradingConfig::limits($db)['min_margin_level_pct'] ?? 300);
        if ($status['margin_level'] !== null && $status['margin_level'] < $min && TradingState::get($db, 'margin_warn_' . $account['id']) !== gmdate('Y-m-d')) {
            TradingState::set($db, 'margin_warn_' . $account['id'], gmdate('Y-m-d'));
            TradingAudit::log($db, 'risk', 'margin_level_low', ['margin_level' => $status['margin_level'], 'limit' => $min, 'margin' => $status['margin'], 'equity' => $status['equity']], 'critical', (int)$account['id']);
        }
    }

    /**
     * Belastet einem Papierkonto die Leihgebühr seiner Leerverkäufe
     *
     * Je Tagesbalken short_borrow_bps_day auf den Wert der Leerverkäufe — dieselbe
     * Annahme wie im Backtest, damit der Vorwärtstest nicht günstiger rechnet.
     *
     * @param object $db         ApiDatabase
     * @param array  $account    Kontozeile
     * @param array  $panel      Kurspanel
     * @param array  $quotes     Aktuelle Kurse
     * @param int    $lastSignal Unix-Zeit des zuletzt verarbeiteten Balkens (0 = noch keiner)
     * @param int    $lastBar    Unix-Zeit des neuen Balkens
     */
    public static function chargeShortBorrow($db, array $account, array $panel, array $quotes, int $lastSignal, int $lastBar): void {
        $rate = (float)(TradingConfig::settings($db)['short_borrow_bps_day'] ?? 12) / 10000;
        $short = TradingPortfolio::value($db, $account, $quotes, $panel)['short_value'];
        if ($rate <= 0 || $short <= 0) return;
        $days = $lastSignal > 0 ? max(1, (int)round(($lastBar - $lastSignal) / 86400)) : 1;
        $db->execute("UPDATE my_accounts_trading SET cash = cash - :fee WHERE id = :id",
            [':fee' => TradingOrders::dec($short * $rate * $days), ':id' => $account['id']]);
    }

    /**
     * Schichtet ein Konto auf seine Zielgewichte um
     *
     * Erst der Abbau (Verkauf, Eindeckung), dann der Aufbau (Kauf mit dem
     * tatsächlich vorhandenen Guthaben, Leerverkauf). Negative Zielgewichte sind
     * Leerverkäufe und nur auf Papierkonten möglich. Jede Order geht einzeln
     * durch die Risk-Engine.
     *
     * @param object        $db      ApiDatabase
     * @param array         $account Kontozeile
     * @param TradingBroker $broker  Adapter
     * @param array         $panel   Kurspanel
     * @param array         $quotes  Aktuelle Kurse
     * @param int           $lastBar Unix-Zeit des Signalbalkens
     * @param string        $reduceKey leer = volle Umschichtung; sonst nur Abbau (Teilverkauf, Teileindeckung)
     *                                 mit dieser Kennung im Orderschlüssel — siehe newsReduce
     * @return int Zahl der aufgegebenen Orders
     */
    public static function rebalance($db, array $account, TradingBroker $broker, array $panel, array $quotes, int $lastBar, string $reduceKey = ''): int {
        $settings = TradingConfig::settings($db);
        $limits = TradingConfig::limits($db);
        $thresh = (float)($settings['rebalance_threshold_pct'] ?? 5) / 100;
        $feeRate = (float)($settings['fee_bps'] ?? 40) / 10000;
        $usesBroker = in_array($account['kind'], TradingPortfolio::BROKER_KINDS, true);
        $signalKey = gmdate('Ymd', $lastBar) . $reduceKey;
        $reduceOnly = $reduceKey !== '';
        $lastIdx = count($panel['ts']) - 1;

        $target = TradingPortfolio::targetWeights($db, $account, $panel);
        $value = TradingPortfolio::value($db, $account, $quotes, $panel);
        $positions = TradingPortfolio::positions($db, (int)$account['id']);
        $equity = $value['equity'];
        if ($equity <= 0) return 0;
        $dayStart = TradingPortfolio::dayStartEquity($db, $account);

        $instruments = [];
        foreach ($db->getAll(
            "SELECT i.id, i.symbol, i.qty_decimals, i.min_order_value, COALESCE(s.venue_symbol, '') AS venue_symbol
             FROM instruments_trading i
             LEFT JOIN instrument_symbols_trading s ON s.instrument_id = i.id AND s.venue = :venue", [':venue' => $account['venue'] ?? '']
        ) ?: [] as $i) {
            $instruments[(int)$i['id']] = $i;
        }

        // Margin-Konto: Leerverkauf beim Broker nur, wenn der Benutzer ihn an der Verbindung eingeschaltet
        // hat UND der Adapter ihn kann. Der Stand der Sicherheiten wird einmal je Umschichtung gelesen.
        $marginOn = $usesBroker && $broker instanceof TradingMarginBroker && $broker->marginEnabled() && TradingPortfolio::marginEnabled($db, $account);
        $marginCtx = [];
        if ($marginOn) {
            try {
                $marginCtx = ['margin_level' => $broker->marginStatus()['margin_level']];
            } catch (Throwable $e) {
                // Stand unbekannt: die Risk-Engine eröffnet dann keinen Leerverkauf
                TradingAudit::log($db, 'broker', 'margin_status_error', ['message' => $e->getMessage()], 'warning', (int)$account['id']);
            }
        }

        $ctxFor = function (int $iid) use ($db, $account, $quotes, $panel, $lastIdx, $dayStart, $instruments, $marginCtx) {
            // Bewertung frisch: vorherige Orders dieses Laufs haben Bestand und Guthaben verändert
            $v = TradingPortfolio::value($db, $account, $quotes, $panel);
            $pos = TradingPortfolio::positions($db, (int)$account['id']);
            return [
                'quote' => $quotes[$iid] ?? null, 'equity' => $v['equity'],
                'position_value' => $v['by_instrument'][$iid] ?? 0.0, 'positions_value' => $v['positions_value'],
                'gross_value' => $v['gross_value'], 'short_value' => $v['short_value'],
                'position_qty' => $pos[$iid]['qty'] ?? 0.0, 'last_close' => $panel['close'][$iid][$lastIdx] ?? null,
                'day_start_equity' => $dayStart, 'venue_symbol' => $instruments[$iid]['venue_symbol'] ?? '',
            ] + $marginCtx;
        };

        // Leerverkauf: in der Simulation und auf Margin-Konten, und nur, wenn die Grenze ihn
        // zulässt. Ein Brokerkonto ohne Margin bekommt nie negative Ziele
        // (TradingPortfolio::targetWeights); die Risk-Engine lehnt einen Leerverkauf dort zusätzlich ab.
        $shortOk = (!$usesBroker || $marginOn) && (float)($limits['max_short_exposure_pct'] ?? 0) > 0;

        $place = function (int $iid, string $side, float $qty, string $key, string $reason) use ($db, $account, $broker, $quotes, $ctxFor, &$count) {
            $effect = ['short' => 'open_short', 'cover' => 'close_short', 'reduce_short' => 'close_short'][$reason] ?? null;
            $order = TradingOrders::create($db, $account, $iid, $side, 'market', $qty, $key,
                ['strategy_version_id' => $account['version_id'] ?? null, 'reference_price' => $quotes[$iid]['price'], 'reason' => $reason, 'position_effect' => $effect]);
            if ($order) {
                TradingOrders::submit($db, $account, $order, $broker, $ctxFor($iid));
                $count++;
            }
        };

        // 1. Abbau: Bestand verkaufen, Leerverkauf eindecken. 2. Aufbau: kaufen, leerverkaufen.
        $count = 0;
        $opens = [];
        $ids = array_unique(array_merge(array_keys($target), array_keys($positions)));
        foreach ($ids as $iid) {
            $q = $quotes[$iid] ?? null;
            $ins = $instruments[$iid] ?? null;
            if (!$q || !$ins) continue;
            if ($usesBroker && $ins['venue_symbol'] === '') continue;   // beim Broker nicht handelbar

            $cur = $value['by_instrument'][$iid] ?? 0.0;
            $posQty = $positions[$iid]['qty'] ?? 0.0;
            $want = ($target[$iid] ?? 0.0) * $equity;
            if ($want < 0 && !$shortOk) $want = 0.0;
            $diff = $want - $cur;
            $exit = $want == 0.0 && $cur != 0.0;
            // Die Schwelle gegen Hin-und-her-Handel gilt für die Tagesumschichtung; der Abbau
            // nach einem Nachrichtensprung ist kleiner als sie und soll trotzdem greifen
            if (!$exit && abs($diff) < max($reduceOnly ? 0.0 : $thresh * $equity, (float)$ins['min_order_value'])) continue;

            if ($cur > 0 && $want < $cur) {
                // Verkauf aus dem Bestand
                $all = $want <= 0;
                $qty = $all ? $posQty : min($posQty, -$diff / $q['price']);
                if ($usesBroker) {
                    // Schutzstopp gibt den Bestand erst nach dem Storno frei
                    TradingOrders::cancelOpen($db, $account, $broker, 'Umschichtung', $iid, 'sell');
                    $brokerQty = $broker->getPositionQty($ins['venue_symbol']);
                    if ($brokerQty < $qty * 0.98) {
                        TradingRisk::lock($db, $account['kind'] === 'live' ? 'live' : 'all', 'position_mismatch',
                            sprintf('%s: Broker meldet %s Stück %s, verbucht sind %s', $account['name'], $brokerQty, $ins['symbol'], $posQty));
                        return $count;
                    }
                    $qty = min($qty, $brokerQty);
                }
                $qty = self::floorQty($qty, (int)$ins['qty_decimals'], $all && !$usesBroker);
                if ($qty > 0) $place($iid, 'sell', $qty, $signalKey, $all ? 'exit' : 'reduce');
            } elseif ($cur < 0 && $want > $cur) {
                // Leerverkauf eindecken (Simulation oder Margin-Konto)
                $all = $want >= 0;
                $qty = $all ? -$posQty : min(-$posQty, $diff / $q['ask']);
                if ($usesBroker) {
                    if (!$marginOn) continue;   // Margin inzwischen abgeschaltet: die Position bleibt dem Benutzer und dem Schutzstopp beim Broker
                    // Schutzstopp gibt die Position erst nach dem Storno frei
                    TradingOrders::cancelOpen($db, $account, $broker, 'Umschichtung', $iid, 'buy');
                    $brokerQty = $broker->getShortQty($ins['venue_symbol']);
                    if ($brokerQty < $qty * 0.98) {
                        TradingRisk::lock($db, $account['kind'] === 'live' ? 'live' : 'all', 'position_mismatch',
                            sprintf('%s: Broker meldet %s Stück %s leerverkauft, verbucht sind %s', $account['name'], $brokerQty, $ins['symbol'], -$posQty));
                        return $count;
                    }
                    $qty = min($qty, $brokerQty);
                }
                $qty = self::floorQty($qty, (int)$ins['qty_decimals'], $all && !$usesBroker);
                if ($qty > 0) $place($iid, 'buy', $qty, $signalKey . 'c', $all ? 'cover' : 'reduce_short');
            }

            // Was danach bis zum Ziel fehlt, ist Aufbau in Richtung des Ziels
            $rest = $want - (($want > 0) === ($cur > 0) ? $cur : 0.0);
            if (!$reduceOnly && $want != 0.0 && abs($rest) >= (float)$ins['min_order_value'] && ($rest > 0) === ($want > 0)) $opens[$iid] = $rest;
        }
        if ($reduceOnly) return $count;

        // Verkäufe beim Broker kurz abwarten, damit das Guthaben für die Käufe da ist
        if ($usesBroker && $count > 0) {
            for ($i = 0; $i < 3; $i++) {
                self::wait(2);
                TradingOrders::sync($db, $account, $broker);
            }
        }

        uasort($opens, fn($a, $b) => abs($b) <=> abs($a));
        foreach ($opens as $iid => $rest) {
            $q = $quotes[$iid];
            $ins = $instruments[$iid];
            if ($rest < 0) {
                // Leerverkauf eröffnen: Grösse und Grenzen prüft die Risk-Engine
                $qty = self::floorQty(-$rest / $q['bid'], (int)$ins['qty_decimals'], false);
                if ($qty > 0) $place($iid, 'sell', $qty, $signalKey . 's', 'short');
                continue;
            }
            $cash = (float)$db->getOne("SELECT cash FROM my_accounts_trading WHERE id = :id", [':id' => $account['id']])['cash'];
            // Der Erlös eigener Leerverkäufe liegt im Guthaben, ist aber deren Sicherheit — nicht verkaufbar
            $free = $cash - 2 * TradingPortfolio::value($db, $account, $quotes, $panel)['short_value'];
            // Puffer für Gebühr, Slippage und Kursbewegung bis zur Ausführung
            $spend = min($rest, $free / (1 + $feeRate) * 0.995);
            if ($account['kind'] === 'live') $spend = min($spend, (float)($limits['max_order_value'] ?? 0));
            if ($spend < (float)$ins['min_order_value']) continue;
            $qty = self::floorQty($spend / $q['ask'], (int)$ins['qty_decimals'], false);
            if ($qty > 0) $place($iid, 'buy', $qty, $signalKey, 'increase');
        }
        return $count;
    }

    /**
     * Hält für jeden Bestand eines Brokerkontos einen Stopp beim Broker
     *
     * Sicherheitsnetz für den Fall, dass die Engine ausfällt: der Stopp liegt
     * beim Broker und greift auch ohne uns. Abstand = protective_stop_pct unter
     * dem Einstandskurs (0 = aus); bei einem Leerverkauf auf einem Margin-Konto
     * derselbe Abstand darüber, als Kauf, der nur eindecken darf.
     *
     * @param object        $db      ApiDatabase
     * @param array         $account Kontozeile
     * @param TradingBroker $broker  Adapter
     * @param array         $quotes  Aktuelle Kurse
     */
    public static function protectiveStops($db, array $account, TradingBroker $broker, array $quotes): void {
        $pct = (float)(TradingConfig::limits($db)['protective_stop_pct'] ?? 0);
        if ($pct <= 0) return;
        $marginOn = $broker instanceof TradingMarginBroker && $broker->marginEnabled() && TradingPortfolio::marginEnabled($db, $account);

        // Je Bestand der Stopp auf der Gegenseite: Verkauf unter dem Einstand, bei einem Leerverkauf Kauf darüber
        $rows = $db->getAll(
            "SELECT p.instrument_id, p.qty, p.avg_price, i.qty_decimals, s.venue_symbol,
                    (SELECT COALESCE(sum(o.qty - o.filled_qty), 0) FROM my_orders_trading o
                      WHERE o.account_id = p.account_id AND o.instrument_id = p.instrument_id
                        AND o.side = CASE WHEN p.qty > 0 THEN 'sell' ELSE 'buy' END
                        AND o.order_type IN ('stop', 'stop_limit') AND o.status IN ('submitting', 'submitted', 'partially_filled')) AS stop_qty
             FROM my_positions_trading p
             JOIN instruments_trading i ON i.id = p.instrument_id
             JOIN instrument_symbols_trading s ON s.instrument_id = p.instrument_id AND s.venue = :venue
             WHERE p.account_id = :aid AND p.qty <> 0",
            [':venue' => $account['venue'], ':aid' => $account['id']]
        ) ?: [];

        foreach ($rows as $p) {
            $iid = (int)$p['instrument_id'];
            $short = (float)$p['qty'] < 0;
            if ($short && !$marginOn) continue;
            $side = $short ? 'buy' : 'sell';
            $qty = self::floorQty(abs((float)$p['qty']), (int)$p['qty_decimals'], false);
            $q = $quotes[$iid] ?? null;
            if ($qty <= 0 || !$q) continue;
            // Stopp passt noch zum Bestand
            if (abs((float)$p['stop_qty'] - $qty) <= $qty * 0.01) continue;

            TradingOrders::cancelOpen($db, $account, $broker, 'Schutzstopp anpassen', $iid, $side);
            $stop = (float)$p['avg_price'] * (1 + ($short ? 1 : -1) * $pct / 100);
            // Kurs liegt schon jenseits des Stopps: die Strategie entscheidet beim nächsten Signal
            if ($short ? $stop <= $q['ask'] : $stop >= $q['bid']) continue;
            $caps = $broker->capabilities($p['venue_symbol']);
            $type = in_array('stop', $caps, true) ? 'stop' : (in_array('stop_limit', $caps, true) ? 'stop_limit' : null);
            if ($type === null) continue;
            $opts = ['stop_price' => $stop, 'reason' => 'protective_stop', 'reference_price' => $q['price'], 'position_effect' => $short ? 'close_short' : null];
            if ($type === 'stop_limit') $opts['limit_price'] = $stop * ($short ? 1.02 : 0.98);
            $order = TradingOrders::create($db, $account, $iid, $side, $type, $qty, 'stop-' . time(), $opts);
            if ($order) {
                $value = TradingPortfolio::value($db, $account, $quotes, ['ts' => [0], 'close' => []]);
                TradingOrders::submit($db, $account, $order, $broker, [
                    'quote' => $q, 'equity' => $value['equity'], 'position_qty' => (float)$p['qty'],
                    'venue_symbol' => $p['venue_symbol'],
                ]);
            }
        }
    }

    /**
     * Not-Aus: Sperre setzen und alle offenen Orders aller Konten stornieren
     *
     * Bestände werden nicht verkauft — das entscheidet der Benutzer.
     *
     * @param object $db    ApiDatabase
     * @param string $actor Wer ausgelöst hat (user:<login>)
     * @return int Zahl der stornierten Orders
     */
    public static function killSwitch($db, string $actor): int {
        TradingRisk::lock($db, 'all', 'kill_switch', 'Not-Aus ausgelöst', $actor);
        $n = 0;
        foreach (TradingPortfolio::accounts($db) as $account) {
            try {
                $broker = TradingBrokers::forAccount($db, $account, []);
                $n += TradingOrders::cancelOpen($db, $account, $broker, 'Not-Aus');
                if (in_array($account['kind'], TradingPortfolio::BROKER_KINDS, true)) {
                    // Auch was wir nicht (mehr) kennen: alles Offene beim Broker stornieren
                    $broker->cancelAll();
                }
            } catch (Throwable $e) {
                TradingAudit::log($db, $actor, 'kill_switch_error', ['message' => $e->getMessage()], 'critical', (int)$account['id']);
            }
        }
        return $n;
    }

    /**
     * Rundet eine Stückzahl auf die handelbare Stellenzahl ab
     *
     * @param float $qty      Stückzahl
     * @param int   $decimals Nachkommastellen des Instruments
     * @param bool  $exact    true = unverändert (vollständiger Ausstieg im Simulator)
     * @return float
     */
    public static function floorQty(float $qty, int $decimals, bool $exact): float {
        if ($exact) return $qty;
        $f = pow(10, $decimals);
        return floor($qty * $f + 1e-9) / $f;
    }

    /**
     * Wartet (in Tests ersetzbar)
     *
     * @param int $seconds Sekunden
     */
    private static function wait(int $seconds): void {
        if (self::$sleep !== null) {
            (self::$sleep)($seconds);
        } elseif (!TradingGuard::isTestMode()) {
            sleep($seconds);
        }
    }
}
