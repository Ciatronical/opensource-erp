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
 *                     available_until, available_no_softener, negation, restriction)
 * @return array available (bool|null = unbekannt), stock (float|null), text
 */
function partSearchAvailability($value, array $hints): array {
    if (is_bool($value)) return ['available' => $value, 'stock' => null, 'text' => ''];
    if (is_int($value) || is_float($value)) return ['available' => $value > 0, 'stock' => (float)$value, 'text' => ''];
    $text = is_scalar($value) ? partSearchReadable((string)$value) : '';
    if ($text === '') return ['available' => null, 'stock' => null, 'text' => ''];
    if (is_numeric($text)) return ['available' => (float)$text > 0, 'stock' => (float)$text, 'text' => ''];
    // „auf Bestellung“, „available to order“: weder lieferbar noch nicht lieferbar — das Wort wird überlesen
    $plain = $text;
    foreach ($hints['available_unknown'] ?? [] as $hint) {
        $plain = @preg_replace('/'.$hint['pattern'].'/iu', ' ', $plain) ?? $plain;
    }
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
                // „Fast ausverkauft“, „almost sold out“: noch zu haben
                if (!$available && ($negated || partSearchSoftened($plain, $m[0][1], $hints))) $answer = true;
                if (!$answer) {
                    // „0 Stück für Morgen >10 Stück“: eine Menge 0 neben einer Menge über 0 sagt nicht „nicht lieferbar“
                    if (($hint['value'] ?? '') === 'zero' && partSearchPositiveQuantity($plain, $hints)) continue;
                    return ['available' => false, 'stock' => null, 'text' => $text];
                }
                // „in 6 Tagen 2 Stück“: die Zahl an der erkannten Stelle zählt, sonst die erste, die eine Menge sein kann —
                // keine aus einer Zeitangabe („lieferbar ab 12.01.“, „in 6 Tagen“), keine Uhrzeit, kein Preis, kein Maß
                $stock = null;
                if ($answer && preg_match('/\d+/', $m[0][0], $n, PREG_OFFSET_CAPTURE)) {
                    // „Bestand 12,50“, „Bestand 14:30“: die Zahl in der Stelle ist keine Menge — dann sagt die Stelle nichts
                    if (partSearchInSpans($m[0][1] + $n[0][1], $numberSkip ??= partSearchNumberSpans($plain, $hints))) continue;
                    $stock = (float)$n[0][0];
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
                    if (!empty($hints['stock_qty'])) $stock = partSearchStockQuantity($rest, $hints);
                    elseif (preg_match('/[1-9]\d*/', $rest, $n)) $stock = (float)$n[0];
                }
                return ['available' => true, 'stock' => $stock, 'text' => $text];
            }
        }
        // Alle Wörter für lieferbar waren verneint („nicht mehr auf Lager“): nicht lieferbar
        if ($available && $denied) return ['available' => false, 'stock' => null, 'text' => $text];
    }
    // Menge mit Einheit oder Grenze: „> 10“, „12 szt.“, „4 Stück“ — nur Stückwörter zählen als Einheit,
    // „24h“, „3 Tage“ oder „1 Woche“ sind Zeitangaben und keine Menge
    if (preg_match('/^[<>≥~]?\s*(\d+)\s*\+?\s*(?:(?:st|stk|st(?:ü|ue)ck|szt|pcs|pc|pieces?|x)\.?)?$/iu', $text, $m)) {
        return ['available' => (int)$m[1] > 0 || str_contains($text, '>'), 'stock' => (float)$m[1], 'text' => $text];
    }
    return ['available' => null, 'stock' => null, 'text' => $text];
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
 * @return float|null Menge über 0; null, wenn keine Zahl eine Menge ist
 */
