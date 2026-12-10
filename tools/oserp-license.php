#!/usr/bin/env php
<?php
// tools/oserp-license.php

/**
 * Lizenzschlüssel für den Servicevertrag ausstellen und prüfen
 *
 * Der Schlüssel schaltet beim Kunden den Hinweis „Servicevertrag nötig" für
 * die enthaltenen Funktionen ab (backend/api/lib/license.php). Er ist mit dem
 * privaten Schlüssel des Herstellers signiert. Der liegt NICHT im Repository,
 * sondern in einer Datei außerhalb — ohne ihn lässt sich kein Schlüssel
 * ausstellen, und wer ihn hat, kann beliebig viele ausstellen. Also sichern
 * und nicht weitergeben.
 *
 * Befehle:
 *   php tools/oserp-license.php keygen
 *       Erzeugt einmalig das Schlüsselpaar. Der private Schlüssel kommt in die
 *       Schlüsseldatei, der öffentliche wird ausgegeben und gehört als
 *       SERVICE_LICENSE_PUBLIC_KEY in backend/api/lib/license.php.
 *
 *   php tools/oserp-license.php issue --holder "Autohaus Muster GmbH" \
 *           --features werkstattplaner,portal --until 2027-12-31
 *       Stellt einen Schlüssel aus und gibt ihn aus. --features all = alle
 *       Funktionen des Servicevertrags, auch künftige.
 *
 *   php tools/oserp-license.php show <Schlüssel>
 *       Prüft einen Schlüssel und zeigt Inhaber, Funktionen und Laufzeit.
 *
 * Optionen:
 *   --key-file <Datei>   Schlüsseldatei, sonst Umgebungsvariable
 *                        OSERP_LICENSE_KEY_FILE, sonst
 *                        ~/.config/oserp/license-signing.key
 */

if (PHP_SAPI !== 'cli') {
    exit(1);
}
if (!function_exists('sodium_crypto_sign_keypair')) {
    fwrite(STDERR, "PHP-Erweiterung sodium fehlt.\n");
    exit(1);
}
require_once __DIR__.'/../backend/api/lib/license.php';

/**
 * Beendet mit einer Fehlermeldung
 *
 * @param string $message
 */
function licenseFail(string $message): void {
    fwrite(STDERR, $message . "\n");
    exit(1);
}

$args = array_slice($argv, 1);
$command = array_shift($args);
$options = [];
$rest = [];
while ($args) {
    $arg = array_shift($args);
    if (strpos($arg, '--') === 0) {
        $options[substr($arg, 2)] = $args ? array_shift($args) : '';
    } else {
        $rest[] = $arg;
    }
}
$home = getenv('HOME') ?: (function_exists('posix_getpwuid') ? posix_getpwuid(posix_geteuid())['dir'] : '.');
$keyFile = $options['key-file'] ?? (getenv('OSERP_LICENSE_KEY_FILE') ?: $home . '/.config/oserp/license-signing.key');

switch ($command) {
    case 'keygen':
        if (file_exists($keyFile)) {
            licenseFail("Die Schlüsseldatei gibt es schon: {$keyFile}\nEin neues Paar macht alle ausgestellten Schlüssel ungültig — die Datei wird nicht überschrieben.");
        }
        $pair = sodium_crypto_sign_keypair();
        if (!is_dir(dirname($keyFile)) && !mkdir(dirname($keyFile), 0700, true)) {
            licenseFail('Ordner lässt sich nicht anlegen: ' . dirname($keyFile));
        }
        $old = umask(0177);
        $ok = file_put_contents($keyFile, base64_encode(sodium_crypto_sign_secretkey($pair)) . "\n");
        umask($old);
        if ($ok === false) {
            licenseFail("Schlüsseldatei lässt sich nicht schreiben: {$keyFile}");
        }
        echo "Privater Schlüssel: {$keyFile} (sichern, nicht weitergeben)\n";
        echo 'Öffentlicher Schlüssel: ' . base64_encode(sodium_crypto_sign_publickey($pair)) . "\n";
        break;

    case 'issue':
        $holder = trim((string)($options['holder'] ?? ''));
        $features = array_values(array_filter(array_map('trim', explode(',', (string)($options['features'] ?? '')))));
        $features = array_map(fn($f) => $f === 'all' ? '*' : $f, $features);
        $payload = ['holder' => $holder, 'features' => $features, 'valid_until' => (string)($options['until'] ?? ''), 'issued' => date('Y-m-d')];
        if (!serviceLicensePayloadOk($payload)) {
            licenseFail('Aufruf: issue --holder "Firmenname" --features werkstattplaner,portal --until JJJJ-MM-TT');
        }
        $unknown = array_diff($features, SERVICE_LICENSE_FEATURES, ['*']);
        if ($unknown) {
            licenseFail('Unbekannte Funktion: ' . implode(', ', $unknown) . "\nMöglich: " . implode(', ', SERVICE_LICENSE_FEATURES) . ', all');
        }
        $secret = is_readable($keyFile) ? base64_decode(trim((string)file_get_contents($keyFile)), true) : false;
        if ($secret === false || strlen($secret) !== SODIUM_CRYPTO_SIGN_SECRETKEYBYTES) {
            licenseFail("Privater Schlüssel fehlt oder ist unlesbar: {$keyFile}\nEinmalig anlegen mit: php tools/oserp-license.php keygen");
        }
        $token = serviceLicenseSign($payload, $secret);
        // Passt der private Schlüssel nicht zum öffentlichen im Code, wäre der Schlüssel beim Kunden ungültig
        if (serviceLicenseDecode($token)['state'] !== 'valid') {
            licenseFail('Der private Schlüssel passt nicht zu SERVICE_LICENSE_PUBLIC_KEY in backend/api/lib/license.php.');
        }
        echo $token . "\n";
        break;

    case 'show':
        $result = serviceLicenseDecode((string)($rest[0] ?? ''));
        if ($result['state'] !== 'valid') {
            licenseFail('Schlüssel ungültig (' . $result['state'] . ')');
        }
        $p = $result['payload'];
        echo 'Inhaber:    ' . $p['holder'] . "\n";
        echo 'Funktionen: ' . implode(', ', array_map(fn($f) => $f === '*' ? 'alle' : $f, $p['features'])) . "\n";
        echo 'Gültig bis: ' . $p['valid_until'] . ($p['valid_until'] < date('Y-m-d') ? ' (abgelaufen)' : '') . "\n";
        break;

    default:
        licenseFail("Befehle: keygen | issue --holder … --features … --until JJJJ-MM-TT | show <Schlüssel>\nSiehe Kopf dieser Datei.");
}
