<?php
// backend/api/lxcars/lib/order_video.php
//
// Videos am Auftrag: ffmpeg-Helfer ohne Datenbank und ohne Sitzung. Genutzt
// von der API (order_images.php: Vorschaubild, Start der Verkleinerung) und
// vom Hintergrundlauf backend/cli/order-video-transcode.php.
//
// Handyvideos sind groß (4K: rund 100 MB je halbe Minute) und oft HEVC im
// .mov-Container – das spielt weder jeder Browser im Büro ab, noch nimmt
// WhatsApp es an (H.264/AAC, höchstens 16 MB). Deshalb wird jedes Video nach
// dem Hochladen im Hintergrund auf OV_MAX_EDGE Pixel Kantenlänge als
// H.264/AAC-MP4 umgerechnet; das große Original wird danach ersetzt.

/** Längste Kante des verkleinerten Videos in Pixeln */
const OV_MAX_EDGE = 1280;
/** Qualität (x264 CRF): kleiner = besser und größer */
const OV_CRF = 26;
/** Breite des Vorschaubilds in Pixeln */
const OV_POSTER_WIDTH = 480;
/** Bis zu dieser Bitrate (Bit/s) bleibt ein passendes H.264-Video unangetastet */
const OV_KEEP_BITRATE = 2800000;

/**
 * Pfad zu einem Programm (ffmpeg, ffprobe); einmal je Aufruf gesucht
 *
 * @param string $name ffmpeg | ffprobe
 * @return string|null null, wenn es nicht installiert ist oder exec gesperrt ist
 */
function ovBinary(string $name): ?string {
    static $cache = [];
    if (array_key_exists($name, $cache)) return $cache[$name];
    $cache[$name] = null;
    if (!in_array($name, ['ffmpeg', 'ffprobe'], true) || !function_exists('exec')) return null;
    foreach (['/usr/bin/'.$name, '/usr/local/bin/'.$name, trim((string)@shell_exec('command -v '.$name.' 2>/dev/null'))] as $pfad) {
        if ($pfad !== '' && is_executable($pfad)) {
            return $cache[$name] = $pfad;
        }
    }
    return null;
}

/**
 * Pfad des Vorschaubilds zu einer Datei: .thumbs/<Dateiname>.jpg im selben Ordner
 */
function ovPosterPath(string $abs): string {
    return dirname($abs).'/.thumbs/'.basename($abs).'.jpg';
}

/**
 * Vorschaubild eines Videos erzeugen (ein Standbild kurz nach dem Anfang)
 *
 * @param string $abs Absoluter Pfad des Videos
 * @return string|null Pfad des Vorschaubilds, null ohne ffmpeg oder bei Fehler
 */
function ovMakePoster(string $abs): ?string {
    $ffmpeg = ovBinary('ffmpeg');
    if ($ffmpeg === null || !is_file($abs)) return null;
    $poster = ovPosterPath($abs);
    if (!is_dir(dirname($poster))) {
        @mkdir(dirname($poster), fileperms(dirname($abs)) & 0777, true);
        @chgrp(dirname($poster), filegroup(dirname($abs)));
    }
    // Erst eine halbe Sekunde hinein (der allererste Frame ist oft schwarz),
    // bei sehr kurzen Clips der Anfang
    foreach (['0.5', '0'] as $start) {
        @unlink($poster);
        exec(escapeshellarg($ffmpeg).' -nostdin -hide_banner -loglevel error -y -ss '.$start.' -i '.escapeshellarg($abs)
            .' -frames:v 1 -vf '.escapeshellarg('scale='.OV_POSTER_WIDTH.':-2').' -q:v 4 '.escapeshellarg($poster).' 2>/dev/null', $out, $rc);
        if (0 === $rc && is_file($poster) && filesize($poster) > 0) {
            @chgrp($poster, filegroup(dirname($abs)));
            @chmod($poster, 0664);
            return $poster;
        }
    }
    @unlink($poster);
    return null;
}

/**
 * Eckdaten eines Videos über ffprobe
 *
 * @param string $abs Absoluter Pfad
 * @return array|null codec, width, height, bitrate (Bit/s, 0 = unbekannt); null, wenn es kein lesbares Video ist
 */
