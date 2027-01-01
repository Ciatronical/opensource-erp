<?php
// backend/api/ledwall/media.class.php

/**
 * Fehler beim Aufbereiten eines Inhalts für die LED-Anzeige
 *
 * Der Code ist ein stabiler Fehlerschlüssel für die Oberfläche, die Nachricht
 * der deutsche Klartext für Protokoll und API-Tester.
 */
class LedwallMediaException extends RuntimeException {
    public string $errorCode;

    public function __construct(string $errorCode, string $message) {
        parent::__construct($message);
        $this->errorCode = $errorCode;
    }
}

/**
 * Bereitet Bilder, Animationen, Videos, QR-Codes sowie die Bildbausteine von
 * Uhr und Countdown für die LED-Anzeige auf
 *
 * Die Steuerkarte zeigt Dateien in genau der Grösse ihres Bereichs; skaliert
 * und umgerechnet wird deshalb hier. Stehende Bilder rechnet PHP (gd) um,
 * Animationen und Videos ffmpeg. Umgerechnete Animationen und Videos liegen im
 * Zwischenspeicher (Ordner cache unter $dir) und entstehen nur einmal je Grösse.
 *
 * Bewusst eine Klasse und keine losen Funktionen: jede benutzerdefinierte
 * Funktion ist über `action` als API-Aufruf erreichbar (api.call.php).
 */
class LedwallMedia {
    /** Ordner der Mediathek im Datenverzeichnis der Firma; setzt die Schnittstelle */
    public static string $dir = '';

    /** Längste Animation und längstes Video in Sekunden, die umgerechnet werden */
    private const MAX_ANIMATION_SECONDS = 30;
    private const MAX_VIDEO_SECONDS = 600;

    /** Bezugsgrösse in Pixeln, an der die Breiten von Uhr und Countdown gemessen werden */
    private const REFERENCE_PX = 100;

    // ── Programme und Ordner ─────────────────────────────────────────────

    /**
     * Pfad zu einem Hilfsprogramm; einmal je Aufruf gesucht
     *
     * @param string $name ffmpeg | ffprobe | qrencode
     * @return string|null null, wenn es nicht installiert ist oder exec gesperrt ist
     */
    public static function binary(string $name): ?string {
        static $cache = [];
        if (array_key_exists($name, $cache)) {
            return $cache[$name];
        }
        $cache[$name] = null;
        if (!in_array($name, ['ffmpeg', 'ffprobe', 'qrencode'], true) || !function_exists('exec')) {
            return null;
        }
        foreach (['/usr/bin/'.$name, '/usr/local/bin/'.$name, trim((string)@shell_exec('command -v '.$name.' 2>/dev/null'))] as $path) {
            if ($path !== '' && is_executable($path)) {
                return $cache[$name] = $path;
            }
        }
        return null;
    }

    /** Pfad einer Datei der Mediathek */
    public static function path(string $filename): string {
        return self::$dir.'/'.basename($filename);
    }

    /** Ordner für umgerechnete Dateien; wird bei Bedarf angelegt */
    private static function cacheDir(): string {
        $dir = self::$dir.'/cache';
        if (!is_dir($dir) && !@mkdir($dir, 0775, true) && !is_dir($dir)) {
            throw new LedwallMediaException('LEDWALL_DIR_NOT_WRITABLE', 'Der Ordner der Mediathek ist nicht beschreibbar: '.$dir);
        }
        return $dir;
    }

    /** Zwischengespeicherte Fassungen einer Datei der Mediathek entfernen */
    public static function forget(string $filename): void {
        foreach (glob(self::$dir.'/cache/'.pathinfo(basename($filename), PATHINFO_FILENAME).'-*') ?: [] as $cached) {
            @unlink($cached);
        }
    }

    // ── Dateien untersuchen ──────────────────────────────────────────────

