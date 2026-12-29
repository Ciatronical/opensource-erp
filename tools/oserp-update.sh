#!/bin/bash
# tools/oserp-update.sh
# Programm-Update einer Installation aus dem Git-Repository: holt den neuesten
# Versions-Tag (125, 126, …), stellt den Arbeitsbaum auf diesen Stand und baut.
#
# Versions-Tags entstehen nur mit "tools/fix-ws.sh -v". Stände, die ohne -v
# gepusht wurden, tragen keinen Tag und kommen deshalb bei keiner Installation an.
#
# Angestoßen wird das Skript vom Knopf „Update“ in der Systemaktualisierung
# (backend/api/update/software.php). Der Webserver darf den Arbeitsbaum nicht
# anfassen (er gehört dem Besitzer der Installation, nicht www-data); er legt
# nur die Datei backend/tmp/update/request ab. Darauf wartet die systemd-Einheit
# install/oserp-update.path und startet dieses Skript unter dem Besitzer.
# Von Hand geht es genauso:
#     tools/oserp-update.sh
#
# Aufruf:  tools/oserp-update.sh [--check | --auto [--now]]
#   --check   nur melden, welche Version installiert und welche die neueste ist
#   --auto    automatischer Lauf: ruft der Zeitgeber install/oserp-update-auto.timer
#             jede Stunde. Das Skript tut nur etwas, wenn die Automatik in der
#             Systemaktualisierung eingeschaltet ist (backend/tmp/update/settings.json),
#             die eingestellte Stunde erreicht ist und es eine Version gibt, die
#             mindestens so viele Tage veröffentlicht ist wie die Wartezeit verlangt.
#             Danach aktualisiert es auch die Datenbanken (mit Sicherung).
#   --now     mit --auto: die Uhrzeit nicht abwarten (zum Ausprobieren)
#
# Der Stand des Laufs steht in backend/tmp/update/status.json (die Oberfläche
# fragt ihn ab), die Ausgaben stehen in backend/tmp/update/update.log.
#
# Sicherungen gegen Schaden:
#   - Geänderte versionierte Dateien: Abbruch, es wird nichts angefasst.
#   - Der Stand enthält Commits, die der Tag nicht kennt (Entwicklungsrechner,
#     eigene Anpassungen): Abbruch.
#   - Scheitert der Bau, kommen der alte Stand und die alte Oberfläche zurück.
#
# Die Datenbanken aktualisiert nach dem Knopf die Oberfläche (mit Sicherung).
# Der automatische Lauf ruft dafür tools/oserp-upstall.php unter dem Benutzer
# des Webservers; geht das nicht, holt es die nächste Anmeldung nach.
#
# Exit 0 = aktuell oder aktualisiert, 1 = Fehler.

set -u

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT" || exit 1

STATE_DIR="$ROOT/backend/tmp/update"
STATUS="$STATE_DIR/status.json"
LOG="$STATE_DIR/update.log"
REQUEST="$STATE_DIR/request"
DIST_BACKUP="$STATE_DIR/dist-vorher"

SETTINGS="$STATE_DIR/settings.json"

CHECK_ONLY=0
AUTO=0
NOW=0
for arg in "$@"; do
    case "$arg" in
        --check) CHECK_ONLY=1 ;;
        --auto)  AUTO=1 ;;
        --now)   NOW=1 ;;
        *) echo "Unbekannte Option: $arg" >&2; exit 1 ;;
    esac
done
TRIGGER=manual
[ $AUTO -eq 1 ] && TRIGGER=auto

# node über nvm und Werkzeuge im persönlichen Verzeichnis: systemd kennt die
# Pfade der Anmeldeshell nicht.
export PATH="$HOME/.local/bin:$PATH"
if ! command -v node >/dev/null 2>&1 && [ -s "$HOME/.nvm/nvm.sh" ]; then
    # shellcheck disable=SC1091
    . "$HOME/.nvm/nvm.sh" >/dev/null 2>&1
fi
export GIT_TERMINAL_PROMPT=0 GIT_PAGER=cat PAGER=cat

read_version() {
    grep -oE '"version"[[:space:]]*:[[:space:]]*[0-9]+' | grep -oE '[0-9]+$' | head -n1
}

json_escape() {
    printf '%s' "$1" | sed -e 's/\\/\\\\/g' -e 's/"/\\"/g' | tr '\n\t\r' '   '
}

FROM=""
TO=""
STARTED="$(date +%s)"

