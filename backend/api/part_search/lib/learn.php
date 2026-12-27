<?php
// backend/api/part_search/lib/learn.php
//
// Online-Teilesuche: aus einer Aufzeichnung (Browser-Erweiterung, HAR-Datei
// oder Lauf des Servers) das Rezept einer Quelle ableiten.
//
// Verfahren:
//   1. Anmeldung finden: die Anfrage, die das Passwort trägt.
//   2. Suche finden: die Anfrage, deren Antwort die Testnummer mit Preis enthält.
//   3. Rückwärts verfolgen, woher die Werte dieser Anfragen stammen (CSRF-
//      Schlüssel, Token, Artikelkennungen), und als Variablen eintragen.
//   4. Felder der Antwort zuordnen (Nummer, Marke, Preis, Bestand …).
// Passwort und Benutzername werden dabei durch Platzhalter ersetzt.

/**
 * Macht aus HAR-Einträgen oder Einträgen der Aufzeichnung einheitliche Einträge
 *
 * @param array $recording HAR ({log:{entries}}) oder {entries:[…]}
 * @return array Liste: url, method, headers, body, status, mime, response, cookies (gesetzte, Name => Wert),
 *               location (Ziel einer Weiterleitung), from (Eintrag, der hierher weitergeleitet hat)
 */
function partSearchEntries(array $recording): array {
    $entries = [];
    foreach ($recording['log']['entries'] ?? $recording['entries'] ?? [] as $e) {
        if (isset($e['request'])) {
            $headers = [];
            foreach ($e['request']['headers'] ?? [] as $h) $headers[strtolower($h['name'] ?? '')] = (string)($h['value'] ?? '');
            $body = $e['request']['postData']['text'] ?? null;
            if (($body === null || $body === '') && !empty($e['request']['postData']['params'])) {
                $pairs = [];
                foreach ($e['request']['postData']['params'] as $p) $pairs[] = rawurlencode(rawurldecode($p['name'] ?? '')).'='.rawurlencode(rawurldecode($p['value'] ?? ''));
                $body = implode('&', $pairs);
            }
            $content  = $e['response']['content'] ?? [];
            $response = (string)($content['text'] ?? '');
            if (($content['encoding'] ?? '') === 'base64') $response = (string)base64_decode($response);
            $cookies = [];
            foreach ($e['response']['headers'] ?? [] as $h) {
                if (strtolower($h['name'] ?? '') !== 'set-cookie') continue;
                foreach (explode("\n", (string)$h['value']) as $line) {
                    if (preg_match('/^\s*([^=;\s]+)=([^;]*)/', $line, $m)) $cookies[$m[1]] = $m[2];
                }
            }
            $location = (string)($e['response']['redirectURL'] ?? '');
            foreach ($e['response']['headers'] ?? [] as $h) if ($location === '' && strtolower($h['name'] ?? '') === 'location') $location = (string)$h['value'];
            $entry = ['url' => (string)($e['request']['url'] ?? ''), 'method' => strtoupper($e['request']['method'] ?? 'GET'), 'headers' => $headers,
                      'body' => $body, 'status' => (int)($e['response']['status'] ?? 0), 'mime' => strtolower(strtok((string)($content['mimeType'] ?? ''), ';') ?: ''),
                      'response' => $response, 'cookies' => $cookies, 'location' => $location];
        } else {
            $entry = ['url' => (string)($e['url'] ?? ''), 'method' => strtoupper($e['method'] ?? 'GET'),
                      'headers' => array_change_key_case((array)($e['headers'] ?? []), CASE_LOWER),
                      'body' => $e['postData'] ?? null, 'status' => (int)($e['status'] ?? 0), 'mime' => strtolower(strtok((string)($e['mime'] ?? ''), ';') ?: ''),
                      'response' => (string)($e['body'] ?? ''), 'cookies' => (array)($e['cookies'] ?? []), 'location' => (string)($e['location'] ?? '')];
        }
        if (!preg_match('~^https?://~i', $entry['url']) || $entry['method'] === 'OPTIONS') continue;
        if (preg_match('~^(image|font|audio|video)/|css|javascript~', $entry['mime'])) continue;
        if ($entry['body'] === '') $entry['body'] = null;
        if (!mb_check_encoding($entry['response'], 'UTF-8')) $entry['response'] = mb_convert_encoding($entry['response'], 'UTF-8', 'ISO-8859-1');
        $entries[] = $entry;
    }
    // Weiterleitungen verketten: Das Ziel hat der Browser nicht selbst gewählt, seine Adresse
    // stammt vom Portal — samt dem, was hinter „#“ steht (Token nach der Anmeldung)
    $plain = fn(string $url) => strtok($url, '#');
    foreach ($entries as $i => $e) {
        if ($e['status'] < 300 || $e['status'] >= 400) continue;
        if ($e['location'] === '') {
            // Aufzeichnung ohne Zieladresse: der nächste Eintrag ist das Ziel
            if (isset($entries[$i + 1]) && !isset($entries[$i + 1]['from'])) $entries[$i + 1]['from'] = $i;
            continue;
        }
        $target = partSearchAbsoluteUrl($e['url'], $e['location']);
        for ($j = $i + 1; $j < count($entries) && $j <= $i + 12; $j++) {
            if (isset($entries[$j]['from']) || $plain($entries[$j]['url']) !== $plain($target)) continue;
            $entries[$j]['from'] = $i;
            if (str_contains($target, '#') && !str_contains($entries[$j]['url'], '#')) $entries[$j]['url'] = $target;
            break;
        }
    }
    return $entries;
}

