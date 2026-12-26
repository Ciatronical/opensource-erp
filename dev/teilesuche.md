# Online-Teilesuche (LxCars)

Im Auftrag eine Teilenummer eingeben, alle Lieferanten mit „Onlinesuche“ werden
gleichzeitig gefragt. Schalter: Firmenkonfiguration → Funktionen →
„Online-Teilesuche“ (`defaults_oserp.feature_part_search`, nicht gesetzt = an). Sie gehört zur Erweiterung LxCars;
ohne sie lehnt jeder Aufruf mit `PART_SEARCH_DISABLED` ab.

## Ablauf einer Suche

Gesucht wird mit Teilenummer (oder Bezeichnung), „gebraucht bis“ und Menge. Die Teilenummer
muss mindestens drei Zeichen haben. Als Nummer gilt ein Text mit einer Ziffer und ohne Wort
von sechs oder mehr Buchstaben; alles andere („Bremsscheibe 288 mm“) ist eine Bezeichnung.

| Stufe | Wer | Wann |
|-------|-----|------|
| 1 | eigener Bestand und alle Lieferanten (Quellen mit `stage` 1), gleichzeitig | immer bei einer Teilenummer |
| 2 | eBay und weitere Shops (Quellen mit `stage` 2) | wenn Stufe 1 keinen Treffer hat |
| 3 | Claude mit Websuche (Quelle `ai`) | läuft mit Stufe 2 gleichzeitig, wenn für die KI ein Schlüssel hinterlegt und die externe KI erlaubt ist (`done.ai_possible`) |

Ein Treffer (`partSearchOfferHelps`) ist ein Angebot, das

1. nicht als „nicht lieferbar“ erkannt ist,
2. die gesuchte Menge deckt (siehe „Lieferzeit“) und
3. rechtzeitig ankommt; ist die Ankunft unbekannt, zählt es nur, wenn das Portal das Teil
   ausdrücklich als lieferbar ausweist.

Bestand 0, „nur 2 von 4 Stück“, „zu spät für den gewünschten Tag“ und ein Angebot ohne jede
Angabe sind also kein Treffer. Der eigene Bestand zählt, wenn er für die Menge reicht
(`onhand >= qty`). Die gefundene Nummer muss der gesuchten nicht gleichen: zu einer
Originalnummer zeigen die Portale Vergleichsteile anderer Marken, das sind echte Treffer.

**Wann die Suche von selbst weitergeht.** Hat Stufe 1 keinen Treffer, startet der Server im
selben Strom die Stufen 2 und 3. Gibt es keine Shops, läuft nur die KI; ist die KI nicht möglich (kein Schlüssel oder nicht erlaubt),
laufen nur die Shops; bei einer Bezeichnung läuft nur die KI. Sucht in Stufe 1 auch der Browser
des Benutzers (Quelle mit `engine = 'client'`, siehe „Suche im eigenen Browser“), weiß der Server
nicht, ob er etwas Lieferbares gefunden hat. Dann endet der Lauf mit `done.pending` (`web` oder
`ai`), und die Suchkarte holt die Stufe über den Parameter `from` nach, sobald der Browser fertig
ist und auch nichts Lieferbares hat. Der Benutzer kann die Stufen auch selbst wählen: „Auch bei
eBay“ ruft `from = 'web'` (Shops und KI zugleich), „Claude fragen“ ruft `from = 'ai'`; beide
überspringen Stufe 1.

**Grund-Zeile.** Ist die Suche von selbst weitergegangen, nennt die Karte den Grund (`stageWhy.*`):
`none` (nichts gefunden), `error` (alle Lieferanten nicht erreichbar), `unavailable` (alles nicht
lieferbar), `short` (Menge nicht gedeckt), `late` (zu spät) oder `unclear`. Sie bestimmt ihn beim
ersten Ereignis `stage` aus den Zeilen der Stufe 1 in dieser Reihenfolge; er bleibt bis zur
nächsten Suche stehen. Der Satz nennt nur die Stufen, die wirklich laufen (`stageWhere`: Shops,
KI oder beide). Wählt der Benutzer die Stufe selbst, gibt es keinen Grund.

Die Lieferanten haben eine Reihenfolge (`part_search_sources_lxcars.priority`, im Dialog
„Lieferanten“ mit den Pfeilen ▲▼ änderbar, `sortPartSearchSources`). Gefragt werden alle
zugleich — die Reihenfolge bestimmt nicht, wer zuerst gefragt wird, sondern in welcher Folge
die Karten und die Angebote stehen und wer bei gleichem Rang den Vorzug bekommt.

**Sortierung** (`sorted` und `groupOf` in `part-search.section.card.vue`), gerechnet mit der
eingetragenen Menge:

1. Gruppe: eigener Bestand, der reicht (0), lieferbar und rechtzeitig (1), lieferbar mit
   unbekannter Ankunft (2), zu spät oder die Menge reicht nicht (3), nicht lieferbar (4)
2. darin die gesuchte Nummer (`exact`) vor ähnlichen
3. darin die Stufe (Lieferant vor Shop vor KI; eigene Teile zuletzt), dann die Reihenfolge der Lieferanten
4. erst dann der Preis: Preis plus Versand geteilt durch die Menge (der Versand gilt je Bestellung)

Nicht lieferbare Angebote sind eingeklappt, solange es andere gibt.

**Empfehlung.** Das Schild „Empfehlung“ gibt es erst, wenn die Suche vollständig durch ist:
alle Lieferanten, Shops, die Suche im eigenen Browser und die KI haben geantwortet. Ein Abbruch
(Stopp, abgerissene Verbindung) oder ein Fehler gilt nicht als Ende; dann gibt es keine
Empfehlung, auch wenn der Benutzer danach von Hand „Auch bei eBay“ wählt, bis eine neue Suche
beginnt. Fehler eines einzelnen Lieferanten verhindern die Empfehlung unter den übrigen nicht.
Bei einer Nummer prüft die Karte, sobald es eine Zeile mit der gesuchten Nummer (`exact === true`)
gibt, nur die erste Zeile, die nicht „Andere Nummer“ ist; sie trägt das Schild, wenn sie in Gruppe 0
oder 1 liegt. Ist sie nicht rechtzeitig lieferbar, bekommt keine Zeile die Empfehlung. Bei einer Bezeichnung ist es die erste Zeile
in Gruppe 0 oder 1. Zeilen mit `exact === false` bekommen „Andere Nummer“, sobald die Liste auch
eine Zeile mit der gesuchten Nummer enthält (der Übernehmen-Dialog warnt dann); Zeilen ohne
`exact` (KI) zählen weder als gesucht noch als andere. Der bevorzugte Lieferant gewinnt also auch
gegen einen billigeren, solange er die Menge rechtzeitig liefert; kommt er zu spät oder hat er zu
wenig, rückt der nächste nach. Menge und „gebraucht bis“ rechnen nach der Suche sofort neu.

**KI.** Die Ergebnisse der zweiten und dritten Stufe tragen ihre Adresse. Unter dem Block der KI
stehen die Fundstellen der Websuche als Verweise (`sources` im Ereignis der Quelle `ai`: höchstens
8, nur http/https, jede Seite einmal gezählt nach Host, Pfad und Query, Adressen über 500 Zeichen
und Benutzerangaben in der Adresse fallen weg). Angebote der KI, deren Seite in keiner Fundstelle
steht, fallen weg. Ist die KI nicht möglich (`done.ai_possible` falsch: kein Schlüssel oder externe KI nicht erlaubt), sagt die
Suchkarte das, sobald nichts Brauchbares (keine Zeile in Gruppe 0 oder 1) gefunden wurde, und nennt
den Reiter der Firmenkonfiguration. Eine Bezeichnung („Bremsscheiben vorne“) geht direkt an Claude,
zusammen mit den Fahrzeugdaten ohne Kennzeichen, FIN und Halter. Zurück kommen Teilenummern, die sich
per Klick bei den Lieferanten suchen lassen.

**Gebraucht bis und Menge.** Die Suchkarte fragt „gebraucht bis“ (sofort, zu morgen, in n Tagen —
höchstens 60, so weit reicht der Kalender) und die Menge (1 bis 999; der Server nimmt 1 bis 9999
und rundet kaufmännisch, 2,5 wird 3, 0,4 wird 1, Unlesbares wird 1; die Oberfläche ist bewusst
enger). `searchPartsOnline` und `readPartSearchCapture` bekommen den Tag als `needed` und die Menge
als `qty`. Vorbelegt ist „gebraucht bis“ aus dem Liefertermin des Auftrags: überfällig oder heute →
sofort, morgen → zu morgen, sonst in n Tagen; ohne Liefertermin gilt die letzte Wahl des Benutzers
(wird mit kurzer Verzögerung gespeichert), ohne sie „zu morgen“. Maßgeblich ist der letzte Arbeitstag auf oder vor dem Liefertermin. Die Menge wird nicht gemerkt. Ohne Kalender (Schema
noch nicht aktualisiert) gibt es kein „gebraucht bis“. Beim Übernehmen gilt der Tag, der gerade
eingestellt ist.

**Aufruf.** `searchPartsOnline` antwortet zeilenweise (NDJSON), je Quelle eine Zeile, sobald sie
fertig ist: `start`, `source`, `stage`, `done`. Quellen, die im Browser des Benutzers abgefragt
werden, laufen daneben über die Erweiterung (siehe „Suche im eigenen Browser“).

## Dateien

| Ort | Inhalt |
|-----|--------|
| `backend/api/part_search/part_search.php` | Aufrufe der Suche, Quellen, Treffer-Regel, Ankunft der Angebote |
| `backend/api/part_search/lib/engine.php` | gleichzeitiger Abruf (curl_multi), Vorlagen, Netzsperre, Weiterleitungen |
| `backend/api/part_search/lib/source.php` | Ablauf einer Quelle: Sitzung, Anmeldung, Suche |
| `backend/api/part_search/lib/extract.php` | Angebote aus JSON oder HTML lesen, Texte der Portale deuten (Verfügbarkeit, Bestand, Zeitangaben) |
| `backend/api/part_search/lib/learn.php` | Rezept aus einer Aufzeichnung ableiten, Gegenprobe |
| `backend/api/part_search/lib/ai.php` | Claude-Websuche, Fundstellen |
| `backend/api/part_search/basket.php` | Bestellkorb: Aufrufe, gerechnet wird in der Datenbank |
| `backend/portal-runner/part-search.mjs` | Chrome ohne Fenster: einrichten und suchen |
| `backend/browser-extension/` | Erweiterung für Chrome/Edge und Firefox (`firefox/`): `pilot.js` (bedient die Seite), `search.js` (Suche), `cart.js` (Warenkorb füllen), `content.js` (Brücke zur OSERP-Seite), `bar.js`, `background.js` je Browser; wird als ZIP ausgeliefert |
| `backend/api/part_search/lib/extension.php` | schneidet die Erweiterung beim Herunterladen auf die Adresse der Installation zu |
| `backend/cli/part-search-extension-sign.php`, `backend/api/part_search/lib/amo.php` | Firefox-Erweiterung bei Mozilla signieren lassen (nur Befehlszeile) |
| `backend/webhook/part-search-extension.php` | liefert die signierte Datei und das Aktualisierungs-Manifest aus, ohne Sitzung |
| `src/features/part-search/` | Oberfläche: `components/` (Suchkarte, Bestellkorb, Dialoge), `composables/usePartSearch.js` (Suche, Erweiterung, `EXTENSION_MIN`) und `usePartSearchBasket.js` (Korb, Sitzung, Rechnung im Browser), `locales/de.json` und `en.json` |
| `tools/part-search-data-version.php` | stempelt die CSV-Daten, damit geänderte Muster bestehende Datenbanken erreichen |
| `tools/part-search-hint-patterns.php` | baut die drei zusammengesetzten Muster (Vorbestellung; Jahreszeit, Ereignis und Werk; Bedingung) aus Wortlisten und trägt sie in die CSV ein |
| `tests/part_search/` | nachgebaute Portale samt nachgebauter KI, Tests (siehe „Test“) |

Tabellen (`backend/upstall/lxcars/company_schema.sql`): `part_search_sources_lxcars`
(Quellen mit Zugang, Rezept, Reihenfolge, Mindestbestellwert, Lieferzeit, Bestellschluss),
`part_search_presets_lxcars` (offizielle Schnittstellen), `part_search_hints_lxcars`
(Erkennungsmuster, Reihenfolge = Vorrang), `part_search_basket_lxcars` (Bestellkorb).

Presets und Muster kommen aus `company_data/*.csv`. Der Upstall füllt eine Tabelle nur,
solange sie leer ist. Damit Änderungen an den CSV-Dateien bestehende Datenbanken trotzdem
erreichen, trägt jede Zeile in der Spalte `version` den Stand der Datei; das Schema löscht
Zeilen mit anderem Stand, danach spielt der Upstall die Datei neu ein. **Nach jeder Änderung
an einer der beiden CSV-Dateien:**

```bash
php tools/part-search-data-version.php           # Stand neu stempeln (CSV und Schema)
php tools/part-search-data-version.php --check   # nur prüfen; läuft auch in tests/part_search/run.php
```

Ohne Stempel meldet `run.php` genau eine gescheiterte Prüfung, und die Muster erreichen die
Firmen-Datenbanken nicht. Im Schema steht kein nacktes `?` (jsonb-Operator): der Updater führt die
Anweisungen über PDO aus und läse es als Platzhalter — `jsonb_exists()` nehmen.

## Einrichten

Alle drei Wege liefern eine Aufzeichnung, aus der `partSearchLearn()` das Rezept ableitet:

1. **Automatisch:** Chrome auf dem Server meldet sich an und sucht die Testnummer.
2. **Browser-Erweiterung:** Der Benutzer macht es einmal vor. Es gibt zwei Fassungen, die
   Oberfläche liefert die zum Browser passende aus (`downloadPartSearchExtension`, Parameter
   `browser`). Chrome und Edge schneiden über `chrome.debugger` mit und laden den entpackten
   Ordner; Firefox kennt das nicht, liest über `webRequest`/`filterResponseData` mit und lädt
   die ZIP-Datei unausgepackt als temporäres Add-on (bleibt bis zum Schliessen von Firefox —
   dauerhaft geht es nur mit einer von Mozilla signierten Datei, siehe „Firefox: dauerhaft
   installieren“). Gemeinsam sind `content.js`
   (Brücke zur OSERP-Seite) und `bar.js` (Leiste im Portal); beide Fassungen liefern dieselbe
   Form der Aufzeichnung.
3. **HAR-Datei** aus den Entwicklerwerkzeugen.

Danach die Gegenprobe (`partSearchProve`): erst die Testnummer, dann eine erfundene
Nummer. Nimmt das Portal nur die aufgezeichnete Nummer an (im Browser berechnete
Prüfsumme), läuft die Quelle über Chrome (`engine = 'browser'`, einige Sekunden
langsamer). Die Aufzeichnung wird nicht gespeichert.

## Rezept

```json
{
  "version": 1,
  "steps": [
    { "id": "s0", "role": "login", "method": "GET", "url": "https://…/login",
      "extract": [{ "var": "v1", "from": "html", "expr": "//input[@name='_csrf']/@value" }] },
    { "id": "s1", "role": "login", "submit": true, "method": "POST", "url": "https://…/login",
      "body": "_csrf={{v1|url}}&user={{username|url}}&pass={{password|url}}" },
    { "id": "s2", "role": "search", "method": "GET", "url": "https://…/search?q={{partnumber|url}}", "expect": "json" }
  ],
  "result": [
    { "step": "s2", "type": "json", "rows": ["items", "*"],
      "fields": { "number": ["index"], "price": ["price", "net"], "availability": ["stock"] } }
  ]
}
```

- Platzhalter: `username`, `password`, `partnumber`, `now`, `now_ms`, Zugangsfelder
  der Vorlage, `vars` und alles aus `extract` (`json`, `html`, `regex`, `cookie`, `header`, `url`).
- Weiterleitungen folgt der Abruf selbst (siehe „Weiterleitungen und Cookies“). Ein Schritt ist deshalb immer der Anfang einer
  Weiterleitungskette, ausgewertet wird die Antwort an ihrem Ende. `extract` mit `from: "url"`
  liest aus der Adresse am Ende der Kette, auch hinter „#“ — so kommt bei Anmeldung über
  einen getrennten Anmeldedienst das Token zurück (`…/callback#access_token=…`).
- Antworten im Format JSON:API: Verweise auf Einträge unter `included` werden vor dem
  Auslesen aufgelöst (`partSearchJsonApi`), die Bezeichnung steht dann wie ein Feld am Artikel.
- Filter: `url`, `json`, `b64`, `compact` (nur Buchstaben und Ziffern, groß), `lower`.
- Felder: `number`, `brand`, `description`, `price`, `list_price`, `currency`, `shipping`,
  `availability`, `delivery`, `condition`, `url`, `image`, `key`.
- Ein zweiter `result`-Block ergänzt Preis oder Bestand über das gemeinsame Feld `key`.
- `gross`, `vat`, `currency` stehen in `options` der Quelle. Angezeigt wird netto in EUR,
  umgerechnet mit dem Tageskurs der EZB. Das Feld `shipping` eines Angebots ist immer netto
  (auch bei Brutto-Portalen und Angeboten der KI).

## Weiterleitungen und Cookies

`engine.php` verfolgt Weiterleitungen selbst; jedes Ziel durchläuft die Netzsperre (höchstens
`PART_SEARCH_MAX_REDIRECTS` = 8; danach gilt die letzte Antwort). Zugangsangaben dürfen nur an den Ursprung, bei dem sie gelten:

- **Ursprung** ist Schema, Host und Port (`partSearchOrigin`, klein geschrieben, Standardport
  ergänzt). Schon der Wechsel von `http` auf `https` desselben Hosts ist ein fremder Ursprung.
  Deshalb Quellen immer mit `https://` eintragen: eine Quelle mit `http://` verliert bei der
  Weiterleitung auf `https` ihre Kopfzeilen.
- **Am fremden Ursprung** bleiben nur `accept` und `accept-language` (`PART_SEARCH_FOREIGN_HEADERS`,
  eine Erlaubnisliste: kein Name einer Kopfzeile wird bewertet, denn jede andere kann ein Schlüssel
  sein, gleich wie sie heißt), und die Anfrage wird zum einfachen Abruf ohne Körper — auch bei
  307 und 308. Am gleichen Ursprung bleibt alles wie es war (307 und 308 behalten Methode und Körper).
- **Cookies** folgen der Regel der Browser (RFC 6265): sie gelten je Host, nicht je Port. Das ist
  eine bewusste Abweichung vom Ursprung der Kopfzeilen: zwei Portale auf demselben Host mit
  verschiedenen Ports teilen ihre Cookies.
- Die KI-Anfrage (`no_redirect`) folgt gar keiner Weiterleitung; ihr Schlüssel geht nur an die
  eine Adresse.

## Browser-Weg

Portale, die Abrufe ohne Browser abweisen (Cloudflare vor dem Portal) oder Werte im Browser
berechnen, laufen über `backend/portal-runner/part-search.mjs`:

- Die Cookies eines Laufs liegen verschlüsselt in `session` (`{"browser": […]}`). Gilt die
  Sitzung beim nächsten Suchen noch, entfällt die Anmeldung. Zeigt ein Portal das Suchfeld
  schon ohne Anmeldung (`recipe.open`), wird bei leerem Ergebnis einmal frisch angemeldet.
- Beim Suchen wartet der Lauf nur auf die Antworten mit den Treffern (`expect`, die
  `match`-Werte aus `result`), nicht auf Ruhe im Netz.
- Fenster, die sich nach der Anmeldung über die Seite legen, werden geschlossen; getippter
  Text wird geprüft.
- Status `bot_blocked`: Das Portal hat den Lauf als automatischen Zugriff abgewiesen
  (Antwortkopf `cf-mitigated: challenge`). Das wird nicht umgangen — kein Verschleiern des
  Browsers, kein Lösen von Prüfungen. Solche Lieferanten gehen über ihre offizielle
  Schnittstelle (`part_search_presets_lxcars`) oder über die Suche im eigenen Browser. Wie
  nach `login_failed` fragt die Suche die Quelle danach nicht mehr von selbst.

Stand der drei ersten Lieferanten (eine Momentaufnahme vom 2026-12-24, mit echten Zugängen geprüft;
den aktuellen Stand zeigen die Lieferantenmaske und ihr Testknopf): Inter-Team läuft
über einzelne Anfragen (rund 1 s), Hart nur über den Browser (Cloudflare weist Abrufe ohne
Browser ab; etwa 7 s mit bestehender Sitzung), der Katalog von Inter Cars
(`pl.e-cat.intercars.eu`) weist auch den Browser ohne Fenster ab → über die IC API oder die
Suche im eigenen Browser (mit dem echten Katalog noch nicht geprüft).

