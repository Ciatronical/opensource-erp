<?php
// backend/api/shop/lib/cart.php
//
// Der Warenkorb haengt an einer UUID, nicht am Kunden: er entsteht, bevor
// jemand angemeldet ist. Meldet sich der Besucher spaeter an, fuehrt
// cartMergeIntoCustomerCart() den Gastkorb mit einem vorhandenen Kundenkorb
// zusammen.
//
// Preise kommen als Zahlen, nicht als formatierte Zeichenketten. Die Bridge
// formatierte in PHP (formatPrice); in OpensourceERP formatiert die
// Oberflaeche. Fuer das portal-ui heisst das: die Anzeige uebernimmt die
// Formatierung, siehe dev/shop-migration.md.

/**
 * Warenkorb-Kennung des Kontextes, notfalls neu angelegt
 *
 * Ein Besucher bekommt seinen Warenkorb erst, wenn er etwas hineinlegt —
 * deshalb legt diese Funktion an, statt einen leeren Korb vorzuhalten.
 *
 * @param object $db Company-Datenbankverbindung
 * @param string $uuid Wert des Kontext-Cookies
 * @return string Warenkorb-Kennung
 * @throws ApiError PORTAL_CONTEXT_ERROR wenn der Kontext nicht existiert
 */
function cartOfContext($db, string $uuid): string {
    $context = portalContextRequire($db, $uuid);
    if (!empty($context['cart_uuid'])) {
        return $context['cart_uuid'];
    }

    // Anlegen und anhaengen in einem Vorgang: der neue Korb uebernimmt den
    // Kunden des Kontextes, damit er beim Abmelden nicht aufgeraeumt wird,
    // und den HugoShop der Webseite — Preise, Angebot und Versand gelten je
    // Kanal.
    $zeile = $db->getOne(
        "WITH neu AS (
             INSERT INTO carts_hugoshop (uuid, customer_id, active, channel_id)
             SELECT :cart_uuid, con.customer_id, NOW(), CAST(:kanal AS integer)
               FROM portal_context_oserp con WHERE con.uuid = :uuid
             RETURNING uuid
         )
         UPDATE portal_context_oserp SET cart_uuid = (SELECT uuid FROM neu)
          WHERE uuid = :uuid
         RETURNING cart_uuid",
        [
            ':cart_uuid' => portalNewUuid(),
            ':uuid'      => $uuid,
            ':kanal'     => shopChannelOfWebsite($db, (int)$context['website_id']),
        ]
    );

    if (!$zeile || empty($zeile['cart_uuid'])) {
        throw new ApiError("PORTAL_CONTEXT_ERROR", 'Warenkorb konnte nicht angelegt werden');
    }
    return $zeile['cart_uuid'];
}

/**
 * Summen des Warenkorbs, mit Versand
 *
 * Rechnet mit den Steuerschluesseln des Artikels, nicht mit einem festen
 * Satz: jede Position bringt ueber ihre Buchungsgruppe ihr Erloes- und
 * Steuerkonto mit.
 *
 * Bei leerem Warenkorb kommen Nullen zurueck. Die Bridge lieferte dort NULL,
 * und NULL <= Mindestumsatz ist in PHP wahr — so entstand eine
 * PayPal-Bestellung ueber 7,90 EUR Versand fuer einen Korb ohne Ware.
 *
 * Der Versand kommt aus shop_cart_shipping() (dev/shop-versand.md, Schritt 6):
 * Versandart und Preis nach Lieferland, Gewicht, Abmessungen, Zuordnung und
 * Freigrenze. Versandartikel zaehlen nie als Ware (shop_is_shipping_part).
 * Steuer und Rundung der Versandposition wie bei einer Warenposition, mit
 * dem Versandartikel der gewaehlten Versandart.
 *
 * @param object $db Company-Datenbankverbindung
 * @param string $cartUuid Warenkorb-Kennung
 * @param float $precision Rundungsschritt aus den Mandanten-Vorgaben
 * @param int $taxzoneId Steuerzone des Kunden
 * @param string $land Land der Lieferadresse (Freitext oder Code), leer = Mandantenland
 * @param string|null $plz Postleitzahl des Lieferziels (Postleitzahlgebiete, 2026-12-10), null oder leer = unbekannt
 * @return array{total_sum: float, netto_total_sum: float, shipping_costs: float,
 *               inc_shipping_costs: bool, total_sum_inc_shipping: float,
 *               netto_total_sum_inc_shipping: float, shipping_status: string,
 *               shipping_method_id: ?int, shipping_method: string, shipping_parts_id: ?int,
 *               shipping_free: bool, shipping_account: bool, shipping_options: array,
 *               shipping_country: string, shipping_countries: string[],
 *               shipping_zipcode: string, shipping_zipcode_asked: bool,
 *               free_shipping_missing: ?float}
 *               shipping_zipcode_asked = eine Versandart dieses Warenkorbs hängt
 *               von der Postleitzahl ab, die Oberfläche fragt nach ihr
 *               free_shipping_missing = Warenwert, der bis zur Freigrenze des
 *               Kanals noch fehlt; null, wenn die Freigrenze für diese
 *               Bestellung nicht gilt oder schon erreicht ist
 */
