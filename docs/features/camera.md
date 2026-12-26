---
title: Videoüberwachung
summary: IP-Kameras, Objekterkennung, Ereignisse und Regeln — ohne Fremdsoftware
group: core
category: Kamera
order: 85
status: stable
flag: feature_nvr
---

# Videoüberwachung

Das Kamera-Modul verbindet IP-Kameras mit dem ERP. Erkannte Objekte (Personen, Fahrzeuge, Tiere) erscheinen als Ereignisse mit Snapshot und Videoclip und können Regeln auslösen (Browser-Benachrichtigung, WhatsApp, E-Mail).

Das Modul kommt ohne Docker und ohne Fremdsoftware wie Frigate aus: es besteht aus zwei schlanken systemd-Diensten, die beide über die ERP-Oberfläche installiert und gesteuert werden.

---

## Architektur

```
IP-Kameras (RTSP)
       │
       ├──▶  go2rtc ──────────▶ Live-Bild im Browser (WebRTC/MJPEG)
       │     (Binary, 1984)
       │
       └──▶  camera-monitor ──▶ Bewegungserkennung + KI (YOLO/Coral/OpenVINO)
             (Python-Dienst)         │
                                     ├──▶ camera_event in der DB + Snapshot/Clip
                                     └──▶ pg_notify → SSE → Browser-Meldung
```

| Komponente | Aufgabe | Ort |
|---|---|---|
| **go2rtc** | Wandelt RTSP in browsertaugliche Streams um. Einzelne Binary (~8 MB), keine Abhängigkeiten. | `backend/services/go2rtc/` |
| **camera-monitor** | Liest die RTSP-Streams direkt, erkennt Bewegung und Objekte, schreibt Ereignisse, nimmt Clips auf. | `backend/services/camera-monitor/` |
| **stream.php / mjpeg.php** | Liefern Standbild bzw. MJPEG-Stream authentifiziert über den Webserver aus (kein Mixed-Content bei HTTPS). | `backend/api/camera/` |
| **media.php** | Liefert Snapshots und Clips nur mit gültiger Session und nur aus der eigenen Mandanten-DB aus. | `backend/api/camera/` |

Ohne go2rtc läuft die Live-Ansicht im **Basis-Modus**: `stream.php` holt das Standbild per ffmpeg direkt von der Kamera. Ohne camera-monitor gibt es keine Ereignisse.

**Medien liegen ausserhalb des DocumentRoots** (`backend/data/camera-snapshots/` und `backend/data/camera-clips/`) und sind ausschliesslich über `media.php` erreichbar.

---

## Kameras einrichten

### Automatische Erkennung (empfohlen)

Unter **Videoüberwachung → Einstellungen** auf **"Netzwerk scannen"** klicken.

Das ERP sendet einen ONVIF WS-Discovery Multicast-Probe ins lokale Netzwerk. Alle ONVIF-kompatiblen IP-Kameras antworten und werden automatisch angelegt. Zugangsdaten werden anhand des Herstellers durchprobiert (Hikvision `admin/12345`, Dahua `admin/admin`, Axis `root/pass`, Reolink, Uniview, Tapo, Bosch usw.).

Gefundene Kameras werden sofort gespeichert, in go2rtc registriert und erscheinen in der Live-Ansicht. Ein erneuter Scan legt keine Duplikate an — bereits bekannte Kameras werden nur aktualisiert (deaktivierte wieder aktiviert, fehlende Stream-URL nachgetragen).

**Voraussetzungen:**

- Kamera unterstützt **ONVIF** (nahezu alle modernen IP-Kameras)
- ERP-Server und Kameras im **gleichen Subnetz** (Multicast wird nicht geroutet)
- Port 3702/UDP nicht durch Firewall geblockt

### Manuelle Einrichtung

Unter **Einstellungen → Kameras** auf **"Kamera hinzufügen"** klicken.

**Reiter "Kamera":**

| Feld | Beschreibung | Beispiel |
|------|-------------|---------|
| **Anzeigename** | Beliebiger Name | Lager Eingang |
| **Kamera-Schlüssel** | Eindeutiger Bezeichner ohne Leerzeichen — wird als Stream-Name in go2rtc verwendet. Bleibt das Feld leer, wird er aus dem Anzeigenamen erzeugt. | `lager_eingang` |
| **Stream-URL** | RTSP-URL der Kamera | `rtsp://admin:admin@192.168.1.100:554/stream1` |
| **Standort** | Optionale Beschreibung | Halle 1 Nord |
| **Reihenfolge** | Sortierung in der Übersicht | 0 |

**Reiter "Erkennung":** pro Kamera einstellbar

| Feld | Bedeutung | Standard |
|---|---|---|
| Bewegungsschwelle | Anteil geänderter Pixel, ab dem Bewegung gilt. Kleiner = empfindlicher. | 1,5 % |
| Mindest-Erkennungsgenauigkeit | Unterhalb dieses Wertes wird ein Objekt verworfen. | 0,45 |
| Analyse-Framerate | Analysierte Bilder pro Sekunde. Mehr = mehr CPU-Last. | 2 |
| Videoaufnahmen erstellen | Clip zu jedem Ereignis aufzeichnen | an |
| Vor-Aufnahme | Sekunden vor dem Ereignis (Ringpuffer) | 3 |
| Nach-Aufnahme | Sekunden nach dem Ereignis | 5 |

