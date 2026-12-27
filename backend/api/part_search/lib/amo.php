<?php
// backend/api/part_search/lib/amo.php
//
// Client für die Signierschnittstelle von Mozilla (addons.mozilla.org, API v5).
// Wird NUR von backend/cli/part-search-extension-sign.php geladen, nie von einem
// API-Einstiegspunkt: api.call.php macht jede geladene Funktion per „action“
// aufrufbar, und hier liegen Netzwerkzugriffe und Zugangsdaten.
//
// Ablauf (unlisted = Selbstverteilung): Datei hochladen, Prüfung abwarten,
// Version anlegen (legt das Add-on bei der ersten Signatur mit an), Freigabe
// abwarten, signierte Datei laden. Die Zugangsdaten gehen nur an den Host der
// Basisadresse und tauchen in keiner Meldung auf.

/** Fehler der Schnittstelle, mit Art (kind) und HTTP-Status für die Entscheidung des Aufrufers */
class PartSearchAmoError extends RuntimeException {
    /** @param string $kind auth, forbidden, duplicate_id, version_exists, throttled, server, network, validation, other */
    public function __construct(string $message, public string $kind = 'other', public int $status = 0) {
        parent::__construct($message);
    }
}

class PartSearchAmo {
    private string $base;
    /** Pause zwischen Abfragen und vor Wiederholungen in Sekunden; für Tests über OSERP_AMO_PAUSE kürzbar */
    private float $pause;

    public function __construct(private string $issuer, private string $secret, ?string $base = null) {
        $base = $base ?? (getenv('OSERP_AMO_URL') ?: 'https://addons.mozilla.org/api/v5/');
        // Das Token geht bei jeder Anfrage mit: unverschlüsselt nur zum eigenen Rechner (Tests), nie über das Netz
        $p = parse_url($base);
        $local = in_array(strtolower($p['host'] ?? ''), ['127.0.0.1', 'localhost', '[::1]'], true);
        if (($p['scheme'] ?? '') !== 'https' && !(($p['scheme'] ?? '') === 'http' && $local)) {
            throw new PartSearchAmoError('Die Adresse der Schnittstelle (OSERP_AMO_URL) muss mit https:// beginnen; http:// ist nur für den eigenen Rechner (127.0.0.1) erlaubt.', 'other');
        }
        $this->base = rtrim($base, '/').'/';
        $p = getenv('OSERP_AMO_PAUSE');
        $this->pause = $p !== false && is_numeric($p) ? max(0.0, (float)$p) : 3.0;
    }

    /** Pause (auch für den Aufrufer, damit Wartezeiten überall gleich verkürzbar sind) */
    public function pause(): float {
        return $this->pause;
    }

    /** Schlafen in Sekunden, auch Bruchteile */
    private function sleep(float $seconds): void {
        if ($seconds > 0) usleep((int)round($seconds * 1_000_000));
    }

    // ── Anmeldung ──

    private static function b64(string $raw): string {
        return rtrim(strtr(base64_encode($raw), '+/', '-_'), '=');
    }

    /** JWT HS256, je Anfrage neu: iss, jti zufällig, iat, exp = iat + 60 */
    private function token(): string {
        $now = time();
        $head = self::b64(json_encode(['alg' => 'HS256', 'typ' => 'JWT']));
        $body = self::b64(json_encode(['iss' => $this->issuer, 'jti' => bin2hex(random_bytes(16)), 'iat' => $now, 'exp' => $now + 60]));
        return $head.'.'.$body.'.'.self::b64(hash_hmac('sha256', $head.'.'.$body, $this->secret, true));
    }

    /** Nimmt Zugangsdaten und Token aus einem Text, den wir ausgeben wollen, und kürzt ihn */
    public function scrub(string $text, int $max = 700): string {
        foreach ([$this->secret, $this->issuer] as $secret) {
            if ($secret !== '') $text = str_replace($secret, '***', $text);
        }
        $text = preg_replace('/eyJ[A-Za-z0-9_-]{10,}\.[A-Za-z0-9_-]{10,}\.[A-Za-z0-9_-]*/', '***', $text);
        $text = trim(preg_replace('/\s+/', ' ', $text));
        return mb_strlen($text) > $max ? mb_substr($text, 0, $max).' …' : $text;
    }

    private function origin(string $url): string {
        $p = parse_url($url);
        return strtolower(($p['scheme'] ?? '').'://'.($p['host'] ?? '').(isset($p['port']) ? ':'.$p['port'] : ''));
    }

    // ── Anfragen ──

