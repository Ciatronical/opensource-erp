#!/usr/bin/env bash
# install/asterisk/weiterleitung-einrichten.sh
#
# Bindet die Telefoneinstellungen aus OpensourceERP (Firmenkonfiguration →
# Telefon: klingelnde Telefone, Weiterleitung aufs Handy, Klingeldauer,
# Ansagetext, Anrufbeantworter) in die Telefonanlage ein. Einmal je Server;
# nach einem Update von OpensourceERP noch einmal, wenn die Oberfläche darauf
# hinweist.
#
#   ./weiterleitung-einrichten.sh           Vorschau: zeigt die Änderungen, ändert nichts
#   sudo ./weiterleitung-einrichten.sh      richtet ein (fragt vorher nach)
#   sudo ./weiterleitung-einrichten.sh -y   richtet ein, ohne nachzufragen
#   ./weiterleitung-einrichten.sh -p        prüft nur: Exit 0 = alles eingerichtet,
#                                           Exit 3 = es gibt etwas einzurichten
#
# OpensourceERP ruft beides selbst auf: -p für den Hinweis in der
# Firmenkonfiguration, -y über den Knopf „Jetzt einrichten“ dort (fragt nach
# Benutzer und Passwort für die Root-Rechte).
#
# Was geschieht:
#   1. oserp-weiterleitung.ael kommt nach /etc/asterisk und wird in
#      extensions.ael eingebunden. Die Datei bringt auch die Kontexte
#      oserp-eingang und oserp-telefon mit, über die in OpensourceERP neu
#      angelegte Leitungen und Telefone ohne Eintrag im Wählplan laufen.
#   2. In extensions.ael wird bei jeder eingehenden Leitung (Block mit
#      ODBC_CALLIN) das Dial() durch &oserp-klingeln(...) ersetzt.
#   3. Spricht eine Leitung eine Ansage über edge-tts-ansage.agi, nimmt sie
#      künftig den Text aus OpensourceERP; ohne hinterlegten Text bleibt es
#      bei der bisherigen Ansage. Das gilt auch für die aufgezeichnete Ansage
#      (Playback) im selben Block.
#   4. func_odbc.conf bekommt den Abschnitt [CALLLINE]; die Abfrage einer
#      älteren Einrichtung wird auf den aktuellen Stand gebracht.
#   5. Für den Anrufbeantworter, der sich in OpensourceERP je Leitung
#      einschalten lässt, kommt oserp-ansage.agi in den AGI-Ordner (spricht
#      den Ansagetext), und die voicemail.conf wird einmalig gesichert
#      (voicemail.conf.vor-oserp) — die Postfächer legt OpensourceERP dort
#      später selbst an.
#   6. Wählplan und func_odbc werden neu geladen. Übernimmt die Telefonanlage
#      den neuen Stand nicht oder bricht das Skript mittendrin ab, kommen die
#      Sicherungen zurück.
#
# Vor dem Einspielen prüft aelparse den neuen Wählplan. Die bisherigen Dateien
# bleiben als *.vor-weiterleitung-<Zeitstempel> liegen. Ein zweiter Lauf ändert
# nichts mehr.
#
# Anderer Ordner als /etc/asterisk: ASTERISK_ETC=/pfad ./weiterleitung-einrichten.sh
# Andere Asterisk-Instanz (Tests):   ASTERISK_CMD="asterisk -C /pfad/asterisk.conf"
# Anderer AGI-Ordner:                ASTERISK_AGI=/pfad

set -euo pipefail

ETC="${ASTERISK_ETC:-/etc/asterisk}"
read -r -a ASTERISK <<< "${ASTERISK_CMD:-asterisk}"
HERE="$(dirname "$(readlink -f "$0")")"
YES=0
CHECK=0
case "${1:-}" in
    -y) YES=1 ;;
    -p) CHECK=1 ;;
esac

AEL="$ETC/extensions.ael"
ODBC="$ETC/func_odbc.conf"
VOICEMAIL="$ETC/voicemail.conf"
MACRO="oserp-weiterleitung.ael"
AGI="oserp-ansage.agi"

for file in "$AEL" "$ODBC"; do
    [[ -r "$file" ]] || { echo "Fehlt oder nicht lesbar: $file" >&2; exit 1; }
done
command -v aelparse >/dev/null || { echo "aelparse fehlt (gehört zum Paket asterisk)" >&2; exit 1; }

