<?php
// backend/api/immo/lib/latex.php
//
// LaTeX-Hilfen der Immoabrechnung: Maskieren von Daten, Umsetzen einfachen HTMLs und sicheres Übersetzen.
//
// Grundsatz: Daten werden nie in den Text einer Vorlage gespleisst. PHP schreibt sie als Makrodefinitionen in
// eine eigene Datei (immo_data.tex); die Vorlagen lesen sie über \immoget{schluessel}. Jeder Wert ist vorher
// vollständig maskiert (Sonderzeichen, Umlaute ausserhalb des Schriftumfangs, Steuerzeichen). Der Übersetzer
// läuft ohne Shell (proc_open mit Argumentliste), ohne \write18 (-no-shell-escape), mit "paranoider" Dateizugriffs-
// einstellung (openin_any=p, openout_any=p), mit Zeitgrenze und in einem eigenen Wegwerfverzeichnis.
//
// Nur Klassen, keine Funktionen auf oberster Ebene: jede dort definierte Funktion wäre über api.call.php eine
// aufrufbare API-Aktion.

class ImmoLatex {

    /** Höchstdauer eines Übersetzungslaufs in Sekunden */
    const TIMEOUT = 90;

    /** Höchstzahl der Übersetzungsläufe (für Verzeichnisse, Seitenzahl, Tabellenbreiten) */
    const MAX_RUNS = 3;

    /** Gröbste Obergrenze für einen einzelnen Wert (Zeichen); längere Texte werden abgeschnitten und mit Hinweis versehen */
    const MAX_VALUE_CHARS = 200000;

    /**
     * Die LaTeX-Pakete (Debian/Ubuntu), ohne die die Vorlagen nicht übersetzen
     *
     * Schlüssel: Datei, die TeX sucht; Wert: Paket der Distribution
     */
    const REQUIRED_FILES = [
        'scrlttr2.cls' => 'texlive-latex-recommended',
        'ngerman.ldf'  => 'texlive-lang-german',
        'german.sty'   => 'texlive-lang-german',
        'babel.sty'    => 'texlive-latex-base',
        'longtable.sty' => 'texlive-latex-base',
        'tabularx.sty' => 'texlive-latex-base',
        'array.sty'    => 'texlive-latex-base',
        'colortbl.sty' => 'texlive-latex-base',
        'booktabs.sty' => 'texlive-latex-recommended',
        'microtype.sty' => 'texlive-latex-recommended',
        'ragged2e.sty' => 'texlive-latex-recommended',
        'xcolor.sty'   => 'texlive-latex-recommended',
        'graphicx.sty' => 'texlive-latex-recommended',
        'lastpage.sty' => 'texlive-latex-extra',
        'lmodern.sty'  => 'lmodern',
        't1lmr.fd'     => 'lmodern',
    ];

    /** Zeichen ausserhalb dieser Bereiche setzt der Übersetzer nicht (T1-Schrift, inputenc utf8); sie werden zu ? */
    private const SAFE_CHARS = '/[^\x{20}-\x{7E}\x{A0}-\x{17F}\x{2013}\x{2014}\x{2018}\x{2019}\x{201A}\x{201C}\x{201D}\x{201E}\x{2022}\x{2026}\x{20AC}\x{2212}\x{2192}\x{2030}\n\t]/u';

    /**
     * Pfad des Übersetzers (pdflatex) oder null
     *
     * @return string|null
     */
    public static function binary(): ?string {
        require_once __DIR__.'/../../lib/platform.php';
        $path = Platform::bin('pdflatex');
        if ($path !== '') return $path;
        $p = '/usr/local/texlive/bin/x86_64-linux/pdflatex';
        return is_executable($p) ? $p : null;
    }

