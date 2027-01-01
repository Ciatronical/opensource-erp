#!/usr/bin/env bash
# =============================================================================
#  OpensourceERP — DEB-Paket bauen
# =============================================================================
#  Erzeugt packaging/out/opensource-erp_<version>_all.deb mit fertig gebauter
#  Oberfläche (dist/), PHP-Abhängigkeiten (backend/vendor/) und SSE-Server
#  (backend/sse/node_modules/). Auf dem Zielrechner wird nichts mehr gebaut.
#
#  Quelle ist der committete Stand (git archive HEAD) — uncommittete Arbeit
#  landet nicht versehentlich im Paket. Mit --worktree stattdessen die
#  Arbeitskopie im aktuellen Zustand (auch neue Dateien, ohne Ignoriertes).
#
#  Aufruf:
#    packaging/build-deb.sh                 # aus HEAD
#    packaging/build-deb.sh --worktree      # Arbeitskopie im aktuellen Zustand (ohne Ignoriertes)
#    packaging/build-deb.sh --vendor DIR    # fertiges backend/vendor übernehmen (ohne composer)
#    packaging/build-deb.sh --keep          # Bauverzeichnis stehen lassen
#
#  Braucht: git, node >= 20 mit npm, dpkg-deb, php + composer (außer mit --vendor).
#  Versionsnummer: die fortlaufende Zahl aus version.json, z. B. 148.
#  Maintainer-Angabe: OSERP_MAINTAINER="Name <mail@example.org>" packaging/build-deb.sh
# =============================================================================
set -Eeuo pipefail

PKG_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO="$(cd "$PKG_DIR/.." && pwd)"
OUT="$PKG_DIR/out"
MAINTAINER="${OSERP_MAINTAINER:-Inter-Data (Ciatronical) <noreply@opensourceerp.dev>}"

SOURCE=head
VENDOR_DIR=""
KEEP=0
while [[ $# -gt 0 ]]; do
    case "$1" in
        --worktree) SOURCE=worktree; shift ;;
        --vendor)   VENDOR_DIR="$(cd "$2" && pwd)"; shift 2 ;;
        --keep)     KEEP=1; shift ;;
        -h|--help)  sed -n '2,21p' "$0"; exit 0 ;;
        *) echo "Unbekannte Option: $1" >&2; exit 1 ;;
    esac
done

# shellcheck source=lib-stage.sh
. "$PKG_DIR/lib-stage.sh"

step "Voraussetzungen"
oserp_check_tools dpkg-deb

BUILD="$(mktemp -d "${TMPDIR:-/tmp}/oserp-deb.XXXXXX")"
cleanup() { [[ "$KEEP" = 1 ]] && echo "Bauverzeichnis: $BUILD" || rm -rf "$BUILD"; }
trap cleanup EXIT
SRC="$BUILD/src"
ROOT="$BUILD/root"
APP="$ROOT/opt/opensource-erp"

step "Quellstand ($SOURCE)"
oserp_stage_source "$SRC"
oserp_build "$SRC"

step "Paketinhalt"
oserp_copy_app "$SRC" "$APP"

# Apache: Vorlagen aus install/ — einzige Quelle, hier nur Port und Dateiname angepasst
install -d "$ROOT/etc/apache2/sites-available"
sed -e 's|<VirtualHost \*:80>|<VirtualHost *:${OSERP_HTTP_PORT}>|' \
    -e 's|Include oserp-site-common.conf|Include opensource-erp-common.conf|' \
    "$SRC/install/apacheOpensourceErp.conf" > "$ROOT/etc/apache2/sites-available/opensource-erp.conf"
grep -q 'VirtualHost \*:\${OSERP_HTTP_PORT}' "$ROOT/etc/apache2/sites-available/opensource-erp.conf" \
    || die "vHost-Vorlage hat sich geändert: <VirtualHost *:80> nicht gefunden"
grep -q 'Include opensource-erp-common.conf' "$ROOT/etc/apache2/sites-available/opensource-erp.conf" \
    || die "vHost-Vorlage hat sich geändert: Include oserp-site-common.conf nicht gefunden"
install -m 644 "$SRC/install/apacheOpensourceErp-common.conf" "$ROOT/etc/apache2/opensource-erp-common.conf"

install -D -m 644 "$PKG_DIR/deb/opensource-erp-sse.service" "$ROOT/usr/lib/systemd/system/opensource-erp-sse.service"
install -D -m 644 "$PKG_DIR/deb/cron"                       "$ROOT/etc/cron.d/opensource-erp"
install -D -m 644 "$PKG_DIR/deb/README.Debian"              "$ROOT/usr/share/doc/opensource-erp/README.Debian"
install -D -m 644 "$PKG_DIR/deb/copyright"                  "$ROOT/usr/share/doc/opensource-erp/copyright"
install -D -m 644 "$SRC/install/README.md"                  "$ROOT/usr/share/doc/opensource-erp/installationsanleitung.md"

# Einheitliche Rechte: Arbeitskopien haben oft 664/775
chmod -R u=rwX,go=rX "$ROOT"

# apt-Quelle: Wer das Paket einmal von Hand installiert hat, bekommt neue
# Versionen danach über "apt upgrade" (Repository: packaging/apt-repo.sh).
# Die Quelle ist eine Konfigurationsdatei — auskommentieren schaltet sie ab.
if [[ -f "$PKG_DIR/deb/opensource-erp.gpg" ]]; then
    install -D -m 644 "$PKG_DIR/deb/opensource-erp.gpg" "$ROOT/usr/share/keyrings/opensource-erp.gpg"
    install -d "$ROOT/etc/apt/sources.list.d"
    cat > "$ROOT/etc/apt/sources.list.d/opensource-erp.list" <<'QUELLE'
# OpensourceERP: neue Versionen über "apt upgrade".
# Zeile auskommentieren, um Updates nur noch von Hand einzuspielen.
deb [signed-by=/usr/share/keyrings/opensource-erp.gpg] https://opensourceerp.dev/apt stable main
QUELLE
    chmod 644 "$ROOT/etc/apt/sources.list.d/opensource-erp.list"
fi

install -d "$ROOT/DEBIAN"
install -m 755 "$PKG_DIR/deb/preinst" "$PKG_DIR/deb/postinst" "$PKG_DIR/deb/prerm" "$PKG_DIR/deb/postrm" "$ROOT/DEBIAN/"
( cd "$ROOT" && find etc -type f | sed 's|^|/|' ) > "$ROOT/DEBIAN/conffiles"
SIZE_KB="$(du -sk --exclude=DEBIAN "$ROOT" | cut -f1)"
sed -e "s|@VERSION@|$VERSION|" -e "s|@INSTALLED_SIZE@|$SIZE_KB|" -e "s|@MAINTAINER@|$MAINTAINER|" \
    "$PKG_DIR/deb/control.in" > "$ROOT/DEBIAN/control"
( cd "$ROOT" && find opt usr etc -type f -print0 | xargs -0 md5sum ) > "$ROOT/DEBIAN/md5sums"

# --------------------------------------------------------------------------
#  Paket bauen
# --------------------------------------------------------------------------
step "dpkg-deb"
mkdir -p "$OUT"
DEB="$OUT/opensource-erp_${VERSION}_all.deb"
dpkg-deb --root-owner-group -Zxz --build "$ROOT" "$DEB"
ln -sf "$(basename "$DEB")" "$OUT/opensource-erp_latest_all.deb"

echo
echo "Fertig: $DEB ($(du -h "$DEB" | cut -f1))"
echo "Installieren:  sudo apt install $DEB"
