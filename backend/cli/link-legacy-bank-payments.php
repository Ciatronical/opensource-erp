#!/usr/bin/env php
<?php
/**
 * Bankumsätze mit bereits gebuchten Alt-Zahlungen verknüpfen.
 *
 * Hintergrund: Zahlungseingänge, die noch in k9o direkt im Beleg gebucht wurden
 * (Forderung an Bank, ar.paid fortgeschrieben), stehen korrekt im Hauptbuch —
 * der zugehörige Bankumsatz kennt diese Buchung aber nicht und bleibt im
 * Bankmodul „offen". Buchen lässt er sich dort nicht mehr, weil die Rechnung
 * längst bezahlt ist.
 *
 * Das Skript bucht NICHTS ins Hauptbuch und ändert keine Rechnung. Es trägt
 * nur nach, was das Bankmodul bei einer eigenen Buchung auch hinterlässt:
 *   - bank_transaction_acc_trans: Bankbein + Forderungsbein der Altbuchung
 *   - bank_transactions.cleared = true, bank_transactions_ext.match_status = 'booked'
 *   - ein evtl. Vor-Mapping (bank_transaction_matches) entfällt
 * Über „Buchung aufheben" im Bankmodul lässt sich jede Verknüpfung wie eine
 * normale Bankbuchung wieder lösen.
 *
 * Zugeordnet wird nur, was eindeutig ist (Betrag stimmt auf den Cent):
 *   S  Sammelüberweisung: alle im Verwendungszweck genannten Rechnungen
 *      ergeben zusammen den Umsatzbetrag (±10 Tage)
 *   1  Rechnungsnummer im Verwendungszweck (±10 Tage)
 *   2  Name/Kundennummer des Kunden passt zum Auftraggeber (±5 Tage)
 *   3  gleicher Tag, auf beiden Seiten der einzige Kandidat
 * Mehrdeutiges (zwei gleiche Beträge ohne Unterscheidungsmerkmal) bleibt offen.
 *
 * Aufruf:
 *   php backend/cli/link-legacy-bank-payments.php <dbname> [--commit]
 *
 * Standard ist DRY-RUN (zeigt nur die Zuordnungen). Erst mit --commit wird geschrieben.
 */

if (php_sapi_name() !== 'cli') {
    die("Nur über die Kommandozeile ausführbar.\n");
}

$baseDir = dirname(__DIR__).'/api';
require_once $baseDir.'/config.php';
require_once $baseDir.'/logging.php';
require_once $baseDir.'/database.php';

// ── Argumente ──
$dbname = null;
$commit = false;
foreach (array_slice($argv, 1) as $arg) {
    if ($arg === '--commit')                $commit = true;
    elseif (!str_starts_with($arg, '--'))   $dbname = $arg;
}
if (!$dbname) {
    fwrite(STDERR, "Fehler: dbname fehlt.\n  php backend/cli/link-legacy-bank-payments.php <dbname> [--commit]\n");
    exit(1);
}

// ── DB-Verbindung (Company-DB direkt) ──
$pdo = connectPDO(DB_HOST, DB_PORT, $dbname, DB_AUTH_USER, DB_AUTH_PASS);
$ref = new ReflectionClass('DbhCompany');
$prop = $ref->getProperty('instance');
$prop->setAccessible(true);
$prop->setValue(null, new ApiDatabase($pdo));
$db = DbhCompany::begin();

