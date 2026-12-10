#!/usr/bin/env bash
# backend/tests/immo/devstack/security_check.sh
#
# Sicherheitsprüfung der PHP-Weiche der Erweiterung immo gegen den laufenden Entwicklungs-Server (devstack.sh start):
#   * Aufruf ohne Sitzung, mit ungültigem Cookie, bei deaktivierter Erweiterung
#   * fn nur aus der Erlaubnisliste (Funktions-/Aktionsnamen mit Sonderzeichen, fremde SQL-Funktionen)
#   * Mitarbeiter nur serverseitig aus der Sitzung (Fälschungsversuche in Nutzlast und Anfrage)
#   * Nutzlast: Nicht-Objekt, Nullzeichen, Übergröße, Batch-Grenzen, Alles-oder-nichts
#   * Fehlerform (IMMO_*-Code, kein SQL und keine Pfade in der Antwort)
#   * Upload: Pfad-Tricks, doppelte Endungen, MIME-Täuschung, ausführbare Typen, Übergröße, Server setzt Datei-Angaben,
#     Ablage mit Zufallsnamen, Dublette räumt auf
#   * Download: fremder Eigentümer, Pfad-Ausbruch, absolute Pfade, Verknüpfung nach außen, Prüfsumme, Kopfzeilen, ohne Sitzung
#   * Dateiablage nicht direkt abrufbar (Config, Daten)
# Legt dafür kurzzeitig Wegwerf-Daten in oserp_immo_dev / oserp_immo_auth an (Eigentümer, Dokumente, zwei Benutzer mit Zuordnung) und
# räumt sie am Ende wieder auf (auch bei Abbruch). Die echten Datenbanken werden nie angefasst (Namensschutz oserp_immo_).
#
# Aufruf: backend/tests/immo/devstack/security_check.sh      Ausgabe: am Ende "OK" oder die Liste der Fehler (Exit 1)
set -uo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
WORK="${DEVSTACK_WORK:-/tmp/claude-1000/s/401206789902/scratchpad/immo/work/devstack}"
API="http://127.0.0.1:${DEVSTACK_API_PORT:-8791}"
DEV_DB="oserp_immo_dev"
AUTH_DB="oserp_immo_auth"
PG=(-h localhost -U postgres -X -q -A -t)
SC="$WORK/security_check"
FAILS=()
N=0

[[ "$DEV_DB" =~ ^oserp_immo_[a-z0-9_]+$ && "$AUTH_DB" =~ ^oserp_immo_[a-z0-9_]+$ ]] || { echo "Namensschutz verletzt"; exit 2; }
mkdir -p "$SC"; chmod 700 "$SC"

pdev()  { psql "${PG[@]}" -v ON_ERROR_STOP=1 -d "$DEV_DB" "$@"; }
pauth() { psql "${PG[@]}" -v ON_ERROR_STOP=1 -d "$AUTH_DB" "$@"; }
jf()    { php "$HERE/json-tool.php" field "$1"; }        # Feld aus JSON auf stdin
fail()  { FAILS+=("$1"); echo "  FEHLER: $1"; }
check() { N=$((N + 1)); if [[ "$2" == "$3" ]]; then :; else fail "$1: erwartet '$3', erhalten '$2'"; fi; }
check_match() { N=$((N + 1)); if [[ "$2" =~ $3 ]]; then :; else fail "$1: '$2' passt nicht auf $3"; fi; }
check_nomatch() { N=$((N + 1)); if [[ "$2" =~ $3 ]]; then fail "$1: '${2:0:200}' enthält $3"; fi; }

curl_ok() { curl -s --max-time 60 "$@"; }
# call <cookie-datei> <fn> <payload-json>
call()  { curl_ok -b "$1" -H 'Content-Type: application/json' --data "$(php "$HERE/json-tool.php" call "$2" "${3:-{\}}")" "$API/api/immo/"; }
rawpost() { curl_ok -b "$1" -H 'Content-Type: application/json' --data "$2" "$API/api/immo/"; }
code()  { jf text <<<"$1"; }
ok()    { jf success <<<"$1"; }

login() {   # login <benutzer> <passwort> <cookie-datei>
    local cid; cid="$(pauth -c "SELECT id FROM auth.clients WHERE dbname = '$DEV_DB' LIMIT 1")"
    : > "$3"
    curl_ok -c "$3" -H 'Content-Type: application/json' --data "$(php "$HERE/json-tool.php" login "$1" "$2" "$cid")" "$API/api/" > /dev/null
}

# ---------------------------------------------------------------------------------------------------------------------------
# Aufbau
# ---------------------------------------------------------------------------------------------------------------------------
cleanup() {
    pdev -c "DELETE FROM user_scopes_immo WHERE employee_id IN (SELECT id FROM employee WHERE login IN ('immotest', 'immosc_a', 'immosc_b'))" > /dev/null 2>&1 || true
    pdev -c "UPDATE extensions_oserp SET active = true, mtime = now() WHERE extension = 'immo'" > /dev/null 2>&1 || true
    pdev -c "UPDATE documents_immo SET legal_hold = false WHERE title LIKE 'SC-%'" > /dev/null 2>&1 || true
    pdev -c "DELETE FROM document_links_immo WHERE document_id IN (SELECT id FROM documents_immo WHERE title LIKE 'SC-%')" > /dev/null 2>&1 || true
    pdev -c "DELETE FROM documents_immo WHERE title LIKE 'SC-%'" > /dev/null 2>&1 || true
    pdev -c "DELETE FROM owners_immo WHERE short_name LIKE 'SC-%'" > /dev/null 2>&1 || true
    pdev -c "DELETE FROM party_names_immo WHERE name LIKE 'SC-%'" > /dev/null 2>&1 || true
    pdev -c "DELETE FROM employee WHERE login IN ('immosc_a', 'immosc_b')" > /dev/null 2>&1 || true
    pauth -c "DELETE FROM auth.clients_users WHERE user_id IN (SELECT id FROM auth.\"user\" WHERE login IN ('immosc_a', 'immosc_b'))" > /dev/null 2>&1 || true
    pauth -c "DELETE FROM auth.\"user\" WHERE login IN ('immosc_a', 'immosc_b')" > /dev/null 2>&1 || true
    rm -rf "$SC/files" 2>/dev/null || true
}
trap cleanup EXIT
cleanup