    /**
     * Prüft die Umgebung: Übersetzer da, alle nötigen Dateien auffindbar
     *
     * @return array {ok, binary, missing:[{file, package}], packages:[Paketnamen zum Nachinstallieren], install_hint}
     */
    public static function check(): array {
        $bin = self::binary();
        $missing = [];
        $kpse = null;
        $p = Platform::bin('kpsewhich');
        if ($p === '' && $bin !== null) {
            // kpsewhich liegt neben pdflatex (TeX Live außerhalb des Suchpfads, Windows)
            $neben = dirname($bin).DIRECTORY_SEPARATOR.'kpsewhich'.(Platform::isWindows() ? '.exe' : '');
            if (is_file($neben)) $p = $neben;
        }
        if ($p !== '') $kpse = $p;
        if ($bin !== null && $kpse !== null) {
            foreach (self::REQUIRED_FILES as $file => $pkg) {
                $out = [];
                $rc = 0;
                $lauf = Platform::run([$kpse, $file]);
                $out = $lauf['lines'];
                $rc = $lauf['code'];
                if ($rc !== 0 || trim((string)($out[0] ?? '')) === '') $missing[] = ['file' => $file, 'package' => $pkg];
            }
        }
        $pkgs = array_values(array_unique(array_column($missing, 'package')));
        if ($bin === null) $pkgs = array_values(array_unique(array_merge(['texlive-latex-base'], $pkgs)));
        return [
            'ok'           => $bin !== null && !$missing,
            'binary'       => $bin,
            'missing'      => $missing,
            'packages'     => $pkgs,
            'install_hint' => $pkgs ? 'sudo apt install '.implode(' ', $pkgs) : '',
        ];
    }

    // ------------------------------------------------------------------------------------------------------------------
    // Maskieren
    // ------------------------------------------------------------------------------------------------------------------

    /**
     * Maskiert einen Text vollständig für LaTeX
     *
     * Alle Zeichen mit Sonderbedeutung werden ersetzt (auch " wegen der Kurzschreibweisen von ngerman, [ ] wegen
     * optionaler Argumente, Zeilenende und Steuerzeichen). Zeichen, die die Schrift nicht kennt (Emoji, kyrillisch),
     * werden zu ?; die Übersetzung bricht deshalb nie an einem unbekannten Zeichen ab.
     *
     * @param mixed $value        Wert (Text, Zahl; null ergibt leer)
     * @param bool  $multiline    true: Leerzeile = neuer Absatz, einfacher Umbruch = Zeilenumbruch; false: Umbrüche werden zu Leerzeichen
     * @return string
     */
    public static function escape($value, bool $multiline = false): string {
        if ($value === null || is_array($value) || is_object($value)) return '';
        if (is_bool($value)) $value = $value ? 'ja' : 'nein';
        $s = (string)$value;
        if (!mb_check_encoding($s, 'UTF-8')) {
            $s = mb_convert_encoding($s, 'UTF-8', 'UTF-8, ISO-8859-1');
        }
        if (class_exists('Normalizer')) {
            $n = \Normalizer::normalize($s, \Normalizer::FORM_C);
            if (is_string($n)) $s = $n;
        }
        if (mb_strlen($s) > self::MAX_VALUE_CHARS) {
            $s = mb_substr($s, 0, self::MAX_VALUE_CHARS).' [gekürzt]';
        }
        $s = str_replace(["\r\n", "\r", "\u{2028}", "\u{2029}"], "\n", $s);
        // Steuerzeichen (ausser Zeilenumbruch und Tabulator), Null, Zeichen ohne Breite, weiches Trennzeichen
        $s = preg_replace('/[\x00-\x08\x0B\x0C\x0E-\x1F\x7F\x{80}-\x{9F}\x{200B}-\x{200F}\x{202A}-\x{202E}\x{2060}\x{FEFF}\x{00AD}]/u', '', $s) ?? '';
        $s = preg_replace(self::SAFE_CHARS, '?', $s) ?? '';
        $s = str_replace("\u{00A0}", "\x03", $s);   // erst nach der Zeichenprüfung: \x03 würde sonst zu ?
        if ($multiline) {
            $s = preg_replace("/[ \t]+/", ' ', $s) ?? '';
            $s = preg_replace("/ *\n */", "\n", $s) ?? '';
            $s = trim($s, "\n ");
            $s = preg_replace("/\n{2,}/", "\x01", $s) ?? '';
            $s = str_replace("\n", "\x02", $s);
        } else {
            $s = trim(preg_replace("/\s+/u", ' ', $s) ?? '');
        }
        $map = [
            '\\' => '\\textbackslash{}', '{' => '\\{', '}' => '\\}', '$' => '\\$', '&' => '\\&', '#' => '\\#',
            '%' => '\\%', '_' => '\\_', '~' => '\\textasciitilde{}', '^' => '\\textasciicircum{}',
            '<' => '\\textless{}', '>' => '\\textgreater{}', '|' => '\\textbar{}', '"' => '\\textquotedbl{}',
            '`' => '\\textasciigrave{}', '[' => '{[}', ']' => '{]}', '@' => '@',
        ];
        $s = strtr($s, $map);
        // geschütztes Leerzeichen (U+00A0 wurde vorab zu \x03) und Absatz-/Zeilenmarken zurücksetzen
        return str_replace(["\x01", "\x02", "\x03"], ["\n\n\\par\n", '\\newline{}', '~'], $s);
    }