    /**
     * Art und Masse einer hochgeladenen Datei bestimmen
     *
     * @param string $path Pfad der Datei
     * @return array kind (image|animation|video), extension, width, height, duration (Sekunden oder null)
     */
    public static function probe(string $path): array {
        $info = @getimagesize($path);
        $extension = [IMAGETYPE_PNG => 'png', IMAGETYPE_JPEG => 'jpg', IMAGETYPE_GIF => 'gif', IMAGETYPE_WEBP => 'webp', IMAGETYPE_BMP => 'bmp'][$info[2] ?? 0] ?? null;
        if ($extension !== null) {
            $animated = false;
            if ($extension === 'gif') {
                // Mehr als ein Bild im GIF = Animation (jedes Bild beginnt mit einem Steuerblock)
                $animated = preg_match_all('/\x00\x21\xF9\x04.{4}\x00[\x2C\x21]/s', (string)file_get_contents($path)) > 1;
            }
            $duration = $animated ? (self::ffprobe($path)['duration'] ?? null) : null;
            return ['kind' => $animated ? 'animation' : 'image', 'extension' => $extension,
                'width' => (int)$info[0], 'height' => (int)$info[1], 'duration' => $duration];
        }
        $mime = (string)@mime_content_type($path);
        $extension = ['video/mp4' => 'mp4', 'video/quicktime' => 'mov', 'video/webm' => 'webm', 'video/x-matroska' => 'mkv',
            'video/x-msvideo' => 'avi', 'video/3gpp' => '3gp', 'video/x-m4v' => 'm4v', 'video/mpeg' => 'mpg'][$mime] ?? null;
        if ($extension === null) {
            throw new LedwallMediaException('LEDWALL_FILE_TYPE', 'Nur Bilder (PNG, JPEG, GIF, WebP, BMP) und Videos sind möglich');
        }
        if (self::binary('ffprobe') === null) {
            throw new LedwallMediaException('LEDWALL_FFMPEG_MISSING', 'Für Videos muss auf dem Server ffmpeg installiert sein');
        }
        $video = self::ffprobe($path);
        if (!$video || empty($video['width'])) {
            throw new LedwallMediaException('LEDWALL_FILE_TYPE', 'Das Video ist nicht lesbar');
        }
        return ['kind' => 'video', 'extension' => $extension] + $video;
    }

    /** @return array|null width, height, duration des ersten Bildstroms */
    private static function ffprobe(string $path): ?array {
        $ffprobe = self::binary('ffprobe');
        if ($ffprobe === null) {
            return null;
        }
        $json = json_decode((string)@shell_exec(escapeshellarg($ffprobe).' -v error -select_streams v:0 -show_entries stream=width,height,duration:format=duration -of json '.escapeshellarg($path).' 2>/dev/null'), true);
        $stream = $json['streams'][0] ?? null;
        if (!$stream) {
            return null;
        }
        $duration = (float)($stream['duration'] ?? $json['format']['duration'] ?? 0);
        return ['width' => (int)($stream['width'] ?? 0), 'height' => (int)($stream['height'] ?? 0), 'duration' => $duration > 0 ? round($duration, 2) : null];
    }

    // ── Stehende Bilder ──────────────────────────────────────────────────

    /**
     * Bild in eine Fläche einpassen
     *
     * @param string $path Pfad der Bilddatei
     * @param int $width Breite der Fläche
     * @param int $height Höhe der Fläche
     * @param string $fit contain (ganz sichtbar), cover (füllt, schneidet ab) oder stretch (verzerrt)
     * @param string|null $background Farbe der freien Fläche; null = durchsichtig (auf der Anzeige aus)
     * @return GdImage
     */
    public static function fit(string $path, int $width, int $height, string $fit = 'contain', ?string $background = null): GdImage {
        $source = @imagecreatefromstring((string)@file_get_contents($path));
        if (!$source) {
            throw new LedwallMediaException('LEDWALL_FILE_UNREADABLE', 'Das Bild ist nicht lesbar: '.basename($path));
        }
        $sourceWidth = imagesx($source);
        $sourceHeight = imagesy($source);
        $target = LedwallTextImage::canvas($width, $height, $background);
        if ($fit === 'stretch') {
            imagecopyresampled($target, $source, 0, 0, 0, 0, $width, $height, $sourceWidth, $sourceHeight);
            return $target;
        }
        $scale = $fit === 'cover'
            ? max($width / $sourceWidth, $height / $sourceHeight)
            : min($width / $sourceWidth, $height / $sourceHeight);
        $scaledWidth = max(1, (int)round($sourceWidth * $scale));
        $scaledHeight = max(1, (int)round($sourceHeight * $scale));
        imagecopyresampled($target, $source, intdiv($width - $scaledWidth, 2), intdiv($height - $scaledHeight, 2),
            0, 0, $scaledWidth, $scaledHeight, $sourceWidth, $sourceHeight);
        return $target;
    }

