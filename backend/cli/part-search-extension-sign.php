#!/usr/bin/env php
<?php
/**
 * Online-Teilesuche: Firefox-Erweiterung bei Mozilla signieren lassen.
 *
 * Firefox lädt die Erweiterung sonst nur als temporäres Add-on und verliert sie beim
 * Schließen. Dauerhaft geht es nur mit einer Signatur von Mozilla (addons.mozilla.org,
 * „AMO“, Kanal „nicht gelistet“ = Selbstverteilung). Dieser Befehl packt die Erweiterung
 * für die Adresse dieser Installation, lässt sie signieren und legt die signierte Datei
 * ab. Ausgeliefert wird sie von backend/webhook/part-search-extension.php; Firefox holt
 * Aktualisierungen von dort selbst.
 *
 * Aufruf:
 *   php backend/cli/part-search-extension-sign.php https://erp.example.de [--force] [--wait=<Sekunden>] [--status]
 *
 * Zugangsdaten (https://addons.mozilla.org/developers/addon/api/key/) nur aus den
 * Umgebungsvariablen AMO_JWT_ISSUER und AMO_JWT_SECRET oder, wenn sie fehlen und ein Terminal
 * da ist, per Eingabe. Sie werden nie als Argument angenommen, gespeichert oder ausgegeben.
 *
 * Optionen:
 *   --force        auch signieren, wenn sich seit der letzten Signatur nichts geändert hat
 *   --wait=<s>     so lange auf die Freigabe warten (Vorgabe 900); Mozilla nennt bis zu 24 Stunden
 *   --status       nur den Stand zeigen
 *
 * Rückgabewert: 0 fertig oder nichts zu tun, 1 Fehler, 2 Freigabe steht noch aus (erneut
 * aufrufen, es geht dort weiter, ohne neu hochzuladen).
 *
 * Nur für Tests: OSERP_AMO_URL (Basisadresse der Schnittstelle), OSERP_PART_SEARCH_EXTENSION_DIR
 * (Ablage), OSERP_AMO_PAUSE (Pause zwischen Abfragen in Sekunden).
 */

if (php_sapi_name() !== 'cli') {
    die("Nur über die Kommandozeile ausführbar.\n");
}

// Ohne Datenbank und ohne Einstellungsdatei: nur die Packfunktionen und der Mozilla-Client
if (!class_exists('ApiError')) {
    class ApiError extends Exception {
        public function __construct(public string $id = '', string $message = '') { parent::__construct($message); }
    }
}
$libDir = dirname(__DIR__).'/api/part_search/lib';
require_once $libDir.'/extension.php';
require_once $libDir.'/amo.php';

const EXIT_OK = 0, EXIT_ERROR = 1, EXIT_WAITING = 2;

function out(string $text = ''): void { fwrite(STDOUT, $text."\n"); }
function fail(string $text, int $code = EXIT_ERROR): never { fwrite(STDERR, $text."\n"); exit($code); }

// ── Argumente ──
$origin = null;
$force = false;
$statusOnly = false;
$wait = 900;
foreach (array_slice($argv, 1) as $arg) {
    if ($arg === '--force') $force = true;
    elseif ($arg === '--status') $statusOnly = true;
    elseif (preg_match('/^--wait=(\d{1,6})$/', $arg, $m)) $wait = (int)$m[1];
    // Nur den Namen zurückgeben: wer ein Geheimnis als „--secret=…“ tippt, soll es nicht im Terminalmitschnitt wiederfinden
    elseif (str_starts_with($arg, '--')) fail('Unbekannte Option: '.explode('=', $arg, 2)[0]);
    elseif ($origin === null) $origin = $arg;
    else fail('Nur eine Adresse angeben.');
}
if ($origin === null) {
    fail("Aufruf: php backend/cli/part-search-extension-sign.php https://erp.example.de [--force] [--wait=<Sekunden>] [--status]\n"
        ."Zugangsdaten über die Umgebungsvariablen AMO_JWT_ISSUER und AMO_JWT_SECRET.");
}
try {
    [$scheme, $host] = partSearchExtensionOrigin($origin);
} catch (Throwable) {
    fail('Die Adresse muss mit http:// oder https:// beginnen, z. B. https://erp.example.de');
}
if (!partSearchExtensionValidHost($host)) fail('Der Host der Adresse ist ungültig (erlaubt: Kleinbuchstaben, Ziffern, Punkt und Bindestrich, nicht am Rand).');
$port = parse_url($origin, PHP_URL_PORT);
$origin = $scheme.'://'.$host.($port ? ':'.$port : '');
$id = partSearchExtensionId($host);

// ── Ablage ──
$dir = partSearchExtensionDir().'/'.$host;

