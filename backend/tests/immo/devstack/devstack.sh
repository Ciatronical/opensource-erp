#!/usr/bin/env bash
# backend/tests/immo/devstack/devstack.sh
#
# Isolierte Entwicklungs-Umgebung für die Erweiterung "immo": eigene Kopie der Firmen- und der Auth-Datenbank,
# eigener PHP-Entwicklungsserver, optional eigener Vite-Server. Die echten Datenbanken werden nur gelesen
# (pg_dump), nie verändert. Alle Ziel-Datenbanken müssen mit oserp_immo_ beginnen.
#
#   devstack.sh setup            Datenbanken anlegen, Schema einspielen, Einstellungen schreiben
#   devstack.sh start [--vite]   PHP-Server (und mit --vite den Vite-Server) starten
#   devstack.sh stop | status
#   devstack.sh reapply [Datei]  Schema neu einspielen (nach neuem Bau)
#   devstack.sh reset            alles verwerfen und neu aufbauen (stop + setup + start)
#   devstack.sh call <fn> '<json>'   immoCall als angemeldeter Testbenutzer
#   devstack.sh batch '<json-liste>' immoBatch
#   devstack.sh sql '<anweisung>'    SQL auf oserp_immo_dev (psql)
#   devstack.sh login            Anmeldung prüfen / Cookie erneuern
#
# Umgebungsvariablen: DEVSTACK_WORK, DEVSTACK_API_PORT (8791), DEVSTACK_VITE_PORT (5791), IMMO_SCHEMA (Schema-Datei,
# Standard: offizielle company_schema.sql), DEVSTACK_TEMPLATE (Vorlage der Firmen-DB, Standard vermietung)
set -euo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO="$(cd "$HERE/../../../.." && pwd)"
WORK="${DEVSTACK_WORK:-/tmp/claude-1000/s/401206789902/scratchpad/immo/work/devstack}"
API_PORT="${DEVSTACK_API_PORT:-8791}"
VITE_PORT="${DEVSTACK_VITE_PORT:-5791}"
DEV_DB="oserp_immo_dev"
AUTH_DB="oserp_immo_auth"
TEMPLATE="${DEVSTACK_TEMPLATE:-vermietung}"
INI_NAME="immo-dev.ini"                       # Dateiname in backend/config/ (Verknüpfung auf die Datei unter $WORK)
TEST_USER="immotest"
TEST_PASS="immotest-Dev1"                     # gilt nur in der Kopie der Auth-Datenbank
PG=(-h localhost -U postgres)
SCHEMA_FILE="${IMMO_SCHEMA:-}"

die() { echo "FEHLER: $*" >&2; exit 1; }

guard_db() {
    [[ "$1" =~ ^oserp_immo_[a-z0-9_]+$ ]] || die "Ziel-Datenbank '$1' beginnt nicht mit oserp_immo_ - Abbruch"
}
guard_db "$DEV_DB"; guard_db "$AUTH_DB"

# php ohne Umgebungs-Umlenkung (der Helfer nutzt die echten Zugangsdaten nur zum Anlegen der Wegwerf-DB)
php_real() { env -u OSERP_SETTINGS_INI_FILE php "$@"; }
psql_db() { local db="$1"; shift; guard_db "$db"; psql "${PG[@]}" -X -q -v ON_ERROR_STOP=1 -d "$db" "$@"; }
real_ini_value() { sed -n "s/^$1[[:space:]]*=[[:space:]]*\"\{0,1\}\([^\"]*\)\"\{0,1\}[[:space:]]*$/\1/p" "$REPO/backend/config/settings.ini" | head -1; }
pidfile() { echo "$WORK/$1.pid"; }
is_running() { local f; f="$(pidfile "$1")"; [[ -f "$f" ]] && kill -0 "$(cat "$f")" 2>/dev/null; }

