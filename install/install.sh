#!/usr/bin/env bash
# =============================================================================
#  OpensourceERP — Vollständiger Installer für eine frische Maschine
# =============================================================================
#  Richtet den kompletten Stack idempotent ein:
#    Systempakete · PHP-FPM · Node-Build · PostgreSQL · Apache · Portfreigabe
#    · HTTPS (Let's Encrypt) · SSE · Whisper · Ollama (lokaler LLM) · ANPR
#    · Kameras (go2rtc + Monitor) · Cronjobs · DynDNS · Asterisk-Telefonie
#    (Gerüst) · Borg-Backup (storage_backup-Skripte, Zugang wird abgefragt)
#
#  ERREICHBARKEIT VON AUSSEN (z. B. http://isolierglas.spdns.de):
#    Der öffentliche Hostname kommt aus OSERP_SERVER_NAME oder — wenn DynDNS
#    schon eingerichtet ist (install/dyndns-standalone.sh) — aus
#    /etc/oserp/dyndns.conf. Er landet als ServerName im vHost. Der Schritt
#    "portforward" versucht die Freigabe von 80/443 per UPnP am Router, der
#    Schritt "tls" holt ein Let's-Encrypt-Zertifikat. Beides geht NUR, wenn
#    der Router Port 80 an diese Maschine weiterleitet — der Installer prüft
#    das und sagt bei Bedarf genau, was in der FRITZ!Box einzutragen ist.
#
#  OSERP läuft OHNE kivitendo: Auth-Datenbank, Administrator und erste Firma
#  legt der Setup-Assistent im Browser an (http://<host>/setup) — oder, für
#  unbeaufsichtigte Installationen, tools/oserp-setup.php über Umgebungs-
#  variablen (siehe Schritt "database"). kivitendo bleibt optional
#  (OSERP_WITH_KIVITENDO=1 bzw. --only kivitendo).
#
#  GRUNDSÄTZE (siehe CLAUDE.md / feedback):
#    - KEINE hardcodierten Versionen. PHP-Version/-Socket werden zur Laufzeit
#      erkannt, Pfad/User aus der Umgebung abgeleitet.
#    - Idempotent: mehrfach ausführbar, prüft vor jedem Schritt.
#    - Modular: einzelne Schritte per --only / --skip steuerbar.
#
#  Aufruf:
#    ./install/install.sh                 # alle Schritte
#    ./install/install.sh --list          # Schritte auflisten
#    ./install/install.sh --only apache,sse
#    ./install/install.sh --skip cameras,anpr,asterisk,borg
#    OSERP_USER=work OLLAMA_MODEL=qwen2.5:7b ./install/install.sh
#    OSERP_SERVER_NAME=firma.spdns.de OSERP_TLS_EMAIL=admin@firma.de ./install/install.sh
#    # unbeaufsichtigt inkl. Auth-DB, Administrator und erster Firma:
#    OSERP_DB_PASSWORD=geheim OSERP_ADMIN_LOGIN=admin OSERP_ADMIN_PASSWORD='Start123!' \
#      OSERP_COMPANY_NAME='Muster GmbH' OSERP_SKR=skr03 ./install/install.sh
#
#  Das Script wird als der Benutzer ausgeführt, der OSERP betreibt (NICHT root)
#  und nutzt für Systemteile `sudo`. In der Test-VM siehe install/test-vm.sh.
# =============================================================================
set -Eeuo pipefail

# --------------------------------------------------------------------------
#  Pfade / Basisvariablen
# --------------------------------------------------------------------------
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
OSERP_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"

# Betriebs-User: Eigentümer des Repos, sonst der aufrufende User
OSERP_USER="${OSERP_USER:-$(stat -c '%U' "$OSERP_ROOT")}"
OSERP_HOME="$(getent passwd "$OSERP_USER" | cut -d: -f6)"
OSERP_HOME="${OSERP_HOME:-/home/$OSERP_USER}"

# Node-Major (nodesource). Vite 7 braucht >= 20.19; Projekt läuft auf 26.
NODE_MAJOR="${NODE_MAJOR:-26}"
# Modell, das Ollama nach der Installation vorlädt (überschreibbar).
OLLAMA_MODEL="${OLLAMA_MODEL:-qwen2.5:7b}"
# Externer kivitendo-Installer.
KIVI_INSTALLER_REPO="${KIVI_INSTALLER_REPO:-https://github.com/Ciatronical/install-kivitendo}"
# Öffentlicher Hostname (ServerName im vHost, Let's Encrypt). Leer = aus
# /etc/oserp/dyndns.conf übernehmen, sonst "localhost" (nur LAN).
OSERP_SERVER_NAME="${OSERP_SERVER_NAME:-}"
# Mailadresse für Let's Encrypt (Ablauf-Warnungen); leer = ohne Mail registrieren.
OSERP_TLS_EMAIL="${OSERP_TLS_EMAIL:-}"
# Öffentliche IPv4 ermitteln (gleiche Quellen wie der DynDNS-Updater).
CHECKIP_URLS="${CHECKIP_URLS:-https://checkip4.spdyn.de/ https://ipv4.icanhazip.com https://api.ipify.org}"
DYNDNS_CONF=/etc/oserp/dyndns.conf

# --------------------------------------------------------------------------
#  Ausgabe
# --------------------------------------------------------------------------
if [[ -t 1 ]]; then
    RED=$'\033[0;31m'; GREEN=$'\033[0;32m'; YELLOW=$'\033[1;33m'
    BLUE=$'\033[0;34m'; BOLD=$'\033[1m'; NC=$'\033[0m'
else
    RED=; GREEN=; YELLOW=; BLUE=; BOLD=; NC=
fi
info()    { echo "${BLUE}[INFO]${NC}  $*"; }
ok()      { echo "${GREEN}[OK]${NC}    $*"; }
warn()    { echo "${YELLOW}[WARN]${NC}  $*"; }
err()     { echo "${RED}[FEHLER]${NC} $*" >&2; }
step()    { echo; echo "${BOLD}=== $* ===${NC}"; }
todo()    { echo "${YELLOW}[TODO]${NC}  $*"; }

trap 'err "Abbruch in Zeile $LINENO (letztes Kommando: $BASH_COMMAND)"' ERR

as_user() { sudo -u "$OSERP_USER" -H bash -lc "$*"; }

# --------------------------------------------------------------------------
#  Schrittsteuerung
# --------------------------------------------------------------------------
ALL_STEPS=(packages php_fpm node_build database config permissions apache \
           portforward tls sse update emaileingang whisper fsscanner fseingang ollama anpr go2rtc camera_monitor \
           camera_sudoers cron dyndns asterisk auftragsbestaetigung borg kivitendo healthcheck)

declare -A STEP_DESC=(
  [packages]="Systempakete via apt (Apache, PostgreSQL, PHP, Node, LaTeX, ffmpeg, borg, asterisk ...)"
  [php_fpm]="PHP-FPM-Socket erkennen, FPM aktivieren, PHP-Grenzen (128M) setzen, Apache-Defines schreiben"
  [node_build]="npm install + Vue-Build + SSE-Deps + Composer"
  [database]="PostgreSQL-Rolle mit Passwort vorbereiten (Setup-Assistent bzw. unbeaufsichtigtes Setup)"
  [config]="settings.ini: vorhandene respektieren, sonst per Setup-Assistent/CLI anlegen"
  [permissions]="Verzeichnisrechte für Webserver setzen"
  [apache]="Apache-Module, vHost (ServerName = öffentlicher Hostname), Reload"
  [portforward]="Ports 80/443 am Router per UPnP freigeben (sonst Anleitung für die FRITZ!Box)"
  [tls]="HTTPS: Let's-Encrypt-Zertifikat per certbot (nur mit öffentlichem Hostname)"
  [sse]="SSE-Echtzeitserver als systemd-Dienst"
  [update]="Programm-Update per Knopf und automatisch: systemd-Einheiten, die das Update unter dem Besitzer ausführen"
  [emaileingang]="E-Mail-Eingang: neue E-Mails per IMAP IDLE live in die Kontakthistorie melden (systemd-Dienst)"
  [auftragsbestaetigung]="Auftragsbestätigung: Zusagen/Absagen in Anrufen, WhatsApp und E-Mails per KI erkennen (systemd-Dienst)"
  [whisper]="Whisper-Transkription (venv) als systemd-Dienst"
  [fsscanner]="Eigener Fahrzeugscheinscanner (venv, RapidOCR) als systemd-Dienst"
  [fseingang]="Fahrzeugschein-Eingang: Eingangsverzeichnisse der Mandanten überwachen (inotify) als systemd-Dienst"
  [ollama]="Lokaler LLM (Ollama) + Modell vorladen"
  [anpr]="Kennzeichenerkennung (Python-venv) als systemd-Dienst"
  [go2rtc]="go2rtc Stream-Server als systemd-Dienst"
  [camera_monitor]="Kamera-Objekterkennung als systemd-Dienst"
  [camera_sudoers]="sudoers-Regel damit die UI die Kameradienste steuern darf"
  [cron]="Cronjobs (WhatsApp-Reminder, eBay, Shop, Nachbuchen, asanetwork ...)"
  [dyndns]="DynDNS-Updater + systemd-Timer (Zugang in /etc/oserp/dyndns.conf)"
  [asterisk]="Asterisk/CRMTI-Telefonie (Paket + Konfig-Gerüst)"
  [borg]="Borg-Backup zur Storage Box (install/storage_backup, fragt Zugang ab, backup.env bleibt erhalten)"
  [kivitendo]="kivitendo via externem Installer (optional, nur mit OSERP_WITH_KIVITENDO=1)"
  [healthcheck]="Abschluss-Checks aller Dienste"
)

SELECTED=("${ALL_STEPS[@]}")
ONLY_MODE=0

usage() {
    echo "OpensourceERP Installer"
    echo "  --list            Schritte auflisten und beenden"
    echo "  --only a,b,c      nur diese Schritte"
    echo "  --skip a,b,c      diese Schritte auslassen"
    echo "  -h|--help         diese Hilfe"
}
list_steps() {
    echo "${BOLD}Verfügbare Schritte:${NC}"
    for s in "${ALL_STEPS[@]}"; do printf "  %-16s %s\n" "$s" "${STEP_DESC[$s]:-}"; done
}
contains() { local n="$1"; shift; for x in "$@"; do [[ "$x" == "$n" ]] && return 0; done; return 1; }

