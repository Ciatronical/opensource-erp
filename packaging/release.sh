#!/bin/bash
# =============================================================================
#  packaging/release.sh — Version veröffentlichen
# =============================================================================
#  Baut die Pakete der aktuellen Version (HEAD) und veröffentlicht sie:
#    1. DEB, RPM, pacman-Paket, Windows-Installer (nativ, ZIP) und WSL-Installer
#       nach packaging/out/
#       Die Setup-Programme werden signiert, wenn die Signatur eingerichtet
#       ist (packaging/sign.sh)
#    2. SHA256SUMS.txt
#    3. GitHub-Release mit der Versionsnummer als Name (148, 149, …) und den
#       Paketen als Anhang; der Text kommt aus changelog.json
#    4. apt-Repository aus dem DEB (packaging/apt-repo.sh), wenn der
#       Signierschlüssel eingerichtet ist
#    5. Website: Download-Angaben, Änderungsprotokoll und apt-Repository
#       übertragen, Seite bauen
#
#  Voraussetzung: Der Stand ist committet und gepusht, der Git-Tag der Version
#  hängt an HEAD (macht tools/pushit von selbst).
#
#  Aufruf:
#    packaging/release.sh              # alles
#    packaging/release.sh --no-build   # vorhandene Pakete aus packaging/out/ nehmen
#    packaging/release.sh --no-github  # ohne GitHub-Release
#    packaging/release.sh --no-site    # ohne Website
#    packaging/release.sh --no-linux   # ohne RPM und pacman-Paket
#
#  Einstellungen stehen in packaging/release.conf (nicht versioniert, Vorlage:
#  release.conf.example): auf welchem Rechner "gh" angemeldet ist und wo die
#  Website liegt.
# =============================================================================
set -euo pipefail

PKG_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO="$(cd "$PKG_DIR/.." && pwd)"
OUT="$PKG_DIR/out"
die()  { echo "FEHLER: $*" >&2; exit 1; }
step() { echo; echo "=== $* ==="; }

BUILD=1; GITHUB=1; SITE=1; LINUX=1
for arg in "$@"; do
    case "$arg" in
        --no-build)  BUILD=0 ;;
        --no-github) GITHUB=0 ;;
        --no-site)   SITE=0 ;;
        --no-linux)  LINUX=0 ;;
        -h|--help)   sed -n '2,29p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,2\}//'; exit 0 ;;
        *) die "Unbekannte Option: $arg" ;;
    esac
done

# Vorgaben; release.conf überschreibt sie
GH_REPO="Ciatronical/opensource-erp"
GH_SSH=""            # leer: gh läuft hier; sonst SSH-Ziel des Rechners mit angemeldetem gh
SITE_SSH=""          # SSH-Aufruf zum Webserver ohne "ssh", z. B. "-p 222 benutzer@server"
SITE_DIR=""          # Quellordner der Hugo-Seite auf dem Webserver
SITE_BUILD=""        # Baubefehl, ausgeführt in SITE_DIR
[[ -f "$PKG_DIR/release.conf" ]] && source "$PKG_DIR/release.conf"

cd "$REPO"
VERSION="$(node -p "require('./version.json').version")"
[[ "$VERSION" =~ ^[0-9]+$ ]] || die "version.json enthält keine Versionsnummer"
[[ "$(git rev-parse --verify --quiet "refs/tags/$VERSION^{commit}")" = "$(git rev-parse HEAD)" ]] \
    || die "Der Git-Tag $VERSION hängt nicht an HEAD — erst committen und pushen (tools/pushit)."
echo "Version $VERSION ($(git rev-parse --short HEAD))"

FILES=("opensource-erp_${VERSION}_all.deb" "OpensourceERP-Setup-${VERSION}.exe" "OpensourceERP-Setup-WSL-${VERSION}.exe" "OpensourceERP-Setup-${VERSION}.zip")
[[ "$LINUX" = 1 ]] && FILES+=("opensource-erp-${VERSION}-1.noarch.rpm" "opensource-erp-${VERSION}-1-any.pkg.tar.zst")

if [[ "$BUILD" = 1 ]]; then
    step "Pakete bauen"
    "$PKG_DIR/build-deb.sh"
    "$PKG_DIR/build-win.sh" --zip
    "$PKG_DIR/build-exe.sh" --deb "$OUT/${FILES[0]}"
    [[ "$LINUX" = 1 ]] && "$PKG_DIR/build-linux.sh"
    step "Signieren"
    exes=(); for f in "${FILES[@]}"; do [[ "$f" == *.exe ]] && exes+=("$OUT/$f"); done
    "$PKG_DIR/sign.sh" "${exes[@]}"
fi
for f in "${FILES[@]}"; do [[ -f "$OUT/$f" ]] || die "Paket fehlt: $OUT/$f"; done
( cd "$OUT" && sha256sum "${FILES[@]}" > SHA256SUMS.txt )

# apt-Repository: nur mit Signierschlüssel (einmalig: packaging/apt-repo.sh --init-key)
APT_GPG_HOME="${APT_GPG_HOME:-$HOME/.local/share/oserp-apt-key}"
APT=0
if [[ -d "$APT_GPG_HOME" ]]; then
    APT=1
    "$PKG_DIR/apt-repo.sh" "$OUT/${FILES[0]}"
