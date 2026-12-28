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
    public static function info(bool $frisch = false): array {
        $mode = self::mode();
        $installiert = self::installedVersion();
        $datei = self::stateDir().'/available.json';

        $merk = json_decode((string)@file_get_contents($datei), true);
        $gueltig = is_array($merk)
            && ($merk['mode'] ?? '') === $mode
            && ($merk['installed'] ?? null) === $installiert
            && (time() - (int)($merk['checked'] ?? 0)) < self::CACHE_SECONDS;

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
    resultInfo(true, '', $info);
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
