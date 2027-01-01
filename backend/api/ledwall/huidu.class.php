<?php
// backend/api/ledwall/huidu.class.php

/**
 * Fehler bei der Verständigung mit einer LED-Steuerkarte
 *
 * Der Code ist ein stabiler Fehlerschlüssel für die Oberfläche, die Nachricht
 * der deutsche Klartext für Protokoll und API-Tester.
 */
class HuiduException extends RuntimeException {
    public string $errorCode;

    public function __construct(string $errorCode, string $message) {
        parent::__construct($message);
        $this->errorCode = $errorCode;
    }
}

/**
 * Ansteuerung einer HuiDu-Vollfarbkarte (HD-C16L und verwandte) über das Netzwerk
 *
 * Das Protokoll ist nirgends beschrieben; es ist aus dem Mitschnitt der
 * Hersteller-App und Versuchen an einer HD-C16L (Firmware 7.11) abgeleitet.
 *
 *   Port 9527   Hauptanschluss, derselbe wie bei HDPlayer und LedArt.
 *               a) Programme: eine Programmbeschreibung als XML („config.boo")
 *                  und dazu die Inhalte als Dateien. Die Karte setzt nichts
 *                  selbst: Texte sind fertige Bilder, Uhr und Countdown baut
 *                  sie aus mitgelieferten Ziffern- und Wortbildern zusammen.
 *               b) Einstellungen: XML-Befehle (`<in method="…">`) für
 *                  Helligkeit, Ein/Aus, Uhrzeit und Auskünfte, verpackt in
 *                  dieselben Inhaltspakete wie die Programmbeschreibung.
 *   Port 10001  Schnittstelle für Fremdprogramme. Auf der HD-C16L kennt sie nur
 *               wenige Befehle; genutzt wird hier das Bildschirmfoto.
 *
 * Jedes Paket beginnt mit zwei 16-Bit-Zahlen (Little Endian): der Gesamtlänge
 * einschliesslich dieses Kopfes und der Befehlsnummer.
 *
 * Bewusst eine Klasse und keine losen Funktionen: jede benutzerdefinierte
 * Funktion ist über `action` als API-Aufruf erreichbar (api.call.php).
 */
class HuiduLedCard {
    public const PORT_MAIN = 9527;
    public const PORT_SDK = 10001;

    private const PROTOCOL_VERSION = 0x01000007;
    private const SDK_VERSION = 0x01000005;
    /** Grösste Nutzlast je Paket; ab 8192 Byte zeigt die Karte ein schwarzes Bild */
    private const CHUNK_SIZE = 8000;

    /** Effekt „sofort zeigen" */
    public const EFFECT_IMMEDIATE = 0;
    /** Effekt „zufällig" */
    public const EFFECT_RANDOM = 25;
    /** Laufschrift fortlaufend nach links / nach rechts, Text rollt fortlaufend nach oben */
    private const EFFECT_SCROLL_LEFT = 21;
    private const EFFECT_SCROLL_RIGHT = 22;
    private const EFFECT_ROLL_UP = 28;

    /**
     * Laufgeschwindigkeit in Pixeln je Sekunde je Geschwindigkeitsstufe der
     * Karte (0 = am schnellsten). Gemessen an einer HD-C16L: je Stufe 60 Pixel
     * je Sekunde weniger; die Stufen darüber (5 = 30, 6 = 20) sind für
     * Laufschrift zu langsam. Dieselben Stufen gelten für das Tempo der Ein-
     * und Ausblendeffekte. Jedes Bildschirmfoto (screenshot()) hält eine
     * Laufschrift auf der Anzeige kurz an — während sie läuft, nur selten abrufen.
     */
    public const SCROLL_PIXELS_PER_SECOND = [0 => 300, 1 => 240, 2 => 180, 3 => 120, 4 => 60];

    // Anmeldung und Sitzung
    private const CMD_VERSION_ASK = 11;
    private const CMD_VERSION_ANSWER = 12;
    private const CMD_HEARTBEAT_ASK = 95;
    private const CMD_HEARTBEAT_ANSWER = 96;
    private const CMD_LOCKED_ASK = 1034;
    private const CMD_LOCKED_ANSWER = 1035;
    private const CMD_CLIENT_ASK = 1040;
    private const CMD_CLIENT_ANSWER = 1041;
    // Programmübertragung
    private const CMD_PROGRAM_ASK = 518;
    private const CMD_PROGRAM_ANSWER = 519;
    private const CMD_FILE_LIST_ASK = 17;
    private const CMD_FILE_LIST_ANSWER = 18;
    private const CMD_FILE_OPEN_ASK = 23;
    private const CMD_FILE_OPEN_ANSWER = 24;
    private const CMD_FILE_DATA_ASK = 25;
    private const CMD_FILE_DATA_ANSWER = 26;
    private const CMD_FILE_CLOSE_ASK = 27;
    private const CMD_FILE_CLOSE_ANSWER = 28;
    // Inhaltspakete (Programmbeschreibung und XML-Befehle, in beide Richtungen)
    private const CMD_CONTENT_START = 512;
    private const CMD_CONTENT_START_ANSWER = 513;
    private const CMD_CONTENT_DATA = 514;
    private const CMD_CONTENT_DATA_ANSWER = 515;
    private const CMD_CONTENT_END = 516;
    private const CMD_CONTENT_END_ANSWER = 517;
    // Einstellungen
    private const CMD_SETTINGS_ASK = 768;
    private const CMD_SETTINGS_ANSWER = 769;
    // Schnittstelle für Fremdprogramme (Port 10001)
    private const CMD_SDK_SERVICE_ASK = 0x2001;
    private const CMD_SDK_SERVICE_ANSWER = 0x2002;
    private const CMD_SDK_XML_ASK = 0x2003;
    private const CMD_SDK_XML_ANSWER = 0x2004;

