<?php
// backend/api/scheduled/scheduled.php
//
// Später senden — eine Nachricht planen statt sofort senden.
//
// Grundsätze:
//   * Kein zweiter Versandweg: Geplant werden die Aufrufdaten der vorhandenen
//     Sendefunktion des Kanals (SCHEDULED_CHANNELS). Zum Zeitpunkt ruft der
//     Hintergrunddienst backend/cli/scheduled-messages.php genau diese
//     Funktion auf — mit Journal, Kopie im Gesendet-Ordner, 24-Stunden-Fenster
//     und SMS-Ausweiche wie beim Senden von Hand.
//   * Im Namen des Planenden: Mitarbeiter und Postfach stehen am Eintrag und
//     gelten beim Versand, auch wenn dann niemand angemeldet ist.
//   * Nie doppelt: Ein Eintrag wird vor dem Senden auf „sending" gestellt.
//     Bricht der Versand mittendrin ab, wird er nicht wiederholt, sondern als
//     gescheitert gemeldet — ob die Nachricht noch hinausging, ist dann offen.
//   * Jeder sieht und ändert nur seine eigenen geplanten Nachrichten.
//   * Kosten: Eine geplante SMS kostet wie eine sofort gesendete; abgerechnet
//     wird beim Versand.
//
// Tabelle: scheduled_messages (backend/upstall/crm/company_schema.sql).

/** Kanal → Sendefunktion (bekommt payload als $data) */
const SCHEDULED_CHANNELS = [
    'email'             => 'sendEmail',
    'whatsapp'          => 'sendWhatsAppMessage',       // Text
    'whatsapp_file'     => 'sendWhatsAppChatDocument',  // Datei im Chat, mit oder ohne Begleittext
    'whatsapp_document' => 'sendWhatsAppDocument',      // Beleg-PDF mit genehmigter Vorlage (Faktura)
    'sms'               => 'sendSms',                   // Text, optional mit Datei (geht als Link mit)
    'sms_document'      => 'sendSmsDocument',           // Beleg-PDF als Link (Faktura)
    'telegram'          => 'sendTelegram',              // Text, optional mit Datei
];

/** Ein Versand, der so lange auf „sending" steht, gilt als abgebrochen */
const SCHEDULED_STALE_MINUTES = 15;

/** Spalten einer geplanten Nachricht für die Oberfläche (ohne Anhänge und HTML) */
const SCHEDULED_ROW_JSON = <<<SQL
    jsonb_build_object(
        'id', s.id, 'channel', s.channel, 'send_at', s.send_at, 'status', s.status,
        'recipient', s.recipient, 'subject', s.subject,
        'preview', left(COALESCE(s.payload->>'message', s.payload->>'body_text', ''), 600),
        'attachments', CASE WHEN s.channel <> 'email' THEN CASE WHEN COALESCE(s.payload->>'filename', '') <> '' THEN jsonb_build_array(s.payload->>'filename') ELSE '[]'::jsonb END
                            ELSE COALESCE((SELECT jsonb_agg(a->>'filename') FROM jsonb_array_elements(
                                CASE WHEN jsonb_typeof(s.payload->'attachments') = 'array' THEN s.payload->'attachments' ELSE '[]'::jsonb END) a), '[]'::jsonb) END,
        'error', s.error, 'sent_at', s.sent_at, 'itime', s.itime, 'attempts', s.attempts,
        -- WhatsApp: Ist das kostenlose 24-Stunden-Fenster zum Sendezeitpunkt noch offen?
        'whatsapp_window', CASE WHEN s.channel IN ('whatsapp', 'whatsapp_file') THEN EXISTS (
            SELECT 1 FROM whatsapp_messages w
            WHERE w.direction = 'I' AND w.itime > s.send_at - interval '24 hours'
              AND regexp_replace(w.phone_number, '\D', '', 'g') = scheduled_phone_digits(s.payload->>'to')) END
    )
SQL;

/**
 * Nachricht planen: Sie wird zum gewählten Zeitpunkt über die Sendefunktion
 * des Kanals verschickt — im Namen des angemeldeten Mitarbeiters.
 *
 * @param string $data['channel'] email | whatsapp | whatsapp_file | whatsapp_document | sms | sms_document | telegram
 * @param string $data['send_at'] Sendezeitpunkt (ISO 8601 mit Zeitzone)
 * @param array  $data['payload'] Aufrufdaten der Sendefunktion des Kanals (SCHEDULED_CHANNELS)
 * @testdata {"channel": "whatsapp", "send_at": "2030-01-01T08:00:00+01:00", "payload": {"to": "+491234567890", "message": "Ihr Fahrzeug ist fertig.", "customer_id": 0}}
 */
