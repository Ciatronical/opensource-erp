<?php
// backend/api/lxcars/order_images.php
//
// Bilder und Videos am Auftrag (docs/features/lxcars.md → Bilder und Videos am Auftrag)
//
// Fotos und Videos, die in der Auftragsmaske mit der Kamera des Geräts
// aufgenommen oder vom Gerät gewählt werden. Die Datei liegt unter dem
// Fahrzeug: fahrzeuge/{c_id}/auftraege/{Auftragsnummer oder Datum}/ und
// erscheint damit im Dateidialog des Fahrzeugs. Nur ein Auftrag ohne Fahrzeug
// legt im Dokumentenordner des Kunden ab. Die Zeile in oe_images_lxcars trägt
// den Ordner (rel_dir), Unterschrift, Freigabe für das Kundenportal und den
// Uploader.
//
// Der Ordner steht je Zeile, damit eine Datei bleibt, wo sie liegt, wenn am
// Auftrag später Fahrzeug oder Nummer wechseln. Zeilen ohne rel_dir stammen
// aus der Zeit, als alles beim Kunden lag; für sie gilt der alte Ausdruck
// (_oiLegacyDirSql). Das Kundenportal nutzt _oiRelDirSql mit seiner
// Kundenprüfung (public/actions.php, portalOrderImage).
//
// Videos kommen in Stücken (uploadOrderVideoChunk), weil php-fpm je Anfrage
// oft nur 2 MB annimmt, und werden danach im Hintergrund verkleinert
// (lib/order_video.php, backend/cli/order-video-transcode.php).

require_once __DIR__.'/lib/order_video.php';

define('OI_MAX_FILESIZE', 20 * 1024 * 1024); // 20 MB je Bild
define('OI_MAX_VIDEO_FILESIZE', 1024 * 1024 * 1024); // 1 GB je Video (vor dem Verkleinern)
define('OI_THUMB_WIDTH', 480);

/** Erlaubte Bildformate: MIME → Dateiendung */
const OI_IMAGE_TYPES = ['image/jpeg' => 'jpg', 'image/png' => 'png', 'image/webp' => 'webp'];

/** Erlaubte Videoformate: MIME → Dateiendung */
const OI_VIDEO_TYPES = [
    'video/mp4' => 'mp4', 'video/quicktime' => 'mov', 'video/webm' => 'webm', 'video/3gpp' => '3gp',
    'video/x-m4v' => 'm4v', 'video/x-matroska' => 'mkv',
];

/**
 * Grenzen der Versandwege in Bytes je Datei (Vorgaben der Dienste, keine
 * Stammdaten): WhatsApp Cloud API 5 MB je Bild und 16 MB je Video, Telegram
 * Bot API 10 MB je Foto und 50 MB je Datei. SMS schickt nur einen Link,
 * E-Mail richtet sich nach email_max_message_size_mb.
 */
const OI_SEND_LIMITS = [
    'whatsapp' => ['image' => 5 * 1024 * 1024, 'video' => 16 * 1024 * 1024],
    'telegram' => ['image' => 10 * 1024 * 1024, 'video' => 50 * 1024 * 1024],
];

/**
 * Ordnername des Auftrags (Alias o = oe): Auftragsnummer ohne Sonderzeichen,
 * ohne Nummer das Belegdatum
 */
function _oiFolderSql(): string {
    return "CASE WHEN COALESCE(o.ordnumber, '') = '' THEN to_char(COALESCE(o.transdate, CURRENT_DATE), 'YYYY-MM-DD') "
         . "ELSE regexp_replace(o.ordnumber, '[^[:alnum:]_.-]', '_', 'g') END";
}

/**
 * Alter Ablageort im Dokumentenordner des Kunden (Alias o = oe); gilt für
 * Zeilen ohne rel_dir und für Aufträge ohne Fahrzeug. fmGetBasePath liefert
 * eine feste Konstante ('customers'), keine Eingabe – deshalb darf sie in den
 * Ausdruck eingesetzt werden.
 */
function _oiLegacyDirSql(): string {
    return "'" . fmGetBasePath('C') . "/' || o.customer_id || '/auftraege/' || "
         . "CASE WHEN COALESCE(o.ordnumber, '') = '' THEN 'auftrag-' || o.id "
         . "ELSE regexp_replace(o.ordnumber, '[^[:alnum:]_.-]', '_', 'g') END";
}

/**
 * SQL-Ausdruck für den Ordner einer Datei relativ zum Datenverzeichnis
 * (Alias i = oe_images_lxcars, o = oe)
 *
 * @return string
 */
function _oiRelDirSql(): string {
    return "COALESCE(i.rel_dir, " . _oiLegacyDirSql() . ")";
}

/**
 * Zeilen mit Uploader und Ordner (Alias i = oe_images_lxcars)
 *
 * @param string $where Bedingung mit Platzhaltern
 * @param string $source Quelle der Zeilen: Tabelle oder eine CTE mit RETURNING
 * @return string
 */
function _oiSelectSql(string $where, string $source = 'oe_images_lxcars'): string {
    return "SELECT i.id, i.oe_id, i.filename, i.caption, i.portal_visible, i.employee_id, i.created_at,
                   i.media_type, i.filesize, i.processing, i.edited_at,
                   e.name AS employee_name,
                   " . _oiRelDirSql() . " AS rel_dir
              FROM $source i
              JOIN oe o ON o.id = i.oe_id
              LEFT JOIN employee e ON e.id = i.employee_id
             WHERE $where
             ORDER BY i.created_at, i.id";
}

/**
 * Zielordner für neue Dateien eines Auftrags: unter dem Fahrzeug, ohne
 * Fahrzeug beim Kunden. Legt den Ordner bei Bedarf an.
 *
 * @param object $db Company-Datenbankverbindung
 * @param int $oeId Auftrag
 * @return array{order: array, rel: string, abs: string, dbname: string}
 */