function cartTotals($db, string $cartUuid, float $precision, int $taxzoneId, string $land = '', ?string $plz = null): array {
    // Gerundet wird je Position, danach summiert. Sonst weicht die Summe von
    // der Addition der angezeigten Positionsbetraege ab.
    //
    // precision ist der Rundungsschritt des Mandanten (0.01 = Cent). Die
    // Bridge schrieb ROUND(x / precision, 2) * precision — das rundet eine
    // bereits ganze Zahl auf zwei Stellen und laesst den Schritt wirkungslos.
    // Richtig ist ROUND(x / precision) * precision.
    //
    // Der Preis kommt aus shop_channel_price() im Kanal des Warenkorbs und ist
    // netto oder brutto wie parts.sellprice laut shop_tax_included. Frueher wurde hier immer die
    // Steuer aufgeschlagen, bei Bruttopreisen also doppelt — so auch im
    // Betrag, den PayPal abbuchte. Der Versandpreis folgt derselben Regel.
    $zeile = $db->getOne(
        "WITH letzte_steuerschluessel AS (
             -- je Konto der heute gueltige Steuerschluessel — ein im Voraus
             -- eingetragener Satzwechsel greift erst ab seinem Datum (V24),
             -- wie auf der Produktseite und in der Buchung
             SELECT DISTINCT ON (tk.chart_id) tk.tax_id, tk.chart_id
               FROM taxkeys tk
              WHERE tk.startdate <= current_date
              ORDER BY tk.chart_id, tk.startdate DESC
         ), positionen AS (
             SELECT ROUND(CASE WHEN :brutto = 1 THEN k.preis ELSE k.preis * (1 + COALESCE(tax.rate, 0)) END
                          * cps.amount / :precision) * :precision AS brutto,
                    ROUND(CASE WHEN :brutto = 1 THEN k.preis / (1 + COALESCE(tax.rate, 0)) ELSE k.preis END
                          * cps.amount / :precision) * :precision AS netto
               FROM cart_parts_hugoshop cps
               JOIN carts_hugoshop kb ON kb.uuid = cps.cart_uuid
               JOIN parts ps ON ps.id = cps.parts_id
               CROSS JOIN LATERAL (SELECT shop_channel_price(ps.id, kb.channel_id) AS preis) k
               JOIN taxzone_charts tc ON tc.buchungsgruppen_id = ps.buchungsgruppen_id
                                     AND tc.taxzone_id = :taxzone_id
               LEFT JOIN letzte_steuerschluessel tk ON tk.chart_id = tc.income_accno_id
               LEFT JOIN tax ON tax.id = tk.tax_id
              WHERE cps.cart_uuid = :cart_uuid
                AND NOT shop_is_shipping_part(cps.parts_id)
         ), summen AS (
             SELECT COALESCE(SUM(brutto), 0) AS total_sum,
                    COALESCE(SUM(netto), 0)  AS netto_total_sum
               FROM positionen
         ), versand AS (
             SELECT v.*
               FROM summen s
               CROSS JOIN LATERAL shop_cart_shipping(:cart_uuid, :land, s.total_sum, :plz) v
         ), satz AS (
             -- Steuer und Erloeskonto des Versandartikels in der Steuerzone
             SELECT COALESCE(t.rate, 0) AS rate, tc.income_accno_id
               FROM versand v
               JOIN parts p ON p.id = v.parts_id
               LEFT JOIN taxzone_charts tc ON tc.buchungsgruppen_id = p.buchungsgruppen_id
                                          AND tc.taxzone_id = :taxzone_id
               LEFT JOIN letzte_steuerschluessel tk ON tk.chart_id = tc.income_accno_id
               LEFT JOIN tax t ON t.id = tk.tax_id
         ), betrag AS (
             SELECT ROUND(CASE WHEN :brutto = 1 THEN v.price ELSE v.price * (1 + COALESCE(st.rate, 0)) END
                          / :precision) * :precision AS brutto,
                    ROUND(CASE WHEN :brutto = 1 THEN v.price / (1 + COALESCE(st.rate, 0)) ELSE v.price END
                          / :precision) * :precision AS netto
               FROM versand v
               LEFT JOIN satz st ON true
         ), wahl AS (
             -- Versandwahl in der Kasse (dev/shop-versand.md, 2026-10-30):
             -- alle Versandarten mit Preis, Verfuegbarkeit und Grund
             SELECT o.*
               FROM summen s
               CROSS JOIN LATERAL shop_cart_shipping_options(:cart_uuid, :land, s.total_sum, :plz) o
         ), optionen AS (
             SELECT COALESCE(json_agg(json_build_object(
                        'id', o.shipping_method_id, 'name', o.description, 'note', o.customer_note,
                        'price', o.price, 'free', o.free, 'available', o.available,
                        'reason', o.reason, 'selected', o.selected,
                        'forced', o.forced, 'required_by', o.required_by)), '[]'::json) AS liste
               FROM wahl o
         )
         SELECT s.total_sum,
                s.netto_total_sum,
                v.status AS shipping_status,
                v.shipping_method_id,
                v.description AS shipping_method,
                v.parts_id AS shipping_parts_id,
                v.free AS shipping_free,
                COALESCE(v.price, 0) AS shipping_costs,
                (v.status = 'ok' AND COALESCE(v.price, 0) > 0) AS inc_shipping_costs,
                s.total_sum + COALESCE(b.brutto, 0) AS total_sum_inc_shipping,
                s.netto_total_sum + COALESCE(b.netto, 0) AS netto_total_sum_inc_shipping,
                (v.parts_id IS NULL OR (SELECT income_accno_id FROM satz) IS NOT NULL) AS shipping_account,
                (SELECT liste FROM optionen) AS shipping_options
                -- Land, mit dem gerechnet wurde (Code): Standard-Lieferadresse, Rechnungsadresse
                -- oder Mandantenland — der Warenkorb nennt es dem Kunden
                , shop_country_code(:land) AS shipping_country
                -- Postleitzahlgebiete (2026-12-10): die Postleitzahl, mit der
                -- gerechnet wurde, und ob die Oberfläche nach ihr fragt — nur,
                -- wenn eine Versandart, die dieser Warenkorb zur Wahl hat, im
                -- Lieferland eine Preisstufe für ein Postleitzahlgebiet führt.
                -- Ein Warenkorb, den nur Versandarten für das ganze Land
                -- betreffen, zeigt das Feld nicht.
                , btrim(COALESCE(:plz, '')) AS shipping_zipcode
                , EXISTS (SELECT 1
                            FROM wahl o
                            JOIN carts_hugoshop kb ON kb.uuid = :cart_uuid
                            JOIN shipping_rate_shop r ON r.shipping_method_id = o.shipping_method_id
                                                     AND (r.channel_id IS NULL OR r.channel_id = kb.channel_id)
                            JOIN shipping_zone_zipcode_shop zp ON zp.zone_id = r.zone_id
                                                              AND zp.iso_code = shop_country_code(:land)
                           -- nicht, wenn ein Artikel diese Versandart ohnehin ausschließt
                           WHERE o.reason IS DISTINCT FROM 'assigned_other') AS shipping_zipcode_asked
                -- Länder zur Wahl (Lieferland vor der Versandart, 2026-11-13):
                -- die Lieferländer des Kanals, ohne Einschränkung alle
                , (SELECT COALESCE(json_agg(l.iso_code ORDER BY l.iso_code), '[]'::json)
                     FROM carts_hugoshop kb
                     JOIN country_shop l ON true
                    WHERE kb.uuid = :cart_uuid
                      AND (NOT EXISTS (SELECT 1 FROM sales_channel_country_shop cc WHERE cc.channel_id = kb.channel_id)
                           OR EXISTS (SELECT 1 FROM sales_channel_country_shop cc
                                       WHERE cc.channel_id = kb.channel_id AND cc.iso_code = l.iso_code))) AS shipping_countries
                -- „Noch … bis versandkostenfrei“ (2026-11-19): was bis zur
                -- Freigrenze des Kanals fehlt — nur, wenn die Versandart,
                -- mit der gerechnet wird, etwas kostet und die Freigrenze
                -- gelten lässt; sonst NULL
                , (SELECT c.free_shipping_from - s.total_sum
                     FROM carts_hugoshop kb
                     JOIN sales_channel_shop c ON c.id = kb.channel_id
                     JOIN shipping_method_shop m ON m.id = v.shipping_method_id
                    WHERE kb.uuid = :cart_uuid
                      AND v.status = 'ok'
                      AND COALESCE(v.price, 0) > 0
                      AND m.free_shipping_applies
                      AND c.free_shipping_from > s.total_sum) AS free_shipping_missing
           FROM summen s
           CROSS JOIN versand v
           CROSS JOIN betrag b",
        [
            ':cart_uuid'  => $cartUuid,
            ':land'       => $land,
            ':plz'        => trim((string)$plz),
            ':precision'  => $precision,
            ':taxzone_id' => $taxzoneId,
            ':brutto'     => shopConfigBool($db, 'shop_tax_included') ? 1 : 0,
        ]
    );

    $wahr = fn($wert) => in_array($wert, ['t', true, 1, '1'], true);
    return [
        'total_sum'                    => (float)($zeile['total_sum'] ?? 0),
        'netto_total_sum'              => (float)($zeile['netto_total_sum'] ?? 0),
        'shipping_costs'               => (float)($zeile['shipping_costs'] ?? 0),
        'inc_shipping_costs'           => $wahr($zeile['inc_shipping_costs'] ?? 'f'),
        'total_sum_inc_shipping'       => (float)($zeile['total_sum_inc_shipping'] ?? 0),
        'netto_total_sum_inc_shipping' => (float)($zeile['netto_total_sum_inc_shipping'] ?? 0),
        'shipping_status'              => (string)($zeile['shipping_status'] ?? 'no_goods'),
        'shipping_method_id'           => isset($zeile['shipping_method_id']) ? (int)$zeile['shipping_method_id'] : null,
        'shipping_method'              => (string)($zeile['shipping_method'] ?? ''),
        'shipping_parts_id'            => isset($zeile['shipping_parts_id']) ? (int)$zeile['shipping_parts_id'] : null,
        'shipping_free'                => $wahr($zeile['shipping_free'] ?? 'f'),
        'shipping_account'             => $wahr($zeile['shipping_account'] ?? 't'),
        'shipping_options'             => json_decode((string)($zeile['shipping_options'] ?? '[]'), true) ?: [],
        'shipping_country'             => (string)($zeile['shipping_country'] ?? ''),
        'shipping_countries'           => json_decode((string)($zeile['shipping_countries'] ?? '[]'), true) ?: [],
        'shipping_zipcode'             => (string)($zeile['shipping_zipcode'] ?? ''),
        'shipping_zipcode_asked'       => $wahr($zeile['shipping_zipcode_asked'] ?? 'f'),
        'free_shipping_missing'        => isset($zeile['free_shipping_missing']) ? (float)$zeile['free_shipping_missing'] : null,
    ];
}

