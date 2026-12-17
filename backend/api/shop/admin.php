<?php
// backend/api/shop/admin.php
//
// Aktionen des Admin-Panels der Shop-Erweiterung — fuer die Mitarbeiter des
// Shop-Betreibers, mit normaler OpensourceERP-Sitzung und Rechtepruefung.
//
// Bestelluebersicht, Zahlungsstaende, Artikel-Shopdaten, Weiterleitungen und
// Widerrufe kommen mit den Stufen 5 und 6 dazu.

/**
 * Prüft, ob die Shop-Erweiterung einsatzbereit eingerichtet ist
 *
 * Die Einstellungen lassen sich einzeln speichern, ohne dass jemand merkt,
 * dass eine fehlt — der Shop meldet sich dann erst im Betrieb. Diese Auskunft
 * sammelt die Punkte, die den Betrieb verhindern oder einschraenken, damit das
 * Admin-Panel sie an einer Stelle zeigen kann.
 *
 * Zugangsdaten werden nur auf Vorhandensein geprüft und nie zurückgegeben.
 *
 * @param array $data Eingabedaten (wird nicht verwendet)
 * @return void Gibt JSON mit der Einrichtungsprüfung aus
 * @testdata {}
 */
function getShopStatus($data) {
    // kivitendo bringt die passenden Rechte bereits mit: shop_order (Bestellungen),
    // shop_part_edit (Artikel-Shopdaten) und edit_shop_config (Einstellungen).
    // Die Erweiterung braucht deshalb keine eigenen. Fuer die Auskunft genuegt
    // eines von beiden — sie sagt nur, was noch fehlt.
    permit(['shop_order', 'edit_shop_config'], false);
    $db = DbhCompany::begin();

    // Eine Abfrage für alles, was in der Datenbank nachzuschlagen ist
    $stand = $db->getOne(
        "SELECT
            -- Versand (dev/shop-versand.md): ohne aktive Versandart mit
            -- Preisstufe läuft jede Bestellung als „Standard“ ohne Kosten
            shop_shipping_configured() AS versandart,
            -- Mandantenland (defaults.address_country): ohne Zuordnung meldet der
            -- Warenkorb für Gäste „Land der Lieferadresse unbekannt“ (shop_country_code)
            shop_country_code('') IS NOT NULL AS firmenland,
            (SELECT COUNT(*) FROM employee WHERE login = :kontakt AND NOT deleted) > 0 AS kontakt,
            (SELECT COUNT(*) FROM chart WHERE description ILIKE :forderungskonto) > 0 AS forderungskonto,
            (SELECT COUNT(*) FROM tax_zones WHERE description ILIKE :taxzone) > 0 AS taxzone,
            (SELECT COUNT(*) FROM currencies WHERE name ILIKE :currency) > 0 AS currency,
            -- Eingeschaltete Kanäle mit ihren Kennzahlen: angebotene Artikel,
            -- dazu Warenkörbe und Kundenanmeldungen (nur HugoShops haben welche)
            (SELECT COALESCE(json_agg(json_build_object(
                        'id', c.id, 'type', c.type, 'name', c.name,
                        'parts', (SELECT COUNT(*) FROM parts_channel_shop pc
                                   WHERE pc.channel_id = c.id AND pc.active),
                        -- eBay: angebotene Artikel ohne eigene Kategorie — sie
                        -- brauchen die Standardkategorie des Kanals. Übernommene
                        -- Angebote behalten die ihre (shopEbayReviseLegacy)
                        'no_category', (SELECT COUNT(*) FROM parts_channel_shop pc
                                         WHERE pc.channel_id = c.id AND pc.active AND c.type = 'ebay'
                                           AND COALESCE(pc.settings ->> 'category_id', '') = ''
                                           AND btrim(COALESCE(pc.sync_data ->> 'legacy_item_id', '')) = ''),
                        -- eBay: angebotene Artikel, denen keine Versandart eine
                        -- Versandrichtlinie gibt — sie brauchen die allgemeine
                        -- des Kanals (Bedingung wie in shopEbayPublishPartNow)
                        'no_fulfillment', (SELECT COUNT(*) FROM parts_channel_shop pc
                                            WHERE pc.channel_id = c.id AND pc.active AND c.type = 'ebay'
                                              AND btrim(COALESCE(pc.sync_data ->> 'legacy_item_id', '')) = ''
                                              AND NOT EXISTS (
                                                  SELECT 1 FROM parts_shipping_method_shop pm
                                                    JOIN shipping_method_shop m ON m.id = pm.shipping_method_id AND m.active
                                                   WHERE pm.parts_id = pc.parts_id AND NOT pm.together_only
                                                     AND btrim(COALESCE(c.settings -> 'fulfillment_policies' ->> m.id::text, '')) <> '')),
                        'carts', (SELECT COUNT(*) FROM carts_hugoshop k WHERE k.channel_id = c.id),
                        -- Kundenanmeldungen: Sitzungen mit Kundenkonto. Eine Sitzung
                        -- entsteht für jeden Besucher; Gäste haben kein Konto
                        'logins', (SELECT COUNT(*) FROM portal_context_oserp x
                                     JOIN customer_ext ce ON ce.customer_id = x.customer_id
                                    WHERE x.website_id = c.website_id AND NOT ce.portal_guest))
                        -- Reihenfolge wie in der Ansicht „Verkaufskanäle“: umgekehrt
                        ORDER BY c.sortkey DESC NULLS FIRST, c.id DESC), '[]')
               FROM sales_channel_shop c WHERE c.active) AS kanaele,
            EXISTS (SELECT 1 FROM sales_channel_shop WHERE active AND round_99) AS rundung_99,
            EXISTS (SELECT 1 FROM sales_channel_shop WHERE type = 'hugoshop' AND active) AS hugoshop_an,
            EXISTS (SELECT 1 FROM sales_channel_shop WHERE type = 'ebay' AND active) AS ebay_an,
            EXISTS (SELECT 1 FROM bin
                     WHERE id::text = btrim((SELECT value FROM defaults_oserp
                                              WHERE key = 'shop_stock_bin_id'))) AS lagerplatz,
            -- Nur Dropshipping: kein eigenes Lager, also auch kein Lagerplatz nötig
            COALESCE((SELECT lower(btrim(value)) IN ('t', 'true', '1', 'y', 'yes')
                        FROM defaults_oserp WHERE key = 'shop_dropshipping_default'), false) AS nur_dropshipping",
        [
            ':kontakt'         => shopConfigValue($db, 'shop_contact_login'),
            ':forderungskonto' => '%'.shopConfigValue($db, 'shop_target_account').'%',
            ':taxzone'         => shopConfigValue($db, 'shop_standard_taxzone', 'Inland'),
            ':currency'        => shopConfigValue($db, 'shop_standard_currency', 'EUR'),
        ]
    );

    $wahr = fn($wert) => in_array($wert, ['t', true, 1, '1'], true);

    // Ohne diese Punkte nimmt der oeffentliche Zugang keine Bestellung an
    $blockierend = [];
    if (!$wahr($stand['forderungskonto'])) {
        $blockierend[] = 'shop_target_account';
    }
    if (!$wahr($stand['taxzone'])) {
        $blockierend[] = 'shop_standard_taxzone';
    }
    if (!$wahr($stand['currency'])) {
        $blockierend[] = 'shop_standard_currency';
    }

    // Ohne diese laeuft der Shop, aber eingeschraenkt
    $hinweise = [];
    if ('' === shopConfigValue($db, 'shop_contact_login') || !$wahr($stand['kontakt'])) {
        $hinweise[] = 'shop_contact_login';
    }
    if ('' === shopConfigValue($db, 'shop_payment_iban')) {
        $hinweise[] = 'shop_payment_iban';
    }

    // Je eingeschaltetem Kanal seine Einstellungen (dev/shop-mehrere-kanaele.md).
    // Die Schlüssel bleiben die bisherigen Feldnamen — die Übersicht übersetzt
    // sie und zeigt sie unter dem Namen des Kanals (blocking_channels,
    // hint_channels).
    $kanaele = json_decode((string)($stand['kanaele'] ?? '[]'), true) ?: [];
    $hugoshops = array_values(array_filter($kanaele, fn($k) => 'hugoshop' === $k['type']));
    $veroeffentlichung = [];

    // Bestellungen nimmt jeder HugoShop für sich an: je Kanal, was ihm fehlt —
    // die Angaben des Mandanten (oben) fehlen jedem, der Shop-Schlüssel nur ihm
    $mandantFehlt = $blockierend;
    $kanalFehlt = [];
    // Hinweise je Kanal (Name und Art), damit klar ist, wo etwas fehlt; in
    // $hinweise und $veroeffentlichung bleibt, was den Mandanten betrifft
    $kanalHinweise = [];

    foreach ($hugoshops as $kanal) {
        $id = (int)$kanal['id'];
        $leer = fn(string $key) => '' === shopChannelValue($db, $id, $key);
        // Zugang, Adresse und HugoCMS stehen seit dem Kundenportal an der
        // Webseite des Kanals (website_oserp)
        $leerSeite = fn(string $key) => '' === shopSiteValue($db, $id, $key);
        $fehlt = $mandantFehlt;
        $hin = 0 === (int)$kanal['parts'] ? ['no_parts_offered'] : [];
        $probleme = [];

        if (shopWebsiteOfChannel($db, $id) <= 0) {
            $blockierend[] = 'shop_website';
            $fehlt[] = 'shop_website';
        }
        if ($leerSeite('public_key')) {
            $blockierend[] = 'shop_public_key';
            $fehlt[] = 'shop_public_key';
        }
        // Geprueft wird das Paar, das gerade gilt — im Testbetrieb nuetzen die
        // Echtbetrieb-Zugangsdaten nichts und umgekehrt.
        $paypal = shopChannelBool($db, $id, 'paypal_sandbox', true) ? 'paypal_sandbox_' : 'paypal_live_';
        if ($leer($paypal.'client_id') || $leer($paypal.'secret')) {
            $hin[] = 'shop_'.$paypal.'client_id';
        }
        if ($leerSeite('base_url')) {
            $hin[] = 'shop_base_url';
        }
        // Testumgebung ist kein fehlender Punkt, sondern ein Zustand: eigene
        // Zeile im Kasten des Kanals statt unter „es fehlt noch“
        $sandbox = shopChannelBool($db, $id, 'paypal_sandbox', true);

        // Veröffentlichung über HugoCMS: ohne Adresse und Schlüssel entsteht
        // keine Webseite — das gehört zu dem, was dem Kanal fehlt. Ob beides
        // stimmt, prüft der Knopf in der Kanalkarte; ein Aufruf bei jedem
        // Öffnen der Übersicht wäre zu teuer. Der Grund einer ungültigen
        // Adresse steht bei den Hinweisen des Kanals.
        $adresse = shopHugoCmsUrl(shopSiteValue($db, $id, 'hugocms_url'));
        if ('' !== $adresse['fehler']) {
            $blockierend[] = 'shop_hugocms_url';
            $fehlt[] = 'shop_hugocms_url';
            $probleme[] = $adresse['fehler'];
        }
        if ($leerSeite('hugocms_key')) {
            $blockierend[] = 'shop_hugocms_key';
            $fehlt[] = 'shop_hugocms_key';
        }

        if ($fehlt) {
            $kanalFehlt[] = ['channel_id' => $id, 'name' => (string)$kanal['name'], 'missing' => $fehlt];
        }
        if ($hin || $probleme || $sandbox) {
            $kanalHinweise[] = ['channel_id' => $id, 'name' => (string)$kanal['name'], 'type' => 'hugoshop',
                                'hints' => array_values(array_unique($hin)),
                                'publish_problems' => array_values(array_unique($probleme)),
                                'paypal_sandbox' => $sandbox];
        }
    }

    // V18: Die HugoShop-Punkte gelten nur mit eingeschaltetem HugoShop — etwa
    // bei einem Mandanten, der nur über eBay verkauft, fehlt nichts davon.
    if (!$hugoshops) {
        $blockierend = [];
        $hinweise = [];
        $veroeffentlichung = [];
    }

    // Ohne Versandart nimmt der HugoShop Bestellungen an, berechnet aber
    // keinen Versand — kein fehlender Punkt, aber eine eigene Warnung
    $versandFehlt = $hugoshops && !$wahr($stand['versandart']);

    // Ohne Land der Firmenadresse rechnet der Warenkorb für Besucher ohne
    // Lieferadresse keinen Versand: Meldung „Land unbekannt“, obwohl die
    // Ursache in den Firmendaten liegt (Firmenkonfiguration → Firmendaten)
    $firmenlandFehlt = $hugoshops && !$wahr($stand['firmenland']);

    // eBay-Kanäle: ohne diese Angaben lehnt eBay jedes Angebot ab; die
    // Standardkategorie fehlt nur, wenn ein Artikel keine eigene hat, die
    // Versandrichtlinie nur, wenn einer keine über seine Versandart bekommt
    foreach (array_filter($kanaele, fn($k) => 'ebay' === $k['type']) as $kanal) {
        $ebay = function_exists('shopEbayConfig') ? shopEbayConfig($db, (int)$kanal['id']) : [];
        $leer = fn(string $key) => '' === trim((string)($ebay[$key] ?? ''));
        $hin = 0 === (int)$kanal['parts'] ? ['no_parts_offered'] : [];
        foreach ([
            'ebay_client_id'          => $leer('client_id') || $leer('client_secret') || $leer('refresh_token'),
            'ebay_public_host'        => $leer('public_host'),
            'ebay_category_id'        => $leer('default_category_id') && (int)$kanal['no_category'] > 0,
            'ebay_location_key'       => $leer('merchant_location_key'),
            'ebay_payment_policy'     => $leer('payment_policy_id'),
            'ebay_return_policy'      => $leer('return_policy_id'),
            'ebay_fulfillment_policy' => $leer('fulfillment_policy_id') && (int)$kanal['no_fulfillment'] > 0,
        ] as $punkt => $fehlt) {
            if ($fehlt) {
                $hin[] = $punkt;
            }
        }
        if ($hin) {
            $kanalHinweise[] = ['channel_id' => (int)$kanal['id'], 'name' => (string)$kanal['name'], 'type' => 'ebay',
                                'hints' => $hin, 'publish_problems' => [], 'paypal_sandbox' => false];
        }
    }
    $blockierend = array_values(array_unique($blockierend));
    $hinweise = array_values(array_unique($hinweise));
    $veroeffentlichung = array_values(array_unique($veroeffentlichung));

    // O14: Ohne Lagerplatz buchen Verkäufe kein Lager aus — der gemeinsame
    // Bestand stimmt dann nicht, und eBay meldet den alten. Nicht, wenn der
    // Mandant nur Dropshipping betreibt (shop_dropshipping_default): dann
    // gibt es kein eigenes Lager
    if (($wahr($stand['hugoshop_an']) || $wahr($stand['ebay_an'])) && !$wahr($stand['lagerplatz'])
        && !$wahr($stand['nur_dropshipping'])) {
        $hinweise[] = 'shop_stock_bin_id';
    }

    // Empfehlungen: nichts fehlt, aber eine andere Einstellung wäre besser.
    // Rundung auf ,99 bei Nettopreisen in den Stammdaten (V2d): der Nettopreis
    // wird aus dem gerundeten Bruttopreis zurückgerechnet, und die Rechnung
    // kann um einen Cent vom Warenkorb abweichen.
    $empfehlungen = [];
    if ($wahr($stand['rundung_99']) && !shopConfigBool($db, 'shop_tax_included')) {
        $empfehlungen[] = 'channel_round_99_net';
    }

    resultInfo(true, '', [
        'ready'     => empty($blockierend),
        'blocking'  => $blockierend,
        // Je HugoShop, der noch keine Bestellungen annimmt: Name und was fehlt
        'blocking_channels' => $kanalFehlt,
        'shipping_missing' => $versandFehlt,
        'company_country_missing' => $firmenlandFehlt,
        // Mandant: gilt für alle Kanäle; je Kanal: hint_channels
        'hints'     => $hinweise,
        'hint_channels' => $kanalHinweise,
        'recommendations' => $empfehlungen,
        'publish_problems' => $veroeffentlichung,
        // Kennzahlen je eingeschaltetem Kanal: angebotene Artikel; Warenkörbe
        // und Kundenanmeldungen bei HugoShops
        'counts'    => [
            'channels' => array_map(fn($k) => [
                'channel_id' => (int)$k['id'], 'type' => (string)$k['type'],
                'name' => (string)$k['name'], 'parts' => (int)$k['parts'],
                'carts' => (int)$k['carts'], 'logins' => (int)$k['logins'],
            ], $kanaele),
        ],
    ]);
}

/**
 * Bestellungen des Shops
 *
 * Nur Rechnungen, die über einen Verkaufskanal entstanden sind — erkennbar an
 * der Verknüpfung in ar_link_hugoshop (HugoShop) oder ebay_orders (eBay).
 * Rechnungen aus der Faktura bleiben aussen vor; für die gibt es die
 * Belegübersicht. Bestell- und Lieferstatus kommen aus shop_order_state()
 * (dev/shop-bestellstatus.md).
 *
 * @param array $data['open'] Optional true: nur unbezahlte
 * @param array $data['open_delivery'] Optional true: nur noch nicht (ganz) versandte
 * @param string $data['invnumber'] Optional: nur Rechnungen, deren Nummer diese Zeichenfolge enthält
 * @param array $data['limit'] Optional Höchstzahl (Vorgabe 100)
 * @return void
 * @testdata {"limit": 20, "invnumber": ""}
 */
function getShopOrders($data) {
    permit(['shop_order', 'edit_shop_config'], false);
    $db = DbhCompany::begin();

    $nurOffene = !empty($data['open']);
    $nurOffeneLieferung = !empty($data['open_delivery']);
    $rechnungsnummer = (string)($data['invnumber'] ?? '');
    $limit = (int)($data['limit'] ?? 100);

    resultInfo(true, '', ['results' => $db->getAll(
        "WITH bestellung AS (
             SELECT al.ar_id, al.channel_id, al.uuid, NULL::text AS ebay_order_id
               FROM ar_link_hugoshop al
              WHERE al.ar_id IS NOT NULL
             UNION ALL
             SELECT e.ar_id, e.channel_id, NULL, e.ebay_order_id
               FROM ebay_orders e
              WHERE e.ar_id IS NOT NULL
             UNION ALL
             -- Verkäufe über Kleinanzeigen mit Rechnung (dev/shop-kleinanzeigen.md)
             SELECT v.ar_id, v.channel_id, NULL, NULL
               FROM kleinanzeigen_sale_shop v
              WHERE v.ar_id IS NOT NULL
         )
         SELECT ar.id AS ar_id, ar.invnumber, ar.transdate, ar.duedate,
                TRUNC(ar.amount, 2) AS amount, TRUNC(ar.paid, 2) AS paid,
                (SELECT name FROM currencies WHERE id = ar.currency_id) AS currency,
                c.id AS customer_id, c.name AS customer, c.customernumber,
                ce.portal_guest AS guest,
                b.channel_id, k.name AS channel_name, k.type AS channel_type,
                b.ebay_order_id,
                al.uuid AS ar_link, al.paypal, al.paypal_order_id,
                al.payment_status, al.payment_reason, al.payment_mtime,
                (SELECT COUNT(*) FROM invoice WHERE trans_id = ar.id) AS positions,
                st.order_status, st.order_auto, st.order_manual,
                st.delivery_status, st.delivery_auto, st.delivery_manual,
                -- bezahlt wie für Filter und Bestellstatus: eBay, gebuchte
                -- Zahlungen oder PayPal COMPLETED (shop_order_state)
                st.paid AS is_paid
           FROM bestellung b
           JOIN ar ON ar.id = b.ar_id
           JOIN customer c ON c.id = ar.customer_id
           LEFT JOIN customer_ext ce ON ce.customer_id = c.id
           LEFT JOIN ar_link_hugoshop al ON al.uuid = b.uuid
           LEFT JOIN sales_channel_shop k ON k.id = b.channel_id
          CROSS JOIN LATERAL shop_order_state(ar.id) st
          WHERE (NOT :nur_offene OR NOT st.paid)
            AND (NOT :nur_offene_lieferung
                 OR (st.delivery_status IN ('open', 'partially_shipped') AND st.order_status <> 'cancelled'))
            -- Teil der Rechnungsnummer, ohne Groß-/Kleinschreibung; die leere
            -- Angabe steht in jeder Nummer an Stelle 1 und filtert nichts
            AND POSITION(LOWER(TRIM(CAST(:rechnungsnummer AS text))) IN LOWER(ar.invnumber)) > 0
          ORDER BY ar.id DESC
          LIMIT :limit",
        [':nur_offene' => $nurOffene, ':nur_offene_lieferung' => $nurOffeneLieferung,
         ':rechnungsnummer' => $rechnungsnummer, ':limit' => $limit]
    )]);
}

/**
 * Bestell- und Lieferstatus einer einzelnen Rechnung
 *
 * Für die Karte der Shop-Erweiterung in der Rechnungsansicht. Ist die
 * Rechnung keine Shop-Bestellung (weder ar_link_hugoshop noch ebay_orders),
 * kommt null — die Karte bleibt dann weg.
 *
 * @param int $data['ar_id'] Rechnung
 * @return void results: Kanal, Status wie getShopOrders, zuletzt gemeldeter Lieferstatus — oder null
 * @testdata {"ar_id": 1}
 */
function getShopOrderStatus($data) {
    permit(['shop_order', 'edit_shop_config'], false);
    $db = DbhCompany::begin();

    $arId = (int)($data['ar_id'] ?? 0);

    resultInfo(true, '', ['results' => $db->getOne(
        "WITH bestellung AS (
             SELECT al.ar_id, al.channel_id, NULL::text AS ebay_order_id
               FROM ar_link_hugoshop al
              WHERE al.ar_id = :ar_hugoshop
             UNION ALL
             SELECT e.ar_id, e.channel_id, e.ebay_order_id
               FROM ebay_orders e
              WHERE e.ar_id = :ar_ebay
         )
         SELECT b.ar_id, b.channel_id, k.name AS channel_name, k.type AS channel_type,
                b.ebay_order_id,
                st.order_status, st.order_auto, st.order_manual,
                st.delivery_status, st.delivery_auto, st.delivery_manual,
                s.delivery_notified, s.delivery_notified_mtime
           FROM bestellung b
           LEFT JOIN sales_channel_shop k ON k.id = b.channel_id
           LEFT JOIN ar_status_shop s ON s.ar_id = b.ar_id
          CROSS JOIN LATERAL shop_order_state(b.ar_id) st
          LIMIT 1",
        [':ar_hugoshop' => $arId, ':ar_ebay' => $arId]
    ) ?: null]);
}

/**
 * Setzt den Bestell- oder Lieferstatus einer Bestellung von Hand
 *
 * Ein leerer Status nimmt die Angabe von Hand zurück: dann gilt wieder, was
 * shop_order_state() ableitet. Ändert sich dabei der Lieferstatus einer
 * HugoShop-Bestellung, geht die Mail an den Kunden sofort hinaus — sofern
 * shop_delivery_status_mail eingeschaltet ist (dev/shop-bestellstatus.md).
 *
 * @param int $data['ar_id'] Rechnung der Bestellung
 * @param string $data['kind'] 'order' (Bestellstatus) oder 'delivery' (Lieferstatus)
 * @param string $data['status'] neuer Status, leer = automatisch
 * @return void Status der Bestellung (wie getShopOrders) und mail: off, skipped, sent, failed
 * @testdata {"ar_id": 1, "kind": "delivery", "status": "shipped"}
 */
function setShopOrderStatus($data) {
    permit(['shop_order', 'edit_shop_config'], false);
    $db = DbhCompany::begin();

    $arId = (int)($data['ar_id'] ?? 0);
    $art = (string)($data['kind'] ?? '');
    $status = trim((string)($data['status'] ?? ''));

    $erlaubt = [
        'order'    => ['open', 'processing', 'completed', 'cancelled'],
        'delivery' => ['open', 'partially_shipped', 'shipped', 'partially_returned', 'returned', 'cancelled'],
    ];
    if (!isset($erlaubt[$art]) || ('' !== $status && !in_array($status, $erlaubt[$art], true))) {
        resultInfo(false, 'ORDER_STATUS_INVALID', null, 'Diesen Status gibt es nicht.');
        return;
    }

    // Nur Bestellungen aus einem Verkaufskanal, nicht jede Rechnung
    $bestellung = $db->getOne(
        "SELECT EXISTS (SELECT 1 FROM ar_link_hugoshop WHERE ar_id = :ar_hugoshop)
             OR EXISTS (SELECT 1 FROM ebay_orders WHERE ar_id = :ar_ebay) AS gefunden",
        [':ar_hugoshop' => $arId, ':ar_ebay' => $arId]
    );
    if (!in_array($bestellung['gefunden'] ?? null, [true, 't', '1', 1], true)) {
        resultInfo(false, 'ORDER_NOT_FOUND', null, 'Zu dieser Rechnung gibt es keine Shop-Bestellung.');
        return;
    }

    $db->execute('order' === $art
        ? "INSERT INTO ar_status_shop (ar_id, order_status, order_mtime)
           VALUES (:ar_id, NULLIF(:status, ''), now())
           ON CONFLICT (ar_id) DO UPDATE SET order_status = EXCLUDED.order_status, order_mtime = now()"
        : "INSERT INTO ar_status_shop (ar_id, delivery_status, delivery_mtime)
           VALUES (:ar_id, NULLIF(:status, ''), now())
           ON CONFLICT (ar_id) DO UPDATE SET delivery_status = EXCLUDED.delivery_status, delivery_mtime = now()",
        [':ar_id' => $arId, ':status' => $status]
    );

    $mail = 'delivery' === $art ? shopSendDeliveryStatusMail($db, $arId) : 'skipped';

    $stand = $db->getOne("SELECT * FROM shop_order_state(:ar_id)", [':ar_id' => $arId]) ?: [];
    resultInfo(true, 'ORDER_STATUS_SAVED', $stand + ['ar_id' => $arId, 'mail' => $mail]);
}

/**
 * Rechnungen, deren Zahlung bei PayPal noch schwebt
 *
 * Solange niemand hinsieht, bleibt eine schwebende Zahlung offen stehen. Diese
 * Liste ist die Grundlage dafür, dass jemand hinsieht.
 *
 * @return void
 * @testdata {}
 */
function getPendingPayments($data) {
    permit(['shop_order', 'edit_shop_config'], false);
    $db = DbhCompany::begin();

    resultInfo(true, '', ['results' => paymentsPending($db, (int)($data['limit'] ?? 100))]);
}

/**
 * Fragt die schwebenden Zahlungen bei PayPal nach und trägt das Ergebnis ein
 *
 * Gebucht wird nichts: bestätigte Zahlungen sind danach als bezahlt vermerkt
 * und im ERP von Hand zu buchen — wie Überweisungen auch.
 *
 * @return void
 * @testdata {}
 */
function reconcileShopPayments($data) {
    permit(['shop_order', 'edit_shop_config'], false);
    $db = DbhCompany::begin();

    resultInfo(true, '', ['results' => paymentsReconcile($db, (int)($data['limit'] ?? 100))]);
}

