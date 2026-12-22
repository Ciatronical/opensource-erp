<?php
// backend/api/lib/platform.php
//
// Eine Stelle für alles, was sich zwischen Linux und Windows unterscheidet:
// externe Programme finden und starten, Hintergrundprozesse, Null-Gerät,
// Pfadtrenner. Kein Aufrufer baut mehr eine Shell-Zeile zusammen —
// Platform::run() startet das Programm direkt mit einer Argumentliste. Damit
// entfallen escapeshellarg() (unter Windows ersetzt es % und " durch
// Leerzeichen) und Shell-Bausteine wie "2>&1", "cd … &&" oder "command -v".
//
// Bewusst eine Klasse mit statischen Methoden und keine Funktionen auf oberster
// Ebene: der API-Dispatcher (api.call.php) ruft jede benutzerdefinierte
// Funktion auf, deren Name als "action" im Request steht — eine Funktion, die
// Programme startet, wäre damit für jeden angemeldeten Benutzer erreichbar.
// Methoden einer Klasse sind es nicht.
//
// Wo ein Programm liegt, entscheidet Platform::bin():
//   1. backend/config/platform.ini, Abschnitt [bin] (schreibt der
//      Windows-Installer; unter Linux nur nötig, wenn ein Programm an
//      ungewohnter Stelle liegt)
//   2. die üblichen Verzeichnisse des Systems
//   3. der Suchpfad (PATH)

if (!defined('PLATFORM_INI_FILE')) {
    define('PLATFORM_INI_FILE', __DIR__.'/../../config/platform.ini');
}

final class Platform {

    /**
     * Läuft PHP unter Windows?
     *
     * @return bool
     */
    public static function isWindows(): bool {
        return PHP_OS_FAMILY === 'Windows';
    }

    /**
     * Name des Null-Geräts ("/dev/null" bzw. "NUL")
     *
     * @return string
     */
    public static function nullDevice(): string {
        return self::isWindows() ? 'NUL' : '/dev/null';
    }

    /**
     * Trenner für Pfadlisten in Umgebungsvariablen wie PATH oder TEXINPUTS
     *
     * @return string ":" unter Linux, ";" unter Windows
     */
    public static function pathSeparator(): string {
        return PATH_SEPARATOR;
    }

    /**
     * Liest backend/config/platform.ini (einmal je Anfrage)
     *
     * @return array Abschnitte der Datei, leer wenn sie fehlt
     */
    public static function config(): array {
        static $config = null;
        if (null === $config) {
            $config = [];
            if (is_file(PLATFORM_INI_FILE)) {
                // INI_SCANNER_RAW: Windows-Pfade enthalten Rückstriche
                $gelesen = @parse_ini_file(PLATFORM_INI_FILE, true, INI_SCANNER_RAW);
                if (is_array($gelesen)) {
                    $config = $gelesen;
                }
            }
        }
        return $config;
    }

    /**
     * Sucht ein Programm im Suchpfad (PATH), ohne eine Shell zu bemühen
     *
     * @param string $name Programmname ohne Endung
     * @return string Pfad, leer wenn nichts gefunden wurde
     */
    public static function searchPath(string $name): string {
        $endungen = [''];
        if (self::isWindows()) {
            $endungen = array_map('strtolower', explode(';', getenv('PATHEXT') ?: '.EXE;.CMD;.BAT'));
            // Ein Name mit Endung wird so genommen, wie er ist
            if ('' !== pathinfo($name, PATHINFO_EXTENSION)) {
                $endungen = [''];
            }
        }
        foreach (explode(PATH_SEPARATOR, (string)getenv('PATH')) as $verzeichnis) {
            $verzeichnis = trim($verzeichnis, " \t\"");
            if ('' === $verzeichnis) {
                continue;
            }
            foreach ($endungen as $endung) {
                $pfad = rtrim($verzeichnis, '/\\').DIRECTORY_SEPARATOR.$name.$endung;
                if (is_file($pfad) && (self::isWindows() || is_executable($pfad))) {
                    return $pfad;
                }
            }
        }
        return '';
    }

