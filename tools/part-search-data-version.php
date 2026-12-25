#!/usr/bin/env php
<?php
/**
 * Online-Teilesuche: Stand der mitgelieferten Daten stempeln
 *
 * Die Erkennungsmuster (part_search_hints_lxcars.csv) und die Vorlagen für
 * offizielle Schnittstellen (part_search_presets_lxcars.csv) spielt das Update
 * nur in leere Tabellen ein. Damit Änderungen bei jedem Update ankommen, trägt
 * jede Zeile den Stand ihrer Datei in der Spalte „version“, und das Schema leert
 * die Tabelle, sobald ihr Stand nicht mehr passt:
 *
 *   DELETE FROM part_search_hints_lxcars WHERE version IS DISTINCT FROM '<Stand>';
 *
 * Der Stand ist eine Prüfsumme über den Inhalt der Datei (ohne die Spalte
 * selbst). Dieses Werkzeug rechnet ihn aus und trägt ihn in der CSV und im
 * Schema ein.
 *
 *   php tools/part-search-data-version.php           nach jeder Änderung an einer der beiden Dateien
 *   php tools/part-search-data-version.php --check   prüft nur; endet mit 1, wenn ein Stand fehlt oder nicht passt
 */

$base   = dirname(__DIR__).'/backend/upstall/lxcars';
$schema = $base.'/company_schema.sql';
$tables = ['part_search_hints_lxcars', 'part_search_presets_lxcars'];
$check  = in_array('--check', $argv, true);
$sql    = file_get_contents($schema);
$failed = false;

/** Zerlegt den Text in Datensätze; ein Zeilenumbruch in Anführungszeichen gehört zum Feld */
function csvRecords(string $text): array {
    $records = [];
    $record  = '';
    foreach (explode("\n", rtrim(str_replace("\r\n", "\n", $text), "\n")) as $line) {
        $record = $record === '' ? $line : $record."\n".$line;
        if (substr_count($record, '"') % 2 === 0) {
            $records[] = $record;
            $record = '';
        }
    }
    if ($record !== '') $records[] = $record;
    return $records;
}

foreach ($tables as $table) {
    $file    = "$base/company_data/$table.csv";
    $records = csvRecords(file_get_contents($file));
    $stamped = str_ends_with($records[0], ',version');

    // Inhalt ohne die Spalte „version“
    $plain = [];
    foreach ($records as $i => $record) {
        if (!$stamped) {
            $plain[] = $record;
        } elseif ($i === 0) {
            $plain[] = substr($record, 0, -strlen(',version'));
        } elseif (preg_match('/^(.*),([0-9a-f]{12})?$/s', $record, $m)) {
            $plain[] = $m[1];
        } else {
            fwrite(STDERR, "$table.csv, Zeile ".($i + 1).": die letzte Spalte ist kein Stand\n");
            exit(1);
        }
    }
    $version = substr(sha1(implode("\n", $plain)), 0, 12);
    $wanted  = [];
    foreach ($plain as $i => $record) $wanted[] = $record.','.($i === 0 ? 'version' : $version);
    $content = implode("\n", $wanted)."\n";

    // Das Update liest mit fgetcsv() und dessen Vorgaben: jede Zeile muss dieselbe Zahl an Spalten ergeben,
    // und ein Rückstrich vor einem Anführungszeichen darf die Felder nicht verschieben
    $rows = [];
    foreach ([['\\'], ['']] as $mode => [$escape]) {
        $handle = fopen('php://memory', 'w+');
        fwrite($handle, $content);
        rewind($handle);
        while (($row = fgetcsv($handle, null, ',', '"', $escape)) !== false) $rows[$mode][] = $row;
        fclose($handle);
    }
    $columns = count($rows[0][0]);
    foreach ($rows[0] as $i => $row) {
        if (count($row) !== $columns || $row !== $rows[1][$i]) {
            fwrite(STDERR, "$table.csv, Zeile ".($i + 1).": lässt sich nicht eindeutig lesen (Spaltenzahl oder Rückstrich vor Anführungszeichen)\n");
            exit(1);
        }
    }

    $statement = '/^(DELETE FROM '.$table." WHERE version IS DISTINCT FROM ')([^']*)(';)\$/m";
    if (preg_match_all($statement, $sql, $found) !== 1) {
        fwrite(STDERR, "company_schema.sql: die Zeile „DELETE FROM $table WHERE version IS DISTINCT FROM '…';“ fehlt oder steht mehrfach da\n");
        exit(1);
    }
    $inFile   = $content === file_get_contents($file);
    $inSchema = $found[2][0] === $version;
    if ($check) {
        if (!$inFile)   { $failed = true; echo "$table.csv: Stand fehlt oder passt nicht zum Inhalt (erwartet $version)\n"; }
        if (!$inSchema) { $failed = true; echo "company_schema.sql: Stand von $table ist {$found[2][0]}, erwartet $version\n"; }
        if ($inFile && $inSchema) echo "$table: $version, ".(count($plain) - 1)." Zeilen\n";
        continue;
    }
    if (!$inFile) file_put_contents($file, $content);
    $sql = preg_replace($statement, '${1}'.$version.'${3}', $sql);
    echo "$table: $version, ".(count($plain) - 1).' Zeilen'.($inFile && $inSchema ? '' : ' (eingetragen)')."\n";
}

if ($check) exit($failed ? 1 : 0);
if ($sql !== file_get_contents($schema)) file_put_contents($schema, $sql);
