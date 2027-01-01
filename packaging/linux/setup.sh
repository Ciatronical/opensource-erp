#!/bin/bash
# =============================================================================
#  OpensourceERP — Einrichtung der Pakete für RPM- und pacman-Distributionen
# =============================================================================
#  Installiert als /usr/lib/opensource-erp/setup.sh. Die Pakete
#  (packaging/build-linux.sh) rufen es nach der Installation und nach jeder
#  Aktualisierung auf; von Hand nach einer Änderung der Einstellungen:
#      sudo /usr/lib/opensource-erp/setup.sh
#
#  Erledigt dasselbe wie packaging/deb/postinst unter Debian, nur für
#    - Fedora, RHEL, Rocky Linux, AlmaLinux (Apache "httpd", Benutzer apache,
#      SELinux, firewalld)
#    - Arch Linux und Ableger wie Manjaro, EndeavourOS (Apache "httpd",
#      Benutzer http)
#
#  Schritte: Verzeichnisse und Rechte, PHP (Grenzen, Erweiterungen),
#  PostgreSQL (Cluster, Rolle "oserp", settings.ini), Apache (vHost),
#  SELinux und Firewall, SSE-Dienst, Cron.
#
#  Idempotent. Einstellungen: /etc/default/opensource-erp (Port, Hostname).
#  Datenbankzugang: Rolle "oserp" (CREATEDB), Passwort in
#  /etc/opensource-erp/db-password (root, 0600) und in settings.ini.
#  Auth-Datenbank, Administrator und erste Firma legt der Setup-Assistent im
#  Browser an.
#
#  Aufruf:  setup.sh [fresh|upgrade]
#    fresh    Erstinstallation (Firewall öffnen, Begrüßungstext)
#    upgrade  Aktualisierung oder erneuter Lauf (Vorgabe)
# =============================================================================
set -e

MODE="${1:-upgrade}"
APP=/opt/opensource-erp
SHARE=/usr/share/opensource-erp
DEFAULTS=/etc/default/opensource-erp
STATE_DIR=/etc/opensource-erp
PW_FILE="$STATE_DIR/db-password"
SETTINGS="$APP/backend/config/settings.ini"
DB_ROLE=oserp

info() { echo "opensource-erp: $*"; }
warn() { echo "opensource-erp: WARNUNG: $*" >&2; }

[ "$(id -u)" = 0 ] || { echo "Nur als root ausführbar." >&2; exit 1; }

# --------------------------------------------------------------------------
#  Distribution
# --------------------------------------------------------------------------
ID=""; ID_LIKE=""
# shellcheck disable=SC1091
[ -f /etc/os-release ] && . /etc/os-release
case " $ID $ID_LIKE " in
    *" arch "*)
        FAMILY=arch
        WEB_USER=http
        FPM_SOCK=/run/php-fpm/php-fpm.sock
        PHP_INI_DIR=/etc/php/conf.d
        APACHE_CONF=/etc/httpd/conf/extra/opensource-erp.conf
        PG_DATA=/var/lib/postgres/data
        CRON_SVC=cronie
        ;;
    *" fedora "*|*" rhel "*|*" centos "*)
        FAMILY=rhel
        WEB_USER=apache
        FPM_SOCK=/run/php-fpm/www.sock
        PHP_INI_DIR=/etc/php.d
        APACHE_CONF=/etc/httpd/conf.d/opensource-erp.conf
        PG_DATA=/var/lib/pgsql/data
        CRON_SVC=crond
        ;;
    *)
        warn "Unbekannte Distribution '$ID' — OpensourceERP wurde entpackt, aber nicht eingerichtet."
        exit 0
        ;;
esac
APACHE_SVC=httpd
FPM_SVC=php-fpm

# systemd läuft nicht überall (Container, chroot). Dann wird nur eingerichtet, nicht gestartet.
have_systemd() { [ -d /run/systemd/system ]; }
svc() {   # svc <aktion> <dienst>
    have_systemd || return 0
    systemctl "$1" "$2" >/dev/null 2>&1 || warn "systemctl $1 $2 fehlgeschlagen"
}

