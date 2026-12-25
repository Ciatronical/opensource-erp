#!/usr/bin/env php
<?php
/**
 * Online-Teilesuche: zusammengesetzte Erkennungsmuster erzeugen
 *
 * Zwei Zeilen der part_search_hints_lxcars.csv (Feld available_unknown) sind zu
 * lang, um sie von Hand zu pflegen. Sie werden hier aus Wortlisten gebaut:
 *
 *   121  Vorbestellung: „Lieferbar auf Vorbestellung“, „Pre-order – available now“
 *        sagen nicht, dass die Ware jetzt da ist. Überlesen werden nur die Wörter
 *        für lieferbar und sofort, die zu einer Vorbestellungs-Aussage gehören –
 *        das Vorbestellwort selbst und alle Trennzeichen bleiben stehen.
 *   191  Jahreszeit und Werk: „lieferbar ab Frühjahr“, „lieferbar ab Werk“.
 *
 * Ein neues Wort gehört in die passende Liste von partSearchHintWords(); die Zeilen
 * in der Datei nie von Hand ändern.
 *
 *   php tools/part-search-hint-patterns.php           prüft, ob die Zeilen der Datei zu diesem Skript passen; endet sonst mit 1
 *   php tools/part-search-hint-patterns.php --write   trägt die Muster in die Datei ein; danach php tools/part-search-data-version.php
 */

/**
 * Wortlisten der zusammengesetzten Muster (Stücke regulärer Ausdrücke, klein geschrieben; gesucht wird ohne Rücksicht auf Groß- und Kleinschreibung)
 *
 * @return array<string, string[]>
 */
