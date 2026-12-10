# Immoabrechnung: PHP-Dienste (KI-Auslesung, E-Rechnung, Taktgeber)

PHP ist hier nur die Weiche und der Transport; die Fachlogik steht in SQL (`backend/upstall/immo/src/40-functions`).

| Datei | Aufgabe |
|---|---|
| `immo.php` | Weiche `immoCall` / `immoBatch` auf `SELECT immo_api(fn, payload, employee)` |
| `documents.php` | Upload und Download der Dokumentablage (ruft nach dem Upload den E-Rechnungs-Eingang auf, setzt den EXIF-Aufnahmezeitpunkt) |
| `ai.php` | Anthropic Messages API (Dateien aufbereiten, Anfrage, Antwort prüfen) und die Aktion `immoAiRun` |
| `einvoice.php` | E-Rechnungs-Eingang ohne KI (ZUGFeRD, XRechnung CII und UBL) und die Aktion `immoEinvoiceRead` |
| `worker.php` | Warteschlange und Taktgeber (Klasse `ImmoWorker`, keine API-Aktionen) |
| `../../../tools/oserp-immo-worker.php` | Kommandozeile für Cron, systemd und den Hintergrundstart aus der Oberfläche |

## Ablauf der KI-Auslesung

1. Die Oberfläche reiht über `immoAiEnqueue` einen Auftrag ein. SQL prüft Schalter `ai_enabled`, Typsperre, Einwilligung und Auftragsverarbeitungsvertrag; ohne sie entsteht kein Auftrag.
2. `immoAiRun {job_id}` startet den Worker im Hintergrund und antwortet sofort. Der Stand steht in `immoAiJobGet` (`job.status_code`: `queued`, `running`, `done`, `error`, `awaiting_consent`; bei `done` zusätzlich `extraction_id`). Ohne Klick holt der Cron-Lauf den Auftrag ab.
3. Der Worker holt den Auftrag mit `immo_ai_claim` (`FOR UPDATE SKIP LOCKED`, Einwilligung wird erneut geprüft), lädt die Datei über den Pfad aus der Datenbank, ruft die API auf und gibt das Ergebnis mit `immo_ai_finish` zurück. Dort entstehen die Vorschläge und der Eintrag im Aufruflog (nur Modell, Tokens, Dauer, Hash, nie Inhalte).
4. Fehler: Zeitüberschreitung, Ratenlimit (429), Überlastung (5xx) und ungültige Antworten werden von SQL mit Wartezeit wiederholt (`ai_job_max_attempts`, `ai_job_retry_minutes`); Ablehnung durch den Anbieter, abgeschnittene Antworten, zu grosse oder nicht lesbare Dateien enden als Fehler.

Dokumentinhalt ist Daten: Der Systemprompt enthält feste Sicherheitsregeln; Dokumente stehen nur im Benutzerteil und sind dort als Daten gekennzeichnet. Das Ergebnis ist immer nur ein Vorschlag, den ein Mensch bestätigt.

### Einstellungen (Tabelle `defaults_oserp`)

| Schlüssel | Bedeutung |
|---|---|
| `anthropic_api_key` | Schlüssel des Anbieters (derselbe wie im übrigen ERP; wird nie ausgegeben oder protokolliert) |
| `ai_external_enabled` | zentraler Schalter „Externe KI (Cloud)“ der Firmenkonfiguration; aus = kein Aufruf |
| `immo_ai_model`, `immo_ai_model_<Auftragsart>` | Modell (nur aus `aiModelChoices()` in `backend/api/lib/ai_model.php`, sonst Rückfall `claude-sonnet-5`) |
| `immo_ai_timeout_seconds` | Zeitüberschreitung des Aufrufs (5 bis 300, Standard 120) |

Nur in Wegwerf-Datenbanken (Name beginnt mit `oserp_immo_`) lässt sich die Adresse der API umlenken (`OSERP_IMMO_AI_BASE_URL` oder `defaults_oserp.immo_ai_base_url`, nur `http://127.0.0.1` oder `localhost`); in jeder anderen Datenbank ist die Umlenkung wirkungslos.

Grenzen je Auftrag: PDF bis 24 MB und 100 Seiten, bis 20 Bilder, insgesamt 28 MB; Bilder werden bei mehr als 1568 Pixeln Kantenlänge oder 4,5 MB verkleinert und nach EXIF gedreht; HEIC wird nicht gelesen.

## E-Rechnungs-Eingang

