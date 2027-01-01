<?php
// backend/api/ledwall/text_image.class.php

/**
 * Setzt Texte als Bilder für die LED-Anzeige
 *
 * Die Steuerkarte setzt Texte nicht selbst, sie zeigt Bilder. Ohne
 * Hintergrundfarbe bleibt der Hintergrund durchsichtig; auf der Anzeige ist er
 * schwarz, also aus. Belebte Texte (Blinken, Regenbogen …) entstehen als Folge
 * von Einzelbildern, die LedwallMedia::gif zu einer Animation verbindet.
 *
 * Stil eines Textes (alle Angaben optional):
 *   color       Schriftfarbe #rrggbb
 *   color2      zweite Farbe: Verlauf von oben (color) nach unten (color2)
 *   outline     Farbe eines Umrisses
 *   shadow      bool, Schatten nach rechts unten
 *   background  Hintergrundfarbe
 *   bold        bool
 *   align       left | center | right
 *   font        Schriftname für fontconfig; leer = serifenlose Standardschrift
 *   font_size   Schriftgrad in Punkt; leer = so gross wie möglich
 *
 * Bewusst eine Klasse und keine losen Funktionen: jede benutzerdefinierte
 * Funktion ist über `action` als API-Aufruf erreichbar (api.call.php).
 */
class LedwallTextImage {
    private const MIN_FONT_SIZE = 6;
    private const LINE_SPACING = 1.15;
    private const REFERENCE_GLYPHS = 'ÄÖÜgjpqy';

    /** Belebungen eines stehenden Textes */
    public const ANIMATIONS = ['blink', 'pulse', 'rainbow', 'typewriter', 'wave'];

    /**
     * Text als stehende Seite setzen
     *
     * @param string $text Text, Zeilenumbrüche trennen Zeilen
     * @param int $width Breite der Fläche in Pixeln
     * @param int $height Höhe der Fläche in Pixeln
     * @param array $style siehe Klassenkommentar
     * @return GdImage
     */
    public static function page(string $text, int $width, int $height, array $style = []): GdImage {
        $layout = self::layout($text, $width, $height, $style);
        $image = self::canvas($width, $height, $style['background'] ?? null);
        self::paint($image, $layout, $style);
        return $image;
    }

    /**
     * Text als einzeiliges Band für Laufschrift setzen
     *
     * Das Band ist so hoch wie die Fläche und so breit wie der Text; die Karte
     * schiebt es durch. Zeilenumbrüche werden zu Leerzeichen. Vor und hinter
     * dem Text kann freie Fläche stehen: die Karte hält an, sobald das Ende des
     * Bildes den Rand erreicht — mit einer Flächenbreite Freifläche ist der
     * Text dann ganz hinausgelaufen.
     *
     * @param string $text Text
     * @param int $height Höhe der Fläche in Pixeln
     * @param array $style siehe Klassenkommentar (align wirkt nicht)
     * @param int $maxWidth grösste Breite des Textes in Pixeln; längere Texte werden kleiner gesetzt
     * @param int $lead freie Fläche vor dem Text in Pixeln
     * @param int $trail freie Fläche hinter dem Text in Pixeln
     * @return array image (GdImage), text_width (int, Breite des Textes ohne Freifläche)
     */
    public static function line(string $text, int $height, array $style = [], int $maxWidth = 10000, int $lead = 0, int $trail = 0): array {
        $font = self::fontFile((string)($style['font'] ?? ''), !empty($style['bold']));
        $line = trim(preg_replace('/\s*\R\s*/u', ' ', $text));
        $padding = (int)max(2, round($height * 0.04));
        $wanted = (int)($style['font_size'] ?? 0);
        $size = self::fittingSize($font, [$line], $maxWidth, $height - 2 * $padding, $wanted > 0 ? $wanted : $height);
        $metrics = self::metrics($font, $size);
        $box = imagettfbbox($size, 0, $font, $line);
        $textWidth = max(1, $box[2] - $box[0] + 2 * $padding);
        $baseline = (int)round(($height - $metrics['ascent'] - $metrics['descent']) / 2) + $metrics['ascent'];

        $image = self::canvas($textWidth + max(0, $lead) + max(0, $trail), $height, $style['background'] ?? null);
        self::paint($image, [
            'font' => $font,
            'size' => $size,
            'lines' => [['text' => $line, 'x' => max(0, $lead) + $padding - $box[0], 'baseline' => $baseline,
                'top' => $baseline - $metrics['ascent'], 'bottom' => $baseline + $metrics['descent']]],
        ], $style);
        return ['image' => $image, 'text_width' => $textWidth];
    }

