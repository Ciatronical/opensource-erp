<?php
// backend/api/ledwall/ledwall.php
//
// Schnittstelle der Erweiterung „LED-Anzeige“: Anzeigen und Texte pflegen,
// Texte als Bildseiten auf die Steuerkarte übertragen, Bildschirmfoto holen.
//
// Die Daten liegen in ledwall_devices und ledwall_texts; gelesen und
// geschrieben wird über die Funktionen aus backend/upstall/ledwall/company_schema.sql,
// die den vollständigen Stand als ein JSON-Objekt liefern.

require_once __DIR__.'/../lib/extensions.php';

/**
 * Gemeinsame Helfer der LED-Anzeige (bewusst in einer Klasse: der Verteiler
 * ruft jede freie Funktion als Aktion auf)
 */
class LedwallApi {

    /** Grösste Anzeige, für die ein Text gerendert wird (Pixel) */
    const MAX_WIDTH = 8192;
    const MAX_HEIGHT = 2048;

    /** Grösste Breite eines Laufschrift-Textes in Pixeln; längere Texte werden kleiner gesetzt (an der Karte geprüft bis 12000 samt Freifläche) */
    const MAX_SCROLL_WIDTH = 10000;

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
     * Darstellungsangaben eines Textes für das Rendern
     *
     * @param array $ledwall_text Zeile aus ledwall_texts oder Request
     * @return array Stil für LedwallTextImage::render
     */
    public static function style(array $ledwall_text): array {
        return [
            'color' => (string)($ledwall_text['color'] ?? ''),
            'bold' => filter_var($ledwall_text['bold'] ?? true, FILTER_VALIDATE_BOOLEAN),
            'align' => (string)($ledwall_text['align'] ?? 'center'),
            'font_size' => (int)($ledwall_text['font_size'] ?? 0) ?: null,
        ];
    }

    /**
     * Geschwindigkeitsstufe der Karte zum Tempo eines Textes (1 = langsam bis 5 = schnell)
     *
     * @param mixed $scroll_speed Tempo aus ledwall_texts.scroll_speed
     * @return int Stufe aus HuiduLedCard::SCROLL_PIXELS_PER_SECOND
     */
    public static function scrollLevel($scroll_speed): int {
        $levels = array_reverse(array_keys(HuiduLedCard::SCROLL_PIXELS_PER_SECOND));
        return $levels[max(0, min(count($levels) - 1, (int)$scroll_speed - 1))];
    }

    /**
     * Setzt einen Text als Seite für die Karte: stehendes Bild oder Band für Laufschrift
     *
     * @param array $ledwall_text Zeile aus ledwall_texts
     * @param int $width Breite der Anzeige in Pixeln
     * @param int $height Höhe der Anzeige in Pixeln
     * @return array png, hold_seconds und bei Laufschrift scroll_level
     */
    public static function page(array $ledwall_text, int $width, int $height): array {
        if (filter_var($ledwall_text['scroll'] ?? false, FILTER_VALIDATE_BOOLEAN)) {
            // Eine Anzeigenbreite Freifläche hinter dem Text: so läuft er links ganz hinaus
            $line = LedwallTextImage::renderLine((string)$ledwall_text['text'], $height, self::style($ledwall_text), self::MAX_SCROLL_WIDTH, $width);
            return ['png' => $line['png'], 'scroll_level' => self::scrollLevel($ledwall_text['scroll_speed'] ?? 3)];
        }
        return [
            'png' => LedwallTextImage::render((string)$ledwall_text['text'], $width, $height, self::style($ledwall_text)),
            'hold_seconds' => (int)($ledwall_text['hold_seconds'] ?? 5),
        ];
    }

    /**
     * Führt einen Vorgang an der Steuerkarte aus und meldet Gerätefehler als API-Fehler
     *
     * @param callable $work Vorgang
     * @return mixed Ergebnis des Vorgangs
     */
    public static function device(callable $work) {
        try {
            return $work();
        } catch (HuiduException $e) {
            throw new ApiError($e->errorCode, $e->getMessage());
        }
    }
}

