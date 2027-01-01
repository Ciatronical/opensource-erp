<?php
// backend/api/banking/ebics.php
//
// EBICS-Zugang zur Bank (EBICS 3.0 / H005) als zweite Zugangsart neben FinTS:
// Einrichtung mit Schlüsseltausch und INI-Brief, Kontoauszüge (camt) abrufen,
// Überweisungen (pain.001.001.09) senden.
//
// SICHERHEIT:
// - Der Schlüsselbund liegt verschlüsselt in bank_account_ebics.keyring
//   (lib/secrets.php, Schlüssel aus dem Auth-DB-Passwort abgeleitet).
// - Kontoauszüge lassen sich ohne Eingabe abrufen (auch nachts per Cron): dafür
//   genügen die Schlüssel für Authentifikation und Verschlüsselung.
// - Der Unterschriftsschlüssel (A006), mit dem Zahlungen gezeichnet werden, ist
//   darin zusätzlich mit dem Unterschrifts-Passwort verschlüsselt. Das Passwort
//   wird nirgends gespeichert und bei jedem Versand abgefragt — es ersetzt die
//   TAN. Ohne dieses Passwort kann niemand eine Zahlung zeichnen, auch nicht mit
//   Zugriff auf Datenbank und Server.
// - Das TLS-Zertifikat der Bank wird geprüft (lib/EbicsHttpClient.php).
//
// EMPFÄNGERÜBERPRÜFUNG (seit 10/2025): Eine Einzelüberweisung geht immer mit
// Empfängerüberprüfung an die Bank und muss dort freigegeben werden (Online-
// Banking oder Banking-App) — Unterschriften, die beim Hochladen mitkommen,
// zählen dann nicht. Nur Sammelaufträge dürfen, wenn mit der Bank vereinbart,
// ohne Überprüfung gesendet werden und gehen dann direkt in die Ausführung.

require_once __DIR__.'/../lib/secrets.php';
require_once __DIR__.'/lib/camt.php';

/** Schlüssellänge in Bit: die Kreditwirtschaft verlangt ab 11/2027 mindestens 4096 */
const EBICS_KEY_BITS = 4096;

/** Mindestlänge des Unterschrifts-Passworts */
const EBICS_SIGN_PASSWORD_MIN = 8;

/** Platzhalter im Schlüsselbund an der Stelle des gesperrten Unterschriftsschlüssels */
const EBICS_SIGN_KEY_PLACEHOLDER = 'TE9DS0VE'; // base64("LOCKED")

// ════════════════════════════════════════════════════════════
// Hilfsfunktionen
// ════════════════════════════════════════════════════════════

/**
 * EBICS-Bibliothek laden; false, wenn sie (oder eine PHP-Erweiterung) fehlt
 */
function ebicsLoadLibrary(): bool {
    $autoloadPath = __DIR__.'/../../vendor/autoload.php';
    if (!file_exists($autoloadPath)) {
        return false;
    }
    require_once $autoloadPath;
    if (!class_exists('EbicsApi\Ebics\EbicsClient') || !extension_loaded('bcmath') || !extension_loaded('zip')) {
        return false;
    }
    require_once __DIR__.'/lib/EbicsHttpClient.php';
    return true;
}

/** Antwort, wenn die Bibliothek fehlt */
function ebicsNotInstalled(): void {
    resultInfo(false, 'EBICS_NOT_INSTALLED', 'Die EBICS-Bibliothek fehlt. Bitte "composer install" im Verzeichnis backend/ ausführen und prüfen, dass die PHP-Erweiterungen bcmath und zip installiert sind.');
}

/** Protokolleintrag mit Kontext in OSERP_DEBUG_LOG_FILE */
function ebicsLog(string $message, array $context = [], $level = DLOG_INF): void {
    $ctx = $context ? ' ' . json_encode($context, JSON_UNESCAPED_UNICODE | JSON_UNESCAPED_SLASHES) : '';
    writeLog('[EBICS] ' . $message . $ctx, true, $level);
}

/**
 * Fehlermeldung für den Benutzer aus einer Ausnahme der Bibliothek
 */
function ebicsErrorText(\Throwable $e): string {
    if ($e instanceof \EbicsApi\Ebics\Contracts\EbicsResponseExceptionInterface) {
        $meaning = trim((string)($e->getMeaning() ?: $e->getMessage()));
        return 'Die Bank meldet Fehler ' . $e->getResponseCode() . ($meaning !== '' ? ': ' . $meaning : '');
    }
    return fintsToUtf8($e->getMessage());
}

/** Ausnahme protokollieren */
function ebicsLogException(string $op, \Throwable $e, array $context = []): void {
    if ($e instanceof \EbicsApi\Ebics\Contracts\EbicsResponseExceptionInterface) {
        $context['code'] = $e->getResponseCode();
    }
    ebicsLog($op . ' fehlgeschlagen: ' . fintsToUtf8($e->getMessage()), $context + ['exception' => get_class($e)], DLOG_ERR);
}

/**
 * EBICS-Zugang eines Bankkontos samt Kontodaten laden
 *
 * @return array|null Zeile aus bank_account_ebics mit iban, account_number, bic, account_name
 */
function ebicsConfigRow($db, int $bankAccountId): ?array {
    $row = $db->getOne(<<<SQL
        SELECT bae.*,
               REGEXP_REPLACE(COALESCE(ba.iban, ''), '\s+', '', 'g')           AS iban,
               REGEXP_REPLACE(COALESCE(ba.bic, ''), '\s+', '', 'g')            AS bic,
               REGEXP_REPLACE(COALESCE(ba.account_number, ''), '\s+', '', 'g') AS account_number,
               ba.name AS account_name
        FROM bank_account_ebics bae
        JOIN bank_accounts ba ON ba.id = bae.bank_account_id
        WHERE bae.bank_account_id = :bank_account_id
    SQL, ['bank_account_id' => $bankAccountId]);
    return $row ?: null;
}

/** Gespeicherten Schlüsselbund entschlüsseln; NULL, wenn keiner da oder er sich nicht lesen lässt */
function ebicsKeyringUnpack(?string $stored): ?array {
    $json = secretDecrypt($stored);
    $bundle = $json !== '' ? json_decode($json, true) : null;
    return is_array($bundle) && !empty($bundle['data']) && !empty($bundle['password']) ? $bundle : null;
}

/** Schlüsselbund für die Datenbank verschlüsseln */
function ebicsKeyringPack(array $bundle): string {
    return secretEncrypt(json_encode($bundle, JSON_THROW_ON_ERROR));
}

/**
 * Unterschriftsschlüssel mit dem Unterschrifts-Passwort verschließen
 * (AES-256-GCM, Schlüssel per PBKDF2-SHA256 aus dem Passwort)
 */
function ebicsSignKeyLock(string $privateKey, string $password): string {
    $salt = random_bytes(16);
    $iv   = random_bytes(12);
    $tag  = '';
    $key  = hash_pbkdf2('sha256', $password, $salt, 310000, 32, true);
    $ct   = openssl_encrypt($privateKey, 'aes-256-gcm', $key, OPENSSL_RAW_DATA, $iv, $tag, '', 16);
    return base64_encode($salt . $iv . $tag . $ct);
}

/** Unterschriftsschlüssel öffnen; NULL bei falschem Passwort */
function ebicsSignKeyUnlock(string $locked, string $password): ?string {
    $raw = base64_decode($locked, true);
    if ($raw === false || strlen($raw) < 45) {
        return null;
    }
    $key   = hash_pbkdf2('sha256', $password, substr($raw, 0, 16), 310000, 32, true);
    $plain = openssl_decrypt(substr($raw, 44), 'aes-256-gcm', $key, OPENSSL_RAW_DATA, substr($raw, 16, 12), substr($raw, 28, 16));
    return $plain === false ? null : $plain;
}

/** Bank-Objekt der Bibliothek aus der Konfiguration */
function ebicsBank(array $config): \EbicsApi\Ebics\Models\Bank {
    return new \EbicsApi\Ebics\Models\Bank($config['ebics_host_id'], $config['ebics_url']);
}

