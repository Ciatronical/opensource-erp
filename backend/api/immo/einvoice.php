<?php
// backend/api/immo/einvoice.php

/**
 * E-Rechnungs-Eingang der Immoabrechnung (ohne KI)
 *
 * Erkennt strukturierte Rechnungen (ZUGFeRD / Factur-X im PDF, XRechnung als CII- oder UBL-Datei), liest sie mit
 * extractEInvoiceData() (backend/api/faktura/einvoice_reader.php) und gibt die Daten an die SQL-Funktion
 * immo_einvoice_propose (Aktion immoEinvoicePropose). Dort entstehen Kostenbeleg, Preisstand und Ablesungen als
 * Vorschlag; nichts wird ohne Bestätigung übernommen. Es verlässt kein Byte den Server.
 *
 * Einhängestellen: nach jedem Upload (documents.php, immoDocumentUpload ruft ImmoEinvoice::afterUpload) und als eigene
 * Aktion immoEinvoiceRead für bereits abgelegte Dokumente. Der Ablagepfad kommt immer aus der Datenbank.
 */
class ImmoEinvoice {

    /** Obergrenze der Dateigrösse für das Einlesen */
    const MAX_BYTES = 25 * 1048576;

    /**
     * Kommt das Dokument für den E-Rechnungs-Eingang in Frage (Typ und, bei PDF, Anzeichen einer eingebetteten Rechnung)?
     *
     * @param string $mime Erkannter MIME-Typ
     * @param string $content Dateiinhalt
     * @return bool
     */
    public static function isCandidate(string $mime, string $content): bool {
        $mime = strtolower($mime);
        if (strlen($content) > self::MAX_BYTES) {
            return false;
        }
        if (str_contains($mime, 'xml')) {
            return (bool)preg_match('/CrossIndustryInvoice|<(?:\w+:)?(?:Invoice|CreditNote)\b/', substr($content, 0, 200000));
        }
        if ($mime === 'application/pdf') {
            // Der Dateiname der eingebetteten Rechnung und die Metadaten stehen im Klartext
            return (bool)preg_match('/factur-x|zugferd|xrechnung|urn:cen\.eu|CrossIndustryInvoice/i', $content);
        }
        return false;
    }

    /** Zeitgrenze des Hilfsprozesses in Sekunden und Speichergrenze (MB) */
    const READ_TIMEOUT = 30;
    const READ_MEMORY_MB = 192;

