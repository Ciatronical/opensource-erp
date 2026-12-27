<?php
// backend/api/camera/device.php
// Schaltgeräte (z.B. Shelly am Rolltorantrieb) für Kamera-Regeln und den Knopf „Jetzt schalten“

/**
 * Sind die Tabellen der Schaltgeräte in dieser Firmendatenbank schon eingespielt?
 *
 * Zwischen Programmstand und Schema-Update (läuft bei der nächsten Anmeldung oder über
 * tools/oserp-upstall.php) kann eine Firma die Tabellen noch nicht haben. Regeln, Alarme und
 * die Kameraansicht müssen dann unverändert weiterlaufen.
 *
 * @param ApiDatabase $db Offene Verbindung
 * @return bool true, wenn camera_device, camera_device_log und camera_rule.device_id vorhanden sind
 */
function _cameraDeviceSchemaReady($db): bool {
    static $ready = null;
    if ($ready === null) {
        $row = $db->getOne("
            SELECT (to_regclass('public.camera_device') IS NOT NULL
                AND to_regclass('public.camera_device_log') IS NOT NULL
                AND EXISTS (
                    SELECT 1 FROM information_schema.columns
                    WHERE table_schema = 'public' AND table_name = 'camera_rule' AND column_name = 'device_id'
                ))::int AS ready
        ");
        $ready = (int)($row['ready'] ?? 0) === 1;
    }
    return $ready;
}

/**
 * Meldung, wenn die Tabellen der Schaltgeräte in dieser Firmendatenbank noch fehlen
 *
 * @return string Meldungstext
 */
function _cameraDeviceSchemaMissingText(): string {
    return 'Das Datenbank-Update der Videoüberwachung steht noch aus — bitte einmal ab- und wieder anmelden';
}

/**
 * Ist die Lichtautomatik in dieser Firmendatenbank schon eingespielt?
 *
 * Wie bei _cameraDeviceSchemaReady: zwischen Programmstand und Schema-Update fehlen
 * Spalten und Funktionen noch. Die Schaltgeräte müssen dann wie bisher weiterlaufen.
 *
 * @param ApiDatabase $db Offene Verbindung
 * @return bool true, wenn camera_device.kind, camera_light_camera und camera_light_claim vorhanden sind
 */
function _cameraLightSchemaReady($db): bool {
    static $ready = null;
    if ($ready === null) {
        $row = $db->getOne("
            SELECT (to_regclass('public.camera_light_camera') IS NOT NULL
                AND to_regprocedure('camera_light_claim(integer,text[],boolean)') IS NOT NULL
                AND to_regprocedure('camera_light_sweep_claim()') IS NOT NULL
                AND EXISTS (
                    SELECT 1 FROM information_schema.columns
                    WHERE table_schema = 'public' AND table_name = 'camera_device' AND column_name = 'light_until'
                ))::int AS ready
        ");
        $ready = (int)($row['ready'] ?? 0) === 1;
    }
    return $ready;
}

/**
 * Arten von Schaltgeräten: pulse = Impuls (Torantrieb), light = Licht (Lichtautomatik)
 */
function _cameraDeviceKinds(): array {
    return ['pulse', 'light'];
}

/**
 * Zentrale Liste der Geräte-Arten (einzige Stelle im Backend, das Frontend bekommt sie über getDevices)
 */
function _cameraDeviceTypes(): array {
    return ['shelly', 'shelly_gen1'];
}

/**
 * Prüft das Format der Geräte-Adresse (Hostname oder IP, optional mit Port)
 */
function _cameraDeviceHostValid(string $host): bool {
    if (strlen($host) > 253 || !preg_match('/^[A-Za-z0-9.\-]+(?::(\d{1,5}))?$/D', $host, $m)) return false;
    return !isset($m[1]) || ((int)$m[1] >= 1 && (int)$m[1] <= 65535);
}

/**
 * Anfang der Fehlermeldungen, bei denen der Schaltbefehl das Gerät schon erreicht haben kann
 * (Zeitüberschreitung, Abbruch nach dem Verbinden, unlesbare Antwort). Die Sperre gegen
 * Doppelimpulse zählt solche Versuche wie einen Erfolg, denn ein zweiter Impuls würde das fahrende Tor anhalten.
 */
function _cameraDeviceMaybeSentPrefixes(): array {
    return ['Gerät antwortet nicht', 'Verbindungsfehler:', 'Antwort des Geräts'];
}

/**
 * Einschaltbefehl per HTTP an das Gerät senden (nur http, keine Weiterleitungen)
 *
 * @return array ['success' => bool, 'message' => string]
 */
function _cameraDeviceHttp(array $device): array {
    $channel = (int)$device['channel'];
    $pulse_ms = (int)$device['pulse_ms'];
    if ($device['device_type'] === 'shelly') {
        $url = 'http://'.$device['host'].'/rpc/Switch.Set?id='.$channel.'&on=true';
        if ($pulse_ms > 0) {
            $url .= '&toggle_after='.rtrim(rtrim(number_format($pulse_ms / 1000, 3, '.', ''), '0'), '.');
        }
    } else {
        $url = 'http://'.$device['host'].'/relay/'.$channel.'?turn=on';
        if ($pulse_ms > 0) $url .= '&timer='.max(1, (int)ceil($pulse_ms / 1000));
    }
    return _cameraDeviceCall($device, $url);
}

/**
 * Ausschaltbefehl per HTTP an das Gerät senden
 *
 * @return array ['success' => bool, 'message' => string]
 */
function _cameraDeviceHttpOff(array $device): array {
    $channel = (int)$device['channel'];
    $url = $device['device_type'] === 'shelly'
        ? 'http://'.$device['host'].'/rpc/Switch.Set?id='.$channel.'&on=false'
        : 'http://'.$device['host'].'/relay/'.$channel.'?turn=off';
    return _cameraDeviceCall($device, $url);
}

/**
 * Zustand eines Ausgangs lesen: eingeschaltet? läuft eine Zeitschaltung?
 *
 * @return array ['success' => bool, 'message' => string, 'on' => bool, 'timer' => bool]
 */
function _cameraDeviceHttpStatus(array $device): array {
    $channel = (int)$device['channel'];
    $shelly = $device['device_type'] === 'shelly';
    $url = $shelly
        ? 'http://'.$device['host'].'/rpc/Switch.GetStatus?id='.$channel
        : 'http://'.$device['host'].'/relay/'.$channel;
    $result = _cameraDeviceCall($device, $url);
    $json = $result['json'] ?? [];
    $result['on'] = $shelly ? !empty($json['output']) : !empty($json['ison']);
    $result['timer'] = $shelly ? isset($json['timer_started_at']) : !empty($json['has_timer']);
    return $result;
}

/**
 * Eine Adresse am Gerät aufrufen und die Antwort prüfen (nur http, keine Weiterleitungen)
 *
 * @return array ['success' => bool, 'message' => string, 'json' => array (nur bei Erfolg)]
 */
function _cameraDeviceCall(array $device, string $url): array {
    $ch = curl_init($url);
    curl_setopt_array($ch, [
        CURLOPT_RETURNTRANSFER => true,
        CURLOPT_CONNECTTIMEOUT => 2,
        CURLOPT_TIMEOUT        => 4,
        CURLOPT_FOLLOWLOCATION => false,
        CURLOPT_PROTOCOLS      => CURLPROTO_HTTP,
    ]);
    $resp  = curl_exec($ch);
    $errno = curl_errno($ch);
    $error = curl_error($ch);
    $code  = (int)curl_getinfo($ch, CURLINFO_HTTP_CODE);
    curl_close($ch);

    if ($errno) {
        if ($errno === CURLE_OPERATION_TIMEOUTED) return ['success' => false, 'message' => 'Gerät antwortet nicht (Zeitüberschreitung)'];
        if ($errno === CURLE_COULDNT_CONNECT || $errno === CURLE_COULDNT_RESOLVE_HOST) return ['success' => false, 'message' => 'Gerät nicht erreichbar ('.$error.')'];
        return ['success' => false, 'message' => 'Verbindungsfehler: '.$error];
    }
    $json = json_decode((string)$resp, true);
    if ($code !== 200) {
        $detail = is_array($json) && isset($json['message']) ? ': '.$json['message'] : '';
        return ['success' => false, 'message' => 'Gerät antwortet mit HTTP '.$code.$detail];
    }
    if (!is_array($json)) return ['success' => false, 'message' => 'Antwort des Geräts ist kein JSON'];
    if ($device['device_type'] === 'shelly') {
        if (isset($json['code']) || isset($json['message'])) {
            return ['success' => false, 'message' => 'Gerät meldet Fehler: '.($json['message'] ?? $json['code'])];
        }
    } elseif (!array_key_exists('ison', $json)) {
        return ['success' => false, 'message' => 'Unerwartete Antwort des Geräts'];
    }
    return ['success' => true, 'message' => 'OK '.substr((string)$resp, 0, 200), 'json' => $json];
}

/**
 * Schaltet ein Gerät und protokolliert JEDEN Versuch genau einmal in camera_device_log.
 * Die einzige Stelle, die Geräte schaltet (API-Knopf und CLI für Regeln).
 *
 * Prüfung, Schaltbefehl und Protokollzeile laufen in einer Transaktion unter
 * pg_advisory_xact_lock(Geräte-ID): gleichzeitige Aufrufe laufen nacheinander,
 * der zweite sieht die Protokollzeile des ersten.
 *
 * @param array $device Zeile aus camera_device (id, name, device_type, host, channel, pulse_ms, active)
 * @param string $source 'rule' oder 'manual'
 * @return array ['success' => bool, 'message' => string]
 */
function _cameraSwitchDevice(array $device, string $source, ?int $rule_id = null, ?string $event_id = null, ?int $employee_id = null): array {
    $db = DbhCompany::begin();
    $own_tx = !$db->getPDO()->inTransaction();
    if ($own_tx) $db->beginTransaction();
    try {
        $device_id = (int)($device['id'] ?? 0);
        $db->execute("SELECT pg_advisory_xact_lock(:id)", [':id' => $device_id]);

        $result = null;
        if (empty($device['active'])) {
            $result = ['success' => false, 'message' => 'Gerät ist inaktiv'];
        } elseif (!in_array($device['device_type'] ?? '', _cameraDeviceTypes(), true)) {
            $result = ['success' => false, 'message' => 'Unbekannte Geräteart'];
        } elseif (!_cameraDeviceHostValid((string)($device['host'] ?? ''))) {
            $result = ['success' => false, 'message' => 'Ungültige Geräteadresse'];
        } elseif ($source === 'rule' && backgroundServicesDisabled($db->getPDO())) {
            $result = ['success' => false, 'message' => 'Verweigert: Hintergrunddienste sind in dieser Datenbank abgeschaltet (Test-Klon)'];
        } else {
            // Regeln: 10 Sekunden Sperre nach jedem Schalten. Knopf: 3 Sekunden gegen Doppelklick und zwei Tabs.
            $lock_seconds = $source === 'rule' ? 10 : 3;
            $params = [':id' => $device_id, ':secs' => $lock_seconds];
            $like = [];
            foreach (_cameraDeviceMaybeSentPrefixes() as $i => $prefix) {
                $like[] = "message LIKE :p$i";
                $params[":p$i"] = $prefix.'%';
            }
            if ($db->getOne("
                SELECT 1 FROM camera_device_log
                WHERE device_id = :id AND (success OR ".implode(' OR ', $like).")
                  AND itime > clock_timestamp() - CAST(:secs AS INTEGER) * interval '1 second'
                LIMIT 1", $params)) {
                $result = ['success' => false, 'message' => 'Verweigert: Gerät wurde in den letzten '.$lock_seconds.' Sekunden bereits geschaltet'];
            }
        }
        if ($result === null) $result = _cameraDeviceHttp($device);

        $db->execute("
            INSERT INTO camera_device_log (device_id, device_name, source, rule_id, event_id, employee_id, success, message, itime)
            VALUES (:device_id, :device_name, :source, :rule_id, :event_id, :employee_id, :success, :message, clock_timestamp())
        ", [
            ':device_id' => $device_id ?: null,
            ':device_name' => (string)($device['name'] ?? ''),
            ':source' => $source,
            ':rule_id' => $rule_id,
            ':event_id' => $event_id,
            ':employee_id' => $employee_id,
            ':success' => $result['success'],
            ':message' => $result['message'],
        ]);
        if ($own_tx) $db->commit();
        return $result;
    } catch (Throwable $e) {
        if ($own_tx && $db->getPDO()->inTransaction()) $db->rollBack();
        throw $e;
    }
}

/**
 * Alle Schaltgeräte mit letztem Schaltvorgang und die erlaubten Geräte-Arten laden
 *
 * @param array $data (keine Parameter nötig)
 * @testdata {}
 */
function getDevices($data) {
    $db = DbhCompany::begin();
    if (!_cameraDeviceSchemaReady($db)) {
        return resultInfo(true, '', [
            'devices' => [], 'device_types' => _cameraDeviceTypes(), 'device_kinds' => ['pulse'],
            'schema_ready' => false, 'light_ready' => false,
        ]);
    }
    // Ohne das Schema der Lichtautomatik sind alle Geräte Impulsgeräte ohne Kameras
    $light_ready = _cameraLightSchemaReady($db);
    $light_fields = $light_ready
        ? "'kind', d.kind,
            'light_until', CASE WHEN d.light_until > LOCALTIMESTAMP THEN d.light_until END,
            'camera_ids', COALESCE((SELECT json_agg(lc.camera_id ORDER BY lc.camera_id)
                                      FROM camera_light_camera lc WHERE lc.device_id = d.id), '[]'::json),"
        : "'kind', 'pulse', 'light_until', NULL, 'camera_ids', '[]'::json,";
    $row = $db->getOne("
        SELECT COALESCE(json_agg(json_build_object(
            'id', d.id,
            'name', d.name,
            'device_type', d.device_type,
            'host', d.host,
            'channel', d.channel,
            'pulse_ms', d.pulse_ms,
            'active', d.active,
            $light_fields
            'last_switched_at', l.itime,
            'last_success', l.success,
            'last_message', l.message,
            'last_source', l.source
        ) ORDER BY d.name, d.id), '[]') AS devices
        FROM camera_device d
        LEFT JOIN LATERAL (
            SELECT itime, success, message, source FROM camera_device_log
            WHERE device_id = d.id ORDER BY id DESC LIMIT 1
        ) l ON true
    ");
    resultInfo(true, '', [
        'devices' => json_decode($row['devices'], true),
        'device_types' => _cameraDeviceTypes(),
        'device_kinds' => $light_ready ? _cameraDeviceKinds() : ['pulse'],
        'schema_ready' => true,
        'light_ready' => $light_ready,
    ]);
}

/**
 * Schaltgerät speichern (Upsert)
 *
 * @param array $data['id'] Geräte-ID (leer = neu)
 * @param array $data['name'] Anzeigename
 * @param array $data['device_type'] Geräteart (shelly, shelly_gen1)
 * @param array $data['host'] IP oder Hostname, optional mit Port
 * @param array $data['channel'] Schaltkanal 0..15
 * @param array $data['pulse_ms'] Impulsdauer in ms, 0..60000 (0 = dauerhaft ein)
 * @param array $data['active'] Aktiv
 * @param array $data['kind'] Art: pulse (Impuls, z.B. Torantrieb) oder light (Licht der Lichtautomatik)
 * @param array $data['camera_ids'] Nur bei Licht: Kameras, die den Raum dieses Lichts sehen
 * @testdata {"name": "Tor A", "device_type": "shelly", "host": "192.168.1.50", "channel": 0, "pulse_ms": 300, "active": true, "kind": "pulse", "camera_ids": []}
 */
function saveDevice($data) {
    $db = DbhCompany::begin();
    if (!_cameraDeviceSchemaReady($db)) {
        return resultInfo(false, 'DEVICE_SCHEMA_MISSING', _cameraDeviceSchemaMissingText());
    }

    $name = trim((string)($data['name'] ?? ''));
    if ($name === '') return resultInfo(false, 'DEVICE_NAME_REQUIRED', 'Name fehlt');
    $device_type = (string)($data['device_type'] ?? 'shelly');
    if (!in_array($device_type, _cameraDeviceTypes(), true)) return resultInfo(false, 'DEVICE_TYPE_UNKNOWN', 'Unbekannte Geräteart');
    $host = trim((string)($data['host'] ?? ''));
    if (!_cameraDeviceHostValid($host)) return resultInfo(false, 'DEVICE_HOST_INVALID', 'Adresse ungültig (nur Hostname oder IP, optional mit :Port)');

    $params = [
        ':name' => $name,
        ':device_type' => $device_type,
        ':host' => $host,
        ':channel' => max(0, min(15, (int)($data['channel'] ?? 0))),
        ':pulse_ms' => max(0, min(60000, (int)($data['pulse_ms'] ?? 300))),
        ':active' => filter_var($data['active'] ?? true, FILTER_VALIDATE_BOOLEAN),
    ];
    $kind = (string)($data['kind'] ?? 'pulse');
    if (!in_array($kind, _cameraDeviceKinds(), true)) return resultInfo(false, 'DEVICE_KIND_UNKNOWN', 'Unbekannte Art');
    $light_ready = _cameraLightSchemaReady($db);
    if ($kind === 'light' && !$light_ready) {
        return resultInfo(false, 'DEVICE_SCHEMA_MISSING', _cameraDeviceSchemaMissingText());
    }

    // Art und Kameras des Raums in derselben Abfrage speichern wie das Gerät. Die Kameras
    // gelten nur für Lichter: wird aus einem Licht ein Impulsgerät, verschwinden sie.
    $kind_column = $kind_value = $kind_set = $light_ctes = '';
    if ($light_ready) {
        $camera_ids = array_values(array_unique(array_filter(array_map('intval', (array)($data['camera_ids'] ?? [])), fn($id) => $id > 0)));
        $params[':kind'] = $kind;
        $params[':ids_keep'] = $params[':ids_add'] = '{'.implode(',', $kind === 'light' ? $camera_ids : []).'}';
        $kind_column = ', kind';
        $kind_value = ', :kind';
        $kind_set = ', kind = :kind';
        $light_ctes = ",
            gone AS (
                DELETE FROM camera_light_camera lc USING dev
                WHERE lc.device_id = dev.id AND NOT lc.camera_id = ANY (CAST(:ids_keep AS integer[]))
            ),
            added AS (
                INSERT INTO camera_light_camera (device_id, camera_id)
                SELECT dev.id, c.id FROM dev JOIN camera c ON c.id = ANY (CAST(:ids_add AS integer[]))
                ON CONFLICT DO NOTHING
            )";
    }
    if (!empty($data['id'])) {
        $params[':id'] = (int)$data['id'];
        $row = $db->getOne("
            WITH dev AS (
                UPDATE camera_device SET name = :name, device_type = :device_type, host = :host,
                    channel = :channel, pulse_ms = :pulse_ms, active = :active $kind_set, mtime = NOW()
                WHERE id = :id RETURNING id
            ) $light_ctes
            SELECT id FROM dev
        ", $params);
        if (!$row) return resultInfo(false, 'DEVICE_NOT_FOUND', 'Gerät nicht gefunden');
    } else {
        $row = $db->getOne("
            WITH dev AS (
                INSERT INTO camera_device (name, device_type, host, channel, pulse_ms, active $kind_column)
                VALUES (:name, :device_type, :host, :channel, :pulse_ms, :active $kind_value) RETURNING id
            ) $light_ctes
            SELECT id FROM dev
        ", $params);
    }
    resultInfo(true, '', ['id' => (int)$row['id']]);
}

/**
 * Schaltgerät löschen (Regeln behalten ihre Zeile, device_id wird leer; Protokoll bleibt)
 *
 * @param array $data['id'] Geräte-ID
 * @testdata {"id": 1}
 */
function deleteDevice($data) {
    $db = DbhCompany::begin();
    if (!_cameraDeviceSchemaReady($db)) {
        return resultInfo(false, 'DEVICE_SCHEMA_MISSING', _cameraDeviceSchemaMissingText());
    }
    $db->execute("DELETE FROM camera_device WHERE id = :id", [':id' => (int)($data['id'] ?? 0)]);
    resultInfo(true);
}

/**
 * Gerät sofort von Hand schalten (Knopf „Jetzt schalten“). Ein Impulsgerät bekommt seinen
 * Impuls, ein Licht geht für die Leuchtdauer der Lichtautomatik an.
 *
 * @param array $data['id'] Geräte-ID
 * @testdata {"id": 1}
 */
function switchDevice($data) {
    $db = DbhCompany::begin();
    if (!_cameraDeviceSchemaReady($db)) {
        return resultInfo(false, 'DEVICE_SCHEMA_MISSING', _cameraDeviceSchemaMissingText());
    }
    $auth = DbhAuth::begin();
    $auth->fetchSessionData();

    $light_seconds = _cameraLightSchemaReady($db) ? 'camera_light_minutes() * 60' : 'NULL';
    $device = $db->getOne("
        SELECT d.*, (SELECT e.id FROM employee e WHERE e.login = :login) AS employee_id,
               $light_seconds AS light_seconds
        FROM camera_device d WHERE d.id = :id
    ", [':id' => (int)($data['id'] ?? 0), ':login' => $auth->getLogin()]);
    if (!$device) return resultInfo(false, 'DEVICE_NOT_FOUND', 'Gerät nicht gefunden');
    if (($device['kind'] ?? 'pulse') === 'light' && $device['light_seconds'] !== null) {
        $device['pulse_ms'] = (int)$device['light_seconds'] * 1000;
    }

    $result = _cameraSwitchDevice($device, 'manual', null, null, $device['employee_id'] !== null ? (int)$device['employee_id'] : null);
    if (!$result['success']) return resultInfo(false, 'DEVICE_SWITCH_FAILED', $result['message']);
    resultInfo(true, '', ['message' => $result['message']]);
}

/**
 * Schalt-Protokoll laden (neueste zuerst)
 *
 * @param array $data['device_id'] Nur dieses Gerät (optional)
 * @param array $data['limit'] Anzahl, Standard 50, höchstens 500
 * @testdata {"device_id": 1, "limit": 20}
 */
function getDeviceLog($data) {
    $db = DbhCompany::begin();
    if (!_cameraDeviceSchemaReady($db)) {
        return resultInfo(true, '', ['log' => []]);
    }
    $limit = max(1, min(500, (int)($data['limit'] ?? 50)));
    $row = $db->getOne("
        SELECT COALESCE(json_agg(x ORDER BY x.id DESC), '[]') AS log FROM (
            SELECT l.id, l.device_id, l.device_name, l.source, l.rule_id, r.name AS rule_name,
                   l.event_id, l.employee_id, e.name AS employee_name, l.success, l.message, l.itime
            FROM camera_device_log l
            LEFT JOIN camera_rule r ON r.id = l.rule_id
            LEFT JOIN employee e ON e.id = l.employee_id
            WHERE (CAST(:device_id AS INTEGER) IS NULL OR l.device_id = CAST(:device_id AS INTEGER))
            ORDER BY l.id DESC
            LIMIT :lim
        ) x
    ", [':device_id' => !empty($data['device_id']) ? (int)$data['device_id'] : null, ':lim' => $limit]);
    resultInfo(true, '', ['log' => json_decode($row['log'], true)]);
}
