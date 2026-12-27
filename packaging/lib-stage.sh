# shellcheck shell=bash
# =============================================================================
#  OpensourceERP — gemeinsame Bauschritte der Installationspakete
# =============================================================================
#  Wird von build-deb.sh und build-win.sh eingebunden (source). Erwartet:
#    REPO     Wurzel des Repositories
#    SOURCE   head (git archive HEAD) oder worktree (aktueller Inhalt, ohne Ignoriertes)
#    VENDOR_DIR  fertiges backend/vendor oder leer (dann composer)
#  Stellt bereit:
#    oserp_check_tools        Voraussetzungen prüfen
#    oserp_stage_source DIR   Quellstand nach DIR legen, setzt VERSION
#    oserp_build DIR          composer, npm ci, vite build, SSE-Abhängigkeiten
#    oserp_copy_app SRC ZIEL  Laufzeitdateien (dist, backend, tools …) nach ZIEL
# =============================================================================

step() { echo; echo "=== $* ==="; }
die()  { echo "FEHLER: $*" >&2; exit 1; }

oserp_check_tools() {
    local c
    for c in git node npm "$@"; do
        command -v "$c" >/dev/null || die "'$c' fehlt"
    done
    local major
    major="$(node -v | sed 's/v\([0-9]*\).*/\1/')"
    (( major >= 20 )) || die "node $(node -v) ist zu alt — Vite braucht >= 20.19"
    if [[ -z "${VENDOR_DIR:-}" ]]; then
        command -v php >/dev/null      || die "'php' fehlt (für composer) — oder --vendor DIR angeben"
        command -v composer >/dev/null || die "'composer' fehlt — oder --vendor DIR angeben"
    else
        [[ -f "$VENDOR_DIR/autoload.php" ]] || die "$VENDOR_DIR enthält keine autoload.php"
    fi
    echo "node $(node -v), npm $(npm -v)"
}

oserp_stage_source() {
    local src="$1"
    mkdir -p "$src"
    ( cd "$REPO"
      if [[ "$SOURCE" = head ]]; then
          git archive HEAD | tar -x -C "$src"
          echo "HEAD $(git rev-parse --short HEAD)"
          if ! git diff --quiet HEAD -- . ':!packaging'; then
              echo "Hinweis: Die Arbeitskopie hat uncommittete Änderungen — sie sind NICHT im Paket (dafür: --worktree)."
          fi
      else
          # Auch neue, noch nicht versionierte Dateien — nur Ignoriertes bleibt draußen
          git ls-files -z --cached --others --exclude-standard \
              | tar --null -T - -c --ignore-failed-read 2>/dev/null | tar -x -C "$src"
          echo "Arbeitskopie, alle nicht ignorierten Dateien"
      fi )
    # Die Version ist allein die fortlaufende Zahl aus version.json (125, 126, …) —
    # dieselbe, die die Über-Seite zeigt und die als Git-Tag am Commit hängt.
    VERSION="$(node -p "require('$src/version.json').version")"
    [[ "$VERSION" =~ ^[0-9]+$ ]] || die "version.json enthält keine Versionsnummer"
    echo "Version $VERSION"
}

# Bauen wie docker/web/Dockerfile
oserp_build() {
    local src="$1"
    step "PHP-Abhängigkeiten"
    # Vor dem Vite-Build: dessen API-Health-Check prüft die require-Pfade.
    if [[ -n "${VENDOR_DIR:-}" ]]; then
        cp -a "$VENDOR_DIR" "$src/backend/vendor"
        echo "übernommen aus $VENDOR_DIR"
    else
        ( cd "$src/backend" && composer install --no-dev --no-interaction --no-progress --optimize-autoloader )
    fi

    step "Oberfläche (npm ci, vite build)"
    ( cd "$src" && npm ci --no-audit --no-fund && npm run build )
    [[ -f "$src/dist/index.html" ]] || die "dist/index.html fehlt nach dem Build"

    step "SSE-Server"
    # pg ist reines JavaScript: dieselben node_modules laufen unter Linux und Windows
    ( cd "$src/backend/sse" && npm ci --omit=dev --no-audit --no-fund )
}

oserp_copy_app() {
    local src="$1" app="$2"
    mkdir -p "$app"
    # Tests, Composer-Cache und jede Art von settings.ini gehören nicht ins Paket.
    tar -C "$src" -c \
        --exclude='backend/tests' \
        --exclude='backend/.composer' \
        --exclude='backend/composer.phar' \
        --exclude='backend/config/settings.ini*' \
        --exclude='.gitignore' --exclude='.gitkeep' \
        backend dist version.json LICENSE THIRD_PARTY_LICENSES.md \
        | tar -x -C "$app"
    # tools/: nur, was zur Laufzeit gebraucht wird (Setup, Schema-Update, Läufer) —
    # keine Entwicklerwerkzeuge (Übersetzung, Git-Hooks, Versionszähler).
    install -d "$app/tools"
    find "$src/tools" -maxdepth 1 -type f \( -name '*.php' -o -name '*.sql' \) -exec install -m 644 {} "$app/tools/" \;
}