while [[ $# -gt 0 ]]; do
    case "$1" in
        --list) list_steps; exit 0 ;;
        --only) IFS=',' read -r -a SELECTED <<< "$2"; ONLY_MODE=1; shift 2 ;;
        --skip) IFS=',' read -r -a _sk <<< "$2"; shift 2
                _new=(); for s in "${ALL_STEPS[@]}"; do contains "$s" "${_sk[@]}" || _new+=("$s"); done
                SELECTED=("${_new[@]}") ;;
        -h|--help) usage; exit 0 ;;
        *) err "Unbekannte Option: $1"; usage; exit 1 ;;
    esac
done

want() { contains "$1" "${SELECTED[@]}"; }

# --------------------------------------------------------------------------
#  Preflight
# --------------------------------------------------------------------------
step "Preflight"
if [[ "$(id -u)" -eq 0 ]]; then
    err "Bitte NICHT als root ausführen. Als Betriebs-User starten (Script nutzt sudo)."
    exit 1
fi
# "sudo -n true" zuerst: bei NOPASSWD-sudo (bzw. nicht-interaktiven Läufen ohne
# TTY) verlangt "sudo -v" trotzdem ein Passwort und bricht ab, obwohl sudo
# einwandfrei funktioniert. Erst wenn das fehlschlägt, interaktiv nachfragen.
if ! sudo -n true 2>/dev/null && ! sudo -v; then
    err "sudo wird benötigt."
    exit 1
fi
if [[ ! -f /etc/os-release ]]; then err "Unbekanntes OS (kein /etc/os-release)."; exit 1; fi
. /etc/os-release
info "OS:          ${PRETTY_NAME:-$ID}"
info "OSERP_ROOT:  $OSERP_ROOT"
info "OSERP_USER:  $OSERP_USER  (HOME=$OSERP_HOME)"
# Öffentlicher Hostname: explizit > DynDNS-Config (root, 0600) > localhost
if [[ -z "$OSERP_SERVER_NAME" ]]; then
    OSERP_SERVER_NAME="$(sudo grep -oP '(?<=^DYNDNS_HOST=).*' "$DYNDNS_CONF" 2>/dev/null | tr -d '[:space:]' || true)"
    [[ -n "$OSERP_SERVER_NAME" && "$OSERP_SERVER_NAME" != *BITTE-EINTRAGEN* ]] || OSERP_SERVER_NAME=localhost
fi
if [[ "$OSERP_SERVER_NAME" == localhost ]]; then
    info "ServerName:  localhost (nur LAN — für Zugriff von außen OSERP_SERVER_NAME setzen oder DynDNS einrichten)"
else
    info "ServerName:  $OSERP_SERVER_NAME"
fi
info "Schritte:    ${SELECTED[*]}"

# =============================================================================
#  SCHRITT: packages
# =============================================================================
install_packages() {
    step "Systempakete"
    sudo apt-get update -y

    # Node.js via NodeSource (versionsunabhängig über NODE_MAJOR).
    # Entscheidend ist das SYSTEM-Node (/usr/bin/node), nicht das aus PATH: ein
    # nvm-Node im Home des Users ist für sudo (secure_path), cron und systemd
    # unsichtbar. Ohne diese Prüfung landete hier Ubuntus nodejs 12 ohne npm
    # und der Build brach mit "npm: Befehl nicht gefunden" ab.
    local sys_node_major=0
    if [[ -x /usr/bin/node ]]; then
        sys_node_major="$(/usr/bin/node -v 2>/dev/null | sed 's/v\([0-9]*\).*/\1/')"
    fi
    if [[ "${sys_node_major:-0}" -lt 20 ]]; then
        info "System-Node fehlt oder ist zu alt (${sys_node_major:-0}) — Node ${NODE_MAJOR}.x via NodeSource einrichten"
        curl -fsSL "https://deb.nodesource.com/setup_${NODE_MAJOR}.x" | sudo -E bash -
    fi

    # PHP: KEINE feste Version im Script. Ist schon ein php-CLI da, werden die
    # Pakete GENAU für dessen Version installiert (php8.3-fpm, php8.3-bcmath ...).
    # Die generischen Meta-Pakete (php-fpm, php-bcmath) zeigen nämlich auf die
    # NEUESTE verfügbare Version des Repos (mit sury-PPA z. B. 8.4), nicht auf
    # die, die "php" auf der Kommandozeile ist — dann fehlen dem FPM der CLI-
    # Version Module wie bcmath. Nur ohne vorhandenes php greift der Distro-Default.
    local php_pfx=php
    if command -v php >/dev/null; then
        php_pfx="php$(php -r 'echo PHP_MAJOR_VERSION.".".PHP_MINOR_VERSION;')"
        info "Vorhandenes PHP erkannt — Pakete für $php_pfx"
    fi
    local pkgs=(
        apache2
        postgresql postgresql-contrib
        "$php_pfx" "$php_pfx"-fpm "$php_pfx"-cli "$php_pfx"-pgsql "$php_pfx"-mbstring
        "$php_pfx"-xml "$php_pfx"-curl "$php_pfx"-intl "$php_pfx"-zip "$php_pfx"-gd
        "$php_pfx"-bcmath
        composer
        nodejs
        git curl unzip
        python3 python3-venv python3-full
        ffmpeg
        poppler-utils   # pdftoppm: PDF-Uploads im Fahrzeugscheinscanner
        # Druck (siehe reference_print_latex_dependency): LaTeX inkl. deutsch + CUPS.
        # Pakete explizit, damit die Druckvorlagen (backend/templates/*) alle .sty/.cls
        # finden — nicht auf transitive Abhaengigkeiten des texlive-Metapakets verlassen:
        #   latex-base: graphicx,ifthen,latexsym,url,textcomp,longtable,tabularx,inputenc,fontenc
        #   latex-recommended: koma-script (scrartcl, scrlayer-scrpage), xcolor, colortbl, ulem, hyperref
        #   latex-extra: eurosym, wallpaper, substr, xstring, lastpage
        #   pictures: xy (xypic), qrcode   · fonts-recommended: lmodern   · lang-german: german.sty
        # latexmk ist PFLICHT: das Druck-Backend (backend/api/print) ruft /usr/bin/latexmk auf;
        # fehlt es -> PDF_ERROR "LaTeX compilation failed (exit code 127): latexmk not found".
        # qrencode: der GiroCode/EPC-QR auf Rechnungen wird per qrencode erzeugt (print.php).
        texlive texlive-latex-base texlive-latex-recommended texlive-latex-extra \
        texlive-fonts-recommended texlive-pictures texlive-lang-german texlive-plain-generic \
        latexmk qrencode cups
        # Backup / Telefonie
        borgbackup
        # kivitendo-Basis (der externe Installer ergänzt den Rest)
        perl
    )
    info "apt install: ${pkgs[*]}"
    sudo DEBIAN_FRONTEND=noninteractive apt-get install -y "${pkgs[@]}"
    ok "Systempakete installiert"
}

# =============================================================================
#  SCHRITT: php_fpm  — Socket erkennen, Defines für Apache schreiben
# =============================================================================
detect_php_fpm_socket() {
    # Socket der PHP-Version, die auch "php" auf der Kommandozeile ist. Liegen
    # mehrere FPM-Sockets in /run/php (Altlasten wie php7.4 neben php8.3), darf
    # NICHT der alphabetisch erste gewinnen — der gehört sonst zur alten Version
    # ohne die benötigten Module. Existiert der passende Socket (noch) nicht,
    # wird der Pfad trotzdem aus der Version abgeleitet; der FPM-Dienst wird
    # in setup_php_fpm ohnehin gestartet.
    local ver sock
    ver="$(php -r 'echo PHP_MAJOR_VERSION.".".PHP_MINOR_VERSION;')"
    sock="/run/php/php${ver}-fpm.sock"
    if [[ ! -S "$sock" ]]; then
        local any
        any="$(ls -1 /run/php/php*-fpm.sock 2>/dev/null | sort -V | tail -n1 || true)"
        [[ -n "$any" ]] && warn "Kein Socket für PHP $ver gefunden, vorhanden ist nur $any — Dienst php${ver}-fpm wird gestartet" >&2
    fi
    echo "$sock"
}
setup_php_fpm() {
    step "PHP-FPM"
    local ver sock svc
    ver="$(php -r 'echo PHP_MAJOR_VERSION.".".PHP_MINOR_VERSION;')"
    svc="php${ver}-fpm"
    sock="$(detect_php_fpm_socket)"
    info "PHP $ver — FPM-Dienst $svc — Socket $sock"
    write_php_limits "$ver"
    sudo systemctl enable --now "$svc"
    sudo systemctl restart "$svc"

    write_apache_defines "$sock"
}

# PHP-Grenzen für Datei-Anhänge: E-Mail-Anhänge, Belegfotos und Importe kommen
# als Base64 im JSON-Request an. Die Debian-Vorgabe post_max_size = 8M würde
# größere Anfragen kommentarlos verwerfen. memory_limit muss mitwachsen: der
# Request liegt als Rohtext, als json_decode-Ergebnis und beim E-Mail-Versand
# noch einmal als MIME-Nachricht im Speicher (gut das Dreifache der Anfrage).
# Eigene Datei in conf.d, damit Paket-Updates der php.ini sie nicht überschreiben.
write_php_limits() {
    local ver="$1" ini="/etc/php/$ver/fpm/conf.d/90-oserp.ini"
    sudo tee "$ini" >/dev/null <<EOF
; OSERP: Obergrenze für Anfragen mit Datei-Anhängen (install.sh, Schritt php_fpm)
post_max_size = 128M
upload_max_filesize = 128M
memory_limit = 512M
EOF
    info "PHP-Grenzen geschrieben: $ini (post_max_size/upload_max_filesize 128M, memory_limit 512M)"
}

# Apache-Defines (versions-/pfadunabhängig) — einzige Quelle von Socket, Pfad
# und öffentlichem Hostnamen. "Define OSERP_TLS" bleibt erhalten, wenn schon
# ein Zertifikat vorhanden ist (Schritt tls), damit ein erneuter php_fpm-Lauf
# HTTPS nicht abschaltet.
APACHE_DEFINES=/etc/apache2/conf-available/oserp-defines.conf
write_apache_defines() {
    local sock="$1" tls_line=""
    # /etc/letsencrypt/live ist root-only (0700): Test braucht sudo, sonst
    # würde ein erneuter Lauf HTTPS stillschweigend abschalten.
    if sudo test -f "/etc/letsencrypt/live/$OSERP_SERVER_NAME/fullchain.pem"; then
        tls_line="Define OSERP_TLS"
    fi
    sudo tee "$APACHE_DEFINES" >/dev/null <<EOF
# Automatisch erzeugt von install/install.sh — NICHT von Hand editieren.
# Wird vom vHost install/apacheOpensourceErp.conf referenziert.
Define OSERP_ROOT ${OSERP_ROOT}
Define OSERP_PHP_FPM ${sock}
Define OSERP_SERVER_NAME ${OSERP_SERVER_NAME}
${tls_line}
EOF
    ok "Apache-Defines geschrieben: $APACHE_DEFINES (ServerName $OSERP_SERVER_NAME${tls_line:+, HTTPS aktiv})"
}

