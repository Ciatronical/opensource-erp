#!/usr/bin/env php
<?php
/**
 * Online-Teilesuche: zusammengesetzte Erkennungsmuster erzeugen
 *
 * Drei Zeilen der part_search_hints_lxcars.csv (Feld available_unknown) sind zu
 * lang, um sie von Hand zu pflegen. Sie werden hier aus Wortlisten gebaut
 * (die Nummer ist die Spalte id, nicht die Zeile der Datei):
 *
 *   121  Vorbestellung: „Lieferbar auf Vorbestellung“, „Pre-order – available now“
 *        sagen nicht, dass die Ware jetzt da ist. Überlesen werden nur die Wörter
 *        für lieferbar und sofort, die zu einer Vorbestellungs-Aussage gehören –
 *        das Vorbestellwort selbst und alle Trennzeichen bleiben stehen.
 *   191  Jahreszeit, Ereignis und Werk: „lieferbar ab Frühjahr“, „lieferbar nach
 *        Weihnachten“, „lieferbar ab Werk“, „beim Hersteller verfügbar“.
 *   192  Bedingung: „Benachrichtigen, wenn verfügbar“, „Versand, sobald lieferbar“.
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
        // Vorbestellung: Wortanfang, jede Endung zählt (vorbestellbar, Vorbestellartikel, pre-orders, Pre-Order-Artikel).
        // „Vor Bestellung“ in zwei Wörtern steht bewusst nicht hier: das heißt meist „vor der Bestellung“
        'preorder'        => ['vorbestell', 'vor-bestell', 'pre-?order', 'pre\s+order', 'back-?order', 'back\s+order', 'vorreservier', 'przedsprzeda', 'vormerk', 'vorverkauf', 'pre-?sale',
                              'pre\s+sale'],
        // Frist der Vorbestellung („Vorbestellung bis 31.01.2027“, „Pre-order deadline: 31.01.“) – dieselben Wörter wie in der Regel when_skip_before,
        // die diese Frist als Zeitangabe streicht: mit ihr ist die Vorbestellung die Aussage, ein Lieferwort im nächsten Satzteil gehört dazu
        'preorder_until'  => ['bis(?:\s+zum)?', 'until', 'till', 'by', 'do', 'deadline', 'frist', 'endet(?:\s+am)?', 'ends(?:\s+on)?', 'closes(?:\s+on)?'],
        // Wörter für „lieferbar“ – dieselben, die die Regeln available_yes lesen
        'yes'             => ['verf(?:ü|ue)gbar(?!keit)\p{L}{0,2}', 'lieferbar(?!keit)\p{L}{0,2}', 'available', 'dost(?:ę|e)pn(?!o(?:ś|s)(?:ć|c))\p{L}*'],
        'stock'           => ['in[ _-]?stock', 'on\s+hand', '(?:auf|ab)\s+lager', 'vorr(?:ä|ae|a)tig\p{L}{0,2}', 'lagernd\p{L}{0,2}', 'na\s+stanie', 'w\s+magazynie'],
        // Wörter für „sofort“ – sie ergäben sonst eine Ankunft heute („sofort“ zählt wie in den Regeln auch als Wortanfang: Sofortversand)
        'now'             => ['sofort\p{L}*', 'heute', 'today', 'same\s+day', 'now', 'immediately', 'right\s+away', 'od\s+r(?:ę|e)ki', 'dzi(?:ś|s)(?:iaj)?'],
        // Etikett vor dem Lieferwort („Lager: lieferbar“, „Verfügbarkeit: ja“): wird mit überlesen, sonst bliebe „Lager: –“ stehen und hieße „nicht lieferbar“
        'label'           => ['lagernd', 'vorr(?:ä|ae|a)tig', 'lieferbar(?:keit)?', 'verf(?:ü|ue)gbar(?:keit)?', '(?:lager)?bestand', 'lager(?:menge|status)?', 'availab(?:le|ility)', 'in[ _-]?stock', 'on[ _-]?hand', 'stock',
                              'dost(?:ę|e)pn\p{L}*', 'w\s+magazynie', 'na\s+(?:stanie|magazynie)', 'stan\s+magazynowy', 'inventory'],
        'label_yes'       => ['ja', 'yes', 'tak', 'true'],
        // die Null auch vor Punkt oder Komma am Ende des Satzteils („Lagernd: 0.“, „Verfügbar: 0, Lieferzeit 3 Tage“), nicht in „0,5“ und „0-2 Tage“
        'label_no'        => ['nein', 'no', 'false', 'keiner', 'none', '0(?![\d–-])(?![.,]\d)'],
        // Werte, die nur hinter Doppelpunkt oder Gleichheitszeichen „nicht lieferbar“ heißen („Verfügbar: keine“, „Lagernd: –“)
        'label_none'      => ['kein(?:e[nrms]?)?', 'nil', 'nie', 'leer', 'out', '-', '–', '—'],
        // Wörter, die zwischen Lieferwort und Vorbestellwort stehen dürfen, wenn ein Trennzeichen dazwischen ist („Lieferbar – jetzt nur auf Vorbestellung“)
        'only'            => ['nur', 'erst', 'only', 'tylko', 'dopiero', 'ausschlie(?:ß|ss)lich', 'lediglich', 'exclusively', 'wy(?:ł|l)(?:ą|a)cznie', 'noch'],
        'filler'          => ['jetzt', 'ab', 'aktuell', 'derzeit', 'currently', 'teraz', 'momentan', 'zurzeit', 'bereits', 'schon', 'wieder', 'already', 'again', 'ju(?:ż|z)', 'danach', 'dann',
                              'then'],
        // „Lieferbar, jedoch nur auf Vorbestellung“: das Bindewort leitet die Vorbestellungs-Aussage ein
        'but'             => ['aber', 'jedoch', 'doch', 'allerdings', 'but', 'however', 'though', 'ale', 'jednak', 'lecz'],
        // „Lieferbar. Hinweis: nur auf Vorbestellung“
        'note'            => ['hinweis', 'achtung', 'note', 'uwaga'],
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
        // Trennzeichen zwischen den Satzteilen: Strich, Komma und Satzende hinter dem Lieferwort, alle hinter dem Vorbestellwort
        // (Doppelpunkt, Klammer und Schrägstrich trennen keine Satzteile – dafür gilt „im selben Satzteil“)
        'dash'            => ['\-', '–', '—', '―'],
        'comma'           => [',', ';', '|'],
        'separator'       => ['\-', '–', '—', '―', ',', '|', ';'],
        // Satzende: zählt hinter dem Lieferwort wie ein Komma und hinter dem Vorbestellwort wie die anderen Trennzeichen
        'sentence'        => ['\.', '!', '\?', '…'],

        // Zeile 191
        // dieselben Lagerwörter wie in 'stock': nur für sie gilt der Schutz der verneinten Form („Nicht auf Lager – ab Frühjahr“ bleibt „nicht lieferbar“)
        'season_yes'      => ['lieferbar', 'verf(?:ü|ue)gbar', 'available', 'in[ _-]?stock', 'on\s+hand', 'dost(?:ę|e)pn\p{L}*', '(?:auf|ab)\s+lager', 'lagernd', 'vorr(?:ä|ae)tig',
                              'w\s+magazynie', 'na\s+stanie'],
        // Wörter zwischen den Teilen der Aussage: zur Erwartung („voraussichtlich ab Frühjahr wieder lieferbar“) und zum Stand
        // („Lieferbar nur ab Werk“, „Beim Hersteller derzeit verfügbar“, „Herstellerlager: noch 12 Stück“)
        'season_adverb'   => ['voraussichtlich', 'vsl\.', 'vorauss\.', 'wieder', 'erst', 'again', 'expected', 'ponownie', 'znowu', 'dopiero',
                              'noch', 'nur', 'derzeit', 'aktuell', 'momentan', 'zurzeit', 'zur\s+zeit', 'bereits', 'schon', 'currently', 'still', 'already', 'only', 'just',
                              'obecnie', 'aktualnie', 'jeszcze', 'ju(?:ż|z)', 'tylko'],
        'season'          => ['fr(?:ü|ue)hjahr', 'fr(?:ü|ue)hling', 'sommer', 'herbst', 'winter', 'spring', 'summer', 'autumn', 'fall', 'wiosn\p{L}*', 'lat(?:o|a|em)', 'lecie', 'jesie(?:ń|n)\p{L}*',
                              'zim(?:a|y|ie|ę|e|ą)', 'sp(?:ä|ae)t(?:sommer|herbst|winter|jahr)', 'fr(?:ü|ue)h(?:sommer|herbst|winter)', 'hochsommer', 'vorfr(?:ü|ue)hling'],
        // was an der Jahreszeit hängen darf: „Sommeranfang“, „Frühlingsbeginn“, „Wintersaison“
        'season_suffix'   => ['anfang', 'beginn', 'ende', 'mitte', 'saison'],
        // Ereignis statt Jahreszeit: „nach Weihnachten“, „nach den Betriebsferien“, „nach Wareneingang“, „im neuen Jahr“.
        // „Zahlungseingang“ steht bewusst nicht hier: „lieferbar nach Zahlungseingang“ heißt, die Ware ist da
        'event'           => ['weihnacht\p{L}*', 'ostern', 'pfingsten', 'neujahr', 'silvester', 'jahreswechsel', 'feiertag\p{L}*', '\p{L}*ferien', 'betriebsurlaub', 'betriebsruhe', 'inventur',
                              'wareneingang', 'zulauf', 'eintreffen', 'saison(?:beginn|start|anfang)?', '(?:neuen|n(?:ä|ae)chste[mn]|kommende[mn])\s+jahr', 'christmas', 'easter', 'holidays?',
                              '(?:new|next)\s+year', 'season', '(?:ś|s)wi(?:ę|e)tach', '(?:nowym|przysz(?:ł|l)ym)\s+roku', 'erscheinen', 'erscheinungstermin', 'release',
                              'verkaufsstart', 'produktionsstart', 'markteinf(?:ü|ue)hrung'],
        // „während“ und „during“ stehen bewusst nicht hier: „lieferbar während der Feiertage“ heißt, es wird geliefert
        'season_prefix'   => ['ab', 'im', 'in', 'zum', 'from', 'by', 'od', 'w', 'na', 'zur', 'nach', 'after', 'po', 'as\s+of', 'starting', 'beginning'],
        // Verhältniswörter, die einen Beginn nennen („ab Frühjahr“, „nach Wareneingang“, „zur Saison“ – anders als „im Winter“): daneben meint
        // auch ein Sofort-Wort den Zeitpunkt, nicht jetzt („Sofort lieferbar nach Wareneingang“, „Ab Frühjahr sofort lieferbar“)
        'season_from'     => ['ab', 'from', 'od', 'nach', 'after', 'po', 'as\s+of', 'starting', 'beginning', 'zum', 'zur'],
        'season_article'  => ['dem', 'the', 'kommenden', 'n(?:ä|ae)chsten', 'next', 'this', 'diesem', 'den', 'der', 'anfang', 'mitte', 'ende', 'early', 'late', 'mid', 'wczesn\p{L}*',
                              'p(?:ó|o)(?:ź|z)n\p{L}*'],
        // ohne Verhältniswort: „dostępny latem“, „available next year“
        'season_bare'     => ['wiosną', 'latem', 'jesienią', 'zimą', 'next\s+year', 'n(?:ä|ae)chstes\s+jahr'],
        // die Ware liegt beim Hersteller oder beim Vorlieferanten, nicht beim Händler („Zentrallager“ ist das Lager des Händlers und steht nicht hier)
        'factory'         => ['werk(?:s?lager)?', 'hersteller(?:s|lager)?', 'fabrik', 'factory', 'manufacturer', 'fabryki', 'producenta', 'works', 'lieferant(?:en)?(?:lager)?', 'supplier', 'fabryce'],
        'factory_prefix'  => ['ab', 'ex', 'vom', 'from', 'z', 'od', 'beim', 'bei', 'at', 'u', 'w', 'im'],
        'factory_article' => ['the', 'dem', 'der'],
        // Lagerwort am Hersteller: „Hersteller-Lager: lieferbar“, „Herstellerbestand: verfügbar“, „Supplier stock: available“
        'factory_stock'   => ['lager', 'bestand', 'stock', 'warehouse'],
        // Stückwort einer Menge, die zur Aussage gehört: „12 Stück ab Werk lieferbar“, „Herstellerlager: 12 Stück“
        'piece'           => ['st(?:ü|ue)ck', 'stk\.?', 'szt\.?', 'pcs\.?', 'pieces?'],

        // Zeile 192
        // Bedingung vor dem Lieferwort: „wenn verfügbar“, „sobald wieder auf Lager“, „when available“. „solange“ und „while“ stehen bewusst
        // nicht hier: „solange Vorrat reicht“ heißt, die Ware ist da
        'condition'        => ['sobald', 'wenn', 'falls', 'sofern', 'ob', 'when', 'whenever', 'once', 'if', 'whether', 'as\s+soon\s+as', 'gdy', 'kiedy', 'jak\s+tylko', 'je(?:ś|s)li'],
        // Bedingung hinter dem Lieferwort, die für sich schon „noch nicht“ heißt: „lieferbar, sobald Ware eintrifft“
        'condition_strong' => ['sobald', 'as\s+soon\s+as', 'once', 'jak\s+tylko'],
        // Bestellen und Bezahlen sind keine Bedingung an den Bestand: „lieferbar, wenn heute bestellt“, „lieferbar, sobald bezahlt“
        'condition_order'  => ['bestell\p{L}*', 'order\p{L}*', 'zam(?:ó|o)wi\p{L}*', 'bezahl\p{L}*', 'zahlung\p{L}*', 'pa(?:y|id)\p{L}*'],
        // … es sei denn, im selben Satzteil trifft etwas ein: dann ist das Bestellwort die Bestellung beim Lieferanten, und die Bedingung hängt
        // am Bestand („lieferbar, sobald die bestellte Ware eintrifft“, „available once our order arrives“)
        'condition_arrival' => ['eintrifft', 'eintreffen', 'eingetroffen', 'ankomm(?:t|en)(?!\p{L})', 'angekommen', 'liefert(?!\p{L})', 'geliefert',
                                'bestellte[nrs]?\s+\p{L}', 'arrive[sd]?(?!\p{L})', 'ordered\s+(?:goods|items|parts|stock)', 'dotrze(?!\p{L})',
                                'zam(?:ó|o)wion\p{L}*\s+towar\p{L}*'],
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
 * zero und none schützen ein Lieferwort, das die Regeln available_no als „nicht lieferbar“ lesen: „0 auf Lager“, „Lieferbar: nein“,
 * „Verfügbar: keine“ – zero steht vor dem Wort, none dahinter.
 *
 * @param array<string, string[]> $w Wortlisten
 * @return array{begin: string, end: string, punct: string, groups: array<string, string>, protect: string, zero: string, none: string}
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
            'tok'  => '(?!-\s)(?![^\s]*(?&pre))(?:[^\s.,;!?|…–—―]|(?<=\d)–(?=\d))+(?:(?<=\d)\s+(?:bis|to|do)\s+\d{1,5}(?![\p{L}\d]))?',
        ],
        'protect' => $begin.'(?&neg)'.$end.$punct.'*(?:'.implode('|', $reach).')(?&word)'.$end.'(*SKIP)(*FAIL)',
        'zero'    => '(?<!(?<![\d.,])0\s)(?<!(?<![\d.,])0\s[x×]\s)',
        'none'    => '(?!\s*[:=]?\s*'.$any($w['label_no']).$end.')(?!\s*[:=]\s*'.$any($w['label_none']).$end.')',
    ];
}

/**
 * Muster der Zeile 121: Vorbestellung
 *
 * Überlesen wird ein Wort für lieferbar oder sofort (mit Etikett davor als Einheit: „Lager: lieferbar“),
 *   (a) das vor dem Vorbestellwort steht: im selben Satzteil (höchstens acht Wörter, keine Verneinung dazwischen), vor einem
 *       Strich („Lieferbar – nur auf Vorbestellung“) oder vor Komma oder Satzende, wenn der nächste Satzteil nur die Vorbestellung
 *       nennt („Lieferbar. Nur auf Vorbestellung.“, „In stock, but pre-order only“, „Lieferbar. Hinweis: nur auf Vorbestellung“);
 *   (b) das hinter dem Vorbestellwort im selben Satzteil steht;
 *   (c) mit dem der Satzteil hinter dem Vorbestellwort beginnt („Vorbestellung: sofort lieferbar“, „Pre-order. In stock.“) – auch
 *       hinter einer Frist („Vorbestellung bis 31.01.2027 – lieferbar“, „Lieferbar. Vorbestellung bis 31.01.2027“);
 *   (d) das im selben Satzteil auf ein überlesenes Wort folgt („sofort ab Lager lieferbar“) oder unmittelbar hinter dem
 *       Satzende („Pre-order now. In stock.“).
 * Keine Vorbestellungs-Aussage sind „keine/ohne Vorbestellung“, „kein Vorbestellartikel“, „Vorbestellung nicht nötig“ und
 * „Vorbestellung beendet“. „0 verfügbar“, „Lieferbar: nein“ und „Verfügbar: keine“ bleiben stehen.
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
        // das überlesene Wort: nicht „0 verfügbar“, nicht „Lieferbar: nein“, nicht „Verfügbar: keine“. Den Wert hinter dem Doppelpunkt liest die
        // Regel für „nicht lieferbar“ nur an einem Lieferwort, nicht an „sofort“ – „ab sofort: nie w magazynie“ bleibt deshalb überlesbar
        'lword'  => $any(array_merge($w['yes'], $w['stock'])),
        'skip'   => $begin.'(?<!(?<![\d.,])0\s)(?<!(?<![\d.,])0)(?!(?:'.$any($w['label']).'\s*[:=]\s*)?(?&lword)'.$end.'\s*[:=]\s*'.$any($w['label_none']).$end.')(?&unit)'.$end
                    .'(?!\s*[:=]?\s*'.$any($w['label_no']).$end.')',
        'only'   => $any($w['only']),
        'fill'   => $any($w['filler']),
        'nowish' => '(?:'.$any($w['now']).'|(?&fill))',
        'prep'   => $any($w['preposition']),
        'art'    => $any($w['article']),
        'cop'    => $any($w['copula']),
        'req'    => $any($w['required']),
        'item'   => $any($w['item']),
        'wo'     => $any($w['without']),
        'but'    => $any($w['but']),
        // was hinter dem Vorbestellwort steht, wenn es keine Vorbestellungs-Aussage ist: „nicht nötig“, „beendet“
        'nostmt' => '\s+(?:(?&cop)\s+)?(?:'.$any($w['not']).$end.'\s+(?:(?:'.$any($w['more']).'|(?&cop))\s+){0,2}(?&req)|'.$any($w['done']).')'.$end,
        // das Vorbestellwort als Aussage; stmtn: auch nicht unmittelbar verneint
        'stmt'   => $begin.'(?&pre)(?!(?&nostmt))',
        'stmtn'  => $begin.$not_denied.'(?&pre)(?!(?&nostmt))',
        // ein Wort der Lücke im selben Satzteil: kein Satzteil-Ende, kein einzelner Strich, keine Verneinung
        'gapw'   => '(?!-(?:\s|$))(?!\S*?'.$begin.'(?:(?&neg)|(?&wo))'.$end.')(?:[^\s.,;!?|…–—―]|(?<=\d)[.,–](?=\d))++(?:(?<=\d)\s+(?:bis|to|do)\s+\d{1,5}(?![\p{L}\d]))?',
        // was hinter dem Trennzeichen vor der Aussage stehen darf: ein Zeichen („✔“, „(“) und ein Hinweiswort („Hinweis: nur auf Vorbestellung“)
        'lead'   => '(?:'.$punct.'++\s*)?(?:'.$any($w['note']).'\s*:\s*)?',
        // Anfang einer Vorbestellungs-Aussage hinter einem Trennzeichen („jetzt nur auf“, „als reine“, „jedoch nur auf“) und was ihr folgen darf
        'start'  => '(?:(?&but)\s+)?(?:(?:(?&nowish)|(?&only))\s+){0,3}(?:(?&prep)\s+)?(?:(?&art)\s+)?',
        // Frist hinter dem Vorbestellwort („bis 31.01.2027“, „möglich bis Ende Januar“, „deadline: 31.01.“): bis zu drei Wörter für den Tag,
        // kein Verhältniswort und kein Lieferwort darunter („Vorbestellung bis 31.01. für das Folgemodell“ ist keine solche Aussage);
        // davor und dahinter je bis zu zwei Hilfswörter („ist bis 31.01. möglich“, „is open until 31.01.“)
        'due'    => '(?:\s+(?&cop)'.$end.'){0,2}\s+'.$any($w['preorder_until']).$end.'\s*:?(?:\s+(?!(?:(?&prep)|(?&word))'.$end.')(?:\d{1,2}\.(?=\s+[\p{L}\d])|(?&gapw))){1,3}?'
                    .'(?:\s+(?&cop)'.$end.'){0,2}',
        'tail'   => '(?:\s+(?:(?&only)|(?&req)|(?&nowish)|(?&item))'.$end.'){0,3}(?&due)?',
        // ein Satzteil, der nur die Vorbestellung nennt
        'bare'   => '(?&start)'.$begin.'(?&pre)(?&tail)\s*(?:$|[.,;!?|…–—―)\]\/]|\s-(?:\s|$))',
        // weitere Lieferwörter vor dem Trennzeichen („Sofort ab Lager lieferbar – Vorbestellung“)
        'chain'  => '(?:\s+(?:(?&unit)|(?&fill)|'.$any($w['neutral']).')'.$end.'){0,2}',
    ];
    $gap = fn(int $words) => $punct.'*+(?:(?:\s+(?&gapw)){0,'.$words.'}?\s+'.$punct.'*+)?';

    $denied = $begin.'(?:(?&neg)|(?&wo))'.$end.'\s+(?&art)\s+(?&pre)(*SKIP)(*FAIL)';
    $before = '(?&skip)(?='
        .$gap(8).'(?&stmt)'
        .'|(?&chain)\s*'.$set($w['dash']).'\s*(?&lead)(?&start)(?&stmt)'
        .'|(?&chain)\s*'.$set(array_merge($w['comma'], $w['sentence'])).'++\s*(?&lead)(?=(?:(?&but)\s+)?(?&only)'.$end.'|(?&pre)\s+(?&only)'.$end.'|(?&bare))(?&start)(?&stmt)'
        .')';
    $behind = '(?&stmtn)'.$gap(12).'\K(?&skip)';
    // hinter einem Trennzeichen: „Vorbestellung – jetzt lieferbar“
    $across = fn(array $signs) => '\s*'.$set($signs).'++\s*(?:'.$punct.'++\s*)?(?:(?:(?&fill)|(?&only)|(?&cop)|(?&but))'.$end.'\s+){0,3}';
    $next   = '(?&stmtn)(?&tail)'.$across(array_merge($w['separator'], $w['sentence'])).'\K(?&skip)';
    // nach einem überlesenen Wort: im selben Satzteil oder unmittelbar hinter dem Satzende („Pre-order now. In stock.“). Hinter einem Komma
    // nicht: „Vorbestellbar ab sofort, lieferbar ab 15.01.2027“ bleibt lieferbar ab dem Datum
    $more   = '(?!\A)\G(?:'.$gap(12).'|'.$across($w['sentence']).')\K(?&skip)';

    return partSearchHintDefine($groups).implode('|', [$p['protect'], $denied, $before, $behind, $next, $more]);
}

/**
 * Muster der Zeile 191: „lieferbar ab Frühjahr“, „lieferbar nach Weihnachten“, „ab Werk lieferbar“, „beim Hersteller verfügbar“
 *
 * Eine Jahreszeit oder ein Ereignis ist kein Tag, und „ab Werk“ oder „beim Hersteller“ nennt nur, wo die Ware liegt – beides
 * sagt nicht, dass sie jetzt beim Händler da ist. Hinter Komma, senkrechtem Strich, Klammer oder Schrägstrich zählt die Angabe
 * nur, wenn der Satzteil mit ihr endet („Lieferbar, ab Werk“; nicht „Lieferbar, im Sommer geschlossen“).
 * Eine Menge mit Stückwort vor der Aussage gehört dazu („12 Stück ab Werk lieferbar“), ebenso die Menge am Lager des Herstellers
 * („Herstellerlager: 12 Stück“, „Auf Lager: 12 (beim Hersteller)“). „0 lieferbar“, „Lieferbar: nein“ und „Verfügbar: keine“ bleiben stehen.
 * Ein Wort für sofort unmittelbar vor der Zeitangabe meint ihren Zeitpunkt, nicht jetzt, und wird mit überlesen („Lieferung
 * sofort nach Wareneingang“, „Sofort nach Weihnachten lieferbar“); nennt die Zeitangabe einen Beginn („ab“, „nach“, „zur“), gilt
 * das auch mit dem Lieferwort dazwischen („Sofort lieferbar nach Wareneingang“, „Ab Frühjahr sofort lieferbar“). Sonst bleibt ein
 * Sofort-Wort stehen: „Im Winter sofort lieferbar“ und „Sofort lieferbar ab Werk Hamburg“ sind lieferbar.
 *
 * @param array<string, string[]> $w Wortlisten
 */
