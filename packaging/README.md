# Installationspakete

Drei Wege, OpensourceERP ohne Quelltext und ohne Build zu installieren:

| Paket | Für | Gebaut mit |
|---|---|---|
| `opensource-erp_<version>_all.deb` | Debian 12+, Ubuntu 24.04+, Linux Mint 22+ | `packaging/build-deb.sh` |
| `opensource-erp-<version>-1.noarch.rpm` | Fedora 43+, RHEL/Rocky/Alma 10 (mit EPEL) | `packaging/build-linux.sh` |
| `opensource-erp-<version>-1-any.pkg.tar.zst` | Arch Linux, Manjaro, EndeavourOS | `packaging/build-linux.sh` |
| `OpensourceERP-Setup-<version>.exe` | Windows 10 / 11, 64 Bit — nativ | `packaging/build-win.sh` |
| `OpensourceERP-Setup-WSL-<version>.exe` | Windows 10 (ab 2004) / 11 — über WSL2 | `packaging/build-exe.sh` |

Beide landen in `packaging/out/` (nicht versioniert).

## Veröffentlichen

```bash
packaging/release.sh        # baut alle Pakete aus HEAD, GitHub-Release, Website
```

Voraussetzung: committet und gepusht, der Git-Tag der Version hängt an HEAD
(macht `tools/pushit`). Das Release heißt wie die Versionsnummer, sein Text
kommt aus `changelog.json`. Die Website bekommt `data/oserp_release.json`
(Dateien, Größen, Prüfsummen) und `data/oserp_changelog.json` und wird neu
gebaut — dort stehen sie unter `/download/` und `/versionen/`. Zugänge stehen in
`packaging/release.conf` (Vorlage: `release.conf.example`).

**Automatisch mit jeder Version:** `tools/pushit -v` startet `release.sh` nach
dem Push selbst — losgelöst im Hintergrund, Protokoll in
`packaging/out/release-<version>.log`. Das geschieht nur auf einem Rechner, der
zum Veröffentlichen eingerichtet ist (`packaging/release.conf` vorhanden,
Bauwerkzeuge in `~/.local/bin`); `pushit -v --no-release` lässt es aus. Ist der
letzte Lauf gescheitert, weist `pushit` beim nächsten Aufruf darauf hin;
nachholen mit `packaging/release.sh`.

### Signatur der Windows-Installer

`packaging/sign.sh` signiert die Setup-Programme über Azure Artifact Signing; `release.sh` ruft es nach dem Bau auf. Der Schlüssel liegt bei Microsoft, hier stehen nur die Zugangsdaten einer App-Registrierung in `packaging/release.conf` (`SIGN_ENDPOINT`, `SIGN_ALIAS`, `SIGN_TENANT_ID`, `SIGN_CLIENT_ID`, `SIGN_CLIENT_SECRET`, siehe `release.conf.example`). Solange `SIGN_ENDPOINT` leer ist, bleiben die Pakete unsigniert. Gebraucht werden Java und jsign ab 7.7. Das Deinstallationsprogramm im Installer wird nicht eigens signiert.

### apt-Repository

`packaging/apt-repo.sh` baut aus dem DEB ein signiertes apt-Repository
(`packaging/out/apt`); `release.sh` überträgt es nach `static/apt` der Website,
es ist dann unter `https://opensourceerp.dev/apt` erreichbar. Das Paket bringt
Schlüssel (`/usr/share/keyrings/opensource-erp.gpg`) und Quelle
(`/etc/apt/sources.list.d/opensource-erp.list`) selbst mit: einmal von Hand
installiert, kommen neue Versionen über `apt upgrade`. Automatisch geht es mit
`unattended-upgrades` des Systems.

Der Signierschlüssel entsteht einmalig mit `packaging/apt-repo.sh --init-key`
und liegt in `~/.local/share/oserp-apt-key` (`APT_GPG_HOME`). **Dieses
Verzeichnis sichern** — ohne den privaten Schlüssel lässt sich das Repository
nicht mehr fortschreiben, und alle Rechner müssten einen neuen Schlüssel
einbinden. Der öffentliche Teil steht in `packaging/deb/opensource-erp.gpg`.
Im Repository bleiben die neuesten drei Versionen (`APT_KEEP`).

## RPM und pacman

```bash
packaging/build-linux.sh              # beide Pakete aus dem committeten Stand (HEAD)
packaging/build-linux.sh --worktree   # Arbeitskopie im aktuellen Zustand
packaging/build-linux.sh --only rpm   # nur eines (rpm oder pacman)
```

