<?php
// backend/api/oserp_config/phone_sip.php
//
// Firmenkonfiguration → Telefon: SIP-Zugänge der Telefonanlage (sip.conf).
//
// Die Einträge bleiben in der sip.conf der Telefonanlage, OpensourceERP hält
// keine Kopie. Nur was OpensourceERP zu einer selbst angelegten Leitung führt
// (phone_line, Postfach des Anrufbeantworters), verschwindet mit ihr.
// Gelesen und geschrieben wird über das Asterisk Manager
// Interface (GetConfig/UpdateConfig): Asterisk ändert seine Datei selbst,
// deshalb braucht es weder root noch Schreibrechte des Webservers. Der
// AMI-Benutzer muss dafür das Recht „config" haben (manager.conf).
//
// Zwei Arten von Einträgen:
//   line   Leitung/Amt: Asterisk meldet sich bei Router oder Anbieter an (host = Adresse)
//   phone  Telefon: das Gerät meldet sich bei Asterisk an (host = dynamic)
//
// Passwörter gehen nie an die Oberfläche; ein leeres Passwort beim Speichern
// lässt das hinterlegte stehen.
//
// Neue Leitungen und Telefone brauchen keinen Eintrag im Wählplan: sie laufen
// über die allgemeinen Kontexte aus install/asterisk/oserp-weiterleitung.ael.
// Eine neue Leitung nimmt Anrufe in oserp-eingang an (welche Telefone
// klingeln, steht in phone_line.devices). Ein Telefon, dessen Leitung keinen
// eigenen Kontext im Wählplan hat, wählt über oserp-telefon hinaus; die
// Leitung steht dann als setvar=OSERP_LEITUNG=<Leitung> am Telefon.

require_once __DIR__.'/../lib/asterisk_ami.php';
require_once __DIR__.'/phone_forwarding.php';  // phoneVoicemailRemove(), phoneLineLock()

/** Datei der SIP-Zugänge und ihre Sicherungen im Konfigurationsordner der Telefonanlage */
const PHONE_SIP_FILE = 'sip.conf';
const PHONE_SIP_ORIGINAL = 'sip.vor-oserp.conf';
const PHONE_SIP_BACKUP = 'sip.oserp-sicherung.conf';

/** Allgemeine Kontexte des Wählplans und die Variable, die dem Telefon seine Leitung nennt */
const PHONE_CONTEXT_INCOMING = 'oserp-eingang';
const PHONE_CONTEXT_OUTGOING = 'oserp-telefon';
const PHONE_LINE_VARIABLE = 'OSERP_LEITUNG';

/**
 * Öffnet die Verbindung zur Telefonanlage oder meldet, warum es nicht geht
 *
 * @param DbhCompany $db
 * @return resource|null Angemeldete AMI-Verbindung; null, wenn schon eine Fehlermeldung verschickt ist
 */
function phoneSipConnect($db) {
    [$socket, $code] = phoneSystemConnect($db);
    if (!$socket) {
        resultInfo(false, $code, $code === 'PHONE_CONFIG_MISSING'
            ? 'Adresse oder Passwort der Telefonanlage fehlen'
            : 'Die Telefonanlage ist nicht erreichbar oder lehnt die Anmeldung ab');
        return null;
    }
    return $socket;
}

/**
 * Erster Wert eines Schlüssels in einem Abschnitt
 *
 * @param array  $section Abschnitt aus asteriskAmiGetConfig
 * @param string $key
 * @return string|null
 */
function phoneSipValue($section, $key) {
    foreach ($section['values'] as [$name, $value]) {
        if (strcasecmp($name, $key) === 0) return $value;
    }
    return null;
}

/**
 * Der Eintrag setvar=OSERP_LEITUNG=<Leitung> eines Telefons
 *
 * @param array $section Abschnitt aus asteriskAmiGetConfig
 * @return string|null Ganzer Wert („OSERP_LEITUNG=name"), wie er in der Datei steht
 */