function partSearchHintWords(): array {
    return [
        // Vorbestellung: Wortanfang, jede Endung zählt (vorbestellbar, Vorbestellartikel, pre-orders, Pre-Order-Artikel)
        'preorder'        => ['vorbestell', 'pre-?order', 'back-?order', 'vorreservier', 'przedsprzeda', 'vormerk', 'vorverkauf', 'pre-?sale'],
        // Wörter für „lieferbar“ – dieselben, die die Regeln available_yes lesen
        'yes'             => ['verf(?:ü|ue)gbar(?!keit)\p{L}{0,2}', 'lieferbar(?!keit)\p{L}{0,2}', 'available', 'dost(?:ę|e)pn(?!o(?:ś|s)(?:ć|c))\p{L}*'],
        'stock'           => ['in[ _-]?stock', 'on\s+hand', '(?:auf|ab)\s+lager', 'vorr(?:ä|ae|a)tig\p{L}{0,2}', 'lagernd\p{L}{0,2}', 'na\s+stanie', 'w\s+magazynie'],
        // Wörter für „sofort“ – sie ergäben sonst eine Ankunft heute („sofort“ zählt wie in den Regeln auch als Wortanfang: Sofortversand)
        'now'             => ['sofort\p{L}*', 'heute', 'today', 'same\s+day', 'now', 'immediately', 'right\s+away', 'od\s+r(?:ę|e)ki', 'dzi(?:ś|s)(?:iaj)?'],
        // Etikett vor dem Lieferwort („Lager: lieferbar“, „Verfügbarkeit: ja“): wird mit überlesen, sonst bliebe „Lager: –“ stehen und hieße „nicht lieferbar“
        'label'           => ['lagernd', 'vorr(?:ä|ae|a)tig', 'lieferbar(?:keit)?', 'verf(?:ü|ue)gbar(?:keit)?', '(?:lager)?bestand', 'lager(?:menge|status)?', 'availab(?:le|ility)', 'in[ _-]?stock', 'on[ _-]?hand', 'stock',
                              'dost(?:ę|e)pn\p{L}*', 'w\s+magazynie', 'na\s+(?:stanie|magazynie)', 'stan\s+magazynowy', 'inventory'],
        'label_yes'       => ['ja', 'yes', 'tak', 'true'],
        'label_no'        => ['nein', 'no', 'false', 'keiner', 'none', '0(?![\d.,–-])'],
        // Wörter, die zwischen Lieferwort und Vorbestellwort stehen dürfen, wenn ein Trennzeichen dazwischen ist („Lieferbar – jetzt nur auf Vorbestellung“)
        'only'            => ['nur', 'erst', 'only', 'tylko', 'dopiero', 'ausschlie(?:ß|ss)lich', 'lediglich', 'exclusively', 'wy(?:ł|l)(?:ą|a)cznie', 'noch'],
        'filler'          => ['jetzt', 'ab', 'aktuell', 'derzeit', 'currently', 'teraz', 'momentan', 'zurzeit', 'bereits', 'schon', 'wieder', 'already', 'again', 'ju(?:ż|z)'],
        'preposition'     => ['nach', 'auf', 'mit', 'per', 'for', 'on', 'upon', 'via', 'as', 'by', 'after', 'po', 'f(?:ü|ue)r', 'zur', 'als', 'im', 'zum', 'przy', 'na', 'w', 'do', 'in',
                              'to', 'bei', 'gegen', 'with', 'through', '(?:ü|ue)ber'],
        'article'         => ['a', 'the', 'eine[mnrs]?', 'reine[mnrs]?', 'die', 'der', 'den', 'dem'],
        'copula'          => ['m(?:ö|oe)glich', 'ist', 'sind', 'wird', 'werden', 'possible', 'is', 'are', 'open', 'jest', 's(?:ą|a)', 'mo(?:ż|z)liw\p{L}*'],
        'required'        => ['erforderlich', 'n(?:ö|oe)tig', 'notwendig', 'required', 'needed', 'necessary', 'wymagan\p{L}*', 'konieczn\p{L}*'],
        'item'            => ['artikel', 'item', 'product', 'produkt'],
        'neutral'         => ['bestellbar', 'erh(?:ä|ae)ltlich', 'orderable'],
        // Verneinung – wie die Regeln „negation“; ein verneintes Lieferwort bleibt stehen
        'negation'        => ['nicht(?!\s+(?:nur|mehr\s+lange|lange))', 'nich', 'kein\p{L}{0,3}', 'nichts', 'nirgend\p{L}*', 'nie', 'brak', 'not(?!\s+(?:only|for\s+long))', 'no', 'none', 'nothing', 'never', 'nobody',
                              '\p{L}*n[\'’]t'],
        'without'         => ['bez', 'ohne', 'without'],
        // Verneinung unmittelbar vor dem Vorbestellwort („keine Vorbestellung“, „ohne Vorbestellung“): keine Vorbestellungs-Aussage
        'negation_before' => ['kein', 'keine', 'keiner', 'no', 'not', 'nicht', 'nie', 'bez', 'ohne', 'without'],
        // „Vorbestellung nicht (mehr) nötig“, „Vorbestellung beendet“: keine Vorbestellungs-Aussage
        'not'             => ['nicht', 'not', 'no', 'nie', 'isn[\'’]t', 'aren[\'’]t'],
        'more'            => ['mehr', 'l(?:ä|ae)nger', 'longer', 'ju(?:ż|z)'],
        'done'            => ['ended', 'over', 'closed', 'finished', 'abgeschlossen', 'beendet', 'vorbei', 'unn(?:ö|oe)tig', 'unnecessary', 'zako(?:ń|n)czon\p{L}*', 'zb(?:ę|e)dn\p{L}*'],
        // Trennzeichen zwischen den Satzteilen: Strich und Komma hinter dem Lieferwort, alle hinter dem Vorbestellwort
        // (Doppelpunkt, Klammer und Schrägstrich trennen keine Satzteile – dafür gilt „im selben Satzteil“)
        'dash'            => ['\-', '–', '—', '―'],
        'comma'           => [',', ';', '|'],
        'separator'       => ['\-', '–', '—', '―', ',', '|', '!', ';'],

        // Zeile 191
        'season_yes'      => ['lieferbar', 'verf(?:ü|ue)gbar', 'available', 'in\s+stock', 'dost(?:ę|e)pn\p{L}*'],
        'season_adverb'   => ['voraussichtlich', 'vsl\.', 'vorauss\.', 'wieder', 'erst', 'again', 'expected', 'ponownie', 'znowu', 'dopiero'],
        'season'          => ['fr(?:ü|ue)hjahr', 'fr(?:ü|ue)hling', 'sommer', 'herbst', 'winter', 'spring', 'summer', 'autumn', 'fall', 'wiosn\p{L}*', 'lat(?:o|a|em)', 'lecie', 'jesie(?:ń|n)\p{L}*',
                              'zim(?:a|y|ie|ę|e|ą)'],
        'season_prefix'   => ['ab', 'im', 'in', 'zum', 'from', 'by', 'od', 'w', 'na'],
        'season_article'  => ['dem', 'the', 'kommenden', 'n(?:ä|ae)chsten', 'next', 'this', 'diesem'],
        'factory'         => ['werk', 'hersteller', 'fabrik', 'factory', 'manufacturer', 'fabryki', 'producenta'],
        'factory_prefix'  => ['ab', 'ex', 'vom', 'from', 'z', 'od'],
    ];
}

