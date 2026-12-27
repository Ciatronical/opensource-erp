<?php
// backend/api/part_search/lib/extension.php
//
// Online-Teilesuche: packt die Browser-Erweiterung (backend/browser-extension)
// für die Adresse, unter der OSERP gerade läuft. Nur dort meldet sie sich.

/** Ab dieser Firefox-Version zeigt Firefox die Datenangaben der Erweiterung selbst an (data_collection_permissions) */
const PART_SEARCH_EXTENSION_MIN_FIREFOX = '140.0';

/**
 * Schema und Host einer Adresse von OSERP, streng geprüft
 *
 * @return array{0: string, 1: string} [Schema, Host in Kleinbuchstaben]
 */
function partSearchExtensionOrigin(string $origin): array {
    $p = parse_url($origin);
    // Dieselbe Host-Regel wie bei der Auslieferung: ohne „..“, ohne Punkt oder Bindestrich am Rand (der Host wird zum Verzeichnisnamen)
    if (!in_array($p['scheme'] ?? '', ['http', 'https'], true) || !partSearchExtensionValidHost(strtolower($p['host'] ?? ''))) {
        throw new ApiError('PART_SEARCH_INVALID_URL', 'Die Adresse von OSERP fehlt.');
    }
    return [$p['scheme'], strtolower($p['host'])];
}

/**
 * Kennung der Erweiterung in Firefox, je Installation eine eigene
 *
 * Kennungen sind bei Mozilla (AMO) weltweit eindeutig und jedes Paket ist auf die eigene
 * Adresse zugeschnitten, deshalb gibt es je Adresse ein eigenes Add-on. Firefox erlaubt höchstens
 * 80 Zeichen; ist der Host länger, steht ein kurzer Hash an seiner Stelle.
 */
function partSearchExtensionId(string $host): string {
    $host = strtolower($host);
    $id = 'oserp-teilesuche@'.$host;
    return strlen($id) > 80 ? 'oserp-teilesuche@h'.substr(hash('sha256', $host), 0, 24) : $id;
}

/** Version der Erweiterung im Quellcode (ohne Build-Nummer) */
function partSearchExtensionSourceVersion(): string {
    $manifest = json_decode((string)file_get_contents(dirname(__DIR__, 3).'/browser-extension/firefox/manifest.json'), true);
    return (string)($manifest['version'] ?? '');
}

/**
 * Dateien der Erweiterung: Pfad im Paket => Inhalt
 *
 * Mit $build (nur beim Signieren) bekommt die Firefox-Fassung die Version "<Quellversion>.<build>"
 * und, bei https, die Adresse für Aktualisierungen. $signing erzeugt dieselbe Fassung ohne
 * Build-Nummer: daraus bildet sich der Fingerabdruck, an dem man erkennt, ob sich seit der
 * letzten Signatur etwas geändert hat.
 *
 * @param string $origin  Adresse von OSERP, z. B. https://erp.example.de
 * @param string $browser firefox oder chrome (auch Edge)
 * @return array<string, string>
 */