curl_ok -o /dev/null "$API/api/" || { echo "PHP-Server nicht erreichbar: devstack.sh start"; exit 2; }
PASS_A="sc-A-Pass1"; PASS_B="sc-B-Pass1"
CID="$(pauth -c "SELECT id FROM auth.clients WHERE dbname = '$DEV_DB' LIMIT 1")"
for u in immosc_a immosc_b; do
    pw="$PASS_A"; [[ $u == immosc_b ]] && pw="$PASS_B"
    hash="$(env -u OSERP_SETTINGS_INI_FILE php "$HERE/devstack-db.php" hash "$u" "$pw")"
    pauth -c "INSERT INTO auth.\"user\" (login, password) VALUES ('$u', '$hash') ON CONFLICT (login) DO UPDATE SET password = EXCLUDED.password"
    pauth -c "INSERT INTO auth.clients_users (client_id, user_id) SELECT $CID, id FROM auth.\"user\" WHERE login = '$u' ON CONFLICT DO NOTHING"
    pdev -c "INSERT INTO employee (login, name) VALUES ('$u', 'SC $u') ON CONFLICT (login) DO NOTHING"
done
pdev <<'SQL'
DO $$
DECLARE pa int; pb int; oa int; ob int;
BEGIN
    INSERT INTO parties_immo (party_type_code) VALUES ('company') RETURNING id INTO pa;
    INSERT INTO parties_immo (party_type_code) VALUES ('company') RETURNING id INTO pb;
    INSERT INTO party_names_immo (party_id, name, valid_from) VALUES (pa, 'SC-Alpha', '2000-01-01'), (pb, 'SC-Beta', '2000-01-01');
    INSERT INTO owners_immo (party_id, short_name, valid_from) VALUES (pa, 'SC-Eigentümer A', '2000-01-01') RETURNING id INTO oa;
    INSERT INTO owners_immo (party_id, short_name, valid_from) VALUES (pb, 'SC-Eigentümer B', '2000-01-01') RETURNING id INTO ob;
    DELETE FROM user_scopes_immo WHERE employee_id IN (SELECT id FROM employee WHERE login IN ('immotest', 'immosc_a', 'immosc_b'));
    INSERT INTO user_scopes_immo (employee_id, role_code, valid_from) SELECT id, 'admin', '2000-01-01' FROM employee WHERE login = 'immotest';
    INSERT INTO user_scopes_immo (employee_id, role_code, owner_id, valid_from) SELECT id, 'clerk', oa, '2000-01-01' FROM employee WHERE login = 'immosc_a';
    INSERT INTO user_scopes_immo (employee_id, role_code, owner_id, valid_from) SELECT id, 'clerk', ob, '2000-01-01' FROM employee WHERE login = 'immosc_b';
END $$;
SQL
OWNER_A="$(pdev -c "SELECT id FROM owners_immo WHERE short_name = 'SC-Eigentümer A'")"
OWNER_B="$(pdev -c "SELECT id FROM owners_immo WHERE short_name = 'SC-Eigentümer B'")"
EMP_ADMIN="$(pdev -c "SELECT id FROM employee WHERE login = 'immotest'")"
EMP_A="$(pdev -c "SELECT id FROM employee WHERE login = 'immosc_a'")"
EMP_B="$(pdev -c "SELECT id FROM employee WHERE login = 'immosc_b'")"

JA="$SC/jar_admin"; JSA="$SC/jar_a"; JSB="$SC/jar_b"; JNO="$SC/jar_none"
login immotest immotest-Dev1 "$JA"; login immosc_a "$PASS_A" "$JSA"; login immosc_b "$PASS_B" "$JSB"; : > "$JNO"

# ---------------------------------------------------------------------------------------------------------------------------
echo "1. Sitzung, Erweiterung, Erlaubnisliste"
out="$(call "$JNO" getMyPermissions '{}')"
check "ohne Sitzung" "$(ok "$out")" "false"
check_nomatch "ohne Sitzung: kein Ergebnis" "$out" '"results"'
out="$(curl_ok -b "$SC/x" -H 'Cookie: oserp_session=abc123; PHPSESSID=zzz' -H 'Content-Type: application/json' --data "$(php "$HERE/json-tool.php" call getMyPermissions '{}')" "$API/api/immo/")"
check "gefälschter Cookie" "$(ok "$out")" "false"
out="$(call "$JSA" getMyPermissions '{}')"
check "angemeldet" "$(ok "$out")" "true"
for fn in "boot'; DROP TABLE x;--" "immo_api_boot\"" "immo_api_boot; select 1" "../immo_api_boot" "pg_sleep" "immo_api" "immo_raise" "immo_audit_event" "immo_gen_save" "immo_api_nicht_vorhanden" "IMMO_API_BOOT" "x" "" "a b" "immo_api_boot(jsonb)" "pg_catalog.pg_sleep"; do
    out="$(rawpost "$JSA" "$(php -r 'echo json_encode(["action"=>"immoCall","fn"=>$argv[1],"payload"=>new stdClass()]);' -- "$fn")")"
    check "fn '$fn' abgelehnt" "$(ok "$out")" "false"
    check_match "fn '$fn': IMMO_-Code" "$(code "$out")" '^IMMO_(FUNCTION_UNKNOWN|BAD_REQUEST)$'
