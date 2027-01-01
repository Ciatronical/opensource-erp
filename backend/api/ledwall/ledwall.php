<?php
// backend/api/ledwall/ledwall.php
//
// Schnittstelle der Erweiterung „LED-Anzeige“: Anzeigen, Seiten und Mediathek
// pflegen, die Seiten als Programm auf die Steuerkarte übertragen, Zustand und
// Einstellungen der Karte (Helligkeit, Ein/Aus, Uhr) lesen und setzen.
//
// Die Daten liegen in ledwall_devices, ledwall_pages, ledwall_areas und
// ledwall_files; gelesen und geschrieben wird über die Funktionen aus
// backend/upstall/ledwall/company_schema.sql, die den vollständigen Stand als
// ein JSON-Objekt liefern. Die Dateien der Mediathek liegen im Datenverzeichnis
// der Firma unter ledwall/.

require_once __DIR__.'/../lib/extensions.php';

/**
 * Gemeinsame Helfer der LED-Anzeige (bewusst in einer Klasse: der Verteiler
 * ruft jede freie Funktion als Aktion auf)
 */
class LedwallApi {

    /** Grösste Datei der Mediathek in Bytes */
    const MAX_FILESIZE = 536870912;

    /** Kantenlängen der Vorschaubilder der Mediathek in Pixeln */
    const THUMB_WIDTH = 320;
    const THUMB_HEIGHT = 96;

    /** Testbilder in der Reihenfolge, in der sie durchlaufen */
    const TEST_PATTERNS = ['red', 'green', 'blue', 'white', 'grid'];

    /**
     * Firmen-Datenbank; bricht ab, wenn die Erweiterung nicht aktiv ist
     *
     * @return ApiDatabase
     */
    public static function db() {
        $db = DbhCompany::begin();
        if (!isExtensionActive($db, 'ledwall')) {
            throw new ApiError('EXTENSION_INACTIVE', 'Die Erweiterung LED-Anzeige ist für diese Firma nicht aktiviert');
        }
        return $db;
    }

    /**
     * Führt eine Abfrage aus, die genau ein JSON-Objekt in der Spalte result liefert
     *
     * @param object $db ApiDatabase
     * @param string $query Abfrage mit Spalte result
     * @param array $params Platzhalter
     * @return mixed dekodiertes JSON
     */
    public static function json($db, string $query, array $params = []) {
        $row = $db->getOne($query, $params);
        return json_decode($row['result'] ?? 'null', true);
    }

    /**
     * Netzwerkadresse aus dem Request: IP-Adresse oder Hostname, ohne Port und ohne Protokoll
     *
     * @param mixed $value Eingabe
     * @return string geprüfte Adresse
     */
    public static function host($value): string {
        $host = trim((string)$value);
        $valid = filter_var($host, FILTER_VALIDATE_IP, FILTER_FLAG_IPV4) !== false
            || (strlen($host) <= 253 && preg_match('/^(?=.*[a-z])[a-z0-9]([a-z0-9-]*[a-z0-9])?(\.[a-z0-9]([a-z0-9-]*[a-z0-9])?)*$/i', $host));
        if (!$valid) {
            throw new ApiError('LEDWALL_HOST_INVALID', 'Die Adresse der Anzeige muss eine IP-Adresse oder ein Hostname sein');
        }
        return $host;
    }

    /**
     * Steuerkarte einer gespeicherten Anzeige
     *
     * @param object $db ApiDatabase
     * @param mixed $id ID der Anzeige
     * @return array card (HuiduLedCard), ledwall_device (host, model, width, height)
     */
    public static function card($db, $id): array {
        $ledwall_device = $db->getOne("SELECT host, model, width, height FROM ledwall_devices WHERE id = :id", [':id' => (int)$id]);
        if (!$ledwall_device) {
            throw new ApiError('DATA_NOT_FOUND', 'Die Anzeige gibt es nicht');
        }
        return ['card' => new HuiduLedCard(self::host($ledwall_device['host'])), 'ledwall_device' => $ledwall_device];
    }

    /**
     * Führt einen Vorgang aus und meldet Fehler der Karte und der Aufbereitung als API-Fehler
     *
     * @param callable $work Vorgang
     * @return mixed Ergebnis des Vorgangs
     */
    public static function run(callable $work) {
        try {
            return $work();
        } catch (HuiduException | LedwallMediaException $e) {
            throw new ApiError($e->errorCode, $e->getMessage());
        }
    }

