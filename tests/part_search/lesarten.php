<?php
// tests/part_search/lesarten.php
//
// Online-Teilesuche: wie Verfügbarkeitstexte zu Vorbestellung, Jahreszeit und „ab Werk“ gelesen werden.
// Die Fälle gehören zu den beiden Mustern, die tools/part-search-hint-patterns.php aus Wortlisten baut
// (Zeilen 121 und 191 der Hinweisdaten). run.php prüft jeden Fall; mutation.php prüft, dass zu jedem Wort
// der Wortlisten ein Fall gehört. Wer ein Wort ergänzt, ergänzt hier einen Text dazu.
//
// Bezugstag ist Donnerstag, der 24.12.2026. Die Lesarten:
//   unbekannt            weder lieferbar noch nicht lieferbar, keine Staffel
//   sofort               lieferbar, eine Staffel „heute“
//   nein                 nicht lieferbar, keine Liefer-Staffel
//   unbekannt mit Datum  unbekannt, eine Staffel mit Datum
//   lieferbar ab Datum   lieferbar, eine Staffel mit Datum
//   unbekannt mit Frist  unbekannt, eine Staffel mit Tagen

return [
    /**
     * Lesart aus der Auswertung eines Texts
     *
     * @param bool|null $available Ergebnis von partSearchAvailability()
     * @param array     $tiers     alle Staffeln aus partSearchTiers()
     * @param array     $delivery  nur die Liefer-Staffeln (partSearchTiers() mit $deliveryOnly)
     */
    'reading' => function (?bool $available, array $tiers, array $delivery): string {
        $one = count($tiers) === 1 ? $tiers[0] : [];
        return match (true) {
            $available === null && $tiers === [] && $delivery === [] => 'unbekannt',
            $available === true && $tiers === [['days' => 0]]         => 'sofort',
            $available === false && $delivery === []                  => 'nein',
            $available === null && isset($one['date'])                => 'unbekannt mit Datum',
            $available === true && isset($one['date'])                => 'lieferbar ab Datum',
            $available === null && ($one['days'] ?? 0) > 0            => 'unbekannt mit Frist',
            default                                                   => json_encode([$available, $tiers, $delivery], JSON_UNESCAPED_UNICODE),
        };
    },

    // Regel → [Lesart, was die Gruppe prüft, Texte]
    'cases' => [
        'Vorbestellung' => [
            ['unbekannt', 'Lieferwort, dann Verhältnis- oder Hilfswort, dann Vorbestellung', [
                'Available as a pre-order', 'Available only as a pre-order', 'Available now for pre-order', 'Available on a pre-order basis', 'Verfügbar nur noch als Vorbestellung',
                'Lieferbar nur noch auf Vorbestellung', 'Verfügbar als reine Vorbestellung', 'Dostępny w ramach przedsprzedaży', 'Available via pre-order only',
                'Available through pre-order', 'Lieferbar über Vorbestellung', 'Lieferbar per Vorbestellung', 'Verfügbar für Vorbesteller', 'Dieser Artikel ist als Vorbestellung verfügbar',
                'Verfügbar ab sofort als Vorbestellung', 'Lieferbar jetzt nur auf Vorbestellung', 'Jetzt verfügbar zur Vorbestellung', 'Now available to pre-order', 'Available to pre-order',
                'Available to pre-order now', 'Available for preorder today', 'Available for pre-ordering', 'Verfügbar zum Vorbestellen', 'Jetzt zum Vorbestellen verfügbar',
                'Lieferbar nur bei Vorbestellung', 'Verfügbar bei Vorbestellung', 'Verfügbar gegen Vorbestellung', 'Lieferbar nur gegen Vorbestellung', 'Available with pre-order',
                'Dostępny tylko w przedsprzedaży', 'Dostępny wyłącznie na przedsprzedaż', 'Dostępny w trybie przedsprzedaży', 'Produkt dostępny w przedsprzedaży', 'In stock for pre-order',
                'Auf Lager für Vorbesteller', 'Sofort lieferbar für Vorbesteller', 'Verfügbar ab Release als Vorbestellung', 'Lieferbar erst nach Vorbestellung',
                'Available only after pre-order', 'Dostępny dopiero po przedsprzedaży', 'Verfügbar ausschließlich auf Vorbestellung', 'Erhältlich nur auf Vorbestellung',
                'Verfügbar im Vorverkauf', 'Available on presale', 'Lieferbar nach Vormerkung', 'Vorreserviert, sofort lieferbar',
            ]],
            ['unbekannt', 'Trennzeichen zwischen Lieferwort und Vorbestellung', [
                'Pre-order item - available', 'Vorbestellartikel - verfügbar', 'Verfügbar (auf Vorbestellung)', 'Available (pre-order only)', 'Available — pre-order',
                'Verfügbar: Vorbestellung möglich', 'Lieferbar – jetzt vorbestellen', 'Available - pre-order today', 'Lieferbar (Vorbestellung erforderlich)',
                'Lieferbar, Vorbestellung erforderlich', 'Verfügbar - Vorbestellung nötig', 'Available, pre-order required', 'Vorbestellung erforderlich, sofort lieferbar',
                'Sofort bestellbar, Vorbestellung', 'Lieferbar - nur Vorbestellungen', 'Vorbestellware, lieferbar', 'Vorbestellung! Lieferbar', 'Vorbestellung | lieferbar',
                'Vorbestellung (lieferbar)', 'Vorbestellung - sofort lieferbar nach Wareneingang', 'Bestellbar / Vorbestellung - verfügbar', 'Lieferbar: Vorbestellung, sofort verfügbar',
                'Verfügbar - Vorbestellung jetzt lieferbar', 'Vorbestellartikel – jetzt sofort lieferbar', 'Available ― pre-order', 'Lieferbar; nur Vorbestellung',
                'Lieferbar | nur Vorbestellung', 'Vorbestellung — lieferbar', 'Vorbestellung ― lieferbar', 'Vorbestellung; lieferbar', 'Vorbestellung! Sofort lieferbar',
                'Vorbestellung | sofort', 'Vorbestellung, lieferbar', 'Vorbestellung - lieferbar', 'Lieferbar — Vorbestellung',
            ]],
            ['unbekannt', 'Zeitwort an der Vorbestellung: „ab sofort vorbestellbar“ ist nicht sofort lieferbar', [
                'Vorbestellung ab sofort möglich', 'Ab sofort vorbestellbar', 'Vorbestellungen sind ab sofort möglich', 'Pre-orders are now open', 'Vorbestellung: ab sofort',
                'Jetzt vorbestellen', 'Pre-order now', 'Przedsprzedaż od ręki', 'Vorbestellung heute möglich', 'Pre-order with same day confirmation', 'Pre-order available immediately',
                'Pre-order right away', 'Przedsprzedaż dostępna dziś',
            ]],
            ['unbekannt', 'Lagerwörter („Auf Lager: Vorbestellung“)', [
                'Auf Lager: Vorbestellung', 'In stock: pre-order', 'Lagernd nur auf Vorbestellung', 'Ab Lager lieferbar nur auf Vorbestellung', 'Vorbestellung – ab Lager lieferbar',
                'W magazynie: przedsprzedaż', 'In stock (pre-order)', 'On hand: back-order', 'Na stanie: przedsprzedaż', 'Vorrätig: Vorbestellung', 'Auf Lager - Vorbestellung',
                'In stock - pre-order', 'Ab Lager nur auf Vorbestellung', 'Auf Lager: Vorbestellung - jetzt',
            ]],
            ['unbekannt', 'Etikett vor dem Lieferwort („Lager: lieferbar – Vorbestellung“)', [
                'Lager: lieferbar – Vorbestellung', 'Verfügbarkeit: lieferbar – Vorbestellung', 'Verfügbarkeit: sofort – nur Vorbestellung', 'Status: lieferbar (Vorbestellung)',
                'Lieferstatus: verfügbar - Vorbestellung', 'Lager: verfügbar, nur Vorbestellung', 'Availability: available - pre-order', 'Stock: in stock – pre-order only',
                'Dostępność: dostępny – przedsprzedaż', 'Vorbestellung – Lager: sofort', 'Vorbestellung: Verfügbarkeit: lieferbar', 'Bestand: lieferbar auf Vorbestellung',
                'Lieferbar: ja – Vorbestellung', 'Lieferbar: sofort – Vorbestellung', 'Verfügbarkeit: ja (Vorbestellung)', 'In stock: yes - pre-order',
                'Auf Lager: sofort – nur Vorbestellung', 'Vorbestellung – Lieferbar: ja', 'Lagernd: sofort – Vorbestellung', 'Vorrätig: ja – Vorbestellung',
                'Bestand: verfügbar – Vorbestellung', 'Lagerbestand: lieferbar – Vorbestellung', 'In stock: yes – pre-order', 'On hand: yes – pre-order', 'W magazynie: tak – przedsprzedaż',
                'Na stanie: tak – przedsprzedaż', 'Stan magazynowy: dostępny – przedsprzedaż', 'Inventory: available – pre-order', 'Dostępność: tak – przedsprzedaż',
                'Available: true (pre-order)', 'Lagermenge: lieferbar – Vorbestellung', 'Lagerstatus: lieferbar – Vorbestellung', 'Lieferbarkeit: sofort – Vorbestellung',
                'Stock: available – pre-order', 'Availability: yes – pre-order', 'Verfügbarkeit: ja – Vorbestellung', 'Lager: ja – Vorbestellung',
            ]],
            ['unbekannt', 'Wörter davor, die keine Verneinung sind', [
                'Aktualnie przedsprzedaż dostępna', 'Piano pre-order available', 'Kein Rabatt - Vorbestellung verfügbar', 'Not discounted - pre-order available',
                'Nicht mehr lange verfügbar als Vorbestellung', 'Nicht nur Vorbestellung verfügbar',
            ]],
            ['unbekannt', 'Wörter für „nur“ hinter dem Trennzeichen', [
                'Lieferbar – erst nach Vorbestellung', 'Dostępny – dopiero po przedsprzedaży', 'Verfügbar – ausschließlich auf Vorbestellung', 'Lieferbar – lediglich auf Vorbestellung',
                'Available – exclusively by pre-order', 'Dostępny – wyłącznie w przedsprzedaży', 'Verfügbar – nur noch auf Vorbestellung', 'Available – only on pre-order',
                'Dostępny – tylko w przedsprzedaży',
            ]],
            ['unbekannt', 'Füllwörter hinter dem Trennzeichen', [
                'Lieferbar – aktuell nur auf Vorbestellung', 'Lieferbar – derzeit auf Vorbestellung', 'Available – currently on pre-order', 'Dostępny – teraz w przedsprzedaży',
                'Verfügbar – momentan nur als Vorbestellung', 'Lieferbar – zurzeit nur auf Vorbestellung', 'Verfügbar – bereits als Vorbestellung',
                'Lieferbar – schon jetzt auf Vorbestellung', 'Verfügbar – wieder auf Vorbestellung', 'Available – already on pre-order', 'Available – again on pre-order',
                'Dostępny – już w przedsprzedaży', 'Verfügbar – ab sofort als Vorbestellung', 'Lieferbar – jetzt auf Vorbestellung',
            ]],
            ['unbekannt', 'Verhältniswörter hinter dem Trennzeichen', [
                'Lieferbar – nach Vorbestellung', 'Lieferbar – auf Vorbestellung', 'Lieferbar – mit Vorbestellung', 'Lieferbar – per Vorbestellung', 'Available – for pre-order',
                'Available – on pre-order', 'Available – upon pre-order', 'Available – via pre-order', 'Available – as pre-order', 'Available – by pre-order', 'Available – after pre-order',
                'Dostępny – po przedsprzedaży', 'Verfügbar – für Vorbesteller', 'Verfügbar – zur Vorbestellung', 'Verfügbar – als Vorbestellung', 'Verfügbar – im Vorverkauf',
                'Verfügbar – zum Vorbestellen', 'Dostępny – przy przedsprzedaży', 'Dostępny – na przedsprzedaż', 'Dostępny – w przedsprzedaży', 'Dostępny – do przedsprzedaży',
                'Lieferbar – in Vorbestellung', 'Available – to pre-order', 'Lieferbar – bei Vorbestellung', 'Lieferbar – gegen Vorbestellung', 'Available – with pre-order',
                'Available – through pre-order', 'Lieferbar – über Vorbestellung',
            ]],
            ['unbekannt', 'Artikel vor der Vorbestellung', [
                'Available – via the pre-order', 'Verfügbar – über eine Vorbestellung', 'Lieferbar – über die Vorbestellung', 'Verfügbar – nach der Vorbestellung',
                'Verfügbar – für den Vorverkauf', 'Verfügbar – mit dem Vorbestellservice', 'Available – as a pre-order', 'Lieferbar – als reine Vorbestellung',
            ]],
            ['unbekannt', 'Hilfswörter zwischen Trennzeichen und Lieferwort', [
                'Vorbestellung – ist sofort lieferbar', 'Pre-order – is available', 'Pre-orders – are available now', 'Vorbestellungen – sind möglich ab sofort',
                'Vorbestellung – wird sofort bearbeitet', 'Vorbestellungen – werden sofort bearbeitet', 'Pre-order – possible now', 'Pre-order – open now', 'Przedsprzedaż – jest dostępna',
                'Przedsprzedaże – są dostępne', 'Przedsprzedaż – możliwa od ręki', 'Vorbestellung – möglich ab sofort', 'Vorbestellung – nur sofort lieferbar',
                'Vorbestellung – jetzt lieferbar',
            ]],
            ['unbekannt', '„erforderlich“ an der Vorbestellung', [
                'Available, pre-order necessary', 'Dostępny, przedsprzedaż wymagana', 'Dostępny, przedsprzedaż konieczna', 'Lieferbar, Vorbestellung notwendig',
                'Available, pre-order needed',
            ]],
            ['unbekannt', '„nur“ an der Vorbestellung („Pre-order only – in stock“)', [
                'Pre-order only – in stock', 'Pre-order only - available now', 'Przedsprzedaż tylko – dostępny',
            ]],
            ['unbekannt', 'Artikelwörter an der Vorbestellung („Pre-order product“)', [
                'Pre-order product – available', 'Pre-Order Artikel – lieferbar', 'Pre-Order Produkt – lieferbar',
            ]],
            ['unbekannt', 'mehrere Lieferwörter vor dem Trennzeichen', [
                'Sofort erhältlich – nur Vorbestellung', 'Now orderable – pre-order', 'Lieferbar jetzt – nur auf Vorbestellung', 'Sofort ab Lager lieferbar – Vorbestellung',
                'Sofort bestellbar – Vorbestellung', 'Verfügbar derzeit – Vorbestellung',
            ]],
            ['unbekannt', 'Zusammensetzungen mit Bindestrich („Pre-Order-Artikel“)', [
                'Vorbestell-Artikel verfügbar', 'Pre-Order-Artikel lieferbar', 'Lieferbar als Vorbestell-Artikel', 'Pre-order-only, available', 'Vorbestellung-lieferbar',
                'Vorbestell-Ware: lieferbar',
            ]],
            ['unbekannt', 'Reichweite, Zahlen, mehrere Wörter', [
                'Nicht reduziert - lieferbar, nur Vorbestellung', 'Lieferbar ist dieser Artikel bei uns nur als Vorbestellung', 'Verfügbar, nur als Vorbestellung möglich',
                'Verfügbar für 19,90 € als Vorbestellung', 'Lieferbar – ab sofort nur auf Vorbestellung', 'Verfügbar, Vorbestellung ab sofort', 'Verfügbar, Vorbestellung nur',
                'Lieferbar, Vorbestellartikel',
            ]],
            ['unbekannt', 'einzelne Wörter der Listen in dem Zusammenhang, in dem sie zählen', [
                'Pre-order available right away', 'Instock: yes – pre-order', 'Available: true – pre-order', 'Sofortversand – nur Vorbestellung', 'Vorbestellung: Sofortversand',
            ]],
            ['unbekannt', 'bewusste Grenzen: im Zweifel unbekannt', [
                'Nicht als Vorbestellung verfügbar', 'Nicht mehr Vorbestellung, jetzt verfügbar', 'Available now, pre-order only for future batches',
                'Available now [pre-order for next batch]', 'Lieferbar, Vorbestellung nur bei größeren Mengen', 'Vorbestellung beendet',
            ]],
            ['sofort', 'keine Vorbestellungs-Aussage: verneint, nicht nötig, beendet, eigener Satz', [
                'Keine Vorbestellung - lieferbar', 'Kein Vorbestellartikel - lieferbar', 'Bez przedsprzedaży dostępny', 'Sofort lieferbar, erst nächste Charge nur als Vorbestellung',
                'Auf Lager, Vorbestellung nicht nötig', 'Auf Lager – auch Vorbestellung möglich', 'Sofort ab Lager, keine Vorbestellung nötig', 'Auf Lager. Vorbestellung möglich',
                'Lieferbar / Vorbestellung nicht nötig', 'Auf Lager – Vorbestellung nicht nötig', 'Pre-order ended: available now', 'Vorbestellung abgeschlossen: Artikel lieferbar',
                'Vorbestellung unnötig: sofort lieferbar', 'Vorbestellphase beendet – jetzt lieferbar', "Isn't a pre-order item - available", 'Kein Vorbestellartikel – sofort lieferbar',
                'This is not a pre-order item, in stock', 'Lieferbar – keine Vorbestellung', 'Lieferbar – Vorbestellung beendet', 'Lieferbar ohne eine Vorbestellung',
                'Kein reiner Vorbestellartikel, verfügbar', 'Auf Lager | Vorbestellung möglich', 'Sofort lieferbar / Vorbestellung nicht nötig',
                'Lieferbar / Vorbestellung nicht erforderlich', 'Lieferbar [Vorbestellung nicht notwendig]', 'Verfügbar (Vorbestellung nicht erforderlich)',
                'Verfügbar: Vorbestellung nicht erforderlich', 'In stock / pre-order not needed', 'Available / pre-order not required', 'Jetzt verfügbar - Vorbestellung nicht mehr nötig',
                'Ohne Vorbestellung lieferbar', 'Ohne Vorbestellung sofort lieferbar', 'Without pre-order available now', 'Verfügbar (Vorbestellung beendet)',
                'Lieferbar / Vorbestellung unnötig', 'Not a pre-order, available',
            ]],
            ['sofort', '„ohne Vorbestellung“ und Verneinung unmittelbar davor', [
                'Dostępny bez żadnej przedsprzedaży', 'Available without any pre-order', 'Lieferbar ganz ohne lange Vorbestellung', 'Bedarf keiner Vorbestellung – sofort lieferbar',
                'Not pre-order – in stock now', 'Nicht Vorbestellung, sondern sofort lieferbar', 'Nie przedsprzedaż, dostępny od ręki', 'Kein Vorbestellartikel, lieferbar',
                'Keine Vorbestellung – lieferbar', 'No pre-order – available', 'Bez przedsprzedaży – dostępny', 'Ohne Vorbestellung – lieferbar', 'Without pre-order – available',
            ]],
            ['sofort', 'Vorbestellung nicht (mehr) nötig', [
                'Dostępny - przedsprzedaż nie jest wymagana', "In stock - pre-order isn't required", "Available - pre-orders aren't needed", 'Lieferbar - Vorbestellung nicht länger nötig',
                'Available - pre-order no longer required', 'Dostępny - przedsprzedaż nie jest już wymagana', 'In stock - pre-order not necessary',
                'Lieferbar, Vorbestellung ist nicht nötig', 'Lieferbar - Vorbestellung nicht mehr erforderlich', 'Lieferbar - Vorbestellungen sind nicht notwendig',
                'Available - pre-order is not required', 'Available - pre-orders are not needed', 'Dostępny - przedsprzedaż nie jest konieczna',
                'Lieferbar - Vorbestellung wird nicht mehr nötig', 'Lieferbar - Vorbestellungen werden nicht nötig',
            ]],
            ['sofort', 'Vorbestellung beendet', [
                'Pre-order over - in stock now', 'Pre-order closed - available', 'Pre-order finished: available now', 'Vorbestellung vorbei – jetzt lieferbar',
                'Pre-order unnecessary - in stock', 'Przedsprzedaż zakończona - dostępny', 'Przedsprzedaż zbędna - dostępny od ręki', 'Pre-order ended - available',
                'Vorbestellung abgeschlossen - lieferbar', 'Vorbestellung beendet - lieferbar', 'Vorbestellung unnötig - lieferbar', 'Nicht vorbestellbar – sofort lieferbar',
                'Pre-order over: in stock now', 'Pre-order closed: available', 'Vorbestellung vorbei: jetzt lieferbar', 'Pre-order unnecessary: in stock',
                'Przedsprzedaż zakończona: dostępny', 'Przedsprzedaż zbędna: dostępny od ręki', 'Lieferbar (Vorbestellung vorbei)',
            ]],
            ['sofort', 'verneint mit Artikel dazwischen („Not the pre-order version“)', [
                'Not the pre-order version - in stock', 'Nicht die Vorbestellversion - lieferbar', 'Keine reine Vorbestellung - lieferbar', 'Ohne eine Vorbestellung - lieferbar',
            ]],
            ['sofort', 'die Vorbestellung gehört zu etwas anderem', [
                'Sofort lieferbar - Zubehör nur auf Vorbestellung',
            ]],
            ['nein', 'verneintes Lieferwort neben der Vorbestellung', [
                "Isn't available, pre-order only", 'Never available as pre-order', 'Nichts lieferbar, nur Vorbestellung', 'Nicht (mehr) lieferbar, nur Vorbestellung',
                'Nich lieferbar, nur Vorbestellung', 'Keine Ware verfügbar, nur Vorbestellung', 'Brak towaru, tylko przedsprzedaż', 'Vorbestellung derzeit nicht möglich',
                'Not available - pre-order now', 'Currently unavailable - pre-order now available', 'Zurzeit noch nicht sofort verfügbar / Vorbestellung – jetzt verfügbar',
                'Nicht auf Lager - Vorbestellung möglich', 'Nicht ab Lager lieferbar - Vorbestellung', 'Kein Lagerartikel / lieferbar nur auf Vorbestellung',
                'Nicht lieferbar (auf Lager: Vorbestellung)', 'Nicht lieferbar - Vorbestellung sofort möglich', 'Nie dostępny - przedsprzedaż od ręki', 'Not in stock: pre-order available',
                'Vorbestellung beendet, nicht mehr lieferbar', 'Not available, a pre-order is required', 'Lager: 0 – Vorbestellung möglich', 'Lieferbar: nein – Vorbestellung möglich',
                'Nirgends lieferbar, nur Vorbestellung', 'Brak dostępnych sztuk, tylko przedsprzedaż', 'None available, pre-order only', 'Nothing available, pre-order only',
                'Nobody has it in stock, pre-order only', 'Nicht in unserem Lager verfügbar, nur Vorbestellung', 'Nicht: lieferbar, nur Vorbestellung', 'Nie lieferbar, nur Vorbestellung',
                'No stock available, pre-order only', 'Never available, pre-order only', "Isn't available – pre-order", 'Kein Stück lieferbar – Vorbestellung',
                'Nichts verfügbar – Vorbestellung', 'Nich verfügbar – Vorbestellung', 'Not available – pre-order',
                'No longer available (pre-order)', 'No longer in stock – pre-order', 'No longer available – only pre-order',
            ]],
            ['nein', '„0 verfügbar“ und „Lieferbar: nein“', [
                '0 verfügbar, nur Vorbestellung', 'Verfügbar: nein (Vorbestellung möglich)', 'Vorbestellung – lieferbar: nein', 'Pre-order – available: no', 'Pre-order – in stock: false',
                'Vorbestellung – lieferbar: keiner', 'Pre-order – available: none', 'Przedsprzedaż – dostępny: brak', 'Vorbestellung – verfügbar: 0', 'Lieferbar: 0 (Vorbestellung)',
                'Kein Sofortversand, nur Vorbestellung',
            ]],
            ['unbekannt mit Datum', 'Vorbestellung mit Liefertermin', [
                'Sofort vorbestellbar, Lieferung ab 15.01.2027', 'Vorbestellung möglich, Lieferung ab 15.01.2027',
            ]],
            ['lieferbar ab Datum', '„lieferbar ab“ mit Datum neben der Vorbestellung', [
                'Vorbestellbar ab sofort, lieferbar ab 15.01.2027', 'Vorbestellung, voraussichtlich lieferbar ab 15.01.2027', 'Verfügbarkeit: lieferbar ab 15.01.2027 – Vorbestellung',
            ]],
        ],
        'Jahreszeit und Werk' => [
            ['unbekannt', '„lieferbar ab Frühjahr“, „ab Werk lieferbar“', [
                'Lieferbar ab Frühjahr 2027', 'Verfügbar ab Frühjahr', 'Ab Sommer wieder lieferbar', 'Voraussichtlich ab Frühjahr 2027 wieder lieferbar',
                'Lieferbar voraussichtlich ab Herbst', 'Available from spring', 'Available in fall 2027', 'Dostępny od wiosny', 'Dostępny w lecie', 'Lieferbar: Herbst 2027',
                'Lieferbar im Winter 2026/27', 'Lieferbar ab Werk', 'Ab Werk lieferbar', 'Available: spring 2027',
            ]],
            ['unbekannt', 'jede Jahreszeit', [
                'Lieferbar ab Frühling', 'Lieferbar ab Sommer', 'Lieferbar ab Winter', 'Available from summer', 'Available from autumn', 'Dostępny od lata', 'Dostępny od jesieni',
                'Dostępny od zimy', 'Dostępny latem 2027',
            ]],
            ['unbekannt', 'Vorwörter der Jahreszeit', [
                'Lieferbar im Herbst', 'Available in summer', 'Lieferbar zum Frühjahr', 'Available by spring', 'Dostępny na wiosnę', 'In stock from spring',
            ]],
            ['unbekannt', 'Artikel vor der Jahreszeit', [
                'Lieferbar ab dem Frühjahr', 'Lieferbar zum kommenden Frühjahr', 'Available in the summer', 'Lieferbar im nächsten Frühjahr', 'Available from next spring',
                'Available from this autumn', 'Lieferbar in diesem Herbst', 'Lieferbar ab dem kommenden Frühjahr',
            ]],
            ['unbekannt', 'Umstandswörter („voraussichtlich“, „erst“, „wieder“)', [
                'Lieferbar vsl. ab Herbst', 'Lieferbar vorauss. ab Sommer', 'Lieferbar erst ab Frühjahr', 'Available again from spring', 'Available: expected in spring',
                'Dostępny ponownie od wiosny', 'Dostępny znowu od lata', 'Dostępny dopiero od jesieni', 'Lieferbar voraussichtlich erst ab Herbst', 'Lieferbar wieder ab Sommer',
            ]],
            ['unbekannt', 'Werk, Hersteller, Fabrik', [
                'Lieferbar ab Hersteller', 'Lieferbar ab Fabrik', 'Available ex factory', 'Available from manufacturer', 'Dostępny z fabryki', 'Dostępny od producenta',
                'Lieferbar vom Hersteller', 'Available from the factory', 'Lieferbar – ab Werk', 'Lieferbar: ab Werk',
            ]],
            ['unbekannt mit Frist', '„ab Hersteller“ mit Lieferfrist', [
                'Available from manufacturer (5-7 days)', 'Verfügbar ab Hersteller in 5 Tagen',
            ]],
            ['sofort', 'Jahreszeit oder Werk ohne Aussage zur Lieferung („Sommerreifen sofort lieferbar“)', [
                'Lieferbar ab Lager', 'Sommerreifen sofort lieferbar', 'Lieferbar bis Frühjahr', 'Im Winter sofort lieferbar', 'Auf Lager, Winterreifen lieferbar', 'Coil spring in stock',
                'Front spring available', 'Sofort lieferbar ab Werk Hamburg', 'Federbein Frühjahr lieferbar',
            ]],
            ['nein', 'verneint („Nicht ab Werk lieferbar“)', [
                'Nicht lieferbar, voraussichtlich ab Frühjahr wieder verfügbar', 'Nicht ab Werk lieferbar', 'Nicht lieferbar ab Frühjahr', 'Nicht ab Frühjahr lieferbar',
                'Not available from spring',
            ]],
            ['lieferbar ab Datum', 'Monat und Kalenderwoche bleiben ein Datum', [
                'Lieferbar ab März', 'Lieferbar ab KW 3',
            ]],
        ],
    ],
];