/** Gültigkeit der eigenen Zertifikate in Jahren; danach ist der Zugang neu einzurichten */
const EBICS_CERTIFICATE_YEARS = 5;

/**
 * Zertifikatserzeuger für die eigenen Schlüssel. EBICS 3.0 überträgt die
 * Schlüssel als X.509-Zertifikate; sie sind selbst ausgestellt, geprüft wird
 * über die Hashwerte im INI-Brief. Inhaber ist der Teilnehmer (Firma und
 * Teilnehmer-ID), nicht — wie die Bibliothek vorgibt — die Adresse der Bank,
 * und die Zertifikate gelten länger als deren Vorgabe von einem Jahr.
 *
 * @param array  $config  Zeile aus ebicsConfigRow()
 * @param string $company Firmenname für den Inhaber (nur beim Erzeugen nötig)
 */
function ebicsCertificateGenerator(array $config, string $company = ''): \EbicsApi\Ebics\Contracts\X509GeneratorInterface {
    $generator = new \EbicsApi\Ebics\Models\X509\BankX509Generator();
    $generator->setCertificateOptionsByBank(ebicsBank($config));

    $dn = [
        'id-at-countryName'      => 'DE',
        'id-at-commonName'       => mb_substr(sepaSanitizeText($config['ebics_user_id']), 0, 64) ?: 'EBICS',
        'id-at-organizationName' => mb_substr(sepaSanitizeText($company), 0, 64) ?: mb_substr(sepaSanitizeText($config['ebics_partner_id']), 0, 64),
    ];
    $validUntil = (new \DateTime())->modify('+' . EBICS_CERTIFICATE_YEARS . ' years');
    foreach ([$generator->getAX509Context(), $generator->getEX509Context(), $generator->getXX509Context()] as $context) {
        $context->mergeCertificateOptions(['subject' => ['DN' => $dn], 'issuer' => ['DN' => $dn]]);
        $context->setEndDate($validUntil);
    }
    return $generator;
}

/**
 * Neuen Schlüsselbund mit den drei Schlüsselpaaren (Unterschrift A006,
 * Authentifikation X002, Verschlüsselung E002) erzeugen
 *
 * @param string $company Firmenname für den Inhaber der Zertifikate
 * @return array Schlüsselbund zum Speichern (siehe ebicsKeyringPack)
 */
function ebicsCreateKeyring(array $config, string $signPassword, string $company = ''): array {
    $password = base64_encode(random_bytes(32));
    $manager  = new \EbicsApi\Ebics\Services\ArrayKeyringManager();
    $keyring  = $manager->createKeyring(\EbicsApi\Ebics\Models\Keyring::VERSION_30);
    $keyring->setPassword($password);
    $generator = ebicsCertificateGenerator($config, $company);
    $keyring->setCertificateGenerator($generator);

    $rsaFactory = new \EbicsApi\Ebics\Factories\Crypt\RSAFactory();
    $crypt = new \EbicsApi\Ebics\Services\CryptService($rsaFactory, new \EbicsApi\Ebics\Factories\Crypt\AESFactory(), new \EbicsApi\Ebics\Services\RandomService());
    $signatures = new \EbicsApi\Ebics\Factories\SignatureFactory($rsaFactory);

    $keyring->setUserSignatureAVersion(\EbicsApi\Ebics\Contracts\SignatureInterface::A_VERSION6);
    $keyring->setUserSignatureA($signatures->createSignatureAFromKeys($crypt->generateKeyPair($password, 'sha256', EBICS_KEY_BITS), $generator));
    $keyring->setUserSignatureE($signatures->createSignatureEFromKeys($crypt->generateKeyPair($password, 'sha256', EBICS_KEY_BITS), $generator));
    $keyring->setUserSignatureX($signatures->createSignatureXFromKeys($crypt->generateKeyPair($password, 'sha256', EBICS_KEY_BITS), $generator));

    $data = [];
    $manager->saveKeyring($keyring, $data);

    $user = \EbicsApi\Ebics\Models\Keyring::USER_PREFIX;
    $a    = \EbicsApi\Ebics\Models\Keyring::SIGNATURE_PREFIX_A;
    $priv = \EbicsApi\Ebics\Models\Keyring::PRIVATE_KEY_PREFIX;
    $signKey = ebicsSignKeyLock($data[$user][$a][$priv], $signPassword);
    $data[$user][$a][$priv] = EBICS_SIGN_KEY_PLACEHOLDER;

    return ['v' => 1, 'password' => $password, 'data' => $data, 'sign_key' => $signKey];
}

/**
 * EBICS-Client für einen Zugang bauen
 *
 * Ohne Unterschrifts-Passwort bleibt der Unterschriftsschlüssel verschlossen —
 * das reicht für Schlüsseltausch und Abrufe. Zum Senden von Zahlungen wird er
 * mit dem Passwort geöffnet.
 *
 * @param array       $config       Zeile aus ebicsConfigRow()
 * @param array       $bundle       Schlüsselbund aus ebicsKeyringUnpack()
 * @param string|null $signPassword Unterschrifts-Passwort (nur zum Senden)
 * @return \EbicsApi\Ebics\EbicsClient
 * @throws \DomainException bei falschem Unterschrifts-Passwort
 */
function ebicsClient(array $config, array $bundle, ?string $signPassword = null): \EbicsApi\Ebics\EbicsClient {
    $data = $bundle['data'];
    if ($signPassword !== null) {
        $signKey = ebicsSignKeyUnlock((string)($bundle['sign_key'] ?? ''), $signPassword);
        if ($signKey === null) {
            throw new \DomainException('Das Unterschrifts-Passwort stimmt nicht');
        }
        $data[\EbicsApi\Ebics\Models\Keyring::USER_PREFIX][\EbicsApi\Ebics\Models\Keyring::SIGNATURE_PREFIX_A][\EbicsApi\Ebics\Models\Keyring::PRIVATE_KEY_PREFIX] = $signKey;
    }
    $keyring = (new \EbicsApi\Ebics\Services\ArrayKeyringManager())->loadKeyring($data, $bundle['password'], \EbicsApi\Ebics\Models\Keyring::VERSION_30);
    $keyring->setCertificateGenerator(ebicsCertificateGenerator($config));

    return new \EbicsApi\Ebics\EbicsClient(
        ebicsBank($config),
        new \EbicsApi\Ebics\Models\User($config['ebics_partner_id'], $config['ebics_user_id']),
        $keyring,
        ['http_client' => new \OserpBanking\EbicsHttpClient()]
    );
}

/**
 * Schlüsselbund des Clients zurück in die Datenbank schreiben (nach dem
 * Abholen der Bankschlüssel). Der verschlossene Unterschriftsschlüssel bleibt
 * unangetastet.
 */
function ebicsStoreClientKeyring($db, int $id, \EbicsApi\Ebics\EbicsClient $client, array $bundle): array {
    $data = [];
    (new \EbicsApi\Ebics\Services\ArrayKeyringManager())->saveKeyring($client->getKeyring(), $data);
    $data[\EbicsApi\Ebics\Models\Keyring::USER_PREFIX][\EbicsApi\Ebics\Models\Keyring::SIGNATURE_PREFIX_A][\EbicsApi\Ebics\Models\Keyring::PRIVATE_KEY_PREFIX] = EBICS_SIGN_KEY_PLACEHOLDER;
    $bundle['data'] = $data;
    $db->execute(
        "UPDATE bank_account_ebics SET keyring = :keyring, mtime = now() WHERE id = :id",
        ['keyring' => ebicsKeyringPack($bundle), 'id' => $id]
    );
    return $bundle;
}

/** Hashwert (SHA-256) eines Schlüssels in der Schreibweise des INI-Briefs: "AB CD EF …" */
function ebicsKeyHash(?\EbicsApi\Ebics\Contracts\SignatureInterface $signature): string {
    if ($signature === null) {
        return '';
    }
    $crypt = new \EbicsApi\Ebics\Services\CryptService(new \EbicsApi\Ebics\Factories\Crypt\RSAFactory(), new \EbicsApi\Ebics\Factories\Crypt\AESFactory(), new \EbicsApi\Ebics\Services\RandomService());
    $hash = (new \EbicsApi\Ebics\Factories\EbicsFactoryV30())->createDigestResolver($crypt)->confirmDigest($signature);
    return strtoupper(implode(' ', str_split($hash, 2)));
}

