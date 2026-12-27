<?php
// Einrichtung der Telefonanlage am Server aus OpensourceERP heraus
//
// Regeln, Leitungen, Anrufbeantworter und SIP-Zugänge speichert OpensourceERP
// ohne Root-Rechte (Firmendatenbank und Manager Interface). Nur der Wählplan
// selbst wird einmal je Server — und nach einem Update erneut — mit Root-Rechten
// erweitert: install/asterisk/weiterleitung-einrichten.sh. Diese Datei startet
// das Skript mit dem Passwort, das der Benutzer dafür eingibt.

/**
 * Richtet die Telefonanlage am Server ein
 *
 * Startet install/asterisk/weiterleitung-einrichten.sh mit Root-Rechten: als
 * root über su, als anderer Benutzer über su und danach sudo (auf Systemen
 * ohne root-Passwort, etwa Ubuntu und Linux Mint). Das Passwort geht nur über
 * die Standardeingabe an su und sudo — es steht in keiner Kommandozeile, wird
 * nicht gespeichert und nicht protokolliert. Das Skript sichert die bisherigen
 * Dateien, prüft den neuen Wählplan und stellt bei jedem Fehler den alten Stand
 * wieder her; ist schon alles eingerichtet, ändert es nichts.
 *
 * done sagt, ob das Skript ohne Fehler durchgelaufen ist, output ist seine
 * Ausgabe. Fehler: SETUP_AUTH_FAILED (Benutzer oder Passwort falsch),
 * SETUP_NO_SUDO (Benutzer darf kein sudo), SETUP_BUSY (läuft gerade schon),
 * SETUP_UNAVAILABLE (Skript oder su fehlt am Server).
 *
 * @param string $data['username'] Benutzer am Server: root oder ein Benutzer mit sudo-Recht
 * @param string $data['password'] Sein Passwort
 * @testdata {"username": "root", "password": "geheim"}
 */
function setupPhoneSystem($data) {
    $username = is_string($data['username'] ?? null) ? trim($data['username']) : '';
    $password = is_string($data['password'] ?? null) ? $data['password'] : '';
    // Das Passwort wird als eine Zeile übergeben; mehr als 500 Zeichen liest su nicht
    if (!preg_match('/^[a-z_][a-z0-9_-]{0,31}$/i', $username) || $password === '' || strlen($password) > 500 || preg_match('/[\r\n\x00]/', $password)) {
        resultInfo(false, 'VALIDATION_ERROR', 'Benutzer oder Passwort fehlt oder ist ungültig');
        return;
    }

    $script = phoneSetupScript();
    if (!$script || !function_exists('proc_open')) {
        resultInfo(false, 'SETUP_UNAVAILABLE', 'Das Einrichtungsskript fehlt am Server oder lässt sich nicht starten');
        return;
    }

    // Immer nur ein Lauf: zwei gleichzeitige Läufe kämen sich an den Dateien der
    // Telefonanlage in die Quere, und Passwörter lassen sich so nicht durchprobieren
    $lock = fopen(sys_get_temp_dir() . '/oserp-phone-setup.lock', 'c');
    if (!$lock || !flock($lock, LOCK_EX | LOCK_NB)) {
        resultInfo(false, 'SETUP_BUSY', 'Die Einrichtung läuft gerade schon');
        return;
    }

    $run = phoneSetupRun($username, $password, $script);
    flock($lock, LOCK_UN);

    if ($run['stage'] === 'start') {
        resultInfo(false, 'SETUP_UNAVAILABLE', 'Das Einrichtungsskript fehlt am Server oder lässt sich nicht starten');
    } elseif ($run['stage'] === 'auth') {
        resultInfo(false, 'SETUP_AUTH_FAILED', 'Benutzer oder Passwort stimmt nicht');
    } elseif ($run['stage'] === 'sudo') {
        resultInfo(false, 'SETUP_NO_SUDO', 'Der Benutzer darf am Server keine Root-Rechte anfordern');
    } else {
        resultInfo(true, '', ['done' => $run['exit_code'] === 0, 'output' => $run['output']]);
    }
}

/**
 * Pfad des Einrichtungsskripts
 *
 * @return string|null Absoluter Pfad; null, wenn es am Server fehlt oder nicht ausführbar ist
 */
function phoneSetupScript() {
    $script = realpath(__DIR__ . '/../../../install/asterisk/weiterleitung-einrichten.sh');
    return $script && is_executable($script) ? $script : null;
}

/**
 * Benutzer, den die Oberfläche für die Einrichtung vorschlägt
 *
 * Wem die Installation von OpensourceERP gehört, der hat sie eingerichtet und
 * darf in aller Regel sudo benutzen. Gehört sie einem Systemkonto, bleibt root.
 *
 * @return string Benutzername am Server
 */
function phoneSetupUser() {
    $script = phoneSetupScript();
    $owner = $script && function_exists('posix_getpwuid') ? posix_getpwuid(fileowner($script)) : false;
    return $owner && $owner['uid'] >= 1000 && $owner['uid'] < 60000 ? $owner['name'] : 'root';
}