WORK="$(mktemp -d)"

# Ausgabe eines Konsolenkommandos der Telefonanlage, vollständig eingelesen
pbx() { "${ASTERISK[@]}" -rx "$1" 2>&1 || true; }

# Stellt den Stand vor dem Einspielen wieder her. applying steht auf 1, solange
# die Telefonanlage geändert, der neue Stand aber noch nicht bestätigt ist.
applying=0
stamp=""
restore() {
    applying=0
    echo "Stelle den alten Stand wieder her." >&2
    cat "$AEL.vor-weiterleitung-$stamp" > "$AEL" || true
    cat "$ODBC.vor-weiterleitung-$stamp" > "$ODBC" || true
    # Was dieser Lauf neu angelegt hat, verschwindet wieder
    if [[ -f "$ETC/$MACRO.vor-weiterleitung-$stamp" ]]; then
        cat "$ETC/$MACRO.vor-weiterleitung-$stamp" > "$ETC/$MACRO" || true
    else
        rm -f "$ETC/$MACRO" || true
    fi
    if [[ -f "$WORK/$AGI.vorher" ]]; then
        cat "$WORK/$AGI.vorher" > "$AGI_DIR/$AGI" || true
    else
        rm -f "$AGI_DIR/$AGI" || true
    fi
    pbx "module reload func_odbc.so" >/dev/null
    pbx "ael reload" >/dev/null
}
# Läuft bei jedem Ende des Skripts, auch nach einem Fehler oder Strg+C
finish() {
    local status=$?
    # Ab hier läuft das Aufräumen zu Ende: Ein weiteres Strg+C bräche sonst den
    # Rückbau mittendrin ab, und die Telefonanlage behielte den neuen Wählplan
    trap '' INT TERM HUP
    if [[ $applying -eq 1 ]]; then
        restore
        [[ $status -ne 0 ]] || status=1
    fi
    rm -rf "$WORK"
    exit "$status"
}
trap finish EXIT
trap 'exit 130' INT TERM HUP

# AGI-Ordner der Telefonanlage: dorthin kommt das Skript, das den Ansagetext spricht
AGI_DIR="${ASTERISK_AGI:-}"
if [[ -z "$AGI_DIR" ]]; then
    settings="$(pbx "core show settings")"
    if [[ "$settings" =~ AGI\ Scripts\ directory:[[:space:]]*([^[:space:]]+) ]]; then AGI_DIR="${BASH_REMATCH[1]}"; fi
fi
AGI_DIR="${AGI_DIR:-/usr/share/asterisk/agi-bin}"

# Was dem Anrufbeantworter fehlt, hält die Einrichtung nicht auf — es wird am Ende genannt
hints=()
for tool in edge-tts sox; do
    PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin command -v "$tool" >/dev/null \
        || hints+=("$tool fehlt im Suchpfad der Telefonanlage: Der Ansagetext wird nicht gesprochen, Anrufer hören die Standardansage.")
done
[[ -f "$VOICEMAIL" ]] || hints+=("$VOICEMAIL fehlt: Der Anrufbeantworter lässt sich in OpensourceERP nicht einschalten.")