/**
 * Stand der Einrichtung für die Oberfläche — ohne Schlüssel
 */
function ebicsPublicConfig(array $config): array {
    // Ablaufdatum der eigenen Zertifikate (alle drei laufen gleich lang)
    $validUntil = null;
    $bundle = !empty($config['keyring']) ? ebicsKeyringUnpack($config['keyring']) : null;
    $certificate = $bundle['data']['USER']['A']['CERTIFICATE'] ?? '';
    if ($certificate !== '') {
        $parsed = @openssl_x509_parse((string)base64_decode($certificate));
        if (!empty($parsed['validTo_time_t'])) {
            $validUntil = date('Y-m-d', $parsed['validTo_time_t']);
        }
    }
    return [
        'id'               => intval($config['id']),
        'bank_account_id'  => intval($config['bank_account_id']),
        'enabled'          => !empty($config['enabled']),
        'ebics_url'        => $config['ebics_url'],
        'ebics_host_id'    => $config['ebics_host_id'],
        'ebics_partner_id' => $config['ebics_partner_id'],
        'ebics_user_id'    => $config['ebics_user_id'],
        'statement_type'   => $config['statement_type'],
        'vop_optout'       => !empty($config['vop_optout']),
        'status'           => $config['status'],
        'has_keys'         => !empty($config['keyring']),
        'keys_valid_until' => $validUntil,
        'ini_sent_at'      => $config['ini_sent_at'],
        'hia_sent_at'      => $config['hia_sent_at'],
        'activated_at'     => $config['activated_at'],
        'bank_key_hashes'  => !empty($config['bank_key_hashes']) ? json_decode($config['bank_key_hashes'], true) : null,
        'last_sync'        => $config['last_sync'],
        'last_sync_error'  => $config['last_sync_error'],
        'sync_from_date'   => $config['sync_from_date'],
        'account_name'     => $config['account_name'] ?? null,
        'iban'             => $config['iban'] ?? null,
    ];
}

// ════════════════════════════════════════════════════════════
// Einrichtung
// ════════════════════════════════════════════════════════════

/**
 * EBICS-Zugang eines Bankkontos laden (ohne Schlüssel)
 *
 * @param int $data['bank_account_id'] Bankkonto-ID
 * @testdata {"bank_account_id": 1}
 */
function getEbicsConfig($data) {
    $db = DbhCompany::begin();
    $bankAccountId = intval($data['bank_account_id'] ?? 0);
    if ($bankAccountId <= 0) {
        resultInfo(false, 'VALIDATION_ERROR', 'Bankkonto-ID fehlt');
        return;
    }
    $config = ebicsConfigRow($db, $bankAccountId);
    resultInfo(true, '', ['ebics_config' => $config ? ebicsPublicConfig($config) : null]);
}

/**
 * EBICS-Zugang eines Bankkontos speichern
 *
 * Die Verbindungsdaten (Adresse, Host-ID, Kunden-ID, Teilnehmer-ID) stehen im
 * EBICS-Vertrag der Bank. Sind schon Schlüssel an die Bank gesendet, lassen sie
 * sich nicht mehr ändern — dafür den Zugang zurücksetzen (resetEbicsKeys).
 *
 * @param int    $data['bank_account_id']  Bankkonto-ID
 * @param string $data['ebics_url']        Adresse des EBICS-Servers der Bank (https://…)
 * @param string $data['ebics_host_id']    Host-ID der Bank
 * @param string $data['ebics_partner_id'] Kunden-ID (Partner-ID)
 * @param string $data['ebics_user_id']    Teilnehmer-ID (User-ID)
 * @param string $data['statement_type']   camt053 (Tagesauszug) oder camt052 (untertägig), optional
 * @param bool   $data['vop_optout']       Sammelaufträge ohne Empfängerüberprüfung senden, optional
 * @param string $data['sync_from_date']   Ab-Datum für den Umsatzabruf, optional
 * @testdata {"bank_account_id": 1, "ebics_url": "https://ebics.example-bank.de/ebics", "ebics_host_id": "EXAMPLEDE", "ebics_partner_id": "K1234567", "ebics_user_id": "T1234567"}
 */
function saveEbicsConfig($data) {
    $db = DbhCompany::begin();

    $params = [
        'bank_account_id'  => intval($data['bank_account_id'] ?? 0),
        'ebics_url'        => trim((string)($data['ebics_url'] ?? '')),
        'ebics_host_id'    => trim((string)($data['ebics_host_id'] ?? '')),
        'ebics_partner_id' => trim((string)($data['ebics_partner_id'] ?? '')),
        'ebics_user_id'    => trim((string)($data['ebics_user_id'] ?? '')),
        'statement_type'   => ($data['statement_type'] ?? '') === 'camt052' ? 'camt052' : 'camt053',
        'vop_optout'       => !empty($data['vop_optout']) ? 'true' : 'false',
        'sync_from_date'   => !empty($data['sync_from_date']) ? $data['sync_from_date'] : null,
    ];

    if ($params['bank_account_id'] <= 0) {
        resultInfo(false, 'VALIDATION_ERROR', 'Bankkonto-ID fehlt');
        return;
    }
    if ($params['ebics_url'] === '' || $params['ebics_host_id'] === '' || $params['ebics_partner_id'] === '' || $params['ebics_user_id'] === '') {
        resultInfo(false, 'VALIDATION_ERROR', 'Adresse, Host-ID, Kunden-ID und Teilnehmer-ID sind Pflichtfelder');
        return;
    }
    // Nur HTTPS; unverschlüsselt ausschließlich zu einem Testserver auf dem eigenen Rechner
    if (!preg_match('#^https://#i', $params['ebics_url']) && !preg_match('#^http://(localhost|127\.0\.0\.1)(:\d+)?(/|$)#i', $params['ebics_url'])) {
        resultInfo(false, 'VALIDATION_ERROR', 'Die Adresse des EBICS-Servers muss mit https:// beginnen');
        return;
    }

    // Eine Abfrage: anlegen oder ändern. Die Verbindungsdaten ändern sich nur,
    // solange noch keine Schlüssel zu diesen Daten bei der Bank liegen.
    $saved = $db->getOne(<<<SQL
        INSERT INTO bank_account_ebics (
            bank_account_id, enabled, ebics_url, ebics_host_id, ebics_partner_id, ebics_user_id,
            statement_type, vop_optout, sync_from_date
        ) VALUES (
            :bank_account_id, true, :ebics_url, :ebics_host_id, :ebics_partner_id, :ebics_user_id,
            :statement_type, (:vop_optout)::boolean, (:sync_from_date)::date
        )
        ON CONFLICT (bank_account_id) DO UPDATE SET
            enabled          = true,
            ebics_url        = CASE WHEN bank_account_ebics.keyring IS NULL THEN EXCLUDED.ebics_url        ELSE bank_account_ebics.ebics_url END,
            ebics_host_id    = CASE WHEN bank_account_ebics.keyring IS NULL THEN EXCLUDED.ebics_host_id    ELSE bank_account_ebics.ebics_host_id END,
            ebics_partner_id = CASE WHEN bank_account_ebics.keyring IS NULL THEN EXCLUDED.ebics_partner_id ELSE bank_account_ebics.ebics_partner_id END,
            ebics_user_id    = CASE WHEN bank_account_ebics.keyring IS NULL THEN EXCLUDED.ebics_user_id    ELSE bank_account_ebics.ebics_user_id END,
            statement_type   = EXCLUDED.statement_type,
            vop_optout       = EXCLUDED.vop_optout,
            sync_from_date   = EXCLUDED.sync_from_date,
            mtime            = now()
        RETURNING (ebics_url, ebics_host_id, ebics_partner_id, ebics_user_id)
                  IS DISTINCT FROM (:ebics_url, :ebics_host_id, :ebics_partner_id, :ebics_user_id) AS connection_locked
    SQL, $params);

    if (!empty($saved['connection_locked'])) {
        resultInfo(false, 'EBICS_CONNECTION_LOCKED', 'Zu diesem Zugang gibt es schon Schlüssel. Die Verbindungsdaten lassen sich erst ändern, nachdem der Zugang zurückgesetzt wurde.');
        return;
    }
    resultInfo(true, 'Gespeichert', ['ebics_config' => ebicsPublicConfig(ebicsConfigRow($db, $params['bank_account_id']))]);
}

