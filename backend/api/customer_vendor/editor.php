<?php
// backend/api/customer_vendor/editor.php
//
// Eingebaute Editoren des Dateimanagers (Text, Tabelle, Präsentation, Bild):
// Speichern mit Versionen. Die Bearbeitung selbst läuft im Browser
// (src/core/lib/office/, src/core/components/filemanager/editor/); geladen wird
// die Datei über das vorhandene vfDownload. Pfad- und Zugriffsprüfung sind die
// des Dateimanagers (vfResolveRootDir, vfSanitizePath, vfValidateAccess).
//
// Versionen: Vor jedem Überschreiben wandert der bisherige Stand nach
// <Datenordner der Firma>/.versionen/<Kennung der Datei>/. Ordner, die mit einem
// Punkt beginnen, zeigt der Dateimanager nicht an. Die Kennung hängt am Pfad:
// wird die Datei umbenannt oder verschoben, beginnt ihre Versionsliste neu.

// =========================================================================
// Hilfsfunktionen (keine API-Endpoints)
// =========================================================================

/** So viele Versionen bleiben je Datei, wenn nichts eingestellt ist */
const EDITOR_VERSIONS_KEEP_DEFAULT = 20;

/**
 * Wie viele Versionen je Datei aufbewahrt werden (defaults_oserp: editor_versions_keep).
 * 0 schaltet das Aufbewahren ab.
 */
function editorVersionsKeep(): int {
    static $keep = null;
    if ($keep !== null) return $keep;
    $keep = EDITOR_VERSIONS_KEEP_DEFAULT;
    try {
        $db = DbhCompany::begin();
        // Firmen-DBs ohne eingespielte Erweiterungen kennen defaults_oserp nicht
        if (existingTables($db, ['defaults_oserp'])) {
            $row = $db->getOne("SELECT value FROM defaults_oserp WHERE key = :key", [':key' => 'editor_versions_keep']);
            $value = trim((string) ($row['value'] ?? ''));
            if ($value !== '' && ctype_digit($value)) $keep = min(500, (int) $value);
        }
    } catch (Throwable $e) {
        // Standardwert verwenden
    }
    return $keep;
}

/**
 * Datei aus der Anfrage auflösen und prüfen.
 *
 * @return array|null ['root' => Wurzelordner, 'path' => bereinigter Pfad, 'abs' => echter Pfad] oder null (Fehler ist gemeldet)
 */
function editorResolveFile($data) {
    $rootDir = vfResolveRootDir($data);
    if ($rootDir === null) { resultInfo(false, 'cv_id or c_id required'); return null; }
    $path = vfSanitizePath($data['path'] ?? '');
    $absPath = vfGetAbsPath($rootDir, $path);
    $real = $path === '' ? false : realpath($absPath);

    if ($real === false || !is_file($real) || !vfValidateAccess($rootDir, $real)) {
        resultInfo(false, 'EDITOR_FILE_NOT_FOUND', 'Datei nicht gefunden');
        return null;
    }
    return ['root' => $rootDir, 'path' => $path, 'abs' => $real];
}

/** Ordner, in dem die Versionen dieser Datei liegen */
function editorVersionDir(string $absPath): string {
    $base = realpath(fmDataDir()) ?: fmDataDir();
    $real = realpath($absPath) ?: $absPath;
    $rel = strncmp($real, $base . '/', strlen($base) + 1) === 0 ? substr($real, strlen($base) + 1) : $real;
    return $base . '/.versionen/' . sha1($rel);
}

/** Gültiger Name einer Versionsdatei? (Zeit, Zufallsteil, Benutzer, Endung) */
function editorVersionIdValid(string $id): bool {
    return (bool) preg_match('/^\d{8}-\d{6}-[0-9a-f]{4}__[A-Za-z0-9._@-]{0,64}(\.[A-Za-z0-9]{1,10})?$/', $id);
}

/**
 * Versionen einer Datei, neueste zuerst.
 *
 * @return array[] id, time (ISO 8601), user, size
 */
