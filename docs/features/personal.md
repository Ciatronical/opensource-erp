---
title: Personalakten und Personalschreiben
summary: Mitarbeiter in einer Minute einstellen, Abmahnung, Kündigung, Vertrag und Zeugnis aus Vorlagen mit Eingabefeldern, Personalstammblatt und Personalakte
group: core
category: Personal
order: 60
status: stable
since: 2026-12-01
keywords: [Personal, Personalakte, Personalstammblatt, Personalfragebogen, Arbeitsvertrag, Abmahnung, Kündigung, Aufhebungsvertrag, Arbeitszeugnis, Vorlagen, Einstellung, Kündigungsfrist]
---

# Personalakten und Personalschreiben

Unter **Personal → Personalakten** liegt alles zu einem Mitarbeiter an einer Stelle: Stammdaten, Gehalt und die Personalakte mit allen Dokumenten. Die Ansicht verlangt das Recht **Personalverwaltung**.

## Mitarbeiter einstellen

**Mitarbeiter einstellen** öffnet eine einzige Maske: Person, Stelle, Vergütung. Vorbelegt ist, was im Betrieb üblich ist (Wochenstunden, Urlaubstage, nächste Personalnummer, Beginn am Ersten des nächsten Monats); die Beschäftigungsart stellt die übrigen Vorgaben passend ein (Teilzeit, Minijob mit Stundenlohn …). Der Ort ergänzt sich aus der Postleitzahl.

Nach **Einstellen** ist der Mitarbeiter angelegt – mit Stammdaten, Gehalt und Urlaubsanspruch (im Eintrittsjahr anteilig) – und erscheint sofort in Lohnabrechnung und Urlaubsplanung. Der zweite Schritt zeigt die Unterlagen, die aus diesen Angaben bereits fertig sind: der passende Arbeitsvertrag (unbefristet, befristet oder Minijob), die Verpflichtung auf Vertraulichkeit, das Personalstammblatt und der vorausgefüllte Personalfragebogen. **Erstellen und drucken** legt alles in der Personalakte ab und öffnet ein einziges PDF. Steuer-ID, Krankenkasse und Bankverbindung trägt der Mitarbeiter im Fragebogen ein.

Ein Zugang zum Programm ist dafür nicht nötig. Legt der Administrator später einen Benutzer mit dem angezeigten Anmeldenamen an, gehört er automatisch zu dieser Akte.

## Schreiben erstellen

In der Akte steht für jedes Ablagefach mit Vorlagen ein Knopf: **Arbeitsvertrag und Zusätze**, **Abmahnung**, **Kündigung**, **Aufhebungsvertrag**, **Arbeitszeugnis**, **Bescheinigungen**. Ein Klick zeigt die passenden Vorlagen, das Suchfeld findet jede Vorlage über alle Fächer.

Nach der Wahl stehen links nur die wenigen Angaben, die das Schreiben braucht (bei der Abmahnung wegen Unpünktlichkeit: Datum, Arbeitsbeginn, tatsächliches Erscheinen), rechts sofort der fertige Text. Alles andere kommt aus den Stammdaten: Anrede, Anschrift, Eintritt, Vergütung, Urlaub. **Ablegen und drucken** (auch Strg+Eingabe) erzeugt das PDF und legt es in die Personalakte.

- **Kündigungsfrist**: Bei Kündigung und Aufhebungsvertrag ist das Beendigungsdatum nach § 622 BGB vorgeschlagen, berechnet aus Eintritt, Probezeit und dem Tag des Zugangs. Wird der Zugang geändert, rechnet das Programm neu. Vertraglich oder tariflich abweichende Fristen kennt es nicht – das Datum lässt sich überschreiben.
- **Übernahme in die Stammdaten**: Das Beendigungsdatum einer Kündigung wird als Austrittsdatum gespeichert, eine neue Befristung oder Wochenarbeitszeit ebenso. Unter dem Feld steht, was übernommen wird.
- **Fehlende Stammdaten** (Anrede, Anschrift) lassen sich direkt im Dialog nachtragen. Was sonst fehlt, steht im Text als markierte Lücke; der Dialog zählt die offenen Angaben.
- **Text bearbeiten** schaltet vom Formular in den Editor, wenn der Wortlaut im Einzelfall anders sein soll.

Kündigung und Aufhebungsvertrag sind nur schriftlich mit eigenhändiger Unterschrift wirksam (§ 623 BGB). Die Vorlagen sind Muster und ersetzen keine Rechtsberatung.

### Mitgelieferte Vorlagen