    private string $host;
    private float $timeout;
    /** @var resource|null */
    private $socket = null;

    /**
     * @param string $host Adresse der Karte (IPv4 oder Hostname, ohne Port)
     * @param float $timeout Wartezeit je Verbindungsaufbau und Antwort in Sekunden
     */
    public function __construct(string $host, float $timeout = 4.0) {
        $this->host = $host;
        $this->timeout = $timeout;
    }

    public function __destruct() {
        $this->close();
    }

    // ── Dateien eines Programms ──────────────────────────────────────────

    /**
     * Datei für ein Programm aus Daten im Speicher
     *
     * Die Karte kennt Dateien unter ihrer Prüfsumme: was sie schon hat, wird
     * nicht noch einmal übertragen.
     *
     * @param string $data Inhalt
     * @param string $extension Dateiendung ohne Punkt (png, gif, mp4)
     * @return array name, md5, size, data
     */
    public static function file(string $data, string $extension): array {
        $md5 = md5($data);
        return ['name' => $md5.'.'.$extension, 'md5' => $md5, 'size' => strlen($data), 'data' => $data];
    }

    /**
     * Datei für ein Programm von der Festplatte (wird beim Senden gestückelt gelesen)
     *
     * @param string $path Pfad der Datei
     * @param string $extension Dateiendung ohne Punkt
     * @return array name, md5, size, path
     */
    public static function fileFromPath(string $path, string $extension): array {
        $md5 = (string)md5_file($path);
        return ['name' => $md5.'.'.$extension, 'md5' => $md5, 'size' => (int)filesize($path), 'path' => $path];
    }

    // ── Auskünfte ────────────────────────────────────────────────────────

    /**
     * Gerätekennung der Karte lesen, zum Beispiel „C16L-B26-0F438"
     *
     * Der Teil vor dem ersten Bindestrich ist das Kartenmodell.
     *
     * @return string Gerätekennung
     */
    public function deviceId(): string {
        $socket = @stream_socket_client('udp://'.$this->host.':'.self::PORT_MAIN, $errno, $errstr, $this->timeout);
        if (!$socket) {
            throw new HuiduException('LEDWALL_UNREACHABLE', 'Anzeige nicht erreichbar: '.$errstr);
        }
        stream_set_timeout($socket, (int)$this->timeout, (int)(fmod($this->timeout, 1) * 1000000));
        fwrite($socket, "\x00\x00\x00\x01\x01\x00");
        $answer = fread($socket, 512);
        fclose($socket);
        if ($answer === false || strlen($answer) < 7 || substr($answer, 4, 2) !== "\x02\x00") {
            throw new HuiduException('LEDWALL_UNREACHABLE', 'Anzeige antwortet nicht auf die Gerätesuche');
        }
        return rtrim(substr($answer, 6), "\x00");
    }

    /**
     * Prüfen, ob die Karte gerade eine andere Übertragung bearbeitet
     *
     * Eine belegte Karte lehnt jedes neue Programm ab. Hängt sie in diesem
     * Zustand fest, hilft nur ein Neustart der Anzeige.
     *
     * @return bool true = belegt
     */
    public function isBusy(): bool {
        $this->login();
        try {
            $this->send(self::CMD_PROGRAM_ASK);
            $answer = $this->expect(self::CMD_PROGRAM_ANSWER);
            return strlen($answer) >= 4 && unpack('V', $answer)[1] !== 0;
        } finally {
            $this->close();
        }
    }

    /**
     * Bildschirmfoto dessen holen, was die Anzeige gerade zeigt
     *
     * @return string JPEG-Bilddaten in Anzeigegrösse
     */
    public function screenshot(): string {
        $this->open(self::PORT_SDK);
        try {
            $this->send(self::CMD_SDK_SERVICE_ASK, pack('V', self::SDK_VERSION));
            $this->expect(self::CMD_SDK_SERVICE_ANSWER);
            $answer = $this->sdkPortCall('##GUID', '<in method="GetIFVersion"><version value="1000000"/></in>');
            if (!preg_match('/guid="([^"]+)"/', $answer, $match)) {
                throw new HuiduException('LEDWALL_PROTOCOL', 'Die Anzeige hat die Anmeldung nicht bestätigt');
            }
            $answer = $this->sdkPortCall($match[1], '<in method="GetScreenshot2"><image height="0" width="0" rawFb="false"/></in>');
            if (!preg_match('/<image[^>]*\sdata="([^"]+)"/', $answer, $image)) {
                throw new HuiduException('LEDWALL_NO_SCREENSHOT', 'Die Anzeige liefert kein Bildschirmfoto');
            }
            $jpeg = base64_decode($image[1], true);
            if ($jpeg === false || $jpeg === '') {
                throw new HuiduException('LEDWALL_NO_SCREENSHOT', 'Das Bildschirmfoto der Anzeige ist nicht lesbar');
            }
            return $jpeg;
        } finally {
            $this->close();
        }
    }

