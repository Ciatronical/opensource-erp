# OpensourceERP - Installationsanleitung

## Übersicht

OpensourceERP ist eine Vue.js-basierte ERP-Anwendung mit PHP/PostgreSQL-Backend.

---

## Schnellstart: automatischer Installer

Für eine **frische Maschine** richtet `install/install.sh` den kompletten Stack
idempotent ein (Pakete, PHP-FPM, Build, Apache, SSE, Whisper, Ollama, ANPR,
Kameras, Cron, DynDNS, Borg-Offsite-Backup, Asterisk-Gerüst). **k9o wird nicht benötigt.**

Nach dem Installer legt der **Setup-Assistent im Browser** (`http://<host>/setup`)
Auth-Datenbank, Administrator und erste Firma an — das Datenbank-Passwort liegt in
`~/.oserp-db-password`. Voreingestellt ist der Standardzugang **admin/admin**; die
Verwaltung erinnert danach so lange ans Ändern, bis ein eigenes Passwort gesetzt ist.
Ist die Auth-Datenbank noch leer oder fehlt sie ganz, erkennt der Assistent das und
richtet sie ein, ohne dass Zugangsdaten erneut eingegeben werden müssen. Unbeaufsichtigt geht dasselbe über Umgebungsvariablen:

```bash
OSERP_DB_PASSWORD=geheim OSERP_ADMIN_LOGIN=admin OSERP_ADMIN_PASSWORD='Start123!' \
  OSERP_COMPANY_NAME='Muster GmbH' OSERP_SKR=skr03 ./install/install.sh
# oder nachträglich, ohne Browser:
php tools/oserp-setup.php --user postgres --pass geheim --admin-login admin \
  --admin-password 'Start123!' --company 'Muster GmbH' --skr skr03
```

Details zur Benutzer-, Gruppen- und Firmenverwaltung: `docs/features/benutzerverwaltung.md`.

```bash
git clone <repo> opensource-erp && cd opensource-erp
./install/install.sh --list          # Schritte anzeigen
./install/install.sh                 # alles einrichten (als Betriebs-User, nutzt sudo)
./install/install.sh --only apache,sse   # nur einzelne Schritte erneut
```

**Wichtig:** Es werden **keine Versionen hardcodiert**. PHP-Version und FPM-Socket
werden zur Laufzeit erkannt und als Apache-`Define` (`OSERP_ROOT`, `OSERP_PHP_FPM`)
nach `/etc/apache2/conf-available/oserp-defines.conf` geschrieben; der vHost
`apacheOpensourceErp.conf` referenziert nur diese Variablen. Beim PHP-Update
(8.3 → 9.0 …) muss nichts angepasst werden.

Secrets/umgebungsspezifische Teile (DB-Passwort, Asterisk-Config) markiert der
Installer mit `[TODO]` — diese werden vom alten Server migriert.

### Offsite-Backup (Borg auf Hetzner Storage Box)

Der Schritt `borg` installiert **dieselben `storage_backup`-Skripte wie auf den
bestehenden OSERP-Rechnern** aus `install/storage_backup/` nach
`/usr/local/sbin/storage_backup/` und legt alle Verzeichnisse an
(`data/postgresql-dbs`, `data/mysql-dbs`, `/var/log/storage_backup`). **Zugangsdaten
stehen nirgends im Repository**: eine vorhandene `backup.env` bleibt unangetastet
(z. B. von einem anderen Rechner hinkopiert); fehlt sie, fragt der Installer im
Terminal Storage-Box-Konto, Repository-Verzeichnis, Passphrase (Enter = erzeugen)
und Alarm-Mail ab und schreibt sie aus `backup.env.default` (root, 0600). Ohne
Terminal bleibt die Vorlage mit Platzhaltern liegen und der Schritt meldet `[TODO]`.

