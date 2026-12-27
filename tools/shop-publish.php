#!/usr/bin/env php
<?php
// tools/shop-publish.php
//
// Läufer der Shop-Veröffentlichung: arbeitet die offenen Aufträge aus
// batchjob_hugoshop ab, schreibt die Inhaltsdateien in die Bereitstellung,
// überträgt sie an HugoCMS und lässt die Webseite dort bauen.
//
// Gedacht für einen Cron-Eintrag, etwa alle fünf Minuten. Ohne Cron genügt
// „Jetzt ausführen" im Admin-Panel, das diesen Läufer startet; dann braucht
// der Webserver-Benutzer Schreibrechte in backend/tmp/ (Bereitstellung).
//
// Aufruf:
//   php tools/shop-publish.php [--client=<id>] [--db=<name>] [--limit=500]
//                              [--no-build] [--quiet] [--reconcile-payments]
//                              [--no-cleanup] [--ids=<nr>,<nr>,...] [--only-jobs]
//                              [--auto]
//   php tools/shop-publish.php --all-clients [weitere Optionen]
//   php tools/shop-publish.php --list-clients
//
// --all-clients führt den Lauf nacheinander für jeden Mandanten mit aktiver
// Shop-Erweiterung aus, je Mandant in einem eigenen Prozess (Cron-Einträge aus
// install/install.sh). Übersprungen werden Mandanten, deren Hintergrunddienste
// gesperrt sind (background_services_disabled, Test-Datenbanken) oder bei denen
// shop_job_autorun = 0 steht: Die Kopie einer Firmen-Datenbank veröffentlichte
// sonst auf die Webseite des Originals. Wer für einen solchen Mandanten
// trotzdem einen Cron will, trägt ihn mit --client=<id> ein.
//
// --auto ist der Start von selbst: Legt eine Anfrage im ERP einen Auftrag an,
// startet sie diesen Läufer im Hintergrund (backend/api/shop/lib/autorun.php).
// Er sammelt einige Sekunden lang, was noch dazukommt, wartet auf einen
// laufenden Lauf, statt aufzugeben, und arbeitet dann die offenen Aufträge
// der HugoShops ab — die der Marktplätze (eBay, Kleinanzeigen) nicht. Wartet
// schon einer, endet er sofort — der nimmt die Aufträge mit.
//
// --limit= begrenzt die Zahl der Aufträge je Lauf (Vorgabe 500); --limit=0
// hebt die Grenze auf — so startet das Admin-Panel den Läufer.
//
// --ids= arbeitet nur diese Aufträge ab statt aller offenen.
//
// --only-jobs bearbeitet nur die Webseiten, für die in diesem Lauf Aufträge
// liefen. Ohne die Option (Cron) kommen auch die übrigen eingeschalteten
// HugoShops dran: Paket, Kategorieübersicht, täglicher Abgleich mit HugoCMS.
// „Jetzt ausführen" im Admin-Panel setzt sie.
//
// Denselben Läufer startet auch „Jetzt ausführen" im Admin-Panel, dort als
// eigenen Prozess im Hintergrund (shopPublishStartBackground). Jeder Lauf —
// ob aus dem Cron oder aus dem Panel — schreibt deshalb seine Meldungen und
// seinen Stand nach backend/tmp/shop-publish-<db>.log und .json; die
// Oberfläche liest sie von dort.
//
// Nach jedem Lauf räumt das Skript erledigte Aufträge weg: die erfolgreich
// ausgeführten, die älter sind als die Aufbewahrungsfrist aus der
// Firmenkonfiguration (Shop, shop_job_retention_days). Steht dort 0, bleibt
// alles liegen. --no-cleanup lässt es für diesen Lauf bleiben.
//
// --reconcile-payments nimmt den Abgleich schwebender PayPal-Zahlungen und den
// Abruf der Kleinanzeigen-Anfragen aus dem Postfach (import_leads) als
// Auftrag an und arbeitet ihn im selben Lauf ab. Gedacht für einen eigenen,
// selteneren Cron-Eintrag:
//   */5 * * * *  php tools/shop-publish.php --all-clients --quiet
//   17 * * * *   php tools/shop-publish.php --all-clients --quiet --reconcile-payments