    /**
     * QR-Code in eine Fläche setzen: schwarze Punkte auf hellem Feld, so gross wie möglich
     *
     * @param string $text Inhalt des Codes (z.B. eine Webadresse)
     * @param int $width Breite der Fläche
     * @param int $height Höhe der Fläche
     * @param string|null $light Farbe des hellen Feldes; null = weiss
     * @return GdImage
     */
    public static function qr(string $text, int $width, int $height, ?string $light = null): GdImage {
        $qrencode = self::binary('qrencode');
        if ($qrencode === null) {
            throw new LedwallMediaException('LEDWALL_QRENCODE_MISSING', 'Für QR-Codes muss auf dem Server qrencode installiert sein');
        }
        // Ein Bildpunkt je Punkt des Codes, zwei Punkte Rand — vergrössert wird unten ohne Glättung
        $png = (string)@shell_exec(escapeshellarg($qrencode).' -t PNG -s 1 -m 2 -l M -o - -- '.escapeshellarg($text).' 2>/dev/null');
        $code = $png !== '' ? @imagecreatefromstring($png) : false;
        if (!$code) {
            throw new LedwallMediaException('LEDWALL_QR_FAILED', 'Der QR-Code liess sich nicht erzeugen (Inhalt zu lang?)');
        }
        // qrencode liefert ein Palettenbild: erst als Echtfarbbild lassen sich die Punkte nach Helligkeit lesen
        imagepalettetotruecolor($code);
        $modules = imagesx($code);
        $scale = max(1, intdiv(min($width, $height), $modules));
        $side = $modules * $scale;
        $target = LedwallTextImage::canvas($width, $height);
        $field = imagecolorallocate($target, ...($light ? LedwallTextImage::rgb($light) : [255, 255, 255]));
        $dot = imagecolorallocate($target, 0, 0, 0);
        $left = intdiv($width - $side, 2);
        $top = intdiv($height - $side, 2);
        imagefilledrectangle($target, $left, $top, $left + $side - 1, $top + $side - 1, $field);
        for ($y = 0; $y < $modules; $y++) {
            for ($x = 0; $x < $modules; $x++) {
                if ((imagecolorat($code, $x, $y) & 0xFF) < 128) {
                    imagefilledrectangle($target, $left + $x * $scale, $top + $y * $scale,
                        $left + ($x + 1) * $scale - 1, $top + ($y + 1) * $scale - 1, $dot);
                }
            }
        }
        return $target;
    }

    /**
     * Testbild zum Prüfen der Anzeige
     *
     * @param string $name red, green, blue, white (Vollfarbe: tote Punkte finden) oder grid (Gitter: Lage und Schärfe)
     * @return GdImage
     */
    public static function pattern(string $name, int $width, int $height): GdImage {
        $colors = ['red' => '#ff0000', 'green' => '#00ff00', 'blue' => '#0000ff', 'white' => '#ffffff'];
        if (isset($colors[$name])) {
            return LedwallTextImage::canvas($width, $height, $colors[$name]);
        }
        $image = LedwallTextImage::canvas($width, $height, '#000000');
        $line = imagecolorallocate($image, 255, 255, 255);
        $step = max(8, intdiv($height, 6));
        for ($x = 0; $x < $width; $x += $step) {
            imageline($image, $x, 0, $x, $height - 1, $line);
        }
        for ($y = 0; $y < $height; $y += $step) {
            imageline($image, 0, $y, $width - 1, $y, $line);
        }
        imagerectangle($image, 0, 0, $width - 1, $height - 1, imagecolorallocate($image, 255, 0, 0));
        return $image;
    }

    // ── Animationen und Videos ───────────────────────────────────────────

