<?php
// backend/api/lib/bank_balance.php

/**
 * SQL-Ausdruck für den Kontostand eines Bankkontos zum Ende eines Tages
 *
 * Die eine Stelle, an der feststeht, wie Startsaldo und Startdatum eines
 * Bankkontos in den Kontostand eingehen — Kontenübersicht, Monatsansicht,
 * Kontoauszug, Statistik, Warnungen, Prognosen und das Buchhaltungs-Cockpit
 * rechnen alle hiermit.
 *
 * Der Startsaldo (reconciliation_starting_balance) ist der Kontostand am ENDE
 * des Startdatums (reconciliation_starting_date), also der Endsaldo des
 * Kontoauszugs von diesem Tag: Buchungen des Startdatums sind darin schon
 * enthalten. So rechnet auch der Kontenabgleich von k9o (transdate > Startdatum).
 *
 *   Stichtag ab Startdatum:  Startsaldo + Umsätze nach dem Startdatum bis zum Stichtag
 *   Stichtag vor Startdatum: Startsaldo − Umsätze nach dem Stichtag bis zum Startdatum
 *
 * Ohne Startdatum gilt der Startsaldo vor dem ersten Umsatz.
 *
 * Der Ausdruck ist eine skalare Unterabfrage; die äußere Abfrage muss die
 * Tabelle bank_accounts unter dem Alias $konto führen. Der Stichtag steht im
 * Ausdruck nur einmal, ein Platzhalter muss also nicht mehrfach gebunden werden.
 *
 * @param string $stichtag SQL-Ausdruck vom Typ date: Kontostand zum Ende dieses
 *                         Tages. 'NULL::date' = alle Umsätze, '-infinity' = vor
 *                         dem ersten Umsatz. Nur Platzhalter oder Spalten, nie Daten.
 * @param string $konto    Alias von bank_accounts in der äußeren Abfrage
 * @return string
 */
function bankBalanceSql(string $stichtag = 'NULL::date', string $konto = 'ba'): string {
    return <<<SQL
        (SELECT COALESCE({$konto}.reconciliation_starting_balance, 0)
                + COALESCE(SUM(bbs.amount) FILTER (
                      WHERE ({$konto}.reconciliation_starting_date IS NULL
                             OR bbs.transdate > {$konto}.reconciliation_starting_date)
                        AND (bbs_tag.stichtag IS NULL OR bbs.transdate <= bbs_tag.stichtag)), 0)
                - COALESCE(SUM(bbs.amount) FILTER (
                      WHERE bbs.transdate <= {$konto}.reconciliation_starting_date
                        AND bbs.transdate > bbs_tag.stichtag), 0)
           FROM (SELECT ({$stichtag})::date AS stichtag) bbs_tag
           LEFT JOIN bank_transactions bbs ON bbs.local_bank_account_id = {$konto}.id)
    SQL;
}
