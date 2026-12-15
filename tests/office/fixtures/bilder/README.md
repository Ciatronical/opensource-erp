# Testbilder für den Bildeditor

Echte Dateien für `tests/office/image-*.test.mjs`.

## `pngsuite/` — PngSuite von Willem van Schaik

Die offizielle PNG-Testsammlung (http://www.schaik.com/pngsuite/, Archiv
`PngSuite-2017jul19.zip`), unverändert. Lizenz: Kopieren, Ändern und
Weitergeben für jeden Zweck ohne Gebühr erlaubt (`pngsuite/PngSuite.LICENSE`,
(c) Willem van Schaik, 1996, 2011).

Enthalten sind alle gültigen Dateien: Graustufen 1/2/4/8/16 Bit, RGB 8/16 Bit,
Paletten 1/2/4/8 Bit, Graustufen und RGB mit Alpha (8/16 Bit), Interlace
(`basi…`, `s…i…`), Transparenz per tRNS (`tb…`, `tp…`, `tm3…`), Hintergrund
(`bg…`), Gamma (`g…`), Farbprofil/Chunks (`c…`, `exif2c08`), Filter (`f…`),
zlib-Stufen (`z…`), geteilte IDAT-Chunks (`oi…`). Die absichtlich defekten
Dateien (`x…`) sind weggelassen.

## `poi/` — Bilder aus Office-Dokumenten

Aus den Testdokumenten von Apache POI (https://github.com/apache/poi,
`test-data/`, Lizenz Apache-2.0), mit `unzip` aus den Dokumenten geholt:

| Datei | Herkunft |
|---|---|
| `VariousPictures-palette.png` | `VariousPictures.docx`, `word/media/image2.png` (Palette, 8 Bit) |
| `VariousPictures-foto.jpeg` | `VariousPictures.docx`, `word/media/image5.jpeg` (JPEG) |
| `pptx2svg-rgb.png` | `pptx2svg.pptx`, `ppt/media/image1.png` (RGB, 8 Bit) |
| `51470-foto.jpeg` | `51470.xlsx`, `xl/media/image1.jpeg` (Foto 640 × 480, JPEG) |
| `VariousPictures-rgba-1…3.png` | RGBA-PNGs mit halbtransparenten Kanten aus `libreoffice/VariousPictures.odt` (`Pictures/`), der von LibreOffice 24.2 gespeicherten Fassung von `VariousPictures.docx` |
