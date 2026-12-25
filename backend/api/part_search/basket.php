<?php
// backend/api/part_search/basket.php
//
// Online-Teilesuche: Bestellkorb. Übernommene Teile sammeln sich je Lieferant,
// bis bestellt wird; „Bestellen“ legt die Lieferantenbestellung an. Gerechnet
// wird in der Datenbank (part_search_basket_*_lxcars in
// backend/upstall/lxcars/company_schema.sql), hier steht nur der Zugang.
// Beschreibung: dev/teilesuche.md

/**
 * Führt eine Aktion am Bestellkorb aus und antwortet mit dem neuen Stand
 *
 * Meldungen der Datenbankfunktionen („Eine Bestellung geht an genau einen
 * Lieferanten.“) sind für den Benutzer geschrieben und gehen als Fehlertext
 * hinaus. Fehlt das Datenbank-Update, scheitert die Abfrage an der fehlenden
 * Funktion — die Oberfläche bietet das Update dann von sich aus an.
 * Steuerzeichen (vor allem das NUL-Zeichen) werden aus allen Texten der Eingabe entfernt,
 * Verklemmung und Sperrzeit ergeben die Meldung, dass der Korb gerade von jemand anderem geändert wurde.
 *
 * @param string $action add, update, delete, move, move_suggested, order, revert
 * @param array $input Angaben zur Aktion
 * @param int|null $employee handelnder Mitarbeiter
 */
function partSearchBasketAct(string $action, array $input, ?int $employee): void {
    $db = DbhCompany::begin();
    partSearchAssertEnabled($db);
    try {
        $row = $db->getOne('SELECT part_search_basket_act_lxcars(:action, CAST(:data AS jsonb), CAST(:employee AS integer)) AS answer',
                           [':action' => $action, ':data' => json_encode((object)partSearchBasketClean($input), JSON_UNESCAPED_UNICODE | JSON_INVALID_UTF8_SUBSTITUTE), ':employee' => $employee]);
    } catch (PDOException $e) {
        $state = (string)($e->errorInfo[0] ?? '');
        // Verklemmung (40P01) oder Sperrzeit überschritten (55P03): ein anderer hat gleichzeitig am Korb gearbeitet
        if (in_array($state, ['40P01', '55P03'], true)) {
            resultInfo(false, 'PART_SEARCH_BASKET', 'Der Bestellkorb wurde gerade von jemand anderem geändert. Bitte noch einmal versuchen.');
            return;
        }
        if ($state !== 'P0001') throw $e;
        resultInfo(false, 'PART_SEARCH_BASKET', partSearchBasketDbMessage((string)($e->errorInfo[2] ?? '')) ?? 'Die Aktion am Bestellkorb ist gescheitert.');
        return;
    }
    resultInfo(true, '', json_decode($row['answer'], true));
}

/**
 * Alle Texte einer Eingabe (auch geschachtelt, auch die Schlüssel) von Steuerzeichen befreien, bevor sie in die Datenbank gehen:
 * das NUL-Zeichen kann PostgreSQL nicht speichern (sonst käme ein roher Datenbankfehler), die übrigen Steuerzeichen
 * außer Tabulator und Zeilenwechsel gehören in keinen Text des Korbs. Eine einzige Stelle für alle Aufrufe.
 */
function partSearchBasketClean($value) {
    if (is_string($value)) return preg_replace('/[\x00-\x08\x0B\x0C\x0E-\x1F\x7F]/', '', $value);
    if (!is_array($value)) return $value;
    $out = [];
    foreach ($value as $key => $item) $out[is_string($key) ? partSearchBasketClean($key) : $key] = partSearchBasketClean($item);
    return $out;
}

/**
 * Meldung einer Datenbankfunktion aus dem Fehlertext des Servers lesen: der Text hinter dem Präfix bis zum
 * Zeilenende. Der Präfix heisst je nach Sprache des Servers ERROR, FEHLER usw. und es folgen Zeilen wie
 * CONTEXT/KONTEXT; beides gehört nicht in die Meldung. Ohne erkennbaren Präfix: null.
 */
