<?php
// backend/api/ledwall/program.class.php

/**
 * Macht aus den Seiten einer LED-Anzeige (ledwall_program() aus der Datenbank)
 * die Programme für die Steuerkarte und die Vorschaubilder für die Oberfläche
 *
 * Je Bereich entsteht ein Inhalt in genau seiner Grösse: Text als Bild, Band
 * oder Animation, Dateien aus der Mediathek eingepasst, Uhr und Countdown als
 * Satz von Ziffernbildern.
 *
 * Dauer einer Seite — an einer HD-C16L ausgemessen:
 *   - Die Karte spielt eine Seite, bis ihr längster Bereich einmal durch ist;
 *     kürzere Bereiche beginnen so lange von vorn (samt Einblendeffekt).
 *   - Laufschrift und Rollen dauern genau Bildlänge ÷ Tempo, ein Video seine
 *     Laufzeit. Wie lange ein Effekt dauert, hängt von Effekt und Fläche ab und
 *     lässt sich nicht vorausrechnen.
 *   Daraus folgt: Eine Seite mit nur einem Bereich läuft von selbst richtig.
 *   Bei mehreren Bereichen (auch: Inhalt plus Rahmen) bekommt die Seite eine
 *   feste Dauer, und alles Stehende bleibt bis zu deren Ende stehen — sonst
 *   würde ein kürzerer Bereich mitten in der Seite neu einblenden. Uhr und
 *   Countdown enden nie von selbst und brauchen die feste Dauer immer.
 *
 * Bewusst eine Klasse und keine losen Funktionen: jede benutzerdefinierte
 * Funktion ist über `action` als API-Aufruf erreichbar (api.call.php).
 */
class LedwallProgram {
    /** Grösste Breite eines Laufschrift-Textes in Pixeln; längere Texte werden kleiner gesetzt */
    private const MAX_TEXT_WIDTH = 10000;

    /** Tempo der Oberfläche (1 = langsam … 5 = schnell) → Geschwindigkeitsstufe der Karte */
    private const SCROLL_LEVELS = [1 => 4, 2 => 3, 3 => 2, 4 => 1, 5 => 0];
    private const ROLL_LEVELS = [1 => 6, 2 => 5, 3 => 4, 4 => 3, 5 => 2];
    private const EFFECT_LEVELS = [1 => 8, 2 => 6, 3 => 4, 4 => 2, 5 => 0];

    /** Pixel je Sekunde der langsamen Stufen, die nur das Rollen nutzt (gemessen) */
    private const SLOW_PIXELS_PER_SECOND = [5 => 30, 6 => 20];

    /** Standzeit je Bild des Rahmens in Hundertstelsekunden, je Tempo 1 … 5 */
    private const BORDER_ROTATE_DELAYS = [1 => 16, 2 => 12, 3 => 8, 4 => 6, 5 => 4];
    private const BORDER_TWINKLE_DELAYS = [1 => 100, 2 => 70, 3 => 50, 4 => 30, 5 => 18];

    /** Sekunden, die Stehendes über die feste Dauer einer Seite hinaus stehen bliebe */
    private const STAY = 3600;

    /**
     * Programme für HuiduLedCard::sendProgram
     *
     * @param array $ledwall_device Ergebnis von ledwall_program(): width, height, ledwall_pages mit ledwall_areas
     * @param array $context zone (DateTimeZone des Standorts), locale (Sprache der Wochentage),
     *                       labels (Einheiten des Countdowns: day, hour, minute, second)
     * @return array Programme in Abspielreihenfolge
     */
    public static function programs(array $ledwall_device, array $context): array {
        $programs = [];
        foreach ($ledwall_device['ledwall_pages'] ?? [] as $ledwall_page) {
            $program = self::page($ledwall_page, (int)$ledwall_device['width'], (int)$ledwall_device['height'], $context);
            if (!$program) {
                continue;
            }
            unset($program['duration']);
            foreach (self::schedules($ledwall_page) as $schedule) {
                $programs[] = $program + ($schedule ? ['schedule' => $schedule] : []);
            }
        }
        return $programs;
    }

    /**
     * Voraussichtliche Dauer einer Seite in Sekunden (ohne die Zeit der Effekte)
     *
     * @return float 0, wenn die Seite keinen Inhalt hat
     */
    public static function duration(array $ledwall_page, int $width, int $height, array $context): float {
        return (float)(self::page($ledwall_page, $width, $height, $context)['duration'] ?? 0);
    }

