<?php
// backend/api/immo/immo.php

/**
 * API der Erweiterung "Immoabrechnung"
 *
 * PHP ist hier nur die Weiche: die gesamte Fachlogik (Rechte, Geltungsbereiche, Rechenwerk, Protokoll)
 * steckt in SQL-Funktionen, erreichbar ausschliesslich über immo_api(). Welche Funktionen aufrufbar sind,
 * entscheidet die Erlaubnisliste api_functions_immo in der Datenbank — nicht diese Datei.
 *
 * Der handelnde Mitarbeiter wird serverseitig aus der Sitzung ermittelt (Login -> employee.id), nie aus dem Request.
 *
 * Antworten
 *   Erfolg:  {"success":true,"payload":{"results":{...}}}                  (results = Antwort der SQL-Funktion ohne "ok")
 *   Fehler:  {"success":false,"text":"IMMO_<CODE>","payload":{"message":"…","params":{…}}}
 *            text = Fehlercode (im Frontend über vue-i18n übersetzen), message = deutscher Standardtext,
 *            params = Einzelheiten der Datenbank (z. B. {"fields":{"rent":"IMMO_REQUIRED"}} für Feldfehler)
 * Fehlercodes der Weiche selbst: IMMO_EXTENSION_INACTIVE, IMMO_NO_SESSION, IMMO_BAD_REQUEST, IMMO_SCHEMA_MISSING,
 * IMMO_NOT_IMPLEMENTED, IMMO_INTERNAL; alle übrigen IMMO_* kommen aus der Datenbank (immo_raise).
 */
class ImmoApi {

    /** Höchstzahl der Aufrufe in einem immoBatch */
    const BATCH_MAX = 50;

    /** Höchstgrösse einer Nutzlast in Bytes (grössere Daten gehören in den Upload) */
    const PAYLOAD_MAX_BYTES = 4194304;

    /**
     * Firmen-Datenbank; die Erweiterung muss aktiv sein
     *
     * @return ApiDatabase
     * @throws ImmoApiFailure wenn die Erweiterung nicht aktiviert ist
     */
    public static function db() {
        $db = DbhCompany::begin();
        if (!isExtensionActive($db, 'immo')) {
            throw new ImmoApiFailure('IMMO_EXTENSION_INACTIVE', 'Die Erweiterung Immoabrechnung ist für diese Firma nicht aktiviert');
        }
        return $db;
    }

    /**
     * Login des angemeldeten Benutzers aus der Sitzung (der Gate hat sie bereits geprüft)
     *
     * @return string
     * @throws ImmoApiFailure ohne Anmeldung
     */
    public static function login(): string {
        $login = (string)DbhAuth::begin()->getLogin();
        if ($login === '') {
            throw new ImmoApiFailure('IMMO_NO_SESSION', 'Keine gültige Anmeldung');
        }
        return $login;
    }

    /**
     * Liest ein Nutzlast-Objekt unverfälscht aus dem Roh-Request
     *
     * api.call.php dekodiert mit assoc=true; dabei werden leere Objekte {} zu leeren Listen []. Die
     * Fachfunktionen unterscheiden aber beides (jsonb). Deshalb wird der Roh-Body hier erneut gelesen;
     * nur wenn das nicht geht (Formular-Request), dient der bereits dekodierte Wert.
     *
     * @param array  $data Dekodierte Request-Daten
     * @param string $key  'payload' oder 'calls'
     * @return mixed Dekodierter Wert (Objekte als stdClass), null wenn nicht vorhanden
     */
    public static function rawValue(array $data, string $key) {
        $raw = file_get_contents('php://input');
        if (is_string($raw) && $raw !== '' && $raw[0] === '{') {
            $obj = json_decode($raw);
            if ($obj instanceof stdClass && property_exists($obj, $key)) {
                return $obj->$key;
            }
        }
        $v = $data[$key] ?? null;
        if (is_string($v) && $v !== '' && ($v[0] === '{' || $v[0] === '[')) {
            $v = json_decode($v);
        }
        return $v;
    }

