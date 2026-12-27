<?php
// backend/api/part_search/lib/source.php
//
// Online-Teilesuche: Ablauf einer Quelle — gespeicherte Sitzung nutzen, bei
// Bedarf anmelden, suchen, Angebote auslesen. Läuft als Generator im
// gemeinsamen Verteiler (engine.php).

/**
 * Werte, die in jeder Vorlage zur Verfügung stehen
 *
 * @param array $source Quelle mit entschlüsselten Zugangsdaten (password, params)
 * @param string $number gesuchte Teilenummer
 * @return array
 */
function partSearchBaseVars(array $source, string $number): array {
    $vars = ($source['params'] ?? []) + [
        'username'   => (string)($source['username'] ?? ''),
        'password'   => (string)($source['password'] ?? ''),
        'partnumber' => $number,
        'now_ms'     => (string)(int)(microtime(true) * 1000),
        'now'        => (string)time(),
    ];
    foreach ($source['recipe']['vars'] ?? [] as $name => $template) {
        $vars[$name] = partSearchRender($template, $vars);
    }
    return $vars;
}

/**
 * Liest einen Wert aus einer Antwort (CSRF-Schlüssel, Token, Artikelkennungen)
 *
 * @param array $extract var, from (json|html|regex|cookie|header|url), path|expr, join
 * @param array $response Antwort
 * @return string|null
 */
function partSearchExtract(array $extract, array $response): ?string {
    switch ($extract['from']) {
        case 'json':
            $values = partSearchJsonPath(json_decode($response['body'], true), $extract['path']);
            $values = array_values(array_filter($values, 'is_scalar'));
            if (!$values) return null;
            return isset($extract['join']) ? implode($extract['join'], array_unique($values)) : (string)$values[0];
        case 'html':
            $nodes = @partSearchDom($response['body'])->query($extract['expr']);
            return $nodes && $nodes->length ? trim($nodes->item(0)->nodeValue) : null;
        case 'regex':
            return preg_match($extract['expr'], $response['body'], $m) ? html_entity_decode($m[1]) : null;
        case 'cookie':
            foreach ($response['cookies'] as $line) {
                $cols = explode("\t", $line);
                if (($cols[5] ?? '') === $extract['expr']) return rawurldecode($cols[6] ?? '');
            }
            return null;
        case 'header':
            return $response['headers'][strtolower($extract['expr'])] ?? null;
        case 'url':
            // Adresse nach allen Weiterleitungen, samt dem Teil hinter „#“
            return preg_match($extract['expr'], (string)($response['url'] ?? ''), $m) ? rawurldecode($m[1]) : null;
    }
    return null;
}

/**
 * Zeigt die Antwort, dass die Anmeldung nicht (mehr) gilt?
 *
 * @param array $recipe Rezept
 * @param array $step Schritt
 * @param array $response Antwort
 * @return bool
 */
function partSearchLoggedOut(array $recipe, array $step, array $response): bool {
    if (!array_filter($recipe['steps'] ?? [], fn($s) => ($s['role'] ?? '') === 'login')) return false;
    if (in_array($response['status'], [401, 403, 419, 440], true)) return true;
    $isHtml = str_contains($response['mime'], 'html') || str_starts_with(ltrim($response['body']), '<');
    // Ein Kennwortfeld statt der Trefferliste: das Portal zeigt die Anmeldemaske
    if ($isHtml && preg_match('/<input[^>]+type=["\']?password/i', $response['body'])) return true;
    return $isHtml && ($step['expect'] ?? '') === 'json';
}

/**
 * Sucht über gelernte HTTP-Anfragen
 *
 * @param array $source Quelle
 * @param string $number Teilenummer
 * @param array $context hints, rates
 * @return Generator Rückgabe: offers, vars (für die nächste Suche), logged_in
 */
