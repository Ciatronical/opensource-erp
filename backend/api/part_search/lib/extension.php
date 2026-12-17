<?php
// backend/api/part_search/lib/extension.php
//
// Online-Teilesuche: packt die Browser-Erweiterung (backend/browser-extension)
// für die Adresse, unter der OSERP gerade läuft. Nur dort meldet sie sich.

/**
 * Erweiterung als ZIP
 *
 * Eigener Packer ohne Komprimierung: die PHP-Erweiterung zip ist nicht überall
 * installiert, und die Dateien sind zusammen wenige Kilobyte gross.
 *
 * @param string $origin Adresse von OSERP, z. B. https://erp.example.de
 * @return string ZIP-Inhalt
 */
function partSearchExtensionZip(string $origin): string {
    $p = parse_url($origin);
    if (!in_array($p['scheme'] ?? '', ['http', 'https'], true) || !preg_match('/^[a-z0-9.-]+$/i', $p['host'] ?? '')) {
        throw new ApiError('PART_SEARCH_INVALID_URL', 'Die Adresse von OSERP fehlt.');
    }
    $dir = dirname(__DIR__, 3).'/browser-extension';
    $central = $body = '';
    $count = 0;
    foreach (['manifest.json', 'background.js', 'content.js', 'icon128.png'] as $name) {
        $content = (string)file_get_contents($dir.'/'.$name);
        if ($name === 'manifest.json') {
            $manifest = json_decode($content, true);
            // Muster für Adressen kennen keinen Port
            $manifest['content_scripts'][0]['matches'] = [$p['scheme'].'://'.$p['host'].'/*'];
            $content = json_encode($manifest, JSON_PRETTY_PRINT | JSON_UNESCAPED_SLASHES | JSON_UNESCAPED_UNICODE);
        }
        $path = 'oserp-teilesuche/'.$name;
        $time = getdate();
        $dos  = (($time['year'] - 1980) << 25) | ($time['mon'] << 21) | ($time['mday'] << 16) | ($time['hours'] << 11) | ($time['minutes'] << 5) | ($time['seconds'] >> 1);
        $meta = pack('vvvVVVVvv', 20, 0, 0, $dos, crc32($content), strlen($content), strlen($content), strlen($path), 0);
        $central .= "PK\x01\x02".pack('v', 20).$meta.pack('vvvVV', 0, 0, 0, 0, strlen($body)).$path;
        $body    .= "PK\x03\x04".$meta.$path.$content;
        $count++;
    }
    return $body.$central."PK\x05\x06".pack('vvvvVVv', 0, 0, $count, $count, strlen($central), strlen($body), 0);
}
