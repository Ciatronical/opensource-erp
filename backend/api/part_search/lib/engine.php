<?php
// backend/api/part_search/lib/engine.php
//
// Online-Teilesuche: Abruf-Kern. Jede Quelle (Lieferant, eBay, weiterer Shop)
// ist ein Generator, der HTTP-Anfragen oder Prozesse „bestellt“ und die Antwort
// zurückbekommt. partSearchRunAll() bedient alle Generatoren gleichzeitig
// (curl_multi) — die Suche dauert so lange wie der langsamste Lieferant, nicht
// so lange wie alle zusammen.
//
// Was abgerufen wird, steht als Rezept (JSON) an der Quelle, nicht im Code.
// Aufbau des Rezepts: dev/teilesuche.md

const PART_SEARCH_USER_AGENT = 'Mozilla/5.0 (X11; Linux x86_64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/149.0.0.0 Safari/537.36';
const PART_SEARCH_MAX_REDIRECTS = 8;
const PART_SEARCH_MAX_BODY      = 6 * 1024 * 1024;
// Kopfzeilen, die eine Weiterleitung an einen anderen Host oder Port mitnimmt (alles andere fällt weg)
const PART_SEARCH_FOREIGN_HEADERS = ['accept', 'accept-language'];

/** Fehler eines einzelnen Abrufs; status landet in part_search_sources_lxcars.last_status */
class PartSearchError extends RuntimeException {
    public string $status;
    public int $http;
    public function __construct(string $status, string $message, int $http = 0) {
        parent::__construct($message);
        $this->status = $status;
        $this->http = $http;
    }
}

// ── Vorlagen ──

/**
 * Ersetzt {{name|filter|…}} durch Werte
 *
 * Filter: url, json (Inhalt einer JSON-Zeichenkette), b64, compact (nur
 * Buchstaben und Ziffern, gross), lower. Unbekannte Namen sind ein Fehler,
 * sonst ginge ein leerer Schlüssel unbemerkt an das Portal.
 *
 * @param string $template Vorlage
 * @param array $vars Name => Wert
 * @return string
 */
function partSearchRender(string $template, array $vars): string {
    return preg_replace_callback('/\{\{\s*([a-zA-Z0-9_]+)((?:\|[a-z0-9]+)*)\s*\}\}/', function ($m) use ($vars) {
        if (!array_key_exists($m[1], $vars)) {
            throw new PartSearchError('recipe_error', "Im Abruf fehlt der Wert „{$m[1]}“.");
        }
        $value = (string)$vars[$m[1]];
        foreach (array_filter(explode('|', $m[2])) as $filter) {
            $value = match ($filter) {
                'url'     => rawurlencode($value),
                'json'    => substr(json_encode($value, JSON_UNESCAPED_UNICODE | JSON_UNESCAPED_SLASHES), 1, -1),
                'b64'     => base64_encode($value),
                'compact' => partSearchNormalize($value),
                'lower'   => mb_strtolower($value),
                default   => throw new PartSearchError('recipe_error', "Unbekannter Filter „{$filter}“ im Abruf."),
            };
        }
        return $value;
    }, $template);
}

/** Teilenummer ohne Trennzeichen, gross — so vergleichen sich Schreibweisen */
function partSearchNormalize(string $number): string {
    return mb_strtoupper(preg_replace('/[^\p{L}\p{N}]+/u', '', $number));
}

// ── Adressen ──

/**
 * Prüft eine Adresse und liefert die festgelegte IP für den Abruf
 *
 * Die Adressen stammen aus Einstellungen und Weiterleitungen fremder Server.
 * Ziele im eigenen Netz (Kameras, Schaltaktoren, Datenbank) sind gesperrt;
 * die geprüfte IP wird an curl durchgereicht, damit der Name zwischen
 * Prüfung und Abruf nicht auf eine andere Adresse umgebogen werden kann.
 *
 * @param string $url Adresse
 * @return array host, port, ip
 */
