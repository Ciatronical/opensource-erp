<?php
// backend/api/print/template_engine.php
require_once __DIR__.'/../lib/platform.php';

/**
 * LaTeX Template Engine -- kompatibel mit kivitendo <%...%> Syntax
 *
 * Portiert die Logik aus SL::Template::Simple + SL::Template::LaTeX nach PHP.
 *
 * Features:
 * - Variable: <%variable%>, <%variable NOFORMAT%>, <%variable NOESCAPE%>
 * - Bedingungen: <%if var%>...<%else%>...<%end if%>
 * - Vergleiche: <%if var == "value"%>, <%if not var%>, <%if var =~ "pattern"%>
 * - Schleifen: <%foreach arrayname%>...<%end arrayname%>
 * - Magische Schleifenvariablen: __first__, __last__, __odd__, __counter__
 * - Punkt-Notation: <%object.property%>
 * - HTML-zu-LaTeX Konvertierung fuer Notes-Felder
 */
class LaTeXTemplateEngine {

    private $tagStart = '<%';
    private $tagEnd = '%>';
    private $tagStartQm;
    private $tagEndQm;
    private $substituteVarsRe;

    private $variables = [];
    private $arrays = [];
    private $templateDir = '';
    private $tmpDir = '/tmp';
    private $error = null;
    // Zusaetzliche Dateien (Name => Binaerinhalt), die vor dem Compile in den
    // Arbeitsordner geschrieben werden (z.B. der pro-Beleg erzeugte GiroCode-QR).
    private $extraFiles = [];
    // Laufende Nummer für Bilder aus HTML-Feldern (htmlimg1.png, htmlimg2.jpg …)
    private $htmlImageCount = 0;
    // HTML-Variablen, die als Fließtext mit Absatzabstand gesetzt werden (Brieftext)
    private $spacedHtmlVariables = [];

    // HTML-Tags zu LaTeX Mappings (aus SL::Template::LaTeX)
    private static $htmlReplace = [
        '</p>'      => "\\par\n",
        '<emptypar>' => "\\mbox{}\\par\n",
        '<ul>'      => "\\begin{itemize} ",
        '</ul>'     => "\\end{itemize} ",
        '<ol>'      => "\\begin{enumerate} ",
        '</ol>'     => "\\end{enumerate} ",
        '<li>'      => "\\item ",
        '</li>'     => " ",
        '<b>'       => "\\textbf{",
        '</b>'      => "}",
        '<strong>'  => "\\textbf{",
        '</strong>' => "}",
        '<i>'       => "\\textit{",
        '</i>'      => "}",
        '<em>'      => "\\textit{",
        '</em>'     => "}",
        '<u>'       => "\\underline{",
        '</u>'      => "}",
        '<s>'       => "\\sout{",
        '</s>'      => "}",
        '<sub>'     => "\\textsubscript{",
        '</sub>'    => "}",
        '<sup>'     => "\\textsuperscript{",
        '</sup>'    => "}",
        // \leavevmode: am Absatzanfang bricht \newline sonst mit „There's no
        // line here to end“ ab
        '<br/>'     => "\\leavevmode\\newline ",
        '<br>'      => "\\leavevmode\\newline ",
    ];

    /**
     * Konstruktor
     *
     * @param string $templateDir Verzeichnis mit den .tex Templates
     * @param string $tmpDir Temporaeres Verzeichnis fuer LaTeX-Kompilierung
     */
    public function __construct(string $templateDir, string $tmpDir = '/tmp') {
        $this->templateDir = rtrim($templateDir, '/');
        // Die Vorgabe "/tmp" gibt es unter Windows nicht
        if (Platform::isWindows() && !is_dir($tmpDir)) {
            $tmpDir = sys_get_temp_dir();
        }
        $this->tmpDir = rtrim($tmpDir, '/\\');
        $this->setTagStyle('<%', '%>');
    }

    /**
     * Setzt Tag-Style (z.B. fuer custom tag-style config in Templates)
     */
    private function setTagStyle(string $start, string $end) {
        $this->tagStart = $start;
        $this->tagEnd = $end;
        $this->tagStartQm = preg_quote($start, '/');
        $this->tagEndQm = preg_quote($end, '/');
        $this->substituteVarsRe = '/' . $this->tagStartQm . '(.+?)' . $this->tagEndQm . '/';
    }

