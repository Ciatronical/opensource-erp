<?php
// backend/api/email/imap.class.php

/**
 * Einfacher IMAP-Client über stream_socket_client
 * Keine PHP-IMAP-Extension erforderlich
 */
class ImapClient {
    private $socket = null;
    private int $tagCounter = 0;
    private string $host;
    private int $port;
    private string $encryption;
    private string $username;
    private string $password;

    public function __construct(string $host, int $port, string $encryption, string $username, string $password) {
        $this->host = $host;
        $this->port = $port;
        $this->encryption = $encryption;
        $this->username = $username;
        $this->password = $password;
    }

    public function connect(): void {
        $scheme = $this->encryption === 'ssl' ? 'ssl://' : '';
        $context = stream_context_create([
            'ssl' => ['verify_peer' => false, 'verify_peer_name' => false, 'peer_name' => $this->host, 'SNI_enabled' => true]
        ]);

        // Zuerst über IPv4: PHP nimmt sonst die erste Adresse des Namens — meist IPv6 —
        // und wartet bei gestörtem IPv6 (Router verteilt Adressen, leitet aber nicht
        // weiter) die volle Zeit ab, ohne es über IPv4 zu versuchen. Erst wenn IPv4
        // nicht geht oder der Name keine IPv4-Adresse hat, der Name selbst.
        $this->socket = false;
        $ipv4 = filter_var($this->host, FILTER_VALIDATE_IP) ? '' : (string)@gethostbyname($this->host);
        if ($ipv4 !== '' && $ipv4 !== $this->host && filter_var($ipv4, FILTER_VALIDATE_IP, FILTER_FLAG_IPV4)) {
            $this->socket = @stream_socket_client($scheme . $ipv4 . ':' . $this->port, $errno, $errstr, 15, STREAM_CLIENT_CONNECT, $context);
        }
        if (!$this->socket) {
            $this->socket = @stream_socket_client($scheme . $this->host . ':' . $this->port, $errno, $errstr, 15, STREAM_CLIENT_CONNECT, $context);
        }
        if (!$this->socket) {
            throw new \RuntimeException("IMAP-Verbindung fehlgeschlagen: $errstr ($errno)");
        }

        stream_set_timeout($this->socket, 15);
        $this->readLine(); // Server greeting

        if ($this->encryption === 'tls' || $this->encryption === 'starttls') {
            $this->command('STARTTLS');
            if (!stream_socket_enable_crypto($this->socket, true, STREAM_CRYPTO_METHOD_TLSv1_2_CLIENT | STREAM_CRYPTO_METHOD_TLSv1_3_CLIENT)) {
                throw new \RuntimeException('STARTTLS fehlgeschlagen');
            }
        }

        $resp = $this->command('LOGIN "' . $this->escapeString($this->username) . '" "' . $this->escapeString($this->password) . '"');
        if (!$this->isOk($resp)) {
            // Server-Antwort für Diagnose loggen (ohne Passwort)
            $lines = array_values(array_filter(explode("\n", $resp), function($l) { return trim($l) !== ''; }));
            $lastLine = trim(end($lines) ?: '');
            $serverMsg = trim(preg_replace('/^A\d+\s*(NO|BAD)?\s*/i', '', $lastLine));
            error_log('[EMAIL] IMAP login failed for user "' . $this->username . '" on ' . $this->host . ':' . $this->port . ' — Response: ' . trim($resp));
            throw new \RuntimeException('IMAP-Login fehlgeschlagen' . ($serverMsg ? ': ' . $serverMsg : ''));
        }
    }

    public function disconnect(): void {
        if ($this->socket) {
            try { $this->idleDone(); } catch (\Exception $e) {}
            try { $this->command('LOGOUT'); } catch (\Exception $e) {}
            @fclose($this->socket);
            $this->socket = null;
        }
    }

    public function __destruct() {
        $this->disconnect();
    }

    /**
     * Ordnerliste abrufen
     */
    public function listFolders(): array {
        $resp = $this->command('LIST "" "*"');
        $folders = [];
        foreach (explode("\n", $resp) as $line) {
            if (preg_match('/\* LIST \(([^)]*)\) "([^"]*)" "?([^"\r\n]+)"?/', $line, $m)) {
                $flags = $m[1];
                $name = $this->decodeUtf7($m[3]);
                $folders[] = [
                    'name' => $name,
                    'delimiter' => $m[2],
                    'role' => $this->folderRole($name, $flags, $m[2]),
                    'flags' => $flags,
                    'hasChildren' => str_contains($flags, '\\HasChildren'),
                    'noSelect' => str_contains($flags, '\\Noselect'),
                ];
            }
        }
        return $folders;
    }

    /**
     * Ordner auswählen, gibt Anzahl Nachrichten zurück
     */
    public function selectFolder(string $folder): int {
        $resp = $this->command('SELECT ' . $this->mailbox($folder));
        if (!$this->isOk($resp)) {
            throw new \RuntimeException('IMAP-Ordner nicht gefunden: ' . $folder);
        }
        if (preg_match('/\* (\d+) EXISTS/', $resp, $m)) {
            return (int)$m[1];
        }
        return 0;
    }

    /**
     * Emails suchen
     * @param string $criteria IMAP-Suchkriterien (z.B. "ALL", "FROM foo@bar.com")
     * @return array UIDs
     */
    public function search(string $criteria = 'ALL'): array {
        $resp = $this->command('UID SEARCH ' . $criteria);
        if (preg_match('/\* SEARCH (.+)/', $resp, $m)) {
            return array_map('intval', preg_split('/\s+/', trim($m[1])));
        }
        return [];
    }

