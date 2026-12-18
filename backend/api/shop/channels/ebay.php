<?php
// backend/api/shop/channels/ebay.php
//
// Verkaufskanal eBay (dev/shop-verkaufskanaele.md, Schritt 5). Ersetzt die
// bisherige Anbindung unter backend/api/ebay/ (V15). Zugang und API-Aufrufe
// sind von dort übernommen, das Einstellen liest jetzt den Kanal:
//
//   Preis          shop_channel_price(…, Kanal), brutto (eBay rechnet brutto)
//   Titel, Text    Beschreibung und Langbeschreibung im Kanal, sonst Stammdaten
//   Menge          Lagerbestand parts.onhand (V4, V19) statt fester Menge;
//                  Dropshipping-Artikel mindestens shop_dropshipping_quantity
//                  (shop_part_offer_quantity);
//                  0, wenn nicht verfügbar (shop_part_available: veraltet
//                  oder im Kanal als nicht verfügbar markiert)
//   Bilder         Bilder des eBay-Kanals (parts_channel_image_shop, V12)
//   Kategorie,     je Artikel im Kanal (parts_channel_shop.settings), sonst
//   Zustand        die Vorgaben default_category_id / default_condition
//
// Eingestellt und beendet wird über die Warteschlange (Aufträge mit Kanal);
// die Trigger im Shop-Schema legen die Aufträge an, wenn sich Preis, Texte,
// Bestand oder die Auswahl ändern. Eingeschaltet ist der Kanal über
// sales_channel_shop.active.
//
// Mehrere eBay-Kanäle (dev/shop-mehrere-kanaele.md, Schritt 4): jeder Kanal
// ist ein eBay-Konto mit eigenem Zugang, eigenen Richtlinien und eigenem
// Bestellabruf. Alle Funktionen bekommen den Kanal ($kanal). Die
// Einstellungen stehen in den Einstellungen des Kanals (Schlüssel ohne
// Präfix: client_id, marketplace_id …), Zugang und Token in
// sales_channel_secret_shop. Für den ganzen Mandanten gilt nur
// ebay_public_host — die Adresse von OSERP, unter der eBay die Bilder abholt.
//
// M4: ein Kanal je eBay-Konto. Der Inventareintrag (Menge, Titel, Los)
// gehört bei eBay dem Konto; zwei Kanäle mit demselben Konto überschrieben
// sich. Das Konto wird nach jedem neuen Token bestimmt (shopEbayAccountCheck)
// und im Kanal gemerkt; ein eindeutiger Index lässt es nur einmal zu.
//
// Der Bestellimport steht in channels/ebay_orders.php.

const SHOP_EBAY_OAUTH_PROD     = 'https://api.ebay.com/identity/v1/oauth2/token';
const SHOP_EBAY_OAUTH_SANDBOX  = 'https://api.sandbox.ebay.com/identity/v1/oauth2/token';
const SHOP_EBAY_API_PROD       = 'https://api.ebay.com';
const SHOP_EBAY_API_SANDBOX    = 'https://api.sandbox.ebay.com';
// Kontokennung (M4): Identity-API — braucht den Scope commerce.identity.readonly.
// Ohne ihn hilft die Verkäuferkennung der letzten Bestellung.
const SHOP_EBAY_IDENTITY_PROD    = 'https://apiz.ebay.com/commerce/identity/v1/user/';
const SHOP_EBAY_IDENTITY_SANDBOX = 'https://apiz.sandbox.ebay.com/commerce/identity/v1/user/';
// Bestellungen lesen (Import) und Inventar schreiben (Angebote) — die Rechte
// eines von Hand eingetragenen Refresh-Tokens
const SHOP_EBAY_SCOPES         = 'https://api.ebay.com/oauth/api_scope/sell.fulfillment.readonly'
                               .' https://api.ebay.com/oauth/api_scope/sell.inventory';
// Rechte bei „Mit eBay verbinden“ (dev/shop-ebay.md): dazu Versand melden
// (sell.fulfillment), Richtlinien lesen und freischalten (sell.account) und das
// Konto bestimmen. Gemerkt in
// settings.scopes — ein Refresh fragt nie mehr an, als erteilt wurde.
const SHOP_EBAY_SCOPES_CONNECT = 'https://api.ebay.com/oauth/api_scope'
                               .' https://api.ebay.com/oauth/api_scope/sell.inventory'
                               .' https://api.ebay.com/oauth/api_scope/sell.fulfillment'
                               .' https://api.ebay.com/oauth/api_scope/sell.account'
                               .' https://api.ebay.com/oauth/api_scope/commerce.identity.readonly';
const SHOP_EBAY_AUTHORIZE_PROD    = 'https://auth.ebay.com/oauth2/authorize';
const SHOP_EBAY_AUTHORIZE_SANDBOX = 'https://auth.sandbox.ebay.com/oauth2/authorize';
// Trading-API (XML): übernommene Angebote lesen und ändern, die nicht über
// die Inventory-API entstanden sind. Nimmt das OAuth-Token im Kopf
// X-EBAY-API-IAF-TOKEN; Rechte (Scopes) prüft sie nicht.
const SHOP_EBAY_TRADING_PROD    = 'https://api.ebay.com/ws/api.dll';
const SHOP_EBAY_TRADING_SANDBOX = 'https://api.sandbox.ebay.com/ws/api.dll';
const SHOP_EBAY_TRADING_LEVEL   = '1349';
/** Site-ID der Trading-API je Marktplatz */
const SHOP_EBAY_SITE_IDS = [
    'EBAY_US' => 0, 'EBAY_GB' => 3, 'EBAY_AU' => 15, 'EBAY_AT' => 16, 'EBAY_BE' => 123, 'EBAY_FR' => 71,
    'EBAY_DE' => 77, 'EBAY_IT' => 101, 'EBAY_NL' => 146, 'EBAY_ES' => 186, 'EBAY_CH' => 193, 'EBAY_PL' => 212,
    'EBAY_IE' => 205, 'EBAY_CA' => 2,
];
const SHOP_EBAY_TOKEN_TTL      = 7200; // falls eBay kein expires_in liefert
const SHOP_EBAY_TOKEN_SKEW     = 300;  // Puffer vor Ablauf

// ── Einstellungen und Zugang ──

/**
 * Einstellungen eines eBay-Kanals, Zugang und Token eingeschlossen
 *
 * Schlüssel ohne Präfix (shopChannelConfig), dazu public_host aus
 * defaults_oserp (ebay_public_host, für den ganzen Mandanten).
 *
 * @param object $db Company-Datenbankverbindung
 * @param int $kanal eBay-Kanal
 * @return array Schlüssel => Wert
 */
function shopEbayConfig($db, int $kanal): array {
    $zeile = $db->getOne("SELECT value FROM defaults_oserp WHERE key = 'ebay_public_host'");
    return shopChannelConfig($db, $kanal) + ['public_host' => (string)($zeile['value'] ?? '')];
}

/**
 * Rücksprungadresse für „Mit eBay verbinden“ (webhook/ebay-oauth.php)
 *
 * Bei eBay einzutragen als „Auth accepted URL“ und „Auth declined URL“ des
 * RuName. Die Kanalkarte zeigt sie über dem Feld RuName.
 *
 * @param string|null $publicHost ebay_public_host aus defaults_oserp
 * @return string Adresse; leer, solange die öffentliche Adresse fehlt
 */
function shopEbayAcceptUrl(?string $publicHost): string {
    $host = preg_replace('#^https?://#i', '', rtrim(trim((string)$publicHost), '/'));
    return '' !== $host ? 'https://'.$host.'/webhook/ebay-oauth.php' : '';
}

/** Laufzeitwerte, die als Geheimnis gespeichert werden */
const SHOP_EBAY_SECRET_KEYS = ['access_token', 'access_token_exp', 'app_token', 'client_secret', 'refresh_token'];

/**
 * Schreibt einen Laufzeitwert in den Kanal (Token-Cache, letzter Abruf, Konto)
 *
 * Token in sales_channel_secret_shop, alles andere in settings. Danach liest
 * der Zwischenspeicher neu — ein zweiter Aufruf im selben Request holte sonst
 * das Token erneut.
 *
 * @param object $db Company-Datenbankverbindung
 * @param int $kanal eBay-Kanal
 * @param string $key Schlüssel ohne Präfix
 * @param string $value Wert
 * @return void
 */
function shopEbaySetConfig($db, int $kanal, string $key, string $value): void {
    if (in_array($key, SHOP_EBAY_SECRET_KEYS, true)) {
        $db->execute(
            "INSERT INTO sales_channel_secret_shop (channel_id, key, value)
             VALUES (CAST(:kanal AS integer), :key, :value)
             ON CONFLICT (channel_id, key) DO UPDATE SET value = EXCLUDED.value, mtime = now()",
            [':kanal' => $kanal, ':key' => $key, ':value' => $value]
        );
    } else {
        $db->execute(
            "UPDATE sales_channel_shop
                SET settings = COALESCE(settings, '{}'::jsonb) || jsonb_build_object(CAST(:key AS text), CAST(:value AS text))
              WHERE id = CAST(:kanal AS integer)",
            [':kanal' => $kanal, ':key' => $key, ':value' => $value]
        );
    }
    shopChannelConfig($db, $kanal, true);
}

/**
 * Basisadresse der REST-API je nach Umgebung
 *
 * @param array $cfg Ergebnis von shopEbayConfig()
 * @return string
 */
function shopEbayApiBase(array $cfg): string {
    return 'sandbox' === ($cfg['environment'] ?? 'production') ? SHOP_EBAY_API_SANDBOX : SHOP_EBAY_API_PROD;
}

/**
 * Gültiges Zugriffstoken, notfalls über das Refresh-Token neu geholt
 *
 * Zwischengespeichert als access_token / access_token_exp in den Geheimnissen
 * des Kanals — sie gehen nie an den Browser.
 *
 * Nach einem neuen Token wird das eBay-Konto geprüft (M4,
 * shopEbayAccountCheck): steht es schon in einem anderen Kanal, bricht der
 * Aufruf ab, bevor etwas bei eBay geschieht.
 *
 * @param object $db Company-Datenbankverbindung
 * @param int $kanal eBay-Kanal
 * @param bool $erneuern Zwischenspeicher übergehen
 * @return string
 * @throws ApiError EBAY_NO_CREDENTIALS, EBAY_AUTH_FAILED, EBAY_ACCOUNT_IN_USE
 */