    /**
     * Eine Anfrage an die Schnittstelle, mit Wiederholungen bei Netzfehlern, 5xx und 429
     *
     * @param string|null $body JSON-Text oder fertiger multipart-Körper
     * @return array{0: int, 1: array<string, mixed>|null, 2: string} Status, JSON (falls lesbar), roher Text
     */
    private function request(string $method, string $url, ?string $body = null, ?string $contentType = null): array {
        if (!str_starts_with($url, 'http')) $url = $this->base.ltrim($url, '/');
        if ($this->origin($url) !== $this->origin($this->base)) {
            throw new PartSearchAmoError('Die Adresse liegt nicht auf dem Host der Schnittstelle; die Zugangsdaten werden nicht dorthin gesendet.', 'other');
        }
        $tries = 0;
        $throttled = 0;
        while (true) {
            $tries++;
            [$status, $headers, $raw, $error] = $this->curl($method, $url, $body, $contentType, true);
            if ($status === 429 && $throttled < 3) {
                // Mozilla nennt die Wartezeit im Kopf Retry-After; nicht länger als zwei Minuten am Stück
                $wait = (float)($headers['retry-after'] ?? 0);
                if ($wait <= 0 && preg_match('/available in (\d+) seconds/i', $raw, $m)) $wait = (float)$m[1];
                if ($wait > 120) {
                    throw new PartSearchAmoError('Mozilla bremst die Anfragen (429) und verlangt eine Pause von '.(int)$wait." Sekunden. Bitte später erneut aufrufen.", 'throttled', 429);
                }
                $throttled++;
                $this->sleep(max($wait, 0.0) ?: $this->pause);
                continue;
            }
            if (($status === 0 || $status >= 500) && $tries < 4) {
                $this->sleep($this->pause * $tries);
                continue;
            }
            if ($status === 0) {
                throw new PartSearchAmoError('Keine Verbindung zu Mozilla: '.$this->scrub($error), 'network');
            }
            $json = json_decode($raw, true);
            return [$status, is_array($json) ? $json : null, $raw];
        }
    }

    /**
     * Eine einzelne HTTP-Anfrage; die Antwort ist auf 20 MB begrenzt (die Erweiterung ist wenige Kilobyte groß)
     *
     * @return array{0: int, 1: array<string, string>, 2: string, 3: string} Status (0 bei Netzfehler), Köpfe (klein), Text, Fehlertext
     */
    private function curl(string $method, string $url, ?string $body, ?string $contentType, bool $auth): array {
        $headers = [];
        $buffer = '';
        $tooBig = false;
        $ch = curl_init($url);
        $send = ['Accept: application/json', 'User-Agent: oserp-part-search-sign'];
        if ($auth) $send[] = 'Authorization: JWT '.$this->token();
        if ($body !== null) $send[] = 'Content-Type: '.($contentType ?? 'application/json');
        curl_setopt_array($ch, [
            CURLOPT_CUSTOMREQUEST => $method,
            CURLOPT_WRITEFUNCTION => function ($ch, $chunk) use (&$buffer, &$tooBig) {
                if (strlen($buffer) + strlen($chunk) > 20_000_000) { $tooBig = true; return 0; }
                $buffer .= $chunk;
                return strlen($chunk);
            },
            CURLOPT_FOLLOWLOCATION => false,
            CURLOPT_CONNECTTIMEOUT => 15,
            CURLOPT_TIMEOUT => 120,
            CURLOPT_HTTPHEADER => $send,
            CURLOPT_HEADERFUNCTION => function ($ch, $line) use (&$headers) {
                if (str_contains($line, ':')) {
                    [$k, $v] = explode(':', $line, 2);
                    $headers[strtolower(trim($k))] = trim($v);
                }
                return strlen($line);
            },
        ]);
        if ($body !== null) curl_setopt($ch, CURLOPT_POSTFIELDS, $body);
        $ok = curl_exec($ch);
        $status = (int)curl_getinfo($ch, CURLINFO_RESPONSE_CODE);
        $error = curl_error($ch);
        curl_close($ch);
        if ($tooBig) throw new PartSearchAmoError('Die Antwort von Mozilla ist größer als 20 MB; abgebrochen.', 'other');
        return [$ok === false ? 0 : $status, $headers, $ok === false ? '' : $buffer, $error];
    }