    /**
     * Eine Seite als Programm der Karte
     *
     * Der Name des Programms ist „page-<id>": die Karte nennt ihn als laufendes
     * Programm, so erkennt die Oberfläche, welche Seite gerade zu sehen ist.
     *
     * @return array|null null, wenn kein Bereich einen Inhalt hat
     */
    private static function page(array $ledwall_page, int $width, int $height, array $context): ?array {
        $border = self::border($ledwall_page, $width, $height);
        $inset = $border['inset'];
        $built = [];
        foreach ($ledwall_page['ledwall_areas'] ?? [] as $ledwall_area) {
            $box = self::box($ledwall_area, $width, $height, $inset);
            if (empty($ledwall_area['filled']) || !$box) {
                continue;
            }
            $built[] = self::content($ledwall_area, $box['width'], $box['height'], $context) + $box;
        }
        if (!$built) {
            return null;
        }

        $program = ['name' => 'page-'.(int)($ledwall_page['id'] ?? 0), 'areas' => []];
        if (count($built) === 1 && !$border['strips']) {
            // Ein Bereich allein endet von selbst; nur Uhr und Countdown brauchen eine Dauer
            $duration = $built[0]['seconds'];
            if ($built[0]['timing'] === 'endless') {
                $program['seconds'] = (int)ceil($duration);
            }
        } else {
            $timed = array_values(array_filter($built, fn($area) => $area['timing'] === 'timed'));
            usort($timed, fn($a, $b) => $b['seconds'] <=> $a['seconds']);
            if ($timed) {
                // Laufschrift: aufrunden, sie beginnt mit Freifläche. Video: abrunden, sonst blitzt sein Anfang auf
                $duration = !empty($timed[0]['video']) ? max(1, floor($timed[0]['seconds'])) : ceil($timed[0]['seconds'] + 0.3);
            } else {
                $duration = max(array_column($built, 'seconds'));
            }
            $program['seconds'] = (int)$duration;
            foreach ($built as $index => $area) {
                if ($area['timing'] === 'static') {
                    $built[$index]['material']['hold'] = $duration + self::STAY;
                }
            }
        }
        foreach ($built as $area) {
            $program['areas'][] = ['x' => $area['x'], 'y' => $area['y'], 'width' => $area['width'], 'height' => $area['height'],
                'materials' => [$area['material']]];
        }
        foreach ($border['strips'] as $strip) {
            $file = count($strip['frames']) > 1
                ? HuiduLedCard::file(LedwallMedia::gif($strip['frames'], $strip['delays']), 'gif')
                : HuiduLedCard::file(LedwallTextImage::png($strip['frames'][0]), 'png');
            $program['areas'][] = ['x' => $strip['x'], 'y' => $strip['y'], 'width' => $strip['width'], 'height' => $strip['height'],
                'materials' => [['type' => 'image', 'file' => $file, 'hold' => $duration + self::STAY]]];
        }
        return $program + ['duration' => (float)$duration];
    }

    /**
     * Lage eines Bereichs auf der Anzeige; ein Rahmen rückt die Bereiche vom Rand ab
     *
     * @return array|null x, y, width, height — null, wenn kein Platz bleibt
     */
    private static function box(array $ledwall_area, int $width, int $height, int $inset): ?array {
        $left = max((int)($ledwall_area['x'] ?? 0), $inset);
        $right = min((int)($ledwall_area['x'] ?? 0) + (int)($ledwall_area['px_width'] ?? 0), $width - $inset);
        if ($right - $left < 8 || $height - 2 * $inset < 8) {
            return null;
        }
        return ['x' => $left, 'y' => $inset, 'width' => $right - $left, 'height' => $height - 2 * $inset];
    }