/** Schreibweisen eines Werts, wie sie in Anfragen vorkommen: [Schreibweise, Filter] */
function partSearchEncodings(string $value): array {
    $json = substr(json_encode($value, JSON_UNESCAPED_UNICODE | JSON_UNESCAPED_SLASHES), 1, -1);
    $all  = [[rawurlencode($value), 'url'], [urlencode($value), 'url'], [$json, 'json'], [$value, '']];
    $seen = [];
    return array_values(array_filter($all, function ($v) use (&$seen) {
        if ($v[0] === '' || isset($seen[$v[0]])) return false;
        return $seen[$v[0]] = true;
    }));
}

/** Felder eines Anfragekörpers (Formular oder JSON) als Name => Wert */
function partSearchBodyFields(?string $body): array {
    if ($body === null) return [];
    $json = json_decode($body, true);
    if (!is_array($json)) {
        parse_str($body, $form);
        $json = $form;
    }
    $fields = [];
    array_walk_recursive($json, function ($value, $key) use (&$fields) { if (is_scalar($value)) $fields[(string)$key] = (string)$value; });
    return $fields;
}

/**
 * Findet die Anmeldung und, wenn nicht angegeben, die getippten Zugangsdaten
 *
 * @return array index (int|null), username, password
 */
function partSearchFindLogin(array $entries, string $username, string $password, array $hints): array {
    $matches = fn(string $field, string $name) => (bool)array_filter($hints[$field] ?? [], fn($h) => preg_match('/'.$h['pattern'].'/iu', $name));
    foreach (array_reverse($entries, true) as $i => $e) {
        $fields = partSearchBodyFields($e['body']);
        foreach ($fields as $name => $value) {
            $hit = $password !== '' ? $value === $password : ($value !== '' && $matches('login_password', $name));
            if (!$hit) continue;
            if ($username === '') {
                foreach ($fields as $other => $candidate) {
                    if ($other !== $name && $candidate !== '' && $matches('login_username', $other)) { $username = $candidate; break; }
                }
            }
            return ['index' => $i, 'username' => $username, 'password' => $value];
        }
        // Anmeldung über den Kopf „Authorization: Basic …“
        if ($username !== '' && $password !== '' && str_contains($e['headers']['authorization'] ?? '', base64_encode("$username:$password"))) {
            return ['index' => $i, 'username' => $username, 'password' => $password];
        }
    }
    return ['index' => null, 'username' => $username, 'password' => $password];
}

// ── Felder einer Antwort zuordnen ──

/** Verschachteltes Objekt flach: Liste von [Pfad, Wert]; Listen über "*" */
function partSearchFlatten($value, array $path = [], int $depth = 0): array {
    if (!is_array($value)) return [[$path, $value]];
    if ($depth > 5) return [];
    $flat = [];
    if (array_is_list($value)) {
        foreach (array_slice($value, 0, 3) as $item) array_push($flat, ...partSearchFlatten($item, [...$path, '*'], $depth + 1));
    } else {
        foreach ($value as $key => $item) array_push($flat, ...partSearchFlatten($item, [...$path, (string)$key], $depth + 1));
    }
    return $flat;
}

/** Findet Listen von Objekten: Liste von [Pfad zu den Zeilen, Beispielzeilen] */
function partSearchJsonLists($data, array $path = [], int $depth = 0): array {
    if (!is_array($data) || $depth > 8) return [];
    $lists = [];
    if (array_is_list($data)) {
        $objects = array_values(array_filter($data, fn($v) => is_array($v) && !array_is_list($v)));
        if ($objects) $lists[] = [[...$path, '*'], array_slice($objects, 0, 12)];
        foreach (array_slice($objects, 0, 3) as $item) array_push($lists, ...partSearchJsonLists($item, [...$path, '*'], $depth + 1));
    } else {
        if ($depth === 0) $lists[] = [[], [$data]];
        foreach ($data as $key => $item) array_push($lists, ...partSearchJsonLists($item, [...$path, (string)$key], $depth + 1));
    }
    return $lists;
}

/** Passt der Wert zum Feld? Verhindert, dass „priceGroup: A“ als Preis gilt */
function partSearchFits(string $field, $value): bool {
    if ($value === null || $value === '' || is_array($value)) return false;
    return match ($field) {
        'price', 'list_price', 'shipping' => !is_bool($value) && partSearchPrice($value, true) !== null && preg_match('/^\D{0,5}\d[\d\s.,]*\D{0,5}$/u', (string)$value),
        'availability' => true,
        'currency'     => is_string($value) && mb_strlen($value) <= 4,
        'url', 'image' => is_string($value) && preg_match('~^(https?:)?/~', $value),
        'description', 'brand' => is_string($value) && preg_match('/\p{L}/u', $value) && !preg_match('~^https?://~', $value),
        default        => is_scalar($value) && !is_bool($value),
    };
}

/**
 * Ordnet die Felder einer JSON-Antwort zu
 *
 * @param mixed $data dekodiertes JSON
 * @param string $number Testnummer
 * @param array $hints Erkennungsmuster je Feld, beste zuerst
 * @return array Kandidaten: rows, fields, score
 */