/**
 * Verzeichnis anlegen: 0750, der Webserver (Gruppe) muss lesen können
 *
 * backend/data ist setgid www-data; chmod mit nackter Zahl würde dieses Bit löschen und die
 * Dateien darin der Gruppe des Aufrufers geben. Es wird deshalb vom übergeordneten Verzeichnis übernommen.
 */
function ensureDir(string $dir): void {
    $parent = dirname($dir);
    if (!is_dir($parent) && !mkdir($parent, 0750, true) && !is_dir($parent)) fail("Das Verzeichnis $parent lässt sich nicht anlegen.");
    foreach ([$parent, $dir] as $d) {
        if (!is_dir($d) && !mkdir($d, 0750) && !is_dir($d)) fail("Das Verzeichnis $d lässt sich nicht anlegen.");
        chmod($d, 0750 | (fileperms(dirname($d)) & 02000));
    }
}

/** Datei atomar schreiben: temporäre Datei im selben Verzeichnis, dann umbenennen */
function writeAtomic(string $path, string $content): void {
    $tmp = $path.'.'.bin2hex(random_bytes(4)).'.tmp';
    if (file_put_contents($tmp, $content) === false) fail("Schreiben von $path nicht möglich.");
    chmod($tmp, 0640);
    if (!rename($tmp, $path)) { @unlink($tmp); fail("Umbenennen von $path nicht möglich."); }
}

function readState(string $dir): array {
    $raw = is_file($dir.'/state.json') ? file_get_contents($dir.'/state.json') : false;
    $state = $raw !== false ? json_decode($raw, true) : null;
    return is_array($state) ? $state : [];
}

function saveState(string $dir, array $state): void {
    writeAtomic($dir.'/state.json', json_encode($state, JSON_PRETTY_PRINT | JSON_UNESCAPED_SLASHES | JSON_UNESCAPED_UNICODE)."\n");
}

/**
 * Sperre für diesen Host: zwei gleichzeitige Läufe (Cron und Hand, Doppelstart) würden dieselbe
 * Build-Nummer vergeben, state.json gegenseitig überschreiben und sich die Datei wegräumen
 *
 * @return resource Handle; die Sperre hält, bis der Befehl endet
 */
function lockDir(string $dir) {
    $handle = fopen($dir.'/.lock', 'c');
    if ($handle === false) fail("Die Sperrdatei $dir/.lock lässt sich nicht anlegen.");
    @chmod($dir.'/.lock', 0640);
    if (!flock($handle, LOCK_EX | LOCK_NB)) fail('Für diese Adresse läuft bereits ein Signier-Befehl. Erst abwarten, dann erneut aufrufen.');
    return $handle;
}

// ── Stand zeigen ──
// Nur lesen darf jeder; wer signiert, legt die Ablage an und sperrt sie, bevor er den Stand liest
if (!$statusOnly) {
    ensureDir($dir);
    $lock = lockDir($dir);
}
$state = readState($dir);
$fingerprint = partSearchExtensionFingerprint($origin);
$showState = function () use ($state, $fingerprint, $origin, $id, $dir): void {
    out("Adresse:      $origin");
    out("Kennung:      $id");
    if (empty($state['version'])) {
        out('Signiert:     noch nicht');
    } else {
        $file = $dir.'/'.($state['file'] ?? '');
        out('Signiert:     Version '.$state['version'].' am '.($state['signed_at'] ?? '?').(is_file($file) ? '' : ' (Datei fehlt!)'));
        out('Aktuell:      '.(($state['fingerprint'] ?? '') === $fingerprint ? 'ja, seit der Signatur hat sich nichts geändert' : 'nein, die Erweiterung hat sich geändert; erneut signieren'));
    }
    if (!empty($state['pending'])) {
        $p = $state['pending'];
        out('Wartet:       Version '.$p['version'].' bei Mozilla, seit '.($p['started_at'] ?? '?').' (erneut aufrufen setzt dort fort)');
        if (!empty($p['edit_url'])) out('               '.$p['edit_url']);
    }
};
if ($statusOnly) {
    $showState();
    exit(EXIT_OK);
}

$pending = is_array($state['pending'] ?? null) ? $state['pending'] : null;
if (!$pending && !$force && !empty($state['file']) && ($state['fingerprint'] ?? '') === $fingerprint && is_file($dir.'/'.$state['file'])) {
    out("Seit der letzten Signatur (Version {$state['version']}) hat sich nichts geändert; es wird nichts hochgeladen.");
    out('Mit --force trotzdem neu signieren.');
    exit(EXIT_OK);
}