    /**
     * Ordner der Mediathek im Datenverzeichnis der Firma; wird bei Bedarf angelegt
     *
     * @return string Pfad
     */
    public static function mediaDir(): string {
        $dir = fmDataDir().'/ledwall';
        if (!is_dir($dir)) {
            fmMkdir($dir);
        }
        LedwallMedia::$dir = $dir;
        return $dir;
    }

    /**
     * Angaben, die das Setzen der Inhalte braucht: Zeitzone des Standorts,
     * Sprache der Wochentage und die Einheiten des Countdowns in der Sprache
     * der Oberfläche
     *
     * @param array $data Request mit locale und labels (day, hour, minute, second)
     * @return array zone, locale, labels
     */
    public static function context(array $data): array {
        $labels = [];
        foreach (['day', 'hour', 'minute', 'second'] as $unit) {
            $label = trim((string)(((array)($data['labels'] ?? []))[$unit] ?? ''));
            if ($label !== '') {
                $labels[$unit] = mb_substr($label, 0, 12);
            }
        }
        $locale = (string)($data['locale'] ?? '');
        return [
            'zone' => new DateTimeZone(date_default_timezone_get()),
            'locale' => preg_match('/^[a-z]{2}([_-][A-Za-z]{2})?$/', $locale) ? $locale : 'de',
            'labels' => $labels,
        ];
    }

    /**
     * Bild als Data-URL für die Oberfläche
     *
     * @param GdImage $image Bild
     * @param bool $jpeg true = JPEG (kleiner, für Fotos), false = PNG
     * @return string Data-URL
     */
    public static function dataUrl(GdImage $image, bool $jpeg = false): string {
        ob_start();
        $jpeg ? imagejpeg($image, null, 80) : imagepng($image);
        return 'data:image/'.($jpeg ? 'jpeg' : 'png').';base64,'.base64_encode((string)ob_get_clean());
    }

    /**
     * Zeitplan-Einträge aus dem Request prüfen
     *
     * @param mixed $items Liste von Einträgen
     * @param string[] $times Namen der Uhrzeit-Felder (HH:MM)
     * @return array geprüfte Einträge
     */
    public static function items($items, array $times): array {
        $result = [];
        foreach ((array)$items as $item) {
            $entry = [];
            foreach ($times as $key) {
                if (!preg_match('/^([01]\d|2[0-3]):[0-5]\d(:[0-5]\d)?$/', (string)($item[$key] ?? ''))) {
                    throw new ApiError('VALIDATION_ERROR', 'Uhrzeiten müssen als HH:MM angegeben sein');
                }
                $entry[$key] = (string)$item[$key];
            }
            if (isset($item['percent'])) {
                $entry['percent'] = max(1, min(100, (int)$item['percent']));
            }
            $result[] = $entry;
        }
        return $result;
    }
}

/**
 * Alle LED-Anzeigen der Firma mit ihren Seiten und Bereichen, dazu die Mediathek
 *
 * @testdata {}
 */
function getLedwall($data) {
    $db = LedwallApi::db();
    resultInfo(true, '', ['results' => LedwallApi::json($db, "SELECT ledwall_overview() AS result")]);
}

/**
 * Legt eine LED-Anzeige an oder ändert sie
 *
 * Verbindet sich dabei mit der Steuerkarte und liest Gerätekennung, Modell und
 * Grösse der Anzeige. Antwortet die Karte nicht, wird nichts gespeichert.
 *
 * @param int $data['id'] ID der Anzeige (leer = neu)
 * @param string $data['name'] Bezeichnung
 * @param string $data['host'] IP-Adresse oder Hostname der Steuerkarte
 * @testdata {"id": 1, "name": "Leuchtreklame", "host": "192.168.178.211"}
 */
function saveLedwallDevice($data) {
    $db = LedwallApi::db();
    $name = trim((string)($data['name'] ?? ''));
    if ($name === '') throw new ApiError('VALIDATION_ERROR', 'Die Anzeige braucht eine Bezeichnung');
    $host = LedwallApi::host($data['host'] ?? '');

    $ledwall_device = LedwallApi::run(function () use ($host) {
        $card = new HuiduLedCard($host);
        $device_id = $card->deviceId();
        $size = getimagesizefromstring($card->screenshot());
        if (!$size) throw new HuiduException('LEDWALL_NO_SCREENSHOT', 'Die Grösse der Anzeige liess sich nicht lesen');
        return ['device_id' => $device_id, 'model' => strtok($device_id, '-'), 'width' => $size[0], 'height' => $size[1]];
    });

    $result = LedwallApi::json($db, "SELECT ledwall_device_save(CAST(:ledwall_device AS jsonb)) AS result", [
        ':ledwall_device' => json_encode($ledwall_device + ['id' => (int)($data['id'] ?? 0), 'name' => $name, 'host' => $host]),
    ]);
    resultInfo(true, '', ['results' => $result]);
}

