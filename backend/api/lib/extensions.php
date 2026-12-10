<?php
// backend/api/lib/extensions.php

/**
 * Prüft welche der beiden Herkunftstabellen in dieser Datenbank vorhanden sind
 *
 * Bewusst ohne Zwischenspeicher und immer gegen die übergebene Verbindung:
 * updateAllDatabases() arbeitet in einem Durchlauf nacheinander mit mehreren
 * Mandanten-Datenbanken, die unterschiedlich weit migriert sein können.
 *
 * Dass beide fehlen, ist kein theoretischer Fall: eine frisch angelegte
 * Mandanten-Datenbank hat vor dem ersten Schema-Update auch kein
 * defaults_oserp (siehe Logmeldung "relation defaults_oserp does not exist").
 *
 * @param object $db Datenbankverbindung
 * @return array{extensions: bool, defaults: bool}
 */
function extensionSourceTables($db): array {
    $row = $db->getOne(
        "SELECT to_regclass('public.extensions_oserp') AS ext,
                to_regclass('public.defaults_oserp')   AS def",
        []
    );
    return [
        'extensions' => !empty($row['ext']),
        'defaults'   => !empty($row['def']),
    ];
}

/**
 * Prüft ob die Tabelle extensions_oserp in dieser Datenbank vorhanden ist
 *
 * @param object $db Datenbankverbindung
 * @return bool
 */
function hasExtensionsTable($db): bool {
    return extensionSourceTables($db)['extensions'];
}

/**
 * Liefert den SQL-Ausdruck, der die aktiven Erweiterungen liest
 *
 * Übergangslösung für den Rollout: Solange extensions_oserp auf einem Mandanten
 * noch fehlt, wird der alte Einzelwert aus defaults_oserp gelesen. Der Tabellenname
 * darf in der Abfrage gar nicht auftauchen, wenn es die Tabelle nicht gibt — sonst
 * scheitert bereits das Parsen, nicht erst die Ausführung.
 *
 * Kann entfernt werden, sobald alle Mandanten das Schema-Update hatten.
 *
 * @param object $db Datenbankverbindung
 * @param bool $asJson true: json_agg-Ausdruck zum Einsetzen in die Session-Abfragen,
 *                     false: vollständiges SELECT mit Spalte "extension"
 * @return string SQL-Teilausdruck
 */
function extensionsSelectSql($db, bool $asJson = false): string {
    $sources = extensionSourceTables($db);

    if ($sources['extensions']) {
        return $asJson
            ? "(SELECT COALESCE(json_agg(extension ORDER BY extension), '[]'::json)
                FROM extensions_oserp WHERE active)"
            : 'SELECT extension FROM extensions_oserp WHERE active ORDER BY extension';
    }

    if ($sources['defaults']) {
        return $asJson
            ? "(SELECT COALESCE(json_agg(trim(value)), '[]'::json)
                FROM defaults_oserp
                WHERE key = 'features' AND trim(COALESCE(value, '')) <> '')"
            : "SELECT trim(value) AS extension FROM defaults_oserp
               WHERE key = 'features' AND trim(COALESCE(value, '')) <> ''";
    }

    // Datenbank noch vor dem ersten Schema-Update: keine Erweiterungen,
    // aber auch kein Fehler — die Anmeldung muss durchlaufen
    return $asJson ? "'[]'::json" : 'SELECT NULL::text AS extension WHERE false';
}

/**
 * Liefert die Namen aller aktiven Erweiterungen
 *
 * Erweiterungen sind eigenständige Module (LxCars und künftige). Der Name
 * entspricht dem Verzeichnis unter backend/upstall/, backend/api/ und
 * src/features/. Mehrere Erweiterungen können gleichzeitig aktiv sein.
 *
 * @param object $db Company-Datenbankverbindung
 * @return string[] Namen der aktiven Erweiterungen, alphabetisch sortiert
 */
function getActiveExtensions($db): array {
    $rows = $db->getAll(extensionsSelectSql($db), []);
    return array_column($rows ?: [], 'extension');
}

/**
 * Prüft ob eine bestimmte Erweiterung aktiv ist
 *
 * Exakter Vergleich — kein str_contains, damit sich Namen mit gemeinsamem
 * Wortbestandteil nicht gegenseitig treffen.
 *
 * @param object $db Company-Datenbankverbindung
 * @param string $extension Name der Erweiterung
 * @return bool
 */
function isExtensionActive($db, string $extension): bool {
    return in_array($extension, getActiveExtensions($db), true);
}

/**
 * Liefert je Erweiterung die Erweiterungen, mit denen sie nicht gleichzeitig aktiv sein darf
 *
 * Die Unverträglichkeit steht deklarativ in der extension.json der Erweiterung
 * (Schlüssel "conflicts", Liste von Erweiterungsnamen) — nicht im Code. Die
 * Beziehung gilt in beide Richtungen, auch wenn sie nur auf einer Seite
 * eingetragen ist: schliesst A die Erweiterung B aus, schliesst B auch A aus.
 *
 * @return array<string, string[]> Name der Erweiterung => Namen der unverträglichen Erweiterungen
 */
function extensionConflicts(): array {
    $map = [];
    foreach (glob(dirname(__DIR__, 2).'/upstall/*/extension.json') ?: [] as $file) {
        $meta = json_decode(file_get_contents($file), true);
        $dir  = basename(dirname($file));
        if (!is_array($meta) || ($meta['name'] ?? '') !== $dir) continue;

        foreach ((array)($meta['conflicts'] ?? []) as $other) {
            if (!is_string($other) || !preg_match('/^[a-zA-Z0-9_-]+$/', $other) || $other === $dir) continue;
            $map[$dir][]   = $other;
            $map[$other][] = $dir;
        }
    }
    return array_map(fn($names) => array_values(array_unique($names)), $map);
}

/**
 * Sucht in einer Menge von Erweiterungen das erste Paar, das sich gegenseitig ausschliesst
 *
 * @param string[] $names Namen der Erweiterungen, die gleichzeitig aktiv sein sollen
 * @return string[]|null Die beiden unverträglichen Namen oder null, wenn die Menge verträglich ist
 */
function findExtensionConflict(array $names): ?array {
    $conflicts = extensionConflicts();
    foreach ($names as $name) {
        foreach ($conflicts[$name] ?? [] as $other) {
            if (in_array($other, $names, true)) return [$name, $other];
        }
    }
    return null;
}

/**
 * Liefert den SQL-Ausdruck, der die eingeschalteten Webseiten des Kundenportals zählt
 *
 * Für die Sitzungsabfragen (company_config.portal_websites): die Kundenakte
 * zeigt den Reiter „Kundenkonto“ nur, wenn mindestens eine Webseite
 * eingeschaltet ist (Firmenkonfiguration → Funktionen → Kundenportal). Vor dem
 * ersten Schema-Update fehlt website_oserp — der Name darf dann nicht in der
 * Abfrage stehen, sonst scheitert schon das Parsen.
 *
 * @param object $db Company-Datenbankverbindung
 * @return string SQL-Teilausdruck (Zahl)
 */
function portalWebsitesSelectSql($db): string {
    $row = $db->getOne("SELECT to_regclass('public.website_oserp') AS w", []);
    return empty($row['w']) ? '0' : '(SELECT COUNT(*) FROM website_oserp WHERE active)';
}