function partSearchHttp(array $source, string $number, array $context): Generator {
    $recipe = $source['recipe'];
    $steps  = $recipe['steps'] ?? [];
    $base   = partSearchBaseVars($source, $number);
    $login  = array_values(array_filter($steps, fn($s) => ($s['role'] ?? 'search') === 'login'));
    $search = array_values(array_filter($steps, fn($s) => ($s['role'] ?? 'search') !== 'login'));
    if (!$search) throw new PartSearchError('not_configured', 'Für diese Quelle ist noch kein Abruf eingerichtet.');

    $sessionVars = $source['session_vars'] ?? null;
    $fresh = false;

    for ($attempt = 0; ; $attempt++) {
        if ($login && $sessionVars === null) {
            $sessionVars = [];
            $submitted = false;
            foreach ($login as $step) {
                $response = yield partSearchRequest($step, $base + $sessionVars);
                if (partSearchRefused($response)) throw new PartSearchError('bot_blocked', 'Das Portal weist Abrufe ohne Browser ab.');
                // Vor dem Absenden der Zugangsdaten hat das Portal noch nichts abgelehnt: fehlt dort ein
                // Wert, sieht die Anmeldeseite anders aus als beim Einrichten
                $submitted = $submitted || !empty($step['submit']);
                $sessionVars = partSearchCollect($step, $response, $submitted ? 'login_failed' : 'recipe_error') + $sessionVars;
                if (!empty($step['submit']) && in_array($response['status'], [400, 401, 403, 422], true)) {
                    throw new PartSearchError('login_failed', 'Anmeldung abgelehnt (HTTP '.$response['status'].') — Benutzername und Passwort prüfen.');
                }
            }
            $fresh = true;
        }

        $vars = $base + ($sessionVars ?? []);
        $responses = [];
        $loggedOut = false;
        foreach ($search as $step) {
            $response = yield partSearchRequest($step, $vars);
            if (partSearchRefused($response)) throw new PartSearchError('bot_blocked', 'Das Portal weist Abrufe ohne Browser ab.');
            if (partSearchLoggedOut($recipe, $step, $response)) { $loggedOut = true; break; }
            if ($response['status'] === 404 && !empty($step['not_found_ok'])) return ['offers' => [], 'vars' => $sessionVars, 'logged_in' => $fresh];
            if ($response['status'] === 429) throw new PartSearchError('rate_limited', 'Zu viele Abfragen — das Portal bremst gerade.');
            if ($response['status'] >= 400) throw new PartSearchError('http_error', 'Das Portal antwortet mit HTTP '.$response['status'].'.', $response['status']);
            $responses[$step['id']] = $response;
            // Fehlende Kennungen in einem Suchschritt heissen: kein Treffer
            $found = partSearchCollect($step, $response, null);
            if ($found === null) return ['offers' => [], 'vars' => $sessionVars, 'logged_in' => $fresh];
            $vars = $found + $vars;
        }
        if (!$loggedOut) {
            $offers = partSearchOffers($recipe, $responses, $number, $context + ['base' => end($responses)['url'] ?? $source['url']]);
            return ['offers' => $offers, 'vars' => $sessionVars, 'logged_in' => $fresh, 'responses' => $responses];
        }
        // Abgelaufene Sitzung: genau einmal neu anmelden
        if ($fresh || $attempt > 0) {
            throw new PartSearchError('login_failed', 'Das Portal verlangt trotz Anmeldung wieder das Passwort — Zugangsdaten prüfen.');
        }
        // Mit leeren Cookies, wie beim Einrichten: ein Anmeldedienst, der den Benutzer noch am Cookie
        // erkennt, leitet sonst an der Anmeldemaske vorbei, und der gelernte Ablauf passt nicht
        yield ['forget_cookies' => true];
        $sessionVars = null;
    }
}

/**
 * Hat ein vorgeschalteter Schutz die Anfrage abgewiesen, weil sie nicht aus einem Browser kam?
 * Das ist keine abgelehnte Anmeldung: Benutzername und Passwort hat das Portal nie gesehen.
 */
function partSearchRefused(array $response): bool {
    if (isset($response['headers']['cf-mitigated'])) return true;
    return in_array($response['status'], [403, 503], true) && stripos($response['headers']['server'] ?? '', 'cloudflare') !== false
        && preg_match('/Attention Required|Just a moment|challenge-platform|cf-error-details/i', $response['body']);
}

