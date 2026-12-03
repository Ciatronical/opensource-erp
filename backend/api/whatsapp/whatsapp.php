<?php
// backend/api/whatsapp/whatsapp.php

require_once __DIR__.'/../sms/sms_lib.php';
require_once __DIR__.'/../portal/lib/customer_link.php';

/**
 * WhatsApp-Config laden (aus defaults_oserp)
 */
function _getWhatsAppConfig(): array {
    $db = DbhCompany::begin();
    $rows = $db->getAll("SELECT key, value FROM defaults_oserp WHERE key LIKE 'whatsapp_%'");
    $config = [];
    foreach ($rows as $row) {
        $config[$row['key']] = $row['value'];
    }
    return $config;
}

/**
 * Telefonnummer normalisieren (E.164 Format)
 * Entfernt alles außer Ziffern und +, fügt +49 hinzu wenn nötig
 */
function _normalizePhone(string $phone, string $countryCode = '49'): string {
    $cleaned = preg_replace('/[^+\d]/', '', $phone);
    if (empty($cleaned)) return '';

    // Wenn mit 0 beginnt: Landesvorwahl ersetzen
    if ($cleaned[0] === '0') {
        $cleaned = '+' . $countryCode . substr($cleaned, 1);
    }
    // Wenn kein + vorhanden: Landesvorwahl voranstellen
    if ($cleaned[0] !== '+') {
        $cleaned = '+' . $countryCode . $cleaned;
    }
    return $cleaned;
}

/**
 * System-Platzhalter in Texten ersetzen
 * Ersetzt {{mitarbeiter_name}} und {{kunde_name}} durch die tatsaechlichen Werte,
 * {{portal_link}} durch den persönlichen Link ins Kundenportal (ohne Kunde entfällt er)
 *
 * @param string $text Text mit Platzhaltern
 * @param int $customerId Kunden-ID (optional, fuer {{kunde_name}})
 * @return string Text mit ersetzten Platzhaltern
 */
function _replaceSystemPlaceholders(string $text, int $customerId = 0): string {
    $db = DbhCompany::begin();

    // Mitarbeitername
    if (str_contains($text, '{{mitarbeiter_name}}')) {
        $auth = DbhAuth::begin();
        $auth->fetchSessionData();
        $emp = $db->getOne(
            "SELECT name FROM employee WHERE login = :login",
            [':login' => $auth->getLogin()]
        );
        $text = str_replace('{{mitarbeiter_name}}', $emp['name'] ?? '', $text);
    }

    // Kundenname
    if (str_contains($text, '{{kunde_name}}') && $customerId > 0) {
        $customer = $db->getOne(
            "SELECT name FROM customer WHERE id = :id",
            [':id' => $customerId]
        );
        $text = str_replace('{{kunde_name}}', $customer['name'] ?? '', $text);
    }

    // Persönlicher Link ins Kundenportal
    return portalLinkFill($db, $text, $customerId);
}

/**
 * Benannte und nummerierte Platzhalter sequentiell durchnummerieren fuer Meta API
 *
 * Konvertiert {{kunde_name}}, {{mitarbeiter_name}}, {{2}} etc. zu {{1}}, {{2}}, {{3}}
 * in der Reihenfolge ihres Auftretens im Text.
 */
function _convertToNumberedPlaceholders(string $text): string {
    if (empty($text)) return $text;

    // Alle Platzhalter {{...}} finden (benannt und nummeriert)
    if (!preg_match_all('/\{\{([^}]+)\}\}/', $text, $matches)) {
        return $text;
    }

    $counter = 1;
    $mapped = [];
    foreach ($matches[1] as $placeholder) {
        $placeholder = trim($placeholder);
        if (!isset($mapped[$placeholder])) {
            $mapped[$placeholder] = $counter++;
        }
    }

    foreach ($mapped as $name => $num) {
        $text = str_replace('{{'.$name.'}}', '{{'.$num.'}}', $text);
    }

    return $text;
}

/**
 * Kunde anhand Telefonnummer suchen
 */
function _findCustomerByPhone(string $phone): ?array {
    $db = DbhCompany::begin();
    $config = _getWhatsAppConfig();
    $countryCode = $config['whatsapp_country_code'] ?? '49';
    $normalized = _normalizePhone($phone, $countryCode);

    if (empty($normalized)) return null;

    // Nur die Ziffern ohne + für den Vergleich
    $digits = ltrim($normalized, '+');

    // Suche in customer.phone und customer_ext.phone_numbers (JSONB)
    $row = $db->getOne(
        "SELECT c.id, c.name FROM customer c
         LEFT JOIN customer_ext ce ON ce.customer_id = c.id
         WHERE REGEXP_REPLACE(c.phone, '[^0-9]', '', 'g') LIKE '%' || :digits
            OR EXISTS (
                SELECT 1 FROM jsonb_array_elements(COALESCE(ce.phone_numbers, '[]'::jsonb)) pn
                WHERE REGEXP_REPLACE(pn->>'number', '[^0-9]', '', 'g') LIKE '%' || :digits
            )
         LIMIT 1",
        [':digits' => substr($digits, -8)]  // Letzte 8 Ziffern für flexiblen Match
    );

    if ($row) {
        return ['id' => (int)$row['id'], 'name' => $row['name'], 'type' => 'C'];
    }

    // Auch in vendor suchen
    $row = $db->getOne(
        "SELECT v.id, v.name FROM vendor v
         WHERE REGEXP_REPLACE(v.phone, '[^0-9]', '', 'g') LIKE '%' || :digits
         LIMIT 1",
        [':digits' => substr($digits, -8)]
    );

    if ($row) {
        return ['id' => (int)$row['id'], 'name' => $row['name'], 'type' => 'V'];
    }

    return null;
}

/**
 * WhatsApp-Nachrichten für einen Kunden laden
 *
 * @param array $data customer_id, phone_numbers[], page, limit
 */
function getWhatsAppMessages($data) {
    $db = DbhCompany::begin();

    $customerId = (int)($data['customer_id'] ?? 0);
    $phoneNumbers = $data['phone_numbers'] ?? [];
    $page = max(1, (int)($data['page'] ?? 1));
    $limit = min(100, max(1, (int)($data['limit'] ?? 50)));
    $offset = ($page - 1) * $limit;

    // Config für Normalisierung
    $config = _getWhatsAppConfig();
    $countryCode = $config['whatsapp_country_code'] ?? '49';

    // Telefonnummern normalisieren für Suche
    $normalizedPhones = [];
    foreach ($phoneNumbers as $phone) {
        $n = _normalizePhone(trim($phone), $countryCode);
        if (!empty($n)) $normalizedPhones[] = $n;
    }

    if ($customerId <= 0 && empty($normalizedPhones)) {
        resultInfo(true, '', ['messages' => [], 'total' => 0]);
        return;
    }

    // WHERE-Bedingungen aufbauen
    $conditions = [];
    $params = [];

    if ($customerId > 0) {
        $conditions[] = 'customer_id = :customer_id';
        $params[':customer_id'] = $customerId;
    }

    if (!empty($normalizedPhones)) {
        $phonePlaceholders = [];
        foreach ($normalizedPhones as $i => $phone) {
            $key = ':phone_' . $i;
            $phonePlaceholders[] = $key;
            $params[$key] = $phone;
        }
        $conditions[] = 'phone_number IN (' . implode(',', $phonePlaceholders) . ')';
    }

    $where = '(' . implode(' OR ', $conditions) . ') AND hidden = FALSE';
    // Reaktionen sind keine eigenen Blasen, sie hängen an ihrer Nachricht (reaction)
    $whereChat = $where . " AND message_type <> 'reaction'";

    // Total count
    $countRow = $db->getOne("SELECT COUNT(*) AS cnt FROM whatsapp_messages WHERE $whereChat", $params);
    $total = (int)($countRow['cnt'] ?? 0);

    // Neueste Nachrichten holen, dann chronologisch sortieren
    $messages = $db->getAll(
        "SELECT * FROM (
            SELECT id, wa_message_id, direction, phone_number, customer_id, contact_name,
                    message_type, message_text, media_url, media_mime_type, media_caption,
                    (SELECT r.message_text FROM whatsapp_messages r
                      WHERE r.reaction_to = whatsapp_messages.wa_message_id AND r.message_type = 'reaction'
                        AND r.hidden = FALSE
                      ORDER BY r.itime DESC LIMIT 1) AS reaction,
                    status, status_timestamp, error_code, error_message, itime, mtime
             FROM whatsapp_messages
             WHERE $whereChat
             ORDER BY itime DESC
             LIMIT :limit OFFSET :offset
         ) sub ORDER BY itime ASC",
        array_merge($params, [':limit' => $limit, ':offset' => $offset])
    );

    // 24h-Fenster pruefen: letzte eingehende Nachricht innerhalb 24 Stunden?
    $lastInbound = $db->getOne(
        "SELECT itime FROM whatsapp_messages
         WHERE $where AND direction = 'I'
         ORDER BY itime DESC LIMIT 1",
        $params
    );
    $windowOpen = false;
    if ($lastInbound && !empty($lastInbound['itime'])) {
        $windowOpen = (strtotime($lastInbound['itime']) >= strtotime('-24 hours'));
    }

    resultInfo(true, '', [
        'messages' => $messages,
        'total' => $total,
        'page' => $page,
        'limit' => $limit,
        'window_open' => $windowOpen
    ]);
}

/**
 * Neue WhatsApp-Nachrichten seit Datum (für InfoBar)
 *
 * @param array $data since_date, limit
 */
function getNewWhatsAppMessages($data) {
    $db = DbhCompany::begin();

    $sinceDate = $data['since_date'] ?? date('Y-m-d');
    $limit = min(50, max(1, (int)($data['limit'] ?? 20)));

    $messages = $db->getAll(
        "SELECT wm.id, wm.wa_message_id, wm.direction, wm.phone_number, wm.customer_id, wm.contact_name,
                wm.message_type, wm.message_text, wm.status, wm.itime,
                CASE WHEN c.id IS NOT NULL THEN 'C' WHEN v.id IS NOT NULL THEN 'V' ELSE NULL END AS src
         FROM whatsapp_messages wm
         LEFT JOIN customer c ON c.id = wm.customer_id
         LEFT JOIN vendor v ON v.id = wm.customer_id AND c.id IS NULL
         WHERE wm.direction = 'I' AND wm.itime >= :since_date::date AND wm.hidden = FALSE
         ORDER BY wm.itime DESC
         LIMIT :limit",
        [':since_date' => $sinceDate, ':limit' => $limit]
    );

    resultInfo(true, '', [
        'messages' => $messages,
        'total' => count($messages)
    ]);
}

/**
 * Alle WhatsApp-Konversationen laden (gruppiert nach Telefonnummer)
 *
 * @param array $data search, limit
 */
function getWhatsAppConversations($data) {
    $db = DbhCompany::begin();
    $search = trim($data['search'] ?? '');
    $limit = min(200, max(1, (int)($data['limit'] ?? 100)));

    $searchCondition = '';
    $params = [':limit' => $limit];

    if (!empty($search)) {
        $searchCondition = "AND (wm.contact_name ILIKE :search OR wm.phone_number ILIKE :search OR wm.message_text ILIKE :search OR c.name ILIKE :search OR v.name ILIKE :search)";
        $params[':search'] = '%' . $search . '%';
    }

    $conversations = $db->getAll(
        "SELECT
            wm.phone_number,
            MAX(wm.contact_name) AS contact_name,
            MAX(wm.customer_id) AS customer_id,
            COALESCE(MAX(c.name), MAX(v.name)) AS customer_name,
            CASE WHEN MAX(c.id) IS NOT NULL THEN 'C' WHEN MAX(v.id) IS NOT NULL THEN 'V' ELSE NULL END AS src,
            MAX(wm.itime) AS last_message_time,
            (SELECT message_text FROM whatsapp_messages wm2 WHERE wm2.phone_number = wm.phone_number AND wm2.hidden = FALSE ORDER BY wm2.itime DESC LIMIT 1) AS last_message,
            (SELECT direction FROM whatsapp_messages wm2 WHERE wm2.phone_number = wm.phone_number AND wm2.hidden = FALSE ORDER BY wm2.itime DESC LIMIT 1) AS last_direction,
            COUNT(*) AS message_count,
            COUNT(*) FILTER (WHERE wm.direction = 'I' AND wm.status = 'received') AS unread_count,
            MAX(wm.itime) FILTER (WHERE wm.direction = 'I') AS last_inbound_time
         FROM whatsapp_messages wm
         LEFT JOIN customer c ON c.id = wm.customer_id
         LEFT JOIN vendor v ON v.id = wm.customer_id AND c.id IS NULL
         WHERE wm.hidden = FALSE $searchCondition
         GROUP BY wm.phone_number
         ORDER BY MAX(wm.itime) DESC
         LIMIT :limit",
        $params
    );

    // 24h-Fenster pro Konversation berechnen
    foreach ($conversations as &$conv) {
        $conv['window_open'] = false;
        if (!empty($conv['last_inbound_time'])) {
            $conv['window_open'] = (strtotime($conv['last_inbound_time']) >= strtotime('-24 hours'));
        }
    }
    unset($conv);

    resultInfo(true, '', ['conversations' => $conversations]);
}

/**
 * Alle Nachrichten für eine Telefonnummer laden (Chatverlauf)
 *
 * @param array $data phone_number, limit
 */
function getWhatsAppChat($data) {
    $db = DbhCompany::begin();
    $phoneNumber = trim($data['phone_number'] ?? '');
    $limit = min(200, max(1, (int)($data['limit'] ?? 100)));

    if (empty($phoneNumber)) {
        resultInfo(true, '', ['messages' => []]);
        return;
    }

    $messages = $db->getAll(
        "SELECT * FROM (
            SELECT id, wa_message_id, direction, phone_number, customer_id, contact_name,
                    message_type, message_text, media_url, media_mime_type, media_caption,
                    (SELECT r.message_text FROM whatsapp_messages r
                      WHERE r.reaction_to = whatsapp_messages.wa_message_id AND r.message_type = 'reaction'
                        AND r.hidden = FALSE
                      ORDER BY r.itime DESC LIMIT 1) AS reaction,
                    status, status_timestamp, error_code, error_message, itime, mtime
             FROM whatsapp_messages
             WHERE phone_number = :phone AND hidden = FALSE AND message_type <> 'reaction'
             ORDER BY itime DESC
             LIMIT :limit
         ) sub ORDER BY itime ASC",
        [':phone' => $phoneNumber, ':limit' => $limit]
    );

    // 24h-Fenster pruefen: letzte eingehende Nachricht innerhalb 24 Stunden?
    $lastInbound = $db->getOne(
        "SELECT itime FROM whatsapp_messages
         WHERE phone_number = :phone AND direction = 'I'
         ORDER BY itime DESC LIMIT 1",
        [':phone' => $phoneNumber]
    );
    $windowOpen = false;
    if ($lastInbound && !empty($lastInbound['itime'])) {
        $windowOpen = (strtotime($lastInbound['itime']) >= strtotime('-24 hours'));
    }

    resultInfo(true, '', ['messages' => $messages, 'window_open' => $windowOpen]);
}

/**
 * Telefonnummern aus der Anfrage als JSON-Liste (für jsonb_array_elements_text)
 *
 * @param array $data phone_numbers (Liste) oder phone_number (einzeln)
 * @return string|null JSON-Liste, null wenn keine Nummer übergeben wurde
 */
function _whatsAppPhonesJson($data): ?string {
    $phones = $data['phone_numbers'] ?? [$data['phone_number'] ?? ''];
    $phones = array_values(array_filter(array_map(fn($p) => trim((string)$p), (array)$phones), fn($p) => $p !== ''));
    return $phones ? json_encode($phones) : null;
}

/**
 * Eingehende Nachrichten einer oder mehrerer Telefonnummern als gelesen markieren
 *
 * @param string $data['phone_number'] Telefonnummer
 * @param array  $data['phone_numbers'] Mehrere Telefonnummern (Sammelaktion der Übersicht)
 * @testdata {"phone_number": "+491234567890"}
 */
function markWhatsAppRead($data) {
    $db = DbhCompany::begin();
    $phones = _whatsAppPhonesJson($data);

    if ($phones === null) {
        resultInfo(false, 'INVALID_INPUT', 'Telefonnummer ist erforderlich');
        return;
    }

    $db->execute(
        "UPDATE whatsapp_messages
         SET status = 'read', mtime = NOW()
         WHERE phone_number IN (SELECT jsonb_array_elements_text(CAST(:phones AS jsonb)))
           AND direction = 'I' AND status = 'received'",
        [':phones' => $phones]
    );

    resultInfo(true, '');
}

/**
 * Konversationen wieder als ungelesen markieren
 *
 * Setzt je Telefonnummer die letzte eingehende Nachricht (auch eine Reaktion,
 * z. B. Daumen hoch) zurück auf 'received' —
 * die Konversation trägt damit wieder die Ungelesen-Marke, bis sie erneut geöffnet wird.
 *
 * @param string $data['phone_number'] Telefonnummer
 * @param array  $data['phone_numbers'] Mehrere Telefonnummern (Sammelaktion der Übersicht)
 * @testdata {"phone_number": "+491234567890"}
 */
function markWhatsAppUnread($data) {
    $db = DbhCompany::begin();
    $phones = _whatsAppPhonesJson($data);

    if ($phones === null) {
        resultInfo(false, 'INVALID_INPUT', 'Telefonnummer ist erforderlich');
        return;
    }

    $rows = $db->getAll(
        "UPDATE whatsapp_messages
         SET status = 'received', mtime = NOW()
         WHERE id IN (SELECT DISTINCT ON (phone_number) id FROM whatsapp_messages
                      WHERE phone_number IN (SELECT jsonb_array_elements_text(CAST(:phones AS jsonb)))
                        AND direction = 'I' AND hidden = FALSE
                      ORDER BY phone_number, itime DESC)
         RETURNING phone_number",
        [':phones' => $phones]
    ) ?: [];

    if (!$rows) {
        resultInfo(false, 'NO_INBOUND_MESSAGE', 'Keine eingehende Nachricht vorhanden');
        return;
    }
    resultInfo(true, '', ['phone_numbers' => array_column($rows, 'phone_number')]);
}

/**
 * WhatsApp-Nachricht ausblenden (Soft-Delete)
 *
 * Setzt hidden=true, damit die Nachricht nicht mehr angezeigt wird.
 * Wiederherstellung nur per Datenbank: UPDATE whatsapp_messages SET hidden=false WHERE id=...
 *
 * @param int $data['message_id'] Nachrichten-ID
 * @testdata {"message_id": 1}
 */
function deleteWhatsAppMessage($data) {
    $db = DbhCompany::begin();
    $messageId = (int)($data['message_id'] ?? 0);

    if ($messageId <= 0) {
        resultInfo(false, 'INVALID_INPUT', 'Nachrichten-ID ist erforderlich');
        return;
    }

    $db->execute(
        "UPDATE whatsapp_messages SET hidden = TRUE, mtime = NOW() WHERE id = :id",
        [':id' => $messageId]
    );

    resultInfo(true, '');
}

/**
 * Kunde/Lieferant mit Telefonnummern suchen (für Compose-Dialog)
 *
 * @param array $data query
 */
function searchCvPhones($data) {
    $db = DbhCompany::begin();
    $query = trim($data['query'] ?? '');

    if (strlen($query) < 2) {
        resultInfo(true, '', []);
        return;
    }

    $search = '%' . $query . '%';

    $results = $db->getAll(
        "SELECT c.id, c.name, c.customernumber AS number, c.phone, 'customer' AS type,
                COALESCE((SELECT string_agg(pn->>'number', ', ')
                 FROM customer_ext ce, jsonb_array_elements(COALESCE(ce.phone_numbers, '[]'::jsonb)) pn
                 WHERE ce.customer_id = c.id), '') AS extra_phones
         FROM customer c
         WHERE (c.name ILIKE :search OR c.customernumber ILIKE :search OR c.phone ILIKE :search)
           AND COALESCE(c.obsolete, FALSE) = FALSE
         ORDER BY c.name
         LIMIT 20",
        [':search' => $search]
    );

    $items = [];
    foreach ($results as $row) {
        $phones = [];
        if (!empty($row['phone'])) $phones[] = $row['phone'];
        if (!empty($row['extra_phones'])) {
            foreach (explode(', ', $row['extra_phones']) as $p) {
                if (!empty(trim($p))) $phones[] = trim($p);
            }
        }
        if (empty($phones)) continue;

        $items[] = [
            'id' => (int)$row['id'],
            'name' => $row['name'],
            'number' => $row['number'],
            'phones' => array_unique($phones),
            'type' => $row['type'],
        ];
    }

    resultInfo(true, '', $items);
}