function phoneSipLineVariable($section) {
    foreach ($section['values'] as [$name, $value]) {
        if (strcasecmp($name, 'setvar') === 0 && preg_match('/^\s*' . PHONE_LINE_VARIABLE . '\s*=/', $value)) return $value;
    }
    return null;
}

/**
 * Lädt die SIP-Zugänge der Telefonanlage: Leitungen und Telefone mit ihrem Zustand
 *
 * online: Telefon ist angemeldet bzw. Leitung ist bei der Gegenstelle
 * registriert. context eines Telefons: die Leitung, über die es
 * hinaustelefoniert. contexts: was dafür zur Wahl steht (Kontexte der
 * vorhandenen Telefone, „Externe Kontexte" und alle Leitungen). generic: Die
 * Leitung nimmt Anrufe ohne eigenen Eintrag im Wählplan an; sie heißt dann in
 * den Leitungseinstellungen wie ihr SIP-Zugang.
 *
 * @param array $data (keine Parameter benötigt)
 * @testdata {}
 */
function getSipAccounts($data) {
    $db = DbhCompany::begin();
    $socket = phoneSipConnect($db);
    if (!$socket) return;

    $sections = asteriskAmiGetConfig($socket, PHONE_SIP_FILE);
    $peers = asteriskAmiCommand($socket, 'sip show peers');
    $registry = asteriskAmiCommand($socket, 'sip show registry');
    asteriskAmiClose($socket);

    if ($sections === null) {
        resultInfo(false, 'SIP_CONFIG_UNAVAILABLE', 'Die Telefonanlage gibt keine sip.conf heraus (anderes SIP-Modul oder fehlendes Recht „config" des AMI-Benutzers)');
        return;
    }

    // „name/benutzer  adresse …": ein angemeldetes Telefon hat eine Adresse
    $addresses = [];
    foreach ($peers as $row) {
        if (preg_match('#^(\S+?)(?:/\S*)?\s+(\(Unspecified\)|\S+)\s#', $row, $m)) $addresses[strtolower($m[1])] = $m[2];
    }
    // „adresse dnsmgr benutzer refresh zustand": der Benutzername ist auf 12 Zeichen gekürzt
    $registered = [];
    foreach ($registry as $row) {
        if (preg_match('/^\S+\s+\S+\s+(\S+)\s+\d+\s+(\S+)/', $row, $m)) $registered[strtolower($m[1])] = $m[2] === 'Registered';
    }

    $accounts = [];
    $contexts = [];
    foreach ($sections as $section) {
        if (strcasecmp($section['name'], 'general') === 0 || phoneSipValue($section, 'type') === null) continue;

        $name = $section['name'];
        $host = phoneSipValue($section, 'host') ?? '';
        $kind = strcasecmp($host, 'dynamic') === 0 ? 'phone' : 'line';
        $username = phoneSipValue($section, 'defaultuser') ?? phoneSipValue($section, 'username') ?? phoneSipValue($section, 'fromuser') ?? '';
        $context = phoneSipValue($section, 'context') ?? '';

        if ($kind === 'phone') {
            $online = isset($addresses[strtolower($name)]) ? $addresses[strtolower($name)] !== '(Unspecified)' : null;
            // Über den allgemeinen Kontext nennt die Variable am Telefon die Leitung
            $variable = phoneSipLineVariable($section);
            if (strcasecmp($context, PHONE_CONTEXT_OUTGOING) === 0 && $variable !== null) $context = trim(explode('=', $variable, 2)[1]);
            if ($context !== '') $contexts[] = $context;
        } else {
            $contexts[] = $name;
            $online = null;
            foreach ($registered as $shortened => $state) {
                $user = strtolower($username);
                if ($user !== '' && ($user === $shortened || (strlen($shortened) === 12 && strpos($user, $shortened) === 0))) $online = $state;
            }
        }

        $accounts[] = [
            'name'       => $name,
            'kind'       => $kind,
            'host'       => $kind === 'line' ? $host : '',
            'username'   => $username,
            'context'    => $context,
            'has_secret' => (phoneSipValue($section, 'secret') ?? '') !== '',
            'online'     => $online,
            'generic'    => $kind === 'line' && strcasecmp($context, PHONE_CONTEXT_INCOMING) === 0,
        ];
    }

    $external = $db->getOne("SELECT value FROM defaults_oserp WHERE key = 'external_contexts'");
    foreach (explode(',', $external['value'] ?? '') as $context) {
        if (trim($context) !== '') $contexts[] = trim($context);
    }
    $contexts = array_values(array_diff(array_unique($contexts), [PHONE_CONTEXT_OUTGOING]));
    sort($contexts, SORT_NATURAL | SORT_FLAG_CASE);

    resultInfo(true, '', ['accounts' => $accounts, 'contexts' => $contexts]);
}