Jeder Upload (PDF oder XML) wird auf eine eingebettete oder beigefügte E-Rechnung geprüft; der Inhalt zählt, nicht die Endung. Gefundene Rechnungen liest `extractEInvoiceData()` lokal (kein Byte verlässt den Server), `immoEinvoicePropose` legt Kostenbeleg, Preisstand und Ablesungen als Vorschlag an. Die Upload-Antwort enthält dazu `einvoice: {status: proposed | not_einvoice | skipped | error, ...}`; ein Fehler dort lässt den Upload nie scheitern. Für bereits abgelegte Dokumente gibt es `immoEinvoiceRead {document_id, supply_contract_id?, meter_point_id?, building_id?}`.

## Taktgeber und Cron (nicht installiert, nur Vorschlag)

`tools/oserp-immo-worker.php` braucht keine Anmeldung. Er muss unter dem Benutzer laufen, dem auch die Dateiablage unter `backend/data` gehört (meist der Benutzer des Webservers), sonst kann er Dokumente nicht lesen.

```bash
php tools/oserp-immo-worker.php --client 10 --once            # Warteschlange einmal abarbeiten
php tools/oserp-immo-worker.php --client 10 --once --tick     # erst Taktgeber (immo_tick), dann Warteschlange
php tools/oserp-immo-worker.php --once --tick                 # alle Mandanten mit der Erweiterung (je Mandant ein Prozess)
php tools/oserp-immo-worker.php --client 10                   # Dauerlauf: alle 10 s nachsehen, Takt alle 15 Minuten (mit --tick)
```

Mandanten mit `background_services_disabled` (Test-Klone) werden übersprungen (ausser dem ausdrücklichen Klick aus der Oberfläche, `--job`). Cron-Läufe nehmen eine Sperre der Datenbank (`pg_try_advisory_lock`): läuft schon einer, endet der nächste sofort. `immo_tick` hat zusätzlich eine eigene Sperre und ist idempotent (Sollstellung bucht nichts doppelt, Vorgänge starten höchstens einmal je Frist).

### Cron (`/etc/cron.d/oserp-immo`)

```cron
# Warteschlange (Wiederholungen, hängende Aufträge): jede Minute
* * * * *  www-data  cd /var/www/opensource-erp && php tools/oserp-immo-worker.php --once --limit 5 >> log/immo-worker.log 2>&1
# Taktgeber (Fristen, Wiedervorlagen, Sollstellung, Empfehlungen): täglich 05:10
10 5 * * * www-data  cd /var/www/opensource-erp && php tools/oserp-immo-worker.php --once --tick >> log/immo-worker.log 2>&1
```

### systemd

`/etc/systemd/system/oserp-immo-worker.service`

```ini
[Unit]
Description=OSERP Immoabrechnung: KI-Warteschlange und Taktgeber
After=postgresql.service

[Service]
Type=simple
User=www-data
WorkingDirectory=/var/www/opensource-erp
ExecStart=/usr/bin/php tools/oserp-immo-worker.php --client 10 --tick
Restart=on-failure
RestartSec=30
NoNewPrivileges=true

[Install]
WantedBy=multi-user.target
```

Alternativ ein Timer (`OnCalendar=*:0/2`, `Type=oneshot`, `ExecStart=… --client 10 --once --tick`); der Taktgeber darf häufig laufen.

## Prüfen

Gegen die Entwicklungs-Umgebung (`backend/tests/immo/devstack/README.md`):

```bash
php backend/tests/immo/devstack/services/ai_mock_test.php       # Schein-Anbieter: Erfolg, Fehlerfälle, Einwilligung, Einschleusung, immoAiRun, Sperren, Takt
php backend/tests/immo/devstack/services/ai_einvoice_test.php   # CII, ZUGFeRD-PDF, UBL, Fehlerfälle, immoEinvoiceRead
php backend/tests/immo/devstack/services/ai_real_test.php       # höchstens 4 echte API-Aufrufe mit synthetischen Dokumenten (nur mit Schlüssel)
```

## Druck (PDF) und Versand (E-Mail, E-Brief, Selbstdruck)

Dateien: `print.php` (Klasse `ImmoPrint`, Aktionen `immoPrintLetter`, `immoPrint`, `immoPrintPreview`, `immoPrintCheck`), `lib/latex.php`
(`ImmoLatex`: Maskierung und LaTeX-Aufruf), `dispatch.php` (Klasse `ImmoDispatch`, Aktion `immoDispatchRun`, Funktion
`immoDispatchProcessQueue`), `tools/oserp-immo-dispatch.php` (Cron), Vorlagen unter `backend/templates/immo/`.

