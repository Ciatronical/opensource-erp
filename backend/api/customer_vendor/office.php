<?php
// backend/api/customer_vendor/office.php
//
// Office-Dokumente aus dem Dateimanager im Browser bearbeiten (Collabora Online).
// Diese Funktionen laufen mit Sitzung über api.call.php; das eigentliche Holen
// und Speichern der Datei macht Collabora über backend/webhook/wopi.php.
// Grundlagen und Ablauf: backend/api/lib/office.php.

require_once __DIR__.'/../lib/office.php';

// =========================================================================
// Hilfsfunktionen (keine API-Endpoints)
// =========================================================================

/**
 * Adresse, unter der der Benutzer die Oberfläche gerade erreicht (Protokoll + Rechnername).
 */
function officeRequestOrigin(): string {
    $host = (string) ($_SERVER['HTTP_HOST'] ?? '');
    if (!preg_match('/^[a-zA-Z0-9.\-]+(:\d+)?$/', $host)) return '';
    $https = (!empty($_SERVER['HTTPS']) && $_SERVER['HTTPS'] !== 'off')
        || strtolower((string) ($_SERVER['HTTP_X_FORWARDED_PROTO'] ?? '')) === 'https';
    return ($https ? 'https://' : 'http://') . $host;
}

/**
 * Alles, was die Office-Funktionen aus der Firmen-DB brauchen — in einer Abfrage:
 * Mandanten-DB, Anzeigename des Benutzers und die Editor-Einstellungen.
 *
 * Fehlende Einstellungen werden aufgefüllt: Collabora am selben Rechner auf dem
 * Standard-Port, Browser und Collabora erreichen beides unter der Adresse, die
 * der Benutzer gerade verwendet (Collabora hinter demselben Apache).
 *
 * @return array dbname, user_name, server_url, public_url, wopi_url, new_extensions
 */
function officeContext(string $login): array {
    $db = DbhCompany::begin();
    // Firmen-DBs ohne eingespielte Erweiterungen kennen defaults_oserp nicht — die
    // Abfrage darf die Tabelle dann nicht nennen (es gelten die Standardwerte).
    $configSql = existingTables($db, ['defaults_oserp'])
        ? "(SELECT json_object_agg(key, value) FROM defaults_oserp
             WHERE key IN ('office_server_url', 'office_public_url', 'office_wopi_url', 'office_new_extensions', 'office_free_formats', 'editor_builtin_first'))"
        : "NULL::json";
    $row = $db->getOne(
        "SELECT current_database() AS dbname,
                (SELECT name FROM employee WHERE login = :login LIMIT 1) AS user_name,
                $configSql AS config",
        [':login' => $login]
    );
    $config = json_decode((string) ($row['config'] ?? ''), true) ?: [];
    $setting = fn(string $key) => trim((string) ($config[$key] ?? ''));
    // Nie gespeicherter Schalter: $default (wie `default` in crmDefaultsConfig.js); ausgeschaltet steht '0' in der DB
    $switch = fn(string $key, bool $default = false) => $setting($key) === ''
        ? $default
        : in_array(strtolower($setting($key)), ['1', 't', 'true', 'on', 'yes'], true);
    $origin = officeRequestOrigin();
    // Ohne eigene Liste entscheidet der Schalter „Freie Dateiformate": ODT/ODS/ODP statt DOCX/XLSX/PPTX
    $defaultNew = $switch('office_free_formats', true) ? OFFICE_FREE_NEW_EXTENSIONS : OFFICE_DEFAULT_NEW_EXTENSIONS;

    return [
        'dbname' => (string) $row['dbname'],
        'user_name' => trim((string) ($row['user_name'] ?? '')) ?: $login,
        'origin' => $origin,
        'server_url' => officeCleanUrl($setting('office_server_url')) ?: OFFICE_DEFAULT_SERVER_URL,
        'public_url' => officeCleanUrl($setting('office_public_url')) ?: $origin,
        'wopi_url' => officeCleanUrl($setting('office_wopi_url')) ?: $origin,
        'new_extensions' => array_values(array_filter(array_map(
            fn($ext) => strtolower(trim($ext, " .\t")),
            explode(',', $setting('office_new_extensions') ?: $defaultNew)
        ))),
        // Eingebaute Editoren (backend/api/customer_vendor/editor.php) auch dann zuerst, wenn Collabora läuft
        'builtin_first' => $switch('editor_builtin_first'),
    ];
}

