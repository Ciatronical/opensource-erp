<?php
// backend/api/shop/public/actions.php
//
// Die Aktionen, die der Shop dem öffentlichen Zugang des Kundenportals
// hinzufügt (backend/api/portal/public/bootstrap.php lädt diese Datei, wenn
// die Erweiterung aktiv ist). Jede ist dünn: Parameter lesen, Fachfunktion
// rufen, Antwort formatieren. Die Fachlogik steht unter ../lib/ und kennt
// weder Cookie noch Zugang.
//
// Sitzung, Konto, Rechnungen, Kontakt und Freischaltung liefert der Kern
// (backend/api/portal/public/actions.php); hier stehen Warenkorb, Kasse,
// Suche, Bestellung, Zahlung, Auswertung, Widerruf und Weiterleitung.
//
// SIGNATUR
//   ($db, $uuid, $daten, $website)
// Die Webseite der Anfrage bestimmt der Schlüssel; den HugoShop dazu holt
// sich jede Aktion mit shopChannelOfWebsite(). Aktionen ohne Kanal lassen
// den vierten Parameter weg.
//
// Kein @testdata: der API-Tester ruft Aktionen mit einem einzigen
// $data-Parameter und ohne Schlüssel, er kann sie nicht erreichen. Geprüft
// werden sie über die Fachschicht.

// Fachschicht und Haken (lib/shop.php über lib/portal_hooks.php)
require_once __DIR__.'/../lib/portal_hooks.php';

/**
 * Warenkorb und Kunde der laufenden Sitzung
 *
 * @return array{0: string, 1: int|null} Warenkorb-Kennung und Kunde
 */
function shopCartAndCustomer($db, string $uuid): array {
    $context = portalContextRequire($db, $uuid);
    if (empty($context['cart_uuid'])) {
        throw new ApiError("CART_NOT_FOUND", 'Zu dieser Sitzung gibt es keinen Warenkorb');
    }
    $customerId = empty($context['customer_id']) ? null : (int)$context['customer_id'];
    return [$context['cart_uuid'], $customerId];
}

// ============================================================================
// VERBINDUNGSTEST
// ============================================================================

/**
 * Antwortet mit dem Kanal, der zur Webseite des Schlüssels gehört
 *
 * Für den Verbindungstest der Kanalkarte (testShopBackendUrl): daran erkennt
 * OpensourceERP, dass die Adresse der Webseite zu seinem Zugang führt und die
 * Webseite einen HugoShop hat. Legt keine Sitzung an.
 */
function shopPing($db, string $uuid, array $daten, int $website) {
    $kanal = shopChannelOfWebsite($db, $website);
    resultInfo(true, '', [
        'service'      => 'oserp-shop',
        'website_id'   => $website,
        'channel_id'   => $kanal,
        'channel_name' => shopChannelValue($db, $kanal, 'name'),
    ]);
}

// ============================================================================
// WARENKORB
// ============================================================================

/** Inhalt des Warenkorbs */
function getCart($db, string $uuid, array $daten) {
    $context = portalContextRequire($db, $uuid);
    $customerId = empty($context['customer_id']) ? null : (int)$context['customer_id'];

    // Ohne Warenkorb ist die Antwort der leere Warenkorb, kein Fehler: die
    // Seite /warenkorb/ wird auch von Besuchern geöffnet, die nichts
    // hineingelegt haben.
    if (empty($context['cart_uuid'])) {
        resultInfo(true, '', ['positions' => [], 'totalSum' => 0.0, 'nettoTotalSum' => 0.0, 'customer' => null !== $customerId]);
        return;
    }

    // Versand nach der Lieferadresse, die die Kasse gerade gewählt hat
    // (adresses.shipping wie bei invoicing); ohne Angabe die
    // Standard-Lieferadresse des Kontos (dev/shop-versand.md, Schritt 6).
    $adressen = portalVar($daten, 'adresses', null);
    $land = is_array($adressen) && isset($adressen['shipping'])
        ? shopShippingCountry($db, $customerId, shopDeliveryAddress($adressen['shipping']))
        : null;
    // Nennt die Adresse (noch) kein Land — ein Gast hat das Formular erst
    // begonnen —, gilt das im Warenkorb gewählte Lieferland, nicht stillschweigend
    // das Land des Mandanten (cartShippingCountry, 2026-11-13)
    if ('' === $land) {
        $land = null;
    }

    // customer: Kunde (Konto oder Gast) in der Sitzung. Den PayPal-Knopf zeigt
    // der Warenkorb seit PayPal Express auch ohne (beginPayment).
    resultInfo(true, '', ['customer' => null !== $customerId] + cartRead($db, $context['cart_uuid'], $customerId, true, $land));
}

