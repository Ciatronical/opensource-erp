#!/usr/bin/env bash
# =============================================================================
#  OpensourceERP — nativen Windows-Installer (EXE) bauen
# =============================================================================
#  Erzeugt packaging/out/OpensourceERP-Setup-<version>.exe. Der Installer
#  enthält das fertig gebaute Programm (dist, backend samt vendor, SSE) und
#  richtet es unter Windows ohne WSL ein: PostgreSQL, Apache mit PHP, Node,
#  Poppler und TeX werden bei der Installation von den Herstellerseiten
#  geladen (siehe packaging/windows-native/oserp-native.ps1).
#
#  Aufruf:
#    packaging/build-win.sh                 # aus HEAD
#    packaging/build-win.sh --worktree      # Arbeitskopie im aktuellen Zustand (ohne Ignoriertes)
#    packaging/build-win.sh --vendor DIR    # fertiges backend/vendor übernehmen (ohne composer)
#    packaging/build-win.sh --zip           # zusätzlich ein ZIP mit Programm und Skript
#    packaging/build-win.sh --no-exe        # nur das ZIP (ohne makensis). Einrichtung damit:
#                                           # nach C:\OpensourceERP entpacken, als Administrator
#                                           # powershell -ExecutionPolicy Bypass -File oserp-native.ps1 -Action install
#
#  Braucht: git, node >= 20 mit npm, php + composer (außer mit --vendor),
#  makensis (sudo apt install nsis); für das ZIP zusätzlich zip.
# =============================================================================
set -Eeuo pipefail

PKG_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO="$(cd "$PKG_DIR/.." && pwd)"
OUT="$PKG_DIR/out"
WIN="$PKG_DIR/windows-native"

SOURCE=head
VENDOR_DIR=""
ZIP=0
NO_EXE=0
while [[ $# -gt 0 ]]; do
    case "$1" in
        --worktree) SOURCE=worktree; shift ;;
        --vendor)   VENDOR_DIR="$(cd "$2" && pwd)"; shift 2 ;;
        --zip)      ZIP=1; shift ;;
        --no-exe)   NO_EXE=1; ZIP=1; shift ;;
        -h|--help)  sed -n '2,22p' "$0"; exit 0 ;;
        *) echo "Unbekannte Option: $1" >&2; exit 1 ;;
    esac
done

# shellcheck source=lib-stage.sh
. "$PKG_DIR/lib-stage.sh"

step "Voraussetzungen"
tools=()
[[ "$NO_EXE" = 1 ]] || tools+=(makensis)
[[ "$ZIP" = 1 ]] && tools+=(zip)
oserp_check_tools "${tools[@]}"

BUILD="$(mktemp -d "${TMPDIR:-/tmp}/oserp-win.XXXXXX")"
trap 'rm -rf "${BUILD:?}"' EXIT
SRC="$BUILD/src"
STAGE="$BUILD/stage"

step "Quellstand ($SOURCE)"
oserp_stage_source "$SRC"
oserp_build "$SRC"

step "Paketinhalt"
oserp_copy_app "$SRC" "$STAGE/app-neu"
# Windows kennt die symbolischen Links des Repositorys nicht (Vorlagen wie
# marei/final_invoice.tex -> invoice.tex, Standard -> RB). Links durch Kopien
# ersetzen; Links ohne Ziel (z. B. auf /var/spool/asterisk) entfallen.
find "$STAGE/app-neu" -type l -print0 | while IFS= read -r -d '' link; do
    if [[ -e "$link" ]]; then
        ziel="$(readlink -f "$link")"
        rm -f "$link"
        cp -rL "$ziel" "$link"
    else
        rm -f "$link"
    fi
done
cp "$PKG_DIR/windows/oserp.ico" "$STAGE/"
# Windows PowerShell 5.1 liest Skripte ohne BOM als ANSI — die Umlaute wären
# zerstört. Deshalb UTF-8 mit BOM und Windows-Zeilenenden.
{ printf '\xEF\xBB\xBF'; sed 's/\r$//; s/$/\r/' "$WIN/oserp-native.ps1"; } > "$STAGE/oserp-native.ps1"
{ printf '\xEF\xBB\xBF'; sed 's/\r$//; s/$/\r/' "$WIN/LIESMICH.txt"; } > "$STAGE/LIESMICH.txt"
sed 's/\r$//; s/$/\r/' "$REPO/LICENSE" > "$STAGE/LICENSE.txt"

mkdir -p "$OUT"
NAME="OpensourceERP-Setup-${VERSION//+/-}"

if [[ "$ZIP" = 1 ]]; then
    step "ZIP"
    ZIPFILE="${OUT:?}/${NAME:?}.zip"
    # zip hängt an ein vorhandenes Archiv an — deshalb in eine neue Datei bauen und dann ersetzen
    ( cd "$STAGE" && zip -q -r "$BUILD/paket.zip" . )
    mv -f "$BUILD/paket.zip" "$ZIPFILE"
    echo "Fertig: $ZIPFILE ($(du -h "$ZIPFILE" | cut -f1))"
fi

if [[ "$NO_EXE" != 1 ]]; then
    step "makensis"
    makensis -V2 -INPUTCHARSET UTF8 \
        -DVERSION="$VERSION" -DSTAGE="$STAGE" -DOUTFILE="$OUT/$NAME.exe" \
        "$WIN/oserp-native.nsi"
    echo
    echo "Fertig: $OUT/$NAME.exe ($(du -h "$OUT/$NAME.exe" | cut -f1))"
fi
