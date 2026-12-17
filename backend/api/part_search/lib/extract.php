<?php
// backend/api/part_search/lib/extract.php
//
// Online-Teilesuche: aus einer Portalantwort (JSON oder HTML) Angebote lesen.
// Die Zuordnung (welches Feld ist der Preis?) steht als Daten im Rezept,
// erkannt wird sie beim Einrichten in learn.php.

/**
 * Liest einen Wert über einen Pfad; "*" steht für alle Elemente einer Liste
 *
 * @param mixed $data dekodiertes JSON
 * @param array $path Schlüssel der Reihe nach
 * @return array gefundene Werte (leer, wenn nichts passt)
 */
function partSearchJsonPath($data, array $path): array {
    $values = [$data];
    foreach ($path as $key) {
        $next = [];
        foreach ($values as $value) {
            if (!is_array($value)) continue;
            if ($key === '*') array_push($next, ...array_values($value));
            elseif (array_key_exists($key, $value)) $next[] = $value[$key];
        }
        $values = $next;
    }
    return $values;
}

/** Öffnet HTML als XPath; Parserwarnungen fremder Seiten sind belanglos */
function partSearchDom(string $html): DOMXPath {
    $dom = new DOMDocument();
    $old = libxml_use_internal_errors(true);
    $dom->loadHTML('<?xml encoding="UTF-8">'.$html, LIBXML_NONET | LIBXML_COMPACT);
    libxml_clear_errors();
    libxml_use_internal_errors($old);
    return new DOMXPath($dom);
}

function partSearchText(string $text): string {
    return trim(preg_replace('/[\s\x{00A0}\x{202F}]+/u', ' ', $text));
}

/**
 * Liest einen Preis aus Zahl oder Text („1.234,56 €“, „45,20 zł“, „12.5“)
 *
 * @param mixed $value Zahl oder Text
 * @param bool $machine true: maschinenlesbarer Wert (JSON), Punkt ist Dezimalzeichen
 * @return float|null
 */
function partSearchPrice($value, bool $machine = false): ?float {
    if (is_int($value) || is_float($value)) return (float)$value;
    if (!is_string($value) || !preg_match('/-?\d[\d\s.,\x{00A0}\x{202F}\']*/u', $value, $m)) return null;
    $number = rtrim(preg_replace('/[\s\x{00A0}\x{202F}\']+/u', '', $m[0]), '.,');
    if ($machine && is_numeric($number)) return (float)$number;
    $dot = strrpos($number, '.');
    $comma = strrpos($number, ',');
    if ($dot !== false && $comma !== false) {
        // Das hintere Zeichen trennt die Nachkommastellen
        $number = $dot > $comma ? str_replace(',', '', $number) : str_replace(',', '.', str_replace('.', '', $number));
    } elseif ($comma !== false) {
        $number = str_replace(',', '.', $number);
    } elseif ($dot !== false && preg_match('/^\d{1,3}(\.\d{3})+$/', $number)) {
        $number = str_replace('.', '', $number);
    }
    return is_numeric($number) ? (float)$number : null;
}

/** Währung aus dem Text neben dem Preis; die Zeichen stehen in part_search_hints_lxcars */
function partSearchCurrency(string $text, array $hints): ?string {
    foreach ($hints['currency_text'] ?? [] as $hint) {
        if (preg_match('/'.$hint['pattern'].'/iu', $text)) return $hint['value'];
    }
    return null;
}

/**
 * Verfügbarkeit vereinheitlichen
 *
 * @param mixed $value Menge, Ja/Nein oder Text des Portals
 * @param array $hints Wörter aus part_search_hints_lxcars (available_no vor available_yes)
 * @return array available (bool|null = unbekannt), stock (float|null), text
 */
function partSearchAvailability($value, array $hints): array {
    if (is_bool($value)) return ['available' => $value, 'stock' => null, 'text' => ''];
    if (is_int($value) || is_float($value)) return ['available' => $value > 0, 'stock' => (float)$value, 'text' => ''];
    $text = partSearchText((string)$value);
    if ($text === '') return ['available' => null, 'stock' => null, 'text' => ''];
    if (is_numeric($text)) return ['available' => (float)$text > 0, 'stock' => (float)$text, 'text' => ''];
    foreach (['available_no' => false, 'available_yes' => true] as $field => $available) {
        foreach ($hints[$field] ?? [] as $hint) {
            if (preg_match('/'.$hint['pattern'].'/iu', $text)) {
                $stock = $available && preg_match('/\d+/', $text, $m) ? (float)$m[0] : null;
                return ['available' => $available, 'stock' => $stock, 'text' => $text];
            }
        }
    }
    // Menge mit Einheit oder Grenze: „> 10“, „12 szt.“, „4 Stück“
    if (preg_match('/^[<>≥~]?\s*(\d+)\s*\+?\s*\p{L}{0,6}\.?$/u', $text, $m)) {
        return ['available' => (int)$m[1] > 0 || str_contains($text, '>'), 'stock' => (float)$m[1], 'text' => $text];
    }
    return ['available' => null, 'stock' => null, 'text' => $text];
}

/**
 * Liest die Zeilen eines Ergebnisblocks als rohe Feldwerte
 *
 * @param array $block step, type (json|html), rows, fields, script (JSON in einem <script>)
 * @param string $body Antwort des Portals
 * @return array Liste von [feld => Rohwert]
 */