/**
 * Verkaufte Artikel der Verkaufskanäle
 *
 * Je Artikel: in wie vielen Bestellungen und in welcher Menge er verkauft
 * wurde, wann zuletzt, über welche Kanäle — und was er heute kostet. Gezählt
 * werden die Positionen der Rechnungen aus den Verkaufskanälen (wie
 * getShopOrders) und die Verkäufe über Kleinanzeigen ohne Rechnung.
 * Stornierte Bestellungen (shop_order_state) und Versandartikel zählen nicht.
 *
 * Der aktuelle Preis ist der Bruttopreis in den Kanälen, in denen der Artikel
 * heute angeboten wird (price_min bis price_max; mit channel_id nur dieser
 * Kanal). Wird er nirgends mehr angeboten, steht dort der Bruttopreis der
 * Stammdaten und offered ist false.
 *
 * @param int $data['channel_id'] Optional: nur dieser Verkaufskanal (0 = alle)
 * @param int $data['days'] Optional: nur Verkäufe der letzten n Tage (0 = alle)
 * @return void results: parts_id, partnumber, description, unit, onhand, obsolete,
 *              orders, qty, last_sold, channels (JSON), price_min, price_max, offered, currency
 * @testdata {"channel_id": 0, "days": 90}
 */
function getShopSoldParts($data) {
    permit(['shop_order', 'edit_shop_config'], false);
    $db = DbhCompany::begin();

    resultInfo(true, '', ['results' => $db->getAll(
        "WITH filter AS (
             SELECT :channel_id::integer AS channel_id, :days::integer AS days
         ), bestellung AS (
             -- Rechnungen aus den Verkaufskanälen, jede einmal
             SELECT DISTINCT ON (q.ar_id) q.ar_id, q.channel_id
               FROM (SELECT al.ar_id, al.channel_id FROM ar_link_hugoshop al WHERE al.ar_id IS NOT NULL
                     UNION ALL
                     SELECT e.ar_id, e.channel_id FROM ebay_orders e WHERE e.ar_id IS NOT NULL
                     UNION ALL
                     SELECT v.ar_id, v.channel_id FROM kleinanzeigen_sale_shop v WHERE v.ar_id IS NOT NULL) q
              ORDER BY q.ar_id, q.channel_id
         ), verkauf AS (
             SELECT i.parts_id, b.channel_id, 'ar:' || ar.id AS vorgang,
                    i.qty, ar.transdate::timestamp AS sold_at
               FROM bestellung b
               JOIN ar ON ar.id = b.ar_id
               JOIN invoice i ON i.trans_id = ar.id
              CROSS JOIN LATERAL shop_order_state(ar.id) st
              WHERE st.order_status <> 'cancelled'
             UNION ALL
             -- Kleinanzeigen: Verkauf ohne Rechnung (Barverkauf)
             SELECT v.parts_id, v.channel_id, 'ka:' || v.id, v.qty, v.sold_at
               FROM kleinanzeigen_sale_shop v
              WHERE v.ar_id IS NULL AND v.parts_id IS NOT NULL
         ), summe AS (
             SELECT v.parts_id,
                    COUNT(DISTINCT v.vorgang) AS orders,
                    SUM(v.qty) AS qty,
                    MAX(v.sold_at) AS last_sold,
                    array_agg(DISTINCT v.channel_id) AS channel_ids
               FROM verkauf v
              CROSS JOIN filter f
              WHERE (f.channel_id = 0 OR v.channel_id = f.channel_id)
                AND (f.days = 0 OR v.sold_at >= CURRENT_DATE - f.days)
                AND v.parts_id NOT IN (SELECT m.parts_id FROM shipping_method_shop m)
              GROUP BY v.parts_id
         )
         SELECT p.id AS parts_id, p.partnumber, p.description, p.unit, p.onhand,
                COALESCE(p.obsolete, false) AS obsolete,
                s.orders, s.qty, s.last_sold,
                (SELECT COALESCE(json_agg(json_build_object('channel_id', k.id, 'name', k.name, 'type', k.type)
                                          ORDER BY k.sortkey NULLS LAST, k.id), '[]')
                   FROM sales_channel_shop k
                  WHERE k.id = ANY (s.channel_ids)) AS channels,
                -- ohne Angebot: Bruttopreis der Stammdaten (Kanal 0 gibt es nicht,
                -- shop_channel_price rechnet dann ohne Aufschlag)
                COALESCE(preis.price_min, ebay_gross_price(p.id, 0)) AS price_min,
                COALESCE(preis.price_max, ebay_gross_price(p.id, 0)) AS price_max,
                (preis.price_min IS NOT NULL) AS offered,
                (SELECT c.name FROM currencies c
                  WHERE c.id = (SELECT d.currency_id FROM defaults d LIMIT 1)) AS currency
           FROM summe s
           JOIN parts p ON p.id = s.parts_id
          CROSS JOIN filter f
          CROSS JOIN LATERAL (
                -- Bruttopreis je Kanal, in dem der Artikel heute angeboten wird;
                -- Kleinanzeigen führt einen eigenen Preis (kleinanzeigen_ad)
                SELECT MIN(a.preis) AS price_min, MAX(a.preis) AS price_max
                  FROM (SELECT CASE WHEN k.type = 'kleinanzeigen'
                                    THEN (kleinanzeigen_ad(p.id, k.id) ->> 'price')::numeric
                                    ELSE ebay_gross_price(p.id, k.id) END AS preis
                          FROM parts_channel_shop pc
                          JOIN sales_channel_shop k ON k.id = pc.channel_id
                         WHERE pc.parts_id = p.id AND pc.active AND k.active
                           AND (f.channel_id = 0 OR k.id = f.channel_id)) a
          ) preis
          ORDER BY s.qty DESC, s.orders DESC, p.partnumber",
        [':channel_id' => (int)($data['channel_id'] ?? 0), ':days' => max(0, (int)($data['days'] ?? 0))]
    )]);
}

/**
 * Eingegangene Widerrufe
 *
 * @param array $data['open'] Optional true: nur unbearbeitete
 * @return void
 * @testdata {}
 */
function getShopWithdrawals($data) {
    permit(['shop_order', 'edit_shop_config'], false);
    $db = DbhCompany::begin();

    resultInfo(true, '', ['results' => withdrawalsList(
        $db, !empty($data['open']), (int)($data['limit'] ?? 100)
    )]);
}

/**
 * Merkt einen Widerruf als bearbeitet vor
 *
 * @param array $data['id'] Widerruf
 * @param array $data['processed'] true = bearbeitet, false = wieder offen
 * @return void
 * @testdata {"id": 1, "processed": true}
 */
function setShopWithdrawalProcessed($data) {
    permit(['shop_order', 'edit_shop_config'], false);
    $db = DbhCompany::begin();

    withdrawalSetProcessed($db, (int)($data['id'] ?? 0), !empty($data['processed']));
    resultInfo(true, 'WITHDRAWAL_UPDATED');
}

/**
 * Shop-Angaben eines Artikels mit seinen Verkaufskanälen
 *
 * Eine Abfrage für die ganze Artikelkarte:
 *
 *   part       Artikel und Shop-Angaben aus parts_ext; null bei der Neuanlage
 *              oder wenn es den Artikel nicht gibt. listed = in mindestens
 *              einem Kanal aktiv
 *   channels   alle eingeschalteten Kanäle mit den Werten des Artikels
 *              (leer, wenn er dort keine Zeile hat) und den Vorgaben des Kanals
 *   tax_rates  Steuersatz der Standard-Steuerzone je Buchungsgruppe — für die
 *              Preisvorschau, die in der Oberfläche gerechnet wird, auch wenn
 *              in der Maske eine andere Buchungsgruppe gewählt wird
 *   shipping   Versandangaben des Artikels (parts_shipping_shop) und die
 *              Auswahllisten dafür: Versandarten, Lieferbedingungen,
 *              Gewichtseinheit (dev/shop-versand.md, Schritt 5)
 *   categories Auswahlliste der Kategorie aus dem Sortiment: id, name,
 *              group (dev/shop-sortiment.md)
 *   units      Einheiten des Mandanten (units.name) — Auswahlliste für die
 *              Einheit des Gebindeinhalts (part.content_qty, part.content_unit)
 *
 * Je HugoShop steht in shipping_message, warum keine Versandart passt (leer =
 * passt) — ohne passende wird die Seite nicht veröffentlicht —, und in
 * shipping_prices je Zone die Versandart und ihr Preis für diesen Artikel
 * allein in seiner Mindestabnahme (shop_part_shipping_prices).
 *
 * Die Shop-Angaben aus parts_ext bleiben auch nach dem Abwählen erhalten (V5).
 *
 * @param array $data['parts_id'] Artikel; leer oder 0 bei der Neuanlage
 * @return void
 * @testdata {"parts_id": 1}
 */
function getPartShopData($data) {
    permit(['shop_part_edit', 'edit_shop_config'], false);
    $db = DbhCompany::begin();

    $zeile = $db->getOne(
        "SELECT
            (SELECT row_to_json(a) FROM (
                SELECT p.id AS parts_id, p.partnumber, p.description, TRUNC(p.sellprice, 2) AS sellprice,
                       EXISTS (SELECT 1 FROM parts_channel_shop x
                                 JOIN sales_channel_shop xc ON xc.id = x.channel_id AND xc.active
                                WHERE x.parts_id = p.id AND x.active) AS listed,
                       pe.hugoshop_breadcrumbs, pe.hugoshop_technical_data, pe.hugoshop_properties,
                       pe.hugoshop_downloads, pe.hugoshop_images, pe.hugoshop_hyperlink,
                       pe.hugoshop_category_id, p.weight,
                       -- Gebindeware: Inhalt eines Stücks und seine Einheit
                       pe.content_qty, pe.content_unit,
                       -- Nachfolgeartikel: Ziel der Weiterleitung, wenn dieser veraltet ist
                       (SELECT json_build_object('id', n.id, 'partnumber', n.partnumber, 'description', n.description)
                          FROM parts n WHERE n.id = pe.successor_parts_id) AS successor,
                       -- Versandartikel: gehört dieser Versandart, wird nie angeboten
                       (SELECT m.description FROM shipping_method_shop m WHERE m.parts_id = p.id) AS shipping_method_of
                  FROM parts p
                  LEFT JOIN parts_ext pe ON pe.parts_id = p.id
                 WHERE p.id = :parts_id) a) AS part,
            (SELECT json_build_object(
                 'part', (SELECT row_to_json(v) FROM (
                             SELECT ps.length, ps.width, ps.height,
                                    ps.min_qty, ps.delivery_term_id, ps.dropshipping
                               FROM parts_shipping_shop ps WHERE ps.parts_id = :parts_id_versand) v),
                 -- Der Mandant betreibt nur Dropshipping: jeder Artikel gilt als
                 -- Dropshipping-Artikel, die Karte zeigt den Schalter gesetzt und fest
                 'dropshipping_default', COALESCE((SELECT lower(btrim(value)) IN ('t', 'true', '1', 'y', 'yes')
                                                     FROM defaults_oserp WHERE key = 'shop_dropshipping_default'), false),
                 -- erlaubte Versandarten (Mehrfachzuordnung, 2026-10-30); leer = alle
                 'method_ids', (SELECT COALESCE(json_agg(pm.shipping_method_id ORDER BY pm.shipping_method_id), '[]')
                                  FROM parts_shipping_method_shop pm WHERE pm.parts_id = :parts_id_zuordnung),
                 -- davon nur zusammen mit anderen Artikeln (together_only, 2026-11-13)
                 'together_only_ids', (SELECT COALESCE(json_agg(pm.shipping_method_id ORDER BY pm.shipping_method_id), '[]')
                                         FROM parts_shipping_method_shop pm
                                        WHERE pm.parts_id = :parts_id_verbund AND pm.together_only),
                 'methods', (SELECT COALESCE(json_agg(json_build_object(
                                        'id', m.id, 'description', m.description, 'active', m.active)
                                        ORDER BY m.rank DESC, m.description), '[]')
                               FROM shipping_method_shop m),
                 'delivery_terms', (SELECT COALESCE(json_agg(json_build_object(
                                               'id', d.id, 'description', d.description,
                                               'description_long', d.description_long, 'obsolete', d.obsolete)
                                               ORDER BY d.sortkey, d.id), '[]')
                                      FROM delivery_terms d),
                 'weightunit', (SELECT weightunit FROM defaults LIMIT 1)
             )) AS shipping,
            -- Auswahlliste für die Einheit des Gebindeinhalts
            (SELECT COALESCE(json_agg(u.name ORDER BY u.sortkey, u.name), '[]') FROM units u) AS units,
            -- Auswahlliste der Kategorie: das Sortiment, nach Gruppe gegliedert
            -- (dev/shop-sortiment.md); Kategorien ohne Gruppe zuletzt
            (SELECT COALESCE(json_agg(json_build_object(
                        'id', c.id, 'name', c.name, 'group', g.name)
                        ORDER BY g.sortkey NULLS LAST, lower(g.name) NULLS LAST, lower(c.name)), '[]')
               FROM category_shop c
               LEFT JOIN category_group_shop g ON g.id = c.group_id) AS categories,
            -- Reihenfolge wie in der Ansicht „Verkaufskanäle“: umgekehrt
            (SELECT COALESCE(json_agg(k ORDER BY k.sortkey DESC NULLS FIRST, k.channel_id DESC), '[]'::json) FROM (
                SELECT c.id AS channel_id, c.type, c.name, c.sortkey,
                       -- Adressmuster des HugoShops: Link zur Produktseite, Vorschaubilder
                       COALESCE(c.settings ->> 'products_link', '') AS products_link,
                       COALESCE(c.settings ->> 'thumbnails_link', '') AS thumbnails_link,
                       c.markup_type AS channel_markup_type, c.markup_value AS channel_markup_value,
                       c.round_99,
                       COALESCE(pc.active, false) AS active,
                       pc.markup_type, pc.markup_value, pc.title, pc.description,
                       COALESCE(pc.unavailable, false) AS unavailable,
                       COALESCE(pc.settings, '{}'::jsonb) AS settings,
                       pc.sync_status, pc.sync_error, pc.sync_mtime, pc.external_id,
                       -- HugoShop: passt eine Versandart? Sonst wird die Seite
                       -- nicht veröffentlicht (shop_part_shipping_check)
                       CASE WHEN c.type = 'hugoshop'
                            THEN (SELECT row_to_json(v)
                                    FROM shop_part_shipping_check(CAST(:parts_id_pruefung AS integer), c.id) v) END AS shipping_check,
                       -- HugoShop: Dropshipping-Artikel ohne Lieferzeit — wird
                       -- ebenfalls nicht veröffentlicht (shop_part_delivery)
                       CASE WHEN c.type = 'hugoshop'
                            THEN (SELECT lz.missing
                                    FROM shop_part_delivery(CAST(:parts_id_lieferzeit AS integer), c.id) lz) END AS delivery_missing,
                       -- Vorgaben des Kanals für die Lieferzeit (Lagerware, Dropshipping)
                       NULLIF(btrim(c.settings ->> 'delivery_term_stock_id'), '') AS delivery_term_stock_id,
                       NULLIF(btrim(c.settings ->> 'delivery_term_dropshipping_id'), '') AS delivery_term_dropshipping_id,
                       -- HugoShop: Versandart und Preis je Zone für diesen Artikel allein
                       CASE WHEN c.type = 'hugoshop'
                            THEN (SELECT COALESCE(json_agg(row_to_json(v)), '[]'::json)
                                    FROM shop_part_shipping_prices(CAST(:parts_id_preise AS integer), c.id) v) END AS shipping_prices,
                       -- Bilder der Marktplätze aus der Medienbibliothek; der
                       -- HugoShop führt seine in parts_ext
                       shop_channel_images(CAST(:parts_id_bilder AS integer), c.id) AS images,
                       -- Format, in dem der Kanal seine Bilder bekommt (leer = wie die Datei)
                       COALESCE(NULLIF(lower(btrim(c.settings ->> 'image_format')), 'original'), '') AS image_format
                  FROM sales_channel_shop c
                  LEFT JOIN parts_channel_shop pc ON pc.channel_id = c.id AND pc.parts_id = :parts_id
                 WHERE c.active) k) AS channels,
            (SELECT COALESCE(json_object_agg(bg.id, shop_tax_rate(bg.id, :taxzone)), '{}'::json)
               FROM buchungsgruppen bg) AS tax_rates",
        [
            ':parts_id'        => (int)($data['parts_id'] ?? 0),
            ':parts_id_bilder' => (int)($data['parts_id'] ?? 0),
            ':parts_id_versand' => (int)($data['parts_id'] ?? 0),
            ':parts_id_zuordnung' => (int)($data['parts_id'] ?? 0),
            ':parts_id_verbund'   => (int)($data['parts_id'] ?? 0),
            ':parts_id_pruefung' => (int)($data['parts_id'] ?? 0),
            ':parts_id_lieferzeit' => (int)($data['parts_id'] ?? 0),
            ':parts_id_preise'   => (int)($data['parts_id'] ?? 0),
            ':taxzone'         => shopConfigValue($db, 'shop_standard_taxzone', 'Inland'),
        ]
    );

    // Die Meldung zur Versandart je HugoShop, leer = passt
    $kanaele = json_decode((string)($zeile['channels'] ?? '[]'), true) ?: [];
    foreach ($kanaele as &$kanal) {
        $kanal['shipping_message'] = shopShippingCheckText((array)($kanal['shipping_check'] ?? []))
            ?: shopDeliveryCheckText($kanal['delivery_missing'] ?? false);
        unset($kanal['shipping_check'], $kanal['delivery_missing']);
    }
    unset($kanal);

    resultInfo(true, '', [
        'part'      => json_decode((string)($zeile['part'] ?? 'null'), true),
        'channels'  => $kanaele,
        'tax_rates' => json_decode((string)($zeile['tax_rates'] ?? '{}'), true) ?: (object)[],
        'shipping'  => json_decode((string)($zeile['shipping'] ?? '{}'), true) ?: (object)[],
        'categories' => json_decode((string)($zeile['categories'] ?? '[]'), true) ?: [],
        'units'      => json_decode((string)($zeile['units'] ?? '[]'), true) ?: [],
    ]);
}

/**
 * Prüft, ob ein anderer Artikel die Produktseite schon belegt
 *
 * Für die Artikelmaske: nach der Eingabe im Feld „Produktseite“ und beim
 * Übernehmen des Vorschlags. Verglichen wird der Dateiname der Seite
 * (shopPageNameOwner), auch gegen Artikel ohne Kennung.
 *
 * @param int $data['parts_id'] Artikel, der den Namen tragen soll (0 oder leer bei der Neuanlage)
 * @param string $data['hyperlink'] gewünschte Produktseite
 * @return void owner: null oder id, partnumber, description des anderen Artikels
 * @testdata {"parts_id": 1, "hyperlink": "bremsscheibe"}
 */
function checkShopPageName($data) {
    permit(['shop_part_edit', 'edit_shop_config'], false);
    $db = DbhCompany::begin();
    resultInfo(true, '', [
        'owner' => shopPageNameOwner($db, (int)($data['parts_id'] ?? 0), (string)($data['hyperlink'] ?? '')),
    ]);
}

/**
 * Speichert die Shop-Angaben eines Artikels und seine Verkaufskanäle
 *
 * Ein Vorgang: Shop-Angaben in parts_ext anlegen oder ändern und die
 * übergebenen Kanalzeilen schreiben. Kanäle, die nicht übergeben werden,
 * bleiben unberührt.
 *
 * Ohne channels wird nur der HugoShop eingeschaltet, Aufschlag und Texte
 * bleiben — so wie vor den Verkaufskanälen.
 *
 * Wird der HugoShop dabei abgewählt, entsteht der Auftrag zum Entfernen der
 * Produktseite, wie beim Herausnehmen aus dem Shop.
 *
 * @param array $data['parts_id'] Artikel
 * @param array $data['category_id'] Kategorie aus dem Sortiment (category_shop), leer = keine
 * @param array $data['hyperlink'] Zielseite im Shop
 * @param array $data['breadcrumbs'] JSON-Array
 * @param array $data['images'] JSON-Array
 * @param array $data['technical_data'] JSON-Objekt: Bezeichnung => Wert
 * @param array $data['properties'] JSON-Objekt: Bezeichnung => Wert
 * @param array $data['downloads'] JSON-Objekt: Anzeigename => Dateiname
 * @param array $data['channels'] Liste aus channel_id, active, markup_type
 *              (null = Vorgabe des Kanals, none, percent, amount), markup_value,
 *              title, description, unavailable (vorübergehend nicht
 *              verfügbar), settings (kanaleigene Angaben, etwa
 *              category_id und condition bei eBay)
 * @param array $data['shipping'] Versandangaben (dev/shop-versand.md, Schritt 5):
 *              shipping_method_ids (erlaubte Versandarten, leer = alle), together_only_ids
 *              (davon nur zusammen mit anderen Artikeln wählbar), length,
 *              width, height (cm), min_qty (Mindestabnahme, bei eBay die
 *              Losgröße), delivery_term_id (Lieferbedingung), dropshipping
 *              (Dropshipping-Artikel: der Lieferant versendet). Fehlt das Feld,
 *              bleiben die Angaben unverändert
 * @param float $data['content_qty'] Gebindeware: Inhalt eines Stücks (Rolle mit 9 m = 9), null = kein
 *              Gebinde. Fehlt das Feld, bleiben Inhalt und Einheit unverändert
 * @param string $data['content_unit'] Einheit des Inhalts (units.name); nur zusammen mit content_qty
 * @param int $data['successor_parts_id'] Nachfolgeartikel (parts.id), null = keiner. Ist dieser Artikel veraltet,
 *              leitet seine Produktseite dorthin weiter. Fehlt das Feld, bleibt der Stand
 * @param int $data['template_parts_id'] „Als neu verwenden“: Vorlage, deren Kanalbilder übernommen werden (optional)
 * @return void
 * @testdata {"parts_id": 1, "category_id": 1, "content_qty": null, "content_unit": null, "successor_parts_id": null, "hyperlink": "bremsscheibe", "channels": [{"channel_id": 1, "active": true, "markup_type": "percent", "markup_value": 10, "title": "", "description": "", "unavailable": false}], "shipping": {"shipping_method_ids": [], "together_only_ids": [], "length": 40, "width": 30, "height": 20, "min_qty": null, "delivery_term_id": null, "dropshipping": false}}
 */