cmd_setup() {
    mkdir -p "$WORK"; chmod 700 "$WORK"
    local real_auth; real_auth="$(real_ini_value auth_db)"
    [[ -n "$real_auth" ]] || die "auth_db in backend/config/settings.ini nicht gefunden"

    echo "== Firmen-Datenbank $DEV_DB (Kopie von $TEMPLATE)"
    DEVSTACK_DEV_DB="$DEV_DB" IMMO_TEST_TEMPLATE="$TEMPLATE" php_real "$HERE/devstack-db.php" create
    cmd_schema_inner

    echo "== Auth-Datenbank $AUTH_DB (Kopie von $real_auth)"
    psql "${PG[@]}" -X -q -d postgres -c "DROP DATABASE IF EXISTS \"$AUTH_DB\" WITH (FORCE)" -c "CREATE DATABASE \"$AUTH_DB\""
    pg_dump "${PG[@]}" "$real_auth" | psql "${PG[@]}" -X -q -d "$AUTH_DB" -o /dev/null 2>"$WORK/auth-restore.log" || true
    local hash; hash="$(php_real "$HERE/devstack-db.php" hash "$TEST_USER" "$TEST_PASS")"
    # Wichtig: nur der Mandant der Vorlage bleibt und zeigt auf die Wegwerf-DB; keine andere Firma ist erreichbar
    psql_db "$AUTH_DB" -v tpl="$TEMPLATE" -v dev="$DEV_DB" -v u="$TEST_USER" -v h="$hash" <<'SQL'
DELETE FROM auth.session_oserp;
DELETE FROM auth.session;
DELETE FROM auth.login_attempts;
UPDATE auth.clients SET dbname = :'dev', name = 'Immo-Entwicklung (Kopie von ' || :'tpl' || ')' WHERE dbname = :'tpl';
DELETE FROM auth.clients WHERE dbname <> :'dev';
INSERT INTO auth."user" (login, password) VALUES (:'u', :'h')
    ON CONFLICT (login) DO UPDATE SET password = EXCLUDED.password;
INSERT INTO auth.clients_users (client_id, user_id)
    SELECT c.id, x.id FROM auth.clients c, auth."user" x WHERE x.login = :'u' ON CONFLICT DO NOTHING;
INSERT INTO auth.user_group (user_id, group_id)
    SELECT x.id, g.id FROM auth."user" x, auth."group" g WHERE x.login = :'u' ON CONFLICT DO NOTHING;
DELETE FROM auth.user_config WHERE user_id = (SELECT id FROM auth."user" WHERE login = :'u') AND cfg_key = 'oserp_admin';
INSERT INTO auth.user_config (user_id, cfg_key, cfg_value) SELECT id, 'oserp_admin', '1' FROM auth."user" WHERE login = :'u';
SQL
    psql_db "$AUTH_DB" -Atc "SELECT 'Mandanten in der Auth-Kopie: ' || count(*) || ' (' || string_agg(dbname, ',') || ')' FROM auth.clients"

    echo "== Einstellungsdatei"
    write_settings
    echo "Fertig. Weiter mit: $0 start [--vite]"
}

write_settings() {
    local real="$REPO/backend/config/settings.ini" ini="$WORK/settings.ini"
    [[ -f "$real" ]] || die "backend/config/settings.ini fehlt"
    umask 077
    awk -v auth="$AUTH_DB" -v work="$WORK" '
        /^auth_db[[:space:]]*=/      { print "auth_db = \"" auth "\""; next }
        /^cookie_name[[:space:]]*=/  { print "cookie_name = \"oserp_immo_dev\""; next }
        /^debug_log_file[[:space:]]*=/ { print "debug_log_file = \"" work "/debug.log\""; next }
        /^backup_dir[[:space:]]*=/   { next }
        { print }
        /^\[system\]/                { print "backup_dir = \"" work "/backups/\"" }
    ' "$real" > "$ini"
    chmod 600 "$ini"
    mkdir -p "$WORK/backups"
    # backend/config/ kennt nur Dateinamen (config.php); die Verknüpfung zeigt aus dem Repo heraus auf die Datei unter $WORK
    ln -sfn "$ini" "$REPO/backend/config/$INI_NAME"
    # lokal ignorieren, damit die Verknüpfung nie in einen Commit gerät (keine Änderung an .gitignore)
    local ex="$REPO/.git/info/exclude"
    if [[ -f "$ex" ]] && ! grep -qx "backend/config/$INI_NAME" "$ex"; then echo "backend/config/$INI_NAME" >> "$ex"; fi
    echo "Einstellungen: $ini (Rechte 600), Verknüpfung backend/config/$INI_NAME"
}

cmd_schema_inner() {
    echo "== Schema einspielen"
    local args=()
    [[ -n "$SCHEMA_FILE" ]] && args=("$SCHEMA_FILE")
    DEVSTACK_DEV_DB="$DEV_DB" php_real "$HERE/devstack-db.php" schema "${args[@]}"
    DEVSTACK_DEV_DB="$DEV_DB" php_real "$HERE/devstack-db.php" activate
    DEVSTACK_DEV_DB="$DEV_DB" php_real "$HERE/devstack-db.php" checksum
}