    /**
     * Email-Header + Flags für mehrere UIDs abrufen (ENVELOPE + FLAGS)
     */
    public function fetchHeaders(array $uids): array {
        if (empty($uids)) return [];

        $uidList = implode(',', $uids);
        $resp = $this->command('UID FETCH ' . $uidList . ' (FLAGS ENVELOPE BODYSTRUCTURE RFC822.SIZE)');

        return $this->parseEnvelopeResponse($resp);
    }

    /**
     * Einzelne Email komplett abrufen (Header + Body)
     */
    /**
     * @param bool $peek true = BODY.PEEK[] — die Mail bleibt im Postfach ungelesen
     *                   (Belegsuche im Hintergrund soll den Lesestatus nicht anfassen)
     */
    public function fetchMessage(int $uid, bool $peek = false): array {
        // Header + Struktur
        $headers = $this->fetchHeaders([$uid]);
        $header = $headers[$uid] ?? [];

        // Body abrufen
        $resp = $this->command('UID FETCH ' . $uid . ' (' . ($peek ? 'BODY.PEEK[]' : 'BODY[]') . ')');
        $raw = $this->extractBodyContent($resp);

        $parsed = $this->parseRawMessage($raw);
        return array_merge($header, $parsed);
    }

    /**
     * Email als gelesen markieren
     */
    public function markSeen(int $uid): void {
        $this->command('UID STORE ' . $uid . ' +FLAGS (\\Seen)');
    }

    /**
     * Nachricht in einen Ordner speichern (IMAP APPEND)
     *
     * @param string $folder Zielordner (z.B. "Sent", "INBOX.Sent")
     * @param string $rawMessage Rohe MIME-Nachricht
     * @param string $flags Flags (z.B. "\\Seen")
     */
    public function appendToFolder(string $folder, string $rawMessage, string $flags = '\\Seen'): void {
        $tag = 'A' . (++$this->tagCounter);
        $size = strlen($rawMessage);
        $cmd = $tag . ' APPEND ' . $this->mailbox($folder) . ' (' . $flags . ') {' . $size . '}' . "\r\n";
        fwrite($this->socket, $cmd);

        // Server antwortet mit "+" wenn bereit fuer Literal-Daten
        $cont = $this->readLine();
        if (!str_starts_with($cont, '+')) {
            throw new \RuntimeException('IMAP APPEND fehlgeschlagen: Server akzeptiert keine Daten — ' . $cont);
        }

        // Nachricht senden
        fwrite($this->socket, $rawMessage);
        fwrite($this->socket, "\r\n");

        // Antwort lesen
        $response = '';
        while (true) {
            $buf = $this->readLine();
            $response .= $buf . "\n";
            if (str_starts_with($buf, $tag . ' ')) break;
        }

        if (!$this->isOk($response)) {
            throw new \RuntimeException('IMAP APPEND fehlgeschlagen: ' . trim($response));
        }
    }

    /**
     * Sent-Ordner ermitteln (verschiedene IMAP-Server nutzen unterschiedliche Namen)
     *
     * @return string|null Ordnername oder null wenn nicht gefunden
     */
    public function findSentFolder(): ?string {
        $folders = $this->listFolders();
        $sentNames = ['Sent', 'INBOX.Sent', 'Sent Messages', 'Sent Items', 'Gesendete Objekte', 'Gesendete Elemente', 'Gesendet'];

        // Zuerst per \Sent Flag suchen (zuverlaessigste Methode)
        foreach ($folders as $f) {
            if (str_contains($f['flags'], '\\Sent')) {
                return $f['name'];
            }
        }

        // Fallback: nach bekannten Namen suchen (case-insensitive)
        foreach ($folders as $f) {
            foreach ($sentNames as $name) {
                if (strcasecmp($f['name'], $name) === 0) {
                    return $f['name'];
                }
            }
        }

        return null;
    }

    // ==================== Ordnerrollen, Zähler, Verschieben ====================

    /**
     * Rolle eines Ordners: inbox, sent, drafts, junk, trash, archive oder ''
     *
     * Zuerst die Kennzeichen des Servers (RFC 6154: \Sent, \Junk …), sonst der
     * letzte Namensteil — die Namen sind die, die verbreitete Server und
     * Mailprogramme für diese Ordner anlegen.
     */
    private function folderRole(string $name, string $flags, string $delimiter): string {
        if (strcasecmp($name, 'INBOX') === 0) return 'inbox';
        foreach (['\\Sent' => 'sent', '\\Drafts' => 'drafts', '\\Junk' => 'junk', '\\Trash' => 'trash', '\\Archive' => 'archive'] as $flag => $role) {
            if (stripos($flags, $flag) !== false) return $role;
        }
        $leaf = $delimiter !== '' && str_contains($name, $delimiter) ? substr($name, strrpos($name, $delimiter) + strlen($delimiter)) : $name;
        $leaf = mb_strtolower($leaf);
        $names = [
            'sent'    => ['sent', 'sent messages', 'sent items', 'gesendet', 'gesendete objekte', 'gesendete elemente'],
            'drafts'  => ['drafts', 'draft', 'entwürfe', 'entwurf'],
            'junk'    => ['junk', 'spam', 'junk e-mail', 'junk-e-mail', 'bulk mail', 'spamverdacht', 'unerwünscht'],
            'trash'   => ['trash', 'papierkorb', 'deleted', 'deleted items', 'deleted messages', 'gelöscht', 'gelöschte objekte', 'gelöschte elemente'],
            'archive' => ['archive', 'archiv', 'archives'],
        ];
        foreach ($names as $role => $list) {
            if (in_array($leaf, $list, true)) return $role;
        }
        return '';
    }

