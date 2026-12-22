<?php
// backend/api/demo/demo.php
require_once __DIR__.'/../lib/platform.php';

/**
 * Setzt die Demo-Datenbank auf den Ausgangszustand zurück
 *
 * Stellt den pg_dump-Snapshot wieder her, den der Web-Container beim Start
 * anlegt und den ./scripts/docker.sh demo-reseed erneuert, und löscht alle
 * aktiven Sessions.
 *
 * Alles läuft in einer einzigen Transaktion und bricht beim ersten Fehler ab:
 * Entweder ist die Datenbank danach vollständig auf dem Stand des Snapshots,
 * oder sie bleibt, wie sie war. Ohne das liefe psql nach einem Fehler weiter —
 * Tabellen, die sich nicht löschen ließen, bekämen ihre Zeilen ein zweites
 * Mal, und der Aufruf meldete trotzdem Erfolg.
 *
 * Vor dem Snapshot wird das Schema public entfernt und leer neu angelegt. Der
 * Snapshot löscht nur, was er selbst kennt: Schaltet ein Besucher eine
 * Erweiterung ein, legt das Schema-Update Tabellen mit Fremdschlüsseln auf
 * bestehende Tabellen an, und an denen scheiterte das Löschen. Besitzer und
 * Rechte des Schemas entsprechen danach wieder dem PostgreSQL-Standard, damit
 * ein späterer pg_dump das Schema nicht als abweichend mitsichert.
 *
 * @param array $data Eingabedaten (wird nicht verwendet)
 * @testdata {}
 */
function resetDemo($data) {
    if (!defined('DEMO_MODE') || !DEMO_MODE) {
        resultInfo(false, 'DEMO_NOT_ENABLED', 'Demo-Modus ist nicht aktiviert');
        return;
    }

    $snapshotFile = __DIR__ . '/../../data/demo_snapshot.sql';
    if (!file_exists($snapshotFile)) {
        resultInfo(false, 'SNAPSHOT_NOT_FOUND', 'Demo-Snapshot nicht gefunden');
        return;
    }

    $dbHost = DB_HOST;
    $dbUser = DB_AUTH_USER;
    $dbPass = DB_AUTH_PASS;
    $dbName = DEMO_COMPANY_DB;

    if (empty($dbName)) {
        resultInfo(false, 'CONFIG_ERROR', 'Demo company_db nicht konfiguriert');
        return;
    }

    // Schema public leeren, in derselben Transaktion wie der Snapshot,
    // danach die Company-DB aus dem Snapshot wiederherstellen
    $lauf = Platform::psql(
        ['host' => $dbHost, 'port' => defined('DB_PORT') ? DB_PORT : '5432', 'user' => $dbUser, 'pass' => $dbPass, 'dbname' => $dbName],
        [
            'args' => ['-X', '-q', '-v', 'ON_ERROR_STOP=1', '--single-transaction'],
            'commands' => [
                'DROP SCHEMA public CASCADE',
                'CREATE SCHEMA public',
                'ALTER SCHEMA public OWNER TO pg_database_owner',
                'GRANT USAGE ON SCHEMA public TO PUBLIC',
            ],
            'file' => $snapshotFile,
        ]
    );
    $output = $lauf['lines'];
    $returnCode = $lauf['code'];

    if ($returnCode !== 0) {
        // Die Fehlermeldung steht am Ende; davor stehen nur NOTICE-Zeilen
        writeLog('Demo-Reset fehlgeschlagen, Datenbank unverändert: '.implode(' | ', array_slice($output, -5)), true, DLOG_ERR);
        resultInfo(false, 'RESET_FAILED', 'Datenbank-Reset fehlgeschlagen');
        return;
    }

    // Alle Sessions löschen (alle Benutzer werden abgemeldet)
    $auth = DbhAuth::begin();
    $auth->execute("DELETE FROM auth.session_oserp", []);

    writeLog('Demo-Datenbank aus dem Snapshot zurückgesetzt', true, DLOG_INF);
    resultInfo(true, 'DEMO_RESET_SUCCESS');
}