function partSearchResolve(string $url): array {
    $parts  = parse_url($url);
    $scheme = strtolower($parts['scheme'] ?? '');
    $host   = $parts['host'] ?? '';
    if (!in_array($scheme, ['http', 'https'], true) || $host === '') {
        throw new PartSearchError('recipe_error', 'Ungültige Adresse: '.mb_substr($url, 0, 120));
    }
    static $cache = [];
    $cache[$host] ??= filter_var($host, FILTER_VALIDATE_IP) ? [$host] : (gethostbynamel($host) ?: []);
    if (!$cache[$host]) throw new PartSearchError('unreachable', "Der Server {$host} ist nicht zu finden.");
    $ip = $cache[$host][0];
    // Testaufbau mit nachgebauten Portalen: nur der eigene Rechner, nie das übrige Netz —
    // dort hängen Geräte, die schon auf einen Aufruf hin schalten
    $loopback = PHP_SAPI !== 'fpm-fcgi' && getenv('OSERP_PART_SEARCH_ALLOW_LOOPBACK') === '1' && str_starts_with($ip, '127.');
    if (!$loopback && !filter_var($ip, FILTER_VALIDATE_IP, FILTER_FLAG_NO_PRIV_RANGE | FILTER_FLAG_NO_RES_RANGE)) {
        throw new PartSearchError('recipe_error', "Die Adresse {$host} liegt im eigenen Netz und wird nicht abgerufen.");
    }
    return ['host' => $host, 'port' => $parts['port'] ?? ($scheme === 'https' ? 443 : 80), 'ip' => $ip];
}

/** Setzt einen Location-Kopf gegen die aktuelle Adresse um */
function partSearchAbsoluteUrl(string $base, string $location): string {
    if ($location === '' || preg_match('~^https?://~i', $location)) return $location ?: $base;
    $b = parse_url($base);
    $origin = ($b['scheme'] ?? 'https').'://'.($b['host'] ?? '').(isset($b['port']) ? ':'.$b['port'] : '');
    if (str_starts_with($location, '//')) return ($b['scheme'] ?? 'https').':'.$location;
    if ($location[0] === '/') return $origin.$location;
    if ($location[0] === '?') return $origin.($b['path'] ?? '/').$location;
    if ($location[0] === '#') return $base;
    return $origin.rtrim(preg_replace('~[^/]*$~', '', $b['path'] ?? '/'), '/').'/'.$location;
}

// ── Gleichzeitiger Ablauf ──

/**
 * Bedient alle Quellen gleichzeitig
 *
 * Ein Generator liefert je Schritt entweder eine HTTP-Anfrage
 * (['url', 'method', 'headers', 'body']) oder einen Prozess (['process' => [...]],
 * siehe partSearchBrowserProcess) und erhält die Antwort als Array zurück.
 * Mit ['forget_cookies' => true] verwirft er die Cookies seiner Sitzung.
 * Sein Rückgabewert ist das Ergebnis der Quelle.
 *
 * @param array $jobs Schlüssel => ['run' => Generator, 'timeout' => Sekunden, 'cookies' => string[]]
 * @param callable $onDone function($key, ?array $result, ?PartSearchError $error, array $cookies, int $ms)
 * @param callable|null $cancelled liefert true, wenn abgebrochen werden soll
 */