function partSearchHintSeason(array $w): string {
    $p   = partSearchHintParts($w);
    $any = 'partSearchHintAny';
    [$begin, $end] = [$p['begin'], $p['end']];
    $article = '(?:'.$any($w['season_article']).'(?:\s+|-)){0,2}';
    $year    = '\s+(?:20)?\d{2}(?:\s*\/\s*\d{2,4})?(?!\d)';
    $close   = '(?=\s*(?:$|[.,;!?|…–—―)\]\/]|\s-(?:\s|$)))';

    $timed   = fn(string $list) => $any($w[$list]).'\s+'.$article.'(?&sea)'.$end.'(?:'.$year.')?';
    // eine Menge über null mit Stückwort („12 Stück“, „> 10 Stk.“) und eine Zahl, an der das Stückwort fehlen darf
    $number  = '(?:[>≥~]\s*)?[1-9]\d{0,4}(?:[\-–][1-9]\d{0,4}|\s+(?:bis|to|do)\s+[1-9]\d{0,4})?';
    $pieces  = $number.'\s*'.$any($w['piece']).$end;
    $count   = $number.'(?:\s*'.$any($w['piece']).')?'.$end;
    // die Menge vor der Aussage gehört dazu: „12 Stück ab Werk lieferbar“ sind zwölf Stück beim Werk – nicht die Menge am Etikett davor
    // („In stock: 20 Stk. lieferbar ab Werk“ sind zwanzig Stück am Lager)
    $some    = '(?:(?<![:=\-–])(?<![:=]\s)(?<!\sbis\s)(?<!\sto\s)(?<!\sdo\s)'.$pieces.'\s+)?';
    // die Menge mitten in der Aussage: „Auf Lager: 12 Stück ab Werk“, „Verfügbar: nur 3 Stück beim Hersteller“
    $amount  = '(?:(?&adv)'.$count.'\s+)?';
    // Anfang eines Satzteils: Textanfang oder hinter einem Satzzeichen
    $first   = '(?:^|(?<=[.,;:!?|(\[–—…\/])|(?<=[.,;:!?|(\[–—…\/]\s)|(?<=\s-\s))';

    $groups = $p['groups'] + [
        // nicht „0 lieferbar“, nicht „Lieferbar: nein“ – das bleibt „nicht lieferbar“
        'yes'  => $p['zero'].$any($w['season_yes']).$p['none'],
        'adv'  => '(?:'.$any($w['season_adverb']).'\s+){0,2}',
        'sea'  => '(?:'.$any($w['season']).'(?:s?'.$any($w['season_suffix']).')?|'.$any($w['event']).')',
        'fac'  => $any($w['factory']),
        // das Lager des Herstellers als Etikett: „Herstellerlager“, „Hersteller-Lager“, „Herstellerbestand“, „Supplier stock“ – steht das Lagerwort
        // davor („Lager des Herstellers“, „Stan u producenta“), reicht das Wort für den Hersteller selbst
        'flab' => '(?&fac)(?:(?:-|\s+)?'.$any($w['factory_stock']).')?',
        'nw'   => $any($w['now']),
        // Zeitangabe mit Verhältniswort („ab Frühjahr 2027“, „im Winter“) und die mit einem Beginn („ab Frühjahr“, „nach Wareneingang“)
        'ptim' => $timed('season_prefix'),
        'atim' => $timed('season_from'),
        // „at factory price“ ist ein Preis, kein Ort
        'when' => '(?:(?&ptim)|(?&sea)'.$end.$year.'|'.$any($w['season_bare']).$end
                  .'|'.$any($w['factory_prefix']).'(?:\s+|-)(?:'.$any($w['factory_article']).'\s+)?(?&fac)'.$end.'(?!\s+prices?'.$end.'))',
    ];
    // was am Etikett für das Lager des Herstellers steht: „verfügbar“, „sofort lieferbar“, „available now“, „sofort“
    $said = '(?:(?:(?&nw)'.$end.'\s+)?(?&yes)'.$end.'(?:\s+(?:ab\s+)?(?&nw)'.$end.')?|(?&nw)'.$end.')';
    // „sofort nach Wareneingang“: ein Sofort-Wort unmittelbar vor der Zeitangabe gehört zu ihr
    $soon = '(?:(?&nw)'.$end.'\s+(?=(?&ptim)))?';
    // der Ort allein: „ab Werk“, „beim Hersteller“, „from the supplier“
    $place = $any($w['factory_prefix']).'(?:\s+|-)(?:'.$any($w['factory_article']).'\s+)?(?&fac)'.$end.'(?!\s+prices?'.$end.')';
    return partSearchHintDefine($groups).implode('|', [
        $p['protect'],
        // „Verfügbar beim Hersteller: sofort lieferbar“, „Lieferbar ab Werk: 5 Stück sofort“: was hinter dem Doppelpunkt steht, gilt für das
        // Lager des Herstellers – wie am Etikett „Herstellerlager: sofort lieferbar“
        $begin.$some.'(?&yes)\s*[:\-–—]?\s*'.$amount.'(?&adv)'.$place.'\s*[:=]\s*(?&adv)(?:'.$said.'|'.$count.'(?:\s+(?&adv)'.$said.')?)',
        // „Lieferbar ab Werk“, „Auf Lager: 12 Stück ab Werk“, „Auf Lager: 12 Stück ab Werk lieferbar“
        $begin.$some.'(?&yes)\s*:?\s*'.$amount.'(?&adv)'.$soon.'(?&when)(?:\s+(?&adv)(?&yes)'.$end.')?',
        // „Lieferbar – ab Werk“; mit eigenem Lieferwort dahinter sind es zwei Aussagen („2 in stock – beim Hersteller verfügbar“)
        $begin.$some.'(?&yes)\s*[\-–—]\s*'.$amount.'(?&adv)'.$soon.'(?&when)(?!\s+(?&adv)(?&yes)'.$end.')',
        // „Lieferbar, ab Werk“, „Auf Lager: 12 (beim Hersteller)“, „Verfügbar: ja (ab Werk)“
        $begin.$some.'(?&yes)(?:\s*[:=]?\s*'.$count.'|\s*[:=]\s*'.$any($w['label_yes']).$end.')?\s*[,;|(\[\/]\s*(?&adv)'.$soon.'(?&when)'.$close,
        // „Ab Werk lieferbar“, „12 Stück ab Werk lieferbar“, „Ab Frühjahr wieder lieferbar“
        $begin.$some.$soon.'(?&when)\s*[:\-–—]?\s*(?&adv)(?&yes)'.$end,
        // „Beim Hersteller noch 5 Stück verfügbar“, „Ab Werk – 12 Stück lieferbar“: die Menge hinter dem Ort gehört zur Aussage, wenn der
        // Satzteil mit dem Ort beginnt („10 Stück sind beim Hersteller 5 auf Lager“ und „20 Stück beim Hersteller – 12 in stock“ sind zwei)
        $first.'(?&adv)'.$place.'\s*[:\-–—]?\s*(?&adv)'.$count.'\s+(?&adv)(?&yes)'.$end,
        // „Herstellerlager: verfügbar“, „Supplier stock: available“, „Herstellerlager: 12 Stück“, „Lieferant: 12 Stück verfügbar“
        $begin.'(?:'.$any($w['factory_prefix']).'\s+(?:'.$any($w['factory_article']).'\s+)?)?(?&flab)'.$end.'\s*[:=]\s*(?&adv)(?:'.$said.'|'.$count.'(?:\s+(?&adv)'.$said.')?)',
        // „Nach Wareneingang sofort lieferbar“, „Ab Frühjahr sofort lieferbar“
        $begin.'(?&atim)\s+(?&adv)(?&nw)'.$end.'\s+(?&yes)'.$end,
        // „Sofort lieferbar nach Wareneingang“: das Lieferwort überliest die zweite Zeile
        $begin.'(?&nw)'.$end.'(?=\s+(?&yes)\s+(?&adv)(?&atim))',
        // „Lieferung sofort nach Wareneingang“, „Versand sofort nach Erscheinen“
        $begin.'(?&nw)'.$end.'(?=\s+(?&ptim))',
    ]);
}