function partSearchGuessJson($data, string $number, array $hints): array {
    $wanted = partSearchNormalize($number);
    $candidates = [];
    foreach (partSearchJsonLists($data) as [$rowsPath, $rows]) {
        // Je Pfad die Werte aller Beispielzeilen sammeln
        $columns = [];
        foreach ($rows as $row) {
            foreach (partSearchFlatten($row) as [$path, $value]) {
                $columns[implode("\x1f", $path)]['path'] = $path;
                $columns[implode("\x1f", $path)]['values'][] = $value;
            }
        }
        $fields = [];
        $score  = 0;
        foreach ($columns as $column) {
            foreach ($column['values'] as $value) {
                if (is_scalar($value) && !is_bool($value) && partSearchNormalize((string)$value) === $wanted && $wanted !== '') {
                    // In einer Unterliste steht die Nummer als Vergleichsnummer oder die Zeilen
                    // sind zu weit oben angesetzt — die eigene Nummer des Artikels ist das nicht
                    if (in_array('*', $column['path'], true)) { $score = max($score, 3); continue; }
                    // Unter mehreren Feldern mit der Nummer das namentlich passende nehmen
                    $named = (bool)array_filter($hints['number'] ?? [], fn($h) => preg_match('/'.$h['pattern'].'/iu', end($column['path'])));
                    if (!isset($fields['number']) || $named) $fields['number'] = $column['path'];
                    $score = max($score, 6);
                }
            }
        }
        foreach (['number', 'key', 'price', 'list_price', 'currency', 'availability', 'brand', 'description', 'delivery', 'shipping', 'condition', 'url', 'image'] as $field) {
            if (isset($fields[$field])) continue;
            foreach ($hints[$field] ?? [] as $hint) {
                foreach ($columns as $column) {
                    if (in_array($column['path'], $fields, true) && $field !== 'key') continue;
                    $name = implode('.', array_filter(array_slice($column['path'], -2), fn($p) => $p !== '*'));
                    if (!preg_match('/'.$hint['pattern'].'/iu', $name)) continue;
                    if (!array_filter($column['values'], fn($v) => partSearchFits($field, $v))) continue;
                    $fields[$field] = $column['path'];
                    break 2;
                }
            }
        }
        $score += (isset($fields['price']) ? 5 : 0) + (isset($fields['availability']) ? 2 : 0)
                + (isset($fields['description']) ? 1 : 0) + (isset($fields['brand']) ? 1 : 0);
        // Felder mehrerer Artikel in einer Zeile: hier wäre die Liste darunter richtig
        foreach (['number', 'brand', 'description'] as $field) if (in_array('*', $fields[$field] ?? [], true)) $score -= 4;
        if ($score >= 5) $candidates[] = ['type' => 'json', 'rows' => $rowsPath, 'fields' => $fields, 'score' => $score];
    }
    usort($candidates, fn($a, $b) => $b['score'] <=> $a['score']);
    return $candidates;
}

/** Ausdruck für ein Element relativ zur Zeile: über Klasse, sonst über die Position */
function partSearchRelative(DOMNode $row, DOMNode $node, DOMXPath $xpath): string {
    $attribute = $node instanceof DOMAttr ? '/@'.$node->name : '';
    $element = $node instanceof DOMAttr ? $node->ownerElement : ($node instanceof DOMText ? $node->parentNode : $node);
    if ($element->isSameNode($row)) return '.'.$attribute;
    foreach (preg_split('/\s+/', $element->getAttribute('class'), -1, PREG_SPLIT_NO_EMPTY) as $class) {
        if (!preg_match('/^[\w-]+$/', $class)) continue;
        $expression = ".//{$element->nodeName}[contains(concat(' ',normalize-space(@class),' '),' {$class} ')]";
        $found = $xpath->query($expression, $row);
        if ($found->length && $found->item(0)->isSameNode($element)) return $expression.$attribute;
    }
    $path = '';
    for ($n = $element; $n && !$n->isSameNode($row); $n = $n->parentNode) {
        $index = 1;
        for ($s = $n->previousSibling; $s; $s = $s->previousSibling) if ($s->nodeName === $n->nodeName) $index++;
        $path = "/{$n->nodeName}[{$index}]".$path;
    }
    return '.'.$path.$attribute;
}

/** Namen eines Elements: Klassen, itemprop, Beschriftung und die Überschrift seiner Tabellenspalte */
function partSearchNames(DOMElement $node, DOMXPath $xpath): array {
    $names = preg_split('/\s+/', $node->getAttribute('class').' '.$node->getAttribute('itemprop'), -1, PREG_SPLIT_NO_EMPTY);
    foreach (['data-title', 'data-label', 'data-th'] as $attribute) if ($node->hasAttribute($attribute)) $names[] = $node->getAttribute($attribute);
    if ($node->nodeName === 'td') {
        $column = (int)$xpath->evaluate('count(preceding-sibling::td) + 1', $node);
        $head = $xpath->query("ancestor::table[1]//tr[th][1]/th[{$column}]", $node)->item(0);
        if ($head) $names[] = $head->textContent;
    }
    return array_values(array_filter(array_map(fn($n) => str_replace('-', '_', partSearchText($n)), $names)));
}

/**
 * Ordnet die Felder einer HTML-Trefferliste zu
 *
 * Ausgangspunkt ist die Testnummer auf der Seite; von dort aufwärts die
 * kleinste Umgebung, in der auch ein Preis steht, ist die Trefferzeile.
 */