function shopEbayToken($db, int $kanal, bool $erneuern = false): string {
    $cfg = shopEbayConfig($db, $kanal);

    if (!$erneuern
        && !empty($cfg['access_token'])
        && (int)($cfg['access_token_exp'] ?? 0) > time() + SHOP_EBAY_TOKEN_SKEW) {
        return $cfg['access_token'];
    }

    $clientId = trim($cfg['client_id'] ?? '');
    $secret   = trim($cfg['client_secret'] ?? '');
    $refresh  = trim($cfg['refresh_token'] ?? '');
    if ('' === $clientId || '' === $secret || '' === $refresh) {
        throw new ApiError('EBAY_NO_CREDENTIALS', "eBay-Zugangsdaten des Kanals '".($cfg['name'] ?? $kanal)."' sind nicht eingerichtet");
    }
    shopEbayRefreshTokenCheck($db, $kanal);

    $curl = curl_init('sandbox' === ($cfg['environment'] ?? 'production') ? SHOP_EBAY_OAUTH_SANDBOX : SHOP_EBAY_OAUTH_PROD);
    curl_setopt_array($curl, [
        CURLOPT_HTTPHEADER     => [
            'Content-Type: application/x-www-form-urlencoded',
            'Authorization: Basic '.base64_encode($clientId.':'.$secret),
        ],
        CURLOPT_RETURNTRANSFER => true,
        CURLOPT_POST           => true,
        CURLOPT_CONNECTTIMEOUT => 10,
        CURLOPT_TIMEOUT        => 30,
        CURLOPT_POSTFIELDS     => http_build_query([
            'grant_type'    => 'refresh_token',
            'refresh_token' => $refresh,
            'scope'         => trim((string)($cfg['scopes'] ?? '')) ?: SHOP_EBAY_SCOPES,
        ]),
    ]);
    $antwort = curl_exec($curl);
    $fehler  = curl_error($curl);
    curl_close($curl);

    if ($fehler) {
        throw new ApiError('EBAY_AUTH_FAILED', 'eBay-Token konnte nicht abgerufen werden: '.$fehler);
    }
    $daten = json_decode((string)$antwort, true);
    if (empty($daten['access_token'])) {
        throw new ApiError('EBAY_AUTH_FAILED', 'eBay-Token-Refresh fehlgeschlagen: '
            .($daten['error_description'] ?? ($daten['error'] ?? 'unbekannter Fehler')));
    }

    $dauer = (int)($daten['expires_in'] ?? 0);
    shopEbaySetConfig($db, $kanal, 'access_token', $daten['access_token']);
    shopEbaySetConfig($db, $kanal, 'access_token_exp', (string)(time() + ($dauer > 0 ? $dauer : SHOP_EBAY_TOKEN_TTL)));

    shopEbayAccountCheck($db, $kanal, $daten['access_token']);

    return $daten['access_token'];
}

/**
 * Derselbe Zugang in zwei eBay-Kanälen? (M4)
 *
 * Ein Refresh-Token gehört genau einem eBay-Konto. Steht derselbe schon in
 * einem anderen eBay-Kanal, ist es dasselbe Konto — ohne einen Aufruf bei
 * eBay erkennbar.
 *
 * @param object $db Company-Datenbankverbindung
 * @param int $kanal eBay-Kanal
 * @return void
 * @throws ApiError EBAY_ACCOUNT_IN_USE
 */
function shopEbayRefreshTokenCheck($db, int $kanal): void {
    $andere = $db->getOne(
        "SELECT c.name
           FROM sales_channel_secret_shop eigen
           JOIN sales_channel_secret_shop s ON s.key = 'refresh_token' AND s.value = eigen.value
                                           AND s.channel_id <> eigen.channel_id
           JOIN sales_channel_shop c ON c.id = s.channel_id AND c.type = 'ebay'
          WHERE eigen.channel_id = CAST(:kanal AS integer) AND eigen.key = 'refresh_token'
          LIMIT 1",
        [':kanal' => $kanal]
    );
    if ($andere) {
        throw new ApiError('EBAY_ACCOUNT_IN_USE',
            "Dieser eBay-Zugang ist schon im Verkaufskanal '".$andere['name']."' eingerichtet — je eBay-Konto ein Kanal");
    }
}

/**
 * Bestimmt das eBay-Konto des Kanals und lässt es nur einmal zu (M4)
 *
 * Erst über die Identity-API (Scope commerce.identity.readonly), sonst über
 * die Verkäuferkennung der letzten Bestellung. Gemerkt wird sie in
 * settings.account_id; ein eindeutiger Index auf diesem Wert lässt dasselbe
 * Konto in einem zweiten eBay-Kanal nicht zu. Lässt sich das Konto nicht
 * bestimmen (kein Scope, noch keine Bestellung), bleibt es offen — dann
 * schützt nur der Vergleich der Refresh-Tokens.
 *
 * @param object $db Company-Datenbankverbindung
 * @param int $kanal eBay-Kanal
 * @param string $token gültiges Zugriffstoken
 * @return string Kontokennung, leer wenn nicht bestimmbar
 * @throws ApiError EBAY_ACCOUNT_IN_USE
 */
function shopEbayAccountCheck($db, int $kanal, string $token): string {
    $cfg = shopEbayConfig($db, $kanal);
    $konto = shopEbayAccountLookup($cfg, $token);
    if ('' === $konto) {
        return trim((string)($cfg['account_id'] ?? ''));
    }

    $andere = $db->getOne(
        "SELECT name FROM sales_channel_shop
          WHERE type = 'ebay' AND id <> CAST(:kanal AS integer) AND settings ->> 'account_id' = :konto
          LIMIT 1",
        [':kanal' => $kanal, ':konto' => $konto]
    );
    if ($andere) {
        // Das eben geholte Token verwerfen: sonst arbeitete der nächste
        // Aufruf mit dem zwischengespeicherten, ohne erneut zu prüfen
        shopEbaySetConfig($db, $kanal, 'access_token_exp', '0');
        throw new ApiError('EBAY_ACCOUNT_IN_USE',
            "Das eBay-Konto '".$konto."' ist schon im Verkaufskanal '".$andere['name']."' eingerichtet — je eBay-Konto ein Kanal");
    }
    if (($cfg['account_id'] ?? '') !== $konto) {
        shopEbaySetConfig($db, $kanal, 'account_id', $konto);
    }
    return $konto;
}

/**
 * Fragt eBay nach dem Konto hinter einem Token
 *
 * @param array $cfg Ergebnis von shopEbayConfig()
 * @param string $token Zugriffstoken
 * @return string Benutzername bzw. Verkäuferkennung, leer wenn nicht bestimmbar
 */
function shopEbayAccountLookup(array $cfg, string $token): string {
    $holen = function (string $url) use ($token, $cfg): array {
        $curl = curl_init($url);
        curl_setopt_array($curl, [
            CURLOPT_HTTPHEADER     => array_filter([
                'Authorization: Bearer '.$token,
                'Accept: application/json',
                !empty($cfg['marketplace_id']) ? 'X-EBAY-C-MARKETPLACE-ID: '.$cfg['marketplace_id'] : null,
            ]),
            CURLOPT_RETURNTRANSFER => true,
            CURLOPT_CONNECTTIMEOUT => 10,
            CURLOPT_TIMEOUT        => 20,
        ]);
        $antwort = curl_exec($curl);
        $status  = (int)curl_getinfo($curl, CURLINFO_HTTP_CODE);
        curl_close($curl);
        return $status >= 200 && $status < 300 ? (json_decode((string)$antwort, true) ?: []) : [];
    };

    $sandbox = 'sandbox' === ($cfg['environment'] ?? 'production');
    $ich = $holen($sandbox ? SHOP_EBAY_IDENTITY_SANDBOX : SHOP_EBAY_IDENTITY_PROD);
    $konto = trim((string)($ich['username'] ?? $ich['userId'] ?? ''));
    if ('' !== $konto) {
        return $konto;
    }

    $bestellungen = $holen(shopEbayApiBase($cfg).'/sell/fulfillment/v1/order?limit=1');
    return trim((string)($bestellungen['orders'][0]['sellerId'] ?? ''));
}

/**
 * Aufruf der eBay-REST-API
 *
 * Wirft nur bei Transportfehlern; eBay-Fehler (4xx) kommen mit Status und
 * Inhalt zurück, damit der Aufrufer Validierungsfehler selbst auswertet. Bei
 * 401 wird das Token einmal erneuert und der Aufruf wiederholt.
 *
 * @param object $db Company-Datenbankverbindung
 * @param int $kanal eBay-Kanal
 * @param string $methode GET, POST, PUT oder DELETE
 * @param string $pfad etwa /sell/inventory/v1/offer
 * @param array|null $inhalt JSON-Inhalt
 * @param array $abfrage Abfrageparameter (GET)
 * @param bool $nochmal intern
 * @return array ['status' => int, 'body' => array]
 * @throws ApiError EBAY_API_ERROR bei Transportfehlern
 */
