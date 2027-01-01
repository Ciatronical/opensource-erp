#!/usr/bin/env bash
# =============================================================================
#  OpensourceERP — RPM- und pacman-Paket bauen
# =============================================================================
#  Erzeugt aus einem Bau beide Pakete:
#    packaging/out/opensource-erp-<version>-1.noarch.rpm        Fedora, RHEL, Rocky Linux, AlmaLinux
#    packaging/out/opensource-erp-<version>-1-any.pkg.tar.zst   Arch Linux, Manjaro, EndeavourOS
#
#  Inhalt wie beim DEB: fertig gebaute Oberfläche (dist/), PHP-Abhängigkeiten
#  (backend/vendor/) und SSE-Server — auf dem Zielrechner wird nichts gebaut.
#  Die Einrichtung nach der Installation übernimmt packaging/linux/setup.sh
#  (im Paket: /usr/lib/opensource-erp/setup.sh).
#
#  Gepackt wird mit nfpm (https://nfpm.goreleaser.com) — ein einzelnes Programm,
#  das RPM und pacman-Pakete ohne rpmbuild und makepkg schreibt, also auch auf
#  einem Debian-Baurechner ohne Root.
#
#  Quelle ist der committete Stand (git archive HEAD); mit --worktree die
#  Arbeitskopie im aktuellen Zustand.
#
#  Aufruf:
#    packaging/build-linux.sh                 # beide Pakete aus HEAD
#    packaging/build-linux.sh --only rpm      # nur RPM   (oder: --only pacman)
#    packaging/build-linux.sh --worktree      # Arbeitskopie im aktuellen Zustand (ohne Ignoriertes)
#    packaging/build-linux.sh --vendor DIR    # fertiges backend/vendor übernehmen (ohne composer)
#    packaging/build-linux.sh --keep          # Bauverzeichnis stehen lassen
#
#  Braucht: git, node >= 20 mit npm, nfpm, php + composer (außer mit --vendor).
#  Versionsnummer: die fortlaufende Zahl aus version.json, z. B. 152.
#  Maintainer-Angabe: OSERP_MAINTAINER="Name <mail@example.org>" packaging/build-linux.sh
# =============================================================================
set -Eeuo pipefail

PKG_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO="$(cd "$PKG_DIR/.." && pwd)"
OUT="$PKG_DIR/out"
LNX="$PKG_DIR/linux"
MAINTAINER="${OSERP_MAINTAINER:-Inter-Data (Ciatronical) <noreply@opensourceerp.dev>}"

SOURCE=head
VENDOR_DIR=""
KEEP=0
FORMATS=(rpm archlinux)
while [[ $# -gt 0 ]]; do
    case "$1" in
        --worktree) SOURCE=worktree; shift ;;
        --vendor)   VENDOR_DIR="$(cd "$2" && pwd)"; shift 2 ;;
        --keep)     KEEP=1; shift ;;
        --only)
            case "$2" in
                rpm)    FORMATS=(rpm) ;;
                pacman) FORMATS=(archlinux) ;;
                *) echo "--only erwartet rpm oder pacman" >&2; exit 1 ;;
            esac
            shift 2 ;;
        -h|--help)  sed -n '2,31p' "$0"; exit 0 ;;
        *) echo "Unbekannte Option: $1" >&2; exit 1 ;;
    esac
done

# shellcheck source=lib-stage.sh
. "$PKG_DIR/lib-stage.sh"

step "Voraussetzungen"
oserp_check_tools nfpm

BUILD="$(mktemp -d "${TMPDIR:-/tmp}/oserp-linux.XXXXXX")"
cleanup() { [[ "$KEEP" = 1 ]] && echo "Bauverzeichnis: $BUILD" || rm -rf "$BUILD"; }
trap cleanup EXIT
SRC="$BUILD/src"
STAGE="$BUILD/stage"
APP="$STAGE/app"

step "Quellstand ($SOURCE)"
oserp_stage_source "$SRC"
oserp_build "$SRC"

step "Paketinhalt"
oserp_copy_app "$SRC" "$APP"
# Einheitliche Rechte: Arbeitskopien haben oft 664/775
chmod -R u=rwX,go=rX "$APP"

# Apache: Vorlagen aus install/ — einzige Quelle, hier nur Port und Pfad der
# gemeinsamen Datei angepasst. Die Defines schreibt setup.sh davor.
install -d "$STAGE/apache"
sed -e 's|<VirtualHost \*:80>|<VirtualHost *:${OSERP_HTTP_PORT}>|' \
    -e 's|Include oserp-site-common.conf|Include /usr/share/opensource-erp/apache/common.conf|' \
    "$SRC/install/apacheOpensourceErp.conf" > "$STAGE/apache/vhost.conf"
grep -q 'VirtualHost \*:\${OSERP_HTTP_PORT}' "$STAGE/apache/vhost.conf" \
    || die "vHost-Vorlage hat sich geändert: <VirtualHost *:80> nicht gefunden"