# =============================================================================
#  SCHRITT: node_build  — Frontend bauen (nutzt scripts/built.sh-Logik)
# =============================================================================
node_build() {
    step "Build (npm / vite / sse / composer)"
    # Vorab prüfen, was der Betriebs-User unter sudo wirklich sieht (secure_path,
    # kein nvm): klare Meldung statt "npm: Befehl nicht gefunden" mitten im Build.
    local nv major
    nv="$(as_user 'command -v npm >/dev/null && node -v' 2>/dev/null || true)"
    major="${nv#v}"; major="${major%%.*}"
    if [[ ! "$major" =~ ^[0-9]+$ ]] || (( major < 20 )); then
        err "Für '$OSERP_USER' ist unter sudo kein npm/node >= 20 erreichbar (gefunden: '${nv:-nichts}')"
        err "  Bitte zuerst: ./install/install.sh --only packages  (richtet NodeSource ein)"
        return 1
    fi
    ok "Node $nv mit npm im Systempfad"
    as_user "cd '$OSERP_ROOT' && npm install"
    # composer MUSS vor dem Vite-Build laufen: der API-Health-Check im Build
    # prüft die require-Pfade der PHP-Dateien und bricht ab, solange
    # backend/vendor/ (autoload.php, setasign/fpdf) fehlt.
    if [[ -f "$OSERP_ROOT/backend/composer.json" ]]; then
        as_user "cd '$OSERP_ROOT/backend' && composer install --no-interaction --no-dev --optimize-autoloader"
    fi
    as_user "cd '$OSERP_ROOT' && npm run build"
    as_user "cd '$OSERP_ROOT/backend/sse' && npm install --omit=dev"
    ok "Build fertig ($(cat "$OSERP_ROOT/dist/build-id.txt" 2>/dev/null || echo 'build-id unbekannt'))"
}

# =============================================================================
#  SCHRITT: database  — PostgreSQL-Rolle vorbereiten
# =============================================================================
#  Ubuntu-PostgreSQL erlaubt TCP-Anmeldungen nur mit Passwort. OSERP (PHP/PDO)
#  verbindet sich über TCP — die Rolle "postgres" braucht deshalb eines.
#  OSERP_DB_PASSWORD  vorgegebenes Passwort, sonst wird eines erzeugt und in
#                     $OSERP_HOME/.oserp-db-password (0600) hinterlegt, damit
#                     es im Setup-Assistenten eingegeben werden kann.
#  OSERP_DB_USER      Rolle (Standard: postgres)
#
#  Läuft auf der Maschine schon ein kivitendo mit derselben Rolle, ist DESSEN
#  Passwort (kivitendo.conf) die Wahrheit: es wird übernommen, nicht ersetzt.
#  Sonst verliert das noch produktive kivitendo den Datenbankzugang, und der
#  Setup-Assistent (füllt aus kivitendo.conf vor) scheitert mit "password
#  authentication failed". Reihenfolge: OSERP_DB_PASSWORD > kivitendo.conf >
#  $OSERP_HOME/.oserp-db-password > neu erzeugen.
kivitendo_db_password() {   # $1 = Rolle; gibt das Passwort aus, wenn kivitendo dieselbe Rolle nutzt
    local f sect u p
    for f in /var/www/kivitendo-erp/config/kivitendo.conf "$OSERP_HOME/kivitendo-erp/config/kivitendo.conf"; do
        sudo test -r "$f" || continue
        sect="$(sudo sed -n '/^\[authentication\/database\]/,/^\[/p' "$f")"
        u="$(awk -F'= *' '/^user/{print $2}' <<<"$sect" | tr -d ' \r')"
        p="$(awk -F'= *' '/^password/{print $2}' <<<"$sect" | tr -d ' \r')"
        if [[ "$u" == "$1" && -n "$p" ]]; then
            echo "$p"
            return 0
        fi
    done
    return 1
}
setup_database() {
    step "PostgreSQL-Rolle"
    sudo systemctl enable --now postgresql
    local role="${OSERP_DB_USER:-postgres}"
    local pwfile="$OSERP_HOME/.oserp-db-password"
    local kpw
    if [[ -z "${OSERP_DB_PASSWORD:-}" ]]; then
        if kpw="$(kivitendo_db_password "$role")"; then
            OSERP_DB_PASSWORD="$kpw"
            ok "kivitendo gefunden — Passwort der Rolle '$role' aus kivitendo.conf übernommen (kivitendo bleibt lauffähig)"
            ( umask 077; printf '%s\n' "$OSERP_DB_PASSWORD" > "$pwfile" )
            sudo chown "$OSERP_USER" "$pwfile"
        elif [[ -f "$pwfile" ]]; then
            OSERP_DB_PASSWORD="$(cat "$pwfile")"
            ok "Vorhandenes Datenbank-Passwort aus $pwfile übernommen"
        else
            # Kein "tr </dev/urandom | head -c": head schließt die Pipe, tr stirbt
            # mit SIGPIPE (141) und pipefail bricht den Installer ab. Endliche
            # Eingabe (64 Bytes) -> base64 -> nur Buchstaben/Ziffern -> kürzen.
            OSERP_DB_PASSWORD="$(head -c 64 /dev/urandom | base64 -w0 | tr -dc 'A-Za-z0-9')"
            OSERP_DB_PASSWORD="${OSERP_DB_PASSWORD:0:20}"
            ( umask 077; echo "$OSERP_DB_PASSWORD" > "$pwfile" )
            sudo chown "$OSERP_USER" "$pwfile"
            warn "Datenbank-Passwort für '$role' erzeugt und in $pwfile hinterlegt"
        fi
    fi
    export OSERP_DB_PASSWORD
    if [[ "$role" == "postgres" ]]; then
        sudo -u postgres psql -qc "ALTER USER postgres PASSWORD '${OSERP_DB_PASSWORD//\'/\'\'}'"
    else
        sudo -u postgres psql -qc "DO \$\$ BEGIN IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = '$role') THEN CREATE ROLE \"$role\" LOGIN CREATEDB; END IF; END \$\$;"
        sudo -u postgres psql -qc "ALTER ROLE \"$role\" WITH LOGIN CREATEDB PASSWORD '${OSERP_DB_PASSWORD//\'/\'\'}'"
    fi
    ok "Rolle '$role' hat ein Passwort und darf Datenbanken anlegen"
}

# =============================================================================
#  SCHRITT: config  — settings.ini
# =============================================================================
#  Eine vorhandene settings.ini bleibt unangetastet. Fehlt sie, gibt es zwei Wege:
#    - Setup-Assistent im Browser (Standard): http://<host>/setup legt Auth-DB,
#      Administrator und erste Firma an und schreibt die settings.ini.
#    - Unbeaufsichtigt: sind OSERP_ADMIN_LOGIN und OSERP_ADMIN_PASSWORD gesetzt,
#      macht tools/oserp-setup.php dasselbe ohne Browser (OSERP_AUTH_DB,
#      OSERP_COMPANY_NAME, OSERP_COMPANY_DB, OSERP_SKR optional).
setup_config() {
    step "Konfiguration (settings.ini)"
    local cfg="$OSERP_ROOT/backend/config/settings.ini"
    if [[ -f "$cfg" ]]; then
        ok "settings.ini existiert bereits — unverändert"
        return
    fi
    if [[ -n "${OSERP_ADMIN_LOGIN:-}" && -n "${OSERP_ADMIN_PASSWORD:-}" ]]; then
        info "Unbeaufsichtigtes Setup: Auth-DB '${OSERP_AUTH_DB:-oserp_auth}', Administrator '$OSERP_ADMIN_LOGIN'"
        if as_user "cd '$OSERP_ROOT' && OSERP_DB_HOST='${OSERP_DB_HOST:-localhost}' OSERP_DB_PORT='${OSERP_DB_PORT:-5432}' \
                OSERP_DB_USER='${OSERP_DB_USER:-postgres}' OSERP_DB_PASSWORD='${OSERP_DB_PASSWORD:-}' \
                OSERP_AUTH_DB='${OSERP_AUTH_DB:-oserp_auth}' OSERP_ADMIN_LOGIN='$OSERP_ADMIN_LOGIN' \
                OSERP_ADMIN_PASSWORD='$OSERP_ADMIN_PASSWORD' OSERP_ADMIN_NAME='${OSERP_ADMIN_NAME:-}' \
                OSERP_COMPANY_NAME='${OSERP_COMPANY_NAME:-}' OSERP_COMPANY_DB='${OSERP_COMPANY_DB:-}' OSERP_SKR='${OSERP_SKR:-skr03}' \
                php tools/oserp-setup.php"; then
            ok "settings.ini geschrieben, Anmeldung als '$OSERP_ADMIN_LOGIN' möglich"
        else
            err "Unbeaufsichtigtes Setup fehlgeschlagen — bitte Setup-Assistent im Browser nutzen"
        fi
        return
    fi
    warn "settings.ini fehlt — das ist in Ordnung: der Setup-Assistent legt sie an."
    todo "Im Browser http://<host>/setup öffnen: Datenbank-Passwort aus $OSERP_HOME/.oserp-db-password,"
    todo "  dann Auth-Datenbank, Administrator und erste Firma anlegen (etwa eine Minute)."
}