# write_status ZUSTAND SCHRITT [FEHLERCODE] [MELDUNG]
#   Zustand: running | done | failed      Schritt: fetch | check | checkout | dependencies | build | services | done
write_status() {
    local tmp="$STATUS.$$"
    {
        printf '{"state":"%s","step":"%s","code":"%s","message":"%s",' \
            "$1" "$2" "$(json_escape "${3:-}")" "$(json_escape "${4:-}")"
        printf '"trigger":"%s","from":%s,"to":%s,"started":%s,"updated":%s}\n' \
            "$TRIGGER" "${FROM:-null}" "${TO:-null}" "$STARTED" "$(date +%s)"
    } > "$tmp" && chmod 664 "$tmp" 2>/dev/null
    mv -f "$tmp" "$STATUS"
}

say() {
    echo "[$(date '+%H:%M:%S')] $*"
}

fail() {
    say "FEHLER ($1): $2"
    [ $CHECK_ONLY -eq 1 ] || write_status failed "${STEP:-check}" "$1" "$2"
    exit 1
}

# Höchster Versions-Tag (reine Zahl)
newest_tag() {
    git tag -l '[0-9]*' | grep -E '^[0-9]+$' | sort -n | tail -n1
}

# Höchster Versions-Tag, der mindestens $1 Tage alt ist. Maßgeblich ist der
# Zeitpunkt, zu dem der Tag gesetzt wurde (bei "fix-ws.sh -v" der Push).
settled_tag() {
    local grenze=$(( $(date +%s) - $1 * 86400 ))
    git for-each-ref --format='%(refname:short) %(creatordate:unix)' 'refs/tags/[0-9]*' \
        | awk -v grenze="$grenze" '$1 ~ /^[0-9]+$/ && $2 <= grenze { print $1 }' \
        | sort -n | tail -n1
}

# Zahl aus settings.json (eine Zeile je Wert, schreibt software.php)
setting_number() {
    grep -oE "\"$1\"[[:space:]]*:[[:space:]]*[0-9]+" "$SETTINGS" 2>/dev/null | grep -oE '[0-9]+$' | head -n1
}

git rev-parse --show-toplevel >/dev/null 2>&1 || { echo "Kein Git-Repository: $ROOT" >&2; exit 1; }

if [ $CHECK_ONLY -eq 1 ]; then
    git fetch --quiet --tags origin || { echo "git fetch ist fehlgeschlagen" >&2; exit 1; }
    echo "installiert: $(read_version < version.json)"
    echo "neuester Tag: $(newest_tag)"
    exit 0
fi

mkdir -p "$STATE_DIR" && chmod 777 "$STATE_DIR" 2>/dev/null

# ── Automatischer Lauf: erst prüfen, ob überhaupt etwas zu tun ist ──
# Bis hierher bleibt der Stand des letzten Laufs (status.json) unberührt.
AUTO_TAG=""
if [ $AUTO -eq 1 ]; then
    # Lebenszeichen: daran erkennt die Oberfläche, dass der Zeitgeber läuft
    touch "$STATE_DIR/auto.seen" 2>/dev/null
    grep -qE '"auto"[[:space:]]*:[[:space:]]*true' "$SETTINGS" 2>/dev/null || exit 0
    HOUR="$(setting_number hour)"; HOUR="${HOUR:-3}"
    DELAY="$(setting_number delay_days)"; DELAY="${DELAY:-3}"
    if [ $NOW -eq 0 ] && [ "$((10#$(date +%H)))" -ne "$HOUR" ]; then
        exit 0
    fi
    # Läuft gerade ein Update (Knopf), kommt die Automatik morgen wieder
    [ -e "$REQUEST" ] && exit 0
    git fetch --quiet --tags origin || exit 0
    AUTO_TAG="$(settled_tag "$DELAY")"
    INSTALLED="$(read_version < version.json)"
    if [ -z "$AUTO_TAG" ] || [ -z "$INSTALLED" ] || [ "$AUTO_TAG" -le "$INSTALLED" ]; then
        exit 0
    fi
fi

# Nur ein Lauf zur selben Zeit
exec 9> "$STATE_DIR/lock"
if ! flock -n 9; then
    echo "Ein Update läuft bereits." >&2
    [ $AUTO -eq 1 ] || rm -f "$REQUEST"
    exit 1
fi
# Der Auftrag ist angenommen — die Datei muss weg, sonst startet systemd erneut
[ $AUTO -eq 1 ] || rm -f "$REQUEST"

# Ab hier steht alles im Protokoll (und zusätzlich im Terminal, falls eines da ist)
if [ -t 1 ]; then
    exec > >(tee "$LOG") 2>&1
else
    exec > "$LOG" 2>&1
fi
chmod 664 "$LOG" 2>/dev/null