    /**
     * Text als hohe Spalte setzen, die nach oben durch die Fläche rollt
     *
     * Die Spalte ist so breit wie die Fläche und so hoch wie der Text; darunter
     * hängt eine Flächenhöhe Freifläche, damit der Text oben ganz hinausrollt.
     *
     * @param string $text Text, Zeilenumbrüche trennen Zeilen
     * @param int $width Breite der Fläche in Pixeln
     * @param int $height Höhe der Fläche in Pixeln
     * @param array $style siehe Klassenkommentar; ohne font_size füllt eine Zeile etwa die halbe Höhe
     * @return array image (GdImage), text_height (int, Höhe des Textes ohne Freifläche)
     */
    public static function column(string $text, int $width, int $height, array $style = []): array {
        $lines = preg_split('/\R/u', trim($text)) ?: [''];
        $probe = $style;
        if ((int)($style['font_size'] ?? 0) <= 0) {
            $probe['font_size'] = max(self::MIN_FONT_SIZE, (int)round($height * 0.36));
        }
        // Höhe so wählen, dass alle Zeilen in der gewünschten Grösse Platz haben
        $font = self::fontFile((string)($style['font'] ?? ''), !empty($style['bold']));
        $padding = (int)max(2, round($height * 0.04));
        $size = self::fittingSize($font, ['x'], $width, PHP_INT_MAX, (int)$probe['font_size']);
        foreach ($lines as $line) {
            $size = min($size, self::fittingSize($font, [$line], $width - 2 * $padding, PHP_INT_MAX, $size));
        }
        $metrics = self::metrics($font, $size);
        $lineHeight = (int)round(($metrics['ascent'] + $metrics['descent']) * self::LINE_SPACING);
        $textHeight = $lineHeight * count($lines) + 2 * $padding;
        $probe['font_size'] = $size;

        $layout = self::layout($text, $width, $textHeight, $probe);
        $image = self::canvas($width, $textHeight + $height, $style['background'] ?? null);
        self::paint($image, $layout, $style);
        return ['image' => $image, 'text_height' => $textHeight];
    }

