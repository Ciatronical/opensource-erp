#!/usr/bin/env bash
# =============================================================================
#  OpensourceERP — Windows-Installer über WSL2 bauen
# =============================================================================
#  Erzeugt packaging/out/OpensourceERP-Setup-WSL-<version>.exe — die Fassung
#  über WSL2 (Alternative zur nativen Fassung aus build-win.sh). Der Installer
#  enthält das DEB-Paket und richtet es unter Windows in einer eigenen
#  WSL2-Umgebung ein (siehe packaging/windows/oserp-wsl.ps1).
#
#  Aufruf:
#    packaging/build-exe.sh                  # nimmt packaging/out/opensource-erp_latest_all.deb,
#                                            # baut es vorher, wenn es fehlt
#    packaging/build-exe.sh --deb DATEI      # bestimmtes DEB einpacken
#
#  Braucht: makensis (sudo apt install nsis), dpkg-deb.
# =============================================================================
set -Eeuo pipefail

PKG_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO="$(cd "$PKG_DIR/.." && pwd)"
OUT="$PKG_DIR/out"
WIN="$PKG_DIR/windows"
DEB=""

while [[ $# -gt 0 ]]; do
    case "$1" in
        --deb)     DEB="$(cd "$(dirname "$2")" && pwd)/$(basename "$2")"; shift 2 ;;
        -h|--help) sed -n '2,15p' "$0"; exit 0 ;;
        *) echo "Unbekannte Option: $1" >&2; exit 1 ;;
    esac
done

die() { echo "FEHLER: $*" >&2; exit 1; }

command -v makensis >/dev/null || die "'makensis' fehlt — sudo apt install nsis"
command -v dpkg-deb >/dev/null || die "'dpkg-deb' fehlt"

if [[ -z "$DEB" ]]; then
    DEB="$OUT/opensource-erp_latest_all.deb"
    if [[ ! -e "$DEB" ]]; then
        echo "Kein DEB vorhanden — baue es zuerst"
        "$PKG_DIR/build-deb.sh"
    fi
fi
[[ -f "$DEB" ]] || die "DEB nicht gefunden: $DEB"
VERSION="$(dpkg-deb -f "$DEB" Version)"
echo "DEB: $(readlink -f "$DEB") (Version $VERSION)"

STAGE="$(mktemp -d "${TMPDIR:-/tmp}/oserp-exe.XXXXXX")"
trap 'rm -rf "$STAGE"' EXIT

cp "$(readlink -f "$DEB")" "$STAGE/opensource-erp.deb"
cp "$WIN/oserp.ico" "$STAGE/"
# Windows PowerShell 5.1 liest Skripte ohne BOM als ANSI — die Umlaute wären
# zerstört. Deshalb UTF-8 mit BOM und Windows-Zeilenenden.
{ printf '\xEF\xBB\xBF'; sed 's/\r$//; s/$/\r/' "$WIN/oserp-wsl.ps1"; } > "$STAGE/oserp-wsl.ps1"
{ printf '\xEF\xBB\xBF'; sed 's/\r$//; s/$/\r/' "$WIN/LIESMICH.txt"; } > "$STAGE/LIESMICH.txt"
sed 's/\r$//; s/$/\r/' "$REPO/LICENSE" > "$STAGE/LICENSE.txt"
# Das Shell-Skript läuft in Linux: zwingend LF
sed 's/\r$//' "$WIN/oserp-wsl-setup.sh" > "$STAGE/oserp-wsl-setup.sh"

mkdir -p "$OUT"
# + ist in Dateinamen unter Windows erlaubt, aber unüblich
EXE="$OUT/OpensourceERP-Setup-WSL-${VERSION//+/-}.exe"
makensis -V2 -INPUTCHARSET UTF8 \
    -DVERSION="$VERSION" -DSTAGE="$STAGE" -DOUTFILE="$EXE" \
    "$WIN/oserp.nsi"

echo
echo "Fertig: $EXE ($(du -h "$EXE" | cut -f1))"