function partSearchGuessHtml(string $html, string $number, array $hints): array {
    $xpath  = partSearchDom($html);
    $wanted = partSearchNormalize($number);
    $priceHint = implode('|', array_map(fn($h) => $h['pattern'], $hints['price_text'] ?? []));
    if ($priceHint === '' || $wanted === '') return [];
    $isPrice = fn(string $text) => mb_strlen($text) < 60 && preg_match('/'.$priceHint.'/iu', $text);
    $matches = fn(string $field, array $names) => (bool)array_filter($hints[$field] ?? [], fn($h) => (bool)preg_grep('/'.$h['pattern'].'/iu', $names));

    $candidates = [];
    foreach ($xpath->query('//body//text()[normalize-space()][not(ancestor::script|ancestor::style|ancestor::noscript|ancestor::option|ancestor::title)]') as $textNode) {
        $text = partSearchText($textNode->nodeValue);
        if (mb_strlen($text) > 200 || !str_contains(partSearchNormalize($text), $wanted)) continue;

        for ($row = $textNode->parentNode, $level = 0; $row instanceof DOMElement && $level < 10 && $row->nodeName !== 'body'; $row = $row->parentNode, $level++) {
            $prices = [];
            foreach ($xpath->query('.//text()[normalize-space()]', $row) as $candidate) {
                $own = partSearchText($candidate->nodeValue);
                // „45,20 <span>EUR</span>“: Betrag und Währung in getrennten Elementen
                $around = partSearchText($candidate->parentNode->parentNode instanceof DOMElement ? $candidate->parentNode->parentNode->textContent : $own);
                if ($isPrice($own)) $prices[] = $candidate->parentNode;
                elseif (preg_match('/\d/', $own) && $isPrice($around) && !str_contains(partSearchNormalize($around), $wanted)) $prices[] = $candidate->parentNode->parentNode;
            }
            if (!$prices) continue;

            // Stehen mehrere Preise in der Zeile, entscheiden Klassen, Spaltenüberschrift und
            // Durchstreichung: der eigene Preis zählt, nicht die unverbindliche Empfehlung
            $rank = [];
            foreach ($prices as $at => $node) {
                $names  = [];
                $struck = false;
                for ($n = $node; $n instanceof DOMElement && !$n->isSameNode($row); $n = $n->parentNode) {
                    array_push($names, ...partSearchNames($n, $xpath));
                    $struck = $struck || in_array($n->nodeName, ['s', 'del', 'strike'], true);
                }
                $isList = $struck || $matches('list_price', $names);
                $rank[$at] = $isList ? -1 : ($matches('price', $names) ? 1 : 0);
            }
            $best = array_search(max($rank), $rank, true);
            $priceNode = $prices[$best];
            $listNode  = in_array(-1, $rank, true) && max($rank) > -1 ? $prices[array_search(-1, $rank, true)] : null;

            // Zeile über Klasse beschreiben, sonst über Tag und Elternelement
            $rowExpression = null;
            foreach (preg_split('/\s+/', $row->getAttribute('class'), -1, PREG_SPLIT_NO_EMPTY) as $class) {
                if (!preg_match('/^[a-zA-Z][\w-]*$/', $class) || preg_match('/\d{3,}|odd|even|first|last|active|selected/i', $class)) continue;
                $rowExpression = "//{$row->nodeName}[contains(concat(' ',normalize-space(@class),' '),' {$class} ')]";
                break;
            }
            if (!$rowExpression) {
                $parent = $row->parentNode;
                $anchor = $parent instanceof DOMElement && $parent->getAttribute('id') !== '' && !preg_match('/["\']/', $parent->getAttribute('id'))
                    ? "//*[@id='{$parent->getAttribute('id')}']" : '//'.$parent->nodeName;
                $rowExpression = $anchor.'/'.$row->nodeName;
            }

            $fields = ['number' => partSearchRelative($row, $textNode, $xpath), 'price' => partSearchRelative($row, $priceNode, $xpath)];
            if ($listNode) $fields['list_price'] = partSearchRelative($row, $listNode, $xpath);
            // Übrige Felder über Klassen- und Attributnamen, Bestand zusätzlich über den Wortlaut
            foreach (['availability', 'brand', 'description', 'delivery'] as $field) {
                foreach ($hints[$field] ?? [] as $hint) {
                    foreach ($xpath->query('.//*[@class or @itemprop or @data-title or @data-label] | .//td', $row) as $node) {
                        $own = partSearchText($node->textContent);
                        if ($own === '' || mb_strlen($own) > 300 || $isPrice($own)) continue;
                        if (!preg_grep('/'.$hint['pattern'].'/iu', partSearchNames($node, $xpath))) continue;
                        $expression = partSearchRelative($row, $node, $xpath);
                        if (in_array($expression, $fields, true)) continue;
                        $fields[$field] = $expression;
                        break 2;
                    }
                }
            }
            if (!isset($fields['availability'])) {
                foreach ($xpath->query('.//text()[normalize-space()] | .//@title | .//@alt', $row) as $node) {
                    if (partSearchAvailability(mb_substr($node->nodeValue, 0, 120), ['available_yes' => $hints['available_yes'] ?? [], 'available_no' => $hints['available_no'] ?? []])['text'] === '') continue;
                    $word = partSearchText($node->nodeValue);
                    $isWord = array_filter([...($hints['available_yes'] ?? []), ...($hints['available_no'] ?? [])], fn($h) => preg_match('/'.$h['pattern'].'/iu', $word));
                    if (!$isWord || mb_strlen($word) > 80) continue;
                    $fields['availability'] = partSearchRelative($row, $node, $xpath);
                    break;
                }
            }
            $link = $xpath->query('.//a[@href][not(starts-with(@href,"#"))][not(starts-with(@href,"javascript"))]/@href', $row)->item(0);
            if ($link) $fields['url'] = partSearchRelative($row, $link, $xpath);
            if (!isset($fields['description'])) {
                $longest = '';
                foreach ($xpath->query('.//a | .//h2 | .//h3 | .//h4 | .//td', $row) as $node) {
                    $own = partSearchText($node->textContent);
                    if (mb_strlen($own) > max(12, mb_strlen($longest)) && mb_strlen($own) < 200 && !$isPrice($own)) {
                        $longest = $own;
                        $fields['description'] = partSearchRelative($row, $node, $xpath);
                    }
                }
            }
            $score = 11 + (isset($fields['availability']) ? 2 : 0) + (isset($fields['brand']) ? 1 : 0) - (int)($level / 4);
            $candidates[] = ['type' => 'html', 'rows' => $rowExpression, 'fields' => $fields, 'score' => $score];
            break;
        }
        if (count($candidates) >= 5) break;
    }
    usort($candidates, fn($a, $b) => $b['score'] <=> $a['score']);
    return $candidates;
}

/**
 * Bester Zuordnungsvorschlag für eine Antwort (JSON, HTML oder JSON in HTML)
 *
 * @return array|null type, rows, fields, score, ggf. script
 */
