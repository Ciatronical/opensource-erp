<?php
// backend/api/shop/lib/publish.php
//
// Erzeugt die Inhaltsdateien des Shops aus parts und parts_ext.
//
// Vorlagensaetze arbeiten wie die Druckvorlagen: gespeichert wird ein Name,
// gesucht wird erst in der Kundenkopie unter <templates_dir>/shop/, dann im
// mitgelieferten Satz unter backend/templates-default/shop/.
//
// Gerendert wird wie die Mailvorlagen des Shops — PHP mit Ausgabepuffer. Die
// LaTeX-Engine der Druckaufbereitung passt hier nicht: ihre Maskierung ist auf
// LaTeX festgelegt, und die vorhandene Vorlage des Beispielshops ist PHP und
// laesst sich so fast unveraendert uebernehmen. Eine Vorlage ist damit Code —
// sie stammt wie die Druckvorlagen vom Betreiber, nicht von Benutzern.
require_once __DIR__.'/../../lib/platform.php';

/** Mitgelieferte Vorlagensaetze */
function shopTemplateMasterDir(): string {
    return dirname(__DIR__, 3).'/templates-default/shop';
}

/** Vorlagensaetze des Kunden (eigenes Repository, Pfad aus der settings.ini) */
function shopTemplateUserDir(): string {
    return OSERP_TEMPLATES_DIR.'/shop';
}

/**
 * Beschreibung eines Satzes aus theme.json
 *
 * @param string $verzeichnis Verzeichnis des Satzes
 * @return array leer, wenn es keine oder eine unbrauchbare theme.json gibt
 */
function shopTemplateInfo(string $verzeichnis): array {
    $datei = $verzeichnis.'/theme.json';
    if (!is_file($datei)) {
        return [];
    }
    $roh = json_decode((string)file_get_contents($datei), true);
    return is_array($roh) ? $roh : [];
}

/**
 * Alle verfuegbaren Vorlagensaetze
 *
 * Die Kundenkopie hat Vorrang und verdeckt einen gleichnamigen mitgelieferten
 * Satz — dieselbe Reihenfolge, in der shopTemplateDir() aufloest.
 *
 * @return array Liste aus name, title, source, hugo_theme
 */
function shopTemplateSets(): array {
    $saetze = [];

    foreach ([['default', shopTemplateMasterDir()], ['custom', shopTemplateUserDir()]] as $herkunft) {
        foreach (glob($herkunft[1].'/*', GLOB_ONLYDIR) ?: [] as $verzeichnis) {
            $name = basename($verzeichnis);
            $info = shopTemplateInfo($verzeichnis);
            $saetze[$name] = [
                'name'       => $name,
                'title'      => $info['title'] ?? $name,
                'source'     => $herkunft[0],
                'hugo_theme' => $info['hugo_theme'] ?? '',
            ];
        }
    }

    ksort($saetze);
    return array_values($saetze);
}

/**
 * Verzeichnis eines Vorlagensatzes
 *
 * Nur ein Name, kein Pfad: die Einstellung ist fuer Mitarbeiter aenderbar, und
 * mit einem Pfad liesse sich jede lesbare Datei des Servers einbinden.
 *
 * @param string $name Name des Satzes
 * @return string
 * @throws ApiError SHOP_TEMPLATE_SET_INVALID, SHOP_TEMPLATE_SET_MISSING
 */
function shopTemplateDir(string $name): string {
    if ('' === $name || '.' === $name[0] || preg_match('#[/\\\\]#', $name)) {
        throw new ApiError('SHOP_TEMPLATE_SET_INVALID', 'Unbrauchbarer Vorlagensatz: '.$name);
    }

    foreach ([shopTemplateUserDir(), shopTemplateMasterDir()] as $basis) {
        if (is_dir($basis.'/'.$name)) {
            return $basis.'/'.$name;
        }
    }

    throw new ApiError('SHOP_TEMPLATE_SET_MISSING', 'Vorlagensatz nicht gefunden: '.$name);
}

/**
 * Ein Verzeichnis unterhalb einer Wurzel, aus einem eingestellten Pfad
 *
 * Zwei Pruefungen, weil eine allein nicht reicht: '..' wird vor dem Anlegen
 * abgewiesen, und nach dem Aufloesen muss der Pfad immer noch unterhalb der
 * Wurzel liegen — sonst fuehrte eine Verknuepfung daran vorbei.
 *
 * @param string $wurzel Aufgeloeste Wurzel
 * @param string $relativ Eingestellter Pfad, relativ
 * @param bool $anlegen Fehlendes Verzeichnis anlegen
 * @return string
 * @throws ApiError SHOP_PATH_INVALID, SHOP_PATH_MISSING, SHOP_PATH_OUTSIDE_ROOT
 */
function shopPathUnder(string $wurzel, string $relativ, bool $anlegen = false): string {
    // Ein absoluter Pfad ist hier ein Missverständnis, kein Sonderfall: früher
    // fiel der Schrägstrich weg, und aus '/var/www/inhalt' wurde stillschweigend
    // '<webseite>/var/www/inhalt'. Die Meldung darüber nannte dann ein
    // Verzeichnis, das niemand eingetragen hat.
    if (str_starts_with($relativ, '/')) {
        throw new ApiError(
            'SHOP_PATH_ABSOLUTE',
            'Hier gehört ein Pfad relativ zum Webseiten-Verzeichnis hin, ohne führenden Schrägstrich: '.$relativ
        );
    }

    $relativ = trim($relativ, '/');

    if ('' !== $relativ && preg_match('#(^|/)\.\.(/|$)#', $relativ)) {
        throw new ApiError('SHOP_PATH_INVALID', 'Pfad darf nicht aus dem Webseiten-Verzeichnis herausfuehren: '.$relativ);
    }

    $ziel = '' === $relativ ? $wurzel : $wurzel.'/'.$relativ;

    if ($anlegen && !is_dir($ziel)) {
        @mkdir($ziel, 0775, true);
    }

    $echt = realpath($ziel);
    if (false === $echt) {
        throw new ApiError('SHOP_PATH_MISSING', 'Verzeichnis gibt es nicht: '.$ziel);
    }
    if ($echt !== $wurzel && !str_starts_with($echt.'/', $wurzel.'/')) {
        throw new ApiError('SHOP_PATH_OUTSIDE_ROOT', 'Verzeichnis liegt ausserhalb des Webseiten-Verzeichnisses: '.$echt);
    }

    return $echt;
}

// ── Webseite eines HugoShops (dev/shop-mehrere-kanaele.md, Schritt 3) ──
//
// Jeder HugoShop ist eine eigene Webseite in HugoCMS: Vorlagensatz, Adressen
// und HugoCMS-Zugang stehen in den Einstellungen seines Kanals. OSERP schreibt
// in seine Bereitstellung unter backend/tmp/, überträgt an HugoCMS und lässt
// dort bauen (hugocms.php). Alle Funktionen, die eine Webseite anfassen,
// bekommen deshalb die Kennung des Kanals ($kanal). Für den ganzen Mandanten
// gilt nur die Größe der Vorschaubilder.

/**
 * Grundname der Dateien, die eine Webseite unter backend/tmp/ hat
 *
 * Bereitstellung und Stand der HugoCMS-Übertragung gehören zur Webseite, nicht
 * zum Lauf — je HugoShop eigene. Vor Schritt 3 gab es sie einmal je Mandant
 * (ohne Kanal im Namen). Der älteste HugoShop übernimmt sie beim ersten Zugriff:
 * die Übertragung an HugoCMS gleicht die Bereitstellung als Abbild ab und
 * entfernt dort, was fehlt — eine neue, leere Bereitstellung räumte sonst die
 * Webseite leer.
 *
 * @param object $db Company-Datenbankverbindung
 * @param int $kanal HugoShop
 * @param string $endung Namensteil nach dem Kanal, etwa '-staging'
 * @return string absoluter Pfad
 */
function shopSiteStateFile($db, int $kanal, string $endung): string {
    $basis = substr(shopPublishStateFiles($db)['status'], 0, -strlen('.json'));
    $pfad = $basis.'-'.$kanal.$endung;

    if (!file_exists($pfad) && file_exists($basis.$endung)) {
        $aeltester = $db->getOne("SELECT min(id) AS id FROM sales_channel_shop WHERE type = 'hugoshop'");
        if ((int)($aeltester['id'] ?? 0) === $kanal) {
            @rename($basis.$endung, $pfad);
        }
    }
    return $pfad;
}

/**
 * Bereitstellung eines HugoShops
 *
 * Alles, was OSERP für die Webseite erzeugt — Produktseiten,
 * Kategorieübersicht, Paket —, landet hier, in derselben Ordnung wie im
 * Hugo-Projekt der Webseite, und geht von dort an HugoCMS (hugocms.php).
 *
 * Unter backend/tmp/, je Mandant und HugoShop — neben Sperre und Stand der
 * Veröffentlichung. Es bleibt zwischen den Läufen erhalten: Es ist das Abbild
 * dessen, was die Webseite von OSERP haben soll, und die Übertragung
 * vergleicht es jedes Mal mit HugoCMS.
 *
 * @param object $db Company-Datenbankverbindung
 * @param int $kanal HugoShop
 * @return string absoluter Pfad
 */
function shopStagingDir($db, int $kanal): string {
    // Seit dem Kundenportal gehört die Bereitstellung der Webseite
    // (portalStagingDir); die bisherige je Kanal zieht beim ersten Zugriff um
    $website = shopWebsiteOfChannel($db, $kanal);
    if ($website <= 0) {
        throw new ApiError('SHOP_WEBSITE_MISSING', 'Dem HugoShop ist keine Webseite zugeordnet (Verkaufskanäle → Webseite)');
    }
    return portalStagingDir($db, $website, shopSiteStateFile($db, $kanal, '-staging'));
}

/**
 * Was das Veröffentlichen in einem HugoShop verhindert
 *
 * Solange etwas davon fehlt, bleiben seine Aufträge offen und gelten als
 * „ausgesetzt“: der Läufer überspringt sie, statt sie scheitern zu lassen,
 * und nimmt sie mit, sobald die Einrichtung stimmt.
 *
 *   - Shop-Schlüssel fehlt (ohne ihn nimmt der Shop keine Bestellung an)
 *   - HugoCMS: Adresse ungültig oder Schlüssel fehlt
 *
 * Nur, was sich hier ohne Aufruf von HugoCMS sagen lässt — die Liste der
 * Aufträge fragt das für jeden Kanal ab. Ob HugoCMS erreichbar ist und die
 * Freigaben stimmen, prüft der Lauf selbst (shopRunJobs, shopHugoCmsGrants).
 *
 * @param object $db Company-Datenbankverbindung
 * @param int $kanal HugoShop
 * @return array Gründe als Text, leer = nichts verhindert das Veröffentlichen
 */
function shopChannelPublishBlockers($db, int $kanal): array {
    $gruende = [];
    if (shopWebsiteOfChannel($db, $kanal) <= 0) {
        return ['Dem HugoShop ist keine Webseite zugeordnet'];
    }
    if ('' === shopSiteValue($db, $kanal, 'public_key')) {
        $gruende[] = 'Schlüssel der Webseite fehlt';
    }
    $adresse = shopHugoCmsUrl(shopSiteValue($db, $kanal, 'hugocms_url'));
    if ('' !== $adresse['fehler']) {
        $gruende[] = $adresse['fehler'];
    }
    if ('' === shopSiteValue($db, $kanal, 'hugocms_key')) {
        $gruende[] = 'HugoCMS-Schlüssel der Webseite fehlt';
    }
    return $gruende;
}

/**
 * Verzeichnis der Produktseiten eines HugoShops in seiner Bereitstellung
 *
 * Wo es liegt, legt HugoCMS fest (Freigabe „Produktseiten“,
 * dev/shop-hugocms-verzeichnisse.md) — OSERP hat dafür keine eigene
 * Einstellung mehr.
 *
 * @param object $db Company-Datenbankverbindung
 * @param int $kanal HugoShop
 * @param bool $anlegen fehlendes Verzeichnis anlegen
 * @return string absoluter Pfad
 * @throws ApiError SHOP_HUGOCMS_GRANTS, SHOP_PATH_*
 */
function shopContentDir($db, int $kanal, bool $anlegen = false): string {
    return shopPathUnder(shopStagingDir($db, $kanal), shopHugoCmsGrantsRequired($db, $kanal)['contentDir'], $anlegen);
}

/**
 * Zieht die Bereitstellung den Freigaben nach
 *
 * Die Bereitstellung ist das Abbild dessen, was die Webseite von OSERP haben
 * soll. Hat ein Administrator in HugoCMS das Verzeichnis der Produktseiten
 * oder die Datei der Kategorieübersicht verlegt, liegen die Dateien hier noch
 * am alten Ort. Sie ziehen um — sonst stünden nur die Seiten der geänderten
 * Artikel am neuen Ort, und HugoCMS wiese die alten ab. HugoCMS selbst löscht
 * die Seiten am alten Ort, weil sie aus einer früheren Lieferung stammen.
 *
 * Erkannt wird ohne gespeicherten Stand: In der Bereitstellung schreibt nur
 * OSERP. Jede Markdown-Datei außerhalb des Pakets und außerhalb des
 * Verzeichnisses der Produktseiten ist eine Produktseite vom alten Ort (sie
 * liegen alle flach in ihrem Verzeichnis); jede JSON-Datei außerhalb des
 * Pakets, die nicht die Kategorieübersicht ist, deren alte Fassung. Gibt es
 * die Datei am neuen Ort schon, ist sie neuer und bleibt.
 *
 * @param object $db Company-Datenbankverbindung
 * @param int $kanal HugoShop
 * @param array $freigaben contentDir, categoryGroups, package (shopHugoCmsGrants)
 * @return array Meldungen für die Ausgabe des Laufs, leer wenn nichts umzog
 */
function shopStagingFollowGrants($db, int $kanal, array $freigaben): array {
    $wurzel = shopStagingDir($db, $kanal);
    $paket = $freigaben['package'].'/';
    $seitenZiel = $freigaben['contentDir'];
    $uebersicht = $freigaben['categoryGroups'];

    $seiten = 0;
    $uebersichtVerlegt = false;
    $alteOrte = [];
    $eintraege = new RecursiveIteratorIterator(new RecursiveDirectoryIterator($wurzel, FilesystemIterator::SKIP_DOTS));
    foreach ($eintraege as $eintrag) {
        if (!$eintrag->isFile()) {
            continue;
        }
        $pfad = str_replace('\\', '/', substr($eintrag->getPathname(), strlen($wurzel) + 1));
        $endung = strtolower(pathinfo($pfad, PATHINFO_EXTENSION));
        if (str_starts_with($pfad, $paket) || $pfad === $uebersicht) {
            continue;
        }
        if ('md' === $endung && dirname($pfad) !== $seitenZiel) {
            $ziel = shopPathUnder($wurzel, $seitenZiel, true).'/'.basename($pfad);
            $alteOrte[dirname($pfad)] = true;
        } elseif ('json' === $endung) {
            $ziel = shopPathUnder($wurzel, '.' === dirname($uebersicht) ? '' : dirname($uebersicht), true).'/'.basename($uebersicht);
            $alteOrte[dirname($pfad)] = true;
        } else {
            continue;
        }
        if (is_file($ziel)) {
            unlink($eintrag->getPathname());
        } elseif (!rename($eintrag->getPathname(), $ziel)) {
            throw new ApiError('SHOP_WRITE_FAILED', 'Bereitstellung: '.$pfad.' lässt sich nicht verschieben');
        }
        if ('md' === $endung) {
            $seiten++;
        } else {
            $uebersichtVerlegt = true;
        }
    }

    // Leer gewordene Verzeichnisse am alten Ort entfernen, von innen nach außen
    foreach (array_keys($alteOrte) as $ort) {
        for (; '.' !== $ort && '' !== $ort; $ort = dirname($ort)) {
            if (!@rmdir($wurzel.'/'.$ort)) {
                break;
            }
        }
    }

    if (!$alteOrte) {
        return [];
    }
    $teile = [];
    if ($seiten) {
        $teile[] = sprintf('%d Produktseiten nach %s/', $seiten, $seitenZiel);
    }
    if ($uebersichtVerlegt) {
        $teile[] = 'Kategorieübersicht nach '.$uebersicht;
    }
    return ['Freigaben in HugoCMS verlegt — Bereitstellung nachgezogen: '.implode(', ', $teile)
        .'. HugoCMS entfernt die Dateien am alten Ort ('.implode(', ', array_keys($alteOrte)).') bei der Übertragung.'];
}