// ── Zugangsdaten ──
/** Zeile vom Terminal lesen, auf Wunsch ohne Anzeige */
function ask(string $prompt, bool $hidden): string {
    fwrite(STDERR, $prompt);
    if ($hidden) shell_exec('stty -echo 2>/dev/null');
    try {
        $line = fgets(STDIN);
    } finally {
        if ($hidden) { shell_exec('stty echo 2>/dev/null'); fwrite(STDERR, "\n"); }
    }
    return trim((string)$line);
}
$issuer = (string)getenv('AMO_JWT_ISSUER');
$secret = (string)getenv('AMO_JWT_SECRET');
if (($issuer === '' || $secret === '') && function_exists('posix_isatty') && posix_isatty(STDIN)) {
    if ($issuer === '') $issuer = ask('JWT issuer (user:…): ', false);
    if ($secret === '') $secret = ask('JWT secret (Eingabe bleibt unsichtbar): ', true);
}
if ($issuer === '' || $secret === '') {
    fail("Zugangsdaten fehlen. JWT issuer und JWT secret erzeugt man auf\n  https://addons.mozilla.org/developers/addon/api/key/\n"
        ."und übergibt sie so (nicht als Argument):\n  AMO_JWT_ISSUER=… AMO_JWT_SECRET=… php backend/cli/part-search-extension-sign.php $origin");
}
try {
    $amo = new PartSearchAmo($issuer, $secret);
} catch (PartSearchAmoError $e) {
    fail('Fehler: '.$e->getMessage());
}
unset($issuer, $secret);

// ── Hilfen ──
/** Prüft die von Mozilla gelieferte Datei, bevor sie übernommen wird */
function verifySigned(string $bytes, string $id, string $version): string {
    $files = partSearchZipRead($bytes);
    if ($files === null) return 'Die Datei ist kein lesbares ZIP.';
    if (!isset($files['META-INF/mozilla.rsa']) && !isset($files['META-INF/cose.sig'])) return 'Die Datei enthält keine Signatur (META-INF/mozilla.rsa oder cose.sig).';
    $manifest = json_decode($files['manifest.json'] ?? '', true);
    if (!is_array($manifest)) return 'Die Datei enthält kein lesbares manifest.json.';
    $gotId = $manifest['browser_specific_settings']['gecko']['id'] ?? $manifest['applications']['gecko']['id'] ?? null;
    if ($gotId !== $id) return 'Die Kennung im Manifest ist nicht die erwartete.';
    if (($manifest['version'] ?? null) !== $version) return 'Die Version im Manifest ist nicht die erwartete.';
    return '';
}

/** Höchste bisher vergebene Build-Nummer zu einer Quellversion: aus Zustand (signiert und wartend) und Versionsliste von Mozilla */
function highestBuild(string $sourceVersion, array $state, array $versions): int {
    $candidates = array_merge($versions, array_filter([(string)($state['version'] ?? ''), (string)($state['pending']['version'] ?? '')]));
    $high = 0;
    foreach ($candidates as $v) {
        if (preg_match('/^'.preg_quote($sourceVersion, '/').'\.(\d{1,9})$/', $v, $m)) $high = max($high, (int)$m[1]);
    }
    return max($high, (int)($state['build'] ?? 0) * (str_starts_with((string)($state['version'] ?? ''), $sourceVersion.'.') ? 1 : 0));
}