    /**
     * Zustand und Einstellungen der Karte lesen
     *
     * @return array model, device_id, firmware, hardware, width, height,
     *               free_bytes, total_bytes, program_name,
     *               screen_on (bool), switch (enabled, items[start, end]),
     *               brightness (mode fixed|schedule|sensor, percent, current, items[start, percent]),
     *               time (utc „Y-m-d H:i:s", timezone, summer)
     */
    public function status(): array {
        $out = $this->settings([
            'GetDeviceInfo', 'GetScreenInfo', 'GetSwitchTime', 'GetLuminancePloy', 'GetCurrentLuminance', 'GetTimeInfo',
        ]);
        $info = $out['GetDeviceInfo'] ?? null;
        $screen = $out['GetScreenInfo'] ?? null;
        $switch = $out['GetSwitchTime'] ?? null;
        $light = $out['GetLuminancePloy'] ?? null;
        $time = $out['GetTimeInfo'] ?? null;

        $switchItems = [];
        foreach ($switch->ploy->item ?? [] as $item) {
            if ((string)$item['enable'] !== '0') {
                $switchItems[] = ['start' => (string)$item['start'], 'end' => (string)$item['end']];
            }
        }
        $lightItems = [];
        foreach ($light->ploy->item ?? [] as $item) {
            if ((string)$item['enable'] !== '0') {
                $lightItems[] = ['start' => (string)$item['start'], 'percent' => (int)$item['percent']];
            }
        }
        $mode = (string)($light->mode['value'] ?? 'default');
        return [
            'model' => (string)($info->device['model'] ?? ''),
            'device_id' => (string)($info->device['id'] ?? ''),
            'firmware' => (string)($info->version['app'] ?? ''),
            'hardware' => (string)($info->version['hardware'] ?? ''),
            'width' => (int)($screen->width['value'] ?? $info->screen['width'] ?? 0),
            'height' => (int)($screen->height['value'] ?? $info->screen['height'] ?? 0),
            'free_bytes' => (float)($screen->space['value'] ?? 0),
            'total_bytes' => (float)($screen->total['value'] ?? 0),
            'program_name' => (string)($screen->programName['value'] ?? ''),
            'screen_on' => (string)($switch->open['enable'] ?? 'true') === 'true',
            'switch' => [
                'enabled' => (string)($switch->ploy['enable'] ?? 'false') === 'true',
                'items' => $switchItems,
            ],
            'brightness' => [
                'mode' => $mode === 'ploys' ? 'schedule' : ($mode === 'sensor' ? 'sensor' : 'fixed'),
                'percent' => (int)($light->default['value'] ?? 100),
                'current' => (int)($out['GetCurrentLuminance']->percent['value'] ?? 0),
                'items' => $lightItems,
            ],
            'time' => [
                'utc' => (string)($time->time['value'] ?? ''),
                'timezone' => (string)($time->timezone['value'] ?? ''),
                'summer' => (string)($time->summer['enable'] ?? 'false') === 'true',
            ],
        ];
    }

    /**
     * Name des Programms, das die Karte gerade abspielt
     *
     * @return string Name aus sendProgram; leer, wenn nichts läuft
     */
    public function programName(): string {
        return (string)($this->settings(['GetScreenInfo'])['GetScreenInfo']->programName['value'] ?? '');
    }

    // ── Einstellungen ────────────────────────────────────────────────────

    /**
     * Helligkeit einstellen
     *
     * @param string $mode fixed (fester Wert) oder schedule (nach Uhrzeit)
     * @param int $percent Helligkeit in Prozent für den festen Wert
     * @param array $items Zeitplan: Einträge mit start („HH:MM" oder „HH:MM:SS", Ortszeit der Karte)
     *                     und percent; jeder Wert gilt ab seiner Uhrzeit bis zum nächsten Eintrag
     */
    public function setBrightness(string $mode, int $percent, array $items = []): void {
        $ploy = '';
        foreach ($items as $item) {
            $ploy .= '<item enable="1" start="'.self::clock((string)$item['start']).'" percent="'.self::percent((int)$item['percent']).'"/>';
        }
        $this->settings(['<in method="SetLuminancePloy">'
            .'<mode value="'.($mode === 'schedule' && $ploy !== '' ? 'ploys' : 'default').'"/>'
            .'<default value="'.self::percent($percent).'"/>'
            .'<ploy>'.$ploy.'</ploy>'
            .'<sensor min="1" max="100" time="5"/>'
            .'</in>']);
    }

    /**
     * Anzeige jetzt ein- oder ausschalten
     *
     * Nach dem Ausschalten ist die Karte einige Sekunden nicht erreichbar.
     *
     * @param bool $on true = ein
     */
    public function setScreen(bool $on): void {
        $this->settings([$on ? 'OpenScreen' : 'CloseScreen']);
    }

    /**
     * Tägliche Einschaltzeiten setzen; ausserhalb davon ist die Anzeige dunkel
     *
     * @param bool $enabled Zeitplan gilt
     * @param array $items Einträge mit start und end („HH:MM" oder „HH:MM:SS", Ortszeit der Karte)
     */
    public function setSwitchTimes(bool $enabled, array $items): void {
        $ploy = '';
        foreach ($items as $item) {
            $ploy .= '<item enable="1" start="'.self::clock((string)$item['start']).'" end="'.self::clock((string)$item['end']).'"/>';
        }
        $this->settings(['<in method="SetSwitchTime">'
            .'<open enable="true"/>'
            .'<ploy enable="'.($enabled && $ploy !== '' ? 'true' : 'false').'">'.$ploy.'</ploy>'
            .'</in>']);
    }