    /**
     * Einzelbilder zu einer endlos laufenden GIF-Animation verbinden
     *
     * gd kann nur einzelne GIF-Bilder schreiben. Hier wird jedes Bild einzeln
     * als GIF erzeugt und sein Farbvorrat samt Bilddaten in eine gemeinsame
     * Datei übernommen (GIF89a mit Schleifenvermerk).
     *
     * @param GdImage[] $frames Bilder gleicher Grösse
     * @param int[] $delays Standzeit je Bild in Hundertstelsekunden
     * @return string GIF-Bilddaten
     */
    public static function gif(array $frames, array $delays): string {
        $width = imagesx($frames[0]);
        $height = imagesy($frames[0]);
        $gif = 'GIF89a'.pack('vvCCC', $width, $height, 0x70, 0, 0)
            ."\x21\xFF\x0BNETSCAPE2.0\x03\x01\x00\x00\x00";
        foreach ($frames as $index => $frame) {
            // Auf einen schwarzen Grund legen: GIF kennt keine halbe Durchsichtigkeit
            $flat = imagecreatetruecolor($width, $height);
            imagecopy($flat, $frame, 0, 0, 0, 0, $width, $height);
            imagetruecolortopalette($flat, false, 255);
            ob_start();
            imagegif($flat);
            $single = (string)ob_get_clean();

            $packed = ord($single[10]);
            $tableSize = ($packed & 0x80) ? 3 * (1 << (($packed & 0x07) + 1)) : 0;
            $table = substr($single, 13, $tableSize);
            $offset = 13 + $tableSize;
            // Erweiterungsblöcke überspringen bis zum Bildblock (0x2C)
            while ($offset < strlen($single) && $single[$offset] === "\x21") {
                $offset += 2;
                while (($length = ord($single[$offset])) !== 0) {
                    $offset += $length + 1;
                }
                $offset++;
            }
            if (($single[$offset] ?? '') !== "\x2C") {
                throw new LedwallMediaException('LEDWALL_ANIMATION_FAILED', 'Die Animation liess sich nicht erzeugen');
            }
            $data = substr($single, $offset + 10, -1);
            $gif .= "\x21\xF9\x04\x04".pack('v', max(2, (int)($delays[$index] ?? 10)))."\x00\x00"
                ."\x2C".pack('vvvvC', 0, 0, $width, $height, 0x80 | ($packed & 0x07))
                .$table.$data;
        }
        return $gif.';';
    }

    /**
     * Animation (GIF) auf die Grösse einer Fläche umrechnen
     *
     * @return string Pfad der umgerechneten Datei im Zwischenspeicher
     */
    public static function animation(string $path, int $width, int $height, string $fit = 'contain', ?string $background = null): string {
        $target = self::cached($path, $width, $height, $fit, $background, 'gif');
        if (!is_file($target)) {
            self::ffmpeg('-t '.self::MAX_ANIMATION_SECONDS.' -i '.escapeshellarg($path).' -vf '
                .escapeshellarg(self::fitFilter($width, $height, $fit, $background).',split[a][b];[a]palettegen=reserve_transparent=0[p];[b][p]paletteuse')
                .' -loop 0', $target);
        }
        return $target;
    }

    /**
     * Video auf die Grösse einer Fläche umrechnen (H.264 in MP4, wie die Hersteller-App)
     *
     * @return array path (Datei im Zwischenspeicher), width, height, duration (Sekunden)
     */
    public static function video(string $path, int $width, int $height, string $fit = 'contain'): array {
        // H.264 verlangt gerade Kantenlängen; die Karte zieht das Bild auf den Bereich
        $evenWidth = max(2, $width - $width % 2);
        $evenHeight = max(2, $height - $height % 2);
        $target = self::cached($path, $evenWidth, $evenHeight, $fit, null, 'mp4');
        if (!is_file($target)) {
            self::ffmpeg('-t '.self::MAX_VIDEO_SECONDS.' -i '.escapeshellarg($path).' -vf '
                .escapeshellarg(self::fitFilter($evenWidth, $evenHeight, $fit, null).',format=yuv420p')
                .' -c:v libx264 -preset veryfast -crf 20 -c:a libmp3lame -movflags +faststart', $target);
        }
        $probe = self::ffprobe($target);
        return ['path' => $target, 'width' => $evenWidth, 'height' => $evenHeight, 'duration' => (float)($probe['duration'] ?? 0) ?: 10.0];
    }