## Suche im eigenen Browser

Für Portale, die auch den Browser auf dem Server abweisen (`bot_blocked`): `engine = 'client'`.
Die Erweiterung schlägt die Nummer im Browser des Benutzers nach, in dem er beim Lieferanten
angemeldet ist. Der Server kennt für diese Quelle weder Sitzung noch Passwort und fragt das
Portal nie selbst.

| Schritt | Wo |
|---------|----|
| Karte der Quelle trägt `client` = `{url, expect, page}` (`partSearchClientJob`) | `searchPartsOnline`, Ereignisse `start` und `stage` |
| Tab im Hintergrund öffnen, Suchfeld finden, Nummer eintragen, Antworten mitlesen, Tab schliessen | `search.js` (Ablauf), `pilot.js` (in der Seite), `background.js` je Browser |
| Mitschnitt an den Server, Angebote mit dem Rezept herauslesen | `readPartSearchCapture` → `partSearchBrowserOffers` |

- **Einrichten:** Lieferantenmaske → „Einmal vormachen“ → „Im eigenen Browser suchen“. Die
  Erweiterung sucht die Testnummer und schneidet dabei alles mit (`learn`);
  `learnPartSearchSource` mit `capture` lernt daraus nur die Stellen mit den Angeboten
  (`result`, keine `steps`). Gegenprobe: dasselbe Rezept muss die Angebote aus dem Mitschnitt
  wieder herauslesen.
- **Was den Browser verlässt:** Adresse, Status und Inhalt der Antworten; beim Suchen nur die
  Antworten, die das Rezept braucht. Anfragekopf und Cookies bleiben in der Erweiterung
  (`oserpSearchEntries`).
- **Stufen:** siehe „Ablauf einer Suche“ (`done.pending`).
- **Zustände:** `extension_missing` und `extension_old` (nur in der Oberfläche, mit Anleitung
  zum Laden; `extension_old` gilt für die Suche ebenso wie für den Warenkorb, siehe „Version der
  Erweiterung“), `portal_login` (Anmeldemaske oder Sicherheitsprüfung statt Suchfeld — die
  erledigt der Benutzer selbst im Portal, die Erweiterung tippt dort nichts ein),
  `search_field_missing`. Diese Quellen werden nach einem Fehler nicht gesperrt.
- **Chrome und Edge** zeigen während jeder Suche kurz die Leiste „… hat mit dem Debuggen
  dieses Browsers begonnen“: dort liest die Erweiterung über `chrome.debugger` mit. Firefox
  liest über `webRequest` und zeigt nichts.
- **Jeder Arbeitsplatz** braucht die Erweiterung. In Firefox bleibt sie als temporäres Add-on
  nur bis zum Schliessen; dauerhaft geht es mit einer von Mozilla signierten Datei
  (AMO, nicht gelistet), siehe „Firefox: dauerhaft installieren“.
- Die Erkennung des Suchfelds steht zweimal im Code: `pilot.js` und `findField` in
  `portal-runner/part-search.mjs`. Änderungen an beiden Stellen nachziehen.
- Die Aktionen `type` und `submit` füllen und schicken nur Suchformulare; was als Suchformular
  gilt, steht unter „Formulare der Suche“.

## Lesen der Texte

Portale nennen Verfügbarkeit, Bestand und Lieferfristen als Freitext („Auf Lager“, „1 Stück in
der Filiale, für Morgen >10 Stück“, „lieferbar ab KW 3“). `lib/extract.php` macht daraus
Angebote mit `available` (ja, nein oder unbekannt), `stock` (Bestand) und `tiers` (Staffeln: wann
wie viele Stück). Die Muster stehen als Zeilen in `part_search_hints_lxcars`
(`company_data/part_search_hints_lxcars.csv`: `id`, `field`, `pattern`, `value`, `version`), nicht im
Code. Innerhalb eines Feldes ist die Reihenfolge der Zeilen der Vorrang. **Leitsatz: im Zweifel
unbekannt, nie „lieferbar“ aus einem unklaren Text.** Gelesen werden die ersten 2000 Zeichen des
bereinigten Textes (`partSearchReadable`: Tags und Entitäten aufgelöst, geschützte Leerzeichen
und Zeilenwechsel zu Leerzeichen), je Feld höchstens 50 Treffer; ein Text aus Zehntausenden
Wiederholungen bleibt so schnell.

Felder, nach Aufgabe:

| Aufgabe | Felder |
|---------|--------|
| Verfügbarkeit | `available_no`, `available_yes`, `available_unknown`, `available_until`, `available_no_softener`, `negation`, `clause_end`, `restriction` |
| Bestand | `stock_skip` (Stellen, an denen eine Zahl keine Menge ist), `stock_qty` (Menge am Lagerwort, Gruppe `q`), `qty_at_most` (Obergrenze: „< 5 Stück“), `range_upper` (obere Grenze einer ausgeschriebenen Spanne) |
| Menge, die kein Bestand ist | `unknown_qty_word` (Wort für Ware, die nicht beim Händler liegt), `unknown_qty_before`, `unknown_qty_after` (die Menge davor und dahinter, Gruppe `q`) |
| Zeitangaben | `when` (Wörter wie „morgen“, Wert = Tage), `when_span`, `when_hours`, `when_date`, `when_weekday`, `when_week`, `when_month`, `when_month_prep`, `when_quarter`, `when_relative`, `when_from`, `when_skip_before`, `when_skip_after`, `when_hours_skip_before` |
| Lieferung oder Wiederkehr | `when_dispatch`, `when_arrival`, `when_delivery_word`, `when_restock_word`, `when_restock_weak`, `when_restock_subject`, `when_after_negation`, `when_delivery_stop`, `when_stop_aside` |
| Staffelmengen | `tier_qty`, `tier_qty_bare`, `tier_gap_prep`, `tier_source` (eigenes Lager oder weitere Ware vor einer Zeitangabe ohne Menge) |
| Felder erkennen (Einrichten, Rezept) | `login_username`, `login_password`, `number`, `number_label`, `key`, `brand`, `description`, `price`, `list_price`, `price_text`, `currency`, `currency_text`, `shipping`, `availability`, `delivery`, `condition`, `url`, `image` |

**Verfügbarkeit** (`partSearchAvailability`, `partSearchNegation`, `partSearchClauseStart`):

- Ein Satzteil endet an Punkt, Komma, Semikolon, „!“, „?“, senkrechtem Strich, Gedankenstrich und
  „ - “ (`clause_end`); Abkürzungspunkte („ca.“, „inkl.“, „z. B.“) und Zahlen mit Punkt oder Komma
  beenden ihn nicht.
- Eine Verneinung (`negation`: nicht, kein, nie, not, no, nich, n’t …) gilt im selben Satzteil, wenn sie
  eines der letzten vier Wörter vor dem Wort für lieferbar ist, also mit höchstens drei Wörtern
  dazwischen („Kein Artikel auf Lager“, „nicht bei uns auf Lager“).
  Ausnahmen: „nicht nur“, „nicht mehr lange“, „not for long“ und die Untergrenzen „nicht weniger als“,
  „not less than“, „not fewer than“, „no less than“, „no fewer than“, „nie mniej niż“ („Nicht weniger als
  5 Stück auf Lager“ sind mindestens fünf). Ein verneintes Wort für lieferbar
  verneint auch spätere im selben Satzteil. Umgekehrt ist „nicht ausverkauft“ lieferbar.
  Ein negatives Zeichen schlägt ein positives („Auf Lager. Nicht lieferbar“ ist nicht lieferbar);
  sind alle Stellen für lieferbar verneint, ist das Teil nicht lieferbar.
- Eine Beschriftung mit Wert („Lieferbar: nein“, „Vorrätig: 0“, „Verfügbare Menge: 0“, „On hand: 0“,
  „In stock: No“) ist nicht lieferbar, auch mit Mengenwort dazwischen. Werte wie keine, nil, nie,
  leer, out, n/a und Strich zählen nur nach Doppelpunkt oder Gleichheitszeichen („Auf Lager, keine
  Rückgabe“ bleibt lieferbar). **„No“ hinter einer Beschriftung ist immer ein Nein**, mit oder ohne
  Punkt und gleich, was dahinter steht (meist die nächste Tabellenzelle: Preis, Menge, Frist):
  „In stock: No. 5,99 €“, „Available: No. 12.01.2027“, „Lieferbar: No. 5“, „Lagerbestand No. 5“ sind
  nicht lieferbar und nie sofort. Nur als Nummer an einem Hauptwort ist „No.“ kein Nein: die
  Beschriftung ist „Lager“ oder „Stock“ (nicht „in stock“, nicht „Lagerbestand“), ohne Doppelpunkt
  oder Gleichheitszeichen, dann „no.“ und eine Zahl („Lager No. 5“, „Stock no. 12“ sind unbekannt;
  „Auf Lager (Lager No. 5)“ ist lieferbar ohne Bestand 5). „0 Stück auf Lager“ und „0x auf
  Lager“ sind nicht lieferbar; eine Menge 0 neben einer Menge über 0 („0 Stück für Morgen >10
  Stück“) bedeutet nicht „nicht lieferbar“. „Verfügbarkeit“ allein ist eine Beschriftung, kein Zeichen.
- Unbekannt (`available_unknown`) bleiben „auf Anfrage“, „Bestellware“, „on request“,
  „nach/auf Vorbestellung“, „pre-order“, „backorder“, „Verfügbar: keine Angabe / k. A. / unbekannt /
  unknown / n/a“ und eine bloße Lieferzeit („Lieferzeit 2-3 Werktage“ sagt nichts über den Bestand;
  die Ankunft kommt trotzdem als Staffel). Auslaufartikel bleibt unbekannt.
  Steht „auf Bestellung“, „auf Anfrage“, „nach Rücksprache“, „to order“, „on request“, „na zamówienie“ oder
  „Bestellware“ unmittelbar hinter dem Lieferwort – in Klammern, hinter Doppelpunkt oder Gedankenstrich, hinter
  Komma oder Schrägstrich nur am Ende des Satzteils –, ist das Ganze eine Aussage und unbekannt: „Verfügbar
  (auf Bestellung)“, „Lieferbar – auf Anfrage“, „Verfügbar: Bestellware“, „Lieferbar, auf Bestellung“. Ein
  verneintes, vergangenes oder mit 0 gezähltes Lieferwort bleibt, was es ist („Nicht lieferbar (auf Anfrage)“
  und „0 verfügbar (auf Bestellung)“ sind nicht lieferbar, „nicht nur auf Anfrage lieferbar“ bleibt unbekannt);
  steht ein anderes Wort dazwischen oder ein Lager-Wort davor, bleibt es lieferbar („Lieferbar (Preis auf
  Anfrage)“, „Auf Lager (auf Bestellung weitere)“).
  Eine Vorbestellung zusammen mit einem Wort für lieferbar ist unbekannt, nie sofort, ebenso
  „lieferbar ab Frühjahr“, „lieferbar nach Wareneingang“, „lieferbar ab Werk“ und „Benachrichtigen,
  wenn verfügbar“ (siehe unten „Vorbestellung, Jahreszeit, Werk und Bedingung“). „Keine Angabe“
  verschluckt kein Nein: die
  Zeile für „keine Angabe / unbekannt“ löscht vor der Beschriftung nur eine geschlossene Liste
  harmloser Wörter („sofort“, „aktuell“, „derzeit“, Artikel, Verhältniswörter) und ein Wort für
  lieferbar mit Verhältniswort, nie ein Wort für „nicht lieferbar“: „Ausverkauft Verfügbar: keine
  Angabe“ bleibt nicht lieferbar, „Sofort verfügbar: keine Angabe“ ist unbekannt ohne Staffel. „Zuletzt / war / ostatnio
  lieferbar“ und „lieferbar bis <vergangener Tag>“ sind unbekannt (`available_until`).
- Nicht lieferbar sind „bald / demnächst / in Kürze / wkrótce / soon verfügbar“ und „coming soon“
  (auch mit Füllwörtern dazwischen); steht eine Zeitangabe dabei, ergibt es eine Staffel ohne Menge
  (wie bei Wiederverfügbarkeit). Abschwächer (`available_no_softener`: fast, beinahe, bald, almost,
  nearly, soon) unmittelbar vor „ausverkauft“ heißen: noch zu haben („Fast ausverkauft, noch 3 auf
  Lager“, mit dem Bestand, wenn genannt). Sie gelten nur ohne Satzzeichen dazwischen und nicht mit „immer“.
- Eine Lieferbeschränkung (`restriction`: „nach Österreich“, „an Packstationen“, „auf Inseln“,
  „for delivery to Austria“, „do Austrii“) sagt nichts über den Bestand: allein ergibt sie unbekannt,
  neben einem positiven Zeichen („Auf Lager. Nicht lieferbar nach Österreich“) bleibt es lieferbar.
  Ein Ziel oder eine Versandart, die nicht in `restriction` steht, lässt das Teil nicht lieferbar;
  wer ein neues Ziel braucht, ergänzt die CSV.
- „kann nicht geliefert werden“ ist nicht lieferbar. „Variante B ausverkauft“ oder „nicht verfügbar
  in Rot“ neben „auf Lager“ gelten bewusst als nicht lieferbar (sichere Richtung).

**Vorbestellung, Jahreszeit, Werk und Bedingung** sind drei Regeln des Feldes `available_unknown`, die zu
lang sind, um sie von Hand zu pflegen: 121 (Vorbestellung), 191 (Jahreszeit, Ereignis, Werk) und 192
(Bedingung). Die Zahl ist die Spalte `id`, nicht die Zeilennummer der Datei.
`tools/part-search-hint-patterns.php` baut sie aus Wortlisten (`partSearchHintWords()`). Benannte
Bausteine stehen nur einmal im Muster (`(?(DEFINE)…)`) und werden mit `(?&name)` aufgerufen;
ausgeschrieben wäre das Muster zu groß, die Suche würde es nicht übersetzen. **Diese drei Regeln nie in
der CSV ändern.** Ein neues Wort kommt in die passende Liste, ein Text mit diesem Wort in
`tests/part_search/lesarten.php`, dann:

```bash
php tools/part-search-hint-patterns.php --write   # trägt die Muster in die CSV ein
php tools/part-search-data-version.php            # danach stempeln
php tools/part-search-hint-patterns.php           # prüft nur: passt die CSV zum Skript? (läuft auch in run.php)
php tests/part_search/mutation.php                # hat jedes Wort der Listen einen Text, in dem es zählt?
```

`--write` liest jede neue Zeile vor dem Schreiben zurück, einmal so wie das Update (`fgetcsv` mit
Rückstrich als Fluchtzeichen) und einmal so wie die Tests (ohne Fluchtzeichen). Ergibt eines davon
andere Spalten, schreibt es nichts und endet mit 1, ebenso bei einer Datei mit Windows-Zeilenenden.

Regel 121 liest eine Vorbestellung (Vorbestellung, vorbestellbar, Vorbestellartikel, pre-order,
back-order, Vormerkung, Vorverkauf, presale, przedsprzedaż; auch „Pre-Order-Artikel“, „Vor-Bestellung“,
„Pre order“ und „back order“): „Lieferbar auf Vorbestellung“ sagt nicht, dass die Ware jetzt da ist.
Überlesen werden nur die Wörter für lieferbar und für sofort, die zu dieser Aussage gehören, mit einem
Etikett davor als Einheit („Lager: lieferbar“, „Verfügbarkeit: ja“). Das Vorbestellwort und alle
Trennzeichen bleiben stehen; was übrig ist, lesen die anderen Regeln wie sonst, und ohne Lieferwort ist
das unbekannt. Zur Aussage gehört ein Lieferwort,

- das vor der Vorbestellung steht: im selben Satzteil mit höchstens acht Wörtern dazwischen und ohne
  Verneinung („Verfügbar nur noch als Vorbestellung“, „Available via pre-order only“), vor einem Strich
  („Lieferbar – jetzt nur auf Vorbestellung“) oder vor einem Komma oder Satzende, wenn der nächste
  Satzteil nur die Vorbestellung nennt („Verfügbar, nur Vorbestellung“, „Lieferbar. Nur auf
  Vorbestellung.“). Ein Bindewort oder ein Hinweiswort darf ihn einleiten („Lieferbar, aber nur auf
  Vorbestellung“, „Available, but pre-order only“, „Lieferbar. Hinweis: nur auf Vorbestellung“);
- das hinter der Vorbestellung im selben Satzteil steht („Vorbestellung ab sofort möglich“, „Pre-order
  available now“);
- mit dem der Satzteil oder Satz hinter der Vorbestellung beginnt („Vorbestellung – jetzt lieferbar“,
  „Pre-order only, available“, „Vorbestellung. Lieferbar.“);
- das im selben Satzteil oder unmittelbar hinter dem Satzende auf ein überlesenes folgt
  („Vorbestellartikel – jetzt sofort lieferbar“, „Pre-order now. In stock.“). Hinter einem Komma gilt
  das nicht: „Vorbestellbar ab sofort, lieferbar ab 15.01.2027“ bleibt lieferbar ab dem Datum.

Keine Vorbestellungs-Aussage sind „keine/ohne Vorbestellung“, „kein Vorbestellartikel“, „Not the
pre-order version“, „Vorbestellung nicht (mehr) nötig/erforderlich“ und „Vorbestellung
beendet/abgeschlossen/vorbei“: daneben bleibt „lieferbar“ lieferbar. Ebenso bleibt es bei einer
eigenen Aussage im Nachbarsatz („Auf Lager, auch als Vorbestellung“, „Lieferbar, Vorbestellung
möglich“, „Sofort lieferbar - Zubehör nur auf Vorbestellung“). Ein verneintes Lieferwort bleibt stehen
(im Muster als `(*SKIP)(*FAIL)` vorangestellt, Reichweite wie `partSearchNegation`: höchstens drei Wörter
zwischen Verneinung und Lieferwort, im selben Satzteil), ebenso „0 verfügbar“, „Lieferbar: nein“ und
„Verfügbar: keine“: „Nicht lieferbar, nur Vorbestellung“, „Not available (pre-order)“, „Lager: 0 –
Vorbestellung möglich“ und „Vorbestellung – Verfügbar: keine“ bleiben nicht lieferbar. Frist und Datum
bleiben als Staffel: „Vorbestellung, lieferbar in 14 Tagen“ und „Vorbestellung möglich, Lieferung ab
15.01.2027“ sind unbekannt mit Staffel, „Vorbestellung, voraussichtlich lieferbar ab 15.01.2027“ ist
lieferbar ab dem Datum. Die Frist der Vorbestellung selbst ist keine Ankunft (siehe „Zeitangaben“).

Regel 191: Eine Jahreszeit oder ein Ereignis ist kein Tag, und „ab Werk“ oder „beim Hersteller“ nennt
nur, wo die Ware liegt. Unbekannt sind „Lieferbar ab Frühjahr 2027“, „Ab Sommer wieder lieferbar“,
„Lieferbar ab Spätsommer“, „Lieferbar zur Wintersaison“, „Available from early spring“, „Available next
year“ und „Dostępny od wiosny“, mit einem Ereignis „Lieferbar nach Weihnachten“, „ab Ostern“, „nach
Wareneingang“, „nach Inventur“, „nach den Betriebsferien“, „im neuen Jahr“, „nach Erscheinen“ und „ab
Verkaufsstart“, mit dem Ort „Lieferbar ab Werk“, „Available ex factory“, „Available ex-works“,
„Verfügbar beim Hersteller“, „Lieferbar ab Herstellerlager“ und „Werk: lieferbar“. Hinter Komma,
senkrechtem Strich, Klammer oder Schrägstrich zählt die Angabe nur am Ende des Satzteils („Lieferbar,
ab Werk“ und „Lieferbar (ab Frühjahr)“ sind unbekannt, „Auf Lager, im Sommer geschlossen“ bleibt
lieferbar).

Ein Wort für sofort unmittelbar vor der Zeitangabe meint ihren Zeitpunkt, nicht jetzt, und wird mit
überlesen: „Lieferung sofort nach Wareneingang“, „Sofort nach Wareneingang lieferbar“ und „Versand
sofort nach Erscheinen“ sind unbekannt. Nennt die Zeitangabe einen Beginn (Liste `season_from`: ab,
nach, zum, zur, from, after, od, po, as of, starting, beginning), gilt das auch mit dem Lieferwort
dazwischen: „Sofort lieferbar nach Wareneingang“, „Ab Frühjahr sofort lieferbar“. Sonst bleibt ein
Sofort-Wort stehen: „Im Winter sofort lieferbar“, „Sommerreifen sofort lieferbar“ und „Sofort lieferbar
ab Werk Hamburg“ sind lieferbar. Lieferbar bleiben auch „Lieferbar ab Lager“, „Lieferbar ab
Zentrallager“ (das Lager des Händlers), „Available at factory price“ (ein Preis), „Lieferbar nach
Zahlungseingang“ und „Lieferbar während der Feiertage“ (es wird geliefert); „Lieferbar ab März“ und
„ab KW 3“ bleiben ein Datum.