/**
 * Empfänger für das Weiterleiten suchen: bestehende Chats sowie Kunden und
 * Lieferanten mit Rufnummer
 *
 * Ohne Suchtext kommen die zuletzt genutzten Chats. Rufnummern, zu denen es
 * schon einen Chat gibt, erscheinen nur als Chat.
 *
 * @param string $data['query'] Suchtext (Name oder Rufnummer), optional
 * @param int    $data['limit'] Höchstzahl der Treffer (Standard 40)
 * @testdata {"query": "Müller", "limit": 20}
 */
function searchWhatsAppRecipients($data) {
    $db = DbhCompany::begin();
    $query = trim((string)($data['query'] ?? ''));
    $limit = min(100, max(1, (int)($data['limit'] ?? 40)));

    $recipients = $db->getAll(
        "WITH conv AS (
            SELECT wm.phone_number,
                   MAX(wm.contact_name) AS contact_name,
                   MAX(wm.customer_id) AS customer_id,
                   MAX(wm.itime) AS last_time
              FROM whatsapp_messages wm
             WHERE wm.hidden = FALSE
             GROUP BY wm.phone_number
         ), chats AS (
            SELECT conv.phone_number,
                   COALESCE(c.name, v.name, NULLIF(conv.contact_name, ''), conv.phone_number) AS name,
                   conv.contact_name,
                   COALESCE(c.id, v.id) AS customer_id,
                   CASE WHEN c.id IS NOT NULL THEN 'C' WHEN v.id IS NOT NULL THEN 'V' END AS src,
                   conv.last_time,
                   TRUE AS has_chat
              FROM conv
              LEFT JOIN customer c ON c.id = conv.customer_id
              LEFT JOIN vendor v ON v.id = conv.customer_id AND c.id IS NULL
         ), cv AS (
            SELECT c.id, c.name, 'C' AS src, c.phone
              FROM customer c
             WHERE COALESCE(c.obsolete, FALSE) = FALSE
            UNION ALL
            SELECT c.id, c.name, 'C', pn->>'number'
              FROM customer c
              JOIN customer_ext ce ON ce.customer_id = c.id
             CROSS JOIN LATERAL jsonb_array_elements(
                   CASE WHEN jsonb_typeof(ce.phone_numbers) = 'array' THEN ce.phone_numbers ELSE '[]'::jsonb END) pn
             WHERE COALESCE(c.obsolete, FALSE) = FALSE
            UNION ALL
            SELECT v.id, v.name, 'V', v.phone
              FROM vendor v
             WHERE COALESCE(v.obsolete, FALSE) = FALSE
            UNION ALL
            SELECT v.id, v.name, 'V', pn->>'number'
              FROM vendor v
              JOIN vendor_ext ve ON ve.vendor_id = v.id
             CROSS JOIN LATERAL jsonb_array_elements(
                   CASE WHEN jsonb_typeof(ve.phone_numbers) = 'array' THEN ve.phone_numbers ELSE '[]'::jsonb END) pn
             WHERE COALESCE(v.obsolete, FALSE) = FALSE
         ), book AS (
            SELECT DISTINCT ON (cv.id, RIGHT(REGEXP_REPLACE(cv.phone, '[^0-9]', '', 'g'), 8))
                   cv.phone AS phone_number, cv.name, NULL::text AS contact_name,
                   cv.id AS customer_id, cv.src, NULL::timestamptz AS last_time, FALSE AS has_chat
              FROM cv
             WHERE LENGTH(REGEXP_REPLACE(COALESCE(cv.phone, ''), '[^0-9]', '', 'g')) >= 6
               AND NOT EXISTS (
                   SELECT 1 FROM conv
                    WHERE RIGHT(REGEXP_REPLACE(conv.phone_number, '[^0-9]', '', 'g'), 8)
                        = RIGHT(REGEXP_REPLACE(cv.phone, '[^0-9]', '', 'g'), 8))
         )
         SELECT r.phone_number, r.name, r.contact_name, r.customer_id, r.src, r.has_chat
           FROM (SELECT * FROM chats UNION ALL SELECT * FROM book) r
          WHERE (:query = '' AND r.has_chat)
             OR (:query <> '' AND (
                    r.name ILIKE :search
                 OR r.contact_name ILIKE :search
                 OR r.phone_number ILIKE :search
                 OR (:digits <> '' AND REGEXP_REPLACE(r.phone_number, '[^0-9]', '', 'g') LIKE '%' || :digits || '%')))
          ORDER BY r.has_chat DESC, r.last_time DESC NULLS LAST, r.name
          LIMIT :limit",
        [
            ':query' => $query,
            ':search' => '%' . $query . '%',
            // führende 0 weglassen: gespeichert ist die Nummer oft international (+49 …)
            ':digits' => ltrim(preg_replace('/[^0-9]/', '', $query), '0'),
            ':limit' => $limit,
        ]
    );

    resultInfo(true, '', ['recipients' => $recipients]);
}

/**
 * Kontaktkarten einer Nachricht (JSON aus dem Webhook) als lesbarer Text
 */
function _waContactsAsText(string $json): string {
    $contacts = json_decode($json, true);
    if (!is_array($contacts)) return trim($json);
    $blocks = [];
    foreach ($contacts as $contact) {
        $lines = array_filter(array_merge(
            [(string)($contact['name'] ?? ''), (string)($contact['org'] ?? '')],
            array_map('strval', (array)($contact['phones'] ?? [])),
            array_map('strval', (array)($contact['emails'] ?? []))
        ), fn($line) => trim($line) !== '');
        if ($lines) $blocks[] = implode("\n", $lines);
    }
    return implode("\n\n", $blocks);
}

/**
 * Nachricht an einen anderen Empfänger weiterleiten
 *
 * Die Cloud API kennt kein Weiterleiten: Text, Standort bzw. Datei werden als
 * neue Nachricht gesendet. Es gelten dieselben Regeln wie beim Senden im Chat
 * (24-h-Fenster, sonst Vorlage, Ausweiche SMS).
 *
 * @param int    $data['message_id'] ID der Nachricht (whatsapp_messages.id)
 * @param string $data['to'] Rufnummer des Empfängers
 * @param int    $data['customer_id'] Kunde/Lieferant des Empfängers (optional)
 * @param string $data['customer_name'] Name des Empfängers für die Chat-Vorlage (optional)
 * @testdata {"message_id": 1, "to": "+491234567890", "customer_id": 0, "customer_name": "Max Mustermann"}
 */
function forwardWhatsAppMessage($data) {
    $db = DbhCompany::begin();
    $messageId = (int)($data['message_id'] ?? 0);
    $target = [
        'to' => trim((string)($data['to'] ?? '')),
        'customer_id' => (int)($data['customer_id'] ?? 0),
        'customer_name' => trim((string)($data['customer_name'] ?? '')),
        'employee_id' => $data['employee_id'] ?? null,
    ];

    if ($messageId <= 0 || $target['to'] === '') {
        resultInfo(false, 'INVALID_INPUT', 'Nachricht und Empfänger sind erforderlich');
        return;
    }

    $msg = $db->getOne(
        "SELECT message_type, message_text, media_url, media_mime_type, media_caption
           FROM whatsapp_messages WHERE id = :id AND hidden = FALSE",
        [':id' => $messageId]
    );
    if (!$msg) {
        resultInfo(false, 'NOT_FOUND', 'Nachricht nicht gefunden');
        return;
    }

    $type = (string)$msg['message_type'];
    $text = trim((string)$msg['message_text']);
    $mediaUrl = trim((string)$msg['media_url']);

    if (in_array($type, ['reaction', 'unsupported', 'system'], true) || ($type === 'sticker' && $mediaUrl === '')) {
        resultInfo(false, 'NOT_FORWARDABLE', 'Diese Nachricht lässt sich nicht weiterleiten');
        return;
    }

    // Standort: wieder als Standort
    if ($type === 'location' && preg_match('/(-?\d+(?:\.\d+)?),\s*(-?\d+(?:\.\d+)?)/', $text, $coords)) {
        sendWhatsAppLocation($target + ['latitude' => (float)$coords[1], 'longitude' => (float)$coords[2]]);
        return;
    }

    // Bild, Dokument, Sprachnachricht, Video: Datei holen und neu senden
    if ($mediaUrl !== '') {
        $media = _fetchWhatsAppMediaData($mediaUrl);
        if (!$media || $media['data'] === '') {
            resultInfo(false, 'WHATSAPP_MEDIA_ERROR', 'Die Datei dieser Nachricht ist nicht mehr abrufbar');
            return;
        }

        // Dateiname: bei Dokumenten der ursprüngliche, sonst der der lokalen Kopie
        $extByMime = [
            'image/jpeg' => 'jpg', 'image/png' => 'png', 'image/webp' => 'webp', 'image/gif' => 'gif',
            'audio/ogg' => 'ogg', 'audio/mpeg' => 'mp3', 'video/mp4' => 'mp4', 'video/3gpp' => '3gp',
            'application/pdf' => 'pdf',
        ];
        $mimeBase = strtolower(trim(explode(';', (string)$media['mime_type'])[0]));
        $localName = str_contains($mediaUrl, '/') ? basename($mediaUrl) : '';
        $ext = strtolower(pathinfo($localName, PATHINFO_EXTENSION)) ?: ($extByMime[$mimeBase] ?? 'pdf');
        $textIsFilename = $text !== '' && !str_contains($text, "\n")
            && strtolower(pathinfo($text, PATHINFO_EXTENSION)) === $ext;
        if ($type === 'document' && $textIsFilename) {
            $filename = basename($text);
        } else {
            $filename = $localName !== '' ? $localName : 'weiterleitung_' . $messageId . '.' . $ext;
        }

        // Begleittext: die Bildunterschrift; bei Vorlagen mit Beleg der Vorlagentext
        $caption = trim((string)$msg['media_caption']);
        if (in_array($type, ['audio', 'voice', 'sticker'], true) || $caption === $filename) {
            $caption = '';
        } elseif (!in_array($type, ['image', 'video', 'document'], true)) {
            $caption = $text;
        }

        sendWhatsAppChatDocument($target + [
            'message' => mb_substr($caption, 0, 1024),
            'document_base64' => base64_encode($media['data']),
            'filename' => $filename,
        ]);
        return;
    }

    if ($type === 'contacts') {
        $text = _waContactsAsText($text);
    }
    if ($text === '') {
        resultInfo(false, 'NOT_FORWARDABLE', 'Diese Nachricht lässt sich nicht weiterleiten');
        return;
    }

    sendWhatsAppMessage($target + ['message' => $text]);
}

/**
 * WhatsApp-Nachricht senden (via Meta Cloud API)
 *
 * @param array $data to, message, customer_id
 */
function _sendWhatsAppMessageRaw($data) {
    $db = DbhCompany::begin();
    $config = _getWhatsAppConfig();

    $accessToken = $config['whatsapp_access_token'] ?? '';
    $phoneNumberId = $config['whatsapp_phone_number_id'] ?? '';
    $countryCode = $config['whatsapp_country_code'] ?? '49';

    if (empty($accessToken) || empty($phoneNumberId)) {
        resultInfo(false, 'WHATSAPP_NOT_CONFIGURED', 'WhatsApp Business API ist nicht konfiguriert');
        return;
    }

    $to = _normalizePhone($data['to'] ?? '', $countryCode);
    $message = trim($data['message'] ?? '');
    $customerId = (int)($data['customer_id'] ?? 0);

    // writeLog("=== sendWhatsAppMessage ===");
    // writeLog("to: {$to}, customerId: {$customerId}, messageLen: " . strlen($message));

    if (empty($to) || empty($message)) {
        // writeLog("ABORT: Leere Telefonnummer oder Nachricht");
        resultInfo(false, 'INVALID_INPUT', 'Telefonnummer und Nachrichtentext sind erforderlich');
        return;
    }

    // System-Platzhalter ersetzen
    $message = _replaceSystemPlaceholders($message, $customerId);

    // 24h-Fenster: NUR eingehende Kundennachricht oeffnet ein Service-Fenster
    // Ohne Kundenantwort in 24h muss JEDE Nachricht als Template gesendet werden
    $lastInbound = $db->getOne(
        "SELECT itime FROM whatsapp_messages
         WHERE phone_number = :phone AND direction = 'I'
         ORDER BY itime DESC LIMIT 1",
        [':phone' => $to]
    );
    $windowOpen = $lastInbound && strtotime($lastInbound['itime']) >= strtotime('-24 hours');
    // writeLog("24h-Fenster: " . ($windowOpen ? 'OFFEN' : 'GESCHLOSSEN') . " | lastInbound: " . ($lastInbound['itime'] ?? 'keine'));

    // Wenn Fenster abgelaufen: automatisch Chat-Template verwenden
    if (!$windowOpen) {
        $infoTplId = (int)($config['whatsapp_tpl_chat'] ?? 0);
        // writeLog("Template-Fallback: chatTplId={$infoTplId}");
        if ($infoTplId > 0) {
            $infoTpl = $db->getOne(
                "SELECT name, body_text FROM whatsapp_templates WHERE id = :id AND status = 'approved'",
                [':id' => $infoTplId]
            );
            // writeLog("Template geladen: " . ($infoTpl ? "name={$infoTpl['name']}" : 'NICHT GEFUNDEN'));
            if ($infoTpl) {
                $customerName = trim($data['customer_name'] ?? '');

                // Platzhalter im Template zaehlen und Parameter befuellen
                // Konvention: {{1}} = Kundenname, {{2}} = Nachrichtentext
                preg_match_all('/\{\{(\d+)\}\}/', $infoTpl['body_text'] ?? '', $phMatches);
                $paramCount = !empty($phMatches[1]) ? max(array_map('intval', $phMatches[1])) : 1;
                $tplParams = [];
                for ($i = 0; $i < $paramCount; $i++) {
                    $tplParams[] = ($i === 0 && $customerName) ? $customerName : $message;
                }
                // writeLog("Template '{$infoTpl['name']}': {$paramCount} Params => " . json_encode($tplParams, JSON_UNESCAPED_UNICODE));
                $result = _sendTemplateMessageInternal($to, $infoTpl, $tplParams, $customerId, false);
                // writeLog("Template-Ergebnis: " . json_encode($result, JSON_UNESCAPED_UNICODE));
                if ($result['success']) {
                    resultInfo(true, '', ['wa_message_id' => $result['wa_message_id'], 'status' => 'sent']);
                } else {
                    resultInfo(false, 'WHATSAPP_API_ERROR', $result['error'] ?? 'Template-Versand fehlgeschlagen');
                }
                return;
            }
        }
        // writeLog("Kein Info-Template konfiguriert — versuche Direktversand");
        // Kein Info-Template konfiguriert — trotzdem versuchen (Meta gibt dann Fehler)
    }

    // Meta Cloud API aufrufen (24h-Fenster offen)
    // writeLog("Sende Freitext-Nachricht via Meta API");
    $url = "https://graph.facebook.com/v21.0/{$phoneNumberId}/messages";
    $payload = json_encode([
        'messaging_product' => 'whatsapp',
        'to' => ltrim($to, '+'),
        'type' => 'text',
        'text' => ['body' => $message]
    ]);
    // writeLog("Payload: " . $payload);

    $ch = curl_init($url);
    curl_setopt_array($ch, [
        CURLOPT_POST => true,
        CURLOPT_POSTFIELDS => $payload,
        CURLOPT_HTTPHEADER => [
            'Authorization: Bearer ' . $accessToken,
            'Content-Type: application/json'
        ],
        CURLOPT_RETURNTRANSFER => true,
        CURLOPT_TIMEOUT => 30,
    ]);

    $response = curl_exec($ch);
    $httpCode = curl_getinfo($ch, CURLINFO_HTTP_CODE);
    $curlError = curl_error($ch);
    curl_close($ch);

    // writeLog("Response HTTP {$httpCode}: " . $response);

    if ($curlError) {
        // writeLog("CURL-Fehler: " . $curlError);
        resultInfo(false, 'WHATSAPP_CURL_ERROR', $curlError);
        return;
    }

    $responseData = json_decode($response, true);

    if ($httpCode !== 200 || !isset($responseData['messages'][0]['id'])) {
        $errorMsg = $responseData['error']['message'] ?? 'Unbekannter Fehler';
        $errorDetail = "HTTP {$httpCode}: {$errorMsg}";
        if (!empty($responseData['error']['error_data']['details'])) {
            $errorDetail .= ' — ' . $responseData['error']['error_data']['details'];
        }
        // writeLog("API-Fehler: " . $errorDetail);
        error_log("WhatsApp API Error: " . json_encode($responseData));
        resultInfo(false, 'WHATSAPP_API_ERROR', $errorDetail);
        return;
    }

    $waMessageId = $responseData['messages'][0]['id'];
    // writeLog("Erfolg: waMessageId={$waMessageId}");

    // In DB speichern
    $db->prepareQuery(
        "INSERT INTO whatsapp_messages (wa_message_id, direction, phone_number, customer_id, message_type, message_text, status, itime)
         VALUES (:wa_id, 'O', :phone, :customer_id, 'text', :message, 'sent', NOW())",
        [
            ':wa_id' => $waMessageId,
            ':phone' => $to,
            ':customer_id' => $customerId > 0 ? $customerId : null,
            ':message' => $message
        ]
    );

    // writeLog("DB-Insert erfolgreich");
    resultInfo(true, '', [
        'wa_message_id' => $waMessageId,
        'status' => 'sent'
    ]);
}

/**
 * Dokument per WhatsApp als Template-Nachricht mit Dokument-Header senden
 * Funktioniert auch ausserhalb des 24h-Fensters, da Templates immer zugestellt werden
 *
 * @param string $data['to'] Telefonnummer
 * @param int    $data['customer_id'] Kunden-ID
 * @param string $data['document_base64'] PDF als Base64
 * @param string $data['filename'] Dateiname
 * @param int    $data['template_id'] Template-ID (muss in Meta mit Dokument-Header registriert sein)
 * @param array  $data['parameters'] Template-Platzhalter-Werte
 * @testdata {"to": "+491234567890", "customer_id": 1, "document_base64": "...", "filename": "Rechnung_123.pdf", "template_id": 1, "parameters": ["Herr Mueller", "R-123", "137.00"]}
 */
/**
 * Standort per WhatsApp senden (native Location-Message)
 *
 * @param string $data['to'] Ziel-Telefonnummer
 * @param float  $data['latitude'] Breitengrad
 * @param float  $data['longitude'] Laengengrad
 * @param int    $data['customer_id'] Kunden-ID (optional)
 * @testdata {"to": "+491234567890", "latitude": 52.5200, "longitude": 13.4050, "customer_id": 0}
 */
function _sendWhatsAppLocationRaw($data) {
    $config = _getWhatsAppConfig();
    $accessToken = $config['whatsapp_access_token'] ?? '';
    $phoneNumberId = $config['whatsapp_phone_number_id'] ?? '';
    $countryCode = $config['whatsapp_country_code'] ?? '49';

    if (empty($accessToken) || empty($phoneNumberId)) {
        resultInfo(false, 'WHATSAPP_NOT_CONFIGURED', 'WhatsApp Business API ist nicht konfiguriert');
        return;
    }

    $to = _normalizePhone($data['to'] ?? '', $countryCode);
    $lat = floatval($data['latitude'] ?? 0);
    $lon = floatval($data['longitude'] ?? 0);
    $customerId = (int)($data['customer_id'] ?? 0);

    if (empty($to) || ($lat == 0 && $lon == 0)) {
        resultInfo(false, 'INVALID_INPUT', 'Telefonnummer und Koordinaten sind erforderlich');
        return;
    }

    $payload = [
        'messaging_product' => 'whatsapp',
        'to' => $to,
        'type' => 'location',
        'location' => [
            'latitude' => $lat,
            'longitude' => $lon,
        ],
    ];

    $ch = curl_init("https://graph.facebook.com/v21.0/{$phoneNumberId}/messages");
    curl_setopt_array($ch, [
        CURLOPT_HTTPHEADER => [
            'Authorization: Bearer ' . $accessToken,
            'Content-Type: application/json',
        ],
        CURLOPT_POST => true,
        CURLOPT_POSTFIELDS => json_encode($payload),
        CURLOPT_RETURNTRANSFER => true,
        CURLOPT_TIMEOUT => 15,
    ]);
    $response = curl_exec($ch);
    $httpCode = curl_getinfo($ch, CURLINFO_HTTP_CODE);
    curl_close($ch);

    if ($httpCode !== 200) {
        $err = json_decode($response, true);
        $errMsg = $err['error']['message'] ?? 'Unbekannter Fehler';
        resultInfo(false, 'WHATSAPP_SEND_ERROR', $errMsg);
        return;
    }

    $result = json_decode($response, true);
    $waMessageId = $result['messages'][0]['id'] ?? null;

    // In DB speichern
    $db = DbhCompany::begin();
    $db->execute(
        "INSERT INTO whatsapp_messages (wa_message_id, direction, phone_number, customer_id, message_type, message_text, status, itime)
         VALUES (:wa_id, 'O', :phone, :cid, 'location', :text, 'sent', NOW())",
        [':wa_id' => $waMessageId, ':phone' => $to, ':cid' => $customerId > 0 ? $customerId : null, ':text' => "[Standort: {$lat}, {$lon}]"]
    );

    resultInfo(true, '', ['wa_message_id' => $waMessageId]);
}

