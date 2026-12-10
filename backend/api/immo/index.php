<?php
// backend/api/immo/index.php
//
// Einstieg der Erweiterung "immo" (Immoabrechnung). Erreichbar unter /api/immo/.
// Aktionen: immoCall, immoBatch (generische Weiche auf immo_api), immoDocumentUpload, immoDocumentDownload,
// immoAiRun (KI-Auftrag im Hintergrund anstossen, ai.php), immoEinvoiceRead (E-Rechnung lesen, einvoice.php).
// worker.php ist der Worker für tools/oserp-immo-worker.php (keine Aktionen).
// Weitere PHP-Aufgaben (KI-Aufruf, E-Mail, Briefdienst, Druck) folgen als ai.php, print.php.

require_once __DIR__.'/immo.php';
require_once __DIR__.'/documents.php';
require_once __DIR__.'/ai.php';
require_once __DIR__.'/einvoice.php';
require_once __DIR__.'/worker.php';
require_once __DIR__.'/lib/latex.php';   // Druck/Versand (k2): LaTeX-Aufruf, print.php (immoPrint*), dispatch.php (immoDispatchRun)
require_once __DIR__.'/print.php';
require_once __DIR__.'/dispatch.php';

require_once __DIR__.'/../inc.php';