    /**
     * Setzt flache Variablen (Key-Value)
     */
    public function setVariables(array $vars) {
        $this->variables = $vars;
    }

    /**
     * Setzt Array-Variablen fuer foreach-Schleifen
     * Format: ['varname' => [val0, val1, val2, ...], ...]
     */
    public function setArrays(array $arrays) {
        $this->arrays = $arrays;
    }

    /**
     * HTML-Variablen als Fließtext setzen: Zwischen Absätzen steht ein
     * halber Zeilenabstand, ein leerer Absatz aus dem Editor wird eine
     * Leerzeile. Für den Brieftext; in Belegen (Positionstexte, Bemerkungen)
     * bleibt es beim engen Satz, damit sich bestehende Drucke nicht ändern.
     *
     * @param array $names Variablennamen, z. B. ['body']
     */
    public function setSpacedHtmlVariables(array $names) {
        $this->spacedHtmlVariables = $names;
    }

    /**
     * Gibt den letzten Fehler zurueck
     */
    public function getError(): ?string {
        return $this->error;
    }

    // ===== LaTeX Escaping =====

    /**
     * Escaped LaTeX-Sonderzeichen (Port von quote_special_chars in SL::Locale)
     */
    private function escapeLatex(string $value): string {
        // Port der Tabelle [Template/LaTeX] aus kivitendo locale/de/special_chars.
        // strtr() ersetzt in einem Durchgang (laengster Treffer zuerst), daher
        // kein Doppel-Escaping des Backslashs noetig.
        static $map = [
            '\\'          => '\\textbackslash ',
            '<pagebreak>' => '',
            '&'           => '\\&',
            "\n"          => '\\newline ',
            "\r"          => '',
            '"'           => "''",          // " ist unter german.sty ein aktives Zeichen
            '$'           => '\\$',
            '<bullet>'    => '$\\bullet$',
            '%'           => '\\%',
            '_'           => '\\_',
            '#'           => '\\#',
            '^'           => '\\^\\ ',
            '{'           => '\\{',
            '}'           => '\\}',
            '<'           => '$<$',         // in OT1 sonst als "¡" gesetzt
            '>'           => '$>$',         // in OT1 sonst als "¿" gesetzt
            '£'           => '\\pounds ',
            '±'           => '$\\pm$',
            '²'           => '$^2$',
            '³'           => '$^3$',
            '°'           => '$^\\circ$',
            '§'           => '\\S{}',          // {} statt Leerzeichen: TeX verschluckt sonst das folgende Leerzeichen („§ 13b“ → „§13b“)
            '®'           => '{\\textregistered}',
            '©'           => '{\\textcopyright}',
            '~'           => '{\\raisebox{0.5ex}{\\texttildelow}}',
            "\xC2\xAD"    => '\\-',          // weiches Trennzeichen
            "\xC2\xA0"    => '~',             // geschuetztes Leerzeichen
            '➔'           => '$\\rightarrow$',
            '→'           => '$\\rightarrow$',
            '←'           => '$\\leftarrow$',
            '↔'           => '$\\leftrightarrow$',
            '↕'           => '$\\updownarrow$',
            '|'           => '{\\textbar}',
            '−'           => '{\\textemdash}',
            '≤'           => '$\\leq$',
            '≥'           => '$\\geq$',
            '‐'           => '{}-{}',
            '‑'           => '{}-{}',
            "\xE2\x80\x8B" => '{\\hspace{0pt}}', // Nullbreiten-Leerzeichen
            'Ω'           => '$\\Omega$',
            'μ'           => '{\\textmu}',
            'Δ'           => '$\\Delta$',
            'λ'           => '$\\lambda$',
            'Ø'           => '{\\O}',
            'ø'           => '{\\o}',
        ];
        $value = strtr($value, $map);
        // Uebrige Steuerzeichen entfernen (Zeilenumbrueche sind bereits \newline)
        return preg_replace('/[\x00-\x1f]/', '', $value);
    }