// ── Werte fuer die Vorlage ──

/**
 * Alles, was eine Produktseite braucht
 *
 * Eine Abfrage; die Vorlage bekommt ein einziges Array statt eines Schwarms
 * von Einzelvariablen.
 *
 * @param object $db Company-Datenbankverbindung
 * @param int $kanal HugoShop — Preis, Texte, Angebot und Adressen des Kanals
 * @param int $partsId Artikel
 * @return array artikel, shop (darin taxonomy, categories_url, categories_title,
 *               category_url aus der Kanalkarte; contact_url = Kontaktseite der
 *               Webseite; images, image_urls, image_sizes
 *               gleich lang und gleich geordnet), betrieb, versand
 *               (shop_part_shipping_check: passt eine Versandart in diesem HugoShop)
 * @throws ApiError PART_NOT_FOUND
 */
function shopPageData($db, int $kanal, int $partsId): array {
    $inklusive = shopConfigBool($db, 'shop_tax_included', false) ? 1 : 0;

    // Steuersatz wie in der Faktura: Buchungsgruppe -> Steuerzone ->
    // Erloeskonto -> Steuerschluessel. Anders als dort nur Schluessel, die
    // schon gelten — ein kuenftiger Satz gehoert noch nicht auf die Seite.
    // Ohne Schluessel ist der Satz 0 und brutto gleich netto.
    //
    // Preis, Bezeichnung und Beschreibung sind die des HugoShops
    // (dev/shop-verkaufskanaele.md); ob der Artikel angeboten wird, sagt
    // seine aktive Kanalzeile.
    $zeile = $db->getOne(
        "SELECT p.id, p.partnumber,
                COALESCE(NULLIF(pc.title, ''), p.description) AS description,
                COALESCE(NULLIF(pc.description, ''), p.notes) AS notes,
                p.unit, p.ean,
                TRUNC(p.onhand) AS onhand, p.obsolete,
                shop_part_available(p.id, CAST(:kanal_verfuegbar AS integer)) AS available,
                -- lastmod der Seite: auch eine Änderung nur im Kanal (Verfügbarkeit,
                -- Titel, Aufschlag) zählt, nicht bloß die der Stammdaten
                GREATEST(COALESCE(p.mtime, p.itime), pc.mtime) AS mtime,
                COALESCE(st.rate, 0) AS taxrate,
                CASE WHEN :inklusive_netto = 1
                     THEN ROUND(k.preis / (1 + COALESCE(st.rate, 0)), 2)
                     ELSE ROUND(k.preis, 2) END AS price_net,
                CASE WHEN :inklusive_brutto = 1
                     THEN ROUND(k.preis, 2)
                     ELSE ROUND(k.preis * (1 + COALESCE(st.rate, 0)), 2) END AS price_gross,
                (COALESCE(pc.active, false) AND shop_active_channel_id(CAST(:kanal_aktiv AS integer)) IS NOT NULL) AS listed,
                -- Kategorie aus dem Sortiment (dev/shop-sortiment.md)
                (SELECT btrim(cs.name) FROM category_shop cs WHERE cs.id = pe.hugoshop_category_id) AS hugoshop_category,
                pe.hugoshop_hyperlink, pe.hugoshop_breadcrumbs,
                pe.hugoshop_images, pe.hugoshop_technical_data,
                pe.hugoshop_properties, pe.hugoshop_downloads, pe.hugoshop_extra,
                (SELECT company FROM defaults LIMIT 1) AS firma,
                (SELECT free_shipping_from FROM sales_channel_shop WHERE id = CAST(:kanal_frei AS integer)) AS free_shipping_from,
                -- Versandangaben (dev/shop-versand.md, Schritt 5): Lieferbedingung
                -- als Text für Seite und Kunden, Mindestabnahme
                -- Lieferzeit, wie sie in diesem HugoShop gilt (shop_part_delivery):
                -- Lieferbedingung des Artikels oder Vorgabe des Kanals, je
                -- nachdem, ob Dropshipping-Artikel und ob eigener Bestand
                lz.delivery_term, lz.days_min, lz.days_max,
                COALESCE(lz.dropshipping, false) AS dropshipping,
                COALESCE(lz.missing, false) AS delivery_term_missing,
                ps.min_qty,
                -- Gebindeware: Inhalt eines Stücks und Grundpreis je Einheit
                -- des Inhalts (Preisangabenverordnung), NULL = kein Gebinde
                CASE WHEN pe.content_qty > 0 AND COALESCE(btrim(pe.content_unit), '') <> '' THEN pe.content_qty END AS content_qty,
                CASE WHEN pe.content_qty > 0 THEN NULLIF(btrim(pe.content_unit), '') END AS content_unit,
                shop_part_base_price(p.id, CASE WHEN :inklusive_grund_netto = 1
                                                THEN k.preis / (1 + COALESCE(st.rate, 0))
                                                ELSE k.preis END) AS base_price_net,
                shop_part_base_price(p.id, CASE WHEN :inklusive_grund_brutto = 1
                                                THEN k.preis
                                                ELSE k.preis * (1 + COALESCE(st.rate, 0)) END) AS base_price_gross,
                -- Passt eine Versandart? Ohne passende wird nicht veröffentlicht
                (SELECT row_to_json(v) FROM shop_part_shipping_check(p.id, CAST(:kanal_versand AS integer)) v) AS versand,
                -- Artikel, die dieser ersetzt (parts_ext.successor_parts_id)
                (SELECT json_agg(v.partnumber ORDER BY v.partnumber)
                   FROM parts_ext ve JOIN parts v ON v.id = ve.parts_id
                  WHERE ve.successor_parts_id = p.id) AS predecessors
           FROM parts p
           LEFT JOIN parts_shipping_shop ps ON ps.parts_id = p.id
           LEFT JOIN LATERAL shop_part_delivery(p.id, CAST(:kanal_lieferzeit AS integer)) lz ON true
           CROSS JOIN LATERAL (SELECT shop_channel_price(p.id, CAST(:kanal_preis AS integer)) AS preis) k
           LEFT JOIN parts_channel_shop pc ON pc.parts_id = p.id
                                          AND pc.channel_id = CAST(:kanal_zeile AS integer)
           LEFT JOIN parts_ext pe ON pe.parts_id = p.id
           LEFT JOIN LATERAL (
                SELECT tx.rate
                  FROM taxzone_charts tc
                  JOIN tax_zones tz ON tz.id = tc.taxzone_id
                  JOIN taxkeys tk ON tk.chart_id = tc.income_accno_id
                  JOIN tax tx ON tx.id = tk.tax_id
                 WHERE tc.buchungsgruppen_id = p.buchungsgruppen_id
                   AND tz.description = :taxzone
                   AND tk.startdate <= current_date
                 ORDER BY tk.startdate DESC
                 LIMIT 1
           ) st ON true
          WHERE p.id = :parts_id",
        [
            ':parts_id'         => $partsId,
            ':taxzone'          => shopConfigValue($db, 'shop_standard_taxzone', 'Inland'),
            ':inklusive_netto'  => $inklusive,
            ':inklusive_brutto' => $inklusive,
            ':inklusive_grund_netto'  => $inklusive,
            ':inklusive_grund_brutto' => $inklusive,
            ':kanal_verfuegbar' => $kanal,
            ':kanal_aktiv'      => $kanal,
            ':kanal_frei'       => $kanal,
            ':kanal_preis'      => $kanal,
            ':kanal_zeile'      => $kanal,
            ':kanal_versand'    => $kanal,
            ':kanal_lieferzeit' => $kanal,
        ]
    );

    if (!$zeile) {
        throw new ApiError('PART_NOT_FOUND', 'Artikel nicht gefunden: '.$partsId);
    }

    $liste  = fn($wert) => is_array($w = json_decode((string)$wert, true)) ? $w : [];
    $wahr   = fn($wert) => true === $wert || 't' === $wert || '1' === $wert;

    $bilder         = $liste($zeile['hugoshop_images']);
    $downloads      = $liste($zeile['hugoshop_downloads']);
    $bildMuster     = shopChannelValue($db, $kanal, 'images_link');
    $vorschauMuster = shopChannelValue($db, $kanal, 'thumbnails_link');
    $downloadMuster = shopChannelValue($db, $kanal, 'downloads_link', '/downloads/%s');
    // Taxonomie und Adressen der Kategorien aus der Kanalkarte — die Vorlage
    // trägt keinen festen Pfad (shopChannelCategoryPaths)
    $kategoriePfade = shopChannelCategoryPaths($db, $kanal);

    // Kontaktseite der Webseite (contact_page, relativ zum Verzeichnis des
    // Kundenportals) — Ziel des Anfrage-Knopfs. Je Kanal einmal gelesen: ein
    // Lauf ruft diese Funktion für jeden Artikel auf.
    static $kontaktSeiten = [];
    if (!isset($kontaktSeiten[$kanal])) {
        $webseite = shopWebsiteOfChannel($db, $kanal);
        $kontaktSeiten[$kanal] = $webseite > 0 ? websitePagePath($db, $webseite, 'contact_page', 'kontakt/') : '';
    }
    $kategorie      = trim((string)($zeile['hugoshop_category'] ?? ''));
    // Adressteil der Kategorie nach der Regel des Vorlagensatzes (shopCategoryPath)
    $kategorieRegeln = shopCategoryRules(shopSiteValue($db, $kanal, 'template_set', 'standard'));
    // Maße der Produktbilder aus der Medienbibliothek: die Produktseite
    // schreibt sie als width/height, der Browser reserviert den Platz, bevor
    // das Bild geladen ist (keine Layoutverschiebung). Unbekannte Bilder: null.
    $masse          = shopMediaImageSizes($db, $bilder);

    return [
        'artikel' => [
            'id'          => (int)$zeile['id'],
            'partnumber'  => (string)$zeile['partnumber'],
            'description' => (string)$zeile['description'],
            // Bilder im Text des Editors bekommen ihre Maße nachgetragen,
            // wenn sie unter der Adresse der Medienbibliothek stehen
            'notes'       => shopHtmlImageSizes($db, (string)($zeile['notes'] ?? ''), $bildMuster),
            'unit'        => (string)($zeile['unit'] ?? ''),
            'ean'         => (string)($zeile['ean'] ?? ''),
            'sellprice'   => (float)$zeile['price_net'],
            'price_net'   => (float)$zeile['price_net'],
            'price_gross' => (float)$zeile['price_gross'],
            'taxrate'     => (float)$zeile['taxrate'],
            'onhand'      => (float)($zeile['onhand'] ?? 0),
            'obsolete'    => $wahr($zeile['obsolete']),
            // bestellbar: nicht veraltet und im HugoShop nicht als nicht
            // verfügbar markiert (shop_part_available)
            'available'   => $wahr($zeile['available']),
            // Lieferbedingung („Versandfertig in 4–8 Wochen"), leer = keine
            'delivery_term' => trim((string)($zeile['delivery_term'] ?? '')),
            // Lieferzeit in Tagen ab Bestellung (delivery_term_shop), null = nicht angegeben
            'delivery_days_min' => null === ($zeile['days_min'] ?? null) ? null : (int)$zeile['days_min'],
            'delivery_days_max' => null === ($zeile['days_max'] ?? null) ? null : (int)$zeile['days_max'],
            // Dropshipping-Artikel: der Lieferant versendet, verfügbar auch
            // ohne eigenen Bestand
            'dropshipping' => $wahr($zeile['dropshipping']),
            // Dropshipping-Artikel ohne Lieferzeit: wird nicht veröffentlicht
            'delivery_term_missing' => $wahr($zeile['delivery_term_missing']),
            // Mindestabnahme, null = keine
            'min_qty'     => null === $zeile['min_qty'] ? null : (float)$zeile['min_qty'],
            // Gebindeware: Inhalt eines Stücks (9), seine Einheit (m) und der
            // Grundpreis je Einheit; alle null, wenn der Artikel kein Gebinde ist
            'content_qty'      => null === ($zeile['content_qty'] ?? null) ? null : (float)$zeile['content_qty'],
            'content_unit'     => null === ($zeile['content_qty'] ?? null) ? null : (string)$zeile['content_unit'],
            'base_price_net'   => null === ($zeile['base_price_net'] ?? null) ? null : (float)$zeile['base_price_net'],
            'base_price_gross' => null === ($zeile['base_price_gross'] ?? null) ? null : (float)$zeile['base_price_gross'],
            // Artikelnummern, die dieser Artikel ersetzt („Nachfolger von …“)
            'predecessors' => $liste($zeile['predecessors'] ?? null),
            // Für lastmod im Front Matter — Hugo übernimmt es in die Sitemap
            'mtime'       => empty($zeile['mtime']) ? '' : (new DateTimeImmutable($zeile['mtime']))->format(DATE_ATOM),
        ],
        'shop' => [
            'listed'         => $wahr($zeile['listed']),
            'category'       => $kategorie,
            // Schlüssel im Front Matter, Adresse der Übersicht und der Seite
            // dieser Kategorie — aus der Kanalkarte (category_taxonomy, category_link)
            'taxonomy'       => $kategoriePfade['taxonomy'],
            'categories_url' => $kategoriePfade['index'],
            'categories_title' => $kategoriePfade['title'],
            'category_url'   => '' === $kategorie ? '' : shopChannelCategoryUrl($kategoriePfade, shopCategoryPath($kategorieRegeln, $kategorie)),
            // Kontaktseite der Webseite, leer ohne Webseite
            'contact_url'    => $kontaktSeiten[$kanal],
            'hyperlink'      => (string)($zeile['hugoshop_hyperlink'] ?? ''),
            'breadcrumbs'    => $liste($zeile['hugoshop_breadcrumbs']),
            'images'         => $bilder,
            'image_urls'     => array_map(fn($bild) => shopLink($bildMuster, (string)$bild), $bilder),
            // je Bild ['width' => …, 'height' => …] oder null, gleiche Reihenfolge wie images
            'image_sizes'    => array_map(fn($bild) => $masse[basename((string)$bild)] ?? null, $bilder),
            'thumbnail_url'  => $bilder ? shopLink($vorschauMuster, (string)$bilder[0]) : '',
            'technical_data' => $liste($zeile['hugoshop_technical_data']),
            'properties'     => $liste($zeile['hugoshop_properties']),
            // Zusatzdaten für den Vorlagensatz (parts_ext.hugoshop_extra), der
            // Kern reicht sie nur durch — auto-spar führt dort die Kfz-Daten
            'extra'          => $liste($zeile['hugoshop_extra'] ?? null),
            'downloads'      => $downloads,
            'download_urls'  => array_map(fn($datei) => shopLink($downloadMuster, (string)$datei), $downloads),
        ],
        'betrieb' => [
            'firma'            => (string)($zeile['firma'] ?? ''),
            'currency'         => shopConfigValue($db, 'shop_standard_currency', 'EUR'),
            'base_url'         => shopSiteValue($db, $kanal, 'base_url'),
            'products_link'    => shopChannelValue($db, $kanal, 'products_link'),
            'thumbnails_link'  => shopChannelValue($db, $kanal, 'thumbnails_link'),
            'free_shipping_from' => (float)($zeile['free_shipping_from'] ?? 0),
            'tax_included'     => shopConfigBool($db, 'shop_tax_included', false),
        ],
        'versand' => json_decode((string)($zeile['versand'] ?? ''), true) ?: ['status' => 'ok'],
    ];
}

