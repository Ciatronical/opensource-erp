<?php
// backend/api/portal/lib/customer_link.php
//
// Persönlicher Link ins Kundenportal für Nachrichten an Kunden: der
// Platzhalter {{portal_link}} (auch {portal_link}, wie {link} in der SMS) wird
// beim Versand durch eine Adresse der Webseite ersetzt.
//
//   Kunde ohne Konto   Seite „Konto freischalten“ mit einer Kennung aus
//                      portal_activation_oserp, 30 Tage gültig, einmal
//                      verwendbar. Eine noch offene Kennung des Kunden wird
//                      weiterverwendet und verlängert — die Links aus
//                      früheren Nachrichten bleiben so gültig.
//   Kunde mit Konto    Seite „Anmelden“.
//   kein Kunde,        nichts: der Platzhalter fällt weg.
//   veraltet, gesperrt
//
// Bietet die Webseite die Freischaltung nicht an (activation_enabled aus),
// führt der Link auf die Seite „Registrieren“.
//
// Eingehängt in Rundschreiben (mailingFill), WhatsApp
// (_replaceSystemPlaceholders, Vorlagen-Parameter), Telegram (tgDeliver), SMS
// (smsDeliver) und E-Mail (sendEmail). Die Datei lädt nur, was sie braucht,
// nicht das ganze Kundenportal.

require_once __DIR__.'/website.php';
require_once __DIR__.'/context.php';

/** Gültigkeit einer Kennung aus einer Nachricht, in Tagen */
const PORTAL_LINK_DAYS = 30;

/** Schreibweisen des Platzhalters */
const PORTAL_LINK_PLACEHOLDERS = ['{{portal_link}}', '{portal_link}'];

/**
 * Steht der Platzhalter im Text?
 *
 * @param string ...$texte Texte der Nachricht (Betreff, Text, HTML)
 * @return bool
 */
function portalLinkWanted(string ...$texte): bool {
    foreach ($texte as $text) {
        foreach (PORTAL_LINK_PLACEHOLDERS as $platzhalter) {
            if (str_contains($text, $platzhalter)) {
                return true;
            }
        }
    }
    return false;
}

/**
 * Die Webseite, auf die der Link führt
 *
 * Die erste eingeschaltete Webseite mit Adresse; eine mit Konto-Freischaltung
 * hat Vorrang.
 *
 * @param object $db Company-Datenbankverbindung
 * @return int website_oserp.id, 0 = keine
 */
function portalLinkWebsite($db): int {
    static $gemerkt = [];
    $schluessel = spl_object_id($db);
    if (isset($gemerkt[$schluessel])) {
        return $gemerkt[$schluessel];
    }
    $erste = 0;
    $treffer = 0;
    try {
        foreach ($db->getAll("SELECT id FROM website_oserp ORDER BY id", []) ?: [] as $zeile) {
            $id = (int)$zeile['id'];
            if (!websiteIsActive($db, $id) || '' === trim(websiteValue($db, $id, 'base_url'))) {
                continue;
            }
            if (0 === $erste) {
                $erste = $id;
            }
            if (websiteActivationEnabled($db, $id)) {
                $treffer = $id;
                break;
            }
        }
    } catch (Throwable $e) {
        // Mandant ohne Kundenportal: keine Tabelle, kein Link
        writeLog('[PORTAL] Portal-Link: keine Webseite ('.$e->getMessage().')', true, DLOG_INFO);
    }
    return $gemerkt[$schluessel] = $treffer ?: $erste;
}

/**
 * Kennung für den Link eines Kunden ohne Konto
 *
 * Eine offene, noch gültige Kennung wird verlängert und weiterverwendet.
 * Sonst entsteht eine neue; eine abgelaufene offene wird dabei entwertet
 * (Index portal_activation_oserp_offen: je Kunde eine offene Kennung). Ohne
 * eigene Transaktion — der Aufrufer kann schon in einer stehen.
 *
 * @param object $db Company-Datenbankverbindung
 * @param int $customerId Kunde
 * @param int $website Webseite, deren Seite der Link öffnet
 * @return string Kennung
 */