    /**
     * Pfad eines externen Programms
     *
     * Reihenfolge: platform.ini [bin] — übliche Systemverzeichnisse — Suchpfad.
     * Unter Windows heißen manche Programme anders (Ghostscript: gswin64c);
     * solche Namen werden hier übersetzt, damit Aufrufer bei den Linux-Namen
     * bleiben können.
     *
     * @param string $name Programmname wie unter Linux (pdftoppm, latexmk, pg_dump, gs, php, node …)
     * @return string Pfad; leer, wenn das Programm nicht gefunden wurde
     */
    public static function bin(string $name): string {
        static $gefunden = [];
        if (array_key_exists($name, $gefunden)) {
            return $gefunden[$name];
        }

        $pfad = '';
        $eintrag = trim((string)(self::config()['bin'][$name] ?? ''), " \t\"'");
        if ('' !== $eintrag && is_file($eintrag)) {
            $pfad = $eintrag;
        }

        if ('' === $pfad && !self::isWindows()) {
            foreach (['/usr/bin/', '/usr/local/bin/', '/bin/'] as $verzeichnis) {
                if (is_file($verzeichnis.$name) && is_executable($verzeichnis.$name)) {
                    $pfad = $verzeichnis.$name;
                    break;
                }
            }
        }

        if ('' === $pfad) {
            $namen = [$name];
            if (self::isWindows()) {
                $andere = ['gs' => ['gswin64c', 'gswin32c', 'rungs'], 'python3' => ['python', 'py']];
                $namen = array_merge($namen, $andere[$name] ?? []);
            }
            foreach ($namen as $kandidat) {
                $pfad = self::searchPath($kandidat);
                if ('' !== $pfad) {
                    break;
                }
            }
        }

        return $gefunden[$name] = $pfad;
    }

    /**
     * Pfad des PHP für die Kommandozeile
     *
     * Unter PHP-FPM zeigt PHP_BINARY auf php-fpm, unter Apache (mod_php, Windows)
     * auf httpd.exe — beides taugt nicht, um ein Skript zu starten.
     *
     * @return string Pfad, leer wenn keines gefunden wurde
     */
    public static function phpCli(): string {
        $eintrag = trim((string)(self::config()['bin']['php'] ?? ''), " \t\"'");
        if ('' !== $eintrag && is_file($eintrag)) {
            return $eintrag;
        }

        $kandidaten = [];
        if (in_array(PHP_SAPI, ['cli', 'cli-server'], true)) {
            $kandidaten[] = PHP_BINARY;
        }
        if (self::isWindows()) {
            // php.exe liegt neben php8apache2_4.dll bzw. php-cgi.exe
            $kandidaten[] = dirname(PHP_BINARY).'\\php.exe';
            $kandidaten[] = PHP_BINDIR.'\\php.exe';
            $erweiterungen = (string)ini_get('extension_dir');
            if ('' !== $erweiterungen) {
                $kandidaten[] = dirname($erweiterungen).'\\php.exe';
            }
        } else {
            $version = PHP_MAJOR_VERSION.'.'.PHP_MINOR_VERSION;
            $kandidaten[] = PHP_BINDIR.'/php'.$version;
            $kandidaten[] = PHP_BINDIR.'/php';
            $kandidaten[] = '/usr/bin/php'.$version;
            $kandidaten[] = '/usr/bin/php';
        }
        foreach (array_unique(array_filter($kandidaten)) as $pfad) {
            if (is_file($pfad) && (self::isWindows() || is_executable($pfad))) {
                return $pfad;
            }
        }
        return self::searchPath('php');
    }

