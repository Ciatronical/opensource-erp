<?php
// backend/api/camera/light.php
// Lichtautomatik: Licht bei erkannter Person, Alarmzeit, Aufräumen zu Beginn der Alarmzeit.
// Was wann angeht, entscheidet die Datenbank (camera_light_claim); hier wird geschaltet
// und protokolliert. Aufrufer: backend/cli/camera-light.php (Kamera-Monitor) und die Oberfläche.

require_once __DIR__.'/device.php';

/**
 * Ein Licht für die von der Datenbank vorgegebene Dauer einschalten und den Vorgang protokollieren.
 *
 * Ins Schaltprotokoll kommt nur das Einschalten (announce), nicht jede Verlängerung. Schlägt
 * das Schalten fehl, wird die vermerkte Leuchtdauer zurückgenommen, damit der nächste Versuch
 * wieder als Einschalten zählt; derselbe Fehler steht höchstens alle 15 Minuten im Protokoll.
 *
 * @param array $light Zeile aus camera_light_claim (device_id, device_name, device_type, host, channel, seconds, announce, reason)
 * @param string|null $event_id Kamera-Ereignis, das ausgelöst hat
 * @return array ['success' => bool, 'message' => string]
 */
function _cameraLightSwitchOn(array $light, ?string $event_id = null): array {
    $db = DbhCompany::begin();
    $device = [
        'device_type' => $light['device_type'],
        'host' => $light['host'],
        'channel' => (int)$light['channel'],
        'pulse_ms' => (int)$light['seconds'] * 1000,
    ];
    $result = !in_array($device['device_type'], _cameraDeviceTypes(), true)
        ? ['success' => false, 'message' => 'Unbekannte Geräteart']
        : (!_cameraDeviceHostValid((string)$device['host'])
            ? ['success' => false, 'message' => 'Ungültige Geräteadresse']
            : _cameraDeviceHttp($device));

    $announce = filter_var($light['announce'], FILTER_VALIDATE_BOOLEAN);
    if ($result['success']) {
        if ($announce) _cameraLightLog($light, true, (string)$light['reason'], $event_id);
        return $result;
    }

    $db->execute("UPDATE camera_device SET light_until = NULL WHERE id = :id", [':id' => (int)$light['device_id']]);
    $message = 'Licht nicht eingeschaltet: '.$result['message'];
    $known = $db->getOne("
        SELECT 1 FROM camera_device_log
        WHERE device_id = :id AND source = 'light' AND NOT success AND message = :message
          AND itime > clock_timestamp() - interval '15 minutes'
        LIMIT 1", [':id' => (int)$light['device_id'], ':message' => $message]);
    if (!$known) _cameraLightLog($light, false, $message, $event_id);
    return $result;
}

/**
 * Zeile der Lichtautomatik ins Schaltprotokoll schreiben
 */
function _cameraLightLog(array $light, bool $success, string $message, ?string $event_id = null): void {
    DbhCompany::begin()->execute("
        INSERT INTO camera_device_log (device_id, device_name, source, event_id, success, message, itime)
        VALUES (:device_id, :device_name, 'light', :event_id, :success, :message, clock_timestamp())
    ", [
        ':device_id' => (int)$light['device_id'],
        ':device_name' => (string)$light['device_name'],
        ':event_id' => $event_id,
        ':success' => $success,
        ':message' => $message,
    ]);
}

/**
 * Eine Kamera hat eine Person erkannt: die Lichter einschalten, die die Datenbank dafür vorsieht.
 *
 * @param int $camera_id Kamera
 * @param array $zone_keys Alarmbereiche der Kamera, in denen die Person steht
 * @param string|null $event_id Kamera-Ereignis
 * @param bool $probe Nachsehen ohne Bewegung im Bild (verlängert nur außerhalb der Alarmzeit)
 * @return array Je Licht ['name' => string, 'success' => bool, 'message' => string, 'announce' => bool]
 */
function _cameraLightPersonSeen(int $camera_id, array $zone_keys, ?string $event_id = null, bool $probe = false): array {
    $db = DbhCompany::begin();
    if (!_cameraLightSchemaReady($db) || backgroundServicesDisabled($db->getPDO())) return [];

    $zones = '{'.implode(',', array_map(fn($z) => '"'.addcslashes((string)$z, '"\\').'"', $zone_keys)).'}';
    $lights = $db->getAll(
        "SELECT * FROM camera_light_claim(:camera_id, CAST(:zones AS text[]), :probe)",
        [':camera_id' => $camera_id, ':zones' => $zones, ':probe' => $probe ? 't' : 'f']
    );
    $done = [];
    foreach ($lights as $light) {
        $result = _cameraLightSwitchOn($light, $event_id);
        $done[] = [
            'name' => $light['device_name'],
            'success' => $result['success'],
            'message' => $result['success'] ? (string)$light['reason'] : $result['message'],
            'announce' => filter_var($light['announce'], FILTER_VALIDATE_BOOLEAN),
        ];
    }
    return $done;
}

/**
 * Zu Beginn der Alarmzeit aufräumen: alle Lichter ausschalten, die ohne Zeitschaltung brennen
 * (von Hand eingeschaltet und vergessen). Lichter, die die Automatik gerade hält, bleiben an
 * und gehen mit ihrer Zeitschaltung aus. Läuft je Alarmzeit einmal (camera_light_sweep_claim).
 *
 * @return array Je ausgeschaltetem Licht ['name' => string, 'success' => bool, 'message' => string]
 */