/** Die Wörter einer Liste als Auswahl */
function partSearchHintAny(array $words): string {
    return '(?:'.implode('|', $words).')';
}

/** Benannte Bausteine als (?(DEFINE)…): jeder steht nur einmal im Muster und wird mit (?&name) aufgerufen – ausgeschrieben wäre das Muster zu groß */
function partSearchHintDefine(array $groups): string {
    $define = '';
    foreach ($groups as $name => $body) $define .= '(?<'.$name.'>'.$body.')';
    return '(?(DEFINE)'.$define.')';
}

/**
 * Gemeinsame Bausteine beider Zeilen: das Vorbestellwort, ein Wort für lieferbar oder sofort, die Verneinung und der
 * Schutz verneinter Lieferwörter
 *
 * Der Schutz bildet partSearchNegation() nach: Verneinung im selben Satzteil, höchstens drei Wörter davor; ein am Wort
 * klebendes Zeichen zählt mit, ein klebender Strich nicht (den liest der Code als Satzteil-Ende). (*SKIP)(*FAIL) lässt
 * das verneinte Wort stehen, die Regeln available_no lesen es danach als „nicht lieferbar“.
 *
 * @param array<string, string[]> $w Wortlisten
 * @return array{begin: string, end: string, punct: string, groups: array<string, string>, protect: string}
 */
function partSearchHintParts(array $w): array {
    $any   = 'partSearchHintAny';
    $begin = '(?<![\p{L}\d])';
    $end   = '(?![\p{L}\d])';
    $punct = '[^\s\p{L}\d.,;!?|…–—―]';
    $glue  = '(?:(?!-(?!'.$punct.'))'.$punct.'+)?';
    $step  = '\s+(?&tok)';
    $reach = [str_repeat($step, 3).'\s+', str_repeat($step, 2).'\s+'.$glue, $step.'\s+'.$glue, '\s+'.$glue];
    return [
        'begin'   => $begin,
        'end'     => $end,
        'punct'   => $punct,
        'groups'  => [
            // mit Bindestrich angehängte Wörter gehören dazu („Pre-Order-Artikel“), ein angehängtes Lieferwort nicht („Vorbestellung-lieferbar“)
            'pre'  => $any($w['preorder']).'\p{L}*+(?:-(?!(?&word)'.$end.')\p{L}++)*+',
            'word' => $any(array_merge($w['yes'], $w['stock'], $w['now'])),
            'neg'  => $any($w['negation']),
            'tok'  => '(?!-\s)(?![^\s]*(?&pre))[^\s.,;!?|…–—―]+',
        ],
        'protect' => $begin.'(?&neg)'.$end.$punct.'*(?:'.implode('|', $reach).')(?&word)'.$end.'(*SKIP)(*FAIL)',
    ];
}

/**
 * Muster der Zeile 121: Vorbestellung
 *
 * Überlesen wird ein Wort für lieferbar oder sofort (mit Etikett davor als Einheit: „Lager: lieferbar“),
 *   (a) das vor dem Vorbestellwort steht: im selben Satzteil (höchstens acht Wörter, keine Verneinung dazwischen), vor einem
 *       Strich („Lieferbar – nur auf Vorbestellung“) oder vor einem Komma, wenn der nächste Satzteil nur die Vorbestellung nennt;
 *   (b) das hinter dem Vorbestellwort im selben Satzteil steht;
 *   (c) mit dem der Satzteil hinter dem Vorbestellwort beginnt („Vorbestellung: sofort lieferbar“);
 *   (d) das im selben Satzteil auf ein überlesenes Wort folgt („sofort ab Lager lieferbar“).
 * Keine Vorbestellungs-Aussage sind „keine/ohne Vorbestellung“, „kein Vorbestellartikel“, „Vorbestellung nicht nötig“ und
 * „Vorbestellung beendet“. „0 verfügbar“ und „Lieferbar: nein“ bleiben stehen.
 *
 * @param array<string, string[]> $w Wortlisten
 */