    /**
     * Standbild eines Videos für die Vorschau
     *
     * @return GdImage
     */
    public static function poster(string $path, int $width, int $height, string $fit = 'contain'): GdImage {
        $target = self::cached($path, $width, $height, $fit, null, 'jpg');
        if (!is_file($target)) {
            self::ffmpeg('-i '.escapeshellarg($path).' -vf '.escapeshellarg('thumbnail=50,'.self::fitFilter($width, $height, $fit, null)).' -frames:v 1', $target);
        }
        $image = @imagecreatefromjpeg($target);
        if (!$image) {
            throw new LedwallMediaException('LEDWALL_FILE_UNREADABLE', 'Das Video ist nicht lesbar: '.basename($path));
        }
        return $image;
    }

    /** ffmpeg-Filter, der ein Bild in eine Fläche einpasst */
    private static function fitFilter(int $width, int $height, string $fit, ?string $background): string {
        if ($fit === 'stretch') {
            return 'scale='.$width.':'.$height;
        }
        if ($fit === 'cover') {
            return 'scale='.$width.':'.$height.':force_original_aspect_ratio=increase,crop='.$width.':'.$height;
        }
        $color = $background && preg_match('/^#?([0-9a-f]{6})$/i', $background, $match) ? '0x'.$match[1] : 'black';
        return 'scale='.$width.':'.$height.':force_original_aspect_ratio=decrease,pad='.$width.':'.$height.':(ow-iw)/2:(oh-ih)/2:color='.$color;
    }

    /** Pfad der umgerechneten Fassung einer Datei im Zwischenspeicher */
    private static function cached(string $path, int $width, int $height, string $fit, ?string $background, string $extension): string {
        $key = substr(md5($width.'x'.$height.$fit.(string)$background.filesize($path).filemtime($path)), 0, 12);
        return self::cacheDir().'/'.pathinfo($path, PATHINFO_FILENAME).'-'.$key.'.'.$extension;
    }

    /**
     * ffmpeg ausführen; das Ergebnis entsteht erst unter einem vorläufigen Namen
     *
     * @param string $arguments Eingabe und Filter (fertig maskiert)
     * @param string $target Zieldatei
     */
    private static function ffmpeg(string $arguments, string $target): void {
        $ffmpeg = self::binary('ffmpeg');
        if ($ffmpeg === null) {
            throw new LedwallMediaException('LEDWALL_FFMPEG_MISSING', 'Für Animationen und Videos muss auf dem Server ffmpeg installiert sein');
        }
        $temporary = dirname($target).'/.'.uniqid('', true).'.'.pathinfo($target, PATHINFO_EXTENSION);
        @set_time_limit(0);
        exec(escapeshellarg($ffmpeg).' -loglevel error -y '.$arguments.' '.escapeshellarg($temporary).' 2>&1', $output, $status);
        if ($status !== 0 || !is_file($temporary) || filesize($temporary) === 0) {
            @unlink($temporary);
            throw new LedwallMediaException('LEDWALL_CONVERT_FAILED', 'Die Datei liess sich nicht umrechnen: '.trim(implode(' ', array_slice($output, -2))));
        }
        rename($temporary, $target);
    }

    // ── Uhr und Countdown ────────────────────────────────────────────────

