<?php
// backend/api/trading/trading.php

/**
 * API der Erweiterung „KI-Trading“
 *
 * Nur die Funktionen in dieser Datei sind über `action` aufrufbar. Alles
 * Übrige des Handelssystems (lib/) besteht aus Klassen und ist von aussen
 * nicht erreichbar — insbesondere gibt es keine Aktion, die eine einzelne
 * Order aufgibt.
 *
 * Jeder Mitarbeiter hat sein eigenes Handelssystem. Alle Aktionen wirken nur
 * auf das System des angemeldeten Mitarbeiters: die Abfragen laufen über die
 * Sichten my_*_trading, die die Datenbank auf oserp.employee_id der Sitzung
 * begrenzt (von DbhCompany aus dem Login gesetzt, nie aus dem Request).
 *
 * Rechte:
 *   eigenes System: lesen, Not-Aus, Echtgeldhandel aktivieren/deaktivieren,
 *   eigene Grenzen, Einstellungen, Broker-Zugänge, Sperren aufheben,
 *   Lauf anstossen                                    der Mitarbeiter selbst
 *   Firmenweites: Instrumente, Datenquelle der Kurse   nur Systemadministratoren
 */

/**
 * Hilfsfunktionen der API (als Klasse, damit sie nicht selbst aufrufbar sind)
 */
class TradingApi {

    /** @var array|null Nur für automatisierte Tests auf der Kommandozeile: ['login' => string, 'admin' => bool] */
    public static $testUser = null;

    /**
     * Ersatzbenutzer der Tests — greift ausschliesslich im Testmodus auf der Kommandozeile
     *
     * @return array|null
     */
    private static function testUser(): ?array {
        return (PHP_SAPI === 'cli' && TradingGuard::isTestMode()) ? self::$testUser : null;
    }

    /** Höchstzahl der Strategien, die die Grafik zum Vergleich zeigt */
    const COMPARE_MAX = 4;

    /** Einstellungen, die für die ganze Firma gelten (Sicht my_settings_trading, Spalte company_wide) */
    const COMPANY_SETTINGS = ['market_data_source', 'news_enabled', 'news_interval_hours', 'news_sentiment_url', 'news_jump_points'];

    /**
     * Firmen-Datenbank; bricht ab, wenn die Erweiterung nicht aktiv ist oder
     * die Sitzung keinem Mitarbeiter der Firma gehört
     *
     * @return ApiDatabase
     */
    public static function db() {
        $db = DbhCompany::begin();
        if (!isExtensionActive($db, 'trading')) {
            throw new ApiError('EXTENSION_INACTIVE', 'Die Erweiterung KI-Trading ist für diese Firma nicht aktiviert');
        }
        if (TradingScope::id($db) <= 0) {
            throw new ApiError('NO_EMPLOYEE', 'Zu dieser Anmeldung gibt es in der Firma keinen Mitarbeiter');
        }
        return $db;
    }

    /**
     * Richtet das Handelssystem des angemeldeten Mitarbeiters ein, falls es noch fehlt
     *
     * Ab dann bearbeitet die Engine diesen Mitarbeiter: virtuelles Portfolio,
     * Forschung, Tagesbericht. Echtgeld bleibt aus, bis er es selbst freigibt.
     *
     * @param object $db ApiDatabase
     */
    public static function ensureUser($db): void {
        $uid = TradingScope::requireId($db);
        if ($db->getOne("SELECT 1 AS x FROM users_trading WHERE employee_id = :uid", [':uid' => $uid])) return;
        TradingGuard::asUser($db, function ($db) use ($uid) {
            $db->execute("INSERT INTO users_trading (employee_id) VALUES (:uid) ON CONFLICT (employee_id) DO NOTHING", [':uid' => $uid]);
        });
        TradingPortfolio::ensureAccounts($db);
        TradingAudit::log($db, 'user:' . self::login(), 'trading_user_created', []);
    }

    /**
     * Betrag einer virtuellen Ein- oder Auszahlung aus dem Request (auf Cent gerundet)
     *
     * @param array $data Request
     * @return float grösser als 0
     */
    public static function virtualAmount($data): float {
        $amount = round((float)str_replace(',', '.', (string)($data['amount'] ?? 0)), 2);
        if (!is_finite($amount) || $amount <= 0 || $amount > 100000000) {
            throw new ApiError('VALIDATION_ERROR', 'Der Betrag muss grösser als 0 sein und darf 100.000.000 nicht übersteigen');
        }
        return $amount;
    }

    /**
     * Virtuelles Gesamtportfolio des Mitarbeiters mit dem höchsten Betrag einer Auszahlung
     *
     * Auszahlbar ist freies Guthaben, begrenzt so, dass Startkapital und jeder Stand des
     * bisherigen Verlaufs nach dem Abzug mindestens 1 betragen.
     *
     * @param object $db ApiDatabase
     * @return array|null id, currency, start_capital, cash, withdrawable
     */
    public static function virtualAccount($db): ?array {
        $row = $db->getOne(
            "SELECT a.id, a.currency, a.start_capital, a.cash,
                    GREATEST(0, trunc(LEAST(a.cash, a.start_capital - 1,
                        COALESCE((SELECT min(e.equity) FROM my_equity_trading e WHERE e.account_id = a.id), a.start_capital) - 1)::numeric, 2)) AS withdrawable
             FROM my_accounts_trading a WHERE a.kind = 'portfolio_paper' AND a.closed_at IS NULL ORDER BY a.id LIMIT 1", []
        );
        if (!$row) return null;
        return ['id' => (int)$row['id'], 'currency' => $row['currency'], 'start_capital' => (float)$row['start_capital'],
                'cash' => (float)$row['cash'], 'withdrawable' => (float)$row['withdrawable']];
    }

    /**
     * Bucht eine virtuelle Ein- (positiv) oder Auszahlung (negativ) auf das virtuelle Gesamtportfolio
     *
     * Der Betrag gilt als von Anfang an ein- bzw. nie eingezahlt: Startkapital, Guthaben,
     * Höchststand und der bisherige Verlauf ändern sich um denselben Betrag.
     *
     * @param object $db     ApiDatabase
     * @param float  $amount Betrag mit Vorzeichen
     * @param string $event  Ereignis im Protokoll
     * @return array amount (ohne Vorzeichen), start_capital, cash, withdrawable
     */
    public static function virtualTransfer($db, float $amount, string $event): array {
        $before = self::virtualAccount($db);
        if (!$before) {
            throw new ApiError('DATA_NOT_FOUND', 'Virtuelles Portfolio nicht gefunden');
        }
        $limit = function (float $max, string $currency) {
            return new ApiError('VALIDATION_ERROR', 'Auszahlbar sind höchstens ' . number_format($max, 2, ',', '.') . ' ' . $currency
                . ' (freies Guthaben; Startkapital und bisheriger Verlauf müssen über null bleiben)');
        };
        if ($amount < 0 && -$amount > $before['withdrawable'] + 0.000001) {
            throw $limit($before['withdrawable'], $before['currency']);
        }
        $ok = TradingGuard::asUser($db, function ($db) use ($amount, $before) {
            $dec = TradingOrders::dec($amount);
            // Die Grenzen stehen noch einmal in der Anweisung: zwischen Prüfung und Buchung kann die Engine gehandelt haben
            $row = $db->getOne(
                "UPDATE my_accounts_trading a
                    SET start_capital = start_capital + :a1, cash = cash + :a2, peak_equity = COALESCE(peak_equity, start_capital) + :a3
                  WHERE a.id = :id AND a.cash + :a4 >= LEAST(a.cash, 0) AND a.start_capital + :a5 >= LEAST(a.start_capital, 1)
                    AND NOT EXISTS (SELECT 1 FROM my_equity_trading e WHERE e.account_id = a.id AND e.equity + :a6 < LEAST(e.equity, 1))
              RETURNING id",
                [':a1' => $dec, ':a2' => $dec, ':a3' => $dec, ':a4' => $dec, ':a5' => $dec, ':a6' => $dec, ':id' => $before['id']]
            );
            if (!$row) return false;
            $db->execute("UPDATE my_equity_trading SET equity = equity + :a1, cash = cash + :a2 WHERE account_id = :id",
                [':a1' => $dec, ':a2' => $dec, ':id' => $before['id']]);
            return true;
        });
        $after = self::virtualAccount($db);
        if (!$ok) {
            throw $limit($after['withdrawable'], $after['currency']);
        }
        TradingAudit::log($db, 'user:' . self::login(), $event,
            ['amount' => abs($amount), 'currency' => $after['currency'], 'start_capital' => $after['start_capital']], 'info', $after['id']);
        return ['amount' => abs($amount), 'start_capital' => $after['start_capital'], 'cash' => $after['cash'], 'withdrawable' => $after['withdrawable']];
    }

    /**
     * Login des angemeldeten Mitarbeiters
     *
     * @return string
     */
    public static function login(): string {
        if (self::testUser() !== null) return self::testUser()['login'];
        return (string)DbhAuth::begin()->getLogin();
    }

    /**
     * Ist der angemeldete Mitarbeiter Systemadministrator?
     *
     * @return bool
     */
    public static function isAdmin(): bool {
        if (self::testUser() !== null) return (bool)self::testUser()['admin'];
        $auth = DbhAuth::begin();
        return isSystemAdmin($auth->getUserId(), $auth->getLogin());
    }

    /**
     * Bricht ab, wenn der angemeldete Mitarbeiter kein Systemadministrator ist
     */
    public static function requireAdmin(): void {
        if (!self::isAdmin()) {
            throw new ApiError('NO_PERMISSION', 'Firmenweite Einstellungen des Handelssystems ändern nur Systemadministratoren');
        }
    }