if ('cli' !== PHP_SAPI) {
    fwrite(STDERR, "Nur auf der Kommandozeile.\n");
    exit(1);
}

require_once __DIR__.'/../backend/api/config.php';
OserpConfig::init();
require_once __DIR__.'/../backend/api/error.php';
require_once __DIR__.'/../backend/api/logging.php';
require_once __DIR__.'/../backend/api/database.php';
require_once __DIR__.'/../backend/api/lib/extensions.php';
// Die ganze Fachschicht des Shops samt Kundenportal (Webseiten, Paket,
// HugoCMS-Transport) und den Haken, über die der Shop am Portal hängt
require_once __DIR__.'/../backend/api/shop/lib/portal_hooks.php';

set_time_limit(0);

/** Start von selbst: Sekunden, in denen weitere Aufträge gesammelt werden */
const SHOP_AUTORUN_SAMMELN = 3;
/** Start von selbst: Versuche im Abstand von 5 Sekunden, die Sperre der Datenbank zu bekommen */
const SHOP_AUTORUN_VERSUCHE = 60;

$argumente = [];
foreach (array_slice($argv, 1) as $arg) {
    if (preg_match('/^--([a-z-]+)(?:=(.*))?$/', $arg, $treffer)) {
        $argumente[$treffer[1]] = $treffer[2] ?? true;
    }
}

$leise = isset($argumente['quiet']);

// Das Protokoll öffnet erst der Beginn des Laufs (unten): ein Prozess, der die
// Sperre nicht bekommt, darf das Protokoll des laufenden nicht leeren.
$protokoll = null;
$melden = function (string $zeile) use ($leise, &$protokoll) {
    $text = date('H:i:s').'  '.$zeile."\n";
    if (!$leise) {
        echo $text;
    }
    if (is_resource($protokoll)) {
        fwrite($protokoll, $text);
        fflush($protokoll);
    }
};

// Nur diese Aufträge — kommt vom Panel, das die ausgewählten Zeilen schickt
$nurIds = null;
if (isset($argumente['ids']) && is_string($argumente['ids'])) {
    $nurIds = array_values(array_filter(array_map('intval', explode(',', $argumente['ids'])), fn($id) => $id > 0));
}

// ── Mandant bestimmen ──

try {
    $authPdo = new PDO(
        sprintf('pgsql:host=%s;port=%s;dbname=%s', DB_HOST, DB_PORT, DB_AUTH_NAME),
        DB_AUTH_USER, DB_AUTH_PASS,
        [PDO::ATTR_ERRMODE => PDO::ERRMODE_EXCEPTION]
    );
    $mandanten = $authPdo->query("SELECT id, name, dbhost, dbport, dbname, dbuser, dbpasswd FROM auth.clients ORDER BY id")
                         ->fetchAll(PDO::FETCH_ASSOC);
} catch (Throwable $e) {
    fwrite(STDERR, "Die Auth-Datenbank ist nicht erreichbar: ".$e->getMessage()."\n");
    exit(1);
}

if (isset($argumente['list-clients'])) {
    foreach ($mandanten as $m) {
        echo $m['id']."\t".$m['name']."\t".$m['dbname']."\n";
    }
    exit(0);
}

// ── Alle Mandanten ──
//
// Je Mandant ein eigener Prozess: Verbindung, Sperre und Zwischenspeicher der
// Fachschicht gelten für genau einen, und ein Abbruch trifft nur ihn.

