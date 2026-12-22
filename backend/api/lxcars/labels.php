<?php
// backend/api/lxcars/labels.php
require_once __DIR__.'/../lib/platform.php';

/**
 * ZPL-Labeldruck für Fahrzeuge (grüne Plakette, Reifenetiketten)
 *
 * Verwendet den in der printers-Tabelle konfigurierten Labeldrucker.
 * Die Drucker-ID wird als Parameter übergeben.
 */

/**
 * Prüft die CUPS-Queue eines Labeldruckers, bevor Etiketten eingereiht werden
 *
 * Verwirft wartende Aufträge der Queue (Reste früherer Druckversuche, die der
 * Drucker nie abgeholt hat) und prüft per TCP, ob der Drucker erreichbar ist.
 * Verhindert, dass sich Aufträge in CUPS stapeln und bei Rückkehr des Druckers
 * dutzende Etiketten desselben Fahrzeugs ausgegeben werden.
 *
 * @param string $printerCommand z.B. "lpr -P BP730-Raw"
 * @return array|null ['host' => ..., 'cancelled' => n] wenn der Drucker nicht erreichbar ist, sonst null
 */
function labelQueueCheck($printerCommand) {
    // lpstat/cancel gibt es nur mit CUPS
    if (Platform::isWindows()) {
        return null;
    }
    if (!preg_match('/-[Pd]\s*([A-Za-z0-9_.-]+)/', $printerCommand, $m)) {
        return null; // keine CUPS-Queue erkennbar, nichts zu prüfen
    }
    $queue = $m[1];

    $pending = array_filter(preg_split('/\r?\n/', Platform::run(['lpstat', '-o', $queue])['stdout']));
    if (count($pending) > 0) {
        Platform::run(['cancel', '-a', $queue]);
    }

    $uri = str_replace("\n", ' ', Platform::run(['lpstat', '-v', $queue])['stdout']);
    if (preg_match('#socket://([^:/\s?]+)(?::(\d+))?#', $uri, $u)) {
        $host = $u[1];
        $port = intval($u[2] ?? 9100);
        $sock = @fsockopen($host, $port, $errno, $errstr, 3);
        if (!$sock) {
            return ['host' => $host, 'cancelled' => count($pending)];
        }
        fclose($sock);
    }
    return null;
}

/**
 * Druckt eine grüne Plakette (gelbes Etikett) mit Kennzeichen
 *
 * @param array $data['c_ln'] Kennzeichen
 * @param array $data['printerId'] Drucker-ID aus printers-Tabelle
 * @testdata {"c_ln": "HH-AB 1234", "printerId": 1}
 */
function printYellowLabel($data) {
    $cLn = trim($data['c_ln'] ?? '');
    $printerId = intval($data['printerId'] ?? 0);

    if (empty($cLn)) {
        echo resultInfo(false, 'VALIDATION_ERROR', 'Kennzeichen fehlt');
        return;
    }
    if (!$printerId) {
        echo resultInfo(false, 'VALIDATION_ERROR', 'Drucker-ID fehlt');
        return;
    }

    $db = DbhCompany::begin();
    $printer = $db->getOne(
        "SELECT printer_command FROM printers WHERE id = :id",
        [':id' => $printerId]
    );
    if (!$printer || empty($printer['printer_command'])) {
        echo resultInfo(false, 'PRINTER_ERROR', 'Drucker nicht gefunden oder nicht konfiguriert');
        return;
    }
    if ($err = labelQueueCheck($printer['printer_command'])) {
        echo resultInfo(false, 'PRINTER_OFFLINE', $err);
        return;
    }

    $zpl = "^XA\n";
    $zpl .= "^PON\n";
    $zpl .= "^MD25\n";
    $zpl .= "^FO340,75^A0N,115,115^FD" . $cLn . "^FS\n";
    $zpl .= "^FO340,190^A0N,35,60^FDwww.autoprofis24.de^FS\n";
    $zpl .= "^XZ";

    $dir = __DIR__ . '/../../tmp/labels';
    if (!is_dir($dir)) {
        mkdir($dir, 0755, true);
    }

    $filepath = $dir . '/yellow_label.zpl';
    file_put_contents($filepath, $zpl);

    sleep(2);
    // "-o raw" ist eine CUPS-Option; unter Windows steht alles Nötige im Druckbefehl
    $lauf = Platform::runCommandWithFile((string)$printer['printer_command'], $filepath, Platform::isWindows() ? [] : ['-o', 'raw']);
    $output = $lauf['lines'];
    $returnCode = $lauf['code'];

    if ($returnCode !== 0) {
        echo resultInfo(false, 'PRINT_ERROR', 'Druckfehler: ' . implode(' ', $output));
        return;
    }

    echo resultInfo(true, '', ['message' => 'Plakette gedruckt']);
}