/**
 * Inhalt des Warenkorbs
 *
 * Zwei Auspraegungen. Die schlanke reicht der Oberflaeche: Bezeichnung,
 * Menge, Preise, Vorschaubild. Die ausfuehrliche traegt zusaetzlich die
 * Buchungsangaben je Position und wird von der Rechnungsstellung gebraucht.
 *
 * @param object $db Company-Datenbankverbindung
 * @param string $cartUuid Warenkorb-Kennung
 * @param int|null $customerId Kunde, oder null fuer die Mandanten-Vorgaben
 * @param bool $simple true => schlanke Auspraegung
 * @param string|null $land Land der Lieferadresse (Freitext oder Code); null =
 *                          das im Warenkorb gewählte Land, sonst die
 *                          Standard-Lieferadresse des Kunden (cartShippingDestination)
 * @param string|null $plz Postleitzahl zu $land (Postleitzahlgebiete, 2026-12-10);
 *                         ohne $land gilt die des Warenkorbs oder der Standard-Lieferadresse
 * @return array{positions: array, totalSum: float, ...}
 */
function cartRead($db, string $cartUuid, ?int $customerId, bool $simple = true, ?string $land = null, ?string $plz = null): array {
    $stammdaten = customerInvoicingData($db, $customerId);
    $precision  = (float)$stammdaten['precision'];
    $taxzoneId  = (int)$stammdaten['taxzone_id'];

    if ($simple) {
        $positionen = $db->getAll(
            "SELECT cps.id AS pos_id, ps.id AS parts_id,
                    COALESCE(NULLIF(pc.title, ''), ps.description) AS description, ps.unit, cps.amount,
                    ROUND(k.preis / :precision) * :precision AS unit_price,
                    ROUND(k.preis * cps.amount / :precision) * :precision AS total_price,
                    ps.buchungsgruppen_id,
                    psh.hugoshop_images ->> 0 AS thumbnail,
                    kb.channel_id, ps.partnumber, psh.hugoshop_hyperlink,
                    (pc.active AND shop_active_channel_id(kb.channel_id) IS NOT NULL
                         AND shop_part_available(ps.id, kb.channel_id)) IS TRUE AS offered,
                    pss.min_qty,
                    lz.delivery_term
               FROM cart_parts_hugoshop cps
               JOIN carts_hugoshop kb ON kb.uuid = cps.cart_uuid
               JOIN parts ps ON ps.id = cps.parts_id
               CROSS JOIN LATERAL (SELECT shop_channel_price(ps.id, kb.channel_id) AS preis) k
               LEFT JOIN parts_channel_shop pc ON pc.parts_id = ps.id
                                              AND pc.channel_id = kb.channel_id
               LEFT JOIN parts_ext psh ON psh.parts_id = ps.id
               LEFT JOIN parts_shipping_shop pss ON pss.parts_id = ps.id
               -- Lieferzeit, wie sie im Kanal gilt: Artikel oder Vorgabe (shop_part_delivery)
               LEFT JOIN LATERAL shop_part_delivery(ps.id, kb.channel_id) lz ON true
              WHERE cps.cart_uuid = :cart_uuid
                -- Der Versand ist kein Artikel des Kunden: er steht in den
                -- Summen (shippingCosts), nicht in der Liste
                AND NOT shop_is_shipping_part(cps.parts_id)
              ORDER BY cps.id",
            [':cart_uuid' => $cartUuid, ':precision' => $precision]
        );
    } else {
        $positionen = $db->getAll(
            "WITH letzte_steuerschluessel AS (
                 SELECT DISTINCT ON (tk.chart_id) tk.tax_id, tk.chart_id
                   FROM taxkeys tk
                  WHERE tk.startdate <= current_date
                  ORDER BY tk.chart_id, tk.startdate DESC
             )
             SELECT cps.id AS pos_id, ps.id AS parts_id,
                    COALESCE(NULLIF(pc.title, ''), ps.description) AS description, ps.unit, cps.amount,
                    ROUND(k.preis / :precision) * :precision AS unit_price,
                    ROUND(k.preis * cps.amount / :precision) * :precision AS total_price,
                    ps.buchungsgruppen_id,
                    tc.income_accno_id, tk.tax_id,
                    ch_income.taxkey_id AS income_taxkey, ch_income.link AS income_link,
                    tax.chart_id AS taxservice_accno_id, tax.rate AS tax_rate,
                    ch_tax.link AS taxservice_link,
                    psh.hugoshop_images ->> 0 AS thumbnail,
                    kb.channel_id, ps.partnumber, psh.hugoshop_hyperlink,
                    (pc.active AND shop_active_channel_id(kb.channel_id) IS NOT NULL
                         AND shop_part_available(ps.id, kb.channel_id)) IS TRUE AS offered,
                    pss.min_qty,
                    lz.delivery_term
               FROM cart_parts_hugoshop cps
               JOIN carts_hugoshop kb ON kb.uuid = cps.cart_uuid
               JOIN parts ps ON ps.id = cps.parts_id
               CROSS JOIN LATERAL (SELECT shop_channel_price(ps.id, kb.channel_id) AS preis) k
               LEFT JOIN parts_channel_shop pc ON pc.parts_id = ps.id
                                              AND pc.channel_id = kb.channel_id
               JOIN taxzone_charts tc ON tc.buchungsgruppen_id = ps.buchungsgruppen_id
                                     AND tc.taxzone_id = :taxzone_id
               LEFT JOIN letzte_steuerschluessel tk ON tk.chart_id = tc.income_accno_id
               LEFT JOIN tax ON tax.id = tk.tax_id
               LEFT JOIN chart ch_income ON ch_income.id = tc.income_accno_id
               LEFT JOIN chart ch_tax ON ch_tax.id = tax.chart_id
               LEFT JOIN parts_ext psh ON psh.parts_id = ps.id
               LEFT JOIN parts_shipping_shop pss ON pss.parts_id = ps.id
               -- Lieferzeit, wie sie im Kanal gilt: Artikel oder Vorgabe (shop_part_delivery)
               LEFT JOIN LATERAL shop_part_delivery(ps.id, kb.channel_id) lz ON true
              WHERE cps.cart_uuid = :cart_uuid
                -- Die Versandposition entsteht in der Rechnung selbst
                AND NOT shop_is_shipping_part(cps.parts_id)
              ORDER BY cps.id",
            [':cart_uuid' => $cartUuid, ':precision' => $precision, ':taxzone_id' => $taxzoneId]
        );
    }

    // Lieferziel: die Adresse des Aufrufers, sonst Wahl im Warenkorb oder Konto
    $ziel = null === $land ? cartShippingDestination($db, $cartUuid, $customerId) : ['land' => $land, 'plz' => (string)$plz];
    $summen = cartTotals($db, $cartUuid, $precision, $taxzoneId, $ziel['land'], $ziel['plz']);

    // Adressen auf der Webseite aus den Mustern des HugoShops, zu dem der
    // Warenkorb gehört — die Widgets kennen selbst keine Pfade
    $positionen = array_map(fn($p) => $p + [
        'product_url'   => shopChannelLink($db, (int)$p['channel_id'], 'products_link',
                                           shopPageSlug((string)$p['hugoshop_hyperlink'], (string)$p['partnumber']), '#focus'),
        'thumbnail_url' => shopChannelLink($db, (int)$p['channel_id'], 'thumbnails_link', (string)$p['thumbnail']),
    ], $positionen);

    $daten = [
        'positions'                => array_map(fn($p) => cartPositionShape($p, $simple), $positionen),
        'totalSum'                 => $summen['total_sum'],
        'nettoTotalSum'            => $summen['netto_total_sum'],
        'shippingCosts'            => $summen['shipping_costs'],
        'incShippingCosts'         => $summen['inc_shipping_costs'],
        'totalSumIncShipping'      => $summen['total_sum_inc_shipping'],
        'nettoTotalSumIncShipping' => $summen['netto_total_sum_inc_shipping'],
        'currency'                 => $stammdaten['currency'],
    ] + cartShippingShape($summen);

    if (!$simple) {
        // Fuer die Rechnung: Versandartikel und Preis der gewaehlten Versandart
        $daten['shipping'] = [
            'status'     => $summen['shipping_status'],
            'method_id'  => $summen['shipping_method_id'],
            'method'     => $summen['shipping_method'],
            'parts_id'   => $summen['shipping_parts_id'],
            'price'      => $summen['shipping_costs'],
            'account'    => $summen['shipping_account'],
        ];
    }

    if (!$simple) {
        $daten['customer'] = [
            'customer_id' => $customerId,
            'taxzone_id'  => $taxzoneId,
            'currency_id' => $stammdaten['currency_id'],
            'name'        => $stammdaten['name']  ?? null,
            'email'       => $stammdaten['email'] ?? null,
        ];
    }

    return $daten;
}