# ── Neuen Wählplan bauen ─────────────────────────────────────────────
# Je Block „name => { … ODBC_CALLIN(…,Leitung,…) … Dial(Telefone[,Dauer]); … }"
# wird das Dial() ersetzt. Als Amt dient der Name des Blocks, wenn es dazu
# eine Gegenstelle für ausgehende Anrufe gibt (SIP/${EXTEN}@name).
awk -v report="$WORK/report" '
    function trim(s) { gsub(/^[ \t]+|[ \t]+$/, "", s); return s }
    NR == FNR { while (match($0, /SIP\/\$\{EXTEN\}@[A-Za-z0-9_-]+/)) { trunk[substr($0, RSTART + 13, RLENGTH - 13)] = 1; $0 = substr($0, RSTART + RLENGTH) } next }
    # Bereits umgestellte Ansage (if / neu / else / alt / Ende) unverändert lassen
    skip > 0 { skip--; print; next }
    /\$\{LEN\(\$\{oserp_ansage\}\)\}/ { skip = 4; print; next }
    /^[ \t]*[A-Za-z0-9_.-]+[ \t]*=>/ { name = $0; sub(/[ \t]*=>.*/, "", name); name = trim(name); line = ""; announce_line = ""; speak = "" }
    /ODBC_CALLIN\(/ && !/^[ \t]*\/\// {
        args = $0; sub(/.*ODBC_CALLIN\(/, "", args)
        n = split(args, part, ","); line = (n >= 2) ? trim(part[2]) : ""; announce_line = line
    }
    # Bereits umgestellte Leitung: ein weiteres Dial() im selben Block bleibt, wie es ist
    /^[ \t]*&oserp-klingeln\(/ { announce_line = $0; sub(/.*&oserp-klingeln\(/, "", announce_line); sub(/,.*/, "", announce_line); announce_line = trim(announce_line); line = "" }
    line != "" && /^[ \t]*Dial\(.*\);/ {
        indent = $0; sub(/Dial\(.*/, "", indent)
        inner = $0; sub(/^[ \t]*Dial\(/, "", inner)
        rest = inner; sub(/^[^;]*\);/, "", rest); inner = substr(inner, 1, length(inner) - length(rest) - 2)
        n = split(inner, arg, ",")
        if (n > 2) {
            print "  Zeile " FNR ": Dial() mit Optionen, bitte von Hand umstellen (Leitung " line ")" > report
        } else if (!(name in trunk)) {
            print "  Zeile " FNR ": kein Amt „" name "“ für ausgehende Anrufe gefunden, bitte von Hand umstellen (Leitung " line ")" > report
        } else {
            print "  " line ": klingelt " trim(arg[1]) ", Weiterleitung über " name > report
            $0 = indent "&oserp-klingeln(" line "," trim(arg[1]) "," name "," (n == 2 ? trim(arg[2]) : "") ");" rest
            line = ""
        }
    }
    # Ansage: Text aus OpensourceERP, sonst die bisherige Zeile
    announce_line != "" && /^[ \t]*AGI\(edge-tts-ansage\.agi,".*",[^,"]*,[^,"]*\);/ && !/oserp_ansage/ {
        indent = $0; sub(/AGI\(.*/, "", indent)
        tail = $0; sub(/.*",/, "", tail); sub(/\);.*/, "", tail)
        speak = "AGI(edge-tts-ansage.agi,\"${oserp_ansage}\"," tail ");"
        print "  " announce_line ": Ansagetext aus OpensourceERP, sonst wie bisher" > report
        print indent "if (${LEN(${oserp_ansage})} > 0) {"
        print indent "\t" speak
        print indent "} else {"
        print indent "\t" trim($0)
        print indent "}"
        next
    }
    speak != "" && /^[ \t]*Playback\(.*\);/ {
        indent = $0; sub(/Playback\(.*/, "", indent)
        print indent "if (${LEN(${oserp_ansage})} > 0) {"
        print indent "\t" speak
        print indent "} else {"
        print indent "\t" trim($0)
        print indent "}"
        next
    }
    { print }
' "$AEL" "$AEL" > "$WORK/extensions.ael"

grep -q "^#include \"$MACRO\"" "$WORK/extensions.ael" \
    || printf '\n// Zeitgesteuerte Rufweiterleitung aus OpensourceERP (Firmenkonfiguration → Telefon)\n#include "%s"\n' "$MACRO" >> "$WORK/extensions.ael"

# ── func_odbc: Abschnitt mit dem DSN der Anruferkennung ──────────────
cp "$ODBC" "$WORK/func_odbc.conf"
if ! grep -q '^\[CALLLINE\]' "$ODBC"; then
    dsn="$(awk '/^\[CALLIN\]/ { found = 1; next } found && /^dsn[ \t]*=/ { sub(/^dsn[ \t]*=[ \t]*/, ""); print; exit }' "$ODBC")"
    sed "s/^dsn=.*/dsn=${dsn:-crmti}/" "$HERE/func_odbc-weiterleitung.conf" >> "$WORK/func_odbc.conf"
else
    # Ältere Einrichtung: die Abfrage auf den Stand dieser Version bringen
    wanted="$(grep '^read=' "$HERE/func_odbc-weiterleitung.conf")"
    awk -v wanted="$wanted" '
        /^\[/ { inside = ($0 == "[CALLLINE]") }
        inside && /^read[ \t]*=/ { print wanted; next }
        { print }
    ' "$ODBC" > "$WORK/func_odbc.conf"
fi

# ── Prüfen ───────────────────────────────────────────────────────────
# aelparse -d liest den Wählplan samt eingebundener Dateien aus dem aktuellen Ordner
for file in "$ETC"/*.ael; do
    [[ "$(basename "$file")" == "extensions.ael" ]] || cp "$file" "$WORK/"
done
cp "$HERE/$MACRO" "$WORK/$MACRO"
if ! (cd "$WORK" && aelparse -d -n -q) > "$WORK/aelparse.log" 2>&1 \
    || grep -Eq 'syntax error|ERROR|[1-9][0-9]* (syntax|semantic) errors' "$WORK/aelparse.log"; then
    echo "Der neue Wählplan besteht die Prüfung nicht, es wurde nichts geändert:" >&2
    grep -E 'error|ERROR|WARNING' "$WORK/aelparse.log" >&2 || cat "$WORK/aelparse.log" >&2
    exit 1
fi

# ── Zeigen ───────────────────────────────────────────────────────────
echo "Leitungen:"
if [[ -s "$WORK/report" ]]; then cat "$WORK/report"; else echo "  keine umzustellen (bereits eingerichtet oder kein Block mit ODBC_CALLIN und Dial)"; fi
echo
if diff -q "$AEL" "$WORK/extensions.ael" >/dev/null && diff -q "$ODBC" "$WORK/func_odbc.conf" >/dev/null \
    && cmp -s "$HERE/$MACRO" "$ETC/$MACRO" 2>/dev/null && cmp -s "$HERE/$AGI" "$AGI_DIR/$AGI" 2>/dev/null; then
    echo "Alles ist bereits eingerichtet."
    if [[ ${#hints[@]} -gt 0 ]]; then printf 'Hinweis: %s\n' "${hints[@]}"; fi
    exit 0
fi
if [[ $CHECK -eq 1 ]]; then
    echo "Die Einrichtung ist nicht auf dem Stand dieser Version von OpensourceERP."
    exit 3
fi
diff -u "$AEL" "$WORK/extensions.ael" || true
diff -u "$ODBC" "$WORK/func_odbc.conf" || true
if [[ ! -f "$ETC/$MACRO" ]]; then
    echo "Neu: $ETC/$MACRO"
elif ! cmp -s "$HERE/$MACRO" "$ETC/$MACRO"; then
    diff -u "$ETC/$MACRO" "$HERE/$MACRO" || true
fi
cmp -s "$HERE/$AGI" "$AGI_DIR/$AGI" 2>/dev/null || echo "Ansage-Skript: $AGI_DIR/$AGI wird $([[ -f "$AGI_DIR/$AGI" ]] && echo erneuert || echo angelegt)"
echo
echo "Der neue Wählplan hat die Prüfung mit aelparse bestanden."

if [[ $EUID -ne 0 ]]; then
    echo "Vorschau, nichts geändert. Einrichten mit: sudo $0"
    exit 0
fi
if [[ $YES -ne 1 ]]; then
    read -r -p "Jetzt einrichten und die Telefonanlage neu laden? [j/N] " answer
    [[ "$answer" =~ ^[jJyY]$ ]] || { echo "Abgebrochen, nichts geändert."; exit 0; }
fi

# ── Einspielen ───────────────────────────────────────────────────────
# Ohne laufende Telefonanlage ließe sich nicht prüfen, ob sie den neuen Stand annimmt
if ! version="$("${ASTERISK[@]}" -rx "core show version" 2>&1)"; then
    echo "Die Telefonanlage antwortet nicht, es wurde nichts geändert:" >&2
    echo "  $version" >&2
    exit 1
fi

stamp="$(date +%Y%m%d-%H%M%S)"
cp -p "$AEL" "$AEL.vor-weiterleitung-$stamp"
cp -p "$ODBC" "$ODBC.vor-weiterleitung-$stamp"
if [[ -f "$ETC/$MACRO" ]]; then cp -p "$ETC/$MACRO" "$ETC/$MACRO.vor-weiterleitung-$stamp"; fi
if [[ -f "$AGI_DIR/$AGI" ]]; then cp -p "$AGI_DIR/$AGI" "$WORK/$AGI.vorher"; fi

# Ab hier ändert sich die Telefonanlage. Endet das Skript, bevor der neue Stand
# bestätigt ist — gleich aus welchem Grund —, stellt finish() den alten wieder her.
applying=1
install -m 644 "$HERE/$MACRO" "$ETC/$MACRO"
chown --reference="$AEL" "$ETC/$MACRO"
# Ansage-Skript des Anrufbeantworters; es ersetzt nichts Vorhandenes
install -d "$AGI_DIR"
install -m 755 "$HERE/$AGI" "$AGI_DIR/$AGI"
# Postfächer vor der ersten Änderung durch OpensourceERP sichern. cp -p lässt
# Besitzer und Rechte, wie sie sind: die Datei enthält PINs.
if [[ -f "$VOICEMAIL" && ! -e "$VOICEMAIL.vor-oserp" ]]; then cp -p "$VOICEMAIL" "$VOICEMAIL.vor-oserp"; fi
# Inhalt ersetzen, Besitzer und Rechte der Dateien bleiben
cat "$WORK/extensions.ael" > "$AEL"
cat "$WORK/func_odbc.conf" > "$ODBC"

# Ob das Neuladen geklappt hat, zeigt erst die Prüfung danach
pbx "module reload func_odbc.so" >/dev/null
pbx "ael reload" >/dev/null
sleep 1

# Hat die Telefonanlage alles übernommen? Die Ausgabe wird erst vollständig
# eingelesen und dann durchsucht. Ein „asterisk -rx … | grep -q" täuscht: grep
# beendet sich beim ersten Treffer, das noch schreibende asterisk wird dadurch
# abgebrochen, und mit pipefail gälte die bestandene Prüfung als gescheitert.
# Gesucht wird die Kopfzeile „[ Context 'name' created by …": Den bloßen Namen
# nennt die Telefonanlage auch in der Meldung, dass es den Kontext nicht gibt.
klingeln="$(pbx "dialplan show oserp-klingeln")"
eingang="$(pbx "dialplan show oserp-eingang")"
aufgelegt="$(pbx "dialplan show oserp-aufgelegt")"
abfrage="$(pbx "core show function ODBC_CALLLINE")"
# Ohne „exec" zeigt die Telefonanlage nur die Abfrage, die sie stellen würde
abfrage_sql="$(pbx "odbc read ODBC_CALLLINE oserp,0")"
missing=()
[[ "$klingeln" == *"[ Context 'oserp-klingeln' "* ]] || missing+=("Baustein oserp-klingeln fehlt im Wählplan")
[[ "$klingeln" == *"VoiceMail("* && "$klingeln" == *"Ringing("* ]] || missing+=("Baustein oserp-klingeln ist nicht auf dem neuen Stand (Anrufbeantworter fehlt)")
[[ "$eingang" == *"[ Context 'oserp-eingang' "* && "$eingang" == *"oserp-klingeln"* ]] || missing+=("Kontext oserp-eingang fehlt im Wählplan")
[[ "$aufgelegt" == *"[ Context 'oserp-aufgelegt' "* ]] || missing+=("Kontext oserp-aufgelegt fehlt im Wählplan")
[[ "$abfrage" == *"ODBC_CALLLINE"* && "$abfrage" != *"No function"* ]] || missing+=("Abfrage ODBC_CALLLINE fehlt")
[[ "$abfrage_sql" == *"SELECT * FROM CallLine("* ]] || missing+=("Abfrage ODBC_CALLLINE ist nicht auf dem neuen Stand")

if [[ ${#missing[@]} -eq 0 ]]; then
    applying=0
    echo "Eingerichtet. Sicherungen: $AEL.vor-weiterleitung-$stamp, $ODBC.vor-weiterleitung-$stamp"
    echo "Die Regeln stehen in OpensourceERP unter Firmenkonfiguration → Telefon."
    # Der Anrufbeantworter braucht VoiceMail() und AGI() der Telefonanlage
    for application in VoiceMail AGI; do
        info="$(pbx "core show application $application")"
        [[ "$info" != *"not registered"* && "$info" == *"$application"* ]] \
            || hints+=("Der Telefonanlage fehlt die Anwendung $application() (Module app_voicemail, res_agi): Der Anrufbeantworter lässt sich in OpensourceERP nicht einschalten.")
    done
    if [[ ${#hints[@]} -gt 0 ]]; then printf 'Hinweis: %s\n' "${hints[@]}"; fi
else
    echo "Die Telefonanlage hat die Änderung nicht übernommen:" >&2
    printf '  %s\n' "${missing[@]}" >&2
    # finish() stellt den alten Stand wieder her
    exit 1
fi