/**
 * Editor-Adresse und Zugriffsschlüssel für eine Datei zusammenstellen.
 *
 * @param array $ctx      Ergebnis von officeContext()
 * @param array $editor   Eintrag der Dateiendung aus officeDiscovery()
 * @param string $absPath Datei (Zugriff bereits geprüft)
 * @param string $userId  Benutzer-ID der Sitzung
 * @param string $lang    Sprache der Oberfläche
 * @return array|null Angaben für das Frontend, oder null wenn die Datei außerhalb des Mandanten liegt
 */
function officeBuildSession(array $ctx, array $editor, string $absPath, string $userId, string $lang): ?array {
    $relPath = officeRelPath($ctx['dbname'], $absPath);
    if ($relPath === null) return null;

    $canWrite = $editor['edit'] && is_writable($absPath);
    try {
        $access = officeTokenCreate([
            'db' => $ctx['dbname'],
            'path' => $relPath,
            'uid' => $userId,
            'name' => $ctx['user_name'],
            'write' => $canWrite,
            'origin' => $ctx['origin'],
        ]);
    } catch (RuntimeException $e) {
        // Signier-Geheimnis lässt sich nicht anlegen (Schreibrechte)
        error_log('officeBuildSession: ' . $e->getMessage());
        throw new ApiError('OFFICE_NOT_AVAILABLE', 'Der Office-Editor ist nicht eingerichtet (Schreibrechte im Datenverzeichnis prüfen)');
    }

    $wopiSrc = $ctx['wopi_url'] . '/webhook/wopi.php/files/' . officeFileId($ctx['dbname'], $relPath);
    $separator = str_ends_with($editor['path'], '?') || str_ends_with($editor['path'], '&') ? '' : '&';
    $url = $ctx['public_url'] . $editor['path'] . $separator
        . 'WOPISrc=' . rawurlencode($wopiSrc)
        . '&lang=' . rawurlencode($lang);

    return [
        'url' => $url,
        'access_token' => $access['token'],
        // Collabora erwartet die Ablaufzeit in Millisekunden
        'access_token_ttl' => $access['expires'] * 1000,
        'name' => basename($absPath),
        'can_write' => $canWrite,
        // Der Editor meldet sich per postMessage von dieser Adresse
        'editor_origin' => preg_replace('#^(https?://[^/]+).*$#i', '$1', $ctx['public_url']),
    ];
}

/**
 * Leere Vorlage für ein neues Dokument dieser Endung (backend/templates-default/office).
 *
 * Eine echte leere Datei statt null Byte: schließt der Benutzer den Editor,
 * ohne etwas zu schreiben, bleibt ein gültiges Dokument liegen, das auch Word
 * und der Mail-Anhang öffnen — und Seitenformat (A4) und Sprache stehen fest.
 *
 * @return string|null Pfad der Vorlage, oder null wenn es für die Endung keine gibt
 */
function officeBlankTemplate(string $ext): ?string {
    if (!preg_match('/^[a-z0-9]+$/', $ext)) return null;
    $file = __DIR__ . '/../../templates-default/office/leer.' . $ext;
    return is_file($file) ? $file : null;
}

/** Sprache der Oberfläche aus dem Request (nur de, en-GB, … — sonst Deutsch) */
function officeLang($data): string {
    $lang = (string) ($data['lang'] ?? '');
    return preg_match('/^[a-z]{2,3}(-[A-Za-z]{2,4})?$/', $lang) ? $lang : 'de';
}

// =========================================================================
// API-Endpoints
// =========================================================================

