<?php
// backend/api/update/software.php

/**
 * Programm-Update über die Oberfläche (Knopf „Update“ der Systemaktualisierung)
 *
 * Zwei Arten von Installationen:
 *
 *   git      Die Installation ist ein Git-Arbeitsbaum (install/install.sh,
 *            git clone). Das Update stellt ihn auf den neuesten Versions-Tag
 *            und baut neu — das erledigt tools/oserp-update.sh unter dem
 *            Besitzer der Installation. Der Webserver stößt nur an: Er legt
 *            backend/tmp/update/request ab, die systemd-Einheit
 *            install/oserp-update.path startet daraufhin das Skript. Gehört die
 *            Installation dem Benutzer des Webservers selbst, startet er das
 *            Skript direkt.
 *
 *   package  Die Installation stammt aus einem Paket (DEB, Windows-Setup).
 *            Dort gibt es weder .git noch Bauwerkzeuge, und die Programmdateien
 *            gehören root bzw. dem Administrator. Ein Update ist die
 *            Installation des neueren Pakets; die Oberfläche zeigt die neue
 *            Version und den Weg zum Download.
 *
 * Versions-Tags (125, 126, …) setzt nur "tools/fix-ws.sh -v".
 *
 * Automatik (nur Git-Installationen, einzuschalten in der Systemaktualisierung):
 * Die Einstellungen stehen in backend/tmp/update/settings.json — eine Datei und
 * kein Datenbankfeld, weil das Update-Skript sie ohne Datenbank lesen muss. Der
 * Zeitgeber install/oserp-update-auto.timer ruft stündlich
 * "tools/oserp-update.sh --auto"; das Skript prüft Uhrzeit und Wartezeit selbst.
 * Den Menü-Hinweis „neue Version“ speist softwareUpdateHint().
 *
 * Die Hilfen stehen als statische Methoden in einer Klasse, weil der
 * Dispatcher (api.call.php) jede Top-Level-Funktion als Aktion aufrufbar macht.
 */

require_once __DIR__.'/../lib/platform.php';

class SoftwareUpdate {

    /** Öffentliches Repository — zum Abfragen der Tags genügt lesender Zugriff */
    const REPO_URL = 'https://github.com/Ciatronical/opensource-erp.git';
    const RELEASE_API = 'https://api.github.com/repos/Ciatronical/opensource-erp/releases/latest';
    const CHANGELOG_URL = 'https://raw.githubusercontent.com/Ciatronical/opensource-erp/%s/changelog.json';
    const DOWNLOAD_URL = 'https://opensourceerp.dev/download/';

    /** So lange gilt eine abgefragte neueste Version (Sekunden) */
    const CACHE_SECONDS = 600;
    /** So lange darf ein Auftrag unangenommen liegen, bevor der Läufer als fehlend gilt */
    const RUNNER_WAIT_SECONDS = 20;
    /** So lange gilt die neueste Version für den Hinweis im Menü (Sekunden) */
    const HINT_CACHE_SECONDS = 21600;
    /** Meldet sich der Zeitgeber so lange nicht, gilt er als nicht eingerichtet (Sekunden) */
    const TIMER_SILENT_SECONDS = 7500;
    /** Vorgaben der Automatik: aus, 3 Uhr nachts, Versionen erst nach 3 Tagen */
    const AUTO_DEFAULTS = ['auto' => false, 'hour' => 3, 'delay_days' => 3];
    /** Wählbare Wartezeiten in Tagen */
    const DELAY_CHOICES = [0, 1, 3, 7, 14];

    public static function root(): string {
        return dirname(__DIR__, 3);
    }

    public static function stateDir(): string {
        $verzeichnis = self::root().'/backend/tmp/update';
        if (!is_dir($verzeichnis)) {
            @mkdir($verzeichnis, 0777, true);
            @chmod($verzeichnis, 0777);
        }
        return $verzeichnis;
    }

    /**
     * Art der Installation: 'git' oder 'package'
     */
    public static function mode(): string {
        if (Platform::isWindows()) {
            return 'package';
        }
        $root = self::root();
        return (is_dir($root.'/.git') && is_file($root.'/tools/oserp-update.sh')) ? 'git' : 'package';
    }