function partSearchRunAll(array $jobs, callable $onDone, ?callable $cancelled = null): void {
    $multi = curl_multi_init();
    $state = [];
    foreach ($jobs as $key => $job) {
        // Ein Handle je Quelle: es behält Cookies und Verbindung über alle Schritte
        $handle = curl_init();
        curl_setopt($handle, CURLOPT_COOKIEFILE, '');
        foreach ($job['cookies'] ?? [] as $cookie) curl_setopt($handle, CURLOPT_COOKIELIST, $cookie);
        $state[$key] = ['run' => $job['run'], 'handle' => $handle, 'start' => microtime(true),
                        'end' => microtime(true) + ($job['timeout'] ?? 20), 'request' => null, 'redirects' => 0, 'process' => null];
    }

    $finish = function ($key, ?array $result, ?PartSearchError $error) use (&$state, $multi, $onDone) {
        $s = $state[$key];
        unset($state[$key]);
        if ($s['request']) curl_multi_remove_handle($multi, $s['handle']);
        if ($s['process']) PartSearchProcess::close($s['process'], true);
        $cookies = curl_getinfo($s['handle'], CURLINFO_COOKIELIST) ?: [];
        curl_close($s['handle']);
        $onDone($key, $result, $error, $cookies, (int)round((microtime(true) - $s['start']) * 1000));
    };

    // Nimmt den nächsten Wunsch des Generators entgegen und startet ihn
    $advance = function ($key, ?callable $step) use (&$state, $multi, $finish) {
        $s = &$state[$key];
        try {
            if ($step) $step($s['run']);
            // Neue Anmeldung von vorn: die Cookies der abgelaufenen Sitzung zählen nicht mehr
            while ($s['run']->valid() && !empty($s['run']->current()['forget_cookies'])) {
                curl_setopt($s['handle'], CURLOPT_COOKIELIST, 'ALL');
                $s['run']->send(true);
            }
            if (!$s['run']->valid()) {
                unset($s);
                $finish($key, $state[$key]['run']->getReturn(), null);
                return;
            }
            $wish = $s['run']->current();
            if (isset($wish['process'])) {
                $s['process'] = PartSearchProcess::open($wish['process']);
            } else {
                $s['redirects'] = 0;
                partSearchSend($multi, $s, $wish);
            }
        } catch (PartSearchError $e) {
            unset($s);
            $finish($key, null, $e);
        } catch (Throwable $e) {
            unset($s);
            writeLog('Teilesuche: '.$e->getMessage().' in '.basename($e->getFile()).':'.$e->getLine(), true, DLOG_ERR);
            $finish($key, null, new PartSearchError('internal_error', 'Interner Fehler beim Abruf.'));
        }
    };

    foreach (array_keys($state) as $key) $advance($key, null);

    while ($state) {
        if ($cancelled && $cancelled()) {
            foreach (array_keys($state) as $key) $finish($key, null, new PartSearchError('cancelled', 'Abgebrochen.'));
            break;
        }
        curl_multi_exec($multi, $running);

        while ($info = curl_multi_info_read($multi)) {
            foreach ($state as $key => $s) {
                if ($s['handle'] !== $info['handle'] || !$s['request']) continue;
                curl_multi_remove_handle($multi, $s['handle']);
                $request = $s['request'];
                $state[$key]['request'] = null;
                if ($info['result'] !== CURLE_OK) {
                    $host = parse_url($request['url'], PHP_URL_HOST);
                    $advance($key, fn($run) => $run->throw(new PartSearchError('unreachable',
                        "{$host}: ".(curl_strerror($info['result']) ?: 'keine Antwort'))));
                    break;
                }
                $response = partSearchReceive($state[$key], $request);
                // Weiterleitungen selbst verfolgen: jedes Ziel wird geprüft
                $location = $response['headers']['location'] ?? '';
                // Die Anfrage an die KI (no_redirect) folgt gar keiner Weiterleitung: ihr Schlüssel geht nur an die eine Adresse
                if ($response['status'] >= 300 && $response['status'] < 400 && $location !== '' && empty($request['no_redirect'])
                    && $state[$key]['redirects'] < PART_SEARCH_MAX_REDIRECTS) {
                    $state[$key]['redirects']++;
                    $next = ['url' => partSearchAbsoluteUrl($request['url'], $location), 'headers' => $request['headers'] ?? []];
                    if (in_array($response['status'], [307, 308], true)) {
                        $next += ['method' => $request['method'] ?? 'GET', 'body' => $request['body'] ?? null];
                    } else {
                        unset($next['headers']['content-type']);
                    }
                    // An einen anderen Ursprung (Schema, Host oder Port) gehen weder Körper noch Zugangsangaben: nur die Kopfzeilen der Erlaubnisliste
                    // bleiben (alles andere kann ein Schlüssel sein, gleich wie die Zeile heißt), und die Anfrage wird zum einfachen Abruf
                    if (partSearchOrigin($next['url']) !== partSearchOrigin($request['url'])) {
                        $next['headers'] = array_filter($next['headers'], fn($name) => in_array(strtolower((string)$name), PART_SEARCH_FOREIGN_HEADERS, true), ARRAY_FILTER_USE_KEY);
                        unset($next['method'], $next['body']);
                    }
                    try {
                        partSearchSend($multi, $state[$key], $next);
                    } catch (PartSearchError $e) {
                        $advance($key, fn($run) => $run->throw($e));
                    }
                    break;
                }
                $advance($key, fn($run) => $run->send($response));
                break;
            }
        }

        foreach ($state as $key => $s) {
            if ($s['process']) {
                $done = PartSearchProcess::poll($state[$key]['process']);
                if ($done !== null) {
                    $state[$key]['process'] = null;
                    $advance($key, fn($run) => $run->send($done));
                    continue;
                }
            }
            if (isset($state[$key]) && microtime(true) > $s['end']) {
                $finish($key, null, new PartSearchError('timeout', 'Zeitüberschreitung — keine Antwort in der vorgesehenen Zeit.'));
            }
        }
        if ($state && curl_multi_select($multi, 0.1) === -1) usleep(50000);
    }
    curl_multi_close($multi);
}

