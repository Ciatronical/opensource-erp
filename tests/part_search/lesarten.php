<?php
// tests/part_search/lesarten.php
//
// Online-Teilesuche: wie Verfügbarkeitstexte zu Vorbestellung, Jahreszeit, „ab Werk“ und Bedingung („wenn verfügbar“) gelesen werden.
// Die Fälle gehören zu den drei Mustern, die tools/part-search-hint-patterns.php aus Wortlisten baut
// (id 121, 191 und 192 der Hinweisdaten). run.php prüft jeden Fall; mutation.php prüft, dass zu jedem Wort
// der Wortlisten ein Fall gehört. Wer ein Wort ergänzt, ergänzt hier einen Text dazu.
//
// Bezugstag ist Donnerstag, der 24.12.2026. Die Lesarten:
//   unbekannt            weder lieferbar noch nicht lieferbar, keine Staffel
//   sofort               lieferbar, eine Staffel „heute“ ohne Menge
//   sofort, 5 Stück      lieferbar, eine Staffel „heute“ mit dieser Menge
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
            $available === true && $one === ['days' => 0, 'qty' => $one['qty'] ?? null] => 'sofort, '.$one['qty'].' Stück',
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
                'Kein Sofortversand, nur Vorbestellung', 'Vorbestellung – verfügbar keiner',
            ]],
            ['unbekannt mit Datum', 'Vorbestellung mit Liefertermin', [
                'Sofort vorbestellbar, Lieferung ab 15.01.2027', 'Vorbestellung möglich, Lieferung ab 15.01.2027',
            ]],
            ['lieferbar ab Datum', '„lieferbar ab“ mit Datum neben der Vorbestellung', [
                'Vorbestellbar ab sofort, lieferbar ab 15.01.2027', 'Vorbestellung, voraussichtlich lieferbar ab 15.01.2027', 'Verfügbarkeit: lieferbar ab 15.01.2027 – Vorbestellung',
            ]],
            ['unbekannt', 'Schreibweise mit Bindestrich oder Leerzeichen („Vor-Bestellung“, „Pre order“)', [
                'Vor-Bestellung, auf Lager', 'Lieferbar auf Vor-Bestellung', 'Pre order - available', 'Pre Order | In Stock', 'Available on pre order',
                'Available on back order', 'Back order - in stock', 'Available on pre sale', 'Pre Sale, in stock',
            ]],
            ['unbekannt', 'Bindewort vor der Vorbestellung („Lieferbar, jedoch nur auf Vorbestellung“)', [
                'Sofort lieferbar, aber nur nach Vorbestellung', 'Lieferbar, jedoch nur auf Vorbestellung', 'Lieferbar, doch nur auf Vorbestellung',
                'Verfügbar, allerdings nur als Vorbestellung', 'In stock, but pre-order only', 'In stock, however pre-order only', 'In stock, though pre-order only',
                'Dostępny, ale tylko w przedsprzedaży', 'Dostępny, jednak tylko w przedsprzedaży', 'Dostępny, lecz tylko w przedsprzedaży',
                'Available, but only on pre-order', 'Auf Lager, aber nur nach Vorbestellung bestellbar', 'Derzeit Vorbestellung, aber auf Lager',
                'Lieferbar – aber nur auf Vorbestellung',
            ]],
            ['unbekannt', 'Satzende zwischen Lieferwort und Vorbestellung („Lieferbar. Nur auf Vorbestellung.“)', [
                'Verfügbar. Vorbestellung.', 'Lieferbar. Nur auf Vorbestellung.', 'Available! Pre-order', 'Available? Pre-order', 'Lieferbar … Vorbestellung',
                'Lieferbar ... Vorbestellung', 'Vorbestellung. Lieferbar.', 'Pre-order now. In stock.', 'Pre-order? Available', 'Vorbestellung … lieferbar',
                'Przedsprzedaż. Dostępny.', 'Available for pre-order. In stock.',
            ]],
            ['unbekannt', 'Hinweiswort oder Zeichen vor der Vorbestellung („Hinweis: nur auf Vorbestellung“)', [
                'Verfügbarkeit: lieferbar. Hinweis: nur auf Vorbestellung', 'Lieferbar. Achtung: nur auf Vorbestellung', 'Available. Note: pre-order only',
                'Dostępny. Uwaga: tylko przedsprzedaż', '✔ Lieferbar | ✔ Vorbestellung', 'Lieferbar, (nur Vorbestellung)', 'Vorbestellung | ✔ Lieferbar',
            ]],
            ['unbekannt', '„danach“ und „dann“ hinter der Vorbestellung', [
                'Vorbestellung, danach lieferbar', 'Vorbestellung - dann sofort lieferbar', 'Pre-order, then available', 'Vorbestellung nötig. Danach lieferbar.',
            ]],
            ['unbekannt', 'Frist der Vorbestellung: das Lieferwort im Satzteil daneben gehört dazu („Vorbestellung bis 31.01.2027 – lieferbar“)', [
                'Vorbestellung bis 31.01.2027 - lieferbar', 'Vorbestellung bis zum 31.01.2027, lieferbar', 'Pre-order until 31.01.2027 - available',
                'Pre-order till 31.01.2027, available', 'Pre-order by 31.01.2027, available', 'Przedsprzedaż do 31.01.2027, dostępny', 'Pre-order deadline 31.01.2027, available',
                'Vorbestellung Frist: 31.01.2027, lieferbar', 'Vorbestellung endet am 31.01.2027, lieferbar', 'Pre-order ends on 31.01.2027, available',
                'Pre-order closes on 31.01.2027 - available', 'Lieferbar. Vorbestellung bis 31.01.2027', 'Vorbestellung bis Ende Januar - lieferbar',
                'Vorbestellung bis 31. Januar 2027 möglich - lieferbar', 'Pre-order possible until 31.01.2027 - in stock', 'Auf Lager, Vorbestellung bis 31.01. möglich',
            ]],
            ['unbekannt', 'Frist mit Hilfswörtern davor und dahinter („Vorbestellung ist bis 31.01.2027 möglich“, „Pre-order is open until“)', [
                'Vorbestellung ist bis 31.01.2027 möglich, lieferbar', 'Vorbestellung noch bis 31.01.2027 möglich - lieferbar', 'Pre-order is open until 31.01.2027, available',
            ]],
            ['unbekannt mit Datum', 'Frist der Vorbestellung und Liefertermin: der Termin bleibt, die Frist ist keine Ankunft', [
                'Vorbestellung bis 31.01.2027, lieferbar ab 15.02.2027',
            ]],
            ['sofort', 'keine Frist: die Angabe gehört zu etwas anderem, nennt heute oder fehlt', [
                'Lieferbar, Vorbestellung bis 31.01.2027 für Folgemodell', 'Vorbestellung bis heute, lieferbar', 'Vorbestellung möglich - lieferbar',
            ]],
            ['unbekannt', 'Verneinung „brak“ zwischen Lieferwort und Vorbestellung', [
                'lieferbar brak informacji Vorbestellung', 'Vorbestellung, verfügbar: keine Angabe',
            ]],
            ['nein', 'Wert hinter dem Doppelpunkt heißt „nicht lieferbar“ („Verfügbar: keine“)', [
                'Vorbestellung, verfügbar: keine', 'Vorbestellung – lieferbar: kein', 'Pre-order, available: nil', 'Przedsprzedaż, dostępny: nie',
                'Vorbestellung, lagernd: leer', 'Pre-order, in stock: out', 'Vorbestellung, verfügbar: -', 'Vorbestellung, verfügbar: –', 'Vorbestellung, verfügbar: —',
                'Vorbestellung. Verfügbar: keine', 'Vorbestellbar ab sofort: nie w magazynie',
            ]],
            ['sofort', 'eigene Aussage im Nachbarsatz bleibt, auch über das Satzende', [
                'Lieferbar. Vorbestellung möglich.', 'Sofort lieferbar. Vorbestellung möglich für Variante B.', 'Keine Vorbestellung. Sofort lieferbar.',
                'Vorbestellung nicht nötig. Sofort lieferbar.', 'Vorbestellung möglich. Sofort lieferbar.', 'Lieferbar, aber Vorbestellung möglich',
                'Auf Lager. Vor Bestellung bitte Fahrzeugdaten prüfen',
            ]],
            ['unbekannt', 'eine Spanne ist eine Menge: sie wird mit der Vorbestellung ganz überlesen („3-5 Stück auf Vorbestellung“)', [
                '3-5 Stück auf Vorbestellung', '10 bis 20 Stück vorbestellbar', 'Vorbestellung: 3-5 Stück', '10 to 20 pcs on backorder', 'Pre-order: 10 to 20 pcs',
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
            ['unbekannt', 'Trennzeichen zwischen Lieferwort und Angabe („Lieferbar, ab Werk“, „Verfügbar (ab Frühjahr)“)', [
                'Lieferbar, ab Werk', 'Lieferbar, ab Frühjahr', 'Lieferbar; ab Sommer', 'Lieferbar | ab Herbst', 'Verfügbar (ab Frühjahr)', 'Verfügbar (ab Werk)',
                'Verfügbar [ab Werk]', 'Verfügbar / ab Werk', 'Verfügbar — ab Sommer', 'Ab Werk: lieferbar', 'Frühling 2027: lieferbar', 'Summer 2027 - in stock',
            ]],
            ['sofort', 'hinter Komma zählt die Angabe nur am Ende des Satzteils', [
                'Auf Lager, im Sommer geschlossen', 'Lieferbar, vom Hersteller empfohlen', 'Sofort lieferbar, nach Weihnachten wieder Abholung möglich',
            ]],
            ['unbekannt', 'zusammengesetzte Jahreszeit, Saison und Zusatz („ab Spätsommer“, „zur Wintersaison“, „in early spring“)', [
                'Lieferbar ab Spätsommer', 'Lieferbar ab Spätherbst', 'Lieferbar ab Frühsommer', 'Lieferbar ab Hochsommer', 'Lieferbar ab Vorfrühling',
                'Lieferbar ab Sommeranfang', 'Lieferbar ab Herbstbeginn', 'Lieferbar ab Sommerende', 'Lieferbar ab Sommermitte', 'Lieferbar zur Wintersaison',
                'Ab der Sommersaison lieferbar', 'Lieferbar ab Frühlingsanfang', 'Lieferbar ab Anfang Frühjahr', 'Lieferbar ab Mitte Herbst', 'Lieferbar ab Ende Sommer',
                'Available in early spring', 'Available from late fall', 'Available in mid-autumn', 'Dostępny od wczesnej wiosny', 'Dostępny od późnej jesieni',
                'Lieferbar nach dem Winter', 'Available after winter', 'Dostępny po zimie', 'Available as of spring', 'Available starting spring',
                'Available beginning summer',
            ]],
            ['unbekannt', 'Ereignis statt Jahreszeit („nach Weihnachten“, „nach Wareneingang“, „im neuen Jahr“)', [
                'Lieferbar nach Weihnachten', 'Lieferbar ab Ostern', 'Lieferbar nach Pfingsten', 'Lieferbar ab Neujahr', 'Lieferbar nach Silvester',
                'Lieferbar nach dem Jahreswechsel', 'Lieferbar nach den Feiertagen', 'Lieferbar nach den Betriebsferien', 'Lieferbar nach den Sommerferien',
                'Lieferbar nach dem Betriebsurlaub', 'Lieferbar nach der Betriebsruhe', 'Lieferbar nach Inventur', 'Lieferbar nach Wareneingang', 'Lieferbar nach Zulauf',
                'Verfügbar nach Eintreffen der Ware', 'Lieferbar ab Saisonbeginn', 'Lieferbar zur Saison', 'Lieferbar im neuen Jahr', 'Lieferbar ab nächstem Jahr',
                'Available after Christmas', 'Available after Easter', 'Available after the holidays', 'Available in the new year', 'Available from next season',
                'Dostępny po świętach', 'Dostępny w nowym roku',
            ]],
            ['unbekannt', 'Jahreszeit oder Jahr ohne Verhältniswort („dostępny latem“, „available next year“)', [
                'Dostępny wiosną', 'Dostępny latem', 'Dostępny jesienią', 'Dostępny zimą', 'Available next year', 'Lieferbar nächstes Jahr',
            ]],
            ['sofort', 'kein Ereignis, das den Bestand betrifft', [
                'Lieferbar nach Zahlungseingang', 'Lieferbar während der Feiertage', 'Sofort lieferbar, auch während der Betriebsferien',
                'Weihnachtsartikel sofort lieferbar', 'Winterreifen auf Lager', 'Lagernd, Versand auch im Winter',
            ]],
            ['unbekannt', 'die Ware liegt beim Hersteller oder Vorlieferanten („beim Hersteller verfügbar“, „Available ex-works“)', [
                'Verfügbar beim Hersteller', 'Beim Hersteller verfügbar', 'Auf Lager beim Hersteller', 'Lagernd beim Lieferanten', 'Vorrätig beim Hersteller',
                'Beim Hersteller auf Lager', 'Verfügbar bei Hersteller', 'Herstellerlager: verfügbar', 'Lieferant: verfügbar', 'Lieferbar ab Herstellerlager',
                'Lieferbar ab Werkslager', 'Verfügbar im Werk', 'Available ex-works', 'Available ex works', 'Available ex-factory', 'In stock at manufacturer',
                'In stock at the factory', 'Available from supplier', 'Dostępny u producenta', 'Dostępny w fabryce', 'Lieferbar ab dem Werk', 'Verfügbar bei der Fabrik',
            ]],
            ['sofort', 'Lager des Händlers, Preisangabe und Marke', [
                'Lieferbar ab Zentrallager', 'Verfügbar im Zentrallager', 'Available at factory price', 'Verfügbar beim Händler', 'Hersteller: Bosch, sofort lieferbar',
                'Filiale: verfügbar, Hersteller: verfügbar',
            ]],
            ['unbekannt', 'Lager des Herstellers als Etikett („Hersteller-Lager: lieferbar“, „Supplier stock: available“, „Lager des Herstellers: verfügbar“)', [
                'Hersteller-Lager: lieferbar', 'Herstellerbestand: verfügbar', 'Supplier stock: available', 'Manufacturer warehouse: in stock', 'Lager des Herstellers: verfügbar',
                'Stan u producenta: dostępny', 'Bestand beim Lieferanten: verfügbar',
            ]],
            ['unbekannt', 'Menge am Lager des Herstellers, auch mit Lieferwort dahinter („Herstellerlager: 12 Stück“, „Lieferant: 12 Stück verfügbar“)', [
                'Herstellerlager: 12 Stück', 'Herstellerlager: 12', 'Lager des Herstellers: 12 Stück', 'Stan u producenta: 12 szt.', 'Lieferant: 12 Stück verfügbar',
                'Hersteller: > 10 Stk. verfügbar', 'Magazyn producenta: 12 szt. dostępne', 'Supplier: 12 pcs available', 'Manufacturer stock: 12 pieces available',
                'Manufacturer stock: 1 piece available',
            ]],
            ['unbekannt', 'Menge zwischen Lieferwort und Ort („Auf Lager: 12 Stück ab Werk“, „Auf Lager: 12 (beim Hersteller)“, „Verfügbar: ja, ab Werk“)', [
                'Auf Lager: 12 Stück ab Werk', 'Lieferbar: 12 Stück ab Werk', 'Auf Lager: 12 (beim Hersteller)', 'Auf Lager: 12 Stück (beim Hersteller)', 'Verfügbar: ja, ab Werk',
                'Verfügbar: ja (ab Werk)', 'In stock: yes, at the manufacturer',
            ]],
            ['unbekannt', 'Menge vor der Aussage („12 Stück ab Werk lieferbar“)', [
                '12 Stück ab Werk lieferbar', '12 Stück ab Frühjahr lieferbar',
            ]],
            ['unbekannt', 'Menge hinter dem Ort, wenn der Satzteil mit dem Ort beginnt („Beim Hersteller noch 5 Stück verfügbar“)', [
                'Beim Hersteller noch 5 Stück verfügbar', 'Ab Werk – 12 Stück lieferbar', 'Beim Hersteller: 5 Stück verfügbar', 'Ab Werk 12 Stück lieferbar',
            ]],
            ['unbekannt', 'Wörter zum Stand zwischen den Teilen der Aussage („Beim Hersteller noch verfügbar“, „Lieferbar nur ab Werk“, „Supplier stock: still available“)', [
                'Beim Hersteller noch verfügbar', 'Herstellerlager: noch 12 Stück', 'Lieferbar nur ab Werk', 'Verfügbar: nur 3 Stück beim Hersteller', 'Beim Hersteller derzeit verfügbar',
                'Ab Werk aktuell lieferbar', 'Beim Hersteller momentan lieferbar', 'Ab Werk zurzeit verfügbar', 'Beim Hersteller zur Zeit verfügbar', 'Ab Werk bereits lieferbar',
                'Beim Lieferanten schon verfügbar', 'Supplier stock: currently available', 'Available currently from the manufacturer', 'Supplier stock: still available',
                'Manufacturer stock: already available', 'Available only from the manufacturer', 'Supplier stock: just 3 pcs available', 'U producenta obecnie dostępny',
                'U producenta aktualnie dostępny', 'U producenta jeszcze dostępny', 'U producenta już dostępny', 'U producenta juz dostepny', 'Dostępny tylko u producenta',
                'Herstellerlager: 12 Stück noch verfügbar', 'Auf Lager: noch 12 Stück ab Werk', 'Lieferbar: derzeit nur ab Werk',
            ]],
            ['unbekannt', 'jedes Lagerwort am Ort des Herstellers („On hand at the manufacturer“, „W magazynie u producenta“)', [
                'On hand at the manufacturer', 'On hand: 12 pcs (at the supplier)', '12 pcs on hand from the supplier', 'W magazynie u producenta', 'W magazynie: 12 szt. (u producenta)',
                'Na stanie u producenta', 'Na stanie: 5 szt. u producenta',
            ]],
            ['sofort', 'ein Wort zum Stand ohne den Ort des Herstellers ändert nichts („Derzeit lieferbar“, „Still available“)', [
                'Derzeit lieferbar', 'Aktuell verfügbar', 'Noch verfügbar', 'Momentan lieferbar', 'Zurzeit verfügbar', 'Zur Zeit lieferbar', 'Bereits lieferbar', 'Schon verfügbar',
                'Currently available', 'Still available', 'Already in stock', 'Only available online', 'Obecnie dostępny', 'Aktualnie dostępny', 'Jeszcze dostępny', 'Już dostępny',
                'On hand', 'W magazynie', 'Na stanie', 'Nur noch wenige verfügbar',
            ]],
            ['sofort, 2 Stück', 'mit Menge ebenso: sie bleibt der Bestand des Händlers („Nur noch 2 Stück auf Lager“)', [
                'Nur noch 2 Stück auf Lager', 'Aktuell auf Lager: 2', 'Currently in stock: 2 pcs', 'Noch 2 Stück verfügbar', 'Only 2 pcs left in stock', 'Jeszcze 2 szt. dostępne',
                'Still 2 pieces available', 'Derzeit 2 Stück lieferbar', 'On hand: 2 pcs', 'W magazynie: 2 szt.', 'Na stanie: 2 szt.',
            ]],
            ['sofort, 5 Stück', 'beginnt der Satzteil nicht mit dem Ort, sind es zwei Aussagen („10 Stück sind beim Hersteller 5 auf Lager“)', [
                '10 Stück sind beim Hersteller 5 auf Lager',
            ]],
            ['nein', 'verneint bleibt es „nicht lieferbar“, auch mit Wort zum Stand („Beim Hersteller derzeit nicht verfügbar“)', [
                'Derzeit nicht beim Hersteller verfügbar', 'Aktuell nicht ab Werk lieferbar', 'Currently not available from the manufacturer', 'Beim Hersteller derzeit nicht verfügbar',
                'Herstellerlager: derzeit 0 Stück', 'Not on hand at the manufacturer', 'Nie na stanie u producenta',
            ]],
            ['sofort, 5 Stück', 'die Menge beim Händler bleibt, die beim Hersteller zählt nicht', [
                'Lager: 5 Stück, Herstellerlager: 12 Stück', 'Hersteller: 2 Stück, Lager: 5 Stück', 'Herstellerlager: 12 Stück, auf Lager: 5 Stück',
                'Auf Lager: 5 Stück, Herstellerlager: 12 Stück', '5 Stück auf Lager, ab Werk verbaut', 'Hersteller: Bosch, 5 Stück auf Lager',
            ]],
            ['nein', '„0 lieferbar“, „Lager: 0“ und „Verfügbar: nein“ bleiben stehen', [
                'Lager: 0, Herstellerlager: 12 Stück', '0 lieferbar ab Frühjahr', '0 Stück verfügbar, ab Werk', 'Verfügbar: 0, ab Frühjahr', 'Lagernd: 0. Ab Werk lieferbar',
                'Auf Lager: 0 (ab Werk verfügbar)', '0 x lieferbar ab Werk', 'In stock: none, available ex works', 'Im Winter verfügbar: nein',
                'Ab Frühjahr sofort lieferbar: 0 lagernd', '0 auf Lager - nach Wareneingang sofort lieferbar',
            ]],
            ['unbekannt', 'ein Sofort-Wort unmittelbar vor der Zeitangabe meint ihren Zeitpunkt („Lieferung sofort nach Wareneingang“)', [
                'Lieferung sofort nach Wareneingang', 'Versand sofort nach Wareneingang', 'Sofort nach Wareneingang lieferbar', 'Lieferbar sofort nach Zulauf',
                'Verfügbar – sofort nach Inventur', 'Ships immediately after Christmas', 'Sofort ab Frühjahr lieferbar', 'Lieferbar, sofort nach Weihnachten',
                'Jetzt vorbestellen, Versand sofort nach Erscheinen', 'Sofort im Winter lieferbar', 'Lieferung sofort im neuen Jahr',
            ]],
            ['unbekannt', 'nennt die Zeitangabe einen Beginn, auch mit dem Lieferwort dazwischen („Sofort lieferbar nach Wareneingang“)', [
                'Sofort lieferbar nach Wareneingang', 'Nach Wareneingang sofort lieferbar', 'Immediately available after Christmas', 'Od ręki dostępny po świętach',
                'Nach Weihnachten sofort lieferbar', 'After Christmas immediately available', 'Po świętach od ręki dostępny', 'Sofort lieferbar ab Frühjahr',
                'Ab Frühjahr sofort lieferbar', 'Immediately available from spring', 'Od ręki dostępny od wiosny', 'Immediately available as of spring',
                'Now available starting spring', 'Now available beginning summer', 'Sofort lieferbar zum Frühjahr', 'Sofort lieferbar zur Wintersaison',
            ]],
            ['unbekannt', 'Erscheinen, Verkaufsstart, Produktionsstart', [
                'Lieferbar nach Erscheinen', 'Lieferbar ab Erscheinungstermin', 'Available after release', 'Lieferbar ab Verkaufsstart', 'Lieferbar nach Produktionsstart',
                'Lieferbar ab Markteinführung',
            ]],
            ['sofort', 'ein Sofort-Wort, das nicht an der Zeitangabe hängt, bleibt stehen', [
                'Sofort lieferbar nach Zahlungseingang', 'Lieferbar, heute zur Inventur geschlossen', 'Sofort lieferbar, Rückgabe nach Weihnachten möglich',
                'Sofort lieferbar – nach Weihnachten wieder Abholung möglich', 'Sofort lieferbar ab Werk', 'Sofort lieferbar, Release 2.0', 'Sofort lieferbar im Winter',
            ]],
            ['unbekannt', 'eine Spanne ist eine Menge: sie wird mit der Herstelleraussage ganz überlesen („Herstellerlager: 3-5 Stück“)', [
                'Herstellerlager: 3-5 Stück', 'Herstellerlager: 3–5 Stück', 'Herstellerlager: 10 bis 20 Stück', 'Lager des Herstellers: 3 to 5 pcs',
                '3-5 Stück beim Hersteller', '10 bis 20 Stück ab Werk', '3–5 Stück lieferbar ab Frühjahr',
            ]],
            ['sofort, 5 Stück', 'die Spanne beim Hersteller nimmt dem Bestand beim Händler nichts weg', [
                'Auf Lager: 5 Stück, Herstellerlager: 10 bis 20 Stück',
            ]],
            ['sofort, 2 Stück', 'die Spanne beim Hersteller nimmt dem Bestand beim Händler nichts weg', [
                'Herstellerlager: 3-5 Stück, auf Lager: 2 Stück',
            ]],
        ],
        'Bedingung' => [
            ['unbekannt', 'Lieferwort hinter einer Bedingung („Benachrichtigen, wenn verfügbar“, „Ships when available“)', [
                'Versand sobald verfügbar', 'Benachrichtigen, wenn verfügbar', 'Original-Ersatzteil, falls verfügbar', 'Lieferung sofern verfügbar',
                'Bitte anfragen, ob lieferbar', 'Notify me when available', 'Ships whenever available', 'Ships once available', 'Check if available',
                'Ask whether in stock', 'Ships as soon as it is back in stock', 'Wysyłka gdy dostępny', 'Powiadom mnie, kiedy będzie dostępny',
                'Wysyłka jak tylko będzie dostępny', 'Wysyłka, jeśli dostępny', 'Lieferung, sobald wieder auf Lager',
                'Wir liefern, sobald der Artikel wieder lieferbar ist', 'Item is backordered, ships when in stock', 'Wird versendet, sobald verfügbar',
                'E-Mail, sobald lieferbar', 'Notify me when in stock', 'Lieferbar, wenn wieder auf Lager', 'Sobald verfügbar, Versand sofort',
                'Sobald verfügbar sofort Versand',
            ]],
            ['unbekannt', 'Lieferwort vor „sobald“, „as soon as“, „once“ („Lieferbar, sobald Ware eintrifft“)', [
                'Lieferbar sobald Ware eintrifft', 'Lieferbar, sobald Ware eintrifft', 'Available as soon as we receive stock', 'Available once restocked',
                'Dostępny jak tylko dotrze dostawa',
            ]],
            ['unbekannt', 'ein Sofort-Wort bis zu drei Wörter vor der Bedingung („Sofortiger Versand, sobald lieferbar“)', [
                'Sofortiger Versand, sobald lieferbar', 'Sofort lieferbar, sobald verfügbar', 'Sofort versandfertig, sobald wieder auf Lager', 'Same day shipping if in stock',
                'Sofort informiert werden, wenn der Artikel verfügbar ist', 'Sofortversand möglich, wenn Artikel auf Lager', 'Sofort lieferbar, wenn auf Lager',
                'Heute noch Versand, falls verfügbar',
            ]],
            ['sofort', 'ein Sofort-Wort vor einer Bedingung ohne Lieferwort oder mit Bestellen bleibt stehen', [
                'Sofort lieferbar, wenn Sie bis 14 Uhr bestellen', 'Sofort lieferbar. Benachrichtigen, wenn der Preis sinkt', 'Heute noch lieferbar, wenn bis 12 Uhr bestellt',
            ]],
            ['sofort', 'Bestellen und Bezahlen sind keine Bedingung an den Bestand', [
                'Lieferbar, wenn heute bestellt', 'In stock if ordered today', 'Dostępny, jeśli zamówisz dziś', 'Lieferbar, sobald bezahlt',
                'Lieferbar, sobald Zahlung eingegangen ist', 'Available once payment is received', 'Auf Lager. E-Mail-Benachrichtigung, wenn wieder verfügbar',
                'Lieferbar, solange Vorrat reicht', 'Lieferbar, sobald Sie bestellen', 'Available once you order', 'Lieferbar, wenn Sie bis 16 Uhr bestellen',
                'Lieferbar, sobald Ihre Bestellung bezahlt ist', 'Lieferbar, sobald Liefertermin bestellt',
            ]],
            ['unbekannt', 'trifft im Satzteil etwas ein, ist das Bestellwort die Bestellung beim Lieferanten: die Bedingung hängt am Bestand', [
                'Lieferbar, sobald unsere Bestellung eintrifft', 'Lieferbar, sobald die Bestellungen eintreffen', 'Lieferbar, sobald die Bestellung eingetroffen ist',
                'Verfügbar, sobald die Bestellung ankommt', 'Verfügbar, sobald die Bestellungen ankommen', 'Lieferbar, sobald die Bestellung angekommen ist',
                'Verfügbar, sobald der Lieferant die Bestellung liefert', 'Lieferbar, sobald die Bestellung geliefert wird',
                'Lieferbar, sobald die bestellte Ware da ist', 'Lieferbar, sobald die bestellten Teile da sind', 'Available once our order arrives',
                'Available once our order has arrived', 'Available as soon as the ordered goods are here', 'Dostępny, jak tylko zamówienie dotrze',
                'Dostępny, jak tylko zamówiony towar przyjdzie', 'Wieder lieferbar, sobald unsere Bestellung eintrifft',
            ]],
            ['unbekannt', 'das Bestellwort wird nicht über eine Klammer hinweg gesucht („sobald wieder da (20 Stück bestellt)“)', [
                'Lieferbar, sobald wieder da (20 Stück bestellt)', 'Available once back (20 pcs on order)', 'Lieferbar, sobald Ware eintrifft (20 Stück bestellt)',
            ]],
            ['nein', 'verneintes Lieferwort bleibt stehen', [
                'Nicht auf Lager. Benachrichtigen, wenn verfügbar', 'Bitte anrufen, wenn nicht verfügbar', 'Out of stock - notify me when available',
            ]],
            ['nein', '„0 verfügbar“ und „Verfügbar: nein“ bleiben stehen', [
                '0 verfügbar, sobald Ware eintrifft', 'Benachrichtigen, wenn verfügbar, Verfügbar: nein', 'Lieferbar: nein, wenn verfügbar benachrichtigen', 'Wenn verfügbar: nein',
                'Sobald lieferbar: 0',
            ]],
        ],
    ],
];
