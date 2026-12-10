// src/features/banking/composables/useTxSearch.js
//
// Suche über Bankumsätze: Wörter sind UND-verknüpft; ein Wort, das wie ein Betrag aussieht ("159,03", ">500", "<=50",
// "100-200"), prüft den Absolutbetrag. Gemeinsame Grundlage der Umsatzliste im Banking und des Bank-Eingangs der
// Hausverwaltung, damit beide dieselbe Schreibweise verstehen.

/**
 * Zahl aus deutscher oder englischer Schreibweise lesen — letzter Trenner ist
 * der Dezimaltrenner. Spiegelt _bt_parseAmount() im Backend.
 */
export function parseSearchAmount(raw) {
    if (!/^[0-9.,]+$/.test(raw)) return null
    const lastSep = Math.max(raw.lastIndexOf(','), raw.lastIndexOf('.'))
    if (lastSep < 0) return parseFloat(raw)
    const decimals = raw.length - lastSep - 1
    if (decimals >= 1 && decimals <= 2) {
        return parseFloat(raw.slice(0, lastSep).replace(/[.,]/g, '') + '.' + raw.slice(lastSep + 1))
    }
    return parseFloat(raw.replace(/[.,]/g, ''))
}

/**
 * Betrags-Token auswerten: "159,03", ">500", "<=50", "100-200". Liefert eine
 * Prüffunktion auf den Absolutbetrag oder null, wenn das Wort kein Betrag ist.
 * Spiegelt _bt_amountSearchCondition() im Backend.
 */
export function amountMatcher(tok) {
    const m = tok.match(/^(>=|<=|>|<)?\s*([0-9][0-9.,]*)\s*(?:-\s*([0-9][0-9.,]*))?$/)
    if (!m) return null
    const op = m[1] || ''
    const from = parseSearchAmount(m[2])
    const to = m[3] ? parseSearchAmount(m[3]) : null
    if (from === null || Number.isNaN(from)) return null
    if (to !== null && !Number.isNaN(to)) {
        const lo = Math.min(from, to), hi = Math.max(from, to)
        return v => v >= lo && v <= hi
    }
    switch (op) {
        case '>':  return v => v > from
        case '>=': return v => v >= from
        case '<':  return v => v < from
        case '<=': return v => v <= from
        // Reine Zahl: Betrag ODER Textreffer (z. B. Rechnungsnummer im Zweck)
        default:   return null
    }
}

/**
 * Prüft einen Umsatz gegen den Suchtext
 *
 * @param {string} query - Suchtext (Wörter durch Leerzeichen getrennt)
 * @param {string} haystack - durchsuchbarer Text des Umsatzes, klein geschrieben
 * @param {number|string} amount - Betrag des Umsatzes (das Vorzeichen zählt nicht)
 * @return {boolean} true, wenn alle Wörter passen (leerer Suchtext passt immer)
 */
export function matchesTxSearch(query, haystack, amount) {
    const tokens = String(query || '').trim().toLowerCase().split(/\s+/).filter(Boolean)
    if (!tokens.length) return true
    const betrag = Math.round(Math.abs(Number(amount) || 0) * 100) / 100
    return tokens.every(tok => {
        const cmp = amountMatcher(tok)
        if (cmp) return cmp(betrag)
        const val = parseSearchAmount(tok)
        if (val !== null && !Number.isNaN(val) && betrag === val) return true
        return haystack.includes(tok)
    })
}

/**
 * Beschreibt, wie das erste Betrags-Wort des Suchtexts verstanden wurde
 *
 * @param {string} query - Suchtext
 * @return {{kind: 'range', from: number, to: number}|{kind: 'compare', op: string, amount: number}|{kind: 'exact', amount: number}|null}
 */
export function txSearchAmountHint(query) {
    for (const tok of String(query || '').trim().split(/\s+/).filter(Boolean)) {
        const m = tok.match(/^(>=|<=|>|<)?\s*([0-9][0-9.,]*)\s*(?:-\s*([0-9][0-9.,]*))?$/)
        if (!m) continue
        const from = parseSearchAmount(m[2])
        if (from === null || Number.isNaN(from)) continue
        const to = m[3] ? parseSearchAmount(m[3]) : null
        if (to !== null && !Number.isNaN(to)) return { kind: 'range', from: Math.min(from, to), to: Math.max(from, to) }
        if (m[1]) return { kind: 'compare', op: m[1], amount: from }
        return { kind: 'exact', amount: from }
    }
    return null
}