/** Legt einen Artikel in den Warenkorb */
function inCart($db, string $uuid, array $daten) {
    resultInfo(true, '', cartAdd(
        $db, $uuid, portalVarInt($daten, 'product'), portalVarInt($daten, 'quantity', 1)
    ));
}

/** Entfernt eine Position */
function deleteCartPos($db, string $uuid, array $daten) {
    [$cartUuid, $customerId] = shopCartAndCustomer($db, $uuid);
    resultInfo(true, '', cartRemovePos($db, $cartUuid, $customerId, portalVarInt($daten, 'pos')));
}

/** Setzt die Menge einer Position */
function changeQuantity($db, string $uuid, array $daten) {
    [$cartUuid, $customerId] = shopCartAndCustomer($db, $uuid);
    resultInfo(true, '', cartSetQuantity(
        $db, $cartUuid, $customerId, portalVarInt($daten, 'pos'), portalVarInt($daten, 'quantity')
    ));
}

/** Anschriften für die Kasse */
function billingAndShipping($db, string $uuid, array $daten) {
    resultInfo(true, '', checkoutAddresses($db, $uuid, portalVarLang($daten)));
}

// ============================================================================
// SUCHE
// ============================================================================

/** Sofortsuche während der Eingabe */
function fastSearch($db, string $uuid, array $daten, int $website) {
    resultInfo(true, '', shopSearch($db, shopChannelOfWebsite($db, $website), (string)portalVar($daten, 'terms', ''), 5, 0));
}

/** Weitere Treffer zur laufenden Suche */
function moreSearchResults($db, string $uuid, array $daten, int $website) {
    resultInfo(true, '', shopSearch($db, shopChannelOfWebsite($db, $website), (string)portalVar($daten, 'terms', ''), 11, 0));
}

/** Vollständige Trefferliste */
function fullSearch($db, string $uuid, array $daten, int $website) {
    resultInfo(true, '', shopSearch($db, shopChannelOfWebsite($db, $website), (string)portalVar($daten, 'terms', ''), 30, 11));
}

/**
 * Werkzeugsuche: Spezialwerkzeuge zum Fahrzeug des Besuchers (HSN/TSN oder FIN)
 *
 * Verleih und Verkauf — lib/special_tools.php
 */
function findSpecialTools($db, string $uuid, array $daten, int $website) {
    resultInfo(true, '', shopFindSpecialTools($db, shopChannelOfWebsite($db, $website), [
        'hsn'         => (string)portalVar($daten, 'hsn', ''),
        'tsn'         => (string)portalVar($daten, 'tsn', ''),
        'fin'         => (string)portalVar($daten, 'fin', ''),
        'engine_code' => (string)portalVar($daten, 'engine_code', ''),
        'year'        => portalVarInt($daten, 'year', 0),
    ]));
}

// ============================================================================
// BESTELLUNG UND RECHNUNG
// ============================================================================

/** Kasse: Warenkorb mit Versandkosten */
function checkout($db, string $uuid, array $daten) {
    getCart($db, $uuid, $daten);
}