    /**
     * Startet ein Programm ohne Shell und wartet auf sein Ende
     *
     * Standard- und Fehlerausgabe laufen über temporäre Dateien statt über
     * Pipes: unter Windows lassen sich Pipes eines Kindprozesses nicht
     * nebenläufig lesen, ein gesprächiges Programm bliebe sonst hängen.
     *
     * @param array $argv Programm und Argumente; $argv[0] ist ein Pfad (Platform::bin) oder ein Name im Suchpfad
     * @param array $optionen
     *   cwd      Arbeitsverzeichnis
     *   env      zusätzliche Umgebungsvariablen (Name => Wert; null entfernt eine geerbte)
     *   stdin    Eingabe als Zeichenkette
     *   timeout  Sekunden, 0 = unbegrenzt; bei Überschreitung wird der Prozess beendet
     * @return array
     *   started  false, wenn sich das Programm nicht starten ließ
     *   code     Rückgabewert (-1 nicht gestartet, -2 Zeitüberschreitung)
     *   stdout, stderr   Ausgaben
     *   output   beide Ausgaben hintereinander (entspricht "2>&1" für Fehlermeldungen)
     *   lines    output zeilenweise, wie das zweite Argument von exec()
     */
    public static function run(array $argv, array $optionen = []): array {
        $ergebnis = ['started' => false, 'code' => -1, 'stdout' => '', 'stderr' => '', 'output' => '', 'lines' => []];
        $argv = array_values(array_map('strval', $argv));
        if (!$argv || '' === $argv[0] || !function_exists('proc_open')) {
            return $ergebnis;
        }

        $umgebung = null;
        if (!empty($optionen['env'])) {
            $umgebung = getenv();
            foreach ($optionen['env'] as $name => $wert) {
                if (null === $wert) {
                    unset($umgebung[$name]);
                } else {
                    $umgebung[$name] = (string)$wert;
                }
            }
        }

        $tmp = sys_get_temp_dir();
        $dateiAus = tempnam($tmp, 'osr');
        $dateiFehler = tempnam($tmp, 'osr');
        $dateiEin = null;
        $ein = ['file', self::nullDevice(), 'r'];
        if (isset($optionen['stdin'])) {
            $dateiEin = tempnam($tmp, 'osr');
            file_put_contents($dateiEin, (string)$optionen['stdin']);
            $ein = ['file', $dateiEin, 'r'];
        }

        $prozess = @proc_open(
            $argv,
            [0 => $ein, 1 => ['file', $dateiAus, 'w'], 2 => ['file', $dateiFehler, 'w']],
            $pipes,
            $optionen['cwd'] ?? null,
            $umgebung
        );

        if (is_resource($prozess)) {
            $ergebnis['started'] = true;
            $frist = !empty($optionen['timeout']) ? microtime(true) + (float)$optionen['timeout'] : 0;
            $code = null;
            while (true) {
                $status = proc_get_status($prozess);
                if (!$status['running']) {
                    // Der Rückgabewert steht nur beim ersten Abruf nach dem Ende im Status
                    $code = $status['exitcode'];
                    break;
                }
                if ($frist && microtime(true) > $frist) {
                    proc_terminate($prozess);
                    $code = -2;
                    break;
                }
                usleep(20000);
            }
            $schluss = proc_close($prozess);
            $ergebnis['code'] = (null !== $code && -1 !== $code) ? $code : $schluss;
            if (-2 === $code) {
                $ergebnis['code'] = -2;
            }
        }

        $ergebnis['stdout'] = (string)@file_get_contents($dateiAus);
        $ergebnis['stderr'] = (string)@file_get_contents($dateiFehler);
        foreach (array_filter([$dateiAus, $dateiFehler, $dateiEin]) as $datei) {
            @unlink($datei);
        }
        $ergebnis['output'] = $ergebnis['stdout'].$ergebnis['stderr'];
        $zeilen = preg_split('/\r\n|\n|\r/', rtrim($ergebnis['output'], "\r\n"));
        $ergebnis['lines'] = ('' === $ergebnis['output']) ? [] : $zeilen;
        return $ergebnis;
    }