function savePartShopData($data) {
    permit(['shop_part_edit', 'edit_shop_config'], false);
    $db = DbhCompany::begin();

    $partsId = (int)($data['parts_id'] ?? 0);
    if (0 === $partsId) {
        resultInfo(false, 'VALIDATION_ERROR', null, 'parts_id fehlt');
        return;
    }

    // Die Produktseite ist Pflicht und heißt nie wie die Artikelnummer
    // (dev/shop-produktseiten-namen.md). Die Maske prüft beides vorher; hier
    // die Absicherung für alle anderen Aufrufer
    $seite = trim((string)($data['hyperlink'] ?? ''));
    if ('' === $seite) {
        resultInfo(false, 'PAGE_NAME_MISSING', null, 'Die Produktseite braucht einen Namen');
        return;
    }
    $nummer = $db->getOne(
        "SELECT 1 AS gleich
           FROM parts
          WHERE id = :parts_id
            AND shop_page_file_name(:name, '') = shop_page_file_name('', partnumber)",
        [':parts_id' => $partsId, ':name' => $seite]
    );
    if ($nummer) {
        resultInfo(false, 'PAGE_NAME_IS_PARTNUMBER', null, 'Die Artikelnummer ist als Name der Produktseite nicht erlaubt');
        return;
    }

    // Die Produktseite darf keinem anderen Artikel gehören: beide schrieben
    // sonst dieselbe Datei. Der Besitzer geht mit, die Maske zeigt ihn an
    $besitzer = shopPageNameOwner($db, $partsId, $seite);
    if ($besitzer) {
        resultInfo(false, 'PAGE_NAME_TAKEN', $besitzer, 'Die Produktseite gehört schon Artikel '.$besitzer['partnumber']);
        return;
    }

    // Die drei Felder sind Objekte. Ohne JSON_FORCE_OBJECT würde ein leeres zu []
    // und eines mit Schlüsseln "0", "1", … zu einer Liste.
    $objekt = fn($wert) => json_encode(is_array($wert) ? $wert : [], JSON_FORCE_OBJECT);

    // Ohne Kanalliste: nur den HugoShop einschalten (channel_id null steht
    // in der Abfrage für ihn), gepflegte Werte nicht anfassen.
    $vollstaendig = isset($data['channels']) && is_array($data['channels']);
    $kanaele = $vollstaendig ? array_values($data['channels']) : [['channel_id' => null, 'active' => true]];

    // Ein Versandartikel wird nie angeboten (dev/shop-versand.md, Nachtrag
    // 2026-10-02): er gehört seiner Versandart, die ihn verwaltet
    if (array_filter($kanaele, fn($k) => !empty($k['active']))) {
        $versandart = $db->getOne(
            "SELECT description FROM shipping_method_shop WHERE parts_id = :parts_id",
            [':parts_id' => $partsId]
        );
        if ($versandart) {
            resultInfo(false, 'SHIPPING_PART_NOT_OFFERED', null,
                'Versandartikel der Versandart „'.$versandart['description'].'“ — wird nicht im Shop angeboten');
            return;
        }
    }

    // Versandangaben: Zahlen größer 0 oder leer. Fehlt das Feld, bleiben sie.
    // Erlaubte Versandarten als PostgreSQL-Array; unbekannte Ids scheitern am Fremdschlüssel
    $versandarten = '{'.implode(',', array_map('intval', (array)(($data['shipping'] ?? [])['shipping_method_ids'] ?? []))).'}';
    $versandartenVerbund = '{'.implode(',', array_map('intval', (array)(($data['shipping'] ?? [])['together_only_ids'] ?? []))).'}';
    $versandSetzen = isset($data['shipping']) && is_array($data['shipping']);
    $versand = $versandSetzen ? $data['shipping'] : [];
    $mass = [];
    foreach (['length', 'width', 'height', 'min_qty'] as $feld) {
        $wert = $versand[$feld] ?? null;
        if (null === $wert || '' === trim((string)$wert)) {
            $mass[$feld] = null;
        } elseif (is_numeric($wert) && (float)$wert > 0) {
            $mass[$feld] = (string)(float)$wert;
        } else {
            resultInfo(false, 'VALIDATION_ERROR', null, 'Abmessungen und Mindestabnahme müssen leer oder größer als 0 sein');
            return;
        }
    }

    // Gebindeware: Inhalt größer 0 mit Einheit, oder beides leer. Fehlt das
    // Feld, bleibt der Stand. Ob es die Einheit gibt, prüft die Anweisung.
    $inhaltSetzen = array_key_exists('content_qty', $data);
    $inhalt  = $data['content_qty'] ?? null;
    $einheit = trim((string)($data['content_unit'] ?? ''));
    if (null === $inhalt || '' === trim((string)$inhalt)) {
        $inhalt  = null;
        $einheit = '';
    } elseif (is_numeric($inhalt) && (float)$inhalt > 0 && '' !== $einheit) {
        $inhalt = (string)(float)$inhalt;
    } else {
        resultInfo(false, 'VALIDATION_ERROR', null, 'Der Inhalt des Gebindes braucht eine Zahl größer als 0 und eine Einheit');
        return;
    }

    $nachfolgerSetzen = array_key_exists('successor_parts_id', $data);
    $nachfolger = (int)($data['successor_parts_id'] ?? 0);
    if ($nachfolger === $partsId) {
        resultInfo(false, 'VALIDATION_ERROR', null, 'Ein Artikel kann nicht sein eigener Nachfolger sein');
        return;
    }

    // vorher liest den Stand vor der Anweisung — alle Teile einer Anweisung
    // sehen denselben Ausgangsstand. Daraus ergibt sich, in welchen HugoShops
    // der Artikel gerade abgewählt wird.
    try {
        $seiten = $db->getAll(
            "WITH vorher AS (
                 SELECT pc.channel_id, pc.active
                   FROM parts_channel_shop pc
                   JOIN sales_channel_shop c ON c.id = pc.channel_id AND c.type = 'hugoshop'
                  WHERE pc.parts_id = :parts_id
             ), ext AS (
                 -- Kategorie aus dem Sortiment; den abgelösten Freitext leeren,
                 -- sonst übernähme ihn das nächste Upstall wieder
                 -- Gebinde: die Einheit kommt aus units — eine unbekannte ergibt
                 -- keine Zeile und damit keinen Inhalt
                 INSERT INTO parts_ext (parts_id, hugoshop_category, hugoshop_category_id, hugoshop_hyperlink,
                                        hugoshop_breadcrumbs, hugoshop_images,
                                        hugoshop_technical_data, hugoshop_properties, hugoshop_downloads,
                                        content_qty, content_unit, successor_parts_id)
                 SELECT p.id, NULL, CAST(NULLIF(:category_id, 0) AS integer), :hyperlink, :breadcrumbs::jsonb, :images::jsonb,
                        :technical::jsonb, :properties::jsonb, :downloads::jsonb,
                        CASE WHEN u.name IS NOT NULL THEN CAST(:inhalt AS numeric) END, u.name,
                        CAST(NULLIF(:nachfolger, 0) AS integer)
                   FROM parts p
                   LEFT JOIN units u ON u.name = :inhalt_einheit
                  WHERE p.id = :parts_id
                 ON CONFLICT (parts_id) DO UPDATE SET
                        hugoshop_category       = NULL,
                        hugoshop_category_id    = EXCLUDED.hugoshop_category_id,
                        hugoshop_hyperlink      = EXCLUDED.hugoshop_hyperlink,
                        hugoshop_breadcrumbs    = EXCLUDED.hugoshop_breadcrumbs,
                        hugoshop_images         = EXCLUDED.hugoshop_images,
                        hugoshop_technical_data = EXCLUDED.hugoshop_technical_data,
                        hugoshop_properties     = EXCLUDED.hugoshop_properties,
                        hugoshop_downloads      = EXCLUDED.hugoshop_downloads,
                        content_qty             = CASE WHEN :inhalt_setzen_menge = 1 THEN EXCLUDED.content_qty ELSE parts_ext.content_qty END,
                        content_unit            = CASE WHEN :inhalt_setzen_einheit = 1 THEN EXCLUDED.content_unit ELSE parts_ext.content_unit END,
                        successor_parts_id      = CASE WHEN :nachfolger_setzen = 1 THEN EXCLUDED.successor_parts_id ELSE parts_ext.successor_parts_id END
                 RETURNING parts_id
             ), eingabe AS (
                 -- je Kanal eine Zeile: ein doppelter Eintrag ließe ON CONFLICT
                 -- dieselbe Zeile zweimal ändern, und die Anweisung bräche ab
                 SELECT DISTINCT ON (COALESCE(e.channel_id, shop_first_channel_id('hugoshop')))
                        COALESCE(e.channel_id, shop_first_channel_id('hugoshop')) AS channel_id,
                        COALESCE(e.active, false) AS active,
                        CASE WHEN e.markup_type IN ('none', 'percent', 'amount') THEN e.markup_type END AS markup_type,
                        CASE WHEN e.markup_type IN ('percent', 'amount') THEN COALESCE(e.markup_value, 0) END AS markup_value,
                        NULLIF(btrim(e.title), '') AS title,
                        NULLIF(btrim(e.description), '') AS description,
                        COALESCE(e.unavailable, false) AS unavailable,
                        -- leere Angaben fallen weg: sie hießen „Vorgabe des Kanals“.
                        -- page (eBay-Produktseite) gehört dem eBay-Board (saveEbayPage)
                        (SELECT jsonb_object_agg(a.key, a.value)
                           FROM jsonb_each(CASE WHEN jsonb_typeof(e.settings) = 'object' THEN e.settings END) a
                          WHERE a.key <> 'page'
                            AND a.value NOT IN ('null'::jsonb, to_jsonb(''::text))) AS settings
                   FROM jsonb_to_recordset(:kanaele::jsonb)
                        AS e(channel_id integer, active boolean, markup_type text, markup_value numeric,
                             title text, description text, unavailable boolean, settings jsonb)
             ), geschrieben AS (
                 INSERT INTO parts_channel_shop (parts_id, channel_id, active, markup_type, markup_value,
                                                 title, description, unavailable, settings)
                 SELECT ext.parts_id, e.channel_id, e.active, e.markup_type, e.markup_value,
                        e.title, e.description, e.unavailable, e.settings
                   FROM ext
                   JOIN eingabe e ON true
                   JOIN sales_channel_shop c ON c.id = e.channel_id
                 ON CONFLICT (parts_id, channel_id) DO UPDATE SET
                        active       = EXCLUDED.active,
                        markup_type  = CASE WHEN :vollstaendig = 1 THEN EXCLUDED.markup_type  ELSE parts_channel_shop.markup_type END,
                        markup_value = CASE WHEN :vollstaendig = 1 THEN EXCLUDED.markup_value ELSE parts_channel_shop.markup_value END,
                        title        = CASE WHEN :vollstaendig = 1 THEN EXCLUDED.title        ELSE parts_channel_shop.title END,
                        description  = CASE WHEN :vollstaendig = 1 THEN EXCLUDED.description  ELSE parts_channel_shop.description END,
                        unavailable  = CASE WHEN :vollstaendig = 1 THEN EXCLUDED.unavailable  ELSE parts_channel_shop.unavailable END,
                        -- die gespeicherte eBay-Produktseite bleibt stehen
                        settings     = CASE WHEN :vollstaendig = 1
                                            THEN NULLIF(COALESCE(EXCLUDED.settings, '{}'::jsonb)
                                                        || CASE WHEN jsonb_typeof(parts_channel_shop.settings -> 'page') = 'object'
                                                                THEN jsonb_build_object('page', parts_channel_shop.settings -> 'page')
                                                                ELSE '{}'::jsonb END, '{}'::jsonb)
                                            ELSE parts_channel_shop.settings END,
                        mtime        = now()
                 RETURNING channel_id, active
             ), versand AS (
                 -- Versandangaben (Schritt 5); unbekannte Versandart oder
                 -- Lieferbedingung scheitern am Fremdschlüssel
                 INSERT INTO parts_shipping_shop (parts_id, length, width, height,
                                                  min_qty, delivery_term_id, dropshipping)
                 SELECT ext.parts_id,
                        CAST(:laenge AS numeric), CAST(:breite AS numeric), CAST(:hoehe AS numeric),
                        CAST(:mindestmenge AS numeric), CAST(NULLIF(:lieferbedingung, 0) AS integer),
                        CAST(:dropshipping AS integer) = 1
                   FROM ext
                  WHERE :versand_setzen = 1
                 ON CONFLICT (parts_id) DO UPDATE SET
                        length             = EXCLUDED.length,
                        width              = EXCLUDED.width,
                        height             = EXCLUDED.height,
                        min_qty            = EXCLUDED.min_qty,
                        delivery_term_id   = EXCLUDED.delivery_term_id,
                        dropshipping       = EXCLUDED.dropshipping
             ), zuordnung_weg AS (
                 -- Erlaubte Versandarten (Mehrfachzuordnung, 2026-10-30): nur
                 -- die entfallenen löschen und die neuen einfügen — Löschen und
                 -- Neuanlegen derselben Zeile in einer Anweisung verlöre sie
                 DELETE FROM parts_shipping_method_shop pm
                  USING ext
                  WHERE pm.parts_id = ext.parts_id
                    AND :versand_setzen_weg = 1
                    AND NOT (pm.shipping_method_id = ANY (CAST(:versandarten_weg AS integer[])))
                 RETURNING 1
             ), zuordnung_neu AS (
                 -- together_only: nur zusammen mit anderen Artikeln (2026-11-13);
                 -- eine vorhandene Zeile wird nur bei geändertem Kennzeichen angefasst
                 INSERT INTO parts_shipping_method_shop AS pm (parts_id, shipping_method_id, together_only)
                 SELECT ext.parts_id, x, x = ANY (CAST(:versandarten_verbund AS integer[]))
                   FROM ext, unnest(CAST(:versandarten_neu AS integer[])) AS x
                  WHERE :versand_setzen_neu = 1
                 ON CONFLICT (parts_id, shipping_method_id) DO UPDATE SET together_only = EXCLUDED.together_only
                  WHERE pm.together_only IS DISTINCT FROM EXCLUDED.together_only
                 RETURNING 1
             )
             SELECT v.channel_id, p.partnumber, pe.hugoshop_hyperlink
               FROM vorher v
               JOIN geschrieben g ON g.channel_id = v.channel_id AND NOT g.active
               JOIN parts p ON p.id = :parts_id
               LEFT JOIN parts_ext pe ON pe.parts_id = p.id
              WHERE v.active",
            [
                ':parts_id'     => $partsId,
                ':category_id'  => (int)($data['category_id'] ?? 0),
                ':hyperlink'    => $data['hyperlink'] ?? null,
                ':breadcrumbs'  => json_encode($data['breadcrumbs']    ?? []),
                ':images'       => json_encode($data['images']         ?? []),
                ':technical'    => $objekt($data['technical_data'] ?? null),
                ':properties'   => $objekt($data['properties']     ?? null),
                ':downloads'    => $objekt($data['downloads']      ?? null),
                ':inhalt'                => $inhalt,
                ':inhalt_einheit'        => $einheit,
                ':inhalt_setzen_menge'   => $inhaltSetzen ? 1 : 0,
                ':inhalt_setzen_einheit' => $inhaltSetzen ? 1 : 0,
                ':nachfolger'            => $nachfolger,
                ':nachfolger_setzen'     => $nachfolgerSetzen ? 1 : 0,
                ':kanaele'      => json_encode($kanaele),
                ':vollstaendig' => $vollstaendig ? 1 : 0,
                ':versand_setzen'  => $versandSetzen ? 1 : 0,
                ':versand_setzen_weg' => $versandSetzen ? 1 : 0,
                ':versand_setzen_neu' => $versandSetzen ? 1 : 0,
                ':versandarten_weg'   => $versandarten,
                ':versandarten_neu'   => $versandarten,
                ':versandarten_verbund' => $versandartenVerbund,
                ':laenge'          => $mass['length'],
                ':breite'          => $mass['width'],
                ':hoehe'           => $mass['height'],
                ':mindestmenge'    => $mass['min_qty'],
                ':lieferbedingung' => (int)($versand['delivery_term_id'] ?? 0),
                ':dropshipping'    => in_array($versand['dropshipping'] ?? false, [true, 't', 1, '1', 'true'], true) ? 1 : 0,
            ]
        );
    } catch (PDOException $e) {
        // Fremdschlüssel: Kategorie, Versandart oder Lieferbedingung gibt es
        // nicht (mehr) — etwa in der Ansicht Sortiment gelöscht
        if ('23503' === $e->getCode()) {
            resultInfo(false, 'VALIDATION_ERROR', null, 'Kategorie, Versandart, Lieferbedingung oder Nachfolgeartikel gibt es nicht (mehr)');
            return;
        }
        throw $e;
    }

    // „Als neu verwenden“: die Kanalbilder der Vorlage gehören zum neuen Artikel
    $vorlage = (int)($data['template_parts_id'] ?? 0);
    if ($vorlage > 0) {
        shopChannelImagesCopyFromPart($db, $vorlage, $partsId);
    }

    // Die abschließende Abfrage liest parts_ext im Stand vor der Anweisung,
    // also die Zielseite, unter der die Seite tatsächlich liegt — auch wenn
    // dieselbe Speicherung die Adresse ändert. Je HugoShop, in dem der Artikel
    // abgewählt wurde, ein Auftrag.
    foreach ($seiten ?: [] as $seite) {
        shopQueueRemovePage($db, (int)$seite['channel_id'], (string)$seite['partnumber'],
                            (string)($seite['hugoshop_hyperlink'] ?? ''));
    }

    // Passt nach dem Speichern eine Versandart? Eine eigene Abfrage: die
    // Anweisung oben sieht ihre eigenen Änderungen nicht (Momentaufnahme).
    // Mit den Versandpreisen je Zone, die von denselben Angaben abhängen.
    $pruefungen = $db->getAll(
        "SELECT c.id AS channel_id, row_to_json(v) AS pruefung,
                (SELECT COALESCE(json_agg(row_to_json(x)), '[]'::json)
                   FROM shop_part_shipping_prices(CAST(:parts_id_preise AS integer), c.id) x) AS preise,
                -- Dropshipping-Artikel ohne Lieferzeit (shop_part_delivery)
                (SELECT lz.missing FROM shop_part_delivery(CAST(:parts_id_lieferzeit AS integer), c.id) lz) AS lieferzeit_fehlt
           FROM sales_channel_shop c
           CROSS JOIN LATERAL shop_part_shipping_check(CAST(:parts_id AS integer), c.id) v
          WHERE c.active AND c.type = 'hugoshop'",
        [':parts_id' => $partsId, ':parts_id_preise' => $partsId, ':parts_id_lieferzeit' => $partsId]
    ) ?: [];

    resultInfo(true, 'PART_SHOP_DATA_SAVED', [
        'shipping_messages' => array_map(fn($z) => [
            'channel_id' => (int)$z['channel_id'],
            'message'    => shopShippingCheckText(json_decode((string)$z['pruefung'], true) ?: [])
                            ?: shopDeliveryCheckText($z['lieferzeit_fehlt'] ?? false),
            'prices'     => json_decode((string)$z['preise'], true) ?: [],
        ], $pruefungen),
    ]);
}

/**
 * Nimmt einen Artikel aus dem Shop
 *
 * Schaltet alle seine Kanalzeilen ab; danach findet ihn die Shop-Suche nicht
 * mehr. Die Shop-Angaben in parts_ext, Titel, Beschreibung und Aufschläge
 * bleiben für ein späteres Wiedereinschalten erhalten (V5). Der Artikel
 * selbst, Warenkörbe und Rechnungen bleiben unberührt.
 *
 * @param array $data['parts_id'] Artikel
 * @return void
 * @testdata {"parts_id": 1}
 */
function deletePartShopData($data) {
    permit(['shop_part_edit', 'edit_shop_config'], false);
    $db = DbhCompany::begin();

    $partsId = (int)($data['parts_id'] ?? 0);

    // Abschalten und den Dateinamen der Seite lesen in einem Vorgang. Je
    // HugoShop, in dem der Artikel angeboten wurde, kommt eine Zeile zurück —
    // dort entsteht der Auftrag zum Entfernen der Seite.
    $seiten = $db->getAll(
        "WITH aus AS (
             UPDATE parts_channel_shop SET active = false, mtime = now()
              WHERE parts_id = :parts_id AND active
             RETURNING parts_id, channel_id
         )
         SELECT aus.channel_id, p.partnumber, pe.hugoshop_hyperlink
           FROM aus
           JOIN sales_channel_shop c ON c.id = aus.channel_id AND c.type = 'hugoshop'
           JOIN parts p ON p.id = aus.parts_id
           LEFT JOIN parts_ext pe ON pe.parts_id = p.id",
        [':parts_id' => $partsId]
    );

    foreach ($seiten ?: [] as $seite) {
        shopQueueRemovePage($db, (int)$seite['channel_id'], (string)$seite['partnumber'],
                            (string)($seite['hugoshop_hyperlink'] ?? ''));
    }

    resultInfo(true, 'PART_SHOP_DATA_REMOVED');
}

/**
 * Legt den Auftrag an, die Produktseite eines Artikels zu entfernen
 *
 * Der Dateiname folgt der Zielseite, ohne Zielseite der Artikelnummer — wie
 * beim Schreiben der Seite.
 *
 * @param object $db Company-Datenbankverbindung
 * @param int $kanal HugoShop, aus dessen Webseite die Seite verschwindet
 * @param string $partnumber Artikelnummer
 * @param string $hyperlink Zielseite aus parts_ext, leer = Artikelnummer
 * @return void
 */
function shopQueueRemovePage($db, int $kanal, string $partnumber, string $hyperlink): void {
    $datei = shopPageFileName(['shop' => ['hyperlink' => $hyperlink], 'artikel' => ['partnumber' => $partnumber]]);
    shopQueueJob($db, 'remove_part', $partnumber, $datei, $kanal);
}

/**
 * Lädt ein Bild für einen Marktplatz-Kanal hoch
 *
 * Das Bild kommt in die Medienbibliothek (dasselbe Bild nur einmal, der Name
 * nach der hochgeladenen Datei) und wird dem Kanal zugeordnet; das Format des
 * Kanals entsteht als Fassung daneben.
 *
 * @param array $data['parts_id'] Artikel
 * @param array $data['channel'] Kennung des Kanals; die Art (etwa ebay) meint den Standardkanal der Art
 * @param array $data['filename'] ursprünglicher Dateiname
 * @param array $data['data'] Bilddaten Base64, auch als data:-Adresse
 * @return void Bilder des Kanals nach dem Hochladen
 * @testdata {"parts_id": 1, "channel": "ebay", "filename": "foto.jpg", "data": "data:image/png;base64,..."}
 */
function uploadShopChannelImage($data) {
    permit(['shop_part_edit', 'edit_shop_config'], false);
    $db = DbhCompany::begin();

    $partsId = (int)($data['parts_id'] ?? 0);
    $kanal = shopChannelParam($db, $data['channel'] ?? '')['id'];
    $roh = (string)($data['data'] ?? '');
    if (false !== ($stelle = strpos($roh, 'base64,'))) {
        $roh = substr($roh, $stelle + 7);
    }
    $inhalt = base64_decode($roh, true);
    if (0 === $partsId || false === $inhalt) {
        resultInfo(false, 'SHOP_IMAGE_INVALID', null, 'Artikel oder Bilddaten fehlen');
        return;
    }

    shopChannelImageStore($db, $partsId, $kanal, $inhalt, (string)($data['filename'] ?? ''));
    resultInfo(true, '', ['images' => shopChannelImages($db, $partsId, $kanal)]);
}

/**
 * Ordnet einem Marktplatz-Kanal Bilder des Artikels aus der Medienbibliothek zu
 *
 * Für die Auswahl in der Artikelkarte: die Bilder, die der Artikel im
 * HugoShop oder in einem anderen Kanal zeigt. Schon zugeordnete bleiben, wo
 * sie sind; neue kommen hinten an.
 *
 * @param array $data['parts_id'] Artikel
 * @param array $data['channel'] Kennung des Kanals oder seine Art
 * @param array $data['names'] Dateinamen der Medienbibliothek
 * @return void Bilder des Kanals danach, added (Zahl der neu zugeordneten)
 * @testdata {"parts_id": 1, "channel": "ebay", "names": ["foto.jpg"]}
 */
function assignShopChannelImages($data) {
    permit(['shop_part_edit', 'edit_shop_config'], false);
    $db = DbhCompany::begin();

    $partsId = (int)($data['parts_id'] ?? 0);
    $kanal = shopChannelParam($db, $data['channel'] ?? '')['id'];
    $namen = array_slice(array_map('strval', (array)($data['names'] ?? [])), 0, 100);
    $neu = shopChannelImagesAssign($db, $partsId, $kanal, $namen);
    resultInfo(true, '', ['images' => shopChannelImages($db, $partsId, $kanal), 'added' => $neu]);
}

/**
 * Entfernt ein Bild aus einem Marktplatz-Kanal
 *
 * Verwendet danach kein Artikel das Bild mehr, verschwindet es auch aus der
 * Medienbibliothek — außer die offene Artikelkarte führt es noch in ihrer
 * ungespeicherten Liste (keep).
 *
 * @param array $data['image_id'] Bild
 * @param array $data['keep'] Dateinamen, die in der Bibliothek bleiben (Bilder der offenen Artikelkarte)
 * @return void Bilder des Kanals danach
 * @testdata {"image_id": 1, "keep": []}
 */
function deleteShopChannelImage($data) {
    permit(['shop_part_edit', 'edit_shop_config'], false);
    $db = DbhCompany::begin();

    $bild = shopChannelImageDelete($db, (int)($data['image_id'] ?? 0), array_map('strval', (array)($data['keep'] ?? [])));
    resultInfo(true, '', ['images' => $bild ? shopChannelImages($db, $bild['parts_id'], $bild['channel_id']) : []]);
}

/**
 * Setzt die Reihenfolge der Bilder eines Marktplatz-Kanals
 *
 * @param array $data['parts_id'] Artikel
 * @param array $data['channel'] Kennung des Kanals oder seine Art
 * @param array $data['ids'] Bildkennungen in der neuen Reihenfolge, das erste ist das Hauptbild
 * @return void Bilder des Kanals danach
 * @testdata {"parts_id": 1, "channel": "ebay", "ids": [2, 1]}
 */
function sortShopChannelImages($data) {
    permit(['shop_part_edit', 'edit_shop_config'], false);
    $db = DbhCompany::begin();

    $partsId = (int)($data['parts_id'] ?? 0);
    $kanal = shopChannelParam($db, $data['channel'] ?? '')['id'];
    shopChannelImageSort($db, $partsId, $kanal, (array)($data['ids'] ?? []));
    resultInfo(true, '', ['images' => shopChannelImages($db, $partsId, $kanal)]);
}

/**
 * Übernimmt die Bilder eines Artikels aus einem anderen Kanal (V12, V17)
 *
 * Vom HugoShop in einen Marktplatz und zwischen Marktplätzen — beide zeigen
 * danach dieselben Bilder der Medienbibliothek, kopiert wird nichts. In einen
 * HugoShop nicht: seine Liste pflegt die Artikelkarte im Abschnitt Medien.
 *
 * @param array $data['parts_id'] Artikel
 * @param array $data['from'] Quellkanal: Kennung oder Art
 * @param array $data['to'] Zielkanal: Kennung oder Art
 * @return void Zahl der übernommenen Bilder
 * @testdata {"parts_id": 1, "from": "hugoshop", "to": "ebay"}
 */
function copyShopChannelImages($data) {
    permit(['shop_part_edit', 'edit_shop_config'], false);
    $db = DbhCompany::begin();

    $anzahl = shopChannelImageCopy($db, (int)($data['parts_id'] ?? 0), $data['from'] ?? '', $data['to'] ?? '');
    resultInfo(true, 'CHANNEL_IMAGES_COPIED', ['copied' => $anzahl]);
}

/**
 * Prüft die Verbindung zu eBay: Token holen und eine Bestellung abfragen
 *
 * Erzwingt ein frisches Token — so zeigt der Test auch ein abgelaufenes
 * Refresh-Token.
 *
 * @return void Umgebung und Zahl der Bestellungen bei eBay
 * @testdata {}
 */
function testShopEbay($data) {
    permit(['edit_shop_config'], false);
    $db = DbhCompany::begin();

    $kanal = shopChannelOfRequest($db, $data, 'ebay');
    // Frisches Token: prüft dabei das Konto (M4, shopEbayAccountCheck)
    shopEbayToken($db, $kanal, true);
    $antwort = shopEbayApi($db, $kanal, 'GET', '/sell/fulfillment/v1/order', null, ['limit' => 1]);
    if ($antwort['status'] >= 400) {
        resultInfo(false, 'EBAY_API_ERROR', null, 'eBay-API-Fehler: '.shopEbayErrorMessage($antwort));
        return;
    }
    $cfg = shopEbayConfig($db, $kanal);
    resultInfo(true, '', [
        'connected'   => true,
        'environment' => $cfg['environment'] ?? 'production',
        // leer: Konto nicht feststellbar (kein Identity-Scope, keine Bestellung)
        'account'     => $cfg['account_id'] ?? '',
        'orderTotal'  => (int)($antwort['body']['total'] ?? 0),
    ]);
}

/**
 * Ruft die eBay-Bestellungen jetzt ab, statt auf den Cron zu warten
 *
 * @param array $data['channel_id'] eBay-Kanal, leer = Standard-eBay-Kanal
 * @return void imported, skipped, fetched, errors
 * @testdata {}
 */
function syncShopEbayOrders($data) {
    permit(['shop_order', 'edit_shop_config'], false);
    $db = DbhCompany::begin();

    resultInfo(true, '', shopEbayImportOrders($db, shopChannelOfRequest($db, $data, 'ebay')));
}

/**
 * Stand eines eBay-Kanals: letzter Abruf, Konto und zuletzt importierte Bestellungen
 *
 * @param array $data['channel_id'] eBay-Kanal, leer = Standard-eBay-Kanal
 * @return void channel_id, account, enabled, lastCheck, counts, recent
 * @testdata {}
 */
function getShopEbayStatus($data) {
    permit(['shop_order', 'edit_shop_config'], false);
    $db = DbhCompany::begin();

    resultInfo(true, '', shopEbayStatus($db, shopChannelOfRequest($db, $data, 'ebay')));
}

/**
 * Länder der Adressen und ihre Zuordnung (dev/shop-versand.md, Schritt 3)
 *
 * Jeder Freitext, der als Land in Kundenadressen, Lieferadressen oder
 * weiteren Rechnungsadressen vorkommt — bereinigt zusammengefasst, mit der
 * Zahl der Adressen und dem zugeordneten Land (leer = nicht zugeordnet).
 * Leere Freitexte stehen als eigene Zeile: sie meinen das Land des
 * Mandanten. Dazu die Länderliste für die Auswahl; die Namen übersetzt die
 * Oberfläche aus dem Code.
 *
 * @return void
 * @testdata {}
 */