/**
 * Kasse: Versandart wählen (dev/shop-versand.md, Versandwahl 2026-10-30)
 *
 * shipping_method = Versandart, 0 = wieder die Vorauswahl. Antwort wie
 * checkout: der Warenkorb mit der neuen Berechnung und der Optionsliste —
 * die Kasse zeigt danach, was gilt (passt die Wahl nicht, die Vorauswahl).
 */
function chooseShipping($db, string $uuid, array $daten) {
    $context = portalContextRequire($db, $uuid);
    if (empty($context['cart_uuid'])) {
        throw new ApiError('CART_NOT_FOUND', 'Zu dieser Sitzung gibt es keinen Warenkorb');
    }
    cartChooseShipping($db, $context['cart_uuid'], portalVarInt($daten, 'shipping_method'));
    getCart($db, $uuid, $daten);
}

/**
 * Warenkorb und Kasse: Lieferland wählen (dev/shop-versand.md, 2026-11-13)
 *
 * country = ISO-Code des Lieferlands, leer = keine Wahl. Der Versand rechnet
 * damit, solange keine Lieferadresse vorliegt; die Antwort ist wie bei
 * checkout der neu gerechnete Warenkorb mit den Versandarten für dieses Land.
 */
function chooseShippingCountry($db, string $uuid, array $daten) {
    $context = portalContextRequire($db, $uuid);
    if (empty($context['cart_uuid'])) {
        throw new ApiError('CART_NOT_FOUND', 'Zu dieser Sitzung gibt es keinen Warenkorb');
    }
    cartChooseCountry($db, $context['cart_uuid'], trim((string)portalVar($daten, 'country', '')));
    getCart($db, $uuid, $daten);
}

/**
 * Wandelt den Warenkorb in eine Rechnung — Zahlung auf Rechnung
 *
 * Der Weg über PayPal läuft über beginPayment/endPayment.
 */
function invoicing($db, string $uuid, array $daten) {
    $adressen = portalVar($daten, 'adresses', []);
    // Gespeicherte Adresse (id), neue Felder oder die Rechnungsadresse —
    // vereinheitlicht in createShopInvoice (shopDeliveryAddress).
    $lieferadresse = is_array($adressen) ? ($adressen['shipping'] ?? []) : [];

    $rechnung = createShopInvoice($db, $uuid, is_array($lieferadresse) ? $lieferadresse : []);
    $versendet = shopSendInvoiceMail($db, (int)$rechnung['ar_id']);
    shopSendOrderMail($db, (int)$rechnung['ar_id']);

    resultInfo(true, '', [
        'ar_link'      => $rechnung['ar_link'],
        'invnumber'    => $rechnung['invnumber'],
        'email_status' => $versendet ? 'success' : 'error',
    ]);
}

/** Zusammenfassung zum Rechnungslink — auch für Gäste ohne Anmeldung */
function getInvoiceSummary($db, string $uuid, array $daten, int $website) {
    resultInfo(true, '', invoiceSummaryByLink($db, (string)portalVar($daten, 'ar_link', ''), $website));
}

// ============================================================================
// ZAHLUNG
// ============================================================================

/**
 * Adresse der Kasse mit einem Hinweis für <shop-checkout>
 *
 * @param string $kasse Adresse der Kasse, mit oder ohne #Anker
 * @param string $name 'payment' (Fehlercode) oder 'paypal' (Bestellung, deren Betrag zu bestätigen ist)
 * @param string $wert
 * @return string
 */
function shopCheckoutUrl(string $kasse, string $name, string $wert): string {
    $anker = '';
    $raute = strpos($kasse, '#');
    if (false !== $raute) {
        $anker = substr($kasse, $raute);
        $kasse = substr($kasse, 0, $raute);
    }
    if ('' === trim($kasse)) {
        $kasse = '/';
    }
    return $kasse.(false === strpos($kasse, '?') ? '?' : '&').$name.'='.rawurlencode($wert).$anker;
}