Regel 192: Ein Lieferwort hinter einer Bedingung (wenn, sobald, falls, sofern, ob, when, once, if, as
soon as, gdy, kiedy, jeśli) sagt, was sein wird, nicht was ist. Unbekannt sind „Benachrichtigen, wenn
verfügbar“, „Notify me when available“, „Versand sobald verfügbar“ und „Wir informieren Sie, sobald der
Artikel wieder lieferbar ist“ (höchstens fünf Wörter zwischen Bedingung und Lieferwort), ebenso ein
Lieferwort unmittelbar vor „sobald“, „as soon as“ oder „once“ („Lieferbar, sobald Ware eintrifft“) und
ein Sofort-Wort bis zu drei Wörter vor der Bedingung („Versand sofort, sobald verfügbar“, „Sofortiger
Versand, sobald lieferbar“). Was im selben Satzteil oder hinter einem Komma auf ein überlesenes Wort
folgt, wird mit überlesen („Sobald verfügbar, Versand sofort“); eine Frist bleibt als Staffel („Wenn
verfügbar, Lieferung in 2 Tagen“ ist unbekannt mit Staffel). Bestellen und Bezahlen sind keine
Bedingung an den Bestand: „Sofort lieferbar, wenn Sie bis 14 Uhr bestellen“, „Lieferbar, sobald
bezahlt“ und „Auf Lager – Versand, sobald die Zahlung eingegangen ist“ bleiben lieferbar, ebenso
„Lieferbar, solange der Vorrat reicht“. Ein verneintes Lieferwort bleibt stehen („Benachrichtigen, wenn
nicht verfügbar“ ist nicht lieferbar), und eine eigene Aussage im Nachbarsatz gilt weiter („Auf Lager.
E-Mail-Benachrichtigung, wenn wieder verfügbar“ ist lieferbar).

**Bestand** (`partSearchStockQuantity`, `partSearchNumberSpans`): Eine Zahl ist nur dann Bestand,
wenn sie eine Menge sein kann. Nie zählen Uhrzeit, Preis, Prozent, Maß („25 mm“), Version,
Datum mit Schrägstrich, Artikel- und EAN-Nummern und alles ab sechs Stellen (`stock_skip`), und
nie ein Datum, auch ein vergangenes oder eines ohne Jahr. Eine nackte Zahl gilt nur unmittelbar
am Wort für vorhanden („5 auf Lager“, „Lagernd (5)“, „Noch 3“) oder mit Stückwort oder Mengenwort
(`stock_qty`); „24h“ und „3 Tage“ sind Zeitangaben, keine Menge. Tausenderpunkte werden
gelesen („Auf Lager 1.200 Stück“ ist ein Bestand von 1200). Eine Zahl, an der unmittelbar Buchstaben
hängen, ist keine Menge („5W30“, „4K“, „3D“, „2024er“, „3er Pack“); Stückwörter an der Zahl („5x“,
„5Stk“, „10pcs“, „5 Stück“) zählen. Ebenfalls ausgenommen (`stock_skip`) sind Zahlen vor PS, HP,
ccm, Bewertungen, Rezensionen, Sternen und eine Zahl wie 1.234,50 (Tausenderpunkt mit Dezimalkomma).
Auch die Zahl an einem Etikett für Verpackung und Bestellmenge ist keine Menge, mit Doppelpunkt, ohne oder in
Klammern: Mindestmenge, VPE, Inhalt, Lieferumfang, Scope of delivery, Contents, Zawartość („Lieferumfang: 2
Stück“, „VPE (12 Stück)“, „Auf Lager, VPE [12]“).

**Menge, die kein Bestand ist** (`partSearchOverread`, `partSearchUnknownSpans`): Eine Menge, die an einer
überlesenen Aussage hängt (`available_unknown`: „auf Bestellung“, „ab Werk“, „Herstellerlager“) oder an einem
Wort für Ware, die nicht beim Händler liegt (`unknown_qty_word`: im Zulauf, unterwegs, nachbestellt, on
order, w drodze), ist kein Bestand: „12 Stück im Zulauf“, „12 Stück auf Bestellung“, „Lieferbar ab Werk: 12
Stück“ und „Herstellerlager: 12 Stück“ sind unbekannt, „Auf Lager: 5 Stück, 12 Stück im Zulauf“ sind 5. Die
Aussage wird mit Leerzeichen überschrieben, die Menge mit „#“; das Wort für den Zulauf bleibt stehen.
Verfügbarkeit und Staffeln lesen denselben Durchgang: was die eine überliest, ist auch für die andere keine
Menge. Die Regeln laufen in der Reihenfolge der CSV, jede sieht den Text ohne die Stellen der Regeln vor ihr.

- Die Menge steht unmittelbar vor der Stelle (`unknown_qty_before`, am Ende verankert) oder unmittelbar
  dahinter (`unknown_qty_after`, am Anfang verankert: hinter Doppelpunkt, in Klammern oder als nächstes Wort).
  Gesucht wird nur in den 64 Bytes davor und dahinter und nie über die Nachbarstelle hinaus.
- Die strenge Regel (195) verlangt, dass die Menge am Textanfang oder hinter einem Trennzeichen beginnt; davor
  dürfen höchstens zwei Füllwörter stehen („derzeit“, „weitere“, „noch“).
- Die lockere Regel (198, Wert `alone`) gilt nur, wenn an der Stelle sonst keine Menge hängt, weder davor noch
  dahinter. Dann dürfen bis zu vier andere Wörter vor der Menge stehen („Zusätzlich 12 Stück im Zulauf“,
  „Kolejne 20 szt. w drodze“, „Wir haben noch 12 Stück nachbestellt“) – außer einem Lager-, Filial-, Bestands-
  oder Zeitwort, einer Schwelle („ab“, „Mengen“, „Abnahme“) oder einer Verneinung: dahinter ist die Zahl meist
  der Bestand dieses Lagers („Filiale Hamburg 5 Stück im Zulauf“ und „Bestand 5 Stück im Zulauf“ bleiben 5).
  Steht hinter dem Wort eine eigene Menge, gehört die davor nicht dazu („Hamburg 5 Stück Zulauf 10 Stück“ sind
  5 auf Lager). Hinter einer schließenden Klammer und hinter einer Zahl beginnt die Menge neu („Bestand: 10 5
  Stk sind im Zulauf“ sind 10).
- Eine Menge unmittelbar am Lager-Etikett bleibt beim Etikett („In stock: 20 pcs on order“ sind 20).

**Spannen, Ober- und Untergrenzen:**

- Eine Spanne ist eng geschrieben („3-5“, „3–5“) oder mit „bis“, „to“, „do“. Am Bestand zählt die untere Grenze
  („3-5 Stück auf Lager“ sind 3, in der Staffel ebenso). An Zulauf und Bestellung wird die ganze Spanne
  überlesen („Zulauf: 3-5 Stück“ ist unbekannt). Ein Gedankenstrich zwischen Ziffern beendet keinen Satzteil.
  Die obere Grenze einer ausgeschriebenen Spanne (`range_upper`) zählt nicht als Wort: „Keine 10 bis 20 Stück
  auf Lager“ ist so nah an der Verneinung wie „Keine 10 Stück auf Lager“. Ohne Stückwort ist „3-5“ keine Menge,
  mit Leerzeichen um den Strich („3 - 5 Stück“) keine Spanne.
- Obergrenze (`qty_at_most`, `partSearchAtMost`): „< 5 Stück“, „≤ 5“, „weniger als 5 Stück“, „unter 5 Stück“,
  „less than / fewer than / under / below 5“, „mniej niż / poniżej 5“ und eine Spanne ab 0 („0-5 Stück“, „0 - 5
  Stück“, „0 bis 5 Stück“; hier auch mit Leerzeichen um den Strich) sagen nur, dass es höchstens so viele sind. Sicher ist ein Stück: der Bestand ist 1, an einer
  Staffel die Menge 1 – sonst reichte „weniger als 5 Stück“ für vier. Das Muster ist am Ende verankert und
  wird am Text unmittelbar vor der Zahl geprüft (höchstens 40 Bytes). Keine Obergrenze des Bestands sind
  „nicht weniger als 5“ (mindestens fünf), „Lieferzeit unter 5 Tagen“ und „Preis < 5 Euro“ (keine Menge) sowie
  eine Spanne, die nicht bei 0 beginnt („10 - 12 Stück“, „1-5 Stück“).
- Untergrenze: „>“, „≥“ unmittelbar vor der Zahl oder „+“ unmittelbar dahinter ergeben `more` („> 10 Stück“,
  „10+“, „Bestand: >10“): die Staffel reicht für jede Menge. An einer Staffelmenge gelten auch die Wörter über,
  mehr als, more than, over, ponad, powyżej (`tier_qty`). Ein „>“ oder „+“ an anderer Stelle macht aus zwei
  Stück nicht „mehr als zwei“ („Lagerbestand: 2 (Preis >100 EUR)“, „2 Stück verfügbar, 2+1 Aktion“).

**Zeitangaben** (`partSearchWhen`, `partSearchWhenFields`): Gefunden werden Wörter („morgen“,
„sofort“, „now“, „od ręki“), Fristen („in 6 Tagen“, „2-3 Werktage“; die längere gilt), Stunden
(`when_hours`: bis 24 zählt als morgen, darüber aufgerundet auf Tage; „24 h“, „48 Std.“, „72 godz.“),
Wochentage, Daten und die Angaben, die einen Zeitraum nennen. Für die Zeiträume gilt die **vorsichtige
Lesart**: ein Tag, der spät genug ist, damit nichts zu früh gilt.

| Angabe | gelesener Tag |
|--------|---------------|
| Kalenderwoche („KW 3“, „3. KW“, „week 3“, „tydzień 3“; „KW 3-5“) | ISO-Woche: Freitag der Woche, bei einer Spanne der letzten; mit „ab“ / „from“ / „od“ davor der Montag der ersten |
| Monat ohne Tag („im Januar“) | letzter Tag des Monats; „Anfang“ der 10. (auch „Anfang nächsten Monats“), „Mitte“ der 20., „Ende“ der letzte, jeweils auch mit „ab“ davor; nur „ab“ allein („ab Januar“, „ab nächstem Monat“) ist der 1. |
| Quartal („Q1 2027“, „Q1/27“, „1. Quartal“, „ab Q1“, „Lieferung in Q2“) | letzter Tag, mit „ab“ der erste; die Kurzform „Q1“ bis „Q4“ ist nur ein Quartal mit Jahr, mit einem Verhältnis- oder Lieferwort unmittelbar davor (ab, in, im, bis, from, by, Lieferung, Liefertermin, erwartet, voraussichtlich, expected, delivery, ETA …) oder hinter „lieferbar“/„verfügbar“/„available“ am Ende des Textes oder vor einem Satzzeichen; „Audi Q3“ und „Lieferbar Q4 e-tron“ sind kein Datum |
| nächste oder diese Woche, „Ende der Woche“, „nächsten Monat“, übermorgen | Freitag der Woche (Anfang → Dienstag, Mitte → Mittwoch, auch mit „ab“ davor; nur „ab“ allein → Montag; ein genannter Wochentag zählt); letzter Tag des Monats, bei „ab“ der erste; „diese Woche“ nie vor heute. Am Samstag oder Sonntag ist die folgende Woche gemeint („Ende der Woche“ → Freitag, „Anfang der Woche“ → Dienstag der folgenden Woche), außer ein genannter Wochentag ist noch nicht vorbei („Samstag dieser Woche“ am Samstag ist heute). Ist der Anfang oder die Mitte der Woche schon vorbei („Anfang der Woche“ am Donnerstag), gilt ebenfalls die folgende Woche; ein vergangener genannter Wochentag („Montag dieser Woche“ am Mittwoch) und „ab dieser Woche“ heißen heute |
| Datum ohne Jahr | das nächste solche Datum, außer es liegt mehr als 60 Tage zurück (dann ist es vergangen) |

Ohne Jahr gilt bei Woche, Monat und Quartal die nächste Periode, deren Ende nicht länger als 60
Tage zurückliegt. Ein Tag in der Vergangenheit ist keine Angabe. Überschneiden sich zwei Angaben,
gilt die zuerst gefundene. Englische Monatsnamen, die auch Wörter sind („may“, „march“), werden
nur mit Verhältniswort davor gelesen (`when_month_prep`: „in May“, „from May“).

Keine Zeitangabe sind Angaben, die etwas anderes meinen (`when_skip_before`, `when_skip_after`:
„seit 12.12.“, „Stand“, „aktualisiert“, „gültig bis“, „vor 2 Wochen“, „3 days ago“, „zuletzt“,
„Öffnungszeiten“), die Frist einer Vorbestellung („Vorbestellung bis 31.01.2027“, „Pre-order deadline
15.01.2027“, „Przedsprzedaż do 15.01.2027“; „Vorbestellung, Lieferung ab 15.01.2027“ behält das
Datum), Uhrzeiten („bis 14h“, „ab 9 h“, „8–17 h“; eine Spanne bis 24 Stunden ab 7 gilt
als Uhrzeit) und Zeiten in einer Aussage, die nichts über den Bestand sagt („Auf Lager: keine Angabe“).

**Staffeln** (`partSearchTiers`, höchstens 8): Jede Zeitangabe ist eine Staffel
`{days | date, workdays, firm, qty, more}`. „Verfügbare Ware in Ihrer Filiale 1 Stück für Morgen >10 Stück
in 6 Tagen 2 Stück“ ergibt drei: `{days 0, qty 1}`, `{days 1, qty 10, more}`, `{days 6, qty 2}` (mit Kommas
dazwischen sind es andere Satzteile, und die Zuordnung fällt anders aus). Eine Menge gehört zu der Zeitangabe ihres Satzteils. Mengen ohne Stückwort
(`tier_qty_bare`) werden nur zugeordnet, wenn es mindestens zwei Zeitangaben gibt und die Zahl
unmittelbar an einer hängt („5 auf Lager, 20 in 14 Tagen“: 5 sofort, 20 in 14 Tagen — nicht 20
sofort); „3 Filialen“ ist keine Menge. Eine Zahl, vor deren Zeit „in“, „innerhalb“, „within“, „za“
steht, geht nie an eine frühere Zeit. Eine Menge 0 streicht die Staffel, zu der sie gehört. Zwei
Wörter für dieselbe Zeit im selben Satzteil („in stock now“) sind eine Staffel. Im Zweifel bleibt
die Staffel ohne Menge, und das heißt: sie reicht für jede Menge — die Zuordnung ist deshalb
absichtlich streng. Steht jede Menge mit genau einer Zeit allein in ihrem Satzteil, gehört sie zu dieser
Zeit, gleich ob sie davor oder dahinter steht („2 Stück sofort, morgen 5 Stück, in 3 Tagen 10 Stück“,
„morgen 5 Stück, 2 Stück sofort“); sonst entscheidet die Reihenfolge im Text. Die Bestandszahl des
Angebots (`stock_at`: wo sie im Text steht) ist die Menge der Sofort-Staffel, die noch keine hat, und
zugleich ihre Obergrenze: „Auf Lager: 3 (Karton mit 40 Stück)“ sind 3, „Bestand: 10 Stück, 3 Stück sofort
lieferbar“ sind sofort 3. Zwei Sofort-Staffeln, die dieselbe Ware meinen („Auf Lager: 5 Stück, sofort
lieferbar“), sind eine, und eine Lieferfrist ohne Menge gilt für die Stückzahl daneben (siehe „Dieselbe
Ware, zweimal genannt“). Eine überlesene Menge (siehe „Menge, die kein Bestand ist“) zählt nie an „sofort“;
landet sie an einer Frist, gilt sie dort und bleibt bei der Zuordnung der übrigen Mengen stehen („… für
Morgen >10 Stück in 6 Tagen 2 Stück Vorbestellung möglich“ behält die >10 Stück für morgen, „Herstellerlager:
12 Stück in 5 Tagen“ sind 12 in 5 Tagen). Fehlt jede Zeitangabe und ist das Teil lieferbar, gilt es sofort; hat der Text
aber eine Zeitangabe ohne Wort für „sofort“ („Bestand 12, nächste Lieferung 05.01.2027“), gilt der
Bestand erst zu diesem Datum. Der Liefertext des Portals (`delivery`) nennt die Ankunft beim
Kunden und ersetzt Staffeln „ab Lager“ (siehe „Lieferzeit“). Enthält der Text ein Wort der
Lieferung (`when_arrival`: liefer, zustell, deliver, dostaw …), ist die Frist schon die Ankunft
beim Kunden (`firm`), sonst der Tag, an dem der Lieferant die Ware hat. „Lieferant“, „Lieferer“,
„Lieferumfang“ und „dostawca“ sind kein Wort der Lieferung: „Lieferant: 3 Tage“ ist die Frist des Lieferanten,
der Weg in die Werkstatt kommt dazu.

**Dieselbe Ware, zweimal genannt:** Nennt der Text eine Stückzahl am Lager und daneben eine Zeitangabe
ohne Menge, meint die zweite Angabe fast immer dieselbe Ware – als eigene Staffel ohne Menge reichte sie für
jede Menge.

- Eine **zweite Sofort-Angabe ohne Menge** entfällt: „2 Stück auf Lager. Sofort lieferbar mit Expressversand“,
  „Auf Lager: 2 Stück. Der Artikel ist sofort lieferbar.“, „In stock: 2 pcs. Ships today.“ sind zwei Stück.
  Sie bleibt eine eigene Staffel nur, wenn **vor** ihrem Wort ein eigenes Lager oder weitere Ware genannt ist
  (`tier_source`: Zentrallager, Außenlager, Filiale, Niederlassung, Standort, „Lager Berlin:“, „Lager 2:“,
  central warehouse, branch, oddział, hurtownia; weitere, mehr, Rest, zusätzlich, außerdem, more, further,
  additional, remaining, kolejne, więcej, pozostałe …): „Filiale: 2 Stück sofort, Zentrallager: sofort
  lieferbar“, „2 Stück auf Lager, weitere sofort lieferbar“. Der Text vor dem Wort reicht bis zum Anfang des
  Satzteils, höchstens bis zur Zeitangabe davor. Was **hinter** dem Wort steht (Versandart, Ort, Verpackung),
  zählt nicht: „2 Stück auf Lager - sofort lieferbar ab Lager Hamburg“ sind zwei Stück.
- Eine **Frist ohne Menge**, zu der ein Wort für Lieferung oder Versand gehört (`when_arrival`,
  `when_delivery_word`, `when_dispatch`), ist der Weg derselben Ware: „Nur noch 2 Stück auf Lager - Lieferzeit
  1-2 Tage“, „In stock: 2 – ships within 24 hours“, „2 Stück auf Lager, heute bestellt – morgen geliefert“
  sind zwei Stück in zwei Tagen bzw. morgen – dieselbe Lesart wie mit dem getrennten Liefertext des Portals.
  Das Wort darf zwischen der Zeitangabe davor und dem Ende des Satzteils der Frist stehen („Lieferung
  voraussichtlich Di., 19.01.“). Bei mehreren solchen Fristen zählt die späteste („Versand in 24h, Lieferzeit
  2-3 Tage“ sind drei Tage; Werktage zählen 1,4-fach); eine Frist ohne eigenes Lieferwort unmittelbar dahinter
  ist eine Spielart derselben Lieferung und entfällt („Lieferzeit 1-3 Werktage innerhalb Deutschlands, Ausland
  5-7 Werktage“). Die Frist bleibt eine eigene Staffel, wenn vor ihr ein eigenes Lager oder weitere Ware steht
  (`tier_source`, dazu Nachlieferung, Folgelieferung, Nachbestellung, Bestellware, sonst, ansonsten, größere
  Mengen, otherwise …: „2 Stück auf Lager, Nachlieferung in 5 Tagen“, „Auf Lager: 2 Stück, Zentrallager: 1-2
  Tage“), eine Verneinung („was nicht da ist: Lieferung in 5 Tagen“) oder wenn ihr Satzteil eine Wiederkehr
  nennt (`when_restock_word`: „in 5 Tagen wieder lieferbar“, „Nachschub: Lieferung in 5 Tagen“). Ein
  schwaches Wiederkehrwort unmittelbar vor dem Lieferwort hängt an der Lieferung, nicht an der Ware
  („Erwartete Lieferung: 2-3 Tage“, „Expected delivery: 2-3 days“).