/**
 * Alle LED-Anzeigen der Firma mit ihren Texten in Abspielreihenfolge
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

    $ledwall_device = LedwallApi::device(function () use ($host) {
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
 * Löscht eine LED-Anzeige samt ihren Texten (die Anzeige selbst zeigt weiter, was zuletzt gesendet wurde)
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
 * Legt einen Text an oder ändert ihn (neue Texte kommen ans Ende der Reihenfolge)
 *
 * @param int $data['id'] ID des Textes (leer = neu)
 * @param int $data['ledwall_device_id'] ID der Anzeige (bei neuem Text)
 * @param string $data['text'] Text, Zeilenumbrüche trennen Zeilen
 * @param string $data['color'] Schriftfarbe als #rrggbb
 * @param bool $data['bold'] Fette Schrift
 * @param string $data['align'] left, center oder right
 * @param int $data['font_size'] Schriftgrad in Punkt (leer = automatisch)
 * @param int $data['hold_seconds'] Standzeit in Sekunden
 * @param bool $data['scroll'] Laufschrift statt stehender Seite
 * @param int $data['scroll_speed'] Tempo der Laufschrift, 1 = langsam bis 5 = schnell
 * @param bool $data['active'] Text wird gesendet
 * @testdata {"id": 1, "ledwall_device_id": 1, "text": "Herzlich willkommen", "color": "#ffff00", "bold": true, "align": "center", "font_size": null, "hold_seconds": 5, "scroll": false, "scroll_speed": 3, "active": true}
 */
function saveLedwallText($data) {
    $db = LedwallApi::db();
    $ledwall_text = array_intersect_key($data, array_flip(
        ['id', 'ledwall_device_id', 'text', 'color', 'bold', 'align', 'font_size', 'hold_seconds', 'scroll', 'scroll_speed', 'active']
    ));
    $result = LedwallApi::json($db, "SELECT ledwall_text_save(CAST(:ledwall_text AS jsonb)) AS result", [
        ':ledwall_text' => json_encode($ledwall_text),
    ]);
    resultInfo(true, '', ['results' => $result]);
}

/**
 * Löscht einen Text
 *
 * @param int $data['id'] ID des Textes
 * @testdata {"id": 1}
 */
function deleteLedwallText($data) {
    $db = LedwallApi::db();
    $result = LedwallApi::json($db, "SELECT ledwall_text_delete(CAST(:id AS integer)) AS result", [':id' => (int)($data['id'] ?? 0)]);
    resultInfo(true, '', ['results' => $result]);
}

/**
 * Setzt die Abspielreihenfolge der Texte einer Anzeige
 *
 * @param array $data['ids'] IDs der Texte in neuer Reihenfolge
 * @testdata {"ids": [2, 1, 3]}
 */
function saveLedwallTextOrder($data) {
    $db = LedwallApi::db();
    $ids = array_values(array_map('intval', (array)($data['ids'] ?? [])));
    $result = LedwallApi::json($db, "SELECT ledwall_text_order(CAST(:ids AS jsonb)) AS result", [':ids' => json_encode($ids)]);
    resultInfo(true, '', ['results' => $result]);
}

/**
 * Sendet die aktiven Texte einer Anzeige auf die Steuerkarte
 *
 * Jeder Text wird als Bild in der Grösse der Anzeige gerendert und ist eine
 * Seite; ein Text mit Laufschrift wird ein einzeiliges Band, das die Karte
 * durchschiebt. Das neue Programm ersetzt alles, was die Karte bisher abgespielt hat.
 *
 * @param int $data['ledwall_device_id'] ID der Anzeige
 * @testdata {"ledwall_device_id": 1}
 */
