<?php
// backend/api/lib/license.php

/**
 * Servicevertrag: Lizenzschlüssel prüfen und den Stand je Funktion bestimmen
 *
 * Einige Funktionen (Werkstattplaner, Kundenportal) gehören zum Servicevertrag.
 * Der Kunde bekommt mit dem Vertrag einen Schlüssel und trägt ihn in der
 * Firmenkonfiguration ein (defaults_oserp.service_license, also je Firma).
 *
 * Der Schlüssel ist signiert (Ed25519): „OSERP1.<Daten>.<Signatur>", beide
 * Teile base64url. Die Daten sind JSON mit holder (Firmenname), features
 * (Liste, „*" = alle) und valid_until (JJJJ-MM-TT). Ausgestellt wird er mit
 * tools/oserp-license.php; dafür braucht es den privaten Schlüssel, der nie
 * im Repository liegt. Hier steht nur der öffentliche — damit lässt sich ein
 * Schlüssel prüfen, aber keiner erzeugen. Die Prüfung läuft ohne Verbindung
 * nach außen.
 *
 * Ohne gültigen Schlüssel läuft eine Funktion weiter. Nach dem Testzeitraum
 * erinnert die Oberfläche daran, dass ein Servicevertrag nötig ist (nach dem
 * Anmelden und in der Funktion selbst). Stand je Funktion:
 *   off         nicht eingeschaltet
 *   valid       Schlüssel gültig und Funktion enthalten
 *   grace       Vertrag abgelaufen, Schonfrist läuft noch — kein Hinweis
 *   trial       kein Schlüssel, Testzeitraum läuft noch — kein Hinweis
 *   unlicensed  Hinweis zeigen
 *
 * Der Testzeitraum beginnt, sobald die Funktion das erste Mal eingeschaltet
 * gesehen wird (defaults_oserp.service_trial_<funktion>). Diese Schlüssel und
 * service_license schreibt nur dieser Baustein; die allgemeinen
 * Speicherfunktionen der Firmenkonfiguration lassen sie aus
 * (serviceLicenseStripKeys).
 */

// Öffentlicher Schlüssel (Ed25519, base64) zum privaten Schlüssel des Herstellers
const SERVICE_LICENSE_PUBLIC_KEY = 'jTxaN1U2Qbtom6GxCDVXciwPuBOUvH5CJGcRh6GSFZE=';
const SERVICE_LICENSE_PREFIX     = 'OSERP1';
// Dort wird der Servicevertrag abgeschlossen
const SERVICE_LICENSE_SHOP_URL   = 'https://inter-data.de/shop/artikel/servicevertrag-opensourceerp-lxcars-lizenzschluessel/';
const SERVICE_LICENSE_TRIAL_DAYS = 30;
const SERVICE_LICENSE_GRACE_DAYS = 14;
// Funktionen, die zum Servicevertrag gehören
const SERVICE_LICENSE_FEATURES   = ['werkstattplaner', 'portal'];

/**
 * base64url ohne Füllzeichen
 *
 * @param string $raw
 * @return string
 */
function serviceLicenseB64(string $raw): string {
    return rtrim(strtr(base64_encode($raw), '+/', '-_'), '=');
}

/**
 * @param string $text base64url
 * @return string|false
 */
function serviceLicenseUnB64(string $text) {
    if (!preg_match('/^[A-Za-z0-9_-]+$/', $text)) {
        return false;
    }
    return base64_decode(strtr($text, '-_', '+/'), true);
}

/**
 * Prüft die Angaben eines Schlüssels (auch vor dem Ausstellen)
 *
 * @param mixed $payload
 * @return bool
 */
function serviceLicensePayloadOk($payload): bool {
    if (!is_array($payload) || !is_string($payload['holder'] ?? null) || trim($payload['holder']) === '') {
        return false;
    }
    if (!is_array($payload['features'] ?? null) || !$payload['features']) {
        return false;
    }
    foreach ($payload['features'] as $feature) {
        if (!is_string($feature) || !preg_match('/^(\*|[a-z][a-z0-9_]*)$/', $feature)) {
            return false;
        }
    }
    $until = $payload['valid_until'] ?? null;
    if (!is_string($until) || !preg_match('/^\d{4}-\d{2}-\d{2}$/', $until)) {
        return false;
    }
    [$y, $m, $d] = array_map('intval', explode('-', $until));
    return checkdate($m, $d, $y);
}

