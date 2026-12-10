<?php
// backend/api/immo/einvoice_guard.php
//
// Vorprüfung für XML-Dateien des E-Rechnungs-Eingangs. Nur eine Klasse, keine Funktionen auf oberster Ebene (api.call.php
// macht jede solche Funktion zur API-Aktion). Wird vom Hilfsprozess tools/oserp-immo-einvoice-read.php und von einvoice.php benutzt.

class ImmoEinvoiceGuard {

    /** Längste erlaubte Markierung <...> in Zeichen (echte Rechnungen haben kurze Tags; Zehntausende Attribute lähmen libxml minutenlang) */
    const MAX_TAG_CHARS = 8000;

    /**
     * Prüft XML-Inhalt auf Angriffsmuster, bevor ein Parser ihn sieht
     *
     * Abgelehnt wird: Dokumenttyp-Deklaration oder Entitätsdefinition (XXE, Milliarden-Lacher; echte E-Rechnungen haben nie eine),
     * Verarbeitungsanweisungen mit Stilvorlage, UTF-16/32 (Prüfmuster würden umgangen), überlange Tags.
     *
     * @param string $content Dateiinhalt
     * @param string $mime    MIME-Typ
     * @return string|null Grund (XML_DOCTYPE, XML_ENCODING, XML_TAG_TOO_LONG, XML_STYLESHEET), null = unbedenklich oder kein XML
     */
    public static function unsafeXml(string $content, string $mime): ?string {
        if (!str_contains(strtolower($mime), 'xml')) {
            return null;
        }
        if (strlen($content) >= 2 && (strncmp($content, "\xFF\xFE", 2) === 0 || strncmp($content, "\xFE\xFF", 2) === 0)) {
            return 'XML_ENCODING';
        }
        $head = substr($content, 0, 4096);
        if (strpos($head, "\0") !== false) {
            return 'XML_ENCODING';
        }
        if (preg_match('/<!(?:DOCTYPE|ENTITY|ELEMENT|ATTLIST)/i', $content)) {
            return 'XML_DOCTYPE';
        }
        if (preg_match('/<\?xml-stylesheet/i', $content)) {
            return 'XML_STYLESHEET';
        }
        if (preg_match('/<[^<>]{'.self::MAX_TAG_CHARS.'}/', $content)) {
            return 'XML_TAG_TOO_LONG';
        }
        return null;
    }
}
