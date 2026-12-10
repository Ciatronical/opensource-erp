<?php
// Rendert Druckdaten (JSON-Datei oder Beispielname) zu einem PDF, ohne Datenbank und ohne Sitzung (für die Vorlagenentwicklung).
// Aufruf: php print_render.php <beispiel-name|pfad.json> <ausgabe.pdf> [vorlage.tex]
// Beispiel: php print_render.php brief /tmp/brief.pdf
if (php_sapi_name() !== 'cli') die("nur Kommandozeile\n");
$root = realpath(__DIR__.'/../../../../..');
ob_start();
require_once $root.'/backend/api/inc.php';
ob_end_clean();
require_once $root.'/backend/api/immo/immo.php';
require_once $root.'/backend/api/immo/lib/latex.php';
require_once $root.'/backend/api/immo/print.php';
$src = $argv[1] ?? 'brief';
$out = $argv[2] ?? 'out.pdf';
$pd = is_file($src) ? json_decode(file_get_contents($src), true) : ImmoPrint::sample($src);
if (!is_array($pd)) { fwrite(STDERR, "Beispiel nicht gefunden: $src\n"); exit(2); }
if (!empty($argv[3])) $pd['template_file'] = $argv[3];
try {
    $r = ImmoPrint::render($pd);
    file_put_contents($out, $r['pdf']);
    echo "OK {$r['template_file']} {$r['pages']} Seite(n) -> $out\n";
} catch (ImmoApiFailure $e) {
    fwrite(STDERR, "FEHLER {$e->code}: {$e->getMessage()} ".json_encode($e->params, JSON_UNESCAPED_UNICODE)."\n");
    exit(1);
}
