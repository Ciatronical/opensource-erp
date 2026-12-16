<?php
// backend/api/shop/channels/hugoshop.php
//
// Verkaufskanal HugoShop: die eigene Shop-Webseite, gebaut mit Hugo
// (dev/shop-veroeffentlichung.md, dev/shop-hugocms-trennung.md). Erstes Modul
// nach channels/channels.php.
//
// Die Aufträge schreiben und entfernen Produktseiten, gleichen das
// Webseiten-Paket ab und fragen PayPal nach schwebenden Zahlungen. Paket,
// Kategorieübersicht und Bau nach den Aufträgen erledigt shopPublishRun() in
// lib/publish.php.
//
// Mehrere HugoShops (dev/shop-mehrere-kanaele.md): jeder Auftrag trägt seinen
// Kanal (channel_id) und wirkt nur auf dessen Webseite.

/**
 * Auftragsarten des HugoShops
 *
 * @return array
 */
function shopChannelHugoshopJobFunctions(): array {
    return shopJobFunctions();
}

/**
 * Ist der HugoShop eingeschaltet?
 *
 * @param object $db Company-Datenbankverbindung
 * @param int $kanal HugoShop
 * @return bool
 */
function shopChannelHugoshopActive($db, int $kanal): bool {
    $zeile = $db->getOne(
        "SELECT shop_active_channel_id(CAST(:kanal AS integer)) IS NOT NULL AS an",
        [':kanal' => $kanal]
    );
    return in_array($zeile['an'] ?? false, [true, 't', 1, '1'], true);
}

/**
 * Dateinamen der Seiten aller Artikel, die im HugoShop angeboten werden
 *
 * Unabhängig davon, ob der Kanal eingeschaltet ist: remove_all läuft, wenn er
 * gerade abgeschaltet wurde.
 *
 * @param object $db Company-Datenbankverbindung
 * @param int $kanal HugoShop
 * @return array parts.id => Dateiname ohne Pfad
 */
function shopChannelHugoshopPages($db, int $kanal): array {
    $zeilen = $db->getAll(
        "SELECT p.id, p.partnumber, COALESCE(pe.hugoshop_hyperlink, '') AS hyperlink
           FROM parts_channel_shop pc
           JOIN parts p ON p.id = pc.parts_id
           LEFT JOIN parts_ext pe ON pe.parts_id = p.id
          WHERE pc.channel_id = CAST(:kanal AS integer)
            AND pc.active
          ORDER BY p.id",
        [':kanal' => $kanal]
    );

    $namen = [];
    foreach ($zeilen as $zeile) {
        try {
            $namen[(int)$zeile['id']] = shopPageFileName(['shop'    => ['hyperlink'  => (string)$zeile['hyperlink']],
                                                             'artikel' => ['partnumber' => (string)$zeile['partnumber']]]);
        } catch (ApiError $e) {
            // Ohne Namen gibt es auch keine Seite
        }
    }
    return $namen;
}

/**
 * Produktseiten unter einem Namen, den kein angebotener Artikel mehr trägt
 *
 * Jede Seite nennt ihren Artikel (SHOP_PAGE_PART_KEY). Daraus folgt:
 *
 *   - Artikel umbenannt: Die Seite bleibt und verweist auf die neue
 *     (shopPageAsMoved). Sie wird bei jedem Lauf mit der neuen abgeglichen —
 *     Text und Preis bleiben aktuell, und nach einer weiteren Umbenennung
 *     nennt sie die letzte Adresse statt einer Zwischenstation.
 *   - Artikel umbenannt, neue Seite noch nicht geschrieben (automatisches
 *     Veröffentlichen aus): Die Seite bleibt unverändert, bis es sie gibt.
 *   - Artikel nicht mehr im Shop, unbekannt oder nicht versendbar: Die Seite
 *     verschwindet aus der Bereitstellung, HugoCMS nimmt sie aus dem Inhalt
 *     der Webseite. Ebenso, wenn der neue Name bei Hugo dieselbe Adresse
 *     ergibt („a b“ und „a-b“) — zwei Seiten schrieben sonst eine Datei.
 *
 * Sicher, weil in der Bereitstellung nur OSERP schreibt (wie
 * shopStagingFollowGrants): Jede Markdown-Datei im Verzeichnis der
 * Produktseiten ist eine Produktseite von OSERP. Dateien mit „_“ vorn
 * (_index.md) bleiben trotzdem unberührt.
 *
 * @param object $db Company-Datenbankverbindung
 * @param int $kanal HugoShop
 * @return array verweise (neu oder geändert geschrieben), entfernt — Dateinamen
 * @throws ApiError SHOP_HUGOCMS_GRANTS, SHOP_PATH_* (Verzeichnis nicht bestimmbar), SHOP_WRITE_FAILED
 */
