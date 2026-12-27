<?php
// backend/api/shop/lib/autorun.php
//
// Veröffentlichung von selbst: Legt eine Anfrage im ERP einen Auftrag in
// batchjob_hugoshop an — über shopQueueJob() oder über einen der Trigger, etwa
// beim Speichern eines Artikels —, startet sie am Ende den Läufer
// (tools/shop-publish.php --auto) im Hintergrund. Niemand muss dafür in die
// Auftragsliste; ein Cron-Eintrag ist nur noch für den Zahlungsabgleich und
// den täglichen Abgleich mit HugoCMS nötig.
//
// Von selbst laufen nur die Aufträge der HugoShops, also der eigenen
// Webseiten. Aufträge für eBay und Kleinanzeigen bleiben offen, bis der Cron
// oder „Jetzt ausführen“ sie abarbeitet: eine Anzeige wirkt nach außen.
//
// Dass ein Auftrag entstanden ist, vermerkt ein Trigger auf batchjob_hugoshop
// in der DB-Sitzung (oserp.shop_job_queued, company_schema.sql);
// DbhCompany::begin() leert den Vermerk zu Beginn jeder Anfrage. Hier kostet
// das eine Abfrage ohne Tabellenzugriff je Anfrage.
//
// Aufgerufen vom Verteiler (api.call.php) nach der Aktion. Die Datei lädt
// bewusst nicht die Fachschicht des Shops, sondern nur lib/publish.php: sie
// läuft in jedem Modul, und shop.php zöge Faktura, Druck und Kundenportal
// hinterher.
//
// Abschalten: shop_job_autorun = 0 in defaults_oserp. Dann bleibt es bei
// „Jetzt ausführen“ und einem Cron mit --client=<id>; --all-clients überspringt
// die Firma.

/**
 * Startet den Läufer, wenn diese Anfrage Aufträge angelegt hat
 *
 * Scheitert nie laut: die Antwort der Aktion ist schon geschrieben. Was
 * schiefging, steht im Protokoll, und die Aufträge bleiben offen in der Liste.
 *
 * @param object $db Company-Datenbankverbindung
 * @return void
 */
function shopAutoRun($db): void {
    try {
        $zeile = $db->getOne("SELECT current_setting('oserp.shop_job_queued', true) AS vorgemerkt");
        if ('1' !== (string)($zeile['vorgemerkt'] ?? '')) {
            return;
        }

        // Der Vermerk gilt nur dieser Anfrage; zugleich die Einstellung lesen
        $zeile = $db->getOne(
            "SELECT set_config('oserp.shop_job_queued', '', false) AS geleert,
                    COALESCE((SELECT lower(btrim(value)) FROM defaults_oserp WHERE key = 'shop_job_autorun'), '1') AS an"
        );
        if (!in_array((string)($zeile['an'] ?? '1'), ['1', 't', 'true', 'y', 'yes', ''], true)) {
            return;
        }

        // Die Antwort ist fertig — der Browser soll auf den Start nicht warten
        if (function_exists('fastcgi_finish_request')) {
            fastcgi_finish_request();
        }

        require_once __DIR__.'/publish.php';
        $start = shopPublishStartBackground($db, [], true);
        if ('' !== $start['fehler']) {
            writeLog('[SHOP] Veröffentlichung nicht von selbst gestartet: '.$start['fehler'], true, DLOG_WRN);
        }
    } catch (Throwable $e) {
        writeLog('[SHOP] Veröffentlichung nicht von selbst gestartet: '.$e->getMessage(), true, DLOG_WRN);
    }
}