    /**
     * Öffentlicher Zugriff auf LaTeX-Escaping
     */
    public function escapeLatexPublic(string $value): string {
        return $this->escapeLatex($value);
    }

    /**
     * Konvertiert HTML-Markup (aus Notes/tiptap) nach LaTeX
     * Port von _format_html aus SL::Template::LaTeX
     */
    private function formatHtmlToLatex(string $content, bool $spaced = false): string {
        // Whitespace normalisieren
        $content = preg_replace('/\r+/', '', $content);
        $content = preg_replace('/\n+/', ' ', $content);
        $content = preg_replace('/(?:&nbsp;|\s)+/', ' ', $content);
        $content = preg_replace('/(?:&nbsp;|\s)+$/', '', $content);
        // Leere Tags am Ende entfernen
        $content = preg_replace('/(?:<br\/?>)+$/', '', $content);
        $content = preg_replace('/<ul>\s*<\/ul>|<ol>\s*<\/ol>/i', '', $content);
        $content = preg_replace('/(?:<p>\s*<\/p>\s*)+\z/im', '', $content);
        // Fließtext: leerer Absatz (zweimal Enter im Editor) = Leerzeile
        // (auch ein Absatz, in dem nur ein Zeilenumbruch steht)
        if ($spaced) $content = preg_replace('/<p[^>]*>(?:\s|<br\s*\/?>)*<\/p>/i', '<emptypar>', $content);

        // In Tags und Text aufteilen, Tags ersetzen, Text escapen
        $parts = preg_split('/(<.*?>)/', $content, -1, PREG_SPLIT_DELIM_CAPTURE | PREG_SPLIT_NO_EMPTY);
        $result = '';
        foreach ($parts as $part) {
            if (strncasecmp($part, '<img', 4) === 0) {
                $result .= $this->htmlImageToLatex($part);
            } elseif (substr($part, 0, 1) === '<') {
                $tag = preg_replace('/ +/', '', $part);
                $result .= self::$htmlReplace[strtolower($tag)] ?? '';
            } else {
                $result .= $this->escapeLatex(html_entity_decode($part, ENT_QUOTES, 'UTF-8'));
            }
        }

        // Trailing newlines entfernen
        $result = preg_replace('/(?:[\n\s]|(?:\\\\leavevmode)?\\\\newline\s)+$/', '', $result);
        $result = preg_replace('/^\s+/', '', $result);

        // Fließtext: Absatzabstand nur für diesen Text, in einer Gruppe —
        // der Rest der Vorlage (Anschrift, Grußformel) behält seinen Satz
        if ($spaced && $result !== '') {
            $result = "{\\setlength{\\parskip}{0.5\\baselineskip}%\n" . $result . "\\par}";
        }

        return $result;
    }

    /**
     * Eingebettetes Bild aus dem HTML-Editor (<img src="data:image/…;base64,…">)
     * als Datei in den Arbeitsordner legen und per \includegraphics setzen.
     * data-width="50" = Prozent der Zeilenbreite; ohne Angabe die natürliche
     * Größe (96 dpi), höchstens Zeilenbreite. Die Höhe ist nur so weit
     * begrenzt, dass das Bild auf eine Seite passt — eine engere Grenze würde
     * Hochformat-Fotos trotz eingestellter Breite schmaler drucken.
     * Bilder mit externer Adresse werden nicht geladen und entfallen.
     */
    private function htmlImageToLatex(string $tag): string {
        if (!preg_match('#\bsrc="data:image/(png|jpe?g|gif|webp);base64,([^"]+)"#i', $tag, $m)) return '';
        $bytes = base64_decode(preg_replace('/\s+/', '', $m[2]), true);
        $info  = $bytes !== false ? @getimagesizefromstring($bytes) : false;
        if (!$info) return '';
        $ext = strtolower($m[1]) === 'png' ? 'png' : (in_array(strtolower($m[1]), ['jpg', 'jpeg'], true) ? 'jpg' : null);
        if ($ext === null) {
            // pdflatex kennt nur PNG/JPEG/PDF: GIF und WebP als PNG ablegen
            $img = function_exists('imagecreatefromstring') ? @imagecreatefromstring($bytes) : false;
            if (!$img) return '';
            ob_start();
            imagepng($img);
            $bytes = ob_get_clean();
            $ext = 'png';
        }
        $name = 'htmlimg' . (++$this->htmlImageCount) . '.' . $ext;
        $this->addExtraFile($name, $bytes);

        if (preg_match('/\bdata-width="(\d+)"/', $tag, $w)) {
            $width = sprintf('%.2f\\linewidth', max(5, min(100, intval($w[1]))) / 100);
        } else {
            $pt = round($info[0] * 0.75, 1);
            $width = "\\ifdim {$pt}pt>\\linewidth\\linewidth\\else {$pt}pt\\fi";
        }
        return "\\par\\smallskip\\noindent\\includegraphics[width={$width},height=0.9\\textheight,keepaspectratio]{{$name}}\\par\\smallskip\n";
    }

