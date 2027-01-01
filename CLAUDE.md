# Claude Code Richtlinien

Vollstaendige Projektrichtlinien: `dev/programmierstil-richtlinien.md` — IMMER beachten!

## Wichtigste Regeln (Kurzfassung)

### Architektur
- Logik gehoert in die **Datenbank** (SQL), nicht in PHP
- **Ein Ajax-Call, eine DB-Abfrage** pro Vorgang — in PHP wird nichts zusammengebaut
- **Kein Hardcoding** von Daten — alles kommt aus der DB
- Store (`oserpStore`) ist Single Source of Truth — keine Daten doppelt abrufen
- Variablen heissen wie die DB-Tabellen (underscore, nicht camelCase)

### Datenbankzugriff (PHP)

```php
$db = DbhCompany::begin();  // Company-Daten (99% der Fälle)
$auth = DbhAuth::begin();   // Nur für Auth/Sessions
```

**Query-Methoden mit Prepared Statements:**
```php
$db->getOne($query, $params);   // Eine Zeile
$db->getAll($query, $params);   // Mehrere Zeilen
$db->execute($query, $params);  // INSERT/UPDATE/DELETE ohne Rueckgabe
```

**NIEMALS `get()` fuer parametrisierte Queries verwenden!**
`get()` wrapped die Query intern in ein CTE mit eigenem `:data` Parameter. Named Parameters in der inneren Query kollidieren mit der CTE-Struktur. `get()` ist nur fuer Queries OHNE Platzhalter.

**IMMER Prepared Statements verwenden — kein String-Interpolation in SQL!**

### API-Antworten
```php
resultInfo(true, '', ['results' => $data]);   // Erfolg
resultInfo(false, 'ERROR_CODE', 'Nachricht'); // Fehler
```

### Funktionskommentare (PFLICHT)
```php
/**
 * Kurzbeschreibung
 *
 * @param type $data['paramName'] Beschreibung
 * @testdata {"paramName": "beispielwert"}
 */
```
`@testdata` ist Pflicht fuer alle API-Funktionen (wird im API-Tester verwendet).

### Frontend (Vue)
- vue-i18n: Alles sofort uebersetzen, keine Hardcoded-Strings
- Validierungen und Datenformatierungen in Vue, nicht im Backend
- Kein Gendern — generisches Maskulinum verwenden (Kunde, Benutzer, Mitarbeiter)

### Layout (PFLICHT für neue und angefasste Views)
- Bausteine aus `src/core/components/layout/` verwenden: `page-header` (Seitenkopf) und `section-card` (Abschnittskarte) — kein eigenes `<v-card><v-card-title class="bg-grey-lighten-4">`-Muster mehr
- Abstände, Radien, Flächen nur über die Tokens in `src/core/styles/tokens.css` (`var(--oserp-…)`), keine Festwerte oder Vuetify-Farbklassen in Views
- Details: `src/core/components/layout/README.md`

### Navigation (PFLICHT)
**Nie Pfad-Strings — immer Route-Namen:**
```js
router.push({ name: 'customer-edit', params: { id } })   // ✅
router.push('/kunde/bearbeiten/' + id)                   // ❌
router.push(t('routes.editCustomer'))                    // ❌
```
- URLs sind in allen 21 Sprachen uebersetzt (`/kunde` ↔ `/customer` ↔ `/client`), Pfade stehen als `routes.*` in den Locale-Dateien — nur ASCII, klein, Bindestriche
- Routen-Tabelle: `...routePath('routes.xyz')` statt `path:` — Pfade der anderen Sprachen haengen automatisch als `alias` dran, damit Lesezeichen gueltig bleiben
- Backend liefert **keine** Frontend-Pfade: nur `type` + `id`, Ziel baut das Frontend ueber `entityRoute()` (`src/core/constants/routes.js`)
- Pruefen mit `npm run check:routes`

### PHP-Schreibweisen
```php
require_once __DIR__.'/inc.php';  // ohne Klammern
```

### Umgebung
- **Entwicklung ist LOKAL** (lokale PostgreSQL auf Port 5432, lokaler PHP/Node)
- **Docker ist NUR fuer Test/Demo** und laeuft auf einem **separaten Server**, nicht auf dem Entwicklungsrechner
- Vom Entwicklungsrechner gibt es KEINE direkte Verbindung zum Docker-Stack — keine `docker`-Kommandos moeglich

### Docker (auf dem Server)
- DB-Container ist leeres PostgreSQL — Schemas und Daten werden manuell per `dbdump` geladen
- Lokale Node-Version: 26 — Dockerfile muss `node:26-alpine` nutzen (Vite 7 braucht crypto.hash, ab Node 20.19+)
- `php:fpm-bookworm` ist KEIN Apache-Image — Runtime-Dirs muessen im Entrypoint erstellt werden
- Basis-Schemas sind eigene kivitendo-Dumps (nicht im Repository, `backend/db/` gibt es nicht mehr); Erweiterungen kommen aus `backend/upstall/` per `./scripts/docker.sh upstall`
- Basisdumps können bereits CRM-Tabellen enthalten — kein `ON_ERROR_STOP=1` bei CRM-Erweiterungsskripten
- Lokale PostgreSQL laeuft auf Port 5432 — Docker nutzt 5433 (siehe `docker/.env.example`)
- Docker-Kommandos: `./scripts/docker.sh help` — granulare Steuerung (up-db, up-web, down-db, destroy-all, dbdump etc.)
- Docker Clean-State: `./scripts/docker.sh destroy-all` dann manuell neu einrichten

### Git
- Kleine, saubere Commits mit aussagekraeftigen Messages
- `pushit` vor Commits ausfuehren (tools/pushit, frueher fix-ws.sh). `pushit -v` gibt eine neue Version heraus und stoesst danach im Hintergrund Bau und Veroeffentlichung der Pakete an (`packaging/release.sh`); `--no-release` laesst das aus
- Versionsnummer (Rolling Release, fortlaufende Zahl in `version.json`): steigt mit jedem Push in den Hauptzweig um eins — `pushit` erhoeht sie vor dem Commit ueber `tools/version-bump.sh`, der Hook `tools/hooks/pre-push` holt es bei einem Push ohne `pushit` nach (einschalten: `git config core.hooksPath tools/hooks`). Zu jeder Nummer gehoert ein gleichnamiger Git-Tag (`148`, ohne `v`), den `tools/version-tag.sh` setzt und `pushit` mit `git push --follow-tags` uebertraegt. Pakete und Releases heissen ebenfalls nur nach dieser Zahl. Das Aenderungsprotokoll `changelog.json` (Anzeige unter „Über OSERP“ und auf der Website) entsteht aus den Commit-Nachrichten (`tools/changelog-update.mjs`): Betreffzeile mit „; “ getrennt = einzelne Punkte, verstaendlich fuer Anwender schreiben. Nie von Hand aendern

### Gendern und Umlaute
- keine z.B. oe, ae, etc verwenden, sondern die echten deutschen Umlaute ä ü ö usw. beim schreiben von Dateien wie i18n-Übesetzungen und bei Antworten im Prompt
- Niemals gendern!