/** Baut die Anfrage eines Schritts aus seiner Vorlage */
function partSearchRequest(array $step, array $vars): array {
    $headers = [];
    foreach ($step['headers'] ?? [] as $name => $value) $headers[strtolower($name)] = partSearchRender($value, $vars);
    return [
        'url'     => partSearchRender($step['url'], $vars),
        'method'  => $step['method'] ?? 'GET',
        'headers' => $headers,
        'body'    => isset($step['body']) ? partSearchRender($step['body'], $vars) : null,
    ];
}

/**
 * Sammelt die Werte eines Schritts für die folgenden ein
 *
 * @param string|null $error Status des Fehlers bei fehlendem Wert; null: null zurückgeben
 */
function partSearchCollect(array $step, array $response, ?string $error): ?array {
    $vars = [];
    foreach ($step['extract'] ?? [] as $extract) {
        $value = partSearchExtract($extract, $response);
        if ($value === null || $value === '') {
            if ($error === null) return null;
            throw new PartSearchError($error, $error === 'login_failed'
                ? 'Die Anmeldung lieferte nicht die erwartete Antwort — Zugangsdaten prüfen oder den Abruf neu einrichten.'
                : 'Die Anmeldeseite des Portals sieht anders aus als beim Einrichten — bitte den Abruf neu einrichten.');
        }
        $vars[$extract['var']] = $value;
    }
    return $vars;
}

// ── Chrome ohne Fenster ──

/** Node und Chrome suchen; der Webserver kennt weder nvm noch einen Chrome-Pfad */
function partSearchBinary(array $candidates): string {
    foreach ($candidates as $pattern) {
        $found = glob($pattern) ?: [];
        rsort($found, SORT_NATURAL);
        foreach ($found as $path) if (is_executable($path)) return $path;
    }
    return '';
}

/**
 * Beschreibt den Browser-Lauf für den Verteiler
 *
 * @param string $mode learn (alles mitschneiden) oder search
 * @param array $source Quelle mit Zugangsdaten
 * @param string $number Teilenummer
 * @param int $timeout Sekunden
 * @return array
 */
function partSearchBrowserProcess(string $mode, array $source, string $number, int $timeout): array {
    $root   = dirname(__DIR__, 3);
    $script = $root.'/portal-runner/part-search.mjs';
    $owner  = function_exists('posix_getpwuid') ? (posix_getpwuid(fileowner($root))['dir'] ?? '') : '';
    $node   = partSearchBinary(['/usr/local/bin/node', '/usr/bin/node', $owner.'/.nvm/versions/node/*/bin/node']);
    $chrome = partSearchBinary(['/usr/bin/google-chrome', '/usr/bin/google-chrome-stable', '/usr/bin/chromium', '/usr/bin/chromium-browser',
                                $root.'/portal-runner/.cache/puppeteer/chrome/*/chrome-linux64/chrome', $owner.'/.cache/puppeteer/chrome/*/chrome-linux64/chrome']);
    if ($node === '' || $chrome === '' || !is_dir($root.'/portal-runner/node_modules')) {
        throw new PartSearchError('browser_missing', 'Für diesen Weg fehlt auf dem Server '
            .($node === '' ? 'Node.js' : ($chrome === '' ? 'Chrome oder Chromium' : 'das Paket portal-runner (npm install in backend/portal-runner)')).'.');
    }
    $home = sys_get_temp_dir().'/oserp-teilesuche-'.bin2hex(random_bytes(6));
    if (!mkdir($home, 0700)) throw new PartSearchError('internal_error', 'Das Arbeitsverzeichnis ließ sich nicht anlegen.');
    return ['process' => [
        'command' => [$node, $script],
        'cwd'     => dirname($script),
        'env'     => ['HOME' => $home, 'PATH' => '/usr/local/bin:/usr/bin:/bin', 'LANG' => 'de_DE.UTF-8',
                      'OSERP_PART_SEARCH_ALLOW_LOOPBACK' => PHP_SAPI !== 'fpm-fcgi' ? (string)getenv('OSERP_PART_SEARCH_ALLOW_LOOPBACK') : '',
                      // Bildschirmfotos zur Fehlersuche: nur von der Befehlszeile (cli/part-search-setup.php --debug)
                      'OSERP_PART_SEARCH_DEBUG' => PHP_SAPI === 'cli' ? (string)getenv('OSERP_PART_SEARCH_DEBUG') : ''],
        // Zugangsdaten nur über stdin: Befehlszeile und Umgebung sähe jeder Benutzer des Servers
        'stdin'   => json_encode(['mode' => $mode, 'chrome' => $chrome, 'url' => $source['url'], 'username' => $source['username'],
                                  'password' => $source['password'], 'number' => $number, 'timeout' => $timeout,
                                  'selectors' => (object)($source['recipe']['browser'] ?? []),
                                  'cookies' => $mode === 'search' ? array_values($source['browser_cookies'] ?? []) : [],
                                  // Antworten mit den Treffern: auf sie wartet der Lauf beim Suchen
                                  'expect'  => $mode === 'search' ? array_values(array_filter(array_column($source['recipe']['result'] ?? [], 'match'), fn($m) => $m !== 'page')) : []],
                                 JSON_UNESCAPED_UNICODE | JSON_UNESCAPED_SLASHES),
        'cleanup' => function () use ($home) {
            foreach (new RecursiveIteratorIterator(new RecursiveDirectoryIterator($home, FilesystemIterator::SKIP_DOTS), RecursiveIteratorIterator::CHILD_FIRST) as $f) {
                $f->isDir() && !$f->isLink() ? @rmdir($f->getPathname()) : @unlink($f->getPathname());
            }
            @rmdir($home);
        },
    ]];
}

