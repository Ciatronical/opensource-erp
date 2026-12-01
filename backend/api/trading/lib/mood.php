<?php
// backend/api/trading/lib/mood.php

/**
 * Stimmungsreihe des Marktes
 *
 * Eigene Schlagzeilen (news_trading) gibt es erst, seit das System läuft — an
 * ihnen lässt sich keine Strategie rückrechnen. Für die Strategiefamilien
 * mood_* dient deshalb eine öffentliche Tagesreihe mit langer Historie:
 * der Crypto Fear & Greed Index von alternative.me (0 = extreme Angst,
 * 100 = extreme Gier, täglich seit Februar 2018). Er fasst Schwankung,
 * Marktschwung und Umsatz, soziale Medien, Bitcoin-Dominanz und Suchtrends
 * zusammen.
 *
 * Schnittstelle (dokumentiert unter https://alternative.me/crypto/fear-and-greed-index/#api):
 *   GET https://api.alternative.me/fng/?limit=N&format=json   (limit=0 = alles)
 *   → {"data": [{"value": "40", "timestamp": "1551157200", …}], "metadata": {"error": null}}
 * Bedingung des Anbieters: Quelle nennen, wo die Daten gezeigt werden.
 *
 * Zweite Reihe (Familien funding_revert, crowd_revert): die Finanzierungsrate
 * des BTC-Dauerkontrakts bei Binance. Wer dort auf steigende Kurse setzt,
 * zahlt bei positiver Rate alle acht Stunden an die Gegenseite — eine hohe
 * Rate heisst: viele gehebelte Käufer; eine negative: viele Leerverkäufer.
 * Gespeichert wird die Tagessumme in Basispunkten (1 = 0,01 %), nur für
 * abgeschlossene Tage. Gehandelt wird der Kontrakt nicht, die Rate ist nur Signal.
 *
 * Schnittstelle (developers.binance.com → USDⓈ-M Futures → Get Funding Rate History):
 *   GET https://fapi.binance.com/fapi/v1/fundingRate?symbol=BTCUSDT&startTime=ms&limit=1000
 *   → [{"symbol": "BTCUSDT", "fundingRate": "0.00010000", "fundingTime": 1570608000000, …}], aufsteigend,
 *   höchstens 1000 Zeilen; über 200 Zeilen gilt 100 Abrufe je 5 Minuten und IP.
 *
 * Zeitbezug: Der Wert mit Zeitstempel Tag D (00:00 UTC) erscheint zu Beginn
 * von D. Der Tagesbalken von D schliesst erst danach — ein Signal auf dem
 * Schlusskurs von D darf den Wert von D also benutzen, ohne in die Zukunft zu
 * sehen.
 */
class TradingMood {

    /** Kennung der Reihe in mood_trading */
    const SOURCE = 'fear_greed';

    const URL = 'https://api.alternative.me/fng/';

    /** Kennung der Finanzierungsrate in mood_trading */
    const FUNDING = 'btc_funding';

    const FUNDING_URL = 'https://fapi.binance.com/fapi/v1/fundingRate';

    const FUNDING_SYMBOL = 'BTCUSDT';

    /** Beginn der Historie des Kontrakts (1. September 2019, UTC) */
    const FUNDING_START = 1567296000;

    /** So viele Tage darf ein Wert fortgeschrieben werden, wenn neuere fehlen; danach gilt „unbekannt" */
    const MAX_AGE_DAYS = 3;

    /** Mindestabstand zweier Abrufe in Sekunden — der Wert ändert sich einmal am Tag */
    const RETRY_SECONDS = 3600;