Beim Speichern trägt das ERP den Stream automatisch in go2rtc ein — sowohl in `go2rtc.yaml` als auch per REST-API im laufenden Dienst. Beim Löschen wird er wieder entfernt. **Manuelles Bearbeiten der go2rtc-Konfiguration ist nicht nötig.**

---

## Dienste installieren

Beides läuft über **Videoüberwachung → Einstellungen** — jeweils ein Klick, kein Terminal nötig, solange die sudo-Regeln installiert sind (siehe unten).

### 1. Live-Stream-Dienst (go2rtc)

**"go2rtc installieren"** klicken. Das ERP

1. erkennt die Architektur (amd64 / arm64 / arm),
2. lädt die passende Binary nach `backend/services/go2rtc/go2rtc`,
3. legt `go2rtc.yaml` an, falls noch keine vorhanden ist (API auf Port 1984, leere Stream-Liste),
4. installiert und startet `go2rtc.service`,
5. speichert `http://localhost:1984` als go2rtc-URL in `defaults_oserp`.

Scheitert Schritt 4 mangels sudo-Rechten, zeigt die Oberfläche unter **"systemd-Befehle anzeigen"** die fertigen Befehle zum Kopieren:

```bash
sudo cp backend/services/go2rtc/go2rtc.service /etc/systemd/system/go2rtc.service
sudo systemctl daemon-reload
sudo systemctl enable --now go2rtc
```

Prüfen lässt sich das mit **"Verbindung testen"** — die Anzeige nennt Version und Anzahl der synchronisierten Streams. Die go2rtc-Weboberfläche ist unter `http://SERVER:1984` erreichbar, ein einzelner Stream unter `http://SERVER:1984/stream.html?src=KAMERA_SCHLUESSEL`.

### 2. Erkennungs-Dienst (camera-monitor)

Der Dienst braucht eine Python-Umgebung. Die wird einmalig im Terminal angelegt — die Installationsknöpfe im Abschnitt **Objekterkennung (KI-Hardware)** erzeugen zwar ein venv, installieren aber nur die optionalen Beschleuniger-Pakete, nicht die Grundausstattung:

```bash
cd backend/services/camera-monitor
python3 -m venv venv
./venv/bin/pip install -r requirements.txt
```

Enthalten sind OpenCV, NumPy, psycopg2, ultralytics (YOLO) sowie `wsdiscovery` und `onvif-zeep` — letztere beide werden auch für **"Netzwerk scannen"** gebraucht.

Danach im Abschnitt **Erkennungs-Dienst** auf **"Dienst einrichten & starten"** klicken. Das ERP generiert die Service-Datei (Benutzer = Eigentümer des venv), installiert und startet sie. Fallback ohne sudo:

```bash
sudo cp backend/services/camera-monitor/camera-monitor.service /etc/systemd/system/
sudo systemctl daemon-reload
sudo systemctl enable --now camera-monitor
```

Der Dienst holt seine Zugangsdaten aus `backend/config/settings.ini`, ermittelt darüber alle Mandanten-Datenbanken und arbeitet für jeden Mandanten mit aktiviertem NVR-Feature.

Alle 60 Sekunden gleicht der Dienst den Ist-Zustand mit der Datenbank ab: neue Kameras bekommen einen Worker, gelöschte oder deaktivierte verlieren ihn, geänderte Einstellungen, Zonen und Regeln lassen den betroffenen Worker neu starten. Änderungen in der Oberfläche greifen also von selbst — ein Neustart des Dienstes ist nur nach einem Update des Programmcodes nötig.

Die letzten Protokolleinträge stehen direkt in der Oberfläche, ausserdem per `journalctl -u camera-monitor -f`.

### 3. sudo-Regeln (einmalig als root)

Damit die Dienste über die Oberfläche gestartet, gestoppt und neu gestartet werden können:

```bash
cp backend/services/oserp-camera-sudoers /etc/sudoers.d/oserp-camera
chmod 440 /etc/sudoers.d/oserp-camera
visudo -c -f /etc/sudoers.d/oserp-camera
```

Die Datei erlaubt `www-data` ausschliesslich `systemctl start|stop|restart` für `go2rtc.service`, `camera-monitor.service` und `anpr.service`.

### Modul ein-/ausschalten

Unter **Einstellungen → Funktionen** schaltet **Videoüberwachung** das Modul für den angemeldeten Mandanten ein oder aus.

`go2rtc` und `camera-monitor` laufen je einmal für **alle** Mandanten. Beim Ausschalten werden sie deshalb nur dann gestoppt, wenn kein anderer Mandant die Videoüberwachung noch nutzt — andernfalls laufen sie weiter, und nur die Kameras des abgeschalteten Mandanten fallen binnen einer Minute aus der Verarbeitung. Zu prüfen ist das auch bei Test- und Altmandanten: steht dort `feature_nvr` noch auf ein, bleiben die Dienste aktiv.