    /**
     * Ordner einer Rolle (junk, trash, archive, sent, drafts) ermitteln
     *
     * @param string|null $createAs legt den Ordner unter diesem Namen an, wenn es keinen gibt
     * @return string|null Ordnername
     */
    public function findSpecialFolder(string $role, ?string $createAs = null): ?string {
        $folders = $this->listFolders();
        foreach ($folders as $f) {
            if ($f['role'] === $role && !$f['noSelect']) return $f['name'];
        }
        if ($createAs === null) return null;
        // Unterordner des Posteingangs, wenn der Server alle Ordner dort führt (INBOX.Sent …)
        $prefix = '';
        foreach ($folders as $f) {
            if ($f['delimiter'] !== '' && stripos($f['name'], 'INBOX' . $f['delimiter']) === 0) {
                $prefix = 'INBOX' . $f['delimiter'];
                break;
            }
        }
        $name = $prefix . $createAs;
        $resp = $this->command('CREATE ' . $this->mailbox($name));
        if (!$this->isOk($resp)) return null;
        $this->command('SUBSCRIBE ' . $this->mailbox($name));
        return $name;
    }

    /** Anzahl aller und der ungelesenen Nachrichten eines Ordners (ohne ihn auszuwählen) */
    public function status(string $folder): array {
        $resp = $this->command('STATUS ' . $this->mailbox($folder) . ' (MESSAGES UNSEEN)');
        return [
            'messages' => preg_match('/MESSAGES (\d+)/', $resp, $m) ? (int)$m[1] : 0,
            'unseen'   => preg_match('/UNSEEN (\d+)/', $resp, $m) ? (int)$m[1] : 0,
        ];
    }

    /**
     * Schlagwörter (IMAP-Keywords) aus einer FLAGS-Liste: alles ohne Backslash,
     * klein geschrieben. Dieselben Schlagwörter zeigen auch andere Mailprogramme
     * (Thunderbird: $label1 … $label5 und eigene).
     *
     * @return string[]
     */
    public static function keywordsOf(string $flags): array {
        $keywords = [];
        foreach (preg_split('/\s+/', trim($flags), -1, PREG_SPLIT_NO_EMPTY) as $flag) {
            if ($flag[0] !== '\\') $keywords[] = strtolower($flag);
        }
        return array_values(array_unique($keywords));
    }

    /** Darf als Schlagwort an den Server gehen? (IMAP-Atom, keine Sonderzeichen) */
    public static function isKeyword(string $keyword): bool {
        return (bool)preg_match('/^[A-Za-z0-9$_.-]{1,60}$/', $keyword);
    }

    /**
     * Schlagwort an Nachrichten setzen oder entfernen. Anders als setFlags() meldet
     * diese Methode, wenn der Server ablehnt (Postfach ohne eigene Schlagwörter).
     */
    public function setKeyword(array $uids, string $keyword, bool $add = true): void {
        if (!self::isKeyword($keyword)) {
            throw new \RuntimeException('Ungültiges Schlagwort: ' . $keyword);
        }
        $uids = array_values(array_filter(array_map('intval', $uids)));
        if (!$uids) return;
        $resp = $this->command('UID STORE ' . implode(',', $uids) . ' ' . ($add ? '+' : '-') . 'FLAGS.SILENT (' . $keyword . ')');
        if (!$this->isOk($resp)) {
            throw new \RuntimeException('Der Mailserver nimmt das Schlagwort nicht an: ' . $this->lastLine($resp));
        }
    }

    /**
     * Kennzeichen setzen oder entfernen (\Seen, \Flagged, \Answered …)
     */
    public function setFlags(array $uids, string $flags, bool $add = true): void {
        $uids = array_values(array_filter(array_map('intval', $uids)));
        if (!$uids) return;
        $this->command('UID STORE ' . implode(',', $uids) . ' ' . ($add ? '+' : '-') . 'FLAGS.SILENT (' . $flags . ')');
    }

    /**
     * Nachrichten des ausgewählten Ordners in einen anderen verschieben
     *
     * MOVE (RFC 6851), sonst COPY + \Deleted + EXPUNGE. Meldet der Server die
     * neuen UIDs (UIDPLUS, COPYUID), kommen sie als Zuordnung alt → neu zurück —
     * damit lässt sich das Verschieben rückgängig machen.
     *
     * @return array<int, int> alte UID → neue UID im Zielordner (leer ohne UIDPLUS)
     */
    public function moveMessages(array $uids, string $target): array {
        $uids = array_values(array_filter(array_map('intval', $uids)));
        if (!$uids) return [];
        $set = implode(',', $uids);

        if ($this->hasCapabilityCached('MOVE')) {
            $resp = $this->command('UID MOVE ' . $set . ' ' . $this->mailbox($target));
            if (!$this->isOk($resp)) throw new \RuntimeException('Verschieben fehlgeschlagen: ' . $this->lastLine($resp));
            return $this->parseCopyUid($resp);
        }

        $resp = $this->command('UID COPY ' . $set . ' ' . $this->mailbox($target));
        if (!$this->isOk($resp)) throw new \RuntimeException('Verschieben fehlgeschlagen: ' . $this->lastLine($resp));
        $this->command('UID STORE ' . $set . ' +FLAGS.SILENT (\\Deleted)');
        $this->command($this->hasCapabilityCached('UIDPLUS') ? 'UID EXPUNGE ' . $set : 'EXPUNGE');
        return $this->parseCopyUid($resp);
    }

    /** Nachrichten des ausgewählten Ordners endgültig löschen */
    public function deleteMessages(array $uids): void {
        $uids = array_values(array_filter(array_map('intval', $uids)));
        if (!$uids) return;
        $set = implode(',', $uids);
        $this->command('UID STORE ' . $set . ' +FLAGS.SILENT (\\Deleted)');
        $this->command($this->hasCapabilityCached('UIDPLUS') ? 'UID EXPUNGE ' . $set : 'EXPUNGE');
    }