/**
 * Beginnt die Bezahlung und schickt den Kunden zu PayPal (Express)
 *
 * Der Aufrufer ist der Browser des Kunden (Link im Warenkorb oder in der
 * Kasse). Ein Kunde in der Sitzung ist nicht nötig: die Lieferadresse wählt
 * der Kunde bei PayPal, ein Besucher ohne Konto wird auf dem Rückweg als Gast
 * angelegt (paymentEnd). Scheitert der Einstieg, geht es mit dem Fehlercode
 * zur Kasse — eine JSON-Fehlermeldung brächte den Kunden nicht weiter.
 */
function beginPayment($db, string $uuid, array $daten) {
    $context = portalContextRequire($db, $uuid);
    $kasse   = (string)portalVar($daten, 'checkout', '') ?: (string)portalVar($daten, 'canceled', '');

    // Vorschlag für PayPal (dev/shop-versand.md, „PayPal Express“). Aus der
    // Kasse: shipto = gespeicherte Adresse, 0 = Rechnungsadresse; eine neue
    // Adresse legt die Kasse vorher an (newDeliveryAddress) und schickt deren
    // Id. Vom Knopf im Warenkorb ohne shipto: die Standard-Lieferadresse des
    // Kontos — mit ihr rechnet der Warenkorb auch.
    $shipto = portalVar($daten, 'shipto', null);
    if (null === $shipto || '' === $shipto) {
        $shipto = (int)($context['shipto_id'] ?? 0);
    }
    try {
        $bezahlt = paymentBegin(
            $db, $uuid,
            (string)portalVar($daten, 'bill', ''),
            (string)portalVar($daten, 'canceled', ''),
            shopDeliveryAddress(['shipto_id' => (int)$shipto]),
            $kasse
        );
    } catch (ApiError $e) {
        paymentLogError('beginPayment', $e);
        portalRedirect(shopCheckoutUrl($kasse, 'payment', (string)$e->getId()));
        return;
    }
    portalRedirect($bezahlt['approval_url']);
}

/**
 * Rückweg von PayPal: Kunde und Lieferadresse übernehmen, einziehen, Rechnung
 * anlegen, zur Rechnungsseite
 *
 * Kostet der Warenkorb für die bei PayPal gewählte Adresse etwas anderes als
 * freigegeben, geht es zur Kasse, die den neuen Betrag bestätigen lässt
 * (confirmPayment). Ebenso, wenn es zur E-Mail-Adresse des PayPal-Kontos ein
 * Kundenkonto gibt und niemand angemeldet ist: die Kasse fragt nach dem
 * Passwort oder lässt als Gast kaufen. Bei einem Fehler ebenfalls zur Kasse, mit dem Code.
 */
function endPayment($db, string $uuid, array $daten, int $website) {
    $kasse = (string)portalVar($daten, 'checkout', '') ?: (string)portalVar($daten, 'failed', '');
    $token = (string)portalVar($daten, 'token', '');
    try {
        $ergebnis = paymentEnd($db, shopChannelOfWebsite($db, $website), $token);
    } catch (ApiError $e) {
        paymentLogError('endPayment', $e);
        portalRedirect(shopCheckoutUrl($kasse, 'payment', (string)$e->getId()));
        return;
    }
    if ($ergebnis['confirm']) {
        portalRedirect(shopCheckoutUrl($kasse, 'paypal', $ergebnis['order_id']));
        return;
    }
    portalRedirect((string)portalVar($daten, 'page', '/').'?link='.$ergebnis['ar_link']
                   .('success' === $ergebnis['email_status'] ? '' : '&mail=error').'#focus');
}

/**
 * Kasse: Anschrift und Beträge einer bei PayPal freigegebenen Bestellung,
 * deren Betrag sich mit der Lieferadresse geändert hat
 */