/**
 * Zugangsart eines Bankkontos wählen: FinTS oder EBICS
 *
 * Beide Zugänge bleiben eingerichtet; umgeschaltet wird nur, welcher benutzt wird.
 *
 * @param int    $data['bank_account_id'] Bankkonto-ID
 * @param string $data['bank_access']     fints oder ebics
 * @testdata {"bank_account_id": 1, "bank_access": "ebics"}
 */
function setBankAccess($data) {
    $db = DbhCompany::begin();
    $bankAccountId = intval($data['bank_account_id'] ?? 0);
    $access = $data['bank_access'] ?? '';
    if ($bankAccountId <= 0 || !in_array($access, ['fints', 'ebics'], true)) {
        resultInfo(false, 'VALIDATION_ERROR', 'Bankkonto-ID und Zugangsart (fints oder ebics) sind Pflicht');
        return;
    }
    $row = $db->getOne(
        "UPDATE bank_account_ebics SET enabled = (:enabled)::boolean, mtime = now() WHERE bank_account_id = :bank_account_id RETURNING id",
        ['enabled' => $access === 'ebics' ? 'true' : 'false', 'bank_account_id' => $bankAccountId]
    );
    if (!$row && $access === 'ebics') {
        resultInfo(false, 'NO_EBICS_CONFIG', 'Für dieses Konto ist noch kein EBICS-Zugang eingerichtet');
        return;
    }
    resultInfo(true, 'Gespeichert', ['bank_access' => $access]);
}

/**
 * EBICS-Zugang eines Bankkontos löschen (samt Schlüsseln)
 *
 * Der Zugang bei der Bank bleibt bestehen und muss dort gesperrt werden, wenn
 * er nicht mehr gebraucht wird.
 *
 * @param int $data['bank_account_id'] Bankkonto-ID
 * @testdata {"bank_account_id": 1}
 */
function deleteEbicsConfig($data) {
    $db = DbhCompany::begin();
    $bankAccountId = intval($data['bank_account_id'] ?? 0);
    if ($bankAccountId <= 0) {
        resultInfo(false, 'VALIDATION_ERROR', 'Bankkonto-ID fehlt');
        return;
    }
    $db->execute("DELETE FROM bank_account_ebics WHERE bank_account_id = :bank_account_id", ['bank_account_id' => $bankAccountId]);
    resultInfo(true, 'Gelöscht');
}

/**
 * Schlüssel eines EBICS-Zugangs verwerfen und die Einrichtung neu beginnen
 *
 * Nötig, wenn die Bank die Schlüssel abgelehnt hat, das Unterschrifts-Passwort
 * vergessen wurde oder sich die Verbindungsdaten ändern. Die Bank muss den
 * Teilnehmer dafür auf "neu" zurücksetzen; danach beginnt die Einrichtung mit
 * ebicsInitialize von vorn.
 *
 * @param int $data['bank_account_id'] Bankkonto-ID
 * @testdata {"bank_account_id": 1}
 */
function resetEbicsKeys($data) {
    $db = DbhCompany::begin();
    $bankAccountId = intval($data['bank_account_id'] ?? 0);
    if ($bankAccountId <= 0) {
        resultInfo(false, 'VALIDATION_ERROR', 'Bankkonto-ID fehlt');
        return;
    }
    $db->execute(<<<SQL
        UPDATE bank_account_ebics
        SET keyring = NULL, bank_key_hashes = NULL, status = 'new',
            ini_sent_at = NULL, hia_sent_at = NULL, activated_at = NULL, mtime = now()
        WHERE bank_account_id = :bank_account_id
    SQL, ['bank_account_id' => $bankAccountId]);
    $config = ebicsConfigRow($db, $bankAccountId);
    resultInfo(true, 'Zurückgesetzt', ['ebics_config' => $config ? ebicsPublicConfig($config) : null]);
}

/**
 * EBICS: Schlüssel erzeugen und an die Bank senden (INI und HIA)
 *
 * Erster Schritt der Einrichtung. Erzeugt beim ersten Aufruf die drei
 * Schlüsselpaare und überträgt die öffentlichen Schlüssel an die Bank. Danach
 * den INI-Brief (getEbicsLetter) ausdrucken, unterschreiben und der Bank
 * schicken. Scheitert einer der beiden Aufträge, sendet ein erneuter Aufruf nur
 * den fehlenden.
 *
 * @param int    $data['bank_account_id'] Bankkonto-ID
 * @param string $data['sign_password']   Unterschrifts-Passwort (nur beim ersten Aufruf: wird festgelegt, nicht gespeichert)
 * @testdata {"bank_account_id": 1, "sign_password": "geheimes-passwort"}
 */
function ebicsInitialize($data) {
    $db = DbhCompany::begin();
    $bankAccountId = intval($data['bank_account_id'] ?? 0);
    $config = $bankAccountId > 0 ? ebicsConfigRow($db, $bankAccountId) : null;
    if (!$config) {
        resultInfo(false, 'NO_EBICS_CONFIG', 'Für dieses Konto ist noch kein EBICS-Zugang eingerichtet');
        return;
    }
    if ($config['status'] === 'active') {
        resultInfo(false, 'EBICS_ALREADY_ACTIVE', 'Der Zugang ist bereits freigeschaltet');
        return;
    }
    if (!ebicsLoadLibrary()) {
        ebicsNotInstalled();
        return;
    }

    try {
        $bundle = ebicsKeyringUnpack($config['keyring']);
        if ($bundle === null) {
            $signPassword = (string)($data['sign_password'] ?? '');
            if (mb_strlen($signPassword) < EBICS_SIGN_PASSWORD_MIN) {
                resultInfo(false, 'VALIDATION_ERROR', 'Das Unterschrifts-Passwort braucht mindestens ' . EBICS_SIGN_PASSWORD_MIN . ' Zeichen');
                return;
            }
            $company = $db->getOne("SELECT company FROM defaults");
            $bundle = ebicsCreateKeyring($config, $signPassword, trim((string)($company['company'] ?? '')));
            // Sofort speichern: gehen die Schlüssel nach dem Senden verloren, muss die Bank den Teilnehmer zurücksetzen
            $db->execute(
                "UPDATE bank_account_ebics SET keyring = :keyring, mtime = now() WHERE id = :id",
                ['keyring' => ebicsKeyringPack($bundle), 'id' => $config['id']]
            );
        }

        $client = ebicsClient($config, $bundle);

        if (empty($config['ini_sent_at'])) {
            $client->executeStandardOrder(new \EbicsApi\Ebics\Orders\INI());
            $db->execute("UPDATE bank_account_ebics SET ini_sent_at = now(), mtime = now() WHERE id = :id", ['id' => $config['id']]);
        }
        if (empty($config['hia_sent_at'])) {
            $client->executeStandardOrder(new \EbicsApi\Ebics\Orders\HIA());
            $db->execute("UPDATE bank_account_ebics SET hia_sent_at = now(), mtime = now() WHERE id = :id", ['id' => $config['id']]);
        }
        $db->execute("UPDATE bank_account_ebics SET status = 'keys_sent', mtime = now() WHERE id = :id", ['id' => $config['id']]);

        ebicsLog('Schlüssel an die Bank gesendet', ['bank_account_id' => $bankAccountId, 'host_id' => $config['ebics_host_id']]);
        resultInfo(true, 'Schlüssel gesendet', ['ebics_config' => ebicsPublicConfig(ebicsConfigRow($db, $bankAccountId))]);
    } catch (\Throwable $e) {
        ebicsLogException('Schlüsseltausch', $e, ['bank_account_id' => $bankAccountId, 'url' => $config['ebics_url']]);
        resultInfo(false, 'EBICS_ERROR', ebicsErrorText($e));
    }
}