function partSearchBasketDbMessage(string $text): ?string {
    return preg_match('/^[^:\r\n]{1,24}:\s+(.+?)(\R|$)/u', $text, $m) ? $m[1] : null;
}

/**
 * Bestellkorb laden: je Lieferant die offenen Zeilen mit Summe, Mindestbestellwert,
 * erwarteter Ankunft und Ausweichmöglichkeiten, dazu die letzten Bestellungen und
 * die Arbeitstage der nächsten Wochen (für „gebraucht bis“)
 *
 * @param int $data['days'] wie viele Tage zurück die Bestellungen gezeigt werden (Vorgabe 14)
 * @testdata {}
 */
function getPartSearchBasket($data) {
    permit(['sales_order_edit', 'purchase_order_edit'], false);
    $db = DbhCompany::begin();
    partSearchAssertEnabled($db);
    $row = $db->getOne('SELECT part_search_basket_overview_lxcars(CAST(:days AS integer)) AS basket', [':days' => max(1, min(365, (int)($data['days'] ?? 14)))]);
    resultInfo(true, '', ['basket' => json_decode($row['basket'], true)]);
}

/**
 * Übernommenes Teil in den Bestellkorb legen
 *
 * Gibt es für die Auftragsposition schon eine offene Zeile, wird sie ersetzt.
 *
 * @param int $data['source_id'] Quelle des Angebots
 * @param string $data['supplier'] Name des Anbieters (für Angebote ohne eingerichtete Quelle)
 * @param int $data['parts_id'] Artikel aus takePartSearchOffer
 * @param string $data['number'] Teilenummer beim Lieferanten
 * @param string $data['brand'] Marke
 * @param string $data['description'] Bezeichnung
 * @param float $data['qty'] Menge, höchstens 99999 (nach dem Runden auf fünf Stellen); das Komma gilt als Dezimalzeichen, Leerraum außen wird abgeschnitten; eine nichtleere Angabe, die keine Zahl ist, wird mit „Die Menge ist ungültig.“ abgewiesen
 * @param float $data['price'] Einkaufspreis netto in EUR je Stück, höchstens 9999999,99; das Komma gilt als Dezimalzeichen, Leerraum außen wird abgeschnitten, Unlesbares bleibt leer
 * @param string $data['url'] Adresse des Angebots: nur http:// oder https:// mit Host, ohne Leer- und Steuerzeichen, höchstens 1000 Zeichen; sonst wird sie nicht gespeichert (auch nicht gekürzt)
 * @param array $data['tiers'] Verfügbarkeit in Staffeln, wie die Suche sie geliefert hat
 * @param array $data['alternatives'] dasselbe Teil bei anderen Quellen: source_id, supplier, number, brand, price, url, tiers
 * @param int $data['oe_id'] Auftrag
 * @param int $data['orderitem_id'] Position im Auftrag
 * @param string $data['needed_date'] bis wann das Teil da sein muss (JJJJ-MM-TT)
 * @testdata {"supplier": "Testshop", "number": "TEST-0815", "description": "Bremsscheibe", "qty": 1, "price": 20, "tiers": [{"days": 1}], "alternatives": []}
 */
function addPartSearchBasket($data) {
    permit('sales_order_edit');
    $offer = fn(array $o) => array_intersect_key($o, array_flip(['source_id', 'supplier', 'number', 'brand', 'price', 'url']))
                             + ['tiers' => partSearchBasketTiers((array)($o['tiers'] ?? []))];
    $line = array_intersect_key((array)$data, array_flip(['parts_id', 'description', 'qty', 'oe_id', 'orderitem_id', 'needed_date'])) + $offer((array)$data);
    $line['alternatives'] = array_map($offer, array_slice(array_values(array_filter((array)($data['alternatives'] ?? []), 'is_array')), 0, 10));
    partSearchBasketAct('add', $line, mitarbeiterId($data));
}

/**
 * Staffeln eines Angebots auf die Angaben kürzen, aus denen die Datenbank die Ankunft rechnet.
 * Die Werte werden geprüft (ein unmögliches Datum würde sonst die Abfrage des ganzen Korbs
 * für alle Benutzer scheitern lassen); Ungültiges fällt weg.
 */
