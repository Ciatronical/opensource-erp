# Shop: Versandarten und Versandkosten

Stand 2026-10-02. Status: **in Umsetzung** — alle Entscheidungen getroffen
(1–8, W1–W13, Punkt 7 Weg a, P1), Tabellenentwurf freigegeben. Alle Schritte
erledigt; offen sind nur Prüfungen gegen die echten Dienste (PayPal, eBay).
Nachtrag 2026-10-02 (eigene Ansicht, Wegfall von `shop_shipping_partnumber`,
Versand „Standard" ohne Versandart, Prüfung vor dem Veröffentlichen): siehe
Abschnitt „Nachtrag" am Ende.

Vor diesem Umbau gab es einen Pauschalbetrag (Versandartikel
`shop_shipping_partnumber`, bei Werkzeug24 Artikel 8 zu 7,90 € netto), der ab
einem Warenwert (`shop_free_shipping_from`, 150 €) entfiel. Beide Schlüssel
gibt es nicht mehr. Kivitendo selbst kennt keine
Versandkosten: nur Lieferbedingungen als Text (`delivery_terms`), Versandart
und Versandort als Freitext am Beleg und das Gewicht für den Druck.

## Gilt für

Nur die Verkaufskanäle (HugoShop und eBay), nicht Belege, die in der Faktura
von Hand entstehen (Entscheidung 7).

## Entscheidungen (2026-10-01)

| Nr. | Frage | Entscheidung |
| --- | --- | --- |
| 1 | Wie werden die Kriterien kombiniert? | Preis aus Versandart × Länderzone × Gewichtsstufe, wahlweise mit Stückzahlstufe; Abmessungen schließen eine Versandart aus, statt den Preis zu bestimmen |
| 2 | Wer wählt die Versandart? | ~~Dem Artikel kann eine Versandart zugeordnet werden; ohne Zuordnung gilt die günstigste passende. Der Kunde wählt nicht~~ Seit 2026-10-30: Dem Artikel können mehrere Versandarten erlaubt werden (Schnittmenge im Warenkorb); der Kunde wählt in der Kasse unter den in Frage kommenden, vorausgewählt ist die günstigste kostenpflichtige, kostenlose wie Selbstabholung zuletzt (siehe „Versandwahl in der Kasse“) |
| 3 | Bestellung über der Grenze einer Versandart | Versandart ausschließen, keine Aufteilung in mehrere Pakete |
| 4 | Freigrenze | je Verkaufskanal |
| 5 | Mindestabnahme | je Artikel |
| 6 | Lieferbedingung | Lieferbedingungen von Kivitendo (`delivery_terms`) als Auswahlkatalog, nur je Artikel |
| 7 | Wo gelten Versandkosten? | nur in den Verkaufskanälen (Shop und eBay) |
| 8 | Länder | Länderliste mit ISO-Code einführen, die vorhandenen Freitexte darauf abbilden |

## Vorab behoben: Versandzeile im Warenkorb (2026-10-01)

Die Versandkosten wurden beim Start der PayPal-Zahlung als Zeile in den
Warenkorb geschrieben und nur über die Seite `/bezahlung-abgebrochen/` wieder
entfernt. Bei jedem anderen Abbruch (Zurück-Taste, PayPal geschlossen, Sitzung
abgelaufen) blieb sie liegen:

- „Versand" stand als Artikel im Warenkorb,
- die angezeigte Summe enthielt den Versand zweimal,
- nach nachgelegter Ware war der Versand trotz Freigrenze fällig,
- mit gelöschter Ware entstand eine PayPal-Bestellung über reine
  Versandkosten.

Jetzt (`lib/cart.php`, `lib/payment.php`):

- Summen, Positionsliste und Positionszahl zählen nur Ware; der Versand wird
  gerechnet (`cartTotals`).
- PayPal bekommt Warenwert plus Versand, ohne dass eine Zeile entsteht.
- Die Versandzeile entsteht erst mit der Rechnung (`cartApplyShipping`) und
  wird dort auf den richtigen Stand gebracht: genau einmal mit Menge 1, oder
  entfernt, wenn kein Versand anfällt.

Getestet in einer zurückgerollten Transaktion: liegengebliebene Zeile,
Freigrenze überschritten, nur Versand im Korb, beschädigte Menge; der
PayPal-Betrag stimmt mit der Rechnung überein.

## Prüfung auf Widersprüche und Realisierbarkeit

Erste Runde (W1–W8), entschieden 2026-10-01:

| Nr. | Befund | Entscheidung |
| --- | --- | --- |
| W1 | Mehrere Artikel, verschiedene zugeordnete Versandarten; der Kunde wählt nicht, aufgeteilt wird nicht | Versandarten haben einen Rang (Spedition vor Paket); es gilt die ranghöchste der zugeordneten. Artikel ohne Zuordnung schließen sich an |
| W2 | Die zugeordnete (bzw. ranghöchste) Versandart passt nicht: Land, Gewicht, Abmessungen | Bestellung sperren, mit Hinweis im Warenkorb |
| W3 | Keine Versandart passt | Hinweis im Warenkorb, Bezahlen nicht möglich |
| W4 | eBay rechnet den Versand über die Versandrichtlinie des Angebots | eBay rechnet den Versand selbst; die Rechnung übernimmt den Betrag von eBay. Staffeln, Freigrenze und Lieferländer der Versandarten wirken nur im HugoShop |
| W5 | eBay kennt keine Mindestmenge je Käufer | Artikel mit Mindestabnahme bei eBay als Los anbieten |
| W6 | Freigrenze auch für teure Versandarten? | Freigrenze je Kanal, dazu je Versandart ein Schalter „Freigrenze gilt" |
| W7 | Lieferbedingung je Artikel, Kivitendo führt sie aber je Beleg | Lieferbedingung je Artikel, auch in der Bestätigung an den Kunden (wie bei Amazon) — siehe „Punkt 7: Machbarkeit" |
| W8 | Bei keinem Artikel ist ein Gewicht gepflegt | Regel „Versand auf Anfrage" für Artikel ohne Gewicht, dazu eine Liste der Artikel zum Nachpflegen |

Zweite Runde (W9–W13), entschieden 2026-10-01 — Spalte „Vorschlag" gilt,
wo nicht anders vermerkt:

| Nr. | Befund | Vorschlag / Entscheidung |
| --- | --- | --- |
| W9 | **„Versand auf Anfrage" sperrt heute den ganzen Shop.** Kein Artikel hat ein Gewicht (W8); mit W2/W3 wäre ab dem ersten Tag keine Bestellung mehr möglich | Die Regel gilt nur, wenn die maßgebliche Versandart das Gewicht braucht: mehr als eine Gewichtsstufe oder ein Höchstgewicht. Die heutige Pauschale wird zur Versandart „Standard" mit einer Stufe — sie braucht kein Gewicht, der Shop läuft weiter, und die Staffeln greifen mit dem Nachpflegen |
| W10 | **Lose bei eBay** (W5) ändern Menge und Preis: eBay verkauft ein Los, OSERP führt Stück | Angebot: Preis je Los = Stückpreis × Losgröße, verfügbare Menge = Bestand ÷ Losgröße (abgerundet). Rechnung aus der eBay-Bestellung: Menge = Lose × Losgröße, Stückpreis = Lospreis ÷ Losgröße. **Bestätigt** |
| W11 | **Lange Lieferzeiten bei eBay.** eBay rechnet selbst (W4); auch die Bearbeitungszeit kommt aus der Versandrichtlinie und ist dort nach meiner Kenntnis auf höchstens 30 Tage begrenzt. „Versandfertig in 4–8 Wochen" lässt sich bei eBay nicht abbilden | **Entschieden:** Artikel mit einer Lieferbedingung über dieser Grenze werden bei eBay nicht angeboten |
| W12 | **Lieferländer je Kanal bei eBay.** Die Tabelle `sales_channel_country_shop` wirkt bei eBay nicht; dort bestimmt die Versandrichtlinie die Länder (W4) | Für eBay in der Oberfläche ausblenden. Ohne Widerspruch, nur zur Kenntnis |
| W13 | **Grenze der Freigrenze.** Heute ist der Versand bis einschließlich des Grenzwerts fällig (`<=`): bei genau 150 € kostet er noch | **Entschieden:** künftig frei ab dem Grenzwert (`>=`) |

### Punkt 7: Machbarkeit

**Was der Kunde heute bekommt.** Eine eigene Bestellbestätigung gibt es nicht.
Nach der Zahlung entsteht sofort die Rechnung (`createShopInvoice`), und der
Kunde bekommt:

1. die Rechnungsmail (`templates/invoice.de.php`): Text mit Rechnungsnummer
   und Betrag, ohne Positionen,
2. das Rechnungs-PDF im Anhang, gedruckt über die Kivitendo-kompatiblen
   LaTeX-Vorlagen (`backend/api/print/print.php`, Vorlagensatz aus
   `defaults.templates`),
3. die Rechnungsseite im Shop (`/rechnung/`).

**Was Kivitendo hergibt.** Die Lieferbedingung sitzt am Beleg
(`ar.delivery_term_id`), eine je Rechnung; die Vorlagen drucken sie unten als
„Lieferung: …". Je Position gibt es keine. Gedruckt wird je Position aber der
**Langtext** (`invoice.longdescription`), in allen drei mitgelieferten
Vorlagensätzen (RB, marei, mersiha).

**Machbar, auf zwei Wegen:**

| Weg | Wie | Bewertung |
| --- | --- | --- |
| a) Langtext | Beim Anlegen der Rechnung wird der Langtext der Lieferbedingung an den Langtext der Position angehängt („Versandfertig in 4–8 Wochen") | **Gewählt (2026-10-01).** Kein weiteres Schema; wirkt sofort in jedem Vorlagensatz, auch in eigenen des Mandanten. Der Text ist ein Schnappschuss: Ändert sich später die Lieferbedingung des Artikels, bleibt die Rechnung, wie sie verschickt wurde — so soll es sein |
| b) Eigene Druckvariable | Je Position eine Variable `delivery_term` aus einer eigenen Tabelle (Schnappschuss je Rechnungsposition) | Sauberer getrennt, aber eine neunte Tabelle (nicht im freigegebenen Entwurf) und Änderungen an jeder Druckvorlage — eigene Vorlagensätze des Mandanten zeigen sonst nichts |