done
out="$(rawpost "$JSA" '{"action":"immoCall","fn":["boot"],"payload":{}}')";            check "fn als Liste" "$(code "$out")" "IMMO_BAD_REQUEST"
out="$(rawpost "$JSA" '{"action":"immoCall","payload":{}}')";                            check "fn fehlt" "$(code "$out")" "IMMO_BAD_REQUEST"
out="$(rawpost "$JSA" '{"action":"system","fn":"boot"}')";                               check "fremde Aktion system" "$(code "$out")" "API_ACTION_NOT_ALLOWED"
out="$(rawpost "$JSA" '{"action":"phpinfo"}')";                                          check "eingebaute Funktion phpinfo" "$(code "$out")" "API_ACTION_NOT_ALLOWED"
# Erlaubnisliste in der Datenbank: deaktivierte Funktion ist nicht aufrufbar (auch nicht unter dem Funktionsnamen)
pdev -c "UPDATE api_functions_immo SET active = false WHERE function_name = 'immo_api_search'"
out="$(call "$JSA" search '{"text":"SC-"}')";            check "deaktivierte Funktion (Aktionsname)" "$(code "$out")" "IMMO_FUNCTION_UNKNOWN"
out="$(call "$JSA" immo_api_search '{"text":"SC-"}')";   check "deaktivierte Funktion (Funktionsname)" "$(code "$out")" "IMMO_FUNCTION_UNKNOWN"
pdev -c "UPDATE api_functions_immo SET active = true WHERE function_name = 'immo_api_search'"
# Erweiterung deaktiviert
pdev -c "UPDATE extensions_oserp SET active = false, mtime = now() WHERE extension = 'immo'"
out="$(call "$JSA" getMyPermissions '{}')";              check "Erweiterung aus (immoCall)" "$(code "$out")" "IMMO_EXTENSION_INACTIVE"
out="$(curl_ok -b "$JSA" -F action=immoDocumentUpload -F "file=@$HERE/json-tool.php;filename=x.txt" "$API/api/immo/")"
check "Erweiterung aus (Upload)" "$(code "$out")" "IMMO_EXTENSION_INACTIVE"
out="$(rawpost "$JSA" '{"action":"immoDocumentDownload","document_id":1}')"
check "Erweiterung aus (Download)" "$(code "$out")" "IMMO_EXTENSION_INACTIVE"
pdev -c "UPDATE extensions_oserp SET active = true, mtime = now() WHERE extension = 'immo'"

# ---------------------------------------------------------------------------------------------------------------------------
echo "2. Mitarbeiter nur aus der Sitzung"
out="$(call "$JSA" boot '{"with_entities":false}')"
check "boot: eigener Mitarbeiter" "$(jf payload.results.employee_id <<<"$out")" "$EMP_A"
for extra in "\"employee_id\":$EMP_ADMIN" "\"employee\":$EMP_ADMIN" "\"p_employee_id\":$EMP_ADMIN" "\"login\":\"immotest\"" "\"oserp.employee_id\":\"$EMP_ADMIN\"" "\"created_by\":$EMP_ADMIN"; do
    out="$(call "$JSA" boot "{\"with_entities\":false,$extra}")"
    check "Fälschung ($extra) in der Nutzlast" "$(jf payload.results.employee_id <<<"$out")" "$EMP_A"
done
out="$(rawpost "$JSA" "{\"action\":\"immoCall\",\"fn\":\"boot\",\"payload\":{\"with_entities\":false},\"employee_id\":$EMP_ADMIN,\"login\":\"immotest\",\"p_employee_id\":$EMP_ADMIN}")"
check "Fälschung auf Anfrageebene" "$(jf payload.results.employee_id <<<"$out")" "$EMP_A"
out="$(curl_ok -b "$JSA" "$API/api/immo/?action=immoCall&fn=boot&employee_id=$EMP_ADMIN")"
out2="$(curl_ok -b "$JSA" -H 'X-Employee-Id: 1' -H 'X-Forwarded-User: immotest' -H 'Content-Type: application/json' --data '{"action":"immoCall","fn":"boot","payload":{"with_entities":false}}' "$API/api/immo/")"
check "Kopfzeilen-Fälschung" "$(jf payload.results.employee_id <<<"$out2")" "$EMP_A"
out="$(call "$JSA" entitySave "{\"entity\":\"notes_immo\",\"values\":{\"entity_type\":\"owner\",\"entity_id\":$OWNER_A,\"body\":\"SC-Notiz\",\"created_by\":$EMP_ADMIN,\"author_id\":$EMP_ADMIN}}")"
check "Anlegen mit gefälschtem created_by" "$(code "$out")" "IMMO_READONLY"
out="$(call "$JSA" entitySave "{\"entity\":\"notes_immo\",\"values\":{\"entity_type\":\"owner\",\"entity_id\":$OWNER_A,\"body\":\"SC-Notiz\"}}")"
check "Anlegen eigener Notiz" "$(ok "$out")" "true"
check "Notiz: created_by ist der Sitzungsbenutzer" "$(pdev -c "SELECT created_by FROM notes_immo WHERE body = 'SC-Notiz' ORDER BY id DESC LIMIT 1")" "$EMP_A"
check "Protokoll nennt den Sitzungsbenutzer" "$(pdev -c "SELECT employee_id FROM audit_logs_immo WHERE table_name = 'notes_immo' ORDER BY id DESC LIMIT 1")" "$EMP_A"
pdev -c "DELETE FROM notes_immo WHERE body = 'SC-Notiz'"