/**
 * Löscht eine LED-Anzeige samt ihren Seiten (die Anzeige selbst zeigt weiter, was zuletzt gesendet wurde)
 *
 * @param int $data['id'] ID der Anzeige
 * @testdata {"id": 1}
 */
function deleteLedwallDevice($data) {
    $db = LedwallApi::db();
    $result = LedwallApi::json($db, "SELECT ledwall_device_delete(CAST(:id AS integer)) AS result", [':id' => (int)($data['id'] ?? 0)]);
    resultInfo(true, '', ['results' => $result]);
}

/**
 * Legt eine Seite an oder ändert sie samt ihren Bereichen
 *
 * Eine Seite besteht aus Bereichen nebeneinander; jeder zeigt einen Inhalt
 * (kind): text, image (Bild oder Animation), video, clock, countdown oder qr.
 * Bereiche ohne id werden angelegt, Bereiche, die in der Liste fehlen, gelöscht.
 *
 * @param int $data['id'] ID der Seite (leer = neu, kommt ans Ende)
 * @param int $data['ledwall_device_id'] ID der Anzeige (bei neuer Seite)
 * @param string $data['name'] Bezeichnung der Seite
 * @param bool $data['active'] Seite wird gesendet
 * @param string $data['weekdays'] Wochentage als sieben Zeichen 0/1, Montag zuerst
 * @param string $data['time_from'] Läuft täglich ab (HH:MM, leer = ganztägig)
 * @param string $data['time_to'] Läuft täglich bis (HH:MM)
 * @param string $data['date_from'] Läuft ab dem Tag (JJJJ-MM-TT, leer = ohne Grenze)
 * @param string $data['date_to'] Läuft bis einschliesslich dem Tag
 * @param string $data['border'] Rahmen: none, static, rotate oder twinkle
 * @param string $data['border_color'] Farbe des Rahmens als #rrggbb
 * @param string $data['border_color2'] Zweite Farbe des Rahmens (leer = aus)
 * @param int $data['border_width'] Stärke des Rahmens in Pixeln
 * @param int $data['border_speed'] Tempo des Rahmens, 1 = langsam bis 5 = schnell
 * @param array $data['ledwall_areas'] Bereiche von links nach rechts mit den Spalten von ledwall_areas
 * @testdata {"id": 1, "ledwall_device_id": 1, "name": "Begrüssung", "active": true, "weekdays": "1111111", "time_from": "", "time_to": "", "date_from": "", "date_to": "", "border": "none", "border_color": "#ffff00", "border_color2": "", "border_width": 6, "border_speed": 3, "ledwall_areas": [{"kind": "text", "text": "Herzlich willkommen", "color": "#ffff00", "bold": true, "align": "center", "motion": "none", "speed": 3, "animation": "none", "effect_in": 0, "effect_out": 0, "effect_speed": 3, "hold_seconds": 5}]}
 */
function saveLedwallPage($data) {
    $db = LedwallApi::db();
    $ledwall_page = array_intersect_key($data, array_flip([
        'id', 'ledwall_device_id', 'name', 'active', 'weekdays', 'time_from', 'time_to', 'date_from', 'date_to',
        'border', 'border_color', 'border_color2', 'border_width', 'border_speed', 'ledwall_areas',
    ]));
    $result = LedwallApi::json($db, "SELECT ledwall_page_save(CAST(:ledwall_page AS jsonb)) AS result", [
        ':ledwall_page' => json_encode($ledwall_page),
    ]);
    resultInfo(true, '', ['results' => $result]);
}

/**
 * Löscht eine Seite samt ihren Bereichen
 *
 * @param int $data['id'] ID der Seite
 * @testdata {"id": 1}
 */
