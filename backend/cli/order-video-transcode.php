#!/usr/bin/env php
<?php
// backend/cli/order-video-transcode.php
//
// Verkleinert ein Video am Auftrag im Hintergrund (docs/features/lxcars.md →
// Bilder und Videos am Auftrag). Gestartet von uploadOrderVideoChunk, sobald
// das Video vollständig auf dem Server liegt – nicht per Cron.
//
// Aufruf:
//   php backend/cli/order-video-transcode.php <dbname> <id>
//
// Das Video wird als H.264/AAC-MP4 mit höchstens 1280 Pixeln Kante neu
// geschrieben (lib/order_video.php) und ersetzt das Original; danach stehen
// neuer Dateiname und neue Größe in der Zeile. Das UPDATE löst den Trigger
// oe_images_faktura_notify aus – die offene Auftragsmaske lädt die Karte neu.
// Scheitert ffmpeg, bleibt das Original unverändert liegen.

if (PHP_SAPI !== 'cli') {
    die("Dieses Script darf nur ueber die Kommandozeile ausgefuehrt werden.\n");
}

require_once dirname(__DIR__).'/api/config.php';
require_once dirname(__DIR__).'/api/lxcars/lib/order_video.php';

$dbname = (string)($argv[1] ?? '');
$id = (int)($argv[2] ?? 0);
if (!preg_match('/^[a-zA-Z0-9_-]+$/', $dbname) || $id <= 0) {
    fwrite(STDERR, "Aufruf: php backend/cli/order-video-transcode.php <dbname> <id>\n");
    exit(1);
}
if (OSERP_SETUP_MODE) {
    fwrite(STDERR, "Nicht eingerichtet\n");
    exit(1);
}
OserpConfig::init();

$auth = new PDO(sprintf('pgsql:host=%s;port=%s;dbname=%s', DB_HOST, DB_PORT, DB_AUTH_NAME), DB_AUTH_USER, DB_AUTH_PASS);
$auth->setAttribute(PDO::ATTR_ERRMODE, PDO::ERRMODE_EXCEPTION);
$st = $auth->prepare("SELECT dbhost, dbport, dbname, dbuser, dbpasswd FROM auth.clients WHERE dbname = :db");
$st->execute([':db' => $dbname]);
$client = $st->fetch(PDO::FETCH_ASSOC);
if (!$client) {
    fwrite(STDERR, "Mandant '$dbname' nicht gefunden\n");
    exit(1);
}
$pdo = new PDO(sprintf('pgsql:host=%s;port=%s;dbname=%s', $client['dbhost'], $client['dbport'], $client['dbname']),
               $client['dbuser'], $client['dbpasswd']);
$pdo->setAttribute(PDO::ATTR_ERRMODE, PDO::ERRMODE_EXCEPTION);

/** Zeile als fertig markieren, mit neuem Dateinamen und neuer Größe, wenn sich etwas geändert hat */
$fertig = function (?string $filename = null, ?int $filesize = null) use ($pdo, $id): void {
    $st = $pdo->prepare(
        "UPDATE oe_images_lxcars
            SET processing = false,
                filename = COALESCE(CAST(:filename AS text), filename),
                filesize = COALESCE(CAST(:filesize AS bigint), filesize)
          WHERE id = :id"
    );
    $st->execute([':filename' => $filename, ':filesize' => $filesize, ':id' => $id]);
};

$st = $pdo->prepare("SELECT filename, rel_dir FROM oe_images_lxcars WHERE id = :id AND media_type = 'video'");
$st->execute([':id' => $id]);
$row = $st->fetch(PDO::FETCH_ASSOC);
if (!$row || (string)$row['rel_dir'] === '') {
    fwrite(STDERR, "Video $id nicht gefunden\n");
    exit(1);
}

$base = realpath(dirname(__DIR__).'/data/'.$dbname);
$dir = $base ? realpath($base.'/'.$row['rel_dir']) : false;
$in = $dir ? $dir.'/'.basename($row['filename']) : '';
if ($dir === false || strncmp($dir, $base.'/', strlen($base) + 1) !== 0 || !is_file($in)) {
    $fertig();
    fwrite(STDERR, "Datei zu Video $id nicht gefunden\n");
    exit(1);
}

if (!ovNeedsTranscode($in)) {
    if (!is_file(ovPosterPath($in))) ovMakePoster($in);
    $fertig();
    exit(0);
}

$name = pathinfo($in, PATHINFO_FILENAME).'.mp4';
$tmp = $dir.'/.transcode-'.$id.'.mp4';
if (!ovTranscode($in, $tmp, $fehler)) {
    $fertig();
    fwrite(STDERR, "Video $id: $fehler\n");
    error_log('[ORDER VIDEO] '.$dbname.' #'.$id.': '.$fehler);
    exit(1);
}

// Das Original erst entfernen, wenn die neue Datei an ihrem Platz liegt
$out = $dir.'/'.$name;
$altesPoster = ovPosterPath($in);
if ($out !== $in && file_exists($out)) {
    // Gleicher Zeitstempel als Bild und als Video hochgeladen: Name freihalten
    $name = pathinfo($in, PATHINFO_FILENAME).'_v.mp4';
    $out = $dir.'/'.$name;
}
if (!@rename($tmp, $out)) {
    @unlink($tmp);
    $fertig();
    fwrite(STDERR, "Video $id: neue Datei konnte nicht abgelegt werden\n");
    exit(1);
}
@chgrp($out, filegroup($dir));
@chmod($out, 0664);
if ($out !== $in) {
    @unlink($in);
    if (is_file($altesPoster)) @rename($altesPoster, ovPosterPath($out));
}
if (!is_file(ovPosterPath($out))) ovMakePoster($out);

clearstatcache();
$fertig($name, (int)filesize($out));
exit(0);