    /**
     * SQL-Ausdruck: Nachrichtenlage (gültige Einschätzung, laufender Wert des Stimmungsdienstes, eigene Dämpfung, neueste Schlagzeilen)
     *
     * @param object $db ApiDatabase
     * @return string JSON-Ausdruck für json_build_object
     */
    public static function newsSql($db): string {
        // Die Tabelle des Stimmungsdienstes fehlt, solange das Schema-Update aussteht
        $sentiment = existingTables($db, ['news_sentiment_trading'])
            ? "(SELECT json_build_object('ts', l.ts, 'risk', l.risk, 'headlines', l.headlines, 'model', l.model,
                           'fresh', l.ts > now() - interval '" . TradingNews::SENTIMENT_VALID_MINUTES . " minutes')
                FROM news_sentiment_trading l ORDER BY l.id DESC LIMIT 1)"
            : "NULL::json";
        return "(SELECT json_build_object(
                    'sentiment', " . $sentiment . ",
                    'enabled', (SELECT value IN ('1', 'true', 't') FROM settings_trading WHERE key = 'news_enabled'),
                    'max_reduction_pct', (SELECT value::numeric FROM my_settings_trading WHERE key = 'news_max_reduction_pct'),
                    'assessment', (SELECT json_build_object('ts', a.ts, 'valid_until', a.valid_until, 'valid', a.valid_until > now(),
                                          'provider', a.provider, 'model', a.model, 'headlines', a.headlines,
                                          'market_risk', a.market_risk, 'summary', a.summary, 'details', a.details)
                                   FROM news_assessments_trading a ORDER BY a.id DESC LIMIT 1),
                    'headlines', (SELECT COALESCE(json_agg(json_build_object('title', h.title, 'url', h.url, 'source', h.source, 'published_at', h.published_at)
                                                           ORDER BY h.published_at DESC), '[]'::json)
                                  FROM (SELECT n.title, n.url, s.name AS source, n.published_at
                                        FROM news_trading n JOIN news_sources_trading s ON s.id = n.source_id
                                        ORDER BY n.published_at DESC LIMIT 12) h)))";
    }

    /**
     * Führt eine Abfrage aus, die genau eine JSON-Spalte "result" liefert
     *
     * @param object $db     ApiDatabase
     * @param string $sql    Abfrage
     * @param array  $params Platzhalter
     * @return mixed Dekodiertes JSON
     */
    public static function json($db, string $sql, array $params = []) {
        $row = $db->getOne($sql, $params);
        return json_decode($row['result'] ?? 'null', true);
    }
}

/**
 * Dashboard: Kennzahlen, Kapitalkurve, Hochrechnung, Strategien, Verteilung, Meldungen
 *
 * Der erste Aufruf richtet das Handelssystem des Mitarbeiters ein (virtuell).
 *
 * @param int $data['days'] Länge der Kapitalkurve in Tagen (optional, Standard 180)
 * @testdata {"days": 180}
 */
function getTradingDashboard($data) {
    $db = TradingApi::db();
    TradingApi::ensureUser($db);
    $days = max(7, min(3650, (int)($data['days'] ?? 180)));
    $result = TradingApi::json($db,
        "WITH s AS (" . TradingReport::summarySql() . "),
         pf AS (
            SELECT a.id, a.start_capital, a.itime FROM my_accounts_trading a
            WHERE a.closed_at IS NULL AND a.active AND a.kind = COALESCE((SELECT summary->>'account_kind' FROM s), 'portfolio_paper')
            ORDER BY a.id LIMIT 1
         ),
         bench AS (SELECT id FROM instruments_trading WHERE is_benchmark ORDER BY id LIMIT 1)
         SELECT json_build_object(
            'summary', (SELECT summary FROM s),
            'is_admin', :is_admin::boolean,
            'equity_curve', (
                SELECT COALESCE(json_agg(json_build_object('day', e.day, 'equity', e.equity,
                           'benchmark', (SELECT b.close FROM bars_trading b WHERE b.instrument_id = (SELECT id FROM bench) AND b.ts::date <= e.day ORDER BY b.ts DESC LIMIT 1)) ORDER BY e.day), '[]'::json)
                FROM my_equity_trading e JOIN pf ON pf.id = e.account_id
                WHERE e.day >= CURRENT_DATE - :days::int),
            'strategies', (
                SELECT COALESCE(json_agg(json_build_object(
                           'id', st.id, 'code', st.code, 'name', st.name, 'family', st.family, 'status', st.status,
                           'paper_since', st.paper_since, 'start_capital', a.start_capital,
                           'equity', (SELECT e.equity FROM my_equity_trading e WHERE e.account_id = a.id ORDER BY e.day DESC LIMIT 1),
                           'weight', (SELECT al.weight FROM my_allocations_trading al WHERE al.strategy_id = st.id
                                        AND al.day = (SELECT max(day) FROM my_allocations_trading)),
                           'curve', (SELECT COALESCE(json_agg(json_build_object('day', e.day, 'equity', e.equity) ORDER BY e.day), '[]'::json)
                                     FROM my_equity_trading e WHERE e.account_id = a.id AND e.day >= CURRENT_DATE - :days2::int)
                       ) ORDER BY st.code), '[]'::json)
                FROM my_strategies_trading st
                JOIN my_accounts_trading a ON a.strategy_id = st.id AND a.kind = 'strategy_paper' AND a.closed_at IS NULL
                WHERE st.status IN ('trial', 'paper', 'live_eligible', 'live')),
            'positions', (
                SELECT COALESCE(json_agg(json_build_object('symbol', i.symbol, 'name', i.name, 'qty', p.qty, 'avg_price', p.avg_price,
                           'last_close', (SELECT b.close FROM bars_trading b WHERE b.instrument_id = i.id ORDER BY b.ts DESC LIMIT 1)) ORDER BY i.symbol), '[]'::json)
                FROM my_positions_trading p JOIN pf ON pf.id = p.account_id JOIN instruments_trading i ON i.id = p.instrument_id
                WHERE p.qty <> 0),
            'alerts', (
                SELECT COALESCE(json_agg(json_build_object('id', au.id, 'ts', au.ts, 'event', au.event, 'severity', au.severity, 'details', au.details) ORDER BY au.ts DESC), '[]'::json)
                FROM (SELECT * FROM my_audit_trading WHERE severity IN ('warning', 'critical') AND ts >= now() - interval '7 days'
                      ORDER BY ts DESC LIMIT 15) au),
            'report', (SELECT json_build_object('day', r.day, 'data', r.data) FROM my_reports_trading r ORDER BY r.day DESC LIMIT 1),
            'research', (SELECT json_build_object(
                            'experiments', (SELECT count(*) FROM my_experiments_trading),
                            'tested', (SELECT count(*) FROM my_strategy_versions_trading),
                            'last', (SELECT json_build_object('id', x.id, 'started_at', x.started_at, 'summary', x.summary)
                                     FROM my_experiments_trading x ORDER BY x.id DESC LIMIT 1))),
            'has_live_connection', EXISTS (SELECT 1 FROM my_broker_connections_trading WHERE environment = 'live' AND active),
            'growth', (SELECT json_build_object('start_day', pf.itime::date, 'start_capital', pf.start_capital, 'day', e.day, 'equity', e.equity)
                       FROM pf JOIN LATERAL (SELECT day, equity FROM my_equity_trading WHERE account_id = pf.id ORDER BY day DESC LIMIT 1) e ON true),
            'news', " . TradingApi::newsSql($db) . "
         ) AS result",
        [':is_admin' => TradingApi::isAdmin(), ':days' => $days, ':days2' => $days]
    );
    // Hochrechnung über ein Jahr aus dem Zuwachs seit Kontobeginn (immer der ganze Verlauf, unabhängig von days)
    $growth = $result['growth'] ?? null;
    unset($result['growth']);
    $result['projection'] = $growth
        ? TradingReport::projection($growth['start_day'], $growth['start_capital'], $growth['day'], $growth['equity'])
        : null;
    resultInfo(true, '', ['results' => $result]);
}

/**
 * Kennzahlen für die Kachel auf der Startseite (klein und schnell)
 *
 * @testdata {}
 */
function getTradingSummary($data) {
    $db = TradingApi::db();
    $result = TradingApi::json($db, "WITH s AS (" . TradingReport::summarySql() . ") SELECT (SELECT summary FROM s) AS result");
    resultInfo(true, '', ['results' => $result]);
}

/**
 * Auskunft über die KI des Handelssystems: Verfahren, Sprachmodell, letzte Läufe, Nachrichtenquellen
 *
 * @testdata {}
 */