    /**
     * Uhr der Karte nach der Uhr dieses Rechners stellen
     *
     * Die Karte führt die Weltzeit und rechnet mit Zeitzone und Sommerzeit-
     * Schalter in die Ortszeit um; nach der Ortszeit richten sich die Zeitpläne
     * der Seiten, der Helligkeit und des Einschaltens. Die Sommerzeit stellt
     * sie nicht selbst um — deshalb gehört dieser Aufruf zu jeder Übertragung.
     *
     * @param DateTimeZone $zone Zeitzone des Standorts
     */
    public function setClock(DateTimeZone $zone): void {
        $now = new DateTimeImmutable('now', $zone);
        $summer = $now->format('I') === '1';
        $standard = $now->getOffset() - ($summer ? 3600 : 0);
        $label = sprintf('(UTC%s%02d:%02d)%s', $standard < 0 ? '-' : '+', intdiv(abs($standard), 3600), intdiv(abs($standard) % 3600, 60), $zone->getName());
        $this->settings(['<in method="SetTimeInfo">'
            .'<timezone value="'.self::xml($label).'"/>'
            .'<summer enable="'.($summer ? 'true' : 'false').'"/>'
            .'<sync value="none"/>'
            .'<time value="'.gmdate('Y-m-d H:i:s').'"/>'
            .'</in>']);
    }

    /**
     * XML-Befehle an die Karte senden (Einstellungen und Auskünfte)
     *
     * @param string[] $calls Methodennamen ohne Angaben („GetTimeInfo") oder ganze `<in method="…">…</in>`-Blöcke
     * @return SimpleXMLElement[] Antworten (`<out>`), Schlüssel = Methodenname
     */
    public function settings(array $calls): array {
        $this->login();
        try {
            $this->send(self::CMD_SETTINGS_ASK);
            $answer = $this->expect(self::CMD_SETTINGS_ANSWER);
            if (strlen($answer) >= 4 && unpack('V', $answer)[1] !== 0) {
                throw new HuiduException('LEDWALL_BUSY', 'Die Anzeige ist belegt und nimmt gerade keine Befehle an');
            }
            $this->requireUnlocked();
            $this->exchange('<in method="GetIFVersion"><version value="1000000"/></in>');
            $this->exchange('<in method="TryLock"/>');

            $inner = '';
            foreach ($calls as $call) {
                $inner .= $call[0] === '<' ? $call : '<in method="'.self::xml($call).'"/>';
            }
            $xml = @simplexml_load_string($this->exchange($inner));
            if ($xml === false) {
                throw new HuiduException('LEDWALL_PROTOCOL', 'Die Antwort der Anzeige ist nicht lesbar');
            }
            $result = [];
            foreach ($xml->out as $out) {
                $method = (string)$out['method'];
                $code = (string)$out['result'];
                if ($code !== 'kSuccess' && $code !== '0') {
                    throw new HuiduException('LEDWALL_REJECTED', 'Die Anzeige hat den Befehl '.$method.' abgelehnt'.($code !== '' ? ' ('.$code.')' : ''));
                }
                $result[$method] = $out;
            }
            return $result;
        } finally {
            $this->close();
        }
    }

    // ── Programme ────────────────────────────────────────────────────────

    /**
     * Programme auf die Karte übertragen; sie ersetzen alle bisherigen Programme
     *
     * Jedes Programm ist eine Seite der Anzeige. Es besteht aus Bereichen
     * (Rechtecken), jeder Bereich zeigt seine Inhalte nacheinander. Ein
     * Programm läuft, bis sein längster Bereich einmal durch ist; kürzere
     * Bereiche beginnen währenddessen von vorn.
     *
     * @param string $model Kartenmodell, wie es die Gerätekennung nennt (z.B. C16L)
     * @param int $width Breite der Anzeige in Pixeln
     * @param int $height Höhe der Anzeige in Pixeln
     * @param array $programs Programme in Abspielreihenfolge, je Programm:
     *   name (string),
     *   seconds (int, optional): feste Dauer — nötig, wenn kein Bereich von selbst endet (Uhr, Countdown),
     *   schedule (optional): weekdays (7 Zeichen 0/1, Montag zuerst), time [von, bis] (HH:MM:SS), date [von, bis] (Y-m-d),
     *   frame (optional): effect (static|rotate|twinkle), speed (1 schnell … 10 langsam), style (Nummer des Musters),
     *   areas: Liste mit x, y, width, height und materials. Inhalte (type):
     *     text      files (Bilder in Bereichsgrösse, je Seite eines), hold (Sekunden), in, out (Effektnummern), speed (Stufe)
     *     scroll    file (Band in Bereichshöhe, beliebig breit), direction (left|right), speed (Stufe)
     *     roll      file (Bild in Bereichsbreite, beliebig hoch, rollt nach oben), speed (Stufe)
     *     image     file (Bild oder GIF in Bereichsgrösse), hold, in, out, speed
     *     video     file (MP4), duration (Sekunden), width, height (des Videos)
     *     clock     files (Schlüssel der Karte => Datei, siehe LedwallMedia::clockFiles), analog (bool), date, weekday,
     *               seconds, multiline (bool), short_weekday (bool), space (Pixel), time_zone („+01:00"),
     *               font_px, hour_color, minute_color, second_color, scale_color
     *     countdown files (Schlüssel => Datei), target (Unix-Zeit in Sekunden), time_zone, colon (bool), multiline,
     *               days, seconds (bool), space, label (string)
     *   Dateien entstehen mit file() oder fileFromPath().
     * @param callable|null $progress Rückmeldung während der Übertragung: function(int $sentBytes, int $totalBytes)
     */
    public function sendProgram(string $model, int $width, int $height, array $programs, ?callable $progress = null): void {
        if (!$programs) {
            throw new HuiduException('LEDWALL_NO_PAGES', 'Keine Seite zum Senden vorhanden');
        }
        $files = [];
        $config = self::buildConfig($model, $width, $height, $programs, $files);

        $this->login();
        try {
            $this->send(self::CMD_PROGRAM_ASK);
            $answer = $this->expect(self::CMD_PROGRAM_ANSWER);
            if (strlen($answer) >= 4 && unpack('V', $answer)[1] !== 0) {
                throw new HuiduException('LEDWALL_BUSY', 'Die Anzeige ist belegt und nimmt gerade kein Programm an');
            }
            $this->requireUnlocked();

            $this->send(self::CMD_CONTENT_START, pack('V', 0));
            $this->expect(self::CMD_CONTENT_START_ANSWER);
            foreach (str_split($config, self::CHUNK_SIZE) as $index => $part) {
                $this->send(self::CMD_CONTENT_DATA, pack('v', $index).$part);
                $this->expectOk(self::CMD_CONTENT_DATA_ANSWER, 'Die Anzeige hat die Programmbeschreibung abgelehnt');
            }
            $this->send(self::CMD_CONTENT_END, pack('v', 0));
            $this->expectOk(self::CMD_CONTENT_END_ANSWER, 'Die Anzeige hat die Programmbeschreibung abgelehnt');

            $this->send(self::CMD_CONTENT_START, pack('V', 1));
            $this->expect(self::CMD_CONTENT_START_ANSWER);
            $this->uploadMissingFiles($files, $progress);
            $this->send(self::CMD_CONTENT_START, pack('V', 1));
            $this->expect(self::CMD_CONTENT_START_ANSWER);
        } finally {
            $this->close();
        }
    }