Dazu, unabhängig vom Weg:

- **Rechnungsmail:** Liste der Positionen mit Lieferbedingung im Text, wie in
  der Bestätigung bei Amazon.
- **Rechnungsseite im Shop:** Lieferbedingung je Position.
- **Vor dem Kauf:** Produktseite, Warenkorb und Kasse zeigen die Lieferbedingung
  je Artikel. Rechtlich ist das nach meinem Verständnis der wichtigere Ort:
  Im Fernabsatz muss die Lieferzeit vor der Bestellung genannt werden
  (Art. 246a § 1 EGBGB). Das ist keine Rechtsberatung.
- **Übersetzungen:** Die Lieferbedingungen von Kivitendo sind übersetzbar
  (`generic_translations`); der Shop kann die Übersetzung seiner Sprache
  zeigen.
- **Kopf der Rechnung:** `ar.delivery_term_id` bleibt leer, die Angabe steht je
  Position.

Weitere Befunde, ohne Widerspruch:

- **Abmessungen einer Bestellung.** Wie mehrere Artikel in ein Paket passen,
  lässt sich nicht verlässlich rechnen. Geprüft wird je Artikel: der größte
  Artikel muss in die Grenzen der Versandart passen (längste Kante,
  Gurtmaß). Dazu die Summe der Gewichte.