    /**
     * Belebten Text als Folge von Einzelbildern setzen
     *
     * @param string $text Text, Zeilenumbrüche trennen Zeilen
     * @param int $width Breite der Fläche in Pixeln
     * @param int $height Höhe der Fläche in Pixeln
     * @param array $style siehe Klassenkommentar
     * @param string $animation eine aus ANIMATIONS
     * @return array frames (GdImage[]), delays (int[], Standzeit je Bild in Hundertstelsekunden)
     */
    public static function frames(string $text, int $width, int $height, array $style, string $animation): array {
        $layout = self::layout($text, $width, $height, $style);
        $background = $style['background'] ?? '#000000';
        $frames = [];
        $delays = [];

        switch ($animation) {
            case 'blink':
                $frames[] = self::page($text, $width, $height, ['background' => $background] + $style);
                $frames[] = self::canvas($width, $height, $background);
                $delays = [60, 40];
                break;

            case 'pulse':
                foreach ([1.0, 0.85, 0.65, 0.45, 0.3, 0.45, 0.65, 0.85] as $factor) {
                    $dimmed = $style;
                    foreach (['color', 'color2', 'outline'] as $key) {
                        if (!empty($style[$key])) {
                            $dimmed[$key] = self::hex(array_map(fn($c) => (int)round($c * $factor), self::rgb((string)$style[$key])));
                        }
                    }
                    $image = self::canvas($width, $height, $background);
                    self::paint($image, $layout, $dimmed);
                    $frames[] = $image;
                    $delays[] = 10;
                }
                break;

            case 'rainbow':
                // Schablone: alles Hintergrund, nur die Buchstaben durchsichtig — darunter wandern Farbbänder
                $stencil = self::stencil($layout, $width, $height, $background);
                $band = max(4, (int)round($width / 60));
                $steps = 12;
                for ($step = 0; $step < $steps; $step++) {
                    $image = imagecreatetruecolor($width, $height);
                    for ($x = 0; $x < $width; $x += $band) {
                        $hue = fmod($x / max(1, $width) * 2 + $step / $steps, 1.0);
                        imagefilledrectangle($image, $x, 0, $x + $band - 1, $height - 1, imagecolorallocate($image, ...self::hue($hue)));
                    }
                    imagecopy($image, $stencil, 0, 0, 0, 0, $width, $height);
                    $frames[] = $image;
                    $delays[] = 10;
                }
                break;

            case 'typewriter':
                $total = array_sum(array_map(fn($line) => mb_strlen($line['text']), $layout['lines']));
                $stride = max(1, (int)ceil($total / 40));
                for ($shown = $stride; $shown < $total + $stride; $shown += $stride) {
                    $partial = $layout;
                    $left = min($shown, $total);
                    foreach ($partial['lines'] as $index => $line) {
                        $take = min($left, mb_strlen($line['text']));
                        $partial['lines'][$index]['text'] = mb_substr($line['text'], 0, $take);
                        $left -= $take;
                    }
                    $image = self::canvas($width, $height, $background);
                    self::paint($image, $partial, $style);
                    $frames[] = $image;
                    $delays[] = 12;
                }
                $delays[count($delays) - 1] = 200;
                break;

            case 'wave':
                $steps = 12;
                $free = PHP_INT_MAX;
                foreach ($layout['lines'] as $line) {
                    $free = min($free, $line['top'], $height - $line['bottom']);
                }
                $amplitude = max(1, min((int)round($layout['size'] * 0.18), max(1, $free)));
                for ($step = 0; $step < $steps; $step++) {
                    $letters = ['font' => $layout['font'], 'size' => $layout['size'], 'lines' => []];
                    foreach ($layout['lines'] as $line) {
                        $count = mb_strlen($line['text']);
                        for ($index = 0; $index < $count; $index++) {
                            $char = mb_substr($line['text'], $index, 1);
                            if (trim($char) === '') {
                                continue;
                            }
                            // Lage des Buchstabens: Breite des Textes bis einschliesslich ihm, minus seine eigene
                            $before = imagettfbbox($layout['size'], 0, $layout['font'], mb_substr($line['text'], 0, $index + 1));
                            $own = imagettfbbox($layout['size'], 0, $layout['font'], $char);
                            $shift = (int)round($amplitude * sin(2 * M_PI * ($index / 8 - $step / $steps)));
                            $letters['lines'][] = [
                                'text' => $char,
                                'x' => $line['x'] + ($before[2] - $before[0]) - ($own[2] - $own[0]),
                                'baseline' => $line['baseline'] + $shift,
                                'top' => $line['top'] + $shift,
                                'bottom' => $line['bottom'] + $shift,
                            ];
                        }
                    }
                    $image = self::canvas($width, $height, $background);
                    self::paint($image, $letters, $style);
                    $frames[] = $image;
                    $delays[] = 8;
                }
                break;

            default:
                $frames[] = self::page($text, $width, $height, ['background' => $background] + $style);
                $delays[] = 100;
        }
        return ['frames' => $frames, 'delays' => $delays];
    }

    /** @return string PNG-Bilddaten */
    public static function png(GdImage $image): string {
        ob_start();
        imagepng($image);
        return (string)ob_get_clean();
    }

    /**
     * Leere Fläche: durchsichtig oder in einer Farbe
     *
     * @param string|null $background #rrggbb oder null/leer für durchsichtig
     */
    public static function canvas(int $width, int $height, ?string $background = null): GdImage {
        $image = imagecreatetruecolor(max(1, $width), max(1, $height));
        imagealphablending($image, false);
        imagesavealpha($image, true);
        $fill = $background
            ? imagecolorallocate($image, ...self::rgb($background))
            : imagecolorallocatealpha($image, 0, 0, 0, 127);
        imagefilledrectangle($image, 0, 0, imagesx($image) - 1, imagesy($image) - 1, $fill);
        imagealphablending($image, true);
        return $image;
    }

    /**
     * Schriftdatei über fontconfig ermitteln, damit kein Pfad fest im Code steht
     *
     * @param string $family Schriftname; leer = serifenlose Standardschrift des Systems
     */
    public static function fontFile(string $family, bool $bold): string {
        static $cache = [];
        if (!function_exists('imagettftext')) {
            throw new RuntimeException('PHP-Erweiterung gd mit FreeType fehlt');
        }
        $pattern = ($family !== '' ? str_replace([':', ','], ' ', $family) : 'sans').($bold ? ':bold' : ':regular');
        if (!isset($cache[$pattern])) {
            $file = trim((string)@shell_exec('fc-match -f %{file} -- '.escapeshellarg($pattern).' 2>/dev/null'));
            if ($file === '' || !is_readable($file)) {
                throw new RuntimeException('Keine Schrift gefunden (fontconfig: '.$pattern.')');
            }
            $cache[$pattern] = $file;
        }
        return $cache[$pattern];
    }