/** Schema, Host und Port einer Adresse (klein geschrieben, Standardport ergänzt): Zugangsdaten gelten nur für genau diesen Ursprung */
function partSearchOrigin(string $url): string {
    $parts = parse_url($url) ?: [];
    $scheme = strtolower($parts['scheme'] ?? 'http');
    return $scheme.'://'.strtolower($parts['host'] ?? '').':'.($parts['port'] ?? ($scheme === 'https' ? 443 : 80));
}

/** Hängt eine Anfrage an den Verteiler */
function partSearchSend($multi, array &$s, array $request): void {
    $target  = partSearchResolve($request['url']);
    $handle  = $s['handle'];
    $method  = strtoupper($request['method'] ?? 'GET');
    $headers = [];
    foreach (($request['headers'] ?? []) as $name => $value) {
        $headers[] = str_replace(["\r", "\n"], '', $name.': '.$value);
    }
    $s['body'] = '';
    $s['head'] = [];
    $buffer = &$s['body'];
    $head   = &$s['head'];

    curl_reset($handle); // Cookies und Verbindungen bleiben erhalten
    curl_setopt_array($handle, [
        CURLOPT_URL            => $request['url'],
        CURLOPT_CUSTOMREQUEST  => $method,
        CURLOPT_HTTPHEADER     => $headers,
        CURLOPT_USERAGENT      => PART_SEARCH_USER_AGENT,
        CURLOPT_ENCODING       => '',
        CURLOPT_COOKIEFILE     => '',
        CURLOPT_CONNECTTIMEOUT => 8,
        CURLOPT_IPRESOLVE      => CURL_IPRESOLVE_V4,
        CURLOPT_RESOLVE        => ["{$target['host']}:{$target['port']}:{$target['ip']}"],
        CURLOPT_PROTOCOLS      => CURLPROTO_HTTP | CURLPROTO_HTTPS,
        CURLOPT_WRITEFUNCTION  => function ($h, $chunk) use (&$buffer) {
            if (strlen($buffer) + strlen($chunk) > PART_SEARCH_MAX_BODY) return -1;
            $buffer .= $chunk;
            return strlen($chunk);
        },
        CURLOPT_HEADERFUNCTION => function ($h, $line) use (&$head) {
            if (preg_match('~^HTTP/~', $line)) $head = [];
            elseif (str_contains($line, ':')) {
                [$name, $value] = explode(':', $line, 2);
                $name = strtolower(trim($name));
                if ($name !== 'set-cookie') $head[$name] = trim($value);
            }
            return strlen($line);
        },
    ]);
    if (($request['body'] ?? null) !== null && $method !== 'GET') {
        curl_setopt($handle, CURLOPT_POSTFIELDS, $request['body']);
    }
    $s['request'] = $request;
    curl_multi_add_handle($multi, $handle);
}