- Beides gilt nur neben einer Sofort-Staffel mit Stückzahl. Ohne Stückzahl („Auf Lager, Lieferzeit 1-2 Tage“,
  „Auf Lager, sofort lieferbar“) bleibt alles, wie es dasteht; eine Frist mit eigener Menge behält ihre Zeit
  („2 Stück auf Lager, Lieferzeit 2 Tage, 10 Stück in 5 Tagen“ sind zwei in zwei und zehn in fünf Tagen).
- Mit älteren Hinweisdaten ohne das Feld `tier_source` (der Code ist neuer als die Datenbank) wird kein
  eigenes Lager erkannt: die zweite Sofort-Angabe entfällt dann immer – die vorsichtigste Lesart.

**Wiederverfügbarkeit** (`deliveryOnly`): Bei „nicht lieferbar“ zählt eine Zeitangabe nur, wenn im
selben Satzteil ein Lieferwort (`when_delivery_word`: lieferbar, Lieferung, Versand, verfügbar ab,
ships, dostawa …) oder ein Wiederkehrwort (`when_restock_word`: wieder verfügbar, Nachschub,
Wareneingang, back in stock, restock, ETA, ponownie dostępny …) steht, das selbst nicht verneint
ist. Dann ist das Angebot lieferbar mit später Ankunft: eine Staffel ohne Menge („Nachschub in 5
Tagen“, „wieder verfügbar ab 12.01.2027“). Das schwache Wiederkehrwort (`when_restock_weak`:
erwartet, expected, voraussichtlich ab) zählt nur, wenn davor im Satzteil höchstens Füllwörter und
Wörter für die Ware stehen (`when_restock_subject`): „Nachfolger“, „Preisaktion“, „Gutschrift“
erwartet ergeben keine Staffel. Keine Wiederkehr sind „nicht mehr lieferbar ab 01.01.2027“ (Auslauf),
„nicht erwartet am …“ und „Lieferung in 3 Tagen nicht möglich“ (`when_after_negation`: eine
Verneinung hinter der Zeitangabe); ebenso eine Lieferzeit-Angabe des Portals, die „nicht
lieferbar“ nie kippt. Auch das Ende der Lieferung macht aus einer Zeitangabe keine Ankunft
(`when_delivery_stop`: eingestellt, beendet, endet, ausgesetzt, gestoppt, Stopp, läuft aus, Auslauf…,
entfällt, gestrichen, abgesagt, storniert, abgekündigt, nicht (mehr) möglich, unmöglich, nicht mehr
durchgeführt, nur (noch) bis, discontinued, suspended, stopped, stops, ends, ceased, cancelled,
terminated, no longer possible, niemożliw…, wstrzyma…, zakończ…, kończy się, wycofan…, zawieszon…):
steht eines dieser Wörter im selben Satzteil, vor oder hinter der Zeitangabe, gibt es keine Staffel
(„Lieferung eingestellt ab Januar“ und „Lieferung endet im Januar“ nicht, „Lieferung im Januar“ schon).
Dazu zählen auch endete, enden, ended, halted, ausgelaufen und canceled, außerdem „stellt die
Lieferung/Produktion … ein“, letzte Lieferung, letzter Liefertermin, letztmalig, letztmals, gekündigt,
gesperrt, „fällt … aus“, last delivery, final shipment, called off, expires, zaprzestano, ustały,
odwołana, anulowana und koniec dostaw („Nicht lieferbar, letzte Lieferung im Januar“ und „Out of stock,
last delivery in January“ bleiben nicht lieferbar ohne Staffel). „Läuft … aus“ gilt auch mit
der Zeitangabe dazwischen („Lieferung läuft zum 31.01.2027 aus“), aber nicht vor „dem“, „der“,
„einem“ („läuft aus dem Zentrallager“). Keine Stoppwörter sind „storniert werden“ („kann kostenlos
storniert werden“), „free cancellation“, „cancel anytime“, „anulowanie bezpłatne“, „non-stop“, „stellt
sich ein“ und „gesperrt bis“ (danach wird wieder geliefert: „Lieferung gesperrt bis 10.01.2027“ ergibt
die Staffel).
Die Liste ist geschlossen: „delivery not available from January“ und ein Stoppwort in einem anderen
Satzteil („Produktion eingestellt, Lieferung bis KW 3“, „Nicht lieferbar, letzte Lieferung am 12.12.,
nächste Lieferung am 15.01.2027“) lassen die Zeitangabe stehen.
Das Lieferende gilt auch, wenn die Verfügbarkeit unbekannt ist: „Lieferung eingestellt ab Januar“ und
„Shipping ends in March“ ergeben keine Staffel, „Lieferzeit 3 Tage, Auslaufartikel“ und „Lieferung bis
31.01.2027“ behalten sie. Eine Nebenangabe (`when_stop_aside`: in Klammern oder hinter einem freistehenden
Schrägstrich), in der die Zeitangabe nicht selbst steht, nimmt sie dann nicht weg: „Lieferzeit 2-4 Tage
(Aktion endet 31.01.)“ behält die 4 Tage, „Lieferung eingestellt (ab Januar)“ bleibt ohne Staffel. Nur bei „lieferbar“ bleibt die Zeitangabe stehen („Lieferbar, Lieferung endet
im Januar“ gilt ab dem 31.01., die späte und damit sichere Seite).

**Eine neue Regel ergänzen:**

1. Eine Zeile am Ende der CSV anfügen (`id` fortlaufend, `field`, `pattern` als Perl-Muster ohne
   Begrenzer, es wird mit `iu` ausgewertet, `value` je Feld, Spalte `version` beliebig).
   Benannte Gruppen: `q` (Menge), `d`/`m`/`y` (Datum), `n`/`m`/`w` (Frist), `w`/`y` (Woche) usw.;
   die Kopfkommentare der Funktionen in `extract.php` nennen sie je Feld. Der Vorrang folgt der
   Reihenfolge in der Datei. Die Muster werden mit `@preg_match` gelesen: ein fehlerhaftes
   Muster ist kein Fehler, es trifft nur nichts – die Regel fehlt dann, ohne dass es jemand merkt.
   Dasselbe gilt für ein Muster, das an eine Grenze der Suche stößt (zu groß, zu viele Rückschritte).
   `run.php` prüft deshalb, dass sich jedes Muster übersetzen lässt und dass lange Texte die Muster
   für `available_unknown` und `when_delivery_stop` nicht an eine Grenze bringen. Die Regeln 121, 191
   und 192 werden erzeugt und nicht von Hand geändert (siehe „Vorbestellung, Jahreszeit, Werk und
   Bedingung“).
2. Stempeln: `php tools/part-search-data-version.php`, danach `--check`.
3. Einen Test in `tests/part_search/run.php` anfügen: die Tabelle der Verfügbarkeitstexte
   (Text, erwartetes `available`) oder die Staffeln und Bestände. Zeitangaben mit Datum prüft der Test an
   mehreren Stichtagen und leitet die Erwartung aus dem Kalender ab. Texte zu Vorbestellung, Jahreszeit,
   Werk und Bedingung stehen in `tests/part_search/lesarten.php` (Lesart, Gruppe, Texte).
4. `run.php` muss vollständig „Alles in Ordnung“ melden, auch der Stempel.

**Alte Hinweisdaten laufen mit neuem Code ohne Warnung.** Zwischen der Auslieferung des Codes und
dem Schema-Update einer Firmen-Datenbank liegen dort noch die Hinweise des vorigen Stands. Jedes
neue Feld wird mit `?? []` gelesen; fehlt es, gilt das Verhalten von vorher, und die Richtung ist
immer die sichere (keine Staffel aus einem unklaren Text, „nicht auf Lager, lieferbar in 5 Tagen“
bleibt nicht lieferbar). Der Test belegt das mit `tests/part_search/hinweise-alt.csv`, einer festen Kopie der
Hinweisdaten einer früheren Fassung (ohne `negation`, `clause_end`, `restriction`, `when_delivery_stop`
und weitere neue Felder); sie darf nicht an die aktuelle CSV angepasst werden. Nach dem Update gilt alles Neue ohne Codeänderung. Umgekehrt (neue Hinweise,
alter Code) lesen die Funktionen die Felder, die sie kennen, und überlesen die anderen.

## Lieferzeit: wann kommt das Teil an?

Jede Staffel eines Angebots bekommt ihren Ankunftstag (`arrival`).

| Schritt | Wo |
|---------|----|
| Text des Portals → lieferbar ja, nein oder unbekannt und Staffeln | `partSearchAvailability`, `partSearchTiers` in `extract.php`, siehe „Lesen der Texte“ |
| Staffel → Ankunftstag: Arbeitstage, Feiertage (`defaults_oserp.holidays_<Jahr>_…`), Bestellschluss | `part_search_arrival_lxcars`, `part_search_arrivals_lxcars` (ein Aufruf je Quelle, `partSearchArrivals`) |
| Menge → Tag, an dem sie beisammen ist, oder „reicht nicht“ | Datenbank `part_search_qty_arrival_lxcars` und `part_search_tiers_stock_lxcars`, Server `partSearchQtyArrival`, Oberfläche `offerArrival` (`arrivalForQty`, `tiersStock` in `usePartSearchBasket.js`) |

- **Lieferzeit und Bestellschluss je Lieferant** stehen an der Quelle: `delivery_days` (Arbeitstage
  vom Lager des Lieferanten in die Werkstatt; leer: beim Lieferanten 0, beim Shop unbekannt, dann
  bleibt die Ankunft leer) und `order_until` (Uhrzeit; danach geht Lagerware erst am nächsten
  Arbeitstag raus). Beides in der Lieferantenmaske.
- **Lager oder Kunde:** Der Verfügbarkeitstext sagt, wann der Lieferant die Ware hat („für Morgen
  >10 Stück“); dazu kommt die Lieferzeit der Quelle. Der Liefertext („2-3 Werktage“) nennt
  die Ankunft beim Kunden (`firm`) und bekommt nichts dazugerechnet.
- **Arbeitstage und Feiertage:** Arbeitstag ist Montag bis Freitag ohne Feiertag am Firmenstandort.
  Die Feiertage stehen je Jahr in `defaults_oserp` (`holidays_<Jahr>_<Land>_<Region>`, gefüllt von
  `getPublicHolidays`); gibt es mehrere Stände eines Jahres, zählt der zuletzt geholte. Fehlt das
  Jahr, zählen nur die Wochenenden.
- **Heute nicht mehr:** Nach dem Bestellschluss der Quelle und an jedem Tag, der kein Arbeitstag
  ist (Wochenende, Feiertag), zählt die Bestellung ab dem nächsten Arbeitstag: „ab Lager“ kommt an
  diesem Tag, „für morgen“ am Arbeitstag danach, eine Lieferfrist zählt ab diesem Tag, ein festes
  Datum gilt frühestens ab ihm. Wer später bestellt, bekommt das Teil deshalb nie früher. (Am
  Feiertag Freitag, 25.12.2026, kommt bestellte Lagerware so frühestens am Montag, 28.12.)
- **Menge:** Die Staffeln mit bekanntem Ankunftstag zählen der Reihe nach (nach Ankunft, dann
  Reihenfolge), bis die Menge beisammen ist; eine Staffel ohne Mengenangabe oder mit „mehr als“
  reicht für jede Menge. Decken die Staffeln die Menge nicht, gibt es keinen Ankunftstag: das
  Angebot „reicht nicht“ (`short`) und zeigt „nur n Stück“ (`tiers_stock`, die Summe der
  Staffelmengen). Am Angebot stehen dafür `arrival` (für die Menge), `short`, `tiers_stock` und
  `arrival_first` (früheste Staffel). Staffelmengen gelten nur als Zahl oder Text der Form `12` oder
  `1.5`; Listen, Objekte, `5.`, `.5`, `1e3`, Vorzeichen und Leerraum haben keine Menge.
- Ohne Angabe bleibt `arrival` leer („Lieferzeit unbekannt“): das Angebot gilt nicht als zu spät,
  bekommt aber auch keine Empfehlung.
- **Drei gleiche Rechenwege.** Die Rechnung „Wann kommt die Menge, wie viel ist bekannt lieferbar,
  reicht es nicht?“ steht dreimal im Code und muss gleich bleiben: in der Datenbank
  (`part_search_qty_arrival_lxcars`, `part_search_tiers_stock_lxcars`), in PHP
  (`partSearchQtyArrival`) und in JavaScript (`arrivalForQty`, `tiersStock`, `offerArrival`). Die
  Anzeige im Browser, die Entscheidung des Servers und die Übersicht des Bestellkorbs dürfen nicht
  auseinanderlaufen. `tests/part_search/gleich.mjs` vergleicht sie (siehe „Test“). Die Formen der
  Mengen sind dort überall dieselben: gesuchte Menge wie `partSearchQty` (Zahl oder numerischer Text,
  kaufmännisch gerundet, 1 bis 9999, sonst 1); die Menge einer Korbzeile (`exact`) bleibt ungerundet
  wie in der Datenbank.
- **Kalender:** Die Arbeitstage werden je Abfrage einmal bestimmt (`part_search_cal_build_lxcars`
  liefert sie als `date[]`) und an die Rechenfunktionen `…_cal_lxcars` weitergereicht, die keine
  Tabelle mehr lesen. Die Funktionen ohne `_cal` im Namen sind Hüllen mit eigenem Kalender für
  einzelne Aufrufe. Ein unmögliches Datum in einer Staffel (2026-02-30) zählt als „ohne
  Datum“ (`part_search_valid_date_lxcars`).
- Die Oberfläche lädt den Kalender (`calendar` im Stand des Bestellkorbs) zu Beginn einer Suche
  neu, wenn sein „heute“ nicht mehr stimmt (Fenster über Nacht offen), und nach einem Firmenwechsel
  die Feiertage der neuen Firma.
- Vor dem Datenbank-Update (`partSearchTerms()` falsch) sucht die Teilesuche wie bisher, nur
  ohne Ankunftstage.

## Bestellkorb

Übernommene Teile sammeln sich je Lieferant in `part_search_basket_lxcars`, bis bestellt wird.
Gerechnet wird nur in der Datenbank; jede Aktion ist ein Aufruf
(`part_search_basket_act_lxcars`) und bringt den neuen Stand gleich mit
(`part_search_basket_overview_lxcars`).

| Aufruf | Wirkung |
|--------|---------|
| `getPartSearchBasket` | Stand: je Lieferant Zeilen, Summe, Mindestbestellwert, Fehlbetrag, Ankunft, Ausweichmöglichkeiten; zuletzt Bestelltes; Kalender |
| `addPartSearchBasket` | übernommenes Angebot ablegen, mit den Angeboten der anderen Lieferanten als Ausweichmöglichkeit; ersetzt eine offene Zeile derselben Auftragsposition |
| `updatePartSearchBasket`, `deletePartSearchBasket` | Menge (nur ohne Auftragsposition, sonst gilt deren Menge), „gebraucht bis“ (leer löscht den Termin, ein ungültiges Datum wird abgewiesen), Zeile entfernen |
| `movePartSearchBasket` | Zeile auf dasselbe Teil bei einem anderen Lieferanten umstellen |
| `movePartSearchBasketSuggested` | alle übergebenen Zeilen (höchstens 200) auf ihren Vorschlag umstellen, in einem Aufruf |
| `orderPartSearchBasket` | Lieferantenbestellung anlegen (`oe`, `record_type = 'purchase_order'`, Nummer aus `defaults.ponumber`); Recht `purchase_order_edit` |
| `revertPartSearchBasket` | Bestellung zurücknehmen: Zeilen wieder offen, leere Bestellung gelöscht |

Stand, Ändern, Entfernen und Umstellen gehen mit dem Recht für Aufträge oder für Bestellungen
(`sales_order_edit` oder `purchase_order_edit`); `add` verlangt `sales_order_edit`.

**Mindestbestellwert und Ausweichen.** Der Korb zeigt je Lieferant Summe und Fehlbetrag (`min_order`
der Quelle, netto, ohne Versand). Einen anderen Lieferanten schlägt die Datenbank vor (`suggest`),
wenn eine Zeile ein Problem hat: sie käme zu spät (`late`), die Menge ist dort nicht gedeckt
(`short`) oder der Korb liegt unter dem Mindestbestellwert. Bewertet wird dasselbe Teil bei den
anderen Lieferanten, mit dem Stand der Suche:

- tauglich ist eine Ausweichmöglichkeit, wenn die Menge dort gedeckt und ein Ankunftstag bekannt
  ist (`in_stock`) und er nicht nach „gebraucht bis“ liegt (`on_time`);
- `reaches`: der Korb dort erreicht mit dieser Zeile seinen eigenen Mindestbestellwert;
- Rang: tauglich, dann `reaches`, dann Lieferanten vor Shops (`stage`), dann der günstigste
  Preis, dann die Reihenfolge der Lieferanten.

Vorgeschlagen wird nur, was tauglich ist und dort den Mindestbestellwert erreicht — also der
günstigste Lieferant, der die Menge rechtzeitig hat, bei gleichem Preis der in der Reihenfolge
vordere. (Die Suchkarte dagegen ordnet erst nach der Reihenfolge der Lieferanten und dann nach dem
Preis; beides ist mit dem Benutzer so vereinbart.) Was nicht taugt, steht im Ausweich-Menü trotzdem
zur Wahl („Bestand dort nicht bekannt“). Die Ausweichmöglichkeiten tragen den Stückpreis mit
Versandanteil (Preis plus Versand geteilt durch die Menge der übernommenen Zeile) mit bis zu fünf
Nachkommastellen, nicht auf Cent gerundet. Bestellt werden kann auch unter dem Mindestbestellwert,
nach einer Rückfrage. Ein Mindestbestellwert löst keine Suche bei eBay, Shops oder der KI aus: Ausweichen
heißt, zu einem anderen Lieferanten umzustellen.

**Der ganze Korb zieht um** (`move_all` am Lieferanten). Liegt ein Korb unter dem
Mindestbestellwert, sucht die Datenbank ein gemeinsames Ziel: den Lieferanten, bei dem die
meisten seiner Zeilen tauglich zu haben sind und dessen Korb damit den Mindestbestellwert
erreicht (dann Lieferanten vor Shops, kleinste Summe, Reihenfolge). Die Oberfläche zeigt dafür
einen Vorschlag mit Preisvergleich („Alle 3 Teile bei … bestellen, 2,40 € teurer“; nur wenn alle
beteiligten Zeilen einen Preis haben; bei einem Mehrpreis über dem Fehlbetrag der Hinweis, lieber
weiterzusammeln) und stellt mit einem Aufruf um. Zeigen zwei Körbe gegenseitig aufeinander, bleibt
nur der Umzug in den Lieferanten, der in der Reihenfolge vorn steht. `move_suggested` arbeitet
Lieferant für Lieferant ab und bestimmt die Vorschläge vor jedem neu; jede Zeile zieht je Aufruf
höchstens einmal um.

**Sperren und was gleichzeitig geschehen darf.** Jede Aktion, die fragt, ob eine Zeile bestellt ist,
und danach ändert oder löscht (`update`, `delete`, `move`, `move_suggested`, `order`, `revert` und
das Ersetzen in `add`), sperrt zuerst die betroffenen Korbzeilen in einer eigenen Anweisung (mehrere
nach `id` sortiert) und prüft erst danach in einer neuen Anweisung: PostgreSQL wertet die Bedingung
nach dem Warten sonst mit dem alten Stand aus. Die Reihenfolge aller Sperren ist überall dieselbe:
Korbzeilen (nach `id`), dann die Zeile in `defaults`, dann die Anfragen
(`oe_parts_requests_lxcars`, nach `id`), dann die Belege (`oe`). Das schließt Verklemmungen zwischen
`order` einer neuen Zeile und `revert` einer älteren Bestellung derselben Position aus; kommt es
dennoch zu einer Verklemmung oder Sperrzeit (40P01, 55P03), meldet `basket.php` „Der Bestellkorb wurde
gerade von jemand anderem geändert. Bitte noch einmal versuchen.“ ohne SQL-Text. Daraus folgt:

- Eine bestellte Zeile bleibt unantastbar: `delete`, `update`, Ersetzen in `add` und `move` ändern
  sie nicht, auch nicht bei gleichzeitigem Bestellen. Ein erneutes „In den Korb“ ersetzt nur offene
  Zeilen; eine gerade bestellte bleibt, die neue liegt daneben (zwei Zeilen je Position sind dann möglich).
- `add` sperrt je Auftragsposition (`pg_advisory_xact_lock`) und ersetzt die offene Zeile.
- „Bestellen“ sperrt zuerst die Zeilen und bestimmt dann, was noch offen ist: zwei gleichzeitige
  Klicks ergeben eine Bestellung. Menge 0 wird abgewiesen, ein fehlender Preis nicht („Preis
  unbekannt“).