if (isset($argumente['all-clients'])) {
    foreach (['client', 'db', 'ids', 'auto'] as $option) {
        if (isset($argumente[$option])) {
            fwrite(STDERR, "--all-clients und --$option schließen sich aus.\n");
            exit(1);
        }
    }

    $weitere = array_values(array_filter(array_slice($argv, 1), fn($arg) => !str_starts_with($arg, '--all-clients')));
    $gesamt = 0;
    $erledigt = [];
    foreach ($mandanten as $m) {
        // Zwei Einträge auf dieselbe Datenbank: ein Lauf genügt
        $ziel = $m['dbhost'].':'.$m['dbport'].'/'.$m['dbname'];
        if (isset($erledigt[$ziel])) {
            continue;
        }
        $erledigt[$ziel] = true;

        try {
            $pdo = new PDO(
                sprintf('pgsql:host=%s;port=%s;dbname=%s', $m['dbhost'], $m['dbport'], $m['dbname']),
                $m['dbuser'], $m['dbpasswd'],
                [PDO::ATTR_ERRMODE => PDO::ERRMODE_EXCEPTION]
            );
            $firma = new ApiDatabase($pdo);
            if (!isExtensionActive($firma, 'shop')) {
                continue;
            }
            $zeile = $firma->getOne(
                "SELECT COALESCE((SELECT lower(btrim(value)) FROM defaults_oserp WHERE key = 'shop_job_autorun'), '1') AS an"
            );
            if (backgroundServicesDisabled($pdo)
                || !in_array((string)($zeile['an'] ?? '1'), ['1', 't', 'true', 'y', 'yes', ''], true)) {
                $melden('Mandant '.$m['name'].' ('.$m['dbname'].') übersprungen: Hintergrunddienste oder shop_job_autorun abgeschaltet.');
                continue;
            }
        } catch (Throwable $e) {
            if (companyDbMissing($e)) {
                continue; // Firma ohne Datenbank: still überspringen
            }
            fwrite(STDERR, date('Y-m-d H:i:s').'  Mandant '.$m['dbname'].': '.get_class($e).': '.$e->getMessage()."\n");
            $gesamt = 1;
            continue;
        } finally {
            $firma = $pdo = null;
        }

        $lauf = proc_open([PHP_BINARY, __FILE__, '--client='.$m['id'], ...$weitere], [STDIN, STDOUT, STDERR], $rohre);
        $ergebnis = is_resource($lauf) ? proc_close($lauf) : -1;
        if (0 !== $ergebnis) {
            fwrite(STDERR, date('Y-m-d H:i:s').'  Mandant '.$m['dbname'].': Lauf mit Fehlern beendet (Rückgabewert '
                .$ergebnis."), siehe Auftragsliste des Shops.\n");
            $gesamt = 1;
        }
    }
    exit($gesamt);
}

$mandant = null;
if (isset($argumente['client'])) {
    foreach ($mandanten as $m) {
        if ((string)$m['id'] === (string)$argumente['client']) { $mandant = $m; }
    }
} elseif (isset($argumente['db'])) {
    foreach ($mandanten as $m) {
        if ($m['dbname'] === $argumente['db']) { $mandant = $m; }
    }
} elseif (1 === count($mandanten)) {
    $mandant = $mandanten[0];
}

if (null === $mandant) {
    fwrite(STDERR, "Mandant angeben: --client=<id>, --db=<name> oder --all-clients. Liste: --list-clients\n");
    exit(1);
}

// ── Verbindung zum Mandanten ──

try {
    $pdo = new PDO(
        sprintf('pgsql:host=%s;port=%s;dbname=%s', $mandant['dbhost'], $mandant['dbport'], $mandant['dbname']),
        $mandant['dbuser'], $mandant['dbpasswd'],
        [PDO::ATTR_ERRMODE => PDO::ERRMODE_EXCEPTION]
    );
    DbhCompany::begin($pdo);
    $db = DbhCompany::begin();

    // Vor der Sperre: läuft gerade ein anderer Lauf, erledigt er den Auftrag
    // oder spätestens der nächste. Doppelt angenommen wird er nicht.
    // Der Abgleich gilt für alle HugoShops (jeder Vorgang mit dem
    // PayPal-Zugang seines Shops); der Auftrag steht beim ersten.
    if (isset($argumente['reconcile-payments'])) {
        $kanal = shopFirstChannelId($db, 'hugoshop');
        if ($kanal > 0) {
            shopQueueJob($db, 'reconcile_payments', '', null, $kanal);
        }
        // Kleinanzeigen: Anfragen aus dem Postfach holen, je eingeschaltetem
        // Kanal (dev/shop-kleinanzeigen.md) — derselbe Takt wie der Abgleich
        foreach (shopKleinanzeigenActiveChannels($db) as $kleinanzeigen) {
            shopQueueJob($db, 'sync_ads', '', null, (int)$kleinanzeigen['id']);
            shopQueueJob($db, 'import_leads', '', null, (int)$kleinanzeigen['id']);
        }
    }
} catch (Throwable $e) {
    fwrite(STDERR, 'Mandant '.$mandant['dbname'].': '.get_class($e).': '.$e->getMessage()."\n");
    exit(1);
}