    /**
     * Prüft eine Nutzlast und liefert sie als JSON-Text (immer ein Objekt)
     *
     * @param mixed $payload Dekodierte Nutzlast
     * @return string JSON-Objekt
     * @throws ImmoApiFailure bei falscher Form oder zu grosser Nutzlast
     */
    public static function payloadJson($payload): string {
        if ($payload === null || $payload === [] || ($payload instanceof stdClass && !get_object_vars($payload))) {
            return '{}';
        }
        if (!($payload instanceof stdClass) && !(is_array($payload) && array_keys($payload) !== range(0, count($payload) - 1))) {
            throw new ImmoApiFailure('IMMO_BAD_REQUEST', 'payload muss ein Objekt sein');
        }
        $json = json_encode($payload, JSON_UNESCAPED_UNICODE | JSON_UNESCAPED_SLASHES | JSON_INVALID_UTF8_SUBSTITUTE);
        if ($json === false || strlen($json) > self::PAYLOAD_MAX_BYTES) {
            throw new ImmoApiFailure('IMMO_BAD_REQUEST', 'payload ist ungültig oder zu gross');
        }
        if (self::hasNul($json)) {
            throw new ImmoApiFailure('IMMO_BAD_REQUEST', 'payload enthält ein Nullzeichen');
        }
        return $json;
    }

    /**
     * Enthält der JSON-Text ein Nullzeichen (\u0000)? PostgreSQL (jsonb) lehnt es ab; hier wird es als Fehler der Anfrage gemeldet
     *
     * @param string $json JSON-Text
     * @return bool
     */
    public static function hasNul(string $json): bool {
        return (bool)preg_match('/(?<!\\\\)(?:\\\\\\\\)*\\\\u0000/', $json);
    }

    /**
     * Prüft den Funktionsnamen (Form), die Erlaubnisliste prüft die Datenbank
     *
     * @param mixed $fn Name aus dem Request
     * @return string
     * @throws ImmoApiFailure
     */
    public static function fnName($fn): string {
        if (!is_string($fn) || !preg_match('/^[A-Za-z][A-Za-z0-9_]{1,80}$/', $fn)) {
            throw new ImmoApiFailure('IMMO_BAD_REQUEST', 'fn fehlt oder ist ungültig');
        }
        return $fn;
    }

    /**
     * Führt eine Abfrage aus und übersetzt Datenbankfehler in ImmoApiFailure
     *
     * Fachfehler der Datenbank (SQLSTATE P0001, Meldung IMMO_<CODE>, DETAIL = {"text":…,"params":…})
     * werden durchgereicht. Alles andere wird protokolliert und dem Aufrufer nur als IMMO_INTERNAL
     * gemeldet (mit Kennung zum Wiederfinden im Protokoll).
     *
     * @param callable $run Führt die Abfrage aus
     * @return mixed Rückgabe von $run
     * @throws ImmoApiFailure
     */
    public static function guard(callable $run) {
        try {
            return $run();
        } catch (PDOException $e) {
            throw self::translate($e);
        }
    }

    /**
     * Übersetzt eine PDOException
     *
     * @param PDOException $e
     * @return ImmoApiFailure
     */
    public static function translate(PDOException $e): ImmoApiFailure {
        $info  = $e->errorInfo ?? [];
        $state = (string)($info[0] ?? $e->getCode());
        $msg   = (string)($info[2] ?? $e->getMessage());

        if ($state === 'P0001' && preg_match('/\b(IMMO_[A-Z0-9_]+)\b/', $msg, $m)) {
            $text   = null;
            $params = null;
            if (preg_match('/DETAIL:\s*(\{.*\})\s*$/mu', $msg, $d)) {
                $detail = json_decode($d[1], true);
                if (is_array($detail)) {
                    $text   = isset($detail['text']) && is_string($detail['text']) ? $detail['text'] : null;
                    $params = $detail['params'] ?? null;
                }
            }
            return new ImmoApiFailure($m[1], $text ?? $m[1], $params);
        }

        // Funktion oder Tabelle fehlt: Schema der Erweiterung ist (noch) nicht eingespielt
        if ($state === '42883' || $state === '42P01') {
            writeLog('immo: Schema unvollständig ('.$state.'): '.substr($msg, 0, 300), true, DLOG_ERR);
            return new ImmoApiFailure('IMMO_SCHEMA_MISSING', 'Das Schema der Immoabrechnung ist nicht (vollständig) eingespielt. Bitte das Schema-Update ausführen.');
        }

        $ref = bin2hex(random_bytes(4));
        writeLog("immo: unerwarteter Datenbankfehler [$ref] SQLSTATE $state: ".substr($msg, 0, 600), true, DLOG_ERR);
        return new ImmoApiFailure('IMMO_INTERNAL', 'Interner Fehler', ['ref' => $ref]);
    }