function shopEbayApi($db, int $kanal, string $methode, string $pfad, ?array $inhalt = null, array $abfrage = [], bool $nochmal = true): array {
    $token = shopEbayToken($db, $kanal);
    $cfg   = shopEbayConfig($db, $kanal);
    $url   = shopEbayApiBase($cfg).$pfad.($abfrage ? '?'.http_build_query($abfrage) : '');

    $kopf = [
        'Authorization: Bearer '.$token,
        'Content-Type: application/json',
        'Accept: application/json',
        'Content-Language: '.(trim((string)($cfg['content_language'] ?? '')) ?: 'de-DE'),
    ];
    if (!empty($cfg['marketplace_id'])) {
        $kopf[] = 'X-EBAY-C-MARKETPLACE-ID: '.$cfg['marketplace_id'];
    }

    $optionen = [
        CURLOPT_HTTPHEADER     => $kopf,
        CURLOPT_RETURNTRANSFER => true,
        CURLOPT_CONNECTTIMEOUT => 10,
        CURLOPT_TIMEOUT        => 60,
        CURLOPT_CUSTOMREQUEST  => strtoupper($methode),
    ];
    if (null !== $inhalt) {
        $optionen[CURLOPT_POSTFIELDS] = json_encode($inhalt, JSON_UNESCAPED_UNICODE | JSON_UNESCAPED_SLASHES);
    } elseif (in_array(strtoupper($methode), ['POST', 'PUT'], true)) {
        // Ohne Inhalt (publish, withdraw, enable) fehlte sonst Content-Length — eBay lehnt das mit HTTP 411 ab
        $optionen[CURLOPT_POSTFIELDS] = '';
    }

    $curl = curl_init($url);
    curl_setopt_array($curl, $optionen);
    $antwort = curl_exec($curl);
    $status  = (int)curl_getinfo($curl, CURLINFO_HTTP_CODE);
    $fehler  = curl_error($curl);
    curl_close($curl);

    if ($fehler) {
        throw new ApiError('EBAY_API_ERROR', 'eBay-API nicht erreichbar: '.$fehler);
    }
    if (401 === $status && $nochmal) {
        shopEbayToken($db, $kanal, true);
        return shopEbayApi($db, $kanal, $methode, $pfad, $inhalt, $abfrage, false);
    }

    $daten = ('' === $antwort || false === $antwort) ? [] : json_decode($antwort, true);
    return ['status' => $status, 'body' => is_array($daten) ? $daten : []];
}

/**
 * Lesbare Meldung aus einer eBay-Fehlerantwort
 *
 * @param array $antwort Ergebnis von shopEbayApi()
 * @return string
 */
function shopEbayErrorMessage(array $antwort): string {
    $teile = [];
    foreach ($antwort['body']['errors'] ?? [] as $fehler) {
        $teile[] = trim(($fehler['longMessage'] ?? '') !== '' ? $fehler['longMessage'] : ($fehler['message'] ?? ''));
    }
    $teile = array_filter($teile);
    return $teile ? implode(' | ', $teile) : 'HTTP '.($antwort['status'] ?? '?');
}

// ── Kategorien (Taxonomy-API) ──

/**
 * Anwendungs-Token für Auskünfte ohne Verkäuferkonto (Client-Credentials)
 *
 * Braucht nur Client-ID und Client-Secret, also auch vor „Mit eBay
 * verbinden“. Zwischengespeichert in den Geheimnissen des Kanals; gilt nur
 * für die Umgebung und Client-ID, mit der es geholt wurde.
 *
 * @param object $db Company-Datenbankverbindung
 * @param int $kanal eBay-Kanal
 * @param bool $erneuern Zwischenspeicher übergehen
 * @return string
 * @throws ApiError EBAY_NO_CREDENTIALS, EBAY_AUTH_FAILED
 */
function shopEbayAppToken($db, int $kanal, bool $erneuern = false): string {
    $cfg      = shopEbayConfig($db, $kanal);
    $clientId = trim((string)($cfg['client_id'] ?? ''));
    $geheim   = trim((string)($cfg['client_secret'] ?? ''));
    $umgebung = 'sandbox' === ($cfg['environment'] ?? 'production') ? 'sandbox' : 'production';
    if ('' === $clientId || '' === $geheim) {
        throw new ApiError('EBAY_NO_CREDENTIALS', 'Client-ID und Client-Secret des Kanals fehlen');
    }

    $gemerkt = json_decode((string)($cfg['app_token'] ?? ''), true) ?: [];
    if (!$erneuern && ($gemerkt['for'] ?? '') === $umgebung.'|'.$clientId
        && (int)($gemerkt['exp'] ?? 0) > time() + SHOP_EBAY_TOKEN_SKEW) {
        return (string)$gemerkt['token'];
    }

    $curl = curl_init('sandbox' === $umgebung ? SHOP_EBAY_OAUTH_SANDBOX : SHOP_EBAY_OAUTH_PROD);
    curl_setopt_array($curl, [
        CURLOPT_HTTPHEADER     => [
            'Content-Type: application/x-www-form-urlencoded',
            'Authorization: Basic '.base64_encode($clientId.':'.$geheim),
        ],
        CURLOPT_RETURNTRANSFER => true,
        CURLOPT_POST           => true,
        CURLOPT_CONNECTTIMEOUT => 10,
        CURLOPT_TIMEOUT        => 20,
        CURLOPT_POSTFIELDS     => http_build_query([
            'grant_type' => 'client_credentials',
            'scope'      => 'https://api.ebay.com/oauth/api_scope',
        ]),
    ]);
    $antwort = curl_exec($curl);
    $fehler  = curl_error($curl);
    curl_close($curl);
    $daten = json_decode((string)$antwort, true) ?: [];
    if ($fehler || empty($daten['access_token'])) {
        throw new ApiError('EBAY_AUTH_FAILED', 'eBay hat Client-ID und Client-Secret nicht angenommen: '
            .($fehler ?: ($daten['error_description'] ?? ($daten['error'] ?? 'unbekannter Fehler'))));
    }
    shopEbaySetConfig($db, $kanal, 'app_token', json_encode([
        'for'   => $umgebung.'|'.$clientId,
        'exp'   => time() + max(60, (int)($daten['expires_in'] ?? SHOP_EBAY_TOKEN_TTL)),
        'token' => (string)$daten['access_token'],
    ]));
    return (string)$daten['access_token'];
}

/**
 * Aufruf der Taxonomy-API von eBay
 *
 * @param object $db Company-Datenbankverbindung
 * @param int $kanal eBay-Kanal
 * @param string $pfad unterhalb von /commerce/taxonomy/v1
 * @param array $abfrage Abfrageparameter
 * @param bool $nochmal intern
 * @return array ['status' => int, 'body' => array], wie shopEbayApi()
 * @throws ApiError EBAY_NO_CREDENTIALS, EBAY_AUTH_FAILED, EBAY_API_ERROR
 */
function shopEbayTaxonomy($db, int $kanal, string $pfad, array $abfrage, bool $nochmal = true): array {
    $token = shopEbayAppToken($db, $kanal, !$nochmal);
    $cfg   = shopEbayConfig($db, $kanal);

    $curl = curl_init(shopEbayApiBase($cfg).'/commerce/taxonomy/v1'.$pfad.'?'.http_build_query($abfrage));
    curl_setopt_array($curl, [
        CURLOPT_HTTPHEADER     => [
            'Authorization: Bearer '.$token,
            'Accept: application/json',
            'Accept-Language: '.(trim((string)($cfg['content_language'] ?? '')) ?: 'de-DE'),
        ],
        CURLOPT_RETURNTRANSFER => true,
        CURLOPT_ENCODING       => '',
        CURLOPT_CONNECTTIMEOUT => 10,
        CURLOPT_TIMEOUT        => 20,
    ]);
    $antwort = curl_exec($curl);
    $status  = (int)curl_getinfo($curl, CURLINFO_HTTP_CODE);
    $fehler  = curl_error($curl);
    curl_close($curl);
    if ($fehler) {
        throw new ApiError('EBAY_API_ERROR', 'eBay-API nicht erreichbar: '.$fehler);
    }
    if (401 === $status && $nochmal) {
        return shopEbayTaxonomy($db, $kanal, $pfad, $abfrage, false);
    }
    $daten = json_decode((string)$antwort, true);
    return ['status' => $status, 'body' => is_array($daten) ? $daten : []];
}

/**
 * Kennung des Kategoriebaums für den Marktplatz des Kanals
 *
 * Ändert sich praktisch nie und wird deshalb im Kanal gemerkt (category_tree).
 *
 * @param object $db Company-Datenbankverbindung
 * @param int $kanal eBay-Kanal
 * @return string
 * @throws ApiError EBAY_API_ERROR
 */
function shopEbayCategoryTreeId($db, int $kanal): string {
    $cfg   = shopEbayConfig($db, $kanal);
    $markt = trim((string)($cfg['marketplace_id'] ?? '')) ?: 'EBAY_DE';
    $fuer  = ('sandbox' === ($cfg['environment'] ?? 'production') ? 'sandbox' : 'production').'|'.$markt.'|';
    $gemerkt = (string)($cfg['category_tree'] ?? '');
    if (str_starts_with($gemerkt, $fuer)) {
        return substr($gemerkt, strlen($fuer));
    }

    $antwort = shopEbayTaxonomy($db, $kanal, '/get_default_category_tree_id', ['marketplace_id' => $markt]);
    $baum = (string)($antwort['body']['categoryTreeId'] ?? '');
    if ($antwort['status'] >= 400 || '' === $baum) {
        throw new ApiError('EBAY_API_ERROR', shopEbayErrorMessage($antwort));
    }
    shopEbaySetConfig($db, $kanal, 'category_tree', $fuer.$baum);
    return $baum;
}

/**
 * Vorschläge von eBay zu einem Begriff oder die Kategorie zu einer Nummer
 *
 * Zu einem Begriff liefert eBay nur Kategorien der untersten Ebene, die beste
 * zuerst. In der Sandbox stehen dort Platzhalter statt echter Namen.
 *
 * @param object $db Company-Datenbankverbindung
 * @param int $kanal eBay-Kanal
 * @param string $q Begriff oder Kategorienummer
 * @return array Liste aus id, name, path, leaf; leer = nichts gefunden
 * @throws ApiError EBAY_NO_CREDENTIALS, EBAY_AUTH_FAILED, EBAY_API_ERROR
 */