function getShopCountryMapping($data) {
    permit(['edit_shop_config'], false);
    $db = DbhCompany::begin();

    $zeile = $db->getOne(
        "WITH texte AS (
             SELECT country AS text FROM customer
             UNION ALL SELECT shiptocountry FROM shipto
             UNION ALL SELECT country FROM additional_billing_addresses
         ), gruppen AS (
             SELECT COALESCE(shop_country_key(text), '') AS alias,
                    min(btrim(text)) AS beispiel,
                    count(*) AS anzahl
               FROM texte
              GROUP BY 1
         )
         SELECT
             (SELECT COALESCE(json_agg(json_build_object(
                         'alias',    g.alias,
                         'beispiel', COALESCE(g.beispiel, ''),
                         'anzahl',   g.anzahl,
                         'iso_code', CASE WHEN g.alias = '' THEN shop_country_code(NULL) ELSE a.iso_code END,
                         'manual',   COALESCE(a.manual, false)
                     ) ORDER BY (a.iso_code IS NULL AND g.alias <> '') DESC, g.anzahl DESC, g.alias), '[]')
                FROM gruppen g
                LEFT JOIN country_alias_shop a ON a.alias = g.alias) AS texte,
             (SELECT COALESCE(json_agg(json_build_object('iso_code', c.iso_code, 'eu', c.eu)
                                       ORDER BY c.iso_code), '[]')
                FROM country_shop c) AS laender,
             (SELECT address_country FROM defaults LIMIT 1) AS mandantenland,
             shop_country_code(NULL) AS mandantenland_code"
    );

    resultInfo(true, '', [
        'texts'               => json_decode((string)$zeile['texte'], true),
        'countries'           => json_decode((string)$zeile['laender'], true),
        'company_country'     => (string)($zeile['mandantenland'] ?? ''),
        'company_country_code' => $zeile['mandantenland_code'],
    ]);
}

/**
 * Ordnet einen Freitext einem Land zu oder hebt die Zuordnung auf
 *
 * Die Zuordnung gilt für jede Schreibweise mit demselben bereinigten Text
 * (shop_country_key). Sie wird als „von Hand" vermerkt; ohne Land wird sie
 * entfernt — auch eine aus der Länderliste, dann ist der Text nicht mehr
 * zugeordnet.
 *
 * @param string $data['alias'] Freitext (wird bereinigt)
 * @param string $data['iso_code'] Land, leer = Zuordnung entfernen
 * @return void
 * @testdata {"alias": "Brandenburg", "iso_code": "DE"}
 */
function saveShopCountryAlias($data) {
    permit(['edit_shop_config'], false);
    $db = DbhCompany::begin();

    $alias = trim((string)($data['alias'] ?? ''));
    $land  = strtoupper(trim((string)($data['iso_code'] ?? '')));
    if ('' === $alias) {
        resultInfo(false, 'VALIDATION_ERROR', null, 'Ein leerer Text meint das Land des Mandanten und lässt sich nicht zuordnen');
        return;
    }

    // Ein Vorgang: ohne Land löschen, sonst setzen. Ein unbekannter Code
    // scheitert am Fremdschlüssel spätestens beim Abschluss der Anweisung —
    // vorher geprüft, damit die Meldung verständlich bleibt.
    $zeile = $db->getOne(
        "WITH geloescht AS (
             DELETE FROM country_alias_shop
              WHERE alias = shop_country_key(:alias_weg) AND :land_weg = ''
             RETURNING alias
         ), gesetzt AS (
             INSERT INTO country_alias_shop (alias, iso_code, manual)
             SELECT shop_country_key(:alias), c.iso_code, true
               FROM country_shop c
              WHERE c.iso_code = :land
             ON CONFLICT (alias) DO UPDATE SET iso_code = EXCLUDED.iso_code, manual = true
             RETURNING alias, iso_code
         )
         SELECT (SELECT count(*) FROM geloescht) AS geloescht,
                (SELECT iso_code FROM gesetzt) AS iso_code",
        [':alias' => $alias, ':alias_weg' => $alias, ':land' => $land, ':land_weg' => $land]
    );

    if ('' !== $land && empty($zeile['iso_code'])) {
        resultInfo(false, 'VALIDATION_ERROR', null, 'Unbekannter Ländercode: '.$land);
        return;
    }

    resultInfo(true, '', ['alias' => $alias, 'iso_code' => $zeile['iso_code'] ?: null]);
}

/**
 * Versandarten, Zonen und Preise für die Ansicht „Versandarten“
 *
 * dev/shop-versand.md, Schritt 4. Alles, was die Karte „Versandarten" braucht,
 * in einer Abfrage: Versandarten mit ihren Preisstufen und ihrem
 * Versandartikel, Zonen mit ihren Ländern, die Kanäle, die Lieferanten als
 * mögliche Anbieter, die Länderliste, die Gewichtseinheit der Artikel, ob die
 * Preise brutto gelten, die Buchungsgruppen und die nächste freie
 * Dienstleistungsnummer als Vorschlag für einen neuen Versandartikel.
 *
 * part_used: der Versandartikel steht auf einer Rechnung — seine Nummer
 * lässt sich dann nicht mehr ändern.
 *
 * @return void
 * @testdata {}
 */
function getShopShipping($data) {
    permit(['edit_shop_config'], false);
    $db = DbhCompany::begin();

    $zeile = $db->getOne(
        "SELECT
             (SELECT COALESCE(json_agg(json_build_object(
                         'id', m.id, 'description', m.description, 'vendor_id', m.vendor_id,
                         'parts_id', m.parts_id, 'partnumber', p.partnumber, 'part_description', p.description,
                         'part_buchungsgruppen_id', p.buchungsgruppen_id, 'part_type', p.part_type,
                         'part_used', EXISTS (SELECT 1 FROM invoice i WHERE i.parts_id = p.id),
                         'rank', m.rank, 'max_weight', m.max_weight, 'max_length', m.max_length,
                         'max_girth', m.max_girth, 'max_width', m.max_width, 'max_height', m.max_height,
                         'max_size', m.max_size, 'free_shipping_applies', m.free_shipping_applies,
                         'active', m.active,
                         'customer_note', m.customer_note, 'selectable', m.selectable,
                         'parts', (SELECT count(*) FROM parts_shipping_method_shop pm WHERE pm.shipping_method_id = m.id),
                         -- Artikel des Anbieters und wie viele davon die Versandart
                         -- schon tragen — für die Sammelzuweisung (assignShopShippingVendorParts)
                         'vendor_parts', (SELECT count(*) FROM shop_shipping_vendor_parts(m.id)),
                         'vendor_parts_assigned', (SELECT count(*) FROM shop_shipping_vendor_parts(m.id) vp
                                                    JOIN parts_shipping_method_shop pm
                                                      ON pm.parts_id = vp.parts_id AND pm.shipping_method_id = m.id),
                         'rates', (SELECT COALESCE(json_agg(json_build_object(
                                          'channel_id', r.channel_id, 'zone_id', r.zone_id,
                                          'weight_from', r.weight_from, 'qty_from', r.qty_from, 'price', r.price,
                                          'cost', r.cost)
                                          ORDER BY r.channel_id NULLS FIRST, r.zone_id NULLS FIRST,
                                                   r.weight_from, r.qty_from), '[]')
                                     FROM shipping_rate_shop r WHERE r.shipping_method_id = m.id)
                     ) ORDER BY m.rank DESC, m.description), '[]')
                FROM shipping_method_shop m
                JOIN parts p ON p.id = m.parts_id) AS versandarten,
             (SELECT COALESCE(json_agg(json_build_object(
                         'id', z.id, 'description', z.description, 'sortkey', z.sortkey,
                         'countries', (SELECT COALESCE(json_agg(zc.iso_code ORDER BY zc.iso_code), '[]')
                                         FROM shipping_zone_country_shop zc WHERE zc.zone_id = z.id),
                         -- Postleitzahlgebiete (2026-12-10): je Land die Anfangsstücke, leer = ganzes Land
                         'zipcodes', (SELECT COALESCE(json_object_agg(g.iso_code, g.prefixe), '{}')
                                        FROM (SELECT zp.iso_code, json_agg(zp.prefix ORDER BY zp.prefix) AS prefixe
                                                FROM shipping_zone_zipcode_shop zp
                                               WHERE zp.zone_id = z.id
                                               GROUP BY zp.iso_code) g)
                     ) ORDER BY z.sortkey, z.description), '[]')
                FROM shipping_zone_shop z) AS zonen,
             (SELECT COALESCE(json_agg(json_build_object('channel_id', c.id, 'type', c.type, 'name', c.name, 'active', c.active)
                                       ORDER BY c.sortkey DESC NULLS FIRST, c.id DESC), '[]')
                FROM sales_channel_shop c) AS kanaele,
             (SELECT COALESCE(json_agg(json_build_object('id', v.id, 'name', v.name, 'vendornumber', v.vendornumber)
                                       ORDER BY v.name), '[]')
                FROM vendor v
               WHERE NOT COALESCE(v.obsolete, false)
                  OR v.id IN (SELECT vendor_id FROM shipping_method_shop)) AS anbieter,
             (SELECT COALESCE(json_agg(c.iso_code ORDER BY c.iso_code), '[]') FROM country_shop c) AS laender,
             (SELECT weightunit FROM defaults LIMIT 1) AS gewichtseinheit,
             COALESCE((SELECT lower(trim(value)) IN ('t', 'true', '1', 'y', 'yes')
                         FROM defaults_oserp WHERE key = 'shop_tax_included'), false) AS brutto,
             (SELECT COALESCE(json_agg(json_build_object('id', b.id, 'description', b.description)
                                       ORDER BY b.sortkey, b.id), '[]')
                FROM buchungsgruppen b) AS buchungsgruppen,
             -- Nächste freie Dienstleistungsnummer, ohne den Zähler zu
             -- verbrauchen (wie peekNextPartnumber). Ein Nummernkreis mit
             -- Buchstaben lässt keinen Vorschlag zu — dann leer statt Fehler
             (WITH RECURSIVE c(n) AS (
                  SELECT COALESCE(NULLIF(btrim(servicenumber), ''), '0')::BIGINT + 1
                    FROM defaults
                   WHERE COALESCE(NULLIF(btrim(servicenumber), ''), '0') ~ '^[0-9]+$'
                  UNION ALL
                  SELECT n + 1 FROM c WHERE EXISTS (SELECT 1 FROM parts WHERE partnumber = c.n::TEXT)
              )
              SELECT MAX(n)::TEXT FROM c) AS naechste_nummer"
    );

    resultInfo(true, '', [
        'methods'    => json_decode((string)$zeile['versandarten'], true),
        'buchungsgruppen' => json_decode((string)$zeile['buchungsgruppen'], true),
        'next_partnumber' => (string)($zeile['naechste_nummer'] ?? ''),
        'zones'      => json_decode((string)$zeile['zonen'], true),
        'channels'   => json_decode((string)$zeile['kanaele'], true),
        'vendors'    => json_decode((string)$zeile['anbieter'], true),
        'countries'  => json_decode((string)$zeile['laender'], true),
        'weightunit' => (string)($zeile['gewichtseinheit'] ?? ''),
        // Preise netto oder brutto wie parts.sellprice — für die eigene
        // Ansicht „Versandarten“, die kein Formular mit shop_tax_included hat
        'tax_included' => in_array($zeile['brutto'] ?? false, [true, 't', 'true', 1, '1'], true),
    ]);
}

/**
 * Legt eine Versandart an oder ändert sie, samt ihren Preisstufen
 *
 * Die Versandart verwaltet ihren Versandartikel (2026-10-02): eine
 * Dienstleistung — nie im Lager, nie im Shop angeboten — mit Nummer,
 * Bezeichnung und Buchungsgruppe aus der Maske. Die Bezeichnung steht auf der
 * Rechnung, die Buchungsgruppe bestimmt Erlöskonto und Steuer. Je Versandart
 * ein eigener Artikel (Index shipping_method_shop_parts_id_key).
 *
 *   neu        Nummer vorgeschlagen (part.suggested) oder leer: die nächste
 *              freie aus dem Nummernkreis servicenumber — ist der Vorschlag
 *              inzwischen vergeben, die danach. Sonst die eingegebene, wenn
 *              sie frei ist. Einheit Stck, Verkaufspreis 0 (der Preis kommt
 *              aus den Preisstufen).
 *   vorhanden  Bezeichnung und Buchungsgruppe ändern sich; die Nummer nur,
 *              solange der Artikel auf keiner Rechnung steht. Ist er noch
 *              keine Dienstleistung, wird er umgestellt — nicht bei
 *              Lagerbuchungen oder in einer Stückliste.
 *
 * Danach wird der Artikel in keinem Kanal mehr angeboten: Kanalzeilen aus,
 * Produktseite im HugoShop entfernt, Marktplätze beenden ihr Angebot
 * (Trigger).
 *
 * Eine Transaktion: Artikel, Versandart mit Preisstufen, Kanalzeilen. Die
 * Preisstufen werden ersetzt: gleiche Stufen (Kanal, Zone, ab Gewicht, ab
 * Stückzahl) bekommen den neuen Preis, neue kommen hinzu, nicht mehr genannte
 * entfallen. Löschen und Neuanlegen derselben Stufe in einer Anweisung lehnt
 * PostgreSQL ab (eindeutiger Schlüssel), deshalb dieser Weg.
 *
 * @param int $data['id'] Versandart, 0 = neu
 * @param string $data['description'] Bezeichnung
 * @param int|null $data['vendor_id'] Anbieter (Lieferant), leer = allgemein
 * @param array $data['part'] Versandartikel: partnumber, description,
 *              buchungsgruppen_id, suggested (Nummer ist der Vorschlag)
 * @param int $data['rank'] Rang (höher gewinnt)
 * @param float|null $data['max_weight'] Höchstgewicht, leer = ohne
 * @param float|null $data['max_length'] längste Kante in cm, leer = ohne
 * @param float|null $data['max_girth'] Gurtmaß in cm, leer = ohne
 * @param float|null $data['max_width'] Breite (mittlere Seite) in cm, leer = ohne
 * @param float|null $data['max_height'] Höhe (kürzeste Seite) in cm, leer = ohne
 * @param float|null $data['max_size'] Größe nach Hermes (längste + kürzeste Seite) in cm, leer = ohne
 * @param bool $data['free_shipping_applies'] Freigrenze gilt
 * @param string $data['customer_note'] Hinweis für Kunden in der Kasse (Lieferzeit, Abholort), leer = keiner
 * @param bool $data['selectable'] Für Kunden wählbar (Vorgabe true); false = nur über die Zuordnung eines Artikels
 * @param bool $data['active'] aktiv
 * @param array $data['rates'] Liste aus channel_id, zone_id (leer = alle), weight_from, qty_from, price
 *              und cost (Kosten des Versanddienstleisters, netto, leer = nicht gepflegt)
 * @testdata {"id": 0, "description": "DHL Paket", "vendor_id": null, "part": {"partnumber": "", "description": "Versand", "buchungsgruppen_id": 1, "suggested": true}, "rank": 10, "max_weight": 31.5, "max_length": 120, "max_girth": 300, "max_width": null, "max_height": null, "max_size": null, "free_shipping_applies": true, "customer_note": "Lieferung in 2–3 Werktagen", "selectable": true, "active": true, "rates": [{"channel_id": null, "zone_id": null, "weight_from": 0, "qty_from": 0, "price": 5.99, "cost": 4.49}]}
 */
function saveShopShippingMethod($data) {
    permit(['edit_shop_config'], false);
    $db = DbhCompany::begin();

    $zahl = function ($wert) {
        if (null === $wert || '' === trim((string)$wert)) {
            return null;
        }
        return is_numeric($wert) ? (float)$wert : false;
    };

    $bezeichnung = trim((string)($data['description'] ?? ''));
    $artikel = [
        'partnumber'         => trim((string)($data['part']['partnumber'] ?? '')),
        'description'        => trim((string)($data['part']['description'] ?? '')),
        'buchungsgruppen_id' => (int)($data['part']['buchungsgruppen_id'] ?? 0),
        'suggested'          => !empty($data['part']['suggested']),
    ];
    if ('' === $bezeichnung) {
        resultInfo(false, 'VALIDATION_ERROR', null, 'Die Versandart braucht eine Bezeichnung');
        return;
    }
    if ('' === $artikel['description'] || $artikel['buchungsgruppen_id'] <= 0
        || ('' === $artikel['partnumber'] && !$artikel['suggested'])) {
        resultInfo(false, 'VALIDATION_ERROR', null, 'Der Versandartikel braucht Artikelnummer, Bezeichnung und Buchungsgruppe');
        return;
    }
    $grenzen = [];
    foreach (['max_weight', 'max_length', 'max_girth', 'max_width', 'max_height', 'max_size'] as $feld) {
        $grenzen[$feld] = $zahl($data[$feld] ?? null);
        if (false === $grenzen[$feld] || (null !== $grenzen[$feld] && $grenzen[$feld] <= 0)) {
            resultInfo(false, 'VALIDATION_ERROR', null, 'Grenzen müssen leer oder größer als 0 sein');
            return;
        }
    }

    // Preisstufen prüfen und vereinheitlichen; doppelte Stufen meldet die
    // Datenbank (eindeutiger Schlüssel), hier vorab mit verständlicher Meldung
    $stufen = [];
    $gesehen = [];
    foreach ((array)($data['rates'] ?? []) as $stufe) {
        $gewicht = $zahl($stufe['weight_from'] ?? 0) ?? 0.0;
        $menge   = $zahl($stufe['qty_from'] ?? 0) ?? 0.0;
        $preis   = $zahl($stufe['price'] ?? null);
        $kosten  = $zahl($stufe['cost'] ?? null);
        if (false === $gewicht || false === $menge || $gewicht < 0 || $menge < 0
            || null === $preis || false === $preis || $preis < 0
            || false === $kosten || (null !== $kosten && $kosten < 0)) {
            resultInfo(false, 'VALIDATION_ERROR', null, 'Jede Preisstufe braucht einen Preis ab 0; Gewicht, Stückzahl und Kosten ab 0');
            return;
        }
        $kanal = (int)($stufe['channel_id'] ?? 0) ?: null;
        $zone  = (int)($stufe['zone_id'] ?? 0) ?: null;
        $schluessel = implode('|', [$kanal, $zone, $gewicht, $menge]);
        if (isset($gesehen[$schluessel])) {
            resultInfo(false, 'VALIDATION_ERROR', null, 'Eine Preisstufe steht doppelt (gleicher Kanal, gleiche Zone, gleiche Stufe)');
            return;
        }
        $gesehen[$schluessel] = true;
        $stufen[] = ['channel_id' => $kanal, 'zone_id' => $zone, 'weight_from' => $gewicht,
                     'qty_from' => $menge, 'price' => $preis, 'cost' => $kosten];
    }

    $db->beginTransaction();
    try {
        $teil = shopShippingPartSave($db, (int)($data['id'] ?? 0), $artikel);
        $partsId = $teil['id'];

        $zeile = $db->getOne(
            "WITH methode AS (
                 INSERT INTO shipping_method_shop AS m
                        (id, description, vendor_id, parts_id, rank, max_weight, max_length, max_girth,
                         max_width, max_height, max_size,
                         free_shipping_applies, active, customer_note, selectable)
                 OVERRIDING SYSTEM VALUE
                 SELECT COALESCE(NULLIF(:id, 0), nextval(pg_get_serial_sequence('shipping_method_shop', 'id'))),
                        :description, CAST(NULLIF(:vendor_id, 0) AS integer), :parts_id, :rank,
                        CAST(:max_weight AS numeric), CAST(:max_length AS numeric), CAST(:max_girth AS numeric),
                        CAST(:max_width AS numeric), CAST(:max_height AS numeric), CAST(:max_size AS numeric),
                        :free_shipping_applies, :active,
                        NULLIF(btrim(:customer_note), ''), :selectable
                  WHERE NULLIF(:id_neu, 0) IS NULL
                     OR EXISTS (SELECT 1 FROM shipping_method_shop WHERE id = :id_vorhanden)
                 ON CONFLICT (id) DO UPDATE SET
                        description = EXCLUDED.description, vendor_id = EXCLUDED.vendor_id,
                        parts_id = EXCLUDED.parts_id, rank = EXCLUDED.rank,
                        max_weight = EXCLUDED.max_weight, max_length = EXCLUDED.max_length,
                        max_girth = EXCLUDED.max_girth, max_width = EXCLUDED.max_width,
                        max_height = EXCLUDED.max_height, max_size = EXCLUDED.max_size,
                        free_shipping_applies = EXCLUDED.free_shipping_applies,
                        active = EXCLUDED.active, customer_note = EXCLUDED.customer_note,
                        selectable = EXCLUDED.selectable, mtime = now()
                 RETURNING m.id
             ), neu AS (
                 SELECT s.*
                   FROM jsonb_to_recordset(CAST(:stufen AS jsonb))
                        AS s(channel_id integer, zone_id integer, weight_from numeric, qty_from numeric, price numeric,
                             cost numeric)
             ), weg AS (
                 DELETE FROM shipping_rate_shop r
                  USING methode
                  WHERE r.shipping_method_id = methode.id
                    AND NOT EXISTS (SELECT 1 FROM neu
                                     WHERE COALESCE(neu.channel_id, 0) = COALESCE(r.channel_id, 0)
                                       AND COALESCE(neu.zone_id, 0)    = COALESCE(r.zone_id, 0)
                                       AND neu.weight_from = r.weight_from
                                       AND neu.qty_from    = r.qty_from)
             ), gesetzt AS (
                 INSERT INTO shipping_rate_shop (shipping_method_id, channel_id, zone_id, weight_from, qty_from, price, cost)
                 SELECT methode.id, neu.channel_id, neu.zone_id, neu.weight_from, neu.qty_from, neu.price, neu.cost
                   FROM methode CROSS JOIN neu
                 ON CONFLICT (shipping_method_id, (COALESCE(channel_id, 0)), (COALESCE(zone_id, 0)), weight_from, qty_from)
                 DO UPDATE SET price = EXCLUDED.price, cost = EXCLUDED.cost
                 RETURNING 1
             )
             SELECT (SELECT id FROM methode) AS id, (SELECT count(*) FROM gesetzt) AS stufen",
            [
                ':id'                    => (int)($data['id'] ?? 0),
                ':id_neu'                => (int)($data['id'] ?? 0),
                ':id_vorhanden'          => (int)($data['id'] ?? 0),
                ':description'           => $bezeichnung,
                ':vendor_id'             => (int)($data['vendor_id'] ?? 0),
                ':parts_id'              => $partsId,
                ':rank'                  => (int)($data['rank'] ?? 0),
                ':max_weight'            => null === $grenzen['max_weight'] ? null : (string)$grenzen['max_weight'],
                ':max_length'            => null === $grenzen['max_length'] ? null : (string)$grenzen['max_length'],
                ':max_girth'             => null === $grenzen['max_girth'] ? null : (string)$grenzen['max_girth'],
                ':max_width'             => null === $grenzen['max_width'] ? null : (string)$grenzen['max_width'],
                ':max_height'            => null === $grenzen['max_height'] ? null : (string)$grenzen['max_height'],
                ':max_size'              => null === $grenzen['max_size'] ? null : (string)$grenzen['max_size'],
                ':free_shipping_applies' => !empty($data['free_shipping_applies']),
                ':active'                => !empty($data['active']),
                ':customer_note'         => (string)($data['customer_note'] ?? ''),
                // Vorgabe freigeschaltet: ältere Oberflächen schicken das Feld nicht
                ':selectable'            => !array_key_exists('selectable', $data) || !empty($data['selectable']),
                ':stufen'                => json_encode($stufen),
            ]
        );
        if (empty($zeile['id'])) {
            throw new ApiError('SHIPPING_METHOD_NOT_FOUND', 'Diese Versandart gibt es nicht');
        }

        $seiten = $teil['seiten'];
        $db->commit();
    } catch (ApiError $e) {
        $db->rollBack();
        resultInfo(false, $e->getId(), null, $e->getMessage());
        return;
    } catch (PDOException $e) {
        $db->rollBack();
        // Eindeutig: der Artikel gehört schon einer anderen Versandart;
        // Fremdschlüssel: Buchungsgruppe, Anbieter, Kanal oder Zone fehlt
        $meldung = [
            '23505' => 'Der Versandartikel gehört schon zu einer anderen Versandart',
            '23503' => 'Buchungsgruppe, Anbieter, Kanal oder Zone gibt es nicht (mehr)',
        ][$e->getCode()] ?? $e->getMessage();
        resultInfo(false, 'VALIDATION_ERROR', null, $meldung);
        return;
    }

    // Produktseiten des Artikels entfernen — er wird nicht mehr angeboten
    foreach ($seiten as $seite) {
        shopQueueRemovePage($db, (int)$seite['channel_id'], (string)$seite['partnumber'],
                            (string)($seite['hugoshop_hyperlink'] ?? ''));
    }

    resultInfo(true, '', ['id' => (int)$zeile['id'], 'parts_id' => $partsId, 'partnumber' => $teil['partnumber']]);
}

/**
 * Legt den Versandartikel einer Versandart an oder ändert ihn
 *
 * Teil von saveShopShippingMethod, in dessen Transaktion. Regeln dort.
 *
 * @param object $db Company-Datenbankverbindung
 * @param int $methodeId Versandart, 0 = neu
 * @param array $artikel partnumber, description, buchungsgruppen_id, suggested
 * @return array id, partnumber, seiten (HugoShop-Seiten zum Entfernen, aus
 *               shopShippingPartWithdraw)
 * @throws ApiError SHIPPING_METHOD_NOT_FOUND, VALIDATION_ERROR
 */