# Laufzeitverzeichnisse (/run/postgresql, /run/php-fpm, /run/httpd) legt systemd
# sonst erst beim nächsten Start an: Kommen Datenbank und Webserver im selben
# Installationslauf wie dieses Paket, fehlen sie noch und die Dienste starten nicht.
# Dasselbe gilt unter Arch für die Systembenutzer (postgres, http): pacman legt
# sie erst am Ende der Transaktion an, also nach diesem Skript.
if command -v systemd-sysusers >/dev/null 2>&1; then
    systemd-sysusers >/dev/null 2>&1 || true
fi
if have_systemd && command -v systemd-tmpfiles >/dev/null 2>&1; then
    for t in postgresql php-fpm httpd apache; do
        [ -f "/usr/lib/tmpfiles.d/$t.conf" ] && systemd-tmpfiles --create "$t.conf" >/dev/null 2>&1 || true
    done
fi

# --------------------------------------------------------------------------
#  Einstellungen
# --------------------------------------------------------------------------
if [ ! -f "$DEFAULTS" ]; then
    mkdir -p "$(dirname "$DEFAULTS")"
    cat > "$DEFAULTS" <<'EOF'
# OpensourceERP — Einstellungen des Pakets.
# Nach einer Änderung:  sudo /usr/lib/opensource-erp/setup.sh

# Port, auf dem Apache OpensourceERP ausliefert.
OSERP_HTTP_PORT=80

# Öffentlicher Hostname (ServerName des vHosts). "localhost" = nur im LAN.
OSERP_SERVER_NAME=localhost
EOF
fi
OSERP_HTTP_PORT=80
OSERP_SERVER_NAME=localhost
# shellcheck disable=SC1090
. "$DEFAULTS"
case "$OSERP_HTTP_PORT" in
    ''|*[!0-9]*) warn "OSERP_HTTP_PORT='$OSERP_HTTP_PORT' ist keine Zahl — nehme 80"; OSERP_HTTP_PORT=80 ;;
esac
case "$OSERP_SERVER_NAME" in
    ''|*[!A-Za-z0-9.-]*) warn "OSERP_SERVER_NAME='$OSERP_SERVER_NAME' ist ungültig — nehme localhost"; OSERP_SERVER_NAME=localhost ;;
esac

# --------------------------------------------------------------------------
#  Verzeichnisse, in die der Webserver schreibt
# --------------------------------------------------------------------------
RW_DIRS="backend/config backend/log backend/tmp backend/data backend/templates backups log"
for d in $RW_DIRS; do
    mkdir -p "$APP/$d"
    chown "$WEB_USER:$WEB_USER" "$APP/$d"
done
chmod 0750 "$APP/backend/config"
mkdir -p /var/lib/oserp/acme

# --------------------------------------------------------------------------
#  SELinux (Fedora, RHEL): Kontexte und Schalter
# --------------------------------------------------------------------------
#  Apache und PHP-FPM laufen als httpd_t. Sie dürfen das Programm lesen, in die
#  Datenverzeichnisse schreiben, die Datenbank und den SSE-Dienst erreichen und
#  nach außen verbinden (E-Mail, Schnittstellen).
if command -v selinuxenabled >/dev/null 2>&1 && selinuxenabled; then
    if command -v semanage >/dev/null 2>&1; then
        semanage fcontext -a -t httpd_sys_content_t "$APP(/.*)?" >/dev/null 2>&1 \
            || semanage fcontext -m -t httpd_sys_content_t "$APP(/.*)?" >/dev/null 2>&1 || true
        for d in $RW_DIRS; do
            semanage fcontext -a -t httpd_sys_rw_content_t "$APP/$d(/.*)?" >/dev/null 2>&1 \
                || semanage fcontext -m -t httpd_sys_rw_content_t "$APP/$d(/.*)?" 2>/dev/null || true
        done
        semanage fcontext -a -t httpd_sys_content_t "/var/lib/oserp(/.*)?" 2>/dev/null || true
        restorecon -R "$APP" /var/lib/oserp 2>/dev/null || true
        # Abweichender Port: Apache darf nur auf bekannten HTTP-Ports lauschen
        case "$OSERP_HTTP_PORT" in
            80|443|8080|8443) : ;;
            *) semanage port -a -t http_port_t -p tcp "$OSERP_HTTP_PORT" 2>/dev/null || true ;;
        esac
    else
        warn "semanage fehlt (Paket policycoreutils-python-utils) — SELinux-Kontexte wurden nicht gesetzt"
    fi
    setsebool -P httpd_can_network_connect 1 2>/dev/null || warn "SELinux-Schalter httpd_can_network_connect ließ sich nicht setzen"
    setsebool -P httpd_can_network_connect_db 1 2>/dev/null || true
    setsebool -P httpd_can_sendmail 1 2>/dev/null || true
    # LaTeX, Poppler und pg_dump werden vom Backend gestartet und schreiben in backend/tmp
    setsebool -P httpd_execmem 1 2>/dev/null || true