Gepackt wird mit [nfpm](https://nfpm.goreleaser.com) (ein einzelnes Programm,
läuft ohne Root und ohne rpmbuild/makepkg). Inhalt und Ablauf entsprechen dem
DEB; die Unterschiede der Distributionen (Benutzer des Webservers, Pfade,
SELinux, Anlegen des PostgreSQL-Clusters) erledigt `linux/setup.sh`, das die
Paket-Skripte bei Installation und Aktualisierung aufrufen. Hinweise für
Anwender: `linux/README`. `release.sh` baut und veröffentlicht beide mit
(auslassen: `--no-linux`).

## DEB

```bash
packaging/build-deb.sh              # aus dem committeten Stand (HEAD)
packaging/build-deb.sh --worktree   # Arbeitskopie im aktuellen Zustand (ohne Ignoriertes)
sudo apt install ./packaging/out/opensource-erp_latest_all.deb
```

Braucht auf dem Baurechner: git, Node ≥ 20 mit npm, php, composer, dpkg-deb.
Die Version ist allein die fortlaufende Zahl aus `version.json` (125, 126, …,
148) — dieselbe, die die Über-Seite zeigt und die als Git-Tag am Commit hängt
(`tools/version-tag.sh`). Sie steigt mit jedem Push, damit ist jedes neue Paket
ein Update. Die Zahl steht im Dateinamen aller Pakete
(`opensource-erp_148_all.deb`, `OpensourceERP-Setup-148.exe`) und im Titel der
Windows-Installer.

Das Paket enthält `dist/`, `backend/` samt `vendor/` und
`backend/sse/node_modules/` sowie die PHP-Werkzeuge aus `tools/` und
installiert nach `/opt/opensource-erp`. Das `postinst` erledigt, was
`install/install.sh` in den Schritten php_fpm, database, config, permissions,
apache, sse und cron macht:

- PHP-Version und FPM-Socket erkennen, Grenzen für Anhänge setzen
- PostgreSQL-Rolle `oserp` (CREATEDB) mit erzeugtem Passwort anlegen und
  `settings.ini` mit dem Zugang schreiben — der Setup-Assistent im Browser
  legt danach Auth-Datenbank, Administrator und erste Firma an, ohne nach dem
  Passwort zu fragen
- Apache-vHost aus den Vorlagen in `install/` (einzige Quelle; beim Bau werden
  nur Port und Dateiname ersetzt)
- SSE-Dienst `opensource-erp-sse` und Cronjobs, beides als `www-data`

Einstellungen (Port, Hostname) stehen in `/etc/default/opensource-erp`,
übernommen mit `sudo dpkg-reconfigure opensource-erp`. Alles Weitere für den
Betrieb steht in `deb/README.Debian` (liegt nach der Installation in
`/usr/share/doc/opensource-erp/`).

Nicht im Paket: Whisper, Kennzeichenerkennung, Kameras, Fahrzeugscheinscanner,
Ollama, Telefonie, DynDNS, Portfreigabe, Let's Encrypt und Borg-Backup. Dafür
bleibt `install/install.sh` der Weg.

Auf einem Rechner, der schon über `install/install.sh` eingerichtet ist,
verweigert das Paket die Installation (gleicher Port, gleicher SSE-Dienst).

## EXE (nativ)

```bash
sudo apt install nsis
packaging/build-win.sh              # Installer
packaging/build-win.sh --no-exe     # nur ein ZIP, ohne nsis (Einrichtung über oserp-native.ps1)
```

Unter Windows laufen PostgreSQL, Apache mit PHP (mod_php), Node, Poppler und
TeX als Windows-Programme; kein WSL, keine Virtualisierung. Der Installer
enthält nur das fertig gebaute Programm. Die Laufzeit lädt
`windows-native/oserp-native.ps1` bei der Installation von den
Herstellerseiten und fragt dort die aktuelle Version ab (PHP 8.3, PostgreSQL
16, Apache von Apache Lounge, Node LTS, Poppler, TinyTeX, VC-Laufzeit). Liegt
ein passendes Archiv schon in `<Ordner>\downloads`, wird es genommen.

Eingerichtet wird nach `C:\OpensourceERP` (ohne Leerzeichen, wegen LaTeX):

- Dienste `OSERP-PostgreSQL` (eigener Cluster, eigener Port ab 5433) und
  `OSERP-Apache` (Port ab 8080; mit eigenem Suchpfad nur für diesen Dienst)
- geplante Aufgaben `OpensourceERP\…` als SYSTEM: SSE-Server beim Systemstart
  und die Cronjobs aus `install/install.sh`