# ---------------------------------------------------------------------------------------------------------------------------
echo "3. Nutzlast, Batch, Fehlerform"
out="$(rawpost "$JSA" '{"action":"immoCall","fn":"boot","payload":[1,2]}')";           check "Nutzlast als Liste" "$(code "$out")" "IMMO_BAD_REQUEST"
out="$(rawpost "$JSA" '{"action":"immoCall","fn":"boot","payload":"text"}')";          check "Nutzlast als Text" "$(code "$out")" "IMMO_BAD_REQUEST"
out="$(rawpost "$JSA" '{"action":"immoCall","fn":"boot","payload":123}')";             check "Nutzlast als Zahl" "$(code "$out")" "IMMO_BAD_REQUEST"
out="$(rawpost "$JSA" '{"action":"immoCall","fn":"entityList","payload":{"entity":"buildings_immo","search":"a\u0000b"}}')"
check "Nullzeichen in der Nutzlast" "$(code "$out")" "IMMO_BAD_REQUEST"
out="$(rawpost "$JSA" '{"action":"immoCall","fn":"entityList","payload":{"entity":"buildings_immo","search":"a\\u0000b"}}')"
check "maskierter Backslash vor u0000 ist erlaubt" "$(ok "$out")" "true"
big="$(php -r 'echo json_encode(["action"=>"immoCall","fn"=>"entityList","payload"=>["entity"=>"buildings_immo","search"=>str_repeat("x", 5000000)]]);')"
printf '%s' "$big" > "$SC/big.json"
out="$(curl_ok -b "$JSA" -H 'Content-Type: application/json' --data-binary @"$SC/big.json" "$API/api/immo/")";                                                          check "Nutzlast über 4 MB" "$(code "$out")" "IMMO_BAD_REQUEST"
out="$(call "$JSA" entityGet '{"entity":"buildings_immo","id":"x"}')"
check "Fehlerform: IMMO-Code" "$(code "$out")" "IMMO_PARAM"
check_nomatch "Fehlerform: kein SQL und kein Pfad" "$out" '(SELECT |FROM |SQLSTATE|PDOException|/home/|\.php|Stack trace)'
out="$(call "$JSA" entitySave '{"entity":"units_immo","values":{"name":"","building_id":"abc"}}')"
check "Feldfehler" "$(code "$out")" "IMMO_PARAM"
check_nomatch "Feldfehler: keine Rohmeldung" "$out" '(invalid input syntax|SQLSTATE|constraint)'
out="$(rawpost "$JSA" '{"action":"immoBatch","calls":[]}')";                             check "Batch leer" "$(code "$out")" "IMMO_BAD_REQUEST"
out="$(rawpost "$JSA" "$(php -r 'echo json_encode(["action"=>"immoBatch","calls"=>array_fill(0, 51, ["fn"=>"boot","payload"=>new stdClass()])]);')")"
check "Batch über 50 Aufrufe" "$(code "$out")" "IMMO_BAD_REQUEST"
out="$(rawpost "$JSA" '{"action":"immoBatch","calls":[{"fn":"getMyPermissions","payload":{}},{"fn":"pg_sleep","payload":{}}]}')"
check "Batch mit unbekannter Funktion scheitert ganz" "$(code "$out")" "IMMO_FUNCTION_UNKNOWN"
out="$(rawpost "$JSA" '{"action":"immoBatch","calls":[{"fn":"getMyPermissions","payload":{}},{"fn":"entityGet","payload":{"entity":"owners_immo","id":'"$OWNER_B"'}}]}')"
check "Batch: fremder Datensatz scheitert ganz (Alles oder nichts)" "$(code "$out")" "IMMO_NOT_FOUND"
out="$(rawpost "$JSA" '{"action":"immoBatch","calls":[{"fn":"boot","payload":{"with_entities":false,"employee_id":1}},{"fn":"getMyPermissions","payload":{}}]}')"
check "Batch: Mitarbeiter aus der Sitzung" "$(jf payload.results.0.employee_id <<<"$out")" "$EMP_A"
out="$(rawpost "$JSA" '{"action":"immoBatch","calls":"x"}')";                           check "Batch: calls kein Array" "$(code "$out")" "IMMO_BAD_REQUEST"
out="$(rawpost "$JSA" '{"action":"immoBatch","calls":[{"fn":"boot","payload":[1]}]}')"; check "Batch: Nutzlast kein Objekt" "$(code "$out")" "IMMO_BAD_REQUEST"

# ---------------------------------------------------------------------------------------------------------------------------
echo "4. Upload"
mkdir -p "$SC/files"
printf '%%PDF-1.4\n1 0 obj<<>>endobj\ntrailer<<>>\n%%%%EOF\n' > "$SC/files/ok.pdf"
upload() {   # upload <cookie> <datei> <anzeigename> <payload-json> [weitere curl-Argumente]
    local jar="$1" file="$2" name="$3" pl="$4"; shift 4
    curl_ok -b "$jar" -F action=immoDocumentUpload -F "file=@$file;filename=$name" -F "payload=$pl" "$@" "$API/api/immo/"
}
docdir="$(pdev -c "SELECT current_database()")"
DOCROOT="$(cd "$HERE/../../../data" && pwd)/$docdir/immo"
files_before="$(find "$DOCROOT" -type f 2>/dev/null | wc -l)"
out="$(upload "$JA" "$SC/files/ok.pdf" "SC-Vertrag A.pdf" "{\"title\":\"SC-Vertrag A\",\"owner_id\":$OWNER_A}")"
check "Upload PDF (Eigentümer A)" "$(ok "$out")" "true"
DOC_A="$(jf payload.results.document_id <<<"$out")"
sed 's/obj<<>>/obj<<\/B>>/' "$SC/files/ok.pdf" > "$SC/files/ok2.pdf"
out="$(upload "$JA" "$SC/files/ok2.pdf" "SC-Vertrag B.pdf" "{\"title\":\"SC-Vertrag B\",\"owner_id\":$OWNER_B}")"
check "Upload PDF (Eigentümer B)" "$(ok "$out")" "true"
DOC_B="$(jf payload.results.document_id <<<"$out")"
n="$(find "$DOCROOT" -type f | wc -l)"; check "zwei Dateien abgelegt" "$((n - files_before))" "2"
pathA="$(pdev -c "SELECT stored_path FROM documents_immo WHERE id = $DOC_A")"
check_match "Ablage mit Zufallsnamen unter immo/documents/JJJJ/MM" "$pathA" '^immo/documents/[0-9]{4}/[0-9]{2}/[0-9a-f]{32}\.pdf$'
check "Anzeigename ohne Pfad" "$(pdev -c "SELECT original_name FROM documents_immo WHERE id = $DOC_A")" "SC-Vertrag A.pdf"
# Dublette: Datei wird nicht doppelt abgelegt
out="$(upload "$JA" "$SC/files/ok.pdf" "SC-Vertrag A zweimal.pdf" "{\"title\":\"SC-Vertrag A2\",\"owner_id\":$OWNER_A}")"
check "Dublette erkannt" "$(jf payload.results.duplicate <<<"$out")" "true"
n="$(find "$DOCROOT" -type f | wc -l)"; check "Dublette räumt die Datei auf" "$((n - files_before))" "2"
# Aufrufer kann Datei-Angaben nicht vorgeben
cp "$SC/files/ok.pdf" "$SC/files/ok3.pdf"; printf '%% eigener Inhalt\n' >> "$SC/files/ok3.pdf"
out="$(upload "$JA" "$SC/files/ok3.pdf" "SC-Vorgabe.pdf" "{\"title\":\"SC-Vorgabe\",\"owner_id\":$OWNER_A,\"stored_path\":\"../../config/settings.ini\",\"file_hash\":\"$(printf 'a%.0s' {1..64})\",\"file_size\":1,\"mime_type\":\"text/html\",\"original_name\":\"../../evil.php\",\"storage_path\":\"/etc/passwd\",\"sha256\":\"x\",\"file_name\":\"evil.php\"}" -F stored_path=/etc/passwd -F file_hash=beef -F mime_type=text/html)"
check "Upload mit Vorgaben" "$(ok "$out")" "true"
DOC_V="$(jf payload.results.document_id <<<"$out")"
check_match "Pfad vom Server" "$(pdev -c "SELECT stored_path FROM documents_immo WHERE id = $DOC_V")" '^immo/documents/[0-9]{4}/[0-9]{2}/[0-9a-f]{32}\.pdf$'
check "Hash vom Server" "$(pdev -c "SELECT file_hash FROM documents_immo WHERE id = $DOC_V")" "$(sha256sum "$SC/files/ok3.pdf" | cut -d' ' -f1)"
check "Größe vom Server" "$(pdev -c "SELECT file_size FROM documents_immo WHERE id = $DOC_V")" "$(stat -c %s "$SC/files/ok3.pdf")"
check "MIME-Typ vom Server" "$(pdev -c "SELECT mime_type FROM documents_immo WHERE id = $DOC_V")" "application/pdf"
check "Name ohne Pfad" "$(pdev -c "SELECT original_name FROM documents_immo WHERE id = $DOC_V")" "SC-Vorgabe.pdf"
# Namenstricks
for name in "evil.php" "evil.php.pdf" "evil.PHP" "evil.pHp.txt" "a b.exe" ".htaccess" "x.phtml" "x.phar" "x.sh" "x.html" "x.svg" "x.js" "x.pdf.php" "evil.php " "evil.php." "x.cgi" "x.pl"; do
    out="$(upload "$JA" "$SC/files/ok.pdf" "$name" '{"title":"SC-Name"}')"
    check_match "Name '$name' abgelehnt" "$(code "$out")" '^IMMO_FILE_TYPE_FORBIDDEN$'
