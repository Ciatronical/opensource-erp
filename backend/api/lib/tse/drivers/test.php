<?php
// backend/api/lib/tse/drivers/test.php
//
// Testtreiber: eine TSE in Software, OHNE Zertifizierung.
//
// Er verhält sich nach außen wie eine echte TSE — eigener Schlüssel,
// Transaktionsnummer, Signaturzähler, Signatur über Vorgangsart und
// Vorgangsdaten — und reicht, um den ganzen Ablauf zu prüfen: Signieren,
// Beleg mit QR-Code, Ausfall, Tagesabschluss, DSFinV-K. Rechtlich zählt er
// nicht: Der Schlüssel liegt in der Datenbank, und kein Prüfinstitut hat ihn
// je gesehen. Für den Echtbetrieb muss ein Treiber einer zertifizierten TSE
// eingerichtet werden.

require_once __DIR__.'/../driver.php';

class TseDriverTest implements TseDriver
{
    /** @var array */
    private $config;

    /** @var array */
    private $state;

    public static function meta(): array
    {
        return [
            'label'     => 'Testtreiber (ohne Zertifizierung)',
            'certified' => false,
            'fields'    => [],
        ];
    }

    public function __construct(array $config, array $state)
    {
        $this->config = $config;
        $this->state  = $state;
    }

    public function setup(): array
    {
        $key = openssl_pkey_new(['private_key_type' => OPENSSL_KEYTYPE_EC, 'curve_name' => 'prime256v1']);
        if (!$key) throw new \RuntimeException('Schlüssel der Test-TSE konnte nicht erzeugt werden');

        openssl_pkey_export($key, $pem);
        $ec = openssl_pkey_get_details($key)['ec'];
        // Öffentlicher Schlüssel als unkomprimierter Kurvenpunkt (04 || X || Y)
        $point = "\x04" . str_pad($ec['x'], 32, "\0", STR_PAD_LEFT) . str_pad($ec['y'], 32, "\0", STR_PAD_LEFT);

        $this->state = [
            'private_key'        => $pem,
            'serial_number'      => hash('sha256', $point),
            'transaction_number' => 0,
            'signature_counter'  => 0,
        ];

        return [
            'serial_number'       => $this->state['serial_number'],
            'public_key'          => base64_encode($point),
            'signature_algorithm' => 'ecdsa-plain-SHA256',
            'time_format'         => 'utcTime',
            'certificate'         => null,
        ];
    }

    public function sign(string $clientId, string $processType, string $processData): array
    {
        if (!empty($this->config['simulate_outage'])) {
            throw new \RuntimeException('Test-TSE: Ausfall wird simuliert');
        }
        if (empty($this->state['private_key'])) {
            throw new \RuntimeException('Test-TSE ist nicht in Betrieb genommen');
        }

        $start  = self::now();
        $number = intval($this->state['transaction_number']) + 1;
        // Eine echte TSE zählt Start und Ende je einmal
        $counter = intval($this->state['signature_counter']) + 2;
        $end    = self::now();

        $message = implode("\x1f", [
            $processType, $processData, $clientId, $this->state['serial_number'],
            $number, $counter, $start, $end,
        ]);
        if (!openssl_sign($message, $der, $this->state['private_key'], OPENSSL_ALGO_SHA256)) {
            throw new \RuntimeException('Test-TSE: Signatur fehlgeschlagen');
        }

        $this->state['transaction_number'] = $number;
        $this->state['signature_counter']  = $counter;

        return [
            'transaction_number' => $number,
            'signature_counter'  => $counter,
            'started_at'         => $start,
            'finished_at'        => $end,
            'signature'          => base64_encode(self::derToPlain($der)),
        ];
    }

    public function state(): array
    {
        return $this->state;
    }

    /** Jetzt, UTC, mit Millisekunden (ISO 8601) */
    private static function now(): string
    {
        return (new \DateTimeImmutable('now', new \DateTimeZone('UTC')))->format('Y-m-d\TH:i:s.v\Z');
    }

    /**
     * ECDSA-Signatur von DER (SEQUENCE aus zwei INTEGER) in die „plain"-Form
     * bringen: R und S je 32 Byte hintereinander, wie sie eine TSE ausgibt.
     */
    private static function derToPlain(string $der): string
    {
        $pos = 2;
        if (ord($der[1]) & 0x80) $pos += ord($der[1]) & 0x7f;
        $parts = [];
        for ($i = 0; $i < 2; $i++) {
            $len = ord($der[$pos + 1]);
            $parts[] = str_pad(ltrim(substr($der, $pos + 2, $len), "\0"), 32, "\0", STR_PAD_LEFT);
            $pos += 2 + $len;
        }
        return $parts[0] . $parts[1];
    }
}

return TseDriverTest::class;
