<?php
// backend/api/oserp_config/license.php
// Servicevertrag: Stand abfragen und Lizenzschlüssel eintragen (backend/api/lib/license.php)

require_once __DIR__.'/../lib/license.php';

/**
 * Stand des Servicevertrags der Firma: Inhaber, Laufzeit und je Funktion
 * (Werkstattplaner, Kundenportal), ob der Hinweis „Servicevertrag nötig"
 * fällig ist. Beginnt dabei den Testzeitraum neu eingeschalteter Funktionen.
 *
 * @testdata {}
 */
function getServiceLicense($data) {
    resultInfo(true, 'OK', ['license' => serviceLicenseStatus(DbhCompany::begin())]);
}

/**
 * Trägt den Lizenzschlüssel des Servicevertrags ein. Ein Schlüssel mit
 * falscher Signatur wird abgelehnt und der bisherige bleibt stehen; ein
 * leerer Wert entfernt den Schlüssel.
 *
 * @param string $data['key'] Lizenzschlüssel (OSERP1.….…), leer = entfernen
 * @testdata {"key": ""}
 */
function saveServiceLicense($data) {
    $token = preg_replace('/\s+/', '', (string)($data['key'] ?? ''));
    $db = DbhCompany::begin();
    if ($token === '') {
        $db->execute("DELETE FROM defaults_oserp WHERE key = 'service_license'", []);
        resultInfo(true, 'REMOVED', ['license' => serviceLicenseStatus($db)]);
        return;
    }
    $check = serviceLicenseDecode($token);
    if ($check['state'] === 'unverifiable') {
        resultInfo(false, 'LICENSE_UNVERIFIABLE', 'Der Server kann den Schlüssel nicht prüfen (PHP-Erweiterung sodium fehlt)');
        return;
    }
    if ($check['state'] !== 'valid') {
        resultInfo(false, 'LICENSE_INVALID', 'Der Lizenzschlüssel ist ungültig');
        return;
    }
    $db->execute(
        "INSERT INTO defaults_oserp (key, value) VALUES ('service_license', :value)
         ON CONFLICT (key) DO UPDATE SET value = :value_upd, mtime = now()",
        [':value' => $token, ':value_upd' => $token]
    );
    resultInfo(true, 'SAVED', ['license' => serviceLicenseStatus($db)]);
}