function getTradingAiInfo($data) {
    $db = TradingApi::db();
    $ai = TradingAi::config($db);
    $result = TradingApi::json($db,
        "SELECT json_build_object(
            'llm_provider', :provider::text,
            'llm_model', :model::text,
            'engine_enabled', (SELECT value IN ('1', 'true', 't') FROM my_settings_trading WHERE key = 'engine_enabled'),
            'engine_heartbeat', (SELECT value FROM state_trading WHERE key = 'engine_heartbeat'),
            'research_enabled', (SELECT value IN ('1', 'true', 't') FROM my_settings_trading WHERE key = 'research_enabled'),
            'research_llm_enabled', (SELECT value IN ('1', 'true', 't') FROM my_settings_trading WHERE key = 'research_llm_enabled'),
            'research_interval_hours', (SELECT value::numeric FROM my_settings_trading WHERE key = 'research_interval_hours'),
            'experiments', (SELECT count(*) FROM my_experiments_trading),
            'variants_tested', (SELECT count(*) FROM my_strategy_versions_trading),
            'strategies_running', (SELECT count(*) FROM my_strategies_trading WHERE status IN ('trial', 'paper', 'live_eligible', 'live')),
            'last_experiment', (SELECT json_build_object('started_at', x.started_at, 'summary', x.summary)
                                FROM my_experiments_trading x ORDER BY x.id DESC LIMIT 1),
            'short_limit_pct', (SELECT value FROM my_risk_limits_trading WHERE key = 'max_short_exposure_pct'),
            'market_data_source', (SELECT value FROM settings_trading WHERE key = 'market_data_source'),
            'last_bar', (SELECT max(ts) FROM bars_trading),
            'news_interval_hours', (SELECT value::numeric FROM settings_trading WHERE key = 'news_interval_hours'),
            'news_last_ts', (SELECT to_timestamp(value::bigint) FROM state_trading WHERE key = 'news_last_ts' AND value ~ '^[0-9]+$'),
            'news_last_error', (SELECT NULLIF(value, '') FROM state_trading WHERE key = 'news_last_error'),
            'news_sentiment_on', (SELECT value ~* '^https?://' FROM settings_trading WHERE key = 'news_sentiment_url'),
            'news_sentiment_error', (SELECT NULLIF(value, '') FROM state_trading WHERE key = 'news_sentiment_error'),
            'news_jump_points', (SELECT value::numeric FROM settings_trading WHERE key = 'news_jump_points'),
            'news_sources', (SELECT COALESCE(json_agg(json_build_object('name', s.name, 'topic', s.topic, 'last_fetch', s.last_fetch, 'last_error', s.last_error) ORDER BY s.id), '[]'::json)
                             FROM news_sources_trading s WHERE s.active),
            'news', " . TradingApi::newsSql($db) . "
         ) AS result",
        [':provider' => $ai['provider'], ':model' => $ai['model']]
    );
    resultInfo(true, '', ['results' => $result]);
}

/**
 * Strategien mit Backtest-Kennzahlen je Datenabschnitt
 *
 * Strategien sind für alle Mitarbeiter der Firma sichtbar (owner = all): Regeln, Parameter und
 * Backtests. Konten, Orders und Ergebnisse des Vorwärtstests bleiben beim Besitzer. Eine fremde
 * Strategie benutzt man über adoptTradingStrategy (eigene Kopie mit derselben Kennung); own_copy nennt die vorhandene Kopie.
 * Mit owner = all steht jede Kennung nur einmal in der Liste: die eigene Fassung, sonst die Vorlage.
 *
 * @param string $data['owner']  mine (eigene, Standard) oder all (alle Mitarbeiter)
 * @param string $data['status'] running (laufende und wartende), all oder ein Zustand — optional;
 *                               ohne Angabe gilt scope (running | all, Standard running)
 * @param string $data['family'] Strategiefamilie (optional)
 * @param string $data['q']      Suchtext: Kennung, Name, Hypothese, Besitzer (optional)
 * @param int    $data['limit']  Höchstzahl (optional, Standard 200)
 * @testdata {"owner": "all", "status": "all", "q": "S-0074", "limit": 50}
 */
function getTradingStrategies($data) {
    $db = TradingApi::db();
    $me = TradingScope::requireId($db);
    $status = (string)($data['status'] ?? (($data['scope'] ?? 'running') === 'all' ? 'all' : 'running'));
    $family = trim((string)($data['family'] ?? ''));
    $q = trim((string)($data['q'] ?? ''));
    $like = '%' . addcslashes($q, '\\%_') . '%';
    $result = TradingApi::json($db,
        "SELECT COALESCE(json_agg(row_to_json(t) ORDER BY t.sort_status, t.id DESC), '[]'::json) AS result
         FROM (
            SELECT s.id, s.code, s.name, s.family, s.status, s.origin, s.parent_id, s.hypothesis, s.status_reason, s.paper_since, s.itime,
                   v.version, v.params,
                   (s.employee_id = :me) AS is_own, e.login AS owner_login,
                   array_position(ARRAY['live', 'live_eligible', 'paper', 'trial', 'queued', 'retired', 'rejected', 'candidate'], s.status) AS sort_status,
                   (SELECT json_object_agg(b.segment, json_build_object('sharpe', b.sharpe, 'total_return', b.total_return,
                               'max_drawdown', b.max_drawdown, 'trades', b.trades, 'benchmark_return', b.benchmark_return,
                               'p_value', b.p_value, 'deflated_sharpe', b.deflated_sharpe, 'stability', b.stability, 'exposure', b.exposure))
                    FROM backtests_trading b WHERE b.strategy_version_id = v.id) AS backtests,
                   (SELECT json_build_object('start_capital', a.start_capital,
                               'equity', (SELECT e.equity FROM my_equity_trading e WHERE e.account_id = a.id ORDER BY e.day DESC LIMIT 1),
                               'peak_equity', a.peak_equity,
                               'trades', (SELECT count(*) FROM my_orders_trading o WHERE o.account_id = a.id AND o.status = 'filled'))
                    FROM my_accounts_trading a WHERE a.strategy_id = s.id AND a.kind = 'strategy_paper' ORDER BY a.id DESC LIMIT 1) AS paper,
                   CASE WHEN s.employee_id <> :me2 THEN
                       (SELECT json_build_object('id', o.id, 'code', o.code, 'status', o.status)
                        FROM my_strategies_trading o JOIN my_strategy_versions_trading ov ON ov.id = o.current_version_id
                        WHERE o.code = s.code OR (ov.params_hash = v.params_hash AND o.family = s.family)
                        ORDER BY (o.code = s.code) DESC, o.id LIMIT 1) END AS own_copy
            FROM strategies_trading s
            LEFT JOIN strategy_versions_trading v ON v.id = s.current_version_id
            LEFT JOIN employee e ON e.id = s.employee_id
            WHERE s.employee_id IS NOT NULL AND (:owner = 'all' OR s.employee_id = :me3)
              -- Firmenweit steht jede Kennung einmal da: die eigene Fassung, sonst die Vorlage (keine fremden Kopien)
              AND (s.employee_id = :me4 OR (s.origin <> 'adopted' AND NOT EXISTS (SELECT 1 FROM my_strategies_trading o WHERE o.code = s.code)))
              AND (:st1 = 'all' OR (:st2 = 'running' AND s.status IN ('trial', 'paper', 'live_eligible', 'live', 'queued', 'retired')) OR s.status = :st3)
              AND (:fam1 = '' OR s.family = :fam2)
              AND (:q1 = '' OR s.code ILIKE :q2 OR s.name ILIKE :q3 OR s.hypothesis ILIKE :q4 OR e.login ILIKE :q5)
            ORDER BY array_position(ARRAY['live', 'live_eligible', 'paper', 'trial', 'queued', 'retired', 'rejected', 'candidate'], s.status), s.id DESC
            LIMIT :limit
         ) t",
        [':me' => $me, ':me2' => $me, ':me3' => $me, ':me4' => $me, ':owner' => ($data['owner'] ?? 'mine') === 'all' ? 'all' : 'mine',
         ':st1' => $status, ':st2' => $status, ':st3' => $status, ':fam1' => $family, ':fam2' => $family,
         ':q1' => $q, ':q2' => $like, ':q3' => $like, ':q4' => $like, ':q5' => $like,
         ':limit' => max(1, min(1000, (int)($data['limit'] ?? 200)))]
    );
    resultInfo(true, '', ['results' => $result]);
}

/**
 * Einzelne Strategie: Versionen, Backtests samt Kapitalkurve, Vorwärtstest, Orders
 *
 * Auch Strategien anderer Mitarbeiter sind abrufbar (Regeln, Versionen, Backtests); Vorwärtstest,
 * Orders und Abkömmlinge gibt es nur für eigene.
 *
 * @param int $data['id'] ID der Strategie
 * @testdata {"id": 1}
 */