/**
 * EBICS: INI-Brief als PDF
 *
 * Der Brief nennt die Hashwerte der drei eigenen Schlüssel. Er wird
 * ausgedruckt, unterschrieben und an die Bank geschickt; die Bank vergleicht
 * ihn mit den elektronisch übertragenen Schlüsseln und schaltet den Zugang frei.
 *
 * @param int $data['bank_account_id'] Bankkonto-ID
 * @testdata {"bank_account_id": 1}
 */
function getEbicsLetter($data) {
    $db = DbhCompany::begin();
    $bankAccountId = intval($data['bank_account_id'] ?? 0);
    $config = $bankAccountId > 0 ? ebicsConfigRow($db, $bankAccountId) : null;
    $bundle = $config ? ebicsKeyringUnpack($config['keyring']) : null;
    if (!$config || $bundle === null) {
        resultInfo(false, 'NO_EBICS_KEYS', 'Zu diesem Zugang gibt es noch keine Schlüssel');
        return;
    }
    if (!ebicsLoadLibrary() || !class_exists('FPDF')) {
        ebicsNotInstalled();
        return;
    }

    try {
        $client = ebicsClient($config, $bundle);
        $letter = (new \EbicsApi\Ebics\EbicsBankLetter())->prepareBankLetter($client->getBank(), $client->getUser(), $client->getKeyring());
        $company = $db->getOne("SELECT company FROM defaults");

        $pdf = ebicsLetterPdf($config, trim((string)($company['company'] ?? '')), [
            ['title' => 'Elektronische Unterschrift', 'order' => 'INI', 'key' => $letter->getSignatureBankLetterA()],
            ['title' => 'Authentifikation',           'order' => 'HIA', 'key' => $letter->getSignatureBankLetterX()],
            ['title' => 'Verschlüsselung',            'order' => 'HIA', 'key' => $letter->getSignatureBankLetterE()],
        ]);

        resultInfo(true, '', [
            'filename' => 'EBICS-INI-Brief-' . preg_replace('/[^A-Za-z0-9_-]/', '', $config['ebics_user_id']) . '.pdf',
            'mime'     => 'application/pdf',
            'base64'   => base64_encode($pdf),
        ]);
    } catch (\Throwable $e) {
        ebicsLogException('INI-Brief', $e, ['bank_account_id' => $bankAccountId]);
        resultInfo(false, 'EBICS_ERROR', ebicsErrorText($e));
    }
}

/**
 * INI-Brief setzen: je Schlüssel eine Seite mit Zertifikat bzw. Exponent und
 * Modulus, Hashwert und Unterschriftsfeld
 *
 * @param array  $config  Zeile aus ebicsConfigRow()
 * @param string $company Firmenname
 * @param array  $pages   [title, order, key (SignatureBankLetter)]
 * @return string PDF
 */
function ebicsLetterPdf(array $config, string $company, array $pages): string {
    // FPDF rechnet in Windows-1252
    $enc = fn($text) => iconv('UTF-8', 'Windows-1252//TRANSLIT//IGNORE', (string)$text);
    $now = date('d.m.Y H:i');

    $pdf = new \FPDF('P', 'mm', 'A4');
    $pdf->SetMargins(25, 20, 20);
    $pdf->SetAutoPageBreak(true, 20);
    $pdf->SetTitle($enc('EBICS-Initialisierungsbrief'));

    foreach ($pages as $page) {
        $key = $page['key'];
        $pdf->AddPage();

        $pdf->SetFont('Helvetica', 'B', 15);
        $pdf->Cell(0, 9, $enc('EBICS-Initialisierungsbrief (' . $page['order'] . ')'), 0, 1);
        $pdf->SetFont('Helvetica', '', 11);
        $pdf->Cell(0, 7, $enc($page['title'] . ' — Version ' . $key->getVersion()), 0, 1);
        $pdf->Ln(4);

        $rows = [
            'Datum'           => $now,
            'Firma'           => $company,
            'Host-ID'         => $config['ebics_host_id'],
            'Kunden-ID'       => $config['ebics_partner_id'],
            'Teilnehmer-ID'   => $config['ebics_user_id'],
            'Schlüssellänge'  => $key->getModulusSize() . ' Bit',
        ];
        foreach ($rows as $label => $value) {
            $pdf->SetFont('Helvetica', '', 10);
            $pdf->Cell(40, 6, $enc($label), 0, 0);
            $pdf->SetFont('Helvetica', 'B', 10);
            $pdf->Cell(0, 6, $enc($value), 0, 1);
        }
        $pdf->Ln(4);

        $block = function (string $label, string $text, int $width) use ($pdf, $enc) {
            $pdf->SetFont('Helvetica', 'B', 10);
            $pdf->Cell(0, 6, $enc($label), 0, 1);
            $pdf->SetFont('Courier', '', 8.5);
            foreach (str_split($text, $width) as $line) {
                $pdf->Cell(0, 3.8, $line, 0, 1);
            }
            $pdf->Ln(3);
        };

        if ($key->isCertified()) {
            $certificate = str_replace(['-----BEGIN CERTIFICATE-----', '-----END CERTIFICATE-----', "\r", "\n"], '', (string)$key->getCertificateContent());
            $block('Zertifikat (X.509, Base64)', trim($certificate), 76);
            $hashLabel = 'Hashwert des Zertifikats (SHA-256)';
        } else {
            $block('Exponent', strtoupper(trim($key->getExponent())), 96);
            $block('Modulus', strtoupper(trim($key->getModulus())), 96);
            $hashLabel = 'Hashwert des öffentlichen Schlüssels (SHA-256)';
        }

        $hash = strtoupper(trim($key->getKeyHash()));
        $pdf->SetFont('Helvetica', 'B', 10);
        $pdf->Cell(0, 6, $enc($hashLabel), 0, 1);
        $pdf->SetFont('Courier', 'B', 11);
        foreach (str_split($hash, 48) as $line) {
            $pdf->Cell(0, 5.5, trim($line), 0, 1);
        }
        $pdf->Ln(6);

        $pdf->SetFont('Helvetica', '', 10);
        $pdf->MultiCell(0, 5, $enc('Ich bestätige hiermit den obigen öffentlichen Schlüssel für meinen EBICS-Zugang.'));
        $pdf->Ln(14);
        $pdf->Cell(75, 5, '______________________________', 0, 0);
        $pdf->Cell(0, 5, '______________________________', 0, 1);
        $pdf->SetFont('Helvetica', '', 8);
        $pdf->Cell(75, 4, 'Ort, Datum', 0, 0);
        $pdf->Cell(0, 4, 'Name, Unterschrift', 0, 1);
    }

    return $pdf->Output('S');
}

/**
 * EBICS: Bankschlüssel abholen (HPB) und den Zugang in Betrieb nehmen
 *
 * Letzter Schritt der Einrichtung, sobald die Bank den Zugang anhand des
 * INI-Briefs freigeschaltet hat. Liefert die Hashwerte der Bankschlüssel — sie
 * sind mit den Angaben der Bank (Begrüßungsschreiben oder Webseite) zu
 * vergleichen.
 *
 * @param int $data['bank_account_id'] Bankkonto-ID
 * @testdata {"bank_account_id": 1}
 */