    /**
     * Holt fehlende Tageswerte nach (höchstens ein Abruf je Stunde)
     *
     * @param object $db ApiDatabase
     * @return array|null ['inserted' => int, 'error' => text|null]; null, wenn nichts zu tun war
     */
    public static function update($db): ?array {
        $state = $db->getOne(
            "SELECT (SELECT max(day) FROM mood_trading WHERE source = :src) AS last_day,
                    (now() AT TIME ZONE 'UTC')::date AS today,
                    (now() AT TIME ZONE 'UTC')::date - (SELECT max(day) FROM mood_trading WHERE source = :src2) AS missing",
            [':src' => self::SOURCE, ':src2' => self::SOURCE]
        );
        if ($state['last_day'] !== null && $state['last_day'] >= $state['today']) return null;
        if (time() - (int)TradingState::getGlobal($db, 'mood_last_try', '0') < self::RETRY_SECONDS) return null;
        // Vor dem Abruf stempeln: ein Ausfall der Quelle wird nicht bei jedem Lauf wiederholt
        TradingState::setGlobal($db, 'mood_last_try', (string)time());

        try {
            $limit = $state['last_day'] === null ? 0 : (int)$state['missing'] + 2;
            [$code, $body] = TradingHttp::request('GET', self::URL . '?limit=' . $limit . '&format=json');
            if ($code !== 200) throw new RuntimeException('HTTP ' . $code);
            $rows = self::parse($body);
            $done = $db->getOne(
                "WITH ins AS (
                     INSERT INTO mood_trading (source, day, value)
                     SELECT :src, (x->>'day')::date, (x->>'value')::numeric
                     FROM jsonb_array_elements(:rows::jsonb) x
                     ON CONFLICT (source, day) DO NOTHING
                     RETURNING 1
                 ) SELECT count(*) AS n FROM ins",
                [':src' => self::SOURCE, ':rows' => json_encode($rows)]
            );
            TradingState::setGlobal($db, 'mood_last_error', '');
            return ['inserted' => (int)$done['n'], 'error' => null];
        } catch (Throwable $e) {
            TradingState::setGlobal($db, 'mood_last_error', mb_substr($e->getMessage(), 0, 300));
            return ['inserted' => 0, 'error' => 'Stimmungsreihe: ' . $e->getMessage()];
        }
    }

    /**
     * Liest die Antwort der Quelle und verwirft alles, was kein Tageswert 0–100 ist
     *
     * @param string $body Antwort (JSON)
     * @return array Liste ['day' => 'YYYY-MM-DD', 'value' => float]
     * @throws RuntimeException bei einer unbrauchbaren Antwort
     */
    public static function parse(string $body): array {
        $data = json_decode($body, true);
        if (!is_array($data) || !is_array($data['data'] ?? null)) throw new RuntimeException('Antwort ohne Daten');
        if (!empty($data['metadata']['error'])) throw new RuntimeException('Quelle meldet: ' . mb_substr((string)$data['metadata']['error'], 0, 200));
        $rows = [];
        foreach ($data['data'] as $r) {
            if (!is_array($r) || !is_numeric($r['value'] ?? null) || !is_numeric($r['timestamp'] ?? null)) continue;
            $value = (float)$r['value'];
            $ts = (int)$r['timestamp'];
            // Nur plausible Werte und keine Tage in der Zukunft
            if ($value < 0 || $value > 100 || $ts < 1500000000 || $ts > time() + 86400) continue;
            $rows[gmdate('Y-m-d', $ts)] = ['day' => gmdate('Y-m-d', $ts), 'value' => $value];
        }
        if (!$rows) throw new RuntimeException('Antwort ohne gültige Tageswerte');
        return array_values($rows);
    }

    /**
     * Holt fehlende Tagessummen der Finanzierungsrate nach (höchstens ein Versuch je Stunde)
     *
     * @param object $db ApiDatabase
     * @return array|null ['inserted' => int, 'error' => text|null]; null, wenn nichts zu tun war
     */
    public static function updateFunding($db): ?array {
        $state = $db->getOne(
            "SELECT EXTRACT(EPOCH FROM max(day))::bigint AS last_ts,
                    EXTRACT(EPOCH FROM (now() AT TIME ZONE 'UTC')::date)::bigint AS today_ts
             FROM mood_trading WHERE source = :src",
            [':src' => self::FUNDING]
        );
        $today = (int)$state['today_ts'];
        // Der jüngste abgeschlossene Tag ist gestern
        $from = $state['last_ts'] !== null ? (int)$state['last_ts'] + 86400 : self::FUNDING_START;
        if ($from >= $today) return null;
        if (time() - (int)TradingState::getGlobal($db, 'funding_last_try', '0') < self::RETRY_SECONDS) return null;
        TradingState::setGlobal($db, 'funding_last_try', (string)time());

        try {
            $days = [];
            $cursor = $from * 1000;
            // Höchstens 12 Abrufe je Lauf (rund 11 Jahre Historie)
            for ($page = 0; $page < 12; $page++) {
                [$code, $body] = TradingHttp::request('GET', self::FUNDING_URL . '?symbol=' . self::FUNDING_SYMBOL . '&startTime=' . $cursor . '&limit=1000');
                if ($code !== 200) throw new RuntimeException('HTTP ' . $code);
                $rows = json_decode($body, true);
                if (!is_array($rows)) throw new RuntimeException('Antwort ist keine Liste');
                $last = null;
                foreach ($rows as $r) {
                    if (!is_array($r) || ($r['symbol'] ?? '') !== self::FUNDING_SYMBOL || !is_numeric($r['fundingRate'] ?? null) || !is_numeric($r['fundingTime'] ?? null)) continue;
                    $ts = intdiv((int)$r['fundingTime'], 1000);
                    $rate = (float)$r['fundingRate'];
                    $last = max($last ?? 0, (int)$r['fundingTime']);
                    // Nur plausible Raten (Betrag höchstens 5 % je Zahlung) und nur abgeschlossene Tage
                    if (abs($rate) > 0.05 || $ts < $from || $ts >= $today) continue;
                    $day = gmdate('Y-m-d', $ts);
                    $days[$day] = ($days[$day] ?? 0.0) + $rate * 10000;
                }
                if (count($rows) < 1000 || $last === null || $last + 1 <= $cursor) break;
                $cursor = $last + 1;
            }
            $list = [];
            foreach ($days as $day => $bp) $list[] = ['day' => $day, 'value' => round($bp, 2)];
            $done = $db->getOne(
                "WITH ins AS (
                     INSERT INTO mood_trading (source, day, value)
                     SELECT :src, (x->>'day')::date, (x->>'value')::numeric
                     FROM jsonb_array_elements(:rows::jsonb) x
                     ON CONFLICT (source, day) DO NOTHING
                     RETURNING 1
                 ) SELECT count(*) AS n FROM ins",
                [':src' => self::FUNDING, ':rows' => json_encode($list)]
            );
            TradingState::setGlobal($db, 'funding_last_error', '');
            return ['inserted' => (int)$done['n'], 'error' => null];
        } catch (Throwable $e) {
            TradingState::setGlobal($db, 'funding_last_error', mb_substr($e->getMessage(), 0, 300));
            return ['inserted' => 0, 'error' => 'Finanzierungsrate: ' . $e->getMessage()];
        }
    }

    /**
     * Legt die Reihe auf die Zeitachse des Kurspanels
     *
     * Der Balken von Tag D bekommt den Wert von D. Fehlt er, gilt der jüngste
     * frühere Wert, höchstens MAX_AGE_DAYS alt; sonst null — die Strategien
     * gehen dann aus dem Markt, statt auf einer veralteten Stimmung zu handeln.
     *
     * @param object $db     ApiDatabase
     * @param array  $ts     Zeitachse des Panels (Unixzeit, Beginn des Balkens in UTC)
     * @param string $source Reihe: SOURCE (Stimmung) oder FUNDING (Finanzierungsrate)
     * @return array [t => float|null]
     */
    public static function align($db, array $ts, string $source = self::SOURCE): array {
        $byDay = [];
        foreach ($db->getAll(
            "SELECT EXTRACT(EPOCH FROM day)::bigint AS ts, value FROM mood_trading WHERE source = :src ORDER BY day",
            [':src' => $source]
        ) ?: [] as $r) {
            $byDay[intdiv((int)$r['ts'], 86400)] = (float)$r['value'];
        }
        $out = [];
        foreach ($ts as $t => $barTs) {
            $day = intdiv((int)$barTs, 86400);
            $out[$t] = null;
            for ($age = 0; $age <= self::MAX_AGE_DAYS; $age++) {
                if (isset($byDay[$day - $age])) {
                    $out[$t] = $byDay[$day - $age];
                    break;
                }
            }
        }
        return $out;
    }
}