FROM="$(read_version < version.json)"
if [ $AUTO -eq 1 ]; then
    say "Automatisches Update von Version ${FROM:-?} in $ROOT (Wartezeit $DELAY Tage)"
else
    say "Update von Version ${FROM:-?} in $ROOT"
fi

# ── 1. Tags holen ──
STEP=fetch
write_status running fetch
git fetch --tags origin || fail FETCH_FAILED "git fetch ist fehlgeschlagen (Netzwerk oder Zugang zum Repository)."

if [ $AUTO -eq 1 ]; then
    # Nicht der neueste Tag, sondern der neueste, der die Wartezeit hinter sich hat
    TAG="$AUTO_TAG"
    TO="$TAG"
    say "Version $TAG ist seit mindestens $DELAY Tagen veröffentlicht (neuester Tag: $(newest_tag))"
else
    TAG="$(newest_tag)"
    [ -n "$TAG" ] || fail NO_TAG "Im Repository gibt es keinen Versions-Tag."
    TO="$TAG"
    say "Neuester Versions-Tag: $TAG"
fi

# ── 2. Prüfen ──
STEP=check
write_status running check
OLD_SHA="$(git rev-parse HEAD)"
TAG_SHA="$(git rev-parse --verify --quiet "refs/tags/$TAG^{commit}")" || fail NO_TAG "Der Tag $TAG lässt sich nicht auflösen."

if [ "$OLD_SHA" = "$TAG_SHA" ]; then
    say "Der Stand ist bereits Version $TAG."
    write_status done done
    exit 0
fi

if git merge-base --is-ancestor "$TAG_SHA" "$OLD_SHA"; then
    # Der Arbeitsbaum ist schon weiter als der neueste Tag (git pull von Hand)
    say "Der Stand ist neuer als Version $TAG — nichts zu tun."
    TO="$FROM"
    write_status done done
    exit 0
fi

CHANGED="$(git status --porcelain --untracked-files=no)"
if [ -n "$CHANGED" ]; then
    echo "$CHANGED"
    fail LOCAL_CHANGES "$(echo "$CHANGED" | awk '{print $2}' | head -n 8 | tr '\n' ' ')"
fi

if ! git merge-base --is-ancestor "$OLD_SHA" "$TAG_SHA"; then
    fail DIVERGED "Der Stand enthält Commits, die Version $TAG nicht kennt."
fi

# ── 3. Auf den Tag stellen ──
STEP=checkout
write_status running checkout
BRANCH="$(git symbolic-ref --quiet --short HEAD 2>/dev/null || true)"
if [ -n "$BRANCH" ]; then
    # Der Zweig bleibt ausgecheckt und rückt auf den Tag vor — ein späteres
    # "git pull" von Hand funktioniert damit weiter.
    git merge --ff-only "$TAG" || fail CHECKOUT_FAILED "Der Stand ließ sich nicht auf Version $TAG stellen."
else
    git checkout --detach "$TAG" || fail CHECKOUT_FAILED "Der Stand ließ sich nicht auf Version $TAG stellen."
fi
say "Arbeitsbaum steht auf Version $TAG ($(git rev-parse --short HEAD))"

# Zurück auf den alten Stand, wenn danach etwas scheitert
rollback() {
    say "Stelle den alten Stand wieder her ..."
    if [ -n "$BRANCH" ]; then
        git reset --hard "$OLD_SHA"
    else
        git checkout --detach "$OLD_SHA"
    fi
    if [ -d "$DIST_BACKUP" ]; then
        rm -rf "$ROOT/dist" && mv "$DIST_BACKUP" "$ROOT/dist"
        say "Alte Oberfläche wiederhergestellt."
    fi
}

changed_between() {
    ! git diff --quiet "$OLD_SHA" "$TAG_SHA" -- "$@"
}

# ── 4. Abhängigkeiten ──
STEP=dependencies
write_status running dependencies
if [ ! -d node_modules ] || changed_between package.json package-lock.json; then
    say "npm ci ..."
    # ci statt install: package-lock.json bleibt unverändert, sonst wäre der
    # Arbeitsbaum beim nächsten Update „geändert“.
    npm ci --no-audit --no-fund || { rollback; fail BUILD_FAILED "npm ci ist fehlgeschlagen."; }
fi
if [ -f backend/composer.json ] && { [ ! -d backend/vendor ] || changed_between backend/composer.json backend/composer.lock; }; then
    say "composer install ..."
    if command -v composer >/dev/null 2>&1; then
        (cd backend && composer install --no-interaction --no-dev --optimize-autoloader)
    elif [ -f backend/composer.phar ]; then
        (cd backend && php composer.phar install --no-interaction --no-dev --optimize-autoloader)
    else
        false
    fi || { rollback; fail BUILD_FAILED "composer install ist fehlgeschlagen."; }