    /**
     * Maskiert eine einzeilige Angabe und erlaubt geschützte Leerzeichen (U+00A0 bleibt als ~)
     *
     * @param mixed $value
     * @return string
     */
    public static function line($value): string {
        return self::escape($value, false);
    }

    /**
     * Maskiert Text mit Absätzen und Zeilenumbrüchen
     *
     * @param mixed $value
     * @return string
     */
    public static function text($value): string {
        return self::escape($value, true);
    }

    /**
     * Wandelt einfaches HTML (p, br, b, strong, i, em, u, ul, ol, li, h1-h4, div, span) in LaTeX
     *
     * Alles Unbekannte wird zu seinem Text; Skripte und Stile werden verworfen. Der Text ist über escape() maskiert.
     *
     * @param string $html HTML-Teil
     * @return string LaTeX (Absätze durch Leerzeilen getrennt)
     */
    public static function htmlToTex(string $html): string {
        $html = trim($html);
        if ($html === '') return '';
        if (!mb_check_encoding($html, 'UTF-8')) $html = mb_convert_encoding($html, 'UTF-8', 'UTF-8, ISO-8859-1');
        // Reiner Text ohne Tags: Absätze aus Leerzeilen
        if (!preg_match('/<[a-zA-Z\/][^>]*>/', $html)) {
            return self::escape(html_entity_decode($html, ENT_QUOTES | ENT_HTML5, 'UTF-8'), true);
        }
        $prev = libxml_use_internal_errors(true);
        $doc = new \DOMDocument('1.0', 'UTF-8');
        $doc->loadHTML('<?xml encoding="UTF-8"><html><body><div id="immo-root">'.$html.'</div></body></html>', LIBXML_NONET | LIBXML_NOERROR | LIBXML_NOWARNING);
        libxml_clear_errors();
        libxml_use_internal_errors($prev);
        $root = $doc->getElementById('immo-root');
        if (!$root) {
            $xp = new \DOMXPath($doc);
            $found = $xp->query('//div[@id="immo-root"]');
            $root = $found && $found->length ? $found->item(0) : null;
        }
        if (!$root) return self::escape(strip_tags($html), true);
        $blocks = [];
        $inline = '';
        self::walk($root, $blocks, $inline);
        self::flush($blocks, $inline);
        return trim(implode("\n\n", $blocks));
    }

    /** Schliesst den laufenden Absatz ab */
    private static function flush(array &$blocks, string &$inline): void {
        $t = trim($inline);
        $t = preg_replace('/(\\\\newline\{\}\s*)+$/', '', $t) ?? $t;
        $t = preg_replace('/^(\\\\newline\{\}\s*)+/', '', $t) ?? $t;
        if ($t !== '') $blocks[] = $t;
        $inline = '';
    }