```bash
./install/install.sh --only borg                  # Skripte, Verzeichnisse, Cron, Key, Abfrage
OSERP_BACKUP_TIME=02:05 ./install/install.sh --only borg   # andere Cron-Uhrzeit (Vorgabe 02:30)
sudo /usr/local/sbin/storage_backup/backup.sh INIT          # Repository anlegen + Erstsicherung
borg-uebersicht                                             # Status aller Server
```

Weiter richtet der Schritt ein: root-SSH-Key (falls keiner da ist) und dessen
Eintrag auf der Storage Box per `install-ssh-key` (einmalige Passwortabfrage des
Kontos), `/etc/cron.d/oserp-backup` (täglich als root), die sudoers-Regel für
`borg-status-local.sh` und `borg-uebersicht` in `/usr/local/bin`. Fehlt das
Repository, bietet er an, `backup.sh INIT` im Hintergrund zu starten. Details,
Restore und Statusübersicht: `install/storage_backup/README.md`.

### Von außen erreichbar machen (DynDNS, Portfreigabe, HTTPS)

Der Installer allein macht OSERP **nicht** aus dem Internet erreichbar — dazu
muss der Router Port 80 (und 443) an die Maschine weiterleiten. Ablauf:

1. **DynDNS** einrichten: `sudo ./install/dyndns-standalone.sh` (fragt
   spdyn-Host und Token ab, legt `/etc/oserp/dyndns.conf` + Timer an).
2. **Installer** laufen lassen. Den öffentlichen Hostnamen übernimmt er aus
   `dyndns.conf` (oder aus `OSERP_SERVER_NAME=...`) als `ServerName` des vHosts
   und prüft am Ende, ob `http://<host>/` antwortet.
3. **Portfreigabe**: Schritt `portforward` versucht es per UPnP; die FRITZ!Box
   lässt das nur zu, wenn beim Gerät *Selbstständige Portfreigaben erlauben*
   aktiv ist. Sonst von Hand: *Internet › Freigaben › Portfreigaben › Gerät
   für Freigaben hinzufügen* → diese Maschine → *HTTP-Server (80)* und
   *HTTPS-Server (443)*, TCP. Der Installer druckt genau diese Anleitung mit
   LAN-IP und Router-Adresse, wenn der Test fehlschlägt.
4. **HTTPS**: Schritt `tls` holt per `certbot certonly --webroot` ein
   Let's-Encrypt-Zertifikat (Challenge-Webroot `/var/lib/oserp/acme`, per Alias
   im vHost; `OSERP_TLS_EMAIL=...` für Ablaufwarnungen) und
   schaltet den `:443`-vHost über `Define OSERP_TLS` frei; `http://<host>` leitet
   dann um, Aufrufe per LAN-IP bleiben auf HTTP. Verlängerung: `certbot.timer`.

```bash
sudo ./install/dyndns-standalone.sh            # einmalig: Hostname + Token
./install/install.sh                           # kompletter Stack
./install/install.sh --only apache,portforward,tls,healthcheck   # nach Router-Änderung
```

Die vHost-Vorlage besteht aus `apacheOpensourceErp.conf` (`:80` immer, `:443`
nur mit Zertifikat) und `apacheOpensourceErp-common.conf` (DocumentRoot, `/api`,
`/webhook`, `/sse` — einmal für beide). `Define OSERP_SERVER_NAME` und
`Define OSERP_TLS` stehen neben Pfad und Socket in `oserp-defines.conf`.

### Vorher in einer VM testen

Nie ungetestet auf der Zielmaschine — `install/test-vm.sh` zieht eine
wegwerfbare Ubuntu-VM hoch (multipass), kopiert einen sauberen Repo-Stand und
führt den Installer darin aus. Snapshots erlauben beliebige Wiederholung:

```bash
sudo snap install multipass
./install/test-vm.sh up
./install/test-vm.sh snapshot base
./install/test-vm.sh all             # up + deploy + run
# bei Fehler fixen, committen, dann:
./install/test-vm.sh restore base && ./install/test-vm.sh all
```

Die manuellen Einzelschritte unten dienen als Referenz / für Sonderfälle.

---

## 0. Software installieren

