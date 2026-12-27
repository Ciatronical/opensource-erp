<?php
// backend/api/lib/tse/tse.php
//
// Abgleich zwischen Hauptbuch und TSE.
//
// Was abzusichern ist, bestimmt die Datenbank (tse_pending). Hier wird nur der
// Treiber gerufen und das Ergebnis zurückgeschrieben (tse_record). Aufgerufen
// wird der Abgleich nach jeder schreibenden Aktion der Module, die Bargeld
// buchen (siehe api.call.php) — so braucht keine Buchungsstelle die TSE zu
// kennen.

require_once __DIR__.'/driver.php';
require_once __DIR__.'/../mitarbeiter.php';

/**
 * Vorhandene Treiber: Name (Dateiname unter drivers/) => Klassenname.
 *
 * @return array<string,string>
 */
function tseDrivers(): array {
    static $drivers = null;
    if ($drivers === null) {
        $drivers = [];
        foreach (glob(__DIR__.'/drivers/*.php') ?: [] as $file) {
            $class = require_once $file;
            if (is_string($class) && is_subclass_of($class, 'TseDriver')) {
                $drivers[basename($file, '.php')] = $class;
            }
        }
    }
    return $drivers;
}

/**
 * Treiber einer TSE instanziieren.
 *
 * @param string $name   Treibername
 * @param array  $config Einstellungen
 * @param array  $state  gespeicherter Zustand
 * @return TseDriver
 */
function tseDriver(string $name, array $config, array $state): TseDriver {
    $drivers = tseDrivers();
    if (!isset($drivers[$name])) {
        throw new \RuntimeException('TSE-Treiber „' . $name . '" ist nicht installiert');
    }
    return new $drivers[$name]($config, $state);
}

/**
 * Alle offenen Vorgänge von der TSE absichern lassen.
 *
 * Läuft in einer Transaktion unter einer Sperre: Zwei gleichzeitige Anfragen
 * dürfen denselben Vorgang nicht zweimal signieren, und der Zählerstand des
 * Treibers gehört zur selben Buchung wie die Aufzeichnung. Kann die TSE nicht
 * signieren, wird der Vorgang als Ausfall aufgezeichnet — gebucht ist er
 * ohnehin, und das Kassieren darf an der TSE nicht scheitern.
 *
 * @param object   $db         DbhCompany
 * @param int|null $employeeId handelnder Mitarbeiter
 * @return array{signed:int, failed:int}
 */
function tseSync($db, $employeeId = null): array {
    $result = ['signed' => 0, 'failed' => 0];

    // Billige Vorprüfung ohne Sperre — im Regelfall ist nichts offen. Ohne aktive
    // TSE wird der Abgleich gar nicht erst gerechnet (CASE wertet ihn dann nicht aus).
    $row = $db->getOne(
        "SELECT CASE WHEN EXISTS (SELECT 1 FROM tse_devices WHERE active)
                     THEN tse_pending() ELSE '[]'::jsonb END AS pending"
    );
    if (!$row || $row['pending'] === '[]') return $result;

    $db->beginTransaction();
    try {
        $db->execute("SELECT pg_advisory_xact_lock(hashtext('tse_sync'))");

        // Unter der Sperre neu lesen: eine andere Anfrage war vielleicht schneller
        $row = $db->getOne(
            "SELECT tse_pending() AS pending,
                    (SELECT to_jsonb(d) FROM tse_devices d WHERE d.active) AS device"
        );
        $pending = json_decode($row['pending'] ?? '[]', true) ?: [];
        $device  = json_decode($row['device'] ?? 'null', true);

        if ($pending && $device) {
            $driver = null;
            $error  = null;
            try {
                $driver = tseDriver($device['driver'], $device['config'] ?: [], $device['state'] ?: []);
            } catch (\Throwable $e) {
                $error = $e->getMessage();
            }

            foreach ($pending as $entry) {
                $entry['employee_id'] = $employeeId;
                try {
                    if (!$driver) throw new \RuntimeException($error);
                    $entry += $driver->sign($entry['kasse_id'], $entry['process_type'], $entry['process_data']);
                    $entry['status'] = 'signed';
                    $result['signed']++;
                } catch (\Throwable $e) {
                    $entry['status'] = 'failed';
                    $entry['error']  = mb_substr($e->getMessage(), 0, 200);
                    $result['failed']++;
                }
                $db->getOne("SELECT tse_record(:p::jsonb)", ['p' => json_encode($entry)]);
            }

            if ($driver) {
                $db->execute(
                    "UPDATE tse_devices SET state = :state::jsonb WHERE id = :id",
                    ['state' => json_encode($driver->state() ?: new \stdClass()), 'id' => $device['id']]
                );
            }
        }
        $db->commit();
    } catch (\Throwable $e) {
        $db->rollBack();
        throw $e;
    }

    return $result;
}

/**
 * Abgleich nach einer API-Aktion (aufgerufen vom Dispatcher).
 *
 * Lesende Aktionen buchen nichts und werden übersprungen. Ein Fehler hier darf
 * die bereits beantwortete Aktion nicht stören — er wird protokolliert, und der
 * nächste Abgleich holt den Vorgang nach.
 *
 * @param object $db   DbhCompany
 * @param array  $data Anfragedaten der Aktion
 */
function tseAutoSync($db, array $data): void {
    if (preg_match('/^(get|search|list|load|fetch|check)/i', (string)($data['action'] ?? ''))) return;
    try {
        tseSync($db, mitarbeiterId($data));
    } catch (\Throwable $e) {
        // Schema noch nicht aktualisiert (Funktion fehlt) oder TSE-Fehler
        if (function_exists('writeLog')) writeLog('TSE-Abgleich: ' . $e->getMessage());
    }
}