/**
 * Bringt eine Warenkorbzeile in die Form, die der Aufrufer erwartet
 *
 * @param array $p Zeile aus cartRead
 * @param bool $simple Auspraegung
 * @return array
 */
function cartPositionShape(array $p, bool $simple): array {
    $position = [
        'id'                 => (int)$p['pos_id'],
        'referencedId'       => (int)$p['parts_id'],
        'label'              => $p['description'],
        'unit'               => $p['unit'],
        'quantity'           => (int)$p['amount'],
        'unitPrice'          => (float)$p['unit_price'],
        'totalPrice'         => (float)$p['total_price'],
        'buchungsgruppen_id' => $p['buchungsgruppen_id'],
        'thumbnail'          => $p['thumbnail'],
        // Fertige Adressen auf der Webseite (products_link, thumbnails_link
        // des HugoShops), leer ohne Muster
        'productUrl'         => (string)($p['product_url'] ?? ''),
        'thumbnailUrl'       => (string)($p['thumbnail_url'] ?? ''),
        // false: nicht mehr im Shop angeboten (O2) — der Kauf wird abgelehnt,
        // bis die Position entfernt ist
        'offered'            => in_array($p['offered'] ?? true, [true, 't', 1, '1'], true),
        // dev/shop-versand.md: Lieferbedingung vor dem Kauf, Mindestabnahme
        'deliveryTerm'       => (string)($p['delivery_term'] ?? ''),
        'minQuantity'        => isset($p['min_qty']) ? (float)$p['min_qty'] : null,
    ];

    if (!$simple) {
        $position += [
            'tax_id'               => $p['tax_id'],
            'tax_rate'             => (float)$p['tax_rate'],
            'income_accno_id'      => $p['income_accno_id'],
            'income_taxkey'        => $p['income_taxkey'],
            'income_link'          => $p['income_link'],
            'taxservice_accno_id'  => $p['taxservice_accno_id'],
            'taxservice_link'      => $p['taxservice_link'],
        ];
    }

    return $position;
}

/**
 * Legt einen Artikel in den Warenkorb
 *
 * Liegt der Artikel schon darin, wird die Menge erhoeht. Das entscheidet die
 * Datenbank ueber den eindeutigen Index auf (cart_uuid, parts_id) — die
 * Bridge suchte erst und entschied dann, wobei zwei gleichzeitige Anfragen
 * zwei Zeilen anlegen konnten.
 *
 * @param object $db Company-Datenbankverbindung
 * @param string $uuid Wert des Kontext-Cookies
 * @param int $partsId Artikel
 * @param int $menge Anzahl, mindestens 1
 * @return array{cartPosCount: int}
 * @throws ApiError PORTAL_CONTEXT_ERROR, INVALID_QUANTITY, PART_NOT_FOUND
 */