/**
 * Versandpreise eines Artikels für die Suchmaschinendaten der Produktseite
 *
 * Je Versandzone der Bruttopreis, den der Warenkorb für diesen Artikel allein
 * berechnet (shop_part_shipping_prices: Mindestabnahme, sonst 1 Stück), mit
 * den Ländern der Zone, in die der Kanal liefert. Die Vorlage schreibt sie
 * als shippingRates ins Front Matter, das Theme gibt sie als
 * OfferShippingDetails aus (schema.org) — Google zeigt die Versandkosten
 * dann am Suchergebnis.
 *
 * Genannt wird nur, was eindeutig ist: Zonen ohne Länder („alle übrigen
 * Länder“) und Zonen, für die je nach Land oder Postleitzahl verschiedene
 * Preise gelten, bleiben weg — eine falsche Angabe schadet mehr als eine
 * fehlende. Wird nur von Vorlagen aufgerufen, die den Wert ausgeben: die
 * Abfrage kostet je Artikel einen Lauf über alle Zonen.
 *
 * @param object $db Company-Datenbankverbindung
 * @param int $kanal HugoShop
 * @param array $seite Werte aus shopPageData()
 * @return array Zeilen ['countries' => ['DE', …], 'price' => 9.4, 'method' => 'Standard']
 */
function shopPartShippingRates($db, int $kanal, array $seite): array {
    $zeilen = $db->getAll(
        "SELECT v.zone_id, v.method, v.price, v.free,
                (SELECT json_agg(zc.iso_code ORDER BY zc.iso_code)
                   FROM shipping_zone_country_shop zc
                  WHERE zc.zone_id = v.zone_id
                    AND (NOT EXISTS (SELECT 1 FROM sales_channel_country_shop cc
                                      WHERE cc.channel_id = CAST(:kanal_ohne AS integer))
                         OR EXISTS (SELECT 1 FROM sales_channel_country_shop cc
                                     WHERE cc.channel_id = CAST(:kanal_land AS integer)
                                       AND cc.iso_code = zc.iso_code))) AS laender
           FROM shop_part_shipping_prices(CAST(:parts_id AS integer), CAST(:kanal AS integer)) v
          WHERE v.status = 'ok' AND v.zone_id IS NOT NULL",
        [
            ':parts_id'   => (int)$seite['artikel']['id'],
            ':kanal'      => $kanal,
            ':kanal_ohne' => $kanal,
            ':kanal_land' => $kanal,
        ]
    ) ?: [];

    // Versandpreise stehen netto oder brutto wie die Artikelpreise
    // (shop_tax_included); netto mit dem Steuersatz des Artikels aufgeschlagen —
    // der Versand teilt als Nebenleistung den Steuersatz der Ware
    $brutto  = !empty($seite['betrieb']['tax_included']);
    $steuer  = (float)($seite['artikel']['taxrate'] ?? 0);
    $wahr    = fn($wert) => true === $wert || 't' === $wert || '1' === $wert;

    $zonen = [];
    foreach ($zeilen as $zeile) {
        $laender = json_decode((string)($zeile['laender'] ?? ''), true);
        if (!is_array($laender) || !$laender) {
            continue;
        }
        $preis = $wahr($zeile['free']) ? 0.0 : (float)$zeile['price'];
        if (!$brutto) {
            $preis = round($preis * (1 + $steuer), 2);
        }
        $zone = (int)$zeile['zone_id'];
        if (isset($zonen[$zone]) && abs($zonen[$zone]['price'] - $preis) > 0.004) {
            // verschiedene Preise in einer Zone (überlappende Zonen,
            // Postleitzahlgebiete): nicht eindeutig
            $zonen[$zone]['eindeutig'] = false;
            continue;
        }
        $zonen[$zone] = $zonen[$zone] ?? [
            'countries' => array_values(array_map('strval', $laender)),
            'price'     => $preis,
            'method'    => (string)($zeile['method'] ?? ''),
            'eindeutig' => true,
        ];
    }

    $preise = [];
    foreach ($zonen as $zone) {
        if ($zone['eindeutig']) {
            unset($zone['eindeutig']);
            $preise[] = $zone;
        }
    }
    return $preise;
}

/**
 * Meldung zur Lieferzeit eines Dropshipping-Artikels
 *
 * Ein Dropshipping-Artikel ohne ermittelbare Lieferzeit wird nicht
 * veröffentlicht (shop_part_delivery, Spalte missing): ohne eigenen Bestand
 * sagt sonst nichts, wann die Ware kommt. Die Meldung nennt den nächsten
 * Schritt.
 *
 * @param mixed $fehlt Spalte missing aus shop_part_delivery()
 * @return string leer, wenn nichts fehlt
 */
function shopDeliveryCheckText($fehlt): string {
    if (!in_array($fehlt, [true, 't', 1, '1'], true)) {
        return '';
    }
    return 'Dropshipping-Artikel ohne Lieferzeit: am Artikel eine Lieferbedingung wählen oder beim'
        .' Verkaufskanal oder in der Firmenkonfiguration (Shop) eine Lieferbedingung für'
        .' Dropshipping-Artikel vorgeben';
}

/**
 * Meldung zur Prüfung der Versandart eines Artikels
 *
 * Für Lauf, Auftragsliste und Artikelkarte: sagt, woran es liegt, mit den
 * Werten, an denen gemessen wurde.
 *
 * @param array $pruefung Zeile aus shop_part_shipping_check(): status, method,
 *              weight, length, width, height, size, girth, weightunit
 * @return string leer bei status ok
 */
function shopShippingCheckText(array $pruefung): string {
    $zahl = fn($wert) => str_replace('.', ',', rtrim(rtrim(number_format((float)$wert, 3, '.', ''), '0'), '.'));

    $werte = [];
    if ((float)($pruefung['weight'] ?? 0) > 0) {
        $werte[] = 'Gewicht '.$zahl($pruefung['weight']).' '.trim((string)($pruefung['weightunit'] ?? ''));
    }
    if (null !== ($pruefung['length'] ?? null)) {
        $werte[] = 'längste Kante '.$zahl($pruefung['length']).' cm';
    }
    if (null !== ($pruefung['width'] ?? null)) {
        $werte[] = 'Breite '.$zahl($pruefung['width']).' cm';
    }
    if (null !== ($pruefung['height'] ?? null)) {
        $werte[] = 'Höhe '.$zahl($pruefung['height']).' cm';
    }
    if (null !== ($pruefung['size'] ?? null)) {
        $werte[] = 'Größe '.$zahl($pruefung['size']).' cm';
    }
    if (null !== ($pruefung['girth'] ?? null)) {
        $werte[] = 'Gurtmaß '.$zahl($pruefung['girth']).' cm';
    }
    $gemessen = $werte ? ' ('.implode(', ', array_map('trim', $werte)).')' : '';

    switch ($pruefung['status'] ?? 'ok') {
        case 'ok':
            return '';
        case 'weight_missing':
            return 'Keine passende Versandart: Der Artikel hat kein Gewicht, die Versandarten brauchen eins';
        case 'together_only':
            return 'Der Artikel erlaubt nur Versandarten „nur zusammen mit anderen Artikeln“ ('.($pruefung['method'] ?? '')
                .') und ist allein nicht bestellbar: am Artikel mindestens eine Versandart ohne dieses Kennzeichen erlauben';
        case 'assigned_unfit':
            return 'Die zugeordnete Versandart „'.($pruefung['method'] ?? '').'“ passt nicht'.$gemessen
                .' oder hat für diesen HugoShop keine Preisstufe';
        default:
            return 'Keine passende Versandart'.$gemessen
                .': Grenzen und Preisstufen der Versandarten für diesen HugoShop prüfen';
    }
}

// ── Hilfen fuer die Vorlagen ──

/** Text als YAML-Zeichenkette, mit Anfuehrungszeichen */
function shopYaml($wert): string {
    $text = str_replace(["\r\n", "\r", "\n"], ' ', (string)$wert);
    return '"'.str_replace(['\\', '"'], ['\\\\', '\\"'], $text).'"';
}

/** Liste als einzeilige YAML-Folge */
function shopYamlList(array $werte): string {
    return '[ '.implode(', ', array_map('shopYaml', $werte)).' ]';
}

/**
 * Maße von Bildern der Medienbibliothek (media_shop)
 *
 * @param object $db Company-Datenbankverbindung
 * @param array $namen Dateinamen, auch mit Pfad — verglichen wird der Dateiname
 * @return array Dateiname => ['width' => int, 'height' => int]; nur Bilder mit bekannten Maßen
 */
function shopMediaImageSizes($db, array $namen): array {
    $namen = array_values(array_unique(array_filter(
        array_map(fn($name) => basename((string)$name), $namen),
        fn($name) => '' !== $name
    )));
    if (!$namen) {
        return [];
    }
    $zeilen = $db->getAll(
        "SELECT filename, width, height
           FROM media_shop
          WHERE kind = 'image' AND width > 0 AND height > 0
            AND filename IN (SELECT jsonb_array_elements_text(CAST(:namen AS jsonb)))",
        [':namen' => json_encode($namen)]
    ) ?: [];

    $masse = [];
    foreach ($zeilen as $zeile) {
        $masse[$zeile['filename']] = ['width' => (int)$zeile['width'], 'height' => (int)$zeile['height']];
    }
    return $masse;
}

/**
 * Trägt width und height in <img>-Tags eines HTML-Textes nach
 *
 * Für Bilder der Medienbibliothek, die der Editor ohne Maße eingefügt hat:
 * ihr Pfad muss dem Adressmuster der Bilder des Kanals (images_link, mit %s
 * für den Namen) entsprechen; ein gleichnamiges Bild an anderer Stelle
 * bekommt nichts. Tags mit width, height oder style bleiben unverändert —
 * eine Angabe des Editors (etwa width: 50%) soll nicht mit nachgetragenen
 * Maßen kollidieren.
 *
 * @param object $db Company-Datenbankverbindung
 * @param string $html Text aus dem Editor
 * @param string $muster Adressmuster der Bilder mit %s; leer = nichts nachtragen
 * @return string Text mit ergänzten Maßen
 */
function shopHtmlImageSizes($db, string $html, string $muster): string {
    if ('' === $muster || false === strpos($muster, '%s') || false === stripos($html, '<img')) {
        return $html;
    }
    if (!preg_match_all('/<img\b[^>]*>/i', $html, $treffer)) {
        return $html;
    }

    // Pfad einer Adresse, entschlüsselt — Host und Abfrage zählen nicht
    $pfad = fn(string $adresse): string => rawurldecode((string)parse_url($adresse, PHP_URL_PATH));
    $bibliothek = $pfad($muster);

    // Dateiname, wenn das Bild unter der Adresse der Bibliothek steht
    $name = function (string $tag) use ($pfad, $bibliothek): string {
        if (!preg_match('/\bsrc\s*=\s*(["\'])(.*?)\1/i', $tag, $src)) {
            return '';
        }
        $datei = basename($pfad(html_entity_decode($src[2], ENT_QUOTES | ENT_HTML5, 'UTF-8')));
        if ('' === $datei || str_replace('%s', $datei, $bibliothek) !== $pfad(html_entity_decode($src[2], ENT_QUOTES | ENT_HTML5, 'UTF-8'))) {
            return '';
        }
        return $datei;
    };

    $offen = [];
    foreach ($treffer[0] as $tag) {
        if (preg_match('/\s(width|height|style)\s*=/i', $tag)) {
            continue;
        }
        $datei = $name($tag);
        if ('' !== $datei) {
            $offen[$tag] = $datei;
        }
    }
    if (!$offen) {
        return $html;
    }
    $masse = shopMediaImageSizes($db, array_values($offen));
    if (!$masse) {
        return $html;
    }

    $ersatz = [];
    foreach ($offen as $tag => $datei) {
        if (!isset($masse[$datei])) {
            continue;
        }
        $ersatz[$tag] = preg_replace(
            '/\s*\/?>$/',
            sprintf(' width="%d" height="%d"$0', $masse[$datei]['width'], $masse[$datei]['height']),
            $tag,
            1
        );
    }
    return $ersatz ? strtr($html, $ersatz) : $html;
}

/** Geldbetrag fuer die Anzeige: deutsches Zahlenformat */
function shopMoney($wert): string {
    return number_format((float)$wert, 2, ',', '.');
}

/**
 * Grundpreis eines Gebindeartikels für die Anzeige („9,98 EUR / m“), leer,
 * wenn der Artikel kein Gebinde ist. Die Einheit ist noch nicht HTML-geschützt.
 *
 * @param array $artikel artikel aus shopPageData()
 * @param string $waehrung Währung der Seite
 * @param bool $brutto true: Grundpreis inkl. Steuer, false: ohne
 * @return string
 */
function shopBasePriceText(array $artikel, string $waehrung, bool $brutto = true): string {
    $preis = $artikel[$brutto ? 'base_price_gross' : 'base_price_net'] ?? null;
    if (null === $preis || '' === (string)($artikel['content_unit'] ?? '')) {
        return '';
    }
    return shopMoney($preis).' '.$waehrung.' / '.$artikel['content_unit'];
}

/**
 * Gebindeinhalt in den Maßeinheiten der Abnehmer außerhalb des ERP
 *
 * Suchmaschinen (strukturierte Daten, Offer.priceSpecification.referenceQuantity)
 * und eBay (UnitInfo) rechnen den Grundpreis selbst aus Preis und Inhalt und
 * kennen dafür nur feste Einheiten. Übersetzt wird die Einheit des Inhalts
 * (units.name); die Schreibweise darf abweichen (m2, qm, Liter).
 *
 *   schema  Inhalt und Bezugsmenge mit den Einheiten aus Googles
 *           „Unit pricing measure“: value, unit, base_value, base_unit
 *   ebay    Maßeinheit (Kg, L, M, M2, M3) und Anzahl der Einheiten; kleinere
 *           Einheiten lässt eBay seit 28.05.2022 nicht mehr zu — Gramm und
 *           Milliliter werden in Kilogramm und Liter umgerechnet
 *
 * Beide sind null, wenn der Artikel kein Gebinde ist oder die Einheit dort
 * keine Entsprechung hat (Stck, Std …) — dann bleibt die Angabe weg.
 *
 * @param array $artikel artikel aus shopPageData() bzw. content_qty, content_unit
 * @return array schema, ebay
 */
function shopUnitPricing(array $artikel): array {
    $menge = (float)($artikel['content_qty'] ?? 0);
    $einheit = mb_strtolower(trim((string)($artikel['content_unit'] ?? '')));
    $einheit = strtr($einheit, ['²' => '2', '³' => '3', ' ' => '', '.' => '']);
    $einheit = ['qm' => 'm2', 'cbm' => 'm3', 'liter' => 'l', 'lfm' => 'm', 'mtr' => 'm', 'meter' => 'm'][$einheit] ?? $einheit;

    // Einheit => [Einheit der strukturierten Daten, Maßeinheit bei eBay, Teiler für deren Anzahl]
    $tafel = [
        'm'  => ['m', 'M', 1],
        'm2' => ['sqm', 'M2', 1],
        'm3' => ['cbm', 'M3', 1],
        'kg' => ['kg', 'Kg', 1],
        'g'  => ['g', 'Kg', 1000],
        'mg' => ['mg', 'Kg', 1000000],
        't'  => ['kg', 'Kg', 0.001],
        'l'  => ['l', 'L', 1],
        'ml' => ['ml', 'L', 1000],
    ];
    if ($menge <= 0 || !isset($tafel[$einheit])) {
        return ['schema' => null, 'ebay' => null];
    }
    [$schema, $ebay, $teiler] = $tafel[$einheit];
    // Tonnen gibt es draußen nicht: in Kilogramm umgerechnet
    $inhalt = 't' === $einheit ? $menge * 1000 : $menge;
    // Bezugsmenge wie auf der Seite: 1 m, 1 kg — bei Gramm und Milliliter 100
    $bezug = in_array($einheit, ['g', 'ml'], true) ? 100 : 1;

    return [
        'schema' => ['value' => $inhalt, 'unit' => $schema, 'base_value' => $bezug, 'base_unit' => $schema],
        'ebay'   => ['type' => $ebay, 'quantity' => $menge / $teiler],
    ];
}

