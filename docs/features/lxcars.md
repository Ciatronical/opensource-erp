---
title: LxCars
summary: Werkstattverwaltung: Fahrzeuge, Werkstattaufträge, Mechaniker-Modus, KI-Chat, Etiketten
group: extension
extension: lxcars
category: Werkstatt
order: 100
status: stable
---

# LxCars — Werkstattverwaltung

LxCars ist das Werkstattmodul für Kfz-Betriebe. Es verwaltet Fahrzeuge, Werkstattaufträge, Arbeitsanweisungen, Ersatzteilanforderungen, Mängelerfassung und bietet einen Mechaniker-Modus für die direkte Arbeit am Fahrzeug.

## Erweiterung aktivieren

Unter **Einstellungen > Features** im Abschnitt "Erweiterungen" den Schalter bei "LxCars" einschalten und bestätigen. Dabei läuft ein Datenbank-Update; nach dem Neuladen der Seite erscheinen die LxCars-Menüpunkte.

Mehrere Erweiterungen können gleichzeitig aktiv sein. Wird LxCars wieder abgeschaltet, bleiben alle Daten erhalten — beim erneuten Einschalten ist der alte Stand wieder da.

## Fahrzeugverwaltung

### Fahrzeug anlegen

Ein Fahrzeug kann auf mehreren Wegen angelegt werden:
- **Manuell**: Fahrzeug-Formular öffnen, Kennzeichen und Besitzer eingeben
- **Fahrzeugschein scannen**: Foto des Fahrzeugscheins hochladen — die Felder werden automatisch ausgelesen
- **Aus KBA-Datenbank**: HSN/TSN eingeben — Hersteller, Modell, Leistung etc. werden automatisch befüllt

### Wichtige Fahrzeugfelder

| Feld | Beschreibung |
|------|-------------|
| Kennzeichen | Pflichtfeld, eindeutig (z.B. "B-AB 1234") |
| Besitzer | Verknüpfung zum Kunden |
| HSN / TSN | Hersteller-/Typ-Schlüssel-Nummer (für KBA-Abfrage) |
| FIN | Fahrzeug-Identifizierungsnummer (VIN) |
| Erstzulassung | Datum der Erstzulassung |
| HU-Datum | Nächste Hauptuntersuchung |
| Kraftstoff | Benzin, Diesel, Elektro etc. |
| Motorkennbuchstabe | z.B. "CJSA" |
| Bereifung | Sommer-/Winterreifen-Größen |

### KBA-Datenbank

Die KBA-Datenbank enthält Fahrzeugstammdaten (Hersteller, Modell, technische Daten). Bei Eingabe von HSN und TSN werden alle bekannten Felder automatisch befüllt. Für Fahrzeuge die nicht in der KBA-Datenbank sind, können eigene Stammdaten hinterlegt werden.

## Werkstattaufträge

Werkstattaufträge sind normale Aufträge (Faktura) mit LxCars-Erweiterungen:

- **Fahrzeug verknüpfen**: Im Auftrag ein Fahrzeug aus der Datenbank zuordnen
- **Kilometerstand**: Wird bei Auftragsanlage erfasst
- **Auftragsstatus**: Konfigurierbare Status (Standard: Angenommen, In Arbeit, Warte auf Teile, Fertig, Abgeholt)
- **Arbeitsanweisungen**: Einzelne Arbeitsschritte die dem Auftrag zugeordnet werden
- **Primäre Telefonnummer je Fahrzeug**: Hat der Kunde mehrere Telefonnummern, lassen sie sich im Auftrag per Drag & Drop (Griff am Eintrag) umsortieren. Die Reihenfolge wird am Fahrzeug gespeichert (`cars_lxcars.phone_order`); die erste Nummer ist die primäre und steht in der Detailansicht ganz oben bzw. in der Kompaktansicht ganz links (Stern). Neue Nummern aus dem Kundenstamm hängen sich hinten an. Ohne verknüpftes Fahrzeug gilt die Reihenfolge des Kundenstamms.

### Arbeitsanweisungen

Jede Anweisung hat:
- Beschreibung (Freitext, z.B. "Ölwechsel durchführen")
- Anweisungsnummer (automatisch, konfigurierbarer Präfix + Zähler; Nummern, die es schon als Artikel gibt, werden übersprungen — Anweisungs- und Artikelnummern fallen nie zusammen)
- Geplante Minuten — beim Hinzufügen oder Ersetzen automatisch vorbelegt mit der **zuletzt eingetragenen geplanten Zeit** derselben Anweisung: wer bei „Batterie prüfen" 0:20 einträgt, bekommt beim nächsten „Batterie prüfen" wieder 0:20, im selben oder im nächsten Auftrag
- Zugewiesener Mitarbeiter
- **Schnellausfüllen** (Blitz-Symbol je Zeile): übernimmt die geplante Zeit als benötigte Zeit und trägt den angemeldeten Mitarbeiter als „Erledigt von" ein — ein Klick, ein Speichern; das Abhaken bleibt beim Benutzer
- Status: offen / erledigt
- Timer: Echtzeit-Zeitmessung der tatsächlichen Arbeitszeit

Die Vorschlagsliste beim Eintippen ist klug sortiert wie die Artikelsuche in der Faktura: Anweisungsnummer exakt, Beschreibung beginnt mit dem Begriff, Nummer beginnt mit, Wortanfang, enthalten — darin nach Verwendungshäufigkeit (Gewicht aus **Firmenkonfiguration → Grunddaten → Artikelsuche in Belegen**). Diktierte Sätze finden den Eintrag weiterhin über Einzelwörter.

### Standard-Anweisungen am Fahrzeug

Manche Fahrzeuge brauchen bei jedem Besuch dasselbe — etwa eine Innenreinigung, die der Kunde für bestimmte Fahrzeuge vereinbart hat. Solche Arbeiten werden einmal am Fahrzeug hinterlegt und stehen dann von selbst in jedem neuen Auftrag.

**Hinterlegen:** In der Fahrzeugmaske die Karte **Standard-Anweisungen** öffnen (unter den Notizen). Anweisung eintippen — es erscheinen dieselben Vorschläge wie im Auftrag —, auf Wunsch einen Artikel mit Menge dazu wählen und **Hinzufügen** klicken. Mehrere Anweisungen je Fahrzeug sind möglich.