function shopShippingPartSave($db, int $methodeId, array $artikel): array {
    $werte = [
        ':description'        => $artikel['description'],
        ':buchungsgruppen_id' => $artikel['buchungsgruppen_id'],
    ];

    if ($methodeId > 0) {
        $vorhanden = $db->getOne(
            "SELECT p.id, p.partnumber, p.part_type,
                    EXISTS (SELECT 1 FROM invoice i WHERE i.parts_id = p.id) AS benutzt,
                    EXISTS (SELECT 1 FROM inventory iv WHERE iv.parts_id = p.id)
                        OR EXISTS (SELECT 1 FROM assembly a WHERE a.parts_id = p.id OR a.id = p.id) AS gebunden
               FROM shipping_method_shop m
               JOIN parts p ON p.id = m.parts_id
              WHERE m.id = :id
                FOR UPDATE OF m",
            [':id' => $methodeId]
        );
        if (!$vorhanden) {
            throw new ApiError('SHIPPING_METHOD_NOT_FOUND', 'Diese Versandart gibt es nicht');
        }
        $wahr = fn($wert) => in_array($wert, [true, 't', 1, '1'], true);

        $nummer = '' === $artikel['partnumber'] ? (string)$vorhanden['partnumber'] : $artikel['partnumber'];
        if ($nummer !== (string)$vorhanden['partnumber'] && $wahr($vorhanden['benutzt'])) {
            throw new ApiError('VALIDATION_ERROR', 'Die Artikelnummer lässt sich nicht mehr ändern: der Versandartikel steht auf Rechnungen');
        }
        if ('service' !== $vorhanden['part_type'] && $wahr($vorhanden['gebunden'])) {
            throw new ApiError('VALIDATION_ERROR', 'Der Versandartikel hat Lagerbuchungen oder gehört zu einer Stückliste — als Dienstleistung nicht umstellbar');
        }

        // Erst aus den Kanälen nehmen, dann ändern: sonst stieße eine neue
        // Bezeichnung noch eine Veröffentlichung an, und die Seite trüge den
        // alten Namen
        $seiten = shopShippingPartWithdraw($db, (int)$vorhanden['id']);

        // Ausgemustert war er nur als Kniff (Bridge): er wird gebraucht
        $zeile = $db->getOne(
            "UPDATE parts
                SET partnumber = :partnumber, description = :description,
                    buchungsgruppen_id = :buchungsgruppen_id, part_type = 'service',
                    obsolete = false, mtime = now()
              WHERE id = :id
                AND NOT EXISTS (SELECT 1 FROM parts x WHERE x.partnumber = :partnumber_pruefung AND x.id <> :id_pruefung)
             RETURNING id, partnumber",
            $werte + [
                ':partnumber' => $nummer, ':partnumber_pruefung' => $nummer,
                ':id' => (int)$vorhanden['id'], ':id_pruefung' => (int)$vorhanden['id'],
            ]
        );
    } else {
        $seiten = [];
        // Vorgeschlagen: die nächste freie Nummer — zählt den Nummernkreis
        // hoch und überspringt Vergebenes, auch wenn der Vorschlag inzwischen
        // weg ist
        $nummer = $artikel['suggested'] || '' === $artikel['partnumber']
            ? nextFreeNumber($db, 'servicenumber', 'parts', 'partnumber')
            : $artikel['partnumber'];

        $zeile = $db->getOne(
            "INSERT INTO parts (partnumber, description, part_type, buchungsgruppen_id, sellprice, unit, notes, obsolete)
             SELECT :partnumber, :description, 'service', :buchungsgruppen_id, 0, 'Stck', '', false
              WHERE NOT EXISTS (SELECT 1 FROM parts WHERE partnumber = :partnumber_pruefung)
             RETURNING id, partnumber",
            $werte + [':partnumber' => $nummer, ':partnumber_pruefung' => $nummer]
        );
    }

    if (!$zeile) {
        throw new ApiError('VALIDATION_ERROR', 'Die Artikelnummer '.$nummer.' ist bereits vergeben');
    }
    return ['id' => (int)$zeile['id'], 'partnumber' => (string)$zeile['partnumber'], 'seiten' => $seiten];
}

/**
 * Nimmt einen Versandartikel aus allen Kanälen
 *
 * Kanalzeilen aus; bei Marktplätzen beendet der Trigger das Angebot. Für den
 * HugoShop kommen die Seiten zurück, die der Aufrufer entfernen lässt
 * (shopQueueRemovePage) — nach der Transaktion.
 *
 * @param object $db Company-Datenbankverbindung
 * @param int $partsId Versandartikel
 * @return array channel_id, partnumber, hugoshop_hyperlink je HugoShop
 */
function shopShippingPartWithdraw($db, int $partsId): array {
    return $db->getAll(
        "WITH aus AS (
             UPDATE parts_channel_shop pc
                SET active = false, mtime = now()
              WHERE pc.parts_id = :parts_id AND pc.active
             RETURNING pc.channel_id, pc.parts_id
         )
         SELECT aus.channel_id, p.partnumber, pe.hugoshop_hyperlink
           FROM aus
           JOIN sales_channel_shop c ON c.id = aus.channel_id AND c.type = 'hugoshop'
           JOIN parts p ON p.id = aus.parts_id
           LEFT JOIN parts_ext pe ON pe.parts_id = p.id",
        [':parts_id' => $partsId]
    ) ?: [];
}

/**
 * Löscht eine Versandart
 *
 * Ihre Preisstufen gehen mit; Artikel, denen sie zugeordnet war, bekommen
 * wieder die günstigste passende (parts_shipping_shop, ON DELETE SET NULL).
 * Der Versandartikel bleibt — Rechnungen verweisen auf ihn —, wird aber
 * ausgemustert und ist damit kein Versandartikel mehr.
 *
 * @param int $data['id'] Versandart
 * @testdata {"id": 1}
 */
function deleteShopShippingMethod($data) {
    permit(['edit_shop_config'], false);
    $db = DbhCompany::begin();

    $zeile = $db->getOne(
        "WITH weg AS (
             DELETE FROM shipping_method_shop WHERE id = :id RETURNING id, parts_id
         ), ausgemustert AS (
             UPDATE parts p SET obsolete = true, mtime = now()
               FROM weg
              WHERE p.id = weg.parts_id
             RETURNING p.id
         )
         SELECT id FROM weg",
        [':id' => (int)($data['id'] ?? 0)]
    );
    if (!$zeile) {
        resultInfo(false, 'SHIPPING_METHOD_NOT_FOUND', null, 'Diese Versandart gibt es nicht');
        return;
    }
    resultInfo(true, '', ['id' => (int)$zeile['id']]);
}

/**
 * Legt eine Versandzone an oder ändert sie, samt ihren Ländern
 *
 * Ein Land kann in mehreren Zonen stehen (überlappende Zonen, 2026-11-13):
 * andere Zonen bleiben unberührt, bei der Preisermittlung gilt die engere
 * Zone (shop_country_zones). Länder, die nicht mehr genannt sind, verlassen
 * die Zone.
 *
 * Postleitzahlgebiete (2026-12-10): zipcodes begrenzt ein Land der Zone auf
 * Postleitzahlen, je Eintrag ein Anfangsstück („15378“ oder „153“ für alle,
 * die so beginnen). Ohne Eintrag gilt das ganze Land. Die Liste ersetzt die
 * bisherige; Einträge werden in die Vergleichsform gebracht
 * (shop_zipcode_clean), und ein Eintrag, den ein kürzerer derselben Liste
 * schon abdeckt, entfällt.
 *
 * @param int $data['id'] Zone, 0 = neu
 * @param string $data['description'] Bezeichnung
 * @param int $data['sortkey'] Reihenfolge
 * @param array $data['countries'] ISO-Codes
 * @param array $data['zipcodes'] je ISO-Code die Liste der Anfangsstücke
 * @testdata {"id": 0, "description": "Liefergebiet", "sortkey": 1, "countries": ["DE"], "zipcodes": {"DE": ["15", "16", "10115"]}}
 */
function saveShopShippingZone($data) {
    permit(['edit_shop_config'], false);
    $db = DbhCompany::begin();

    $bezeichnung = trim((string)($data['description'] ?? ''));
    if ('' === $bezeichnung) {
        resultInfo(false, 'VALIDATION_ERROR', null, 'Die Zone braucht eine Bezeichnung');
        return;
    }
    $laender = array_values(array_unique(array_filter(
        array_map(fn($code) => strtoupper(trim((string)$code)), (array)($data['countries'] ?? [])),
        fn($code) => 1 === preg_match('/^[A-Z]{2}$/', $code)
    )));
    // Eine Zone ohne Land gälte für kein Lieferland: ihre Preisstufen griffen nie
    if (!$laender) {
        // Text in der Oberfläche (ShopView.errors.SHIPPING_ZONE_COUNTRIES_MISSING)
        resultInfo(false, 'SHIPPING_ZONE_COUNTRIES_MISSING', null, null);
        return;
    }

    // Postleitzahlen je Land: nur Länder der Zone, nur Zeichenketten
    $plz = [];
    foreach ((array)($data['zipcodes'] ?? []) as $code => $liste) {
        $code = strtoupper(trim((string)$code));
        if (in_array($code, $laender, true) && is_array($liste)) {
            $plz[$code] = array_values(array_filter(array_map(fn($eintrag) => trim((string)$eintrag), $liste),
                                                    fn($eintrag) => '' !== $eintrag));
        }
    }

    $zeile = $db->getOne(
        "WITH zone AS (
             INSERT INTO shipping_zone_shop AS z (id, description, sortkey)
             OVERRIDING SYSTEM VALUE
             SELECT COALESCE(NULLIF(:id, 0), nextval(pg_get_serial_sequence('shipping_zone_shop', 'id'))),
                    :description, :sortkey
              WHERE NULLIF(:id_neu, 0) IS NULL
                 OR EXISTS (SELECT 1 FROM shipping_zone_shop WHERE id = :id_vorhanden)
             ON CONFLICT (id) DO UPDATE SET description = EXCLUDED.description, sortkey = EXCLUDED.sortkey
             RETURNING z.id
         ), neu AS (
             SELECT code FROM unnest(CAST(:laender AS text[])) AS code
              WHERE code IN (SELECT iso_code FROM country_shop)
         ), weg AS (
             DELETE FROM shipping_zone_country_shop zc
              USING zone
              WHERE zc.zone_id = zone.id AND zc.iso_code NOT IN (SELECT code FROM neu)
         ), gesetzt AS (
             INSERT INTO shipping_zone_country_shop (iso_code, zone_id)
             SELECT neu.code, zone.id FROM neu CROSS JOIN zone
             -- ein Land kann in mehreren Zonen stehen (2026-11-13): andere Zonen bleiben
             ON CONFLICT (iso_code, zone_id) DO NOTHING
             RETURNING 1
         ), plz_roh AS (
             -- Postleitzahlgebiete: Anfangsstücke in Vergleichsform, nur für Länder der Zone
             SELECT DISTINCT l.key AS code, shop_zipcode_clean(e.value) AS prefix
               FROM jsonb_each(CAST(:plz AS jsonb)) l
               CROSS JOIN LATERAL jsonb_array_elements_text(l.value) e(value)
              WHERE l.key IN (SELECT code FROM neu)
                AND shop_zipcode_clean(e.value) <> ''
         ), plz_neu AS (
             -- was ein kürzeres Anfangsstück desselben Lands abdeckt, entfällt
             SELECT r.code, r.prefix
               FROM plz_roh r
              WHERE NOT EXISTS (SELECT 1 FROM plz_roh k
                                 WHERE k.code = r.code AND k.prefix <> r.prefix
                                   AND starts_with(r.prefix, k.prefix))
         ), plz_weg AS (
             DELETE FROM shipping_zone_zipcode_shop zp
              USING zone
              WHERE zp.zone_id = zone.id
                AND NOT EXISTS (SELECT 1 FROM plz_neu n WHERE n.code = zp.iso_code AND n.prefix = zp.prefix)
         ), plz_gesetzt AS (
             INSERT INTO shipping_zone_zipcode_shop (zone_id, iso_code, prefix)
             SELECT zone.id, n.code, n.prefix FROM plz_neu n CROSS JOIN zone
             ON CONFLICT (zone_id, iso_code, prefix) DO NOTHING
             RETURNING 1
         )
         SELECT (SELECT id FROM zone) AS id, (SELECT count(*) FROM gesetzt) AS laender,
                (SELECT count(*) FROM plz_neu) AS plz",
        [
            ':id'           => (int)($data['id'] ?? 0),
            ':id_neu'       => (int)($data['id'] ?? 0),
            ':id_vorhanden' => (int)($data['id'] ?? 0),
            ':description'  => $bezeichnung,
            ':sortkey'      => (int)($data['sortkey'] ?? 0),
            ':laender'      => '{'.implode(',', $laender).'}',
            ':plz'          => json_encode((object)$plz, JSON_UNESCAPED_UNICODE),
        ]
    );

    if (empty($zeile['id'])) {
        resultInfo(false, 'SHIPPING_ZONE_NOT_FOUND', null, 'Diese Zone gibt es nicht');
        return;
    }
    resultInfo(true, '', ['id' => (int)$zeile['id'], 'countries' => (int)$zeile['laender'],
                          'zipcodes' => (int)$zeile['plz']]);
}

/**
 * Ordnet eine Versandart allen Artikeln ihres Anbieters zu oder nimmt sie ihnen
 *
 * Sammelzuweisung (dev/shop-versand.md, Postleitzahlgebiete 2026-12-10): Die
 * Versandart nennt einen Anbieter (Lieferant); seine Artikel sind die, die ihn
 * als Lieferanten führen (shop_shipping_vendor_parts). Zugeordnete Artikel
 * erlauben nur noch ihre zugeordneten Versandarten. Die Zuordnung einzelner
 * Artikel bleibt in der Artikelkarte.
 *
 * @param int $data['id'] Versandart
 * @param bool $data['assign'] true = zuordnen, false = Zuordnung entfernen
 * @testdata {"id": 1, "assign": true}
 */
function assignShopShippingVendorParts($data) {
    permit(['edit_shop_config'], false);
    $db = DbhCompany::begin();

    $zeile = $db->getOne(
        "WITH methode AS (
             SELECT m.id FROM shipping_method_shop m WHERE m.id = :id AND m.vendor_id IS NOT NULL
         ), neu AS (
             INSERT INTO parts_shipping_method_shop (parts_id, shipping_method_id)
             SELECT vp.parts_id, methode.id
               FROM methode
               CROSS JOIN LATERAL shop_shipping_vendor_parts(methode.id) vp
              WHERE :zuordnen = 1
             ON CONFLICT (parts_id, shipping_method_id) DO NOTHING
             RETURNING 1
         ), weg AS (
             DELETE FROM parts_shipping_method_shop pm
              USING methode
              WHERE :entfernen = 1
                AND pm.shipping_method_id = methode.id
                AND pm.parts_id IN (SELECT vp.parts_id FROM shop_shipping_vendor_parts(methode.id) vp)
             RETURNING 1
         )
         SELECT (SELECT id FROM methode) AS id,
                (SELECT count(*) FROM neu) AS zugeordnet,
                (SELECT count(*) FROM weg) AS entfernt",
        [
            ':id'        => (int)($data['id'] ?? 0),
            ':zuordnen'  => empty($data['assign']) ? 0 : 1,
            ':entfernen' => empty($data['assign']) ? 1 : 0,
        ]
    );

    if (empty($zeile['id'])) {
        // Text in der Oberfläche (ShopView.errors.SHIPPING_METHOD_VENDOR_MISSING)
        resultInfo(false, 'SHIPPING_METHOD_VENDOR_MISSING', null, null);
        return;
    }
    resultInfo(true, '', ['id' => (int)$zeile['id'], 'assigned' => (int)$zeile['zugeordnet'],
                          'removed' => (int)$zeile['entfernt']]);
}

/**
 * Löscht eine Versandzone
 *
 * Ihre Länder und die Preisstufen dieser Zone gehen mit.
 *
 * @param int $data['id'] Zone
 * @testdata {"id": 1}
 */
function deleteShopShippingZone($data) {
    permit(['edit_shop_config'], false);
    $db = DbhCompany::begin();

    $zeile = $db->getOne(
        "DELETE FROM shipping_zone_shop WHERE id = :id RETURNING id",
        [':id' => (int)($data['id'] ?? 0)]
    );
    if (!$zeile) {
        resultInfo(false, 'SHIPPING_ZONE_NOT_FOUND', null, 'Diese Zone gibt es nicht');
        return;
    }
    resultInfo(true, '', ['id' => (int)$zeile['id']]);
}

/**
 * Vorschlag für die Adresse des Shop-Zugangs (backend_url eines HugoShops)
 *
 * Die Adresse, unter der OpensourceERP gerade aufgerufen wird, mit dem
 * Shop-Zugang backend/shop/ (Webserver: Alias /shop). Hinter einem
 * vorgeschalteten Proxy zählen dessen Kopfzeilen; lokal mit dem PHP-Server
 * aus scripts/dev.sh ist es http://localhost:8000/shop/. Leer ohne
 * HTTP-Aufruf (Kommandozeile).
 *
 * @return string
 */
function shopBackendUrlSuggestion(): string {
    $host = trim((string)($_SERVER['HTTP_X_FORWARDED_HOST'] ?? $_SERVER['HTTP_HOST'] ?? ''));
    if ('' === $host || !preg_match('/^[A-Za-z0-9.:\[\]-]+$/', $host)) {
        return '';
    }
    $schema = strtolower(trim((string)($_SERVER['HTTP_X_FORWARDED_PROTO'] ?? '')));
    if (!in_array($schema, ['http', 'https'], true)) {
        $schema = !empty($_SERVER['HTTPS']) && 'off' !== strtolower((string)$_SERVER['HTTPS']) ? 'https' : 'http';
    }
    return $schema.'://'.$host.'/shop/';
}

/**
 * Geheimnisse der Verkaufskanäle (sales_channel_secret_shop) — nur für Systemadministratoren
 *
 * Eigener Aufruf neben getShopChannels, damit die Kanalkarte die Werte
 * (PayPal-Secrets, eBay-Zugang, Kleinanzeigen-Kennwort, Feed-Schlüssel) zum
 * Nachsehen in die Felder schreiben kann. Wer kein Systemadministrator ist,
 * bekommt NO_PERMISSION und sieht weiterhin nur, ob etwas hinterlegt ist.
 *
 * @param int $data['channel_id'] Nur dieser Kanal (optional, 0 = alle)
 * @return void secrets (Kanal => (Schlüssel => Wert))
 * @testdata {"channel_id": 0}
 */
function getShopChannelSecrets($data) {
    permit(['edit_shop_config'], false);
    requireSystemAdmin();
    $db = DbhCompany::begin();

    $zeile = $db->getOne(
        "SELECT COALESCE(json_object_agg(x.channel_id, x.werte), '{}') AS secrets
           FROM (SELECT s.channel_id, json_object_agg(s.key, s.value) AS werte
                   FROM sales_channel_secret_shop s
                  WHERE s.value <> ''
                    AND (CAST(:alle AS integer) = 0 OR s.channel_id = :channel_id)
                  GROUP BY s.channel_id) x",
        [':alle' => (int)($data['channel_id'] ?? 0), ':channel_id' => (int)($data['channel_id'] ?? 0)]
    );

    resultInfo(true, '', [
        'secrets' => json_decode((string)($zeile['secrets'] ?? '{}'), true) ?: (object)[],
    ]);
}

/**
 * Verkaufskanäle mit ihren Vorgaben für die Firmenkonfiguration
 *
 * Alle eingerichteten Kanäle, auch abgeschaltete, mit der Zahl der Artikel,
 * die dort angeboten werden. tax_included sagt der Oberfläche, ob ein fester
 * Aufschlag netto oder brutto gemeint ist. backend_url_suggestion belegt
 * ein leeres Feld „Adresse des Shop-Zugangs“ in der Kanalkarte vor.
 * ebay_accept_url zeigt die Karte eines eBay-Kanals über dem Feld RuName.
 *
 * @return void
 * @testdata {}
 */
function getShopChannels($data) {
    permit(['edit_shop_config'], false);
    $db = DbhCompany::begin();

    resultInfo(true, '', [
        'backend_url_suggestion' => shopBackendUrlSuggestion(),
        'ebay_accept_url' => shopEbayAcceptUrl(
            $db->getOne("SELECT value FROM defaults_oserp WHERE key = 'ebay_public_host'")['value'] ?? ''
        ),
        // Webseiten des Kundenportals (website_oserp) — ein HugoShop läuft auf
        // genau einer; die Kanalkarte wählt sie aus (dev/kundenportal.md)
        'websites' => $db->getAll(
            "SELECT w.id, w.name, w.active, w.settings ->> 'base_url' AS base_url,
                    (SELECT c.id FROM sales_channel_shop c
                      WHERE c.website_id = w.id AND c.type = 'hugoshop' LIMIT 1) AS channel_id
               FROM website_oserp w
              ORDER BY w.sortkey NULLS LAST, w.id"
        ),
        'channels' => $db->getAll(
            "SELECT c.id AS channel_id, c.type, c.name, c.active, c.sortkey, c.auto_add_parts,
                    c.markup_type, c.markup_value, c.round_99, c.free_shipping_from, c.website_id,
                    COALESCE(c.settings, '{}'::jsonb) AS settings,
                    -- Geheimnisse: nur ob hinterlegt; die Werte holt
                    -- getShopChannelSecrets für Systemadministratoren
                    (SELECT COALESCE(json_object_agg(s.key, true), '{}')
                       FROM sales_channel_secret_shop s
                      WHERE s.channel_id = c.id AND s.value <> '') AS secrets_set,
                    -- Löschen (M5): nur abgeschaltet, ohne offene Aufträge und
                    -- ohne Belege (Rechnungslinks, Widerrufe, eBay-Bestellungen)
                    (NOT c.active
                     AND NOT EXISTS (SELECT 1 FROM batchjob_hugoshop b WHERE b.channel_id = c.id AND b.result IS NULL)
                     AND NOT EXISTS (SELECT 1 FROM ar_link_hugoshop a WHERE a.channel_id = c.id)
                     AND NOT EXISTS (SELECT 1 FROM withdrawals_hugoshop w WHERE w.channel_id = c.id)
                     AND NOT EXISTS (SELECT 1 FROM ebay_orders e WHERE e.channel_id = c.id)
                     AND NOT EXISTS (SELECT 1 FROM kleinanzeigen_sale_shop v WHERE v.channel_id = c.id)) AS deletable,
                    -- Was das Löschen verhindert, gezählt — für den Hinweis in
                    -- der Kanalkarte, wenn der Kanal abgeschaltet ist
                    json_build_object(
                        'open_jobs',   (SELECT COUNT(*) FROM batchjob_hugoshop b WHERE b.channel_id = c.id AND b.result IS NULL),
                        'invoices',    (SELECT COUNT(*) FROM ar_link_hugoshop a WHERE a.channel_id = c.id),
                        'withdrawals', (SELECT COUNT(*) FROM withdrawals_hugoshop w WHERE w.channel_id = c.id),
                        'ebay_orders', (SELECT COUNT(*) FROM ebay_orders e WHERE e.channel_id = c.id),
                        'kleinanzeigen_sales', (SELECT COUNT(*) FROM kleinanzeigen_sale_shop v WHERE v.channel_id = c.id)
                    ) AS delete_blockers,
                    -- Lieferländer (dev/shop-versand.md, Schritt 7); leer = alle
                    (SELECT COALESCE(json_agg(cc.iso_code ORDER BY cc.iso_code), '[]')
                       FROM sales_channel_country_shop cc WHERE cc.channel_id = c.id) AS countries,
                    (SELECT COUNT(*) FROM parts_channel_shop pc
                      WHERE pc.channel_id = c.id AND pc.active) AS parts
               FROM sales_channel_shop c
              -- Umgekehrt (neueste oben, unter „Kanal anlegen“) — genau die
              -- Gegenrichtung von „sortkey NULLS LAST, id“ der übrigen Listen
              ORDER BY c.sortkey DESC NULLS FIRST, c.id DESC"
        ),
        'tax_included' => shopConfigBool($db, 'shop_tax_included'),
        // Arten, von denen sich Kanäle anlegen lassen (channels/channels.php)
        'types'        => SHOP_CHANNEL_TYPES,
        // Auswahllisten: Länder für die Lieferländer, Lieferbedingungen für
        // den Ausschluss langer Lieferzeiten bei eBay (W11), Versandarten für
        // ihre Versandrichtlinie je eBay-Kanal (W4)
        'shipping_methods' => $db->getAll(
            "SELECT id, description, active FROM shipping_method_shop ORDER BY rank DESC, description, id"
        ),
        'all_countries'  => array_column($db->getAll("SELECT iso_code FROM country_shop ORDER BY iso_code"), 'iso_code'),
        'delivery_terms' => $db->getAll(
            "SELECT id, description, description_long, obsolete FROM delivery_terms ORDER BY sortkey, id"
        ),
    ]);
}

/**
 * Lieferbedingungen mit ihrer Lieferzeit in Tagen
 *
 * Für den Abschnitt „Lieferzeiten“ der Ansicht „Versandarten“. Die Texte
 * gehören der kivitendo-Stammliste delivery_terms (Firmenkonfiguration →
 * Stammlisten); die Tage führt der Shop in delivery_term_shop. used: Artikel
 * mit dieser Lieferbedingung, dazu ob ein Kanal oder der Mandant sie vorgibt.
 *
 * @return void
 * @testdata {}
 */
function getShopDeliveryTimes($data) {
    permit(['edit_shop_config'], false);
    $db = DbhCompany::begin();

    resultInfo(true, '', [
        'delivery_terms' => $db->getAll(
            "SELECT d.id, d.description, d.description_long, d.obsolete, t.days_min, t.days_max,
                    (SELECT count(*) FROM parts_shipping_shop ps WHERE ps.delivery_term_id = d.id) AS parts,
                    EXISTS (SELECT 1 FROM sales_channel_shop c
                             WHERE d.id::text IN (btrim(c.settings ->> 'delivery_term_stock_id'),
                                                  btrim(c.settings ->> 'delivery_term_dropshipping_id')))
                    OR d.id::text = (SELECT btrim(value) FROM defaults_oserp
                                      WHERE key = 'shop_dropshipping_delivery_term_id') AS channel_default
               FROM delivery_terms d
               LEFT JOIN delivery_term_shop t ON t.delivery_term_id = d.id
              ORDER BY d.sortkey, d.id"
        ),
    ]);
}

/**
 * Speichert die Lieferzeit einer Lieferbedingung in Tagen
 *
 * Die Tage stehen in den Suchmaschinendaten der Produktseiten. Ändern sie
 * sich, entsteht für jeden eingeschalteten HugoShop mit automatischer
 * Veröffentlichung der Auftrag, alle Produktseiten neu zu schreiben.
 *
 * @param int $data['delivery_term_id'] Lieferbedingung (delivery_terms)
 * @param int|null $data['days_min'] Lieferzeit frühestens, in Tagen; leer = keine Angabe
 * @param int|null $data['days_max'] Lieferzeit spätestens, in Tagen; leer = keine Angabe
 * @return void
 * @testdata {"delivery_term_id": 1, "days_min": 2, "days_max": 4}
 */
function saveShopDeliveryTime($data) {
    permit(['edit_shop_config'], false);
    $db = DbhCompany::begin();

    $tage = function ($wert) {
        return (null === $wert || '' === trim((string)$wert)) ? null : (int)$wert;
    };
    $von = $tage($data['days_min'] ?? null);
    $bis = $tage($data['days_max'] ?? null);
    if ((null !== $von && $von < 0) || (null !== $bis && $bis < 0) || (null !== $von && null !== $bis && $von > $bis)) {
        // Text in der Oberfläche (ShopView.errors.DELIVERY_DAYS_INVALID)
        resultInfo(false, 'DELIVERY_DAYS_INVALID', null, null);
        return;
    }

    // Eine Anweisung: schreiben und, wenn sich die Tage geändert haben, die
    // Aufträge anlegen. Eine unbekannte Lieferbedingung ergibt keine Zeile.
    $zeile = $db->getOne(
        "WITH vorher AS (
             SELECT d.id, t.days_min, t.days_max
               FROM delivery_terms d
               LEFT JOIN delivery_term_shop t ON t.delivery_term_id = d.id
              WHERE d.id = :delivery_term_id
         ), geschrieben AS (
             INSERT INTO delivery_term_shop (delivery_term_id, days_min, days_max)
             SELECT v.id, CAST(:days_min AS integer), CAST(:days_max AS integer) FROM vorher v WHERE true
             ON CONFLICT (delivery_term_id) DO UPDATE SET
                    days_min = EXCLUDED.days_min,
                    days_max = EXCLUDED.days_max
             RETURNING delivery_term_id, days_min, days_max
         )
         SELECT g.delivery_term_id,
                (g.days_min IS DISTINCT FROM v.days_min OR g.days_max IS DISTINCT FROM v.days_max) AS geaendert,
                (SELECT count(shop_queue_job('publish_all', '', NULL, c.id))
                   FROM sales_channel_shop c
                  WHERE c.active AND c.type = 'hugoshop' AND shop_auto_publish_enabled(c.id)
                    AND (g.days_min IS DISTINCT FROM v.days_min OR g.days_max IS DISTINCT FROM v.days_max)) AS auftraege
           FROM geschrieben g JOIN vorher v ON v.id = g.delivery_term_id",
        [
            ':delivery_term_id' => (int)($data['delivery_term_id'] ?? 0),
            ':days_min'         => $von,
            ':days_max'         => $bis,
        ]
    );
    if (!$zeile) {
        resultInfo(false, 'VALIDATION_ERROR', null, 'Diese Lieferbedingung gibt es nicht (mehr)');
        return;
    }

    resultInfo(true, 'DELIVERY_TIME_SAVED', [
        'republish' => (int)$zeile['auftraege'] > 0,
    ]);
}