function partSearchRows(array $block, string $body): array {
    $rows = [];
    if (($block['type'] ?? 'json') === 'json') {
        if (!empty($block['script'])) {
            $node = partSearchDom($body)->query($block['script']);
            $body = $node && $node->length ? $node->item(0)->textContent : '';
        }
        $data = json_decode($body, true);
        if (!is_array($data)) return [];
        foreach (partSearchJsonPath($data, $block['rows'] ?? []) as $item) {
            $row = [];
            foreach ($block['fields'] ?? [] as $field => $path) {
                $found = array_values(array_filter(partSearchJsonPath($item, $path), fn($v) => $v !== null && $v !== ''));
                if (!$found) continue;
                // Bestand über mehrere Lager: Mengen zusammenzählen
                $row[$field] = $field === 'availability' && count($found) > 1 && !array_filter($found, fn($v) => !is_numeric($v))
                    ? array_sum($found) : (is_array($found[0]) ? null : $found[0]);
            }
            if ($row) $rows[] = $row;
        }
        return $rows;
    }

    $xpath = partSearchDom($body);
    $nodes = @$xpath->query($block['rows'] ?? '//nothing');
    foreach ($nodes ?: [] as $node) {
        $row = [];
        foreach ($block['fields'] ?? [] as $field => $expression) {
            $found = @$xpath->query($expression, $node);
            if ($found && $found->length) $row[$field] = partSearchText($found->item(0)->nodeValue);
        }
        if ($row) $rows[] = $row;
    }
    return $rows;
}

/**
 * Macht aus den Antworten der Suchschritte eine einheitliche Angebotsliste
 *
 * Der erste Block liefert die Artikel, weitere Blöcke ergänzen Preis oder
 * Bestand über das gemeinsame Feld „key“.
 *
 * @param array $recipe Rezept (result, currency, gross, vat)
 * @param array $responses Schritt-Kennung => Antwort
 * @param string $number gesuchte Nummer
 * @param array $context hints, rates (Währung => Kurs zu EUR), base (Adresse der Quelle)
 * @return array Angebote
 */
function partSearchOffers(array $recipe, array $responses, string $number, array $context): array {
    $merged = null;
    $types  = [];
    foreach ($recipe['result'] ?? [] as $block) {
        $rows = partSearchRows($block, $responses[$block['step']]['body'] ?? '');
        foreach (array_keys($block['fields'] ?? []) as $field) $types[$field] = $block['type'] ?? 'json';
        if ($merged === null) {
            $merged = $rows;
            continue;
        }
        $byKey = [];
        foreach ($rows as $row) if (isset($row['key'])) $byKey[(string)$row['key']] = $row;
        foreach ($merged as &$row) $row += $byKey[(string)($row['key'] ?? '')] ?? [];
        unset($row);
    }

    $wanted = partSearchNormalize($number);
    $offers = [];
    foreach ($merged ?? [] as $row) {
        $found = partSearchText((string)($row['number'] ?? ''));
        // „Art.-Nr. 1K0 615 301 AA“: die Beschriftung gehört nicht zur Nummer
        foreach ($context['hints']['number_label'] ?? [] as $hint) $found = preg_replace('/'.$hint['pattern'].'/iu', '', $found) ?: $found;
        $price = partSearchPrice($row['price'] ?? null, ($types['price'] ?? '') === 'json');
        // Zeilen ohne Nummer, Preis und Bezeichnung sind Beiwerk der Seite
        if ($found === '' && $price === null && empty($row['description'])) continue;

        $currency = strtoupper(partSearchText((string)($row['currency'] ?? '')));
        if (!preg_match('/^[A-Z]{3}$/', $currency)) {
            $currency = partSearchCurrency($currency.' '.(is_string($row['price'] ?? null) ? $row['price'] : ''), $context['hints'])
                ?? ($recipe['currency'] ?? 'EUR');
        }
        $rate  = $currency === 'EUR' ? 1.0 : ($context['rates'][$currency] ?? null);
        $gross = !empty($recipe['gross']);
        $net   = $price !== null && $gross ? $price / (1 + (float)($recipe['vat'] ?? 0) / 100) : $price;
        $list  = partSearchPrice($row['list_price'] ?? null, ($types['list_price'] ?? '') === 'json');
        $ship  = partSearchPrice($row['shipping'] ?? null, ($types['shipping'] ?? '') === 'json');
        $availability = partSearchAvailability($row['availability'] ?? null, $context['hints']);
        if (!array_key_exists('availability', $row) && isset($recipe['available_default'])) {
            $availability['available'] = (bool)$recipe['available_default'];
        }
        $link = fn($v) => ($v = trim((string)$v)) !== '' && preg_match('~^https?://~i', $v = partSearchAbsoluteUrl($context['base'] ?? '', $v)) ? $v : null;

        $offers[] = [
            'number'         => mb_substr($found, 0, 80),
            'brand'          => mb_substr(partSearchText((string)($row['brand'] ?? '')), 0, 80),
            'description'    => mb_substr(partSearchText(html_entity_decode(strip_tags((string)($row['description'] ?? '')))), 0, 300),
            // Netto in EUR; null, wenn kein Kurs bekannt ist — dann zählt nur der Originalpreis
            'price'          => $net !== null && $rate ? round($net / $rate, 2) : null,
            'price_original' => $price,
            'currency'       => $currency,
            'gross'          => $gross,
            'list_price'     => $list !== null && $rate ? round($list / $rate, 2) : null,
            'shipping'       => $ship !== null && $rate ? round($ship / $rate, 2) : null,
            'available'      => $availability['available'],
            'stock'          => $availability['stock'],
            'availability'   => mb_substr($availability['text'], 0, 120),
            'delivery'       => mb_substr(partSearchText((string)($row['delivery'] ?? '')), 0, 80),
            'condition'      => mb_substr(partSearchText((string)($row['condition'] ?? '')), 0, 60),
            'url'            => $link($row['url'] ?? ''),
            'image'          => $link($row['image'] ?? ''),
            'exact'          => $found !== '' && partSearchNormalize($found) === $wanted,
        ];
    }
    return array_slice($offers, 0, 60);
}