function scheduleMessage($data) {
    $channel = (string)($data['channel'] ?? '');
    $payload = is_array($data['payload'] ?? null) ? $data['payload'] : [];
    if (!isset(SCHEDULED_CHANNELS[$channel])) {
        resultInfo(false, 'SCHEDULED_CHANNEL_UNKNOWN', 'Dieser Kanal lässt sich nicht planen');
        return;
    }
    unset($payload['action']);
    // Der Mitarbeiter kommt aus der Sitzung, nie aus dem Aufruf
    unset($payload['employee_id']);

    $row = DbhCompany::begin()->getOne(<<<SQL
        WITH input AS (
            SELECT CAST(:payload AS jsonb) AS p, CAST(nullif(:send_at, '') AS timestamptz) AS send_at,
                   nullif(current_setting('oserp.employee_id', true), '')::integer AS employee_id
        ), checked AS (
            SELECT i.*,
                   CASE WHEN :channel = 'email' THEN
                            CASE WHEN jsonb_typeof(i.p->'to') = 'array'
                                 THEN (SELECT string_agg(COALESCE(e->>'email', e#>>'{}'), ', ') FROM jsonb_array_elements(i.p->'to') e)
                                 ELSE i.p->>'to' END
                        -- Messenger: Name des Kunden (aus dem Aufruf, sonst aus dem Stamm) vor dem Ziel
                        ELSE concat_ws(' · ',
                                COALESCE(nullif(btrim(i.p->>'customer_name'), ''),
                                         (SELECT c.name FROM customer c WHERE c.id::text = i.p->>'customer_id'),
                                         (SELECT v.name FROM vendor v WHERE v.id::text = i.p->>'customer_id')),
                                CASE WHEN :channel = 'telegram' THEN 'Telegram' ELSE nullif(btrim(i.p->>'to'), '') END) END AS recipient,
                   -- Ziel, ohne das nichts hinausgehen kann: Rufnummer bzw. Telegram-Chat (oder der verknüpfte Kunde)
                   CASE WHEN :channel = 'email' THEN 'x'
                        WHEN :channel = 'telegram' THEN COALESCE(nullif(btrim(i.p->>'chat_id'), ''), nullif(nullif(i.p->>'customer_id', '0'), ''))
                        ELSE i.p->>'to' END AS phone,
                   CASE WHEN :channel = 'email' THEN i.p->>'subject'
                        -- Messenger: Dateiname (falls eine Datei mitgeht), dahinter der Text
                        ELSE left(concat_ws(' · ', nullif(btrim(i.p->>'filename'), ''),
                                            nullif(regexp_replace(COALESCE(i.p->>'message', ''), '\s+', ' ', 'g'), '')), 160) END AS subject
            FROM input i
        ), error AS (
            SELECT CASE
                WHEN c.send_at IS NULL OR c.send_at < now() - interval '1 minute' THEN 'SCHEDULED_TIME_PAST'
                WHEN c.send_at > now() + interval '1 year' THEN 'SCHEDULED_TIME_FAR'
                WHEN COALESCE(btrim(c.recipient), '') = '' OR COALESCE(btrim(c.phone), '') = '' THEN 'SCHEDULED_NO_RECIPIENT'
                WHEN :channel = 'whatsapp' AND COALESCE(btrim(c.p->>'message'), '') = '' THEN 'SCHEDULED_EMPTY'
                WHEN :channel IN ('whatsapp_file', 'whatsapp_document', 'sms_document') AND COALESCE(c.p->>'document_base64', '') = '' THEN 'SCHEDULED_EMPTY'
                WHEN :channel IN ('sms', 'telegram') AND COALESCE(btrim(c.p->>'message'), '') = '' AND COALESCE(c.p->>'document_base64', '') = '' THEN 'SCHEDULED_EMPTY'
                WHEN :channel = 'whatsapp_document' AND COALESCE(c.p->>'template_id', '') IN ('', '0') THEN 'SCHEDULED_EMPTY'
                WHEN :channel = 'email' AND COALESCE(c.p->>'subject', '') = '' AND COALESCE(c.p->>'body_html', '') = ''
                     AND COALESCE(c.p->>'body_text', '') = '' THEN 'SCHEDULED_EMPTY'
            END AS code FROM checked c
        ), ins AS (
            INSERT INTO scheduled_messages (channel, send_at, recipient, subject, payload, employee_id)
            SELECT :channel, c.send_at, c.recipient, c.subject,
                   c.p || jsonb_build_object('employee_id', c.employee_id), c.employee_id
            FROM checked c, error e WHERE e.code IS NULL
            RETURNING *
        )
        SELECT (SELECT code FROM error) AS code,
               (SELECT row_to_json(x) FROM (SELECT s.id, s.channel, s.send_at, s.recipient, s.subject,
                    CASE WHEN s.channel IN ('whatsapp', 'whatsapp_file') THEN EXISTS (
                        SELECT 1 FROM whatsapp_messages w
                        WHERE w.direction = 'I' AND w.itime > s.send_at - interval '24 hours'
                          AND regexp_replace(w.phone_number, '\D', '', 'g') = scheduled_phone_digits(s.payload->>'to')) END AS whatsapp_window
                    FROM ins s) x) AS message
    SQL, [':channel' => $channel, ':send_at' => (string)($data['send_at'] ?? ''), ':payload' => json_encode($payload)]);

    if (!empty($row['code'])) {
        resultInfo(false, $row['code'], [
            'SCHEDULED_TIME_PAST'    => 'Der Sendezeitpunkt liegt in der Vergangenheit',
            'SCHEDULED_TIME_FAR'     => 'Der Sendezeitpunkt liegt mehr als ein Jahr in der Zukunft',
            'SCHEDULED_NO_RECIPIENT' => 'Kein Empfänger angegeben',
            'SCHEDULED_EMPTY'        => 'Die Nachricht ist leer',
        ][$row['code']] ?? $row['code']);
        return;
    }
    scheduledNotify(DbhCompany::begin(), 0, 'pending');
    resultInfo(true, '', json_decode($row['message'], true));
}

/**
 * Eigene geplante Nachrichten: wartende und gescheiterte, dazu die in den
 * letzten 30 Tagen gesendeten und stornierten
 *
 * @testdata {}
 */
function getScheduledMessages($data) {
    $rowJson = SCHEDULED_ROW_JSON;
    $row = DbhCompany::begin()->getOne(<<<SQL
        SELECT COALESCE(jsonb_agg({$rowJson} ORDER BY
                   CASE s.status WHEN 'failed' THEN 0 WHEN 'sending' THEN 1 WHEN 'pending' THEN 1 ELSE 2 END,
                   CASE WHEN s.status IN ('pending', 'sending', 'failed') THEN s.send_at END,
                   COALESCE(s.sent_at, s.mtime, s.send_at) DESC), '[]'::jsonb) AS results
        FROM scheduled_messages s
        WHERE s.employee_id = nullif(current_setting('oserp.employee_id', true), '')::integer
          AND (s.status IN ('pending', 'sending', 'failed') OR COALESCE(s.sent_at, s.mtime, s.send_at) > now() - interval '30 days')
    SQL);
    resultInfo(true, '', ['results' => json_decode($row['results'] ?? '[]', true)]);
}

/**
 * Eigene wartende und gescheiterte geplante Nachrichten in Kurzform — für den
 * Knopf „Geplant" und die Meldungen, wenn eine gesendet wurde oder scheiterte
 *
 * @testdata {}
 */
function getScheduledNotices($data) {
    $row = DbhCompany::begin()->getOne(<<<SQL
        SELECT COALESCE(jsonb_agg(jsonb_build_object('id', s.id, 'channel', s.channel, 'recipient', s.recipient,
                        'send_at', s.send_at) ORDER BY s.send_at)
                   FILTER (WHERE s.status IN ('pending', 'sending')), '[]'::jsonb) AS pending,
               COALESCE(jsonb_agg(jsonb_build_object('id', s.id, 'channel', s.channel, 'recipient', s.recipient,
                        'subject', s.subject, 'error', s.error, 'send_at', s.send_at) ORDER BY s.mtime DESC)
                   FILTER (WHERE s.status = 'failed'), '[]'::jsonb) AS failed
        FROM scheduled_messages s
        WHERE s.employee_id = nullif(current_setting('oserp.employee_id', true), '')::integer
          AND s.status IN ('pending', 'sending', 'failed')
    SQL);
    resultInfo(true, '', ['pending' => json_decode($row['pending'] ?? '[]', true), 'failed' => json_decode($row['failed'] ?? '[]', true)]);
}

/**
 * Geplante Nachricht ändern: neuer Zeitpunkt (auch für eine gescheiterte —
 * sie wartet dann wieder), sofort senden oder stornieren. Bei den Messengern
 * (WhatsApp, SMS, Telegram) lässt sich auch der Text ändern.
 *
 * @param int    $data['id'] Geplante Nachricht
 * @param string $data['mode'] time | now | cancel | text
 * @param string $data['send_at'] Neuer Sendezeitpunkt (mode = time)
 * @param string $data['message'] Neuer Text (mode = text, nur Messenger)
 * @testdata {"id": 1, "mode": "cancel"}
 */
function updateScheduledMessage($data) {
    $mode = (string)($data['mode'] ?? '');
    if (!in_array($mode, ['time', 'now', 'cancel', 'text'], true)) {
        resultInfo(false, 'SCHEDULED_MODE_UNKNOWN', 'Unbekannte Änderung');
        return;
    }
    $row = DbhCompany::begin()->getOne(<<<SQL
        WITH input AS (
            SELECT CASE :mode WHEN 'time' THEN CAST(nullif(:send_at, '') AS timestamptz) WHEN 'now' THEN now() END AS send_at
        ), up AS (
            UPDATE scheduled_messages s
            SET status   = CASE WHEN :mode = 'cancel' THEN 'cancelled' WHEN :mode = 'text' THEN s.status ELSE 'pending' END,
                send_at  = COALESCE(i.send_at, s.send_at),
                error    = CASE WHEN :mode IN ('time', 'now') THEN NULL ELSE s.error END,
                payload  = CASE WHEN :mode = 'text' THEN s.payload || jsonb_build_object('message', CAST(:message AS text)) ELSE s.payload END,
                subject  = CASE WHEN :mode = 'text' THEN left(concat_ws(' · ', nullif(btrim(s.payload->>'filename'), ''),
                                    regexp_replace(CAST(:message AS text), '\s+', ' ', 'g')), 160) ELSE s.subject END,
                mtime    = now()
            FROM input i
            WHERE s.id = :id
              AND s.employee_id = nullif(current_setting('oserp.employee_id', true), '')::integer
              AND s.status IN ('pending', 'failed')
              AND (:mode <> 'time' OR i.send_at > now() - interval '1 minute')
              AND (:mode <> 'text' OR (s.channel NOT IN ('email', 'whatsapp_document') AND s.status = 'pending' AND btrim(CAST(:message AS text)) <> ''))
            RETURNING s.id, s.status, s.send_at
        )
        SELECT (SELECT row_to_json(up) FROM up) AS message
    SQL, [':mode' => $mode, ':id' => intval($data['id'] ?? 0), ':send_at' => (string)($data['send_at'] ?? ''),
          ':message' => (string)($data['message'] ?? '')]);

    if (empty($row['message'])) {
        resultInfo(false, 'SCHEDULED_NOT_CHANGEABLE', 'Diese Nachricht lässt sich nicht mehr ändern — sie ist schon gesendet oder storniert, oder der Zeitpunkt liegt in der Vergangenheit');
        return;
    }
    scheduledNotify(DbhCompany::begin(), intval($data['id'] ?? 0), 'changed');
    resultInfo(true, '', json_decode($row['message'], true));
}

/**
 * Änderung an die offenen Browser melden (Infoleiste, Liste „Geplant")
 */
function scheduledNotify($db, int $id, string $status): void {
    try {
        $db->execute("SELECT pg_notify('faktura_change', :payload)",
            [':payload' => json_encode(['table' => 'scheduled_messages', 'id' => $id, 'status' => $status])]);
    } catch (Throwable $e) {
        error_log('[SPÄTER SENDEN] pg_notify fehlgeschlagen: '.$e->getMessage());
    }
}

/**
 * Fällige geplante Nachrichten senden (Hintergrunddienst). Die Sendefunktionen
 * der Kanäle müssen geladen sein (backend/cli/scheduled-messages.php).
 *
 * @param object $db ApiDatabase der Firma
 * @return array ['sent' => int, 'failed' => int]
 */
function scheduledProcessDue($db): array {
    $summary = ['sent' => 0, 'failed' => 0];

    // Abgebrochene Sendeversuche nicht wiederholen (Doppelversand), sondern melden
    $stale = $db->getAll(<<<SQL
        UPDATE scheduled_messages SET status = 'failed', mtime = now(),
               error = 'Der Versand wurde unterbrochen. Bitte prüfen, ob die Nachricht angekommen ist, bevor sie neu geplant wird.'
        WHERE status = 'sending' AND mtime < now() - make_interval(mins => CAST(:minutes AS integer))
        RETURNING id
    SQL, [':minutes' => SCHEDULED_STALE_MINUTES]);
    foreach ($stale as $s) {
        $summary['failed']++;
        scheduledNotify($db, intval($s['id']), 'failed');
    }

    // Einzeln beanspruchen: Ein zweiter Lauf bekommt denselben Eintrag nie
    while (true) {
        $m = $db->getOne(<<<SQL
            UPDATE scheduled_messages s SET status = 'sending', attempts = s.attempts + 1, mtime = now()
            WHERE s.id = (SELECT id FROM scheduled_messages WHERE status = 'pending' AND send_at <= now()
                          ORDER BY send_at, id LIMIT 1 FOR UPDATE SKIP LOCKED)
            RETURNING s.id, s.channel, s.payload, s.employee_id
        SQL);
        if (!$m) break;

        $error = scheduledSend($db, $m);
        $db->execute(<<<SQL
            UPDATE scheduled_messages
            SET status = CASE WHEN CAST(:error AS text) IS NULL THEN 'sent' ELSE 'failed' END,
                error = CAST(:error AS text),
                sent_at = CASE WHEN CAST(:error AS text) IS NULL THEN now() END,
                -- Anhänge nach dem Versand nicht aufbewahren: Die E-Mail liegt im Gesendet-Ordner
                payload = CASE WHEN CAST(:error AS text) IS NULL AND jsonb_exists(payload, 'attachments')
                               THEN payload || jsonb_build_object('attachments', COALESCE((
                                        SELECT jsonb_agg(jsonb_build_object('filename', a->>'filename'))
                                        FROM jsonb_array_elements(CASE WHEN jsonb_typeof(payload->'attachments') = 'array'
                                                                       THEN payload->'attachments' ELSE '[]'::jsonb END) a), '[]'::jsonb))
                               -- Datei bzw. Beleg einer WhatsApp: nur der Name bleibt
                               WHEN CAST(:error AS text) IS NULL THEN payload - 'document_base64'
                               ELSE payload END,
                mtime = now()
            WHERE id = :id
        SQL, [':error' => $error, ':id' => $m['id']]);
        $summary[$error === null ? 'sent' : 'failed']++;
        scheduledNotify($db, intval($m['id']), $error === null ? 'sent' : 'failed');
    }
    return $summary;
}

/**
 * Eine geplante Nachricht über die Sendefunktion ihres Kanals verschicken —
 * im Namen des Mitarbeiters, der sie geplant hat
 *
 * @param object $db ApiDatabase der Firma
 * @param array  $m  id, channel, payload (JSON), employee_id
 * @return string|null Fehlermeldung, null = gesendet
 */
function scheduledSend($db, array $m): ?string {
    $send = SCHEDULED_CHANNELS[$m['channel']] ?? null;
    if (!$send || !function_exists($send)) return 'Für diesen Kanal ist kein Versand eingerichtet';
    $payload = json_decode($m['payload'] ?? '', true);
    if (!is_array($payload)) return 'Die gespeicherte Nachricht ist nicht lesbar';

    // Wer sendet: Die Sendefunktionen lesen den Mitarbeiter aus der DB-Sitzung
    // (eigenes Postfach, Signatur, Journal)
    $employeeId = intval($m['employee_id'] ?? 0) ?: null;
    $payload['employee_id'] = $employeeId;
    DbhCompany::setActor($db, $employeeId, 'cron:scheduled');

    $level = ob_get_level();
    ob_start();
    try {
        $send($payload);
        $result = json_decode((string)ob_get_clean(), true);
    } catch (Throwable $e) {
        while (ob_get_level() > $level) ob_end_clean();
        return $e->getMessage() ?: get_class($e);
    } finally {
        DbhCompany::setActor($db, null, 'cron:scheduled');
    }
    if (is_array($result) && !empty($result['success'])) return null;
    $reason = is_array($result) ? ($result['payload'] ?? null) : null;
    // SMS und Telegram nennen den Grund in payload.error, die übrigen als Text in payload
    if (is_array($reason)) $reason = $reason['error'] ?? null;
    return (is_string($reason) && $reason !== '' ? $reason : null)
        ?? (is_array($result) && !empty($result['text']) ? (string)$result['text'] : 'Unbekannter Fehler beim Senden');
}
