<?php
// backend/api/lib/tse/driver.php
//
// Schnittstelle zwischen dem ERP und einer technischen Sicherheitseinrichtung.
//
// Ein Treiber ist eine Datei unter drivers/, die diese Schnittstelle umsetzt
// und am Ende ihren Klassennamen zurückgibt (`return MeinTreiber::class;`).
// Der Dateiname ohne .php ist der Name des Treibers in tse_devices.driver.
// Mehr braucht es nicht, um einen Anbieter anzuschließen — Abgleich,
// Aufzeichnung, Beleg, Tagesabschluss und DSFinV-K wissen nichts vom Anbieter.

interface TseDriver
{
    /**
     * Beschreibung für die Einrichtung.
     *
     * @return array{label:string, certified:bool, fields:array<array{key:string,label:string,secret?:bool}>}
     *         fields = Einstellungen, die der Anwender bei der Inbetriebnahme angibt
     */
    public static function meta(): array;

    /**
     * @param array $config Einstellungen (tse_devices.config)
     * @param array $state  Zustand des Treibers (tse_devices.state)
     */
    public function __construct(array $config, array $state);

    /**
     * TSE in Betrieb nehmen und ihre Stammdaten liefern.
     *
     * @return array{serial_number:string, public_key:string, signature_algorithm:string,
     *               time_format:string, certificate:?string}
     */
    public function setup(): array;

    /**
     * Einen Vorgang absichern (Start und Ende in einem Zug).
     *
     * Wirft eine Ausnahme, wenn die TSE nicht signieren kann — der Aufrufer
     * zeichnet den Vorgang dann als Ausfall auf.
     *
     * @param string $clientId    Kassen-Seriennummer
     * @param string $processType Vorgangsart, z. B. „Kassenbeleg-V1"
     * @param string $processData Vorgangsdaten
     * @return array{transaction_number:int, signature_counter:int, started_at:string,
     *               finished_at:string, signature:string}  Zeiten nach ISO 8601, Signatur Base64
     */
    public function sign(string $clientId, string $processType, string $processData): array;

    /**
     * Zustand, der nach setup() oder sign() gespeichert werden muss.
     */
    public function state(): array;
}
