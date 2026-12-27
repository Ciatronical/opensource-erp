<?php
// opensource-erp/backend/api/oserp_config/index.php

require_once __DIR__.'/../lib/kontenrahmen.php';  // kassenkontoBedingung()
require_once __DIR__.'/defaults.php';
require_once __DIR__.'/extensions.php';
//require_once __DIR__.'/crm_defaults.php';
require_once __DIR__.'/buchungsgruppen.php';
require_once __DIR__.'/taxzones.php';
require_once __DIR__.'/taxes.php';
require_once __DIR__.'/bank_accounts.php';
require_once __DIR__.'/printers.php';
require_once __DIR__.'/holidays.php';
require_once __DIR__.'/phone_setup.php';
require_once __DIR__.'/phone_forwarding.php';
require_once __DIR__.'/phone_sip.php';
require_once __DIR__.'/employees.php';
require_once __DIR__.'/master_lists.php';
require_once __DIR__.'/signature.php';
require_once __DIR__.'/license.php';

require_once __DIR__.'/../inc.php'; //Achtung: muss immer ganz unten stehen!