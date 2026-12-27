#!/bin/bash
# =============================================================================
#  OpensourceERP unter Windows — Linux-Seite der Einrichtung
# =============================================================================
#  Läuft als root in der WSL-Umgebung "OSERP", aufgerufen von oserp-wsl.ps1.
#  Arbeitsverzeichnis ist der Installationsordner unter Windows; dort liegt
#  opensource-erp.deb.
#
#    prepare               /etc/wsl.conf schreiben (systemd einschalten)
#    install <port> <latex|nolatex>   DEB installieren oder aktualisieren
#
#  Diese Datei braucht Unix-Zeilenenden (LF).
# =============================================================================
set -euo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
DEB_SRC="$HERE/opensource-erp.deb"
export DEBIAN_FRONTEND=noninteractive

prepare() {
    # systemd: Apache, PHP-FPM, PostgreSQL und der SSE-Dienst starten damit von
    # selbst. Kein Anhängen der Windows-Pfade an PATH — sonst fände das Backend
    # im Zweifel node.exe oder php.exe von Windows.
    cat > /etc/wsl.conf <<'CONF'
[boot]
systemd=true

[network]
hostname=oserp

[interop]
appendWindowsPath=false

[user]
default=root
CONF
    echo "wsl.conf geschrieben"
}

wait_for_systemd() {
    local i
    for i in $(seq 1 60); do
        if [ -d /run/systemd/system ]; then
            case "$(systemctl is-system-running 2>/dev/null || true)" in
                running|degraded) return 0 ;;
            esac
        fi
        sleep 2
    done
    echo "WARNUNG: systemd ist nicht hochgefahren — Dienste starten erst nach einem Neustart der Umgebung" >&2
}

install_deb() {   # $1 = latex | nolatex
    local opts=()
    [ "${1:-latex}" = nolatex ] && opts+=(--no-install-recommends)
    # Kopie ins Linux-Dateisystem: apt (Benutzer _apt) kann auf /mnt/c nicht zugreifen
    install -m 644 "$DEB_SRC" /var/cache/opensource-erp.deb
    apt-get update
    apt-get install -y "${opts[@]}" /var/cache/opensource-erp.deb
    rm -f /var/cache/opensource-erp.deb
}

case "${1:-}" in
    prepare)
        prepare
        ;;
    install)
        PORT="${2:-8080}"
        wait_for_systemd
        # Port vor der Installation hinterlegen: das Paket übernimmt ihn
        if [ ! -f /etc/default/opensource-erp ]; then
            cat > /etc/default/opensource-erp <<CONF
# OpensourceERP — Einstellungen des Pakets (angelegt vom Windows-Installer).
# Nach einer Änderung:  dpkg-reconfigure opensource-erp
OSERP_HTTP_PORT=$PORT
OSERP_SERVER_NAME=localhost
CONF
        fi
        install_deb "${3:-latex}"
        ;;
    *)
        echo "Aufruf: $0 prepare | install <port> <latex|nolatex>" >&2
        exit 1
        ;;
esac
