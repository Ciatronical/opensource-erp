# Immoabrechnung (Erweiterung immo) – Oberfläche

Oberfläche der Hausverwaltung für private Vermieter und Verwalter. Logik und Daten liegen in der Datenbank
(`backend/upstall/immo/`); die Oberfläche ruft nur `store.immoCall` / `store.immoBatch` auf (PHP-Weiche
`backend/api/immo/`). Verbindliche Schnittstellen: siehe `CONTRACT.md` der Umgebung, Quelltext der Bausteine
und `backend/tests/immo/devstack/README.md`.

## Gliederung (Modulkopf)

Wenige Hauptpunkte, darunter die Unterpunkte. Jede Datei `routes/<bereich>.routes.js` liefert ihre Reiter als
`export const nav = [{ name, title, icon, sort, group }]`; `group` ist der Schlüssel eines Hauptpunkts
(`overview objects tenants money billing documents acquisition tasks admin`, festgelegt in `views/immo.layout.vue`).
Am Schreibtisch stehen die Hauptpunkte als Reiter mit der Unterzeile darunter, auf dem Handy (unter 960 px) ein
Menü-Knopf mit Text und aufklappbaren Gruppen. Eigentümerwahl, Suche (Strg+K) und Gewinn-Anzeige bleiben immer sichtbar.

| Hauptpunkt | Unterpunkte (Routen-Namen) |
|---|---|
| Übersicht | `immo` |
| Objekte | `immo-objects` (Baum), `immo-meters` (Zähler), `immo-operations` (Betrieb) |
| Mieter & Verträge | `immo-contracts`, `immo-parties`, `immo-rent-increases`, `immo-deposits` |
| Geld | `immo-money-bank`, `-accounts`, `-dunning`, `immo-money` (Gewinn), `-charges`, `-outlook`, `-owner`, `-close` |
| Abrechnung | `immo-billing` (Nebenkostenabrechnung; weitere Bildschirme hängen sich mit `group: 'billing'` an) |
| Dokumente & Post | `immo-documents`, `immo-letters` |
| Ankauf & Finanzen | `immo-acquisition`, `immo-finance` |
| Aufgaben | `immo-processes`, `immo-clarifications`, `immo-reminders`, `immo-compliance` |
| Verwaltung | `immo-entities-overview` (Alle Daten), `immo-settings` |

Akten (Haus, Vertrag, Mietkonto …) halten über `meta.immo_nav` ihren Eintrag aktiv. Der Assistent „Haus anlegen“
(`immo-wizard`) steht unter Objekte, ist aber auch Schnellzugriff der Übersicht.

## Startseite

`views/immo.dashboard.vue` mit `components/dashboard/useDashboard.js`: alle Karten kommen in **einem** `immoBatch`.
Fehlt eine Fachfunktion (`IMMO_FUNCTION_UNKNOWN`), wird sie aus dem Aufruf genommen und der Batch wiederholt; die Karte
zeigt „wird mit dem Fachpaket verfügbar“. Reihenfolge der Karten nach Dringlichkeit (Stufe 3 bis 0).

## Glossar (einheitliche Begriffe)

| Begriff | Bedeutung | Tabelle |
|---|---|---|
| Eigentümer | Rechtsträger, dem Häuser gehören (Person, GbR, Gesellschaft); alle Geldflüsse hängen an ihm | `owners_immo` |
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
