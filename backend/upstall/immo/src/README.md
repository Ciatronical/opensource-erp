# Erweiterung immo: Quellen der company_schema.sql

`../company_schema.sql` (Datenmodell der Immoabrechnung) ist eine **erzeugte Datei**. Gepflegt werden die Dateien in diesem
Verzeichnis; `build.py` setzt daraus die Datei zusammen. Der Upstall liest aus `backend/upstall/immo/` nur `company_schema.sql`
und `company_data/*.csv` (siehe `backend/api/lib/upstall.php`): alles unter `src/` wird ignoriert.

Nie `../company_schema.sql` von Hand ändern, die Änderung ginge beim nächsten Bau verloren.

## Bauen und prüfen

```bash
python3 backend/upstall/immo/src/build.py            # baut ../company_schema.sql (deterministisch, ohne Datenbank)
python3 backend/upstall/immo/src/build.py --check    # Exit 1, wenn ../company_schema.sql nicht zur Quelle passt
python3 backend/upstall/immo/src/build.py --lint     # Parser-Fallen und Konventionen (Exit 1 bei Befund)
python3 backend/upstall/immo/src/build.py --stats    # Zahl Tabellen, Indizes, Kommentare, Funktionen, Seed-Zeilen
php backend/tests/immo/run.php                       # Test-Datenbank anlegen, Schema zweimal einspielen, SQL-Tests
```

Reihenfolge vor jedem Abgabestand: `build.py`, `build.py --lint`, `build.py --check`, `php backend/tests/immo/run.php`,
`php tools/check-api-health.php`. Gleiche Quelle ergibt byte-gleiche Ausgabe (keine Zeitstempel).

Weitere Optionen: `--plain` (jede Anweisung einzeln statt in DO-Blöcken, nur für Vergleiche), `--out DATEI`,
`--sync-keys` (schreibt `import_order` in `50-seed/_keys.json` neu, nötig nach neuen oder verschobenen Seed-Tabellen),
`--region-pack DE-BB` (siehe unten).

## Aufbau

| Pfad | Inhalt | Besitzer |
|---|---|---|
| `00-header.sql` | Kopfkommentar der erzeugten Datei (`@N@` und `@I@` setzt der Bau) | Integration |
| `10-tables/NN-<bereich>.sql` | `CREATE TABLE`, ein Block je Tabelle, Eltern vor Kindern | je Bereich |
| `20-indexes/NN-<bereich>.sql` | `CREATE INDEX IF NOT EXISTS ...;` eine Zeile je Index | je Bereich |
| `30-comments/NN-<bereich>.sql` | `COMMENT ON TABLE/COLUMN ...;` eine Zeile je Kommentar | je Bereich |
| `40-functions/00-core.sql` | Funktionen, Trigger-Funktionen, Sichten, Anhängen der Trigger (Rückgrat und Plattform) | Integration |
| `40-functions/p1` bis `p7` | Funktionspakete der Arbeitspakete (anfangs leer) | siehe Tabelle unten |
| `50-seed/<tabelle>.csv` | endgültige Stammdaten (Kataloge, Rechtsdaten) | je Bereich |
| `50-seed/<tabelle>.<paket>.csv` | Seed-Fragment: zusätzliche Zeilen derselben Tabelle aus einem Paket (siehe unten) | je Paket |
| `50-seed/_keys.json` | je Tabelle Konfliktschlüssel, Modus, Spaltentypen; `import_order` | Integration |
| `50-seed-optional/` | Regionspakete, **nicht** in `company_schema.sql` eingebaut | Rechtsstand |
| `60-post.sql` | Nachlauf: Aufräum-Trigger der polymorphen Verweise, Sequenz-Abgleich | Integration |
| `tools/compare_db.py` | vergleicht zwei Datenbanken vollständig (Schema und Seeds) | Integration |
| `build.py` | der Bau | Integration |

Bereiche (Dateinamen in `10-tables`, `20-indexes`, `30-comments` sind gleich): `00-forward`, `00-spine`, `10-contracts`,
`20-meters-settlement`, `30-payments`, `40-documents-ai`, `50-finance`, `60-operations`, `70-platform`; Lückenschluss nach Entwurf 85:
`80-processes` (Vorgangsmaschine), `81-acquisition` (Ankauf), `82-claims-closing` (Forderungen, Periodenabschluss), `83-tenancy-law`
(Mietrecht), `84-money`, `85-operations`, `86-tax-authorities`, `87-disposal-platform`. Spaltenergänzungen bestehender Tabellen stehen
als neue Spalten direkt im `CREATE TABLE` ihres Bereichs (nie `ALTER TABLE`). Verworfene Dubletten (z. B. `public_holidays_immo`,
`fee_bases_immo`, `management_fee_rules_immo`, `reserve_*`) wurden nicht neu angelegt, sondern um Spalten und Seeds erweitert.