function ebicsActivate($data) {
    $db = DbhCompany::begin();
    $bankAccountId = intval($data['bank_account_id'] ?? 0);
    $config = $bankAccountId > 0 ? ebicsConfigRow($db, $bankAccountId) : null;
    $bundle = $config ? ebicsKeyringUnpack($config['keyring']) : null;
    if (!$config || $bundle === null || empty($config['ini_sent_at']) || empty($config['hia_sent_at'])) {
        resultInfo(false, 'NO_EBICS_KEYS', 'Zuerst müssen die Schlüssel an die Bank gesendet werden');
        return;
    }
    if (!ebicsLoadLibrary()) {
        ebicsNotInstalled();
        return;
    }

    try {
        $client = ebicsClient($config, $bundle);
        $client->executeInitializationOrder(new \EbicsApi\Ebics\Orders\HPB());
        ebicsStoreClientKeyring($db, intval($config['id']), $client, $bundle);

        $hashes = [
            'x' => ebicsKeyHash($client->getKeyring()->getBankSignatureX()),
            'e' => ebicsKeyHash($client->getKeyring()->getBankSignatureE()),
        ];
        $db->execute(<<<SQL
            UPDATE bank_account_ebics
            SET status = 'active', activated_at = now(), bank_key_hashes = (:hashes)::jsonb, mtime = now()
            WHERE id = :id
        SQL, ['hashes' => json_encode($hashes), 'id' => $config['id']]);

        ebicsLog('Zugang in Betrieb genommen', ['bank_account_id' => $bankAccountId, 'host_id' => $config['ebics_host_id']]);
        resultInfo(true, 'Freigeschaltet', ['ebics_config' => ebicsPublicConfig(ebicsConfigRow($db, $bankAccountId))]);
    } catch (\Throwable $e) {
        ebicsLogException('Bankschlüssel abholen', $e, ['bank_account_id' => $bankAccountId, 'url' => $config['ebics_url']]);
        $text = ebicsErrorText($e);
        if ($e instanceof \EbicsApi\Ebics\Contracts\EbicsResponseExceptionInterface) {
            $text = 'Die Bank hat den Zugang noch nicht freigeschaltet oder lehnt ihn ab. ' . $text;
        }
        resultInfo(false, 'EBICS_ERROR', $text);
    }
}

// ════════════════════════════════════════════════════════════
// Kontoauszüge
// ════════════════════════════════════════════════════════════

/**
 * Kontoumsätze eines Zeitraums über EBICS abrufen und importieren
 *
 * Tagesauszug camt.053 (BTF EOP/DE/camt.053/ZIP) oder untertägige Umsätze
 * camt.052 (STM/DE/camt.052/ZIP). Doppelte Umsätze erkennt der Import.
 *
 * @param object $db       Datenbankverbindung
 * @param array  $config   Zeile aus ebicsConfigRow()
 * @param string $fromDate Von-Datum (YYYY-MM-DD)
 * @param string $toDate   Bis-Datum (YYYY-MM-DD)
 * @return int Anzahl neu angelegter Umsätze
 * @throws \Throwable bei Fehlern der Bank oder der Verbindung
 */
function ebicsRunStatementSync($db, array $config, string $fromDate, string $toDate): int {
    $bundle = ebicsKeyringUnpack($config['keyring']);
    if ($bundle === null || $config['status'] !== 'active') {
        throw new \DomainException('Der EBICS-Zugang ist noch nicht fertig eingerichtet');
    }
    $client = ebicsClient($config, $bundle);

    $intraday = $config['statement_type'] === 'camt052';
    $context = (new \EbicsApi\Ebics\Contexts\BTDContext())
        ->setServiceName($intraday ? 'STM' : 'EOP')
        ->setScope('DE')
        ->setContainerType('ZIP')
        ->setMsgName($intraday ? 'camt.052' : 'camt.053');
    $context->setParserFormat(\EbicsApi\Ebics\Contracts\EbicsClientInterface::FILE_PARSER_FORMAT_ZIP_FILES);

    try {
        $result = $client->executeDownloadOrder(new \EbicsApi\Ebics\Orders\BTD(
            $context,
            new \DateTime($fromDate . ' 00:00:00'),
            new \DateTime($toDate . ' 23:59:59')
        ));
        $documents = array_values($result->getDataFiles() ?? []);
    } catch (\EbicsApi\Ebics\Exceptions\NoDownloadDataAvailableException $e) {
        // Für den Zeitraum liegt bei der Bank nichts vor — kein Fehler
        $documents = [];
    }

    $rows = camtBookedRows($documents, (string)$config['iban'], (string)$config['account_number']);
    $imported = importBankTransactionRows($db, intval($config['bank_account_id']), $rows, $fromDate, $toDate, 'ebics');

    $db->execute(
        "UPDATE bank_account_ebics SET last_sync = now(), last_sync_error = NULL, mtime = now() WHERE id = :id",
        ['id' => $config['id']]
    );
    return $imported;
}

/**
 * EBICS: Umsätze von der Bank abrufen
 *
 * Läuft ohne PIN und TAN. Zeitraum: Angabe des Aufrufers, sonst ab dem Ab-Datum
 * der Konfiguration bzw. dem Tag des letzten Abrufs bis heute.
 *
 * @param int    $data['bank_account_id'] Bankkonto-ID
 * @param string $data['from_date']       Ab-Datum (optional)
 * @param string $data['to_date']         Bis-Datum (optional, Standard: heute)
 * @testdata {"bank_account_id": 1}
 */
function ebicsSyncTransactions($data) {
    $db = DbhCompany::begin();
    $bankAccountId = intval($data['bank_account_id'] ?? 0);
    $config = $bankAccountId > 0 ? ebicsConfigRow($db, $bankAccountId) : null;
    if (!$config) {
        resultInfo(false, 'NO_EBICS_CONFIG', 'Für dieses Konto ist kein EBICS-Zugang eingerichtet');
        return;
    }
    if (!ebicsLoadLibrary()) {
        ebicsNotInstalled();
        return;
    }
    $range = fintsResolveSyncRange($data, $config);
    if ($range === null) {
        resultInfo(false, 'VALIDATION_ERROR', 'Der Zeitraum ist ungültig');
        return;
    }
    [$fromDate, $toDate] = $range;

    try {
        $imported = ebicsRunStatementSync($db, $config, $fromDate, $toDate);
        resultInfo(true, 'Synchronisiert', ['imported_count' => $imported, 'from_date' => $fromDate, 'to_date' => $toDate]);
    } catch (\Throwable $e) {
        ebicsLogException('Umsatzabruf', $e, ['bank_account_id' => $bankAccountId, 'url' => $config['ebics_url']]);
        $text = ebicsErrorText($e);
        $db->execute("UPDATE bank_account_ebics SET last_sync_error = :error, mtime = now() WHERE id = :id", ['error' => $text, 'id' => $config['id']]);
        resultInfo(false, 'EBICS_ERROR', $text);
    }
}

/**
 * Umsätze aller Konten mit freigeschaltetem EBICS-Zugang abrufen (für den
 * nächtlichen Lauf backend/cli/ebics-sync.php)
 *
 * @param object $db Datenbankverbindung der Firma
 * @return array[] je Konto: bank_account_id, name, imported_count oder error
 */
function ebicsSyncAllAccounts($db): array {
    $accounts = $db->getAll(<<<SQL
        SELECT bae.bank_account_id
        FROM bank_account_ebics bae
        JOIN bank_accounts ba ON ba.id = bae.bank_account_id
        WHERE bae.enabled AND bae.status = 'active' AND ba.obsolete IS NOT TRUE
        ORDER BY ba.sortkey
    SQL, []);

    $results = [];
    foreach ($accounts as $account) {
        $config = ebicsConfigRow($db, intval($account['bank_account_id']));
        $entry = ['bank_account_id' => intval($account['bank_account_id']), 'name' => $config['account_name']];
        try {
            [$fromDate, $toDate] = fintsResolveSyncRange([], $config);
            $entry['imported_count'] = ebicsRunStatementSync($db, $config, $fromDate, $toDate);
        } catch (\Throwable $e) {
            ebicsLogException('Umsatzabruf (Hintergrund)', $e, ['bank_account_id' => $entry['bank_account_id']]);
            $entry['error'] = ebicsErrorText($e);
            $db->execute("UPDATE bank_account_ebics SET last_sync_error = :error, mtime = now() WHERE id = :id", ['error' => $entry['error'], 'id' => $config['id']]);
        }
        $results[] = $entry;
    }
    return $results;
}

// ════════════════════════════════════════════════════════════
// Überweisungen
// ════════════════════════════════════════════════════════════