function cartAdd($db, string $uuid, int $partsId, int $menge): array {
    if (1 > $menge) {
        throw new ApiError("INVALID_QUANTITY", 'Die Menge muss mindestens 1 sein');
    }

    $cartUuid = cartOfContext($db, $uuid);

    // Nur Artikel, die der HugoShop des Warenkorbs anbietet (O2): aktive
    // Kanalzeile bei eingeschaltetem Kanal. Sonst liesse sich jeder Artikel bestellen, dessen
    // Kennung jemand kennt — auch abgewählte oder nie angebotene. Dazu muss er
    // verfügbar sein (shop_part_available: nicht veraltet, nicht als nicht
    // verfügbar markiert); die Produktseite zeigt dann keinen Warenkorb-Knopf,
    // eine ältere Seite im Browser-Cache aber noch.
    $eingefuegt = $db->getOne(
        "INSERT INTO cart_parts_hugoshop (cart_uuid, parts_id, amount)
         SELECT :cart_uuid, p.id, GREATEST(:menge, COALESCE(CEIL(ps.min_qty)::integer, 0))
           FROM parts p
           JOIN carts_hugoshop kb ON kb.uuid = :korb
           JOIN parts_channel_shop pc ON pc.parts_id = p.id
                                     AND pc.channel_id = shop_active_channel_id(kb.channel_id)
                                     AND pc.active
           LEFT JOIN parts_shipping_shop ps ON ps.parts_id = p.id
          WHERE p.id = :parts_id
            AND shop_part_available(p.id, kb.channel_id)
         -- Mindestabnahme (dev/shop-versand.md, Entscheidung 5): wer weniger
         -- hineinlegt, bekommt die Mindestmenge; liegt der Artikel schon
         -- darin, kommt die gewuenschte Menge hinzu
         ON CONFLICT (cart_uuid, parts_id)
         DO UPDATE SET amount = GREATEST(cart_parts_hugoshop.amount + :menge_dazu, EXCLUDED.amount)
         RETURNING id",
        [':cart_uuid' => $cartUuid, ':korb' => $cartUuid, ':parts_id' => $partsId,
         ':menge' => $menge, ':menge_dazu' => $menge]
    );

    // Ohne Treffer bleibt das INSERT wirkungslos — den Artikel gibt es nicht
    // oder nicht im Shop. Stillschweigend nichts zu tun waere die schlechtere
    // Antwort. Der Code bleibt PART_NOT_FOUND: für den Besucher ist beides
    // dasselbe.
    if (!$eingefuegt) {
        throw new ApiError("PART_NOT_FOUND", 'Diesen Artikel gibt es im Shop nicht');
    }

    // Getrennte Abfrage, nicht im selben CTE: alle Zweige einer Anweisung
    // lesen denselben Stand, die Zaehlung saehe den Warenkorb also so, wie er
    // vor dem Einfuegen aussah.
    $anzahl = $db->getOne(
        "SELECT COUNT(*) AS anzahl
           FROM cart_parts_hugoshop c
          WHERE c.cart_uuid = :cart_uuid
            -- Positionszahl ohne Versand, wie die Liste im Warenkorb
            AND NOT shop_is_shipping_part(c.parts_id)",
        [':cart_uuid' => $cartUuid]
    );

    return ['cartPosCount' => (int)$anzahl['anzahl']];
}

/**
 * Entfernt eine Position aus dem Warenkorb
 *
 * Die Warenkorb-Kennung gehoert in die Bedingung: ohne sie loescht eine
 * fremde Positionsnummer die Position eines anderen Warenkorbs.
 *
 * Zweimal loeschen (Doppelklick) ist kein Fehler.
 *
 * @param object $db Company-Datenbankverbindung
 * @param string $cartUuid Warenkorb-Kennung
 * @param int|null $customerId Kunde, oder null fuer die Mandanten-Vorgaben
 * @param int $posId Positionsnummer
 * @return array Warenkorb-Zusammenfassung nach dem Loeschen
 */
function cartRemovePos($db, string $cartUuid, ?int $customerId, int $posId): array {
    $db->execute(
        "DELETE FROM cart_parts_hugoshop WHERE id = :pos_id AND cart_uuid = :cart_uuid",
        [':pos_id' => $posId, ':cart_uuid' => $cartUuid]
    );

    return ['pos' => $posId] + cartSummary($db, $cartUuid, $customerId);
}

/**
 * Setzt die Menge einer Position
 *
 * Menge 0 entfernt die Position — sonst bliebe eine Zeile stehen, die in
 * jeder Summe mit 0 mitrechnet.
 *
 * @param object $db Company-Datenbankverbindung
 * @param string $cartUuid Warenkorb-Kennung
 * @param int|null $customerId Kunde, oder null fuer die Mandanten-Vorgaben
 * @param int $posId Positionsnummer
 * @param int $menge Neue Anzahl
 * @return array Position und Warenkorb-Zusammenfassung
 * @throws ApiError CART_POS_NOT_FOUND, INVALID_QUANTITY
 */
function cartSetQuantity($db, string $cartUuid, ?int $customerId, int $posId, int $menge): array {
    if (0 > $menge) {
        throw new ApiError("INVALID_QUANTITY", 'Die Menge darf nicht negativ sein');
    }
    if (0 === $menge) {
        return cartRemovePos($db, $cartUuid, $customerId, $posId);
    }

    $stammdaten = customerInvoicingData($db, $customerId);
    $precision  = (float)$stammdaten['precision'];

    $zeile = $db->getOne(
        "WITH geaendert AS (
             -- Mindestabnahme (dev/shop-versand.md, Entscheidung 5): darunter
             -- wird auf sie angehoben; die Antwort nennt die tatsaechliche Menge
             UPDATE cart_parts_hugoshop c
                SET amount = GREATEST(:menge, COALESCE((SELECT CEIL(ps.min_qty)::integer
                                                           FROM parts_shipping_shop ps
                                                          WHERE ps.parts_id = c.parts_id), 0))
              WHERE c.id = :pos_id AND c.cart_uuid = :cart_uuid
             RETURNING c.id, c.parts_id, c.amount
         )
         SELECT g.id, g.amount,
                ROUND(k.preis / :precision) * :precision AS unit_price,
                ROUND(k.preis * g.amount / :precision) * :precision AS total_price
           FROM geaendert g
           JOIN carts_hugoshop kb ON kb.uuid = :korb
           CROSS JOIN LATERAL (SELECT shop_channel_price(g.parts_id, kb.channel_id) AS preis) k",
        [':menge' => $menge, ':pos_id' => $posId, ':cart_uuid' => $cartUuid, ':korb' => $cartUuid,
         ':precision' => $precision]
    );

    // Gehoert die Position nicht zu diesem Warenkorb, ist die Antwort sonst
    // halb leer — Kennung und Menge aus einem Datensatz, den es nicht gibt.
    if (!$zeile) {
        throw new ApiError("CART_POS_NOT_FOUND", 'Diese Position gehoert nicht zu diesem Warenkorb');
    }

    return [
        'id'         => (int)$zeile['id'],
        'quantity'   => (int)$zeile['amount'],
        'unitPrice'  => (float)$zeile['unit_price'],
        'totalPrice' => (float)$zeile['total_price'],
    ] + cartSummary($db, $cartUuid, $customerId);
}

/**
 * Summen und Positionszahl eines Warenkorbs
 *
 * Gemeinsamer Teil der Antworten nach jeder Aenderung.
 *
 * @param object $db Company-Datenbankverbindung
 * @param string $cartUuid Warenkorb-Kennung
 * @param int|null $customerId Kunde, oder null fuer die Mandanten-Vorgaben
 * @return array
 */
function cartSummary($db, string $cartUuid, ?int $customerId): array {
    $stammdaten = customerInvoicingData($db, $customerId);
    $ziel = cartShippingDestination($db, $cartUuid, $customerId);
    $summen = cartTotals($db, $cartUuid, (float)$stammdaten['precision'], (int)$stammdaten['taxzone_id'],
                         $ziel['land'], $ziel['plz']);

    $anzahl = $db->getOne(
        "SELECT COUNT(*) AS anzahl
           FROM cart_parts_hugoshop c
          WHERE c.cart_uuid = :cart_uuid
            -- Positionszahl ohne Versand, wie die Liste im Warenkorb
            AND NOT shop_is_shipping_part(c.parts_id)",
        [':cart_uuid' => $cartUuid]
    );

    return [
        'cartPosCount'             => (int)($anzahl['anzahl'] ?? 0),
        'totalSum'                 => $summen['total_sum'],
        'nettoTotalSum'            => $summen['netto_total_sum'],
        'shippingCosts'            => $summen['shipping_costs'],
        'incShippingCosts'         => $summen['inc_shipping_costs'],
        'totalSumIncShipping'      => $summen['total_sum_inc_shipping'],
        'nettoTotalSumIncShipping' => $summen['netto_total_sum_inc_shipping'],
    ] + cartShippingShape($summen);
}