function partSearchBasketTiers(array $tiers, int $most = 8): array {
    $clean = function (array $t): array {
        $out = [];
        if (isset($t['date']) && is_string($t['date']) && preg_match('/^(\d{4})-(\d{2})-(\d{2})$/D', $t['date'], $m) && checkdate((int)$m[2], (int)$m[3], (int)$m[1])) $out['date'] = $t['date'];
        if (isset($t['days']) && (is_int($t['days']) || (is_string($t['days']) && ctype_digit($t['days']))) && (int)$t['days'] >= 0 && (int)$t['days'] <= 400) $out['days'] = (int)$t['days'];
        if (isset($t['qty']) && is_numeric($t['qty']) && is_finite((float)$t['qty']) && (float)$t['qty'] >= 0 && (float)$t['qty'] < 1e9) {
            // auf 3 Nachkommastellen: sehr kleine Zahlen gingen sonst als 1.0e-7 hinaus, das die Datenbank nicht als Zahl liest (Menge gälte als unbegrenzt)
            $q = round((float)$t['qty'], 3);
            $out['qty'] = $q == floor($q) ? (int)$q : $q;
        }
        foreach (['workdays', 'firm', 'more'] as $flag) {
            if (isset($t[$flag])) {
                $v = filter_var($t[$flag], FILTER_VALIDATE_BOOLEAN, FILTER_NULL_ON_FAILURE);
                if ($v !== null) $out[$flag] = $v;
            }
        }
        return $out;
    };
    return array_slice(array_values(array_filter(array_map($clean, array_filter($tiers, 'is_array')))), 0, $most);
}

/**
 * Offene Zeile ändern: Menge (nur ohne Auftragsposition, sonst gilt deren Menge) und „gebraucht bis“
 *
 * @param int $data['id'] Zeile
 * @param float $data['qty'] Menge (optional; das Komma gilt als Dezimalzeichen, eine nichtleere Angabe, die keine Zahl ist, wird abgewiesen)
 * @param string $data['needed_date'] JJJJ-MM-TT, leer = kein Termin (optional)
 * @testdata {"id": 0, "qty": 2}
 */
function updatePartSearchBasket($data) {
    permit(['sales_order_edit', 'purchase_order_edit'], false);
    partSearchBasketAct('update', array_intersect_key((array)$data, array_flip(['id', 'qty', 'needed_date'])), mitarbeiterId($data));
}

/**
 * Offene Zeile aus dem Bestellkorb nehmen
 *
 * @param int $data['id'] Zeile
 * @testdata {"id": 0}
 */
function deletePartSearchBasket($data) {
    permit(['sales_order_edit', 'purchase_order_edit'], false);
    partSearchBasketAct('delete', ['id' => (int)($data['id'] ?? 0)], mitarbeiterId($data));
}

/**
 * Zeile auf dasselbe Teil bei einem anderen Lieferanten umstellen (Ausweichen, etwa
 * wenn der Mindestbestellwert nicht erreicht wird oder das Teil zu spät käme)
 *
 * @param int $data['id'] Zeile
 * @param int $data['index'] Ausweichmöglichkeit aus getPartSearchBasket (alternatives[].index)
 * @param string $data['from_number'] Teilenummer der Zeile, wie die Oberfläche sie zeigt; mit diesem Schlüssel stellt die Datenbank nur um, wenn die Zeile noch so vorliegt (sonst result.moved = false)
 * @param int|null $data['from_source_id'] Quelle der Zeile, wie die Oberfläche sie zeigt (null = ohne Quelle); gilt mit from_number
 * @testdata {"id": 0, "index": 0}
 */
function movePartSearchBasket($data) {
    permit(['sales_order_edit', 'purchase_order_edit'], false);
    $input = ['id' => (int)($data['id'] ?? 0), 'index' => (int)($data['index'] ?? -1)];
    // Schutz vor dem zweiten Klick: nur umstellen, wenn die Zeile noch so vorliegt, wie die Oberfläche sie zeigt
    if (array_key_exists('from_number', (array)$data)) {
        $input['from_number'] = (string)($data['from_number'] ?? '');
        $input['from_source_id'] = partSearchBasketSourceId($data['from_source_id'] ?? null);
    }
    partSearchBasketAct('move', $input, mitarbeiterId($data));
}