# =============================================================================
#  SCHRITT: permissions
# =============================================================================
setup_permissions() {
    step "Berechtigungen"
    # Webserver (www-data) muss in Datenverzeichnisse schreiben; Repo gehört OSERP_USER.
    # www-data zur Gruppe des Users hinzufügen und Gruppenrechte geben.
    sudo usermod -aG "$OSERP_USER" www-data || true

    # WICHTIG: php-fpm wurde im Schritt php_fpm bereits gestartet — VOR diesem usermod.
    # Bereits laufende FPM-Worker haben die neue Gruppe $OSERP_USER noch NICHT geladen
    # (Supplementary Groups werden nur beim Prozessstart gelesen) und können daher
    # /home/$OSERP_USER (Mode 0750) nicht traversieren. Folge: JEDER PHP-Request unter
    # dem Repo scheitert mit "Primary script unknown" (Apache AH01071 -> HTTP 404
    # "File not found"), während statische Dateien (Apache wird später neu gestartet)
    # funktionieren. Deshalb FPM hier neu starten, damit die Gruppe wirksam wird.
    local _fpm_ver _fpm_svc
    _fpm_ver="$(php -r 'echo PHP_MAJOR_VERSION.".".PHP_MINOR_VERSION;' 2>/dev/null || true)"
    if [[ -n "$_fpm_ver" ]]; then
        _fpm_svc="php${_fpm_ver}-fpm"
        sudo systemctl try-restart "$_fpm_svc" 2>/dev/null \
            && ok "php-fpm ($_fpm_svc) neu gestartet — www-data-Gruppe $OSERP_USER greift jetzt" \
            || true
    fi

    # Hinweis: DB-Backups landen laut backend/api/config.php in BACKUP_BASE_DIR =
    # <repo>/backups/ (Repo-Root, NICHT backend/backups). Der Ordner muss von www-data
    # (in Gruppe $OSERP_USER) beschreibbar sein, sonst scheitert das Vor-Update-Backup
    # ("Backup-Verzeichnis konnte nicht erstellt werden").
    #
    # backend/templates hält die eigenen Vorlagensätze (Kopien der Mastervorlagen). Ohne
    # Schreibrecht für www-data lässt sich weder eine Kopie anlegen noch ein Satz im
    # Vorlageneditor speichern — der Editor meldet dann „Webserver darf nicht schreiben".
    for d in backend/log backend/tmp backend/data backend/templates backups dist log; do
        as_user "mkdir -p '$OSERP_ROOT/$d'"
    done
    sudo chgrp -R "$OSERP_USER" "$OSERP_ROOT/backend/data" "$OSERP_ROOT/backend/log" \
        "$OSERP_ROOT/backend/tmp" "$OSERP_ROOT/backend/templates" "$OSERP_ROOT/backups" 2>/dev/null || true
    sudo chmod -R g+rwX "$OSERP_ROOT/backend/data" "$OSERP_ROOT/backend/log" \
        "$OSERP_ROOT/backend/tmp" "$OSERP_ROOT/backend/templates" "$OSERP_ROOT/backups" 2>/dev/null || true
    # setgid, damit von www-data angelegte Unterordner (pro DB) die Gruppe $OSERP_USER erben.
    sudo chmod g+s "$OSERP_ROOT/backups" 2>/dev/null || true
    # Dasselbe für Vorlagensätze, die der Webserver anlegt (Kopie einer Mastervorlage, images/).
    sudo find "$OSERP_ROOT/backend/templates" -type d -exec chmod g+s {} + 2>/dev/null || true
    ok "Rechte gesetzt (www-data in Gruppe $OSERP_USER; siehe project_mmelissa_perms_divergence)"
}

# =============================================================================
#  SCHRITT: apache
# =============================================================================
setup_apache() {
    step "Apache"
    sudo a2enmod rewrite proxy proxy_fcgi proxy_http setenvif ssl headers >/dev/null
    # Defines immer (neu) schreiben: so greift ein geänderter OSERP_SERVER_NAME
    # auch bei "--only apache", ohne dass php_fpm erneut laufen muss.
    write_apache_defines "$(detect_php_fpm_socket)"
    sudo a2enconf oserp-defines >/dev/null
    # Gemeinsamer Rumpf (HTTP + HTTPS) liegt NICHT in conf-available, sonst würde
    # ihn a2enconf global einbinden — die vHosts laden ihn per Include.
    sudo cp "$OSERP_ROOT/install/apacheOpensourceErp-common.conf" /etc/apache2/oserp-site-common.conf
    sudo cp "$OSERP_ROOT/install/apacheOpensourceErp.conf" \
        /etc/apache2/sites-available/apacheOpensourceErp.conf
    sudo a2ensite apacheOpensourceErp >/dev/null
    sudo a2dissite 000-default >/dev/null 2>&1 || true
    if sudo apache2ctl configtest; then
        sudo systemctl restart apache2
        ok "Apache läuft — http://localhost bzw. http://$OSERP_SERVER_NAME"
    else
        err "apache2ctl configtest fehlgeschlagen — vHost/Defines prüfen"
        return 1
    fi
}

# --------------------------------------------------------------------------
#  Hilfsfunktionen: öffentliche IPv4, Erreichbarkeit von außen
# --------------------------------------------------------------------------
public_ipv4() {
    local url ip
    for url in $CHECKIP_URLS; do
        ip="$(curl -4 -fsS --max-time 10 "$url" 2>/dev/null | tr -dc '0-9.')" || ip=''
        if [[ $ip =~ ^([0-9]{1,3}\.){3}[0-9]{1,3}$ ]]; then echo "$ip"; return 0; fi
    done
    return 1
}
lan_ipv4()  { hostname -I 2>/dev/null | awk '{print $1}'; }
gateway()   { local g; g="$(ip route 2>/dev/null | awk '/^default/{print $3; exit}')"; [[ -n "$g" ]] && echo "$g"; }

# Prüft, ob http://<OSERP_SERVER_NAME>/ von hier aus antwortet. Hinter einer
# FRITZ!Box (NAT-Loopback) klappt das genau dann, wenn die Portfreigabe für 80
# existiert — ein Timeout bedeutet also in aller Regel: keine Freigabe.
# Gibt 0 zurück, wenn erreichbar; sonst 1 und eine konkrete Anleitung.
check_public_http() {
    local host="$OSERP_SERVER_NAME" dns pub code
    [[ "$host" != localhost ]] || return 1
    dns="$(getent ahostsv4 "$host" 2>/dev/null | awk 'NR==1{print $1}')"
    pub="$(public_ipv4 || true)"
    if [[ -z "$dns" ]]; then
        err "DNS: '$host' löst nicht auf — DynDNS prüfen (journalctl -t oserp-dyndns)"
        return 1
    fi
    if [[ -n "$pub" && "$dns" != "$pub" ]]; then
        warn "DNS: $host -> $dns, öffentliche IPv4 ist aber $pub — DynDNS-Update ausstehend?"
    else
        ok "DNS: $host -> $dns (öffentliche IPv4 ${pub:-unbekannt})"
    fi
    if [[ $pub =~ ^100\.(6[4-9]|[7-9][0-9]|1[01][0-9]|12[0-7])\. ]]; then
        err "Öffentliche IPv4 $pub liegt im Carrier-NAT (DS-Lite): der Anschluss hat keine eigene IPv4,"
        err "  Portfreigaben sind damit wirkungslos. Beim Provider echte IPv4 beantragen oder IPv6/Tunnel nutzen."
        return 1
    fi
    code="$(curl -4 -s -o /dev/null -w '%{http_code}' --max-time 8 "http://$host/" 2>/dev/null)" || true
    code="${code:-000}"
    if [[ "$code" != 000 ]]; then
        ok "http://$host/ antwortet (HTTP $code) — Portfreigabe 80 ist vorhanden"
        return 0
    fi
    warn "http://$host/ antwortet NICHT (Timeout) — Port 80 wird vom Router nicht an diese Maschine weitergeleitet"
    todo "Portfreigabe im Router anlegen (FRITZ!Box: http://$(gateway || echo 192.168.178.1)):"
    todo "  Internet > Freigaben > Portfreigaben > 'Gerät für Freigaben hinzufügen'"
    todo "  Gerät: $(hostname) ($(lan_ipv4)) — 'Neue Freigabe' > Portfreigabe > Anwendung HTTP-Server (Port 80)"
    todo "  und noch einmal HTTPS-Server (Port 443), jeweils TCP, an Port 80 bzw. 443 dieser Maschine."
    todo "  Alternativ: Heimnetz > Netzwerk > Gerät bearbeiten > 'Selbstständige Portfreigaben erlauben',"
    todo "  dann ./install/install.sh --only portforward,tls"
    todo "  Gegenprobe von außen (Handy im Mobilfunknetz): http://$host/"
    return 1
}

# =============================================================================
#  SCHRITT: portforward  — 80/443 per UPnP (IGD) am Router freigeben
# =============================================================================
#  Best effort: die FRITZ!Box erlaubt UPnP-Freigaben nur für Geräte, bei denen
#  "Selbstständige Portfreigaben erlauben" aktiv ist. Schlägt es fehl, bleibt
#  die manuelle Anleitung aus check_public_http. OSERP_UPNP=0 überspringt.
setup_portforward() {
    step "Portfreigabe (UPnP)"
    if [[ "$OSERP_SERVER_NAME" == localhost ]]; then
        ok "Kein öffentlicher Hostname — übersprungen"
        return
    fi
    if check_public_http >/dev/null 2>&1; then
        ok "Port 80 ist bereits von außen erreichbar — nichts zu tun"
        return
    fi
    if [[ "${OSERP_UPNP:-1}" != "1" ]]; then
        warn "UPnP per OSERP_UPNP=0 deaktiviert"; check_public_http || true; return
    fi
    command -v upnpc >/dev/null || sudo DEBIAN_FRONTEND=noninteractive apt-get install -y miniupnpc
    local lan; lan="$(lan_ipv4)"
    local p failed=0
    local out
    for p in 80 443; do
        out="$(upnpc -e "OSERP $p" -a "$lan" "$p" "$p" TCP 2>&1 || true)"
        if grep -qE 'is redirected to|ConflictInMappingEntry' <<<"$out"; then
            ok "UPnP: Port $p -> $lan:$p"
        else
            failed=1
        fi
    done
    if [[ $failed -eq 1 ]]; then
        warn "UPnP-Freigabe nicht möglich (Router erlaubt es für dieses Gerät nicht)"
    fi
    check_public_http || true
}