/**
 * Office-Editor: ist einer erreichbar, und welche Dateitypen kann er?
 *
 * Die Liste kommt vom Editor selbst (WOPI-Discovery), nicht aus dem Code —
 * neue Formate nach einem Collabora-Update erscheinen von allein.
 *
 * @testdata {"action": "officeInfo"}
 */
function officeInfo($data) {
    $auth = DbhAuth::begin();
    $auth->fetchSessionData();
    $ctx = officeContext((string) $auth->getLogin());
    $discovery = officeDiscovery($ctx['server_url']);

    // Gilt auch ohne Collabora: Einstellungen für die eingebauten Editoren
    $builtin = ['builtin_first' => $ctx['builtin_first'], 'new_extensions' => $ctx['new_extensions']];

    if ($discovery === null) {
        resultInfo(true, '', ['enabled' => false, 'extensions' => new stdClass(), 'new_types' => []] + $builtin);
        return;
    }

    // Bearbeitbare Endungen → Anwendung (writer, calc, impress, draw)
    $extensions = [];
    foreach ($discovery as $ext => $editor) {
        if ($editor['edit']) $extensions[$ext] = $editor['app'];
    }

    // „Neues Dokument": die konfigurierten Endungen, soweit der Editor sie neu anlegen kann
    $newTypes = [];
    foreach ($ctx['new_extensions'] as $ext) {
        if (!empty($discovery[$ext]['new'])) {
            $newTypes[] = ['ext' => $ext, 'app' => $discovery[$ext]['app']];
        }
    }

    resultInfo(true, '', [
        'enabled' => true,
        'extensions' => $extensions ?: new stdClass(),
        'new_types' => $newTypes,
    ] + $builtin);
}

/**
 * Office-Editor: Datei zum Bearbeiten öffnen
 *
 * Liefert die Editor-Adresse und einen Zugriffsschlüssel für genau diese Datei.
 *
 * @param int $data['cv_id'] Kunden-/Lieferanten-ID (oder c_id für ein Fahrzeug)
 * @param string $data['src'] 'C' oder 'V'
 * @param string $data['path'] Dateipfad
 * @param string $data['lang'] Sprache der Oberfläche (z.B. 'de')
 * @testdata {"action": "officeOpen", "cv_id": 1121, "src": "C", "path": "Angebot.docx", "lang": "de"}
 */
function officeOpen($data) {
    $auth = DbhAuth::begin();
    $auth->fetchSessionData();

    $rootDir = vfResolveRootDir($data);
    if ($rootDir === null) { resultInfo(false, 'cv_id or c_id required'); return; }
    $path = vfSanitizePath($data['path'] ?? '');
    $absPath = vfGetAbsPath($rootDir, $path);

    if ($path === '' || !is_file($absPath) || !vfValidateAccess($rootDir, $absPath)) {
        resultInfo(false, 'OFFICE_FILE_NOT_FOUND', 'Datei nicht gefunden');
        return;
    }

    $ctx = officeContext((string) $auth->getLogin());
    $discovery = officeDiscovery($ctx['server_url']);
    if ($discovery === null) {
        resultInfo(false, 'OFFICE_NOT_AVAILABLE', 'Der Office-Editor ist nicht erreichbar');
        return;
    }

    $ext = strtolower(pathinfo($absPath, PATHINFO_EXTENSION));
    if (!isset($discovery[$ext])) {
        resultInfo(false, 'OFFICE_TYPE_NOT_SUPPORTED', 'Dieser Dateityp kann nicht im Office-Editor geöffnet werden');
        return;
    }

    $session = officeBuildSession($ctx, $discovery[$ext], $absPath, (string) $auth->getUserId(), officeLang($data));
    if ($session === null) {
        resultInfo(false, 'OFFICE_FILE_NOT_FOUND', 'Datei nicht gefunden');
        return;
    }
    resultInfo(true, '', $session);
}