---

## Hardware-Beschleunigung

### Übersicht

| Hardware | Geschwindigkeit | Kosten | Empfehlung |
|----------|----------------|--------|-----------|
| CPU (YOLOv8n) | ~10 Bilder/s | — | Bis 2 Kameras |
| Intel iGPU (OpenVINO) | ~40 Bilder/s | kostenlos | Ab 3 Kameras mit Intel-CPU |
| Google Coral USB | ~100 Bilder/s | ~35 € | Ab 6 Kameras oder für minimale CPU-Last |

Unter **Einstellungen → Objekterkennung (KI-Hardware)** erkennt das ERP CPU, RAM, GPU, angestecktes Coral und installierte Python-Pakete und zeigt an, welches Backend gerade aktiv ist. Der camera-monitor wählt beim Start automatisch das schnellste verfügbare: Coral → OpenVINO → CPU.

Installierbar per Klick sind nur die vier freigegebenen Pakete `openvino`, `pycoral`, `tflite-runtime` und `ultralytics`. Nach jeder Installation den Erkennungs-Dienst neu starten.

### Intel iGPU (OpenVINO)

**Voraussetzung:** Intel-CPU ab 6. Generation (Skylake+). Prüfen: `lspci | grep VGA`.

In der Oberfläche neben OpenVINO auf **"Installieren"** klicken, oder manuell:

```bash
cd backend/services/camera-monitor
./venv/bin/pip install openvino
```

Das YOLO-Modell wird beim ersten Start automatisch ins OpenVINO-Format exportiert (`yolov8n_openvino_model/`) — der erste Start dauert dadurch etwas länger.

### Google Coral USB

**Hardware:** Google Coral USB Accelerator (~35 €).

Systemtreiber einmalig installieren:

```bash
echo "deb https://packages.cloud.google.com/apt coral-edgetpu-stable main" \
  | sudo tee /etc/apt/sources.list.d/coral-edgetpu.list
curl https://packages.cloud.google.com/apt/doc/apt-key.gpg | sudo apt-key add -
sudo apt update
sudo apt install libedgetpu1-std

sudo usermod -aG plugdev $USER   # danach neu einloggen oder: newgrp plugdev
```

Anschliessend im venv:

```bash
cd backend/services/camera-monitor
./venv/bin/pip install pycoral tflite-runtime
```

Das ERP erkennt den Stick per USB-ID auch ohne installiertes `pycoral` und weist in der Oberfläche darauf hin, was noch fehlt (`libedgetpu` oder `pycoral`). Das Coral-Modell wird beim ersten Start automatisch heruntergeladen.

---

## Zonen

Zonen begrenzen die Überwachung auf Bildbereiche — etwa nur den Hof statt der ganzen Strasse dahinter. Sobald für eine Kamera mindestens eine Zone gezeichnet ist, erzeugen nur noch Objekte innerhalb einer Zone Ereignisse und Aufnahmen; Kameras ohne Zonen überwachen das ganze Bild. Regeln lassen sich zusätzlich auf einzelne Zonen einschränken.

Unter **Einstellungen → Kameras → Zonen konfigurieren** öffnet sich der Zoneneditor mit dem Live-Bild der Kamera:

- Zone anlegen und in der Liste auswählen
- Klick ins Bild setzt einen Polygonpunkt
- Doppelklick schliesst das Polygon ab
- Rechtsklick entfernt den letzten Punkt

Die Polygone werden als Koordinaten in `camera_zone.coordinates` gespeichert; der camera-monitor prüft für jedes erkannte Objekt, in welchen Zonen sein Fusspunkt (Mitte der Unterkante) liegt, und schreibt sie ins Ereignis. Eine Konfiguration ausserhalb des ERP gibt es nicht.

---

## Aufzeichnungen ansehen

Unter **Videoüberwachung → Aufzeichnungen** lassen sich die gespeicherten Videos eines Zeitraums durchsehen — etwa der 16.11. von 8:00 bis 14:00 Uhr.

- **Datum**, **Von** und **Bis** wählen, optional auf eine Kamera oder einen Objekttyp einschränken, dann **Anzeigen**. Die Pfeile im Datumsfeld blättern tageweise.
- Die **Zeitleiste** zeigt je Kamera eine Spur; jeder Balken ist eine Aufzeichnung. Ein Klick in eine Spur springt zu dieser Uhrzeit — abgespielt wird die Aufzeichnung, die dort läuft oder als nächste beginnt. Die rote Marke zeigt die aktuelle Position.
- Die Aufzeichnungen laufen **nacheinander durch**, über alle Kameras in zeitlicher Reihenfolge. Der Knopf vor dem Kameranamen beschränkt die Wiedergabe auf diese eine Kamera.
- Unter dem Bild: vorherige/nächste Aufzeichnung, Tempo (1× bis 8×), Durchlauf ein/aus und Herunterladen der laufenden Aufzeichnung.

