<?php
// backend/api/immo/documents.php

/**
 * Dateiübertragung der Immoabrechnung: Hochladen und Herunterladen von Dokumenten
 *
 * PHP erledigt nur, was SQL nicht kann: Dateien lesen, prüfen (Typ, Grösse, Hash), im Datenverzeichnis des
 * Mandanten ablegen und ausliefern. Die Dokumentenschicht (Paket p6) in der Datenbank entscheidet über Rechte,
 * Eigentümerbezug, Dubletten, Verknüpfungen und Protokoll.
 *
 * Ablage: <backend/data>/<Mandanten-Datenbank>/immo/documents/<Jahr>/<Monat>/<32 Zufallszeichen>.<Endung>
 * (Verzeichnis wie beim Dateimanager des ERP, fmDataDir()). In der Datenbank steht der Pfad relativ zu
 * fmDataDir(), z. B. "immo/documents/2026/12/ab12….pdf". Der Aufrufer sendet nie einen Pfad.
 *
 * SQL-Funktionen (Paket p6 und p8, eingetragen in api_functions_immo):
 *   immoDocumentsUpload  {file_hash, original_name, stored_path, mime_type, file_size, document_type_code?, title?, owner_id?, doc_date?,
 *                         main_entity_type?, main_entity_id?, supersedes_id?, ...}  -> {ok, document_id, duplicate, duplicate_of?}
 *                        Dateiangaben setzt immer der Server; Angaben des Aufrufers dazu werden verworfen
 *   immoDocumentFile     {document_id, access:'download'|'view'}
 *                        -> {ok, document:{id, original_name, mime_type, stored_path, file_hash, file_size}}
 *                        prüft Recht und Eigentümer-Geltungsbereich, protokolliert den Zugriff (document_access_logs_immo)
 * Fehlen sie (Schema nicht eingespielt), antwortet die Weiche mit IMMO_NOT_IMPLEMENTED (die abgelegte Datei wird wieder entfernt).
 */
class ImmoFiles {

    /** Vorgabe der Grössenobergrenze in MB, wenn die Einstellung document_max_upload_mb fehlt */
    const DEFAULT_MAX_MB = 25;

    /** Endungen, die nie abgelegt werden (ausführbar oder aktiv im Browser) */
    const BLOCKED_EXT = [
        'php', 'php3', 'php4', 'php5', 'php7', 'php8', 'phtml', 'phar', 'pht', 'phps', 'inc',
        'exe', 'dll', 'com', 'scr', 'msi', 'bat', 'cmd', 'ps1', 'psm1', 'vbs', 'vbe', 'wsf', 'wsh', 'jar', 'lnk', 'reg', 'cpl', 'hta',
        'sh', 'bash', 'csh', 'pl', 'py', 'rb', 'cgi', 'so', 'elf', 'bin', 'run', 'appimage', 'deb', 'rpm', 'apk',
        'js', 'mjs', 'html', 'htm', 'xhtml', 'shtml', 'svg', 'svgz', 'swf', 'xsl', 'xslt', 'htaccess', 'htpasswd',
    ];

    /** MIME-Typen, die nie abgelegt werden */
    const BLOCKED_MIME = [
        'text/html', 'application/xhtml+xml', 'image/svg+xml', 'text/javascript', 'application/javascript', 'application/x-javascript',
        'application/x-httpd-php', 'text/x-php', 'application/x-php', 'application/x-sh', 'application/x-shellscript', 'text/x-shellscript',
        'application/x-dosexec', 'application/x-msdownload', 'application/x-executable', 'application/x-sharedlib', 'application/x-mach-binary',
        'application/x-msdos-program', 'application/vnd.microsoft.portable-executable', 'application/java-archive', 'application/x-java-archive',
        'text/x-python', 'text/x-script.python', 'text/x-perl', 'text/x-ruby', 'application/x-bat', 'application/x-msi',
    ];

    /** Typen, die im Browser angezeigt werden dürfen (alles andere nur als Download) */
    const INLINE_MIME = ['application/pdf', 'image/png', 'image/jpeg', 'image/gif', 'image/webp', 'text/plain'];