function _oiOrderDir($db, int $oeId): array {
    $order = $db->getOne(
        "SELECT o.id, o.ordnumber, o.customer_id, x.c_id, current_database() AS dbname,
                CASE WHEN x.c_id IS NOT NULL THEN 'fahrzeuge/' || x.c_id || '/auftraege/' || " . _oiFolderSql() . "
                     WHEN COALESCE(o.customer_id, 0) > 0 THEN " . _oiLegacyDirSql() . "
                END AS rel_dir
           FROM oe o
           LEFT JOIN oe_ext x ON x.oe_id = o.id
          WHERE o.id = :id",
        [':id' => $oeId]
    );
    if (!$order) {
        throw new ApiError('ORDER_NOT_FOUND', 'Auftrag nicht gefunden');
    }
    if ((string)$order['rel_dir'] === '') {
        throw new ApiError('ORDER_WITHOUT_CAR', 'Der Auftrag hat weder Fahrzeug noch Kunde – Bilder und Videos werden unter dem Fahrzeug abgelegt');
    }
    $abs = fmDataDir() . '/' . $order['rel_dir'];
    if (!is_dir($abs)) {
        fmMkdir($abs);
    }
    if (!is_writable($abs)) {
        throw new ApiError('DIR_NOT_WRITABLE', 'Keine Schreibrechte im Auftragsordner – bitte Dateirechte prüfen (Ordner: ' . $order['rel_dir'] . ')');
    }
    return ['order' => $order, 'rel' => $order['rel_dir'], 'abs' => $abs, 'dbname' => (string)$order['dbname']];
}

/** Absoluter Pfad der Datei einer Zeile aus _oiSelectSql */
function _oiAbs(array $row): string {
    return fmDataDir() . '/' . $row['rel_dir'] . '/' . basename($row['filename']);
}

/** Gruppe und Rechte einer neuen Datei wie im Dateimanager */
function _oiFixPerms(string $abs): void {
    $cfg = fmGetDirConfig();
    if (!empty($cfg['group'])) @chgrp($abs, $cfg['group']);
    @chmod($abs, 0664);
}

/**
 * Freier Dateiname im Ordner: Zeitstempel, neutral, weil der Kunde ihn im
 * Kundenportal und beim Versand sieht
 */
function _oiNewName(string $dir, string $ext): string {
    $base = date('Ymd-His');
    $name = $base . '.' . $ext;
    for ($i = 2; file_exists($dir . '/' . $name) && $i < 1000; $i++) {
        $name = $base . '_' . $i . '.' . $ext;
    }
    return $name;
}

/** Fehlertext zu einem PHP-Uploadfehler; null, wenn der Upload in Ordnung ist */
function _oiUploadError(?array $file): ?string {
    if (!$file) return 'Keine Datei empfangen';
    $uploadErrors = [
        UPLOAD_ERR_INI_SIZE   => 'Datei überschreitet die maximale Servergröße',
        UPLOAD_ERR_FORM_SIZE  => 'Datei überschreitet die maximale Größe',
        UPLOAD_ERR_PARTIAL    => 'Datei wurde nur teilweise hochgeladen',
        UPLOAD_ERR_NO_FILE    => 'Keine Datei empfangen',
        UPLOAD_ERR_NO_TMP_DIR => 'Temporäres Verzeichnis fehlt',
        UPLOAD_ERR_CANT_WRITE => 'Schreiben auf die Festplatte fehlgeschlagen',
        UPLOAD_ERR_EXTENSION  => 'Upload durch eine PHP-Erweiterung gestoppt',
    ];
    $code = $file['error'] ?? UPLOAD_ERR_OK;
    return $code === UPLOAD_ERR_OK ? null : ($uploadErrors[$code] ?? 'Upload fehlgeschlagen');
}

/**
 * Vorschaubild (JPEG, OI_THUMB_WIDTH breit) unter .thumbs/ neben dem Original;
 * wird einmal erzeugt und danach wiederverwendet. Ohne GD oder bei kleinen
 * Bildern null → der Aufrufer streamt das Original.
 *
 * @param string $abs Absoluter Pfad des Originals
 * @return string|null Absoluter Pfad des Vorschaubilds
 */
function _oiThumb(string $abs): ?string {
    $thumbDir = dirname($abs) . '/.thumbs';
    $thumb = $thumbDir . '/' . basename($abs) . '.jpg';
    if (is_file($thumb) && filemtime($thumb) >= filemtime($abs)) {
        return $thumb;
    }
    if (!function_exists('imagecreatetruecolor')) {
        return null;
    }
    $info = @getimagesize($abs);
    $mime = $info['mime'] ?? '';
    $src = match ($mime) {
        'image/jpeg' => @imagecreatefromjpeg($abs),
        'image/png'  => @imagecreatefrompng($abs),
        'image/webp' => function_exists('imagecreatefromwebp') ? @imagecreatefromwebp($abs) : false,
        default      => false,
    };
    if (!$src) {
        return null;
    }
    $w = imagesx($src);
    $h = imagesy($src);
    if ($w <= OI_THUMB_WIDTH) {
        imagedestroy($src);
        return null;
    }
    $nh = max(1, intval(round($h * OI_THUMB_WIDTH / $w)));
    $dst = imagecreatetruecolor(OI_THUMB_WIDTH, $nh);
    // Transparente Flächen (PNG/WebP) werden im JPEG weiß
    imagefill($dst, 0, 0, imagecolorallocate($dst, 255, 255, 255));
    imagecopyresampled($dst, $src, 0, 0, 0, 0, OI_THUMB_WIDTH, $nh, $w, $h);
    imagedestroy($src);

    if (!is_dir($thumbDir)) {
        fmMkdir($thumbDir);
    }
    $ok = @imagejpeg($dst, $thumb, 82);
    imagedestroy($dst);
    if (!$ok) {
        return null;
    }
    $cfg = fmGetDirConfig();
    if (!empty($cfg['group'])) @chgrp($thumb, $cfg['group']);
    @chmod($thumb, 0664);
    return $thumb;
}

/**
 * Mitarbeiter des Uploads: employee_id aus dem Aufruf (setzt der Store wie bei
 * jedem anderen Aufruf), sonst aus der Sitzung
 *
 * @param array $data Aufrufdaten mit optionalem employee_id
 * @return int|null
 */
function _oiEmployeeId(array $data): ?int {
    $id = intval($data['employee_id'] ?? 0);
    if ($id > 0) return $id;
    return _getMechanicEmployeeId();
}

/**
 * Alle Bilder und Videos eines Auftrags
 *
 * @param int $data['oe_id'] Auftrag
 * @testdata {"oe_id": 1}
 */