    /** Macht aus einer Fehlerantwort eine verständliche Meldung auf Deutsch */
    private function fail(string $what, int $status, ?array $json, string $raw): PartSearchAmoError {
        $detail = $this->scrub($json !== null ? json_encode($json, JSON_UNESCAPED_UNICODE | JSON_UNESCAPED_SLASHES) : $raw);
        if ($status === 401) {
            return new PartSearchAmoError("$what: Mozilla lehnt die Anmeldung ab (401). Entweder stimmen JWT issuer und JWT secret nicht — beide stehen auf https://addons.mozilla.org/developers/addon/api/key/ — oder die Uhr dieses Servers geht falsch (das Token gilt nur kurz). Antwort von Mozilla: $detail", 'auth', 401);
        }
        if ($status === 403) {
            return new PartSearchAmoError("$what: Mozilla verweigert den Zugriff (403). Meist hat das Mozilla-Konto die Vereinbarung für Entwickler noch nicht bestätigt (einmal https://addons.mozilla.org/developers/ im Browser öffnen und zustimmen), oder der Schlüssel gehört zu einem anderen Konto. Antwort von Mozilla: $detail", 'forbidden', 403);
        }
        if ($status === 409 && stripos($detail, 'duplicate add-on id') !== false) {
            return new PartSearchAmoError("$what: Die Kennung dieser Installation gehört bei Mozilla bereits einem anderen Mozilla-Konto (Duplicate add-on ID). Kennungen sind weltweit eindeutig; mit dem Konto signieren, das sie zuerst angelegt hat. Antwort von Mozilla: $detail", 'duplicate_id', 409);
        }
        if ($status === 409 && (stripos($detail, 'already exists') !== false || stripos($detail, 'uploaded before') !== false)) {
            return new PartSearchAmoError("$what: Diese Version gibt es bei Mozilla schon. $detail", 'version_exists', 409);
        }
        if ($status === 429) {
            return new PartSearchAmoError("$what: Mozilla bremst die Anfragen (429); mehrere Wiederholungen halfen nicht. Bitte später erneut aufrufen. $detail", 'throttled', 429);
        }
        if ($status >= 500) {
            return new PartSearchAmoError("$what: Mozilla hat einen Fehler gemeldet ($status), auch nach Wiederholungen. Bitte später erneut aufrufen. $detail", 'server', $status);
        }
        return new PartSearchAmoError("$what: Mozilla antwortet mit $status. $detail", 'other', $status);
    }

    // ── Schritte ──

    /** Datei hochladen; liefert die Kennung des Uploads */
    public function upload(string $content, string $name, string $channel = 'unlisted'): string {
        $boundary = '----oserp'.bin2hex(random_bytes(12));
        $body = "--$boundary\r\nContent-Disposition: form-data; name=\"channel\"\r\n\r\n$channel\r\n"
            ."--$boundary\r\nContent-Disposition: form-data; name=\"upload\"; filename=\"$name\"\r\nContent-Type: application/zip\r\n\r\n$content\r\n--$boundary--\r\n";
        [$status, $json, $raw] = $this->request('POST', 'addons/upload/', $body, 'multipart/form-data; boundary='.$boundary);
        if ($status < 200 || $status >= 300 || empty($json['uuid']) || !is_string($json['uuid'])) throw $this->fail('Hochladen', $status, $json, $raw);
        return $json['uuid'];
    }

    /**
     * Wartet, bis Mozilla den Upload geprüft hat
     *
     * @return array<string, mixed> Antwort mit validation
     */
    public function waitUpload(string $uuid, int $timeout = 300): array {
        $until = microtime(true) + $timeout;
        while (true) {
            [$status, $json, $raw] = $this->request('GET', 'addons/upload/'.rawurlencode($uuid).'/');
            if ($status !== 200 || $json === null) throw $this->fail('Prüfung des Uploads', $status, $json, $raw);
            if (!empty($json['processed'])) {
                if (empty($json['valid'])) {
                    throw new PartSearchAmoError("Mozilla hat die Erweiterung bei der Prüfung abgelehnt:\n".$this->describeValidation($json['validation'] ?? null), 'validation');
                }
                return $json;
            }
            if (microtime(true) >= $until) throw new PartSearchAmoError("Mozilla hat die Prüfung nach $timeout Sekunden nicht abgeschlossen. Bitte später erneut aufrufen.", 'server');
            $this->sleep($this->pause);
        }
    }

