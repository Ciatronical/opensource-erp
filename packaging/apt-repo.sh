#!/bin/bash
# =============================================================================
#  packaging/apt-repo.sh — apt-Repository aus dem DEB-Paket
# =============================================================================
#  Baut ein signiertes apt-Repository, damit Debian, Ubuntu und Linux Mint
#  neue Versionen über "apt upgrade" bekommen:
#
#    <Ziel>/opensource-erp.gpg                     öffentlicher Schlüssel (Schlüsselbund)
#    <Ziel>/opensource-erp.asc                     derselbe Schlüssel als Text
#    <Ziel>/pool/main/o/opensource-erp/*.deb       Pakete (die neuesten APT_KEEP Versionen)
#    <Ziel>/dists/stable/InRelease, Release(.gpg)  signiertes Verzeichnis
#    <Ziel>/dists/stable/main/binary-*/Packages    Paketlisten je Architektur
#
#  Das Paket ist "Architecture: all"; es steht in der Liste jeder Architektur,
#  weil apt die Listen nach der Architektur des Rechners holt.
#
#  Einbinden auf einem Rechner (das Paket ab Version 151 erledigt das selbst):
#    sudo curl -fsSL https://opensourceerp.dev/apt/opensource-erp.gpg \
#         -o /usr/share/keyrings/opensource-erp.gpg
#    echo "deb [signed-by=/usr/share/keyrings/opensource-erp.gpg] https://opensourceerp.dev/apt stable main" \
#         | sudo tee /etc/apt/sources.list.d/opensource-erp.list
#    sudo apt update && sudo apt install opensource-erp
#
#  Aufruf:
#    packaging/apt-repo.sh [--dir ZIEL] PAKET.deb [WEITERES.deb …]
#    packaging/apt-repo.sh --init-key      # Signierschlüssel einmalig anlegen
#
#  Ohne --dir entsteht das Repository in packaging/out/apt. Liegen dort schon
#  Pakete, bleiben sie in der Liste — so kann ein Rechner auch auf eine ältere
#  Version zurück (apt install opensource-erp=150).
#
#  Einstellungen (packaging/release.conf):
#    APT_GPG_HOME   Verzeichnis des Signierschlüssels (Vorgabe ~/.local/share/oserp-apt-key)
#    APT_KEEP       so viele Versionen bleiben im Repository (Vorgabe 3)
#
#  Der private Schlüssel liegt nur in APT_GPG_HOME. Geht er verloren, müssen
#  alle Rechner einen neuen Schlüssel einbinden — also sichern!
# =============================================================================
set -euo pipefail

PKG_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
die()  { echo "FEHLER: $*" >&2; exit 1; }
step() { echo; echo "=== $* ==="; }

APT_GPG_HOME="$HOME/.local/share/oserp-apt-key"
APT_KEEP=3
[[ -f "$PKG_DIR/release.conf" ]] && source "$PKG_DIR/release.conf"

KEY_NAME="OpensourceERP Paketsignatur"
KEY_MAIL="info@inter-data.de"
SUITE=stable
COMPONENT=main
ARCHS=(amd64 arm64 armhf i386)
PUBKEY="$PKG_DIR/deb/opensource-erp.gpg"     # geht ins Paket und ins Repository

gpg_() { gpg --homedir "$APT_GPG_HOME" --batch --no-tty "$@"; }

if [[ "${1:-}" = "--init-key" ]]; then
    if [[ -d "$APT_GPG_HOME" ]] && gpg_ --list-secret-keys "$KEY_MAIL" >/dev/null 2>&1; then
        die "In $APT_GPG_HOME liegt schon ein Signierschlüssel."
    fi
    install -d -m 700 "$APT_GPG_HOME"
    # RSA 4096 ohne Ablauf: auch alte apt-Versionen prüfen ihn, und ein
    # abgelaufener Schlüssel sperrte jeden Rechner von Updates aus.
    gpg_ --passphrase '' --quick-generate-key "$KEY_NAME <$KEY_MAIL>" rsa4096 sign never
    gpg_ --export "$KEY_MAIL" > "$PUBKEY"
    echo "Schlüssel angelegt in $APT_GPG_HOME — dieses Verzeichnis sichern!"
    echo "Öffentlicher Schlüssel: $PUBKEY"
    gpg_ --list-keys --with-fingerprint "$KEY_MAIL"
    exit 0