    /**
     * Inhalt eines Bereichs für die Karte
     *
     * @return array material (für HuiduLedCard), timing (timed = endet von selbst nach seconds,
     *               static = steht seconds lang, endless = endet nie), seconds, video (bool)
     */
    private static function content(array $ledwall_area, int $width, int $height, array $context): array {
        $style = self::style($ledwall_area);
        $text = (string)($ledwall_area['text'] ?? '');
        $hold = max(1, (int)($ledwall_area['hold_seconds'] ?? 5));
        $effects = [
            'hold' => $hold,
            'in' => (int)($ledwall_area['effect_in'] ?? 0),
            'out' => (int)($ledwall_area['effect_out'] ?? 0),
            'speed' => self::level(self::EFFECT_LEVELS, $ledwall_area['effect_speed'] ?? 3),
        ];
        $standing = fn(array $material): array => ['material' => $material + $effects, 'timing' => 'static', 'seconds' => (float)$hold];
        $png = fn(GdImage $image): array => HuiduLedCard::file(LedwallTextImage::png($image), 'png');
        $offset = (new DateTimeImmutable('now', $context['zone']))->format('P');

        switch ((string)($ledwall_area['kind'] ?? 'text')) {
            case 'qr':
                return $standing(['type' => 'image', 'file' => $png(LedwallMedia::qr($text, $width, $height, $style['background']))]);

            case 'image':
            case 'video':
                $path = self::filePath($ledwall_area);
                $fit = (string)($ledwall_area['fit'] ?? 'contain');
                if (($ledwall_area['file_kind'] ?? '') === 'video') {
                    $video = LedwallMedia::video($path, $width, $height, $fit);
                    return ['material' => ['type' => 'video', 'file' => HuiduLedCard::fileFromPath($video['path'], 'mp4'),
                        'duration' => $video['duration'], 'width' => $video['width'], 'height' => $video['height']],
                        'timing' => 'timed', 'seconds' => (float)$video['duration'], 'video' => true];
                }
                if (($ledwall_area['file_kind'] ?? '') === 'animation') {
                    $gif = LedwallMedia::animation($path, $width, $height, $fit, $style['background']);
                    return $standing(['type' => 'image', 'file' => HuiduLedCard::fileFromPath($gif, 'gif')]);
                }
                return $standing(['type' => 'image', 'file' => $png(LedwallMedia::fit($path, $width, $height, $fit, $style['background']))]);

            case 'clock':
                $second = $style['color2'] ?: $style['color'];
                $set = LedwallMedia::clockFiles($width, $height, [
                    'analog' => ($ledwall_area['style'] ?? '') === 'analog',
                    'date' => !empty($ledwall_area['show_date']),
                    'weekday' => !empty($ledwall_area['show_weekday']),
                    'seconds' => !empty($ledwall_area['show_seconds']),
                    'color' => $style['color'], 'color_date' => $second, 'color_weekday' => $second, 'color_scale' => $second,
                    'bold' => $style['bold'], 'font' => $style['font'], 'locale' => (string)($context['locale'] ?? 'de'),
                ]);
                return ['material' => [
                    'type' => 'clock', 'time_zone' => $offset,
                    'analog' => ($ledwall_area['style'] ?? '') === 'analog',
                    'date' => !empty($ledwall_area['show_date']),
                    'weekday' => !empty($ledwall_area['show_weekday']),
                    'seconds' => !empty($ledwall_area['show_seconds']),
                    'hour_color' => $style['color'], 'minute_color' => $style['color'],
                    'second_color' => $second, 'scale_color' => $second,
                ] + $set, 'timing' => 'endless', 'seconds' => (float)$hold];

            case 'countdown':
                $target = self::target($ledwall_area, $context);
                $options = [
                    'label' => $text, 'target' => $target,
                    'colon' => ($ledwall_area['style'] ?? '') === 'colon',
                    'days' => !empty($ledwall_area['show_date']),
                    'seconds' => !empty($ledwall_area['show_seconds']),
                ];
                $set = LedwallMedia::countdownFiles($width, $height, $options + [
                    'color' => $style['color'], 'color_number' => $style['color2'] ?: $style['color'],
                    'bold' => $style['bold'], 'font' => $style['font'], 'units' => (array)($context['labels'] ?? []),
                ]);
                return ['material' => ['type' => 'countdown', 'time_zone' => $offset] + $options + $set,
                    'timing' => 'endless', 'seconds' => (float)$hold];
        }

        // Text
        $motion = (string)($ledwall_area['motion'] ?? 'none');
        if ($motion === 'left' || $motion === 'right') {
            // Das Band läuft vom Rand herein und hält, sobald sein Ende den Rand erreicht:
            // eine Bereichsbreite Freifläche am Ende lässt den Text ganz hinauslaufen
            $line = LedwallTextImage::line($text, $height, $style, self::MAX_TEXT_WIDTH, $motion === 'right' ? $width : 0, $motion === 'right' ? 0 : $width);
            $level = self::level(self::SCROLL_LEVELS, $ledwall_area['speed'] ?? 3);
            return ['material' => ['type' => 'scroll', 'file' => $png($line['image']), 'direction' => $motion, 'speed' => $level],
                'timing' => 'timed', 'seconds' => imagesx($line['image']) / self::pixelsPerSecond($level)];
        }
        if ($motion === 'up') {
            $column = LedwallTextImage::column($text, $width, $height, $style);
            $level = self::level(self::ROLL_LEVELS, $ledwall_area['speed'] ?? 3);
            return ['material' => ['type' => 'roll', 'file' => $png($column['image']), 'speed' => $level],
                'timing' => 'timed', 'seconds' => imagesy($column['image']) / self::pixelsPerSecond($level)];
        }
        $animation = (string)($ledwall_area['animation'] ?? 'none');
        if (in_array($animation, LedwallTextImage::ANIMATIONS, true)) {
            $frames = LedwallTextImage::frames($text, $width, $height, $style, $animation);
            return $standing(['type' => 'image', 'file' => HuiduLedCard::file(LedwallMedia::gif($frames['frames'], $frames['delays']), 'gif')]);
        }
        return $standing(['type' => 'text', 'files' => [$png(LedwallTextImage::page($text, $width, $height, $style))]]);
    }