    /** Meldungen der Prüfung lesbar, ohne Zugangsdaten und begrenzt */
    public function describeValidation($validation): string {
        $lines = [];
        foreach (($validation['messages'] ?? []) as $m) {
            if (!is_array($m)) continue;
            $type = (string)($m['type'] ?? '');
            if (!in_array($type, ['error', 'warning', ''], true)) continue;
            $text = (string)($m['message'] ?? $m['id'] ?? '');
            $desc = $m['description'] ?? '';
            if (is_array($desc)) $desc = implode(' ', array_map('strval', $desc));
            $lines[] = '  - '.($type !== '' ? strtoupper($type).': ' : '').$this->scrub($text.($desc !== '' ? ' — '.$desc : ''), 400);
            if (count($lines) >= 12) { $lines[] = '  … weitere Meldungen ausgelassen'; break; }
        }
        return $lines ? implode("\n", $lines) : '  '.$this->scrub(json_encode($validation, JSON_UNESCAPED_UNICODE) ?: '(keine Angaben)');
    }

    /**
     * Version aus dem Upload anlegen; legt das Add-on bei der ersten Signatur mit an
     *
     * @return array{id: string, edit_url: string} Kennung der Version und Adresse bei Mozilla
     */
    public function putVersion(string $guid, string $uuid, string $versionNumber): array {
        [$status, $json, $raw] = $this->request('PUT', 'addons/addon/'.$guid.'/', json_encode(['version' => ['upload' => $uuid]]));
        if ($status < 200 || $status >= 300 || $json === null) throw $this->fail('Version anlegen', $status, $json, $raw);
        $v = $json['version'] ?? $json['latest_unlisted_version'] ?? null;
        $v = is_array($v) ? $v : [];
        // Ohne Kennung in der Antwort geht Mozilla auch mit der Versionsnummer („v1.2.3“)
        return ['id' => isset($v['id']) ? (string)$v['id'] : 'v'.$versionNumber, 'edit_url' => (string)($v['edit_url'] ?? '')];
    }

    /** Alle Versionsnummern des Add-ons einschließlich nicht gelisteter; leer, wenn es das Add-on noch nicht gibt */
    public function versions(string $guid): array {
        $out = [];
        $url = 'addons/addon/'.$guid.'/versions/?filter=all_with_unlisted&page_size=50';
        for ($page = 0; $url && $page < 40; $page++) {
            [$status, $json, $raw] = $this->request('GET', $url);
            if ($status === 404) return [];
            if ($status !== 200 || $json === null) throw $this->fail('Versionsliste', $status, $json, $raw);
            foreach (($json['results'] ?? []) as $r) {
                if (isset($r['version'])) $out[] = (string)$r['version'];
            }
            $url = is_string($json['next'] ?? null) && $json['next'] !== '' ? $json['next'] : null;
        }
        return $out;
    }

    /**
     * Version abfragen
     *
     * @return array<string, mixed>|null null, wenn es sie nicht gibt
     */
    public function version(string $guid, string $versionId): ?array {
        [$status, $json, $raw] = $this->request('GET', 'addons/addon/'.$guid.'/versions/'.rawurlencode($versionId).'/');
        if ($status === 404) return null;
        if ($status !== 200 || $json === null) throw $this->fail('Abfrage der Version', $status, $json, $raw);
        return $json;
    }

    /**
     * Wartet auf die Freigabe (file.status == public)
     *
     * @return array<string, mixed>|null Version mit file.url; null, wenn die Frist abläuft
     */
    public function waitPublic(string $guid, string $versionId, int $timeout): ?array {
        $until = microtime(true) + $timeout;
        while (true) {
            $v = $this->version($guid, $versionId);
            if ($v === null) throw new PartSearchAmoError('Mozilla kennt die Version nicht mehr (gelöscht?). Zustand verwerfen und neu signieren.', 'other', 404);
            if (!empty($v['is_disabled'])) throw new PartSearchAmoError('Mozilla hat die Version abgelehnt oder deaktiviert. Auf der Seite des Add-ons bei Mozilla steht der Grund.', 'validation');
            if (($v['file']['status'] ?? '') === 'public' && !empty($v['file']['url'])) return $v;
            if (microtime(true) >= $until) return null;
            $this->sleep($this->pause);
        }
    }