- **Jeder Auftrag / Nur nächster Auftrag**: Der Chip an jeder Anweisung schaltet um. „Nur nächster Auftrag“ ist für Einmaliges gedacht („beim nächsten Mal Wischerblätter wechseln“); die Anweisung verschwindet aus der Liste, sobald ein Auftrag sie bekommen hat. Ein Angebot verbraucht sie nicht.
- **Artikel**: Ist ein Artikel hinterlegt, kommt er mit Menge und seinem Verkaufspreis als Position in den Auftrag, die Summe des Auftrags wird neu gerechnet. Preis und Menge lassen sich im Auftrag wie bei jeder Position ändern.

**Im Auftrag:** Sobald ein Auftrag oder Angebot das Fahrzeug bekommt — in der Maske, aus dem Kalender, aus einem Anruf oder beim Gutachten-Import —, stehen die Anweisungen in der Karte Arbeitsanweisungen und die Artikel in den Positionen. Übernommene Anweisungen tragen ein kleines Auto-Symbol vor der Nummer. Sie verhalten sich wie von Hand eingetragene: Planzeit (vorbelegt mit der zuletzt eingetragenen), Zeiterfassung, Werkstattplaner, Löschen.

Damit nichts doppelt erscheint:

- Eine Anweisung, die mit demselben Text schon im Auftrag steht, kommt nicht noch einmal; ebenso ein Artikel, der schon Position ist.
- Ein Auftrag, der aus einem Angebot entsteht, bekommt die Anweisungen, aber keine zusätzlichen Positionen — es gilt, was angeboten wurde.
- Wird im Auftrag das Fahrzeug gewechselt, gehen die noch unberührten Anweisungen des alten Fahrzeugs wieder heraus (nicht abgehakt, keine Zeit gebucht) und dessen einmalige Anweisungen sind wieder offen. Bereits eingefügte Positionen bleiben stehen und werden bei Bedarf von Hand gelöscht.
- Wird ein Auftrag gelöscht, ist eine einmalige Anweisung, die er verbraucht hatte, wieder offen.

Technik: Tabelle `car_instructions_lxcars` (Fahrzeug, Text, `parts_id`, `qty`, `once`, `applied_oe_id`); die Übernahme macht der Trigger `oe_ext_car_instructions_apply` auf `oe_ext` über `car_instructions_apply_lxcars()`, die Summe rechnet `oe_totals_recalc_lxcars()` nach derselben Regel wie `recalcFakturaTotals()`. Herkunft im Auftrag: `oe_instructions_lxcars.car_instruction_id`. Ein Fehler im Trigger verhindert die Fahrzeugzuordnung nicht (er wird als Warnung protokolliert).

### Wartung & Service — fällig

Im Auftrag (Wartung & Service), im Werkstatt-Modus und in der Fahrzeugmaske trägt jedes der vier Wartungsfelder — Zahnriemen Datum, Zahnriemen km-Stand, Bremsflüssigkeit, Nächster Wartungsdienst — rechts einen kleinen Chip **„fällig“**:

- **Rot „fällig“ mit Warnsymbol**: der Monat des Termins ist erreicht oder überschritten (der alte LxCars-Platzhalter „01/99“ zählt damit immer als fällig) oder der km-Stand des Fahrzeugs hat den Zahnriemen-km-Stand erreicht. Nicht klickbar — eine zusätzliche Hand-Markierung gibt es hier nicht, weil der Termin eindeutig ist; eine früher gesetzte Markierung wird dann weder angezeigt noch angeboten und erlischt mit dem nächsten Termin.
- **Gelb „bald fällig“**: Termin in den nächsten zwei Monaten bzw. weniger als 5.000 km Rest.
- **Umrandet „fällig“ mit leerem Kästchen**: nichts anliegend. Ein Klick markiert das Feld von Hand als fällig (z. B. Zahnriemen sichtbar verschlissen, obwohl der Termin noch nicht erreicht ist) — der Chip wird rot mit Haken; ein zweiter Klick nimmt die Markierung zurück.

Ein automatisch erreichter Termin lässt sich nicht wegklicken — er erlischt, sobald das Feld einen **neuen Termin bzw. km-Stand** bekommt (Wartung erledigt). Dasselbe gilt für die Hand-Markierung: neuer Wert im Feld ⇒ Markierung weg. **Steuerkette**: Eine Kette hat weder Wechseltermin noch km-Stand — mit dem Schalter verschwinden die beiden Zahnriemen-Felder, Bremsflüssigkeit und Wartungsdienst bleiben an ihrem Platz. An Stelle der Zahnriemen-Felder steht „Steuerkette“ mit einem eigenen Chip „fällig“ für die Kette — von Hand, etwa wenn sie klappert; im Hinweis der Fahrzeugmaske erscheint das als „Steuerkette“. Die Zahnriemen-Werte bleiben dabei in der Datenbank liegen: Stellt sich der Schalter als Irrtum heraus, bringt ein Klick die Felder samt alten Werten zurück. Beim Umschalten in beide Richtungen erlöschen die Hand-Markierungen, weil sie für das andere Bauteil nicht gelten. Beim Abschluss der letzten Arbeitsanweisung (auch auf dem Weg zur Rechnung) verlangt der Auftrag ausgefüllte Wartungsfelder; ein von Hand gesetztes „fällig“ zählt dabei als Angabe, bei Steuerkette sind keine Zahnriemen-Angaben nötig (`maintenanceMissingFields`). Die Fahrzeugmaske meldet Termine, die mehr als zwei Jahre zurückliegen, als Eingabefehler (Tippfehler wie 03/1934 fallen so auf); einzige Ausnahme ist der bewusst eingetragene Platzhalter „01/99“. Nach vorn gilt je Feld eine eigene Grenze: Zahnriemen bis 12 Jahre (Herstellerintervalle 5–10 Jahre, einzelne länger), Bremsflüssigkeit und Wartungsdienst bis 3 Jahre. Beim Hineinklicken zeigen die Felder die Kurzeingabe als Platzhalter: „MM/JJ TAB“ bei den Terminen (12/27 ⇒ 12/2027), „180 TAB für 180.000 km“ beim Zahnriemen-km-Stand (Zahlen unter 1.000 gelten als Tausender).

Die Karte steht im Auftrag und in der Rechnung (beide schreiben in dasselbe Fahrzeug, bei der Rechnung über `ar_ext`). Bei Anhängern (Fahrzeugart „trailer“ aus den KBA-Daten) gibt es weder die Karte noch den Hinweis — in der Fahrzeugmaske genauso wie im Auftrag und im Werkstatt-Modus. **Mängel im Druck**: Die Rechnung druckt die Mängel unter der Überschrift „Vorhandene Mängel“ (Code, Klasse, Beschreibung) und darunter eine Legende der vorkommenden Klassen (GM = geringer Mangel, EM = erheblicher Mangel, VM = gefährlicher Mangel, VU = verkehrsunsicher, HW = Hinweis), damit der Kunde die Abkürzungen nicht nachschlagen muss (`defect_legend`). Überschrift und Tabelle bleiben zusammen auf einer Seite.