/**
 * Legt eine Lieferbedingung an, auf Wunsch gleich mit Lieferzeit in Tagen
 *
 * Für das Hinzufügen direkt an den Auswahlfeldern des Shops (Artikelkarte,
 * Verkaufskanäle, Abschnitt „Lieferzeiten“). Die Lieferbedingung entsteht in
 * der kivitendo-Stammliste delivery_terms am Ende der Reihenfolge — wie in
 * der Firmenkonfiguration unter „Stammdaten-Listen“. Eine Bezeichnung, die es
 * schon gibt (ohne Groß-/Kleinschreibung), ergibt keine Zeile.
 *
 * @param string $data['description'] Bezeichnung in der Auswahl
 * @param string $data['description_long'] Text für Produktseite, Warenkorb und Rechnung; leer = Bezeichnung
 * @param int|null $data['days_min'] Lieferzeit frühestens, in Tagen; leer = keine Angabe
 * @param int|null $data['days_max'] Lieferzeit spätestens, in Tagen; leer = keine Angabe
 * @return void
 * @testdata {"description": "2–4 Werktage", "description_long": "Lieferzeit 2–4 Werktage", "days_min": 2, "days_max": 4}
 */
function createShopDeliveryTerm($data) {
    permit(['shop_part_edit', 'edit_shop_config'], false);
    $db = DbhCompany::begin();

    $bezeichnung = trim((string)($data['description'] ?? ''));
    if ('' === $bezeichnung) {
        resultInfo(false, 'VALIDATION_ERROR', null, 'Bezeichnung fehlt');
        return;
    }
    $tage = function ($wert) {
        return (null === $wert || '' === trim((string)$wert)) ? null : (int)$wert;
    };
    $von = $tage($data['days_min'] ?? null);
    $bis = $tage($data['days_max'] ?? null);
    if ((null !== $von && $von < 0) || (null !== $bis && $bis < 0) || (null !== $von && null !== $bis && $von > $bis)) {
        resultInfo(false, 'DELIVERY_DAYS_INVALID', null, null);
        return;
    }

    $zeile = $db->getOne(
        "WITH neu AS (
             INSERT INTO delivery_terms (description, description_long, sortkey)
             SELECT CAST(:description AS text), CAST(:description_long AS text),
                    (SELECT COALESCE(MAX(sortkey), 0) + 1 FROM delivery_terms)
              WHERE NOT EXISTS (SELECT 1 FROM delivery_terms d
                                 WHERE lower(d.description) = lower(CAST(:description_pruefung AS text)))
             RETURNING id, description, description_long, obsolete
         ), tage AS (
             INSERT INTO delivery_term_shop (delivery_term_id, days_min, days_max)
             SELECT n.id, CAST(:days_min AS integer), CAST(:days_max AS integer)
               FROM neu n
              WHERE CAST(:days_min_gesetzt AS integer) IS NOT NULL OR CAST(:days_max_gesetzt AS integer) IS NOT NULL
             RETURNING delivery_term_id, days_min, days_max
         )
         SELECT n.id, n.description, n.description_long, n.obsolete, t.days_min, t.days_max
           FROM neu n
           LEFT JOIN tage t ON t.delivery_term_id = n.id",
        [
            ':description'          => $bezeichnung,
            ':description_long'     => trim((string)($data['description_long'] ?? '')),
            ':description_pruefung' => $bezeichnung,
            ':days_min'             => $von,
            ':days_max'             => $bis,
            ':days_min_gesetzt'     => $von,
            ':days_max_gesetzt'     => $bis,
        ]
    );
    if (!$zeile) {
        // Text in der Oberfläche (ShopView.errors.DELIVERY_TERM_EXISTS)
        resultInfo(false, 'DELIVERY_TERM_EXISTS', null, null);
        return;
    }

    resultInfo(true, 'DELIVERY_TERM_CREATED', ['delivery_term' => $zeile]);
}

/**
 * Ändert Bezeichnung und Text einer Lieferbedingung
 *
 * Für das Bearbeiten direkt im Abschnitt „Lieferzeiten“. Der Text steht auf
 * Produktseite, Warenkorb und Rechnung: ändert er sich, entsteht für jeden
 * eingeschalteten HugoShop mit automatischer Veröffentlichung der Auftrag,
 * alle Produktseiten neu zu schreiben. Eine Bezeichnung, die eine andere
 * Lieferbedingung schon trägt (ohne Groß-/Kleinschreibung), wird abgelehnt.
 *
 * @param int $data['delivery_term_id'] Lieferbedingung (delivery_terms)
 * @param string $data['description'] Bezeichnung in der Auswahl
 * @param string $data['description_long'] Text für Produktseite, Warenkorb und Rechnung; leer = Bezeichnung
 * @return void
 * @testdata {"delivery_term_id": 1, "description": "2–4 Werktage", "description_long": "Lieferzeit 2–4 Werktage"}
 */
function updateShopDeliveryTerm($data) {
    permit(['edit_shop_config'], false);
    $db = DbhCompany::begin();

    $bezeichnung = trim((string)($data['description'] ?? ''));
    if ('' === $bezeichnung) {
        resultInfo(false, 'VALIDATION_ERROR', null, 'Bezeichnung fehlt');
        return;
    }

    // Eine Anweisung: ändern und, wenn sich der gezeigte Text geändert hat,
    // die Aufträge anlegen. Keine Zeile = unbekannte Lieferbedingung;
    // Zeile ohne id = die Bezeichnung gibt es schon.
    $zeile = $db->getOne(
        "WITH vorher AS (
             SELECT d.id, COALESCE(NULLIF(btrim(d.description_long), ''), d.description) AS text
               FROM delivery_terms d
              WHERE d.id = :delivery_term_id
         ), geschrieben AS (
             UPDATE delivery_terms d
                SET description      = CAST(:description AS text),
                    description_long = CAST(:description_long AS text),
                    mtime            = now()
               FROM vorher v
              WHERE d.id = v.id
                AND NOT EXISTS (SELECT 1 FROM delivery_terms x
                                 WHERE lower(x.description) = lower(CAST(:description_pruefung AS text))
                                   AND x.id <> v.id)
             RETURNING d.id, d.description, d.description_long, d.obsolete,
                       COALESCE(NULLIF(btrim(d.description_long), ''), d.description) AS text
         )
         SELECT g.id, g.description, g.description_long, g.obsolete,
                (SELECT count(shop_queue_job('publish_all', '', NULL, c.id))
                   FROM sales_channel_shop c
                  WHERE c.active AND c.type = 'hugoshop' AND shop_auto_publish_enabled(c.id)
                    AND g.id IS NOT NULL AND g.text IS DISTINCT FROM v.text) AS auftraege
           FROM vorher v
           LEFT JOIN geschrieben g ON g.id = v.id",
        [
            ':delivery_term_id'     => (int)($data['delivery_term_id'] ?? 0),
            ':description'          => $bezeichnung,
            ':description_long'     => trim((string)($data['description_long'] ?? '')),
            ':description_pruefung' => $bezeichnung,
        ]
    );
    if (!$zeile) {
        resultInfo(false, 'VALIDATION_ERROR', null, 'Diese Lieferbedingung gibt es nicht (mehr)');
        return;
    }
    if (null === $zeile['id']) {
        resultInfo(false, 'DELIVERY_TERM_EXISTS', null, null);
        return;
    }

    resultInfo(true, 'DELIVERY_TERM_SAVED', [
        'delivery_term' => [
            'id' => $zeile['id'], 'description' => $zeile['description'],
            'description_long' => $zeile['description_long'], 'obsolete' => $zeile['obsolete'],
        ],
        'republish' => (int)$zeile['auftraege'] > 0,
    ]);
}

/**
 * Speichert die Vorgaben eines Verkaufskanals
 *
 * Aufschlag und Rundung gelten für alle Artikel des Kanals ohne eigenen
 * Aufschlag. Mindestens ein Kanal bleibt eingeschaltet (V8): der letzte
 * eingeschaltete lässt sich nicht abschalten — solange es nur den HugoShop
 * gibt, ist das er. Die Antwort nennt den Stand, der tatsächlich gilt.
 *
 * Ändert sich beim HugoShop, was den Preis bestimmt, entsteht der Auftrag,
 * alle Produktseiten neu zu schreiben (V9) — sonst zeigten die Seiten den
 * alten Preis, während Warenkorb und Rechnung schon den neuen rechnen. Das
 * lässt sich mit shop_auto_publish abschalten (V22).
 *
 * @param array $data['channel_id'] Kanal
 * @param array $data['active'] Kanal eingeschaltet (beim letzten eingeschalteten ohne Wirkung)
 * @param array $data['markup_type'] none, percent oder amount
 * @param array $data['markup_value'] Prozent oder Betrag (netto/brutto wie parts.sellprice)
 * @param array $data['round_99'] Bruttopreis auf ,99 aufrunden
 * @param float|null $data['free_shipping_from'] Versandfrei ab diesem Bruttowarenwert, leer = keine Freigrenze, fehlt = unverändert
 * @param array $data['countries'] Lieferländer (ISO-Codes), leer = alle; fehlt = unverändert (Schritt 7)
 * @param array $data['excluded_delivery_terms'] eBay: Lieferbedingungen, bei denen nicht angeboten
 *              wird (W11); fehlt = unverändert
 * @param int|null $data['delivery_term_stock_id'] Vorgabe der Lieferbedingung für Lagerware
 *              (gilt bei eigenem Bestand), 0 oder leer = keine; fehlt = unverändert
 * @param int|null $data['delivery_term_dropshipping_id'] Vorgabe der Lieferbedingung für
 *              Dropshipping-Artikel, 0 oder leer = keine; fehlt = unverändert.
 *              Beide gelten für Artikel ohne eigene Lieferbedingung (shop_part_delivery)
 * @param string $data['name'] Name des Kanals, eindeutig; fehlt = unverändert
 * @param bool $data['auto_add_parts'] neue Shop-Artikel automatisch aufnehmen (M3); fehlt = unverändert
 * @param int|null $data['website_id'] HugoShop: Webseite des Kundenportals, auf der er läuft
 *             (website_oserp); 0 oder leer = keine; fehlt = unverändert
 * @return void
 * @testdata {"channel_id": 1, "active": true, "markup_type": "percent", "markup_value": 10, "round_99": true, "free_shipping_from": 150, "name": "HugoShop"}
 */
function saveShopChannel($data) {
    permit(['edit_shop_config'], false);
    $db = DbhCompany::begin();

    $art = (string)($data['markup_type'] ?? 'none');
    if (!in_array($art, ['none', 'percent', 'amount'], true)) {
        resultInfo(false, 'VALIDATION_ERROR', null, 'Unbekannte Aufschlagsart: '.$art);
        return;
    }
    $wert = 'none' === $art ? 0.0 : (float)($data['markup_value'] ?? 0);

    // Freigrenze: leer = keine (dev/shop-versand.md, Entscheidung 4). Fehlt
    // das Feld ganz, bleibt sie, wie sie ist — sonst löschte ein Aufruf ohne
    // das Feld die Freigrenze.
    $freigrenzeSetzen = array_key_exists('free_shipping_from', $data);
    $freigrenze = $data['free_shipping_from'] ?? null;
    $freigrenze = (null === $freigrenze || '' === trim((string)$freigrenze)) ? null : (float)$freigrenze;
    if (null !== $freigrenze && $freigrenze < 0) {
        resultInfo(false, 'VALIDATION_ERROR', null, 'Die Freigrenze kann nicht negativ sein');
        return;
    }
    if ('percent' === $art && $wert <= -100) {
        resultInfo(false, 'VALIDATION_ERROR', null, 'Ein Abschlag von 100 % oder mehr ergibt keinen Preis');
        return;
    }

    // Lieferländer und ausgeschlossene Lieferbedingungen: nur, wenn mitgeschickt
    $laenderSetzen = isset($data['countries']) && is_array($data['countries']);
    $laender = $laenderSetzen ? array_values(array_unique(array_filter(
        array_map(fn($code) => strtoupper(trim((string)$code)), $data['countries']),
        fn($code) => 1 === preg_match('/^[A-Z]{2}$/', $code)))) : [];
    $ausschlussSetzen = isset($data['excluded_delivery_terms']) && is_array($data['excluded_delivery_terms']);
    $ausschluss = $ausschlussSetzen
        ? array_values(array_unique(array_filter(array_map('intval', $data['excluded_delivery_terms']), fn($id) => $id > 0)))
        : [];
    sort($ausschluss);
    // Vorgaben für die Lieferzeit: beide zusammen, nur wenn mitgeschickt
    $lieferzeitSetzen = array_key_exists('delivery_term_stock_id', $data)
        || array_key_exists('delivery_term_dropshipping_id', $data);

    // Name und automatische Aufnahme: nur, wenn mitgeschickt
    $nameSetzen = array_key_exists('name', $data);
    $name = trim((string)($data['name'] ?? ''));
    if ($nameSetzen && '' === $name) {
        resultInfo(false, 'VALIDATION_ERROR', null, 'Der Kanal braucht einen Namen');
        return;
    }
    $aufnahmeSetzen = array_key_exists('auto_add_parts', $data);
    // Webseite des Kundenportals: nur, wenn mitgeschickt; 0 = keine
    $webseiteSetzen = array_key_exists('website_id', $data);
    $webseite = (int)($data['website_id'] ?? 0);

    // vorher liest den Stand vor der Änderung: daraus ergibt sich, ob sich
    // der Preis der HugoShop-Seiten ändert.
    try {
        $zeile = $db->getOne(
            "WITH vorher AS (
                 SELECT id, active, markup_type, markup_value, round_99,
                        COALESCE(settings -> 'excluded_delivery_terms', '[]'::jsonb) AS ausschluss,
                        concat_ws('|', COALESCE(settings ->> 'delivery_term_stock_id', ''),
                                       COALESCE(settings ->> 'delivery_term_dropshipping_id', '')) AS lieferzeit
                   FROM sales_channel_shop WHERE id = :channel_id
             ), laender_weg AS (
                 DELETE FROM sales_channel_country_shop
                  WHERE channel_id = :channel_id_laender_weg AND :laender_setzen_weg = 1
                    AND iso_code <> ALL(CAST(:laender_weg AS text[]))
             ), laender_neu AS (
                 INSERT INTO sales_channel_country_shop (channel_id, iso_code)
                 SELECT :channel_id_laender_neu, c.iso_code
                   FROM country_shop c
                  WHERE :laender_setzen_neu = 1 AND c.iso_code = ANY(CAST(:laender_neu AS text[]))
                    AND EXISTS (SELECT 1 FROM sales_channel_shop WHERE id = :channel_id_laender_pruefen)
                 ON CONFLICT DO NOTHING
             ), geaendert AS (
                 UPDATE sales_channel_shop
                    SET active       = :active OR NOT EXISTS (
                                           SELECT 1 FROM sales_channel_shop andere
                                            WHERE andere.id <> :channel_id_andere AND andere.active),
                        markup_type  = :markup_type,
                        markup_value = :markup_value,
                        round_99     = :round_99,
                        free_shipping_from = CASE WHEN :freigrenze_setzen = 1
                                                  THEN CAST(:free_shipping_from AS numeric)
                                                  ELSE free_shipping_from END,
                        -- Ausschluss (eBay) und Vorgaben der Lieferzeit, je nur wenn
                        -- mitgeschickt. Eine Lieferbedingung, die es nicht gibt,
                        -- ergibt keine Vorgabe; leer nimmt den Schlüssel heraus
                        settings     = CASE WHEN :lieferzeit_setzen = 1
                                            THEN (COALESCE(e.einstellungen, '{}'::jsonb)
                                                  - 'delivery_term_stock_id' - 'delivery_term_dropshipping_id')
                                                 || jsonb_strip_nulls(jsonb_build_object(
                                                        'delivery_term_stock_id',
                                                        (SELECT d.id FROM delivery_terms d WHERE d.id = CAST(:lieferzeit_lager AS integer)),
                                                        'delivery_term_dropshipping_id',
                                                        (SELECT d.id FROM delivery_terms d WHERE d.id = CAST(:lieferzeit_dropshipping AS integer))))
                                            ELSE e.einstellungen END,
                        name         = CASE WHEN :name_setzen = 1 THEN CAST(:name AS text) ELSE name END,
                        auto_add_parts = CASE WHEN :aufnahme_setzen = 1 THEN CAST(:auto_add_parts AS boolean)
                                              ELSE auto_add_parts END,
                        website_id   = CASE WHEN :webseite_setzen = 1 THEN CAST(NULLIF(:website_id, 0) AS integer)
                                            ELSE website_id END,
                        mtime        = now()
                   FROM (SELECT x.id AS kanal_id,
                                CASE WHEN :ausschluss_setzen = 1
                                     THEN COALESCE(x.settings, '{}'::jsonb)
                                          || jsonb_build_object('excluded_delivery_terms', CAST(:ausschluss AS jsonb))
                                     ELSE x.settings END AS einstellungen
                           FROM sales_channel_shop x) e
                  WHERE id = :channel_id AND e.kanal_id = id
                 RETURNING id, type, active, markup_type, markup_value, round_99,
                           COALESCE(settings -> 'excluded_delivery_terms', '[]'::jsonb) AS ausschluss,
                           concat_ws('|', COALESCE(settings ->> 'delivery_term_stock_id', ''),
                                          COALESCE(settings ->> 'delivery_term_dropshipping_id', '')) AS lieferzeit
             )
             SELECT g.type, g.active,
                    (g.active IS DISTINCT FROM v.active) AS geschaltet,
                    (g.markup_type IS DISTINCT FROM v.markup_type
                     OR g.markup_value IS DISTINCT FROM v.markup_value
                     OR g.round_99 IS DISTINCT FROM v.round_99) AS preis_geaendert,
                    (g.ausschluss IS DISTINCT FROM v.ausschluss) AS ausschluss_geaendert,
                    (g.lieferzeit IS DISTINCT FROM v.lieferzeit) AS lieferzeit_geaendert
               FROM geaendert g JOIN vorher v ON v.id = g.id",
            [
                ':channel_id'   => (int)($data['channel_id'] ?? 0),
                ':channel_id_andere' => (int)($data['channel_id'] ?? 0),
                ':active'       => !empty($data['active']),
                ':markup_type'  => $art,
                ':markup_value' => $wert,
                ':round_99'     => !empty($data['round_99']),
                ':free_shipping_from' => null === $freigrenze ? null : (string)$freigrenze,
                ':freigrenze_setzen'  => $freigrenzeSetzen ? 1 : 0,
                ':channel_id_laender_weg'    => (int)($data['channel_id'] ?? 0),
                ':channel_id_laender_neu'    => (int)($data['channel_id'] ?? 0),
                ':channel_id_laender_pruefen' => (int)($data['channel_id'] ?? 0),
                ':laender_setzen_weg' => $laenderSetzen ? 1 : 0,
                ':laender_setzen_neu' => $laenderSetzen ? 1 : 0,
                ':laender_weg'        => '{'.implode(',', $laender).'}',
                ':laender_neu'        => '{'.implode(',', $laender).'}',
                ':ausschluss_setzen'  => $ausschlussSetzen ? 1 : 0,
                ':ausschluss'         => json_encode($ausschluss),
                ':lieferzeit_setzen'       => $lieferzeitSetzen ? 1 : 0,
                ':lieferzeit_lager'        => (int)($data['delivery_term_stock_id'] ?? 0),
                ':lieferzeit_dropshipping' => (int)($data['delivery_term_dropshipping_id'] ?? 0),
                ':name_setzen'        => $nameSetzen ? 1 : 0,
                ':name'               => $name,
                ':aufnahme_setzen'    => $aufnahmeSetzen ? 1 : 0,
                ':auto_add_parts'     => !empty($data['auto_add_parts']) ? 'true' : 'false',
                ':webseite_setzen'    => $webseiteSetzen ? 1 : 0,
                ':website_id'         => $webseite,
            ]
        );
    } catch (PDOException $e) {
        if ('23505' === $e->getCode()) {
            // Eine Webseite trägt höchstens einen HugoShop (sales_channel_shop_website_hugoshop)
            if (str_contains($e->getMessage(), 'website')) {
                // Text in der Oberfläche (ShopView.errors.CHANNEL_WEBSITE_TAKEN)
                resultInfo(false, 'CHANNEL_WEBSITE_TAKEN', null, null);
                return;
            }
            // Der Name ist eindeutig (sales_channel_shop_name_key) —
            // Text in der Oberfläche (ShopView.errors.CHANNEL_NAME_TAKEN)
            resultInfo(false, 'CHANNEL_NAME_TAKEN', null, null);
            return;
        }
        if ('23503' === $e->getCode()) {
            resultInfo(false, 'WEBSITE_NOT_FOUND', null, 'Diese Webseite gibt es nicht');
            return;
        }
        throw $e;
    }

    if (!$zeile) {
        resultInfo(false, 'CHANNEL_NOT_FOUND', null, 'Diesen Verkaufskanal gibt es nicht');
        return;
    }

    $wahr = fn($wert) => in_array($wert, [true, 't', 1, '1'], true);
    $an = $wahr($zeile['active']);

    // Ein- oder ausgeschaltet: das Modul des Kanals entscheidet, was folgt —
    // beim HugoShop Seiten entfernen oder alle neu schreiben (V16). Sonst bei
    // geändertem Preis die Seiten des eingeschalteten HugoShops (V9).
    $kanal = (int)($data['channel_id'] ?? 0);
    if ($wahr($zeile['geschaltet'])) {
        shopChannelSwitched($db, (string)$zeile['type'], $kanal, $an);
        $neuVeroeffentlichen = 'hugoshop' === $zeile['type'] && $an;
        $auftrag = 0;
    } else {
        // Ebenso bei geänderter Vorgabe der Lieferzeit: sie steht auf jeder
        // Produktseite ohne eigene Lieferbedingung
        $neuVeroeffentlichen = 'hugoshop' === $zeile['type'] && $an
            && ($wahr($zeile['preis_geaendert']) || $wahr($zeile['lieferzeit_geaendert']))
            && shopChannelBool($db, $kanal, 'auto_publish', true);
        $auftrag = $neuVeroeffentlichen ? shopQueueJob($db, 'publish_all', '', null, $kanal) : 0;

        // eBay: andere Lieferbedingungen ausgeschlossen (W11) — alle Angebote
        // neu abgleichen; betroffene werden beendet oder wieder eingestellt
        if ('ebay' === $zeile['type'] && $an
            && ($wahr($zeile['ausschluss_geaendert']) || $wahr($zeile['lieferzeit_geaendert']))) {
            shopQueueJob($db, 'publish_all', '', null, $kanal);
        }
    }

    resultInfo(true, 'CHANNEL_SAVED', [
        'republish' => $neuVeroeffentlichen,
        'job_id'    => $auftrag,
        'active'    => $an,
    ]);
}

/**
 * Speichert die Einstellungen einer Instanz (Kanalkarte, dev/shop-mehrere-kanaele.md)
 *
 * Angenommen werden nur die Schlüssel, die shop_channel_setting_keys() für die
 * Art des Kanals nennt — nicht geheime nach settings, geheime nach
 * sales_channel_secret_shop. Ein leer geschicktes Geheimnis bleibt, wie es
 * ist: die Oberfläche bekommt Geheimnisse nie zu sehen und schickt nur, was
 * neu eingegeben wurde. Ein Vorgang; die Antwort nennt, welche Geheimnisse
 * danach hinterlegt sind.
 *
 * Schlüssel, die shop_channel_setting_keys() nicht kennt, werden nicht
 * gespeichert — die Antwort nennt sie unter rejected_keys, und die Kanalkarte
 * warnt. Häufigste Ursache: ein neues Feld in der Oberfläche, für das das
 * Upstall der Shop-Erweiterung noch nicht gelaufen ist. Ohne diese Rückmeldung
 * meldete die Karte „gespeichert“, obwohl der Wert verloren ging.
 *
 * @param int $data['channel_id'] Kanal
 * @param array $data['settings'] Schlüssel ohne Präfix => Wert, etwa base_url
 * @param array $data['secrets'] Geheimnisse => neuer Wert, etwa public_key
 * @return void secrets_set (Schlüssel => true), rejected_keys (Liste)
 * @testdata {"channel_id": 1, "settings": {"base_url": "https://shop.example"}, "secrets": {}}
 */