    // ── Vorschau ─────────────────────────────────────────────────────────

    /**
     * Vorschaubild einer Seite: was im ersten Augenblick auf der Anzeige steht
     *
     * Laufschrift zeigt ihren Anfang, belebter Text sein volles Bild, ein Video
     * ein Standbild, Uhr und Countdown den Stand von jetzt.
     *
     * @return GdImage Bild in der Grösse der Anzeige
     */
    public static function preview(array $ledwall_page, int $width, int $height, array $context): GdImage {
        $image = LedwallTextImage::canvas($width, $height, '#000000');
        $border = self::border($ledwall_page, $width, $height);
        foreach ($border['strips'] as $strip) {
            imagecopy($image, $strip['frames'][0], $strip['x'], $strip['y'], 0, 0, $strip['width'], $strip['height']);
        }
        foreach ($ledwall_page['ledwall_areas'] ?? [] as $ledwall_area) {
            $box = self::box($ledwall_area, $width, $height, $border['inset']);
            if (empty($ledwall_area['filled']) || !$box) {
                continue;
            }
            $still = self::still($ledwall_area, $box['width'], $box['height'], $context);
            imagecopy($image, $still, $box['x'], $box['y'], 0, 0, $box['width'], $box['height']);
        }
        return $image;
    }

    /** Standbild eines Bereichs für die Vorschau */
    private static function still(array $ledwall_area, int $width, int $height, array $context): GdImage {
        $style = self::style($ledwall_area);
        $text = (string)($ledwall_area['text'] ?? '');
        $now = new DateTimeImmutable('now', $context['zone']);
        // Uhr und Countdown: die zweite Farbe färbt dort Datum bzw. Zahlen, kein Verlauf
        $plain = ['align' => 'center', 'font_size' => null, 'color2' => null, 'outline' => null, 'shadow' => false] + $style;

        switch ((string)($ledwall_area['kind'] ?? 'text')) {
            case 'qr':
                return LedwallMedia::qr($text, $width, $height, $style['background']);

            case 'image':
            case 'video':
                $path = self::filePath($ledwall_area);
                $fit = (string)($ledwall_area['fit'] ?? 'contain');
                return ($ledwall_area['file_kind'] ?? '') === 'video'
                    ? LedwallMedia::poster($path, $width, $height, $fit)
                    : LedwallMedia::fit($path, $width, $height, $fit, $style['background']);

            case 'clock':
                if (($ledwall_area['style'] ?? '') === 'analog') {
                    return self::dial($width, $height, $style, $now);
                }
                $locale = (string)($context['locale'] ?? 'de');
                $parts = array_merge(
                    !empty($ledwall_area['show_date']) ? [$now->format('d.m.Y')] : [],
                    !empty($ledwall_area['show_weekday']) ? [class_exists('IntlDateFormatter')
                        ? (string)(new IntlDateFormatter($locale, IntlDateFormatter::NONE, IntlDateFormatter::NONE, $context['zone'], null, 'EEEE'))->format($now)
                        : $now->format('l')] : [],
                    [$now->format(!empty($ledwall_area['show_seconds']) ? 'H:i:s' : 'H:i')]
                );
                // Wie auf der Karte: in einer breiten Fläche nebeneinander, sonst untereinander
                return LedwallTextImage::page(implode(count($parts) > 1 && $width < $height * 5 ? "\n" : ' ', $parts), $width, $height, $plain);

            case 'countdown':
                $labels = (array)($context['labels'] ?? []) + ['day' => 'Tage', 'hour' => 'Std.', 'minute' => 'Min.', 'second' => 'Sek.'];
                $left = abs(self::target($ledwall_area, $context) - time());
                $colon = ($ledwall_area['style'] ?? '') === 'colon';
                $values = [];
                if (!empty($ledwall_area['show_date'])) {
                    $values[] = [sprintf('%02d', intdiv($left, 86400)), $labels['day']];
                    $left %= 86400;
                }
                $values[] = [sprintf('%02d', intdiv($left, 3600)), $labels['hour']];
                $values[] = [sprintf('%02d', intdiv($left % 3600, 60)), $labels['minute']];
                if (!empty($ledwall_area['show_seconds'])) {
                    $values[] = [sprintf('%02d', $left % 60), $labels['second']];
                }
                $counter = $colon
                    ? implode(':', array_column($values, 0))
                    : implode(' ', array_map(fn($value) => $value[0].' '.$value[1], $values));
                return LedwallTextImage::page(trim($text.($width < $height * 5 ? "\n" : ' ').$counter), $width, $height, $plain);
        }

        $motion = (string)($ledwall_area['motion'] ?? 'none');
        if ($motion === 'left' || $motion === 'right') {
            $line = LedwallTextImage::line($text, $height, $style, self::MAX_TEXT_WIDTH);
            $image = LedwallTextImage::canvas($width, $height, $style['background']);
            // Anfang des Bandes; kurze Texte stehen in der Mitte
            imagecopy($image, $line['image'], max(0, intdiv($width - $line['text_width'], 2)), 0, 0, 0, min($width, $line['text_width']), $height);
            return $image;
        }
        if ($motion === 'up') {
            return LedwallTextImage::column($text, $width, $height, $style)['image'];
        }
        $animation = (string)($ledwall_area['animation'] ?? 'none');
        if (in_array($animation, LedwallTextImage::ANIMATIONS, true)) {
            $frames = LedwallTextImage::frames($text, $width, $height, $style, $animation)['frames'];
            return $animation === 'typewriter' ? end($frames) : $frames[0];
        }
        return LedwallTextImage::page($text, $width, $height, $style);
    }