/**
 * Speichert einen SIP-Zugang in der sip.conf der Telefonanlage und lädt SIP neu
 *
 * Ein neuer Zugang übernimmt die übrigen Einstellungen (Zugriffsregeln,
 * DTMF, NAT …) vom ersten vorhandenen Zugang derselben Art. Vor dem Schreiben
 * legt Asterisk den bisherigen Stand als sip.oserp-sicherung.conf ab, den
 * ursprünglichen einmalig als sip.vor-oserp.conf.
 *
 * Eine neue Leitung nimmt Anrufe im allgemeinen Kontext oserp-eingang an. Bei
 * einem Telefon ist context die Leitung für ausgehende Anrufe: gibt es im
 * Wählplan einen Kontext dieses Namens, wählt das Telefon dort; sonst muss es
 * eine Leitung dieses Namens geben, und das Telefon wählt über oserp-telefon.
 *
 * @param bool   $data['is_new'] Neuer Zugang
 * @param string $data['name'] Name des Abschnitts; bei vorhandenem Zugang unveränderlich
 * @param string $data['kind'] line (Leitung/Amt) oder phone (Telefon)
 * @param string $data['host'] Leitung: Adresse von Router oder Anbieter
 * @param string $data['username'] Leitung: Benutzername bei der Gegenstelle
 * @param string $data['secret'] Passwort; leer = hinterlegtes behalten
 * @param string $data['context'] Telefon: Leitung für ausgehende Anrufe; Leitung: ohne Bedeutung
 * @testdata {"is_new": true, "name": "test_fon", "kind": "phone", "secret": "bitte-aendern", "context": "default"}
 */