function editorListVersions(string $absPath): array {
    $dir = editorVersionDir($absPath);
    if (!is_dir($dir)) return [];
    $versions = [];
    foreach (scandir($dir, SCANDIR_SORT_DESCENDING) as $name) {
        if (!editorVersionIdValid($name) || !is_file($dir . '/' . $name)) continue;
        $time = DateTime::createFromFormat('Ymd-His', substr($name, 0, 15));
        $user = preg_replace('/\.[A-Za-z0-9]{1,10}$/', '', substr($name, 22));
        $versions[] = [
            'id' => $name,
            'time' => $time ? $time->format('c') : '',
            'user' => $user,
            'size' => filesize($dir . '/' . $name),
        ];
    }
    return $versions;
}

/**
 * Den aktuellen Stand der Datei als Version ablegen und alte Versionen ausdünnen.
 * Scheitert das Ablegen, wird trotzdem gespeichert — die Arbeit des Benutzers
 * geht vor; der Aufrufer meldet es.
 *
 * @return bool true, wenn eine Version abgelegt wurde
 */
function editorKeepVersion(string $absPath, string $login): bool {
    $keep = editorVersionsKeep();
    if ($keep <= 0 || !is_file($absPath) || filesize($absPath) === 0) return false;

    $dir = editorVersionDir($absPath);
    if (!is_dir($dir)) {
        fmMkdir($dir);
        if (!is_dir($dir)) return false;
    }
    $ext = strtolower(pathinfo($absPath, PATHINFO_EXTENSION));
    $user = substr(preg_replace('/[^A-Za-z0-9._@-]/', '_', $login), 0, 64);
    // Zeit der letzten Änderung: die Version zeigt, von wann ihr Inhalt stammt
    $name = date('Ymd-His', filemtime($absPath) ?: time()) . '-' . bin2hex(random_bytes(2)) . '__' . $user
        . (preg_match('/^[a-z0-9]{1,10}$/', $ext) ? '.' . $ext : '');
    if (!@copy($absPath, $dir . '/' . $name)) return false;
    @chmod($dir . '/' . $name, 0664);

    $all = array_values(array_filter(
        scandir($dir, SCANDIR_SORT_DESCENDING),
        fn($entry) => editorVersionIdValid($entry) && is_file($dir . '/' . $entry)
    ));
    foreach (array_slice($all, $keep) as $old) {
        @unlink($dir . '/' . $old);
    }
    return true;
}

/**
 * Neuen Inhalt an die Stelle der Datei setzen: erst vollständig daneben
 * schreiben, dann umbenennen — ein abgebrochenes Speichern lässt das Original heil.
 *
 * @param callable $place fn(string $tempPath): bool — legt den neuen Inhalt unter $tempPath ab
 */
function editorReplaceFile(string $absPath, callable $place): bool {
    $dir = dirname($absPath);
    $temp = $dir . '/.' . basename($absPath) . '.' . bin2hex(random_bytes(4)) . '.tmp';
    if (!$place($temp)) {
        @unlink($temp);
        return false;
    }
    // Rechte und Gruppe des Originals behalten
    $perms = @fileperms($absPath);
    @chmod($temp, $perms !== false ? ($perms & 0777) : 0664);
    $group = @filegroup($absPath);
    if ($group !== false) @chgrp($temp, $group);
    if (!@rename($temp, $absPath)) {
        @unlink($temp);
        return false;
    }
    clearstatcache(true, $absPath);
    return true;
}

/** Stand einer Datei für die Antwort: Prüfsumme, Größe, Änderungszeit, Zahl der Versionen */
function editorFileState(string $absPath): array {
    clearstatcache(true, $absPath);
    return [
        'name' => basename($absPath),
        'hash' => sha1_file($absPath),
        'size' => filesize($absPath),
        'mtime' => filemtime($absPath),
        'versions' => count(editorListVersions($absPath)),
    ];
}