/**
 * Versandangaben fuer die Oberflaeche
 *
 * shippingStatus ok heisst: es gibt eine passende Versandart. Sonst sperrt die
 * Kasse das Bezahlen und nennt den Grund (cartRequireShipping).
 *
 * shippingOptions (Versandwahl in der Kasse, dev/shop-versand.md,
 * 2026-10-30): alle Versandarten des Kanals mit Preis, Verfuegbarkeit und
 * Grund; selected ist die, mit der gerechnet wird. Leer ohne eingerichtete
 * Versandart oder ohne Ware.
 *
 * @param array $summen Ergebnis von cartTotals()
 * @return array
 */
function cartShippingShape(array $summen): array {
    $wahr = fn($wert) => in_array($wert, ['t', true, 1, '1'], true);
    return [
        'shippingStatus'   => $summen['shipping_status'],
        'shippingMethod'   => $summen['shipping_method'],
        'shippingMethodId' => $summen['shipping_method_id'],
        // ISO-Code des Lieferlands, mit dem gerechnet wurde (leer = unbekannt)
        'shippingCountry'  => $summen['shipping_country'] ?? '',
        // Länder, unter denen der Kunde das Lieferland wählt (ISO-Codes)
        'shippingCountries' => $summen['shipping_countries'] ?? [],
        // Postleitzahl, mit der gerechnet wurde, und ob danach gefragt wird
        // (eine Versandart dieses Warenkorbs hängt von ihr ab, 2026-12-10)
        'shippingZipcode'      => $summen['shipping_zipcode'] ?? '',
        'shippingZipcodeAsked' => !empty($summen['shipping_zipcode_asked']),
        'shippingFree'     => $summen['shipping_free'],
        // Warenwert, der bis zur Freigrenze noch fehlt; null = kein Hinweis
        'freeShippingMissing' => $summen['free_shipping_missing'] ?? null,
        'shippingOptions'  => array_map(fn($o) => [
            'id'        => (int)$o['id'],
            'name'      => (string)$o['name'],
            'note'      => (string)($o['note'] ?? ''),
            'price'     => null === $o['price'] ? null : (float)$o['price'],
            'free'      => $wahr($o['free']),
            'available' => $wahr($o['available']),
            'reason'    => (string)($o['reason'] ?? ''),
            'selected'  => $wahr($o['selected']),
            // durch eine Artikelzuordnung vorgegeben; requiredBy nennt die Artikel
            'forced'    => $wahr($o['forced'] ?? false),
            'requiredBy' => (string)($o['required_by'] ?? ''),
        ], $summen['shipping_options'] ?? []),
    ];
}

/**
 * Merkt die in der Kasse gewaehlte Versandart am Warenkorb
 *
 * Versandwahl in der Kasse (dev/shop-versand.md, 2026-10-30). 0 hebt die
 * Wahl auf (wieder die Vorauswahl: guenstigste kostenpflichtige, bei gleichem
 * Preis die ranghoechste, kostenlose zuletzt). Ob die Versandart zu dieser Bestellung passt und waehlbar
 * ist, entscheidet erst die Berechnung: wenn nicht, faellt
 * shop_shipping_select auf die Vorauswahl zurueck, und die Kasse zeigt das.
 * Nur aktive Versandarten werden angenommen.
 *
 * @param object $db Company-Datenbankverbindung
 * @param string $cartUuid Warenkorb-Kennung
 * @param int $methodId Versandart, 0 = keine Wahl
 * @return void
 * @throws ApiError SHIPPING_METHOD_NOT_FOUND
 */
function cartChooseShipping($db, string $cartUuid, int $methodId): void {
    $zeile = $db->getOne(
        "UPDATE carts_hugoshop
            SET shipping_method_id = CAST(NULLIF(:id, 0) AS integer), active = now()
          WHERE uuid = :cart_uuid
            AND (:id_frei = 0 OR EXISTS (SELECT 1 FROM shipping_method_shop m
                                          WHERE m.id = :id_aktiv AND m.active))
      RETURNING uuid",
        [':id' => $methodId, ':id_frei' => $methodId, ':id_aktiv' => $methodId, ':cart_uuid' => $cartUuid]
    );
    if (!$zeile && $methodId > 0) {
        throw new ApiError('SHIPPING_METHOD_NOT_FOUND', 'Diese Versandart gibt es nicht');
    }
}

/**
 * Merkt das vom Kunden gewaehlte Lieferland am Warenkorb
 *
 * Lieferland vor der Versandart (dev/shop-versand.md, 2026-11-13): Solange
 * keine Lieferadresse vorliegt, rechnet der Versand mit diesem Land. Leer hebt
 * die Wahl auf. Angenommen wird nur ein Land, in das der Kanal liefert.
 *
 * Postleitzahlgebiete (2026-12-10): Die Postleitzahl gehoert zum gewaehlten
 * Land. Ohne Angabe ($plz null) bleibt sie stehen, solange das Land dasselbe
 * bleibt; wechselt das Land oder wird die Wahl aufgehoben, entfaellt sie.
 *
 * @param object $db Company-Datenbankverbindung
 * @param string $cartUuid Warenkorb-Kennung
 * @param string $land ISO-Code oder Freitext, leer = keine Wahl
 * @param string|null $plz Postleitzahl, leer = keine, null = unveraendert
 * @return void
 * @throws ApiError SHIPPING_COUNTRY_NOT_DELIVERED
 */
function cartChooseCountry($db, string $cartUuid, string $land, ?string $plz = null): void {
    $zeile = $db->getOne(
        "UPDATE carts_hugoshop k
            SET shipping_country = w.code,
                shipping_zipcode = CASE WHEN w.code IS NULL THEN NULL
                                        WHEN :plz_gesetzt = 1 THEN NULLIF(left(btrim(:plz), 20), '')
                                        WHEN w.code IS NOT DISTINCT FROM k.shipping_country THEN k.shipping_zipcode
                                   END,
                active = now()
           FROM (SELECT CASE WHEN btrim(:land) = '' THEN NULL ELSE shop_country_code(:land_code) END AS code) w
          WHERE k.uuid = :cart_uuid
            AND (btrim(:land_leer) = ''
                 OR (w.code IS NOT NULL
                     AND (NOT EXISTS (SELECT 1 FROM sales_channel_country_shop cc WHERE cc.channel_id = k.channel_id)
                          OR EXISTS (SELECT 1 FROM sales_channel_country_shop cc
                                      WHERE cc.channel_id = k.channel_id AND cc.iso_code = w.code))))
      RETURNING k.uuid",
        [':land' => $land, ':land_code' => $land, ':land_leer' => $land, ':cart_uuid' => $cartUuid,
         ':plz_gesetzt' => null === $plz ? 0 : 1, ':plz' => (string)$plz]
    );
    if (!$zeile) {
        throw new ApiError('SHIPPING_COUNTRY_NOT_DELIVERED', 'In dieses Land wird nicht geliefert');
    }
}