    // ===== Variable Resolution =====

    /**
     * Liest eine Variable (Port von _get_loop_variable aus SL::Template::Simple)
     *
     * Unterstuetzt Punkt-Notation fuer verschachtelte Objekte: object.property
     * Bei Schleifen: Indiziert in das Array mit den aktuellen Indices
     */
    private function getLoopVariable(string $var, bool $getArray, array $indices) {
        $methods = [];
        if (strpos($var, '.') !== false) {
            $parts = explode('.', $var);
            $var = array_shift($parts);
            $methods = $parts;
        }

        // Array-Zugriff oder flache Variable?
        if (($getArray || !empty($indices)) && isset($this->arrays[$var]) && is_array($this->arrays[$var])) {
            $value = $this->arrays[$var];
        } else {
            $value = $this->variables[$var] ?? '';
        }

        // Durch Indices navigieren (fuer verschachtelte Schleifen)
        foreach ($indices as $idx) {
            if (!is_array($value)) break;
            $value = $value[$idx] ?? '';
        }

        // Punkt-Notation: in Sub-Keys navigieren
        foreach ($methods as $method) {
            if (is_array($value)) {
                $value = $value[$method] ?? '';
            } else {
                $value = '';
                break;
            }
        }

        return $value;
    }

    // ===== Template Parsing =====

    /**
     * Ersetzt <%variable%> Tags durch Werte (Port von substitute_vars)
     */
    private function substituteVars(string $text, array $indices = []): string {
        while (preg_match($this->substituteVarsRe, $text, $matches, PREG_OFFSET_CAPTURE)) {
            $fullMatch = $matches[0][0];
            $offset = $matches[0][1];
            $inner = trim($matches[1][0]);

            // Variable + Optionen trennen
            $parts = preg_split('/\s+/', $inner);
            $varName = $parts[0];
            $options = array_flip(array_slice($parts, 1));

            $value = $this->getLoopVariable($varName, false, $indices);
            if (is_array($value)) {
                $value = count($value);
            }
            $value = (string)$value;

            if (!isset($options['NOESCAPE'])) {
                // Pruefen ob HTML enthalten
                if ($value !== strip_tags($value)) {
                    $value = $this->formatHtmlToLatex($value, in_array($varName, $this->spacedHtmlVariables, true));
                } else {
                    $value = $this->escapeLatex($value);
                }
            }

            $text = substr_replace($text, $value, $offset, strlen($fullMatch));
        }

        return $text;
    }