/**
 * Muster der Zeile 192: Bedingung – „Benachrichtigen, wenn verfügbar“, „Versand, sobald wieder auf Lager“, „Ships when available“
 *
 * Ein Lieferwort hinter „wenn“, „sobald“, „when“ sagt, was sein wird, nicht was ist. Überlesen wird
 *   (a) das Lieferwort hinter der Bedingung im selben Satzteil (höchstens fünf Wörter dazwischen, keine Verneinung);
 *   (b) ein Lieferwort unmittelbar vor einer solchen Bedingung („Lieferbar, wenn wieder auf Lager“);
 *   (c) ein Lieferwort unmittelbar vor „sobald“, „as soon as“, „once“ („Lieferbar, sobald Ware eintrifft“);
 *   (d) ein Sofort-Wort bis zu drei Wörter vor einer Bedingung mit Lieferwort („Sofortiger Versand, sobald lieferbar“);
 *   (e) was im selben Satzteil oder hinter einem Komma auf ein überlesenes Wort folgt („Sobald verfügbar, Versand sofort“).
 * Keine Bedingung an den Bestand ist Bestellen oder Bezahlen: „Lieferbar, wenn heute bestellt“ und „Lieferbar, sobald bezahlt“
 * bleiben lieferbar. Ein verneintes Lieferwort bleibt stehen, ebenso „0 verfügbar“ und „Verfügbar: nein“.
 *
 * @param array<string, string[]> $w Wortlisten
 */