/**
 * Gebindeinhalt als Block für das Front Matter der Produktseite
 *
 * Das Layout der Webseite baut daraus in den strukturierten Daten
 * Offer.priceSpecification.referenceQuantity (Grundpreis für Suchmaschinen):
 *
 *   unitPricing:
 *     value: 9
 *     unitCode: "m"
 *     baseValue: 1
 *     baseUnitCode: "m"
 *
 * Beginnt mit einem Zeilenumbruch und endet ohne: die Vorlage hängt den Aufruf
 * unmittelbar an eine Zeile an, deren Umbruch PHP nach dem Tag schluckt. Ohne
 * Gebinde leer — die Seiten der übrigen Artikel bleiben Byte für Byte gleich.
 *
 * @param array $artikel artikel aus shopPageData()
 * @return string
 */
function shopUnitPricingYaml(array $artikel): string {
    $angabe = shopUnitPricing($artikel)['schema'];
    if (null === $angabe) {
        return '';
    }
    $zahl = fn($wert) => rtrim(rtrim(number_format((float)$wert, 5, '.', ''), '0'), '.');
    return "\nunitPricing:"
         ."\n  value: ".$zahl($angabe['value'])
         ."\n  unitCode: ".shopYaml($angabe['unit'])
         ."\n  baseValue: ".$zahl($angabe['base_value'])
         ."\n  baseUnitCode: ".shopYaml($angabe['base_unit']);
}

/** Menge für die Anzeige: deutsches Zahlenformat, ohne überflüssige Nullen (10, 2,5) */
function shopQuantity($wert): string {
    return rtrim(rtrim(number_format((float)$wert, 3, ',', '.'), '0'), ',');
}

/** Zahl mit Punkt als Dezimaltrenner — Front Matter ist keine Anzeige */
function shopNumber($wert, int $stellen = 2): string {
    return number_format((float)$wert, $stellen, '.', '');
}

// ── Rendern und Schreiben ──

/**
 * Dateiname der Seite
 *
 * Aus der eingetragenen Produktseite, ersatzweise der Artikelnummer. basename()
 * haelt den Namen im Zielverzeichnis: die Eingabe stammt aus der Artikelmaske.
 *
 * @param array $seite Werte aus shopPageData()
 * @return string
 */
function shopPageFileName(array $seite): string {
    // Derselbe Name, unter dem Warenkorb, Bestellungen und Suche die Seite
    // verlinken (shopPageSlug, shopChannelLink)
    $name = shopPageSlug((string)$seite['shop']['hyperlink'], (string)$seite['artikel']['partnumber']);

    if ('' === $name) {
        throw new ApiError('SHOP_PAGE_NAME_MISSING', 'Weder Produktseite noch Artikelnummer gesetzt');
    }
    return $name.'.md';
}

/**
 * Rendert eine Seite mit dem eingestellten Vorlagensatz
 *
 * Bringt der Satz die Vorlage nicht mit, gilt die des mitgelieferten Satzes
 * standard — wie beim Webseiten-Paket und den Regeln der Kategorieübersicht.
 * Ein eigener Satz besteht so nur aus dem, was er ändert.
 *
 * @param object $db Company-Datenbankverbindung
 * @param int $kanal HugoShop — sein Vorlagensatz
 * @param array $seite Werte aus shopPageData()
 * @param string $ausgabe Vorlage ohne Endung, z.B. 'product'
 * @return string
 * @throws ApiError SHOP_TEMPLATE_MISSING
 */
function shopRenderPage($db, int $kanal, array $seite, string $ausgabe = 'product'): string {
    $verzeichnis = shopTemplateDir(shopSiteValue($db, $kanal, 'template_set', 'standard'));
    $name = basename($ausgabe).'.md.php';

    $vorlage = $verzeichnis.'/'.$name;
    if (!is_file($vorlage)) {
        $vorlage = shopTemplateMasterDir().'/standard/'.$name;
    }
    if (!is_file($vorlage)) {
        throw new ApiError('SHOP_TEMPLATE_MISSING', 'Vorlage fehlt im Satz: '.$name);
    }

    // Eigene Hilfen des Satzes, falls vorhanden
    $hilfen = $verzeichnis.'/_helpers.php';
    if (is_file($hilfen)) {
        require_once $hilfen;
    }

    ob_start();
    include $vorlage;   // sieht $seite und $verzeichnis
    return (string)ob_get_clean();
}

/**
 * Was die Veröffentlichung einer Produktseite verhindert
 *
 * Keine passende Versandart (shop_part_shipping_check) oder ein
 * Dropshipping-Artikel ohne Lieferzeit (shop_part_delivery).
 *
 * @param array $seite Werte aus shopPageData()
 * @return string Meldung, leer = nichts
 */
function shopPageBlocker(array $seite): string {
    $grund = shopShippingCheckText($seite['versand']);
    return '' !== $grund ? $grund : shopDeliveryCheckText($seite['artikel']['delivery_term_missing']);
}

/**
 * Schreibt die Produktseite eines Artikels
 *
 * @param object $db Company-Datenbankverbindung
 * @param int $kanal HugoShop, in dessen Webseite die Seite kommt
 * @param int $partsId Artikel
 * Ohne passende Versandart (shop_part_shipping_check) und bei einem
 * Dropshipping-Artikel ohne Lieferzeit (shop_part_delivery) wird nicht
 * veröffentlicht: Gibt es die Seite schon, wird sie als Entwurf neu
 * geschrieben — Hugo nimmt sie dann aus der Webseite, und kein Kunde legt den
 * Artikel mehr in einen Warenkorb, der an der Kasse scheitert. Danach scheitert
 * der Auftrag mit der Meldung: SHIPPING_UNFIT_DRAFT, wenn eine Seite zum
 * Entwurf wurde (der Lauf muss dann bauen), sonst SHIPPING_UNFIT.
 *
 * @param bool $entwurf als Entwurf schreiben (V16) — ohne Prüfung der Versandart
 * @return array file, bytes
 * @throws ApiError SHOP_WRITE_FAILED, SHIPPING_UNFIT, SHIPPING_UNFIT_DRAFT
 */
function shopWriteProductPage($db, int $kanal, int $partsId, bool $entwurf = false): array {
    $seite = shopPageData($db, $kanal, $partsId);
    $versandFehler = $entwurf ? '' : shopPageBlocker($seite);
    $datei = shopContentDir($db, $kanal, true).'/'.shopPageFileName($seite);

    if ('' !== $versandFehler && !is_file($datei)) {
        throw new ApiError('SHIPPING_UNFIT', $versandFehler);
    }

    $inhalt = shopRenderPage($db, $kanal, $seite);
    if ($entwurf || '' !== $versandFehler) {
        $inhalt = shopPageAsDraft($inhalt);
    }
    // Die Seite nennt ihren Artikel: Nach einer Umbenennung findet der Lauf so
    // zur Seite unter dem alten Namen die neue (shopChannelHugoshopOldPages)
    $inhalt = shopPageFrontMatter($inhalt, [SHOP_PAGE_PART_KEY => (string)$partsId]) ?? $inhalt;

    $geschrieben = file_put_contents($datei, $inhalt, LOCK_EX);
    if (false === $geschrieben) {
        throw new ApiError('SHOP_WRITE_FAILED', 'Datei nicht schreibbar: '.$datei);
    }

    if ('' !== $versandFehler) {
        throw new ApiError('SHIPPING_UNFIT_DRAFT', $versandFehler.' — die bisherige Seite ist jetzt ein Entwurf');
    }

    return ['file' => $datei, 'bytes' => $geschrieben];
}

/**
 * Macht aus einer gerenderten Seite einen Entwurf
 *
 * Setzt im Front Matter draft: true. Hugo veröffentlicht Entwürfe nicht —
 * HugoCMS baut nicht mit --buildDrafts. Die Datei bleibt stehen und wird
 * beim Einschalten des HugoShops durch publish_all ersetzt
 * (V16).
 *
 * @param string $inhalt Seite mit YAML-Front-Matter zwischen zwei ---
 * @return string
 * @throws ApiError SHOP_PAGE_NO_FRONT_MATTER wenn die Seite keines hat
 */
function shopPageAsDraft(string $inhalt): string {
    return shopPageFrontMatter($inhalt, ['draft' => 'true'])
        ?? throw new ApiError('SHOP_PAGE_NO_FRONT_MATTER', 'Die Seite hat kein Front Matter — als Entwurf nicht markierbar');
}

/** Front Matter jeder Produktseite: parts.id ihres Artikels */
const SHOP_PAGE_PART_KEY = 'oserp_parts_id';

/**
 * Setzt oder entfernt Angaben der obersten Ebene im Front Matter
 *
 * Eine vorhandene Angabe entfällt samt ihren eingerückten Folgezeilen; die
 * neuen stehen am Anfang. Geändert wird hier statt in der Vorlage: so gilt es
 * für jeden Vorlagensatz, auch für Kundenkopien.
 *
 * @param string $inhalt Seite mit YAML-Front-Matter zwischen zwei ---
 * @param array $werte Schlüssel => fertiges YAML; null entfernt die Angabe
 * @return string|null null, wenn die Seite kein Front Matter hat
 */
function shopPageFrontMatter(string $inhalt, array $werte): ?string {
    if (!preg_match('/\A(\s*---\R)(.*?)(\R---)/s', $inhalt, $treffer, PREG_OFFSET_CAPTURE)) {
        return null;
    }
    $kopf = $treffer[2][0];
    $neu = '';
    foreach ($werte as $schluessel => $wert) {
        $kopf = preg_replace('/^'.preg_quote($schluessel, '/').'[ \t]*:[^\n]*(?:\n(?:[ \t]+|-[ \t])[^\n]*)*(?:\n|\z)/m', '', $kopf);
        if (null !== $wert) {
            $neu .= $schluessel.': '.$wert."\n";
        }
    }
    return substr($inhalt, 0, $treffer[2][1]).$neu.$kopf.substr($inhalt, $treffer[3][1]);
}

/**
 * Artikel, zu dem eine Produktseite der Bereitstellung gehört
 *
 * @param string $datei absoluter Pfad
 * @return int parts.id, 0 = unbekannt (vor 2026-12-16 geschrieben)
 */
function shopPagePartId(string $datei): int {
    $inhalt = (string)file_get_contents($datei);
    return preg_match('/\A\s*---\R(.*?)\R---/s', $inhalt, $kopf)
        && preg_match('/^'.SHOP_PAGE_PART_KEY.':[ \t]*(\d+)/m', $kopf[1], $treffer) ? (int)$treffer[1] : 0;
}

/**
 * Trägt in eine Seite ohne Angabe ihren Artikel ein
 *
 * Für Seiten von vor 2026-12-16: Ihren Artikel kennt nur der Auftrag der
 * Umbenennung. Eine vorhandene Angabe bleibt — den Namen kann inzwischen ein
 * anderer Artikel tragen.
 *
 * @param object $db Company-Datenbankverbindung
 * @param int $kanal HugoShop
 * @param string $dateiname Dateiname ohne Pfad
 * @param int $partsId Artikel
 * @return bool true, wenn es die Seite gibt
 * @throws ApiError SHOP_WRITE_FAILED
 */
function shopPageClaim($db, int $kanal, string $dateiname, int $partsId): bool {
    $datei = shopContentDir($db, $kanal).'/'.basename($dateiname);
    if (!is_file($datei)) {
        return false;
    }
    if (0 === shopPagePartId($datei)) {
        $inhalt = shopPageFrontMatter((string)file_get_contents($datei), [SHOP_PAGE_PART_KEY => (string)$partsId]);
        if (null !== $inhalt && false === file_put_contents($datei, $inhalt, LOCK_EX)) {
            throw new ApiError('SHOP_WRITE_FAILED', 'Datei nicht schreibbar: '.$datei);
        }
    }
    return true;
}

/**
 * Seite unter einem früheren Namen, abgeleitet aus der heutigen
 *
 * Korrigierte Seiten werden im Shop nie gelöscht: Die alte Adresse steht in
 * Suchmaschinen und Lesezeichen. Sie zeigt weiter den Artikel, mit heutigem
 * Text und Preis, und nennt über canonical die neue Adresse. Hugo rendert sie
 * (render), führt sie aber in keiner Sammlung (list) — damit fehlt sie in
 * Sitemap, Kategorien und Übersichten. Kein noindex und kein
 * sitemap.disable: noindex widerspräche dem canonical.
 *
 * Den Wert von canonical gibt die Webseite aus (.Params.canonical in ihrem
 * head.html, dev/shop-betrieb.md).
 *
 * @param string $inhalt heutige Produktseite
 * @param string $adresse ihre vollständige Adresse
 * @param string $bauschluessel build oder _build (portalHugoBuildKey)
 * @return string
 * @throws ApiError SHOP_PAGE_NO_FRONT_MATTER
 */
function shopPageAsMoved(string $inhalt, string $adresse, string $bauschluessel): string {
    return shopPageFrontMatter($inhalt, [
        'canonical'    => shopYaml($adresse),
        $bauschluessel => '{list: never, render: always}',
        // Eigene Adressangaben zeigten auf die neue Seite
        'url'          => null,
        'slug'         => null,
        'aliases'      => null,
    ]) ?? throw new ApiError('SHOP_PAGE_NO_FRONT_MATTER', 'Die Seite hat kein Front Matter — Verweis auf die neue Adresse nicht möglich');
}

/** Layout einer weiterleitenden Produktseite (layouts/_default im Webseiten-Paket) */
const SHOP_PAGE_FORWARD_LAYOUT = 'oserp-weiterleitung';

/**
 * Produktseite eines ersetzten Artikels: leitet auf die des Nachfolgers weiter
 *
 * Anders als bei einer Umbenennung ist der Nachfolger ein anderes Produkt —
 * der Besucher soll dort ankommen, nicht den alten Artikel sehen. Das Layout
 * des Webseiten-Pakets leitet sofort weiter; Suchmaschinen werten das wie
 * eine dauerhafte Umleitung. Kennt die Webseite das Layout nicht, zeigt sie
 * den Hinweis mit dem Link. In Sitemap und Kategorien fehlt die Seite wie in
 * shopPageAsMoved().
 *
 * @param int $partsId ersetzter Artikel
 * @param string $titel Bezeichnung des Nachfolgers
 * @param string $adresse vollständige Adresse seiner Seite
 * @param string $bauschluessel build oder _build (portalHugoBuildKey)
 * @return string
 */
function shopPageAsForward(int $partsId, string $titel, string $adresse, string $bauschluessel): string {
    $schutz = fn(string $wert) => htmlspecialchars($wert, ENT_QUOTES | ENT_SUBSTITUTE, 'UTF-8', false);
    return "---\n"
        .'title: '.shopYaml($titel)."\n"
        .'canonical: '.shopYaml($adresse)."\n"
        .'layout: '.SHOP_PAGE_FORWARD_LAYOUT."\n"
        ."type: produkt\n"
        .$bauschluessel.": {list: never, render: always}\n"
        .SHOP_PAGE_PART_KEY.': '.$partsId."\n"
        ."---\n\n"
        .'<p>Dieser Artikel wurde ersetzt durch: <a href="'.$schutz($adresse).'">'.$schutz($titel)."</a></p>\n";
}

