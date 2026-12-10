<?php
// backend/tests/immo/bootstrap.php

/**
 * Wegwerf-Datenbank für Tests der Erweiterung "immo" (Immoabrechnung)
 *
 * Legt eine eigene Datenbank an (nie eine Mandanten-Datenbank), füllt sie mit einer Kopie von
 * Struktur und Daten der Vorlage (Standard: "vermietung") und spielt backend/upstall/immo/company_schema.sql
 * über denselben Upstall-Code ein wie ein echtes Update (updateDatabaseSchema, zweimal; die Zeiten werden
 * gemessen, bei Fehlern bricht der Aufruf ab).
 *
 * Umgebungsvariablen:
 *   IMMO_TEST_DB        Name der Test-Datenbank (Standard oserp_immo_test; muss mit oserp_immo_ beginnen)
 *   IMMO_TEST_TEMPLATE  Vorlage, deren Struktur und Daten kopiert werden (Standard vermietung)
 */

$apiDir = dirname(__DIR__, 2).'/api';
require_once $apiDir.'/error.php';
require_once $apiDir.'/config.php';
require_once $apiDir.'/logging.php';
require_once $apiDir.'/password.php';
require_once $apiDir.'/database.php';
require_once $apiDir.'/lib/ai_model.php';
require_once $apiDir.'/lib/extensions.php';
require_once $apiDir.'/lib/upstall.php';
require_once $apiDir.'/update/update.php';

class ImmoTestDb {

    /** @return string Name der Test-Datenbank (geprüft) */
    public static function name(): string {
        $name = getenv('IMMO_TEST_DB') ?: 'oserp_immo_test';
        if (strpos($name, 'oserp_immo_') !== 0 || !preg_match('/^[a-z0-9_]+$/', $name)) {
            fwrite(STDERR, "Abbruch: Testdatenbanken heissen oserp_immo_* (gefordert: $name)\n");
            exit(2);
        }
        return $name;
    }

    /** @return string Name der Vorlagen-Datenbank */
    public static function template(): string {
        $tpl = getenv('IMMO_TEST_TEMPLATE') ?: 'vermietung';
        if (!preg_match('/^[A-Za-z0-9_\-]+$/', $tpl)) {
            fwrite(STDERR, "Abbruch: ungültiger Vorlagenname\n");
            exit(2);
        }
        return $tpl;
    }

    /** @return string Pfad der company_schema.sql der Erweiterung */
    public static function schemaFile(): string {
        // IMMO_TEST_SCHEMA: eigene Baudatei (build.py --out), damit mehrere Arbeitspakete
        // gleichzeitig bauen und testen können, ohne sich die company_schema.sql zu teilen
        $eigene = getenv('IMMO_TEST_SCHEMA');
        if ($eigene !== false && $eigene !== '') {
            if (!is_file($eigene)) {
                fwrite(STDERR, "IMMO_TEST_SCHEMA zeigt auf keine Datei: {$eigene}\n");
                exit(2);
            }
            return $eigene;
        }
        return dirname(__DIR__, 2).'/upstall/immo/company_schema.sql';
    }

    /** Umgebung für psql/pg_dump (Passwort nie auf der Kommandozeile) */
    public static function pgEnv(): array {
        return array_merge($_ENV, getenv(), ['PGPASSWORD' => DB_AUTH_PASS]);
    }

    /** Gemeinsame psql-Argumente (Host, Port, Benutzer) */
    public static function pgArgs(): string {
        return '-h '.escapeshellarg(DB_HOST).' -p '.escapeshellarg((string)DB_PORT).' -U '.escapeshellarg(DB_AUTH_USER);
    }

    /** Führt ein Shell-Kommando mit PGPASSWORD aus, liefert [exitcode, stdout, stderr] */
    public static function sh(string $cmd): array {
        $p = proc_open(['bash', '-o', 'pipefail', '-c', $cmd], [1 => ['pipe', 'w'], 2 => ['pipe', 'w']], $pipes, null, self::pgEnv());
        $out = stream_get_contents($pipes[1]);
        $err = stream_get_contents($pipes[2]);
        fclose($pipes[1]);
        fclose($pipes[2]);
        return [proc_close($p), $out, $err];
    }

    /** Verbindung auf die Wartungsdatenbank "postgres" */
    private static function admin() {
        return connectPDO(DB_HOST, DB_PORT, 'postgres', DB_AUTH_USER, DB_AUTH_PASS);
    }

    /** Verbindung auf die Test-Datenbank */
    public static function connect(?string $name = null) {
        return new ApiDatabase(connectPDO(DB_HOST, DB_PORT, $name ?: self::name(), DB_AUTH_USER, DB_AUTH_PASS));
    }

