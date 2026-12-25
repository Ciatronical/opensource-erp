<?php
// backend/api/lib/asterisk_ami.php
//
// Asterisk Manager Interface (AMI): Konsolenkommandos der Telefonanlage
// ausführen, ihre Ausgabe lesen und Konfigurationsdateien lesen. Zugang wie
// bei Click-to-Call (Firmenkonfiguration → Telefon: Adresse und Passwort der
// Telefonanlage).

/**
 * Liest einen AMI-Block bis zur Leerzeile
 *
 * Ein Block, dessen Ende nicht ankommt (Zeitüberschreitung, Verbindung
 * abgebrochen), zählt als nicht gelesen: mit einer halben Antwort würde der
 * Aufrufer falsche Schlüsse ziehen, etwa dass es einen Eintrag nicht gibt.
 *
 * @param resource $socket Offene Verbindung
 * @return string[] Zeilen ohne Zeilenende; leer, wenn kein vollständiger Block kam
 */
function asteriskAmiReadBlock($socket) {
    $lines = [];
    while (($line = fgets($socket, 65536)) !== false) {
        $line = rtrim($line, "\r\n");
        if ($line === '') {
            if ($lines) return $lines;
            continue;
        }
        $lines[] = $line;
    }
    return [];
}

/**
 * Öffnet eine angemeldete AMI-Verbindung
 *
 * @param string $host     Adresse der Telefonanlage, wahlweise mit „:port"
 * @param string $secret   Passwort des AMI-Benutzers
 * @param string $username AMI-Benutzer
 * @param int    $port     AMI-Port
 * @return array reachable, authenticated, socket (nur nach erfolgreicher Anmeldung)
 */
function asteriskAmiOpen($host, $secret, $username = 'clickToCall', $port = 5038) {
    $result = ['reachable' => false, 'authenticated' => false, 'socket' => null];

    // „adresse:port" nennt einen abweichenden AMI-Port
    if (preg_match('/^([^:]+):(\d+)$/', $host, $m)) {
        $host = $m[1];
        $port = (int) $m[2];
    }

    $socket = @stream_socket_client("tcp://$host:$port", $errno, $errstr, 3);
    if (!$socket) return $result;
    stream_set_timeout($socket, 3);
    $result['reachable'] = true;

    fgets($socket, 8192); // Begrüßungszeile „Asterisk Call Manager/…"
    $result['authenticated'] = in_array('Response: Success', asteriskAmiAction($socket, [
        'Action' => 'Login', 'Username' => $username, 'Secret' => $secret, 'Events' => 'off',
    ]), true);

    if ($result['authenticated']) {
        $result['socket'] = $socket;
    } else {
        fclose($socket);
    }
    return $result;
}

/**
 * Schickt eine AMI-Aktion und liest die Antwort
 *
 * Jede Aktion trägt eine eigene Kennung (ActionID); als Antwort gilt nur der
 * Block mit dieser Kennung. Eine verspätete Antwort auf eine frühere Aktion
 * wird so nicht für die Antwort auf die nächste gehalten.
 *
 * @param resource $socket Angemeldete Verbindung
 * @param array    $fields Kopfzeilen der Aktion (Action, …)
 * @return string[] Antwortzeilen; leer, wenn keine vollständige Antwort kam
 */
function asteriskAmiAction($socket, array $fields) {
    static $counter = 0;
    $id = 'oserp-' . getmypid() . '-' . (++$counter);

    $request = "ActionID: $id\r\n";
    foreach ($fields as $key => $value) {
        // Zeilenumbrüche würden eine zweite Kopfzeile oder Aktion einschleusen
        $request .= $key . ': ' . str_replace(["\r", "\n"], ' ', (string) $value) . "\r\n";
    }
    if (@fwrite($socket, $request . "\r\n") === false) return [];

    // Fremde Blöcke (verspätete Antworten, Ereignisse) überspringen
    for ($skipped = 0; $skipped < 20; $skipped++) {
        $block = asteriskAmiReadBlock($socket);
        if (!$block) return [];
        if (in_array("ActionID: $id", $block, true)) return $block;
    }
    return [];
}

/**
 * Meldet ab und schließt die Verbindung
 *
 * @param resource $socket Angemeldete Verbindung
 */
function asteriskAmiClose($socket) {
    @fwrite($socket, "Action: Logoff\r\n\r\n");
    fclose($socket);
}

/**
 * Führt ein Konsolenkommando auf einer offenen Verbindung aus
 *
 * @param resource $socket  Angemeldete Verbindung
 * @param string   $command Konsolenkommando
 * @return string[] Ausgabezeilen
 */
function asteriskAmiCommand($socket, $command) {
    $output = [];
    foreach (asteriskAmiAction($socket, ['Action' => 'Command', 'Command' => $command]) as $line) {
        if (strpos($line, 'Output: ') === 0) $output[] = substr($line, 8);
    }
    return $output;
}

/**
 * Führt Konsolenkommandos über das AMI aus
 *
 * @param string   $host     Adresse der Telefonanlage
 * @param string   $secret   Passwort des AMI-Benutzers
 * @param string[] $commands Konsolenkommandos, Schlüssel frei wählbar
 * @param string   $username AMI-Benutzer
 * @param int      $port     AMI-Port
 * @return array reachable, authenticated, output (Schlüssel wie $commands → Ausgabezeilen)
 */
function asteriskAmiCommands($host, $secret, array $commands, $username = 'clickToCall', $port = 5038) {
    $ami = asteriskAmiOpen($host, $secret, $username, $port);
    $result = ['reachable' => $ami['reachable'], 'authenticated' => $ami['authenticated'], 'output' => []];
    if (!$ami['socket']) return $result;

    foreach ($commands as $key => $command) {
        $result['output'][$key] = asteriskAmiCommand($ami['socket'], $command);
    }
    asteriskAmiClose($ami['socket']);

    return $result;
}

/**
 * Liest eine Konfigurationsdatei der Telefonanlage (AMI GetConfig)
 *
 * @param resource $socket   Angemeldete Verbindung
 * @param string   $filename Datei im Konfigurationsordner, etwa sip.conf
 * @return array|null Abschnitte in Dateireihenfolge: [['name' => …, 'values' => [[Schlüssel, Wert], …]], …]; null bei Fehler
 */
function asteriskAmiGetConfig($socket, $filename) {
    $lines = asteriskAmiAction($socket, ['Action' => 'GetConfig', 'Filename' => $filename]);
    if (!in_array('Response: Success', $lines, true)) return null;

    $sections = [];
    foreach ($lines as $line) {
        if (preg_match('/^Category-(\d+): (.*)$/', $line, $m)) {
            $sections[(int) $m[1]] = ['name' => $m[2], 'values' => []];
        } elseif (preg_match('/^Line-(\d+)-\d+: ([^=]*)=(.*)$/', $line, $m) && isset($sections[(int) $m[1]])) {
            $sections[(int) $m[1]]['values'][] = [trim($m[2]), trim($m[3])];
        }
    }
    return array_values($sections);
}