function shopEbayCategorySearch($db, int $kanal, string $q): array {
    $baum = '/category_tree/'.rawurlencode(shopEbayCategoryTreeId($db, $kanal));

    if (ctype_digit($q)) {
        $antwort = shopEbayTaxonomy($db, $kanal, $baum.'/get_category_subtree', ['category_id' => $q]);
        $fehler = array_map('intval', array_column($antwort['body']['errors'] ?? [], 'errorId'));
        // 62005: gibt es im Baum nicht; 62008: Wurzel des Baums
        if (404 === $antwort['status'] || array_intersect($fehler, [62005, 62008])) {
            return [];
        }
        if ($antwort['status'] >= 400) {
            throw new ApiError('EBAY_API_ERROR', shopEbayErrorMessage($antwort));
        }
        $knoten = $antwort['body']['categorySubtreeNode'] ?? [];
        $name = trim((string)($knoten['category']['categoryName'] ?? ''));
        return '' === $name ? [] : [[
            'id' => $q, 'name' => $name, 'path' => '',
            'leaf' => !empty($knoten['leafCategoryTreeNode']) || empty($knoten['childCategoryTreeNodes']),
        ]];
    }

    $antwort = shopEbayTaxonomy($db, $kanal, $baum.'/get_category_suggestions', ['q' => $q]);
    if ($antwort['status'] >= 400) {
        throw new ApiError('EBAY_API_ERROR', shopEbayErrorMessage($antwort));
    }
    $treffer = [];
    foreach ($antwort['body']['categorySuggestions'] ?? [] as $vorschlag) {
        $id = (string)($vorschlag['category']['categoryId'] ?? '');
        if ('' === $id) {
            continue;
        }
        // Der Pfad kommt von unten nach oben; die Wurzel hat Ebene 0 und keinen Namen, der hilft
        $ahnen = array_filter($vorschlag['categoryTreeNodeAncestors'] ?? [], fn($a) => (int)($a['categoryTreeNodeLevel'] ?? 1) > 0);
        usort($ahnen, fn($a, $b) => (int)($a['categoryTreeNodeLevel'] ?? 0) <=> (int)($b['categoryTreeNodeLevel'] ?? 0));
        $treffer[] = [
            'id'   => $id,
            'name' => trim((string)($vorschlag['category']['categoryName'] ?? '')) ?: $id,
            'path' => implode(' › ', array_filter(array_map(fn($a) => trim((string)($a['categoryName'] ?? '')), $ahnen))),
            'leaf' => true,
        ];
    }
    return $treffer;
}

/**
 * Artikelmerkmale, die eBay in einer Kategorie verlangt
 *
 * @param object $db Company-Datenbankverbindung
 * @param int $kanal eBay-Kanal
 * @param string $kategorie Kategorienummer
 * @return array Liste aus name, free_text (false = nur die Werte der Liste), values
 * @throws ApiError EBAY_NO_CREDENTIALS, EBAY_AUTH_FAILED, EBAY_API_ERROR
 */
function shopEbayRequiredAspects($db, int $kanal, string $kategorie): array {
    $antwort = shopEbayTaxonomy($db, $kanal, '/category_tree/'.rawurlencode(shopEbayCategoryTreeId($db, $kanal))
        .'/get_item_aspects_for_category', ['category_id' => $kategorie]);
    if ($antwort['status'] >= 400) {
        throw new ApiError('EBAY_API_ERROR', shopEbayErrorMessage($antwort));
    }
    $pflicht = [];
    foreach ($antwort['body']['aspects'] ?? [] as $merkmal) {
        $name = trim((string)($merkmal['localizedAspectName'] ?? ''));
        if ('' === $name || empty($merkmal['aspectConstraint']['aspectRequired'])) {
            continue;
        }
        $pflicht[] = [
            'name'      => $name,
            'free_text' => 'SELECTION_ONLY' !== ($merkmal['aspectConstraint']['aspectMode'] ?? ''),
            'values'    => array_values(array_filter(array_map('strval', array_column($merkmal['aspectValues'] ?? [], 'localizedValue')), 'strlen')),
        ];
    }
    return $pflicht;
}

/** Höchstlänge der Beschreibung in den Produktdaten (Inventory-API, product.description) */
const SHOP_EBAY_PRODUCT_TEXT_MAX = 4000;

/**
 * Beschreibung als reiner Text für die Produktdaten bei eBay
 *
 * Auszeichnung entfällt, Absätze und Tabellenzeilen werden Zeilen. Zu lange
 * Texte enden an einer Wortgrenze mit Auslassungszeichen.
 *
 * @param string $html Beschreibung des Artikels, HTML oder Text
 * @param int $laenge Höchstlänge in Zeichen
 * @return string
 */
function shopEbayPlainText(string $html, int $laenge = SHOP_EBAY_PRODUCT_TEXT_MAX): string {
    $text = preg_replace('#<(style|script)\b.*?</\1>#is', '', $html);
    $text = preg_replace('#</t[dh]>\s*<t[dh]\b#i', ' <td', $text);
    $text = preg_replace('#<(br|/p|/div|/tr|/li|/h[1-6])\b[^>]*>#i', "\n", $text);
    $text = html_entity_decode(strip_tags($text), ENT_QUOTES | ENT_HTML5, 'UTF-8');
    $text = preg_replace(['/[^\S\n]+/u', '/ ?\n\s*/u'], [' ', "\n"], $text);
    $text = trim($text);
    if (mb_strlen($text) <= $laenge) {
        return $text;
    }
    $kurz = mb_substr($text, 0, $laenge - 1);
    return rtrim(preg_replace('/\s\S*$/u', '', $kurz)).'…';
}

// ── Richtlinien und Lagerorte des Verkäuferkontos ──

/** merchantLocationKey des Lagerorts, den OSERP anlegt — einer je eBay-Konto */
const SHOP_EBAY_LOCATION_KEY = 'oserp-lager';
/** Geschäftsrichtlinien der Account-API: Name der Auswahlliste => [Pfad, Schlüssel der Liste, Schlüssel der Kennung] */
const SHOP_EBAY_POLICIES = [
    'payment_policies'     => ['payment_policy', 'paymentPolicies', 'paymentPolicyId'],
    'return_policies'      => ['return_policy', 'returnPolicies', 'returnPolicyId'],
    'fulfillment_policies' => ['fulfillment_policy', 'fulfillmentPolicies', 'fulfillmentPolicyId'],
];

/** Programm der Account-API, das Geschäftsrichtlinien freischaltet */
const SHOP_EBAY_POLICY_PROGRAM = 'SELLING_POLICY_MANAGEMENT';

/**
 * Lehnt eBay ab, weil das Konto keine Geschäftsrichtlinien nutzt?
 *
 * @param array $antwort Ergebnis von shopEbayApi()
 * @return bool
 */
function shopEbayPoliciesOff(array $antwort): bool {
    foreach ($antwort['body']['errors'] ?? [] as $fehler) {
        if (20403 === (int)($fehler['errorId'] ?? 0)
            || preg_match('/not eligible for business polic/i', ($fehler['message'] ?? '').' '.($fehler['longMessage'] ?? ''))) {
            return true;
        }
    }
    return false;
}

/**
 * Schaltet das eBay-Konto für Geschäftsrichtlinien frei
 *
 * eBay nimmt den Antrag sofort an, braucht bis zur Freischaltung aber bis zu
 * 24 Stunden. Ein schon gestellter Antrag (409) gilt als Erfolg.
 *
 * @param object $db Company-Datenbankverbindung
 * @param int $kanal eBay-Kanal
 * @return void
 * @throws ApiError EBAY_API_ERROR
 */
function shopEbayOptInPolicies($db, int $kanal): void {
    $antwort = shopEbayApi($db, $kanal, 'POST', '/sell/account/v1/program/opt_in', ['programType' => SHOP_EBAY_POLICY_PROGRAM]);
    if ($antwort['status'] >= 400 && 409 !== $antwort['status']) {
        throw new ApiError('EBAY_API_ERROR', 'Geschäftsrichtlinien: '.shopEbayErrorMessage($antwort));
    }
}

/** Name der Richtlinien, die OSERP anlegt — je Art und Marktplatz eindeutig */
const SHOP_EBAY_POLICY_NAME = 'OSERP Standard';

/**
 * Was eBay auf dem Marktplatz des Kanals für Richtlinien zulässt
 *
 * Versanddienste im Inland mit festem Preis, Bearbeitungszeiten und
 * Rücknahmefristen (GeteBayDetails) — für die Auswahl vor dem Anlegen.
 *
 * @param object $db Company-Datenbankverbindung
 * @param int $kanal eBay-Kanal
 * @return array services (value, title), handling_days, return_days (Zahlen), currency
 * @throws ApiError EBAY_API_ERROR
 */
function shopEbayPolicyOptions($db, int $kanal): array {
    $xml = shopEbayTrading($db, $kanal, 'GeteBayDetails',
        '<DetailName>ShippingServiceDetails</DetailName><DetailName>DispatchTimeMaxDetails</DetailName>'
        .'<DetailName>ReturnPolicyDetails</DetailName>');

    $dienste = [];
    foreach ($xml->ShippingServiceDetails as $dienst) {
        $code  = trim((string)$dienst->ShippingService);
        $arten = [];
        foreach ($dienst->ServiceType as $art) {
            $arten[] = (string)$art;
        }
        if ('' === $code || 'true' !== (string)$dienst->ValidForSellingFlow || 'true' === (string)$dienst->InternationalService
            || 'PICKUP' === (string)$dienst->ShippingCategory || ($arten && !in_array('Flat', $arten, true))) {
            continue;
        }
        // Gruppe für die Auswahlliste; was eBay sonst nennt (OTHER, NONE …), steht unter OTHER
        $gruppe = (string)$dienst->ShippingCategory;
        $dienste[$code] = [
            'value'    => $code,
            'title'    => trim((string)$dienst->Description) ?: $code,
            'category' => in_array($gruppe, ['STANDARD', 'ECONOMY', 'EXPEDITED'], true) ? $gruppe : 'OTHER',
        ];
    }
    usort($dienste, fn($a, $b) => strnatcasecmp($a['title'], $b['title']));

    $bearbeitung = [];
    foreach ($xml->DispatchTimeMaxDetails as $zeit) {
        if ((int)$zeit->DispatchTimeMax >= 0) {
            $bearbeitung[] = (int)$zeit->DispatchTimeMax;
        }
    }
    $ruecknahme = [];
    foreach ($xml->ReturnPolicyDetails->ReturnsWithin ?? [] as $frist) {
        if (preg_match('/^Days_(\d+)$/', (string)$frist->ReturnsWithinOption, $m)) {
            $ruecknahme[] = (int)$m[1];
        }
    }
    sort($bearbeitung);
    sort($ruecknahme);
    return [
        'services'      => $dienste,
        'handling_days' => array_values(array_unique($bearbeitung)),
        'return_days'   => array_values(array_unique($ruecknahme)),
        'currency'      => trim((string)(shopEbayConfig($db, $kanal)['currency'] ?? '')) ?: 'EUR',
    ];
}