```bash
# System aktualisieren
sudo apt update && sudo apt upgrade -y

# Node.js und npm
curl -fsSL https://deb.nodesource.com/setup_26.x | sudo -E bash -
sudo apt install -y nodejs

# PostgreSQL
sudo apt install -y postgresql postgresql-contrib

# PHP und Extensions
sudo apt install -y php php-fpm php-pgsql php-mbstring php-xml php-curl php-intl php-zip

# Composer (PHP-Abhängigkeiten)
sudo apt install -y composer

# Apache2 (nur für Production)
sudo apt install -y apache2

# Git und Perl
sudo apt install -y git perl

# Python (für ANPR-Kennzeichenerkennung)
sudo apt install -y python3 python3-venv python3-full
```

---

## 1. Repository klonen

```bash
# Development
OpensourceErp wird als normler Benutzer betrieben

git clone git@gitlab.com:inter-data.de/opensource-erp.git
cd opensource-erp
```

---

## 1b. PHP-Abhängigkeiten installieren

Erzeugt `backend/vendor/` inklusive `autoload.php`. Notwendig für Development und Production.

```bash
cd backend
composer install
cd ..
```

Hinweis: Schlägt der Aufruf mit `Class "Normalizer" not found` fehl, fehlt die `intl`-Extension für die aktive PHP-Version. Bei mehreren parallel installierten PHP-Versionen (z. B. via `ondrej/sury`) zeigt das Metapaket `php-intl` nur auf die Default-Version — dann gezielt `php<version>-intl` installieren (z. B. `sudo apt install php8.3-intl`).

---

## 2a. Development-Modus

```bash
# Development-Server starten
./scripts/dev.sh
```

**Fertig!** Die Anwendung läuft auf: **http://localhost:5173**

Die Konfiguration `backend/config/settings.ini` legt der Setup-Assistent beim ersten
Aufruf im Browser an (oder `php tools/oserp-setup.php`). Die früheren Dateien
`api.config.php` und `api.passwd.php` gibt es nicht mehr.

---

## 2b. Production-Modus

Die Konfiguration `backend/config/settings.ini` entsteht wie im Development-Modus über den
Setup-Assistenten. Der vHost erwartet die Apache-Defines `OSERP_ROOT` und `OSERP_PHP_FPM`
in `/etc/apache2/conf-available/oserp-defines.conf`; der Installer schreibt sie
(`./install/install.sh --only php_fpm,apache`).

**Apache konfigurieren:**

Kurz:
```bash
sudo cp install/apacheOpensourceErp.conf  /etc/apache2/sites-available/

sudo a2enmod rewrite proxy_fcgi setenvif
sudo a2ensite apacheOpensourceErp
sudo systemctl restart apache2
```

**Build und Deploy:**

```bash
./scripts/built.sh
```

**Fertig!** Die Anwendung läuft auf: **http://localhost**

---

## 3. Cronjobs einrichten

### Belegsuche (Magisch Buchen)

Holt neue Eingangsbelege aus den eingerichteten Quellen (Firmenpostfach per IMAP,
WhatsApp-Eingang, Server-Ordner) und legt sie als Buchungsvorschlag ab. Gebucht
wird erst per Klick auf "Magisch Buchen" in der Buchhaltung. Die Uhrzeit je
Mandant steht in den Einstellungen (CRM-Vorgaben > Belegsuche); der Cron prueft
alle 10 Minuten, ob sie erreicht ist:

```
0,10,20,30,40,50 * * * * cd /home/work/opensource-erp && php backend/cli/belegsuche.php >> log/belegsuche.log 2>&1
```

Sofort fuer alle Mandanten: `php backend/cli/belegsuche.php --force`, nur ein Mandant: `--client <id>`.

Fuer Lieferanten-Portale (aufgezeichneter Ablauf) braucht der Server einmalig den
Portal-Runner mit eigenem Chrome (ca. 400 MB):

```
cd backend/portal-runner && npm install && npx puppeteer browsers install chrome
```

Alles Weitere (Quellen, Aufnahme mit dem Chrome-Recorder, Grenzen) steht in `docs/belegsuche.md`.