    /** Adresse einer Weiterleitung nach RFC 3986 auflösen: absolut, „//host/pfad“, „/pfad“, „pfad“, „?query“ */
    public static function resolveUrl(string $base, string $location): string {
        $location = trim(explode('#', $location, 2)[0]);
        $b = parse_url($base) ?: [];
        $scheme = $b['scheme'] ?? 'https';
        $authority = ($b['host'] ?? '').(isset($b['port']) ? ':'.$b['port'] : '');
        if (preg_match('~^[a-z][a-z0-9+.-]*://~i', $location)) return $location;
        if (str_starts_with($location, '//')) return $scheme.':'.$location;
        if (str_starts_with($location, '?')) return $scheme.'://'.$authority.($b['path'] ?? '/').$location;
        if (!str_starts_with($location, '/')) {
            $dir = substr($b['path'] ?? '/', 0, (int)strrpos($b['path'] ?? '/', '/') + 1);
            $location = $dir.$location;
        }
        // Punktsegmente entfernen; Pfad und Abfrage getrennt halten
        [$path, $query] = array_pad(explode('?', $location, 2), 2, null);
        $parts = [];
        foreach (explode('/', $path) as $seg) {
            if ($seg === '..') array_pop($parts);
            elseif ($seg !== '.') $parts[] = $seg;
        }
        $path = '/'.ltrim(implode('/', $parts), '/');
        return $scheme.'://'.$authority.$path.($query !== null ? '?'.$query : '');
    }

    /**
     * Signierte Datei laden: mit Authorization-Kopf, solange der Host der Schnittstelle antwortet;
     * Weiterleitungen werden verfolgt, aber nie mit Zugangsdaten an einen fremden Host
     */
    public function download(string $url): string {
        $apiOrigin = $this->origin($this->base);
        for ($hop = 0; $hop < 5; $hop++) {
            $same = $this->origin($url) === $apiOrigin;
            if (!$same && !str_starts_with($url, 'https://') && !str_starts_with($this->base, 'http://')) {
                throw new PartSearchAmoError('Die signierte Datei liegt auf einer ungesicherten Adresse; abgebrochen.', 'other');
            }
            $tries = 0;
            do {
                $tries++;
                [$status, $headers, $raw, $error] = $this->curl('GET', $url, null, null, $same);
                $retry = ($status === 0 || $status >= 500) && $tries < 4;
                if ($retry) $this->sleep($this->pause * $tries);
            } while ($retry);
            if ($status >= 300 && $status < 400 && !empty($headers['location'])) {
                // Ob der neue Host der der Schnittstelle ist, entscheidet der nächste Durchlauf über origin()
                $url = self::resolveUrl($url, $headers['location']);
                continue;
            }
            if ($status !== 200) throw $this->fail('Laden der signierten Datei', $status, null, $status === 0 ? $error : $raw);
            return $raw;
        }
        throw new PartSearchAmoError('Zu viele Weiterleitungen beim Laden der signierten Datei.', 'other');
    }
}

/**
 * Liest die Dateinamen und Inhalte eines ZIP, ohne die PHP-Erweiterung zip
 *
 * Eigener kleiner Leser über das Verzeichnis am Ende der Datei (Methode 0 und 8). Er dient nur
 * dazu, die von Mozilla gelieferte Datei zu prüfen, bevor sie übernommen wird.
 *
 * @return array<string, string>|null Pfad => Inhalt; null, wenn es kein lesbares ZIP ist
 */
function partSearchZipRead(string $zip): ?array {
    $end = strrpos($zip, "PK\x05\x06");
    if ($end === false || strlen($zip) < $end + 22) return null;
    $e = unpack('vdisk/vcdisk/ventries/vtotal/Vsize/Voffset', substr($zip, $end + 4, 18));
    if ($e['entries'] > 2000 || $e['offset'] + $e['size'] > strlen($zip)) return null;
    $out = [];
    $pos = $e['offset'];
    for ($i = 0; $i < $e['entries']; $i++) {
        if (substr($zip, $pos, 4) !== "PK\x01\x02") return null;
        $c = unpack('vmade/vneed/vflags/vmethod/vtime/vdate/Vcrc/Vcsize/Vsize/vnlen/velen/vclen/vdisk/vint/Vext/Voff', substr($zip, $pos + 4, 42));
        $name = substr($zip, $pos + 46, $c['nlen']);
        $pos += 46 + $c['nlen'] + $c['elen'] + $c['clen'];
        if (substr($zip, $c['off'], 4) !== "PK\x03\x04") return null;
        $l = unpack('vnlen/velen', substr($zip, $c['off'] + 26, 4));
        $data = substr($zip, $c['off'] + 30 + $l['nlen'] + $l['elen'], $c['csize']);
        if ($c['size'] > 20_000_000) return null;
        // Höchstlänge = angegebene Größe (0 hieße „unbegrenzt“, deshalb leere Dateien gar nicht erst entpacken)
        if ($c['method'] === 8) $data = $c['size'] === 0 ? '' : @gzinflate($data, $c['size']);
        elseif ($c['method'] !== 0) return null;
        if (!is_string($data) || strlen($data) !== $c['size']) return null;
        $out[$name] = $data;
    }
    return $out;
}