$db->beginTransaction();
try {
    // Zahlungszeilen auf einem Bankkonto, die zu einer Ausgangsrechnung gehören
    // und an keinem Bankumsatz hängen. betrag = Geldeingang positiv (Soll auf
    // dem Bankkonto steht in acc_trans negativ). inv_rx: Rechnungsnummer als
    // eigenständige Zahl im Verwendungszweck, Sonderzeichen maskiert.
    $db->execute(<<<'SQL'
        CREATE TEMP TABLE _lbp_line ON COMMIT DROP AS
        SELECT t.acc_trans_id, t.trans_id AS ar_id, t.chart_id, -t.amount AS betrag, t.transdate,
               ar.invnumber, cu.name AS kunde, cu.customernumber,
               CASE WHEN length(ar.invnumber) >= 4
                    THEN '(^|[^0-9])' || regexp_replace(ar.invnumber, '([^[:alnum:]])', '\\\1', 'g') || '([^0-9]|$)'
               END AS inv_rx,
               CASE WHEN length(cu.customernumber) >= 4
                    THEN '(^|[^0-9])' || regexp_replace(cu.customernumber, '([^[:alnum:]])', '\\\1', 'g') || '([^0-9]|$)'
               END AS kd_rx
        FROM acc_trans t
        JOIN ar ON ar.id = t.trans_id
        JOIN customer cu ON cu.id = ar.customer_id
        WHERE t.chart_id IN (SELECT chart_id FROM bank_accounts WHERE chart_id IS NOT NULL)
          AND NOT EXISTS (SELECT 1 FROM bank_transaction_acc_trans m WHERE m.acc_trans_id = t.acc_trans_id)
    SQL);

    // Offene Bankumsätze: nicht gebucht, nicht ignoriert, ohne Verknüpfung.
    $db->execute(<<<'SQL'
        CREATE TEMP TABLE _lbp_bt ON COMMIT DROP AS
        SELECT bt.id, ba.chart_id, bt.transdate, bt.amount,
               COALESCE(bt.remote_name, '') AS remote_name, COALESCE(bt.purpose, '') AS purpose
        FROM bank_transactions bt
        JOIN bank_accounts ba ON ba.id = bt.local_bank_account_id
        LEFT JOIN bank_transactions_ext e ON e.bank_transaction_id = bt.id
        WHERE COALESCE(e.match_status, 'unmatched') IN ('unmatched', 'matched')
          AND bt.cleared IS NOT TRUE
          AND NOT EXISTS (SELECT 1 FROM bank_transaction_acc_trans m WHERE m.bank_transaction_id = bt.id)
    SQL);

    $db->execute("CREATE TEMP TABLE _lbp_hit (bt_id int NOT NULL, acc_trans_id bigint PRIMARY KEY, runde text NOT NULL) ON COMMIT DROP");

    // Runde S: Sammelüberweisung — die im Zweck genannten Rechnungen ergeben
    // zusammen exakt den Umsatzbetrag. Eine Zeile, die so zu zwei Umsätzen
    // passen würde, bleibt aussen vor.
    $db->execute(<<<'SQL'
        WITH g AS (
            SELECT u.id AS bt_id, array_agg(l.acc_trans_id) AS ids
            FROM _lbp_bt u
            JOIN _lbp_line l ON l.chart_id = u.chart_id
                            AND abs(u.transdate - l.transdate) <= 10
                            AND u.purpose ~ l.inv_rx
            GROUP BY u.id, u.amount
            HAVING count(*) >= 2 AND sum(l.betrag) = u.amount
        ),
        z AS (SELECT g.bt_id, x AS acc_trans_id, count(*) OVER (PARTITION BY x) AS n FROM g, unnest(g.ids) AS x),
        ok AS (SELECT bt_id FROM z GROUP BY bt_id HAVING max(n) = 1)
        INSERT INTO _lbp_hit SELECT z.bt_id, z.acc_trans_id, 'S' FROM z JOIN ok USING (bt_id)
    SQL);

    // Runden 1–3: Einzelzahlung, Betrag identisch. Jede Runde nimmt nur Paare,
    // die unter den verbliebenen Kandidaten auf BEIDEN Seiten eindeutig sind.
    $runden = [
        '1' => ['tage' => 10, 'beleg' => "u.purpose ~ l.inv_rx", 'gleicher_tag' => false],
        '2' => ['tage' => 5,  'beleg' => "(similarity(lower(u.remote_name), lower(l.kunde)) >= 0.3
                                           OR word_similarity(lower(l.kunde), lower(u.remote_name || ' ' || u.purpose)) >= 0.5
                                           OR u.purpose ~ l.kd_rx)", 'gleicher_tag' => false],
        '3' => ['tage' => 5,  'beleg' => "TRUE", 'gleicher_tag' => true],
    ];
    foreach ($runden as $runde => $r) {
        $nurGleicherTag = $r['gleicher_tag'] ? 'AND ld = ud' : '';
        $db->execute(<<<SQL
            WITH p AS (
                SELECT l.acc_trans_id, u.id AS bt_id, l.transdate AS ld, u.transdate AS ud
                FROM _lbp_line l
                JOIN _lbp_bt u ON u.chart_id = l.chart_id
                              AND u.amount = l.betrag
                              AND abs(u.transdate - l.transdate) <= {$r['tage']}
                              AND {$r['beleg']}
                WHERE l.acc_trans_id NOT IN (SELECT acc_trans_id FROM _lbp_hit)
                  AND u.id NOT IN (SELECT bt_id FROM _lbp_hit)
            ),
            q AS (SELECT p.*, count(*) OVER (PARTITION BY acc_trans_id) AS a, count(*) OVER (PARTITION BY bt_id) AS b FROM p)
            INSERT INTO _lbp_hit SELECT bt_id, acc_trans_id, '{$runde}' FROM q WHERE a = 1 AND b = 1 {$nurGleicherTag}
        SQL);
    }

    // Forderungsbein je Zahlungszeile: gleiche Rechnung, gleicher Tag,
    // Gegenbetrag, Kontrollkonto (link-Token 'AR'), noch unverknüpft — bei
    // mehreren das nächstgelegene. Zwei Zahlungszeilen dürfen sich kein
    // Forderungsbein teilen.
    $db->execute(<<<'SQL'
        CREATE TEMP TABLE _lbp_leg ON COMMIT DROP AS
        SELECT h.bt_id, h.acc_trans_id, h.runde, l.ar_id, g.acc_trans_id AS gegen_id
        FROM _lbp_hit h
        JOIN _lbp_line l USING (acc_trans_id)
        LEFT JOIN LATERAL (
            SELECT a.acc_trans_id
            FROM acc_trans a
            JOIN chart c ON c.id = a.chart_id AND c.link ~ '(^|:)AR($|:)'
            WHERE a.trans_id = l.ar_id
              AND a.transdate = l.transdate
              AND a.amount = l.betrag
              AND NOT EXISTS (SELECT 1 FROM bank_transaction_acc_trans m WHERE m.acc_trans_id = a.acc_trans_id)
            ORDER BY abs(a.acc_trans_id - l.acc_trans_id)
            LIMIT 1
        ) g ON TRUE
    SQL);
    $db->execute(<<<'SQL'
        DELETE FROM _lbp_leg x
        WHERE x.bt_id IN (
            SELECT bt_id FROM _lbp_leg
            WHERE gegen_id IS NULL
               OR gegen_id IN (SELECT gegen_id FROM _lbp_leg GROUP BY gegen_id HAVING count(*) > 1)
        )
    SQL);

    // ── Bericht ──
    $rows = $db->getAll(<<<'SQL'
        SELECT g.runde, u.id AS bt_id, u.transdate AS ud, u.amount, u.remote_name, u.purpose,
               l.transdate AS ld, l.betrag, l.invnumber, l.kunde
        FROM _lbp_leg g
        JOIN _lbp_bt u ON u.id = g.bt_id
        JOIN _lbp_line l USING (acc_trans_id)
        ORDER BY u.transdate, u.id, l.invnumber
    SQL);
    $sum = $db->getOne(<<<'SQL'
        SELECT (SELECT count(*) FROM _lbp_bt)                                  AS offen,
               (SELECT count(*) FROM _lbp_line)                                AS zeilen,
               (SELECT count(DISTINCT bt_id) FROM _lbp_leg)                    AS umsaetze,
               (SELECT count(*) FROM _lbp_leg)                                 AS verknuepft,
               (SELECT count(DISTINCT bt_id) FROM _lbp_hit) - (SELECT count(DISTINCT bt_id) FROM _lbp_leg) AS ohne_gegenbein
    SQL);

    $mode = $commit ? "COMMIT (schreibt)" : "DRY-RUN (keine Änderung)";
    echo "DB: {$dbname} · Modus: {$mode}\n";
    echo "Offene Bankumsätze: {$sum['offen']} · unverknüpfte Zahlungszeilen (Ausgangsrechnungen): {$sum['zeilen']}\n";
    echo str_repeat('─', 110) . "\n";
    $kuerzen = fn($s, $n) => mb_strimwidth(preg_replace('/\s+/', ' ', (string)$s), 0, $n, '…');
    foreach ($rows as $r) {
        printf("  %s  Umsatz #%-5d %s %10s  %-24s ← Rg %-8s %s %10s  %s\n",
            $r['runde'], $r['bt_id'], $r['ud'], number_format((float)$r['amount'], 2, ',', '.'),
            $kuerzen($r['remote_name'], 24), $r['invnumber'], $r['ld'],
            number_format((float)$r['betrag'], 2, ',', '.'), $kuerzen($r['kunde'], 28));
    }
    echo str_repeat('─', 110) . "\n";
    echo "Zuordenbar: {$sum['umsaetze']} Bankumsätze ↔ {$sum['verknuepft']} Zahlungszeilen";
    if (intval($sum['ohne_gegenbein']) > 0) echo " · {$sum['ohne_gegenbein']} übersprungen (Forderungsbein nicht eindeutig)";
    echo "\n";

    if (!$commit) {
        $db->rollBack();
        echo "Hinweis: DRY-RUN — nichts geschrieben. Mit --commit tatsächlich verknüpfen.\n";
        exit(0);
    }

    // ── Schreiben: exakt der Zustand, den das Bankmodul nach einer Buchung hinterlässt ──
    $db->execute(<<<'SQL'
        INSERT INTO bank_transaction_acc_trans (bank_transaction_id, acc_trans_id, ar_id)
        SELECT bt_id, gegen_id, ar_id FROM _lbp_leg
        UNION ALL
        SELECT bt_id, acc_trans_id, ar_id FROM _lbp_leg
    SQL);
    $db->execute("DELETE FROM bank_transaction_matches WHERE bank_transaction_id IN (SELECT bt_id FROM _lbp_leg)");
    $db->execute("UPDATE bank_transactions SET cleared = true WHERE id IN (SELECT bt_id FROM _lbp_leg)");
    $db->execute(<<<'SQL'
        INSERT INTO bank_transactions_ext (bank_transaction_id, match_status)
        SELECT DISTINCT bt_id, 'booked' FROM _lbp_leg
        ON CONFLICT (bank_transaction_id) DO UPDATE SET match_status = EXCLUDED.match_status
    SQL);
    $db->commit();
    echo "Geschrieben: {$sum['umsaetze']} Bankumsätze als gebucht markiert und verknüpft.\n";
} catch (\Throwable $e) {
    $db->rollBack();
    fwrite(STDERR, "FEHLER (nichts geschrieben): " . $e->getMessage() . "\n");
    exit(1);
}