- Ein zweites gleichzeitiges Zurücknehmen derselben Bestellung meldet „Diese Zeile ist nicht als
  bestellt vermerkt.“; hat sich die Bestellung der Zeile zwischendurch geändert, die Meldung, dass
  jemand anderes den Korb geändert hat.
- `move` und `move_suggested` sind wiederholungssicher: Die Oberfläche schickt `from_number` und
  `from_source_id` (bei `move_suggested` `from_source_id`, beim Umzug des ganzen Korbs zusätzlich
  `to_source_id`) mit; die Zeile zieht nur um, wenn sie noch so vorliegt. Sonst geschieht nichts, und das
  Ergebnis ist `{id, moved: false}` (bei `move_suggested` `moved: 0`); die Oberfläche zeigt „Der
  Bestellkorb hat sich inzwischen geändert.“. **Jeder Schlüssel wirkt nur, wenn er in der Anfrage steht**:
  eine ältere ausgelieferte Oberfläche ohne ihn arbeitet wie früher.
- Ausnahme: `part_search_basket_cleanup_lxcars` läuft am Anfang jeder Aktion außer `revert` und
  sperrt vor der Aktion; das betrifft nur verwaiste Zeilen (Bestellung von Hand gelöscht), und eine
  Verklemmung mit einem gleichzeitigen `order` oder `revert` ist dann theoretisch noch möglich.

**Zurücknehmen** (`revert`) löscht nur eine unveränderte Bestellung (nicht gedruckt, Positionen wie die
Korbzeilen in Artikel, Menge, Preis und Rabatt, keine Notizen oder Versandangaben, nicht abgeschlossen
oder geliefert, keine Folgebelege, also keine Verknüpfung von der Bestellung zu einem anderen Beleg; eine
Verknüpfung vom Auftrag zur Bestellung ist keiner);
sonst kommt der Hinweis, den Beleg selbst zu ändern. Beschreibung und Termine werden nicht verglichen.
Die Datenbank löscht Termine, Verknüpfungen (`record_links`, in beide Richtungen und an den
Bestellpositionen, je Richtung einzeln), Positionen und dann den Beleg **ausdrücklich** und verlässt sich
nicht auf Kaskaden und Auslöser (Produktion hat sie, rohe oder teilweise Datenbanken nicht; `korb.sql`
prüft beides). Die Termine der Bestellung sind danach weg, die des Auftrags bleiben. War es die zuletzt
vergebene Nummer, geht der Nummernkreis um eins zurück; bei zwei Bestellungen bleibt er nach dem
Zurücknehmen der ersten auf der Nummer der zweiten. Liegt für dieselbe Auftragsposition schon eine andere offene
Zeile im Korb (auch eine verwaiste), entfällt die zurückgenommene Zeile: die neuere Auswahl gewinnt,
wie bei einem erneuten „In den Korb“; kommen mehrere Zeilen einer Position zugleich zurück, bleibt die
mit der höchsten `id`, und bestellte Zeilen derselben Position zählen nicht. Zeilen ohne Auftragsposition
bleiben immer. **Das Ergebnis nennt die entfernten Zeilen in `dropped`** (neben `lines`, `ordnumber`,
`deleted`); die Oberfläche meldet „Zurückgenommen: n Teile sind wieder im Bestellkorb“ (`count = lines − dropped`)
und, wenn `dropped` über 0 liegt, in einem zweiten Satz, für wie viele Positionen schon eine neuere
Auswahl im Korb liegt (`revertedDropped`). Die Lieferanten-Artikelnummer und der Einkaufspreis
am Artikel, die `order` nachträgt, stellt `revert` nicht zurück.

**Weitere Regeln:**

- „Bestellt“ ist eine Zeile, solange `ordered_at` gesetzt ist und die Lieferantenbestellung noch
  existiert (`part_search_basket_is_ordered_lxcars`). Wird die Bestellung von Hand gelöscht, gibt
  die nächste Aktion am Korb die Zeile wieder frei (`part_search_basket_cleanup_lxcars`).
- Ein Shop ohne Lieferantenstamm bekommt keine Bestellung, die Zeilen werden nur als bestellt
  vermerkt.
- Beim Übernehmen warnt der Dialog, wenn dieselbe Teilenummer schon offen im Bestellkorb liegt
  („Schon im Bestellkorb: 2 × W 712 bei …“); übernehmen bleibt möglich.
- Meldungen der Datenbank an den Benutzer kommen als `RAISE EXCEPTION` (P0001) und gehen als
  `PART_SEARCH_BASKET` mit ihrem Text an die Oberfläche, die sie oben im Korb zeigt. `basket.php`
  liest den Text sprachunabhängig (ERROR, FEHLER …), nie SQL.

**Grenzen für Eingaben** (alle mit lesbarer Meldung statt eines rohen Datenbankfehlers):

- **Menge:** höchstens 99999, geprüft nach dem Runden auf fünf Stellen (die Spalte hat fünf).
  Das Komma gilt als Dezimalzeichen, Leerraum außen (auch Tabulator, Zeilenwechsel, geschützte und
  andere Unicode-Leerzeichen) wird abgeschnitten, Leerraum in der Mitte macht die Eingabe ungültig.
  Eine nichtleere Menge, die keine Zahl ist, ergibt „Die Menge ist ungültig.“ (`add` und `update`),
  nie still 1; überlange Exponenten ergeben „zu groß“. Eine Menge, die auf fünf Stellen gerundet 0
  ergibt, ändert nichts (`update`) bzw. wird 1 (`add`).
- **Preis:** höchstens 9.999.999,99, gleiche Lesart; ein unlesbarer Preis bleibt leer (der Preis ist
  freiwillig, „Preis unbekannt“).
- **Summe** einer Bestellung höchstens 1.000.000.000 EUR; eine Position mit Menge über 99999 wird
  nicht bestellt.
- **Adressen** (der Zeile und jeder Ausweichmöglichkeit, `part_search_basket_url_lxcars`): nur
  `http://` oder `https://` mit mindestens einem Zeichen Host, ohne Leer- und Steuerzeichen, höchstens
  1000 Zeichen. Alles andere wird nicht gespeichert und nie gekürzt (eine abgeschnittene Adresse führt
  woanders hin); die Oberfläche macht Verweise nur über `safeUrl` zu Links.
- **Texte:** `partSearchBasketClean` entfernt NUL und andere Steuerzeichen (außer Tabulator,
  Zeilenwechsel, CR) aus allen Texten und Schlüsseln der Eingabe an einer Stelle.
- **Staffeldaten** in `partSearchBasketTiers` gelten nur als `JJJJ-MM-TT` (Modifikator `D`: ein
  angehängter Zeilenwechsel macht das Datum nicht gültig).
- **Leistung:** Die Übersicht wächst etwa quadratisch mit der Zahl offener Zeilen (siehe „Grenzen“).

## Bestellen im Portal: Warenkorb füllen

„Bestellen“ im Bestellkorb legt die Teile beim Lieferanten in den Warenkorb und erzeugt für
die gelegten Zeilen die Lieferantenbestellung in OSERP. **Abgeschickt wird die Bestellung im
Portal vom Benutzer selbst** — die Erweiterung drückt nie Kasse, Bestellen, Sofortkauf oder
Löschen, je Auftragszeile höchstens einmal und im Zweifel gar nichts. Das ist die wichtigste
Eigenschaft des Ganzen; jede Änderung an `pilot.js` oder `cart.js` muss sie halten (Test
`pilot.mjs`: je Zeile höchstens ein Druck, `danger` der nachgebauten Portale bleibt 0).

| Schritt | Wo |
|---------|----|
| Auftrag `{url, lines: [{id, number, brand, qty}]}` an die Erweiterung (höchstens 100 Zeilen, Nummer und Marke auf 80 Zeichen gekürzt), Fortschritt je Zeile | `fillCartInBrowser` in `usePartSearchBasket.js`, Nachrichten `cart`, `cart_progress`, `carted`, `cancel_cart` |
| vor der ersten Zeile: Warenkorb des Portals lesen (nur GET) — was schon drin liegt, wird nicht noch einmal gelegt | `readCart` in `cart.js`, Aktion `cart_has` in `pilot.js` |
| je Zeile: Nummer im Portal suchen, Treffer finden (`probe`), Menge eintragen, einmal drücken, Antwort des Portals abwarten | `cart.js` (Ablauf), `pilot.js` (Aktionen `cart`, `cart_badge`, `cart_link`) |
| zum Schluss Warenkorb öffnen, nachsehen, was drin steht; Tab bleibt offen und kommt nach vorn | `cart.js`, `background.js` je Browser |

Ergebnis je Zeile: `added`, `unconfirmed` (gedrückt, aber vom Portal nicht erkennbar
angenommen), `in_cart` (lag schon im Warenkorb: weder gesucht noch gedrückt), `not_found`,
`no_cart_button`, `ambiguous`, `quantity` (Menge ist keine ganze Zahl ab 1, passt nicht ins Mengenfeld:
Verpackungseinheit, Höchstmenge, oder das Portal schreibt sie um), `skipped`. Gesamt: `ok`, `portal_login`
(Tab bleibt zum Anmelden offen; kann auch nach einem Druck kommen, wenn die Sitzung gerade abgelaufen
ist), `search_field_missing`, `browser_error`, `cancelled`.

Wie `pilot.js` entscheidet — **im Zweifel drückt er nichts; ein Druck braucht positive Belege, nicht
das Fehlen von Sperrwörtern**:

- **Knopf:** nur was eindeutig „in den Warenkorb“ heißt (Wortlaut, Klasse, Symbol im Knopf); ein
  Symbolknopf ohne Text braucht einen positiven Beleg: Beschriftung (`aria-label`, `title`) mit
  Hinzufügen-Wort und Warenkorb-Wort, oder die Klasse `btn-buy` (Shopware) mit solcher Beschriftung,
  und kein Zeichen in Klasse, Name oder `onclick` für Kasse, Sofortkauf oder Express. Alles mit Kasse,
  Bestellen, Kaufen, Bezahlen, Sofort, Express, Reservieren, Merken, Vergleichen, Herausnehmen, Löschen,
  Abbrechen, Anmelden, Newsletter, Anfrage oder Schließen scheidet aus (Deutsch, Englisch, Polnisch) —
  auch wenn nur das Ziel so heißt (`href`, `formaction`, `action` des Formulars; der Pfadteil
  `checkout/(cart|line-item|ajaxaddarticlecart|addarticle)` zählt dabei nicht als Kasse, so bleiben
  Shopware und Magento drückbar). Verweise zählen nur mit ausdrücklichem Hinzufügen-Wortlaut; was den
  Warenkorb bloß zeigt („Zum Warenkorb“), scheidet aus, ebenso Knöpfe in Seitenkopf, Navigation, Fuß,
  Seitenleiste und Mini-Warenkorb und die Mengenknöpfe. „sofort“ und „express“ im Knopftext sperren
  weiter. Ausnahme Gambio, Modified und xt:Commerce: ein Listenknopf mit der Signatur `action=buy_now`
  zusammen mit `BUYproducts_id=` wird gedrückt, aber nur, wenn der sichtbare Wortlaut „In den
  Warenkorb“ sagt.
- **Versteckte Kassen-Felder:** Ein Knopf wird nie gedrückt, wenn sein Formular ein gesetztes
  verstecktes Feld hat (Wert nicht leer, 0, false, no, off) mit dem Namen `checkout`, `buy_now`,
  `buynow`, `express`, `direct_checkout`, `one_click`, `instant` oder `sofort` (Bindestrich und
  Unterstrich gelten gleich), ein Feld `redirect`, `return` oder `next` mit einem Ziel Kasse,
  Bestellung, Zahlung oder Kauf, oder wenn der Knopf `data-buy-now`, `data-express` oder `data-checkout`
  trägt (ohne Wert gilt als gesetzt, 0 und false nicht).
- **Treffer:** Die Nummer muss sichtbar im Bereich des Knopfs stehen (Text oder
  `data-`-Eigenschaft), nicht als Stück einer längeren („W 712“ ≠ „W 712/95“), nicht in
  Überschrift, Suchformular oder einem Satz wie „Suchergebnis für …“. Zwischen Fundstelle und Knopf
  darf kein fremder Treffer liegen (Überschrift, Bild ab 48 × 48, fremde Teilenummer, Empfehlungs-
  oder Zubehörbereich). Steht die Nummer in einem Treffer ohne Knopf, während der Nachbar einen hat,
  gilt `no_cart_button`.
- **Etiketten (Querverweise):** Steht die Nummer hinter einem Etikett für Vergleichsnummern („OE:“,
  „Originalnummern“, „ersetzt“, „passend für“, „Zamienniki“, „Referenz:“), ist sie ein Querverweis und
  zählt nicht; Eigen-Etiketten („Art.-Nr.“, „Artikelnummer“, „Herstellernummer“, „MPN“, „SKU“,
  „Produkt-Nr.“, „Numer artykułu“, „Nr kat.“) machen sie zur eigenen Nummer; eine Trefferzeile zählt bei
  mindestens einem eigenen Vorkommen. Fehlt das Etikett im Text, gilt das aus dem Aufbau der Seite: die
  Zelle (`data-label`, `data-title`, `data-th`, `data-column`, `data-name`, `aria-label`, dann der
  Spaltenkopf auch mit `colspan` und in ARIA-Tabellen, dann `th` der Zeile), das `dt` vor einem `dd`,
  der Textblock unmittelbar davor, wenn sein ganzer Text ein Etikett ist (höchstens 40 Zeichen,
  Doppelpunkt am Ende erlaubt), und bei gleichartigen kurzen Geschwistern einer Aufzählung bis zu 30
  Blöcke zurück, auch bis zur Überschrift vor der Liste. Trägt ein Etikett beide Arten („Art.-Nr. /
  OE-Nr.“), gilt es im Zweifel als Querverweis. Ein Such-Echo zählt nur mit Präposition („Suchergebnis
  für“); eine bloße Überschrift „Suchergebnisse“ macht nichts zum Querverweis. Ein Etikett im Bereich
  des Knopfs eines anderen Teils gilt nicht für dieses Vorkommen. Bloße Wörter wie „Original“, „OE“, „OEM“,
  „Vergleich“ sind nur als Etikett (Rolle des Elements oder unmittelbar vor der Nummer) ein Querverweis,
  nicht in einem Titel („Original MANN-FILTER Ölfilter W 712“ wird gedrückt).
- **Zubehör und Sets:** Ein Zubehör-, Lieferumfang- oder Bündel-Zusammenhang macht die gesuchte Nummer
  zum Querverweis, auch wenn die Karte die einzige der Seite ist. Erkannt wird er als Etikett vor der
  Nummer (Zubehör, Lieferumfang, Mitgeliefert, Beigelegt, Dazu passend, Kombinierbar mit, Beinhaltet,
  Benötigt, Bundle, Paket, Accessories, Scope of delivery, Akcesoria), als `dt`, `th` oder `label` mit
  einem solchen Wort, als Überschrift H2 bis H6 oder eigener Block mit Doppelpunkt, als Klasse oder
  Kennung eines umgebenden Blocks (`accessor`, `zubeh`, `bundle`, `lieferumfang`, `related`,
  `cross-sell`, `up-sell`, auch in Camel-Case) und als Set-Titel mit Aufzählung in Klammern oder mit
  `+` und `&` unmittelbar an der Nummer sowie mit „mit“ unmittelbar davor. Kurze Wörter („With“, „For“,
  „Fits“, „Dazu“, „Außerdem“) und Wörter, die auch in Titeln vorkommen („Bundle“, „Paket“, „Zubehör“),
  zählen ohne Doppelpunkt nur, solange zwischen ihnen und der Nummer kein Wort mit vier oder mehr
  Buchstaben steht. Gedrückt wird weiter: „Ölfilter W 712 mit Dichtring“, Bremsbelagsatz,
  Dichtungssatz, „für VW Golf“, „passend für“ hinter der Nummer, Klammer ohne Aufzählung, Marken mit
  `&` im Namen.
- **Inhalt eines Sets:** Steht die Nummer hinter einem Inhalts-Etikett (Inhalt, Enthaltene Teile,
  Bestandteile, Komponenten, Contents, Included, Kit components, Teileliste, Stückliste, Bündelinhalt,
  Beiliegend, Zawartość, Skład, Optional), ist sie ein Querverweis. Das Etikett zählt als ganzer Text
  eines `dt`, `th`, `label`, einer Überschrift oder einer Etikett-Zelle (`CONTENT_WHOLE`), mit
  Doppelpunkt als ganzer Text jedes Blocks davor („Inhalt:“ in einer Zelle oder einem Absatz) oder
  unmittelbar vor der Nummer im selben Text (`CONTENT_COLON`), und als eigenes Element unmittelbar vor
  der Nummer (`<label>Inhalt</label><span>W 712</span>`, `contentTag`); nicht als Wort im Fließtext
  („Inhalt 1 Liter“, „Optional W 712“). Eine Etikett-Zelle ist die erste von genau zwei Zellen einer
  Zeile (Etikett | Wert); sie zählt wie `dt` und `th`, dort sind also auch bloße Wörter wie „Zubehör“
  oder „OE“ ein Etikett, in Zeilen mit mehr Zellen (Trefferlisten) nicht. Ebenso ist die Nummer ein
  Querverweis, wenn sie in einem Block liegt, dessen Klasse oder Kennung als ganzes Wort contents,
  included, enthalten, components, kit-parts, kit-items, kit-contents, set-parts, set-items,
  set-contents, package-contents, included-items, in-the-box, bom, parts-list, addons, add-ons, options
  oder extras lautet (`CONTENT_BLOCK`; auch Camel-Case und Unterstrich); `content`, `main-content`,
  `product-content` sperren nichts. `contents` und `components` heißen auch Seitenrahmen
  (`<div id="contents">` um die ganze Trefferliste); auch dann wird nichts gedrückt, weil ein Set, dessen
  Inhaltsblock den Knopf des Sets enthält, im Aufbau genauso aussieht (siehe „Grenzen“).
  Ein Satz, der mit „Mit“ oder „With“ und genau einem Wort beginnt, macht die unmittelbar
  folgende Nummer zum Querverweis („Mit Ölfilter W 712“, `WITH_START`); „Ölfilter W 712 mit Dichtring“,
  „Mit Dichtring. Ölfilter W 712“ und „Mit Dichtring und Ölfilter W 712“ werden weiter gedrückt.
- **Marke:** muss im Treffer stehen (auch als Bildtext), als ganzes Wort. Dieselbe Nummer bei zwei
  Marken ohne Markenangabe: `ambiguous`.
- **Menge:** Nur ganze Zahlen ab 1 gehen ins Portal; `cart.js` und `pilot.js` runden nie und raten
  nie, die Menge kommt von der Oberfläche unverändert (`Number`). Sie wird wie getippt eingetragen und
  dreimal zurückgelesen (sofort, nach 150 ms, nach 450 ms), erst dann wird gedrückt; passt sie nicht
  (min, max, step, Auswahlliste) oder ändert das Portal sie: `quantity` ohne Druck. Ohne Mengenfeld
  landet ein Stück im Warenkorb, die Oberfläche meldet das.
- **Angenommen** ist ein Teil erst, wenn das Portal eine Schreibanfrage an derselben Domain (die
  Seite aus den letzten zwei Namensteilen des Hosts, so bleiben `www.`- und `shop.`-Wechsel lesbar)
  mit Erfolg beantwortet, deren Pfad nach „in den Warenkorb“ aussieht (`oserpCartAdds`), oder wenn sich
  die Warenkorb-Anzeige im Seitenkopf ändert. `oserpCartAdds` zerlegt Pfad und Query in Wörter und
  prüft zuerst die Ausschlüsse, die immer gelten: Mess- und Zählanfragen (collect, analytics, track,
  event, pixel, beacon, log, stat), Bewertungen und Kommentare, und Wörter für eine andere Operation
  (remove, delete, clear, update, coupon, shipping, save, wishlist, compare, newsletter, address, login,
  pay, note, gift, wrap, message …, auch zusammengeschrieben: `removeitem`, `updatecart`). Dann gilt als
  Hinzufügen ein Hinzufügen-Verb zusammen mit einem Warenkorb- oder Positionswort (nicht `/review/add`,
  `/user/add`), ein zusammengeschriebenes Wort wie `addtocart`, `tobasket`, `BuyProduct`, oder ein
  Warenkorb-Wort mit Positionswort (`items`, `entries`, `line-item`) ohne Wort für Abfrage oder
  Rechnung (count, price, total, token, init, create …). Ein nackter Warenkorb-Pfad (`/api/cart`,
  `/ajax/koszyk`, `/checkout/cart`) ist kein Hinzufügen; Ausnahme genau `/api/basket`, so legt ein
  Katalogportal ein. `/cart.js?add=1` gilt als Einlegen, denn geprüft werden nur Schreibanfragen.
  Zählpixel, Sitzungsverlängerung und Preisberechnung zählen nicht.