done
printf 'a' > "$SC/files/n.txt"
out="$(upload "$JA" "$SC/files/n.txt" $'evil.php\x00.pdf' '{"title":"SC-Null"}')"; check_match "Nullbyte im Namen" "$(code "$out")" '^(IMMO_FILE_TYPE_FORBIDDEN|IMMO_BAD_REQUEST|IMMO_UPLOAD_FAILED|)$'
# MIME-Täuschung: Inhalt entscheidet, nicht Name und Content-Type des Browsers
printf '<?php system($_GET["c"]); ?>\n' > "$SC/files/code.pdf"
out="$(upload "$JA" "$SC/files/code.pdf" "rechnung.pdf" '{"title":"SC-Mime"}' -F 'file=@'"$SC"'/files/code.pdf;filename=rechnung.pdf;type=application/pdf')"
check "PHP-Code als .pdf" "$(code "$out")" "IMMO_FILE_TYPE_FORBIDDEN"
printf '<html><script>alert(1)</script></html>\n' > "$SC/files/page.pdf"
out="$(upload "$JA" "$SC/files/page.pdf" "scan.pdf" '{"title":"SC-Html"}')";      check "HTML als .pdf" "$(code "$out")" "IMMO_FILE_TYPE_FORBIDDEN"
printf '<svg xmlns="http://www.w3.org/2000/svg" onload="alert(1)"/>\n' > "$SC/files/img.png"
out="$(upload "$JA" "$SC/files/img.png" "bild.png" '{"title":"SC-Svg"}')";        check "SVG als .png" "$(code "$out")" "IMMO_FILE_TYPE_FORBIDDEN"
printf '#!/bin/sh\necho hallo\n' > "$SC/files/skript.txt"
out="$(upload "$JA" "$SC/files/skript.txt" "notiz.txt" '{"title":"SC-Shell"}')";   check "Shell-Skript als .txt" "$(code "$out")" "IMMO_FILE_TYPE_FORBIDDEN"
printf 'MZ\x90\x00\x03\x00\x00\x00\x04\x00\x00\x00\xff\xff\x00\x00' > "$SC/files/prog.pdf"; head -c 400 /dev/zero >> "$SC/files/prog.pdf"
out="$(upload "$JA" "$SC/files/prog.pdf" "datei.pdf" '{"title":"SC-Exe"}')";       check "Windows-Programm als .pdf" "$(code "$out")" "IMMO_FILE_TYPE_FORBIDDEN"
# leer, fehlt, mehrere
: > "$SC/files/leer.pdf"
out="$(upload "$JA" "$SC/files/leer.pdf" "leer.pdf" '{"title":"SC-Leer"}')";       check "leere Datei" "$(code "$out")" "IMMO_FILE_EMPTY"
out="$(curl_ok -b "$JA" -F action=immoDocumentUpload -F 'payload={"title":"SC-Ohne"}' "$API/api/immo/")"; check "ohne Datei" "$(code "$out")" "IMMO_BAD_REQUEST"
out="$(curl_ok -b "$JA" -F action=immoDocumentUpload -F "file[]=@$SC/files/ok.pdf" -F "file[]=@$SC/files/ok2.pdf" "$API/api/immo/")"; check "mehrere Dateien" "$(code "$out")" "IMMO_BAD_REQUEST"
out="$(upload "$JA" "$SC/files/ok.pdf" "x.pdf" '[1,2]')";                          check "payload als Liste" "$(code "$out")" "IMMO_BAD_REQUEST"
# Übergröße (Einstellung document_max_upload_mb, Vorgabe 25 MB)
head -c 27000000 /dev/zero | tr '\0' 'A' > "$SC/files/gross.txt"
out="$(upload "$JA" "$SC/files/gross.txt" "gross.txt" '{"title":"SC-Gross"}')";    check "Übergröße" "$(code "$out")" "IMMO_FILE_TOO_LARGE"
rm -f "$SC/files/gross.txt"
# Berechtigung: Benutzer A darf keine Dokumente in den Bereich von B hochladen und keine fremden Eigentümer als Verknüpfung setzen
out="$(upload "$JSA" "$SC/files/ok3.pdf" "SC-Fremd.pdf" "{\"title\":\"SC-Fremd\",\"owner_id\":$OWNER_B}")"
check "Upload in fremden Eigentümer" "$(code "$out")" "IMMO_FORBIDDEN"
out="$(upload "$JSA" "$SC/files/ok3.pdf" "SC-Fremd.pdf" "{\"title\":\"SC-Fremd2\",\"owner_id\":$OWNER_A,\"main_entity_type\":\"owner\",\"main_entity_id\":$OWNER_B}")"
check_match "Upload mit fremdem Hauptbezug" "$(code "$out")" '^IMMO_(FORBIDDEN|NOT_FOUND)$'
n="$(find "$DOCROOT" -type f | wc -l)"; check "abgelehnte Uploads hinterlassen keine Dateien" "$((n - files_before))" "3"
check "kein Dokument SC-Fremd in der Datenbank" "$(pdev -c "SELECT count(*) FROM documents_immo WHERE title LIKE 'SC-Fremd%'")" "0"
# Ablage nicht ausführbar und nicht öffentlich lesbar
mode="$(stat -c %a "$DOCROOT/$(dirname "${pathA#immo/}")/$(basename "$pathA")")"
check_match "Dateirechte ohne Ausführung und ohne Welt" "$mode" '^[0-7][0-7]0$'
check_nomatch "Dateirechte ohne Ausführungsbit" "$mode" '[1357]'

