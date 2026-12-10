#!/usr/bin/env php
<?php
// tools/oserp-immo-einvoice-read.php

/**
 * Liest eine E-Rechnung in einem eigenen, begrenzten Prozess (Hilfsprozess von backend/api/immo/einvoice.php)
 *
 * Warum ein eigener Prozess: Eine bösartige Datei (PDF mit Inflate-Bombe, XML mit Millionen Attributen) darf weder den
 * Arbeitsprozess der Weboberfläche mit einem Speicherfehler beenden noch ihn minutenlang beschäftigen. Der Aufrufer setzt
 * Speichergrenze (-d memory_limit) und Zeitgrenze (Abbruch von aussen). Ein Absturz hier ergibt nur "nicht lesbar".
 *
 * Aufruf (nur vom Aufrufer, Daten über die Standardeingabe):
 *   php -d memory_limit=192M -d display_errors=0 tools/oserp-immo-einvoice-read.php <mime>  < datei
 * Ausgabe: ein JSON-Objekt {"ok": true, "data": {...}|null} oder {"ok": false, "code": "..."}.
 * Es werden weder Dateien gelesen noch Netzverbindungen aufgebaut; keine Datenbank.
 */

if (PHP_SAPI !== 'cli') {
    exit(1);
}
$mime = strtolower((string)($argv[1] ?? ''));
if (!preg_match('~^[a-z0-9.+/-]{3,60}$~', $mime)) {
    echo json_encode(['ok' => false, 'code' => 'BAD_MIME']);
    exit(2);
}
$content = (string)stream_get_contents(STDIN, 27 * 1048576);
ob_start();
require_once dirname(__DIR__).'/backend/api/immo/einvoice_guard.php';
$why = ImmoEinvoiceGuard::unsafeXml($content, $mime);
if ($why !== null) {
    ob_end_clean();
    echo json_encode(['ok' => false, 'code' => $why]);
    exit(0);
}
require_once dirname(__DIR__).'/backend/api/faktura/einvoice_reader.php';
try {
    $data = extractEInvoiceData($content, $mime);
} catch (\Throwable $e) {
    ob_end_clean();
    echo json_encode(['ok' => false, 'code' => 'UNREADABLE']);
    exit(0);
}
ob_end_clean();
echo json_encode(['ok' => true, 'data' => $data], JSON_UNESCAPED_UNICODE | JSON_INVALID_UTF8_SUBSTITUTE | JSON_PARTIAL_OUTPUT_ON_ERROR);