    public static function installedVersion(): ?int {
        $inhalt = json_decode((string)@file_get_contents(self::root().'/version.json'), true);
        return isset($inhalt['version']) && is_int($inhalt['version']) ? $inhalt['version'] : null;
    }

    /**
     * Holt eine Adresse per HTTPS
     *
     * @return string|null Inhalt, null bei Fehler
     */
    public static function fetch(string $url): ?string {
        if (!function_exists('curl_init')) {
            return null;
        }
        $ch = curl_init($url);
        curl_setopt_array($ch, [
            CURLOPT_RETURNTRANSFER => true,
            CURLOPT_FOLLOWLOCATION => true,
            CURLOPT_CONNECTTIMEOUT => 6,
            CURLOPT_TIMEOUT => 12,
            CURLOPT_USERAGENT => 'OpensourceERP',
            CURLOPT_HTTPHEADER => ['Accept: application/json, text/plain'],
        ]);
        $inhalt = curl_exec($ch);
        $code = (int)curl_getinfo($ch, CURLINFO_HTTP_CODE);
        curl_close($ch);
        return (false !== $inhalt && 200 === $code) ? (string)$inhalt : null;
    }

    /**
     * Neueste Version: bei Git der höchste Versions-Tag, bei Paketen das
     * neueste Release (nur dafür gibt es Pakete)
     *
     * @return int|null null, wenn sie sich nicht abfragen ließ
     */
    public static function queryNewest(string $mode): ?int {
        if ('git' === $mode) {
            // ls-remote braucht keinen Arbeitsbaum und fasst die Installation nicht an
            $lauf = Platform::run(
                ['git', 'ls-remote', '--tags', '--refs', self::REPO_URL],
                ['timeout' => 20, 'env' => ['GIT_TERMINAL_PROMPT' => '0']]
            );
            if (0 !== $lauf['code']) {
                return null;
            }
            $hoechste = null;
            foreach ($lauf['lines'] as $zeile) {
                if (preg_match('#refs/tags/(\d+)$#', $zeile, $treffer)) {
                    $hoechste = max((int)$treffer[1], (int)$hoechste);
                }
            }
            return $hoechste;
        }
        $release = json_decode((string)self::fetch(self::RELEASE_API), true);
        $name = (string)($release['tag_name'] ?? '');
        return preg_match('/^\d+$/', $name) ? (int)$name : null;
    }

    /**
     * Änderungen der Versionen nach der installierten, aus changelog.json der neuesten
     *
     * @return array Einträge {version, date, changes[]}, neueste zuerst
     */
    public static function queryChanges(int $neueste, ?int $installiert): array {
        $liste = json_decode((string)self::fetch(sprintf(self::CHANGELOG_URL, $neueste)), true);
        if (!is_array($liste)) {
            return [];
        }
        $neu = [];
        foreach ($liste as $eintrag) {
            $version = $eintrag['version'] ?? null;
            if (is_int($version) && $version <= $neueste && (null === $installiert || $version > $installiert)
                && is_array($eintrag['changes'] ?? null)) {
                $neu[] = [
                    'version' => $version,
                    'date' => (string)($eintrag['date'] ?? ''),
                    'changes' => array_values(array_map('strval', $eintrag['changes'])),
                ];
            }
        }
        return array_slice($neu, 0, 10);
    }

    /**
     * Stand der Installation und neueste Version (mit Zwischenspeicher)
     */
    public static function info(bool $frisch = false, int $hoechstalter = self::CACHE_SECONDS): array {
        $mode = self::mode();
        $installiert = self::installedVersion();
        $datei = self::stateDir().'/available.json';

        $merk = json_decode((string)@file_get_contents($datei), true);
        $gueltig = is_array($merk)
            && ($merk['mode'] ?? '') === $mode
            && ($merk['installed'] ?? null) === $installiert
            && (time() - (int)($merk['checked'] ?? 0)) < $hoechstalter;

        if ($frisch || !$gueltig) {
            $neueste = self::queryNewest($mode);
            $merk = [
                'mode' => $mode,
                'installed' => $installiert,
                'available' => $neueste,
                'changes' => (null !== $neueste && (null === $installiert || $neueste > $installiert))
                    ? self::queryChanges($neueste, $installiert) : [],
                'checked' => time(),
            ];
            // Eine misslungene Abfrage nicht merken — der nächste Aufruf versucht es erneut
            if (null !== $neueste) {
                @file_put_contents($datei, json_encode($merk), LOCK_EX);
                @chmod($datei, 0666);
            }
        }

        $neueste = $merk['available'] ?? null;
        return [
            'mode' => $mode,
            'installed' => $installiert,
            'available' => $neueste,
            'update_available' => null !== $neueste && null !== $installiert && $neueste > $installiert,
            'changes' => $merk['changes'] ?? [],
            'download_url' => self::DOWNLOAD_URL,
            'status' => self::status(),
        ];
    }