function partSearchHintPreorder(array $w): string {
    $p   = partSearchHintParts($w);
    $any = 'partSearchHintAny';
    $set = fn(array $signs) => '['.implode('', $signs).']';
    [$begin, $end, $punct] = [$p['begin'], $p['end'], $p['punct']];
    $not_denied = implode('', array_map(fn(string $neg) => '(?<!'.$begin.$neg.'\s)', $w['negation_before']));

    $groups = $p['groups'] + [
        'unit'   => '(?:'.$any($w['label']).'\s*[:=]\s*(?:'.$any($w['label_yes']).'|(?&word))|(?&word))',
        // das überlesene Wort: nicht „0 verfügbar“, nicht „Lieferbar: nein“
        'skip'   => $begin.'(?<!(?<![\d.,])0\s)(?<!(?<![\d.,])0)(?&unit)'.$end.'(?!\s*[:=]?\s*'.$any($w['label_no']).$end.')',
        'only'   => $any($w['only']),
        'fill'   => $any($w['filler']),
        'nowish' => '(?:'.$any($w['now']).'|(?&fill))',
        'prep'   => $any($w['preposition']),
        'art'    => $any($w['article']),
        'cop'    => $any($w['copula']),
        'req'    => $any($w['required']),
        'item'   => $any($w['item']),
        'wo'     => $any($w['without']),
        // was hinter dem Vorbestellwort steht, wenn es keine Vorbestellungs-Aussage ist: „nicht nötig“, „beendet“
        'nostmt' => '\s+(?:(?&cop)\s+)?(?:'.$any($w['not']).$end.'\s+(?:(?:'.$any($w['more']).'|(?&cop))\s+){0,2}(?&req)|'.$any($w['done']).')'.$end,
        // das Vorbestellwort als Aussage; stmtn: auch nicht unmittelbar verneint
        'stmt'   => $begin.'(?&pre)(?!(?&nostmt))',
        'stmtn'  => $begin.$not_denied.'(?&pre)(?!(?&nostmt))',
        // ein Wort der Lücke im selben Satzteil: kein Satzteil-Ende, kein einzelner Strich, keine Verneinung
        'gapw'   => '(?!-(?:\s|$))(?!\S*?'.$begin.'(?:(?&neg)|(?&wo))'.$end.')(?:[^\s.,;!?|…–—―]|(?<=\d)[.,](?=\d))++',
        // Anfang einer Vorbestellungs-Aussage hinter einem Trennzeichen („jetzt nur auf“, „als reine“) und was ihr folgen darf
        'start'  => '(?:(?:(?&nowish)|(?&only))\s+){0,3}(?:(?&prep)\s+)?(?:(?&art)\s+)?',
        'tail'   => '(?:\s+(?:(?&only)|(?&req)|(?&nowish)|(?&item))'.$end.'){0,3}',
        // ein Satzteil, der nur die Vorbestellung nennt
        'bare'   => '(?&start)'.$begin.'(?&pre)(?&tail)\s*(?:$|[.,;!?|…–—―)\]\/]|\s-(?:\s|$))',
        // weitere Lieferwörter vor dem Trennzeichen („Sofort ab Lager lieferbar – Vorbestellung“)
        'chain'  => '(?:\s+(?:(?&unit)|(?&fill)|'.$any($w['neutral']).')'.$end.'){0,2}',
    ];
    $gap = fn(int $words) => $punct.'*+(?:(?:\s+(?&gapw)){0,'.$words.'}?\s+'.$punct.'*+)?';

    $denied = $begin.'(?:(?&neg)|(?&wo))'.$end.'\s+(?&art)\s+(?&pre)(*SKIP)(*FAIL)';
    $before = '(?&skip)(?='
        .$gap(8).'(?&stmt)'
        .'|(?&chain)\s*'.$set($w['dash']).'\s*(?&start)(?&stmt)'
        .'|(?&chain)\s*'.$set($w['comma']).'\s*(?=(?&only)'.$end.'|(?&pre)\s+(?&only)'.$end.'|(?&bare))(?&start)(?&stmt)'
        .')';
    $behind = '(?&stmtn)'.$gap(12).'\K(?&skip)';
    $next   = '(?&stmtn)(?&tail)\s*'.$set($w['separator']).'\s*(?:(?:(?&fill)|(?&only)|(?&cop))'.$end.'\s+){0,3}\K(?&skip)';
    $more   = '(?!\A)\G'.$gap(12).'\K(?&skip)';

    return partSearchHintDefine($groups).implode('|', [$p['protect'], $denied, $before, $behind, $next, $more]);
}

/**
 * Muster der Zeile 191: „lieferbar ab Frühjahr“, „ab Werk lieferbar“
 *
 * Eine Jahreszeit ist kein Tag, und „ab Werk“ nennt nur, woher die Ware kommt – beides sagt nicht, dass sie jetzt da ist.
 *
 * @param array<string, string[]> $w Wortlisten
 */