function partSearchExtensionFiles(string $origin, string $browser = 'chrome', ?int $build = null, bool $signing = false): array {
    [$scheme, $host] = partSearchExtensionOrigin($origin);
    $dir = dirname(__DIR__, 3).'/browser-extension';
    // Name im Paket => Quelldatei
    $files = $browser === 'firefox'
        ? ['manifest.json' => 'firefox/manifest.json', 'background.js' => 'firefox/background.js', 'bar-start.js' => 'firefox/bar-start.js',
           'bar.js' => 'bar.js', 'content.js' => 'content.js', 'pilot.js' => 'pilot.js', 'search.js' => 'search.js', 'cart.js' => 'cart.js',
           'icon128.png' => 'icon128.png']
        : ['oserp-teilesuche/manifest.json' => 'manifest.json', 'oserp-teilesuche/background.js' => 'background.js', 'oserp-teilesuche/bar.js' => 'bar.js',
           'oserp-teilesuche/content.js' => 'content.js', 'oserp-teilesuche/pilot.js' => 'pilot.js', 'oserp-teilesuche/search.js' => 'search.js',
           'oserp-teilesuche/cart.js' => 'cart.js', 'oserp-teilesuche/icon128.png' => 'icon128.png'];
    $out = [];
    foreach ($files as $path => $file) {
        $content = (string)file_get_contents($dir.'/'.$file);
        if (str_ends_with($path, 'manifest.json')) {
            $manifest = json_decode($content, true);
            // Muster für Adressen kennen keinen Port
            $manifest['content_scripts'][0]['matches'] = [$scheme.'://'.$host.'/*'];
            if ($browser === 'firefox') {
                $manifest['browser_specific_settings']['gecko']['id'] = partSearchExtensionId($host);
                if ($build !== null || $signing) {
                    if ($build !== null) {
                        // Firefox nimmt 1 bis 4 Zahlen; die Build-Nummer ist die letzte
                        if ($build < 1 || $build > 999999999 || !preg_match('/^\d{1,9}(\.\d{1,9}){0,2}$/', (string)$manifest['version'])) {
                            throw new ApiError('PART_SEARCH_INVALID_VERSION', 'Version oder Build-Nummer der Erweiterung passen nicht zusammen.');
                        }
                        $manifest['version'] .= '.'.$build;
                    }
                    // Firefox fragt nur über https nach Aktualisierungen
                    if ($scheme === 'https') {
                        $port = parse_url($origin, PHP_URL_PORT);
                        $manifest['browser_specific_settings']['gecko']['update_url'] = 'https://'.$host.($port ? ':'.$port : '').'/webhook/part-search-extension.php?f=updates';
                    }
                }
            }
            $content = json_encode($manifest, JSON_PRETTY_PRINT | JSON_UNESCAPED_SLASHES | JSON_UNESCAPED_UNICODE);
        }
        $out[$path] = $content;
    }
    return $out;
}

/**
 * Erweiterung als ZIP
 *
 * Chrome und Edge laden einen entpackten Ordner, Firefox die Datei selbst —
 * dort muss manifest.json ganz oben liegen. Beide Fassungen teilen sich
 * content.js, bar.js, pilot.js, search.js, cart.js und das Symbol; nur das
 * Mitschneiden ist je Browser eigens gebaut (background.js).
 *
 * Eigener Packer ohne Komprimierung: die PHP-Erweiterung zip ist nicht überall
 * installiert, und die Dateien sind zusammen wenige Kilobyte gross.
 *
 * @param string   $origin  Adresse von OSERP, z. B. https://erp.example.de
 * @param string   $browser firefox oder chrome (auch Edge)
 * @param int|null $build   nur beim Signieren: Build-Nummer, siehe partSearchExtensionFiles()
 * @return string ZIP-Inhalt
 */
function partSearchExtensionZip(string $origin, string $browser = 'chrome', ?int $build = null): string {
    $files = partSearchExtensionFiles($origin, $browser, $build);
    $central = $body = '';
    $time = getdate();
    $dos  = (($time['year'] - 1980) << 25) | ($time['mon'] << 21) | ($time['mday'] << 16) | ($time['hours'] << 11) | ($time['minutes'] << 5) | ($time['seconds'] >> 1);
    foreach ($files as $path => $content) {
        $meta = pack('vvvVVVVvv', 20, 0, 0, $dos, crc32($content), strlen($content), strlen($content), strlen($path), 0);
        $central .= "PK\x01\x02".pack('v', 20).$meta.pack('vvvVV', 0, 0, 0, 0, strlen($body)).$path;
        $body    .= "PK\x03\x04".$meta.$path.$content;
    }
    return $body.$central."PK\x05\x06".pack('vvvvVVv', 0, 0, count($files), count($files), strlen($central), strlen($body), 0);
}