/**
 * Legt Geschäftsrichtlinien mit einfachen Vorgaben bei eBay an
 *
 * Zahlung und Rücknahme nur, wenn das Konto auf dem Marktplatz des Kanals noch
 * keine hat — Vorhandenes bleibt, wie es ist. Versand je gewünschter Zeile: die
 * allgemeine Richtlinie des Kanals oder die einer Versandart (W4). Jede für
 * sich: lehnt eBay eine ab, sind die anderen trotzdem angelegt.
 *
 * @param object $db Company-Datenbankverbindung
 * @param int $kanal eBay-Kanal
 * @param array $wahl immediate_pay, return_days, return_payer (BUYER, SELLER),
 *                    shipping (Liste aus method_id, 0 = allgemein; service,
 *                    cost, 0 = kostenlos; handling_days; local_pickup =
 *                    Selbstabholung zusätzlich zum Versanddienst)
 * @return array created (Liste aus list, method_id, value, title), errors
 * @throws ApiError VALIDATION_ERROR, EBAY_API_ERROR
 */
function shopEbayCreatePolicies($db, int $kanal, array $wahl): array {
    // Eingaben zuerst, damit ein Fehler nichts halb Angelegtes hinterlässt
    $versand = [];
    foreach (is_array($wahl['shipping'] ?? null) ? $wahl['shipping'] : [] as $zeile) {
        if (!is_array($zeile) || '' === trim((string)($zeile['service'] ?? ''))) {
            continue;
        }
        if (!is_numeric($zeile['cost'] ?? null) || $zeile['cost'] < 0
            || !is_numeric($zeile['handling_days'] ?? null) || $zeile['handling_days'] < 0) {
            throw new ApiError('VALIDATION_ERROR', 'Versandkosten oder Bearbeitungszeit fehlen');
        }
        $versand[(int)($zeile['method_id'] ?? 0)] = $zeile;
    }
    $methoden = array_column($db->getAll(
        "SELECT id, description FROM shipping_method_shop WHERE id = ANY(CAST(:ids AS integer[]))",
        [':ids' => '{'.implode(',', array_keys($versand)).'}']
    ) ?: [], 'description', 'id');
    if (array_diff_key($versand, $methoden, [0 => true])) {
        throw new ApiError('VALIDATION_ERROR', 'Versandart nicht gefunden');
    }

    $stand = shopEbaySellerSetup($db, $kanal);
    if ($stand['policies_off']) {
        throw new ApiError('EBAY_API_ERROR', 'Das eBay-Konto ist noch nicht für Geschäftsrichtlinien freigeschaltet.');
    }
    if (!$stand['can_opt_in']) {
        throw new ApiError('EBAY_API_ERROR', 'Dem Zugang fehlt das Recht, Richtlinien anzulegen — bitte neu mit eBay verbinden.');
    }
    $fehlt = fn(string $liste) => !$stand[$liste] && !in_array($liste, $stand['failed'], true);
    $cfg   = shopEbayConfig($db, $kanal);

    $auftraege = [];
    if ($fehlt('payment_policies')) {
        $auftraege[] = ['payment_policies', 0, SHOP_EBAY_POLICY_NAME, ['immediatePay' => !empty($wahl['immediate_pay'])]];
    }
    if ($fehlt('return_policies')) {
        $tage = (int)($wahl['return_days'] ?? 0);
        if ($tage <= 0) {
            throw new ApiError('VALIDATION_ERROR', 'Rücknahmefrist fehlt');
        }
        $auftraege[] = ['return_policies', 0, SHOP_EBAY_POLICY_NAME, [
            'returnsAccepted'         => true,
            'returnPeriod'            => ['value' => $tage, 'unit' => 'DAY'],
            'returnShippingCostPayer' => 'SELLER' === ($wahl['return_payer'] ?? '') ? 'SELLER' : 'BUYER',
        ]];
    }
    foreach ($versand as $methode => $zeile) {
        // Höchstens 64 Zeichen; der Doppelpunkt hält eine Versandart
        // „Standard“ von der allgemeinen Richtlinie auseinander
        $name = 0 === $methode ? SHOP_EBAY_POLICY_NAME : mb_substr('OSERP: '.trim((string)$methoden[$methode]), 0, 64);
        $auftraege[] = ['fulfillment_policies', $methode, $name, [
            'handlingTime'    => ['value' => (int)$zeile['handling_days'], 'unit' => 'DAY'],
            'shippingOptions' => [[
                'optionType'       => 'DOMESTIC',
                'costType'         => 'FLAT_RATE',
                'shippingServices' => [[
                    'sortOrder'           => 1,
                    'shippingServiceCode' => trim((string)$zeile['service']),
                    'freeShipping'        => 0.0 === round((float)$zeile['cost'], 2),
                    'shippingCost'        => [
                        'value'    => number_format((float)$zeile['cost'], 2, '.', ''),
                        'currency' => trim((string)($cfg['currency'] ?? '')) ?: 'EUR',
                    ],
                ]],
            ]],
        ] + (!empty($zeile['local_pickup']) ? ['localPickup' => true] : [])];
    }

    $ergebnis = ['created' => [], 'errors' => []];
    foreach ($auftraege as [$liste, $methode, $name, $inhalt]) {
        [$pfad, , $kennung] = SHOP_EBAY_POLICIES[$liste];
        $antwort = shopEbayApi($db, $kanal, 'POST', '/sell/account/v1/'.$pfad, [
            'name'          => $name,
            'marketplaceId' => trim((string)($cfg['marketplace_id'] ?? '')) ?: 'EBAY_DE',
            'categoryTypes' => [['name' => 'ALL_EXCLUDING_MOTORS_VEHICLES']],
        ] + $inhalt);
        $id = (string)($antwort['body'][$kennung] ?? '');
        if ($antwort['status'] >= 400 || '' === $id) {
            $ergebnis['errors'][] = ($methode ? $methoden[$methode].': ' : '').shopEbayErrorMessage($antwort);
        } else {
            $ergebnis['created'][] = ['list' => $liste, 'method_id' => $methode, 'value' => $id, 'title' => $name];
        }
    }
    $ergebnis['errors'] = array_values(array_unique($ergebnis['errors']));
    return $ergebnis;
}

/**
 * Firmenadresse für den Lagerort bei eBay
 *
 * @param object $db Company-Datenbankverbindung
 * @return array company, street1, street2, zipcode, city, country (ISO-Code), complete
 */
function shopEbayCompanyAddress($db): array {
    $zeile = $db->getOne(
        "SELECT btrim(COALESCE(company, '')) AS company,
                btrim(COALESCE(address_street1, '')) AS street1,
                btrim(COALESCE(address_street2, '')) AS street2,
                btrim(COALESCE(address_zipcode, '')) AS zipcode,
                btrim(COALESCE(address_city, '')) AS city,
                COALESCE(shop_country_code(address_country), '') AS country
           FROM defaults LIMIT 1"
    ) ?: [];
    $adresse = [];
    foreach (['company', 'street1', 'street2', 'zipcode', 'city', 'country'] as $feld) {
        $adresse[$feld] = (string)($zeile[$feld] ?? '');
    }
    $adresse['complete'] = '' !== $adresse['street1'] && '' !== $adresse['zipcode']
        && '' !== $adresse['city'] && '' !== $adresse['country'];
    return $adresse;
}

/**
 * Richtlinien und Lagerorte des Verkäuferkontos als Auswahllisten
 *
 * Scheitert ein Aufruf, bleibt seine Liste leer und die Meldung von eBay steht
 * in errors — die übrigen Listen sind trotzdem brauchbar. Richtlinien liest nur,
 * wer sell.account erteilt hat („Mit eBay verbinden“); einem von Hand
 * eingetragenen Refresh-Token fehlt das Recht (scope_missing).
 *
 * policies_off: das Konto nutzt keine Geschäftsrichtlinien. policies_pending:
 * die Freischaltung ist beantragt. can_opt_in: der Zugang darf sie beantragen —
 * vor dem 16.12.2026 verbundene Kanäle haben nur das Leserecht.
 *
 * @param object $db Company-Datenbankverbindung
 * @param int $kanal eBay-Kanal
 * @return array payment_policies, return_policies, fulfillment_policies, locations, failed, errors, scope_missing,
 *               policies_off, policies_pending, can_opt_in
 * @throws ApiError EBAY_NO_CREDENTIALS, EBAY_AUTH_FAILED, EBAY_API_ERROR
 */
function shopEbaySellerSetup($db, int $kanal): array {
    $cfg   = shopEbayConfig($db, $kanal);
    $markt = trim((string)($cfg['marketplace_id'] ?? '')) ?: 'EBAY_DE';
    $ergebnis = [
        'payment_policies' => [], 'return_policies' => [], 'fulfillment_policies' => [], 'locations' => [],
        'failed' => [], 'errors' => [],
        'scope_missing' => !str_contains((string)($cfg['scopes'] ?? ''), '/sell.account'),
        'policies_off' => false, 'policies_pending' => false,
        'can_opt_in' => 1 === preg_match('#/sell\.account(\s|$)#', (string)($cfg['scopes'] ?? '')),
    ];
    $gescheitert = function (string $liste, array $antwort) use (&$ergebnis): void {
        $ergebnis['failed'][] = $liste;
        $ergebnis['errors'][] = shopEbayErrorMessage($antwort);
    };

    if (!$ergebnis['scope_missing']) {
        foreach (SHOP_EBAY_POLICIES as $liste => [$pfad, $eintraege, $kennung]) {
            $antwort = shopEbayApi($db, $kanal, 'GET', '/sell/account/v1/'.$pfad, null, ['marketplace_id' => $markt]);
            if (shopEbayPoliciesOff($antwort)) {
                // Gilt für alle drei Arten — nur noch fragen, ob schon beantragt ist
                $programme = shopEbayApi($db, $kanal, 'GET', '/sell/account/v1/program/get_opted_in_programs');
                $ergebnis['policies_off'] = true;
                $ergebnis['policies_pending'] = in_array(SHOP_EBAY_POLICY_PROGRAM,
                    array_column($programme['body']['programs'] ?? [], 'programType'), true);
                break;
            }
            if ($antwort['status'] >= 400) {
                $gescheitert($liste, $antwort);
                continue;
            }
            foreach ($antwort['body'][$eintraege] ?? [] as $richtlinie) {
                $id = (string)($richtlinie[$kennung] ?? '');
                if ('' !== $id) {
                    $ergebnis[$liste][] = ['value' => $id, 'title' => trim((string)($richtlinie['name'] ?? '')) ?: $id];
                }
            }
        }
    }

    $antwort = shopEbayApi($db, $kanal, 'GET', '/sell/inventory/v1/location', null, ['limit' => 100]);
    if ($antwort['status'] >= 400) {
        $gescheitert('locations', $antwort);
    }
    foreach ($antwort['body']['locations'] ?? [] as $ort) {
        $key = (string)($ort['merchantLocationKey'] ?? '');
        // An einem abgeschalteten Lagerort lässt sich nichts einstellen
        if ('' === $key || 'DISABLED' === ($ort['merchantLocationStatus'] ?? '')) {
            continue;
        }
        $stadt = trim((string)($ort['location']['address']['city'] ?? ''));
        $ergebnis['locations'][] = [
            'value' => $key,
            'title' => (trim((string)($ort['name'] ?? '')) ?: $key).('' !== $stadt ? ', '.$stadt : ''),
        ];
    }
    $ergebnis['errors'] = array_values(array_unique($ergebnis['errors']));
    return $ergebnis;
}

