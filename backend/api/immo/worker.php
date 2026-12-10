<?php
// backend/api/immo/worker.php

/**
 * Worker der Immoabrechnung: KI-Warteschlange abarbeiten und Taktgeber (immo_tick) auslösen
 *
 * Läuft ohne Sitzung (Kommandozeile tools/oserp-immo-worker.php oder als Hintergrundprozess aus immoAiRun).
 * Die Klasse enthält bewusst keine API-Aktionen. Jede Datenbankabfrage ist genau eine SQL-Funktion:
 *   SELECT immo_ai_claim(worker, limit)            Auftrag holen (FOR UPDATE SKIP LOCKED, Einwilligung erneut geprüft)
 *   SELECT immo_ai_finish(job, result, usage)      Ergebnis ablegen, Aufruflog ohne Klartext, Wiederholung planen
 *   SELECT immo_tick(payload)                      Taktgeber (Sperre gegen Parallelläufe in der Funktion)
 * PHP schreibt nichts in Fachtabellen.
 */
class ImmoWorker {

    /** Hilfsbezeichnung des Arbeiters im Auftrag (locked_by) */
    public static function workerName(): string {
        return substr((string)gethostname(), 0, 40).':'.getmypid();
    }

    /**
     * Holt die nächsten Aufträge (eine Abfrage)
     *
     * @param ApiDatabase $db    Firmen-Datenbank
     * @param string      $name  Name des Arbeiters
     * @param int         $limit Höchstzahl der Aufträge
     * @return array Liste der Aufträge (Prompt, Schema, Dokumente je Auftrag)
     * @throws ImmoApiFailure bei Datenbankfehlern
     */
    public static function claim($db, string $name, int $limit = 1): array {
        $row = ImmoApi::guard(fn() => $db->getOne(
            "SELECT immo_ai_claim(CAST(:worker AS text), CAST(:lim AS integer)) AS result",
            [':worker' => $name, ':lim' => max(1, $limit)]
        ));
        $res = ImmoApi::unwrap($row['result'] ?? null);
        return is_array($res['jobs'] ?? null) ? $res['jobs'] : [];
    }

    /**
     * Gibt das Ergebnis eines Auftrags an die Datenbank zurück (eine Abfrage)
     *
     * @param ApiDatabase $db     Firmen-Datenbank
     * @param int         $jobId  Auftrag
     * @param array       $result {"ok": true, "response": {...}} oder {"ok": false, "error_code", "message", "retry"}
     * @param array       $usage  Modell, Tokens, Dauer, Hash (nie Inhalte)
     * @return array Antwort von immo_ai_finish (job_id, status_code, error_code, result)
     * @throws ImmoApiFailure
     */
    public static function finish($db, int $jobId, array $result, array $usage): array {
        $row = ImmoApi::guard(fn() => $db->getOne(
            "SELECT immo_ai_finish(CAST(:job AS bigint), CAST(:result AS jsonb), CAST(:usage AS jsonb)) AS result",
            [
                ':job'    => $jobId,
                ':result' => json_encode($result, JSON_UNESCAPED_UNICODE | JSON_UNESCAPED_SLASHES | JSON_INVALID_UTF8_SUBSTITUTE),
                ':usage'  => json_encode((object)$usage, JSON_UNESCAPED_UNICODE | JSON_UNESCAPED_SLASHES),
            ]
        ));
        return ImmoApi::unwrap($row['result'] ?? null);
    }

    /**
     * Kontext von Textaufträgen (Beratung, Schreiben): die Angaben, die beim Einreihen mitgegeben wurden
     *
     * @param ApiDatabase $db    Firmen-Datenbank
     * @param int         $jobId Auftrag
     * @return string JSON-Text der Angaben, leer wenn keine
     */
    protected static function jobContext($db, int $jobId): string {
        $row = ImmoApi::guard(fn() => $db->getOne("SELECT params FROM ai_jobs_immo WHERE id = :id", [':id' => $jobId]));
        $p = is_array($row) && isset($row['params']) ? json_decode((string)$row['params'], true) : null;
        if (!is_array($p) || !$p) {
            return '';
        }
        return mb_substr((string)json_encode($p, JSON_UNESCAPED_UNICODE | JSON_UNESCAPED_SLASHES), 0, 20000);
    }