/**
 * Dokument (PDF) per genehmigtem Template an einen Kunden senden (Faktura-Versand)
 *
 * @param string $data['to'] Telefonnummer
 * @param int    $data['customer_id'] Kunden-ID (optional)
 * @param string $data['document_base64'] Datei als Base64
 * @param string $data['filename'] Dateiname
 * @param int    $data['template_id'] genehmigtes Dokument-Template
 * @param array  $data['parameters'] Template-Platzhalter {{1}}, {{2}}, ...
 * @param string $data['record_table'] Beleg-Tabelle (oe, ar, ap, delivery_orders) für die Versandanzeige (optional)
 * @param int    $data['record_id'] Beleg-ID (optional)
 * @testdata {"to": "+491234567890", "customer_id": 1, "document_base64": "...", "filename": "Rechnung_123.pdf", "template_id": 1, "parameters": ["Herr Mueller", "R-123", "137.00"], "record_table": "ar", "record_id": 1}
 */
function _sendWhatsAppDocumentRaw($data) {
    $db = DbhCompany::begin();
    $config = _getWhatsAppConfig();

    $accessToken = $config['whatsapp_access_token'] ?? '';
    $phoneNumberId = $config['whatsapp_phone_number_id'] ?? '';
    $countryCode = $config['whatsapp_country_code'] ?? '49';

    if (empty($accessToken) || empty($phoneNumberId)) {
        resultInfo(false, 'WHATSAPP_NOT_CONFIGURED', 'WhatsApp Business API ist nicht konfiguriert');
        return;
    }

    $to = _normalizePhone($data['to'] ?? '', $countryCode);
    $customerId = (int)($data['customer_id'] ?? 0);
    $documentBase64 = $data['document_base64'] ?? '';
    $filename = trim($data['filename'] ?? 'Dokument.pdf');
    $templateId = (int)($data['template_id'] ?? 0);
    $parameters = $data['parameters'] ?? [];
    $recordTable = in_array($data['record_table'] ?? '', ['oe', 'ar', 'ap', 'delivery_orders'], true) ? $data['record_table'] : null;
    $recordId = (int)($data['record_id'] ?? 0);

    // writeLog("=== sendWhatsAppDocument ===");
    // writeLog("to: {$to}, filename: {$filename}, customerId: {$customerId}, templateId: {$templateId}, base64len: " . strlen($documentBase64));

    if (empty($to)) {
        resultInfo(false, 'INVALID_INPUT', 'Telefonnummer ist erforderlich');
        return;
    }

    if (empty($documentBase64)) {
        // writeLog("ABORT: Kein Dokument (base64 leer)");
        resultInfo(false, 'INVALID_INPUT', 'Kein Dokument angegeben');
        return;
    }

    if ($templateId <= 0) {
        resultInfo(false, 'INVALID_INPUT', 'Template ist erforderlich');
        return;
    }

    // Template laden
    $template = $db->getOne(
        "SELECT name, language, body_text FROM whatsapp_templates WHERE id = :id AND status = 'approved'",
        [':id' => $templateId]
    );

    if (!$template) {
        resultInfo(false, 'TEMPLATE_NOT_FOUND', 'Genehmigtes Template nicht gefunden');
        return;
    }

    // 1. Dokument bei Meta hochladen
    $binaryData = base64_decode($documentBase64);
    if ($binaryData === false) {
        resultInfo(false, 'INVALID_INPUT', 'Ungültige Base64-Daten');
        return;
    }

    // MIME-Type anhand der Dateiendung bestimmen
    $extLower = strtolower(pathinfo($filename, PATHINFO_EXTENSION));
    $mimeMap = [
        'jpg' => 'image/jpeg', 'jpeg' => 'image/jpeg', 'png' => 'image/png',
        'webp' => 'image/webp', 'gif' => 'image/gif',
        'mp4' => 'video/mp4', '3gp' => 'video/3gpp',
        'ogg' => 'audio/ogg', 'mp3' => 'audio/mpeg',
        'pdf' => 'application/pdf',
    ];
    $mime = $mimeMap[$extLower] ?? 'application/pdf';
    $isImage = str_starts_with($mime, 'image/');

    $uploadUrl = "https://graph.facebook.com/v21.0/{$phoneNumberId}/media";

    // Temporaere Datei fuer cURL Upload
    $tmpFile = tempnam(sys_get_temp_dir(), 'wa_doc_');
    file_put_contents($tmpFile, $binaryData);

    $cfile = new CURLFile($tmpFile, $mime, $filename);

    $ch = curl_init($uploadUrl);
    curl_setopt_array($ch, [
        CURLOPT_POST => true,
        CURLOPT_POSTFIELDS => [
            'messaging_product' => 'whatsapp',
            'file' => $cfile,
            'type' => $mime
        ],
        CURLOPT_HTTPHEADER => [
            'Authorization: Bearer ' . $accessToken
        ],
        CURLOPT_RETURNTRANSFER => true,
        CURLOPT_TIMEOUT => 60,
    ]);

    $uploadResponse = curl_exec($ch);
    $uploadHttpCode = curl_getinfo($ch, CURLINFO_HTTP_CODE);
    $uploadError = curl_error($ch);
    curl_close($ch);
    unlink($tmpFile);

    if ($uploadError) {
        resultInfo(false, 'WHATSAPP_UPLOAD_ERROR', $uploadError);
        return;
    }

    $uploadData = json_decode($uploadResponse, true);

    if ($uploadHttpCode !== 200 || empty($uploadData['id'])) {
        $errorMsg = $uploadData['error']['message'] ?? 'Fehler beim Hochladen des Dokuments';
        $errorDetail = "HTTP {$uploadHttpCode}: {$errorMsg}";
        error_log("WhatsApp Upload Error: " . json_encode($uploadData));
        resultInfo(false, 'WHATSAPP_UPLOAD_ERROR', $errorDetail);
        return;
    }

    $mediaId = $uploadData['id'];
    // writeLog("Upload OK: mediaId={$mediaId}");

    // 2. Template-Nachricht mit Dokument-Header senden
    $langCode = ($template['language'] ?? 'de') === 'de' ? 'de' : 'en';
    $components = [];

    // Header: Dokument oder Bild je nach MIME-Type
    if ($isImage) {
        $components[] = [
            'type' => 'header',
            'parameters' => [[
                'type' => 'image',
                'image' => ['id' => $mediaId]
            ]]
        ];
    } else {
        $components[] = [
            'type' => 'header',
            'parameters' => [[
                'type' => 'document',
                'document' => [
                    'id' => $mediaId,
                    'filename' => $filename
                ]
            ]]
        ];
    }

    // Body-Parameter
    if (!empty($parameters)) {
        $bodyParams = [];
        foreach ($parameters as $val) {
            // Meta verbietet Zeilenumbrüche, Tabs und >4 aufeinanderfolgende Leerzeichen in Template-Parametern
            $sanitized = str_replace(["\r\n", "\r", "\n", "\t"], ' ', (string)$val);
            $sanitized = preg_replace('/\s{5,}/', '    ', $sanitized);
            $bodyParams[] = ['type' => 'text', 'text' => $sanitized];
        }
        $components[] = ['type' => 'body', 'parameters' => $bodyParams];
    }

    $payload = json_encode([
        'messaging_product' => 'whatsapp',
        'to' => ltrim($to, '+'),
        'type' => 'template',
        'template' => [
            'name' => $template['name'],
            'language' => ['code' => $langCode],
            'components' => $components
        ]
    ]);

    // writeLog("Template+Dokument Payload: " . $payload);

    $messageUrl = "https://graph.facebook.com/v21.0/{$phoneNumberId}/messages";
    $ch = curl_init($messageUrl);
    curl_setopt_array($ch, [
        CURLOPT_POST => true,
        CURLOPT_POSTFIELDS => $payload,
        CURLOPT_HTTPHEADER => [
            'Authorization: Bearer ' . $accessToken,
            'Content-Type: application/json'
        ],
        CURLOPT_RETURNTRANSFER => true,
        CURLOPT_TIMEOUT => 30,
    ]);

    $response = curl_exec($ch);
    $httpCode = curl_getinfo($ch, CURLINFO_HTTP_CODE);
    $curlError = curl_error($ch);
    curl_close($ch);

    if ($curlError) {
        resultInfo(false, 'WHATSAPP_CURL_ERROR', $curlError);
        return;
    }

    $responseData = json_decode($response, true);
    // writeLog("Template+Dokument Response HTTP {$httpCode}: " . mb_substr($response, 0, 300));

    if ($httpCode !== 200 || !isset($responseData['messages'][0]['id'])) {
        $errorMsg = $responseData['error']['message'] ?? 'Unbekannter Fehler';
        $errorDetail = "HTTP {$httpCode}: {$errorMsg}";
        if (!empty($responseData['error']['error_data']['details'])) {
            $errorDetail .= ' — ' . $responseData['error']['error_data']['details'];
        }
        // writeLog("Template+Dokument FEHLER: {$errorDetail}");
        resultInfo(false, 'WHATSAPP_API_ERROR', $errorDetail);
        return;
    }

    $waMessageId = $responseData['messages'][0]['id'];
    // writeLog("Template+Dokument gesendet: waMessageId={$waMessageId}");

    // Ausgehende Datei lokal speichern fuer Chat-Anzeige
    $localMediaUrl = $mediaId;
    if ($customerId > 0) {
        $dataDir = fmDataDir();
        $waDir = $dataDir . '/customers/' . $customerId . '/whatsapp';
        if (!is_dir($waDir)) mkdir($waDir, 0755, true);
        $localFile = $waDir . '/' . $filename;
        if (file_exists($localFile)) {
            $pi = pathinfo($filename);
            $base = $pi['filename'];
            $ext = isset($pi['extension']) ? '.' . $pi['extension'] : '';
            $c = 1;
            while (file_exists($waDir . '/' . $base . '_' . $c . $ext)) $c++;
            $localFile = $waDir . '/' . $base . '_' . $c . $ext;
        }
        if (file_put_contents($localFile, $binaryData) !== false) {
            $localMediaUrl = 'customers/' . $customerId . '/whatsapp/' . basename($localFile);
        }
    }

    // Gerenderten Text fuer Chat-Anzeige
    $renderedText = $template['body_text'];
    foreach ($parameters as $i => $val) {
        $renderedText = str_replace('{{' . ($i + 1) . '}}', $val, $renderedText);
    }
    $renderedText = _replaceSystemPlaceholders($renderedText, $customerId);

    // In DB speichern: message_text = Dateiname (fuer Chat-Anzeige), media_caption = gerenderter Text
    $msgType = $isImage ? 'image' : 'document';
    $msgRow = $db->getOne(
        "INSERT INTO whatsapp_messages (wa_message_id, direction, phone_number, customer_id, message_type, message_text, media_url, media_mime_type, media_caption, status, itime)
         VALUES (:wa_id, 'O', :phone, :customer_id, :msg_type, :filename, :media_url, :mime, :caption, 'sent', NOW())
         RETURNING id",
        [
            ':wa_id' => $waMessageId,
            ':phone' => $to,
            ':customer_id' => $customerId > 0 ? $customerId : null,
            ':msg_type' => $msgType,
            ':filename' => $filename,
            ':media_url' => $localMediaUrl,
            ':mime' => $mime,
            ':caption' => $renderedText
        ]
    );

    // Verknüpfung zum Beleg — daraus speist sich die Versandanzeige in der Faktura
    $msgId = (int)($msgRow['id'] ?? 0);
    if ($msgId && $recordTable && $recordId > 0) {
        $db->execute(
            "INSERT INTO record_links (from_table, from_id, to_table, to_id) VALUES (:ft, :fid, 'whatsapp_messages', :tid)",
            [':ft' => $recordTable, ':fid' => $recordId, ':tid' => $msgId]
        );
    }

    resultInfo(true, '', [
        'wa_message_id' => $waMessageId,
        'status' => 'sent',
        'rendered_text' => $renderedText,
        'media_url' => $localMediaUrl,
        'mime_type' => $mime
    ]);
}

/**
 * Dokument im Chat senden (regulaere Document-Message, erfordert 24h-Fenster)
 *
 * @param string $data['to'] Telefonnummer
 * @param string $data['message'] Begleittext (Caption, optional)
 * @param int    $data['customer_id'] Kunden-ID (optional)
 * @param string $data['document_base64'] Datei als Base64
 * @param string $data['filename'] Dateiname
 * @testdata {"to": "+491234567890", "document_base64": "...", "filename": "Dokument.pdf"}
 */
function _sendWhatsAppChatDocumentRaw($data) {
    $db = DbhCompany::begin();
    $config = _getWhatsAppConfig();

    $accessToken = $config['whatsapp_access_token'] ?? '';
    $phoneNumberId = $config['whatsapp_phone_number_id'] ?? '';
    $countryCode = $config['whatsapp_country_code'] ?? '49';

    if (empty($accessToken) || empty($phoneNumberId)) {
        resultInfo(false, 'WHATSAPP_NOT_CONFIGURED', 'WhatsApp Business API ist nicht konfiguriert');
        return;
    }

    $to = _normalizePhone($data['to'] ?? '', $countryCode);
    $message = trim($data['message'] ?? '');
    $customerId = (int)($data['customer_id'] ?? 0);
    $documentBase64 = $data['document_base64'] ?? '';
    $filename = trim($data['filename'] ?? 'Dokument.pdf');

    if (empty($to)) { resultInfo(false, 'INVALID_INPUT', 'Telefonnummer ist erforderlich'); return; }
    if (empty($documentBase64)) { resultInfo(false, 'INVALID_INPUT', 'Kein Dokument angegeben'); return; }

    // 24h-Fenster pruefen
    $lastInbound = $db->getOne(
        "SELECT itime FROM whatsapp_messages
         WHERE phone_number = :phone AND direction = 'I'
         ORDER BY itime DESC LIMIT 1",
        [':phone' => $to]
    );
    $windowOpen = $lastInbound && strtotime($lastInbound['itime']) >= strtotime('-24 hours');

    // MIME-Type anhand der Dateiendung bestimmen (frueher, fuer Template-Auswahl)
    $extLower = strtolower(pathinfo($filename, PATHINFO_EXTENSION));
    $mimeMap = [
        'jpg' => 'image/jpeg', 'jpeg' => 'image/jpeg', 'png' => 'image/png',
        'webp' => 'image/webp', 'gif' => 'image/gif',
        'mp4' => 'video/mp4', '3gp' => 'video/3gpp',
        'ogg' => 'audio/ogg', 'mp3' => 'audio/mpeg',
        'pdf' => 'application/pdf',
    ];
    $mime = $mimeMap[$extLower] ?? 'application/pdf';
    $isImage = str_starts_with($mime, 'image/');

    // Ausserhalb des 24h-Fensters: Fallback auf Template-Versand
    if (!$windowOpen) {
        // Header-Typ muss zum Medientyp passen
        $requiredHeaderType = $isImage ? 'IMAGE' : 'DOCUMENT';
        $configKey = $isImage ? 'whatsapp_tpl_chat_image' : 'whatsapp_tpl_chat_document';

        // Konfiguriertes Template aus defaults_oserp laden
        $configTplId = $db->getOne(
            "SELECT value FROM defaults_oserp WHERE key = :key",
            [':key' => $configKey]
        );
        $tplId = (int)($configTplId['value'] ?? 0);

        $docTemplate = null;
        if ($tplId > 0) {
            $docTemplate = $db->getOne(
                "SELECT id, body_text FROM whatsapp_templates
                 WHERE id = :id AND header_type = :htype AND status = 'approved'",
                [':id' => $tplId, ':htype' => $requiredHeaderType]
            );
        }

        // Fallback: erstbestes genehmigtes Template mit passendem Header-Typ
        if (!$docTemplate) {
            $docTemplate = $db->getOne(
                "SELECT id, body_text FROM whatsapp_templates
                 WHERE header_type = :htype AND status = 'approved'
                 ORDER BY is_default DESC, id ASC LIMIT 1",
                [':htype' => $requiredHeaderType]
            );
        }

        if (!$docTemplate) {
            $typeLabel = $isImage ? 'Bild' : 'Dokument';
            resultInfo(false, 'WHATSAPP_WINDOW_CLOSED', "Das 24h-Nachrichtenfenster ist geschlossen und kein genehmigtes {$typeLabel}-Template vorhanden.");
            return;
        }

        // Anzahl der Platzhalter im Template-Body ermitteln
        $paramCount = 0;
        if (preg_match_all('/\{\{\d+\}\}/', $docTemplate['body_text'] ?? '', $matches)) {
            $paramCount = count(array_unique($matches[0]));
        }

        // Kundenname fuer Platzhalter {{1}} ermitteln
        $customerName = '';
        if ($customerId > 0) {
            $customer = $db->getOne(
                "SELECT name FROM customer WHERE id = :id",
                [':id' => $customerId]
            );
            $customerName = $customer['name'] ?? '';
        }

        // Template-Parameter befuellen: {{1}}=Name, {{2}}=eingegebener Text
        $fallbackParams = [];
        for ($i = 0; $i < $paramCount; $i++) {
            if ($i === 0) {
                $fallbackParams[] = $customerName ?: 'Kunde';
            } elseif ($i === 1) {
                $fallbackParams[] = !empty($message) ? $message : 'anbei Ihr Dokument.';
            } else {
                $fallbackParams[] = '-';
            }
        }

        $data['template_id'] = $docTemplate['id'];
        $data['parameters'] = $fallbackParams;
        sendWhatsAppDocument($data);
        return;
    }

    // Dokument bei Meta hochladen
    $binaryData = base64_decode($documentBase64);
    if ($binaryData === false) { resultInfo(false, 'INVALID_INPUT', 'Ungueltige Base64-Daten'); return; }

    $uploadUrl = "https://graph.facebook.com/v21.0/{$phoneNumberId}/media";
    $tmpFile = tempnam(sys_get_temp_dir(), 'wa_doc_');
    file_put_contents($tmpFile, $binaryData);

    $extLower = strtolower(pathinfo($filename, PATHINFO_EXTENSION));
    $mimeMap = [
        'jpg' => 'image/jpeg', 'jpeg' => 'image/jpeg', 'png' => 'image/png',
        'webp' => 'image/webp', 'gif' => 'image/gif',
        'mp4' => 'video/mp4', '3gp' => 'video/3gpp',
        'ogg' => 'audio/ogg', 'mp3' => 'audio/mpeg',
        'pdf' => 'application/pdf',
    ];
    $mime = $mimeMap[$extLower] ?? 'application/pdf';

    $cfile = new CURLFile($tmpFile, $mime, $filename);
    $ch = curl_init($uploadUrl);
    curl_setopt_array($ch, [
        CURLOPT_POST => true,
        CURLOPT_POSTFIELDS => ['messaging_product' => 'whatsapp', 'file' => $cfile, 'type' => $mime],
        CURLOPT_HTTPHEADER => ['Authorization: Bearer ' . $accessToken],
        CURLOPT_RETURNTRANSFER => true,
        CURLOPT_TIMEOUT => 60,
    ]);
    $uploadResponse = curl_exec($ch);
    $uploadHttpCode = curl_getinfo($ch, CURLINFO_HTTP_CODE);
    curl_close($ch);
    unlink($tmpFile);

    $uploadData = json_decode($uploadResponse, true);
    if ($uploadHttpCode !== 200 || empty($uploadData['id'])) {
        $errorMsg = $uploadData['error']['message'] ?? 'Fehler beim Hochladen';
        resultInfo(false, 'WHATSAPP_UPLOAD_ERROR', "HTTP {$uploadHttpCode}: {$errorMsg}");
        return;
    }

    $mediaId = $uploadData['id'];

    // Nachrichtentyp bestimmen: Bild, Sprachnachricht/Audio und Video gehen als
    // solche raus (abspielbar), alles andere als Dokument. Audio kennt keinen
    // Begleittext und geht deshalb nur ohne Text als Audio.
    $isImage = str_starts_with($mime, 'image/');
    if ($isImage) {
        $msgType = 'image';
    } elseif (str_starts_with($mime, 'audio/') && empty($message)) {
        $msgType = 'audio';
    } elseif (str_starts_with($mime, 'video/')) {
        $msgType = 'video';
    } else {
        $msgType = 'document';
    }

    $messageUrl = "https://graph.facebook.com/v21.0/{$phoneNumberId}/messages";
    $sendAs = function (string $type) use ($messageUrl, $accessToken, $to, $mediaId, $filename, $message): array {
        $media = ['id' => $mediaId];
        if ($type === 'document') $media['filename'] = $filename;
        if ($type !== 'audio' && !empty($message)) $media['caption'] = $message;
        $payload = ['messaging_product' => 'whatsapp', 'to' => ltrim($to, '+'), 'type' => $type, $type => $media];

        $ch = curl_init($messageUrl);
        curl_setopt_array($ch, [
            CURLOPT_POST => true,
            CURLOPT_POSTFIELDS => json_encode($payload),
            CURLOPT_HTTPHEADER => ['Authorization: Bearer ' . $accessToken, 'Content-Type: application/json'],
            CURLOPT_RETURNTRANSFER => true,
            CURLOPT_TIMEOUT => 30,
        ]);
        $response = curl_exec($ch);
        $httpCode = curl_getinfo($ch, CURLINFO_HTTP_CODE);
        curl_close($ch);
        return [$httpCode, json_decode((string)$response, true)];
    };

    [$httpCode, $responseData] = $sendAs($msgType);
    // Nimmt Meta die Datei nicht als Audio/Video an (Codec), dann als Dokument
    if (($httpCode !== 200 || !isset($responseData['messages'][0]['id'])) && in_array($msgType, ['audio', 'video'], true)) {
        $msgType = 'document';
        [$httpCode, $responseData] = $sendAs($msgType);
    }
    if ($httpCode !== 200 || !isset($responseData['messages'][0]['id'])) {
        $errorMsg = $responseData['error']['message'] ?? 'Unbekannter Fehler';
        resultInfo(false, 'WHATSAPP_API_ERROR', "HTTP {$httpCode}: {$errorMsg}");
        return;
    }

    $waMessageId = $responseData['messages'][0]['id'];

    // Ausgehende Datei lokal speichern fuer Chat-Anzeige
    $localMediaUrl = $mediaId;
    if ($customerId > 0) {
        $dataDir = fmDataDir();
        $waDir = $dataDir . '/customers/' . $customerId . '/whatsapp';
        if (!is_dir($waDir)) mkdir($waDir, 0755, true);
        $localFile = $waDir . '/' . $filename;
        if (file_exists($localFile)) {
            $pi = pathinfo($filename);
            $base = $pi['filename'];
            $ext = isset($pi['extension']) ? '.' . $pi['extension'] : '';
            $c = 1;
            while (file_exists($waDir . '/' . $base . '_' . $c . $ext)) $c++;
            $localFile = $waDir . '/' . $base . '_' . $c . $ext;
        }
        $binaryData = base64_decode($documentBase64);
        if ($binaryData !== false && file_put_contents($localFile, $binaryData) !== false) {
            $localMediaUrl = 'customers/' . $customerId . '/whatsapp/' . basename($localFile);
        }
    }

    $db->execute(
        "INSERT INTO whatsapp_messages (wa_message_id, direction, phone_number, customer_id, message_type, message_text, media_url, media_mime_type, media_caption, status, itime)
         VALUES (:wa_id, 'O', :phone, :customer_id, :msg_type, :filename, :media_url, :mime, :caption, 'sent', NOW())",
        [
            ':wa_id' => $waMessageId, ':phone' => $to,
            ':customer_id' => $customerId > 0 ? $customerId : null,
            ':msg_type' => $msgType, ':filename' => $filename,
            ':media_url' => $localMediaUrl, ':mime' => $mime,
            ':caption' => $message ?: null
        ]
    );

    resultInfo(true, '', ['wa_message_id' => $waMessageId, 'status' => 'sent', 'media_url' => $localMediaUrl, 'mime_type' => $mime]);
}