grep -q 'Include /usr/share/opensource-erp/apache/common.conf' "$STAGE/apache/vhost.conf" \
    || die "vHost-Vorlage hat sich geändert: Include oserp-site-common.conf nicht gefunden"
install -m 644 "$SRC/install/apacheOpensourceErp-common.conf" "$STAGE/apache/common.conf"

install -m 755 "$LNX/setup.sh" "$STAGE/setup.sh"
install -m 644 "$LNX/README" "$STAGE/README"
install -m 644 "$PKG_DIR/deb/cron" "$STAGE/cron"
install -m 644 "$SRC/LICENSE" "$STAGE/LICENSE"

# --------------------------------------------------------------------------
#  Skripte der Pakete
# --------------------------------------------------------------------------
S="$STAGE/scripts"
install -d "$S"

# Nicht über eine Installation aus install/install.sh legen (wie deb/preinst)
GUARD='if [ -e /etc/systemd/system/oserp-sse.service ]; then
    echo "opensource-erp: Auf diesem Rechner ist OpensourceERP bereits über install/install.sh" >&2
    echo "  eingerichtet (Dienst oserp-sse). Das Paket würde denselben Port und denselben" >&2
    echo "  SSE-Dienst belegen und wird deshalb nicht installiert." >&2
    exit 1
fi'
# Beim Entfernen: erzeugte Konfiguration weg, Daten bleiben
CLEAN='rm -f /etc/httpd/conf.d/opensource-erp.conf /etc/httpd/conf/extra/opensource-erp.conf \
      /etc/cron.d/opensource-erp /etc/php.d/90-opensource-erp.ini /etc/php/conf.d/90-opensource-erp.ini
if [ -f /etc/httpd/conf/httpd.conf ]; then
    sed -i -e "/^# OpensourceERP (Paket opensource-erp)$/d" -e "\|^Include conf/extra/opensource-erp.conf$|d" /etc/httpd/conf/httpd.conf
fi
if [ -d /run/systemd/system ]; then
    systemctl daemon-reload >/dev/null 2>&1 || true
    httpd -t >/dev/null 2>&1 && systemctl try-reload-or-restart httpd >/dev/null 2>&1 || true
fi
echo "opensource-erp: Dokumente, Druckvorlagen, Sicherungen und settings.ini bleiben erhalten"
echo "  (/opt/opensource-erp/backend/data, backend/templates, backups, backend/config),"
echo "  ebenso die PostgreSQL-Datenbanken und die Rolle \"oserp\"."'
STOP='if [ -d /run/systemd/system ]; then
    systemctl disable --now opensource-erp-sse.service >/dev/null 2>&1 || true
fi'

# RPM: $1 = Zahl der Paketversionen nach dem Vorgang (1 = Erstinstallation, 0 = Entfernen)
printf '#!/bin/sh\nif [ "$1" = 1 ]; then\n%s\nfi\nexit 0\n' "$GUARD" > "$S/rpm-pre.sh"
cat > "$S/rpm-post.sh" <<'EOF'
#!/bin/sh
if [ "$1" = 1 ]; then mode=fresh; else mode=upgrade; fi
/usr/lib/opensource-erp/setup.sh "$mode" || echo "opensource-erp: Einrichtung unvollständig — bitte /usr/lib/opensource-erp/setup.sh erneut ausführen" >&2
exit 0
EOF
printf '#!/bin/sh\nif [ "$1" = 0 ]; then\n%s\nfi\nexit 0\n' "$STOP" > "$S/rpm-preun.sh"
printf '#!/bin/sh\nif [ "$1" = 0 ]; then\n%s\nfi\nexit 0\n' "$CLEAN" > "$S/rpm-postun.sh"

# pacman: nfpm setzt den Inhalt in die Funktionen pre_install, post_install … der .INSTALL-Datei
printf '%s\n' "$GUARD" | sed 's/exit 1/return 1/' > "$S/arch-pre-install.sh"
echo '/usr/lib/opensource-erp/setup.sh fresh || echo "opensource-erp: Einrichtung unvollständig — bitte /usr/lib/opensource-erp/setup.sh erneut ausführen" >&2' > "$S/arch-post-install.sh"
echo '/usr/lib/opensource-erp/setup.sh upgrade || echo "opensource-erp: Einrichtung unvollständig — bitte /usr/lib/opensource-erp/setup.sh erneut ausführen" >&2' > "$S/arch-post-upgrade.sh"
printf '%s\n' "$STOP" > "$S/arch-pre-remove.sh"
printf '%s\n' "$CLEAN" > "$S/arch-post-remove.sh"