/**
 * Lieferziel, mit dem der Warenkorb rechnet, solange die Kasse keine Adresse nennt
 *
 * Das vom Kunden gewaehlte Land (cartChooseCountry) geht vor, mit der dazu
 * angegebenen Postleitzahl; sonst die Standard-Lieferadresse des Kontos, die
 * Rechnungsadresse oder — leer — das Land des Mandanten
 * (shopShippingDestination).
 *
 * @param object $db Company-Datenbankverbindung
 * @param string $cartUuid Warenkorb-Kennung
 * @param int|null $customerId Kunde
 * @return array{land: string, plz: string} land = ISO-Code oder Freitext, leer = Mandantenland
 */
function cartShippingDestination($db, string $cartUuid, ?int $customerId): array {
    $zeile = $db->getOne(
        "SELECT COALESCE(shipping_country, '') AS land, COALESCE(shipping_zipcode, '') AS plz
           FROM carts_hugoshop WHERE uuid = :cart_uuid",
        [':cart_uuid' => $cartUuid]
    );
    $gewaehlt = trim((string)($zeile['land'] ?? ''));
    return '' !== $gewaehlt
        ? ['land' => $gewaehlt, 'plz' => trim((string)($zeile['plz'] ?? ''))]
        : shopShippingDestination($db, $customerId, [], true);
}

/**
 * Lieferland, mit dem der Warenkorb rechnet, solange die Kasse keine Adresse nennt
 *
 * @param object $db Company-Datenbankverbindung
 * @param string $cartUuid Warenkorb-Kennung
 * @param int|null $customerId Kunde
 * @return string ISO-Code oder Freitext, leer = Mandantenland
 */
function cartShippingCountry($db, string $cartUuid, ?int $customerId): string {
    return cartShippingDestination($db, $cartUuid, $customerId)['land'];
}

/**
 * Lieferadresse aus der Kasse, vereinheitlicht
 *
 * Die Kasse schickt adresses.shipping in drei Formen (checkout-data.js):
 *   {default: true, id: "12"}   gespeicherte Lieferadresse
 *   {default: true, id: null}   keine abweichende — an die Rechnungsadresse
 *   {default: false, id: null, name, street, …}  neue Adresse
 * Frueher wurde bei default die ganze Angabe verworfen, und die Rechnung las
 * shipto_id statt id — eine gewaehlte gespeicherte Adresse kam nie an.
 *
 * @param mixed $adresse adresses.shipping oder schon vereinheitlicht
 * @return array ['shipto_id' => int], Adressfelder oder [] (Rechnungsadresse)
 */
function shopDeliveryAddress($adresse): array {
    if (!is_array($adresse)) {
        return [];
    }
    $id = (int)($adresse['shipto_id'] ?? $adresse['id'] ?? 0);
    if ($id > 0) {
        return ['shipto_id' => $id];
    }
    if (empty($adresse['default']) && (!empty($adresse['name']) || !empty($adresse['street']))) {
        unset($adresse['default'], $adresse['id'], $adresse['shipto_id']);
        return $adresse;
    }
    return [];
}

/**
 * Lieferziel einer Lieferadresse: Land als Freitext und Postleitzahl
 *
 * Gespeicherte Lieferadresse (nur eine des Kunden), neue Adresse oder — ohne
 * Angabe — die Rechnungsadresse des Kunden. Mit $standard gilt ohne Angabe
 * zuerst die Standard-Lieferadresse des Kontos: so rechnet der Warenkorb, bevor
 * in der Kasse gewaehlt wird. Ohne Kunden (Gast) bleibt es leer, das heisst
 * Mandantenland. Land und Postleitzahl stammen immer aus derselben Adresse
 * (Postleitzahlgebiete, 2026-12-10).
 *
 * @param object $db Company-Datenbankverbindung
 * @param int|null $customerId Kunde
 * @param array $lieferadresse Ergebnis von shopDeliveryAddress()
 * @param bool $standard ohne Angabe die Standard-Lieferadresse verwenden
 * @return array{land: string, plz: string} land leer = Mandantenland
 */
function shopShippingDestination($db, ?int $customerId, array $lieferadresse = [], bool $standard = false): array {
    if (!isset($lieferadresse['shipto_id']) && (!empty($lieferadresse['name']) || !empty($lieferadresse['street']))) {
        return ['land' => trim((string)($lieferadresse['country'] ?? '')),
                'plz'  => trim((string)($lieferadresse['zipcode'] ?? ''))];
    }
    if (!$customerId) {
        return ['land' => '', 'plz' => ''];
    }
    // die erste Adresse mit Land: gewaehlte Lieferadresse, Standard-Lieferadresse, Rechnungsadresse
    $zeile = $db->getOne(
        "SELECT a.land, a.plz
           FROM (SELECT 1 AS rang, s.shiptocountry AS land, s.shiptozipcode AS plz
                   FROM shipto s
                  WHERE s.shipto_id = :shipto_id AND s.trans_id = :kunde_a
                    AND COALESCE(s.module, 'CT') = 'CT'
                 UNION ALL
                 SELECT 2, s.shiptocountry, s.shiptozipcode
                   FROM shipto s
                   JOIN customer_ext ce ON ce.portal_shipto_id = s.shipto_id
                  WHERE :standard = 1
                    AND ce.customer_id = :kunde_b AND s.trans_id = :kunde_c
                    AND COALESCE(s.module, 'CT') = 'CT'
                 UNION ALL
                 SELECT 3, c.country, c.zipcode FROM customer c WHERE c.id = :kunde_d) a
          WHERE a.land IS NOT NULL
          ORDER BY a.rang
          LIMIT 1",
        [
            ':shipto_id' => (int)($lieferadresse['shipto_id'] ?? 0),
            ':kunde_a'   => $customerId,
            ':kunde_b'   => $customerId,
            ':kunde_c'   => $customerId,
            ':kunde_d'   => $customerId,
            ':standard'  => $standard ? 1 : 0,
        ]
    );
    return ['land' => trim((string)($zeile['land'] ?? '')), 'plz' => trim((string)($zeile['plz'] ?? ''))];
}

/**
 * Land der Lieferadresse als Freitext (shopShippingDestination)
 *
 * @param object $db Company-Datenbankverbindung
 * @param int|null $customerId Kunde
 * @param array $lieferadresse Ergebnis von shopDeliveryAddress()
 * @param bool $standard ohne Angabe die Standard-Lieferadresse verwenden
 * @return string Freitext, leer = Mandantenland
 */
function shopShippingCountry($db, ?int $customerId, array $lieferadresse = [], bool $standard = false): string {
    return shopShippingDestination($db, $customerId, $lieferadresse, $standard)['land'];
}

/**
 * Bricht ab, wenn der Versand nicht moeglich ist
 *
 * Vor dem Bezahlen (dev/shop-versand.md, W2, W3, W8): ohne passende
 * Versandart kein Kauf. Der Code nennt den Grund, die Oberflaeche uebersetzt
 * ihn.
 *
 * @param array $korb Ergebnis von cartRead()
 * @return void
 * @throws ApiError SHIPPING_*, CART_MIN_QUANTITY
 */