function partSearchHintSeason(array $w): string {
    $p   = partSearchHintParts($w);
    $any = 'partSearchHintAny';
    [$begin, $end] = [$p['begin'], $p['end']];
    $article = '(?:'.$any($w['season_article']).'\s+){0,2}';
    $year    = '\s+(?:20)?\d{2}(?:\s*\/\s*\d{2,4})?(?!\d)';

    $groups = $p['groups'] + [
        'yes'  => $any($w['season_yes']),
        'adv'  => '(?:'.$any($w['season_adverb']).'\s+){0,2}',
        'sea'  => $any($w['season']),
        'when' => '(?:'.$any($w['season_prefix']).'\s+'.$article.'(?&sea)'.$end.'(?:'.$year.')?|(?&sea)'.$end.$year
                  .'|'.$any($w['factory_prefix']).'\s+(?:the\s+)?'.$any($w['factory']).$end.')',
    ];
    return partSearchHintDefine($groups).$p['protect'].'|'.$begin.'(?&yes)\s*[:\-–]?\s*(?&adv)(?&when)|'.$begin.'(?&when)\s+(?&adv)(?&yes)'.$end;
}

/**
 * Die erzeugten Zeilen: Nummer der Zeile → Muster
 *
 * @param array<string, string[]>|null $words andere Wortlisten (für tests/part_search/mutation.php); sonst die aus partSearchHintWords()
 */
function partSearchHintPatterns(?array $words = null): array {
    $words ??= partSearchHintWords();
    return [121 => partSearchHintPreorder($words), 191 => partSearchHintSeason($words)];
}

/** Zerlegt den Text in Datensätze; ein Zeilenumbruch in Anführungszeichen gehört zum Feld */
function partSearchHintRecords(string $text): array {
    $records = [];
    $record  = '';
    foreach (explode("\n", rtrim(str_replace("\r\n", "\n", $text), "\n")) as $line) {
        $record = $record === '' ? $line : $record."\n".$line;
        if (substr_count($record, '"') % 2 === 0) {
            $records[] = $record;
            $record = '';
        }
    }
    if ($record !== '') $records[] = $record;
    return $records;
}

if (PHP_SAPI === 'cli' && realpath($_SERVER['SCRIPT_FILENAME'] ?? '') === __FILE__) {
    $file     = dirname(__DIR__).'/backend/upstall/lxcars/company_data/part_search_hints_lxcars.csv';
    $write    = in_array('--write', $argv, true);
    $records  = partSearchHintRecords(file_get_contents($file));
    $patterns = partSearchHintPatterns();
    $failed   = false;
    $changed  = 0;

    foreach ($patterns as $id => $pattern) {
        // ein Muster, das nicht übersetzt werden kann, überspringt die Suche stillschweigend
        if (@preg_match('/'.$pattern.'/iu', '') === false) {
            fwrite(STDERR, "Zeile $id: das Muster lässt sich nicht übersetzen (".preg_last_error_msg().")\n");
            exit(1);
        }
        $found = false;
        foreach ($records as $i => $record) {
            $row = str_getcsv($record, ',', '"', '');
            if ((string)$row[0] !== (string)$id) continue;
            $found = true;
            if ($row[1] !== 'available_unknown') {
                fwrite(STDERR, "Zeile $id: erwartet wird das Feld available_unknown, gefunden {$row[1]}\n");
                exit(1);
            }
            if ($row[2] === $pattern) {
                echo "Zeile $id: passt (".strlen($pattern)." Zeichen)\n";
            } elseif ($write) {
                $row[2] = $pattern;
                $records[$i] = implode(',', array_map(fn(string $field) => preg_match('/[,"\n]/', $field) ? '"'.str_replace('"', '""', $field).'"' : $field, $row));
                $changed++;
                echo "Zeile $id: eingetragen (".strlen($pattern)." Zeichen)\n";
            } else {
                $failed = true;
                echo "Zeile $id: weicht ab – php tools/part-search-hint-patterns.php --write\n";
            }
        }
        if (!$found) {
            fwrite(STDERR, "Zeile $id fehlt in ".basename($file)."\n");
            exit(1);
        }
    }
    if ($changed > 0) {
        file_put_contents($file, implode("\n", $records)."\n");
        echo "Danach: php tools/part-search-data-version.php\n";
    }
    exit($failed ? 1 : 0);
}