    /**
     * Findet das passende <%end%> Tag (Port von find_end aus SL::Template::LaTeX)
     *
     * Beruecksichtigt verschachtelte if/foreach Bloecke.
     * Behandelt <%else%> als Block-Trenner auf Tiefe 1.
     *
     * @return array|null [$block, $remainingText] oder null bei Fehler
     */
    private function findEnd(string $text, int $pos, ?string $var, bool $not): ?array {
        $tagStartLen = strlen($this->tagStart);
        $depth = 1;

        while ($pos < strlen($text)) {
            $pos++;
            if (substr($text, $pos - 1, $tagStartLen) !== $this->tagStart) {
                continue;
            }

            $keywordPos = $pos - 1 + $tagStartLen;

            if (substr($text, $keywordPos, 2) === 'if' || substr($text, $keywordPos, 7) === 'foreach') {
                $depth++;
            } elseif (substr($text, $keywordPos, 4) === 'else' && $depth === 1) {
                // else-Block: Text vor else zurueckgeben, Rest als neuen if-Block umbauen
                if (!$var) {
                    $this->error = "{$this->tagStart}else{$this->tagEnd} outside of if block.";
                    return null;
                }

                $block = substr($text, 0, $pos - 1);
                $text = substr($text, $pos - 1);
                // else-Tag entfernen
                $text = preg_replace('/^' . $this->tagStartQm . '.+?' . $this->tagEndQm . '/', '', $text);
                // In invertierten if-Block umwandeln
                $notStr = $not ? " " : "not ";
                $text = $this->tagStart . 'if ' . $notStr . $var . $this->tagEnd . $text;

                return [$block, $text];

            } elseif (substr($text, $keywordPos, 3) === 'end') {
                $depth--;
                if ($depth === 0) {
                    $block = substr($text, 0, $pos - 1);
                    $text = substr($text, $pos - 1);
                    // end-Tag entfernen
                    $text = preg_replace('/^' . $this->tagStartQm . '.+?' . $this->tagEndQm . '/', '', $text);
                    return [$block, $text];
                }
            }
        }

        return null;
    }

    /**
     * Verarbeitet <%if ...%> Block (Port von _parse_block_if)
     *
     * Unterstuetzt: <%if var%>, <%if not var%>, <%if var == "val"%>, <%if var != "val"%>, <%if var =~ "pattern"%>
     *
     * @param string &$contents Restlicher Template-Inhalt (wird modifiziert)
     * @param string &$newContents Bisherige Ausgabe (wird ergaenzt)
     * @param int $posIf Position des <%if im Text
     * @param array $indices Aktuelle Schleifen-Indices
     * @return bool Erfolg
     */
    private function parseBlockIf(string &$contents, string &$newContents, int $posIf, array $indices): bool {
        // Text vor dem if-Block substituieren und anhaengen
        $newContents .= $this->substituteVars(substr($contents, 0, $posIf), $indices);
        $contents = substr($contents, $posIf);

        // if-Tag parsen: <%if [not] varname [== "value"]%>
        $pattern = '/^(' . $this->tagStartQm . 'if'
            . '\s+'
            . '(not\b|\!)?\s*'           // Negierung
            . '(\b.+?\b)'                // Variablenname
            . '('                         // Optionaler Vergleich
            .   '\s*'
            .   '([!=])'                 // Negierung des Vergleichs
            .   '([=~])'                 // Art des Vergleichs
            .   '\s*'
            .   '(?:"(.*?)"|(\b.+?\b))'  // Quoted String oder Bareword
            . ')?'
            . '\s*'
            . $this->tagEndQm . ')/x';

        if (!preg_match($pattern, $contents, $m)) {
            $this->error = "Malformed {$this->tagStart}if{$this->tagEnd}.";
            return false;
        }

        $fullTag = $m[1];
        $not = !empty($m[2]);
        $var = $m[3];
        $comparison = $m[4] ?? null;
        $operatorNeg = $m[5] ?? null;
        $operatorType = $m[6] ?? null;
        $quotedWord = $m[7] ?? null;
        $bareword = $m[8] ?? null;

        if ($operatorNeg === '!') {
            $not = !$not;
        }

        // Tag aus contents entfernen
        $contents = substr($contents, strlen($fullTag));

        // Block bis <%end%> finden (inkl. else-Handling)
        $varComparison = $var . ($comparison ?? '');
        $result = $this->findEnd($contents, 0, $varComparison, $not);
        if ($result === null) {
            if (!$this->error) {
                $this->error = "Unclosed {$this->tagStart}if{$this->tagEnd}.";
            }
            return false;
        }
        [$block, $contents] = $result;

        // Bedingung auswerten
        $value = $this->getLoopVariable($var, false, $indices);
        if (is_array($value)) {
            $value = count($value);
        }

        $hit = false;
        if ($operatorType) {
            $compareTo = $bareword ? $this->getLoopVariable($bareword, false, $indices) : $quotedWord;
            if ($operatorType === '=') {
                // Stringvergleich
                $hit = ($not && $value !== $compareTo) || (!$not && $value === $compareTo);
            } else {
                // Regex-Match
                $match = @preg_match('/' . $compareTo . '/i', (string)$value);
                $hit = ($not && !$match) || (!$not && $match);
            }
        } else {
            // Einfacher Wahrheitstest
            $hit = ($not && !$value) || (!$not && $value);
        }

        if ($hit) {
            $newText = $this->parseBlock($block, $indices);
            if ($newText === null) return false;
            $newContents .= $newText;
        }

        return true;
    }