    private static function walk(\DOMNode $node, array &$blocks, string &$inline, int $depth = 0): void {
        if ($depth > 40) return;
        foreach ($node->childNodes as $child) {
            if ($child instanceof \DOMText) {
                $txt = preg_replace('/\s+/u', ' ', $child->nodeValue) ?? '';
                $inline .= self::escapeKeepSpace($txt);
                continue;
            }
            if (!($child instanceof \DOMElement)) continue;
            $tag = strtolower($child->nodeName);
            switch ($tag) {
                case 'script': case 'style': case 'head': case 'title':
                    break;
                case 'br':
                    $inline .= '\\newline{}';
                    break;
                case 'p': case 'div': case 'section': case 'blockquote': case 'tr':
                    self::flush($blocks, $inline);
                    self::walk($child, $blocks, $inline, $depth + 1);
                    self::flush($blocks, $inline);
                    break;
                case 'h1': case 'h2': case 'h3': case 'h4': case 'h5': case 'h6':
                    self::flush($blocks, $inline);
                    $inner = '';
                    $sub = [];
                    self::walk($child, $sub, $inner, $depth + 1);
                    self::flush($sub, $inner);
                    if ($sub) $blocks[] = '\\immoheading{'.implode(' ', $sub).'}';
                    break;
                case 'b': case 'strong':
                    $inline .= self::wrapInline('\\textbf', $child, $depth);
                    break;
                case 'i': case 'em':
                    $inline .= self::wrapInline('\\textit', $child, $depth);
                    break;
                case 'u':
                    $inline .= self::wrapInline('\\underline', $child, $depth);
                    break;
                case 'ul': case 'ol':
                    self::flush($blocks, $inline);
                    $items = [];
                    foreach ($child->childNodes as $li) {
                        if (!($li instanceof \DOMElement) || strtolower($li->nodeName) !== 'li') continue;
                        $sb = [];
                        $si = '';
                        self::walk($li, $sb, $si, $depth + 1);
                        self::flush($sb, $si);
                        $items[] = '\\item '.implode(" \\newline{}\n", $sb);
                    }
                    if ($items) {
                        $env = $tag === 'ol' ? 'enumerate' : 'itemize';
                        $blocks[] = "\\begin{{$env}}\n".implode("\n", $items)."\n\\end{{$env}}";
                    }
                    break;
                case 'td': case 'th':
                    self::walk($child, $blocks, $inline, $depth + 1);
                    $inline .= ' ';
                    break;
                default:
                    self::walk($child, $blocks, $inline, $depth + 1);
            }
        }
    }

    private static function wrapInline(string $cmd, \DOMElement $el, int $depth): string {
        $blocks = [];
        $inner = '';
        self::walk($el, $blocks, $inner, $depth + 1);
        self::flush($blocks, $inner);
        $t = trim(implode(' ', $blocks));
        return $t === '' ? '' : $cmd.'{'.$t.'}';
    }

    /** Maskiert einen Textknoten und erhält Leerzeichen an den Rändern (zwischen Inline-Elementen wichtig) */
    private static function escapeKeepSpace(string $txt): string {
        if (trim($txt) === '') return $txt === '' ? '' : ' ';
        $lead = (strlen($txt) && $txt[0] === ' ') ? ' ' : '';
        $trail = (strlen($txt) > 1 && substr($txt, -1) === ' ') ? ' ' : '';
        $core = trim($txt);
        return $lead.self::escape($core, false).$trail;
    }

    // ------------------------------------------------------------------------------------------------------------------
    // Datendatei
    // ------------------------------------------------------------------------------------------------------------------

    /**
     * Schlüssel für \immoset: nur a-z, 0-9, Punkt, Unterstrich, Bindestrich
     *
     * @param string $key
     * @return string
     */
    public static function key(string $key): string {
        return preg_replace('/[^A-Za-z0-9_.-]/', '', $key) ?? '';
    }

    /**
     * Erzeugt eine Makrodefinition \immoset{schluessel}{wert}
     *
     * @param string $key   Schlüssel
     * @param string $tex   bereits maskierter Wert
     * @return string
     */
    public static function def(string $key, string $tex): string {
        $k = self::key($key);
        return $k === '' ? '' : '\\immoset{'.$k.'}{'.$tex."}\n";
    }

    // ------------------------------------------------------------------------------------------------------------------
    // Übersetzen
    // ------------------------------------------------------------------------------------------------------------------

