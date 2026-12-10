<?php
// backend/tests/immo/devstack/router.php
//
// Router des Entwicklungs-Servers (php -S ... router.php): nur /api/ und /webhook/ werden ausgeliefert.
// Der eingebaute PHP-Server liefert sonst alles unter backend/ statisch aus (config/settings.ini, data/<DB>/..., upstall/...);
// die Apache-Konfiguration des Produktivbetriebs gibt nur api und webhook frei, dies bildet die Umgebung nach.
$path = rawurldecode((string)parse_url((string)($_SERVER['REQUEST_URI'] ?? '/'), PHP_URL_PATH));
if (strpos($path, "\0") !== false || strpos($path, '..') !== false || !preg_match('~^/(api|webhook)(/|$)~', $path)) {
    http_response_code(404);
    header('Content-Type: text/plain; charset=utf-8');
    echo "Nicht gefunden\n";
    return true;
}
return false;