- **Der Warenkorb als Zeuge:** `cart_has` liest nur den Hauptbereich der Warenkorbseite (nicht
  Kopf, Fuß, Seitenleiste, Empfehlungen, „Zuletzt angesehen“; ein Bereich gilt als Empfehlung, wenn
  ein Klassen- oder Kennungsteil mit recommend, related, cross-sell, upsell, recent, zuletzt, similar,
  zubeh … beginnt; `widget`, `slider`, `carousel` schließen nichts aus) und bildet daraus einen
  Fingerabdruck (`mark`, mit den Werten sichtbarer Mengenfelder). Gelesen wird bis zu dreimal im
  Abstand von 600 ms, übernommen bei zwei gleichen Fingerabdrücken. Steht eine Nummer nach dem Lauf neu im Warenkorb, ist sie
  `added`. Zeigt der Warenkorb andere Nummern des Auftrags, diese aber nicht, oder sieht er genauso
  aus wie vor dem Lauf, wird aus `added` wieder `unconfirmed` (das Portal hat etwa mit Status 200 und
  einer Fehlermeldung geantwortet). Die Nachbar-Regel ist hier milder als bei der Trefferliste
  (Menge, Preis, Position neben der Nummer erlaubt).
- **Warenkorb-Adresse** (`cart_link`): geliefert wird nur ein sicherer Verweis auf den Warenkorb der
  Seite (letztes Pfadstück ein Warenkorb-Wort, kein Wort für Hinzufügen, Entfernen, Leeren, Abmelden
  oder Bestellen in Pfad oder Query, Query-Schlüssel `action`, `do`, `cmd`, `task` schließen aus, Ziel
  auf demselben Host im obigen Sinn), kein Rückfall auf den ersten Treffer. Die Adresse trägt nur Ursprung
  und Pfad (Pfad-Parameter `;x=y` abgeschnitten, ein Sperrwort im Rohpfad verhindert sie ganz); die
  Query bleibt nur, wenn alle ihre Schlüssel harmlos sind (Sprache, Währung, Sitzung: `lang`,
  `currency`, `sid`, `token` …), sonst fällt sie weg. Ohne Adresse gilt der Warenkorb als nicht lesbar.
- **Abbruch:** Die Oberfläche schickt `cancel_cart`; die Erweiterung hört nach der laufenden Zeile
  auf. Kommt der Abbruch während der Probeabfrage, wird nicht mehr gedrückt; ein Druck, der schon in
  der Seite läuft, lässt sich nicht unterbrechen. Kam der Abbruch vor dem Schlussergebnis, ist das
  Gesamtergebnis immer `cancelled` (mit den erreichten Zeilen), auch wenn alle Zeilen schon durch sind.
  Wirft der Druck eine Ausnahme, ist die Zeile `unconfirmed`, der Tab bleibt offen, das Gesamtergebnis
  ist `browser_error`.
- Gedrückt wird je Zeile genau einmal; bleibt die Antwort aus, gibt es keinen zweiten Versuch.
- **Firefox:** `pilot.js` läuft dort als Skript der Erweiterung; `URLSearchParams`-Iteratoren sind dort
  nicht durchlaufbar, deshalb zerlegt der Code die Query von Hand (der Test prüft den Quelltext).

**Formulare der Suche** (Aktionen `type` und `submit`, auch für die Suche im eigenen Browser): Gefüllt
und abgeschickt wird nur ein Suchformular. Nie gefüllt oder abgeschickt werden Formulare für Rückruf,
Gutschein, Tracking, Rechnung, Retoure, PLZ, Kundennummer, Vergleich, Bewertung, Bestellung,
Schnellbestellung, Anfrage, Merkliste, Anmeldung, Newsletter und Kontakt (`OTHER_FORM`; ein Wort des
Hostnamens eines **fremden** Hosts in der Aktion zählt mit, der eigene Host des Portals nie: eine
vollständige Aktion zum selben Host wird auf Pfad und Query gekürzt, bevor die Regeln sie lesen). Felder
vom Typ `tel`, `email`, `password`, `number`, `date`, `url` gelten nie als Suchfeld, ebenso Felder, die
nach Telefon, E-Mail, PLZ, Kundennummer, Sendungs- oder Rechnungsnummer oder Gutscheincode heißen.
„Genau ein Textfeld ist die Suche“ gilt nur bei GET oder ohne Methode, ebenso die Feldart `type=search`
(sie macht ein Formular nur bei GET oder ohne Methode zur Suche). Ein POST-Formular braucht ein
Such-Zeichen: die Rolle `search`, ein Suchwort in Aktion, Kennung, Name oder Klasse oder bei einem Feld
vom Typ `search` einen abschickenden Knopf, der „Suche“ sagt. Ein POST-Formular ohne Such-Zeichen (auch
mit `type=search` und neutralem Knopf wie „OK“ oder „Los“) wird höchstens gefüllt, nie per
`requestSubmit` abgeschickt, auf jedem Host und gleich, ob die Aktion relativ, vollständig oder leer
ist; der Suchknopf kommt über `submit`. `submit` drückt nur den Knopf der Suche: den ersten mit Such-Zeichen
(Text, `aria-label`, `title`, Name, Kennung, Klasse, Symbol), sonst den Standard-Absendeknopf eines
Suchformulars ohne Passwortfeld; sonst nichts, und die Suche endet ohne Treffer. Knöpfe mit
Fahrzeug-Kennung (kba, hsn, tsn, vin, fahrgestell, kennzeichen, rejestr, pojazd, warsztat) und der
Warenkorb-, Anmelde- und Löschen-Wörter werden nie gedrückt.

*Andere Suchen* (Händler-, Filial-, Standort-, Fahrzeug-, Kennzeichensuche) sind keine Teilesuche. Dieselben
Wörter stehen aber im Namen von Lieferantenportalen (`store.…`, „Werkstattportal“, „Händlershop“) und in Wörtern
der Teilesuche („Fahrzeugteile suchen“): das bloße Wort in Aktion, Kennung, Name oder Klasse schließt
deshalb nichts aus. Eine andere Suche ist (a) überall das Wort zusammen mit einem Such-Wort
(`haendlersuche`, `dealer-locator`, `vehicleSearch`, „Fahrzeug suchen“, „Find a store“), dazu `locator` und
`umkreis`; das gilt auch für die Klasse des Formulars (`store-locator-form`, `dealer-search`,
`vehicle-search` werden nicht gefüllt, neben einer echten Teilesuche nur diese; `store-form`,
`shop-search`, `search-form`, `vehicle-parts` bleiben Suche); (b) in dem, was ein Mensch liest (Beschriftung, Platzhalter, Knopftext) und im Namen des Feldes
das Wort für sich („Standort“, „Ihr Fahrzeug“, „KBA-Nr.“), solange daneben kein Wort für ein Teil steht
(„Teilenummer oder Fahrzeug“ ist eine Teilesuche; „Nummer“ zählt als Teil-Wort, nicht direkt hinter KBA,
HSN, TSN, VIN, FIN). Hat ein Formular einen Knopf der Suche und einen einer anderen Suche („Suchen“ neben
„Fahrzeug wählen“), ist es eine Suche und nur ihr Knopf wird gedrückt. Der Schaden einer fälschlich
benutzten anderen Suche ist klein (eine harmlose Anfrage ohne Treffer), darum ist `OTHER_FORM` streng und
diese Regel eng.

**Was die Oberfläche daraus macht** (`part-search-basket.vue`, siehe auch „Oberfläche“):

- Zeilen mit gleicher Nummer und Marke gehen als eine Zeile mit der Summe der Mengen an die
  Erweiterung; das Ergebnis gilt für alle Zeilen der Gruppe. Nur Zeilen mit gültiger Portal-Adresse
  (`safeUrl`) und Menge ab 1 gehen mit.
- Nach dem Lauf werden die Zeilen mit `added` in OSERP bestellt — auch wenn der Lauf danach an
  einer fehlenden Anmeldung, einem Fehler oder der Zeit gescheitert ist. Nur beim Abbruch durch
  den Benutzer wird nichts bestellt, auch nicht, wenn die Erweiterung `ok` meldet; die Meldung nennt,
  wie viele Teile schon im Warenkorb liegen.
- Die Vermerke je Zeile bleiben nach jedem Ende stehen. Was `added`, `in_cart` oder `unconfirmed`
  ist, geht beim nächsten „Bestellen“ nicht noch einmal an die Erweiterung; `added` wird direkt
  bestellt. Bei `in_cart` und `unconfirmed` entscheidet der Benutzer: „Trotzdem als bestellt
  übernehmen“ oder „Erneut versuchen“.
- Abbrechen schickt `cancel_cart` und wartet bis zu 16 s (`CANCEL_WAIT`) auf das Schlussergebnis der
  Erweiterung (`carted` mit `cancelled` und den erreichten Zeilen; `content.js` gibt nach 15 s selbst
  ein leeres `cancelled` zurück). Ohne Ergebnis nach 30 s + 50 s je Zeile schickt die Oberfläche
  `cancel_cart` und gibt auf (`timeout`).

**Version der Erweiterung.** Beide Manifeste (`manifest.json`, `firefox/manifest.json`) tragen
dieselbe Version, aktuell 1.6; die Oberfläche verlangt mindestens diese (`EXTENSION_MIN` in
`usePartSearch.js`). `content.js` meldet die Version beim `ready`; ist sie älter oder fehlt sie, lehnt
die Oberfläche die Erweiterung ab (`extension_old`, `extensionOutdated()`), und zwar für die Suche im
eigenen Browser ebenso wie für den Warenkorb. Im Bestellkorb steht dann ein Hinweis mit Anleitung, und
OSERP legt nur die Bestellung an. **Wer `pilot.js`, `cart.js` oder `search.js` so ändert, dass es das
Drücken oder Lesen berührt, hebt die Version in beiden Manifesten und `EXTENSION_MIN` gemeinsam an**,
damit Zwischenstände abgelehnt werden; `erweiterung.mjs` prüft, dass die Manifeste nicht hinter
`EXTENSION_MIN` liegen. Die signierte Firefox-Fassung heißt `<Version>.<Build>` und gilt deshalb nie als
älter als die Mindestversion.

**Aktualisieren.** Chrome und Edge: die Erweiterung ist ein entpackter Ordner. Neu herunterladen,
entpacken, in `chrome://extensions` die alte entfernen und den neuen Ordner laden (liegt er im
alten Ordner, genügt „Neu laden“ der Erweiterung), danach die OSERP-Seite neu laden. Firefox: die
Datei neu signieren (siehe „Firefox: dauerhaft installieren“); als temporäres Add-on neu laden.

Geprüft ist das mit den nachgebauten Portalen `/korb` (gebaut wie das von Hart), `/laden`,
`/varianten`, `/etikett` und einem Mitschnitt der echten Trefferseite von Hart (lesend, ohne
Klick). Der erste echte Lauf geschieht durch den Benutzer.

## Oberfläche

- **Zustand je Benutzer und Firma.** Alles, was die Oberfläche der Teilesuche im Speicher hält
  (geladener Bestellkorb, Vermerke aus dem Lauf im Portal, Hinweise, Sperren), gehört zu einem
  Benutzer in einer Firma. `usePartSearchBasket.js` beobachtet die Sitzung (`bindPartSearchSession`,
  von Suchkarte und Korb aufgerufen) und wirft bei jedem Wechsel von Benutzer oder Firma — auch beim
  Abmelden und Wiederanmelden desselben Benutzers — alles weg und zählt `partSearchEpoch` hoch. Nach
  jedem `await` eines Bestellvorgangs (Neuladen, Rückfragen, Lauf im Portal, Bestellanfrage,
  Zurücknehmen) endet der alte Vorgang still, wenn die Epoche eine andere ist (`PartSearchSessionChanged`);
  Fehler und Meldungen der alten Firma erscheinen nie in der neuen, und es wird nichts mehr vermerkt,
  eingelegt oder bestellt. Ein laufender Portal-Lauf wird abgebrochen, eine auf den Kalender
  wartende Suche startet nicht, die wartende Speicherung von „gebraucht bis“ wird verworfen. Eine Anfrage,
  die der Server schon angenommen hat, läuft dort zu Ende; ihr Ergebnis wird verworfen.
- **Sperre des Bestellvorgangs.** Vom Klick auf „Bestellen“ bis zum Ende gilt eine gemeinsame Sperre
  (`orderActive`, `portalActive`) über alle Ansichten und Fenster: Doppelklick, zweite Ansicht und
  zweiter Lieferant starten nichts. Sie fällt bei Abbruch, Fehler und Ladefehler wieder. Der Merker, dass
  dieses Fenster gerade bestellt (`ownOrder`, `busy`, `run` in `part-search-basket.vue`), ist eine Marke des
  Vorgangs, der ihn gesetzt hat: ein alter Vorgang, der nach einem Wechsel von Benutzer oder Firma endet,
  löscht weder den Merker noch die Anzeige eines neuen Vorgangs, und ein neuer Vorgang in der neuen Sitzung
  läuft normal. Solange der alte Lauf noch Anzeige und Sperre hält, startet kein neuer (gewollt).
- **Höchstens eine Rückfrage** je Bestellvorgang (`alerts.question` mit `keepLines`, ein Punkt je
  Zeile, der Text bleibt Text, nie HTML; nur der Titel ist bei SweetAlert2 HTML, deshalb entschärft
  `htmlText` den Lieferantennamen in den Titeln der Rückfragen „Bestellen trotz Auffälligkeit“ und
  „Zurücknehmen“): Mindestbestellwert mit Fehlbetrag, zu wenig Bestand, später
  als gebraucht, ohne Preis. Ohne Erweiterung oder mit veralteter steht der Punkt, dass OSERP nur die
  Bestellung anlegt und die Teile selbst in den Warenkorb zu legen sind, in derselben Rückfrage.
  Verschwindet die Erweiterung erst nach der Rückfrage, wird nichts bestellt. Vor der Rückfrage lädt
  der Vorgang den Korb neu und vergleicht den Block (Zeilen, Nummern, Menge, Quelle): weicht er ab, wird
  nichts im Portal gelegt und nichts bestellt. Nach dem Lauf warnt die Oberfläche, wenn nur ein Teil im
  Warenkorb liegt und dessen Summe unter dem Mindestbestellwert bleibt.
- **Hinweise zum Warenkorb des Portals.** Liegt eine Zeile im Warenkorb des Portals (`added`,
  `in_cart`, `unconfirmed`), bleibt ihr Vermerk mit der Portalmenge stehen (`portalStates`), auch wenn
  die Korbmenge geändert wird; er gilt nur, solange Lieferant, normalisierte Nummer und Menge der Zeile
  zum Vermerk passen, sonst bleibt ein Hinweis („liegt mit Menge 3 im Warenkorb“). Der Hinweis ergibt sich
  aus dem Vergleich der Korbsumme je Teil und Lieferant mit der Portalmenge, höchstens einer je Teil und
  Lieferant (der neueste ersetzt den älteren). Seine Art folgt dem Korb (`reconcilePortalStates`): liegt
  das Teil beim Lieferanten mit einer Menge über 0 im Korb und weicht sie von der Portalmenge ab, lautet
  er „anpassen“ (`qty`); liegt es nicht mehr darin, „herausnehmen“ (`remove`); er verschwindet, wenn der
  Korb wieder genau die Portalmenge nennt; ein geschlossener Hinweis kommt ohne
  neue Änderung nicht wieder. Die Vermerke überleben Schließen und Öffnen des Dialogs und den Wechsel
  von Auftrag und Seite, nicht das Neuladen der Seite, den Sitzungswechsel und die Bestellung.
- **Preise.** Der Einstandspreis einer Zeile ist Preis plus anteiliger Versand geteilt durch die Menge
  und geht mit fünf Nachkommastellen in den Korb; die Anzeige im Feld bleibt auf Cent. Gerundet wird
  überall wie in der Datenbank (`roundTo`: kaufmännisch, bei genau .5 weg von null, ohne Gleitkommarauschen).
  Ein Unterschied unter einem Cent je Zeile gilt als gleich: der Kasten „ganzer Korb“ zeigt dann „gleich
  teuer“ mit derselben Zahl auf beiden Seiten. Summen, Korbsumme und Fehlbetrag kommen aus der Datenbank.
  Im Übernehmen-Dialog rechnet eine neue Menge den Einstandspreis neu; ein von Hand getippter
  Verkaufspreis bleibt stehen, bis er geleert oder der Aufschlag geändert wird.
- **Fehlertexte.** `partSearchErrorText` übersetzt Netzfehler, Zeitüberschreitung und Serverfehler der
  Verbindung (`PartSearch.error.network`, `timeout`, `server`) und unlesbare Antworten (`invalid`) in
  allen Fehleranzeigen; Meldungen des Servers bleiben wörtlich (der Server liefert die Meldungen des
  Bestellkorbs nur deutsch). Ein Abbruch durch den Benutzer zeigt keinen Text. Symbolknöpfe tragen
  `title` und `aria-label`, auch „Schließen“ in Lieferanten- und Korbdialog.
- **Leere Felder:** das Kreuz im Suchfeld setzt den Wert auf `null`; alle Kürzungen laufen über `queryText()`
  bzw. `String(x ?? '')`.
- **Menge in der Suchkarte höchstens 999** (`MAX_QTY` in `part-search-needed.vue`), der Server nimmt 9999:
  die Oberfläche ist bewusst enger. „Gebraucht bis“ höchstens 60 Tage.
- **Neue Texte** nur in `de.json` und `en.json` unter `PartSearch.*`.

## Betrieb

- **Das Schema-Update läuft bei der Anmeldung von selbst,** sobald sich etwas unter `backend/upstall/`
  geändert hat: die Anmeldung vergleicht je Upstall-Verzeichnis eine Prüfsumme (`upstallChecksum()`,
  gespeichert in `defaults_oserp.upstall_checksum_<verzeichnis>`) und meldet `schema_update_needed`; die
  Oberfläche stößt das Update an (`updateSchema`, `updateAllDatabases`). Jeder Lauf legt vorher eine
  Sicherung unter `backups/<db>/` ab. **Der Arbeitsbaum ist das Live-System:** PHP wirkt sofort, und
  auch jeder Zwischenstand von `company_schema.sql` oder der CSV erreicht so bei der nächsten Anmeldung
  die Produktions-Datenbank. Schemadatei und CSV nie in einem Zustand liegen lassen, der nicht eingespielt
  werden darf (halbe Funktionen, Testmutationen); Proben mit verschlechtertem Code an Kopien.
  Die Oberfläche (`src/`) wirkt erst nach dem Bau (`./scripts/built.sh`).
- **Mischzustände sind abgefangen,** weil jeder neue Schlüssel optional ist:
  - Neues PHP, altes Schema: fehlen die Funktionen, scheitert die Abfrage, und die Oberfläche bietet das
    Update von selbst an (`schemaUpdate.js`; die Seite „Bestellkorb“ zeigt bis dahin eine Datenbankmeldung);
    zusätzliche Schlüssel im JSON einer Aktion ignoriert die alte Funktion. Die Suche selbst läuft ohne
    Ankunftstage weiter (`partSearchTerms()` falsch).
  - Alte Oberfläche, neues PHP und neue Datenbank: `movePartSearchBasket` ohne `from_number` verhält
    sich wie früher (`moved` fehlt = umgestellt); alle neuen Schutzschlüssel gelten nur, wenn sie
    mitkommen; ein Ergebnis ohne `dropped` zeigt die alte Meldung.
  - Neue Oberfläche mit alter Datenbank: fehlende Felder im Ergebnis werden toleriert (`moved`, `dropped`).
  - Neue Oberfläche mit älterer Erweiterung: `extension_old`, siehe „Version der Erweiterung“.
  - Neuer Code mit alten Hinweisdaten: siehe „Lesen der Texte“.
- **Stempel der CSV:** nach jeder Änderung `php tools/part-search-data-version.php`, sonst erreichen die
  Muster die Firmen-Datenbanken nicht (siehe „Dateien“).
- **Die Testdatenbank `ap_dev` wird jede Nacht gegen 02:05 Uhr neu aus der Produktion aufgebaut**
  (Klon, danach `sanitize-testdb.php`, das alle Hintergrunddienste abschaltet). **Zwischen 01:55 und
  02:30 Uhr nichts gegen `ap_dev` laufen lassen** — keine Tests und kein Upstall: ein Upstall während
  des Imports legt Indexe an, die der Dump danach selbst anlegen will, der Import bricht ab, und die
  Datenbank bleibt ohne Fremdschlüssel und Auslöser und nicht entschärft (Kamera-, ANPR- und
  Trading-Dienste liefen dann dort mit Produktiv-Zugangsdaten).

