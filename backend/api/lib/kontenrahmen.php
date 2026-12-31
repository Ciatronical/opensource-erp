<?php
// backend/api/lib/kontenrahmen.php
//
// Erkennung von Kassenkonten anhand des Kontenrahmens.
//
// Welcher Kontenrahmen gilt, steht in defaults.coa („Germany-DATEV-SKR03EU"
// bzw. „…SKR04EU") — dieselbe Spalte, aus der auch der DATEV-Export seine
// Kontenlänge ableitet. Vorher stand hier eine feste Liste beider Nummern, was
// in jedem Kontenrahmen auch die Nummer des jeweils anderen mitprüfte: 1600 ist
// in SKR03 „Verbindlichkeiten aus Lief.u.Leist.", 1000 in SKR04 „Roh-, Hilfs-
// und Betriebsstoffe". Beide fielen bisher nur zufällig durch die Kategorie-
// und Link-Prüfung.

/**
 * SQL-Bedingung „dieses Konto ist ein Kassenkonto".
 *
 * Gedacht für den WHERE-Teil einer Abfrage über chart. Die Bedingung enthält
 * keine Platzhalter und keine Eingaben von aussen, sie kann also gefahrlos in
 * eine Abfrage eingesetzt werden.
 *
 * Zweiter Zweig: eine Bezeichnung, die „Kasse" enthält. Damit werden Nebenkassen
 * gefunden, die im Standardkontenrahmen keine feste Nummer haben. „Sparkasse"
 * und alles mit „Bank" sind ausgenommen — sonst würde jedes Sparkassenkonto zur
 * Kasse; „Krankenkasse" ebenso (1369 „Forderungen gegenüber Krankenkassen").
 *
 * @param string $alias Tabellen-Alias von chart in der aufrufenden Abfrage
 * @return string SQL-Bedingung, in Klammern gefasst
 */
function kassenkontoBedingung($alias) {
    return "(
        {$alias}.accno IN (
            SELECT unnest(nummern) FROM (
                SELECT CASE
                           WHEN d.coa LIKE '%SKR04%' THEN ARRAY['1600']
                           WHEN d.coa LIKE '%SKR03%' THEN ARRAY['1000']
                           -- Unbekannter oder leerer Kontenrahmen: beide prüfen.
                           -- Das ist das Verhalten von früher und damit der
                           -- Rückfall, der niemandem die Kasse wegnimmt.
                           ELSE ARRAY['1000', '1600']
                       END AS nummern
                FROM defaults d LIMIT 1
            ) r
        )
        OR ({$alias}.description ILIKE '%kasse%'
            AND {$alias}.description NOT ILIKE '%sparkasse%'
            AND {$alias}.description NOT ILIKE '%krankenkasse%'
            AND {$alias}.description NOT ILIKE '%bank%')
    )";
}

/**
 * SQL-Bedingung „dieses Konto ist ein Saldenvortragskonto".
 *
 * Gegenkonto für Eröffnungsbuchungen (Anfangsbestand der Kasse). Erkannt wird
 * es an der Bezeichnung („Saldenvorträge, Sachkonten" usw.) oder daran, dass es
 * in der Firmenkonfiguration als Saldenvortragskonto eingetragen ist
 * (defaults.carry_over_account_chart_id) — so funktioniert es auch mit einem
 * Kontenrahmen, dessen Konten anders heissen.
 *
 * Wie kassenkontoBedingung(): keine Platzhalter, keine Eingaben von aussen.
 *
 * @param string $alias Tabellen-Alias von chart in der aufrufenden Abfrage
 * @return string SQL-Bedingung, in Klammern gefasst
 */
function saldenvortragskontoBedingung($alias) {
    return "(
        {$alias}.description ILIKE '%saldenvortr%'
        OR {$alias}.id = (SELECT d.carry_over_account_chart_id FROM defaults d LIMIT 1)
    )";
}

/**
 * SQL-Ausdruck: Rang eines Saldenvortragskontos als Gegenkonto für den Vortrag
 * eines Sachkontos (kleiner = passender).
 *
 * Für Sachkonten wie die Kasse sieht DATEV in SKR03 und SKR04 das Konto 9000
 * „Saldenvorträge, Sachkonten" vor; 9008/9009 sind die Vorträge der Debitoren
 * und Kreditoren und für einen Kassenbestand falsch. Deshalb steht 9000 vorn,
 * danach ein Konto mit „Sachkonten" in der Bezeichnung, dann das in der
 * Firmenkonfiguration eingetragene Saldenvortragskonto.
 *
 * @param string $alias Tabellen-Alias von chart in der aufrufenden Abfrage
 * @return string SQL-Ausdruck (integer)
 */
function saldenvortragskontoRang($alias) {
    return "(CASE
        WHEN {$alias}.accno = '9000'
             AND EXISTS (SELECT 1 FROM defaults d WHERE d.coa LIKE '%SKR03%' OR d.coa LIKE '%SKR04%') THEN 0
        WHEN {$alias}.description ILIKE '%sachkont%' THEN 1
        WHEN {$alias}.id = (SELECT d.carry_over_account_chart_id FROM defaults d LIMIT 1) THEN 2
        ELSE 3
    END)";
}
