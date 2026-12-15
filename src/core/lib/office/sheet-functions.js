// src/core/lib/office/sheet-functions.js
//
// Ergänzung zu fast-formula-parser: häufig gebrauchte Tabellenfunktionen, die
// die Bibliothek nicht mitbringt (MAX, MIN, COUNTA, UPPER, SUMIFS, MATCH …).
// Alles andere, was weder dort noch hier steht, gilt als "nicht unterstützt":
// der Editor lässt den alten Wert stehen und warnt, rechnet aber nie falsch.

import FormulaParser from 'fast-formula-parser'

const { FormulaHelpers: H, Types, FormulaError } = FormulaParser

// Die Bibliothek flacht Bereiche mit concat in einer reduce-Schleife ab: quadratisch,
// bei einer Spalte mit 50.000 Zellen dauert ein SUM ca. 10 Sekunden. Linear ersetzen.
H.flattenDeep = function flattenDeep(arr) {
    const out = []
    const walk = (list) => {
        for (const item of list) {
            if (Array.isArray(item)) walk(item)
            else out.push(item)
        }
    }
    walk(arr)
    return out
}

/** Funktion, die wir bewusst nicht berechnen */
export class UnsupportedFunction extends Error {
    constructor(name) {
        super('Funktion nicht unterstützt: ' + name)
        this.functionName = name
    }
}

function collect(params, { numbersOnly = true } = {}) {
    const out = []
    H.flattenParams(params, null, true, (item, info) => {
        if (item instanceof FormulaError) throw item
        if (numbersOnly) {
            if (typeof item === 'number') out.push(item)
            else if (info.isLiteral) {
                if (typeof item === 'boolean') out.push(item ? 1 : 0)
                else if (typeof item === 'string' && item.trim() !== '' && !isNaN(Number(item))) out.push(Number(item))
                else if (item !== null && item !== undefined) throw FormulaError.VALUE
            }
        } else {
            out.push(item)
        }
    })
    return out
}

function grid(param) {
    const v = param.value
    return Array.isArray(v) ? v : [[v]]
}

function flat(param) {
    return grid(param).flat()
}

function wildcardRegex(pattern) {
    let out = ''
    for (let i = 0; i < pattern.length; i++) {
        const ch = pattern[i]
        if (ch === '~' && i + 1 < pattern.length) { out += pattern[++i].replace(/[.*+?^${}()|[\]\\]/g, '\\$&'); continue }
        if (ch === '*') out += '[\\s\\S]*'
        else if (ch === '?') out += '[\\s\\S]'
        else out += ch.replace(/[.*+?^${}()|[\]\\]/g, '\\$&')
    }
    return new RegExp('^' + out + '$', 'i')
}

/** Kriterium wie bei SUMIF/COUNTIF → Prüffunktion */
function criterion(raw) {
    if (typeof raw === 'number') return (v) => typeof v === 'number' && v === raw
    if (typeof raw === 'boolean') return (v) => v === raw
    if (raw === null || raw === undefined) return (v) => v === null || v === ''
    const text = String(raw)
    const m = /^(<=|>=|<>|<|>|=)?([\s\S]*)$/.exec(text)
    const op = m[1] || '='
    const rhs = m[2]
    const asNumber = rhs.trim() !== '' && !isNaN(Number(rhs)) ? Number(rhs) : null
    if (asNumber !== null) {
        const cmp = {
            '=': (v) => v === asNumber, '<>': (v) => v !== asNumber,
            '<': (v) => v < asNumber, '>': (v) => v > asNumber, '<=': (v) => v <= asNumber, '>=': (v) => v >= asNumber,
        }[op]
        return (v) => (typeof v === 'number' ? cmp(v) : op === '<>')
    }
    if (/^(true|false)$/i.test(rhs) && (op === '=' || op === '<>')) {
        const want = rhs.toLowerCase() === 'true'
        return (v) => (op === '=' ? v === want : v !== want)
    }
    if (rhs === '') {
        if (op === '=') return (v) => v === null || v === ''
        if (op === '<>') return (v) => !(v === null || v === '')
    }
    const re = wildcardRegex(rhs)
    if (op === '=') return (v) => typeof v === 'string' && re.test(v)
    if (op === '<>') return (v) => !(typeof v === 'string' && re.test(v))
    const lower = rhs.toLowerCase()
    return (v) => {
        if (typeof v !== 'string') return false
        const c = v.toLowerCase().localeCompare(lower)
        return op === '<' ? c < 0 : op === '>' ? c > 0 : op === '<=' ? c <= 0 : c >= 0
    }
}