function getOrderImages($data) {
    $db = DbhCompany::begin();
    $oeId = intval($data['oe_id'] ?? 0);
    if ($oeId <= 0) {
        resultInfo(false, 'VALIDATION_ERROR', 'oe_id ist erforderlich');
        return;
    }
    $rows = $db->getAll(_oiSelectSql('i.oe_id = :oe_id'), [':oe_id' => $oeId]) ?: [];
    resultInfo(true, '', ['results' => $rows]);
}

/**
 * Bildzeile anlegen und zurückgeben; ohne Zeile keine Datei
 *
 * @param object $db Company-Datenbankverbindung
 * @param array $dir Ergebnis von _oiOrderDir
 * @param string $abs Absoluter Pfad der bereits abgelegten Datei
 * @param array $data Aufrufdaten (caption, employee_id)
 * @param string $mediaType image | video
 * @param bool $processing Video wird noch verkleinert
 * @return array Zeile wie in getOrderImages
 */
function _oiInsertRow($db, array $dir, string $abs, array $data, string $mediaType, bool $processing = false): array {
    _oiFixPerms($abs);
    $caption = trim((string)($data['caption'] ?? ''));
    try {
        // Ein neues Bild ist für den Kunden freigegeben (portal_visible); wer es
        // zurückhalten will, schaltet die Freigabe im Betrachter ab
        return $db->getOne(
            "WITH ins AS (
                INSERT INTO oe_images_lxcars (oe_id, filename, caption, portal_visible, employee_id, rel_dir, media_type, filesize, processing)
                VALUES (:oe_id, :filename, :caption, true, :employee_id, :rel_dir, :media_type, :filesize, CAST(:processing AS boolean))
                RETURNING *
             ) " . _oiSelectSql('true', 'ins'),
            [
                ':oe_id' => intval($dir['order']['id']),
                ':filename' => basename($abs),
                ':caption' => $caption !== '' ? $caption : null,
                ':employee_id' => _oiEmployeeId($data),
                ':rel_dir' => $dir['rel'],
                ':media_type' => $mediaType,
                ':filesize' => filesize($abs),
                ':processing' => $processing ? 'true' : 'false',
            ]
        );
    } catch (Throwable $e) {
        // Sonst bliebe eine Datei ohne Zuordnung im Ordner
        @unlink($abs);
        throw $e;
    }
}

/**
 * Lädt ein Bild zum Auftrag hoch (multipart/form-data, Feld „file“)
 *
 * Ablage unter fahrzeuge/{c_id}/auftraege/{Auftragsnummer oder Datum}/ mit
 * neutralem Dateinamen (Zeitstempel), weil der Kunde ihn später im
 * Kundenportal sieht. Erlaubt sind JPEG, PNG und WebP bis 20 MB; das Frontend
 * verkleinert vorher. Ein neues Bild ist für den Kunden freigegeben.
 *
 * @param int $data['oe_id'] Auftrag
 * @param string $data['caption'] Bildunterschrift (optional)
 * @param int $data['employee_id'] Mitarbeiter (optional, sonst Sitzung)
 * @testdata {"oe_id": 1, "caption": "Bremsscheibe vorne links"}
 */
function uploadOrderImage($data) {
    $db = DbhCompany::begin();
    $oeId = intval($data['oe_id'] ?? 0);
    if ($oeId <= 0) {
        resultInfo(false, 'VALIDATION_ERROR', 'oe_id ist erforderlich');
        return;
    }
    $file = $_FILES['file'] ?? null;
    if (($fehler = _oiUploadError($file)) !== null) {
        resultInfo(false, 'UPLOAD_ERROR', $fehler);
        return;
    }
    if (intval($file['size']) > OI_MAX_FILESIZE) {
        resultInfo(false, 'FILE_TOO_LARGE', 'Bild ist größer als 20 MB');
        return;
    }
    $info = @getimagesize($file['tmp_name']);
    $ext = OI_IMAGE_TYPES[$info['mime'] ?? ''] ?? null;
    if ($ext === null) {
        resultInfo(false, 'NOT_AN_IMAGE', 'Nur JPEG, PNG und WebP sind erlaubt');
        return;
    }

    $dir = _oiOrderDir($db, $oeId);
    $abs = $dir['abs'] . '/' . _oiNewName($dir['abs'], $ext);
    if (!move_uploaded_file($file['tmp_name'], $abs)) {
        resultInfo(false, 'SAVE_FAILED', 'Bild konnte nicht gespeichert werden');
        return;
    }
    resultInfo(true, '', ['results' => _oiInsertRow($db, $dir, $abs, $data, 'image')]);
}

/**
 * Lädt ein Video in Stücken hoch (multipart/form-data, Feld „file“ = ein Stück)
 *
 * php-fpm nimmt je Anfrage oft nur 2 MB an, ein Handyvideo hat leicht 100 MB.
 * Das Frontend schickt deshalb Stücke nacheinander; sie sammeln sich unter
 * .uploads/ im Datenverzeichnis. Mit dem letzten Stück (last = 1) wird die
 * Datei geprüft, in den Auftragsordner gelegt und die Zeile angelegt. Ist
 * ffmpeg installiert, entsteht ein Vorschaubild und das Video wird im
 * Hintergrund verkleinert (processing = true, bis das fertig ist).
 *
 * @param int $data['oe_id'] Auftrag
 * @param string $data['upload_id'] Kennung des Uploads (32 Hex-Zeichen, vom Frontend gewürfelt)
 * @param int $data['offset'] Position des Stücks in der Datei (Bytes)
 * @param int $data['total_size'] Größe der ganzen Datei (Bytes)
 * @param int $data['last'] 1 = letztes Stück
 * @param string $data['caption'] Unterschrift (optional, beim letzten Stück)
 * @param int $data['employee_id'] Mitarbeiter (optional, sonst Sitzung)
 * @testdata {"oe_id": 1, "upload_id": "0123456789abcdef0123456789abcdef", "offset": 0, "total_size": 1048576, "last": 1}
 */
