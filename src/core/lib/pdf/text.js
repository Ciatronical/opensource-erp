// src/core/lib/pdf/text.js
//
// Text im PDF: eingebaut ist die Standardschrift Helvetica (kein Einbetten, keine
// Schriftdatei nötig). Sie kennt nur WinAnsi (Windows-1252) — alles andere
// (kyrillisch, griechisch, Emoji, …) wird durch „?“ ersetzt und als Warnung gemeldet.
// Reine Logik ohne Abhängigkeiten.

/** Zeichen von Windows-1252 oberhalb von U+007F, die nicht Latin-1 sind */
const CP1252_EXTRA = new Set([
    0x20ac, 0x201a, 0x0192, 0x201e, 0x2026, 0x2020, 0x2021, 0x02c6, 0x2030, 0x0160, 0x2039, 0x0152, 0x017d,
    0x2018, 0x2019, 0x201c, 0x201d, 0x2022, 0x2013, 0x2014, 0x02dc, 0x2122, 0x0161, 0x203a, 0x0153, 0x017e, 0x0178,
])

/** Kann Helvetica (WinAnsi) dieses Zeichen darstellen? */
export function canEncode(codePoint) {
    return (
        (codePoint >= 0x20 && codePoint <= 0x7e) ||
        (codePoint >= 0xa1 && codePoint <= 0xff) ||
        codePoint === 0xa0 ||
        CP1252_EXTRA.has(codePoint)
    )
}

/**
 * Text für Helvetica aufbereiten: Zeilenumbrüche bleiben, nicht darstellbare
 * Zeichen werden zu „?“.
 *
 * @returns {{ text: string, replaced: number }}
 */
export function sanitizeText(text) {
    let replaced = 0
    let out = ''
    for (const ch of String(text ?? '')) {
        const cp = ch.codePointAt(0)
        if (ch === '\n' || ch === '\r') out += ch
        else if (ch === '\t') out += '    '
        else if (canEncode(cp)) out += ch
        else {
            out += '?'
            replaced++
        }
    }
    return { text: out, replaced }
}