function shopChannelHugoshopOldPages($db, int $kanal): array {
    $ergebnis = ['verweise' => [], 'entfernt' => []];
    $verzeichnis = shopContentDir($db, $kanal);
    if (!is_dir($verzeichnis)) {
        return $ergebnis;
    }
    $namen = shopChannelHugoshopPages($db, $kanal);
    $gueltig = array_flip($namen);
    $alte = array_filter(
        array_map('basename', glob($verzeichnis.'/*.md') ?: []),
        fn($name) => '_' !== $name[0] && !isset($gueltig[$name])
    );
    if (!$alte) {
        return $ergebnis;
    }

    $vergeben = array_flip(array_map('shopHugoPath', $namen));
    $an = shopChannelHugoshopActive($db, $kanal);
    $bauschluessel = portalHugoBuildKey(portalHugoVersion($db, shopWebsiteOfChannel($db, $kanal)));

    foreach ($alte as $name) {
        $datei = $verzeichnis.'/'.$name;
        $partsId = shopPagePartId($datei);
        $neu = $namen[$partsId] ?? '';
        $adresse = '' === $neu ? '' : shopPageUrl($db, $kanal, $neu);

        if ('' !== $adresse && !isset($vergeben[shopHugoPath($name)])) {
            if (is_file($verzeichnis.'/'.$neu)) {
                $inhalt = (string)file_get_contents($verzeichnis.'/'.$neu);
                // Eine Weiterleitung auf den Nachfolgeartikel gilt unverändert
                if (!shopPageIsForward($inhalt)) {
                    $inhalt = shopPageAsMoved($inhalt, $adresse, $bauschluessel);
                }
                if ($inhalt !== file_get_contents($datei)) {
                    if (false === file_put_contents($datei, $inhalt, LOCK_EX)) {
                        throw new ApiError('SHOP_WRITE_FAILED', 'Datei nicht schreibbar: '.$datei);
                    }
                    $ergebnis['verweise'][] = $name;
                }
                continue;
            }
            if ($an && '' === shopPageBlocker(shopPageData($db, $kanal, $partsId))) {
                continue;
            }
        }
        if (unlink($datei)) {
            $ergebnis['entfernt'][] = $name;
        }
    }
    return $ergebnis;
}

/**
 * Produktseiten veralteter Artikel mit Nachfolger
 *
 * Nach den Aufträgen eines Laufs, über alle Artikel mit Nachfolger: Die Seite
 * leitet weiter (shopPageAsForward), sobald der Artikel veraltet ist und die
 * Seite des Nachfolgers in der Bereitstellung liegt — vorher führte sie ins
 * Leere. Trifft das nicht mehr zu (Artikel wieder aktiv, Nachfolger aus dem
 * Shop genommen), entsteht wieder die gewöhnliche Seite. Den Namen der Seite
 * des Nachfolgers liest jeder Lauf neu; eine Umbenennung zieht so nach.
 *
 * @param object $db Company-Datenbankverbindung
 * @param int $kanal HugoShop
 * @return array Dateinamen der neu geschriebenen Weiterleitungen
 * @throws ApiError SHOP_HUGOCMS_GRANTS, SHOP_PATH_*, SHOP_WRITE_FAILED
 */