    /**
     * Verarbeitet <%foreach var%> Schleife (Port von parse_foreach)
     *
     * Setzt magische Variablen: __first__, __last__, __odd__, __counter__
     */
    private function parseForEach(string $var, string $block, array $indices): string {
        $newContents = '';
        $ary = $this->getLoopVariable($var, true, $indices);

        if (!is_array($ary)) {
            return $newContents;
        }

        $count = count($ary);
        for ($i = 0; $i < $count; $i++) {
            // Magische Variablen setzen
            $this->variables['__first__'] = ($i === 0) ? 1 : 0;
            $this->variables['__last__'] = ($i + 1 === $count) ? 1 : 0;
            $this->variables['__odd__'] = (($i + 1) % 2 === 1) ? 1 : 0;
            $this->variables['__counter__'] = $i + 1;

            $newText = $this->parseBlock($block, array_merge($indices, [$i]));
            if ($newText === null) return '';
            $newContents .= $newText;
        }

        // Magische Variablen aufraeumen
        unset(
            $this->variables['__first__'],
            $this->variables['__last__'],
            $this->variables['__odd__'],
            $this->variables['__counter__']
        );

        return $newContents;
    }

    /**
     * Hauptparser -- verarbeitet einen Template-Block rekursiv
     * Port von parse_block aus SL::Template::Simple
     *
     * Sucht nach <%if und <%foreach Tags, verarbeitet den naechsten.
     * Alles andere wird durch substituteVars geschickt.
     */
    private function parseBlock(string $contents, array $indices = []): ?string {
        $newContents = '';

        while ($contents !== '') {
            $posIf = strpos($contents, $this->tagStart . 'if');
            $posForeach = strpos($contents, $this->tagStart . 'foreach');

            // Keine weiteren Kontrollstrukturen? Rest substituieren
            if ($posIf === false && $posForeach === false) {
                $newContents .= $this->substituteVars($contents, $indices);
                break;
            }

            // foreach kommt zuerst (oder if nicht vorhanden)
            if ($posIf === false || ($posForeach !== false && $posIf > $posForeach)) {
                $newContents .= $this->substituteVars(substr($contents, 0, $posForeach), $indices);
                $contents = substr($contents, $posForeach);

                // foreach-Tag parsen
                $foreachPattern = '/^(' . $this->tagStartQm . 'foreach\s+(.+?)' . $this->tagEndQm . ')/';
                if (!preg_match($foreachPattern, $contents, $m)) {
                    $this->error = "Malformed {$this->tagStart}foreach{$this->tagEnd}.";
                    return null;
                }

                $var = $m[2];
                $contents = substr($contents, strlen($m[1]));

                // Block bis <%end%> finden
                $result = $this->findEnd($contents, 0, null, false);
                if ($result === null) {
                    if (!$this->error) {
                        $this->error = "Unclosed {$this->tagStart}foreach{$this->tagEnd}.";
                    }
                    return null;
                }
                [$block, $contents] = $result;

                $newText = $this->parseForEach($var, $block, $indices);
                $newContents .= $newText;

            } else {
                // if kommt zuerst
                if (!$this->parseBlockIf($contents, $newContents, $posIf, $indices)) {
                    return null;
                }
            }
        }

        return $newContents;
    }

    // ===== Public API =====