**Reihenfolge der Tabellen.** Der Parser legt alle `CREATE TABLE` in Dateireihenfolge an, jeder Fremdschlüssel muss auf eine
vorher definierte Tabelle zeigen. Die Bereiche greifen aber kreuz und quer ineinander (das Rückgrat braucht Kataloge und
Tabellen aus fast allen Bereichen). Deshalb steht in `10-tables/00-forward.sql` (244 Tabellen) alles, was von einem früheren
Bereich per Fremdschlüssel gebraucht wird, in der Reihenfolge der Endfassung; danach folgen die Bereiche mit ihren übrigen
Tabellen. Neue Tabellen gehören in ihren Bereich; verlangt ein Fremdschlüssel eine spätere Tabelle, entweder die Zieltabelle
nach `00-forward.sql` ziehen oder den Verweis als `integer` ohne Fremdschlüssel mit Kommentar anlegen. `--lint` meldet jeden
Vorwärtsverweis.

### Funktionspakete

| Datei | Paket |
|---|---|
| `p1-meters-settlement.sql` | Zähler, Kosten, Abrechnung (Bereich 20) |
| `p2-contracts-rent.sql` | Verträge und Miete (Bereich 10) |
| `p3-payments-ledger.sql` | Zahlungen, Bank, Hauptbuch (Bereich 30) |
| `p4-finance-operations.sql` | Finanzierung, Steuer, Gebäudebetrieb (Bereiche 50, 60) |
| `p5-platform-api.sql` | Plattform und API (Bereich 70) |
| `p6-documents-ai.sql` | Dokumente und KI (Bereich 40) |
| `p7-processes.sql` | Vorgangsmaschine (Start auch als Unter-Vorgang, Erledigen, Überspringen, Zurücksetzen, Wiederholen, Abbrechen, Signale, Fristen nach §§ 187 ff. BGB, `immo_process_wake_due` als Taktgeber, "Heute zu tun", Sicht und API der unaufgelösten Verweise, Verjährungsvorschlag) |

Jedes Paket ändert nur seine Datei. Im Bau folgen die Dateien in Namensreihenfolge (`00-core.sql`, `p1` bis `p7`); ein Paket
darf Funktionen aus `00-core.sql` aufrufen, Funktionen anderer Pakete nur über den Namen zur Laufzeit (plpgsql löst Aufrufe
erst beim Ausführen auf).

## Regeln des Upstall-Parsers (`backend/api/update/update.php`)

* Alle `CREATE TABLE` laufen zuerst, in Dateireihenfolge. Bei vorhandenen Tabellen ergänzt der Parser nur **fehlende Spalten**.
  Eine neue Spalte also einfach in die Tabellendefinition schreiben (am Ende der fachlichen Spalten, vor den Standardspalten
  ist nicht nötig, bestehende Mandanten bekommen sie hinten angehängt).
* **Kein `ALTER TABLE`** in der Datei. Umbenennen, Typ ändern oder Spalte löschen geht nicht über den Upstall.
* Das erste `);` beendet eine Tabellendefinition: kein `);` im Tabellenkörper (auch nicht in Literalen oder Kommentaren).
* Kein `--` und kein `/*` in Zeichenketten-Literalen (der Parser entfernt Kommentare naiv per Regex). Die Seed-Erzeugung trennt
  solche Zeichenfolgen automatisch durch Verkettung.
* Spaltennamen beginnen nicht mit `check`, `unique`, `constraint`, `primary`, `foreign`.
* Veränderliche Wertemengen sind Katalogtabellen mit Fremdschlüssel, kein `CHECK ... IN (...)` mit Textliste.
* Funktionen nur `CREATE OR REPLACE FUNCTION` mit Dollar-Quoting; Sichten `DROP VIEW IF EXISTS` + `CREATE VIEW`; Trigger
  `DROP TRIGGER IF EXISTS` + `CREATE TRIGGER`.
* Der jsonb-Operator `?` darf nicht in Funktionskörpern stehen (PDO liest ihn als Platzhalter): `jsonb_exists()` oder `@>`.
* Fachfehler nur über `immo_raise(code, text, params)`.
* `INSERT` und `DO` laufen bei **jedem** Update erneut, also idempotent schreiben (`ON CONFLICT`).
* Kein `INSERT INTO defaults_oserp` (Defaults entstehen automatisch aus dem Quellcode).
* Keine echten IBAN, keine Namen realer Personen oder Mieter in Quellen, Kommentaren, Seeds und Tests. Platzhalter-IBAN:
  `DE00 0000 0000 0000 0000 00`.