    /**
     * Grössenobergrenze in Bytes: Einstellung document_max_upload_mb, begrenzt durch die PHP-Grenzen
     *
     * @param ApiDatabase $db
     * @return int
     */
    public static function maxBytes($db): int {
        $mb = self::DEFAULT_MAX_MB;
        try {
            $row = $db->getOne("SELECT immo_setting_num('document_max_upload_mb') AS mb");
            if ($row && $row['mb'] !== null && (float)$row['mb'] > 0) {
                $mb = (float)$row['mb'];
            }
        } catch (PDOException $e) {
            // Einstellung (noch) nicht definiert: Vorgabe gilt
        }
        $limit = (int)round($mb * 1048576);
        foreach (['upload_max_filesize', 'post_max_size'] as $ini) {
            $php = self::iniBytes((string)ini_get($ini));
            if ($php > 0) $limit = min($limit, $php);
        }
        return $limit;
    }

    /** @param string $v php.ini-Grössenangabe wie 8M */
    private static function iniBytes(string $v): int {
        $v = trim($v);
        if ($v === '' || $v === '-1') return 0;
        $n = (float)$v;
        switch (strtolower(substr($v, -1))) {
            case 'g': $n *= 1024;   // no break
            case 'm': $n *= 1024;   // no break
            case 'k': $n *= 1024;
        }
        return (int)$n;
    }

    /**
     * Macht aus einem Hochladenamen einen sicheren Anzeigenamen (kein Pfad, keine Steuerzeichen)
     *
     * @param string $name Name aus dem Upload
     * @return string
     */
    public static function cleanName(string $name): string {
        $name = str_replace('\\', '/', $name);
        $name = basename($name);
        $name = preg_replace('/[\x00-\x1F\x7F]+/u', '', $name) ?? '';
        $name = trim($name, " .\t");
        if ($name === '') $name = 'dokument';
        if (function_exists('mb_substr')) {
            $name = mb_substr($name, 0, 200, 'UTF-8');
        }
        return $name;
    }

    /**
     * Endung für den Speichernamen: nur Kleinbuchstaben und Ziffern, höchstens 8 Zeichen, sonst "dat"
     *
     * @param string $name bereinigter Dateiname
     * @return string
     */
    public static function storageExt(string $name): string {
        $ext = strtolower((string)pathinfo($name, PATHINFO_EXTENSION));
        return ($ext !== '' && preg_match('/^[a-z0-9]{1,8}$/', $ext)) ? $ext : 'dat';
    }

    /**
     * Prüft Name und Inhalt auf gefährliche Typen
     *
     * Geprüft werden alle durch Punkt getrennten Namensteile (a.php.pdf ist ebenso abgelehnt) und der vom
     * Inhalt erkannte MIME-Typ (finfo), nicht der vom Browser behauptete.
     *
     * @param string $name Bereinigter Dateiname
     * @param string $mime Erkannter MIME-Typ
     * @return string|null Ablehnungsgrund oder null
     */
    public static function dangerous(string $name, string $mime): ?string {
        foreach (explode('.', strtolower($name)) as $i => $part) {
            if (($i > 0 || in_array($part, ['htaccess', 'htpasswd', 'user'], true)) && in_array($part, self::BLOCKED_EXT, true)) {
                return 'Dateiendung .'.$part.' ist nicht erlaubt';
            }
        }
        if (in_array(strtolower($mime), self::BLOCKED_MIME, true)) {
            return 'Dateityp '.$mime.' ist nicht erlaubt';
        }
        return null;
    }

    /**
     * Löst einen relativen Ablagepfad aus der Datenbank sicher auf
     *
     * Erlaubt ist nur eine reguläre Datei unterhalb von <fmDataDir()>/immo/ (realpath, kein ..-Ausbruch,
     * keine Verknüpfung nach aussen).
     *
     * @param string $relative stored_path aus der Datenbank
     * @return string|null Absoluter Pfad oder null
     */
    public static function resolve(string $relative): ?string {
        if ($relative === '' || strpos($relative, "\0") !== false || $relative[0] === '/' || strpos($relative, '..') !== false) {
            return null;
        }
        $base = realpath(fmDataDir().'/immo');
        $full = realpath(fmDataDir().'/'.$relative);
        if ($base === false || $full === false || strpos($full, $base.DIRECTORY_SEPARATOR) !== 0 || !is_file($full)) {
            return null;
        }
        return $full;
    }
}