function deleteLedwallPage($data) {
    $db = LedwallApi::db();
    $result = LedwallApi::json($db, "SELECT ledwall_page_delete(CAST(:id AS integer)) AS result", [':id' => (int)($data['id'] ?? 0)]);
    resultInfo(true, '', ['results' => $result]);
}

/**
 * Verdoppelt eine Seite samt ihren Bereichen; die Kopie steht direkt dahinter
 *
 * @param int $data['id'] ID der Seite
 * @testdata {"id": 1}
 */
function copyLedwallPage($data) {
    $db = LedwallApi::db();
    $result = LedwallApi::json($db, "SELECT ledwall_page_copy(CAST(:id AS integer)) AS result", [':id' => (int)($data['id'] ?? 0)]);
    resultInfo(true, '', ['results' => $result]);
}

/**
 * Setzt die Abspielreihenfolge der Seiten einer Anzeige
 *
 * @param array $data['ids'] IDs der Seiten in neuer Reihenfolge
 * @testdata {"ids": [2, 1, 3]}
 */
function saveLedwallPageOrder($data) {
    $db = LedwallApi::db();
    $ids = array_values(array_map('intval', (array)($data['ids'] ?? [])));
    $result = LedwallApi::json($db, "SELECT ledwall_page_order(CAST(:ids AS jsonb)) AS result", [':ids' => json_encode($ids)]);
    resultInfo(true, '', ['results' => $result]);
}

/**
 * Nimmt ein Stück einer Datei für die Mediathek entgegen (Bild, GIF-Animation oder Video)
 *
 * Grosse Dateien kommen in Stücken (multipart, Feld „file"), weil ein einzelner
 * Request am Upload-Limit des Servers scheitern würde. Die Stücke sammeln sich
 * unter .uploads/ im Datenverzeichnis. Mit dem letzten Stück (last = 1) wird
 * die Datei geprüft, in die Mediathek gelegt und eingetragen.
 *
 * @param string $data['upload_id'] Kennung des Uploads (32 Hex-Zeichen, vom Frontend gewürfelt)
 * @param int $data['offset'] Position des Stücks in der Datei (Bytes)
 * @param int $data['total_size'] Grösse der ganzen Datei (Bytes)
 * @param int $data['last'] 1 = letztes Stück
 * @param string $data['name'] Name der Datei für die Mediathek (beim letzten Stück)
 * @testdata {"upload_id": "0123456789abcdef0123456789abcdef", "offset": 0, "total_size": 1048576, "last": 1, "name": "Logo.png"}
 */
function uploadLedwallFile($data) {
    $db = LedwallApi::db();
    $upload_id = (string)($data['upload_id'] ?? '');
    $offset = (int)($data['offset'] ?? 0);
    $total = (int)($data['total_size'] ?? 0);
    if (!preg_match('/^[a-f0-9]{32}$/', $upload_id) || $offset < 0) {
        throw new ApiError('VALIDATION_ERROR', 'upload_id ist erforderlich');
    }
    if ($total > LedwallApi::MAX_FILESIZE) {
        throw new ApiError('FILE_TOO_LARGE', 'Die Datei ist grösser als 512 MB');
    }
    $file = $_FILES['file'] ?? null;
    if (!$file || ($file['error'] ?? UPLOAD_ERR_NO_FILE) !== UPLOAD_ERR_OK) {
        throw new ApiError('UPLOAD_ERROR', 'Die Datei ist nicht angekommen');
    }

    $media_dir = LedwallApi::mediaDir();
    $upload_dir = fmDataDir().'/.uploads';
    if (!is_dir($upload_dir)) fmMkdir($upload_dir);
    $part = $upload_dir.'/ledwall-'.$upload_id.'.part';
    if ($offset === 0) {
        // Reste abgebrochener Uploads vom Vortag wegräumen
        foreach (glob($upload_dir.'/ledwall-*.part') ?: [] as $old) {
            if (filemtime($old) < time() - 86400) @unlink($old);
        }
    } else {
        clearstatcache(true, $part);
        if (!is_file($part) || filesize($part) !== $offset) {
            @unlink($part);
            throw new ApiError('UPLOAD_OUT_OF_SYNC', 'Der Upload ist aus dem Tritt geraten – bitte die Datei erneut hochladen');
        }
    }
    $in = fopen($file['tmp_name'], 'rb');
    $out = fopen($part, $offset === 0 ? 'wb' : 'ab');
    $ok = $in && $out && stream_copy_to_stream($in, $out) !== false;
    if ($in) fclose($in);
    if ($out) fclose($out);
    clearstatcache(true, $part);
    $size = $ok ? filesize($part) : 0;
    if (!$ok || $size > LedwallApi::MAX_FILESIZE) {
        @unlink($part);
        throw new ApiError($ok ? 'FILE_TOO_LARGE' : 'SAVE_FAILED', $ok ? 'Die Datei ist grösser als 512 MB' : 'Die Datei liess sich nicht speichern');
    }
    if (empty($data['last'])) {
        resultInfo(true, '', ['results' => ['offset' => $size]]);
        return;
    }

    // Letztes Stück: prüfen und in die Mediathek legen
    try {
        if ($total > 0 && $size !== $total) {
            throw new ApiError('UPLOAD_OUT_OF_SYNC', 'Die Datei ist unvollständig angekommen – bitte erneut hochladen');
        }
        $probe = LedwallApi::run(fn() => LedwallMedia::probe($part));
        $filename = bin2hex(random_bytes(8)).'.'.$probe['extension'];
        if (!@rename($part, $media_dir.'/'.$filename)) {
            throw new ApiError('SAVE_FAILED', 'Die Datei liess sich nicht speichern');
        }
        @chmod($media_dir.'/'.$filename, 0664);
    } finally {
        @unlink($part);
    }

    $name = trim(pathinfo(basename((string)($data['name'] ?? '')), PATHINFO_FILENAME));
    $result = LedwallApi::json($db, "SELECT ledwall_file_save(CAST(:ledwall_file AS jsonb)) AS result", [
        ':ledwall_file' => json_encode([
            'name' => $name !== '' ? mb_substr($name, 0, 120) : $filename,
            'kind' => $probe['kind'], 'filename' => $filename,
            'width' => $probe['width'], 'height' => $probe['height'],
            'duration' => $probe['duration'], 'filesize' => $size,
        ]),
    ]);
    resultInfo(true, '', ['results' => $result]);
}