function getTradingStrategy($data) {
    $db = TradingApi::db();
    $me = TradingScope::requireId($db);
    $id = (int)($data['id'] ?? 0);
    $result = TradingApi::json($db,
        "WITH s AS (
            SELECT s.*, (s.employee_id = :me) AS is_own, e.login AS owner_login
            FROM strategies_trading s LEFT JOIN employee e ON e.id = s.employee_id
            WHERE s.id = :id AND s.employee_id IS NOT NULL
         )
         SELECT json_build_object(
            'strategy', (SELECT row_to_json(s) FROM s),
            'own_copy', (
                SELECT json_build_object('id', o.id, 'code', o.code, 'status', o.status)
                FROM s JOIN strategy_versions_trading v ON v.id = s.current_version_id
                JOIN my_strategies_trading o ON true
                JOIN my_strategy_versions_trading ov ON ov.id = o.current_version_id
                WHERE NOT s.is_own AND (o.code = s.code OR (ov.params_hash = v.params_hash AND o.family = s.family))
                ORDER BY (o.code = s.code) DESC, o.id LIMIT 1),
            'versions', (
                SELECT COALESCE(json_agg(json_build_object('id', v.id, 'version', v.version, 'params', v.params, 'created_by', v.created_by,
                           'change_note', v.change_note, 'itime', v.itime,
                           'backtests', (SELECT COALESCE(json_agg(json_build_object(
                                   'segment', b.segment, 'from_ts', b.from_ts, 'to_ts', b.to_ts, 'bars', b.bars, 'total_return', b.total_return,
                                   'cagr', b.cagr, 'volatility', b.volatility, 'sharpe', b.sharpe, 'sortino', b.sortino,
                                   'max_drawdown', b.max_drawdown, 'trades', b.trades, 'win_rate', b.win_rate, 'profit_factor', b.profit_factor,
                                   'fees_paid', b.fees_paid, 'turnover', b.turnover, 'exposure', b.exposure, 'benchmark_return', b.benchmark_return,
                                   'p_value', b.p_value, 'deflated_sharpe', b.deflated_sharpe, 'stability', b.stability, 'passed', b.passed,
                                   'gate_details', b.gate_details, 'equity_curve', b.equity_curve) ORDER BY b.id), '[]'::json)
                               FROM backtests_trading b WHERE b.strategy_version_id = v.id)
                       ) ORDER BY v.version DESC), '[]'::json)
                FROM strategy_versions_trading v JOIN s ON s.id = v.strategy_id),
            'paper_curve', (
                SELECT COALESCE(json_agg(json_build_object('day', e.day, 'equity', e.equity) ORDER BY e.day), '[]'::json)
                FROM my_equity_trading e JOIN my_accounts_trading a ON a.id = e.account_id
                WHERE a.strategy_id = :id3 AND a.kind = 'strategy_paper'),
            'orders', (
                SELECT COALESCE(json_agg(row_to_json(o) ORDER BY o.id DESC), '[]'::json)
                FROM (SELECT o.id, o.itime, i.symbol, o.side, o.order_type, o.qty, o.status, o.filled_qty, o.avg_fill_price, o.fees, o.reason, o.error
                      FROM my_orders_trading o JOIN my_accounts_trading a ON a.id = o.account_id JOIN instruments_trading i ON i.id = o.instrument_id
                      WHERE a.strategy_id = :id4 ORDER BY o.id DESC LIMIT 100) o),
            'children', (
                SELECT COALESCE(json_agg(json_build_object('id', c.id, 'code', c.code, 'status', c.status, 'origin', c.origin) ORDER BY c.id DESC), '[]'::json)
                FROM (SELECT * FROM my_strategies_trading WHERE parent_id = :id5 ORDER BY id DESC LIMIT 30) c)
         ) AS result",
        [':me' => $me, ':id' => $id, ':id3' => $id, ':id4' => $id, ':id5' => $id]
    );
    resultInfo(true, '', ['results' => $result]);
}

/**
 * Übernimmt die Strategie eines anderen Mitarbeiters in das eigene Handelssystem
 *
 * Legt eine eigene Kopie an (Regeln, Parameter, Instrumente, Backtests der aktuellen Version) und
 * lässt sie auf Wunsch sofort auf Probe laufen. Die Kopie gilt als ungeprüft: sie handelt nur mit
 * virtuellem Geld und führt nie zu Echtgeld. Wer dieselbe Strategie schon hat, bekommt die vorhandene.
 *
 * @param int  $data['id']    ID der Strategie (eines beliebigen Mitarbeiters der Firma)
 * @param bool $data['trial'] sofort auf Probe laufen lassen (optional)
 * @testdata {"id": 74, "trial": true}
 */
function adoptTradingStrategy($data) {
    $db = TradingApi::db();
    TradingApi::ensureUser($db);
    $login = TradingApi::login();
    $result = TradingResearch::adopt($db, (int)($data['id'] ?? 0));
    if ($result['adopted']) {
        TradingAudit::log($db, 'user:' . $login, 'strategy_adopted', ['strategy' => $result['code'], 'source' => $result['source'], 'owner' => $result['owner']]);
    }
    if (filter_var($data['trial'] ?? false, FILTER_VALIDATE_BOOLEAN) && in_array($result['status'], ['rejected', 'retired'], true)) {
        $trial = TradingResearch::startTrial($db, $result['id']);
        TradingAudit::log($db, 'user:' . $login, 'strategy_trial_started', ['strategy' => $trial['code']], 'warning');
        $result['status'] = $trial['status'];
    }
    resultInfo(true, '', ['results' => $result]);
}

/**
 * Forschungsprotokoll: Experimente der KI
 *
 * @param int $data['limit'] Höchstzahl (optional, Standard 50)
 * @testdata {"limit": 20}
 */
function getTradingExperiments($data) {
    $db = TradingApi::db();
    $result = TradingApi::json($db,
        "SELECT json_build_object(
            'experiments', (SELECT COALESCE(json_agg(row_to_json(x) ORDER BY x.id DESC), '[]'::json)
                            FROM (SELECT * FROM my_experiments_trading ORDER BY id DESC LIMIT :limit) x),
            'families', (
                SELECT COALESCE(json_agg(row_to_json(f) ORDER BY f.family), '[]'::json)
                FROM (SELECT s.family, count(*) AS tested,
                             count(*) FILTER (WHERE s.status IN ('paper', 'live_eligible', 'live', 'queued', 'retired')) AS passed,
                             round(avg(b.sharpe)::numeric, 2) AS avg_validation_sharpe,
                             round(max(b.sharpe)::numeric, 2) AS best_validation_sharpe
                      FROM my_strategies_trading s
                      LEFT JOIN my_backtests_trading b ON b.strategy_version_id = s.current_version_id AND b.segment = 'validation'
                      GROUP BY s.family) f),
            'totals', json_build_object(
                'versions_tested', (SELECT count(*) FROM my_strategy_versions_trading),
                'test_set_evaluations', (SELECT count(*) FROM my_backtests_trading WHERE segment = 'test'),
                'passed', (SELECT count(*) FROM my_backtests_trading WHERE segment = 'test' AND passed))
         ) AS result",
        [':limit' => max(1, min(500, (int)($data['limit'] ?? 50)))]
    );
    resultInfo(true, '', ['results' => $result]);
}

/**
 * Orders aller Konten mit Ergebnis der Risikoprüfung
 *
 * @param int    $data['limit']  Höchstzahl (optional, Standard 100)
 * @param string $data['status'] nur dieser Status (optional)
 * @testdata {"limit": 50}
 */
function getTradingOrders($data) {
    $db = TradingApi::db();
    $result = TradingApi::json($db,
        "SELECT COALESCE(json_agg(row_to_json(o) ORDER BY o.id DESC), '[]'::json) AS result
         FROM (SELECT o.id, o.itime, o.submitted_at, a.name AS account, a.kind AS account_kind, i.symbol, o.side, o.order_type, o.qty,
                      o.limit_price, o.stop_price, o.reference_price, o.status, o.filled_qty, o.avg_fill_price, o.fees, o.reason, o.error,
                      o.risk_check, o.client_order_id, o.broker_order_id
               FROM my_orders_trading o
               JOIN my_accounts_trading a ON a.id = o.account_id
               JOIN instruments_trading i ON i.id = o.instrument_id
               WHERE (:status = '' OR o.status = :status2)
               ORDER BY o.id DESC LIMIT :limit) o",
        [':status' => (string)($data['status'] ?? ''), ':status2' => (string)($data['status'] ?? ''), ':limit' => max(1, min(1000, (int)($data['limit'] ?? 100)))]
    );
    resultInfo(true, '', ['results' => $result]);
}

/**
 * Sicherheit und Einstellungen: Grenzen, Sperren, Freigabeprotokoll, Broker, Konten, Instrumente
 *
 * @testdata {}
 */
function getTradingControl($data) {
    $db = TradingApi::db();
    TradingApi::ensureUser($db);
    $result = TradingApi::json($db,
        "SELECT json_build_object(
            'is_admin', :is_admin::boolean,
            'limits', (SELECT COALESCE(json_agg(json_build_object('key', key, 'value', value, 'unit', unit, 'mtime', mtime, 'modified_by', modified_by, 'default_value', default_value) ORDER BY sortkey), '[]'::json) FROM my_risk_limits_trading),
            'settings', (SELECT COALESCE(json_agg(json_build_object('key', key, 'value', value, 'value_type', value_type, 'section', section, 'default_value', default_value, 'company_wide', company_wide) ORDER BY section, sortkey), '[]'::json) FROM my_settings_trading),
            'locks', (SELECT COALESCE(json_agg(row_to_json(l) ORDER BY l.id DESC), '[]'::json) FROM (SELECT * FROM my_locks_trading ORDER BY id DESC LIMIT 50) l),
            'authorizations', (SELECT COALESCE(json_agg(json_build_object('action', action, 'login', login, 'itime', itime) ORDER BY id DESC), '[]'::json)
                               FROM (SELECT * FROM my_live_authorizations_trading ORDER BY id DESC LIMIT 20) la),
            'live_authorized', COALESCE((SELECT action = 'enable' FROM my_live_authorizations_trading ORDER BY id DESC LIMIT 1), false),
            'connections', (SELECT COALESCE(json_agg(json_build_object('id', c.id, 'name', c.name, 'adapter', c.adapter, 'environment', c.environment,
                                   'capital_limit', c.capital_limit, 'active', c.active, 'margin_enabled', c.margin_enabled,
                                   'margin_status', (SELECT st.value::json FROM state_trading st JOIN my_accounts_trading ma ON ma.broker_connection_id = c.id AND ma.closed_at IS NULL
                                                     WHERE st.key = 'u' || c.employee_id || ':margin_status_' || ma.id LIMIT 1),
                                   'has_key', c.api_key_enc IS NOT NULL AND c.api_key_enc <> '',
                                   'status', (SELECT value FROM state_trading WHERE key = 'u' || c.employee_id || ':broker_status_' || c.id)) ORDER BY c.id), '[]'::json)
                            FROM my_broker_connections_trading c),
            'accounts', (SELECT COALESCE(json_agg(json_build_object('id', a.id, 'kind', a.kind, 'name', a.name, 'currency', a.currency,
                                   'start_capital', a.start_capital, 'cash', a.cash, 'peak_equity', a.peak_equity, 'last_signal_ts', a.last_signal_ts,
                                   'equity', (SELECT e.equity FROM my_equity_trading e WHERE e.account_id = a.id ORDER BY e.day DESC LIMIT 1)) ORDER BY a.id), '[]'::json)
                         FROM my_accounts_trading a WHERE a.closed_at IS NULL),
            'instruments', (SELECT COALESCE(json_agg(json_build_object('id', i.id, 'symbol', i.symbol, 'name', i.name, 'asset_class', i.asset_class,
                                   'active', i.active, 'is_benchmark', i.is_benchmark,
                                   'bars', (SELECT count(*) FROM bars_trading b WHERE b.instrument_id = i.id),
                                   'first_bar', (SELECT min(ts) FROM bars_trading b WHERE b.instrument_id = i.id),
                                   'last_bar', (SELECT max(ts) FROM bars_trading b WHERE b.instrument_id = i.id),
                                   'venues', (SELECT COALESCE(json_agg(s.venue ORDER BY s.venue), '[]'::json) FROM instrument_symbols_trading s WHERE s.instrument_id = i.id)) ORDER BY i.id), '[]'::json)
                            FROM instruments_trading i),
            'news_sources', (SELECT COALESCE(json_agg(json_build_object('id', n.id, 'name', n.name, 'url', n.url, 'topic', n.topic, 'language', n.language,
                                   'active', n.active, 'last_fetch', n.last_fetch, 'last_error', n.last_error,
                                   'headlines', (SELECT count(*) FROM news_trading h WHERE h.source_id = n.id)) ORDER BY n.id), '[]'::json)
                             FROM news_sources_trading n),
            'news_topics', :topics::json,
            'adapters', :adapters::json
         ) AS result",
        [':is_admin' => TradingApi::isAdmin(), ':topics' => json_encode(TradingNews::TOPICS), ':adapters' => json_encode(array_values(array_diff(array_keys(TradingBrokers::ADAPTERS), ['paper'])))]
    );
    resultInfo(true, '', ['results' => $result]);
}