/**
 * Lädt ein Dokument hoch (multipart/form-data) und registriert es über die Dokumentenschicht der Datenbank
 *
 * Formularfelder: file (die Datei) sowie entweder payload (JSON-Text mit document_type_code, title, owner_id,
 * doc_date, note, links) oder diese Felder einzeln (links als JSON-Text). Dateiname, MIME-Typ (aus dem Inhalt),
 * Grösse, SHA-256 und Ablagepfad setzt der Server; der Aufrufer kann sie nicht vorgeben.
 *
 * @param file   $_FILES['file'] Hochzuladende Datei (Obergrenze: Einstellung document_max_upload_mb)
 * @param string $data['payload'] JSON-Text mit den Dokumentangaben (optional); erlaubt: document_type_code, title, owner_id, doc_date, content_from, content_to, language, main_entity_type, main_entity_id, supersedes_id, links
 * @param string $data['document_type_code'] Dokumenttyp (optional, sonst Vorgabe der Datenbank)
 * @param string $data['links'] JSON-Liste [{"entity_type": "building", "entity_id": 1}] (optional)
 * @testdata {"payload": "{\"document_type_code\": \"other\", \"links\": []}"}
 */
function immoDocumentUpload($data) {
    $stored = null;
    try {
        $db = ImmoApi::db();
        ImmoApi::login();

        $f = $_FILES['file'] ?? null;
        if (!is_array($f) || is_array($f['error'] ?? null)) {
            throw new ImmoApiFailure('IMMO_BAD_REQUEST', 'Es wird genau eine Datei im Feld file erwartet');
        }
        $max = ImmoFiles::maxBytes($db);
        if ($f['error'] === UPLOAD_ERR_INI_SIZE || $f['error'] === UPLOAD_ERR_FORM_SIZE) {
            throw new ImmoApiFailure('IMMO_FILE_TOO_LARGE', 'Die Datei ist zu gross', ['max_bytes' => $max]);
        }
        if ($f['error'] !== UPLOAD_ERR_OK || !is_uploaded_file($f['tmp_name'])) {
            throw new ImmoApiFailure('IMMO_UPLOAD_FAILED', 'Der Upload ist fehlgeschlagen', ['php_error' => (int)$f['error']]);
        }
        $size = (int)filesize($f['tmp_name']);
        if ($size <= 0) {
            throw new ImmoApiFailure('IMMO_FILE_EMPTY', 'Die Datei ist leer');
        }
        if ($size > $max) {
            throw new ImmoApiFailure('IMMO_FILE_TOO_LARGE', 'Die Datei ist zu gross', ['max_bytes' => $max, 'size_bytes' => $size]);
        }

        $name = ImmoFiles::cleanName((string)($f['name'] ?? ''));
        $fi   = new finfo(FILEINFO_MIME_TYPE);
        $mime = (string)($fi->file($f['tmp_name']) ?: 'application/octet-stream');
        if (($why = ImmoFiles::dangerous($name, $mime)) !== null) {
            throw new ImmoApiFailure('IMMO_FILE_TYPE_FORBIDDEN', $why, ['mime_type' => $mime]);
        }
        $sha = hash_file('sha256', $f['tmp_name']);

        // Angaben des Aufrufers (nur Fachfelder); Dateiangaben setzt der Server unten
        $in = [];
        $rawPayload = $data['payload'] ?? null;
        if (is_string($rawPayload) && $rawPayload !== '') {
            $in = json_decode($rawPayload, true);
            if (!is_array($in) || ($in !== [] && array_is_list($in))) {
                throw new ImmoApiFailure('IMMO_BAD_REQUEST', 'payload ist kein gültiges JSON-Objekt');
            }
        } elseif (is_array($rawPayload)) {
            $in = $rawPayload;
        }
        // nur diese Fachfelder dürfen vom Aufrufer kommen (Erlaubnisliste); Dateiangaben setzt der Server unten
        $allowed = ['document_type_code', 'title', 'owner_id', 'doc_date', 'content_from', 'content_to', 'language',
                    'main_entity_type', 'main_entity_id', 'supersedes_id', 'links'];
        $fields = [];
        foreach ($allowed as $k) {
            $v = array_key_exists($k, $in) ? $in[$k] : ($data[$k] ?? null);
            if ($v === null) continue;
            if ($k === 'links' && is_string($v)) $v = json_decode($v, true);
            $fields[$k] = $v;
        }
        // links: die erste Verknüpfung wird zur Hauptzuordnung des Dokuments (weitere über immoDocumentsLink)
        if (isset($fields['links'])) {
            if (!is_array($fields['links'])) {
                throw new ImmoApiFailure('IMMO_BAD_REQUEST', 'links muss eine Liste sein');
            }
            $first = $fields['links'][0] ?? null;
            if (is_array($first) && !isset($fields['main_entity_type']) && isset($first['entity_type'], $first['entity_id'])) {
                $fields['main_entity_type'] = $first['entity_type'];
                $fields['main_entity_id']   = $first['entity_id'];
            }
            unset($fields['links']);
        }
        foreach ($fields as $k => $v) {
            if (!is_scalar($v)) {
                throw new ImmoApiFailure('IMMO_BAD_REQUEST', 'Das Feld '.$k.' hat die falsche Form', ['field' => $k]);
            }
        }

        // Ablegen
        require_once __DIR__.'/../customer_vendor/filemanager.php';
        $dir = fmDataDir().'/immo/documents/'.date('Y').'/'.date('m');
        fmMkdir($dir);
        if (!is_dir($dir) || !is_writable($dir)) {
            throw new ImmoApiFailure('IMMO_STORAGE_NOT_WRITABLE', 'Das Ablageverzeichnis ist nicht beschreibbar');
        }
        $file = bin2hex(random_bytes(16)).'.'.ImmoFiles::storageExt($name);
        $stored = $dir.'/'.$file;
        if (!move_uploaded_file($f['tmp_name'], $stored)) {
            $stored = null;
            throw new ImmoApiFailure('IMMO_STORAGE_NOT_WRITABLE', 'Die Datei konnte nicht abgelegt werden');
        }
        @chmod($stored, 0660);
        $cfg = fmGetDirConfig();
        if ($cfg['group'] !== '') @chgrp($stored, $cfg['group']);

        $payload = $fields;
        $payload['original_name'] = $name;
        $payload['mime_type']     = $mime;
        $payload['file_size']     = $size;
        $payload['file_hash']     = $sha;
        $payload['stored_path']   = 'immo/documents/'.date('Y').'/'.date('m').'/'.$file;
        // Aufnahmezeitpunkt aus den Bildmetadaten (setzt der Server, nie der Aufrufer): Grundlage für Zählerfotos
        if (class_exists('ImmoAi', false) && ($taken = ImmoAi::exifTimestamp($stored, $mime)) !== null) {
            $payload['captured_at'] = $taken;
        }

        try {
            $res = ImmoApi::call($db, 'immoDocumentsUpload', ImmoApi::payloadJson($payload));
        } catch (ImmoApiFailure $e) {
            @unlink($stored);
            $stored = null;
            if ($e->code === 'IMMO_FUNCTION_UNKNOWN') {
                throw new ImmoApiFailure('IMMO_NOT_IMPLEMENTED', 'Die Dokumentenablage der Datenbank ist noch nicht eingespielt (immoDocumentsUpload)');
            }
            throw $e;
        }
        // Dublette: die Datenbank hat keinen neuen Satz angelegt, die eben abgelegte Datei wird nicht gebraucht
        if (!empty($res['duplicate'])) {
            @unlink($stored);
            $stored = null;
        }
        // E-Rechnung (ZUGFeRD / XRechnung): strukturierte Daten werden ohne KI gelesen und als Vorschlag abgelegt (einvoice.php);
        // ein Fehler dort lässt den Upload nie scheitern
        if ($stored !== null && !empty($res['document_id']) && class_exists('ImmoEinvoice', false)) {
            $res['einvoice'] = ImmoEinvoice::afterUpload($db, (int)$res['document_id'], $stored, $mime);
        }
        resultInfo(true, '', ['results' => $res]);
    } catch (ImmoApiFailure $f) {
        if ($stored !== null && is_file($stored)) @unlink($stored);
        ImmoApi::fail($f);
    } catch (\Throwable $e) {
        if ($stored !== null && is_file($stored)) @unlink($stored);
        throw $e;
    }
}