    /**
     * Namen der Schriftarten, die auf dem Server installiert sind
     *
     * @return string[] alphabetisch, ohne Doppelte
     */
    public static function fonts(): array {
        $fonts = [];
        foreach (explode("\n", (string)@shell_exec('fc-list : family 2>/dev/null')) as $line) {
            // Eine Zeile kann mehrere Namen derselben Schrift nennen (Sprachen); der erste genügt
            $name = trim(str_replace('\\', '', explode(',', $line)[0]));
            if ($name !== '') {
                $fonts[$name] = true;
            }
        }
        $fonts = array_keys($fonts);
        sort($fonts, SORT_NATURAL | SORT_FLAG_CASE);
        return $fonts;
    }

    /** @return int[] Rot, Grün, Blau; ohne gültige Angabe Gelb */
    public static function rgb(string $color): array {
        if (!preg_match('/^#?([0-9a-f]{6})$/i', $color, $match)) {
            return [255, 255, 0];
        }
        return array_map('hexdec', str_split($match[1], 2));
    }

    private static function hex(array $rgb): string {
        return sprintf('#%02x%02x%02x', ...$rgb);
    }

    /** Farbe eines Farbtons (0–1) bei voller Sättigung und Helligkeit */
    private static function hue(float $hue): array {
        $sector = $hue * 6;
        $rise = (int)round(255 * ($sector - floor($sector)));
        return match ((int)floor($sector) % 6) {
            0 => [255, $rise, 0],
            1 => [255 - $rise, 255, 0],
            2 => [0, 255, $rise],
            3 => [0, 255 - $rise, 255],
            4 => [$rise, 0, 255],
            default => [255, 0, 255 - $rise],
        };
    }

    /**
     * Zeilen eines Textes in einer Fläche anordnen
     *
     * @return array font, size, lines (je Zeile text, x, baseline, top, bottom)
     */
    private static function layout(string $text, int $width, int $height, array $style): array {
        $font = self::fontFile((string)($style['font'] ?? ''), !empty($style['bold']));
        $lines = preg_split('/\R/u', trim($text)) ?: [''];
        $padding = (int)max(2, round(min($height, $width) * 0.04));
        $wanted = (int)($style['font_size'] ?? 0);
        $size = self::fittingSize($font, $lines, $width - 2 * $padding, $height - 2 * $padding, $wanted > 0 ? $wanted : $height);
        $metrics = self::metrics($font, $size);
        $lineHeight = (int)round(($metrics['ascent'] + $metrics['descent']) * self::LINE_SPACING);
        $blockHeight = $lineHeight * (count($lines) - 1) + $metrics['ascent'] + $metrics['descent'];
        $baseline = (int)round(($height - $blockHeight) / 2) + $metrics['ascent'];
        $align = (string)($style['align'] ?? 'center');

        $placed = [];
        foreach ($lines as $line) {
            $box = imagettfbbox($size, 0, $font, $line);
            $lineWidth = $box[2] - $box[0];
            $x = match ($align) {
                'left' => $padding,
                'right' => $width - $padding - $lineWidth,
                default => (int)round(($width - $lineWidth) / 2),
            };
            $placed[] = ['text' => $line, 'x' => $x - $box[0], 'baseline' => $baseline,
                'top' => $baseline - $metrics['ascent'], 'bottom' => $baseline + $metrics['descent']];
            $baseline += $lineHeight;
        }
        return ['font' => $font, 'size' => $size, 'lines' => $placed];
    }