/**
 * Audit-Protokoll
 *
 * @param int    $data['limit']    Höchstzahl (optional, Standard 200)
 * @param string $data['severity'] info, warning, critical (optional)
 * @testdata {"limit": 50, "severity": "warning"}
 */
function getTradingAudit($data) {
    $db = TradingApi::db();
    $result = TradingApi::json($db,
        "SELECT COALESCE(json_agg(row_to_json(a) ORDER BY a.id DESC), '[]'::json) AS result
         FROM (SELECT * FROM my_audit_trading WHERE (:sev = '' OR severity = :sev2) ORDER BY id DESC LIMIT :limit) a",
        [':sev' => (string)($data['severity'] ?? ''), ':sev2' => (string)($data['severity'] ?? ''), ':limit' => max(1, min(2000, (int)($data['limit'] ?? 200)))]
    );
    resultInfo(true, '', ['results' => $result]);
}

/**
 * Tägliche Zusammenfassungen
 *
 * @param int $data['limit'] Höchstzahl (optional, Standard 30)
 * @testdata {"limit": 14}
 */
function getTradingReports($data) {
    $db = TradingApi::db();
    $result = TradingApi::json($db,
        "SELECT COALESCE(json_agg(json_build_object('day', r.day, 'data', r.data) ORDER BY r.day DESC), '[]'::json) AS result
         FROM (SELECT * FROM my_reports_trading ORDER BY day DESC LIMIT :limit) r",
        [':limit' => max(1, min(365, (int)($data['limit'] ?? 30)))]
    );
    resultInfo(true, '', ['results' => $result]);
}

/**
 * Not-Aus: setzt eine Handelssperre und storniert alle offenen Orders
 *
 * Betrifft nur das eigene Handelssystem. Bestände bleiben unangetastet. Die
 * Sperre hebt nur der Mitarbeiter selbst wieder auf (clearTradingLock), nie die Engine.
 *
 * @testdata {}
 */
function triggerTradingKillSwitch($data) {
    $db = TradingApi::db();
    $canceled = TradingEngine::killSwitch($db, 'user:' . TradingApi::login());
    resultInfo(true, '', ['results' => ['canceled_orders' => $canceled]]);
}

/**
 * Hebt eine eigene Handelssperre auf
 *
 * @param int $data['id'] ID der Sperre
 * @testdata {"id": 1}
 */
function clearTradingLock($data) {
    $db = TradingApi::db();
    $login = TradingApi::login();
    TradingGuard::asUser($db, function ($db) use ($data, $login) {
        $db->execute("UPDATE my_locks_trading SET cleared_at = now(), cleared_by = :login WHERE id = :id AND cleared_at IS NULL",
            [':login' => $login, ':id' => (int)($data['id'] ?? 0)]);
    });
    // Eine Fehlerserie gilt mit dem Aufheben als gesichtet
    TradingState::set($db, 'consecutive_errors', '0');
    TradingAudit::log($db, 'user:' . $login, 'lock_cleared', ['lock_id' => (int)($data['id'] ?? 0)], 'warning');
    resultInfo(true);
}

/**
 * Aktiviert den Echtgeldhandel des eigenen Handelssystems dauerhaft
 *
 * Die Freigabe gilt nur für den angemeldeten Mitarbeiter und bleibt über Neustarts und Sitzungen hinweg bestehen, bis sie
 * widerrufen wird. Voraussetzungen: ausdrückliche Bestätigung durch Eintippen
 * des Bestätigungsworts, eine aktive Live-Verbindung zu einem Broker und keine
 * aktive Handelssperre.
 *
 * @param string $data['confirmation'] Bestätigungswort, genau "ECHTGELD"
 * @testdata {"confirmation": "ECHTGELD"}
 */
function enableLiveTrading($data) {
    $db = TradingApi::db();
    if (($data['confirmation'] ?? '') !== 'ECHTGELD') {
        throw new ApiError('CONFIRMATION_REQUIRED', 'Die Sicherheitsbestätigung fehlt oder ist falsch');
    }
    if (!$db->getOne("SELECT 1 AS x FROM my_broker_connections_trading WHERE environment = 'live' AND active LIMIT 1", [])) {
        throw new ApiError('NO_LIVE_CONNECTION', 'Es ist keine aktive Live-Verbindung zu einem Broker eingerichtet');
    }
    if (TradingRisk::activeLocks($db)) {
        throw new ApiError('TRADING_LOCKED', 'Es besteht eine Handelssperre — erst prüfen und aufheben');
    }
    $login = TradingApi::login();
    TradingGuard::asUser($db, function ($db) use ($login) {
        $db->execute("INSERT INTO my_live_authorizations_trading (action, login, confirmation) VALUES ('enable', :login, 'ECHTGELD')", [':login' => $login]);
    });
    TradingAudit::log($db, 'user:' . $login, 'live_trading_enabled', [], 'critical');
    resultInfo(true);
}

/**
 * Deaktiviert den Echtgeldhandel
 *
 * Stoppt die Übermittlung neuer Echtgeldorders. Bestände werden nicht
 * geschlossen; Schutzstopps beim Broker bleiben bestehen, alle übrigen offenen
 * Echtgeldorders werden storniert. Betrifft nur das eigene Handelssystem.
 *
 * @testdata {}
 */
