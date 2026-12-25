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
 * Schaltbefehl per HTTP an das Gerät senden (nur http, keine Weiterleitungen)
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
    return ['success' => true, 'message' => 'OK '.substr((string)$resp, 0, 200)];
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
        return resultInfo(true, '', ['devices' => [], 'device_types' => _cameraDeviceTypes(), 'schema_ready' => false]);
    }
    $row = $db->getOne("
        SELECT COALESCE(json_agg(json_build_object(
            'id', d.id,
            'name', d.name,
            'device_type', d.device_type,
            'host', d.host,
            'channel', d.channel,
            'pulse_ms', d.pulse_ms,
            'active', d.active,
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
        'schema_ready' => true,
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
 * @testdata {"name": "Tor A", "device_type": "shelly", "host": "192.168.1.50", "channel": 0, "pulse_ms": 300, "active": true}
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
    if (!empty($data['id'])) {
        $params[':id'] = (int)$data['id'];
        $row = $db->getOne("
            UPDATE camera_device SET name = :name, device_type = :device_type, host = :host,
                channel = :channel, pulse_ms = :pulse_ms, active = :active, mtime = NOW()
            WHERE id = :id RETURNING id
        ", $params);
        if (!$row) return resultInfo(false, 'DEVICE_NOT_FOUND', 'Gerät nicht gefunden');
    } else {
        $row = $db->getOne("
            INSERT INTO camera_device (name, device_type, host, channel, pulse_ms, active)
            VALUES (:name, :device_type, :host, :channel, :pulse_ms, :active) RETURNING id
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
 * Gerät sofort von Hand schalten (Knopf „Jetzt schalten“)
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

    $device = $db->getOne("
        SELECT d.*, (SELECT e.id FROM employee e WHERE e.login = :login) AS employee_id
        FROM camera_device d WHERE d.id = :id
    ", [':id' => (int)($data['id'] ?? 0), ':login' => $auth->getLogin()]);
    if (!$device) return resultInfo(false, 'DEVICE_NOT_FOUND', 'Gerät nicht gefunden');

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