- **Länder.** In `customer.country` stehen bei Werkzeug24 „Deutschland",
  „DE", „Deutschland " (mit Leerzeichen), „Österreich", „Brandenburg",
  leere Werte und NULL. „Brandenburg" ist kein Land, leere Werte haben
  keines: Die Zuordnung braucht eine Durchsicht von Hand. Leer gilt als
  Mandantenland (`defaults.address_country` = „Germany"). Die Freitextspalten
  der Kivitendo-Tabellen bleiben, wie sie sind; die Zuordnung steht in einer
  eigenen Tabelle. Die Ländernamen in der Oberfläche kommen aus dem ISO-Code
  (`Intl.DisplayNames`), nicht aus der Datenbank.
- **Freigrenze.** Heute gilt der Versand bis einschließlich 150 €
  (`<=`); „frei ab 150 €" hieße `<`. Beim Umbau auf die Freigrenze je Kanal
  anzugleichen.
- **DHL.** Die vorhandene DHL-Anbindung (`backend/api/dhl/shipping.php`,
  `dhl_shipments`, Produkte V01PAK usw.) erstellt Etiketten. Eine Versandart
  mit Anbieter DHL kann ihr DHL-Produkt mitführen; das ist eine spätere
  Stufe.
- **Lieferanten.** Bei Werkzeug24 gibt es keinen einzigen Lieferanten.
  Versandarten mit Anbieter setzen voraus, dass DHL, Spedition usw. als
  Lieferanten angelegt werden; eine allgemeine Versandart kommt ohne aus.
- **Mindestmenge.** `parts.order_qty` ist in Kivitendo die Bestellmenge im
  Einkauf (Disposition), nicht die Mindestmenge im Verkauf — ein eigenes Feld
  ist nötig.

## Tabellenentwurf (freigegeben 2026-10-01)

Keine Kivitendo-Tabelle wird geändert. Namen mit der Endung `_shop` wie
`sales_channel_shop`.

| Tabelle | Inhalt |
| --- | --- |
| `country_shop` | Länderliste: `iso_code` (ISO 3166-1 alpha-2, Schlüssel), `sortkey`, `eu` |
| `country_alias_shop` | Freitext → Land: `alias` (bereinigt: getrimmt, klein), `iso_code` |
| `shipping_method_shop` | Versandart: Name, `vendor_id` (Anbieter, leer = allgemein), `parts_id` (Versandartikel für Buchung und Steuer), `rank` (W1), Grenzen (`max_weight`, `max_length`, `max_girth`), `free_shipping_applies` (W6), `active`. Die eBay-Versandrichtlinie je Versandart (W4) steht seit 2026-12-17 beim Kanal (`sales_channel_shop.settings.fulfillment_policies`) |
| `shipping_zone_shop` / `shipping_zone_country_shop` | Länderzonen und ihre Länder |
| `shipping_rate_shop` | Preis je Versandart, Kanal (leer = alle), Zone, `weight_from`, `qty_from` — es gilt die Zeile mit den höchsten erreichten Schwellen |
| `sales_channel_country_shop` | Lieferländer je Kanal; keine Zeile = keine Begrenzung |
| `parts_shipping_shop` | je Artikel: `shipping_method_id` (Entscheidung 2), `length`, `width`, `height`, `min_qty` (5; bei eBay die Losgröße, W5/W10), `delivery_term_id` (6, Verweis auf `delivery_terms`) |

Dazu die Freigrenze je Kanal: als Spalte `free_shipping_from` in
`sales_channel_shop` (eigene Tabelle der Erweiterung) — sie ersetzt
`shop_free_shipping_from`. Das Gewicht bleibt in `parts.weight`.

Gerechnet wird in der Datenbank (eine Funktion: Warenkorb, Kanal, Land →
Versandart und Preis), damit Warenkorb, PayPal und Rechnung denselben Betrag
sehen.

## Schritte

1. Warenkorb-Fehler — **erledigt**, siehe oben.
2. W1–W13 entscheiden, Tabellenentwurf freigeben — **erledigt 2026-10-01**.
3. Länderliste und Zuordnung der Freitexte, mit Durchsicht von Hand —
   **erledigt 2026-10-01**, siehe unten.
4. Versandarten, Zonen, Preise: Tabellen, Pflege in der Firmenkonfiguration —
   **erledigt 2026-10-01**, mit der Freigrenze je Kanal (aus Schritt 7
   vorgezogen), siehe unten.
5. Artikel: Versandart, Abmessungen, Mindestabnahme, Lieferbedingung in der
   Artikelmaske (Shop-Karte); Lieferbedingung auf der Produktseite —
   **erledigt 2026-10-01**, mit Gewichtsfeld und Liste „ohne Gewicht"
   (W8), siehe unten.
6. Berechnung im HugoShop: Warenkorb, PayPal, Rechnung; Hinweise bei
   W2/W3/W8; Mindestabnahme im Warenkorb — **erledigt 2026-10-01**, siehe
   unten. Dazu P1 (Lieferadresse bei PayPal) und die Lieferländer-Prüfung aus
   Schritt 7.
7. Lieferländer je Kanal (Freigrenze: erledigt in Schritt 4) —
   **erledigt 2026-10-01**, siehe unten.
8. eBay: Versandrichtlinie je Versandart, Lose, lange Lieferzeiten (W4, W5,
   W10, W11) — **erledigt 2026-10-01**, siehe unten.
9. Lieferbedingung in Rechnung (Weg a), Rechnungsmail und Rechnungsseite
   (Punkt 7) — **erledigt 2026-10-01**; Rechnung, Warenkorb und Kasse mit
   Schritt 6, der Rest siehe unten.

## Stand der Umsetzung

### Schritt 3: Länder (2026-10-01)

**Schema** (`backend/upstall/shop/company_schema.sql`, Abschnitt LÄNDER):

- `country_shop`: 249 Länder nach ISO 3166-1 alpha-2, davon 27 EU. Per
  `INSERT … ON CONFLICT DO NOTHING` in der Schema-Datei, nicht als CSV: der
  CSV-Import des Upstalls leert die Tabelle vorher mit `TRUNCATE`, und das
  verweigert PostgreSQL bei einer Tabelle, auf die ein Fremdschlüssel zeigt.
- `country_alias_shop`: 3467 Zuordnungen aus
  `company_data/country_alias_shop.csv` — ISO-Codes und Ländernamen in den
  21 Sprachen der Anwendung, dazu Kurzformen wie „BRD", „USA", „UK".
  Doppeldeutiges („Kongo") fehlt bewusst. Erzeugt mit
  `tools/shop-country-aliases.php` aus den ICU-Daten. Wie jede CSV des
  Upstalls nur in eine leere Tabelle; von Hand Zugeordnetes bleibt bei
  späteren Updates erhalten.
- `shop_country_key(text)`: bereinigt einen Freitext (getrimmt, Leerräume
  zusammengefasst, klein).
- `shop_country_code(text)`: Freitext → ISO-Code, NULL wenn nicht
  zugeordnet. Leer meint das Mandantenland (`defaults.address_country`).
- Die Ländernamen der Oberfläche kommen aus dem Code
  (`Intl.DisplayNames`), nicht aus der Datenbank.

**Durchsicht von Hand:** Firmenkonfiguration → Shop → „Länder"
(`shop-countries.config.vue`, API `getShopCountryMapping`,
`saveShopCountryAlias`). Jeder Freitext aus Kunden-, Liefer- und weiteren
Rechnungsadressen mit der Zahl der Adressen; nicht Zugeordnetes oben,
Zuordnung per Auswahl, sofort gespeichert und als „von Hand" vermerkt.

**Getestet** in einer zurückgerollten Transaktion an Werkzeug24 (Schema,
CSV-Import wie im Upstall, beide Aufrufe): „Deutschland " mit Leerzeichen,
„DE", leere Felder (Mandantenland „Germany") → DE; „Österreich" → AT,
„België" → BE, „USA" → US. Nicht zugeordnet: „Brandenburg" (3 Adressen),
„test" (2), „auch Hier", „Land", „AUT" — dreibuchstabige Codes liefern die
ICU-Daten nicht. Zuordnen, Entfernen, unbekannter Code und leerer Text
verhalten sich wie beschrieben.

### Schritt 4: Versandarten, Zonen, Preise (2026-10-01)

**Schema** (Abschnitt VERSAND): alle Tabellen des freigegebenen Entwurfs —
`shipping_method_shop`, `shipping_zone_shop`, `shipping_zone_country_shop`,
`shipping_rate_shop`, `sales_channel_country_shop`, `parts_shipping_shop` —
und `sales_channel_shop.free_shipping_from`. `parts_shipping_shop` und
`sales_channel_country_shop` werden erst in Schritt 5 bzw. 7 benutzt.

- ~~Ein Land gehört höchstens zu einer Zone (Schlüssel `iso_code`).~~ Seit 2026-11-13 kann ein Land in mehreren Zonen stehen, siehe „Überlappende Zonen“.
- Preisstufe: Kanal und Zone leer = alle; es gilt die genaueste Stufe (eigener
  Kanal vor allen, eigene Zone vor „alle übrigen Länder", dann die höchste
  erreichte Gewichts- und Stückzahlstufe). Ohne passende Stufe liefert die
  Versandart nicht dorthin.
- Gewichte in der Einheit von `parts.weight` (`defaults.weightunit`),
  Abmessungen in cm.

**Übernahme** beim Upstall, je einmal:

- Die Pauschale wird zur Versandart „Standard" (W9): Versandartikel aus
  `shop_shipping_partnumber`, Rang 0, „Freigrenze gilt", eine Preisstufe für
  alle Kanäle und Länder zum Preis des Versandartikels. **Entfallen
  2026-10-02** (siehe Nachtrag): Eine schon angelegte „Standard" bleibt eine
  gewöhnliche Versandart.
- `shop_free_shipping_from` wird zur Freigrenze des HugoShop-Kanals; der
  Schlüssel entfällt.

**Freigrenze je Kanal** (Entscheidung 4, W13): in der Karte
„Verkaufskanäle", nicht bei eBay (W4). Der Warenkorb rechnet ab sofort mit ihr,
frei **ab** dem Grenzwert, verglichen mit dem Bruttowarenwert wie bisher. Leer
= keine Freigrenze. Die Produktseiten bekommen sie wie bisher als
`free_shipping_from`.

**Pflege:** seit 2026-10-02 eigene Ansicht Shop-Menü → „Versandarten"
(Route `shop-shipping`, `shop.shipping.vue` mit `shop-shipping.config.vue`;
bis dahin Firmenkonfiguration → Shop → Versand; API `getShopShipping`, `saveShopShippingMethod`,
`deleteShopShippingMethod`, `saveShopShippingZone`, `deleteShopShippingZone`,
`searchShopShippingParts`). Speichern nach jeder Änderung; eine Versandart samt
ihren Preisstufen ist eine Anweisung. Stufen werden per `ON CONFLICT`
aktualisiert und nur die entfallenen gelöscht — Löschen und Neuanlegen
derselben Stufe in einer Anweisung lehnt PostgreSQL ab (eindeutiger
Schlüssel).

Einheit bei „ab Gewicht" (2026-12-17): je Preisstufe im Feld wählbar, Auswahl
aus der Einheiten-Tabelle (`units`). Sie gilt nur für die Eingabe; gespeichert
wird umgerechnet in `defaults.weightunit`, der Einheit von `parts.weight`.
Beim Laden steht ein Gewicht unter 1 in der nächstkleineren passenden Einheit
(0,03 t → 30 kg). Einheiten, die feiner sind als die fünf Nachkommastellen von
`weight_from` (Gramm bei Tonnen), werden nicht angeboten.

**Übergangsstand bis Schritt 6:** Der Warenkorb rechnet den Versand noch mit
dem Versandartikel aus `shop_shipping_partnumber` und dessen Verkaufspreis,
nicht mit den Versandarten. Preisänderungen in der neuen Karte wirken dort
erst mit Schritt 6. Die Freigrenze wirkt schon.

**Befunde bei Werkzeug24:**

- Der Versandartikel 8 „Versand" (und 8008) ist **ausgemustert**. Die Suche
  nach Versandartikeln zeigt deshalb auch ausgemusterte, gekennzeichnet und
  hinten.
- `defaults.weightunit` ist „t" (Tonnen); Kivitendo-Vorgabe ist „kg".
  Gewichtsgrenzen und -stufen gelten in dieser Einheit — vor dem Pflegen der
  Gewichte zu klären.

**Getestet** in einer zurückgerollten Transaktion an Werkzeug24: Schema
zweimal angewandt; Übernahme (Standard 7,90 €, Freigrenze 150 im HugoShop,
Schlüssel entfernt); Zone anlegen, Land wechselt die Zone, unbekannter Code
fällt weg; Versandart anlegen, ändern (Preis aktualisiert, Stufen entfallen
und kommen hinzu), doppelte Stufe, Grenze 0, unbekannter Artikel, unbekannte
Versandart; Zone löschen nimmt ihre Stufen mit; Kanal: Freigrenze ohne Feld
unverändert, leer = keine, negativ abgelehnt; Warenkorb: genau am Grenzwert
frei, darunter fällig, ohne Grenzwert fällig.

### Schritt 5: Versandangaben je Artikel (2026-10-01)

**Gewicht in der Artikelmaske.** Die Artikelmaske von OSERP hatte kein
Gewichtsfeld — ohne es ließe sich die Liste „ohne Gewicht" nicht abarbeiten.
`parts.weight` ist ein Kivitendo-Stammdatum und steht deshalb in der
allgemeinen Artikelmaske (Stammdaten), nicht in der Shop-Karte: `getPart`
liefert `weight` und `weightunit`, `updatePart` nimmt `weight` (leer = nicht
gepflegt, sonst eine Zahl ab 0; fehlt das Feld, bleibt es). Nur am angelegten
Artikel: `createPart` übernimmt kein Gewicht.

**Shop-Karte, Bereich „Versand"** (`part-shop.card.vue`): Versandart (leer =
„günstigste passende"), Lieferbedingung aus den Kivitendo-Lieferbedingungen
(ungültige nur, wenn gewählt; der Langtext erscheint als Hinweis), Länge,
Breite, Höhe in cm, Mindestabnahme. Dazu das Gewicht aus den Stammdaten zur
Ansicht, mit Hinweis, wenn es fehlt. Gespeichert mit den übrigen
Shop-Angaben (`savePartShopData`, Feld `shipping`, eine Anweisung; fehlt das
Feld, bleiben die Angaben). Wie alle Shop-Angaben nur, solange der Artikel
angeboten wird.

**Produktseite:** `shopPageData` liefert `delivery_term` (Langtext, sonst
Kurztext) und `min_qty`. Beide Vorlagensätze zeigen sie über dem
Warenkorb-Knopf; die Standardvorlage schreibt sie zusätzlich ins Front Matter
(`deliveryTerm`, `minQuantity`). Neue Hilfe `shopQuantity()` für Mengen ohne
überflüssige Nullen.

**Neu veröffentlichen:** Trigger `trigger_parts_shipping_shop_auto_publish` —
ändern sich Lieferbedingung oder Mindestabnahme, entsteht `publish_part` für
jeden aktiven Kanal des Artikels (HugoShop nur bei `shop_auto_publish`).
Versandart und Abmessungen stehen auf keiner Seite und lösten zunächst nichts
aus; seit 2026-10-02 lösen sie und das Gewicht ebenfalls aus, weil sie über
die Veröffentlichung entscheiden (siehe Nachtrag).
Ändert jemand den **Text** einer Lieferbedingung in Kivitendo, wird nicht
neu veröffentlicht (kein Trigger auf der Kivitendo-Tabelle) — dann „Alle
veröffentlichen".

**Liste „ohne Gewicht"** (W8): Filter „Nur ohne Gewicht" in der
Artikelliste (`searchParts`, `weight_missing`; Dienstleistungen zählen nicht,
sie werden nicht verschickt), sichtbar mit Shop-Erweiterung, vorbelegbar mit
`?weight=missing`. Die Shop-Übersicht hatte dafür den Weg „Artikel ohne
Gewicht" (angeboten und ohne Gewicht); seit 2026-10-02 ersetzt durch „Artikel
ohne passende Versandart" (siehe Nachtrag), der Filter in der Artikelliste
bleibt. Bei Werkzeug24: 3711 angebotene Waren ohne Gewicht.

**Noch nicht:** Lieferbedingung in Warenkorb, Kasse und Rechnung (Schritte 6
und 9), Mindestabnahme im Warenkorb (Schritt 6), Lose bei eBay (Schritt 8).

**Getestet** in einer zurückgerollten Transaktion an Werkzeug24: Schema
zweimal angewandt; Laden mit Auswahllisten; Speichern mit Versandangaben (ein
Auftrag `publish_part`), Änderung nur von Länge und Versandart (kein Auftrag),
Speichern ohne Feld `shipping` (unverändert), negative Länge und unbekannte
Versandart abgelehnt; Gewicht setzen, ungültig abgelehnt, ohne Feld
unverändert; Filter „ohne Gewicht" mit und ohne Gewicht; Produktseite in
beiden Vorlagensätzen.

### Schritt 6: Berechnung im HugoShop (2026-10-01)

**Entscheidung P1 (2026-10-01): Lieferadresse bei PayPal.** Bisher legte der
Kunde die Lieferadresse bei PayPal fest; OSERP erfuhr sie erst nach der
Zahlung, den Betrag schickte es aber vorher. Mit Preisen je Land hätte der
Versand falsch bezahlt sein können. Jetzt: Der Kunde wählt die Lieferadresse
in der Kasse wie beim Kauf auf Rechnung; OSERP rechnet damit und gibt sie fest
an PayPal (`shipping_preference: SET_PROVIDED_ADDRESS`, bei PayPal nicht
mehr änderbar). Die Kennung der Adresse reist als `custom_id` mit und kommt
mit der Zahlung zurück; die Rechnung nimmt dieselbe Adresse.

**Datenbank** (Abschnitt VERSAND):

- `shop_cart_shipping(Warenkorb, Land, Bruttowarenwert)`: Versandart und Preis
  nach den Regeln W1–W13 — ranghöchste zugeordnete Versandart, sonst die
  günstigste passende; Gewicht, längste Kante, Gurtmaß; Preisstufe nach Kanal,
  Zone, Gewicht, Stückzahl; Freigrenze; Lieferländer des Kanals (Schritt 7,
  Prüfung schon hier). Status: `ok`, `no_goods`, `country_unknown`,
  `country_not_delivered`, `weight_missing` (Versand auf Anfrage),
  `assigned_unfit`, `no_method`. Fehlende Abmessungen gelten als passend.
- `shop_is_shipping_part(parts_id)`: Versandartikel (einer Versandart; bis
  2026-10-02 auch der bisherige aus `shop_shipping_partnumber`) sind nie Ware.

**Kein Versand mehr im Warenkorb.** Der Versand ist keine Zeile in
`cart_parts_hugoshop` mehr, auch nicht während der Rechnungsstellung:
`cartTotals` rechnet ihn, die Rechnung fügt die Versandposition selbst ein
(Versandartikel der Versandart, ihre Bezeichnung, der berechnete Preis).
`cartApplyShipping` und `cartRemoveShipping` entfallen. Der Fehler aus dem
Vorab-Schritt kann damit grundsätzlich nicht wiederkehren.

**Lieferland:** gespeicherte Lieferadresse (nur eine des Kunden), neue
Adresse oder Rechnungsadresse (`shopShippingCountry`). Der Warenkorb rechnet
mit der Standard-Lieferadresse des Kontos, die Kasse mit der gewählten — sie
rechnet bei jeder Auswahl neu (`checkout` mit `adresses`). PayPal vom
Warenkorb aus nimmt die Standard-Lieferadresse, aus der Kasse die gewählte.

**Behoben nebenbei:** Eine in der Kasse gewählte gespeicherte Lieferadresse
kam nie auf der Rechnung an — `invoicing` verwarf die Angabe bei `default`,
und die Rechnung las `shipto_id` statt `id`. `shopDeliveryAddress`
vereinheitlicht die Formen der Kasse.

**Sperren** (`cartRequireShipping`): beim Kauf auf Rechnung und vor PayPal
`SHIPPING_COUNTRY_UNKNOWN`, `SHIPPING_COUNTRY_NOT_DELIVERED`,
`SHIPPING_ON_REQUEST`, `SHIPPING_ASSIGNED_UNFIT`, `SHIPPING_NO_METHOD`,
`CART_MIN_QUANTITY`. Nach einer PayPal-Zahlung wird nicht gesperrt — das Geld
ist da, die Rechnung muss entstehen.

**Mindestabnahme:** Hineinlegen und Mengenänderung heben auf die
Mindestabnahme an; „−" an der Mindestabnahme entfernt die Position.

**Lieferbedingung** (Punkt 7, Weg a): je Position in Warenkorb und Kasse,
und in der Rechnung im Langtext der Position.

**Shop-Widget** (`portal-ui`, Bündel neu gebaut, beide auf dem Stand des
Quelltexts): Versandart oder „versandkostenfrei", Sperrgrund statt Betrag,
Kaufknöpfe gesperrt; Lieferbedingung und Mindestabnahme je Position; die
Kasse gibt ihre Adresswahl an den Warenkorb und an PayPal (neue Adresse wird
vorher angelegt). Texte Deutsch und Englisch.

**Grenzen:**

- Gäste: Der Warenkorb rechnet mit dem Land aus dem Gastformular. PayPal setzt
  wie bisher ein Kundenkonto voraus.
- Ob PayPal `custom_id` auf Ebene der Bestellung oder nur in den Buchungen
  zurückgibt, ist nicht gegen PayPal geprüft — gelesen werden beide; fehlt
  sie, gilt die Rechnungsadresse.
- ~~`shop_shipping_partnumber` bleibt nur noch, um den bisherigen
  Versandartikel als Nicht-Ware zu erkennen.~~ Entfallen 2026-10-02 (siehe
  Nachtrag).

**Getestet** in einer zurückgerollten Transaktion an Werkzeug24 (mit
Sicherungspunkten statt innerer Transaktionen): Regeln der Funktion an 13
Fällen; Mindestabnahme beim Hineinlegen und Ändern; Warenkorb DE (DHL 4,99) und
Kasse mit Lieferadresse AT (Standard 7,90, weil DHL dort 14,99 kostet);
PayPal-Adresse; Rechnung an die AT-Adresse mit Betrag gleich Kasse (43,24),
Versandposition, Lieferbedingung im Langtext, gebucht, Warenkorb geleert;
Sperren bei unbekanntem Land und unter Mindestabnahme; ab Freigrenze keine
Versandposition. Nicht getestet: ein echter Durchlauf mit PayPal, das Widget im
Browser.

### Schritt 7: Lieferländer je Kanal (2026-10-01)

Kanalkarte (seit 2026-10-02 eigene Ansicht Shop-Menü → „Verkaufskanäle",
vorher Firmenkonfiguration, Reiter Shop): Auswahlliste „Lieferländer"
je Kanal außer eBay (eBay regelt Lieferländer über seine Versandrichtlinien).
Leer heißt: alle Länder, die einer Versandzone angehören. Gespeichert in
`sales_channel_country_shop`; `saveShopChannel` lässt die Liste unverändert,
wenn `countries` fehlt, unbekannte Codes werden übergangen. Geprüft wird in
`shop_cart_shipping` (Status `country_not_delivered`, Sperre seit Schritt 6).

### Schritt 8: eBay (2026-10-01)

- **Versandrichtlinie je Versandart** (W4): Gibt der eBay-Kanal einer Versandart
  des Artikels eine eigene Richtlinie, gilt diese, sonst die allgemeine des
  Kanals. eBay rechnet den Versand selbst. Seit 2026-12-17 steht die Zuordnung
  je Kanal in `sales_channel_shop.settings.fulfillment_policies` (Versandart =>
  Richtlinie, `saveEbayShippingPolicies`): Richtlinien gehören zum eBay-Konto.
  Das Schema übernimmt die früheren Werte aus
  `shipping_method_shop.ebay_fulfillment_policy_id` in jeden eBay-Kanal und
  entfernt die Spalte.
- **Lose** (W10): Mindestabnahme > 1 → eBay-Angebot als Los
  (`lotSize` = aufgerundete Mindestabnahme), Titel mit „– 10 Stck", Preis je
  Los, Menge = ganze Lose aus dem Bestand. Der Bestellimport rechnet Lose in
  Stück zurück; die Losgröße kommt aus der Mindestabnahme **zum Zeitpunkt des
  Imports**, nicht aus dem Angebot.
- **Lange Lieferzeiten** (W11, Entscheidung „nicht bei eBay anbieten"): In
  der eBay-Kanalkarte werden Lieferbedingungen ausgeschlossen
  (`sales_channel_shop.settings.excluded_delivery_terms`). Artikel mit einer
  solchen Lieferbedingung werden nicht eingestellt, ein vorhandenes Angebot
  wird beendet; der Auftrag meldet den Grund. Eine Änderung der Liste stellt
  einen Auftrag `publish_all` für eBay ein.

**Behoben nebenbei:**

- Der Bestellimport schrieb `lineItemCost` (Betrag der ganzen Zeile) als
  Stückpreis in die Rechnung — bei Menge > 1 war die Position zu hoch. Jetzt
  Zeilenbetrag ÷ Stück.
- Neue eBay-Kunden wurden ohne Steuerzone und Währung angelegt; beide Spalten
  sind Pflicht, der Import scheiterte damit bei jedem unbekannten Käufer.
  Jetzt wie bei der Kontoanlage im Shop (`shop_standard_taxzone`,
  `shop_standard_currency`), dazu das Land aus der Lieferadresse.

### Schritt 9: Rechnungsmail und Rechnungsseite (2026-10-01)

- `shop_invoice_delivery_term(invoice_id)`: Lieferbedingung einer
  Rechnungsposition — nur, wenn ihr Text im Langtext der Position steht. So
  zeigen Seite und Mail, was bei der Bestellung galt; ändert sich die
  Lieferbedingung später, erscheint keine abweichende Angabe.
- Rechnungsmail: Tabelle „Ihre Bestellung" mit Menge, Einheit, Bezeichnung und
  Lieferbedingung.
- Rechnungsseite (`invoiceSummaryByLink`, Widget `shop-invoice`): Liste
  „Lieferzeiten"; Bestellübersicht im Konto: Lieferbedingung je Position.
  Bündel neu gebaut.

**Getestet** in einer zurückgerollten Transaktion an Werkzeug24: Lieferländer
setzen, unverändert lassen, leeren, mit Wirkung auf die Versandberechnung
(DE `ok`, AT `country_not_delivered`, nach Leeren `ok`); eBay-Abfrage mit
Los (35 Stück, Los 10 → 3 Lose), Versandrichtlinie der Versandart,
Ausschluss der Lieferbedingung mit Abbruch vor jedem API-Aufruf und
eingestelltem `publish_all`; Bestellimport 2 Lose → 20 Stück zu 5,95 €
(Summe = eBay-Betrag 119,00 €); Rechnungsseite, Bestellübersicht, Mailvorlage.
Nicht getestet: Angebote und Bestellungen gegen die echte eBay-API, das
Widget im Browser.

## Nachtrag (2026-10-02)

### Eigene Ansicht „Versandarten"

Zonen, Versandarten und Preisstufen stehen nicht mehr in der
Firmenkonfiguration, sondern in einer eigenen Ansicht: Shop-Menü →
„Versandarten" (Route `shop-shipping`, `src/features/shop/views/shop.shipping.vue`,
Pfade `ShopView.routes.shopShipping` in 21 Sprachen, z. B.
`/shop/versandarten`). Menüpunkt und Kachel der Shop-Übersicht nur mit dem
Recht `edit_shop_config`, das auch die Versand-API verlangt. Im Reiter „Shop"
der Firmenkonfiguration steht an der alten Stelle ein Hinweis mit Knopf zur
Ansicht; die Länderzuordnung bleibt dort.

Ob die Preise brutto oder netto gelten, kam bisher aus dem Formular des
Reiters. Die Ansicht hat keines: `getShopShipping` liefert dafür
`tax_included` in derselben Abfrage.

### `shop_shipping_partnumber` entfällt

Jede Versandart hat ihren eigenen Versandartikel; einen für alle gibt es nicht
mehr. Entfernt:

- Feld „Artikelnummer Versand" in der Firmenkonfiguration samt Übersetzungen,
- Vorgabe `8` im Schema; der Upstall löscht den Schlüssel aus `defaults_oserp`,
- Übernahme der Pauschale als Versandart „Standard" beim Upstall,
- Sonderfall in `shop_is_shipping_part` — Versandartikel sind nur noch die der
  Versandarten,
- Übernahme von `KIVI_SIPPING_COST_PARTNUMBER` in
  `tools/shop-bridge-settings.php`.

Lagerbuchung (`shop_book_stock`) und Kaufdaten der Webseiten-Analyse
(`analyticsPurchaseItems`) erkennen den Versand jetzt über
`shop_is_shipping_part`, nicht mehr über die eine Artikelnummer. Vorher wäre
der Versandartikel einer anderen Versandart als Ware ausgebucht bzw. als
gekaufter Artikel gemeldet worden.

Auf alte Rechnungen wirkt das nicht: Lagerbuchung und Analyse laufen nur beim
Anlegen der Rechnung bzw. direkt nach dem Kauf. Eine schon angelegte
Versandart „Standard" mit Artikel 8 bleibt eine gewöhnliche Versandart.

### Ohne Versandart: „Standard" ohne Versandkosten

`shop_shipping_configured()`: gibt es eine aktive Versandart mit mindestens
einer Preisstufe? Wenn nicht, liefert `shop_cart_shipping` den Status `ok`
mit der Bezeichnung „Standard", Preis 0 und „versandkostenfrei", ohne
Versandartikel. Die Rechnung bekommt keine Versandposition (sie entsteht nur
bei Preis > 0 und Versandartikel), PayPal keinen Versandbetrag. Lieferländer
des Kanals gelten weiter. Das Widget braucht keine Änderung: es zeigt
„Versand: Standard — versandkostenfrei".

Gibt es aktive Versandarten, aber keine passt, bleibt es bei `no_method` und
der Sperre (W3) — ein Ausweichen auf „Standard" verdeckte einen
Einrichtungsfehler und verschickte Ware ohne Versandkosten.

Shop-Übersicht: `getShopStatus` liefert `shipping_missing` (nur bei
eingeschaltetem HugoShop); die Übersicht zeigt eine gelbe Warnung mit Knopf
zur Ansicht „Versandarten". Ebenso `company_country_missing` (2026-10-30): Ist
`defaults.address_country` leer oder keinem Land zugeordnet, meldet der
Warenkorb für Besucher ohne Lieferadresse `country_unknown` („Land der
Lieferadresse unbekannt“), obwohl die Ursache in den Firmendaten liegt — die
Übersicht warnt mit Knopf zur Firmenkonfiguration (Reiter Firmendaten, Feld
Land, `?tab=company&focus=address_country`). Kein blockierender Punkt: der Shop gilt als
einsatzbereit. Der bisherige blockierende Punkt „Versandartikel fehlt"
entfällt.

### Keine Veröffentlichung ohne passende Versandart (HugoShop)

`shop_part_shipping_check(parts_id, channel_id)`: die Regeln von
`shop_cart_shipping` für einen Warenkorb aus nur diesem Artikel in seiner
Mindestabnahme (sonst 1 Stück). Das Lieferland ist unbekannt — es genügt eine
Preisstufe für den Kanal in irgendeiner Zone. Hat der Artikel eine aktive
Versandart zugeordnet, zählt nur diese. Status `ok`, `weight_missing`,
`assigned_unfit`, `no_method`, dazu die gemessenen Werte für die Meldung.
`ok` auch ohne eingerichtete Versandart und für Versandartikel.

Grenze: geprüft wird ein einzelner Artikel. Ein Warenkorb aus mehreren
Artikeln kann zusammen trotzdem eine Grenze überschreiten (Gesamtgewicht) —
das meldet weiterhin erst der Warenkorb.

**Seite schreiben** (`shopWriteProductPage`, Ergebnis über `shopPageData` →
`versand`, Meldung aus `shopShippingCheckText`):

- Passt keine Versandart und gibt es noch keine Seite: nichts schreiben,
  Fehler `SHIPPING_UNFIT`.
- Gibt es die Seite schon: als Entwurf neu schreiben (wie beim Abschalten
  eines HugoShops, V16), Fehler `SHIPPING_UNFIT_DRAFT`. Der Lauf zählt die
  Seite trotzdem mit, damit gebaut wird und sie aus der Webseite verschwindet.
  Passt wieder eine Versandart, schreibt der nächste Lauf sie normal.
- Entwürfe (`draft_all`) werden nicht geprüft.
- Meldung z. B. „Artikel 4711: Keine passende Versandart (Gewicht 38 kg,
  längste Kante 120 cm): Grenzen und Preisstufen der Versandarten für diesen
  HugoShop prüfen".

**Aufträge:**

- `publish_part` scheitert mit der Meldung.
- `publish_all` schreibt die übrigen Artikel, der Auftrag gilt als
  gescheitert („Fehler: n Seiten geschrieben, m fehlgeschlagen — …"), wie bei
  jedem anderen Fehler einer Seite.
- Knopf „Veröffentlichen" der Artikelkarte (`publishShopPart`): ohne passende
  Versandart entsteht kein Auftrag, Fehler `SHIPPING_UNFIT` mit dem Grund.

**Anzeige:**

- Shop-Übersicht: Nach einem Lauf, der dort gestartet wurde, steht über der
  Auftragsliste eine rote Meldung „Fehler im letzten Lauf (n):" mit den
  Fehlerzeilen (`error_lines`), bis sie geschlossen wird. Die „Ausgabe des
  Laufs" bleibt wie bisher. Nach einem Lauf des Cron erscheint sie nicht.
- Artikelkarte: je HugoShop der Hinweis „Keine passende Versandart — die Seite
  wird nicht veröffentlicht" mit dem Grund. `getPartShopData` liefert ihn je
  Kanal (`shipping_message`), `savePartShopData` nach jedem Speichern neu
  (`shipping_messages`; eine zweite Abfrage, weil die speichernde Anweisung
  ihre eigenen Änderungen nicht sieht).

**Neu veröffentlichen:** Damit eine veröffentlichte Seite rechtzeitig zum
Entwurf wird, entsteht bei `shop_auto_publish` ein Auftrag auch, wenn sich
Versandart oder Abmessungen (`trigger_parts_shipping_shop_auto_publish`) oder
das Gewicht des Artikels (`trigger_parts_shop_auto_publish`, Spalte `weight`;
die Kivitendo-Tabelle bleibt unverändert) ändern. Bei eBay bestimmt die
Versandart ohnehin die Versandrichtlinie (W4).

eBay ist von der Prüfung nicht betroffen: dort rechnet eBay den Versand über
die Versandrichtlinie.

**Liste „ohne passende Versandart":** Filter „Nur ohne passende Versandart" in
der Artikelliste (`searchParts`, `shipping_unfit`; vorbelegbar mit
`?shipping=unfit`, mit der Kanalauswahl von „Nur im Shop angebotene" auf einen
HugoShop eingeschränkt). Trifft Artikel, die in einem eingeschalteten HugoShop
angeboten werden und für die dort `shop_part_shipping_check` nicht `ok`
liefert. Die Shop-Übersicht führt mit dem Weg „Artikel ohne passende
Versandart" (`?shop=offered&shipping=unfit`) dorthin; er ersetzt den Weg
„Artikel ohne Gewicht". Die Prüfung läuft je Artikel und Kanal — bei
Tausenden angebotener Artikel dauert die Liste einige Sekunden.

Direkt in der Datenbank:

```sql
SELECT c.name AS hugoshop, p.partnumber, p.description,
       v.status, v.method, v.weight, v.weightunit, v.length, v.girth
  FROM parts_channel_shop pc
  JOIN sales_channel_shop c ON c.id = pc.channel_id AND c.active AND c.type = 'hugoshop'
  JOIN parts p ON p.id = pc.parts_id
 CROSS JOIN LATERAL shop_part_shipping_check(p.id, c.id) v
 WHERE pc.active AND v.status <> 'ok'
 ORDER BY c.name, v.status, p.partnumber;
```

### Versandartikel in der Maske der Versandart

Entscheidungen 2026-10-02: Die Versandart verwaltet ihren Versandartikel
selbst, statt einen vorhandenen Artikel auszuwählen.

| Frage | Entscheidung |
| --- | --- |
| Ein Artikel für mehrere Versandarten? | Nein — je Versandart ein eigener (eindeutiger Index `shipping_method_shop_parts_id_key`) |
| Artikeltyp | immer Dienstleistung: nie im Lager, nie im Shop angeboten |
| Nummer | neu: nächste freie aus `servicenumber` vorgeschlagen; änderbar, solange der Artikel auf keiner Rechnung steht |
| Bezeichnung | steht auf der Rechnung (wie bei jeder Position im Kern); Vorgabe „Versand" |
| Einheit, Preis, Buchungsgruppe | Stck, Verkaufspreis 0 (der Preis kommt aus den Preisstufen), erste Buchungsgruppe vorbelegt |
| Recht | `edit_shop_config` genügt |
| Versandart löschen | Artikel bleibt (Rechnungen verweisen auf ihn), wird ausgemustert |

**Maske** (`shop-shipping.config.vue`): Abschnitt „Versandartikel" mit
Artikelnummer, Bezeichnung auf der Rechnung und Buchungsgruppe statt der
Artikelsuche (`searchShopShippingParts` entfällt). Bei einer neuen Versandart
steht die nächste freie Nummer im Feld; leer heißt „wird vergeben".

**Speichern** (`saveShopShippingMethod`, eine Transaktion):

- `shopShippingPartSave`: neu — vorgeschlagene oder leere Nummer über
  `nextFreeNumber` (ist der Vorschlag inzwischen vergeben, die nächste
  freie), eine eingegebene nur, wenn sie frei ist. Vorhanden — Bezeichnung
  und Buchungsgruppe, die Nummer nur ohne Rechnungsposition; ein Artikel, der
  noch keine Dienstleistung ist, wird umgestellt, nicht aber bei
  Lagerbuchungen oder in einer Stückliste. Ein ausgemusterter wird wieder
  aufgenommen.
- `shopShippingPartWithdraw` — vor der Änderung des Artikels: Kanalzeilen
  aus; Marktplätze beenden ihr Angebot (Trigger), HugoShop-Seiten werden nach
  der Transaktion entfernt.
- Antwort mit `parts_id` und der vergebenen `partnumber`.

**Nie im Shop:** `savePartShopData` lehnt das Anbieten eines Versandartikels
ab (`SHIPPING_PART_NOT_OFFERED`). Die Artikelkarte zeigt „Versandartikel der
Versandart „…" — wird nicht im Shop angeboten" und sperrt den Schalter
„Im Shop anbieten" (`getPartShopData` → `part.shipping_method_of`).

**Rechnung:** Die Versandposition trägt Bezeichnung und Langtext
(`parts.notes`) des Versandartikels, nicht mehr den Namen der Versandart.
Warenkorb und Kasse nennen weiter die Versandart.

**Upstall:** Teilen sich schon zwei Versandarten einen Artikel, legt er den
Index nicht an und meldet es (`WARNING`); die Zuordnung ist dann von Hand zu
trennen.

### Weitere Grenzen: Breite, Höhe, Größe nach Hermes

Preise nach Größe entstehen weiter über mehrere Versandarten mit Grenzen —
die günstigste passende gewinnt (Entscheidung 1: Abmessungen schließen aus,
statt den Preis zu bestimmen). Neben längster Kante und Gurtmaß kennt eine
Versandart jetzt drei weitere Grenzen in `shipping_method_shop`:

| Spalte | Grenze |
| --- | --- |
| `max_width` | Breite = mittlere Seite des Artikels |
| `max_height` | Höhe = kürzeste Seite, etwa Warensendung oder Brief (bis 5 cm) |
| `max_size` | Größe nach Hermes: längste + kürzeste Seite |

Die Maße eines Artikels (`parts_shipping_shop.length`, `width`, `height`)
werden sortiert verglichen, wie die Versanddienstleister messen — gleich, wie
er im Paket liegt. Breite, Höhe und Größe brauchen alle drei Maße; fehlt
eines, gilt der Artikel dafür als passend. Im Warenkorb zählt je Grenze der
größte Artikel.

Geändert: `shop_cart_shipping`, `shop_part_shipping_check` (neue
Ergebnisspalten `width`, `height`, `size` — die alte Fassung wird beim
Upstall entfernt, weil `CREATE OR REPLACE` andere Spalten nicht zulässt),
`getShopShipping`, `saveShopShippingMethod`, die Meldung
`shopShippingCheckText` und die Maske (drei Felder neben dem Gurtmaß).

### Versandpreise unter „Artikel bearbeiten"

Die Shop-Karte zeigt je HugoShop, in dem der Artikel angeboten wird, eine
Tabelle „Versand je Zone": je Länderzone und für alle übrigen Länder die
Versandart, die der Warenkorb wählen würde, und ihr Preis — für den Artikel
allein in seiner Mindestabnahme (sonst 1 Stück), netto oder brutto wie die
Verkaufspreise. Dazu „versandkostenfrei", wenn schon der Artikel die
Freigrenze erreicht, sonst „frei ab …", wenn sie für die Versandart gilt;
statt eines Preises der Grund, wenn nichts passt (keine Lieferung in die
Zone, Gewicht fehlt, zugeordnete Versandart passt nicht, keine passende).

- `shop_shipping_select(...)`: Versandart und Preis aus den Kennzahlen einer
  Sendung. Die eine Regel für Warenkorb und Anzeige — `shop_cart_shipping`
  ruft sie nach den Prüfungen von Ware und Lieferland auf; am Ergebnis des
  Warenkorbs ändert sich nichts.
- `shop_part_shipping_prices(parts_id, channel_id)`: die Zeilen der Tabelle.
  Bruttowarenwert für die Freigrenze aus Kanalpreis und Steuersatz der
  Standard-Steuerzone; Lieferländer des Kanals ohne Land der Zone ergeben
  „keine Lieferung".
- `getPartShopData` liefert die Zeilen je HugoShop (`shipping_prices`),
  `savePartShopData` nach jedem Speichern neu (`shipping_messages[].prices`).

Grenze: im Warenkorb mit weiteren Artikeln können eine andere Versandart, ein
höherer Preis oder die Freigrenze greifen.

### Kosten des Versanddienstleisters

Entscheidung 2026-10-02: Je Preisstufe lassen sich die Kosten hinterlegen,
die der Versand den Betreiber kostet (`shipping_rate_shop.cost`, netto,
optional; Feld „Kosten" in der Maske neben dem Preis). Sie dienen nur der
Anzeige: „Versand je Zone" in der Artikelkarte zeigt, sobald für den Kanal
Kosten gepflegt sind, zusätzlich Kosten und Differenz (Kundenpreis netto,
bei Versandfreiheit 0, minus Kosten), negative Differenz rot.

- `shop_shipping_select` liefert die Kosten der gewählten Stufe mit (`cost`);
  der Warenkorb liest sie nicht.
- `shop_part_shipping_prices` liefert dazu `price_net` — bei Bruttopreisen mit
  dem Steuersatz des Versandartikels in der Standard-Steuerzone
  zurückgerechnet.
- Beide Funktionen haben neue Ergebnisspalten; der Upstall entfernt die alten
  Fassungen vorher (`CREATE OR REPLACE` lässt andere Spalten nicht zu).

**Nicht übernommen:** Die Rechnung trägt die Kosten nicht als Einkaufspreis
der Versandposition ein. Der Ertrag von Shop-Rechnungen ist in kivitendo
ohnehin unvollständig: `marge_total` und `marge_percent` stehen für alle
Positionen auf 0. Das gehört in ein eigenes Thema (Ertrag der
Shop-Rechnungen vollständig schreiben).

**Nicht getestet:** Die SQL-Funktionen sind nicht gegen eine Datenbank
gelaufen (kein Zugriff aus der Entwicklungsumgebung), die Oberfläche nicht im
Browser. Geprüft sind PHP-Syntax, Vue-Übersetzung und JSON der Sprachdateien.
Wirksam erst nach dem Upstall der Shop-Erweiterung.

## Versandwahl in der Kasse, Mehrfachzuordnung und Freischaltung (2026-10-30)

Drei zusammenhängende Änderungen; der erste Anlauf vom selben Tag wurde
verworfen und neu aufgesetzt. Freigegebene Schemaänderungen (alle nur in
Tabellen der Erweiterung): `carts_hugoshop.shipping_method_id`,
`shipping_method_shop.customer_note`, `shipping_method_shop.selectable`,
neue Tabelle `parts_shipping_method_shop`; die Spalte
`parts_shipping_shop.shipping_method_id` ist nach der Übernahme entfernt.

### Mehrfachzuordnung (ersetzt Entscheidung 2, W1, W2)

Ein Artikel erlaubt keine, eine oder mehrere Versandarten
(`parts_shipping_method_shop`, Feld „Erlaubte Versandarten“ in der
Artikelkarte; leer = alle). Für eine Sendung gilt die **Schnittmenge** der
erlaubten Mengen aller eingeschränkten Artikel (`shop_cart_shipping_metrics`,
`shop_part_allowed_methods`); Artikel ohne Einschränkung zählen nicht. Ist
die Schnittmenge leer oder passt keine Versandart daraus, ist keine
Bestellung möglich (Status `assigned_unfit`, `description` nennt die
erlaubten). Der Rang löst keine Konflikte mehr auf; er entscheidet bei
gleichem Preis über die Vorauswahl und bei eBay über die Versandrichtlinie: die der ranghöchsten erlaubten
Versandart mit Richtlinie, sonst die allgemeine des Kanals (W4). Inaktive
Zuordnungen zählen wie bisher nicht. Änderungen an der Zuordnung lösen die
Neuveröffentlichung aus wie die übrigen Versandangaben (Trigger auf
`parts_shipping_method_shop`). Bisherige Einzelzuordnungen sind übernommen
und verhalten sich gleich — außer dass zwei Artikel mit verschiedenen
Einzelzuordnungen im selben Warenkorb jetzt gesperrt werden statt über den
Rang aufgelöst.

### Freischaltung (Bedeutung 1)

`shipping_method_shop.selectable` (Vorgabe wahr), Checkbox „Für Kunden
wählbar“. Nicht freigeschaltete Versandarten erscheinen in der Kasse nicht
und werden auch nicht automatisch gewählt — **außer** eine Artikelzuordnung
gibt sie vor: dann gelten sie und stehen in der Kasse mit dem Hinweis
„Vorgegeben durch: ‹Artikel›“. Ein Artikel ohne Einschränkung, zu dem nur
eine nicht freigeschaltete Versandart passt, ist nicht bestellbar und wird
nicht veröffentlicht (`shop_part_shipping_check` prüft `selectable OR
erlaubt`). Typischer Einsatz: „Spedition“ nur für Sperrgut, nicht als freie
Wahl.

### Versandwahl in der Kasse

Der Kunde sieht in der Kasse unter der Lieferadresse alle in Frage kommenden
Versandarten mit Name, Hinweis für Kunden und Preis („versandkostenfrei“ ab
Freigrenze, „kostenlos“ bei Preis 0); nicht passende ausgegraut mit Grund
(`shipping.reason.*`: zu schwer, zu groß, nicht für dieses Lieferland,
Gewicht eines Artikels fehlt, ein Artikel lässt sie nicht zu). **Vorausgewählt
ist die günstigste kostenpflichtige Versandart** (Stufenpreis > 0, auch wenn
die Freigrenze sie gerade frei macht), bei gleichem Preis die ranghöchste;
kostenlose Versandarten — „Selbstabholung“ ist eine gewöhnliche Versandart
mit Preis 0 — stehen zuletzt und gelten nur, wenn keine kostenpflichtige in
Frage kommt (Entscheidung des Users vom 2026-10-30: Abholung ist für den
Kunden meist die ungünstigste Wahl). Dieselbe Reihenfolge hat die Liste.
Gibt es nur eine, steht sie als Text; ist nur eine von mehreren möglich,
sagt ein Hinweis das.

- Die Wahl steht am Warenkorb (`carts_hugoshop.shipping_method_id`) und
  übersteht Seitenwechsel und PayPal; `cartClear` (Rechnung) setzt sie
  zurück. Passt die gewählte nicht mehr, gilt wieder die Vorauswahl.
- `shop_shipping_candidates(…)`: jede aktive Versandart des Kanals mit Preis,
  `selectable`, `forced` (durch Zuordnung vorgegeben), `available` und
  `reason` (`assigned_other`, `not_selectable`, `weight_missing`, `no_rate`,
  `too_heavy`, `too_large`). `shop_shipping_select(…, p_erlaubt integer[],
  p_warenwert, p_gewaehlt)` wählt daraus; `shop_cart_shipping` (Aufruf und
  Ergebnis unverändert) und `shop_part_shipping_prices` nutzen es.
  `shop_cart_shipping_options(cart, land, warenwert)` ist die Liste der
  Kasse (nur `selectable OR forced`, mit `selected`, `forced`,
  `required_by`).
- Backend: `cartTotals` holt die Optionen in derselben Abfrage wie die
  Summen; `cartShippingShape` gibt `shippingOptions` und `shippingMethodId`
  aus. Öffentliche Aktion `chooseShipping` (`shipping_method`, 0 = Vorauswahl;
  Antwort wie `checkout`), bei abgeschaltetem Shop gesperrt.
  `cartChooseShipping` nimmt nur aktive Versandarten
  (`SHIPPING_METHOD_NOT_FOUND`). PayPal und Rechnung rechnen unverändert über
  `cartRead` → `shop_cart_shipping`.
- Widget: Die Auswahlliste ist ein gemeinsamer Baustein
  (`portal-ui/src/core/shipping-options.js`) und steht in der Kasse
  (`<shop-checkout>`, Block „Versandart“) **und im Warenkorb** (`<shop-cart>`,
  unter der Versandzeile). Beide rufen `chooseShipping`; die Kasse gibt die
  Antwort an `<shop-cart>.apply()`, der Warenkorb übernimmt sie selbst. Im
  Warenkorb kennt das System die Lieferadresse noch nicht endgültig — es
  rechnet mit der Standard-Lieferadresse des Kontos, bei Gästen mit dem Land
  der Firmenadresse; `cartTotals` liefert dieses Land als ISO-Code
  (`shippingCountry`), der Warenkorb zeigt darunter „Versandkosten für
  Lieferungen nach ‹Land›. In der Kasse können Sie eine andere Lieferadresse
  wählen.“ (Landesname über `Intl.DisplayNames` in der Seitensprache, kein
  fester Text). Texte Deutsch und Englisch in `i18n.js`; Bündel neu gebaut.
- Admin: `getShopShipping`/`saveShopShippingMethod` mit `customer_note` und
  `selectable`; `getShopPart` liefert `shipping.method_ids`,
  `savePartShopData` nimmt `shipping.shipping_method_ids` (löscht nur
  entfallene Zeilen und fügt neue ein — Löschen und Neuanlegen derselben
  Zeile in einer Anweisung verlöre sie).

**Nicht getestet:** ein Durchlauf im Browser und mit PayPal; die
SQL-Funktionen und die PHP-Bibliothek sind gegen die lokale Testdatenbank
geprüft (zurückgerollte Transaktion). Wirksam erst nach dem Upstall der
Shop-Erweiterung.

## Versandart nur im Verbund (2026-11-13)

Ein Artikel kann eine Versandart erlauben, ohne dass der Kunde sie für ihn
allein wählen kann: Kennzeichen „nur zusammen mit anderen Artikeln“ an der
Zuordnung (`parts_shipping_method_shop.together_only`).

- **Regel im Warenkorb:** Eine Versandart steht zur Wahl, wenn jeder
  eingeschränkte Artikel sie erlaubt (Schnittmenge, wie bisher) **und**
  mindestens ein Artikel sie trägt. Ein Artikel trägt eine Versandart, wenn er
  sie ohne das Kennzeichen erlaubt — oder keine Zuordnung hat und die
  Versandart für Kunden freigeschaltet ist (`selectable`).
- **Nicht freigeschaltete Versandart:** Das Kennzeichen gilt unabhängig von
  der Freischaltung. Eine nicht freigeschaltete Versandart, die ein Artikel nur
  im Verbund erlaubt, gilt erst, wenn ein anderer Artikel sie ausdrücklich
  (ohne Kennzeichen) vorgibt.
- **Kasse:** Eine nicht getragene Versandart erscheint gar nicht
  (`shop_cart_shipping_options` blendet den Grund `together_only` aus).
- **Veröffentlichung:** Versandarten nur im Verbund zählen für den Artikel
  allein nicht (`shop_part_shipping_check`). Hat er nur solche, lautet der
  Status `together_only`, und die Seite wird nicht veröffentlicht.
- **eBay:** Für die Versandrichtlinie zählen nur Versandarten ohne das
  Kennzeichen.
- **Umsetzung:** `shop_cart_shipping_metrics` liefert `nur_verbund` (nur im
  Verbund erlaubt und von keinem Artikel getragen); `shop_shipping_candidates`
  und `shop_shipping_select` nehmen es als letzten Parameter `p_nur_verbund`.
  Die Signaturen haben sich damit geändert — die alten Fassungen entfernt das
  Schema vor dem Anlegen.

Beispiel: A erlaubt Paket und, nur im Verbund, Spedition; B erlaubt Spedition.
Nur A → Paket. Nur B → Spedition. A und B → Spedition.

## Lieferland vor der Versandart (2026-11-13)

Ein Gast hat noch keine Adresse; bisher rechnete der Warenkorb für ihn
stillschweigend mit dem Land des Mandanten und zeigte Versandarten anderer
Länder ausgegraut mit „Nicht für dieses Lieferland“.

- **Auswahl „Lieferland“** über der Versandwahl, im Warenkorb für alle, in der
  Kasse für Gäste (`renderShippingCountry` in `portal-ui/src/core/shipping-options.js`).
  Zur Wahl stehen die Lieferländer des Kanals, ohne Einschränkung alle Länder
  (`shippingCountries`); bei nur einem Land steht es als Text.
- **Gemerkt am Warenkorb:** `carts_hugoshop.shipping_country`, gesetzt über die
  öffentliche Aktion `chooseShippingCountry` (`cartChooseCountry`).
- **Reihenfolge des Lands** (`getCart`, `cartShippingCountry`): Adresse aus der
  Kasse, sonst das gewählte Land, sonst Standard-Lieferadresse bzw.
  Rechnungsadresse des Kontos, sonst Land des Mandanten. Die Rechnung nimmt
  wie bisher allein die Lieferadresse — das Land steht in der Adresse, die
  Versandart folgt daraus.
- **Nur passende Versandarten:** `shop_cart_shipping_options` lässt
  Versandarten ohne Preisstufe für das Lieferland (`no_rate`) weg. Ausgegraut
  bleiben nur Gründe, die der Kunde versteht (zu schwer, zu groß, Artikel
  lässt sie nicht zu).
- **Kasse, Gast:** Das gewählte Land wird in das Adressformular übernommen
  (`prefillCountry` in `portal-register.js`), solange dort nichts Eigenes steht.

## Überlappende Zonen (2026-11-13)

Ein Land kann in mehreren Zonen stehen, etwa „Inland“ (DE) und
„Deutschsprachiger Raum“ (DE, AT, CH). Schlüssel von
`shipping_zone_country_shop` ist das Paar aus Land und Zone.

- **Regel „engere Zone gewinnt“:** Hat eine Versandart für mehrere Zonen des
  Lieferlands eine Preisstufe, gilt die Zone mit den wenigsten Ländern, bei
  Gleichstand die ältere. `shop_country_zones(iso)` liefert die Zonen eines
  Lands in dieser Reihenfolge; `shop_shipping_candidates` und
  `shop_shipping_select` nehmen sie als `p_zonen` (statt `p_zone`).
- **Vorrang insgesamt:** eigener Kanal vor allen Kanälen, eigene Zone vor
  „alle übrigen Länder“, engere Zone vor weiterer, dann die höchste erreichte
  Gewichts- und Stückzahlstufe.
- **Zonenpflege:** Ein Land wechselt beim Zuordnen nicht mehr die Zone; jede
  Zone braucht mindestens ein Land.
- **Preisanzeige in der Shop-Karte** (`shop_part_shipping_prices`): eine Zeile
  je Gruppe von Ländern mit denselben Zonen, benannt nach der engsten Zone.
  Deckt die Gruppe nicht alle Länder dieser Zone ab, nennt die Zeile ihre
  Länder — „Deutschsprachiger Raum (AT, CH)“.
- **Signaturen** von `shop_shipping_candidates` und `shop_shipping_select`
  haben sich geändert; das Schema entfernt die alten Fassungen.

| Versandart hat Preisstufe für | nach DE | nach AT |
|---|---|---|
| nur „Inland“ | Inland | nicht lieferbar |
| nur „Deutschsprachiger Raum“ | Deutschsprachiger Raum | Deutschsprachiger Raum |
| beide | Inland | Deutschsprachiger Raum |

## PayPal Express (2026-11-19)

Entscheidung P1 (Schritt 6) gab die Lieferadresse fest an PayPal; ein Gast
musste dafür erst das Adressformular der Kasse ausfüllen. Auf solar-spar.de
sprang der Knopf „Direkt zu PayPal“ deshalb nur in das Feld „Name“. Jetzt wählt
der Kunde die Lieferadresse wieder bei PayPal, für Gäste und angemeldete
Kunden — der Versandpreis je Land bleibt trotzdem richtig:

- **Einstieg** (`beginPayment`, `paymentBegin`): `shipping_preference:
  GET_FROM_FILE`. Ein Kunde in der Sitzung ist nicht nötig. Gibt es einen, geht
  die in der Kasse gewählte Adresse als Vorschlag mit; gerechnet wird mit ihrem
  Land, ohne Kunden mit dem im Warenkorb gewählten Lieferland. Der Knopf im
  Warenkorb steht jetzt auch ohne Kunden. In der Kasse geht ein Gast mit leerem
  Formular direkt zu PayPal (`isBlank` in `portal-register.js`); hat er es
  begonnen, wird es wie bisher geprüft und der Gast vorher angelegt.
- **Rückweg** (`endPayment`, `paymentEnd`): Bestellung bei PayPal lesen, Kunde
  und Lieferadresse übernehmen (`paymentExpressCustomer`) — ohne Kunden ein
  Gast mit der PayPal-Anschrift als Rechnungsadresse, mit Kunden die
  Rechnungsadresse, eine gleiche gespeicherte oder eine neue Lieferadresse.
  Dann den Warenkorb für dieses Land rechnen (`paymentExpressTotals`).
- **Betrag gleich:** einziehen, Rechnung, Rechnungsseite — ohne weiteren Klick.
- **Betrag anders** (anderes Lieferland): nichts einziehen, zur Kasse mit
  `?paypal=<Bestellung>`. `<shop-checkout>` zeigt Adresse und neuen Betrag
  (`expressPayment`); „Jetzt kaufen“ ruft `confirmPayment`, das die Bestellung
  bei PayPal anpasst (PATCH des Betrags) und einzieht. Lehnt PayPal den neuen
  Betrag ab, wird nichts eingezogen (`PAYMENT_AMOUNT_CHANGE_FAILED`).
- **Fehler:** Einstieg und Rückweg leiten mit `?payment=<Code>` zur Kasse statt
  eine JSON-Antwort zu zeigen, und schreiben den Fehler samt Antwort von PayPal
  ins Protokoll (`paymentLogError`) — vorher stand dort nichts.
- **Konto zur PayPal-Adresse (2026-12-02):** Gibt es zur E-Mail-Adresse des
  PayPal-Kontos schon ein Kundenkonto und ist niemand angemeldet, gehört die
  Bestellung diesem Konto (`paymentExpressAccount`); bis dahin brach der
  Rückweg mit `ACCOUNT_EXISTS` ab. Der Knopf muss immer zum Kauf führen, ohne
  Zwischenschritt. Die Rechnung steht unter den Belegen des Kontos, die
  Anschrift von PayPal wird seine Lieferadresse. Die Sitzung bleibt
  unangemeldet: `paymentExpressTotals` und `createShopInvoice` bekommen den
  Kunden übergeben, statt ihn aus der Sitzung zu lesen. Ein gesperrtes Konto
  zählt nicht — dann entsteht ein Gast mit derselben Adresse
  (`customerRegister` mit `$adresseVergeben`). Das Gastformular der Kasse
  weist eine vergebene Adresse weiter ab.
  Eine Passwortabfrage in der Kasse („Anmelden und kaufen“ / „Als Gast
  kaufen“) war am selben Tag gebaut und ist wieder entfernt (Entscheidung des
  Betreibers: Die E-Mail-Adresse eines PayPal-Kontos gilt als die des Zahlers).

**Grenzen:** Ob PayPal einen Adressvorschlag bei `GET_FROM_FILE` vorbelegt und
ob es eine Erhöhung des Betrags nach der Freigabe annimmt, ist nur gegen die
Dokumentation gebaut, nicht gegen PayPal geprüft. Ein Gast, dessen Lieferland
nicht beliefert wird, bleibt als Kundenzeile ohne Rechnung zurück (wie bisher
beim Abbruch nach dem Gastformular).

## „Noch … bis versandkostenfrei“ (2026-11-19)

Warenkorb und Kasse nennen, wie viel Warenwert bis zur Freigrenze des Kanals
fehlt (`cart.freeShippingMissing`). `cartTotals` liefert dazu
`free_shipping_missing` (API: `freeShippingMissing`): Freigrenze minus
Bruttowarenwert — nur, wenn die Versandart, mit der gerechnet wird, etwas
kostet und die Freigrenze gelten lässt (`free_shipping_applies`), sonst NULL.
Kein Hinweis also bei Selbstabholung, bei Spedition ohne Freigrenze, ohne
Lieferung in das Land und sobald die Grenze erreicht ist.

**Freigrenze nur für ein Land** braucht kein eigenes Feld: je Land oder Zone
eine eigene Versandart, „Freigrenze gilt“ nur bei der fürs Inland. Beispiel:
„Paket Deutschland“ (Preisstufe nur Zone Inland, Freigrenze gilt) und „Paket
Europa“ (Preisstufe Zone Europa, Freigrenze gilt nicht).

## Postleitzahlgebiete (2026-12-10)

Anlass: Der Lieferant TKM Systemtechnik liefert nur in bestimmte
Postleitzahlen. Die Lösung ist allgemein: Eine Zone kann ein Land auf
Postleitzahlen begrenzen; eine Versandart, die nur für eine solche Zone eine
Preisstufe hat, liefert nur dorthin.

- **Tabelle `shipping_zone_zipcode_shop`** (Zone, Land, `prefix`): je Zeile ein
  Anfangsstück. „15378“ trifft genau diese Postleitzahl, „153“ alle, die so
  beginnen. Keine Zeile zu Zone und Land = das ganze Land, wie bisher. Die
  Zeilen hängen am Land der Zone (Fremdschlüssel auf
  `shipping_zone_country_shop`): verlässt es die Zone, gehen sie mit.
- **Keine Bereiche in der Datenbank.** Die Zonenmaske nimmt Bereiche an
  („15230-15378“) und zerlegt sie beim Verlassen des Felds in Anfangsstücke
  (`src/features/shop/utils/zipcode-prefixes.js`). Ein Bereich gilt nur bei
  gleich langen Ziffernfolgen — „00-001“ (Polen) bleibt eine Postleitzahl.
- **Vergleichsform `shop_zipcode_clean()`:** Großbuchstaben, ohne
  vorangestelltes Länderkürzel („D-“, „LV-“), ohne Leerzeichen und
  Bindestriche. So gilt eine Regel für alle Länder, auch für Postleitzahlen mit
  Buchstaben; dort ersetzt das Anfangsstück den Bereich.
- **Zonen eines Lieferziels:** `shop_destination_zones(land, plz)` —
  Postleitzahlgebiete vor Zonen für das ganze Land, unter mehreren Gebieten das
  mit dem längsten zutreffenden Anfangsstück, dann wie bisher die Zone mit den
  wenigsten Ländern. `shop_country_zones(land)` liefert nur noch Zonen, die das
  Land ganz enthalten.
- **Warenkorb:** `shop_cart_shipping` und `shop_cart_shipping_options` haben
  den vierten Parameter `p_zipcode`. Scheitert der Versand nur an der
  Postleitzahl, lautet der Status `zipcode_missing` (keine angegeben) oder
  `zipcode_not_delivered` (außerhalb des Gebiets); dieselben Gründe stehen an
  der Versandart in der Versandwahl.
- **Woher die Postleitzahl kommt** — immer aus derselben Quelle wie das Land
  (`shopShippingDestination`, `cartShippingDestination`): Adresse aus der
  Kasse, sonst das im Warenkorb gewählte Land mit der dazu angegebenen
  Postleitzahl (`carts_hugoshop.shipping_zipcode`), sonst Standard-Lieferadresse
  bzw. Rechnungsadresse des Kontos. Zahlung (auch PayPal Express nach der
  Rückkehr) und Rechnung rechnen mit der Lieferadresse der Bestellung.
- **Shop-Oberfläche:** Der Warenkorb zeigt unter dem Lieferland das Feld
  „Postleitzahl des Lieferorts“, wenn eine Versandart, die dieser Warenkorb zur
  Wahl hat, im Lieferland eine Preisstufe für ein Postleitzahlgebiet führt
  (`shippingZipcodeAsked`). Warenkörbe, die nur Versandarten für das ganze Land
  betreffen, zeigen das Feld nicht. Übernommen wird mit Knopf oder Eingabetaste über
  `chooseShippingCountry` (Parameter `zipcode`). In der Kasse gilt die
  Postleitzahl der Adresse.
- **Artikelkarte** (`shop_part_shipping_prices`): je Postleitzahlgebiet eine
  weitere Zeile, benannt nach Zone, Land und den ersten Anfangsstücken.
- **Sammelzuweisung:** Eine Versandart mit Anbieter lässt sich in der Ansicht
  „Versandarten“ allen Artikeln dieses Lieferanten zuordnen oder wieder nehmen
  (`assignShopShippingVendorParts`, `shop_shipping_vendor_parts`). Zugeordnete
  Artikel lassen nur noch ihre zugeordneten Versandarten zu.

Grenzen:

- Die Produktseite ist statisch und kennt die Postleitzahl des Besuchers nicht;
  ob geliefert wird, zeigt erst der Warenkorb.
- Für die Veröffentlichung genügt weiterhin eine Preisstufe in irgendeiner
  Zone: Ein Artikel mit nur einer gebietsbeschränkten Versandart wird
  veröffentlicht, ist außerhalb des Gebiets aber nicht bestellbar.
- eBay kennt keine Positivliste von Postleitzahlen; dort bleibt die
  Versandrichtlinie maßgeblich.

| Lieferziel | Versandart nur mit Preisstufe im Gebiet | Versandart mit Preisstufe „Inland“ |
|---|---|---|
| Postleitzahl im Gebiet | wählbar, Preis des Gebiets | wählbar |
| Postleitzahl außerhalb | „Nicht für diese Postleitzahl“ | wählbar |
| keine Postleitzahl | „Bitte Postleitzahl angeben“ | wählbar |