    /**
     * Liest die strukturierten Rechnungsdaten in einem eigenen, begrenzten Prozess
     *
     * Die Datei ist fremder Inhalt: eine PDF-Inflate-Bombe oder XML mit Zehntausenden Attributen darf den Arbeitsprozess der
     * Weboberfläche nicht beenden oder blockieren. Deshalb läuft das Lesen in tools/oserp-immo-einvoice-read.php mit
     * Speicher- und Zeitgrenze (Abbruch von aussen). XML mit Dokumenttyp-Deklaration (XXE, Milliarden-Lacher) wird vorher abgelehnt.
     *
     * @param string $content Dateiinhalt
     * @param string $mime    Erkannter MIME-Typ
     * @return array|null Daten im Format von extractEInvoiceData, null wenn keine E-Rechnung
     * @throws ImmoApiFailure IMMO_EINVOICE_REJECTED (Angriffsmuster), IMMO_EINVOICE_UNREADABLE (Absturz, Zeit- oder Speichergrenze)
     */
    public static function read(string $content, string $mime): ?array {
        require_once __DIR__.'/einvoice_guard.php';
        require_once __DIR__.'/../lib/background.php';
        $mime = strtolower($mime);
        $why = ImmoEinvoiceGuard::unsafeXml($content, $mime);
        if ($why !== null) {
            throw new ImmoApiFailure('IMMO_EINVOICE_REJECTED', 'Die XML-Datei enthält unzulässige Konstrukte und wird nicht gelesen', ['reason' => $why]);
        }
        $php = backgroundPhpCli();
        $script = realpath(__DIR__.'/../../../tools/oserp-immo-einvoice-read.php');
        if ($php === '' || $script === false || !function_exists('proc_open')) {
            throw new ImmoApiFailure('IMMO_EINVOICE_UNREADABLE', 'Die E-Rechnung kann auf diesem Server nicht gelesen werden');
        }
        $tmp = tempnam(sys_get_temp_dir(), 'oserp_immo_einv_');
        if ($tmp === false) {
            throw new ImmoApiFailure('IMMO_EINVOICE_UNREADABLE', 'Die E-Rechnung kann nicht zwischengespeichert werden');
        }
        $proc = null;
        try {
            chmod($tmp, 0600);
            file_put_contents($tmp, $content);
            $proc = proc_open(
                [$php, '-d', 'memory_limit='.self::READ_MEMORY_MB.'M', '-d', 'display_errors=0', '-d', 'html_errors=0', '-d', 'allow_url_fopen=0', $script, $mime],
                [0 => ['file', $tmp, 'r'], 1 => ['pipe', 'w'], 2 => ['file', '/dev/null', 'w']],
                $pipes,
                null,
                ['PATH' => '/usr/local/bin:/usr/bin:/bin', 'LANG' => 'C.UTF-8']
            );
            if (!is_resource($proc)) {
                throw new ImmoApiFailure('IMMO_EINVOICE_UNREADABLE', 'Die E-Rechnung kann nicht gelesen werden');
            }
            stream_set_blocking($pipes[1], false);
            $out = '';
            $deadline = microtime(true) + self::READ_TIMEOUT;
            while (true) {
                $chunk = fread($pipes[1], 65536);
                if ($chunk !== false && $chunk !== '') {
                    $out .= $chunk;
                    if (strlen($out) > 8 * 1048576) {
                        break;
                    }
                    continue;
                }
                $st = proc_get_status($proc);
                if (!$st['running']) {
                    $out .= (string)stream_get_contents($pipes[1]);
                    break;
                }
                if (microtime(true) > $deadline) {
                    @proc_terminate($proc, 9);
                    throw new ImmoApiFailure('IMMO_EINVOICE_UNREADABLE', 'Das Lesen der E-Rechnung hat zu lange gedauert und wurde abgebrochen', ['reason' => 'TIMEOUT']);
                }
                usleep(20000);
            }
            @proc_terminate($proc, 9);
            $res = json_decode($out, true);
            if (!is_array($res) || !array_key_exists('ok', $res)) {
                throw new ImmoApiFailure('IMMO_EINVOICE_UNREADABLE', 'Die E-Rechnung ließ sich nicht lesen (Speicher- oder Formatgrenze)', ['reason' => 'CRASH']);
            }
            if ($res['ok'] !== true) {
                $code = (string)($res['code'] ?? 'UNREADABLE');
                throw new ImmoApiFailure(strncmp($code, 'XML_', 4) === 0 ? 'IMMO_EINVOICE_REJECTED' : 'IMMO_EINVOICE_UNREADABLE', 'Die E-Rechnung ließ sich nicht lesen', ['reason' => $code]);
            }
            return is_array($res['data'] ?? null) ? $res['data'] : null;
        } finally {
            if (is_resource($proc)) {
                @proc_close($proc);
            }
            @unlink($tmp);
        }
    }

    /**
     * Gibt die gelesenen Daten an die Datenbank (ImmoApi::call: Recht und Geltungsbereich prüft die SQL-Funktion)
     *
     * @param ApiDatabase $db         Firmen-Datenbank
     * @param int         $documentId Dokument
     * @param array       $data       Daten aus read()
     * @param array       $context    Zuordnungshilfen (supply_contract_id, meter_point_id, building_id)
     * @return array Antwort von immo_einvoice_propose (extraction_id, issues, ...)
     * @throws ImmoApiFailure
     */
    public static function propose($db, int $documentId, array $data, array $context = []): array {
        // nur die Nutzdaten der Rechnung, keine Buchungsvorschläge des Rechnungseingangs
        unset($data['booking_suggestion']);
        $ctx = [];
        foreach (['supply_contract_id', 'meter_point_id', 'building_id'] as $k) {
            if (isset($context[$k]) && filter_var($context[$k], FILTER_VALIDATE_INT) !== false && (int)$context[$k] > 0) {
                $ctx[$k] = (int)$context[$k];
            }
        }
        return ImmoApi::call($db, 'immoEinvoicePropose', ImmoApi::payloadJson([
            'document_id' => $documentId,
            'data'        => $data,
            'context'     => (object)$ctx,
        ]));
    }