/**
 * Druckt Reifenetiketten (4 Stück: VR, VL, HR, HL)
 *
 * @param array $data['c_ln'] Kennzeichen
 * @param array $data['name'] Kundenname
 * @param array $data['dim'] Reifengröße (z.B. "205/55R16 91V")
 * @param array $data['location'] Lagerort (z.B. "B1D4")
 * @param array $data['hersteller'] Fahrzeughersteller
 * @param array $data['fhz_typ'] Fahrzeugtyp
 * @param array $data['hubraum'] Hubraum in ccm
 * @param array $data['printerId'] Drucker-ID aus printers-Tabelle
 * @testdata {"c_ln": "HH-AB 1234", "name": "Mustermann", "dim": "205/55R16", "location": "B1D4", "hersteller": "VW", "fhz_typ": "Golf", "hubraum": 1984, "printerId": 1}
 */
function printTyreLabel($data) {
    /*** unbedint drin lassen ************
     * https://labelary.com/viewer.html
     *************************************/
    $cLn       = trim($data['c_ln'] ?? '');
    $name      = trim($data['name'] ?? '');
    $dim       = trim($data['dim'] ?? '');
    $location  = trim($data['location'] ?? '');
    $hersteller = trim($data['hersteller'] ?? '');
    $fhzTyp    = trim($data['fhz_typ'] ?? '');
    $hubraum   = intval($data['hubraum'] ?? 0);
    $printerId = intval($data['printerId'] ?? 0);

    if (empty($cLn)) {
        echo resultInfo(false, 'VALIDATION_ERROR', 'Kennzeichen fehlt');
        return;
    }
    if (!$printerId) {
        echo resultInfo(false, 'VALIDATION_ERROR', 'Drucker-ID fehlt');
        return;
    }

    $db = DbhCompany::begin();
    $printer = $db->getOne(
        "SELECT printer_command FROM printers WHERE id = :id",
        [':id' => $printerId]
    );
    if (!$printer || empty($printer['printer_command'])) {
        echo resultInfo(false, 'PRINTER_ERROR', 'Drucker nicht gefunden oder nicht konfiguriert');
        return;
    }
    if ($err = labelQueueCheck($printer['printer_command'])) {
        echo resultInfo(false, 'PRINTER_OFFLINE', $err);
        return;
    }

    $hubraumInLiter = $hubraum > 0 ? round($hubraum / 1000, 1) . 'L' : '';

    $dir = __DIR__ . '/../../tmp/labels';
    if (!is_dir($dir)) {
        mkdir($dir, 0755, true);
    }

    $wheels = ['VR', 'VL', 'HR', 'HL'];
    foreach ($wheels as $wheel) {
        $zpl = "^XA\n";
        $zpl .= "^PW1200\n";   // Etikettenbreite 100mm = 1200 dots (300dpi) erzwingen – Drucker-Reset beim Umzug hatte PRINT WIDTH auf 648 gesetzt (Inhalt sonst zentriert + rechts abgeschnitten)
        $zpl .= "^LL1800\n";   // Etikettenlänge 150mm = 1800 dots erzwingen – nach Drucker-Reset stand LABEL LENGTH auf 1200, Felder ab y=1200 (Radposition VR/VL/HR/HL) wurden verworfen
        $zpl .= "^LH110,0\n";  // linker Rand ~9mm (110 dots bei 300dpi); y-Ursprung 0
        $zpl .= "^CI28\n";
        $zpl .= "^FO20,200^A0N,190,190^FD" . $cLn . "^FS\n";
        $zpl .= "^FO20,400^A0N,110,110^FD" . $name . "^FS\n";
        $zpl .= "^FO20,600^A0N,180,180^FD" . $dim . "^FS\n";
        $zpl .= "^FO20,850^A0N,100,100^FD" . $location . "^FS\n";
        $zpl .= "^FO20,1000^A0N,80,80^FD" . $hersteller . "^FS\n";
        $zpl .= "^FO20,1100^A0N,80,80^FD" . $fhzTyp . "^FS\n";
        $zpl .= "^FO20,1200^A0N,80,80^FD" . $hubraumInLiter . "^FS\n";
        // Radposition (V/H + R/L) unten rechts; mit ^LH110 enden die Zeichenzellen bei x=1170 < ^PW1200
        $zpl .= "^FO560,1350^A0N,350,300^FD" . substr($wheel, 0, 1) . "^FS\n";
        $zpl .= "^FO760,1350^A0N,350,300^FD" . substr($wheel, 1, 1) . "^FS\n";
        $zpl .= "^XZ";

        $filepath = $dir . '/label_' . $wheel . '.zpl';
        file_put_contents($filepath, $zpl);

        $lauf = Platform::runCommandWithFile((string)$printer['printer_command'], $filepath);
        $output = $lauf['lines'];
        $returnCode = $lauf['code'];

        if ($returnCode !== 0) {
            echo resultInfo(false, 'PRINT_ERROR', 'Druckfehler bei ' . $wheel . ': ' . implode(' ', $output));
            return;
        }

        // Pause zwischen Labels für Druckerverarbeitung
        if ($wheel !== 'HL') {
            sleep(2);
        }
    }

    echo resultInfo(true, '', ['message' => count($wheels) . ' Reifenetikett(en) gedruckt']);
}