function cartRequireShipping(array $korb): void {
    $gruende = [
        'country_unknown'       => ['SHIPPING_COUNTRY_UNKNOWN', 'Das Land der Lieferadresse ist unbekannt'],
        'country_not_delivered' => ['SHIPPING_COUNTRY_NOT_DELIVERED', 'In dieses Land liefern wir nicht'],
        'weight_missing'        => ['SHIPPING_ON_REQUEST', 'Versand auf Anfrage'],
        'assigned_unfit'        => ['SHIPPING_ASSIGNED_UNFIT', 'Die Versandart dieser Bestellung passt nicht'],
        'no_method'             => ['SHIPPING_NO_METHOD', 'Für diese Bestellung gibt es keine Versandart'],
        // Postleitzahlgebiete (2026-12-10)
        'zipcode_missing'       => ['SHIPPING_ZIPCODE_MISSING', 'Für den Versand fehlt die Postleitzahl des Lieferorts'],
        'zipcode_not_delivered' => ['SHIPPING_ZIPCODE_NOT_DELIVERED', 'An diese Postleitzahl liefern wir diese Bestellung nicht'],
    ];
    $status = (string)($korb['shippingStatus'] ?? 'ok');
    if (isset($gruende[$status])) {
        throw new ApiError($gruende[$status][0], $gruende[$status][1]);
    }

    // Mindestabnahme (Entscheidung 5): der Warenkorb hebt beim Hineinlegen an;
    // hier faellt nur auf, was vor einer geaenderten Mindestmenge darin lag
    foreach ($korb['positions'] ?? [] as $position) {
        if (null !== ($position['minQuantity'] ?? null) && $position['quantity'] < $position['minQuantity']) {
            throw new ApiError('CART_MIN_QUANTITY',
                'Mindestabnahme nicht erreicht: '.$position['label'].' ('.$position['minQuantity'].')');
        }
    }
}

/**
 * Leert den Warenkorb
 *
 * @param object $db Company-Datenbankverbindung
 * @param string $cartUuid Warenkorb-Kennung
 * @return void
 */
function cartClear($db, string $cartUuid): void {
    // Mit den Positionen geht die Versandwahl (Versandwahl in der Kasse,
    // 2026-10-30): die naechste Bestellung beginnt wieder mit der Vorauswahl
    $db->execute(
        "WITH weg AS (
             DELETE FROM cart_parts_hugoshop WHERE cart_uuid = :cart_uuid RETURNING 1
         )
         UPDATE carts_hugoshop SET shipping_method_id = NULL WHERE uuid = :korb",
        [':cart_uuid' => $cartUuid, ':korb' => $cartUuid]
    );
}

/**
 * Fuehrt den Gastkorb mit dem Warenkorb des Kunden zusammen
 *
 * Wird beim Anmelden gerufen — über den Haken login des Kundenportals
 * (lib/portal_hooks.php). Drei Faelle, alle in einem Vorgang:
 *
 *   kein Kundenkorb        der Gastkorb wird zum Kundenkorb
 *   kein Gastkorb          der Kundenkorb wird an den Kontext gehaengt
 *   beide vorhanden        Mengen addieren, Gastkorb loeschen
 *
 * Beim Zusammenfuehren entscheidet der eindeutige Index ueber
 * (cart_uuid, parts_id), ob eine Position addiert oder angelegt wird.
 *
 * Nur Warenkoerbe desselben HugoShops: Kundenkonten gelten fuer alle
 * HugoShops des Mandanten (M1), Warenkoerbe nicht — Preise und Angebot
 * gehoeren zum Kanal.
 *
 * @param object $db Company-Datenbankverbindung
 * @param string $uuid Wert des Kontext-Cookies
 * @param int $customerId Angemeldeter Kunde
 * @return void
 */
function cartMergeIntoCustomerCart($db, string $uuid, int $customerId): void {
    $context = portalContextRequire($db, $uuid);
    $gastKorb = $context['cart_uuid'] ?? null;

    // Webseite ohne HugoShop: nichts zusammenzuführen
    try {
        $kanal = shopChannelOfWebsite($db, (int)$context['website_id']);
    } catch (ApiError $e) {
        return;
    }

    $kundenKorb = $db->getOne(
        "SELECT uuid FROM carts_hugoshop
          WHERE customer_id = :customer_id AND (:gast_korb::text IS NULL OR uuid <> :gast_korb)
            AND channel_id = CAST(:kanal AS integer)
          ORDER BY active DESC LIMIT 1",
        [':customer_id' => $customerId, ':gast_korb' => $gastKorb, ':kanal' => $kanal]
    );
    $kundenKorb = $kundenKorb['uuid'] ?? null;

    // Kein Kundenkorb: der mitgebrachte Korb gehoert jetzt dem Kunden.
    if (null === $kundenKorb) {
        if (null !== $gastKorb) {
            $db->execute(
                "UPDATE carts_hugoshop SET customer_id = :customer_id WHERE uuid = :cart_uuid",
                [':customer_id' => $customerId, ':cart_uuid' => $gastKorb]
            );
        }
        return;
    }

    // Kein mitgebrachter Korb: den vorhandenen anhaengen.
    if (null === $gastKorb) {
        $db->execute(
            "UPDATE portal_context_oserp SET cart_uuid = :cart_uuid WHERE uuid = :uuid",
            [':cart_uuid' => $kundenKorb, ':uuid' => $uuid]
        );
        return;
    }

    // Beide: Positionen uebertragen, Kontext umhaengen, Gastkorb loeschen.
    $db->execute(
        "INSERT INTO cart_parts_hugoshop (cart_uuid, parts_id, amount)
         SELECT :kunden_korb, parts_id, amount
           FROM cart_parts_hugoshop WHERE cart_uuid = :gast_korb
         ON CONFLICT (cart_uuid, parts_id)
         DO UPDATE SET amount = cart_parts_hugoshop.amount + EXCLUDED.amount",
        [':kunden_korb' => $kundenKorb, ':gast_korb' => $gastKorb]
    );

    $db->execute(
        "UPDATE portal_context_oserp SET cart_uuid = :kunden_korb WHERE uuid = :uuid",
        [':kunden_korb' => $kundenKorb, ':uuid' => $uuid]
    );

    // Der Gastkorb haengt an keinem Kontext mehr; seine Positionen sind
    // uebertragen. ON DELETE CASCADE raeumt sie mit weg.
    $db->execute(
        "DELETE FROM carts_hugoshop WHERE uuid = :gast_korb",
        [':gast_korb' => $gastKorb]
    );
}

/**
 * Lehnt einen Warenkorb mit Artikeln ab, die der Shop nicht mehr anbietet
 *
 * O2: ein Artikel kann abgewählt werden, während er in einem Warenkorb liegt.
 * Geprüft wird vor dem Kauf — beim Kauf auf Rechnung und vor der Zahlung bei
 * PayPal, nicht nach ihr: dann ist das Geld schon unterwegs und die Rechnung
 * muss entstehen.
 *
 * @param array $korb Ergebnis von cartRead()
 * @return void
 * @throws ApiError CART_NOT_OFFERED mit den Bezeichnungen der Positionen
 */
function cartRequireOffered(array $korb): void {
    $weg = array_values(array_filter($korb['positions'] ?? [], fn($p) => empty($p['offered'])));
    if ($weg) {
        throw new ApiError('CART_NOT_OFFERED',
            'Nicht mehr im Shop: '.implode(', ', array_column($weg, 'label')).'. Bitte aus dem Warenkorb entfernen.');
    }
}