// ============================================================================
// TEMPLATE MANAGEMENT
// ============================================================================

/**
 * Alle WhatsApp-Templates laden
 *
 * @testdata {}
 */
function getWhatsAppTemplates($data) {
    $db = DbhCompany::begin();

    $templates = $db->getAll(
        "SELECT id, name, display_name, category, submitted_category, language, header_type, header_text, body_text,
                footer_text, status, meta_template_id, rejection_reason,
                is_default, template_type, example_values, buttons, itime, mtime
         FROM whatsapp_templates
         ORDER BY template_type, display_name"
    );

    resultInfo(true, '', ['templates' => $templates]);
}

/**
 * Nur genehmigte Templates laden (fuer Auswahl beim Senden)
 *
 * @param string $data['template_type'] Optional: Filter nach Typ (invoice, reminder, etc.)
 * @testdata {"template_type": ""}
 */
function getApprovedTemplates($data) {
    $db = DbhCompany::begin();
    $templateType = trim($data['template_type'] ?? '');

    $params = [];
    $typeFilter = '';
    if (!empty($templateType)) {
        $typeFilter = 'AND template_type = :type';
        $params[':type'] = $templateType;
    }

    $templates = $db->getAll(
        "SELECT id, name, display_name, body_text, header_text, footer_text, template_type, example_values
         FROM whatsapp_templates
         WHERE status = 'approved' $typeFilter
         ORDER BY template_type, display_name",
        $params
    );

    resultInfo(true, '', ['templates' => $templates]);
}

/**
 * WhatsApp-Template speichern und bei Meta einreichen
 *
 * @param int    $data['id'] Template-ID (0 fuer neu)
 * @param string $data['name'] Template-Name (lowercase, underscores)
 * @param string $data['display_name'] Anzeigename
 * @param string $data['category'] UTILITY oder MARKETING
 * @param string $data['language'] Sprachcode (de, en)
 * @param string $data['header_text'] Header-Text (optional)
 * @param string $data['body_text'] Body mit {{1}}, {{2}} Platzhaltern
 * @param string $data['footer_text'] Footer-Text (optional)
 * @param string $data['template_type'] general, invoice, order, reminder, info
 * @param bool   $data['submit_to_meta'] Bei Meta einreichen
 * @testdata {"id": 0, "name": "test_template", "display_name": "Test", "body_text": "Hallo {{1}}", "submit_to_meta": false}
 */
function saveWhatsAppTemplate($data) {
    $db = DbhCompany::begin();

    $tpl = $data['template'] ?? $data;

    $id = (int)($tpl['id'] ?? 0);
    $name = strtolower(preg_replace('/[^a-z0-9_]/', '_', strtolower(trim($tpl['name'] ?? ''))));
    $displayName = trim($tpl['display_name'] ?? '');
    $category = in_array($tpl['category'] ?? '', ['UTILITY', 'MARKETING', 'AUTHENTICATION']) ? $tpl['category'] : 'UTILITY';
    $language = trim($tpl['language'] ?? 'de');
    $headerType = in_array(strtoupper($tpl['header_type'] ?? ''), ['TEXT', 'DOCUMENT', 'IMAGE', 'VIDEO']) ? strtoupper($tpl['header_type']) : null;
    $headerText = trim($tpl['header_text'] ?? '') ?: null;
    $bodyText = trim($tpl['body_text'] ?? '');
    $footerText = trim($tpl['footer_text'] ?? '') ?: null;
    $templateType = trim($tpl['template_type'] ?? 'general');
    $exampleValues = json_encode($tpl['example_values'] ?? new \stdClass());
    $submitToMeta = (bool)($tpl['submit_to_meta'] ?? false);
    $buttons = _whatsappTemplateButtons($tpl['buttons'] ?? []);

    if (empty($name) || empty($bodyText)) {
        resultInfo(false, 'INVALID_INPUT', 'Name und Nachrichtentext sind erforderlich');
        return;
    }

    if (empty($displayName)) {
        $displayName = $name;
    }

    if ($id > 0) {
        // Update
        $db->execute(
            "UPDATE whatsapp_templates
             SET name = :name, display_name = :display_name, category = :category,
                 language = :language, header_type = :header_type, header_text = :header, body_text = :body,
                 footer_text = :footer, template_type = :ttype, example_values = :examples,
                 buttons = CAST(:buttons AS jsonb), mtime = NOW()
             WHERE id = :id",
            [
                ':name' => $name, ':display_name' => $displayName, ':category' => $category,
                ':language' => $language, ':header_type' => $headerType, ':header' => $headerText, ':body' => $bodyText,
                ':footer' => $footerText, ':ttype' => $templateType, ':examples' => $exampleValues,
                ':buttons' => json_encode($buttons), ':id' => $id
            ]
        );
    } else {
        // Insert
        $row = $db->getOne(
            "INSERT INTO whatsapp_templates (name, display_name, category, language, header_type, header_text, body_text, footer_text, template_type, example_values, status, buttons)
             VALUES (:name, :display_name, :category, :language, :header_type, :header, :body, :footer, :ttype, :examples, 'draft', CAST(:buttons AS jsonb))
             ON CONFLICT (name, language) DO UPDATE
             SET display_name = EXCLUDED.display_name, category = EXCLUDED.category,
                 header_type = EXCLUDED.header_type, header_text = EXCLUDED.header_text, body_text = EXCLUDED.body_text,
                 footer_text = EXCLUDED.footer_text, template_type = EXCLUDED.template_type,
                 example_values = EXCLUDED.example_values, buttons = EXCLUDED.buttons, mtime = NOW()
             RETURNING id",
            [
                ':name' => $name, ':display_name' => $displayName, ':category' => $category,
                ':language' => $language, ':header_type' => $headerType, ':header' => $headerText, ':body' => $bodyText,
                ':footer' => $footerText, ':ttype' => $templateType, ':examples' => $exampleValues,
                ':buttons' => json_encode($buttons)
            ]
        );
        $id = (int)$row['id'];
    }

    // Bei Meta einreichen
    if ($submitToMeta) {
        $metaResult = _submitTemplateToMeta($id);
        if (!$metaResult['success']) {
            resultInfo(false, 'META_SUBMIT_ERROR', $metaResult['error']);
            return;
        }
    }

    resultInfo(true, '', ['id' => $id]);
}

/**
 * WhatsApp-Template loeschen
 *
 * @param int $data['id'] Template-ID
 * @testdata {"id": 1}
 */
function deleteWhatsAppTemplate($data) {
    $db = DbhCompany::begin();
    $id = (int)($data['id'] ?? 0);

    if ($id <= 0) {
        resultInfo(false, 'INVALID_INPUT', 'Template-ID ist erforderlich');
        return;
    }

    // Template-Info laden (fuer Meta-Loeschung)
    $template = $db->getOne("SELECT name, meta_template_id FROM whatsapp_templates WHERE id = :id", [':id' => $id]);
    if (!$template) {
        resultInfo(false, 'NOT_FOUND', 'Template nicht gefunden');
        return;
    }

    // Bei Meta loeschen wenn vorhanden
    if (!empty($template['meta_template_id'])) {
        _deleteTemplateFromMeta($template['name']);
    }

    $db->execute("DELETE FROM whatsapp_templates WHERE id = :id", [':id' => $id]);
    resultInfo(true, '');
}

/**
 * Template bei Meta einreichen
 *
 * @param int $data['id'] Template-ID
 * @testdata {"id": 1}
 */
function submitTemplateToMeta($data) {
    $id = (int)($data['id'] ?? 0);
    if ($id <= 0) {
        resultInfo(false, 'INVALID_INPUT', 'Template-ID ist erforderlich');
        return;
    }

    $result = _submitTemplateToMeta($id);
    if ($result['success']) {
        resultInfo(true, '', ['meta_template_id' => $result['meta_template_id']]);
    } else {
        resultInfo(false, 'META_SUBMIT_ERROR', $result['error']);
    }
}

/**
 * Templates von Meta synchronisieren (Status aktualisieren)
 *
 * @testdata {}
 */
function syncWhatsAppTemplates($data) {
    $db = DbhCompany::begin();
    $config = _getWhatsAppConfig();

    $accessToken = $config['whatsapp_access_token'] ?? '';
    $wabaId = $config['whatsapp_business_account_id'] ?? '';

    if (empty($accessToken) || empty($wabaId)) {
        resultInfo(false, 'WHATSAPP_NOT_CONFIGURED', 'WhatsApp Business API ist nicht konfiguriert');
        return;
    }

    $url = "https://graph.facebook.com/v21.0/{$wabaId}/message_templates?limit=250";
    $ch = curl_init($url);
    curl_setopt_array($ch, [
        CURLOPT_HTTPHEADER => ['Authorization: Bearer ' . $accessToken],
        CURLOPT_RETURNTRANSFER => true,
        CURLOPT_TIMEOUT => 30,
    ]);

    $response = curl_exec($ch);
    $httpCode = curl_getinfo($ch, CURLINFO_HTTP_CODE);
    curl_close($ch);

    if ($httpCode !== 200) {
        $responseData = json_decode($response, true);
        $errorMsg = $responseData['error']['message'] ?? 'Fehler beim Abrufen der Templates';
        resultInfo(false, 'META_SYNC_ERROR', "HTTP {$httpCode}: {$errorMsg}");
        return;
    }

    $responseData = json_decode($response, true);
    $metaTemplates = $responseData['data'] ?? [];
    $synced = 0;

    foreach ($metaTemplates as $mt) {
        $metaName = $mt['name'] ?? '';
        $metaStatus = strtolower($mt['status'] ?? 'pending');
        $metaId = $mt['id'] ?? '';
        $metaLang = 'de'; // Default
        if (!empty($mt['language'])) {
            $metaLang = substr($mt['language'], 0, 2); // de_DE -> de
        }
        $rejectionReason = $mt['rejected_reason'] ?? null;

        // Map Meta status to our status
        $statusMap = [
            'approved' => 'approved',
            'rejected' => 'rejected',
            'pending' => 'pending',
            'pending_deletion' => 'rejected',
            'deleted' => 'rejected',
            'disabled' => 'rejected',
            'paused' => 'approved', // paused is still approved, just temporarily disabled
        ];
        $localStatus = $statusMap[$metaStatus] ?? 'pending';

        // Extract body text from components
        $bodyText = '';
        $headerText = null;
        $footerText = null;
        foreach ($mt['components'] ?? [] as $comp) {
            if ($comp['type'] === 'BODY') $bodyText = $comp['text'] ?? '';
            if ($comp['type'] === 'HEADER' && ($comp['format'] ?? '') === 'TEXT') $headerText = $comp['text'] ?? null;
            if ($comp['type'] === 'FOOTER') $footerText = $comp['text'] ?? null;
        }

        if (empty($metaName) || empty($bodyText)) continue;

        // Upsert in lokale DB
        $db->execute(
            "INSERT INTO whatsapp_templates (name, display_name, category, language, header_text, body_text, footer_text, status, meta_template_id, rejection_reason, mtime)
             VALUES (:name, :display_name, :category, :language, :header, :body, :footer, :status, :meta_id, :rejection, NOW())
             ON CONFLICT (name, language) DO UPDATE
             SET status = EXCLUDED.status, meta_template_id = EXCLUDED.meta_template_id,
                 category = EXCLUDED.category,
                 rejection_reason = EXCLUDED.rejection_reason, body_text = EXCLUDED.body_text,
                 header_text = EXCLUDED.header_text, footer_text = EXCLUDED.footer_text,
                 mtime = NOW()",
            [
                ':name' => $metaName, ':display_name' => ucfirst(str_replace('_', ' ', $metaName)),
                ':category' => $mt['category'] ?? 'UTILITY', ':language' => $metaLang,
                ':header' => $headerText, ':body' => $bodyText, ':footer' => $footerText,
                ':status' => $localStatus, ':meta_id' => $metaId,
                ':rejection' => $rejectionReason
            ]
        );
        $synced++;
    }

    resultInfo(true, '', ['synced' => $synced, 'total_from_meta' => count($metaTemplates)]);
}

/**
 * Standard-Templates laden (Vorbelegung)
 *
 * @testdata {}
 */
function loadDefaultTemplates($data) {
    $db = DbhCompany::begin();

    $defaults = [
        ['name' => 'allgemeine_info', 'display_name' => 'Chat', 'header_type' => null, 'body_text' => "Hallo {{1}},\n\nwir moechten Sie ueber Folgendes informieren:\n\n{{2}}\n\nBei Fragen stehen wir Ihnen gerne zur Verfuegung.\n\nMit freundlichen Gruessen\n{{3}}", 'template_type' => 'chat', 'category' => 'UTILITY'],
        ['name' => 'dokument_senden', 'display_name' => 'Dokument senden', 'header_type' => 'DOCUMENT', 'body_text' => 'Hallo {{1}}, anbei erhalten Sie {{2}} ueber {{3}} EUR. Bei Fragen stehen wir Ihnen gerne zur Verfuegung.', 'template_type' => 'document', 'category' => 'UTILITY'],
        ['name' => 'chat_dokument', 'display_name' => 'Chat-Dokument', 'header_type' => 'DOCUMENT', 'body_text' => "Hallo {{1}},\n\n{{2}}", 'template_type' => 'chat_document', 'category' => 'UTILITY'],
        ['name' => 'chat_bild', 'display_name' => 'Chat-Bild', 'header_type' => 'IMAGE', 'body_text' => "Hallo {{1}},\n\n{{2}}", 'template_type' => 'chat_image', 'category' => 'UTILITY'],
        ['name' => 'hu_erinnerung', 'display_name' => 'HU-Erinnerung', 'header_type' => null, 'body_text' => 'Hallo {{1}}, die HU fuer Ihr Fahrzeug ({{2}}) laeuft am {{3}} ab. Bitte vereinbaren Sie einen Termin.', 'template_type' => 'hu', 'category' => 'UTILITY'],
        ['name' => 'termin_erinnerung', 'display_name' => 'Terminerinnerung', 'header_type' => null, 'body_text' => 'Hallo {{1}}, wir moechten Sie an Ihren Termin am {{2}} um {{3}} Uhr erinnern.', 'template_type' => 'reminder', 'category' => 'UTILITY'],
        ['name' => 'termin_bestaetigung', 'display_name' => 'Terminbestaetigung', 'header_type' => null, 'body_text' => 'Hallo {{1}}, Ihr Termin am {{2}} um {{3}} Uhr ist bestaetigt. Wir freuen uns auf Ihren Besuch.', 'template_type' => 'appointment_confirm', 'category' => 'UTILITY'],
        ['name' => 'adresse_senden', 'display_name' => 'Adresse senden (alt)', 'header_type' => null, 'body_text' => "Hallo {{1}},\n\nhier finden Sie unsere Adresse:\n\n{{2}}\n\nMit freundlichen Gruessen\n{{3}}", 'template_type' => 'general', 'category' => 'UTILITY'],
        ['name' => 'adresse_senden_v2', 'display_name' => 'Adresse senden', 'header_type' => null, 'body_text' => "Hallo {{1}},\n\nhier finden Sie unsere Adresse:\n\n{{2}}\n\n{{3}}\n\nMit freundlichen Gruessen\n{{4}}", 'template_type' => 'address', 'category' => 'UTILITY'],
        // Erinnerungen mit persönlichem Link ins Kundenportal ({{4}}). Sachlich
        // gehalten: der Hinweis auf das Kundenkonto gehört zum Vorgang, keine
        // Werbung — sonst stuft Meta die Vorlage als MARKETING ein
        ['name' => 'termin_erinnerung_konto', 'display_name' => 'Terminerinnerung mit Kundenkonto', 'header_type' => null, 'body_text' => 'Hallo {{1}}, wir möchten Sie an Ihren Termin am {{2}} um {{3}} Uhr erinnern. Ihre Aufträge und Rechnungen finden Sie in Ihrem Kundenkonto: {{4}} Können Sie den Termin nicht wahrnehmen, rufen Sie uns bitte an.', 'template_type' => 'reminder', 'category' => 'UTILITY'],
        ['name' => 'hu_erinnerung_konto', 'display_name' => 'HU-Erinnerung mit Kundenkonto', 'header_type' => null, 'body_text' => 'Hallo {{1}}, die Hauptuntersuchung für Ihr Fahrzeug ({{2}}) läuft am {{3}} ab. Bitte vereinbaren Sie rechtzeitig einen Termin. Ihre Fahrzeugdaten und Rechnungen finden Sie in Ihrem Kundenkonto: {{4}} Bei Fragen rufen Sie uns bitte an.', 'template_type' => 'hu', 'category' => 'UTILITY'],
        // Kundenportal: Freischaltung eines Bestandskunden (dev/shop-konto-freischaltung.md).
        // Die Adresse der Schaltfläche ist vor dem Einreichen auf die Seite
        // „Konto freischalten“ der eigenen Webseite zu setzen; {{1}} bleibt.
        ['name' => 'konto_freischalten', 'display_name' => 'Kundenkonto freischalten', 'header_type' => null,
         'body_text' => "Hallo {{1}},\n\nmit dem Knopf unten richten Sie Ihren Zugang zum Kundenkonto auf unserer Webseite ein. Sie vergeben dabei Ihre E-Mail-Adresse und ein Kennwort.\n\nDer Link gilt 24 Stunden.",
         'template_type' => 'portal_activation', 'category' => 'UTILITY',
         'buttons' => [['type' => 'URL', 'text' => 'Zugang einrichten', 'url' => 'https://www.example.de/freischalten/?token={{1}}', 'example' => 'a1b2c3d4e5f6a7b8c9d0e1f2a3b4c5d6']]],
    ];

    $loaded = 0;
    foreach ($defaults as $tpl) {
        $db->execute(
            "INSERT INTO whatsapp_templates (name, display_name, header_type, body_text, template_type, category, is_default, status, buttons)
             VALUES (:name, :display_name, :header_type, :body, :ttype, :category, TRUE, 'draft', CAST(:buttons AS jsonb))
             ON CONFLICT (name, language) DO NOTHING",
            [
                ':name' => $tpl['name'], ':display_name' => $tpl['display_name'],
                ':header_type' => $tpl['header_type'],
                ':body' => $tpl['body_text'], ':ttype' => $tpl['template_type'],
                ':category' => $tpl['category'],
                ':buttons' => json_encode($tpl['buttons'] ?? []),
            ]
        );
        $loaded++;
    }

    resultInfo(true, '', ['loaded' => $loaded]);
}