function saveSipAccount($data) {
    $is_new = !empty($data['is_new']) && filter_var($data['is_new'], FILTER_VALIDATE_BOOLEAN);
    $name = trim($data['name'] ?? '');
    $kind = ($data['kind'] ?? '') === 'line' ? 'line' : 'phone';
    $host = trim($data['host'] ?? '');
    $username = trim($data['username'] ?? '');
    $secret = (string) ($data['secret'] ?? '');
    $context = trim($data['context'] ?? '');

    // Was hier durchgeht, steht danach wörtlich in der sip.conf: ; beginnt dort einen Kommentar.
    // Ein > am Anfang verschluckt die Telefonanlage beim Schreiben (sie liest es als „name => wert"),
    // Leerzeichen am Anfang oder Ende des Passworts gehen beim Schreiben bzw. beim Lesen der Datei
    // verloren — es gälte ein anderes Passwort als das eingegebene.
    $invalid = !preg_match('/^[A-Za-z0-9_-]{1,40}$/', $name) || strcasecmp($name, 'general') === 0
        || ($context !== '' && !preg_match('/^[A-Za-z0-9_-]{1,80}$/', $context))
        || preg_match('/[;\x00-\x1f]/', $secret) || $secret !== trim($secret)
        || ($secret[0] ?? '') === '>' || ($username[0] ?? '') === '>'
        || ($kind === 'line' && (!preg_match('/^[A-Za-z0-9.:_-]{1,253}$/', $host) || strcasecmp($host, 'dynamic') === 0 || !preg_match('/^[^\s;,@]{1,80}$/', $username)))
        || ($is_new && $secret === '')
        // Eine neue Leitung heißt im Wählplan wie hier: oserp-eingang erwartet Buchstabe oder Ziffer vorn und zwei Zeichen
        || ($is_new && $kind === 'line' && !preg_match('/^[A-Za-z0-9][A-Za-z0-9_-]+$/', $name))
        || ($kind === 'phone' && $context === '');
    if ($invalid) {
        resultInfo(false, 'VALIDATION_ERROR', 'Angaben zum SIP-Zugang sind unvollständig oder enthalten unzulässige Zeichen');
        return;
    }

    $db = DbhCompany::begin();
    $socket = phoneSipConnect($db);
    if (!$socket) return;

    $sections = asteriskAmiGetConfig($socket, PHONE_SIP_FILE) ?? [];
    $current = null;
    $template = null;
    $out_line = null;
    foreach ($sections as $section) {
        if (strcasecmp($section['name'], $name) === 0) $current = $section;
        $is_phone = strcasecmp(phoneSipValue($section, 'host') ?? '', 'dynamic') === 0;
        if (!$template && phoneSipValue($section, 'type') !== null && $is_phone === ($kind === 'phone')) $template = $section;
        if (!$is_phone && phoneSipValue($section, 'type') !== null && strcasecmp($section['name'], $context) === 0) $out_line = $section['name'];
    }
    if ($is_new === ($current !== null)) {
        asteriskAmiClose($socket);
        resultInfo(false, $is_new ? 'SIP_NAME_EXISTS' : 'NOT_FOUND', $is_new ? 'Diesen Namen gibt es in der Telefonanlage schon' : 'SIP-Zugang nicht gefunden');
        return;
    }

    // Was dieser Zugang selbst bestimmt; alles Übrige bleibt bzw. kommt aus der Vorlage
    $variable = null; // setvar=OSERP_LEITUNG=…, das am Telefon stehen soll
    if ($kind === 'phone') {
        $own = ['context' => $context];
        // Kein eigener Kontext der Leitung im Wählplan: über den allgemeinen hinaus
        $in_dialplan = preg_grep('/^\[ Context \'' . preg_quote($context, '/') . '\' /', asteriskAmiCommand($socket, "dialplan show $context"));
        if (!$in_dialplan) {
            if ($out_line === null) {
                asteriskAmiClose($socket);
                resultInfo(false, 'SIP_LINE_UNKNOWN', 'Diese Leitung für ausgehende Anrufe gibt es in der Telefonanlage nicht');
                return;
            }
            $own = ['context' => PHONE_CONTEXT_OUTGOING];
            $variable = PHONE_LINE_VARIABLE . '=' . $out_line;
        }
    } else {
        $own = ['host' => $host, 'defaultuser' => $username, 'fromuser' => $username];
    }
    if ($secret !== '') {
        $own['secret'] = $secret;
        if ($kind === 'line') $own['remotesecret'] = $secret;
    }

    $actions = [];
    if ($is_new) {
        $actions[] = ['NewCat', $name];
        if ($kind === 'phone') {
            $own += ['type' => 'friend', 'host' => 'dynamic', 'callerid' => "device <$name>"];
        } else {
            // Wie bei den vorhandenen Leitungen: mit callbackextension meldet sich Asterisk bei der Gegenstelle an
            $own += ['type' => 'peer', 'callbackextension' => $name, 'fromdomain' => $host, 'context' => PHONE_CONTEXT_INCOMING];
        }
        $done = [];
        foreach ($template['values'] ?? [] as [$key, $value]) {
            $key = strtolower($key);
            if ($key === 'username') continue; // alte Schreibweise von defaultuser
            if ($key === 'setvar' && preg_match('/^\s*' . PHONE_LINE_VARIABLE . '\s*=/', $value)) continue; // Leitung der Vorlage
            if (isset($own[$key])) {
                if (isset($done[$key])) continue;
                $value = $own[$key];
                $done[$key] = true;
            }
            $actions[] = ['Append', $name, $key, $value];
        }
        foreach (array_diff_key($own, $done) as $key => $value) {
            if ($key === 'fromdomain' && $template && phoneSipValue($template, 'fromdomain') === null) continue;
            $actions[] = ['Append', $name, $key, $value];
        }
        if ($variable !== null) $actions[] = ['Append', $name, 'setvar', $variable];
    } else {
        // Eigene Absenderdomain nur mitziehen, wenn sie bisher der Adresse entsprach
        $old_host = phoneSipValue($current, 'host');
        if ($kind === 'line' && $old_host !== null && phoneSipValue($current, 'fromdomain') === $old_host) $own['fromdomain'] = $host;
        foreach ($own as $key => $value) {
            $old = phoneSipValue($current, $key);
            if ($old === $value) continue;
            $actions[] = [$old === null ? 'Append' : 'Update', $current['name'], $key, $value];
        }
        // Die Leitung am Telefon nachziehen; Match trifft genau diesen einen setvar-Eintrag
        $old_variable = phoneSipLineVariable($current);
        if ($kind === 'phone' && $old_variable !== $variable) {
            if ($old_variable === null) $actions[] = ['Append', $current['name'], 'setvar', $variable];
            elseif ($variable === null) $actions[] = ['Delete', $current['name'], 'setvar', '', $old_variable];
            else $actions[] = ['Update', $current['name'], 'setvar', $variable, $old_variable];
        }
    }

    $error = $actions ? phoneSipWrite($socket, $actions) : '';
    asteriskAmiClose($socket);

    if ($error !== '') {
        resultInfo(false, 'SIP_SAVE_FAILED', 'Die Telefonanlage hat die Änderung abgelehnt: ' . $error);
        return;
    }
    resultInfo(true, '', ['name' => $name]);
}