    /**
     * Einstellungen der Automatik
     *
     * @return array{auto: bool, hour: int, delay_days: int}
     */
    public static function settings(): array {
        $inhalt = json_decode((string)@file_get_contents(self::stateDir().'/settings.json'), true);
        $werte = self::AUTO_DEFAULTS;
        if (is_array($inhalt)) {
            $werte['auto'] = !empty($inhalt['auto']);
            if (isset($inhalt['hour']) && is_int($inhalt['hour']) && $inhalt['hour'] >= 0 && $inhalt['hour'] <= 23) {
                $werte['hour'] = $inhalt['hour'];
            }
            if (isset($inhalt['delay_days']) && in_array($inhalt['delay_days'], self::DELAY_CHOICES, true)) {
                $werte['delay_days'] = $inhalt['delay_days'];
            }
        }
        return $werte;
    }

    /**
     * Speichert die Einstellungen der Automatik
     *
     * Die Datei schreibt immer der Webserver; das Update-Skript liest an ihrem
     * Besitzer ab, unter welchem Benutzer es die Datenbanken aktualisieren muss.
     *
     * @throws ApiError
     */
    public static function saveSettings(array $data): array {
        $werte = self::settings();
        if (array_key_exists('auto', $data)) {
            $werte['auto'] = !empty($data['auto']);
        }
        if (isset($data['hour']) && is_numeric($data['hour']) && (int)$data['hour'] >= 0 && (int)$data['hour'] <= 23) {
            $werte['hour'] = (int)$data['hour'];
        }
        if (isset($data['delay_days']) && is_numeric($data['delay_days']) && in_array((int)$data['delay_days'], self::DELAY_CHOICES, true)) {
            $werte['delay_days'] = (int)$data['delay_days'];
        }
        if ($werte['auto'] && 'git' !== self::mode()) {
            throw new ApiError('SOFTWARE_UPDATE_PACKAGE', 'Diese Installation stammt aus einem Paket und wird über das neue Paket aktualisiert.');
        }
        $datei = self::stateDir().'/settings.json';
        // Eine Zeile je Wert: das Update-Skript liest die Datei mit grep
        $text = "{\n\"auto\": ".($werte['auto'] ? 'true' : 'false').",\n\"hour\": ".$werte['hour'].",\n\"delay_days\": ".$werte['delay_days']."\n}\n";
        if (false === @file_put_contents($datei, $text, LOCK_EX)) {
            throw new ApiError('SOFTWARE_UPDATE_FAILED', 'Die Einstellungen ließen sich nicht speichern (backend/tmp/update nicht beschreibbar).');
        }
        @chmod($datei, 0664);
        return $werte;
    }

    /**
     * Läuft der Zeitgeber der Automatik? Er meldet sich bei jedem Aufruf über
     * die Datei auto.seen.
     */
    public static function timerActive(): bool {
        $gesehen = (int)@filemtime(self::stateDir().'/auto.seen');
        return $gesehen > 0 && (time() - $gesehen) < self::TIMER_SILENT_SECONDS;
    }

    /**
     * Ergebnis des letzten automatischen Laufs, solange es niemand bestätigt hat
     *
     * @return array|null {state: done|failed, from, to, code, message, finished}
     */
    public static function autoResult(): ?array {
        $stand = self::status();
        if ('auto' !== ($stand['trigger'] ?? '') || !in_array($stand['state'] ?? '', ['done', 'failed'], true)) {
            return null;
        }
        $lauf = (int)($stand['started'] ?? 0);
        if ($lauf === (int)trim((string)@file_get_contents(self::stateDir().'/auto.ack'))) {
            return null;
        }
        return [
            'state' => $stand['state'],
            'from' => $stand['from'] ?? null,
            'to' => $stand['to'] ?? null,
            'code' => (string)($stand['code'] ?? ''),
            'message' => (string)($stand['message'] ?? ''),
            'finished' => (int)($stand['updated'] ?? 0),
        ];
    }

