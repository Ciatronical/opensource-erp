# Testdateien für den PDF-Editor

Kleine PDF-Dateien, an denen `tests/office/pdf-*.test.mjs` die Arbeit des
PDF-Editors nachweisen. Alle Dateien sind für dieses Projekt erzeugt, enthalten
keine fremden oder privaten Inhalte und stehen unter derselben Lizenz wie das
Projekt (AGPL-3.0). Die zugrunde liegenden Office-Dateien aus `../poi/` sind
Apache-2.0 (siehe `../README.md`).

| Datei | Herkunft |
| --- | --- |
| `mehrseitig.pdf` | LibreOffice 24.2 aus einem selbst geschriebenen Flat-ODT: drei A4-Seiten mit den Texten „SEITE-EINS Alpha“, „SEITE-ZWEI Beta“, „SEITE-DREI Gamma“, Überschriften als Lesezeichen, Titel/Stichwort/Autor als Metadaten |
| `sampledoc.pdf` | LibreOffice 24.2 aus `../poi/SampleDoc.docx` (`soffice --headless --convert-to pdf`) |
| `praesentation.pdf` | LibreOffice 24.2 aus `../poi/bar-chart.pptx` (eine Querformat-Folie mit Diagramm) |
| `formular.pdf` | `mehrseitig.pdf` plus AcroForm (Textfeld „Name“ = „Max Mustermann“, Kontrollkästchen „Einverstanden“, angehakt), mit pdf-lib ergänzt — LibreOffice lässt sich aus der Kommandozeile kein Formular entlocken |
| `verschluesselt.pdf` | `mehrseitig.pdf`, mit `mutool clean -E aes-128 -O besitzer -U geheim` verschlüsselt (Benutzerkennwort `geheim`) |
| `nur-besitzerkennwort.pdf` | dasselbe mit leerem Benutzerkennwort (nur Besitzerkennwort, öffnet ohne Eingabe, ist aber verschlüsselt) |
| `pdfa.pdf` | `sampledoc.pdf`, mit Ghostscript als PDF/A-2b umgeschrieben (`gs -dPDFA=2 -sDEVICE=pdfwrite …`), enthält `pdfaid:part` in den XMP-Metadaten |

Nicht als Datei abgelegt, sondern in den Tests zusammengesetzt:

- gedrehte Seiten (`/Rotate` 90/180/270), CropBox mit Versatz, MediaBox mit
  Versatz: `variant()` in `../../pdf-helpers.mjs` leitet sie aus `mehrseitig.pdf` ab
- digital signierte PDF und XFA-Formular: künstlich aufgebaut (Signaturfeld mit
  `/V`-Wörterbuch und `/ByteRange` bzw. `/XFA`-Eintrag) — eine echte Signatur
  lässt sich ohne Zertifikat nicht erzeugen; die Erkennung prüft die
  Struktur, nicht die Gültigkeit der Signatur

`pdf-userfiles.test.mjs` liest zusätzlich eine Stichprobe echter Benutzer-PDF
(`OSERP_PDF_SAMPLE_DIR`, Vorgabe `/home/work/autoprofis`); diese Dateien werden
nur gelesen und nie ins Repository kopiert. Fehlt das Verzeichnis, wird der Test
übersprungen.