// ── Nur ein Lauf je Mandant ──
//
// Zwei gleichzeitige Läufe schrieben dieselben Dateien in die Bereitstellung
// und übertrügen sie doppelt an HugoCMS.

$sperrVerzeichnis = __DIR__.'/../backend/tmp';
if (!is_dir($sperrVerzeichnis)) {
    mkdir($sperrVerzeichnis, 0775, true);
}
$dateien = shopPublishStateFiles($db);

// Öffnet eine Sperrdatei. Scheitert das, fehlen Schreibrechte — das ist ein
// Fehler und nicht dasselbe wie ein laufender Lauf. Für Gruppe schreibbar,
// damit Cron und Webserver sich abwechseln können.
$sperrdatei = function (string $endung) use ($sperrVerzeichnis, $mandant) {
    $pfad = $sperrVerzeichnis.'/shop-publish-'.$mandant['dbname'].$endung;
    $datei = @fopen($pfad, 'c');
    if (false === $datei) {
        $text = 'Sperrdatei nicht beschreibbar: '.(realpath($pfad) ?: $pfad)
              .' — der Läufer muss unter demselben Benutzer laufen wie der Webserver (dev/shop-betrieb.md).';
        fwrite(STDERR, date('Y-m-d H:i:s').'  '.$text."\n");
        writeLog('[SHOP] '.$text, true, DLOG_ERR);
        exit(1);
    }
    @chmod($pfad, 0664);
    return $datei;
};

// Start von selbst (--auto): Es wartet höchstens einer. Der sammelt kurz, was
// an Aufträgen noch dazukommt (Artikelmaske und Shop-Karte speichern
// nacheinander), stellt sich hinter einen laufenden Lauf und gibt seinen
// Warteplatz frei, bevor er arbeitet — was während seines Laufs entsteht,
// bekommt so wieder einen Wartenden.
$auto = isset($argumente['auto']);
$warteplatz = null;
if ($auto) {
    $warteplatz = $sperrdatei('.wait');
    if (!flock($warteplatz, LOCK_EX | LOCK_NB)) {
        exit(0);
    }
    sleep(SHOP_AUTORUN_SAMMELN);
}

$sperre = $sperrdatei('.lock');
if ($auto) {
    $frei = flock($sperre, LOCK_EX);
    flock($warteplatz, LOCK_UN);
    fclose($warteplatz);
    if (!$frei) {
        exit(1);
    }
} elseif (!flock($sperre, LOCK_EX | LOCK_NB)) {
    $melden('Ein Lauf für '.$mandant['dbname'].' ist noch unterwegs — nichts zu tun.');
    // Hatte das Panel diesen Prozess angefordert, gilt der Start als erledigt:
    // der laufende Lauf nimmt die Aufträge mit
    shopPublishWriteState($dateien['status'], ['requested' => null]);
    exit(0);
}

// Von selbst gestartet: nur die Aufträge der eigenen Webseiten (HugoShop).
// Eine Anzeige bei eBay oder Kleinanzeigen einzustellen wirkt nach außen und
// kann Geld kosten — das bleibt dem Cron und „Jetzt ausführen“. Ist nichts
// offen, hat es der Lauf davor schon erledigt; ohne Lauf bleiben dessen
// Protokoll und Bilanz stehen.
if ($auto) {
    $nurIds = array_map('intval', array_column($db->getAll(
        "SELECT b.id
           FROM batchjob_hugoshop b
           JOIN sales_channel_shop c ON c.id = b.channel_id
          WHERE b.result IS NULL AND c.type = 'hugoshop'
          ORDER BY b.id
          LIMIT :limit",
        [':limit' => (int)($argumente['limit'] ?? 500)]
    ) ?: [], 'id'));
    if (!$nurIds || !shopOpenJobs($db, 1, $nurIds)) {
        exit(0);
    }
}

// ── Aufträge abarbeiten ──
//
// exit() steht erst am Ende: PHP führt finally-Blöcke bei exit() nicht aus,
// und der Stand muss in jedem Fall geschrieben werden.

