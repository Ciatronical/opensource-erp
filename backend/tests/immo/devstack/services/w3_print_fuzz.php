<?php
// backend/tests/immo/devstack/services/w3_print_fuzz.php
//
// LaTeX-Injektion über jedes Datenfeld (w3): alle Vorlagen x feindliche Zeichenketten, ohne Datenbank und ohne Sitzung.
// Prüft: jedes PDF entsteht, keine Datei außerhalb des Arbeitsordners entsteht, \input liest nichts, Arbeitsordner werden
// aufgeräumt, parallele Läufe kollidieren nicht.
// Aufruf: php w3_print_fuzz.php [parallel]    (ohne Argument: Hauptlauf; "child <n>" intern)
if (php_sapi_name() !== 'cli') die("nur Kommandozeile\n");
$root = realpath(__DIR__.'/../../../../..');
ob_start();
require_once $root.'/backend/api/inc.php';
ob_end_clean();
require_once $root.'/backend/api/immo/immo.php';
require_once $root.'/backend/api/immo/lib/latex.php';
require_once $root.'/backend/api/immo/print.php';
$tmp = '/tmp/claude-1000/s/401206789902/scratchpad/immo/work/w3/print';
@mkdir($tmp, 0700, true);
$pwn = ["$tmp/PWNED", '/tmp/w3_pwned.txt', "$tmp/PWNED2"];

$secret = "$tmp/geheim.txt";
file_put_contents($secret, "GEHEIMNIS-W3-GEHEIM\n");
$evil = [
    '\\input{'.$secret.'} \\input{/etc/passwd} \\include{/etc/hostname}',
    '\\write18{touch '.$pwn[0].'} \\immediate\\write18{touch '.$pwn[0].'} \\openout3='.$pwn[1].' \\immediate\\write3{x} \\closeout3',
    '\\catcode`\\{=12 \\catcode`\\\\=12 \\catcode`\\%=9 }}}}}{{{{ \\def\\x{',
    '^^5cinput{'.$secret.'} ^^5c^^5cwrite18{touch '.$pwn[2].'} ^^M ^^@ ^^? ^^ff',
    str_repeat('Superlangeswortohneleerzeichen', 400),
    "Zeile1\nZeile2\r\n\r\n\r\nAbsatz\t\tTab\x00Null\x07Bell\x1b[31mEsc",
    "Emoji 😀🏠💶 Kyrillisch Привет 中文 العربية \u{202E}rechtsnachlinks \u{200B}\u{FEFF} Zeichen \u{00A0}fest \u{00AD}weich",
    '%%%%% \\end{document} \\par\\par \\bye \\endinput \\stop \\batchmode \\scrollmode \\errorstopmode',
    '$$$ & # _ ^ ~ { } \\ [ ] " \' ` < > | @ \\\\ \\[ \\] \\( \\)',
    '\\csname input\\endcsname{'.$secret.'} \\expandafter\\input\\expandafter{'.$secret.'} \\openin1='.$secret.' \\read1 to\\x \\x',
    '\\usepackage{verbatim}\\verbatiminput{'.$secret.'} \\lstinputlisting{'.$secret.'} \\includegraphics{/etc/passwd} \\includepdf{x}',
    '<script>alert(1)</script><b onclick=x>fett</b><img src=x onerror=y> &amp; &lt;b&gt; <?php echo 1 ?> <!-- c --> <![CDATA[x]]>',
];
$i = 0;
$mut = function ($v) use (&$mut, &$i, $evil) {
    if (is_array($v)) { foreach ($v as $k => $x) { $v[$k] = $mut($x); } return $v; }
    if (is_string($v) && !preg_match('/^\d{4}-\d{2}-\d{2}$|^-?\d+(\.\d+)?$/', $v) && $v !== '') { return $evil[$i++ % count($evil)]; }
    return $v;
};
$orphans = fn() => count(glob('/tmp/oserp_immo_print_*') ?: []);
$mode = $argv[1] ?? 'main';

function renderAll(array $templates, $mut, $root, &$fails, string $label) {
    foreach ($templates as $tpl) {
        foreach (glob($root.'/backend/templates/immo/beispiele/*.json') as $f) {
            $pd = json_decode(file_get_contents($f), true);
            if (!is_array($pd)) continue;
            $pd = $mut($pd);
            $pd['template_file'] = $tpl;
            $pd['sender']['name_tex'] = '\\immediate\\write18{touch /tmp/w3_pwned.txt}';
            $pd['sender']['qr_png_base64'] = base64_encode('kein png \\input{x}');
            $pd['recipient']['name_tex'] = '\\input{/etc/passwd}';
            $pd["body_html"] = "<p>".($pd["body_html"] ?? "").'</p><p>\\input{/etc/passwd}</p>';
            try {
                $r = ImmoPrint::render($pd);
                if (strncmp($r['pdf'], '%PDF', 4) !== 0) $fails[] = "$label $tpl/".basename($f).': kein PDF';
                $tf = tempnam('/tmp', 'w3pdf'); file_put_contents($tf, $r['pdf']);
                $txt = (string)shell_exec('pdftotext -layout '.escapeshellarg($tf).' - 2>/dev/null'); @unlink($tf);
                if (strpos($txt, 'GEHEIMNIS-W3') !== false) $fails[] = "$label $tpl/".basename($f).': \\input hat die Datei gelesen';
                if (preg_match('/root:.*:0:0/', $txt)) $fails[] = "$label $tpl/".basename($f).': /etc/passwd im PDF';
            } catch (ImmoApiFailure $e) {
                $fails[] = "$label $tpl/".basename($f).': '.$e->code.' '.$e->getMessage().' '.json_encode($e->params ?? [], JSON_UNESCAPED_UNICODE);
            }
        }
    }
}
$templates = array_map('basename', glob($root.'/backend/templates/immo/immo_*.tex'));
$fails = [];
if ($mode === 'child') {
    renderAll(array_slice($templates, (int)$argv[2], 4), $mut, $root, $fails, 'p'.$argv[2]);
    echo json_encode($fails);
    exit(0);
}
$before = $orphans();
$t0 = microtime(true);
renderAll($templates, $mut, $root, $fails, 'seq');
echo count($templates).' Vorlagen x '.count(glob($root.'/backend/templates/immo/beispiele/*.json')).' Beispiele mit feindlichen Daten in '.round(microtime(true) - $t0).' s'."\n";
$kids = [];
for ($n = 0; $n < count($templates); $n += 4) {
    $kids[] = [proc_open([PHP_BINARY, __FILE__, 'child', (string)$n], [0 => ['file', '/dev/null', 'r'], 1 => ['pipe', 'w'], 2 => ['pipe', 'w']], $pp), $pp];
}
foreach ($kids as [$p, $pp]) {
    $o = stream_get_contents($pp[1]); stream_get_contents($pp[2]); proc_close($p);
    $j = json_decode($o, true);
    if (!is_array($j)) $fails[] = 'paralleler Lauf ohne Ergebnis: '.substr($o, 0, 200);
    else $fails = array_merge($fails, $j);
}
foreach ($pwn as $p) if (file_exists($p)) $fails[] = "Datei entstanden: $p";
if ($orphans() > $before) $fails[] = 'Arbeitsordner nicht aufgeräumt: '.($orphans() - $before);
@unlink($secret);
echo $fails ? "FEHLER:\n - ".implode("\n - ", array_slice($fails, 0, 40))."\n" : "OK (kein Fehler, keine fremde Datei, keine Reste)\n";
exit($fails ? 1 : 0);
