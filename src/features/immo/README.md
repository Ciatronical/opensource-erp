# Immoabrechnung (Erweiterung immo) – Oberfläche

Oberfläche der Hausverwaltung für private Vermieter und Verwalter. Logik und Daten liegen in der Datenbank
(`backend/upstall/immo/`); die Oberfläche ruft nur `store.immoCall` / `store.immoBatch` auf (PHP-Weiche
`backend/api/immo/`). Verbindliche Schnittstellen: siehe `CONTRACT.md` der Umgebung, Quelltext der Bausteine
und `backend/tests/immo/devstack/README.md`.

## Gliederung (Modulkopf)

Leitbild: **Ort → Haus → Wohnung**, so wie man vor Ort davorsteht. Es gibt keine Eigentümerschicht in der Oberfläche:
alle Häuser verwaltet die Firma. Intern bleibt `owners_immo` bestehen; `immo_api_boot` liefert `company_owner_id`,
der Store setzt daraus `store.owner_id` (fehlt er, legt `immo_api_company_owner_ensure` ihn an). Eigentümerfelder in
Dialogen sind mit `v-if="!store.owner_id"` ausgeblendet.

Der Kopf (`views/immo.layout.vue`) hat vier Wege und ein Menü „Mehr“:

| Weg | Route | Inhalt |
|---|---|---|
| Häuser | `immo` (`views/immo.objects.vue`) | Grundansicht: Orte als Knöpfe, darunter die Häuser des Orts |
| Heute | `immo-today` (`views/immo.dashboard.vue`) | Aufgaben, Zu klären, Fristen |
| Geld | `immo-money-*` | Bank, Mietkonten, Mahnungen, Gewinn |
| Post | `immo-documents`, `immo-letters` | Dokumente und Schreiben |
| Mehr | übrige `nav`-Einträge | Listen, Geld und Finanzen, Büro |

Jede Datei `routes/<bereich>.routes.js` liefert ihre Einträge weiter als `export const nav = [{ name, title, icon, sort, group }]`.
Suche (Strg+K) und Gewinn-Anzeige bleiben immer sichtbar. Akten halten über `meta.immo_nav` ihren Weg aktiv.

### Haus und Wohnung

Ein Klick auf ein Haus öffnet es groß (`immo-building`, `views/immo.place.vue`, Übergang über die View Transitions API):
links der Hausschnitt (`components/visual/house-schema.vue`), rechts das, was zum Haus gehört (`components/place/place-house.vue`:
Zähler des Hauses, Tonnen für alle, Nebenkostenabrechnung). Ein Klick auf eine Wohnung (`immo-unit`, dieselbe Ansicht) zeigt
`components/place/place-unit.vue`: wer dort wohnt, Miete und Mietkonto, Zähler, Mülltonnen, Schlüssel, frühere Bewohner.
Daten: `immo_api_visual_portfolio`, `immo_api_visual_building`, `immo_api_visual_unit` (`40-functions/p9g-visual.sql`).

- **Tarifcheck steht nur am Zähler** (`place-meters.vue`), und nur wenn der Zähler an einem Liefervertrag hängt (`has_tariff`).
- **Mülltonnen** sind Anlagen (`assets_immo`, Gruppe `waste`, Arten `bin_*`), über `asset_units_immo` einer Wohnung oder dem Haus zugeordnet.
- **Kurznamen** werden berechnet, nicht gespeichert: `immo_short_building` („Garzin-Dorfstr.34A“), `immo_short_unit`
  („Garzin-Dorfstr.34A-EG-links“). Die generische Bezeichnung (`immo_gen_label_expr`) nutzt sie für Häuser, Einheiten und Verträge;
  `immo_label_unit` / `immo_label_building` bleiben für Brieftexte unverändert.

## Startseite („Heute“)


`views/immo.dashboard.vue` mit `components/dashboard/useDashboard.js`: alle Karten kommen in **einem** `immoBatch`.
Fehlt eine Fachfunktion (`IMMO_FUNCTION_UNKNOWN`), wird sie aus dem Aufruf genommen und der Batch wiederholt; die Karte
zeigt „wird mit dem Fachpaket verfügbar“. Reihenfolge der Karten nach Dringlichkeit (Stufe 3 bis 0).

## Glossar (einheitliche Begriffe)

