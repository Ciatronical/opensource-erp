// src/core/lib/office/sheet-formula.js
//
// Zellbezüge und Formeltext für die Tabellen-Editoren (XLSX und ODS).
// Intern gilt überall die Excel-Schreibweise (A1, englische Funktionsnamen,
// Komma als Trenner). Reines JS ohne Browser-APIs.

export const MAX_ROW = 1048576
export const MAX_COL = 16384

/** Spaltennummer (0-basiert) → Buchstaben */
export function colName(col) {
    let n = col + 1
    let out = ''
    while (n > 0) {
        const rest = (n - 1) % 26
        out = String.fromCharCode(65 + rest) + out
        n = Math.floor((n - 1) / 26)
    }
    return out
}

/** Buchstaben → Spaltennummer (0-basiert) */
export function colIndex(name) {
    let n = 0
    for (const ch of name.toUpperCase()) n = n * 26 + (ch.charCodeAt(0) - 64)
    return n - 1
}

/** Zeile/Spalte (0-basiert) → "B3" */
export function cellName(row, col) {
    return colName(col) + (row + 1)
}

/** "B3" → { row, col } (0-basiert) oder null */
export function parseCellName(text) {
    const m = /^\$?([A-Za-z]{1,3})\$?(\d+)$/.exec(text)
    if (!m) return null
    const col = colIndex(m[1])
    const row = parseInt(m[2], 10) - 1
    if (col < 0 || col >= MAX_COL || row < 0 || row >= MAX_ROW) return null
    return { row, col }
}

/** Bereich "A1:B3" → { row1, col1, row2, col2 } (0-basiert, geordnet) oder null */
export function parseRangeName(text) {
    const parts = text.split(':')
    const a = parseCellName(parts[0])
    const b = parseCellName(parts[1] ?? parts[0])
    if (!a || !b || parts.length > 2) return null
    return {
        row1: Math.min(a.row, b.row), col1: Math.min(a.col, b.col),
        row2: Math.max(a.row, b.row), col2: Math.max(a.col, b.col),
    }
}

const ERROR_LITERAL = /#(?:NULL!|DIV\/0!|VALUE!|REF!|NAME\?|NUM!|N\/A)/y
const SHEET_PART = "(?:'(?:[^']|'')+'|[A-Za-z_\\u00C0-\\uFFFF][\\w.\\u00C0-\\uFFFF]*)!"
const CELL_PART = '\\$?[A-Za-z]{1,3}\\$?\\d+'
const REF_RE = new RegExp(
    '(' + SHEET_PART + ')?(' + CELL_PART + '(?::' + CELL_PART + ')?|\\$?[A-Za-z]{1,3}:\\$?[A-Za-z]{1,3}|\\$?\\d+:\\$?\\d+)(?![\\w.(\\[!])',
    'y',
)
const NUMBER_RE = /(?:\d+\.?\d*|\.\d+)(?:[eE][+-]?\d+)?/y
const IDENT_RE = /[A-Za-z_À-￿\\][\w.À-￿\\]*/y
const WS_RE = /\s+/y

function parseEnd(text) {
    let m = /^(\$?)([A-Za-z]{1,3})(\$?)(\d+)$/.exec(text)
    if (m) return { col: colIndex(m[2]), colAbs: !!m[1], row: parseInt(m[4], 10) - 1, rowAbs: !!m[3] }
    m = /^(\$?)([A-Za-z]{1,3})$/.exec(text)
    if (m) return { col: colIndex(m[2]), colAbs: !!m[1], row: null, rowAbs: false }
    m = /^(\$?)(\d+)$/.exec(text)
    if (m) return { col: null, colAbs: false, row: parseInt(m[2], 10) - 1, rowAbs: !!m[1] }
    return null
}

function unquoteSheet(raw) {
    if (raw.startsWith("'")) return raw.slice(1, -1).replace(/''/g, "'")
    return raw
}