function shopChannelHugoshopForwardPages($db, int $kanal): array {
    if (!shopChannelHugoshopActive($db, $kanal)) {
        return [];
    }
    $zeilen = $db->getAll(
        "SELECT pe.parts_id, p.partnumber, COALESCE(pe.hugoshop_hyperlink, '') AS hyperlink,
                z.id AS ziel_id, z.partnumber AS ziel_partnumber,
                COALESCE(ze.hugoshop_hyperlink, '') AS ziel_hyperlink,
                COALESCE(NULLIF(zc.title, ''), z.description) AS ziel_titel
           FROM parts_ext pe
           JOIN parts p ON p.id = pe.parts_id
           JOIN parts_channel_shop pc ON pc.parts_id = p.id AND pc.channel_id = CAST(:kanal AS integer) AND pc.active
           LEFT JOIN parts z ON z.id = shop_part_successor(p.id, CAST(:kanal_nachfolger AS integer))
           LEFT JOIN parts_ext ze ON ze.parts_id = z.id
           LEFT JOIN parts_channel_shop zc ON zc.parts_id = z.id AND zc.channel_id = pc.channel_id
          WHERE pe.successor_parts_id IS NOT NULL
          ORDER BY pe.parts_id",
        [':kanal' => $kanal, ':kanal_nachfolger' => $kanal]
    );
    $verzeichnis = $zeilen ? shopContentDir($db, $kanal) : '';
    if (!$zeilen || !is_dir($verzeichnis)) {
        return [];
    }
    $bauschluessel = portalHugoBuildKey(portalHugoVersion($db, shopWebsiteOfChannel($db, $kanal)));

    $geschrieben = [];
    foreach ($zeilen as $zeile) {
        $partsId = (int)$zeile['parts_id'];
        $name = shopPageSlug((string)$zeile['hyperlink'], (string)$zeile['partnumber']).'.md';
        $datei = $verzeichnis.'/'.$name;
        $bisher = is_file($datei) ? (string)file_get_contents($datei) : '';

        $ziel = null === $zeile['ziel_id']
            ? '' : shopPageSlug((string)$zeile['ziel_hyperlink'], (string)$zeile['ziel_partnumber']).'.md';
        $adresse = '' === $ziel ? '' : shopPageUrl($db, $kanal, $ziel);
        $bereit = '' !== $adresse && is_file($verzeichnis.'/'.$ziel)
            && !preg_match('/^draft:\s*true\s*$/m', (string)file_get_contents($verzeichnis.'/'.$ziel));

        if (!$bereit) {
            if (shopPageIsForward($bisher)) {
                shopWriteProductPage($db, $kanal, $partsId);
            }
            continue;
        }
        $inhalt = shopPageAsForward($partsId, (string)$zeile['ziel_titel'], $adresse, $bauschluessel);
        if ($inhalt === $bisher) {
            continue;
        }
        if (false === file_put_contents($datei, $inhalt, LOCK_EX)) {
            throw new ApiError('SHOP_WRITE_FAILED', 'Datei nicht schreibbar: '.$datei);
        }
        $geschrieben[] = $name;
    }
    return $geschrieben;
}

/**
 * Reagiert auf Ein- und Ausschalten des HugoShops (V16)
 *
 * Aus: je nach channel_off_pages des Kanals die Seiten als Entwurf stehen lassen
 * (draft_all, Vorgabe) oder entfernen (remove_all). An: alle Seiten neu
 * schreiben. Ein noch offener Auftrag der Gegenrichtung wird vorher gelöscht —
 * sonst hinterließe aus-an-aus die Seiten veröffentlicht, weil der zweite
 * Auftrag als Doppel des ersten nicht angelegt würde.
 *
 * @param object $db Company-Datenbankverbindung
 * @param int $kanal HugoShop
 * @param bool $an eingeschaltet
 * @return void
 */
function shopChannelHugoshopSwitched($db, int $kanal, bool $an): void {
    $db->execute(
        "DELETE FROM batchjob_hugoshop
          WHERE result IS NULL
            AND channel_id = CAST(:kanal AS integer)
            AND function = ANY(string_to_array(:gegenrichtung, ','))",
        [':kanal' => $kanal,
         ':gegenrichtung' => $an ? 'remove_all,draft_all' : 'publish_all,publish_part,remove_all,draft_all']
    );

    if ($an) {
        shopQueueJob($db, 'publish_all', '', null, $kanal);
        return;
    }
    shopQueueJob($db, 'remove' === shopChannelValue($db, $kanal, 'channel_off_pages', 'draft') ? 'remove_all' : 'draft_all',
                 '', null, $kanal);
}

/**
 * Arbeitet einen Auftrag des HugoShops ab
 *
 * Vermerkt das Ergebnis selbst (shopJobResult). Wirft bei Fehlern; der Läufer
 * vermerkt dann den Auftrag als fehlgeschlagen.
 *
 * @param object $db Company-Datenbankverbindung
 * @param array $auftrag Zeile aus shopOpenJobs()
 * @param callable $sagen Fortschritt
 * @param callable $fehler Fehlermeldung, wird gezählt
 * @param array $bilanz Zähler des Laufs (seiten, entfernt, kit — je Webseite über shopSiteTally)
 * @return void
 */