`build.py --lint` prüft die Regeln, soweit sie maschinell prüfbar sind (Parser-Nachbildung, Literale, verbotene Spaltenanfänge,
`ALTER TABLE`, `CHECK` mit Textliste, Fremdschlüssel nach vorn, Tabellenkommentar je Tabelle, Spalten der Kommentare, Seed-CSV
gegen Tabelle und Schlüssel, `?` in Funktionen, IBAN-ähnliche Zeichenfolgen, `defaults_oserp`).

## Einspielzeit: Bündelung

Der Bau fasst Massenanweisungen in `DO`-Blöcke mit eigenem Dollar-Tag zusammen (der Parser zerlegt sie nicht, er behandelt
`DO $tag$ ... $tag$;` als eine Anweisung):

| Teil | Bündel | Tag |
|---|---|---|
| Kommentare | je Bereich, höchstens 600 je Block | `$immo_comments$` |
| Indizes | je Bereich, höchstens 300 je Block (`CREATE INDEX IF NOT EXISTS` prüft in der Datenbank selbst) | `$immo_indexes$` |
| Stammdaten | je 25 Tabellen ein Block | `$immo_seed$` |

Dadurch entfallen rund 9000 Roundtrips samt Existenzprüfung je Index. Messwerte (dieser Rechner, `vermietung` als Vorlage,
`updateDatabaseSchema()`): vorher Erstlauf 18,9 s, Folgelauf 5,0 s; nachher Erstlauf 15 bis 16 s, Folgelauf 2,6 bis 2,8 s.
Der Erstlauf ist nicht weiter zu drücken: Datenbankseitig kostet jeder Index (die 931 eigenen plus die rund 570 für
Primärschlüssel und eindeutige Einschränkungen) etwa 7 ms, weil PostgreSQL beim Aufbau eines WAL-protokollierten btree-Index
dessen Datei synchronisiert (`CREATE INDEX` auf einer temporären oder ungeloggten Tabelle kostet unter 1 ms). Reines `psql`
auf derselben Datei braucht ebenfalls rund 16 s. Das Erstellen läuft in einer Transaktion; das PHP-FPM-Limit von 30 s bleibt
eingehalten, trotzdem das erste Einspielen bevorzugt über `tools/oserp-upstall.php --client N` starten.

## Änderungen durchführen

**Neue Tabelle.** Block in `10-tables/<bereich>.sql` (an die fachlich passende Stelle, Fremdschlüsselziele davor), Indizes in
`20-indexes/<bereich>.sql`, `COMMENT ON TABLE` und je Spalte ein `COMMENT ON COLUMN` in `30-comments/<bereich>.sql`
(Tabellenkommentar zuerst). Standardspalten und Trigger wie bei den vorhandenen Tabellen. Danach Bau, `--lint`, Tests.

**Neue Spalte.** In die Tabellendefinition einfügen (nicht per `ALTER TABLE`), Kommentarzeile ergänzen. Mandanten-Datenbanken
bekommen die Spalte beim nächsten Update angehängt; die Reihenfolge im Quelltext gilt nur für frische Datenbanken.

**Neue Seed-Zeile.** Zeile in `50-seed/<tabelle>.csv` anhängen (Kopfzeile = Spaltennamen, UTF-8, leere Zelle = NULL bzw. DEFAULT
bei NOT NULL mit Vorgabe). Der Schlüssel steht in `_keys.json`; Modus `do_nothing` fügt neue Zeilen ein und lässt Änderungen
des Mandanten stehen, `update_if_system_revision` aktualisiert Systemzeilen nur bei höherer `seed_revision` (bei Änderungen an
Systemzeilen die `seed_revision` erhöhen), `insert_where_not_exists` fügt nur ein, wenn der natürliche Schlüssel fehlt. Neue
Seed-Tabelle: CSV anlegen, Eintrag in `_keys.json` (Spalten mit Typ, `notnull`, `default`), dann `build.py --sync-keys`.
Spalten ohne Typangabe lehnt `--lint` ab.