function _cameraLightSweep(): array {
    $db = DbhCompany::begin();
    if (!_cameraLightSchemaReady($db) || backgroundServicesDisabled($db->getPDO())) return [];

    // Die Beanspruchung genau einmal auswerten (MATERIALIZED): in der WHERE-Klausel liefe die
    // Funktion je Zeile und gäbe nur für das erste Licht true zurück.
    $lights = $db->getAll("
        WITH due AS MATERIALIZED (SELECT camera_light_sweep_claim() AS ok)
        SELECT d.id AS device_id, d.name AS device_name, d.device_type, d.host, d.channel
        FROM due
        JOIN camera_device d ON due.ok
        WHERE d.kind = 'light' AND d.active
        ORDER BY d.name, d.id
    ");
    $done = [];
    foreach ($lights as $light) {
        if (!in_array($light['device_type'], _cameraDeviceTypes(), true) || !_cameraDeviceHostValid((string)$light['host'])) continue;
        $status = _cameraDeviceHttpStatus($light);
        if (!$status['success'] || !$status['on'] || $status['timer']) continue;
        $result = _cameraDeviceHttpOff($light);
        _cameraLightLog($light, $result['success'], $result['success']
            ? 'Beginn der Alarmzeit: Licht brannte ohne Zeitschaltung, ausgeschaltet'
            : 'Beginn der Alarmzeit: Licht nicht ausgeschaltet: '.$result['message']);
        $done[] = ['name' => $light['device_name'], 'success' => $result['success'], 'message' => $result['message']];
    }
    return $done;
}

/**
 * Stand der Lichtautomatik: eingeschaltet, Leuchtdauer, Alarmzeit, ob sie jetzt gilt,
 * laufender Test, Lichter mit ihren Kameras und die Alarmbereiche der Außenkameras
 *
 * @param array $data (keine Parameter nötig)
 * @testdata {}
 */
function getLightStatus($data) {
    $db = DbhCompany::begin();
    if (!_cameraLightSchemaReady($db)) {
        return resultInfo(true, '', ['schema_ready' => false]);
    }
    $row = $db->getOne("
        SELECT json_build_object(
            'schema_ready', true,
            'enabled', camera_light_enabled(),
            'minutes', camera_light_minutes(),
            'alarm_from', to_char(a.time_from, 'HH24:MI'),
            'alarm_to', to_char(a.time_to, 'HH24:MI'),
            'alarm_active', camera_alarm_active(),
            'test_until', camera_alarm_test_until(),
            'lights', COALESCE((
                SELECT json_agg(json_build_object(
                    'id', d.id,
                    'name', d.name,
                    'active', d.active,
                    'light_until', CASE WHEN d.light_until > LOCALTIMESTAMP THEN d.light_until END,
                    'cameras', COALESCE((SELECT json_agg(c.name ORDER BY c.sort_order, c.name)
                                           FROM camera_light_camera lc JOIN camera c ON c.id = lc.camera_id
                                          WHERE lc.device_id = d.id), '[]'::json)
                ) ORDER BY d.name, d.id)
                FROM camera_device d WHERE d.kind = 'light'), '[]'::json),
            'alarm_zones', COALESCE((
                SELECT json_agg(json_build_object('camera', c.name, 'zone', z.name) ORDER BY c.sort_order, c.name, z.name)
                FROM camera_zone z JOIN camera c ON c.id = z.camera_id
                WHERE z.purpose = 'alarm' AND c.active AND jsonb_array_length(COALESCE(z.coordinates, '[]'::jsonb)) >= 3), '[]'::json)
        ) AS status
        FROM camera_alarm_time() a
    ");
    resultInfo(true, '', json_decode($row['status'], true));
}

/**
 * Alarmzeit testen: für die angegebene Zeit verhält sich die Lichtautomatik wie in der
 * Alarmzeit (jede erkannte Person schaltet das komplette Licht ein). 0 beendet den Test.
 *
 * @param array $data['minutes'] Dauer des Tests in Minuten, 0 bis 240 (0 = Test beenden)
 * @testdata {"minutes": 30}
 */
function setAlarmTest($data) {
    $db = DbhCompany::begin();
    if (!_cameraLightSchemaReady($db)) {
        return resultInfo(false, 'DEVICE_SCHEMA_MISSING', _cameraDeviceSchemaMissingText());
    }
    $row = $db->getOne("
        WITH saved AS (
            INSERT INTO defaults_oserp (key, value)
            VALUES ('camera_alarm_test_until',
                    CASE WHEN CAST(:minutes AS INTEGER) > 0
                         THEN to_char(LOCALTIMESTAMP + CAST(:minutes2 AS INTEGER) * interval '1 minute', 'YYYY-MM-DD HH24:MI:SS') END)
            ON CONFLICT (key) DO UPDATE SET value = EXCLUDED.value
            RETURNING value
        )
        SELECT value AS test_until FROM saved
    ", [':minutes' => $minutes = max(0, min(240, (int)($data['minutes'] ?? 0))), ':minutes2' => $minutes]);
    resultInfo(true, '', ['test_until' => $row['test_until'] ?? null]);
}