    /**
     * Ruft eine Fachfunktion über immo_api() auf — genau eine Abfrage
     *
     * Der Name darf der Funktionsname (immo_api_get_my_permissions) oder der Aktionsname der Erlaubnisliste
     * sein (getMyPermissions); die Auflösung geschieht in derselben Abfrage. Unbekanntes wird unverändert
     * weitergereicht und von immo_api() mit IMMO_FUNCTION_UNKNOWN abgelehnt.
     *
     * @param ApiDatabase $db
     * @param string      $fn          Funktions- oder Aktionsname
     * @param string      $payloadJson JSON-Objekt
     * @return array Ergebnis (ohne den Schlüssel ok)
     * @throws ImmoApiFailure
     */
    public static function call($db, string $fn, string $payloadJson): array {
        $login = self::login();
        $row = self::guard(fn() => $db->getOne(
            "SELECT immo_api(
                        COALESCE((SELECT a.function_name FROM api_functions_immo a
                                   WHERE a.active AND (a.function_name = :fn_exact OR a.name = :fn_name)
                                   ORDER BY (a.function_name = :fn_pref) DESC, a.function_name LIMIT 1), CAST(:fn_raw AS text)),
                        CAST(:payload AS jsonb),
                        (SELECT e.id FROM employee e WHERE e.login = :login)
                    ) AS result",
            [':fn_exact' => $fn, ':fn_name' => $fn, ':fn_pref' => $fn, ':fn_raw' => $fn, ':payload' => $payloadJson, ':login' => $login]
        ));
        return self::unwrap($row['result'] ?? null);
    }

    /**
     * Wertet die Antwort der SQL-Funktion aus
     *
     * @param mixed $json jsonb als Text
     * @return array Antwort ohne ok
     * @throws ImmoApiFailure wenn die Funktion {"ok":false,…} meldet
     */
    public static function unwrap($json): array {
        $res = is_string($json) ? json_decode($json, true) : $json;
        if (!is_array($res)) {
            return ['value' => $res];
        }
        if (array_key_exists('ok', $res)) {
            if ($res['ok'] === false) {
                throw new ImmoApiFailure(
                    is_string($res['code'] ?? null) ? $res['code'] : 'IMMO_ERROR',
                    is_string($res['text'] ?? null) ? $res['text'] : (is_string($res['message'] ?? null) ? $res['message'] : 'Fehler'),
                    $res['params'] ?? ($res['details'] ?? null)
                );
            }
            unset($res['ok']);
        }
        return $res;
    }

    /**
     * Schreibt einen Fehler als API-Antwort
     *
     * @param ImmoApiFailure $f
     */
    public static function fail(ImmoApiFailure $f): void {
        $payload = ['message' => $f->getMessage()];
        if ($f->params !== null) {
            $payload['params'] = $f->params;
        }
        resultInfo(false, $f->code, $payload);
    }
}

/**
 * Fachlicher oder technischer Fehler der immo-Weiche (kein ApiError, damit der Code unverändert bleibt)
 */
class ImmoApiFailure extends Exception {
    /** @var string Fehlercode IMMO_* */
    public $code;
    /** @var mixed Einzelheiten (z. B. Feldfehler) oder null */
    public $params;

    public function __construct(string $code, string $message, $params = null) {
        parent::__construct($message);
        $this->code   = $code;
        $this->params = $params;
    }
}

/**
 * Die eine generische Aktion der Immoabrechnung: ruft eine freigegebene SQL-Funktion über immo_api() auf
 *
 * Genau eine Datenbankabfrage: SELECT immo_api(fn, payload, employee). Rechte und Geltungsbereich prüft die
 * SQL-Funktion; der Mitarbeiter stammt aus der Sitzung.
 *
 * @param string $data['fn'] Name der Funktion (Funktionsname oder Aktionsname der Erlaubnisliste api_functions_immo)
 * @param object $data['payload'] Nutzlast der Funktion (JSON-Objekt, leer erlaubt)
 * @testdata {"fn": "getMyPermissions", "payload": {}}
 */
