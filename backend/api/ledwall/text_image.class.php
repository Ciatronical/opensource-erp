<?php
// backend/api/ledwall/text_image.class.php

/**
 * Setzt einen Text als Bild in der Grösse der LED-Anzeige
 *
 * Die Steuerkarte setzt Texte nicht selbst, sie zeigt Bilder. Der Hintergrund
 * bleibt durchsichtig; auf der Anzeige ist er schwarz, also aus.
 *
 * Bewusst eine Klasse und keine losen Funktionen: jede benutzerdefinierte
 * Funktion ist über `action` als API-Aufruf erreichbar (api.call.php).
 */
class LedwallTextImage {
    private const MIN_FONT_SIZE = 6;
    private const LINE_SPACING = 1.15;
    private const REFERENCE_GLYPHS = 'ÄÖÜgjpqy';

    /**
     * Text als PNG setzen
     *
     * @param string $text Text, Zeilenumbrüche trennen Zeilen
     * @param int $width Breite der Anzeige in Pixeln
     * @param int $height Höhe der Anzeige in Pixeln
     * @param array $style color (#rrggbb), font_family (Schriftname für fontconfig),
     *                     bold (bool), align (left|center|right),
     *                     font_size (int Schriftgrad in Punkt; leer = so gross wie möglich)
     * @return string PNG-Bilddaten
     */
    public static function render(string $text, int $width, int $height, array $style = []): string {
        if (!function_exists('imagettftext')) {
            throw new RuntimeException('PHP-Erweiterung gd mit FreeType fehlt');
        }
        $font = self::fontFile((string)($style['font_family'] ?? ''), !empty($style['bold']));
        $lines = preg_split('/\R/u', trim($text)) ?: [''];
        $padding = (int)max(2, round($height * 0.04));
        $boxWidth = $width - 2 * $padding;
        $boxHeight = $height - 2 * $padding;

        $wanted = (int)($style['font_size'] ?? 0);
        $size = self::fittingSize($font, $lines, $boxWidth, $boxHeight, $wanted > 0 ? $wanted : $height);
        $metrics = self::metrics($font, $size);
        $lineHeight = (int)round(($metrics['ascent'] + $metrics['descent']) * self::LINE_SPACING);
        $blockHeight = $lineHeight * (count($lines) - 1) + $metrics['ascent'] + $metrics['descent'];

        $image = imagecreatetruecolor($width, $height);
        imagealphablending($image, false);
        imagefilledrectangle($image, 0, 0, $width - 1, $height - 1, imagecolorallocatealpha($image, 0, 0, 0, 127));
        imagealphablending($image, true);
        imagesavealpha($image, true);

        [$red, $green, $blue] = self::rgb((string)($style['color'] ?? ''));
        $color = imagecolorallocate($image, $red, $green, $blue);
        $align = (string)($style['align'] ?? 'center');
        $baseline = (int)round(($height - $blockHeight) / 2) + $metrics['ascent'];
        foreach ($lines as $line) {
            $box = imagettfbbox($size, 0, $font, $line);
            $lineWidth = $box[2] - $box[0];
            $x = match ($align) {
                'left' => $padding,
                'right' => $width - $padding - $lineWidth,
                default => (int)round(($width - $lineWidth) / 2),
            };
            imagettftext($image, $size, 0, $x - $box[0], $baseline, $color, $font, $line);
            $baseline += $lineHeight;
        }

        ob_start();
        imagepng($image);
        $png = ob_get_clean();
        imagedestroy($image);
        return $png;
    }

    /**
     * Text als einzeiliges Band für Laufschrift setzen
     *
     * Das Band ist so hoch wie die Anzeige und so breit wie der Text; die Karte
     * schiebt es von rechts nach links durch. Zeilenumbrüche werden zu
     * Leerzeichen. Hinten kann freie Fläche angehängt werden: die Karte hält an,
     * sobald das Ende des Bildes den rechten Rand erreicht — mit einer
     * Anzeigenbreite Freifläche ist der Text dann links ganz hinausgelaufen.
     *
     * @param string $text Text
     * @param int $height Höhe der Anzeige in Pixeln
     * @param array $style color, font_family, bold, font_size wie bei render()
     * @param int $maxWidth grösste Breite des Textes in Pixeln; längere Texte werden kleiner gesetzt
     * @param int $trail freie Fläche hinter dem Text in Pixeln
     * @return array png (string, Bilddaten), text_width (int, Breite des Textes ohne Freifläche)
     */
    public static function renderLine(string $text, int $height, array $style = [], int $maxWidth = 10000, int $trail = 0): array {
        if (!function_exists('imagettftext')) {
            throw new RuntimeException('PHP-Erweiterung gd mit FreeType fehlt');
        }
        $font = self::fontFile((string)($style['font_family'] ?? ''), !empty($style['bold']));
        $line = trim(preg_replace('/\s*\R\s*/u', ' ', $text));
        $padding = (int)max(2, round($height * 0.04));

        $wanted = (int)($style['font_size'] ?? 0);
        $size = self::fittingSize($font, [$line], $maxWidth, $height - 2 * $padding, $wanted > 0 ? $wanted : $height);
        $metrics = self::metrics($font, $size);
        $box = imagettfbbox($size, 0, $font, $line);
        $textWidth = max(1, $box[2] - $box[0] + 2 * $padding);
        $width = $textWidth + max(0, $trail);

        $image = imagecreatetruecolor($width, $height);
        imagealphablending($image, false);
        imagefilledrectangle($image, 0, 0, $width - 1, $height - 1, imagecolorallocatealpha($image, 0, 0, 0, 127));
        imagealphablending($image, true);
        imagesavealpha($image, true);

        [$red, $green, $blue] = self::rgb((string)($style['color'] ?? ''));
        $baseline = (int)round(($height - $metrics['ascent'] - $metrics['descent']) / 2) + $metrics['ascent'];
        imagettftext($image, $size, 0, $padding - $box[0], $baseline, imagecolorallocate($image, $red, $green, $blue), $font, $line);

        ob_start();
        imagepng($image);
        $png = ob_get_clean();
        imagedestroy($image);
        return ['png' => $png, 'text_width' => $textWidth];
    }

    /**
     * Grösste Schriftgrösse finden, mit der alle Zeilen in die Fläche passen
     *
     * @param int $max Obergrenze: die gewünschte Grösse oder die Höhe der Anzeige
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

    /**
     * Schriftdatei über fontconfig ermitteln, damit kein Pfad fest im Code steht
     *
     * @param string $family Schriftname; leer = serifenlose Standardschrift des Systems
     */
    private static function fontFile(string $family, bool $bold): string {
        static $cache = [];
        $pattern = ($family !== '' ? $family : 'sans').($bold ? ':bold' : ':regular');
        if (!isset($cache[$pattern])) {
            $file = trim((string)@shell_exec('fc-match -f %{file} '.escapeshellarg($pattern).' 2>/dev/null'));
            if ($file === '' || !is_readable($file)) {
                throw new RuntimeException('Keine Schrift gefunden (fontconfig: '.$pattern.')');
            }
            $cache[$pattern] = $file;
        }
        return $cache[$pattern];
    }

    /** @return int[] Rot, Grün, Blau; ohne gültige Angabe Gelb */
    private static function rgb(string $color): array {
        if (!preg_match('/^#?([0-9a-f]{6})$/i', $color, $match)) {
            return [255, 255, 0];
        }
        return array_map('hexdec', str_split($match[1], 2));
    }
}