### LaTeX-Pakete

Das PDF entsteht mit `pdflatex` (`-no-shell-escape`, ohne Shell, Zeitgrenze 90 s). Debian/Ubuntu/Mint:

```bash
sudo apt install texlive-latex-base texlive-latex-recommended texlive-latex-extra texlive-lang-german texlive-fonts-recommended lmodern
```

`texlive-latex-extra` liefert `lastpage` und `needspace`, `texlive-lang-german` liefert `ngerman`. Fehlt etwas, meldet die API
`IMMO_PRINT_LATEX_MISSING` (kein pdflatex) oder `IMMO_PRINT_LATEX_PACKAGE_MISSING` (mit Paketname und Installationshinweis in `params`);
`immoPrintCheck` prüft vorab, ohne zu drucken.

### Vorlagen

Die Vorlage kommt aus den Daten: `vorlagen.json` im Vorlagensatz ordnet Vorlagen-Code oder Schreibenart einer Datei zu (`types`, `templates`,
Optionen wie `stage_label`, Abschnitte `sections`); danach gilt `letter_templates_immo.latex_template`, sonst `immo_brief.tex`. Suchreihenfolge des
Satzes: Kundensatz (`OSERP_TEMPLATES_DIR`) vor `backend/templates` vor `backend/templates-default`; `letterhead_ref` wählt den Satz, Rückfall `immo`.

| Datei | Zweck |
|---|---|
| `immo_brief.tex` | allgemeiner Brief (DIN 5008 Form B), Rückfall für alle Schreiben |
| `immo_mieterhoehung.tex` | § 558 BGB (auch Zustimmung) |
| `immo_indexmiete.tex` | Indexmiete § 557b BGB |
| `immo_modernisierung.tex` | Modernisierungsankündigung und Erhöhung (§§ 555c, 559 BGB) |
| `immo_vorauszahlung.tex` | Anpassung der Vorauszahlung § 560 BGB |
| `immo_mahnung.tex` | Erinnerung, Mahnung, letzte Mahnung (Stufe über `options.stage_label`, Liste `open_items`) |
| `immo_kuendigung_bestaetigung.tex` | Kündigungsbestätigung |
| `immo_kaution.tex` | Kautionsabrechnung (Liste `deposit_lines`) |
| `immo_uebergabe.tex` | Übergabeprotokoll (Listen `meters`, `keys`, `rooms`) |
| `immo_bescheinigung.tex` | Mietschuldenfreiheit u. a. |
| `immo_wohnungsgeber.tex` | Wohnungsgeberbestätigung § 19 BMG |
| `immo_ablesung.tex` | Ankündigung der Zählerablesung |
| `immo_abrechnung.tex` | Nebenkostenabrechnung (Mieterblatt) |

Daten gelangen nie in den Vorlagentext: PHP schreibt `immo_data.tex` mit `\immoset{schluessel}{maskierter Wert}` und Listen als
`\immolist@name` mit `\immorow{..}{..}`; die Kopfkommentare `%% LIST` und `%% FIELD` der Vorlage legen Spalten und Zahlentypen fest.
Neutrale Beispiele je Vorlage: `backend/templates/immo/beispiele/*.json` (Vorschau: `immoPrintPreview {"sample": "mahnung"}`).

### Versandmodus (Sicherheit)

Einstellung `dispatch_mode`: `test` (Standard) oder `live`. **Test wird erzwungen** in Datenbanken `oserp_immo_*`, bei gesperrten
Hintergrunddiensten (`background_services_disabled`) und wenn die Einstellung fehlt. Im Test geht nichts hinaus: E-Mails liegen als `.eml`,
Briefe als PDF unter `<data>/<db>/immo/dispatch_test/{mail,letter}/`; die Versandzeile bleibt `queued` (`provider_status` `testversand`,
Ereignis `queued` mit `{"test": true}`). Selbstdruck (`post_manual`) bekommt `provider_status` `zu_drucken`. Live ohne Einrichtung:
`E-Mail nicht eingerichtet` bzw. `Briefdienst nicht eingerichtet`, kein Absturz. Cron: `* * * * * php tools/oserp-immo-dispatch.php`.

### Prüfen

```bash
php backend/tests/immo/devstack/services/print_dispatch_test.php   # Vorlagen, feindliche Eingaben, Ablegen, Testversand, Livepfad ohne Einrichtung
php backend/tests/immo/devstack/services/print_render.php abrechnung /tmp/a.pdf   # Vorlage ohne Datenbank rendern
```