$beginn = function () use (&$protokoll, $dateien, $mandant, $melden) {
    // 'w' leert das Protokoll des vorigen Laufs
    $protokoll = @fopen($dateien['log'], 'w') ?: null;
    if ($protokoll) {
        @chmod($dateien['log'], 0664);
    }
    shopPublishWriteState($dateien['status'], [
        'started'  => date(DATE_ATOM),
        'pid'      => getmypid(),
        'finished' => null,
        'summary'  => null,
    ]);
    $melden('Mandant '.$mandant['name'].' ('.$mandant['dbname'].')');
};

$code = 0;
try {
    // Aufträge, Paket, Kategorieübersicht und Bau stehen in shopPublishRun().
    // Die Sperre dort hält Cron und Panel auseinander, auch über Rechner
    // hinweg — die Sperrdatei oben fängt nur zwei Läufer auf diesem Rechner ab.
    // Von selbst gestartet: Hält ein anderer die Sperre der Datenbank (Paket
    // des Kundenportals, Lauf auf einem zweiten Rechner), wird gewartet —
    // sonst blieben die Aufträge liegen, bis der nächste entsteht.
    $versuche = 0;
    do {
        if ($versuche > 0) {
            sleep(5);
        }
        $bilanz = shopPublishRun($db, $melden, (int)($argumente['limit'] ?? 500), $nurIds, !isset($argumente['no-build']), $beginn,
                                isset($argumente['only-jobs']));
    } while ($auto && $bilanz['gesperrt'] && ++$versuche < SHOP_AUTORUN_VERSUCHE);

    if ($bilanz['gesperrt']) {
        if (!$auto) {
            shopPublishWriteState($dateien['status'], ['requested' => null]);
        }
    } else {
        $melden(sprintf('%d Aufträge, %d Seiten geschrieben, %d entfernt, %d Änderungen am Paket, %d Fehler',
            $bilanz['jobs'], $bilanz['seiten'], $bilanz['entfernt'], $bilanz['kit'], $bilanz['fehler']));

        // Aufräumen nach dem Lauf, nicht davor: die eben erledigten Aufträge
        // stehen dann schon mit Ergebnis da und fallen unter dieselbe Frist.
        if (!isset($argumente['no-cleanup'])) {
            $tage = shopJobRetentionDays($db);
            if ($tage > 0) {
                $weg = shopCleanupJobs($db, $tage);
                if ($weg > 0) {
                    $melden(sprintf('%d erledigte Aufträge älter als %d Tage gelöscht', $weg, $tage));
                }
            }
        }

        // Lieferstatus, der sich ohne setShopOrderStatus geändert hat (vor
        // allem DHL-Etikett), oder dessen Mail dort scheiterte
        $gemeldet = shopDeliveryStatusMailsPending($db);
        if ($gemeldet > 0) {
            $melden(sprintf('%d Mails zum Lieferstatus verschickt', $gemeldet));
        }

        shopPublishWriteState($dateien['status'], [
            'finished' => date(DATE_ATOM),
            'summary'  => [
                'jobs'        => $bilanz['jobs'],
                'pages'       => $bilanz['seiten'],
                'removed'     => $bilanz['entfernt'],
                'kit'         => $bilanz['kit'],
                'errors'      => $bilanz['fehler'],
                'built'       => $bilanz['gebaut'],
                'error_lines' => $bilanz['fehler_texte'],
            ],
        ]);

        $code = $bilanz['fehler'] > 0 ? 1 : 0;
    }
} catch (Throwable $e) {
    $text = get_class($e).': '.$e->getMessage();
    fwrite(STDERR, $text."\n");
    $melden('Abgebrochen: '.$text);
    shopPublishWriteState($dateien['status'], [
        'finished' => date(DATE_ATOM),
        'summary'  => ['jobs' => 0, 'pages' => 0, 'removed' => 0, 'kit' => 0, 'errors' => 1,
                       'built' => false, 'error_lines' => ['Abgebrochen: '.$text]],
    ]);
    $code = 1;
}

if (is_resource($protokoll)) {
    fclose($protokoll);
}
flock($sperre, LOCK_UN);
fclose($sperre);

exit($code);