function uploadOrderVideoChunk($data) {
    $db = DbhCompany::begin();
    $oeId = intval($data['oe_id'] ?? 0);
    $uploadId = (string)($data['upload_id'] ?? '');
    $offset = intval($data['offset'] ?? 0);
    $total = intval($data['total_size'] ?? 0);
    if ($oeId <= 0 || !preg_match('/^[a-f0-9]{32}$/', $uploadId) || $offset < 0) {
        resultInfo(false, 'VALIDATION_ERROR', 'oe_id und upload_id sind erforderlich');
        return;
    }
    if ($total > OI_MAX_VIDEO_FILESIZE) {
        resultInfo(false, 'FILE_TOO_LARGE', 'Video ist größer als 1 GB');
        return;
    }
    $file = $_FILES['file'] ?? null;
    if (($fehler = _oiUploadError($file)) !== null) {
        resultInfo(false, 'UPLOAD_ERROR', $fehler);
        return;
    }

    $tmpDir = fmDataDir() . '/.uploads';
    if (!is_dir($tmpDir)) fmMkdir($tmpDir);
    $part = $tmpDir . '/oi-' . $uploadId . '.part';
    if ($offset === 0) {
        // Reste abgebrochener Uploads vom Vortag wegräumen
        foreach (glob($tmpDir . '/oi-*.part') ?: [] as $alt) {
            if (filemtime($alt) < time() - 86400) @unlink($alt);
        }
    } else {
        clearstatcache(true, $part);
        if (!is_file($part) || filesize($part) !== $offset) {
            @unlink($part);
            resultInfo(false, 'UPLOAD_OUT_OF_SYNC', 'Der Upload ist aus dem Tritt geraten – bitte das Video erneut hochladen');
            return;
        }
    }
    $in = fopen($file['tmp_name'], 'rb');
    $out = fopen($part, $offset === 0 ? 'wb' : 'ab');
    $ok = $in && $out && stream_copy_to_stream($in, $out) !== false;
    if ($in) fclose($in);
    if ($out) fclose($out);
    clearstatcache(true, $part);
    $size = $ok ? filesize($part) : 0;
    if (!$ok || $size > OI_MAX_VIDEO_FILESIZE) {
        @unlink($part);
        resultInfo(false, $ok ? 'FILE_TOO_LARGE' : 'SAVE_FAILED', $ok ? 'Video ist größer als 1 GB' : 'Video konnte nicht gespeichert werden');
        return;
    }
    if (empty($data['last'])) {
        resultInfo(true, '', ['results' => ['offset' => $size]]);
        return;
    }

    // Letztes Stück: prüfen und ablegen
    $ext = OI_VIDEO_TYPES[(string)@mime_content_type($part)] ?? null;
    if ($ext === null || ($total > 0 && $size !== $total) || (ovBinary('ffprobe') !== null && ovProbe($part) === null)) {
        @unlink($part);
        resultInfo(false, 'NOT_A_VIDEO', $ext === null ? 'Nur Videos (MP4, MOV, WebM, 3GP) sind erlaubt' : 'Das Video ist unvollständig angekommen – bitte erneut hochladen');
        return;
    }
    try {
        $dir = _oiOrderDir($db, $oeId);
    } catch (Throwable $e) {
        @unlink($part);
        throw $e;
    }
    $abs = $dir['abs'] . '/' . _oiNewName($dir['abs'], $ext);
    if (!@rename($part, $abs)) {
        @unlink($part);
        resultInfo(false, 'SAVE_FAILED', 'Video konnte nicht gespeichert werden');
        return;
    }
    ovMakePoster($abs);
    $hatFfmpeg = ovBinary('ffmpeg') !== null;
    $row = _oiInsertRow($db, $dir, $abs, $data, 'video', $hatFfmpeg);
    if ($hatFfmpeg && !ovStartTranscode($dir['dbname'], intval($row['id']))) {
        $db->execute("UPDATE oe_images_lxcars SET processing = false WHERE id = :id", [':id' => intval($row['id'])]);
        $row['processing'] = false;
    }
    resultInfo(true, '', ['results' => $row]);
}

/**
 * Ändert Bildunterschrift und/oder Freigabe für das Kundenportal
 *
 * @param int $data['id'] Bild oder Video
 * @param string $data['caption'] Bildunterschrift (optional)
 * @param bool $data['portal_visible'] Freigabe für den Kunden (optional)
 * @testdata {"id": 1, "caption": "Bremsscheibe vorne links", "portal_visible": true}
 */
function updateOrderImage($data) {
    $db = DbhCompany::begin();
    $id = intval($data['id'] ?? 0);
    if ($id <= 0) {
        resultInfo(false, 'VALIDATION_ERROR', 'id ist erforderlich');
        return;
    }
    $caption = array_key_exists('caption', $data) ? trim((string)$data['caption']) : null;
    $visible = array_key_exists('portal_visible', $data)
        ? (filter_var($data['portal_visible'], FILTER_VALIDATE_BOOLEAN) ? 'true' : 'false')
        : null;

    $row = $db->getOne(
        "WITH upd AS (
            UPDATE oe_images_lxcars
               SET caption = CASE WHEN CAST(:caption_set AS boolean) THEN NULLIF(CAST(:caption AS text), '') ELSE caption END,
                   portal_visible = COALESCE(CAST(:portal_visible AS boolean), portal_visible)
             WHERE id = :id
            RETURNING *
         ) " . _oiSelectSql('true', 'upd'),
        [
            ':caption_set' => $caption !== null ? 'true' : 'false',
            ':caption' => $caption,
            ':portal_visible' => $visible,
            ':id' => $id,
        ]
    );
    if (!$row) {
        resultInfo(false, 'NOT_FOUND', 'Datei nicht gefunden');
        return;
    }
    resultInfo(true, '', ['results' => $row]);
}

/**
 * Speichert ein bearbeitetes Bild (Markierungen: Pfeil, Kreis, Stift) über das
 * bisherige (multipart/form-data, Feld „file“)
 *
 * Das unbearbeitete Bild wird beim ersten Speichern unter .orig/ im selben
 * Ordner aufgehoben und lässt sich mit restoreOrderImage zurückholen. Das
 * Format muss zum bisherigen Bild passen, der Dateiname bleibt.
 *
 * @param int $data['id'] Bild
 * @testdata {"id": 1}
 */