    /** Angeordnete Zeilen mit Schatten, Umriss und Farbe oder Verlauf zeichnen */
    private static function paint(GdImage $image, array $layout, array $style): void {
        $font = $layout['font'];
        $size = $layout['size'];
        $stroke = max(1, (int)round($size / 26));
        $rgb = self::rgb((string)($style['color'] ?? ''));
        $color = imagecolorallocate($image, ...$rgb);

        foreach ($layout['lines'] as $line) {
            if ($line['text'] === '') {
                continue;
            }
            if (!empty($style['shadow'])) {
                $dark = imagecolorallocate($image, ...array_map(fn($c) => (int)round($c * 0.3), $rgb));
                imagettftext($image, $size, 0, $line['x'] + 2 * $stroke, $line['baseline'] + 2 * $stroke, $dark, $font, $line['text']);
            }
            if (!empty($style['outline'])) {
                $outline = imagecolorallocate($image, ...self::rgb((string)$style['outline']));
                foreach ([[-1, -1], [0, -1], [1, -1], [-1, 0], [1, 0], [-1, 1], [0, 1], [1, 1]] as [$dx, $dy]) {
                    imagettftext($image, $size, 0, $line['x'] + $dx * $stroke, $line['baseline'] + $dy * $stroke, $outline, $font, $line['text']);
                }
            }
            if (empty($style['color2'])) {
                imagettftext($image, $size, 0, $line['x'], $line['baseline'], $color, $font, $line['text']);
                continue;
            }
            // Verlauf: den Text in schmalen waagerechten Streifen zeichnen, jeder in seiner Mischfarbe
            $to = self::rgb((string)$style['color2']);
            $top = max(0, $line['top']);
            $bottom = min(imagesy($image) - 1, $line['bottom']);
            $span = max(1, $bottom - $top);
            for ($y = $top; $y <= $bottom; $y += 2) {
                $mix = ($y - $top) / $span;
                $band = imagecolorallocate($image, ...array_map(fn($a, $b) => (int)round($a + ($b - $a) * $mix), $rgb, $to));
                imagesetclip($image, 0, $y, imagesx($image) - 1, min($bottom, $y + 1));
                imagettftext($image, $size, 0, $line['x'], $line['baseline'], $band, $font, $line['text']);
            }
            imagesetclip($image, 0, 0, imagesx($image) - 1, imagesy($image) - 1);
        }
    }

    /**
     * Schablone eines Textes: Fläche in Hintergrundfarbe, die Buchstaben durchsichtig
     *
     * Ein Palettenbild mit einer durchsichtigen Farbe — beim Kopieren über ein
     * anderes Bild bleibt dieses in den Buchstaben sichtbar.
     */
    private static function stencil(array $layout, int $width, int $height, string $background): GdImage {
        $stencil = imagecreate($width, $height);
        imagecolorallocate($stencil, ...self::rgb($background));
        $hole = imagecolorallocate($stencil, 255, 0, 255);
        foreach ($layout['lines'] as $line) {
            // negative Farbnummer = ohne Kantenglättung, damit keine Mischfarben entstehen
            imagettftext($stencil, $layout['size'], 0, $line['x'], $line['baseline'], -$hole, $layout['font'], $line['text']);
        }
        imagecolortransparent($stencil, $hole);
        return $stencil;
    }

    /**
     * Grösste Schriftgrösse finden, mit der alle Zeilen in die Fläche passen
     *
     * @param int $max Obergrenze: die gewünschte Grösse oder die Höhe der Fläche
     */
    private static function fittingSize(string $font, array $lines, int $boxWidth, int $boxHeight, int $max): int {
        $low = self::MIN_FONT_SIZE;
        $high = max($low, $max);
        while ($low < $high) {
            $size = intdiv($low + $high + 1, 2);
            if (self::fits($font, $lines, $size, $boxWidth, $boxHeight)) {
                $low = $size;
            } else {
                $high = $size - 1;
            }
        }
        return $low;
    }

    private static function fits(string $font, array $lines, int $size, int $boxWidth, int $boxHeight): bool {
        $metrics = self::metrics($font, $size);
        $lineHeight = ($metrics['ascent'] + $metrics['descent']) * self::LINE_SPACING;
        if ($lineHeight * (count($lines) - 1) + $metrics['ascent'] + $metrics['descent'] > $boxHeight) {
            return false;
        }
        foreach ($lines as $line) {
            $box = imagettfbbox($size, 0, $font, $line);
            if ($box[2] - $box[0] > $boxWidth) {
                return false;
            }
        }
        return true;
    }

    /** Ober- und Unterlänge der Schrift in Pixeln, gemessen an Umlauten und Unterlängen */
    private static function metrics(string $font, int $size): array {
        $box = imagettfbbox($size, 0, $font, self::REFERENCE_GLYPHS);
        return ['ascent' => -$box[7], 'descent' => max(0, $box[1])];
    }
}