function partSearchGuess(string $body, string $number, array $hints): ?array {
    $data = json_decode($body, true);
    if (is_array($data)) {
        $candidates = partSearchGuessJson(partSearchJsonApi($data), $number, $hints);
        // Manche Schnittstellen liefern fertiges HTML in einem JSON-Feld — das liest nur die Seite selbst
        return $candidates[0] ?? null;
    }
    if (!str_contains($body, '<')) return null;
    $best = partSearchGuessHtml($body, $number, $hints)[0] ?? null;
    foreach (partSearchDom($body)->query("//script[contains(@type,'json')]") as $i => $script) {
        $embedded = json_decode($script->textContent, true);
        $guess = is_array($embedded) ? (partSearchGuessJson($embedded, $number, $hints)[0] ?? null) : null;
        if ($guess && isset($guess['fields']['price'], $guess['fields']['number']) && $guess['score'] > ($best['score'] ?? 0)) {
            $id = $script->getAttribute('id');
            $best = $guess + ['script' => preg_match('/^[\w-]+$/', $id) ? "//script[@id='{$id}']" : "(//script[contains(@type,'json')])[".($i + 1).']'];
        }
    }
    return $best;
}

// ── Rezept ableiten ──

/**
 * Leitet aus der Aufzeichnung das Rezept ab
 *
 * @param array $entries Einträge aus partSearchEntries()
 * @param array $login Ergebnis von partSearchFindLogin()
 * @param string $number Testnummer
 * @param array $hints Erkennungsmuster
 * @param string $pageHtml fertig dargestellte Seite (nur Browser-Lauf)
 * @return array recipe, replayable (über einzelne Anfragen abrufbar), notes (Kennungen für die Oberfläche)
 */
function partSearchLearn(array $entries, array $login, string $number, array $hints, string $pageHtml = ''): array {
    $wanted = partSearchNormalize($number);
    $notes  = [];
    $ranked = [];
    foreach ($entries as $i => $e) {
        if ($i <= ($login['index'] ?? -1) || $e['response'] === '' || $e['status'] >= 400) continue;
        $asked    = str_contains(partSearchNormalize(rawurldecode($e['url']).' '.rawurldecode((string)$e['body'])), $wanted);
        $answered = str_contains(partSearchNormalize($e['response']), $wanted);
        if (!$asked && !$answered) continue;
        $guess = partSearchGuess($e['response'], $number, $hints);
        if (!$guess || !isset($guess['fields']['number'])) continue;
        // Zu einer Originalnummer nennen manche Händler nur ihre eigenen Nummern: dann muss ein Preis dabei sein
        if (!$answered && !isset($guess['fields']['price'])) continue;
        $score = $guess['score'] + ($asked ? 4 : 0) - (preg_match('/suggest|autocomplete|typeahead|hint/i', $e['url']) ? 4 : 0);
        $ranked[] = ['index' => $i, 'guess' => $guess, 'score' => $score];
    }
    usort($ranked, fn($a, $b) => [$b['score'], $b['index']] <=> [$a['score'], $a['index']]);

    $page = $pageHtml !== '' ? partSearchGuessHtml($pageHtml, $number, $hints)[0] ?? null : null;
    if (!$ranked && !$page) {
        return ['recipe' => null, 'replayable' => false, 'notes' => ['number_not_found']];
    }
    if (!$ranked) {
        unset($page['score']);
        return ['recipe' => ['version' => 1, 'steps' => [], 'result' => [['step' => 'page', 'match' => 'page'] + $page]], 'replayable' => false, 'notes' => ['page_only']];
    }

    $main   = $ranked[0];
    $blocks = [[$main['index'], $main['guess']]];
    // Preis oder Bestand kommen oft aus einer zweiten Abfrage mit den Artikelkennungen
    if (!isset($main['guess']['fields']['price']) || !isset($main['guess']['fields']['availability'])) {
        $join = partSearchFindJoin($entries, $main, $hints);
        if ($join) {
            $blocks[0][1]['fields']['key'] = $join['main_key'];
            $blocks[] = [$join['index'], $join['guess']];
        }
    }
    $fields = array_merge(...array_map(fn($b) => array_keys($b[1]['fields']), $blocks));
    if (!in_array('price', $fields, true)) $notes[] = 'no_price';
    if (!in_array('availability', $fields, true)) $notes[] = 'no_availability';

    $builder = new PartSearchRecipeBuilder($entries, $login, $number, $hints);
    $result  = [];
    foreach ($blocks as [$index, $guess]) {
        unset($guess['score']);
        $result[] = ['step' => $builder->add($index, $guess['type'] === 'json' && empty($guess['script']) ? 'json' : ''),
                     'match' => partSearchUrlKey($entries[$index]['url'])] + $guess;
    }
    $recipe = ['version' => 1, 'steps' => $builder->steps(), 'result' => $result];
    if ($builder->basicAuth) $recipe['vars'] = ['userpass' => '{{username}}:{{password}}'];
    if ($login['password'] !== '' && $login['index'] === null) $builder->problems[] = 'login_not_found';
    return ['recipe' => $recipe, 'replayable' => !$builder->problems, 'notes' => array_values(array_unique([...$notes, ...$builder->problems]))];
}

/** Ist mindestens ein brauchbares Angebot dabei? */
function partSearchHasHit(?array $result): bool {
    return (bool)array_filter($result['offers'] ?? [], fn($o) => $o['price_original'] !== null || $o['exact']);
}

/**
 * Gegenprobe eines gelernten Abrufs: erst die Testnummer, dann eine erfundene
 *
 * Die zweite Suche deckt auf, was mit der Testnummer allein nicht auffiele:
 * eine im Browser berechnete Prüfsumme oder eine Nummer, die fest im Abruf
 * steht. Solche Portale laufen über Chrome ohne Fenster.
 *
 * @param array $source Quelle mit gelerntem Rezept
 * @param string $number Testnummer
 * @param array $context hints, rates
 * @return Generator Rückgabe: Ergebnis der Testnummer, not_found_ok (404 heisst „kein Treffer“)
 */