/**
 * Liest einen Lizenzschlüssel und prüft seine Signatur
 *
 * @param string $token Schlüssel, wie er eingetragen wurde (Leerraum und Umbrüche sind egal)
 * @return array ['state' => 'none'|'valid'|'invalid'|'unverifiable', 'payload' => array|null]
 *               valid heißt: echt. Ob er abgelaufen ist, entscheidet serviceLicenseStatus().
 */
function serviceLicenseDecode(string $token): array {
    $token = preg_replace('/\s+/', '', $token);
    if ($token === '') {
        return ['state' => 'none', 'payload' => null];
    }
    $parts = explode('.', $token);
    if (count($parts) !== 3 || $parts[0] !== SERVICE_LICENSE_PREFIX) {
        return ['state' => 'invalid', 'payload' => null];
    }
    $json = serviceLicenseUnB64($parts[1]);
    $signature = serviceLicenseUnB64($parts[2]);
    if ($json === false || $signature === false || strlen($signature) !== 64) {
        return ['state' => 'invalid', 'payload' => null];
    }
    if (!function_exists('sodium_crypto_sign_verify_detached')) {
        // PHP ohne sodium: der Schlüssel lässt sich nicht prüfen, also gilt er nicht
        return ['state' => 'unverifiable', 'payload' => null];
    }
    $public = base64_decode(SERVICE_LICENSE_PUBLIC_KEY, true);
    if ($public === false || strlen($public) !== SODIUM_CRYPTO_SIGN_PUBLICKEYBYTES
        || !sodium_crypto_sign_verify_detached($signature, $parts[0] . '.' . $parts[1], $public)) {
        return ['state' => 'invalid', 'payload' => null];
    }
    $payload = json_decode($json, true);
    if (!serviceLicensePayloadOk($payload)) {
        return ['state' => 'invalid', 'payload' => null];
    }
    return ['state' => 'valid', 'payload' => [
        'holder'      => trim($payload['holder']),
        'features'    => array_values($payload['features']),
        'valid_until' => $payload['valid_until'],
    ]];
}

/**
 * Stellt einen Lizenzschlüssel aus (nur tools/oserp-license.php — der Webserver
 * hat den privaten Schlüssel nicht)
 *
 * @param array  $payload   holder, features, valid_until
 * @param string $secretKey privater Ed25519-Schlüssel (roh, 64 Byte)
 * @return string
 */
function serviceLicenseSign(array $payload, string $secretKey): string {
    $head = SERVICE_LICENSE_PREFIX . '.' . serviceLicenseB64(json_encode($payload, JSON_UNESCAPED_UNICODE | JSON_UNESCAPED_SLASHES));
    return $head . '.' . serviceLicenseB64(sodium_crypto_sign_detached($head, $secretKey));
}

/**
 * Nimmt die Schlüssel des Servicevertrags aus einer Liste zu speichernder
 * defaults_oserp-Werte: Lizenzschlüssel und Beginn der Testzeiträume schreibt
 * nur saveServiceLicense() bzw. serviceLicenseStatus() — sonst ließe sich der
 * Testzeitraum über die allgemeine Konfiguration neu starten.
 *
 * @param array $values Schlüssel => Wert
 * @return array ohne service_license und service_trial_*
 */
function serviceLicenseStripKeys(array $values): array {
    return array_filter(
        $values,
        fn($key) => $key !== 'service_license' && strpos((string)$key, 'service_trial_') !== 0,
        ARRAY_FILTER_USE_KEY
    );
}

/**
 * Stand des Servicevertrags für die Firma: Schlüssel, Inhaber und je Funktion,
 * ob ein Hinweis fällig ist. Merkt dabei den Beginn des Testzeitraums für
 * jede Funktion, die eingeschaltet ist und noch keinen hat.
 *
 * @param object $db Firmen-Datenbank
 * @return array key_state, holder, valid_until, expired, shop_url, features[name] => [enabled, state, until]
 */