/** Zeilen, in denen alle Kriterienpaare zutreffen (Paare ab Index start) */
function matchingPositions(args, start) {
    const pairs = []
    for (let i = start; i + 1 < args.length; i += 2) pairs.push([flat(args[i]), criterion(H.accept(args[i + 1]))])
    if (!pairs.length) throw FormulaError.VALUE
    const size = pairs[0][0].length
    const hits = []
    for (let k = 0; k < size; k++) {
        if (pairs.every(([cells, test]) => cells.length === size && test(cells[k]))) hits.push(k)
    }
    return hits
}

/** VLOOKUP/HLOOKUP: Text ohne Beachtung der Groß-/Kleinschreibung, Platzhalter bei exakter Suche */
function lookupIn(lookup, table, index, approx, horizontal) {
    const x = H.accept(lookup)
    const g = grid(table)
    const n = Math.trunc(H.accept(index, Types.NUMBER))
    const exact = approx !== undefined && !approx.omitted && !H.accept(approx, Types.BOOLEAN)
    const lines = horizontal ? g[0].map((_, c) => g.map((row) => row[c])) : g
    if (n < 1) throw FormulaError.VALUE
    if (n > (lines[0]?.length || 0)) throw FormulaError.REF
    const keyOf = (line) => line[0]
    let found = -1
    if (exact) {
        const wild = typeof x === 'string' && /[*?~]/.test(x) ? wildcardRegex(x) : null
        found = lines.findIndex((line) => {
            const k = keyOf(line)
            if (wild) return typeof k === 'string' && wild.test(k)
            return typeof k === typeof x && compareLoose(k, x) === 0
        })
    } else {
        for (let i = 0; i < lines.length; i++) {
            const k = keyOf(lines[i])
            if (typeof k !== typeof x || k === null) continue
            if (compareLoose(k, x) <= 0) found = i
            else break
        }
    }
    if (found < 0) throw FormulaError.NA
    const v = lines[found][n - 1]
    if (v instanceof FormulaError) throw v
    return v === null || v === undefined ? 0 : v
}

function variance(values, sample) {
    const n = values.length
    if (n < (sample ? 2 : 1)) throw FormulaError.DIV0
    const mean = values.reduce((a, b) => a + b, 0) / n
    return values.reduce((a, b) => a + (b - mean) ** 2, 0) / (sample ? n - 1 : n)
}

function median(values) {
    if (!values.length) throw FormulaError.NUM
    const s = [...values].sort((a, b) => a - b)
    const mid = Math.floor(s.length / 2)
    return s.length % 2 ? s[mid] : (s[mid - 1] + s[mid]) / 2
}

function compareLoose(a, b) {
    if (typeof a === 'number' && typeof b === 'number') return a - b
    return String(a).toLowerCase().localeCompare(String(b).toLowerCase())
}

function subtotal(fn, args) {
    const n = collect(args)
    switch (fn) {
        case 1: if (!n.length) throw FormulaError.DIV0; return n.reduce((a, b) => a + b, 0) / n.length
        case 2: return n.length
        case 3: return flatCount(args)
        case 4: return n.length ? Math.max(...n) : 0
        case 5: return n.length ? Math.min(...n) : 0
        case 6: return n.reduce((a, b) => a * b, 1)
        case 7: return Math.sqrt(variance(n, true))
        case 8: return Math.sqrt(variance(n, false))
        case 9: return n.reduce((a, b) => a + b, 0)
        case 10: return variance(n, true)
        case 11: return variance(n, false)
        default: throw FormulaError.VALUE
    }
}

