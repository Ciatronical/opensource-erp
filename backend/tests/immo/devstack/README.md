# Entwicklungs-Umgebung der Erweiterung immo

Zweck: Oberfläche und API der Immoabrechnung testen, **ohne eine echte Datenbank anzufassen**.

| Teil | Wert |
|---|---|
| Firmen-Datenbank | `oserp_immo_dev` (Kopie von `vermietung` per `pg_dump`, Schema über den echten Upstall-Code) |
| Auth-Datenbank | `oserp_immo_auth` (Kopie der echten Auth-Datenbank; nur der Mandant der Vorlage bleibt und zeigt auf `oserp_immo_dev`) |
| Einstellungen | `$DEVSTACK_WORK/settings.ini` (Rechte 600, ausserhalb des Repos); Verknüpfung `backend/config/immo-dev.ini` (lokal in `.git/info/exclude`), ausgewählt über `OSERP_SETTINGS_INI_FILE=immo-dev.ini` |
| PHP-Server | `php -S 127.0.0.1:8791 -t backend` (4 Arbeitsprozesse, Upload bis 64 MB) |
| Vite-Server | `127.0.0.1:5791`, eigene Konfiguration `vite.devstack.config.mjs` (lädt die echte `vite.config.js` und ersetzt nur Port, Cache und Weiterleitung `/api` -> 8791; `/sse` und `/webhook` laufen ins Leere). `vite.config.js` bleibt unverändert |
| Testbenutzer | `immotest` / `immotest-Dev1` (nur in der Kopie gültig, Systemadministrator, alle Gruppen) |
| Arbeitsverzeichnis | `DEVSTACK_WORK`, Standard `/tmp/claude-1000/s/401206789902/scratchpad/immo/work/devstack` (PID-Dateien, Cookie, Protokolle, Backups) |

Schutz: jede Ziel-Datenbank muss mit `oserp_immo_` beginnen, sonst bricht das Skript ab; die echten Datenbanken werden nur gelesen.
Der Helfer `devstack-db.php` benutzt die Zugangsdaten der echten `settings.ini` nur zum Anlegen und Befüllen der Wegwerf-Datenbanken
und gibt sie nie aus.

## Befehle

```bash
devstack.sh setup              # beide Datenbanken anlegen, CRM-Basis + immo einspielen, Erweiterung aktivieren (lxcars aus), Einstellungen schreiben
devstack.sh start [--vite]     # PHP-Server, mit --vite zusätzlich Vite
devstack.sh stop | status
devstack.sh reapply [Datei]    # Schema nach neuem Bau einspielen (Standard: offizielle company_schema.sql oder $IMMO_SCHEMA)
devstack.sh reset [--vite]     # alles verwerfen und neu aufbauen
devstack.sh call <fn> '<json>' # immoCall als immotest (meldet sich selbst an)
devstack.sh batch '<json-liste>'
devstack.sh sql '<anweisung>'  # psql auf oserp_immo_dev
```

Eigene Baudatei einspielen: `IMMO_SCHEMA=/pfad/schema.sql devstack.sh reapply` (Bau mit `build.py --out`).
Einspielzeit: Erstlauf rund 25 s, danach rund 4 s.

## Aufrufe

```bash
devstack.sh call getMyPermissions '{}'
devstack.sh call getImmoSettings '{}'
devstack.sh call immo_process_list '{}'
devstack.sh batch '[{"fn":"getMyPermissions","payload":{}},{"fn":"immo_process_list","payload":{}}]'
```

`fn` ist der Aktionsname der Erlaubnisliste (`getMyPermissions`) oder der SQL-Funktionsname (`immo_api_get_my_permissions`,
`immo_process_list`). Antworten und Fehlerform: siehe `backend/api/immo/immo.php` (Kopfkommentar).

## Weiterleitung der API (Vite)

`vite.config.js` leitet `/api` fest auf `localhost:8000` weiter und liest keine Umgebungsvariable. Die Umgebung startet Vite deshalb
mit `--config backend/tests/immo/devstack/vite.devstack.config.mjs`: diese Datei lädt die echte Konfiguration (`loadConfigFromFile`),
mischt per `mergeConfig` Port, Cache-Verzeichnis und Weiterleitung hinein und ändert sonst nichts.

## Sicherheitsprüfung der PHP-Weiche

`security_check.sh` prüft gegen den laufenden Server (Sitzung, Erlaubnisliste, Mitarbeiter nur aus der Sitzung,
Nutzlast-Grenzen, Upload-Tricks, Download fremder Dokumente, Pfad-Ausbruch, direkter Dateizugriff). Ausgabe `OK` oder Fehlerliste.
Legt Wegwerf-Daten in `oserp_immo_dev`/`oserp_immo_auth` an und räumt sie wieder auf.

`router.php` liefert unter `php -S` nur `/api/` und `/webhook/` aus (wie Apache); `config/` und `data/` sind 404.
Neue API-Aktion `immoDocumentFile` (SQL `immo_api_document_file`) liefert die Dateiangaben eines Dokuments für den Download.