function partSearchProve(array $source, string $number, array $context): Generator {
    $result = yield from partSearchHttp($source, $number, $context);
    if (!partSearchHasHit($result)) return $result;
    // Gleicher Aufbau, andere Zeichen: 1K0615301AA → 9Z9999999ZZ
    $invented = preg_replace(['/\p{N}/u', '/\p{L}/u'], ['9', 'Z'], $number);
    try {
        $other = yield from partSearchHttp(['session_vars' => $result['vars']] + $source, $invented, $context);
    } catch (PartSearchError $e) {
        if ($e->http === 404) return $result + ['not_found_ok' => true];
        throw $e->status === 'http_error' ? new PartSearchError('not_replayable', 'Das Portal nimmt nur die aufgezeichnete Nummer an.') : $e;
    }
    $list = fn($r) => array_map(fn($o) => [$o['number'], $o['price_original']], $r['offers']);
    if ($list($other) === $list($result)) throw new PartSearchError('not_replayable', 'Das Portal liefert zu jeder Nummer dieselben Treffer.');
    return $result;
}

/** Sucht die zweite Abfrage, die Preise oder Bestände zu den Treffern nachlädt */
function partSearchFindJoin(array $entries, array $main, array $hints): ?array {
    $data = json_decode($entries[$main['index']]['response'], true);
    if (!is_array($data) || $main['guess']['type'] !== 'json') return null;
    // Kandidaten für die gemeinsame Kennung: Pfad => Werte in den Treffern
    $keys = [];
    foreach (partSearchJsonPath($data, $main['guess']['rows']) as $row) {
        foreach (partSearchFlatten($row) as [$path, $value]) {
            if (is_scalar($value) && !is_bool($value) && mb_strlen((string)$value) >= 3 && !in_array('*', $path, true)) $keys[implode("\x1f", $path)][(string)$value] = true;
        }
    }
    foreach ($entries as $i => $e) {
        if ($i === $main['index'] || $i < $main['index'] || $e['status'] >= 400) continue;
        $other = json_decode($e['response'], true);
        if (!is_array($other)) continue;
        foreach (partSearchJsonLists($other) as [$rowsPath, $rows]) {
            $guess = array_values(array_filter(partSearchGuessJson($other, '', $hints), fn($g) => $g['rows'] === $rowsPath))[0] ?? null;
            if (!$guess || (!isset($guess['fields']['price']) && !isset($guess['fields']['availability']))) continue;
            foreach ($rows as $row) {
                foreach (partSearchFlatten($row) as [$path, $value]) {
                    if (!is_scalar($value) || in_array('*', $path, true)) continue;
                    foreach ($keys as $id => $values) {
                        if (!isset($values[(string)$value])) continue;
                        $guess['fields'] = array_intersect_key($guess['fields'], array_flip(['price', 'list_price', 'currency', 'availability', 'delivery'])) + ['key' => $path];
                        return ['index' => $i, 'guess' => $guess, 'main_key' => explode("\x1f", $id)];
                    }
                }
            }
        }
    }
    return null;
}

/** Baut die Schritte und verfolgt Werte zu der Antwort zurück, aus der sie stammen */
class PartSearchRecipeBuilder {
    public array $problems = [];
    public bool $basicAuth = false;
    private array $steps = [];      // Eintrag => Schritt
    private array $vars = [];       // Wert => Variablenname
    private int $depth = 0;

    public function __construct(private array $entries, private array $login, private string $number, private array $hints) {
        if ($login['index'] === null) return;
        $this->add($login['index'], '');
        $this->steps[$this->start($login['index'])]['submit'] = true;
        // Die Anmeldeseite davor setzt oft die Sitzung — auch wenn kein Wert daraus gebraucht wird
        $host = parse_url($entries[$login['index']]['url'], PHP_URL_HOST);
        for ($i = $login['index'] - 1; $i >= 0; $i--) {
            $e = $entries[$i];
            if ($e['method'] === 'GET' && parse_url($e['url'], PHP_URL_HOST) === $host && (str_contains($e['mime'], 'html') || $e['cookies'])) {
                $this->add($i, '');
                break;
            }
        }
    }

    /**
     * Erster Eintrag der Weiterleitungskette, an deren Ende dieser Eintrag steht.
     * Der Abruf folgt Weiterleitungen selbst: Schritt ist immer der Anfang der
     * Kette, ausgewertet wird die Antwort am Ende.
     */
    private function start(int $index): int {
        for ($n = 0; $n < 12 && isset($this->entries[$index]['from']); $n++) $index = $this->entries[$index]['from'];
        return $index;
    }

    /** Nimmt einen Eintrag als Schritt auf und liefert seine Kennung */
    public function add(int $index, string $expect): string {
        $index = $this->start($index);
        $id = 's'.$index;
        if (isset($this->steps[$index])) {
            if ($expect !== '') $this->steps[$index]['expect'] = $expect;
            return $id;
        }
        if (++$this->depth > 12) { $this->problems[] = 'too_complex'; $this->depth--; return $id; }
        $e = $this->entries[$index];
        $this->steps[$index] = ['id' => $id, 'role' => $index <= ($this->login['index'] ?? -1) ? 'login' : 'search', 'method' => $e['method']];

        $headers = [];
        foreach ($e['headers'] as $name => $value) {
            if ($name === '' || $name[0] === ':' || preg_match('/^(cookie|host|content-length|user-agent|accept-encoding|connection|pragma|cache-control|dnt|priority|te|upgrade-insecure-requests|if-.*|sec-.*)$/', $name)) continue;
            $headers[$name] = $this->template($value, $index, $name === 'authorization' || preg_match('/token|csrf|xsrf/', $name) ? 'secret' : 'header');
        }
        $step = ['url' => $this->template($e['url'], $index, 'url'), 'headers' => $headers];
        if ($e['body'] !== null) $step['body'] = $this->template($e['body'], $index, 'body');
        if ($expect !== '') $step['expect'] = $expect;
        // Ein Schritt zwischen Anmeldung und Suche ohne Teilenummer gehört zur Anmeldung (Token-Tausch)
        $this->steps[$index] = array_merge($this->steps[$index], $step);
        $this->depth--;
        return $id;
    }