    /**
     * Übersetzt eine Vorlage zu einem PDF
     *
     * @param string $templateDir Verzeichnis des Vorlagensatzes (enthält .tex, .sty, Bilder)
     * @param string $texFile     Dateiname der Vorlage im Verzeichnis (nur [A-Za-z0-9_-]+.tex)
     * @param array  $files       Zusatzdateien für den Lauf: Dateiname => Inhalt (zum Beispiel immo_data.tex, logo.png)
     * @param string|null $baseDir Grundsatz, dessen .sty-Dateien zusätzlich gefunden werden (wenn ein Eigentümersatz die Vorlage mitbringt)
     * @return array {pdf: Bytes, pages: int, runs: int, log_tail: string}
     * @throws ImmoApiFailure IMMO_PRINT_* bei fehlendem Übersetzer, fehlendem Paket, Zeitüberschreitung oder TeX-Fehler
     */
    public static function compile(string $templateDir, string $texFile, array $files, ?string $baseDir = null): array {
        $bin = self::binary();
        if ($bin === null) {
            throw new ImmoApiFailure('IMMO_PRINT_LATEX_MISSING', 'LaTeX (pdflatex) ist auf diesem Server nicht installiert', ['packages' => ['texlive-latex-base'], 'install_hint' => 'sudo apt install texlive-latex-base texlive-latex-recommended texlive-latex-extra texlive-lang-german lmodern']);
        }
        if (!preg_match('/^[A-Za-z0-9_-]+\.tex$/', $texFile) || !is_file($templateDir.'/'.$texFile)) {
            throw new ImmoApiFailure('IMMO_PRINT_TEMPLATE_MISSING', 'Die Druckvorlage ist nicht vorhanden', ['template_file' => $texFile]);
        }
        $work = rtrim(sys_get_temp_dir(), '/\\').'/oserp_immo_print_'.bin2hex(random_bytes(8));
        if (!@mkdir($work, 0700)) {
            throw new ImmoApiFailure('IMMO_PRINT_TEMP_FAILED', 'Das Arbeitsverzeichnis für den Druck konnte nicht angelegt werden');
        }
        try {
            foreach ($files as $name => $content) {
                if (!preg_match('/^[A-Za-z0-9_.-]{1,80}$/', (string)$name) || $name[0] === '.') continue;
                file_put_contents($work.'/'.$name, $content);
            }
            copy($templateDir.'/'.$texFile, $work.'/document.tex');
            // Trenner der Pfadliste: ":" unter Linux, ";" unter Windows
            $sep = Platform::pathSeparator();
            $env = Platform::baseEnv([dirname($bin)]) + [
                'HOME'         => $work,
                'TEXINPUTS'    => $work.$sep.$templateDir.$sep.($baseDir !== null && $baseDir !== $templateDir ? $baseDir.$sep : ''),
                'TEXMFOUTPUT'  => $work,
                'openin_any'   => 'p',
                'openout_any'  => 'p',
                'shell_escape' => 'f',
                'LANG'         => 'C.UTF-8',
                'max_print_line' => '4000',
                'error_line'   => '240',
                'half_error_line' => '200',
                'SOURCE_DATE_EPOCH' => (string)time(),
            ];
            $runs = 0;
            $deadline = microtime(true) + self::TIMEOUT;
            $log = '';
            $failed = false;
            for ($i = 0; $i < self::MAX_RUNS; $i++) {
                $runs++;
                $rc = self::run($bin, $work, $env, $deadline);
                $log = (string)@file_get_contents($work.'/document.log');
                if ($rc === null) {
                    throw new ImmoApiFailure('IMMO_PRINT_TIMEOUT', 'Die Erzeugung des PDF hat zu lange gedauert und wurde abgebrochen');
                }
                if ($rc !== 0 || !is_file($work.'/document.pdf')) { $failed = true; break; }
                if (!preg_match('/Rerun to get|Label\(s\) may have changed|Table widths have changed|Please rerun/i', $log)) break;
            }
            if ($failed || !is_file($work.'/document.pdf')) {
                throw self::failureFromLog($log);
            }
            $pdf = (string)file_get_contents($work.'/document.pdf');
            $pages = 0;
            if (preg_match('/Output written on document\.pdf \((\d+) page/', $log, $m)) $pages = (int)$m[1];
            if ($pdf === '' || strncmp($pdf, '%PDF', 4) !== 0) {
                throw new ImmoApiFailure('IMMO_PRINT_FAILED', 'Es wurde kein gültiges PDF erzeugt');
            }
            return ['pdf' => $pdf, 'pages' => $pages, 'runs' => $runs, 'log_tail' => implode("\n", array_slice(explode("\n", $log), -20))];
        } finally {
            // Zur Fehlersuche der Vorlagen (nur Kommandozeile): IMMO_PRINT_KEEP=1 behält das Arbeitsverzeichnis
            if (php_sapi_name() === 'cli' && getenv('IMMO_PRINT_KEEP')) {
                fwrite(STDERR, "Arbeitsverzeichnis behalten: $work\n");
            } else {
                self::rmTree($work);
            }
        }
    }