/**
 * Office-Editor: neues leeres Dokument anlegen und zum Bearbeiten öffnen
 *
 * Kopiert die leere Vorlage des Typs. Gibt es für die Endung keine, entsteht
 * eine Datei mit null Byte — der Editor macht daraus beim Öffnen ein neues
 * Dokument des passenden Typs. Ein vorhandener Name wird nie überschrieben
 * („Name (2).docx").
 *
 * @param int $data['cv_id'] Kunden-/Lieferanten-ID (oder c_id für ein Fahrzeug)
 * @param string $data['src'] 'C' oder 'V'
 * @param string $data['path'] Zielverzeichnis
 * @param string $data['name'] Dateiname ohne Endung
 * @param string $data['ext'] Dateiendung (eine der konfigurierten, z.B. 'docx')
 * @param string $data['lang'] Sprache der Oberfläche (z.B. 'de')
 * @testdata {"action": "officeCreate", "cv_id": 1121, "src": "C", "path": "", "name": "Neues Textdokument", "ext": "docx", "lang": "de"}
 */
function officeCreate($data) {
    $auth = DbhAuth::begin();
    $auth->fetchSessionData();

    $rootDir = vfResolveRootDir($data);
    if ($rootDir === null) { resultInfo(false, 'cv_id or c_id required'); return; }
    $path = vfSanitizePath($data['path'] ?? '');
    $targetDir = vfGetAbsPath($rootDir, $path);

    if (!is_dir($targetDir) || !vfValidateAccess($rootDir, $targetDir)) {
        resultInfo(false, 'Access denied');
        return;
    }
    if (!is_writable($targetDir)) {
        resultInfo(false, 'Keine Schreibrechte im Zielordner – bitte Dateirechte prüfen (Ordner: ' . basename($targetDir) . ')');
        return;
    }

    $ctx = officeContext((string) $auth->getLogin());
    $discovery = officeDiscovery($ctx['server_url']);
    if ($discovery === null) {
        resultInfo(false, 'OFFICE_NOT_AVAILABLE', 'Der Office-Editor ist nicht erreichbar');
        return;
    }

    $ext = strtolower((string) ($data['ext'] ?? ''));
    if (!in_array($ext, $ctx['new_extensions'], true) || empty($discovery[$ext]['new'])) {
        resultInfo(false, 'OFFICE_TYPE_NOT_SUPPORTED', 'Dieser Dateityp kann nicht neu angelegt werden');
        return;
    }

    $name = trim((string) ($data['name'] ?? ''), " .\t\n");
    if ($name === '') {
        resultInfo(false, 'File name required');
        return;
    }
    // Vor dem Anlegen sicherstellen, dass ein Zugriffsschlüssel ausgestellt werden
    // kann — sonst bliebe bei jedem Versuch ein weiteres leeres Dokument liegen.
    try {
        officeSecret();
    } catch (RuntimeException $e) {
        error_log('officeCreate: ' . $e->getMessage());
        resultInfo(false, 'OFFICE_NOT_AVAILABLE', 'Der Office-Editor ist nicht eingerichtet (Schreibrechte im Datenverzeichnis prüfen)');
        return;
    }

    // fmUniqueName belegt den Namen bereits als leere Datei; die Vorlage kommt darüber
    $filename = fmUniqueName($targetDir, fmSafeUploadName($name . '.' . $ext));
    $absPath = $targetDir . '/' . $filename;
    $template = officeBlankTemplate($ext);
    $created = $template !== null ? @copy($template, $absPath) : (is_file($absPath) || file_put_contents($absPath, '') !== false);
    if (!$created) {
        if (is_file($absPath) && filesize($absPath) === 0) {
            @unlink($absPath);
        }
        resultInfo(false, 'Datei konnte nicht angelegt werden');
        return;
    }
    $cfg = fmGetDirConfig();
    if ($cfg['group'] !== '') {
        @chgrp($absPath, $cfg['group']);
    }
    @chmod($absPath, 0664);

    $session = officeBuildSession($ctx, $discovery[$ext], $absPath, (string) $auth->getUserId(), officeLang($data));
    if ($session === null) {
        @unlink($absPath);
        resultInfo(false, 'OFFICE_FILE_NOT_FOUND', 'Datei nicht gefunden');
        return;
    }
    resultInfo(true, '', $session);
}