/** Liest das Ergebnis des Browser-Laufs: ok, entries, html, url */
function partSearchBrowserResult(array $output): array {
    foreach (array_reverse(explode("\n", trim($output['out']))) as $line) {
        $result = json_decode($line, true);
        if (!is_array($result) || !array_key_exists('ok', $result)) continue;
        if (!$result['ok'] && empty($result['entries'])) {
            throw new PartSearchError($result['status'] ?? 'browser_error', $result['message'] ?? 'Der Ablauf im Browser ist gescheitert.');
        }
        return $result;
    }
    writeLog('Teilesuche, Browser ohne Ergebnis: '.mb_substr($output['err'], 0, 800), true, DLOG_ERR);
    throw new PartSearchError('browser_error', 'Der Browser-Dienst lieferte kein Ergebnis.');
}

/**
 * Sucht mit Chrome ohne Fenster — für Portale, die sich nicht über einzelne
 * Anfragen abrufen lassen. Ausgewertet wird dieselbe Antwort wie beim Einrichten.
 */
function partSearchBrowser(array $source, string $number, array $context): Generator {
    $recipe = $source['recipe'];
    $result = partSearchBrowserResult(yield partSearchBrowserProcess('search', $source, $number, 40));
    if (!$result['ok']) throw new PartSearchError($result['status'] ?? 'browser_error', $result['message'] ?? 'Der Ablauf im Browser ist gescheitert.');
    $offers = partSearchBrowserOffers($source, $result, $number, $context);

    // Zeigt das Portal sein Suchfeld auch ohne Anmeldung, fällt eine abgelaufene Sitzung nur
    // daran auf, dass nichts kommt: dann einmal mit frischer Anmeldung
    if (!$offers && empty($result['loggedIn']) && !empty($recipe['open']) && !empty($source['browser_cookies']) && $source['password'] !== '') {
        $result = partSearchBrowserResult(yield partSearchBrowserProcess('search', ['browser_cookies' => []] + $source, $number, 40));
        if (!$result['ok']) throw new PartSearchError($result['status'] ?? 'browser_error', $result['message'] ?? 'Der Ablauf im Browser ist gescheitert.');
        $offers = partSearchBrowserOffers($source, $result, $number, $context);
    }
    if (!$offers && !empty($result['blocked'])) {
        throw new PartSearchError('bot_blocked', 'Das Portal weist automatische Abfragen ab (Schutz gegen Roboter).');
    }
    return ['offers' => $offers, 'vars' => null, 'logged_in' => !empty($result['loggedIn']), 'browser_cookies' => $result['cookies'] ?? []];
}