## Fehlersuche

```bash
php backend/cli/part-search-setup.php <dbname>                  # Quellen und Zustand
php backend/cli/part-search-setup.php <dbname> <id> --debug=/tmp/ps   # einrichten, Bildschirmfotos je Abschnitt
php backend/cli/part-search-setup.php <dbname> <id> --test --number=W712
```

Dasselbe wie „Einrichten“ und „Testen“ in der Lieferantenmaske (`partSearchSetUp`). Jeder
Lauf meldet sich höchstens einmal an.

Scheitert die Einrichtung im eigenen Browser, obwohl die Erweiterung gesucht hat, bietet die
Maske „Mitschnitt für die Fehlersuche speichern“ an (Antworten des Portals mit Preisen, ohne
Zugangsdaten). Damit lässt sich die Erkennung ohne das Portal nachstellen:

```bash
php backend/cli/part-search-setup.php <dbname> <id> --capture=mitschnitt.json --number=W712
```

## Sicherheit

- Passwörter, Schlüssel und Sitzungen liegen verschlüsselt in der Datenbank
  (`backend/api/lib/secrets.php`) und verlassen den Server nicht Richtung Browser.
- Adressen im eigenen Netz sind gesperrt, auch als Ziel einer Weiterleitung. Nur der Test
  darf an `127.0.0.1`, nie an andere Geräte. Zugangsangaben gehen bei einer Weiterleitung nur an
  den gleichen Ursprung (siehe „Weiterleitungen und Cookies“).
- Nach einer abgelehnten Anmeldung fragt die Suche diese Quelle nicht mehr, bis die
  Zugangsdaten geändert oder neu getestet sind. Sonst sperrt das Portal den Zugang.
  Dasselbe gilt nach `bot_blocked`.
- Die Erweiterung meldet sich nur auf der Adresse der eigenen OSERP-Installation (das Manifest
  wird beim Herunterladen darauf zugeschnitten). Wer dort Skripte ausführen kann, kann über
  sie Seiten im Browser des Benutzers öffnen, deren Antworten lesen und Teile in einen
  Warenkorb legen — abschicken kann er eine Bestellung darüber nicht. Der Mitschnitt ist
  für den Server Eingabe wie jede andere (`partSearchCapture` begrenzt Felder, Zahl, Größe).
- Der Schlüssel der KI geht nur an Anthropic. Umbiegen lässt sich die Adresse allein im Test, auf
  den eigenen Rechner (siehe „Test“).
- `api.call.php` macht jede geladene Funktion per `action` aufrufbar. Was Prozesse startet,
  gehört deshalb in eine Klasse (`PartSearchProcess`).

## Firefox: dauerhaft installieren (Mozilla-Signatur)

Firefox (Release und Beta) installiert nur signierte Erweiterungen dauerhaft. Die Signatur
stellt Mozilla aus (addons.mozilla.org, „AMO“), Kanal „nicht gelistet“ = Selbstverteilung:
die Erweiterung erscheint nicht im öffentlichen Katalog, Mozilla prüft sie automatisch (bis
zu 24 Stunden, bei Handprüfung länger) und signiert. Jede OSERP-Installation bekommt ihr
eigenes Add-on mit der Kennung `oserp-teilesuche@<host>` (bei Kennungen über 80 Zeichen steht ein Hash des Hosts statt des Namens): Kennungen sind bei Mozilla weltweit
eindeutig, und das Paket ist auf die eigene Adresse zugeschnitten.

**Was der Administrator einmalig tut**