/**
 * Leitet diese Produktseite auf einen Nachfolger weiter?
 *
 * @param string $inhalt Inhalt der Seite
 * @return bool
 */
function shopPageIsForward(string $inhalt): bool {
    return 1 === preg_match('/\A\s*---\R(?:(?!---).*\R)*layout: '.SHOP_PAGE_FORWARD_LAYOUT.'\R/', $inhalt);
}

/**
 * Vollständige Adresse einer Produktseite
 *
 * @param object $db Company-Datenbankverbindung
 * @param int $kanal HugoShop — base_url seiner Webseite, products_link
 * @param string $dateiname Dateiname der Seite (shopPageFileName)
 * @return string leer ohne Muster; ohne base_url nur der Pfad
 */
function shopPageUrl($db, int $kanal, string $dateiname): string {
    $link = shopChannelLink($db, $kanal, 'products_link', basename($dateiname, '.md'));
    $basis = rtrim(shopSiteValue($db, $kanal, 'base_url'), '/');
    return '' === $link || '' === $basis || preg_match('#^https?://#i', $link) ? $link : $basis.'/'.ltrim($link, '/');
}

// ── Webseiten-Paket ──
//
// Das Paket gehört seit dem Kundenportal dem Kern (backend/api/portal/lib/
// kit.php): Grundlage ist das Paket des Portals (Partials, Shortcodes der
// Kern-Widgets, Weiterleiter, 404-Seite, Bündel), darüber legt der Shop die
// Shortcodes und Partials seiner Widgets (Haken publish_files in
// lib/portal_hooks.php) — aus dem mitgelieferten Satz standard und dem
// gewählten Satz der Webseite. Der Läufer spiegelt es nach oserp-portal/ der
// Bereitstellung; die Übertragung bringt es in die Webseite. Die Webseite
// hängt die Unterordner NACH ihren eigenen ein — so behalten ihre
// Übersteuerungen Vorrang.
//
// Der Name ist fest: der Proxy findet seine Konfiguration darüber.

/** Verzeichnis des Pakets in der Bereitstellung eines HugoShops */
function shopKitDir($db, int $kanal, bool $anlegen = false): string {
    return shopPathUnder(shopStagingDir($db, $kanal), 'oserp-portal', $anlegen);
}

/**
 * Dateien des Pakets eines HugoShops, relativer Pfad => Quelle
 *
 * Kern und Shop zusammen (portalKitFiles mit dem Vorlagensatz der Webseite).
 *
 * @param object $db Company-Datenbankverbindung
 * @param int $kanal HugoShop
 * @return array
 * @throws ApiError PORTAL_TEMPLATE_SET_INVALID, SHOP_WEBSITE_MISSING
 */
function shopKitFiles($db, int $kanal): array {
    $website = shopWebsiteOfChannel($db, $kanal);
    if ($website <= 0) {
        throw new ApiError('SHOP_WEBSITE_MISSING', 'Dem HugoShop ist keine Webseite zugeordnet (Verkaufskanäle → Webseite)');
    }
    return portalKitFiles($db, $website);
}

/**
 * Spiegelt das Paket in die Bereitstellung — Kern (portalSyncKit)
 *
 * @param object $db Company-Datenbankverbindung
 * @param int $kanal HugoShop
 * @return array kopiert, entfernt, config (true wenn neu geschrieben)
 * @throws ApiError PORTAL_WRITE_FAILED, SHOP_WEBSITE_MISSING
 */
function shopSyncKit($db, int $kanal): array {
    $website = shopWebsiteOfChannel($db, $kanal);
    if ($website <= 0) {
        throw new ApiError('SHOP_WEBSITE_MISSING', 'Dem HugoShop ist keine Webseite zugeordnet (Verkaufskanäle → Webseite)');
    }
    // Die Bereitstellung des Kanals zieht vorher auf die Webseite um
    shopStagingDir($db, $kanal);
    return portalSyncKit($db, $website, 'oserp-portal');
}

/** Zahl der Aenderungen eines Abgleichs */
function shopKitChanges(array $kit): int {
    return $kit['kopiert'] + $kit['entfernt'] + ($kit['config'] ? 1 : 0);
}

// Zusatzangabe (param) eines sync_kit-Auftrags aus „Shop-Benutzerschnittstelle
// installieren“: Paket abgleichen und die Webseite in jedem Fall bauen.
const SHOP_KIT_INSTALL = 'install';


// Höchstzahl Fehlerzeilen, die ein einzelner Auftrag im Wortlaut meldet. Der
// Zähler läuft weiter, nur der Text wird nicht wiederholt: ein Grund, der alle
// Artikel trifft, füllte sonst die Meldungsliste mit Tausenden gleicher Zeilen.
const SHOP_MELDUNGEN_JE_AUFTRAG = 20;

// ── Auftraege ──
//
// Die Auftragsarten dieser Erweiterung. Nur diese nimmt der Laeufer, und nur
// diese zeigt die Auftragsliste.
function shopJobFunctions(): array {
    // write_categories: Kategorieübersicht neu schreiben, nachdem sich das
    // Sortiment geändert hat (Trigger auf category_shop und
    // category_group_shop, dev/shop-sortiment.md)
    return ['publish_part', 'publish_all', 'remove_part', 'remove_all', 'draft_all', 'sync_kit',
            'reconcile_payments', 'write_categories'];
}
//
// Die Tabelle batchjob_hugoshop stammt aus der Bridge, ergaenzt um Kanal,
// Zeitpunkt und Lauf. Ein Auftrag ist offen, solange result NULL ist. Die
// Anwendung schreibt nur Auftraege; geschrieben und gebaut wird auf der
// Kommandozeile (tools/shop-publish.php).

/**
 * Nimmt einen Auftrag an, wenn er nicht schon offen ist
 *
 * Doppelte offene Auftraege waeren sinnlose Arbeit: der Laeufer erzeugt die
 * Seite ohnehin aus dem aktuellen Stand.
 *
 * Der Auftrag gehört einem Verkaufskanal (channels/channels.php); gleiche
 * Aufträge verschiedener Kanäle sind keine Doppel.
 *
 * @param object $db Company-Datenbankverbindung
 * @param string $funktion eine Auftragsart des Kanals
 * @param string $partnumber Artikelnummer, leer bei publish_all
 * @param string|null $param Zusatzangabe, etwa der zu loeschende Dateiname
 * @param int $kanal Kennung des Kanals (dev/shop-mehrere-kanaele.md)
 * @return int Auftragsnummer, 0 wenn schon offen oder den Kanal nicht gibt
 */
function shopQueueJob($db, string $funktion, string $partnumber, ?string $param, int $kanal): int {
    // Die Regel steht in der Datenbank (shop_queue_job), weil die Trigger für
    // das automatische Neuschreiben (V22) dieselbe brauchen.
    $zeile = $db->getOne(
        "SELECT shop_queue_job(:function, :partnumber, :param, CAST(:kanal AS integer)) AS id",
        [
            ':function'   => $funktion,
            ':partnumber' => $partnumber,
            ':param'      => $param,
            ':kanal'      => $kanal,
        ]
    );

    return $zeile ? (int)$zeile['id'] : 0;
}

/**
 * Offene Auftraege, aelteste zuerst
 *
 * @param object $db Company-Datenbankverbindung
 * @param int $limit Höchstzahl; 0 = ohne Grenze
 * @param array|null $nurIds nur diese Auftragsnummern, null = alle offenen
 * @return array
 */
function shopOpenJobs($db, int $limit = 500, ?array $nurIds = null): array {
    // Nur Auftragsarten, die ein Kanalmodul abarbeitet — eine unbekannte
    // bliebe sonst bei jedem Lauf als Fehler stehen.
    // Leere Auswahl heißt "alle offenen". NULLIF haelt den leeren Fall aus
    // der Umwandlung heraus: string_to_array('', ',')::int[] scheiterte sonst.
    $ids = null === $nurIds ? '' : implode(',', array_map('intval', $nurIds));

    //
    // Ausgewählt wird nach Kanal und Auftragsart (shopChannelJobPairs); channel
    // nennt dem Läufer das zuständige Modul.
    return $db->getAll(
        "SELECT b.id, b.function, b.partnumber, b.param, c.type AS channel, b.channel_id,
                c.name AS channel_name
           FROM batchjob_hugoshop b
           JOIN sales_channel_shop c ON c.id = b.channel_id
          WHERE b.result IS NULL
            AND (c.type || ':' || b.function) = ANY(string_to_array(:paare, ','))
            AND ('' = :ids_alle OR b.id = ANY(string_to_array(NULLIF(:ids, ''), ',')::int[]))
          ORDER BY b.id
          LIMIT NULLIF(CAST(:limit AS bigint), 0)",
        [
            ':limit'      => max(0, $limit),
            ':paare'      => shopChannelJobPairs(),
            ':ids_alle'   => $ids,
            ':ids'        => $ids,
        ]
    );
}

/**
 * Haelt das Ergebnis eines Auftrags fest
 *
 * @param object $db Company-Datenbankverbindung
 * @param int $id Auftrag
 * @param string $ergebnis Kurzer Text, beginnt mit "ok" oder "Fehler"
 * @return void
 */
function shopJobResult($db, int $id, string $ergebnis): void {
    $db->execute(
        "UPDATE batchjob_hugoshop SET result = :result WHERE id = :id",
        [':result' => mb_substr($ergebnis, 0, 500), ':id' => $id]
    );
}

/**
 * Aufbewahrungsfrist erledigter Aufträge in Tagen
 *
 * Aus der Shop-Einstellung shop_job_retention_days des Mandanten. 0 heißt:
 * nichts automatisch löschen — dann bleibt nur der Knopf "Aufräumen" im
 * Admin-Panel.
 *
 * @param object $db Company-Datenbankverbindung
 * @return int Tage, 0 fuer "nie"
 */
function shopJobRetentionDays($db): int {
    $tage = shopConfigInt($db, 'shop_job_retention_days', 30);

    return $tage > 0 ? $tage : 0;
}

/**
 * Löscht einzelne Aufträge
 *
 * Für den Benutzer, der einen fehlgeschlagenen Auftrag gelesen hat und ihn aus
 * der Liste haben will — und für offene, die niemand mehr ausgeführt haben
 * will. Gelöscht wird, was ausgewählt war; ein offener Auftrag ist danach
 * schlicht nicht mehr vorgemerkt.
 *
 * Mit $gescheiterte werden zusätzlich ALLE fehlgeschlagenen gelöscht (Ergebnis
 * beginnt mit „Fehler“) — für den Sammelknopf, der über alle Seiten der Liste
 * wirkt, ohne dass die Oberfläche die Nummern kennen muss.
 *
 * Nur Auftragsarten der Kanalmodule (shopChannelJobPairs).
 *
 * @param object $db Company-Datenbankverbindung
 * @param array $ids Auftragsnummern
 * @param bool $gescheiterte true = dazu alle fehlgeschlagenen Aufträge
 * @return int Zahl der gelöschten Zeilen
 */
function shopDeleteJobs($db, array $ids, bool $gescheiterte = false): int {
    $ids = array_values(array_filter(array_map('intval', $ids), fn($id) => $id > 0));
    if (!$ids && !$gescheiterte) {
        return 0;
    }

    $zeile = $db->getOne(
        "WITH weg AS (
             DELETE FROM batchjob_hugoshop b
              USING sales_channel_shop c
              WHERE c.id = b.channel_id
                AND (c.type || ':' || b.function) = ANY(string_to_array(:paare, ','))
                AND (b.id = ANY(string_to_array(NULLIF(:ids, ''), ',')::int[])
                     OR (1 = :gescheiterte AND b.result LIKE 'Fehler%'))
             RETURNING b.id)
         SELECT count(*)::int AS anzahl FROM weg",
        [
            ':paare'        => shopChannelJobPairs(),
            ':ids'          => implode(',', $ids),
            ':gescheiterte' => $gescheiterte ? 1 : 0,
        ]
    );

    return $zeile ? (int)$zeile['anzahl'] : 0;
}

/**
 * Löscht erledigte Aufträge
 *
 * Nur erfolgreiche: ihr Ergebnis beginnt mit "ok" (siehe shopJobResult).
 * Fehlgeschlagene bleiben stehen, sonst wäre die Spur weg, bevor jemand sie
 * gesehen hat. Offene ebenfalls; nur Auftragsarten der Kanalmodule.
 *
 * Zeilen ohne itime stammen aus der Zeit vor der Spalte und gelten als alt.
 *
 * @param object $db Company-Datenbankverbindung
 * @param int|null $tage nur älter als so viele Tage; null = alle erfolgreichen
 * @return int Zahl der gelöschten Zeilen
 */
function shopCleanupJobs($db, ?int $tage = null): int {
    if (null !== $tage && $tage <= 0) {
        return 0;
    }

    $zeile = $db->getOne(
        "WITH weg AS (
             DELETE FROM batchjob_hugoshop b
              USING sales_channel_shop c
              WHERE c.id = b.channel_id
                AND b.result IS NOT NULL
                AND b.result LIKE 'ok%'
                AND (c.type || ':' || b.function) = ANY(string_to_array(:paare, ','))
                AND (1 = :alle
                     OR b.itime IS NULL
                     OR b.itime < now() - (:tage * interval '1 day'))
             RETURNING b.id)
         SELECT count(*)::int AS anzahl FROM weg",
        [
            ':paare'      => shopChannelJobPairs(),
            ':alle'       => null === $tage ? 1 : 0,
            ':tage'       => (int)($tage ?? 0),
        ]
    );

    return $zeile ? (int)$zeile['anzahl'] : 0;
}

/**
 * Artikel, die in einem HugoShop stehen
 *
 * Maßgeblich ist die aktive Zeile des Kanals, nicht mehr die
 * parts_ext-Zeile: die bleibt beim Abwählen erhalten (V5).
 *
 * @param object $db Company-Datenbankverbindung
 * @param int $kanal HugoShop; abgeschaltet = keine Artikel
 * @return array Liste aus id und partnumber
 */
function shopListedParts($db, int $kanal): array {
    return $db->getAll(
        "SELECT p.id, p.partnumber
           FROM parts p
           JOIN parts_channel_shop pc ON pc.parts_id = p.id
                                     AND pc.channel_id = shop_active_channel_id(CAST(:kanal AS integer))
                                     AND pc.active
          ORDER BY p.id",
        [':kanal' => $kanal]
    );
}

/**
 * Loescht die Seite eines Artikels
 *
 * @param object $db Company-Datenbankverbindung
 * @param int $kanal HugoShop
 * @param string $dateiname Dateiname ohne Pfad
 * @return bool true, wenn es die Datei gab
 */
function shopRemovePage($db, int $kanal, string $dateiname): bool {
    $datei = shopContentDir($db, $kanal).'/'.basename($dateiname);
    return is_file($datei) ? unlink($datei) : false;
}

/**
 * Arbeitet die offenen Auftraege ab
 *
 * Ein Fehler beendet nur den einen Auftrag: er bekommt sein Ergebnis und die
 * Schlange laeuft weiter, sonst blockierte ein einzelner Artikel alles.
 *
 * @param object $db Company-Datenbankverbindung
 * @param callable|null $melden Fortschritt, bekommt je eine Zeile Text
 * @param int $limit Hoechstzahl Auftraege
 * @param array|null $nurIds nur diese Auftragsnummern, null = alle offenen
 * @param callable|null $gruppe vor jedem Auftrag mit seiner Zeile gerufen;
 *                              liefert die Vorsilbe für seine Fehlertexte
 *                              (shopPublishRun gruppiert damit die Ausgabe je Kanal)
 * @return array jobs, seiten, entfernt, fehler, kit (Änderungen am Webseiten-Paket),
 *               ids (bearbeitete Aufträge), webseiten (je HugoShop mit Aufträgen:
 *               jobs, seiten, entfernt, kit, bauen — siehe shopSiteTally)
 */