function shopChannelHugoshopRunJob($db, array $auftrag, callable $sagen, callable $fehler, array &$bilanz): void {
    $id = (int)$auftrag['id'];
    $kanal = (int)$auftrag['channel_id'];

    switch ($auftrag['function']) {
        case 'publish_part':
            // Abgeschaltet schreibt der HugoShop keine Seiten (V16): ein
            // Auftrag von vor dem Abschalten brächte sonst eine Seite zurück,
            // die remove_all gerade entfernt hat.
            if (!shopChannelHugoshopActive($db, $kanal)) {
                $sagen('HugoShop abgeschaltet — Seite nicht geschrieben: '.$auftrag['partnumber']);
                shopJobResult($db, $id, 'ok: HugoShop abgeschaltet, nicht geschrieben');
                break;
            }
            $artikel = $db->getOne(
                "SELECT id FROM parts WHERE partnumber = :partnumber",
                [':partnumber' => $auftrag['partnumber']]
            );
            if (!$artikel) {
                throw new ApiError('PART_NOT_FOUND', 'Artikel nicht gefunden: '.$auftrag['partnumber']);
            }
            // Neuer Dateiname (Kennung der Produktseite oder Artikelnummer
            // geändert, shop_queue_page_rewrite): Die Seite unter dem alten
            // Namen bleibt und verweist nach den Aufträgen auf die neue
            // (shopChannelHugoshopOldPages)
            $alt = basename((string)($auftrag['param'] ?? ''));
            $alteSeite = '' !== $alt && shopPageClaim($db, $kanal, $alt, (int)$artikel['id']);
            try {
                $ergebnis = shopWriteProductPage($db, $kanal, (int)$artikel['id']);
            } catch (ApiError $e) {
                // Ohne passende Versandart ist die Seite zum Entwurf geworden —
                // gebaut werden muss trotzdem, sonst bliebe sie online
                if ('SHIPPING_UNFIT_DRAFT' === $e->getId()) {
                    shopSiteTally($bilanz, $kanal, 'seiten');
                }
                // Die Artikelnummer gehört in die Meldung: im Lauf steht sonst
                // nur die Nummer des Auftrags
                throw new ApiError($e->getId(), 'Artikel '.$auftrag['partnumber'].': '.$e->getMessage());
            }
            shopSiteTally($bilanz, $kanal, 'seiten');
            $sagen('Seite geschrieben: '.basename($ergebnis['file']));
            shopJobResult($db, $id, 'ok: '.basename($ergebnis['file'])
                .($alteSeite && $alt !== basename($ergebnis['file']) ? ', alte Seite '.$alt.' bleibt mit Verweis' : ''));
            break;

        case 'publish_all':
            $anzahl = 0;
            $gescheitert = 0;
            $entwuerfe = 0;
            $ersterFehler = '';
            $geschrieben = [];
            foreach (shopListedParts($db, $kanal) as $artikel) {
                try {
                    shopWriteProductPage($db, $kanal, (int)$artikel['id']);
                    $anzahl++;
                    $geschrieben[] = (string)$artikel['partnumber'];
                } catch (ApiError $e) {
                    $gescheitert++;
                    // Zum Entwurf gewordene Seite: der Bau muss sie entfernen
                    if ('SHIPPING_UNFIT_DRAFT' === $e->getId()) {
                        $entwuerfe++;
                    }
                    if ('' === $ersterFehler) {
                        $ersterFehler = $e->getMessage();
                    }
                    // Nur die ersten Fehler im Wortlaut: trifft der
                    // Grund alle Artikel — ein fehlendes Verzeichnis
                    // etwa —, kämen sonst Tausende gleicher Zeilen.
                    if ($gescheitert <= SHOP_MELDUNGEN_JE_AUFTRAG) {
                        $fehler('Artikel '.$artikel['partnumber'].': '.$e->getMessage());
                    } else {
                        $bilanz['fehler']++;
                    }
                }
            }
            shopSiteTally($bilanz, $kanal, 'seiten', $anzahl + $entwuerfe);
            // „Alle Produkte" gleicht jede Seite mit HugoCMS ab und baut die
            // Webseite immer neu — auch wenn sich seit dem letzten Lauf nichts
            // geändert hat. Dort gelöschte oder veränderte Seiten kommen so
            // zurück, und der Bau samt Ausgabe steht in jedem Fall im Lauf.
            shopSiteTally($bilanz, $kanal, 'bauen');
            $stand = sprintf('%d Seiten geschrieben, %d fehlgeschlagen', $anzahl, $gescheitert);
            if ($gescheitert > SHOP_MELDUNGEN_JE_AUFTRAG) {
                $sagen(sprintf('… und %d weitere Artikel, nicht einzeln aufgeführt',
                    $gescheitert - SHOP_MELDUNGEN_JE_AUFTRAG));
            }
            $sagen($stand);
            // Ein Auftrag, bei dem kein Artikel durchkam, ist kein
            // erfolgreicher Auftrag — sonst stünde ein grüner Haken an
            // einem Lauf, der nichts zustande gebracht hat.
            shopJobResult($db, $id, $gescheitert > 0
                ? 'Fehler: '.$stand.' — '.$ersterFehler
                : 'ok: '.$anzahl.' Seiten');
            // Ältere Einzelaufträge dieses HugoShops sind damit erledigt: ihre
            // Seite hat dieser Auftrag eben geschrieben. Ohne das schriebe der
            // nächste Lauf jede dieser Seiten noch einmal und baute erneut.
            // Nur Aufträge, die vor diesem angelegt wurden (ein späterer kann
            // eine Änderung meinen, die hier noch nicht dabei war), und nur
            // für Artikel, deren Seite geschrieben wurde — gescheiterte
            // behalten ihren Auftrag. Sie teilen das Ergebnis der Webseite
            // (Übertragung, Bau) mit diesem Auftrag: shopSiteJobResults().
            $erledigt = $db->getAll(
                "UPDATE batchjob_hugoshop b
                    SET result = 'ok: durch Auftrag ' || CAST(:id AS text) || ' (alle veröffentlichen) erledigt',
                        run_id = COALESCE(b.run_id, (SELECT a.run_id FROM batchjob_hugoshop a WHERE a.id = :id))
                  WHERE b.result IS NULL
                    AND b.function = 'publish_part'
                    AND b.channel_id = :kanal
                    AND b.id < :id
                    AND b.partnumber IN (SELECT jsonb_array_elements_text(CAST(:geschrieben AS jsonb)))
                 RETURNING b.id",
                [':id' => $id, ':kanal' => $kanal, ':geschrieben' => json_encode($geschrieben, JSON_UNESCAPED_UNICODE | JSON_UNESCAPED_SLASHES)]
            );
            if ($erledigt) {
                foreach ($erledigt as $zeile) {
                    $bilanz['webseiten_ids'][$kanal][] = (int)$zeile['id'];
                }
                $sagen(sprintf('%d ältere Einzelaufträge damit erledigt', count($erledigt)));
            }
            break;

        case 'remove_part':
            $weg = shopRemovePage($db, $kanal, (string)($auftrag['param'] ?? ''));
            if ($weg) {
                shopSiteTally($bilanz, $kanal, 'entfernt');
            }
            $sagen('Seite entfernt: '.$auftrag['param'].($weg ? '' : ' (gab es nicht)'));
            shopJobResult($db, $id, $weg ? 'ok: entfernt' : 'ok: gab es nicht');
            break;

        case 'remove_all':
            // V16: beim Abschalten des HugoShops alle Seiten der dort
            // angebotenen Artikel entfernen — ein Auftrag statt Tausender
            // einzelner. Die Artikelzeilen bleiben stehen; beim Einschalten
            // schreibt publish_all die Seiten neu.
            $entfernt = 0;
            foreach (shopChannelHugoshopPages($db, $kanal) as $datei) {
                if (shopRemovePage($db, $kanal, $datei)) {
                    $entfernt++;
                }
            }
            shopSiteTally($bilanz, $kanal, 'entfernt', $entfernt);
            $sagen(sprintf('Alle Seiten entfernt: %d Dateien', $entfernt));
            shopJobResult($db, $id, 'ok: '.$entfernt.' entfernt');
            break;

        case 'draft_all':
            // V16, Vorgabe: beim Abschalten die Seiten der angebotenen Artikel
            // als Entwurf neu schreiben. Hugo veröffentlicht sie dann nicht
            // mehr; die Dateien bleiben, publish_all macht sie beim Einschalten
            // wieder zu gewöhnlichen Seiten.
            $anzahl = 0;
            $gescheitert = 0;
            foreach ($db->getAll(
                "SELECT p.id, p.partnumber
                   FROM parts_channel_shop pc
                   JOIN parts p ON p.id = pc.parts_id
                  WHERE pc.channel_id = CAST(:kanal AS integer) AND pc.active
                  ORDER BY p.id",
                [':kanal' => $kanal]
            ) as $artikel) {
                try {
                    shopWriteProductPage($db, $kanal, (int)$artikel['id'], true);
                    $anzahl++;
                } catch (ApiError $e) {
                    $gescheitert++;
                    if ($gescheitert <= SHOP_MELDUNGEN_JE_AUFTRAG) {
                        $fehler('Artikel '.$artikel['partnumber'].': '.$e->getMessage());
                    }
                }
            }
            shopSiteTally($bilanz, $kanal, 'seiten', $anzahl);
            $stand = sprintf('%d Seiten als Entwurf, %d fehlgeschlagen', $anzahl, $gescheitert);
            $sagen($stand);
            shopJobResult($db, $id, ($gescheitert > 0 ? 'Fehler: ' : 'ok: ').$stand);
            break;

        case 'sync_kit':
            $kit = shopSyncKit($db, $kanal);
            shopSiteTally($bilanz, $kanal, 'kit', shopKitChanges($kit));
            $sagen(sprintf('Paket abgeglichen: %d kopiert, %d entfernt%s',
                $kit['kopiert'], $kit['entfernt'], $kit['config'] ? ', Konfiguration neu' : ''));

            // „Shop-Benutzerschnittstelle installieren“ (installPortalUi): die
            // Webseite wird auch gebaut, wenn das Paket schon aktuell war —
            // etwa weil ein früherer Bau fehlschlug oder die Mounts erst
            // danach eingetragen wurden.
            if (SHOP_KIT_INSTALL === ($auftrag['param'] ?? null)) {
                shopSiteTally($bilanz, $kanal, 'bauen');
            }
            shopJobResult($db, $id, sprintf('ok: %d kopiert, %d entfernt', $kit['kopiert'], $kit['entfernt']));
            break;

        case 'write_categories':
            // Sortiment geändert (dev/shop-sortiment.md): nur die Übersicht,
            // keine Produktseite. Die Übertragung an HugoCMS danach erkennt die
            // geänderte Datei und baut.
            $uebersicht = shopWriteCategoryGroups($db, $kanal);
            if ('' === $uebersicht['file']) {
                $stand = 'Der Vorlagensatz sieht keine Kategorieübersicht vor';
            } elseif (!$uebersicht['changed']) {
                $stand = 'Kategorieübersicht unverändert';
            } elseif ($uebersicht['categories'] > 0) {
                $stand = sprintf('Kategorieübersicht geschrieben: %d Kategorien in %d Gruppen',
                    $uebersicht['categories'], $uebersicht['groups']);
            } else {
                $stand = 'Kategorieübersicht entfernt: keine Kategorien';
            }
            $sagen($stand);
            shopJobResult($db, $id, 'ok: '.$stand);
            break;

        case 'reconcile_payments':
            // Gebucht wird nichts (lib/payment.php). Eine gescheiterte
            // Zahlung zählt als Fehler: die Rechnung ist unbezahlt, die
            // Ware vielleicht schon unterwegs — das soll jemand sehen.
            $zahlungen = paymentsReconcile($db);
            $anzahl = array_count_values(array_column($zahlungen, 'result'));
            $auffaellig = [];
            foreach ($zahlungen as $zahlung) {
                $zeile = 'Rechnung '.$zahlung['invnumber'].': '.$zahlung['result'];
                if ('bezahlt' === $zahlung['result']) {
                    $zeile .= ' — Zahlungseingang von Hand buchen';
                } elseif ('offen' !== $zahlung['result']) {
                    $auffaellig[] = 'Rechnung '.$zahlung['invnumber'].' '.$zahlung['result'];
                    $zeile .= isset($zahlung['detail']) ? ' ('.$zahlung['detail'].')' : '';
                }
                if ('gescheitert' === $zahlung['result']) {
                    writeLog('[SHOP] PayPal-Zahlung gescheitert: Rechnung '.$zahlung['invnumber'], true, DLOG_ERR);
                }
                $sagen($zeile);
            }
            $stand = sprintf('%d geprüft, %d bezahlt, %d offen',
                count($zahlungen), $anzahl['bezahlt'] ?? 0, $anzahl['offen'] ?? 0);
            if ($auffaellig) {
                $fehler('Zahlungsabgleich: '.$stand.' — '.implode(', ', $auffaellig));
                shopJobResult($db, $id, 'Fehler: '.$stand.' — '.implode(', ', $auffaellig));
            } else {
                shopJobResult($db, $id, 'ok: '.$stand);
            }
            break;

        default:
            $fehler('Auftrag '.$id.': unbekannte Funktion '.$auftrag['function']);
            shopJobResult($db, $id, 'Fehler: unbekannte Funktion '.$auftrag['function']);
    }
}
