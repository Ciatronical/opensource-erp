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
 * Text aus einer Portalantwort lesbar machen, bevor Verfügbarkeit, Bestand oder Lieferzeit daraus gelesen werden
 *
 * Tags werden zu Leerzeichen („nicht<br>lieferbar“), Entitäten aufgelöst („nicht&nbsp;lieferbar“, „&#160;“ ist
 * dann kein Bestand 160), Leerraum zusammengefasst. Gelesen werden nur die ersten 2000 Zeichen: Portaltexte
 * sind kurz, und so bleibt auch ein Text aus Zehntausenden Wiederholungen schnell.
 *
 * @param string $text Rohtext
 * @return string
 */
function partSearchReadable(string $text): string {
    $text = mb_substr($text, 0, 8000);
    if (str_contains($text, '<')) $text = preg_replace('/<(?:\/?[a-z][^>]*|!--.*?--)>/isu', ' ', $text) ?? $text;
    if (str_contains($text, '&')) $text = html_entity_decode($text, ENT_QUOTES | ENT_HTML5, 'UTF-8');
    $text = preg_replace('/[\x{200B}-\x{200D}\x{FEFF}\x{00AD}]/u', '', $text) ?? $text;
    return mb_substr(partSearchText($text), 0, 2000);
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
 * Im Zweifel „unbekannt“ (null) statt „lieferbar“: ein negatives Zeichen schlägt ein positives im selben
 * Satzteil, und „Verfügbarkeit“ ist eine Beschriftung, kein Zeichen für lieferbar.
 *
 * @param mixed $value Menge, Ja/Nein oder Text des Portals
 * @param array $hints Wörter aus part_search_hints_lxcars (available_no vor available_yes; dazu available_unknown,
 *                     unknown_qty_word, unknown_qty_before, unknown_qty_after, available_until, available_no_softener, negation,
 *                     restriction, qty_at_most)
 * @return array available (bool|null = unbekannt), stock (float|null), text; kommt der Bestand aus dem Text, dazu stock_at
 *               (Byte-Stelle der Zahl im Text – partSearchTiers() ordnet sie damit der Sofort-Staffel zu)
 */
function partSearchAvailability($value, array $hints): array {
    if (is_bool($value)) return ['available' => $value, 'stock' => null, 'text' => ''];
    if (is_int($value) || is_float($value)) return ['available' => $value > 0, 'stock' => (float)$value, 'text' => ''];
    $text = is_scalar($value) ? partSearchReadable((string)$value) : '';
    if ($text === '') return ['available' => null, 'stock' => null, 'text' => ''];
    if (is_numeric($text)) return ['available' => (float)$text > 0, 'stock' => (float)$text, 'text' => ''];
    // „auf Bestellung“, „12 Stück im Zulauf“: was nichts über den Bestand sagt, ist in $plain überschrieben. $marked ist derselbe Text,
    // in dem auch die überlesenen Wörter als „#“ dastehen: an ihm wird gezählt, wie weit eine Verneinung von einem Wort für
    // „nicht lieferbar“ entfernt ist (siehe unten)
    [$plain, $marked] = partSearchOverread($text, $hints);
    $denied = false;
    $deniedClauses = [];
    foreach (['available_no' => false, 'available_yes' => true] as $field => $available) {
        foreach ($hints[$field] ?? [] as $hint) {
            if (!@preg_match_all('/'.$hint['pattern'].'/iu', $plain, $matches, PREG_SET_ORDER | PREG_OFFSET_CAPTURE)) continue;
            foreach (array_slice($matches, 0, 50) as $m) {
                $answer = $available;
                // „nicht lieferbar“ verneint das Wort für lieferbar; „nicht ausverkauft“ das Wort für nicht lieferbar.
                // Ist ein Wort für lieferbar verneint, gilt das für den ganzen Satzteil („Kein Artikel auf Lager, sofort“ ohne Komma).
                [$negated, $clause] = partSearchNegation($plain, $m[0][1], $hints);
                // „Nicht lieferbar nach Österreich“: eine Lieferbeschränkung sagt nichts über den Bestand —
                // weder das verneinte Wort für lieferbar noch das Wort für nicht lieferbar zählt
                if (($negated || !$available) && partSearchRestricted($plain, $m[0][1] + strlen($m[0][0]), $hints)) continue;
                // „lieferbar bis 20.12.“ mit einem Tag in der Vergangenheit: war, ist es nicht mehr
                if ($available && partSearchEndedBefore($plain, $m[0][1] + strlen($m[0][0]), $hints)) continue;
                if ($available && ($negated || in_array($clause, $deniedClauses, true))) {
                    $denied = true;
                    $deniedClauses[] = $clause;
                    continue;
                }
                // „Fast ausverkauft“, „almost sold out“, „nicht ausverkauft“: noch zu haben. Ein Wert am Etikett („Lager: 0“, „Verfügbar: nein“ –
                // Wert label der Regel) ist eine Aussage für sich: eine Verneinung davor kehrt ihn nicht um („Nie dostępny: w magazynie: 0“)
                // Verneinung und Abschwächung müssen auch dann in Reichweite stehen, wenn die überlesenen Wörter mitzählen: sonst rückte
                // ein fernes „kein“ an das Wort heran („Kein Herstellerlager: 12 Stück / derzeit nicht verfügbar“ bleibt „nicht lieferbar“)
                if (!$available && ($hint['value'] ?? '') !== 'label'
                    && (($negated && partSearchNegation($marked, $m[0][1], $hints)[0]) || partSearchSoftened($marked, $m[0][1], $hints))) $answer = true;
                if (!$answer) {
                    // „0 Stück für Morgen >10 Stück“: eine Menge 0 neben einer Menge über 0 sagt nicht „nicht lieferbar“
                    if (($hint['value'] ?? '') === 'zero' && partSearchPositiveQuantity($plain, $hints)) continue;
                    return ['available' => false, 'stock' => null, 'text' => $text];
                }
                // „in 6 Tagen 2 Stück“: die Zahl an der erkannten Stelle zählt, sonst die erste, die eine Menge sein kann —
                // keine aus einer Zeitangabe („lieferbar ab 12.01.“, „in 6 Tagen“), keine Uhrzeit, kein Preis, kein Maß
                $stock = null;
                $at = null;
                if ($answer && preg_match('/\d+/', $m[0][0], $n, PREG_OFFSET_CAPTURE)) {
                    // „Bestand 12,50“, „Bestand 14:30“: die Zahl in der Stelle ist keine Menge — dann sagt die Stelle nichts
                    if (partSearchInSpans($m[0][1] + $n[0][1], $numberSkip ??= partSearchNumberSpans($plain, $hints))) continue;
                    $stock = (float)$n[0][0];
                    $at = $m[0][1] + $n[0][1];
                } elseif ($answer) {
                    $rest = $plain;
                    $spans = [...partSearchWhen($plain, $hints, new DateTimeImmutable('today')), ...partSearchDateSpans($plain, $hints)];
                    if (!empty($hints['stock_qty'])) {
                        // Wörter für „sofort“ und „auf Lager“ bleiben stehen: an ihnen hängt die Zahl („5 auf Lager“)
                        $spans = array_filter($spans, fn($span) => preg_match('/\d/', substr($plain, $span[0], $span[1])));
                        $spans = [...$spans, ...($numberSkip ??= partSearchNumberSpans($plain, $hints))];
                    }
                    // überschrieben wird mit „#“, nicht mit Leerzeichen: so rückt keine Zahl an ein Wort heran, von dem sie getrennt war
                    foreach ($spans as [$pos, $length]) $rest = substr_replace($rest, str_repeat('#', $length), $pos, $length);
                    if (!empty($hints['stock_qty'])) $stock = partSearchStockQuantity($rest, $hints, $at);
                    elseif (preg_match('/[1-9]\d*/', $rest, $n, PREG_OFFSET_CAPTURE)) [$stock, $at] = [(float)$n[0][0], $n[0][1]];
                }
                // „< 5 Stück auf Lager“, „weniger als 5 Stück“, „0-5 Stück“ nennen nur eine Obergrenze: sicher ist ein Stück
                if ($stock > 1 && $at !== null && partSearchAtMost($text, $at, $hints)) $stock = 1.0;
                return ['available' => true, 'stock' => $stock, 'text' => $text] + ($stock !== null && $at !== null ? ['stock_at' => $at] : []);
            }
        }
        // Alle Wörter für lieferbar waren verneint („nicht mehr auf Lager“): nicht lieferbar
        if ($available && $denied) return ['available' => false, 'stock' => null, 'text' => $text];
    }
    // Menge mit Einheit oder Grenze: „> 10“, „12 szt.“, „4 Stück“ — nur Stückwörter zählen als Einheit,
    // „24h“, „3 Tage“ oder „1 Woche“ sind Zeitangaben und keine Menge
    if (preg_match('/^[<>≥~]?\s*(\d+)\s*\+?\s*(?:(?:st|stk|st(?:ü|ue)ck|szt|pcs|pc|pieces?|x)\.?)?$/iu', $text, $m, PREG_OFFSET_CAPTURE)) {
        $stock = (float)$m[1][0];
        $available = $stock > 0 || str_contains($text, '>');
        // „< 5“: höchstens fünf – sicher ist ein Stück
        if ($stock > 1 && partSearchAtMost($text, $m[1][1], $hints)) $stock = 1.0;
        return ['available' => $available, 'stock' => $stock, 'text' => $text, 'stock_at' => $m[1][1]];
    }
    return ['available' => null, 'stock' => null, 'text' => $text];
}

/**
 * Überliest, was nichts über den Bestand sagt – ein Durchgang für Verfügbarkeit und Staffeln
 *
 * „auf Bestellung“, „available to order“: weder lieferbar noch nicht lieferbar — das Wort wird überlesen (available_unknown),
 * also mit Leerzeichen überschrieben. Die Menge, die daran hängt, ist kein Bestand („12 Stück auf Bestellung“, „Lieferbar ab
 * Werk: 12 Stück“), ebenso die Menge an einem Wort für Ware, die nicht beim Händler liegt (unknown_qty_word: „12 Stück im
 * Zulauf“, „12 Stück ab Werk“) – dieses Wort bleibt stehen, die Menge wird mit „#“ überschrieben.
 * Die Regeln laufen in der Reihenfolge der Hinweisdaten, jede sieht den Text ohne die Stellen der Regeln vor ihr. Verfügbarkeit
 * und Staffeln lesen denselben Durchgang: was die eine überliest, ist auch für die andere keine Menge.
 *
 * @param string $text Text des Portals (partSearchReadable)
 * @param array $hints available_unknown, unknown_qty_word, unknown_qty_before, unknown_qty_after
 * @return array [plain, marked, unknown, aside]: der Text mit den überschriebenen Stellen; derselbe Text, in dem auch die überlesenen
 *               Wörter als „#“ dastehen; die Stellen der überlesenen Aussagen; alle überschriebenen Stellen (Aussagen und Mengen) –
 *               Stellen als [Byte-Stelle, Länge], je Regel höchstens die ersten 50
 */
function partSearchOverread(string $text, array $hints): array {
    $plain = $marked = $text;
    $unknown = $aside = [];
    $ahead = partSearchUnknownAhead($text, $hints);
    foreach (['available_unknown' => true, 'unknown_qty_word' => false] as $field => $overread) {
        foreach ($hints[$field] ?? [] as $hint) {
            foreach (partSearchUnknownSpans($plain, $hint['pattern'], $hints, $ahead) as $i => [$at, $length, $quantities]) {
                if ($overread && $i < 50) $unknown[] = [$at, $length];
                foreach ([...$quantities, ...($overread ? [[$at, $length]] : [])] as [$pos, $size]) {
                    if ($i < 50) $aside[] = [$pos, $size];
                    // Byte für Byte, damit alle Stellen gleich bleiben; Satzzeichen bleiben stehen (an „12 szt.“ endet der Satzteil weiter).
                    // Jeder Text wird aus sich selbst überschrieben: was in $plain schon Leerzeichen ist, bleibt in $marked ein „#“.
                    // Die obere Grenze einer Spanne (range_upper) wird samt ihren Leerzeichen überschrieben: „10 bis 20 Stück“ zählt
                    // danach so viele Wörter wie „10 Stück“ – sonst rückte eine Verneinung oder Bedingung davor außer Reichweite
                    $hash = function (string $in) use ($pos, $size, $hints): string {
                        $part = substr($in, $pos, $size);
                        foreach ($hints['range_upper'] ?? [] as $hint) {
                            $part = @preg_replace_callback('/'.$hint['pattern'].'/iu', fn($m) => str_repeat('#', strlen($m[0])), $part) ?? $part;
                        }
                        return preg_replace('/[A-Za-z0-9\x80-\xff]/', '#', $part);
                    };
                    $marked = substr_replace($marked, $hash($marked), $pos, $size);
                    $plain = substr_replace($plain, $pos === $at && $overread ? str_repeat(' ', $size) : $hash($plain), $pos, $size);
                }
            }
        }
    }
    return [$plain, $marked, $unknown, $aside];
}

/**
 * Stellen, die ein Muster trifft, samt der Menge, die unmittelbar daran hängt
 *
 * „12 Stück auf Bestellung“, „12 Stück im Zulauf“, „Lieferbar ab Werk: 12 Stück“: die Menge gehört zu einer Aussage, die nichts über
 * den Bestand beim Händler sagt, und ist deshalb kein Bestand. Die Muster für die Menge stehen als unknown_qty_before (unmittelbar
 * vor der Stelle, am Ende verankert) und unknown_qty_after (unmittelbar dahinter, am Anfang verankert) in part_search_hints_lxcars,
 * die Menge selbst in der Gruppe q; fehlen sie (ältere Hinweisdaten), bleibt es bei den Stellen selbst. Gesucht wird nur in den
 * 64 Bytes davor und dahinter und nie über die Nachbarstelle hinaus.
 *
 * Eine Regel unknown_qty_before mit dem Wert alone gilt nur, wenn an der Stelle sonst keine Menge hängt – weder davor (Regeln ohne
 * diesen Wert) noch dahinter. Sie darf deshalb lockerer sein und vor der Menge fast jedes Wort zulassen („Zusätzlich 12 Stück im
 * Zulauf“, „Kolejne 20 szt. w drodze“), ohne einer Menge dahinter den Bestand davor wegzunehmen („Hamburg 5 Stück Zulauf 10 Stück“).
 *
 * @param string $text Text des Portals
 * @param string $pattern Muster einer Regel available_unknown oder unknown_qty_word
 * @param array $hints unknown_qty_before, unknown_qty_after
 * @param string|null $ahead derselbe Text ohne die Wörter aller überlesenen Aussagen (partSearchUnknownAhead): in ihm wird die Menge
 *                           hinter der Stelle gesucht, damit ein Lieferwort einer anderen überlesenen Aussage nicht als Lieferwort an der
 *                           Menge zählt („Auf Bestellung: 40 Stk. Lieferbar ab Werk“)
 * @return array Liste von [Byte-Stelle, Länge, Mengen als Liste von [Byte-Stelle, Länge]], aufsteigend
 */
function partSearchUnknownSpans(string $text, string $pattern, array $hints, ?string $ahead = null): array {
    if (!@preg_match_all('/'.$pattern.'/iu', $text, $found, PREG_OFFSET_CAPTURE)) return [];
    $spans = [];
    $last = 0;
    foreach ($found[0] as $i => [$word, $at]) {
        $end = $at + strlen($word);
        $quantities = [];
        if ($word !== '') {
            $from = max($last, $at - 64);
            while ($from < $at && (ord($text[$from]) & 0xC0) === 0x80) $from++;
            // die Menge vor der Stelle; $alone: die Regeln, die nur gelten, wenn an der Stelle sonst keine Menge hängt (Wert alone)
            $before = function (bool $alone) use ($hints, $text, $from, $at, $last): ?array {
                foreach ($hints['unknown_qty_before'] ?? [] as $hint) {
                    if ((($hint['value'] ?? '') === 'alone') !== $alone) continue;
                    if (!@preg_match('/'.$hint['pattern'].'/iu', substr($text, $from, $at - $from), $m, PREG_OFFSET_CAPTURE) || ($m['q'][1] ?? -1) < 0) continue;
                    // beginnt der Treffer am Rand des Ausschnitts, ist nicht zu sehen, was vor ihm steht
                    return $m[0][1] > 0 || $from === $last ? [$from + $m['q'][1], strlen($m['q'][0])] : null;
                }
                return null;
            };
            if ($quantity = $before(false)) $quantities[] = $quantity;
            $until = $found[0][$i + 1][1] ?? strlen($text);
            $tail = mb_strcut($ahead ?? $text, $end, min(64, $until - $end));
            foreach ($hints['unknown_qty_after'] ?? [] as $hint) {
                if (!@preg_match('/'.$hint['pattern'].'/iu', $tail, $m, PREG_OFFSET_CAPTURE) || ($m['q'][1] ?? -1) < 0) continue;
                if (strlen($m[0][0]) < strlen($tail) || $end + strlen($tail) === $until) {
                    $quantities[] = [$end + $m['q'][1], strlen($m['q'][0])];
                    $end += strlen($m[0][0]);
                }
                break;
            }
            // „Zusätzlich 12 Stück im Zulauf“: hängt an der Stelle sonst keine Menge, darf vor der Menge auch ein anderes Wort stehen
            if (!$quantities && ($quantity = $before(true))) $quantities[] = $quantity;
        }
        $spans[] = [$at, strlen($word), $quantities];
        $last = $end;
    }
    return $spans;
}

/**
 * Der Text ohne die Wörter aller überlesenen Aussagen (available_unknown): mit „#“ überschrieben, alle Stellen bleiben gleich
 *
 * Die Regeln laufen nacheinander. Sucht die erste hinter ihrer Stelle nach einer Menge, steht das Lieferwort einer späteren Aussage
 * noch da: in „Auf Bestellung: 40 Stk. Lieferbar ab Werk“ hinge an den 40 Stück scheinbar ein „lieferbar“. Dieser Text zeigt vorab,
 * was am Ende überlesen wird.
 *
 * @param string $text Text des Portals
 * @param array $hints available_unknown
 * @return string
 */
function partSearchUnknownAhead(string $text, array $hints): string {
    $plain = $ahead = $text;
    foreach ($hints['available_unknown'] ?? [] as $hint) {
        // wie beim Überlesen selbst sieht jede Regel den Text ohne die Fundstellen der Regeln vor ihr
        if (!@preg_match_all('/'.$hint['pattern'].'/iu', $plain, $found, PREG_OFFSET_CAPTURE)) continue;
        foreach (array_slice($found[0], 0, 50) as [$word, $at]) {
            $plain = substr_replace($plain, str_repeat(' ', strlen($word)), $at, strlen($word));
            // in der Vorausschau steht „#“: die fremde Aussage ist weder Leerraum noch Wort, über sie hinweg hängt nichts zusammen
            $ahead = substr_replace($ahead, str_repeat('#', strlen($word)), $at, strlen($word));
        }
    }
    return $ahead;
}

/**
 * Stellen im Text, an denen eine Zahl keine Menge ist: Uhrzeit, Preis, Prozent, Maß, Version, Datum mit Schrägstrich,
 * Artikel-, EAN- und lange Nummern
 *
 * Die Muster sind die stock_skip aus part_search_hints_lxcars; fehlen sie (ältere Hinweisdaten), ist die Liste leer.
 *
 * @param string $text Text des Portals
 * @param array $hints Erkennungsmuster
 * @return array Liste von [Stelle, Länge]
 */
function partSearchNumberSpans(string $text, array $hints): array {
    $spans = [];
    foreach ($hints['stock_skip'] ?? [] as $hint) {
        if (!@preg_match_all('/'.$hint['pattern'].'/iu', $text, $matches, PREG_OFFSET_CAPTURE)) continue;
        foreach (array_slice($matches[0], 0, 50) as [$found, $pos]) $spans[] = [$pos, strlen($found)];
    }
    return $spans;
}

/** Liegt die Byte-Stelle in einer der Stellen aus partSearchNumberSpans()? */
function partSearchInSpans(int $pos, array $spans): bool {
    foreach ($spans as [$from, $length]) if ($pos >= $from && $pos < $from + $length) return true;
    return false;
}

/**
 * Liest die erste Zahl, die eine Menge sein kann („5 auf Lager“, „Lagernd (5)“, „Noch 3“, „4 Stück“)
 *
 * Eine nackte Zahl zählt nur unmittelbar am Wort für vorhanden, mit Stückwort oder hinter einem Mengenwort; die Muster
 * sind die stock_qty (Gruppe q). Zahlen, die keine Menge sein können, müssen vorher mit Leerzeichen überschrieben sein.
 *
 * @param string $text Text des Portals, Nicht-Mengen schon unkenntlich gemacht
 * @param array $hints Erkennungsmuster
 * @param int|null $at nimmt die Byte-Stelle der Zahl auf (null, wenn keine Zahl eine Menge ist)
 * @return float|null Menge über 0; null, wenn keine Zahl eine Menge ist
 */
function partSearchStockQuantity(string $text, array $hints, ?int &$at = null): ?float {
    $best = null;
    foreach ($hints['stock_qty'] ?? [] as $hint) {
        if (!@preg_match_all('/'.$hint['pattern'].'/iu', $text, $matches, PREG_SET_ORDER | PREG_OFFSET_CAPTURE)) continue;
        foreach (array_slice($matches, 0, 50) as $m) {
            if (!isset($m['q']) || $m['q'][1] < 0) continue;
            // „1.200“ sind tausendzweihundert, kein Dezimalbruch
            $quantity = (float)str_replace('.', '', $m['q'][0]);
            if ($quantity > 0 && ($best === null || $m['q'][1] < $best[0])) $best = [$m['q'][1], $quantity];
        }
    }
    $at = $best[0] ?? null;
    return $best[1] ?? null;
}

/**
 * Nennt die Zahl an der Stelle nur eine Obergrenze („< 5 Stück“, „weniger als 5 Stück“, „0-5 Stück“)?
 *
 * Dann ist nur ein Stück sicher: die Menge zählt als 1 – sonst reichte „weniger als 5 Stück“ für vier. Die Muster stehen als
 * qty_at_most in part_search_hints_lxcars und sind am Ende verankert: geprüft wird der Text unmittelbar vor der Zahl (höchstens
 * 40 Bytes). Fehlen sie (ältere Hinweisdaten), gilt die Zahl wie zuvor.
 *
 * @param string $text Text des Portals
 * @param int $pos Byte-Stelle der Zahl
 * @param array $hints qty_at_most
 * @return bool
 */
function partSearchAtMost(string $text, int $pos, array $hints): bool {
    if (empty($hints['qty_at_most']) || $pos <= 0) return false;
    // ein angeschnittenes Zeichen am Anfang des Ausschnitts fällt weg
    $before = preg_replace('/^[\x80-\xBF]+/', '', substr($text, max(0, $pos - 40), min(40, $pos)));
    foreach ($hints['qty_at_most'] as $hint) {
        if (@preg_match('/'.$hint['pattern'].'/iu', $before)) return true;
    }
    return false;
}

/**
 * Stehen unmittelbar vor der Stelle abschwächende Wörter („fast“, „almost“, „nearly“)?
 *
 * „Fast ausverkauft“ heißt: noch zu haben. Die Muster stehen als available_no_softener in part_search_hints_lxcars.
 * Das Wort muss eines der letzten zwei Wörter vor der Stelle im selben Satzteil sein und ohne Satzzeichen daran hängen
 * („Soon: out of stock“, „Fast (ausverkauft)“ schwächen nichts ab); steht ein „immer“/„always“ dazwischen
 * („Almost always sold out“), gilt es nicht.
 *
 * @param string $text Text des Portals
 * @param int $pos Byte-Stelle des Wortes für nicht lieferbar
 * @param array $hints Erkennungsmuster
 * @return bool
 */
function partSearchSoftened(string $text, int $pos, array $hints): bool {
    if (empty($hints['available_no_softener'])) return false;
    $start = partSearchClauseStart($text, $pos, $hints);
    if ($pos <= $start) return false;
    $before = substr($text, $start, $pos - $start);
    // zwischen dem letzten Wort und der Stelle steht nur Leerraum: kein Doppelpunkt, keine Klammer, kein Strich
    if (!preg_match('/\s$/', $before)) return false;
    $words = preg_split('/\s+/u', trim($before), -1, PREG_SPLIT_NO_EMPTY) ?: [];
    $soft = function (string $word) use ($hints): bool {
        // eine öffnende Klammer oder ein Anführungszeichen vor dem Wort stört nicht: „(fast ausverkauft)“
        $word = ltrim($word, '(["\'„“‚‘»«');
        foreach ($hints['available_no_softener'] as $hint) if (@preg_match('/^(?:'.$hint['pattern'].')$/iu', $word)) return true;
        return false;
    };
    $count = count($words);
    if ($count >= 1 && $soft($words[$count - 1])) return true;
    // „fast schon ausverkauft“: ein Wort dazwischen, aber nie „immer“/„always“ („Almost always sold out“) und nie „as“
    // („as soon as“ ist eine Bedingung, kein „bald“)
    return $count >= 2 && $soft($words[$count - 2]) && preg_match('/^\p{L}+$/u', $words[$count - 1])
        && !preg_match('/^(immer|always|stets|st(ä|ae)ndig|zawsze|as)$/iu', $words[$count - 1]);
}

/**
 * Steht hinter der Stelle „bis“ mit einem Tag, der schon vorbei ist („lieferbar bis 20.12.“)?
 *
 * Das Wort steht als available_until in part_search_hints_lxcars (Muster mit ^), der Tag zählt wie in partSearchWhen():
 * ein Tag in der Vergangenheit ist keiner. Ein Tag von heute an ist ein Ende in der Zukunft: das Teil ist noch lieferbar.
 *
 * @param string $text Text des Portals
 * @param int $end Byte-Stelle hinter dem Wort für lieferbar
 * @param array $hints Erkennungsmuster
 * @return bool
 */
function partSearchEndedBefore(string $text, int $end, array $hints): bool {
    $tail = mb_strcut($text, $end, 60);
    foreach ($hints['available_until'] ?? [] as $hint) {
        if (!@preg_match('/'.$hint['pattern'].'/iu', $tail, $lead)) continue;
        $from = strlen($lead[0]);
        foreach (partSearchDateSpans($tail, $hints) as [$pos]) {
            if ($pos !== $from) continue;
            foreach (partSearchWhen($tail, $hints, new DateTimeImmutable('today')) as $when) if ($when[0] === $pos) return false;
            return true;
        }
    }
    return false;
}

/**
 * Alle Stellen im Text, die wie ein Datum aussehen — auch ein Tag in der Vergangenheit oder ohne Jahr („am 01.12.“)
 *
 * Ein Datum ist nie eine Menge. Die Muster sind die when_date aus part_search_hints_lxcars, dazu die Angaben aus
 * when_week, when_month, when_quarter und when_relative (siehe partSearchWhen()).
 *
 * @return array Liste von [Stelle, Länge]
 */
function partSearchDateSpans(string $text, array $hints): array {
    $spans = [];
    foreach ($hints['when_date'] ?? [] as $hint) {
        if (!@preg_match_all('/'.$hint['pattern'].'/iu', $text, $matches, PREG_OFFSET_CAPTURE)) continue;
        foreach (array_slice($matches[0], 0, 50) as [$found, $pos]) $spans[] = [$pos, strlen($found)];
    }
    // Kalenderwoche, Monat, Quartal, Relatives: auch vergangene Angaben
    foreach (partSearchWhenFields($text, $hints, new DateTimeImmutable('today'), true) as [$pos, $length, , $field]) {
        if (in_array($field, ['when_week', 'when_month', 'when_quarter', 'when_relative'], true)) $spans[] = [$pos, $length];
    }
    return $spans;
}

/**
 * Folgt auf die Stelle eine Lieferbeschränkung („nach Österreich“, „an Packstationen“, „to Switzerland“)?
 *
 * Die Muster stehen als restriction in part_search_hints_lxcars und beginnen mit ^: Verhältniswort und Ziel
 * oder Versandart. Eine Beschränkung des Versands sagt nichts darüber, ob die Ware da ist.
 *
 * @param string $text Text des Portals
 * @param int $end Byte-Stelle hinter dem erkannten Wort
 * @param array $hints Erkennungsmuster
 * @return bool
 */
function partSearchRestricted(string $text, int $end, array $hints): bool {
    $tail = mb_strcut($text, $end, 80);
    foreach ($hints['restriction'] ?? [] as $hint) {
        if (@preg_match('/'.$hint['pattern'].'/iu', $tail)) return true;
    }
    return false;
}

/** Nennt der Text eine Menge über 0 („10 Stück“, „Bestand: 3“)? Die Muster sind die für lieferbar, die eine Zahl treffen */
function partSearchPositiveQuantity(string $text, array $hints): bool {
    foreach ($hints['available_yes'] ?? [] as $hint) {
        if (!@preg_match_all('/'.$hint['pattern'].'/iu', $text, $matches)) continue;
        foreach (array_slice($matches[0], 0, 50) as $found) if (preg_match('/[1-9]/', $found)) return true;
    }
    return false;
}

/**
 * Wo beginnt der Satzteil, in dem die Stelle steht?
 *
 * Ein Satzteil endet an den Zeichen aus clause_end in part_search_hints_lxcars (Punkt, Komma, Semikolon, !, ?,
 * senkrechter Strich, Gedankenstrich, „ - “). Zeilenwechsel sind schon vor dem Lesen zu Leerzeichen geworden.
 *
 * @param string $text Text des Portals
 * @param int $pos Byte-Stelle
 * @param array $hints Erkennungsmuster
 * @return int Byte-Stelle des Anfangs
 */
function partSearchClauseStart(string $text, int $pos, array $hints): int {
    $from = max(0, $pos - 200);
    $before = preg_replace('/^[\x80-\xBF]+/', '', substr($text, $from, $pos - $from));
    $start = $pos - strlen($before);
    $last = 0;
    foreach ($hints['clause_end'] ?? [] as $hint) {
        if (!@preg_match_all('/'.$hint['pattern'].'/iu', $before, $found, PREG_OFFSET_CAPTURE)) continue;
        foreach ($found[0] as [$sign, $offset]) $last = max($last, $offset + strlen($sign));
    }
    return $start + $last;
}

/**
 * Ist die Stelle verneint, und in welchem Satzteil steht sie?
 *
 * Die Verneinung (Feld negation) steht im selben Satzteil, höchstens vier Wörter vor der Stelle:
 * „Kein Artikel auf Lager“, „nicht bei uns auf Lager“, „isn't in stock“. Eine Verneinung, die an einem
 * anderen Hauptwort hängt („kein Versand am Wochenende, Ware auf Lager“), liegt im anderen Satzteil.
 * Die obere Grenze einer Spanne (Feld range_upper) zählt dabei nicht mit: „10 bis 20 Stück“ zählt wie „10 Stück“.
 *
 * @param string $text Text des Portals
 * @param int $pos Byte-Stelle, an der das Wort für lieferbar bzw. sofort steht
 * @param array $hints Erkennungsmuster
 * @return array [verneint, Anfang des Satzteils]
 */
function partSearchNegation(string $text, int $pos, array $hints): array {
    $start = partSearchClauseStart($text, $pos, $hints);
    if ($pos <= $start || empty($hints['negation'])) return [false, $start];
    $before = substr($text, $start, $pos - $start);
    // „Keine 10 bis 20 Stück auf Lager“: die obere Grenze einer Spanne zählt nicht als Wort – sonst stünde die Verneinung weiter weg
    // als bei „Keine 10 Stück auf Lager“
    foreach ($hints['range_upper'] ?? [] as $hint) $before = @preg_replace('/'.$hint['pattern'].'/iu', '', $before) ?? $before;
    $words = preg_split('/\s+/u', trim($before), -1, PREG_SPLIT_NO_EMPTY) ?: [];
    $tail = implode(' ', array_slice($words, -4));
    foreach ($hints['negation'] as $hint) {
        if (@preg_match('/'.$hint['pattern'].'/iu', $tail)) return [true, $start];
    }
    return [false, $start];
}

/** Steht vor der Stelle eine Verneinung („nicht mehr“, „kein“, „not currently“)? Siehe partSearchNegation() */
function partSearchNegated(string $text, int $pos, array $hints): bool {
    return partSearchNegation($text, $pos, $hints)[0];
}

/**
 * Findet Zeitangaben in einem Verfügbarkeits- oder Liefertext
 *
 * Die Muster stehen in part_search_hints_lxcars: when_date (Datum, Gruppen d, m, y;
 * bei Monatsnamen steht der Monat im Wert), when_span („in 6 Tagen“, „2-3 Werktage“:
 * Gruppen n, m, w; der Wert ist die Zahl der Tage je Einheit), when_weekday (Wert =
 * Wochentag 1–7), when_hours („24 hours“, „2 Std.“: Gruppen n, m) und when (Wörter wie
 * „morgen“, Wert = Tage). Dazu vier Felder, die ein Datum liefern:
 *  - when_week: Kalenderwoche („KW 3“, „3. KW“, „week 3“, „tydzień 3“; Gruppen w, optional m für „KW 3-5“,
 *    y oder y2 für das Jahr). ISO-Wochen; mit „ab“/„from“/„od“ (when_from) davor der Montag, sonst der Freitag.
 *    Ohne Jahr gilt die nächste Woche, deren Freitag nicht länger als 60 Tage zurückliegt (eine vergangene
 *    Woche ist keine Angabe, eine Woche 53 nur in Jahren, die sie haben).
 *  - when_month: Monat ohne Tag, Wert = Monat (mit „?“ dahinter, wenn das Wort auch etwas anderes heißt:
 *    „may“, „march“ zählen nur mit Verhältniswort (when_month_prep), Zusatz oder Jahr); Gruppen start („Anfang“ → 10.),
 *    mid („Mitte“ → 20.), end (letzter Tag, auch mit „ab“), y. Sonst „ab“ → 1., alles andere → letzter Tag des Monats.
 *  - when_quarter: Quartal („Q1 2027“, „1. Quartal“; Gruppen q, y): letzter Tag, mit „ab“ der erste.
 *  - when_relative: Wert week_next, week_this oder month_next („nächste Woche“, „Ende der Woche“, „next month“;
 *    Gruppen start, mid, end, wd = Wochentag): Freitag der Woche (Anfang oder „ab“ → Montag, Mitte → Mittwoch,
 *    Ende → Freitag auch mit „ab“, ein genannter Wochentag zählt), letzter Tag des Monats (Anfang oder „ab“ → erster); diese Woche nie vor heute.
 * Ein Tag in der Vergangenheit ist bei allen keine Angabe. Überschneiden sich zwei
 * Angaben, gilt die zuerst gefundene — in dieser Reihenfolge der Felder und der Muster.
 * Keine Angabe sind: ein Tag in der Vergangenheit, was when_skip_before/when_skip_after als etwas anderes
 * kennzeichnen („seit 12.12.“, „3 days ago“, „gültig bis Ende Januar“) und Uhrzeiten (when_hours_skip_before: „bis 14h“, „8–17 h“).
 * Je Feld werden höchstens 50 Treffer gelesen.
 *
 * @param string $text Text des Portals
 * @param array $hints Erkennungsmuster
 * @param DateTimeImmutable $today Bezugstag
 * @return array der Reihe nach im Text: [Stelle, Länge, Angabe], Angabe = days oder date, workdays
 */
function partSearchWhen(string $text, array $hints, DateTimeImmutable $today): array {
    return array_map(fn($f) => array_slice($f, 0, 3), partSearchWhenFields($text, $hints, $today));
}

/**
 * Wie partSearchWhen(), mit dem Feld als viertem Wert; mit $withPast zählen auch vergangene Tage der Felder
 * für Kalenderwoche, Monat, Quartal und Relatives (für partSearchDateSpans())
 *
 * @return array Liste von [Stelle, Länge, Angabe, Feld]
 */
function partSearchWhenFields(string $text, array $hints, DateTimeImmutable $today, bool $withPast = false): array {
    $found = [];
    $skipped = [];
    $group = fn(array $m, string $name) => isset($m[$name]) && $m[$name][1] >= 0 ? $m[$name][0] : '';
    // Zeitangaben, die etwas anderes meinen („seit 12.12.“, „gültig bis 31.12.“, „vor 2 Wochen“, „3 days ago“,
    // „bis 14h“): sie zählen nicht, belegen ihre Stelle aber, damit kein anderes Muster sie neu liest
    $ignored = function (string $field, int $pos, int $length) use ($hints, $text): bool {
        $before = preg_replace('/^[\x80-\xBF]+/', '', substr($text, max(0, $pos - 80), min(80, $pos)));
        $after = mb_strcut($text, $pos + $length, 40);
        $tests = array_merge([['when_skip_before', $before], ['when_skip_after', $after]], $field === 'when_hours' ? [['when_hours_skip_before', $before]] : []);
        foreach ($tests as [$list, $in]) {
            foreach ($hints[$list] ?? [] as $hint) if (@preg_match('/'.$hint['pattern'].'/iu', $in)) return true;
        }
        return false;
    };
    $each = function (string $field, callable $read) use ($hints, $text, &$found, &$skipped, $ignored) {
        $count = 0;
        foreach ($hints[$field] ?? [] as $hint) {
            if (!@preg_match_all('/'.$hint['pattern'].'/iu', $text, $matches, PREG_SET_ORDER | PREG_OFFSET_CAPTURE)) continue;
            foreach ($matches as $m) {
                // höchstens 50 Treffer je Feld: ein langer Text mit Wiederholungen bleibt schnell
                if (++$count > 50) return;
                [$pos, $length] = [$m[0][1], strlen($m[0][0])];
                if (array_filter([...$found, ...$skipped], fn($f) => $pos < $f[0] + $f[1] && $f[0] < $pos + $length)) continue;
                $when = $read($m, (string)$hint['value']);
                if ($when === null) continue;
                if ($ignored($field, $pos, $length)) {
                    $skipped[] = [$pos, $length];
                    continue;
                }
                $found[] = [$pos, $length, $when, $field];
            }
        }
    };
    $each('when_date', function ($m, $value) use ($group, $today) {
        $day = (int)$group($m, 'd');
        $month = (int)($value !== '' ? $value : $group($m, 'm'));
        $year = $group($m, 'y');
        $number = $year === '' ? (int)$today->format('Y') : ((int)$year < 100 ? 2000 + (int)$year : (int)$year);
        if (!checkdate($month, $day, $number)) return null;
        $date = $today->setDate($number, $month, $day);
        // Ohne Jahr: liegt der Tag deutlich zurück, ist das nächste Jahr gemeint
        if ($year === '' && $date < $today->modify('-60 days')) $date = $date->modify('+1 year');
        // Ein Tag in der Vergangenheit („ausverkauft seit 12.12.“) ist keine Lieferzeit
        return $date < $today ? null : ['date' => $date->format('Y-m-d')];
    });
    // Kalenderwoche, Monat, Quartal und Relatives: ein Zeitraum, aus dem ein Tag gewählt wird
    $day = $today->setTime(0, 0);
    $isFrom = function (int $pos) use ($hints, $text): bool {
        $before = preg_replace('/^[\x80-\xBF]+/', '', substr($text, max(0, $pos - 30), min(30, $pos)));
        foreach ($hints['when_from'] ?? [] as $hint) if (@preg_match('/'.$hint['pattern'].'/iu', $before)) return true;
        return false;
    };
    // $span(Jahr) liefert [Anfang, Ende] des Zeitraums oder null; ohne Jahr gilt das erste Jahr, dessen Ende nicht länger
    // als 60 Tage zurückliegt (wie bei einem Datum ohne Jahr); $pick wählt den Tag
    $resolve = function (callable $span, int $baseYear, ?int $year, callable $pick) use ($day, $withPast): ?array {
        $range = null;
        if ($year !== null) $range = $span($year);
        else {
            for ($y = $baseYear; $y <= $baseYear + 7 && !$range; $y++) {
                $candidate = $span($y);
                if ($candidate && $candidate[1] >= $day->modify('-60 days')) $range = $candidate;
            }
        }
        if (!$range) return null;
        $date = $pick($range);
        return $date < $day && !$withPast ? null : ['date' => $date->format('Y-m-d')];
    };
    $yearOf = function (array $m) use ($group): ?int {
        $year = $group($m, 'y') ?: $group($m, 'y2');
        return $year === '' ? null : ((int)$year < 100 ? 2000 + (int)$year : (int)$year);
    };
    $each('when_week', function ($m) use ($group, $isFrom, $resolve, $yearOf, $day) {
        $week = (int)($group($m, 'w') ?: $group($m, 'w2'));
        $other = $group($m, 'm') !== '' ? (int)$group($m, 'm') : $week;
        if ($week < 1 || $week > 53 || $other < 1 || $other > 53) return null;
        $from = $isFrom($m[0][1]);
        $number = $from ? min($week, $other) : max($week, $other);
        $span = function (int $y) use ($day, $number): ?array {
            $monday = $day->setISODate($y, $number, 1);
            // eine Woche 53 gibt es nicht in jedem Jahr
            return (int)$monday->format('o') === $y && (int)$monday->format('W') === $number ? [$monday, $monday->modify('+4 days')] : null;
        };
        return $resolve($span, (int)$day->format('o'), $yearOf($m), fn($r) => $from ? $r[0] : $r[1]);
    });
    $each('when_month', function ($m, $value) use ($group, $isFrom, $resolve, $yearOf, $day, $hints, $text) {
        $month = (int)$value;
        $year = $yearOf($m);
        [$start, $mid, $end] = [$group($m, 'start') !== '', $group($m, 'mid') !== '', $group($m, 'end') !== ''];
        if (str_ends_with($value, '?') && $year === null && !$start && !$mid && !$end) {
            // „may“, „march“: nur mit Verhältniswort davor („in May“, „from May“)
            $before = preg_replace('/^[\x80-\xBF]+/', '', substr($text, max(0, $m[0][1] - 20), min(20, $m[0][1])));
            $prepared = false;
            foreach ($hints['when_month_prep'] ?? [] as $hint) if (@preg_match('/'.$hint['pattern'].'/iu', $before)) $prepared = true;
            if (!$prepared) return null;
        }
        $from = $isFrom($m[0][1]);
        $span = function (int $y) use ($month, $day): ?array {
            $first = $day->setDate($y, $month, 1);
            return [$first, $first->modify('last day of this month')];
        };
        return $resolve($span, (int)$day->format('Y'), $year, fn($r) => $end ? $r[1] : ($start ? $r[0]->modify('+9 days') : ($mid ? $r[0]->modify('+19 days') : ($from ? $r[0] : $r[1]))));
    });
    $each('when_quarter', function ($m) use ($group, $isFrom, $resolve, $yearOf, $day) {
        $quarter = (int)$group($m, 'q');
        if ($quarter < 1 || $quarter > 4) return null;
        $from = $isFrom($m[0][1]);
        $span = function (int $y) use ($quarter, $day): array {
            $first = $day->setDate($y, $quarter * 3 - 2, 1);
            return [$first, $first->modify('+2 months')->modify('last day of this month')];
        };
        return $resolve($span, (int)$day->format('Y'), $yearOf($m), fn($r) => $from ? $r[0] : $r[1]);
    });
    $each('when_relative', function ($m, $value) use ($group, $isFrom, $resolve, $day, $hints) {
        $from = $isFrom($m[0][1]);
        [$start, $mid, $end] = [$group($m, 'start') !== '', $group($m, 'mid') !== '', $group($m, 'end') !== ''];
        $weekday = 0;
        $named = $group($m, 'wd') ?: $group($m, 'wd2');
        if ($named !== '') {
            foreach ($hints['when_weekday'] ?? [] as $hint) if (@preg_match('/'.$hint['pattern'].'/iu', $named)) $weekday = (int)$hint['value'];
        }
        if ($value === 'month_next') {
            $first = $day->modify('first day of next month');
            $span = fn() => [$first, $first->modify('last day of this month')];
            // „Anfang nächsten Monats“ wie „Anfang Januar“ der 10., „Mitte“ der 20. — auch mit „ab“ davor; nur „ab nächstem Monat“ ist der erste Tag
            $pick = fn($r) => $end ? $r[1] : ($start ? $r[0]->modify('+9 days') : ($mid ? $r[0]->modify('+19 days') : ($from ? $r[0] : $r[1])));
            return $resolve($span, 0, 0, $pick);
        }
        $monday = $day->modify('monday this week');
        if ($value === 'week_next') $monday = $monday->modify('+7 days');
        elseif ($value !== 'week_this') return null;
        // Am Samstag oder Sonntag ist diese Woche vorbei, gemeint ist die folgende („Ende der Woche“, „diese Woche“, „Anfang der Woche“) —
        // außer es ist ein Wochentag genannt, der noch nicht vorbei ist („diese Woche Samstag“ am Samstag)
        elseif ((int)$day->format('N') >= 6 && $weekday < (int)$day->format('N')) $monday = $monday->modify('+7 days');
        $span = fn() => [$monday, $monday->modify('+4 days')];
        // „Anfang“ ist der Dienstag, „Mitte“ der Mittwoch — auch mit „ab“ davor; nur „ab nächster Woche“ ist der Montag
        $pick = fn($r) => $weekday ? $r[0]->modify('+'.($weekday - 1).' days') : ($end ? $r[1] : ($start ? $r[0]->modify('+1 days') : ($mid ? $r[0]->modify('+2 days') : ($from ? $r[0] : $r[1]))));
        $found = $resolve($span, 0, 0, $pick);
        if ($found !== null || $value !== 'week_this') return $found;
        // diese Woche, der Tag ist schon vorbei: „Anfang der Woche“ und „Mitte der Woche“ meinen dann die folgende Woche;
        // ein genannter Wochentag („Montag dieser Woche“) oder „ab dieser Woche“ heißt „heute“
        if (!$weekday && ($start || $mid)) return ['date' => $pick([$monday->modify('+7 days'), $monday->modify('+11 days')])->format('Y-m-d')];
        return ['date' => $day->format('Y-m-d')];
    });
    $each('when_span', function ($m, $value) use ($group) {
        // „2-3 Werktage“: die längere Frist zählt
        $days = max((int)$group($m, 'n'), (int)$group($m, 'm')) * max(1, (int)$value);
        return $days > 400 ? null : ['days' => $days] + ($group($m, 'w') !== '' ? ['workdays' => true] : []);
    });
    $each('when_weekday', function ($m, $value) use ($today) {
        $days = ((int)$value - (int)$today->format('N') + 7) % 7 ?: 7;
        return ['date' => $today->modify("+{$days} days")->format('Y-m-d')];
    });
    $each('when_hours', function ($m, $value) use ($group) {
        // „24 hours“, „48 Std.“: bis 24 Stunden ist es morgen, sonst wird auf Tage aufgerundet
        $hours = max((int)$group($m, 'n'), (int)$group($m, 'm'));
        // „8–17 h“ sind Uhrzeiten (Öffnungszeiten), keine Frist: eine Spanne bis 24 ab 7 — „24-48 h“, „2-3 Std.“ bleiben
        if ($group($m, 'm') !== '' && (int)$group($m, 'n') >= 7 && (int)$group($m, 'n') < $hours && $hours <= 24) return null;
        return $hours < 1 || $hours > 9600 ? null : ['days' => max(1, (int)ceil($hours / 24))];
    });
    $each('when', fn($m, $value) => ['days' => (int)$value]);
    usort($found, fn($a, $b) => $a[0] <=> $b[0]);
    return $found;
}

/**
 * Meint ein Wiederkehrwort die Ware?
 *
 * Starke Wörter („Nachschub“, „wieder verfügbar“, „back in stock“) ja. Ein schwaches Wort (when_restock_weak:
 * „erwartet“, „expected“) nur, wenn vor ihm im Satzteil nichts anderes steht als Füllwörter und Wörter für die Ware
 * (when_restock_subject): „erwartet ab 15.01.“ und „Ware wird erwartet“ ja, „Preisaktion erwartet“ nein.
 *
 * @param string $word das gefundene Wort
 * @param string $before Satzteil vor dem Wort
 * @param array $hints Erkennungsmuster
 * @return bool
 */
function partSearchRestockAboutGoods(string $word, string $before, array $hints): bool {
    $weak = false;
    foreach ($hints['when_restock_weak'] ?? [] as $hint) if (@preg_match('/^(?:'.$hint['pattern'].')$/iu', $word)) $weak = true;
    if (!$weak) return true;
    foreach ($hints['when_restock_subject'] ?? [] as $hint) $before = @preg_replace('/'.$hint['pattern'].'/iu', ' ', $before) ?? $before;
    return !preg_match('/[\p{L}\d]/u', $before);
}

/**
 * Verfügbarkeit in Staffeln: wann wie viele Stück zu haben sind
 *
 * „Verfügbare Ware in Ihrer Filiale 1 Stück für Morgen >10 Stück in 6 Tagen 2 Stück“
 * → [{days: 0, qty: 1}, {days: 1, qty: 10, more: true}, {days: 6, qty: 2}]
 *
 * Angaben aus dem Text zur Verfügbarkeit sagen, wann der Lieferant die Ware hat;
 * der Weg in die Werkstatt kommt dazu. Ein Liefertext („2-3 Werktage“) nennt
 * dagegen schon die Ankunft beim Kunden (firm) und gilt für die Lagerware —
 * es sei denn, er spricht nur vom Versand („versandfertig in 2 Tagen“).
 * Den Tag der Ankunft rechnet die Datenbank aus (part_search_arrivals_lxcars).
 *
 * @param array $availability Ergebnis von partSearchAvailability(): available, stock, text und, wenn der Bestand aus dem Text
 *                            kommt, stock_at
 * @param string $delivery Liefertext des Portals
 * @param array $hints when, when_span, when_date, when_weekday, when_dispatch, when_arrival, when_delivery_word, tier_qty,
 *                     tier_qty_bare und tier_gap_prep (Zahlen ohne Stückwort), when_after_negation, when_restock_weak, when_restock_subject,
 *                     when_delivery_stop, when_stop_aside, available_unknown, unknown_qty_word, unknown_qty_before, unknown_qty_after,
 *                     range_upper, qty_at_most, tier_source (eigenes Lager oder weitere Ware vor einer Zeitangabe ohne Menge)
 * @param DateTimeImmutable|null $today Bezugstag (Vorgabe: heute)
 * @param bool $deliveryOnly true: bei „nicht lieferbar“ zählen nur Zeitangaben, die mit einem Lieferwort im selben
 *                           Satzteil stehen („lieferbar in 5 Tagen“, „Lieferzeit 3 Tage“, „ships in 5 days“) — sonst
 *                           ist es keine Lieferaussage („sold out, restock in 2 weeks“); bei „nicht lieferbar“ und bei
 *                           unbekannt zählt keine Zeitangabe neben einem Wort für das Ende der Lieferung (when_delivery_stop) –
 *                           bei unbekannt nur, wenn das Wort nicht in einer Nebenangabe steht (when_stop_aside)
 * @return array Staffeln: days oder date, workdays, firm, qty, more (mehr als qty: reicht für jede Menge); eine Menge 0 streicht
 *               die Staffel, zu der sie gehört; eine Obergrenze („< 5 Stück“) zählt als 1 Stück
 */
function partSearchTiers(array $availability, string $delivery, array $hints, ?DateTimeImmutable $today = null, bool $deliveryOnly = false): array {
    $today ??= new DateTimeImmutable('today');
    $text = (string)$availability['text'];
    $delivery = partSearchReadable($delivery);
    $times = $text === '' ? [] : partSearchWhen($text, $hints, $today);
    // $unknown – „Auf Lager: keine Angabe“, „auf Bestellung“: das Wort für sofort steht in einer Aussage, die nichts über den Bestand sagt;
    // $aside – dazu die Mengen in einer überlesenen Aussage und an einem Wort für Ware, die noch nicht da ist (unknown_qty_word)
    [, , $unknown, $aside] = $times ? partSearchOverread($text, $hints) : [$text, $text, [], []];
    // Für das Sofort-Wort zählt auch die Stelle, die eine Regel nur am unveränderten Text findet: beim Überlesen laufen die Regeln
    // nacheinander, und eine spätere findet ihre Stelle nicht mehr, wenn eine frühere einen Teil davon überschrieben hat („Heute,
    // wenn verfügbar | Vorbestellung“ – die Vorbestellung nimmt der Bedingung das „verfügbar“, an dem das „heute“ hängt)
    if (array_filter($times, fn($t) => ($t[2]['days'] ?? 1) === 0)) {
        foreach ($hints['available_unknown'] ?? [] as $hint) {
            if (!@preg_match_all('/'.$hint['pattern'].'/iu', $text, $found, PREG_OFFSET_CAPTURE)) continue;
            foreach (array_slice($found[0], 0, 50) as [$word, $at]) if ($word !== '') $unknown[] = [$at, strlen($word)];
        }
    }
    if ($unknown) {
        $times = array_values(array_filter($times, fn($t) => ($t[2]['days'] ?? 1) !== 0
            || !array_filter($unknown, fn($u) => $t[0] < $u[0] + $u[1] && $u[0] < $t[0] + $t[1])));
    }
    // Bei „nicht lieferbar“ und bei unbekannt: ein Wort für das Ende der Lieferung macht aus der Zeitangabe keine Ankunft.
    // Bei „nicht lieferbar“ zählt außerdem nur eine echte Lieferaussage.
    if ($deliveryOnly && $availability['available'] !== true) {
        $strict = $availability['available'] === false;
        $times = array_values(array_filter($times, function ($t) use ($text, $hints, $strict) {
            $start = partSearchClauseStart($text, $t[0], $hints);
            $end = strlen($text);
            foreach ($hints['clause_end'] ?? [] as $hint) {
                if (@preg_match('/'.$hint['pattern'].'/iu', $text, $sign, PREG_OFFSET_CAPTURE, $t[0] + $t[1])) $end = min($end, $sign[0][1]);
            }
            $clause = substr($text, $start, $end - $start);
            // „Lieferung in 3 Tagen nicht möglich“: steht hinter der Zeitangabe im selben Satzteil eine Verneinung, gilt sie nicht
            $after = substr($text, $t[0] + $t[1], max(0, $end - $t[0] - $t[1]));
            if ($strict) foreach ($hints['when_after_negation'] ?? [] as $hint) if (@preg_match('/'.$hint['pattern'].'/iu', $after)) return false;
            // „Lieferung eingestellt ab Januar“, „Lieferung nur bis Ende Januar“: ein Wort für das Ende der Lieferung (when_delivery_stop)
            // im selben Satzteil, vor oder hinter der Zeitangabe, macht aus ihr keine Ankunft
            $stop = $clause;
            if (!$strict) {
                // Bei unbekannter Verfügbarkeit ist die Lieferzeit die Hauptaussage: eine Nebenangabe (when_stop_aside: in Klammern,
                // hinter einem freistehenden Schrägstrich), in der die Zeitangabe nicht selbst steht, nimmt sie nicht weg –
                // „Lieferzeit 2-4 Tage (Aktion endet 31.01.)“ behält die 4 Tage, „Lieferung eingestellt (ab Januar)“ bleibt ohne Staffel
                $at = $t[0] - $start;
                foreach ($hints['when_stop_aside'] ?? [] as $hint) {
                    if (!@preg_match_all('/'.$hint['pattern'].'/iu', $clause, $asides, PREG_OFFSET_CAPTURE)) continue;
                    foreach (array_slice($asides[0], 0, 50) as [$aside, $pos]) {
                        if ($pos < $at + $t[1] && $at < $pos + strlen($aside)) continue;
                        $stop = substr_replace($stop, str_repeat(' ', strlen($aside)), $pos, strlen($aside));
                    }
                }
            }
            foreach ($hints['when_delivery_stop'] ?? [] as $hint) if (@preg_match('/'.$hint['pattern'].'/iu', $stop)) return false;
            if (!$strict) return true;
            // Ein Lieferwort oder Wiederkehrwort („wieder verfügbar ab“, „Nachschub erwartet am“, „expected back“),
            // das nicht selbst verneint ist: „nicht mehr lieferbar ab 01.01.2027“ ist ein Auslauf, keine Wiederkehr
            foreach (['when_delivery_word', 'when_restock_word'] as $field) {
                foreach ($hints[$field] ?? [] as $hint) {
                    if (!@preg_match_all('/'.$hint['pattern'].'/iu', $clause, $words, PREG_OFFSET_CAPTURE)) continue;
                    foreach (array_slice($words[0], 0, 50) as $word) {
                        if (partSearchNegation($clause, $word[1], $hints)[0]) continue;
                        // „erwartet“ allein zählt nur, wenn die Ware gemeint ist: „Nachfolger erwartet“, „Gutschrift erwartet“ nicht
                        if ($field === 'when_restock_word' && !partSearchRestockAboutGoods($word[0], substr($clause, 0, $word[1]), $hints)) continue;
                        return true;
                    }
                }
            }
            return false;
        }));
    }
    // „nicht auf Lager“: das Wort für sofort ist verneint; eine Frist („in 5 Tagen“) gilt trotzdem
    // — ebenso „nicht sofort“, „nicht mehr auf Lager“ bei einem Portal, das sonst „lieferbar“ meldet
    $times = array_values(array_filter($times, fn($t) => ($t[2]['days'] ?? 1) !== 0
        || ($availability['available'] !== false && !partSearchNegated($text, $t[0], $hints))));
    $says = function (string $field, string $in) use ($hints): bool {
        foreach ($hints[$field] ?? [] as $hint) {
            if (@preg_match('/'.$hint['pattern'].'/iu', $in)) return true;
        }
        return false;
    };
    // „> 10“, „≥ 10“, „10+“: steht das Zeichen für „mehr“ unmittelbar an der Bestandszahl? Ein „>“ oder „+“ an anderer Stelle im Text
    // („Lagerbestand: 2 (Preis > 100 EUR)“, „2 Stück verfügbar, 2+1 Aktion“) macht aus zwei Stück nicht „mehr als zwei“
    $moreAt = fn(int $at, int $length): bool => preg_match('/(?:>|\xE2\x89\xA5)\s*$/', substr($text, max(0, $at - 6), min(6, $at)))
        || preg_match('/^(?:\+(?!\s*\d)|\s+\+(?!\s*[\d\p{L}(]))/u', mb_strcut($text, $at + $length, 16));

    $tiers = [];
    if ($times) {
        // „in stock now“, „heute sofort“, „Now back in stock“: zwei Wörter für dieselbe Zeit im selben Satzteil sind eine Angabe
        $merged = [];
        foreach ($times as $time) {
            $last = count($merged) - 1;
            if ($last >= 0 && $merged[$last][2] == $time[2] && partSearchClauseStart($text, $time[0], $hints) <= $merged[$last][0]
                && !preg_match('/\d/', substr($text, $merged[$last][0] + $merged[$last][1], $time[0] - $merged[$last][0] - $merged[$last][1]))) {
                $merged[$last][1] = $time[0] + $time[1] - $merged[$last][0];
                continue;
            }
            $merged[] = $time;
        }
        $times = $merged;
        // Mengen neben den Zeitangaben: „1 Stück“, „>10 Stück“
        $quantities = [];
        // Zahlen, die keine Menge sein können („Art.-Nr. 4711“, „12 V“), sind auch keine Staffelmenge
        $notQuantity = partSearchNumberSpans($text, $hints);
        $collect = function (string $field, array &$into, array $others) use ($hints, $text, &$times, $notQuantity, $aside) {
            foreach ($hints[$field] ?? [] as $hint) {
                if (!@preg_match_all('/'.$hint['pattern'].'/iu', $text, $matches, PREG_SET_ORDER | PREG_OFFSET_CAPTURE)) continue;
                foreach (array_slice($matches, 0, 50) as $m) {
                    [$pos, $length] = [$m[0][1], strlen($m[0][0])];
                    $taken = fn($f) => $pos < $f[0] + $f[1] && $f[0] < $pos + $length;
                    if (!isset($m['q']) || $m['q'][1] < 0 || array_filter($times, $taken) || array_filter($others, $taken) || array_filter($into, $taken)
                        || partSearchInSpans($m['q'][1], $notQuantity)) continue;
                    $more = (isset($m['more']) && $m['more'][1] >= 0 && $m['more'][0] !== '') || (isset($m['plus']) && $m['plus'][1] >= 0 && $m['plus'][0] !== '');
                    $qty = (int)str_replace('.', '', $m['q'][0]);
                    // „morgen < 5 Stück“: nur eine Obergrenze – sicher ist ein Stück
                    if ($qty > 1 && partSearchAtMost($text, $m['q'][1], $hints)) [$qty, $more] = [1, false];
                    // aside: die Menge steht in einer überlesenen Aussage („Herstellerlager: 12 Stück“, „12 Stück im Zulauf“);
                    // span: wo sie steht – daran ist nach der Zuordnung zu sehen, welche Menge an einer Staffel gelandet ist
                    $into[] = [$pos, $length, ['qty' => $qty] + ($more ? ['more' => true] : []) + (array_filter($aside, $taken) ? ['aside' => true] : [])
                        + ['span' => [$pos, $length]]];
                }
            }
        };
        $collect('tier_qty', $quantities, []);
        usort($quantities, fn($a, $b) => $a[0] <=> $b[0]);
        // Zahlen ohne Stückwort („5 auf Lager, 20 in 14 Tagen“, „Sofort 5 / 3 Tage 20“) gehören zu der Zeitangabe, an der sie
        // unmittelbar hängen: steht die erste Zahl vor der ersten Zeit, hängt jede an der Zeit hinter ihr, sonst an der davor.
        // Steht eine Zahl nicht unmittelbar bei einer Zeit, bleibt sie unberücksichtigt (lieber keine Menge als eine falsche).
        // Bei nur einer Zeit gibt es nichts zuzuordnen.
        $separator = '/^[\s,;:·\/–-]*(und|and|dann|then)?[\s,;:·\/–-]*$/iu';
        // hinter der Zahl darf auch die Zellgrenze einer Tabellenzeile stehen („Sofort: 5 | 3 Tage: 20“) – vor ihr nicht: „… | 1 in stock“
        // gehört zum Lagerwort dahinter, nicht zur Zeit vor dem Strich
        $boundary = '/^[\s,;:·•|\/–-]*(und|and|dann|then)?[\s,;:·•|\/–-]*$/iu';
        $prepGap = fn(string $gap) => (bool)array_filter($hints['tier_gap_prep'] ?? [], fn($h) => @preg_match('/'.$h['pattern'].'/iu', $gap));
        // In welchem Satzteil eine Stelle steht: die Zahl der Satzteil-Enden (clause_end) davor; je Zeichen [Anfang, Ende]
        $clauseSigns = [];
        foreach ($hints['clause_end'] ?? [] as $hint) {
            if (!@preg_match_all('/'.$hint['pattern'].'/iu', $text, $signs, PREG_OFFSET_CAPTURE)) continue;
            foreach ($signs[0] as [$sign, $offset]) $clauseSigns[] = [$offset, $offset + strlen($sign)];
        }
        $clauseOf = fn(int $pos) => count(array_filter($clauseSigns, fn($sign) => $sign[1] <= $pos));
        $bare = [];
        if (!empty($hints['tier_qty_bare']) && count($times) >= 2) {
            $collect('tier_qty_bare', $bare, $quantities);
            $firstNumber = min(array_merge(array_column($bare, 0), array_column($quantities, 0), [PHP_INT_MAX]));
            $numberFirst = $firstNumber < $times[0][0];
            // hinter „3 Tag“ steht noch das „e“ von „Tage“: die Endung des Zeitworts gehört nicht zum Zwischenraum
            $behind = fn(array $time, int $qpos) => (bool)preg_match($separator, preg_replace('/^\p{L}{1,8}/u', '', substr($text, $time[0] + $time[1], $qpos - $time[0] - $time[1])));
            $numbers = [...$bare, ...$quantities];
            foreach ($bare as $candidate) {
                [$qpos, $qlength] = $candidate;
                $fits = false;
                if ($numberFirst) {
                    foreach ($times as $time) {
                        if ($time[0] < $qpos + $qlength) continue;
                        $gap = substr($text, $qpos + $qlength, $time[0] - $qpos - $qlength);
                        $fits = preg_match($separator, $gap) || $prepGap($gap);
                        break;
                    }
                } else {
                    $previous = null;
                    foreach ($times as $time) if ($time[0] + $time[1] <= $qpos) $previous = $time;
                    $fits = $previous && $behind($previous, $qpos);
                    // und die Zahl steht am Ende oder unmittelbar vor der nächsten Zeit („3 Filialen“ ist keine Menge)
                    if ($fits) {
                        $next = null;
                        foreach ($times as $time) if ($time[0] >= $qpos + $qlength) { $next = $time; break; }
                        $rest = $next ? substr($text, $qpos + $qlength, $next[0] - $qpos - $qlength) : substr($text, $qpos + $qlength);
                        $fits = (bool)preg_match($boundary, $rest);
                    }
                }
                // Steht die Zahl mit genau einer Zeit allein in ihrem Satzteil, darf sie auch auf der anderen Seite dieser Zeit hängen
                // („5 auf Lager, in 3 Tagen 20“, „Sofort lieferbar, 20 morgen“) – hinter der Zeit nur am Ende des Satzteils
                if (!$fits) {
                    $clause = $clauseOf($qpos);
                    $own = array_values(array_filter($times, fn($t) => $clauseOf($t[0]) === $clause));
                    if (count($own) === 1 && count(array_filter($numbers, fn($n) => $clauseOf($n[0]) === $clause)) === 1) {
                        if ($own[0][0] >= $qpos + $qlength) {
                            $gap = substr($text, $qpos + $qlength, $own[0][0] - $qpos - $qlength);
                            $fits = preg_match($separator, $gap) || $prepGap($gap);
                        } elseif ($own[0][0] + $own[0][1] <= $qpos) {
                            $end = min([...array_filter(array_column($clauseSigns, 0), fn($at) => $at >= $qpos + $qlength), strlen($text)]);
                            $fits = $behind($own[0], $qpos) && preg_match($boundary, substr($text, $qpos + $qlength, $end - $qpos - $qlength));
                        }
                    }
                }
                if ($fits) $quantities[] = $candidate;
            }
            usort($quantities, fn($a, $b) => $a[0] <=> $b[0]);
        }
        // Welche Menge zu welcher Zeit gehört: je Zeit die Menge (ohne Menge: leer)
        $assign = function (array $quantities) use ($times, $text, $separator, $prepGap, $clauseOf): array {
            // Steht jede Menge mit genau einer Zeit allein in ihrem Satzteil, gehört sie zu dieser Zeit – gleich, ob sie davor oder dahinter
            // steht („2 Stück sofort, morgen 5 Stück, in 3 Tagen 10 Stück“, „Lieferzeit 3 Tage, 5 Stück auf Lager“). Sonst entscheidet die
            // Reihenfolge im Text (siehe unten)
            $inClause = [];
            foreach ($times as $i => $time) $inClause[$clauseOf($time[0])]['times'][] = $i;
            foreach ($quantities as $qi => $q) $inClause[$clauseOf($q[0])]['quantities'][] = $qi;
            // (eine Menge, die nicht beim Händler liegt, zählt nie an „sofort“: steht sie bei einem Sofort-Wort, ist der Satzteil nicht eindeutig)
            $clear = fn(array $c) => count($c['quantities']) === 1 && count($c['times'] ?? []) === 1
                && (empty($quantities[$c['quantities'][0]][2]['aside']) || ($times[$c['times'][0]][2]['days'] ?? 1) !== 0);
            if ($quantities && !array_filter($inClause, fn($c) => isset($c['quantities']) && !$clear($c))) {
                $found = array_fill_keys(array_keys($times), []);
                foreach ($inClause as $c) if (isset($c['quantities'])) $found[$c['times'][0]] = $quantities[$c['quantities'][0]][2];
                return $found;
            }
            // „20 in 14 Tagen“: eine Menge, hinter der eine Zeit mit „in“, „innerhalb“, „within“ folgt, gehört zu dieser Zeit
            // und nie zu einer früheren
            $into = [];
            foreach ($quantities as $qi => [$qpos, $qlength]) {
                // „Auf Lager: 5 Stück am 15.01.“: die Menge unmittelbar hinter einem Sofort-Wort ist dessen Menge und bleibt dort
                $label = null;
                foreach ($times as $time) if ($time[0] + $time[1] <= $qpos) $label = $time;
                if ($label && ($label[2]['days'] ?? 1) === 0
                    && preg_match('/^\s*[:=(\[]?\s*(?:[<>~]|\xE2\x89[\xA4\xA5])?\s*$/', substr($text, $label[0] + $label[1], $qpos - $label[0] - $label[1]))) continue;
                foreach ($times as $i => $time) {
                    if ($time[0] < $qpos + $qlength) continue;
                    if ($prepGap(substr($text, $qpos + $qlength, $time[0] - $qpos - $qlength))) $into[$qi] = $i;
                    break;
                }
            }
            // Hat die Zeit schon eine eigene Menge hinter sich („für Morgen 0 Stück in 6 Tagen 2 Stück“), bleibt die andere bei ihrer Zeit davor
            foreach ($into as $qi => $i) {
                foreach ($quantities as $other => $q) {
                    if ($other !== $qi && $q[0] > $times[$i][0] && $q[0] < ($times[$i + 1][0] ?? PHP_INT_MAX)) unset($into[$qi]);
                }
            }
            // „3 Stück sofort, 10 Stück in 2 Tagen“: die Menge steht vor der Zeit
            $before = $quantities && $quantities[0][0] < $times[0][0] && count($quantities) >= count($times);
            $assigned = [];
            if ($quantities && !$before && $quantities[0][0] < $times[0][0]) {
                // Weniger Mengen als Zeiten („2 Stück sofort, weitere in 3 Tagen“): eine Menge gehört zu der
                // Zeit, die unmittelbar hinter ihr steht — nur Trennzeichen dazwischen —, und nur dieser
                foreach ($quantities as $qi => [$qpos, $qlength, $qty]) {
                    foreach ($times as $i => $time) {
                        if ($time[0] >= $qpos + $qlength && (preg_match($separator, substr($text, $qpos + $qlength, $time[0] - $qpos - $qlength)) || ($into[$qi] ?? null) === $i)) {
                            $assigned[$i] ??= $qty;
                            break;
                        }
                    }
                }
            }
            $found = [];
            // Stellen der Mengen, die schon an einer Zeit hängen – nur wenn die Mengen vor ihrer Zeit stehen
            $used = [];
            foreach ($times as $i => $time) {
                $from = $before ? ($i ? $times[$i - 1][0] : -1) : $time[0];
                $to   = $before ? $time[0] : ($times[$i + 1][0] ?? PHP_INT_MAX);
                $near = array_values(array_filter($quantities, fn($q, $qi) => $q[0] > $from && $q[0] < $to && !in_array($q[0], $used, true)
                    && (!isset($into[$qi]) || $before || $into[$qi] === $i), ARRAY_FILTER_USE_BOTH));
                // eine Menge „in N Tagen“ am Ende der vorigen Spanne gehört zu dieser Zeit
                if (!$before) {
                    $own = array_values(array_filter($quantities, fn($q, $qi) => ($into[$qi] ?? null) === $i, ARRAY_FILTER_USE_BOTH));
                    if ($own) $near = [$own[0]];
                }
                $found[$i] = $assigned ? ($assigned[$i] ?? []) : ($near ? ($before ? end($near)[2] : $near[0][2]) : []);
                if (!$before) continue;
                // „5 Stück sofort in 3 Tagen: 20 Stück“, „2 Stück sofort morgen 5 Stück in 3 Tagen 10 Stück“: stehen die Mengen sonst vor ihrer
                // Zeit und hat eine Zeit keine Menge vor sich, gehört die Menge unmittelbar hinter ihr dazu – sonst reichte die Frist für
                // jede Menge. Diese Menge ist damit vergeben: die nächste Zeit nimmt sie nicht noch einmal als ihre Menge davor
                if (!$found[$i]) {
                    foreach ($quantities as [$qpos, , $qty]) {
                        if ($qpos < $time[0] + $time[1]) continue;
                        if ($qpos < ($times[$i + 1][0] ?? PHP_INT_MAX)
                            && preg_match('/^\p{L}{0,8}\s*[:=(\[]?\s*$/u', substr($text, $time[0] + $time[1], $qpos - $time[0] - $time[1]))) $found[$i] = $qty;
                        break;
                    }
                }
                if ($found[$i]) $used[] = $found[$i]['span'][0];
            }
            return $found;
        };
        // Eine Menge aus einer überlesenen Aussage liegt nicht beim Händler („Herstellerlager: 12 Stück“, „12 Stück im Zulauf“): zugeordnet
        // wird, als stünde sie nicht da („Herstellerlager: 12 Stück, auf Lager: 5 Stück“ sind 5 Stück sofort). Nur an einer Frist zählt sie,
        // wenn sie mit allen Mengen zusammen dorthin gehört („Herstellerlager: 12 Stück in 5 Tagen“) – zu „sofort“ gehört sie nie
        $dealer = array_values(array_filter($quantities, fn($q) => empty($q[2]['aside'])));
        $withAside = count($dealer) < count($quantities) ? $assign($quantities) : [];
        $deadline = fn(int $i) => ($times[$i][2]['days'] ?? 1) !== 0;
        // Eine überlesene Menge, die dabei an einer Frist landet, bleibt bei der Zuordnung der übrigen stehen: nähme man sie heraus,
        // rückte eine andere Menge an ihre Frist („für Morgen >10 Stück in 6 Tagen 2 Stück Vorbestellung möglich“ behält die >10 Stück
        // für morgen). Die übrigen überlesenen Mengen fallen weg. Landet danach doch eine an einem Sofort-Wort, gilt die Zuordnung ohne sie
        $kept = [];
        foreach ($times as $i => $time) if (!empty($withAside[$i]['aside']) && $deadline($i)) $kept[$withAside[$i]['span'][0]] = true;
        $mixed = [];
        if ($kept) {
            $rest = array_values(array_filter($quantities, fn($q) => empty($q[2]['aside']) || isset($kept[$q[0]])));
            $mixed = count($rest) === count($quantities) ? $withAside : $assign($rest);
            if (array_filter(array_keys($times), fn($i) => !empty($mixed[$i]['aside']) && !$deadline($i))) $mixed = [];
        }
        if (!$mixed) $dealer = $assign($dealer);
        $chosen = [];
        // Stellen der Mengen, die an einer Staffel gelandet sind, je Staffel
        $placed = [];
        foreach ($times as $i => $time) {
            // die überlesene Menge an ihrer Frist; für die übrigen Zeiten die Zuordnung, in der sie stehen geblieben ist
            $chosen[$i] = !empty($withAside[$i]['aside']) && $deadline($i) ? $withAside[$i]
                : ($mixed ? (empty($mixed[$i]['aside']) ? $mixed[$i] : []) : $dealer[$i]);
            if ($chosen[$i]) $placed[$i] = $chosen[$i]['span'];
            unset($chosen[$i]['aside'], $chosen[$i]['span']);
        }
        // Die Bestandszahl des Angebots („Auf Lager: 5“, „5 auf Lager“, „Lagerbestand: 15 – sofort lieferbar“) ist die Menge der
        // Sofort-Staffel, die noch keine hat – sonst reichte „sofort“ für jede Menge, obwohl der Text fünf Stück nennt. Sie gehört
        // nicht dazu, wenn sie schon die Menge einer Staffel ist („Auf Lager – heute 3 Stück“ zählt die 3 nicht doppelt) oder im
        // Satzteil einer Frist steht, ohne unmittelbar am Sofort-Wort zu hängen („Sofort lieferbar, in 5 Tagen noch 20“). Eine
        // Stückzahl, die an keiner Staffel gelandet ist, gehört dazu („2 Stück vorhanden, sofort lieferbar, weitere in 3 Tagen“)
        $at = $availability['stock_at'] ?? null;
        $immediate = array_keys(array_filter($times, fn($t) => ($t[2]['days'] ?? 1) === 0));
        $open = array_values(array_filter($immediate, fn($i) => !$chosen[$i]));
        if ($immediate && $at !== null && ($availability['stock'] ?? 0) > 0
            && !array_filter($placed, fn($q) => $at >= $q[0] && $at < $q[0] + $q[1])) {
            $length = preg_match('/\G(?:\d{1,3}(?:\.\d{3})+|\d+)/', $text, $n, 0, $at) ? strlen($n[0]) : 1;
            $target = null;
            // unmittelbar am Sofort-Wort: „Auf Lager: 5“, „Lagernd (5)“, „5 auf Lager“, „5x sofort“. Hat keine Sofort-Staffel mehr Platz,
            // ist die Zahl am Sofort-Wort die Obergrenze seiner Staffel: „Auf Lager: 3 … 40 Stk.“ sind 3 Stück, nicht 40
            foreach ($open ?: array_filter($immediate, fn($i) => ($chosen[$i]['qty'] ?? 0) > $availability['stock']) as $i) {
                [$from, $size] = [$times[$i][0], $times[$i][1]];
                if ($at >= $from + $size ? preg_match('/^\s*[:=(\[]?\s*(?:[<>~]|\xE2\x89[\xA4\xA5])?\s*$/', substr($text, $from + $size, $at - $from - $size))
                                         : ($at + $length <= $from && preg_match('/^\s*(?:[x+]|\xC3\x97)?\s*$/', substr($text, $at + $length, $from - $at - $length)))) {
                    $target = $i;
                    break;
                }
            }
            if ($target === null && $open) {
                $start = partSearchClauseStart($text, $at, $hints);
                $end = strlen($text);
                foreach ($hints['clause_end'] ?? [] as $hint) {
                    if (@preg_match('/'.$hint['pattern'].'/iu', $text, $sign, PREG_OFFSET_CAPTURE, $at + $length)) $end = min($end, $sign[0][1]);
                }
                if (!array_filter($times, fn($t) => $t[0] >= $start && $t[0] < $end && ($t[2]['days'] ?? 1) !== 0)) $target = $open[0];
            }
            if ($target !== null) {
                $chosen[$target] = ['qty' => (int)$availability['stock']] + ($moreAt($at, $length) ? ['more' => true] : []);
                $placed[$target] = [$at, $length];
            }
        }
        // Zwei Sofort-Staffeln, die dieselbe Ware meinen („Auf Lager: 5 Stück, sofort lieferbar“, „2 Stück auf Lager. Sofort lieferbar mit
        // Expressversand“, „In stock – ships today (5 left)“): die Staffel ohne Menge entfällt – sie reichte sonst für jede Menge, obwohl der
        // Text eine Stückzahl nennt. Sie bleibt nur, wenn vor ihrem Wort ein eigenes Lager oder weitere Ware genannt ist („Zentrallager:
        // sofort lieferbar“, „weitere sofort lieferbar“; Feld tier_source). Was hinter ihrem Wort steht (Versandart, Ort derselben Ware,
        // Verpackung), macht daraus kein zweites Lager. Ohne das Feld (ältere Hinweisdaten) entfällt sie immer
        $same = [];
        $now = fn(int $i) => ($times[$i][2]['days'] ?? 1) === 0;
        $bare = array_filter(array_keys($times), fn($i) => $now($i) && !$chosen[$i]);
        $counted = array_filter(array_keys($times), fn($i) => $now($i) && ($chosen[$i]['qty'] ?? 0) > 0 && isset($placed[$i]));
        // wo der Text vor einer Zeitangabe beginnt: am Anfang ihres Satzteils, frühestens hinter der Zeitangabe davor. Ein Sofort-Wort
        // ohne Menge davor begrenzt ihn nicht: in „Lager Berlin: sofort lieferbar“ ist „Lager“ selbst ein solches Wort
        $lead = function (int $o) use ($text, $times, $hints, $now, $chosen): int {
            $start = partSearchClauseStart($text, $times[$o][0], $hints);
            foreach ($times as $i => $time) {
                if ($i !== $o && $time[0] + $time[1] <= $times[$o][0] && !($now($i) && !$chosen[$i])) $start = max($start, $time[0] + $time[1]);
            }
            return $start;
        };
        // der Satzteil einer Zeitangabe ab dem Text vor ihr: [Anfang, Ende]
        $clauseOfTime = function (int $o) use ($text, $times, $hints, $lead): array {
            $stop = strlen($text);
            foreach ($hints['clause_end'] ?? [] as $hint) {
                if (@preg_match('/'.$hint['pattern'].'/iu', $text, $sign, PREG_OFFSET_CAPTURE, $times[$o][0] + $times[$o][1])) $stop = min($stop, $sign[0][1]);
            }
            return [$lead($o), $stop];
        };
        // steht am Anfang des Textes ein Wort für Lieferung oder Versand?
        $routeWord = function (string $in, string $anchor = '') use ($hints): bool {
            foreach (['when_arrival', 'when_delivery_word', 'when_dispatch'] as $field) {
                foreach ($hints[$field] ?? [] as $hint) {
                    if (@preg_match('/'.$anchor.'(?:'.$hint['pattern'].')/iu', $in)) return true;
                }
            }
            return false;
        };
        // nennt der Text vor der Zeitangabe ein eigenes Lager oder weitere Ware? $other: oder andere Ware – eine Verneinung davor („nicht
        // lagernde Artikel: Lieferzeit 5 Tage“) oder eine Wiederkehr in ihrem Satzteil („in 5 Tagen wieder lieferbar“, „Nachschub:
        // Lieferung in 5 Tagen“)? Ein schwaches Wiederkehrwort unmittelbar vor einem Lieferwort hängt an der Lieferung, nicht an der Ware
        // („Erwartete Lieferung: 2-3 Tage“, „Expected delivery: 2-3 days“)
        $named = function (int $o, bool $other = false) use ($text, $times, $hints, $lead, $clauseOfTime, $routeWord): bool {
            $start = $lead($o);
            $before = substr($text, $start, $times[$o][0] - $start);
            foreach ($hints['tier_source'] ?? [] as $hint) {
                if (@preg_match('/'.$hint['pattern'].'/iu', $before)) return true;
            }
            if (!$other) return false;
            foreach ($hints['negation'] ?? [] as $hint) {
                if (@preg_match('/'.$hint['pattern'].'/iu', $before)) return true;
            }
            [$from, $to] = $clauseOfTime($o);
            $clause = substr($text, $from, $to - $from);
            foreach ($hints['when_restock_word'] ?? [] as $hint) {
                if (!@preg_match_all('/'.$hint['pattern'].'/iu', $clause, $found, PREG_OFFSET_CAPTURE)) continue;
                foreach (array_slice($found[0], 0, 20) as [$word, $pos]) {
                    $weak = false;
                    foreach ($hints['when_restock_weak'] ?? [] as $w) if (@preg_match('/^(?:'.$w['pattern'].')$/iu', $word)) $weak = true;
                    if (!$weak || !$routeWord(ltrim((string)preg_replace('/^\p{L}+/u', '', substr($clause, $pos + strlen($word))), " :\t"), '^')) return true;
                }
            }
            return false;
        };
        foreach ($counted ? $bare : [] as $o) if (!$named($o)) $same[$o] = true;
        // „2 Stück auf Lager, Lieferzeit 1-2 Tage“, „Nur noch 2 auf Lager – Versand in 24 Stunden“: eine Frist ohne Menge, in deren Satzteil
        // ein Wort für Lieferung oder Versand steht, nennt den Weg derselben Ware, nicht weitere Ware. Sie gilt deshalb für die Sofort-Staffel
        // mit Stückzahl (wie ein Liefertext des Portals) – als eigene Staffel reichte sie für jede Menge. Nennt der Text vor ihr ein eigenes
        // Lager oder weitere Ware („Zentrallager: Lieferung morgen“, „weitere Lieferung in 3 Tagen“) oder ihr Satzteil eine Wiederkehr („in
        // 5 Tagen wieder lieferbar“), bleibt sie eine eigene Staffel; bei mehreren Fristen zählt die späteste. Eine Frist ohne Menge und
        // ohne eigenes Lieferwort unmittelbar hinter einer solchen Frist ist eine Spielart derselben Lieferung („Lieferzeit 1-3 Werktage
        // innerhalb Deutschlands, Ausland 5-7 Werktage“): sie entfällt
        $route = null;
        $routes = [];
        if ($counted) {
            $distance = fn(array $w) => isset($w['date']) ? (int)$today->diff(new DateTimeImmutable($w['date']))->format('%r%a')
                                                          : (int)round($w['days'] * (empty($w['workdays']) ? 1 : 1.4));
            // die Frist davor (in der Reihenfolge des Textes) war der Weg derselben Ware
            $follows = false;
            foreach ($times as $i => $time) {
                if ($now($i)) continue;
                if ($chosen[$i] || $named($i, true)) {
                    $follows = false;
                    continue;
                }
                // das Wort für Lieferung oder Versand steht irgendwo zwischen der Zeitangabe davor und dem Ende des Satzteils der Frist
                // („Lieferung voraussichtlich Di., 29.12.“: das Komma trennt hier nichts)
                $since = 0;
                foreach ($times as $j => $other) {
                    if ($j !== $i && $other[0] + $other[1] <= $time[0] && !($now($j) && !$chosen[$j])) $since = max($since, $other[0] + $other[1]);
                }
                if ($routeWord(substr($text, $since, $clauseOfTime($i)[1] - $since))) {
                    $routes[$i] = $follows = true;
                    if ($route === null || $distance($time[2]) > $distance($route)) $route = $time[2];
                } elseif ($follows) {
                    $routes[$i] = true;
                }
            }
        }
        foreach ($times as $i => $time) {
            // „0 Stück für Morgen“: dann gibt es für diese Zeit nichts — die Zeit entfällt, die 0 gehört zu keiner anderen
            if (($chosen[$i]['qty'] ?? null) === 0 || isset($same[$i]) || isset($routes[$i])) continue;
            $tiers[] = ($route !== null && in_array($i, $counted, true) ? $route : $time[2]) + $chosen[$i];
        }
        // „lieferbar in 3-5 Werktagen“ spricht von der Lieferung: die Frist ist schon die Ankunft
        if ($says('when_arrival', $text)) {
            foreach ($tiers as $i => $tier) {
                if (($tier['days'] ?? 1) !== 0) $tiers[$i]['firm'] = true;
            }
        }
    } elseif ($availability['available'] === true) {
        // „mehr“ gilt nur als Zeichen unmittelbar an der Bestandszahl. Ohne Stelle (der Bestand ist nicht aus diesem Text gelesen) bleibt
        // nur der Text als Ganzes
        $at = $availability['stock_at'] ?? null;
        $more = $availability['stock'] !== null && ($at === null ? preg_match('/[>≥]|\d\s*\+/u', $text)
            : $moreAt($at, preg_match('/\G(?:\d{1,3}(?:\.\d{3})+|\d+)/', $text, $n, 0, $at) ? strlen($n[0]) : 1));
        $tiers[] = ['days' => 0] + ($availability['stock'] !== null ? ['qty' => (int)$availability['stock']] + ($more ? ['more' => true] : []) : []);
    }

    // Liefertext: bei mehreren Angaben („zwischen Mi. und Fr.“) zählt die späteste.
    // „Versand heute“ und „sofort lieferbar“ sagen nur, dass die Ware da ist — nicht, wann sie ankommt.
    $firm = $delivery === '' || $availability['available'] === false ? [] : partSearchWhen($delivery, $hints, $today);
    $firm = array_values(array_filter($firm, fn($w) => ($w[2]['days'] ?? 1) !== 0));
    if ($firm) {
        $distance = fn(array $w) => isset($w['date']) ? (int)$today->diff(new DateTimeImmutable($w['date']))->format('%r%a')
                                                      : (int)round($w['days'] * (empty($w['workdays']) ? 1 : 1.4));
        usort($firm, fn($a, $b) => $distance($b[2]) <=> $distance($a[2]));
        // „Versandfertig in 2 Tagen“ nennt den Tag, an dem die Ware losgeht: der Weg kommt noch dazu
        $when = $firm[0][2] + ($says('when_dispatch', $delivery) && !$says('when_arrival', $delivery) ? [] : ['firm' => true]);
        if (!$tiers) $tiers[] = $when;
        foreach ($tiers as $i => $tier) {
            if (($tier['days'] ?? null) === 0 && empty($tier['workdays'])) $tiers[$i] = $when + array_intersect_key($tier, ['qty' => 1, 'more' => 1]);
        }
    }
    return array_slice($tiers, 0, 8);
}

/**
 * Antworten im Format JSON:API nennen Bezeichnungen oft nur als Verweis auf
 * einen Eintrag unter „included“ ({type, id}). Hier wird der verwiesene Wert
 * unter dem Namen der Beziehung zu den Eigenschaften des Artikels gelegt, damit
 * er sich wie jedes andere Feld auslesen lässt. Andere Antworten bleiben unverändert.
 *
 * @param array $data dekodiertes JSON
 * @return array
 */
function partSearchJsonApi(array $data): array {
    if (!isset($data['included'], $data['data']) || !is_array($data['included'])) return $data;
    $values = [];
    foreach ($data['included'] as $resource) {
        $attributes = is_array($resource) ? ($resource['attributes'] ?? null) : null;
        if (!is_array($attributes) || !isset($resource['type'], $resource['id'])) continue;
        $value = $attributes['value'] ?? $attributes['name'] ?? $attributes['title'] ?? null;
        if (is_scalar($value) && !is_bool($value)) $values[$resource['type']."\x1f".$resource['id']] = $value;
    }
    if (!$values) return $data;
    $resolve = function (array $resource) use ($values): array {
        foreach ($resource['relationships'] ?? [] as $name => $relation) {
            $target = is_array($relation) ? ($relation['data'] ?? null) : null;
            if (!is_array($target) || !isset($target['type'], $target['id']) || isset($resource['attributes'][$name])) continue;
            $value = $values[$target['type']."\x1f".$target['id']] ?? null;
            if ($value !== null) $resource['attributes'][$name] = $value;
        }
        return $resource;
    };
    foreach ($data['included'] as $i => $resource) if (is_array($resource)) $data['included'][$i] = $resolve($resource);
    if (array_is_list($data['data'])) {
        foreach ($data['data'] as $i => $resource) if (is_array($resource)) $data['data'][$i] = $resolve($resource);
    }
    return $data;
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
        foreach (partSearchJsonPath(partSearchJsonApi($data), $block['rows'] ?? []) as $item) {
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
 * @param array $context hints, rates (Währung => Kurs zu EUR), base (Adresse der Quelle), today (Bezugstag der Staffeln, für Tests)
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
        // Zeilen ohne Nummer und Preis sind Beiwerk der Seite oder Hinweise („nicht im Sortiment“)
        if ($found === '' && $price === null) continue;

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
        // Der Versand wie der Preis netto: bei Portalen mit Bruttopreisen steckt die Steuer auch darin
        if ($ship !== null && $gross) $ship /= 1 + (float)($recipe['vat'] ?? 0) / 100;
        $availability = partSearchAvailability($row['availability'] ?? null, $context['hints']);
        if (!array_key_exists('availability', $row) && isset($recipe['available_default'])) {
            $availability['available'] = (bool)$recipe['available_default'];
        }
        $link = fn($v) => ($v = trim((string)$v)) !== '' && preg_match('~^https?://~i', $v = partSearchAbsoluteUrl($context['base'] ?? '', $v)) ? $v : null;
        $delivery = partSearchReadable((string)($row['delivery'] ?? ''));
        // „nicht auf Lager, lieferbar in 5 Tagen“: zu haben, nur später — aber nur bei einer echten Lieferaussage
        // („ausverkauft seit 12.12.“, „sold out, restock in 2 weeks“ ergeben keine Staffel)
        $tiers = partSearchTiers($availability, $delivery, $context['hints'], $context['today'] ?? null, true);
        if ($availability['available'] === false && $tiers) $availability['available'] = true;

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
            'delivery'       => mb_substr($delivery, 0, 80),
            // Verfügbarkeit in Staffeln; Ankunft je Staffel und „arrival“ ergänzt partSearchArrivals()
            'tiers'          => $tiers,
            'condition'      => mb_substr(partSearchText((string)($row['condition'] ?? '')), 0, 60),
            'url'            => $link($row['url'] ?? ''),
            'image'          => $link($row['image'] ?? ''),
            'exact'          => $found !== '' && partSearchNormalize($found) === $wanted,
        ];
    }
    return array_slice($offers, 0, 60);
}