/** Quelle aus einer Angabe der Oberfläche: null bleibt null (Zeile ohne Quelle), eine Zahl wird zur Id, alles andere zu 0 (passt auf keine Quelle). */
function partSearchBasketSourceId($value): ?int {
    if ($value === null) return null;
    return (is_int($value) || (is_string($value) && ctype_digit($value))) && (int)$value > 0 ? (int)$value : 0;
}

/**
 * Mehrere Zeilen auf ihren Vorschlag umstellen (suggest aus getPartSearchBasket, auch der
 * gemeinsame Umzug eines Korbs unter dem Mindestbestellwert). Ein Aufruf, eine Transaktion;
 * Zeilen ohne Vorschlag bleiben, wo sie sind. Ergebnis: result.moved = Zahl der umgestellten Zeilen.
 *
 * @param array $data['ids'] Zeilen aus dem Bestellkorb (höchstens 200)
 * @param int|null $data['from_source_id'] nur Zeilen, die noch bei dieser Quelle liegen (null = ohne Quelle); ohne den Schlüssel keine Einschränkung
 * @param int $data['to_source_id'] nur Zeilen, deren Vorschlag zu genau dieser Quelle führt (gemeinsamer Umzug eines Korbs); ohne den Schlüssel keine Einschränkung
 * @testdata {"ids": []}
 */
function movePartSearchBasketSuggested($data) {
    permit(['sales_order_edit', 'purchase_order_edit'], false);
    $ids = array_values(array_unique(array_filter(array_map('intval', array_filter((array)($data['ids'] ?? []), 'is_scalar')), fn($id) => $id > 0)));
    if (count($ids) > 200) throw new ApiError('PART_SEARCH_BASKET_TOO_MANY', 'Es lassen sich höchstens 200 Zeilen auf einmal umstellen.');
    $input = ['ids' => $ids];
    foreach (['from_source_id', 'to_source_id'] as $key) {
        if (array_key_exists($key, (array)$data)) $input[$key] = partSearchBasketSourceId($data[$key]);
    }
    partSearchBasketAct('move_suggested', $input, mitarbeiterId($data));
}

/**
 * Offene Zeilen eines Lieferanten bestellen: legt die Lieferantenbestellung an und
 * vermerkt die Teile an den Aufträgen als bestellt. Quellen ohne Lieferanten (Shops)
 * werden nur als bestellt vermerkt.
 *
 * Abgeschickt wird beim Lieferanten nichts: den Warenkorb im Portal füllt die
 * Browser-Erweiterung, die Bestellung dort schickt der Benutzer selbst ab.
 *
 * @param array $data['ids'] Zeilen aus dem Bestellkorb (ein Lieferant)
 * @testdata {"ids": []}
 */
function orderPartSearchBasket($data) {
    permit('purchase_order_edit');
    partSearchBasketAct('order', ['ids' => array_values(array_filter(array_map('intval', (array)($data['ids'] ?? [])), fn($id) => $id > 0))], mitarbeiterId($data));
}

/**
 * Bestellung zurücknehmen: die Zeilen liegen wieder offen im Bestellkorb, die
 * Lieferantenbestellung wird gelöscht, solange sie offen ist, keine Folgebelege hat und unverändert
 * ist (nicht gedruckt, Positionen wie im Korb); sonst die Meldung, sie im Beleg zu ändern oder zu löschen.
 * Liegt für dieselbe Auftragsposition schon eine andere offene Zeile im Korb, entfällt die zurückgenommene Zeile;
 * das Ergebnis nennt sie in "dropped" (zusätzlich lines, ordnumber, deleted).
 *
 * @param int $data['id'] eine Zeile der Bestellung
 * @testdata {"id": 0}
 */
function revertPartSearchBasket($data) {
    permit('purchase_order_edit');
    partSearchBasketAct('revert', ['id' => (int)($data['id'] ?? 0)], mitarbeiterId($data));
}