/**
 * Löscht eine Datei aus der Mediathek; Bereiche, die sie zeigen, verlieren ihren Inhalt
 *
 * @param int $data['id'] ID der Datei
 * @testdata {"id": 1}
 */
function deleteLedwallFile($data) {
    $db = LedwallApi::db();
    $result = LedwallApi::json($db, "SELECT ledwall_file_delete(CAST(:id AS integer)) AS result", [':id' => (int)($data['id'] ?? 0)]);
    if (!empty($result['filename'])) {
        LedwallApi::mediaDir();
        LedwallMedia::forget($result['filename']);
        @unlink(LedwallMedia::path($result['filename']));
    }
    unset($result['filename']);
    resultInfo(true, '', ['results' => $result]);
}

/**
 * Vorschaubild einer Datei der Mediathek (bei Animation und Video ein Standbild)
 *
 * @param int $data['id'] ID der Datei
 * @testdata {"id": 1}
 */
function getLedwallFileThumbnail($data) {
    $db = LedwallApi::db();
    $ledwall_file = $db->getOne("SELECT kind, filename FROM ledwall_files WHERE id = :id", [':id' => (int)($data['id'] ?? 0)]);
    if (!$ledwall_file) throw new ApiError('DATA_NOT_FOUND', 'Die Datei gibt es nicht');
    LedwallApi::mediaDir();
    $path = LedwallMedia::path($ledwall_file['filename']);
    if (!is_file($path)) throw new ApiError('LEDWALL_FILE_MISSING', 'Die Datei fehlt auf dem Server');

    $image = LedwallApi::run(fn() => $ledwall_file['kind'] === 'video'
        ? LedwallMedia::poster($path, LedwallApi::THUMB_WIDTH, LedwallApi::THUMB_HEIGHT)
        : LedwallMedia::fit($path, LedwallApi::THUMB_WIDTH, LedwallApi::THUMB_HEIGHT, 'contain', '#000000'));
    resultInfo(true, '', ['results' => ['image' => LedwallApi::dataUrl($image, true)]]);
}