    /**
     * Zerlegt eine Befehlszeile aus den Einstellungen in Programm und Argumente
     *
     * Für Befehle, die der Benutzer selbst hinterlegt (Druckbefehl "lpr -P Buero").
     * Versteht einfache und doppelte Anführungszeichen; kennt keine Umleitungen
     * und keine Variablen — es wird nie eine Shell gestartet.
     *
     * @param string $zeile Befehlszeile
     * @return array Programm und Argumente
     */
    public static function splitCommand(string $zeile): array {
        preg_match_all('/"([^"]*)"|\'([^\']*)\'|(\S+)/', trim($zeile), $treffer, PREG_SET_ORDER);
        $teile = [];
        foreach ($treffer as $t) {
            if (isset($t[3]) && '' !== $t[3]) {
                $teile[] = $t[3];
            } elseif (isset($t[2]) && '' !== $t[2]) {
                $teile[] = $t[2];
            } else {
                $teile[] = $t[1];
            }
        }
        return $teile;
    }

    /**
     * Führt einen hinterlegten Befehl mit einer Datei als letztem Argument aus
     *
     * Für Druckbefehle aus der Druckerverwaltung. Der Platzhalter {file} im
     * Befehl wird durch die Datei ersetzt; fehlt er, wird sie angehängt (so
     * verhalten sich die vorhandenen lpr-Befehle). Unter Windows ist damit zum
     * Beispiel möglich:
     *   "C:\Program Files\SumatraPDF\SumatraPDF.exe" -print-to "Büro" -silent {file}
     *
     * @param string $befehl Befehlszeile aus den Einstellungen
     * @param string $datei Datei, die gedruckt werden soll
     * @param array $zusatz weitere Argumente vor der Datei (z. B. ['-o', 'raw'])
     * @return array wie self::run()
     */
    public static function runCommandWithFile(string $befehl, string $datei, array $zusatz = []): array {
        $argv = self::splitCommand($befehl);
        if (!$argv) {
            return ['started' => false, 'code' => -1, 'stdout' => '', 'stderr' => '', 'output' => 'Kein Druckbefehl hinterlegt', 'lines' => ['Kein Druckbefehl hinterlegt']];
        }
        $ersetzt = false;
        foreach ($argv as $i => $teil) {
            if (false !== strpos($teil, '{file}')) {
                $argv[$i] = str_replace('{file}', $datei, $teil);
                $ersetzt = true;
            }
        }
        $argv = $ersetzt ? array_merge($argv, $zusatz) : array_merge($argv, $zusatz, [$datei]);
        if (!is_file($argv[0])) {
            $pfad = self::bin($argv[0]);
            if ('' !== $pfad) {
                $argv[0] = $pfad;
            }
        }
        return self::run($argv);
    }

    /**
     * Maskiert ein Argument für eine Windows-Befehlszeile (Regeln von CommandLineToArgvW)
     *
     * @param string $argument
     * @return string
     */
    public static function windowsQuote(string $argument): string {
        if ('' !== $argument && !preg_match('/[\s"]/', $argument)) {
            return $argument;
        }
        // Rückstriche vor einem Anführungszeichen verdoppeln, das Zeichen selbst maskieren
        $argument = preg_replace('/(\\\\*)"/', '$1$1\\"', $argument);
        $argument = preg_replace('/(\\\\+)$/', '$1$1', $argument);
        return '"'.$argument.'"';
    }

    /**
     * Startet ein Programm als eigenen Prozess und kehrt sofort zurück (Windows)
     *
     * PowerShells Start-Process löst den Prozess vom Webserver und liefert die
     * Prozessnummer. Das Skript geht als -EncodedCommand hinüber, damit kein
     * Zeichen der Argumente von cmd.exe gedeutet wird. Start-Process kann beide
     * Ausgaben nicht in dieselbe Datei lenken — die Fehlerausgabe landet in
     * "<ausgabe>.err".
     *
     * @param array $argv Programm und Argumente
     * @param string $verzeichnis Arbeitsverzeichnis
     * @param string $ausgabe Datei für die Standardausgabe
     * @return int Prozessnummer, 0 wenn der Start misslang
     */
    public static function startDetachedWindows(array $argv, string $verzeichnis, string $ausgabe): int {
        $ps = fn(string $s): string => "'".str_replace("'", "''", $s)."'";
        $programm = array_shift($argv);
        $argumente = implode(' ', array_map([self::class, 'windowsQuote'], array_map('strval', $argv)));

        $skript = '$ErrorActionPreference = "Stop"; '
            .'$p = Start-Process -FilePath '.$ps($programm)
            .('' !== $argumente ? ' -ArgumentList '.$ps($argumente) : '')
            .' -WorkingDirectory '.$ps($verzeichnis)
            .' -WindowStyle Hidden'
            .' -RedirectStandardOutput '.$ps($ausgabe)
            .' -RedirectStandardError '.$ps($ausgabe.'.err')
            .' -PassThru; [Console]::Out.Write($p.Id)';

        $powershell = (getenv('SystemRoot') ?: 'C:\\Windows').'\\System32\\WindowsPowerShell\\v1.0\\powershell.exe';
        $lauf = self::run([
            $powershell, '-NoProfile', '-NonInteractive', '-ExecutionPolicy', 'Bypass',
            '-EncodedCommand', base64_encode(mb_convert_encoding($skript, 'UTF-16LE', 'UTF-8')),
        ], ['timeout' => 30]);

        return (0 === $lauf['code']) ? (int)trim($lauf['stdout']) : 0;
    }