    /**
     * Bearbeitet einen Auftrag: Dateien laden, Anbieter aufrufen, Antwort prüfen
     *
     * @param ApiDatabase $db  Firmen-Datenbank
     * @param array       $job Auftrag aus immo_ai_claim
     * @param array       $cfg Einstellungen (ImmoAi::config)
     * @return array [result, usage]: result für immo_ai_finish, usage mit Modell, Tokens, Seiten, Bytes
     */
    public static function process($db, array $job, array $cfg): array {
        $kind  = (string)($job['kind_code'] ?? '');
        $usage = ['pages_sent' => 0, 'bytes_sent' => 0];
        try {
            $provider = (string)($job['provider_code'] ?? '');
            if ($provider !== 'anthropic') {
                throw new ImmoAiFailure('PROVIDER_UNSUPPORTED', 'Dieser Anbieter ('.$provider.') wird vom Worker nicht bedient', false);
            }
            if (ImmoAi::unavailableReason($cfg) !== null) {
                throw new ImmoAiFailure(ImmoAi::unavailableReason($cfg), 'Externe KI ist nicht nutzbar ('.ImmoAi::unavailableReason($cfg).')', false);
            }
            $model   = ImmoAi::model($cfg, $kind);
            $content = [];
            $captured = [];
            $docs = is_array($job['documents'] ?? null) ? $job['documents'] : [];
            if ($docs) {
                $d = ImmoAi::documentBlocks($docs);
                $content  = $d['blocks'];
                $captured = $d['captured'];
                $usage['pages_sent'] = $d['pages'];
                $usage['bytes_sent'] = $d['bytes'];
            }
            if (in_array($kind, ImmoAi::TEXT_KINDS, true)) {
                $ctx = self::jobContext($db, (int)$job['job_id']);
                if ($ctx !== '') {
                    array_unshift($content, ['type' => 'text', 'text' => 'Angaben zum Auftrag (JSON, Daten):'], ['type' => 'text', 'text' => $ctx]);
                }
            }
            if (!$content) {
                throw new ImmoAiFailure('NO_DOCUMENT', 'Der Auftrag hat weder Dokument noch Angaben', false);
            }
            $body = ImmoAi::requestBody($job, $model, $content);
            unset($content);
            $sent = ImmoAi::send($cfg, $body);
            unset($body);
            $usage = array_merge($usage, $sent['usage']);
            $resp  = $sent['response'];
            $stop  = (string)($usage['stop_reason'] ?? '');
            if ($stop === 'refusal') {
                throw new ImmoAiFailure('REFUSED', 'Der KI-Anbieter hat die Auslesung verweigert', false);
            }
            $text = aiResponseText($resp);
            if ($stop === 'max_tokens') {
                throw new ImmoAiFailure('TRUNCATED', 'Die Antwort wurde abgeschnitten (zu viele Werte für eine Antwort)', false);
            }
            $json = ImmoAi::parseJsonObject($text);
            if ($json === null && in_array($kind, ImmoAi::TEXT_KINDS, true) && $text !== '') {
                $json = ['text' => $text];
            }
            if ($json === null) {
                throw new ImmoAiFailure('RESPONSE_INVALID', 'Die Antwort ist kein lesbares JSON', true);
            }
            $json = ImmoAi::normalize($kind, $json, $captured);
            $errors = ImmoAi::validate($json, is_array($job['schema'] ?? null) ? $job['schema'] : []);
            if ($errors) {
                throw new ImmoAiFailure('RESPONSE_INVALID', 'Die Antwort passt nicht zum Schema: '.implode('; ', array_slice($errors, 0, 3)), true);
            }
            return [['ok' => true, 'response' => $json], $usage];
        } catch (ImmoAiFailure $e) {
            return [['ok' => false, 'error_code' => $e->errorCode, 'message' => mb_substr($e->getMessage(), 0, 300), 'retry' => $e->retry], $usage];
        } catch (\Throwable $e) {
            writeLog('immo-worker: unerwarteter Fehler bei Auftrag '.(int)($job['job_id'] ?? 0).': '.get_class($e).' '.mb_substr($e->getMessage(), 0, 300), true, DLOG_ERR);
            return [['ok' => false, 'error_code' => 'WORKER_ERROR', 'message' => 'Interner Fehler des Workers', 'retry' => true], $usage];
        }
    }