**HU-Warnung im Auftrag**: Damit niemand eine fällige HU übersieht, zeigt die Karte „Wartung & Service“ im Auftrag, in der Rechnung und im Werkstatt-Modus oben einen Hinweis zum HU-Termin des Fahrzeugs: rot bei „HU überfällig“ und „HU diesen Monat fällig“, gelb bei „HU bald fällig“ (in den nächsten zwei Monaten), jeweils mit Termin und der Erinnerung, den Kunden darauf anzusprechen. Der Zähler im Kartenkopf zählt die HU mit. Auch die Fahrzeugmaske zeigt die HU oben im Hinweis neben fälligen Wartungen an, bei Anhängern ebenfalls. Platzhalter-Termine aus älteren Datenbeständen lösen keinen Hinweis aus.

**Mängel übernehmen**: Ein Mangel, der nicht behoben wurde, steht im nächsten Auftrag wieder drin. Sobald ein neuer Auftrag (oder ein Angebot) sein Fahrzeug bekommt und noch keine Mängel hat, übernimmt er die Mängel aus dem letzten anderen Auftrag dieses Fahrzeugs, mit Klasse und Notiz. Der Mechaniker löscht, was inzwischen behoben ist, und ergänzt, was neu dazugekommen ist; dieser Stand geht dann in den übernächsten Auftrag. Ein Auftrag, in dem alle Mängel gelöscht wurden, heißt „alles behoben“, danach wird nichts mehr übernommen. Die alten Aufträge und Rechnungen behalten ihre Mängelliste unverändert, so bleibt nachvollziehbar, worauf der Kunde wann hingewiesen wurde. Technisch ist das der Trigger `defects_carry_over` auf `oe_ext`, er greift deshalb bei jedem Weg, auf dem ein Auftrag entsteht (Maske, Kalender, Anruf, Gutachten-Import). Aufträge aus der Zeit vor dieser Funktion (Stichtag `lxcars_defects_carry_since` in `defaults_oserp`) werden übersprungen, wenn sie keine Mängel haben, weil damals noch nichts übernommen wurde. Bei der Umwandlung (Angebot → Auftrag, Auftrag → Rechnung) gelten wie bisher die Mängel des Quellbelegs.

**Wartungsstand auf der Rechnung**: Der Kunde nimmt mit der Rechnung auch den Wartungsstand seines Fahrzeugs mit nach Hause, also wann Zahnriemen, Bremsflüssigkeit und Wartungsdienst wieder an der Reihe sind. Rechnung und Auftrag drucken dafür unter den vorhandenen Mängeln einen Block „Wartungsstand“: eine Zeile je Wartung mit Termin bzw. km-Stand und dem Status **fällig** oder **bald fällig**. Es gelten dieselben Regeln wie bei den Chips in der Maske, deshalb stimmen Papier und Bildschirm immer überein. Auch eine Wartung, die nur von Hand als „fällig“ markiert ist und keinen Termin hat, erscheint auf dem Beleg. Der Platzhalter 01/1999 wird nicht als Datum gedruckt, die Zeile zeigt dann nur „fällig“. Eine Steuerkette erscheint nur, wenn sie als fällig markiert ist. Ganz oben steht die **Hauptuntersuchung (HU)** mit ihrem Termin: **überfällig**, **fällig** (der HU-Monat ist erreicht) oder **bald fällig** (in den nächsten zwei Monaten). Fällige Wartungen und eine fällige oder überfällige HU (Termin und Status) stehen in Rot, ebenso der Hinweis auf eine überfällige HU. Alles andere bleibt schwarz, damit das Rot auffällt.

**HU auf der Rechnung**: Im Rechnungskopf steht unter dem Kennzeichen der **nächste HU-Termin** (z. B. 02/2028). Ist der HU-Monat erreicht oder schon vorbei, steht der Termin in Rot. Aus den erfassten Mängeln leitet die Rechnung außerdem einen Hinweis in freundlicher Kundensprache ab. Ist ein erheblicher, gefährlicher oder Unfallmangel dabei (EM, VM, VU), heißt es: „Bei der Durchsicht haben wir an Ihrem Fahrzeug Mängel festgestellt, mit denen es die Hauptuntersuchung (HU) derzeit nicht bestehen würde. Ihre nächste HU steht im **Februar 2028** an. Sprechen Sie uns gern an – wir beheben die Mängel rechtzeitig vorher, damit Sie sicher unterwegs sind und die neue Plakette ohne Umweg bekommen.“ Sind es nur geringe Mängel, steht dort, dass das Fahrzeug die HU derzeit bestehen würde, mit der Empfehlung, die Mängel bald beheben zu lassen. Ist der HU-Termin bereits abgelaufen, erscheint in Rot „Die Hauptuntersuchung (HU) Ihres Fahrzeugs ist überfällig – fällig seit 10/2026.“ Weil die HU bis zum Monatsende gilt, ist ein Termin erst ab dem Folgemonat überfällig. Ältere Datenbestände enthalten Platzhalter-Termine (1900, 2050, 2100 …), deshalb wird nur ein Termin gedruckt, der höchstens zwei Jahre zurück und höchstens drei Jahre voraus liegt. Die Texte liegen als Makros `\hunichtbestanden`, `\hunichtbestandentermin`, `\hubestanden`, `\huueberfaellig`, `\naechsterhutermin` in `deutsch.tex` und `english.tex`.

Mängel und Wartungsstand sind gleich breit (volle Seitenbreite) und teilen sich ein Spaltenraster, damit die Spalten beider Tabellen genau untereinander stehen. Die Blöcke haben einheitliche Abstände. Die Tabellenlinien sind fein gehalten (0,25 pt), das sieht ruhiger aus und spart etwas Toner.

Für Vorlagenbauer: `<%if has_wartung%>` mit `<%foreach wartung_label%>` (`wartung_wert`, `wartung_status`), Beschriftungen als Makros `\wartungsstand`, `\wartungart`, `\wartungtermin`, `\wartungstatus` in `deutsch.tex`, Spaltenraster über `\newcolumntype` `\kfzA`/`\kfzB`/`\kfzC` in `invoice.tex`; eingebaut in den Sätzen nurautoprofisdruckvorlagenmitlxcars und schoenert.