| Fach | Vorlagen |
|------|----------|
| Arbeitsvertrag und Zusätze | Arbeitsvertrag unbefristet, befristet, Minijob; Änderungsvertrag; Verlängerung der Befristung; Verpflichtung auf Vertraulichkeit und Datenschutz; Übergabeprotokoll Arbeitsmittel; Gehaltserhöhung |
| Abmahnung | Unpünktlichkeit, unentschuldigtes Fehlen, Krankmeldung versäumt, Arbeitsanweisung missachtet, mangelhafte Arbeit, private Handynutzung, Verhalten gegenüber Kunden oder Kollegen, freier Sachverhalt; Ermahnung |
| Kündigung | ordentlich, in der Probezeit, fristlos; Bestätigung einer Eigenkündigung |
| Aufhebungsvertrag | mit Freistellung und Abfindung nach Wahl |
| Arbeitszeugnis | einfach, qualifiziert (Note wählen – der Zeugnistext entsteht daraus), Zwischenzeugnis |
| Bescheinigungen | Arbeitsbescheinigung, Urlaubsbescheinigung, Einladung zum Personalgespräch |

## Vorlagen anpassen

**Vorlagen** öffnet den Editor. Eine Vorlage besteht aus dem Text mit Bausteinen und aus Eingabefeldern:

- **Stammdaten-Bausteine** (Briefanrede, Name, Eintrittsdatum, Vergütung, Resturlaub, gesetzliches Kündigungsdatum, er/sie, sein/ihr …) füllt das Programm.
- **Eingabefelder** sind das, was bei jedem Schreiben neu gefragt wird: Text, Datum, Uhrzeit, Zahl, Betrag, Auswahl oder ein Ankreuzfeld, das einen Textbaustein ein- oder ausschaltet. Eine Vorgabe kann aus den Stammdaten kommen (`=entry_date`, `=notice_end`, `=today`).

Mitgelieferte Vorlagen lassen sich ändern; **Original wiederherstellen** holt die Auslieferung zurück. Am schnellsten entsteht eine eigene Vorlage über **Als Kopie bearbeiten**. Mit „Beim Einstellen eines Mitarbeiters anbieten“ erscheint sie im Einstellungsdialog.

## Stammdaten, Stammblatt und Akte

- **Stammdaten**: alle Angaben für Lohnabrechnung und Schreiben. Was noch fehlt, ist markiert und steht als Hinweis in der Mitarbeiterliste.
- **Personalstammblatt**: alle Stammdaten samt Vergütung auf einem Blatt, für Akte und Lohnbüro. Der **Personalfragebogen** (ausgefüllt oder leer) geht an den Mitarbeiter und enthält kein Gehalt.
- **Stammdaten exportieren (CSV)** unter „Mehr“: alle Mitarbeiter als Tabelle für Lohnbüro oder Steuerberater.
- **Personalakte**: erzeugte Schreiben und hochgeladene Dokumente (PDF, Bilder, Textdokumente), sortiert nach Ablagefächern.
- **Anstehend**: Die Leiste über der Liste zeigt, was demnächst Aufmerksamkeit braucht – Ende der Probezeit, Ablauf einer Befristung, erster und letzter Arbeitstag, Geburtstag, Betriebsjubiläum.

## Wer ist Mitarbeiter?

Nicht jedes Benutzerkonto gehört zu einem Menschen mit Arbeitsvertrag – etwa die Wandanzeige in der Werkstatt oder ein Tablet. Unter **Personalakten → Mehr → Wer ist Mitarbeiter?** steht jedes Benutzerkonto mit einem Schalter. Wer auf „Kein Mitarbeiter“ steht, erscheint nicht mehr in Personalakten, Lohn (Gehaltseinstellungen, neue Lohnläufe), Urlaub und im CSV-Export. Die Anmeldung des Kontos und bereits vorhandene Daten bleiben unberührt; der Schalter lässt sich jederzeit zurückstellen. Jede Änderung wird sofort gespeichert.

Technisch: Tabelle `hr_non_staff` (ausgenommene Konten), SQL-Funktion `hr_is_staff(employee_id)`, Schnittstelle `savePersonnelStaff`.

## Für Entwickler

Die mitgelieferten Vorlagen stehen lesbar unter `dev/hr-vorlagen/`. `python3 tools/build-hr-templates.py` erzeugt daraus die Seed-Datei `backend/upstall/crm/company_data/hr_document_template_defaults.csv` und trägt den Stand in `company_schema.sql` ein; beim nächsten Schema-Update kommen geänderte Vorlagen in jede Firma. Angepasste Fassungen einer Firma (`hr_document_templates`) bleiben unberührt.