/**
 * Gibt es am Server etwas einzurichten?
 *
 * Fragt das Einrichtungsskript im Prüfmodus (-p, ohne Root-Rechte, ändert
 * nichts): Es vergleicht den Wählplan der Telefonanlage mit dem Stand dieser
 * Version von OpensourceERP — fehlt die Einrichtung oder ist sie nach einem
 * Update veraltet, meldet es das.
 *
 * @return bool|null true = einrichten nötig, false = alles eingerichtet, null = nicht feststellbar (etwa Telefonanlage auf einem anderen Server)
 */
function phoneSetupPending() {
    $script = phoneSetupScript();
    if (!$script || !function_exists('proc_open')) return null;
    $process = @proc_open(
        [$script, '-p'],
        [0 => ['file', '/dev/null', 'r'], 1 => ['file', '/dev/null', 'w'], 2 => ['file', '/dev/null', 'w']],
        $pipes, '/', ['LC_ALL' => 'C', 'PATH' => getenv('PATH') ?: '/usr/sbin:/usr/bin:/sbin:/bin']
    );
    if (!is_resource($process)) return null;
    $exit_code = proc_close($process);
    return $exit_code === 0 ? false : ($exit_code === 3 ? true : null);
}

/**
 * Startet ein Skript mit Root-Rechten und reicht das Passwort an su und sudo durch
 *
 * Zwei Marken in der Ausgabe zeigen, wie weit der Aufruf kam — unabhängig von
 * der Sprache der Fehlermeldungen: Die erste erscheint, sobald su das Passwort
 * angenommen hat, die zweite, sobald das Skript mit Root-Rechten läuft. su
 * liest ohne Terminal alles, was schon in der Standardeingabe liegt; deshalb
 * bekommt sudo sein Passwort erst nach der ersten Marke.
 *
 * @param string $username Benutzer am Server (geprüft: nur Buchstaben, Ziffern, _ und -)
 * @param string $password Sein Passwort, eine Zeile
 * @param string $script   Absoluter Pfad des Skripts
 * @return array stage ('start' = ließ sich nicht starten, 'auth' = Anmeldung abgelehnt, 'sudo' = keine Root-Rechte, 'done' = Skript lief), exit_code, output
 */
function phoneSetupRun($username, $password, $script) {
    $result = ['stage' => 'start', 'exit_code' => null, 'output' => ''];
    $run = 'echo OSERP_SETUP_ROOT; exec ' . escapeshellarg($script) . ' -y';
    $command = $username === 'root'
        ? 'echo OSERP_SETUP_AUTH; ' . $run
        : "echo OSERP_SETUP_AUTH; exec sudo -S -k -p '' -- /bin/sh -c " . escapeshellarg($run);

    // Fehlermeldungen kommen mit in die Ausgabe; ohne Shell gestartet, damit nichts aus der Anfrage in eine Kommandozeile gerät
    $process = @proc_open(
        ['su', $username, '-c', $command],
        [0 => ['pipe', 'r'], 1 => ['pipe', 'w'], 2 => ['redirect', 1]],
        $pipes, '/', ['LC_ALL' => 'C', 'PATH' => getenv('PATH') ?: '/usr/sbin:/usr/bin:/sbin:/bin']
    );
    if (!is_resource($process)) return $result;

    $result['stage'] = 'auth';
    fwrite($pipes[0], $password . "\n");
    fflush($pipes[0]);

    $buffer = '';
    $sudo_fed = $username === 'root';
    if ($sudo_fed) fclose($pipes[0]);
    while (!feof($pipes[1])) {
        $chunk = fread($pipes[1], 8192);
        if ($chunk === false) break;
        $buffer .= $chunk;
        if (!$sudo_fed && strpos($buffer, 'OSERP_SETUP_AUTH') !== false) {
            // su hat den Benutzer angemeldet: jetzt fragt sudo nach demselben Passwort
            fwrite($pipes[0], $password . "\n");
            fclose($pipes[0]);
            $sudo_fed = true;
        }
    }
    if (!$sudo_fed) fclose($pipes[0]);
    fclose($pipes[1]);
    $result['exit_code'] = proc_close($process);

    // Mit einem Pseudo-Terminal dazwischen (sudo) enden Zeilen auf \r\n
    $buffer = str_replace("\r\n", "\n", $buffer);
    $root = strpos($buffer, "OSERP_SETUP_ROOT\n");
    if ($root !== false) {
        $result['stage'] = 'done';
        $result['output'] = trim(substr($buffer, $root + strlen("OSERP_SETUP_ROOT\n")));
    } elseif (strpos($buffer, "OSERP_SETUP_AUTH\n") !== false) {
        $result['stage'] = 'sudo';
    } elseif ($result['exit_code'] === 127) {
        // su selbst fehlt am Server
        $result['stage'] = 'start';
    }

    return $result;
}