function ovProbe(string $abs): ?array {
    $ffprobe = ovBinary('ffprobe');
    if ($ffprobe === null) return null;
    $json = (string)@shell_exec(escapeshellarg($ffprobe).' -v error -select_streams v:0 -show_entries '
        .'stream=codec_name,width,height,pix_fmt:format=bit_rate,format_name -of json '.escapeshellarg($abs).' 2>/dev/null');
    $info = json_decode($json, true);
    $stream = $info['streams'][0] ?? null;
    if (!$stream) return null;
    return [
        'codec'   => (string)($stream['codec_name'] ?? ''),
        'pix_fmt' => (string)($stream['pix_fmt'] ?? ''),
        'width'   => (int)($stream['width'] ?? 0),
        'height'  => (int)($stream['height'] ?? 0),
        'bitrate' => (int)($info['format']['bit_rate'] ?? 0),
        'format'  => (string)($info['format']['format_name'] ?? ''),
    ];
}

/**
 * Muss das Video umgerechnet werden? Nein, wenn es schon ein kleines
 * H.264-MP4 ist, das Browser und WhatsApp direkt annehmen.
 */
function ovNeedsTranscode(string $abs): bool {
    $p = ovProbe($abs);
    if (!$p) return true;
    return !('h264' === $p['codec'] && 'yuv420p' === $p['pix_fmt']
        && 'mp4' === strtolower(pathinfo($abs, PATHINFO_EXTENSION))
        && max($p['width'], $p['height']) <= OV_MAX_EDGE
        && $p['bitrate'] > 0 && $p['bitrate'] <= OV_KEEP_BITRATE);
}

/**
 * Video als H.264/AAC-MP4 mit höchstens OV_MAX_EDGE Pixeln Kante schreiben
 *
 * Läuft mit niedriger Priorität und zwei Threads, damit der Server daneben
 * weiterarbeitet. Die Drehung aus den Metadaten wendet ffmpeg selbst an.
 *
 * @param string $in Quelle
 * @param string $out Ziel (.mp4)
 * @param string|null $fehler Letzte Zeilen von ffmpeg bei Fehler
 * @return bool
 */
function ovTranscode(string $in, string $out, ?string &$fehler = null): bool {
    $fehler = null;
    $ffmpeg = ovBinary('ffmpeg');
    if ($ffmpeg === null) {
        $fehler = 'ffmpeg fehlt';
        return false;
    }
    $e = OV_MAX_EDGE;
    $scale = "scale='if(gt(iw,ih),trunc(min($e,iw)/2)*2,-2)':'if(gt(iw,ih),-2,trunc(min($e,ih)/2)*2)'";
    $befehl = 'nice -n 15 '.escapeshellarg($ffmpeg).' -nostdin -hide_banner -loglevel error -y -i '.escapeshellarg($in)
        .' -map 0:v:0 -map 0:a:0? -vf '.escapeshellarg($scale)
        .' -c:v libx264 -preset veryfast -crf '.OV_CRF.' -pix_fmt yuv420p -c:a aac -b:a 96k -ac 2'
        .' -movflags +faststart -threads 2 -f mp4 '.escapeshellarg($out).' 2>&1';
    exec($befehl, $ausgabe, $rc);
    if (0 !== $rc || !is_file($out) || filesize($out) === 0) {
        $fehler = trim(implode(' ', array_slice($ausgabe, -3))) ?: 'ffmpeg endete mit '.$rc;
        @unlink($out);
        return false;
    }
    return true;
}

/**
 * Hintergrundlauf starten, der das Video verkleinert und die Zeile nachzieht
 *
 * @param string $dbname Mandanten-Datenbank
 * @param int $id Zeile in oe_images_lxcars
 * @return bool false, wenn ffmpeg oder das PHP der Kommandozeile fehlt
 */
function ovStartTranscode(string $dbname, int $id): bool {
    if (ovBinary('ffmpeg') === null || !preg_match('/^[a-zA-Z0-9_-]+$/', $dbname)) return false;
    // PHP_BINARY ist unter php-fpm der FPM-Dienst, nicht das PHP der Kommandozeile
    $php = null;
    foreach ([PHP_BINDIR.'/php', '/usr/bin/php', trim((string)@shell_exec('command -v php 2>/dev/null'))] as $pfad) {
        if ($pfad !== '' && is_executable($pfad)) {
            $php = $pfad;
            break;
        }
    }
    if ($php === null) return false;
    $skript = dirname(__DIR__, 3).'/cli/order-video-transcode.php';
    exec('nohup '.escapeshellarg($php).' '.escapeshellarg($skript).' '.escapeshellarg($dbname).' '.$id.' > /dev/null 2>&1 &');
    return true;
}