// ── Ablauf ──
try {
    if (!empty($state['origin']) && $state['origin'] !== $origin && !$pending) {
        out("Hinweis: Für diesen Host ist bisher {$state['origin']} signiert. Kennung und Ablage hängen nur am Host, nicht am Port:");
        out("  Die neue Signatur für $origin ersetzt sie.");
    }
    if ($scheme !== 'https') {
        out("Hinweis: Die Adresse $origin hat kein https. Signieren geht, aber ohne Adresse für Aktualisierungen:");
        out('  Installation nur über about:addons -> Zahnrad -> „Add-on aus Datei installieren“, und Firefox aktualisiert nicht von selbst.');
        out('  Mit https (Zertifikat) gibt es den Installationsknopf in OSERP und tägliche Aktualisierungen.');
    }

    if ($pending) {
        out("Setze fort: Version {$pending['version']} wartet bei Mozilla auf die Freigabe (kein neuer Upload).");
        $version = (string)$pending['version'];
        $versionId = (string)$pending['version_id'];
        $build = (int)$pending['build'];
        $packFingerprint = (string)($pending['fingerprint'] ?? $fingerprint);
    } else {
        $versions = $amo->versions($id);
        $sourceVersion = partSearchExtensionSourceVersion();
        $build = highestBuild($sourceVersion, $state, $versions) + 1;
        out("Signiere $id für $origin");
        for ($attempt = 1;; $attempt++) {
            $version = $sourceVersion.'.'.$build;
            try {
                $zip = partSearchExtensionZip($origin, 'firefox', $build);
                out("Lade Version $version hoch …");
                $uuid = $amo->upload($zip, 'oserp-teilesuche-'.$version.'.zip', 'unlisted');
                out('Mozilla prüft die Datei …');
                $upload = $amo->waitUpload($uuid, 300);
                $warnings = array_filter($upload['validation']['messages'] ?? [], fn($m) => is_array($m) && ($m['type'] ?? '') === 'warning');
                if ($warnings) out('Prüfung bestanden, Warnungen von Mozilla:'."\n".$amo->describeValidation(['messages' => array_values($warnings)]));
                $created = $amo->putVersion($id, $uuid, $version);
                break;
            } catch (PartSearchAmoError $e) {
                if ($e->kind !== 'version_exists' || $attempt >= 5) throw $e;
                out("Version $version gibt es bei Mozilla schon; nehme die nächste Build-Nummer.");
                $build++;
            }
        }
        $versionId = $created['id'];
        $packFingerprint = $fingerprint;
        // Gleich merken: bricht jetzt etwas ab, geht der nächste Aufruf hier weiter und lädt nicht neu hoch
        $state['pending'] = ['version' => $version, 'build' => $build, 'version_id' => $versionId, 'edit_url' => $created['edit_url'],
                             'fingerprint' => $packFingerprint, 'started_at' => date('c')];
        saveState($dir, $state);
    }

    out('Warte auf die Freigabe durch Mozilla (bis zu '.$wait.' Sekunden) …');
    try {
        $published = $amo->waitPublic($id, $versionId, $wait);
    } catch (PartSearchAmoError $e) {
        // Wartende Version bei Mozilla gelöscht oder abgelehnt: Eintrag verwerfen, damit der nächste Aufruf neu beginnt
        if ($pending && in_array($e->kind, ['validation', 'other'], true) && ($e->status === 404 || $e->kind === 'validation')) {
            unset($state['pending']);
            saveState($dir, $state);
            fail('Fehler: '.$e->getMessage()."\nDer wartende Eintrag wurde verworfen; der nächste Aufruf beginnt neu.");
        }
        throw $e;
    }
    if ($published === null) {
        out('');
        out("Mozilla hat Version $version noch nicht freigegeben. Das kann bis zu 24 Stunden dauern, bei Handprüfung länger.");
        if (!empty($state['pending']['edit_url'])) out('Stand bei Mozilla: '.$state['pending']['edit_url']);
        out('Später denselben Befehl noch einmal aufrufen: er fragt nur nach und lädt die Datei, ohne neu hochzuladen.');
        exit(EXIT_WAITING);
    }

    out('Freigegeben. Lade die signierte Datei …');
    $bytes = $amo->download((string)$published['file']['url']);
    $problem = verifySigned($bytes, $id, $version);
    if ($problem !== '') fail("Die geladene Datei wird nicht übernommen: $problem");
    $sha = hash('sha256', $bytes);
    if (!empty($published['file']['hash']) && preg_match('/^sha256:([0-9a-f]{64})$/i', (string)$published['file']['hash'], $m) && strtolower($m[1]) !== $sha) {
        fail('Die geladene Datei wird nicht übernommen: Prüfsumme stimmt nicht mit der Angabe von Mozilla überein.');
    }

    $file = 'oserp-teilesuche-'.$version.'.xpi';
    writeAtomic($dir.'/'.$file, $bytes);
    $new = ['id' => $id, 'origin' => $origin, 'version' => $version, 'build' => $build, 'file' => $file, 'sha256' => $sha,
            'fingerprint' => $packFingerprint, 'signed_at' => date('c')];
    saveState($dir, $new);
    foreach (glob($dir.'/oserp-teilesuche-*.xpi') ?: [] as $old) {
        if (basename($old) !== $file) @unlink($old);
    }

    out('');
    out("Fertig: Version $version ist signiert ($dir/$file).");
    if ($packFingerprint !== $fingerprint) out('Hinweis: Die Erweiterung hat sich während der Wartezeit geändert; für die neue Fassung noch einmal aufrufen (--force).');
    if ($scheme === 'https') {
        out("Benutzer öffnen OSERP in Firefox und klicken in der Teilesuche auf „Erweiterung installieren“.");
        out('Firefox holt Aktualisierungen künftig selbst von '.$origin.'/webhook/part-search-extension.php?f=updates (etwa einmal am Tag).');
    } else {
        out('Ohne https: die Datei von Hand in Firefox installieren (about:addons -> Zahnrad -> „Add-on aus Datei installieren“).');
    }
    exit(EXIT_OK);
} catch (PartSearchAmoError $e) {
    fail('Fehler: '.$e->getMessage());
} catch (ApiError $e) {
    fail('Fehler: '.$e->getMessage());
}