    /** UIDs zu Message-IDs im ausgewählten Ordner (Message-ID → UID) */
    public function findByMessageIds(array $messageIds): array {
        $found = [];
        foreach ($messageIds as $mid) {
            $mid = trim((string)$mid);
            if ($mid === '') continue;
            $uids = $this->search('HEADER Message-ID "' . $this->escapeString($mid) . '"');
            if ($uids) $found[$mid] = max($uids);
        }
        return $found;
    }

    /**
     * Suchbegriff als IMAP-Zeichenkette — mit CHARSET-Angabe für Umlaute
     * @return array{0: string, 1: string} [Präfix für SEARCH, Zeichenkette in Anführungszeichen]
     */
    public function searchString(string $text): array {
        $text = str_replace(["\r", "\n"], ' ', $text);
        $charset = preg_match('/[^\x20-\x7e]/', $text) ? 'CHARSET UTF-8 ' : '';
        return [$charset, '"' . $this->escapeString($text) . '"'];
    }

    /**
     * Listenzeilen für mehrere UIDs: Kennzeichen, Größe, Anhang und die Kopfzeilen
     * Von, An, Cc, Betreff, Datum, Message-ID (und was $extraFields nennt)
     *
     * Liest die Kopfzeilen selbst statt ENVELOPE: Anzeigenamen mit Klammern oder
     * Anführungszeichen bringen den ENVELOPE-Regex in parseSingleFetch() aus dem Tritt.
     *
     * @return array<int, array> UID → Zeile
     */
    public function fetchList(array $uids, array $extraFields = []): array {
        $uids = array_values(array_filter(array_map('intval', $uids)));
        if (!$uids) return [];
        $fields = array_merge(['FROM', 'TO', 'CC', 'SUBJECT', 'DATE', 'MESSAGE-ID', 'REPLY-TO', 'REFERENCES'], $extraFields);
        $resp = $this->command('UID FETCH ' . implode(',', $uids)
            . ' (UID FLAGS RFC822.SIZE BODYSTRUCTURE BODY.PEEK[HEADER.FIELDS (' . implode(' ', $fields) . ')])');

        $result = [];
        foreach (preg_split('/\n(?=\* \d+ FETCH)/', $resp) as $part) {
            // Kopfzeilen (Literal) herauslösen — der Rest sind die Angaben des Servers
            $headerStr = '';
            if (preg_match('/BODY\[HEADER\.FIELDS \([^)]*\)\] \{(\d+)\}\r?\n/', $part, $m, PREG_OFFSET_CAPTURE)) {
                $start = $m[0][1] + strlen($m[0][0]);
                $headerStr = substr($part, $start, (int)$m[1][0]);
                $part = substr($part, 0, $m[0][1]) . substr($part, $start + (int)$m[1][0]);
            }
            if (!preg_match('/\bUID (\d+)/', $part, $u)) continue;
            $uid = (int)$u[1];
            $flags = preg_match('/FLAGS \(([^)]*)\)/', $part, $f) ? $f[1] : '';
            $h = $this->parseHeaders($headerStr);
            [$fromName, $from] = $this->parseAddress($h['from'] ?? '');
            $time = strtotime($h['date'] ?? '');
            $structure = strtolower($part);

            $entry = [
                'uid' => $uid,
                'seen' => stripos($flags, '\\Seen') !== false,
                'flagged' => stripos($flags, '\\Flagged') !== false,
                'answered' => stripos($flags, '\\Answered') !== false,
                'forwarded' => stripos($flags, '$Forwarded') !== false,
                'keywords' => self::keywordsOf($flags),
                'subject' => $this->decodeHeaderText($h['subject'] ?? ''),
                'from' => $from,
                'from_name' => $fromName,
                'to' => $this->decodeHeaderText($h['to'] ?? ''),
                'cc' => $this->decodeHeaderText($h['cc'] ?? ''),
                'reply_to' => $this->parseAddress($h['reply-to'] ?? '')[1],
                'date' => $time ? date('c', $time) : ($h['date'] ?? ''),
                'message_id' => trim($h['message-id'] ?? ''),
                'references' => trim($h['references'] ?? ''),
                'size' => preg_match('/RFC822\.SIZE (\d+)/', $part, $sz) ? (int)$sz[1] : 0,
                'has_attachments' => str_contains($structure, '"attachment"') || str_contains($structure, '"application"'),
            ];
            foreach ($extraFields as $field) {
                $entry['headers'][strtolower($field)] = $this->decodeHeaderText($h[strtolower($field)] ?? '');
            }
            $result[$uid] = $entry;
        }
        return $result;
    }

    /**
     * Anfang einer Nachricht lesen (Text, HTML, Namen der Anhänge), ohne sie als
     * gelesen zu markieren — für den Spamfilter, der nur den Anfang braucht
     */
    public function fetchPreview(int $uid, int $bytes = 120000): array {
        $resp = $this->command('UID FETCH ' . $uid . ' (BODY.PEEK[]<0.' . $bytes . '>)');
        $raw = '';
        if (preg_match('/BODY\[\]<0> \{(\d+)\}\r?\n/', $resp, $m, PREG_OFFSET_CAPTURE)) {
            $raw = substr($resp, $m[0][1] + strlen($m[0][0]), (int)$m[1][0]);
        }
        $parsed = $this->parseRawMessage($raw);
        // Received-Zeilen (oberste zuerst = zuletzt durchlaufener Server) für die Sperrlisten
        $headerPart = preg_split('/\r?\n\r?\n/', $raw, 2)[0] ?? '';
        preg_match_all('/^Received:[ \t]*((?:.*)(?:\r?\n[ \t].*)*)/mi', $headerPart, $rm);
        $parsed['received'] = array_map(fn($l) => preg_replace('/\s+/', ' ', $l), $rm[1] ?? []);
        // Oberste Echtheitsprüfung (SPF, DKIM, DMARC) — die hat der empfangende Server eingetragen
        $parsed['auth_results'] = preg_match('/^Authentication-Results:[ \t]*((?:.*)(?:\r?\n[ \t].*)*)/mi', $headerPart, $am)
            ? preg_replace('/\s+/', ' ', $am[1]) : '';
        $parsed['attachment_names'] = array_column($parsed['attachments'], 'filename');
        unset($parsed['attachments']);
        return $parsed;
    }

