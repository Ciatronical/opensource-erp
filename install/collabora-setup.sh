#!/usr/bin/env bash
#
# Office-Dokumente im Dateimanager bearbeiten: Collabora Online einrichten.
#
# Collabora Online (CODE) ist der Office-Editor, den auch OpenCloud und
# Nextcloud einbinden. Dieses Skript installiert ihn auf diesem Rechner und
# hängt ihn hinter den Apache von OpensourceERP — Browser und Editor laufen
# danach unter derselben Adresse. Einmal mit sudo ausführen:
#
#   sudo ./install/collabora-setup.sh                       Name aus dem Zertifikat
#   sudo ./install/collabora-setup.sh erp.example.de        Name angeben
#   sudo ./install/collabora-setup.sh erp.example.de erp.lan  weitere Namen
#
# Argumente: die Namen, unter denen die Benutzer OpensourceERP im Browser
# aufrufen. Nur von diesen Adressen nimmt der Editor Dateien an.
#
# Idempotent: ein erneuter Lauf aktualisiert Pakete und Einträge, sonst nichts.
# In OpensourceERP ist nichts einzustellen — der Dateimanager zeigt
# „Bearbeiten" und „Neues Dokument", sobald der Editor antwortet.
set -euo pipefail

if [[ $EUID -ne 0 ]]; then
    echo "Bitte mit sudo ausführen." >&2
    exit 1
fi

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
CONF_SRC="$HERE/oserp-collabora.conf"
CONF_DST=/etc/apache2/oserp-collabora.conf
COOL_XML=/etc/coolwsd/coolwsd.xml
KEYRING=/usr/share/keyrings/collaboraonline-release-keyring.gpg
REPO_URL=https://www.collaboraoffice.com/repos/CollaboraOnline/CODE-deb
MARK_BEGIN="# >>> oserp-collabora"
MARK_END="# <<< oserp-collabora"

# vHost finden: der mit dem Let's-Encrypt-Zertifikat (Installer oder Handarbeit)
VHOST="$(grep -lE 'SSLCertificateFile\s+/etc/letsencrypt' /etc/apache2/sites-enabled/*.conf 2>/dev/null | head -1 || true)"
if [[ -z "$VHOST" ]]; then
    echo "Kein HTTPS-vHost mit Let's-Encrypt-Zertifikat unter /etc/apache2/sites-enabled gefunden." >&2
    echo "Der Editor braucht HTTPS — bitte zuerst das Zertifikat einrichten (install/install.sh)." >&2
    exit 1
fi
VHOST="$(readlink -f "$VHOST")"

# Apache-Variablen (${NAME}) durch ihre Define-Werte ersetzen. Der Voll-Installer
# (install/install.sh) schreibt den Servernamen nicht in den vHost, sondern als
# "Define OSERP_SERVER_NAME …" nach conf-available/oserp-defines.conf.
apache_expand() {
    local text="$1" var value
    while [[ "$text" =~ \$\{([A-Za-z0-9_]+)\} ]]; do
        var="${BASH_REMATCH[1]}"
        # -R statt -r: die Einträge in conf-enabled/sites-enabled sind Verknüpfungen
        value="$(grep -RhE "^\s*Define\s+$var\s+\S" /etc/apache2/conf-enabled /etc/apache2/sites-enabled /etc/apache2/apache2.conf 2>/dev/null | head -1 | awk '{gsub(/"/, "", $3); print $3}' || true)"
        if [[ -z "$value" ]]; then
            break
        fi
        text="${text//\$\{$var\}/$value}"
    done
    printf '%s' "$text"
}