    /**
     * Liest und verarbeitet ein Template
     *
     * @param string $templateFile Dateiname relativ zum templateDir (z.B. 'invoice.tex')
     * @return string|false Verarbeiteter LaTeX-String oder false bei Fehler
     */
    public function parse(string $templateFile) {
        $filePath = $this->templateDir . '/' . basename($templateFile);
        if (!file_exists($filePath)) {
            $this->error = "Template not found: $filePath";
            return false;
        }

        $content = file_get_contents($filePath);
        if ($content === false) {
            $this->error = "Cannot read template: $filePath";
            return false;
        }

        return $this->parseString($content);
    }

    /**
     * Verarbeitet einen Template-Inhalt, der nicht als Datei vorliegt
     *
     * Der Vorlageneditor erzeugt die Vorlage aus einem Design und kompiliert
     * sie fuer die Vorschau direkt, ohne sie erst in den Vorlagensatz zu
     * schreiben. Ressourcen (Bilder, .sty) kommen weiterhin aus templateDir.
     *
     * @param string $content Vollstaendiger Template-Text mit <%...%>-Tags
     * @return string|false Verarbeiteter LaTeX-String oder false bei Fehler
     */
    public function parseString(string $content) {
        // Erste Zeile pruefen auf tag-style config (wie in kivitendo)
        $firstLine = strtok($content, "\n");
        if (preg_match('/([^\s]+)set-tag-style([^\s]+)/', $firstLine, $m)) {
            if ($m[1] !== $m[2]) {
                $this->setTagStyle($m[1], $m[2]);
            }
        }

        $result = $this->parseBlock($content);
        if ($result === null) {
            return false;
        }

        return $result;
    }

    /**
     * Kompiliert einen LaTeX-String zu PDF
     *
     * @param string $latexContent Vollstaendiger LaTeX-Inhalt
     * @return string|false Pfad zur PDF-Datei oder false bei Fehler
     */
    /**
     * Legt eine Zusatzdatei fest, die vor dem Compile in den Arbeitsordner
     * geschrieben wird (z.B. das pro-Beleg erzeugte GiroCode-QR-PNG).
     */
    public function addExtraFile(string $name, string $content): void {
        $this->extraFiles[$name] = $content;
    }

    public function compile(string $latexContent) {
        // Einzigartiges Temp-Verzeichnis erstellen
        $workDir = $this->tmpDir . '/oserp_print_' . uniqid('', true);
        if (!mkdir($workDir, 0755, true)) {
            $this->error = "Cannot create temp directory: $workDir";
            return false;
        }

        // Template-Ressourcen verlinken (Bilder, firma/, .sty Dateien)
        $this->symlinkTemplateResources($workDir);

        // Durchgestrichener Text (<s> → \sout) braucht das Paket ulem; fehlt es
        // in der Vorlage, bricht der Satz mit „Undefined control sequence“ ab
        if (strpos($latexContent, '\\sout{') !== false && strpos($latexContent, '{ulem}') === false) {
            $latexContent = preg_replace('/\\\\begin\{document\}/', '\\\\usepackage[normalem]{ulem}' . "\n" . '\\\\begin{document}', $latexContent, 1);
        }

        // .tex Datei schreiben
        $texFile = $workDir . '/document.tex';
        file_put_contents($texFile, $latexContent);

        // Zusatzdateien (z.B. GiroCode-QR-PNG) in den Arbeitsordner legen,
        // damit \includegraphics{giroqr.png} sie findet.
        foreach ($this->extraFiles as $name => $content) {
            file_put_contents($workDir . '/' . basename($name), $content);
        }

        // TEXINPUTS setzen damit \input{} funktioniert. Der Trenner ist unter
        // Windows ";" (ein ":" steckt dort schon im Laufwerksbuchstaben); TeX
        // versteht auf beiden Systemen Schrägstriche.
        $sep = Platform::pathSeparator();
        $texinputs = str_replace('\\', '/', $workDir) . $sep . str_replace('\\', '/', $this->templateDir) . $sep;

        // latexmk ausfuehren — ohne Shell, Pfad aus Platform::bin()
        $umgebung = ['TEXINPUTS' => $texinputs];
        if (!Platform::isWindows()) {
            $umgebung['PATH'] = '/usr/local/bin:/usr/bin:/bin';
        }
        $latexmk = Platform::bin('latexmk');
        $lauf = Platform::run(
            ['' !== $latexmk ? $latexmk : 'latexmk', '-pdf', '-interaction=nonstopmode', 'document.tex'],
            ['cwd' => $workDir, 'env' => $umgebung]
        );
        $output = $lauf['started'] ? $lauf['lines'] : ['latexmk: not found'];
        $returnCode = $lauf['started'] ? $lauf['code'] : 127;

        $pdfFile = $workDir . '/document.pdf';
        if (!file_exists($pdfFile)) {
            $this->error = "LaTeX compilation failed (exit code: $returnCode)\n";
            $this->error .= implode("\n", array_slice($output, -30));
            // LaTeX-Log anhaengen falls vorhanden
            $logFile = $workDir . '/document.log';
            if (file_exists($logFile)) {
                $logContent = file_get_contents($logFile);
                // Nur die letzten 50 Zeilen des Logs
                $logLines = explode("\n", $logContent);
                $this->error .= "\n\n--- LaTeX Log (last 50 lines) ---\n";
                $this->error .= implode("\n", array_slice($logLines, -50));
            }
            return false;
        }

        return $pdfFile;
    }

