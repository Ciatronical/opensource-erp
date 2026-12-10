<?php
// backend/tests/immo/devstack/services/ai_mock_server.php
//
// Schein-Anbieter für die Prüfung des KI-Workers (Router für `php -S`): bildet die Anthropic Messages API nach.
// Gesteuert über die Datei $AI_MOCK_DIR/control.json: {"mode": "ok|fence|badjson|timeout|429|500|401|404|refusal|truncated|wrongtype|text",
//   "values": {"<feldschlüssel>": "<wert>"}, "meters": [...], "classify_to": "<code>", "sleep": 8}
// Schreibt je Anfrage $AI_MOCK_DIR/last_request.json (ohne Dateiinhalte: nur Längen) und zählt in $AI_MOCK_DIR/count.txt.
// Der Schlüssel wird nie gespeichert (nur, ob ein Kopf x-api-key vorhanden war).

$dir = getenv('AI_MOCK_DIR') ?: sys_get_temp_dir();
$ctl = is_file($dir.'/control.json') ? (json_decode((string)file_get_contents($dir.'/control.json'), true) ?: []) : [];
$mode = $ctl['mode'] ?? 'ok';
$raw  = file_get_contents('php://input');
$req  = json_decode($raw, true) ?: [];

// Aufzeichnung ohne base64-Daten
$rec = $req;
foreach ($rec['messages'] ?? [] as $mi => $m) {
    foreach ($m['content'] ?? [] as $ci => $c) {
        if (isset($c['source']['data'])) {
            $rec['messages'][$mi]['content'][$ci]['source']['data'] = 'LEN:'.strlen($c['source']['data']);
        }
    }
}
$hdr = function_exists('getallheaders') ? array_change_key_case(getallheaders(), CASE_LOWER) : [];
$rec['_has_api_key']  = isset($hdr['x-api-key']) && $hdr['x-api-key'] !== '';
$rec['_version']      = $hdr['anthropic-version'] ?? null;
file_put_contents($dir.'/last_request.json', json_encode($rec, JSON_UNESCAPED_UNICODE | JSON_PRETTY_PRINT));
file_put_contents($dir.'/count.txt', (int)@file_get_contents($dir.'/count.txt') + 1);

header('Content-Type: application/json');
header('request-id: req_mock_'.bin2hex(random_bytes(4)));
$err = function (int $code, string $type, string $msg) { http_response_code($code); echo json_encode(['type' => 'error', 'error' => ['type' => $type, 'message' => $msg]]); exit; };
if ($mode === 'timeout') { sleep((int)($ctl['sleep'] ?? 8)); }
if ($mode === '429') { header('retry-after: 30'); $err(429, 'rate_limit_error', 'Rate limit'); }
if ($mode === '500') { $err(500, 'api_error', 'Internal'); }
if ($mode === '529') { $err(529, 'overloaded_error', 'Overloaded'); }
if ($mode === '401') { $err(401, 'authentication_error', 'invalid x-api-key'); }
if ($mode === '404') { $err(404, 'not_found_error', 'model: unknown'); }

$system = '';
foreach ($req['system'] ?? [] as $s) { $system .= ($s['text'] ?? '')."\n"; }

if (strpos($system, '"meters"') !== false) {
    $payload = ['meters' => $ctl['meters'] ?? [[
        'meter_number' => '12345678', 'meter_kind' => 'Strom', 'manufacturer_model' => 'Muster ZR1', 'calibration_year' => 2021, 'captured_at' => null,
        'confidence' => 0.95, 'page' => 1, 'quote' => '12345678',
        'registers' => [['code' => 'Bezug 1.8.0', 'value' => '04711.5', 'unit' => 'kWh', 'snapshot_date' => null, 'decimals' => 1, 'confidence' => 0.93, 'quote' => '04711.5']],
    ]]];
} elseif (strpos($system, '"document_type"') !== false) {
    $payload = ['document_type' => $ctl['classify_to'] ?? 'other', 'confidence' => 0.9];
} elseif (preg_match('/FELDLISTE[^\n]*?: (\[.*\])\n/s', $system, $m)) {
    $fields = json_decode($m[1], true) ?: [];
    $out = [];
    foreach ($fields as $f) {
        $k = $f['key'];
        if (isset($ctl['values']) && array_key_exists($k, $ctl['values'])) {
            $out[] = ['key' => $k, 'row' => 1, 'value' => $ctl['values'][$k], 'unit' => null, 'confidence' => 0.9, 'page' => 1, 'quote' => (string)$ctl['values'][$k]];
        }
    }
    $payload = ['fields' => $out];
} else {
    $payload = ['text' => 'Entwurf: Sehr geehrte Damen und Herren, ...'];
}
$text = json_encode($payload, JSON_UNESCAPED_UNICODE);
if ($mode === 'fence') $text = "Hier das Ergebnis:\n```json\n".$text."\n```";
if ($mode === 'badjson') $text = '{"fields": [ {"key": ';
if ($mode === 'wrongtype') $text = json_encode(['fields' => 'kein array']);
if ($mode === 'text') $text = 'Das ist kein JSON, sondern Prosa.';
$stop = 'end_turn';
if ($mode === 'refusal') { $stop = 'refusal'; $text = ''; }
if ($mode === 'truncated') { $stop = 'max_tokens'; $text = substr($text, 0, 20); }
echo json_encode([
    'id' => 'msg_mock', 'type' => 'message', 'role' => 'assistant', 'model' => $req['model'] ?? 'unknown',
    'content' => [['type' => 'thinking', 'thinking' => '...'], ['type' => 'text', 'text' => $text]],
    'stop_reason' => $stop, 'usage' => ['input_tokens' => 1234, 'output_tokens' => 56, 'cache_read_input_tokens' => 0, 'cache_creation_input_tokens' => 0],
]);