Die Markierungen liegen am Fahrzeug (`cars_lxcars.c_zrd_due`, `c_zrk_due`, `c_bf_due`, `c_wd_due`), genau wie die Wartungsfelder selbst — Auftrag und Fahrzeugmaske zeigen also immer denselben Stand. Im Kopf der Karte steht die Anzahl („2 fällig“). Aus dem Auftrag führt der Knopf „Fahrzeug“ im Kopf der Fahrzeugkarte (und das Auto-Symbol in der Aktionsleiste) in die Fahrzeugmaske. Die **Fahrzeugmaske** blendet oben einen einzeiligen Hinweis ein (rot: fällig, gelb: bald fällig) mit allen betroffenen Wartungen nebeneinander und knappem Grund („Termin 01/1999“, „km-Stand 200.000 (fällig ab 180.000 km)“, „noch 3.300 km“, „von Hand markiert“); Zahnriemen Datum und km-Stand bilden darin einen Eintrag „Zahnriemen“. Am Ende der Zeile sitzt der Sprung zur Karte Wartung & Service. Die gleichen Texte stehen in den Tooltips der Chips.

### Reparaturzeit

Jeder Werkstattauftrag misst seine Reparaturzeit von selbst — und druckt sie auf Wunsch auf Auftrag und Rechnung (etwa für den Nutzungsausfall gegenüber der Versicherung).

- **Messung**: Start ist der Abgabetermin, ohne Abgabetermin die Anlage des Auftrags. Ende ist die letzte abgehakte Arbeitsanweisung. Solange noch eine Anweisung offen ist, zeigt das Feld „Reparaturzeit“ in der Karte „Fahrzeug / Auftragsdaten“ die laufende Messung als Platzhalter (z. B. „läuft: 1 Tag 3 Std“); mit dem letzten Haken steht der Wert fest und erscheint sofort in allen offenen Belegmasken. Wird eine Anweisung wieder geöffnet, läuft die Messung weiter
- **Von Hand**: In das Feld einfach „3 Tage“, „4,5 Std“, „1 Tag 2 Std“, „1:30“ oder „90 min“ tippen (eine nackte Zahl gilt als Stunden). Ein eigener Wert hat Vorrang vor der Messung; Feld leeren setzt auf die gemessene Zeit zurück. Das Symbol vor dem Feld zeigt die Quelle (Stoppuhr = gemessen, Stift = von Hand, Dokument = Gutachten)
- **Drucken**: Schalter „Drucken“ hinter dem Feld, Vorgabe aus. Eingeschaltet erscheint die Zeit als „Reparaturdauer“ auf dem Kfz-Auftrag (neben der Fertigstellung) und auf der Rechnung (in den LxCars-Sätzen unter dem Kennzeichen, in den Standardsätzen bei den Belegdaten im Kopf) — in allen mitgelieferten Vorlagensätzen, auch auf Englisch („Repair time“). Druckvariablen: `reparaturzeit` (Text wie „2 Tage 8 Std“), `reparaturzeit_quelle` (auto/manuell/gutachten, z. B. für den Zusatz „laut Gutachten“), Bedingung `<%if reparaturzeit%>`
- **Gutachten**: Beim Gutachten-Import (PDF/Foto) und beim SilverDAT-Import (XML, sofern die Kalkulation eine Reparaturdauer ausweist) wird die Reparaturdauer in Tagen übernommen und der Druckschalter eingeschaltet — im Vorschaudialog abwählbar
- **Rechnung**: Bei der Umwandlung wandert der Wert samt Druckschalter mit in die Rechnung, wo er sich ebenso ändern lässt
- **Belegchronik**: Jede Änderung (gemessen, von Hand, Gutachten, Druckschalter) steht im Verlauf des Belegs

Technik: Spalten `reparaturzeit_minuten`, `reparaturzeit_drucken`, `reparaturzeit_quelle` in `oe_ext`/`ar_ext`; die Messung erledigen die Trigger `instructions_reparaturzeit_sync` (Anweisungen) und `oe_ext_reparaturzeit_bringetermin` (Abgabetermin geändert) über `reparaturzeit_sync()` in der Datenbank — es läuft kein Cron, nichts muss aktualisiert werden.

## Mechaniker-Modus

Der Mechaniker-Modus ist eine vereinfachte Ansicht für Werkstattmitarbeiter.

### Aktivierung

Unter **Einstellungen > LxCars > Mechaniker-Modus**:
- "Mechaniker-Modus aktiviert" ankreuzen
- Mitarbeiter-Gruppe wählen (welche Benutzergruppe den Modus sieht)

### Funktionen

- **Meine Aufträge**: Zeigt nur Aufträge an denen der Mechaniker zugewiesen ist
- **Anweisungen abhaken**: Erledigte Arbeiten als "fertig" markieren
- **Timer**: Start/Stopp-Zeitmessung pro Anweisung
- **Ersatzteil anfordern**: Teile direkt aus dem Auftrag beim Lager/Einkauf anfordern (mit Foto-Upload)
- **Mängel erfassen**: TÜV-Mängel mit Code und Klasse dokumentieren
- **AAG-Online / HGS-Data**: Fahrzeug direkt aus dem Auftrag (Kopfzeile) und aus der Fahrzeugansicht an die Portale übergeben
- **TecDoc-Ktype & Motorcodes**: beim ersten Öffnen eines Fahrzeugs einmalig automatisch über AAG-Online ermittelt (Spalte `aag_checked_at`); danach nur noch auf Knopfdruck am Ktype-Chip oder nach Änderung von HSN/TSN/FIN
- **Reifenetiketten drucken**: Sommer-/Winterreifen-Etiketten auch aus der schreibgeschützten Fahrzeugansicht

### Ersatzteil-Anforderungen

Ein Mechaniker kann Teile anfordern:
1. Beschreibung eingeben oder aus Artikelstamm wählen
2. Optional: Foto aufnehmen
3. Optional: Lieferant wählen
4. Status-Workflow: **Angefordert** → **Bestellt** (durch Büro) → **Eingetroffen**

Offene Anforderungen erscheinen als rote Chips in der **Infoleiste** — so sieht das Büro sofort wenn ein Mechaniker Teile braucht.

### Bilder und Videos am Auftrag

Fotos und Videos zum Auftrag – Schadstellen, verschlissene Teile, ein Geräusch, der Zustand bei Annahme – direkt aus der Auftragsmaske, im Büro wie am Tablet in der Werkstatt. Nur bei aktivem LxCars und nur bei Aufträgen.

**Aufnehmen und hochladen**