fi
if [ -f backend/sse/package.json ] && { [ ! -d backend/sse/node_modules ] || changed_between backend/sse/package.json backend/sse/package-lock.json; }; then
    say "npm ci (SSE-Server) ..."
    (cd backend/sse && npm ci --omit=dev --no-audit --no-fund) || { rollback; fail BUILD_FAILED "npm ci für den SSE-Server ist fehlgeschlagen."; }
fi

# ── 5. Oberfläche bauen ──
STEP=build
write_status running build
# Vite leert dist/ zu Beginn — die alte Oberfläche bleibt als Kopie, bis die neue steht
rm -rf "$DIST_BACKUP"
[ -d dist ] && cp -a dist "$DIST_BACKUP"
say "npm run build ..."
if ! npm run build; then
    rollback
    fail BUILD_FAILED "Der Bau der Oberfläche ist fehlgeschlagen. Der alte Stand ist wiederhergestellt."
fi
if [ ! -f dist/index.html ]; then
    rollback
    fail BUILD_FAILED "Nach dem Bau fehlt dist/index.html. Der alte Stand ist wiederhergestellt."
fi
rm -rf "$DIST_BACKUP"
find dist -type d -exec chmod 775 {} \; 2>/dev/null
find dist -type f -exec chmod 664 {} \; 2>/dev/null

# ── 6. Dienste ──
# Der SSE-Server lädt seinen Code nur beim Start. Neustart nach Möglichkeit:
# als Benutzerdienst, sonst als Systemdienst über sudo ohne Kennwort.
STEP=services
write_status running services
if changed_between backend/sse; then
    [ -z "${XDG_RUNTIME_DIR:-}" ] && [ -d "/run/user/$(id -u)" ] && export XDG_RUNTIME_DIR="/run/user/$(id -u)"
    if systemctl --user is-active --quiet oserp-sse.service 2>/dev/null; then
        systemctl --user restart oserp-sse.service && say "SSE-Server neu gestartet (Benutzerdienst)."
    elif sudo -n systemctl restart oserp-sse.service 2>/dev/null; then
        say "SSE-Server neu gestartet (Systemdienst)."
    else
        say "HINWEIS: Der SSE-Server wurde geändert, ließ sich aber nicht neu starten."
        say "         Bitte von Hand: sudo systemctl restart oserp-sse"
    fi
fi

# ── 7. Datenbanken (nur automatischer Lauf) ──
# Nach dem Knopf erledigt das die Oberfläche. Nachts ist niemand angemeldet,
# also hier: Sicherung und Schema-Update aller Datenbanken. Das muss unter dem
# Benutzer des Webservers laufen, sonst gehören ihm Sicherungen und
# Sperrdateien nicht mehr. Wer das ist, zeigt der Besitzer von settings.json.
NOTE=""
if [ $AUTO -eq 1 ]; then
    STEP=database
    write_status running database
    WEB_USER="$(stat -c %U "$SETTINGS" 2>/dev/null)"
    # PHP des Systems mit festem Pfad — so steht es auch in der sudoers-Regel
    SYSTEM_PHP=/usr/bin/php
    [ -x "$SYSTEM_PHP" ] || SYSTEM_PHP=/usr/local/bin/php
    if [ -n "$WEB_USER" ] && [ "$WEB_USER" = "$(id -un)" ]; then
        say "Datenbanken aktualisieren ..."
        php tools/oserp-upstall.php || NOTE=SCHEMA_FAILED
    elif [ -n "$WEB_USER" ] && sudo -n -l -u "$WEB_USER" "$SYSTEM_PHP" "$ROOT/tools/oserp-upstall.php" >/dev/null 2>&1; then
        # Genau dieser Aufruf steht in /etc/sudoers.d/oserp-update (install.sh --only update)
        say "Datenbanken aktualisieren (als $WEB_USER) ..."
        sudo -n -u "$WEB_USER" "$SYSTEM_PHP" "$ROOT/tools/oserp-upstall.php" || NOTE=SCHEMA_FAILED
    else
        say "HINWEIS: Die Datenbanken aktualisiert die nächste Anmeldung"
        say "         (kein sudo ohne Kennwort für den Benutzer des Webservers — einmalig: install/install.sh --only update)."
        NOTE=SCHEMA_LATER
    fi
    [ "$NOTE" = SCHEMA_FAILED ] && say "FEHLER: Das Schema-Update ist fehlgeschlagen — die nächste Anmeldung versucht es erneut."
fi

say "Version $TAG ist installiert."
write_status done done "$NOTE"
exit 0