/**
 * SEPA-Überweisung(en) als pain.001.001.09 (Format der Kreditwirtschaft seit
 * Anlage 3 Version 3.7; FinTS nutzt weiter buildSepaCreditTransferPainXml)
 *
 * Unterschiede zu .03: Ausführungsdatum als ReqdExctnDt/Dt, BICFI statt BIC.
 * Ein Ausführungsdatum in der Vergangenheit oder ohne Angabe wird zu heute.
 *
 * @param string      $senderName    Kontoinhaber
 * @param string      $senderIban    IBAN des Auftraggebers
 * @param string      $senderBic     BIC des Auftraggebers (optional)
 * @param array[]     $transactions  name, iban, bic, amount, purpose, end_to_end_id
 * @param string|null $executionDate Ausführungsdatum (YYYY-MM-DD)
 * @param bool        $instant       Echtzeitüberweisung (LclInstrm INST)
 * @return array [xml, msg_id]
 */
function buildSepaCreditTransferPain09Xml(string $senderName, string $senderIban, string $senderBic, array $transactions, ?string $executionDate = null, bool $instant = false): array {
    if (empty($transactions)) {
        throw new \InvalidArgumentException('Mindestens eine Transaktion erforderlich');
    }

    $msgId    = 'OSERP' . date('YmdHis') . strtoupper(bin2hex(random_bytes(4)));
    $today    = date('Y-m-d');
    $reqdDt   = ($executionDate && $executionDate > $today) ? $executionDate : $today;
    $nbOfTx   = count($transactions);
    // Summe in Cent rechnen, damit keine Rundungsreste entstehen
    $cents    = array_sum(array_map(fn($t) => (int)round(((float)$t['amount']) * 100), $transactions));
    $ctrlSum  = number_format($cents / 100, 2, '.', '');

    $doc = new \DOMDocument('1.0', 'UTF-8');
    $el = function ($name, $text = null) use ($doc) {
        $e = $doc->createElement($name);
        if ($text !== null && $text !== '') {
            $e->appendChild($doc->createTextNode((string)$text));
        }
        return $e;
    };

    $root = $doc->createElementNS('urn:iso:std:iso:20022:tech:xsd:pain.001.001.09', 'Document');
    $doc->appendChild($root);
    $cstmr = $root->appendChild($el('CstmrCdtTrfInitn'));

    $grpHdr = $cstmr->appendChild($el('GrpHdr'));
    $grpHdr->appendChild($el('MsgId', $msgId));
    $grpHdr->appendChild($el('CreDtTm', date('Y-m-d\TH:i:s')));
    $grpHdr->appendChild($el('NbOfTxs', (string)$nbOfTx));
    $grpHdr->appendChild($el('CtrlSum', $ctrlSum));
    $grpHdr->appendChild($el('InitgPty'))->appendChild($el('Nm', mb_substr(sepaSanitizeText($senderName), 0, 70)));

    $pmtInf = $cstmr->appendChild($el('PmtInf'));
    $pmtInf->appendChild($el('PmtInfId', $msgId . '-1'));
    $pmtInf->appendChild($el('PmtMtd', 'TRF'));
    // Sammelauftrag als eine Buchung auf dem Kontoauszug, wie im Online-Banking üblich
    if ($nbOfTx > 1) {
        $pmtInf->appendChild($el('BtchBookg', 'true'));
    }
    $pmtInf->appendChild($el('NbOfTxs', (string)$nbOfTx));
    $pmtInf->appendChild($el('CtrlSum', $ctrlSum));

    $pmtTpInf = $pmtInf->appendChild($el('PmtTpInf'));
    $pmtTpInf->appendChild($el('SvcLvl'))->appendChild($el('Cd', 'SEPA'));
    if ($instant) {
        $pmtTpInf->appendChild($el('LclInstrm'))->appendChild($el('Cd', 'INST'));
    }

    $pmtInf->appendChild($el('ReqdExctnDt'))->appendChild($el('Dt', $reqdDt));
    $pmtInf->appendChild($el('Dbtr'))->appendChild($el('Nm', mb_substr(sepaSanitizeText($senderName), 0, 70)));
    $pmtInf->appendChild($el('DbtrAcct'))->appendChild($el('Id'))->appendChild($el('IBAN', $senderIban));

    $finInstnId = $pmtInf->appendChild($el('DbtrAgt'))->appendChild($el('FinInstnId'));
    if ($senderBic !== '') {
        $finInstnId->appendChild($el('BICFI', $senderBic));
    } else {
        $finInstnId->appendChild($el('Othr'))->appendChild($el('Id', 'NOTPROVIDED'));
    }
    $pmtInf->appendChild($el('ChrgBr', 'SLEV'));

    foreach ($transactions as $tx) {
        $cdtTrfTxInf = $pmtInf->appendChild($el('CdtTrfTxInf'));
        $cdtTrfTxInf->appendChild($el('PmtId'))->appendChild($el('EndToEndId', $tx['end_to_end_id']));

        $instdAmt = $el('InstdAmt', number_format((float)$tx['amount'], 2, '.', ''));
        $instdAmt->setAttribute('Ccy', 'EUR');
        $cdtTrfTxInf->appendChild($el('Amt'))->appendChild($instdAmt);

        if (!empty($tx['bic'])) {
            $cdtTrfTxInf->appendChild($el('CdtrAgt'))->appendChild($el('FinInstnId'))->appendChild($el('BICFI', $tx['bic']));
        }
        $cdtTrfTxInf->appendChild($el('Cdtr'))->appendChild($el('Nm', mb_substr(sepaSanitizeText($tx['name']), 0, 70)));
        $cdtTrfTxInf->appendChild($el('CdtrAcct'))->appendChild($el('Id'))->appendChild($el('IBAN', $tx['iban']));

        $purpose = mb_substr(sepaSanitizeText($tx['purpose'] ?? ''), 0, 140);
        if ($purpose !== '') {
            $cdtTrfTxInf->appendChild($el('RmtInf'))->appendChild($el('Ustrd', $purpose));
        }
    }

    return [$doc->saveXML(), $msgId];
}

/**
 * Überweisungsaufträge eines Kontos über EBICS an die Bank senden
 *
 * Einzelüberweisung: immer mit Empfängerüberprüfung (BTF SCT//VOI bzw. SCI//VOI
 * für Echtzeit) — sie muss danach bei der Bank freigegeben werden. Sammelauftrag:
 * ohne Überprüfung (SCT//VOO) nur, wenn am Zugang so eingestellt; er geht dann
 * mit der Unterschrift direkt in die Ausführung.
 *
 * @param object      $db            Datenbankverbindung
 * @param array[]     $orders        Zeilen aus bank_transfer_orders (gleiches Konto), mit sender_iban / sender_bic
 * @param string      $signPassword  Unterschrifts-Passwort
 * @param string|null $executionDate Ausführungsdatum für alle (Sammelauftrag), sonst das des Auftrags
 * @return array release_required (bool), count, batch_id, order_id
 * @throws \Throwable bei Fehlern — die Aufträge stehen dann auf 'rejected'
 */