    /**
     * Läuft ein Prozess mit dieser Nummer noch?
     *
     * @param int $pid Prozessnummer
     * @return bool
     */
    public static function processRunning(int $pid): bool {
        if ($pid <= 0) {
            return false;
        }
        if (self::isWindows()) {
            $lauf = self::run(['tasklist', '/FI', 'PID eq '.$pid, '/FO', 'CSV', '/NH'], ['timeout' => 15]);
            return false !== strpos($lauf['stdout'], '"'.$pid.'"');
        }
        if (function_exists('posix_kill')) {
            return @posix_kill($pid, 0);
        }
        return is_dir('/proc/'.$pid);
    }

    /**
     * Persönliches Verzeichnis des Benutzers, dem die Installation gehört
     *
     * @param string $installation Wurzel der Installation
     * @return string Verzeichnis, leer wenn es sich nicht ermitteln lässt
     */
    public static function ownerHome(string $installation): string {
        if (self::isWindows()) {
            return (string)(getenv('USERPROFILE') ?: '');
        }
        if (function_exists('posix_getpwuid')) {
            $eintrag = @posix_getpwuid((int)@fileowner($installation));
            return (string)($eintrag['dir'] ?? '');
        }
        return '';
    }

    /**
     * Sichert eine Datenbank mit pg_dump in eine gzip-Datei
     *
     * Ersetzt "pg_dump … | gzip > datei": pg_dump schreibt in eine Zwischendatei,
     * gepackt wird in PHP. Anders als bei der Shell-Pipe fällt ein Fehler von
     * pg_dump damit auf (dort zählte nur der Rückgabewert von gzip).
     *
     * @param array $zugang host, port, user, pass, dbname
     * @param string $ziel Zieldatei (.sql.gz)
     * @return array code (0 = Erfolg), lines (Meldungen)
     */
    public static function pgDumpGz(array $zugang, string $ziel): array {
        $roh = $ziel.'.tmp.sql';
        $lauf = self::run([
            self::bin('pg_dump') ?: 'pg_dump',
            '-h', (string)$zugang['host'], '-p', (string)$zugang['port'], '-U', (string)$zugang['user'],
            '-d', (string)$zugang['dbname'], '-f', $roh,
        ], ['env' => ['PGPASSWORD' => (string)$zugang['pass']]]);

        if (0 !== $lauf['code'] || !is_file($roh)) {
            @unlink($roh);
            return ['code' => 0 !== $lauf['code'] ? $lauf['code'] : 1, 'lines' => $lauf['lines'] ?: ['pg_dump ließ sich nicht starten']];
        }

        $ein = fopen($roh, 'rb');
        $aus = gzopen($ziel, 'wb6');
        $ok = false !== $ein && false !== $aus;
        while ($ok && !feof($ein)) {
            $block = fread($ein, 1 << 20);
            if (false === $block || false === gzwrite($aus, $block)) {
                // gzwrite liefert bei leerem Block 0, nicht false
                $ok = false;
            }
        }
        if (false !== $ein) fclose($ein);
        if (false !== $aus) gzclose($aus);
        @unlink($roh);

        return $ok ? ['code' => 0, 'lines' => $lauf['lines']] : ['code' => 1, 'lines' => ['Die Sicherung ließ sich nicht packen: '.$ziel]];
    }