Aufgezeichnet wird nur, wenn eine Kamera ein Objekt erkennt — Lücken in der Zeitleiste sind Zeiten ohne Erkennung, keine Störung. Mehrere gleichzeitig erkannte Objekte derselben Kamera (Person und Auto in einer Szene) erscheinen als eine Aufzeichnung. Wie weit die Aufzeichnungen zurückreichen, bestimmt die Aufbewahrungsfrist (siehe *Festplatte läuft voll*).

---

## Regeln und Benachrichtigungen

Unter **Videoüberwachung → Regeln** werden Aktionen konfiguriert, die bei Ereignissen ausgelöst werden:

| Aktion | Beschreibung |
|--------|-------------|
| Browser-Benachrichtigung | Echtzeit-Push über SSE (erfordert offenes Tab) |
| WhatsApp | Nachricht an eine Mobilnummer (erfordert WhatsApp-Business-API) |
| E-Mail | Platzhalter, in Kürze verfügbar |
| Nur Protokoll | Ereignis wird gespeichert, keine aktive Benachrichtigung |
| Tor/Schaltgerät schalten | Löst einen Impuls an einem Schaltgerät aus (z. B. Shelly am Rolltorantrieb), siehe „Tor per Lichthupe öffnen“ |

**Einstellbare Filter pro Regel:**

- Kamera (alle oder eine bestimmte)
- Zone (nur Ereignisse in einer bestimmten Zone)
- Objekttypen (Person, Auto, Motorrad, Fahrrad, Bus, LKW, Hund, Katze, Vogel, Pferd) und das Ereignis „Lichthupe (2×)“
- Zeitfenster (z.B. nur nachts 22:00–06:00) oder die Arbeitszeit der Firma ohne Feiertage
- Wochentage
- Mindest-Erkennungsgenauigkeit (0–100 %)
- Cooldown (Mindestabstand zwischen zwei Auslösungen in Sekunden)

---

## Tor per Lichthupe öffnen

Ein Fahrzeug, das auf den Hof fährt oder vor einem Rolltor steht und zweimal kurz hintereinander aufblendet, öffnet das Tor. Der Erkennungs-Dienst erkennt die doppelte Lichthupe im Bild der Torkamera, legt ein Ereignis mit dem Objekt „Lichthupe (2×)“ an und wertet die normalen Regeln aus. Eine Regel mit der Aktion „Tor/Schaltgerät schalten“ löst dann den Impuls am hinterlegten Gerät aus. Die Lichthupe wird nur auf Kameras gemessen, für die mindestens eine aktive Regel mit diesem Auslöser besteht.

Zuerst wird unter **Videoüberwachung → Einstellungen → Schaltgeräte** je Tor ein Gerät angelegt. Gebraucht werden ein Name (z. B. „Tor A“), die Art (Shelly ab Generation 2 oder Generation 1), die Adresse des Geräts im Netz, der Kanal (bei einem einkanaligen Shelly 0) und die Impulsdauer. Die Impulsdauer ist die Zeit, nach der der Ausgang von selbst wieder abfällt; für einen Torantrieb mit Tastereingang genügen 300 Millisekunden. Mit „Jetzt schalten“ lässt sich das Gerät nach einer Sicherheitsabfrage von Hand prüfen. Das bewegt das echte Tor, deshalb vorher sicherstellen, dass der Bereich frei ist.

Danach wird im Zonen-Editor der Kamera vor jedem Tor eine Zone gezeichnet, in der das wartende Fahrzeug steht. Die Zone entscheidet, welches Tor sich öffnet: Steht das Fahrzeug in der Zone von Tor A, öffnet nur Tor A.

Zuletzt wird unter **Regeln** je Tor eine Regel angelegt. Als erkanntes Objekt gilt „Lichthupe (2×)“ (bei dieser Aktion fest vorgegeben, das Backend lehnt andere Objekte ab und der Dienst schaltet nie auf ein anderes Ereignis), als Zone die Zone vor dem Tor, als Aktion „Tor/Schaltgerät schalten“ und als Schaltgerät das passende Tor. Eine Mindest-Genauigkeit gibt es für die Lichthupe nicht, der Regler verschwindet, sobald nur dieses Objekt gewählt ist. Beim Wechsel auf diese Aktion setzt die Oberfläche den Standard-Cooldown von 300 auf 60 Sekunden.