function ebicsSendTransferOrders($db, array $orders, string $signPassword, ?string $executionDate = null): array {
    $ids = array_map(fn($o) => intval($o['id']), $orders);
    $idList = '{' . implode(',', $ids) . '}';
    $bankAccountId = intval($orders[0]['bank_account_id']);
    $isBatch = count($orders) > 1;

    $config = ebicsConfigRow($db, $bankAccountId);
    $bundle = $config ? ebicsKeyringUnpack($config['keyring']) : null;
    if (!$config || $bundle === null || $config['status'] !== 'active' || empty($config['enabled'])) {
        throw new \DomainException('Für dieses Konto ist kein freigeschalteter EBICS-Zugang eingerichtet');
    }
    // Vor jeder Veränderung prüfen: bei falschem Passwort bleiben die Aufträge Entwürfe
    $client = ebicsClient($config, $bundle, $signPassword);

    try {
        $company = $db->getOne("SELECT company FROM defaults");
        $senderName = trim((string)($company['company'] ?? '')) ?: 'Absender';

        // Echtzeit nur als Einzelauftrag; ein Sammelauftrag läuft als normale SEPA-Überweisung
        $instant = !$isBatch && !empty($orders[0]['instant']);
        $optOut  = $isBatch && !empty($config['vop_optout']);

        $transactions = [];
        foreach ($orders as $order) {
            $transactions[] = [
                'name'          => $order['remote_name'],
                'iban'          => strtoupper(preg_replace('/\s+/', '', (string)$order['remote_iban'])),
                'bic'           => strtoupper(preg_replace('/\s+/', '', (string)($order['remote_bic'] ?? ''))),
                'amount'        => $order['amount'],
                'purpose'       => $order['purpose'],
                // Eindeutig je Zahlung, damit sich Rückmeldungen der Bank zuordnen lassen
                'end_to_end_id' => 'OSERP-' . $order['id'] . '-' . strtoupper(bin2hex(random_bytes(3))),
            ];
        }
        $date = $executionDate ?: (!$isBatch && !empty($orders[0]['execution_date']) ? $orders[0]['execution_date'] : null);
        [$xml, $msgId] = buildSepaCreditTransferPain09Xml($senderName, (string)$orders[0]['sender_iban'], (string)($orders[0]['sender_bic'] ?? ''), $transactions, $date, $instant);

        $context = (new \EbicsApi\Ebics\Contexts\BTUContext())
            ->setServiceName($instant ? 'SCI' : 'SCT')
            ->setServiceOption($optOut ? 'VOO' : 'VOI')
            ->setMsgName('pain.001');
        $context->setFileName($msgId . '.xml');

        // Mit elektronischer Unterschrift senden; die Bank darf den Auftrag in die
        // verteilte Unterschrift (VEU) stellen, wenn noch eine Freigabe fehlt
        $requestContext = (new \EbicsApi\Ebics\Contexts\RequestContext())->setWithES(true);
        $orderData = (new \EbicsApi\Ebics\Factories\DocumentFactory())->createXml($xml);
        $result = $client->executeUploadOrder(new \EbicsApi\Ebics\Orders\BTU($context, $orderData, $requestContext));

        $orderId = null;
        try {
            $orderId = $result->getTransaction()->getInitialization()->getOrderId();
        } catch (\Throwable $ignore) {
            // Auftragsnummer der Bank ist nur eine Zusatzangabe fürs Protokoll
        }

        $batchId = $isBatch ? $msgId : null;
        $db->execute(<<<SQL
            UPDATE bank_transfer_orders
            SET status = 'submitted', submitted_at = now(), error_message = NULL,
                engine = 'ebics', batch_id = COALESCE(:batch_id, batch_id), mtime = now()
            WHERE id = ANY((:ids)::int[])
        SQL, ['batch_id' => $batchId, 'ids' => $idList]);

        ebicsLog('Überweisung gesendet', ['bank_account_id' => $bankAccountId, 'orders' => $ids, 'msg_id' => $msgId, 'order_id' => $orderId, 'vop' => $optOut ? 'VOO' : 'VOI', 'instant' => $instant]);
        return ['release_required' => !$optOut, 'count' => count($orders), 'batch_id' => $batchId, 'order_id' => $orderId];
    } catch (\Throwable $e) {
        $db->execute(<<<SQL
            UPDATE bank_transfer_orders
            SET status = 'rejected', error_message = :error, mtime = now()
            WHERE id = ANY((:ids)::int[])
        SQL, ['error' => ebicsErrorText($e), 'ids' => $idList]);
        throw $e;
    }
}

/**
 * Überweisungsaufträge zum Senden laden und prüfen
 *
 * @param object $db  Datenbankverbindung
 * @param int[]  $ids Auftrags-IDs
 * @return array [orders, error] — error ist NULL oder [Code, Meldung]
 */
function ebicsLoadTransferOrders($db, array $ids): array {
    $ids = array_values(array_unique(array_filter(array_map('intval', $ids), fn($id) => $id > 0)));
    if (!$ids) {
        return [[], ['VALIDATION_ERROR', 'Auftrags-ID fehlt']];
    }
    $orders = $db->getAll(<<<SQL
        SELECT bto.*,
               REGEXP_REPLACE(COALESCE(ba.iban, ''), '\s+', '', 'g') AS sender_iban,
               REGEXP_REPLACE(COALESCE(ba.bic, ''), '\s+', '', 'g')  AS sender_bic
        FROM bank_transfer_orders bto
        JOIN bank_accounts ba ON ba.id = bto.bank_account_id
        WHERE bto.id = ANY((:ids)::int[])
        ORDER BY bto.id
    SQL, ['ids' => '{' . implode(',', $ids) . '}']);

    if (count($orders) !== count($ids)) {
        return [[], ['NOT_FOUND', 'Auftrag nicht gefunden']];
    }
    foreach ($orders as $order) {
        // Entwürfe und abgelehnte Aufträge dürfen gesendet werden: ein abgelehnter wurde nicht ausgeführt
        if (!in_array($order['status'], ['draft', 'rejected'], true)) {
            return [[], ['NOT_SUBMITTABLE', 'Nur Entwürfe können gesendet werden']];
        }
        if ($order['bank_account_id'] !== $orders[0]['bank_account_id']) {
            return [[], ['VALIDATION_ERROR', 'Alle Aufträge müssen vom selben Bankkonto abgehen']];
        }
    }
    return [$orders, null];
}

/**
 * Gemeinsamer Ablauf für Einzel- und Sammelversand über EBICS
 */
function ebicsSubmitTransferOrders($db, array $ids, string $signPassword, ?string $executionDate): void {
    if ($signPassword === '') {
        resultInfo(false, 'VALIDATION_ERROR', 'Das Unterschrifts-Passwort fehlt');
        return;
    }
    [$orders, $error] = ebicsLoadTransferOrders($db, $ids);
    if ($error !== null) {
        resultInfo(false, $error[0], $error[1]);
        return;
    }
    if (!ebicsLoadLibrary()) {
        ebicsNotInstalled();
        return;
    }
    try {
        $result = ebicsSendTransferOrders($db, $orders, $signPassword, $executionDate);
        resultInfo(true, 'Überweisung gesendet', $result);
    } catch (\DomainException $e) {
        resultInfo(false, 'EBICS_SIGN_FAILED', $e->getMessage());
    } catch (\Throwable $e) {
        ebicsLogException('Überweisung senden', $e, ['orders' => array_column($orders, 'id')]);
        resultInfo(false, 'EBICS_ERROR', ebicsErrorText($e));
    }
}

/**
 * EBICS: Einzelüberweisung an die Bank senden
 *
 * Geht mit Empfängerüberprüfung an die Bank und muss dort noch freigegeben
 * werden (release_required = true).
 *
 * @param int    $data['transfer_order_id'] Überweisungsauftrags-ID
 * @param string $data['sign_password']     Unterschrifts-Passwort
 * @testdata {"transfer_order_id": 1, "sign_password": "geheimes-passwort"}
 */
function ebicsSubmitTransfer($data) {
    ebicsSubmitTransferOrders(DbhCompany::begin(), [intval($data['transfer_order_id'] ?? 0)], (string)($data['sign_password'] ?? ''), null);
}

/**
 * EBICS: mehrere Überweisungen als einen Sammelauftrag senden
 *
 * @param int[]  $data['transfer_order_ids'] Überweisungsauftrags-IDs (mindestens 2, gleiches Konto)
 * @param string $data['sign_password']      Unterschrifts-Passwort
 * @param string $data['execution_date']     Ausführungsdatum für alle (optional)
 * @testdata {"transfer_order_ids": [1, 2], "sign_password": "geheimes-passwort"}
 */
function ebicsSubmitTransferBatch($data) {
    $ids = is_array($data['transfer_order_ids'] ?? null) ? $data['transfer_order_ids'] : [];
    if (count($ids) < 2) {
        resultInfo(false, 'VALIDATION_ERROR', 'Mindestens 2 Auftrags-IDs sind Pflicht');
        return;
    }
    $executionDate = !empty($data['execution_date']) ? (string)$data['execution_date'] : null;
    ebicsSubmitTransferOrders(DbhCompany::begin(), $ids, (string)($data['sign_password'] ?? ''), $executionDate);
}