/**
 * WhatsApp-Template-Nachricht senden (ausserhalb 24h-Fenster)
 *
 * @param string $data['to'] Telefonnummer
 * @param int    $data['template_id'] Template-ID
 * @param array  $data['parameters'] Platzhalter-Werte [{{1}} => "Wert", ...]
 * @param int    $data['customer_id'] Kunden-ID (optional)
 * @testdata {"to": "+491234567890", "template_id": 1, "parameters": ["Herr Müller", "MOL-LX10", "137"]}
 */
function _sendWhatsAppTemplateMessageRaw($data) {
    $ergebnis = whatsappSendTemplate([
        'to'                => $data['to'] ?? '',
        'template_id'       => (int)($data['template_id'] ?? 0),
        'parameters'        => $data['parameters'] ?? [],
        'button_parameters' => $data['button_parameters'] ?? [],
        'customer_id'       => (int)($data['customer_id'] ?? 0),
    ]);

    if (empty($ergebnis['success'])) {
        resultInfo(false, $ergebnis['code'], $ergebnis['error']);
        return;
    }

    resultInfo(true, '', [
        'wa_message_id' => $ergebnis['wa_message_id'],
        'status' => 'sent',
        'rendered_text' => $ergebnis['rendered_text']
    ]);
}

/**
 * Bereinigt die Schaltflächen einer Vorlage
 *
 * @param mixed $roh Liste aus type (URL, PHONE_NUMBER, QUICK_REPLY), text, url, example
 * @return array
 */
function _whatsappTemplateButtons($roh): array {
    if (is_string($roh)) {
        $roh = json_decode($roh, true);
    }
    $buttons = [];
    foreach (is_array($roh) ? $roh : [] as $b) {
        if (!is_array($b)) continue;
        $typ = strtoupper(trim((string)($b['type'] ?? 'URL')));
        $text = trim((string)($b['text'] ?? ''));
        $url = trim((string)($b['url'] ?? ''));
        if ('' === $text || ('URL' === $typ && '' === $url)) continue;
        $buttons[] = [
            'type'    => in_array($typ, ['URL', 'PHONE_NUMBER', 'QUICK_REPLY'], true) ? $typ : 'URL',
            'text'    => mb_substr($text, 0, 25),
            'url'     => $url,
            'example' => trim((string)($b['example'] ?? '')),
        ];
    }
    return $buttons;
}

/**
 * Versand einer Vorlagennachricht — ohne Ausgabe, für andere Module
 *
 * Die Vorlage wird über template_id oder über template_type (erste genehmigte
 * Vorlage dieses Typs) gefunden. Platzhalter im Text kommen aus parameters;
 * Schaltflächen mit veränderlichem Suffix ({{1}} in der Adresse) aus
 * button_parameters, in der Reihenfolge der Schaltflächen.
 *
 * @param array $daten to, template_id | template_type, parameters, button_parameters, customer_id
 * @return array{success: bool, code: string, error: string, wa_message_id: string, rendered_text: string}
 */
function whatsappSendTemplate(array $daten): array {
    $db = DbhCompany::begin();
    $config = _getWhatsAppConfig();

    $fehler = fn(string $code, string $text) => [
        'success' => false, 'code' => $code, 'error' => $text, 'wa_message_id' => '', 'rendered_text' => '',
    ];

    $accessToken = $config['whatsapp_access_token'] ?? '';
    $phoneNumberId = $config['whatsapp_phone_number_id'] ?? '';
    $countryCode = $config['whatsapp_country_code'] ?? '49';

    if (empty($accessToken) || empty($phoneNumberId)) {
        return $fehler('WHATSAPP_NOT_CONFIGURED', 'WhatsApp Business API ist nicht konfiguriert');
    }

    $to = _normalizePhone((string)($daten['to'] ?? ''), $countryCode);
    $templateId = (int)($daten['template_id'] ?? 0);
    $templateType = trim((string)($daten['template_type'] ?? ''));
    $parameters = is_array($daten['parameters'] ?? null) ? array_values($daten['parameters']) : [];
    $buttonParameters = is_array($daten['button_parameters'] ?? null) ? array_values($daten['button_parameters']) : [];
    $customerId = (int)($daten['customer_id'] ?? 0);
    // {{portal_link}} in einem Platzhalterwert: persönlicher Link ins Kundenportal
    $parameters = array_map(fn($wert) => is_string($wert) ? portalLinkFill($db, $wert, $customerId) : $wert, $parameters);

    if (empty($to) || ($templateId <= 0 && '' === $templateType)) {
        return $fehler('INVALID_INPUT', 'Telefonnummer und Template sind erforderlich');
    }

    // Template laden: nach Kennung oder als erste genehmigte Vorlage des Typs
    $template = $templateId > 0
        ? $db->getOne(
            "SELECT name, language, body_text, header_text, buttons FROM whatsapp_templates WHERE id = :id AND status = 'approved'",
            [':id' => $templateId]
        )
        : $db->getOne(
            "SELECT name, language, body_text, header_text, buttons FROM whatsapp_templates
              WHERE template_type = :ttype AND status = 'approved' ORDER BY id LIMIT 1",
            [':ttype' => $templateType]
        );

    if (!$template) {
        return $fehler('TEMPLATE_NOT_FOUND', 'Genehmigtes Template nicht gefunden'
                       .('' !== $templateType ? ' (Typ '.$templateType.')' : ''));
    }

    // Meta API Payload bauen
    $langCode = $template['language'] === 'de' ? 'de' : 'en';
    $components = [];

    // Meta verbietet Zeilenumbrüche, Tabs und >4 aufeinanderfolgende Leerzeichen in Template-Parametern
    $bereinigt = function ($val): string {
        $sanitized = str_replace(["\r\n", "\r", "\n", "\t"], ' ', (string)$val);
        return (string)preg_replace('/\s{5,}/', '    ', $sanitized);
    };

    // Body-Parameter
    if (!empty($parameters)) {
        $bodyParams = [];
        foreach ($parameters as $val) {
            $bodyParams[] = ['type' => 'text', 'text' => $bereinigt($val)];
        }
        $components[] = ['type' => 'body', 'parameters' => $bodyParams];
    }

    // Schaltflächen mit veränderlichem Suffix: je Schaltfläche mit {{1}} ein
    // Parameter, nummeriert in der Reihenfolge aller Schaltflächen der Vorlage
    $buttons = _whatsappTemplateButtons($template['buttons'] ?? '[]');
    $suffix = 0;
    foreach ($buttons as $index => $button) {
        if ('URL' !== $button['type'] || !str_contains($button['url'], '{{1}}')) continue;
        $wert = $buttonParameters[$suffix++] ?? null;
        if (null === $wert) continue;
        $components[] = [
            'type' => 'button', 'sub_type' => 'url', 'index' => (string)$index,
            'parameters' => [['type' => 'text', 'text' => $bereinigt($wert)]],
        ];
    }

    $payload = json_encode([
        'messaging_product' => 'whatsapp',
        'to' => ltrim($to, '+'),
        'type' => 'template',
        'template' => [
            'name' => $template['name'],
            'language' => ['code' => $langCode],
            'components' => $components
        ]
    ]);

    $url = "https://graph.facebook.com/v21.0/{$phoneNumberId}/messages";
    $ch = curl_init($url);
    curl_setopt_array($ch, [
        CURLOPT_POST => true,
        CURLOPT_POSTFIELDS => $payload,
        CURLOPT_HTTPHEADER => [
            'Authorization: Bearer ' . $accessToken,
            'Content-Type: application/json'
        ],
        CURLOPT_RETURNTRANSFER => true,
        CURLOPT_TIMEOUT => 30,
    ]);

    $response = curl_exec($ch);
    $httpCode = curl_getinfo($ch, CURLINFO_HTTP_CODE);
    $curlError = curl_error($ch);
    curl_close($ch);

    if ($curlError) {
        return $fehler('WHATSAPP_CURL_ERROR', $curlError);
    }

    $responseData = json_decode($response, true);

    if ($httpCode !== 200 || !isset($responseData['messages'][0]['id'])) {
        $errorMsg = $responseData['error']['message'] ?? 'Unbekannter Fehler';
        $errorDetail = "HTTP {$httpCode}: {$errorMsg}";
        if (!empty($responseData['error']['error_data']['details'])) {
            $errorDetail .= ' — ' . $responseData['error']['error_data']['details'];
        }
        error_log("WhatsApp Template Send Error: " . json_encode($responseData));
        return $fehler('WHATSAPP_API_ERROR', $errorDetail);
    }

    $waMessageId = $responseData['messages'][0]['id'];

    // Nachrichtentext mit Parametern zusammenbauen (fuer Anzeige im Chat)
    $renderedText = $template['body_text'];
    foreach ($parameters as $i => $val) {
        $placeholder = '{{' . ($i + 1) . '}}';
        $renderedText = str_replace($placeholder, (string)$val, $renderedText);
    }
    // System-Platzhalter ersetzen
    $renderedText = _replaceSystemPlaceholders($renderedText, $customerId);
    // Schaltflächen im Chat als Zeile mit der fertigen Adresse
    $suffix = 0;
    foreach ($buttons as $button) {
        if ('URL' !== $button['type']) continue;
        $adresse = $button['url'];
        if (str_contains($adresse, '{{1}}')) {
            $adresse = str_replace('{{1}}', (string)($buttonParameters[$suffix++] ?? ''), $adresse);
        }
        $renderedText .= "\n\n[".$button['text'].'] '.$adresse;
    }

    // In DB speichern
    $db->execute(
        "INSERT INTO whatsapp_messages (wa_message_id, direction, phone_number, customer_id, message_type, message_text, status, itime)
         VALUES (:wa_id, 'O', :phone, :customer_id, 'template', :message, 'sent', NOW())",
        [
            ':wa_id' => $waMessageId,
            ':phone' => $to,
            ':customer_id' => $customerId > 0 ? $customerId : null,
            ':message' => $renderedText
        ]
    );

    return [
        'success' => true, 'code' => '', 'error' => '',
        'wa_message_id' => $waMessageId, 'rendered_text' => $renderedText,
    ];
}

/**
 * Adresse per WhatsApp-Template an Kunden senden (Google-Maps-Link)
 *
 * Laedt das zugewiesene Address-Template aus den Einstellungen und sendet es
 * mit Kundenname, Google-Maps-URL und Mitarbeitername als Parameter.
 *
 * @param string $data['to'] Telefonnummer des Kunden
 * @param int    $data['customer_id'] Kunden-ID
 * @param string $data['customer_name'] Name des Kunden
 * @param string $data['maps_url'] Google-Maps-URL der Adresse
 * @param string $data['phone_list'] Telefonnummern mit tel:-Prefix (z.B. "tel:+49123 (Note) | tel:+49456 (Werkstatt)")
 * @param string $data['employee_name'] Name des Mitarbeiters
 * @testdata {"to": "+491234567890", "customer_id": 1, "customer_name": "Max Mustermann", "maps_url": "https://www.google.com/maps/search/?api=1&query=Musterstr+1,+12345+Musterstadt", "phone_list": "tel:+491234567890 (Herr Müller) | tel:+491719876543 (Werkstatt)", "employee_name": "Hans Meier"}
 */
function _sendWhatsAppAddressMessageRaw($data) {
    $db = DbhCompany::begin();

    error_log("sendWhatsAppAddressMessage: Start — to=" . ($data['to'] ?? 'LEER')
        . ", customer_id=" . ($data['customer_id'] ?? 0)
        . ", customer_name=" . ($data['customer_name'] ?? 'LEER'));

    // Template-ID aus Einstellungen laden
    $row = $db->getOne(
        "SELECT value FROM defaults_oserp WHERE key = :key",
        [':key' => 'whatsapp_tpl_address']
    );
    $templateId = (int)($row['value'] ?? 0);

    error_log("sendWhatsAppAddressMessage: Template-ID aus Einstellungen = " . $templateId);

    if ($templateId <= 0) {
        error_log("sendWhatsAppAddressMessage: FEHLER — Kein Adress-Template zugewiesen (whatsapp_tpl_address nicht gesetzt)");
        resultInfo(false, 'NO_ADDRESS_TEMPLATE', 'Kein Adress-Template in den Einstellungen zugewiesen. Bitte unter Einstellungen → Vorlagen-Zuordnung → "Adresse senden" ein genehmigtes Template auswaehlen.');
        return;
    }

    // Pruefen ob Template genehmigt ist
    $tplCheck = $db->getOne(
        "SELECT id, status, display_name FROM whatsapp_templates WHERE id = :id",
        [':id' => $templateId]
    );
    if (!$tplCheck) {
        error_log("sendWhatsAppAddressMessage: FEHLER — Template ID {$templateId} existiert nicht in der DB");
        resultInfo(false, 'TEMPLATE_NOT_FOUND', "Template ID {$templateId} existiert nicht");
        return;
    }
    if ($tplCheck['status'] !== 'approved') {
        error_log("sendWhatsAppAddressMessage: FEHLER — Template '{$tplCheck['display_name']}' hat Status '{$tplCheck['status']}' (muss 'approved' sein)");
        resultInfo(false, 'TEMPLATE_NOT_APPROVED', "Template '{$tplCheck['display_name']}' ist noch nicht von Meta genehmigt (Status: {$tplCheck['status']})");
        return;
    }

    // Parameter dynamisch aus dem Template-Body ermitteln
    $tplBody = $db->getOne(
        "SELECT body_text FROM whatsapp_templates WHERE id = :id",
        [':id' => $templateId]
    )['body_text'] ?? '';

    // Zaehlen wie viele {{n}} Platzhalter das Template hat
    preg_match_all('/\{\{(\d+)\}\}/', $tplBody, $matches);
    $paramCount = !empty($matches[1]) ? max(array_map('intval', $matches[1])) : 0;

    // Verfuegbare Werte: {{1}} = Kundenname, {{2}} = Maps-URL, {{3}} = Telefonnummern, {{4}} = Mitarbeitername
    $phoneList = trim($data['phone_list'] ?? '');
    $allParams = [
        $data['customer_name'] ?? '',
        $data['maps_url'] ?? '',
        !empty($phoneList) ? $phoneList : '-',
        $data['employee_name'] ?? ''
    ];

    // Nur so viele Parameter senden wie das Template erwartet
    $data['template_id'] = $templateId;
    $data['parameters'] = array_slice($allParams, 0, $paramCount);

    error_log("sendWhatsAppAddressMessage: Sende Template ID {$templateId} an " . ($data['to'] ?? ''));
    _sendWhatsAppTemplateMessageRaw($data);
}

/**
 * Template bei Meta Cloud API einreichen (interne Hilfsfunktion)
 */
function _submitTemplateToMeta(int $templateId): array {
    $db = DbhCompany::begin();
    $config = _getWhatsAppConfig();

    $accessToken = $config['whatsapp_access_token'] ?? '';
    $wabaId = $config['whatsapp_business_account_id'] ?? '';

    if (empty($accessToken) || empty($wabaId)) {
        return ['success' => false, 'error' => 'WhatsApp Business API ist nicht konfiguriert'];
    }

    $template = $db->getOne("SELECT * FROM whatsapp_templates WHERE id = :id", [':id' => $templateId]);
    if (!$template) {
        return ['success' => false, 'error' => 'Template nicht gefunden'];
    }

    // Liegt die Vorlage schon bei Meta (in Prüfung oder genehmigt), lehnt Meta
    // ein zweites Anlegen unter demselben Namen ab. Dann nicht noch einmal
    // senden und vor allem den Status nicht auf „abgelehnt“ setzen.
    if (!empty($template['meta_template_id']) && in_array($template['status'], ['pending', 'approved'], true)) {
        $stand = 'approved' === $template['status'] ? 'ist von Meta genehmigt' : 'wird von Meta geprüft';
        return ['success' => false, 'error' => "Die Vorlage liegt bereits bei Meta und {$stand}. "
            .'Mit „Synchronisieren“ wird der aktuelle Stand geholt. Für einen geänderten Text bitte eine neue Vorlage mit anderem Namen anlegen.'];
    }

    $langCode = $template['language'] === 'de' ? 'de' : 'en';

    // Benannte Platzhalter ({{kunde_name}}, {{mitarbeiter_name}}) zu {{1}}, {{2}} etc. konvertieren
    // Meta kennt nur nummerierte Platzhalter
    $headerText = _convertToNumberedPlaceholders($template['header_text'] ?? '');
    $bodyText = _convertToNumberedPlaceholders($template['body_text'] ?? '');
    // Footer: Meta erlaubt keine Variablen — benannte Platzhalter mit echten Werten ersetzen
    $footerText = _replaceSystemPlaceholders($template['footer_text'] ?? '');

    $examples = json_decode($template['example_values'] ?? '{}', true) ?: [];

    // Variablen {{1}}, {{2}} etc. zaehlen und Beispielwerte zuordnen
    $extractExamples = function(string $text, string $key) use ($examples): ?array {
        if (preg_match_all('/\{\{(\d+)\}\}/', $text, $matches)) {
            $count = count(array_unique($matches[1]));
            $vals = $examples[$key] ?? [];
            $result = [];
            for ($i = 0; $i < $count; $i++) {
                $val = trim($vals[$i] ?? '');
                $result[] = !empty($val) ? $val : 'Beispiel ' . ($i + 1);
            }
            return $result;
        }
        return null;
    };

    // Components bauen
    $components = [];
    $headerType = strtoupper(trim($template['header_type'] ?? ''));
    if ($headerType === 'DOCUMENT' || $headerType === 'IMAGE' || $headerType === 'VIDEO') {
        $mimeTypes = ['DOCUMENT' => 'application/pdf', 'IMAGE' => 'image/png', 'VIDEO' => 'video/mp4'];
        $handle = _uploadSampleMediaForTemplate($accessToken, $mimeTypes[$headerType]);
        if (!$handle) {
            return ['success' => false, 'error' => 'Beispieldatei konnte nicht bei Meta hochgeladen werden'];
        }
        $components[] = [
            'type' => 'HEADER',
            'format' => $headerType,
            'example' => ['header_handle' => [$handle]]
        ];
    } elseif (!empty($headerText)) {
        $header = ['type' => 'HEADER', 'format' => 'TEXT', 'text' => $headerText];
        $headerExamples = $extractExamples($headerText, 'header');
        if ($headerExamples) {
            $header['example'] = ['header_text' => $headerExamples];
        }
        $components[] = $header;
    }

    $body = ['type' => 'BODY', 'text' => $bodyText];
    $bodyExamples = $extractExamples($bodyText, 'body');
    if ($bodyExamples) {
        $body['example'] = ['body_text' => [$bodyExamples]];
    }
    $components[] = $body;

    if (!empty($footerText)) {
        $components[] = ['type' => 'FOOTER', 'text' => $footerText];
    }

    // Schaltflächen: Links (mit {{1}} als veränderlichem Suffix — Meta
    // verlangt dafür ein Beispiel), Anrufe, Schnellantworten
    $buttons = [];
    foreach (_whatsappTemplateButtons(json_decode($template['buttons'] ?? '[]', true) ?: []) as $button) {
        if ('URL' === $button['type']) {
            $eintrag = ['type' => 'URL', 'text' => $button['text'], 'url' => $button['url']];
            if (str_contains($button['url'], '{{1}}')) {
                $eintrag['example'] = [str_replace('{{1}}', $button['example'] ?: 'beispiel', $button['url'])];
            }
            $buttons[] = $eintrag;
        } elseif ('PHONE_NUMBER' === $button['type']) {
            $buttons[] = ['type' => 'PHONE_NUMBER', 'text' => $button['text'], 'phone_number' => $button['url']];
        } else {
            $buttons[] = ['type' => 'QUICK_REPLY', 'text' => $button['text']];
        }
    }
    if (!empty($buttons)) {
        $components[] = ['type' => 'BUTTONS', 'buttons' => $buttons];
    }

    $metaTemplateId = $template['meta_template_id'] ?? null;

    // CREATE: Neues Template bei Meta anlegen
    // Fuer Aenderungen an bestehenden Templates: zuerst loeschen, dann neu erstellen
    $payload = json_encode([
        'name' => $template['name'],
        'language' => $langCode,
        'category' => $template['category'],
        'components' => $components
    ]);
    $url = "https://graph.facebook.com/v21.0/{$wabaId}/message_templates";

    error_log("WhatsApp Meta Submit Payload: " . $payload);
    // writeLog("=== WhatsApp Meta Submit ===");
    // writeLog("URL: " . $url);
    // writeLog("Payload: " . json_encode(json_decode($payload), JSON_PRETTY_PRINT | JSON_UNESCAPED_UNICODE));

    $ch = curl_init($url);
    curl_setopt_array($ch, [
        CURLOPT_POST => true,
        CURLOPT_POSTFIELDS => $payload,
        CURLOPT_HTTPHEADER => [
            'Authorization: Bearer ' . $accessToken,
            'Content-Type: application/json'
        ],
        CURLOPT_RETURNTRANSFER => true,
        CURLOPT_TIMEOUT => 30,
    ]);

    $response = curl_exec($ch);
    $httpCode = curl_getinfo($ch, CURLINFO_HTTP_CODE);
    curl_close($ch);

    $responseData = json_decode($response, true);

    // writeLog("Response HTTP {$httpCode}: " . json_encode($responseData, JSON_PRETTY_PRINT | JSON_UNESCAPED_UNICODE));

    if ($httpCode !== 200 || (empty($metaTemplateId) && empty($responseData['id']))) {
        $errorMsg = $responseData['error']['message'] ?? 'Fehler beim Einreichen';
        $errorDetail = $responseData['error']['error_user_msg'] ?? $errorMsg;
        error_log("WhatsApp Meta Submit Error: HTTP {$httpCode} — " . json_encode($responseData));

        // Ablehnungsgrund in DB speichern
        $db->execute(
            "UPDATE whatsapp_templates SET status = 'rejected', rejection_reason = :reason, mtime = NOW() WHERE id = :id",
            [':reason' => "HTTP {$httpCode}: {$errorDetail}", ':id' => $templateId]
        );

        return ['success' => false, 'error' => "HTTP {$httpCode}: {$errorDetail}"];
    }

    // Status aktualisieren
    $metaId = $responseData['id'] ?? $metaTemplateId;
    $metaStatus = strtolower($responseData['status'] ?? 'pending');
    $statusMap = ['approved' => 'approved', 'rejected' => 'rejected'];
    $localStatus = $statusMap[$metaStatus] ?? 'pending';

    // Meta kann die Kategorie bei der Pruefung umstufen (z. B. UTILITY -> MARKETING);
    // die eingereichte Kategorie wird gemerkt, damit der Sync die Abweichung sichtbar machen kann
    $db->execute(
        "UPDATE whatsapp_templates SET status = :status, meta_template_id = :meta_id, submitted_category = category, rejection_reason = NULL, mtime = NOW() WHERE id = :id",
        [':status' => $localStatus, ':meta_id' => $metaId, ':id' => $templateId]
    );

    return ['success' => true, 'meta_template_id' => $metaId, 'status' => $localStatus];
}