/**
 * Legt den Lagerort mit der Firmenadresse bei eBay an
 *
 * Gibt es den Lagerort von OSERP schon, bleibt er, wie er ist; abgeschaltet
 * wird er wieder eingeschaltet.
 *
 * @param object $db Company-Datenbankverbindung
 * @param int $kanal eBay-Kanal
 * @return string merchantLocationKey
 * @throws ApiError VALIDATION_ERROR ohne vollständige Firmenadresse, EBAY_API_ERROR
 */
function shopEbayCreateLocation($db, int $kanal): string {
    $pfad = '/sell/inventory/v1/location/'.SHOP_EBAY_LOCATION_KEY;
    $antwort = shopEbayApi($db, $kanal, 'GET', $pfad);
    if ($antwort['status'] < 400) {
        if ('DISABLED' === ($antwort['body']['merchantLocationStatus'] ?? '')) {
            $antwort = shopEbayApi($db, $kanal, 'POST', $pfad.'/enable');
        }
    } else {
        $adresse = shopEbayCompanyAddress($db);
        if (!$adresse['complete']) {
            throw new ApiError('VALIDATION_ERROR', 'Firmenadresse unvollständig: Straße, PLZ, Ort und Land eintragen (Firmenkonfiguration)');
        }
        $antwort = shopEbayApi($db, $kanal, 'POST', $pfad, [
            'location' => ['address' => array_filter([
                'addressLine1' => $adresse['street1'],
                'addressLine2' => $adresse['street2'],
                'postalCode'   => $adresse['zipcode'],
                'city'         => $adresse['city'],
                'country'      => $adresse['country'],
            ], fn($wert) => '' !== $wert)],
            'name'                   => $adresse['company'] ?: SHOP_EBAY_LOCATION_KEY,
            'merchantLocationStatus' => 'ENABLED',
            'locationTypes'          => ['WAREHOUSE'],
        ]);
    }
    if ($antwort['status'] >= 400) {
        throw new ApiError('EBAY_API_ERROR', 'Lagerort: '.shopEbayErrorMessage($antwort));
    }
    return SHOP_EBAY_LOCATION_KEY;
}

// ── Modul (channels/channels.php) ──

/**
 * Auftragsarten des eBay-Kanals
 *
 * @return array
 */
function shopChannelEbayJobFunctions(): array {
    return ['publish_part', 'remove_part', 'publish_all', 'remove_all'];
}

/**
 * Reagiert auf Ein- und Ausschalten des eBay-Kanals (V26)
 *
 * Aus: alle Angebote beenden. An: alle angebotenen Artikel neu einstellen.
 * Offene Aufträge der Gegenrichtung werden vorher gelöscht. Der
 * Bestellimport fragt den Schalter selbst ab (shopEbayActive).
 *
 * @param object $db Company-Datenbankverbindung
 * @param int $kanal eBay-Kanal
 * @param bool $an eingeschaltet
 * @return void
 */
function shopChannelEbaySwitched($db, int $kanal, bool $an): void {
    $db->execute(
        "DELETE FROM batchjob_hugoshop
          WHERE result IS NULL
            AND channel_id = CAST(:kanal AS integer)
            AND function = ANY(string_to_array(:gegenrichtung, ','))",
        [':kanal' => $kanal, ':gegenrichtung' => $an ? 'remove_all,remove_part' : 'publish_all,publish_part']
    );
    shopQueueJob($db, $an ? 'publish_all' : 'remove_all', '', null, $kanal);
}

/**
 * Arbeitet einen Auftrag des eBay-Kanals ab
 *
 * @param object $db Company-Datenbankverbindung
 * @param array $auftrag Zeile aus shopOpenJobs()
 * @param callable $sagen Fortschritt
 * @param callable $fehler Fehlermeldung, wird gezählt
 * @param array $bilanz Zähler des Laufs
 * @return void
 * @throws ApiError wenn ein einzelner Artikel scheitert — der Läufer vermerkt den Auftrag
 */
function shopChannelEbayRunJob($db, array $auftrag, callable $sagen, callable $fehler, array &$bilanz): void {
    $id = (int)$auftrag['id'];
    $kanal = (int)$auftrag['channel_id'];

    switch ($auftrag['function']) {
        case 'publish_part':
        case 'remove_part':
            $artikel = $db->getOne("SELECT id FROM parts WHERE partnumber = :nr", [':nr' => $auftrag['partnumber']]);
            if (!$artikel) {
                throw new ApiError('PART_NOT_FOUND', 'Artikel nicht gefunden: '.$auftrag['partnumber']);
            }
            $ergebnis = 'publish_part' === $auftrag['function']
                ? shopEbayPublishPart($db, $kanal, (int)$artikel['id'])
                : shopEbayEndPart($db, $kanal, (int)$artikel['id']);
            $sagen('eBay '.$auftrag['partnumber'].': '.$ergebnis);
            shopJobResult($db, $id, 'ok: '.$ergebnis);
            break;

        case 'publish_all':
        case 'remove_all':
            // Einstellen nur, was angeboten wird; beenden alles, was bei eBay
            // noch ein nicht beendetes Angebot hat — auch abgewählte Artikel.
            $einstellen = 'publish_all' === $auftrag['function'];
            $artikelListe = $db->getAll(
                "SELECT p.id, p.partnumber
                   FROM parts_channel_shop pc
                   JOIN parts p ON p.id = pc.parts_id
                  WHERE pc.channel_id = CAST(:kanal AS integer)
                    AND CASE WHEN :einstellen = 1 THEN pc.active
                             ELSE COALESCE(pc.sync_data ->> 'offer_id', '') <> ''
                                  AND COALESCE(pc.sync_status, '') <> 'ended' END
                  ORDER BY p.id",
                [':einstellen' => $einstellen ? 1 : 0, ':kanal' => $kanal]
            );
            $gut = 0;
            $gescheitert = 0;
            foreach ($artikelListe as $artikel) {
                try {
                    $einstellen ? shopEbayPublishPart($db, $kanal, (int)$artikel['id']) : shopEbayEndPart($db, $kanal, (int)$artikel['id']);
                    $gut++;
                } catch (ApiError $e) {
                    $gescheitert++;
                    if ($gescheitert <= SHOP_MELDUNGEN_JE_AUFTRAG) {
                        $fehler('eBay '.$artikel['partnumber'].': '.$e->getMessage());
                    }
                }
            }
            $stand = sprintf('eBay: %d %s, %d fehlgeschlagen', $gut, $einstellen ? 'eingestellt' : 'beendet', $gescheitert);
            $sagen($stand);
            shopJobResult($db, $id, ($gescheitert > 0 ? 'Fehler: ' : 'ok: ').$stand);
            break;

        default:
            $fehler('Auftrag '.$id.': unbekannte Funktion '.$auftrag['function']);
            shopJobResult($db, $id, 'Fehler: unbekannte Funktion '.$auftrag['function']);
    }
}

// ── Angebote ──

/**
 * Öffentliche Adressen der eBay-Bilder eines Artikels
 *
 * eBay holt die Bilder selbst ab, über https und die Adresse aus
 * ebay_public_host. Der Läufer kennt ohne Webanfrage keine eigene Adresse —
 * deshalb ist die Einstellung Pflicht.
 *
 * @param object $db Company-Datenbankverbindung
 * @param int $kanal eBay-Kanal — seine Bilder
 * @param int $partsId Artikel
 * @param array $cfg Ergebnis von shopEbayConfig()
 * @return array Adressen, Hauptbild zuerst
 * @throws ApiError EBAY_NO_PUBLIC_HOST
 */
function shopEbayImageUrls($db, int $kanal, int $partsId, array $cfg): array {
    $host = trim((string)($cfg['public_host'] ?? ''));
    $host = preg_replace('#^https?://#i', '', rtrim($host, '/'));
    if ('' === $host) {
        throw new ApiError('EBAY_NO_PUBLIC_HOST',
            'Öffentliche Adresse für eBay fehlt (Firmenkonfiguration → Shop → eBay)');
    }

    // Ohne eigene Bilder die des Artikels übernehmen (HugoShop, anderer
    // Kanal); dann die Fassungen im Format des Kanals bereitstellen — was
    // eBay nicht nimmt, geht im Ersatzformat hinaus
    shopChannelImagesFill($db, $partsId, $kanal);
    shopChannelImagesPrepare($db, $partsId, $kanal);
    return array_map(fn($bild) => 'https://'.$host.$bild['url'], shopChannelImages($db, $partsId, $kanal));
}

/**
 * Hält den Stand des Abgleichs an der Kanalzeile fest
 *
 * Nur sync_*, external_id und sync_data — daran lösen die Trigger keinen
 * neuen Auftrag aus.
 *
 * @param object $db Company-Datenbankverbindung
 * @param int $kanal eBay-Kanal
 * @param int $partsId Artikel
 * @param string $stand active, ended oder error
 * @param string $meldung Fehlertext, leer bei Erfolg
 * @param array $daten zusätzlich zu merken (offer_id); null-Werte löschen den Eintrag
 * @param string|null $listing Listing-Kennung, null = unverändert
 * @return void
 */
