# Testdateien für die eingebauten Editoren

Echte Dateien, an denen die Tests in `tests/office/` die Format-Treue nachweisen.

## `poi/` — aus Microsoft Office

Unverändert aus der Testsammlung von Apache POI
(https://github.com/apache/poi, Ordner `test-data/`), Lizenz Apache-2.0.
Erzeugt mit Microsoft Word, Excel und PowerPoint (Versionen 2007 bis 2016,
Windows und Mac) — nachzulesen in `docProps/app.xml` jeder Datei.

## `libreoffice/` — aus LibreOffice

Dieselben Dokumente, von LibreOffice 24.2 geöffnet und als ODT, ODS und ODP
gespeichert:

    soffice --headless --convert-to odt --outdir libreoffice poi/SampleDoc.docx

## `eigene/` — für einzelne Prüfungen angelegt

Kleine Dateien mit genau bekanntem Inhalt (Formeln mit bekanntem Ergebnis,
Seitenformat, Bilder). Mit LibreOffice erzeugt; wie, steht im jeweiligen Test.

## `bilder/` — Testbilder für den Bildeditor

PngSuite und Bilder aus Office-Dokumenten; Herkunft und Lizenz stehen in `bilder/README.md`.

## `pdf/` — Testdateien für den PDF-Editor

Selbst erzeugte PDFs (mehrseitig, gedreht, verschlüsselt, mit Formular);
Herkunft steht in `pdf/README.md`.

# Weitere Prüfungen mit echten Dateien

Über die festen Testdateien hinaus gibt es zwei Läufe, die einen beliebigen
Ordner mit eigenen Dateien prüfen. Beide lesen nur, die Originale bleiben
unangetastet.

Korpus: jede Datei öffnen, eine Kleinigkeit ändern, speichern, wieder öffnen
und mit LibreOffice gegenprüfen.

    node --max-old-space-size=7000 tests/office/korpus.mjs <Ordner…> [--nur ods,xlsx] [--office 30]

Oberfläche: ein echter Browser (Chrome ohne Fenster) öffnet jede Datei im
Editor, bedient ihn mit Maus und Tastatur und speichert; das Ergebnis wird mit
den Bibliotheken und LibreOffice geprüft. Dateien, deren Name mit `Kaputt`
oder `Verschlüsselt` beginnt, müssen mit einem verständlichen Satz abgelehnt
werden.

    node tests/office/ui/run.mjs <Ordner> [--aus <Ordner>] [--fotos <Ordner>] [--nur <Name>]
    node tests/office/ui/dateimanager.mjs [--fotos <Ordner>]

`npm run test:office:ui` fährt beide Oberflächentests (Dateimanager und die
Dateien aus `eigene/`).