    /**
     * Automatischer Versuch nach dem Upload; scheitert nie mit Ausnahme (der Upload ist bereits gelungen)
     *
     * @param ApiDatabase $db         Firmen-Datenbank
     * @param int         $documentId Dokument
     * @param string      $path       Absoluter Pfad der abgelegten Datei (vom Server selbst gesetzt)
     * @param string      $mime       Erkannter MIME-Typ
     * @return array status (proposed | not_einvoice | skipped | error) und je nach Fall extraction_id, issues, code
     */
    public static function afterUpload($db, int $documentId, string $path, string $mime): array {
        try {
            $m = strtolower($mime);
            if ($m !== 'application/pdf' && !str_contains($m, 'xml')) {
                return ['status' => 'not_einvoice'];
            }
            $size = is_file($path) ? (int)filesize($path) : 0;
            if ($size <= 0 || $size > self::MAX_BYTES) {
                return ['status' => 'skipped', 'code' => 'FILE_SIZE'];
            }
            $content = (string)file_get_contents($path);
            if (!self::isCandidate($m, $content)) {
                return ['status' => 'not_einvoice'];
            }
            $data = self::read($content, $m);
            if ($data === null) {
                return ['status' => 'not_einvoice'];
            }
            $res = self::propose($db, $documentId, $data);
            return [
                'status'        => 'proposed',
                'extraction_id' => $res['extraction_id'] ?? null,
                'issues'        => $res['issues'] ?? [],
                'clarifications' => $res['clarifications'] ?? [],
            ];
        } catch (ImmoApiFailure $f) {
            // z. B. kein Leistungszeitraum (IMMO_PARAM): keine Versorgerrechnung, der Mensch entscheidet
            return ['status' => 'error', 'code' => $f->code, 'message' => $f->getMessage()];
        } catch (\Throwable $e) {
            writeLog('immo: E-Rechnung nach Upload nicht gelesen (Dokument '.$documentId.'): '.get_class($e).' '.mb_substr($e->getMessage(), 0, 200), true, DLOG_WRN);
            return ['status' => 'error', 'code' => 'EINVOICE_UNREADABLE', 'message' => 'Die E-Rechnung ließ sich nicht lesen'];
        }
    }
}

/**
 * Liest die E-Rechnung (ZUGFeRD, XRechnung CII oder UBL) eines abgelegten Dokuments und legt einen Vorschlag an
 *
 * Ohne KI und ohne Übermittlung: Die strukturierten Daten stehen in der Datei. Daraus entstehen über die Datenbank
 * Kostenbeleg, Preisstand (Arbeits- und Grundpreis) und Ablesungen als Vorschlag zur Bestätigung; Unklares wird ein
 * Klärungspunkt. Der Pfad kommt aus der Datenbank (immoDocumentFile prüft Recht und Eigentümer und protokolliert den
 * Zugriff); der Aufrufer sendet nie einen Pfad. Ist das Dokument keine E-Rechnung, ist die Antwort
 * {einvoice: false, reason: NOT_EINVOICE}. Nur Zuordnungshilfen werden aus dem Aufruf übernommen.
 *
 * @param int $data['document_id'] Dokument
 * @param int $data['supply_contract_id'] Zuordnung zum Liefervertrag (optional)
 * @param int $data['meter_point_id'] Zuordnung zur Messstelle (optional)
 * @param int $data['building_id'] Zuordnung zum Haus (optional)
 * @testdata {"document_id": 1}
 */
function immoEinvoiceRead($data) {
    try {
        $id = filter_var($data['document_id'] ?? null, FILTER_VALIDATE_INT);
        if ($id === false || $id <= 0) {
            throw new ImmoApiFailure('IMMO_BAD_REQUEST', 'document_id fehlt oder ist ungültig');
        }
        $db  = ImmoApi::db();
        $res = ImmoApi::call($db, 'immoDocumentFile', ImmoApi::payloadJson(['document_id' => $id, 'access' => 'view']));
        $doc = (isset($res['document']) && is_array($res['document'])) ? $res['document'] : $res;

        require_once __DIR__.'/../customer_vendor/filemanager.php';
        $path = ImmoFiles::resolve((string)($doc['stored_path'] ?? ''));
        if ($path === null) {
            throw new ImmoApiFailure('IMMO_FILE_MISSING', 'Die Datei des Dokuments ist nicht vorhanden');
        }
        if ((int)filesize($path) > ImmoEinvoice::MAX_BYTES) {
            throw new ImmoApiFailure('IMMO_FILE_TOO_LARGE', 'Die Datei ist zu gross für das Einlesen');
        }
        $hash = strtolower((string)($doc['file_hash'] ?? ''));
        if ($hash !== '' && !hash_equals($hash, (string)hash_file('sha256', $path))) {
            throw new ImmoApiFailure('IMMO_FILE_CORRUPT', 'Die Datei stimmt nicht mit ihrer Prüfsumme überein');
        }
        $mime = (string)((new finfo(FILEINFO_MIME_TYPE))->file($path) ?: '');
        $content = (string)file_get_contents($path);
        $parsed = ImmoEinvoice::isCandidate($mime, $content) ? ImmoEinvoice::read($content, $mime) : null;
        if ($parsed === null) {
            resultInfo(true, '', ['results' => ['einvoice' => false, 'reason' => 'NOT_EINVOICE']]);
            return;
        }
        $out = ImmoEinvoice::propose($db, $id, $parsed, [
            'supply_contract_id' => $data['supply_contract_id'] ?? null,
            'meter_point_id'     => $data['meter_point_id'] ?? null,
            'building_id'        => $data['building_id'] ?? null,
        ]);
        resultInfo(true, '', ['results' => ['einvoice' => true] + $out]);
    } catch (ImmoApiFailure $f) {
        ImmoApi::fail($f);
    }
}