# Namen: Argumente. Sonst der Name des Zertifikats — aber nur, wenn der vHost
# auch unter diesem Namen läuft (bei einem Wildcard-Zertifikat oder einem von
# certbot neu ausgestellten "name-0001" heißt der Ordner anders als die Adresse).
# Passt er nicht, der erste Name des vHosts.
HOSTS=("$@")
if [[ ${#HOSTS[@]} -eq 0 ]]; then
    VHOST_NAMES="$(apache_expand "$(grep -iE '^\s*Server(Name|Alias)\s' "$VHOST" || true)" \
        | sed -E 's/^\s*\S+\s+//' | tr -s ' \t' '\n' \
        | grep -E '^[0-9A-Za-z-]+(\.[0-9A-Za-z-]+)+$' | awk '!seen[$0]++' || true)"
    CERT_NAME="$(apache_expand "$(grep -oE 'SSLCertificateFile\s+/etc/letsencrypt/live/[^/]+' "$VHOST" | head -1 | sed 's#.*/##' || true)")"
    CERT_NAME="${CERT_NAME%-[0-9][0-9][0-9][0-9]}"
    if [[ "$CERT_NAME" =~ ^[0-9A-Za-z.-]+$ ]] && { [[ -z "$VHOST_NAMES" ]] || grep -qxF "$CERT_NAME" <<<"$VHOST_NAMES"; }; then
        HOSTS=("$CERT_NAME")
    elif [[ -n "$VHOST_NAMES" ]]; then
        HOSTS=("$(head -1 <<<"$VHOST_NAMES")")
    fi
fi
if [[ ${#HOSTS[@]} -eq 0 ]]; then
    echo "Die Adresse ließ sich nicht aus dem vHost ablesen — bitte angeben:" >&2
    echo "    sudo $0 <name> [weitere namen]   z. B. sudo $0 erp.example.de" >&2
    exit 1
fi
for h in "${HOSTS[@]}"; do
    if [[ ! "$h" =~ ^[0-9A-Za-z.-]+$ ]]; then
        echo "Ungültiger Name: $h" >&2
        exit 1
    fi
done

echo "Adresse(n): ${HOSTS[*]}"
echo "vHost:      $VHOST"
echo

# 1. Paketquelle von Collabora (signiert) und Pakete
echo "1. Collabora Online installieren ..."
# Schlüssel der Paketquelle. Die Adresse ohne „www" aus der Collabora-Anleitung
# leitet zeitweise auf einen Server um, der mit Fehler 500 antwortet — darum
# die Adresse mit „www" und als Ausweichadresse der Paketserver selbst. Erst in
# eine Zwischendatei laden: ein Fehlversuch darf keinen leeren Schlüssel hinterlassen.
KEY_TMP="$(mktemp)"
KEY_OK=0
for KEY_URL in \
    https://www.collaboraoffice.com/downloads/gpg/collaboraonline-release-keyring.gpg \
    https://pkgs.collaboraoffice.com/downloads/gpg/collaboraonline-release-keyring.gpg; do
    if curl -fsSL --retry 2 -m 60 -o "$KEY_TMP" "$KEY_URL" && [[ -s "$KEY_TMP" ]]; then
        KEY_OK=1
        break
    fi
done
if [[ $KEY_OK -ne 1 ]]; then
    rm -f "$KEY_TMP"
    echo "Der Schlüssel der Collabora-Paketquelle ließ sich nicht laden (Server von Collabora nicht erreichbar?)." >&2
    echo "Bitte später erneut versuchen." >&2
    exit 1
fi
install -m 644 "$KEY_TMP" "$KEYRING"
rm -f "$KEY_TMP"
cat > /etc/apt/sources.list.d/collaboraonline.sources <<SOURCES
Types: deb
URIs: $REPO_URL
Suites: ./
Signed-By: $KEYRING
SOURCES
apt-get update -qq
# Bei einem späteren Update fragt dpkg sonst, ob die angepasste coolwsd.xml
# ersetzt werden soll — ohne Terminal bricht das ab. Die eigene Fassung bleibt.
APT_OPTS=(-y -qq -o Dpkg::Options::=--force-confdef -o Dpkg::Options::=--force-confold)
DEBIAN_FRONTEND=noninteractive apt-get install "${APT_OPTS[@]}" coolwsd code-brand
# Deutsche Oberfläche und Rechtschreibprüfung — wenn die Paketquelle sie führt
for pkg in collaboraofficebasis-de collaboraoffice-dict-de collaboraoffice-dict-en; do
    if apt-cache show "$pkg" >/dev/null 2>&1; then
        DEBIAN_FRONTEND=noninteractive apt-get install "${APT_OPTS[@]}" "$pkg" || true
    fi
done
# Das Paket startet den Editor sofort mit seinen Auslieferungswerten (offen für
# alle Netze, vertraut der ersten Adresse). Anhalten, bis er eingestellt ist.
systemctl stop coolwsd 2>/dev/null || true

# 2. Editor einstellen: HTTPS macht Apache davor, der Editor selbst hört nur
#    lokal und nimmt Dateien nur von den genannten Adressen an.
echo "2. Editor einstellen ..."
if [[ ! -f "$COOL_XML" ]]; then
    echo "$COOL_XML fehlt — Installation unvollständig." >&2
    exit 1
fi
[[ -f "$COOL_XML.oserp-orig" ]] || cp -p "$COOL_XML" "$COOL_XML.oserp-orig"
python3 - "$COOL_XML" "${HOSTS[@]}" <<'PY'
import re, sys

path, hosts = sys.argv[1], sys.argv[2:]
xml = open(path, encoding='utf-8').read()

def set_value(xml, pattern, value, what):
    """Inhalt eines Elements ersetzen; pattern trifft das öffnende Tag."""
    new, count = re.subn(r'(' + pattern + r')[^<]*(</)', lambda m: m.group(1) + value + m.group(2), xml, count=1)
    if not count:
        print(f'   Hinweis: {what} nicht gefunden — bitte in {path} von Hand setzen.')
    return new

# HTTPS endet am Apache: der Editor spricht dahinter HTTP, baut seine Adressen aber als https/wss
ssl = re.search(r'<ssl desc="SSL settings">.*?</ssl>', xml, re.S)
if ssl:
    block = ssl.group(0)
    block = set_value(block, r'<enable\b[^>]*>', 'false', 'ssl.enable')
    block = set_value(block, r'<termination\b[^>]*>', 'true', 'ssl.termination')
    xml = xml[:ssl.start()] + block + xml[ssl.end():]
else:
    print(f'   Hinweis: Abschnitt ssl nicht gefunden — bitte ssl.enable=false und ssl.termination=true in {path} setzen.')

# Nur lokal lauschen — von außen geht es ausschließlich über den Apache.
# Mit „all" lauscht der Editor bei loopback nur auf IPv6 (::1); Apache und
# OpensourceERP sprechen ihn aber über 127.0.0.1 an — darum IPv4.
xml = set_value(xml, r'<proto\b[^>]*>', 'IPv4', 'net.proto')
xml = set_value(xml, r'<listen\b[^>]*>', 'loopback', 'net.listen')

# Dateien nur von OpensourceERP annehmen (sonst gälte: wer nach dem Start zuerst kommt)
groups = re.search(r'(<alias_groups\b[^>]*?)mode="[a-z]+"(\s*>)(.*?)(</alias_groups>)', xml, re.S)
if groups:
    body = re.sub(r'\s*<!-- oserp-begin -->.*?<!-- oserp-end -->', '', groups.group(3), flags=re.S)
    entry = ['<!-- oserp-begin -->', '<group>', f'    <host allow="true">https://{hosts[0]}</host>']
    entry += [f'    <alias>https://{h}</alias>' for h in hosts[1:]]
    entry += ['</group>', '<!-- oserp-end -->']
    indent = '\n            '
    xml = (xml[:groups.start()] + groups.group(1) + 'mode="groups"' + groups.group(2)
           + indent + indent.join(entry) + body + groups.group(4) + xml[groups.end():])
else:
    print(f'   Hinweis: alias_groups nicht gefunden — der Editor vertraut dann der ersten Adresse, die sich meldet.')

open(path, 'w', encoding='utf-8').write(xml)
PY
systemctl enable -q coolwsd
systemctl restart coolwsd

# 3. Apache: Module, Weiterleitung, Include in den HTTPS-vHost — einmalig, vor
#    dessen ErrorLog. Die Datei kann auch den HTTP-vHost (Port 80) enthalten;
#    dort gehört der Editor nicht hin.
echo "3. Apache einrichten ..."
if ! awk '
    /<VirtualHost[^>]*:443/ { in443 = 1 }
    /<\/VirtualHost>/ { in443 = 0 }
    in443 && /^[[:space:]]*ErrorLog/ { found = 1 }
    END { exit !found }
' "$VHOST"; then
    echo "Im HTTPS-vHost (<VirtualHost *:443>) von $VHOST fehlt eine ErrorLog-Zeile als" >&2
    echo "Ankerpunkt — bitte dort von Hand eintragen:  Include $CONF_DST" >&2
    exit 1
fi
# Ein halber Block von einem abgebrochenen Eingriff von Hand: das Entfernen
# würde sonst bis zum Dateiende löschen.
if [[ "$(grep -c "^$MARK_BEGIN" "$VHOST" || true)" != "$(grep -c "^$MARK_END" "$VHOST" || true)" ]]; then
    echo "In $VHOST steht ein unvollständiger Block '$MARK_BEGIN' … '$MARK_END'." >&2
    echo "Bitte die Zeilen von Hand entfernen und das Skript erneut starten." >&2
    exit 1
fi
a2enmod -q proxy proxy_http proxy_wstunnel >/dev/null

# Stand vor der Änderung merken: schlägt die Prüfung fehl, kommt alles zurück
VHOST_BAK="$(mktemp)"
CONF_BAK="$(mktemp)"
cat "$VHOST" > "$VHOST_BAK"
HAD_CONF=0
if [[ -f "$CONF_DST" ]]; then
    HAD_CONF=1
    cat "$CONF_DST" > "$CONF_BAK"
fi

install -m 644 "$CONF_SRC" "$CONF_DST"
VHOST_NEW="$(mktemp)"
sed "/^$MARK_BEGIN/,/^$MARK_END/d" "$VHOST" | awk -v inc="$CONF_DST" -v b="$MARK_BEGIN" -v e="$MARK_END" '
    /<VirtualHost[^>]*:443/ { in443 = 1 }
    /<\/VirtualHost>/ { in443 = 0 }
    in443 && !done && /^[[:space:]]*ErrorLog/ { print b; print "    Include " inc; print e; done = 1 }
    { print }
' > "$VHOST_NEW"
# Inhalt ersetzen, Datei behalten (Rechte, Besitzer, Verknüpfung aus sites-enabled)
cat "$VHOST_NEW" > "$VHOST"
rm -f "$VHOST_NEW"

if ! apache2ctl -t 2>&1; then
    echo "Apache-Konfiguration fehlerhaft — Änderungen werden zurückgenommen." >&2
    cat "$VHOST_BAK" > "$VHOST"
    if [[ $HAD_CONF -eq 1 ]]; then
        cat "$CONF_BAK" > "$CONF_DST"
    else
        rm -f "$CONF_DST"
    fi
    rm -f "$VHOST_BAK" "$CONF_BAK"
    exit 1
fi
rm -f "$VHOST_BAK" "$CONF_BAK"
systemctl reload apache2

# 4. Prüfen: Editor lokal, Editor über Apache, und der Rückweg vom Editor zu OpensourceERP
echo "4. Prüfen ..."
OK=1
# Die Antwort muss die Beschreibung des Editors sein. Status 200 allein genügt
# nicht: fehlt die Weiterleitung, liefert Apache dort die Startseite der Oberfläche.
is_discovery() {
    local url="$1" wait="$2"
    shift 2
    [[ "$(curl -fs -m "$wait" "$@" "$url" 2>/dev/null || true)" == *"<wopi-discovery"* ]]
}
# Der erste Start dauert (der Editor richtet seine Arbeitsumgebung ein)
for i in $(seq 1 30); do
    if is_discovery http://127.0.0.1:9980/hosting/discovery 5; then
        break
    fi
    sleep 2
done
if is_discovery http://127.0.0.1:9980/hosting/discovery 5; then
    echo "   Editor läuft (127.0.0.1:9980)"
else
    echo "   FEHLER: Editor antwortet nicht — siehe: journalctl -u coolwsd -n 50" >&2
    OK=0
fi
for h in "${HOSTS[@]}"; do
    # Das Zertifikat lautet auf den ersten Namen; weitere Adressen (z. B. eine
    # IP-Adresse im Haus) werden ohne Zertifikatsprüfung getestet.
    TLS=()
    if [[ "$h" != "${HOSTS[0]}" ]]; then
        TLS=(-k)
    fi
    if is_discovery "https://$h/hosting/discovery" 10 "${TLS[@]}"; then
        echo "   Editor über https://$h erreichbar"
    else
        echo "   FEHLER: https://$h/hosting/discovery liefert den Editor nicht (von diesem Rechner aus)" >&2
        OK=0
    fi
    # Der Editor holt die Dateien über diese Adresse — 404 heißt: OpensourceERP hat geantwortet
    CODE="$(curl -s -m 10 "${TLS[@]}" -o /dev/null -w '%{http_code}' "https://$h/webhook/wopi.php/files/x" || true)"
    if [[ "$CODE" == "404" ]]; then
        echo "   Rückweg zu OpensourceERP über https://$h in Ordnung"
    else
        echo "   FEHLER: Rückweg https://$h/webhook/wopi.php antwortet mit '$CODE' statt 404." >&2
        echo "           Erreicht dieser Rechner sich selbst nicht unter $h, hilft ein Eintrag" >&2
        echo "           '127.0.0.1 $h' in /etc/hosts." >&2
        OK=0
    fi
done

# OpensourceERP merkt sich kurz, ob ein Editor antwortet — vergessen lassen,
# damit die Knöpfe sofort erscheinen und nicht erst nach einer Minute.
rm -f "$HERE"/../backend/data/.office-discovery-*.json

echo
if [[ $OK -eq 1 ]]; then
    echo "Fertig. Im Dateimanager (Kunde → Dokumente): Doppelklick auf ein Office-Dokument"
    echo "öffnet den Editor, unten stehen die Knöpfe für neue Dokumente. Bereits geöffnete"
    echo "Browser-Tabs einmal neu laden."
    echo
    echo "Der Editor nimmt Dateien nur von: ${HOSTS[*]}"
    echo "Wird OpensourceERP auch unter einer anderen Adresse aufgerufen (zweiter Name,"
    echo "IP-Adresse im Haus), das Skript mit allen Adressen erneut starten:"
    echo "    sudo $0 ${HOSTS[*]} <weitere adresse>"
else
    echo "Eingerichtet, aber mit Fehlern (siehe oben)." >&2
    exit 1
fi