fi

# --------------------------------------------------------------------------
#  PHP: Grenzen und (Arch) Erweiterungen
# --------------------------------------------------------------------------
mkdir -p "$PHP_INI_DIR"
{
    echo "; OpensourceERP: Obergrenze für Anfragen mit Datei-Anhängen (Paket opensource-erp)"
    echo "post_max_size = 128M"
    echo "upload_max_filesize = 128M"
    echo "memory_limit = 512M"
    if [ "$FAMILY" = arch ]; then
        # Arch liefert die Erweiterungen mit, schaltet aber nur wenige ein
        EXT_DIR="$(php -n -r 'echo ini_get("extension_dir");' 2>/dev/null || true)"
        LOADED=" $(php -n -c /etc/php/php.ini -m 2>/dev/null | tr 'A-Z\n' 'a-z ') "
        echo
        echo "; Erweiterungen, die OpensourceERP braucht"
        for e in bcmath calendar exif gd iconv intl pdo_pgsql pgsql sodium zip; do
            name="$e"; [ "$e" = pdo_pgsql ] && name="pdo_pgsql"
            case "$LOADED" in *" $name "*) continue ;; esac
            [ -n "$EXT_DIR" ] && [ -f "$EXT_DIR/$e.so" ] && echo "extension=$e"
        done
    fi
} > "$PHP_INI_DIR/90-opensource-erp.ini"
svc enable "$FPM_SVC"
svc restart "$FPM_SVC"

# --------------------------------------------------------------------------
#  PostgreSQL: Cluster, Rolle "oserp" und settings.ini mit dem Zugang
# --------------------------------------------------------------------------
#  Nur solange es keine settings.ini gibt. Eine vorhandene Konfiguration
#  (auch eine gegen einen anderen Server) bleibt unangetastet.
pg_sql() { runuser -u postgres -- psql -X -Atq -v ON_ERROR_STOP=1 "$@"; }

if [ ! -f "$SETTINGS" ]; then
    if id postgres >/dev/null 2>&1 && [ ! -f "$PG_DATA/PG_VERSION" ]; then
        info "lege den PostgreSQL-Cluster an ($PG_DATA)"
        if [ "$FAMILY" = rhel ]; then
            PGSETUP_INITDB_OPTIONS="--auth-local=peer --auth-host=scram-sha-256 --encoding=UTF8" \
                postgresql-setup --initdb >/dev/null 2>&1 || warn "postgresql-setup --initdb ist fehlgeschlagen"
        else
            mkdir -p "$PG_DATA"
            chown postgres:postgres "$PG_DATA"
            runuser -u postgres -- initdb -D "$PG_DATA" --encoding=UTF8 --locale=C.UTF-8 \
                --auth-local=peer --auth-host=scram-sha-256 >/dev/null 2>&1 || warn "initdb ist fehlgeschlagen"
        fi
    fi
    # Die Rolle meldet sich über localhost mit Passwort an. Fedora und RHEL
    # verlangen dort in der Vorgabe "ident" — zwei eigene Zeilen davor setzen.
    HBA="$PG_DATA/pg_hba.conf"
    if [ -f "$HBA" ] && ! grep -q 'opensource-erp' "$HBA"; then
        tmp="$(mktemp)"
        {
            echo "# opensource-erp: Rolle $DB_ROLE meldet sich über localhost mit Passwort an"
            echo "host    all    $DB_ROLE    127.0.0.1/32    scram-sha-256"
            echo "host    all    $DB_ROLE    ::1/128         scram-sha-256"
            cat "$HBA"
        } > "$tmp"
        cat "$tmp" > "$HBA"
        rm -f "$tmp"
    fi
    svc enable postgresql
    svc restart postgresql
    PG_OK=0
    if command -v psql >/dev/null 2>&1 && id postgres >/dev/null 2>&1; then
        for _ in 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15; do
            if pg_sql -c 'SELECT 1' >/dev/null 2>&1; then PG_OK=1; break; fi
            sleep 1
        done
    fi
    if [ "$PG_OK" = 1 ]; then
        mkdir -p "$STATE_DIR"
        chmod 0755 "$STATE_DIR"
        if [ ! -s "$PW_FILE" ]; then
            PW="$(head -c 64 /dev/urandom | base64 -w0 | tr -dc 'A-Za-z0-9')"
            ( umask 077; printf '%s\n' "${PW:0:24}" > "$PW_FILE" )
        fi
        chmod 0600 "$PW_FILE"
        PW="$(cat "$PW_FILE")"
        # Passwort besteht nur aus Buchstaben und Ziffern, Rollenname ist fest
        pg_sql >/dev/null <<EOF