else
    echo "Kein Signierschlüssel für apt ($APT_GPG_HOME) — das apt-Repository bleibt, wie es ist."
fi

# Text des Releases und Angaben für die Website aus changelog.json
NOTES="$(mktemp)"; RELEASE_JSON="$(mktemp)"
trap 'rm -f "$NOTES" "$RELEASE_JSON"' EXIT
node - "$VERSION" "$OUT" "$GH_REPO" "$NOTES" "$RELEASE_JSON" <<'JS'
const fs = require('fs'), path = require('path')
const [version, out, repo, notes_file, json_file] = process.argv.slice(2)
const entry = JSON.parse(fs.readFileSync('changelog.json', 'utf-8')).find(e => String(e.version) === version)
const sums = Object.fromEntries(fs.readFileSync(path.join(out, 'SHA256SUMS.txt'), 'utf-8').trim().split('\n').map(l => l.split(/\s+/).reverse()))
const kinds = [[/^opensource-erp_.*\.deb$/, 'deb'], [/\.rpm$/, 'rpm'], [/\.pkg\.tar\.zst$/, 'pacman'], [/-WSL-.*\.exe$/, 'wsl'], [/\.exe$/, 'win'], [/\.zip$/, 'zip']]
const files = Object.keys(sums).map(name => ({
    name,
    kind: kinds.find(([re]) => re.test(name))[1],
    url: `https://github.com/${repo}/releases/download/${version}/${encodeURIComponent(name)}`,
    size_mb: Math.round(fs.statSync(path.join(out, name)).size / 1048576),
    sha256: sums[name],
}))
const changes = entry ? entry.changes : []
fs.writeFileSync(notes_file, (changes.length ? changes.map(c => `- ${c}`).join('\n') + '\n\n' : '')
    + 'Installation: https://opensourceerp.dev/download/\n')
fs.writeFileSync(json_file, JSON.stringify({
    version: Number(version),
    date: entry ? entry.date : new Date().toISOString().slice(0, 10),
    release_url: `https://github.com/${repo}/releases/tag/${version}`,
    files,
}, null, 4) + '\n')
JS

if [[ "$GITHUB" = 1 ]]; then
    step "GitHub-Release $VERSION"
    assets=("${FILES[@]}" SHA256SUMS.txt)
    if [[ -n "$GH_SSH" ]]; then
        remote_dir="oserp-pakete/$VERSION"
        ssh $GH_SSH "mkdir -p $remote_dir"
        ( cd "$OUT" && scp -q "${assets[@]}" "$GH_SSH:$remote_dir/" )
        scp -q "$NOTES" "$GH_SSH:$remote_dir/notes.md"
        run_gh() { ssh $GH_SSH "cd $remote_dir && $*"; }
    else
        cp "$NOTES" "$OUT/notes.md"
        run_gh() { ( cd "$OUT" && eval "$*" ); }
    fi
    if run_gh "gh release view $VERSION -R $GH_REPO >/dev/null 2>&1"; then
        run_gh "gh release upload $VERSION -R $GH_REPO --clobber ${assets[*]}"
    else
        run_gh "gh release create $VERSION -R $GH_REPO --verify-tag --title 'OpensourceERP $VERSION' --notes-file notes.md ${assets[*]}"
    fi
    echo "https://github.com/$GH_REPO/releases/tag/$VERSION"
fi

if [[ "$SITE" = 1 ]]; then
    step "Website"
    [[ -n "$SITE_SSH" && -n "$SITE_DIR" ]] || die "SITE_SSH und SITE_DIR fehlen (packaging/release.conf)."
    ssh $SITE_SSH "mkdir -p $SITE_DIR/data"
    ssh $SITE_SSH "cat > $SITE_DIR/data/oserp_release.json" < "$RELEASE_JSON"
    ssh $SITE_SSH "cat > $SITE_DIR/data/oserp_changelog.json" < "$REPO/changelog.json"
    if [[ "$APT" = 1 ]]; then
        # Das Repository liegt in static/apt und kommt mit dem Bau der Seite nach
        # /apt/. Erst vollständig daneben ablegen, dann tauschen — apt soll nie
        # ein halbes Verzeichnis sehen.
        tar -C "$OUT/apt" -cf - . | ssh $SITE_SSH "set -e; cd $SITE_DIR/static; rm -rf apt.neu; mkdir apt.neu; tar -C apt.neu -xf -; rm -rf apt.alt; [ -d apt ] && mv apt apt.alt; mv apt.neu apt; rm -rf apt.alt"
        echo "apt-Repository übertragen."
    fi
    if [[ -n "$SITE_BUILD" ]]; then
        ssh $SITE_SSH "cd $SITE_DIR && $SITE_BUILD" | tail -n 12
    fi
    echo "Website aktualisiert."
fi

echo
if [[ "$GITHUB" = 1 && "$SITE" = 1 ]]; then
    echo "Version $VERSION ist veröffentlicht."
else
    echo "Fertig (Teilschritte, Version $VERSION)."
fi