    /** "Name <adresse>" zerlegen → [Name, adresse (klein geschrieben)] */
    private function parseAddress(string $value): array {
        $value = $this->decodeHeaderText($value);
        if (preg_match('/^(.*?)<\s*([^<>\s]+@[^<>\s]+)\s*>/s', $value, $m)) {
            return [trim($m[1], " \t\"'"), strtolower($m[2])];
        }
        if (preg_match('/([^\s<>"(),;:]+@[^\s<>"(),;:]+)/', $value, $m)) {
            return ['', strtolower($m[1])];
        }
        return [trim($value), ''];
    }

    /** Kopfzeile dekodieren; aufeinanderfolgende kodierte Wörter gehören ohne Leerraum zusammen */
    private function decodeHeaderText(string $value): string {
        $value = preg_replace('/(\?=)\s+(=\?)/', '$1$2', trim($value));
        $value = $this->decodeMimeHeader($value);
        return mb_check_encoding($value, 'UTF-8') ? $value : mb_convert_encoding($value, 'UTF-8', 'Windows-1252');
    }

    private ?string $capabilities = null;

    private function hasCapabilityCached(string $capability): bool {
        if ($this->capabilities === null) $this->capabilities = $this->command('CAPABILITY');
        return (bool)preg_match('/^\* CAPABILITY .*\b' . preg_quote($capability, '/') . '\b/mi', $this->capabilities);
    }

    /** [COPYUID <validity> <quelle> <ziel>] → alte UID → neue UID */
    private function parseCopyUid(string $resp): array {
        if (!preg_match('/\[COPYUID \d+ (\S+) (\S+)\]/', $resp, $m)) return [];
        $expand = function (string $set): array {
            $out = [];
            foreach (explode(',', $set) as $piece) {
                if (str_contains($piece, ':')) {
                    [$a, $b] = array_map('intval', explode(':', $piece, 2));
                    foreach (range(min($a, $b), max($a, $b)) as $n) $out[] = $n;
                } else {
                    $out[] = (int)$piece;
                }
            }
            return $out;
        };
        $from = $expand($m[1]);
        $to = $expand($m[2]);
        return count($from) === count($to) ? array_combine($from, $to) : [];
    }

    private function lastLine(string $resp): string {
        $lines = array_values(array_filter(explode("\n", $resp), fn($l) => trim($l) !== ''));
        return trim(preg_replace('/^A\d+\s*(NO|BAD)?\s*/i', '', trim(end($lines) ?: '')));
    }

    /** Ordnername als IMAP-Zeichenkette (Modified UTF-7, in Anführungszeichen) */
    private function mailbox(string $name): string {
        return '"' . $this->escapeString($this->encodeUtf7($name)) . '"';
    }

    private function encodeUtf7(string $s): string {
        if (!preg_match('/[^\x20-\x7e]|&/', $s)) return $s;
        return preg_replace_callback('/&|[^\x20-\x7e]+/u', function ($m) {
            if ($m[0] === '&') return '&-';
            $b64 = rtrim(base64_encode(mb_convert_encoding($m[0], 'UTF-16BE', 'UTF-8')), '=');
            return '&' . str_replace('/', ',', $b64) . '-';
        }, $s);
    }

    // ==================== Überwachung (IDLE) ====================
    // Für den Dienst oserp-email-eingang (backend/cli/email-eingang.php): Der Server
    // meldet neue Nachrichten im ausgewählten Ordner von sich aus (RFC 2177), der
    // Dienst wartet per stream_select() auf dem Socket. Ohne IDLE-Fähigkeit fragt
    // der Dienst mit noop() regelmäßig nach.

    private ?string $idleTag = null;
    private string $idleBuffer = '';

    /** Socket für stream_select() */
    public function getSocket() {
        return $this->socket;
    }

    /** Beherrscht der Server die Fähigkeit (z. B. IDLE)? */
    public function hasCapability(string $capability): bool {
        $resp = $this->command('CAPABILITY');
        return (bool)preg_match('/^\* CAPABILITY .*\b' . preg_quote($capability, '/') . '\b/mi', $resp);
    }

    /** Nächste zu vergebende UID eines Ordners (alles darunter ist bekannt) */
    public function uidNext(string $folder): int {
        $resp = $this->command('STATUS ' . $this->mailbox($folder) . ' (UIDNEXT)');
        return preg_match('/UIDNEXT (\d+)/', $resp, $m) ? (int)$m[1] : 0;
    }