- Karte **Bilder und Videos** unter den Arbeitsanweisungen (Auftragsmaske und Mechaniker-Ansicht)
- **Foto aufnehmen** öffnet die Kamera in der Anwendung: Das Kamerabild bleibt nach dem Auslösen stehen, mehrere Fotos lassen sich hintereinander aufnehmen und laden im Hintergrund hoch; **Fertig** schließt die Kamera. Der Browser fragt beim ersten Mal nach dem Kamerazugriff. Voraussetzung ist HTTPS – ohne HTTPS oder bei verweigertem Zugriff öffnet sich die Kamera-App des Geräts (ein Foto je Aufruf)
- **Video aufnehmen** öffnet dieselbe Kamera im Videomodus: Der rote Knopf startet und beendet die Aufnahme, eine Uhr zeigt die Länge; jeder Clip lädt sofort im Hintergrund hoch, die Kamera bleibt für den nächsten offen. Der Umschalter **Foto | Video** wechselt jederzeit zwischen beiden. Der Browser fragt beim ersten Mal nach dem Mikrofon – ohne Freigabe läuft die Aufnahme ohne Ton. Wird die Kamera während einer Aufnahme geschlossen, bleibt der Clip erhalten. Kann der Browser nicht filmen (kein HTTPS, sehr alter Browser), öffnet sich auf Tablet und Handy die Kamera-App des Geräts
- **Dateien wählen** öffnet die Galerie bzw. den Dateidialog für Bilder und Videos (mehrere auf einmal). Am Schreibtisch lassen sich Dateien auch einfach auf die Karte ziehen
- Jedes Bild wird im Browser auf höchstens 2000 Pixel Kante verkleinert (JPEG, Drehung nach EXIF) und sofort hochgeladen
- Videos (MP4, MOV, WebM, 3GP bis 1 GB) gehen in Stücken von 1 MB hoch – das funktioniert auch mit der üblichen 2-MB-Grenze von php-fpm; die Kachel zeigt den Fortschritt in Prozent
- Nach dem Hochladen verkleinert der Server jedes Video im Hintergrund auf höchstens 1280 Pixel Kante (H.264/AAC als MP4). Damit spielt es in jedem Browser, passt meist in eine WhatsApp-Nachricht und braucht einen Bruchteil des Platzes. **Das große Original wird dabei ersetzt.** Solange das läuft, zeigt die Kachel ein Zahnrad; das Video ist schon abspielbar. Voraussetzung: `ffmpeg` auf dem Server – ohne ffmpeg bleibt das Video, wie es hochgeladen wurde, und die Kachel zeigt ein Symbol statt eines Standbilds

**Ablage**

- Unter dem Fahrzeug: `fahrzeuge/{Fahrzeug}/auftraege/{Auftragsnummer}/` – hat der Auftrag noch keine Nummer, heißt der Ordner nach dem Belegdatum (`2026-11-27`). Die Dateien erscheinen damit im Dateidialog des Fahrzeugs und, über die Verknüpfung des Fahrzeugs, im Reiter **Dateien** der Kundenakte
- Neutraler Dateiname (Zeitstempel), weil der Kunde ihn beim Versand und im Kundenportal sieht
- Nur ein Auftrag ohne Fahrzeug legt im Dokumentenordner des Kunden unter `auftraege/{Auftragsnummer}/` ab
- Eine Datei bleibt, wo sie abgelegt wurde, auch wenn am Auftrag später Fahrzeug oder Nummer wechseln. Bilder aus der Zeit vor dieser Regel liegen weiter im Kundenordner und funktionieren unverändert

**Betrachter**

- Klick auf eine Kachel öffnet den Betrachter; Videos spielen dort mit Vorspulen
- **Bildunterschrift** und, sobald ein Kundenportal eingeschaltet ist, der Schalter **Für den Kunden sichtbar** (nur Bilder)
- Menü **⋮**: **Herunterladen**, **Original wiederherstellen** (bei markierten Bildern), **Löschen**

**Markieren**

- **Markieren** im Betrachter öffnet das Bild zum Einzeichnen: **Pfeil**, **Kreis**, **Rechteck** und **Stift** in vier Farben und zwei Strichstärken, mit Maus, Finger oder Stift. **Rückgängig** (auch Strg+Z) nimmt die letzte Markierung zurück
- **Speichern** ersetzt das Bild am Auftrag; die Kachel trägt dann ein Stift-Symbol. Das unbearbeitete Bild hebt der Server unter `.orig/` auf – **Original wiederherstellen** holt es zurück

**Senden**

- **Senden** in der Karte (alle Dateien zur Auswahl) oder im Betrachter (diese eine Datei) öffnet den Versand: Dateien an- und abwählen, Weg wählen, Empfänger und Text prüfen, senden
- Wege: **WhatsApp**, **Telegram**, **E-Mail**, **SMS**. Nicht eingerichtete Wege sind ausgegraut; Telegram geht nur an Kunden, die mit dem Bot verknüpft sind. Der zuletzt benutzte Weg ist beim nächsten Mal vorgewählt
- Der Empfänger ist aus dem Kunden des Auftrags vorbelegt (zuerst die Nummer, mit der er zuletzt per WhatsApp geschrieben hat, dann Stammnummer, Zusatznummern und Ansprechpartner) und lässt sich frei überschreiben
- WhatsApp und Telegram: jede Datei als eigene Nachricht, der Text steht an der ersten. Außerhalb des 24-Stunden-Fensters von WhatsApp gehen Dateien wie bei Belegen über die hinterlegte Vorlage
- E-Mail: alle Dateien als Anhang einer Nachricht, mit Eintrag im E-Mail-Journal des Auftrags
- SMS: je Datei eine SMS mit Link (gültig laut SMS-Einstellung, Vorgabe 90 Tage) – der einzige Weg ohne Größengrenze
- Grenzen je Datei: WhatsApp 5 MB je Bild und 16 MB je Video, Telegram 10 MB je Foto und 50 MB je Video, E-Mail nach **Maximale Nachrichtengröße** der Firmenkonfiguration. Zu große Dateien markiert der Dialog vor dem Senden und bietet an, sie abzuwählen
- Die Dateien gehen vom Server an den Dienst, nicht durch den Browser

**Kundenportal**