/**
 * Vorschau einer gespeicherten Seite: das Bild, das im ersten Augenblick auf der Anzeige steht
 *
 * Laufschrift zeigt ihren Anfang, belebter Text sein volles Bild, ein Video
 * ein Standbild. Dazu die voraussichtliche Dauer der Seite in Sekunden.
 *
 * @param int $data['ledwall_device_id'] ID der Anzeige
 * @param int $data['ledwall_page_id'] ID der Seite
 * @param string $data['locale'] Sprache für Wochentage (z.B. de)
 * @param array $data['labels'] Einheiten des Countdowns: day, hour, minute, second
 * @testdata {"ledwall_device_id": 1, "ledwall_page_id": 1, "locale": "de", "labels": {"day": "Tage", "hour": "Std.", "minute": "Min.", "second": "Sek."}}
 */
function getLedwallPreview($data) {
    $db = LedwallApi::db();
    $ledwall_device = LedwallApi::json($db, "SELECT ledwall_program(CAST(:id AS integer), CAST(:ledwall_page_id AS integer)) AS result", [
        ':id' => (int)($data['ledwall_device_id'] ?? 0), ':ledwall_page_id' => (int)($data['ledwall_page_id'] ?? 0),
    ]);
    if (!$ledwall_device) throw new ApiError('DATA_NOT_FOUND', 'Die Anzeige gibt es nicht');
    LedwallApi::mediaDir();
    $context = LedwallApi::context($data);
    $width = (int)$ledwall_device['width'];
    $height = (int)$ledwall_device['height'];
    $ledwall_page = $ledwall_device['ledwall_pages'][0] ?? [];

    $result = LedwallApi::run(fn() => [
        'image' => LedwallApi::dataUrl(LedwallProgram::preview($ledwall_page, $width, $height, $context)),
        'seconds' => round(LedwallProgram::duration($ledwall_page, $width, $height, $context), 1),
    ]);
    resultInfo(true, '', ['results' => $result]);
}

/**
 * Sendet die aktiven Seiten einer Anzeige auf die Steuerkarte
 *
 * Jeder Bereich wird in seiner Grösse aufbereitet (Text als Bild, Dateien
 * eingepasst, Videos umgerechnet). Das neue Programm ersetzt alles, was die
 * Karte bisher abgespielt hat. Vorher wird die Uhr der Karte gestellt, weil
 * Zeitpläne, Uhr und Countdown nach ihr laufen. Mit ledwall_page_id geht nur
 * diese eine Seite auf die Anzeige (zum Ausprobieren, auch wenn sie nicht
 * aktiv ist); die Anzeige gilt dann weiter als ungesendet.
 *
 * @param int $data['ledwall_device_id'] ID der Anzeige
 * @param int $data['ledwall_page_id'] Nur diese Seite senden (optional)
 * @param string $data['locale'] Sprache für Wochentage (z.B. de)
 * @param array $data['labels'] Einheiten des Countdowns: day, hour, minute, second
 * @testdata {"ledwall_device_id": 1, "locale": "de", "labels": {"day": "Tage", "hour": "Std.", "minute": "Min.", "second": "Sek."}}
 */
function sendLedwall($data) {
    $db = LedwallApi::db();
    $id = (int)($data['ledwall_device_id'] ?? 0);
    $ledwall_page_id = (int)($data['ledwall_page_id'] ?? 0);
    $ledwall_device = LedwallApi::json($db, "SELECT ledwall_program(CAST(:id AS integer), CAST(:ledwall_page_id AS integer)) AS result", [
        ':id' => $id, ':ledwall_page_id' => $ledwall_page_id ?: null,
    ]);
    if (!$ledwall_device) throw new ApiError('DATA_NOT_FOUND', 'Die Anzeige gibt es nicht');
    if (!$ledwall_device['ledwall_pages']) throw new ApiError('LEDWALL_NO_PAGES', 'Es gibt keine aktive Seite mit Inhalt zum Senden');
    LedwallApi::mediaDir();
    $context = LedwallApi::context($data);

    LedwallApi::run(function () use ($ledwall_device, $context) {
        $programs = LedwallProgram::programs($ledwall_device, $context);
        $card = new HuiduLedCard(LedwallApi::host($ledwall_device['host']));
        $card->setClock($context['zone']);
        $card->sendProgram((string)$ledwall_device['model'], (int)$ledwall_device['width'], (int)$ledwall_device['height'], $programs);
    });

    if ($ledwall_page_id) {
        $result = LedwallApi::json($db, "SELECT ledwall_device_changed(CAST(:id AS integer)) AS result", [':id' => $id]);
        resultInfo(true, '', ['results' => $result]);
        return;
    }
    $result = LedwallApi::json($db, "SELECT ledwall_device_sent(CAST(:id AS integer), CAST(:read_at AS timestamp)) AS result", [
        ':id' => $id, ':read_at' => $ledwall_device['read_at'],
    ]);
    resultInfo(true, '', ['results' => $result]);
}