    /**
     * Alle Adressen aus dem Umschlag (Von, Absender, Antwort an, An, Cc, Bcc)
     * der angegebenen Nachrichten, klein geschrieben und ohne Dubletten
     */
    /**
     * Absenderadresse je Nachricht aus dem From-Kopf (UID → adresse, klein geschrieben)
     *
     * Verlässlicher als der From-Teil von ENVELOPE in parseEnvelopeResponse(): ein
     * Anzeigename mit Klammern oder Anführungszeichen bringt den dortigen Regex aus dem Tritt.
     */
    public function fetchFromAddresses(array $uids): array {
        if (empty($uids)) return [];
        $resp = $this->command('UID FETCH ' . implode(',', $uids) . ' (UID BODY.PEEK[HEADER.FIELDS (FROM)])');
        $result = [];
        foreach (preg_split('/\n(?=\* \d+ FETCH)/', $resp) as $part) {
            if (!preg_match('/UID (\d+)/', $part, $u)) continue;
            if (!preg_match('/^From:[ \t]*((?:.*)(?:\r?\n[ \t].*)*)/mi', $part, $f)) continue;
            $from = $f[1];
            // <adresse> bevorzugen, sonst die erste Zeichenfolge mit @
            if (preg_match('/<\s*([^<>\s]+@[^<>\s]+)\s*>/', $from, $a) || preg_match('/([^\s<>"(),;:]+@[^\s<>"(),;:]+)/', $from, $a)) {
                $result[(int)$u[1]] = strtolower($a[1]);
            }
        }
        return $result;
    }

    public function fetchEnvelopeAddresses(array $uids): array {
        if (empty($uids)) return [];
        $resp = $this->command('UID FETCH ' . implode(',', $uids) . ' (ENVELOPE)');
        // Adressstruktur: (name adl mailbox host) — adl ist praktisch immer NIL
        preg_match_all('/NIL "([^"\s]+)" "([^"\s]+)"\)/', $resp, $m, PREG_SET_ORDER);
        $addresses = [];
        foreach ($m as $a) $addresses[strtolower($a[1] . '@' . $a[2])] = true;
        return array_keys($addresses);
    }

    /** IDLE beginnen; der Server meldet Änderungen danach unaufgefordert */
    public function idleStart(): void {
        $this->idleTag = 'A' . (++$this->tagCounter);
        $this->idleBuffer = '';
        fwrite($this->socket, $this->idleTag . " IDLE\r\n");
        while (true) {
            $line = $this->readLine();
            if (str_starts_with($line, '+')) return;
            if (str_starts_with($line, $this->idleTag . ' ')) {
                $this->idleTag = null;
                throw new \RuntimeException('IDLE abgelehnt: ' . $line);
            }
        }
    }

    /**
     * Gemeldete Zeilen ohne Warten abholen (nach stream_select())
     * @return bool true, wenn neue Nachrichten gemeldet wurden (EXISTS)
     */
    public function idleRead(): bool {
        stream_set_blocking($this->socket, false);
        try {
            while (($chunk = fread($this->socket, 65536)) !== false && $chunk !== '') {
                $this->idleBuffer .= $chunk;
            }
            $eof = feof($this->socket);
        } finally {
            stream_set_blocking($this->socket, true);
        }
        $exists = false;
        while (($pos = strpos($this->idleBuffer, "\n")) !== false) {
            $line = rtrim(substr($this->idleBuffer, 0, $pos), "\r");
            $this->idleBuffer = substr($this->idleBuffer, $pos + 1);
            if (preg_match('/^\* \d+ EXISTS/i', $line)) $exists = true;
            if (preg_match('/^\* BYE/i', $line)) throw new \RuntimeException('IMAP-Server hat die Verbindung beendet');
        }
        if ($eof) throw new \RuntimeException('IMAP-Verbindung unterbrochen');
        return $exists;
    }

    /**
     * IDLE beenden (vor jedem weiteren Befehl nötig)
     * @return bool true, wenn noch neue Nachrichten gemeldet wurden
     */
    public function idleDone(): bool {
        if ($this->idleTag === null) return false;
        fwrite($this->socket, "DONE\r\n");
        $exists = (bool)preg_match('/^\* \d+ EXISTS/mi', $this->idleBuffer);
        $this->idleBuffer = '';
        while (true) {
            $line = $this->readLine();
            if (preg_match('/^\* \d+ EXISTS/i', $line)) $exists = true;
            if (str_starts_with($line, $this->idleTag . ' ')) break;
        }
        $this->idleTag = null;
        return $exists;
    }

    /** Nachfragen ohne IDLE: true, wenn der Server neue Nachrichten meldet */
    public function noop(): bool {
        return (bool)preg_match('/^\* \d+ EXISTS/mi', $this->command('NOOP'));
    }

    // ==================== Interne Methoden ====================

    private function command(string $cmd): string {
        $tag = 'A' . (++$this->tagCounter);
        $line = $tag . ' ' . $cmd . "\r\n";
        fwrite($this->socket, $line);

        $response = '';
        while (true) {
            $buf = $this->readLine();
            $response .= $buf . "\n";
            // Literale Daten einlesen (z.B. {12345}\r\n)
            if (preg_match('/\{(\d+)\}\s*$/', trim($buf), $m)) {
                $literalLen = (int)$m[1];
                $data = '';
                while (strlen($data) < $literalLen) {
                    $chunk = fread($this->socket, $literalLen - strlen($data));
                    // Verbindung mitten im Literal weg: fread liefert dann '' statt false —
                    // ohne diese Prüfung liefe die Schleife endlos
                    if ($chunk === false || ($chunk === '' && feof($this->socket))) {
                        throw new \RuntimeException('IMAP-Verbindung unterbrochen');
                    }
                    $data .= $chunk;
                }
                $response .= $data;
                continue;
            }
            if (str_starts_with($buf, $tag . ' ')) break;
        }
        return $response;
    }

    private function readLine(): string {
        $line = fgets($this->socket, 65536);
        if ($line === false) {
            throw new \RuntimeException('IMAP-Verbindung unterbrochen');
        }
        return rtrim($line, "\r\n");
    }

    private function isOk(string $resp): bool {
        $lines = array_filter(explode("\n", $resp), function($l) { return trim($l) !== ''; });
        $last = trim(end($lines) ?: '');
        return (bool)preg_match('/^A\d+ OK/i', $last);
    }