SET password_encryption = 'scram-sha-256';
DO \$\$ BEGIN
    IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = '$DB_ROLE') THEN
        CREATE ROLE "$DB_ROLE" LOGIN CREATEDB;
    END IF;
END \$\$;
ALTER ROLE "$DB_ROLE" WITH LOGIN CREATEDB PASSWORD '$PW';
EOF
        PG_PORT="$(pg_sql -c 'SHOW port' 2>/dev/null || echo 5432)"
        # Gleiche Verschleierung wie setupEnc() in backend/api/setup/setup.php
        PW_ENC="$(php -r 'echo base64_encode($argv[1] ^ str_repeat("k", strlen($argv[1])));' "$PW")"
        ( umask 027
          cat > "$SETTINGS" <<EOF
; config/settings.ini
; OpensourceERP Konfigurationsdatei
;
; WICHTIG: Diese Datei enthält sensible Zugangsdaten!
;
; Erstellt durch das Paket opensource-erp: $(date '+%Y-%m-%d %H:%M:%S')

[database]
host = "127.0.0.1"
port = "$PG_PORT"
auth_db = "oserp_auth"
auth_user = "$DB_ROLE"
auth_pass = "$PW_ENC"

[session]
cookie_name = "opensource_erp"
cookie_same_site = "Strict"

[logging]
max_log_size = 10485760

[system]
timezone = "Europe/Berlin"
debug = false
templates_dir = "templates"

EOF
        )
        chown "$WEB_USER:$WEB_USER" "$SETTINGS"
        chmod 0640 "$SETTINGS"
        info "PostgreSQL-Rolle '$DB_ROLE' eingerichtet, Zugang steht in $SETTINGS"
    else
        warn "Kein lokaler PostgreSQL-Server erreichbar — der Setup-Assistent fragt den Datenbankzugang ab"
    fi
fi
# settings.ini und Datenverzeichnisse tragen nach dem Anlegen den richtigen SELinux-Kontext
command -v restorecon >/dev/null 2>&1 && restorecon -R "$APP/backend/config" 2>/dev/null || true

# --------------------------------------------------------------------------
#  Apache
# --------------------------------------------------------------------------
TLS_LINE=""
if [ -f "/etc/letsencrypt/live/$OSERP_SERVER_NAME/fullchain.pem" ]; then
    TLS_LINE="Define OSERP_TLS"
fi
LISTEN_LINE=""
# Port 80 steht schon in httpd.conf, 443 in der TLS-Konfiguration — ein zweites Listen wäre ein Fehler
if [ "$OSERP_HTTP_PORT" != 80 ] && [ "$OSERP_HTTP_PORT" != 443 ]; then
    LISTEN_LINE="Listen $OSERP_HTTP_PORT"
fi
mkdir -p "$(dirname "$APACHE_CONF")"
cat > "$APACHE_CONF" <<EOF
# Automatisch erzeugt vom Paket opensource-erp — NICHT von Hand editieren.
# Einstellungen stehen in $DEFAULTS (danach: /usr/lib/opensource-erp/setup.sh).
# Der vHost selbst steht in $SHARE/apache/.
<IfModule !proxy_module>
    LoadModule proxy_module modules/mod_proxy.so