- Der angemeldete Kunde sieht die Bilder im Kundenkonto unter **Belege → Aufträge** – in der Liste die Anzahl, in der Ansicht des Auftrags die Bilder als Kacheln mit Unterschrift, ein Klick zeigt das Bild groß. Voraussetzung: Die Webseite zeigt Aufträge im Kundenkonto (Firmenkonfiguration → Kundenportal → Belege im Kundenkonto → **Aufträge**). An Rechnungen erscheinen die Bilder nicht. **Videos zeigt das Kundenkonto noch nicht**
- **Jedes neue Bild ist für den Kunden freigegeben.** Soll der Kunde ein Bild nicht sehen (interne Notiz, fremdes Kennzeichen im Bild), den Schalter **Für den Kunden sichtbar** im Betrachter abschalten
- Der Kunde bekommt nur Bilder seiner eigenen Aufträge: Kunde und Freigabe werden bei jedem Abruf geprüft

**Technik**

- Tabelle `oe_images_lxcars` hält je Datei Ordner (`rel_dir`), Art (`media_type`), Größe, Unterschrift, Freigabe, Uploader und Bearbeitungsstand; Vorschaubilder liegen versteckt unter `.thumbs/`, Originale markierter Bilder unter `.orig/` neben der Datei
- Das Verkleinern eines Videos startet `uploadOrderVideoChunk` als Hintergrundlauf (`backend/cli/order-video-transcode.php`, niedrige Priorität, zwei Threads); ist es fertig, lädt die offene Auftragsmaske die Karte automatisch nach
- Lädt der Mechaniker am Tablet eine Datei hoch, lädt die im Büro offene Auftragsmaske die Karte automatisch nach (SSE)

## KI-Funktionen

### KI-Chat pro Fahrzeug

Jedes Fahrzeug hat einen eigenen KI-Chat. Der Assistent kennt:
- Alle Fahrzeugdaten (Hersteller, Modell, Motor, Baujahr)
- Auftragshistorie (was wurde schon gemacht)
- Technische Spezifikationen aus der KBA-Datenbank

Typische Fragen: "Was könnte bei diesem Fehlerbild die Ursache sein?", "Welches Öl braucht dieser Motor?", "Wann war der letzte Zahnriemenwechsel?"

Der System-Prompt ist konfigurierbar unter **Einstellungen > LxCars > KI-Chat System-Prompt**.

### KI-Positionsvorschläge

Beim Erstellen eines Auftrags kann die KI basierend auf den Arbeitsanweisungen passende Artikelpositionen vorschlagen. Die Vorschläge basieren auf:
- Den Arbeitsanweisungen des aktuellen Auftrags
- Der Auftrags-/Rechnungshistorie des Kunden (gewichtet nach Alter)
- Den Fahrzeugdaten

### Gutachten-Import (PDF/Foto)

Fremde Schadengutachten und Kostenvoranschläge ohne Schnittstelle – PDF oder Foto eines beliebigen Sachverständigen, einer Versicherung, aus DAT/Audatex oder einer anderen Werkstatt – liest die KI aus und füllt damit den Auftrag. Nichts muss mehr abgetippt werden.