function expressPayment($db, string $uuid, array $daten, int $website) {
    try {
        resultInfo(true, '', paymentExpressInfo(
            $db, shopChannelOfWebsite($db, $website), $uuid, (string)portalVar($daten, 'order', '')
        ));
    } catch (ApiError $e) {
        paymentLogError('expressPayment', $e);
        throw $e;
    }
}

/**
 * Kasse: der Kunde bestätigt die bei PayPal freigegebene Bestellung —
 * Betrag anpassen, einziehen, Rechnung
 *
 * Zwei Anlässe: Der Betrag hat sich mit der Lieferadresse geändert, oder zur
 * E-Mail-Adresse des PayPal-Kontos gibt es ein Kundenkonto. Im zweiten Fall
 * hat sich der Kunde vorher angemeldet (portalLogin), oder er kauft mit
 * guest = true als Gast.
 */
function confirmPayment($db, string $uuid, array $daten, int $website) {
    try {
        $ergebnis = paymentEnd(
            $db, shopChannelOfWebsite($db, $website), (string)portalVar($daten, 'order', ''), true, $uuid,
            true === portalVar($daten, 'guest', false)
        );
    } catch (ApiError $e) {
        paymentLogError('confirmPayment', $e);
        throw $e;
    }
    resultInfo(true, '', [
        'ar_link'      => $ergebnis['ar_link'],
        'invnumber'    => $ergebnis['invnumber'],
        'email_status' => $ergebnis['email_status'],
    ]);
}

/** Der Kunde hat bei PayPal abgebrochen */
function paymentCanceled($db, string $uuid, array $daten) {
    portalRedirect((string)portalVar($daten, 'page', '/'));
}

// ============================================================================
// AUSWERTUNG UND WIDERRUF
// ============================================================================

/** Angaben zu einem Artikel für die Reichweitenmessung */
function gtmGetProductInfo($db, string $uuid, array $daten, int $website) {
    resultInfo(true, '', ['product' => analyticsProduct($db, shopChannelOfWebsite($db, $website), portalVarInt($daten, 'product_id'))]);
}

/** Angaben zu einem Kauf */
function gtmGetPurchased($db, string $uuid, array $daten, int $website) {
    resultInfo(true, '', ['purchased' => analyticsPurchase($db, shopChannelOfWebsite($db, $website), (string)portalVar($daten, 'ar_link', ''))]);
}

/** Gekaufte Artikel und Kaufangaben */
function gtmGetPurchasedProducts($db, string $uuid, array $daten, int $website) {
    resultInfo(true, '', analyticsPurchaseItems($db, shopChannelOfWebsite($db, $website), (string)portalVar($daten, 'ar_link', '')));
}

/** Widerruf entgegennehmen */
function submitWiderruf($db, string $uuid, array $daten, int $website) {
    // Für Menschen unsichtbares Feld: ist es ausgefüllt, war ein Programm am
    // Werk. Wir tun so, als sei alles in Ordnung, halten aber nichts fest.
    if ('' !== trim((string)portalVar($daten, 'website', ''))) {
        resultInfo(true, 'WITHDRAWAL_RECEIVED');
        return;
    }

    $context = portalContext($db, $uuid);
    $customerId = empty($context['customer_id']) ? null : (int)$context['customer_id'];

    $widerruf = submitWithdrawal($db, shopChannelOfWebsite($db, $website), $customerId, [
        'name'        => portalVar($daten, 'name', ''),
        'ordernumber' => portalVar($daten, 'ordernumber', ''),
        'email'       => portalVar($daten, 'email', ''),
        'reason'      => portalVar($daten, 'reason', ''),
        'remote_addr' => $_SERVER['REMOTE_ADDR']     ?? '',
        'user_agent'  => $_SERVER['HTTP_USER_AGENT'] ?? '',
    ]);

    resultInfo(true, 'WITHDRAWAL_RECEIVED', ['id' => $widerruf['id']]);
}

// ============================================================================
// WEBSEITE
// ============================================================================

