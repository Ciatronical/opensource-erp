<?php
// backend/api/part_search/index.php
//
// Online-Teilesuche (LxCars): Teilenummer bei allen Lieferanten, eBay und
// weiteren Shops suchen. Eigener Einstiegspunkt, getrennt von /api/lxcars/.

require_once __DIR__.'/../lib/secrets.php';
require_once __DIR__.'/../lib/mitarbeiter.php';
require_once __DIR__.'/lib/engine.php';
require_once __DIR__.'/lib/extract.php';
require_once __DIR__.'/lib/source.php';
require_once __DIR__.'/lib/learn.php';
require_once __DIR__.'/lib/ai.php';
require_once __DIR__.'/lib/extension.php';
require_once __DIR__.'/part_search.php';
require_once __DIR__.'/basket.php';

require_once __DIR__.'/../inc.php'; // muss immer unten stehen
