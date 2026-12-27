#!/bin/bash
# tools/version-tag.sh
# Setzt den Git-Tag zur Versionsnummer: Der Tag heißt wie die Zahl in
# version.json (125, 126, …) und hängt am Commit, der diesen Stand ins
# Remote-Repository bringt.
#
# Mehrere Commits vor einem Push tragen dieselbe Nummer (version-bump.sh zählt
# je Push nur einmal). Der Tag wandert deshalb mit, solange er noch nicht im
# Remote-Stand enthalten ist; ein bereits übertragener Tag wird nie versetzt.
#
# Aufgerufen von tools/fix-ws.sh (nach dem Commit, vor dem Push — übertragen
# wird der Tag dort mit "git push --follow-tags") und vom Hook
# tools/hooks/pre-push (Push ohne fix-ws.sh).
#
# Aufruf:  tools/version-tag.sh [commit] [remote-stand]
#   commit        Commit, der den Tag bekommt, Vorgabe: HEAD
#   remote-stand  Commit oder Ref des Remote-Stands, Vorgabe: Upstream des
#                 aktuellen Zweigs
# Ausgabe: der Tag, falls er gesetzt oder versetzt wurde, sonst nichts.
# Ohne Angaben geschieht außerhalb des Hauptzweigs nichts.

set -u

git rev-parse --show-toplevel >/dev/null 2>&1 || exit 0

read_version() {
    grep -oE '"version"[[:space:]]*:[[:space:]]*[0-9]+' | grep -oE '[0-9]+$' | head -n1
}

main_branch() {
    local head
    head=$(git symbolic-ref --quiet --short refs/remotes/origin/HEAD 2>/dev/null)
    echo "${head#origin/}" | grep . || echo main
}

COMMIT="${1:-}"
REMOTE_REF="${2:-}"
if [ -z "$COMMIT" ]; then
    [ "$(git rev-parse --abbrev-ref HEAD 2>/dev/null)" = "$(main_branch)" ] || exit 0
    COMMIT=HEAD
fi
[ -n "$REMOTE_REF" ] || REMOTE_REF='@{upstream}'

sha=$(git rev-parse --verify --quiet "$COMMIT^{commit}") || exit 0
version=$(git show "$sha:version.json" 2>/dev/null | read_version)
[ -n "$version" ] || exit 0

# Trägt der Remote-Stand schon dieselbe Nummer, bringt dieser Commit keine neue Version
remote_version=$(git show "$REMOTE_REF:version.json" 2>/dev/null | read_version)
[ -n "$remote_version" ] && [ "$version" -le "$remote_version" ] && exit 0

tagged=$(git rev-parse --verify --quiet "refs/tags/$version^{commit}")
[ "$tagged" = "$sha" ] && exit 0
if [ -n "$tagged" ]; then
    # Schon übertragen (im Remote-Stand enthalten)? Dann bleibt der Tag, wo er ist.
    if git merge-base --is-ancestor "$tagged" "$REMOTE_REF" 2>/dev/null; then
        exit 0
    fi
fi
# Mit Anmerkung, damit "git push --follow-tags" ihn mitnimmt
git tag -f -a "$version" -m "Version $version" "$sha" >/dev/null || exit 1
echo "$version"