// =========================================================================
// API-Endpoints (action-basiert, via api.call.php)
// =========================================================================

/**
 * Editor: bearbeitete Datei speichern (mit Version des bisherigen Stands)
 *
 * Erwartet die Datei als multipart-Feld "file". Stimmt die Prüfsumme des
 * geladenen Stands (base_hash) nicht mehr mit der Datei überein, hat inzwischen
 * jemand anderes gespeichert: Antwort EDITOR_CONFLICT, gespeichert wird erst mit
 * force = 1. Mit as_ext entsteht stattdessen eine Kopie mit dieser Endung im
 * selben Ordner (z.B. BMP als PNG speichern); das Original bleibt unberührt.
 *
 * @param int $data['cv_id'] Kunden-/Lieferanten-ID (oder c_id für ein Fahrzeug)
 * @param string $data['src'] 'C' oder 'V'
 * @param string $data['path'] Dateipfad
 * @param string $data['base_hash'] SHA-1 des Stands, den der Editor geladen hat
 * @param string $data['force'] '1' = auch bei zwischenzeitlicher Änderung speichern
 * @param string $data['as_ext'] Als Kopie mit dieser Endung speichern (optional)
 * @testdata {"action": "editorSave", "cv_id": 1121, "src": "C", "path": "Angebot.docx", "base_hash": ""}
 */
function editorSave($data) {
    $auth = DbhAuth::begin();
    $auth->fetchSessionData();

    $file = editorResolveFile($data);
    if ($file === null) return;
    $absPath = $file['abs'];

    $upload = $_FILES['file'] ?? null;
    if (!$upload || ($upload['error'] ?? UPLOAD_ERR_NO_FILE) !== UPLOAD_ERR_OK || !is_uploaded_file($upload['tmp_name'])) {
        $tooBig = in_array($upload['error'] ?? 0, [UPLOAD_ERR_INI_SIZE, UPLOAD_ERR_FORM_SIZE], true);
        resultInfo(false, 'EDITOR_UPLOAD_FAILED', $tooBig
            ? 'Die Datei überschreitet die maximale Größe des Servers'
            : 'Die Datei ist nicht vollständig angekommen');
        return;
    }
    if (filesize($upload['tmp_name']) === 0) {
        resultInfo(false, 'EDITOR_UPLOAD_FAILED', 'Die Datei ist leer angekommen');
        return;
    }
    if (!is_writable(dirname($absPath))) {
        resultInfo(false, 'EDITOR_NOT_WRITABLE', 'Keine Schreibrechte im Ordner – bitte Dateirechte prüfen (Ordner: ' . basename(dirname($absPath)) . ')');
        return;
    }

    // Als Kopie mit anderer Endung: Original bleibt, vorhandene Namen werden nie überschrieben
    $asExt = strtolower(trim((string) ($data['as_ext'] ?? '')));
    if ($asExt !== '') {
        if (!preg_match('/^[a-z0-9]{1,10}$/', $asExt)) {
            resultInfo(false, 'EDITOR_UPLOAD_FAILED', 'Ungültige Dateiendung');
            return;
        }
        $dir = dirname($absPath);
        $name = fmUniqueName($dir, pathinfo($absPath, PATHINFO_FILENAME) . '.' . $asExt);
        $target = $dir . '/' . $name;
        if (is_link($target) || !move_uploaded_file($upload['tmp_name'], $target)) {
            if (is_file($target) && !is_link($target) && filesize($target) === 0) @unlink($target);
            resultInfo(false, 'EDITOR_NOT_WRITABLE', 'Die Datei konnte nicht gespeichert werden');
            return;
        }
        $cfg = fmGetDirConfig();
        if ($cfg['group'] !== '') @chgrp($target, $cfg['group']);
        @chmod($target, 0664);
        $dirPath = trim(dirname($file['path']), './');
        resultInfo(true, '', editorFileState($target) + [
            'path' => ($dirPath !== '' ? $dirPath . '/' : '') . $name,
            'copy' => true,
            'version_kept' => false,
        ]);
        return;
    }

    if (!is_writable($absPath)) {
        resultInfo(false, 'EDITOR_NOT_WRITABLE', 'Die Datei ist schreibgeschützt');
        return;
    }

    $baseHash = strtolower(trim((string) ($data['base_hash'] ?? '')));
    if ($baseHash !== '' && empty($data['force']) && !hash_equals(sha1_file($absPath), $baseHash)) {
        resultInfo(false, 'EDITOR_CONFLICT', 'Die Datei wurde inzwischen von jemand anderem geändert');
        return;
    }

    $versionKept = editorKeepVersion($absPath, (string) $auth->getLogin());
    $saved = editorReplaceFile($absPath, fn($temp) => move_uploaded_file($upload['tmp_name'], $temp));
    if (!$saved) {
        resultInfo(false, 'EDITOR_NOT_WRITABLE', 'Die Datei konnte nicht gespeichert werden');
        return;
    }
    resultInfo(true, '', editorFileState($absPath) + [
        'path' => $file['path'],
        'copy' => false,
        'version_kept' => $versionKept,
    ]);
}