    /** Schritte in der Reihenfolge der Aufzeichnung */
    public function steps(): array {
        ksort($this->steps);
        $uses = fn($step) => str_contains(json_encode($step), '{{partnumber');
        $searching = false;
        foreach ($this->steps as $index => &$step) {
            $searching = $searching || $uses($step);
            if ($this->login['index'] !== null && !$searching) $step['role'] = 'login';
        }
        unset($step);
        return array_values($this->steps);
    }

    /** Ersetzt Zugangsdaten, Teilenummer und wandernde Werte durch Platzhalter */
    private function template(string $text, int $index, string $kind): string {
        $marks = [];
        // Wie der Wert geschrieben werden muss, bestimmt die Stelle: Dass die Testnummer in
        // allen Schreibweisen gleich aussieht, gilt für die nächste gesuchte Nummer nicht mehr
        $here = match ($kind) {
            'url'   => 'url',
            'body'  => is_array(json_decode($text, true)) ? 'json' : (preg_match('/^[^=\s]+=/', $text) ? 'url' : ''),
            default => '',
        };
        $written = fn(string $value) => array_map(fn($w) => $w[0] === $value ? [$value, $here] : $w, partSearchEncodings($value));
        $mark = function (string $placeholder) use (&$marks) {
            $marks[] = $placeholder;
            return "\x02".(count($marks) - 1)."\x03";
        };
        $replace = function (string $value, string $name) use (&$text, $mark, $written) {
            foreach ($written($value) as [$form, $filter]) {
                $pattern = '/(?<![\p{L}\p{N}])'.preg_quote($form, '/').'(?![\p{L}\p{N}])/iu';
                $text = preg_replace_callback($pattern, fn() => $mark('{{'.$name.($filter ? '|'.$filter : '').'}}'), $text) ?? $text;
            }
        };

        if ($this->login['password'] !== '') {
            if ($this->login['username'] !== '') {
                $basic = base64_encode($this->login['username'].':'.$this->login['password']);
                if (str_contains($text, $basic)) {
                    $this->basicAuth = true;
                    $text = str_replace($basic, $mark('{{userpass|b64}}'), $text);
                }
            }
            $isLogin = $index === $this->login['index'];
            // Kurze Passwörter nur in der Anmeldung ersetzen, sonst träfe es beliebige Zahlen
            if ($isLogin || mb_strlen($this->login['password']) >= 6) $replace($this->login['password'], 'password');
            if ($this->login['username'] !== '' && ($isLogin || mb_strlen($this->login['username']) >= 5)) $replace($this->login['username'], 'username');
        }
        if ($index > ($this->login['index'] ?? -1)) {
            $replace($this->number, 'partnumber');
            $compact = partSearchNormalize($this->number);
            if ($compact !== $this->number) {
                foreach ([$compact => 'compact', mb_strtolower($compact) => 'compact|lower'] as $form => $filter) {
                    $text = preg_replace_callback('/(?<![\p{L}\p{N}])'.preg_quote((string)$form, '/').'(?![\p{L}\p{N}])/u', fn() => $mark('{{partnumber|'.$filter.'}}'), $text) ?? $text;
                }
            }
        }

        // Zeitstempel (Cache-Umgehung)
        $text = preg_replace_callback('/(?<=[=:"])1[6-9]\d{11}(?=["&,}]|$)/', fn() => $mark('{{now_ms}}'), $text);

        if ($kind === 'url' || $kind === 'body') $text = $this->templateLists($text, $index, $mark);
        foreach ($this->candidates($text, $kind) as $value) {
            $name = $this->trace($value, $index);
            if ($name !== null) {
                foreach ($written($value) as [$form, $filter]) {
                    if (!str_contains($text, $form)) continue;
                    $text = str_replace($form, $mark('{{'.$name.($filter ? '|'.$filter : '').'}}'), $text);
                }
            } elseif ($kind === 'secret' && preg_match('/^(?:bearer\s+)?[\w.~+\/=-]{20,}$/i', $value)) {
                // Token unbekannter Herkunft: ein fester Wert liefe ab und gehört nicht in die Einstellungen
                $this->problems[] = 'unknown_token';
                $text = str_replace($value, '', $text);
            }
        }
        return preg_replace_callback('/\x02(\d+)\x03/', fn($m) => $marks[(int)$m[1]], str_replace(['{{', '}}'], ['{ {', '} }'], $text));
    }

    /**
     * Ersetzt Listen von Artikelkennungen („17,42,99“), die aus den Treffern
     * einer früheren Antwort stammen — so holt der zweite Abruf die Preise zu
     * allen Treffern, nicht nur zu den beim Aufzeichnen gesehenen
     */
    private function templateLists(string $text, int $index, callable $mark): string {
        for ($i = $index - 1; $i > ($this->login['index'] ?? -1); $i--) {
            $data = json_decode($this->entries[$i]['response'], true);
            if (!is_array($data)) continue;
            $lists = [];
            foreach ($this->leaves($data) as [$path, $value]) {
                $general = array_map(fn($p) => is_int($p) ? '*' : $p, $path);
                if (in_array('*', $general, true) && mb_strlen((string)$value) >= 3) $lists[implode("\x1f", $general)][(string)$value] = true;
            }
            foreach ($lists as $id => $values) {
                $values = array_map('strval', array_keys($values));
                foreach ([['","', '","', ''], [',', ',', ''], [',', '%2C', '|url'], [';', ';', ''], ['|', '%7C', '|url']] as [$join, $written, $filter]) {
                    $list = implode($written, $values);
                    $quoted = $written === '","' ? '["'.$list.'"]' : $list;
                    if (count($values) === 1 && $written !== '","') break; // Einzelwert: übernimmt trace()
                    if (!str_contains($text, $quoted)) continue;
                    $name = 'v'.(count($this->vars) + 1);
                    $this->vars["\x1d".$id.$join] = $name;
                    $this->add($i, 'json');
                    $this->steps[$this->start($i)]['extract'][] = ['var' => $name, 'from' => 'json', 'path' => explode("\x1f", $id), 'join' => $join];
                    $placeholder = $mark('{{'.$name.$filter.'}}');
                    return str_replace($quoted, $written === '","' ? '["'.$placeholder.'"]' : $placeholder, $text);
                }
            }
        }
        return $text;
    }

