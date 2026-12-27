<?php
// backend/api/accounting/index.php

require_once __DIR__.'/../customer_vendor/filemanager.php';
require_once __DIR__.'/../lib/kontenrahmen.php';
require_once __DIR__.'/../lib/mitarbeiter.php';
require_once __DIR__.'/../lib/belegablage.php';
require_once __DIR__.'/../lib/tse/tse.php';   // TSE sichert Buchungen auf Kassenkonten ab (tseAutoSync)
require_once __DIR__.'/bookings.php';
require_once __DIR__.'/invoice_upload.php';
require_once __DIR__.'/incoming_invoice_posting.php';
require_once __DIR__.'/ar_transaction_posting.php';
require_once __DIR__.'/vendor_matching.php';
require_once __DIR__.'/customer_matching.php';
require_once __DIR__.'/datev_export.php';
require_once __DIR__.'/outgoing_matching.php';
require_once __DIR__.'/chart_accounts.php';
require_once __DIR__.'/cockpit.php';
require_once __DIR__.'/ustva.php';
require_once __DIR__.'/reports.php';
require_once __DIR__.'/document_check.php';
require_once __DIR__.'/dunning.php';
require_once __DIR__.'/beleg_quellen.php';
require_once __DIR__.'/../faktura/recurring_sql.php';
require_once __DIR__.'/../inc.php';