    /**
     * Programmbeschreibung („config.boo") aufbauen
     *
     * `setSize="0"` leert zuvor die Programmliste der Karte.
     *
     * @param array $files nimmt alle Dateien der Programme auf (Name => Datei)
     */
    private static function buildConfig(string $model, int $width, int $height, array $programs, array &$files): string {
        $xml = "<?xml version='1.0' encoding='utf-8' standalone='yes' ?><config.boo><content>"
            .'<screen action="update" model="'.self::xml($model).'" width="'.$width.'" height="'.$height.'" />'
            .'<channel setSize="0" />';
        foreach ($programs as $program) {
            $xml .= '<channel guid="'.self::uuid().'" action="add" name="'.self::xml((string)($program['name'] ?? '')).'"'
                .self::playControl($program).'>';
            if (!empty($program['frame'])) {
                $frame = $program['frame'];
                $xml .= '<frame speed="'.max(1, min(10, (int)($frame['speed'] ?? 5))).'"'
                    .' effect="'.(in_array($frame['effect'] ?? '', ['static', 'twinkle'], true) ? $frame['effect'] : 'rotate').'"'
                    .' '.(in_array($frame['palette'] ?? '', ['purity', 'tricolor'], true) ? $frame['palette'] : 'motley')
                    .'="'.max(0, (int)($frame['style'] ?? 1)).'" />';
            }
            foreach (array_values($program['areas']) as $index => $area) {
                $xml .= '<area action="add" index="'.$index.'">'
                    .'<rectangle width="'.(int)$area['width'].'" height="'.(int)$area['height'].'" x="'.(int)$area['x'].'" y="'.(int)$area['y'].'" />'
                    .'<render alpha="255" /><materials>';
                foreach ($area['materials'] as $material) {
                    $xml .= self::material($material, $files);
                }
                $xml .= '</materials></area>';
            }
            $xml .= '</channel>';
        }
        return $xml.'</content></config.boo>';
    }

    /**
     * Abspielsteuerung eines Programms: feste Dauer und Zeitplan
     *
     * Die Karte wertet den Zeitplan nur aus, wenn auch die Abspielart genannt
     * ist: playMode 0 = Anzahl Durchläufe, 1 = feste Dauer.
     */
    private static function playControl(array $program): string {
        $seconds = (int)($program['seconds'] ?? 0);
        $schedule = $program['schedule'] ?? null;
        if ($seconds <= 0 && !$schedule) {
            return '';
        }
        $attributes = $seconds > 0
            ? ' playMode="1" playTime="'.sprintf('%02d:%02d:%02d', intdiv($seconds, 3600), intdiv($seconds % 3600, 60), $seconds % 60).'"'
            : ' playMode="0" playTime="1"';
        if (!empty($schedule['time'])) {
            $attributes .= ' showTime="'.self::clock((string)$schedule['time'][0]).'-'.self::clock((string)$schedule['time'][1]).'"';
        }
        if (!empty($schedule['date'])) {
            $attributes .= ' showDate="'.self::xml((string)$schedule['date'][0]).'~'.self::xml((string)$schedule['date'][1]).'"';
        }
        $weekdays = (string)($schedule['weekdays'] ?? '');
        return $attributes.' showWeek="'.(preg_match('/^[01]{7}$/', $weekdays) ? $weekdays : '1111111').'"';
    }