function partSearchHintCondition(array $w): string {
    $p   = partSearchHintParts($w);
    $any = 'partSearchHintAny';
    [$begin, $end] = [$p['begin'], $p['end']];
    // eine Spanne ist ein Wort: „40–47“, „40 bis 47“
    $range = '(?:(?<=\d)\s+(?:bis|to|do)\s+\d{1,5}(?![\p{L}\d]))?';
    $token = '(?:[^\s.,;!?|…–—―]|(?<=\d)–(?=\d))+'.$range;
    $inner = '(?:[^\s.,;!?|…–—―()\[\]]|(?<=\d)–(?=\d))+'.$range;

    $groups = $p['groups'] + [
        'cond' => $any($w['condition']),
        'soon' => $any($w['condition_strong']),
        // im Satzteil hinter der Bedingung steht kein Wort für bestellen oder bezahlen
        // (das Bestellwort wird nicht über eine Klammer hinweg gesucht: „sobald wieder da (20 Stück bestellt)“ nennt die Bestellung beim Lieferanten)
        'free' => '(?!(?!(?:\s+'.$token.'){0,6}?\s+'.$any($w['condition_arrival']).')(?:\s+'.$inner.'){0,6}?\s+'.$any($w['condition_order']).')',
        // die Wörter zwischen Bedingung und Lieferwort
        'cgap' => '(?:\s+(?!(?&neg)'.$end.')'.$token.'){0,5}?',
        'nw'   => $any($w['now']),
        // das überlesene Wort: nicht „0 verfügbar“, nicht „Verfügbar: nein“ – das bleibt „nicht lieferbar“. Den Wert hinter dem Doppelpunkt
        // lesen die Regeln für „nicht lieferbar“ nur an einem Lieferwort: ein Wort für sofort davor bleibt überlesbar („Lagernd sofort: nein“)
        'lw'   => $p['zero'].'(?:'.$any(array_merge($w['yes'], $w['stock'])).$end.$p['none'].'|(?&nw)'.$end.')',
    ];
    return partSearchHintDefine($groups).implode('|', [
        $p['protect'],
        $begin.'(?&cond)'.$end.'(?&free)(?&cgap)\s+\K(?&lw)',
        $begin.'(?&lw)(?=\s*,?\s*(?&cond)'.$end.'(?&free)(?&cgap)\s+(?&word)'.$end.')',
        $begin.'(?&lw)(?=\s*,?\s*(?&soon)'.$end.'(?&free))',
        $begin.'(?&nw)'.$end.'(?=(?:\s+'.$token.'){1,3}\s*,?\s*(?&cond)'.$end.'(?&free)(?&cgap)\s+(?&word)'.$end.')',
        '(?!\A)\G\s*,?(?&cgap)\s+\K(?&lw)',
    ]);
}