    /**
     * Bestätigt das Ergebnis des letzten automatischen Laufs — der Hinweis verschwindet
     */
    public static function acknowledge(): void {
        $stand = self::status();
        $datei = self::stateDir().'/auto.ack';
        @file_put_contents($datei, (int)($stand['started'] ?? 0)."\n");
        @chmod($datei, 0666);
    }

    /**
     * Angaben zur Automatik für die Ansicht
     */
    public static function autoInfo(): array {
        return [
            'supported' => 'git' === self::mode(),
            'settings' => self::settings(),
            'delay_choices' => self::DELAY_CHOICES,
            'timer_active' => self::timerActive(),
            'result' => self::autoResult(),
        ];
    }

    /**
     * Stand eines laufenden oder des letzten Laufs
     *
     * state: idle | waiting | running | done | failed
     */
    public static function status(bool $mitProtokoll = false): array {
        $verzeichnis = self::stateDir();
        $auftrag = $verzeichnis.'/request';
        $stand = json_decode((string)@file_get_contents($verzeichnis.'/status.json'), true);
        if (!is_array($stand)) {
            $stand = ['state' => 'idle', 'step' => '', 'code' => '', 'message' => ''];
        }

        if (is_file($auftrag)) {
            // Auftrag liegt noch: der Läufer hat ihn nicht angenommen
            $alter = time() - (int)@filemtime($auftrag);
            if ($alter > self::RUNNER_WAIT_SECONDS) {
                @unlink($auftrag);
                $stand = ['state' => 'failed', 'step' => 'waiting', 'code' => 'NO_RUNNER', 'message' => ''];
                @unlink($verzeichnis.'/status.json');
                @file_put_contents($verzeichnis.'/status.json', json_encode($stand));
                @chmod($verzeichnis.'/status.json', 0666);
            } else {
                $stand = ['state' => 'waiting', 'step' => 'waiting', 'code' => '', 'message' => ''];
            }
        } elseif ('running' === ($stand['state'] ?? '') && (time() - (int)($stand['updated'] ?? 0)) > 1800) {
            // Seit einer halben Stunde keine Meldung: der Lauf ist abgerissen
            $stand['state'] = 'failed';
            $stand['code'] = 'STALLED';
        }

        if ($mitProtokoll) {
            $zeilen = @file($verzeichnis.'/update.log', FILE_IGNORE_NEW_LINES);
            $stand['log'] = is_array($zeilen) ? implode("\n", array_slice($zeilen, -40)) : '';
        }
        return $stand;
    }

    /**
     * Stößt das Update an
     *
     * @return array Stand wie status()
     * @throws ApiError
     */
    public static function start(): array {
        if ('git' !== self::mode()) {
            throw new ApiError('SOFTWARE_UPDATE_PACKAGE', 'Diese Installation stammt aus einem Paket und wird über das neue Paket aktualisiert.');
        }
        $verzeichnis = self::stateDir();
        $stand = self::status();
        if (in_array($stand['state'], ['waiting', 'running'], true)) {
            return $stand;
        }

        $neu = ['state' => 'waiting', 'step' => 'waiting', 'code' => '', 'message' => ''];
        // Die Datei gehört nach einem Lauf dem Besitzer der Installation — erst löschen
        @unlink($verzeichnis.'/status.json');
        @file_put_contents($verzeichnis.'/status.json', json_encode($neu));
        @chmod($verzeichnis.'/status.json', 0666);
        if (false === @file_put_contents($verzeichnis.'/request', date('c')."\n")) {
            throw new ApiError('SOFTWARE_UPDATE_FAILED', 'Der Update-Auftrag ließ sich nicht ablegen (backend/tmp/update nicht beschreibbar).');
        }
        @chmod($verzeichnis.'/request', 0666);
        @unlink($verzeichnis.'/available.json');

        // Gehört die Installation dem Benutzer dieses Prozesses, braucht es keinen
        // Umweg über systemd: das Skript startet abgelöst und nimmt den Auftrag an.
        $root = self::root();
        if (function_exists('posix_geteuid') && posix_geteuid() === @fileowner($root.'/.git')) {
            Platform::run(['setsid', '-f', 'bash', $root.'/tools/oserp-update.sh'], ['cwd' => $root, 'timeout' => 10]);
        }
        return $neu;
    }