    /**
     * Bildbausteine einer Uhr in der passenden Grösse für eine Fläche
     *
     * Die Karte setzt die Uhr selbst aus Bildern zusammen: je ein Streifen mit
     * den Ziffern (gleich breite Felder) für Datum und Zeit, Trennzeichen sowie
     * je ein Bild je Wochentag und Monat. Sie verlangt den vollständigen Satz,
     * auch die Teile, die sie nicht zeigt — sonst überspringt sie die Seite.
     *
     * @param int $width Breite der Fläche
     * @param int $height Höhe der Fläche
     * @param array $options analog (bool), date, weekday, seconds (bool), color (Zeit), color_date, color_weekday,
     *                       bold (bool), font (Schriftname), locale (Sprache der Wochentage, z.B. de)
     * @return array files (Schlüssel der Karte => Datei), multiline, short_weekday (bool), space, font_px (int)
     */
    public static function clockFiles(int $width, int $height, array $options): array {
        $font = LedwallTextImage::fontFile((string)($options['font'] ?? ''), !empty($options['bold']));
        $names = self::calendarNames((string)($options['locale'] ?? 'de'));
        $showDate = !empty($options['date']);
        $showWeekday = !empty($options['weekday']);
        $seconds = !empty($options['seconds']);
        $reference = self::REFERENCE_PX;

        // Breiten bei Bezugsgrösse; sie wachsen im gleichen Verhältnis wie die Schrift
        $digit = self::cell('0123456789', $reference, $font);
        $timeWidth = ($seconds ? 6 : 4) * $digit + ($seconds ? 2 : 1) * self::cell(':', $reference, $font);
        $dateWidth = 8 * $digit + 2 * self::cell('.', $reference, $font);
        $longWidth = max(array_map(fn($name) => self::textWidth($name, $reference, $font), $names['weekdays']));
        $shortWidth = max(array_map(fn($name) => self::textWidth($name, $reference, $font), $names['weekdays_short']));

        $multiline = false;
        $shortWeekday = false;
        if (!empty($options['analog'])) {
            $px = max(8, (int)round(min($width, $height) / 7));
        } else {
            $best = 0.0;
            foreach ([false, true] as $short) {
                $parts = array_merge([$timeWidth], $showDate ? [$dateWidth] : [], $showWeekday ? [$short ? $shortWidth : $longWidth] : []);
                $count = count($parts);
                $single = min($height * 0.9, $width * 0.96 * $reference / (array_sum($parts) + ($count - 1) * $reference / 3));
                $stacked = $count > 1 ? min($height * 0.96 / ($count + ($count - 1) / 6), $width * 0.96 * $reference / max($parts)) : 0;
                foreach ([[$single, false], [$stacked, true]] as [$size, $lines]) {
                    // Ausgeschriebene Wochentage sind schöner: die Kurzform muss deutlich grösser ausfallen
                    $score = $size * ($short && $showWeekday ? 0.8 : 1.0);
                    if ($score > $best) {
                        [$best, $px, $multiline, $shortWeekday] = [$score, (int)floor($size), $lines, $short];
                    }
                }
            }
            $px = max(8, $px ?? 8);
        }

        $time = (string)($options['color'] ?? '#ffffff');
        $date = (string)($options['color_date'] ?? $time);
        $weekday = (string)($options['color_weekday'] ?? $time);
        $files = [];
        $add = function (string $key, GdImage $image) use (&$files): void {
            $files[$key] = HuiduLedCard::file(LedwallTextImage::png($image), 'png');
        };
        foreach (['_chWeek_' => 'weekdays', '_enWeek_' => 'weekdays', '_enWeekSim_' => 'weekdays_short'] as $key => $list) {
            foreach ($names[$list] as $index => $name) {
                $add($key.($index + 1), self::word($name, $px, $weekday, $font));
            }
        }
        foreach ($names['months'] as $index => $name) {
            $add('_dateEnMonth_'.($index + 1), self::word($name, $px, $date, $font));
        }
        $add('_dateChar', self::strip(', /', $px, $date, $font));
        $add('_dateNumber', self::strip('0123456789', $px, $date, $font));
        $add('_dateCh', self::strip('JMT', $px, $date, $font));
        $add('_Point', self::strip('.', $px, $date, $font));
        $add('_timeCh', self::strip('hms', $px, $time, $font));
        $add('_timeChar', self::strip(':', $px, $time, $font));
        $add('_timeNumber', self::strip('0123456789', $px, $time, $font));
        $add('_timeAM', self::strip('AM', $px, $time, $font));
        $add('_timePM', self::strip('PM', $px, $time, $font));
        $add('_AnalogAM', self::word('AM', $px, $time, $font));
        $add('_AnalogPM', self::word('PM', $px, $time, $font));
        // Mondkalender: die Karte verlangt die Bilder, gezeigt werden sie nicht
        $add('_lunar', self::strip('12345678901234567', $px, $time, $font));
        $add('_twentyZH', self::strip('2', $px, $time, $font));
        $add('_toptext', self::word('', $px, $time, $font));
        $add('_hourhandNumber', self::strip('0123456789', $px, (string)($options['color_scale'] ?? $date), $font));

        return ['files' => $files, 'multiline' => $multiline, 'short_weekday' => $shortWeekday,
            'space' => (int)round($px / ($multiline ? 6 : 3)), 'font_px' => $px];
    }