function flatCount(args) {
    return collect(args, { numbersOnly: false }).filter((v) => v !== null && v !== undefined).length
}

function num(param) {
    if (param === undefined || param.omitted) return 0
    const v = param.value
    if (v === null || v === undefined) return 0
    return H.accept(param, Types.NUMBER)
}

/** Rundung wie Excel: von Null weg, ohne Gleitkomma-Rest (1,005 → 1,01) */
function roundTo(x, digits, mode) {
    const d = Math.trunc(digits)
    const abs = Math.abs(x)
    const text = String(abs)
    const shifted = Number((text.includes('e') ? abs * 10 ** d : Number(text + 'e' + d)).toPrecision(15))
    const r = mode === 'up' ? Math.ceil(shifted) : mode === 'down' ? Math.floor(shifted) : Math.round(shifted)
    const out = Number(r + 'e' + (-d))
    return x < 0 ? -out : out
}

const EXCEL_EPOCH = Date.UTC(1899, 11, 30)

/** Teile einer Seriennummer, einschließlich Excels Eigenheiten rund um den 29.2.1900 */
function dateParts(serial) {
    if (serial < 0) throw FormulaError.NUM
    const n = Math.floor(serial)
    if (n === 0) return { year: 1900, month: 1, day: 0 }
    if (n === 60) return { year: 1900, month: 2, day: 29 }
    const d = new Date(EXCEL_EPOCH + (n < 60 ? n + 1 : n) * 86400000)
    return { year: d.getUTCFullYear(), month: d.getUTCMonth() + 1, day: d.getUTCDate() }
}