/** Blattname für eine Formel (mit Hochkommas, wenn nötig) */
export function quoteSheet(name) {
    if (/^[A-Za-z_À-￿][\wÀ-￿]*$/.test(name) && !/^[A-Za-z]{1,3}\d+$/.test(name) && !/^[Rr]\d*[Cc]\d*$/.test(name)) return name
    return "'" + name.replace(/'/g, "''") + "'"
}

/**
 * Formel in Einzelteile zerlegen. Tokentypen: ws, str, num, bool, err, ref, func,
 * name, op, unsupported (eckige Klammern: Tabellen- und externe Bezüge).
 * Setzt man die Texte wieder zusammen, entsteht die Formel unverändert.
 *
 * @param {string} formula ohne führendes "="
 * @returns {{type: string, text: string, ref?: object}[]}
 */
export function tokenize(formula) {
    const tokens = []
    let i = 0
    const n = formula.length
    while (i < n) {
        const ch = formula[i]
        WS_RE.lastIndex = i
        let m = WS_RE.exec(formula)
        if (m) { tokens.push({ type: 'ws', text: m[0] }); i += m[0].length; continue }
        if (ch === '"') {
            let j = i + 1
            while (j < n) {
                if (formula[j] === '"') {
                    if (formula[j + 1] === '"') { j += 2; continue }
                    break
                }
                j++
            }
            tokens.push({ type: 'str', text: formula.slice(i, j + 1) })
            i = j + 1
            continue
        }
        if (ch === '#') {
            ERROR_LITERAL.lastIndex = i
            m = ERROR_LITERAL.exec(formula)
            if (m) { tokens.push({ type: 'err', text: m[0] }); i += m[0].length; continue }
        }
        if (ch === '[') {
            const end = formula.indexOf(']', i)
            const stop = end < 0 ? n : end + 1
            tokens.push({ type: 'unsupported', text: formula.slice(i, stop) })
            i = stop
            continue
        }
        REF_RE.lastIndex = i
        m = REF_RE.exec(formula)
        if (m) {
            const sheetRaw = m[1] ? m[1].slice(0, -1) : null
            const parts = m[2].split(':')
            const from = parseEnd(parts[0])
            const to = parts[1] ? parseEnd(parts[1]) : null
            const valid = from && (!parts[1] || to)
                && (from.col == null || from.col < MAX_COL) && (from.row == null || from.row < MAX_ROW)
                && (!to || ((to.col == null || to.col < MAX_COL) && (to.row == null || to.row < MAX_ROW)))
            if (valid) {
                tokens.push({
                    type: 'ref',
                    text: m[0],
                    ref: { sheet: sheetRaw == null ? null : unquoteSheet(sheetRaw), sheetRaw, from, to },
                })
                i += m[0].length
                continue
            }
        }
        NUMBER_RE.lastIndex = i
        m = NUMBER_RE.exec(formula)
        if (m) { tokens.push({ type: 'num', text: m[0] }); i += m[0].length; continue }
        IDENT_RE.lastIndex = i
        m = IDENT_RE.exec(formula)
        if (m) {
            let j = i + m[0].length
            // Blattname mit Hochkommas vor Ausrufezeichen ohne gültigen Bezug dahinter: als Namen lassen
            if (formula[j] === '(') tokens.push({ type: 'func', text: m[0] })
            else if (/^(?:true|false)$/i.test(m[0])) tokens.push({ type: 'bool', text: m[0] })
            else tokens.push({ type: 'name', text: m[0] })
            i = j
            continue
        }
        if (ch === "'") {
            // Blattname mit Hochkommas, dessen Bezug nicht lesbar ist
            const end = formula.indexOf("'", i + 1)
            const stop = end < 0 ? n : end + 1
            tokens.push({ type: 'unsupported', text: formula.slice(i, stop) })
            i = stop
            continue
        }
        const two = formula.slice(i, i + 2)
        if (two === '<>' || two === '<=' || two === '>=') { tokens.push({ type: 'op', text: two }); i += 2; continue }
        tokens.push({ type: 'op', text: ch })
        i++
    }
    return tokens
}

export function joinTokens(tokens) {
    return tokens.map((t) => t.text).join('')
}

function endText(end, isRange, kind) {
    const col = end.col == null ? '' : (end.colAbs ? '$' : '') + colName(end.col)
    const row = end.row == null ? '' : (end.rowAbs ? '$' : '') + (end.row + 1)
    return kind === 'cols' ? col : kind === 'rows' ? row : col + row
}

/** Text eines Bezug-Tokens aus seinen Teilen neu aufbauen */
export function refText(ref, sheetOverride) {
    const kind = ref.from.row == null ? 'cols' : ref.from.col == null ? 'rows' : 'cell'
    const sheet = sheetOverride !== undefined ? sheetOverride : ref.sheet
    let text = sheet != null ? quoteSheet(sheet) + '!' : ''
    text += endText(ref.from, !!ref.to, kind)
    if (ref.to) text += ':' + endText(ref.to, true, kind)
    return text
}

function shiftEnd(end, dRow, dCol) {
    const out = { ...end }
    if (end.col != null && !end.colAbs) out.col = end.col + dCol
    if (end.row != null && !end.rowAbs) out.row = end.row + dRow
    if ((out.col != null && (out.col < 0 || out.col >= MAX_COL)) || (out.row != null && (out.row < 0 || out.row >= MAX_ROW))) return null
    return out
}

/**
 * Relative Bezüge einer Formel verschieben (gemeinsame Formeln, Kopieren).
 *
 * @param {string} formula ohne "="
 * @returns {string}
 */
export function shiftFormula(formula, dRow, dCol) {
    if (!dRow && !dCol) return formula
    return joinTokens(tokenize(formula).map((t) => {
        if (t.type !== 'ref') return t
        const from = shiftEnd(t.ref.from, dRow, dCol)
        const to = t.ref.to ? shiftEnd(t.ref.to, dRow, dCol) : null
        if (!from || (t.ref.to && !to)) return { type: 'err', text: '#REF!' }
        return { type: 'ref', text: refText({ ...t.ref, from, to }), ref: { ...t.ref, from, to } }
    }))
}

/**
 * Bezüge einer Formel als Rechtecke (0-basiert).
 *
 * @param {object[]} tokens aus tokenize()
 * @param {string} ownSheet Name des Blatts, in dem die Formel steht
 * @param {(name: string) => object|null} [resolveName] definierter Name → { sheet, row1, col1, row2, col2 }
 * @returns {{ sheet: string, row1: number, col1: number, row2: number, col2: number }[]}
 */
export function formulaRanges(tokens, ownSheet, resolveName) {
    const out = []
    for (const t of tokens) {
        if (t.type === 'ref') {
            const r = t.ref
            const a = r.from
            const b = r.to || r.from
            out.push({
                sheet: r.sheet ?? ownSheet,
                row1: Math.min(a.row ?? 0, b.row ?? 0),
                row2: a.row == null ? MAX_ROW - 1 : Math.max(a.row, b.row),
                col1: Math.min(a.col ?? 0, b.col ?? 0),
                col2: a.col == null ? MAX_COL - 1 : Math.max(a.col, b.col),
            })
            if (a.row == null) { out[out.length - 1].row1 = 0; out[out.length - 1].row2 = MAX_ROW - 1 }
            if (a.col == null) { out[out.length - 1].col1 = 0; out[out.length - 1].col2 = MAX_COL - 1 }
        } else if (t.type === 'name' && resolveName) {
            const r = resolveName(t.text)
            if (r) out.push(r)
        }
    }
    return out
}

/** Namen aller Funktionen der Formel (großgeschrieben, ohne _xlfn.-Vorsatz) */
export function formulaFunctions(tokens) {
    return tokens.filter((t) => t.type === 'func').map((t) => cleanFunctionName(t.text))
}

export function cleanFunctionName(name) {
    return name.replace(/^(?:_xlfn\.|_xlws\.|_xlfn\._xlws\.|COM\.MICROSOFT\.)/i, '').toUpperCase()
}

/** Kommt der Name ohne Klammern vor und ist weder Wahrheitswert noch ein bekannter Name? (für Prüfungen) */
export function formulaNames(tokens) {
    return tokens.filter((t) => t.type === 'name').map((t) => t.text)
}

// ─── Zeilen/Spalten einfügen und löschen ──────────────────────────────

/**
 * Bereich von Zeilen oder Spalten (0-basiert, einschließlich) nach einer Strukturänderung.
 * Einfügen: was ab "at" liegt, rückt um "count" nach hinten; ein Bereich, der "at" überspannt,
 * wächst. Löschen: gelöschte Enden rücken an die Schnittstelle, ein ganz gelöschter Bereich
 * ergibt null.
 *
 * @param {{ mode: 'insert'|'delete', at: number, count: number }} op
 * @param {number} max Anzahl der möglichen Zeilen/Spalten
 * @returns {[number, number] | null}
 */
export function transformSpan(lo, hi, op, max) {
    const { mode, at, count } = op
    if (mode === 'insert') {
        const nlo = lo >= at ? lo + count : lo
        const nhi = hi >= at ? hi + count : hi
        if (nlo >= max) return null
        return [nlo, Math.min(nhi, max - 1)]
    }
    const end = at + count - 1
    if (lo >= at && hi <= end) return null
    const nlo = lo < at ? lo : (lo <= end ? at : lo - count)
    const nhi = hi < at ? hi : (hi <= end ? at - 1 : hi - count)
    return [nlo, nhi]
}

/**
 * Bezüge einer Formel nach dem Einfügen/Löschen von Zeilen oder Spalten in einem Blatt anpassen.
 * Absolute und relative Bezüge ziehen gleichermaßen mit; Bezüge auf ganz gelöschte Zellen werden #REF!.
 * Wirft bei 3D-Bezügen (Blatt1:Blatt3!A1), weil sich dort nicht sicher sagen lässt, ob das Blatt betroffen ist.
 *
 * @param {string} formula ohne "="
 * @param {{ own: string, target: string, op: { axis: 'row'|'col', mode: string, at: number, count: number } }} ctx
 *   own = Blatt, in dem die Formel steht; target = Blatt, dessen Struktur sich ändert
 * @returns {{ text: string, changed: boolean }}
 */
export function adjustFormula(formula, ctx) {
    const { own, target, op } = ctx
    const key = op.axis === 'row' ? 'row' : 'col'
    const max = op.axis === 'row' ? MAX_ROW : MAX_COL
    const same = (a, b) => String(a).toLowerCase() === String(b).toLowerCase()
    const tokens = tokenize(formula)
    let changed = false
    const out = []
    for (let i = 0; i < tokens.length; i++) {
        const t = tokens[i]
        if (t.type !== 'ref') { out.push(t); continue }
        const prev = tokens[i - 1]
        if (t.ref.sheet != null && prev && prev.type === 'op' && prev.text === ':') throw new Error('3d_reference')
        if (prev && prev.type === 'unsupported' && prev.text.startsWith('[') && prev.text.endsWith(']')) { out.push(t); continue }
        const sheet = t.ref.sheet ?? own
        if (!same(sheet, target)) { out.push(t); continue }
        const a = t.ref.from
        const b = t.ref.to || t.ref.from
        if (a[key] == null) { out.push(t); continue }
        const lo = Math.min(a[key], b[key])
        const hi = Math.max(a[key], b[key])
        const span = transformSpan(lo, hi, op, max)
        if (!span) { out.push({ type: 'err', text: '#REF!' }); changed = true; continue }
        if (span[0] === lo && span[1] === hi) { out.push(t); continue }
        const map = (end) => ({ ...end, [key]: end[key] === lo ? span[0] : span[1] })
        const from = map(a)
        const to = t.ref.to ? map(t.ref.to) : null
        const ref = { ...t.ref, from, to }
        out.push({ type: 'ref', text: refText(ref), ref })
        changed = true
    }
    return { text: changed ? joinTokens(out) : formula, changed }
}

/**
 * Bereichsliste wie "A1:B2 D5" (sqref, Verbund, Hyperlink) nach einer Strukturänderung.
 * Ganz gelöschte Bereiche entfallen; Ergebnis ist ein leerer Text, wenn nichts übrig bleibt.
 * Wirft bei nicht lesbaren Einträgen (z. B. "A:A").
 */
export function adjustRangeList(text, op) {
    const max = op.axis === 'row' ? MAX_ROW : MAX_COL
    const out = []
    for (const part of String(text).trim().split(/\s+/)) {
        if (!part) continue
        const r = parseRangeName(part.replace(/\$/g, ''))
        if (!r) throw new Error('unreadable_range')
        const [lo, hi] = op.axis === 'row' ? [r.row1, r.row2] : [r.col1, r.col2]
        const span = transformSpan(lo, hi, op, max)
        if (!span) continue
        const n = op.axis === 'row' ? { ...r, row1: span[0], row2: span[1] } : { ...r, col1: span[0], col2: span[1] }
        const a = cellName(n.row1, n.col1)
        const b = cellName(n.row2, n.col2)
        out.push(a === b ? a : a + ':' + b)
    }
    return out.join(' ')
}

// ─── OpenFormula (ODS) ↔ Excel-Schreibweise ───────────────────────────

function splitOutsideQuotes(text, sep) {
    const parts = []
    let current = ''
    let quoted = false
    for (const ch of text) {
        if (ch === "'") quoted = !quoted
        if (ch === sep && !quoted) { parts.push(current); current = ''; continue }
        current += ch
    }
    parts.push(current)
    return parts
}

function odsEnd(text) {
    // [$]['Blatt'|Blatt].Zelle
    const m = /^(\$?)('(?:[^']|'')+'|[^.']*)\.(.+)$/.exec(text)
    if (!m) return null
    const end = parseEnd(m[3])
    if (!end) return null
    return { sheet: m[2] ? unquoteSheet(m[2]) : null, end }
}