function saveOrderImageEdit($data) {
    $db = DbhCompany::begin();
    $id = intval($data['id'] ?? 0);
    $row = $id > 0 ? $db->getOne(_oiSelectSql("i.id = :id AND i.media_type = 'image'"), [':id' => $id]) : null;
    if (!$row || !is_file($abs = _oiAbs($row))) {
        resultInfo(false, 'NOT_FOUND', 'Bild nicht gefunden');
        return;
    }
    $file = $_FILES['file'] ?? null;
    if (($fehler = _oiUploadError($file)) !== null) {
        resultInfo(false, 'UPLOAD_ERROR', $fehler);
        return;
    }
    $neu = @getimagesize($file['tmp_name']);
    $alt = @getimagesize($abs);
    if (!isset(OI_IMAGE_TYPES[$neu['mime'] ?? '']) || ($neu['mime'] ?? '') !== ($alt['mime'] ?? '') || intval($file['size']) > OI_MAX_FILESIZE) {
        resultInfo(false, 'NOT_AN_IMAGE', 'Das bearbeitete Bild passt nicht zum Original');
        return;
    }
    $origDir = dirname($abs) . '/.orig';
    $orig = $origDir . '/' . basename($abs);
    if (!is_file($orig)) {
        if (!is_dir($origDir)) fmMkdir($origDir);
        if (!@copy($abs, $orig)) {
            resultInfo(false, 'SAVE_FAILED', 'Das Original konnte nicht gesichert werden – bitte Dateirechte prüfen');
            return;
        }
        _oiFixPerms($orig);
    }
    // Erst daneben schreiben, dann tauschen: nie ein halbes Bild am Platz
    $tmp = $abs . '.neu';
    if (!move_uploaded_file($file['tmp_name'], $tmp) || !@rename($tmp, $abs)) {
        @unlink($tmp);
        resultInfo(false, 'SAVE_FAILED', 'Bild konnte nicht gespeichert werden');
        return;
    }
    _oiFixPerms($abs);
    @unlink(ovPosterPath($abs));
    clearstatcache(true, $abs);
    $row = $db->getOne(
        "WITH upd AS (
            UPDATE oe_images_lxcars SET edited_at = now(), filesize = :filesize WHERE id = :id RETURNING *
         ) " . _oiSelectSql('true', 'upd'),
        [':filesize' => filesize($abs), ':id' => $id]
    );
    resultInfo(true, '', ['results' => $row]);
}

/**
 * Holt das unbearbeitete Bild zurück (verwirft die Markierungen)
 *
 * @param int $data['id'] Bild
 * @testdata {"id": 1}
 */
function restoreOrderImage($data) {
    $db = DbhCompany::begin();
    $id = intval($data['id'] ?? 0);
    $row = $id > 0 ? $db->getOne(_oiSelectSql("i.id = :id AND i.media_type = 'image'"), [':id' => $id]) : null;
    $abs = $row ? _oiAbs($row) : '';
    $orig = $row ? dirname($abs) . '/.orig/' . basename($abs) : '';
    if (!$row || !is_file($orig)) {
        resultInfo(false, 'NOT_FOUND', 'Zu diesem Bild gibt es kein Original');
        return;
    }
    if (!@rename($orig, $abs)) {
        resultInfo(false, 'SAVE_FAILED', 'Das Original konnte nicht zurückgeholt werden – bitte Dateirechte prüfen');
        return;
    }
    @unlink(ovPosterPath($abs));
    clearstatcache(true, $abs);
    $row = $db->getOne(
        "WITH upd AS (
            UPDATE oe_images_lxcars SET edited_at = NULL, filesize = :filesize WHERE id = :id RETURNING *
         ) " . _oiSelectSql('true', 'upd'),
        [':filesize' => filesize($abs), ':id' => $id]
    );
    resultInfo(true, '', ['results' => $row]);
}

/**
 * Löscht ein Bild oder Video samt Datei, Vorschaubild und aufgehobenem Original
 *
 * @param int $data['id'] Bild oder Video
 * @testdata {"id": 1}
 */
function deleteOrderImage($data) {
    $db = DbhCompany::begin();
    $id = intval($data['id'] ?? 0);
    if ($id <= 0) {
        resultInfo(false, 'VALIDATION_ERROR', 'id ist erforderlich');
        return;
    }
    $row = $db->getOne(_oiSelectSql('i.id = :id'), [':id' => $id]);
    if (!$row) {
        resultInfo(false, 'NOT_FOUND', 'Datei nicht gefunden');
        return;
    }
    $abs = _oiAbs($row);
    foreach ([$abs, ovPosterPath($abs), dirname($abs) . '/.orig/' . basename($abs)] as $pfad) {
        if (is_file($pfad)) @unlink($pfad);
    }
    $db->execute("DELETE FROM oe_images_lxcars WHERE id = :id", [':id' => $id]);
    resultInfo(true, '', ['results' => ['id' => $id]]);
}

/** MIME-Typ für die Auslieferung: Videoformate kennt fmGetMimeType nur zum Teil */
function _oiMime(string $pfad): string {
    $ext = strtolower(pathinfo($pfad, PATHINFO_EXTENSION));
    return array_search($ext, OI_VIDEO_TYPES, true) ?: fmGetMimeType(basename($pfad));
}

/**
 * Datei ausliefern, mit Teilabruf (Range): ohne ihn lässt sich ein Video im
 * Browser nicht vorspulen, Safari spielt es gar nicht ab
 *
 * @param string $pfad Absoluter Pfad
 * @param string $cache Wert für Cache-Control
 * @param string|null $downloadName Dateiname für „Speichern unter“ (sonst Anzeige im Browser)
 */