function saveShopChannelSettings($data) {
    permit(['edit_shop_config'], false);
    $db = DbhCompany::begin();

    $objekt = fn($wert) => json_encode(
        array_map(fn($v) => is_bool($v) ? ($v ? '1' : '0') : (string)($v ?? ''), is_array($wert) ? $wert : []),
        JSON_FORCE_OBJECT | JSON_UNESCAPED_UNICODE
    );

    try {
        $zeile = $db->getOne(
            "WITH kanal AS (
                 SELECT id, type FROM sales_channel_shop WHERE id = CAST(:kanal AS integer)
             ), erlaubt AS (
                 SELECT k.key, k.secret FROM shop_channel_setting_keys() k JOIN kanal ON kanal.type = k.type
             ), werte AS (
                 SELECT e.key, e.value
                   FROM jsonb_each_text(CAST(:settings AS jsonb)) e
                   JOIN erlaubt a ON a.key = e.key AND NOT a.secret
             ), geheim AS (
                 INSERT INTO sales_channel_secret_shop (channel_id, key, value)
                 SELECT kanal.id, e.key, e.value
                   FROM kanal
                   CROSS JOIN jsonb_each_text(CAST(:secrets AS jsonb)) e
                   JOIN erlaubt a ON a.key = e.key AND a.secret
                  WHERE btrim(e.value) <> ''
                 ON CONFLICT (channel_id, key) DO UPDATE SET value = EXCLUDED.value, mtime = now()
                 RETURNING key
             ), geaendert AS (
                 UPDATE sales_channel_shop c
                    SET settings = COALESCE(c.settings, '{}'::jsonb)
                                   || COALESCE((SELECT jsonb_object_agg(key, value) FROM werte), '{}'::jsonb),
                        mtime = now()
                   FROM kanal
                  WHERE c.id = kanal.id
                 RETURNING c.id
             )
             SELECT (SELECT id FROM geaendert) AS id,
                    (SELECT COALESCE(json_object_agg(x.key, true), '{}')
                       FROM (SELECT s.key FROM sales_channel_secret_shop s, kanal
                              WHERE s.channel_id = kanal.id AND s.value <> ''
                             UNION
                             SELECT key FROM geheim) x) AS secrets_set,
                    -- Nicht zugelassene Schlüssel: Einstellungen ohne passenden
                    -- offenen Schlüssel, Geheimnisse ohne passenden geheimen
                    (SELECT COALESCE(json_agg(DISTINCT r.key ORDER BY r.key), '[]')
                       FROM (SELECT e.key, false AS secret
                               FROM jsonb_each_text(CAST(:settings_pruefung AS jsonb)) e
                             UNION ALL
                             SELECT e.key, true
                               FROM jsonb_each_text(CAST(:secrets_pruefung AS jsonb)) e
                              WHERE btrim(e.value) <> '') r
                      WHERE NOT EXISTS (SELECT 1 FROM erlaubt a
                                         WHERE a.key = r.key AND a.secret = r.secret)) AS rejected_keys",
            [
                ':kanal'             => (int)($data['channel_id'] ?? 0),
                ':settings'          => $objekt($data['settings'] ?? []),
                ':secrets'           => $objekt($data['secrets'] ?? []),
                ':settings_pruefung' => $objekt($data['settings'] ?? []),
                ':secrets_pruefung'  => $objekt($data['secrets'] ?? []),
            ]
        );
    } catch (PDOException $e) {
        // Der Shop-Schlüssel bestimmt Mandant und HugoShop — eindeutig
        // (sales_channel_secret_shop_public_key)
        if ('23505' === $e->getCode()) {
            // Text in der Oberfläche (ShopView.errors.CHANNEL_KEY_TAKEN)
            resultInfo(false, 'CHANNEL_KEY_TAKEN', null, null);
            return;
        }
        throw $e;
    }

    if (empty($zeile['id'])) {
        resultInfo(false, 'CHANNEL_NOT_FOUND', null, 'Diesen Verkaufskanal gibt es nicht');
        return;
    }
    $abgelehnt = json_decode((string)($zeile['rejected_keys'] ?? '[]'), true) ?: [];
    if ($abgelehnt) {
        writeLog('saveShopChannelSettings: Schlüssel nicht zugelassen, nicht gespeichert (Upstall der Shop-Erweiterung ausstehend?): '
                 .implode(', ', $abgelehnt), true, DLOG_WRN);
    }

    resultInfo(true, 'CHANNEL_SETTINGS_SAVED', [
        'secrets_set'   => json_decode((string)($zeile['secrets_set'] ?? '{}'), true) ?: (object)[],
        'rejected_keys' => $abgelehnt,
    ]);
}

/**
 * Legt einen Verkaufskanal an (dev/shop-mehrere-kanaele.md)
 *
 * Eine weitere Instanz einer Art — ein HugoShop mit eigener Webseite, ein
 * eBay-Kanal mit eigenem Konto. Neue Kanäle sind abgeschaltet, nehmen keine
 * Artikel automatisch auf und bekommen die Vorgaben ihrer Art
 * (shop_channel_default_settings): eingeschaltet wird, wenn eingerichtet ist.
 *
 * @param string $data['type'] Art: hugoshop oder ebay
 * @param string $data['name'] Name, eindeutig
 * @return void channel_id
 * @testdata {"type": "hugoshop", "name": "Zweitshop"}
 */
function createShopChannel($data) {
    permit(['edit_shop_config'], false);
    $db = DbhCompany::begin();

    $art = (string)($data['type'] ?? '');
    $name = trim((string)($data['name'] ?? ''));
    if (!in_array($art, SHOP_CHANNEL_TYPES, true)) {
        resultInfo(false, 'VALIDATION_ERROR', null, 'Unbekannte Kanalart: '.$art);
        return;
    }
    if ('' === $name) {
        resultInfo(false, 'VALIDATION_ERROR', null, 'Der Kanal braucht einen Namen');
        return;
    }

    try {
        $zeile = $db->getOne(
            "INSERT INTO sales_channel_shop (type, name, active, auto_add_parts, sortkey, settings)
             SELECT :art, :name, false, false,
                    COALESCE((SELECT max(sortkey) FROM sales_channel_shop), 0) + 1,
                    shop_channel_default_settings(:art_vorgabe)
                    -- HugoShop: ob er die Medien an HugoCMS überträgt, gibt die
                    -- Firmenkonfiguration vor (shop_media_transfer_default, Vorgabe an)
                    || CASE WHEN :art_medien = 'hugoshop'
                            THEN jsonb_build_object('media_transfer',
                                 CASE WHEN COALESCE((SELECT lower(btrim(value)) FROM defaults_oserp
                                                      WHERE key = 'shop_media_transfer_default'), '1')
                                           IN ('0', 'f', 'false', 'n', 'no')
                                      THEN '0' ELSE '1' END)
                            ELSE '{}'::jsonb END
             RETURNING id",
            [':art' => $art, ':name' => $name, ':art_vorgabe' => $art, ':art_medien' => $art]
        );
    } catch (PDOException $e) {
        if ('23505' === $e->getCode()) {
            // Text in der Oberfläche (ShopView.errors.CHANNEL_NAME_TAKEN)
            resultInfo(false, 'CHANNEL_NAME_TAKEN', null, null);
            return;
        }
        throw $e;
    }

    resultInfo(true, 'CHANNEL_CREATED', ['channel_id' => (int)$zeile['id']]);
}

/**
 * Löscht einen Verkaufskanal (M5)
 *
 * Nur abgeschaltet und ohne offene Aufträge — beim Abschalten entstehen die
 * Aufträge, die Seiten oder Angebote zurücknehmen; sie müssen gelaufen sein,
 * sonst blieben Seiten stehen und eBay-Angebote aktiv. Mit Belegen
 * (Rechnungslinks, Widerrufe, eBay-Bestellungen) verhindert die Datenbank das
 * Löschen; dann bleibt der Kanal abgeschaltet stehen. Mit dem Kanal gehen
 * seine Artikelzeilen, Bilder, Lieferländer, Preisstufen, Warenkörbe und
 * erledigten Aufträge.
 *
 * @param int $data['channel_id'] Kanal
 * @return void
 * @testdata {"channel_id": 0}
 */
function deleteShopChannel($data) {
    permit(['edit_shop_config'], false);
    $db = DbhCompany::begin();

    try {
        $zeile = $db->getOne(
            "DELETE FROM sales_channel_shop c
              WHERE c.id = CAST(:kanal AS integer)
                AND NOT c.active
                AND NOT EXISTS (SELECT 1 FROM batchjob_hugoshop b WHERE b.channel_id = c.id AND b.result IS NULL)
             RETURNING c.id",
            [':kanal' => (int)($data['channel_id'] ?? 0)]
        );
    } catch (PDOException $e) {
        if ('23503' === $e->getCode()) {
            // Text in der Oberfläche (ShopView.errors.CHANNEL_IN_USE): Rechnungen,
            // Widerrufe oder eBay-Bestellungen hängen daran — nur abschalten
            resultInfo(false, 'CHANNEL_IN_USE', null, null);
            return;
        }
        throw $e;
    }

    if (!$zeile) {
        // Text in der Oberfläche (ShopView.errors.CHANNEL_NOT_DELETABLE): nur
        // abgeschaltet und ohne offene Aufträge
        resultInfo(false, 'CHANNEL_NOT_DELETABLE', null, null);
        return;
    }
    resultInfo(true, 'CHANNEL_DELETED');
}

/**
 * Verfügbare Vorlagensätze für die Produktseiten
 *
 * Für die Auswahl im Einstellungen-Tab. Kundenkopien unter <templates_dir>/shop/
 * verdecken gleichnamige mitgelieferte Sätze.
 *
 * @return void
 * @testdata {}
 */
function getShopTemplateSets($data) {
    permit(['shop_part_edit', 'edit_shop_config'], false);
    $db = DbhCompany::begin();
    portalExtensionsLoad($db);

    // Sätze von Kern und Erweiterungen unter einem Namen (portalTemplateSets)
    resultInfo(true, '', ['sets' => portalTemplateSets($db)]);
}

/**
 * Kanal einer Anfrage aus der Verwaltung
 *
 * channel_id nennt ihn; ohne Angabe gilt der Standardkanal der Art — so
 * arbeitet die Oberfläche bis zur Kanalauswahl (Schritt 5,
 * dev/shop-mehrere-kanaele.md) unverändert weiter.
 *
 * @param object $db Company-Datenbankverbindung
 * @param array $data Eingabedaten
 * @param string $art verlangte Art: hugoshop oder ebay
 * @return int Kennung des Kanals
 * @throws ApiError SHOP_CHANNEL_UNKNOWN
 */
function shopChannelOfRequest($db, array $data, string $art): int {
    $angabe = $data['channel_id'] ?? '';
    $kanal = shopChannelParam($db, '' === (string)$angabe || null === $angabe ? $art : $angabe);
    if ($art !== $kanal['type']) {
        throw new ApiError('SHOP_CHANNEL_UNKNOWN', ('hugoshop' === $art ? 'Kein HugoShop: ' : 'Kein eBay-Kanal: ').$angabe);
    }
    return $kanal['id'];
}

/** HugoShop einer Anfrage, siehe shopChannelOfRequest() */
function shopHugoshopOfRequest($db, array $data): int {
    return shopChannelOfRequest($db, $data, 'hugoshop');
}

/**
 * HugoShops einer Anfrage, die alle Webseiten betreffen kann
 *
 * Mit channel_id dieser eine, sonst alle eingeschalteten — für „Alle
 * veröffentlichen" und „Shop-Benutzerschnittstelle installieren" in der
 * Shop-Übersicht, die keinen einzelnen Shop auswählt.
 *
 * @param object $db Company-Datenbankverbindung
 * @param array $data Eingabedaten
 * @return int[] Kennungen
 * @throws ApiError SHOP_CHANNEL_UNKNOWN
 */
function shopHugoshopsOfRequest($db, array $data): array {
    if ('' !== (string)($data['channel_id'] ?? '')) {
        return [shopHugoshopOfRequest($db, $data)];
    }
    // Mehrere gewählte (Auswahl in der Shop-Übersicht): nur eingeschaltete
    // HugoShops darunter, unbekannte fallen weg
    $gewaehlt = array_values(array_filter(array_map('intval', (array)($data['channel_ids'] ?? [])), fn($id) => $id > 0));
    if ($gewaehlt) {
        return array_map('intval', array_column($db->getAll(
            "SELECT id FROM sales_channel_shop
              WHERE type = 'hugoshop' AND active AND id = ANY(string_to_array(:ids, ',')::int[])
              ORDER BY sortkey NULLS LAST, id",
            [':ids' => implode(',', $gewaehlt)]
        ) ?: [], 'id'));
    }
    return array_map('intval', array_column($db->getAll(
        "SELECT id FROM sales_channel_shop WHERE type = 'hugoshop' AND active ORDER BY sortkey NULLS LAST, id"
    ) ?: [], 'id'));
}

/**
 * Zeigt die Produktseite eines Artikels, ohne sie zu schreiben
 *
 * Zum Prüfen eines Vorlagensatzes, auch ohne Schreibrecht im Webseiten-Verzeichnis.
 *
 * @param array $data['parts_id'] Artikel
 * @param array $data['channel_id'] HugoShop, leer = Standard-HugoShop
 * @return void
 * @testdata {"parts_id": 1}
 */
function previewShopPage($data) {
    permit(['shop_part_edit', 'edit_shop_config'], false);
    $db = DbhCompany::begin();

    $kanal = shopHugoshopOfRequest($db, $data);
    $seite = shopPageData($db, $kanal, (int)($data['parts_id'] ?? 0));

    resultInfo(true, '', [
        'filename' => shopPageFileName($seite),
        'content'  => shopRenderPage($db, $kanal, $seite),
    ]);
}

/**
 * Schreibt die Produktseite eines Artikels in das eingestellte Verzeichnis
 *
 * @param array $data['parts_id'] Artikel
 * @param array $data['channel_id'] HugoShop, leer = Standard-HugoShop
 * @return void
 * @testdata {"parts_id": 1}
 */
function writeShopPage($data) {
    permit(['shop_part_edit', 'edit_shop_config'], false);
    $db = DbhCompany::begin();

    resultInfo(true, 'PAGE_WRITTEN', shopWriteProductPage($db, shopHugoshopOfRequest($db, $data), (int)($data['parts_id'] ?? 0)));
}

/**
 * Nimmt einen Artikel in die Veröffentlichung auf
 *
 * Schreibt nur den Auftrag; die Seite entsteht beim nächsten Lauf von
 * tools/shop-publish.php. Passt keine Versandart oder fehlt einem
 * Dropshipping-Artikel die Lieferzeit, entsteht kein Auftrag:
 * SHIPPING_UNFIT mit dem Grund.
 *
 * @param array $data['parts_id'] Artikel
 * @param array $data['channel_id'] HugoShop, leer = Standard-HugoShop
 * @return void
 * @testdata {"parts_id": 1}
 */
function publishShopPart($data) {
    permit(['shop_part_edit', 'edit_shop_config'], false);
    $db = DbhCompany::begin();
    $kanal = shopHugoshopOfRequest($db, $data);

    $artikel = $db->getOne(
        "SELECT p.partnumber,
                (SELECT row_to_json(v) FROM shop_part_shipping_check(p.id, CAST(:kanal AS integer)) v) AS versand,
                (SELECT lz.missing FROM shop_part_delivery(p.id, CAST(:kanal_lieferzeit AS integer)) lz) AS lieferzeit_fehlt
           FROM parts p WHERE p.id = :parts_id",
        [':parts_id' => (int)($data['parts_id'] ?? 0), ':kanal' => $kanal, ':kanal_lieferzeit' => $kanal]
    );
    if (!$artikel) {
        resultInfo(false, 'PART_NOT_FOUND', null, 'Artikel nicht gefunden');
        return;
    }

    // Ohne passende Versandart wird nicht veröffentlicht (dev/shop-versand.md)
    // und ein Dropshipping-Artikel nicht ohne Lieferzeit
    $versandFehler = shopShippingCheckText(json_decode((string)$artikel['versand'], true) ?: [])
        ?: shopDeliveryCheckText($artikel['lieferzeit_fehlt'] ?? false);
    if ('' !== $versandFehler) {
        resultInfo(false, 'SHIPPING_UNFIT', null, $versandFehler);
        return;
    }

    $id = shopQueueJob($db, 'publish_part', (string)$artikel['partnumber'], null, $kanal);

    resultInfo(true, 'PUBLISH_QUEUED', ['job_id' => $id, 'queued' => $id > 0]);
}

/**
 * Veröffentlicht einen Artikel sofort in allen Verkaufskanälen oder in einem
 *
 * Für den Knopf am Ende der Artikelmaske (alle) und den im Bereich eines
 * eBay-Kanals der Artikelkarte (channel_id: nur dieser). Je eingeschaltetem Kanal, in dem
 * der Artikel angeboten wird (parts_channel_shop.active), entsteht der Auftrag
 * publish_part — gleich, ob HugoShop, eBay oder Kleinanzeigen; das Modul des
 * Kanals arbeitet ihn ab. Steht derselbe Auftrag schon offen, wird er
 * mitgenommen statt verdoppelt. Ein HugoShop ohne passende Versandart wird
 * übersprungen und mit dem Grund gemeldet, die übrigen Kanäle laufen trotzdem.
 * Ebenso eine Kleinanzeigen-Anzeige, die der Dienst einstellen würde, der
 * aber noch Pflichtangaben fehlen (kleinanzeigen_ad().missing: Titel, Text,
 * Bild, Standort) — sie gäbe sonst nur einen fehlgeschlagenen Auftrag.
 *
 * Anschließend startet der Läufer im Hintergrund nur für diese Aufträge, wie
 * „Jetzt ausführen“ in der Shop-Übersicht (runShopPublishJobs). Arbeitet
 * gerade ein Lauf, nimmt der die Aufträge mit — started ist dann false.
 * Lässt sich der Läufer nicht starten, bleiben die Aufträge für den Cron
 * stehen; start_error nennt den Grund.
 *
 * @param int $data['parts_id'] Artikel
 * @param int $data['channel_id'] nur dieser Verkaufskanal; leer = alle
 * @return void channels (channel_id, type, name, job_id, queued, skipped, message,
 *              missing), job_ids, started, running, start_error
 * @testdata {"parts_id": 1}
 */
function publishShopPartAll($data) {
    permit(['shop_part_edit', 'edit_shop_config'], false);
    $db = DbhCompany::begin();

    $partsId = (int)($data['parts_id'] ?? 0);
    if (0 === $partsId) {
        resultInfo(false, 'VALIDATION_ERROR', null, 'parts_id fehlt');
        return;
    }
    $nurKanal = (int)($data['channel_id'] ?? 0);

    // Eine Anweisung: Kanäle des Artikels in der Reihenfolge der Artikelkarte,
    // Versandprüfung je HugoShop, Pflichtangaben je Kleinanzeigen-Kanal mit
    // Dienst, Auftrag anlegen, wo beides stimmt. Gibt shop_queue_job 0
    // zurück, steht der Auftrag schon offen — dann seine Nummer, damit der
    // Lauf ihn mitnimmt. Der offene Auftrag ist in der Momentaufnahme
    // sichtbar, weil er vor der Anweisung entstand.
    $kanaele = $db->getAll(
        "WITH dienst AS (
             -- Kleinanzeigen über den Dienst (shopKleinanzeigenAutomatic): Dienst
             -- eingeschaltet und Konto im Kanal. Von Hand stellt der Auftrag nur
             -- einen Entwurf bereit — dafür muss noch nichts vollständig sein
             SELECT COALESCE(lower(btrim((SELECT value FROM defaults_oserp
                                           WHERE key = 'kleinanzeigen_worker_enabled'))), '')
                        IN ('1', 't', 'true', 'on', 'y', 'yes') AS an
         ), kanal AS (
             SELECT c.id AS channel_id, c.type, c.name, c.sortkey, p.partnumber,
                    -- Versandprüfung nur im HugoShop; Marktplätze regeln den Versand selbst
                    CASE WHEN c.type = 'hugoshop'
                         THEN (SELECT row_to_json(v) FROM shop_part_shipping_check(p.id, c.id) v) END AS versand,
                    CASE WHEN c.type = 'kleinanzeigen' AND d.an
                              AND btrim(COALESCE(c.settings ->> 'login_email', '')) <> ''
                         THEN kleinanzeigen_ad(p.id, c.id) -> 'missing' END AS fehlt
               FROM parts p
               JOIN parts_channel_shop pc ON pc.parts_id = p.id AND pc.active
               JOIN sales_channel_shop c ON c.id = pc.channel_id AND c.active
              CROSS JOIN dienst d
              WHERE p.id = :parts_id
                AND CAST(:nur_kanal AS integer) IN (0, c.id)
         ), geprueft AS (
             SELECT k.*,
                    (k.versand IS NULL OR COALESCE(k.versand ->> 'status', '') = 'ok')
                    AND COALESCE(jsonb_array_length(k.fehlt), 0) = 0 AS bereit
               FROM kanal k
         )
         SELECT g.channel_id, g.type, g.name, g.versand, g.bereit, COALESCE(g.fehlt, '[]'::jsonb) AS fehlt,
                CASE WHEN g.bereit
                     THEN COALESCE(NULLIF(shop_queue_job('publish_part', g.partnumber, NULL, g.channel_id), 0),
                                   (SELECT b.id FROM batchjob_hugoshop b
                                     WHERE b.result IS NULL AND b.function = 'publish_part'
                                       AND b.partnumber = g.partnumber AND b.channel_id = g.channel_id
                                     ORDER BY b.id LIMIT 1),
                                   0)
                     ELSE 0 END AS job_id
           FROM geprueft g
          ORDER BY g.sortkey DESC NULLS FIRST, g.channel_id DESC",
        [':parts_id' => $partsId, ':nur_kanal' => $nurKanal]
    ) ?: [];

    $wahr = fn($wert) => true === $wert || 't' === $wert || '1' === $wert;
    $ergebnis = [];
    $ids = [];
    foreach ($kanaele as $kanal) {
        $bereit = $wahr($kanal['bereit']);
        $jobId = (int)$kanal['job_id'];
        if ($bereit && $jobId > 0) {
            $ids[] = $jobId;
        }
        $versand = json_decode((string)$kanal['versand'], true) ?: [];
        $ergebnis[] = [
            'channel_id' => (int)$kanal['channel_id'],
            'type'       => (string)$kanal['type'],
            'name'       => (string)$kanal['name'],
            'job_id'     => $jobId,
            'queued'     => $bereit && $jobId > 0,
            'skipped'    => !$bereit,
            // Ohne passende Versandart wird nicht veröffentlicht (dev/shop-versand.md)
            'message'    => $versand && 'ok' !== ($versand['status'] ?? '') ? shopShippingCheckText($versand) : '',
            // Fehlende Pflichtangaben der Kleinanzeige (title, text, image, location) — übersetzt die Oberfläche
            'missing'    => json_decode((string)$kanal['fehlt'], true) ?: [],
        ];
    }

    if (!$ids) {
        resultInfo(true, 'PUBLISH_QUEUED', [
            'channels' => $ergebnis, 'job_ids' => [], 'started' => false, 'running' => false, 'start_error' => '',
        ]);
        return;
    }

    // Sofort ausführen: nur diese Aufträge, im Hintergrund. Läuft schon
    // einer, nimmt er die Aufträge mit
    $laeuft = shopPublishStatus($db)['running'];
    $gestartet = false;
    $startFehler = '';
    if (!$laeuft) {
        $start = shopPublishStartBackground($db, $ids);
        $startFehler = (string)$start['fehler'];
        $gestartet = '' === $startFehler;
        $laeuft = $gestartet;
    }

    resultInfo(true, 'PUBLISH_QUEUED', [
        'channels'    => $ergebnis,
        'job_ids'     => $ids,
        'started'     => $gestartet,
        'running'     => $laeuft,
        'start_error' => $startFehler,
    ]);
}

/**
 * Nimmt alle Artikel in die Veröffentlichung auf — eines HugoShops oder aller
 *
 * job_ids nennt die neu angelegten Aufträge, job_id den ersten davon (für
 * Aufrufer, die nur einen erwarten).
 *
 * @param array $data['channel_id'] HugoShop, leer = alle eingeschalteten
 * @param array $data['channel_ids'] mehrere HugoShops (Auswahl), leer = alle eingeschalteten
 * @return void job_id, job_ids, queued
 * @testdata {"channel_ids": []}
 */
function publishShopAll($data) {
    permit(['shop_part_edit', 'edit_shop_config'], false);
    $db = DbhCompany::begin();

    $ids = [];
    foreach (shopHugoshopsOfRequest($db, $data) as $kanal) {
        $id = shopQueueJob($db, 'publish_all', '', null, $kanal);
        if ($id > 0) {
            $ids[] = $id;
        }
    }

    resultInfo(true, 'PUBLISH_QUEUED', ['job_id' => $ids[0] ?? 0, 'job_ids' => $ids, 'queued' => (bool)$ids]);
}

/**
 * Führt Aufträge sofort aus, statt auf den Cron zu warten
 *
 * Startet den Läufer (tools/shop-publish.php) als eigenen Prozess und
 * antwortet sofort — die Oberfläche fragt den Stand danach über
 * getShopPublishStatus ab. Früher lief der ganze Lauf in dieser Anfrage; ein
 * Vollbau hielt sie dann minutenlang fest, und ein Proxy brach sie ab.
 *
 * Arbeitet gerade ein Lauf — der Cron oder ein zweiter Mitarbeiter —, wird
 * nichts gestartet: der laufende nimmt die offenen Aufträge ohnehin mit.
 *
 * Voraussetzung ist, dass der Webserver-Benutzer im Verzeichnis der Webseite
 * schreiben und den Bau-Befehl ausführen darf.
 *
 * @param array $data['ids'] Auftragsnummern; leer bedeutet alle offenen
 * @return void
 * @testdata {"ids": []}
 */
function runShopPublishJobs($data) {
    permit(['shop_part_edit', 'edit_shop_config'], false);
    $db = DbhCompany::begin();

    $ids = array_values(array_filter(array_map('intval', (array)($data['ids'] ?? [])), fn($id) => $id > 0));

    if (shopPublishStatus($db)['running']) {
        resultInfo(true, '', ['started' => false, 'running' => true]);
        return;
    }

    $start = shopPublishStartBackground($db, $ids);
    if ('' !== $start['fehler']) {
        resultInfo(false, 'SHOP_PUBLISH_START_FAILED', null, $start['fehler']);
        return;
    }

    resultInfo(true, '', ['started' => true, 'running' => true]);
}

/**
 * Wiederholt fehlgeschlagene Aufträge
 *
 * Öffnet die gewählten Aufträge wieder (Ergebnis und Lauf geleert, Zeitpunkt
 * neu) und führt genau sie sofort aus, wie „Jetzt ausführen“. Mit run=false
 * werden sie nur wieder geöffnet — dann nimmt sie der nächste Lauf des Cron mit. Erledigte oder
 * offene unter den gewählten bleiben unberührt. Steht derselbe Auftrag schon
 * offen in der Warteschlange (gleicher Kanal, gleiche Art, gleicher Artikel,
 * gleicher Parameter), wird statt des alten der offene ausgeführt — sonst
 * liefe er doppelt.
 *
 * Arbeitet gerade ein Lauf, sind die Aufträge wieder offen, und der laufende
 * oder der nächste Lauf nimmt sie mit.
 *
 * @param array $data['ids'] Auftragsnummern
 * @param bool $data['run'] sofort ausführen (Vorgabe); false = nur wieder öffnen
 * @return void retried (wieder geöffnet), started, running
 * @testdata {"ids": [1], "run": true}
 */