/** Liest die Antwort einer fertigen Anfrage */
function partSearchReceive(array $s, array $request): array {
    return [
        'status'  => (int)curl_getinfo($s['handle'], CURLINFO_HTTP_CODE),
        'url'     => $request['url'],
        'headers' => $s['head'],
        'mime'    => strtolower(strtok($s['head']['content-type'] ?? '', ';') ?: ''),
        'body'    => partSearchUtf8($s['body'], $s['head']['content-type'] ?? ''),
        'cookies' => curl_getinfo($s['handle'], CURLINFO_COOKIELIST) ?: [],
    ];
}

/** Bringt den Inhalt nach UTF-8 (polnische und ältere Portale liefern ISO-8859-2 u. a.) */
function partSearchUtf8(string $body, string $contentType): string {
    $charset = '';
    if (preg_match('/charset=["\']?([\w-]+)/i', $contentType, $m)
        || preg_match('/<meta[^>]+charset=["\']?([\w-]+)/i', substr($body, 0, 2048), $m)) {
        $charset = strtoupper($m[1]);
    }
    if ($charset === '' || $charset === 'UTF-8' || $charset === 'UTF8') {
        return mb_check_encoding($body, 'UTF-8') ? $body : mb_convert_encoding($body, 'UTF-8', 'ISO-8859-1');
    }
    return @iconv($charset, 'UTF-8//IGNORE', $body) ?: $body;
}

// ── Prozesse (Chrome ohne Fenster) ──

/**
 * Bewusst eine Klasse: api.call.php macht jede geladene Funktion über „action“
 * aufrufbar. Als Funktion nähme open() den Befehl direkt aus der Anfrage.
 */
final class PartSearchProcess {
    /** Startet einen Prozess; Eingaben gehen über stdin, nie über die Befehlszeile */
    public static function open(array $wish): array {
        $process = proc_open($wish['command'], [['pipe', 'r'], ['pipe', 'w'], ['pipe', 'w']], $pipes, $wish['cwd'] ?? null, $wish['env'] ?? null);
        if (!is_resource($process)) throw new PartSearchError('browser_missing', 'Der Browser-Dienst ließ sich nicht starten.');
        fwrite($pipes[0], $wish['stdin'] ?? '');
        fclose($pipes[0]);
        stream_set_blocking($pipes[1], false);
        stream_set_blocking($pipes[2], false);
        return ['process' => $process, 'pipes' => $pipes, 'out' => '', 'err' => '', 'cleanup' => $wish['cleanup'] ?? null];
    }

    /** Liefert null, solange der Prozess läuft, danach seine Ausgabe */
    public static function poll(array &$p): ?array {
        $p['out'] .= (string)stream_get_contents($p['pipes'][1]);
        $p['err'] .= (string)stream_get_contents($p['pipes'][2]);
        if (proc_get_status($p['process'])['running']) return null;
        $p['out'] .= (string)stream_get_contents($p['pipes'][1]);
        $p['err'] .= (string)stream_get_contents($p['pipes'][2]);
        $result = ['out' => $p['out'], 'err' => $p['err']];
        self::close($p, false);
        return $result;
    }

    public static function close(array $p, bool $kill): void {
        // TERM statt KILL: das Skript schließt dann seinen Chrome, sonst bliebe er stehen
        if ($kill) {
            @proc_terminate($p['process'], 15);
            for ($i = 0; $i < 20 && proc_get_status($p['process'])['running']; $i++) usleep(100000);
            if (proc_get_status($p['process'])['running']) @proc_terminate($p['process'], 9);
        }
        foreach ([1, 2] as $i) if (is_resource($p['pipes'][$i])) fclose($p['pipes'][$i]);
        proc_close($p['process']);
        if ($p['cleanup']) ($p['cleanup'])();
    }
}