</IfModule>
<IfModule !proxy_fcgi_module>
    LoadModule proxy_fcgi_module modules/mod_proxy_fcgi.so
</IfModule>
<IfModule !proxy_http_module>
    LoadModule proxy_http_module modules/mod_proxy_http.so
</IfModule>
<IfModule !rewrite_module>
    LoadModule rewrite_module modules/mod_rewrite.so
</IfModule>
<IfModule !headers_module>
    LoadModule headers_module modules/mod_headers.so
</IfModule>
Define OSERP_ROOT $APP
Define OSERP_PHP_FPM $FPM_SOCK
Define OSERP_SERVER_NAME $OSERP_SERVER_NAME
Define OSERP_HTTP_PORT $OSERP_HTTP_PORT
Define APACHE_LOG_DIR /var/log/httpd
$LISTEN_LINE
$TLS_LINE
Include $SHARE/apache/vhost.conf
EOF
if [ "$FAMILY" = arch ]; then
    # Arch bindet keine Zusatzdateien von selbst ein
    MAIN=/etc/httpd/conf/httpd.conf
    if [ -f "$MAIN" ] && ! grep -q 'conf/extra/opensource-erp.conf' "$MAIN"; then
        printf '\n# OpensourceERP (Paket opensource-erp)\nInclude conf/extra/opensource-erp.conf\n' >> "$MAIN"
    fi
fi
if httpd -t >/dev/null 2>&1; then
    svc enable "$APACHE_SVC"
    svc restart "$APACHE_SVC"
else
    warn "httpd -t meldet einen Fehler — Apache wurde nicht neu gestartet:"
    httpd -t 2>&1 | sed 's/^/    /' >&2 || true
fi

# Firewall (Fedora, RHEL): nur bei der Erstinstallation öffnen — wer den Port
# danach wieder schließt, behält das.
if [ "$MODE" = fresh ] && command -v firewall-cmd >/dev/null 2>&1 && firewall-cmd --state >/dev/null 2>&1; then
    if [ "$OSERP_HTTP_PORT" = 80 ]; then
        firewall-cmd -q --permanent --add-service=http || true
    else
        firewall-cmd -q --permanent --add-port="$OSERP_HTTP_PORT/tcp" || true
    fi
    firewall-cmd -q --reload || true
    info "Firewall: Port $OSERP_HTTP_PORT geöffnet"
fi

# --------------------------------------------------------------------------
#  Cron (Vorlage läuft als www-data — hier als Benutzer des Webservers)
# --------------------------------------------------------------------------
if [ -f "$SHARE/cron" ]; then
    mkdir -p /etc/cron.d
    sed -e "s/ www-data / $WEB_USER /" -e "s/als www-data/als $WEB_USER/" "$SHARE/cron" > /etc/cron.d/opensource-erp
    chmod 0644 /etc/cron.d/opensource-erp
    svc enable "$CRON_SVC"
    svc start "$CRON_SVC"
fi

# --------------------------------------------------------------------------
#  SSE-Server (Echtzeit-Benachrichtigungen)
# --------------------------------------------------------------------------
have_systemd && systemctl daemon-reload >/dev/null 2>&1 || true
svc enable opensource-erp-sse.service
svc restart opensource-erp-sse.service

# --------------------------------------------------------------------------
#  Abschluss
# --------------------------------------------------------------------------
URL="http://localhost"
[ "$OSERP_HTTP_PORT" != 80 ] && URL="$URL:$OSERP_HTTP_PORT"
if [ "$MODE" = fresh ]; then
    cat <<EOF

  OpensourceERP ist installiert.

  Im Browser öffnen:  $URL/
  Der Setup-Assistent legt Administrator und erste Firma an.
  Ohne eigene Angabe gilt zunächst der Zugang admin / admin.

  Port oder Hostname ändern: $DEFAULTS
  Hinweise (Druck/LaTeX, HTTPS, Datensicherung):
    /usr/share/doc/opensource-erp/README

EOF
else
    info "eingerichtet — Schema-Änderungen spielt OpensourceERP bei der nächsten Anmeldung ein ($URL/)"
fi
exit 0