# --------------------------------------------------------------------------
#  nfpm: eine Beschreibung je Format (Abhängigkeiten und Benutzer des Webservers unterscheiden sich)
# --------------------------------------------------------------------------
write_config() {   # write_config <format> <benutzer des webservers>
    local format="$1" web_user="$2" conf="$STAGE/nfpm-$1.yaml"
    sed -e "s/^User=www-data/User=$web_user/" -e "s/^Group=www-data/Group=$web_user/" \
        "$PKG_DIR/deb/opensource-erp-sse.service" > "$STAGE/sse-$format.service"
    grep -q "^User=$web_user" "$STAGE/sse-$format.service" || die "SSE-Unit hat sich geändert: User=www-data nicht gefunden"
    cat > "$conf" <<EOF
name: opensource-erp
arch: all
platform: linux
version: "$VERSION"
# Die Version ist eine fortlaufende Zahl — nfpm soll daraus kein 152.0.0 machen
version_schema: none
release: "1"
section: web
maintainer: "$MAINTAINER"
vendor: "Inter-Data (Ciatronical)"
homepage: https://opensourceerp.dev
license: AGPL-3.0-or-later
description: |-
  OpensourceERP — Warenwirtschaft, Buchhaltung und CRM im Browser
  OpensourceERP (OSERP) ist ein ERP-System mit Vue.js-Oberfläche und
  PHP/PostgreSQL-Backend: Angebote, Aufträge, Rechnungen, Buchhaltung
  (SKR03/SKR04), Kontakte, Kalender, Werkstatt und Shop.
  Das Paket bringt die fertig gebaute Oberfläche mit und richtet Apache,
  PHP-FPM, PostgreSQL und den Echtzeit-Dienst selbst ein.
contents:
  - src: $APP
    dst: /opt/opensource-erp
    type: tree
  - src: $STAGE/setup.sh
    dst: /usr/lib/opensource-erp/setup.sh
    file_info: { mode: 0755 }
  - src: $STAGE/apache/vhost.conf
    dst: /usr/share/opensource-erp/apache/vhost.conf
  - src: $STAGE/apache/common.conf
    dst: /usr/share/opensource-erp/apache/common.conf
  - src: $STAGE/cron
    dst: /usr/share/opensource-erp/cron
  - src: $STAGE/sse-$format.service
    dst: /usr/lib/systemd/system/opensource-erp-sse.service
  - src: $STAGE/README
    dst: /usr/share/doc/opensource-erp/README
  - src: $STAGE/LICENSE
    dst: /usr/share/licenses/opensource-erp/LICENSE
EOF
    if [[ "$format" = rpm ]]; then
        cat >> "$conf" <<EOF
depends:
  - httpd
  - postgresql-server
  - postgresql-contrib
  - php-fpm
  - php-cli
  - php-pdo
  - php-pgsql
  - php-mbstring
  - php-xml
  - php-intl
  - php-gd
  - php-bcmath
  - php-zip
  - php-process
  - php-sodium
  - nodejs
  - cronie
  - poppler-utils
  - curl
  - unzip
  - util-linux
  - policycoreutils-python-utils
recommends:
  - qrencode
  - latexmk
  - texlive-collection-latexrecommended
  - texlive-collection-latexextra
  - texlive-collection-fontsrecommended
  - texlive-collection-pictures
  - texlive-collection-langgerman
  - texlive-collection-plaingeneric
  - texlive-lm
  - texlive-cm-super
suggests:
  - mod_ssl
  - certbot
  - cups
  - borgbackup
scripts:
  preinstall: $S/rpm-pre.sh
  postinstall: $S/rpm-post.sh
  preremove: $S/rpm-preun.sh
  postremove: $S/rpm-postun.sh
rpm:
  summary: OpensourceERP — Warenwirtschaft, Buchhaltung und CRM im Browser
  group: Applications/Productivity
  compression: zstd
EOF
    else
        cat >> "$conf" <<EOF
depends:
  - apache
  - postgresql
  - php
  - php-fpm
  - php-pgsql
  - php-gd
  - php-sodium
  - nodejs
  - cronie
  - poppler
  - qrencode
  - curl
  - unzip
  - util-linux
scripts:
  preinstall: $S/arch-pre-install.sh
  postinstall: $S/arch-post-install.sh
  preremove: $S/arch-pre-remove.sh
  postremove: $S/arch-post-remove.sh
archlinux:
  packager: "$MAINTAINER"
  scripts:
    postupgrade: $S/arch-post-upgrade.sh
EOF
    fi
}

mkdir -p "$OUT"
for format in "${FORMATS[@]}"; do
    if [[ "$format" = rpm ]]; then
        step "RPM"
        write_config rpm apache
        target="$OUT/opensource-erp-${VERSION}-1.noarch.rpm"
    else
        step "pacman"
        write_config archlinux http
        target="$OUT/opensource-erp-${VERSION}-1-any.pkg.tar.zst"
    fi
    rm -f "$target"
    nfpm package --config "$STAGE/nfpm-$format.yaml" --packager "$format" --target "$target"
    [[ -f "$target" ]] || die "nfpm hat $target nicht geschrieben"
    echo "Fertig: $target ($(du -h "$target" | cut -f1))"
done

echo
echo "Installieren:"
echo "  Fedora, RHEL, Rocky, Alma:  sudo dnf install ./opensource-erp-${VERSION}-1.noarch.rpm"
echo "  Arch, Manjaro:              sudo pacman -U opensource-erp-${VERSION}-1-any.pkg.tar.zst"