function shopRunJobs($db, ?callable $melden = null, int $limit = 500, ?array $nurIds = null, ?callable $gruppe = null): array {
    $sagen = $melden ?? function (string $zeile) {};
    $vorsilbe = '';
    $bilanz = ['jobs' => 0, 'seiten' => 0, 'entfernt' => 0, 'fehler' => 0, 'kit' => 0,
               'fehler_texte' => [], 'ids' => [], 'webseiten' => []];

    // Fehler werden nicht nur gezählt, sondern im Wortlaut gesammelt: das
    // Admin-Panel zeigt sie nach "Jetzt ausführen" an, sonst stünde dort nur
    // eine Zahl. Der Läufer schreibt sie ohnehin auf die Ausgabe.
    $fehler = function (string $zeile) use ($sagen, &$bilanz, &$vorsilbe) {
        $bilanz['fehler']++;
        $bilanz['fehler_texte'][] = $vorsilbe.$zeile;
        $sagen($zeile);
    };

    // Je HugoShop einmal: verhindert etwas das Veröffentlichen, bleiben seine
    // Aufträge offen (ausgesetzt) und laufen beim nächsten Lauf nach der
    // Einrichtung. Ist der HugoShop zudem abgeschaltet, gibt es nichts mehr
    // zu veröffentlichen und — ohne Zugang zu HugoCMS — nichts zurückzunehmen:
    // seine Aufträge gelten dann als erledigt. Sonst blieben die Aufträge
    // vom Abschalten ewig offen, und der Kanal ließe sich nie löschen.
    $sperren = [];
    $abgeschaltet = [];

    // Bilder der Marktplätze bereitstellen: Kanalbilder von früher in die
    // Medienbibliothek übernehmen und die Fassungen im Format ihres Kanals
    // erzeugen (Kanalkarte: Bildformat) — der Feed für Kleinanzeigen liest
    // sie direkt
    $angepasst = shopChannelImagesPrepare($db);
    if ($angepasst) {
        $sagen(sprintf('%d Bilder in das Format ihres Marktplatzes umgewandelt', $angepasst));
    }

    foreach (shopOpenJobs($db, $limit, $nurIds) as $auftrag) {
        $id = (int)$auftrag['id'];
        if (null !== $gruppe) {
            $vorsilbe = (string)$gruppe($auftrag);
        }
        if ('hugoshop' === $auftrag['channel']) {
            $kanalId = (int)$auftrag['channel_id'];
            if (!isset($sperren[$kanalId])) {
                $sperren[$kanalId] = shopChannelPublishBlockers($db, $kanalId);
                $abgeschaltet[$kanalId] = $sperren[$kanalId] && !shopChannelHugoshopActive($db, $kanalId);
                if ($abgeschaltet[$kanalId]) {
                    $sagen('Abgeschaltet und nicht eingerichtet ('.implode('; ', $sperren[$kanalId])
                        .') — nichts zu veröffentlichen oder zurückzunehmen, die Aufträge gelten als erledigt.');
                } elseif ($sperren[$kanalId]) {
                    $sagen('Ausgesetzt — die Aufträge bleiben offen, bis die Einrichtung stimmt: '
                        .implode('; ', $sperren[$kanalId]));
                } else {
                    // Wohin die Seiten gehören, sagt HugoCMS (Freigaben). Ohne
                    // sie wird nichts geschrieben: ausgesetzt, auch bei einem
                    // abgeschalteten Kanal — sonst gälte ein remove_all als
                    // erledigt, ohne dass HugoCMS die Seiten entfernt hätte.
                    // Ein Fehler, kein Hinweis: der Shop bleibt auf altem Stand.
                    $freigaben = shopHugoCmsGrants($db, $kanalId, true);
                    if ('' !== $freigaben['fehler']) {
                        $sperren[$kanalId] = [$freigaben['fehler']];
                        $bilanz['hugocms_gesperrt'][$kanalId] = true;
                        $fehler('Ausgesetzt — die Aufträge bleiben offen, bis HugoCMS sie annimmt: '.$freigaben['fehler']);
                    } else {
                        try {
                            foreach (shopStagingFollowGrants($db, $kanalId, $freigaben['freigaben']) as $zeile) {
                                $sagen($zeile);
                            }
                        } catch (Throwable $e) {
                            $fehler('Bereitstellung nicht nachgezogen: '.$e->getMessage());
                        }
                    }
                }
            }
            if ($abgeschaltet[$kanalId]) {
                $bilanz['jobs']++;
                $bilanz['ids'][] = $id;
                shopJobResult($db, $id, 'ok: übersprungen — HugoShop abgeschaltet und nicht eingerichtet');
                continue;
            }
            if ($sperren[$kanalId]) {
                $bilanz['ausgesetzt'] = ($bilanz['ausgesetzt'] ?? 0) + 1;
                continue;
            }
        }
        $bilanz['jobs']++;
        $bilanz['ids'][] = $id;

        try {
            // Jeder Kanal arbeitet seine Aufträge selbst ab (channels/). Ein
            // Fehler trifft nur diesen Auftrag, die übrigen Kanäle laufen
            // weiter (V13).
            if ('hugoshop' === $auftrag['channel']) {
                shopSiteTally($bilanz, (int)$auftrag['channel_id'], 'jobs');
                // Für das Ergebnis der Webseite (shopSiteJobResults): welche
                // Aufträge dieses Laufs zu welcher Webseite gehören
                $bilanz['webseiten_ids'][(int)$auftrag['channel_id']][] = $id;
            }
            shopChannelRunJob($db, $auftrag, $sagen, $fehler, $bilanz);
        } catch (Throwable $e) {
            $fehler('Auftrag '.$id.' fehlgeschlagen: '.$e->getMessage());
            shopJobResult($db, $id, 'Fehler: '.$e->getMessage());
        }
    }

    return $bilanz;
}

/**
 * Zählt in der Bilanz eines Laufs — gesamt und je Webseite
 *
 * Nach den Aufträgen entscheidet der Lauf je HugoShop, ob Paket,
 * Kategorieübersicht und Bau nötig sind; dafür braucht er die Zahlen je
 * Webseite. 'bauen' ist ein Merker: der Bau ist verlangt, auch ohne Änderung.
 *
 * @param array $bilanz Bilanz des Laufs
 * @param int $kanal HugoShop
 * @param string $feld jobs, seiten, entfernt, kit oder bauen
 * @param int $anzahl Zuwachs
 * @return void
 */
function shopSiteTally(array &$bilanz, int $kanal, string $feld, int $anzahl = 1): void {
    if (!isset($bilanz['webseiten'][$kanal])) {
        $bilanz['webseiten'][$kanal] = ['jobs' => 0, 'seiten' => 0, 'entfernt' => 0, 'kit' => 0, 'bauen' => false];
    }
    if ('bauen' === $feld) {
        $bilanz['webseiten'][$kanal]['bauen'] = true;
        return;
    }
    $bilanz['webseiten'][$kanal][$feld] += $anzahl;
    if ('jobs' !== $feld) {
        $bilanz[$feld] = ($bilanz[$feld] ?? 0) + $anzahl;
    }
}

// ── Sperre und Lauf ──
//
// Aufträge, Paket und Webseite fasst immer nur einer an: der Läufer im Cron
// und "Jetzt ausführen" im Admin-Panel. Zwei gleichzeitige Läufe würden
// denselben Auftrag doppelt erledigen, sich im Paket die Dateien wegräumen
// und — am teuersten — zweimal bauen: der Bau löscht das ausgelieferte
// Verzeichnis.

/**
 * Nimmt die Sperre für die Veröffentlichung
 *
 * Eine Beratungssperre (advisory lock) in der Datenbank des Mandanten. Sie
 * gilt über Prozesse, Benutzer und Rechner hinweg — anders als die Datei in
 * backend/tmp, die nur zwei Läufer auf demselben Rechner auseinanderhält.
 * Gesperrt wird dabei weder Tabelle noch Zeile: wer diesen Schlüssel nicht
 * anfragt, merkt nichts davon.
 *
 * Der Schlüssel ist zweiteilig, damit er niemandem sonst in die Quere kommt.
 * Jeder Mandant hat seine eigene Datenbank, und Beratungssperren gelten je
 * Datenbank — Mandanten berühren sich also nicht.
 *
 * PHP-FPM hält die Verbindung über die Anfrage hinaus offen
 * (PDO::ATTR_PERSISTENT), und die Sperre hängt an der Verbindung, nicht an
 * der Anfrage. Deshalb gibt sie ein Aufräumer beim Beenden frei, falls der
 * reguläre Weg ausfällt.
 *
 * @param object $db Company-Datenbankverbindung
 * @return bool false, wenn schon jemand arbeitet
 */
function shopPublishLock($db): bool {
    // Dieselbe Sperre wie „Paket installieren“ des Kundenportals: beide
    // schreiben in die Bereitstellung der Webseite und liefern an HugoCMS
    return portalPublishLock($db);
}

/**
 * Gibt die Sperre frei
 *
 * Mehrfach aufrufbar: hält die Verbindung sie nicht mehr, meldet PostgreSQL
 * das nur zurück. Ist die Verbindung schon zu, ist die Sperre ohnehin weg.
 *
 * @param object $db Company-Datenbankverbindung
 * @return void
 */
function shopPublishUnlock($db): void {
    portalPublishUnlock($db);
}

// ── Lauf im Hintergrund ──
//
// "Jetzt ausführen" im Admin-Panel wartet nicht mehr auf den Lauf. Es startet
// den Läufer (tools/shop-publish.php) als eigenen Prozess und antwortet sofort;
// die Oberfläche fragt danach den Stand ab. So hängt keine Anfrage minutenlang,
// und kein Proxy bricht sie nach 60 Sekunden ab.
//
// Der Stand liegt in drei Dateien je Mandant unter backend/tmp/ — dort, wo der
// Läufer auch seine Sperrdatei hat:
//
//   shop-publish-<db>.json   angefordert, begonnen, beendet, Bilanz
//   shop-publish-<db>.log    Meldungen des letzten Laufs
//   shop-publish-<db>.out    Ausgabe des zuletzt vom Panel gestarteten Prozesses
//                            (nur Fehlerausgabe; hilft, wenn er abstürzt)
//
// Ob gerade ein Lauf arbeitet, sagt allein die Beratungssperre in der
// Datenbank. Die Dateien erzählen nur, was war.

/** Sekunden, die ein gestarteter Prozess hat, um die Sperre zu nehmen */
const SHOP_PUBLISH_START_FRIST = 30;

/** Zeilen des Protokolls, die die Oberfläche höchstens bekommt */
const SHOP_PUBLISH_PROTOKOLL_ZEILEN = 300;

/**
 * Dateien, in denen der Stand der Veröffentlichung liegt
 *
 * @param object $db Company-Datenbankverbindung
 * @return array status, log, out, lock — absolute Pfade
 */
function shopPublishStateFiles($db): array {
    $verzeichnis = __DIR__.'/../../../tmp';
    if (!is_dir($verzeichnis)) {
        @mkdir($verzeichnis, 0775, true);
    }
    $verzeichnis = realpath($verzeichnis) ?: $verzeichnis;

    // Der Name der Datenbank unterscheidet die Mandanten — wie bei der
    // Sperrdatei des Läufers
    $zeile = $db->getOne("SELECT current_database() AS name");
    $name = preg_replace('/[^A-Za-z0-9_.-]/', '_', (string)($zeile['name'] ?? 'oserp'));
    $basis = $verzeichnis.'/shop-publish-'.$name;

    return [
        'status' => $basis.'.json',
        'log'    => $basis.'.log',
        'out'    => $basis.'.out',
        'lock'   => $basis.'.lock',
    ];
}

/**
 * Liest den gespeicherten Stand
 *
 * @param string $datei Pfad der Statusdatei
 * @return array leer, wenn es sie nicht gibt oder sie unlesbar ist
 */
function shopPublishReadState(string $datei): array {
    $inhalt = is_file($datei) ? @file_get_contents($datei) : false;
    $werte = false === $inhalt ? null : json_decode($inhalt, true);
    return is_array($werte) ? $werte : [];
}

/**
 * Schreibt den Stand, indem die neuen Werte über die alten gelegt werden
 *
 * Über eine Zwischendatei und rename(): wer gerade liest, sieht entweder den
 * alten oder den neuen Stand, nie eine halbe Datei.
 *
 * @param string $datei Pfad der Statusdatei
 * @param array $werte zu setzende Felder; null entfernt ein Feld
 * @param bool $neu alten Stand verwerfen statt zu ergänzen
 * @return void
 */
function shopPublishWriteState(string $datei, array $werte, bool $neu = false): void {
    $stand = $neu ? [] : shopPublishReadState($datei);
    foreach ($werte as $schluessel => $wert) {
        if (null === $wert) {
            unset($stand[$schluessel]);
        } else {
            $stand[$schluessel] = $wert;
        }
    }

    $zwischen = $datei.'.'.getmypid().'.tmp';
    if (false !== @file_put_contents($zwischen, json_encode($stand, JSON_UNESCAPED_UNICODE | JSON_UNESCAPED_SLASHES))) {
        @chmod($zwischen, 0664);
        @rename($zwischen, $datei);
    }
}

/**
 * Arbeitet gerade ein Lauf — egal, wer ihn gestartet hat?
 *
 * Schaut in pg_locks nach, ob jemand die Beratungssperre hält, ohne sie selbst
 * anzufassen. pg_try_advisory_lock() mit sofortiger Freigabe wäre einfacher,
 * nähme einem gerade startenden Läufer aber für einen Augenblick die Sperre
 * weg — er gäbe dann auf, und die Aufträge blieben liegen.
 *
 * Die Schlüssel sind int4 und stehen in pg_locks als oid; der Umweg über
 * ::oid macht auch negative hashtext()-Werte vergleichbar.
 *
 * @param object $db Company-Datenbankverbindung
 * @return bool
 */
function shopPublishRunning($db): bool {
    $zeile = $db->getOne(
        "SELECT EXISTS (
             SELECT 1 FROM pg_locks
              WHERE locktype = 'advisory'
                AND database = (SELECT oid FROM pg_database WHERE datname = current_database())
                AND classid = hashtext('oserp')::oid
                AND objid = hashtext('shop_publish')::oid
                AND objsubid = 2
                AND granted
         ) AS laeuft"
    );

    return in_array($zeile['laeuft'] ?? null, [true, 't', '1', 1], true);
}

/**
 * Das Kommandozeilen-PHP für den Läufer
 *
 * Unter PHP-FPM zeigt PHP_BINARY auf php-fpm, nicht auf das PHP für die
 * Kommandozeile. Gesucht wird deshalb neben PHP_BINDIR nach php<Version> und
 * php; im eingebauten Entwicklungsserver ist PHP_BINARY bereits das richtige.
 *
 * @return array pfad (leer, wenn keines gefunden), fehler
 */
function shopPhpCli(): array {
    if (Platform::isWindows()) {
        $pfad = Platform::phpCli();
        return '' !== $pfad
            ? ['pfad' => $pfad, 'fehler' => '']
            : ['pfad' => '', 'fehler' => 'Kein Kommandozeilen-PHP gefunden (php.exe; Eintrag "php" in backend/config/platform.ini)'];
    }
    $kandidaten = [];
    if (in_array(PHP_SAPI, ['cli', 'cli-server'], true)) {
        $kandidaten[] = PHP_BINARY;
    }
    $kandidaten[] = PHP_BINDIR.'/php'.PHP_MAJOR_VERSION.'.'.PHP_MINOR_VERSION;
    $kandidaten[] = PHP_BINDIR.'/php';
    $kandidaten[] = '/usr/bin/php'.PHP_MAJOR_VERSION.'.'.PHP_MINOR_VERSION;
    $kandidaten[] = '/usr/bin/php';

    foreach (array_unique(array_filter($kandidaten)) as $pfad) {
        if (is_file($pfad) && is_executable($pfad)) {
            return ['pfad' => $pfad, 'fehler' => ''];
        }
    }

    return ['pfad' => '', 'fehler' => 'Kein Kommandozeilen-PHP gefunden (gesucht: '.implode(', ', array_unique(array_filter($kandidaten))).')'];
}