| Hinweis | Erklärung |
|---------|-----------|
| Ein Impuls wirkt wie der Taster am Tor | Ist das Tor offen, schließt die Lichthupe es wieder. Ein zweiter Impuls, während das Tor fährt, hält es an. |
| Mindestabstand | Der Cooldown der Regel (empfohlen 60 Sekunden oder mehr) verhindert einen zweiten Impuls kurz nach dem ersten. Zusätzlich schaltet eine Regel dasselbe Gerät innerhalb von 10 Sekunden nach einem Schaltvorgang nicht erneut, auch nicht nach einem manuellen Schalten. Das gilt auch, wenn das Gerät nicht rechtzeitig geantwortet hat, denn der Impuls kann trotzdem angekommen sein. Der Knopf „Jetzt schalten“ sperrt nach einem Schaltvorgang 3 Sekunden gegen Doppelklicks. Scheitert das Schalten oder wird es verweigert, wird der Cooldown der Regel zurückgenommen. |
| Nachvollziehbarkeit | Jede Auslösung steht mit Standbild und Video unter **Ereignisse** und im **Schaltprotokoll** (aufklappbar unter den Schaltgeräten), auch fehlgeschlagene Versuche mit der Meldung des Geräts. |
| Richtig blenden | Zweimal zügig hintereinander aufblenden, wie ein Doppelklick: jedes Aufblenden und die Pause dazwischen deutlich, alles zusammen in etwa einer halben Sekunde. Wer langsamer blendet (länger als 0,7 Sekunden für beide Lichthupen), wird wie ein Blinker behandelt und öffnet nichts. Das Fahrzeug muss für die Kamera von vorn sichtbar sein, beide Scheinwerfer im Bild. |
| Warum zweimal | Eine einzelne Lichthupe wäre bequemer, ist im Kamerabild aber nicht von alltäglichen Helligkeitssprüngen zu unterscheiden. Ein Versuch mit denselben Schwellen (Muster Tal-Spitze-Tal statt Tal-Spitze-Tal-Spitze-Tal) löste in den 3.500 Vergleichsaufnahmen je nach Strenge in 120 bis 153 Aufnahmen aus, an jedem der 27 Tage, die doppelte Lichthupe in keiner. Gesichtete Beispiele: Schneeflocken vor der Linse, das angehende Hoflicht, das Nachregeln der Kamera in der Dämmerung, Sonnenreflexe auf Fahrzeugen. |
| Zeitfenster der Regel | Die Regel sollte auf die Zeiten begrenzt werden, in denen das Tor per Lichthupe aufgehen darf. Außerhalb dieser Zeiten schaltet sie nicht, auch nicht bei einer Fehlauslösung. Zwei Wege: der Schalter „Arbeitszeit der Firma statt eigener Uhrzeiten“ oder eigene Uhrzeiten von und bis (das Zeitfenster gilt nur, wenn beide eingetragen sind). Die Wochentage gelten in beiden Fällen. |
| Arbeitszeit der Firma | Mit dem Schalter gilt die Regel an den gewählten Wochentagen zwischen Arbeitsbeginn und Arbeitsende aus der Konfiguration (`lxcars_arbeitsbeginn`, `lxcars_arbeitsende`, ohne Eintrag 08:00 bis 17:00 Uhr) und nicht an Feiertagen. Eine geänderte Arbeitszeit wirkt sofort, die Regel muss nicht neu gespeichert werden. Neue Schaltregeln haben den Schalter von Anfang an. |
| Feiertage | Es gelten die Feiertage der Firma, gepflegt in der Konfiguration unter „Feiertage“ (Bundesland, eigene Tage, Heiligabend und Silvester nach Wahl). Dieselben Tage nutzt die Rufweiterleitung der Telefonanlage. |
| Testbetrieb | Zum Ausprobieren außerhalb der Arbeitszeit oder an einem Feiertag: In der gespeicherten Schaltregel unter „Zeitraum“ den Testbetrieb für 2 Stunden, bis Mitternacht oder 7 Tage einschalten. Bis dahin gilt die Regel immer; Wochentage, Uhrzeiten, Arbeitszeit und Feiertage zählen nicht, der Cooldown schon. Der Testbetrieb wirkt sofort, endet von selbst und steht als gelbe Marke auf der Regelkarte. |
| Warum ging das Tor nicht auf? | Erkennt der Dienst eine Lichthupe, während die Regel nicht gilt, steht das im Schaltprotokoll, etwa „Nicht geschaltet: Feiertag (1. Weihnachtstag)“ oder „Nicht geschaltet: außerhalb der Arbeitszeit (08:00 bis 17:00 Uhr)“. Auf der Regelkarte steht außerdem, ob die Regel in diesem Augenblick gilt. Fehlt auch dieser Eintrag, wurde die Lichthupe nicht erkannt. |
| Testsysteme | Auf Test-Kopien mit abgeschalteten Hintergrunddiensten schaltet keine Regel von selbst; nur „Jetzt schalten“ funktioniert dort. |

### So wird die Lichthupe erkannt