    /** Einen Inhalt eines Bereichs als XML; seine Dateien kommen in $files */
    private static function material(array $material, array &$files): string {
        $tag = function (array $file, ?string $key = '') use (&$files): string {
            $files[$file['name']] = $file;
            return '<file size="'.$file['size'].'" path="'.$file['name'].'" md5="'.$file['md5'].'"'
                .($key === null ? '' : ' key="'.self::xml($key).'"').' />';
        };
        $speed = max(0, min(8, (int)($material['speed'] ?? 4)));
        $effect = fn(int $hold, int $in, int $out): string =>
            '<effect holdTime="'.$hold.'" in="'.$in.'" out="'.$out.'" outSpeed="'.$speed.'" inSpeed="'.$speed.'" />';
        // Standzeit zählt die Karte in Zehntelsekunden
        $hold = max(1, (int)round(((float)($material['hold'] ?? 5)) * 10));
        $in = (int)($material['in'] ?? self::EFFECT_IMMEDIATE);
        $out = (int)($material['out'] ?? self::EFFECT_IMMEDIATE);

        switch ($material['type']) {
            case 'text':
                $pages = '';
                foreach ($material['files'] as $file) {
                    $pages .= $tag($file);
                }
                return '<text action="add">'.$effect($hold, $in, $out)
                    .'<pageCount>'.count($material['files']).'</pageCount>'.$pages
                    .'<singleMode>0</singleMode></text>';

            case 'scroll':
                // Die Karte schiebt das Band durch, bis sein Ende den Rand erreicht; Standzeit wirkt nicht
                $direction = ($material['direction'] ?? 'left') === 'right' ? self::EFFECT_SCROLL_RIGHT : self::EFFECT_SCROLL_LEFT;
                return '<text action="add">'.$effect(0, $direction, self::EFFECT_IMMEDIATE)
                    .'<pageCount>1</pageCount>'.$tag($material['file'])
                    .'<singleMode>1</singleMode></text>';

            case 'roll':
                return '<text action="add">'.$effect(0, self::EFFECT_ROLL_UP, self::EFFECT_IMMEDIATE)
                    .'<pageCount>1</pageCount>'.$tag($material['file'])
                    .'<singleMode>0</singleMode>'
                    .'<continuousMove headCloseToTail="0" speed="'.$speed.'" playType="byCount" byCount="1" /></text>';

            case 'image':
                return '<image action="add">'.$effect($hold, $in, $out).$tag($material['file'], null).'</image>';

            case 'video':
                return '<video action="add">'
                    .'<playParams playTimes="1" duration="'.max(1, (int)ceil((float)$material['duration'])).'" aspectRatio="0" />'
                    .'<resolution width="'.(int)$material['width'].'" height="'.(int)$material['height'].'" />'
                    .$tag($material['file'], null).'</video>';

            case 'clock':
                $pictures = '';
                foreach ($material['files'] as $key => $file) {
                    $pictures .= $tag($file, (string)$key);
                }
                $analog = !empty($material['analog']);
                $color = fn(string $name, string $default): string => self::xml(strtoupper((string)($material[$name] ?? $default)));
                return '<clock action="add">'
                    // clockType 0 = Zeigeruhr, 1 = Ziffernuhr; die Zeitzone gilt gegenüber der Weltzeit der Karte
                    .'<clockCom clockType="'.($analog ? 0 : 1).'" timeZone="'.self::xml((string)($material['time_zone'] ?? '+00:00')).'"'
                    .' timeAdjust="0" isDaylightSavingTime="0" start="" end="" />'
                    .'<fixedText display="0" />'
                    // Datumsform 12 = TT.MM.JJJJ
                    .'<date display="'.(empty($material['date']) ? 0 : 1).'" type="12" />'
                    // Zeitform 0 = HH:MM:SS, 1 = HH:MM
                    .'<time display="1" type="'.(empty($material['seconds']) ? 1 : 0).'" />'
                    // Wochentagsform 1 = ausgeschrieben, 2 = abgekürzt
                    .'<week display="'.(empty($material['weekday']) ? 0 : 1).'" type="'.(empty($material['short_weekday']) ? 1 : 2).'" />'
                    .'<lunar display="0" />'
                    .'<timeFormat isEnableAmPm="1" />'
                    .'<clockTextsSyle space="'.max(0, (int)($material['space'] ?? 0)).'" swapArea="1" />'
                    .($analog
                        ? '<analog hourHandColor="'.$color('hour_color', '#FF0000').'" minuteHandColor="'.$color('minute_color', '#00FF00').'"'
                            .' secondHandColor="'.$color('second_color', '#FFFF00').'" hourScaleType="0" hourScaleFontName="SANS_SERIF"'
                            .' hourScaleFontSize="'.max(6, (int)($material['font_px'] ?? 12)).'" hourScaleColor="'.$color('scale_color', '#FF0000').'"'
                            .' minuteScaleType="0" minuteScaleColor="'.$color('minute_color', '#00FF00').'" />'
                        // displayMode 0 = einzeilig, 1 = mehrzeilig; timeMode 0 = 24 Stunden
                        : '<digital displayMode="'.(empty($material['multiline']) ? 0 : 1).'" timeMode="0" />')
                    .$pictures.'</clock>';

            case 'countdown':
                $pictures = '';
                foreach ($material['files'] as $key => $file) {
                    $pictures .= $tag($file, (string)$key);
                }
                $target = (int)$material['target'];
                $label = (string)($material['label'] ?? '');
                return '<time action="add">'
                    // DispalyStyle (Schreibweise der Karte) 0 = mit Einheiten, 3 = mit Doppelpunkten;
                    // TargetTime in Millisekunden Weltzeit; TimeMode 0 = herunterzählen, 1 = hochzählen
                    .'<displayStyleMessage Space="'.max(0, (int)($material['space'] ?? 0)).'" DispalyStyle="'.(empty($material['colon']) ? 0 : 3).'"'
                    .' TargetTime="'.$target.'000" DisplayMode="'.(empty($material['multiline']) ? 0 : 1).'"'
                    .' TimeMode="'.($target > time() ? 0 : 1).'" TimeZone="'.self::xml((string)($material['time_zone'] ?? '+00:00')).'"'
                    .($label !== '' ? ' TopText="'.self::xml($label).'"' : '').' />'
                    .'<checkShow Year="0" Day="'.(empty($material['days']) ? 0 : 1).'" Hour="1" Minute="1" SetSecond="'.(empty($material['seconds']) ? 0 : 1).'" />'
                    .$pictures.'</time>';
        }
        throw new HuiduException('LEDWALL_PROTOCOL', 'Unbekannter Inhalt: '.$material['type']);
    }