function shopEbayRecord($db, int $kanal, int $partsId, string $stand, string $meldung, array $daten = [], ?string $listing = null): void {
    $db->execute(
        "UPDATE parts_channel_shop
            SET sync_status = :stand,
                sync_error  = NULLIF(:meldung, ''),
                sync_mtime  = now(),
                sync_data   = jsonb_strip_nulls(COALESCE(sync_data, '{}'::jsonb) || :daten::jsonb),
                external_id = CASE WHEN :listing_setzen = 1 THEN :listing ELSE external_id END
          WHERE parts_id = :parts_id AND channel_id = CAST(:kanal AS integer)",
        [
            ':kanal'          => $kanal,
            ':stand'          => $stand,
            ':meldung'        => $meldung,
            ':daten'          => json_encode((object)$daten),
            ':listing_setzen' => null === $listing ? 0 : 1,
            ':listing'        => $listing,
            ':parts_id'       => $partsId,
        ]
    );
}

/**
 * Fehler festhalten und werfen
 *
 * @param object $db Company-Datenbankverbindung
 * @param int $kanal eBay-Kanal
 * @param int $partsId Artikel
 * @param string $meldung Fehlertext
 * @return never
 * @throws ApiError EBAY_LISTING_FAILED
 */
function shopEbayFail($db, int $kanal, int $partsId, string $meldung): void {
    shopEbayRecord($db, $kanal, $partsId, 'error', $meldung);
    throw new ApiError('EBAY_LISTING_FAILED', $meldung);
}

/**
 * Stellt einen Artikel bei eBay ein oder aktualisiert sein Angebot
 *
 * Inventory Item → Offer (vorhandenes wiederverwenden) → Publish. Wird der
 * Artikel im Kanal nicht (mehr) angeboten, wird das Angebot beendet.
 *
 * @param object $db Company-Datenbankverbindung
 * @param int $kanal eBay-Kanal
 * @param int $partsId Artikel
 * @return string kurzer Stand für das Auftragsergebnis
 * @throws ApiError EBAY_LISTING_FAILED mit der Meldung von eBay
 */
function shopEbayPublishPart($db, int $kanal, int $partsId): string {
    return shopEbayRecordErrors($db, $kanal, $partsId, fn() => shopEbayPublishPartNow($db, $kanal, $partsId));
}

/**
 * Führt einen Abgleich aus und hält jeden Fehler am Artikel fest
 *
 * Fehler aus den Prüfungen hält shopEbayFail() schon fest; die übrigen —
 * fehlende Zugangsdaten, eBay nicht erreichbar — kommen hier dazu, damit die
 * Artikelkarte sie zeigt.
 *
 * @param object $db Company-Datenbankverbindung
 * @param int $kanal eBay-Kanal
 * @param int $partsId Artikel
 * @param callable $abgleich Einstellen oder Beenden
 * @return string Stand
 * @throws ApiError weitergereicht
 */
function shopEbayRecordErrors($db, int $kanal, int $partsId, callable $abgleich): string {
    try {
        return $abgleich();
    } catch (ApiError $e) {
        if ('EBAY_LISTING_FAILED' !== $e->getId()) {
            shopEbayRecord($db, $kanal, $partsId, 'error', $e->getMessage());
        }
        throw $e;
    }
}

/**
 * Einstellen ohne Fehlerbuchführung — siehe shopEbayPublishPart()
 *
 * @param object $db Company-Datenbankverbindung
 * @param int $kanal eBay-Kanal
 * @param int $partsId Artikel
 * @return string
 */