function partSearchStockQuantity(string $text, array $hints): ?float {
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
    return $best[1] ?? null;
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
    // „fast schon ausverkauft“: ein Wort dazwischen, aber nie „immer“/„always“ („Almost always sold out“)
    return $count >= 2 && $soft($words[$count - 2]) && preg_match('/^\p{L}+$/u', $words[$count - 1])
        && !preg_match('/^(immer|always|stets|st(ä|ae)ndig|zawsze)$/iu', $words[$count - 1]);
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
 *
 * @param string $text Text des Portals
 * @param int $pos Byte-Stelle, an der das Wort für lieferbar bzw. sofort steht
 * @param array $hints Erkennungsmuster
 * @return array [verneint, Anfang des Satzteils]
 */
function partSearchNegation(string $text, int $pos, array $hints): array {
    $start = partSearchClauseStart($text, $pos, $hints);
    if ($pos <= $start || empty($hints['negation'])) return [false, $start];
    $words = preg_split('/\s+/u', trim(substr($text, $start, $pos - $start)), -1, PREG_SPLIT_NO_EMPTY) ?: [];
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
 * @param array $availability Ergebnis von partSearchAvailability()
 * @param string $delivery Liefertext des Portals
 * @param array $hints when, when_span, when_date, when_weekday, when_dispatch, when_arrival, when_delivery_word, tier_qty,
 *                     tier_qty_bare und tier_gap_prep (Zahlen ohne Stückwort), when_after_negation, when_restock_weak, when_restock_subject
 * @param DateTimeImmutable|null $today Bezugstag (Vorgabe: heute)
 * @param bool $deliveryOnly true: bei „nicht lieferbar“ zählen nur Zeitangaben, die mit einem Lieferwort im selben
 *                           Satzteil stehen („lieferbar in 5 Tagen“, „Lieferzeit 3 Tage“, „ships in 5 days“) — sonst
 *                           ist es keine Lieferaussage („sold out, restock in 2 weeks“)
 * @return array Staffeln: days oder date, workdays, firm, qty, more; eine Menge 0 streicht die Staffel, zu der sie gehört
 */
function partSearchTiers(array $availability, string $delivery, array $hints, ?DateTimeImmutable $today = null, bool $deliveryOnly = false): array {
    $today ??= new DateTimeImmutable('today');
    $text = (string)$availability['text'];
    $delivery = partSearchReadable($delivery);
    $times = $text === '' ? [] : partSearchWhen($text, $hints, $today);
    // „Auf Lager: keine Angabe“, „auf Bestellung“: das Wort für sofort steht in einer Aussage, die nichts über den Bestand sagt
    $unknown = [];
    foreach ($hints['available_unknown'] ?? [] as $hint) {
        if (!$times || !@preg_match_all('/'.$hint['pattern'].'/iu', $text, $found, PREG_OFFSET_CAPTURE)) continue;
        foreach (array_slice($found[0], 0, 50) as [$word, $at]) $unknown[] = [$at, strlen($word)];
    }
    if ($unknown) {
        $times = array_values(array_filter($times, fn($t) => ($t[2]['days'] ?? 1) !== 0
            || !array_filter($unknown, fn($u) => $t[0] < $u[0] + $u[1] && $u[0] < $t[0] + $t[1])));
    }
    if ($deliveryOnly && $availability['available'] === false) {
        $times = array_values(array_filter($times, function ($t) use ($text, $hints) {
            $start = partSearchClauseStart($text, $t[0], $hints);
            $end = strlen($text);
            foreach ($hints['clause_end'] ?? [] as $hint) {
                if (@preg_match('/'.$hint['pattern'].'/iu', $text, $sign, PREG_OFFSET_CAPTURE, $t[0] + $t[1])) $end = min($end, $sign[0][1]);
            }
            $clause = substr($text, $start, $end - $start);
            // „Lieferung in 3 Tagen nicht möglich“: steht hinter der Zeitangabe im selben Satzteil eine Verneinung, gilt sie nicht
            $after = substr($text, $t[0] + $t[1], max(0, $end - $t[0] - $t[1]));
            foreach ($hints['when_after_negation'] ?? [] as $hint) if (@preg_match('/'.$hint['pattern'].'/iu', $after)) return false;
            // „Lieferung eingestellt ab Januar“, „Lieferung nur bis Ende Januar“: ein Wort für das Ende der Lieferung (when_delivery_stop)
            // im selben Satzteil, vor oder hinter der Zeitangabe, macht aus ihr keine Ankunft
            foreach ($hints['when_delivery_stop'] ?? [] as $hint) if (@preg_match('/'.$hint['pattern'].'/iu', $clause)) return false;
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
        $collect = function (string $field, array &$into, array $others) use ($hints, $text, &$times, $notQuantity) {
            foreach ($hints[$field] ?? [] as $hint) {
                if (!@preg_match_all('/'.$hint['pattern'].'/iu', $text, $matches, PREG_SET_ORDER | PREG_OFFSET_CAPTURE)) continue;
                foreach (array_slice($matches, 0, 50) as $m) {
                    [$pos, $length] = [$m[0][1], strlen($m[0][0])];
                    $taken = fn($f) => $pos < $f[0] + $f[1] && $f[0] < $pos + $length;
                    if (!isset($m['q']) || $m['q'][1] < 0 || array_filter($times, $taken) || array_filter($others, $taken) || array_filter($into, $taken)
                        || partSearchInSpans($m['q'][1], $notQuantity)) continue;
                    $more = (isset($m['more']) && $m['more'][1] >= 0 && $m['more'][0] !== '') || (isset($m['plus']) && $m['plus'][1] >= 0 && $m['plus'][0] !== '');
                    $into[] = [$pos, $length, ['qty' => (int)$m['q'][0]] + ($more ? ['more' => true] : [])];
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
        $prepGap = fn(string $gap) => (bool)array_filter($hints['tier_gap_prep'] ?? [], fn($h) => @preg_match('/'.$h['pattern'].'/iu', $gap));
        $bare = [];
        if (!empty($hints['tier_qty_bare']) && count($times) >= 2) {
            $collect('tier_qty_bare', $bare, $quantities);
            $firstNumber = min(array_merge(array_column($bare, 0), array_column($quantities, 0), [PHP_INT_MAX]));
            $numberFirst = $firstNumber < $times[0][0];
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
                    // hinter „3 Tag“ steht noch das „e“ von „Tage“: die Endung des Zeitworts gehört nicht zum Zwischenraum
                    $fits = $previous && preg_match($separator, preg_replace('/^\p{L}{1,8}/u', '', substr($text, $previous[0] + $previous[1], $qpos - $previous[0] - $previous[1])));
                    // und die Zahl steht am Ende oder unmittelbar vor der nächsten Zeit („3 Filialen“ ist keine Menge)
                    if ($fits) {
                        $next = null;
                        foreach ($times as $time) if ($time[0] >= $qpos + $qlength) { $next = $time; break; }
                        $rest = $next ? substr($text, $qpos + $qlength, $next[0] - $qpos - $qlength) : substr($text, $qpos + $qlength);
                        $fits = (bool)preg_match($separator, $rest);
                    }
                }
                if ($fits) $quantities[] = $candidate;
            }
            usort($quantities, fn($a, $b) => $a[0] <=> $b[0]);
        }
        // „20 in 14 Tagen“: eine Menge, hinter der eine Zeit mit „in“, „innerhalb“, „within“ folgt, gehört zu dieser Zeit
        // und nie zu einer früheren
        $into = [];
        foreach ($quantities as $qi => [$qpos, $qlength]) {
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
        foreach ($times as $i => $time) {
            $from = $before ? ($i ? $times[$i - 1][0] : -1) : $time[0];
            $to   = $before ? $time[0] : ($times[$i + 1][0] ?? PHP_INT_MAX);
            $near = array_values(array_filter($quantities, fn($q, $qi) => $q[0] > $from && $q[0] < $to && (!isset($into[$qi]) || $before || $into[$qi] === $i), ARRAY_FILTER_USE_BOTH));
            // eine Menge „in N Tagen“ am Ende der vorigen Spanne gehört zu dieser Zeit
            if (!$before) {
                $own = array_values(array_filter($quantities, fn($q, $qi) => ($into[$qi] ?? null) === $i, ARRAY_FILTER_USE_BOTH));
                if ($own) $near = [$own[0]];
            }
            $qty = $assigned ? ($assigned[$i] ?? []) : ($near ? ($before ? end($near)[2] : $near[0][2]) : []);
            // „0 Stück für Morgen“: dann gibt es für diese Zeit nichts — die Zeit entfällt, die 0 gehört zu keiner anderen
            if (($qty['qty'] ?? null) === 0) continue;
            $tiers[] = $time[2] + $qty;
        }
        // „lieferbar in 3-5 Werktagen“ spricht von der Lieferung: die Frist ist schon die Ankunft
        if ($says('when_arrival', $text)) {
            foreach ($tiers as $i => $tier) {
                if (($tier['days'] ?? 1) !== 0) $tiers[$i]['firm'] = true;
            }
        }
    } elseif ($availability['available'] === true) {
        $more = $availability['stock'] !== null && preg_match('/[>≥]|\d\s*\+/u', $text);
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
