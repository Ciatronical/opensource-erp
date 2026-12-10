# Stand der Umsetzung (Immoabrechnung, Stufe 2b zusammengeführt)

Stand: 2026-12-09. Erzeugte Datei `../company_schema.sql`: 796 Tabellen, 1355 Indizes, 9256 Kommentare (Tabellen 796, Spalten 8460), 6753 Seed-Zeilen (460 Seed-Tabellen), 1530 Funktionsdefinitionen (1508 Namen, davon 356 freigegebene API-Funktionen), 11 Sichten, 6,1 MB / 71350 Zeilen.

Tests: 194 Dateien unter `backend/tests/immo/sql`. `build.py --lint`: 0 Befunde, `--check`: aktuell. Gesamtlauf auf frischer Datenbank (`php backend/tests/immo/run.php --keep`): 193 bestanden, 1 fehlgeschlagen (916: Erwartung zu `tax.15a_years` passte nach dem Ergänzen des Rechtsparameters nicht mehr; Test angepasst und einzeln auf der frischen Datenbank bestanden, Schema unverändert seit dem Lauf). Gesamtdauer rund 18 Minuten.

Einspielzeit (Upstall-Parser `updateDatabaseSchema`, frische Datenbank, Rechner ohne weitere Last): Erstlauf 27,0 s, Folgelauf 7,0 s (siehe Abschnitt Einspielzeit).

## Pakete

| Paket | Dateien in `40-functions` | Stand |
|---|---|---|
| Rückgrat, Sichtbarkeit, Fehler, Regelmotor | 00-core.sql | fertig; `immo_api` übersetzt jetzt auch Programmfehler (alles außer IMMO_*-Fachfehlern, Sperren, Abbrüchen und Ressourcenfehlern) zentral in `IMMO_INTERNAL`, der Originaltext geht nur ins Serverprotokoll |
| P1 Zähler, Kosten, Abrechnung | p1a, p1a2, p1a3, p1a4 (Zähler, Ablesungen, Plausibilität, API), p1b (Abrechnungskern: Rahmen, Verbrauch, Kosten, Verteilung, Rundung), p1c (Tarife, Vergleich), p1d (Struktur: `immo_setup_building`, Strukturänderungen), p1e (Heizung HeizkostenV), p1f (CO2KostAufG), p1g (Lebenszyklus: Prüfen, Festschreiben, neue Fassung, Zugang, Einwendung, Sperre), p1h (Regeln), p1i (API) | fertig; Profile `legal` und `replica`; Referenzfälle TF1, TF2, TF2b als Sollzahlentests (292 bis 294) |
| P2 Verträge und Miete | p2a bis p2h | fertig |
| P3 Zahlungen, Bank, Hauptbuch | p3a bis p3g | fertig; Sollstellung aus der Abrechnung (`immo_charges_from_settlement`) läuft über den Abrechnungskern |
| P4 Finanzierung, Steuer, Gebäudebetrieb | p4a-*, p4b-* | fertig |
| P5 Plattform und API | p5-platform-api.sql | fertig |
| P6 Dokumente und KI | p6a bis p6g | fertig |
| P7 Vorgangsmaschine | p7-processes.sql | fertig |
| P8 Generische Entitäten | p8-generic-entities.sql | fertig |
| Zusammenführung | p9-merge, p9-rules, p9b-loose-ends, p9c-rules-rest | `immo_tick`, `immo_period_close`, Verkauf (Wertermittlung, Schlussabrechnung), Regelfunktionen der Abrechnung; p9c: die letzten sechs Regeln ohne Funktion plus SET-READINGS-COMPLETE |

## Stufe 2b (diese Zusammenführung)

* Abrechnungskern, Heizung, CO2, Lebenszyklus, Regeln und API (Pakete p1b bis p1i) sind im Bau; die Anforderungen der Pakete sind eingearbeitet oder unten begründet abgelehnt.
* Geändert in dieser Stufe: `immo_charges_generate` übernimmt die Abrechnungsart der Position auch aus dem Positionsartenkatalog (`COALESCE(i.settlement_kind_code, item_type.settlement_kind_code)`, Antwortliste der Vorschau); `immo_reading_kind_order` ordnet am selben Tag den Ausbau-Endstand des alten Geräts vor den Einbau-Anfangsstand des neuen (Zählerwechsel am Tauschtag rechnete falsch); `immo_api` mit zentraler Übersetzung von Rohfehlern; Rechtsparameter `tax.15a_years` (10 Jahre, Status to_verify) für die Wertermittlung beim Verkauf.
* `immo_rules_missing_functions()` liefert 0 Zeilen (vorher 6): neue Datei `p9c-rules-rest.sql` mit `immo_rule_registration_notice_14d`, `immo_rule_work_order_repair_recoverable`, `immo_rule_work_order_modernization_559`, `immo_rule_defect_notice_ack`, `immo_rule_defect_reduction_basis`, `immo_rule_gobd_number_gapless`; dazu die neue Regel SET-READINGS-COMPLETE (Seed-Fragment `compliance_rules_immo.m2.csv`, Test 932).
* Selbstprüfung `immo_platform_selfcheck()`: Befund 1 ist die Einstellung `default_region_code` (setzt der Anwender oder der Assistent). Befund 2 ist die Rechtsprüfung: 124 Rechtsparameter stehen auf `to_verify` (fachliche Freigabe der Rechtsstände durch einen Fachkundigen steht aus; nichts davon wird im Code angenommen, fehlende Werte werfen IMMO_LEGAL_PARAM_MISSING). Alle anderen Prüfungen (Regelfunktionen, API-Katalog, Rechte, Sequenzen, Protokolltrigger) ohne Befund.
* Offene Verweise der Vorgangsvorlagen (`immo_process_unresolved_refs_v`): vorher 86 (Regel 35, Formular 51, Funktion 0), jetzt 85 (Regel 34, Formular 51, Funktion 0). Die 34 Regelcodes sind Checklisten der Vorlagenschritte (Ankauf, Verkauf, Modernisierung, Steuer, Zähler und weitere) ohne eigene Prüffunktion; die Schritte laufen als manuelle Bestätigung (Hinweis `rule_inactive`). Die 51 Formulare entstehen mit der Oberfläche. Verbunden wurde SET-READINGS-COMPLETE.

## Einspielzeit

Messung (Upstall-Parser, frische Datenbank): Erstlauf 27,0 s, Folgelauf 7,0 s. Ziele (Erstlauf unter 20 s, Folgelauf unter 5 s) sind nicht erreicht. Aufteilung, gemessen mit `psql` je Teil der Datei:

| Teil | Erstlauf | Folgelauf |
|---|---|---|
| Tabellen (796) | 13,5 s | 0,1 s |
| Indizes (1355) | 9,8 s | 0,1 s |
| Kommentare (9256) | 0,25 s | 0,3 s |
| Funktionen (1530) | 1,0 s | 1,0 s |
| Stammdaten (6753 Zeilen) | 0,35 s | 0,2 s |
| Nachlauf | 0,2 s | 0,2 s |
| Summe Datenbank | 25,0 s | 1,9 s |

* Der Erstlauf ist durch Dateisynchronisation je angelegter Relation bestimmt: etwa 6 bis 8 ms je Index und je Tabelle (Probe: 300 einfache Tabellen mit Primärschlüssel 4,9 s, ohne Primärschlüssel 2,6 s). Es entstehen rund 3000 Index- und Tabellendateien (796 Primärschlüssel, Toast-Tabellen mit Index, 570 Eindeutigkeitsindizes, 1355 eigene Indizes). Ohne Wegfall von Indizes oder Änderung des Servers (fsync) ist das nicht zu senken; nur 26 eigene Indizes sind Präfix eines anderen und wären redundant (rund 0,2 s), das Risiko lohnt nicht.
* Der Folgelauf besteht zu mehr als der Hälfte aus dem Zerlegen der 6 MB großen Datei im Upstall-Parser (`splitSqlStatements`, Zeichenschleife in PHP, 3 bis 4 s; reine Parserzeit ohne Datenbank gemessen) plus rund 1600 Einzelabfragen je Tabelle. Der Parser darf nicht geändert werden. Eine kürzere Datei ohne Verlust (Kommentare sind schon in den DO-Blöcken gebündelt, Funktionskörper tragen Einrückung) ist nur durch Entfernen von Einrückung möglich und wurde verworfen (Lesbarkeit der Funktionen in der Datenbank).
* Auf schnelleren Servern (Dateisynchronisation unter 1 ms) sinkt der Erstlauf entsprechend; er bleibt unter dem PHP-FPM-Limit von 30 s nur mit `tools/oserp-upstall.php --client N` sicher.

## Testnummernkreise

| Bereich | Inhalt |
|---|---|
| 000 bis 010 | Schema, Rückgrat |
| 101 bis 119 | Praxisfälle f01 bis f11 |
| 200 bis 209 | p1 und v1: Abrechnungskern, Nachrechnung (Betriebskosten, Heizung, CO2, Schätzung) |
| 210 bis 219 | s1: Betriebskosten, Mieterwechsel, Leerstand |
| 230 bis 259 | s5 (Warmwasser, Heizung), s6 (CO2), s7 (Lebenszyklus, Befunde) |
| 270 bis 279 | s2: Tarife |
| 280 bis 289 | Änderung, Fuzz, Setup (`immo_setup_building`) |
| 290 bis 299 | s8: Referenzfälle TF1 (292), TF2 (293), TF2b (294); vp1 |
| 300 bis 399 | p2 und vp2: Verträge, Miete, Kündigung, Kaution, Fuzz der Vertrags-API |
| 400 bis 489 | p3 und vp3: Zahlung, Abgleich, Sollstellung |
| 500 bis 599 | p4 und vp4: Finanzierung, Betrieb, Fuzz |
| 600 bis 689 | Plattform, Rechte, vp5 |
| 700 bis 799 | p6 und vp6: Dokumente, KI, Schreiben |
| 800 bis 889 | gap und vgap: Lückenschluss, Vorgänge |
| 900 bis 929 | Integration (900 bis 906), merge, s4 (910 bis 916) |
| 930 bis 939 | Durchstich (930), Leistung 60 Einheiten (931), Stufe 2b: Regeln und Fehlerübersetzung (932) |
| 940 bis 949 | v2: Sicherheit, Geltungsbereich, Sperren, Vorgang, Setup, Protokoll |
| 950 bis 979 | generic: generische Schicht (Metadaten, Fuzz, Injektion, alle Tabellen, Leistung) |

Nebenläufigkeit: `php backend/tests/immo/concurrency.php` (6 Szenarien).

## Laufzeiten der Tests

Der größte Teil der Gesamtlaufzeit entfällt auf Fuzz-Tests (392 Vertrags-API rund 3 Minuten, 593/590 Fuzz Paket 4, 940 Fuzz der ganzen API rund 5 Minuten, 976, 950, 955, 957). Test 965 prüft eine Laufzeitgrenze (Metadaten unter 100 ms) und ist unter Last empfindlich (einmal 167 ms gemessen, im Gesamtlauf bestanden). Test 931 (60 Einheiten, 2196 Ablesungen): Berechnung rund 4,4 s.

## Anforderungen der Pakete: Entscheidung

Eingearbeitet: Abrechnungsart aus dem Positionsartenkatalog (p3a); Sortierung Ausbau vor Einbau am selben Tag (p1a); zentrale Fehlerübersetzung (00-core); Rechtsparameter `tax.15a_years`; die sechs fehlenden Regelfunktionen; Platzhalter-IBAN im Test 289c; `build.py --sync-keys`; Namen aus echten Unterlagen in Tests neutralisiert (Tests 301 bis 307 "Sonderfall Erhöhungssperre", 292, 403).

Bereits erledigt vorgefunden: Fragmente `*.s1/s6/s7.csv` im Bau, fehlende Kommas in 96-s6-co2, `immo_settlement_calculate` und `immo_tariff_compare` mit jsonb-Signatur (als `immo_api_calculate_settlement`, `immo_api_check_tariff`, `immo_api_compare_tariff` freigegeben), p1e/p1f ersetzen die Platzhalterschritte, Test 215 angepasst, immo_setup_building in p1d.

Begründet nicht umgesetzt:

* `api_functions_immo.min_role_code` wird nicht durchgesetzt (Rechte werden über die Rechtecodes je Aktion und den Geltungsbereich geprüft; `min_role_code` ist die Orientierung der Oberfläche). Das Durchsetzen ist eine Produktentscheidung mit Auswirkung auf alle Rollen und wurde nicht ohne Freigabe eingebaut. Folge: ein Sachbearbeiter hat `masterdata.write` und kann Strukturänderungen ausführen, die der Katalog als Verwalteraktion ausweist.
* `contract_cost_terms_immo` (Entwurf c11) ist als Tabelle nicht angelegt; `immo_change_tenant_connection` kann die Umlage des Mediums deshalb nicht beenden. Bewusst nicht ergänzt: Zuschnitt der Tabelle gehört in den Entwurf.
* Vorlagen und Oberfläche: das Muster `main_with_rest` braucht `rest_to`; das ist Sache der Oberfläche (keine Seed-Zeile betroffen).
* Vorgangsvorlagen: 34 Regelcodes und 51 Formularcodes ohne Ziel (siehe oben).

## Offene Punkte

* **TF3 und TF3b** (Referenzfälle mit Teilzeilen und Differenz) sind nicht gebaut; es fehlten die Eingabedaten zu den Sollzahlen. Nichts ist geschätzt.
* Erstlauf 27 s und Folgelauf 7 s liegen über den Zielwerten (Ursache siehe Einspielzeit).
* Die Selbstprüfung meldet 124 Rechtsparameter mit Status `to_verify`, darunter Gradtage-Promille, CO2-Parameter, Wärmelieferung 1,15, Wärmepumpe 0,3, Mischnutzung, `tax.15a_years`, `grest.rate_pct` je Bundesland. Die fachliche Freigabe steht aus.
* Kostenarten: 35a-Kennzeichen für Aufzug, Prüfungen und Wartungen zu prüfen; Fundstelle bei `fiber_network` gemischt.
* Test 289c ist nach der IBAN-Korrektur sauber; Test 604 verwendet `ALTER TABLE ... DISABLE TRIGGER` (nur im Test, nicht im Schema).
* Die Entwicklungsdatenbank `oserp_immo_dev` ist eine Kopie von `vermietung` und enthält ältere, inzwischen gestrichene Vorlagenschritte (vier Zielfunktionen `immo_deposit_settlement`, `immo_rent_index_calc` zeigen ins Leere); in einer frischen Datenbank gibt es sie nicht.
* Fälligkeitsquellen (`reminder_sources_immo`) fehlen für: registration_confirmation, utility_statement, meter_reading_due, supply_*, plausibility_open, bank_unmatched, loan_special_termination, speculation_end, property_tax, warranty, insurance_notice.
* Schuldzinsen aus dem Darlehen gelangen nicht automatisch in die Ergebnisrechnung (manueller Posten `pl_entries_immo`).
* Modernisierung hat keine eigene Spalte für das Bauende (`modernizations_immo.extra`).
* Erstlauf auf Servern mit knappem `max_locks_per_transaction`: einmal "out of shared memory" beobachtet (DO-Blöcke zu 300 Indizes); bei Bedarf Bündel verkleinern.
* Periodensperre: `immo_period_close` vorhanden; Oberfläche fehlt.

## Bedienung

```bash
python3 backend/upstall/immo/src/build.py --lint     # 0 Befunde erwartet
python3 backend/upstall/immo/src/build.py            # offizieller Bau nach ../company_schema.sql
python3 backend/upstall/immo/src/build.py --check    # Exit 0, wenn aktuell
python3 backend/upstall/immo/src/build.py --stats
php backend/tests/immo/run.php --keep                # Standard-DB oserp_immo_test; --no-reset, --only <muster>
python3 backend/upstall/immo/src/tools/gen_api_functions.py <db>   # api-functions.json neu erzeugen (liest @testdata)
php tools/check-api-health.php
```

Weitere Hinweise zu Aufbau, Parser-Regeln und Seed-Fragmenten: `README.md`. Eigene Wegwerf-DBs müssen mit `oserp_immo_` beginnen. Entwicklungsumgebung der Oberfläche: `backend/tests/immo/devstack/README.md`.

## API-Funktionen (356, aus api_functions_immo)

Aufruf immer über `immo_api(<sql_function>, <nutzlast jsonb>, <employee_id>)`. Maschinenlesbar mit allen Feldern (Nutzlast, Pflicht, Antwort, Beispiel aus `@testdata`): `api-functions.json` (Erzeugung: `python3 tools/gen_api_functions.py <db>`).

| API-Name | SQL-Funktion | Bereich | Zugriff | Recht / Mindestrolle | Beschreibung | Beispielnutzlast |
|---|---|---|---|---|---|---|
| Vorgang starten | `immo_process_start` | p7 | schreibt | - / clerk | Immo: startet einen Vorgang aus der neuesten gültigen Fassung einer Vorlage (auch als Unter-Vorgang); legt alle Schrittinstanzen an; prüft Sichtbarkeit des Objekts | `{"entity_id": 1, "entity_type": "Beispiel", "template_code": "Beispiel"}` |
| Vorgangsschritt erledigen | `immo_process_complete_step` | p7 | schreibt | - / clerk | Immo: schließt einen Schritt ab, schreibt Eingabe, Ergebnis und Entscheidung in den Kontext, verzweigt (auch Ende, Abbruch, Wiederholung) und zieht den Vorgang nach | `{"process_id": 1, "step_code": "Beispiel"}` |
| Vorgangsschritt überspringen | `immo_process_skip_step` | p7 | schreibt | - / clerk | Immo-API: überspringt einen Schritt {process_id, step_code, reason} | `{"process_id": 1, "reason": "Beispiel", "step_code": "Beispiel"}` |
| Vorgangsschritt zurücksetzen | `immo_process_reset_step` | p7 | schreibt | - / manager | Immo-API: setzt einen Schritt zurück {process_id, step_code, reason} | `{"process_id": 1, "reason": "Beispiel", "step_code": "Beispiel"}` |
| Neue Runde ab einem Schritt | `immo_process_repeat_step` | p7 | schreibt | - / manager | Immo-API: neue Runde ab einem Schritt {process_id, step_code, reason} | `{"process_id": 1, "reason": "Beispiel", "step_code": "Beispiel"}` |
| Vorgang abbrechen | `immo_process_cancel` | p7 | schreibt | - / manager | Immo-API: bricht einen Vorgang ab {process_id, reason, result_code?} | `{"process_id": 1, "reason": "Beispiel", "result_code": "Beispiel"}` |
| Ereignis an Vorgänge melden | `immo_process_signal` | p7 | schreibt | - / clerk | Immo-API: meldet ein Ereignis an sichtbare Vorgänge {event, entity_type?, entity_id?, payload?} | `{"event": "Beispiel", "entity_id": 1, "entity_type": "Beispiel", "payload": "Beispiel"}` |
| Vorgang mit Schritten lesen | `immo_process_get` | p7 | liest | - / readonly | Immo-API: ein Vorgang mit Schritten, Verlauf der Runden, Unter-Vorgängen und Fristen {process_id} | `{"process_id": 1}` |
| Vorgänge auflisten | `immo_process_list` | p7 | liest | - / readonly | Immo-API: sichtbare Vorgänge mit Fortschritt {status_code?, template_code?, entity_type?, entity_id?, only_open?, limit?} | `{}` |
| Heute zu tun | `immo_process_today` | p7 | liest | - / readonly | Immo-API: Liste Heute zu tun je Benutzer {employee_id?, include_unassigned?, due_until?, limit?}; überfällige Schritte zuerst | `{"due_until": "Beispiel", "include_unassigned": true, "limit": 1}` |
| Verweise der Vorlagen ohne Ziel | `immo_process_unresolved_refs` | p7 | liest | - / manager | Immo-API: Zahl und Liste der Verweise der Vorlagen ohne Ziel {template_code?, only_counts?} | `{"only_counts": true, "template_code": "Beispiel"}` |
| Verjährungsvorschlag | `immo_claim_limitation_propose` | p7 | schreibt | - / clerk | Immo-API: Verjährungsvorschlag einer Forderung {claim_id, apply?} oder frei {rule_code, basis_on}; nur ein Vorschlag ohne Hemmung und Neubeginn | `{"claim_id": 1, "apply": true}` |
| Periodenabschluss wiedereröffnen | `immo_period_reopen` | p7 | schreibt | - / manager | Immo: öffnet einen festgeschriebenen Zeitraum wieder; Begründung mit mindestens 10 Zeichen Pflicht | `{"closing_id": 1, "reason": "Beispiel"}` |
| getLease | `immo_api_get_lease` | p2 | liest | contract.read / readonly | API-Aktion (getLease): der ganze Vertrag in einer Nutzlast; prüft zuerst das Recht | `{"as_of": "2026-01-31"}` |
| saveReading | `immo_api_save_reading` | p1 | schreibt | reading.write / clerk | API: speichert eine Ablesung (Recht reading.write im Geltungsbereich der Messstelle); liefert Befunde der sofortigen Plausibilität | `{}` |
| saveReadingsBatch | `immo_api_save_readings_batch` | p1 | schreibt | reading.write / clerk | API: speichert mehrere Ablesungen in einem Aufruf; Recht wird je Messstelle geprüft | `{}` |
| createReadingRound | `immo_api_create_reading_round` | p1 | schreibt | reading.write / clerk | API: legt einen Ablese-Rundgang für Haus oder Abrechnungskreis zu einem Stichtag an | `{}` |
| getReadingRound | `immo_api_get_reading_round` | p1 | liest | meter.read / readonly | API: liest einen Ablese-Rundgang mit Fortschritt und offenen Messstellen | `{"round_id": 1}` |
| createReadingProposal | `immo_api_create_reading_proposal` | p1 | schreibt | reading.write / clerk | API: legt einen Fotovorschlag mit erkannten Werten an (noch keine Ablesung) | `{}` |
| confirmReadingProposal | `immo_api_confirm_reading_proposal` | p1 | schreibt | reading.confirm / clerk | API: bestätigt einen Vorschlagswert und erzeugt die Ablesung (Recht reading.confirm) | `{}` |
| rejectReadingProposal | `immo_api_reject_reading_proposal` | p1 | schreibt | reading.confirm / clerk | API: lehnt einen Vorschlagswert ab (Recht reading.confirm) | `{"reason": "Beispiel"}` |
| getPointConsumption | `immo_api_get_point_consumption` | p1 | liest | meter.read / readonly | API: Verbrauch einer Messstelle im Zeitraum (inklusive virtueller Messstellen) | `{"from": "2026-01-31", "meter_point_id": 1, "opts": "Beispiel", "to": "2026-01-31"}` |
| getReadingCumulative | `immo_api_get_reading_cumulative` | p1 | liest | meter.read / readonly | API: fortlaufender Zählerstand eines Registers zu einem Datum (Wechsel, Überlauf, Einheit, Schätzung) | `{}` |
| getMeterTree | `immo_api_get_meter_tree` | p1 | liest | meter.read / readonly | API: Messstellenbaum mit Verbrauch und Rest je Knoten | `{"building_id": 1, "meter_point_id": 1, "on": "2026-01-31", "to": "2026-01-31"}` |
| saveLease | `immo_api_save_lease` | p2 | schreibt | contract.write / clerk | API-Aktion (saveLease): speichert den ganzen Vertrag in einem Aufruf; prüft zuerst das Recht | `{"contract_type_code": "Beispiel", "owner_id": 1, "valid_from": "2026-01-31"}` |
| runPlausibility | `immo_api_run_plausibility` | p1 | liest | meter.read / readonly | API: führt die Plausibilitätsregeln für Ablesung, Gerät, Messstelle, Liefervertrag oder Haus aus | `{"opts": "Beispiel", "scope": "Beispiel"}` |
| checkContract | `immo_api_check_contract` | p2 | schreibt | contract.read / clerk | API-Aktion (checkContract): Vertragsprüfung; prüft zuerst das Recht | `{}` |
| getRentAt | `immo_api_get_rent_at` | p2 | liest | contract.read / readonly | API-Aktion (getRentAt): Miete zum Stichtag; prüft zuerst das Recht | `{"as_of": "2026-01-31", "date": "2026-01-31"}` |
| getRentHistory | `immo_api_get_rent_history` | p2 | liest | contract.read / readonly | API-Aktion (getRentHistory): Mietverlauf; prüft zuerst das Recht | `{"all_types": true}` |
| getRentIncreaseOptions | `immo_api_get_rent_increase_options` | p2 | liest | contract.read / readonly | API-Aktion (getRentIncreaseOptions): Möglichkeiten und Sperren einer Erhöhung nach § 558 BGB; prüft zuerst das Recht | `{}` |
| getSupplyContracts | `immo_api_get_supply_contracts` | s2 | liest | contract.read / readonly | API-Aktion (getSupplyContracts): Lieferverträge einer Auswahl {owner_id?, building_id?, medium_code?, include_ended?}; prüft zuerst das Recht | `{"building_id": 1, "include_ended": true, "medium_code": "Beispiel", "owner_id": 1}` |
| getSupplyContract | `immo_api_get_supply_contract` | s2 | liest | contract.read / readonly | API-Aktion (getSupplyContract): ein Liefervertrag {contract_id, on?} mit Messstellen, Preisständen, Kündigungsfenster; prüft zuerst Recht und Geltungsbereich | `{"contract_id": 1, "on": "2026-01-31"}` |
| saveSupplyContract | `immo_api_save_supply_contract` | s2 | schreibt | contract.write / clerk | API-Aktion (saveSupplyContract): Liefervertrag anlegen oder ändern {contract_id? oder owner_id, medium_code, valid_from; Felder; points[], prices[]}; prüft zuerst Recht und Geltungsbereich (auch der Messstellen) | `{}` |
| saveSupplyPrice | `immo_api_save_supply_price` | s2 | schreibt | contract.write / clerk | API-Aktion (saveSupplyPrice): Preisstand {contract_id, price_kind_code, amount, valid_from, ...}; prüft zuerst Recht und Geltungsbereich | `{"...": "Beispiel", "amount": 100.0, "contract_id": 1, "price_kind_code": "Beispiel", "valid_from": "2026-01-31"}` |
| checkTariff | `immo_api_check_tariff` | s2 | schreibt | contract.write / clerk | API-Aktion (checkTariff): Tarifcheck {contract_id, on?, persist?, segment_code?, quantity?, unit?, ht_share?} mit Urteil, Ersparnis, Warnstufen und Portal-Links; prüft zuerst Recht und Geltungsbereich | `{"contract_id": 1}` |
| getTariffOverview | `immo_api_get_tariff_overview` | s2 | liest | contract.read / readonly | API-Aktion (getTariffOverview): alle laufenden Lieferverträge {owner_id?, building_id?, medium_code?, on?} mit Ampel, Einsparung und Kündigungstermin | `{"building_id": 1, "medium_code": "Beispiel", "on": "2026-01-31", "owner_id": 1}` |
| compareTariff | `immo_api_compare_tariff` | s2 | liest | contract.read / readonly | API-Aktion (compareTariff): Angebot gegen laufenden Vertrag {contract_id, offer{prices[]...}, on?}; prüft zuerst Recht und Geltungsbereich | `{}` |
| switchSupplier | `immo_api_switch_supplier` | s2 | schreibt | contract.terminate / manager | API-Aktion (switchSupplier): Anbieterwechsel vollziehen {contract_id, offer, switch_date, reason?, special_notice?}; prüft zuerst Recht (Vertrag beenden) und Geltungsbereich | `{"contract_id": 1, "offer": "Beispiel", "switch_date": "2026-01-31"}` |
| createRentIncrease | `immo_api_create_rent_increase` | p2 | schreibt | rent_increase.write / clerk | API-Aktion (createRentIncrease): legt eine Mieterhöhung als Entwurf an; prüft zuerst das Recht | `{}` |
| checkRentIncrease | `immo_api_check_rent_increase` | p2 | schreibt | rent_increase.write / clerk | API-Aktion (checkRentIncrease): Rechtsprüfung einer Mieterhöhung; prüft zuerst das Recht | `{}` |
| sendRentIncrease | `immo_api_send_rent_increase` | p2 | schreibt | rent_increase.send / manager | API-Aktion (sendRentIncrease): Versand einer Mieterhöhung nach dem Tor der Rechtsprüfung; prüft zuerst das Recht | `{}` |
| recordConsent | `immo_api_record_consent` | p2 | schreibt | rent_increase.write / clerk | API-Aktion (recordConsent): Zustimmung oder Ablehnung eines Mieters festhalten; prüft zuerst das Recht | `{}` |
| applyRentIncrease | `immo_api_apply_rent_increase` | p2 | schreibt | rent_increase.write / manager | API-Aktion (applyRentIncrease): übernimmt die Mieterhöhung als neue Vertragsposition; prüft zuerst das Recht | `{"entity_type": "Beispiel", "event": "Beispiel", "payload": "Beispiel"}` |
| withdrawRentIncrease | `immo_api_withdraw_rent_increase` | p2 | schreibt | rent_increase.write / clerk | API-Aktion (withdrawRentIncrease): nimmt eine Mieterhöhung zurück; prüft zuerst das Recht | `{"reason": "Beispiel"}` |
| getIndexRent | `immo_api_get_index_rent` | p2 | liest | contract.read / readonly | API-Aktion (getIndexRent): Indexmiete einer Klausel; prüft zuerst das Recht | `{"as_of": "2026-01-31", "ref_month": "2026-01-31"}` |
| saveIndexValue | `immo_api_save_index_value` | p2 | schreibt | contract.write / manager | API-Aktion (saveIndexValue): Indexwert eines Monats speichern; prüft zuerst das Recht | `{"ref_month": "2026-01-31", "series_code": "Beispiel", "value": 100.0}` |
| calcModernization | `immo_api_calc_modernization` | p2 | schreibt | rent_increase.write / clerk | API-Aktion (calcModernization): Umlage einer Modernisierung auf eine Einheit; prüft zuerst das Recht | `{"as_of": "2026-01-31", "save": true, "value_numeric": 100.0}` |
| saveModernization | `immo_api_save_modernization` | p2 | schreibt | rent_increase.write / clerk | API-Aktion (saveModernization): Modernisierung anlegen oder ändern; prüft zuerst das Recht | `{"building_id": 1, "modernization_type_code": "Beispiel", "title": "Beispiel"}` |
| getComparativeRent | `immo_api_get_comparative_rent` | p2 | liest | contract.read / readonly | API-Aktion (getComparativeRent): ortsübliche Vergleichsmiete einer Einheit; prüft zuerst das Recht | `{"as_of": "2026-01-31"}` |
| suggestComparables | `immo_api_suggest_comparables` | p2 | liest | contract.read / readonly | API-Aktion (suggestComparables): Vorschlag von Vergleichswohnungen; prüft zuerst das Recht | `{"limit": 1}` |
| getNoticeDate | `immo_api_get_notice_date` | p2 | liest | contract.read / readonly | API-Aktion (getNoticeDate): Kündigungstermin, frühestes Ende und spätester Zugang; prüft zuerst das Recht | `{}` |
| saveTermination | `immo_api_save_termination` | p2 | schreibt | contract.terminate / manager | API-Aktion (saveTermination): Kündigung anlegen oder ändern; prüft zuerst das Recht | `{}` |
| applyTermination | `immo_api_apply_termination` | p2 | schreibt | contract.terminate / manager | API-Aktion (applyTermination): Kündigung anwenden und Vertragsende setzen; prüft zuerst das Recht | `{"entity_type": "Beispiel", "event": "Beispiel", "payload": "Beispiel"}` |
| getDepositStatus | `immo_api_get_deposit_status` | p2 | liest | contract.read / readonly | Immo API: Stand der Kaution eines Vertrags | `{"as_of": "2026-01-31", "contract_id": 1, "deposit_id": 1}` |
| bookDepositTransaction | `immo_api_book_deposit_transaction` | p2 | schreibt | contract.write / clerk | API-Aktion (bookDepositTransaction): Kautionsbuchung; prüft zuerst das Recht | `{}` |
| getLeaseReminders | `immo_api_get_lease_reminders` | p2 | liest | contract.read / readonly | API-Aktion (getLeaseReminders): Erinnerungen der Verträge; prüft zuerst das Recht | `{}` |
| getRentPotential | `immo_api_get_rent_potential` | p2 | liest | contract.read / readonly | API-Aktion (getRentPotential): Mietpotenzial je Einheit; prüft zuerst das Recht | `{}` |
| setupBuilding | `immo_api_setup_building` | s3 | schreibt | wizard.use / clerk | API: Haus vollständig anlegen (Recht wizard.use); Nutzlast siehe immo_setup_building | `{}` |
| changeMeterSwap | `immo_api_change_meter_swap` | s3 | schreibt | meter.write / manager | API: Zählerwechsel zum Stichtag (Recht meter.write) | `{"unit_ids": "Beispiel"}` |
| changeSubmeter | `immo_api_change_submeter` | s3 | schreibt | meter.write / manager | API: Unterzähler nachträglich (Recht meter.write) | `{"unit_ids": "Beispiel"}` |
| changeTenantConnection | `immo_api_change_tenant_connection` | s3 | schreibt | meter.write / manager | API: mietereigener Anschluss (Recht meter.write) | `{"unit_ids": "Beispiel"}` |
| changeHeatPump | `immo_api_change_heat_pump` | s3 | schreibt | meter.write / manager | API: Wärmepumpe nachträglich (Recht meter.write) | `{"unit_ids": "Beispiel"}` |
| changeHeating | `immo_api_change_heating` | s3 | schreibt | meter.write / manager | API: Heizungswechsel (Recht meter.write) | `{"unit_ids": "Beispiel"}` |
| changeAllocKey | `immo_api_change_alloc_key` | s3 | schreibt | meter.write / manager | API: Schlüsselwechsel (Recht meter.write) | `{"unit_ids": "Beispiel"}` |
| changeOccupancy | `immo_api_change_occupancy` | s3 | schreibt | meter.write / manager | API: Belegungswechsel (Recht meter.write) | `{"unit_ids": "Beispiel"}` |
| changeUnitUse | `immo_api_change_unit_use` | s3 | schreibt | masterdata.write / manager | API: Nutzungsänderung einer Einheit (Recht masterdata.write) | `{"unit_ids": "Beispiel"}` |
| changeUnitSplit | `immo_api_change_unit_split` | s3 | schreibt | masterdata.write / manager | API: Einheit teilen (Recht masterdata.write) | `{"unit_ids": "Beispiel"}` |
| changeUnitMerge | `immo_api_change_unit_merge` | s3 | schreibt | masterdata.write / manager | API: Einheiten zusammenlegen (Recht masterdata.write) | `{"unit_ids": "Beispiel"}` |
| changeGroup | `immo_api_change_group` | s3 | schreibt | masterdata.write / manager | API: Haus in anderen Abrechnungskreis (Recht masterdata.write) | `{"unit_ids": "Beispiel"}` |
| changeOwner | `immo_api_change_owner` | s3 | schreibt | masterdata.write / manager | API: Eigentümerwechsel eines Hauses (Recht masterdata.write am Haus und am neuen Eigentümer) | `{}` |
| Postfach Bank mit Vorschlägen | `immo_api_payment_inbox` | p3 | liest | - / readonly | Immo-API (getImmoPaymentInbox): Postfach Bank {owner_id?, bank_account_id?, from?, to?, limit?, refresh?} mit Vorschlägen je Umsatz | `{}` |
| Bankvorschläge neu berechnen | `immo_api_payment_refresh` | p3 | schreibt | - / clerk | Immo-API (refreshImmoPaymentSuggestions): berechnet Vorschläge neu {bank_transaction_id?, contract_id?} oder für alle offenen Umsätze | `{"bank_transaction_id": 1, "contract_id": 1}` |
| Buchungsvorschau | `immo_api_payment_preview` | p3 | liest | - / readonly | Immo-API (previewImmoPayment): Vorschau von Zuordnung und Hauptbuchbeinen {bank_transaction_id, contract_id, lines?, payer_role?} | `{"bank_transaction_id": 1, "contract_id": 1, "lines": [], "payer_role": "Beispiel"}` |
| Zahlung buchen | `immo_api_payment_book` | p3 | schreibt | payment.book / clerk | Immo-API (bookImmoPayment): bucht einen Umsatz {suggestion_id} oder {bank_transaction_id, contract_id, lines?, payer_role?, remainder?} oder Sammelzahlung {bank_transaction_id, parts} | `{"suggestion_id": 1}` |
| Zahlung manuell zuordnen | `immo_api_payment_assign` | p3 | schreibt | - / clerk | Immo-API (assignImmoPaymentManually): manuelle Zuordnung {bank_transaction_id, contract_id, lines?, payer_role?, remainder?} | `{"bank_transaction_id": 1, "contract_id": 1}` |
| Alle sicheren Zahlungen buchen | `immo_api_payment_book_batch` | p3 | schreibt | - / clerk | Immo-API (bookImmoPaymentsBatch): alle sicheren Vorschläge buchen {owner_id?, bank_account_id?, from?, to?, limit?, dry_run?} | `{}` |
| Zahlung rückgängig machen | `immo_api_payment_unbook` | p3 | schreibt | - / manager | Immo-API (unbookImmoPayment): Zahlung rückgängig {payment_id, reason} | `{"payment_id": 1, "reason": "Beispiel"}` |
| Rücklastschrift buchen | `immo_api_payment_chargeback` | p3 | schreibt | - / manager | Immo-API: Rücklastschrift buchen {payment_id, bank_transaction_id, fee?, reason?} | `{"bank_transaction_id": 1, "payment_id": 1, "fee": "Beispiel", "reason": "Beispiel"}` |
| Bankvorschlag ablehnen | `immo_api_payment_reject` | p3 | schreibt | - / clerk | Immo-API (rejectImmoPaymentSuggestion): Vorschlag ablehnen und lernen {suggestion_id, reason?, learn?} | `{"suggestion_id": 1, "learn": true, "reason": "Beispiel"}` |
| Mietkonto | `immo_api_account_statement` | p3 | liest | - / readonly | Immo-API (getImmoAccountStatement): Mietkonto {contract_id, from?, to?, basis?} | `{"contract_id": 1, "basis": "Beispiel", "from": "2026-01-31", "to": "2026-01-31"}` |
| Offene Posten | `immo_api_open_items` | p3 | liest | - / readonly | Immo-API (getImmoOpenItems): offene Posten {owner_id?, contract_id?, building_id?, stichtag?, min_days?} | `{}` |
| Sollstellungen erzeugen | `immo_api_charges_generate` | p3 | schreibt | - / clerk | Immo-API (generateImmoCharges): Sollstellungen erzeugen {period_from, period_to, owner_id?, building_id?, contract_id?, dry_run?, repair?, ignore_horizon?} | `{"period_from": "2026-01-31", "period_to": "2026-01-31"}` |
| Sollstellung stornieren | `immo_api_charge_cancel` | p3 | schreibt | - / manager | Immo-API (cancelImmoCharge): Sollstellung stornieren {charge_id, reason} | `{"charge_id": 1, "reason": "Beispiel"}` |
| Sollstellung ausbuchen | `immo_api_charge_write_off` | p3 | schreibt | - / manager | Immo-API (writeOffImmoCharge): Sollstellung ausbuchen {charge_id, amount?, reason, reason_code?, on?} | `{"charge_id": 1, "reason": "Beispiel"}` |
| Manuelle Sollstellung speichern | `immo_api_manual_charge_save` | p3 | schreibt | - / clerk | Immo-API (saveImmoManualCharge): manuelle Sollstellung {contract_id, charge_kind_code, period_from, period_to, due_date?, gross_amount, tax_rate?, note?} | `{"charge_kind_code": "Beispiel", "contract_id": 1, "gross_amount": 100.0, "period_from": "2026-01-31", "period_to": "2026-01-31"}` |
| Mahnvorschläge | `immo_api_dunning_proposals` | p3 | liest | - / readonly | Immo-API (getImmoDunningProposals): Mahnvorschläge {owner_id?, contract_id?, on?, min_open?} | `{"contract_id": 1, "min_open": "Beispiel", "on": "2026-01-31", "owner_id": 1}` |
| Mahnung anlegen | `immo_api_dunning_create` | p3 | schreibt | - / clerk | Immo-API (createImmoDunning): Mahnung anlegen {contract_id, level_code, on?, fee?, charge_ids?, pay_days?} | `{"contract_id": 1, "level_code": "Beispiel"}` |
| Mahnung erledigen | `immo_api_dunning_settle` | p3 | schreibt | - / clerk | Immo-API (settleImmoDunning): Mahnung als versendet oder erledigt markieren {dunning_id, status_code?} | `{"dunning_id": 1, "status_code": "Beispiel"}` |
| Mahnung zurückziehen | `immo_api_dunning_cancel` | p3 | schreibt | - / manager | Immo-API (cancelImmoDunning): Mahnung zurückziehen {dunning_id, reason} | `{"dunning_id": 1, "reason": "Beispiel"}` |
| Zahlungsplan speichern | `immo_api_payment_plan_save` | p3 | schreibt | dunning.write / clerk | Immo-API (savePaymentPlanImmo): Zahlungsplan anlegen {contract_id, kind_code, charge_ids, installments, first_due, ...}, prüfen {payment_plan_id} oder aufheben {payment_plan_id, cancel, reason} | `{"...": "Beispiel", "charge_ids": [], "contract_id": 1, "first_due": "2026-01-31", "installments": 1, "kind_code": "Beispiel"}` |
| Mietminderung speichern | `immo_api_rent_reduction_save` | p3 | schreibt | - / clerk | Immo-API (saveImmoRentReduction): Mietminderung anlegen oder ändern | `{}` |
| Mietminderung anwenden | `immo_api_rent_reduction_apply` | p3 | schreibt | - / clerk | Immo-API (applyImmoRentReduction): Minderung als negative Sollstellungen anwenden {rent_reduction_id} | `{"rent_reduction_id": 1}` |
| Ergebnisrechnung | `immo_api_pl` | p3 | liest | ledger.view_profit / readonly | Immo-API (getImmoPl): Ergebnisrechnung {owner_id, from, to, basis?, building_id?, compare_prev?, forecast?} | `{"from": "2026-01-31", "owner_id": 1, "to": "2026-01-31"}` |
| Gewinnanzeige | `immo_api_profit_badge` | p3 | liest | ledger.view_profit / readonly | Immo-API (getImmoProfitBadge): Gewinnanzeige {owner_id, year?, building_id?, basis?} | `{"owner_id": 1, "basis": "Beispiel", "building_id": 1, "year": 1}` |
| getImmoProfitBadge | `immo_api_profit_badge_all` | s4 | liest | - / readonly | Immo-API (getImmoProfitBadge): Gewinnanzeige {owner_id?, year?, building_id?, basis?}; ohne Eigentümer die Summe aller sichtbaren Eigentümer mit Aufschlüsselung by_owner | `{"basis": "Beispiel", "building_id": 1, "owner_id": 1, "year": 1}` |
| Liquiditätsvorschau | `immo_api_liquidity` | p3 | liest | ledger.view_profit / readonly | Immo-API: Liquiditätsvorschau {owner_id, months?, from?, opening?} | `{"owner_id": 1, "from": "2026-01-31", "months": 1, "opening": "Beispiel"}` |
| Kautionsprüfer | `immo_api_deposit_check` | p3 | liest | payment.read / readonly | Immo-API: Kautionsprüfer {owner_id, on?} | `{"owner_id": 1, "on": "2026-01-31"}` |
| Ergebnisposten speichern | `immo_api_pl_entry_save` | p3 | schreibt | ledger.view_profit / clerk | Immo-API (saveImmoPlEntry): manueller Ergebnisposten {id?, owner_id, category_code, amount_gross, period_from, ...} | `{"...": "Beispiel", "amount_gross": "Beispiel", "category_code": "Beispiel", "owner_id": 1, "period_from": "2026-01-31"}` |
| Ergebnisposten löschen | `immo_api_pl_entry_delete` | p3 | schreibt | ledger.view_profit / clerk | Immo-API (deleteImmoPlEntry): manuellen Ergebnisposten löschen {id} | `{"id": 1}` |
| Belegbuchung im Ergebnis speichern | `immo_api_pl_booking_save` | p3 | schreibt | ledger.view_profit / clerk | Immo-API (saveImmoPlBooking): Belegbuchung im Ergebnis {id?, owner_id, category_code, amount_gross, ...} | `{"...": "Beispiel", "amount_gross": "Beispiel", "category_code": "Beispiel", "owner_id": 1}` |
| Eigentümerabrechnung lesen | `immo_api_owner_statement_get` | p3 | liest | owner_statement.write / readonly | Immo-API (getImmoOwnerStatement): Eigentümerabrechnung mit Zeilen {statement_id} oder {owner_id} (jüngste) | `{"statement_id": 1}` |
| Eigentümerabrechnung speichern | `immo_api_owner_statement_save` | p3 | schreibt | owner_statement.write / manager | Immo-API (saveImmoOwnerStatement): Eigentümerabrechnung berechnen {owner_id, period_from, period_to, contract_id?} oder Status setzen {statement_id, status_code} | `{"owner_id": 1, "period_from": "2026-01-31", "period_to": "2026-01-31", "contract_id": 1}` |
| Buchungseinstellungen lesen | `immo_api_ledger_settings_get` | p3 | liest | payment.read / readonly | Immo-API (getImmoLedgerSettings): Buchungseinstellungen und Bankkonten des Eigentümers {owner_id, on?} | `{"owner_id": 1, "on": "2026-01-31"}` |
| Buchungseinstellungen speichern | `immo_api_ledger_settings_save` | p3 | schreibt | payment.book / manager | Immo-API: Buchungseinstellungen des Eigentümers speichern {owner_id, ...} | `{"...": "Beispiel", "owner_id": 1}` |
| Forderung speichern | `immo_api_receivable_save` | p3 | schreibt | - / clerk | Immo-API: Forderung mit Verjährungsende anlegen oder ändern | `{}` |
| Verjährende Forderungen | `immo_api_receivables_due` | p3 | liest | - / readonly | Immo-API: Forderungen mit bald endender Verjährung {owner_id?, within_days?} | `{"owner_id": 1, "within_days": 1}` |
| Verwalterhonorar berechnen | `immo_api_management_fee` | p3 | liest | - / readonly | Immo-API: Verwalterhonorar berechnen {contract_id, from, to} | `{"contract_id": 1, "from": "2026-01-31", "to": "2026-01-31"}` |
| Rücklagen | `immo_api_reserves` | p3 | schreibt | owner_statement.write / clerk | Immo-API: Rücklagen {owner_id} (Übersicht) oder Bewegung {reserve_account_id, kind_code, amount, on?} | `{"owner_id": 1}` |
| Bankabgleich Erkennung | `immo_payment_match` | p3 | liest | - / readonly | Immo-API: Erkennung für alle offenen Umsätze {owner_id?, bank_account_id?, from?, to?, limit?}; liefert Vorschläge je Umsatz | `{}` |
| Sollstellung Vorschau | `immo_charges_preview` | p3 | liest | - / readonly | Immo Zahlungen: Vorschau der Sollstellung (Probelauf) für die Vorgangsvorlage | `{}` |
| immoDocumentsUpload | `immo_api_immo_documents_upload` | p6 | schreibt | document.write / clerk | API-Aktion immoDocumentsUpload: legt ein Dokument mit Prüfwert und Dublettenprüfung ab; prüft zuerst das Recht | `{}` |
| immoDocumentsList | `immo_api_immo_documents_list` | p6 | liest | document.read / readonly | API-Aktion immoDocumentsList: Dokumente einer Sache; prüft zuerst das Recht | `{}` |
| immoDocumentsGet | `immo_api_immo_documents_get` | p6 | liest | - / readonly | API-Aktion immoDocumentsGet: ein Dokument mit Verknüpfungen und Auszügen; prüft zuerst das Recht | `{"id": 1, "owner_id": 1}` |
| immoDocumentsLink | `immo_api_immo_documents_link` | p6 | schreibt | document.write / clerk | API-Aktion immoDocumentsLink: hängt ein Dokument an eine Sache; prüft zuerst das Recht | `{}` |
| immoDocumentsUnlink | `immo_api_immo_documents_unlink` | p6 | schreibt | document.write / clerk | API-Aktion immoDocumentsUnlink: löst eine Verknüpfung; prüft zuerst das Recht | `{}` |
| immoDocumentsSearch | `immo_api_immo_documents_search` | p6 | liest | document.read / readonly | API-Aktion immoDocumentsSearch: Volltextsuche; prüft zuerst das Recht | `{}` |
| immoDocumentsChecklist | `immo_api_immo_documents_checklist` | p6 | liest | document.read / readonly | API-Aktion immoDocumentsChecklist: Pflichtdokumente einer Ebene; prüft zuerst das Recht | `{"entity_type": "Beispiel"}` |
| immoDocumentsDelete | `immo_api_immo_documents_delete` | p6 | schreibt | - / manager | API-Aktion immoDocumentsDelete: löscht ein Dokument weich, sofern keine Frist oder Sperre besteht; prüft zuerst das Recht | `{"id": 1, "owner_id": 1, "reason": "Beispiel"}` |
| immoSettlementEvidence | `immo_api_immo_settlement_evidence` | p6 | liest | document.read / readonly | API-Aktion immoSettlementEvidence: Belegpaket einer Abrechnung; prüft zuerst das Recht | `{"settlement_id": 1}` |
| immoAiConsentGet | `immo_api_immo_ai_consent_get` | p6 | liest | ai.use / readonly | API-Aktion immoAiConsentGet: Einwilligungstext und Lage; prüft zuerst das Recht | `{"owner_id": 1, "provider_code": "Beispiel", "scope": "Beispiel"}` |
| immoAiConsentAccept | `immo_api_immo_ai_consent_accept` | p6 | schreibt | consent.manage / manager | API-Aktion immoAiConsentAccept: erteilt die Einwilligung; prüft zuerst das Recht | `{"note": "Beispiel", "owner_id": 1, "scope": "Beispiel", "tenant_wide": true}` |
| immoAiConsentRevoke | `immo_api_immo_ai_consent_revoke` | p6 | schreibt | consent.manage / manager | API-Aktion immoAiConsentRevoke: widerruft die Einwilligung; prüft zuerst das Recht | `{"consent_id": 1, "note": "Beispiel"}` |
| immoAiAgreementSave | `immo_api_immo_ai_agreement_save` | p6 | schreibt | consent.manage / admin | API-Aktion immoAiAgreementSave: trägt den Auftragsverarbeitungsvertrag ein; prüft zuerst das Recht | `{}` |
| immoAiEnqueue | `immo_api_immo_ai_enqueue` | p6 | schreibt | ai.use / clerk | API-Aktion immoAiEnqueue: reiht einen KI-Auftrag ein, nur mit Einwilligung, Vertrag, Schalter und erlaubtem Dokumenttyp; prüft zuerst das Recht | `{}` |
| immoAiJobGet | `immo_api_immo_ai_job_get` | p6 | liest | - / readonly | API-Aktion immoAiJobGet: Zustand eines KI-Auftrags; prüft zuerst das Recht | `{"owner_id": 1}` |
| immoAiExtractionGet | `immo_api_immo_ai_extraction_get` | p6 | liest | - / readonly | API-Aktion immoAiExtractionGet: Auslesung mit Feldern für den Bestätigungsschirm; prüft zuerst das Recht | `{"owner_id": 1}` |
| immoAiExtractionApply | `immo_api_immo_ai_extraction_apply` | p6 | schreibt | ai.apply / clerk | API-Aktion immoAiExtractionApply: übernimmt bestätigte Felder mit Herkunftsnachweis; prüft zuerst das Recht | `{}` |
| immoAiClaim | `immo_api_immo_ai_claim` | p6 | schreibt | ai.use / admin | API-Aktion immoAiClaim: Arbeiter holt KI-Aufträge ab; prüft zuerst das Recht | `{"limit": 1, "worker": "Beispiel"}` |
| immoAiFinish | `immo_api_immo_ai_finish` | p6 | schreibt | ai.use / admin | API-Aktion immoAiFinish: Arbeiter gibt das Ergebnis eines KI-Auftrags zurück; prüft zuerst das Recht | `{}` |
| immoFormsPrefill | `immo_api_immo_forms_prefill` | p6 | liest | document.read / readonly | API-Aktion immoFormsPrefill: Vorbefüllung eines Formulars aus Bestand und Auszügen; prüft zuerst das Recht | `{}` |
| immoRecommendationsList | `immo_api_immo_recommendations_list` | p6 | liest | masterdata.read / readonly | API-Aktion immoRecommendationsList: Empfehlungen; prüft zuerst das Recht | `{"category_code": "Beispiel", "entity_type": "Beispiel", "owner_id": 1, "status": "Beispiel"}` |
| immoRecommendationsRefresh | `immo_api_immo_recommendations_refresh` | p6 | schreibt | masterdata.write / clerk | API-Aktion immoRecommendationsRefresh: wertet die Empfehlungsregeln aus; prüft zuerst das Recht | `{}` |
| immoRecommendationsDecide | `immo_api_immo_recommendations_decide` | p6 | schreibt | - / clerk | API-Aktion immoRecommendationsDecide: entscheidet eine Empfehlung; prüft zuerst das Recht | `{}` |
| immoRemindersList | `immo_api_immo_reminders_list` | p6 | liest | masterdata.read / readonly | API-Aktion immoRemindersList: Erinnerungen aller Quellen und Heute zu tun; prüft zuerst das Recht | `{}` |
| immoRemindersSnooze | `immo_api_immo_reminders_snooze` | p6 | schreibt | masterdata.read / readonly | API-Aktion immoRemindersSnooze: stellt eine Erinnerung zurück; prüft zuerst das Recht | `{"reason": "Beispiel", "reminder_key": "Beispiel", "until": "2026-01-31"}` |
| immoRemindersDismiss | `immo_api_immo_reminders_dismiss` | p6 | schreibt | masterdata.read / readonly | API-Aktion immoRemindersDismiss: blendet eine Erinnerung aus oder erledigt sie; prüft zuerst das Recht | `{"kind": "Beispiel", "reason": "Beispiel", "reminder_key": "Beispiel"}` |
| immoDeadlinesSave | `immo_api_immo_deadlines_save` | p6 | schreibt | masterdata.write / clerk | API-Aktion immoDeadlinesSave: legt eine Frist an (auch aus einer Fristregel); prüft zuerst das Recht | `{}` |
| immoDeadlinesDone | `immo_api_immo_deadlines_done` | p6 | schreibt | - / clerk | API-Aktion immoDeadlinesDone: erledigt eine Frist; prüft zuerst das Recht | `{"note": "Beispiel", "owner_id": 1}` |
| immoDeadlinesCreateTask | `immo_api_immo_deadlines_create_task` | p6 | schreibt | - / clerk | API-Aktion immoDeadlinesCreateTask: legt zur Frist einen Kalendereintrag an; prüft zuerst das Recht | `{"owner_id": 1}` |
| immoNotesSave | `immo_api_immo_notes_save` | p6 | schreibt | masterdata.write / clerk | API-Aktion immoNotesSave: legt eine Notiz an oder ändert sie; prüft zuerst das Recht | `{}` |
| immoNotesList | `immo_api_immo_notes_list` | p6 | liest | masterdata.read / readonly | API-Aktion immoNotesList: Notizen einer Sache; prüft zuerst das Recht | `{"entity_type": "Beispiel", "filter": "Beispiel", "kind": "Beispiel", "query": "Beispiel"}` |
| immoClarificationsList | `immo_api_immo_clarifications_list` | p6 | liest | masterdata.read / readonly | API-Aktion immoClarificationsList: offene Klärungspunkte; prüft zuerst das Recht | `{}` |
| immoClarificationsAnswer | `immo_api_immo_clarifications_answer` | p6 | schreibt | - / clerk | API-Aktion immoClarificationsAnswer: beantwortet einen Klärungspunkt und führt die Folgeaktion aus; prüft zuerst das Recht | `{}` |
| immoClarificationsSnooze | `immo_api_immo_clarifications_snooze` | p6 | schreibt | - / clerk | API-Aktion immoClarificationsSnooze: stellt einen Klärungspunkt zurück; prüft zuerst das Recht | `{"owner_id": 1, "until": "2026-01-31"}` |
| immoClarificationsDismiss | `immo_api_immo_clarifications_dismiss` | p6 | schreibt | - / clerk | API-Aktion immoClarificationsDismiss: verwirft einen Klärungspunkt mit Begründung; prüft zuerst das Recht | `{"owner_id": 1, "reason": "Beispiel"}` |
| immoClarificationsCreate | `immo_api_immo_clarifications_create` | p6 | schreibt | clarification.answer / clerk | API-Aktion immoClarificationsCreate: legt einen Klärungspunkt an; prüft zuerst das Recht | `{}` |
| immoCommunicationDraft | `immo_api_immo_communication_draft` | p6 | schreibt | letter.write / clerk | API-Aktion immoCommunicationDraft: legt ein Schreiben oder einen Serienbrief als Entwurf an; prüft zuerst das Recht | `{}` |
| immoCommunicationUpdate | `immo_api_immo_communication_update` | p6 | schreibt | - / clerk | API-Aktion immoCommunicationUpdate: ändert einen Entwurf; prüft zuerst das Recht | `{}` |
| immoCommunicationSend | `immo_api_immo_communication_send` | p6 | schreibt | - / clerk | API-Aktion immoCommunicationSend: versendet ein Schreiben nach Rechtsprüfung; prüft zuerst das Recht | `{}` |
| immoCommunicationList | `immo_api_immo_communication_list` | p6 | liest | masterdata.read / readonly | API-Aktion immoCommunicationList: Schriftverkehrsakte einer Sache; prüft zuerst das Recht | `{}` |
| immoCommunicationGet | `immo_api_immo_communication_get` | p6 | liest | - / readonly | API-Aktion immoCommunicationGet: ein Schreiben mit Versand; prüft zuerst das Recht | `{"owner_id": 1}` |
| immoCommunicationBatch | `immo_api_immo_communication_batch` | p6 | schreibt | letter.write / clerk | API-Aktion immoCommunicationBatch: legt einen Serienbrief an oder versendet eine Sammlung; prüft zuerst das Recht | `{}` |
| immoCommunicationReceive | `immo_api_immo_communication_receive` | p6 | schreibt | letter.write / clerk | API-Aktion immoCommunicationReceive: erfasst ein eingehendes Schreiben; prüft zuerst das Recht | `{}` |
| immoDispatchStatus | `immo_api_immo_dispatch_status` | p6 | schreibt | - / clerk | API-Aktion immoDispatchStatus: liefert oder meldet den Stand eines Versands; prüft zuerst das Recht | `{}` |
| immoDispatchReceipt | `immo_api_immo_dispatch_receipt` | p6 | schreibt | - / clerk | API-Aktion immoDispatchReceipt: berechnet den Zugang aus dem Nachweis; prüft zuerst das Recht | `{}` |
| immoPartyChannelSave | `immo_api_immo_party_channel_save` | p6 | schreibt | masterdata.write / clerk | API-Aktion immoPartyChannelSave: Kanalvorgabe und Einwilligung einer Person; prüft zuerst das Recht | `{}` |
| immoTemplatesList | `immo_api_immo_templates_list` | p6 | liest | masterdata.read / readonly | API-Aktion immoTemplatesList: gültige Vorlagen; prüft zuerst das Recht | `{"letter_type_code": "Beispiel", "owner_id": 1, "template_kind_code": "Beispiel"}` |
| immoTemplatesSave | `immo_api_immo_templates_save` | p6 | schreibt | templates.manage / admin | API-Aktion immoTemplatesSave: speichert eine Vorlage als neue Fassung; prüft zuerst das Recht | `{}` |
| immoTemplatesReview | `immo_api_immo_templates_review` | p6 | schreibt | templates.manage / admin | API-Aktion immoTemplatesReview: vermerkt die rechtliche Prüfung einer Vorlage; prüft zuerst das Recht | `{"reviewed_by": "Beispiel", "template_id": 1}` |
| immoTemplatesPreview | `immo_api_immo_templates_preview` | p6 | liest | masterdata.read / readonly | API-Aktion immoTemplatesPreview: Vorschau einer Vorlage mit nicht aufgelösten Platzhaltern; prüft zuerst das Recht | `{}` |
| immoEinvoicePropose | `immo_api_immo_einvoice_propose` | p6 | schreibt | - / clerk | API-Aktion immoEinvoicePropose: übersetzt strukturierte Rechnungsdaten in einen Vorschlag (Kostenbeleg, Preisstand, Ablesungen); prüft zuerst das Recht | `{}` |
| getImmoProspects | `immo_api_get_immo_prospects` | p4 | liest | - / readonly | API-Aktion (getImmoProspects): Ankaufskandidaten auflisten; prüft zuerst Recht und Geltungsbereich. | `{"owner_id": 1, "status_code": "open"}` |
| saveImmoProspect | `immo_api_save_immo_prospect` | p4 | schreibt | - / clerk | API-Aktion (saveImmoProspect): Ankaufskandidat anlegen oder ändern; prüft zuerst Recht und Geltungsbereich. | `{"prospect": {"owner_id": 1, "name": "Mehrfamilienhaus Beispielstraße 1"}}` |
| calcImmoProspect | `immo_api_calc_immo_prospect` | p4 | liest | - / readonly | API-Aktion (calcImmoProspect): Ankaufsrechnung mit Szenarien (Rendite, Kapitaldienst, Gesamtkosten); prüft zuerst Recht und Geltungsbereich. | `{"prospect_id": 1}` |
| getImmoProspectCosts | `immo_api_get_immo_prospect_costs` | p4 | liest | - / readonly | API-Aktion (getImmoProspectCosts): Kaufnebenkosten eines Kandidaten; prüft zuerst Recht und Geltungsbereich. | `{"prospect_id": 1}` |
| compareImmoProspects | `immo_api_compare_immo_prospects` | p4 | liest | - / readonly | API-Aktion (compareImmoProspects): Kandidaten nebeneinander vergleichen; prüft zuerst Recht und Geltungsbereich. | `{"prospect_ids": [1, 2]}` |
| initImmoProspectDd | `immo_api_init_immo_prospect_dd` | p4 | schreibt | - / clerk | API-Aktion (initImmoProspectDd): Prüfliste (Due Diligence) anlegen; prüft zuerst Recht und Geltungsbereich. | `{"prospect_id": 1}` |
| setImmoProspectDd | `immo_api_set_immo_prospect_dd` | p4 | schreibt | - / clerk | API-Aktion (setImmoProspectDd): Punkt der Prüfliste setzen; prüft zuerst Recht und Geltungsbereich. | `{"dd_item_id": 1, "status_code": "done", "finding_text": "in Ordnung"}` |
| getImmoProspectRiskReport | `immo_api_get_immo_prospect_risk_report` | p4 | liest | - / readonly | API-Aktion (getImmoProspectRiskReport): Risikobericht aus der Prüfliste; prüft zuerst Recht und Geltungsbereich. | `{"prospect_id": 1}` |
| compareImmoFinancing | `immo_api_compare_immo_financing` | p4 | liest | - / readonly | API-Aktion (compareImmoFinancing): Finanzierungsangebote vergleichen; prüft zuerst Recht und Geltungsbereich. | `{"prospect_id": 1}` |
| rejectImmoProspect | `immo_api_reject_immo_prospect` | p4 | schreibt | - / clerk | API-Aktion (rejectImmoProspect): Kandidaten ablehnen (mit Grund und Wiedervorlage); prüft zuerst Recht und Geltungsbereich. | `{"prospect_id": 1, "rejection_reason_code": "price"}` |
| convertImmoProspect | `immo_api_convert_immo_prospect` | p4 | schreibt | - / manager | API-Aktion (convertImmoProspect): Kandidaten in den Bestand überführen (legt Erwerb an); prüft zuerst Recht und Geltungsbereich. | `{"prospect_id": 1, "deed_date": "2026-12-01"}` |
| checkImmoAcquisitionClosing | `immo_api_check_immo_acquisition_closing` | p4 | liest | - / readonly | API-Aktion (checkImmoAcquisitionClosing): Abschlussprüfung des Erwerbs; prüft zuerst Recht und Geltungsbereich. | `{"acquisition_id": 1}` |
| prepareImmoTakeover | `immo_api_prepare_immo_takeover` | p4 | schreibt | - / manager | API-Aktion (prepareImmoTakeover): Eintritt in Mietverhältnisse (§ 566 BGB) vorbereiten; prüft zuerst Recht und Geltungsbereich. | `{"acquisition_id": 1}` |
| getImmoAcquisitionProration | `immo_api_get_immo_acquisition_proration` | p4 | liest | - / readonly | API-Aktion (getImmoAcquisitionProration): Abgrenzung von Lasten und Nutzungen zum Übergang; prüft zuerst Recht und Geltungsbereich. | `{"acquisition_id": 1}` |
| getImmoAcquisitions | `immo_api_get_immo_acquisitions` | p4 | liest | - / readonly | API-Aktion (getImmoAcquisitions): Erwerbsvorgänge mit Spekulationsfrist; prüft zuerst Recht und Geltungsbereich. | `{"owner_id": 1, "plot_id": 5}` |
| getImmoAcquisition | `immo_api_get_immo_acquisition` | p4 | liest | - / readonly | API-Aktion (getImmoAcquisition): Erwerb mit Gegenständen, Kosten, Anschaffungskosten und Fristen; prüft zuerst Recht und Geltungsbereich. | `{"acquisition_id": 3}` |
| saveImmoAcquisition | `immo_api_save_immo_acquisition` | p4 | schreibt | - / clerk | API-Aktion (saveImmoAcquisition): Erwerb mit Gegenständen und Kosten speichern; prüft zuerst Recht und Geltungsbereich. | `{"acquisition": {"owner_id": 1, "acquisition_kind_code": "purchase", "purchase_price": 400000}, "objects": [], "costs": []}` |
| suggestImmoPriceSplit | `immo_api_suggest_immo_price_split` | p4 | liest | - / readonly | API-Aktion (suggestImmoPriceSplit): Kaufpreisaufteilung vorschlagen (nicht übernommen); prüft zuerst Recht und Geltungsbereich. | `{"acquisition_id": 3}` |
| applyImmoPriceSplit | `immo_api_apply_immo_price_split` | p4 | schreibt | - / clerk | API-Aktion (applyImmoPriceSplit): Kaufpreisaufteilung übernehmen; prüft zuerst Recht und Geltungsbereich. | `{"acquisition_id": 3, "valuation_id": 9}` |
| getImmoLandRegister | `immo_api_get_immo_land_register` | p4 | liest | - / readonly | API-Aktion (getImmoLandRegister): Grundbuchblätter mit Eintragungen und Darlehensverknüpfung; prüft zuerst Recht und Geltungsbereich. | `{"plot_id": 5}` |
| saveImmoLandRegisterSheet | `immo_api_save_immo_land_register_sheet` | p4 | schreibt | - / clerk | API-Aktion (saveImmoLandRegisterSheet): Grundbuchblatt mit Flurstücken speichern; prüft zuerst Recht und Geltungsbereich. | `{"sheet": {"owner_id": 1}, "parcels": []}` |
| saveImmoLandRegisterEntry | `immo_api_save_immo_land_register_entry` | p4 | schreibt | - / clerk | API-Aktion (saveImmoLandRegisterEntry): Grundbucheintragung speichern; prüft zuerst Recht und Geltungsbereich. | `{"entry": {"sheet_id": 1}}` |
| saveImmoEncumbrance | `immo_api_save_immo_encumbrance` | p4 | schreibt | - / clerk | API-Aktion (saveImmoEncumbrance): Last oder Beschränkung speichern; prüft zuerst Recht und Geltungsbereich. | `{"encumbrance": {"plot_id": 5}}` |
| getImmoLoans | `immo_api_get_immo_loans` | p4 | liest | - / readonly | API-Aktion (getImmoLoans): Darlehensübersicht mit Restschuld, Zinsbindung und Ampel; prüft zuerst Recht und Geltungsbereich. | `{"owner_id": 1, "status": "active"}` |
| getImmoLoan | `immo_api_get_immo_loan` | p4 | liest | - / readonly | API-Aktion (getImmoLoan): Darlehen mit Phasen, Auszahlungen, Ereignissen, Sicherheiten und Kennzahlen; prüft zuerst Recht und Geltungsbereich. | `{"loan_id": 12}` |
| saveImmoLoan | `immo_api_save_immo_loan` | p4 | schreibt | - / clerk | API-Aktion (saveImmoLoan): Darlehen mit Phasen und Auszahlungen speichern; prüft zuerst Recht und Geltungsbereich. | `{"contract_id": 12, "loan": {"loan_type_code": "annuity_loan", "nominal_amount": 200000}, "terms": [], "disbursements": []}` |
| saveImmoLoanTerm | `immo_api_save_immo_loan_term` | p4 | schreibt | - / clerk | API-Aktion (saveImmoLoanTerm): Darlehensphase speichern (schließt die vorherige zum Vortag); prüft zuerst Recht und Geltungsbereich. | `{"loan_id": 12, "term": {"valid_from": "2027-01-01", "rate_nominal": 3.5}}` |
| addImmoLoanEvent | `immo_api_add_immo_loan_event` | p4 | schreibt | - / manager | API-Aktion (addImmoLoanEvent): Darlehensereignis erfassen (z. B. Sondertilgung); prüft zuerst Recht und Geltungsbereich. | `{"loan_id": 12, "event_type_code": "special_repayment", "event_date": "2026-12-31", "amount": 5000}` |
| getImmoLoanSchedule | `immo_api_get_immo_loan_schedule` | p4 | liest | - / readonly | API-Aktion (getImmoLoanSchedule): Tilgungsplan; prüft zuerst Recht und Geltungsbereich. | `{"loan_id": 12, "until": "2030-12-31"}` |
| getImmoLoanBalance | `immo_api_get_immo_loan_balance` | p4 | liest | - / readonly | API-Aktion (getImmoLoanBalance): Restschuld zum Stichtag (Plan und Ist); prüft zuerst Recht und Geltungsbereich. | `{"loan_id": 12, "on": "2026-12-31"}` |
| getImmoLoan489 | `immo_api_get_immo_loan489` | p4 | liest | - / readonly | API-Aktion (getImmoLoan489): Kündigung nach § 489 BGB in beiden Lesarten; prüft zuerst Recht und Geltungsbereich. | `{"loan_id": 12, "mode": "early"}` |
| getImmoLoanInterestYear | `immo_api_get_immo_loan_interest_year` | p4 | liest | - / readonly | API-Aktion (getImmoLoanInterestYear): Zinsen eines Jahres für die Steuer; prüft zuerst Recht und Geltungsbereich. | `{"loan_id": 12, "year": 2026}` |
| matchImmoLoanPayment | `immo_api_match_immo_loan_payment` | p4 | liest | - / readonly | API-Aktion (matchImmoLoanPayment): Bankzahlung auf Zins, Tilgung und Sondertilgung aufteilen (Vorschlag); prüft zuerst Recht und Geltungsbereich. | `{"loan_id": 12, "paid_on": "2026-04-15", "amount": 1400}` |
| confirmImmoLoanInstallment | `immo_api_confirm_immo_loan_installment` | p4 | schreibt | - / clerk | API-Aktion (confirmImmoLoanInstallment): Rate bestätigen und buchen; prüft zuerst Recht und Geltungsbereich. | `{"loan_id": 12, "paid_on": "2026-04-15", "amount": 1400}` |
| saveImmoLoanBalance | `immo_api_save_immo_loan_balance` | p4 | schreibt | - / clerk | API-Aktion (saveImmoLoanBalance): Saldenbestätigung speichern, Abweichung zum Plan; prüft zuerst Recht und Geltungsbereich. | `{"loan_id": 12, "balance_date": "2026-12-31", "balance": 280000, "interest_year": 10698.4}` |
| saveImmoLoanCollateral | `immo_api_save_immo_loan_collateral` | p4 | schreibt | - / clerk | API-Aktion (saveImmoLoanCollateral): Darlehenssicherheit speichern; prüft zuerst Recht und Geltungsbereich. | `{"loan_id": 12, "collateral_type_code": "land_charge", "land_register_entry_id": 4}` |
| saveImmoLoanObjectShares | `immo_api_save_immo_loan_object_shares` | p4 | schreibt | - / clerk | API-Aktion (saveImmoLoanObjectShares): Darlehen Objekten und Zwecken zuordnen (Summenprüfung); prüft zuerst Recht und Geltungsbereich. | `{"loan_id": 12, "shares": [{"building_id": 8, "share_pct": 100, "purpose_code": "acquisition", "valid_from": "2026-01-01"}]}` |
| getImmoLoanFixRadar | `immo_api_get_immo_loan_fix_radar` | p4 | liest | - / readonly | API-Aktion (getImmoLoanFixRadar): Zinsbindungsenden mit Restschuld und Vorlauf; prüft zuerst Recht und Geltungsbereich. | `{"owner_id": 1, "months": 36}` |
| getImmoLoanRefinanceCompare | `immo_api_get_immo_loan_refinance_compare` | p4 | liest | - / readonly | API-Aktion (getImmoLoanRefinanceCompare): Anschlussfinanzierung gegen Vorfälligkeit vergleichen (unverbindliche Schätzung); prüft zuerst Recht und Geltungsbereich. | `{"loan_id": 12, "new_rate": 3.4}` |
| getImmoLoanSpecialWindow | `immo_api_get_immo_loan_special_window` | p4 | liest | - / readonly | API-Aktion (getImmoLoanSpecialWindow): Sondertilgungsfenster und Restrecht; prüft zuerst Recht und Geltungsbereich. | `{"loan_id": 12, "on": "2026-12-09"}` |
| getImmoMarketRates | `immo_api_get_immo_market_rates` | p4 | liest | finance.read / readonly | API-Aktion (getImmoMarketRates): Marktzinsreihe; prüft zuerst Recht und Geltungsbereich. | `{"rate_type_code": "building_loan_10y"}` |
| saveImmoMarketRate | `immo_api_save_immo_market_rate` | p4 | schreibt | finance.write / clerk | API-Aktion (saveImmoMarketRate): Marktzins speichern; prüft zuerst Recht und Geltungsbereich. | `{"rate_type_code": "building_loan_10y", "rate_date": "2026-12-01", "value": 3.4}` |
| getImmoValuations | `immo_api_get_immo_valuations` | p4 | liest | - / readonly | API-Aktion (getImmoValuations): Bewertungen; prüft zuerst Recht und Geltungsbereich. | `{"building_id": 8}` |
| saveImmoValuation | `immo_api_save_immo_valuation` | p4 | schreibt | - / clerk | API-Aktion (saveImmoValuation): Bewertung speichern; prüft zuerst Recht und Geltungsbereich. | `{"valuation": {"building_id": 8}}` |
| saveImmoLocalRent | `immo_api_save_immo_local_rent` | p4 | schreibt | - / clerk | API-Aktion (saveImmoLocalRent): ortsübliche Vergleichsmiete speichern; prüft zuerst Recht und Geltungsbereich. | `{"unit_id": 21, "rent_per_m2_mid": 8.0, "valid_from": "2026-01-01"}` |
| getImmoCapex | `immo_api_get_immo_capex` | p4 | liest | - / readonly | API-Aktion (getImmoCapex): Investitionen mit 15-Prozent-Stand; prüft zuerst Recht und Geltungsbereich. | `{"building_id": 8, "acquisition_id": 3}` |
| saveImmoCapex | `immo_api_save_immo_capex` | p4 | schreibt | - / clerk | API-Aktion (saveImmoCapex): Maßnahme speichern, Einordnung wird vorgeschlagen; prüft zuerst Recht und Geltungsbereich. | `{"capex": {"owner_id": 1, "building_id": 8, "title": "Dachsanierung", "amount_net": 20000}}` |
| confirmImmoCapexClass | `immo_api_confirm_immo_capex_class` | p4 | schreibt | - / manager | API-Aktion (confirmImmoCapexClass): Einordnung bestätigen, Abschreibungsstrang anlegen; prüft zuerst Recht und Geltungsbereich. | `{"capex_id": 7, "class_code": "production_cost"}` |
| distributeImmoCapex | `immo_api_distribute_immo_capex` | p4 | liest | - / readonly | API-Aktion (distributeImmoCapex): Verteilung nach § 82b EStDV; prüft zuerst Recht und Geltungsbereich. | `{"expenditure_id": 7, "distribution_years": 5}` |
| getImmoDepreciation | `immo_api_get_immo_depreciation` | p4 | liest | - / readonly | API-Aktion (getImmoDepreciation): Abschreibung eines Jahres; prüft zuerst Recht und Geltungsbereich. | `{"entity_type": "building", "entity_id": 8, "year": 2026}` |
| saveImmoDepreciationBase | `immo_api_save_immo_depreciation_base` | p4 | schreibt | - / clerk | API-Aktion (saveImmoDepreciationBase): Abschreibungsstrang speichern; prüft zuerst Recht und Geltungsbereich. | `{"base": {"owner_id": 1, "building_id": 8, "base_amount": 300000}}` |
| lockImmoDepreciationYear | `immo_api_lock_immo_depreciation_year` | p4 | schreibt | - / manager | API-Aktion (lockImmoDepreciationYear): Abschreibungsjahr festschreiben; prüft zuerst Recht und Geltungsbereich. | `{"base_id": 4, "tax_year": 2025, "amount": 6694.2}` |
| runImmoDepreciation | `immo_api_run_immo_depreciation` | p4 | schreibt | - / clerk | API-Aktion (runImmoDepreciation): Abschreibung eines Jahres berechnen (optional festschreiben); prüft zuerst Recht und Geltungsbereich. | `{"owner_id": 1, "tax_year": 2026}` |
| getImmoPropertyTax | `immo_api_get_immo_property_tax` | p4 | liest | - / readonly | API-Aktion (getImmoPropertyTax): Grundsteuerbescheide mit Raten; prüft zuerst Recht und Geltungsbereich. | `{"plot_id": 5, "year": 2026}` |
| saveImmoPropertyTax | `immo_api_save_immo_property_tax` | p4 | schreibt | - / clerk | API-Aktion (saveImmoPropertyTax): Grundsteuerbescheid speichern, Raten erzeugen; prüft zuerst Recht und Geltungsbereich. | `{"assessment": {"plot_id": 5, "annual_amount": 1200, "valid_from": "2025-01-01"}}` |
| getImmoKpis | `immo_api_get_immo_kpis` | p4 | liest | - / readonly | API-Aktion (getImmoKpis): Kennzahlen (Rendite, LTV, DSCR); prüft zuerst Recht und Geltungsbereich. | `{"entity_type": "building", "entity_id": 8, "year": 2026}` |
| getImmoFinanceDashboard | `immo_api_get_immo_finance_dashboard` | p4 | liest | - / readonly | API-Aktion (getImmoFinanceDashboard): Kacheln zur Finanzierung; prüft zuerst Recht und Geltungsbereich. | `{"owner_id": 1}` |
| getImmoTaxAnnexV | `immo_api_get_immo_tax_annex_v` | p4 | liest | - / readonly | API-Aktion (getImmoTaxAnnexV): Zuarbeit für die Anlage V; prüft zuerst Recht und Geltungsbereich. | `{"owner_id": 1, "tax_year": 2026}` |
| calculateImmoTaxForm | `immo_api_calculate_immo_tax_form` | p4 | schreibt | - / clerk | API-Aktion (calculateImmoTaxForm): Steuerformular berechnen (optional speichern); prüft zuerst Recht und Geltungsbereich. | `{"owner_id": 1, "tax_year": 2026}` |
| getImmoSpeculationCheck | `immo_api_get_immo_speculation_check` | p4 | liest | - / readonly | API-Aktion (getImmoSpeculationCheck): Spekulationsfrist prüfen; prüft zuerst Recht und Geltungsbereich. | `{"acquisition_id": 3, "on": "2026-12-09"}` |
| getImmoOwnUseRentCheck | `immo_api_get_immo_own_use_rent_check` | p4 | liest | - / readonly | API-Aktion (getImmoOwnUseRentCheck): Prüfung verbilligte Überlassung; prüft zuerst Recht und Geltungsbereich. | `{"contract_id": 12}` |
| immoObligationsDue | `immo_api_immo_obligations_due` | p4 | liest | - / readonly | API-Aktion (immoObligationsDue): Pflichtenkalender; prüft zuerst Recht und Geltungsbereich. | `{"as_of": "2026-12-09", "building_id": 8, "horizon_days": 365}` |
| immoObligationRecord | `immo_api_immo_obligation_record` | p4 | schreibt | - / clerk | API-Aktion (immoObligationRecord): Erledigung einer Pflicht eintragen; prüft zuerst Recht und Geltungsbereich. | `{"obligation_id": 5, "done_on": "2026-12-01", "result_code": "ok"}` |
| immoObligationSave | `immo_api_immo_obligation_save` | p4 | schreibt | - / clerk | API-Aktion (immoObligationSave): Pflicht anlegen oder ändern; prüft zuerst Recht und Geltungsbereich. | `{"obligation": {"obligation_type_code": "heating_check_60b", "building_id": 8}}` |
| immoObligationTypes | `immo_api_immo_obligation_types` | p4 | liest | operations.read / readonly | API-Aktion (immoObligationTypes): Katalog der Pflichtarten mit Rechtsstand; prüft zuerst Recht und Geltungsbereich. | `{"category_code": "heating"}` |
| immoAssetSave | `immo_api_immo_asset_save` | p4 | schreibt | - / clerk | API-Aktion (immoAssetSave): Anlage mit Energieträgern und versorgten Einheiten speichern; prüft zuerst Recht und Geltungsbereich. | `{"asset": {"building_id": 8, "asset_type_code": "gas_boiler", "name": "Kessel"}, "energy_sources": [], "units": [], "propose_obligations": true}` |
| immoAssetChange | `immo_api_immo_asset_change` | p4 | schreibt | - / clerk | API-Aktion (immoAssetChange): Änderung einer Anlage zum Stichtag; prüft zuerst Recht und Geltungsbereich. | `{"asset_id": 3, "change_on": "2027-01-01", "kind": "decommission"}` |
| immoAssetList | `immo_api_immo_asset_list` | p4 | liest | - / readonly | API-Aktion (immoAssetList): Anlagenbaum mit Versorgung und Pflichten; prüft zuerst Recht und Geltungsbereich. | `{"building_id": 8}` |
| immoFeaturesGet | `immo_api_immo_features_get` | p4 | liest | operations.read / readonly | API-Aktion (immoFeaturesGet): Merkmale eines Objekts; prüft zuerst Recht und Geltungsbereich. | `{"scope": "building", "id": 8}` |
| immoFeaturesSave | `immo_api_immo_features_save` | p4 | schreibt | operations.write / clerk | API-Aktion (immoFeaturesSave): Merkmale speichern (schließt Vorwerte); prüft zuerst Recht und Geltungsbereich. | `{"scope": "building", "id": 8, "features": []}` |
| immoEnergyCertificateSave | `immo_api_immo_energy_certificate_save` | p4 | schreibt | - / clerk | API-Aktion (immoEnergyCertificateSave): Energieausweis speichern; prüft zuerst Recht und Geltungsbereich. | `{"certificate": {"building_id": 8, "scope_code": "whole_building", "kind_code": "consumption"}}` |
| immoEnergyCertificateStatus | `immo_api_immo_energy_certificate_status` | p4 | liest | - / readonly | API-Aktion (immoEnergyCertificateStatus): Ausweisstatus des Hauses; prüft zuerst Recht und Geltungsbereich. | `{"building_id": 8}` |
| immoEnergyEstimate | `immo_api_immo_energy_estimate` | p4 | schreibt | - / clerk | API-Aktion (immoEnergyEstimate): inoffizieller Verbrauchskennwert (kein Energieausweis); prüft zuerst Recht und Geltungsbereich. | `{"building_id": 8, "years": 3}` |
| immoClimateFactorsImport | `immo_api_immo_climate_factors_import` | p4 | schreibt | operations.write / clerk | API-Aktion (immoClimateFactorsImport): Klimafaktoren importieren; prüft zuerst Recht und Geltungsbereich. | `{"source_ref": "DWD", "rows": [{"zip": "15366", "month_start": "2025-01-01", "kf": 1.1, "period_months": 1}]}` |
| immoListingEnergyDisclosure | `immo_api_immo_listing_energy_disclosure` | p4 | liest | - / readonly | API-Aktion (immoListingEnergyDisclosure): Pflichtangaben im Inserat prüfen (§ 87 GEG); prüft zuerst Recht und Geltungsbereich. | `{"listing_id": 4}` |
| immoPermitSave | `immo_api_immo_permit_save` | p4 | schreibt | - / clerk | API-Aktion (immoPermitSave): Bauakte-Vorgang speichern; prüft zuerst Recht und Geltungsbereich. | `{"permit": {"building_id": 8, "permit_type_code": "building_permit", "file_no": "B-1/26"}}` |
| immoPermitChecklist | `immo_api_immo_permit_checklist` | p4 | schreibt | - / clerk | API-Aktion (immoPermitChecklist): Checkliste der Folgen eines Vorgangs; prüft zuerst Recht und Geltungsbereich. | `{"permit_id": 2}` |
| immoWarrantyDeadlines | `immo_api_immo_warranty_deadlines` | p4 | liest | - / readonly | API-Aktion (immoWarrantyDeadlines): Gewährleistungsfristen; prüft zuerst Recht und Geltungsbereich. | `{"as_of": "2026-12-09", "horizon_days": 365}` |
| immoWarrantyNotifyDefect | `immo_api_immo_warranty_notify_defect` | p4 | schreibt | - / clerk | API-Aktion (immoWarrantyNotifyDefect): Mangel rügen; prüft zuerst Recht und Geltungsbereich. | `{"warranty_id": 2, "notified_on": "2026-12-09"}` |
| immoInsuranceSave | `immo_api_immo_insurance_save` | p4 | schreibt | - / clerk | API-Aktion (immoInsuranceSave): Versicherung mit Police, Bausteinen und Prämie speichern; prüft zuerst Recht und Geltungsbereich. | `{"owner_id": 1, "branch_code": "building", "policy_no": "P-1", "coverages": [], "premium": {"amount": 900, "interval_code": "yearly"}}` |
| immoInsuranceDeadlines | `immo_api_immo_insurance_deadlines` | p4 | liest | - / readonly | API-Aktion (immoInsuranceDeadlines): Versicherungsfristen; prüft zuerst Recht und Geltungsbereich. | `{"as_of": "2026-12-09", "horizon_days": 365}` |
| immoClaimSave | `immo_api_immo_claim_save` | p4 | schreibt | - / manager | API-Aktion (immoClaimSave): Schaden oder Forderung speichern; prüft zuerst Recht und Geltungsbereich. | `{"claim": {"owner_id": 1, "claim_type_code": "damage"}}` |
| immoWorkOrderSave | `immo_api_immo_work_order_save` | p4 | schreibt | - / clerk | API-Aktion (immoWorkOrderSave): Auftrag speichern; prüft zuerst Recht und Geltungsbereich. | `{"work_order": {"building_id": 8, "title": "Dachrinne", "kind_code": "repair"}}` |
| immoQuoteSave | `immo_api_immo_quote_save` | p4 | schreibt | - / clerk | API-Aktion (immoQuoteSave): Angebot speichern, Rang und Abstand zum Budget; prüft zuerst Recht und Geltungsbereich. | `{"quote": {"work_order_id": 3, "vendor_id": 5, "net_amount": 1500}}` |
| immoQuoteAccept | `immo_api_immo_quote_accept` | p4 | schreibt | - / clerk | API-Aktion (immoQuoteAccept): Angebot annehmen; prüft zuerst Recht und Geltungsbereich. | `{"quote_id": 6}` |
| immoDefectSave | `immo_api_immo_defect_save` | p4 | schreibt | - / clerk | API-Aktion (immoDefectSave): Mangel melden oder ändern; prüft zuerst Recht und Geltungsbereich. | `{"defect": {"building_id": 8, "category_code": "water", "description": "Feuchter Fleck"}}` |
| immoDefectBoard | `immo_api_immo_defect_board` | p4 | liest | - / readonly | API-Aktion (immoDefectBoard): Mängel nach Zustand; prüft zuerst Recht und Geltungsbereich. | `{"building_id": 8}` |
| immoHandoverCreate | `immo_api_immo_handover_create` | p4 | schreibt | - / clerk | API-Aktion (immoHandoverCreate): Übergabeprotokoll in einer Transaktion; prüft zuerst Recht und Geltungsbereich. | `{"unit_id": 21, "kind_code": "move_in", "handover_on": "2026-12-09", "items": [], "readings": [], "keys": []}` |
| immoHandoverGet | `immo_api_immo_handover_get` | p4 | liest | - / readonly | API-Aktion (immoHandoverGet): Übergabeprotokoll lesen; prüft zuerst Recht und Geltungsbereich. | `{"handover_id": 2}` |
| immoKeySave | `immo_api_immo_key_save` | p4 | schreibt | - / clerk | API-Aktion (immoKeySave): Schlüssel speichern; prüft zuerst Recht und Geltungsbereich. | `{"key": {"building_id": 8, "key_no": "S1"}}` |
| immoKeyIssue | `immo_api_immo_key_issue` | p4 | schreibt | - / clerk | API-Aktion (immoKeyIssue): Schlüssel ausgeben; prüft zuerst Recht und Geltungsbereich. | `{"key_id": 3, "party_id": 7, "on": "2026-12-09"}` |
| immoKeyReturn | `immo_api_immo_key_return` | p4 | schreibt | - / clerk | API-Aktion (immoKeyReturn): Schlüssel zurücknehmen; prüft zuerst Recht und Geltungsbereich. | `{"key_id": 3, "on": "2026-12-31"}` |
| immoListingSave | `immo_api_immo_listing_save` | p4 | schreibt | - / clerk | API-Aktion (immoListingSave): Inserat speichern; prüft zuerst Recht und Geltungsbereich. | `{"listing": {"unit_id": 21, "title": "2-Zimmer-Wohnung"}}` |
| immoListingPublish | `immo_api_immo_listing_publish` | p4 | schreibt | - / clerk | API-Aktion (immoListingPublish): Inserat veröffentlichen (Prüfung der Energieangaben); prüft zuerst Recht und Geltungsbereich. | `{"listing_id": 4, "channels": []}` |
| immoApplicantSave | `immo_api_immo_applicant_save` | p4 | schreibt | - / clerk | API-Aktion (immoApplicantSave): Bewerber speichern; prüft zuerst Recht und Geltungsbereich. | `{"applicant": {"listing_id": 4, "contact_name": "Beispiel Interessent"}}` |
| immoApplicantStatus | `immo_api_immo_applicant_status` | p4 | schreibt | - / clerk | API-Aktion (immoApplicantStatus): Bewerberstatus setzen, Löschfrist ableiten; prüft zuerst Recht und Geltungsbereich. | `{"applicant_id": 9, "status_code": "declined_by_landlord"}` |
| immoViewingSave | `immo_api_immo_viewing_save` | p4 | schreibt | - / clerk | API-Aktion (immoViewingSave): Besichtigung speichern; prüft zuerst Recht und Geltungsbereich. | `{"viewing": {"unit_id": 21, "viewing_at": "2026-12-15T10:00:00"}}` |
| immoApplicantsPurge | `immo_api_immo_applicants_purge` | p4 | schreibt | privacy.process / manager | API-Aktion (immoApplicantsPurge): Bewerberdaten nach Ablauf der Löschfrist anonymisieren (DSGVO); prüft zuerst Recht und Geltungsbereich. | `{"as_of": "2026-12-09"}` |
| immoRecommendations60 | `immo_api_immo_recommendations60` | p4 | liest | - / readonly | API-Aktion (immoRecommendations60): Empfehlungen des Gebäudebetriebs (nur lesend); prüft zuerst Recht und Geltungsbereich. | `{"building_id": 8}` |
| acknowledgeLegalNotice | `immo_api_acknowledge_legal_notice` | p5 | schreibt | - / readonly | API-Aktion (jsonb nach jsonb, über immo_api): Bestätigt einen Hinweistext; prüft zuerst das Recht | `{"note": "Beispiel", "notice_id": 1, "owner_id": 1}` |
| applyImport | `immo_api_apply_import` | p5 | schreibt | import.run / clerk | API-Aktion (jsonb nach jsonb, über immo_api): Übernimmt einen Importlauf (Vorschau oder Ausführung); prüft zuerst das Recht | `{"batch_id": 1, "dry_run": true}` |
| applyRetention | `immo_api_apply_retention` | p5 | schreibt | privacy.process / admin | API-Aktion (jsonb nach jsonb, über immo_api): Wendet eine Aufbewahrungsregel an; prüft zuerst das Recht | `{"confirm": true, "dry_run": true, "rule_id": 1}` |
| applyWizard | `immo_api_apply_wizard` | p5 | schreibt | wizard.use / clerk | API-Aktion (jsonb nach jsonb, über immo_api): Übernimmt einen Assistentenentwurf; prüft zuerst das Recht | `{"building": "Beispiel", "buildings": "Beispiel", "draft_id": 1, "dry_run": true}` |
| confirmComplianceFinding | `immo_api_confirm_compliance_finding` | p5 | schreibt | compliance.confirm_deviation / manager | API-Aktion (jsonb nach jsonb, über immo_api): Bestätigt eine Abweichung eines Befunds; prüft zuerst das Recht | `{"reason": "Beispiel"}` |
| createDemoData | `immo_api_create_demo_data` | p5 | schreibt | demo.manage / admin | API-Aktion (jsonb nach jsonb, über immo_api): Legt Beispieldaten an; prüft zuerst das Recht | `{"scenario": "Beispiel"}` |
| createErasureRequest | `immo_api_create_erasure_request` | p5 | schreibt | privacy.process / admin | API-Aktion (jsonb nach jsonb, über immo_api): Legt eine Betroffenenanfrage an; prüft zuerst das Recht | `{"party_id": 1, "scope": "Beispiel", "type": "Beispiel"}` |
| deleteUserScope | `immo_api_delete_user_scope` | p5 | schreibt | roles.manage / admin | API-Aktion (jsonb nach jsonb, über immo_api): Entfernt eine Benutzerzuordnung; prüft zuerst das Recht | `{"id": 1}` |
| executeErasure | `immo_api_execute_erasure` | p5 | schreibt | privacy.process / admin | API-Aktion (jsonb nach jsonb, über immo_api): Führt eine Betroffenenanfrage aus; prüft zuerst das Recht | `{"confirm": true, "request_id": 1}` |
| exportPersonData | `immo_api_export_person_data` | p5 | liest | privacy.process / admin | API-Aktion (jsonb nach jsonb, über immo_api): Liefert den Auskunftsexport einer Person; prüft zuerst das Recht | `{"request_id": 1}` |
| getAuditLog | `immo_api_get_audit_log` | p5 | liest | audit.read / admin | API-Aktion (jsonb nach jsonb, über immo_api): Liest das Änderungsprotokoll; prüft zuerst das Recht | `{}` |
| getComplianceRules | `immo_api_get_compliance_rules` | p5 | liest | compliance.view / readonly | API-Aktion (jsonb nach jsonb, über immo_api): Listet die Prüfregeln; prüft zuerst das Recht | `{"area_code": "Beispiel", "entity_type": "Beispiel"}` |
| getComplianceStatus | `immo_api_get_compliance_status` | p5 | liest | compliance.view / readonly | API-Aktion (jsonb nach jsonb, über immo_api): Liefert den Prüfstand eines Vorgangs; prüft zuerst das Recht | `{"entity_type": "Beispiel"}` |
| getErasurePlan | `immo_api_get_erasure_plan` | p5 | liest | privacy.process / admin | API-Aktion (jsonb nach jsonb, über immo_api): Liefert den Plan einer Löschanfrage; prüft zuerst das Recht | `{"request_id": 1}` |
| getImmoSettings | `immo_api_get_immo_settings` | p5 | liest | settings.manage / admin | API-Aktion (jsonb nach jsonb, über immo_api): Listet die Einstellungen; prüft zuerst das Recht | `{"building_id": 1, "date": "2026-01-31", "owner_id": 1}` |
| getImportBatch | `immo_api_get_import_batch` | p5 | liest | import.run / clerk | API-Aktion (jsonb nach jsonb, über immo_api): Liefert einen Importlauf mit Zeilen; prüft zuerst das Recht | `{"batch_id": 1, "limit": 1, "status_code": "Beispiel"}` |
| getImportKinds | `immo_api_get_import_kinds` | p5 | liest | import.run / clerk | API-Aktion (jsonb nach jsonb, über immo_api): Listet die Zielarten des Imports; prüft zuerst das Recht | `{}` |
| getImportMappings | `immo_api_get_import_mappings` | p5 | liest | import.run / clerk | API-Aktion (jsonb nach jsonb, über immo_api): Listet Spaltenzuordnungen; prüft zuerst das Recht | `{"target_kind_code": "Beispiel"}` |
| getLegalNotices | `immo_api_get_legal_notices` | p5 | liest | - / readonly | API-Aktion (jsonb nach jsonb, über immo_api): Liefert die gültigen Hinweistexte; prüft zuerst das Recht | `{"country": "Beispiel", "date": "2026-01-31", "language": "Beispiel", "scope_code": "Beispiel"}` |
| getLegalParam | `immo_api_get_legal_param` | p5 | liest | masterdata.read / readonly | API-Aktion (jsonb nach jsonb, über immo_api): Liefert einen Rechtsparameter zum Stichtag; prüft zuerst das Recht | `{}` |
| getLegalParams | `immo_api_get_legal_params` | p5 | liest | masterdata.read / readonly | API-Aktion (jsonb nach jsonb, über immo_api): Listet Rechtsparameter; prüft zuerst das Recht | `{"area_code": "Beispiel", "date": "2026-01-31", "owner_id": 1, "region_code": "Beispiel"}` |
| getLegalReviewDue | `immo_api_get_legal_review_due` | p5 | liest | legal_params.manage / admin | API-Aktion (jsonb nach jsonb, über immo_api): Listet fällige Prüfungen von Rechtsparametern; prüft zuerst das Recht | `{"date": "2026-01-31"}` |
| getMyPermissions | `immo_api_get_my_permissions` | p5 | liest | - / readonly | API-Aktion (jsonb nach jsonb, über immo_api): Liefert die Rechte des Benutzers; prüft zuerst das Recht | `{}` |
| getNumberRanges | `immo_api_get_number_ranges` | p5 | liest | numbers.manage / admin | API-Aktion (jsonb nach jsonb, über immo_api): Listet Nummernkreise; prüft zuerst das Recht | `{}` |
| getPlatformSelfcheck | `immo_api_get_platform_selfcheck` | p5 | liest | settings.manage / admin | API-Aktion (jsonb nach jsonb, über immo_api): Liefert die Selbstprüfung der Plattform; prüft zuerst das Recht | `{}` |
| getRetentionDue | `immo_api_get_retention_due` | p5 | liest | privacy.process / admin | API-Aktion (jsonb nach jsonb, über immo_api): Listet abgelaufene Aufbewahrungsfristen; prüft zuerst das Recht | `{"as_of": "2026-01-31"}` |
| getRoles | `immo_api_get_roles` | p5 | liest | roles.manage / admin | API-Aktion (jsonb nach jsonb, über immo_api): Listet Rollen und Rechte; prüft zuerst das Recht | `{}` |
| getSetupTemplates | `immo_api_get_setup_templates` | p5 | liest | wizard.use / clerk | API-Aktion (jsonb nach jsonb, über immo_api): Listet Assistentenvorlagen; prüft zuerst das Recht | `{"country": "Beispiel", "mode": "Beispiel"}` |
| getUserScopes | `immo_api_get_user_scopes` | p5 | liest | roles.manage / admin | API-Aktion (jsonb nach jsonb, über immo_api): Listet Benutzerzuordnungen; prüft zuerst das Recht | `{}` |
| getWizard | `immo_api_get_wizard` | p5 | liest | wizard.use / clerk | API-Aktion (jsonb nach jsonb, über immo_api): Liefert einen Assistentenentwurf; prüft zuerst das Recht | `{"draft_id": 1}` |
| loadImportRows | `immo_api_load_import_rows` | p5 | schreibt | import.run / clerk | API-Aktion (jsonb nach jsonb, über immo_api): Lädt Zeilen in einen Importlauf; prüft zuerst das Recht | `{"batch_id": 1, "rows": "Beispiel"}` |
| previewNumber | `immo_api_preview_number` | p5 | liest | numbers.manage / admin | API-Aktion (jsonb nach jsonb, über immo_api): Zeigt die nächste Nummer ohne Vergabe; prüft zuerst das Recht | `{"building_id": 1, "date": "2026-01-31", "owner_id": 1, "range_code": "Beispiel"}` |
| removeDemoData | `immo_api_remove_demo_data` | p5 | schreibt | demo.manage / admin | API-Aktion (jsonb nach jsonb, über immo_api): Entfernt Beispieldaten; prüft zuerst das Recht | `{"dry_run": true, "run_id": 1}` |
| rollbackImport | `immo_api_rollback_import` | p5 | schreibt | import.run / clerk | API-Aktion (jsonb nach jsonb, über immo_api): Nimmt einen Importlauf zurück; prüft zuerst das Recht | `{"batch_id": 1}` |
| runCompliance | `immo_api_run_compliance` | p5 | schreibt | compliance.view / readonly | API-Aktion (jsonb nach jsonb, über immo_api): Führt die Rechtsprüfung eines Vorgangs aus; prüft zuerst das Recht | `{"context": "Beispiel", "entity_type": "Beispiel", "trigger": "Beispiel"}` |
| saveImmoSetting | `immo_api_save_immo_setting` | p5 | schreibt | settings.manage / admin | API-Aktion (jsonb nach jsonb, über immo_api): Speichert eine Einstellung; prüft zuerst das Recht | `{}` |
| saveImportMapping | `immo_api_save_import_mapping` | p5 | schreibt | import.run / clerk | API-Aktion (jsonb nach jsonb, über immo_api): Speichert eine Spaltenzuordnung; prüft zuerst das Recht | `{}` |
| saveLegalParamOverride | `immo_api_save_legal_param_override` | p5 | schreibt | legal_params.manage / admin | API-Aktion (jsonb nach jsonb, über immo_api): Legt eine Abweichung eines Rechtsparameters an; prüft zuerst das Recht | `{}` |
| saveNumberRange | `immo_api_save_number_range` | p5 | schreibt | numbers.manage / admin | API-Aktion (jsonb nach jsonb, über immo_api): Speichert einen Nummernkreis; prüft zuerst das Recht | `{}` |
| saveRolePermissions | `immo_api_save_role_permissions` | p5 | schreibt | roles.manage / admin | API-Aktion (jsonb nach jsonb, über immo_api): Speichert die Rechte einer Rolle; prüft zuerst das Recht | `{"actions": "Beispiel", "name": "Beispiel", "role_code": "Beispiel"}` |
| saveSetupTemplate | `immo_api_save_setup_template` | p5 | schreibt | templates.manage / manager | API-Aktion (jsonb nach jsonb, über immo_api): Speichert eine Vorlage; prüft zuerst das Recht | `{}` |
| saveUserScope | `immo_api_save_user_scope` | p5 | schreibt | roles.manage / admin | API-Aktion (jsonb nach jsonb, über immo_api): Speichert eine Benutzerzuordnung; prüft zuerst das Recht | `{}` |
| saveWizardStep | `immo_api_save_wizard_step` | p5 | schreibt | wizard.use / clerk | API-Aktion (jsonb nach jsonb, über immo_api): Speichert einen Schritt des Entwurfs; prüft zuerst das Recht | `{"draft_id": 1, "expected_revision": 1, "payload": "Beispiel", "step": "Beispiel"}` |
| setComplianceRuleDisabled | `immo_api_set_compliance_rule_disabled` | p5 | schreibt | legal_params.manage / admin | API-Aktion (jsonb nach jsonb, über immo_api): Schaltet eine Prüfregel ab oder an; prüft zuerst das Recht | `{"disabled": true, "reason": "Beispiel", "rule_id": 1}` |
| startImport | `immo_api_start_import` | p5 | schreibt | import.run / clerk | API-Aktion (jsonb nach jsonb, über immo_api): Startet einen Importlauf; prüft zuerst das Recht | `{}` |
| startWizard | `immo_api_start_wizard` | p5 | schreibt | wizard.use / clerk | API-Aktion (jsonb nach jsonb, über immo_api): Startet einen Assistentenentwurf; prüft zuerst das Recht | `{}` |
| validateImport | `immo_api_validate_import` | p5 | schreibt | import.run / clerk | API-Aktion (jsonb nach jsonb, über immo_api): Prüft einen Importlauf; prüft zuerst das Recht | `{"batch_id": 1}` |
| validateWizard | `immo_api_validate_wizard` | p5 | schreibt | wizard.use / clerk | API-Aktion (jsonb nach jsonb, über immo_api): Prüft einen Assistentenentwurf; prüft zuerst das Recht | `{"draft_id": 1}` |
| Teilvorgang starten | `immo_process_start_sub` | s4 | schreibt | - / clerk | Immo: startet den Unter-Vorgang eines Schritts der Art sub_process (Zielobjekt aus target_entity, ein Kind je Element bei for_each_path) | `{"process_id": 1, "step_code": "Beispiel"}` |
| Verkauf: Wertermittlung | `immo_disposal_valuation` | s4 | liest | - / readonly | Immo Verkauf: überschlägige, ausdrücklich unverbindliche Wertermittlung (Ertragswert, Vergleichsfaktor, jüngste Bewertung) aus Daten, Spekulationsfrist über immo_speculation_check, Vorfälligkeitsschätzung über die Darlehensdaten, Steuer-Hinweise; fehlende Annahmen stehen unter missing | `{}` |
| Verkauf: Schlussabrechnung | `immo_disposal_final_settlement` | s4 | schreibt | - / clerk | Immo Verkauf: Übergangsabrechnung zum Stichtag (Abgrenzung Mieten und Vorauszahlungen, Kautionsübergabe § 566a BGB, Zwischenablesung, offene Posten, offene Abrechnungen); mit apply werden Zwischenablesungen und Kautionsübergabe gebucht, Stammdaten per valid_to abgeschlossen und ein Übergabeprotokoll | `{}` |
| Abrechnung berechnen | `immo_api_calculate_settlement` | s1 | schreibt | settlement.calculate / clerk | API-Aktion (jsonb nach jsonb, über immo_api): Berechnet eine Abrechnung neu; prüft zuerst das Recht settlement.calculate | `{"opts": "Beispiel", "settlement_id": 1}` |
| CO2-Erstattungsanspruch berechnen | `immo_api_co2_claim_calculate` | s6 | liest | contract.read / clerk | API-Aktion (jsonb nach jsonb, über immo_api): Berechnet einen CO2-Erstattungsanspruch ohne zu speichern; prüft zuerst das Recht contract.read | `{"invoice_issued_on": "2026-01-31", "period_from": "2026-01-31", "period_to": "2026-01-31"}` |
| CO2-Erstattungsanspruch speichern | `immo_api_co2_claim_save` | s6 | schreibt | contract.write / clerk | API-Aktion (jsonb nach jsonb, über immo_api): Speichert einen CO2-Erstattungsanspruch; prüft zuerst das Recht contract.write | `{"invoice_issued_on": "2026-01-31", "period_from": "2026-01-31", "period_to": "2026-01-31"}` |
| CO2-Erstattungsanspruch entscheiden | `immo_api_co2_claim_decide` | s6 | schreibt | contract.write / clerk | API-Aktion (jsonb nach jsonb, über immo_api): Entscheidet über einen CO2-Erstattungsanspruch; prüft zuerst das Recht contract.write | `{"decision": "Beispiel", "id": 1, "decided_on": "2026-01-31", "settlement_id": 1}` |
| CO2-Pflichtangaben der Mieterabrechnung | `immo_api_co2_disclosure` | s6 | liest | settlement.read / readonly | API-Aktion (jsonb nach jsonb, über immo_api): Liefert die Pflichtangaben der CO2-Aufteilung einer Mieterzeile; prüft zuerst das Recht settlement.read | `{"settlement_tenant_id": 1}` |
| suggestSettlementPeriod | `immo_api_suggest_settlement_period` | s7 | liest | - / readonly | API-Aktion (jsonb nach jsonb, über immo_api): Zeitraumvorschlag für die Abrechnung eines Kreises; prüft zuerst Recht und Geltungsbereich | `{}` |
| getCostOverview | `immo_api_get_cost_overview` | s7 | liest | - / readonly | API-Aktion (jsonb nach jsonb, über immo_api): Kostenübersicht je Kreis mit Vorjahresvergleich, Ausreißern und fehlenden Kostenarten; prüft zuerst Recht und Geltungsbereich | `{}` |
| getSettlementPrecheck | `immo_api_get_settlement_precheck` | s7 | liest | - / readonly | API-Aktion (jsonb nach jsonb, über immo_api): Vollständigkeitsprüfung vor der Berechnung; prüft zuerst Recht und Geltungsbereich | `{}` |
| getSettlement | `immo_api_get_settlement` | s7 | liest | - / readonly | API-Aktion (jsonb nach jsonb, über immo_api): Abrechnung mit Kopf, Summen und Mieterzeilen lesen; prüft zuerst Recht und Geltungsbereich | `{}` |
| getSettlementCockpit | `immo_api_get_settlement_cockpit` | s7 | liest | - / readonly | API-Aktion (jsonb nach jsonb, über immo_api): Übersicht je Eigentümer und Jahr mit Status und Fristampel; prüft zuerst Recht und Geltungsbereich | `{}` |
| getSettlementSheet | `immo_api_get_settlement_sheet` | s7 | liest | - / readonly | API-Aktion (jsonb nach jsonb, über immo_api): Mieterblatt mit allen Pflichtbestandteilen für den Ausdruck; prüft zuerst Recht und Geltungsbereich | `{}` |
| getSettlementFormCheck | `immo_api_get_settlement_form_check` | s7 | liest | - / readonly | API-Aktion (jsonb nach jsonb, über immo_api): Formprüfung der Mieterabrechnung; prüft zuerst Recht und Geltungsbereich | `{}` |
| getSettlementEvidence | `immo_api_get_settlement_evidence` | s7 | liest | - / readonly | API-Aktion (jsonb nach jsonb, über immo_api): Belegeinsicht je Kostenart mit Schwärzungskennzeichen; prüft zuerst Recht und Geltungsbereich | `{}` |
| getSettlementDeadlines | `immo_api_get_settlement_deadlines` | s7 | liest | - / readonly | API-Aktion (jsonb nach jsonb, über immo_api): Fristampel je Mieter (Abrechnungsfrist, Zugang, Einwendung, Verjährung); prüft zuerst Recht und Geltungsbereich | `{}` |
| compareSettlements | `immo_api_compare_settlements` | s7 | liest | - / readonly | API-Aktion (jsonb nach jsonb, über immo_api): Vergleich zweier Abrechnungen oder Fassungen; prüft zuerst Recht und Geltungsbereich | `{}` |
| createSettlement | `immo_api_create_settlement` | s7 | schreibt | - / clerk | API-Aktion (jsonb nach jsonb, über immo_api): Abrechnung für einen Kreis und Zeitraum anlegen; prüft zuerst Recht und Geltungsbereich | `{}` |
| createSettlementYear | `immo_api_create_settlement_year` | s7 | schreibt | - / clerk | API-Aktion (jsonb nach jsonb, über immo_api): Jahreslauf: Abrechnungen für alle Kreise eines Eigentümers anlegen; prüft zuerst Recht und Geltungsbereich | `{}` |
| saveCostItem | `immo_api_save_cost_item` | s7 | schreibt | - / clerk | API-Aktion (jsonb nach jsonb, über immo_api): Kostenposition speichern; prüft zuerst Recht und Geltungsbereich | `{}` |
| deleteCostItem | `immo_api_delete_cost_item` | s7 | schreibt | - / clerk | API-Aktion (jsonb nach jsonb, über immo_api): Kostenposition löschen; prüft zuerst Recht und Geltungsbereich | `{}` |
| costItemFromAp | `immo_api_cost_item_from_ap` | s7 | schreibt | - / clerk | API-Aktion (jsonb nach jsonb, über immo_api): Kostenposition aus einer Eingangsrechnung übernehmen; prüft zuerst Recht und Geltungsbereich | `{}` |
| costItemFromProposal | `immo_api_cost_item_from_proposal` | s7 | schreibt | - / clerk | API-Aktion (jsonb nach jsonb, über immo_api): Kostenposition aus einem Belegvorschlag übernehmen; prüft zuerst Recht und Geltungsbereich | `{}` |
| getPrepaymentProposal | `immo_api_get_prepayment_proposal` | s7 | schreibt | - / clerk | API-Aktion (jsonb nach jsonb, über immo_api): Vorschlag neue Vorauszahlung nach § 560 Abs. 4 BGB; mit apply wird er auf die Mieterzeilen geschrieben; prüft zuerst Recht und Geltungsbereich | `{}` |
| reviewSettlement | `immo_api_review_settlement` | s7 | schreibt | - / clerk | API-Aktion (jsonb nach jsonb, über immo_api): Berechnete Abrechnung als geprüft markieren; prüft zuerst Recht und Geltungsbereich | `{}` |
| forecastSettlement | `immo_api_forecast_settlement` | s7 | schreibt | - / clerk | API-Aktion (jsonb nach jsonb, über immo_api): Vorschau der Abrechnung mitten im Jahr; mit save wird sie gespeichert; prüft zuerst Recht und Geltungsbereich | `{}` |
| finalizeSettlement | `immo_api_finalize_settlement` | s7 | schreibt | - / manager | API-Aktion (jsonb nach jsonb, über immo_api): Abrechnung festschreiben (Tor, Momentaufnahme, Sollstellung, Fristen); prüft zuerst Recht und Geltungsbereich | `{}` |
| newSettlementVersion | `immo_api_new_settlement_version` | s7 | schreibt | - / manager | API-Aktion (jsonb nach jsonb, über immo_api): Neue Fassung einer festgeschriebenen Abrechnung mit Begründung; prüft zuerst Recht und Geltungsbereich | `{}` |
| cancelSettlement | `immo_api_cancel_settlement` | s7 | schreibt | - / manager | API-Aktion (jsonb nach jsonb, über immo_api): Abrechnung stornieren; prüft zuerst Recht und Geltungsbereich | `{}` |
| recordSettlementDelivery | `immo_api_record_settlement_delivery` | s7 | schreibt | - / manager | API-Aktion (jsonb nach jsonb, über immo_api): Zustellung an den Mieter erfassen und Frist prüfen; prüft zuerst Recht und Geltungsbereich | `{}` |
| excuseSettlementDeadline | `immo_api_excuse_settlement_deadline` | s7 | schreibt | - / manager | API-Aktion (jsonb nach jsonb, über immo_api): Verspätung als nicht zu vertreten bestätigen; prüft zuerst Recht und Geltungsbereich | `{}` |
| saveSettlementObjection | `immo_api_save_settlement_objection` | s7 | schreibt | - / manager | API-Aktion (jsonb nach jsonb, über immo_api): Einwendung des Mieters erfassen; prüft zuerst Recht und Geltungsbereich | `{}` |
| setSettlementObjectionStatus | `immo_api_set_settlement_objection_status` | s7 | schreibt | - / manager | API-Aktion (jsonb nach jsonb, über immo_api): Status einer Einwendung führen; prüft zuerst Recht und Geltungsbereich | `{}` |
| closeSettlement | `immo_api_close_settlement` | s7 | schreibt | - / manager | API-Aktion (jsonb nach jsonb, über immo_api): Abrechnung abschließen; prüft zuerst Recht und Geltungsbereich | `{}` |
| boot | `immo_api_boot` | p8 | liest | - / readonly | Start der Oberfläche: Rechte, Einstellungen, kleine Kataloge, Verzeichnis und Zähler in einem Aufruf: {catalogs?, with_entities?, slim?} | `{"catalogs": "Beispiel", "slim": true, "with_entities": true}` |
| metaEntities | `immo_api_meta_entities` | p8 | liest | - / readonly | Verzeichnis aller bedienbaren Entitäten: {only_allowed?, slim?, known_version?} | `{"known_version": "Beispiel", "only_allowed": true, "slim": true}` |
| metaEntity | `immo_api_meta_entity` | p8 | liest | - / readonly | Feldbeschreibung einer Entität: {entity, known_version?}; stabil, mit Versionskennung (Optionen der Kataloge getrennt und immer frisch) | `{"entity": "Beispiel", "known_version": "Beispiel"}` |
| entityList | `immo_api_entity_list` | p8 | liest | - / readonly | Liste: {entity, filter?, search?, sort?, limit?, offset?, on_date?, columns?} | `{"entity": "Beispiel"}` |
| entityGet | `immo_api_entity_get` | p8 | liest | - / readonly | Ein Datensatz: {entity, id}; id ist die Zahl oder der Text des Schlüssels, bei zusammengesetztem Schlüssel ein Objekt | `{"entity": "Beispiel", "id": 1}` |
| entityLookup | `immo_api_entity_lookup` | p8 | liest | - / readonly | Auswahl für Verweisfelder: {entity, search?, limit?, ids?, include_inactive?} | `{"entity": "Beispiel"}` |
| search | `immo_api_search` | p8 | liest | - / readonly | Globale Suche über Personen, Eigentümer, Grundstücke, Häuser, Einheiten, Verträge, Zähler, Dokumente, Vorgänge und Fristen: {text, limit?, types?} | `{"text": "Beispiel", "limit": 1, "types": "Beispiel"}` |
| entitySave | `immo_api_entity_save` | p8 | schreibt | - / clerk | Anlegen (ohne id) oder Ändern (mit id): {entity, id?, values, version?} | `{"entity": "Beispiel", "values": "Beispiel", "id": 1, "version": "Beispiel"}` |
| entityDelete | `immo_api_entity_delete` | p8 | schreibt | - / clerk | Löschen: {entity, id} | `{"entity": "Beispiel", "id": 1}` |
| entityChangeFrom | `immo_api_entity_change_from` | p8 | schreibt | - / clerk | Zum Stichtag ändern: {entity, id, effective_on, values, version?} | `{"effective_on": "2026-01-31", "entity": "Beispiel", "id": 1, "values": "Beispiel"}` |
| immoDocumentFile | `immo_api_document_file` | p8 | liest | - / readonly | Dokumentdatei zum Ausliefern: {document_id, access?}; prüft Recht und Eigentümer-Geltungsbereich, protokolliert den Zugriff und liefert Ablagepfad, Prüfsumme, Namen und Typ für die PHP-Weiche | `{"document_id": 1, "access": "Beispiel"}` |
| runTick | `immo_api_run_tick` | merge2 | schreibt | settings.manage / admin | API-Aktion (jsonb nach jsonb, über immo_api): Stößt den Taktgeber an {today?, charges?, recommendations?, processes?}; prüft zuerst das Recht | `{"charges": true, "processes": true, "recommendations": true, "today": "2026-01-31"}` |
| closePeriod | `immo_api_close_period` | merge2 | schreibt | period.close / manager | API-Aktion (jsonb nach jsonb, über immo_api): Schreibt einen Zeitraum fest oder zeigt die Vorschau {owner_id, period_from, period_to, period_kind_code?, dry_run?}; prüft zuerst das Recht | `{"owner_id": 1, "period_from": "2026-01-31", "period_to": "2026-01-31"}` |

## Alle immo_*-Funktionen (aus der Datenbank erzeugt)

| Funktion | Beschreibung |
|---|---|
| `immo_account_statement` | Immo Zahlungen: Mietkonto je Vertrag mit laufendem Saldo, offenen Posten, Guthaben, fällig und überfällig |
| `immo_acquisition_basis` | Immo: Anschaffungskosten und Aufteilung auf Grund und Boden, Gebäude, Außenanlagen, Inventar samt Nebenkosten; Finanzierungskosten sind nie enthalten |
| `immo_acquisition_closing_check` | Immo: Vollzugsprüfung, Kaufpreisfälligkeit erst bei erfüllten Bedingungen |
| `immo_acquisition_proration` | Immo: Abgrenzung zum Übergangstag, taggenau oder 30/360 |
| `immo_acquisition_takeover_prepare` | Immo: Übernahmeliste der Mietverhältnisse (§ 566 BGB) |
| `immo_add_months` | Monatsaddition mit Monatsende-Regel (31.01. plus 1 Monat gleich Monatsende), § 188 Abs. 3 BGB |
| `immo_ai_add_field` | Legt einen Vorschlagswert mit Datentypprüfung, Zitatprüfung und offener Entscheidung an |
| `immo_ai_agreement_save` | Trägt den Auftragsverarbeitungsvertrag mit einem KI-Anbieter ein oder beendet ihn (Nachweis nach Art. 28 DSGVO) |
| `immo_ai_catalog_codes` | Codes eines Katalogs (nur Tabellen auf _immo mit Spalte code) |
| `immo_ai_claim` | Holt die nächsten Aufträge für einen Arbeiter ab (FOR UPDATE SKIP LOCKED), prüft die Einwilligung erneut und liefert Prompt, Schema und Dokumente |
| `immo_ai_consent_accept` | Erteilt die Einwilligung mit dem gültigen Text des Geltungsbereichs; eine laufende gleiche Einwilligung wird nicht verdoppelt |
| `immo_ai_consent_get` | Liefert Einwilligungstext, laufende Einwilligungen und die Lage für einen Eigentümer und Geltungsbereich |
| `immo_ai_consent_ok` | Wahr, wenn Dokumente an den KI-Anbieter übermittelt werden dürfen (Schalter, Einwilligung, Vertrag) |
| `immo_ai_consent_revoke` | Widerruft eine Einwilligung mit sofortiger Wirkung; eingereihte Aufträge werden beim Abholen blockiert |
| `immo_ai_consent_status` | Lage der KI-Einwilligung: Schalter, Einwilligung, Auftragsverarbeitungsvertrag (bei externen Anbietern); missing nennt die fehlenden Voraussetzungen |
| `immo_ai_default_provider` | Standardanbieter der KI: der erste aktive Eintrag in ai_providers_immo nach Reihenfolge |
| `immo_ai_enqueue` | Reiht einen KI-Auftrag ein, nur mit Schalter, Dokumenttyp-Freigabe, Einwilligung und Auftragsverarbeitung (bei externem Anbieter); sonst Fehler und kein Auftrag |
| `immo_ai_extraction_ctx` | Lage einer Auslesung für die KI-Regeln: Anbieter, Geltungsbereich der Einwilligung, Eigentümer, Dokumenttyp, Stichtag |
| `immo_ai_finish` | Schließt einen Auftrag mit dem Ergebnis des Anbieters ab: speichert den Vorschlag, schreibt das Aufrufprotokoll ohne Klartext, plant Wiederholungen mit next_attempt_at |
| `immo_ai_job_fields` | Gültiges Feldschema eines Auftrags aus document_type_fields_immo oder form_fields_immo |
| `immo_ai_job_get` | Zustand eines KI-Auftrags mit zugehöriger Auslesung |
| `immo_ai_kind_scope` | Geltungsbereich der Einwilligung für eine Auftragsart der KI (Spalte consent_scope_code, sonst Standardzuordnung) |
| `immo_ai_normalize_value` | Prüft und vereinheitlicht einen Wert nach Datentyp des Feldes (Zahl, Datum, Wahrheitswert, Auswahl); liefert value, ok, reason |
| `immo_ai_prompt` | Baut den Prompt eines Auftrags aus den Feldzeilen (Daten): allgemeine Regeln, je Feld Bezeichnung, Typ, Hinweis, Einheit, Auswahlwerte |
| `immo_ai_proposal` | Legt eine Vorschlagsgruppe an oder findet sie (je Zieltabelle, Gruppe und Zeile eine Gruppe) |
| `immo_ai_requeue_stale` | Reiht hängende Aufträge (Arbeiter abgestürzt) wieder ein oder schließt sie nach zu vielen Versuchen als Fehler ab |
| `immo_ai_schema` | JSON-Schema der erwarteten Antwort eines Auftrags mit Schema-Hash |
| `immo_ai_store_result` | Speichert das Ergebnis eines KI-Auftrags als Vorschlag (Auslesung, Gruppen, Felder mit Zitat und Vertrauen), nie in Fachtabellen; Strukturfehler = IMMO_AI_RESPONSE_INVALID |
| `immo_alloc_cache` | Trigger: pflegt allocated_amount und settled_on der Sollstellung aus den nicht aufgehobenen Zuordnungen |
| `immo_ank_15pct` | Immo: anschaffungsnahe Herstellungskosten, 15-Prozent-Grenze innerhalb von drei Jahren nach Übergang (§ 6 Abs. 1 Nr. 1a EStG) |
| `immo_ank_watch_start` | Immo: startet die Überwachung der 15-Prozent-Grenze für anschaffungsnahe Herstellungskosten |
| `immo_anonymize_party` | Anonymisiert eine Person (Namen, Anschriften, Kontakte), lässt Beträge, Belege und Nummern unverändert und protokolliert den Vorgang |
| `immo_anonymize_party_links` | Anonymisiert personenbezogene Textspalten in Tabellen, die auf die Person verweisen (Mandate, Zahlungspartner, Zustellungen, Notizen); je Tabelle in einer Teiltransaktion, gesperrte Tabellen werden gemeldet |
| `immo_api` | Einziger Eintrittspunkt der PHP-Schicht: ruft eine in api_functions_immo freigegebene Fachfunktion (jsonb nach jsonb) auf und setzt die Benutzerkennung der Sitzung (oserp.employee_id) |
| `immo_api_account_statement` | Immo-API (getImmoAccountStatement): Mietkonto {contract_id, from?, to?, basis?} |
| `immo_api_acknowledge_legal_notice` | API-Aktion (jsonb nach jsonb, über immo_api): Bestätigt einen Hinweistext; prüft zuerst das Recht |
| `immo_api_add_immo_loan_event` | API-Aktion (addImmoLoanEvent): Darlehensereignis erfassen (z. B. Sondertilgung); prüft zuerst Recht und Geltungsbereich. |
| `immo_api_apply_immo_price_split` | API-Aktion (applyImmoPriceSplit): Kaufpreisaufteilung übernehmen; prüft zuerst Recht und Geltungsbereich. |
| `immo_api_apply_import` | API-Aktion (jsonb nach jsonb, über immo_api): Übernimmt einen Importlauf (Vorschau oder Ausführung); prüft zuerst das Recht |
| `immo_api_apply_rent_increase` | API-Aktion (applyRentIncrease): übernimmt die Mieterhöhung als neue Vertragsposition; prüft zuerst das Recht |
| `immo_api_apply_retention` | API-Aktion (jsonb nach jsonb, über immo_api): Wendet eine Aufbewahrungsregel an; prüft zuerst das Recht |
| `immo_api_apply_termination` | API-Aktion (applyTermination): Kündigung anwenden und Vertragsende setzen; prüft zuerst das Recht |
| `immo_api_apply_wizard` | API-Aktion (jsonb nach jsonb, über immo_api): Übernimmt einen Assistentenentwurf; prüft zuerst das Recht |
| `immo_api_book_deposit_transaction` | API-Aktion (bookDepositTransaction): Kautionsbuchung; prüft zuerst das Recht |
| `immo_api_boot` | Start der Oberfläche: Rechte, Einstellungen, kleine Kataloge, Verzeichnis und Zähler in einem Aufruf: {catalogs?, with_entities?, slim?} |
| `immo_api_calc_immo_prospect` | API-Aktion (calcImmoProspect): Ankaufsrechnung mit Szenarien (Rendite, Kapitaldienst, Gesamtkosten); prüft zuerst Recht und Geltungsbereich. |
| `immo_api_calc_modernization` | API-Aktion (calcModernization): Umlage einer Modernisierung auf eine Einheit; prüft zuerst das Recht |
| `immo_api_calculate_immo_tax_form` | API-Aktion (calculateImmoTaxForm): Steuerformular berechnen (optional speichern); prüft zuerst Recht und Geltungsbereich. |
| `immo_api_calculate_settlement` | API-Aktion (jsonb nach jsonb, über immo_api): Berechnet eine Abrechnung neu; prüft zuerst das Recht settlement.calculate |
| `immo_api_cancel_settlement` | API-Aktion (jsonb nach jsonb, über immo_api): Abrechnung stornieren; prüft zuerst Recht und Geltungsbereich |
| `immo_api_change_alloc_key` | API: Schlüsselwechsel (Recht meter.write) |
| `immo_api_change_group` | API: Haus in anderen Abrechnungskreis (Recht masterdata.write) |
| `immo_api_change_heat_pump` | API: Wärmepumpe nachträglich (Recht meter.write) |
| `immo_api_change_heating` | API: Heizungswechsel (Recht meter.write) |
| `immo_api_change_meter_swap` | API: Zählerwechsel zum Stichtag (Recht meter.write) |
| `immo_api_change_occupancy` | API: Belegungswechsel (Recht meter.write) |
| `immo_api_change_owner` | API: Eigentümerwechsel eines Hauses (Recht masterdata.write am Haus und am neuen Eigentümer) |
| `immo_api_change_submeter` | API: Unterzähler nachträglich (Recht meter.write) |
| `immo_api_change_tenant_connection` | API: mietereigener Anschluss (Recht meter.write) |
| `immo_api_change_unit_merge` | API: Einheiten zusammenlegen (Recht masterdata.write) |
| `immo_api_change_unit_split` | API: Einheit teilen (Recht masterdata.write) |
| `immo_api_change_unit_use` | API: Nutzungsänderung einer Einheit (Recht masterdata.write) |
| `immo_api_charge_cancel` | Immo-API (cancelImmoCharge): Sollstellung stornieren {charge_id, reason} |
| `immo_api_charge_write_off` | Immo-API (writeOffImmoCharge): Sollstellung ausbuchen {charge_id, amount?, reason, reason_code?, on?} |
| `immo_api_charges_generate` | Immo-API (generateImmoCharges): Sollstellungen erzeugen {period_from, period_to, owner_id?, building_id?, contract_id?, dry_run?, repair?, ignore_horizon?} |
| `immo_api_check` | Prüft Recht und Geltungsbereich für eine API-Aktion (global oder mit Objektbezug aus der Nutzlast) |
| `immo_api_check_contract` | API-Aktion (checkContract): Vertragsprüfung; prüft zuerst das Recht |
| `immo_api_check_entity` | Prüft Recht und Geltungsbereich für eine Entität (Rechtsprüfung über die API) |
| `immo_api_check_immo_acquisition_closing` | API-Aktion (checkImmoAcquisitionClosing): Abschlussprüfung des Erwerbs; prüft zuerst Recht und Geltungsbereich. |
| `immo_api_check_rent_increase` | API-Aktion (checkRentIncrease): Rechtsprüfung einer Mieterhöhung; prüft zuerst das Recht |
| `immo_api_check_tariff` | API-Aktion (checkTariff): Tarifcheck {contract_id, on?, persist?, segment_code?, quantity?, unit?, ht_share?} mit Urteil, Ersparnis, Warnstufen und Portal-Links; prüft zuerst Recht und Geltungsbereich |
| `immo_api_close_period` | API-Aktion (jsonb nach jsonb, über immo_api): Schreibt einen Zeitraum fest oder zeigt die Vorschau {owner_id, period_from, period_to, period_kind_code?, dry_run?}; prüft zuerst das Recht |
| `immo_api_close_settlement` | API-Aktion (jsonb nach jsonb, über immo_api): Abrechnung abschließen; prüft zuerst Recht und Geltungsbereich |
| `immo_api_co2_claim_calculate` | API-Aktion (jsonb nach jsonb, über immo_api): Berechnet einen CO2-Erstattungsanspruch ohne zu speichern; prüft zuerst das Recht contract.read |
| `immo_api_co2_claim_decide` | API-Aktion (jsonb nach jsonb, über immo_api): Entscheidet über einen CO2-Erstattungsanspruch; prüft zuerst das Recht contract.write |
| `immo_api_co2_claim_save` | API-Aktion (jsonb nach jsonb, über immo_api): Speichert einen CO2-Erstattungsanspruch; prüft zuerst das Recht contract.write |
| `immo_api_co2_disclosure` | API-Aktion (jsonb nach jsonb, über immo_api): Liefert die Pflichtangaben der CO2-Aufteilung einer Mieterzeile; prüft zuerst das Recht settlement.read |
| `immo_api_compare_immo_financing` | API-Aktion (compareImmoFinancing): Finanzierungsangebote vergleichen; prüft zuerst Recht und Geltungsbereich. |
| `immo_api_compare_immo_prospects` | API-Aktion (compareImmoProspects): Kandidaten nebeneinander vergleichen; prüft zuerst Recht und Geltungsbereich. |
| `immo_api_compare_settlements` | API-Aktion (jsonb nach jsonb, über immo_api): Vergleich zweier Abrechnungen oder Fassungen; prüft zuerst Recht und Geltungsbereich |
| `immo_api_compare_tariff` | API-Aktion (compareTariff): Angebot gegen laufenden Vertrag {contract_id, offer{prices[]...}, on?}; prüft zuerst Recht und Geltungsbereich |
| `immo_api_confirm_compliance_finding` | API-Aktion (jsonb nach jsonb, über immo_api): Bestätigt eine Abweichung eines Befunds; prüft zuerst das Recht |
| `immo_api_confirm_immo_capex_class` | API-Aktion (confirmImmoCapexClass): Einordnung bestätigen, Abschreibungsstrang anlegen; prüft zuerst Recht und Geltungsbereich. |
| `immo_api_confirm_immo_loan_installment` | API-Aktion (confirmImmoLoanInstallment): Rate bestätigen und buchen; prüft zuerst Recht und Geltungsbereich. |
| `immo_api_confirm_reading_proposal` | API: bestätigt einen Vorschlagswert und erzeugt die Ablesung (Recht reading.confirm) |
| `immo_api_convert_immo_prospect` | API-Aktion (convertImmoProspect): Kandidaten in den Bestand überführen (legt Erwerb an); prüft zuerst Recht und Geltungsbereich. |
| `immo_api_cost_item_from_ap` | API-Aktion (jsonb nach jsonb, über immo_api): Kostenposition aus einer Eingangsrechnung übernehmen; prüft zuerst Recht und Geltungsbereich |
| `immo_api_cost_item_from_proposal` | API-Aktion (jsonb nach jsonb, über immo_api): Kostenposition aus einem Belegvorschlag übernehmen; prüft zuerst Recht und Geltungsbereich |
| `immo_api_create_demo_data` | API-Aktion (jsonb nach jsonb, über immo_api): Legt Beispieldaten an; prüft zuerst das Recht |
| `immo_api_create_erasure_request` | API-Aktion (jsonb nach jsonb, über immo_api): Legt eine Betroffenenanfrage an; prüft zuerst das Recht |
| `immo_api_create_reading_proposal` | API: legt einen Fotovorschlag mit erkannten Werten an (noch keine Ablesung) |
| `immo_api_create_reading_round` | API: legt einen Ablese-Rundgang für Haus oder Abrechnungskreis zu einem Stichtag an |
| `immo_api_create_rent_increase` | API-Aktion (createRentIncrease): legt eine Mieterhöhung als Entwurf an; prüft zuerst das Recht |
| `immo_api_create_settlement` | API-Aktion (jsonb nach jsonb, über immo_api): Abrechnung für einen Kreis und Zeitraum anlegen; prüft zuerst Recht und Geltungsbereich |
| `immo_api_create_settlement_year` | API-Aktion (jsonb nach jsonb, über immo_api): Jahreslauf: Abrechnungen für alle Kreise eines Eigentümers anlegen; prüft zuerst Recht und Geltungsbereich |
| `immo_api_delete_cost_item` | API-Aktion (jsonb nach jsonb, über immo_api): Kostenposition löschen; prüft zuerst Recht und Geltungsbereich |
| `immo_api_delete_user_scope` | API-Aktion (jsonb nach jsonb, über immo_api): Entfernt eine Benutzerzuordnung; prüft zuerst das Recht |
| `immo_api_deposit_check` | Immo-API: Kautionsprüfer {owner_id, on?} |
| `immo_api_distribute_immo_capex` | API-Aktion (distributeImmoCapex): Verteilung nach § 82b EStDV; prüft zuerst Recht und Geltungsbereich. |
| `immo_api_document_file` | Dokumentdatei zum Ausliefern: {document_id, access?}; prüft Recht und Eigentümer-Geltungsbereich, protokolliert den Zugriff und liefert Ablagepfad, Prüfsumme, Namen und Typ für die PHP-Weiche |
| `immo_api_dunning_cancel` | Immo-API (cancelImmoDunning): Mahnung zurückziehen {dunning_id, reason} |
| `immo_api_dunning_create` | Immo-API (createImmoDunning): Mahnung anlegen {contract_id, level_code, on?, fee?, charge_ids?, pay_days?} |
| `immo_api_dunning_proposals` | Immo-API (getImmoDunningProposals): Mahnvorschläge {owner_id?, contract_id?, on?, min_open?} |
| `immo_api_dunning_settle` | Immo-API (settleImmoDunning): Mahnung als versendet oder erledigt markieren {dunning_id, status_code?} |
| `immo_api_entity_change_from` | Zum Stichtag ändern: {entity, id, effective_on, values, version?} |
| `immo_api_entity_delete` | Löschen: {entity, id} |
| `immo_api_entity_get` | Ein Datensatz: {entity, id}; id ist die Zahl oder der Text des Schlüssels, bei zusammengesetztem Schlüssel ein Objekt |
| `immo_api_entity_list` | Liste: {entity, filter?, search?, sort?, limit?, offset?, on_date?, columns?} |
| `immo_api_entity_lookup` | Auswahl für Verweisfelder: {entity, search?, limit?, ids?, include_inactive?} |
| `immo_api_entity_save` | Anlegen (ohne id) oder Ändern (mit id): {entity, id?, values, version?} |
| `immo_api_excuse_settlement_deadline` | API-Aktion (jsonb nach jsonb, über immo_api): Verspätung als nicht zu vertreten bestätigen; prüft zuerst Recht und Geltungsbereich |
| `immo_api_execute_erasure` | API-Aktion (jsonb nach jsonb, über immo_api): Führt eine Betroffenenanfrage aus; prüft zuerst das Recht |
| `immo_api_export_person_data` | API-Aktion (jsonb nach jsonb, über immo_api): Liefert den Auskunftsexport einer Person; prüft zuerst das Recht |
| `immo_api_finalize_settlement` | API-Aktion (jsonb nach jsonb, über immo_api): Abrechnung festschreiben (Tor, Momentaufnahme, Sollstellung, Fristen); prüft zuerst Recht und Geltungsbereich |
| `immo_api_forecast_settlement` | API-Aktion (jsonb nach jsonb, über immo_api): Vorschau der Abrechnung mitten im Jahr; mit save wird sie gespeichert; prüft zuerst Recht und Geltungsbereich |
| `immo_api_get_audit_log` | API-Aktion (jsonb nach jsonb, über immo_api): Liest das Änderungsprotokoll; prüft zuerst das Recht |
| `immo_api_get_comparative_rent` | API-Aktion (getComparativeRent): ortsübliche Vergleichsmiete einer Einheit; prüft zuerst das Recht |
| `immo_api_get_compliance_rules` | API-Aktion (jsonb nach jsonb, über immo_api): Listet die Prüfregeln; prüft zuerst das Recht |
| `immo_api_get_compliance_status` | API-Aktion (jsonb nach jsonb, über immo_api): Liefert den Prüfstand eines Vorgangs; prüft zuerst das Recht |
| `immo_api_get_cost_overview` | API-Aktion (jsonb nach jsonb, über immo_api): Kostenübersicht je Kreis mit Vorjahresvergleich, Ausreißern und fehlenden Kostenarten; prüft zuerst Recht und Geltungsbereich |
| `immo_api_get_deposit_status` | Immo API: Stand der Kaution eines Vertrags |
| `immo_api_get_erasure_plan` | API-Aktion (jsonb nach jsonb, über immo_api): Liefert den Plan einer Löschanfrage; prüft zuerst das Recht |
| `immo_api_get_immo_acquisition` | API-Aktion (getImmoAcquisition): Erwerb mit Gegenständen, Kosten, Anschaffungskosten und Fristen; prüft zuerst Recht und Geltungsbereich. |
| `immo_api_get_immo_acquisition_proration` | API-Aktion (getImmoAcquisitionProration): Abgrenzung von Lasten und Nutzungen zum Übergang; prüft zuerst Recht und Geltungsbereich. |
| `immo_api_get_immo_acquisitions` | API-Aktion (getImmoAcquisitions): Erwerbsvorgänge mit Spekulationsfrist; prüft zuerst Recht und Geltungsbereich. |
| `immo_api_get_immo_capex` | API-Aktion (getImmoCapex): Investitionen mit 15-Prozent-Stand; prüft zuerst Recht und Geltungsbereich. |
| `immo_api_get_immo_depreciation` | API-Aktion (getImmoDepreciation): Abschreibung eines Jahres; prüft zuerst Recht und Geltungsbereich. |
| `immo_api_get_immo_finance_dashboard` | API-Aktion (getImmoFinanceDashboard): Kacheln zur Finanzierung; prüft zuerst Recht und Geltungsbereich. |
| `immo_api_get_immo_kpis` | API-Aktion (getImmoKpis): Kennzahlen (Rendite, LTV, DSCR); prüft zuerst Recht und Geltungsbereich. |
| `immo_api_get_immo_land_register` | API-Aktion (getImmoLandRegister): Grundbuchblätter mit Eintragungen und Darlehensverknüpfung; prüft zuerst Recht und Geltungsbereich. |
| `immo_api_get_immo_loan` | API-Aktion (getImmoLoan): Darlehen mit Phasen, Auszahlungen, Ereignissen, Sicherheiten und Kennzahlen; prüft zuerst Recht und Geltungsbereich. |
| `immo_api_get_immo_loan489` | API-Aktion (getImmoLoan489): Kündigung nach § 489 BGB in beiden Lesarten; prüft zuerst Recht und Geltungsbereich. |
| `immo_api_get_immo_loan_balance` | API-Aktion (getImmoLoanBalance): Restschuld zum Stichtag (Plan und Ist); prüft zuerst Recht und Geltungsbereich. |
| `immo_api_get_immo_loan_fix_radar` | API-Aktion (getImmoLoanFixRadar): Zinsbindungsenden mit Restschuld und Vorlauf; prüft zuerst Recht und Geltungsbereich. |
| `immo_api_get_immo_loan_interest_year` | API-Aktion (getImmoLoanInterestYear): Zinsen eines Jahres für die Steuer; prüft zuerst Recht und Geltungsbereich. |
| `immo_api_get_immo_loan_refinance_compare` | API-Aktion (getImmoLoanRefinanceCompare): Anschlussfinanzierung gegen Vorfälligkeit vergleichen (unverbindliche Schätzung); prüft zuerst Recht und Geltungsbereich. |
| `immo_api_get_immo_loan_schedule` | API-Aktion (getImmoLoanSchedule): Tilgungsplan; prüft zuerst Recht und Geltungsbereich. |
| `immo_api_get_immo_loan_special_window` | API-Aktion (getImmoLoanSpecialWindow): Sondertilgungsfenster und Restrecht; prüft zuerst Recht und Geltungsbereich. |
| `immo_api_get_immo_loans` | API-Aktion (getImmoLoans): Darlehensübersicht mit Restschuld, Zinsbindung und Ampel; prüft zuerst Recht und Geltungsbereich. |
| `immo_api_get_immo_market_rates` | API-Aktion (getImmoMarketRates): Marktzinsreihe; prüft zuerst Recht und Geltungsbereich. |
| `immo_api_get_immo_own_use_rent_check` | API-Aktion (getImmoOwnUseRentCheck): Prüfung verbilligte Überlassung; prüft zuerst Recht und Geltungsbereich. |
| `immo_api_get_immo_property_tax` | API-Aktion (getImmoPropertyTax): Grundsteuerbescheide mit Raten; prüft zuerst Recht und Geltungsbereich. |
| `immo_api_get_immo_prospect_costs` | API-Aktion (getImmoProspectCosts): Kaufnebenkosten eines Kandidaten; prüft zuerst Recht und Geltungsbereich. |
| `immo_api_get_immo_prospect_risk_report` | API-Aktion (getImmoProspectRiskReport): Risikobericht aus der Prüfliste; prüft zuerst Recht und Geltungsbereich. |
| `immo_api_get_immo_prospects` | API-Aktion (getImmoProspects): Ankaufskandidaten auflisten; prüft zuerst Recht und Geltungsbereich. |
| `immo_api_get_immo_settings` | API-Aktion (jsonb nach jsonb, über immo_api): Listet die Einstellungen; prüft zuerst das Recht |
| `immo_api_get_immo_speculation_check` | API-Aktion (getImmoSpeculationCheck): Spekulationsfrist prüfen; prüft zuerst Recht und Geltungsbereich. |
| `immo_api_get_immo_tax_annex_v` | API-Aktion (getImmoTaxAnnexV): Zuarbeit für die Anlage V; prüft zuerst Recht und Geltungsbereich. |
| `immo_api_get_immo_valuations` | API-Aktion (getImmoValuations): Bewertungen; prüft zuerst Recht und Geltungsbereich. |
| `immo_api_get_import_batch` | API-Aktion (jsonb nach jsonb, über immo_api): Liefert einen Importlauf mit Zeilen; prüft zuerst das Recht |
| `immo_api_get_import_kinds` | API-Aktion (jsonb nach jsonb, über immo_api): Listet die Zielarten des Imports; prüft zuerst das Recht |
| `immo_api_get_import_mappings` | API-Aktion (jsonb nach jsonb, über immo_api): Listet Spaltenzuordnungen; prüft zuerst das Recht |
| `immo_api_get_index_rent` | API-Aktion (getIndexRent): Indexmiete einer Klausel; prüft zuerst das Recht |
| `immo_api_get_lease` | API-Aktion (getLease): der ganze Vertrag in einer Nutzlast; prüft zuerst das Recht |
| `immo_api_get_lease_reminders` | API-Aktion (getLeaseReminders): Erinnerungen der Verträge; prüft zuerst das Recht |
| `immo_api_get_legal_notices` | API-Aktion (jsonb nach jsonb, über immo_api): Liefert die gültigen Hinweistexte; prüft zuerst das Recht |
| `immo_api_get_legal_param` | API-Aktion (jsonb nach jsonb, über immo_api): Liefert einen Rechtsparameter zum Stichtag; prüft zuerst das Recht |
| `immo_api_get_legal_params` | API-Aktion (jsonb nach jsonb, über immo_api): Listet Rechtsparameter; prüft zuerst das Recht |
| `immo_api_get_legal_review_due` | API-Aktion (jsonb nach jsonb, über immo_api): Listet fällige Prüfungen von Rechtsparametern; prüft zuerst das Recht |
| `immo_api_get_meter_tree` | API: Messstellenbaum mit Verbrauch und Rest je Knoten |
| `immo_api_get_my_permissions` | API-Aktion (jsonb nach jsonb, über immo_api): Liefert die Rechte des Benutzers; prüft zuerst das Recht |
| `immo_api_get_notice_date` | API-Aktion (getNoticeDate): Kündigungstermin, frühestes Ende und spätester Zugang; prüft zuerst das Recht |
| `immo_api_get_number_ranges` | API-Aktion (jsonb nach jsonb, über immo_api): Listet Nummernkreise; prüft zuerst das Recht |
| `immo_api_get_platform_selfcheck` | API-Aktion (jsonb nach jsonb, über immo_api): Liefert die Selbstprüfung der Plattform; prüft zuerst das Recht |
| `immo_api_get_point_consumption` | API: Verbrauch einer Messstelle im Zeitraum (inklusive virtueller Messstellen) |
| `immo_api_get_prepayment_proposal` | API-Aktion (jsonb nach jsonb, über immo_api): Vorschlag neue Vorauszahlung nach § 560 Abs. 4 BGB; mit apply wird er auf die Mieterzeilen geschrieben; prüft zuerst Recht und Geltungsbereich |
| `immo_api_get_reading_cumulative` | API: fortlaufender Zählerstand eines Registers zu einem Datum (Wechsel, Überlauf, Einheit, Schätzung) |
| `immo_api_get_reading_round` | API: liest einen Ablese-Rundgang mit Fortschritt und offenen Messstellen |
| `immo_api_get_rent_at` | API-Aktion (getRentAt): Miete zum Stichtag; prüft zuerst das Recht |
| `immo_api_get_rent_history` | API-Aktion (getRentHistory): Mietverlauf; prüft zuerst das Recht |
| `immo_api_get_rent_increase_options` | API-Aktion (getRentIncreaseOptions): Möglichkeiten und Sperren einer Erhöhung nach § 558 BGB; prüft zuerst das Recht |
| `immo_api_get_rent_potential` | API-Aktion (getRentPotential): Mietpotenzial je Einheit; prüft zuerst das Recht |
| `immo_api_get_retention_due` | API-Aktion (jsonb nach jsonb, über immo_api): Listet abgelaufene Aufbewahrungsfristen; prüft zuerst das Recht |
| `immo_api_get_roles` | API-Aktion (jsonb nach jsonb, über immo_api): Listet Rollen und Rechte; prüft zuerst das Recht |
| `immo_api_get_settlement` | API-Aktion (jsonb nach jsonb, über immo_api): Abrechnung mit Kopf, Summen und Mieterzeilen lesen; prüft zuerst Recht und Geltungsbereich |
| `immo_api_get_settlement_cockpit` | API-Aktion (jsonb nach jsonb, über immo_api): Übersicht je Eigentümer und Jahr mit Status und Fristampel; prüft zuerst Recht und Geltungsbereich |
| `immo_api_get_settlement_deadlines` | API-Aktion (jsonb nach jsonb, über immo_api): Fristampel je Mieter (Abrechnungsfrist, Zugang, Einwendung, Verjährung); prüft zuerst Recht und Geltungsbereich |
| `immo_api_get_settlement_evidence` | API-Aktion (jsonb nach jsonb, über immo_api): Belegeinsicht je Kostenart mit Schwärzungskennzeichen; prüft zuerst Recht und Geltungsbereich |
| `immo_api_get_settlement_form_check` | API-Aktion (jsonb nach jsonb, über immo_api): Formprüfung der Mieterabrechnung; prüft zuerst Recht und Geltungsbereich |
| `immo_api_get_settlement_precheck` | API-Aktion (jsonb nach jsonb, über immo_api): Vollständigkeitsprüfung vor der Berechnung; prüft zuerst Recht und Geltungsbereich |
| `immo_api_get_settlement_sheet` | API-Aktion (jsonb nach jsonb, über immo_api): Mieterblatt mit allen Pflichtbestandteilen für den Ausdruck; prüft zuerst Recht und Geltungsbereich |
| `immo_api_get_setup_templates` | API-Aktion (jsonb nach jsonb, über immo_api): Listet Assistentenvorlagen; prüft zuerst das Recht |
| `immo_api_get_supply_contract` | API-Aktion (getSupplyContract): ein Liefervertrag {contract_id, on?} mit Messstellen, Preisständen, Kündigungsfenster; prüft zuerst Recht und Geltungsbereich |
| `immo_api_get_supply_contracts` | API-Aktion (getSupplyContracts): Lieferverträge einer Auswahl {owner_id?, building_id?, medium_code?, include_ended?}; prüft zuerst das Recht |
| `immo_api_get_tariff_overview` | API-Aktion (getTariffOverview): alle laufenden Lieferverträge {owner_id?, building_id?, medium_code?, on?} mit Ampel, Einsparung und Kündigungstermin |
| `immo_api_get_user_scopes` | API-Aktion (jsonb nach jsonb, über immo_api): Listet Benutzerzuordnungen; prüft zuerst das Recht |
| `immo_api_get_wizard` | API-Aktion (jsonb nach jsonb, über immo_api): Liefert einen Assistentenentwurf; prüft zuerst das Recht |
| `immo_api_immo_ai_agreement_save` | API-Aktion immoAiAgreementSave: trägt den Auftragsverarbeitungsvertrag ein; prüft zuerst das Recht |
| `immo_api_immo_ai_claim` | API-Aktion immoAiClaim: Arbeiter holt KI-Aufträge ab; prüft zuerst das Recht |
| `immo_api_immo_ai_consent_accept` | API-Aktion immoAiConsentAccept: erteilt die Einwilligung; prüft zuerst das Recht |
| `immo_api_immo_ai_consent_get` | API-Aktion immoAiConsentGet: Einwilligungstext und Lage; prüft zuerst das Recht |
| `immo_api_immo_ai_consent_revoke` | API-Aktion immoAiConsentRevoke: widerruft die Einwilligung; prüft zuerst das Recht |
| `immo_api_immo_ai_enqueue` | API-Aktion immoAiEnqueue: reiht einen KI-Auftrag ein, nur mit Einwilligung, Vertrag, Schalter und erlaubtem Dokumenttyp; prüft zuerst das Recht |
| `immo_api_immo_ai_extraction_apply` | API-Aktion immoAiExtractionApply: übernimmt bestätigte Felder mit Herkunftsnachweis; prüft zuerst das Recht |
| `immo_api_immo_ai_extraction_get` | API-Aktion immoAiExtractionGet: Auslesung mit Feldern für den Bestätigungsschirm; prüft zuerst das Recht |
| `immo_api_immo_ai_finish` | API-Aktion immoAiFinish: Arbeiter gibt das Ergebnis eines KI-Auftrags zurück; prüft zuerst das Recht |
| `immo_api_immo_ai_job_get` | API-Aktion immoAiJobGet: Zustand eines KI-Auftrags; prüft zuerst das Recht |
| `immo_api_immo_applicant_save` | API-Aktion (immoApplicantSave): Bewerber speichern; prüft zuerst Recht und Geltungsbereich. |
| `immo_api_immo_applicant_status` | API-Aktion (immoApplicantStatus): Bewerberstatus setzen, Löschfrist ableiten; prüft zuerst Recht und Geltungsbereich. |
| `immo_api_immo_applicants_purge` | API-Aktion (immoApplicantsPurge): Bewerberdaten nach Ablauf der Löschfrist anonymisieren (DSGVO); prüft zuerst Recht und Geltungsbereich. |
| `immo_api_immo_asset_change` | API-Aktion (immoAssetChange): Änderung einer Anlage zum Stichtag; prüft zuerst Recht und Geltungsbereich. |
| `immo_api_immo_asset_list` | API-Aktion (immoAssetList): Anlagenbaum mit Versorgung und Pflichten; prüft zuerst Recht und Geltungsbereich. |
| `immo_api_immo_asset_save` | API-Aktion (immoAssetSave): Anlage mit Energieträgern und versorgten Einheiten speichern; prüft zuerst Recht und Geltungsbereich. |
| `immo_api_immo_claim_save` | API-Aktion (immoClaimSave): Schaden oder Forderung speichern; prüft zuerst Recht und Geltungsbereich. |
| `immo_api_immo_clarifications_answer` | API-Aktion immoClarificationsAnswer: beantwortet einen Klärungspunkt und führt die Folgeaktion aus; prüft zuerst das Recht |
| `immo_api_immo_clarifications_create` | API-Aktion immoClarificationsCreate: legt einen Klärungspunkt an; prüft zuerst das Recht |
| `immo_api_immo_clarifications_dismiss` | API-Aktion immoClarificationsDismiss: verwirft einen Klärungspunkt mit Begründung; prüft zuerst das Recht |
| `immo_api_immo_clarifications_list` | API-Aktion immoClarificationsList: offene Klärungspunkte; prüft zuerst das Recht |
| `immo_api_immo_clarifications_snooze` | API-Aktion immoClarificationsSnooze: stellt einen Klärungspunkt zurück; prüft zuerst das Recht |
| `immo_api_immo_climate_factors_import` | API-Aktion (immoClimateFactorsImport): Klimafaktoren importieren; prüft zuerst Recht und Geltungsbereich. |
| `immo_api_immo_communication_batch` | API-Aktion immoCommunicationBatch: legt einen Serienbrief an oder versendet eine Sammlung; prüft zuerst das Recht |
| `immo_api_immo_communication_draft` | API-Aktion immoCommunicationDraft: legt ein Schreiben oder einen Serienbrief als Entwurf an; prüft zuerst das Recht |
| `immo_api_immo_communication_get` | API-Aktion immoCommunicationGet: ein Schreiben mit Versand; prüft zuerst das Recht |
| `immo_api_immo_communication_list` | API-Aktion immoCommunicationList: Schriftverkehrsakte einer Sache; prüft zuerst das Recht |
| `immo_api_immo_communication_receive` | API-Aktion immoCommunicationReceive: erfasst ein eingehendes Schreiben; prüft zuerst das Recht |
| `immo_api_immo_communication_send` | API-Aktion immoCommunicationSend: versendet ein Schreiben nach Rechtsprüfung; prüft zuerst das Recht |
| `immo_api_immo_communication_update` | API-Aktion immoCommunicationUpdate: ändert einen Entwurf; prüft zuerst das Recht |
| `immo_api_immo_deadlines_create_task` | API-Aktion immoDeadlinesCreateTask: legt zur Frist einen Kalendereintrag an; prüft zuerst das Recht |
| `immo_api_immo_deadlines_done` | API-Aktion immoDeadlinesDone: erledigt eine Frist; prüft zuerst das Recht |
| `immo_api_immo_deadlines_save` | API-Aktion immoDeadlinesSave: legt eine Frist an (auch aus einer Fristregel); prüft zuerst das Recht |
| `immo_api_immo_defect_board` | API-Aktion (immoDefectBoard): Mängel nach Zustand; prüft zuerst Recht und Geltungsbereich. |
| `immo_api_immo_defect_save` | API-Aktion (immoDefectSave): Mangel melden oder ändern; prüft zuerst Recht und Geltungsbereich. |
| `immo_api_immo_dispatch_receipt` | API-Aktion immoDispatchReceipt: berechnet den Zugang aus dem Nachweis; prüft zuerst das Recht |
| `immo_api_immo_dispatch_status` | API-Aktion immoDispatchStatus: liefert oder meldet den Stand eines Versands; prüft zuerst das Recht |
| `immo_api_immo_documents_checklist` | API-Aktion immoDocumentsChecklist: Pflichtdokumente einer Ebene; prüft zuerst das Recht |
| `immo_api_immo_documents_delete` | API-Aktion immoDocumentsDelete: löscht ein Dokument weich, sofern keine Frist oder Sperre besteht; prüft zuerst das Recht |
| `immo_api_immo_documents_get` | API-Aktion immoDocumentsGet: ein Dokument mit Verknüpfungen und Auszügen; prüft zuerst das Recht |
| `immo_api_immo_documents_link` | API-Aktion immoDocumentsLink: hängt ein Dokument an eine Sache; prüft zuerst das Recht |
| `immo_api_immo_documents_list` | API-Aktion immoDocumentsList: Dokumente einer Sache; prüft zuerst das Recht |
| `immo_api_immo_documents_search` | API-Aktion immoDocumentsSearch: Volltextsuche; prüft zuerst das Recht |
| `immo_api_immo_documents_unlink` | API-Aktion immoDocumentsUnlink: löst eine Verknüpfung; prüft zuerst das Recht |
| `immo_api_immo_documents_upload` | API-Aktion immoDocumentsUpload: legt ein Dokument mit Prüfwert und Dublettenprüfung ab; prüft zuerst das Recht |
| `immo_api_immo_einvoice_propose` | API-Aktion immoEinvoicePropose: übersetzt strukturierte Rechnungsdaten in einen Vorschlag (Kostenbeleg, Preisstand, Ablesungen); prüft zuerst das Recht |
| `immo_api_immo_energy_certificate_save` | API-Aktion (immoEnergyCertificateSave): Energieausweis speichern; prüft zuerst Recht und Geltungsbereich. |
| `immo_api_immo_energy_certificate_status` | API-Aktion (immoEnergyCertificateStatus): Ausweisstatus des Hauses; prüft zuerst Recht und Geltungsbereich. |
| `immo_api_immo_energy_estimate` | API-Aktion (immoEnergyEstimate): inoffizieller Verbrauchskennwert (kein Energieausweis); prüft zuerst Recht und Geltungsbereich. |
| `immo_api_immo_features_get` | API-Aktion (immoFeaturesGet): Merkmale eines Objekts; prüft zuerst Recht und Geltungsbereich. |
| `immo_api_immo_features_save` | API-Aktion (immoFeaturesSave): Merkmale speichern (schließt Vorwerte); prüft zuerst Recht und Geltungsbereich. |
| `immo_api_immo_forms_prefill` | API-Aktion immoFormsPrefill: Vorbefüllung eines Formulars aus Bestand und Auszügen; prüft zuerst das Recht |
| `immo_api_immo_handover_create` | API-Aktion (immoHandoverCreate): Übergabeprotokoll in einer Transaktion; prüft zuerst Recht und Geltungsbereich. |
| `immo_api_immo_handover_get` | API-Aktion (immoHandoverGet): Übergabeprotokoll lesen; prüft zuerst Recht und Geltungsbereich. |
| `immo_api_immo_insurance_deadlines` | API-Aktion (immoInsuranceDeadlines): Versicherungsfristen; prüft zuerst Recht und Geltungsbereich. |
| `immo_api_immo_insurance_save` | API-Aktion (immoInsuranceSave): Versicherung mit Police, Bausteinen und Prämie speichern; prüft zuerst Recht und Geltungsbereich. |
| `immo_api_immo_key_issue` | API-Aktion (immoKeyIssue): Schlüssel ausgeben; prüft zuerst Recht und Geltungsbereich. |
| `immo_api_immo_key_return` | API-Aktion (immoKeyReturn): Schlüssel zurücknehmen; prüft zuerst Recht und Geltungsbereich. |
| `immo_api_immo_key_save` | API-Aktion (immoKeySave): Schlüssel speichern; prüft zuerst Recht und Geltungsbereich. |
| `immo_api_immo_listing_energy_disclosure` | API-Aktion (immoListingEnergyDisclosure): Pflichtangaben im Inserat prüfen (§ 87 GEG); prüft zuerst Recht und Geltungsbereich. |
| `immo_api_immo_listing_publish` | API-Aktion (immoListingPublish): Inserat veröffentlichen (Prüfung der Energieangaben); prüft zuerst Recht und Geltungsbereich. |
| `immo_api_immo_listing_save` | API-Aktion (immoListingSave): Inserat speichern; prüft zuerst Recht und Geltungsbereich. |
| `immo_api_immo_notes_list` | API-Aktion immoNotesList: Notizen einer Sache; prüft zuerst das Recht |
| `immo_api_immo_notes_save` | API-Aktion immoNotesSave: legt eine Notiz an oder ändert sie; prüft zuerst das Recht |
| `immo_api_immo_obligation_record` | API-Aktion (immoObligationRecord): Erledigung einer Pflicht eintragen; prüft zuerst Recht und Geltungsbereich. |
| `immo_api_immo_obligation_save` | API-Aktion (immoObligationSave): Pflicht anlegen oder ändern; prüft zuerst Recht und Geltungsbereich. |
| `immo_api_immo_obligation_types` | API-Aktion (immoObligationTypes): Katalog der Pflichtarten mit Rechtsstand; prüft zuerst Recht und Geltungsbereich. |
| `immo_api_immo_obligations_due` | API-Aktion (immoObligationsDue): Pflichtenkalender; prüft zuerst Recht und Geltungsbereich. |
| `immo_api_immo_party_channel_save` | API-Aktion immoPartyChannelSave: Kanalvorgabe und Einwilligung einer Person; prüft zuerst das Recht |
| `immo_api_immo_permit_checklist` | API-Aktion (immoPermitChecklist): Checkliste der Folgen eines Vorgangs; prüft zuerst Recht und Geltungsbereich. |
| `immo_api_immo_permit_save` | API-Aktion (immoPermitSave): Bauakte-Vorgang speichern; prüft zuerst Recht und Geltungsbereich. |
| `immo_api_immo_quote_accept` | API-Aktion (immoQuoteAccept): Angebot annehmen; prüft zuerst Recht und Geltungsbereich. |
| `immo_api_immo_quote_save` | API-Aktion (immoQuoteSave): Angebot speichern, Rang und Abstand zum Budget; prüft zuerst Recht und Geltungsbereich. |
| `immo_api_immo_recommendations60` | API-Aktion (immoRecommendations60): Empfehlungen des Gebäudebetriebs (nur lesend); prüft zuerst Recht und Geltungsbereich. |
| `immo_api_immo_recommendations_decide` | API-Aktion immoRecommendationsDecide: entscheidet eine Empfehlung; prüft zuerst das Recht |
| `immo_api_immo_recommendations_list` | API-Aktion immoRecommendationsList: Empfehlungen; prüft zuerst das Recht |
| `immo_api_immo_recommendations_refresh` | API-Aktion immoRecommendationsRefresh: wertet die Empfehlungsregeln aus; prüft zuerst das Recht |
| `immo_api_immo_reminders_dismiss` | API-Aktion immoRemindersDismiss: blendet eine Erinnerung aus oder erledigt sie; prüft zuerst das Recht |
| `immo_api_immo_reminders_list` | API-Aktion immoRemindersList: Erinnerungen aller Quellen und Heute zu tun; prüft zuerst das Recht |
| `immo_api_immo_reminders_snooze` | API-Aktion immoRemindersSnooze: stellt eine Erinnerung zurück; prüft zuerst das Recht |
| `immo_api_immo_settlement_evidence` | API-Aktion immoSettlementEvidence: Belegpaket einer Abrechnung; prüft zuerst das Recht |
| `immo_api_immo_templates_list` | API-Aktion immoTemplatesList: gültige Vorlagen; prüft zuerst das Recht |
| `immo_api_immo_templates_preview` | API-Aktion immoTemplatesPreview: Vorschau einer Vorlage mit nicht aufgelösten Platzhaltern; prüft zuerst das Recht |
| `immo_api_immo_templates_review` | API-Aktion immoTemplatesReview: vermerkt die rechtliche Prüfung einer Vorlage; prüft zuerst das Recht |
| `immo_api_immo_templates_save` | API-Aktion immoTemplatesSave: speichert eine Vorlage als neue Fassung; prüft zuerst das Recht |
| `immo_api_immo_viewing_save` | API-Aktion (immoViewingSave): Besichtigung speichern; prüft zuerst Recht und Geltungsbereich. |
| `immo_api_immo_warranty_deadlines` | API-Aktion (immoWarrantyDeadlines): Gewährleistungsfristen; prüft zuerst Recht und Geltungsbereich. |
| `immo_api_immo_warranty_notify_defect` | API-Aktion (immoWarrantyNotifyDefect): Mangel rügen; prüft zuerst Recht und Geltungsbereich. |
| `immo_api_immo_work_order_save` | API-Aktion (immoWorkOrderSave): Auftrag speichern; prüft zuerst Recht und Geltungsbereich. |
| `immo_api_import_scope` | Liefert Eigentümer und Haus eines Importlaufs für die Rechteprüfung |
| `immo_api_init_immo_prospect_dd` | API-Aktion (initImmoProspectDd): Prüfliste (Due Diligence) anlegen; prüft zuerst Recht und Geltungsbereich. |
| `immo_api_ledger_settings_get` | Immo-API (getImmoLedgerSettings): Buchungseinstellungen und Bankkonten des Eigentümers {owner_id, on?} |
| `immo_api_ledger_settings_save` | Immo-API: Buchungseinstellungen des Eigentümers speichern {owner_id, ...} |
| `immo_api_liquidity` | Immo-API: Liquiditätsvorschau {owner_id, months?, from?, opening?} |
| `immo_api_load_import_rows` | API-Aktion (jsonb nach jsonb, über immo_api): Lädt Zeilen in einen Importlauf; prüft zuerst das Recht |
| `immo_api_lock_immo_depreciation_year` | API-Aktion (lockImmoDepreciationYear): Abschreibungsjahr festschreiben; prüft zuerst Recht und Geltungsbereich. |
| `immo_api_management_fee` | Immo-API: Verwalterhonorar berechnen {contract_id, from, to} |
| `immo_api_manual_charge_save` | Immo-API (saveImmoManualCharge): manuelle Sollstellung {contract_id, charge_kind_code, period_from, period_to, due_date?, gross_amount, tax_rate?, note?} |
| `immo_api_match_immo_loan_payment` | API-Aktion (matchImmoLoanPayment): Bankzahlung auf Zins, Tilgung und Sondertilgung aufteilen (Vorschlag); prüft zuerst Recht und Geltungsbereich. |
| `immo_api_meta_entities` | Verzeichnis aller bedienbaren Entitäten: {only_allowed?, slim?, known_version?} |
| `immo_api_meta_entity` | Feldbeschreibung einer Entität: {entity, known_version?}; stabil, mit Versionskennung (Optionen der Kataloge getrennt und immer frisch) |
| `immo_api_new_settlement_version` | API-Aktion (jsonb nach jsonb, über immo_api): Neue Fassung einer festgeschriebenen Abrechnung mit Begründung; prüft zuerst Recht und Geltungsbereich |
| `immo_api_open_items` | Immo-API (getImmoOpenItems): offene Posten {owner_id?, contract_id?, building_id?, stichtag?, min_days?} |
| `immo_api_owner_statement_get` | Immo-API (getImmoOwnerStatement): Eigentümerabrechnung mit Zeilen {statement_id} oder {owner_id} (jüngste) |
| `immo_api_owner_statement_save` | Immo-API (saveImmoOwnerStatement): Eigentümerabrechnung berechnen {owner_id, period_from, period_to, contract_id?} oder Status setzen {statement_id, status_code} |
| `immo_api_p6_check` | Prüft Recht und Geltungsbereich anhand des Eigentümers einer Sache (Dokument, Schreiben, Versand, Klärungspunkt, Frist, Empfehlung, KI-Auftrag) |
| `immo_api_p6_check_documents` | Prüft Recht und Geltungsbereich für jedes Dokument einer Liste (Eigentümer aus dem Dokument, nicht aus der Nutzlast) |
| `immo_api_payment_assign` | Immo-API (assignImmoPaymentManually): manuelle Zuordnung {bank_transaction_id, contract_id, lines?, payer_role?, remainder?} |
| `immo_api_payment_book` | Immo-API (bookImmoPayment): bucht einen Umsatz {suggestion_id} oder {bank_transaction_id, contract_id, lines?, payer_role?, remainder?} oder Sammelzahlung {bank_transaction_id, parts} |
| `immo_api_payment_book_batch` | Immo-API (bookImmoPaymentsBatch): alle sicheren Vorschläge buchen {owner_id?, bank_account_id?, from?, to?, limit?, dry_run?} |
| `immo_api_payment_chargeback` | Immo-API: Rücklastschrift buchen {payment_id, bank_transaction_id, fee?, reason?} |
| `immo_api_payment_inbox` | Immo-API (getImmoPaymentInbox): Postfach Bank {owner_id?, bank_account_id?, from?, to?, limit?, refresh?} mit Vorschlägen je Umsatz |
| `immo_api_payment_plan_save` | Immo-API (savePaymentPlanImmo): Zahlungsplan anlegen {contract_id, kind_code, charge_ids, installments, first_due, ...}, prüfen {payment_plan_id} oder aufheben {payment_plan_id, cancel, reason} |
| `immo_api_payment_preview` | Immo-API (previewImmoPayment): Vorschau von Zuordnung und Hauptbuchbeinen {bank_transaction_id, contract_id, lines?, payer_role?} |
| `immo_api_payment_refresh` | Immo-API (refreshImmoPaymentSuggestions): berechnet Vorschläge neu {bank_transaction_id?, contract_id?} oder für alle offenen Umsätze |
| `immo_api_payment_reject` | Immo-API (rejectImmoPaymentSuggestion): Vorschlag ablehnen und lernen {suggestion_id, reason?, learn?} |
| `immo_api_payment_unbook` | Immo-API (unbookImmoPayment): Zahlung rückgängig {payment_id, reason} |
| `immo_api_pl` | Immo-API (getImmoPl): Ergebnisrechnung {owner_id, from, to, basis?, building_id?, compare_prev?, forecast?} |
| `immo_api_pl_booking_save` | Immo-API (saveImmoPlBooking): Belegbuchung im Ergebnis {id?, owner_id, category_code, amount_gross, ...} |
| `immo_api_pl_entry_delete` | Immo-API (deleteImmoPlEntry): manuellen Ergebnisposten löschen {id} |
| `immo_api_pl_entry_save` | Immo-API (saveImmoPlEntry): manueller Ergebnisposten {id?, owner_id, category_code, amount_gross, period_from, ...} |
| `immo_api_prepare_immo_takeover` | API-Aktion (prepareImmoTakeover): Eintritt in Mietverhältnisse (§ 566 BGB) vorbereiten; prüft zuerst Recht und Geltungsbereich. |
| `immo_api_preview_number` | API-Aktion (jsonb nach jsonb, über immo_api): Zeigt die nächste Nummer ohne Vergabe; prüft zuerst das Recht |
| `immo_api_profit_badge` | Immo-API (getImmoProfitBadge): Gewinnanzeige {owner_id, year?, building_id?, basis?} |
| `immo_api_profit_badge_all` | Immo-API (getImmoProfitBadge): Gewinnanzeige {owner_id?, year?, building_id?, basis?}; ohne Eigentümer die Summe aller sichtbaren Eigentümer mit Aufschlüsselung by_owner |
| `immo_api_receivable_save` | Immo-API: Forderung mit Verjährungsende anlegen oder ändern |
| `immo_api_receivables_due` | Immo-API: Forderungen mit bald endender Verjährung {owner_id?, within_days?} |
| `immo_api_record_consent` | API-Aktion (recordConsent): Zustimmung oder Ablehnung eines Mieters festhalten; prüft zuerst das Recht |
| `immo_api_record_settlement_delivery` | API-Aktion (jsonb nach jsonb, über immo_api): Zustellung an den Mieter erfassen und Frist prüfen; prüft zuerst Recht und Geltungsbereich |
| `immo_api_reject_immo_prospect` | API-Aktion (rejectImmoProspect): Kandidaten ablehnen (mit Grund und Wiedervorlage); prüft zuerst Recht und Geltungsbereich. |
| `immo_api_reject_reading_proposal` | API: lehnt einen Vorschlagswert ab (Recht reading.confirm) |
| `immo_api_remove_demo_data` | API-Aktion (jsonb nach jsonb, über immo_api): Entfernt Beispieldaten; prüft zuerst das Recht |
| `immo_api_rent_reduction_apply` | Immo-API (applyImmoRentReduction): Minderung als negative Sollstellungen anwenden {rent_reduction_id} |
| `immo_api_rent_reduction_save` | Immo-API (saveImmoRentReduction): Mietminderung anlegen oder ändern |
| `immo_api_reserves` | Immo-API: Rücklagen {owner_id} (Übersicht) oder Bewegung {reserve_account_id, kind_code, amount, on?} |
| `immo_api_review_settlement` | API-Aktion (jsonb nach jsonb, über immo_api): Berechnete Abrechnung als geprüft markieren; prüft zuerst Recht und Geltungsbereich |
| `immo_api_rollback_import` | API-Aktion (jsonb nach jsonb, über immo_api): Nimmt einen Importlauf zurück; prüft zuerst das Recht |
| `immo_api_run_compliance` | API-Aktion (jsonb nach jsonb, über immo_api): Führt die Rechtsprüfung eines Vorgangs aus; prüft zuerst das Recht |
| `immo_api_run_immo_depreciation` | API-Aktion (runImmoDepreciation): Abschreibung eines Jahres berechnen (optional festschreiben); prüft zuerst Recht und Geltungsbereich. |
| `immo_api_run_plausibility` | API: führt die Plausibilitätsregeln für Ablesung, Gerät, Messstelle, Liefervertrag oder Haus aus |
| `immo_api_run_tick` | API-Aktion (jsonb nach jsonb, über immo_api): Stößt den Taktgeber an {today?, charges?, recommendations?, processes?}; prüft zuerst das Recht |
| `immo_api_save_cost_item` | API-Aktion (jsonb nach jsonb, über immo_api): Kostenposition speichern; prüft zuerst Recht und Geltungsbereich |
| `immo_api_save_immo_acquisition` | API-Aktion (saveImmoAcquisition): Erwerb mit Gegenständen und Kosten speichern; prüft zuerst Recht und Geltungsbereich. |
| `immo_api_save_immo_capex` | API-Aktion (saveImmoCapex): Maßnahme speichern, Einordnung wird vorgeschlagen; prüft zuerst Recht und Geltungsbereich. |
| `immo_api_save_immo_depreciation_base` | API-Aktion (saveImmoDepreciationBase): Abschreibungsstrang speichern; prüft zuerst Recht und Geltungsbereich. |
| `immo_api_save_immo_encumbrance` | API-Aktion (saveImmoEncumbrance): Last oder Beschränkung speichern; prüft zuerst Recht und Geltungsbereich. |
| `immo_api_save_immo_land_register_entry` | API-Aktion (saveImmoLandRegisterEntry): Grundbucheintragung speichern; prüft zuerst Recht und Geltungsbereich. |
| `immo_api_save_immo_land_register_sheet` | API-Aktion (saveImmoLandRegisterSheet): Grundbuchblatt mit Flurstücken speichern; prüft zuerst Recht und Geltungsbereich. |
| `immo_api_save_immo_loan` | API-Aktion (saveImmoLoan): Darlehen mit Phasen und Auszahlungen speichern; prüft zuerst Recht und Geltungsbereich. |
| `immo_api_save_immo_loan_balance` | API-Aktion (saveImmoLoanBalance): Saldenbestätigung speichern, Abweichung zum Plan; prüft zuerst Recht und Geltungsbereich. |
| `immo_api_save_immo_loan_collateral` | API-Aktion (saveImmoLoanCollateral): Darlehenssicherheit speichern; prüft zuerst Recht und Geltungsbereich. |
| `immo_api_save_immo_loan_object_shares` | API-Aktion (saveImmoLoanObjectShares): Darlehen Objekten und Zwecken zuordnen (Summenprüfung); prüft zuerst Recht und Geltungsbereich. |
| `immo_api_save_immo_loan_term` | API-Aktion (saveImmoLoanTerm): Darlehensphase speichern (schließt die vorherige zum Vortag); prüft zuerst Recht und Geltungsbereich. |
| `immo_api_save_immo_local_rent` | API-Aktion (saveImmoLocalRent): ortsübliche Vergleichsmiete speichern; prüft zuerst Recht und Geltungsbereich. |
| `immo_api_save_immo_market_rate` | API-Aktion (saveImmoMarketRate): Marktzins speichern; prüft zuerst Recht und Geltungsbereich. |
| `immo_api_save_immo_property_tax` | API-Aktion (saveImmoPropertyTax): Grundsteuerbescheid speichern, Raten erzeugen; prüft zuerst Recht und Geltungsbereich. |
| `immo_api_save_immo_prospect` | API-Aktion (saveImmoProspect): Ankaufskandidat anlegen oder ändern; prüft zuerst Recht und Geltungsbereich. |
| `immo_api_save_immo_setting` | API-Aktion (jsonb nach jsonb, über immo_api): Speichert eine Einstellung; prüft zuerst das Recht |
| `immo_api_save_immo_valuation` | API-Aktion (saveImmoValuation): Bewertung speichern; prüft zuerst Recht und Geltungsbereich. |
| `immo_api_save_import_mapping` | API-Aktion (jsonb nach jsonb, über immo_api): Speichert eine Spaltenzuordnung; prüft zuerst das Recht |
| `immo_api_save_index_value` | API-Aktion (saveIndexValue): Indexwert eines Monats speichern; prüft zuerst das Recht |
| `immo_api_save_lease` | API-Aktion (saveLease): speichert den ganzen Vertrag in einem Aufruf; prüft zuerst das Recht |
| `immo_api_save_legal_param_override` | API-Aktion (jsonb nach jsonb, über immo_api): Legt eine Abweichung eines Rechtsparameters an; prüft zuerst das Recht |
| `immo_api_save_modernization` | API-Aktion (saveModernization): Modernisierung anlegen oder ändern; prüft zuerst das Recht |
| `immo_api_save_number_range` | API-Aktion (jsonb nach jsonb, über immo_api): Speichert einen Nummernkreis; prüft zuerst das Recht |
| `immo_api_save_reading` | API: speichert eine Ablesung (Recht reading.write im Geltungsbereich der Messstelle); liefert Befunde der sofortigen Plausibilität |
| `immo_api_save_readings_batch` | API: speichert mehrere Ablesungen in einem Aufruf; Recht wird je Messstelle geprüft |
| `immo_api_save_role_permissions` | API-Aktion (jsonb nach jsonb, über immo_api): Speichert die Rechte einer Rolle; prüft zuerst das Recht |
| `immo_api_save_settlement_objection` | API-Aktion (jsonb nach jsonb, über immo_api): Einwendung des Mieters erfassen; prüft zuerst Recht und Geltungsbereich |
| `immo_api_save_setup_template` | API-Aktion (jsonb nach jsonb, über immo_api): Speichert eine Vorlage; prüft zuerst das Recht |
| `immo_api_save_supply_contract` | API-Aktion (saveSupplyContract): Liefervertrag anlegen oder ändern {contract_id? oder owner_id, medium_code, valid_from; Felder; points[], prices[]}; prüft zuerst Recht und Geltungsbereich (auch der Messstellen) |
| `immo_api_save_supply_price` | API-Aktion (saveSupplyPrice): Preisstand {contract_id, price_kind_code, amount, valid_from, ...}; prüft zuerst Recht und Geltungsbereich |
| `immo_api_save_termination` | API-Aktion (saveTermination): Kündigung anlegen oder ändern; prüft zuerst das Recht |
| `immo_api_save_user_scope` | API-Aktion (jsonb nach jsonb, über immo_api): Speichert eine Benutzerzuordnung; prüft zuerst das Recht |
| `immo_api_save_wizard_step` | API-Aktion (jsonb nach jsonb, über immo_api): Speichert einen Schritt des Entwurfs; prüft zuerst das Recht |
| `immo_api_search` | Globale Suche über Personen, Eigentümer, Grundstücke, Häuser, Einheiten, Verträge, Zähler, Dokumente, Vorgänge und Fristen: {text, limit?, types?} |
| `immo_api_send_rent_increase` | API-Aktion (sendRentIncrease): Versand einer Mieterhöhung nach dem Tor der Rechtsprüfung; prüft zuerst das Recht |
| `immo_api_set_compliance_rule_disabled` | API-Aktion (jsonb nach jsonb, über immo_api): Schaltet eine Prüfregel ab oder an; prüft zuerst das Recht |
| `immo_api_set_immo_prospect_dd` | API-Aktion (setImmoProspectDd): Punkt der Prüfliste setzen; prüft zuerst Recht und Geltungsbereich. |
| `immo_api_set_settlement_objection_status` | API-Aktion (jsonb nach jsonb, über immo_api): Status einer Einwendung führen; prüft zuerst Recht und Geltungsbereich |
| `immo_api_setup_building` | API: Haus vollständig anlegen (Recht wizard.use); Nutzlast siehe immo_setup_building |
| `immo_api_start_import` | API-Aktion (jsonb nach jsonb, über immo_api): Startet einen Importlauf; prüft zuerst das Recht |
| `immo_api_start_wizard` | API-Aktion (jsonb nach jsonb, über immo_api): Startet einen Assistentenentwurf; prüft zuerst das Recht |
| `immo_api_suggest_comparables` | API-Aktion (suggestComparables): Vorschlag von Vergleichswohnungen; prüft zuerst das Recht |
| `immo_api_suggest_immo_price_split` | API-Aktion (suggestImmoPriceSplit): Kaufpreisaufteilung vorschlagen (nicht übernommen); prüft zuerst Recht und Geltungsbereich. |
| `immo_api_suggest_settlement_period` | API-Aktion (jsonb nach jsonb, über immo_api): Zeitraumvorschlag für die Abrechnung eines Kreises; prüft zuerst Recht und Geltungsbereich |
| `immo_api_switch_supplier` | API-Aktion (switchSupplier): Anbieterwechsel vollziehen {contract_id, offer, switch_date, reason?, special_notice?}; prüft zuerst Recht (Vertrag beenden) und Geltungsbereich |
| `immo_api_validate_import` | API-Aktion (jsonb nach jsonb, über immo_api): Prüft einen Importlauf; prüft zuerst das Recht |
| `immo_api_validate_wizard` | API-Aktion (jsonb nach jsonb, über immo_api): Prüft einen Assistentenentwurf; prüft zuerst das Recht |
| `immo_api_withdraw_rent_increase` | API-Aktion (withdrawRentIncrease): nimmt eine Mieterhöhung zurück; prüft zuerst das Recht |
| `immo_api_wizard_scope` | Liefert Eigentümer und Haus eines Assistentenentwurfs für die Rechteprüfung |
| `immo_api_wrap` | Vereinheitlicht Rückgaben: Objekte mit ok bleiben, alles andere wird unter einem Schlüssel verpackt |
| `immo_applicant_set_status` | Immo: Bewerberstatus setzen und Löschfrist ableiten |
| `immo_applicants_purge` | Immo: anonymisiert Bewerber nach Ablauf der Löschfrist (DSGVO) |
| `immo_applies_if` | Immo: wertet die Bedingung applies_if einer Pflichtart aus (true, false, null = nicht auswertbar) |
| `immo_asset_obligations_propose` | Immo: Vorschläge für Pflichten einer Anlage aus dem Anlagentyp |
| `immo_attach_audit` | Hängt den Protokoll-Trigger an eine Tabelle, soweit die Protokollkonfiguration es vorsieht |
| `immo_attach_audit_all` | Hängt den Protokoll-Trigger an alle konfigurierten Tabellen |
| `immo_attach_standard_triggers` | Hängt Zeitstempel- und Überlappungs-Trigger an eine Tabelle; wiederholbar |
| `immo_audit` | Trigger: schreibt Änderungen mit alten und neuen Werten ins Änderungsprotokoll, personenbezogene Felder maskiert |
| `immo_audit_event` | Schreibt ein fachliches Ereignis (Aktion, Objekt, Grund) ins Änderungsprotokoll |
| `immo_audit_list` | Liest das Änderungsprotokoll gefiltert nach Objekt, Datensatz, Benutzer und Zeitraum |
| `immo_audit_mask` | Maskiert personenbezogene Felder in Protokolldaten |
| `immo_audit_purge` | Löscht Protokolleinträge vor einem Stichtag, nur wenn keine Aufbewahrungsfrist entgegensteht (zuerst als Vorschau) |
| `immo_audit_readonly` | Trigger: das Änderungsprotokoll ist nur anfügbar und nicht änderbar |
| `immo_blank` | Wahr, wenn der Text leer ist oder nur aus Leerzeichen besteht |
| `immo_building_visible` | Pflichtweg der Rechteprüfung: darf der Mitarbeiter dieses Haus sehen (offener Mandant = alle, sonst Eigentümer, Grundstück oder Haus laut Geltungsbereich; gleiche Regel wie immo_user_can) |
| `immo_cap_pct` | Immo: Kappungsgrenze (§ 558 Abs. 3 BGB) einer Einheit: Gemeinde-Parameter der Gebietskulisse, sonst Bundeswert |
| `immo_change_alloc_key` | Schlüsselwechsel einer Kostenart zum Stichtag; Nutzlast: effective_date, building_id, cost_type_code, key_type_code, metric_type_code oder parts[]; dry_run möglich |
| `immo_change_group` | Haus in anderen Abrechnungskreis zum Stichtag; Nutzlast: effective_date, building_id, to_billing_group_id; dry_run möglich |
| `immo_change_heat_pump` | Wärmepumpe nachträglich zum Stichtag; Nutzlast: effective_date, building_id, is_monovalent_heat_pump, power_meter, final_reading; dry_run möglich |
| `immo_change_heating` | Heizungswechsel zum Stichtag; Nutzlast: effective_date, building_id, heating_type_code, consumption_share_pct, hot_water; dry_run möglich |
| `immo_change_meter_swap` | Zählerwechsel zum Stichtag; Nutzlast: effective_date, meter_point_id, old_end_reading{value}, new_device{serial_no, initial_reading{value}}; dry_run möglich |
| `immo_change_occupancy` | Belegungswechsel zum Stichtag; Nutzlast: effective_date, unit_id, occupancy_status_code, persons, contract_id, readings[]; dry_run möglich |
| `immo_change_owner` | Eigentümerwechsel eines Hauses zum Stichtag; Nutzlast: effective_date, building_id, new_owner_id; dry_run möglich |
| `immo_change_submeter` | Unterzähler nachträglich zum Stichtag; Nutzlast: effective_date, residual_point_id, unit_id, key, initial_reading{value}; dry_run möglich |
| `immo_change_tenant_connection` | Mietereigener Anschluss zum Stichtag; Nutzlast: effective_date, meter_point_id, final_reading{value}; dry_run möglich |
| `immo_change_unit_merge` | Einheiten zusammenlegen zum Stichtag; Nutzlast: effective_date, unit_ids[], unit{...}; dry_run möglich |
| `immo_change_unit_split` | Einheit teilen zum Stichtag; Nutzlast: effective_date, unit_id, parts[] (Einheiten wie beim Hausanlegen); dry_run möglich |
| `immo_change_unit_use` | Nutzungsänderung einer Einheit zum Stichtag; Nutzlast: effective_date, unit_id, unit_type_code; dry_run möglich |
| `immo_charge_cancel` | Immo Zahlungen: storniert eine Sollstellung durch Gegen-Sollstellung (nur ohne Zahlung), Begründung Pflicht |
| `immo_charge_write_off` | Immo Zahlungen: bucht eine Sollstellung ganz oder teilweise aus (Erlass), Zahlung der Quelle write_off, Begründung Pflicht |
| `immo_charges_from_settlement` | Immo Zahlungen: Sollstellung aus dem Abrechnungsergebnis je Mieter (Nachzahlung positiv, Guthaben negativ), Fälligkeit nach Zugang plus Prüffrist (F-33); idempotent, neue Fassung ersetzt durch Gegenbuchung |
| `immo_charges_generate` | Immo Zahlungen: erzeugt Sollstellungen je Vertragsposition und Periode (idempotent, taggenau anteilig, Fälligkeit nach Regel, Kontenfindung); Probelauf, Korrekturbedarf und Reparatur durch Gegenbuchung |
| `immo_charges_preview` | Immo Zahlungen: Vorschau der Sollstellung (Probelauf) für die Vorgangsvorlage |
| `immo_check_adjustment_pair` | Constraint-Trigger: die Handkorrekturen eines Paares (pair_key) summieren sich je Abrechnung auf null |
| `immo_check_entity_ref` | Trigger: prüft polymorphe Verweise (entity_type, entity_id) gegen entity_types_immo und die Zieltabelle |
| `immo_check_function_name` | Trigger: Funktionsnamen aus Daten müssen dem Muster immo_<name> folgen (Erlaubnisprüfung vor dynamischem Aufruf) |
| `immo_check_no_overlap` | Trigger: verbietet überlappende Zeiträume derselben Schlüsselkombination; Argument = kommagetrennte Schlüsselspalten |
| `immo_claim_limitation_end` | Immo: Ende der Verjährungs- oder Ausschlussfrist nach Regeldatensatz (limitation_rules_immo); Hemmung und Neubeginn (§§ 203 ff. BGB) sind nicht abgebildet, das Ergebnis ist ein Vorschlag |
| `immo_claim_limitation_propose` | Immo-API: Verjährungsvorschlag einer Forderung {claim_id, apply?} oder frei {rule_code, basis_on}; nur ein Vorschlag ohne Hemmung und Neubeginn |
| `immo_clarification_answer` | Beantwortet einen Klärungspunkt und führt die Folgeaktion aus (Feld setzen, Datensatz anlegen, Frist anlegen, freigegebene Funktion aufrufen) |
| `immo_clarification_blockers` | Offene sperrende Klärungspunkte, die für eine Sache gelten (offen oder zurückgestellt) |
| `immo_clarification_check_answer` | Prüft eine Antwort gegen die Antwortart und die Auswahlmöglichkeiten und liefert den vereinheitlichten Wert |
| `immo_clarification_create` | Legt einen Klärungspunkt an (System, KI, Import, Einrichtung, manuell); dedupe_key verhindert Doppelfragen; Standardwerte aus dem Thema |
| `immo_clarification_dismiss` | Verwirft einen Klärungspunkt mit Pflichtbegründung |
| `immo_clarification_snooze` | Stellt einen Klärungspunkt bis zu einem Datum zurück; die Sperre des Festschreibens bleibt |
| `immo_clarifications_list` | Liste der Klärungspunkte fürs Dashboard, sperrende zuerst |
| `immo_cleanup_entity_refs` | Trigger: entfernt polymorphe Verknüpfungen (Dokumente, Notizen, Fristen, Klärungsfragen) einer gelöschten Entität; Versand, Befunde und Protokolle bleiben als Revisionsmaterial |
| `immo_co2_area` | Bezugsfläche für die CO2-Einstufung: Summe der Flächenkennzahl über die Einheiten der Gebäude oder einer Einheit, mit dem Teil in Wohneinheiten |
| `immo_co2_claim_calculate` | Berechnet den Erstattungsanspruch eines selbstversorgenden Mieters (§ 6 Abs. 2 CO2KostAufG) mit Einstufung, Vermieteranteil und Frist, ohne zu speichern |
| `immo_co2_claim_decide` | Setzt den Stand eines CO2-Erstattungsanspruchs (angenommen, abgelehnt, verrechnet, bezahlt) |
| `immo_co2_claim_save` | Legt einen CO2-Erstattungsanspruch an oder ändert ihn, berechnet Einstufung und Frist und legt die Frist im Fristenwesen an |
| `immo_co2_config` | Heizungskonfiguration einer Versorgungsgruppe im Zeitraum (Haus vor Abrechnungskreis vor Grundstück) |
| `immo_co2_disclosure` | Pflichtangaben der CO2-Aufteilung für das Mieterblatt einer Mieterzeile (§ 7 Abs. 3 CO2KostAufG): Einstufung, Berechnungsgrundlagen, Anteile |
| `immo_co2_factor` | Emissionsfaktor eines Brennstoffs in kg CO2 je kWh am Stichtag aus co2_emission_factors_immo |
| `immo_co2_facts` | Gebäudeangaben der CO2-Einstufung: Nutzungsart nach überwiegender Nutzung, Ausnahme nach § 9, Abgrenzung des CO2-Preises, Kleinhausregel nach § 7 Abs. 2 |
| `immo_co2_kwh` | Brennstoffmenge in kWh aus Menge und Einheit über den Heizwert (fuel_heating_values_immo) |
| `immo_co2_num` | Liest eine Zahl aus der API-Nutzlast der CO2-Funktionen; falscher Typ ergibt IMMO_PARAM |
| `immo_co2_price` | CO2-Preis je Tonne am Stichtag aus co2_prices_immo |
| `immo_co2_scope_units` | Einheiten einer Versorgungsgruppe der CO2-Aufteilung (NULL = keine Einschränkung) |
| `immo_co2_stage` | CO2-Stufe der Stufentabelle für einen spezifischen Ausstoß (von einschließlich, bis ausschließlich), gültig am Stichtag |
| `immo_communication_batch_send` | Versendet alle Schreiben einer Serienbrief-Sammlung einzeln durch Vorprüfung und Tor; gesperrte bleiben Entwurf |
| `immo_communication_draft` | Legt Schreiben als Entwurf an (Vorlage oder freier Text, Platzhalter aufgelöst); mehrere Empfänger ergeben je Empfänger ein Schreiben in einer Sammlung; KI-Entwurf nur als Vorschlag |
| `immo_communication_get` | Ein Schreiben mit Verknüpfungen, Anhängen und Versandzeilen |
| `immo_communication_link_entities` | Verknüpft ein Schreiben mit den Sachen aus dem Empfängereintrag (Mieterhöhung, Abrechnung, Vertrag, Einheit, Haus, Person, Eigentümer) |
| `immo_communication_primary` | Hauptsache eines Schreibens (erste markierte Verknüpfung) |
| `immo_communication_receive` | Erfasst ein eingehendes Schreiben mit Verknüpfungen, Scan und auf Wunsch einer Antwortfrist |
| `immo_communication_send` | Versendet ein Schreiben: Vorprüfung, Rechtsprüfung des Schreibens, Versandzeile, Rechtsprüfung des Versands; bei Sperre wird nichts versendet und die Befunde werden gemeldet |
| `immo_communication_update` | Ändert einen Entwurf (Text, Kanal, Frist, nachgetragene Werte mit Neurendern) und vermerkt die Freigabe eines KI-Entwurfs |
| `immo_comparables_suggest` | Immo: Vorschlag von Vergleichswohnungen aus dem eigenen Bestand (Gemeinde, Art, Größe, Baujahr, jüngere Miete), ohne Mietername |
| `immo_comparative_rent_for` | Immo: ortsübliche Vergleichsmiete einer Einheit (Einheit vor Haus vor Gebiet; Mietspiegel vor Datenbank vor Gutachten); Portalwerte nur als Hinweis |
| `immo_compliance_confirm` | Bestätigt eine Abweichung eines Befunds mit Pflichtbegründung und hält Benutzer und Zeitpunkt fest |
| `immo_compliance_counts` | Zählt offene, bestätigte und sperrende Befunde eines Vorgangs |
| `immo_compliance_disabled_rules` | Abgeschaltete Prüfregeln, die für den Entitätstyp gelten, mit Begründung (für Prüfergebnis und Status) |
| `immo_compliance_document_notes` | Liefert die bestätigten Abweichungen eines Vorgangs als Hinweistexte für Belege |
| `immo_compliance_findings_json` | Liefert die Befunde eines Vorgangs als JSON, optional nach Status gefiltert |
| `immo_compliance_gate` | Prüft, ob ein Vorgang finalisiert werden darf: frischer Lauf, keine offenen sperrenden Befunde |
| `immo_compliance_rule_list` | Listet die Prüfregeln mit Bereich, Schwere, Rechtsgrundlage und Vorhandensein der Regelfunktion |
| `immo_compliance_rule_set_disabled` | Schaltet eine abschaltbare Prüfregel für den Mandanten ab oder an (mit Begründung, protokolliert) |
| `immo_compliance_run` | Führt alle Regeln für einen Vorgang aus; Befunde werden über einen Fingerabdruck dublettenfrei fortgeschrieben |
| `immo_compliance_status` | Liefert den Prüfstand eines Vorgangs: letzter Lauf, Befunde nach Schwere und Torzustand |
| `immo_contract_check` | Immo Verträge: Vertragsprüfung (Schriftform § 550, Befristung § 575, Staffel § 557a, Index § 557b, Mietpreisbremse § 556d, Kaution § 551) |
| `immo_contract_tenant` | Hauptmieter eines Vertrags am Stichtag (Hauptperson, Postempfänger) |
| `immo_conversion_factor` | Umrechnungsfaktor einer Messstelle auf Energie (kWh) am Tag: Faktor oder Heizwert mal Zustandszahl; NULL ohne Eintrag |
| `immo_correspondence_file` | Schriftverkehrsakte einer Sache: ein- und ausgehende Schreiben mit Versandstand, neueste zuerst |
| `immo_cost_item_delete` | Kostenposition löschen (Status void); im Zeitraum einer festgeschriebenen Abrechnung gesperrt (IMMO_LOCKED) |
| `immo_cost_item_from_ap` | Aus einer Eingangsrechnung des ERP zuordnen: {ap_id, cost_type_code, period_from, period_to, billing_group_id\|building_id\|plot_id\|unit_id} |
| `immo_cost_item_from_proposal` | Aus einem Dokument-Vorschlag (Auslesung, P6) übernehmen: {extraction_id, decisions?, cost_type_code?, billing_group_id?} |
| `immo_cost_item_save` | Speichern: {id?, cost_type_code, billing_group_id\|building_id\|plot_id\|unit_id, title, vendor_id, invoice_no, invoice_date, paid_on, period_from, period_to, amount_gross, amount_net, tax_rate, tax_amount, non_allocable_amount, non_allocable_pct, labor_amount, tax35a_type_code, status_code, is_provisional, document_id, note} |
| `immo_create_reading_proposal` | Legt einen Foto-Ablesevorschlag mit Werten an und ordnet das Gerät über die Seriennummer zu (eindeutig oder Kandidatenliste); der Vorschlag ist nie ein Fakt |
| `immo_create_reading_round` | Legt einen Ablese-Rundgang für ein Haus oder einen Abrechnungskreis zu einem Stichtag an |
| `immo_credit_apply` | Immo Zahlungen: verrechnet das Mietergutschaben mit offenen fälligen Sollstellungen (Quelle offset, credit_use) |
| `immo_current_employee` | Liefert die Benutzerkennung der Sitzung (oserp.employee_id) oder NULL |
| `immo_days_incl` | Zahl der Tage zwischen zwei Daten einschließlich beider Enden (0, wenn das Ende vor dem Beginn liegt) |
| `immo_deadline_compute` | Immo: berechnet das Fristende aus Anker und Regel (deadline_rules_immo); § 188 Abs. 2 und 3 BGB, Verschiebung nach § 193 BGB; Ergebnis ist ein Vorschlag, die Rechtsprüfung bleibt beim Benutzer |
| `immo_deadline_create` | Legt eine Frist an (Vorlauf, Rechtsgrundlage und Priorität aus dem Fristtyp, Wiederholung nach Regel) |
| `immo_deadline_create_from_rule` | Legt eine Frist aus einer Fristregel (Daten) und einem Ankerdatum an; Berechnung nach den §§ 187 ff. und 193 BGB |
| `immo_deadline_create_task` | Legt zur Frist einen ganztägigen Kalendereintrag im ERP an (ohne Pfade) |
| `immo_deadline_done` | Erledigt eine Frist; bei Wiederholungsregel entsteht die nächste Frist |
| `immo_degree_share` | Gradtagsanteil in Promille für einen Zeitraum (Anfang ausgeschlossen, Ende eingeschlossen) aus degree_day_shares_immo, Monatsanteil gleichmäßig auf die Tage |
| `immo_demo_collect` | Hilfsfunktion: sammelt Demodatensätze samt abhängiger Zeilen für das Entfernen und meldet Hindernisse |
| `immo_demo_create` | Legt Beispieldaten (Eigentümer, Haus, Einheiten, Kennzahlen) an, alle mit is_demo markiert |
| `immo_demo_remove` | Entfernt alle Beispieldaten samt abhängiger Zeilen; echte Daten, die daran hängen, verhindern das Entfernen (Vorschau zuerst) |
| `immo_deposit_book` | Immo Kaution: bucht Einzahlung, Zinsen, Umbuchung, Rückzahlung, Verrechnung oder Korrektur; Rückzahlung und Verrechnung nur bis zum Bestand |
| `immo_deposit_check` | Immo Zahlungen: Kautionsprüfer (vereinbart, eingegangen, gesetzliche Grenze nach § 551 BGB, Abgleich mit dem Kautionskonto im Hauptbuch) |
| `immo_deposit_final_statement` | Immo Kaution: Schlussabrechnung mit Verrechnung der Forderungen bis zum Bestand und Rückzahlung des Rests; Vorschau oder Buchung |
| `immo_deposit_interest` | Immo Kaution: einfache Verzinsung des Bestands je Zeitraum nach vereinbartem Satz; auf Wunsch als Gutschrift gebucht |
| `immo_deposit_status` | Immo Kaution: vereinbart, gezahlt, Zinsen, zurückgezahlt, verrechnet, Bestand, Ratenplan, gesetzliche Höchstgrenze und Verjährungsende (§ 548 BGB) |
| `immo_deposit_upsert` | Immo Kaution: legt die Kaution eines Vertrags an oder ändert sie, rechnet die Höchstgrenze aus Grundmiete und Rechtsparameter und erzeugt den Ratenplan |
| `immo_depreciation_base_create` | Immo: legt die Abschreibungsbasen eines Erwerbs aus der Kaufpreisaufteilung an (Grund und Boden ohne Abschreibung) |
| `immo_depreciation_lock_year` | Immo: schreibt ein Abschreibungsjahr fest (danach unveränderlich) |
| `immo_depreciation_run` | Immo: AfA-Lauf eines Eigentümers und Jahres, optional mit Festschreibung |
| `immo_depreciation_year` | Immo: AfA je Strang für Eigentümer, Grundstück, Haus, Einheit, Erwerb oder Basis |
| `immo_dispatch_after_sent` | Folgen einer Absendung: Abrechnung beim Mieter als versendet, Ereignis an die Vorgangsmaschine |
| `immo_dispatch_event` | Hält ein Ereignis an einer Versandzeile fest |
| `immo_dispatch_get` | Versandzeile mit Ereignissen |
| `immo_dispatch_prepare` | Vorprüfung vor dem Versand: Kanalwahl, Formvorgabe, Anschrift, E-Mail, Einwilligung; schlägt den Zugangsnachweis vor |
| `immo_dispatch_status` | Rückmeldung zu einer Versandzeile (gesendet, zugestellt, zurück, Fehler, Nachweis); berechnet bei Zustellung den Zugang und meldet Ereignisse an die Vorgangsmaschine |
| `immo_dispatches_guard` | Trigger: nach der Absendung bleiben Empfänger, Dokument, Text und Kanal einer Versandzeile unveränderlich |
| `immo_disposal_final_settlement` | Immo Verkauf: Übergangsabrechnung zum Stichtag (Abgrenzung Mieten und Vorauszahlungen, Kautionsübergabe § 566a BGB, Zwischenablesung, offene Posten, offene Abrechnungen); mit apply werden Zwischenablesungen und Kautionsübergabe gebucht, Stammdaten per valid_to abgeschlossen und ein Übergabeprotokoll angelegt |
| `immo_disposal_valuation` | Immo Verkauf: überschlägige, ausdrücklich unverbindliche Wertermittlung (Ertragswert, Vergleichsfaktor, jüngste Bewertung) aus Daten, Spekulationsfrist über immo_speculation_check, Vorfälligkeitsschätzung über die Darlehensdaten, Steuer-Hinweise; fehlende Annahmen stehen unter missing |
| `immo_doc_log` | Schreibt einen Eintrag ins Zugriffsprotokoll eines Dokuments (ohne Klartext, mit Titel und Hash als Metadaten) |
| `immo_document_checklist` | Objektakte-Checkliste: vorgesehene Dokumenttypen der Ebene gegen vorhandene Dokumente (fehlt, abgelaufen, vorhanden) |
| `immo_document_delete` | Löscht ein Dokument weich; verweigert bei Rechtssperre oder laufender Aufbewahrungsfrist |
| `immo_document_get` | Ein Dokument mit Verknüpfungen und Auszügen; protokolliert die Ansicht |
| `immo_document_link` | Hängt ein Dokument an eine beliebige Sache (N:M), idempotent; prüft Entitätstyp und Rolle |
| `immo_document_list` | Dokumente einer Sache chronologisch, optional mit den Dokumenten der zugehörigen Sachen, Filter nach Typ, Rolle und Zeitraum |
| `immo_document_register` | Legt ein Dokument ab (Metadaten, Hash, Aufbewahrung, Protokoll); Dublette je Eigentümer und Hash wird als Ergebnis gemeldet, neue Fassung über supersedes_id |
| `immo_document_retention_until` | Ende der Aufbewahrungsfrist eines Dokuments aus Anker und Jahren des Dokumenttyps (Daten); NULL = unbegrenzt oder noch nicht bestimmbar |
| `immo_document_search` | Volltextsuche über Titel und Text der Dokumente (deutsch), begrenzt auf sichtbare Eigentümer |
| `immo_document_unlink` | Löst eine Dokumentverknüpfung durch Setzen des Gültigkeitsendes (die Zeile bleibt als Nachweis) |
| `immo_documents_before_delete` | Trigger: verbietet physisches Löschen bei Rechtssperre oder laufender Aufbewahrungsfrist (außer Demo-Daten) |
| `immo_documents_before_write` | Trigger: pflegt den Volltextindex und schützt Hash, Ablage und Datum bei Rechtssperre |
| `immo_due_bank_unmatched` | Erinnerungsquelle: nicht zugeordnete Bankumsätze (erfasst, mit offenem Restbetrag) je Eigentümer |
| `immo_due_charges_overdue` | Erinnerungsquelle: überfällige Sollstellungen je Vertrag mit ältestem Fälligkeitstag und offenem Betrag |
| `immo_due_clarifications_open` | Erinnerungsquelle: offene Klärungspunkte |
| `immo_due_date` | Immo Zahlungen: Fälligkeit aus Regel, Tag und Periode (n-ter Werktag mit Feiertagen nach § 556b BGB, Samstagsregel als Rechtsparameter, fester Tag, nachträglich) |
| `immo_due_deadlines_table` | Erinnerungsquelle: offene Fristen, deren Vorlauf erreicht ist |
| `immo_due_deposit_return` | Erinnerungsquelle: Kaution nach Vertragsende abrechnen und überfällige Kautionsraten; entfällt mit der Schlussabrechnung |
| `immo_due_dispatch_proof` | Erinnerungsquelle: versendet mit Frist, aber ohne Nachweis des Zugangs |
| `immo_due_energy_cert` | Erinnerungsquelle: Energieausweis läuft im Vorlauf ab oder ist abgelaufen (ohne Nachfolger) |
| `immo_due_insurance_notice` | Erinnerungsquelle: Kündigungsfrist einer Versicherung vor der Hauptfälligkeit |
| `immo_due_lease_notice` | Erinnerungsquelle: letzter Tag für die Kündigung (befristete und sich verlängernde Verträge, Pacht, Geschäftsraum mit vertraglicher Frist) |
| `immo_due_loan_fixed_rate_end` | Erinnerungsquelle: Zinsbindung eines Darlehens endet im Vorlauf (Zinsbindungs-Radar) |
| `immo_due_loan_special_termination` | Erinnerungsquelle: spätester Kündigungstermin nach § 489 BGB (Lesart early) im Vorlauf |
| `immo_due_meter_calibration` | Erinnerungsquelle: Eichfrist eines eingebauten Zählers endet im Vorlauf oder ist abgelaufen |
| `immo_due_meter_reading` | Erinnerungsquelle: offene Ablesebitten und Ablesedurchläufe im Vorlauf |
| `immo_due_min_term_end` | Erinnerungsquelle: Ende der Mindestlaufzeit oder des Kündigungsverzichts |
| `immo_due_obligation` | Erinnerungsquelle: fällige und überfällige Betreiberpflichten (Prüfungen, Wartungen) |
| `immo_due_plausibility` | Erinnerungsquelle: offene Plausibilitätsbefunde der Messstellen, ein Eintrag je Messstelle |
| `immo_due_property_tax` | Erinnerungsquelle: unbezahlte Grundsteuerraten fällig oder überfällig |
| `immo_due_recommendations_open` | Erinnerungsquelle: offene Empfehlungen |
| `immo_due_registration_confirmation` | Erinnerungsquelle: Wohnungsgeberbestätigung nach Einzug ausstehend (Frist der Übergabe) |
| `immo_due_renewal_option` | Erinnerungsquelle: letzter Tag zur Ausübung einer Verlängerungsoption |
| `immo_due_rent_increase` | Erinnerungsquelle: Mieterhöhung nach § 558 BGB möglich (frühester Zugang im Vorlauf, kein offenes Verlangen); entfällt mit dem Verlangen |
| `immo_due_rent_index` | Erinnerungsquelle: Indexanpassung möglich (Schwelle erreicht, Wirksamkeit im Vorlauf, kein offenes Verlangen zur Klausel) |
| `immo_due_rent_step` | Erinnerungsquelle: Staffelstufe tritt im Vorlauf ein; entfällt mit dem Eintritt |
| `immo_due_retention_end` | Erinnerungsquelle: Aufbewahrungsfrist eines Dokuments endet |
| `immo_due_speculation_end` | Erinnerungsquelle: Spekulationsfrist nach § 23 EStG endet im Vorlauf (ohne Selbstnutzungsausnahme) |
| `immo_due_supply_notice` | Erinnerungsquelle: letzter Tag der Kündigung eines Liefervertrags im Vorlauf |
| `immo_due_supply_price_guarantee` | Erinnerungsquelle: Preisgarantie eines Liefervertrags endet im Vorlauf |
| `immo_due_supply_tariff` | Erinnerungsquelle: Tarifwarnung (rote Ampel des letzten Tarifchecks) |
| `immo_due_utility_statement` | Erinnerungsquelle: Abrechnungsfrist nach § 556 Abs. 3 BGB je Abrechnungsgruppe und Jahr mit Ampel; Monate aus dem Rechtsparameter |
| `immo_due_warranty` | Erinnerungsquelle: Gewährleistungsende im Vorlauf (Fristenliste des Pakets 4) |
| `immo_dunning_candidates` | Immo Zahlungen: Mahnvorschläge je Vertrag mit nächster Stufe, Zinsen, Gebühr, gesperrten Posten (strittig, gestundet, Zugang unbekannt) und Hinweis auf Zahlungsplan |
| `immo_dunning_create` | Immo Zahlungen: legt eine Mahnung an (Posten, noch nicht berechnete Zinsen, Gebühr; Verzugspauschale nur gegenüber Nichtverbrauchern) samt Sollstellungen für Zinsen und Gebühr; idempotent je Stufe und Tag |
| `immo_dunning_mark` | Immo Zahlungen: setzt den Status einer Mahnung (ausgestellt, versendet, erledigt) |
| `immo_dunning_withdraw` | Immo Zahlungen: zieht eine Mahnung zurück, storniert unbezahlte Zins- und Gebührensollstellungen und setzt den Verzugsbeginn zurück |
| `immo_einvoice_propose` | Übersetzt strukturierte Rechnungsdaten einer Versorgerrechnung in einen Vorschlag: Kostenbeleg, Preisstand je Position, Ablesungen; Zuordnung über Kundennummer, Vertragskonto, Marktlokation, Zählernummer und Lieferadresse, Unklares wird Klärungspunkt |
| `immo_energy_certificate_status` | Immo: Ausweisstatus je Geltungsbereich mit geforderter Art (Bedarf oder Verbrauch) |
| `immo_energy_estimate` | Immo: inoffizieller Verbrauchskennwert (witterungsbereinigt), kein Energieausweis, immer mit Hinweistext |
| `immo_entity_exists` | Prüft, ob ein Vorgang der angegebenen Objektart existiert |
| `immo_entity_pk` | Schlüsselspalte einer Tabelle (aus entity_types_immo oder dem Primärschlüssel) |
| `immo_entity_related` | Sachen, die fachlich zu einer Sache gehören (Haus: Einheiten, Messstellen, Geräte, Verträge, Kostenposten); Grundlage der Belegliste je Haus |
| `immo_entity_scope` | Leitet Eigentümer, Grundstück und Haus einer Entität aus ihrer Tabelle ab (für die Rechteprüfung der Prüf-Aktionen); unbekannt ergibt {} |
| `immo_entity_scope_set` | Sachen im Umfeld einer Sache (Haus, Einheiten, Verträge, Abrechnungskreis) für die Wirkung sperrender Klärungspunkte |
| `immo_erasure_execute` | Führt eine Betroffenenanfrage aus: anonymisiert statt zu löschen, mit Bestätigung und Protokoll |
| `immo_erasure_export` | Erzeugt den Auskunftsexport aller zu einer Person gespeicherten Daten |
| `immo_erasure_open` | Legt eine Betroffenenanfrage (Auskunft, Löschung) mit Frist an |
| `immo_erasure_plan` | Zeigt, was bei einer Löschanfrage gelöscht, anonymisiert oder gesperrt wird und warum |
| `immo_expenditure_distribute` | Immo: Erhaltungsaufwand auf 2 bis 5 Jahre verteilen (§ 82b EStDV) |
| `immo_extraction_apply` | Übernimmt bestätigte Felder einer Auslesung in die Zieltabellen mit Herkunftsnachweis; ohne ausdrückliche Entscheidung wird nichts geschrieben; je Gruppe ein Teilblock |
| `immo_extraction_get` | Auslesung mit Gruppen und Feldern für den Bestätigungsschirm |
| `immo_extraction_target_allowed` | Prüft, ob die Übernahme in diese Spalte schreiben darf: als Ziel vereinbart (Daten) und als Spalte vorhanden |
| `immo_extraction_write_proposal` | Schreibt eine bestätigte Vorschlagsgruppe gemäß Schreibmodus (insert, update, new_period, link_existing, handover); wirft bei Fehlern, der Aufrufer fängt je Gruppe ab |
| `immo_finance_dashboard` | Immo: Finanz-Dashboard (Schulden, Zinsen, Zinsbindungs-Radar, 15-Prozent-Überwachung, Beleihungsauslauf) |
| `immo_financing_compare` | Immo: Vergleich der Finanzierungsangebote nach Gesamtkosten in der Zinsbindung |
| `immo_form_prefill` | Liefert für ein Formular die Feldvorschläge aus Bestand und Auslesungen der Dokumente mit Herkunft; reiht bei Bedarf einen KI-Auftrag ein |
| `immo_gen_areas` | Die Bereiche (Stammdaten, Verträge, Zähler usw.), in die das Verzeichnis der Entitäten gegliedert ist |
| `immo_gen_attachment_counts` | Zähler der polymorphen Anhänge (Dokumente, Notizen, Fristen, Mitteilungen, Klärungspunkte) einer Entität |
| `immo_gen_audit` | Protokoll: Tabellen mit aktivem Protokoll-Trigger schreiben selbst; für alle anderen wird ein Ereignis eingetragen |
| `immo_gen_can_map` | Rechte-Landkarte des Benutzers: je Aktion "irgendein Bereich" und "uneingeschränkter Bereich" (letzteres nur für Schreibaktionen) |
| `immo_gen_can_sensitive` | Darf der Benutzer vertrauliche Personendaten (IBAN, Steuernummer, Geburtsdatum) lesen? |
| `immo_gen_catalog_options` | Optionen der Katalog-Spalten einer Tabelle: nur Kataloge bis 100 Zeilen werden mitgeliefert (sonst Suche über entityLookup) |
| `immo_gen_change_from` | Zum Stichtag ändern (Tabellen mit valid_from und valid_to): die bisherige Zeile endet am Tag vor dem Stichtag, eine neue Zeile mit den geänderten Werten beginnt am Stichtag und endet, wann die alte endete |
| `immo_gen_child_counts` | Zähler der Kind-Datensätze je verweisender Tabelle (nur Tabellen, die der Benutzer lesen darf; Kataloge haben keine Kinder) |
| `immo_gen_colmap` | Spalten als jsonb-Objekt Name -> Beschreibung (für Prüfungen in der Laufzeit) |
| `immo_gen_column_label` | Bezeichnung einer Spalte: Anfang des Spaltenkommentars (bis zum ersten Trenner), sonst aus dem Spaltennamen |
| `immo_gen_columns` | Spalten einer Tabelle mit Feldart, Pflicht, Verweisziel, Schutz (ohne verborgene Spalten) |
| `immo_gen_counters` | Zähler fürs Dashboard; jede Quelle fehlertolerant (fehlt sie oder schlägt sie fehl, steht null) |
| `immo_gen_creatable` | Anlegen über die generische Schicht möglich? Nein, wenn eine verborgene Spalte Pflicht ohne Vorgabe ist: solche Datensätze entstehen nur über die Fachfunktion |
| `immo_gen_default_json` | Vorgabewert einer Spalte als jsonb (nur einfache Literale; Funktionen wie now() und Folgen ergeben NULL) |
| `immo_gen_delete` | Löschen: Recht, Geltungsbereich, Systemzeile; Fremdschlüsselsperren werden vom Aufrufer übersetzt (IMMO_IN_USE) |
| `immo_gen_directory` | Verzeichnis aller bedienbaren Entitäten mit Bereich, Katalog-Kennzeichen, Eltern, Rechten des Benutzers (eine Abfrage für alle Tabellen) p_only_allowed: nur lesbare Entitäten; p_slim: ohne Beschreibung |
| `immo_gen_external_label` | Anzeigetext eines externen Datensatzes; NULL, wenn die Tabelle nicht zugelassen ist oder der Datensatz fehlt |
| `immo_gen_external_lookup` | Auswahl über ein externes Verweisziel: {search, limit, ids, include_inactive}; Recht masterdata.read |
| `immo_gen_external_tables` | Externe Verweisziele: Tabellen des ERP-Kerns (Kunde, Lieferant, Projekt, Abteilung, Bankkonto, Konto, Steuer) mit Anzeigetext und Suchspalten; nur Auswahl über entityLookup |
| `immo_gen_fetch` | Einen Datensatz lesen (Rohzeile als jsonb, im Geltungsbereich; optional zur Änderung gesperrt); NULL, wenn nicht vorhanden oder nicht sichtbar |
| `immo_gen_filter_sql` | Filter (Liste von {column, op, value} oder Objekt Spalte -> Wert) in eine SQL-Bedingung übersetzen; nur Spalten der Tabelle und feste Operatoren |
| `immo_gen_hidden_tables` | Tabellen, die nie über die generische Schicht erreichbar sind (Protokoll: eigene API mit Recht audit.read) |
| `immo_gen_ids` | Ganzzahl-Liste aus jsonb-Array |
| `immo_gen_is_catalog` | Katalog = Tabelle mit dem Textschlüssel code als einzigem Primärschlüssel |
| `immo_gen_is_hidden_column` | Spalten, die nie ausgeliefert werden |
| `immo_gen_is_system_column` | Spalten, die das System pflegt: nie vom Aufrufer gesetzt |
| `immo_gen_key_pred` | Schlüsselbedingung "t.pk = Wert" aus dem Schlüssel des Aufrufers (Zahl, Text oder Objekt bei zusammengesetztem Schlüssel); jeder Wert wird gegen den Spaltentyp geprüft (sonst IMMO_PARAM mit Feld id) |
| `immo_gen_label_expr` | Bezeichnung des Datensatzes als SQL-Ausdruck (Alias p_alias); p_depth begrenzt die Zusammensetzung über Verweise. Reihenfolge: Kennung (Nummer) und Name; fehlt beides (oder nur eine schwache Bezeichnung wie label), zusätzlich bis zu zwei Verweise auf Datensätze, ein Katalogname und das erste Datum; zuletzt #Schlüssel. |
| `immo_gen_labels` | Anzeige-Texte der Verweis- und Katalogspalten einer Zeile |
| `immo_gen_list` | Liste: serverseitig gefiltert, durchsucht, sortiert, seitenweise, mit Anzeige-Texten und Gesamtzahl p: {filter, search, sort, limit, offset, on_date, columns}; p_scope: Ergebnis von immo_gen_user_scope für die Leseaktion |
| `immo_gen_list_columns` | Standard-Listenspalten (höchstens acht): Kennung und Name zuerst, dann Status, Zeitraum, Verweise, Beträge und Daten |
| `immo_gen_literal` | SQL-Literal eines Filterwerts, geprüft gegen den Spaltentyp (IMMO_PARAM mit Feldbezug bei falschem Wert) |
| `immo_gen_lookup` | Verweis-Suche: [{key, label}] für Auswahlfelder; Suchtext, feste Schlüssel (ids), nur aktive und gültige Zeilen p: {search, limit, ids, include_inactive, extra_columns (nur intern)} |
| `immo_gen_mask` | Maskierung vertraulicher Werte (IBAN: erste vier und letzte vier Zeichen) |
| `immo_gen_meta` | Feldbeschreibung einer Tabelle (benutzerunabhängig, stabil); Katalogoptionen stehen getrennt in immo_gen_catalog_options |
| `immo_gen_no_create_tables` | Tabellen, deren Datensätze nur über die Fachfunktion entstehen (Dokumente: Datei, Prüfsumme, Dublette, Aufbewahrung und Zugriffsprotokoll) |
| `immo_gen_order_sql` | Sortierung (Text "name", "-name", "name desc", Objekt {column, dir} oder Liste davon); Spalte aus der Tabelle, Richtung asc oder desc |
| `immo_gen_parent` | Elterntabelle einer reinen Kind-Tabelle: Pflichtverweis mit ON DELETE CASCADE auf eine Nicht-Katalog-Tabelle |
| `immo_gen_payload` | Eingabe prüfen: Nutzlast muss ein Objekt sein |
| `immo_gen_pk_columns` | Primärschlüsselspalten in Schlüsselreihenfolge |
| `immo_gen_poly_scope_expr` | Geltungsbereich polymorpher Bezüge (entity_type und entity_id): je vorhandenem Entitätstyp ein Zweig über den Geltungsbereich der Zieltabelle |
| `immo_gen_prepare_values` | Prüft und normalisiert die Eingabewerte eines Formulars gegen die Spalten der Tabelle. p_op: insert oder update; p_old: bisherige Zeile (jsonb) bei update; p_system_row: Systemzeile (nur wenige Felder änderbar). Ergebnis: Objekt Spalte -> typgerechter Wert. Fehler als IMMO_PARAM / IMMO_REQUIRED / IMMO_READONLY / IMMO_SYSTEM_ROW mit params.field und params.fields. |
| `immo_gen_public_row` | Zeile für die Ausgabe: verborgene Spalten entfernt, vertrauliche Spalten maskiert (ohne Recht party.read_sensitive) |
| `immo_gen_readonly_tables` | Tabellen, die generisch nur gelesen werden: Rechte, Zähler, Protokolle, Ergebnisse der Rechenwerke und der Vorgangsmaschine (Änderungen laufen über die Fachfunktionen mit ihren Sperren und Prüfungen) |
| `immo_gen_record` | Ausgabeform eines Datensatzes: Werte (maskiert), Anzeige-Texte, Kind-Zähler, Anhänge, Rechte, Versionskennung |
| `immo_gen_referrers` | Tabellen, die mit einem Fremdschlüssel auf diese Tabelle zeigen (Kind-Tabellen / Verwendung) |
| `immo_gen_require` | Rechte je Tabelle: Aktion verlangen (irgendein Geltungsbereich genügt); Katalog-Schreibzugriff braucht einen uneingeschränkten Bereich. p_op: read, create, update, delete. Liefert den Geltungsbereich der Aktion. |
| `immo_gen_resolve` | Wandelt Entitätstyp (building) oder Tabellenname (buildings_immo) in einen geprüften Tabellennamen um; sonst IMMO_ENTITY_UNKNOWN |
| `immo_gen_row_expr` | Zeilenbedingung für Lesen und Schreiben: feste Sperren (geheime Einstellungen) und bei eingeschränktem Bereich der Geltungsbereich; NULL = keine Einschränkung |
| `immo_gen_row_key` | Schlüssel einer Zeile (jsonb der Zeile) als Schlüsselwert: Skalar oder Objekt |
| `immo_gen_rules` | Zuordnung Tabellenname (ohne _immo) -> Bereich, Lese- und Schreibaktion; die erste passende Regel (kleinste ord) gilt |
| `immo_gen_save` | Anlegen oder Ändern. p_key NULL = anlegen. Prüft Recht, Geltungsbereich (vorher und nachher), Systemzeile, Version, Werte. |
| `immo_gen_scope_expr` | SQL-Ausdruck "Zeile ist im Geltungsbereich" (Platzhalter $1 = Eigentümer, $2 = Häuser, $3 = Grundstücke als integer[]); NULL, wenn die Tabelle keinen Bezug zu Eigentümer, Grundstück oder Haus hat (dann gilt nur das Recht an sich). Maßgeblich sind die Fremdschlüssel auf owners/buildings/plots (alle vorhandenen Bezüge müssen passen, mindestens einer gesetzt sein), dazu Einheit und Vertrag; ohne eigene Bezüge der erste Fremdschlüssel auf eine Tabelle mit Bezug (Tiefe höchstens drei). |
| `immo_gen_scoped_count` | Zahl der Zeilen einer Tabelle, die eine feste (interne) Bedingung erfüllen, im Geltungsbereich des Benutzers; NULL bei fehlender Tabelle oder Recht |
| `immo_gen_search_columns` | Suchspalten: Textspalten ohne Katalog- und Verweiscodes (bei Katalogen auch code), höchstens acht |
| `immo_gen_search_sql` | Suchbedingung für einen Suchtext (Wörter mit UND; jedes Wort in einer der Suchspalten oder als Schlüssel); NULL ohne Suchtext |
| `immo_gen_shape_ok` | Form eines Datums-, Zeitpunkt- oder Zeitwerts: nur ISO 8601 (unabhängig von der Datumsdarstellung der Sitzung) |
| `immo_gen_table_info` | Bereich, Aktionen und Eigenschaften einer Tabelle (benutzerunabhängig) |
| `immo_gen_table_name` | Kurzname einer Tabelle (aus dem Tabellenkommentar: Text nach "Immo ...:" bis zum ersten Trennzeichen) |
| `immo_gen_translate_error` | Fehlerübersetzung: macht aus Datenbankfehlern verständliche IMMO_*-Fehler (IMMO_* bleiben unverändert) p_op: save, delete, read; p_table: betroffene Tabelle (für Hinweise "wird noch verwendet von") |
| `immo_gen_user_scope` | Sichtbare Eigentümer, Häuser und Grundstücke des Mitarbeiters für eine Aktion; {"all": true} = uneingeschränkt |
| `immo_get_reading_round` | Liefert einen Ablese-Rundgang: alle Zähler mit vorigem Stand, aktuellem Stand und Foto-Vorschlag, dazu die Vorschläge; fehlende Zähler sind sichtbar |
| `immo_guard_charge_change` | Trigger: gebuchte Sollstellungen sind unveränderbar (nur Gegenbuchung), festgeschriebene Zeiträume sind gesperrt (IMMO_CHG_IMMUTABLE, IMMO_PERIOD_CLOSED) |
| `immo_guard_contract_delete` | Trigger: nur Entwürfe und Demo-Verträge sind löschbar |
| `immo_guard_deposit_transaction` | Trigger: Kautionsbuchungen sind unveränderlich und werden nicht gelöscht; Korrekturen nur über eine Gegenbuchung |
| `immo_guard_energy_estimate` | Trigger: Verbrauchsschätzungen bleiben inoffiziell (is_unofficial kann nie false werden) |
| `immo_guard_last_admin` | Trigger: verhindert, dass der letzte uneingeschränkte Administrator entfernt wird |
| `immo_guard_locked_cost_item` | Trigger: Kostenposten im Zeitraum einer festgeschriebenen Abrechnung sind gesperrt (Ausnahme: Sitzungsvariable oserp.allow_locked_write = on) |
| `immo_guard_locked_reading` | Trigger: Ablesungen im Zeitraum einer festgeschriebenen Abrechnung sind unveränderlich (Ausnahme: Sitzungsvariable oserp.allow_locked_write = on; Notiz und Bestätigungsvermerk bleiben änderbar) |
| `immo_guard_locked_settlement` | Trigger: verbietet Schreiben auf festgeschriebene Abrechnungen und ihre Kinder (Ausnahme: Versandstatusfelder laut Argument, Sitzungsvariable oserp.allow_locked_write = on bei Finalisierung und Entsperren) |
| `immo_guard_obligation_record` | Trigger: Erledigungen von Betreiberpflichten sind unveränderlich (Storno nur als neue Zeile) |
| `immo_guard_payment_change` | Trigger: gebuchte Zahlungen sind unveränderbar (Betrag, Datum, Zuordnung) und werden nicht gelöscht; festgeschriebene Zeiträume sind gesperrt |
| `immo_guard_pl_change` | Trigger: manuelle Ergebnisposten und Belegbuchungen in festgeschriebenen Zeiträumen sind gesperrt |
| `immo_guard_rent_increase` | Trigger: ab Versand sind Betrag, Position und Begründung eines Verlangens gesperrt |
| `immo_handover_create` | Immo: Übergabeprotokoll in einer Transaktion (Positionen, Mängel, Zähler, Schlüssel, Meldepflicht) |
| `immo_has_global_admin` | Wahr, wenn es mindestens einen uneingeschränkten Administrator gibt |
| `immo_import_apply` | Übernimmt einen geprüften Importlauf (Vorschau oder Ausführung), ruft die Übernahmefunktion der Zielart auf |
| `immo_import_apply_buildings` | Übernahme der Zielart Häuser (Vorschau oder Anlegen samt Eigentumszuordnung) |
| `immo_import_apply_parties` | Übernahme der Zielart Personen (Person mit Namen, Anschrift und Kontakten) |
| `immo_import_apply_units` | Übernahme der Zielart Einheiten (Einheit und Flächenkennzahlen) |
| `immo_import_batch_get` | Liefert einen Importlauf mit seinen Zeilen, optional nach Zeilenstatus gefiltert |
| `immo_import_building_id` | Findet das Haus zu einem Namen im Rahmen des Importlaufs |
| `immo_import_exists` | Fragt über die Hilfsfunktion der Zielart, ob ein Datensatz bereits im Bestand ist |
| `immo_import_exists_buildings` | Wahr, wenn ein Haus mit diesem Namen oder Code besteht |
| `immo_import_exists_parties` | Wahr, wenn eine Person mit diesem Namen besteht |
| `immo_import_exists_units` | Wahr, wenn die Einheit im Haus bereits besteht |
| `immo_import_kinds` | Liefert die Zielarten des Imports mit Feldern, Schlüsseln und Formaten |
| `immo_import_load` | Lädt Zeilen in einen Importlauf und wandelt sie nach der Zuordnung um (Zahl, Datum, Text) |
| `immo_import_mapping_list` | Listet gespeicherte Spaltenzuordnungen, optional je Zielart |
| `immo_import_mapping_save` | Speichert eine Spaltenzuordnung (Systemvorlagen sind fest) |
| `immo_import_options` | Liefert die wirksamen Optionen eines Importlaufs (Einstellungen, Zuordnung, Lauf) |
| `immo_import_parse_value` | Wandelt einen Rohwert nach der gewählten Umwandlung (Text, Zahl, Datum, Wahrheitswert) um |
| `immo_import_rollback` | Nimmt einen Importlauf zurück: löscht nur selbst angelegte Datensätze; hängt etwas daran, bleibt alles stehen und die Hindernisse werden genannt |
| `immo_import_rollback_buildings` | Entfernt die Eigentumszuordnungen der Häuser eines Importlaufs vor der Rücknahme |
| `immo_import_rollback_units` | Entfernt die Kennzahlen der Einheiten eines Importlaufs vor der Rücknahme |
| `immo_import_start` | Legt einen Importlauf an; dieselbe Datei für dieselbe Zielart liefert den vorhandenen Lauf (Idempotenz) |
| `immo_import_validate` | Prüft die Zeilen eines Importlaufs auf Pflichtfelder, Typen, Kataloge und Dubletten |
| `immo_index_rent` | Immo: Indexmiete aus Basisindex und aktuellem Index mit Schwelle in Prozent oder Punkten, Weitergabeanteil, Sperrfrist und Wirksamkeit; fehlender Monat ergibt NULL und einen Befund |
| `immo_index_value` | Immo: Indexwert eines Monats; fehlt der Monat, NULL (keine Schätzung); Nachfolgerreihen über den Verkettungsfaktor |
| `immo_index_value_save` | Immo Verträge: speichert den Wert einer Indexreihe für einen Monat (Daten, nie im Code); ein fehlender Monat bleibt NULL |
| `immo_insurance_deadlines` | Immo: Versicherungsfristen (Hauptfälligkeit, Kündigungstermin) und Nutzungsanzeige |
| `immo_interest_calc` | Immo Zahlungen: Verzugszinsen kalendertäglich (actual/365) mit wechselndem Basiszins aus der Zeitreihe; liefert Zinsen, Tage und Teilzeiträume |
| `immo_invoice_unit` | Ordnet das Einheitenkürzel einer Rechnungsposition einer Mengeneinheit (Arbeitspreis) oder einem Zeitraum (Grundpreis) zu |
| `immo_is_workday` | Immo: ist der Tag ein Werktag? Samstag nur auf Wunsch; Feiertage aus public_holidays_immo für das Gebiet und alle übergeordneten Gebiete (ohne Gebiet: Wurzelgebiete) |
| `immo_item_amount_on` | Summe der gültigen Vertragspositionen einer Art zum Stichtag (ohne geplante) |
| `immo_kpis` | Immo: Kennzahlen (Brutto- und Nettorendite, Kaufpreisfaktor, Eigenkapitalrendite, Cashflow, Beleihungsauslauf, Schuldendienstdeckung); fehlende Eingaben ergeben null und missing |
| `immo_land_register_read` | Immo: Grundbuchblätter, Eintragungen, Belastungen und Sicherheiten (lesen) |
| `immo_lease_get` | Immo Verträge: der ganze Vertrag in einer Nutzlast (Kopf, Mietdaten, Konditionen, Beteiligte, Gegenstände, Positionen, Staffeln, Indexklauseln, Optionen, Kaution, Miete zum Stichtag, Mieterhöhungen, Kündigungen) |
| `immo_lease_save` | Immo Verträge: speichert den ganzen Vertrag in einem Aufruf, wiederholbar ohne Doppelungen; liefert die Kennungen je Liste und den Prüfstand der Vertragsregeln |
| `immo_ledger_setting` | Immo Zahlungen: Buchungseinstellungen des Eigentümers zum Stichtag (jüngste gültige Zeile) |
| `immo_legal_bool` | Liest einen Rechtsparameter als Wahrheitswert |
| `immo_legal_date` | Liest einen Rechtsparameter als Datum |
| `immo_legal_num` | Liest einen Rechtsparameter als Zahl |
| `immo_legal_param` | Liest einen Rechtsparameter zum Stichtag mit Vererbung von der Gemeinde über Land zum Bund und Abweichungen des Eigentümers |
| `immo_legal_param_list` | Listet die Rechtsparameter einer Region zum Stichtag mit Herkunft und Prüfstand |
| `immo_legal_param_override` | Legt eine Abweichung eines Rechtsparameters mit Pflichtbegründung an (protokolliert) |
| `immo_legal_receipt` | Berechnet den Zugang (legal_receipt_at) nach der Zugangsregel von Nachweis oder Kanal aus Daten und vergleicht mit der Frist; ohne Beleg IMMO_PROOF_MISSING |
| `immo_legal_review_due` | Listet Rechtsparameter, die geprüft werden müssen (ungeprüft oder überfällig) |
| `immo_legal_text` | Liest einen Rechtsparameter als Text |
| `immo_letter_expand` | Setzt Textbausteine (Verweis mit block:) ein, rekursiv; meldet verwendete und fehlende Bausteine |
| `immo_letter_format` | Bereitet einen Wert nach Datentyp des Platzhalters für den Text auf (Datum, Betrag, Prozent, Fläche, Wahrheitswert) |
| `immo_letter_placeholder_codes` | Alle einfachen Platzhalter eines Textes (ohne Bausteinverweise) |
| `immo_letter_recipients` | Empfänger eines Serienbriefs aus einer Auswahl (Haus, Eigentümer, Verträge, Personen); je Vertrag der Hauptmieter, Verträge ohne Mieter werden gemeldet |
| `immo_letter_render_data` | Datenpaket einer Vorlage für Vorschau und Druck: Betreff, Text, nicht aufgelöste Platzhalter, verwendete Bausteine |
| `immo_letter_render_text` | Rendert einen Text: Bausteine einsetzen, Platzhalter ersetzen (HTML-sicher), nicht aufgelöste melden |
| `immo_letter_template_id` | Findet die gültige Vorlage zu Code, Sprache und Eigentümer am Stichtag (Eigentümervorlage vor Systemvorlage) |
| `immo_letter_unresolved` | Platzhalter, die im aktuellen Text eines Schreibens noch stehen |
| `immo_letter_values` | Werte der Platzhalter für eine Sache zum Stichtag aus dem Platzhalterkatalog (Quellpfad); Nicht-Auflösbares bleibt offen, ausdrückliche Werte gehen vor |
| `immo_levenshtein` | Editierabstand zweier kurzer Zeichenfolgen für den unscharfen Abgleich von Zählernummern |
| `immo_liquidity_forecast` | Immo Zahlungen: Liquiditätsvorschau über bis zu 60 Monate aus offenen und künftigen Sollstellungen und erwarteten Einzelposten |
| `immo_listing_energy_disclosure` | Immo: Pflichtangaben der Anzeige zum Energieausweis (§ 87 GEG) und Abbild im Inserat |
| `immo_loan_489_date` | Immo: Kündigungsrecht nach § 489 BGB (zehn Jahre nach vollständigem Empfang in den Lesarten early und strict, Ende der Zinsbindung, variabler Zins); Marktzins nur als Hinweis; Ergebnis ist ein Vorschlag, die Rechtsprüfung bleibt beim Benutzer |
| `immo_loan_balance` | Immo: Restschuld zum Stichtag (Bankstand, tatsächliche Rate oder Plan) |
| `immo_loan_fix_radar` | Immo: Zinsbindungs-Radar (N-12), Darlehen mit Zinsbindungsende in den nächsten Monaten |
| `immo_loan_installment_confirm` | Immo: schreibt eine bestätigte Bankzahlung als tatsächliche Rate (idempotent je Fälligkeit) |
| `immo_loan_interest_year` | Immo: Schuldzinsen eines Jahres je Objekt (Bankbescheinigung vor Zahlungen vor Plan), Gebühren und Disagio |
| `immo_loan_refinance_compare` | Immo: Umschuldungs- und Anschlussvergleich mit Marktzins-Zeitreihe und unverbindlicher Vorfälligkeitsschätzung |
| `immo_loan_schedule` | Immo: Tilgungsplan (Annuität, Raten, endfällig, tilgungsfrei, Sondertilgung, 30/360, act/360, act/365, act/act); tatsächliche Raten ersetzen berechnete; Bankstand als Anker; Zeilen auf Cent gerundet, Summen aus ungerundeten Werten |
| `immo_loan_special_window` | Immo: Sondertilgungsfenster (Rahmen je Kalender- oder Darlehensjahr, genutzt, Rest, Kosten) |
| `immo_loan_split_payment` | Immo: ordnet eine Bankzahlung einer Rate zu und teilt sie in Zins, Tilgung und Gebühr (schreibt nichts) |
| `immo_loan_status` | Immo: Status eines Darlehens (Restschuld, Konditionen, Zinsbindung, Sondertilgung, Sicherheiten, Objektanteile) |
| `immo_loans_overview` | Immo: Darlehensübersicht des Portfolios |
| `immo_local_date` | Kalendertag eines Zeitstempels in der festen Zeitzone der Einstellung send_timezone (Absende- und Zugangsdatum unabhängig von der Serverzeitzone) |
| `immo_management_fee_calc` | Immo Zahlungen: Verwalterhonorar nach Regel des Verwaltungsvertrags (Prozent der Miete, je Einheit, Pauschale) mit Mindest- und Höchstbetrag und Umsatzsteuer |
| `immo_manual_charge_save` | Immo Zahlungen: legt eine manuelle Sollstellung an (Konto und Steuer über die Kontenfindung) |
| `immo_meter_match_device` | Sucht das Gerät zu einer erkannten Zählernummer (exakt, unscharf, mit Kontext); mehrdeutige oder unsichere Treffer liefern kein Gerät, sondern Kandidaten |
| `immo_meter_photo_handover` | Übergabefunktion des Dokumenttyps meter_photo: liefert den Ablesungsvorschlag der Gruppe |
| `immo_meter_photo_proposals` | Übersetzt die Gruppen eines Zählerfotos in Ablesungs-Vorschläge mit Vertrauen; Mehrdeutigkeit wird ein Klärungspunkt; bestätigt wird in P1 |
| `immo_meter_tree` | Zählerbaum ab einer Messstelle oder für alle Wurzeln eines Hauses mit Geräten, Registern und Zuordnungen |
| `immo_meter_tree_node` | Ein Knoten des Zählerbaums mit Gerät, Registern, letztem Stand, Zuordnungen, Verträgen, optional Verbrauch und Kindern (Tiefe höchstens 12) |
| `immo_metric_value` | Wert einer Metrik zum Stichtag; Bezug genau einer von Einheit, Haus, Grundstück, Raum |
| `immo_modernization_calc` | Immo: Modernisierungsumlage einer Wohnung (§ 559 ff. BGB): Anteil, Instandhaltungsabzug, Förderabzug, Satz zum Ankündigungsdatum, Kappung mit Sechsjahresanrechnung, Verzögerung, vereinfachtes Verfahren § 559c und Heizungsersatz § 559e als Vorschlag; auf Wunsch gespeichert |
| `immo_modernization_save` | Immo: speichert eine Modernisierung mit Kostenbelegen und berechnet auf Wunsch die Umlage aller Wohnungen des Hauses |
| `immo_my_permissions` | Liefert die Rechte und Geltungsbereiche des Benutzers |
| `immo_next_number` | Vergibt die nächste lückenlose Nummer eines Nummernkreises (gesperrt, nebenläufig sicher) |
| `immo_note_add` | Legt eine Notiz an einer Sache an (prüft allow_notes, Art und Sichtbarkeit) |
| `immo_note_list` | Notizen einer Sache, angeheftete zuerst; persönliche Notizen nur für den Verfasser |
| `immo_note_update` | Ändert eine Notiz; nur der Verfasser |
| `immo_notes_before_write` | Trigger: pflegt den Volltextindex der Notizen |
| `immo_notice_acknowledge` | Hält die Bestätigung eines Hinweistextes durch den Benutzer fest (idempotent) |
| `immo_notice_date` | Immo Kündigung: frühestes Vertragsende, spätester Zugang für ein gewünschtes Ende, Regelwahl (Wohnraum, Geschäftsraum, Pacht, Sonderkündigung), Karenztag und Samstagsregel nach Regeldatensatz, vertragliche Fristen, Mindestlaufzeit |
| `immo_notice_get` | Liefert die zum Stichtag gültigen Hinweistexte mit Bestätigungsstand |
| `immo_number_counter_key` | Bildet den Zählerschlüssel eines Nummernkreises nach Rücksetzmodus |
| `immo_number_format` | Setzt Muster und laufende Nummer zu einer Nummer zusammen |
| `immo_number_pattern_check` | Prüft ein Nummernmuster auf Platzhalter und Rücksetzmodus |
| `immo_number_preview` | Berechnet die nächste Nummer, ohne sie zu vergeben |
| `immo_number_range` | Findet den gültigen Nummernkreis für Code, Eigentümer und Datum |
| `immo_number_range_list` | Listet die Nummernkreise mit Muster, Zählerstand und Vorschau |
| `immo_number_range_save` | Legt einen Nummernkreis an oder ändert ihn (Muster geprüft, Startwert) |
| `immo_obligation_record` | Immo: Erledigung einer Betreiberpflicht, führt Fälligkeit nach, optional Auftrag bei Mängeln |
| `immo_obligations_due` | Immo: Pflichtenkalender (überfällig, fällig, anstehend) nach Fälligkeitsart der Pflichtart; schreibt nichts |
| `immo_ok` | Einheitlicher Erfolgsrückgabewert der API-Funktionen: {ok: true} zusammengeführt mit dem Nutzinhalt |
| `immo_open_items` | Immo Zahlungen: offene Posten mit Alter, Mahnstufe, Summen je Vertrag und Alterungsliste |
| `immo_own_use_rent_check` | Immo: Entgeltlichkeit bei verbilligter Vermietung, § 21 Abs. 2 EStG, gegen die ortsübliche Miete |
| `immo_owner_statement_create` | Immo Zahlungen: Eigentümerabrechnung (Einnahmen, Kosten, Honorar, Auszahlung) als Entwurf, ersetzt einen vorhandenen Entwurf desselben Zeitraums |
| `immo_owner_visible` | Pflichtweg der Rechteprüfung: darf der Mitarbeiter Daten dieses Eigentümers sehen (offener Mandant ohne Geltungsbereiche = alle, sonst nur laut Geltungsbereich; gleiche Regel wie immo_user_can) |
| `immo_p1_band_rule` | Gemeinsamer Rumpf der Bandbreitenregeln: Grenzen (min, max, metric) stehen als Daten in der Regelzeile, ohne Pflege ist die Regel aus |
| `immo_p1_calibration_end` | Ende der Eichfrist eines Geräts: gespeichert oder Ende des Kalenderjahres von Eichjahr plus Frist (Gerät oder Gerätetyp) |
| `immo_p1_chargeable` | Abrechnungsgerüst: Darf die Kostenart diesem Vertrag in Rechnung gestellt werden? o_reason: not_allocable_residential, not_allocable_commercial, not_agreed |
| `immo_p1_consumption_safe` | Verbrauch einer Messstelle ohne Rohfehler (Fehlercode im Ergebnis; negativer Rest wird als Befund gemeldet) |
| `immo_p1_ct_allocable` | Abrechnungsgerüst: Ist eine Kostenart für irgendeine Nutzungsklasse umlagefähig (Katalogkennzeichen oder Sonderregel cost_type_rules_immo)? |
| `immo_p1_degree_weight` | Gradtagsgewicht eines Zeitraums für die Aufteilung ohne Zwischenablesung (§ 9b Abs. 2 HeizkostenV) |
| `immo_p1_distribute_cost_type` | Abrechnungsgerüst: verteilt eine Kostenart (Direktstücke, Regelfenster, Regelteile mit Vorwegabzug und Rest; ohne Regel Voreinstellung der Kostenart oder gesetzlicher Flächenschlüssel; IMMO_NO_RULE ohne Möglichkeit) |
| `immo_p1_distribute_direct` | Abrechnungsgerüst: Direktzurechnung eines Betrags an eine Einheit: die Nutzer der Einheit tragen nach Tagen ihrer Nutzung im Zeitraum (Vermieterseite: Leerstand, Eigennutzung) |
| `immo_p1_distribute_part` | Abrechnungsgerüst: Verteilung eines Regelteils: Teilbetrag p_slice nach den Schlüsselwerten der Mieterzeilen im Fenster. Rückgabe: {assigned, landlord_side} |
| `immo_p1_distribute_resale` | Abrechnungsgerüst: Weiterberechnung eines Zählerverbrauchs mit Preisbildung (Durchschnittspreis oder fester Tarif, gedeckelt auf den Durchschnittspreis) |
| `immo_p1_emit_lines` | Abrechnungsgerüst: Zeilen einfügen: Beträge je Zeile auf den Rundungsmaßstab; im gesetzlichen Profil wird der Rundungsrest der größten Zeile zugeschlagen (Summe der Zeilen = Teilbetrag). p_rows ist eine JSON-Liste roher Zeilen. Rückgabe: Summe der eingefügten Beträge. |
| `immo_p1_finding_add` | Abrechnungsgerüst: Befund der Berechnung ablegen (Daten für die Regelfunktionen; siehe settlement_calc_findings_immo) |
| `immo_p1_fmt` | Abrechnungsgerüst: Zahl für Erläuterungstexte (Dezimalkomma, ohne Tausendertrennung) |
| `immo_p1_group_buildings` | Abrechnungsgerüst: Häuser des Abrechnungskreises im Zeitraum (Mitglied als Haus oder Haus einer Mitgliedseinheit) |
| `immo_p1_group_plots` | Abrechnungsgerüst: Grundstücke des Abrechnungskreises im Zeitraum |
| `immo_p1_group_points` | Abrechnungsgerüst: Messstellen im Umfang des Abrechnungskreises (Einheit, Haus, Grundstück oder Abrechnungskreis) |
| `immo_p1_group_units` | Abrechnungsgerüst: Einheiten eines Abrechnungskreises an einem Stichtag (Mitglied als Einheit, Haus oder Grundstück, Einheit und Mitgliedschaft gültig) |
| `immo_p1_group_units_in` | Abrechnungsgerüst: Einheiten, die irgendwann im Zeitraum zum Abrechnungskreis gehören |
| `immo_p1_heat_bucket` | Hilfsfunktion der Heiz- und Warmwasserabrechnung (Schritt 5), siehe immo_p1_step_heating |
| `immo_p1_heat_cfg` | Heizungskonfiguration der Abrechnung (Anlage des Gebäudes, gültig im Zeitraum) |
| `immo_p1_heat_cons` | Hilfsfunktion der Heiz- und Warmwasserabrechnung (Schritt 5), siehe immo_p1_step_heating |
| `immo_p1_heat_emit` | Hilfsfunktion der Heiz- und Warmwasserabrechnung (Schritt 5), siehe immo_p1_step_heating |
| `immo_p1_heat_exempt11` | Ausnahme nach § 11 HeizkostenV: Prüft, ob der Ausnahmecode die Pflicht zur verbrauchsabhängigen Abrechnung aufhebt |
| `immo_p1_heat_fuel_energy` | Hilfsfunktion der Heiz- und Warmwasserabrechnung (Schritt 5), siehe immo_p1_step_heating |
| `immo_p1_heat_point_total` | Hilfsfunktion der Heiz- und Warmwasserabrechnung (Schritt 5), siehe immo_p1_step_heating |
| `immo_p1_heat_split` | Hilfsfunktion der Heiz- und Warmwasserabrechnung (Schritt 5), siehe immo_p1_step_heating |
| `immo_p1_heat_stock_adjust` | Bestandsausgleich bei Öl und Pellets: Verbrauch = Anfangsbestand + Zukauf - Endbestand, bewertet zum Preis |
| `immo_p1_heating_applies` | Abrechnungsgerüst: Sind Heiz- und Warmwasserkosten des Abrechnungskreises nach der HeizkostenV zu verteilen? Gilt, solange keine Heizungskonfiguration die Anwendung ausschließt (heizkostenv_applies = false mit Ausnahmetatbestand). Ohne Konfiguration gilt die Verordnung als anwendbar. Stichtag ist das Ende des Zeitraums. |
| `immo_p1_is_heating_cost_type` | Abrechnungsgerüst: Ist die Kostenart eine Heiz-/Warmwasserkostenart (Heizkostenrolle oder Abrechnungsart Heizung)? |
| `immo_p1_key_metric` | Abrechnungsgerüst: Kennzahlwert für den Schlüssel; Abrechnungsfläche und beheizte Fläche fallen ohne eigenen Wert auf Wohn-, dann Nutzfläche zurück |
| `immo_p1_last_tariff_check` | Letzter Tarifcheck eines Liefervertrags |
| `immo_p1_legal_num` | Abrechnungsgerüst: Rechtsparameter als Zahl; fehlt der Wert, wird nichts angenommen (IMMO_LEGAL_PARAM_MISSING) |
| `immo_p1_num` | Liest eine Zahl aus der API-Nutzlast (Komma oder Punkt); falscher Typ ergibt IMMO_PARAM statt eines Rohfehlers |
| `immo_p1_part_keys` | Abrechnungsgerüst: Schlüsselwerte je Mieterzeile für einen Regelteil. Rückgabe: tenant_id (NULL = Allgemeinverbrauch, trägt der Vermieter), kd = Schlüsselwert, tnum/tden = Zeiteinheiten der Nutzung und des Fensters. Zeitgewichtet (time_weighted): kd = Summe Wert mal Zeiteinheiten der Segmente; sonst fester Einheitenwert, aufgeteilt auf die Nutzer der Einheit nach Tagen. Leerstand und Eigennutzung (Vermieterseite) tragen mit (landlord_bears) oder bleiben aus dem Schlüssel (spread_to_tenants). |
| `immo_p1_period` | Zeitraum aus dem Prüfkontext (from, to); ohne Angabe das vorige Kalenderjahr |
| `immo_p1_plaus_severity` | Schwere einer Verbrauchs-Plausibilitätsregel zum Stichtag (aus den Daten, sonst Hinweis) |
| `immo_p1_point_code_rule` | Gemeinsamer Rumpf der Regeln, die einen Befundcode der Verbrauchsberechnung einer Messstelle ausweisen |
| `immo_p1_point_of` | Bestimmt die Messstelle eines Aufrufs aus meter_point_id, register_id oder point_id (für die Rechteprüfung) |
| `immo_p1_reading_context` | Lage einer Ablesung in der Reihe: übersprungen, Vorgänger, mittlerer Tagesverbrauch zuletzt und bisher (Grundlage der Ablesungsregeln) |
| `immo_p1_rule_at` | Abrechnungsgerüst: gültige Verteilregel (ohne Folgeregel) einer Kostenart an einem Tag: Profil, dann Geltungsbereich (Haus vor Abrechnungskreis vor Grundstück), dann neuester Beginn |
| `immo_p1_rule_findings` | Abrechnungsgerüst: Befunde des Rechenwegs zu einem Regelcode (Befundcode in Großbuchstaben mit Bindestrich) als Antwort einer Prüfregel |
| `immo_p1_scope` | Geltungsbereich (Eigentümer, Haus, Grundstück) einer Entität des Bereichs Zähler und Abrechnung für die Rechteprüfung der API |
| `immo_p1_scope_factor` | Abrechnungsgerüst: Faktor der Teilnahme einer Einheit am Regelteil (Scopes): keine Zeile = 1, nicht einbezogen = 0, sonst der Faktor; genauester Treffer gewinnt |
| `immo_p1_step_co2` | Abrechnungsschritt 6: CO2-Kostenaufteilung nach CO2KostAufG (Einstufung, Vermieteranteil, Mieteranteil als Zeilen, Pflichtangaben in settlement_co2_immo, Befunde) |
| `immo_p1_step_consumption` | Schritt 3: Verbrauch je Messstelle und Segment (Zwischenablesung, sonst zeitanteilig) |
| `immo_p1_step_costs` | Schritt 4: Kosten aus Belegen mit Leistungszeitraum-Abgrenzung, Umlagefähigkeit und Aufteilungen je Kostenart |
| `immo_p1_step_distribute` | Abrechnungsgerüst Schritt 7: Verteilung der Nicht-Heizkosten nach Schlüsseln; überspringt Heizkostenarten und bereits verteilte Kostenarten |
| `immo_p1_step_frame` | Schritt 1: Rahmen (Abrechnung, Sperre, Zeitraum, Profil, Frist) und Löschen der abgeleiteten Zeilen |
| `immo_p1_step_heating` | Schritt 5 der Abrechnung: Heiz- und Warmwasserkosten nach HeizkostenV (§§ 7 bis 9b, 12), schreibt Zeilen, Kürzungen, Befunde und Rechenweg |
| `immo_p1_step_segments` | Schritt 2: Segmente und Mieterzeilen (Nutzungsabschnitte je Einheit); Handfelder bleiben beim Neuberechnen erhalten |
| `immo_p1_step_tenants` | Abrechnungsgerüst Schritt 8: Handkorrekturen, Vorauszahlungen, Saldo, Kappung nach Abrechnungsfrist, Lohnanteil nach § 35a, CO2-Felder |
| `immo_p1_time_units` | Abrechnungsgerüst: Zeiteinheiten eines Zeitraums nach Zeitbasis: Tage, ganze Monate (Teilmonate anteilig nach Tagen) oder halbe Monate (je Monat auf 0,5 gerundet) |
| `immo_p1_totals_update` | Abrechnungsgerüst: schreibt Vorwegabzug, Vermieter- und Mieteranteil einer Kostenart aus den Zeilen in die Kostensummen |
| `immo_p1_unit_user` | Abrechnungsgerüst: Nutzer einer Einheit an einem Tag: ausdrückliche Belegung, sonst belegender Vertrag, sonst Leerstand (gleiche Rangfolge wie immo_unit_status). o_kind ist die Empfängerart der Abrechnung (tenant, owner_use, vacancy, free_use, third), abgeleitet aus dem Belegungszustand. |
| `immo_p1_usage_class` | Abrechnungsgerüst: Nutzungsklasse eines Vertrags (Mietvertragskopf, sonst nach Vertragsart) |
| `immo_p1c_active_contracts` | Laufende Lieferverträge einer Auswahl im Geltungsbereich des Benutzers |
| `immo_p1c_chk` | Prüft, ob ein Code im Katalog steht, sonst IMMO_PARAM (nur Kataloge dieses Pakets) |
| `immo_p1c_contract_building` | Haus eines Liefervertrags über seine Messstellen |
| `immo_p1c_flag` | Hinweis des Tarifchecks mit Schwere aus der Datenzeile der Plausibilitätsregel |
| `immo_p1c_num` | Zahl aus einer Nutzlast; falscher Typ ergibt IMMO_PARAM statt eines Rohfehlers |
| `immo_p1c_party_name` | Name einer Partei am Stichtag |
| `immo_p1c_per_year` | Zahl der Zahlungen oder Preisstufen je Jahr aus den Monaten des Intervalls; einmalig und nach Nutzung: NULL |
| `immo_p1c_point_building` | Haus einer Messstelle (direkt oder über die Einheit) |
| `immo_p1c_reminder_item` | Erinnerung zu einem Liefervertrag im Format der Sammelstelle |
| `immo_p1c_rule_param` | Zahl aus den Parametern einer Empfehlungsregel |
| `immo_p1c_unit_factor` | Wie viele Einheiten p_from gehen auf eine Einheit p_to (gleiche Grösse laut measure_units_immo); sonst NULL |
| `immo_p1c_urlenc` | Prozentkodierung nach RFC 3986 (UTF-8; nur Buchstaben, Ziffern und - _ . ~ bleiben), für Vergleichsportal-Links |
| `immo_p1g_cost_sums` | Summe der anteilig auf den Zeitraum entfallenden Posten je Kostenart (Tagesanteil des Leistungszeitraums) |
| `immo_p1g_deadline_light` | Ampel einer Abrechnung nach Frist: ok, soon, overdue, done |
| `immo_p1g_deadline_rows` | Fristen-Ampel je Mieterzeile: Abrechnungsfrist, Zugang, Einwendungsfrist, Verjährung |
| `immo_p1g_excused` | Ausnahme "Verspätung nicht zu vertreten" für den Mieter bestätigt (Befund SETTLEMENT-DEADLINE-EXCEEDED, bestätigt)? |
| `immo_p1g_group_items` | Posten des Abrechnungskreises im Zeitraum (direkt am Kreis, an einem Haus, Grundstück oder einer Einheit des Kreises), ohne stornierte |
| `immo_p1g_head` | Kopfzeile einer Abrechnung als JSON (ohne Momentaufnahme) |
| `immo_p1g_input_stamp` | Jüngster Änderungszeitpunkt der Eingaben einer Abrechnung (Kosten, Zähler, Verträge); Vergleich mit dem Berechnungszeitpunkt erkennt veraltete Berechnungen |
| `immo_p1g_locked_for_item` | Ist die Abrechnung "wirksam" festgeschrieben (gesperrt und weder ersetzt noch storniert)? |
| `immo_p1g_locked_for_reading` | Kennung der wirksam festgeschriebenen Abrechnung, in deren Zeitraum (ab Vortag des Beginns) die Ablesung einer Messstelle fällt, sonst NULL |
| `immo_p1g_owner_bank` | Bankverbindung des Eigentümers (Zweck Miete) für das Mieterblatt |
| `immo_p1g_prepay_rows` | Vorschlag der neuen Vorauszahlung je Mieterzeile: ein Zwölftel der auf das Jahr gerechneten Kosten, Rundung (Schritt und Art) aus Einstellungen, Wirksamkeit aus dem Rechtsparameter immo.560.effective_month_offset, Begründungstext |
| `immo_p1g_reason_check` | Mindestlänge der Begründung (Einstellung der Rechtsprüfung) |
| `immo_p1g_receipt_date` | Zugangstag aus der Zugangsregel (Daten: Kanal, Nachweis, receipt_rule_params): Werktage nach Absendung oder Tag laut Nachweis; NULL = nicht belegbar |
| `immo_p1g_send_deadline` | Frist "Abrechnung versenden" anlegen (einmal je Abrechnung) |
| `immo_p1g_settlement` | Abrechnung laden oder IMMO_NOT_FOUND |
| `immo_p1g_settlement_lock` | Abrechnung laden und die Zeile für die Dauer der Transaktion sperren (Schreibvorgänge je Abrechnung laufen nacheinander) oder IMMO_NOT_FOUND |
| `immo_p1g_sheet_one` | Mieterblatt einer Mieterzeile: Absender, Empfänger, Zeitraum, Kostenarten mit Schlüssel und Anteil, Heizung, CO2, § 35a, Vorauszahlungen, Ergebnis, Bank, Fristen, Hinweise, Formprüfung |
| `immo_p1g_snapshot_hash` | Hash über Kopf, Zeilen und Momentaufnahme der Parameter |
| `immo_p1g_tenant_relevant` | Ist die Mieterzeile eine Zeile, für die eine Mieterabrechnung zuzustellen ist (nicht Vermieteranteil, mit Vertrag)? |
| `immo_p1i_check` | Prüft Recht und Geltungsbereich einer Abrechnungs-Aktion für jeden Verweis (Eigentümer, Haus, Grundstück) einzeln |
| `immo_p1i_need_int` | Liest eine Pflichtangabe als ganze Zahl oder meldet IMMO_PARAM |
| `immo_p1i_object` | Lehnt Nutzlasten ab, die kein JSON-Objekt sind |
| `immo_p1i_scope` | Leitet den Geltungsbereich (Eigentümer, Haus, Grundstück) einer API-Anfrage der Abrechnung aus den Verweisen der Nutzlast ab |
| `immo_p2_add_months` | Immo P2: Monate addieren, Tag auf das Monatsende des Zielmonats gekürzt |
| `immo_p2_alloc` | Immo Regeln: die Umlageberechnung zu einer Mieterhöhung wegen Modernisierung |
| `immo_p2_area` | Immo P2: Fläche des Vertragsgegenstands (Angabe am Gegenstand, sonst Wohnfläche der Einheit) |
| `immo_p2_cap_for` | Immo P2: Eckdaten der Kappungsgrenze für einen Wirksamkeitstermin (Ausgangsmiete am Tag vor Wirksamkeit minus 36 Monate, Satz, Höchstmiete) |
| `immo_p2_chk_date` | Immo P2: begrenzt Stichtage auf die Jahre 1900 bis 2200 (Schutz vor Rechenlast durch absurde Daten) |
| `immo_p2_contract` | Immo P2: Vertragszeile lesen, sonst IMMO_CONTRACT_NOT_FOUND |
| `immo_p2_deposit_effect` | Immo Kaution: Wirkung einer Buchung auf den Bestand (Vorzeichen aus der Buchungsart, Korrektur hebt die Originalbuchung auf) |
| `immo_p2_deposit_refresh` | Immo Kaution: zieht den Status der Kaution nach einer Buchung nach |
| `immo_p2_fi` | Immo Regeln: baut einen Befund (Meldung, Einzelheiten, Fingerabdruck) im Format der Prüfmaschine |
| `immo_p2_first_of` | Immo P2: Erster Tag des Monats |
| `immo_p2_grid_next` | Immo Kündigung: erster Termin des Kündigungsrasters (Monats-, Quartals-, Halbjahres-, Jahresende, fester Tag) am oder nach dem Tag |
| `immo_p2_increase_options` | Immo P2: Rechenkern der Erhöhungsmöglichkeiten nach § 558 BGB; ohne Suche nach dem besseren späteren Zeitpunkt für Sammelauswertungen |
| `immo_p2_index_effective` | Immo P2: Wirksamkeitstermin einer Indexanpassung nach der Regel der Klausel, bei Wohnraum mindestens nach § 557b Abs. 3 BGB |
| `immo_p2_last_of` | Immo P2: Letzter Tag des Monats |
| `immo_p2_latest_receipt` | Immo Kündigung: spätester Zugang für ein Vertragsende bei einer Frist in Monaten (rückwärts gerechnet) |
| `immo_p2_monthly` | Immo P2: Betrag einer Position auf den Monat umgerechnet (Halbjahr, Vierteljahr, Jahr) |
| `immo_p2_net_rent_on` | Immo P2: Nettokaltmiete eines Vertrags am Tag als Monatsbetrag, ungerundet |
| `immo_p2_nth_workday` | Immo Kündigung: n-ter Werktag ab dem Monatsersten (Samstag zählt oder nicht, Feiertage des Gebiets) |
| `immo_p2_pj_num` | Immo P2: liest eine Zahl aus einer Nutzlast; ungültige Werte ergeben einen Eingabefehler |
| `immo_p2_region_of_contract` | Immo P2: Gebiet des Vertragsgegenstands |
| `immo_p2_region_of_unit` | Immo P2: Gebiet (Gemeinde des Hauses, sonst Bund) einer Einheit für die Vererbung der Rechtsparameter |
| `immo_p2_rem_horizon` | Immo Erinnerungen: Vorlauf in Tagen aus dem Filter (horizon_days) oder der Einstellung |
| `immo_p2_rem_item` | Immo Erinnerungen: baut eine Erinnerung zu einem Vertrag im Format der Sammelstelle |
| `immo_p2_rem_scope` | Immo Erinnerungen: Verträge der Einnahmenseite (Miete, Pacht), laufend oder gekündigt, im Geltungsbereich des Filters |
| `immo_p2_req_int` | Immo API: Pflichtangabe ganze Zahl aus der Nutzlast |
| `immo_p2_ri` | Immo P2: Erhöhungsvorgang lesen, sonst IMMO_RENT_INCREASE_NOT_FOUND |
| `immo_p2_ri_date` | Immo Regeln: Stichtag der Rechtswerte eines Verlangens (Wirksamkeit, Versand, Entwurf, sonst heute) |
| `immo_p2_ri_deadlines` | Immo P2: legt die Fristen (Zustimmung, Klage) eines versandten Verlangens als Fristen-Einträge an |
| `immo_p2_ri_open` | Immo Regeln: wahr, solange das Verlangen nicht wirksam, zurückgenommen oder ersetzt ist |
| `immo_p2_ri_receipt` | Immo Regeln: Zugangstag eines Verlangens für die Fristrechnung |
| `immo_p2_ri_set_receipt` | Immo P2: hält den Zugang fest (letzter Zugang zählt) und rechnet die Fristen aus dem tatsächlichen Zugang neu |
| `immo_p2_ri_status` | Immo P2: Status eines Erhöhungsvorgangs setzen |
| `immo_p2_save_row` | Immo Verträge: speichert eine Zeile einer erlaubten Vertragstabelle aus einer Nutzlast; nur vorhandene Spalten, nie id oder Prüfspalten |
| `immo_p2_tenants` | Immo P2: Mieter eines Vertrags am Tag (Hauptmieter und Mitmieter) als Empfänger eines Verlangens |
| `immo_p2_term` | Immo Kündigung: liest die Kündigung oder wirft termination_not_found |
| `immo_p2_term_resid` | Immo Regeln: wahr bei Kündigung eines Wohnraummietvertrags |
| `immo_p2_unit_of` | Immo P2: Haupteinheit des Vertrags am Tag |
| `immo_p3_arrears` | Immo Zahlungen: Rückstand eines Vertrags in Monatsmieten und Prüfung der Kündigungsschwellen (§ 543 Abs. 2 Nr. 3, § 569 Abs. 3 BGB) |
| `immo_p3_assert_bank_free` | Immo Zahlungen: verhindert die Doppelbuchung eines Bankumsatzes (cleared, Hauptbuchverknüpfung oder schon zugeordnet), auch über Verträge hinweg |
| `immo_p3_assert_bank_owner` | Immo Zahlungen: prüft, dass das Bankkonto des Umsatzes zum Eigentümer des Vertrags gehört (wenn Konten hinterlegt sind) |
| `immo_p3_assert_ref` | Immo Zahlungen: prüft einen Verweis auf Eigentümer, Haus oder Vertrag (NULL erlaubt, unbekannt ergibt IMMO_NOT_FOUND) |
| `immo_p3_bank_finalize` | Immo Zahlungen: schließt den Bankumsatz ab (cleared, match_status booked) oder öffnet ihn wieder |
| `immo_p3_base_rate` | Immo Zahlungen: Basiszinssatz am Tag (jüngster Satz der Zeitreihe market_rates_immo, base_rate) |
| `immo_p3_bigints` | Immo Zahlungen: liest eine Liste ganzer Zahlen aus der API-Nutzlast; falscher Typ ergibt IMMO_PARAM |
| `immo_p3_check` | Immo Zahlungen: prüft Recht und Geltungsbereich anhand von Vertrag, Zahlung, Sollstellung, Mahnung oder Eigentümer der Nutzlast, sonst das globale Recht |
| `immo_p3_contract_label` | Immo Zahlungen: Anzeigename des Schuldners eines Vertrags (Vertragsparteien ohne Eigentümer) |
| `immo_p3_debtor_consumer` | Immo Zahlungen: ist der Schuldner Verbraucher (Wohnraum oder natürliche Person), maßgeblich für den Zinssatz nach § 288 BGB |
| `immo_p3_default_start` | Immo Zahlungen: Beginn des Verzugs einer Sollstellung (Tag nach Fälligkeit; Abrechnungsergebnis 30 Tage nach Zugang) oder Sperrgrund (strittig, gestundet, Zugang unbekannt) |
| `immo_p3_designation` | Immo Zahlungen: Tilgungsbestimmung aus dem Verwendungszweck (Monat und Jahr, Kaution, Abrechnung, Mahnkosten, Zinsen) |
| `immo_p3_finding` | Immo Zahlungen: baut einen einzelnen Prüfbefund als Array für die Regelfunktionen |
| `immo_p3_framework` | Immo Zahlungen: Kontenrahmen aus defaults.coa (skr03, skr04) oder NULL |
| `immo_p3_interest_rule` | Immo Zahlungen: Verzugszins-Regel (Verbraucher 5, sonst 9 Prozentpunkte über dem Basiszins) zum Stichtag |
| `immo_p3_is_residential` | Immo Zahlungen: handelt es sich um Wohnraum (Gebühren, Pauschale, Kündigungsschwelle) |
| `immo_p3_landlord_shares` | Immo Zahlungen: Vermieteranteile aus festgeschriebenen Abrechnungen (Leerstand, Eigennutzung, CO2, nicht umlagefähig) als Auskunft zur Ergebnisrechnung, nie zusätzlich in der Summe |
| `immo_p3_learn` | Immo Zahlungen: legt ein Zahler-Konto (IBAN) an oder zählt den Treffer, damit der Zahler künftig erkannt wird |
| `immo_p3_loan_interest_rows` | Immo Zahlungen: Schuldzinsen aus Darlehen je Objektanteil (immo_loan_interest_year, abziehbarer Anteil, zeitanteilig); entfällt, wo manuelle Posten, Belegbuchungen oder Zahlungen derselben Kategorie vorliegen |
| `immo_p3_next_beleg` | Immo Zahlungen: nächste fortlaufende Belegnummer des Geldkontos im Jahr (Portierung von nextBelegnummer, mit Sperre je Konto und Jahr) |
| `immo_p3_norm_iban` | Immo Zahlungen: IBAN ohne Leerzeichen in Großbuchstaben |
| `immo_p3_num` | Immo Zahlungen: liest eine Dezimalzahl aus der API-Nutzlast; falscher Typ ergibt IMMO_PARAM statt eines PostgreSQL-Rohfehlers |
| `immo_p3_open_transactions` | Immo Zahlungen: noch nicht gebuchte Umsätze der Bankkonten, die für den Abgleich vorgesehen sind |
| `immo_p3_period_locked` | Immo Zahlungen: ist der Tag für den Eigentümer festgeschrieben und die Sperre aktiv (ledger_settings_immo.enforce_period_lock) |
| `immo_p3_pl_rows` | Immo Zahlungen: Zeilen der Ergebnisrechnung aus genau einer Quelle je Geschäftsvorfall (Zahlungszuordnungen für Ist, Sollstellungen für Soll) plus manuelle Posten und Belegbuchungen ohne Doppelzählung |
| `immo_p3_pl_sum` | Immo Zahlungen: verdichtet die Zeilen zu Kategorien und Summen (Ertrag, Aufwand, Durchlaufposten, Gewinn) |
| `immo_p3_plan_from_lines` | Immo Zahlungen: Zahlungsplan aus ausdrücklich gewählten Sollstellungen, Rest als Guthaben, offen oder abgelehnt |
| `immo_p3_post_part` | Immo Zahlungen: legt Zahlung, Zuordnungen und Hauptbuchbuchung (gl, acc_trans, Verknüpfung zum Umsatz) an; Summe je Beleg null |
| `immo_p3_region` | Immo Zahlungen: Gebietskürzel der Feiertage aus der Einstellung default_region_code |
| `immo_p3_require_owner` | Immo Zahlungen: liest den Pflicht-Eigentümer aus der Nutzlast (fehlt: IMMO_PARAM, unbekannt: IMMO_NOT_FOUND) |
| `immo_p3_tax_year` | Immo Zahlungen: Steuerjahr der Zuordnung nach der Zehn-Tage-Regel (§ 11 EStG, Parameter tax.cash_window_days) |
| `immo_p4_asset_units` | Versorgte Einheiten einer Anlage speichern (je Zeile Einheit oder das ganze Haus) |
| `immo_p4_bucket` | Stufe des Vorlaufs einer Empfehlungsregel (kleinste erreichte Stufe aus lead_schedule_days) |
| `immo_p4_check` | Recht für die Aktion mit dem Geltungsbereich der Nutzlast und der betroffenen Zeile prüfen |
| `immo_p4_days360` | Zinstage nach der deutschen Methode 30/360 |
| `immo_p4_depr_line` | Immo: Jahresbetrag einer Abschreibungsbasis mit Lauf über die Vorjahre (linear, degressiv, Nutzungsdauer, Sonder-AfA, sofort, Pool) |
| `immo_p4_depr_rate` | Immo: Abschreibungssatz einer Basis (eigener Satz, Regelzeile nach Fertigstellungsjahr, F-34) |
| `immo_p4_expenditure_year` | Jahresbetrag eines Erhaltungsaufwands (sofort oder verteilt nach § 82b EStDV) |
| `immo_p4_feature_table` | Merkmalstabelle zum Geltungsbereich (building, unit, plot) |
| `immo_p4_fi` | Hilfe der Prüfregeln: Befund-Eintrag mit Meldung, Einzelheiten und Fingerabdruck |
| `immo_p4_finding_of` | Hilfe der Prüfregeln: einzelner Befund als jsonb |
| `immo_p4_kpi_flag` | Empfehlungs-Hilfe: Häuser eines Eigentümers, deren Kennzahlenmarke (immo_kpis.flags) gesetzt ist |
| `immo_p4_loan_owner` | Eigentümer des Darlehensvertrags (für Rechtsparameter und Rechteprüfung) |
| `immo_p4_loan_term` | Gültiger Konditionsabschnitt eines Darlehens zum Stichtag |
| `immo_p4_num` | Sicherer Leser für Zahlen in Nutzlasten (falscher Typ ergibt IMMO_PARAM) |
| `immo_p4_obj` | Liefert die Nutzlast ohne das Feld action; wirft IMMO_PARAM, wenn die Nutzlast kein Objekt ist |
| `immo_p4_obl_item` | Hilfe der Prüfregeln: Pflicht mit Fälligkeit aus dem Pflichtenkalender |
| `immo_p4_obl_rec` | Hilfe der Empfehlungen: Pflichten eines Eigentümers in den gewünschten Zuständen |
| `immo_p4_owner_buildings` | Gebäude eines Eigentümers aus Eigentum und Erwerb, ohne Eigentümer alle |
| `immo_p4_pdate` | Rechtsparameter als Datum zum Stichtag |
| `immo_p4_pnum` | Rechtsparameter als Zahl zum Stichtag (aus legal_params_immo, nie aus dem Code); fehlt er, NULL |
| `immo_p4_preq` | Rechtsparameter als Zahl; fehlt der Wert zum Stichtag, wirft die Funktion IMMO_LEGAL_PARAM_MISSING |
| `immo_p4_preq_text` | Rechtsparameter als Text; fehlt der Wert zum Stichtag, wirft die Funktion IMMO_LEGAL_PARAM_MISSING |
| `immo_p4_ptext` | Rechtsparameter als Text zum Stichtag |
| `immo_p4_save_row` | Speichert eine Zeile in einer zugelassenen Tabelle der Domänen 50 und 60 (Einfügen ohne id, Ändern mit id); nur vorhandene Spalten |
| `immo_p4_save_rows` | Speichert mehrere Zeilen mit festem Bezug |
| `immo_p4_scope_of` | Geltungsbereich (Eigentümer, Haus, Grundstück) einer Zeile |
| `immo_p4_scope_refs` | Geltungsbereiche aller Zeilen, auf die eine Nutzlast per Id verweist (Darlehen, Erwerb, Kandidat, Anlage, Inserat und weitere) |
| `immo_p4_scope_row` | Geltungsbereich aus einer Zeile oder Nutzlast, auch über Verweise |
| `immo_p6_int_array` | Liest eine Liste ganzer Zahlen aus der Nutzlast; falsche Typen ergeben IMMO_PARAM |
| `immo_p6_owner` | Eigentümer einer Sache (Dokument, Schreiben, Versand, Klärungspunkt, Frist, Empfehlung, Vorlage, KI-Auftrag) für die Rechteprüfung |
| `immo_p9_building_owner` | Eigentümer eines Hauses am Stichtag (Hilfe der Erinnerungsquellen) |
| `immo_p9b_building_area` | Immo Empfehlungen: Wohnfläche eines Hauses aus den gültigen Flächenwerten der Einheiten |
| `immo_p9b_disposal_scope` | Immo Verkauf: Umfang eines Verkaufs aus Verkaufsprojekt oder Haus, Einheit, Grundstück (mit Eigentümer, Erwerb, Zielpreis, Übergabetermin) |
| `immo_p9b_heaters` | Immo Empfehlungen: Wärmeerzeuger (Anlagengruppe heating mit Leistung in kW) der Häuser eines Eigentümers |
| `immo_p9b_light` | Ampel eines Termins: red überfällig, orange diese Woche, yellow dieser Monat, green später (Grenzen aus den Einstellungen reminder_horizon_week_days und reminder_horizon_month_days) |
| `immo_p9b_rule_param` | Immo Empfehlungen: Parameter einer Empfehlungsregel (params der Regel, sonst Einstellung rec_<regel>_<schlüssel>, sonst NULL) |
| `immo_p9b_scope_units` | Immo Verkauf: alle Einheiten des Verkaufsumfangs zum Stichtag |
| `immo_p9c_contract_buildings` | Immo Regeln: Gebäude eines Mietvertrags über die Objektzuordnung |
| `immo_param_default_json` | Wandelt den Vorgabewert eines Parametertyps in JSON um |
| `immo_param_value_json` | Wandelt den gespeicherten Wert eines Rechtsparameters in JSON um |
| `immo_parse_number` | Liest eine Zahl aus Anzeige oder Beleg (Komma als Dezimalzeichen, mehrfache Punkte als Tausendertrenner); nicht lesbar ergibt NULL |
| `immo_party_address_info` | Anschrift einer Person am Stichtag mit Vollständigkeitsangabe (Straße, Postleitzahl, Ort) |
| `immo_party_channel_save` | Speichert die Kanalvorgabe einer Person (bevorzugt, nur Brief, Einwilligung mit Quelle und Datum) |
| `immo_party_email` | Bevorzugte gültige E-Mail-Adresse einer Person |
| `immo_party_name` | Rechtlicher Name einer Person zum Stichtag |
| `immo_party_retention_horizon` | Berechnet, bis wann Daten einer Person aufbewahrt werden müssen |
| `immo_payment_assign` | Immo Zahlungen: manuelle Zuordnung eines Umsatzes zu einem Vertrag, optional mit gewählten Sollstellungen |
| `immo_payment_book` | Immo Zahlungen: bucht einen Bankumsatz (Plan oder berechnet) als Zahlung mit Zuordnung und Hauptbuch; erneuter Aufruf liefert already_booked |
| `immo_payment_book_multi` | Immo Zahlungen: Sammelzahlung, ein Umsatz wird auf mehrere Verträge verteilt |
| `immo_payment_book_suggestion` | Immo Zahlungen: bucht einen gespeicherten Vorschlag (Zahlung oder Rücklastschrift) |
| `immo_payment_chargeback` | Immo Zahlungen: Rücklastschrift als Zahlung mit negativen Zuordnungen, optional Gebühr als Sollstellung |
| `immo_payment_match` | Immo-API: Erkennung für alle offenen Umsätze {owner_id?, bank_account_id?, from?, to?, limit?}; liefert Vorschläge je Umsatz |
| `immo_payment_plan` | Immo Zahlungen: Verteilung eines Betrags auf offene Sollstellungen nach § 366/367 BGB (Bestimmung, nicht gedeckte Arten des Dritten, Kosten und Zinsen, Fälligkeit, Verzug, Alter; anteilig centgenau), Rest als Guthaben oder offen |
| `immo_payment_plan_cancel` | Immo Zahlungen: hebt einen Plan auf, die Sollstellungen sind wieder mahnfähig |
| `immo_payment_plan_check` | Immo Zahlungen: überwacht laufende Pläne (Raten aus Zahlungen, erfüllt, verfallen bei versäumten Raten; verfallene Pläne geben die Sollstellungen wieder frei) |
| `immo_payment_plan_create` | Immo Zahlungen: legt Ratenplan, Stundung oder Kostenübernahme an; die gedeckten Sollstellungen gelten als gestundet und werden nicht gemahnt |
| `immo_payment_preview` | Immo Zahlungen: Vorschau von Zuordnung und Hauptbuchbeinen ohne zu buchen |
| `immo_payment_reject` | Immo Zahlungen: lehnt einen Vorschlag ab und lernt, dass diese IBAN oder dieser Name nicht zu diesem Vertrag gehört |
| `immo_payment_reverse` | Immo Zahlungen: macht eine Zahlung rückgängig (Gegenbuchung im Hauptbuch, Zuordnungen aufgehoben, Umsatz wieder offen) |
| `immo_payment_suggest` | Immo Zahlungen: Erkennung zu einem Bankumsatz (Referenz, Zahlerkonto, Regel, bekannte IBAN, Name, Name unscharf, Betrag); speichert Vorschläge mit Plan, Vertrauen und Besonderheiten, kennzeichnet sichere Fälle |
| `immo_payments_book_safe` | Immo Zahlungen: bucht alle sicheren Vorschläge (je Umsatz eine Teiltransaktion, wiederholbar ohne Doppelbuchung, Probelauf möglich) |
| `immo_period_close` | Schreibt einen Zeitraum eines Eigentümers fest (Vorschau mit Prüfliste oder Festschreiben); danach sperrt die Periodensperre Sollstellungen und Buchungen im Zeitraum |
| `immo_period_is_closed` | Immo: true, wenn ein festgeschriebener Periodenabschluss den Tag umfasst; Aufruf aus Fachfunktionen oder Triggern |
| `immo_period_reopen` | Immo: öffnet einen festgeschriebenen Zeitraum wieder; Begründung mit mindestens 10 Zeichen Pflicht |
| `immo_period_segments` | Zeitsegmente einer Abrechnungsgruppe (Mieterwechsel, Leerstand, Flächenänderung, Personenwechsel, Zählerstände); mit settlement_id in den Optionen werden sie gespeichert |
| `immo_pj_bigint` | Liest eine ganze Zahl (bigint) aus der API-Nutzlast; falscher Typ ergibt IMMO_PARAM statt eines Rohfehlers |
| `immo_pj_bool` | Liest einen Wahrheitswert aus der API-Nutzlast |
| `immo_pj_date` | Liest ein Datum aus der API-Nutzlast; falscher Typ ergibt IMMO_PARAM |
| `immo_pj_int` | Liest eine ganze Zahl aus der API-Nutzlast; falscher Typ ergibt IMMO_PARAM |
| `immo_pj_text` | Liest einen Text aus der API-Nutzlast (leer gilt als nicht angegeben) |
| `immo_pj_texts` | Liest eine Liste von Texten (JSON-Array) aus der API-Nutzlast; kein Array ergibt IMMO_PARAM |
| `immo_pj_ts` | Liest einen Zeitpunkt aus der API-Nutzlast; falscher Typ ergibt IMMO_PARAM |
| `immo_pl` | Immo Zahlungen: Ergebnisrechnung je Eigentümer (Ist, Soll oder beides) mit Vorjahr und Hochrechnung |
| `immo_platform_api_catalog` | Katalog der API-Aktionen der Plattform (Quelle der Zeilen für api_functions_immo) |
| `immo_platform_selfcheck` | Selbstprüfung: Einstellungen, Regelfunktionen, API-Freigaben, Rechte, Rechtsparameter, Sequenzen und Protokoll-Trigger |
| `immo_plaus_active` | Ist die Plausibilitätsregel als Datenzeile vorhanden, aktiv und am Stichtag gültig? |
| `immo_plaus_threshold` | Schwellenwert einer Plausibilitätsregel aus den Daten (plausibility_rules_immo); NULL, wenn die Regel fehlt oder abgeschaltet ist |
| `immo_plausibility` | Plausibilitätsprüfung eines Gegenstands (Ablesung, Gerät, Messstelle, Liefervertrag, Abrechnung, Haus) über die Rechtsprüfung; Befunde in compliance_findings_immo, ändert nie eine Ablesung |
| `immo_point_consumption` | Verbrauch einer Messstelle im Zeitraum: physisch (Zählwerk, Summenwert, Ereignis, Bestand, skaliert) und virtuell über Terme mit Koeffizient (Rest gleich Hauptzähler minus Unterzähler); negativer Rest nach Regel der Messstelle (IMMO_NEGATIVE_RESIDUAL, Befund oder Kappung) |
| `immo_point_raw_quantity` | Rohmenge eines Zählwerks zwischen Stand am Vortag des Beginns und Stand am Ende (Hilfsfunktion der Verbrauchsberechnung) |
| `immo_posting_resolve` | Immo Zahlungen: Kontenfindung über Buchungsprofile (Geltungsbereich Vertrag vor Einheit vor Haus vor Grundstück vor Eigentümer, mehr Filter vor weniger, Priorität); liefert Konto, Steuerschlüssel und Warnungen |
| `immo_prepayment_adjustment_options` | Immo: Vorschlag zur Anpassung der Vorauszahlung nach der Abrechnung (§ 560 Abs. 4 BGB) mit Wirksamkeit zum übernächsten Monat |
| `immo_prepayments_for_settlement` | Immo Zahlungen: Vorauszahlungen für die Abrechnung, Modus soll (Sollstellungen anteilig nach Tagen) oder ist (Zahlungen nach Leistungsmonat), je Abrechnungsart |
| `immo_price_split_apply` | Immo: übernimmt die Kaufpreisaufteilung in den Erwerb |
| `immo_price_split_suggest` | Immo: Vorschlag zur Kaufpreisaufteilung je Methode |
| `immo_process_anchor` | Immo: liest den Anker einer Frist aus dem Vorgang (process.started oder <schritt>.result.<schlüssel>); NULL, solange der Anker fehlt |
| `immo_process_arg` | Immo: liest eine Angabe der Nutzlast als Text; fehlende Pflichtangabe wirft IMMO_INVALID_INPUT |
| `immo_process_arg_int` | Immo: liest eine Angabe der Nutzlast als Ganzzahl; ungültiger Wert wirft IMMO_INVALID_INPUT |
| `immo_process_assert_visible` | Immo: lädt einen Vorgang und wirft IMMO_NOT_FOUND, wenn er fehlt oder der Benutzer ihn nicht sehen darf |
| `immo_process_cancel` | Immo: bricht einen Vorgang ab (Begründung Pflicht), schließt Fristen und Unter-Vorgänge und meldet das Ergebnis dem Elternschritt |
| `immo_process_child_result` | Immo: Ergebnis eines Unter-Vorgangs nach der result_map des Elternschritts |
| `immo_process_complete_step` | Immo: schließt einen Schritt ab, schreibt Eingabe, Ergebnis und Entscheidung in den Kontext, verzweigt (auch Ende, Abbruch, Wiederholung) und zieht den Vorgang nach |
| `immo_process_cond` | Immo: wertet eine Bedingung (jsonb) gegen den Vorgangskontext aus (eq, ne, gt, ge, lt, le, in, exists, all, any, not); Bedingungen der Vorlagen sind Daten |
| `immo_process_deps_done` | Immo: sind die Voraussetzungen eines Schritts erfüllt? Freiwillige Schritte blockieren nicht; bei depends_any genügt eine erledigte Voraussetzung |
| `immo_process_employee` | Immo: Benutzer der Sitzung (oserp.employee_id aus immo_api); ein ausdrücklich übergebener Wert gewinnt |
| `immo_process_finish` | Immo: beendet einen Vorgang (Ergebnis, Abbruch der Unter-Vorgänge, offene Schritte entfallen) und meldet das Ergebnis dem Elternschritt |
| `immo_process_get` | Immo-API: ein Vorgang mit Schritten, Verlauf der Runden, Unter-Vorgängen und Fristen {process_id} |
| `immo_process_list` | Immo-API: sichtbare Vorgänge mit Fortschritt {status_code?, template_code?, entity_type?, entity_id?, only_open?, limit?} |
| `immo_process_notify_parent` | Immo: führt den Elternschritt nach, wenn ein Unter-Vorgang endet (Ergebnis in den Kontext, Folgeaktion on_child_result, bei Schritten je Mieter erst nach dem letzten Kind) |
| `immo_process_refresh` | Immo: zieht den Vorgang nach (Bedingungen, Fristen aus Ankern, Unter-Vorgänge, Ereignisse, Abschluss); wiederholt, bis sich nichts mehr ändert |
| `immo_process_region` | Immo: löst ein Gebietskürzel (BB) oder einen Gebietscode (DE-BB) gegen regions_immo auf; NULL, wenn unbekannt |
| `immo_process_repeat_step` | Immo: neue Runde ab einem Schritt (Nachverhandlung, Korrektur, Widerspruch); alte Instanzen bleiben als Verlauf (is_current = false) |
| `immo_process_reset_step` | Immo: setzt einen erledigten oder übersprungenen Schritt zurück, solange kein Nachfolger erledigt ist; Begründung Pflicht |
| `immo_process_scope` | Immo: Bezug eines Objekts (Eigentümer, Haus, Grundstück, Einheit, Vertrag, Person, Erwerb) aus der Zeile des Entitätstyps; fehlende Teile werden abgeleitet; wirft IMMO_NOT_FOUND bei unbekanntem Typ oder Objekt |
| `immo_process_signal` | Immo: meldet ein Ereignis (z. B. settlement.delivered, handback.done) an wartende Schritte; Aufrufer sind Schritte mit emits_event_code und Fachfunktionen (Versand, Abrechnung, Zahlung) |
| `immo_process_skip_step` | Immo: überspringt einen Schritt, nur mit Begründung (IMMO_PROCESS_REASON_REQUIRED) |
| `immo_process_start` | Immo: startet einen Vorgang aus der neuesten gültigen Fassung einer Vorlage (auch als Unter-Vorgang); legt alle Schrittinstanzen an; prüft Sichtbarkeit des Objekts |
| `immo_process_start_sub` | Immo: startet den Unter-Vorgang eines Schritts der Art sub_process (Zielobjekt aus target_entity, ein Kind je Element bei for_each_path) |
| `immo_process_step_automation` | Immo Vorgänge: Automatik beim Erledigen eines Schritts (Rechtsprüfung der Regel mit Sperre durch offene sperrende Befunde, Zielfunktion über die Erlaubnisliste; fehlende Funktion bleibt manuell mit Hinweis) |
| `immo_process_target_payload` | Immo Vorgänge: Nutzlast der Zielfunktion eines Schritts aus Bezug, einfachen Kontextwerten, target_fields und Eingabe |
| `immo_process_today` | Immo-API: Liste Heute zu tun je Benutzer {employee_id?, include_unassigned?, due_until?, limit?}; überfällige Schritte zuerst |
| `immo_process_unresolved_refs` | Immo-API: Zahl und Liste der Verweise der Vorlagen ohne Ziel {template_code?, only_counts?} |
| `immo_process_view` | Immo: Fortschrittszeile eines Vorgangs als jsonb |
| `immo_process_visible` | Immo: Sichtbarkeit eines Vorgangs über Eigentümer und Haus (immo_owner_visible, immo_building_visible); ohne Eigentümer und Haus nur für Benutzer ohne Einschränkung |
| `immo_process_wake_due` | Immo: Taktgeber (täglich per Cron) für Torschritte und Wiedervorlagen mit abgelaufener Frist; beendet die wartenden Schritte und zieht die Vorgänge nach |
| `immo_profit_badge` | Immo Zahlungen: Gewinnanzeige mit Ampel und Vorjahresvergleich; die Summe stammt aus immo_pl |
| `immo_property_tax_generate_installments` | Immo: erzeugt idempotent die Grundsteuerraten aus dem Bescheid |
| `immo_prospect_calc` | Immo: Ankaufskalkulation eines Kandidaten mit Basisfall und Szenarien (set/add); schreibt prospect_calcs_immo idempotent |
| `immo_prospect_calc_core` | Immo: reiner Rechenkern der Ankaufskalkulation (Nebenkosten, Renditen, Cashflow, Steuer, Schuldendienstdeckung); fehlende Sätze stehen in missing |
| `immo_prospect_calc_inputs` | Eingaben der Ankaufsrechnung aus Kandidat und Nutzlast |
| `immo_prospect_compare` | Immo: Vergleich mehrerer Kandidaten nach Kennzahl oder gewichteter Rangsumme |
| `immo_prospect_convert` | Immo: Kandidat in Bestand umwandeln (Grundstück, Haus, Einheiten, Eigentum, Erwerb), idempotent |
| `immo_prospect_costs` | Immo: Erwerbsnebenkosten vorab (Grunderwerbsteuer nach Land aus den Rechtsparametern) |
| `immo_prospect_dd_init` | Immo: legt die Due-Diligence-Prüfpunkte eines Kandidaten aus dem Katalog an |
| `immo_prospect_dd_set` | Immo: setzt Stand und Befund eines Prüfpunkts, legt bei Befund ein Risiko an |
| `immo_prospect_reject` | Immo: Kandidat verwerfen mit Grund und optionaler Wiedervorlage |
| `immo_prospect_risk_report` | Immo: Risikobericht mit Ampel, offenen Risiken und fehlenden Kernunterlagen |
| `immo_protect_system_rows` | Trigger: verhindert, dass ein Benutzer Systemzeilen ändert oder löscht (das Update ohne Benutzerkennung darf) |
| `immo_quote_accept` | Immo: Angebot annehmen, andere ablehnen, Auftrag freigeben |
| `immo_quote_verified` | Prüft, ob ein Zitat im Seitentext oder Text des Dokuments vorkommt; NULL = nicht prüfbar |
| `immo_raise` | Wirft einen Fachfehler: MESSAGE = IMMO_<CODE>, DETAIL = JSON mit Text und Parametern; die PHP-Schicht übersetzt ihn in resultInfo(false, CODE, Text) |
| `immo_reading_cum_core` | Kumulierter Stand einer Messstelle an einem Tag: exakt, interpoliert, hochgerechnet (linear, Gradtage, Vorjahr) oder keiner; liefert Befundcodes als Liste |
| `immo_reading_cumulative` | Zählerstand eines Registers zum Tag mit Interpolation, Überlauf, Zählerwechsel und gekennzeichneter Hochrechnung; ohne Ablesung basis none, kein Fehler |
| `immo_reading_kind_order` | Sortierfolge der Ablesearten am selben Tag: Endstand des alten Geräts (Ausbau) vor dem Anfangsstand des neuen (Einbau) |
| `immo_reading_proposal_confirm` | Übernimmt einen Foto-Vorschlag als Ablesung (Foto als Beleg): Plausibilität vor dem Speichern, offene Befunde nur mit Begründung (IMMO_NEEDS_CONFIRMATION), Gerätewechsel nur nach ausdrücklicher Bestätigung, ohne Zuordnung IMMO_NOT_MATCHED |
| `immo_reading_proposal_reject` | Lehnt einen Foto-Vorschlagswert ab; es entsteht keine Ablesung |
| `immo_reading_round_autoclose` | Schließt einen Durchgang, sobald kein Vorschlagswert mehr offen ist |
| `immo_reading_series` | Reihe der Stände einer Messstelle (optional eines Registers) in kumulierter Form: Gerätewechsel und Rücksetzung ohne Verbrauch, Überlauf nur mit bekannter Stellenzahl, fallende Stände werden übersprungen und gekennzeichnet |
| `immo_receivable_save` | Immo-API: Forderung anlegen oder ändern, Verjährungsende nach Regel {claim_id?, contract_id, claim_type_code, amount, arose_on, limitation_rule_code?, ...} |
| `immo_receivables_limitation_due` | Immo Zahlungen: Forderungen, deren Verjährung innerhalb der Tage endet oder schon abgelaufen ist |
| `immo_recommendation_decide` | Entscheidung zu einer Empfehlung: annehmen (legt eine Frist an), verwerfen, später |
| `immo_recommendations_list` | Liste der Empfehlungen nach Zustand, Kategorie und Sache |
| `immo_recommendations_refresh` | Wertet die Empfehlungsregeln aus (Regelfunktionen spät gebunden), legt Empfehlungen dublettenfrei an oder schreibt sie fort |
| `immo_region_chain` | Gebiet und alle übergeordneten Gebiete, vom Gebiet bis zum Land |
| `immo_reminder_act` | Quittiert eine Erinnerung (erledigt, zurückgestellt bis Datum, ausgeblendet); der Verlauf bleibt erhalten |
| `immo_reminder_state` | Zustand einer Erinnerung (overdue, due, upcoming) nach dem Katalog reminder_horizons_immo |
| `immo_reminders` | Erinnerungen als Tabelle (Schlüssel, Art, Sache, Fälligkeit, Zustand, Priorität, Betrag, Textschlüssel, Aktion) |
| `immo_reminders_all` | Dashboard-Karte: alle Erinnerungen mit Zähler je Zustand, übersprungenen Quellen und Heute zu tun der Vorgangsmaschine |
| `immo_reminders_collect` | Sammelt die Erinnerungen aller Quellen (spät gebunden), wendet Filter und Zurückstellungen an; fehlende oder fehlerhafte Quellen stehen unter skipped |
| `immo_reminders_leases` | Immo Erinnerungen: alle Erinnerungen der Verträge in einer Liste |
| `immo_rent_at` | Immo: Miete eines Vertrags an einem Tag je Position (Kaltmiete, Vorauszahlungen, Pauschalen, Umsatzsteuer) mit Änderungsgrund und Zahlern; ohne Position am Tag IMMO_NO_ITEM_ON_DATE |
| `immo_rent_history` | Immo: Verlauf der Mietpositionen mit Änderungsgrund, Erhöhungsvorgang und den Kennzeichen für Wartefrist, Sperrfrist und Kappung |
| `immo_rent_increase_apply` | Immo: wendet einen Erhöhungsvorgang an (neue Vertragsposition ab Wirksamkeit, Vorgängerposition endet am Vortag); Ereignis rent_increase.effective |
| `immo_rent_increase_check` | Immo: Rechtsprüfung eines Erhöhungsvorgangs (Wartefrist, Sperrfrist, Kappung, Begründungsmittel, Empfänger, Modellausschlüsse); ohne sperrende Befunde gilt der Entwurf als berechnet |
| `immo_rent_increase_consent` | Immo: erfasst Zugang und Zustimmung je Mieter; erst alle Zustimmungen ergeben den Status zugestimmt (Ereignis rent_increase.consented) |
| `immo_rent_increase_create` | Immo: legt einen Erhöhungsvorgang an (§ 558, § 559, Staffel, Index, § 560, Vereinbarung) mit Rechenweg, Fristen, Empfängern aller Mieter und Vergleichswohnungen |
| `immo_rent_increase_dates` | Immo: Fristen einer Mieterhöhung aus dem Zugang (Wirksamwerden, Zustimmungsfrist, Klagefrist, Sonderkündigung nach § 561) mit Versätzen aus Katalog und Rechtsparametern |
| `immo_rent_increase_lapse` | Immo: setzt Verlangen mit abgelaufener Zustimmungsfrist auf lapsed (Schweigen ist keine Zustimmung) |
| `immo_rent_increase_options` | Immo: nächstmögliche Mieterhöhung nach § 558 BGB mit Sperrgründen, Wartefrist (15 Monate) und Sperrfrist (ein Jahr) als getrennte Flags, Kappungsgrenze je Wirksamkeitstermin, Vergleichsmiete, Drittmittelabzug und Hinweis auf besseren späteren Zeitpunkt |
| `immo_rent_increase_send` | Immo: Versand eines Verlangens nach dem Tor der Rechtsprüfung; setzt Status, Fristen und meldet das Ereignis rent_increase.sent |
| `immo_rent_increase_withdraw` | Immo: zieht ein Verlangen zurück und beendet seine Fristen |
| `immo_rent_potential` | Immo Miete: Mietpotenzial je Einheit nach § 558 BGB (Kappung, Vergleichsmiete, Sperren) mit frühestem Termin, Grundlage des Kalenders (I-011) |
| `immo_rent_reduction_apply` | Immo Zahlungen: erzeugt je Monat und Steuersatz eine negative Sollstellung aus der Minderung (idempotent) |
| `immo_rent_reduction_save` | Immo-API: Mietminderung anlegen oder ändern {contract_id, reduction_kind_code, percent?, fixed_amount?, base_code?, valid_from, valid_to?, reason_text, defect_notified_on} |
| `immo_require` | Wirft IMMO_FORBIDDEN ohne Recht; sensible Aktionen werden einmal je Transaktion protokolliert |
| `immo_require_global` | Verlangt für eine Aktion ohne Objektbezug einen uneingeschränkten Geltungsbereich |
| `immo_require_user` | Verlangt eine Benutzerkennung in der Sitzung und liefert sie |
| `immo_reserve_balance` | Immo Zahlungen: Stand einer Rücklage zum Tag (Anfangsbestand plus Bewegungen) |
| `immo_reserve_movement_add` | Immo Zahlungen: bucht eine Rücklagenbewegung; Entnahmen über den Bestand hinaus werden abgelehnt |
| `immo_reserves_overview` | Immo Zahlungen: Rücklagen eines Eigentümers mit Stand und Lücke zum Ziel |
| `immo_resolve_tax` | Immo Zahlungen: Steuerschlüssel zu Satz und Konto (zuerst Steuerschlüssel des Kontos, sonst Umsatz- bzw. Vorsteuer mit diesem Satz); NULL bei Satz 0 |
| `immo_retention_apply` | Wendet eine Aufbewahrungsregel an: Anonymisieren statt Löschen, zuerst Vorschau, dann mit Bestätigung |
| `immo_retention_date_column` | Bestimmt die Datumsspalte einer Tabelle für den Fristbeginn einer Aufbewahrungsregel |
| `immo_retention_due` | Listet Datensätze, deren Aufbewahrungsfrist zum Stichtag abgelaufen ist |
| `immo_rights_open` | Wahr, solange die Rechteprüfung nicht erzwungen ist und keine Zuordnung besteht (offener Mandant) |
| `immo_role_permissions_save` | Speichert die Rechte einer eigenen Rolle (Systemrollen sind fest) |
| `immo_roles_list` | Listet die Rollen mit ihren Rechten |
| `immo_rule_acq_ank_15pct_exceeded` | Prüfregel ACQ-ANK-15PCT-EXCEEDED: Grenze von 15 Prozent überschritten, Einordnung unbestätigt |
| `immo_rule_acq_ank_15pct_near` | Prüfregel ACQ-ANK-15PCT-NEAR: Aufwand nähert sich der 15-Prozent-Grenze (anschaffungsnahe Herstellungskosten) |
| `immo_rule_acq_cost_financing_ak` | Prüfregel ACQ-COST-FINANCING-AK: Finanzierungskosten als Anschaffungskosten erfasst |
| `immo_rule_acq_grest_rate` | Prüfregel ACQ-GREST-RATE: Grunderwerbsteuersatz weicht vom Satz des Landes ab |
| `immo_rule_acq_inventory_in_building` | Prüfregel ACQ-INVENTORY-IN-BUILDING: Inventar im Gebäudeanteil enthalten |
| `immo_rule_acq_spec_own_use` | Prüfregel ACQ-SPEC-OWN-USE: Ausnahme der Selbstnutzung prüfen |
| `immo_rule_acq_spec_period` | Prüfregel ACQ-SPEC-PERIOD: Verkauf innerhalb der Spekulationsfrist |
| `immo_rule_acq_split_implausible` | Prüfregel ACQ-SPLIT-IMPLAUSIBLE: Vertragliche Aufteilung wirtschaftlich nicht nachvollziehbar |
| `immo_rule_acq_split_missing` | Prüfregel ACQ-SPLIT-MISSING: Kaufpreisaufteilung fehlt |
| `immo_rule_acq_split_sum` | Prüfregel ACQ-SPLIT-SUM: Summe der Kaufpreisanteile weicht vom Kaufpreis ab |
| `immo_rule_adjustment_without_basis` | Regel: Handkorrektur ohne vertragliche Grundlage |
| `immo_rule_adjustment_zero_sum_unbalanced` | Regel: Handkorrekturen eines Paares ergeben nicht null |
| `immo_rule_ai_agreement_missing` | Regel AI-AGREEMENT-MISSING: Auslesung eines externen Anbieters ohne Auftragsverarbeitungsvertrag |
| `immo_rule_ai_consent_missing` | Regel AI-CONSENT-MISSING: Auslesung eines externen Anbieters ohne gültige Einwilligung |
| `immo_rule_ai_legal_field_auto_accepted` | Regel AI-LEGAL-FIELD-AUTO-ACCEPTED: rechtskritisches Feld ohne ausdrückliche Bestätigung übernommen |
| `immo_rule_ai_personal_data_type_blocked` | Regel AI-PERSONAL-DATA-TYPE-BLOCKED: gesperrter Dokumenttyp wurde an einen externen Anbieter gegeben |
| `immo_rule_ai_quote_not_found` | Regel AI-QUOTE-NOT-FOUND: Zitat eines Vorschlags steht nicht im Dokumenttext |
| `immo_rule_ai_suggestion_unconfirmed_used` | Regel AI-SUGGESTION-UNCONFIRMED-USED: Vorschlag ohne Bestätigung in den Fachdaten |
| `immo_rule_ank_15pct_watch` | Empfehlungsregel ank_15pct_watch: Anschaffungsnahe Herstellungskosten nähern sich 15 Prozent |
| `immo_rule_applicant_no_consent` | Prüfregel APPLICANT-NO-CONSENT: Einwilligung oder Rechtsgrundlage für Interessentendaten fehlt |
| `immo_rule_applicant_retention` | Prüfregel APPLICANT-RETENTION: Löschfrist der Interessentendaten abgelaufen |
| `immo_rule_applicant_selection_agg` | Prüfregel APPLICANT-SELECTION-AGG: Auswahl von Interessenten nur nach sachlichen Kriterien |
| `immo_rule_capex_559_subsidy` | Prüfregel CAPEX-559-SUBSIDY: Zuschuss bei Modernisierungsumlage nicht abgezogen |
| `immo_rule_capex_82b_range` | Prüfregel CAPEX-82B-RANGE: Verteilungszeitraum nach § 82b EStDV unzulässig |
| `immo_rule_chg_deposit_limit` | Regel CHG-DEPOSIT-LIMIT: Kaution höchstens drei Nettokaltmieten (Rechtsparameter immo.551.max_months) |
| `immo_rule_chg_deposit_not_revenue` | Regel CHG-DEPOSIT-NOT-REVENUE: Kaution ist Durchlaufposten, kein Ertrag |
| `immo_rule_chg_groundrent_not_settled` | Regel CHG-GROUNDRENT-NOT-SETTLED: Pachtzins nicht in die Mieterabrechnung |
| `immo_rule_chg_immutable` | Regel CHG-IMMUTABLE: gebuchte Sollstellungen sind unveränderbar, Summenabweichung oder Storno ohne Gegenbuchung |
| `immo_rule_chg_vat_option` | Regel CHG-VAT-OPTION: Steuer nur bei Option und nicht bei Wohnraum |
| `immo_rule_chg_vat_residential` | Regel CHG-VAT-RESIDENTIAL: keine Umsatzsteuer auf Wohnraummiete |
| `immo_rule_clarification_blocks_entity` | Regel CLARIFICATION-BLOCKS-ENTITY: sperrende Klärungspunkte an einer Sache oder in ihrem Umfeld blockieren deren Festschreiben |
| `immo_rule_clarification_open_blocking` | Regel CLARIFICATION-OPEN-BLOCKING: offener sperrender Klärungspunkt |
| `immo_rule_co2_basis_mixed_use` | Prüfregel: liefert die Befunde des Rechenwegs zum Regelcode CO2-BASIS-MIXED-USE |
| `immo_rule_co2_disclosure_missing` | Prüfregel: liefert die Befunde des Rechenwegs zum Regelcode CO2-DISCLOSURE-MISSING |
| `immo_rule_co2_not_split` | Prüfregel: liefert die Befunde des Rechenwegs zum Regelcode der Basisdaten |
| `immo_rule_consumption_band_per_m2` | Regel: spezifischer Verbrauch je m2 außerhalb der gepflegten Bandbreite |
| `immo_rule_consumption_band_per_person` | Regel: spezifischer Verbrauch je Person außerhalb der gepflegten Bandbreite |
| `immo_rule_consumption_deviation_prior_year` | Regel: Verbrauch weicht um mehr als die Schwelle vom Vorjahreszeitraum ab |
| `immo_rule_consumption_info_missing` | Prüfregel CONSUMPTION-INFO-MISSING: liefert die Befunde des Rechenwegs der Abrechnung zu diesem Regelcode |
| `immo_rule_consumption_while_vacant` | Regel: Einheit steht leer, Zähler zeigt Verbrauch (Anteil trägt der Eigentümer) |
| `immo_rule_contract_550_form` | Regel CONTRACT-550-FORM: Schriftform bei Verträgen über ein Jahr (§ 550 BGB) |
| `immo_rule_contract_deposit_installments` | Regel CONTRACT-DEPOSIT-INSTALLMENTS: höchstens drei Raten, die erste bei Mietbeginn (§ 551 Abs. 2 BGB) |
| `immo_rule_contract_deposit_max` | Regel CONTRACT-DEPOSIT-MAX: Kaution höchstens drei Monatsmieten (§ 551 Abs. 1 BGB) |
| `immo_rule_contract_deposit_return` | Regel CONTRACT-DEPOSIT-RETURN: Kaution nach Vertragsende abrechnen |
| `immo_rule_contract_deposit_separate` | Regel CONTRACT-DEPOSIT-SEPARATE: getrennte Anlage der Kaution (§ 551 Abs. 3 BGB) |
| `immo_rule_contract_start_unsure` | Regel CONTRACT-START-UNSURE: Vertragsbeginn als unsicher gekennzeichnet |
| `immo_rule_contract_term_575` | Regel CONTRACT-TERM-575: Befristungsgrund im Wohnraummietvertrag (§ 575 BGB) |
| `immo_rule_correction_after_deadline` | Regel: neue Fassung nach Fristablauf verschlechtert den Saldo eines Mieters (§ 556 Abs. 3 BGB); Frist aus dem Rechtsparameter |
| `immo_rule_cost_jump_vs_prior_year` | Regel: Kostenart einer Kostenposition weicht um mehr als die Einstellung warn_cost_jump_pct vom Vorjahr ab; ohne Vorjahr oder Schwelle nicht prüfbar |
| `immo_rule_cost_not_agreed` | Prüfregel: liefert die Befunde des Rechenwegs zum Regelcode der Basisdaten |
| `immo_rule_cost_not_allocable_residential` | Prüfregel: liefert die Befunde des Rechenwegs zum Regelcode der Basisdaten |
| `immo_rule_defect_notice_ack` | Immo Regel DEFECT-NOTICE-ACK: Mangelmeldung ohne Eingangsbestätigung |
| `immo_rule_defect_overdue` | Empfehlungsregel defect_overdue: Mangel nicht fristgerecht beseitigt |
| `immo_rule_defect_reduction_basis` | Immo Regel DEFECT-REDUCTION-BASIS: Mietminderung ohne Bezugsgröße, Quote oder Begründung |
| `immo_rule_delivery_proof_missing` | Regel DELIVERY-PROOF-MISSING: versendet, aber Zugang nicht belegt |
| `immo_rule_depr_base_land` | Prüfregel DEPR-BASE-LAND: Abschreibung auf Grund und Boden |
| `immo_rule_depr_degressive_conditions` | Prüfregel DEPR-DEGRESSIVE-CONDITIONS: Voraussetzungen der degressiven Abschreibung prüfen |
| `immo_rule_depr_rate_deviation` | Prüfregel DEPR-RATE-DEVIATION: Abschreibungssatz weicht vom gesetzlichen Satz ab |
| `immo_rule_depr_special_7b` | Prüfregel DEPR-SPECIAL-7B: Voraussetzungen der Sonderabschreibung Mietwohnungsneubau prüfen |
| `immo_rule_depr_year_locked` | Prüfregel DEPR-YEAR-LOCKED: Änderung an festgeschriebenem Abschreibungsjahr |
| `immo_rule_device_calibration_expired` | Regel: Eichfrist des Geräts abgelaufen |
| `immo_rule_device_calibration_soon` | Regel: Eichfrist des Geräts läuft innerhalb der Warnfrist (Monate aus der Regelzeile) ab |
| `immo_rule_device_without_final_reading` | Regel: Gerät mit Ausbaudatum ohne Endstand an diesem Tag |
| `immo_rule_dispatch_address_incomplete` | Regel DISPATCH-ADDRESS-INCOMPLETE: Anschrift des Empfängers unvollständig |
| `immo_rule_dispatch_email_without_consent` | Regel DISPATCH-EMAIL-WITHOUT-CONSENT: E-Mail-Versand ohne Einwilligung des Empfängers |
| `immo_rule_dispatch_proof_missing_for_deadline_letter` | Regel DISPATCH-PROOF-MISSING-FOR-DEADLINE-LETTER: fristgebundenes Schreiben ohne Zugangsnachweis |
| `immo_rule_dispatch_settlement_after_deadline` | Regel DISPATCH-SETTLEMENT-AFTER-DEADLINE: Zugang der Abrechnung nach Ablauf der Abrechnungsfrist |
| `immo_rule_dispatch_tenant_address_outdated` | Regel DISPATCH-TENANT-ADDRESS-OUTDATED: Anschrift endete oder Empfänger ist nicht mehr Vertragspartei |
| `immo_rule_doc_evidence_missing_for_settlement` | Regel DOC-EVIDENCE-MISSING-FOR-SETTLEMENT: Kostenposition der Abrechnung ohne Beleg (aus dem Belegpaket) |
| `immo_rule_doc_finalized_document_changed` | Regel DOC-FINALIZED-DOCUMENT-CHANGED: festgeschriebenes oder versendetes Dokument stimmt nicht mehr mit seinem Prüfwert überein |
| `immo_rule_doc_personal_data_retention` | Regel DOC-PERSONAL-DATA-RETENTION: Dokument mit Personenbezug über die Aufbewahrungsfrist hinaus gespeichert |
| `immo_rule_doc_retention_deletion_blocked` | Regel DOC-RETENTION-DELETION-BLOCKED: Dokument trotz Aufbewahrungsfrist oder Rechtssperre gelöscht |
| `immo_rule_dscr_low` | Empfehlung: Schuldendienstdeckung unter der Schwelle (Rechtsparameter kpi.dscr_min) |
| `immo_rule_dun_default_required` | Regel DUN-DEFAULT-REQUIRED: Verzugszinsen nur bei eingetretenem Verzug |
| `immo_rule_dun_fee_residential` | Regel DUN-FEE-RESIDENTIAL: Mahnkosten bei Wohnraum nur als nachgewiesener Schaden |
| `immo_rule_dun_flat_288_5` | Regel DUN-FLAT-288-5: keine Verzugspauschale gegenüber Verbrauchern und bei Wohnraum |
| `immo_rule_dun_interest_rate` | Regel DUN-INTEREST-RATE: Zinssatz entspricht Basiszins plus gesetzlichem Aufschlag |
| `immo_rule_dun_proof_of_delivery` | Regel DUN-PROOF-OF-DELIVERY: Zugangsnachweis für Stufen, die ihn verlangen |
| `immo_rule_dun_schonfrist` | Regel DUN-SCHONFRIST: Hinweis auf Schonfristzahlung bei Wohnraum |
| `immo_rule_dun_termination_threshold_res` | Regel DUN-TERMINATION-THRESHOLD-RES: Kündigungsschwelle bei Wohnraum erreicht |
| `immo_rule_energy_cert_expiring` | Empfehlungsregel energy_cert_expiring: Energieausweis läuft ab |
| `immo_rule_energy_cert_missing` | Empfehlungsregel energy_cert_missing: Energieausweis fehlt |
| `immo_rule_epc_class_poor` | Empfehlungsregel epc_class_poor: Effizienzklasse laut Ausweis oder Schätzung gehört zu den schlechten Klassen der Regel |
| `immo_rule_epc_expired` | Prüfregel EPC-EXPIRED: Energieausweis abgelaufen |
| `immo_rule_epc_kind_demand_required` | Prüfregel EPC-KIND-DEMAND-REQUIRED: Bedarfsausweis ist vorgeschrieben, hinterlegt ist ein Verbrauchsausweis |
| `immo_rule_epc_missing_rental` | Prüfregel EPC-MISSING-RENTAL: Kein gültiger Energieausweis bei Vermietung oder Verkauf |
| `immo_rule_epc_missing_vacant` | Empfehlungsregel epc_missing_vacant: Kein Energieausweis bei freier Einheit |
| `immo_rule_epc_not_official` | Prüfregel EPC-NOT-OFFICIAL: Verbrauchsschätzung darf nicht als Energieausweis erscheinen |
| `immo_rule_epc_registry_no_missing` | Prüfregel EPC-REGISTRY-NO-MISSING: Registriernummer des Energieausweises fehlt |
| `immo_rule_estimate_area_over_limit` | Prüfregel ESTIMATE-AREA-OVER-LIMIT: liefert die Befunde des Rechenwegs der Abrechnung zu diesem Regelcode |
| `immo_rule_estimate_stale` | Empfehlungsregel estimate_stale: Verbrauchsschätzung veraltet |
| `immo_rule_extrapolated_over_days` | Regel: Stand über mehr als die Schwelle an Tagen hochgerechnet |
| `immo_rule_flat_rate_with_settlement` | Regel: Pauschale und Vorauszahlung mit Abrechnung derselben Abrechnungsart im selben Vertrag (§ 556 Abs. 2 BGB) |
| `immo_rule_function_exists` | Wahr, wenn die Regelfunktion in der Datenbank vorhanden ist |
| `immo_rule_function_name` | Bildet den Namen der Regelfunktion aus Regelcode oder hinterlegtem Namen |
| `immo_rule_gas_conversion_missing` | Regel: Gaszähler in m3 ohne gültige Umrechnung in kWh |
| `immo_rule_gdpr_erasure_deadline` | Regel: offene Betroffenenanfragen nahe oder nach der Frist |
| `immo_rule_gobd_number_gapless` | Immo Regel GOBD-NUMBER-GAPLESS: Lücken in den vergebenen Belegnummern der Nummernkreise des Eigentümers |
| `immo_rule_hauswart_double_count` | Regel: Hauswartposten (Nr. 14 der Kostenart) und andere Kostenart nutzen dieselbe Rechnung oder Buchungszeile |
| `immo_rule_heat_pump_no_measurement` | Prüfregel HEAT-PUMP-NO-MEASUREMENT: liefert die Befunde des Rechenwegs der Abrechnung zu diesem Regelcode |
| `immo_rule_heater_age` | Empfehlungsregel heater_age: Wärmeerzeuger ab den Schwellen der Regel alt |
| `immo_rule_heating_70pct_required` | Prüfregel HEATING-70PCT-REQUIRED: liefert die Befunde des Rechenwegs der Abrechnung zu diesem Regelcode |
| `immo_rule_heating_check_60b_due` | Prüfregel HEATING-CHECK-60B-DUE: Heizungsprüfung nach § 60b GEG fällig oder überfällig |
| `immo_rule_heating_inspection_60b` | Empfehlungsregel heating_inspection_60b: Heizungsprüfung fällig |
| `immo_rule_heating_no_interim_reading` | Prüfregel HEATING-NO-INTERIM-READING: liefert die Befunde des Rechenwegs der Abrechnung zu diesem Regelcode |
| `immo_rule_heating_not_consumption_based` | Prüfregel HEATING-NOT-CONSUMPTION-BASED: liefert die Befunde des Rechenwegs der Abrechnung zu diesem Regelcode |
| `immo_rule_heating_share_out_of_range` | Prüfregel HEATING-SHARE-OUT-OF-RANGE: liefert die Befunde des Rechenwegs der Abrechnung zu diesem Regelcode |
| `immo_rule_hkv_remote_readable` | Prüfregel HKV-REMOTE-READABLE: Heizkostenverteiler und Zähler nicht fernablesbar |
| `immo_rule_hotwater_split_missing` | Prüfregel HOTWATER-SPLIT-MISSING: liefert die Befunde des Rechenwegs der Abrechnung zu diesem Regelcode |
| `immo_rule_hydraulic_balance` | Empfehlungsregel hydraulic_balance: hydraulischer Abgleich nach § 60c GEG nicht bestätigt |
| `immo_rule_hydraulic_balance_60c` | Prüfregel HYDRAULIC-BALANCE-60C: Hydraulischer Abgleich nach Einbau eines Wärmeerzeugers nicht bestätigt |
| `immo_rule_implausible_overflow` | Regel: Stand sinkt, die Überlaufannahme ist nicht plausibel (Tippfehler) |
| `immo_rule_insurance_notice_deadline` | Prüfregel INSURANCE-NOTICE-DEADLINE: Kündigungsfrist der Versicherung läuft bald ab |
| `immo_rule_insurance_notice_window` | Empfehlungsregel insurance_notice_window: Kündigungsfenster der Versicherung |
| `immo_rule_insurance_sum_vs_area` | Empfehlungsregel insurance_sum_vs_area: versicherte Fläche oder Summe je Quadratmeter passt nicht zur Wohnfläche |
| `immo_rule_insurance_usage_not_notified` | Prüfregel INSURANCE-USAGE-NOT-NOTIFIED: Nutzungsänderung der Versicherung nicht angezeigt |
| `immo_rule_key_changed_mid_period` | Prüfregel: liefert die Befunde des Rechenwegs zum Regelcode der Basisdaten |
| `immo_rule_key_deviates_from_contract` | Prüfregel: liefert die Befunde des Rechenwegs zum Regelcode der Basisdaten |
| `immo_rule_key_legal_default_area` | Prüfregel: liefert die Befunde des Rechenwegs zum Regelcode der Basisdaten |
| `immo_rule_key_not_returned` | Empfehlungsregel key_not_returned: Schlüssel nicht zurückgegeben |
| `immo_rule_land_charge_without_loan` | Empfehlungsregel land_charge_without_loan: Grundschuld ohne Darlehen, Löschung prüfen |
| `immo_rule_lease_heating_rule` | Regel LEASE-HEATING-RULE: Verbrauchsanteil der Heizkosten in der Spanne der Heizkostenverordnung |
| `immo_rule_lease_overlap` | Regel LEASE-OVERLAP: dieselbe Einheit im selben Zeitraum an zwei Verträge vermietet |
| `immo_rule_lease_rent_cap_556d` | Regel LEASE-RENT-CAP-556D: Mietpreisbremse bei verlangter Miete (§ 556d BGB) |
| `immo_rule_lease_vat_option` | Regel LEASE-VAT-OPTION: Umsatzsteuer-Option nur bei Geschäftsraum (§ 9 UStG) |
| `immo_rule_legionella_cycle` | Empfehlungsregel legionella_cycle: Legionellenprüfung fällig |
| `immo_rule_legionella_overdue` | Prüfregel LEGIONELLA-OVERDUE: Legionellenprüfung überfällig |
| `immo_rule_let_ai_draft_reviewed` | Regel LET-AI-DRAFT-REVIEWED: KI-Entwurf ohne Freigabe durch einen Benutzer |
| `immo_rule_let_disclaimer_present` | Regel LET-DISCLAIMER-PRESENT: Hinweistext fehlt im Schreiben, wenn die Einstellung ihn verlangt |
| `immo_rule_letter_placeholder_unresolved` | Regel LETTER-PLACEHOLDER-UNRESOLVED: im Text verbleibt ein Platzhalter ohne Wert |
| `immo_rule_letter_template_not_reviewed` | Regel LETTER-TEMPLATE-NOT-REVIEWED: rechtlich relevantes Schreiben nutzt eine ungeprüfte Vorlage |
| `immo_rule_letter_termination_missing_objection_notice` | Regel LETTER-TERMINATION-MISSING-OBJECTION-NOTICE: Kündigung ohne Widerspruchshinweis |
| `immo_rule_letter_written_form_required` | Regel LETTER-WRITTEN-FORM-REQUIRED: Kanal erfüllt die Formvorgabe des Schreibens nicht |
| `immo_rule_listing_epc_disclosure` | Prüfregel LISTING-EPC-DISCLOSURE: Pflichtangaben zum Energieausweis in der Immobilienanzeige fehlen |
| `immo_rule_loan_489_notice` | Prüfregel LOAN-489-NOTICE: Kündigung nach § 489 Abs. 1 Nr. 2 BGB zu früh erklärt |
| `immo_rule_loan_489_repay` | Prüfregel LOAN-489-REPAY: Rückzahlung nach Kündigung nicht innerhalb von zwei Wochen |
| `immo_rule_loan_balance_at_fix` | Empfehlungsregel loan_balance_at_fix: Restschuld bei Zinsbindungsende |
| `immo_rule_loan_balance_deviation` | Prüfregel LOAN-BALANCE-DEVIATION: Restschuld weicht vom Bankwert ab |
| `immo_rule_loan_disagio_5pct` | Prüfregel LOAN-DISAGIO-5PCT: Disagio über der marktüblichen Grenze |
| `immo_rule_loan_disburse_exceeds` | Prüfregel LOAN-DISBURSE-EXCEEDS: Auszahlungen übersteigen den Darlehensbetrag |
| `immo_rule_loan_fee_consumer` | Prüfregel LOAN-FEE-CONSUMER: Bearbeitungsgebühr bei Verbraucherdarlehen prüfen |
| `immo_rule_loan_fixed_rate_ending` | Empfehlung: Zinsbindung endet (Vorlaufstufen aus der Regel) |
| `immo_rule_loan_forward_option` | Empfehlungsregel loan_forward_option: Forward-Darlehen möglich |
| `immo_rule_loan_interest_source` | Prüfregel LOAN-INTEREST-SOURCE: Zinsen für Anlage V nur nach Plan |
| `immo_rule_loan_rate_vs_market` | Empfehlungsregel loan_rate_vs_market: Darlehenszins liegt über dem Marktzins |
| `immo_rule_loan_shares_sum` | Prüfregel LOAN-SHARES-SUM: Objektzuordnung des Darlehens ergibt nicht 100 Prozent |
| `immo_rule_loan_special_repay_unused` | Empfehlungsregel loan_special_repay_unused: Sondertilgungsrecht dieses Jahr noch nicht genutzt |
| `immo_rule_loan_special_termination_10y` | Empfehlung: Sonderkündigungsrecht § 489 BGB, Frist zur Erklärung läuft |
| `immo_rule_loan_variable_review` | Empfehlungsregel loan_variable_review: Darlehen mit veränderlichem Zins, Festzins prüfen (§ 489 Abs. 2 BGB) |
| `immo_rule_loan_vfe_excluded` | Prüfregel LOAN-VFE-EXCLUDED: Vorfälligkeitsentschädigung ausgeschlossen |
| `immo_rule_loan_vfe_none` | Prüfregel LOAN-VFE-NONE: Keine Vorfälligkeitsentschädigung bei Kündigung nach zehn Jahren |
| `immo_rule_lreg_lien_dormant` | Prüfregel LREG-LIEN-DORMANT: Grundschuld nach Tilgung nicht gelöscht |
| `immo_rule_ltv_high` | Empfehlungsregel ltv_high: Beleihungsauslauf über Schwelle |
| `immo_rule_met_calibration_expired` | Regel: Ablesung mit abgelaufener Eichfrist des Geräts (Beweisrisiko) |
| `immo_rule_negative_leverage` | Empfehlung: Darlehenszins über der Nettorendite |
| `immo_rule_negative_residual` | Regel: Rest aus Hauptzähler minus Unterzähler ist negativ |
| `immo_rule_notice_568_form` | Regel NOTICE-568-FORM: Form der Kündigung (§ 568 BGB) |
| `immo_rule_notice_569_cure` | Regel NOTICE-569-CURE: Abmahnung, Zahlungsrückstand und Schonfrist bei fristloser Kündigung (§§ 543, 569 BGB) |
| `immo_rule_notice_573_reason` | Regel NOTICE-573-REASON: berechtigtes Interesse und Begründung der Vermieterkündigung (§ 573 BGB) |
| `immo_rule_notice_574_objection` | Regel NOTICE-574-OBJECTION: Hinweis auf Widerspruch und Härte (§ 574b BGB) |
| `immo_rule_notice_all_parties` | Regel NOTICE-ALL-PARTIES: Kündigung an alle oder von allen Mietern |
| `immo_rule_notice_period` | Regel NOTICE-PERIOD: gewünschtes Ende nicht vor dem frühesten Termin |
| `immo_rule_notice_receipt_proof` | Regel NOTICE-RECEIPT-PROOF: Nachweis des Zugangs der Kündigung |
| `immo_rule_obligation_due_soon` | Empfehlungsregel obligation_due_soon: Betreiberpflicht bald fällig |
| `immo_rule_obligation_overdue` | Empfehlungsregel obligation_overdue: Betreiberpflicht überfällig |
| `immo_rule_obligation_unknown_due` | Empfehlungsregel obligation_unknown_due: Fälligkeit nicht ermittelbar |
| `immo_rule_overlapping_devices` | Regel: mehrere Geräte gleichzeitig an einer Messstelle (ohne Heizkostenverteiler) |
| `immo_rule_own_use_low_rent` | Empfehlungsregel own_use_low_rent: Miete unter den Schwellen der ortsüblichen Miete (§ 21 Abs. 2 EStG) |
| `immo_rule_party_customer_and_vendor` | Regel: Person ist zugleich Kunde und Lieferant (Hinweis auf Dublette) |
| `immo_rule_pay_alloc_order` | Regel PAY-ALLOC-ORDER: Tilgungsreihenfolge nach § 366 Abs. 2 BGB |
| `immo_rule_pay_closed_period` | Regel PAY-CLOSED-PERIOD: Buchung nach Festschreibung des Zeitraums |
| `immo_rule_pay_designation` | Regel PAY-DESIGNATION: Tilgungsbestimmung des Zahlenden beachtet |
| `immo_rule_pay_overpay_credit` | Regel PAY-OVERPAY-CREDIT: Überzahlung als Guthaben geführt |
| `immo_rule_pay_sepa_prenotification` | Regel PAY-SEPA-PRENOTIFICATION: Vorankündigung der Lastschrift |
| `immo_rule_permit_conditions_open` | Empfehlungsregel permit_conditions_open: Auflagen der Baugenehmigung offen |
| `immo_rule_pl_double_count` | Regel PL-DOUBLE-COUNT: keine Doppelzählung in der Ergebnisrechnung |
| `immo_rule_pl_groundrent_in_pl` | Regel PL-GROUNDRENT-IN-PL: Pachtzins gehört in die Ergebnisrechnung |
| `immo_rule_pl_ownership_share` | Regel PL-OWNERSHIP-SHARE: Eigentumsanteil gültig |
| `immo_rule_pl_ten_day` | Regel PL-TEN-DAY: Zehn-Tage-Regel nach § 11 EStG |
| `immo_rule_plat_override_without_reason` | Regel: Abweichung eines Rechtsparameters ohne Begründung |
| `immo_rule_plat_param_review_due` | Regel: Rechtsparameter mit fälliger Prüfung im Einsatz |
| `immo_rule_plat_param_unverified_used` | Regel: ungeprüfter Rechtsparameter wird verwendet |
| `immo_rule_plat_setting_missing` | Regel: Einstellung ohne Wert |
| `immo_rule_prepayment_manual_correction` | Prüfregel: liefert die Befunde des Rechenwegs zum Regelcode der Basisdaten |
| `immo_rule_property_tax_due` | Empfehlungsregel property_tax_due: Grundsteuer fällig |
| `immo_rule_ptax_objection` | Prüfregel PTAX-OBJECTION: Einspruchsfrist gegen Grundsteuerbescheid läuft |
| `immo_rule_ptax_sum` | Prüfregel PTAX-SUM: Raten ergeben nicht den Jahresbetrag der Grundsteuer |
| `immo_rule_reading_below_previous` | Regel: Stand kleiner als der vorherige ohne Überlauf, Wechsel oder Rücksetzung |
| `immo_rule_reading_far_from_key_date` | Regel: Stand liegt weit vom Stichtag des Ablese-Durchgangs entfernt |
| `immo_rule_reading_jump` | Regel: Verbrauch seit der letzten Ablesung liegt weit über dem bisherigen Tagesdurchschnitt |
| `immo_rule_reading_missing_at_key_date` | Regel: zum Stichtag liegt kein Stand vor |
| `immo_rule_reading_unit_mismatch` | Regel: Verbrauch weicht um etwa den Faktor 10, 100 oder 1000 ab (Einheiten- oder Kommafehler) |
| `immo_rule_red_base_gross` | Regel RED-BASE-GROSS: Berechnungsgrundlage der Minderung ist die Bruttomiete |
| `immo_rule_red_defect_notice` | Regel RED-DEFECT-NOTICE: Mängelanzeige vor Minderung |
| `immo_rule_red_no_waiver_res` | Regel RED-NO-WAIVER-RES: Minderungsrecht bei Wohnraum nicht abdingbar |
| `immo_rule_registration_notice_14d` | Immo Regel REGISTRATION-NOTICE-14D: Wohnungsgeberbestätigung nach Ein- oder Auszug nicht innerhalb der an der Übergabe gespeicherten Frist ausgestellt |
| `immo_rule_remote_read_missing` | Regel: Wärmeerfassungsgerät nicht fernablesbar, Nachrüstfrist abgelaufen (Kürzungsrecht 3 Prozent nach § 12 HeizkostenV) |
| `immo_rule_rent_556d_step` | Regel RENT-556D-STEP: Staffelstufen und Mietpreisbremse (§ 556g BGB) |
| `immo_rule_rent_556e_previous` | Regel RENT-556E-PREVIOUS: Ausnahme Vormiete mit Angabe und Mitteilung (§ 556e BGB) |
| `immo_rule_rent_557a_step` | Regel RENT-557A-STEP: Staffelmiete mit Jahresabstand und Euro-Betrag (§ 557a BGB) |
| `immo_rule_rent_557a_termination_exclusion` | Regel RENT-557A-TERMINATION-EXCLUSION: Kündigungsausschluss bei Staffel höchstens vier Jahre |
| `immo_rule_rent_557b_index` | Regel RENT-557B-INDEX: Indexmonat vorhanden, Schwelle erreicht, Indexmiete nicht überschritten (§ 557b BGB) |
| `immo_rule_rent_558_all_tenants` | Regel RENT-558-ALL-TENANTS: das Verlangen geht an alle Mieter |
| `immo_rule_rent_558_cap` | Regel RENT-558-CAP: Kappungsgrenze 20 oder 15 Prozent in drei Jahren, je Wirksamkeitsdatum neu gerechnet (§ 558 Abs. 3 BGB) |
| `immo_rule_rent_558_comparables` | Regel RENT-558-COMPARABLES: mindestens drei bestimmbare Vergleichswohnungen als Begründungsmittel |
| `immo_rule_rent_558_excluded_index` | Regel RENT-558-EXCLUDED-INDEX: keine Erhöhung nach § 558 bei Indexmiete |
| `immo_rule_rent_558_excluded_restriction` | Regel RENT-558-EXCLUDED-RESTRICTION: vereinbarte Erhöhungssperre |
| `immo_rule_rent_558_excluded_step` | Regel RENT-558-EXCLUDED-STEP: keine Erhöhung nach § 558 während einer Staffelmiete |
| `immo_rule_rent_558_justification` | Regel RENT-558-JUSTIFICATION: Begründungsmittel und Fundstelle nach § 558a BGB |
| `immo_rule_rent_558_lock` | Regel RENT-558-LOCK: Zugang erst nach Ablauf der Sperrfrist von einem Jahr nach der letzten sperrenden Änderung |
| `immo_rule_rent_558_over_comparative` | Regel RENT-558-OVER-COMPARATIVE: verlangte Miete über der ortsüblichen Vergleichsmiete |
| `immo_rule_rent_558_price_bound` | Regel RENT-558-PRICE-BOUND: preisgebundener Wohnraum |
| `immo_rule_rent_558_qualified_data` | Regel RENT-558-QUALIFIED-DATA: Angaben des qualifizierten Mietspiegels sind mitzuteilen (§ 558a Abs. 3 BGB) |
| `immo_rule_rent_558_silent_consent` | Regel RENT-558-SILENT-CONSENT: Schweigen nach Ablauf der Zustimmungsfrist ist keine Zustimmung |
| `immo_rule_rent_558_wait` | Regel RENT-558-WAIT: Wirksamkeit erst nach 15 Monaten unveränderter Miete (§ 558 Abs. 1 BGB) |
| `immo_rule_rent_559_announcement` | Regel RENT-559-ANNOUNCEMENT: Ankündigung, Kostenüberschreitung und Verzögerung (§§ 555c, 559b BGB) |
| `immo_rule_rent_559_cap` | Regel RENT-559-CAP: Kappungsgrenze der Modernisierungsumlage (§ 559 Abs. 3a BGB) |
| `immo_rule_rent_559_maintenance_deduction` | Regel RENT-559-MAINTENANCE-DEDUCTION: Abzug ersparter Instandhaltung (§ 559 Abs. 2 BGB) |
| `immo_rule_rent_559c_simplified` | Regel RENT-559C-SIMPLIFIED: vereinfachtes Verfahren nur bis zur Kostengrenze und ohne Wiederholung in der Sperrzeit |
| `immo_rule_rent_559e_heating` | Regel RENT-559E-HEATING: Hinweis auf die Umlage der Heizungsmodernisierung nach § 559e BGB |
| `immo_rule_rent_560_prepayment` | Regel RENT-560-PREPAYMENT: Anpassung der Vorauszahlung braucht eine festgeschriebene Abrechnung (§ 560 Abs. 4 BGB) |
| `immo_rule_rent_comm_index_prkg` | Regel RENT-COMM-INDEX-PRKG: Indexklausel im Geschäftsraum rechtlich prüfen (Preisklauselgesetz) |
| `immo_rule_resale_tariff_deviation` | Prüfregel: liefert die Befunde des Rechenwegs zum Regelcode der Basisdaten |
| `immo_rule_resale_without_clause` | Prüfregel: liefert die Befunde des Rechenwegs zum Regelcode der Basisdaten |
| `immo_rule_reserve_low` | Empfehlungsregel reserve_low: Instandhaltungsrücklage unter Zielbetrag oder Richtwert |
| `immo_rule_residual_pct_high` | Regel: Restverbrauch übersteigt die Warnschwelle in Prozent des Hauptverbrauchs |
| `immo_rule_ri_reform_watch` | Regel RI-REFORM-WATCH: Rechtsparameter mit Prüfbedarf werden verwendet |
| `immo_rule_roof_inspection_storm` | Empfehlungsregel roof_inspection_storm: Sturmschaden ohne Dachkontrolle im Fenster der Regel |
| `immo_rule_set_readings_complete` | Immo Regel SET-READINGS-COMPLETE: Zählerstände der Abrechnung vollständig (fehlender oder stark hochgerechneter Stand laut Verbrauchsermittlung) |
| `immo_rule_settlement_calc` | Prüfregel: liefert die Befunde des Rechenwegs der Abrechnung zum Regelcode des Aufrufs |
| `immo_rule_settlement_deadline_exceeded` | Regel: Abrechnung nach Ablauf der Zwölfmonatsfrist zugegangen oder noch nicht zugegangen (§ 556 Abs. 3 BGB); Ausnahme nur als bestätigte Abweichung |
| `immo_rule_settlement_deadline_soon` | Regel: Zustellfrist der Abrechnung läuft im Vorlauf ab und es gibt noch nicht zugestellte Mieterzeilen |
| `immo_rule_settlement_estimated_values` | Regel: Kostenarten mit geschätzten oder hochgerechneten Werten (Kennzeichnung im Ausdruck) |
| `immo_rule_settlement_formal_content` | Regel: formale Mindestangaben der Abrechnung (Gesamtkosten, Schlüssel mit Erläuterung, Anteil, Vorauszahlung) |
| `immo_rule_settlement_period_over_12m` | Regel: Abrechnungszeitraum länger als der Rechtsparameter immo.556.max_period_months (zwölf Monate) |
| `immo_rule_settlement_sheet_form_incomplete` | Regel: Formprüfung der Mieterblätter (Empfänger, Zeitraum, Gesamtkosten, Schlüssel, Anteil, Vorauszahlung, Saldo); je fehlender Pflichtangabe ein Befund |
| `immo_rule_smoke_detector_responsible` | Prüfregel SMOKE-DETECTOR-RESPONSIBLE: Zuständigkeit für Rauchwarnmelder nicht geklärt |
| `immo_rule_speculation_period_end` | Empfehlungsregel speculation_period_end: Spekulationsfrist endet |
| `immo_rule_supply_basic_tariff_warning` | Empfehlungsregel: Grund- oder Ersatzversorgung, Sondertarif prüfen (nur mit Referenzpreis) |
| `immo_rule_supply_notice_date_near` | Empfehlungsregel: Kündigungstermin eines Liefervertrags naht |
| `immo_rule_supply_prepayment_mismatch` | Empfehlungsregel: Abschlag weicht um mehr als die Schwelle von den erwarteten Jahreskosten ab |
| `immo_rule_supply_price_above_reference` | Empfehlungsregel: Preis liegt über dem Referenzpreis um mehr als die Schwelle |
| `immo_rule_supply_price_guarantee_ending` | Empfehlungsregel: Preisgarantie endet im Vorlauf |
| `immo_rule_tariff_basic_supply` | Regel: Liefervertrag ist Grundversorgung |
| `immo_rule_tariff_consumption_estimated` | Regel: Tarifcheck rechnet mit Prognosewert oder ohne Verbrauch, weil keine brauchbaren Ablesungen vorliegen |
| `immo_rule_tariff_ersatz_supply` | Regel: Liefervertrag ist Ersatzversorgung |
| `immo_rule_tariff_no_price_stand` | Regel: kein gültiger Preisstand, Tarifcheck nicht möglich |
| `immo_rule_tariff_notice_soon` | Regel: nächster Kündigungstermin innerhalb der Schwelle |
| `immo_rule_tariff_prepayment_mismatch` | Regel: Abschläge weichen von den erwarteten Jahreskosten ab |
| `immo_rule_tariff_price_above_reference` | Regel: effektiver Preis liegt über dem Referenzpreis (nur mit gepflegter Referenz) |
| `immo_rule_tariff_price_guarantee_expired` | Regel: Preisgarantie abgelaufen oder läuft innerhalb der Schwelle ab |
| `immo_rule_tariff_reference_missing` | Regel: für Medium und Segment ist kein Referenzpreis gepflegt |
| `immo_rule_tariff_reference_stale` | Regel: Referenzpreis des Tarifchecks ist älter als die Schwelle |
| `immo_rule_tax35a_labor_missing` | Prüfregel TAX35A-LABOR-MISSING: Lohnanteil für § 35a nicht erfasst |
| `immo_rule_tax_invoice_einvoice` | Prüfregel TAX-INVOICE-EINVOICE: E-Rechnung im B2B-Verkehr |
| `immo_rule_tax_rent_below_50` | Prüfregel TAX-RENT-BELOW-50: Miete unter 50 Prozent der ortsüblichen Miete |
| `immo_rule_tax_rent_below_66` | Prüfregel TAX-RENT-BELOW-66: Miete unter 66 Prozent der ortsüblichen Miete |
| `immo_rule_use_change_checklist` | Empfehlungsregel use_change_checklist: Nutzungsänderung wirksam, Checklistenpunkte offen |
| `immo_rule_use_change_no_permit` | Prüfregel USE-CHANGE-NO-PERMIT: Nutzungsänderung ohne Genehmigung oder Anzeige erfasst |
| `immo_rule_use_change_vat_option` | Prüfregel USE-CHANGE-VAT-OPTION: Umsatzsteuer nach Nutzungsänderung nicht geprüft |
| `immo_rule_user_groups_missing` | Prüfregel USER-GROUPS-MISSING: liefert die Befunde des Rechenwegs der Abrechnung zu diesem Regelcode |
| `immo_rule_vacancy_no_listing` | Empfehlungsregel vacancy_no_listing: Leerstand ohne Inserat über die eingestellten Tage hinaus |
| `immo_rule_vacancy_on_tenants` | Prüfregel: liefert die Befunde des Rechenwegs zum Regelcode der Basisdaten |
| `immo_rule_viewing_epc_presented` | Prüfregel VIEWING-EPC-PRESENTED: Energieausweis bei der Besichtigung nicht vorgelegt |
| `immo_rule_warranty_claim_deadline` | Prüfregel WARRANTY-CLAIM-DEADLINE: Gewährleistungsfrist endet bald, Mängelrüge prüfen |
| `immo_rule_warranty_ending` | Empfehlungsregel warranty_ending: Gewährleistung endet bald |
| `immo_rule_work_order_modernization_559` | Immo Regel WORK-ORDER-MODERNIZATION-559: Modernisierungsauftrag ohne erfasste Modernisierungsmaßnahme (Hinweis auf § 559 BGB) |
| `immo_rule_work_order_over_budget` | Empfehlungsregel work_order_over_budget: Auftrag über Budget |
| `immo_rule_work_order_repair_recoverable` | Immo Regel WORK-ORDER-REPAIR-RECOVERABLE: Instandsetzungsauftrag als umlagefähig oder zulasten des Mieters gekennzeichnet |
| `immo_rule_zero_consumption_occupied` | Regel: Einheit vermietet, Zähler zeigt keinen Verbrauch |
| `immo_rules_missing_functions` | Listet aktive Prüfregeln, deren Regelfunktion fehlt |
| `immo_s3_acc_new` | Haus anlegen: leerer Ergebnis-Sammler (Zähler neu und vorhanden, Kennungen, Befunde, Klärungspunkte, Hinweise, Aufgaben) |
| `immo_s3_api_change` | API-Hülle der Strukturänderungen: Recht und Geltungsbereich über das Haus, dann die Fachfunktion |
| `immo_s3_api_refs_check` | Strukturänderung über die API: prüft Recht und Geltungsbereich für jeden Verweis der Nutzlast einzeln (Haus, Eigentümer, Grundstück, Abrechnungskreis, Einheiten, Messstellen), damit ein erlaubter Verweis keinen fremden freischaltet |
| `immo_s3_arr` | Haus anlegen: liest eine Liste aus der Nutzlast; ein einzelnes Objekt wird zur Liste mit einem Eintrag |
| `immo_s3_asset_type` | Haus anlegen: Anlagentyp zu einer Heizungsart (gleicher Code, sonst Zuordnung der Katalogwerte) |
| `immo_s3_assign` | Haus anlegen: Zuordnung des Verbrauchs einer Messstelle (Einheit, Allgemein, Haus, Grundstück, Eigentümer, ausgeschlossen, Verteilung), wiederholbar |
| `immo_s3_assumption` | Haus anlegen: liefert die ausdrücklich übergebene Annahme zu einem Klärungsthema oder NULL |
| `immo_s3_attach` | Haus anlegen: Nebenobjekt (Schuppen, Stellplatz) als mitvermietetes Objekt und Position im Vertrag der Haupteinheit |
| `immo_s3_bank` | Haus anlegen: Bankverbindungen des Eigentümers je Zweck (Konto des Hauptbuchs und/oder IBAN der Person), wiederholbar |
| `immo_s3_building` | Haus anlegen: ein Haus mit Abrechnungskreis, Einheiten, Zählerbaum, Heizung, Lieferverträgen, Kostenarten, Mietverträgen, Vorauszahlungen, Startablesungen und Rechtsprüfung |
| `immo_s3_chg_alloc_key` | Schlüsselwechsel: Regel zum Stichtag schließen und kopieren (Teile, Ausschlüsse, Gewichte), mitten im Zeitraum nur mit Bestätigung |
| `immo_s3_chg_apply` | Strukturänderung: ruft die Fachfunktion der Änderungsart |
| `immo_s3_chg_building` | Strukturänderung: bestimmt das Haus aus building_id, Messstelle, Einheit oder Abrechnungskreis der Nutzlast |
| `immo_s3_chg_ctx` | Strukturänderung: Kontext (Haus, Grundstück, Abrechnungskreis, Stichtag) für die Hilfsfunktionen des Hausanlegens |
| `immo_s3_chg_group` | Haus in anderen Abrechnungskreis: Mitgliedschaft wechselt zum Stichtag |
| `immo_s3_chg_group_of` | Strukturänderung: Abrechnungskreis des Hauses am Stichtag |
| `immo_s3_chg_heating` | Heizungswechsel oder Wärmepumpe: alte Konfiguration endet am Vortag, neue ab Stichtag mit Prüfung gegen die Rechtsparameter |
| `immo_s3_chg_key_reading` | Strukturänderung: Stichtagsablesung speichern oder, ohne Wert, als Aufgabe und offene key_readings vermerken |
| `immo_s3_chg_locked` | Strukturänderung: festgeschriebene Abrechnungen eines Hauses, deren Zeitraum den Stichtag oder später betrifft |
| `immo_s3_chg_meter_swap` | Zählerwechsel: altes Gerät bis Tag X, neues ab Tag X, Endstand removal_end und Anfangsstand install_start, Register übernommen |
| `immo_s3_chg_occupancy` | Belegungswechsel: Belegung und Personenzahl zum Stichtag, Zwischenablesung der Verbrauchszähler |
| `immo_s3_chg_out` | Strukturänderung: Ergebnisobjekt aus dem Sammler |
| `immo_s3_chg_owner` | Eigentümerwechsel eines Hauses: Eigentumsanteile enden am Vortag, der neue Eigentümer erhält sie ab dem Stichtag |
| `immo_s3_chg_point` | Strukturänderung: Messstelle aus Kennung oder Code, nur innerhalb des Hauses |
| `immo_s3_chg_res` | Strukturänderung: setzt ein Feld im Ergebnis des Sammlers |
| `immo_s3_chg_run` | Strukturänderung: gemeinsamer Ablauf (Stichtag, Haus, Sperrprüfung IMMO_LOCKED, Ausführung, Protokoll in structure_changes_immo; dry_run nimmt alles zurück) |
| `immo_s3_chg_submeter` | Unterzähler nachträglich: neue Messstelle in der Einheit, Term -1 am Rest ab Stichtag, Zuordnung, Anfangsablesung |
| `immo_s3_chg_tenant_connection` | Mietereigener Anschluss: Zuordnung ausgeschlossen, Terme und Vertragsbezug enden, Schlussablesung, Lieferantenwechsel |
| `immo_s3_chg_unit_close` | Strukturänderung: schließt Nutzung, Belegung, Kennzahlen und Zuordnungen einer Einheit am Vortag des Stichtags |
| `immo_s3_chg_unit_merge` | Einheiten zusammenlegen: alte Einheiten enden am Vortag, die neue beginnt am Stichtag |
| `immo_s3_chg_unit_split` | Einheit teilen: alte Einheit endet am Vortag, neue Teile beginnen am Stichtag |
| `immo_s3_chg_unit_use` | Nutzungsänderung einer Einheit zum Stichtag |
| `immo_s3_clar` | Haus anlegen: legt einen Klärungspunkt für eine fehlende Angabe an (bei ausdrücklicher Annahme ohne Sperre und mit Annahmetext), dublettenfrei |
| `immo_s3_class` | Haus anlegen: Verbrauchsklasse eines Mediums aus dem Katalog (Rolle main, unit oder common) |
| `immo_s3_cnt` | Haus anlegen: zählt eine angelegte oder bereits vorhandene Zeile einer Art im Sammler |
| `immo_s3_cost_root` | Haus anlegen: Wurzel der Kostenartenhierarchie (heating, hot_water, ...) |
| `immo_s3_costs` | Haus anlegen: Kostenarten eines Hauses (Auswahl oder Vorschlag aus den Daten) mit Verteilregeln; weitere Arten stehen als Vorschlag im Ergebnis |
| `immo_s3_date` | Haus anlegen: liest ein Datum aus der Nutzlast mit Rückfall |
| `immo_s3_device` | Haus anlegen: Zählergerät mit Registern und Anfangsstand; Seriennummer im Haus nur einmal aktiv (IMMO_DUPLICATE) |
| `immo_s3_ensure_metric` | Haus anlegen: stellt eine Kennzahl für die Verteilung sicher (vorhanden oder aus Wohn- bzw. Nutzfläche abgeleitet und vermerkt); liefert o_acc und o_metric (NULL, wenn nicht möglich) |
| `immo_s3_find` | Haus anlegen: fügt dem Sammler einen Befund mit Schwere, Rechtsgrundlage und Folge hinzu |
| `immo_s3_from_draft` | Haus anlegen: setzt einen Assistentenentwurf (Schritte) in die Nutzlast von immo_setup_building um |
| `immo_s3_getid` | Haus anlegen: liest eine gemerkte Kennung aus dem Sammler |
| `immo_s3_group` | Haus anlegen: Abrechnungskreis des Hauses suchen oder anlegen und das Haus als Mitglied eintragen; mehrere Häuser können sich einen Kreis teilen |
| `immo_s3_heating` | Haus anlegen: Heizung und Warmwasser (Anlage, Konfiguration, Wärmepumpenzähler, Kostenübertrag); Anteile werden gegen die Rechtsparameter geprüft, Fehlendes wird Klärungspunkt |
| `immo_s3_iban_ok` | Haus anlegen: formale IBAN-Prüfung (Länge, Form, Prüfziffer nach ISO 7064); eine ungültige IBAN wird nicht abgelehnt, sondern als Hinweis iban_invalid gemeldet |
| `immo_s3_int` | Haus anlegen: liest eine ganze Zahl aus der Nutzlast |
| `immo_s3_land_lease` | Haus anlegen: Pachtvertrag eingehend (oder Erbbaurecht) für ein gepachtetes Grundstück mit Verpächter, Gegenstand und Pachtzins; fehlendes wird Klärungspunkt |
| `immo_s3_last_assumption` | Haus anlegen: die beim letzten Klärungspunkt getroffene Annahme oder NULL |
| `immo_s3_lease` | Haus anlegen: Mietvertrag einer Einheit über immo_lease_save (Mieter, Gegenstand, Nettomiete, Vorauszahlungen, mitvermietete Nebenobjekte) mit Belegung; wiederholbar über die Vertragsnummer |
| `immo_s3_map_error` | Haus anlegen und Strukturänderung: setzt Rohfehler der Datenbank (Wertebereich, Verweis, Pflichtfeld, Überlappung) in IMMO_*-Fachfehler um |
| `immo_s3_medium` | Haus anlegen: ein Medium als Zählermuster (Hauptzähler mit Rest, nur Hauptzähler, nur Einheitenzähler, frei) mit Allgemein-, Abzugs- und mietereigenen Zählern |
| `immo_s3_metrics` | Haus anlegen: legt Kennzahlen einer Ebene an; vorhandene Werte bleiben, Abweichungen werden gemeldet |
| `immo_s3_num` | Haus anlegen: liest eine Zahl aus der Nutzlast; falscher Typ ergibt IMMO_PARAM |
| `immo_s3_obj` | Haus anlegen: liest ein Objekt aus der Nutzlast (zwei mögliche Schlüssel) |
| `immo_s3_obligations` | Haus anlegen: leitet die Pflichten einer Anlage ab (Pflichtenkalender) und legt die fehlenden, zutreffenden an |
| `immo_s3_owner` | Haus anlegen: Eigentümer über owner_id, Code, Person oder Name suchen oder neu anlegen; prüft die Sichtbarkeit; Kennung in acc.last_id |
| `immo_s3_party` | Haus anlegen: verwendet eine Person (party_id) oder legt sie mit Namen an; Kennung in acc.last_id |
| `immo_s3_pid` | Haus anlegen: löst den Schlüssel einer Messstelle dieses Aufrufs auf (zuerst mit Haus, dann ohne) |
| `immo_s3_plot` | Haus anlegen: Grundstück suchen oder anlegen, Flurstücke, Kennzahlen, Eigentum oder Pachtvertrag; Kennung in acc.last_id |
| `immo_s3_point` | Haus anlegen: Messstelle (physisch oder virtuell) mit Geräten, Umrechnung und Zuordnungen, wiederholbar über den Code im Haus |
| `immo_s3_prepay_type` | Haus anlegen: Vertragsposition der Vorauszahlung zu einer Abrechnungsart aus dem Katalog der Positionsarten |
| `immo_s3_prepayments` | Haus anlegen: Vorauszahlungen als Vertragspositionen je Abrechnungsart (über immo_lease_save, wiederholbar) |
| `immo_s3_push` | Haus anlegen: hängt einen Eintrag an eine Liste des Sammlers |
| `immo_s3_result` | Haus anlegen: Ergebnis aus dem Sammler (Kennungen, Zähler, Befunde, offene Punkte, nächster Schritt) |
| `immo_s3_rule` | Haus anlegen: Verteilregel einer Kostenart im Abrechnungskreis (Teile aus Angabe oder Katalogvorschlag je nach Daten; ohne Zähler Rückfall auf Kennzahl mit Klärungspunkt; Heizung nach HeizkostenV) |
| `immo_s3_run` | Haus anlegen: der Lauf über Eigentümer, Bank, Grundstück, Häuser und Zähler auf Grundstücksebene; liefert den Sammler |
| `immo_s3_setid` | Haus anlegen: merkt die Kennung einer Zeile unter Gruppe und Schlüssel im Sammler |
| `immo_s3_start_reading` | Haus anlegen: Startablesung aus einer Liste (Messstelle über Schlüssel oder Seriennummer) |
| `immo_s3_step` | Haus anlegen: zählt einen umgesetzten Assistentenschritt |
| `immo_s3_supply` | Haus anlegen: Liefervertrag (nur Kopfdaten) mit Versorger und Zuordnung zu Messstellen; Tarife und Preisstände pflegt die Tarifverwaltung |
| `immo_s3_task` | Haus anlegen: fügt dem Sammler eine Aufgabe hinzu (z. B. Stichtagsablesung) |
| `immo_s3_term` | Haus anlegen: Term einer virtuellen Messstelle (Koeffizient mal Kind), wiederholbar |
| `immo_s3_txt` | Haus anlegen: liest einen Text aus der Nutzlast (zwei mögliche Schlüssel), leer gilt als nicht angegeben |
| `immo_s3_unit` | Haus anlegen: Einheit suchen oder anlegen mit Nutzung, Kennzahlen und Belegung; fehlende Fläche oder ungeklärter Mieterstand werden Klärungspunkte |
| `immo_s3_unit_id` | Haus anlegen: löst einen Einheitenbezeichner (Verweis dieses Aufrufs, Nummer oder Name, oder vorhandene Nummer) auf |
| `immo_s3_warn` | Haus anlegen: fügt dem Sammler einen Hinweis hinzu |
| `immo_save_reading` | Speichert eine Ablesung (Register oder Messstelle, Datum, Stand, Art, Herkunft) und führt sofort die Plausibilität aus; Befunde verändern oder verhindern die Ablesung nie; Dublette ergibt IMMO_DUPLICATE |
| `immo_save_readings_batch` | Speichert Ablesungen im Stapel (optional zu einem Durchgang); jede Zeile hat ein eigenes Ergebnis, Fehler stoppen die übrigen nicht |
| `immo_scope_of` | Liefert die Geltungsbereiche eines Benutzers zum Stichtag |
| `immo_serial_norm` | Macht Zählernummern vergleichbar (Großschreibung, nur Buchstaben und Ziffern, typische Verwechslungen der Texterkennung vereinheitlicht) |
| `immo_setting` | Liest eine Einstellung als Text (Haus vor Eigentümer vor Mandant vor Vorgabe) |
| `immo_setting_bool` | Liest eine Einstellung als Wahrheitswert |
| `immo_setting_list` | Listet die Einstellungen mit Definition, Wert und Herkunftsebene |
| `immo_setting_normalize` | Prüft einen Einstellungswert gegen den Datentyp der Definition und normalisiert ihn |
| `immo_setting_num` | Liest eine Einstellung als Zahl |
| `immo_setting_set` | Setzt eine Einstellung mit Gültigkeit und Begründung (protokolliert) |
| `immo_setting_source` | Liefert Wert und Ebene einer Einstellung (Haus, Eigentümer, Mandant, ERP-Vorgabe, Definition) |
| `immo_settings_missing` | Listet Einstellungen ohne Wert |
| `immo_settlement_calculate` | Abrechnungsgerüst: berechnet eine Abrechnung in acht Schritten (Rahmen, Segmente, Verbrauch, Kosten, Heizung, CO2, Verteilung, Mieterzeilen); idempotent; liefert Ergebnis und Schnittstellenbeschreibung für die Heiz- und CO2-Schritte |
| `immo_settlement_cancel` | Stornieren: Entwurf und berechnete Abrechnung ohne Weiteres; festgeschriebene nur mit Begründung (Sollstellungen werden gegengebucht) |
| `immo_settlement_close` | Abschließen: alle Mieterabrechnungen zugegangen, keine offene Einwendung |
| `immo_settlement_cockpit` | {owner_id, year?, as_of?}: Kreise, Status, Fristampel, Summen, offene Punkte; dazu Kreise des Eigentümers ohne Abrechnung im Jahr |
| `immo_settlement_compare` | Vergleich zweier Abrechnungen (Fassungen oder Vorjahr) je Mieter und Kostenart mit Differenz und Veränderung in Prozent |
| `immo_settlement_cost_overview` | {billing_group_id, period_from, period_to}: je Kostenart Summe, Vorjahr, Veränderung in Prozent, Ausreißer (Schwelle aus Einstellung warn_cost_jump_pct), fehlende Kostenarten |
| `immo_settlement_create` | Abrechnung anlegen: {billing_group_id, settlement_kind_code?, period_from?, period_to?, calc_profile_code?, scenario?, note?} Voreinstellungen (Zeitbasis, Abgrenzungsprinzip, Brutto/Netto, Rechenprofil) aus der letzten Abrechnung des Kreises und Art |
| `immo_settlement_create_year` | Jahreslauf: für alle Abrechnungskreise eines Eigentümers im Jahr eine Abrechnung anlegen (Kreise mit Abrechnung im Zeitraum werden übersprungen) |
| `immo_settlement_deadline_excuse` | Verspätung "nicht zu vertreten" bestätigen: Begründung Pflicht; die Kappung der Nachzahlung wird aufgehoben, die Sollstellung entsteht neu |
| `immo_settlement_deadlines` | {settlement_id, as_of?} |
| `immo_settlement_evidence_for_tenant` | {settlement_id, settlement_tenant_id?}: Kostenarten, an denen der Mieter beteiligt ist, mit den Posten der Berechnung und ihren Dokumenten; Schwärzungs-Kennzeichen, wenn das Dokument personenbezogene Daten enthält oder nicht allgemein sichtbar ist |
| `immo_settlement_evidence_package` | Belegpaket einer Abrechnung für die Belegeinsicht: Belege je Kostenposten und Dokumente an der Abrechnung, Lücken unter missing |
| `immo_settlement_finalize` | Festschreiben: Tor der Prüfregeln (IMMO_BLOCKED mit Liste), Bestätigungen mit Begründung [{finding_id, reason}], Momentaufnahme mit Hash, Sperre, Sollstellung genau einmal, Signal settlement.finalized, Zustellfrist; scheitert das Tor, wird alles zurückgenommen |
| `immo_settlement_forecast` | {billing_group_id, period_from?, period_to?, as_of?, save?}. Die Kosten je Kostenart werden vom gedeckten Teil des Zeitraums auf den ganzen Zeitraum hochgerechnet; gerechnet wird mit dem echten Rechenweg in einer Probeabrechnung, die danach vollständig zurückgenommen wird. |
| `immo_settlement_form_check` | Prüfliste je Mieterzeile: Zusammenstellung der Gesamtkosten, Angabe und Erläuterung der Schlüssel, Berechnung des Anteils, Abzug der Vorauszahlungen |
| `immo_settlement_get` | Abrechnung lesen {settlement_id, include_lines?}: Kopf, Summen, Mieterzeilen, offene Befunde, Fristen |
| `immo_settlement_new_version` | {settlement_id, reason, calculate?: bool}; die alte Fassung wird "ersetzt" und bleibt unverändert (Beweis für versendete Fassungen) |
| `immo_settlement_objection_save` | Einwendung des Mieters erfassen {settlement_tenant_id, received_on, channel_code?, summary, document_id?, due_answer_on?, items?: [{cost_type_code, claim_text}]} |
| `immo_settlement_objection_status` | Status einer Einwendung führen {objection_id, status_code, note?, correction_settlement_id?, items?: [{item_id, review_result_code, review_note}]} |
| `immo_settlement_precheck` | Vollständigkeitsprüfung vor der Berechnung: Kostenarten des Vorjahres ohne Posten, Posten ohne Beleg, vorläufige Posten, Entwürfe, offene Klärungen, fehlende Schlüssel und Ablesungen, Kostensprünge; liefert can_calculate |
| `immo_settlement_prepay_proposal` | Vorschlag je Mieter {settlement_id, as_of?, apply?}; apply schreibt die Felder new_prepay_* auf die Mieterzeilen (nur bei nicht festgeschriebener Abrechnung) |
| `immo_settlement_record_delivery` | Zustellung erfassen: {settlement_tenant_id, channel_code, sent_on, delivered_on?, proof_code?} Der Zugang folgt aus der Zugangsregel (oder dem angegebenen Tag); nach Fristablauf wird eine Nachzahlung auf 0 gekappt (Guthaben bleibt), Sollstellung wird gegengebucht. |
| `immo_settlement_review` | Berechnete Abrechnung als geprüft markieren (Status berechnet nach geprüft); erneute Compliance-Läufe laufen mit |
| `immo_settlement_sheet` | Mieterblatt(er): mit settlement_tenant_id eines, sonst alle Mieterzeilen der Abrechnung |
| `immo_settlement_suggest_period` | Zeitraumvorschlag für die Abrechnung eines Kreises: ohne frühere Abrechnung das Vorjahr (Beginnmonat aus der Einstellung), sonst der Anschluss an die letzte Abrechnung |
| `immo_setup_building` | Übernimmt einen Assistentenentwurf (Betriebsart create_building) über die vollständige Fassung; nicht umgesetzte Schritte stehen unter steps_not_applied |
| `immo_speculation_check` | Immo: Spekulationsfrist § 23 EStG ab Datum des Kaufvertrags (F-34), mit Selbstnutzungsausnahme und Gewinnschätzung |
| `immo_step_schedule` | Immo: Staffelplan eines Vertrags mit Status und Prüfung von Jahresabstand und Euro-Angabe (§ 557a BGB) |
| `immo_supply_contract_get` | Ein Liefervertrag mit Versorgungsdaten, Messstellen, Preisständen, Kündigungsfenster, letztem Tarifcheck und Wechselhistorie |
| `immo_supply_contract_save` | Legt einen Liefervertrag an oder ändert ihn: Kopf, Versorgungsdaten (Tarifart, MaLo, MeLo, Laufzeit, Frist, Preisgarantie, Abschlag), Messstellen und Preisstände in einem Aufruf; nur genannte Felder werden geändert |
| `immo_supply_contracts_list` | Lieferverträge einer Auswahl (Eigentümer, Haus, Medium) mit Versorger, Tarifart, Preisgarantie, Kündigungstermin und Stand des letzten Checks; nur sichtbare Eigentümer |
| `immo_supply_price_save` | Speichert einen Preisstand eines Liefervertrags mit Gültigkeit; ein früherer offener Stand derselben Art endet am Tag davor; wiederholbar (gleicher Beginn aktualisiert) |
| `immo_tariff_calc` | Tarifvergleich eines Liefervertrags zum Stichtag ohne zu speichern: Jahresverbrauch, Jahreskosten, effektiver Preis, Referenzpreis, Abweichung, Einsparung, Warnstufen, Kündigungsfenster, Abschlag, Portal-Links, Urteil und Ampel |
| `immo_tariff_check` | Vertrag c8: Tarifcheck mit Speichern in tariff_checks_immo (ein Satz je Vertrag und Stichtag, wiederholbar), Prüfbefunde über die Rechtsprüfung (erledigen sich bei Entfall) und Nachführung der Kündigungsfrist |
| `immo_tariff_compare` | Zielfunktion der Vorlage Anbieterwechsel: vergleicht den Vertrag mit einem Angebot bei gleicher Jahresmenge (Ersparnis je Jahr und im ersten Jahr, frühester Wechseltermin, Empfehlung) |
| `immo_tariff_consumption` | Jahresverbrauch eines Liefervertrags aus den Ablesungen seiner Messstellen, bei kürzerer oder längerer Spanne auf 365 Tage hochgerechnet; ohne brauchbare Ablesungen basis none |
| `immo_tariff_cost` | Jahreskosten aus einer Preisliste und einer Jahresmenge (Arbeitspreis, Grund- und Messpreis, HT und NT); brutto, soweit der Steuersatz bekannt ist; effektiver Preis je Einheit |
| `immo_tariff_notice` | Kündigungsfenster eines Liefervertrags: letzter Zugangstag, Öffnung des Fensters, frühestes Vertragsende und frühester Wechseltermin aus Laufzeit, Verlängerung und Frist; Grund- und Ersatzversorgung mit der Frist aus den Rechtsparametern (IMMO_LEGAL_PARAM_MISSING, wenn sie fehlt) |
| `immo_tariff_overview` | Alle laufenden Lieferverträge mit Ampel, Einsparung, nächstem Kündigungstermin und Preisgarantie für Dashboard und Erinnerungen |
| `immo_tariff_portals` | Links zu Vergleichsportalen aus den URL-Vorlagen; es gehen nur Postleitzahl und Verbrauch hinaus (kodiert), jede andere Klammer sperrt den Link; inaktive Portale sind gekennzeichnet |
| `immo_tariff_prices` | Preisstände eines Liefervertrags am Stichtag; bei dynamischem Tarif der Arbeitspreis als tagesgewichteter Mittelwert der letzten 365 Tage |
| `immo_tariff_reference` | Referenzpreis für Medium, Segment, Gebiet und Verbrauchsband am Stichtag mit Quelle, Stand und Kennzeichen veraltet; in die Einheit des Aufrufers umgerechnet |
| `immo_tariff_switch` | Vollzieht und protokolliert einen Anbieterwechsel: alter Vertrag endet am Tag davor, neuer Vertrag zum Wechseltermin, Eintrag in der Wechselhistorie, Ablese-Rundgang für den Zählerstand; vor dem frühesten Termin nur mit begründeter Sonderkündigung (IMMO_NOTICE_PERIOD) |
| `immo_tax_annex_v` | Immo: Anlage-V-Zuarbeit je Eigentümer und Jahr, Zeilenzuordnung aus Daten |
| `immo_tax_form_calculate` | Immo: speichert die Anlage-V-Zuarbeit als Steuerlauf |
| `immo_template_list` | Listet die Assistentenvorlagen, optional nach Modus und Land |
| `immo_template_review` | Vermerkt die rechtliche Prüfung einer Vorlage (Datum und Person) |
| `immo_template_save` | Speichert eine eigene Vorlage (Version wird erhöht, Systemvorlagen sind fest) |
| `immo_templates_list` | Gültige Vorlagen nach Schreibenart, Vorlagenart und Eigentümer |
| `immo_termination_apply` | Immo Kündigung: setzt das Vertragsende, beendet Positionen, Beteiligte und Gegenstände, legt Fristen an und meldet termination.applied; nur nach dem Tor der Rechtsprüfung |
| `immo_termination_check` | Immo Kündigung: führt die Prüfregeln NOTICE-* aus und meldet, ob die Kündigung angewendet werden darf |
| `immo_termination_save` | Immo Kündigung: legt eine Kündigung an oder ändert sie und rechnet den Termin, sobald Zugang oder Erklärung feststehen |
| `immo_termination_withdraw` | Immo Kündigung: nimmt eine noch nicht wirksame Kündigung zurück |
| `immo_tick` | Taktgeber für Cron (täglich): Wiedervorlagen wecken, Vorgänge aus Fristen starten, Sollstellung des Monats, Empfehlungen, Hinweise (Rechtsprüfung, Aufbewahrung, Erinnerungen); idempotent, je Schritt eigene Teiltransaktion, Protokoll im Änderungsprotokoll |
| `immo_touch_row` | Trigger: setzt created_at, created_by, updated_at, updated_by der Standardspalten |
| `immo_try_date` | Wandelt Text in ein Datum oder liefert NULL |
| `immo_try_numeric` | Wandelt Text in eine Zahl oder liefert NULL |
| `immo_unit_status` | Belegungszustand einer Einheit zum Stichtag: ausdrückliche Belegung, sonst belegender Vertrag, sonst Leerstand |
| `immo_user_can` | Prüft das Recht eines Mitarbeiters für eine Aktion im Geltungsbereich (Eigentümer, Haus, Grundstück) |
| `immo_user_scope_delete` | Entfernt eine Benutzerzuordnung (der letzte Administrator bleibt geschützt) |
| `immo_user_scope_list` | Listet die Benutzerzuordnungen mit Rolle und Geltungsbereich |
| `immo_user_scope_save` | Legt eine Benutzerzuordnung an oder ändert sie (Aussperrschutz bei der ersten Zeile) |
| `immo_utility_invoice_handover` | Übergabefunktion des Dokumenttyps utility_invoice: liefert den Ablesungsvorschlag der Gruppe |
| `immo_void_number` | Entwertet eine vergebene Nummer mit Begründung, ohne Lücke zu verbergen |
| `immo_warranty_deadlines` | Immo: Gewährleistungsfristen mit Erinnerung |
| `immo_wizard_apply` | Übernimmt einen geprüften Assistentenentwurf in die Stammdaten (Vorschau oder Ausführung) |
| `immo_wizard_expire` | Entfernt verfallene, nicht übernommene Entwürfe |
| `immo_wizard_get` | Liefert einen Assistentenentwurf mit Details |
| `immo_wizard_save` | Speichert die Angaben eines Schritts im Entwurf (Revisionsprüfung, Ablauf verlängert) |
| `immo_wizard_start` | Legt einen Assistentenentwurf an, optional aus einer Vorlage |
| `immo_wizard_validate` | Prüft den Entwurf auf Pflichtangaben und Katalogwerte |