function disableLiveTrading($data) {
    $db = TradingApi::db();
    $login = TradingApi::login();
    TradingGuard::asUser($db, function ($db) use ($login) {
        $db->execute("INSERT INTO my_live_authorizations_trading (action, login) VALUES ('disable', :login)", [':login' => $login]);
    });
    TradingAudit::log($db, 'user:' . $login, 'live_trading_disabled', [], 'critical');

    // Offene Echtgeldorders stornieren — ausser Schutzstopps, die sichern bestehende Positionen
    $canceled = 0;
    foreach (TradingPortfolio::accounts($db) as $account) {
        if ($account['kind'] !== 'live') continue;
        try {
            $broker = TradingBrokers::forAccount($db, $account, []);
            foreach ($db->getAll(
                "SELECT * FROM my_orders_trading WHERE account_id = :aid AND status IN ('submitting', 'submitted', 'partially_filled')
                   AND COALESCE(reason, '') <> 'protective_stop'", [':aid' => $account['id']]
            ) ?: [] as $order) {
                if (!empty($order['broker_order_id'])) {
                    $broker->cancelOrder($order);
                    TradingOrders::applyState($db, $order, $broker->getOrder($order));
                }
                $db->execute("UPDATE my_orders_trading SET status = 'canceled', error = 'Echtgeldhandel deaktiviert', mtime = now()
                              WHERE id = :id AND status IN ('submitting', 'submitted', 'partially_filled')", [':id' => $order['id']]);
                $canceled++;
            }
        } catch (Throwable $e) {
            TradingAudit::log($db, 'user:' . $login, 'cancel_error', ['message' => $e->getMessage()], 'critical', (int)$account['id']);
        }
    }
    resultInfo(true, '', ['results' => ['canceled_orders' => $canceled]]);
}

/**
 * Speichert die eigenen Risikogrenzen
 *
 * Gilt nur für das Handelssystem des angemeldeten Mitarbeiters; die Vorgaben
 * der Firma und die Grenzen anderer Mitarbeiter bleiben unberührt.
 *
 * @param array $data['limits'] Schlüssel => Wert, nur vorhandene Schlüssel
 * @testdata {"limits": {"max_order_value": 500, "max_daily_loss_pct": 3}}
 */
function saveTradingRiskLimits($data) {
    $db = TradingApi::db();
    TradingApi::ensureUser($db);
    $login = TradingApi::login();
    $uid = TradingScope::requireId($db);
    $limits = is_array($data['limits'] ?? null) ? $data['limits'] : [];
    foreach ($limits as $key => $value) {
        if (!is_numeric($value) || $value < 0) {
            throw new ApiError('VALIDATION_ERROR', 'Ungültiger Wert für ' . $key);
        }
    }
    TradingGuard::asUser($db, function ($db) use ($limits, $login, $uid) {
        foreach ($limits as $key => $value) {
            $db->execute(
                "INSERT INTO user_limits_trading (employee_id, key, value, modified_by)
                 SELECT :uid, d.key, :v::numeric, :login FROM risk_limits_trading d WHERE d.key = :k
                 ON CONFLICT (employee_id, key) DO UPDATE SET value = EXCLUDED.value, mtime = now(), modified_by = EXCLUDED.modified_by
                 WHERE user_limits_trading.value <> EXCLUDED.value",
                [':uid' => $uid, ':v' => (string)(float)$value, ':login' => $login, ':k' => (string)$key]);
        }
    });
    TradingAudit::log($db, 'user:' . $login, 'risk_limits_changed', ['limits' => $limits], 'warning');
    resultInfo(true);
}

/**
 * Vergleich in der Grafik „Portfolioentwicklung“: Strategien der Firma und Festgeld
 *
 * Zur Auswahl stehen alle Strategien der Firma, die mit virtuellem Geld gelaufen sind (eigenes
 * Testkonto mit Verlauf). Von fremden Strategien verlässt nur die Wertentwicklung als Index
 * (Start des Testkontos = 100) die Datenbank — keine Beträge, Bestände oder Orders.
 *
 * @param int $data['days'] Länge der Kurven in Tagen (optional, Standard 180)
 * @testdata {"days": 180}
 */
function getTradingComparison($data) {
    $db = TradingApi::db();
    $me = TradingScope::requireId($db);
    $days = max(7, min(3650, (int)($data['days'] ?? 180)));
    $settings = TradingConfig::settings($db);
    $ids = array_slice(array_values(array_unique(array_filter(array_map('intval', explode(',', (string)($settings['compare_strategies'] ?? '')))))), 0, TradingApi::COMPARE_MAX);
    $result = TradingApi::json($db,
        "WITH acc AS (
            SELECT DISTINCT ON (a.strategy_id) a.strategy_id, a.id, a.start_capital
            FROM accounts_trading a
            WHERE a.kind = 'strategy_paper' AND a.strategy_id IS NOT NULL AND a.start_capital > 0
              AND (SELECT count(*) FROM equity_trading e WHERE e.account_id = a.id) > 1
            ORDER BY a.strategy_id, a.id DESC
         )
         SELECT json_build_object(
            'options', (
                SELECT COALESCE(json_agg(json_build_object('id', s.id, 'code', s.code, 'name', s.name, 'family', s.family, 'status', s.status,
                           'is_own', s.employee_id = :me, 'owner_login', e.login) ORDER BY s.code, s.id), '[]'::json)
                FROM strategies_trading s JOIN acc ON acc.strategy_id = s.id LEFT JOIN employee e ON e.id = s.employee_id
                WHERE s.employee_id IS NOT NULL),
            'curves', (
                SELECT COALESCE(json_agg(json_build_object('id', s.id,
                           'points', (SELECT COALESCE(json_agg(json_build_object('day', q.day, 'value', round((q.equity / acc.start_capital * 100)::numeric, 4)) ORDER BY q.day), '[]'::json)
                                      FROM equity_trading q WHERE q.account_id = acc.id AND q.day >= CURRENT_DATE - :days::int)) ORDER BY s.id), '[]'::json)
                FROM strategies_trading s JOIN acc ON acc.strategy_id = s.id
                WHERE s.employee_id IS NOT NULL AND s.id = ANY(:ids::int[]))
         ) AS result",
        [':me' => $me, ':days' => $days, ':ids' => '{' . implode(',', $ids) . '}']
    ) ?: ['options' => [], 'curves' => []];
    $known = array_column($result['options'], 'id');
    $result['selected'] = array_values(array_filter($ids, fn($id) => in_array($id, $known)));
    $rate = $settings['fixed_deposit_rate'] ?? '';
    $result['fixed_rate'] = is_numeric($rate) ? (float)$rate : null;
    resultInfo(true, '', ['results' => $result]);
}

/**
 * Speichert den Vergleich der Grafik: gewählte Strategien und Zinssatz des Festgelds
 *
 * Gilt nur für den angemeldeten Mitarbeiter. Reine Anzeige — ohne Einfluss auf den Handel,
 * deshalb ohne Meldung im Protokoll.
 *
 * @param int[]  $data['ids']  Strategien zum Vergleich (höchstens vier; optional)
 * @param string $data['rate'] Zinssatz des Festgelds in % pro Jahr, 0 bis 100; leer = kein Festgeld (optional)
 * @testdata {"ids": [74], "rate": "2.5"}
 */
function saveTradingComparison($data) {
    $db = TradingApi::db();
    TradingApi::ensureUser($db);
    $login = TradingApi::login();
    $uid = TradingScope::requireId($db);
    $values = [];
    if (array_key_exists('ids', $data)) {
        $ids = array_values(array_unique(array_filter(array_map('intval', is_array($data['ids']) ? $data['ids'] : []))));
        if (count($ids) > TradingApi::COMPARE_MAX) {
            throw new ApiError('VALIDATION_ERROR', 'Höchstens ' . TradingApi::COMPARE_MAX . ' Strategien zum Vergleich');
        }
        $values['compare_strategies'] = implode(',', $ids);
    }
    if (array_key_exists('rate', $data)) {
        $rate = str_replace(',', '.', trim((string)$data['rate']));
        if ($rate !== '' && (!is_numeric($rate) || (float)$rate < 0 || (float)$rate > 100)) {
            throw new ApiError('VALIDATION_ERROR', 'Der Zinssatz muss zwischen 0 und 100 liegen');
        }
        $values['fixed_deposit_rate'] = $rate === '' ? '' : (string)round((float)$rate, 3);
    }
    TradingGuard::asUser($db, function ($db) use ($values, $login, $uid) {
        foreach ($values as $key => $value) {
            $db->execute(
                "INSERT INTO user_settings_trading (employee_id, key, value, modified_by)
                 SELECT :uid, d.key, :v, :login FROM settings_trading d WHERE d.key = :k
                 ON CONFLICT (employee_id, key) DO UPDATE SET value = EXCLUDED.value, mtime = now(), modified_by = EXCLUDED.modified_by
                 WHERE user_settings_trading.value <> EXCLUDED.value",
                [':uid' => $uid, ':v' => $value, ':login' => $login, ':k' => $key]);
        }
    });
    resultInfo(true);
}

/**
 * Speichert die eigenen Einstellungen
 *
 * Firmenweite Einstellungen (Datenquelle der Kurse) ändern nur
 * Systemadministratoren; alles Übrige gilt nur für den angemeldeten Mitarbeiter.
 *
 * @param array $data['settings'] Schlüssel => Wert, nur vorhandene Schlüssel
 * @testdata {"settings": {"research_population": 30, "research_llm_enabled": "1"}}
 */
function saveTradingSettings($data) {
    $db = TradingApi::db();
    TradingApi::ensureUser($db);
    $login = TradingApi::login();
    $uid = TradingScope::requireId($db);
    $settings = is_array($data['settings'] ?? null) ? $data['settings'] : [];
    if (array_intersect(array_map('strval', array_keys($settings)), TradingApi::COMPANY_SETTINGS)) {
        TradingApi::requireAdmin();
    }
    TradingGuard::asUser($db, function ($db) use ($settings, $login, $uid) {
        foreach ($settings as $key => $value) {
            if (is_bool($value)) $value = $value ? '1' : '0';
            if (in_array((string)$key, TradingApi::COMPANY_SETTINGS, true)) {
                $db->execute("UPDATE settings_trading SET value = :v, mtime = now(), modified_by = :login WHERE key = :k AND value <> :v2",
                    [':v' => (string)$value, ':v2' => (string)$value, ':login' => $login, ':k' => (string)$key]);
                continue;
            }
            $db->execute(
                "INSERT INTO user_settings_trading (employee_id, key, value, modified_by)
                 SELECT :uid, d.key, :v, :login FROM settings_trading d
                 WHERE d.key = :k AND (d.value_type <> 'number' OR :v2 ~ '^-?[0-9]+(\\.[0-9]+)?$')
                 ON CONFLICT (employee_id, key) DO UPDATE SET value = EXCLUDED.value, mtime = now(), modified_by = EXCLUDED.modified_by
                 WHERE user_settings_trading.value <> EXCLUDED.value",
                [':uid' => $uid, ':v' => (string)$value, ':v2' => (string)$value, ':login' => $login, ':k' => (string)$key]);
        }
    });
    TradingAudit::log($db, 'user:' . $login, 'settings_changed', ['settings' => $settings], 'warning');
    resultInfo(true);
}