# =============================================================================
#  SCHRITT: tls  — Let's-Encrypt-Zertifikat (certbot, webroot) + HTTPS-vHost
# =============================================================================
#  Bewusst "certonly --webroot" statt "certbot --apache": der Apache-Plugin-
#  Parser müsste unsere ${OSERP_*}-Defines auflösen und würde den vHost
#  umschreiben, den der Installer bei jedem Lauf neu kopiert. So bleibt der
#  vHost die einzige Quelle: Schalter ist "Define OSERP_TLS" in den Defines.
#  Verlängerung übernimmt certbot.timer (webroot ist im Renewal gespeichert),
#  der Deploy-Hook lädt Apache neu. OSERP_TLS=0 überspringt den Schritt.
#
#  Webroot für die ACME-Challenge ist /var/lib/oserp/acme, NICHT dist/: certbot
#  legt dort als root .well-known/ an, und ein root-eigenes Verzeichnis in dist/
#  würde den nächsten "npm run build" (vite leert dist/) scheitern lassen. Der
#  vHost mappt /.well-known/acme-challenge/ per Alias dorthin.
ACME_ROOT=/var/lib/oserp/acme
setup_tls() {
    step "HTTPS (Let's Encrypt)"
    if [[ "$OSERP_SERVER_NAME" == localhost ]]; then
        ok "Kein öffentlicher Hostname — HTTPS übersprungen (OSERP_SERVER_NAME setzen oder DynDNS einrichten)"
        return
    fi
    if [[ "${OSERP_TLS:-1}" != "1" ]]; then warn "HTTPS per OSERP_TLS=0 übersprungen"; return; fi
    local live="/etc/letsencrypt/live/$OSERP_SERVER_NAME"
    if ! sudo test -f "$live/fullchain.pem"; then
        if ! check_public_http; then
            warn "Ohne erreichbaren Port 80 kann Let's Encrypt nicht validieren — HTTPS später: ./install/install.sh --only tls"
            return
        fi
        command -v certbot >/dev/null || sudo DEBIAN_FRONTEND=noninteractive apt-get install -y certbot
        local mail_args=(--register-unsafely-without-email)
        [[ -n "$OSERP_TLS_EMAIL" ]] && mail_args=(-m "$OSERP_TLS_EMAIL" --no-eff-email)
        # Selbsttest: liefert Apache den Challenge-Pfad aus dem ACME-Webroot aus?
        # Wenn nicht, ist der installierte vHost veraltet (ohne Alias).
        sudo install -d -m 755 "$ACME_ROOT/.well-known/acme-challenge"
        local probe="oserp-probe-$$"
        echo ok | sudo tee "$ACME_ROOT/.well-known/acme-challenge/$probe" >/dev/null
        if ! curl -s --max-time 5 "http://127.0.0.1/.well-known/acme-challenge/$probe" | grep -qx ok; then
            sudo rm -f "$ACME_ROOT/.well-known/acme-challenge/$probe"
            err "Apache liefert $ACME_ROOT nicht unter /.well-known/acme-challenge/ aus — vHost veraltet?"
            err "  Bitte: ./install/install.sh --only apache,tls"
            return 1
        fi
        sudo rm -f "$ACME_ROOT/.well-known/acme-challenge/$probe"
        if ! sudo certbot certonly --webroot -w "$ACME_ROOT" -d "$OSERP_SERVER_NAME" \
                --non-interactive --agree-tos "${mail_args[@]}" \
                --deploy-hook 'systemctl reload apache2'; then
            err "certbot fehlgeschlagen — Details: sudo tail -50 /var/log/letsencrypt/letsencrypt.log"
            return 1
        fi
    else
        ok "Zertifikat für $OSERP_SERVER_NAME vorhanden ($live) — Verlängerung über certbot.timer"
    fi
    sudo systemctl enable --now certbot.timer >/dev/null 2>&1 || true
    # HTTPS-vHost scharf schalten: Define OSERP_TLS + Reload
    write_apache_defines "$(detect_php_fpm_socket)"
    if sudo apache2ctl configtest; then
        sudo systemctl reload apache2
        ok "HTTPS aktiv — https://$OSERP_SERVER_NAME (HTTP leitet um)"
    else
        err "apache2ctl configtest fehlgeschlagen — ssl-Modul/Zertifikatpfade prüfen"
        return 1
    fi
}

# --------------------------------------------------------------------------
#  Hilfsfunktion: systemd-Unit aus committed Vorlage installieren
#  Ersetzt hardcodierte Pfade/User durch die echte Installation.
# --------------------------------------------------------------------------
install_unit() {
    local src="$1" name="$2"
    [[ -f "$src" ]] || { warn "Unit-Vorlage fehlt: $src"; return 1; }
    sudo sed \
        -e "s#/home/work/opensource-erp#${OSERP_ROOT}#g" \
        -e "s#^User=work#User=${OSERP_USER}#g" \
        -e "s#HOME=/home/work#HOME=${OSERP_HOME}#g" \
        "$src" | sudo tee "/etc/systemd/system/$name" >/dev/null
    sudo systemctl daemon-reload
}

# =============================================================================
#  SCHRITT: sse
# =============================================================================
setup_sse() {
    step "SSE-Server"
    install_unit "$OSERP_ROOT/install/oserp-sse.service" "oserp-sse.service"
    sudo systemctl enable --now oserp-sse.service
    sleep 2
    if curl -m3 -so /dev/null -w '%{http_code}' http://127.0.0.1:3001/events | grep -qE '401|200'; then
        ok "SSE aktiv (401/200 = gesund, siehe reference_sse_server)"
    else
        warn "SSE antwortet nicht wie erwartet — journalctl -u oserp-sse -e"
    fi
}

# =============================================================================
#  SCHRITT: update
# =============================================================================
#  Der Knopf „Update“ der Systemaktualisierung legt nur einen Auftrag ab
#  (backend/tmp/update/request) — www-data darf den Arbeitsbaum nicht ändern.
#  Die Pfad-Einheit startet daraufhin tools/oserp-update.sh als OSERP_USER.
setup_update() {
    step "Programm-Update (Knopf „Update“)"
    install_unit "$OSERP_ROOT/install/oserp-update.service" "oserp-update.service"
    install_unit "$OSERP_ROOT/install/oserp-update.path" "oserp-update.path"
    as_user "mkdir -p '$OSERP_ROOT/backend/tmp/update' && chmod 777 '$OSERP_ROOT/backend/tmp/update'"
    sudo systemctl enable --now oserp-update.path
    if systemctl is-active --quiet oserp-update.path; then
        ok "Update-Dienst wartet auf Aufträge aus der Oberfläche"
    else
        warn "oserp-update.path ist nicht aktiv — journalctl -u oserp-update.path -e"
    fi

    # Automatik: stündlicher Zeitgeber. Er aktualisiert nur, wenn die Automatik
    # in der Systemaktualisierung eingeschaltet ist (Vorgabe: aus).
    install_unit "$OSERP_ROOT/install/oserp-update-auto.service" "oserp-update-auto.service"
    install_unit "$OSERP_ROOT/install/oserp-update-auto.timer" "oserp-update-auto.timer"
    sudo systemctl enable --now oserp-update-auto.timer
    if systemctl is-active --quiet oserp-update-auto.timer; then
        ok "Zeitgeber für automatische Updates läuft (einschalten: Systemaktualisierung)"
    else
        warn "oserp-update-auto.timer ist nicht aktiv — journalctl -u oserp-update-auto.timer -e"
    fi

    # Nach einem automatischen Update aktualisiert das Skript die Datenbanken
    # unter dem Benutzer des Webservers (Sicherungen und Sperrdateien gehören
    # ihm). Dafür genau diesen einen Aufruf ohne Kennwort erlauben. Der Besitzer
    # bestimmt ohnehin, welchen Code der Webserver ausführt.
    if [[ "$OSERP_USER" != "www-data" ]]; then
        local php_bin sudoers="/etc/sudoers.d/oserp-update"
        # Fester Pfad, derselbe wie in tools/oserp-update.sh
        php_bin=/usr/bin/php
        [[ -x "$php_bin" ]] || php_bin=/usr/local/bin/php
        printf '%s ALL=(www-data) NOPASSWD: %s %s/tools/oserp-upstall.php\n' \
            "$OSERP_USER" "$php_bin" "$OSERP_ROOT" | sudo tee "$sudoers.neu" >/dev/null
        if sudo visudo -cf "$sudoers.neu" >/dev/null; then
            sudo chmod 440 "$sudoers.neu" && sudo mv "$sudoers.neu" "$sudoers"
            ok "Datenbank-Update nach automatischem Update erlaubt ($sudoers)"
        else
            sudo rm -f "$sudoers.neu"
            warn "sudoers-Regel ungültig — nach automatischen Updates aktualisiert die nächste Anmeldung die Datenbanken"
        fi
    fi
}

# =============================================================================
#  SCHRITT: whisper
# =============================================================================
setup_whisper() {
    step "Whisper-Transkription"
    as_user "cd '$OSERP_ROOT/backend/whisper' && ./install.sh"
    install_unit "$OSERP_ROOT/install/oserp-whisper.service" "oserp-whisper.service"
    sudo systemctl enable --now oserp-whisper.service
    ok "Whisper-Dienst eingerichtet (Port 3002, Modell lädt beim 1. Start)"
}

# =============================================================================
#  SCHRITT: fsscanner  — lokaler Fahrzeugscheinscanner (ersetzt fahrzeugschein-scanner.de)
# =============================================================================
setup_fsscanner() {
    step "Fahrzeugscheinscanner (lokal)"
    as_user "cd '$OSERP_ROOT/backend/fahrzeugschein-scanner' && ./install.sh"
    install_unit "$OSERP_ROOT/install/oserp-fahrzeugschein-scanner.service" "oserp-fahrzeugschein-scanner.service"
    sudo systemctl enable --now oserp-fahrzeugschein-scanner.service
    ok "Fahrzeugscheinscanner eingerichtet (Port 3003) — in der Firmenkonfiguration unter LxCars aktivieren"
}

# =============================================================================
#  SCHRITT: fseingang  — Eingangsverzeichnis für Fahrzeugscheine (Dokumentenscanner per Samba)
# =============================================================================
setup_fseingang() {
    step "Fahrzeugschein-Eingang (Verzeichnisüberwachung)"
    # Kein Zusatzpaket: inotify läuft über PHP-FFI (php -d ffi.enable=true in der Unit).
    if ! php -r 'exit(class_exists("FFI") ? 0 : 1);' 2>/dev/null; then
        warn "PHP ohne FFI — der Dienst fällt auf eine Verzeichnisabfrage im Sekundentakt zurück"
    fi
    install_unit "$OSERP_ROOT/install/oserp-fahrzeugschein-eingang.service" "oserp-fahrzeugschein-eingang.service"
    sudo systemctl enable --now oserp-fahrzeugschein-eingang.service
    ok "Fahrzeugschein-Eingang läuft — Verzeichnis je Mandant: $OSERP_HOME/Fahrzeugscheine/<db> (änderbar in Firmenkonfiguration → LxCars)"
}