/**
 * Löscht einen SIP-Zugang aus der sip.conf der Telefonanlage und lädt SIP neu
 *
 * Eine in OpensourceERP angelegte Leitung (Kontext oserp-eingang) gibt es nur
 * als diesen Zugang: Mit ihm verschwinden ihre Einstellungen (phone_line) und
 * das Postfach ihres Anrufbeantworters. Aufgenommene Nachrichten bleiben auf
 * der Telefonanlage liegen. Lehnt die Telefonanlage das Löschen ab, bleiben
 * auch die Einstellungen der Leitung. payload.warning nennt, was offen blieb:
 * VOICEMAIL_CLEANUP_FAILED (das Postfach ließ sich nicht entfernen).
 *
 * @param string $data['name'] Name des Abschnitts
 * @testdata {"name": "test_fon"}
 */
function deleteSipAccount($data) {
    $name = trim($data['name'] ?? '');
    if (!preg_match('/^[A-Za-z0-9_-]{1,40}$/', $name) || strcasecmp($name, 'general') === 0) {
        resultInfo(false, 'VALIDATION_ERROR', 'Name ist erforderlich');
        return;
    }

    $db = DbhCompany::begin();
    // Löschen und gleichzeitiges Speichern einer Leitung (savePhoneLine) kämen sich beim Postfach in die Quere
    $lock = phoneLineLock();
    $socket = phoneSipConnect($db);
    if (!$socket) return;

    // Leitung, die über den allgemeinen Kontext hereinkommt? Dann heißt sie wie dieser Zugang
    $generic = false;
    foreach (asteriskAmiGetConfig($socket, PHONE_SIP_FILE) ?? [] as $section) {
        if (strcasecmp($section['name'], $name) !== 0) continue;
        $generic = strcasecmp(phoneSipValue($section, 'host') ?? '', 'dynamic') !== 0
            && strcasecmp(phoneSipValue($section, 'context') ?? '', PHONE_CONTEXT_INCOMING) === 0;
    }

    // Einstellungen der Leitung und Zugang gehen zusammen: Lehnt die Telefonanlage das Löschen ab
    // oder scheitert die Datenbank, bleibt beides, wie es war
    $line = false;
    $db->beginTransaction();
    try {
        if ($generic) {
            $line = $db->getOne(
                "DELETE FROM phone_line WHERE lower(line) = lower(:name) RETURNING phone_line_mailbox(line) AS mailbox, voicemail",
                [':name' => $name]
            );
        }
        $error = phoneSipWrite($socket, [['DelCat', $name]]);
        asteriskAmiClose($socket);
        $socket = null;
        if ($error !== '') {
            $db->rollBack();
            resultInfo(false, 'SIP_SAVE_FAILED', 'Die Telefonanlage hat die Änderung abgelehnt: ' . $error);
            return;
        }
        $db->commit();
    } catch (Throwable $e) {
        if ($socket) asteriskAmiClose($socket);
        if ($db->getPDO()->inTransaction()) $db->rollBack();
        throw $e;
    }

    $warning = null;
    if ($line && $line['voicemail'] && !phoneVoicemailRemove($db, $line['mailbox'])) $warning = 'VOICEMAIL_CLEANUP_FAILED';
    resultInfo(true, '', ['warning' => $warning]);
}