/**
 * Legt eine eigene Broker-Verbindung an oder ändert sie
 *
 * Die Verbindung gehört dem angemeldeten Mitarbeiter; nur sein Handelssystem benutzt sie.
 * Schlüssel werden verschlüsselt gespeichert und nie zurückgegeben. Leere
 * Schlüsselfelder lassen die gespeicherten Werte unverändert. Zu jeder
 * Verbindung gehört ein Konto: 'live' bei echtem Geld, sonst 'broker_paper'.
 *
 * @param int    $data['id']            ID (leer = neu)
 * @param string $data['name']          Bezeichnung
 * @param string $data['adapter']       kraken | kraken_futures | alpaca
 * @param string $data['environment']   sandbox | live
 * @param string $data['api_key']       API-Schlüssel (optional bei Änderung)
 * @param string $data['api_secret']    API-Secret (optional bei Änderung)
 * @param float  $data['capital_limit'] Höchstbetrag, den die KI einsetzen darf
 * @param bool   $data['active']        Verbindung aktiv
 * @param bool   $data['margin_enabled'] Leerverkauf beim Broker: kraken = mit geliehenen Stücken (Margin), kraken_futures = über
 *                                       Dauerkontrakte; Vorgabe aus.
 *                                       Schaltet nur der Besitzer hier ein — die Engine kann es nicht.
 * @testdata {"name": "Alpaca Papierkonto", "adapter": "alpaca", "environment": "sandbox", "api_key": "PK...", "api_secret": "...", "capital_limit": 1000, "active": true}
 */
function saveTradingBrokerConnection($data) {
    $db = TradingApi::db();
    TradingApi::ensureUser($db);
    require_once __DIR__.'/../lib/secrets.php';
    $login = TradingApi::login();

    $adapter = (string)($data['adapter'] ?? '');
    $environment = ($data['environment'] ?? 'sandbox') === 'live' ? 'live' : 'sandbox';
    if (!isset(TradingBrokers::ADAPTERS[$adapter]) || $adapter === 'paper') {
        throw new ApiError('VALIDATION_ERROR', 'Unbekannter Broker');
    }
    $capital = max(0.0, (float)($data['capital_limit'] ?? 0));
    $id = (int)($data['id'] ?? 0);
    $key = trim((string)($data['api_key'] ?? ''));
    $secret = trim((string)($data['api_secret'] ?? ''));
    if ($id === 0 && ($key === '' || $secret === '')) {
        throw new ApiError('VALIDATION_ERROR', 'API-Schlüssel und Secret sind erforderlich');
    }
    $active = filter_var($data['active'] ?? true, FILTER_VALIDATE_BOOLEAN);
    $margin = filter_var($data['margin_enabled'] ?? false, FILTER_VALIDATE_BOOLEAN);
    if ($margin && !is_subclass_of(TradingBrokers::ADAPTERS[$adapter], 'TradingMarginBroker')) {
        throw new ApiError('VALIDATION_ERROR', 'Leerverkauf beim Broker gibt es nur für Kraken und Kraken Futures');
    }
    $margin = $margin ? 't' : 'f';

    $id = TradingGuard::asUser($db, function ($db) use ($id, $data, $adapter, $environment, $capital, $key, $secret, $active, $margin) {
        if ($id === 0) {
            $row = $db->getOne(
                "INSERT INTO my_broker_connections_trading (name, adapter, environment, api_key_enc, api_secret_enc, capital_limit, active, margin_enabled)
                 VALUES (:name, :adapter, :env, :key, :secret, :cap, :active, :margin::boolean) RETURNING id",
                [':margin' => $margin, ':name' => trim((string)($data['name'] ?? $adapter)), ':adapter' => $adapter, ':env' => $environment,
                 ':key' => secretEncrypt($key), ':secret' => secretEncrypt($secret), ':cap' => TradingOrders::dec($capital), ':active' => $active]
            );
            return (int)$row['id'];
        }
        // Umgebung und Broker einer bestehenden Verbindung bleiben fest: ein Papierkonto
        // darf nicht durch eine Änderung zum Echtgeldkonto werden
        $db->execute(
            "UPDATE my_broker_connections_trading SET name = :name, capital_limit = :cap, active = :active, mtime = now(), margin_enabled = :margin::boolean,
                    api_key_enc = CASE WHEN :key = '' THEN api_key_enc ELSE :key2 END,
                    api_secret_enc = CASE WHEN :secret = '' THEN api_secret_enc ELSE :secret2 END
             WHERE id = :id",
            [':margin' => $margin, ':name' => trim((string)($data['name'] ?? $adapter)), ':cap' => TradingOrders::dec($capital), ':active' => $active,
             ':key' => $key, ':key2' => secretEncrypt($key), ':secret' => $secret, ':secret2' => secretEncrypt($secret), ':id' => $id]
        );
        return $id;
    });
    if (!$db->getOne("SELECT 1 AS x FROM my_broker_connections_trading WHERE id = :id", [':id' => $id])) {
        throw new ApiError('DATA_NOT_FOUND', 'Verbindung nicht gefunden');
    }

    // Konto zur Verbindung: Kapital = Höchstbetrag. Ein höheres Limit erhöht das verfügbare Guthaben um die Differenz.
    $conn = $db->getOne("SELECT * FROM my_broker_connections_trading WHERE id = :id", [':id' => $id]);
    $account = $db->getOne("SELECT * FROM my_accounts_trading WHERE broker_connection_id = :id AND closed_at IS NULL", [':id' => $id]);
    if (!$account) {
        $currency = $adapter === 'alpaca' ? 'USD' : (TradingConfig::settings($db)['account_currency'] ?? 'EUR');
        $db->execute(
            "INSERT INTO my_accounts_trading (kind, name, broker_connection_id, currency, start_capital, cash, peak_equity, active)
             VALUES (:kind, :name, :cid, :cur, :cap, :cap2, :cap3, :active)",
            [':kind' => $conn['environment'] === 'live' ? 'live' : 'broker_paper', ':name' => $conn['name'], ':cid' => $id, ':cur' => $currency,
             ':cap' => TradingOrders::dec($capital), ':cap2' => TradingOrders::dec($capital), ':cap3' => TradingOrders::dec($capital), ':active' => $active]
        );
    } else {
        $db->execute(
            "UPDATE my_accounts_trading SET name = :name, active = :active, cash = cash + (:cap::numeric - start_capital), start_capital = :cap2 WHERE id = :id",
            [':name' => $conn['name'], ':active' => $active, ':cap' => TradingOrders::dec($capital), ':cap2' => TradingOrders::dec($capital), ':id' => $account['id']]
        );
    }
    TradingAudit::log($db, 'user:' . $login, 'broker_connection_saved',
        ['id' => $id, 'adapter' => $conn['adapter'], 'environment' => $conn['environment'], 'capital_limit' => $capital, 'active' => $active,
         'margin_enabled' => $margin === 't'], 'warning');
    resultInfo(true, '', ['results' => ['id' => $id]]);
}

/**
 * Prüft eine eigene Broker-Verbindung: Anmeldung und Guthaben
 *
 * Reiner Lesezugriff beim Broker, es wird keine Order aufgegeben.
 *
 * @param int $data['id'] ID der Verbindung
 * @testdata {"id": 1}
 */
function testTradingBrokerConnection($data) {
    $db = TradingApi::db();
    require_once __DIR__.'/../lib/secrets.php';
    $conn = $db->getOne("SELECT * FROM my_broker_connections_trading WHERE id = :id", [':id' => (int)($data['id'] ?? 0)]);
    if (!$conn) throw new ApiError('DATA_NOT_FOUND', 'Verbindung nicht gefunden');
    try {
        $broker = TradingBrokers::fromConnection($conn);
        $balances = $broker->getBalances();
        // Margin: zusätzlich Stand der Sicherheiten und je Instrument, ob Kraken den Leerverkauf anbietet
        $margin = null;
        if ($broker instanceof TradingMarginBroker && $broker->marginEnabled()) {
            $margin = $broker->marginStatus() + ['pairs' => []];
            foreach ($db->getAll("SELECT i.symbol, s.venue_symbol FROM instruments_trading i JOIN instrument_symbols_trading s ON s.instrument_id = i.id AND s.venue = :v WHERE i.active ORDER BY i.id",
                                 [':v' => $conn['adapter']]) ?: [] as $i) {
                try {
                    $margin['pairs'][$i['symbol']] = $broker->minLeverage($i['venue_symbol'], 'sell');
                } catch (Throwable $e) {
                    $margin['pairs'][$i['symbol']] = null;
                }
            }
        }
        TradingState::set($db, 'broker_status_' . $conn['id'], 'ok ' . gmdate('c'));
        resultInfo(true, '', ['results' => ['balances' => $balances, 'margin' => $margin]]);
    } catch (Throwable $e) {
        TradingState::set($db, 'broker_status_' . $conn['id'], 'error ' . gmdate('c'));
        resultInfo(false, 'BROKER_CONNECTION_FAILED', $e->getMessage());
    }
}

/**
 * Schaltet ein Instrument für Forschung und Handel ein oder aus — firmenweit, nur Administratoren
 *
 * @param int  $data['id']     ID des Instruments
 * @param bool $data['active'] aktiv
 * @testdata {"id": 1, "active": true}
 */
function saveTradingInstrument($data) {
    $db = TradingApi::db();
    TradingApi::requireAdmin();
    $db->execute("UPDATE instruments_trading SET active = :active, mtime = now() WHERE id = :id",
        [':active' => filter_var($data['active'] ?? true, FILTER_VALIDATE_BOOLEAN), ':id' => (int)($data['id'] ?? 0)]);
    TradingAudit::log($db, 'user:' . TradingApi::login(), 'instrument_changed', ['id' => (int)($data['id'] ?? 0), 'active' => $data['active'] ?? true]);
    resultInfo(true);
}