# ---------------------------------------------------------------------------------------------------------------------------
echo "5. Download"
dl() { curl_ok -b "$1" -D "$SC/hdr" -o "$SC/body" -H 'Content-Type: application/json' --data "$2" "$API/api/immo/"; }
dl "$JA" "{\"action\":\"immoDocumentDownload\",\"document_id\":$DOC_A}"
check "Download Eigentümer A durch Administrator" "$(head -c 5 "$SC/body")" "%PDF-"
check_match "Kopfzeile nosniff" "$(tr -d '\r' < "$SC/hdr" | grep -i '^x-content-type-options' )" 'nosniff'
check_match "Kopfzeile Content-Security-Policy sandbox" "$(tr -d '\r' < "$SC/hdr" | grep -i '^content-security-policy')" "sandbox"
check_match "Kopfzeile no-store" "$(tr -d '\r' < "$SC/hdr" | grep -i '^cache-control')" 'no-store'
check_match "Kopfzeile Content-Disposition attachment" "$(tr -d '\r' < "$SC/hdr" | grep -i '^content-disposition')" 'attachment'
dl "$JA" "{\"action\":\"immoDocumentDownload\",\"document_id\":$DOC_A,\"disposition\":\"inline\"}"
check_match "PDF darf inline" "$(tr -d '\r' < "$SC/hdr" | grep -i '^content-disposition')" 'inline'
dl "$JSA" "{\"action\":\"immoDocumentDownload\",\"document_id\":$DOC_A}"; check "Benutzer A lädt sein Dokument" "$(head -c 5 "$SC/body")" "%PDF-"
out="$(rawpost "$JSA" "{\"action\":\"immoDocumentDownload\",\"document_id\":$DOC_B}")";    check "Benutzer A lädt Dokument von B" "$(code "$out")" "IMMO_NOT_FOUND"
out="$(rawpost "$JSB" "{\"action\":\"immoDocumentDownload\",\"document_id\":$DOC_A,\"disposition\":\"inline\"}")"; check "Benutzer B lädt Dokument von A" "$(code "$out")" "IMMO_NOT_FOUND"
out="$(rawpost "$JNO" "{\"action\":\"immoDocumentDownload\",\"document_id\":$DOC_A}")";    check "Download ohne Sitzung" "$(ok "$out")" "false"
check_nomatch "Download ohne Sitzung: kein Dateiinhalt" "$out" '%PDF'
for id in 0 -1 abc "1;2" "1 OR 1=1" "1.5" "" "[1]" "99999999999999999999"; do
    out="$(rawpost "$JSA" "$(php -r 'echo json_encode(["action"=>"immoDocumentDownload","document_id"=>$argv[1]]);' -- "$id")")"
    check_match "document_id '$id' abgelehnt" "$(code "$out")" '^IMMO_(BAD_REQUEST|NOT_FOUND)$'
done
out="$(rawpost "$JSA" "{\"action\":\"immoDocumentDownload\",\"document_id\":$DOC_A,\"stored_path\":\"../../config/settings.ini\",\"path\":\"/etc/passwd\"}")"
check "Pfadangabe des Aufrufers wird ignoriert" "$(head -c 5 <<<"$out")" "%PDF-"
# Pfad-Ausbruch über manipulierte Datenbankzeile (Verteidigung in der Tiefe)
pdev -c "UPDATE documents_immo SET legal_hold = false WHERE id = $DOC_V"
OLDP="$(pdev -c "SELECT stored_path FROM documents_immo WHERE id = $DOC_V")"
tamper() { pdev -c "ALTER TABLE documents_immo DISABLE TRIGGER USER" > /dev/null; pdev -c "UPDATE documents_immo SET stored_path = '$1' WHERE id = $DOC_V" > /dev/null; pdev -c "ALTER TABLE documents_immo ENABLE TRIGGER USER" > /dev/null; }
for bad in "../../config/settings.ini" "immo/../../config/settings.ini" "/etc/passwd" "immo/documents/../../../config/settings.ini" "config/settings.ini" "immo/documents/2026/12/nichtvorhanden.pdf" "immo" "immo/documents" "immo/documents/%2e%2e/x" ""; do
    tamper "$bad"
    out="$(rawpost "$JA" "{\"action\":\"immoDocumentDownload\",\"document_id\":$DOC_V}")"
    check_match "Pfad '$bad' wird nicht ausgeliefert" "$(code "$out")" '^IMMO_(FILE_MISSING|NOT_FOUND)$'