| Begriff | Bedeutung | Tabelle |
|---|---|---|
| Eigentümer | Nur intern: Rechtsträger der Häuser, in der Oberfläche immer die Firma | `owners_immo` |
| Person | Mieter, Pächter, Eigentümer, Dienstleister, Interessent (eine Person kann mehrere Rollen haben) | `parties_immo` |
| Grundstück | Flurstück(e) mit Besitzart (Eigentum, Pacht, Erbbaurecht) | `plots_immo` |
| Haus | Gebäude auf einem Grundstück | `buildings_immo` |
| Einheit | Wohnung, Gewerbe, Garage, Stellplatz; kleinste vermietbare Sache | `units_immo` |
| Vertrag | Miet-, Pacht- oder Nebenvertrag; „Wir erhalten“ / „Wir zahlen“ | `contracts_immo` |
| Mieterhöhung | Erhöhung nach § 558 (Vergleichsmiete), Index, Staffel, § 559 (Modernisierung), § 560 (Betriebskosten) | `rent_increases_immo` |
| Kaution | Mietsicherheit mit Raten, Buchungen, Anlage und Rückgabe | `deposits_immo` |
| Sollstellung | Monatlich fällige Forderung aus dem Vertrag (Miete, Vorauszahlung) | `charges_immo` |
| Zahlung / Bank-Eingang | Zahlungseingang, der einer Forderung zugeordnet wird | `payments_immo` |
| Mietkonto | Forderungen und Zahlungen je Vertrag, verrechnet nach §§ 366/367 BGB | (Sicht auf `charges_immo`, `payments_immo`) |
| Mahnung | Mahnstufe mit Verzugszinsen und Gebühr | `dunnings_immo` |
| Zähler / Messstelle | Gerät oder Messpunkt im Zählerbaum (Haupt-, Unter-, Wärmemengenzähler) | `meter_points_immo` |
| Ablesung | Zählerstand zu einem Datum, mit Plausibilitätsprüfung | `meter_readings_immo` |
| Ablesetour | Rundgang zum Ablesen mehrerer Zähler | `reading_rounds_immo` |
| Nebenkostenabrechnung | Jahresabrechnung der Betriebs- und Heizkosten je Mieter | `settlements_immo` |
| Kostenposition | Einzelne Kosten (Rechnung) einer Kostenart im Abrechnungszeitraum | `cost_items_immo` |
| Darlehen | Finanzierung mit Zinsbindung, Tilgungsplan, Sondertilgung | `loans_immo` |
| Ankauf / Kandidat | Kaufinteressent-Objekt mit Kalkulation, Prüfung, Finanzierung | `prospects_immo`, `acquisitions_immo` |
| Dokument | Beleg oder Unterlage mit Verknüpfungen und KI-Auslesung | `documents_immo` |
| Schriftverkehr | Brief oder E-Mail an eine Person, mit Vorlage und Versandstatus | `communications_immo` |
| Vorgang | Geführter Ablauf aus Schritten (z. B. „Haus kaufen“, „Mieterhöhung“) | `processes_immo` |
| Zu klären | Offene Frage, die eine Annahme ersetzt oder die Abrechnung sperrt | `clarifications_immo` |
| Frist / Erinnerung | Gesetzliche oder vertragliche Frist, die abläuft | `deadlines_immo` |
| Rechtsprüfung | Prüfregeln mit Rechtsgrundlage; Befunde sind sperrend oder Hinweis | `compliance_findings_immo` |
| Entwurf (Assistent) | Zwischenstand von „Haus anlegen“, 30 Tage gespeichert | `setup_drafts_immo` |
| Vorlage (Assistent) | Haustyp-Muster (Einheiten, Heizung, Zählerbaum, Kostenarten) | `setup_templates_immo` |

## Prüfen

```
backend/tests/immo/devstack/devstack.sh status        # PHP 8791, Vite 5791
node backend/tests/immo/devstack/check_i18n.mjs        # Schlüssel in allen Sprachdateien (locales/ und views/**/locales/); --strict
node backend/tests/immo/devstack/ui_smoke.mjs          # Rauchtest; --only=nav,dashboard,… ; --all schließt alle smoke/<bereich>.mjs ein
node backend/tests/immo/devstack/smoke/nav.mjs         # Navigation, Startseite, Handy-Menü, Assistent
npm run check:routes
```