/**
 * Legt eine Nachrichtenquelle (RSS/Atom) an oder ändert sie — firmenweit, nur Administratoren
 *
 * @param int    $data['id']       ID (leer = neu)
 * @param string $data['name']     Bezeichnung
 * @param string $data['url']      Adresse des Feeds (http/https, öffentlich erreichbar)
 * @param string $data['topic']    world | economy | crypto | central_bank
 * @param string $data['language'] Sprache der Quelle, zwei Buchstaben (der Stimmungsdienst bewertet nur en)
 * @param bool   $data['active']   Quelle wird abgerufen
 * @testdata {"name": "BBC Technology", "url": "https://feeds.bbci.co.uk/news/technology/rss.xml", "topic": "economy", "language": "en", "active": true}
 */
function saveTradingNewsSource($data) {
    $db = TradingApi::db();
    TradingApi::requireAdmin();
    $name = mb_substr(trim(strip_tags((string)($data['name'] ?? ''))), 0, 100);
    $topic = (string)($data['topic'] ?? 'world');
    $language = strtolower(trim((string)($data['language'] ?? 'en')));
    if ($name === '' || !in_array($topic, TradingNews::TOPICS, true) || !preg_match('/^[a-z]{2}$/', $language)) {
        throw new ApiError('VALIDATION_ERROR', 'Bezeichnung, Thema und Sprache (zwei Buchstaben) sind erforderlich');
    }
    $url = TradingNews::checkUrl((string)($data['url'] ?? ''));
    try {
        $params = [':name' => $name, ':url' => $url, ':topic' => $topic, ':language' => $language,
                   ':active' => filter_var($data['active'] ?? true, FILTER_VALIDATE_BOOLEAN) ? 't' : 'f'];
        if ((int)($data['id'] ?? 0) > 0) {
            // Bei geänderter Adresse gelten die gemerkten Kennungen des alten Feeds nicht mehr
            $row = $db->getOne(
                "UPDATE news_sources_trading n SET name = :name, topic = :topic, language = :language, active = :active::boolean, url = :url,
                        etag = CASE WHEN n.url = :url2 THEN n.etag END,
                        last_modified = CASE WHEN n.url = :url3 THEN n.last_modified END,
                        last_error = CASE WHEN n.url = :url4 THEN n.last_error END
                 WHERE n.id = :id RETURNING n.id",
                $params + [':url2' => $url, ':url3' => $url, ':url4' => $url, ':id' => (int)$data['id']]
            );
            if (!$row) throw new ApiError('NOT_FOUND', 'Quelle nicht gefunden');
        } else {
            $row = $db->getOne(
                "INSERT INTO news_sources_trading (name, url, topic, language, active)
                 VALUES (:name, :url, :topic, :language, :active::boolean) RETURNING id", $params
            );
        }
    } catch (PDOException $e) {
        if ($e->getCode() === '23505') throw new ApiError('VALIDATION_ERROR', 'Diese Adresse ist bereits als Quelle eingetragen');
        throw $e;
    }
    TradingAudit::log($db, 'user:' . TradingApi::login(), 'news_source_changed', ['id' => (int)$row['id'], 'name' => $name, 'url' => $url]);
    resultInfo(true, '', ['results' => ['id' => (int)$row['id']]]);
}

/**
 * Löscht eine Nachrichtenquelle samt ihren gespeicherten Schlagzeilen — firmenweit, nur Administratoren
 *
 * @param int $data['id'] ID der Quelle
 * @testdata {"id": 8}
 */
function deleteTradingNewsSource($data) {
    $db = TradingApi::db();
    TradingApi::requireAdmin();
    $row = $db->getOne("DELETE FROM news_sources_trading WHERE id = :id RETURNING name, url", [':id' => (int)($data['id'] ?? 0)]);
    if (!$row) throw new ApiError('NOT_FOUND', 'Quelle nicht gefunden');
    TradingAudit::log($db, 'user:' . TradingApi::login(), 'news_source_deleted', ['name' => $row['name'], 'url' => $row['url']]);
    resultInfo(true);
}

/**
 * Ruft einen Feed zur Probe ab und meldet, wie viele Schlagzeilen lesbar sind — speichert nichts, nur Administratoren
 *
 * @param string $data['url'] Adresse des Feeds
 * @testdata {"url": "https://feeds.bbci.co.uk/news/business/rss.xml"}
 */
function testTradingNewsSource($data) {
    TradingApi::db();
    TradingApi::requireAdmin();
    try {
        $result = TradingNews::probe((string)($data['url'] ?? ''));
    } catch (ApiError $e) {
        throw $e;
    } catch (Throwable $e) {
        throw new ApiError('FEED_ERROR', 'Feed nicht lesbar: ' . mb_substr($e->getMessage(), 0, 200));
    }
    resultInfo(true, '', ['results' => $result]);
}

/**
 * Startet den Probelauf einer verworfenen Strategie mit virtuellem Geld
 *
 * Für Strategien, die die Prüfungen NICHT bestanden haben. Der Probelauf handelt nur
 * auf virtuellen Konten, zählt nicht als Vorwärtstest und führt nie zu Echtgeld.
 *
 * @param int $data['id'] ID der eigenen Strategie (Zustand rejected oder retired)
 * @testdata {"id": 32}
 */
function startTradingTrial($data) {
    $db = TradingApi::db();
    TradingApi::ensureUser($db);
    $result = TradingResearch::startTrial($db, (int)($data['id'] ?? 0));
    TradingAudit::log($db, 'user:' . TradingApi::login(), 'strategy_trial_started', ['strategy' => $result['code']], 'warning');
    resultInfo(true, '', ['results' => $result]);
}

/**
 * Beendet den Probelauf einer Strategie; ihre virtuellen Bestände werden beim nächsten Lauf verkauft
 *
 * @param int $data['id'] ID der eigenen Strategie (Zustand trial)
 * @testdata {"id": 32}
 */
function stopTradingTrial($data) {
    $db = TradingApi::db();
    TradingApi::ensureUser($db);
    $result = TradingResearch::stopTrial($db, (int)($data['id'] ?? 0));
    TradingAudit::log($db, 'user:' . TradingApi::login(), 'strategy_trial_stopped', ['strategy' => $result['code']]);
    resultInfo(true, '', ['results' => $result]);
}

/**
 * Zahlt virtuelles Geld in das virtuelle Gesamtportfolio des Mitarbeiters ein
 *
 * Das Geld gilt als von Anfang an eingezahlt: Startkapital, Guthaben, Höchststand und der
 * bisherige Verlauf steigen um denselben Betrag. So bleibt das Ergebnis in Geld unverändert und
 * die Kapitalkurve bekommt keinen Sprung, der wie ein Gewinn aussähe. Echtgeld- und
 * Broker-Konten sind nicht betroffen (dort gilt der Höchstbetrag der Verbindung).
 *
 * @param float $data['amount'] Betrag in Kontowährung, grösser als 0
 * @testdata {"amount": 5000}
 */
function depositTradingVirtual($data) {
    $db = TradingApi::db();
    TradingApi::ensureUser($db);
    resultInfo(true, '', ['results' => TradingApi::virtualTransfer($db, TradingApi::virtualAmount($data), 'virtual_deposit')]);
}

/**
 * Zahlt virtuelles Geld aus dem virtuellen Gesamtportfolio des Mitarbeiters aus
 *
 * Spiegelbild der Einzahlung: Startkapital, Guthaben, Höchststand und der bisherige Verlauf sinken
 * um denselben Betrag, das Ergebnis in Geld bleibt. Ausgezahlt wird nur freies Guthaben — Bestände
 * verkauft die Auszahlung nicht — und nur so viel, dass Startkapital und Verlauf über null bleiben
 * (Höchstbetrag: getTradingVirtualAccount).
 *
 * @param float $data['amount'] Betrag in Kontowährung, grösser als 0
 * @testdata {"amount": 1000}
 */
function withdrawTradingVirtual($data) {
    $db = TradingApi::db();
    TradingApi::ensureUser($db);
    resultInfo(true, '', ['results' => TradingApi::virtualTransfer($db, -TradingApi::virtualAmount($data), 'virtual_withdrawal')]);
}

/**
 * Stand des virtuellen Gesamtportfolios für Ein- und Auszahlungen
 *
 * @return array start_capital, cash, withdrawable (höchster Betrag einer Auszahlung), currency
 * @testdata {}
 */
function getTradingVirtualAccount($data) {
    $db = TradingApi::db();
    TradingApi::ensureUser($db);
    $account = TradingApi::virtualAccount($db);
    if (!$account) {
        throw new ApiError('DATA_NOT_FOUND', 'Virtuelles Portfolio nicht gefunden');
    }
    resultInfo(true, '', ['results' => $account]);
}

/**
 * Stösst einen Lauf der Engine für das eigene Handelssystem sofort an
 *
 * Derselbe Lauf wie per Cron, aber nur für den angemeldeten Mitarbeiter. Mit research = true wird zusätzlich ein
 * Forschungszyklus erzwungen (kann einige Minuten dauern).
 *
 * @param bool $data['research'] Forschungszyklus erzwingen (optional)
 * @testdata {"research": false}
 */
function runTradingEngine($data) {
    $db = TradingApi::db();
    TradingApi::ensureUser($db);
    require_once __DIR__.'/../lib/secrets.php';
    set_time_limit(600);
    $summary = TradingEngine::run($db, [
        'force_research' => filter_var($data['research'] ?? false, FILTER_VALIDATE_BOOLEAN),
        'only_user'      => TradingScope::requireId($db),
    ]);
    TradingAudit::log($db, 'user:' . TradingApi::login(), 'engine_run_manual', ['summary' => $summary]);
    resultInfo(true, '', ['results' => $summary]);
}