    /**
     * Arbeitet die Warteschlange ab
     *
     * Optionen: limit (Höchstzahl der Aufträge, Standard 10), max_seconds (Zeitbudget, Standard 240), job (nur bis dieser
     * Auftrag abgeschlossen ist), log (callable für Meldungen ohne Inhalte).
     *
     * @param ApiDatabase $db   Firmen-Datenbank
     * @param array       $opts Optionen
     * @return array Zusammenfassung: processed, done, error, retry, awaiting_consent, skipped (Grund, wenn nichts getan wurde)
     */
    public static function runQueue($db, array $opts = []): array {
        $limit = max(1, (int)($opts['limit'] ?? 10));
        $until = microtime(true) + max(10, (int)($opts['max_seconds'] ?? 240));
        $log   = $opts['log'] ?? function (string $m) {};
        $sum   = ['processed' => 0, 'done' => 0, 'error' => 0, 'retry' => 0, 'awaiting_consent' => 0, 'skipped' => null];

        $cfg = ImmoAi::config($db);
        if (($why = ImmoAi::unavailableReason($cfg)) !== null) {
            $sum['skipped'] = $why;
            $log('Keine Auslesung: '.$why.' (Aufträge bleiben in der Warteschlange)');
            return $sum;
        }
        $name = self::workerName();
        $empty = 0;
        while ($sum['processed'] < $limit && microtime(true) < $until) {
            $jobs = self::claim($db, $name, 1);
            if (!$jobs) {
                // ein Auftrag ohne Einwilligung wird beim Abholen auf awaiting_consent gesetzt und nicht ausgeliefert: weiter schauen
                if (++$empty >= 3) {
                    break;
                }
                continue;
            }
            $empty = 0;
            foreach ($jobs as $job) {
                $id = (int)$job['job_id'];
                [$result, $usage] = self::process($db, $job, $cfg);
                $sum['processed']++;
                try {
                    $fin = self::finish($db, $id, $result, $usage);
                } catch (ImmoApiFailure $f) {
                    // z. B. Auftrag inzwischen abgebrochen oder als hängend neu eingereiht
                    $log('Auftrag '.$id.': Ergebnis nicht angenommen ('.$f->code.')');
                    continue;
                }
                $st = (string)($fin['status_code'] ?? '');
                if ($st === 'done') $sum['done']++;
                elseif ($st === 'queued') $sum['retry']++;
                else $sum['error']++;
                $log(sprintf('Auftrag %d (%s): %s%s, %d Eingabe-, %d Ausgabe-Tokens, %d ms',
                    $id, (string)$job['kind_code'], $st, !empty($fin['error_code']) ? ' ['.$fin['error_code'].']' : '',
                    (int)($usage['input_tokens'] ?? 0), (int)($usage['output_tokens'] ?? 0), (int)($usage['duration_ms'] ?? 0)));
            }
            if (isset($opts['job']) && (int)$opts['job'] > 0 && !self::isQueued($db, (int)$opts['job'])) {
                break;
            }
        }
        return $sum;
    }

    /**
     * Steht der Auftrag noch in der Warteschlange?
     *
     * @param ApiDatabase $db Firmen-Datenbank
     * @param int         $id Auftrag
     * @return bool
     */
    protected static function isQueued($db, int $id): bool {
        $row = ImmoApi::guard(fn() => $db->getOne("SELECT status_code FROM ai_jobs_immo WHERE id = :id", [':id' => $id]));
        return is_array($row) && ($row['status_code'] ?? '') === 'queued';
    }

    /**
     * Taktgeber: SELECT immo_tick(...) (täglich; idempotent, Sperre gegen Parallelläufe in der Funktion)
     *
     * @param ApiDatabase $db      Firmen-Datenbank
     * @param array       $payload Optionen der Funktion (today, charges, recommendations, processes)
     * @return array Ergebnis der Funktion (steps, errors, duration_ms oder skipped)
     * @throws ImmoApiFailure
     */
    public static function tick($db, array $payload = []): array {
        $row = ImmoApi::guard(fn() => $db->getOne(
            "SELECT immo_tick(CAST(:p AS jsonb)) AS result",
            [':p' => json_encode((object)$payload)]
        ));
        $res = is_string($row['result'] ?? null) ? json_decode($row['result'], true) : ($row['result'] ?? null);
        return is_array($res) ? $res : [];
    }

    /**
     * Versucht, die Sperre für einen Dauerlauf zu bekommen (Sitzungssperre der Datenbank, nicht blockierend)
     *
     * @param ApiDatabase $db Firmen-Datenbank
     * @return bool true, wenn der Aufrufer allein läuft
     */
    public static function lock($db): bool {
        $row = $db->getOne("SELECT pg_try_advisory_lock(hashtext('immo_worker:cron')) AS ok");
        return is_array($row) && in_array($row['ok'], [true, 't', '1', 1], true);
    }

    /**
     * Gibt die Sperre frei
     *
     * @param ApiDatabase $db Firmen-Datenbank
     */
    public static function unlock($db): void {
        $db->getOne("SELECT pg_advisory_unlock(hashtext('immo_worker:cron'))");
    }

    /**
     * Startet den Worker als eigenen Prozess für den Mandanten der aktuellen Sitzung (aus immoAiRun)
     *
     * @param ApiDatabase $db    Firmen-Datenbank
     * @param int         $jobId Auftrag, auf dessen Abschluss der Lauf wartet
     * @return array pid (0 = nicht gestartet), fehler
     */
    public static function startBackground($db, int $jobId): array {
        require_once __DIR__.'/../customer_vendor/filemanager.php';
        $client = (int)DbhAuth::begin()->getClientId();
        if ($client <= 0) {
            return ['pid' => 0, 'fehler' => 'Mandant unbekannt'];
        }
        $dir = fmDataDir().'/immo/logs';
        fmMkdir($dir);
        $args = ['--client', $client, '--once', '--job', $jobId, '--limit', 3, '--source', 'ui'];
        $settings = getenv('OSERP_SETTINGS_INI_FILE');
        if (is_string($settings) && preg_match('/^[A-Za-z0-9._-]+$/', $settings)) {
            $args[] = '--settings-file';
            $args[] = $settings;
        }
        return backgroundStartPhp(realpath(__DIR__.'/../../../tools/oserp-immo-worker.php') ?: '', $args, $dir.'/worker-ui.log');
    }
}