    /** Werte einer Anfrage, die aus einer früheren Antwort stammen könnten; lange zuerst */
    private function candidates(string $text, string $kind): array {
        $values = [];
        if ($kind === 'secret') $values[] = trim(preg_replace('/^(bearer|token|basic)\s+/i', '', $text));
        elseif ($kind === 'url') {
            parse_str((string)parse_url($text, PHP_URL_QUERY), $query);
            array_walk_recursive($query, function ($v) use (&$values) { $values[] = (string)$v; });
            foreach (explode('/', (string)parse_url($text, PHP_URL_PATH)) as $part) if (preg_match('/\d/', $part)) $values[] = rawurldecode($part);
        } elseif ($kind === 'body') $values = array_values(partSearchBodyFields($text));
        $values = array_unique(array_filter($values, fn($v) => mb_strlen($v) >= 5 && !str_contains($v, "\x02") && !preg_match('/^(true|false|null|[a-z]{2}[-_][A-Z]{2})$/i', $v)));
        usort($values, fn($a, $b) => strlen($b) <=> strlen($a));
        return $values;
    }

    /** Sucht die Herkunft eines Werts rückwärts und legt die Entnahme an */
    private function trace(string $value, int $before): ?string {
        if (isset($this->vars[$value])) return $this->vars[$value];
        for ($i = $before - 1; $i >= 0; $i--) {
            $e = $this->entries[$i];
            $at = $this->start($i);
            // Der Wert muss vor dem Schritt bekannt sein, der ihn braucht
            if ($at >= $this->start($before)) continue;
            $arrived = isset($e['from']);
            $final   = $e['status'] < 300 || $e['status'] >= 400;
            // Ziel einer Weiterleitung: Was in seiner Adresse steht, hat das Portal mitgegeben
            $extract = $arrived && $final ? $this->originUrl($e['url'], $value) : null;
            if (!$extract) {
                $extract = $final ? $this->origin($e, $value) : null;
                if (!$extract) continue;
                // Derselbe Wert stand schon in der eigenen Anfrage dieses Schritts: dann liegt der Ursprung weiter vorn
                if (str_contains(($arrived ? '' : $e['url']).' '.$e['body'], $value)) continue;
            }
            $name = 'v'.(count($this->vars) + 1);
            $this->vars[$value] = $name;
            $this->add($at, '');
            $this->steps[$at]['extract'][] = ['var' => $name] + $extract;
            return $name;
        }
        return null;
    }

    /** Wert als Parameter einer Adresse („…#access_token=…“, „?ReturnUrl=…“) */
    private function originUrl(string $url, string $value): ?array {
        foreach (array_column(partSearchEncodings($value), 0) as $written) {
            $at = strpos($url, $written);
            if ($at === false || !preg_match('/[?&#;]([\w.\-\[\]%]{1,40})=$/', substr($url, 0, $at), $m)) continue;
            return ['from' => 'url', 'expr' => '/[?&#;]'.preg_quote($m[1], '/').'=([^&#]+)/'];
        }
        return null;
    }

    /** Beschreibt, wo ein Wert in einer Antwort steht */
    private function origin(array $e, string $value): ?array {
        foreach ($e['cookies'] as $name => $cookie) {
            if (rawurldecode((string)$cookie) === $value) return ['from' => 'cookie', 'expr' => $name];
        }
        $encoded = array_column(partSearchEncodings($value), 0);
        if (!array_filter([...$encoded, htmlspecialchars($value)], fn($v) => str_contains($e['response'], $v))) return null;

        $data = json_decode($e['response'], true);
        if (is_array($data)) {
            // Liste von Kennungen („17,42,99“) aus den Treffern
            foreach ($this->leaves($data) as [$path, $leaf]) {
                if ((string)$leaf === $value) return ['from' => 'json', 'path' => $path];
            }
            return null;
        }
        $xpath = partSearchDom($e['response']);
        foreach ($xpath->query('//input[@name][@value] | //meta[@name][@content]') as $node) {
            $attribute = $node->nodeName === 'input' ? 'value' : 'content';
            $name = $node->getAttribute('name');
            if ($node->getAttribute($attribute) === $value && !str_contains($name, "'")) {
                return ['from' => 'html', 'expr' => "//{$node->nodeName}[@name='{$name}']/@{$attribute}"];
            }
        }
        foreach ($encoded as $written) {
            $at = strpos($e['response'], $written);
            if ($at === false || $at < 8) continue;
            $context = ltrim(substr($e['response'], max(0, $at - 24), min(24, $at)));
            $context = mb_convert_encoding($context, 'UTF-8', 'UTF-8');
            if (strlen($context) >= 6) return ['from' => 'regex', 'expr' => '/'.preg_quote($context, '/').'([^"\'<&\s;,]{5,})/'];
        }
        return null;
    }

    private function leaves($data, array $path = []): array {
        $all = [];
        foreach ($data as $key => $value) {
            if (is_array($value)) array_push($all, ...$this->leaves($value, [...$path, $key]));
            elseif (is_scalar($value) && !is_bool($value)) $all[] = [[...$path, $key], $value];
        }
        return $all;
    }
}