# =============================================================================
#  SCHRITT: emaileingang  — neue E-Mails live in die Kontakthistorie (IMAP IDLE)
# =============================================================================
setup_emaileingang() {
    step "E-Mail-Eingang (IMAP-Überwachung für die Kontakthistorie)"
    # Kein Zusatzpaket: eigener IMAP-Client über PHP-Streams. Postfächer kommen aus
    # der Firmenkonfiguration (E-Mail) und den Mitarbeiterkonten, je Konto eine
    # Verbindung auf Posteingang und Gesendet.
    install_unit "$OSERP_ROOT/install/oserp-email-eingang.service" "oserp-email-eingang.service"
    sudo systemctl enable --now oserp-email-eingang.service
    ok "E-Mail-Eingang läuft — neue E-Mails erscheinen sofort in der Kontakthistorie"
}

# =============================================================================
#  SCHRITT: auftragsbestaetigung  — Zusagen/Absagen der Kunden per KI erkennen
# =============================================================================
setup_auftragsbestaetigung() {
    step "Auftragsbestätigung (Erkennung von Zusagen in Anrufen, WhatsApp, E-Mails)"
    # Die Warteschlange füllen Trigger (WhatsApp, Anrufe) und der E-Mail-Eingang;
    # der Dienst transkribiert mit oserp-whisper und fragt Claude. Für Anrufe muss
    # er die Asterisk-Aufnahmen lesen dürfen → Zusatzgruppe asterisk, falls vorhanden
    # (der Schritt steht deshalb in ALL_STEPS hinter asterisk).
    install_unit "$OSERP_ROOT/install/oserp-auftragsbestaetigung.service" "oserp-auftragsbestaetigung.service"
    if getent group asterisk >/dev/null; then
        sudo mkdir -p /etc/systemd/system/oserp-auftragsbestaetigung.service.d
        printf '[Service]\nSupplementaryGroups=asterisk\n' | sudo tee /etc/systemd/system/oserp-auftragsbestaetigung.service.d/asterisk.conf >/dev/null
        sudo systemctl daemon-reload
    fi
    sudo systemctl enable --now oserp-auftragsbestaetigung.service
    ok "Auftragsbestätigung läuft — einschalten je Mandant: Firmenkonfiguration → CRM → Auftragsbestätigung"
}

# =============================================================================
#  SCHRITT: ollama  — stock ollama (offizieller Installer), Modell vorladen
# =============================================================================
setup_ollama() {
    step "Ollama (lokaler LLM)"
    if ! command -v ollama >/dev/null; then
        info "Offiziellen Ollama-Installer ausführen"
        curl -fsSL https://ollama.com/install.sh | sh
    fi
    sudo systemctl enable --now ollama 2>/dev/null || true
    info "Modell '$OLLAMA_MODEL' vorladen (kann dauern)"
    ollama pull "$OLLAMA_MODEL" || warn "ollama pull fehlgeschlagen — später manuell"
    ok "Ollama auf 127.0.0.1:11434 (Endpunkt in der ERP-UI konfigurierbar)"
    todo "iGPU-Beschleunigung (Vulkan) ist maschinenspezifisch — siehe dev/lokale-ki-ollama.md"
}

# =============================================================================
#  SCHRITT: anpr
# =============================================================================
setup_anpr() {
    step "ANPR-Kennzeichenerkennung"
    local d="$OSERP_ROOT/backend/services/plate-recognition"
    as_user "cd '$d' && python3 -m venv venv && ./venv/bin/pip install --upgrade pip && ./venv/bin/pip install -r requirements.txt"
    install_unit "$OSERP_ROOT/install/anpr.service" "anpr.service"
    sudo systemctl enable anpr.service
    ok "ANPR eingerichtet (Konfiguration im Browser: Einstellungen > ANPR)"
}

# =============================================================================
#  SCHRITT: go2rtc
# =============================================================================
setup_go2rtc() {
    step "go2rtc Stream-Server"
    local d="$OSERP_ROOT/backend/services/go2rtc"
    local bin="$d/go2rtc" cfg="$d/go2rtc.yaml"
    if [[ ! -x "$bin" ]]; then
        local arch; arch="$(uname -m)"; [[ "$arch" == "x86_64" ]] && arch="amd64"; [[ "$arch" == "aarch64" ]] && arch="arm64"
        info "go2rtc-Binary laden ($arch)"
        as_user "curl -fsSL -o '$bin' 'https://github.com/AlexxIT/go2rtc/releases/latest/download/go2rtc_linux_${arch}' && chmod +x '$bin'" \
            || { warn "go2rtc-Download fehlgeschlagen — Binary manuell nach $bin legen"; return 0; }
    fi
    [[ -f "$cfg" ]] || as_user "printf 'streams: {}\\n' > '$cfg'"
    sudo sed \
        -e "s#ExecStart=GOPATH -config CONFIGPATH#ExecStart=${bin} -config ${cfg}#" \
        "$d/go2rtc.service" | sudo tee /etc/systemd/system/go2rtc.service >/dev/null
    sudo systemctl daemon-reload
    sudo systemctl enable go2rtc.service
    ok "go2rtc eingerichtet (Kameras im Browser konfigurieren)"
}

# =============================================================================
#  SCHRITT: camera_monitor
# =============================================================================
setup_camera_monitor() {
    step "Kamera-Monitor (Objekterkennung)"
    local d="$OSERP_ROOT/backend/services/camera-monitor"
    if [[ -f "$d/requirements.txt" ]]; then
        as_user "cd '$d' && python3 -m venv venv && ./venv/bin/pip install --upgrade pip && ./venv/bin/pip install -r requirements.txt"
    fi
    install_unit "$d/camera-monitor.service" "camera-monitor.service"
    sudo systemctl enable camera-monitor.service
    ok "Kamera-Monitor eingerichtet"
}

# =============================================================================
#  SCHRITT: camera_sudoers
# =============================================================================
setup_camera_sudoers() {
    step "Kamera-sudoers (UI-Steuerung)"
    sudo cp "$OSERP_ROOT/backend/services/oserp-camera-sudoers" /etc/sudoers.d/oserp-camera
    sudo chmod 440 /etc/sudoers.d/oserp-camera
    if sudo visudo -c -f /etc/sudoers.d/oserp-camera; then
        ok "sudoers-Regel installiert"
    else
        err "sudoers-Syntaxfehler — /etc/sudoers.d/oserp-camera entfernen!"
        sudo rm -f /etc/sudoers.d/oserp-camera
        return 1
    fi
}

# =============================================================================
#  SCHRITT: cron
# =============================================================================
setup_cron() {
    step "Cronjobs"
    local frag="/etc/cron.d/oserp"
    # System-cron.d: läuft als OSERP_USER (Shop: www-data), Pfade absolut. Nur vorhandene CLIs eintragen.
    sudo tee "$frag" >/dev/null <<EOF
# OpensourceERP Cronjobs — erzeugt von install.sh
SHELL=/bin/bash
PATH=/usr/local/bin:/usr/bin:/bin
MAILTO=""

# WhatsApp-Erinnerungen (Termine + HU) alle 15 Minuten
*/15 * * * * $OSERP_USER cd $OSERP_ROOT && php backend/cli/whatsapp-reminders.php >> log/whatsapp-reminders.log 2>&1
# eBay-Bestellungen importieren (stündlich)
7 * * * * $OSERP_USER cd $OSERP_ROOT && php backend/cli/ebay-orders.php >> log/ebay-orders.log 2>&1
# Nicht gebuchte Rechnungen nachbuchen (nachts)
30 2 * * * $OSERP_USER cd $OSERP_ROOT && php backend/cli/post-unbooked-invoices.php >> log/post-unbooked.log 2>&1
# Wiederkehrende Rechnungen erzeugen (täglich morgens)
30 5 * * * $OSERP_USER cd $OSERP_ROOT && php backend/cli/recurring-invoices.php >> log/recurring-invoices.log 2>&1
# Später senden: geplante E-Mails und WhatsApp-Nachrichten (jede Minute)
* * * * * $OSERP_USER cd $OSERP_ROOT && php backend/cli/scheduled-messages.php >> log/scheduled-messages.log 2>&1
# Kontoauszüge per EBICS abholen (werktags morgens; nur Konten mit freigeschaltetem EBICS-Zugang)
30 6 * * 1-6 $OSERP_USER cd $OSERP_ROOT && php backend/cli/ebics-sync.php >> log/ebics-sync.log 2>&1
# Shop: offene Aufträge und Pflege der Webseiten, alle Mandanten mit Shop-Erweiterung (alle 5 Minuten)
# Als www-data: Cron und „Jetzt ausführen“ teilen sich Sperre und Bereitstellung in backend/tmp/
*/5 * * * * www-data cd $OSERP_ROOT && php tools/shop-publish.php --all-clients --quiet >> backend/log/shop-publish.log 2>&1
# Shop: schwebende PayPal-Zahlungen und Kleinanzeigen-Anfragen (stündlich)
17 * * * * www-data cd $OSERP_ROOT && php tools/shop-publish.php --all-clients --quiet --reconcile-payments >> backend/log/shop-publish.log 2>&1
EOF
    sudo chmod 644 "$frag"
    ok "Cron-Fragment: $frag"
    todo "Shop: offene eBay- und Kleinanzeigen-Aufträge gehen jetzt von selbst hinaus — Auftragsliste prüfen; ältere eigene Cron-Einträge für tools/shop-publish.php entfernen"
    todo "asanetwork-Sweep (project_esitronic_asanetwork) und weitere Jobs bei Bedarf ergänzen"
}