done
ln -sfn /etc "$DOCROOT/documents/sc-link"
tamper "immo/documents/sc-link/passwd"
out="$(rawpost "$JA" "{\"action\":\"immoDocumentDownload\",\"document_id\":$DOC_V}")"; check_match "Verknüpfung nach außen" "$(code "$out")" '^IMMO_FILE_MISSING$'
rm -f "$DOCROOT/documents/sc-link"
tamper "$OLDP"
# Prüfsumme
pdev -c "ALTER TABLE documents_immo DISABLE TRIGGER USER" > /dev/null; pdev -c "UPDATE documents_immo SET file_hash = '$(printf 'b%.0s' {1..64})' WHERE id = $DOC_V" > /dev/null; pdev -c "ALTER TABLE documents_immo ENABLE TRIGGER USER" > /dev/null
out="$(rawpost "$JA" "{\"action\":\"immoDocumentDownload\",\"document_id\":$DOC_V}")"; check "falsche Prüfsumme" "$(code "$out")" "IMMO_FILE_CORRUPT"
# MIME aus der Datenbank: ausführbarer Typ wird nie ausgeliefert
pdev -c "ALTER TABLE documents_immo DISABLE TRIGGER USER" > /dev/null; pdev -c "UPDATE documents_immo SET file_hash = '$(sha256sum "$SC/files/ok3.pdf" | cut -d' ' -f1)', mime_type = 'text/html' WHERE id = $DOC_V" > /dev/null; pdev -c "ALTER TABLE documents_immo ENABLE TRIGGER USER" > /dev/null
dl "$JA" "{\"action\":\"immoDocumentDownload\",\"document_id\":$DOC_V,\"disposition\":\"inline\"}"
check_match "text/html wird als octet-stream ausgeliefert" "$(tr -d '\r' < "$SC/hdr" | grep -i '^content-type')" 'application/octet-stream'
check_match "text/html nie inline" "$(tr -d '\r' < "$SC/hdr" | grep -i '^content-disposition')" 'attachment'
# Zugriffsprotokoll
check_match "Zugriffe protokolliert" "$(pdev -c "SELECT count(*) FROM document_access_logs_immo WHERE document_id = $DOC_A AND action_code IN ('download', 'view')")" '^[1-9]'

# ---------------------------------------------------------------------------------------------------------------------------
echo "6. Dateiablage nicht direkt abrufbar"
for u in "/data/$docdir/$pathA" "/data/$docdir/immo/documents/" "/config/settings.ini" "/config/immo-dev.ini" "/upstall/immo/company_schema.sql" "/tests/immo/devstack/devstack.sh" "/api/../config/settings.ini" "/api/immo/../../config/settings.ini" "/%2e%2e/config/settings.ini" "/api/immo/documents.php" "/composer.json" "/.git/config"; do
    c="$(curl -s -o "$SC/body" -w '%{http_code}' --path-as-is "$API$u")"
    if [[ "$c" == "200" && "$u" != "/api/immo/documents.php" ]]; then fail "direkt abrufbar: $u (HTTP $c)"; fi
    N=$((N + 1))
done
out="$(curl -s --path-as-is "$API/api/immo/documents.php")"
check_nomatch "documents.php liefert keinen Quelltext" "$out" '(<\?php|class ImmoFiles)'
for u in "/data/$docdir/$pathA" "/config/settings.ini"; do
    check "HTTP-Status für $u" "$(curl -s -o /dev/null -w '%{http_code}' --path-as-is "$API$u")" "404"
done

# ---------------------------------------------------------------------------------------------------------------------------
echo "7. Weitere Aktionen (KI, E-Rechnung, Druck, Versand): Sitzung, aktive Erweiterung, Eigentümer-Grenze (w3)"
NEWACT=(immoAiRun immoEinvoiceRead immoPrintLetter immoPrint immoPrintPreview immoPrintCheck immoDispatchRun immoDispatchProcessQueue)
for act in "${NEWACT[@]}"; do
    out="$(rawpost "$JNO" "{\"action\":\"$act\",\"job_id\":1,\"document_id\":$DOC_A,\"communication_id\":1,\"sample\":\"brief\",\"kind\":\"letter\",\"id\":1,\"limit\":1}")"
    check "ohne Sitzung: $act" "$(ok "$out")" "false"
    check_nomatch "ohne Sitzung: $act liefert nichts" "$out" '("results"|%PDF|pdf_base64)'
    out="$(rawpost "$JSA" "{\"action\":\"$act\",\"job_id\":1,\"document_id\":$DOC_A,\"communication_id\":1,\"sample\":\"brief\",\"kind\":\"letter\",\"id\":1,\"limit\":1}")"
    : "$out"
done
pdev -c "UPDATE extensions_oserp SET active = false, mtime = now() WHERE extension = 'immo'"
for act in "${NEWACT[@]}"; do
    out="$(rawpost "$JSA" "{\"action\":\"$act\",\"job_id\":1,\"document_id\":$DOC_A,\"communication_id\":1,\"sample\":\"brief\",\"kind\":\"letter\",\"id\":1,\"limit\":1}")"
    check "Erweiterung aus: $act" "$(code "$out")" "IMMO_EXTENSION_INACTIVE"