    /**
     * Ein Lauf des Übersetzers ohne Shell
     *
     * @return int|null Rückgabewert oder null bei Zeitüberschreitung
     */
    private static function run(string $bin, string $work, array $env, float $deadline): ?int {
        $cmd = [$bin, '-no-shell-escape', '-halt-on-error', '-interaction=nonstopmode', '-file-line-error', '-jobname=document', 'document.tex'];
        $null = Platform::nullDevice();
        $desc = [0 => ['file', $null, 'r'], 1 => ['file', $null, 'w'], 2 => ['file', $null, 'w']];
        $proc = @proc_open($cmd, $desc, $pipes, $work, $env);
        if (!is_resource($proc)) {
            throw new ImmoApiFailure('IMMO_PRINT_LATEX_MISSING', 'Der Übersetzer konnte nicht gestartet werden');
        }
        while (true) {
            $st = proc_get_status($proc);
            if (!$st['running']) {
                $code = $st['exitcode'];
                proc_close($proc);
                return (int)$code;
            }
            if (microtime(true) > $deadline) {
                @proc_terminate($proc, 9);
                proc_close($proc);
                return null;
            }
            usleep(20000);
        }
    }

    /**
     * Macht aus dem TeX-Protokoll einen verständlichen Fehler (fehlendes Paket, Fehlerstelle)
     *
     * @param string $log Inhalt von document.log
     * @return ImmoApiFailure
     */
    private static function failureFromLog(string $log): ImmoApiFailure {
        if (preg_match_all('/File `([^\']+\.(?:sty|cls|ldf|def|fd|clo|cfg))\' not found/', $log, $m) || preg_match_all('/Font [^\n]*? not found|(\S+\.(?:sty|cls)) not found/', $log, $m2)) {
            $files = array_values(array_unique($m[1] ?? []));
            $missing = [];
            $pkgs = [];
            foreach ($files as $f) {
                $pkg = self::REQUIRED_FILES[$f] ?? null;
                $missing[] = ['file' => $f, 'package' => $pkg];
                if ($pkg) $pkgs[] = $pkg;
            }
            if (!$pkgs) $pkgs = ['texlive-latex-extra'];
            $pkgs = array_values(array_unique($pkgs));
            return new ImmoApiFailure('IMMO_PRINT_LATEX_PACKAGE_MISSING', 'Ein LaTeX-Paket fehlt auf dem Server: '.implode(', ', $files), [
                'missing' => $missing, 'packages' => $pkgs, 'install_hint' => 'sudo apt install '.implode(' ', $pkgs),
            ]);
        }
        $err = '';
        if (preg_match('/^(?:\.\/)?[^\n:]+:(\d+): ([^\n]+)/m', $log, $m)) {
            $err = 'Zeile '.$m[1].': '.$m[2];
        } elseif (preg_match('/^! ([^\n]+)/m', $log, $m)) {
            $err = $m[1];
        }
        writeLog('immo print: TeX-Fehler: '.$err.' | '.substr(implode(' / ', array_slice(explode("\n", $log), -12)), 0, 800), true, DLOG_ERR);
        return new ImmoApiFailure('IMMO_PRINT_FAILED', 'Das PDF konnte nicht erzeugt werden', ['detail' => mb_substr($err, 0, 300)]);
    }

    /** Löscht ein Wegwerfverzeichnis samt Inhalt (keine Verknüpfungen verfolgen) */
    public static function rmTree(string $dir): void {
        if ($dir === '' || !is_dir($dir) || strpos(basename($dir), 'oserp_immo_') !== 0) return;
        foreach (scandir($dir) ?: [] as $f) {
            if ($f === '.' || $f === '..') continue;
            $p = $dir.'/'.$f;
            if (is_dir($p) && !is_link($p)) self::rmTree($p); else @unlink($p);
        }
        @rmdir($dir);
    }
}