    /**
     * Darf der angemeldete Benutzer das Programm aktualisieren?
     */
    public static function isAdmin(): bool {
        $auth = DbhAuth::begin();
        return isSystemAdmin((int)$auth->getUserId(), (string)$auth->getLogin());
    }
}

/**
 * Installierte und neueste Programmversion
 *
 * POST /api/update/  { "action": "softwareUpdateInfo", "refresh": true }
 */
function softwareUpdateInfo($data) {
    $info = SoftwareUpdate::info(!empty($data['refresh']));
    $info['may_update'] = SoftwareUpdate::isAdmin();
    $info['auto'] = SoftwareUpdate::autoInfo();
    resultInfo(true, '', $info);
}

/**
 * Hinweis für das Systemmenü: gibt es eine neuere Version, und wie ging der
 * letzte automatische Lauf aus? Fragt die neueste Version höchstens alle sechs
 * Stunden ab, damit das Menü nichts kostet.
 *
 * POST /api/update/  { "action": "softwareUpdateHint" }
 *
 * @testdata {}
 */
function softwareUpdateHint($data) {
    $info = SoftwareUpdate::info(false, SoftwareUpdate::HINT_CACHE_SECONDS);
    $admin = SoftwareUpdate::isAdmin();
    resultInfo(true, '', [
        'mode' => $info['mode'],
        'installed' => $info['installed'],
        'available' => $info['available'],
        'update_available' => $info['update_available'],
        'may_update' => $admin,
        // Wie die Nacht ausging, geht nur den Administrator etwas an
        'auto_result' => $admin ? SoftwareUpdate::autoResult() : null,
    ]);
}

/**
 * Speichert die Einstellungen der Automatik (nur Systemadministratoren)
 *
 * POST /api/update/  { "action": "softwareUpdateSettings", "auto": true, "hour": 3, "delay_days": 3 }
 *
 * @param bool $data['auto'] Automatik ein oder aus
 * @param int $data['hour'] Stunde des Laufs, 0 bis 23
 * @param int $data['delay_days'] Wartezeit nach der Veröffentlichung: 0, 1, 3, 7 oder 14 Tage
 * @testdata {"auto": false, "hour": 3, "delay_days": 3}
 */
function softwareUpdateSettings($data) {
    if (!SoftwareUpdate::isAdmin()) {
        throw new ApiError('NO_PERMISSION', 'Das Programm-Update steht nur Systemadministratoren offen.');
    }
    SoftwareUpdate::saveSettings($data);
    writeLog('Automatisches Programm-Update eingestellt von '.DbhAuth::begin()->getLogin().': '.json_encode(SoftwareUpdate::settings()), true, DLOG_INF);
    resultInfo(true, '', SoftwareUpdate::autoInfo());
}

/**
 * Bestätigt das Ergebnis des letzten automatischen Laufs (nur Systemadministratoren)
 *
 * POST /api/update/  { "action": "softwareUpdateAck" }
 *
 * @testdata {}
 */
function softwareUpdateAck($data) {
    if (!SoftwareUpdate::isAdmin()) {
        throw new ApiError('NO_PERMISSION', 'Das Programm-Update steht nur Systemadministratoren offen.');
    }
    SoftwareUpdate::acknowledge();
    resultInfo(true, '', SoftwareUpdate::autoInfo());
}

/**
 * Startet das Programm-Update (nur Systemadministratoren, nur Git-Installationen)
 *
 * POST /api/update/  { "action": "softwareUpdateStart" }
 */
function softwareUpdateStart($data) {
    if (!SoftwareUpdate::isAdmin()) {
        throw new ApiError('NO_PERMISSION', 'Das Programm-Update steht nur Systemadministratoren offen.');
    }
    writeLog('Programm-Update angestoßen von '.DbhAuth::begin()->getLogin(), true, DLOG_INF);
    resultInfo(true, '', SoftwareUpdate::start());
}

/**
 * Stand des laufenden Programm-Updates
 *
 * POST /api/update/  { "action": "softwareUpdateStatus" }
 */
function softwareUpdateStatus($data) {
    resultInfo(true, '', SoftwareUpdate::status(SoftwareUpdate::isAdmin()));
}