    /**
     * Dateien nachliefern, die der Karte noch fehlen
     *
     * Die Karte nennt nach der Programmbeschreibung die Dateien, die sie
     * braucht und noch nicht hat — mehrere je Antwort, bis eine leere Antwort
     * kommt. Was sie schon kennt (gleiche Prüfsumme), fragt sie nicht an.
     *
     * @param array $files Dateiname => Datei (file() oder fileFromPath())
     */
    private function uploadMissingFiles(array $files, ?callable $progress): void {
        $total = array_sum(array_column($files, 'size'));
        $sent = 0;
        for ($round = 0; $round <= count($files); $round++) {
            $this->send(self::CMD_FILE_LIST_ASK);
            $entries = self::parseFileList($this->expect(self::CMD_FILE_LIST_ANSWER));
            if (!$entries) {
                return;
            }
            foreach ($entries as $entry) {
                $file = $files[$entry['name']] ?? null;
                if ($file === null || $entry['path'] === '') {
                    throw new HuiduException('LEDWALL_PROTOCOL', 'Die Anzeige verlangt eine unbekannte Datei: '.$entry['name']);
                }
                $this->send(self::CMD_FILE_OPEN_ASK, $entry['path']."\x00");
                $this->expect(self::CMD_FILE_OPEN_ANSWER);
                $handle = isset($file['path']) ? @fopen($file['path'], 'rb') : null;
                if (isset($file['path']) && !$handle) {
                    throw new HuiduException('LEDWALL_PROTOCOL', 'Datei nicht lesbar: '.$file['path']);
                }
                try {
                    for ($offset = 0; $offset < $file['size']; $offset += self::CHUNK_SIZE) {
                        $part = $handle ? (string)fread($handle, self::CHUNK_SIZE) : substr($file['data'], $offset, self::CHUNK_SIZE);
                        if ($part === '') {
                            break;
                        }
                        $this->send(self::CMD_FILE_DATA_ASK, $part);
                        $this->expect(self::CMD_FILE_DATA_ANSWER);
                        $sent += strlen($part);
                        if ($progress) {
                            $progress($sent, $total);
                        }
                    }
                } finally {
                    if ($handle) {
                        fclose($handle);
                    }
                }
                $this->send(self::CMD_FILE_CLOSE_ASK);
                $this->expect(self::CMD_FILE_CLOSE_ANSWER);
            }
        }
        throw new HuiduException('LEDWALL_PROTOCOL', 'Die Anzeige fordert mehr Dateien an, als das Programm enthält');
    }

    /**
     * Dateiliste der Karte zerlegen
     *
     * Je Eintrag: Länge des Namens (16 Bit), dann nullterminiert Name, Zielpfad
     * auf der Karte, Prüfsumme und bereits vorhandene Grösse.
     *
     * @return array[] Einträge mit name und path
     */
    private static function parseFileList(string $payload): array {
        $entries = [];
        $offset = 0;
        while ($offset + 2 < strlen($payload)) {
            $fields = explode("\x00", substr($payload, $offset + 2), 5);
            if (count($fields) < 5) {
                break;
            }
            $entries[] = ['name' => $fields[0], 'path' => $fields[1]];
            $offset += 2 + strlen($fields[0]) + strlen($fields[1]) + strlen($fields[2]) + strlen($fields[3]) + 4;
        }
        return $entries;
    }

    // ── Verbindung ───────────────────────────────────────────────────────

    /** Verbindung zum Hauptanschluss öffnen und als OSERP anmelden */
    private function login(): void {
        $this->open(self::PORT_MAIN);
        $this->send(self::CMD_VERSION_ASK, pack('V', self::PROTOCOL_VERSION));
        $this->expect(self::CMD_VERSION_ANSWER);
        $client = substr(md5(php_uname('n')), 0, 16).',,'.date('Y/m/d H:i:s').',OSERP';
        $this->send(self::CMD_CLIENT_ASK, $client."\x00");
        $this->expect(self::CMD_CLIENT_ANSWER);
    }

    private function requireUnlocked(): void {
        $this->send(self::CMD_LOCKED_ASK);
        if (ord($this->expect(self::CMD_LOCKED_ANSWER)[0] ?? "\x00") !== 0) {
            throw new HuiduException('LEDWALL_LOCKED', 'Die Anzeige ist mit einem Gerätepasswort gesperrt');
        }
    }

    /**
     * Einen XML-Befehl senden und die Antwort lesen
     *
     * Anfrage und Antwort laufen als Inhaltspakete: Beginn, Daten in Stücken,
     * Ende — erst von hier zur Karte, dann genauso von der Karte hierher.
     *
     * @param string $inner ein oder mehrere `<in method="…">`-Blöcke
     * @return string XML der Antwort
     */
    private function exchange(string $inner): string {
        $xml = "<?xml version=\"1.0\" encoding=\"utf-8\"?>\n<sdk guid=\"##GUID\">\n".$inner."\n</sdk>";
        $this->send(self::CMD_CONTENT_START, pack('vv', 0, 0));
        $this->expect(self::CMD_CONTENT_START_ANSWER);
        foreach (str_split($xml, self::CHUNK_SIZE) as $part) {
            $this->send(self::CMD_CONTENT_DATA, pack('v', 0).$part);
            $this->expect(self::CMD_CONTENT_DATA_ANSWER);
        }
        $this->send(self::CMD_CONTENT_END, pack('v', 0));
        $this->expect(self::CMD_CONTENT_END_ANSWER);

        $this->expect(self::CMD_CONTENT_START);
        $this->send(self::CMD_CONTENT_START_ANSWER, pack('v', 0));
        $answer = '';
        while (true) {
            [$cmd, $payload] = $this->receive();
            if ($cmd === self::CMD_CONTENT_DATA) {
                $answer .= substr($payload, 2);
                $this->send(self::CMD_CONTENT_DATA_ANSWER, pack('v', 0));
            } elseif ($cmd === self::CMD_CONTENT_END) {
                $this->send(self::CMD_CONTENT_END_ANSWER, pack('v', 0));
                return $answer;
            } else {
                throw new HuiduException('LEDWALL_PROTOCOL', sprintf('Unerwartete Antwort der Anzeige (%d)', $cmd));
            }
        }
    }