    /** Zifferblatt mit Zeigern für die Vorschau der Zeigeruhr */
    private static function dial(int $width, int $height, array $style, DateTimeImmutable $now): GdImage {
        $image = LedwallTextImage::canvas($width, $height, $style['background']);
        $radius = (int)(min($width, $height) / 2) - 2;
        $cx = intdiv($width, 2);
        $cy = intdiv($height, 2);
        $main = imagecolorallocate($image, ...LedwallTextImage::rgb($style['color']));
        $second = imagecolorallocate($image, ...LedwallTextImage::rgb($style['color2'] ?: $style['color']));
        for ($hour = 0; $hour < 12; $hour++) {
            $angle = $hour * M_PI / 6;
            imagefilledellipse($image, (int)round($cx + sin($angle) * $radius * 0.92), (int)round($cy - cos($angle) * $radius * 0.92),
                max(2, intdiv($radius, 10)), max(2, intdiv($radius, 10)), $second);
        }
        $hand = function (float $turn, float $length, int $thickness, int $color) use ($image, $cx, $cy, $radius): void {
            imagesetthickness($image, $thickness);
            imageline($image, $cx, $cy, (int)round($cx + sin($turn * 2 * M_PI) * $radius * $length), (int)round($cy - cos($turn * 2 * M_PI) * $radius * $length), $color);
        };
        $minutes = (int)$now->format('i');
        $hand(((int)$now->format('g') % 12 + $minutes / 60) / 12, 0.5, max(2, intdiv($radius, 12)), $main);
        $hand($minutes / 60, 0.78, max(2, intdiv($radius, 18)), $main);
        $hand((int)$now->format('s') / 60, 0.85, 1, $second);
        imagesetthickness($image, 1);
        return $image;
    }