### Rundschreiben (Kontakt → Rundschreiben)

Versendet die faelligen Etappen laufender Rundschreiben (Telegram, WhatsApp,
E-Mail) fuer alle Mandanten: je Etappe die eingestellte Anzahl, danach Pause,
nur im Zeitfenster des Rundschreibens. Solange die Rundschreiben-Seite im
Browser offen ist, stoesst sie Etappen auch selbst an; der Cron sorgt dafuer,
dass der Versand ohne Browser weiterlaeuft.

```
0-59/5 * * * * cd /home/work/opensource-erp && php backend/cli/mailings.php >> log/mailings.log 2>&1
```

Nur ein Mandant: `--client <id>`. Details in `docs/features/rundschreiben.md`.

### Später senden (jede Minute)

Sendet die fälligen geplanten E-Mails und WhatsApp-Nachrichten aller Firmen
(Knopf „Später senden" neben „Senden"; Tabelle `scheduled_messages`) — im Namen
des Mitarbeiters, der geplant hat. Ohne diesen Cron bleiben geplante
Nachrichten liegen.

```
* * * * * cd /home/work/opensource-erp && php backend/cli/scheduled-messages.php >> log/scheduled-messages.log 2>&1
```

### Kontoauszüge per EBICS

Holt für alle Firmen die Kontoauszüge der Bankkonten, deren Bankzugang auf EBICS
steht und freigeschaltet ist (Banking → Kontenübersicht → „Bankzugang einrichten").
EBICS braucht dafür weder PIN noch TAN. Ohne diesen Cron kommen die Umsätze nur
auf Knopfdruck. Konten mit FinTS lässt der Lauf aus.

```
30 6 * * 1-6 cd /home/work/opensource-erp && php backend/cli/ebics-sync.php >> log/ebics-sync.log 2>&1
```

Nur eine Firma: `--client <id>`.

### Shop (Veröffentlichung, Zahlungsabgleich, Marktplätze)

`install.sh` trägt beide Zeilen im Schritt `cron` in `/etc/cron.d/oserp` ein. Sie
durchlaufen alle Mandanten mit aktiver Shop-Erweiterung:

```
*/5 * * * * www-data cd /home/work/opensource-erp && php tools/shop-publish.php --all-clients --quiet >> backend/log/shop-publish.log 2>&1
17 * * * * www-data cd /home/work/opensource-erp && php tools/shop-publish.php --all-clients --quiet --reconcile-payments >> backend/log/shop-publish.log 2>&1
```

Der Benutzer muss der von PHP-FPM sein (hier `www-data`), weil Cron und „Jetzt
ausführen“ dieselben Dateien in `backend/tmp/` schreiben. Offene Aufträge für
eBay und Kleinanzeigen gehen damit ohne weiteres Zutun hinaus; vor dem
Einrichten die Auftragsliste prüfen. Testkopien einer Firmen-Datenbank werden
übersprungen, wenn dort `background_services_disabled = 1` oder
`shop_job_autorun = 0` steht. Details in `dev/shop-betrieb.md`.

### WhatsApp-Erinnerungen (Termine + HU)

Automatischer Versand von WhatsApp-Erinnerungen an Kunden. Das Script durchlauft alle Mandanten und versendet:
- **Terminerinnerungen**: Kalendertermine im konfigurierten Vorlaufzeitraum
- **HU-Erinnerungen**: Fahrzeuge mit faelliger Hauptuntersuchung

**Voraussetzungen:**
- WhatsApp Business API konfiguriert (Firmenkonfiguration > CRM) — die komplette
  Einrichtung bei Meta (Portfolio, Nummer, Token, Webhook, Vorlagen) steht in `docs/whatsapp-setup.md`
- Templates mit Status "approved" bei Meta (Typ "reminder" fuer Termine, Typ "hu" fuer HU)
- Terminerinnerungen: aktiviert unter CRM > WhatsApp Erinnerungen
- HU-Erinnerungen: aktiviert unter LxCars > "HU-Erinnerung per WhatsApp"

**Cron einrichten (alle 15 Minuten):**

```bash
crontab -e
```

Folgende Zeile einfuegen (Pfad anpassen!):

```
*/15 * * * * cd /home/work/opensource-erp && php backend/cli/whatsapp-reminders.php >> log/whatsapp-reminders.log 2>&1
```

**Log-Verzeichnis erstellen (einmalig):**

```bash
mkdir -p log
```

**Manuell testen:**

```bash
cd /home/work/opensource-erp
php backend/cli/whatsapp-reminders.php
```

---

## 4. ANPR-Kennzeichenerkennung (optional)

Nur nötig wenn die automatische Kennzeichenerkennung an der Werkstattzufahrt genutzt werden soll.

```bash
cd backend/services/plate-recognition
python3 -m venv venv
./venv/bin/pip install -r requirements.txt

# OCR-Modelle einmalig herunterladen
./venv/bin/python -c "from paddleocr import PaddleOCR; PaddleOCR(use_angle_cls=True, lang='en', show_log=False, use_gpu=False); print('OK')"
```

Konfiguration und Kameras werden im Browser unter **Einstellungen > ANPR** eingerichtet.

Für Dauerbetrieb als Systemd-Service (Pfade und User in der Datei anpassen!):

```bash
sudo cp install/anpr.service /etc/systemd/system/
sudo systemctl daemon-reload
sudo systemctl enable anpr
sudo systemctl start anpr
```

**Wichtig**: Die Unit-Datei braucht `Environment=HOME=/home/<user>` damit PaddleOCR seine Modelle findet.

Ausführliche Dokumentation: `docs/features/anpr.md`

---

## 4a. Kleinanzeigen-Dienst (optional)

Nur nötig, wenn der Verkaufskanal Kleinanzeigen automatisch einstellen soll
(Erweiterung Shop). Ein Headless-Chrome auf dem Server meldet sich mit dem
Kleinanzeigen-Konto an und dient OpensourceERP als Pseudo-API.

```bash
sudo apt install -y python3 python3-venv        # und Google Chrome
cd backend/services/kleinanzeigen && ./install.sh
sudo cp install/oserp-kleinanzeigen.service /etc/systemd/system/   # KA_TOKEN eintragen!
sudo systemctl daemon-reload && sudo systemctl enable --now oserp-kleinanzeigen
```

Danach in **Firmenkonfiguration → Shop → Kleinanzeigen-Dienst** einschalten
(Adresse `http://127.0.0.1:3007`, dasselbe Token) und in der Kanalkarte unter
Verkaufskanäle das Kleinanzeigen-Konto hinterlegen und die Anmelde-IDs
aus dem eigenen Browser übernehmen (der Dienst meldet sich nicht selbst an).
Ausführlich: `backend/services/kleinanzeigen/README.md`.

## 4a-2. Office-Dokumente im Dateimanager bearbeiten (optional)

Word-, Excel- und PowerPoint-Dateien (auch OpenDocument) lassen sich direkt im
Dateimanager bearbeiten — im Tab „Dokumente" bei Kunden und Lieferanten und bei
den Fahrzeug-Dateien. Den Editor liefert Collabora Online, derselbe wie in
OpenCloud und Nextcloud. Mehrere Benutzer können gleichzeitig am selben Dokument
arbeiten.

Einrichten (einmalig, installiert Collabora und hängt es hinter den Apache):

```bash
sudo ./install/collabora-setup.sh                 # Name aus dem Zertifikat
sudo ./install/collabora-setup.sh erp.example.de  # oder Name angeben
sudo ./install/collabora-setup.sh erp.example.de 192.168.1.10  # weitere Adressen
```

Der Editor nimmt Dateien nur von den genannten Adressen an. Wird OpensourceERP
auch unter einem zweiten Namen oder einer IP-Adresse aufgerufen, alle Adressen
angeben — das Skript kann beliebig oft erneut laufen.

In OpensourceERP ist nichts einzustellen: sobald der Editor antwortet, öffnet ein
Doppelklick auf ein Office-Dokument den Editor, und unter dem Dateimanager stehen
Knöpfe für neue Dokumente. Ohne Editor bleibt der Dateimanager wie bisher.
Abweichende Adressen (Editor auf einem anderen Rechner) und die Dateitypen für
neue Dokumente stehen in der Firmenkonfiguration unter „Dateimanager".

Neue Dokumente entstehen aus den leeren Vorlagen in
`backend/templates-default/office/` (A4, Deutsch).

Technik: `backend/api/lib/office.php` (Ablauf, Zugriffsschlüssel),
`backend/webhook/wopi.php` (hier holt und speichert der Editor die Dateien).
Die Zugriffsschlüssel werden mit einem Zufallsgeheimnis signiert, das beim
ersten Öffnen in `backend/data/.office-wopi.key` angelegt wird.

## 4b. SSE-Server (Echtzeit-Benachrichtigungen)

Der SSE-Server liefert Live-Updates (Anrufliste, Kalender, Faktura, WhatsApp …)
und wird von Apache unter `/sse/` auf `127.0.0.1:3001` weitergeleitet. Läuft er
nicht, antwortet `/sse/events` mit **503 Service Unavailable**.

Für Dauerbetrieb als Systemd-Service (Pfade, User und ggf. Node-Pfad anpassen!):

```bash
sudo cp install/oserp-sse.service /etc/systemd/system/
sudo systemctl daemon-reload
sudo systemctl enable oserp-sse
sudo systemctl start oserp-sse
```

`Restart=always` sorgt dafür, dass der Dienst nach einem Absturz automatisch
wieder startet. Im Docker-Betrieb übernimmt der Container-Entrypoint dieselbe
Aufgabe (Auto-Restart-Schleife), ein Service ist dort nicht nötig.

**Wichtig — `Restart=always`, nicht `on-failure`:** Der Server kann sich auch
sauber (Exit 0) beenden, z. B. wenn die DB-Verbindung wegbricht. Mit
`Restart=on-failure` wird er dann **nicht** neu gestartet und bleibt still
liegen (Port 3001 leer, Frontend ohne Live-Updates). Deshalb zwingend
`Restart=always` verwenden.

### Variante ohne root (User-Service)

Wird OpensourceERP als normaler Benutzer betrieben (Standardfall, siehe 1.),
kann der SSE-Server auch als **systemd-User-Service** laufen — ohne `sudo` und
ohne System-Unit. Dafür die Unit nach `~/.config/systemd/user/` legen und
`linger` aktivieren, damit der Dienst Logout überlebt und beim Boot startet:

```bash
mkdir -p ~/.config/systemd/user
cp install/oserp-sse.service ~/.config/systemd/user/
# Findet systemd "node" nicht (nvm/Custom-Pfad): absoluten Node-Pfad in ExecStart eintragen
systemctl --user daemon-reload
systemctl --user enable --now oserp-sse
sudo loginctl enable-linger "$USER"   # einmalig: Dienst läuft ohne aktive Session
```

Status/Logs dann **immer mit `--user`** prüfen (im System-Scope taucht er nicht
auf, sonst wirkt er fälschlich „nicht installiert"):

```bash
systemctl --user status oserp-sse
journalctl --user -u oserp-sse -f
```

### Healthcheck

```bash
curl -m3 -D- http://127.0.0.1:3001/events
```

**HTTP 401 Unauthorized ist gesund** — der Server verlangt eine Login-Session
und weist Anfragen ohne Cookie ab. „Connection refused" bedeutet dagegen, dass
der Server tot ist.

---

## 5. Programmier-Stilrichtlinien

Vor der Entwicklung bitte lesen:
```
docu/programmierstil-richtlinien.md
```
---

## Workflow

**Development:**
```bash
./scripts/dev.sh  # Startet beide Server
```

**Production (nach Code-Änderungen):**
```bash
./scripts/built.sh  # Build + Deploy
```

---