# =============================================================================
#  SCHRITT: dyndns  (dynamischer DNS-Name für den Anschluss)
#
#  Bewusst OHNE ddclient: die in Ubuntu 24.04 ausgelieferte Version 3.10.0
#  wertet weder "usev4=webv4" noch die alte "use=web"-Form korrekt aus und
#  fällt auf use=ip zurück (ermittelt dann gar keine Adresse).
#
#  Updater, Service und Timer gibt es nur EINMAL, in install/dyndns-standalone.sh
#  (inkl. Fallback-Quellen für die IP-Ermittlung). Dieser Schritt ruft es auf,
#  sobald /etc/oserp/dyndns.conf ausgefüllt ist; vorher legt er nur die Vorlage
#  an. Zugangsdaten sind ein Secret und liegen NICHT im Repo (0600, root).
# =============================================================================
setup_dyndns() {
    step "DynDNS"
    sudo install -d -m 755 /etc/oserp /var/lib/oserp

    if ! sudo test -f "$DYNDNS_CONF"; then
        sudo tee "$DYNDNS_CONF" >/dev/null <<'CONF'
# DynDNS-Zugang — wird von /usr/local/sbin/oserp-dyndns-update gelesen.
# Platzhalter ersetzen und dann:  sudo ./install/dyndns-standalone.sh
# (oder gleich das Script aufrufen, es fragt User/Token ab)
DYNDNS_HOST=BITTE-EINTRAGEN.spdns.de
DYNDNS_USER=BITTE-EINTRAGEN
DYNDNS_PASS=BITTE-EINTRAGEN
DYNDNS_UPDATE_URL=https://update.spdyn.de/nic/update
DYNDNS_CHECKIP_URL=https://checkip4.spdyn.de/
DYNDNS_CHECKIP_FALLBACK_URLS="https://ipv4.icanhazip.com https://api.ipify.org"
CONF
        sudo chmod 600 "$DYNDNS_CONF"
        info "Vorlage angelegt: $DYNDNS_CONF"
    fi

    if sudo grep -q "BITTE-EINTRAGEN" "$DYNDNS_CONF"; then
        todo "DynDNS: sudo ./install/dyndns-standalone.sh ausführen (fragt spdyn-Host/Token ab),"
        todo "  danach ./install/install.sh --only apache,portforward,tls für Hostname + HTTPS"
        warn "DynDNS noch nicht aktiv (Config enthält Platzhalter)"
        return
    fi
    local host
    host="$(sudo grep -oP '(?<=^DYNDNS_HOST=).*' "$DYNDNS_CONF" | tr -d '[:space:]')"
    # Standalone-Script übernimmt die vorhandene Config unverändert (gleicher Host,
    # keine neuen Zugangsdaten) und schreibt Updater + Units idempotent neu.
    if sudo DYNDNS_HOST="$host" bash "$OSERP_ROOT/install/dyndns-standalone.sh" </dev/null; then
        ok "DynDNS aktiv ($host -> $(cat /var/lib/oserp/dyndns.ip 2>/dev/null || echo '?'))"
    else
        warn "DynDNS-Update fehlgeschlagen — journalctl -t oserp-dyndns -n 5"
    fi
}

# =============================================================================
#  SCHRITT: asterisk  (Telefonie — Paket + Gerüst; Config ist umgebungsspezifisch)
# =============================================================================
setup_asterisk() {
    step "Asterisk / CRMTI-Telefonie"
    if ! command -v asterisk >/dev/null; then
        sudo DEBIAN_FRONTEND=noninteractive apt-get install -y asterisk
    fi
    sudo systemctl enable asterisk 2>/dev/null || true
    ok "Asterisk installiert"
    todo "Live-Konfiguration liegt NICHT im Repo (reference_asterisk_crmti_config):"
    todo "  - /etc/asterisk aus kivitendo-crm/crmti-Templates befüllen"
    todo "  - crmti_status/CallStatus-Anbindung + AGI-Ansage (migration/asterisk-ansage-fix)"
    todo "  - Weiterleitung aufs Handy: sudo install/asterisk/weiterleitung-einrichten.sh"
    todo "  - Dies ist eine Neuinstallation: Config vom alten Server migrieren"
}

# =============================================================================
#  SCHRITT: borg  (Backup — dieselben storage_backup-Skripte wie auf allen
#                  OSERP-Rechnern; Zugang wird ABGEFRAGT, nichts davon im Repo)
# =============================================================================
#  Kopiert install/storage_backup/* nach /usr/local/sbin/storage_backup, legt
#  alle Verzeichnisse an, lässt eine vorhandene backup.env unangetastet (sonst
#  Abfrage im Terminal bzw. Vorlage), root-SSH-Key auf der Storage Box, Cron,
#  sudoers für borg-status-local.sh, Erstsicherung per backup.sh INIT.
BORG_DIR=/usr/local/sbin/storage_backup
BORG_ENV="$BORG_DIR/backup.env"
BORG_LOG_DIR=/var/log/storage_backup
OSERP_BACKUP_TIME="${OSERP_BACKUP_TIME:-02:30}"

# ask_value VAR "Frage" Vorgabe [secret]: nur fragen, wenn Wert fehlt
ask_value() {
    local var=$1 prompt=$2 def=$3 secret=${4:-}
    [[ -z ${!var:-} ]] || return 0
    if [[ -n $secret ]]; then read -r -s -p "$prompt" "$var" || true; echo
    else read -r -p "$prompt" "$var" || true; fi
    [[ -n ${!var:-} ]] || printf -v "$var" '%s' "$def"
}
borg_env_ready() { sudo test -f "$BORG_ENV" && ! sudo grep -qE 'XXXXXX|meinRechner' "$BORG_ENV"; }
borg_env_get()   { sudo grep -oP "(?<=^export $1=\")[^\"]*" "$BORG_ENV"; }