    /**
     * Bildbausteine eines Countdowns in der passenden Grösse für eine Fläche
     *
     * @param int $width Breite der Fläche
     * @param int $height Höhe der Fläche
     * @param array $options label (Text davor), target (Unix-Zeit), colon (bool: 00:00:00 statt mit Einheiten),
     *                       days, seconds (bool), color (Beschriftung und Einheiten), color_number (Zahlen),
     *                       bold, font, units (Beschriftungen day, hour, minute, second)
     * @return array files (Schlüssel der Karte => Datei), multiline (bool), space (int)
     */
    public static function countdownFiles(int $width, int $height, array $options): array {
        $font = LedwallTextImage::fontFile((string)($options['font'] ?? ''), !empty($options['bold']));
        $label = trim((string)($options['label'] ?? ''));
        $units = (array)($options['units'] ?? []) + ['day' => 'Tage', 'hour' => 'Std.', 'minute' => 'Min.', 'second' => 'Sek.'];
        $colon = !empty($options['colon']);
        $reference = self::REFERENCE_PX;
        $space = $reference / 4;

        // Breite der Zählzeile bei Bezugsgrösse: Tage können mehr als zwei Stellen haben
        $digit = self::cell('0123456789', $reference, $font);
        $dayDigits = max(2, strlen((string)intdiv(abs((int)($options['target'] ?? time()) - time()), 86400)));
        $shown = array_merge(!empty($options['days']) ? ['day'] : [], ['hour', 'minute'], !empty($options['seconds']) ? ['second'] : []);
        $counter = 0;
        foreach ($shown as $unit) {
            $counter += ($unit === 'day' ? $dayDigits : 2) * $digit
                + ($colon ? self::cell(':', $reference, $font) : self::textWidth($units[$unit], $reference, $font) + $space + 0.32 * $reference);
        }
        $labelWidth = $label !== '' ? self::textWidth($label, $reference, $font) + $space : 0;

        $single = min($height * 0.9, $width * 0.94 * $reference / ($labelWidth + $counter));
        $stacked = $label !== '' ? min($height * 0.94 / 2.2, $width * 0.94 * $reference / max($labelWidth, $counter)) : 0;
        $multiline = $stacked > $single;
        $px = max(8, (int)floor(max($single, $stacked)));

        $text = (string)($options['color'] ?? '#ffff00');
        $number = (string)($options['color_number'] ?? '#ff0000');
        $files = [];
        $add = function (string $key, GdImage $image) use (&$files): void {
            $files[$key] = HuiduLedCard::file(LedwallTextImage::png($image), 'png');
        };
        // Die Karte setzt Zahlen und Einheiten ohne Abstand aneinander: die Luft steckt im Bild der Einheit
        $gap = max(2, (int)round($px * 0.16));
        $add('toptext', self::word($label, $px, $text, $font));
        $add('zhyear', self::word('J', $px, $text, $font));
        $add('zhday', self::word($units['day'], $px, $text, $font, $gap));
        $add('zhhour', self::word($units['hour'], $px, $text, $font, $gap));
        $add('zhmin', self::word($units['minute'], $px, $text, $font, $gap));
        $add('zhsec', self::word($units['second'], $px, $text, $font, $gap));
        $add('point', self::strip(':', $px, $colon ? $number : $text, $font));
        $add('number', self::strip('0123456789', $px, $number, $font));
        return ['files' => $files, 'multiline' => $multiline, 'space' => (int)round($px / 4)];
    }