/**
 * Startet den Läufer als eigenen Prozess und kehrt sofort zurück
 *
 * Die Befehlszeile besteht nur aus festen Teilen und Zahlen: Pfad zum PHP,
 * Pfad zum Läufer, Name der Datenbank, Auftragsnummern — alles maskiert.
 * setsid löst den Prozess von PHP-FPM, damit er weiterläuft, wenn der
 * Arbeitsprozess der Anfrage beendet oder neu gestartet wird.
 *
 * @param object $db Company-Datenbankverbindung
 * @param array $ids Auftragsnummern; leer bedeutet alle offenen
 * @param bool $auto Start ohne Zutun eines Benutzers (lib/autorun.php): der
 *                   Läufer wartet dann auf einen laufenden Lauf, statt
 *                   aufzugeben (--auto), und der Stand „angefordert“ bleibt
 *                   unberührt — er gehört dem Knopf im Panel
 * @return array pid (0, wenn unbekannt), fehler (leer, wenn gestartet)
 */
function shopPublishStartBackground($db, array $ids, bool $auto = false): array {
    if (!Platform::isWindows() && !function_exists('shell_exec')) {
        return ['pid' => 0, 'fehler' => 'shell_exec() ist abgeschaltet — der Läufer lässt sich nicht aus dem Panel starten.'];
    }

    $php = shopPhpCli();
    if ('' !== $php['fehler']) {
        return ['pid' => 0, 'fehler' => $php['fehler']];
    }

    $laeufer = realpath(__DIR__.'/../../../../tools/shop-publish.php');
    if (false === $laeufer) {
        return ['pid' => 0, 'fehler' => 'Läufer nicht gefunden: tools/shop-publish.php'];
    }

    $dateien = shopPublishStateFiles($db);
    $datenbank = (string)($db->getOne("SELECT current_database() AS name")['name'] ?? '');
    $ids = array_values(array_filter(array_map('intval', $ids), fn($id) => $id > 0));

    $befehl = escapeshellarg($php['pfad']).' '.escapeshellarg($laeufer)
            .' --db='.escapeshellarg($datenbank)
            .($ids ? ' --ids='.escapeshellarg(implode(',', $ids)) : '')
            // Aus dem Panel: alles, was offen ist oder gewählt wurde. Die
            // Grenze von 500 je Lauf gilt dem Cron, der ohnehin wiederkommt;
            // hier blieben die übrigen ohne ein Wort als „nicht ausgeführt“
            // stehen. Der Start von selbst wählt seine Aufträge vorher aus.
            .($auto ? '' : ' --limit=0')
            // Aus dem Panel: nur die Webseiten der ausgeführten Aufträge
            .' --only-jobs'
            .($auto ? ' --auto' : '')
            .' --quiet';

    // Vor dem Start vermerken: bis der Läufer die Sperre hat, vergehen einige
    // hundert Millisekunden. Ohne diesen Vermerk sähe die erste Abfrage keinen
    // Lauf und meldete ihn als beendet.
    if (!$auto) {
        shopPublishWriteState($dateien['status'], ['requested' => date(DATE_ATOM), 'pid' => null]);
    }

    // Windows: dieselben Argumente, gestartet über PowerShell statt setsid/bash
    if (Platform::isWindows()) {
        $argv = [$php['pfad'], $laeufer, '--db='.$datenbank];
        if ($ids) {
            $argv[] = '--ids='.implode(',', $ids);
        }
        if (!$auto) {
            $argv[] = '--limit=0';
        }
        $argv[] = '--only-jobs';
        if ($auto) {
            $argv[] = '--auto';
        }
        $argv[] = '--quiet';
        // Start-Process braucht eine Ausgabedatei; ein Lauf von selbst bekommt eine eigene
        $ausgabe = $auto ? $dateien['out'].'.auto' : $dateien['out'];
        $pid = Platform::startDetachedWindows($argv, dirname($laeufer, 2), $ausgabe);
        if ($pid <= 0) {
            if (!$auto) {
                shopPublishWriteState($dateien['status'], ['requested' => null]);
            }
            return ['pid' => 0, 'fehler' => 'Der Läufer ließ sich nicht starten.'];
        }
        if (!$auto) {
            shopPublishWriteState($dateien['status'], ['pid' => $pid]);
        }
        return ['pid' => $pid, 'fehler' => ''];
    }

    $setsid = trim((string)@shell_exec('command -v setsid 2>/dev/null'));
    $bash   = trim((string)@shell_exec('command -v bash 2>/dev/null'));
    $start  = ('' !== $setsid ? 'exec '.escapeshellarg($setsid).' ' : 'exec nohup ')
            // Die Ausgabedatei gehört dem Start aus dem Panel; ein Lauf von
            // selbst schriebe sonst in die eines gerade arbeitenden Laufs
            .$befehl.' > '.escapeshellarg($auto ? '/dev/null' : $dateien['out']).' 2>&1 < /dev/null';

    // Geerbte Deskriptoren schließen. Ein Kindprozess erbt sonst die Sockets
    // des Webservers — den Horch-Socket des Entwicklungsservers oder den von
    // PHP-FPM — und hielte sie fest, solange der Lauf dauert: der Port bliebe
    // belegt, ein Neustart des Servers schlüge fehl. /bin/sh (dash) kann nur
    // Deskriptoren bis 9 schließen, deshalb bash, wenn vorhanden.
    if ('' !== $bash) {
        $start = escapeshellarg($bash).' -c '.escapeshellarg(
            'for d in /proc/$$/fd/*; do n=${d##*/}; '
            .'[ "$n" -gt 2 ] 2>/dev/null && eval "exec $n>&-" 2>/dev/null; done; '
            .$start
        );
    }

    $zeile = 'cd '.escapeshellarg(dirname($laeufer, 2)).' && '.$start.' & echo $!';

    $pid = (int)trim((string)@shell_exec($zeile));
    if ($pid <= 0) {
        if (!$auto) {
            shopPublishWriteState($dateien['status'], ['requested' => null]);
        }
        return ['pid' => 0, 'fehler' => 'Der Läufer ließ sich nicht starten.'];
    }

    if (!$auto) {
        shopPublishWriteState($dateien['status'], ['pid' => $pid]);
    }
    return ['pid' => $pid, 'fehler' => ''];
}

/**
 * Stand der Veröffentlichung für die Oberfläche
 *
 * running: ein Lauf arbeitet (Sperre gehalten) oder ein eben gestarteter
 * Prozess ist noch dabei, sie zu nehmen. aborted: ein Lauf hat begonnen und
 * nicht zu Ende gefunden, oder ein gestarteter Prozess kam nie an — dann
 * steht die Ausgabe des Prozesses dabei.
 *
 * @param object $db Company-Datenbankverbindung
 * @return array
 */
function shopPublishStatus($db): array {
    $dateien = shopPublishStateFiles($db);
    $stand = shopPublishReadState($dateien['status']);
    $jetzt = time();

    $zeit = fn($schluessel) => isset($stand[$schluessel]) ? (strtotime((string)$stand[$schluessel]) ?: 0) : 0;
    $angefordert = $zeit('requested');
    $begonnen    = $zeit('started');
    $beendet     = $zeit('finished');

    $sperre = shopPublishRunning($db);

    // Angefordert, aber noch nicht begonnen — innerhalb der Frist gilt das als
    // "startet", danach als gescheitert
    $wartetAufStart = $angefordert > 0 && $begonnen < $angefordert;
    $startet = !$sperre && $wartetAufStart && ($jetzt - $angefordert) < SHOP_PUBLISH_START_FRIST;

    $abgebrochen = !$sperre && !$startet && (
        ($begonnen > 0 && $beendet < $begonnen)
        || $wartetAufStart
    );

    // Solange ein angeforderter Lauf noch nicht begonnen hat, gehören Protokoll
    // und Bilanz dem vorigen — die Oberfläche soll sie dann nicht zeigen
    if ($startet) {
        return [
            'running' => true, 'starting' => true, 'aborted' => false,
            'requested' => $stand['requested'] ?? null, 'started' => null, 'finished' => null,
            'summary' => null, 'lines' => [], 'error_lines' => [], 'output' => [],
        ];
    }

    $zeilen = [];
    if (is_file($dateien['log'])) {
        $zeilen = @file($dateien['log'], FILE_IGNORE_NEW_LINES) ?: [];
        $zeilen = array_slice($zeilen, -SHOP_PUBLISH_PROTOKOLL_ZEILEN);
    }

    $ausgabe = [];
    if ($abgebrochen && is_file($dateien['out'])) {
        $ausgabe = array_slice(@file($dateien['out'], FILE_IGNORE_NEW_LINES) ?: [], -30);
    }

    return [
        'running'     => $sperre || $startet,
        'starting'    => $startet,
        'aborted'     => $abgebrochen,
        'requested'   => $stand['requested'] ?? null,
        'started'     => $stand['started'] ?? null,
        'finished'    => $stand['finished'] ?? null,
        'summary'     => $stand['summary'] ?? null,
        'lines'       => $zeilen,
        'error_lines' => $stand['summary']['error_lines'] ?? [],
        'output'      => $ausgabe,
    ];
}

/**
 * Ein vollständiger Lauf: Aufträge, Paket, Kategorieübersicht, Bau
 *
 * Dieselbe Reihenfolge für beide Wege, den Läufer und das Admin-Panel. Wer
 * die Sperre nicht bekommt, tut nichts und meldet das — der laufende Prozess
 * nimmt die offenen Aufträge ohnehin mit.
 *
 * @param object $db Company-Datenbankverbindung
 * @param callable|null $melden Fortschritt, bekommt je eine Zeile Text
 * @param int $limit Höchstzahl Aufträge
 * @param array|null $nurIds nur diese Auftragsnummern, null = alle offenen
 * @param bool $bauen Webseite bauen, wenn sich etwas geändert hat
 * @param callable|null $beginn wird gerufen, sobald die Sperre genommen ist —
 *                              erst dann gehört der Lauf wirklich diesem Prozess
 *                              (der Läufer legt dort sein Protokoll an)
 * @param bool $nurBetroffene nur Webseiten mit Aufträgen in diesem Lauf bearbeiten
 *                            (Lauf aus dem Admin-Panel, --only-jobs)
 * @return array gesperrt, jobs, seiten, entfernt, fehler, fehler_texte, kit, kategorien, bauen, gebaut
 */
function shopPublishRun($db, ?callable $melden = null, int $limit = 500, ?array $nurIds = null, bool $bauen = true, ?callable $beginn = null, bool $nurBetroffene = false): array {
    // Jede Meldung geht an den Aufrufer und in die Ausgabe des Laufs, die am
    // Ende bei den erledigten Aufträgen landet (shopSaveRun). Gespeichert wird
    // sie je Kanal gruppiert, unter einer Überschrift — der Lauf arbeitet
    // Aufträge und Webseiten nacheinander ab, Aufträge verschiedener Kanäle
    // können sich aber abwechseln. Der Aufrufer (Protokoll während des Laufs)
    // bekommt die Zeilen in ihrer Reihenfolge, mit dem Kanal vorn.
    $gruppen = [];          // Schlüssel => ['titel' => …, 'zeilen' => […]], in Reihenfolge des Auftretens
    $aktuell = '';          // '' = ohne Kanal (Sperre, allgemeine Meldungen)
    $laufBeginn = date('Y-m-d H:i:s');
    $sagen = function (string $zeile) use ($melden, &$gruppen, &$aktuell) {
        $gruppen[$aktuell] ??= ['titel' => '', 'zeilen' => []];
        $gruppen[$aktuell]['zeilen'][] = $zeile;
        if (null !== $melden) {
            $titel = $gruppen[$aktuell]['titel'];
            $melden(('' !== $titel ? '['.$titel.'] ' : '').$zeile);
        }
    };
    /** Wechselt die Gruppe; Titel ist der Name des Kanals */
    $gruppeSetzen = function (int $kanal, string $titel) use (&$gruppen, &$aktuell): void {
        $aktuell = 'k'.$kanal;
        $gruppen[$aktuell] ??= ['titel' => $titel, 'zeilen' => []];
    };
    $bilanz = ['gesperrt' => false, 'jobs' => 0, 'seiten' => 0, 'entfernt' => 0, 'fehler' => 0,
               'kit' => 0, 'kategorien' => 0, 'bauen' => false, 'gebaut' => false,
               'fehler_texte' => []];

    // Fehler werden nicht nur gezählt, sondern im Wortlaut gesammelt: das
    // Admin-Panel zeigt sie nach "Jetzt ausführen" an, sonst stünde dort nur
    // eine Zahl. Der Läufer schreibt sie ohnehin auf die Ausgabe.
    // $vorsilbe nennt den Kanal in den Fehlertexten (Meldung über der Liste);
    // in der Ausgabe steht die Zeile ohne, unter der Überschrift ihres Kanals
    $fehler = function (string $zeile, string $vorsilbe = '') use ($sagen, &$bilanz) {
        $bilanz['fehler']++;
        $bilanz['fehler_texte'][] = $vorsilbe.$zeile;
        $sagen($zeile);
    };

    if (!shopPublishLock($db)) {
        $bilanz['gesperrt'] = true;
        $sagen('Ein Lauf ist gerade unterwegs — die offenen Aufträge werden dabei miterledigt.');
        return $bilanz;
    }

    if (null !== $beginn) {
        $beginn();
    }

    try {
        $bilanz = array_merge($bilanz, shopRunJobs($db, $sagen, $limit, $nurIds,
            function (array $auftrag) use ($gruppeSetzen): string {
                $name = (string)($auftrag['channel_name'] ?? '') ?: (string)($auftrag['channel'] ?? '');
                $gruppeSetzen((int)$auftrag['channel_id'], $name);
                return '['.$name.'] ';
            }));

        // Je HugoShop seine Webseite: Paket, Kategorieübersicht, Bau
        // (dev/shop-mehrere-kanaele.md, Schritt 3). Betroffen ist jeder
        // eingeschaltete HugoShop und jeder, für den in diesem Lauf Aufträge
        // liefen — etwa remove_all gleich nach dem Abschalten (V8, V16). Ein
        // abgeschalteter ohne Aufträge bleibt unberührt; ein Mandant, der nur
        // eBay nutzt, hat womöglich gar keine Webseite. Ein Fehler bei einer
        // Webseite hält die übrigen nicht auf.
        $kanaele = $db->getAll(
            "SELECT id, name FROM sales_channel_shop WHERE type = 'hugoshop' ORDER BY sortkey NULLS LAST, id"
        );
        foreach ($kanaele as $eintrag) {
            $kanal = (int)$eintrag['id'];
            $zahlen = $bilanz['webseiten'][$kanal] ?? null;
            // Fehlertexte (Meldung über der Liste) nennen den Kanal; die
            // Ausgabe steht unter seiner Überschrift
            $vorsilbe = '['.$eintrag['name'].'] ';

            // Lauf aus dem Admin-Panel: nur die Webseiten, für die Aufträge
            // liefen. Die Pflege der übrigen (Paket, Übersicht, täglicher
            // Abgleich mit HugoCMS) bleibt dem Cron.
            if ($nurBetroffene && null === $zahlen) {
                continue;
            }
            // Ausgesetzter HugoShop (shopChannelPublishBlockers): seine Webseite
            // bleibt unberührt — sonst scheiterte jeder Lauf des Cron an ihr
            if (null === $zahlen && shopChannelPublishBlockers($db, $kanal)) {
                continue;
            }
            $gruppeSetzen($kanal, (string)$eintrag['name']);

            if (null === $zahlen && !shopChannelHugoshopActive($db, $kanal)) {
                $sagen('HugoShop abgeschaltet — Webseite unverändert.');
                continue;
            }

            // Ohne Freigaben aus HugoCMS weiß der Lauf nicht, wohin Seiten und
            // Übersicht gehören. Gemeldet einmal je Lauf — bei Aufträgen schon
            // in shopRunJobs, wo sie ausgesetzt wurden
            $freigaben = shopHugoCmsGrants($db, $kanal);
            if ('' !== $freigaben['fehler']) {
                if (empty($bilanz['hugocms_gesperrt'][$kanal])) {
                    $fehler('Webseite nicht bearbeitet: '.$freigaben['fehler'], $vorsilbe);
                }
                continue;
            }

            // Fehler und Bau dieser Webseite getrennt erfassen: sie gehören in
            // das Ergebnis ihrer Aufträge, nicht nur in die Ausgabe
            $webFehler = [];
            $gebautVorher = $bilanz['gebaut'];
            $bilanz['gebaut'] = false;
            try {
                shopPublishSite(
                    $db, $kanal,
                    $zahlen ?? ['jobs' => 0, 'seiten' => 0, 'entfernt' => 0, 'kit' => 0, 'bauen' => false],
                    $bauen,
                    $sagen,
                    function (string $zeile) use ($fehler, $vorsilbe, &$webFehler) {
                        $webFehler[] = $zeile;
                        $fehler($zeile, $vorsilbe);
                    },
                    $bilanz
                );
            } catch (Throwable $e) {
                $webFehler[] = 'Webseite nicht bearbeitet: '.$e->getMessage();
                $fehler('Webseite nicht bearbeitet: '.$e->getMessage(), $vorsilbe);
            }
            shopSiteJobResults($db, $bilanz['webseiten_ids'][$kanal] ?? [], $webFehler, $bilanz['gebaut']);
            $bilanz['gebaut'] = $gebautVorher || $bilanz['gebaut'];
        }
    } finally {
        // Vor dem Freigeben der Sperre: die Aufträge stehen erst mit ihrer
        // Ausgabe als erledigt da, wenn der nächste Lauf beginnen kann
        try {
            shopSaveRun($db, $laufBeginn, shopRunOutputLines($gruppen), $bilanz['ids'] ?? []);
        } catch (Throwable $e) {
            if (null !== $melden) {
                $melden('Ausgabe des Laufs nicht gespeichert: '.$e->getMessage());
            }
        }
        shopPublishUnlock($db);
    }

    return $bilanz;
}

