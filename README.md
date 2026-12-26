# OSERP (OpensourceERP)

**Das moderne Web-ERP** — gebaut mit dem Ziel, ERP endlich so bedienbar zu machen, wie man es von modernen Webanwendungen erwartet. Läuft eigenständig (Setup-Assistent legt Auth-Datenbank, Administrator und Firmen an — siehe `docs/features/benutzerverwaltung.md`) und bleibt 100% kompatibel mit bestehenden kivitendo-Datenbanken.

**Konzept: UX First**

[Live-Demo](https://demo.opensourceerp.dev/) · [GitHub](https://github.com/Ciatronical/opensource-erp) · [Download (Windows-Installer, DEB-Paket)](https://github.com/Ciatronical/opensource-erp/releases)

### Tech-Stack

| Bereich | Technologie |
|---|---|
| Frontend | Vue 3, Vuetify 3, Vite 7, Pinia, Vue Router 4 |
| Backend | PHP 8, PostgreSQL 16 |
| Echtzeit | Node.js 26 SSE-Server |
| Kalender | FullCalendar v6 |
| Editor | Tiptap (Rich Text) |
| Charts | Chart.js |
| Dateimanager | VueFinder |
| Drag & Drop | Vuedraggable |
| Telefon | libphonenumber-js |
| Deployment | Lokal (Apache) oder Docker · Let's Encrypt SSL |

---

## Features

### Kunden- & Lieferantenverwaltung (CRM)

- Vollständige Stammdatenverwaltung mit beliebig vielen Kontakten, Rollen und Abteilungen
- Mehrere Rechnungs- und Lieferadressen pro Kunde/Lieferant
- Bankdaten, Zahlungsbedingungen, Kreditlimits
- Umsatzstatistiken mit Diagrammen (Jahresvergleich, Trendanalyse)
- Dublettenprüfung beim Anlegen neuer Kunden
- USt-IdNr.-Validierung über VIES
- PLZ-Lookup für automatische Ortsermittlung
- Integrierter Dateimanager für Kundendokumente
- Kundenspezifische Preisregeln und Preisgruppen

### CRM-Dashboard

Eine kompakte Übersichtsseite pro Kunde: Kontaktdaten, letzte Vorgänge, Umsatzhistorie, verknüpfte Dokumente — alles auf einen Blick.

### Faktura (Belege)

Alle Belegarten in einer einheitlichen, modernen Oberfläche:

- Angebote → Aufträge → Rechnungen → Lieferscheine — mit Konvertierung zwischen den Belegarten
- Gutschriften, Einkaufsanfragen, Bestellungen, Reklamationen
- Live-Suche nach Kunden und Artikeln während der Eingabe
- Automatische Positionsnummerierung und Steuerberechnung
- Steuerzonen-Unterstützung
- Entwürfe speichern und später weiterbearbeiten
- PDF-Vorschau und -Export
- Direkter Versand per E-Mail oder WhatsApp
- Druckerauswahl mit Template-System
- Beleghistorie und Statusverwaltung (offen/geschlossen)
- Kompakt- und Vollansicht umschaltbar

### Lager

- Bestandsführung auf Lager-, Lagerplatz- und Chargenebene (kivitendo-kompatibel)
- Ein Buchungsdialog für Einlagern, Auslagern und Umlagern — keine getrennten Masken
- Scanner-Modus für Tablet und Handscanner: scannen, Menge, Enter, weiter
- Geführte Inventur mit Blindzählung — der Buchbestand erscheint erst nach der Eingabe
- Bewegungsjournal mit Rückgängig-Funktion innerhalb der konfigurierten Frist
- Kennzahlen als Filter: Lagerwert, unter Meldebestand, Ladenhüter

### Umsatzsteuer-Voranmeldung

- Kennzahlen aus den tatsächlich gebuchten Vorfällen, nicht aus Stammdaten geschätzt
- Soll- und Ist-Versteuerung; bei Ist-Versteuerung anteilige Verteilung von Teilzahlungen
- Nachweis je Kennzahl bis zur einzelnen Buchung
- Nicht zuordenbare Beträge werden ausgewiesen statt weggelassen
- Plausibilitätsprüfungen, Abgabefrist mit Dauerfristverlängerung, Festschreiben, CSV-Export

### Integrierter E-Mail-Client

- IMAP-Posteingang direkt im ERP
- E-Mail-Versand über SMTP
- Ordnernavigation (Posteingang, Gesendet, Entwürfe, ...)
- E-Mail-Suche und -Filterung
- Automatische Zuordnung zu Kunden
- E-Mail-Journal mit vollständiger Historie
- Anhänge und Mehrfach-Konten-Unterstützung
- Brevo (Sendinblue)-Integration für E-Mail-Templates

### WhatsApp Business API

- Vollständige Integration der Meta WhatsApp Business API
- Nachrichten senden und empfangen — direkt aus der Kundenansicht
- Chat-Verlauf und Konversationsübersicht
- Dokumente, Standorte und Medien teilen
- Eigene Nachrichtenvorlagen erstellen und zur Meta-Freigabe einreichen
- Automatische Erinnerungen (z.B. Terminbenachrichtigungen)
- Echtzeit-Updates über SSE (gesendet, zugestellt, gelesen)
- Webhook-Integration für eingehende Nachrichten

### Wiedervorlage-System

Drei Ansichten — eine Datenbasis:

- Kanban-Board mit Drag & Drop (Überfällig, Heute, Kommend)
- Listenansicht mit Sortierung und Filterung
- Kalenderansicht mit Monatsübersicht
- Verknüpfung mit Kunden, Aufträgen, Rechnungen
- Zuweisung an Mitarbeiter
- Status-Tracking (erledigt/offen) mit Undo-Funktion
- Dashboard-Widget für die Startseite

### Kalender

- Monats-, Wochen- und Tagesansicht (FullCalendar v6)
- Termine erstellen, bearbeiten und per Drag & Drop verschieben
- Farbkodierte Kategorien
- Suchfunktion
- Integration mit dem Wiedervorlage-System

### Anrufliste & Telefonie

- Anrufhistorie mit Suchfiltern, Richtung und Datumsbereich
- Automatische Zuordnung zu Kunden
- Click-to-Call-Integration mit Telefonanlagen
- KI-gestützte Anruftranskription (Whisper API)
- Automatische Zusammenfassung von Gesprächen (Claude API)
- Ein-Klick-Auftragserstellung aus transkribierten Anrufen

### Wiki / Wissensdatenbank

- Internes Dokumentationssystem mit Rich-Text-Editor (Tiptap)
- Kategoriebasierte Organisation
- Versionierung mit Revisionshistorie und Wiederherstellung
- Suchfunktion
- SEO-freundliche Slug-URLs

### Aufgabenverwaltung

- Aufgaben erstellen und Mitarbeitern zuweisen
- Status-Tracking auf dem Dashboard
- Integration mit Pflichtenheften und Projekten

### Globale Suche

- Modulübergreifende Suche: Kunden, Lieferanten, Kontakte, Artikel, Belege
- Erweiterte Filterung pro Belegart
- SQL-Query-Builder für Power-User
- Gespeicherte Suchabfragen

### Artikelverwaltung

- Artikel-Stammdaten mit Kategorien
- Preishistorie und kundenspezifische Preise
- Benutzerdefinierte Variablen und Attribute

### Wall-Display / Digital Signage

- Großbildschirm-Modus für Werkstatt oder Empfang
- Zwei Modi: Kalenderanzeige oder Belegansicht für Kundenpräsentationen
- Echtzeit-Aktualisierung über SSE
- Vollbild-Darstellung

### Nummernkreise

Zwei Typen, sauber getrennt:

- **Geschützt (rechtssicher):** Rechnungen, Aufträge, Angebote, Lieferscheine — atomar, lückenlos, nur aufsteigend
- **Frei:** Kunden-, Lieferanten-, Artikelnummern — mit Kollisionserkennung, manuell setzbar

### Firmenfähigkeit (Multi-Tenant)

- Mehrere Firmen mit getrennten Datenbanken
- Firmenwechsel im laufenden Betrieb
- Firmenspezifische Konfiguration

### Konfiguration

- Umfangreiche Firmenkonfiguration (238+ Einstellungsfelder)
- Bankkonten, Buchungsgruppen, Steuerzonen, Steuereinstellungen
- DATEV-Integration
- Lagerverwaltung und Inventur
- Feature-Toggles zum Aktivieren/Deaktivieren von Modulen
- Feldsuche über alle Konfigurationstabs

### Benutzer & Rechte

- Rollenbasierte Zugriffskontrolle
- Berechtigungen pro Belegart (Rechnungen, Aufträge, Angebote, ...)
- Benutzerspezifische Einstellungen
- Gruppenverwaltung

### Mehrsprachigkeit

21 Sprachen: Deutsch, Englisch, Polnisch, Ukrainisch, Russisch, Französisch, Niederländisch, Dänisch, Norwegisch, Schwedisch, Estnisch, Lettisch, Litauisch, Spanisch, Italienisch, Portugiesisch, Tschechisch, Rumänisch, Türkisch, Finnisch, Chinesisch

- Vollständige Übersetzung aller Module über vue-i18n
- Datums- und Zahlenformatierung je Sprache

### Echtzeit-Benachrichtigungen

- Live-Updates über Server-Sent Events (SSE)
- Neue E-Mails, WhatsApp-Nachrichten, Wiedervorlagen und Kalendereinträge erscheinen sofort
- InfoBar mit Echtzeit-Zählern
- Automatische Reconnection bei Verbindungsabbruch

### Developer-Tools (für Administratoren)

- Integrierter API-Tester mit Testdaten
- SQL-Abfrage-Tool
- Datenbank-Backup & -Restore
- Schema-Verwaltung und Migrations-System
- Ticket-System mit Kanban-Board

### Datenschutz

- DSGVO-konforme Datenschutzerklärung
- Datenlöschungsanträge direkt im System
- Öffentlich zugängliche Rechtstexte ohne Login

---

## Architektur-Philosophie

| Prinzip | Umsetzung |
|---|---|
| UX First | Jede Designentscheidung priorisiert Bedienbarkeit |
| Logik in der Datenbank | SQL statt PHP — PHP ist nur Transport-Layer |
| Ein Request = Eine Query | Keine Daten-Assemblierung im Backend |
| Single Source of Truth | Pinia-Store verhindert doppelte API-Calls |
| Kein Hardcoding | Alles kommt aus der Datenbank — keine statischen Listen im Code |
| Prepared Statements | Konsequent parametrisierte Queries, keine String-Interpolation |
| Responsive Design | Desktop, Tablet, Mobil — eine Codebasis |
| 100% kivitendo-kompatibel | Funktioniert mit bestehenden kivitendo-Datenbanken |

---

## Integrationen

- **Meta WhatsApp Business API** — Messaging direkt im ERP
- **Brevo (Sendinblue)** — E-Mail-Marketing und Templates
- **OpenAI Whisper** — Anruftranskription (Speech-to-Text)
- **Anthropic Claude** — KI-Zusammenfassungen und Vorschläge
- **VIES** — EU-weite USt-IdNr.-Validierung
- **IMAP/SMTP** — Vollintegrierter E-Mail-Client
- **Telefonanlagen** — Click-to-Call
- **DATEV** — Buchhaltungsexport

---

## Empfohlenes Betriebssystem

Wir empfehlen [Linux Mint](https://linuxmint.com/) ab Version 22 und setzen es selbst ein. Es ist
benutzerfreundlich, komplett auf Deutsch bedienbar und fällt Umsteigern von Windows leicht, weil
Startmenü, Taskleiste und Dateimanager vertraut aufgebaut sind. Linux Mint baut auf Ubuntu LTS auf,
Installer und Paketbefehle in dieser Anleitung laufen dort unverändert.

Ubuntu ab 22.04 und Debian ab 12 gehen ebenso, zum Beispiel auf einem Server ohne Bildschirm.

---

## Download und Installation als Paket

Fertige Pakete gibt es auf der Release-Seite des Projekts:

**➜ [github.com/Ciatronical/opensource-erp/releases](https://github.com/Ciatronical/opensource-erp/releases)**

Dort unter dem jeweiligen Release den Abschnitt „Assets“ aufklappen. Die Pakete enthalten das gebaute
Programm; Quelltext, Node und Composer werden zum Installieren nicht gebraucht.

Aktuell: [Vorabversion 4.0.0-r125](https://github.com/Ciatronical/opensource-erp/releases/tag/v4.0.0-r125-vorab)

| Direkter Download | System | Hinweis |
|---|---|---|
| [OpensourceERP-Setup-4.0.0-r125.exe](https://github.com/Ciatronical/opensource-erp/releases/download/v4.0.0-r125-vorab/OpensourceERP-Setup-4.0.0-r125.exe) | Windows 10/11, 64 Bit | nativ: Apache, PHP, PostgreSQL und LaTeX als Windows-Programme, ohne WSL |
| [OpensourceERP-Setup-WSL-4.0.0-r125.exe](https://github.com/Ciatronical/opensource-erp/releases/download/v4.0.0-r125-vorab/OpensourceERP-Setup-WSL-4.0.0-r125.exe) | Windows 10 (ab 2004)/11 | läuft in einer eigenen WSL2-Umgebung, mit allen Linux-Funktionen |
| [OpensourceERP-Setup-4.0.0-r125.zip](https://github.com/Ciatronical/opensource-erp/releases/download/v4.0.0-r125-vorab/OpensourceERP-Setup-4.0.0-r125.zip) | Windows 10/11, 64 Bit | Inhalt des nativen Installers; Einrichtung über `oserp-native.ps1` als Administrator |
| [opensource-erp_4.0.0+r125_all.deb](https://github.com/Ciatronical/opensource-erp/releases/download/v4.0.0-r125-vorab/opensource-erp_4.0.0%2Br125_all.deb) | Debian 12/13, Ubuntu 24.04, Linux Mint 22 | `sudo apt install ./opensource-erp_4.0.0+r125_all.deb`, danach `http://localhost:8080/` |
| [SHA256SUMS.txt](https://github.com/Ciatronical/opensource-erp/releases/download/v4.0.0-r125-vorab/SHA256SUMS.txt) | | Prüfsummen: `sha256sum -c SHA256SUMS.txt` |

Die Windows-Setup-Programme sind nicht signiert; Windows zeigt deshalb beim Start eine Warnung
(„Weitere Informationen“ → „Trotzdem ausführen“). Nach der Installation führt der Setup-Assistent im
Browser durch Datenbank, Administrator und erste Firma.

**Stand:** Die Pakete sind Vorabversionen. Sie werden aus dem Zweig `windows-port` gebaut und sind noch
nicht im Alltag erprobt — für den Produktivbetrieb bitte vorerst `install/install.sh` verwenden.
Unter Windows laufen die Kernmodule nativ; Kameras, Kennzeichenerkennung, Telefonie und einige
weitere Funktionen gibt es dort nur über die WSL-Fassung. Bau und Einzelheiten: [packaging/README.md](https://github.com/Ciatronical/opensource-erp/blob/windows-port/packaging/README.md) im Zweig `windows-port`.

## Installation ohne Docker

**Empfohlen für eine frische Maschine:** `./install/install.sh` richtet den kompletten
Stack ein (Pakete, PHP-FPM, Build, Apache, Dienste); danach legt der Setup-Assistent im
Browser Datenbank, Administrator und erste Firma an. Details: [install/README.md](install/README.md).
Die folgenden Einzelschritte beschreiben den manuellen Weg.

### 1. Voraussetzungen installieren

```bash
sudo apt update && sudo apt upgrade -y

sudo apt install -y \
  git curl \
  php php-cli php-pgsql php-mbstring php-xml php-curl php-ssh2 php-zip php-gd \
  composer \
  postgresql postgresql-contrib qrencode \
  gnome-terminal

# Node.js 26 via nvm (Vite 8 braucht mindestens Node 20.19)
curl -o- https://raw.githubusercontent.com/nvm-sh/nvm/v0.40.3/install.sh | bash
source ~/.bashrc
nvm install 26
nvm alias default 26
```

### 2. Repository klonen

```bash
git clone https://github.com/Ciatronical/opensource-erp.git
cd opensource-erp
```

### 3. Starten

**Development:**

```bash
./scripts/dev.sh
```

Läuft auf **http://localhost:5173**

**Production:**

```bash
# Apache konfigurieren
sudo cp install/apacheOpensourceErp.conf /etc/apache2/sites-available/
sudo a2enmod rewrite proxy_fcgi setenvif
sudo a2ensite apacheOpensourceErp
sudo systemctl restart apache2

# Build & Deploy
./scripts/built.sh
```

Läuft auf **http://localhost**

**SSE-Server (Echtzeit-Benachrichtigungen):**

Der SSE-Server muss einmalig mit pm2 eingerichtet werden, damit er beim Systemstart automatisch startet:

```bash
# pm2 installieren (falls noch nicht vorhanden)
npm install -g pm2

# SSE-Server registrieren und starten
pm2 start backend/sse/sse-server.js --name oserp-sse --cwd backend/sse

# Konfiguration speichern (überlebt Reboots)
pm2 save

# pm2 als systemd-Dienst einrichten (einmalig, mit sudo)
sudo env PATH=$PATH:/usr/bin $(which pm2) startup systemd -u $USER --hp $HOME
```

Danach startet der SSE-Server automatisch beim Systemstart. Status prüfen: `pm2 status`

### 4. Setup

Beim ersten Aufruf im Browser wird automatisch der Setup-Wizard gestartet.
Dort werden die Datenbank-Zugangsdaten eingegeben und eine `settings.ini` angelegt.

Alle Abschnitte und Schlüssel dieser Datei: [docs/settings-ini.md](docs/settings-ini.md).

---

## Installation mit Docker

### 1. Voraussetzungen

- [Docker](https://docs.docker.com/engine/install/) und [Docker Compose](https://docs.docker.com/compose/install/)

### 2. Repository klonen

```bash
git clone https://github.com/Ciatronical/opensource-erp.git
cd opensource-erp
```

### 3. Konfiguration

```bash
cp docker/.env.example docker/.env
nano docker/.env
```

Wichtige Werte in `docker/.env`:

| Variable | Beschreibung | Standard |
|---|---|---|
| `DOMAIN` | Domain für SSL-Zertifikat | `erp.example.com` |
| `POSTGRES_PASSWORD` | Datenbank-Passwort | *muss gesetzt werden* |
| `WEB_HTTP_PORT` | HTTP-Port | `8080` |
| `WEB_HTTPS_PORT` | HTTPS-Port | `8443` |

### 4. Starten

```bash
# DB-Container starten und Datenbanken manuell einrichten
./scripts/docker.sh up-db

# Web-Container starten
./scripts/docker.sh up-web
```

Details zur DB-Einrichtung: siehe `docker/SETUP_DEMO.md`

Die Anwendung läuft auf **http://localhost:8080**

### SSL aktivieren

Für Let's Encrypt SSL-Zertifikate `DOMAIN` und `CERTBOT_EMAIL` in `docker/.env` setzen. Der Web-Container holt die Zertifikate automatisch.

---

## Troubleshooting

**Port bereits belegt?**
```bash
sudo lsof -i :5173
sudo lsof -i :8000
```

**Datenbank-Verbindung fehlgeschlagen?**
- Zugangsdaten in `backend/config/settings.ini` prüfen
- PostgreSQL läuft? `sudo systemctl status postgresql`

**Docker-Logs prüfen:**
```bash
./scripts/docker.sh logs web
./scripts/docker.sh logs db
```

---

## Lizenz

Copyright (C) 2026 Inter-Data (Ciatronical)

OSERP ist freie Software: Sie dürfen es unter den Bedingungen der **GNU Affero General Public License, Version 3** oder (nach Ihrer Wahl) jeder späteren Version weitergeben und verändern. Der vollständige Lizenztext liegt in der Datei [LICENSE](LICENSE).

Das Programm wird in der Hoffnung bereitgestellt, dass es nützlich ist, aber **ohne jede Gewährleistung**, auch ohne die stillschweigende Zusicherung der Marktgängigkeit oder der Eignung für einen bestimmten Zweck.

Wer eine veränderte Fassung von OSERP als Netzdienst betreibt, muss den Nutzern dieses Dienstes den Quelltext der veränderten Fassung anbieten (§ 13 AGPL).

Eine Übersicht der verwendeten Drittkomponenten und ihrer Lizenzen steht in [docs/drittkomponenten.md](docs/drittkomponenten.md), die vollständigen Lizenztexte in [THIRD_PARTY_LICENSES.md](THIRD_PARTY_LICENSES.md).

Beiträge sind willkommen, siehe [CONTRIBUTING.md](CONTRIBUTING.md). Voraussetzung ist das [Contributor License Agreement](CLA.md).

**Kommerzielle Lizenz auf Anfrage.** Wer OSERP ohne die Bedingungen der AGPL einsetzen möchte, etwa ohne Offenlegung eigener Anpassungen, kann bei Inter-Data eine kommerzielle Lizenz anfragen.