function immoCall($data) {
    try {
        $fn      = ImmoApi::fnName($data['fn'] ?? null);
        $payload = ImmoApi::payloadJson(ImmoApi::rawValue($data, 'payload'));
        $db      = ImmoApi::db();
        resultInfo(true, '', ['results' => ImmoApi::call($db, $fn, $payload)]);
    } catch (ImmoApiFailure $f) {
        ImmoApi::fail($f);
    }
}

/**
 * Mehrere Aufrufe in einer Datenbankabfrage (Start-Aufrufe der Oberfläche)
 *
 * Alles oder nichts: scheitert ein Aufruf, scheitert der ganze Batch (eine Abfrage = eine Transaktion) und
 * der Fehler dieses Aufrufs wird gemeldet. Die Antwort enthält je Aufruf das Ergebnis in der Reihenfolge der
 * Anfrage. Gedacht für lesende Aufrufe; höchstens 50 Aufrufe.
 *
 * @param array $data['calls'] Liste von {"fn": "...", "payload": {...}}
 * @testdata {"calls": [{"fn": "getMyPermissions", "payload": {}}, {"fn": "getImmoSettings", "payload": {}}]}
 */
function immoBatch($data) {
    try {
        $calls = ImmoApi::rawValue($data, 'calls');
        if (!is_array($calls) || !$calls || count($calls) > ImmoApi::BATCH_MAX) {
            throw new ImmoApiFailure('IMMO_BAD_REQUEST', 'calls muss eine Liste mit 1 bis '.ImmoApi::BATCH_MAX.' Aufrufen sein');
        }
        $norm = [];
        foreach ($calls as $c) {
            if (!($c instanceof stdClass) && !is_array($c)) {
                throw new ImmoApiFailure('IMMO_BAD_REQUEST', 'Jeder Aufruf braucht fn und payload');
            }
            $c = (object)$c;
            $payload = $c->payload ?? null;
            ImmoApi::payloadJson($payload);   // Form und Grösse prüfen
            $norm[] = ['fn' => ImmoApi::fnName($c->fn ?? null), 'payload' => ($payload === null || $payload === []) ? new stdClass() : $payload];
        }
        $callsJson = json_encode($norm, JSON_UNESCAPED_UNICODE | JSON_UNESCAPED_SLASHES | JSON_INVALID_UTF8_SUBSTITUTE);
        if ($callsJson === false || strlen($callsJson) > ImmoApi::PAYLOAD_MAX_BYTES || ImmoApi::hasNul($callsJson)) {
            throw new ImmoApiFailure('IMMO_BAD_REQUEST', 'calls ist ungültig oder zu gross');
        }

        $db    = ImmoApi::db();
        $login = ImmoApi::login();
        $row = ImmoApi::guard(fn() => $db->getOne(
            "SELECT COALESCE(jsonb_agg(x.r ORDER BY x.ord), '[]'::jsonb) AS results
               FROM (SELECT c.ord,
                            immo_api(
                                COALESCE((SELECT a.function_name FROM api_functions_immo a
                                           WHERE a.active AND (a.function_name = c.v ->> 'fn' OR a.name = c.v ->> 'fn')
                                           ORDER BY (a.function_name = c.v ->> 'fn') DESC, a.function_name LIMIT 1), c.v ->> 'fn'),
                                COALESCE(c.v -> 'payload', '{}'::jsonb),
                                (SELECT e.id FROM employee e WHERE e.login = :login)
                            ) AS r
                       FROM jsonb_array_elements(CAST(:calls AS jsonb)) WITH ORDINALITY AS c(v, ord)
                      OFFSET 0) x",
            [':login' => $login, ':calls' => $callsJson]
        ));
        $items = json_decode((string)($row['results'] ?? '[]'), true) ?: [];
        $out = [];
        foreach ($items as $item) {
            $out[] = ImmoApi::unwrap($item);
        }
        resultInfo(true, '', ['results' => $out]);
    } catch (ImmoApiFailure $f) {
        ImmoApi::fail($f);
    }
}