**Seed-Fragmente.** Ein Paket, das Zeilen zu einer fremden Seed-Tabelle beisteuert, legt `50-seed/<tabelle>.<paket>.csv` an
(Paketname: Kleinbuchstaben, Ziffern, Unterstrich; z. B. `api_functions_immo.p7.csv`), statt die Hauptdatei zu ändern. Die
Kopfzeile ist gleich der Hauptdatei oder eine Teilmenge ihrer Spalten (nicht genannte Spalten bleiben leer, also NULL).
Schlüssel und Modus kommen aus `_keys.json` der Haupttabelle; hat die Tabelle keine Hauptdatei, bildet das Fragment die Datei
(Eintrag in `_keys.json` trotzdem nötig). Fragmente werden hinter der Hauptdatei in Namensreihenfolge eingelesen. `--lint`
meldet einen doppelten Schlüssel über Hauptdatei und alle Fragmente als Fehler, ebenso unbekannte Spalten. Test:
`python3 backend/tests/immo/test_seed_fragments.py`.

**Neue Funktion.** In die Paketdatei des Besitzers (`40-functions/pN-*.sql`) als `CREATE OR REPLACE FUNCTION ...`, mit
`COMMENT ON FUNCTION`. Sichten und Trigger wie oben. Tests dazu in `backend/tests/immo/sql/`.

## Tests (`backend/tests/immo/`)

* `bootstrap.php` legt die Wegwerf-Datenbank an (`IMMO_TEST_DB`, Standard `oserp_immo_test`, muss mit `oserp_immo_` beginnen;
  Vorlage `IMMO_TEST_TEMPLATE`, Standard `vermietung`, Kopie per `pg_dump | psql`) und spielt `company_schema.sql` über den
  echten `updateDatabaseSchema()` ein (zweimal, mit Zeitmessung, Abbruch bei Fehlern).
* `run.php` führt danach `sql/*.sql` in Namensreihenfolge per `psql` aus (`ON_ERROR_STOP`). Jede Datei läuft in
  `BEGIN ... ROLLBACK`, meldet Fehler per `RAISE EXCEPTION` und Erfolg per `RAISE NOTICE 'OK <name>'`.
  Optionen: `--keep` (Datenbank behalten, sonst wird sie am Ende gelöscht), `--no-reset` (vorhandene Datenbank weiterverwenden,
  nur das Schema neu einspielen; für schnelle Iteration), `--only <muster>`.
* `sql/000-schema.sql` Grundprüfungen, `sql/010-spine.sql` Rückgrat, `sql/1NN-praxis-fNN.sql` Praxis-Regressionsfälle
  (erfundene Namen und Objekte; Ablehnungen, die der Entwurf verlangt, prüft die Hilfsfunktion `pg_temp.expect_fail`).

* `sql/800` bis `sql/806` Lückenschluss: `800` Schema (Tabellenzahl, Dubletten, Kommentare, Seeds mit Fremdschlüsseln, Verzeichnisse,
  Zahl der unaufgelösten Verweise als `NOTICE`), `801` Bedingungen, Werktage, Fristen, Verjährung, Periodenabschluss, `802` Fehlerfälle,
  Sichtbarkeit und API, `803` bis `806` die vier Szenarien (Hauskauf mit Abbruch, Mieterwechsel, Modernisierung mit Härteeinwand,
  Mieterhöhung § 558 und Beurkundungsfrist) als durchgespielte Vorgänge.

## Vergleich zweier Datenbanken

`python3 tools/compare_db.py <db_a> <db_b>` vergleicht Tabellen, Spalten (Typ, Vorgabe, NOT NULL, Reihenfolge), Constraints,
Indizes, Kommentare, Funktionen (Quelltext), Trigger, Sichten, Sequenzen und die Zeilen aller `*_immo`-Tabellen
(Zeitstempelspalten ausgenommen). Gebrauch: vor einer Umbauaktion den bisherigen Stand in eine Wegwerf-Datenbank
`oserp_immo_ref` einspielen, nach dem Bau in `oserp_immo_new`, beide vergleichen. Beide Namen müssen mit `oserp_immo_` beginnen.

## Regionspaket Brandenburg (optional)

`50-seed-optional/region_pack_DE-BB/` enthält Gebiete (`regions_immo.csv`) und die dazugehörigen Rechtsparameter
(`legal_params_immo.csv`: Kappungsgrenzen und Mietpreisbremse je Gemeinde). Es steht **nicht** in `company_schema.sql`, damit
Mandanten ohne Brandenburg keine fremden Gebiete bekommen. Einspielen in eine Mandanten-Datenbank:

```bash
python3 backend/upstall/immo/src/build.py --region-pack DE-BB | psql -h localhost -U postgres -d <mandanten-db> -v ON_ERROR_STOP=1
```

Die Ausgabe ist eine Transaktion aus `INSERT ... ON CONFLICT` (idempotent, Mandantenänderungen bleiben). Der Status je Zeile steht in der CSV (Spalte `status_code`); `verified` nur mit Quelle und Stand.
