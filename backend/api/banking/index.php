<?php
// backend/api/banking/index.php

require_once __DIR__.'/../lib/kontenrahmen.php';
require_once __DIR__.'/../lib/mitarbeiter.php';
require_once __DIR__.'/../lib/belegablage.php';
require_once __DIR__.'/banking.php';
require_once __DIR__.'/transactions.php';
require_once __DIR__.'/matching.php';
require_once __DIR__.'/transfers.php';
require_once __DIR__.'/standing_orders.php';
require_once __DIR__.'/transfer_templates.php';
require_once __DIR__.'/banking_utils.php';
require_once __DIR__.'/banking_ai.php';
require_once __DIR__.'/direct_debit.php';
require_once __DIR__.'/fints.php';
require_once __DIR__.'/ebics.php';
require_once __DIR__.'/kasse.php';
require_once __DIR__.'/kasse_export.php';
require_once __DIR__.'/tse.php';
require_once __DIR__.'/settlements.php';
require_once __DIR__.'/bank_documents.php';
require_once __DIR__.'/chart_booking.php';
require_once __DIR__.'/booking_detail.php';
require_once __DIR__.'/split_booking.php';
// SumUp-Auszahlungen per API (nutzt _sumupConfig/_sumupRequest aus dem Zahlungsmodul)
require_once __DIR__.'/../payment/sumup.php';
require_once __DIR__.'/sumup_payouts.php';

// fmDataDir() (Mandanten-Datenverzeichnis) wird von kasse.php und settlements.php
// fuer die Dateiablage gebraucht, ist aber im customer_vendor-Modul definiert.
require_once __DIR__.'/../customer_vendor/filemanager.php';

require_once __DIR__.'/../inc.php'; // muss immer unten stehen