fi

DIR="$PKG_DIR/out/apt"
DEBS=()
while [[ $# -gt 0 ]]; do
    case "$1" in
        --dir) DIR="$2"; shift 2 ;;
        -h|--help) sed -n '2,38p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,2\}//'; exit 0 ;;
        *.deb) [[ -f "$1" ]] || die "Paket fehlt: $1"; DEBS+=("$(readlink -f "$1")"); shift ;;
        *) die "Unbekannte Option: $1" ;;
    esac
done
[[ ${#DEBS[@]} -gt 0 ]] || die "Kein Paket angegeben."
for tool in gpg apt-ftparchive dpkg-deb; do
    command -v "$tool" >/dev/null || die "$tool fehlt (apt install gnupg apt-utils dpkg-dev)."
done
gpg_ --list-secret-keys "$KEY_MAIL" >/dev/null 2>&1 \
    || die "Kein Signierschlüssel in $APT_GPG_HOME — einmalig: packaging/apt-repo.sh --init-key"
[[ -f "$PUBKEY" ]] || gpg_ --export "$KEY_MAIL" > "$PUBKEY"

step "Pakete"
POOL="$DIR/pool/$COMPONENT/o/opensource-erp"
mkdir -p "$POOL"
for deb in "${DEBS[@]}"; do
    name="$(dpkg-deb -f "$deb" Package)_$(dpkg-deb -f "$deb" Version)_$(dpkg-deb -f "$deb" Architecture).deb"
    cp -f "$deb" "$POOL/$name"
    echo "  $name"
done
# Nur die neuesten Versionen behalten (Versionen sind fortlaufende Zahlen)
mapfile -t alle < <(cd "$POOL" && ls opensource-erp_*_all.deb | sort -t_ -k2,2n)
if (( ${#alle[@]} > APT_KEEP )); then
    for alt in "${alle[@]:0:${#alle[@]}-APT_KEEP}"; do
        rm -f "$POOL/$alt"; echo "  entfernt: $alt"
    done
fi

step "Paketlisten"
rm -rf "$DIR/dists/$SUITE"
for arch in "${ARCHS[@]}"; do
    liste="$DIR/dists/$SUITE/$COMPONENT/binary-$arch"
    mkdir -p "$liste"
    ( cd "$DIR" && apt-ftparchive packages "pool/$COMPONENT" ) > "$liste/Packages"
    gzip -9 -k -n "$liste/Packages"
done
grep -c '^Package:' "$DIR/dists/$SUITE/$COMPONENT/binary-amd64/Packages" | sed 's/^/  Versionen im Repository: /'

step "Signieren"
( cd "$DIR/dists/$SUITE" && apt-ftparchive \
    -o "APT::FTPArchive::Release::Origin=OpensourceERP" \
    -o "APT::FTPArchive::Release::Label=OpensourceERP" \
    -o "APT::FTPArchive::Release::Suite=$SUITE" \
    -o "APT::FTPArchive::Release::Codename=$SUITE" \
    -o "APT::FTPArchive::Release::Architectures=${ARCHS[*]}" \
    -o "APT::FTPArchive::Release::Components=$COMPONENT" \
    release . > "$DIR/Release.neu" )
mv "$DIR/Release.neu" "$DIR/dists/$SUITE/Release"
gpg_ --yes --local-user "$KEY_MAIL" --clearsign -o "$DIR/dists/$SUITE/InRelease" "$DIR/dists/$SUITE/Release"
gpg_ --yes --local-user "$KEY_MAIL" --armor --detach-sign -o "$DIR/dists/$SUITE/Release.gpg" "$DIR/dists/$SUITE/Release"
cp -f "$PUBKEY" "$DIR/opensource-erp.gpg"
gpg_ --armor --export "$KEY_MAIL" > "$DIR/opensource-erp.asc"

echo
echo "apt-Repository: $DIR"