    private function escapeString(string $s): string {
        return str_replace(['\\', '"'], ['\\\\', '\\"'], $s);
    }

    private function decodeUtf7(string $s): string {
        // IMAP Modified UTF-7 dekodieren
        $s = trim($s, '"');
        return preg_replace_callback('/&([^-]*)-/', function($m) {
            if ($m[1] === '') return '&';
            $decoded = base64_decode(str_replace(',', '/', $m[1]));
            return mb_convert_encoding($decoded, 'UTF-8', 'UTF-16BE');
        }, $s);
    }

    /**
     * ENVELOPE-Response parsen
     */
    private function parseEnvelopeResponse(string $resp): array {
        $results = [];
        // Jede FETCH-Response einzeln verarbeiten
        $lines = explode("\n", $resp);
        $current = '';

        foreach ($lines as $line) {
            if (preg_match('/^\* \d+ FETCH/', $line)) {
                if ($current) $this->parseSingleFetch($current, $results);
                $current = $line;
            } else {
                $current .= "\n" . $line;
            }
        }
        if ($current) $this->parseSingleFetch($current, $results);

        return $results;
    }

    private function parseSingleFetch(string $data, array &$results): void {
        // UID extrahieren
        if (!preg_match('/UID (\d+)/', $data, $m)) return;
        $uid = (int)$m[1];

        $entry = [
            'uid' => $uid,
            'seen' => str_contains($data, '\\Seen'),
            'flagged' => str_contains($data, '\\Flagged'),
            'answered' => str_contains($data, '\\Answered'),
            'subject' => '',
            'from' => '',
            'from_name' => '',
            'to' => '',
            'date' => '',
            'size' => 0,
            'has_attachments' => false,
        ];

        // Size
        if (preg_match('/RFC822\.SIZE (\d+)/', $data, $m)) {
            $entry['size'] = (int)$m[1];
        }

        // ENVELOPE parsen — vereinfacht über Regex
        if (preg_match('/ENVELOPE \((.+)\)/s', $data, $m)) {
            $env = $m[1];
            // Datum (erstes quoted string)
            if (preg_match('/"([^"]*)"/', $env, $dm)) {
                $entry['date'] = $dm[1];
            }
            // Subject (zweites quoted string oder literal)
            $parts = $this->extractQuotedStrings($env);
            if (isset($parts[1])) $entry['subject'] = $this->decodeMimeHeader($parts[1]);
            // From-Adresse aus dem ENVELOPE extrahieren
            if (preg_match('/\(\("?([^"(]*)"?\s+NIL\s+"([^"]*)"\s+"([^"]*)"\)\)/', $env, $fm)) {
                $entry['from_name'] = $this->decodeMimeHeader($fm[1]);
                $entry['from'] = $fm[2] . '@' . $fm[3];
            }
        }

        // Attachments (vereinfacht: BODYSTRUCTURE mit "attachment" oder mehrere parts)
        if (preg_match('/BODYSTRUCTURE \((.+)\)$/s', $data, $m)) {
            $entry['has_attachments'] = str_contains(strtolower($m[1]), '"attachment"')
                || str_contains(strtolower($m[1]), '"mixed"');
        }

        $results[$uid] = $entry;
    }

    private function extractQuotedStrings(string $s): array {
        $strings = [];
        $inQuote = false;
        $current = '';
        $escaped = false;
        for ($i = 0; $i < strlen($s); $i++) {
            $c = $s[$i];
            if ($escaped) { $current .= $c; $escaped = false; continue; }
            if ($c === '\\') { $escaped = true; continue; }
            if ($c === '"') {
                if ($inQuote) {
                    $strings[] = $current;
                    $current = '';
                    $inQuote = false;
                } else {
                    $inQuote = true;
                }
            } elseif ($inQuote) {
                $current .= $c;
            }
        }
        return $strings;
    }

    /**
     * Wandelt Text aus einem beliebigen Mail-Charset nach UTF-8.
     * mbstring kennt etliche gaengige Charsets nicht (z.B. windows-1250) und
     * wirft dann einen ValueError — daher Rueckfall auf iconv und zuletzt auf
     * Windows-1252, damit eine einzelne Mail nie die ganze Liste abschiesst.
     */
    private function toUtf8(string $text, string $charset): string {
        $charset = trim($charset, " \t\r\n\"'");
        if ($text === '') return '';
        if ($charset === '' || preg_match('/^(utf-?8|us-ascii|ascii)$/i', $charset)) {
            return mb_check_encoding($text, 'UTF-8') ? $text : mb_convert_encoding($text, 'UTF-8', 'Windows-1252');
        }
        try {
            $out = @mb_convert_encoding($text, 'UTF-8', $charset);
            if (is_string($out)) return $out;
        } catch (\Throwable $e) {
            // unbekanntes Charset fuer mbstring -> iconv versuchen
        }
        if (function_exists('iconv')) {
            $out = @iconv($charset, 'UTF-8//IGNORE', $text);
            if ($out !== false) return $out;
        }
        return mb_check_encoding($text, 'UTF-8') ? $text : mb_convert_encoding($text, 'UTF-8', 'Windows-1252');
    }

    private function decodeMimeHeader(string $s): string {
        // =?UTF-8?B?...?= oder =?UTF-8?Q?...?= dekodieren
        return preg_replace_callback('/=\?([^?]+)\?([BQ])\?([^?]+)\?=/i', function($m) {
            $charset = $m[1];
            $encoding = strtoupper($m[2]);
            $text = $m[3];
            if ($encoding === 'B') $decoded = base64_decode($text);
            else $decoded = quoted_printable_decode(str_replace('_', ' ', $text));
            return $this->toUtf8($decoded, $charset);
        }, $s);
    }