/**
 * Umleitung für eine entfallene Seite — gefragt von der 404-Seite der Webseite
 *
 * Braucht keine Besuchersitzung: die 404-Seite ruft serverseitig auf.
 */
function resolveRedirect($db, string $uuid, array $daten, int $website) {
    resultInfo(true, '', shopResolveRedirect($db, shopChannelOfWebsite($db, $website), (string)portalVar($daten, 'url', '')));
}

// ============================================================================
// REGISTER
// ============================================================================

/**
 * Die Aktionen, die der Shop dem öffentlichen Zugang hinzufügt
 *
 * Diese Liste ist die Grenze. Was hier nicht steht, ist nicht erreichbar —
 * auch dann nicht, wenn die Funktion geladen ist.
 *
 * @return string[]
 */
function shopPublicActions(): array {
    return [
        // Warenkorb und Kasse
        'getCart', 'inCart', 'deleteCartPos', 'changeQuantity', 'billingAndShipping',
        // Suche
        'fastSearch', 'moreSearchResults', 'fullSearch', 'findSpecialTools',
        // Bestellung und Rechnung
        'checkout', 'chooseShipping', 'chooseShippingCountry', 'invoicing', 'getInvoiceSummary',
        // Zahlung
        'beginPayment', 'endPayment', 'paymentCanceled', 'expressPayment', 'confirmPayment',
        // Auswertung, Widerruf
        'gtmGetProductInfo', 'gtmGetPurchased', 'gtmGetPurchasedProducts', 'submitWiderruf',
        // Webseite
        'resolveRedirect',
        // Verbindungstest aus der Kanalkarte (testShopBackendUrl) — ohne Sitzung
        'shopPing',
    ];
}

/**
 * Aktionen ohne Besuchersitzung
 *
 * @return string[]
 */
function shopSessionlessActions(): array {
    return ['shopPing', 'resolveRedirect'];
}

/**
 * Aktionen, die der Browser von PayPal aus ruft
 *
 * Die Weiterleitung von paypal.com ist eine Navigation von einer fremden
 * Seite; das Sitzungs-Cookie kommt dabei nicht sicher mit. Ohne Eintrag hier
 * vergäbe der Zugang eine neue Sitzung, und das neue Cookie ersetzte die
 * angemeldete: der Kunde käme abgemeldet zurück. endPayment findet seine
 * Sitzung über die reference_id der PayPal-Bestellung, paymentCanceled
 * leitet nur weiter.
 *
 * @return string[]
 */
function shopExternalActions(): array {
    return ['endPayment', 'paymentCanceled'];
}

/**
 * Aktionen, die ein abgeschalteter HugoShop ablehnt (V16)
 *
 * Nur, was einen neuen Kauf beginnt. endPayment bleibt offen: eine bei PayPal
 * schon begonnene Zahlung muss abgeschlossen werden können, sonst wäre Geld
 * unterwegs ohne Rechnung. Konto, Rechnungen und Widerruf ebenso — den
 * Widerruf schuldet der Betreiber auch nach dem Schließen.
 *
 * @return string[]
 */
function shopClosedActions(): array {
    return ['inCart', 'changeQuantity', 'checkout', 'chooseShipping', 'chooseShippingCountry', 'invoicing', 'beginPayment'];
}

/**
 * Lehnt der Shop die Aktion gerade ab? — gefragt vom Unterbau des Portals
 *
 * @param object $db Company-Datenbankverbindung
 * @param int $website Webseite der Anfrage
 * @param string $aktion Name der Aktion
 * @return bool
 */
function shopPublicClosed($db, int $website, string $aktion): bool {
    if (!in_array($aktion, shopClosedActions(), true)) {
        return false;
    }
    try {
        return !shopIsOpen($db, shopChannelOfWebsite($db, $website));
    } catch (ApiError $e) {
        // Webseite ohne HugoShop: die Aktion meldet selbst SHOP_NOT_CONFIGURED
        return false;
    }
}