function retryShopPublishJobs($data) {
    permit(['shop_part_edit', 'edit_shop_config'], false);
    $db = DbhCompany::begin();

    $ids = array_values(array_filter(array_map('intval', (array)($data['ids'] ?? [])), fn($id) => $id > 0));
    if (!$ids) {
        resultInfo(false, 'VALIDATION_ERROR', null, 'Keine Aufträge gewählt');
        return;
    }

    // Eine Anweisung: wieder öffnen, was gescheitert ist und keinen offenen
    // Zwilling hat; die Zwillinge selbst mit ausführen
    $zeilen = $db->getAll(
        "WITH gewaehlt AS (
             SELECT b.* FROM batchjob_hugoshop b
              WHERE b.id = ANY(string_to_array(:ids, ',')::int[])
                AND b.result LIKE 'Fehler%'
         ), zwilling AS (
             SELECT g.id AS alt, o.id AS offen
               FROM gewaehlt g
               JOIN batchjob_hugoshop o ON o.result IS NULL
                                       AND o.function = g.function
                                       AND o.partnumber = g.partnumber
                                       AND o.param IS NOT DISTINCT FROM g.param
                                       AND o.channel_id IS NOT DISTINCT FROM g.channel_id
         ), geoeffnet AS (
             UPDATE batchjob_hugoshop b
                SET result = NULL, run_id = NULL, itime = now()
               FROM gewaehlt g
              WHERE b.id = g.id
                AND NOT EXISTS (SELECT 1 FROM zwilling z WHERE z.alt = g.id)
             RETURNING b.id
         )
         SELECT id FROM geoeffnet
         UNION
         SELECT offen FROM zwilling",
        [':ids' => implode(',', $ids)]
    ) ?: [];
    $wieder = array_map(fn($z) => (int)$z['id'], $zeilen);

    if (!$wieder) {
        resultInfo(false, 'NO_FAILED_JOBS', null, 'Unter den gewählten Aufträgen ist keiner fehlgeschlagen');
        return;
    }

    // Nur wieder öffnen: der Cron nimmt sie mit
    if (false === ($data['run'] ?? true) || in_array($data['run'] ?? true, ['0', 0, 'false'], true)) {
        resultInfo(true, '', ['retried' => count($wieder), 'started' => false, 'running' => false]);
        return;
    }

    if (shopPublishStatus($db)['running']) {
        resultInfo(true, '', ['retried' => count($wieder), 'started' => false, 'running' => true]);
        return;
    }

    $start = shopPublishStartBackground($db, $wieder);
    if ('' !== $start['fehler']) {
        resultInfo(false, 'SHOP_PUBLISH_START_FAILED', null, $start['fehler']);
        return;
    }

    resultInfo(true, '', ['retried' => count($wieder), 'started' => true, 'running' => true]);
}

/**
 * Installiert die Shop-Benutzerschnittstelle in der Webseite
 *
 * Übernimmt aus dem Panel, was sonst tools/shop-publish.php im Cron erledigt:
 * das Paket des Vorlagensatzes (Widget-Bündel, Shortcodes, Einstiegspunkte,
 * config.json) nach oserp-portal/ der Bereitstellung spiegeln, an HugoCMS
 * übertragen und die Webseite dort bauen lassen. Gebaut wird auch, wenn das
 * Paket schon aktuell war (SHOP_KIT_INSTALL).
 *
 * Dazu wird ein Auftrag sync_kit angelegt und allein ausgeführt. Ist schon
 * einer offen, wird er dafür übernommen: shop_queue_job legt keinen zweiten
 * an. Arbeitet gerade ein Lauf, wird nichts gestartet — der Auftrag bleibt
 * offen und wird beim nächsten Lauf erledigt. Mit start = false wird nur der
 * Auftrag angelegt; der Cron erledigt ihn beim nächsten Lauf.
 *
 * @param array $data['channel_id'] HugoShop, leer = alle eingeschalteten
 * @param array $data['channel_ids'] Auswahl mehrerer HugoShops (optional)
 * @param bool $data['start'] sofort ausführen (Vorgabe) oder nur planen
 * @return void job_id, job_ids, started, running, queued
 * @testdata {"start": false}
 */
function installPortalUi($data) {
    permit(['edit_shop_config'], false);
    $db = DbhCompany::begin();

    $ids = [];
    foreach (shopHugoshopsOfRequest($db, $data) as $kanal) {
        $id = shopQueueJob($db, 'sync_kit', '', SHOP_KIT_INSTALL, $kanal);
        if (0 === $id) {
            $offen = $db->getOne(
                "UPDATE batchjob_hugoshop b SET param = :param
                  WHERE b.channel_id = CAST(:kanal AS integer)
                    AND b.function = 'sync_kit'
                    AND b.partnumber = ''
                    AND b.result IS NULL
              RETURNING b.id",
                [':param' => SHOP_KIT_INSTALL, ':kanal' => $kanal]
            );
            $id = (int)($offen['id'] ?? 0);
        }
        if ($id > 0) {
            $ids[] = $id;
        }
    }
    if (!$ids) {
        resultInfo(false, 'SHOP_PUBLISH_START_FAILED', null, 'Der Auftrag ließ sich nicht anlegen.');
        return;
    }

    // Nur planen: der Auftrag bleibt offen für den nächsten Lauf (Cron)
    if (false === filter_var($data['start'] ?? true, FILTER_VALIDATE_BOOLEAN, FILTER_NULL_ON_FAILURE)) {
        resultInfo(true, '', ['job_id' => $ids[0], 'job_ids' => $ids, 'started' => false, 'running' => false, 'queued' => true]);
        return;
    }

    if (shopPublishStatus($db)['running']) {
        resultInfo(true, '', ['job_id' => $ids[0], 'job_ids' => $ids, 'started' => false, 'running' => true]);
        return;
    }

    $start = shopPublishStartBackground($db, $ids);
    if ('' !== $start['fehler']) {
        resultInfo(false, 'SHOP_PUBLISH_START_FAILED', null, $start['fehler']);
        return;
    }

    resultInfo(true, '', ['job_id' => $ids[0], 'job_ids' => $ids, 'started' => true, 'running' => true]);
}

/**
 * Lässt HugoCMS die Hugo-Konfiguration der Shop-Webseite ergänzen
 *
 * Wie applyWebsiteSiteConfig des Kundenportals, für die Webseite eines
 * HugoShops: alle behebbaren Befunde der Konfigurationsprüfung (Mounts des
 * Pakets, Taxonomie und Adressen der Kategorien) gehen als benannte
 * Korrekturen an HugoCMS (portalSiteConfigApply). Danach prüft die
 * Oberfläche erneut (testShopHugoCms).
 *
 * @param string $data['url'] Adresse aus dem Formular (optional)
 * @param string $data['key'] Schlüssel aus dem Formular (optional)
 * @param array $data['channel_id'] HugoShop, leer = Standard-HugoShop
 * @return void applied (Zahl der Korrekturen), changed, file, backup
 * @testdata {}
 */
function applyShopSiteConfig($data) {
    permit(['edit_shop_config'], false);
    $db = DbhCompany::begin();
    $kanal = shopHugoshopOfRequest($db, $data);

    portalExtensionsLoad($db);
    $website = shopWebsiteOfChannel($db, $kanal);
    if ($website <= 0) {
        resultInfo(false, 'SHOP_HUGOCMS_FAILED', null, 'Dem Kanal ist keine Webseite zugeordnet');
        return;
    }
    $ergebnis = portalSiteConfigApply($db, $website, [
        'url' => (string)($data['url'] ?? ''),
        'key' => (string)($data['key'] ?? ''),
    ]);
    if (!$ergebnis['ok']) {
        resultInfo(false, 'SHOP_HUGOCMS_FAILED', null, $ergebnis['fehler']);
        return;
    }
    resultInfo(true, '', ['applied' => $ergebnis['applied']] + (array)$ergebnis['data']);
}

/**
 * Prüft die Verbindung zu HugoCMS
 *
 * Fragt dort den Baustand der Webseite ab. Gelingt das, stimmen Adresse,
 * Schlüssel und Zuordnung zur Webseite; die Antwort zeigt zugleich, ob HugoCMS
 * bauen kann und wie der letzte Lauf ausging.
 *
 * Adresse und Schlüssel dürfen aus dem Formular kommen: Die Firmenkonfiguration
 * speichert verzögert, und ein Test direkt nach der Eingabe prüfte sonst noch
 * die alten Werte. Leere Angaben fallen auf das Gespeicherte zurück — das
 * Schlüsselfeld ist nach dem Laden immer leer.
 *
 * Die Antwort trägt auch die Freigaben (grants), die ein Administrator in
 * HugoCMS festgelegt hat (dev/shop-hugocms-verzeichnisse.md) — die Kanalkarte
 * zeigt sie nur an — und wo der Vorlagensatz die Kategorieübersicht erwartet.
 *
 * Dazu die Konfigurationsprüfung der Webseite (site_checks, seit 2026-10-30):
 * Befunde aus portalSiteChecks() — Mounts des Pakets, Hugos Warnungen,
 * Taxonomie und Adressen der Kategorien (shopSiteChecks). null mit
 * site_checks_error, wenn HugoCMS die Konfiguration nicht liefert;
 * site_checks_outdated, wenn es den Befehl noch nicht kennt.
 *
 * @param string $data['url'] Adresse aus dem Formular (optional)
 * @param string $data['key'] Schlüssel aus dem Formular (optional)
 * @param string $data['template_set'] Vorlagensatz aus dem Formular (optional)
 * @param array $data['channel_id'] HugoShop, leer = Standard-HugoShop
 * @return void
 * @testdata {}
 */
function testShopHugoCms($data) {
    permit(['edit_shop_config'], false);
    $db = DbhCompany::begin();
    $kanal = shopHugoshopOfRequest($db, $data);

    $antwort = shopHugoCmsCall($db, $kanal, 'shopbuildstatus', 'GET', 20, [
        'url' => (string)($data['url'] ?? ''),
        'key' => (string)($data['key'] ?? ''),
    ]);
    if (!$antwort['ok']) {
        resultInfo(false, 'SHOP_HUGOCMS_FAILED', null, $antwort['fehler']);
        return;
    }

    // Erwartet der Vorlagensatz die Kategorieübersicht anderswo, als HugoCMS
    // sie freigibt, finden seine Vorlagen sie nicht
    $satz = trim((string)($data['template_set'] ?? ''));
    try {
        $vorlage = shopCategoryGroupsTemplatePath($db, $kanal, '' !== $satz ? $satz : null);
    } catch (ApiError $e) {
        $vorlage = '';
    }

    // Konfigurationsprüfung der Webseite (lib/sitecheck.php des Portals und
    // des Shops): passt die Hugo-Konfiguration zu Paket und Kanalkarte? Die
    // Haken der Erweiterungen müssen dafür geladen sein
    portalExtensionsLoad($db);
    $website = shopWebsiteOfChannel($db, $kanal);
    $konfiguration = $website > 0
        ? portalSiteConfigFetch($db, $website, ['url' => (string)($data['url'] ?? ''), 'key' => (string)($data['key'] ?? '')])
        : ['ok' => false, 'fehler' => 'Dem Kanal ist keine Webseite zugeordnet', 'veraltet' => false, 'data' => null];

    // Für die Meldung zu den signierten PHP-Dateien: hat diese Installation
    // einen Signaturschlüssel? (dev/shop-php-signatur.md)
    resultInfo(true, '', (array)$antwort['data'] + [
        'oserp_signing_key'        => shopSigningPublicKey(),
        'grants_error'             => shopHugoCmsGrantsFrom($antwort)['fehler'],
        'template_category_groups' => $vorlage,
        'site_checks'              => $konfiguration['ok'] ? portalSiteChecks($db, $website, (array)$konfiguration['data'], $antwort) : null,
        'site_checks_error'        => $konfiguration['ok'] ? '' : $konfiguration['fehler'],
        'site_checks_outdated'     => (bool)$konfiguration['veraltet'],
        'site_apply'               => portalSiteApplyState($konfiguration['ok'] ? (array)$konfiguration['data'] : []),
    ]);
}

/**
 * Prüft „Adresse des Shop-Zugangs von OpensourceERP“ (backend_url)
 *
 * Drei Schritte, jeder mit eigenem Ergebnis:
 *  1. plausibel — gesetzt, http(s), nicht die Adresse von HugoCMS
 *  2. direkt — Aufruf der Adresse von diesem Server mit dem Shop-Schlüssel
 *     des Kanals (shopPing): antwortet der Shop-Zugang von OpensourceERP, und
 *     gehört der Schlüssel zu diesem Kanal?
 *  3. über die Webseite — <Basisadresse>/portal-api/, also Weiterleiter,
 *     oserp-portal/config.json und Shop-Zugang zusammen, wie der Browser
 *
 * Adressen und Schlüssel dürfen aus dem Formular kommen (noch nicht
 * gespeichert); leer heißt: der gespeicherte Wert gilt. Schritt 3 prüft, was
 * auf der Webseite liegt — eine geänderte Adresse kommt erst mit dem
 * nächsten Lauf dorthin.
 *
 * @param int $data['channel_id'] HugoShop
 * @param string $data['backend_url'] Adresse aus dem Formular (optional)
 * @param string $data['base_url'] Basisadresse der Webseite aus dem Formular (optional)
 * @param string $data['hugocms_url'] Adresse von HugoCMS aus dem Formular (optional)
 * @param string $data['key'] Shop-Schlüssel aus dem Formular (optional)
 * @return void schritte: Liste aus schritt (plausibel, direkt, webseite), art
 *              (success, warning, error, info), code, params
 * @testdata {"channel_id": 1}
 */
function testShopBackendUrl($data) {
    permit(['edit_shop_config'], false);
    $db = DbhCompany::begin();

    $kanal = shopHugoshopOfRequest($db, $data);
    // Adressen und Schlüssel stehen an der Webseite des Kanals
    $wert = fn(string $feld) => '' !== trim((string)($data[$feld] ?? ''))
        ? trim((string)$data[$feld]) : trim(shopSiteValue($db, $kanal, $feld));
    $adresse = $wert('backend_url');
    $basis = rtrim($wert('base_url'), '/');
    $hugocms = rtrim($wert('hugocms_url'), '/');
    $schluessel = '' !== trim((string)($data['key'] ?? '')) ? trim((string)$data['key'])
        : shopSiteValue($db, $kanal, 'public_key');

    $schritte = [];
    $melden = function (string $schritt, string $art, string $code, array $params = []) use (&$schritte) {
        $schritte[] = ['schritt' => $schritt, 'art' => $art, 'code' => $code, 'params' => $params];
    };
    // Ergebnis von shopShopApiClassify als Meldung
    // url: die aufgerufene Adresse — die Meldung nennt sie vollständig
    $bewerten = function (string $schritt, array $ziel, string $url = '') use ($melden) {
        $art = match ($ziel['code']) {
            'OK' => 'success',
            'OK_OLD' => 'warning',
            default => 'error',
        };
        $melden($schritt, $art, $ziel['code'], [
            'name' => $ziel['name'], 'status' => (string)$ziel['status'], 'error' => (string)$ziel['fehler'], 'url' => $url,
        ]);
    };

    // 1. plausibel
    $plausibel = true;
    if ('' === $adresse) {
        $melden('plausibel', 'error', 'EMPTY');
        $plausibel = false;
    } elseif (!preg_match('~^https?://[^/\s]+~i', $adresse)) {
        $melden('plausibel', 'error', 'INVALID', ['url' => $adresse]);
        $plausibel = false;
    } elseif (('' !== $hugocms && rtrim($adresse, '/') === $hugocms) || str_contains($adresse, '/cms-api')) {
        $melden('plausibel', 'error', 'IS_HUGOCMS', ['url' => $adresse]);
        $plausibel = false;
    } elseif ('' !== $basis && strtolower(rtrim($adresse, '/')) === strtolower($basis).'/portal-api') {
        // Der Weiterleiter der Webseite selbst: er reicht an genau diese
        // Adresse weiter und setzt seinen eigenen Schlüssel ein — der Schritt
        // „direkt“ prüfte dann den zuletzt übertragenen Schlüssel, nicht den
        // aus dem Formular. Wie portalBackendUrlCheck (portal/lib/hugocms.php);
        // nur die eigene Basisadresse, ein Webserver darf den Zugang von
        // OpensourceERP unter /portal-api/ ausliefern.
        $melden('plausibel', 'error', 'IS_PROXY', ['url' => $adresse]);
        $plausibel = false;
    } else {
        $melden('plausibel', 'success', 'PLAUSIBLE', ['url' => $adresse]);
    }

    // 2. direkt von diesem Server
    if (!$plausibel) {
        $melden('direkt', 'info', 'SKIPPED');
    } elseif ('' === $schluessel) {
        $melden('direkt', 'error', 'NO_KEY');
    } else {
        $bewerten('direkt', shopShopApiClassify(
            shopWebsiteProbe(rtrim($adresse, '/').'/', ['action' => 'shopPing'], ['X-Portal-Key: '.$schluessel]),
            $kanal
        ), rtrim($adresse, '/').'/');
    }

    // 3. über die Webseite
    if ('' === $basis) {
        $melden('webseite', 'info', 'NO_BASE');
    } else {
        $bewerten('webseite', shopShopApiClassify(
            shopWebsiteProbe($basis.'/portal-api/', ['action' => 'shopPing']),
            $kanal
        ), $basis.'/portal-api/');
    }

    resultInfo(true, '', ['schritte' => $schritte]);
}

/**
 * Öffentlicher Signaturschlüssel dieser Installation (dev/shop-php-signatur.md)
 *
 * Zum Eintragen in HugoCMS: erst damit nimmt HugoCMS Weiterleiter und
 * 404-Seite signiert an. Kein Geheimnis — der private Schlüssel verlässt den
 * Server nicht. Leer, solange keiner erzeugt ist
 * (php tools/shop-signing-key.php --create).
 *
 * @return void public_key
 * @testdata {}
 */
function getShopSigningKey($data) {
    permit(['edit_shop_config'], false);

    resultInfo(true, '', ['public_key' => shopSigningPublicKey()]);
}

/**
 * Stand der Veröffentlichung
 *
 * Ob ein Lauf arbeitet, die Meldungen des laufenden oder letzten Laufs, seine
 * Bilanz — gleich, ob ihn der Cron oder das Panel gestartet hat. Die
 * Oberfläche fragt das während eines Laufs regelmäßig ab.
 *
 * @return void
 * @testdata {}
 */
function getShopPublishStatus($data) {
    permit(['shop_order', 'shop_part_edit', 'edit_shop_config'], false);
    $db = DbhCompany::begin();

    resultInfo(true, '', shopPublishStatus($db));
}

/**
 * Löscht ausgewählte Aufträge
 *
 * Gedacht für fehlgeschlagene Aufträge: der Benutzer liest den Fehler und
 * nimmt die Zeile dann aus der Liste. Offene lassen sich ebenso löschen, wenn
 * sie niemand mehr ausgeführt haben will.
 *
 * Mit failed=true werden alle fehlgeschlagenen Aufträge gelöscht, über alle
 * Seiten der Liste — der Sammelknopf „Fehlgeschlagene löschen“.
 *
 * @param array $data['ids'] Auftragsnummern
 * @param bool $data['failed'] true = alle fehlgeschlagenen Aufträge löschen (optional)
 * @return void removed (Zahl der gelöschten Aufträge)
 * @testdata {"ids": [], "failed": false}
 */
function deleteShopPublishJobs($data) {
    permit(['shop_part_edit', 'edit_shop_config'], false);
    $db = DbhCompany::begin();

    resultInfo(true, '', ['removed' => shopDeleteJobs(
        $db,
        (array)($data['ids'] ?? []),
        filter_var($data['failed'] ?? false, FILTER_VALIDATE_BOOLEAN)
    )]);
}

/**
 * Räumt erledigte Aufträge aus der Warteschlange
 *
 * Löscht die erfolgreich ausgeführten, damit die Tabelle nicht vollläuft.
 * Fehlgeschlagene und offene bleiben stehen. Regelmäßig tut das auch der
 * Läufer, dort nach der eingestellten Aufbewahrungsfrist
 * (shop_job_retention_days); dieser Knopf räumt sofort und ohne Frist.
 *
 * @return void
 * @testdata {}
 */
function cleanupShopPublishJobs($data) {
    permit(['shop_part_edit', 'edit_shop_config'], false);
    $db = DbhCompany::begin();

    resultInfo(true, '', ['removed' => shopCleanupJobs($db)]);
}

/**
 * Aufträge der Veröffentlichung, seitenweise
 *
 * Offene zuerst, darunter die erledigten, jeweils die jüngsten oben. Nur
 * Auftragsarten der Kanalmodule (shopChannelJobPairs), mit Kanal.
 *
 * counts zählt über alle Seiten und unabhängig vom Filter: open, failed
 * (Ergebnis beginnt mit „Fehler“), done (alle übrigen erledigten) und ok —
 * das, was „Aufräumen“ löscht (shopCleanupJobs). total ist die Zahl der
 * Aufträge im gewählten Filter. Liegt die verlangte Seite hinter der letzten
 * (nach Löschen oder Aufräumen), kommt die letzte; page nennt sie.
 *
 * Offene Aufträge eines HugoShops, dem etwas zum Veröffentlichen fehlt,
 * tragen in suspended die Gründe (shopChannelPublishBlockers) — der Läufer
 * setzt sie aus, bis die Einrichtung stimmt.
 *
 * @param int $data['page'] Seite, ab 1 (optional)
 * @param int $data['per_page'] Aufträge je Seite, 1 bis 200, Vorgabe 25 (optional)
 * @param string $data['state'] nur Aufträge in diesem Zustand: open, done, failed oder todo (offen und fehlgeschlagen); leer = alle (optional)
 * @param string $data['function'] nur diese Auftragsart, etwa publish_all; leer = alle (optional)
 * @return void jobs, total, page, per_page, counts (open, done, failed, ok)
 * @testdata {"page": 1, "per_page": 25, "state": "", "function": ""}
 */
function getShopPublishJobs($data) {
    permit(['shop_order', 'shop_part_edit', 'edit_shop_config'], false);
    $db = DbhCompany::begin();

    $jeSeite = min(200, max(1, intval($data['per_page'] ?? 25)));
    $seite = max(1, intval($data['page'] ?? 1));
    $zustand = in_array($data['state'] ?? '', ['open', 'done', 'failed', 'todo'], true) ? $data['state'] : '';
    $art = preg_match('/^[a-z_]+$/', (string)($data['function'] ?? '')) ? (string)$data['function'] : '';

    $zeile = $db->getOne(
        "WITH eigene AS (
             SELECT b.id, b.itime, b.function, b.partnumber, b.param, b.result, b.run_id,
                    c.type AS channel, b.channel_id, c.name AS channel_name,
                    CASE WHEN b.result IS NULL THEN 'open'
                         WHEN b.result LIKE 'Fehler%' THEN 'failed'
                         ELSE 'done' END AS state
               FROM batchjob_hugoshop b
               JOIN sales_channel_shop c ON c.id = b.channel_id
              WHERE (c.type || ':' || b.function) = ANY(string_to_array(:paare, ','))
         ), zahlen AS (
             SELECT count(*) FILTER (WHERE state = 'open') AS open,
                    count(*) FILTER (WHERE state = 'done') AS done,
                    count(*) FILTER (WHERE state = 'failed') AS failed,
                    count(*) FILTER (WHERE result LIKE 'ok%') AS ok,
                    count(*) FILTER (WHERE (CAST(:state AS text) = '' OR state = CAST(:state_is AS text)
                                            OR (CAST(:state_todo AS text) = 'todo' AND state <> 'done'))
                                       AND (CAST(:art AS text) = '' OR function = CAST(:art_is AS text))) AS total
               FROM eigene
         ), blatt AS (
             -- Hinter der letzten Seite gilt die letzte
             SELECT LEAST(CAST(:page AS integer),
                          GREATEST(1, CEIL(total / CAST(:per_page AS numeric))::integer)) AS page
               FROM zahlen
         ), seite AS (
             SELECT e.*, (e.state = 'open') AS open,
                    -- Für den Verweis auf den Artikel. Die Artikelnummer ist in
                    -- parts nicht eindeutig erzwungen: der aktive vor dem
                    -- veralteten, sonst der älteste.
                    (SELECT p.id FROM parts p
                      WHERE e.partnumber <> '' AND p.partnumber = e.partnumber
                      ORDER BY COALESCE(p.obsolete, false), p.id
                      LIMIT 1) AS parts_id
               FROM eigene e
              WHERE (CAST(:state_seite AS text) = '' OR e.state = CAST(:state_seite_is AS text)
                     OR (CAST(:state_seite_todo AS text) = 'todo' AND e.state <> 'done'))
                AND (CAST(:art_seite AS text) = '' OR e.function = CAST(:art_seite_is AS text))
              ORDER BY (e.state = 'open') DESC, e.id DESC
              LIMIT CAST(:per_page_limit AS integer)
             OFFSET ((SELECT page FROM blatt) - 1) * CAST(:per_page_offset AS integer)
         )
         SELECT json_build_object(
                    'jobs',     (SELECT COALESCE(json_agg(s ORDER BY s.open DESC, s.id DESC), '[]'::json) FROM seite s),
                    'total',    z.total,
                    'page',     (SELECT page FROM blatt),
                    'per_page', CAST(:per_page_out AS integer),
                    'counts',   json_build_object('open', z.open, 'done', z.done, 'failed', z.failed, 'ok', z.ok)
                ) AS result
           FROM zahlen z",
        [
            ':paare'           => shopChannelJobPairs(),
            ':state'           => $zustand,
            ':state_is'        => $zustand,
            ':state_todo'      => $zustand,
            ':state_seite'     => $zustand,
            ':state_seite_is'  => $zustand,
            ':state_seite_todo' => $zustand,
            ':art'             => $art,
            ':art_is'          => $art,
            ':art_seite'       => $art,
            ':art_seite_is'    => $art,
            ':page'            => $seite,
            ':per_page'        => $jeSeite,
            ':per_page_limit'  => $jeSeite,
            ':per_page_offset' => $jeSeite,
            ':per_page_out'    => $jeSeite,
        ]
    );
    $liste = json_decode($zeile['result'] ?? '{}', true) ?: [];
    $liste['jobs'] ??= [];

    // Ausgesetzt: je HugoShop mit offenen Aufträgen einmal prüfen
    $sperren = [];
    foreach ($liste['jobs'] as &$auftrag) {
        $auftrag['suspended'] = [];
        // Abgeschaltete HugoShops nicht: deren Aufträge erledigt der nächste
        // Lauf ohne Zugang als übersprungen (shopRunJobs)
        if ($auftrag['open'] && 'hugoshop' === $auftrag['channel']) {
            $kanal = (int)$auftrag['channel_id'];
            $sperren[$kanal] ??= shopChannelHugoshopActive($db, $kanal) ? shopChannelPublishBlockers($db, $kanal) : [];
            $auftrag['suspended'] = $sperren[$kanal];
        }
    }
    unset($auftrag);

    resultInfo(true, '', $liste);
}

/**
 * Ausgabe des Laufs, in dem ein Auftrag erledigt wurde
 *
 * Solange der Auftrag besteht; mit dem letzten Auftrag eines Laufs geht auch
 * seine Ausgabe (Trigger auf batchjob_hugoshop).
 *
 * @param int $data['id'] Auftragsnummer
 * @return void
 * @testdata {"id": 1}
 */
function getShopPublishRunOutput($data) {
    permit(['shop_order', 'shop_part_edit', 'edit_shop_config'], false);
    $db = DbhCompany::begin();

    $lauf = $db->getOne(
        "SELECT r.id, r.itime, r.finished, r.output
           FROM batchjob_hugoshop b
           JOIN batchjob_run_hugoshop r ON r.id = b.run_id
          WHERE b.id = :id",
        [':id' => (int)($data['id'] ?? 0)]
    );
    if (!$lauf) {
        resultInfo(false, 'SHOP_RUN_OUTPUT_MISSING', null, 'Zu diesem Auftrag ist keine Ausgabe gespeichert.');
        return;
    }

    resultInfo(true, '', $lauf);
}