    private function extractBodyContent(string $resp): string {
        // BODY[] Inhalt aus der FETCH-Response extrahieren
        // Format: * N FETCH (... BODY[] {SIZE}\r\nCONTENT\r\n...)
        $pos = strpos($resp, "BODY[] {");
        if ($pos === false) $pos = strpos($resp, "BODY[] \"");
        if ($pos === false) return '';

        // Literal: {SIZE}
        $bracePos = strpos($resp, '{', $pos);
        if ($bracePos !== false) {
            $endBrace = strpos($resp, '}', $bracePos);
            $size = (int)substr($resp, $bracePos + 1, $endBrace - $bracePos - 1);
            $dataStart = $endBrace + 1;
            // Skip \r\n nach }
            while ($dataStart < strlen($resp) && ($resp[$dataStart] === "\r" || $resp[$dataStart] === "\n")) $dataStart++;
            return substr($resp, $dataStart, $size);
        }

        return '';
    }

    /**
     * Rohe Email-Nachricht (RFC 2822) parsen
     */
    private function parseRawMessage(string $raw): array {
        $result = ['body_text' => '', 'body_html' => '', 'attachments' => []];
        if (empty($raw)) return $result;

        // Header und Body trennen
        $parts = preg_split('/\r?\n\r?\n/', $raw, 2);
        $headerStr = $parts[0] ?? '';
        $bodyStr = $parts[1] ?? '';

        $headers = $this->parseHeaders($headerStr);
        $contentType = $headers['content-type'] ?? 'text/plain';

        // Multipart?
        if (preg_match('/boundary="?([^";]+)"?/i', $contentType, $m)) {
            $boundary = $m[1];
            $this->parseMultipart($bodyStr, $boundary, $result);
        } else {
            // Einfache Nachricht
            $body = $this->decodeBody($bodyStr, $headers['content-transfer-encoding'] ?? '7bit');
            $charset = 'UTF-8';
            if (preg_match('/charset="?([^";]+)"?/i', $contentType, $m)) $charset = $m[1];
            $body = $this->toUtf8($body, $charset);

            if (str_contains($contentType, 'text/html')) {
                $result['body_html'] = $body;
            } else {
                $result['body_text'] = $body;
            }
        }

        // To, CC aus Headers
        $result['to'] = $headers['to'] ?? '';
        $result['cc'] = $headers['cc'] ?? '';

        return $result;
    }

    private function parseHeaders(string $headerStr): array {
        $headers = [];
        $lines = preg_split('/\r?\n/', $headerStr);
        $currentKey = '';
        foreach ($lines as $line) {
            if (preg_match('/^(\S+):\s*(.*)$/', $line, $m)) {
                $currentKey = strtolower($m[1]);
                $headers[$currentKey] = $m[2];
            } elseif ($currentKey && preg_match('/^\s+(.*)$/', $line, $m)) {
                $headers[$currentKey] .= ' ' . $m[1];
            }
        }
        return $headers;
    }

    private function parseMultipart(string $body, string $boundary, array &$result): void {
        $parts = explode('--' . $boundary, $body);
        array_shift($parts); // Preamble

        foreach ($parts as $part) {
            $part = trim($part);
            if ($part === '--' || $part === '') continue; // Ende-Marker

            $sections = preg_split('/\r?\n\r?\n/', $part, 2);
            $partHeaderStr = $sections[0] ?? '';
            $partBody = $sections[1] ?? '';
            $partHeaders = $this->parseHeaders($partHeaderStr);
            $partContentType = $partHeaders['content-type'] ?? 'text/plain';
            $partEncoding = $partHeaders['content-transfer-encoding'] ?? '7bit';
            $disposition = $partHeaders['content-disposition'] ?? '';

            // Verschachteltes Multipart
            if (preg_match('/boundary="?([^";]+)"?/i', $partContentType, $m)) {
                $this->parseMultipart($partBody, $m[1], $result);
                continue;
            }

            $decoded = $this->decodeBody($partBody, $partEncoding);

            // Attachment?
            if (str_contains(strtolower($disposition), 'attachment') || str_contains(strtolower($disposition), 'inline')) {
                $filename = 'attachment';
                if (preg_match('/filename="?([^";]+)"?/i', $disposition . $partContentType, $m)) {
                    $filename = $this->decodeMimeHeader(trim($m[1]));
                }
                $result['attachments'][] = [
                    'filename' => $filename,
                    'content_type' => preg_replace('/;.*/', '', $partContentType),
                    'size' => strlen($decoded),
                    'content_base64' => base64_encode($decoded),
                    // inline = im HTML eingebettet (Signaturbilder, Logos) — die
                    // Belegsuche ueberspringt solche Teile
                    'inline' => str_contains(strtolower($disposition), 'inline'),
                    // Content-ID: so verweist das HTML auf das Bild (src="cid:…")
                    'content_id' => trim($partHeaders['content-id'] ?? '', " <>"),
                ];
                continue;
            }

            // Text-Content
            $charset = 'UTF-8';
            if (preg_match('/charset="?([^";]+)"?/i', $partContentType, $m)) $charset = $m[1];
            $text = $this->toUtf8($decoded, $charset);

            if (str_contains($partContentType, 'text/html')) {
                $result['body_html'] = $text;
            } elseif (str_contains($partContentType, 'text/plain')) {
                $result['body_text'] = $text;
            }
        }
    }

    private function decodeBody(string $body, string $encoding): string {
        $encoding = strtolower(trim($encoding));
        return match($encoding) {
            'base64' => base64_decode($body),
            'quoted-printable' => quoted_printable_decode($body),
            default => $body,
        };
    }
}
