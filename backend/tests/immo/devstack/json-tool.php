<?php
// backend/tests/immo/devstack/json-tool.php
// JSON-Hilfe für devstack.sh (kein jq nötig). Aufrufe:
//   php json-tool.php call <fn> <payloadjson>       -> Request-Körper für immoCall
//   php json-tool.php batch <callsjson>             -> Request-Körper für immoBatch
//   php json-tool.php login <benutzer> <passwort> <mandant-id> -> Request-Körper für login
//   php json-tool.php pretty                        -> liest JSON von stdin, gibt es eingerückt aus; Exit 1, wenn success=false
//   php json-tool.php field <name>                  -> liest JSON von stdin, gibt success/Feld aus

$cmd = $argv[1] ?? '';
$pj = function (string $s) {
    $v = json_decode($s);
    if ($v === null && trim($s) !== 'null') { fwrite(STDERR, "Ungültiges JSON: $s\n"); exit(2); }
    return $v;
};
switch ($cmd) {
    case 'call':
        $p = $pj($argv[3] ?? '{}');
        echo json_encode(['action' => 'immoCall', 'fn' => $argv[2] ?? '', 'payload' => $p ?? new stdClass()], JSON_UNESCAPED_UNICODE);
        break;
    case 'batch':
        echo json_encode(['action' => 'immoBatch', 'calls' => $pj($argv[2] ?? '[]')], JSON_UNESCAPED_UNICODE);
        break;
    case 'login':
        echo json_encode(['action' => 'login', 'username' => $argv[2], 'password' => $argv[3], 'client' => (int)$argv[4]]);
        break;
    case 'pretty':
        $in = stream_get_contents(STDIN);
        $v = json_decode($in);
        if ($v === null) { echo $in, "\n"; exit(1); }
        echo json_encode($v, JSON_PRETTY_PRINT | JSON_UNESCAPED_UNICODE | JSON_UNESCAPED_SLASHES), "\n";
        exit(($v->success ?? false) ? 0 : 1);
    case 'field':
        $v = json_decode(stream_get_contents(STDIN), true);
        $x = $v;
        foreach (explode('.', $argv[2] ?? '') as $k) { $x = is_array($x) ? ($x[$k] ?? null) : null; }
        echo is_bool($x) ? ($x ? 'true' : 'false') : (is_scalar($x) ? $x : json_encode($x)), "\n";
        break;
    default:
        fwrite(STDERR, "json-tool: unbekannter Befehl\n"); exit(2);
}