setup_borg() {
    step "Borg-Backup (storage_backup)"
    command -v borg >/dev/null || sudo DEBIAN_FRONTEND=noninteractive apt-get install -y borgbackup
    ok "borgbackup installiert ($(borg --version 2>/dev/null || echo '?'))"
    local src="$OSERP_ROOT/install/storage_backup"

    # --- Verzeichnisse + Skripte (backup.env wird NIE angefasst) ---------------
    sudo install -d -m 755 "$BORG_DIR" "$BORG_DIR/data/postgresql-dbs" "$BORG_DIR/data/mysql-dbs" "$BORG_LOG_DIR"
    local f
    for f in backup.sh borg-status-local.sh borg-uebersicht progress.sh first-backup-supervisor.sh test_borg.sh; do
        sudo install -m 755 "$src/$f" "$BORG_DIR/$f"
    done
    sudo install -m 644 "$src/backup.env.default" "$BORG_DIR/backup.env.default"
    sudo install -m 644 "$src/README.md" "$BORG_DIR/README.md"
    sudo ln -sfn "$BORG_DIR/borg-uebersicht" /usr/local/bin/borg-uebersicht
    ok "Skripte nach $BORG_DIR kopiert (Vorlage: backup.env.default)"

    # --- backup.env: vorhandene bleibt, sonst abfragen oder Vorlage ------------
    if sudo test -f "$BORG_ENV"; then
        ok "backup.env vorhanden — bleibt unverändert"
    else
        local BACKUP_USER="${BORG_BACKUP_USER:-}" REPOSITORY_DIR="${BORG_REPOSITORY_DIR:-}" \
              BORG_PASSPHRASE="${BORG_PASSPHRASE:-}" ALERT_EMAIL="${BORG_ALERT_EMAIL:-}" p2=""
        if [[ -t 0 ]]; then
            echo
            info "Zugangsdaten des Borg-Servers (Hetzner Storage Box). Enter beim Konto = später"
            info "(dann bleibt die Vorlage mit Platzhaltern in $BORG_ENV, oder eine fertige"
            info "backup.env von einem anderen Rechner wird dorthin kopiert)."
            ask_value BACKUP_USER "Storage-Box-Konto (u123456 oder Subaccount u123456-sub1): " ""
            if [[ -n $BACKUP_USER ]]; then
                ask_value REPOSITORY_DIR "Repository-Verzeichnis unter backups/ [Enter = $(hostname)]: " "$(hostname)"
                ask_value BORG_PASSPHRASE "Borg-Passphrase [Enter = sicher erzeugen]: " "" secret
                if [[ -z $BORG_PASSPHRASE ]]; then
                    BORG_PASSPHRASE="$(tr -dc 'A-Za-z0-9' </dev/urandom | head -c 32)"
                    warn "Passphrase erzeugt — steht in $BORG_ENV. OHNE sie kein Restore, sicher ablegen!"
                else
                    ask_value p2 "Passphrase wiederholen: " "" secret
                    [[ $BORG_PASSPHRASE == "$p2" ]] || { err "Passphrasen stimmen nicht überein."; return 1; }
                fi
                ask_value ALERT_EMAIL "E-Mail für Fehlermeldungen [Enter = ${OSERP_TLS_EMAIL:-keine}]: " "$OSERP_TLS_EMAIL"
            fi
        fi
        # Vorlage übernehmen, Platzhalter ersetzen (Werte mit sed-Sonderzeichen escapen)
        esc() { printf '%s' "$1" | sed 's/[&|\\]/\\&/g'; }
        sed -e "s|^export BORG_PASSPHRASE=.*|export BORG_PASSPHRASE=\"$(esc "${BORG_PASSPHRASE:-XXXXXX}")\"|" \
            -e "s|^export BACKUP_USER=.*|export BACKUP_USER=\"$(esc "${BACKUP_USER:-uXXXXXX}")\"|" \
            -e "s|^export REPOSITORY_DIR=.*|export REPOSITORY_DIR=\"$(esc "${REPOSITORY_DIR:-meinRechner}")\"|" \
            -e "s|^export ALERT_EMAIL=.*|export ALERT_EMAIL=\"$(esc "${ALERT_EMAIL:-info@domain.de}")\"|" \
            "$src/backup.env.default" | sudo tee "$BORG_ENV" >/dev/null
        sudo chmod 600 "$BORG_ENV"
        if borg_env_ready; then ok "backup.env geschrieben: $BORG_ENV (0600)"
        else warn "backup.env ist eine Vorlage mit Platzhaltern: $BORG_ENV"; fi
    fi

    # --- sudoers: Betriebs-User darf den Status abfragen (borg-uebersicht) -----
    echo "$OSERP_USER ALL=(root) NOPASSWD: $BORG_DIR/borg-status-local.sh" | sudo tee /etc/sudoers.d/borg-status >/dev/null
    sudo chmod 440 /etc/sudoers.d/borg-status
    sudo visudo -c -f /etc/sudoers.d/borg-status >/dev/null || { sudo rm -f /etc/sudoers.d/borg-status; warn "sudoers borg-status verworfen"; }

    # --- Cron (täglich als root, nach der DSL-Zwangstrennung) ------------------
    [[ $OSERP_BACKUP_TIME =~ ^([01]?[0-9]|2[0-3]):[0-5][0-9]$ ]] || { warn "OSERP_BACKUP_TIME ungültig ($OSERP_BACKUP_TIME), nehme 02:30"; OSERP_BACKUP_TIME=02:30; }
    local H="${OSERP_BACKUP_TIME%%:*}" M="${OSERP_BACKUP_TIME##*:}"
    sudo tee /etc/cron.d/oserp-backup >/dev/null <<EOF
# OSERP nächtliches Borg-Backup (storage_backup) — erzeugt von install.sh, Zeit $OSERP_BACKUP_TIME
# Log: $BORG_LOG_DIR/backup.log   Status: borg-uebersicht
SHELL=/bin/bash
PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin
MAILTO=""
$((10#$M)) $((10#$H)) * * * root $BORG_DIR/backup.sh >/dev/null 2>&1
EOF
    sudo chmod 644 /etc/cron.d/oserp-backup
    ok "Cron: /etc/cron.d/oserp-backup (täglich $OSERP_BACKUP_TIME als root)"

    # --- root-SSH-Key für die Storage Box --------------------------------------
    if ! sudo bash -c 'ls /root/.ssh/id_* >/dev/null 2>&1'; then
        sudo install -d -m 700 /root/.ssh
        sudo ssh-keygen -q -t ed25519 -N "" -C "storage_backup@$(hostname)" -f /root/.ssh/id_ed25519
        ok "root-SSH-Key erzeugt: /root/.ssh/id_ed25519"
    fi

    if ! borg_env_ready; then
        todo "Borg: $BORG_ENV ausfüllen (oder fertige backup.env hinkopieren), dann: sudo ./install/install.sh --only borg"
        return
    fi

    # Die Storage Box hat eine eingeschränkte Shell: "true" ist dort NICHT erlaubt,
    # "ls" schon — darum ls als Verbindungstest (sonst scheitert er trotz gültigem Key).
    local acct host pubfile
    acct="$(borg_env_get BACKUP_USER)"; host="$acct.your-storagebox.de"
    pubfile="$(sudo bash -c 'ls /root/.ssh/id_ed25519.pub /root/.ssh/id_rsa.pub /root/.ssh/id_ecdsa.pub 2>/dev/null | head -1')"
    sudo bash -c "touch /root/.ssh/known_hosts; ssh-keyscan -p23 '$host' 2>/dev/null >> /root/.ssh/known_hosts; sort -u /root/.ssh/known_hosts -o /root/.ssh/known_hosts"
    box_ok() { sudo ssh -p23 -o BatchMode=yes -o ConnectTimeout=20 "$acct@$host" ls >/dev/null 2>&1; }
    if box_ok; then
        ok "SSH-Zugang zur Storage Box ($acct) funktioniert"
    elif [[ -t 0 ]]; then
        info "root-Key ($pubfile) wird auf der Storage Box eingetragen — es folgt die Passwortabfrage für $acct"
        # install-ssh-key hängt additiv an; ist der Key schon drin, meldet es "already configured -> skip it"
        sudo ssh -p23 -o ConnectTimeout=20 "$acct@$host" install-ssh-key < "$pubfile" || true
        if box_ok; then
            ok "Key eingetragen, Zugang funktioniert"
        else
            warn "Zugang zur Storage Box klappt weiterhin nicht (Key: $pubfile). Prüfen:"
            todo "  sudo ssh -v -p23 $acct@$host ls      # Fehlermeldung ansehen"
            todo "  sudo sh -c 'ssh -p23 $acct@$host install-ssh-key < $pubfile'"
            return
        fi
    else
        todo "Borg: root-Key auf der Storage Box eintragen: sudo sh -c 'ssh -p23 $acct@$host install-ssh-key < $pubfile'"
        return
    fi

    # --- Repository / Erstsicherung -------------------------------------------
    local repo="ssh://$acct@$host:23/./backups/$(borg_env_get REPOSITORY_DIR)"
    if sudo bash -c "source '$BORG_ENV'; borg info '$repo' >/dev/null 2>&1"; then
        ok "Repository vorhanden: $repo"
    elif [[ -t 0 ]]; then
        local a
        read -r -p "Repository fehlt. Jetzt anlegen und Erstsicherung im Hintergrund starten (backup.sh INIT)? [J/n] " a
        if [[ ${a:-J} =~ ^[JjYy]$ ]]; then
            sudo bash -c "cd '$BORG_DIR' && setsid nohup ./backup.sh INIT >'$BORG_LOG_DIR/run.out' 2>&1 </dev/null &"
            ok "Erstsicherung läuft im Hintergrund. Verlauf: sudo tail -f $BORG_LOG_DIR/backup.log  |  sudo $BORG_DIR/progress.sh"
        else
            todo "Erstsicherung: sudo $BORG_DIR/backup.sh INIT"
        fi
    else
        todo "Erstsicherung: sudo $BORG_DIR/backup.sh INIT"
    fi
}

# =============================================================================
#  SCHRITT: kivitendo  (externer Installer)
# =============================================================================
setup_kivitendo() {
    step "kivitendo (externer Installer, optional)"
    if [[ "${OSERP_WITH_KIVITENDO:-0}" != "1" && "${ONLY_MODE:-0}" != "1" ]]; then
        ok "OSERP braucht kein kivitendo mehr — übersprungen (OSERP_WITH_KIVITENDO=1 oder --only kivitendo erzwingt)"
        return
    fi
    if [[ -d /var/www/kivitendo-erp || -d "$OSERP_HOME/kivitendo-erp" ]]; then
        ok "kivitendo scheint bereits vorhanden — überspringe"
        return
    fi
    local tmp="$OSERP_HOME/install-kivitendo"
    info "Klone $KIVI_INSTALLER_REPO nach $tmp"
    as_user "rm -rf '$tmp' && git clone '$KIVI_INSTALLER_REPO' '$tmp'" \
        || { warn "Klonen fehlgeschlagen — Installer manuell ausführen"; return 0; }
    local runner
    runner="$(as_user "ls '$tmp'/install*.sh '$tmp'/setup*.sh 2>/dev/null | head -n1" || true)"
    if [[ -n "$runner" ]]; then
        warn "kivitendo-Installer gefunden: $runner"
        todo "Bitte prüfen und ausführen: sudo bash '$runner'  (legt kivitendo_auth + Firmen-DBs an)"
    else
        todo "Kein install*.sh im Repo gefunden — README von $KIVI_INSTALLER_REPO befolgen"
    fi
    todo "Danach OSERP-Schema einspielen: in der UI angemeldet -> POST /api/update/ {action:updateSchema}"
    todo "  bzw. Firmen-DBs sind rohe kivitendo-Dumps (project_kivitendo_no_custom_tables)"
}

# =============================================================================
#  SCHRITT: healthcheck
# =============================================================================
healthcheck() {
    step "Abschluss-Checks"
    local ok_all=1
    _chk() { # name  cmd
        if eval "$2" >/dev/null 2>&1; then ok "$1"; else warn "$1 — prüfen"; ok_all=0; fi
    }
    _chk "Apache aktiv"        "systemctl is-active --quiet apache2"
    _chk "PostgreSQL aktiv"    "systemctl is-active --quiet postgresql"
    _chk "PHP-FPM aktiv"       "systemctl is-active --quiet php*-fpm || pgrep -f php-fpm"
    _chk "SSE :3001"           "curl -m3 -so /dev/null http://127.0.0.1:3001/events"
    _chk "HTTP :80"            "curl -m3 -so /dev/null http://127.0.0.1/"
    # Echter PHP-Ausführungstest: erkennt "Primary script unknown" (HTTP 404), z. B. wenn
    # php-fpm die www-data-Gruppe $OSERP_USER noch nicht geladen hat (siehe setup_permissions).
    # getClients braucht keine gültige Session; alles außer 404 = PHP läuft.
    _chk "API-PHP :80/api"     "[ \"\$(curl -m3 -s -o /dev/null -w '%{http_code}' -X POST -H 'Content-Type: application/json' -d '{\"action\":\"getClients\"}' http://127.0.0.1/api/)\" != 404 ]"
    want ollama  && _chk "Ollama :11434" "curl -m3 -so /dev/null http://127.0.0.1:11434/"
    if want dyndns && sudo test -f "$DYNDNS_CONF" && ! sudo grep -q "BITTE-EINTRAGEN" "$DYNDNS_CONF"; then
        _chk "DynDNS-Timer aktiv" "systemctl is-active --quiet oserp-dyndns.timer"
    fi
    if want borg && borg_env_ready; then
        _chk "Borg-Backup-Cron"   "test -f /etc/cron.d/oserp-backup && test -x $BORG_DIR/backup.sh"
    fi
    local url="http://localhost"
    if [[ "$OSERP_SERVER_NAME" != localhost ]]; then
        if check_public_http; then
            url="http://$OSERP_SERVER_NAME"
            if sudo test -f "/etc/letsencrypt/live/$OSERP_SERVER_NAME/fullchain.pem"; then
                _chk "HTTPS https://$OSERP_SERVER_NAME" "curl -4 -m8 -so /dev/null https://$OSERP_SERVER_NAME/"
                url="https://$OSERP_SERVER_NAME"
            fi
        else
            ok_all=0
        fi
    fi
    echo
    if [[ $ok_all -eq 1 ]]; then
        ok "Grund-Stack läuft. URL: $url"
        if [[ ! -f "$OSERP_ROOT/backend/config/settings.ini" ]]; then
            info "Nächster Schritt: Setup-Assistent unter $url/setup (Datenbank-Passwort: $OSERP_HOME/.oserp-db-password)"
        fi
    else
        warn "Einzelne Checks offen — Details siehe oben / journalctl."
    fi
    echo
    info "Offene manuelle Schritte oben mit [TODO] markiert (Setup-Assistent, Asterisk, ggf. Borg)."
}

# =============================================================================
#  Ablauf
# =============================================================================
declare -A STEP_FN=(
  [packages]=install_packages [php_fpm]=setup_php_fpm [node_build]=node_build
  [database]=setup_database [config]=setup_config [permissions]=setup_permissions [apache]=setup_apache
  [portforward]=setup_portforward [tls]=setup_tls
  [sse]=setup_sse [update]=setup_update [emaileingang]=setup_emaileingang [auftragsbestaetigung]=setup_auftragsbestaetigung [whisper]=setup_whisper [fsscanner]=setup_fsscanner [fseingang]=setup_fseingang [ollama]=setup_ollama [anpr]=setup_anpr
  [go2rtc]=setup_go2rtc [camera_monitor]=setup_camera_monitor
  [camera_sudoers]=setup_camera_sudoers [cron]=setup_cron [dyndns]=setup_dyndns
  [asterisk]=setup_asterisk
  [borg]=setup_borg [kivitendo]=setup_kivitendo [healthcheck]=healthcheck
)

for s in "${ALL_STEPS[@]}"; do
    want "$s" || continue
    "${STEP_FN[$s]}"
done

echo
ok "Installer durchgelaufen. Bei Bedarf einzelne Schritte erneut: ./install/install.sh --only <schritt>"