/** Liest die Angebote aus dem Mitschnitt eines Browser-Laufs */
function partSearchBrowserOffers(array $source, array $result, string $number, array $context): array {
    $recipe = $source['recipe'];
    $responses = [];
    foreach ($recipe['result'] as $block) {
        if (($block['match'] ?? '') === 'page') {
            $responses[$block['step']] = ['body' => $result['html'] ?? ''];
            continue;
        }
        // Die letzte passende Antwort gilt: Suchfelder fragen schon beim Tippen
        foreach ($result['entries'] ?? [] as $entry) {
            if (partSearchUrlKey($entry['url']) === $block['match'] && $entry['body'] !== '') $responses[$block['step']] = $entry;
        }
    }
    return partSearchOffers($recipe, $responses, $number, $context + ['base' => $result['url'] ?? $source['url']]);
}

/** Adresse ohne Parameter; Kennungen im Pfad zählen nicht mit */
function partSearchUrlKey(string $url): string {
    $p = parse_url($url);
    return ($p['host'] ?? '').preg_replace('~/(?=[^/]*\d)[^/]+~', '/*', $p['path'] ?? '/');
}

/** Wählt den Weg der Quelle */
function partSearchRunSource(array $source, string $number, array $context): Generator {
    return match ($source['engine'] ?? 'http') {
        'browser' => partSearchBrowser($source, $number, $context),
        'client'  => partSearchClientOnly(),
        default   => partSearchHttp($source, $number, $context),
    };
}

// ── Browser des Benutzers ──
//
// Portale, die Abfragen vom Server abweisen, schlägt die Browser-Erweiterung im
// Browser des Benutzers nach, in dem er beim Lieferanten angemeldet ist
// (engine = client). Der Server wertet nur aus, was die Erweiterung mitgelesen
// hat; Zugangsdaten und Sitzung bleiben im Browser.

/** Solche Quellen kann der Server nicht selbst abfragen */
function partSearchClientOnly(): Generator {
    throw new PartSearchError('client_only', 'Diese Quelle wird im Browser des Benutzers abgefragt, nicht vom Server.');
    yield;
}

/**
 * Auftrag an die Erweiterung: Adresse des Portals und die Antworten, auf die sie wartet
 *
 * @param array $source url, recipe
 * @return array url, expect (Adressen wie partSearchUrlKey), page (fertige Seite wird gebraucht)
 */
function partSearchClientJob(array $source): array {
    $matches = array_column($source['recipe']['result'] ?? [], 'match');
    return ['url'    => (string)$source['url'],
            'expect' => array_values(array_unique(array_filter($matches, fn($m) => $m !== 'page' && $m !== ''))),
            'page'   => in_array('page', $matches, true)];
}

/**
 * Bringt den Mitschnitt der Erweiterung in die Form eines Browser-Laufs
 *
 * Der Mitschnitt kommt aus dem Browser des Benutzers und ist damit Eingabe wie
 * jede andere: nur die erwarteten Felder, begrenzt in Zahl und Größe.
 *
 * @param mixed $raw JSON-Text oder Array: ok, status, message, entries, html, url, ms
 * @return array|null ok, status, message, entries (url, method, postData, status, mime, body), html, url, ms
 */
function partSearchCapture($raw): ?array {
    if (is_string($raw)) $raw = json_decode($raw, true);
    if (!is_array($raw)) return null;
    $text = fn($value, int $max) => is_string($value) ? substr($value, 0, $max) : '';
    $entries = [];
    foreach (array_slice(is_array($raw['entries'] ?? null) ? $raw['entries'] : [], 0, 400) as $e) {
        if (!is_array($e) || !is_string($e['url'] ?? null)) continue;
        $entries[] = ['url' => $text($e['url'], 4000), 'method' => $text($e['method'] ?? 'GET', 10) ?: 'GET',
                      'postData' => is_string($e['postData'] ?? null) ? substr($e['postData'], 0, 1_000_000) : null,
                      'status' => (int)($e['status'] ?? 0), 'mime' => $text($e['mime'] ?? '', 100), 'body' => $text($e['body'] ?? '', PART_SEARCH_MAX_BODY)];
    }
    return ['ok' => !empty($raw['ok']), 'status' => preg_replace('/[^a-z_]/', '', $text($raw['status'] ?? '', 40)), 'message' => $text($raw['message'] ?? '', 300),
            'entries' => $entries, 'html' => $text($raw['html'] ?? '', 4_000_000), 'url' => $text($raw['url'] ?? '', 4000),
            'ms' => max(0, min(600_000, (int)($raw['ms'] ?? 0)))];
}