function odsRefToA1(inner) {
    if (/^\.?#REF!$/.test(inner)) return '#REF!'
    const parts = splitOutsideQuotes(inner, ':')
    const a = odsEnd(parts[0])
    const b = parts[1] != null ? odsEnd(parts[1]) : null
    if (!a || (parts[1] != null && !b) || parts.length > 2) return null
    const kind = a.end.row == null ? 'cols' : a.end.col == null ? 'rows' : 'cell'
    let text = a.sheet != null ? quoteSheet(a.sheet) + '!' : ''
    text += endText(a.end, !!b, kind)
    if (b) {
        // Blattwechsel innerhalb des Bereichs (3D) ist nicht darstellbar
        if (b.sheet != null && b.sheet !== a.sheet) return null
        text += ':' + endText(b.end, true, kind)
    }
    return text
}

/**
 * OpenFormula-Text (ohne "of:=") → Excel-Schreibweise. Gibt null zurück, wenn
 * ein Bezug nicht abbildbar ist.
 */
export function odsFormulaToA1(body) {
    let out = ''
    let i = 0
    let braces = 0
    while (i < body.length) {
        const ch = body[i]
        if (ch === '"') {
            let j = i + 1
            while (j < body.length) {
                if (body[j] === '"') { if (body[j + 1] === '"') { j += 2; continue } break }
                j++
            }
            out += body.slice(i, j + 1)
            i = j + 1
            continue
        }
        if (ch === '[') {
            // bis zur schließenden Klammer, Hochkomma-Namen können "]" enthalten
            let j = i + 1
            let quoted = false
            while (j < body.length && (quoted || body[j] !== ']')) {
                if (body[j] === "'") quoted = !quoted
                j++
            }
            const ref = odsRefToA1(body.slice(i + 1, j))
            if (ref == null) return null
            out += ref
            i = j + 1
            continue
        }
        if (ch === '{') braces++
        if (ch === '}') braces--
        if (ch === ';') out += ','
        else if (ch === '|' && braces > 0) out += ';'
        else out += ch
        i++
    }
    // Funktionsnamen: Herstellervorsätze entfernen
    return out.replace(/\b(?:COM\.MICROSOFT\.)/g, '')
}

/** Excel-Schreibweise → OpenFormula-Text (ohne "of:=") */
export function a1ToOdsFormula(formula) {
    let braces = 0
    return tokenize(formula).map((t) => {
        if (t.type === 'ref') {
            const r = t.ref
            const kind = r.from.row == null ? 'cols' : r.from.col == null ? 'rows' : 'cell'
            const sheet = r.sheet != null ? '$' + quoteSheet(r.sheet) : ''
            let text = '[' + sheet + '.' + endText(r.from, !!r.to, kind)
            if (r.to) text += ':.' + endText(r.to, true, kind)
            return text + ']'
        }
        if (t.type === 'func') return t.text.replace(/^(?:_xlfn\.|_xlws\.)+/i, '')
        if (t.type === 'op') {
            if (t.text === '{') braces++
            if (t.text === '}') braces--
            if (t.text === ',') return ';'
            if (t.text === ';' && braces > 0) return '|'
        }
        return t.text
    }).join('')
}

/** Anzahl der Zellen eines Bereichs, ohne die Grenzen auszuwerten (Hilfe für Warnungen) */
export function rangeSize(range) {
    return (range.row2 - range.row1 + 1) * (range.col2 - range.col1 + 1)
}