/** Zusatzfunktionen für den Parser (Option "functions") */
export const extraFunctions = {
    ISBLANK: (p) => (p.isCellRef || p.isRangeRef || p.isArray ? flat(p).every((v) => v === null || v === undefined) && flat(p).length === 1 : false),
    PRODUCT: (...p) => { const n = collect(p); return n.length ? n.reduce((a, b) => a * b, 1) : 0 },
    VLOOKUP: (lookup, table, col, approx) => lookupIn(lookup, table, col, approx, false),
    HLOOKUP: (lookup, table, row, approx) => lookupIn(lookup, table, row, approx, true),
    ROUND: (x, d) => roundTo(num(x), num(d), 'half'),
    ROUNDUP: (x, d) => roundTo(num(x), num(d), 'up'),
    ROUNDDOWN: (x, d) => roundTo(num(x), num(d), 'down'),
    TRUNC: (x, d) => roundTo(num(x), d === undefined ? 0 : num(d), 'down'),
    TIME: (h, m, sec) => {
        const total = Math.trunc(num(h)) * 3600 + Math.trunc(num(m)) * 60 + Math.trunc(num(sec))
        if (total < 0) throw FormulaError.NUM
        return (total % 86400) / 86400
    },
    DAY: (v) => dateParts(num(v)).day,
    MONTH: (v) => dateParts(num(v)).month,
    YEAR: (v) => dateParts(num(v)).year,
    DATE: (y, m, d) => {
        let year = Math.trunc(num(y))
        const month = Math.trunc(num(m))
        const day = Math.trunc(num(d))
        if (year < 0 || year > 9999) throw FormulaError.NUM
        if (year < 1900) year += 1900
        // Januar/Februar 1900: Excel zählt in seinem Kalender mit 29.2.1900
        if (year === 1900 && (month === 1 || month === 2) && day >= 0) return (month === 1 ? 0 : 31) + day
        const ms = Date.UTC(year, month - 1, day)
        const serial = (ms - EXCEL_EPOCH) / 86400000
        if (serial < 0) throw FormulaError.NUM
        // vor dem 1.3.1900 zählt Excel einen Tag weniger (der erfundene 29.2.1900)
        return serial < 61 ? serial - 1 : serial
    },
    MAX: (...p) => { const n = collect(p); return n.length ? Math.max(...n) : 0 },
    MIN: (...p) => { const n = collect(p); return n.length ? Math.min(...n) : 0 },
    COUNTA: (...p) => flatCount(p),
    COUNTBLANK: (...p) => collect(p, { numbersOnly: false }).filter((v) => v === null || v === undefined || v === '').length,
    MEDIAN: (...p) => median(collect(p)),
    MODE: (...p) => {
        const n = collect(p)
        const counts = new Map()
        for (const v of n) counts.set(v, (counts.get(v) || 0) + 1)
        let best = null
        let bestCount = 1
        for (const [v, c] of counts) if (c > bestCount) { best = v; bestCount = c }
        if (best === null) throw FormulaError.NA
        return best
    },
    LARGE: (range, k) => {
        const n = collect([range]).sort((a, b) => b - a)
        const i = H.accept(k, Types.NUMBER)
        if (i < 1 || i > n.length) throw FormulaError.NUM
        return n[Math.ceil(i) - 1]
    },
    SMALL: (range, k) => {
        const n = collect([range]).sort((a, b) => a - b)
        const i = H.accept(k, Types.NUMBER)
        if (i < 1 || i > n.length) throw FormulaError.NUM
        return n[Math.ceil(i) - 1]
    },
    RANK: (number, range, order) => {
        const x = H.accept(number, Types.NUMBER)
        const n = collect([range])
        const asc = order !== undefined && !order.omitted && H.accept(order, Types.NUMBER) !== 0
        if (!n.includes(x)) throw FormulaError.NA
        return 1 + n.filter((v) => (asc ? v < x : v > x)).length
    },
    STDEV: (...p) => Math.sqrt(variance(collect(p), true)),
    'STDEV.S': (...p) => Math.sqrt(variance(collect(p), true)),
    'STDEV.P': (...p) => Math.sqrt(variance(collect(p), false)),
    STDEVP: (...p) => Math.sqrt(variance(collect(p), false)),
    VAR: (...p) => variance(collect(p), true),
    'VAR.S': (...p) => variance(collect(p), true),
    'VAR.P': (...p) => variance(collect(p), false),
    VARP: (...p) => variance(collect(p), false),
    UPPER: (t) => String(H.accept(t, Types.STRING)).toUpperCase(),
    SUBSTITUTE: (text, oldText, newText, instance) => {
        const t = String(H.accept(text, Types.STRING))
        const o = String(H.accept(oldText, Types.STRING))
        const nw = String(H.accept(newText, Types.STRING))
        if (o === '') return t
        if (instance === undefined || instance.omitted) return t.split(o).join(nw)
        const which = Math.trunc(H.accept(instance, Types.NUMBER))
        if (which < 1) throw FormulaError.VALUE
        let from = -1
        for (let i = 0; i < which; i++) { from = t.indexOf(o, from + 1); if (from < 0) return t }
        return t.slice(0, from) + nw + t.slice(from + o.length)
    },
    VALUE: (t) => {
        const v = H.accept(t)
        if (typeof v === 'number') return v
        const s = String(v ?? '').trim()
        if (s === '') return 0
        const pct = /^(.*)%$/.exec(s)
        const n = Number(pct ? pct[1] : s)
        if (isNaN(n)) throw FormulaError.VALUE
        return pct ? n / 100 : n
    },
    ISODD: (n) => Math.abs(Math.trunc(H.accept(n, Types.NUMBER))) % 2 === 1,
    CHOOSE: (index, ...values) => {
        const i = Math.trunc(H.accept(index, Types.NUMBER))
        if (i < 1 || i > values.length) throw FormulaError.VALUE
        const chosen = values[i - 1]
        return Array.isArray(chosen.value) ? chosen.value[0][0] : chosen.value
    },
    TEXTJOIN: (delimiter, ignoreEmpty, ...texts) => {
        const d = String(H.accept(delimiter, Types.STRING))
        const skip = H.accept(ignoreEmpty, Types.BOOLEAN)
        const items = collect(texts, { numbersOnly: false }).map((v) => (v === null || v === undefined ? '' : String(v)))
        return (skip ? items.filter((v) => v !== '') : items).join(d)
    },
    MATCH: (lookup, range, type) => {
        const x = H.accept(lookup)
        const items = flat(range)
        const mode = type === undefined || type.omitted ? 1 : H.accept(type, Types.NUMBER)
        if (mode === 0) {
            const wild = typeof x === 'string' && /[*?]/.test(x) ? wildcardRegex(x) : null
            const i = items.findIndex((v) => (wild ? typeof v === 'string' && wild.test(v) : typeof v === typeof x && compareLoose(v, x) === 0))
            if (i < 0) throw FormulaError.NA
            return i + 1
        }
        let found = -1
        for (let i = 0; i < items.length; i++) {
            const v = items[i]
            if (typeof v !== typeof x) continue
            const c = compareLoose(v, x)
            if (mode > 0 ? c <= 0 : c >= 0) found = i
            else break
        }
        if (found < 0) throw FormulaError.NA
        return found + 1
    },
    SUMIFS: (sumRange, ...pairs) => {
        const values = flat(sumRange)
        return matchingPositions([sumRange, ...pairs], 1).reduce((a, k) => a + (typeof values[k] === 'number' ? values[k] : 0), 0)
    },
    COUNTIFS: (...pairs) => matchingPositions(pairs, 0).length,
    AVERAGEIFS: (avgRange, ...pairs) => {
        const values = flat(avgRange)
        const nums = matchingPositions([avgRange, ...pairs], 1).map((k) => values[k]).filter((v) => typeof v === 'number')
        if (!nums.length) throw FormulaError.DIV0
        return nums.reduce((a, b) => a + b, 0) / nums.length
    },
    MAXIFS: (range, ...pairs) => {
        const values = flat(range)
        const nums = matchingPositions([range, ...pairs], 1).map((k) => values[k]).filter((v) => typeof v === 'number')
        return nums.length ? Math.max(...nums) : 0
    },
    MINIFS: (range, ...pairs) => {
        const values = flat(range)
        const nums = matchingPositions([range, ...pairs], 1).map((k) => values[k]).filter((v) => typeof v === 'number')
        return nums.length ? Math.min(...nums) : 0
    },
    SUBTOTAL: (fn, ...refs) => {
        const code = Math.trunc(H.accept(fn, Types.NUMBER))
        // 101–111 überspringen von Hand ausgeblendete Zeilen: das wissen wir nicht
        if (code > 100) throw new UnsupportedFunction('SUBTOTAL')
        return subtotal(code, refs)
    },
    PMT: (rate, nper, pv, fv, type) => {
        const r = H.accept(rate, Types.NUMBER)
        const n = H.accept(nper, Types.NUMBER)
        const p = H.accept(pv, Types.NUMBER)
        const f = fv === undefined || fv.omitted ? 0 : H.accept(fv, Types.NUMBER)
        const t = type === undefined || type.omitted ? 0 : H.accept(type, Types.NUMBER)
        if (r === 0) return -(p + f) / n
        const k = Math.pow(1 + r, n)
        return -(r * (f + p * k)) / ((1 + r * t) * (k - 1))
    },
}

/** Funktionen, die nicht berechnet werden: ihre Bezüge entstehen erst beim Rechnen (Abhängigkeiten unbekannt) oder liefern Matrizen */
export const NEVER_EVALUATE = new Set([
    'OFFSET', 'INDIRECT', 'XLOOKUP', 'LOOKUP', 'FILTER', 'SORT', 'UNIQUE', 'LET', 'LAMBDA', 'SEQUENCE',
    // Ergebnis hängt von der Sprache ab, in der die Datei erstellt wurde (Formatcodes, Trennzeichen)
    'TEXT', 'DOLLAR', 'FIXED', 'DATEVALUE', 'TIMEVALUE', 'BAHTTEXT', 'NUMBERVALUE',
])