function sendLedwall($data) {
    $db = LedwallApi::db();
    $id = (int)($data['ledwall_device_id'] ?? 0);
    $ledwall_device = LedwallApi::json($db, "SELECT ledwall_program(CAST(:id AS integer)) AS result", [':id' => $id]);
    if (!$ledwall_device) throw new ApiError('DATA_NOT_FOUND', 'Die Anzeige gibt es nicht');
    if (!$ledwall_device['ledwall_texts']) throw new ApiError('LEDWALL_NO_PAGES', 'Es gibt keinen aktiven Text zum Senden');

    LedwallApi::device(function () use ($ledwall_device) {
        $pages = [];
        foreach ($ledwall_device['ledwall_texts'] as $index => $ledwall_text) {
            $pages[] = ['name' => 'Text '.($index + 1)] + LedwallApi::page($ledwall_text, (int)$ledwall_device['width'], (int)$ledwall_device['height']);
        }
        $card = new HuiduLedCard(LedwallApi::host($ledwall_device['host']));
        $card->sendProgram((string)$ledwall_device['model'], (int)$ledwall_device['width'], (int)$ledwall_device['height'], $pages);
    });

    $result = LedwallApi::json($db, "SELECT ledwall_device_sent(CAST(:id AS integer), CAST(:read_at AS timestamp)) AS result", [
        ':id' => $id, ':read_at' => $ledwall_device['read_at'],
    ]);
    resultInfo(true, '', ['results' => $result]);
}

/**
 * Bildschirmfoto dessen, was die Anzeige gerade zeigt
 *
 * @param int $data['ledwall_device_id'] ID der Anzeige
 * @testdata {"ledwall_device_id": 1}
 */
function getLedwallScreenshot($data) {
    $db = LedwallApi::db();
    $ledwall_device = $db->getOne("SELECT host FROM ledwall_devices WHERE id = :id", [':id' => (int)($data['ledwall_device_id'] ?? 0)]);
    if (!$ledwall_device) throw new ApiError('DATA_NOT_FOUND', 'Die Anzeige gibt es nicht');

    $jpeg = LedwallApi::device(function () use ($ledwall_device) {
        return (new HuiduLedCard(LedwallApi::host($ledwall_device['host'])))->screenshot();
    });
    resultInfo(true, '', ['results' => ['image' => 'data:image/jpeg;base64,'.base64_encode($jpeg)]]);
}

/**
 * Vorschau eines Textes: das Bild, das als Seite auf die Anzeige ginge
 *
 * Bei Laufschrift das Band ohne Freifläche, dazu seine Breite und die Dauer
 * eines Durchlaufs — damit lässt die Oberfläche es im echten Tempo laufen.
 *
 * @param string $data['text'] Text
 * @param int $data['width'] Breite der Anzeige in Pixeln
 * @param int $data['height'] Höhe der Anzeige in Pixeln
 * @param string $data['color'] Schriftfarbe als #rrggbb
 * @param bool $data['bold'] Fette Schrift
 * @param string $data['align'] left, center oder right
 * @param int $data['font_size'] Schriftgrad in Punkt (leer = automatisch)
 * @param bool $data['scroll'] Laufschrift statt stehender Seite
 * @param int $data['scroll_speed'] Tempo der Laufschrift, 1 = langsam bis 5 = schnell
 * @testdata {"text": "Herzlich willkommen", "width": 1280, "height": 192, "color": "#ffff00", "bold": true, "align": "center", "font_size": null, "scroll": true, "scroll_speed": 3}
 */
function getLedwallTextPreview($data) {
    LedwallApi::db();
    $width = (int)($data['width'] ?? 0);
    $height = (int)($data['height'] ?? 0);
    if ($width < 8 || $height < 8 || $width > LedwallApi::MAX_WIDTH || $height > LedwallApi::MAX_HEIGHT) {
        throw new ApiError('VALIDATION_ERROR', 'Die Grösse der Anzeige fehlt oder ist ungültig');
    }
    if (filter_var($data['scroll'] ?? false, FILTER_VALIDATE_BOOLEAN)) {
        $line = LedwallTextImage::renderLine((string)($data['text'] ?? ''), $height, LedwallApi::style($data), LedwallApi::MAX_SCROLL_WIDTH);
        $speed = HuiduLedCard::SCROLL_PIXELS_PER_SECOND[LedwallApi::scrollLevel($data['scroll_speed'] ?? 3)];
        resultInfo(true, '', ['results' => [
            'image' => 'data:image/png;base64,'.base64_encode($line['png']),
            'text_width' => $line['text_width'],
            'seconds' => round(($line['text_width'] + $width) / $speed, 1),
        ]]);
        return;
    }
    $png = LedwallTextImage::render((string)($data['text'] ?? ''), $width, $height, LedwallApi::style($data));
    resultInfo(true, '', ['results' => ['image' => 'data:image/png;base64,'.base64_encode($png)]]);
}