/**
 * Template bei Meta loeschen (interne Hilfsfunktion)
 */
function _deleteTemplateFromMeta(string $templateName): bool {
    $config = _getWhatsAppConfig();
    $accessToken = $config['whatsapp_access_token'] ?? '';
    $wabaId = $config['whatsapp_business_account_id'] ?? '';

    if (empty($accessToken) || empty($wabaId)) return false;

    $url = "https://graph.facebook.com/v21.0/{$wabaId}/message_templates?name=" . urlencode($templateName);
    $ch = curl_init($url);
    curl_setopt_array($ch, [
        CURLOPT_CUSTOMREQUEST => 'DELETE',
        CURLOPT_HTTPHEADER => ['Authorization: Bearer ' . $accessToken],
        CURLOPT_RETURNTRANSFER => true,
        CURLOPT_TIMEOUT => 15,
    ]);
    curl_exec($ch);
    $httpCode = curl_getinfo($ch, CURLINFO_HTTP_CODE);
    curl_close($ch);

    return $httpCode === 200;
}

/**
 * Laedt eine Beispieldatei ueber die Meta Resumable Upload API hoch
 * und gibt den Handle zurueck (fuer Template-Erstellung mit Media-Header)
 */
function _uploadSampleMediaForTemplate(string $accessToken, string $mimeType): ?string {
    // 1. App-ID ermitteln via debug_token
    $ch = curl_init("https://graph.facebook.com/v21.0/debug_token?input_token={$accessToken}");
    curl_setopt_array($ch, [
        CURLOPT_HTTPHEADER => ['Authorization: Bearer ' . $accessToken],
        CURLOPT_RETURNTRANSFER => true,
        CURLOPT_TIMEOUT => 15,
    ]);
    $resp = curl_exec($ch);
    curl_close($ch);
    $debugData = json_decode($resp, true);
    $appId = $debugData['data']['app_id'] ?? null;
    // writeLog("Resumable Upload: app_id=" . ($appId ?: 'NICHT GEFUNDEN'));
    if (!$appId) return null;

    // 2. Minimale Beispieldatei erzeugen
    if ($mimeType === 'application/pdf') {
        $sampleData = "%PDF-1.0\n1 0 obj<</Type/Catalog/Pages 2 0 R>>endobj\n2 0 obj<</Type/Pages/Kids[3 0 R]/Count 1>>endobj\n3 0 obj<</Type/Page/MediaBox[0 0 612 792]>>endobj\nxref\n0 4\n0000000000 65535 f \n0000000009 00000 n \n0000000058 00000 n \n0000000115 00000 n \ntrailer<</Size 4/Root 1 0 R>>\nstartxref\n174\n%%EOF";
    } elseif ($mimeType === 'image/png') {
        // 1x1 transparentes PNG
        $sampleData = base64_decode('iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg==');
    } else {
        return null;
    }
    $fileLength = strlen($sampleData);

    // 3. Upload-Session erstellen
    $sessionUrl = "https://graph.facebook.com/v21.0/{$appId}/uploads?file_length={$fileLength}&file_type=" . urlencode($mimeType) . "&access_token=" . urlencode($accessToken);
    // writeLog("Resumable Upload: Session URL: {$sessionUrl}");

    $ch = curl_init($sessionUrl);
    curl_setopt_array($ch, [
        CURLOPT_POST => true,
        CURLOPT_POSTFIELDS => '',
        CURLOPT_RETURNTRANSFER => true,
        CURLOPT_TIMEOUT => 15,
    ]);
    $resp = curl_exec($ch);
    $httpCode = curl_getinfo($ch, CURLINFO_HTTP_CODE);
    curl_close($ch);

    $sessionData = json_decode($resp, true);
    $uploadSessionId = $sessionData['id'] ?? null;
    // writeLog("Resumable Upload: Session Response HTTP {$httpCode}: " . $resp);
    if (!$uploadSessionId) return null;

    // 4. Datei hochladen
    $uploadUrl = "https://graph.facebook.com/v21.0/{$uploadSessionId}";
    // writeLog("Resumable Upload: Upload URL: {$uploadUrl}, fileLength: {$fileLength}");

    $ch = curl_init($uploadUrl);
    curl_setopt_array($ch, [
        CURLOPT_POST => true,
        CURLOPT_POSTFIELDS => $sampleData,
        CURLOPT_HTTPHEADER => [
            'Authorization: OAuth ' . $accessToken,
            'file_offset: 0',
            'Content-Type: ' . $mimeType
        ],
        CURLOPT_RETURNTRANSFER => true,
        CURLOPT_TIMEOUT => 30,
    ]);
    $resp = curl_exec($ch);
    $httpCode = curl_getinfo($ch, CURLINFO_HTTP_CODE);
    curl_close($ch);

    $uploadData = json_decode($resp, true);
    $handle = $uploadData['h'] ?? null;
    // writeLog("Resumable Upload: Upload Response HTTP {$httpCode}: " . $resp);
    // writeLog("Resumable Upload: Handle=" . ($handle ?: 'NICHT ERHALTEN'));

    return $handle;
}

/**
 * Vorlagen einer automatischen Erinnerung: eine mit Portal-Link und eine ohne
 *
 * Die Vorlage mit Link trägt {{4}} im Text — dort steht beim Versand der
 * persönliche Link ins Kundenportal (portalCustomerLink). Sie gilt nur,
 * solange Meta sie als UTILITY führt: stuft Meta sie zur Werbung um
 * (MARKETING, teurer), greift wieder die Vorlage ohne Link.
 *
 * @param object $db Company-Datenbankverbindung
 * @param string $type template_type: reminder oder hu
 * @return array{link: ?array, plain: ?array} je id, name, body_text
 */
function _whatsappReminderTemplates($db, string $type): array {
    $zeilen = $db->getAll(
        "SELECT DISTINCT ON (mit_link) id, name, body_text, mit_link
           FROM (SELECT t.id, t.name, t.body_text, t.is_default, t.body_text LIKE '%{{4}}%' AS mit_link
                   FROM whatsapp_templates t
                  WHERE t.template_type = :type AND t.status = 'approved'
                    AND (t.body_text NOT LIKE '%{{4}}%' OR t.category = 'UTILITY')) v
          ORDER BY mit_link, is_default DESC, id",
        [':type' => $type]
    ) ?: [];
    $vorlagen = ['link' => null, 'plain' => null];
    foreach ($zeilen as $zeile) {
        $vorlagen[in_array($zeile['mit_link'], [true, 't', 1, '1'], true) ? 'link' : 'plain'] = $zeile;
    }
    return $vorlagen;
}

/**
 * Wählt die Vorlage für einen Kunden und hängt den Portal-Link an die Werte
 *
 * Mit Link, wenn es die Vorlage gibt und der Kunde einen Link bekommt;
 * sonst die Vorlage ohne.
 *
 * @param object $db Company-Datenbankverbindung
 * @param array $vorlagen aus _whatsappReminderTemplates()
 * @param int $customerId Kunde
 * @param array $parameters Werte der Vorlage; mit Link kommt er als weiterer dazu
 * @return array|null Vorlage, null = keine passende
 */
function _whatsappReminderPick($db, array $vorlagen, int $customerId, array &$parameters): ?array {
    $link = $vorlagen['link'] ? portalCustomerLink($db, $customerId) : '';
    if ('' !== $link) {
        $parameters[] = $link;
        return $vorlagen['link'];
    }
    return $vorlagen['plain'];
}

/**
 * Terminerinnerungen verarbeiten und versenden
 *
 * @testdata {}
 */
function processWhatsAppReminders($data) {
    $db = DbhCompany::begin();
    $config = _getWhatsAppConfig();

    $reminderEnabled = $config['whatsapp_reminder_enabled'] ?? '';
    if ($reminderEnabled !== 'true' && $reminderEnabled !== '1' && $reminderEnabled !== 't') {
        resultInfo(true, '', ['sent' => 0, 'message' => 'Erinnerungen deaktiviert']);
        return;
    }

    $reminderHours = max(1, (int)($config['whatsapp_reminder_hours'] ?? 24));
    $countryCode = $config['whatsapp_country_code'] ?? '49';

    // Genehmigte Reminder-Vorlagen: mit Portal-Link ({{4}}) und ohne
    $vorlagen = _whatsappReminderTemplates($db, 'reminder');

    if (!$vorlagen['link'] && !$vorlagen['plain']) {
        resultInfo(true, '', ['sent' => 0, 'message' => 'Kein genehmigtes Reminder-Template vorhanden']);
        return;
    }

    // Termine finden die innerhalb des Erinnerungszeitraums liegen
    // und fuer die noch keine Erinnerung gesendet wurde
    $events = $db->getAll(
        "SELECT ce.id AS event_id, ce.title, ce.dtstart, ce.cvp_id, ce.cvp_name, ce.cvp_type,
                c.phone, c.name AS customer_name
         FROM calendar_events ce
         JOIN customer c ON c.id = ce.cvp_id AND ce.cvp_type = 'C'
         WHERE ce.dtstart BETWEEN NOW() AND NOW() + (:hours || ' hours')::INTERVAL
           AND ce.cvp_id IS NOT NULL
           AND c.phone IS NOT NULL AND c.phone != ''
           AND NOT EXISTS (
               SELECT 1 FROM whatsapp_reminder_log wrl
               WHERE wrl.event_id = ce.id
           )
         ORDER BY ce.dtstart ASC
         LIMIT 50",
        [':hours' => $reminderHours]
    );

    $sent = 0;
    foreach ($events as $event) {
        $phone = _normalizePhone($event['phone'], $countryCode);
        if (empty($phone)) continue;

        $dtstart = new DateTime($event['dtstart']);
        $dateStr = $dtstart->format('d.m.Y');
        $timeStr = $dtstart->format('H:i');

        // Template-Parameter: {{1}}=Name, {{2}}=Datum, {{3}}=Uhrzeit, {{4}}=Portal-Link
        $parameters = [$event['customer_name'], $dateStr, $timeStr];
        $template = _whatsappReminderPick($db, $vorlagen, (int)$event['cvp_id'], $parameters);
        if (!$template) continue;

        // Nachricht senden
        $sendResult = _sendTemplateMessageInternal($phone, $template, $parameters, (int)$event['cvp_id']);

        // Log-Eintrag
        $db->execute(
            "INSERT INTO whatsapp_reminder_log (event_id, customer_id, phone_number, template_id, wa_message_id, status)
             VALUES (:event_id, :customer_id, :phone, :tpl_id, :wa_id, :status)",
            [
                ':event_id' => (int)$event['event_id'],
                ':customer_id' => (int)$event['cvp_id'],
                ':phone' => $phone,
                ':tpl_id' => (int)$template['id'],
                ':wa_id' => $sendResult['wa_message_id'] ?? null,
                ':status' => $sendResult['success'] ? 'sent' : 'failed'
            ]
        );

        if ($sendResult['success']) $sent++;
    }

    resultInfo(true, '', ['sent' => $sent, 'total_events' => count($events)]);
}

/**
 * HU-WhatsApp-Erinnerungen automatisch versenden (Cronjob)
 *
 * Findet Fahrzeuge mit faelliger HU im konfigurierten Vorlaufzeitraum
 * und sendet Template-Nachrichten an Kunden, die nicht ausgeschlossen sind.
 *
 * @testdata {}
 */
function processHuWhatsAppReminders($data) {
    $db = DbhCompany::begin();
    $config = _getWhatsAppConfig();

    // Pruefen ob HU-WhatsApp-Erinnerungen aktiviert
    $huEnabled = $db->getOne(
        "SELECT value FROM defaults_oserp WHERE key = :key",
        [':key' => 'lxcars_hu_whatsapp_enabled']
    );
    if (empty($huEnabled) || ($huEnabled['value'] !== 'true' && $huEnabled['value'] !== '1' && $huEnabled['value'] !== 't')) {
        resultInfo(true, '', ['sent' => 0, 'message' => 'HU-WhatsApp-Erinnerungen deaktiviert']);
        return;
    }

    $countryCode = $config['whatsapp_country_code'] ?? '49';

    // Vorlauf-Monate aus Konfiguration
    $vorlaufRow = $db->getOne(
        "SELECT value FROM defaults_oserp WHERE key = :key",
        [':key' => 'lxcars_hu_vorlauf_monate']
    );
    $vorlaufMonate = max(1, (int)($vorlaufRow['value'] ?? 2));

    // Genehmigte HU-Vorlagen: mit Portal-Link ({{4}}) und ohne
    $vorlagen = _whatsappReminderTemplates($db, 'hu');

    if (!$vorlagen['link'] && !$vorlagen['plain']) {
        resultInfo(true, '', ['sent' => 0, 'message' => 'Kein genehmigtes HU-Template vorhanden']);
        return;
    }

    // Fahrzeuge mit faelliger HU finden, fuer die noch keine Erinnerung gesendet wurde
    // Nur Kunden mit Telefonnummer, die nicht ausgeschlossen sind
    $events = $db->getAll(
        "SELECT car.c_id, car.c_ln, car.c_hu, car.c_m, car.c_t,
                c.id AS customer_id, c.name AS customer_name, c.phone
         FROM cars_lxcars car
         JOIN customer c ON c.id = car.c_ow
         LEFT JOIN customer_ext cext ON cext.customer_id = c.id
         WHERE car.c_hu IS NOT NULL
           AND car.c_hu BETWEEN CURRENT_DATE AND CURRENT_DATE + (:vorlauf || ' months')::INTERVAL
           AND c.phone IS NOT NULL AND c.phone != ''
           AND (cext.hu_serienbrief_excluded IS NULL OR cext.hu_serienbrief_excluded = false)
           AND NOT EXISTS (
               SELECT 1 FROM whatsapp_reminder_log wrl
               WHERE wrl.car_id = car.c_id
                 AND wrl.reminder_type = 'hu'
                 AND wrl.itime > CURRENT_DATE - (:vorlauf2 || ' months')::INTERVAL
           )
         ORDER BY car.c_hu ASC
         LIMIT 100",
        [':vorlauf' => $vorlaufMonate, ':vorlauf2' => $vorlaufMonate]
    );

    $sent = 0;
    foreach ($events as $event) {
        $phone = _normalizePhone($event['phone'], $countryCode);
        if (empty($phone)) continue;

        $huFormatted = date('d.m.Y', strtotime($event['c_hu']));
        $kennzeichen = $event['c_ln'] ?? '';

        // Template-Parameter: {{1}}=Name, {{2}}=Kennzeichen, {{3}}=HU-Datum
        $parameters = [$event['customer_name'], $kennzeichen, $huFormatted];
        $template = _whatsappReminderPick($db, $vorlagen, (int)$event['customer_id'], $parameters);
        if (!$template) continue;

        $sendResult = _sendTemplateMessageInternal($phone, $template, $parameters, (int)$event['customer_id']);

        // Log-Eintrag
        $db->execute(
            "INSERT INTO whatsapp_reminder_log (reminder_type, car_id, customer_id, phone_number, template_id, wa_message_id, status)
             VALUES ('hu', :car_id, :customer_id, :phone, :tpl_id, :wa_id, :status)",
            [
                ':car_id' => (int)$event['c_id'],
                ':customer_id' => (int)$event['customer_id'],
                ':phone' => $phone,
                ':tpl_id' => (int)$template['id'],
                ':wa_id' => $sendResult['wa_message_id'] ?? null,
                ':status' => $sendResult['success'] ? 'sent' : 'failed'
            ]
        );

        if ($sendResult['success']) $sent++;
    }

    resultInfo(true, '', ['sent' => $sent, 'total_events' => count($events)]);
}

/**
 * Template-Nachricht intern senden (Hilfsfunktion fuer Reminder)
 */
function _sendTemplateMessageInternal(string $phone, array $template, array $parameters, int $customerId = 0, bool $smsFallback = true): array {
    $ergebnis = _sendTemplateMessageInternalWa($phone, $template, $parameters, $customerId);
    // Erinnerungen und Benachrichtigungen: scheitert die WhatsApp, geht der Vorlagentext per SMS.
    // Rundschreiben haben ihre eigene Ausweichkette und schalten das ab.
    if ($ergebnis['success'] || !$smsFallback || ($ergebnis['error'] ?? '') === 'Nicht konfiguriert') return $ergebnis;
    try {
        $text = (string)($template['body_text'] ?? '');
        foreach (array_values($parameters) as $i => $val) $text = str_replace('{{'.($i + 1).'}}', (string)$val, $text);
        $sms = smsWhatsAppFallback(DbhCompany::begin(), [
            'phone' => $phone, 'customer_id' => $customerId ?: null, 'reason' => (string)($ergebnis['error'] ?? ''),
            'text' => trim(preg_replace('/\{\{\d+\}\}/', '', $text)),
        ]);
        if ($sms && $sms['success']) {
            return ['success' => true, 'wa_message_id' => null, 'sms_fallback' => smsFallbackPayload($sms, (string)$ergebnis['error'])];
        }
    } catch (\Throwable $e) {
        error_log('[WHATSAPP→SMS] '.$e->getMessage());
    }
    return $ergebnis;
}

/**
 * Vorlage über die Meta Cloud API senden (ohne Ausweiche)
 */