/**
 * Die erzeugten Zeilen: Nummer der Zeile → Muster
 *
 * @param array<string, string[]>|null $words andere Wortlisten (für tests/part_search/mutation.php); sonst die aus partSearchHintWords()
 */
function partSearchHintPatterns(?array $words = null): array {
    $words ??= partSearchHintWords();
    return [121 => partSearchHintPreorder($words), 191 => partSearchHintSeason($words), 192 => partSearchHintCondition($words)];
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
    $text     = file_get_contents($file);
    // geschrieben wird mit Unix-Zeilenenden; eine Datei mit anderen Zeilenenden würde dabei als Ganzes umgeschrieben
    if ($write && str_contains($text, "\r")) {
        fwrite(STDERR, basename($file).": die Datei hat Windows-Zeilenenden – erst in Unix-Zeilenenden umwandeln\n");
        exit(1);
    }
    $records  = partSearchHintRecords($text);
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
                $line = implode(',', array_map(fn(string $field) => preg_match('/[,"\n]/', $field) ? '"'.str_replace('"', '""', $field).'"' : $field, $row));
                // Das Update liest mit den Vorgaben von fgetcsv() (Rückstrich als Fluchtzeichen), die Tests ohne Fluchtzeichen:
                // beide müssen dieselben Spalten ergeben – sonst wird nichts geschrieben
                foreach (['', '\\'] as $escape) {
                    if (str_getcsv($line, ',', '"', $escape) !== $row) {
                        fwrite(STDERR, "Zeile $id: das Muster lässt sich nach dem Schreiben nicht eindeutig zurücklesen (Rückstrich vor Anführungszeichen?) – nichts geschrieben\n");
                        exit(1);
                    }
                }
                $records[$i] = $line;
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