function _oiStream(string $pfad, string $cache, ?string $downloadName = null): void {
    // Die Sitzung freigeben: ein laufendes Video hielte sonst jede weitere
    // Anfrage desselben Browsers auf
    if (session_status() === PHP_SESSION_ACTIVE) session_write_close();
    $size = filesize($pfad);
    $start = 0;
    $end = $size - 1;
    if (preg_match('/^bytes=(\d*)-(\d*)$/', trim((string)($_SERVER['HTTP_RANGE'] ?? '')), $m) && ($m[1] !== '' || $m[2] !== '')) {
        if ($m[1] === '') {
            $start = max(0, $size - intval($m[2]));
        } else {
            $start = intval($m[1]);
            if ($m[2] !== '') $end = min($end, intval($m[2]));
        }
        if ($start > $end || $start >= $size) {
            http_response_code(416);
            header('Content-Range: bytes */' . $size);
            exit;
        }
        http_response_code(206);
        header('Content-Range: bytes ' . $start . '-' . $end . '/' . $size);
    }
    header('Content-Type: ' . _oiMime($pfad));
    header('Accept-Ranges: bytes');
    header('Content-Length: ' . ($end - $start + 1));
    header('Cache-Control: ' . $cache);
    header('X-Content-Type-Options: nosniff');
    if ($downloadName !== null) {
        header('Content-Disposition: attachment; filename="' . addcslashes($downloadName, '"\\') . '"');
    }
    while (ob_get_level() > 0) ob_end_clean();
    $fh = fopen($pfad, 'rb');
    fseek($fh, $start);
    $rest = $end - $start + 1;
    while ($rest > 0 && !feof($fh) && !connection_aborted()) {
        $block = fread($fh, min(1048576, $rest));
        if ($block === false || $block === '') break;
        echo $block;
        flush();
        $rest -= strlen($block);
    }
    fclose($fh);
}

/**
 * Streamt ein Bild oder Video (binär), per GET als Quelle für <img>/<video> nutzbar
 *
 * @param int $data['id'] Bild oder Video
 * @param int $data['thumb'] 1 = Vorschaubild (480 px breit; beim Video ein Standbild)
 * @param int $data['download'] 1 = als Download ausliefern
 * @testdata {"id": 1, "thumb": 1}
 */
function getOrderImage($data) {
    $db = DbhCompany::begin();
    $id = intval($data['id'] ?? 0);
    $row = $id > 0 ? $db->getOne(_oiSelectSql('i.id = :id'), [':id' => $id]) : null;
    $path = $row ? _oiAbs($row) : '';
    if ($row && is_file($path) && !empty($data['thumb'])) {
        if ($row['media_type'] === 'video') {
            // Ohne ffmpeg gibt es kein Standbild: 404, die Kachel zeigt dann ein Symbol
            $poster = ovPosterPath($path);
            $path = is_file($poster) ? $poster : (string)ovMakePoster($path);
        } else {
            $path = _oiThumb($path) ?? $path;
        }
    }
    if (!$row || $path === '' || !is_file($path)) {
        http_response_code(404);
        header('Content-Type: text/plain');
        echo 'Datei nicht gefunden';
        exit;
    }
    // Die Adresse trägt eine Versionsangabe (Dateiname, Bearbeitungsstand):
    // unter ihr ändert sich der Inhalt nicht
    _oiStream($path, 'private, max-age=86400', !empty($data['download']) ? basename($path) : null);
    exit;
}

// ── Versand ──────────────────────────────────────────────────────────────

/**
 * Empfänger und Versandwege für die Bilder und Videos eines Auftrags
 *
 * Eine Abfrage: Kunde, Kennzeichen, seine Rufnummern (zuerst die, mit der er
 * zuletzt per WhatsApp geschrieben hat) und E-Mail-Adressen, verknüpfter
 * Telegram-Chat sowie welche Wege eingerichtet sind. limits nennt die Grenzen
 * der Dienste je Datei.
 *
 * @param int $data['oe_id'] Auftrag
 * @testdata {"oe_id": 1}
 */
function getOrderMediaSendOptions($data) {
    $db = DbhCompany::begin();
    $oeId = intval($data['oe_id'] ?? 0);
    if ($oeId <= 0) {
        resultInfo(false, 'VALIDATION_ERROR', 'oe_id ist erforderlich');
        return;
    }
    $row = $db->getOne(
        "WITH cfg AS (
            SELECT key, btrim(COALESCE(value, '')) AS value FROM defaults_oserp
             WHERE key IN ('whatsapp_access_token', 'whatsapp_phone_number_id', 'telegram_enabled', 'telegram_bot_token',
                           'sms_api_key', 'sms_link_days', 'email_smtp_host', 'email_max_message_size_mb')
         ),
         phones AS (
            SELECT DISTINCT ON (right(regexp_replace(p.number, '[^0-9]', '', 'g'), 9)) p.number, p.label, p.prio
              FROM oe o
              JOIN customer c ON c.id = o.customer_id
              CROSS JOIN LATERAL (
                  SELECT w.phone_number AS number, 'WhatsApp' AS label, 0 AS prio
                    FROM (SELECT m.phone_number FROM whatsapp_messages m WHERE m.customer_id = c.id ORDER BY m.itime DESC LIMIT 1) w
                  UNION ALL
                  SELECT btrim(c.phone), '', 1
                  UNION ALL
                  SELECT btrim(e->>'number'), COALESCE(e->>'label', ''), 2
                    FROM customer_ext ce
                    CROSS JOIN LATERAL jsonb_array_elements(CASE WHEN jsonb_typeof(ce.phone_numbers) = 'array' THEN ce.phone_numbers ELSE '[]'::jsonb END) e
                   WHERE ce.customer_id = c.id
                  UNION ALL
                  SELECT btrim(n), btrim(concat_ws(' ', k.cp_givenname, k.cp_name)), 3
                    FROM contacts k
                    CROSS JOIN LATERAL unnest(ARRAY[k.cp_mobile1, k.cp_mobile2, k.cp_phone1, k.cp_phone2]) n
                   WHERE k.cp_cv_id = c.id
              ) p
             WHERE o.id = :oe_id AND length(regexp_replace(COALESCE(p.number, ''), '[^0-9]', '', 'g')) >= 6
             ORDER BY right(regexp_replace(p.number, '[^0-9]', '', 'g'), 9), p.prio
         ),
         emails AS (
            SELECT DISTINCT ON (lower(m.email)) m.email, m.label, m.prio
              FROM oe o
              JOIN customer c ON c.id = o.customer_id
              CROSS JOIN LATERAL (
                  SELECT btrim(a) AS email, '' AS label, 1 AS prio
                    FROM regexp_split_to_table(COALESCE(c.email, ''), '\\s*[;,]\\s*') a
                  UNION ALL
                  SELECT btrim(e->>'email'), COALESCE(e->>'label', ''), 2
                    FROM customer_ext ce
                    CROSS JOIN LATERAL jsonb_array_elements(CASE WHEN jsonb_typeof(ce.emails) = 'array' THEN ce.emails ELSE '[]'::jsonb END) e
                   WHERE ce.customer_id = c.id
                  UNION ALL
                  SELECT btrim(k.cp_email), btrim(concat_ws(' ', k.cp_givenname, k.cp_name)), 3
                    FROM contacts k WHERE k.cp_cv_id = c.id
              ) m
             WHERE o.id = :oe_id AND m.email LIKE '%_@_%'
             ORDER BY lower(m.email), m.prio
         )
         SELECT o.id AS oe_id, o.ordnumber, o.customer_id, c.name AS customer_name, car.c_ln AS plate,
                COALESCE((SELECT json_agg(json_build_object('value', number, 'label', label) ORDER BY prio, number) FROM phones), '[]') AS phones,
                COALESCE((SELECT json_agg(json_build_object('value', email, 'label', label) ORDER BY prio, email) FROM emails), '[]') AS emails,
                (SELECT NULLIF(btrim(ce.telegram_chat_id), '') FROM customer_ext ce WHERE ce.customer_id = c.id) AS telegram_chat_id,
                json_build_object(
                    'whatsapp', COALESCE((SELECT value <> '' FROM cfg WHERE key = 'whatsapp_access_token'), false)
                            AND COALESCE((SELECT value <> '' FROM cfg WHERE key = 'whatsapp_phone_number_id'), false),
                    'telegram', COALESCE((SELECT value = '1' FROM cfg WHERE key = 'telegram_enabled'), false)
                            AND COALESCE((SELECT value <> '' FROM cfg WHERE key = 'telegram_bot_token'), false),
                    'sms',      COALESCE((SELECT value <> '' FROM cfg WHERE key = 'sms_api_key'), false),
                    'email',    COALESCE((SELECT value <> '' FROM cfg WHERE key = 'email_smtp_host'), false)
                            OR EXISTS (SELECT 1 FROM employee_config_oserp ec
                                        WHERE ec.employee_id = CAST(:employee_id AS int) AND ec.key = 'email_smtp_host' AND btrim(COALESCE(ec.value, '')) <> '')
                ) AS channels,
                COALESCE((SELECT NULLIF(value, '') FROM cfg WHERE key = 'sms_link_days'), '90') AS sms_link_days,
                COALESCE((SELECT NULLIF(value, '') FROM cfg WHERE key = 'email_max_message_size_mb'), '0') AS email_max_message_size_mb
           FROM oe o
           LEFT JOIN customer c ON c.id = o.customer_id
           LEFT JOIN oe_ext x ON x.oe_id = o.id
           LEFT JOIN cars_lxcars car ON car.c_id = x.c_id
          WHERE o.id = :oe_id",
        [':oe_id' => $oeId, ':employee_id' => intval($_SESSION['employee_id'] ?? 0) ?: null]
    );
    if (!$row) {
        resultInfo(false, 'ORDER_NOT_FOUND', 'Auftrag nicht gefunden');
        return;
    }
    foreach (['phones', 'emails', 'channels'] as $feld) {
        $row[$feld] = json_decode((string)$row[$feld], true);
    }
    $row['limits'] = OI_SEND_LIMITS;
    resultInfo(true, '', ['results' => $row]);
}