/**
 * Liefert ein Dokument aus (Download oder Anzeige); Recht und Zugriffsprotokoll prüft die Datenbank
 *
 * Der Ablagepfad kommt ausschliesslich aus der Datenbank. Vor der Auslieferung wird der SHA-256 mit dem
 * gespeicherten Wert verglichen. Anzeige im Browser (inline) gibt es nur für PDF, gängige Bilder und
 * reinen Text; alles andere wird als Download geliefert. Fehler kommen als JSON wie bei allen Aktionen.
 *
 * @param int    $data['document_id'] Dokument-ID
 * @param string $data['disposition'] attachment (Standard) oder inline
 * @testdata {"document_id": 1, "disposition": "attachment"}
 */
function immoDocumentDownload($data) {
    try {
        $db = ImmoApi::db();
        $id = filter_var($data['document_id'] ?? null, FILTER_VALIDATE_INT);
        if ($id === false || $id <= 0) {
            throw new ImmoApiFailure('IMMO_BAD_REQUEST', 'document_id fehlt oder ist ungültig');
        }
        $inline = (($data['disposition'] ?? 'attachment') === 'inline');

        try {
            $res = ImmoApi::call($db, 'immoDocumentFile', ImmoApi::payloadJson(['document_id' => $id, 'access' => $inline ? 'view' : 'download']));
        } catch (ImmoApiFailure $e) {
            if ($e->code === 'IMMO_FUNCTION_UNKNOWN') {
                throw new ImmoApiFailure('IMMO_NOT_IMPLEMENTED', 'Die Dokumentenablage der Datenbank ist noch nicht eingespielt (immoDocumentFile)');
            }
            throw $e;
        }
        $doc = (isset($res['document']) && is_array($res['document'])) ? $res['document'] : $res;

        require_once __DIR__.'/../customer_vendor/filemanager.php';
        $path = ImmoFiles::resolve((string)($doc['stored_path'] ?? ''));
        if ($path === null) {
            writeLog("immo: Dokument $id: Datei fehlt oder Pfad ungültig", true, DLOG_ERR);
            throw new ImmoApiFailure('IMMO_FILE_MISSING', 'Die Datei des Dokuments ist nicht vorhanden');
        }
        $hash = strtolower((string)($doc['file_hash'] ?? ''));
        if ($hash !== '' && !hash_equals($hash, (string)hash_file('sha256', $path))) {
            writeLog("immo: Dokument $id: Prüfsumme stimmt nicht", true, DLOG_ERR);
            throw new ImmoApiFailure('IMMO_FILE_CORRUPT', 'Die Datei stimmt nicht mit ihrer Prüfsumme überein');
        }

        $mime = strtolower(trim((string)($doc['mime_type'] ?? '')));
        if (!preg_match('~^[a-z0-9.+-]+/[a-z0-9.+-]+$~', $mime) || in_array($mime, ImmoFiles::BLOCKED_MIME, true)) {
            $mime = 'application/octet-stream';
        }
        if ($inline && !in_array($mime, ImmoFiles::INLINE_MIME, true)) {
            $inline = false;
        }
        $name = ImmoFiles::cleanName((string)($doc['original_name'] ?? 'dokument'));
        $ascii = preg_replace('/[^A-Za-z0-9._-]+/', '_', $name);

        while (ob_get_level() > 0) ob_end_clean();
        header('Content-Type: '.$mime);
        header('Content-Disposition: '.($inline ? 'inline' : 'attachment').'; filename="'.$ascii.'"; filename*=UTF-8\'\''.rawurlencode($name));
        header('Content-Length: '.filesize($path));
        header('X-Content-Type-Options: nosniff');
        header("Content-Security-Policy: default-src 'none'; sandbox");
        header('Cache-Control: private, no-store');
        readfile($path);
    } catch (ImmoApiFailure $f) {
        ImmoApi::fail($f);
    }
}
