<?php
// backend/api/update/index.php

/**
 * Update-Endpunkt für OpensourceERP
 *
 * Behandelt Update-Anfragen im einheitlichen Backend-Pattern
 */

// Update-Funktionen laden
require_once __DIR__.'/update.php';
require_once __DIR__.'/software.php';

require_once __DIR__.'/../inc.php'; // muss mímmer unten stehen