/**
 * Sendet Testbilder auf die Anzeige: Rot, Grün, Blau, Weiss und ein Gitter im Wechsel
 *
 * Damit lassen sich tote Bildpunkte und vertauschte Module finden. Die
 * Testbilder ersetzen das Programm der Karte, bis wieder gesendet wird.
 *
 * @param int $data['ledwall_device_id'] ID der Anzeige
 * @param int $data['seconds'] Standzeit je Testbild in Sekunden (Standard 4)
 * @testdata {"ledwall_device_id": 1, "seconds": 4}
 */
function sendLedwallTestPattern($data) {
    $db = LedwallApi::db();
    $device = LedwallApi::card($db, $data['ledwall_device_id'] ?? 0);
    $width = (int)$device['ledwall_device']['width'];
    $height = (int)$device['ledwall_device']['height'];
    $seconds = max(1, min(60, (int)($data['seconds'] ?? 4)));

    LedwallApi::run(function () use ($device, $width, $height, $seconds) {
        $programs = [];
        foreach (LedwallApi::TEST_PATTERNS as $pattern) {
            $programs[] = ['name' => 'test-'.$pattern, 'areas' => [[
                'x' => 0, 'y' => 0, 'width' => $width, 'height' => $height,
                'materials' => [['type' => 'text', 'hold' => $seconds,
                    'files' => [HuiduLedCard::file(LedwallTextImage::png(LedwallMedia::pattern($pattern, $width, $height)), 'png')]]],
            ]]];
        }
        $device['card']->sendProgram((string)$device['ledwall_device']['model'], $width, $height, $programs);
    });
    $result = LedwallApi::json($db, "SELECT ledwall_device_changed(CAST(:id AS integer)) AS result", [':id' => (int)$data['ledwall_device_id']]);
    resultInfo(true, '', ['results' => $result]);
}

/**
 * Bildschirmfoto dessen, was die Anzeige gerade zeigt, und die Seite, die gerade läuft
 *
 * @param int $data['ledwall_device_id'] ID der Anzeige
 * @testdata {"ledwall_device_id": 1}
 */
function getLedwallScreenshot($data) {
    $db = LedwallApi::db();
    $device = LedwallApi::card($db, $data['ledwall_device_id'] ?? 0);
    $result = LedwallApi::run(function () use ($device) {
        $jpeg = $device['card']->screenshot();
        // Programme heissen „page-<id>" (LedwallProgram); Testbilder und fremde Programme ergeben keine Seite
        $ledwall_page_id = preg_match('/^page-(\d+)$/', $device['card']->programName(), $match) ? (int)$match[1] : null;
        return ['image' => 'data:image/jpeg;base64,'.base64_encode($jpeg), 'ledwall_page_id' => $ledwall_page_id];
    });
    resultInfo(true, '', ['results' => $result]);
}

/**
 * Zustand und Einstellungen der Steuerkarte: Firmware, Speicher, Helligkeit,
 * Ein-/Ausschaltzeiten, Uhr und die Seite, die gerade läuft
 *
 * clock_seconds_off ist die Abweichung der Ortszeit der Karte von der dieses
 * Servers in Sekunden; nach der Ortszeit der Karte laufen alle Zeitpläne.
 *
 * @param int $data['ledwall_device_id'] ID der Anzeige
 * @testdata {"ledwall_device_id": 1}
 */
function getLedwallStatus($data) {
    $db = LedwallApi::db();
    $device = LedwallApi::card($db, $data['ledwall_device_id'] ?? 0);
    $status = LedwallApi::run(fn() => $device['card']->status());

    // Ortszeit der Karte = ihre Weltzeit + Zeitzone + Sommerzeit-Schalter
    $status['clock_seconds_off'] = null;
    $utc = strtotime($status['time']['utc'].' UTC');
    if ($utc && preg_match('/^\(UTC([+-])(\d\d):(\d\d)\)/', $status['time']['timezone'], $match)) {
        $card_offset = ($match[1] === '-' ? -1 : 1) * ((int)$match[2] * 3600 + (int)$match[3] * 60) + ($status['time']['summer'] ? 3600 : 0);
        $here = new DateTimeImmutable('now', new DateTimeZone(date_default_timezone_get()));
        $status['clock_seconds_off'] = ($utc + $card_offset) - ($here->getTimestamp() + $here->getOffset());
        $status['time']['local'] = gmdate('Y-m-d H:i:s', $utc + $card_offset);
    }
    $status['ledwall_page_id'] = preg_match('/^page-(\d+)$/', $status['program_name'], $match) ? (int)$match[1] : null;
    resultInfo(true, '', ['results' => $status]);
}

