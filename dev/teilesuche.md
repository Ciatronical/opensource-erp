# Online-Teilesuche (LxCars)

Im Auftrag eine Teilenummer eingeben, alle Lieferanten mit „Onlinesuche“ werden
gleichzeitig gefragt. Schalter: Firmenkonfiguration → Funktionen →
„Online-Teilesuche“ (`defaults_oserp.feature_part_search`, nicht gesetzt = an).

## Ablauf einer Suche

| Stufe | Wer | Wann |
|-------|-----|------|
| 1 | eigener Bestand und alle Lieferanten, gleichzeitig | immer bei einer Teilenummer |
| 2 | eBay und weitere Shops, gleichzeitig | wenn in Stufe 1 nichts lieferbar ist |
| 3 | Claude mit Websuche | wenn auch dort nichts lieferbar ist |

Eine Bezeichnung („Bremsscheiben vorne“) geht direkt an Claude, zusammen mit den
Fahrzeugdaten ohne Kennzeichen, FIN und Halter. Zurück kommen Teilenummern, die
sich per Klick bei den Lieferanten suchen lassen.

Ein Aufruf (`searchPartsOnline`), die Antwort kommt zeilenweise (NDJSON), je
Quelle eine Zeile, sobald sie fertig ist.

## Dateien

| Ort | Inhalt |
|-----|--------|
| `backend/api/part_search/lib/engine.php` | gleichzeitiger Abruf (curl_multi), Vorlagen, Netzsperre |
| `backend/api/part_search/lib/source.php` | Ablauf einer Quelle: Sitzung, Anmeldung, Suche |
| `backend/api/part_search/lib/extract.php` | Angebote aus JSON oder HTML lesen |
| `backend/api/part_search/lib/learn.php` | Rezept aus einer Aufzeichnung ableiten, Gegenprobe |
| `backend/api/part_search/lib/ai.php` | Claude-Websuche |
| `backend/portal-runner/part-search.mjs` | Chrome ohne Fenster: einrichten und suchen |
| `backend/browser-extension/` | Erweiterung zum Vormachen, wird als ZIP ausgeliefert |
| `src/features/part-search/` | Oberfläche |
| `tests/part_search/` | nachgebaute Portale und Test |

Tabellen (`backend/upstall/lxcars/company_schema.sql`): `part_search_sources_lxcars`
(Quellen mit Zugang und Rezept), `part_search_presets_lxcars` (offizielle
Schnittstellen), `part_search_hints_lxcars` (Erkennungsmuster, Reihenfolge = Vorrang).
Die beiden letzten kommen aus `company_data/*.csv`. Der Upstall füllt sie nur,
solange sie leer sind; spätere Änderungen an den CSV-Dateien erreichen bestehende
Datenbanken nicht von selbst.

## Einrichten

Alle drei Wege liefern eine Aufzeichnung, aus der `partSearchLearn()` das Rezept ableitet:

1. **Automatisch:** Chrome auf dem Server meldet sich an und sucht die Testnummer.
2. **Browser-Erweiterung:** Der Benutzer macht es einmal vor.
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
  der Vorlage, `vars` und alles aus `extract` (`json`, `html`, `regex`, `cookie`, `header`).
- Filter: `url`, `json`, `b64`, `compact` (nur Buchstaben und Ziffern, groß), `lower`.
- Felder: `number`, `brand`, `description`, `price`, `list_price`, `currency`, `shipping`,
  `availability`, `delivery`, `condition`, `url`, `image`, `key`.
- Ein zweiter `result`-Block ergänzt Preis oder Bestand über das gemeinsame Feld `key`.
- `gross`, `vat`, `currency` stehen in `options` der Quelle. Angezeigt wird netto in EUR,
  umgerechnet mit dem Tageskurs der EZB.

## Sicherheit

- Passwörter, Schlüssel und Sitzungen liegen verschlüsselt in der Datenbank
  (`backend/api/lib/secrets.php`) und verlassen den Server nicht Richtung Browser.
- Adressen im eigenen Netz sind gesperrt, auch als Ziel einer Weiterleitung. Nur der Test
  darf an `127.0.0.1`, nie an andere Geräte.
- Nach einer abgelehnten Anmeldung fragt die Suche diese Quelle nicht mehr, bis die
  Zugangsdaten geändert oder neu getestet sind. Sonst sperrt das Portal den Zugang.
- `api.call.php` macht jede geladene Funktion per `action` aufrufbar. Was Prozesse startet,
  gehört deshalb in eine Klasse (`PartSearchProcess`).

## Grenzen

- Portale mit Bildprüfung oder Einmalcode bei jeder Anmeldung gehen nicht automatisch.
- Baut ein Lieferant sein Portal um, muss die Quelle neu eingerichtet werden.
- Die Vorlagen `intercars_api` und `ebay` folgen der Dokumentation der Anbieter und sind
  ohne Zugangsdaten nicht geprüft. Inter Cars vergibt Zugänge über icapi@intercars.eu.
- Noch nicht gebaut: Text → AAG-Online/Partslink → Originalnummer → Lieferanten.

## Test

```bash
php tests/part_search/run.php            # alle nachgebauten Portale
php tests/part_search/run.php token      # nur eins; DEBUG=1 zeigt das Rezept
```