    /**
     * Legt die Datenbank neu an und füllt sie mit Struktur und Daten der Vorlage
     *
     * @param string|null $name   Datenbankname (muss mit oserp_immo_ beginnen)
     * @param bool        $fresh  true = vorhandene Datenbank vorher löschen
     * @return bool true, wenn neu angelegt wurde
     */
    public static function create(?string $name = null, bool $fresh = true): bool {
        $name = $name ?: self::name();
        if (strpos($name, 'oserp_immo_') !== 0 || !preg_match('/^[a-z0-9_]+$/', $name)) {
            throw new RuntimeException('Testdatenbanken heissen oserp_immo_*');
        }
        $admin = self::admin();
        $exists = (bool)$admin->query("SELECT 1 FROM pg_database WHERE datname = '$name'")->fetchColumn();
        if ($exists && !$fresh) return false;
        if ($exists) $admin->exec("DROP DATABASE \"$name\" WITH (FORCE)");
        $admin->exec("CREATE DATABASE \"$name\"");
        $tpl = self::template();
        $a = self::pgArgs();
        // Tabellen der Immoabrechnung der Vorlage (echter Bestand) werden gar nicht erst kopiert
        [$rc, , $err] = self::sh("pg_dump $a -T 'public.*_immo' ".escapeshellarg($tpl)." | psql $a -q -d ".escapeshellarg($name).' -o /dev/null');
        if ($rc !== 0 && stripos($err, 'ERROR') !== false) {
            // Warnungen beim Zurückspielen (z. B. Rollen) sind unkritisch, harte Fehler nicht
            fwrite(STDERR, "Hinweis beim Kopieren der Vorlage:\n".substr($err, 0, 600)."\n");
        }
        self::stripImmo($name);
        return true;
    }

    /**
     * Entfernt alle Objekte der Immoabrechnung aus einer frisch kopierten Test-Datenbank
     *
     * Die Vorlage ist ein echter Mandant. Ist die Erweiterung dort schon eingespielt, brächte die Kopie
     * dessen Bestand (Eigentümer, Mieter, Rechtezuordnungen) mit: die Tests liefen dann nicht mehr gegen
     * ein leeres Modul und echte Personendaten lägen in Wegwerf-Datenbanken. Deshalb beginnt jede
     * Test-Datenbank ohne Tabellen, Sichten, Sequenzen und Funktionen der Erweiterung.
     *
     * @param string $name Test-Datenbank (nur oserp_immo_*)
     */
    public static function stripImmo(string $name): void {
        if (strpos($name, 'oserp_immo_') !== 0 || !preg_match('/^[a-z0-9_]+$/', $name)) {
            throw new RuntimeException('Bereinigt werden nur Datenbanken oserp_immo_*');
        }
        // In kleinen Portionen: ein einziger Block bräuchte für rund 3000 Objekte mehr Sperren, als eine Transaktion halten darf
        $pdo = connectPDO(DB_HOST, DB_PORT, $name, DB_AUTH_USER, DB_AUTH_PASS);
        $lists = [
            "SELECT format('DROP %s IF EXISTS %s CASCADE', CASE c.relkind WHEN 'm' THEN 'MATERIALIZED VIEW' ELSE 'VIEW' END, c.oid::regclass)
               FROM pg_class c JOIN pg_namespace n ON n.oid = c.relnamespace
              WHERE n.nspname = 'public' AND c.relkind IN ('v', 'm') AND c.relname ~ '_immo$'",
            "SELECT format('DROP TABLE IF EXISTS %s CASCADE', c.oid::regclass)
               FROM pg_class c JOIN pg_namespace n ON n.oid = c.relnamespace
              WHERE n.nspname = 'public' AND c.relkind IN ('r', 'p') AND c.relname ~ '_immo$'",
            "SELECT format('DROP SEQUENCE IF EXISTS %s CASCADE', c.oid::regclass)
               FROM pg_class c JOIN pg_namespace n ON n.oid = c.relnamespace
              WHERE n.nspname = 'public' AND c.relkind = 'S' AND c.relname ~ '_immo_'",
            "SELECT format('DROP %s IF EXISTS %s CASCADE', CASE p.prokind WHEN 'p' THEN 'PROCEDURE' WHEN 'a' THEN 'AGGREGATE' ELSE 'FUNCTION' END, p.oid::regprocedure)
               FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace
              WHERE n.nspname = 'public' AND p.proname ~ '^immo_'",
        ];
        foreach ($lists as $list) {
            // Jede Liste neu lesen: CASCADE kann Objekte späterer Portionen schon entfernt haben (IF EXISTS fängt den Rest)
            $drops = $pdo->query($list)->fetchAll(PDO::FETCH_COLUMN);
            foreach (array_chunk($drops, 40) as $chunk) {
                $pdo->exec(implode('; ', $chunk));
            }
        }
    }

    /** Löscht eine Test-Datenbank (nur oserp_immo_*) */
    public static function drop(string $name): void {
        if (strpos($name, 'oserp_immo_') !== 0 || !preg_match('/^[a-z0-9_]+$/', $name)) {
            throw new RuntimeException('Es werden nur Datenbanken oserp_immo_* gelöscht');
        }
        self::admin()->exec("DROP DATABASE IF EXISTS \"$name\" WITH (FORCE)");
    }

    /**
     * Spielt company_schema.sql über den Upstall-Code ein
     *
     * @param object|null $db ApiDatabase der Test-Datenbank
     * @return array ['seconds' => float, 'result' => Ergebnis von updateDatabaseSchema]
     */
    public static function applySchema($db = null): array {
        $db = $db ?: self::connect();
        $t = microtime(true);
        $result = updateDatabaseSchema([self::schemaFile()], [], false, $db);
        $sec = microtime(true) - $t;
        if (!$result['success']) {
            throw new RuntimeException('Schema-Update fehlgeschlagen: '.implode('; ', array_slice($result['errors'], 0, 5)));
        }
        return ['seconds' => $sec, 'result' => $result];
    }

    /** Zählt die Meldungsarten eines updateDatabaseSchema-Ergebnisses */
    public static function messageTypes(array $result): array {
        $types = [];
        foreach ($result['messages'] as $m) {
            $k = is_array($m) ? ($m['type'] ?? '?') : '?';
            $types[$k] = ($types[$k] ?? 0) + 1;
        }
        ksort($types);
        return $types;
    }
}