cmd_reapply() { [[ $# -gt 0 ]] && SCHEMA_FILE="$1"; cmd_schema_inner; }

cmd_start() {
    local vite=0; [[ "${1:-}" == "--vite" ]] && vite=1
    [[ -f "$WORK/settings.ini" ]] || die "Zuerst: $0 setup"
    mkdir -p "$WORK"
    if is_running php; then echo "PHP-Server läuft bereits (PID $(cat "$(pidfile php)"))"; else
        ss -ltn "sport = :$API_PORT" | grep -q LISTEN && die "Port $API_PORT ist belegt"
        OSERP_SETTINGS_INI_FILE="$INI_NAME" PHP_CLI_SERVER_WORKERS=4 setsid nohup php \
            -d display_errors=0 -d upload_max_filesize=64M -d post_max_size=70M -d memory_limit=512M -d max_execution_time=120 \
            -S "127.0.0.1:$API_PORT" -t "$REPO/backend" "$HERE/router.php" > "$WORK/php.log" 2>&1 < /dev/null &
        echo $! > "$(pidfile php)"
        for _ in $(seq 1 40); do curl -s --max-time 3 -o /dev/null "http://127.0.0.1:$API_PORT/api/" && break; sleep 0.25; done
        is_running php || die "PHP-Server startet nicht (siehe $WORK/php.log)"
        echo "PHP-Server: http://127.0.0.1:$API_PORT (PID $(cat "$(pidfile php)"))"
    fi
    if [[ $vite -eq 1 ]]; then
        if is_running vite; then echo "Vite läuft bereits (PID $(cat "$(pidfile vite)"))"; else
            ss -ltn "sport = :$VITE_PORT" | grep -q LISTEN && die "Port $VITE_PORT ist belegt"
            ( cd "$REPO"
              export DEVSTACK_WORK="$WORK" DEVSTACK_API_PORT="$API_PORT" DEVSTACK_VITE_PORT="$VITE_PORT"
              setsid nohup node_modules/.bin/vite --configLoader native --config "$HERE/vite.devstack.config.mjs" \
                  > "$WORK/vite.log" 2>&1 < /dev/null &
              echo $! > "$(pidfile vite)" )
            for _ in $(seq 1 120); do curl -s --max-time 3 -o /dev/null "http://127.0.0.1:$VITE_PORT/" && break; sleep 0.5; done
            is_running vite || die "Vite startet nicht (siehe $WORK/vite.log)"
            echo "Vite: http://127.0.0.1:$VITE_PORT (PID $(cat "$(pidfile vite)")), /api -> PHP-Server"
        fi
    fi
}

cmd_stop() {
    local n pid
    for n in vite php; do
        if is_running "$n"; then
            pid="$(cat "$(pidfile "$n")")"
            pkill -TERM -P "$pid" 2>/dev/null || true
            kill "$pid" 2>/dev/null || true
            echo "$n gestoppt (PID $pid)"
        fi
        rm -f "$(pidfile "$n")"
    done
}

cmd_status() {
    local n
    for n in php vite; do
        if is_running "$n"; then echo "$n: läuft (PID $(cat "$(pidfile "$n")"))"; else echo "$n: aus"; fi
    done
    echo "API:   http://127.0.0.1:$API_PORT/api/immo/   Oberfläche (Vite): http://127.0.0.1:$VITE_PORT/"
    echo "Login: $TEST_USER / $TEST_PASS (nur in der Kopie $AUTH_DB gültig), Mandant -> $DEV_DB"
    psql "${PG[@]}" -Atqc "SELECT 'DB '||datname FROM pg_database WHERE datname IN ('$DEV_DB','$AUTH_DB') ORDER BY 1" -d postgres
}

cmd_reset() { cmd_stop; cmd_setup; cmd_start "$@"; }

client_id() { psql_db "$AUTH_DB" -Atc "SELECT id FROM auth.clients ORDER BY id LIMIT 1"; }

cmd_login() {
    is_running php || die "PHP-Server läuft nicht: $0 start"
    local out
    out="$(curl -s -c "$WORK/cookies.txt" -H 'Content-Type: application/json' \
        --data "$(php "$HERE/json-tool.php" login "$TEST_USER" "$TEST_PASS" "$(client_id)")" "http://127.0.0.1:$API_PORT/api/")"
    [[ "$(echo "$out" | php "$HERE/json-tool.php" field success)" == "true" ]] || { echo "$out" | head -c 600; die "Anmeldung fehlgeschlagen"; }
    echo "angemeldet als $TEST_USER"
}

post_api() {   # $1 = Pfad, $2 = JSON-Körper
    is_running php || die "PHP-Server läuft nicht: $0 start"
    [[ -s "$WORK/cookies.txt" ]] || cmd_login >&2
    local out
    out="$(curl -s -b "$WORK/cookies.txt" -H 'Content-Type: application/json' --data "$2" "http://127.0.0.1:$API_PORT$1")"
    if [[ "$out" == *INVALID_SESSION* || "$out" == *NO_SESSION* ]]; then
        cmd_login >&2
        out="$(curl -s -b "$WORK/cookies.txt" -H 'Content-Type: application/json' --data "$2" "http://127.0.0.1:$API_PORT$1")"
    fi
    echo "$out" | php "$HERE/json-tool.php" pretty
}

cmd_call() { [[ $# -ge 1 ]] || die "call <fn> '<json>'"; post_api /api/immo/ "$(php "$HERE/json-tool.php" call "$1" "${2:-{\}}")"; }
cmd_batch() { [[ $# -ge 1 ]] || die "batch '<json-liste>'"; post_api /api/immo/ "$(php "$HERE/json-tool.php" batch "$1")"; }
cmd_sql() { psql_db "$DEV_DB" -c "$1"; }

sub="${1:-help}"; [[ $# -gt 0 ]] && shift
case "$sub" in
    setup)   cmd_setup ;;
    start)   cmd_start "$@" ;;
    stop)    cmd_stop ;;
    status)  cmd_status ;;
    reapply) cmd_reapply "$@" ;;
    reset)   cmd_reset "$@" ;;
    login)   cmd_login ;;
    call)    cmd_call "$@" ;;
    batch)   cmd_batch "$@" ;;
    sql)     cmd_sql "$@" ;;
    *)       sed -n '2,22p' "${BASH_SOURCE[0]}" ;;
esac
