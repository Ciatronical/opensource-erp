# LED-Anzeige (Erweiterung `ledwall`)

Seiten einer LED-Leuchtreklame in OSERP gestalten und auf die Anzeige senden.
Angesteuert werden HuiDu-Vollfarbkarten (getestet: HD-C16L, Firmware 7.11,
1280 × 192 Bildpunkte) direkt über das Netzwerk, ohne HDPlayer oder LedArt.

Aufruf: Menü → **LED-Anzeige** (`/led-anzeige`). Einschalten unter
Firmenkonfiguration → Module und Funktionen → Erweiterungen.

## Was die Oberfläche kann

Eine Anzeige spielt **Seiten** nacheinander ab. Jede Seite besteht aus einem
oder mehreren **Bereichen** nebeneinander, jeder Bereich zeigt einen Inhalt:

| Inhalt | Möglichkeiten |
|--------|---------------|
| Text | steht, Laufschrift nach links oder rechts, rollt nach oben; Farbe, Verlauf, Umriss, Schatten, Hintergrund, Schriftart, Schriftgrösse; Belebung (Blinken, Pulsieren, Regenbogen, Schreibmaschine, Welle) |
| Bild / Video | Bild, GIF-Animation oder Video aus der Mediathek; einpassen, füllen oder strecken |
| Uhr | Ziffern oder Zeiger, Datum, Wochentag, Sekunden |
| Countdown | zählt bis zu einem Zeitpunkt herunter, danach hoch; mit Einheiten oder Doppelpunkten |
| QR-Code | beliebiger Inhalt, meist eine Webadresse |

Dazu je Seite: Ein- und Ausblendeffekte der Karte, Standzeit, **Zeitplan**
(Wochentage, Uhrzeit, Zeitraum, auch über Mitternacht), **Rahmen** (fest,
Lauflicht, Blinken) und Vorlagen für neue Seiten. „Nur diese Seite zeigen“
schickt eine einzelne Seite zum Ausprobieren auf die Anzeige.

Unter **Einstellungen der Anzeige**: Ein/Aus, Helligkeit (fest oder nach
Uhrzeit), tägliche Einschaltzeiten, Uhr stellen, Testbilder. Diese Werte liegen
in der Steuerkarte, nicht in der Datenbank.

## Aufbau

| Ort | Inhalt |
|-----|--------|
| `backend/upstall/ledwall/company_schema.sql` | Tabellen `ledwall_devices`, `ledwall_pages`, `ledwall_areas`, `ledwall_files` und die Funktionen, die den Stand als ein JSON-Objekt liefern |
| `backend/api/ledwall/huidu.class.php` | Protokoll der Steuerkarte: Programme übertragen, Einstellungen, Bildschirmfoto |
| `backend/api/ledwall/text_image.class.php` | Text als Bild, Band oder Folge von Einzelbildern |
| `backend/api/ledwall/media.class.php` | Bilder einpassen, GIF und Video umrechnen (ffmpeg), QR-Code (qrencode), Ziffernbilder für Uhr und Countdown |
| `backend/api/ledwall/program.class.php` | Seiten → Programme der Karte, Dauer der Seite, eigener Rahmen, Vorschau |
| `backend/api/ledwall/ledwall.php` | API-Funktionen |
| `src/features/ledwall/` | Oberfläche |

Die Dateien der Mediathek liegen im Datenverzeichnis der Firma unter
`ledwall/`, umgerechnete Fassungen in `ledwall/cache/`.

## Was man über die Karte wissen muss

- Die Karte setzt nichts selbst: Texte sind fertige Bilder, Uhr und Countdown
  baut sie aus mitgelieferten Ziffern- und Wortbildern zusammen.
- Eine Seite läuft, bis ihr längster Bereich einmal durch ist. Kürzere Bereiche
  beginnen so lange von vorn. Bei mehreren Bereichen bekommt die Seite deshalb
  eine feste Dauer, und der Ausblendeffekt entfällt (siehe Kopf von
  `program.class.php`).
- Laufschrift und Rollen dauern Bildlänge ÷ Tempo. Die Stufen 0 bis 4 laufen
  mit 300, 240, 180, 120 und 60 Bildpunkten je Sekunde, 5 und 6 mit 30 und 20.
- Jedes Bildschirmfoto hält eine laufende Laufschrift kurz an.
- Zeitpläne, Helligkeit und Einschaltzeiten richten sich nach der Uhr der
  Karte. Sie stellt nicht selbst auf Sommerzeit um; OSERP stellt sie bei jedem
  Senden. Die Uhr auf einer Seite trägt den Zeitversatz von dem Moment, in dem
  gesendet wurde. **Nach der Zeitumstellung einmal neu senden** — die Karte
  „Einstellungen der Anzeige“ warnt, wenn die Uhr abweicht.
- Nach dem Ausschalten ist die Karte etwa 15 Sekunden nicht erreichbar.
- Nimmt die Karte nichts an („belegt“), hat meist HDPlayer oder LedArt eine
  Übertragung nicht beendet: Anzeige kurz vom Strom nehmen.

## Voraussetzungen auf dem Server

PHP mit gd (FreeType) und intl, dazu `fontconfig` (`fc-match`, `fc-list`).
Für GIF-Animationen und Videos `ffmpeg`, für QR-Codes `qrencode`. Fehlt eines
davon, meldet die Oberfläche das beim betroffenen Inhalt.

## Nicht enthalten

Sensoren (Helligkeit, Temperatur), Einrichtung der Module und Firmware-Updates
bleiben bei HDPlayer. Einen Befehl für den Neustart der Karte gibt es über das
Netzwerk nicht.
