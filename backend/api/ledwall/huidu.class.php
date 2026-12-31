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
 * Die Karte kennt zwei Wege:
 *
 *   Port 9527   Programmübertragung. Denselben Weg nehmen die Hersteller-
 *               programme (HDPlayer, LedArt): eine Programmbeschreibung als XML
 *               („config.boo") und dazu die Inhalte als Dateien. Texte werden
 *               nicht von der Karte gesetzt, sondern als fertiges Bild geliefert.
 *   Port 10001  Schnittstelle für Fremdprogramme. Auf der HD-C16L beantwortet
 *               sie nur wenige Befehle; genutzt wird hier das Bildschirmfoto.
 *
 * Jedes Paket beginnt mit zwei 16-Bit-Zahlen (Little Endian): der Gesamtlänge
 * einschliesslich dieses Kopfes und der Befehlsnummer.
 *
 * Bewusst eine Klasse und keine losen Funktionen: jede benutzerdefinierte
 * Funktion ist über `action` als API-Aufruf erreichbar (api.call.php).
 */
class HuiduLedCard {
    public const PORT_PROJECT = 9527;
    public const PORT_SDK = 10001;

    private const PROTOCOL_VERSION = 0x01000007;
    private const SDK_VERSION = 0x01000005;
    private const CHUNK_SIZE = 8000;

    /** Einblendeffekt „sofort zeigen“ (stehende Seite) */
    private const EFFECT_IMMEDIATE = 0;
    /** Einblendeffekt „fortlaufend nach links“ (Laufschrift) */
    private const EFFECT_SCROLL_LEFT = 21;

    /**
     * Laufgeschwindigkeit in Pixeln je Sekunde je Geschwindigkeitsstufe der
     * Karte (inSpeed; 0 = am schnellsten). Gemessen an einer HD-C16L: je Stufe
     * 60 Pixel je Sekunde weniger; die Stufen darüber (5 = 30, 6 = 20) sind für
     * Laufschrift zu langsam. Jedes Bildschirmfoto (screenshot()) hält die
     * Laufschrift auf der Anzeige kurz an — während sie läuft, nur selten abrufen.
     */
    public const SCROLL_PIXELS_PER_SECOND = [0 => 300, 1 => 240, 2 => 180, 3 => 120, 4 => 60];

    // Programmübertragung (Port 9527)
    private const CMD_VERSION_ASK = 0x000b;
    private const CMD_VERSION_ANSWER = 0x000c;
    private const CMD_FILE_LIST_ASK = 0x0011;
    private const CMD_FILE_LIST_ANSWER = 0x0012;
    private const CMD_FILE_OPEN_ASK = 0x0017;
    private const CMD_FILE_OPEN_ANSWER = 0x0018;
    private const CMD_FILE_DATA_ASK = 0x0019;
    private const CMD_FILE_DATA_ANSWER = 0x001a;
    private const CMD_FILE_CLOSE_ASK = 0x001b;
    private const CMD_FILE_CLOSE_ANSWER = 0x001c;
    private const CMD_UPDATE_ASK = 0x0200;
    private const CMD_UPDATE_ANSWER = 0x0201;
    private const CMD_CONFIG_DATA_ASK = 0x0202;
    private const CMD_CONFIG_DATA_ANSWER = 0x0203;
    private const CMD_CONFIG_END_ASK = 0x0204;
    private const CMD_CONFIG_END_ANSWER = 0x0205;
    private const CMD_BUSY_ASK = 0x0206;
    private const CMD_BUSY_ANSWER = 0x0207;
    private const CMD_LOCKED_ASK = 0x040a;
    private const CMD_LOCKED_ANSWER = 0x040b;
    private const CMD_CLIENT_ASK = 0x0410;
    private const CMD_CLIENT_ANSWER = 0x0411;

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

    /**
     * Gerätekennung der Karte lesen, zum Beispiel „C16L-B26-0F438"
     *
     * Der Teil vor dem ersten Bindestrich ist das Kartenmodell.
     *
     * @return string Gerätekennung
     */
    public function deviceId(): string {
        $socket = @stream_socket_client('udp://'.$this->host.':'.self::PORT_PROJECT, $errno, $errstr, $this->timeout);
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
            return $this->askBusy();
        } finally {
            $this->close();
        }
    }

    /**
     * Programme auf die Karte übertragen; sie ersetzen alle bisherigen Programme
     *
     * @param string $model Kartenmodell, wie es die Gerätekennung nennt (z.B. C16L)
     * @param int $width Breite der Anzeige in Pixeln
     * @param int $height Höhe der Anzeige in Pixeln
     * @param array $pages Seiten in Abspielreihenfolge, je Seite:
     *                     name (string), png (string, Bilddaten in Anzeigegrösse),
     *                     hold_seconds (int|float, Standzeit).
     *                     Laufschrift: scroll_level (int, Geschwindigkeitsstufe aus
     *                     SCROLL_PIXELS_PER_SECOND) und als png ein Band in Höhe der
     *                     Anzeige, beliebig breit — die Karte schiebt es von rechts
     *                     nach links durch, bis sein Ende den rechten Rand erreicht
     */
    public function sendProgram(string $model, int $width, int $height, array $pages): void {
        if (!$pages) {
            throw new HuiduException('LEDWALL_NO_PAGES', 'Kein Text zum Senden vorhanden');
        }
        $files = [];
        foreach ($pages as $index => $page) {
            $md5 = md5($page['png']);
            $pages[$index]['md5'] = $md5;
            $files[$md5.'.png'] = $page['png'];
        }
        $config = $this->buildConfig($model, $width, $height, $pages);

        $this->login();
        try {
            if ($this->askBusy()) {
                throw new HuiduException('LEDWALL_BUSY', 'Die Anzeige ist belegt und nimmt gerade kein Programm an');
            }
            $this->send(self::CMD_LOCKED_ASK);
            if (ord($this->expect(self::CMD_LOCKED_ANSWER)[0] ?? "\x00") !== 0) {
                throw new HuiduException('LEDWALL_LOCKED', 'Die Anzeige ist mit einem Gerätepasswort gesperrt');
            }

            $this->send(self::CMD_UPDATE_ASK, pack('V', 0));
            $this->expect(self::CMD_UPDATE_ANSWER);
            foreach (str_split($config, self::CHUNK_SIZE) as $index => $part) {
                $this->send(self::CMD_CONFIG_DATA_ASK, pack('v', $index).$part);
                $this->expectOk(self::CMD_CONFIG_DATA_ANSWER, 'Die Anzeige hat die Programmbeschreibung abgelehnt');
            }
            $this->send(self::CMD_CONFIG_END_ASK, pack('v', 0));
            $this->expectOk(self::CMD_CONFIG_END_ANSWER, 'Die Anzeige hat die Programmbeschreibung abgelehnt');

            $this->send(self::CMD_UPDATE_ASK, pack('V', 1));
            $this->expect(self::CMD_UPDATE_ANSWER);
            $this->uploadMissingFiles($files);
            $this->send(self::CMD_UPDATE_ASK, pack('V', 1));
            $this->expect(self::CMD_UPDATE_ANSWER);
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
            $answer = $this->sdkCall('##GUID', '<in method="GetIFVersion"><version value="1000000"/></in>');
            if (!preg_match('/guid="([^"]+)"/', $answer, $match)) {
                throw new HuiduException('LEDWALL_PROTOCOL', 'Die Anzeige hat die Anmeldung nicht bestätigt');
            }
            $answer = $this->sdkCall($match[1], '<in method="GetScreenshot2"><image height="0" width="0" rawFb="false"/></in>');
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
     * Programmbeschreibung („config.boo") aufbauen
     *
     * Jede Seite wird ein eigenes Programm mit einer Fläche über die ganze
     * Anzeige. `setSize="0"` leert zuvor die Programmliste der Karte. Die
     * Standzeit zählt die Karte in Zehntelsekunden.
     */
    private function buildConfig(string $model, int $width, int $height, array $pages): string {
        $xml = "<?xml version='1.0' encoding='utf-8' standalone='yes' ?><config.boo><content>"
            .'<screen action="update" model="'.self::xml($model).'" width="'.$width.'" height="'.$height.'" />'
            .'<channel setSize="0" />';
        foreach ($pages as $page) {
            $scroll = isset($page['scroll_level']);
            $speed = $scroll ? max(0, min(array_key_last(self::SCROLL_PIXELS_PER_SECOND), (int)$page['scroll_level'])) : 4;
            // Standzeit in Zehntelsekunden; Laufschrift läuft einmal durch und braucht keine
            $hold = $scroll ? 0 : max(1, (int)round(((float)($page['hold_seconds'] ?? 5)) * 10));
            $xml .= '<channel guid="'.self::uuid().'" action="add" name="'.self::xml((string)($page['name'] ?? '')).'">'
                .'<area action="add" index="0">'
                .'<rectangle width="'.$width.'" height="'.$height.'" x="0" y="0" />'
                .'<render alpha="255" />'
                .'<materials><text action="add">'
                .'<effect holdTime="'.$hold.'" in="'.($scroll ? self::EFFECT_SCROLL_LEFT : self::EFFECT_IMMEDIATE).'" out="0" outSpeed="'.$speed.'" inSpeed="'.$speed.'" />'
                .'<pageCount>1</pageCount>'
                .'<file size="'.strlen($page['png']).'" path="'.$page['md5'].'.png" md5="'.$page['md5'].'" key="" />'
                .'<singleMode>'.($scroll ? 1 : 0).'</singleMode>'
                .'</text></materials></area></channel>';
        }
        return $xml.'</content></config.boo>';
    }

    /**
     * Dateien nachliefern, die der Karte noch fehlen
     *
     * Die Karte nennt nach der Programmbeschreibung die Dateien, die sie
     * braucht und noch nicht hat — mehrere je Antwort, bis eine leere Antwort
     * kommt. Was sie schon kennt (gleiche Prüfsumme), fragt sie nicht an.
     *
     * @param array $files Dateiname => Inhalt
     */
    private function uploadMissingFiles(array $files): void {
        for ($round = 0; $round <= count($files); $round++) {
            $this->send(self::CMD_FILE_LIST_ASK);
            $entries = self::parseFileList($this->expect(self::CMD_FILE_LIST_ANSWER));
            if (!$entries) {
                return;
            }
            foreach ($entries as $entry) {
                if (!isset($files[$entry['name']]) || $entry['path'] === '') {
                    throw new HuiduException('LEDWALL_PROTOCOL', 'Die Anzeige verlangt eine unbekannte Datei: '.$entry['name']);
                }
                $this->send(self::CMD_FILE_OPEN_ASK, $entry['path']."\x00");
                $this->expect(self::CMD_FILE_OPEN_ANSWER);
                foreach (str_split($files[$entry['name']], self::CHUNK_SIZE) as $part) {
                    $this->send(self::CMD_FILE_DATA_ASK, $part);
                    $this->expect(self::CMD_FILE_DATA_ANSWER);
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

    /** Verbindung zur Programmübertragung öffnen und als OSERP anmelden */
    private function login(): void {
        $this->open(self::PORT_PROJECT);
        $this->send(self::CMD_VERSION_ASK, pack('V', self::PROTOCOL_VERSION));
        $this->expect(self::CMD_VERSION_ANSWER);
        $client = substr(md5(php_uname('n')), 0, 16).',,'.date('Y/m/d H:i:s').',OSERP';
        $this->send(self::CMD_CLIENT_ASK, $client."\x00");
        $this->expect(self::CMD_CLIENT_ANSWER);
    }

    private function askBusy(): bool {
        $this->send(self::CMD_BUSY_ASK);
        $answer = $this->expect(self::CMD_BUSY_ANSWER);
        return strlen($answer) >= 4 && unpack('V', $answer)[1] !== 0;
    }

    /**
     * Einen XML-Befehl über die Schnittstelle für Fremdprogramme senden
     *
     * Die Antwort kann in mehreren Paketen kommen; jedes nennt die Gesamtlänge.
     */
    private function sdkCall(string $guid, string $inner): string {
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
     * Nächstes Paket lesen und sicherstellen, dass es die erwartete Antwort ist
     *
     * @return string Nutzdaten des Pakets
     */
    private function expect(int $cmd): string {
        $header = unpack('vlength/vcmd', $this->read(4));
        $payload = $header['length'] > 4 ? $this->read($header['length'] - 4) : '';
        if ($header['cmd'] !== $cmd) {
            throw new HuiduException('LEDWALL_PROTOCOL', sprintf(
                'Unerwartete Antwort der Anzeige (0x%04x statt 0x%04x)', $header['cmd'], $cmd
            ));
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