function _sendTemplateMessageInternalWa(string $phone, array $template, array $parameters, int $customerId = 0): array {
    // writeLog("=== _sendTemplateMessageInternal ===");
    // writeLog("phone: {$phone}, template: {$template['name']}, params: " . json_encode($parameters, JSON_UNESCAPED_UNICODE));

    $config = _getWhatsAppConfig();
    $accessToken = $config['whatsapp_access_token'] ?? '';
    $phoneNumberId = $config['whatsapp_phone_number_id'] ?? '';

    if (empty($accessToken) || empty($phoneNumberId)) {
        // writeLog("ABORT: Nicht konfiguriert");
        return ['success' => false, 'error' => 'Nicht konfiguriert'];
    }

    $langCode = 'de';
    $components = [];
    if (!empty($parameters)) {
        $bodyParams = [];
        foreach ($parameters as $val) {
            // Meta verbietet Zeilenumbrüche, Tabs und >4 aufeinanderfolgende Leerzeichen in Template-Parametern
            $sanitized = str_replace(["\r\n", "\r", "\n", "\t"], ' ', (string)$val);
            $sanitized = preg_replace('/\s{5,}/', '    ', $sanitized);
            $bodyParams[] = ['type' => 'text', 'text' => $sanitized];
        }
        $components[] = ['type' => 'body', 'parameters' => $bodyParams];
    }

    $payload = json_encode([
        'messaging_product' => 'whatsapp',
        'to' => ltrim($phone, '+'),
        'type' => 'template',
        'template' => [
            'name' => $template['name'],
            'language' => ['code' => $langCode],
            'components' => $components
        ]
    ]);

    // writeLog("Payload: " . $payload);

    $url = "https://graph.facebook.com/v21.0/{$phoneNumberId}/messages";
    $ch = curl_init($url);
    curl_setopt_array($ch, [
        CURLOPT_POST => true,
        CURLOPT_POSTFIELDS => $payload,
        CURLOPT_HTTPHEADER => ['Authorization: Bearer ' . $accessToken, 'Content-Type: application/json'],
        CURLOPT_RETURNTRANSFER => true,
        CURLOPT_TIMEOUT => 30,
    ]);

    $response = curl_exec($ch);
    $httpCode = curl_getinfo($ch, CURLINFO_HTTP_CODE);
    curl_close($ch);

    // writeLog("Response HTTP {$httpCode}: " . $response);

    $responseData = json_decode($response, true);

    if ($httpCode !== 200 || !isset($responseData['messages'][0]['id'])) {
        $err = $responseData['error']['message'] ?? 'Fehler';
        // writeLog("Template-Fehler: " . $err);
        return ['success' => false, 'error' => $err];
    }

    $waMessageId = $responseData['messages'][0]['id'];

    // Gerenderten Text speichern
    $renderedText = $template['body_text'];
    foreach ($parameters as $i => $val) {
        $renderedText = str_replace('{{' . ($i + 1) . '}}', $val, $renderedText);
    }

    $db = DbhCompany::begin();
    $db->execute(
        "INSERT INTO whatsapp_messages (wa_message_id, direction, phone_number, customer_id, message_type, message_text, status, itime)
         VALUES (:wa_id, 'O', :phone, :cid, 'template', :text, 'sent', NOW())",
        [':wa_id' => $waMessageId, ':phone' => $phone, ':cid' => $customerId > 0 ? $customerId : null, ':text' => $renderedText]
    );

    return ['success' => true, 'wa_message_id' => $waMessageId];
}

/**
 * WhatsApp-Mediendatei abrufen (Bild, Audio, Video, Dokument)
 * Laedt die Datei von der Meta Cloud API und gibt sie als Base64 zurueck
 *
 * @param string $data['media_id'] Meta Media-ID
 * @testdata {"media_id": "123456789"}
 */
function getWhatsAppMedia($data) {
    $mediaId = trim($data['media_id'] ?? '');
    if (empty($mediaId)) {
        resultInfo(false, 'INVALID_INPUT', 'Media-ID ist erforderlich');
        return;
    }

    // Lokale Datei? (Pfad beginnt mit customers/, vendors/, whatsapp_unmatched/ oder whatsapp_cache/)
    if (preg_match('#^(customers|vendors|whatsapp_unmatched|whatsapp_cache)/#', $mediaId)) {
        $dataDir = fmDataDir();
        $localPath = $dataDir . '/' . $mediaId;

        // Path-Traversal verhindern
        $resolved = realpath($localPath);
        if ($resolved === false || strpos($resolved, $dataDir) !== 0) {
            resultInfo(false, 'WHATSAPP_MEDIA_ERROR', 'Datei nicht gefunden');
            return;
        }

        $fileData = file_get_contents($resolved);
        if ($fileData === false) {
            resultInfo(false, 'WHATSAPP_MEDIA_ERROR', 'Datei konnte nicht gelesen werden');
            return;
        }

        $ext = strtolower(pathinfo($resolved, PATHINFO_EXTENSION));
        $mimeMap = [
            'ogg' => 'audio/ogg', 'mp3' => 'audio/mpeg', 'mp4' => 'video/mp4',
            'jpg' => 'image/jpeg', 'jpeg' => 'image/jpeg', 'png' => 'image/png', 'webp' => 'image/webp',
            'pdf' => 'application/pdf', '3gp' => 'video/3gpp',
        ];
        $mimeType = $mimeMap[$ext] ?? 'application/octet-stream';

        resultInfo(true, '', ['data' => base64_encode($fileData), 'mime_type' => $mimeType]);
        return;
    }

    // Bereits gecacht? Prüfen ob die Meta-ID schon lokal vorliegt
    $dataDir = fmDataDir();
    if ($dataDir) {
        $cached = glob($dataDir . '/whatsapp_cache/' . $mediaId . '.*');
        if (!empty($cached)) {
            $resolved = realpath($cached[0]);
            if ($resolved && strpos($resolved, $dataDir) === 0) {
                $fileData = file_get_contents($resolved);
                if ($fileData !== false) {
                    $ext = strtolower(pathinfo($resolved, PATHINFO_EXTENSION));
                    $mimeMap = [
                        'ogg' => 'audio/ogg', 'mp3' => 'audio/mpeg', 'mp4' => 'video/mp4',
                        'jpg' => 'image/jpeg', 'jpeg' => 'image/jpeg', 'png' => 'image/png', 'webp' => 'image/webp',
                        'pdf' => 'application/pdf', '3gp' => 'video/3gpp',
                    ];
                    resultInfo(true, '', ['data' => base64_encode($fileData), 'mime_type' => $mimeMap[$ext] ?? 'application/octet-stream']);
                    return;
                }
            }
        }
    }

    // Meta-Media-ID — von Meta herunterladen und lokal cachen
    $config = _getWhatsAppConfig();
    $accessToken = $config['whatsapp_access_token'] ?? '';

    if (empty($accessToken)) {
        resultInfo(false, 'WHATSAPP_NOT_CONFIGURED', 'WhatsApp Business API ist nicht konfiguriert');
        return;
    }

    // Schritt 1: Download-URL von Meta holen
    $ch = curl_init("https://graph.facebook.com/v21.0/{$mediaId}");
    curl_setopt_array($ch, [
        CURLOPT_HTTPHEADER => ['Authorization: Bearer ' . $accessToken],
        CURLOPT_RETURNTRANSFER => true,
        CURLOPT_TIMEOUT => 15,
    ]);
    $response = curl_exec($ch);
    $httpCode = curl_getinfo($ch, CURLINFO_HTTP_CODE);
    curl_close($ch);

    if ($httpCode !== 200) {
        resultInfo(false, 'WHATSAPP_MEDIA_ERROR', 'Mediendatei konnte nicht abgerufen werden');
        return;
    }

    $mediaInfo = json_decode($response, true);
    $downloadUrl = $mediaInfo['url'] ?? '';
    $mimeType = $mediaInfo['mime_type'] ?? 'application/octet-stream';

    if (empty($downloadUrl)) {
        resultInfo(false, 'WHATSAPP_MEDIA_ERROR', 'Keine Download-URL erhalten');
        return;
    }

    // Schritt 2: Datei herunterladen
    $ch = curl_init($downloadUrl);
    curl_setopt_array($ch, [
        CURLOPT_HTTPHEADER => ['Authorization: Bearer ' . $accessToken],
        CURLOPT_RETURNTRANSFER => true,
        CURLOPT_TIMEOUT => 30,
        CURLOPT_FOLLOWLOCATION => true,
    ]);
    $fileData = curl_exec($ch);
    $httpCode = curl_getinfo($ch, CURLINFO_HTTP_CODE);
    curl_close($ch);

    if ($httpCode !== 200 || empty($fileData)) {
        resultInfo(false, 'WHATSAPP_MEDIA_ERROR', 'Datei konnte nicht heruntergeladen werden');
        return;
    }

    // Schritt 3: Lokal cachen — beim naechsten Aufruf direkt von Platte lesen
    _cacheWhatsAppMedia($mediaId, $fileData, $mimeType);

    resultInfo(true, '', [
        'data' => base64_encode($fileData),
        'mime_type' => $mimeType
    ]);
}

/**
 * Kunden-/Lieferanten-Typ und Ordner-Basispfad ermitteln
 *
 * @param int $customerId Kunden- oder Lieferanten-ID
 * @return array|null ['src' => 'C'|'V', 'basePath' => 'customers'|'vendors']
 */
function _resolveCustomerSrc($customerId) {
    $db = DbhCompany::begin();
    $row = $db->getOne(
        "SELECT 'C' AS src FROM customer WHERE id = :id
         UNION ALL
         SELECT 'V' AS src FROM vendor WHERE id = :id2
         LIMIT 1",
        [':id' => $customerId, ':id2' => $customerId]
    );
    if (!$row) return null;
    return [
        'src' => $row['src'],
        'basePath' => ($row['src'] === 'V') ? 'vendors' : 'customers',
    ];
}

/**
 * WhatsApp-Mediendatei von Meta laden oder lokale Datei lesen
 *
 * @param string $mediaId Meta Media-ID oder lokaler Pfad (customers/... oder vendors/...)
 * @return array|null ['data' => binary, 'mime_type' => string]
 */
function _fetchWhatsAppMediaData($mediaId) {
    if (preg_match('#^(customers|vendors|whatsapp_unmatched|whatsapp_cache)/#', $mediaId)) {
        $dataDir = fmDataDir();
        $localPath = $dataDir . '/' . $mediaId;
        $resolved = realpath($localPath);
        if ($resolved === false || strpos($resolved, $dataDir) !== 0) return null;
        $fileData = file_get_contents($resolved);
        if ($fileData === false) return null;

        $ext = strtolower(pathinfo($resolved, PATHINFO_EXTENSION));
        $mimeMap = [
            'ogg' => 'audio/ogg', 'mp3' => 'audio/mpeg', 'mp4' => 'video/mp4',
            'jpg' => 'image/jpeg', 'jpeg' => 'image/jpeg', 'png' => 'image/png', 'webp' => 'image/webp',
            'pdf' => 'application/pdf', '3gp' => 'video/3gpp',
        ];
        return ['data' => $fileData, 'mime_type' => $mimeMap[$ext] ?? 'application/octet-stream'];
    }

    // Bereits gecacht? Prüfen ob die Meta-ID schon lokal vorliegt
    $dataDir = fmDataDir();
    if ($dataDir) {
        $cached = glob($dataDir . '/whatsapp_cache/' . $mediaId . '.*');
        if (!empty($cached)) {
            $resolved = realpath($cached[0]);
            if ($resolved && strpos($resolved, $dataDir) === 0) {
                $fileData = file_get_contents($resolved);
                if ($fileData !== false) {
                    $ext = strtolower(pathinfo($resolved, PATHINFO_EXTENSION));
                    $mimeMap = [
                        'ogg' => 'audio/ogg', 'mp3' => 'audio/mpeg', 'mp4' => 'video/mp4',
                        'jpg' => 'image/jpeg', 'jpeg' => 'image/jpeg', 'png' => 'image/png', 'webp' => 'image/webp',
                        'pdf' => 'application/pdf', '3gp' => 'video/3gpp',
                    ];
                    return ['data' => $fileData, 'mime_type' => $mimeMap[$ext] ?? 'application/octet-stream'];
                }
            }
        }
    }

    // Von Meta herunterladen
    $config = _getWhatsAppConfig();
    $accessToken = $config['whatsapp_access_token'] ?? '';
    if (empty($accessToken)) return null;

    $ch = curl_init("https://graph.facebook.com/v21.0/{$mediaId}");
    curl_setopt_array($ch, [
        CURLOPT_HTTPHEADER => ['Authorization: Bearer ' . $accessToken],
        CURLOPT_RETURNTRANSFER => true,
        CURLOPT_TIMEOUT => 15,
    ]);
    $response = curl_exec($ch);
    $httpCode = curl_getinfo($ch, CURLINFO_HTTP_CODE);
    curl_close($ch);
    if ($httpCode !== 200) return null;

    $mediaInfo = json_decode($response, true);
    $downloadUrl = $mediaInfo['url'] ?? '';
    $mimeType = $mediaInfo['mime_type'] ?? 'application/octet-stream';
    if (empty($downloadUrl)) return null;

    $ch = curl_init($downloadUrl);
    curl_setopt_array($ch, [
        CURLOPT_HTTPHEADER => ['Authorization: Bearer ' . $accessToken],
        CURLOPT_RETURNTRANSFER => true,
        CURLOPT_TIMEOUT => 30,
        CURLOPT_FOLLOWLOCATION => true,
    ]);
    $fileData = curl_exec($ch);
    $httpCode = curl_getinfo($ch, CURLINFO_HTTP_CODE);
    curl_close($ch);
    if ($httpCode !== 200 || empty($fileData)) return null;

    // Lokal cachen fuer zukuenftige Aufrufe
    _cacheWhatsAppMedia($mediaId, $fileData, $mimeType);

    return ['data' => $fileData, 'mime_type' => $mimeType];
}

/**
 * Heruntergeladene Meta-Medien lokal cachen und media_url in der DB aktualisieren
 *
 * Speichert die Datei unter data/whatsapp_cache/{mediaId}.{ext} und aktualisiert
 * alle whatsapp_messages-Eintraege mit dieser Media-ID auf den lokalen Pfad.
 * Beim naechsten Aufruf wird die Datei direkt von Platte gelesen.
 *
 * @param string $metaMediaId Meta Media-ID
 * @param string $fileData Binaerdaten der Datei
 * @param string $mimeType MIME-Type der Datei
 */
function _cacheWhatsAppMedia(string $metaMediaId, string $fileData, string $mimeType): void {
    $dataDir = fmDataDir();
    if (!$dataDir) return;

    $cacheDir = $dataDir . '/whatsapp_cache';
    if (!is_dir($cacheDir)) {
        mkdir($cacheDir, 0755, true);
    }

    // Dateiendung aus MIME-Type
    $extMap = [
        'audio/ogg' => 'ogg', 'audio/mpeg' => 'mp3', 'audio/mp4' => 'mp4',
        'image/jpeg' => 'jpg', 'image/png' => 'png', 'image/webp' => 'webp',
        'video/mp4' => 'mp4', 'video/3gpp' => '3gp',
        'application/pdf' => 'pdf',
    ];
    $mimeBase = strtolower(trim(explode(';', $mimeType)[0]));
    $ext = $extMap[$mimeBase] ?? 'bin';

    $filename = $metaMediaId . '.' . $ext;
    $fullPath = $cacheDir . '/' . $filename;

    if (file_put_contents($fullPath, $fileData) === false) return;

    // DB aktualisieren: media_url auf lokalen Cache-Pfad setzen
    $localPath = 'whatsapp_cache/' . $filename;
    try {
        $db = DbhCompany::begin();
        $db->execute(
            "UPDATE whatsapp_messages SET media_url = :local WHERE media_url = :meta",
            [':local' => $localPath, ':meta' => $metaMediaId]
        );
    } catch (\Exception $e) {
        // Cache-Update ist nicht kritisch
    }
}

/**
 * Ordnerstruktur fuer Speichern-Dialog laden
 *
 * Ermittelt automatisch ob Kunde oder Lieferant und gibt die Ordner zurueck.
 *
 * @param int    $data['customer_id'] Kunden- oder Lieferanten-ID
 * @param string $data['path'] Optionaler Unterpfad (relativ zum Kundenordner)
 * @testdata {"customer_id": 1, "path": ""}
 */
function getWhatsAppMediaSaveFolders($data) {
    $customerId = intval($data['customer_id'] ?? 0);
    $subPath = trim($data['path'] ?? '');

    if ($customerId <= 0) {
        resultInfo(false, 'VALIDATION_ERROR', 'customer_id ist erforderlich');
        return;
    }

    $cv = _resolveCustomerSrc($customerId);
    if (!$cv) {
        resultInfo(false, 'NOT_FOUND', 'Kunde/Lieferant nicht gefunden');
        return;
    }

    // Ordnerstruktur sicherstellen (Symlinks, Fahrzeuge etc.)
    $db = DbhCompany::begin();
    $table = ($cv['src'] === 'V') ? 'vendor' : 'customer';
    $row = $db->getOne("SELECT name FROM $table WHERE id = :id", [':id' => $customerId]);
    ensureCustomerFolder($customerId, $cv['src'], trim($row['name'] ?? ''));

    $dataDir = fmDataDir();
    $cvDir = $dataDir . '/' . $cv['basePath'] . '/' . $customerId;

    if (!is_dir($cvDir)) {
        fmMkdir($cvDir);
    }

    $targetDir = $cvDir;
    if ($subPath !== '') {
        $subPath = str_replace(['..', "\0"], '', $subPath);
        $subPath = trim($subPath, '/');
        $targetDir = $cvDir . '/' . $subPath;
        if (!is_dir($targetDir)) {
            $targetDir = $cvDir;
            $subPath = '';
        }
    }

    // Interne Ordner ausblenden
    $hiddenFolders = ['whatsapp'];

    $folders = [];
    if (is_dir($targetDir)) {
        foreach (scandir($targetDir) as $item) {
            if ($item === '.' || $item === '..' || $item[0] === '.') continue;
            if ($subPath === '' && in_array($item, $hiddenFolders)) continue;
            $fullPath = $targetDir . '/' . $item;
            if (is_link($fullPath)) {
                $resolved = realpath($fullPath);
                if ($resolved && is_dir($resolved)) {
                    $folders[] = $item;
                }
            } elseif (is_dir($fullPath)) {
                $folders[] = $item;
            }
        }
        sort($folders);
    }

    resultInfo(true, '', [
        'folders' => $folders,
        'path' => $subPath,
        'src' => $cv['src'],
    ]);
}

/**
 * WhatsApp-Mediendatei im Kunden-/Lieferantenordner speichern
 *
 * Laedt die Datei (lokal oder von Meta) und speichert sie im gewaehlten
 * Unterordner des zugeordneten Kunden bzw. Lieferanten.
 *
 * @param string $data['media_id'] Meta Media-ID oder lokaler Pfad
 * @param int    $data['customer_id'] Kunden- oder Lieferanten-ID
 * @param string $data['filename'] Gewuenschter Dateiname
 * @param string $data['path'] Optionaler Unterpfad (Zielordner relativ zum Kundenordner)
 * @testdata {"media_id": "customers/1/whatsapp/test.pdf", "customer_id": 1, "filename": "test.pdf", "path": ""}
 */
function saveWhatsAppMediaToFolder($data) {
    $mediaId = trim($data['media_id'] ?? '');
    $customerId = intval($data['customer_id'] ?? 0);
    $filename = trim($data['filename'] ?? '');
    $subPath = trim($data['path'] ?? '');

    if (empty($mediaId) || $customerId <= 0) {
        resultInfo(false, 'VALIDATION_ERROR', 'media_id und customer_id sind erforderlich');
        return;
    }

    $cv = _resolveCustomerSrc($customerId);
    if (!$cv) {
        resultInfo(false, 'NOT_FOUND', 'Kunde/Lieferant nicht gefunden');
        return;
    }

    // Mediendatei laden
    $media = _fetchWhatsAppMediaData($mediaId);
    if (!$media) {
        resultInfo(false, 'WHATSAPP_MEDIA_ERROR', 'Datei konnte nicht geladen werden');
        return;
    }

    // Dateiname bereinigen
    if (empty($filename)) {
        $ext = strtolower(pathinfo($mediaId, PATHINFO_EXTENSION));
        if (empty($ext)) {
            $extMap = [
                'application/pdf' => 'pdf', 'image/jpeg' => 'jpg', 'image/png' => 'png',
                'image/webp' => 'webp', 'audio/ogg' => 'ogg', 'video/mp4' => 'mp4',
            ];
            $ext = $extMap[$media['mime_type']] ?? 'bin';
        }
        $filename = 'whatsapp_' . date('Y-m-d_H-i-s') . '.' . $ext;
    }
    $filename = basename($filename);
    $filename = preg_replace('/[^\w.\-]/', '_', $filename);

    // Zielverzeichnis bestimmen
    $dataDir = fmDataDir();
    $cvDir = $dataDir . '/' . $cv['basePath'] . '/' . $customerId;
    if (!is_dir($cvDir)) {
        mkdir($cvDir, 0755, true);
    }

    $targetDir = $cvDir;
    if ($subPath !== '') {
        $subPath = str_replace(['..', "\0"], '', $subPath);
        $subPath = trim($subPath, '/');
        $targetDir = $cvDir . '/' . $subPath;
        if (!is_dir($targetDir)) {
            mkdir($targetDir, 0755, true);
        }
    }

    $filePath = $targetDir . '/' . $filename;

    // Bei Namenskollision Nummer anhaengen
    if (file_exists($filePath)) {
        $pathInfo = pathinfo($filename);
        $base = $pathInfo['filename'];
        $ext = isset($pathInfo['extension']) ? '.' . $pathInfo['extension'] : '';
        $counter = 1;
        while (file_exists($targetDir . '/' . $base . '_' . $counter . $ext)) {
            $counter++;
        }
        $filename = $base . '_' . $counter . $ext;
        $filePath = $targetDir . '/' . $filename;
    }

    file_put_contents($filePath, $media['data']);

    resultInfo(true, 'SAVED', [
        'filename' => $filename,
        'path' => $subPath,
        'size' => strlen($media['data']),
        'src' => $cv['src'],
    ]);
}

