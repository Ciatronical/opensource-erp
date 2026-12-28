#!/bin/bash
# tools/version-bump.sh
# Stellt sicher, dass version.json genau eine Nummer über dem Stand im
# Remote-Repository liegt.
#
# OSERP ist ein Rolling Release: Die Versionsnummer ist eine fortlaufende Zahl
# (Startwert 125) und steigt mit jeder neuen Version um eins — eine neue Version
# entsteht nur mit "tools/fix-ws.sh -v", ein Push ohne -v lässt sie stehen. Der
# Zähler liegt eingecheckt in version.json, weil jede Installation nach
# 'git pull' selbst baut und der Docker-Bau kein .git kennt. Vite setzt die
# Zahl beim Bau als __OSERP_VERSION__ ein (vite.config.js), angezeigt wird sie
# in der Über-Ansicht.
#
# Das Skript zählt nicht blind hoch, sondern vergleicht mit dem Remote-Stand:
# Liegt die lokale Nummer bereits darüber, bleibt sie stehen. Mehrere Aufrufe
# vor einem Push ergeben deshalb dieselbe Nummer. Kennt das Remote noch keine
# version.json, bleibt der lokale Wert unverändert (erster Push = Startwert).
#
# Aufgerufen von tools/fix-ws.sh -v (vor dem Commit) und vom Hook
# tools/hooks/pre-push (Sicherung für einen Push ohne fix-ws.sh).
#
# Aufruf:  tools/version-bump.sh [remote-stand]
#   remote-stand  Commit oder Ref des Remote-Stands, Vorgabe: Upstream des
#                 aktuellen Zweigs
# Ausgabe: die neue Nummer, falls version.json geändert wurde, sonst nichts.
# Außerhalb des Hauptzweigs geschieht nichts.

set -u

TOP=$(git rev-parse --show-toplevel 2>/dev/null) || exit 0
FILE="$TOP/version.json"
[ -f "$FILE" ] || exit 0

# Erste Zahl aus dem Inhalt einer version.json (Standardeingabe)
read_version() {
    grep -oE '"version"[[:space:]]*:[[:space:]]*[0-9]+' | grep -oE '[0-9]+$' | head -n1
}

# Hauptzweig laut Remote, sonst main
main_branch() {
    local head
    head=$(git symbolic-ref --quiet --short refs/remotes/origin/HEAD 2>/dev/null)
    echo "${head#origin/}" | grep . || echo main
}

REMOTE_REF="${1:-}"
if [ -z "$REMOTE_REF" ]; then
    # Ohne Angabe gilt der Upstream — gezählt wird nur im Hauptzweig
    [ "$(git rev-parse --abbrev-ref HEAD 2>/dev/null)" = "$(main_branch)" ] || exit 0
    REMOTE_REF='@{upstream}'
fi

remote=$(git show "$REMOTE_REF:version.json" 2>/dev/null | read_version)
[ -n "$remote" ] || exit 0

local_version=$(read_version < "$FILE")
if [ -z "$local_version" ]; then
    echo "version-bump: keine Versionsnummer in $FILE gefunden" >&2
    exit 1
fi

[ "$local_version" -gt "$remote" ] && exit 0

next=$((remote + 1))
printf '{\n    "version": %s\n}\n' "$next" > "$FILE"
echo "$next"