    // ── Rahmen ───────────────────────────────────────────────────────────

    /**
     * Rahmen einer Seite als vier schmale Bildstreifen rund um die Anzeige
     *
     * Der Rahmen der Karte selbst ist nur einen Bildpunkt stark; dieser hier
     * ist frei in Stärke und Farbe. Er besteht aus Abschnitten im Farbwechsel:
     * static steht, rotate lässt die Abschnitte als Lauflicht im Uhrzeigersinn
     * umlaufen, twinkle lässt sie im Wechsel blinken.
     *
     * @return array inset (Stärke in Pixeln, 0 = kein Rahmen), strips (je Streifen x, y, width, height, frames, delays)
     */
    private static function border(array $ledwall_page, int $width, int $height): array {
        $kind = (string)($ledwall_page['border'] ?? 'none');
        if (!in_array($kind, ['static', 'rotate', 'twinkle'], true)) {
            return ['inset' => 0, 'strips' => []];
        }
        $inset = max(1, min((int)($ledwall_page['border_width'] ?? 6), intdiv($height, 6)));
        $first = LedwallTextImage::rgb((string)($ledwall_page['border_color'] ?? ''));
        $second = !empty($ledwall_page['border_color2']) ? LedwallTextImage::rgb((string)$ledwall_page['border_color2']) : null;
        $speed = max(1, min(5, (int)($ledwall_page['border_speed'] ?? 3)));

        // Abschnitte so lang wählen, dass sie rundum genau aufgehen
        $perimeter = 2 * ($width + $height);
        $segment = $perimeter / (2 * max(1, (int)round($perimeter / (8 * max(4, $inset)))));
        $count = ['static' => 1, 'rotate' => 8, 'twinkle' => 2][$kind];
        $delay = $kind === 'rotate' ? self::BORDER_ROTATE_DELAYS[$speed] : self::BORDER_TWINKLE_DELAYS[$speed];

        // Farbe an der Stelle $path des Umlaufs im Bild $frame; null = aus
        $colorAt = function (float $path, int $frame) use ($kind, $first, $second, $segment, $count): ?array {
            if ($kind === 'static' && $second === null) {
                return $first;
            }
            $shift = $kind === 'rotate' ? $frame * 2 * $segment / $count : 0;
            $even = ((int)floor(($path - $shift) / $segment) % 2 + 2) % 2 === 0;
            if ($kind === 'twinkle' && $frame === 1) {
                $even = !$even;
            }
            return $even ? $first : $second;
        };

        // Umlauf im Uhrzeigersinn ab der Ecke links oben: oben, rechts, unten, links
        $inner = $height - 2 * $inset;
        $strips = [
            ['x' => 0, 'y' => 0, 'width' => $width, 'height' => $inset, 'path' => fn(int $i) => $i],
            ['x' => $width - $inset, 'y' => $inset, 'width' => $inset, 'height' => $inner, 'path' => fn(int $i) => $width + $inset + $i],
            ['x' => 0, 'y' => $height - $inset, 'width' => $width, 'height' => $inset, 'path' => fn(int $i) => $width + $height + ($width - 1 - $i)],
            ['x' => 0, 'y' => $inset, 'width' => $inset, 'height' => $inner, 'path' => fn(int $i) => 2 * $width + $height + ($height - 1 - $inset - $i)],
        ];
        foreach ($strips as $index => $strip) {
            $horizontal = $strip['width'] > $strip['height'];
            $frames = [];
            for ($frame = 0; $frame < $count; $frame++) {
                $image = LedwallTextImage::canvas($strip['width'], $strip['height'], '#000000');
                $length = $horizontal ? $strip['width'] : $strip['height'];
                for ($i = 0; $i < $length; $i++) {
                    $rgb = $colorAt((float)$strip['path']($i), $frame);
                    if ($rgb === null) {
                        continue;
                    }
                    $color = imagecolorallocate($image, ...$rgb);
                    $horizontal
                        ? imageline($image, $i, 0, $i, $strip['height'] - 1, $color)
                        : imageline($image, 0, $i, $strip['width'] - 1, $i, $color);
                }
                $frames[] = $image;
            }
            unset($strips[$index]['path']);
            $strips[$index] += ['frames' => $frames, 'delays' => array_fill(0, $count, $delay)];
        }
        return ['inset' => $inset, 'strips' => $strips];
    }