/**
 * Fingerabdruck der Firefox-Fassung für diese Adresse (ohne Build-Nummer)
 *
 * sha256 über Pfade und Inhalte. Ändert sich nichts an Quellcode, Adresse oder Kennung, gilt
 * die letzte Signatur weiter.
 */
function partSearchExtensionFingerprint(string $origin): string {
    $files = partSearchExtensionFiles($origin, 'firefox', null, true);
    ksort($files);
    $ctx = hash_init('sha256');
    foreach ($files as $path => $content) {
        hash_update($ctx, strlen($path).':'.$path."\0".strlen($content).':'.$content."\0");
    }
    return hash_final($ctx);
}

/** Ablageverzeichnis der signierten Dateien; für Tests über OSERP_PART_SEARCH_EXTENSION_DIR umstellbar */
function partSearchExtensionDir(): string {
    $dir = getenv('OSERP_PART_SEARCH_EXTENSION_DIR');
    return rtrim($dir !== false && $dir !== '' ? $dir : dirname(__DIR__, 3).'/data/part-search-extension', '/');
}

/** Ist das ein zulässiger Host (Kleinbuchstaben, Ziffern, Punkt, Bindestrich; nie „..“)? Schützt vor Pfaden in Verzeichnisnamen. */
function partSearchExtensionValidHost(string $host): bool {
    return strlen($host) <= 253 && preg_match('/^[a-z0-9]([a-z0-9.-]*[a-z0-9])?$/', $host) === 1 && !str_contains($host, '..');
}

/**
 * Stand der Signatur für einen Host aus state.json; null, wenn nichts signiert ist
 *
 * Gibt nur zurück, was zusammenpasst: Dateiname nach dem festen Muster und direkt im
 * Verzeichnis des Hosts (realpath). 'path' ist der volle Pfad der signierten Datei.
 *
 * @return array<string, mixed>|null
 */
function partSearchExtensionState(string $host): ?array {
    if (!partSearchExtensionValidHost($host)) return null;
    $base = realpath(partSearchExtensionDir().'/'.$host);
    $raw = $base !== false && is_file($base.'/state.json') ? file_get_contents($base.'/state.json') : false;
    $state = $raw !== false ? json_decode($raw, true) : null;
    if (!is_array($state)) return null;
    $state['pending'] = !empty($state['pending']) ? $state['pending'] : null;
    $file = (string)($state['file'] ?? '');
    $path = preg_match('/^oserp-teilesuche-\d{1,9}(\.\d{1,9}){0,3}\.xpi$/', $file) ? realpath($base.'/'.$file) : false;
    $signed = $path !== false && dirname($path) === $base && is_file($path)
        && preg_match('/^\d{1,9}(\.\d{1,9}){0,3}$/', (string)($state['version'] ?? '')) === 1
        && preg_match('/^[0-9a-f]{64}$/', (string)($state['sha256'] ?? '')) === 1;
    $state['path'] = $signed ? $path : null;
    return $state;
}

/**
 * Welche Installation gemeint ist: Host der Anfrage, sonst die einzige vorhandene
 *
 * Hinter einem Proxy sieht der Server oft einen anderen Host als der Browser; gibt es nur eine
 * signierte Installation, ist sie gemeint.
 *
 * @return string|null Verzeichnisname (Host) oder null
 */
function partSearchExtensionHostDir(string $host): ?string {
    $base = partSearchExtensionDir();
    if (partSearchExtensionValidHost($host) && is_dir($base.'/'.$host)) return $host;
    $all = [];
    foreach (is_dir($base) ? (scandir($base) ?: []) : [] as $name) {
        if (partSearchExtensionValidHost($name) && is_file($base.'/'.$name.'/state.json')) $all[] = $name;
    }
    return count($all) === 1 ? $all[0] : null;
}