Der Dienst zählt in jedem Bild der Kamera die überstrahlten Pixel (Grauwert ab 245) in einem Raster aus 16×16-Pixel-Zellen und prüft fünf Dinge. Erstens muss die helle Fläche im Bild zweimal kurz hintereinander anwachsen und dazwischen wieder zurückfallen, gemessen gegen den stetigen Anstieg, den ein näherkommendes Auto ohnehin erzeugt. Zweitens müssen zwei Lichtflecken nebeneinander, also der linke und der rechte Scheinwerfer, beide dieses Muster zeigen. Drittens darf dasselbe Paar in der guten Sekunde davor nicht schon geflackert haben: LED-Scheinwerfer, die im Kamerabild flimmern, und offenes Feuer pulsieren dauernd, eine Lichthupe genau zweimal. Viertens müssen es echte Scheinwerfer sein: Jeder der beiden Flecken ist in beiden Lichthupen groß genug, geht dazwischen nicht aus, wenn er davor und danach leuchtet, und beide stehen in der ersten Lichthupe im selben Abstand zueinander wie in der zweiten. Fünftens das Tempo: Vom Beginn der ersten bis zum Ende der zweiten Lichthupe vergehen höchstens 0,7 Sekunden. Blinker und Warnblinker dürfen höchstens 120-mal je Minute aufleuchten und brauchen für zweimal Aufleuchten deshalb mindestens 0,75 Sekunden, üblich ist rund eine Sekunde. Danach sucht die Objekterkennung an der Stelle der Scheinwerfer ein Fahrzeug; ohne Fahrzeug gibt es kein Ereignis. Die Zone ergibt sich wie bei allen Erkennungen aus dem Fußpunkt des Fahrzeugs.

Das Verfahren steht in `backend/services/camera-monitor/flash_detector.py`, die Schwellen sind dort als Konstanten mit Erklärung hinterlegt. Abgestimmt wurde es an einer echten Lichthupe vor der Torkamera (Tag, Tagfahrlicht an, Auto rollt auf die Kamera zu) und an 3.500 Aufnahmen derselben Kamera ohne Lichthupe (Tag, Dämmerung, Nacht, Regen, Schnee, Feuertonne), bei denen es kein einziges Mal auslöst.

Danach lief es über das ganze Archiv der Torkamera: 29.397 Aufnahmen aus 27 Tagen, zusammen 143 Stunden. Mit den ersten drei Prüfungen allein gab es dort neben der echten Lichthupe 19 falsche Szenen: zehnmal Schneeflocken dicht vor der Linse, die nachts hell aufblitzen, zweimal Blinker oder Warnblinker, siebenmal fahrende Autos mit Licht oder Glanzlichtern auf Lack und Scheiben und helle Flächen, die an der Schwelle zur Überstrahlung flackern. Sieben dieser Szenen hätten ein Fahrzeug an der Stelle gehabt und damit geschaltet. Die vierte und fünfte Prüfung sind daraus entstanden; mit ihnen löst im ganzen Archiv nur noch die echte Lichthupe aus (die 19 Szenen stehen in 20 Aufnahmen, eine ist doppelt aufgenommen). Weil diese beiden Prüfungen an denselben Aufnahmen entwickelt wurden, ist das Ergebnis geschönt: Bei absichtlich gelockerten Schwellen halten sie etwa zwei Drittel der Beinahe-Treffer auf, nicht alle. Mit einzelnen Fehlauslösungen ist also weiterhin zu rechnen, deshalb das Zeitfenster in der Regel.

| Grenze | Erklärung |
|--------|-----------|
| Sehr hastiges Blenden | Die Kamera wird mit 10 Bildern je Sekunde ausgewertet. Liegt zwischen den beiden Lichthupen weniger als etwa eine Zehntelsekunde, verschmelzen sie zu einer. Bei so schnellem Blenden entscheidet der Zufall, ob ein Bild genau in die Pause fällt; dann einfach noch einmal etwas ruhiger blenden. |
| Langsames Blenden | Dauern beide Lichthupen zusammen länger als 0,7 Sekunden, wird nichts erkannt, weil das im Bild nicht von einem Blinker zu unterscheiden ist. |
| Entfernung | Jeder Scheinwerfer muss im Bild mindestens 120 Pixel überstrahlen, das ist etwa ein Viertel dessen, was die Scheinwerfer bei der echten Lichthupe in der Hofeinfahrt hatten. Sehr weit entfernte Fahrzeuge lösen nicht aus. |
| Beide Scheinwerfer sichtbar | Ist ein Scheinwerfer verdeckt oder defekt, wird nichts erkannt. Motorräder mit nur einem Scheinwerfer lösen nicht aus. |
| Flimmernde LED-Scheinwerfer | Flimmert das Abblendlicht eines Fahrzeugs im Kamerabild dauernd, wird auch dessen Lichthupe verworfen. |
| Licht aus oder an | Gebaut ist es für beides: Lichthupe aus ausgeschaltetem Licht und Aufblenden bei eingeschaltetem Abblend- oder Tagfahrlicht. An einer echten Aufnahme geprüft ist bisher nur das Aufblenden bei eingeschaltetem Tagfahrlicht am Tag. |
| Blinken beim Aufschließen | Manche Fahrzeuge blinken beim Aufschließen zweimal sehr schnell. Steht ein solches Fahrzeug bei Dunkelheit von vorn sichtbar in einer Tor-Zone und blinkt schneller als ein normaler Blinker, kann das wie eine Lichthupe wirken. Das normale Blinktempo wird verworfen. |