/** Kennzeichen einer Überschrift in der gespeicherten Ausgabe — die Oberfläche hebt sie hervor */
const SHOP_RUN_HEADING = '━━ ';

/**
 * Setzt die nach Kanal gesammelte Ausgabe eines Laufs zusammen
 *
 * Erst, was keinem Kanal gehört (etwa die Sperre), dann je Kanal eine
 * Überschrift und seine Zeilen in der Reihenfolge, in der sie entstanden —
 * Aufträge und Webseite zusammen. Zwischen den Kanälen eine Leerzeile.
 *
 * @param array $gruppen Schlüssel => ['titel' => …, 'zeilen' => […]]
 * @return array Zeilen
 */
function shopRunOutputLines(array $gruppen): array {
    $zeilen = $gruppen['']['zeilen'] ?? [];
    unset($gruppen['']);
    foreach ($gruppen as $gruppe) {
        if (!$gruppe['zeilen']) {
            continue;
        }
        if ($zeilen) {
            $zeilen[] = '';
        }
        $zeilen[] = SHOP_RUN_HEADING.$gruppe['titel'].' ━━';
        array_push($zeilen, ...$gruppe['zeilen']);
    }
    return $zeilen;
}

/**
 * Ergänzt das Ergebnis der Aufträge einer Webseite um deren Veröffentlichung
 *
 * Ein Auftrag erledigt zwei Dinge: die Seiten schreiben (sein Ergebnis, etwa
 * „ok: 3711 Seiten“) und danach — für alle Aufträge der Webseite gemeinsam —
 * Übertragung und Bau. Scheitert der zweite Teil, stand bisher trotzdem ein
 * grüner Haken am Auftrag. Jetzt:
 *
 *   gescheitert  „Fehler bei der Webseite: <erster Grund> · Seiten: 3711“ —
 *                der Auftrag gilt als fehlgeschlagen
 *   gebaut       „ok: 3711 Seiten · Webseite gebaut“
 *
 * Aufträge, die schon selbst gescheitert sind, bleiben, wie sie sind.
 *
 * @param object $db Company-Datenbankverbindung
 * @param array $ids Aufträge dieses Laufs für die Webseite
 * @param array $fehler Fehlermeldungen der Webseite (Übertragung, Bau)
 * @param bool $gebaut die Webseite wurde in diesem Lauf gebaut
 * @return void
 */
function shopSiteJobResults($db, array $ids, array $fehler, bool $gebaut): void {
    $ids = array_values(array_filter(array_map('intval', $ids), fn($id) => $id > 0));
    if (!$ids || (!$fehler && !$gebaut)) {
        return;
    }
    $db->execute(
        "UPDATE batchjob_hugoshop
            SET result = left(CASE WHEN :gescheitert = 1
                                   THEN 'Fehler bei der Webseite: ' || :grund || ' · Seiten: '
                                        || regexp_replace(COALESCE(result, ''), '^ok: ', '')
                                   ELSE result || ' · Webseite gebaut' END, 500)
          WHERE id = ANY(string_to_array(:ids, ',')::int[])
            AND COALESCE(result, '') NOT LIKE 'Fehler%'",
        [
            ':gescheitert' => $fehler ? 1 : 0,
            ':grund'       => (string)($fehler[0] ?? ''),
            ':ids'         => implode(',', $ids),
        ]
    );
}

/**
 * Der Teil eines Laufs, der eine Webseite betrifft: Paket, Kategorieübersicht,
 * Übertragung an HugoCMS und Bau dort
 *
 * Gerufen von shopPublishRun() nach den Aufträgen, je betroffenem HugoShop.
 *
 * @param object $db Company-Datenbankverbindung
 * @param int $kanal HugoShop
 * @param array $zahlen Zahlen dieser Webseite aus den Aufträgen (shopSiteTally)
 * @param bool $bauen Webseite bauen, wenn sich etwas geändert hat
 * @param callable $sagen Fortschritt
 * @param callable $fehler Fehlermeldung, wird gezählt
 * @param array $bilanz Bilanz des Laufs: kit, kategorien, gebaut
 * @return void
 */
function shopPublishSite($db, int $kanal, array $zahlen, bool $bauen, callable $sagen, callable $fehler, array &$bilanz): void {
    // Das Paket bei jedem Lauf abgleichen, nicht nur nach neuen Seiten:
    // beim ersten Lauf entsteht oserp-portal/ überhaupt erst, und nach einem
    // Update kommt ein neues Bundle an, ohne dass jemand veröffentlicht.
    try {
        $abgleich = shopSyncKit($db, $kanal);
        $kit = shopKitChanges($abgleich);
        $bilanz['kit'] += $kit;
        if ($kit > 0) {
            $sagen(sprintf('Paket abgeglichen: %d kopiert, %d entfernt%s',
                $abgleich['kopiert'], $abgleich['entfernt'], $abgleich['config'] ? ', Konfiguration neu' : ''));
        }
    } catch (Throwable $e) {
        $fehler('Paketabgleich fehlgeschlagen: '.$e->getMessage());
    }

    // Seiten veralteter Artikel auf ihren Nachfolger weiterleiten. Vor den
    // Seiten unter früherem Namen: die übernehmen die Weiterleitung
    try {
        $weiter = shopChannelHugoshopForwardPages($db, $kanal);
        if ($weiter) {
            $zahlen['entfernt'] += count($weiter);
            $sagen(sprintf('Weiterleitung auf den Nachfolgeartikel (%d): %s', count($weiter),
                implode(', ', array_slice($weiter, 0, SHOP_MELDUNGEN_JE_AUFTRAG)).(count($weiter) > SHOP_MELDUNGEN_JE_AUFTRAG ? ' …' : '')));
        }
    } catch (Throwable $e) {
        $fehler('Weiterleitung auf Nachfolgeartikel nicht geprüft: '.$e->getMessage());
    }

    // Seiten unter früherem Namen auf die heutige verweisen lassen, verwaiste
    // entfernen (shopChannelHugoshopOldPages). Beides ändert die Lieferung an
    // HugoCMS; Entfernte zählen zusätzlich für die Übersicht.
    try {
        $alte = shopChannelHugoshopOldPages($db, $kanal);
        $aufzaehlung = fn(array $namen) => implode(', ', array_slice($namen, 0, SHOP_MELDUNGEN_JE_AUFTRAG))
            .(count($namen) > SHOP_MELDUNGEN_JE_AUFTRAG ? ' …' : '');
        if ($alte['verweise']) {
            $sagen(sprintf('Seiten unter früherem Namen, Verweis auf die neue Adresse geschrieben (%d): %s',
                count($alte['verweise']), $aufzaehlung($alte['verweise'])));
        }
        if ($alte['entfernt']) {
            $zahlen['entfernt'] += count($alte['entfernt']);
            $bilanz['entfernt'] = ($bilanz['entfernt'] ?? 0) + count($alte['entfernt']);
            $sagen(sprintf('Verwaiste Produktseiten entfernt (%d): %s',
                count($alte['entfernt']), $aufzaehlung($alte['entfernt'])));
        }
    } catch (Throwable $e) {
        $fehler('Seiten unter früherem Namen nicht geprüft: '.$e->getMessage());
    }

    // Die Kategorieübersicht, wenn sich Seiten geändert haben — oder wenn
    // ihre Datei fehlt. Das zweite heilt einen Lauf, in dem der Schritt
    // ausgefallen ist: sonst bliebe die Übersicht weg, bis zufällig wieder
    // eine Seite geschrieben wird.
    $uebersichtFehlt = false;
    try {
        $ziel = shopCategoryGroupsFile($db, $kanal);
        $uebersichtFehlt = '' !== $ziel && !is_file($ziel);
    } catch (ApiError $e) {
        // Nur das Unterverzeichnis fehlt — dann fehlt auch die Datei.
        // Alles andere (kein Wurzelverzeichnis etwa) meldet schon ein
        // anderer Schritt; hier bliebe es bei einer zweiten Meldung.
        $uebersichtFehlt = 'SHOP_PATH_MISSING' === $e->getId();
    }

    if ($zahlen['seiten'] + $zahlen['entfernt'] > 0 || $uebersichtFehlt) {
        // Erwartet der Vorlagensatz die Übersicht anderswo, als HugoCMS sie
        // freigibt, finden seine Vorlagen sie nicht — die Kategorieseite zeigt
        // dann nur die alphabetische Liste
        try {
            $vorlage = shopCategoryGroupsTemplatePath($db, $kanal);
            $freigabe = shopHugoCmsGrantsRequired($db, $kanal)['categoryGroups'];
            if ('' !== $vorlage && $vorlage !== $freigabe) {
                $sagen(sprintf('Warnung: Der Vorlagensatz erwartet die Kategorieübersicht unter %s, HugoCMS gibt %s frei — '
                    .'seine Vorlagen finden sie dort nicht. In HugoCMS die Freigabe „Kategorieübersicht“ auf %s setzen '
                    .'(Projekteinstellungen → Shop-Erweiterung).', $vorlage, $freigabe, $vorlage));
            }
        } catch (Throwable $e) {
            // Vorlagensatz oder Freigaben fehlen: das meldet der nächste Schritt
        }
        try {
            $übersicht = shopWriteCategoryGroups($db, $kanal);
            if ($übersicht['changed']) {
                $bilanz['kategorien'] += 1;
                $sagen($übersicht['categories'] > 0
                    ? sprintf('Kategorieübersicht geschrieben: %d Kategorien in %d Gruppen', $übersicht['categories'], $übersicht['groups'])
                    : 'Kategorieübersicht entfernt: keine Kategorien');
            }
        } catch (Throwable $e) {
            $fehler('Kategorieübersicht fehlgeschlagen: '.$e->getMessage());
        }
    }

    // An HugoCMS übertragen und dort bauen lassen. Übertragen wird auch ohne
    // Änderung in diesem Lauf — HugoCMS könnte hinterher sein (neue Webseite,
    // gescheiterter Lauf); was unverändert ist, erkennt die Übertragung selbst.
    if (shopHugoCmsPublish($db, $kanal, $sagen, $fehler, $bauen, $zahlen['bauen'])) {
        $bilanz['gebaut'] = true;
    }
}

// Höchstzahl gespeicherter Zeilen je Lauf. „Alle Produkte“ meldet eine Zeile
// je Seite; darüber hinaus bleiben Anfang und Ende stehen, dazwischen ein
// Hinweis — dort stehen der Bau und das Ergebnis.
const SHOP_RUN_OUTPUT_LINES = 20000;

/**
 * Speichert die Ausgabe eines Laufs bei seinen Aufträgen
 *
 * Nur, wenn der Lauf Aufträge erledigt hat, die es noch gibt — sonst hätte
 * niemand einen Status, über den er die Ausgabe öffnen könnte. Lauf und
 * Verweise entstehen in einer Anweisung.
 *
 * @param object $db Company-Datenbankverbindung
 * @param string $beginn Beginn des Laufs (Y-m-d H:i:s)
 * @param array $zeilen Meldungen des Laufs
 * @param array $ids bearbeitete Aufträge
 * @return void
 */
function shopSaveRun($db, string $beginn, array $zeilen, array $ids): void {
    $ids = array_values(array_filter(array_map('intval', $ids), fn($id) => $id > 0));
    if (!$ids) {
        return;
    }
    if (count($zeilen) > SHOP_RUN_OUTPUT_LINES) {
        $haelfte = intdiv(SHOP_RUN_OUTPUT_LINES, 2);
        $zeilen = array_merge(
            array_slice($zeilen, 0, $haelfte),
            [sprintf('… %d Zeilen ausgelassen …', count($zeilen) - 2 * $haelfte)],
            array_slice($zeilen, -$haelfte)
        );
    }

    $db->execute(
        "WITH lauf AS (
             INSERT INTO batchjob_run_hugoshop (itime, finished, output)
             SELECT CAST(:beginn AS timestamp), localtimestamp(0), :output
              WHERE EXISTS (SELECT 1 FROM batchjob_hugoshop
                             WHERE id = ANY(string_to_array(:ids_pruefen, ',')::int[]))
             RETURNING id)
         UPDATE batchjob_hugoshop b
            SET run_id = lauf.id
           FROM lauf
          WHERE b.id = ANY(string_to_array(:ids, ',')::int[])",
        [
            ':beginn'      => $beginn,
            ':output'      => implode("\n", $zeilen),
            ':ids_pruefen' => implode(',', $ids),
            ':ids'         => implode(',', $ids),
        ]
    );
}

// Die Verkaufskanäle: Modulrahmen und Module, darunter der HugoShop mit der
// Abarbeitung der Aufträge dieser Datei (dev/shop-verkaufskanaele.md, Schritt 4)
require_once __DIR__.'/../channels/channels.php';

// Kanalbilder und Medienbibliothek: eBay-Angebote und der Läufer ziehen
// Bildformate nach, die ein Marktplatz nicht nimmt — auch aus den
// Kommandozeilen-Einstiegen, die lib/shop.php nicht laden
require_once __DIR__.'/../../customer_vendor/filemanager.php';
require_once __DIR__.'/channel_images.php';
require_once __DIR__.'/media.php';