    /**
     * Verlinkt Template-Ressourcen ins Arbeitsverzeichnis
     */
    private function symlinkTemplateResources(string $workDir) {
        // firma/ Verzeichnis
        $firmaDir = $this->templateDir . '/firma';
        if (is_dir($firmaDir)) {
            $this->linkResource($firmaDir, $workDir . '/firma');
        }

        // images/ Verzeichnis (fuer Hintergrundbilder etc.)
        $imagesDir = $this->templateDir . '/images';
        if (is_dir($imagesDir)) {
            $this->linkResource($imagesDir, $workDir . '/images');
        }

        // .sty Dateien und Bilder
        $extensions = ['*.sty', '*.png', '*.jpg', '*.pdf'];
        foreach ($extensions as $ext) {
            foreach (glob($this->templateDir . '/' . $ext) as $file) {
                $basename = basename($file);
                if (!file_exists($workDir . '/' . $basename)) {
                    $this->linkResource($file, $workDir . '/' . $basename);
                }
            }
        }
    }

    /**
     * Stellt eine Vorlagen-Ressource im Arbeitsordner bereit
     *
     * Linux: symbolischer Link. Windows: Dateien werden kopiert (Links brauchen
     * dort ein eigenes Recht); Verzeichnisse werden ausgelassen — TeX findet
     * firma/… und images/… über TEXINPUTS im Vorlagenordner. Bewusst keine
     * Junctions: removeDir() würde ihnen beim Aufräumen in die Vorlage folgen.
     */
    private function linkResource(string $target, string $link): void {
        if (!Platform::isWindows()) {
            symlink($target, $link);
            return;
        }
        if (is_file($target)) {
            @copy($target, $link);
        }
    }

    /**
     * Kompletter Workflow: Template parsen + LaTeX kompilieren
     *
     * @param string $templateFile Template-Dateiname
     * @return string|false Pfad zur PDF-Datei oder false bei Fehler
     */
    public function generatePDF(string $templateFile) {
        $latex = $this->parse($templateFile);
        if ($latex === false) return false;

        return $this->compile($latex);
    }

    /**
     * Raeumt temporaere Dateien auf
     *
     * @param string $pdfPath Pfad der vom compile/generatePDF zurueckgegeben wurde
     */
    public function cleanup(string $pdfPath) {
        $workDir = dirname($pdfPath);
        if (strpos($workDir, 'oserp_print_') !== false) {
            $this->removeDir($workDir);
        }
    }

    /**
     * Loescht ein Verzeichnis rekursiv
     */
    private function removeDir(string $dir) {
        if (!is_dir($dir)) return;
        $items = array_diff(scandir($dir), ['.', '..']);
        foreach ($items as $item) {
            $path = $dir . '/' . $item;
            if (is_link($path)) {
                unlink($path);
            } elseif (is_dir($path)) {
                $this->removeDir($path);
            } else {
                unlink($path);
            }
        }
        rmdir($dir);
    }
}
