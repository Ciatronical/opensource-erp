#!/bin/bash
# =============================================================================
#  packaging/sign.sh — Windows-Installer signieren (Azure Artifact Signing)
# =============================================================================
#  Signiert die angegebenen Dateien (.exe, .ps1 …) mit dem Zertifikat aus
#  Azure Artifact Signing. Der Schlüssel liegt bei Microsoft; hier braucht es
#  nur die Zugangsdaten einer App-Registrierung mit der Rolle
#  "Artifact Signing Certificate Profile Signer".
#
#  Aufruf:
#    packaging/sign.sh out/OpensourceERP-Setup-150.exe [weitere Dateien]
#
#  Einstellungen in packaging/release.conf (nicht versioniert):
#    SIGN_ENDPOINT       z. B. weu.codesigning.azure.net (Region des Kontos)
#    SIGN_ALIAS          <Kontoname>/<Name des Zertifikatprofils>
#    SIGN_TENANT_ID, SIGN_CLIENT_ID, SIGN_CLIENT_SECRET
#  Ohne SIGN_ENDPOINT wird nichts signiert (Rückgabe 0), die Pakete bleiben
#  wie bisher unsigniert.
#
#  Braucht: Java und jsign ab 7.7 (https://github.com/ebourg/jsign/releases).
#  Gesucht wird JSIGN_JAR, sonst ~/.local/opt/jsign/jsign.jar; Java aus dem
#  PATH, sonst ~/.local/opt/jre/bin/java.
# =============================================================================
set -euo pipefail

PKG_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
die() { echo "FEHLER: $*" >&2; exit 1; }

SIGN_ENDPOINT=""; SIGN_ALIAS=""; SIGN_TENANT_ID=""; SIGN_CLIENT_ID=""; SIGN_CLIENT_SECRET=""
SIGN_TSA="http://timestamp.acs.microsoft.com"
[[ -f "$PKG_DIR/release.conf" ]] && source "$PKG_DIR/release.conf"

[[ $# -gt 0 ]] || die "Keine Datei angegeben."
if [[ -z "$SIGN_ENDPOINT" ]]; then
    echo "Signatur nicht eingerichtet (SIGN_ENDPOINT in release.conf) — Dateien bleiben unsigniert."
    exit 0
fi
[[ -n "$SIGN_ALIAS" && -n "$SIGN_TENANT_ID" && -n "$SIGN_CLIENT_ID" && -n "$SIGN_CLIENT_SECRET" ]] \
    || die "SIGN_ALIAS, SIGN_TENANT_ID, SIGN_CLIENT_ID und SIGN_CLIENT_SECRET fehlen (release.conf)."

JSIGN_JAR="${JSIGN_JAR:-$HOME/.local/opt/jsign/jsign.jar}"
[[ -f "$JSIGN_JAR" ]] || die "jsign fehlt: $JSIGN_JAR"
JAVA="$(command -v java || true)"
[[ -n "$JAVA" ]] || JAVA="$HOME/.local/opt/jre/bin/java"
[[ -x "$JAVA" ]] || die "Java fehlt."
for f in "$@"; do [[ -f "$f" ]] || die "Datei fehlt: $f"; done

# Zugangsdaten über die Umgebung, damit sie nicht in der Prozessliste stehen.
# Ein Aufruf für alle Dateien: jsign holt die Zertifikatkette dann nur einmal.
AZURE_TENANT_ID="$SIGN_TENANT_ID" AZURE_CLIENT_ID="$SIGN_CLIENT_ID" AZURE_CLIENT_SECRET="$SIGN_CLIENT_SECRET" \
    "$JAVA" -jar "$JSIGN_JAR" --storetype TRUSTEDSIGNING \
        --keystore "${SIGN_ENDPOINT#https://}" --alias "$SIGN_ALIAS" \
        --tsaurl "$SIGN_TSA" --tsmode RFC3161 --replace "$@"

# Gegenprobe: jede Datei muss jetzt eine Signatur tragen
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
for f in "$@"; do
    cp "$f" "$tmp/probe.${f##*.}"
    ( cd "$tmp" && "$JAVA" -jar "$JSIGN_JAR" extract --format PEM "probe.${f##*.}" >/dev/null ) \
        || die "Keine Signatur in $f"
    rm -f "$tmp"/probe.*
    echo "Signiert: $f"
done