/**
 * Editor: neues leeres Dokument anlegen (für die eingebauten Editoren)
 *
 * Kopiert die leere Vorlage des Typs (backend/templates-default/office) in den
 * Ordner. Ein vorhandener Name wird nie überschrieben („Name (2).docx").
 *
 * @param int $data['cv_id'] Kunden-/Lieferanten-ID (oder c_id für ein Fahrzeug)
 * @param string $data['src'] 'C' oder 'V'
 * @param string $data['path'] Zielverzeichnis
 * @param string $data['name'] Dateiname ohne Endung
 * @param string $data['ext'] Dateiendung, für die es eine leere Vorlage gibt (z.B. 'docx')
 * @testdata {"action": "editorCreate", "cv_id": 1121, "src": "C", "path": "", "name": "Neues Textdokument", "ext": "docx"}
 */
function editorCreate($data) {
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
        resultInfo(false, 'EDITOR_NOT_WRITABLE', 'Keine Schreibrechte im Zielordner – bitte Dateirechte prüfen (Ordner: ' . basename($targetDir) . ')');
        return;
    }

    $ext = strtolower((string) ($data['ext'] ?? ''));
    $template = officeBlankTemplate($ext);
    if ($template === null) {
        resultInfo(false, 'EDITOR_TYPE_NOT_SUPPORTED', 'Dieser Dateityp kann nicht neu angelegt werden');
        return;
    }
    $name = trim((string) ($data['name'] ?? ''), " .\t\n");
    if ($name === '') {
        resultInfo(false, 'File name required');
        return;
    }

    // fmUniqueName belegt den Namen bereits als leere Datei; die Vorlage kommt darüber
    $filename = fmUniqueName($targetDir, fmSafeUploadName($name . '.' . $ext));
    $absPath = $targetDir . '/' . $filename;
    if (is_link($absPath) || !@copy($template, $absPath)) {
        if (is_file($absPath) && !is_link($absPath) && filesize($absPath) === 0) @unlink($absPath);
        resultInfo(false, 'EDITOR_NOT_WRITABLE', 'Datei konnte nicht angelegt werden');
        return;
    }
    $cfg = fmGetDirConfig();
    if ($cfg['group'] !== '') @chgrp($absPath, $cfg['group']);
    @chmod($absPath, 0664);

    resultInfo(true, '', editorFileState($absPath) + [
        'path' => ($path !== '' ? $path . '/' : '') . $filename,
    ]);
}

/**
 * Editor: frühere Versionen einer Datei auflisten (neueste zuerst)
 *
 * @param int $data['cv_id'] Kunden-/Lieferanten-ID (oder c_id für ein Fahrzeug)
 * @param string $data['src'] 'C' oder 'V'
 * @param string $data['path'] Dateipfad
 * @testdata {"action": "editorVersions", "cv_id": 1121, "src": "C", "path": "Angebot.docx"}
 */