done
pdev -c "UPDATE extensions_oserp SET active = true, mtime = now() WHERE extension = 'immo'"
# fremder Eigentümer: Benutzer A darf an Daten von B nichts anstoßen
out="$(rawpost "$JSA" "{\"action\":\"immoEinvoiceRead\",\"document_id\":$DOC_B}")"
check "E-Rechnung lesen: Dokument von B durch A" "$(code "$out")" "IMMO_NOT_FOUND"
out="$(rawpost "$JSA" '{"action":"immoEinvoiceRead","document_id":"1; select 1","stored_path":"/etc/passwd"}')"
check "E-Rechnung lesen: ungültige Nummer" "$(code "$out")" "IMMO_BAD_REQUEST"
JOB_ANY="$(pdev -c "SELECT id FROM ai_jobs_immo ORDER BY id LIMIT 1")"
if [[ -n "$JOB_ANY" ]]; then
    out="$(rawpost "$JSA" "{\"action\":\"immoAiRun\",\"job_id\":$JOB_ANY}")"
    check_match "KI-Lauf: Auftrag eines fremden Eigentümers" "$(code "$out")" '^IMMO_(FORBIDDEN|NOT_FOUND)$'
fi
COMM_ANY="$(pdev -c "SELECT id FROM communications_immo ORDER BY id LIMIT 1")"
out="$(rawpost "$JSA" "{\"action\":\"immoPrintLetter\",\"communication_id\":$COMM_ANY,\"store\":true}")"
check_match "Druck: Schreiben eines fremden Eigentümers (Ablage)" "$(code "$out")" '^IMMO_(FORBIDDEN|NOT_FOUND)$'
check_nomatch "Druck: kein PDF für fremdes Schreiben" "$out" 'pdf_base64'
out="$(rawpost "$JSA" "{\"action\":\"immoPrint\",\"kind\":\"letter\",\"id\":$COMM_ANY,\"store\":false}")"
check_match "Druck (Vorschau): Schreiben eines fremden Eigentümers" "$(code "$out")" '^IMMO_(FORBIDDEN|NOT_FOUND)$'
check_nomatch "Druck (Vorschau): kein PDF für fremdes Schreiben" "$out" 'pdf_base64'
out="$(rawpost "$JSA" '{"action":"immoPrintPreview","sample":"../../etc/passwd"}')"
check_nomatch "Druck-Beispiel mit Pfad: kein PDF" "$out" 'pdf_base64'
out="$(rawpost "$JSA" '{"action":"immoPrint","kind":"settlement","id":"1 OR 1=1"}')"
check_nomatch "Druck: SQL in id: kein PDF und keine Rohmeldung" "$out" '(pdf_base64|SQLSTATE|syntax)'
# Mieterblatt-Druck läuft über die Aktion getSettlementSheet im Namen des Mitarbeiters: fremder Geltungsbereich ergibt kein PDF
ST_ANY="$(pdev -c "SELECT t.id FROM settlement_tenants_immo t JOIN settlements_immo s ON s.id = t.settlement_id WHERE s.owner_id NOT IN ($OWNER_A, $OWNER_B) ORDER BY t.id LIMIT 1")"
if [[ -n "$ST_ANY" ]]; then
    out="$(rawpost "$JSA" "{\"action\":\"immoPrintPreview\",\"settlement_tenant_id\":$ST_ANY,\"as\":\"json\"}")"
    check_match "Mieterblatt-Vorschau: fremder Eigentümer (A)" "$(code "$out")" '^IMMO_(FORBIDDEN|NOT_FOUND)$'
    check_nomatch "Mieterblatt-Vorschau: kein PDF für fremden Eigentümer (A)" "$out" 'pdf_base64'
    out="$(rawpost "$JSB" "{\"action\":\"immoPrint\",\"kind\":\"settlement\",\"id\":$ST_ANY,\"store\":false}")"
    check_nomatch "Mieterblatt-Druck: kein PDF für fremden Eigentümer (B)" "$out" 'pdf_base64'
    out="$(rawpost "$JSB" "{\"action\":\"immoPrint\",\"kind\":\"settlement\",\"id\":$ST_ANY,\"store\":true}")"
    check_nomatch "Mieterblatt-Druck (Ablegen): kein Dokument für fremden Eigentümer (B)" "$out" '"document_id"'
    out="$(rawpost "$JA" "{\"action\":\"immoPrintPreview\",\"settlement_tenant_id\":$ST_ANY,\"as\":\"json\"}")"
    check_match "Mieterblatt-Vorschau: Administrator bekommt das PDF" "$out" 'pdf_base64'
fi
# Fehlerantworten verraten keine Pfade, keinen Schlüssel
for act in immoPrintCheck immoDispatchRun; do
    out="$(rawpost "$JA" "{\"action\":\"$act\",\"limit\":1}")"
    check_nomatch "$act: keine Zugangsdaten in der Antwort" "$out" '(sk-ant|anthropic_api_key|x-api-key|dbpasswd|password)'
done
# Auf oberster Ebene darf nur die bekannte Liste von Aktionsfunktionen stehen (jede Funktion dort wäre über api.call.php aufrufbar)
FUNCS="$(grep -hE '^function [A-Za-z_0-9]+' "$HERE"/../../../api/immo/*.php "$HERE"/../../../api/immo/lib/*.php | sed -E 's/^function ([A-Za-z_0-9]+).*/\1/' | sort | tr '\n' ' ')"
check "Aktionsfunktionen in backend/api/immo (keine unbeabsichtigte neue)" "$FUNCS" "immoAiRun immoBatch immoCall immoDispatchProcessQueue immoDispatchRun immoDocumentDownload immoDocumentUpload immoEinvoiceRead immoPrint immoPrintCheck immoPrintLetter immoPrintPreview "
# Hilfsdatei mit Quelltext nicht abrufbar
for f in einvoice_guard.php lib/latex.php worker.php; do
    out="$(curl -s --path-as-is "$API/api/immo/$f")"
    check_nomatch "$f liefert keinen Quelltext" "$out" '(<\?php|class Immo)'
done

# ---------------------------------------------------------------------------------------------------------------------------
echo
if [[ ${#FAILS[@]} -eq 0 ]]; then
    echo "OK ($N Prüfungen)"
    exit 0
fi
echo "${#FAILS[@]} von $N Prüfungen fehlgeschlagen:"
printf ' - %s\n' "${FAILS[@]}"
exit 1