function serviceLicenseStatus($db): array {
    $tables = existingTables($db, ['defaults_oserp', 'extensions_oserp', 'website_oserp']);
    $features = [];
    foreach (SERVICE_LICENSE_FEATURES as $name) {
        $features[$name] = ['enabled' => false, 'state' => 'off', 'until' => null];
    }
    $status = ['key_state' => 'none', 'holder' => null, 'valid_until' => null, 'expired' => false,
               'licensed' => [], 'shop_url' => SERVICE_LICENSE_SHOP_URL, 'features' => $features];
    if (!in_array('defaults_oserp', $tables, true)) {
        return $status;
    }

    // Eingeschaltet? Dieselben Bedingungen wie in den Funktionen selbst
    // (planner.php: Schalter und Erweiterung LxCars; Portal: eine aktive Webseite)
    $plannerOn = in_array('extensions_oserp', $tables, true)
        ? "EXISTS (SELECT 1 FROM defaults_oserp d WHERE d.key = 'feature_werkstattplaner' AND d.value IN ('1', 'true', 't'))
           AND EXISTS (SELECT 1 FROM extensions_oserp x WHERE x.extension = 'lxcars' AND x.active)"
        : 'false';
    $portalOn = in_array('website_oserp', $tables, true)
        ? 'EXISTS (SELECT 1 FROM website_oserp w WHERE w.active)'
        : 'false';

    $row = $db->getOne(
        "WITH on_now AS (
             SELECT 'werkstattplaner' AS feature, {$plannerOn} AS enabled
             UNION ALL
             SELECT 'portal', {$portalOn}
         ),
         started AS (
             INSERT INTO defaults_oserp (key, value)
             SELECT 'service_trial_' || o.feature, current_date::text FROM on_now o WHERE o.enabled
             ON CONFLICT (key) DO NOTHING
             RETURNING key, value
         ),
         trial AS (
             SELECT key, value FROM defaults_oserp WHERE key LIKE 'service\\_trial\\_%'
             UNION ALL
             SELECT key, value FROM started
         )
         SELECT (SELECT value FROM defaults_oserp WHERE key = 'service_license') AS token,
                current_date::text AS today,
                (SELECT json_object_agg(o.feature, json_build_object(
                            'enabled', o.enabled,
                            'trial_until', (SELECT (t.value::date + :trial_days::int)::text FROM trial t
                                             WHERE t.key = 'service_trial_' || o.feature
                                               AND t.value ~ '^[0-9]{4}-[0-9]{2}-[0-9]{2}$')))
                   FROM on_now o) AS features",
        [':trial_days' => SERVICE_LICENSE_TRIAL_DAYS]
    );
    if (!$row) {
        return $status;
    }
    $today = $row['today'];
    $perFeature = json_decode($row['features'] ?? '{}', true) ?: [];

    $key = serviceLicenseDecode((string)($row['token'] ?? ''));
    $status['key_state'] = $key['state'];
    $graceUntil = null;
    if ($key['payload']) {
        $status['holder'] = $key['payload']['holder'];
        $status['valid_until'] = $key['payload']['valid_until'];
        $status['licensed'] = $key['payload']['features'];
        $status['expired'] = $today > $key['payload']['valid_until'];
        $graceUntil = date('Y-m-d', strtotime($key['payload']['valid_until'] . ' +' . SERVICE_LICENSE_GRACE_DAYS . ' days'));
    }

    foreach (SERVICE_LICENSE_FEATURES as $name) {
        $enabled = !empty($perFeature[$name]['enabled']);
        $trialUntil = $perFeature[$name]['trial_until'] ?? null;
        $included = $key['payload'] && (in_array('*', $key['payload']['features'], true) || in_array($name, $key['payload']['features'], true));
        if (!$enabled) {
            $state = 'off'; $until = null;
        } elseif ($included && !$status['expired']) {
            $state = 'valid'; $until = $key['payload']['valid_until'];
        } elseif ($included && $today <= $graceUntil) {
            $state = 'grace'; $until = $graceUntil;
        } elseif ($trialUntil !== null && $today <= $trialUntil) {
            $state = 'trial'; $until = $trialUntil;
        } else {
            $state = 'unlicensed'; $until = null;
        }
        $status['features'][$name] = ['enabled' => $enabled, 'state' => $state, 'until' => $until];
    }
    return $status;
}