    /**
     * Führt psql aus — mit SQL-Befehlen (-c) und/oder einer Datei (-f)
     *
     * Eine .gz-Datei wird vorher in PHP entpackt (ersetzt "gunzip -c … | psql").
     *
     * @param array $zugang host, port, user, pass, dbname
     * @param array $optionen
     *   commands  SQL-Befehle, je einer pro -c
     *   file      SQL-Datei, auch .gz
     *   args      weitere Argumente für psql (z. B. ['-X', '-q', '-v', 'ON_ERROR_STOP=1', '--single-transaction'])
     * @return array wie self::run()
     */
    public static function psql(array $zugang, array $optionen): array {
        $argv = [
            self::bin('psql') ?: 'psql',
            '-h', (string)$zugang['host'], '-p', (string)$zugang['port'], '-U', (string)$zugang['user'],
            '-d', (string)$zugang['dbname'],
        ];
        $argv = array_merge($argv, $optionen['args'] ?? []);
        foreach ($optionen['commands'] ?? [] as $befehl) {
            $argv[] = '-c';
            $argv[] = $befehl;
        }

        $entpackt = null;
        $datei = $optionen['file'] ?? null;
        if (null !== $datei) {
            if ('.gz' === strtolower(substr($datei, -3))) {
                $entpackt = tempnam(sys_get_temp_dir(), 'osq');
                $ein = gzopen($datei, 'rb');
                $aus = fopen($entpackt, 'wb');
                $ok = false !== $ein && false !== $aus;
                while ($ok && !gzeof($ein)) {
                    $block = gzread($ein, 1 << 20);
                    if (false === $block || false === fwrite($aus, $block)) {
                        $ok = false;
                    }
                }
                if (false !== $ein) gzclose($ein);
                if (false !== $aus) fclose($aus);
                if (!$ok) {
                    @unlink($entpackt);
                    return ['started' => false, 'code' => 1, 'stdout' => '', 'stderr' => '', 'output' => 'Die Datei ließ sich nicht entpacken', 'lines' => ['Die Datei ließ sich nicht entpacken: '.$datei]];
                }
                $datei = $entpackt;
            }
            $argv[] = '-f';
            $argv[] = $datei;
        }

        $lauf = self::run($argv, ['env' => ['PGPASSWORD' => (string)$zugang['pass']]]);
        if (null !== $entpackt) {
            @unlink($entpackt);
        }
        return $lauf;
    }

    /**
     * Grundumgebung für Prozesse, die mit einer eigenen, knappen Umgebung starten
     *
     * Unter Linux genügt PATH. Unter Windows laufen Programme ohne SystemRoot,
     * TEMP und Verwandte nicht (Netzwerk, Zufallszahlen und temporäre Dateien
     * hängen daran) — diese Variablen werden aus der eigenen Umgebung übernommen.
     *
     * @param array $pfade zusätzliche Verzeichnisse für PATH (z. B. das des gestarteten Programms)
     * @return array Name => Wert
     */
    public static function baseEnv(array $pfade = []): array {
        if (!self::isWindows()) {
            return ['PATH' => implode(':', array_merge($pfade, ['/usr/local/bin', '/usr/bin', '/bin']))];
        }
        $umgebung = [];
        foreach (['SystemRoot', 'SystemDrive', 'windir', 'ComSpec', 'PATHEXT', 'TEMP', 'TMP', 'USERPROFILE',
                  'APPDATA', 'LOCALAPPDATA', 'ProgramData', 'ProgramFiles', 'NUMBER_OF_PROCESSORS'] as $name) {
            $wert = getenv($name);
            if (false !== $wert && '' !== $wert) {
                $umgebung[$name] = $wert;
            }
        }
        $system = ($umgebung['SystemRoot'] ?? 'C:\\Windows').'\\System32';
        $umgebung['PATH'] = implode(';', array_merge($pfade, [$system]));
        return $umgebung;
    }
}