/**
 * Sendefunktion aufrufen, die per resultInfo antwortet, und ihre Antwort lesen
 *
 * @param callable $fn Sendefunktion
 * @param array $data Aufrufdaten
 * @return array [Erfolg, Fehlertext]
 */
function _oiCapture(callable $fn, array $data): array {
    ob_start();
    try {
        $fn($data);
    } catch (Throwable $e) {
        ob_end_clean();
        return [false, $e->getMessage()];
    }
    $res = json_decode((string)ob_get_clean(), true);
    if (is_array($res) && !empty($res['success'])) {
        return [true, ''];
    }
    $payload = $res['payload'] ?? null;
    $text = is_string($payload) ? $payload : (is_array($payload) && !empty($payload['error']) ? (string)$payload['error'] : (string)($res['text'] ?? 'Versand fehlgeschlagen'));
    return [false, $text];
}

/**
 * Sendet Bilder und Videos eines Auftrags an den Kunden
 *
 * Die Dateien gehen vom Server aus an den Dienst, nichts wandert durch den
 * Browser. WhatsApp und Telegram bekommen jede Datei als eigene Nachricht
 * (der Text steht an der ersten), E-Mail alle als Anhang einer Nachricht,
 * SMS je Datei einen Link (gültig sms_link_days Tage). Dateien über der
 * Grenze des Dienstes werden vorab abgelehnt (OI_SEND_LIMITS).
 *
 * @param int $data['oe_id'] Auftrag
 * @param int[] $data['ids'] Bilder/Videos des Auftrags
 * @param string $data['channel'] whatsapp | telegram | sms | email
 * @param string $data['to'] Rufnummer bzw. E-Mail-Adresse (Telegram: leer, der verknüpfte Chat des Kunden)
 * @param string $data['message'] Begleittext (optional)
 * @param string $data['subject'] Betreff (nur E-Mail)
 * @param int $data['employee_id'] Absender (kommt aus dem Store)
 * @testdata {"oe_id": 1, "ids": [1], "channel": "whatsapp", "to": "+491234567890", "message": "Bilder zu Ihrem Fahrzeug"}
 */