/**
 * Aktuelles WhatsApp-Profilbild abrufen
 *
 * @testdata {}
 */
function getWhatsAppProfilePicture($data) {
    $config = _getWhatsAppConfig();
    $accessToken = $config['whatsapp_access_token'] ?? '';
    $phoneNumberId = $config['whatsapp_phone_number_id'] ?? '';

    if (empty($accessToken) || empty($phoneNumberId)) {
        resultInfo(false, 'WHATSAPP_NOT_CONFIGURED', 'WhatsApp Business API ist nicht konfiguriert');
        return;
    }

    $url = "https://graph.facebook.com/v21.0/{$phoneNumberId}/whatsapp_business_profile?fields=profile_picture_url";

    $ch = curl_init($url);
    curl_setopt_array($ch, [
        CURLOPT_HTTPHEADER => ['Authorization: Bearer ' . $accessToken],
        CURLOPT_RETURNTRANSFER => true,
        CURLOPT_TIMEOUT => 15,
    ]);
    $resp = curl_exec($ch);
    $httpCode = curl_getinfo($ch, CURLINFO_HTTP_CODE);
    $curlError = curl_error($ch);
    curl_close($ch);

    if ($curlError) {
        resultInfo(false, 'CURL_ERROR', $curlError);
        return;
    }

    $respData = json_decode($resp, true);

    if ($httpCode !== 200) {
        $errorMsg = $respData['error']['message'] ?? 'Fehler beim Abrufen des Profilbilds';
        resultInfo(false, 'API_ERROR', "HTTP {$httpCode}: {$errorMsg}");
        return;
    }

    $profileData = $respData['data'][0] ?? [];
    $pictureUrl = $profileData['profile_picture_url'] ?? '';

    resultInfo(true, '', ['profile_picture_url' => $pictureUrl]);
}

/**
 * WhatsApp-Profilbild hochladen und bei Meta einreichen
 *
 * Validiert Bildformat (JPEG/PNG), Groesse (max 5MB) und Abmessungen (640x640).
 * Laedt das Bild ueber die Resumable Upload API hoch und aktualisiert das Business-Profil.
 *
 * @param string $data['image_base64'] Base64-kodiertes Bild (JPEG oder PNG)
 * @param string $data['filename'] Dateiname mit Endung
 * @testdata {"image_base64": "", "filename": "profilbild.jpg"}
 */
function updateWhatsAppProfilePicture($data) {
    $config = _getWhatsAppConfig();
    $accessToken = $config['whatsapp_access_token'] ?? '';
    $phoneNumberId = $config['whatsapp_phone_number_id'] ?? '';

    if (empty($accessToken) || empty($phoneNumberId)) {
        resultInfo(false, 'WHATSAPP_NOT_CONFIGURED', 'WhatsApp Business API ist nicht konfiguriert');
        return;
    }

    $imageBase64 = $data['image_base64'] ?? '';
    $filename = trim($data['filename'] ?? 'profile.jpg');

    if (empty($imageBase64)) {
        resultInfo(false, 'INVALID_INPUT', 'Kein Bild angegeben');
        return;
    }

    // Base64 dekodieren
    $binaryData = base64_decode($imageBase64);
    if ($binaryData === false) {
        resultInfo(false, 'INVALID_INPUT', 'Ungültige Base64-Daten');
        return;
    }

    // Dateigröße prüfen (max 5MB)
    $fileSize = strlen($binaryData);
    if ($fileSize > 5 * 1024 * 1024) {
        resultInfo(false, 'FILE_TOO_LARGE', 'Das Bild darf maximal 5 MB groß sein');
        return;
    }

    // MIME-Type bestimmen und prüfen (nur JPEG/PNG)
    $extLower = strtolower(pathinfo($filename, PATHINFO_EXTENSION));
    $allowedMimes = [
        'jpg' => 'image/jpeg',
        'jpeg' => 'image/jpeg',
        'png' => 'image/png',
    ];
    if (!isset($allowedMimes[$extLower])) {
        resultInfo(false, 'INVALID_FORMAT', 'Nur JPEG und PNG sind erlaubt');
        return;
    }
    $mime = $allowedMimes[$extLower];

    // Abmessungen prüfen
    $tmpFile = tempnam(sys_get_temp_dir(), 'wa_pp_');
    file_put_contents($tmpFile, $binaryData);
    $imageInfo = getimagesize($tmpFile);

    if ($imageInfo === false) {
        unlink($tmpFile);
        resultInfo(false, 'INVALID_IMAGE', 'Die Datei ist kein gültiges Bild');
        return;
    }

    $width = $imageInfo[0];
    $height = $imageInfo[1];

    if ($width < 192 || $height < 192) {
        unlink($tmpFile);
        resultInfo(false, 'IMAGE_TOO_SMALL', "Das Bild muss mindestens 192x192 Pixel groß sein (aktuell: {$width}x{$height})");
        return;
    }

    if ($width > 640 || $height > 640) {
        unlink($tmpFile);
        resultInfo(false, 'IMAGE_TOO_LARGE', "Das Bild darf maximal 640x640 Pixel groß sein (aktuell: {$width}x{$height})");
        return;
    }

    if ($width !== $height) {
        unlink($tmpFile);
        resultInfo(false, 'IMAGE_NOT_SQUARE', "Das Bild muss quadratisch sein (aktuell: {$width}x{$height})");
        return;
    }

    unlink($tmpFile);

    // writeLog("=== updateWhatsAppProfilePicture ===");
    // writeLog("filename: {$filename}, size: {$fileSize}, dimensions: {$width}x{$height}");

    // 1. App-ID ermitteln via debug_token
    $ch = curl_init("https://graph.facebook.com/v21.0/debug_token?input_token={$accessToken}");
    curl_setopt_array($ch, [
        CURLOPT_HTTPHEADER => ['Authorization: Bearer ' . $accessToken],
        CURLOPT_RETURNTRANSFER => true,
        CURLOPT_TIMEOUT => 15,
    ]);
    $resp = curl_exec($ch);
    curl_close($ch);
    $debugData = json_decode($resp, true);
    $appId = $debugData['data']['app_id'] ?? null;

    if (!$appId) {
        resultInfo(false, 'APP_ID_ERROR', 'App-ID konnte nicht ermittelt werden. Bitte Access Token prüfen.');
        return;
    }

    // 2. Upload-Session erstellen (Resumable Upload API)
    $sessionUrl = "https://graph.facebook.com/v21.0/{$appId}/uploads?file_length={$fileSize}&file_type=" . urlencode($mime) . "&access_token=" . urlencode($accessToken);

    $ch = curl_init($sessionUrl);
    curl_setopt_array($ch, [
        CURLOPT_POST => true,
        CURLOPT_POSTFIELDS => '',
        CURLOPT_RETURNTRANSFER => true,
        CURLOPT_TIMEOUT => 15,
    ]);
    $resp = curl_exec($ch);
    $httpCode = curl_getinfo($ch, CURLINFO_HTTP_CODE);
    curl_close($ch);

    $sessionData = json_decode($resp, true);
    $uploadSessionId = $sessionData['id'] ?? null;

    if (!$uploadSessionId) {
        $errorMsg = $sessionData['error']['message'] ?? 'Upload-Session konnte nicht erstellt werden';
        resultInfo(false, 'UPLOAD_SESSION_ERROR', "HTTP {$httpCode}: {$errorMsg}");
        return;
    }

    // writeLog("Upload Session erstellt: {$uploadSessionId}");

    // 3. Bild hochladen
    $uploadUrl = "https://graph.facebook.com/v21.0/{$uploadSessionId}";

    $ch = curl_init($uploadUrl);
    curl_setopt_array($ch, [
        CURLOPT_POST => true,
        CURLOPT_POSTFIELDS => $binaryData,
        CURLOPT_HTTPHEADER => [
            'Authorization: OAuth ' . $accessToken,
            'file_offset: 0',
            'Content-Type: ' . $mime
        ],
        CURLOPT_RETURNTRANSFER => true,
        CURLOPT_TIMEOUT => 60,
    ]);
    $resp = curl_exec($ch);
    $httpCode = curl_getinfo($ch, CURLINFO_HTTP_CODE);
    $curlError = curl_error($ch);
    curl_close($ch);

    if ($curlError) {
        resultInfo(false, 'UPLOAD_ERROR', $curlError);
        return;
    }

    $uploadData = json_decode($resp, true);
    $handle = $uploadData['h'] ?? null;

    if (!$handle) {
        $errorMsg = $uploadData['error']['message'] ?? 'Upload-Handle konnte nicht ermittelt werden';
        resultInfo(false, 'UPLOAD_ERROR', "HTTP {$httpCode}: {$errorMsg}");
        return;
    }

    // writeLog("Upload Handle erhalten: {$handle}");

    // 4. Business-Profil mit neuem Profilbild aktualisieren
    $profileUrl = "https://graph.facebook.com/v21.0/{$phoneNumberId}/whatsapp_business_profile";

    $ch = curl_init($profileUrl);
    curl_setopt_array($ch, [
        CURLOPT_POST => true,
        CURLOPT_POSTFIELDS => json_encode([
            'messaging_product' => 'whatsapp',
            'profile_picture_handle' => $handle
        ]),
        CURLOPT_HTTPHEADER => [
            'Authorization: Bearer ' . $accessToken,
            'Content-Type: application/json'
        ],
        CURLOPT_RETURNTRANSFER => true,
        CURLOPT_TIMEOUT => 30,
    ]);
    $resp = curl_exec($ch);
    $httpCode = curl_getinfo($ch, CURLINFO_HTTP_CODE);
    $curlError = curl_error($ch);
    curl_close($ch);

    if ($curlError) {
        resultInfo(false, 'PROFILE_UPDATE_ERROR', $curlError);
        return;
    }

    $profileData = json_decode($resp, true);

    if ($httpCode !== 200 || empty($profileData['success'])) {
        $errorMsg = $profileData['error']['message'] ?? 'Profilbild konnte nicht aktualisiert werden';
        resultInfo(false, 'PROFILE_UPDATE_ERROR', "HTTP {$httpCode}: {$errorMsg}");
        return;
    }

    // writeLog("Profilbild erfolgreich aktualisiert");

    resultInfo(true, '', ['message' => 'Profilbild erfolgreich aktualisiert']);
}

// ============================================================================
// SMS-Ausweiche
// ============================================================================
// Die API-Aktionen zum Senden laufen über eine Hülle: Scheitert der WhatsApp-
// Versand (nicht eingerichtet, Nummer ohne WhatsApp, Vorlage fehlt, Meta-Fehler …),
// geht dieselbe Nachricht per SMS (backend/api/sms/sms_lib.php) – Dateien als Link.
// Die Antwort trägt dann sms_fallback; main.js meldet das dem Benutzer.
// Scheitert die WhatsApp erst später (Status failed im Webhook), springt
// backend/webhook/whatsapp.php ein. Abschalten: defaults_oserp.sms_whatsapp_fallback = 0.

/**
 * WhatsApp-Vorlage mit Parametern als Text (für die Ausweich-SMS)
 */
function _waRenderTemplateText($db, int $templateId, array $parameters, int $customerId): string {
    $tpl = $templateId > 0 ? $db->getOne("SELECT body_text FROM whatsapp_templates WHERE id = :id", [':id' => $templateId]) : null;
    $text = (string)($tpl['body_text'] ?? '');
    foreach (array_values($parameters) as $i => $val) {
        $text = str_replace('{{'.($i + 1).'}}', (string)$val, $text);
    }
    return trim(_replaceSystemPlaceholders(preg_replace('/\{\{\d+\}\}/', '', $text), $customerId));
}

/**
 * Sendefunktion ausführen und bei Scheitern auf SMS ausweichen
 *
 * @param callable $raw        eigentliche WhatsApp-Funktion (antwortet per resultInfo)
 * @param array    $data       Aufrufdaten (to, customer_id, employee_id, …)
 * @param callable $smsContext fn($db): array text, media_url, media_name, record_table, record_id
 */
function _waWithSmsFallback(callable $raw, array $data, callable $smsContext): void {
    ob_start();
    try {
        $raw($data);
    } catch (\Throwable $e) {
        ob_end_clean();
        throw $e;
    }
    $out = (string)ob_get_clean();
    $res = json_decode($out, true);
    if (!is_array($res) || !empty($res['success']) || ($res['text'] ?? '') === 'INVALID_INPUT') {
        echo $out;
        return;
    }
    $reason = is_string($res['payload'] ?? null) ? $res['payload'] : (string)($res['text'] ?? 'WhatsApp');
    $db = DbhCompany::begin();
    $cfg = smsSettings($db);
    if ($cfg['api_key'] === '' || !$cfg['fallback'] || trim((string)($data['to'] ?? '')) === '') {
        echo $out;
        return;
    }
    try {
        $sms = smsWhatsAppFallback($db, $smsContext($db) + [
            'phone' => (string)$data['to'],
            'customer_id' => (int)($data['customer_id'] ?? 0) ?: null,
            'employee_id' => $data['employee_id'] ?? null,
            'reason' => $reason,
        ]);
    } catch (\Throwable $e) {
        error_log('[WHATSAPP→SMS] '.$e->getMessage());
        echo $out;
        return;
    }
    if ($sms && $sms['success']) {
        resultInfo(true, '', ['status' => 'sent', 'sms_fallback' => smsFallbackPayload($sms, $reason)]);
        return;
    }
    resultInfo(false, (string)($res['text'] ?? 'WHATSAPP_ERROR'), $reason.($sms ? ' — SMS: '.$sms['error'] : ''));
}

/**
 * Datei aus dem Aufruf für die Ausweich-SMS ablegen (Link statt Anhang)
 */
function _waFallbackFile($db, array $data): array {
    $binary = base64_decode((string)($data['document_base64'] ?? ''), true);
    if ($binary === false || $binary === '') return [];
    $media = smsStoreFile($db, (int)($data['customer_id'] ?? 0), $binary, (string)($data['filename'] ?? 'Dokument.pdf'));
    return ['media_url' => $media, 'media_name' => basename($media)];
}

/**
 * WhatsApp-Nachricht senden (Meta Cloud API); außerhalb des 24-h-Fensters als
 * Chat-Vorlage. Geht das nicht, wird die Nachricht als SMS gesendet.
 *
 * @param string $data['to'] Rufnummer
 * @param string $data['message'] Text
 * @param int    $data['customer_id'] Kunde (optional)
 * @param string $data['customer_name'] Name für die Chat-Vorlage (optional)
 * @testdata {"to": "+491234567890", "message": "Ihr Fahrzeug ist fertig.", "customer_id": 0}
 */
function sendWhatsAppMessage($data) {
    _waWithSmsFallback('_sendWhatsAppMessageRaw', $data, fn($db) => [
        'text' => _replaceSystemPlaceholders(trim((string)($data['message'] ?? '')), (int)($data['customer_id'] ?? 0)),
    ]);
}

/**
 * Standort per WhatsApp senden; Ausweiche: SMS mit Kartenlink
 *
 * @param string $data['to'] Ziel-Telefonnummer
 * @param float  $data['latitude'] Breitengrad
 * @param float  $data['longitude'] Längengrad
 * @param int    $data['customer_id'] Kunden-ID (optional)
 * @testdata {"to": "+491234567890", "latitude": 52.5200, "longitude": 13.4050, "customer_id": 0}
 */
function sendWhatsAppLocation($data) {
    _waWithSmsFallback('_sendWhatsAppLocationRaw', $data, fn($db) => [
        'text' => 'https://www.google.com/maps?q='.(float)($data['latitude'] ?? 0).','.(float)($data['longitude'] ?? 0),
    ]);
}

/**
 * Beleg per WhatsApp-Vorlage mit Dokument senden (Faktura); Ausweiche: SMS mit
 * dem Vorlagentext und einem Link auf das PDF
 *
 * @param string $data['to'] Telefonnummer
 * @param int    $data['customer_id'] Kunden-ID
 * @param string $data['document_base64'] PDF als Base64
 * @param string $data['filename'] Dateiname
 * @param int    $data['template_id'] Template-ID (Dokument-Header)
 * @param array  $data['parameters'] Template-Platzhalter-Werte
 * @param string $data['record_table'] oe | ar | ap | delivery_orders (Versandanzeige)
 * @param int    $data['record_id'] Beleg-ID
 * @testdata {"to": "+491234567890", "customer_id": 1, "document_base64": "JVBERi0xLjQK", "filename": "Rechnung_123.pdf", "template_id": 1, "parameters": ["Herr Mueller", "R-123", "137.00"], "record_table": "ar", "record_id": 1}
 */
function sendWhatsAppDocument($data) {
    _waWithSmsFallback('_sendWhatsAppDocumentRaw', $data, fn($db) => [
        'text' => (_waRenderTemplateText($db, (int)($data['template_id'] ?? 0), (array)($data['parameters'] ?? []), (int)($data['customer_id'] ?? 0))
                   ?: (string)($data['filename'] ?? '')).' {link}',
        'record_table' => $data['record_table'] ?? null,
        'record_id' => $data['record_id'] ?? null,
    ] + _waFallbackFile($db, $data));
}

/**
 * Datei im Chat senden (im 24-h-Fenster frei, sonst Vorlage); Ausweiche: SMS mit Link
 *
 * @param string $data['to'] Telefonnummer
 * @param string $data['message'] Begleittext (optional)
 * @param int    $data['customer_id'] Kunden-ID (optional)
 * @param string $data['document_base64'] Datei als Base64
 * @param string $data['filename'] Dateiname
 * @testdata {"to": "+491234567890", "document_base64": "JVBERi0xLjQK", "filename": "Dokument.pdf"}
 */
function sendWhatsAppChatDocument($data) {
    _waWithSmsFallback('_sendWhatsAppChatDocumentRaw', $data, fn($db) => [
        'text' => (trim((string)($data['message'] ?? '')) ?: (string)($data['filename'] ?? '')).' {link}',
    ] + _waFallbackFile($db, $data));
}

/**
 * Genehmigte Vorlage senden; Ausweiche: Vorlagentext als SMS
 *
 * @param string $data['to'] Telefonnummer
 * @param int    $data['template_id'] Template-ID
 * @param array  $data['parameters'] Platzhalter-Werte
 * @param int    $data['customer_id'] Kunden-ID (optional)
 * @testdata {"to": "+491234567890", "template_id": 1, "parameters": ["Herr Müller", "MOL-LX10", "137"]}
 */
function sendWhatsAppTemplateMessage($data) {
    _waWithSmsFallback('_sendWhatsAppTemplateMessageRaw', $data, fn($db) => [
        'text' => _waRenderTemplateText($db, (int)($data['template_id'] ?? 0), (array)($data['parameters'] ?? []), (int)($data['customer_id'] ?? 0)),
    ]);
}

/**
 * Adresse (Kartenlink, Telefonnummern) per Vorlage senden; Ausweiche: SMS mit
 * Kartenlink und Rufnummern
 *
 * @param string $data['to'] Telefonnummer
 * @param int    $data['customer_id'] Kunden-ID
 * @param string $data['customer_name'] Name des Kunden
 * @param string $data['maps_url'] Google-Maps-URL der Adresse
 * @param string $data['phone_list'] Telefonnummern mit tel:-Präfix
 * @param string $data['employee_name'] Name des Mitarbeiters
 * @testdata {"to": "+491234567890", "customer_id": 1, "customer_name": "Max Mustermann", "maps_url": "https://www.google.com/maps/search/?api=1&query=Musterstr+1", "phone_list": "tel:+491234567890 (Werkstatt)", "employee_name": "Hans Meier"}
 */
function sendWhatsAppAddressMessage($data) {
    _waWithSmsFallback('_sendWhatsAppAddressMessageRaw', $data, fn($db) => [
        'text' => trim(implode("\n", array_filter([
            (string)($data['maps_url'] ?? ''),
            str_replace(['tel:', ' | '], ['', "\n"], (string)($data['phone_list'] ?? '')),
            (string)($data['employee_name'] ?? ''),
        ]))),
    ]);
}