Mit `flash_replay.py` lässt sich das Verfahren ohne Dienst und ohne Datenbank gegen gespeicherte Aufnahmen prüfen, etwa nach einer Änderung der Schwellen oder wenn eine Lichthupe nicht erkannt wurde:

```bash
cd backend/services/camera-monitor
venv/bin/python flash_replay.py /pfad/zur/aufnahme.mp4          # eine Aufnahme
venv/bin/python flash_replay.py /pfad/zum/ordner --jobs 4       # ein ganzer Ordner
```

---

## Lichtautomatik und Alarmzeit

Erkennt eine Kamera eine Person, geht das Licht des Raums an und nach der Leuchtdauer von selbst wieder aus. Solange die Person zu sehen ist, wird die Leuchtdauer immer wieder neu gestartet; das Licht geht also die eingestellte Zeit nach der letzten Erkennung aus. In der Alarmzeit geht statt des einen Raums das komplette Licht an, auch dann, wenn die Person draußen in einem Alarmbereich steht. Außerhalb der Alarmzeit schalten Außenkameras kein Licht.

Eingeschaltet wird die Lichtautomatik in der Firmenkonfiguration unter **Module und Funktionen → Kamera & Überwachung**. Dort stehen auch die Leuchtdauer (`camera_light_minutes`, Vorgabe 15 Minuten) und die Alarmzeit (`camera_alarm_from`, `camera_alarm_to`, Vorgabe 21:00 bis 05:00 Uhr). Die Alarmzeit gilt jeden Tag; zwei gleiche Uhrzeiten bedeuten, dass es keine Alarmzeit gibt. Geänderte Werte gelten sofort, nur das Ein- und Ausschalten der Automatik und eine geänderte Leuchtdauer verbinden die beteiligten Kameras einmal neu.

Die Lichter werden unter **Videoüberwachung → Einstellungen → Schaltgeräte** angelegt, mit der Art „Licht“ statt „Tor (Impuls)“. Zu jedem Licht gehören die Kameras, die seinen Raum sehen. Ein Licht ohne Kamera geht nur in der Alarmzeit mit dem kompletten Licht an. Ein Shelly mit mehreren Ausgängen wird je Ausgang als eigenes Gerät angelegt. Lichter erscheinen nicht in der Geräteauswahl der Regeln, und die Lichtautomatik schaltet nie ein Gerät der Art „Tor (Impuls)“.

Alarmbereiche werden im Zonen-Editor der Außenkamera gezeichnet: Zone anlegen, Fläche zeichnen und mit dem Alarm-Symbol in der Zonenliste als Alarmbereich kennzeichnen. Maßgeblich ist wie bei allen Zonen der Fußpunkt der Person. Ein Alarmbereich grenzt die Überwachung nicht ein: Die Kamera meldet und speichert weiterhin alles, was ihre Überwachungszonen vorgeben, oder das ganze Bild, wenn sie keine hat.

Die Karte **Licht und Alarmzeit** über den Schaltgeräten zeigt die Alarmzeit und ob sie gerade gilt, die Leuchtdauer, alle Lichter mit ihren Kameras und die Alarmbereiche. Mit „Alarmzeit 30 Minuten testen“ verhält sich das Licht eine halbe Stunde lang wie in der Alarmzeit, damit sich die Alarmbereiche am Tag prüfen lassen.

| Hinweis | Erklärung |
|---------|-----------|
| Das Gerät schaltet selbst aus | Jede Meldung schickt dem Shelly „ein, und nach der Leuchtdauer wieder aus“. Fällt der Server danach aus, geht das Licht trotzdem aus. |
| Licht von Hand | Der Wandschalter und die App des Geräts funktionieren weiter. Ein von Hand eingeschaltetes Licht bekommt mit der nächsten erkannten Person die Zeitschaltung und geht danach aus. |
| Nur wer sich bewegt | Die Erkennung hält auch Gegenstände für Personen, in der Werkstatt etwa einen Motorkran. Licht schaltet deshalb nur eine Person, in deren Rahmen sich das Bild ändert (mindestens 12 % der Bildpunkte). Ein Gegenstand bleibt dunkel, auch wenn sich daneben etwas bewegt. |
| Lichtwechsel | Geht das Licht an oder aus oder schaltet die Kamera zwischen Tag- und Nachtbild um, ändert sich fast das ganze Bild. Das zählt nicht als Bewegung, und in den zehn Sekunden danach schaltet die Kamera kein Licht. Ohne diese Pause schaltete das Ausgehen des Lichts das Licht sofort wieder ein. |
| Stilles Sitzen | Erkannt wird nur bei Bewegung im Bild. Solange das Licht eines Raums brennt, sieht der Dienst deshalb jede Minute auch ohne Bewegung nach, ob noch jemand da ist. Dabei zählt nur, wer sich vorher bewegt hat und am selben Platz geblieben ist. Das gilt höchstens eine Stunde nach der letzten Person mit Bewegung und nicht in der Alarmzeit. |
| Vergessenes Licht | Zu Beginn der Alarmzeit schaltet der Dienst alle Lichter aus, die ohne Zeitschaltung brennen, also von Hand eingeschaltet und vergessen wurden. Lichter, die die Automatik gerade hält, gehen mit ihrer Zeitschaltung aus. |
| Schaltprotokoll | Im Schaltprotokoll steht jedes Einschalten mit Kamera und Grund („Alarmzeit: Person an Kamera …, komplettes Licht für 15 Minuten“), das Aufräumen zu Beginn der Alarmzeit und jeder Fehler. Verlängerungen stehen nicht dort. |
| Gerät nicht erreichbar | Der Fehler steht im Schaltprotokoll, derselbe Fehler höchstens alle 15 Minuten. Die anderen Lichter schalten trotzdem. |
| Testsysteme | Auf Test-Kopien mit abgeschalteten Hintergrunddiensten schaltet die Lichtautomatik nichts. |