    /**
     * Wochentage (Montag zuerst) und Monate in einer Sprache
     *
     * @return array weekdays, weekdays_short, months (je Liste von Zeichenketten)
     */
    private static function calendarNames(string $locale): array {
        $locale = preg_match('/^[a-z]{2}([_-][A-Za-z]{2})?$/', $locale) ? $locale : 'de';
        $names = ['weekdays' => [], 'weekdays_short' => [], 'months' => []];
        $format = function (string $pattern, int $timestamp) use ($locale): string {
            if (!class_exists('IntlDateFormatter')) {
                return gmdate(['EEEE' => 'l', 'EEE' => 'D', 'MMM' => 'M'][$pattern], $timestamp);
            }
            return (string)(new IntlDateFormatter($locale, IntlDateFormatter::NONE, IntlDateFormatter::NONE, 'UTC', null, $pattern))->format($timestamp);
        };
        // Der 5. Januar 2026 ist ein Montag
        for ($day = 0; $day < 7; $day++) {
            $timestamp = gmmktime(12, 0, 0, 1, 5 + $day, 2026);
            $names['weekdays'][] = $format('EEEE', $timestamp);
            $names['weekdays_short'][] = $format('EEE', $timestamp);
        }
        for ($month = 1; $month <= 12; $month++) {
            $names['months'][] = $format('MMM', gmmktime(12, 0, 0, $month, 1, 2026));
        }
        return $names;
    }

    /** Punktgrösse der Schrift für eine Bildhöhe in Pixeln (gd rechnet in Punkt bei 96 dpi) */
    private static function points(int $px): float {
        return $px * 0.75;
    }

    private static function textWidth(string $text, int $px, string $font): int {
        if ($text === '') {
            return 1;
        }
        $box = imagettfbbox(self::points($px), 0, $font, $text);
        return $box[2] - $box[0] + 2;
    }

    /** Feldbreite eines Zeichenstreifens: das breiteste Zeichen plus ein Pixel Luft je Seite */
    private static function cell(string $characters, int $px, string $font): int {
        $cell = 1;
        foreach (preg_split('//u', $characters, -1, PREG_SPLIT_NO_EMPTY) as $character) {
            $cell = max($cell, self::textWidth($character, $px, $font));
        }
        return $cell;
    }

    /**
     * Zeichenstreifen: jedes Zeichen mittig in einem gleich breiten Feld
     *
     * Die Karte schneidet das gesuchte Zeichen nach seiner Stelle im Streifen
     * aus; die Bildhöhe ist die Schriftgrösse, die Grundlinie liegt so, dass
     * Ziffern und Versalien senkrecht mittig sitzen.
     */
    private static function strip(string $characters, int $px, string $color, string $font): GdImage {
        $list = preg_split('//u', $characters, -1, PREG_SPLIT_NO_EMPTY);
        $cell = self::cell($characters, $px, $font);
        $image = LedwallTextImage::canvas(count($list) * $cell, $px);
        $ink = imagecolorallocate($image, ...LedwallTextImage::rgb($color));
        foreach ($list as $index => $character) {
            $box = imagettfbbox(self::points($px), 0, $font, $character);
            $x = (int)round($index * $cell + ($cell - ($box[2] - $box[0])) / 2 - $box[0]);
            imagettftext($image, self::points($px), 0, $x, (int)round($px * 0.845), $ink, $font, $character);
        }
        return $image;
    }

    /**
     * Ganzes Wort als ein Bild in Schrifthöhe; leerer Text ergibt ein Bild von einem Pixel
     *
     * @param int $padding freie Fläche links und rechts des Wortes in Pixeln
     */
    private static function word(string $text, int $px, string $color, string $font, int $padding = 1): GdImage {
        if ($text === '') {
            return LedwallTextImage::canvas(1, 1);
        }
        $box = imagettfbbox(self::points($px), 0, $font, $text);
        $image = LedwallTextImage::canvas($box[2] - $box[0] + 2 * $padding, $px);
        imagettftext($image, self::points($px), 0, $padding - $box[0], (int)round($px * 0.845),
            imagecolorallocate($image, ...LedwallTextImage::rgb($color)), $font, $text);
        return $image;
    }
}