- Schaltfläche **Gutachten (PDF)** in der Aktionsleiste des Auftrags (nur bei aktivem LxCars); Datei wählen, Claude liest alle Seiten, dann erscheint die Vorschau
- **Fahrzeug**: Kennzeichen, FIN, Hersteller/Modell, Erstzulassung, Farbe. Hat der Auftrag noch kein Fahrzeug, wird es angelegt und verknüpft; ein verknüpftes Fahrzeug wird nur um leere Felder ergänzt, nie überschrieben. Gehört das Kennzeichen einem anderen Kunden, fragt das System wie beim Schnellanlegen nach
- **Auftrag**: km-Stand, Gutachten-Nr., Datum, Sachverständiger, Versicherung, Schadennummer und Schadenbeschreibung in die internen Notizen; die Schadennummer zusätzlich als Kundenauftragsnummer (falls leer)
- **Reparaturdauer**: Die Reparaturdauer laut Gutachten (Tage) wird als Reparaturzeit des Auftrags übernommen und zum Druck markiert (siehe „Reparaturzeit“ unter Werkstattaufträge); im Dialog abwählbar
- **Positionen** wie beim SilverDAT-Import: Ersatzteile (Teilenummer nur, wenn gedruckt), Arbeitslohn in AW/Std mit Verrechnungssatz, Lackierlohn und -material, Nebenkosten (Kleinteile, Entsorgung, Achsvermessung …). Wertminderung, Nutzungsausfall, Gutachterkosten, Restwert und Summenzeilen werden bewusst nicht übernommen
- Jede Position ist in der Vorschau abwählbar; die Summe der gewählten Positionen wird mit den Reparaturkosten laut Gutachten abgeglichen, Abweichungen über 1 % werden markiert
- Die Datei wird im Fahrzeugordner unter `gutachten/` abgelegt (ohne Fahrzeug beim Kunden)
- Modell je Mandant unter **Firmeneinstellungen → KI** (Assistent „Gutachten-Import", Vorgabe Claude Opus 5); im Dialog lässt es sich für die Sitzung umschalten und das Dokument erneut auslesen

### Weroni Rechtsprüfung (Gutachten)

Auf Knopfdruck prüft Weroni als digitale Rechtsassistentin der Werkstatt das importierte Gutachten komplett – auch die Teile, die nicht als Positionen in den Auftrag wandern – trifft eine Entscheidung und formuliert die Kommunikation.

- **Prüfpunkte**: Reparaturkosten + Wertminderung gegen Wiederbeschaffungswert, 130-%-Regel, Wiederbeschaffungsaufwand (WBW − Restwert), Abrechnungsart und MwSt./Vorsteuerabzug, Stunden- und Lacksätze, Wertminderung, Nutzungsausfall (Tage, Gruppe, Tagessatz), Sachverständigenkosten, Unkostenpauschale, Restwertangebote, Haftpflicht/Kasko und Quote, Risiken für die Werkstatt (Abtretung, Werkstattrisiko, Kürzungen)
- **Entscheidung mit Ampel**: Reparatur freigeben (grün), 130-%-Fall mit Auflagen (gelb), wirtschaftlicher Totalschaden oder Rückfrage (rot) – begründet mit Zahlen; wird in die internen Notizen des Auftrags geschrieben
- **Ansprüche des Kunden** gegenüber der gegnerischen Haftpflicht als Aufstellung mit Beträgen und Rechtsgrundlage; Empfehlung für einen Anwalt, wenn sinnvoll (Kosten trägt im Haftpflichtfall der Gegner)
- **Kommunikation**: fertiger, editierbarer Text an den Kunden (E-Mail oder WhatsApp, ohne Beleg-PDF) und ein förmliches Schreiben an die Versicherung (Reparaturfreigabe / Kostenübernahme, als E-Mail oder zum Kopieren); jeder Versand wird mit Kanal, Empfänger und Zeit protokolliert
- Button **Waage** in der Aktionsleiste: nach dem Gutachten-Import startet „Jetzt prüfen" die Prüfung (die ausgelesenen Daten werden beim Import gespeichert, auch nach dem Neuladen verfügbar); danach öffnet er die letzte Prüfung jederzeit wieder, „Erneut prüfen" wiederholt sie mit dem gewählten Modell
- Modell je Mandant unter **Firmeneinstellungen → KI** (Assistent „Weroni Rechtsprüfung (Gutachten)", Vorgabe Claude Opus 5)
- Hinweis: fachliche Einschätzung, keine Rechtsberatung im Sinne des Rechtsdienstleistungsgesetzes – Weroni sagt das im Kundentext selbst

## HU-Serienbrief

Automatisierter Versand von Erinnerungsschreiben für fällige Hauptuntersuchungen (TÜV).

### Einrichtung

Unter **Einstellungen > LxCars**:
- **HU-Vorlauf Monate**: Wie viele Monate vor Fälligkeit erinnert wird (Standard: 2)
- **HU-Brief Text**: Vorlage für das Anschreiben mit Platzhaltern (`{anrede}`, `{name}`, `{fahrzeugliste}`, `{mitarbeiter}`)
- **WhatsApp-Versand**: Optional per WhatsApp statt Brief

### Ablauf

1. Menüpunkt "HU-Serienbrief" öffnen
2. Liste zeigt alle Kunden deren Fahrzeuge bald TÜV brauchen
3. Kunden mit "Kein Serienbrief" sind ausgeschlossen
4. Briefe generieren und versenden

## Auswertungen / Reports

### Mechaniker-Auswertung

Zeigt pro Mitarbeiter:
- Erledigte Anweisungen pro Tag/Woche/Monat
- Geplante vs. tatsächliche Arbeitsminuten — zugerechnet zum Tag des Arbeitsbeginns (automatisch protokollierte Timer-Sitzungen)
- Bearbeitete Aufträge
- Arbeitszeitberechnung (mit Pausenabzug)

Die Arbeitszeiten sind konfigurierbar unter **Einstellungen > LxCars > Zeiterfassung** (Arbeitsbeginn, -ende, Pausen).

### Leistung der Mechaniker (Personal → Leistung)

Mit aktiviertem LxCars bekommt das Personal-Modul den Reiter **Leistung** (auch im Personal-Menü). Er ist nur sichtbar mit dem kivitendo-Recht **Produktivität** oder als Mitglied der konfigurierten Werkstattleitungs-Gruppe; das Backend prüft dasselbe.

Links stehen alle Mechaniker (Mitarbeitergruppe des Mechaniker-Modus) mit Kurzverlauf, oben wird der Zeitraum gewählt (Woche, Monat, Quartal, Jahr, blättern, „Heute"). Jede Kennzahl trägt den Vergleich zur Vorperiode. Ein Aufruf liefert die Daten aller Mechaniker, der Wechsel zwischen ihnen lädt nichts nach.

**Alle** — Vergleich des Teams:
- Kennzahlen: Ist-Stunden, Leistungsgrad (Vorgabe ÷ Ist), Auslastung, erledigte Anweisungen, anteiliger Arbeitslohn
- **Leistungsmatrix**: Auslastung gegen Leistungsgrad je Mechaniker, Kreisgröße = Stunden, Quadranten mit Team-Durchschnitt; Klick öffnet den Mechaniker
- Stunden Ist gegen Vorgabe je Mechaniker, Team-Stunden je Tag/Woche/Monat gestapelt
- Rangliste mit Verlauf, Veränderung zur Vorperiode, Urlaubstagen, Umsatz
- **Größte Unterschiede im Team**: Tätigkeiten, bei denen schnellster und langsamster Mechaniker am weitesten auseinanderliegen — Hinweis auf Schulung oder falsche Vorgabezeit
- Erkenntnisse in Textform (bester Leistungsgrad, Umsatzanteil, Trend, laufende Timer)

**Einzelner Mechaniker**:
- Kennzahlen mit Vorperiode und Team-Wert, Platz in der Rangliste, laufender Timer mit Sprung zum Auftrag
- Stunden und Leistungsgrad je Tag/Woche/Monat (100-%-Linie)
- **Stärken und Schwächen**: Zeit je Tätigkeit gegenüber dem Team-Durchschnitt derselben Tätigkeit
- **Aktivitätsprofil**: Erledigungen nach Wochentag und Uhrzeit
- Tätigkeitstabelle mit Anzahl, Ø Ist, Ø Vorgabe, Ø Team und Abweichung

**Plausibilität** (bei „Alle" für das ganze Team, beim Mechaniker nur für ihn) — prüft jede erfasste Zeit des Zeitraums:
- **Über Arbeitszeit**: Tage, an denen ein Mechaniker mehr als die Netto-Arbeitszeit je Tag (Arbeitsbeginn/-ende/Pausen der Zeiterfassung, z. B. 8 h) erfasst hat, mit allen Aufträgen des Tages. Plausible mehrtägige Arbeiten, die zur Vorgabe passen, zählen nicht mit, weil sie nur am Erledigungstag landen.
- **Timer vergessen?**: eine einzelne Anweisung länger als ein Arbeitstag und mindestens doppelt so lang wie ihr Vergleichswert
- **Ungewöhnlich hoch**: mindestens das Dreifache des Vergleichswerts und 30 min darüber
- **Ungewöhnlich niedrig**: höchstens ein Drittel des Vergleichswerts (ab 20 min Vergleichswert), z. B. Timer nur kurz gestartet oder Vorgabe zu hoch
- Vergleichswert ist die Vorgabezeit, ohne Vorgabe der Median derselben Tätigkeit im Team über 365 Tage
- Filter-Chips je Art, Auftragsnummern öffnen direkt den Auftrag; Mechaniker-Liste und Rangliste zeigen die Anzahl der Auffälligkeiten, die Erkenntnisse nennen die Stunden aus vermutlich vergessenen Timern

**Aufträge im Zeitraum** (einzelner Mechaniker): alle bearbeiteten Aufträge mit Kennzeichen, Kunde, Arbeiten, Ist und Vorgabe; Klick öffnet den Auftrag. Ein Klick auf einen Balken im Stunden-Diagramm filtert die Liste auf diesen Tag, diese Woche oder diesen Monat. Im Tagesraster zeigt das Diagramm die Arbeitszeit als Linie und Tage darüber rot; extreme Ausreißer werden abgeschnitten, damit die übrigen Tage lesbar bleiben.

Berechnung: Auslastung = Ist-Minuten ÷ (Arbeitstage Mo–Fr abzüglich genehmigter Urlaubstage aus der Urlaubsplanung × Nettominuten je Tag aus der Zeiterfassungs-Konfiguration). Arbeitslohn = Netto-Dienstleistungspositionen des Auftrags, anteilig nach den Ist-Minuten des Mechanikers am Auftrag.

**Zeitpunkt der Arbeit:** Ist-Zeit zählt am Tag des **Arbeitsbeginns**, nicht der Fertigstellung. Dafür hält das System jede Timer-Sitzung automatisch fest (Start, Stopp, Nettominuten, Mechaniker) — der Mechaniker bedient nur wie bisher Start und Stopp. Läuft ein Timer über Nacht oder mehrere Tage, wird die Sitzung tageweise geteilt und jeder Tag mit seinen Nettominuten bewertet. Von Hand nachgetragene Ist-Minuten zählen ab dem Eintrag rückwärts. Eine Anweisung gehört zum Zeitraum ihres ersten Arbeitsbeginns; für Altdaten ohne Protokoll wird der Beginn aus Fertigstellung minus Nettominuten (Arbeitstage rückwärts) geschätzt. Dieselbe Regel gilt für die Mechaniker-Auswertung im Benutzermenü.

## Etikettendruck

### Gelbes Etikett (Auftragszettel)

Wird am Fahrzeugschlüssel befestigt. Druckt:
- Kennzeichen
- Kundenname
- Auftragsnummer

### Reifenetikett

4 Stück pro Satz (alle Radpositionen). Druckt:
- Kennzeichen
- Reifengröße
- Lagerposition

Die Drucker werden unter **Einstellungen > LxCars > Etikettendrucker** konfiguriert (Zuordnung zu ZPL-fähigen Etikettendruckern).

## ANPR — Kennzeichenerkennung

Siehe separate Dokumentation: [ANPR](anpr.md)

## Konfiguration

Alle LxCars-Einstellungen finden sich unter **Einstellungen > LxCars**:

| Einstellung | Beschreibung |
|------------|-------------|
| API-Key (Anthropic) | Für KI-Chat und Positionsvorschläge |
| KI-Chat System-Prompt | Persönlichkeit des KI-Assistenten |
| Anweisungs-Präfix/-Nummer | Nummernkreis für Arbeitsanweisungen |
| Auftragsstatus | Kommagetrennte Liste (z.B. "Angenommen, In Arbeit, ...") |
| KFZ-Ort Optionen | Wo steht das Fahrzeug (für Auftragsansicht) |
| HU-Einstellungen | Vorlauf, Brieftext, WhatsApp |
| Termin-Defaults | Abgabe-/Fertigstellungszeit, Zeitbereich |
| Zeiterfassung | Arbeitsbeginn, -ende, Pausen |
| Mechaniker-Modus | Aktivierung, Mitarbeiter-Gruppe |
| Etikettendrucker | Zuordnung gelbes Etikett / Reifenetikett |

## Spezialwerkzeug

Spezialwerkzeuge werden unter **Lager → Spezialwerkzeug** eingelagert und per KI den passenden Fahrzeugen zugeordnet; Fahrzeugansicht und Werkstattauftrag zeigen, welches Werkzeug passt und wo es liegt. Mit der Shop-Erweiterung lassen sich die Werkzeuge verleihen und verkaufen. Eigene Seite: [Spezialwerkzeug](spezialwerkzeug.md).

## Eigener Fahrzeugscheinscanner

Statt der externen API fahrzeugschein-scanner.de kann ein Dienst auf dem eigenen Server die Fahrzeugscheine auslesen (RapidOCR, nur CPU, Port 3003 lokal). Umschalter: Firmenkonfiguration → LxCars → „Eigenen Fahrzeugscheinscanner benutzen". Installation: `install/install.sh --only fsscanner`, Beschreibung in `backend/fahrzeugschein-scanner/README.md`.

## Eingangsverzeichnis für Fahrzeugscheine (Dokumentenscanner)

Statt den Fahrzeugschein mit dem Handy zu fotografieren und hochzuladen, legt ein Dokumentenscanner (z. B. ScanSnap iX1600, eine Taste) den Schein flach gescannt direkt auf dem Server ab — die Erkennungsrate ist dadurch deutlich höher als beim geknickten Foto.

- **Verzeichnis je Mandant** mit aktiver LxCars-Erweiterung, Standard `/home/<oserp-benutzer>/Fahrzeugscheine/<db>/` (z. B. `/home/work/Fahrzeugscheine/ap_rebuild`). Das überwachte Verzeichnis steht in Firmenkonfiguration → LxCars im Feld „Überwachtes Verzeichnis“ (vorbelegt, änderbar, kopierbar); der Dienst legt es an.
- **Sofortige Verarbeitung, kein Cron**: der Dienst `oserp-fahrzeugschein-eingang` überwacht alle Eingangsverzeichnisse per inotify. Eine neue Datei (jpg, jpeg, png, pdf) wird erkannt, sobald der Scanner sie fertig geschrieben hat, durch den konfigurierten Scanner geschickt (eigener Scanner oder fahrzeugschein-scanner.de) und erscheint sofort in der **Scanliste** — auf allen offenen Arbeitsplätzen (SSE), mit Dateiname. Von dort wird wie beim Upload Kunde und Fahrzeug angelegt; das Originalbild wandert mit ins Fahrzeug.
- **PDF** vom Scanner wird vorab zur Bildseite gerastert (pdftoppm), damit auch hier ein Originalbild entsteht.
- **Ablage**: erkannte Dateien wandern nach `verarbeitet/` (30 Tage aufbewahrt), nicht erkannte nach `fehler/` mit `<datei>.fehler.txt` als Begründung. Die Firmenkonfiguration zeigt Dienststatus, wartende Dateien, letzte Verarbeitung und die jüngsten Fehler.
- **Mandanten**: der Dienst liest die Mandantenliste jede Minute neu — wird LxCars für eine Firma aktiviert, legt er ihr Verzeichnis an und überwacht es ab dann; bei Deaktivierung endet die Überwachung, das Verzeichnis bleibt.

Einrichtung: `install/install.sh --only fseingang` (Unit-Vorlage `install/oserp-fahrzeugschein-eingang.service`, Dienst läuft als OSERP-Benutzer mit `php -d ffi.enable=true`, ohne FFI Verzeichnisabfrage im Sekundentakt). Die Scanner-Software speichert direkt in das Verzeichnis (etwa über eine Freigabe des Servers).