    // ── Helfer ───────────────────────────────────────────────────────────

    /**
     * Zeitpläne einer Seite für die Karte
     *
     * Ein Zeitfenster über Mitternacht (z.B. 22 bis 6 Uhr) kennt die Karte
     * nicht; es wird in zwei Fenster geteilt, die Seite steht dann zweimal im
     * Programm.
     *
     * @return array Zeitpläne (weekdays, time, date); [null] = läuft immer
     */
    private static function schedules(array $ledwall_page): array {
        $weekdays = (string)($ledwall_page['weekdays'] ?? '1111111');
        $from = substr((string)($ledwall_page['time_from'] ?? ''), 0, 8);
        $to = substr((string)($ledwall_page['time_to'] ?? ''), 0, 8);
        $dateFrom = (string)($ledwall_page['date_from'] ?? '');
        $dateTo = (string)($ledwall_page['date_to'] ?? '');
        if ($weekdays === '1111111' && $from === '' && $to === '' && $dateFrom === '' && $dateTo === '') {
            return [null];
        }
        $schedule = ['weekdays' => $weekdays];
        if ($dateFrom !== '' || $dateTo !== '') {
            $schedule['date'] = [$dateFrom !== '' ? $dateFrom : '2000-01-01', $dateTo !== '' ? $dateTo : '2099-12-31'];
        }
        if ($from === '' && $to === '') {
            return [$schedule];
        }
        $from = $from !== '' ? $from : '00:00:00';
        $to = $to !== '' ? $to : '23:59:59';
        if ($from <= $to) {
            return [$schedule + ['time' => [$from, $to]]];
        }
        return [$schedule + ['time' => [$from, '23:59:59']], $schedule + ['time' => ['00:00:00', $to]]];
    }

    /** Darstellungsangaben eines Bereichs für LedwallTextImage */
    private static function style(array $ledwall_area): array {
        $color = fn(string $key): ?string => preg_match('/^#[0-9a-f]{6}$/i', (string)($ledwall_area[$key] ?? '')) ? (string)$ledwall_area[$key] : null;
        return [
            'color' => $color('color') ?? '#ffff00',
            'color2' => $color('color2'),
            'outline' => $color('outline'),
            'shadow' => !empty($ledwall_area['shadow']),
            'background' => $color('background'),
            'bold' => !isset($ledwall_area['bold']) || !empty($ledwall_area['bold']),
            'align' => (string)($ledwall_area['align'] ?? 'center'),
            'font' => (string)($ledwall_area['font'] ?? ''),
            'font_size' => (int)($ledwall_area['font_size'] ?? 0) ?: null,
        ];
    }

    /** Pfad der Datei eines Bereichs in der Mediathek */
    private static function filePath(array $ledwall_area): string {
        $path = LedwallMedia::path((string)($ledwall_area['file_filename'] ?? ''));
        if (!is_file($path)) {
            throw new LedwallMediaException('LEDWALL_FILE_MISSING', 'Eine Datei der Mediathek fehlt auf dem Server: '.basename($path));
        }
        return $path;
    }

    /** Zielzeitpunkt eines Countdowns als Unix-Zeit; die Angabe gilt in der Ortszeit */
    private static function target(array $ledwall_area, array $context): int {
        try {
            return (new DateTimeImmutable((string)($ledwall_area['countdown_to'] ?? 'now'), $context['zone']))->getTimestamp();
        } catch (Exception $e) {
            return time();
        }
    }

    private static function level(array $levels, $speed): int {
        return $levels[max(1, min(5, (int)$speed))];
    }

    private static function pixelsPerSecond(int $level): int {
        return HuiduLedCard::SCROLL_PIXELS_PER_SECOND[$level] ?? self::SLOW_PIXELS_PER_SECOND[$level];
    }
}