/**
 * Sichert die sip.conf, schreibt die Änderungen und lädt SIP neu
 *
 * Asterisk übernimmt alle Änderungen eines Aufrufs oder keine.
 *
 * @param resource $socket  Angemeldete AMI-Verbindung
 * @param array    $actions [[Aktion, Abschnitt, Schlüssel, Wert, Bisheriger Wert], …] — Aktion: NewCat, DelCat,
 *                          Append, Update, Delete; der bisherige Wert wählt unter gleichnamigen Schlüsseln den richtigen
 * @return string Leer bei Erfolg, sonst die Meldung der Telefonanlage
 */
function phoneSipWrite($socket, array $actions) {
    // Sicherungen: CreateConfig legt die Datei an (meldet „File exists", wenn es sie gibt),
    // UpdateConfig ohne Änderungen kopiert den Stand hinein
    $copy = fn($target) => asteriskAmiAction($socket, ['Action' => 'UpdateConfig', 'SrcFilename' => PHONE_SIP_FILE, 'DstFilename' => $target]);
    if (in_array('Response: Success', asteriskAmiAction($socket, ['Action' => 'CreateConfig', 'Filename' => PHONE_SIP_ORIGINAL]), true)) {
        $copy(PHONE_SIP_ORIGINAL);
    }
    asteriskAmiAction($socket, ['Action' => 'CreateConfig', 'Filename' => PHONE_SIP_BACKUP]);
    if (!in_array('Response: Success', $copy(PHONE_SIP_BACKUP), true)) {
        return 'Sicherung der sip.conf nicht möglich (Recht „config" des AMI-Benutzers?)';
    }

    $request = ['Action' => 'UpdateConfig', 'SrcFilename' => PHONE_SIP_FILE, 'DstFilename' => PHONE_SIP_FILE];
    foreach ($actions as $index => $action) {
        $number = sprintf('%06d', $index);
        $request["Action-$number"] = $action[0];
        $request["Cat-$number"] = $action[1];
        if (isset($action[2])) {
            $request["Var-$number"] = $action[2];
            if ($action[0] !== 'Delete') $request["Value-$number"] = $action[3];
            if (isset($action[4])) $request["Match-$number"] = $action[4];
        }
    }
    $response = asteriskAmiAction($socket, $request);
    if (!in_array('Response: Success', $response, true)) {
        foreach ($response as $line) {
            if (strpos($line, 'Message: ') === 0) return substr($line, 9);
        }
        return 'keine Antwort';
    }

    asteriskAmiCommand($socket, 'sip reload');
    return '';
}