Technisch: Der Erkennungs-Dienst meldet eine Person höchstens alle 30 Sekunden je Kamera an `backend/cli/camera-light.php`. Welche Lichter angehen, entscheidet die Datenbankfunktion `camera_light_claim(kamera, alarmbereiche, nachsehen)`; sie vermerkt in `camera_device.light_until`, bis wann die Automatik das Licht hält. Geschaltet und protokolliert wird in `backend/api/camera/light.php`. Die Zuordnung Licht zu Kamera steht in `camera_light_camera`, die Verwendung einer Zone in `camera_zone.purpose` (`detect` oder `alarm`).

---

## Fehlerbehebung

### Kameras werden nicht gefunden (WS-Discovery)

```bash
# ONVIF Multicast direkt testen
backend/services/camera-monitor/venv/bin/python \
  backend/services/camera-monitor/discover_cameras.py

# Firewall prüfen
sudo iptables -L | grep 3702
```

### Stream bleibt schwarz

```bash
# RTSP-URL direkt testen
ffmpeg -rtsp_transport tcp -i "rtsp://user:pass@ip:554/stream1" \
  -frames:v 1 /tmp/test.jpg && echo OK

# Läuft go2rtc und kennt es die Kamera?
systemctl status go2rtc
curl -s http://localhost:1984/api/streams | head
```

Kennt go2rtc den Stream nicht, genügt einmal Speichern der Kamera im ERP — dabei wird er neu registriert.

### Keine Ereignisse

```bash
systemctl status camera-monitor
journalctl -u camera-monitor -n 50 --no-pager
```

Häufige Ursachen: Videoüberwachung unter **Einstellungen → Funktionen** nicht aktiviert, Kamera auf inaktiv gesetzt, Bewegungsschwelle zu hoch oder Mindest-Genauigkeit zu streng eingestellt.

### Snapshots und Clips fehlen

```bash
ls -la backend/data/camera-snapshots/
ls -la backend/data/camera-clips/
```

Beide Verzeichnisse legt der camera-monitor selbst an — sie müssen dem Service-Benutzer gehören. Ausgeliefert werden die Dateien nur über `media.php` mit gültiger Session.

### Festplatte läuft voll

Snapshots und Clips liegen in `backend/data/camera-snapshots/` und `backend/data/camera-clips/`. Bei mehreren Kameras mit viel Bewegung kommen schnell 20–30 GB pro Tag zusammen.

Die Aufbewahrungsfrist steht unter **Videoüberwachung → Einstellungen → Aufbewahrung** (Tage, Standard 30, `0` = nie löschen) und wird je Mandant in `defaults_oserp` unter `camera_retention_days` gespeichert. Der camera-monitor räumt stündlich auf:

- Ereignisse, die älter als die Frist sind, verlieren Snapshot und Clip; der Eintrag selbst bleibt als Protokoll stehen.
- Dateien ohne zugehöriges Ereignis werden gelöscht, sobald sie älter als die längste Frist aller Mandanten sind. Hat ein Mandant `0` eingestellt oder ist seine Datenbank nicht erreichbar, entfällt dieser Schritt.

Eine geänderte Frist greift beim nächsten Lauf, spätestens nach einer Stunde; ein Neustart des Dienstes löst den Lauf sofort aus.

---

## Umstieg von Frigate

Frühere Versionen banden Frigate als NVR über einen Webhook ein. Das ist entfallen: `webhook.php` gibt es nicht mehr, Erkennung und Aufzeichnung übernimmt der camera-monitor.

Die Datenbankspalten wurden dabei umbenannt — `frigate_name` → `cam_key`, `frigate_zone` → `zone_key`, `frigate_event_id` → `event_id`. Bestehende Installationen ziehen die Werte beim nächsten Schema-Update (**Entwickler-Tools → Schema-Update**) automatisch um; die alten Spalten werden entfernt.

Ein laufender Frigate-Container kann danach abgeschaltet werden. Die Kameras selbst müssen nicht neu angelegt werden — nur die Stream-URLs sollten auf die RTSP-Adresse der Kamera zeigen, nicht mehr auf Frigate.