function sendOrderMedia($data) {
    $db = DbhCompany::begin();
    $oeId = intval($data['oe_id'] ?? 0);
    $ids = array_values(array_unique(array_filter(array_map('intval', (array)($data['ids'] ?? [])), fn($id) => $id > 0)));
    $channel = (string)($data['channel'] ?? '');
    $to = trim((string)($data['to'] ?? ''));
    $message = trim((string)($data['message'] ?? ''));
    if ($oeId <= 0 || !$ids || !in_array($channel, ['whatsapp', 'telegram', 'sms', 'email'], true)) {
        resultInfo(false, 'VALIDATION_ERROR', 'oe_id, ids und channel sind erforderlich');
        return;
    }
    if ($to === '' && $channel !== 'telegram') {
        resultInfo(false, 'VALIDATION_ERROR', 'Empfänger fehlt');
        return;
    }

    // Die Dateien in der Reihenfolge des Auftrags, mit Kunde und Telegram-Chat
    $rows = $db->getAll(
        "SELECT m.*, o.customer_id, o.ordnumber,
                (SELECT NULLIF(btrim(ce.telegram_chat_id), '') FROM customer_ext ce WHERE ce.customer_id = o.customer_id) AS telegram_chat_id,
                (SELECT COALESCE(NULLIF(btrim(value), ''), '0') FROM defaults_oserp WHERE key = 'email_max_message_size_mb') AS email_max_mb
           FROM (" . _oiSelectSql('i.oe_id = :oe_id AND i.id = ANY(CAST(:ids AS int[]))') . ") m
           JOIN oe o ON o.id = m.oe_id
          ORDER BY m.created_at, m.id",
        [':oe_id' => $oeId, ':ids' => '{' . implode(',', $ids) . '}']
    ) ?: [];
    if (count($rows) !== count($ids)) {
        resultInfo(false, 'NOT_FOUND', 'Mindestens eine Datei gehört nicht zu diesem Auftrag');
        return;
    }
    $customerId = intval($rows[0]['customer_id']);
    $files = [];
    foreach ($rows as $row) {
        $abs = _oiAbs($row);
        if (!is_file($abs)) {
            resultInfo(false, 'NOT_FOUND', 'Datei fehlt auf dem Server: ' . $row['filename']);
            return;
        }
        $size = filesize($abs);
        $limit = OI_SEND_LIMITS[$channel][$row['media_type']] ?? 0;
        if ($limit > 0 && $size > $limit) {
            resultInfo(false, 'FILE_TOO_LARGE', $row['filename'] . ' ist mit ' . fmFormatSize($size) . ' zu groß für diesen Weg (höchstens ' . fmFormatSize($limit) . ')');
            return;
        }
        $files[] = ['id' => intval($row['id']), 'abs' => $abs, 'rel' => $row['rel_dir'] . '/' . basename($abs), 'name' => basename($abs), 'size' => $size];
    }
    @set_time_limit(300);

    $failed = [];
    if ($channel === 'whatsapp') {
        require_once dirname(__DIR__) . '/whatsapp/whatsapp.php';
        foreach ($files as $n => $f) {
            [$ok, $fehler] = _oiCapture('sendWhatsAppChatDocument', [
                'to' => $to,
                'message' => $n === 0 ? $message : '',
                'customer_id' => $customerId,
                'document_base64' => base64_encode((string)file_get_contents($f['abs'])),
                'filename' => $f['name'],
                'employee_id' => $data['employee_id'] ?? null,
            ]);
            if (!$ok) $failed[] = ['id' => $f['id'], 'error' => $fehler];
        }
    } elseif ($channel === 'telegram') {
        require_once dirname(__DIR__) . '/sms/sms_lib.php';
        require_once dirname(__DIR__) . '/telegram/telegram_lib.php';
        $chatId = (string)($rows[0]['telegram_chat_id'] ?? '');
        if ($chatId === '') {
            resultInfo(false, 'TELEGRAM_NOT_LINKED', 'Kunde ist nicht mit Telegram verknüpft');
            return;
        }
        foreach ($files as $n => $f) {
            $res = tgDeliver($db, $chatId, $n === 0 ? $message : '', [
                'customer_id' => $customerId ?: null,
                'employee_id' => $data['employee_id'] ?? null,
                'media_url' => $f['rel'],
                'media_name' => $f['name'],
            ]);
            if (empty($res['success'])) $failed[] = ['id' => $f['id'], 'error' => (string)($res['error'] ?? 'Telegram-Fehler')];
        }
    } elseif ($channel === 'sms') {
        require_once dirname(__DIR__) . '/sms/sms_lib.php';
        foreach ($files as $n => $f) {
            $res = smsDeliver($db, $to, ($n === 0 && $message !== '' ? $message . "\n" : '') . '{link}', [
                'customer_id' => $customerId ?: null,
                'source' => 'faktura',
                'employee_id' => $data['employee_id'] ?? null,
                'media_url' => $f['rel'],
                'media_name' => $f['name'],
                'record_table' => 'oe',
                'record_id' => $oeId,
                // Der Antwort-Hinweis nur einmal, nicht unter jedem Link
                'reply_hint' => $n === count($files) - 1,
            ]);
            if (empty($res['success'])) $failed[] = ['id' => $f['id'], 'error' => (string)($res['error'] ?? 'SMS-Fehler')];
        }
    } else {
        require_once dirname(__DIR__) . '/email/imap.class.php';
        require_once dirname(__DIR__) . '/email/smtp.class.php';
        require_once dirname(__DIR__) . '/email/email.php';
        // Anhänge wachsen in der E-Mail um ein gutes Drittel (Base64)
        $maxMb = floatval(str_replace(',', '.', (string)($rows[0]['email_max_mb'] ?? '0'))) ?: 20.0;
        $summe = array_sum(array_column($files, 'size')) * 1.37;
        if ($summe > $maxMb * 1024 * 1024) {
            resultInfo(false, 'FILE_TOO_LARGE', 'Die Auswahl ist mit ' . fmFormatSize((int)$summe) . ' zu groß für eine E-Mail (höchstens ' . fmFormatSize((int)($maxMb * 1024 * 1024)) . ') – weniger Dateien wählen oder als SMS-Link senden');
            return;
        }
        $attachments = [];
        foreach ($files as $f) {
            $attachments[] = [
                'filename' => $f['name'],
                'content_base64' => base64_encode((string)file_get_contents($f['abs'])),
                'content_type' => _oiMime($f['abs']),
            ];
        }
        [$ok, $fehler] = _oiCapture('sendEmail', [
            'to' => [['email' => $to, 'name' => '']],
            'subject' => trim((string)($data['subject'] ?? '')),
            'body_html' => nl2br(htmlspecialchars($message)),
            'body_text' => $message,
            'attachments' => $attachments,
            'record_type' => 'sales_order',
            'record_table' => 'oe',
            'record_id' => $oeId,
            'employee_id' => $data['employee_id'] ?? null,
        ]);
        if (!$ok) {
            foreach ($files as $f) $failed[] = ['id' => $f['id'], 'error' => $fehler];
        }
    }

    $sent = count($files) - count($failed);
    if ($sent === 0) {
        resultInfo(false, 'SEND_FAILED', (string)($failed[0]['error'] ?? 'Versand fehlgeschlagen'));
        return;
    }
    resultInfo(true, '', ['results' => ['sent' => $sent, 'failed' => $failed]]);
}