function portalLinkToken($db, int $customerId, int $website): string {
    $tage = (string)PORTAL_LINK_DAYS;
    $offen = $db->getOne(
        "UPDATE portal_activation_oserp
            SET expires = GREATEST(expires, NOW() + CAST(:tage || ' days' AS interval))
          WHERE customer_id = :customer_id AND used_at IS NULL AND expires > NOW()
         RETURNING uuid",
        [':customer_id' => $customerId, ':tage' => $tage]
    );
    if ($offen) {
        return (string)$offen['uuid'];
    }
    $db->getAll(
        "UPDATE portal_activation_oserp SET used_at = NOW()
          WHERE customer_id = :customer_id AND used_at IS NULL
         RETURNING uuid",
        [':customer_id' => $customerId]
    );
    $neu = $db->getOne(
        "INSERT INTO portal_activation_oserp (uuid, customer_id, website_id, phone, source, expires)
         VALUES (:uuid, :customer_id, :website, '', 'staff', NOW() + CAST(:tage || ' days' AS interval))
         RETURNING uuid",
        [':uuid' => portalNewUuid(), ':customer_id' => $customerId, ':website' => $website, ':tage' => $tage]
    );
    return (string)($neu['uuid'] ?? '');
}

/**
 * Persönlicher Link ins Kundenportal
 *
 * Scheitert nie laut: eine Nachricht soll nicht am Link hängen bleiben. Was
 * schiefging, steht im Protokoll, der Link ist dann leer.
 *
 * @param object $db Company-Datenbankverbindung
 * @param int $customerId Kunde (customer.id)
 * @return string Adresse, leer = kein Link
 */
function portalCustomerLink($db, int $customerId): string {
    static $gemerkt = [];
    if ($customerId <= 0) {
        return '';
    }
    $schluessel = spl_object_id($db).':'.$customerId;
    if (isset($gemerkt[$schluessel])) {
        return $gemerkt[$schluessel];
    }
    $link = '';
    try {
        $website = portalLinkWebsite($db);
        $kunde = $website > 0 ? $db->getOne(
            "SELECT c.user_password IS NOT NULL AND NOT COALESCE(ce.portal_guest, false) AS konto
               FROM customer c
               LEFT JOIN customer_ext ce ON ce.customer_id = c.id
              WHERE c.id = :id
                AND NOT COALESCE(c.obsolete, false)
                AND ce.portal_locked_at IS NULL",
            [':id' => $customerId]
        ) : null;
        if ($kunde) {
            if (in_array($kunde['konto'], [true, 't', 1, '1'], true)) {
                $link = websitePageUrl($db, $website, 'login_page', 'anmelden/');
            } elseif (!websiteActivationEnabled($db, $website)) {
                $link = websitePageUrl($db, $website, 'register_page', 'registrieren/');
            } else {
                $token = portalLinkToken($db, $customerId, $website);
                $link = '' === $token ? '' : websiteActivatePageUrl($db, $website, $token);
            }
        }
    } catch (Throwable $e) {
        writeLog('[PORTAL] Portal-Link für Kunde '.$customerId.' nicht erzeugt: '.$e->getMessage(), true, DLOG_WRN);
        $link = '';
    }
    return $gemerkt[$schluessel] = $link;
}

/**
 * Ersetzt den Platzhalter im Text
 *
 * Ohne Kunde oder ohne Link fällt der Platzhalter weg; eine Zeile, die nur
 * aus ihm bestand, bleibt leer stehen.
 *
 * @param object $db Company-Datenbankverbindung
 * @param string $text Nachricht
 * @param int $customerId Kunde, 0 = unbekannt
 * @return string
 */
function portalLinkFill($db, string $text, int $customerId): string {
    if (!portalLinkWanted($text)) {
        return $text;
    }
    return str_replace(PORTAL_LINK_PLACEHOLDERS, portalCustomerLink($db, $customerId), $text);
}

/**
 * Kunde zu einer E-Mail-Adresse — genau einer
 *
 * Für die E-Mail aus dem Postfach, die keinen Kunden mitbringt. Mehrere
 * Kunden mit derselben Adresse sind keiner: der Link wäre der eines anderen.
 *
 * @param object $db Company-Datenbankverbindung
 * @param string $email Adresse des Empfängers
 * @return int Kunde, 0 = keiner oder mehrere
 */
function portalLinkCustomerByEmail($db, string $email): int {
    $email = strtolower(trim($email));
    if ('' === $email || !str_contains($email, '@')) {
        return 0;
    }
    $zeile = $db->getOne(
        "SELECT count(*) AS n, min(id) AS id
           FROM customer
          WHERE lower(btrim(email)) = :email AND NOT COALESCE(obsolete, false)",
        [':email' => $email]
    );
    return 1 === (int)($zeile['n'] ?? 0) ? (int)$zeile['id'] : 0;
}