function editorVersions($data) {
    $auth = DbhAuth::begin();
    $auth->fetchSessionData();

    $file = editorResolveFile($data);
    if ($file === null) return;
    resultInfo(true, '', [
        'versions' => editorListVersions($file['abs']),
        'keep' => editorVersionsKeep(),
    ]);
}

/**
 * Editor: frühere Version wiederherstellen
 *
 * Der bisherige Stand wird vorher selbst als Version abgelegt — das
 * Wiederherstellen lässt sich also rückgängig machen.
 *
 * @param int $data['cv_id'] Kunden-/Lieferanten-ID (oder c_id für ein Fahrzeug)
 * @param string $data['src'] 'C' oder 'V'
 * @param string $data['path'] Dateipfad
 * @param string $data['version'] Kennung der Version aus editorVersions
 * @testdata {"action": "editorVersionRestore", "cv_id": 1121, "src": "C", "path": "Angebot.docx", "version": "20261214-101500-ab12__admin.docx"}
 */
function editorVersionRestore($data) {
    $auth = DbhAuth::begin();
    $auth->fetchSessionData();

    $file = editorResolveFile($data);
    if ($file === null) return;
    $absPath = $file['abs'];

    $version = (string) ($data['version'] ?? '');
    $source = editorVersionDir($absPath) . '/' . $version;
    if (!editorVersionIdValid($version) || !is_file($source) || is_link($source)) {
        resultInfo(false, 'EDITOR_VERSION_NOT_FOUND', 'Diese Version gibt es nicht mehr');
        return;
    }
    if (!is_writable($absPath) || !is_writable(dirname($absPath))) {
        resultInfo(false, 'EDITOR_NOT_WRITABLE', 'Die Datei ist schreibgeschützt');
        return;
    }

    $versionKept = editorKeepVersion($absPath, (string) $auth->getLogin());
    if (!editorReplaceFile($absPath, fn($temp) => @copy($source, $temp))) {
        resultInfo(false, 'EDITOR_NOT_WRITABLE', 'Die Version konnte nicht wiederhergestellt werden');
        return;
    }
    resultInfo(true, '', editorFileState($absPath) + [
        'path' => $file['path'],
        'version_kept' => $versionKept,
    ]);
}

/**
 * Editor: frühere Version herunterladen (binärer Stream)
 *
 * @param int $data['cv_id'] Kunden-/Lieferanten-ID (oder c_id für ein Fahrzeug)
 * @param string $data['src'] 'C' oder 'V'
 * @param string $data['path'] Dateipfad
 * @param string $data['version'] Kennung der Version aus editorVersions
 * @testdata {"action": "editorVersionDownload", "cv_id": 1121, "src": "C", "path": "Angebot.docx", "version": "20261214-101500-ab12__admin.docx"}
 */
function editorVersionDownload($data) {
    $auth = DbhAuth::begin();
    $auth->fetchSessionData();

    $rootDir = vfResolveRootDir($data);
    $path = vfSanitizePath($data['path'] ?? '');
    $real = ($rootDir === null || $path === '') ? false : realpath(vfGetAbsPath($rootDir, $path));
    $version = (string) ($data['version'] ?? '');
    $source = $real === false ? '' : editorVersionDir($real) . '/' . $version;

    if ($real === false || !is_file($real) || !vfValidateAccess($rootDir, $real)
        || !editorVersionIdValid($version) || !is_file($source) || is_link($source)) {
        http_response_code(404);
        echo 'File not found';
        exit;
    }

    $stamp = substr($version, 0, 15);
    $info = pathinfo($real);
    $filename = $info['filename'] . ' (' . $stamp . ')' . (isset($info['extension']) ? '.' . $info['extension'] : '');
    header('Content-Type: application/octet-stream');
    header('Content-Disposition: attachment; filename="' . str_replace(['"', "\r", "\n"], '', $filename) . '"');
    header('Content-Length: ' . filesize($source));
    readfile($source);
    exit;
}