1. Ein Mozilla-Konto anlegen (https://addons.mozilla.org/developers/) und dort die
   Vereinbarung für Entwickler bestätigen. Ohne Bestätigung lehnt die Schnittstelle vermutlich mit 403 ab (Verhalten bei Mozilla nicht dokumentiert); der Befehl gibt dann den Text von Mozilla aus.
2. Unter https://addons.mozilla.org/developers/addon/api/key/ einen API-Schlüssel erzeugen:
   „JWT issuer“ und „JWT secret“.
3. Auf dem OSERP-Server signieren (Adresse genau so, wie Benutzer OSERP öffnen):

   ```bash
   AMO_JWT_ISSUER='user:…' AMO_JWT_SECRET='…' php backend/cli/part-search-extension-sign.php https://erp.example.de
   ```

   Die Zugangsdaten gibt es nur über diese Umgebungsvariablen oder, im Terminal, als Eingabe
   (das Secret bleibt unsichtbar). Sie werden nie als Argument angenommen, gespeichert,
   ausgegeben oder protokolliert; sie gehen nur an den Host der Schnittstelle.
4. Der Befehl lädt hoch, wartet auf die Prüfung und die Freigabe (Vorgabe 15 Minuten,
   `--wait=<Sekunden>`) und legt die signierte Datei in
   `backend/data/part-search-extension/<host>/` ab (`oserp-teilesuche-<version>.xpi` und
   `state.json`). Dauert die Freigabe länger, endet er mit Rückgabewert 2 und merkt sich den
   Stand („wartet“, Version, Adresse bei Mozilla). Später **denselben Befehl noch einmal
   aufrufen**: er fragt nur nach und lädt die Datei, ohne neu hochzuladen. `--status` zeigt
   den Stand, ohne etwas zu tun.

**Nach Aktualisierungen von OSERP**: denselben Befehl erneut aufrufen. Hat sich die
Erweiterung seit der letzten Signatur nicht geändert (Fingerabdruck über Dateien, Adresse und
Kennung), lädt er nichts hoch; `--force` signiert trotzdem neu. Die Version der Erweiterung ist
`<Version im Quellcode>.<Build>` (also 1.6.\<Build\>); die Build-Nummer zählt der Befehl hoch, nach dem
Zustand und der Versionsliste bei Mozilla. Firefox nimmt nur höhere Versionen als Aktualisierung an.
Nach einer Anhebung der Version (siehe „Version der Erweiterung“) muss jede Installation neu signiert
werden, sonst lehnt die Oberfläche die ältere Fassung ab.

**Wie Benutzer installieren**: In Firefox die Teilesuche öffnen (Quelle einrichten oder Suche im
eigenen Browser). Liegt eine signierte Fassung bereit und läuft OSERP über https, steht dort der
Knopf „Erweiterung installieren“. Das ist ein echter Link auf die Datei: Firefox startet die
Installation nur bei einem Klick auf einen Link, nicht bei einem Aufruf per Skript. Firefox
fragt nach (Seite darf installieren, dann die Rückfrage mit den Datenangaben der Erweiterung) und
behält sie danach auch nach einem Neustart. Ohne signierte Fassung zeigt die Seite weiter die
Schritte für das temporäre Laden.

**Aktualisierungen**: Das Manifest trägt `gecko.update_url` auf
`/webhook/part-search-extension.php?f=updates`. Firefox fragt dort etwa einmal am Tag ohne
Cookies nach; die Antwort nennt Version, Adresse der Datei und ihre sha256-Summe. Die Adresse
steckt in der Datei und lässt sich nachträglich nicht ändern; zieht OSERP auf einen anderen
Namen um, braucht es eine neue Signatur und eine Neuinstallation.

**Verwaltete Rechner**: Firefox lässt sich per `policies.json` bestücken (Eintrag
`ExtensionSettings` mit der Kennung, `installation_mode` `force_installed` oder
`normal_installed` und `install_url` auf `https://<host>/webhook/part-search-extension.php?f=xpi`).
Dann entfällt der Klick, und die Erweiterung kann von Benutzern nicht entfernt werden. Ort der
Datei und Flatpak-/Snap-Besonderheiten stehen in der Firefox-Enterprise-Dokumentation.

**Grenzen**

- Ohne https gibt es keine Aktualisierungsadresse und keinen Installationsknopf (Firefox verlangt
  https für die Installation per Webseite). Der Befehl signiert trotzdem; installiert wird dann
  über about:addons → Zahnrad → „Add-on aus Datei installieren“, und Aktualisierungen kommen
  nicht von selbst.
- Kennung und Ablage hängen nur am Host, nicht am Port: je Host lässt sich eine Adresse signieren.
  `https://erp.example.de` und `https://erp.example.de:8443` teilen sich Add-on und Ablage; die
  zuletzt signierte ersetzt die andere (der Befehl weist darauf hin).
- Der Befehl sperrt die Ablage des Hosts (`.lock`): ein zweiter gleichzeitiger Aufruf für denselben
  Host meldet „läuft bereits“.
- Die Erweiterung gibt Antworten und Adressen der Lieferantenportale und beim Aufzeichnen auch
  getippte Anmeldedaten an den eigenen OSERP-Server weiter. Das steht deshalb als Pflichtangabe
  im Manifest (`data_collection_permissions`: `websiteContent`, `browsingActivity`,
  `authenticationInfo`); Firefox zeigt es ab Version 140 beim Installieren an, darum
  `strict_min_version` 140.0. Der Linter von Mozilla meldet dazu nur den Hinweis, dass Firefox für
  Android 140 diese Angaben noch nicht kennt; die Erweiterung läuft ohnehin nur am Rechner
  (`webRequestBlocking`) und ist **nicht für Firefox auf Android** gedacht.
- Mozilla darf jede Version auch nachträglich handprüfen und sperren. Der Quellcode ist
  handgeschrieben und nicht minimiert, es braucht keinen Quellcode-Upload.
- Nicht prüfbar ohne echtes Mozilla-Konto sind die echte Signatur und die Installation in
  Firefox. Getestet ist alles andere gegen einen nachgebauten Server (`tests/part_search/signatur.mjs`).
  Die Schnittstelle ist nach Dokumentation und `web-ext` gebaut; Antworttexte, Statuscodes bei
  Sonderfällen und die Adresse in `file.url` können bei Mozilla abweichen.

## Grenzen

Bewusste Grenzen, je mit dem Grund. Wer eine davon aufhebt, ändert zugleich den Test, der sie belegt.

**Portale und Rezepte**

- Portale mit Bildprüfung oder Einmalcode bei jeder Anmeldung gehen nicht automatisch, weil dort ein Mensch nötig ist.
- Baut ein Lieferant sein Portal um, muss die Quelle neu eingerichtet werden, weil das Rezept den Aufbau der Seite abbildet.
- Die Vorlagen `intercars_api` und `ebay` folgen der Dokumentation der Anbieter und sind
  ohne Zugangsdaten nicht geprüft. Inter Cars vergibt Zugänge über icapi@intercars.eu.
- Noch nicht gebaut: Text → AAG-Online/Partslink → Originalnummer → Lieferanten.
- Cookies folgen der Browser-Regel je Host, nicht je Port (zwei Portale auf demselben Host teilen sie), weil das auch die Browser tun; Kopfzeilen dagegen gelten je Ursprung.

**Lesen der Texte** (alle in der sicheren Richtung, wo nichts anderes steht)

- Lieferzeiten stammen aus dem Text des Portals. Nennt ein Portal keine, bleibt die Ankunft
  leer, bis an der Quelle eine Lieferzeit hinterlegt ist; ein Lieferzeit-Feld des Portals kippt „nicht lieferbar“ nie, weil es den Standard der Quelle nennt und nichts über den Bestand.
- Ein Bestand ohne Wort für „sofort“ zusammen mit einem Datum der nächsten Lieferung gilt erst zu
  diesem Datum als verfügbar, weil unklar ist, ob der Bestand heute da ist.
- Ein englisches Datum mit „May“ wird nur hinter einem Verhältniswort gelesen; „available May 5“
  hat deshalb kein Datum aus „May 5“, weil das Wort auch „darf“ heißt; ein Wort für lieferbar mit einem
  unlesbaren Datum gilt als sofort.
- „Lieferbar ab März 12“ (deutscher Monat vor der Tageszahl) wird nicht als Datum gelesen, weil nur die
  Tageszahl vor dem Monat („12. März“) vorgesehen ist.
- „Auf Lager ab KW 3“ ergibt zwei Staffeln, sofort und später, weil das Wort für „sofort“ gewinnt.
- Zellen hinter einem Nein sind nicht trennbar: „Lieferbar: Nein KW 3“ nennt ein Datum, weil der Text
  keine Zellgrenze trägt.
- „Lieferbar ab <vergangener Zeitraum>“ gilt als sofort, weil nur „lieferbar“ übrig bleibt.
- „KW 53“ in einem Jahr ohne 53. Woche ergibt die nächste Woche 53 und damit ein fernes Jahr
  (bis zu sieben Jahre später), nicht „keine Angabe“. Bei „ab“ und einem vergangenen Montag der
  laufenden Woche sowie bei „ab Q4“ im Dezember gibt es keine Angabe.
- Ein Datum ohne Jahr gilt als das nächste, außer es liegt mehr als 60 Tage zurück; „lieferbar ab
  12.12.“ am 24.12. ist deshalb vergangen und kein Datum im nächsten Dezember (es zählt nur „lieferbar“, also sofort).
- Die vorsichtige Lesart wählt bei Wochen, Monaten und Quartalen das Ende des Zeitraums, bei „ab“ den
  Anfang; „ab Ende Januar“ ist der 31., weil „Ende“ vor „ab“ gewinnt, ebenso „Anfang“ (der 10. bzw. der Dienstag) und „Mitte“ (der 20. bzw. der Mittwoch). „von KW 3“ zählt als Freitag, „ab KW 3“ als Montag.
- „Bestand 1234 Tage“ liest 234 Tage.
- „ab dieser Woche“ am Wochenende gilt ab dem Montag der folgenden Woche, die sichere Seite. „Anfang
  dieser Woche“ am Donnerstag meint die folgende Woche, auch wenn die Ware dann schon da sein könnte.
- Steht „Auf Lager“, „Lieferbar“ oder „Lagernd“ vor einer zweiten Beschriftung mit „keine Angabe“ („Auf
  Lager Verfügbar: keine Angabe“, „Auf Lager Lagerbestand: n/a“), bleibt es lieferbar: das erste Wort sagt
  es, nur die Menge ist unbekannt.
- „Vorbestellung, auf Lager“ ohne weiteres Wort gilt als unbekannt, auch wenn zwei Tabellenzellen gemeint
  sein könnten (Typ und Bestand).
- Vorbestellung, im Zweifel unbekannt: Steht das Vorbestellwort zwischen einer Verneinung und dem
  Lieferwort („Nicht als Vorbestellung verfügbar“, „Nicht mehr Vorbestellung, jetzt verfügbar“, „No longer
  on pre-order – in stock now“), ist es unbekannt, obwohl die Ware da sein kann. Ebenso „Lieferbar,
  Vorbestellung nur bei größeren Mengen“ und „Available now, pre-order only for future batches“: ob die
  Vorbestellung der ganzen Ware gilt oder nur weiteren Mengen, lässt sich nicht sicher trennen.
- Eine Menge am Lagerwort bleibt Bestand, auch wenn eine Vorbestellung daneben steht: „Bestand: 5
  (Vorbestellung)“ und „5 Stück auf Lager, Vorbestellung möglich“ bleiben lieferbar mit Bestand 5.
- Menge am Zulauf: Ein Lager-, Filial-, Bestands- oder Zeitwort vor der Menge lässt sie Bestand bleiben
  („Filiale Hamburg 5 Stück im Zulauf“, „Bestand 5 Stück im Zulauf“, „Heute 5 Stück im Zulauf“), weil die
  Zahl hinter einem solchen Wort meist der Bestand dieses Lagers ist. Schwellen bleiben lieferbar mit der
  Zahl als Menge („Ab 100 Stück Vorbestellung“ sind 100; „Auf Lager, Mengen über 100 Stück auf
  Vorbestellung“ gilt sogar als „mehr als 100“).
- Spannen gelten nur eng geschrieben oder mit „bis“, „to“, „do“, und am Bestand zählt die untere Grenze;
  „3 - 5 Stück auf Lager“ liest 5, ein nacktes „3-5“ ist unbekannt.
- Ober- und Untergrenzen: „max. 5 Stück“, „bis zu 5 Stück“ und „höchstens 5 Stück“ zählen als 5 (das kann
  auch eine Bestellgrenze sein), ebenso „weniger als ca. 5 Stück“. „Mehr als 5 Stück verfügbar“ ohne
  Lager- oder Zeitwort und „mehr als 5 auf Lager“ ohne Stückwort zählen als 5 ohne „mehr“ („Mehr als 5 Stück
  auf Lager“ als „mehr als 5“): als Zeichen für „mehr“ gilt an der Bestandszahl nur „>“, „≥“ und „+“. „Nicht
  unter 5 Stück auf Lager“ gilt wegen der Verneinung als nicht lieferbar (ausgenommen sind nur die Formen mit
  „weniger als“, „less than“, „fewer than“, „mniej niż“). „> 0 Stück“ gilt als nicht lieferbar, „Bestand: >0“
  als unbekannt; ein nacktes „>0“ ist lieferbar („mehr als 0“).
- Mehrere Lager ohne Zeitwort: es zählt die erste Menge („Hauptlager: 2 Stück, Filiale: > 10 Stück“ sind 2,
  wie „Hauptlager: 2 Stück, Filiale: 20 Stück“).
- „Lieferbar (auf Anfrage auch größere Mengen)“ und „5 Stück lieferbar (auf Bestellung mehr)“ werden
  unbekannt, weil die Klammerform als eine Aussage gilt. Umgekehrt bleiben „Lieferbar, auf Anfrage auch
  größere Mengen“, „Lieferbar. Auf Bestellung.“ und „Sofort verfügbar (auf Bestellung)“ lieferbar.
- Eine überlesene Menge an einer Frist begrenzt deren Staffel: „morgen lieferbar. Auf Anfrage: 3 Stk.“
  liest morgen 3 Stück.
- „Sofort lieferbar, in 5 Tagen noch 20“ zeigt als Bestand 20; die Staffeln (sofort ohne Menge, 5 Tage)
  stimmen.
- „Available for pre-order for the next 3 days“ liest die Dauer als Frist (unbekannt, Staffel 3 Tage).
- Das Vorbestellwort zählt nur am Wortanfang: „Sammelvorbestellung verfügbar“ bleibt lieferbar.
- Neben einer möglichen Vorbestellung gilt eine eigene Aussage: „Vorbestellung möglich, auf Lager“ und
  „Vorbestellung möglich. Sofort lieferbar.“ bleiben lieferbar, ebenso „Pre-order now, available“ und
  „Vorbestellbar ab sofort, lieferbar“ (hinter einem Komma wird nach einem überlesenen Sofort-Wort nicht
  weitergelesen, damit „Vorbestellbar ab sofort, lieferbar ab 15.01.2027“ das Datum behält).
- Keine Vorbestellung sind „Vor Bestellung“ in zwei Wörtern (heißt meist „vor der Bestellung“),
  „Rückstand“ und „przedpremierowe“; „Lieferbar, sofern vorbestellt“ bleibt lieferbar.
- „Pre-order, ships today“ ist unbekannt mit einer Staffel heute, weil „ships today“ kein Wort für den
  Bestand ist und stehen bleibt.
- Jahreszeit und Ereignis brauchen ein Verhältniswort oder ein Jahr: „Lieferbar Frühjahr“ bleibt
  lieferbar, ebenso ein Ereignis außerhalb der Liste („Lieferbar nach Freigabe“, „nach Serienstart“).
  „Während“ und „during“ zählen bewusst nicht („Lieferbar während der Feiertage“ heißt, es wird
  geliefert), der Ort im Satzteil davor auch nicht („Ex-factory, available“).
- Umgekehrt im Zweifel unbekannt: „Lieferbar, Saison 2026/2027“ (eine Saison mit Jahr gilt als
  Zeitraum), „Available now in spring colors“ und „Sofort lieferbar ab Weihnachten geschlossen“ ohne
  Satzzeichen.
- Bedingung: „solange“ und „while“ zählen bewusst nicht („Lieferbar, solange der Vorrat reicht“), und
  zwischen Bedingung und Lieferwort stehen höchstens fünf Wörter.
- Lieferende: „Lieferung pausiert bis 15.01.2027“ und „unterbrochen bis“ hinter „nicht lieferbar“ gelten
  als Wiederkehr zum Datum. „Auslaufartikel Lieferzeit 3 Tage“ ohne Satzzeichen verliert bei unbekannter
  Verfügbarkeit die Staffel. „Out of stock, stock arrives 15.01.2027“ ergibt keine Staffel, weil „arrives“
  kein Wiederkehrwort ist.
- Texte „Auf Lager, nicht verfügbar in Rot“ und „Variante B ausverkauft“ gelten als nicht lieferbar,
  weil sich nicht erkennen lässt, welche Variante gemeint ist.
- „ab/bis/um/nach 24 h“ wird als Uhrzeit gelesen, ebenso eine Spanne bis 24 ab 7 („7-12 Std.“).
- „kein Versand am Wochenende Ware auf Lager“ ohne Komma kann den Bestand verneinen, wenn die
  Verneinung eines der letzten vier Wörter davor ist.
- Wiederkehr mit „liefer“ im Satz („wieder lieferbar in 2 Wochen“): die Frist gilt dann als Ankunft beim
  Kunden (`firm`), nicht als Termin des Händlers.
- Kalenderwochen, Monate, Quartale, relative Angaben und Wörter für „sofort“ stehen nur in der CSV;
  mit alten Hinweisdaten werden sie nicht gelesen, das Ergebnis bleibt sicher.
- Die Muster sind nicht gegen jede bösartige Eingabe gefeit (`when_skip_after` brauchte bei 90000
  Leerzeichen rund 20 s); deshalb sind die Texte auf 2000 Zeichen gekürzt und je Feld höchstens 50 Treffer gelesen.

**Bestellkorb**

- Die Übersicht wächst etwa quadratisch mit der Zahl offener Zeilen (gemessen mit 10 Quellen, je 5
  Ausweichmöglichkeiten und 2 Staffeln): 30 Zeilen rund 0,02 bis 0,1 s, 300 Zeilen rund 0,3 bis 0,7 s,
  600 Zeilen 2,5 s, 1000 Zeilen 8 s; ein gemeinsamer Umzug mit 50 Zeilen braucht bei 300 Zeilen etwa 1 bis 3,5 s
  und bei 1000 Zeilen 40 s, über dem PHP-FPM-Limit von 30 s. In einer Werkstatt liegen Dutzende
  offene Zeilen, deshalb ist das nicht behoben; offene Zeilen werden nicht automatisch geräumt.
- Zeilen, die wegen des Mindestbestellwerts umgezogen sind, kommen nicht von selbst zum bevorzugten
  Lieferanten zurück (das steht als Ausweichmöglichkeit in der Zeile), weil, wer umstellt, meist gleich bestellt.
- Der Übernehmen-Dialog zeigt keine Ausweichmöglichkeit: der Korb sammelt über den Tag, der
  Vorschlag gehört zum Bestellen.
- Ausweichmöglichkeiten tragen Preis und Bestand vom Zeitpunkt der Suche; nur die Ankunft wird täglich neu
  gerechnet. Was im Portal wirklich gilt, sieht der Benutzer im Warenkorb, bevor er abschickt.
- Wird die Position im Auftrag gelöscht, verschwindet ihre Zeile aus dem Bestellkorb — auch eine
  schon bestellte (aus „Zuletzt bestellt“); die Lieferantenbestellung bleibt bestehen.
- `revert` stellt die Lieferanten-Artikelnummer und den Einkaufspreis am Artikel nicht zurück, weil sie
  auch von anderen Wegen stammen können.
- Die Reihenfolge der Sperren in `part_search_basket_cleanup_lxcars` weicht ab (siehe „Bestellkorb“):
  das betrifft nur eine von Hand gelöschte Bestellung.
- Die Preise gelten netto in EUR; ein Mindestbestellwert wird ohne Versand verglichen.
- Zwei Bestellungen derselben Auftragsposition bei verschiedenen Lieferanten sind nicht vorgesehen: nimmt
  man die eine zurück, gilt die Teileanfrage als offen, obwohl die andere bestellt bleibt (nur die Anzeige am
  Auftrag; die Bestellung steht weiter unter „Zuletzt bestellt“).
- Leerraum außen wird nur für die dokumentierten Zeichen abgeschnitten (U+0085 nicht).
- Zweimal Zurücknehmen von Bestellvermerken derselben Position: die zuerst wieder offene Zeile bleibt.
- In Datenbanken ohne die kivitendo-Auslöser bleiben `status`, `shipto`, `follow_ups` und
  `custom_variables` einer zurückgenommenen Bestellung stehen, wenn der Benutzer sie im Beleg angelegt hat,
  weil `revert` sich nicht auf Auslöser verlässt und Fremdes nicht löscht.

**Warenkorb füllen**

- Die Erweiterung erkennt Knopf und Treffer an Wortlaut und Aufbau der Seite, ohne das
  Portal zu kennen. Bei einem ungewöhnlich gebauten Portal meldet sie `no_cart_button` oder
  `not_found`; dann legt der Benutzer das Teil selbst in den Warenkorb und übernimmt die Zeile
  im Bestellkorb trotzdem. Was dabei unklar ist, wird nicht gedrückt (sichere Richtung): Titel mit „mit“ und
  einem Wort vor der Nummer nach einem Set-Wort („Wechselset mit Ölfilter W 712“), „Dichtring + Ölfilter
  W 712“, ein Zubehör-Etikett als eigener Block ohne Doppelpunkt und ohne Überschrift, Etiketten als Bild oder
  `::before`-Text, Etiketten weiter als 30 Blöcke zurück, ein kurzes Geschwister mit eigenem Etikett im Text
  („OE: A 1“), das die Aufzählung beendet.
- Gedrückt wird dagegen, was kein Zeichen für ein Set trägt: „Ölfilter und Luftfilter W 712“ ohne `+`
  oder `&` an der Nummer, „Ölfilter mit Bypassventil W 712“ (ein Wort zwischen „mit“ und Nummer ohne Set-Wort, „mit“ nicht am Satzanfang), eine
  Tabelle mit getrennten Zellen ohne Etikett („OC 99 | W 712 | Knopf“) und „W 712“ mit Eigen-Etikett
  (Herstellernummer) auf der Karte eines anderen Teils (OC 99), weil das Etikett die Nummer zur eigenen macht.
- „Schon im Warenkorb“ (`in_cart`) und die Schlusskontrolle gehen nach der Nummer, nicht nach
  der Marke und nicht nach der Menge: liegt dieselbe Nummer einer anderen Marke oder in anderer Menge im
  Warenkorb, gilt die Zeile als `in_cart` und der Benutzer entscheidet.
- Aufträge über 100 Zeilen werden auf 100 gekürzt (`content.js`), damit ein Lauf nicht ewig dauert.
- Nicht erkannt werden Inhalts-Formulierungen außerhalb der Liste („Set enthält“, „Passend dazu“,
  „Kombinieren mit“, „Dazu empfohlen“, „Zestaw zawiera“, „Erforderlich“ als Etikett) und Klassen wie
  `product-set`, `zestaw`, `also-bought`, `frequently-bought`, `product-extras`, weil jedes weitere Wort
  die Gefahr erhöht, ein echtes Teil nicht zu drücken; ebenso zusammengesetzte Klassen wie
  `product-addons`. Umgekehrt sperrt eine Überschrift „Inhalt“ oder
  „Optional“ vor der Nummer das Drücken, und ein Satz „Mit Ölfilter W 712“ als Titel einer Karte, deren Teil
  der Ölfilter selbst ist, wird nicht gedrückt (sichere Richtung). Ein Block mit der Klasse oder Kennung
  `options`, `extras` oder `addons` sperrt alles in ihm, auch wenn er die ganze Karte samt Knopf umschließt:
  was in einer Zusatzliste steht, lässt sich oft nur zusammen mit dem Hauptteil bestellen. Dasselbe gilt
  für `contents` und `components`. Ein Portal, dessen Seitenrahmen so heißt (`<div id="contents">` um die
  Trefferliste), wird deshalb nicht bedient: OSERP legt die Bestellung an, der Warenkorb wird von Hand
  gefüllt. Eine Ausnahme für solche Rahmen hätte auch das Set gedrückt, dessen Inhaltsblock den eigenen
  Knopf enthält und die gesuchte Nummer nur als Bestandteil nennt.
- Eine Sperre kann eine sonst mehrdeutige Seite eindeutig machen: stehen zwei Knöpfe zur Wahl und liegt
  einer in einem gesperrten Block (Lieferumfang, Zubehörliste), bleibt der Knopf der Karte übrig und wird
  gedrückt. Ohne die Sperre hätte die Erweiterung wegen der Mehrdeutigkeit nichts gedrückt. Gedrückt
  wird auch dann nur ein Warenkorb-Knopf, nie Kasse oder Sofortkauf.
- Formulare mit nur einem Textfeld und GET gelten als Suche, auch wenn sie etwas anderes sind (polnische
  Sendungsverfolgung, Kupon, Ticket); das ist eine harmlose Anfrage. Platzhalter, die Filter, VIN,
  Kennzeichen oder Datum nennen, sind keine Teilesuche. Pfade und Klassen mit order, cart, kontakt,
  request, import, anmeldung, returns, express sperren die Suche.
- Ein Formular, dessen einziger Hinweis der Hostname ist, wird wie jedes andere behandelt (bei POST nur
  gefüllt, nie abgeschickt).
- Die Klasse eines Formulars zählt nur zusammen mit einem Such-Wort als andere Suche: ein echtes
  Teilesuch-Formular mit `class="werkstatt-search-form"` wird deshalb wie eine Werkstattsuche
  ausgeschieden und nicht gefüllt (`workshop-parts-search`, `haendler-teilesuche`, `werkstatt-shop`
  bleiben Suche).
- Die Etikett-Fälle laufen in Chrome (`pilot.mjs`) und, in einer Auswahl, im echten Firefox
  (`erweiterung.mjs … etikett`); Firefox-Seiten brauchen dafür die nachgebauten Portale. Ein Auftrag nimmt höchstens
  100 Zeilen; der Test teilt die Etikett-Fälle deshalb in Abschnitte zu 100 Zeilen und prüft, dass jede Zeile einen Zustand hat.
- In Firefox kann die Erweiterung nach einem Seitenwechsel noch kurz die alte Seite befragen
  (`tabs.update` wartet nicht). Folge wäre höchstens `not_found`; in den Tests nicht aufgetreten.

**Oberfläche**

- Die Vermerke des Portal-Laufs überleben das Neuladen der Seite nicht; dann prüft die Erweiterung den
  Warenkorb (`in_cart`: die Menge dort prüft der Benutzer).
- Wird eine Zeile mit abweichender Portalmenge direkt bestellt, warnt die Bestellmeldung nicht eigens, nur der
  dauerhafte Hinweis, weil das Wort „nur“ bei größerer Portalmenge nicht passt.
- Die Feiertage der Firma werden je Karteninstanz angefordert, nicht modulweit; mehrere offene Karten fordern je einmal an (harmlos, die Antwort ist zwischengespeichert).
- Die Server-Meldungen des Bestellkorbs gibt es nur auf Deutsch.
- Hinweise zum Warenkorb des Portals entstehen nur bei Änderung einer Zeile, die selbst im Portal liegt.
- Staffelmengen ab 1e21 oder unter 1e-6 gelten in der Oberfläche als unbekannt, und Dezimalmengen ab etwa
  15 gültigen Stellen werden als Gleitkomma gerundet (JavaScript-Zahlen).
- Die Meldung „0 Teile sind wieder im Bestellkorb“ erscheint weiter, wenn alle zurückgenommenen Zeilen
  durch neuere Auswahlen ersetzt wurden.

**Test**

- Der Abschnitt „alte Hinweisdaten“ in `run.php` liest die feste Datei `tests/part_search/hinweise-alt.csv` und braucht
  kein `git`. Fehlt die Datei, scheitert der Abschnitt mit Meldung.
- Die Besitzprüfung des Merkers `busy` (siehe „Oberfläche“) ist reine Absicherung: ein Überlappen eines alten
  und eines neuen Vorgangs ist über die Oberfläche nicht herstellbar, deshalb fällt kein Test, wenn man sie ausbaut.
- Die Tests teilen sich die Vorgabe-Ports: nacheinander starten oder `PART_SEARCH_TEST_PORT` setzen.

## Test

```bash
PART_SEARCH_TEST_PORT=<Port> php tests/part_search/run.php           # Server-Suche
php tests/part_search/mutation.php                                   # Wortlisten der erzeugten Muster: jedes Wort hat einen Testfall
PART_SEARCH_TEST_PORT=<Port> node tests/part_search/pilot.mjs        # Erweiterung: was gedrückt wird und was nie
PART_SEARCH_TEST_PORT=<Port> node tests/part_search/erweiterung.mjs [chrome|firefox] [korb|etikett]   # echte Browser
node tests/part_search/gleich.mjs [Test-DB]    # drei Rechenwege
node tests/part_search/oberflaeche.mjs         # Oberfläche ohne Browser
node tests/part_search/signatur.mjs            # Mozilla-Signatur
psql -h localhost -U postgres -X -d <Test-DB> -v ON_ERROR_STOP=1 -q -f tests/part_search/korb.sql
php tests/part_search/korb.php <Test-DB>
php tools/check-api-health.php
```

| Befehl | Prüft | Umfang und Laufzeit (Größenordnung) |
|--------|-------|--------------------|
| `run.php [Portal]` | alle nachgebauten Portale (einrichten, Rezept, suchen, Sitzung abgelaufen, falsches Passwort), Lesen der Texte (Tabelle der Verfügbarkeitstexte, Bestand, Staffeln, Zeitangaben an mehreren Stichtagen, Wiederverfügbarkeit, Lieferende, Beschränkungen; Vorbestellung, Jahreszeit, Werk und Bedingung aus `lesarten.php`), Treffer-Regel, Weiterleitungen (zwei Node-Server, Kopfzeilen am fremden Ursprung), KI gegen die nachgebaute Schnittstelle, alte Hinweisdaten (`hinweise-alt.csv`), Stempel der CSV, erzeugte Muster, Übersetzbarkeit aller Muster | rund 440 Prüfungen, etwa 2 Minuten, „Alles in Ordnung“ |
| `mutation.php` | hat jedes Wort der Wortlisten aus `tools/part-search-hint-patterns.php` einen Text in `lesarten.php`, in dem es zählt: jedes Wort wird einmal weggelassen, mindestens ein Text muss dann anders gelesen werden; braucht keine Datenbank | rund 410 Wörter in 43 Listen gegen 750 Texte, etwa 20 Sekunden |
| `pilot.mjs` | `pilot.js` und `cart.js` in Chrome ohne Fenster, kein Netz: was gedrückt wird und was nie (Shopsysteme, Sperrwörter, Etiketten, Zubehör und Sets, Formulare, Sofortkauf-Felder, Menge, `cart_link`, `cart_has`, `oserpCartAdds`, Abbruch, Ausnahme), je Zeile höchstens ein Druck | rund 2000 Fälle, rund 3 Minuten |
| `erweiterung.mjs` | die Erweiterung in echtem Firefox und Chrome (ohne Fenster): aufzeichnen, im eigenen Browser suchen, Warenkorb füllen, Etikett-Erkennung als Inhaltsskript, danach `run.php` mit den Aufzeichnungen; Version der Manifeste gegen `EXTENSION_MIN` | über 1000 Prüfungen in zwei Browsern, voll rund 25 Minuten (der Teil `etikett` in Firefox rund 8) |
| `gleich.mjs` | dieselbe Rechnung in Datenbank, PHP und JavaScript: rund 2400 Fälle (0 bis 5 Staffeln, Mengenformen, gesuchte Mengen in Sonderform), Samen 12345; die Datenbank wird nur gelesen (`BEGIN READ ONLY`), Vorgabe `ap_dev`, `GLEICH_JS` für Gegenproben gegen eine andere Fassung der Datei | rund 20000 Vergleiche |
| `oberflaeche.mjs` | die echten Composables und die Skripte der `.vue` in Node (Attrappen für Server, Erweiterung, Rückfragen, Sitzung): Sitzungswechsel, Gründe, Empfehlung, Rundung auch gegen die Datenbank, Bestellvorgang, Hinweise, Fehlertexte, Knöpfe, Sprachdateien | rund 90 Prüfungen |
| `korb.sql` | Datenbankfunktionen: Ankunft (an jedem Tag um den Jahreswechsel, mit eigenen Test-Feiertagen), Bestellkorb, Mindestbestellwert, Umstellen, Bestellen, Zurücknehmen (mit und ohne Kaskaden: Folgebeleg, abgeschlossen, Termine, Nummernkreis, Verknüpfungen je Richtung), Grenzen; rollt zurück | rund 370 `ASSERT`, rund 25 s |
| `korb.php` | dieselben Wege über die Aufrufe des Servers, dazu Gleichzeitigkeit mit zwei und drei `psql`-Sitzungen (Bestellen gegen Löschen, Ändern, Ersetzen, Zurücknehmen; Verklemmung 40P01; NUL-Zeichen) | rund 120 Prüfungen, rund eine Minute |
| `signatur.mjs` | Mozilla-Signatur gegen einen nachgebauten AMO-Server, Auslieferung (`php -S`), `addons-linter` | rund 80 Prüfungen |
| `check-api-health.php` | verwaiste `require_once` und Ähnliches (läuft auch bei jedem `vite build`) | rund 340 Dateien |

Voraussetzungen: eine Testdatenbank (`ap_dev`) mit aktuellem Schema und gestempelter CSV (nie die
Produktion), Chrome und Firefox für `pilot.mjs` und `erweiterung.mjs`, Netz nur auf `127.0.0.1`;
`korb.php` braucht in der Datenbank zwei Lieferanten ohne Quelle, einen Artikel ohne `makemodel`-Zeile,
einen Kunden und einen Mitarbeiter, schreibt im Abschnitt „Zwei gleichzeitige Sitzungen“ kurz fest
(eindeutig benannte Testdaten, die es selbst abräumt und gegenprüft) und stellt die Bestellnummer
wieder her. **Zwischen 01:55 und 02:30 Uhr nichts gegen `ap_dev`** (siehe „Betrieb“).

Schalter:

- `PART_SEARCH_TEST_PORT` verlegt die Portale (Vorgabe 18111). `run.php` belegt Port, Port + 1 und
  Port + 2 (zwei weitere Server für den Weiterleitungstest), `pilot.mjs` Port + 5, `erweiterung.mjs`
  die Portale auf Port und die OSERP-Seite auf Port + 2. Läuft mehr als ein Test gleichzeitig, jedem einen
  eigenen Port mit Abstand geben.
- `PILOT_ONLY=8` (Abschnitte 7 und 8), `=vm` (nur `cart.js` in der `vm`), `=3b` (nur die Etikett-Fälle)
  für kurze Läufe von `pilot.mjs`.
- `OSERP_EXT_DIR=<Ordner>` lässt `pilot.mjs` gegen eine Kopie von `pilot.js` und `cart.js` laufen
  (Mutationsproben mit absichtlich verschlechtertem Code laufen nur an Kopien).
- `PART_SEARCH_UI_DIR=<Kopie von src/features/part-search/>` lässt `oberflaeche.mjs` gegen eine Kopie
  laufen (sie braucht `node_modules` in einem Elternordner).
- `DEBUG=1` zeigt bei `run.php <Portal>` das Rezept; `PART_SEARCH_RECORDINGS=<Ordner>` lässt `run.php`
  aus den Aufzeichnungen der Erweiterung lernen (setzt `erweiterung.mjs`).

Datumsabhängige Tests leiten ihre Erwartung aus dem Kalender ab, nie aus einem festen Tag: `run.php`
liest Zeitangaben an mehreren Stichtagen (auch Jahresmitte und Jahreswechsel), `korb.sql` legt eigene
Test-Feiertage an (Weihnachten und Neujahr 2026/2027 und ein ungepflegtes Jahr) und prüft „eilig“
nur an Arbeitstagen — am Feiertag kommt heute oder morgen Bestelltes am selben Tag an —, und
`gleich.mjs` rechnet mit einem festen Bezugstag. Auch die Texte in `lesarten.php` gelten für einen
festen Bezugstag (24.12.2026), den `run.php` und `mutation.php` an die Auswertung übergeben.

- Die nachgebauten Portale (`tests/part_search/portale.mjs`) laufen auf Port 18111;
  `/steuerung` zeigt, was sie gezählt haben: Warenkörbe, `danger` (Kasse, Bestellen, Sofortkauf,
  Vergleichen — muss 0 bleiben), `variants`, `ai`.
- **Nachgebaute KI:** `/ki/v1/messages` antwortet wie die Messages-Schnittstelle mit Websuche
  (Fundstellen, ein Angebot, Vergleichsnummern; „NIX“ in der Anfrage: nichts). Der Server fragt sie
  nur, wenn `OSERP_PART_SEARCH_AI_URL` auf `http://127.0.0.1:<Port>/…` zeigt und der Schalter
  `OSERP_PART_SEARCH_ALLOW_LOOPBACK=1` gesetzt ist, nie unter PHP-FPM (`partSearchAiUrl`). So lässt
  sich die zweite Stufe samt Verweisen durchspielen, ohne dass eine Anfrage an die echte KI geht.