function shopEbayPublishPartNow($db, int $kanal, int $partsId): string {
    $cfg = shopEbayConfig($db, $kanal);

    // Übernommenes Angebot (dev/shop-ebay.md): das bestehende ändern, kein zweites anlegen
    $alt = $db->getOne(
        "SELECT sync_data ->> 'legacy_item_id' AS item_id FROM parts_channel_shop
          WHERE parts_id = :parts_id AND channel_id = CAST(:kanal AS integer)",
        [':parts_id' => $partsId, ':kanal' => $kanal]
    );
    if ('' !== trim((string)($alt['item_id'] ?? ''))) {
        return shopEbayReviseLegacy($db, $kanal, $partsId);
    }

    // Eine Abfrage für alles, was das Angebot braucht. Der Preis kommt in der
    // Art von parts.sellprice; eBay rechnet brutto.
    $artikel = $db->getOne(
        "SELECT p.partnumber, p.part_type,
                CASE WHEN shop_part_available(p.id, c.id)
                     THEN shop_part_offer_quantity(p.id) ELSE 0 END AS menge,
                COALESCE(NULLIF(pc.title, ''), p.description) AS titel,
                COALESCE(NULLIF(pc.description, ''), p.notes, '') AS text,
                COALESCE(pc.active, false) AND c.active AS angeboten,
                COALESCE(pc.settings ->> 'category_id', '') AS kategorie,
                COALESCE(pc.settings ->> 'condition', '') AS zustand,
                COALESCE(pc.sync_data ->> 'offer_id', '') AS offer_id,
                COALESCE(pc.settings -> 'page' -> 'aspects', '[]'::jsonb) AS merkmale,
                ROUND(CASE WHEN :brutto = 1 THEN k.preis
                           ELSE k.preis * (1 + shop_tax_rate(p.buchungsgruppen_id, :zone)) END, 2) AS preis,
                -- Versand (dev/shop-versand.md, Schritt 8): Mindestabnahme als
                -- Los (W5, W10), Versandrichtlinie der ranghöchsten erlaubten
                -- Versandart mit Richtlinie (W4, Mehrfachzuordnung 2026-10-30),
                -- ausgeschlossene Lieferbedingung (W11)
                p.unit, ps.min_qty,
                -- Gebindeinhalt für den Grundpreis (shopEbayUnitAspects)
                pe.content_qty, pe.content_unit,
                (SELECT NULLIF(btrim(c.settings -> 'fulfillment_policies' ->> m.id::text), '')
                   FROM parts_shipping_method_shop pm
                   JOIN shipping_method_shop m ON m.id = pm.shipping_method_id AND m.active
                  WHERE pm.parts_id = p.id
                    -- nur im Verbund erlaubte zählen nicht: der Artikel allein versendet so nicht
                    AND NOT pm.together_only
                    AND NULLIF(btrim(c.settings -> 'fulfillment_policies' ->> m.id::text), '') IS NOT NULL
                  ORDER BY m.rank DESC, m.id
                  LIMIT 1) AS versandrichtlinie,
                -- die Lieferbedingung, die in diesem Kanal gilt: die des Artikels
                -- oder die Vorgabe des Kanals (shop_part_delivery)
                COALESCE((SELECT COALESCE(c.settings -> 'excluded_delivery_terms', '[]'::jsonb) @> to_jsonb(lz.delivery_term_id)
                            FROM shop_part_delivery(p.id, c.id) lz
                           WHERE lz.delivery_term_id IS NOT NULL), false)
                    AS lieferzeit_zu_lang
           FROM parts p
           JOIN sales_channel_shop c ON c.id = CAST(:kanal AS integer)
           LEFT JOIN parts_channel_shop pc ON pc.parts_id = p.id AND pc.channel_id = c.id
           LEFT JOIN parts_shipping_shop ps ON ps.parts_id = p.id
           LEFT JOIN parts_ext pe ON pe.parts_id = p.id
           CROSS JOIN LATERAL (SELECT shop_channel_price(p.id, c.id) AS preis) k
          WHERE p.id = :parts_id",
        [
            ':parts_id' => $partsId,
            ':kanal'    => $kanal,
            ':brutto'   => shopConfigBool($db, 'shop_tax_included') ? 1 : 0,
            ':zone'     => shopConfigValue($db, 'shop_standard_taxzone', 'Inland'),
        ]
    );
    if (!$artikel) {
        throw new ApiError('PART_NOT_FOUND', 'Artikel nicht gefunden: '.$partsId);
    }
    if (!in_array($artikel['angeboten'], [true, 't', 1, '1'], true)) {
        return shopEbayEndPartNow($db, $kanal, $partsId);
    }

    $sku = trim((string)$artikel['partnumber']);
    if ('' === $sku) {
        shopEbayFail($db, $kanal, $partsId, 'Artikel hat keine Artikelnummer (SKU erforderlich).');
    }
    // V19: Dienstleistungen haben keinen Bestand und gehören nicht zu eBay
    if ('service' === $artikel['part_type']) {
        shopEbayFail($db, $kanal, $partsId, 'Dienstleistungen werden nicht über eBay angeboten.');
    }

    // W11: eine Lieferzeit, die eBay nicht abbilden kann — nicht anbieten,
    // ein bestehendes Angebot beenden
    if (in_array($artikel['lieferzeit_zu_lang'], [true, 't', 1, '1'], true)) {
        if ('' !== $artikel['offer_id']) {
            shopEbayEndPartNow($db, $kanal, $partsId);
        }
        shopEbayFail($db, $kanal, $partsId, 'Lieferzeit zu lang für eBay (Lieferbedingung in der eBay-Kanalkarte ausgeschlossen) — nicht angeboten.');
    }

    // E13: Läuft der Artikel schon in einem nicht zugeordneten Angebot, entstünde
    // ein zweites. Hat das Einlesen ihn gerade zugeordnet, gilt das bestehende.
    if (shopEbayCheckForeignListing($db, $kanal, $partsId)) {
        return shopEbayReviseLegacy($db, $kanal, $partsId);
    }

    try {
        $bilder = shopEbayImageUrls($db, $kanal, $partsId, $cfg);
    } catch (ApiError $e) {
        shopEbayFail($db, $kanal, $partsId, $e->getMessage());
    }
    if (!$bilder) {
        shopEbayFail($db, $kanal, $partsId, 'Mindestens ein eBay-Bild ist erforderlich.');
    }

    $kategorie = '' !== $artikel['kategorie'] ? $artikel['kategorie'] : trim((string)($cfg['default_category_id'] ?? ''));
    $zustand   = '' !== $artikel['zustand'] ? $artikel['zustand'] : (trim((string)($cfg['default_condition'] ?? '')) ?: 'NEW');
    $lagerort  = trim((string)($cfg['merchant_location_key'] ?? ''));
    $zahlung   = trim((string)($cfg['payment_policy_id'] ?? ''));
    $rueckgabe = trim((string)($cfg['return_policy_id'] ?? ''));
    // W4: die Versandrichtlinie, die der Kanal der zugeordneten Versandart gibt,
    // sonst seine allgemeine
    $versand   = trim((string)($artikel['versandrichtlinie'] ?? '')) ?: trim((string)($cfg['fulfillment_policy_id'] ?? ''));
    $markt     = trim((string)($cfg['marketplace_id'] ?? '')) ?: 'EBAY_DE';
    $waehrung  = trim((string)($cfg['currency'] ?? '')) ?: 'EUR';

    $fehlt = array_keys(array_filter([
        'Kategorie' => '' === $kategorie, 'Lagerort' => '' === $lagerort, 'Zahlungsrichtlinie' => '' === $zahlung,
        'Rücknahmerichtlinie' => '' === $rueckgabe, 'Versandrichtlinie' => '' === $versand,
    ]));
    if ($fehlt) {
        shopEbayFail($db, $kanal, $partsId, 'eBay-Einstellungen unvollständig: '.implode(', ', $fehlt)
            ." (Verkaufskanal '".($cfg['name'] ?? $kanal)."').");
    }

    // V19: Menge = Bestand, bei Dropshipping-Artikeln mindestens die feste
    // Angebotsmenge. Ein neues Angebot ohne Bestand nimmt eBay nicht
    // an; ein bestehendes bleibt bei 0 als „ausverkauft" stehen, wenn im
    // eBay-Konto die Einstellung „Out-of-Stock Control" gesetzt ist.
    //
    // W5, W10: Mit Mindestabnahme wird ein Los angeboten — eBay kennt keine
    // Mindestmenge je Käufer. Preis je Los, Menge in Losen (abgerundet), der
    // Titel nennt die Losgröße; die Bestellung rechnet in Stück zurück
    // (shopEbayImportOrder).
    $los   = null !== $artikel['min_qty'] && (float)$artikel['min_qty'] > 1 ? (int)ceil((float)$artikel['min_qty']) : 1;
    $menge = intdiv((int)$artikel['menge'], $los);
    if (0 === $menge && '' === $artikel['offer_id']) {
        shopEbayFail($db, $kanal, $partsId, 1 === $los
            ? 'Kein Bestand — ein neues eBay-Angebot braucht mindestens 1 Stück.'
            : 'Zu wenig Bestand — ein neues eBay-Angebot braucht mindestens ein Los ('.$los.' Stück).');
    }

    $zusatz = $los > 1 ? ' – '.$los.' '.(trim((string)$artikel['unit']) ?: 'Stück') : '';
    $titel = mb_substr(trim((string)$artikel['titel']) ?: $sku, 0, 80 - mb_strlen($zusatz)).$zusatz;
    $text  = trim((string)$artikel['text']) ?: $titel;
    $preis = number_format((float)$artikel['preis'] * $los, 2, '.', '');
    $skuPfad = rawurlencode($sku);

    // 1. Inventory Item — Artikelmerkmale aus der Produktseite (Marke, Herstellernummer …)
    // Die Produktdaten fassen nur 4000 Zeichen; die gestaltete Beschreibung steht
    // ungekürzt im Angebot (listingDescription), das ist die, die Käufer sehen
    $produkt = ['title' => $titel, 'description' => shopEbayPlainText($text) ?: $titel, 'imageUrls' => $bilder];
    $merkmale = shopEbayUnitAspects(shopEbayAspects(json_decode((string)$artikel['merkmale'], true) ?: []),
        $artikel, $los, $markt);
    if ($merkmale) {
        $produkt['aspects'] = $merkmale;
    }
    $antwort = shopEbayApi($db, $kanal, 'PUT', '/sell/inventory/v1/inventory_item/'.$skuPfad, [
        'availability' => ['shipToLocationAvailability' => ['quantity' => $menge]],
        'condition'    => $zustand,
        'product'      => $produkt,
    ]);
    if ($antwort['status'] >= 400) {
        shopEbayFail($db, $kanal, $partsId, 'Produktdaten abgelehnt: '.shopEbayErrorMessage($antwort));
    }

    // 2. Offer — gemerktes wiederverwenden, sonst bei eBay nachsehen, sonst neu
    $angebot = [
        'sku'                 => $sku,
        'marketplaceId'       => $markt,
        'format'              => 'FIXED_PRICE',
        'availableQuantity'   => $menge,
        'categoryId'          => $kategorie,
        'listingDescription'  => $text,
        'listingPolicies'     => [
            'paymentPolicyId'     => $zahlung,
            'returnPolicyId'      => $rueckgabe,
            'fulfillmentPolicyId' => $versand,
        ],
        'pricingSummary'      => ['price' => ['currency' => $waehrung, 'value' => $preis]],
        'merchantLocationKey' => $lagerort,
    ];
    if ($los > 1) {
        $angebot['lotSize'] = $los;
    }
    $offerId = $artikel['offer_id'];
    if ('' === $offerId) {
        $vorhanden = shopEbayApi($db, $kanal, 'GET', '/sell/inventory/v1/offer', null,
            ['sku' => $sku, 'marketplace_id' => $markt, 'limit' => 1]);
        if ($vorhanden['status'] < 400 && !empty($vorhanden['body']['offers'][0]['offerId'])) {
            $offerId = (string)$vorhanden['body']['offers'][0]['offerId'];
        }
    }
    if ('' !== $offerId) {
        $antwort = shopEbayApi($db, $kanal, 'PUT', '/sell/inventory/v1/offer/'.rawurlencode($offerId), $angebot);
        if ($antwort['status'] >= 400) {
            shopEbayFail($db, $kanal, $partsId, 'Angebot (Aktualisierung) abgelehnt: '.shopEbayErrorMessage($antwort));
        }
    } else {
        $antwort = shopEbayApi($db, $kanal, 'POST', '/sell/inventory/v1/offer', $angebot);
        if ($antwort['status'] >= 400 || empty($antwort['body']['offerId'])) {
            shopEbayFail($db, $kanal, $partsId, 'Angebot abgelehnt: '.shopEbayErrorMessage($antwort));
        }
        $offerId = (string)$antwort['body']['offerId'];
    }
    shopEbayRecord($db, $kanal, $partsId, 'pending', '', ['offer_id' => $offerId]);

    // 3. Publish — bei einem schon veröffentlichten Angebot wirkt die
    // Aktualisierung oben sofort, eBay bestätigt das Publish dann erneut
    $antwort = shopEbayApi($db, $kanal, 'POST', '/sell/inventory/v1/offer/'.rawurlencode($offerId).'/publish');
    if ($antwort['status'] >= 400) {
        shopEbayFail($db, $kanal, $partsId, 'Veröffentlichen abgelehnt: '.shopEbayErrorMessage($antwort));
    }
    $listing = (string)($antwort['body']['listingId'] ?? '');
    shopEbayRecord($db, $kanal, $partsId, 'active', '', ['withdrawn' => null], '' !== $listing ? $listing : null);
    if ('' !== $listing) {
        shopEbayListPublished($db, $kanal, $partsId, $listing, [
            'sku' => $sku, 'title' => $titel, 'price' => (float)$preis, 'currency' => $waehrung,
            'quantity' => $menge, 'lot_size' => $los, 'category_id' => $kategorie, 'image_url' => (string)reset($bilder),
        ]);
    }

    return 1 === $los
        ? sprintf('eingestellt (%s EUR, %d Stück)', $preis, $menge)
        : sprintf('eingestellt (%s EUR je Los zu %d, %d Lose)', $preis, $los, $menge);
}

/**
 * Beendet das eBay-Angebot eines Artikels (withdraw)
 *
 * Ein bei eBay schon beendetes Angebot (404) gilt als beendet.
 *
 * @param object $db Company-Datenbankverbindung
 * @param int $kanal eBay-Kanal
 * @param int $partsId Artikel
 * @return string kurzer Stand
 * @throws ApiError EBAY_LISTING_FAILED
 */
function shopEbayEndPart($db, int $kanal, int $partsId): string {
    return shopEbayRecordErrors($db, $kanal, $partsId, fn() => shopEbayEndPartNow($db, $kanal, $partsId));
}

/**
 * Beenden ohne Fehlerbuchführung — siehe shopEbayEndPart()
 *
 * @param object $db Company-Datenbankverbindung
 * @param int $kanal eBay-Kanal
 * @param int $partsId Artikel
 * @return string
 */
function shopEbayEndPartNow($db, int $kanal, int $partsId): string {
    $zeile = $db->getOne(
        "SELECT COALESCE(sync_data ->> 'offer_id', '') AS offer_id,
                COALESCE(sync_data ->> 'legacy_item_id', '') AS legacy_item_id
           FROM parts_channel_shop
          WHERE parts_id = :parts_id AND channel_id = CAST(:kanal AS integer)",
        [':parts_id' => $partsId, ':kanal' => $kanal]
    );
    // Übernommene Angebote beendet OSERP nie von selbst — abgewählt heißt nur:
    // nicht mehr abgleichen. Beenden geht bei eBay selbst.
    if ('' !== (string)($zeile['legacy_item_id'] ?? '')) {
        return 'übernommenes Angebot bleibt bei eBay stehen, wird nicht mehr abgeglichen';
    }
    $offerId = (string)($zeile['offer_id'] ?? '');
    if ('' === $offerId) {
        return 'kein Angebot';
    }

    $antwort = shopEbayApi($db, $kanal, 'POST', '/sell/inventory/v1/offer/'.rawurlencode($offerId).'/withdraw');
    if ($antwort['status'] >= 400 && 404 !== $antwort['status']) {
        shopEbayFail($db, $kanal, $partsId, 'Beenden abgelehnt: '.shopEbayErrorMessage($antwort));
    }
    // Die Angebotskennung bleibt: ein Wiedereinstellen verwendet sie weiter.
    // withdrawn bleibt auch stehen, wenn ein späterer Fehler den Stand
    // überschreibt — das Wiedereinstellen wird dann wie ein neues geprüft (E13)
    shopEbayRecord($db, $kanal, $partsId, 'ended', '', ['withdrawn' => true]);
    shopEbayListEnded($db, $kanal, $partsId);
    return 'beendet';
}

// Bestellimport
require_once __DIR__.'/ebay_orders.php';
// Übernommene Angebote, Anmeldung bei eBay, Produktseiten
require_once __DIR__.'/ebay_listings.php';
