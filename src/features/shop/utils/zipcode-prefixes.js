// src/features/shop/utils/zipcode-prefixes.js
/**
 * Postleitzahlgebiete einer Versandzone (dev/shop-versand.md,
 * „Postleitzahlgebiete“): Gespeichert werden nur Anfangsstücke — „15378“
 * trifft genau diese Postleitzahl, „153“ alle, die so beginnen. Die Maske
 * nimmt auch Bereiche an und zerlegt sie hier in Anfangsstücke.
 */

/** Längste Ziffernfolge, die als Bereichsgrenze angenommen wird */
const MAX_RANGE_DIGITS = 12

/**
 * Vergleichsform einer Postleitzahl, wie shop_zipcode_clean in der Datenbank:
 * Großbuchstaben, ohne vorangestelltes Länderkürzel („D-15378“), ohne
 * Leerzeichen und Bindestriche.
 *
 * @param {string} text Eingabe
 * @returns {string} Vergleichsform, leer = nichts Brauchbares
 */
export function cleanZipcode(text) {
    return String(text ?? '')
        .trim()
        .toUpperCase()
        .replace(/^[A-Z]{1,3}-/, '')
        .replace(/[^A-Z0-9]/g, '')
}

/**
 * Zerlegt einen numerischen Bereich in die kleinste Menge von Anfangsstücken,
 * die genau ihn abdeckt. Beide Grenzen sind Ziffernfolgen gleicher Länge,
 * führende Nullen bleiben erhalten.
 *
 * @param {string} from untere Grenze, etwa „15230“
 * @param {string} to obere Grenze, etwa „15378“
 * @returns {string[]} Anfangsstücke, aufsteigend
 */
export function rangePrefixes(from, to) {
    const length = from.length
    const end = BigInt(to)
    const prefixes = []
    let current = BigInt(from)
    while (current <= end) {
        // größter Zehnerblock, der hier beginnt und ganz im Bereich liegt;
        // mindestens eine Stelle bleibt stehen
        let digits = 0
        while (digits < length - 1) {
            const block = 10n ** BigInt(digits + 1)
            if (current % block !== 0n || current + block - 1n > end) break
            digits++
        }
        prefixes.push(String(current).padStart(length, '0').slice(0, length - digits))
        current += 10n ** BigInt(digits)
    }
    return prefixes
}

/**
 * Liest eine eingegebene Liste: Einträge mit Komma, Semikolon oder
 * Zeilenumbruch getrennt; je Eintrag eine Postleitzahl, ein Anfangsstück oder
 * ein numerischer Bereich („15230-15378“). Ein Bereich gilt nur bei gleich
 * langen Ziffernfolgen — „00-001“ (Polen) oder „1000-001“ (Portugal) bleiben
 * einzelne Postleitzahlen; ein absteigender Bereich gilt als nicht erkannt.
 *
 * @param {string} text Eingabe
 * @returns {{prefixes: string[], invalid: string[]}} Anfangsstücke in
 *          Vergleichsform, sortiert und ohne von kürzeren abgedeckte;
 *          invalid = nicht erkannte Einträge
 */
export function parseZipcodeList(text) {
    const found = new Set()
    const invalid = []
    String(text ?? '')
        .split(/[,;\n\r\t]+/)
        .map(entry => entry.trim())
        .filter(Boolean)
        .forEach(entry => {
            const range = entry.match(/^(\d+)\s*(?:-|–|—|\.{2,})\s*(\d+)$/)
            if (range && range[1].length === range[2].length && range[1].length <= MAX_RANGE_DIGITS) {
                // gleich lange Ziffernfolgen sind ein Bereich — absteigend ist er ein Tippfehler
                if (BigInt(range[1]) <= BigInt(range[2])) {
                    rangePrefixes(range[1], range[2]).forEach(prefix => found.add(prefix))
                } else {
                    invalid.push(entry)
                }
                return
            }
            const cleaned = cleanZipcode(entry)
            if (cleaned) found.add(cleaned)
            else invalid.push(entry)
        })
    const all = [...found]
    const prefixes = all
        .filter(prefix => !all.some(other => other !== prefix && prefix.startsWith(other)))
        .sort()
    return { prefixes, invalid }
}