- `backend/config/settings.ini` (Rolle `oserp`) und
  `backend/config/platform.ini` mit den Pfaden aller Programme
- auf Wunsch eine Firewall-Regel für den Zugriff aus dem Netzwerk

### Was dafür im Backend geändert wurde

Alle Programmaufrufe der Kernmodule laufen über
`backend/api/lib/platform.php` (Klasse `Platform`): Programme werden ohne
Shell mit einer Argumentliste gestartet, ihre Pfade kommen aus
`platform.ini`, den Systemverzeichnissen oder dem Suchpfad. Das gilt auch
unter Linux — dort entfallen damit die fest eingetragenen Pfade wie
`/usr/bin/pdfunite`.

`Platform` ist bewusst eine Klasse: Funktionen auf oberster Ebene kann der
API-Dispatcher als `action` aufrufen, eine Funktion zum Starten von
Programmen wäre damit für jeden angemeldeten Benutzer erreichbar.

Umgestellt: Druck (LaTeX, Sammeldruck, Druckbefehl, QR-Codes),
Vorlageneditor, Briefe, Mahnungen, E-Rechnung, wiederkehrende Rechnungen,
Dateiverwaltung, Personal, Immoabrechnung (LaTeX, Zusammenfügen, E-Rechnung),
Datensicherung und Wiederherstellung, Demo-Rücksetzung, Hintergrundläufe
(allgemein und Shop), Shop-Medien, Etikettendruck, Scan-Eingang,
Portal-Runner, Git-Abfragen.

Nur unter Linux: Kameras, Kennzeichenerkennung, Auftragsvideos,
Artikelabgleich (vendor-part-sync), Telefonie, Whisper, Fahrzeugscheinscanner.

Druckbefehle aus der Druckerverwaltung werden nicht mehr über eine Shell
ausgeführt, sondern in Programm und Argumente zerlegt (`lpr -P Büro` geht
weiter; Umleitungen und Pipes in einem Druckbefehl nicht mehr). Der
Platzhalter `{file}` steht für die Datei; fehlt er, wird sie angehängt.

### Offen unter Windows

- `qrencode`, Ghostscript und ffmpeg werden nicht mitgeladen (kein
  verlässlicher Bezugsweg); wer sie braucht, legt die `.exe` nach
  `runtime\bin`. Ohne `qrencode` fehlt der GiroCode auf Rechnungen.
- Die Verzeichnisauswahl (`directory_browser.php`) und die Namens-Links der
  Dateiverwaltung sind nicht an Windows angepasst.

## EXE über WSL2

```bash
sudo apt install nsis
packaging/build-exe.sh              # packt packaging/out/opensource-erp_latest_all.deb ein
```

Die Alternative zur nativen Fassung, wenn auch die reinen Linux-Funktionen
gebraucht werden. Der Installer richtet eine eigene WSL2-Umgebung `OSERP` (Ubuntu 24.04) ein und
installiert darin dasselbe DEB — unter Windows läuft also genau der Stand,
der auch unter Linux getestet ist.

Ablauf des Installers (`windows/oserp.nsi` → `windows/oserp-wsl.ps1`):

1. Dateien nach `%LOCALAPPDATA%\OpensourceERP`, Verknüpfungen, Autostart
2. WSL einschalten, falls nötig (einmal Administratorrechte, einmal Neustart;
   danach geht es über `RunOnce` von selbst weiter)
3. Ubuntu-Abbild von cloud-images.ubuntu.com laden (Prüfsumme wird geprüft)
   und als `OSERP` importieren
4. `windows/oserp-wsl-setup.sh` in der Umgebung: systemd einschalten, DEB mit
   Port 8080 installieren
5. Browser öffnen: `http://localhost:8080/`

WSL beendet eine Umgebung, sobald kein Windows-Prozess mehr mit ihr verbunden
ist. Deshalb hält ein unsichtbarer `wsl.exe … sleep infinity` sie am Leben
(Autostart-Verknüpfung, Aktion `start`).

Ein neuer Installer über einer vorhandenen Installation spielt nur das DEB
neu ein; die Daten bleiben.

Das Symbol `windows/oserp.ico` entsteht mit `windows/make-icon.py` aus den
Formen von `public/favicon.svg`.

### Grenzen der Windows-Fassung

- nur am eigenen Rechner erreichbar (`localhost`), nicht aus dem Netz
- läuft nur, solange der Windows-Benutzer angemeldet ist, der es eingerichtet hat
- alle Daten liegen in der WSL-Umgebung; Sicherung über Startmenü ›
  OpensourceERP › Datensicherung (`wsl --export`)