    /**
     * Einen XML-Befehl über die Schnittstelle für Fremdprogramme (Port 10001) senden
     *
     * Die Antwort kann in mehreren Paketen kommen; jedes nennt die Gesamtlänge.
     */
    private function sdkPortCall(string $guid, string $inner): string {
        $xml = '<?xml version="1.0" encoding="utf-8"?><sdk guid="'.$guid.'">'.$inner.'</sdk>';
        $this->send(self::CMD_SDK_XML_ASK, pack('VV', strlen($xml), 0).$xml);
        $answer = '';
        do {
            $part = $this->expect(self::CMD_SDK_XML_ANSWER);
            if (strlen($part) < 8) {
                throw new HuiduException('LEDWALL_PROTOCOL', 'Unvollständige Antwort der Anzeige');
            }
            $total = unpack('V', $part)[1];
            $answer .= substr($part, 8);
        } while (strlen($answer) < $total);
        return $answer;
    }

    private function open(int $port): void {
        $this->close();
        $socket = @stream_socket_client('tcp://'.$this->host.':'.$port, $errno, $errstr, $this->timeout);
        if (!$socket) {
            throw new HuiduException('LEDWALL_UNREACHABLE', 'Anzeige nicht erreichbar: '.$errstr);
        }
        stream_set_timeout($socket, (int)$this->timeout, (int)(fmod($this->timeout, 1) * 1000000));
        $this->socket = $socket;
    }

    private function close(): void {
        if ($this->socket) {
            fclose($this->socket);
            $this->socket = null;
        }
    }

    private function send(int $cmd, string $payload = ''): void {
        $packet = pack('vv', 4 + strlen($payload), $cmd).$payload;
        if (strlen($packet) > 0xffff || @fwrite($this->socket, $packet) !== strlen($packet)) {
            throw new HuiduException('LEDWALL_CONNECTION', 'Senden an die Anzeige fehlgeschlagen');
        }
    }

    private function read(int $length): string {
        $data = '';
        while (strlen($data) < $length) {
            $part = fread($this->socket, $length - strlen($data));
            if ($part === false || $part === '') {
                throw new HuiduException('LEDWALL_CONNECTION', 'Die Anzeige hat die Verbindung beendet oder antwortet nicht');
            }
            $data .= $part;
        }
        return $data;
    }

    /**
     * Nächstes Paket lesen; Lebenszeichen-Anfragen der Karte werden dabei beantwortet
     *
     * @return array [Befehlsnummer, Nutzdaten]
     */
    private function receive(): array {
        while (true) {
            $header = unpack('vlength/vcmd', $this->read(4));
            $payload = $header['length'] > 4 ? $this->read($header['length'] - 4) : '';
            if ($header['cmd'] === self::CMD_HEARTBEAT_ASK) {
                $this->send(self::CMD_HEARTBEAT_ANSWER);
                continue;
            }
            return [$header['cmd'], $payload];
        }
    }

    /**
     * Nächstes Paket lesen und sicherstellen, dass es die erwartete Antwort ist
     *
     * @return string Nutzdaten des Pakets
     */
    private function expect(int $cmd): string {
        [$received, $payload] = $this->receive();
        if ($received !== $cmd) {
            throw new HuiduException('LEDWALL_PROTOCOL', sprintf('Unerwartete Antwort der Anzeige (%d statt %d)', $received, $cmd));
        }
        return $payload;
    }

    /** Antwort lesen, deren Nutzdaten ein Ergebniscode sind (0 = in Ordnung) */
    private function expectOk(int $cmd, string $message): void {
        $answer = $this->expect($cmd);
        if (strlen($answer) >= 2 && unpack('v', $answer)[1] !== 0) {
            throw new HuiduException('LEDWALL_REJECTED', $message);
        }
    }

    /** Uhrzeit als HH:MM:SS; nimmt auch HH:MM */
    private static function clock(string $time): string {
        if (!preg_match('/^(\d{1,2}):(\d{2})(?::(\d{2}))?/', $time, $match)) {
            return '00:00:00';
        }
        return sprintf('%02d:%02d:%02d', min(23, (int)$match[1]), min(59, (int)$match[2]), min(59, (int)($match[3] ?? 0)));
    }

    private static function percent(int $value): int {
        return max(1, min(100, $value));
    }

    private static function xml(string $value): string {
        return htmlspecialchars($value, ENT_QUOTES | ENT_XML1, 'UTF-8');
    }

    private static function uuid(): string {
        $bytes = random_bytes(16);
        $bytes[6] = chr((ord($bytes[6]) & 0x0f) | 0x40);
        $bytes[8] = chr((ord($bytes[8]) & 0x3f) | 0x80);
        return vsprintf('%s%s-%s-%s-%s-%s%s%s', str_split(bin2hex($bytes), 4));
    }
}