/**
 * Stellt die Helligkeit der Anzeige ein: fester Wert oder nach Uhrzeit
 *
 * @param int $data['ledwall_device_id'] ID der Anzeige
 * @param string $data['mode'] fixed (fester Wert) oder schedule (nach Uhrzeit)
 * @param int $data['percent'] Helligkeit in Prozent (1–100) für den festen Wert
 * @param array $data['items'] Zeitplan: Einträge mit start (HH:MM) und percent; jeder Wert gilt ab seiner Uhrzeit
 * @testdata {"ledwall_device_id": 1, "mode": "schedule", "percent": 100, "items": [{"start": "07:00", "percent": 100}, {"start": "20:00", "percent": 40}]}
 */
function saveLedwallBrightness($data) {
    $db = LedwallApi::db();
    $device = LedwallApi::card($db, $data['ledwall_device_id'] ?? 0);
    $mode = ($data['mode'] ?? '') === 'schedule' ? 'schedule' : 'fixed';
    $percent = max(1, min(100, (int)($data['percent'] ?? 100)));
    $items = LedwallApi::items($data['items'] ?? [], ['start']);
    LedwallApi::run(fn() => $device['card']->setBrightness($mode, $percent, $items));
    resultInfo(true, '', ['results' => true]);
}

/**
 * Setzt die täglichen Einschaltzeiten; ausserhalb davon ist die Anzeige dunkel
 *
 * @param int $data['ledwall_device_id'] ID der Anzeige
 * @param bool $data['enabled'] Zeitplan gilt (false = die Anzeige ist immer an)
 * @param array $data['items'] Einträge mit start und end (HH:MM)
 * @testdata {"ledwall_device_id": 1, "enabled": true, "items": [{"start": "06:00", "end": "22:00"}]}
 */
function saveLedwallSwitchTimes($data) {
    $db = LedwallApi::db();
    $device = LedwallApi::card($db, $data['ledwall_device_id'] ?? 0);
    $enabled = filter_var($data['enabled'] ?? false, FILTER_VALIDATE_BOOLEAN);
    $items = LedwallApi::items($data['items'] ?? [], ['start', 'end']);
    LedwallApi::run(fn() => $device['card']->setSwitchTimes($enabled, $items));
    resultInfo(true, '', ['results' => true]);
}

/**
 * Schaltet die Anzeige jetzt ein oder aus
 *
 * Nach dem Ausschalten ist die Karte etwa 15 Sekunden nicht erreichbar.
 *
 * @param int $data['ledwall_device_id'] ID der Anzeige
 * @param bool $data['on'] true = ein, false = aus
 * @testdata {"ledwall_device_id": 1, "on": true}
 */
function setLedwallScreen($data) {
    $db = LedwallApi::db();
    $device = LedwallApi::card($db, $data['ledwall_device_id'] ?? 0);
    $on = filter_var($data['on'] ?? true, FILTER_VALIDATE_BOOLEAN);
    LedwallApi::run(fn() => $device['card']->setScreen($on));
    resultInfo(true, '', ['results' => ['on' => $on]]);
}

/**
 * Stellt die Uhr der Karte nach der Uhr dieses Servers (samt Zeitzone und Sommerzeit)
 *
 * @param int $data['ledwall_device_id'] ID der Anzeige
 * @testdata {"ledwall_device_id": 1}
 */
function setLedwallClock($data) {
    $db = LedwallApi::db();
    $device = LedwallApi::card($db, $data['ledwall_device_id'] ?? 0);
    LedwallApi::run(fn() => $device['card']->setClock(new DateTimeZone(date_default_timezone_get())));
    resultInfo(true, '', ['results' => true]);
}

/**
 * Schriftarten, die auf dem Server installiert sind und für Texte gewählt werden können
 *
 * @testdata {}
 */
function getLedwallFonts($data) {
    LedwallApi::db();
    resultInfo(true, '', ['results' => ['fonts' => LedwallTextImage::fonts()]]);
}
