---
title: Gesamtübersicht aller Features
summary: Vollständige Aufstellung von Kernsystem und Erweiterungen in einem Dokument — die maschinenlesbare Feature-Liste
group: core
category: Übersicht
order: 0
status: stable
kind: overview
---

# OpensourceERP — Gesamtübersicht aller Features

Vollständige Aufstellung dessen, was OpensourceERP kann — Kernsystem und die Zusatzfunktionen, die erst mit eingeschaltetem **LxCars** erscheinen.

**Legende**

| Kennzeichnung | Bedeutung |
|---|---|
| *(Kern)* | immer verfügbar |
| *(LxCars)* | nur bei aktivierter Erweiterung `lxcars` |
| *(Shop)* | nur bei aktivierter Erweiterung `shop` |
| *(Schalter)* | eigener Feature-Schalter in der Firmenkonfiguration |
| *(extern)* | benötigt Zugangsdaten/Vertrag eines Drittanbieters |

---

## Inhalt

**Teil A — Kernsystem**
1. [Banking](#1-banking)
2. [Buchhaltung](#2-buchhaltung)
3. [Kasse / Kassenbuch](#3-kasse--kassenbuch)
4. [Lager & Inventur](#4-lager--inventur)
5. [Faktura / Belege](#5-faktura--belege)
6. [CRM — Kunden & Lieferanten](#6-crm--kunden--lieferanten)
7. [Artikel & Preise](#7-artikel--preise)
8. [Kommunikation](#8-kommunikation)
9. [Organisation & Wissen](#9-organisation--wissen)
10. [Personal (HR)](#10-personal-hr)
11. [KI-Funktionen](#11-ki-funktionen)
12. [Kamera & Überwachung](#12-kamera--überwachung)
13. [Versand, Bezahlung, Marktplätze](#13-versand-bezahlung-marktplätze)
14. [System, Rechte, Mandanten](#14-system-rechte-mandanten)
15. [Developer- & Admin-Werkzeuge](#15-developer--admin-werkzeuge)

**Teil B — LxCars**

16. [Was LxCars zusätzlich freischaltet](#16-lxcars--was-zusätzlich-dazukommt)
17. [Spezialwerkzeug](#17-spezialwerkzeug-lxcars)

**Teil C — Shop**

18. [Was die Shop-Erweiterung freischaltet](#18-shop--webshop-anbindung-shop)

**Anhang**

- [Feature-Schalter im Überblick](#anhang-a--feature-schalter)
- [Konfigurations-Tabs](#anhang-b--konfigurations-tabs)
- [Hintergrunddienste & Cronjobs](#anhang-c--hintergrunddienste--cronjobs)

---

# Teil A — Kernsystem

## 1. Banking

Alle Bankfunktionen liegen in einem Hub mit neun Reitern: **Umsätze · Überweisungen · Liquidität · Lastschriften · Vorlagen · Daueraufträge · Mandate · Abgleich · Konten**.

### 1.1 Bankanbindung per FinTS *(extern)*

- Direktanbindung an deutsche Banken über **FinTS/HBCI** (phpFinTS 3.x)
- **Automatische FinTS-URL-Ermittlung** aus der Bankleitzahl (mitgelieferte BLZ-Datenbank)
- **BIC- und Banknamen-Auflösung aus der IBAN**
- **PIN-Speicherung verschlüsselt** in der Firmenkonfiguration (optional) — inkl. Laden und Löschen
- **Trust-Anker / Gerätekennung**: der Kundensystem-Zustand wird gespeichert, damit nicht bei jedem Abruf eine neue TAN fällig wird
  - **Keep-Alive im Hintergrund** — frischt den Trust-Anker automatisch auf (alle 45 Minuten, für alle Konten mit gespeicherter PIN)
- **TAN-Verfahren**: Auswahl des Verfahrens inkl. TAN-Medium, Unterstützung für **decoupled-TAN** (Push-Freigabe in der Banking-App)
- **FinTS-Produkt-ID** pro Betreiber hinterlegbar (Pflicht nach FinTS-Spezifikation)
- **Debug-Logging** für die FinTS-Kommunikation zuschaltbar

### 1.2 Kontoumsätze

- **Umsatzabruf** von der Bank, Import ohne Dubletten
- **Kontostandsabfrage** direkt bei der Bank
- Umsatzliste mit **Zuordnungsstatus** (nicht zugeordnet / zugeordnet / verbucht / ignoriert)
- Einzelumsatz-Detailansicht
- Umsätze als **ignoriert** markieren und zurücksetzen
- **Kontostatistik** je Konto (Zusammenfassung, Ein-/Ausgänge)
- **Export als CSV** und **als PDF-Kontoauszug**

### 1.3 Überweisungen (SEPA)

- Überweisungsauftrag als **Entwurf** anlegen, ändern, löschen
- **Einzel-, Sammel-, Sofort- und Termin-Überweisung** (PAIN.001.001.03, Segmente HKCCS / HKCSE / HKCCM / HKCME)
- **Sammelüberweisung**: mehrere Aufträge in einem PAIN-Batch mit einer TAN
- **VoP-Prüfung (Verification of Payee)** — Namensabgleich vor Absendung
  - positiver Abgleich → direkt TAN
  - Abweichung (RVMC/RVNM/RVNA) → Bestätigungsdialog, danach Absendung
  - Opt-out möglich für Banken ohne VoP
- **IBAN-Validierung** nach Format, Länderlänge und MOD-97-Prüfsumme
- **SEPA-Zeichensatz-Bereinigung** (verhindert Bankfehler 9010 bei Umlauten/Sonderzeichen)
- **Empfänger-Autocomplete** über Kunden und Lieferanten
  - neuen Empfänger direkt aus dem Dialog anlegen
  - IBAN/BIC dauerhaft am Kunden bzw. Lieferanten speichern
- **Überweisung aus Eingangsrechnung** erzeugen (ein Klick aus der offenen Verbindlichkeit)
- **Überweisungsbestätigung als PDF**
- **Statusnachverfolgung**: Entwurf → wartet auf TAN → eingereicht → ausgeführt
  - **automatischer Abgleich** eingereichter Aufträge gegen tatsächliche Buchungen
  - **Verfall** alter „eingereicht"-Aufträge nach konfigurierbarer Frist
  - manueller Anstoß von Abgleich und Verfall

### 1.4 Überweisungsvorlagen

- Vorlagen mit **Gruppen** (z. B. „Monatliche Fixkosten")
- Gruppen anlegen, umbenennen, löschen, farblich kennzeichnen
- Vorlagen anlegen, ändern, aktivieren/deaktivieren, löschen
- **Sammelanlage**: aus mehreren Vorlagen auf einmal Überweisungen erzeugen
- **Platzhalter** in Verwendungszweck und Betrag (client-seitig aufgelöst, z. B. Monat/Jahr)

### 1.5 Daueraufträge

- Dauerauftrag anlegen, ändern, löschen
- Frequenzen: **wöchentlich, monatlich, quartalsweise, jährlich**
- **Pausieren / reaktivieren / beenden**
- **Nächstes Ausführungsdatum** wird automatisch berechnet
- **Sofort ausführen** — erzeugt einen Überweisungsentwurf

### 1.6 SEPA-Lastschrift

- Lastschriftaufträge laden, anlegen, löschen (Entwürfe)
- **Einzug an die Bank senden** (PAIN.008.003.02, SEPA Core) inkl. TAN-Schritt
- **SEPA-Mandate**: anlegen, aktualisieren, widerrufen, löschen
- Mandatsarten **RCUR / FRST / FNAL / OOFF**, Gläubiger-ID, Mandatsreferenz, Höchstbetrag, Erteilungs- und Widerrufsdatum

### 1.7 Zuordnung & Verbuchung (Abgleich)

- **Offene Posten laden** für die Zuordnung — Debitoren (AR) **und** Kreditoren (AP)
- **Automatisches Matching** über Regeln
  - Regelkriterien: IBAN, Kundenname, Verwendungszweck, Betragsbereich, Buchungsschlüssel
  - Regeln anlegen, ändern, löschen
- **Zuordnungskandidaten je Umsatz** mit Konfidenzbewertung, sortiert
- **Manuelle Zuordnung** und **Zuordnung aufheben**
- **Verbuchen** in das Hauptbuch (`acc_trans`, kivitendo-kompatibel)
- **Storno** — Buchung eines Bankumsatzes rückgängig machen
- **Sammelzahlung**: ein Bankumsatz gegen mehrere Rechnungen, jede Rechnung erhält ihren Anteil als eigene Buchungszeile

### 1.7a Sammelbuchung

- **Ein Umsatz gegen mehrere Belege**: Rechnungen, Eingangsrechnungen und Gutschriften zur Sammelbuchung hinzufügen, Summe gegen den Umsatz geprüft
- Rest als Skonto, Gebühr oder Teilzahlung
- Dialog für Geldeingänge und Geldausgänge
- **Buchung ansehen und ändern**: je gebuchtem Umsatz Positionen und alle Buchungsbeine (Soll/Haben, Steuerschlüssel); Dialogbuchungen und aus dem Umsatz entstandene Eingangsrechnungen nachträglich änderbar (Konto, Steuer, Lieferant, Rechnungsnummer), Abschlussdatum wird beachtet
- **Auf Konto buchen** (Umsätze ohne Beleg): Vorlagen für Umbuchung auf eigenes Bankkonto (Gegenumsatz wird mitgebucht oder später verknüpft), Kasse, Geldtransit, Privatentnahme/-einlage, Lohn, Lohnsteuer, Sozialversicherung, Umsatzsteuer-Vorauszahlung/-Erstattung, Bankgebühren, Zinsen, Darlehen, Gewerbe-/Kfz-Steuer; Erkennung über eigene IBAN, vorhandene Buchung und Verwendungszweck
- **Splitbuchung**: ein Umsatz als Eingangsrechnung auf mehrere Aufwandskonten und Steuersätze (z. B. Wareneingang + Mahnkosten auf 6436); gebucht wie kivitendos Kreditorenbuchung mit mehreren Zeilen

### 1.8 Kartenabrechnungen / Settlements

Für Sammelauszahlungen von Kartendienstleistern (z. B. Flatpay, Rapyd, SumUp):

- **Upload der Abrechnung** als PDF, Excel oder CSV
- **Serverseitiges PDF-Parsing** — erkennt Auszahlungsdatum, Brutto, Gebühr, Netto
- Datei wird beim Kreditor abgelegt, Zeilen strukturiert gespeichert
- **Automatischer Vorschlag**: passende Abrechnungszeile zu einem nicht zuordbaren Bankumsatz (Netto-Betrag + Datumsnähe)
- **Teilmengen-Suche (Subset-Sum)**: findet die Kombination offener Ausgangsrechnungen, die in Summe dem Bruttobetrag der Abrechnungszeile entspricht
- **Split-Buchung**: Erlöse, Gebühren und Auszahlung in einem Vorgang; Konten je Kreditor merkbar
- **Anzahlungen und Teilzahlungen**: Eine Kartenzahlung, zu der keine Rechnung mit gleichem Betrag existiert, wird im Dialog einer beliebigen offenen Rechnung zugeordnet (Suche nach Nummer oder Kunde). Gebucht wird genau der Kartenbetrag als Zahlung auf diese Rechnung, der Rest bleibt offen — wie eine Teilzahlung in kivitendo, ohne Verrechnungs- oder Geldtransitkonto. Rechnungen nach dem Auszahlungstag werden nicht angeboten.
- **Überbuchen von Handzahlungen**: Wurde eine Rechnung schon von Hand als bezahlt gebucht, ersetzt die Kartenabrechnung diese Zahlung. Das gilt auch, wenn an der Handzahlung ein Bankumsatz hängt, der selbst eine Kartenauszahlung ist (z. B. SumUp-Auszahlung als „Zahlungseingang" auf die falsche Rechnung gebucht): Dieser Umsatz wird dabei wieder offen und kann richtig abgerechnet werden.
- **Keine Dubletten**: Eine Auszahlungskennung (SumUp-PID) wird nur einmal gespeichert, egal wie oft ein Bericht hochgeladen wird
- **Storno** der Settlement-Buchung

### 1.8a SumUp-Auszahlungen ohne Datei *(extern)*

- Auszahlungen direkt über die **SumUp-API** holen (Händlercode, API-Schlüssel mit Scope `payouts.read`)
- Je Auszahlung die zugehörigen Kartenzahlungen und Gebühren, gebucht wie ein hochgeladener Bericht
- Automatisches Buchen der SumUp-Überweisungen beim Abgleich

### 1.9 Liquidität & Warnungen

- **30-Tage-Liquiditätsvorschau**: Kontostand + geplante Überweisungen + Daueraufträge
- **KI-Liquiditätsprognose** *(Schalter)* — tagesweise Prognose über die Claude API, basierend auf Monatsumsätzen und erkannten Zahlungsrhythmen
- **Banking-Alerts**: niedrige Salden, überfällige Daueraufträge, auffällige Vorgänge

### 1.10 Belegnummern

- Fortlaufende, lückenlose **Belegnummern je Geldkonto und Jahr** (Bankkonto und Kasse getrennt)
- Höchste Nummer wird über alle Speicherorte ermittelt, damit keine Nummer doppelt vergeben wird
- Vorschlagsnummer für den Zahlungsbeleg im Rechnungseditor und im Bankmodul

---

## 2. Buchhaltung

Eigener Menübereich mit neun Ansichten.

### 2.1 Übersicht / Dashboard

- Offene KI-Belege, gebuchte Belege, Buchungen des Jahres
- Einnahmen und Ausgaben des Jahres
- **Trend-Diagramm**: Einnahmen/Ausgaben der letzten 12 Monate aus dem echten Hauptbuch (netto, ohne Steuer)
- Eingangs- und Ausgangsrechnungen des laufenden Monats
- **Vorsteuer / Umsatzsteuer des Monats**, Zahllast bzw. Vorsteuerüberhang (UStVA-Kennzahlen)
- Nicht zugeordnete Bankbewegungen
- Offene Forderungen und Verbindlichkeiten mit Anzahl
- Letzte Buchungen, Schnellaktionen (z. B. Rechnung hochladen)

### 2.2 Eingangsrechnungen (Belegerfassung)

- **Upload** von Rechnungen (PDF/Bild)
- **KI-Analyse** des Belegs (Weroni): Lieferant, Rechnungsnummer, Datum, Beträge, Steuersätze, Kontierungsvorschlag
- **E-Rechnungs-Auslesung**: strukturierte ZUGFeRD-/XRechnung-Daten aus PDF oder XML
- Dokument jederzeit als PDF abrufbar (Vorschau am Buchungssatz)
- Liste bereits gebuchter Eingangsrechnungen
- **Buchen der Eingangsrechnung** inkl. Lieferanten-Auflösung in einem Schritt

### 2.2a Belegquellen und „Magisch Buchen"

- **Belegsuche** holt Eingangsbelege aus Postfächern (IMAP, Anhänge), dem WhatsApp-Eingang, Server-Ordnern und Lieferanten-Portalen
- Quellen testen, Zeitplan, Protokoll je Datei; Belegfotos von Bannern und Signaturen unterschieden
- Gefundene Belege laufen durch Ablage, KI-Auslesen und Buchungsvorschlag
- **Magisch Buchen**: offene Vorschläge mit Herkunft, Kreditor, Konto und Sicherheit — Buchung nur per Klick, nie automatisch

### 2.3 Buchungen

Zwei Modi in einer Ansicht:

**KI-Vorschläge**
- Buchungsvorschläge prüfen, bearbeiten, **freigeben** oder **ablehnen** (mit Grund)
- **Stapelfreigabe** mehrerer Buchungen
- Anzeige der **KI-Sicherheit** je Vorschlag
- **Lieferanten-Zuordnung** über Kandidaten-Picker (Suche + Vorschläge), „Zuordnen & buchen"
- Konten-Typeahead für Soll- und Habenkonto
- Felder: Buchungsdatum, Belegdatum, Fälligkeit, Netto/Steuer/Brutto, Steuersatz, BU-Schlüssel, Belegnummer, Buchungstext, Kostenstelle

**Hauptbuch-Journal**
- Echtes Buchungsjournal aus `ar` / `ap` / `gl`
- Einzeltransaktion mit allen Soll-/Haben-Zeilen aus `acc_trans`

### 2.4 Zahlungseingänge

- **Automatischer Abgleich** von Ausgangsrechnungen mit Bankbewegungen
- Vorschau aller ungematchten Eingänge mit möglichen Treffern
- Match bestätigen und als Buchung erfassen

### 2.5 Offene Posten

- **Offene Forderungen** (Debitoren) und **offene Verbindlichkeiten** (Kreditoren)
- Sortiert nach ältester Fälligkeit, Kennzeichnung **überfällig** mit Tagesanzahl
- Summen: Anzahl offener Posten, Gesamtbetrag, davon überfällig
- Filter: nur laufendes Jahr, Kleinbeträge unter 1 € ausblenden
- Direktsprung zum Beleg

### 2.5a Mahnwesen

- **Mahnstufen** frei konfigurierbar (Bezeichnung, Frist, Zahlungsziel, Gebühr, Verzugszinsen, Brief- und E-Mail-Text) — kivitendo-kompatibel auf `dunning_config`/`dunning`
- **Kachel im Cockpit**: mahnreife Rechnungen mit Summe und Kundenzahl
- **Mahnvorschlag** je Kunde und Stufe gebündelt, mahnreife Rechnungen vorausgewählt, Versandweg vorbelegt (E-Mail oder Druck)
- **Mahnsperre** und eigene Mahn-Adresse am Kunden, Lastschriften und Kleinbeträge automatisch ausgenommen
- **Vorschau** des Briefs als PDF vor dem Lauf
- **Mahnlauf**: Rechnungen hochstufen, Gebühr und Zinsen als Debitorenbuchung buchen, PDF archivieren (GoBD), E-Mail sofort verschicken, Sammel-PDF für den Drucker
- **Verlauf** mit Rücknahme (Rechnungen fallen auf die vorige Stufe zurück), erneutem Versand und archiviertem Versandexemplar

### 2.6 Lieferanten (Kreditoren)

- Lieferantenliste mit **Dublettenprüfer**
- Lieferant anlegen (mit Dublettenprüfung beim Speichern) und bearbeiten
- **Potenzielle Dubletten finden**
- **Lieferanten zusammenführen** (Deduplizierung inkl. Belegumhängung)

### 2.7 Kontenrahmen

- Vollständige Verwaltung des Kontenrahmens (**SKR03 / SKR04**, beim Setup importierbar, idempotenter Import in bestehende Firmen-DBs)
- Konto anlegen/bearbeiten: Kontonummer, Beschreibung, **Kontentyp** (Konto/Überschrift), **Kontoart** (Kosten, Aktiva, Passiva, Aufwand, Erlös), gültig/ungültig
- **Steuerautomatik**: mehrere **zeitabhängige Steuerschlüssel** je Konto („gültig ab"), **UStVA-Kennzahl** je Schlüssel
- **DATEV-Automatikkonto**-Kennzeichen
- **Verwendung in Buchungsmasken** steuerbar: Sammelkonto (Debitoren/Kreditoren/Warenbestand), Erlös, Aufwand, Aufwand/Anlage, Steuer, Zahlungseingang, Zahlungsausgang, Auswahllisten
- **Folgekonto mit Stichtag** — ab dem Datum wird automatisch auf das Nachfolgekonto gebucht
- **EÜR-Position** und **BWA-Position** je Konto
- Sperren, sobald auf ein Konto bereits gebucht wurde (Typ und Verknüpfung unveränderlich)
- Volltextsuche über Kontonummer und Beschreibung

### 2.8 DATEV-Export

- **Buchungsstapel im DATEV-Format EXTF 700** als CSV, direkt importierbar
- **Export-Paket als ZIP**: Buchungsstapel + alle gescannten Belege + Belegliste + Hinweisdatei für den Steuerberater
- Verknüpfung Buchung ↔ Belegdatei über „Beleginfo — Inhalt 1"
- DATEV-Konfiguration (Berater-/Mandantennummer, Wirtschaftsjahr etc.) speicherbar
- Eigener Konfigurations-Tab für DATEV-Prüfungen

### 2.9 Umsatzsteuer-Voranmeldung

Eigene Ansicht, die die UStVA-Kennzahlen aus den tatsächlich gebuchten Vorfällen ermittelt — nicht aus den Konten-Stammdaten geschätzt. Details: [UStVA](ustva.md).

- **Soll- und Ist-Versteuerung**: Vorgabe aus der Firmenkonfiguration, in der Ansicht umschaltbar. Bei Ist-Versteuerung wird jede Zahlung im Zeitraum **anteilig** auf die Steuerstruktur der zugehörigen Rechnung verteilt (Teilzahlungen inklusive)
- **Jahres-Zeitstrahl** mit Monaten oder Quartalen: Zahllast und Status je Zeitraum (läuft / offen / überfällig / abgegeben)
- **Abgabefrist** automatisch berechnet — 10. des Folgemonats, mit Dauerfristverlängerung einen Monat später, Wochenendverschiebung berücksichtigt
- **Kennzahlen** nach Abschnitten gruppiert, Bemessungsgrundlagen ohne Cent, Steuerbeträge mit Cent, Kopier-Knopf je Kennzahl
- **Nachweis je Kennzahl**: Klick öffnet alle zugrundeliegenden Buchungen mit Datum, Beleg, Konto, Steuerschlüssel und Betrag; bei Ist-Versteuerung zusätzlich gezahlt/brutto
- **Nicht zugeordnete Beträge werden ausgewiesen**, nicht weggelassen — mit Ein-Klick-Zuordnung, die die Regel dauerhaft anlegt
- **Plausibilitätsprüfungen**: Beträge ohne Kennzahl, gerechnete gegen gebuchte Steuer, Erlöse ohne Steuerschlüssel, Buchungen nach der Abgabe
- **Abgeben und festschreiben**: sichert die Kennzahlen als Momentaufnahme; spätere Buchungen im Zeitraum erscheinen als Hinweis auf eine Berichtigung
- **Zuordnungstabelle** in der Oberfläche editierbar (Steuerschlüssel, Steuersatz, optional Konto → Kennzahl); kontospezifische Regeln haben Vorrang, etwa für § 13b
- **CSV-Export** aller Kennzahlen

> Eine ELSTER-Übermittlung ist nicht enthalten. Die Kennzahlen lassen sich einzeln kopieren oder als CSV weitergeben; der vollständige Buchungsstapel geht über den DATEV-Export.

### 2.10 Buchen aus der Faktura

- Ausgangsrechnungen werden **serverseitig ins Hauptbuch gebucht** (`acc_trans`)
- Eingangsrechnungen ebenso
- Cronjob für nachträgliches Buchen noch nicht verbuchter Rechnungen

---

## 3. Kasse / Kassenbuch

- **Kassakonten werden kontenrahmen-unabhängig erkannt** (Aktivkonto mit Zahlungsverknüpfung) — funktioniert mit SKR03 und SKR04 ohne feste Kontonummern
- **Kassenbuch** je Kassenkonto: Bewegungen aus `gl`, `acc_trans`, `ar` und `ap` in einer chronologischen Liste mit laufendem Saldo
- **Manuelle Kassenbuchung** anlegen und löschen (kivitendo-kompatibel über `gl` + `acc_trans`)
- **Gegenkonten**: Aufwand, Ertrag, Geldtransit sowie Bankkonten (Geld zur/von der Bank bringen)
- **Kassenbestandsprüfung**: eine Ausgabe darf den verfügbaren Bestand am Buchungstag nicht ins Minus bringen (niedrigster laufender Tagesend-Saldo)
- **Fortlaufende Belegnummer** je Kassenbuch, Vorschlag im Dialog
- **Buchung ansehen und ändern**: Klick auf die Zeile zeigt Positionen und Beine; manuelle Kassenbuchungen nachträglich änderbar (Richtung, Datum, Betrag, Positionen, Text), Belegnummer bleibt
- **Splitbuchung**: ein Bon auf mehrere Gegenkonten und Steuersätze (7 % und 19 %) in einer Buchung mit einer Belegnummer, Steuer je Position wählbar; Kassenbuch und PDF zeigen alle Konten
- **Buchungsvorschlag aus der Historie** (ohne KI): erkennt wiederkehrende Muster, z. B. „gestern 900 € zur Bank (Geldtransit) → heute 1200 € getippt"
- **Barzahlung von Ausgangsrechnungen** buchen (Einzahlung)
- **Barzahlung von Eingangsrechnungen** buchen (Auszahlung an Lieferanten)
- **Belege**: Upload, Zuordnung zu einer Kassenbuchung, Vorschau im Browser
- Monatsnavigation

---

## 4. Lager & Inventur

Vollwertiges Lagermodul direkt auf den kivitendo-Tabellen `warehouse`, `bin` und `inventory` — keine Parallelhaltung, keine Synchronisation. Details: [Lager](lager.md).

### 4.1 Einrichtung

- **Einstieg in einem Schritt**: Ist kein Lager vorhanden, legt ein Klick Lager, Lagerplatz und die Vorgaben in der Firmenkonfiguration gemeinsam an
- Beliebig viele Lager und Lagerplätze, Lager als „außer Betrieb" kennzeichenbar
- Lagerplätze löschbar, solange dort nie etwas gelagert wurde

### 4.2 Lager-Cockpit

- Vier Kennzahlen, die zugleich Filter sind: **Artikel mit Bestand · Lagerwert · unter Meldebestand · Ladenhüter**
- **Bestandsabgleich**: Weicht das kivitendo-Schnellfeld `parts.onhand` von der Summe der Bewegungen ab (typisch nach Datenimporten), wird das gemeldet und lässt sich per Klick angleichen — der Bestand selbst wird immer aus den Bewegungen gerechnet

### 4.3 Bestand

- **Sofortsuche** über Artikelnummer, Bezeichnung und EAN statt Filterformular
- Jede Zeile aufklappbar: Verteilung auf Lager, Lagerplatz und Charge — ohne Nachladen
- Lagerwert je Artikel, Meldebestand-Warnung, letzte Bewegung
- **Meldebestand** je Artikel direkt aus der Liste setzen

### 4.4 Buchen

Ein Dialog für alle drei Bewegungen, keine getrennten Masken:

- **Einlagern · Auslagern · Umlagern** — Zielfelder erscheinen nur beim Umlagern
- Umlagerungen entstehen als **ein Vorgang** (zwei Zeilen mit gemeinsamer Vorgangsnummer)
- **Bestandsschutz**: Aus- und Umlagern prüfen den Bestand am Quellplatz inkl. Charge; die Meldung nennt verfügbare und angeforderte Menge
- Bewegungsart, Charge, Mindesthaltbarkeit und Bemerkung aufklappbar
- Bebuchte Artikel werden automatisch als lagerfähig markiert
- **Zurücknehmen** innerhalb der konfigurierten Frist; Belegbuchungen sind gesperrt

### 4.5 Scanner-Modus

Vollbildansicht für Tablet und Handscanner (`/lager/scanner`):

- Richtung und Lagerplatz einmal einstellen, dann fortlaufend scannen
- Eindeutiger Treffer (EAN oder Artikelnummer) springt direkt zur Mengeneingabe
- Schnellmengen (1/2/5/10/20), großes Zahlenfeld
- Das Eingabefeld hat immer den Fokus — der Ablauf läuft ohne Berührung des Bildschirms
- Die letzten Buchungen bleiben mit **Rückgängig** stehen

### 4.6 Inventur

Geführter Zählvorgang je Lager und Stichtag:

- **Blindzählung**: Der Buchbestand wird nicht mitgeschickt, solange keine Menge eingetragen ist — wer die Sollmenge sieht, schreibt sie ab. Nach der Eingabe erscheint die Differenz sofort
- Fortschrittsanzeige (gezählte von erwarteten Plätzen), Suche und Scan zum Springen
- **Zusammenfassung** mit Anzahl Abweichungen, Mehr- und Fehlbestand und Wertdifferenz
- **Differenzen buchen** erzeugt je Abweichung eine Lagerbuchung mit der Bewegungsart „Inventur"; Positionen ohne Abweichung bleiben unberührt
- Gebuchte Zählzeilen sind gesperrt; Verwerfen löscht nur die noch nicht gebuchten

### 4.7 Bewegungsjournal

- Alle Lagerbewegungen mit Filter für Zeitraum, Lager, Richtung und Freitext
- Zusammengehörende Umlagerungen als ein Vorgang
- Belegbuchungen sind gekennzeichnet und hier nicht änderbar

### 4.8 Lager-Konfiguration

- Standardlager und Standard-Lagerplatz
- Getrennte Vorgabe für Dienstleistungen
- Lagerplatz aus dem Artikelstamm übernehmen
- **Auslagern ohne Bestandsprüfung**: eigenes Lager und eigener Lagerplatz dafür
- Transfer- und Fertigungsverhalten (Auslagern beim Transfer, Seriennummer = Chargennummer)
- **Rückgängig-Frist** für Lagerbewegungen (Intervall in Tagen)
- **Mindesthaltbarkeitsdatum** anzeigen/verwenden
- **Erzeugnisfertigung**: nur aus demselben Lager, Dienstleistungen mit umlagern
- **Dienstleistungen in Lieferscheinen** prüfen (Verkauf und Einkauf getrennt)
- **Berechnung der Liefermenge**: erst nach tatsächlicher Auslagerung

**Inventur-Konfiguration**

- Inventur-Lager und Inventur-Lagerplatz
- **Stichtag** der Inventur
- **Mengenschwelle** für Abweichungen

**Verwandte Konten**

- Warenbestandskonto und Dienstleistungskonten je Buchungsgruppe (Tab „Standardkonten" / „Hinzufügen")

---

## 5. Faktura / Belege

### 5.1 Belegarten

Eine einheitliche Oberfläche für alle Belege:

- **Angebot**
- **Auftrag**
- **Rechnung**
- **Gutschrift**
- **Lieferschein**
- **Einkaufsanfrage** (Lieferant)
- **Bestellung** (Lieferant)
- **Reklamation**

### 5.2 Arbeiten am Beleg

- **Live-Suche** nach Kunden/Lieferanten und Artikeln während der Eingabe
- **Klug sortierte Artikelvorschläge**: erst Beschreibung beginnt mit dem Begriff, dann Artikelnummer, Wortanfang, enthalten — darin nach Verwendungshäufigkeit (Echtzeit-Zähler je Artikel und Monat per Trigger), Verwendungszähler in der Liste, Gewichte konfigurierbar mit Probesuche *(Schalter)*
- Positionen anlegen, ändern, löschen, **Bulk-Update mehrerer Positionen in einem Query**
- **Artikel einer bestehenden Position austauschen**
- Automatische Positionsnummerierung
- **Steuerberechnung** inkl. Steuerzonen
- **Reverse Charge (§ 13b UStG)** *(Schalter `feature_reverse_charge`)*: eigene Steuerzone mit 0 %, Erlöskonto 4337/8337, UStVA-Kennzahl 60, konfigurierbarer Hinweissatz auf Angebot/Auftrag/Rechnung/Gutschrift, Steuerkategorie AE in der E-Rechnung; je Kunde oder je Beleg wählbar
- Belegdatum, Lieferdatum, Fälligkeitsdatum einzeln änderbar
- **Kompakt- und Vollansicht** umschaltbar
- **Entwürfe** speichern und später weiterbearbeiten
- **Status offen/geschlossen**
- **Auftragsbestätigung** sichtbar in der Auftragsmaske (Auftragseingang / bestätigt): Weg der Zusage (Telefon, E-Mail, WhatsApp, vor Ort, Unterschrift, Kundenportal), Zeitpunkt, Mitarbeiter, Notiz; Betrag zum Zeitpunkt der Bestätigung mit Hinweis bei späterer Erhöhung und „Neu bestätigen“; zurücknehmen mit Verlauf; Spalte, Filter und „Zu prüfen“-Zähler in der Auftragsliste, Export inklusive
- **Zusagen per KI erkennen** *(Schalter `order_confirm_ai`: Vorschlag oder automatisch)*: Anrufe (Aufnahme, lokal transkribiert), WhatsApp inkl. Sprachnachrichten und E-Mails von Kunden mit offenem Auftragseingang prüft Claude auf Zusage/Absage, ordnet den Auftrag zu und zitiert den Kunden samt Bedingung; Bestätigen per Klick, automatisch nur bei eindeutiger Zusage per WhatsApp oder Telefon; berechnete Aufträge zählen nicht als offen; Dienst `oserp-auftragsbestaetigung`
- **Belegverknüpfungen** (Record-Links)
- **Wiedervorlage direkt am Beleg** — Glocke in der Aktionsleiste mit Zähler der offenen Wiedervorlagen (rot, sobald eine fällig ist), Liste mit Erledigt und Bearbeiten; Verknüpfung fest auf den Beleg mit dem kivitendo-Typ der Belegart (auch Gutschrift, Lieferschein und Einkaufsbelege)
- **Verlauf (Belegchronik)** — wer hat wann was geändert: Kopf, Positionen, Fahrzeugdaten, Versand, Belegkette, Wiedervorlagen und kivitendo-Vorgeschichte in einer Zeitleiste; Bearbeitungen zusammengefasst und netto, Klartext statt IDs, Wendepunkte (bestätigt, erledigt, bezahlt, storniert), Herkunft (Mitarbeiter, automatisch, kivitendo/extern), Filter und Zeitreise-Regler; Hinweis, wenn jemand anderes den offenen Beleg ändert
- **Belegart aus dem Datensatz** — Bestellung, Anfrage und Einkaufslieferschein öffnen über jeden Link richtig, Eingangsrechnungen im Journal; Rechte werden immer an der echten Belegart geprüft
- **Lieferscheine** anlegen, bearbeiten, drucken und in Rechnungen umwandeln (Betrag, Buchung, Lieferschein erledigt), auch Einkaufslieferscheine
- Löschen (konfigurierbar, welche Belegarten gelöscht werden dürfen)

### 5.3 Workflow / Konvertierung

Aus einem Beleg heraus erzeugen:

- Beleg wiederverwenden
- Angebot → Auftrag → Lieferschein → Rechnung
- Gutschrift, Stornierung
- Reklamation
- Einkaufsanfrage, Lieferantenbestellung
- Verkaufs- ↔ Einkaufsbelegart wird automatisch aufgelöst, wenn der Partner ein Lieferant ist

### 5.4 Ausgabe

- **PDF-Vorschau** und -Erzeugung aus Templates
- **Template-Sets**: Liste verfügbarer Sets, neues Set als Kopie eines Master-Sets anlegen, aktives Set speichern
- **Automatische Template-Erkennung** je Belegart
- **Druckerauswahl** und Direktdruck
- **Sammel-PDF**: mehrere Belege zu einem PDF zusammenführen
- **Versand per E-Mail**
- **Versand per WhatsApp** (Dokument als Template-Nachricht oder im Chat)
- **DHL-Versandetikett** aus dem Beleg *(extern)*
- **Auf dem Wall-Display anzeigen** (Kundenpräsentation)

### 5.5 E-Rechnung

- Erzeugung von **ZUGFeRD / Factur-X** (PDF mit eingebettetem XML) und **XRechnung**
- **XML-Vorschau** ohne PDF-Erzeugung (Debug/Prüfung)
- Alle Daten in einer Query geladen
- **Auslesen** eingehender E-Rechnungen aus PDF oder XML
- Eigener Konfigurations-Tab (Leitweg-ID, Profil etc.)

### 5.6 Belegsuche

- **Auftragssuche** mit Filtern
- **Gutschriftenliste** und eigener Gutschriften-Reiter in der Suche
- **Stornos finden**: Filter „Storniert“ in Rechnungs-/Gutschriftenliste und Suche, Stornobeleg und Original mit Sprung zum Gegenbeleg
- Globale Dokumentensuche über alle Belegarten (siehe [Globale Suche](#94-globale-suche))

---

### 5.7 Wiederkehrende Rechnungen

- Abos, Mieten, Wartungsverträge aus einem Auftrag in festem Rhythmus abrechnen — kivitendo-kompatibel (`periodic_invoices_configs`)
- Beliebige Intervalle, Kalender-Ausrichtung mit anteiliger erster Periode, vor-/nachschüssig mit Datumsversatz
- Eingefrorene oder aktuelle Preise, jährliche Preisanpassung, Positionen „immer / einmal / nie"
- Kündigungsfristen mit nächstmöglichem Termin, Pausieren mit Enddatum, Perioden überspringen, Stopp bei überfälligen Kundenrechnungen
- **Vorschau** vor dem Speichern; Übersicht mit Kennzahlen (fällig, aktiv, monatlicher Umsatz, Kündigungsfristen)
- Erzeugung per Klick oder Cron, Versand per E-Mail aus Vorlage, Ablage der PDFs
- **Versandstatus am Beleg** — auf einen Blick, ob und wann der Beleg per E-Mail, WhatsApp, SMS oder DHL beim Kunden war, inkl. WhatsApp-Zustellstatus und Verlauf; Zähler-Badges an den Versand-Buttons, Symbole in der Belegliste
- **Automatischer Versand beim Drucken** — Beleg geht beim Druck zusätzlich per E-Mail/WhatsApp an den Kunden, je Kanal nur einmal *(Schalter)*

## 6. CRM — Kunden & Lieferanten

### 6.1 Stammdaten

- Kunden und Lieferanten in einer Maske, umschaltbar
- Karten: Name & Adresse, Kommunikation, Nummern & IDs, Zugangsdaten, Info & Status, Währung/Preise/Steuer, Konditionen
- Beliebig viele **Ansprechpartner** mit Rollen und Abteilungen
- Mehrere **Rechnungsadressen** und **Lieferadressen**
- **Bankdaten**, Zahlungsbedingungen, Kreditlimits, Skonto
- **Benutzerdefinierte Variablen** (Custom Vars)
- **Notizen**
- **Preisregeln** und Preisgruppen je Kunde

### 6.2 Eingabehilfen & Prüfungen

- **Dublettenprüfung** beim Anlegen über pg_trgm-Ähnlichkeit
- **USt-IdNr.-Bestätigung**: qualifizierte Abfrage beim BZSt (**eVatR**, Name/Ort/PLZ/Straße gegen Registerdaten), sonst **VIES** mit Konsultationsnummer; jede Abfrage als **Nachweis nach § 18e UStG** am Kunden/Lieferanten und im Protokoll gespeichert *(extern)*
- **PLZ-Lookup** — Ort automatisch aus der Postleitzahl
- **E-Mail-Validierung** mit Format- **und** DNS-Prüfung (MX/A-Record)
- **Mehrere E-Mail-Adressen und URLs je Kunde/Lieferant** mit Bezeichnung, klickbar in Kundenkarte und Formular — E-Mail-Links wahlweise über den internen E-Mail-Client oder das externe Mailprogramm (mailto:) *(Schalter)*
- **Anrede automatisch** aus dem Vornamen (Vornamen-Geschlechts-Tabelle)
- **Visitenkarte scannen** — KI liest Stammdaten aus, prüft die Domain auf Erreichbarkeit, korrigiert typische OCR-Fehler und validiert die Adresse über Nominatim/OpenStreetMap
- **Rückwärtssuche zur Telefonnummer** — KI-Websuche nach dem Inhaber

### 6.3 Auswertung & Historie

- **Umsatzstatistik** mit Diagrammen (Jahresvergleich, Trend)
- **Vorgangsübersicht** je Kunde (Angebote, Aufträge, Rechnungen, Lieferscheine)
- **CRM-Dashboard** je Kunde: Kontaktdaten, letzte Vorgänge, Umsatzhistorie, Dokumente auf einen Blick
- **E-Mail-Tab**, **WhatsApp-Tab** und **SMS-Tab** je Kunde
- **Anrufhistorie** je Kunde

### 6.3a Kontakthistorie

- Karte im Kunden: **Anrufe, WhatsApp, SMS und E-Mails chronologisch** in einer Liste, mit Richtung, Mitarbeiter und Kurztext
- Klick öffnet den Vorgang
- **Kunde vor Ort**: Knopf im Kopf der Historie hält fest, was der Kunde persönlich gesagt hat; Zeitpunkt vorbelegt, Einträge änderbar/löschbar, kivitendo-kompatibel als Kundennotiz gespeichert
- **Auftragsbestätigungen, Rücknahmen und KI-Vorschläge** (Zusage/Absage erkannt, mit Zitat) als eigene Einträge mit Filter; Klick öffnet den Auftrag, bei Zusagen am Telefon Aufnahme abspielbar
- **Aktualisiert sich live** (kein Knopf): Anrufe, WhatsApp, Briefe, Vor-Ort-Einträge per SSE; neue E-Mails aus Posteingang und Gesendet meldet der Dienst `oserp-email-eingang` per IMAP IDLE sofort

### 6.4 Dateimanager

- Vollwertiger Dateimanager je Kunde/Lieferant (**VueFinder**): auflisten, hochladen, herunterladen, umbenennen, verschieben, kopieren, duplizieren, löschen, Ordner anlegen, suchen, Vorschau, Texteditor
- **Mandantenspezifische Datenverzeichnisse**, konfigurierbare Verzeichnisrechte und Gruppenbesitzer
- **Path-Traversal-Schutz**, Symlink-Unterstützung
- **Dokumenten-Chat**: KI-Frage zu einem Dokument aus dem Dateimanager stellen

### 6.5 Datenschutz

- DSGVO-konforme Datenschutzerklärung, öffentlich ohne Login erreichbar
- **Datenlöschungsantrag** direkt im System, ebenfalls öffentlich erreichbar

---

## 7. Artikel & Preise

- Artikelstammdaten anlegen, laden, bearbeiten
- **Als neu verwenden**: Neuanlage aus einem vorhandenen Artikel, alle Angaben samt Nebentabellen und Shop-Bildern vorbelegt, Nummer neu, nichts gespeichert bis „Anlegen“
- **Artikelsuche** mit Pagination, Sortierung und Filtern
- **Intelligenter Artikeltyp-Vorschlag** — lernt dynamisch aus der Datenbank statt fester Listen
- Buchungsgruppen, Erlös-/Aufwands-/Bestandskonten
- Einheiten aus der Datenbank (nicht hartkodiert)
- Kundenspezifische Preise und Preisgruppen
- Benutzerdefinierte Variablen
- **Artikelbilder** je Verkaufskanal (eBay): hochladen, umsortieren, löschen, aus einem anderen Kanal übernehmen — in der Shop-Karte des Artikels

---

## 8. Kommunikation

### 8.1 E-Mail-Client

- **IMAP-Posteingang** direkt im ERP, Ordnernavigation (Posteingang, Gesendet, Entwürfe …)
- **SMTP-Versand**, Mehrfach-Konten
- Einzelmail mit Body und **Anhängen** lesen
- **Automatische Kundenzuordnung** über die Absenderadresse
- **E-Mail-Journal** mit vollständiger Historie
- Suche und Filterung, Empfänger-Autocomplete aus dem Kundenstamm
- **Verbindungstest** für IMAP und SMTP
- **Brevo (Sendinblue)** für Templates und Marketing *(extern)*

### 8.2 WhatsApp Business *(extern)*

- Vollständige Anbindung der **Meta WhatsApp Cloud API**
- Nachrichten senden und empfangen, **Chatverlauf** und **Konversationsübersicht**
- **Medien**: Bilder, Audio, Video, Dokumente abrufen und **im Kunden-/Lieferantenordner speichern** (Ordnerauswahl-Dialog)
- **Dokumente versenden** — als Template-Nachricht mit Dokument-Header oder regulär im 24-Stunden-Fenster
- **Standort/Adresse senden** (Google-Maps-Link per Template)
- **Nachrichtenvorlagen**: anlegen, bei Meta einreichen, Status synchronisieren, löschen, Standardvorlagen laden
- **Automatische Erinnerungen** (Cronjob), z. B. Terminbestätigungen
- **Profilbild** des WhatsApp-Kontos abrufen und aktualisieren
- Echtzeit-Statusupdates (gesendet/zugestellt/gelesen) über SSE
- **Webhook** für eingehende Nachrichten
- Nachrichten als gelesen markieren, ausblenden (Soft-Delete)

### 8.2a Briefe und Postversand (Hybridbrief) *(extern)*

- **Briefe** an Kunden und Lieferanten unter Kontakt → Briefe: Briefnummer aus dem Nummernkreis, Ansprechperson, Betreff, **Anredevorschlag** (Geschlecht/Sprache), Ihr Zeichen, ein oder zwei Unterzeichner, formatierter Text mit **Platzhaltern**
- **Textbausteine** im Editor anlegen, wählen, aktualisieren; jeder Brief als Vorlage für einen neuen
- Briefliste mit Volltextsuche (UND-verknüpft), Filter nach Kunde/Lieferant, Versandstatus und Zeitraum
- **Versand**: PDF (auch Vorschau ungespeichert), E-Mail mit PDF-Anhang und Journal-Verknüpfung, **elektronisch per Post**
- **Hybridbrief**: Einlieferung bei **PIN AG / eBrief** (SFTP/FTPS) oder **LetterXpress** (REST-API) – Farbe, Duplex, **Einschreiben**, Porto- und Guthabenanzeige vor dem Einliefern, Versandexemplar, Storno (15 Minuten), Status und Sendungsverfolgung per Knopf oder Cron; ohne Anbieter „Selbst drucken" mit Vermerk
- **Belege per Post**: Rechnungen, Angebote, Aufträge, Lieferscheine aus der Faktura mit demselben Dialog einliefern; Chip „Post" im Versandstatus
- Briefe in der **Kontakthistorie** des Kunden/Lieferanten neben Anrufen, WhatsApp und E-Mails, mit Versandwegen und eigenem Filter

### 8.2b Rundschreiben

- Eine Nachricht an **bis zu 300 Kunden/Lieferanten** unter Kontakt → Rundschreiben, Bausteine `{{anrede}}`, `{{name}}`, `{{kundennummer}}`, `{{firma}}`, `{{mitarbeiter}}`, Vorschau je Empfänger, gestaltete E-Mail optional
- **Kanäle in Reihenfolge**: Telegram (kostenlos, Chat-ID über Nummer-Teilen am Bot), WhatsApp (kostenlos nur im 24-Stunden-Fenster, sonst nur mit bewusst gewählter Vorlage und Kostenschätzung), E-Mail – jeder Empfänger genau einmal, gleiche Ziele nur einmal
- **Empfänger**: Suche, Vorschlag (Kundentyp, Umsatz der letzten Monate, Ort, erreichbarer Kanal), **Verteiler** speichern/laden/aktualisieren
- **Etappenversand** mit Pause, Zeitfenster am Tag, zufälligem Abstand, automatischer Pause nach Fehlern; läuft im Hintergrund (Cron) und solange die Seite offen ist
- Fortschritt je Empfänger, Pausieren/Fortsetzen/Abbrechen, Fehlgeschlagene erneut, Rundschreiben als Vorlage kopieren

### 8.2c SMS *(extern, seven.io)*

- **Kontakt → SMS**: Gespräche je Rufnummer mit Ungelesen-Zähler und Suche, Verlauf mit Zustellstatus, **Neue SMS** an Kunden, Lieferanten oder freie Nummern; Guthaben im Seitenkopf
- **Reiter SMS** in der Kundenmaske über alle Nummern des Kunden, Mobilnummern zuerst; **SMS-Knopf** an jeder Telefonnummer
- Text frei änderbar mit Zeichen-, Teile- und Kostenanzeige, **Sonderzeichen ersetzen** (spart Teile), Dateien als **Link** (`{link}`), Anzeige „geöffnet“
- **Belege per SMS** aus der Faktura: Text mit Anrede, Belegnummer und Betrag vorbelegt, PDF als Link (Gültigkeit einstellbar), Versandanzeige und Symbol in der Belegliste
- **Ausweich-SMS**, wenn eine WhatsApp nicht zugestellt werden kann – sofort bei Versandfehlern und nachträglich bei „failed“ von Meta, Belege mit Link, Hinweis an den Benutzer und in der Info-Leiste *(Schalter `sms_whatsapp_fallback`)*
- SMS in der **Kontakthistorie** (eigener Filter, live), eingehende SMS in der **Info-Leiste**, Rundschreiben-SMS im Verlauf
- **Antwort-Hinweis** unter jeder SMS (Vorgabe: Link auf den Telegram-Bot), weil man auf einen Absender mit Firmennamen nicht antworten kann
- **Eingang einrichten**: Webhook für eingehende SMS und Zustellberichte per Knopf, optional mit Signaturprüfung; Monatsverbrauch in der Firmenkonfiguration

### 8.3 Telegram

- **Telegram-Bot-Anbindung** (kostenlos, kein Drittanbieter nötig)
- **Kundenchat** unter Kontakt → Telegram und als Reiter in der Kundenmaske: Text, Fotos, Dokumente, Sprachnachrichten (transkribiert), Antworten mit Datei
- **Antwortweg für SMS**: der Antwort-Hinweis unter jeder SMS verlinkt den Bot
- Zuordnung über die **Telegram-Chat-ID** nach Teilen der Rufnummer, unbekannte Chats per Klick einem Kunden zuordnen; Kontakthistorie und Info-Leiste
- Kein 24-Stunden-Fenster, keine Vorlagen-Genehmigung; **Webhook** mit Secret

### 8.4 Telefonie / CTI *(extern)*

- **Anrufliste** über alle Kunden und Lieferanten, mit Filtern für Suche, Richtung und Zeitraum
- **Automatische Zuordnung** von Anrufen zu Kunden, manuelle Zuordnung/Aufhebung
- **Click-to-Call** über das **Asterisk Manager Interface**
- Verfügbare Telefone und Kontexte auslesen, benutzerspezifische Einstellungen speichern
- **Gesprächsmitschnitt** abspielen (CRMTI-Verknüpfung)
- **KI-Transkription** von Anrufen
- **Werkstattauftrag aus einer Telefonaufnahme generieren**

---

## 9. Organisation & Wissen

### 9.1 Kalender

- Monats-, Wochen- und Tagesansicht (FullCalendar v6)
- Termine anlegen, ändern, löschen, per **Drag & Drop** verschieben und in der Größe ändern
- **Wiederkehrende Termine** mit Expansion über den angezeigten Zeitraum, Wiederholungsende aus Anzahl × Intervall
- **Farbkodierte Kategorien** — anlegen, ändern, löschen
- **Suche** über alle Zeiträume
- **Feiertage** für den Firmenstandort
- **Import** aus **iCal**, **CSV** und **TXT** mit automatischer Trennzeichen-, Header- und Datumsformat-Erkennung
- Echtzeit-Aktualisierung über SSE
- Steuerbefehle an die Wandanzeige senden
- **Beleg auf der Wandanzeige**: „Auf Display zeigen“ in der Faktura schaltet die Wandanzeige vom Kalender auf den Beleg (Positionen seitenweise, Blättern und Beenden vom PC; Schließen → Kalender)

### 9.2 Wiedervorlage

Drei Ansichten auf einer Datenbasis:

- **Kanban-Board** mit Drag & Drop (Überfällig / Heute / Kommend)
- **Listenansicht** mit Sortierung und Filterung
- **Kalenderansicht**
- Verknüpfung mit Kunden, Aufträgen, Rechnungen und weiteren Entitäten (Suche über alle Typen)
- **Direkt aus jedem Beleg** der Faktura anlegen; der Verknüpfungs-Chip springt zurück in den Beleg (alle Belegarten, reine Buchungen ins Journal)
- Zuweisung an Mitarbeiter
- Erledigt/offen mit **Undo**
- Dashboard-Widget, gruppiert nach Priorität

### 9.3 Aufgaben

- Aufgaben anlegen, zuweisen, bearbeiten, erledigen, wieder öffnen, löschen
- Dashboard nach Priorität
- Verknüpfung mit Projekten und Pflichtenheften

### 9.4 Globale Suche

- **Modulübergreifende Schnellsuche**: Kunden, Lieferanten, Kontakte, Artikel, Belege *(und Fahrzeuge bei LxCars)*
- **Erweiterte Suche** mit WHERE-Bedingungen je Feldtyp und Tabelle
- Spaltenliste je Tabelle abrufbar
- **SQL-Query-Builder** für Power-User mit Validierung gefährlicher Verben
- **Gespeicherte Suchabfragen** je Benutzer, anlegen und löschen
- Dokumentensuche über Rechnungen, Angebote, Aufträge, Bestellungen, Lieferscheine

### 9.5 Wiki

- Internes Dokumentationssystem mit **Rich-Text-Editor (Tiptap)**
- **Kategorien** mit eigener Sortierung (Batch-Update der Reihenfolge)
- **Versionierung**: Revisionshistorie und Wiederherstellung früherer Stände
- Volltextsuche
- **SEO-freundliche Slug-URLs**

### 9.6 Anschlagtafel & Sprachnotizen

- **Anschlagtafel** als Vollbildanzeige für Werkstatt/Büro
- **Sprachnotizen** — per Telegram eingesprochen, lokal durch **Whisper** transkribiert, erscheinen auf der Tafel
- **PC-Tafel** zur Verwaltung: Notizen direkt am Rechner hinzufügen, per **Drag & Drop** sortieren, ausblenden
- Mitarbeiterauswahl für das „Von"-Feld

### 9.7 Wall-Display / Digital Signage

- Großbildschirm-Modus, zwei Betriebsarten: **Kalenderanzeige** oder **Belegansicht** für Kundenpräsentationen
- Vollbild, Echtzeit-Aktualisierung über SSE
- Fernsteuerung der Ansicht aus dem ERP heraus (`pg_notify`)
- Als Startansicht konfigurierbar

### 9.8 Projektmanagement

- **Pflichtenhefte**: anlegen, bearbeiten, löschen, Positionen als Baum (Abschnitte und Funktionsblöcke), Stammdaten für Typen, Status, Komplexitäten, Risiken
- **Ticketsystem** mit **Kanban-Board**: Tickets anlegen, Status per Drag verschieben, Kommentare, **Labels**, Zuweisung an Mitarbeiter, Verknüpfung mit Projekten und Pflichtenheften
- **Anhänge an Tickets und Kommentaren**: Screenshot per Strg+V einfügen, Dateien hineinziehen oder auswählen (bis 20 MB), Bilder als Vorschau mit Großansicht, übrige Dateien zum Öffnen/Herunterladen
- **Tickets löschen**: einzeln im Ticket oder mehrere auf einmal per Auswahl in der Listenansicht (Status-Filter, z. B. alle erledigten) — Kommentare und Anhänge gehen mit

### 9.9 Dokumentation im System

- Eingebauter **Doku-Viewer** für die Markdown-Dokumentation (`/doku`)

---

## 10. Personal (HR)

- **HR-Dashboard**: aktive Mitarbeiter, laufende Abrechnungen, offene Urlaubsanträge

**Personalakten und Personalschreiben** ([Anleitung](personal.md))

- **Mitarbeiter einstellen** in einer Maske: Akte, Gehalt und Urlaubsanspruch entstehen in einem Zug; Arbeitsvertrag, Verpflichtung auf Vertraulichkeit, Personalstammblatt und Personalfragebogen kommen als ein PDF
- **Schreiben aus Vorlagen mit Eingabefeldern**: Arbeitsvertrag, Änderungsvertrag, Abmahnung (acht Anlässe), Kündigung, Aufhebungsvertrag, Zeugnis, Bescheinigungen – links wenige Angaben, rechts sofort der fertige Text
- **Kündigungsfrist nach § 622 BGB** wird aus Eintritt, Probezeit und Zugang berechnet; das Beendigungsdatum landet als Austrittsdatum in den Stammdaten
- **Vorlageneditor**: Stammdaten-Bausteine, eigene Eingabefelder, Kopie einer Vorlage, Original wiederherstellen
- **Personalstammblatt**, Personalfragebogen (ausgefüllt oder leer) und **CSV-Export** der Stammdaten für das Lohnbüro
- **Personalakte** mit Ablagefächern; Hinweise auf fehlende Angaben, Abmahnungen und anstehende Termine (Probezeit, Befristung, Geburtstag, Jubiläum)

**Lohnabrechnung**

- **Gehaltseinstellungen** je Mitarbeiter
- **Abrechnungsläufe** anlegen (automatisch mit Mitarbeiterdaten befüllt), einzelne Positionen bearbeiten
- **Finalisieren** (Entwurf → final), Löschen nur im Entwurfsstatus
- Übersicht aller Läufe mit Zusammenfassung

**Lohnsteuer**

- **Lohnsteuertabelle wird lokal berechnet** — PAP-Algorithmus, kein Internetzugriff nötig
- Aufbau je Jahr, Status- und Vorschauanzeige
- **Automatische Berechnung von Lohnsteuer und Solidaritätszuschlag** für alle Positionen eines Lohnlaufs
- **Schnellvorschau** für frei eingegebene Parameter

**Urlaub**

- Jahresübersicht über alle Mitarbeiter
- Urlaubsanträge anlegen und aktualisieren
- **Genehmigen / ablehnen / löschen**
- **Jahresurlaubsanspruch** je Mitarbeiter pflegen

---

## 11. KI-Funktionen

### 11.1 Weroni — KI-Bürokauffrau

- Chat-Assistent, erreichbar über die Navigationsleiste
- **Werkzeugzugriff** auf das System (definierte Tools, kontrolliert ausgeführt)
- **Dokumentenanalyse** mit Claude Vision — Belege werden erkannt und weitergeleitet
- **Aufgabenverwaltung**: Weroni legt Aufgaben an; im Assistenten-Modus müssen sie **bestätigt** oder **abgelehnt** werden
- **Rückfragen** bei kritischen Aktionen, Beantwortung direkt in der Oberfläche
- **Aktionsprotokoll** — alles, was Weroni getan hat
- Badge in der Navigationsleiste mit der Zahl offener Rückfragen
- Konversationsverlauf speicherbar und löschbar
- Hintergrund-Monitor als Cronjob

### 11.2 Spracheingabe

- **Lokaler Whisper-Dienst** (eigener Python-Server, keine Cloud nötig)
- Aufnahme direkt im Browser, Transkription im Backend
- **Fachbegriffe-Glossar**: wird aus den Stammdaten (Artikelbeschreibungen u. a.) automatisch gelernt und an Whisper übergeben — dadurch werden branchenspezifische Begriffe korrekt erkannt
- Glossar einsehbar und neu aufbaubar
- Gedacht als **ergonomische Entlastung** für alle, die ungern oder langsam tippen

### 11.3 Lokales LLM

- Wiederverwendbarer Client für ein **lokal gehostetes LLM (Ollama, OpenAI-kompatibel)**
- Wird u. a. für die Umwandlung gesprochener Daten in strukturierte Felder genutzt

### 11.4 Cloud-KI *(extern)*

- **Anthropic Claude** — Zusammenfassungen, Vorschläge, Liquiditätsprognose, Dokumentenanalyse, Websuche
- **OpenAI Whisper** — Anruftranskription
- API-Keys und Gewichtungen im Tab „KI und Gesundheit"
- **Zentraler Schalter „Externe KI (Cloud) verwenden“** mit Datenschutzhinweis — aus heißt, kein Assistent (auch kein Hintergrunddienst) ruft die Cloud auf; neue Installationen starten aus *(Schalter)*

---

## 12. Kamera & Überwachung

### 12.1 NVR / Videoüberwachung *(Schalter `feature_nvr`)*

- **Kameras** anlegen, bearbeiten, deaktivieren (Soft-Delete)
- **Zonen** je Kamera definieren
- **Regeln** anlegen und verwalten
- **Ereignisse** mit Filter, einzeln oder alle einer Kamera als gelesen markieren
- **Dashboard-Statistiken**
- **Automatische Kamerasuche im Netzwerk** — gefundene Kameras werden direkt eingetragen
- **go2rtc-Integration**: Installationsbefehle generieren (Copy-Paste), Binary automatisch installieren, Config anlegen, systemd-Dienst einrichten, Status abfragen, Verbindung erkennen und speichern
- **Hardware-Erkennung** für KI-Beschleunigung, Installation von **OpenVINO, pycoral, tflite-runtime, ultralytics** aus der Oberfläche
- **CPU-Kernauslastung in Echtzeit**
- **camera-monitor-Dienst** einrichten, Status prüfen, neu starten
- Feature-Dienste gezielt starten und stoppen

### 12.2 ANPR — Kennzeichenerkennung

Siehe [Abschnitt 16.13](#1613-anpr--kennzeichenerkennung).

---

## 13. Versand, Bezahlung, Marktplätze

### 13.1 DHL *(extern)*

- **Versandetikett erstellen** aus dem Beleg
- **Label-PDF** einer bestehenden Sendung abrufen
- **Sendung stornieren**
- Sendungsliste je Beleg
- Konfiguration inkl. Abrechnungsnummer (EKP + Verfahren + Teilnahme) und Absenderdaten

### 13.2 SumUp *(extern)*

- **Kartenleser koppeln** und entkoppeln (SumUp Solo, Cloud API)
- Kopplungsstatus in der Konfiguration
- **Karten-Checkout aus der Rechnung**: offener Betrag automatisch beim Öffnen, abweichender Betrag (Anzahlung, Selbstbeteiligung) über das Eingabefeld in der Zahlungskarte, laufender Checkout wird dabei ersetzt
- **Live-Status** des Terminals (Karte vorlegen, PIN, Trinkgeld, Unterschrift, offline) und Abbruch aus der Rechnung
- **Keine Sofortbuchung**: Kartenzahlung erscheint als Infozeile in der Zahlungskarte, gebucht wird erst mit der SumUp-Auszahlung im Banking (Abgleich über den Transaktionscode, direkt gegen die Bank)
- **Vermerk auf dem Ausdruck** „… € mit Karte bezahlt“ samt Restbetrag; **automatischer Druck** in konfigurierbarer Exemplarzahl nach der Zahlung
- **Kundenbeleg** aus der SumUp-Receipts-API als Belegseite hinter der Rechnung (Rückseite bei Duplexdruck), da der Solo keinen Bondrucker hat
- Protokoll aller Checkouts (`sumup_checkouts`) für den Abgleich der Sammelauszahlung

### 13.3 eBay *(extern, Verkaufskanal der Shop-Erweiterung)*

eBay ist ein Verkaufskanal der Shop-Erweiterung und setzt sie voraus
(`dev/shop-verkaufskanaele.md`, `dev/shop-ebay.md`). Arbeitsplatz ist das
**eBay-Board** im Shop-Menü, Zugang und Vorgaben in der Kanalkarte. Seite:
[eBay](ebay.md).

- **Mit eBay verbinden** per Anmeldung im Popup (OAuth mit RuName), Token erneuern sich selbst; Sandbox und Produktion; Verbindungstest
- **Angebote übernehmen**: alle laufenden Angebote des Kontos (auch aus dem Seller Hub, mit Varianten) lesen und Artikeln zuordnen — automatisch über SKU, EAN, Herstellernummer, als Vorschlag über den Titel, von Hand per Suche; **Als Artikel anlegen** mit Bild und auf Wunsch eBay-Menge als Bestand
- **Abgleich übernommener Angebote** je Kanal: aus, Menge = Lager, Menge und Preis; Filter für Überverkauf, Mengen- und Preisabweichung; übernommene Angebote werden nie von OSERP beendet
- **Verkäufe mit Käuferprüfung**: Abgleich gegen den Kundenstamm mit Punkten und Gründen (bekannter eBay-Käufer, E-Mail, Telefon, Name, Straße, PLZ); eindeutige Käufer werden automatisch abgerechnet, unklare im Reiter **Prüfen** mit Kandidaten, „Neuer Kunde“, Kundensuche, „Anschrift ändern“ bei Umzug, Tastaturbedienung und „Alle Vorschläge übernehmen“; Entscheidungen werden gelernt
- **Rechnung** brutto mit Positionen nach Artikel und Los, Versandkosten, Lieferanschrift, eBay-Bestellnummer, Buchung, Nettobetrag, Lagerausbuchung
- Bestellungen nach Änderungsdatum: **Wartet auf Zahlung**, storniert/erstattet ohne Rechnung, **Gutschrift nötig** bei späterem Storno, Rechnungsbeginn je Kanal
- **Versand melden**: Sendungsnummer aus dem DHL-Etikett automatisch, andere Versanddienste von Hand — eBay setzt „Versendet“
- **Produktseiten mit KI**: Editor mit Live-Vorschau (Rechner/Telefon), Vorlagen Klar/Modern/Kompakt, Farbe, Titel mit Alternativen, Stichpunkte, Text, technische Daten, eBay-Artikelmerkmale, Passform, Lieferumfang, Hinweise, Fußtexte aus dem Kanal; KI-Assistent **eBay** mit eigener Modellwahl
- **Angebote einstellen** über die Warteschlange (Inventory-API): Preis mit Kanalaufschlag und Rundung auf ,99, Menge = Lagerbestand, Kategorie und Zustand je Artikel, Bilder je Kanal; automatischer Abgleich bei Änderung von Preis, Bestand, Texten, Bildern oder Kanalauswahl
- **Lohnt sich bei eBay**: Ladenhüter mit Bestand als Vorschläge zum Anbieten
- Cronjob: Bestellungen, Versandmeldungen, alle 6 Stunden Angebote

### 13.3a HugoShop & Verkaufskanäle *(Shop)*

Siehe Teil C.

### 13.4 eLetter / Briefversand *(extern)*

- Versand generierter PDFs per **SFTP an einen Briefdienstleister** (genutzt für den HU-Serienbrief)

---

## 14. System, Rechte, Mandanten

### 14.1 Mandanten (Multi-Tenant)

- Mehrere Firmen mit **getrennten Datenbanken**
- **Firmenwechsel im laufenden Betrieb** ohne Neuanmeldung
- **Neue Firmendatenbank aus der Oberfläche anlegen** (Berechtigung erforderlich)
- Firmenspezifische Konfiguration und Datenverzeichnisse

### 14.2 Benutzer & Rechte

- Anmeldung gegen die kivitendo-Auth-Datenbank, Passwort-Hashing kompatibel (PBKDF2)
- **Session-Wiederherstellung**
- **Rollenbasierte Rechte**, Berechtigungen pro Belegart (Rechnungen, Aufträge, Angebote, Lieferscheine …)
- Rechteprüfung im Router — geschützte Ansichten leiten mit Hinweis zurück
- **Gruppenverwaltung** je Mandant
- **Benutzerspezifische Einstellungen** (eigene Konfigurationsseite)
- Mitarbeiterverwaltung inkl. „obsolet" setzen und reaktivieren

### 14.3 Nummernkreise

Zwei sauber getrennte Typen:

- **Geschützt (rechtssicher)** — Rechnungen, Aufträge, Angebote, Lieferscheine: atomar vergeben, lückenlos, nur aufsteigend
- **Frei** — Kunden-, Lieferanten-, Artikel-, Dienstleistungs-, Erzeugnisnummern: mit Kollisionserkennung, manuell setzbar

### 14.4 Konfiguration

- Umfangreiche Firmenkonfiguration mit **Feldsuche über alle Tabs** (Suche nach Stichworten wie „iban", „inventur", „zugferd")
- Werte liegen in `defaults` (kivitendo) und `defaults_oserp` (Erweiterungen, Key/Value)
- Einzelwerte werden **automatisch gespeichert** (Deep-Watcher mit Verzögerung)
- Mitarbeiterbezogene Einstellungen separat speicherbar
- Stammdaten anlegen: **Buchungsgruppen, Steuerzonen, Steuersätze, Bankkonten**
- **Stammdaten-Listen** *(Kern)*: Einheiten (mit Basiseinheit und Umrechnungsfaktor), Kundentypen (Rabatt, eigener Kundennummernkreis, Verkäufer), Warengruppen, Preisgruppen, Preisfaktoren, Abteilungen, Zahlungsbedingungen (Zahlungsziel, Skonto, Belegtexte), Lieferbedingungen, Belegsprachen, Projekttypen, Projektstatus und Anreden — anlegen, bearbeiten, per Drag&Drop sortieren, auf ungültig setzen; verwendete Einträge sind gegen Löschen geschützt. Entspricht dem kivitendo-Menü „System“.
- **Drucker** verwalten (Bezeichnung + Druckbefehl)
- **Startansicht** wählbar (Menü, CRM, Wall-Display, Anschlagtafel, Mechaniker-Modus)
- **Farbschema** *(Kern)*: neun Paletten (Blau, Indigo, Petrol, Grün, Violett, Rosa, Bordeaux, Orange, Graphit), jeweils hell und dunkel. Die Firma legt den Standard fest, jeder Benutzer kann eine eigene Farbe wählen oder beim Firmenstandard bleiben; Modus Hell, Dunkel oder wie das Betriebssystem. Menüleiste, Abschnittsköpfe, Hervorhebungen und Kalender färben sich mit, Signal- und Datenfarben bleiben fest

### 14.5 Mehrsprachigkeit

- **21 Sprachen**: Deutsch, Englisch, Polnisch, Ukrainisch, Russisch, Französisch, Niederländisch, Dänisch, Norwegisch, Schwedisch, Estnisch, Lettisch, Litauisch, Spanisch, Italienisch, Portugiesisch, Tschechisch, Rumänisch, Türkisch, Finnisch, Chinesisch
- **Übersetzte URLs**: `/kunde` ↔ `/customer` ↔ `/client` — beim Sprachwechsel bleibt die Ansicht erhalten, alte Lesezeichen funktionieren weiter (alle Sprachvarianten sind als Alias registriert)
- Datums- und Zahlenformatierung je Sprache
- Locale-Dateien liegen neben ihren Views, automatische Erfassung per `import.meta.glob`

### 14.6 Echtzeit (SSE)

- Eigener **Node.js-SSE-Server**
- Live-Updates für neue E-Mails, WhatsApp- und Telegram-Nachrichten, Wiedervorlagen, Kalendereinträge, Anrufe, ANPR-Erkennungen, Ersatzteilanforderungen
- **Infoleiste** mit Echtzeit-Zählern und farbigen Chips je Ereignistyp
- Automatische Reconnection bei Verbindungsabbruch

### 14.7 Setup & Update

- **Setup-Wizard** beim ersten Aufruf: Datenbankdaten eingeben, Verbindung testen, `settings.ini` anlegen
- **Automatische Übernahme** vorhandener kivitendo-Konfiguration (`kivitendo.conf`)
- **Schema-Update**: fehlende Tabellen und Spalten werden aus den SQL-Dateien erzeugt, Indizes und Views geprüft, CSV-Stammdaten importiert
- **Alle Mandantendatenbanken auf einmal aktualisieren**
- Anzeige der Git-Commit-Hashes (lokal und Remote) zur Versionskontrolle

---

### 14.8 Systemeinstellungen und Einstellungssuche

- **Systemeinstellungen**: `settings.ini` über die Oberfläche bearbeiten (nur Systemadministratoren), Datenbankzugang wird vor dem Speichern geprüft, Sicherungskopie
- **Einstellungssuche** über alle Reiter der Firmenkonfiguration, Treffer springt zum Abschnitt
- **Verzeichnis- und Dateibrowser** für Pfadeinstellungen
- **KI-Modellwahl** je Assistent und je Firma, am Prompt für die Sitzung umschaltbar
- **Dokumentation im System** mit Metadaten je Seite, Gliederung nach Kern und Erweiterungen, **Veröffentlichung des Feature-Katalogs** auf opensourceerp.dev

## 15. Developer- & Admin-Werkzeuge

- **API-Tester**: alle API-Ordner und Funktionen auflisten, Parameter samt Typinformationen anzeigen, Beispielwerte aus den `@testdata`-Angaben generieren und Aufrufe direkt absetzen
- **Automatische Tests**: alle API-Funktionen durchtesten, Routen ermitteln, **Workflow-Tests** über mehrstufige Geschäftsprozesse
- **SQL-Werkzeug**: mehrere Statements, Ergebnisse **direkt editierbar** (Primärschlüssel wird automatisch ermittelt), Zeilen ändern und löschen, Autovervollständigung für Tabellen, Spalten und Keywords, Tabellenstruktur mit Spaltenkommentaren — **standardmäßig abgeschaltet, nur für Systemadministratoren, jede Ausführung protokolliert** (`sql_tool_log`, nicht löschbar, Protokoll im Reiter sichtbar) *(Schalter)*
- **Query-History** je Benutzer: speichern, laden, einzeln oder komplett löschen
- **Datenbank-Backup**: manuell und automatisch erstellen (`pg_dump`), auflisten, wiederherstellen, herunterladen, einzeln oder komplett löschen — je Datenbank
- **Schema-Verwaltung / Migrationssystem**
- **Store-Viewer**: Live-Einblick in den Pinia-Store
- **Ticketsystem** und **Pflichtenhefte** (siehe 9.8)
- **Demo-Reset**: Demo-Datenbank auf den Ausgangszustand zurücksetzen
- **Logging** mit Levels, Query-Interpolation und Parameter-Dumps

---

# Teil B — LxCars

## 16. LxCars — was zusätzlich dazukommt

**Aktivierung:** Einstellungen → Features → „LxCars" auswählen und speichern. Nach dem Neuladen erscheinen die LxCars-Menüpunkte, ein eigener Konfigurations-Tab und alle unten beschriebenen Funktionen.

Was sich sofort ändert:

- Neues Hauptmenü **Fahrzeuge** (Auftragsliste, Scanliste, Neu anlegen, Verwalten — und bei aktiviertem Mechaniker-Modus zusätzlich „Meine Aufträge")
- Im Menü **Kontakt** kommt **HU-Benachrichtigungen** dazu
- In der **globalen Suche** werden Fahrzeuge mitgesucht
- In der **Faktura** erscheinen zusätzliche Schaltflächen (Fahrzeug, SilverDAT, Gutachten-Import, AAG-Online, HGS-Data, AU-Beleg)
- Neuer Konfigurations-Tab **LxCars**, zusätzlich **ANPR**
- Im **Kalender** wird die Werkstattauslastung je Bringetermin-Tag angezeigt
- Im **Wiki** lassen sich Artikel einer HSN/TSN-Kombination zuordnen

---

### 16.1 Fahrzeugstammdaten

- Fahrzeug anlegen, bearbeiten, löschen (inkl. rekursivem Aufräumen des Fahrzeugverzeichnisses)
- **Identifikation**: Kennzeichen, HSN (2.1), TSN (2.2), Typ (D.2), Emissionsklasse (14.1), Erstzulassung, HU-Datum, FIN, FIN-Prüfziffer
- **Prüf-Häkchen** je Feld (Kennzeichen, HSN, TSN, Emission, FIN, HU geprüft)
- **Fahrzeugdaten**: Marke, Modelltyp, Fahrzeugtyp, Farbe, Getriebeart, Motorkennbuchstabe (Auswahl aus tatsächlich verbauten Motoren), Besitzer, externe ID
- **Personenbeförderung** (Taxi/Mietwagen) als Kennzeichen
- **Reifen**: Sommer- und Winterreifentyp, Lagerort und Zustand je Satz
- **Wartung & Service**: Steuerkette, Zahnriemenwechsel (Datum und km), nächster Bremsflüssigkeitswechsel, nächster Wartungsdienst, letzter km-Stand
- **Notizen**
- **Automatisches Speichern** während der Eingabe
- **Kennzeichen-Prüfung** auf Doppelvergabe — einzeln und im Stapel
- **FIN-Prüfung** auf Doppelvergabe
- **Kennzeichen-Formatierung und -Validierung** (eigene Utility)
- **Felder per Klick in die Zwischenablage** (Kennzeichen, HSN, TSN, FIN; per Doppelklick der komplette KBA-Block)
- **Fahrzeugdaten exportieren**
- **Fahrzeugdaten per E-Mail versenden** — Betreff, Text und „Vollständige Daten anhängen" konfigurierbar

### 16.2 KBA-Datenbank

- **Lookup über HSN + TSN**, optional zusätzlich D.2
- **Nur-HSN-Suche** (alle TSN-Varianten eines Herstellers)
- **Fuzzy-Lookup** — prüft, ob die Kombination exakt existiert
- **Fahrzeugspezifische KBA-Daten** (`special_kba`) für Fahrzeuge, die nicht im Standardbestand stehen
- Über 50 KBA-Felder werden übernommen und angezeigt: Hersteller, Handelsbezeichnung, Fahrzeug- und Aufbauart, Hubraum (P.1), Leistung/Drehzahl (P.2/P.4), Kraftstoff (P.3), Achsen (L), Antriebsachsen, Massen (F.1/F.2/G), Achslasten (7.x/8.x), Anhängelasten (O.1/O.2), Sitz- und Stehplätze (S.1/S.2), Bereifung (15.1/15.2), Geräuschwerte (U.1–U.3), CO₂ (V.7), Schadstoffklasse (V.9), Emissionsklasse, Leistungsgewicht (Q), Vmax

### 16.3 Fahrzeugschein-Scan

- **Scan über fahrzeugschein-scanner.de** *(extern)* — Foto hochladen, Felder werden ausgelesen
- **Scanliste**: die letzten Scans abrufen, neue Scans von der API nachladen und speichern
- **Detaildaten** eines Scans
- **Bilder**: Originalbild und **Feld-Ausschnitte (Crops)** werden gespeichert; einzelne Crops oder die komplette Liste als Base64 abrufbar; Zwischenspeicher für noch nicht zugeordnete Scans
- **Automatisches Mapping** der Rohdaten auf Fahrzeug- und KBA-Felder, inkl. Datumsnormalisierung und Erkennung von Personenbeförderung
- **Automatische Kundenzuordnung** über Namensähnlichkeit + exakte Adresse
- **Manuelle Suche** nach Kunde oder Fahrzeug zur Zuordnung
- **Dublettenprüfung** vor dem Anlegen eines neuen Kunden aus dem Scan

### 16.4 Fahrzeug-Dateien

- Eigenes Verzeichnis je Fahrzeug, **automatisch angelegte Unterordner** (konfigurierbare Liste)
- Dateidialog direkt aus der Fahrzeugmaske
- Pfade werden idempotent sichergestellt, Symlinks zum Kundenordner aktuell gehalten

### 16.5 Rotes Heft

- Eigener Dialog zur Erfassung/Anzeige der Daten des roten Fahrzeugbriefs bzw. der Zulassungsbescheinigung Teil II

### 16.6 Fahrzeugzulassung

- **Zulassungsformular** aus Fahrzeug- und Kundendaten befüllt
- **PDF-Erzeugung mit FPDI** auf Basis des amtlichen Vordrucks

### 16.7 Fahrzeugverkauf

- **Verkaufsdialog** je Fahrzeug
- **KI-Verkaufstext-Generator** — erzeugt einen Inseratstext aus den Fahrzeugdaten, System-Prompt konfigurierbar
- Text bearbeitbar und als `verkaufstext.txt` beim Fahrzeug speicherbar

### 16.8 Etikettendruck (ZPL)

- **Grüne Plakette / gelbes Etikett** — Kennzeichen groß plus Firmen-URL, druckt direkt auf den konfigurierten ZPL-Etikettendrucker
- **Reifenetiketten** — 4 Stück pro Satz (vorne rechts/links, hinten rechts/links) mit Kennzeichen, Reifengröße und Lagerposition; getrennt für Sommer- und Winterreifen
- Beide Drucker werden in der LxCars-Konfiguration aus der Druckerliste zugeordnet

### 16.9 Spracheingabe für Wartungsdaten

- Wartungsdaten **einsprechen** statt tippen: „Kilometerstand 120369, Zahnriemen fällig bei 20000, Bremsflüssigkeit 02/2029"
- Lokales Whisper transkribiert, ein **lokales LLM wandelt den Text in strukturierte Felder**
- Übernommene Felder werden angezeigt

### 16.10 KI-Assistenz

- **KI-Chat je Fahrzeug** — Werkstattmeister-Assistent, der Fahrzeugdaten, KBA-Spezifikationen und Auftragshistorie kennt; Verlauf speicherbar und löschbar; System-Prompt konfigurierbar
- **KI-Positionsvorschläge** für Werkstattaufträge — aus den Arbeitsanweisungen, der nach Alter gewichteten Auftrags-/Rechnungshistorie des Kunden und den Fahrzeugdaten; bestätigte Vorschläge werden als Positionen eingefügt
- **KI-Zeitvorschläge** für Arbeitsanweisungen (geplante Minuten)

### 16.11 Werkstattaufträge

Werkstattaufträge sind normale Belege mit LxCars-Erweiterungen (`oe_ext` / `ar_ext`):

- **Fahrzeug mit Auftrag bzw. Rechnung verknüpfen** und Verknüpfung wieder lösen
- **Kilometerstand** am Auftrag und an der Rechnung
- **Plausibilitätsprüfung des km-Stands** gegen alle früheren Aufträge und Rechnungen desselben Fahrzeugs
- **KFZ-Ort** (wo steht das Fahrzeug) — Auswahlliste konfigurierbar
- **Auftragsstatus** — Liste frei konfigurierbar (z. B. Angenommen, In Arbeit, Warte auf Teile, Fertig, Abgeholt), inkl. Status zum Ausblenden aus der Liste
- **Bringetermin und Fertigstellung** mit Vorgabezeiten und Zeitraster
- **Kalender-Synchronisation** der Auftragstermine
- **WhatsApp-Terminbestätigung** zum Bringetermin (entprellt ausgelöst)
- Kennzeichen „gedruckt" und „intern"
- **Fahrzeugauswahl im Auftrag** aus allen Fahrzeugen des Kunden
- Alle LxCars-Initialdaten einer Faktura werden in **einem einzigen Aufruf** geladen
- **Auslastungsanzeige im Kalender** (geplante Minuten je Bringetermin-Tag)

### 16.12 Arbeitsanweisungen

- Anweisungen je Auftrag anlegen, ändern, löschen, alle löschen
- **Reihenfolge per Drag & Drop**
- **Master-Anweisungsliste** als Stammdaten: Autocomplete-Suche (sortiert wie die Artikelsuche: beginnt mit > Nummer > Wortanfang > enthält, darin nach Verwendungshäufigkeit), Verwaltungsdialog zum Anlegen/Ändern/Löschen, Prüfung auf doppelte Anweisungsnummern
- Bestehende Auftragsanweisung durch eine Master-Anweisung **ersetzen**
- **Nummernkreis** mit konfigurierbarem Präfix und Zähler
- **Geplante Minuten** je Anweisung, vorbelegt mit der zuletzt eingetragenen geplanten Zeit derselben Anweisung
- **Mitarbeiterzuweisung** einzeln oder für alle Anweisungen eines Auftrags
- **Schnellausfüllen** je Anweisung: benötigte Zeit = geplante Zeit, Erledigt von = angemeldeter Mitarbeiter
- Status offen/erledigt
- **Timer**: Start/Stopp je Anweisung, Nettoarbeitszeit wird addiert; der aktuell laufende Timer eines Mitarbeiters ist auftragsübergreifend abrufbar
- **Standard-Anweisungen am Fahrzeug**: am Fahrzeug hinterlegte Anweisungen (z. B. Innenreinigung) kommen von selbst in jeden neuen Auftrag, auf Wunsch mit Artikel als Position; wahlweise nur für den nächsten Auftrag

### 16.13 Mängelerfassung

- Mängel je Auftrag **oder** Rechnung erfassen, ändern, löschen, alle löschen
- **Mängelliste als Stammdaten** mit Autocomplete
- **Mängelklassen** und Freitext-Notiz je Mangel
- **Eigene Mängel** anlegen, die nicht in der Stammliste stehen

### 16.14 Mechaniker-Modus

Vereinfachte, tablet-taugliche Ansicht für die Werkstatt. Aktivierung und Mitarbeitergruppe in der LxCars-Konfiguration; optional als **Startansicht**.

- **Meine Aufträge** / **Alle Aufträge** umschaltbar, Filter über Kennzeichen, Kunde, Auftrag, Fahrzeug
- Auftragsdetail mit **Anweisungen, Positionen, Mängeln und Ersatzteil-Warenkorb**
- Anweisungen abhaken, **Timer starten/stoppen**, Soll- gegen Ist-Minuten
- Fahrzeugansicht schreibgeschützt aufrufbar
- **Aufträge, bei denen alle Anweisungen erledigt sind** (letzte 24 h) als eigene Liste

**Ersatzteil-Anforderungen**

- Teil per Artikelsuche oder als **Freitext** anfordern — legt gleichzeitig eine Auftragsposition an
- Bestehende Position als „muss bestellt werden" markieren, Markierung wieder entfernen
- **Fotos** zur Anforderung aufnehmen (mehrere je Anfrage), abrufen und einzeln löschen
- **Lieferant** wählen — Liste sortiert nach Bestellhäufigkeit, zusätzlich Namenssuche
- Status-Workflow: **Angefordert → Bestellt → Eingetroffen**, Rücksetzen auf „Angefordert" möglich
- Anfrage bearbeiten und löschen (nur solange offen)
- **Bestellstatus aller Positionen** eines Auftrags auf einen Blick
- Offene Anforderungen erscheinen gruppiert nach Auftrag als **Chips in der Infoleiste**

**„Auftrag fehlt"-Meldung**

- Fahrzeug per Name, Kennzeichen oder FIN suchen und melden, dass kein Auftrag existiert
- Alternativ als **Freitext** melden
- Offene Meldungen erscheinen in der Infoleiste und können dort erledigt werden

### 16.15 Auswertungen

- **Meine Auswertung** je Mechaniker — Tag/Woche/Monat:
  - produktive Stunden, Auslastung, Effizienz (Soll vs. Ist)
  - bearbeitete Aufträge und Fahrzeuge (mit Kennzeichen und Typ)
  - erledigte Anweisungen, bester Tag, persönlicher Rekord
  - Arbeitsstunden pro Tag als Diagramm
  - häufigste Tätigkeiten mit Anzahl und Durchschnittszeit
- **Team-Übersicht** für die Werkstattleitung — Team-Stunden, geplante Zeit, Effizienz, Auslastung gegen die Kapazität
- Arbeitszeitberechnung mit **Arbeitsbeginn, Arbeitsende und Pausenabzug** aus der Konfiguration
- Zugriff auf die Team-Auswertung über eine konfigurierbare Benutzergruppe
- **Personal → Leistung** *(LxCars)* — Leistungsdaten aller Mechaniker im Personal-Modul (Recht „Produktivität" oder Werkstattleitungs-Gruppe):
  - Zeitraum Woche/Monat/Quartal/Jahr mit Vorperioden-Vergleich, eine Abfrage für alle Mechaniker
  - Alle: Leistungsmatrix (Auslastung × Leistungsgrad), Ist gegen Vorgabe, gestapelter Verlauf, Rangliste mit Kurzverlauf, größte Unterschiede im Team je Tätigkeit
  - Einzeln: Kennzahlen mit Team-Wert, Stunden- und Leistungsgrad-Verlauf, Stärken/Schwächen je Tätigkeit gegenüber dem Team, Aktivitätsprofil Wochentag × Uhrzeit, laufender Timer mit Sprung zum Auftrag
  - Auslastung berücksichtigt genehmigten Urlaub, Arbeitslohn-Umsatz anteilig nach Ist-Minuten, regelbasierte Erkenntnisse in Textform
  - Ist-Zeit zählt am Tag des Arbeitsbeginns: jede Timer-Sitzung wird automatisch protokolliert (tageweise geteilt, Nettominuten), ohne zusätzliche Bedienung für den Mechaniker
  - Plausibilitätskontrolle: Tage über der Arbeitszeit (z. B. 8 h), vermutlich vergessene Timer, ungewöhnlich hohe oder niedrige Zeiten gegenüber Vorgabe bzw. Team-Median; alles mit Sprung in den Auftrag
  - Auftragsliste je Mechaniker, per Klick auf einen Diagramm-Balken auf Tag/Woche/Monat filterbar, Klick öffnet den Auftrag

### 16.16 HU-Serienbrief / HU-Benachrichtigungen

- Liste aller Kunden mit **demnächst fälliger Hauptuntersuchung** (Vorlauf in Monaten konfigurierbar)
- **Ausschlüsse**: je Kunde komplett („kein Serienbrief") und je Fahrzeug einzeln abschaltbar
- **PDF-Serienbrief** generieren — Brieftext als Vorlage mit Platzhaltern (`{anrede}`, `{name}`, `{fahrzeugliste}`, `{mitarbeiter}`)
- **Versand per SFTP an einen eLetter-Dienst** *(extern)*
- **Massenversand per WhatsApp** an ausgewählte Kunden
- **Automatischer WhatsApp-Versand als Cronjob**
- Auslösende Leistungsbezeichnungen konfigurierbar (welche Auftragspositionen als HU zählen)

### 16.17 Teilekataloge und technische Daten *(extern)*

**AAG-Online (DVSE TM.Next)**

- Token-basierte Anmeldung mit Zwischenspeicherung und automatischer Erneuerung
- **Beleg/Fahrzeug ans Portal übertragen** (ImportVoucher) und dort direkt öffnen — aus dem Auftrag **und** aus dem Fahrzeug
- **Fahrzeug per FIN öffnen** (ohne Auftragskontext)
- **TecDoc-Ktype-Auflösung**: Ktype-Nummer über einen Import-/Export-Roundtrip ermitteln und am Fahrzeug speichern
- **Motorkennbuchstaben per VIN-Decodierung** ermitteln, gespeicherte Motoren ohne Dubletten ergänzen
- Leichtgewichtiger Motor-Sync direkt aus dem aktuellen Beleg

**HGS-Data (Hella Gutmann)**

- Login mit gecachter Session (HGS begrenzt gleichzeitige Sitzungen)
- **HSN/TSN-Suche** löst die interne Fahrzeug-ID auf, die Fahrzeugdatenseite wird im Browser geöffnet

**Gutmann-Diagnose (mega macs X)** *(Schalter `feature_gutmann`)*

- Oberfläche des Diagnosegeräts als Seite in LxCars (Menü Fahrzeuge → Gutmann, Knopf in der Fahrzeugmaske), eingefärbt wie OSERP, Hell/Dunkel folgt live
- Läuft in jedem Browser und von überall über die Apache-Weiterleitung `/gutmann/`
- Fahrzeuge kommen über asanetwork/NETMAN ins Gerät

**SilverDAT**

- **VXS-Import**: Kalkulationspositionen aus SilverDAT als Auftrags- bzw. Rechnungspositionen übernehmen (Bulk-Import über einen Dialog)

**Gutachten-Import (PDF/Foto per KI)**

- Fremde Gutachten und Kostenvoranschläge jeder Herkunft als PDF oder Foto auslesen und den Auftrag damit ausfüllen: Fahrzeug (anlegen/verknüpfen/ergänzen), km-Stand, Gutachten- und Schadennummer, Versicherung sowie alle Kalkulationspositionen (Teile, Lohn, Lack, Nebenkosten) – Vorschau mit abwählbaren Positionen und Summenabgleich, Datei wird im Fahrzeugordner abgelegt
- **Weroni Rechtsprüfung**: prüft das importierte Gutachten auf Knopfdruck vollständig (130-%-Regel, Wiederbeschaffungswert/Restwert, Wertminderung, Nutzungsausfall, Gutachterkosten, Haftung, Werkstattrisiko), entscheidet mit Ampel, stellt die Ansprüche des Kunden auf und formuliert die Kommunikation an Kunde (E-Mail/WhatsApp) und Versicherung – mit Versandprotokoll

### 16.18 AU / Abgasuntersuchung („Special")

- Erzeugt **AU-Prüfbelege als PDF** auf Basis der amtlichen Vorlagen: Benzin G-Kat, G-Kat OBD, Diesel, Diesel OBD
- Messwerte werden in die Vorlagen-PDFs einpositioniert
- Optionaler **Direktdruck** auf den Prüfstandsdrucker
- Aufruf über eine eigene Schaltfläche in der Faktura

> Das Special-Modul liegt in einem eigenen, nicht-öffentlichen Repository und ist im Haupt-Repo per `.gitignore` ausgeschlossen. Der Backend-Einstieg läuft über einen Symlink, der beim Setup angelegt wird.

### 16.19 ANPR — Kennzeichenerkennung *(Schalter `feature_anpr`)*

Automatische Kennzeichenerkennung an der Werkstattzufahrt.

- **Kameras** für die Erkennung anlegen, bearbeiten, löschen
- **Aktoren** (z. B. Torsteuerung, Schranke) anlegen, bearbeiten, löschen
- **Erkennungen** werden vom Python-Dienst gemeldet und erscheinen als Chips in der **Infoleiste** — mit Zuordnung zum Fahrzeug bzw. Kunden
- Erkennung als erledigt markieren
- **Erkennungshistorie** in der Konfigurationsansicht, komplett löschbar
- **Gesundheitsprotokoll** des Dienstes
- **Dienststeuerung**: Status prüfen, neu starten, **journalctl-Log** einsehen
- **Testlauf** mit einer Bild- oder Videodatei gegen das Erkennungsskript
- **Near-miss-Debug-Snapshots** auflisten, ansehen und löschen — zeigt, was knapp nicht erkannt wurde
- Umfangreicher eigener Konfigurations-Tab mit Vorgabewerten

### 16.20 Weitere LxCars-Integrationen

- **Wiki-Artikel je KBA** (HSN/TSN) — fahrzeugspezifisches Werkstattwissen
- **Werkstattauftrag aus einer Telefonaufnahme** generieren (KI)
- **Fahrzeugsuche** in der globalen Suche und in der erweiterten Suche
- Fahrzeug-Karte in der CRM-Ansicht des Kunden

### 16.21 LxCars-Konfiguration (eigener Tab)

| Bereich | Einstellungen |
|---|---|
| Allgemein | API-Key, Chat-System-Prompt, Verkaufstext-System-Prompt |
| Arbeitsanweisungen | Präfix, Startnummer |
| Dateien | Automatisch anzulegende Fahrzeug-Unterordner |
| Aufträge | Statusliste, auszublendender Status, KFZ-Ort-Optionen, Vorschautage |
| HU | Vorlaufmonate, auslösende Leistungsbezeichnungen, Brieftext, WhatsApp-Versand |
| AAG-Online | Benutzer, Passwort, zweites Passwort |
| HGS-Data | Benutzer, Passwort |
| Termine | Standard-Abgabezeit, Standard-Fertigstellungszeit, Zeitraster |
| Etikettendrucker | Drucker für grüne Plakette, Drucker für Reifenetiketten |
| Zeiterfassung | Werkstattleitungs-Gruppe, Arbeitsbeginn, Arbeitsende, Pausen |
| E-Mail | Betreff, Textvorlage, vollständige Daten anhängen |
| Mechaniker-Modus | aktivieren, Mitarbeitergruppe |
| Wartung | Wartungsprüfung aktivieren |

---
### 16.22 Eigener Fahrzeugscheinscanner

- Fahrzeugscheine auf dem eigenen Server auslesen (RapidOCR, CPU) statt über die externe API
- Umschalter in der LxCars-Konfiguration, Installation über `install.sh --only fsscanner`

### 16.23 Eingangsverzeichnis für Fahrzeugscheine (Dokumentenscanner)

- Je Mandant mit LxCars ein überwachtes Verzeichnis (Standard `/home/<oserp-benutzer>/Fahrzeugscheine/<db>`, in der Firmenkonfiguration änderbar); ein Dokumentenscanner (ScanSnap) legt den flach gescannten Fahrzeugschein dort ab
- Dienst `oserp-fahrzeugschein-eingang` erkennt neue Dateien sofort (inotify, kein Cron), schickt sie durch den konfigurierten Scanner und stellt sie live in die Scanliste
- Erkannte Dateien nach `verarbeitet/`, nicht erkannte nach `fehler/` mit Begründung; Status, Pfad und Fehler in Firmenkonfiguration → LxCars

## 17. Spezialwerkzeug *(LxCars)*

- Spezialwerkzeuge unter **Lager → Spezialwerkzeug** einlagern: Lagerort, Lagerplatz, Status (verfügbar, verliehen, defekt)
- **KI-Zuordnung**: die KI erkennt aus Bezeichnung und Flottenprofil, zu welchen Motoren und Fahrzeugen das Werkzeug passt — über Marken hinweg (Konzernmotoren), mit Motorcodes, Hersteller/HSN, Kraftstoff, Hubraum, Leistung, Baujahr
- Regeln vom Menschen änderbar: ein-/ausschalten, bearbeiten mit Live-Vorschau, Ausschlussregeln, Fahrzeuge fest zuordnen oder ausschließen
- Karte **Spezialwerkzeug** in Fahrzeugansicht und Werkstattauftrag: was passt, wo liegt es
- Treffer-Cache in der Datenbank, Trigger je Fahrzeug, „Neu berechnen" nach Datenimporten
- **Verleih und Verkauf im Shop** *(Shop)*: je Angebot ein Artikel, Miete als Vorgabe ein Drittel des Einkaufspreises, Werkzeugsuche nach HSN/TSN oder Fahrgestellnummer auf der Webseite

# Teil C — Shop

## 18. Shop — Webshop-Anbindung *(Shop)*

- **Verkaufskanäle**: beliebig viele HugoShops und eBay-Zugänge je Firma, je Kanal Aufschlag, Rundung auf ,99, Titel/Beschreibung/Bilder je Artikel, „nicht verfügbar"
- **HugoShop**: Produktseiten aus Vorlagensätzen, Aufträge für den Läufer (Cron oder Knopfdruck), Bau lokal mit Hugo oder über HugoCMS, Paket mit Shortcodes und Widget-Bundle
- **Widgets** (Web Components): Suche, Warenkorb, Login/Registrierung, Kundenkonto, Kasse, Rechnung, Kontakt, Werkzeugsuche
- **Öffentliche Shop-API** mit Schlüssel und Aktions-Whitelist; Warenkorb, Bestellung mit Rechnung, PayPal, Rechnungsdownload, Weiterleitungen
- **Versand**: Versandarten mit Zonen und Staffeln, Maße und Mindestabnahme je Artikel, Prüfung vor dem Veröffentlichen
- **Widerruf** (§ 356a BGB) mit Nachweis und Mails
- **Lagerbuchung** je Verkauf vom Shop-Lagerplatz
- Shop-Übersicht im ERP: Kennzahlen, Bestellungen, offene Zahlungen, Widerrufe, Aufträge, Einrichtungsprüfung

# Anhang

## Anhang A — Feature-Schalter

| Schalter | Wirkung |
|---|---|
| `lxcars` | Kompletter Werkstattbereich (siehe Teil B) |
| `feature_anpr` | ANPR-Kennzeichenerkennung inkl. Konfigurations-Tab (Standard: an) |
| `feature_nvr` | Videoüberwachung / NVR (Standard: an) |
| `feature_gutmann` | Gutmann-Diagnose: Hella Gutmann mega macs als Seite in LxCars, OSERP-Farben, jeder Browser (Standard: aus, braucht `install/gutmann-proxy.sh`) |
| `feature_datev` | DATEV-Funktionen |
| `feature_ustva` | UStVA-Kennzahlen in den kivitendo-Auswertungen |
| `feature_reverse_charge` | Reverse Charge (§ 13b UStG): Steuerzone, Kontenzuordnung, Kennzahl 60 und Hinweissatz (Standard: aus) |
| `ustva_permanent_extension` | Dauerfristverlängerung — verschiebt die berechnete Abgabefrist um einen Monat |
| `lxcars_mechanic_mode` | Mechaniker-Modus im Menü und als Startansicht |
| `lxcars_hu_whatsapp_enabled` | HU-Benachrichtigungen per WhatsApp |
| `lxcars_wartung_enabled` | Prüfung der Wartungsdaten vor Auftragsabschluss |
| `telegram_enabled` | Telegram-Messaging |
| eBay, DHL, SumUp, Brevo, WhatsApp | jeweils über hinterlegte Zugangsdaten aktiv |
| `webdav`, `doc_storage` | Dokumentenablage und WebDAV-Synchronisation |
| `debug` | Debug-Modus in der Oberfläche |

## Anhang B — Konfigurations-Tabs

**Stammdaten** — Firma · Mitarbeiter · Lager · CRM
**Buchhaltung** — Standardkonten · Buchungskonfiguration · DATEV-Prüfung · SEPA/Bank
**Belege** — Nummernkreise · Belegverknüpfungen · Löschbare Belege · E-Rechnung · Inventur
**Features** — Features · LxCars *(LxCars)* · ANPR *(Schalter)* · KI und Gesundheit
**Werkzeuge** — Hinzufügen (Buchungsgruppen, Steuerzonen, Steuersätze, Bankkonten) · Stammdaten-Listen (Einheiten, Kundentypen, Warengruppen, Preisgruppen, Preisfaktoren, Abteilungen, Zahlungs-/Lieferbedingungen, Belegsprachen, Projekttypen, Projektstatus, Anreden)

Über allen Tabs liegt eine **Feldsuche** — Eingabe von „iban", „zugferd", „inventur" oder „plakette" springt direkt zum passenden Feld.

## Anhang C — Hintergrunddienste & Cronjobs

| Dienst | Aufgabe |
|---|---|
| **SSE-Server** (Node.js, pm2) | Echtzeit-Benachrichtigungen an alle Browser |
| **Whisper-Server** (Python) | Lokale Spracherkennung ohne Cloud |
| **go2rtc** | Kamera-Streaming |
| **camera-monitor** | Auswertung der Kamerastreams, Ereigniserzeugung |
| **plate-recognition** | ANPR-Erkennungsdienst *(LxCars)* |
| `whatsapp-reminders.php` | Terminerinnerungen und HU-Benachrichtigungen versenden |
| `mailings.php` | Rundschreiben in Etappen versenden (alle 5 Minuten) |
| `ebay-orders.php` | eBay-Bestellungen importieren |
| `post-unbooked-invoices.php` | Noch nicht verbuchte Rechnungen nachbuchen |
| `weroni-monitor.php` | Weroni-Aufgaben im Hintergrund abarbeiten |
| **Webhooks** | `whatsapp.php`, `telegram.php`, `part-image.php` |

---

## Grundsätze hinter allem

| Prinzip | Umsetzung |
|---|---|
| UX First | Jede Entscheidung priorisiert Bedienbarkeit |
| Logik in der Datenbank | SQL statt PHP — PHP ist nur Transportschicht |
| Ein Request = eine Query | Keine Datenassemblierung im Backend |
| Single Source of Truth | Der Pinia-Store verhindert doppelte Abrufe |
| Kein Hardcoding | Alles kommt aus der Datenbank |
| Prepared Statements | Durchgängig parametrisierte Queries |
| Responsive | Desktop, Tablet, Mobil aus einer Codebasis |
| kivitendo-kompatibel | Läuft auf bestehenden kivitendo-Datenbanken; Erweiterungen liegen in eigenen Tabellen und in `defaults_oserp` |
