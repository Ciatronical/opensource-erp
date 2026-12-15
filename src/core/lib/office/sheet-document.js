// src/core/lib/office/sheet-document.js
//
// Gemeinsames Modell der Tabellen-Editoren für XLSX und ODS: Blätter, Zellen,
// Eingabe, Neuberechnung, Rückgängig, Warnungen. Das Lesen und das Zurückschreiben
// einzelner Zellen in die Datei erledigen die Formatmodule (xlsx.js, ods.js);
// alles, was der Benutzer nicht anfasst, bleibt dort Byte für Byte erhalten.
//
// Läuft im Browser und unter Node (Tests: tests/office/sheet-*.test.mjs).
// Zeilen und Spalten sind überall 0-basiert.

import FormulaParser from 'fast-formula-parser'
import { OfficeError } from './package.js'
import {
    MAX_COL, MAX_ROW, tokenize, formulaRanges, cleanFunctionName, joinTokens, adjustFormula, transformSpan,
} from './sheet-formula.js'
import {
    cellError, isError, formatValue, parseInput, formatForHint, isDateFormat, shortDateFormat,
} from './sheet-format.js'
import { extraFunctions, UnsupportedFunction, NEVER_EVALUATE } from './sheet-functions.js'

const { FormulaError } = FormulaParser

const SHEET_STRIDE = 2 ** 40

/**
 * Funktionen, die einen Bereich als Ganzes verarbeiten. Steht ein Bereich anderswo
 * (als Operand, als Argument einer Skalarfunktion), gilt in Excel die implizite
 * Schnittmenge bzw. eine Matrixrechnung — das rechnen wir nicht, sondern warnen.
 */
const RANGE_FUNCTIONS = new Set([
    'SUM', 'AVERAGE', 'AVERAGEA', 'COUNT', 'COUNTA', 'COUNTBLANK', 'COUNTIF', 'COUNTIFS', 'SUMIF', 'SUMIFS', 'AVERAGEIF',
    'AVERAGEIFS', 'MAX', 'MIN', 'MAXA', 'MINA', 'MAXIFS', 'MINIFS', 'MEDIAN', 'MODE', 'LARGE', 'SMALL', 'RANK', 'STDEV',
    'STDEV.S', 'STDEV.P', 'STDEVP', 'VAR', 'VAR.S', 'VAR.P', 'VARP', 'PRODUCT', 'SUMSQ', 'SUMPRODUCT', 'VLOOKUP', 'HLOOKUP',
    'MATCH', 'INDEX', 'TEXTJOIN', 'CONCAT', 'SUBTOTAL', 'ROWS', 'COLUMNS', 'ROW', 'COLUMN', 'GEOMEAN', 'HARMEAN', 'DEVSQ', 'AVEDEV',
])

const BLANK_SENSITIVE = new Set([
    'LEN', 'LEFT', 'RIGHT', 'MID', 'TRIM', 'UPPER', 'LOWER', 'PROPER', 'FIND', 'SEARCH', 'EXACT', 'REPLACE', 'SUBSTITUTE',
    'TEXT', 'VALUE', 'REPT', 'CLEAN', 'CODE', 'CONCATENATE', 'CONCAT', 'TEXTJOIN', 'VLOOKUP', 'HLOOKUP', 'MATCH', 'COUNTIF',
    'SUMIF', 'AVERAGEIF', 'COUNTIFS', 'SUMIFS', 'AVERAGEIFS', 'ISTEXT', 'ISNONTEXT', 'N', 'T', 'TYPE', 'ISBLANK',
])

/** Funktionen, die Fehlerwerte absichtlich verarbeiten (das Ergebnis ist dann kein Fehler) */
const ERROR_TOLERANT = new Set([
    'IFERROR', 'IFNA', 'ISERROR', 'ISERR', 'ISNA', 'ISNUMBER', 'ISTEXT', 'ISNONTEXT', 'ISLOGICAL', 'ISBLANK', 'ISREF', 'N', 'T',
    'TYPE', 'ERROR.TYPE', 'COUNT', 'COUNTA', 'COUNTIF', 'COUNTIFS', 'SUMIF', 'SUMIFS', 'AVERAGEIF', 'AVERAGEIFS', 'AGGREGATE',
    'IF', 'IFS', 'CHOOSE', 'SWITCH', 'AND', 'OR', 'ROWS', 'COLUMNS', 'ROW', 'COLUMN', 'COUNTBLANK', 'INDEX', 'MATCH', 'VLOOKUP', 'HLOOKUP',
])

/** Funktionen, deren Ergebnis von der Lage von Zellen abhängt: nach dem Verschieben neu rechnen */
const POSITIONAL = /\b(?:ROW|COLUMN|ROWS|COLUMNS|CELL|OFFSET|INDIRECT|ADDRESS|AREAS|FORMULATEXT|SHEET)\s*\(/i

/** Funktionen, die einen Fehlerwert immer weiterreichen (für Formeln mit #REF! nach dem Löschen) */
const REF_SAFE_FUNCTIONS = new Set(['SUM', 'AVERAGE', 'MIN', 'MAX', 'PRODUCT', 'ROUND', 'ABS', 'SQRT', 'INT'])

/** Funktionen mit Datumsrechnung: im 1904-Datumssystem nicht berechenbar */
const DATE_FUNCTIONS = new Set([
    'DATE', 'YEAR', 'MONTH', 'DAY', 'TODAY', 'NOW', 'WEEKDAY', 'EDATE', 'EOMONTH', 'DATEVALUE', 'DATEDIF', 'DAYS',
    'NETWORKDAYS', 'WORKDAY', 'WEEKNUM', 'ISOWEEKNUM', 'YEARFRAC', 'DAYS360', 'TEXT', 'TIMEVALUE', 'NETWORKDAYS.INTL', 'WORKDAY.INTL',
])

/** Eine Zelle ohne Inhalt */
export function emptyCell() {
    return { v: null, f: null, fmt: null, text: '', style: null, ro: false, stale: false, _x: null }
}

/** Zellzustand sichern (für Rückgängig) */
function snapshot(cell) {
    return cell ? { ...cell } : null
}

export class Sheet {
    constructor(doc, index, name) {
        this.doc = doc
        this.index = index
        this.name = name
        this.hidden = false
        /** Blatt ist geschützt: nur lesen */
        this.readOnly = false
        /** Schlüssel (Zeile * MAX_COL + Spalte) → Zelle */
        this.cells = new Map()
        /** Verbundene Zellen: { row, col, rowSpan, colSpan } */
        this.merges = []
        /** Spalte → Breite in Pixeln; Zeile → Höhe in Pixeln (nur abweichende) */
        this.colWidths = new Map()
        this.rowHeights = new Map()
        this.defaultColWidth = 64
        this.defaultRowHeight = 20
        this.maxRow = -1
        this.maxCol = -1
        /** geänderte Zellen seit dem letzten Schreiben */
        this.touched = new Set()
    }

    static key(row, col) {
        return row * MAX_COL + col
    }

    get rowCount() { return this.maxRow + 1 }
    get colCount() { return this.maxCol + 1 }

    get(row, col) {
        return this.cells.get(row * MAX_COL + col) || null
    }

    put(row, col, cell) {
        this.cells.set(row * MAX_COL + col, cell)
        if (row > this.maxRow) this.maxRow = row
        if (col > this.maxCol) this.maxCol = col
    }

    /** Verbund, in dem die Zelle liegt (oder null) */
    mergeAt(row, col) {
        for (const m of this.merges) {
            if (row >= m.row && row < m.row + m.rowSpan && col >= m.col && col < m.col + m.colSpan) return m
        }
        return null
    }
}

export class SheetDocument {
    /**
     * @param {object} adapter Formatmodul (xlsx.js / ods.js)
     * @param {{ locale?: string }} [options]
     */
    constructor(adapter, options = {}) {
        this.adapter = adapter
        this.ext = adapter.ext
        this.locale = options.locale || 'en'
        this.sheets = []
        /** Definierte Namen: GROSSER NAME → { sheet, row1, col1, row2, col2 } oder { complex: true } */
        this.names = new Map()
        this.date1904 = false
        this.loadWarnings = []
        this.undoStack = []
        this.redoStack = []
        this.modified = false
        /** Eine Neuberechnung konnte nicht verlässlich erfolgen (Excel soll beim Öffnen neu rechnen) */
        this.unreliable = false
        this._analysis = new Map()
        this._index = null
        this._supported = new Map()
        this._staleReasons = new Map()
        this._parser = null
        this._circular = new Set()
        adapter.load(this)
        this._staticUnsupported = this._scanUnsupported()
    }

    // ─── Aufbau (für die Formatmodule) ───

    addSheet(name) {
        const sheet = new Sheet(this, this.sheets.length, name)
        this.sheets.push(sheet)
        return sheet
    }

    warn(code, count, detail) {
        const existing = this.loadWarnings.find((w) => w.code === code)
        if (existing) {
            if (count != null) existing.count = (existing.count || 0) + count
            if (detail && !String(existing.detail || '').includes(detail)) existing.detail = existing.detail ? existing.detail + ', ' + detail : detail
            return
        }
        const w = { code }
        if (count != null) w.count = count
        if (detail) w.detail = detail
        this.loadWarnings.push(w)
    }

    sheetByName(name) {
        const lower = String(name).toLowerCase()
        return this.sheets.find((s) => s.name.toLowerCase() === lower) || null
    }

    // ─── Lesen ───

    getCell(sheet, row, col) {
        const s = typeof sheet === 'number' ? this.sheets[sheet] : sheet
        return s?.get(row, col) || null
    }

    /** Eingabetext der Zelle, wie ihn die Formelleiste zeigt ("=SUM(A1:A3)", Zahl mit Sprachformat) */
    inputText(sheet, row, col) {
        const cell = this.getCell(sheet, row, col)
        if (!cell) return ''
        if (cell.f) return '=' + cell.f
        if (cell.v === null) return ''
        if (typeof cell.v === 'number') {
            if (isDateFormat(cell.fmt)) {
                const plain = (cell.fmt || '').replace(/"[^"]*"/g, '')
                const timeOnly = !/[dy]/i.test(plain)
                const code = timeOnly ? 'hh:mm:ss' : shortDateFormat(this.locale) + (Number.isInteger(cell.v) ? '' : ' hh:mm:ss')
                return formatValue(cell.v, code, { date1904: this.date1904, locale: this.locale })
            }
            if (cell.fmt?.includes('%')) return cell.text
            const s = String(cell.v)
            return this.locale.startsWith('de') ? s.replace('.', ',') : s
        }
        if (typeof cell.v === 'boolean') return formatValue(cell.v, null, { locale: this.locale })
        if (isError(cell.v)) return cell.v.error
        // Text, der wie eine Zahl, Formel oder Wahrheitswert aussieht, braucht ein Hochkomma
        const t = cell.v
        if (/^['=]/.test(t) || parseInput(t, { locale: this.locale }).kind !== 'text') return "'" + t
        return t
    }

    /** Alle Warnungen: die beim Laden gefundenen plus die, die sich durch Änderungen ergeben */
    getWarnings() {
        const out = this.loadWarnings.map((w) => ({ ...w }))
        const un = this._staticUnsupported
        if (un.count) out.push({ code: 'formula_unsupported', count: un.count, detail: [...un.names].sort().join(', ') })
        const stale = [...this._staleReasons.values()]
        if (stale.length) out.push({ code: 'formula_stale', count: stale.length })
        if (this._circular.size) out.push({ code: 'circular_reference', count: this._circular.size })
        return out
    }

    get canUndo() { return this.undoStack.length > 0 }
    get canRedo() { return this.redoStack.length > 0 }

    // ─── Formelanalyse ───

    _analyze(formula) {
        let a = this._analysis.get(formula)
        if (a) return a
        const tokens = tokenize(formula)
        const unsupportedFns = new Set()
        let blocked = this._rangeContextProblem(tokens) ? 'range' : null
        for (let i = 0; i < tokens.length; i++) {
            const t = tokens[i]
            if (t.type === 'name' && tokens[i + 1]?.text === ':' && tokens[i + 2]?.type === 'ref' && tokens[i + 2].ref.sheet) blocked = blocked || '3D'
            if (t.type === 'unsupported') blocked = blocked || 'reference'
            else if (t.type === 'err') blocked = blocked || 'error value'
            else if (t.type === 'func') {
                const name = cleanFunctionName(t.text)
                if (!this._functionSupported(name)) unsupportedFns.add(name)
                else if (this.date1904 && DATE_FUNCTIONS.has(name)) unsupportedFns.add(name + ' (1904)')
            } else if (t.type === 'name') {
                const n = this.names.get(t.text.toUpperCase())
                if (n?.complex) blocked = blocked || 'name'
            }
        }
        const fnNames = tokens.filter((t) => t.type === 'func').map((t) => cleanFunctionName(t.text))
        const blankSensitive = fnNames.some((n) => BLANK_SENSITIVE.has(n)) || tokens.some((t) => t.type === 'op' && (t.text === '=' || t.text === '<>'))
        const errorTolerant = fnNames.some((n) => ERROR_TOLERANT.has(n))
        const refError = tokens.some((t) => t.type === 'err' && t.text === '#REF!')
            && tokens.every((t) => ['ws', 'ref', 'num', 'str', 'op', 'err'].includes(t.type) || (t.type === 'func' && REF_SAFE_FUNCTIONS.has(cleanFunctionName(t.text))))
            && !tokens.some((t) => t.type === 'err' && t.text !== '#REF!')
        a = { tokens, unsupportedFns, blocked, blankSensitive, errorTolerant, refError }
        this._analysis.set(formula, a)
        return a
    }

    /** Steht irgendwo ein Bereich außerhalb einer bereichsfähigen Funktion? */
    _rangeContextProblem(tokens) {
        const sig = tokens.filter((t) => t.type !== 'ws')
        const stack = []
        let pending = null
        for (let i = 0; i < sig.length; i++) {
            const t = sig[i]
            if (t.type === 'func') { pending = cleanFunctionName(t.text); continue }
            if (t.type === 'op' && t.text === '(') { stack.push(pending); pending = null; continue }
            if (t.type === 'op' && t.text === ')') { stack.pop(); continue }
            pending = null
            let multi = t.type === 'ref' && (t.ref.to || t.ref.from.row == null || t.ref.from.col == null)
            if (t.type === 'name') {
                const n = this.names.get(t.text.toUpperCase())
                multi = !!n && !n.complex && (n.row1 !== n.row2 || n.col1 !== n.col2)
            }
            if (!multi) continue
            if (stack.includes('SUMPRODUCT')) continue
            const top = stack[stack.length - 1]
            const prev = sig[i - 1]
            const next = sig[i + 1]
            const isolated = prev && prev.type === 'op' && (prev.text === '(' || prev.text === ',') && next && next.type === 'op' && (next.text === ')' || next.text === ',')
            if (!(top && RANGE_FUNCTIONS.has(top) && isolated)) return true
        }
        return false
    }

    _functionSupported(name) {
        let ok = this._supported.get(name)
        if (ok !== undefined) return ok
        if (NEVER_EVALUATE.has(name)) ok = false
        else if (extraFunctions[name]) ok = true
        else {
            const parser = this._getParser()
            try {
                parser.parse(name + '(1)', { row: 1, col: 1, sheet: '' })
                ok = true
            } catch (err) {
                ok = !/not implemented/i.test(err?.message || '')
            }
        }
        this._supported.set(name, ok)
        return ok
    }

    _scanUnsupported() {
        const names = new Set()
        let count = 0
        for (const sheet of this.sheets) {
            for (const cell of sheet.cells.values()) {
                if (!cell.f) continue
                const a = this._analyze(cell.f)
                if (a.unsupportedFns.size || a.blocked) {
                    count++
                    for (const n of a.unsupportedFns) names.add(n)
                    if (a.blocked) names.add('(' + a.blocked + ')')
                }
            }
        }
        return { count, names }
    }

    // ─── Auswertung ───

    _getParser() {
        if (this._parser) return this._parser
        this._parser = new FormulaParser({
            functions: extraFunctions,
            onCell: (ref) => this._parserCell(ref),
            onRange: (ref) => this._parserRange(ref),
            onVariable: (name) => this._parserName(name),
        })
        return this._parser
    }

    _toParserValue(cell) {
        if (cell?.stale) this._sawStale = true
        if (!cell || cell.v === null) return null
        if (isError(cell.v)) { this._sawError = true; return errorFor(cell.v.error) }
        return cell.v
    }

    _parserCell({ sheet, row, col }) {
        const s = this.sheetByName(sheet) || this.sheets[0]
        const cell = s?.get(row - 1, col - 1)
        if (!cell || cell.v === null) this._sawBlank = true
        return this._toParserValue(cell)
    }

    _parserRange(ref) {
        const s = this.sheetByName(ref.sheet) || this.sheets[0]
        if (!s) return [[null]]
        const r1 = ref.from.row - 1
        const c1 = ref.from.col - 1
        // ganze Spalten/Zeilen nur bis zum benutzten Bereich auslesen
        const r2 = Math.min(ref.to.row - 1, Math.max(s.maxRow, r1))
        const c2 = Math.min(ref.to.col - 1, Math.max(s.maxCol, c1))
        const out = []
        for (let r = r1; r <= r2; r++) {
            const line = []
            for (let c = c1; c <= c2; c++) line.push(this._toParserValue(s.get(r, c)))
            out.push(line)
        }
        return out
    }

    _parserName(name) {
        const n = this.names.get(String(name).toUpperCase())
        if (!n || n.complex) return null
        const sheet = this.sheets[n.sheet]?.name
        if (n.row1 === n.row2 && n.col1 === n.col2) return { sheet, row: n.row1 + 1, col: n.col1 + 1 }
        return { sheet, from: { row: n.row1 + 1, col: n.col1 + 1 }, to: { row: n.row2 + 1, col: n.col2 + 1 } }
    }

    /**
     * Formel auswerten.
     *
     * @returns {{ ok: boolean, value?: *, reason?: string }}
     *   ok=false: nicht verlässlich berechenbar (reason = Funktionsnamen o.ä.)
     */
    evaluate(sheet, row, col, formula) {
        const a = this._analyze(formula)
        // Bezug auf gelöschte Zellen: Ergebnis steht fest, wenn nur Rechenzeichen und einfache Funktionen im Spiel sind
        if (a.refError) return { ok: true, value: cellError('#REF!') }
        if (a.blocked) return { ok: false, reason: '(' + a.blocked + ')' }
        if (a.unsupportedFns.size) return { ok: false, reason: [...a.unsupportedFns].join(', ') }
        this._sawStale = false
        this._sawError = false
        this._sawBlank = false
        let result
        try {
            result = this._getParser().parse(joinTokens(a.tokens.map((t) => (t.type === 'func' ? { ...t, text: t.text.replace(/^(?:_xlfn\.|_xlws\.)+/i, '') } : t))), { row: row + 1, col: col + 1, sheet: sheet.name })
        } catch (err) {
            if (err instanceof UnsupportedFunction) return { ok: false, reason: err.functionName }
            if (err instanceof FormulaError && err._error !== '#ERROR!') result = err
            else return { ok: false, reason: /not implemented/i.test(err?.message || '') ? (err.message.match(/Function (\S+)/)?.[1] || '?') : '(syntax)', syntax: !/not implemented/i.test(err?.message || '') }
        }
        if (this._sawStale) return { ok: false, reason: '(stale)', viaStale: true }
        const value = this._normalize(result)
        // Die Bibliothek behandelt leere Zellen in Text- und Vergleichsfunktionen nicht wie Excel,
        // und reicht Fehlerwerte nicht überall weiter: in diesen Fällen lieber nicht rechnen
        if (this._sawBlank && a.blankSensitive) return { ok: false, reason: '(blank)' }
        if (this._sawError && !isError(value) && !a.errorTolerant) return { ok: false, reason: '(error)' }
        return { ok: true, value }
    }

    _normalize(result) {
        let v = result
        while (Array.isArray(v)) v = v[0]
        if (v instanceof FormulaError) return cellError(v._error)
        if (v === null || v === undefined) return 0
        if (typeof v === 'number') return Number.isFinite(v) ? v : cellError('#NUM!')
        if (typeof v === 'boolean' || typeof v === 'string') return v
        return cellError('#VALUE!')
    }

    /** Zeigt die Eingabe eine gültige Formel? (Syntaxprüfung ohne Wirkung) */
    validateFormula(formula) {
        const a = this._analyze(formula)
        if (a.unsupportedFns.size || a.blocked) return true
        let depth = 0
        for (const t of a.tokens) {
            if (t.type === 'op' && t.text === '(') depth++
            if (t.type === 'op' && t.text === ')') depth--
            if (depth < 0) return false
        }
        if (depth !== 0) return false
        const probe = new FormulaParser({
            functions: extraFunctions,
            onCell: () => 0,
            onRange: () => [[0]],
            onVariable: () => ({ sheet: '', row: 1, col: 1 }),
        })
        try {
            probe.parse(formula, { row: 1, col: 1, sheet: this.sheets[0]?.name || '' })
        } catch (err) {
            if (err instanceof FormulaError && err._error !== '#ERROR!') return true
            return /not implemented/i.test(err?.message || '')
        }
        return true
    }

    // ─── Abhängigkeiten ───

    _gkey(sheetIndex, key) {
        return sheetIndex * SHEET_STRIDE + key
    }

    _ensureIndex() {
        if (this._index) return this._index
        const single = new Map()
        const multi = []
        const resolve = (name) => {
            const n = this.names.get(name.toUpperCase())
            if (!n || n.complex) return null
            return { sheet: this.sheets[n.sheet]?.name, row1: n.row1, col1: n.col1, row2: n.row2, col2: n.col2 }
        }
        for (const sheet of this.sheets) {
            for (const [key, cell] of sheet.cells) {
                if (!cell.f) continue
                const formulaKey = this._gkey(sheet.index, key)
                const a = this._analyze(cell.f)
                for (const range of formulaRanges(a.tokens, sheet.name, resolve)) {
                    const target = this.sheetByName(range.sheet)
                    if (!target) continue
                    if (range.row1 === range.row2 && range.col1 === range.col2) {
                        const k = this._gkey(target.index, range.row1 * MAX_COL + range.col1)
                        let set = single.get(k)
                        if (!set) single.set(k, (set = new Set()))
                        set.add(formulaKey)
                    } else {
                        multi.push({ si: target.index, ...range, formulaKey })
                    }
                }
            }
        }
        this._index = { single, multi }
        return this._index
    }

    _dependentsOf(sheetIndex, row, col) {
        const { single, multi } = this._ensureIndex()
        const out = new Set(single.get(this._gkey(sheetIndex, row * MAX_COL + col)) || [])
        for (const m of multi) {
            if (m.si === sheetIndex && row >= m.row1 && row <= m.row2 && col >= m.col1 && col <= m.col2) out.add(m.formulaKey)
        }
        return out
    }

    _fromGkey(g) {
        const si = Math.floor(g / SHEET_STRIDE)
        const key = g - si * SHEET_STRIDE
        return { si, row: Math.floor(key / MAX_COL), col: key % MAX_COL, key }
    }

    /**
     * Abhängige Formeln der geänderten Zellen neu berechnen.
     *
     * @param {Set<number>} roots Schlüssel (gkey) der geänderten Zellen
     * @param {Map<number, object>} before Vorzustände (wird um die berechneten Zellen ergänzt)
     * @returns {Set<number>} gkeys aller Zellen, deren Zustand sich ändern kann
     */
    _recalculate(roots, before) {
        const edges = new Map()
        const nodes = new Set()
        const queue = [...roots]
        const seen = new Set(roots)
        for (const g of roots) {
            const p = this._fromGkey(g)
            const cell = this.sheets[p.si].cells.get(p.key)
            if (cell?.f) nodes.add(g)
        }
        while (queue.length) {
            const g = queue.pop()
            const p = this._fromGkey(g)
            const deps = [...this._dependentsOf(p.si, p.row, p.col)]
            edges.set(g, deps)
            for (const d of deps) {
                nodes.add(d)
                if (!seen.has(d)) { seen.add(d); queue.push(d) }
            }
        }
        // Reihenfolge: Vorgänger vor Nachfolgern (iterative Tiefensuche)
        const order = []
        const state = new Map()
        const cyclic = new Set()
        for (const start of nodes) {
            if (state.has(start)) continue
            const stack = [[start, 0]]
            state.set(start, 1)
            while (stack.length) {
                const top = stack[stack.length - 1]
                const next = edges.get(top[0]) || []
                if (top[1] < next.length) {
                    const d = next[top[1]++]
                    if (!nodes.has(d)) continue
                    if (!state.has(d)) { state.set(d, 1); stack.push([d, 0]) } else if (state.get(d) === 1) { cyclic.add(d); cyclic.add(top[0]) }
                } else {
                    state.set(top[0], 2)
                    order.push(top[0])
                    stack.pop()
                }
            }
        }
        order.reverse()
        for (const g of order) {
            const p = this._fromGkey(g)
            const sheet = this.sheets[p.si]
            const cell = sheet.cells.get(p.key)
            if (!cell?.f) continue
            if (!before.has(g)) before.set(g, snapshot(cell))
            if (cyclic.has(g)) {
                this._circular.add(g)
                cell.v = 0
                cell.stale = false
                cell.text = this._display(cell)
                continue
            }
            this._circular.delete(g)
            this._applyEvaluation(sheet, p.row, p.col, cell)
        }
        return nodes
    }

    _applyEvaluation(sheet, row, col, cell) {
        const g = this._gkey(sheet.index, row * MAX_COL + col)
        const result = this.evaluate(sheet, row, col, cell.f)
        if (result.ok) {
            cell.v = result.value
            cell.stale = false
            this._staleReasons.delete(g)
        } else {
            // alten Wert stehen lassen, Zelle kennzeichnen
            cell.stale = true
            this._staleReasons.set(g, result.reason)
            this.unreliable = true
        }
        cell.text = this._display(cell)
    }

    _display(cell) {
        return formatValue(cell.v, cell.fmt, { date1904: this.date1904, locale: this.locale })
    }

    // ─── Eingabe ───

    /**
     * Eine Zelle setzen.
     *
     * @param {number|string} sheet Blattnummer oder -name
     * @param {string} input Eingabe wie getippt ("12,5", "=SUM(A1:A3)", "Text", "24.12.2026", leer = löschen)
     * @returns {{ sheet: number, changes: object[] }} Änderungsliste (auch für Rückgängig vorgemerkt)
     */
    setCell(sheet, row, col, input) {
        return this.setCells(sheet, [{ row, col, input }])
    }

    /**
     * Mehrere Zellen auf einmal setzen (Einfügen, Entf auf Bereich): ein Rückgängig-Schritt.
     *
     * @param {{ row: number, col: number, input: string }[]} entries
     */
    setCells(sheet, entries) {
        const s = typeof sheet === 'number' ? this.sheets[sheet] : (this.sheetByName(sheet) || this.sheets[sheet])
        if (!s) throw new OfficeError('sheet_missing', 'Blatt nicht gefunden')
        if (s.readOnly) throw new OfficeError('sheet_protected', 'Das Blatt ist geschützt')
        const parsed = []
        for (const e of entries) {
            if (e.row < 0 || e.col < 0 || e.row >= MAX_ROW || e.col >= MAX_COL) throw new OfficeError('out_of_range', 'Zelle außerhalb des Blatts')
            const existing = s.get(e.row, e.col)
            const merge = s.mergeAt(e.row, e.col)
            if (existing?.ro || (merge && (merge.row !== e.row || merge.col !== e.col))) throw new OfficeError('cell_readonly', 'Die Zelle ist schreibgeschützt')
            const p = parseInput(e.input, { locale: this.locale, date1904: this.date1904 })
            if (p.kind === 'formula' && !this.validateFormula(p.formula)) throw new OfficeError('formula_invalid', 'Die Formel ist ungültig: ' + e.input)
            parsed.push({ ...e, parsed: p })
        }
        const before = new Map()
        const roots = new Set()
        for (const e of parsed) {
            const key = Sheet.key(e.row, e.col)
            const g = this._gkey(s.index, key)
            if (!before.has(g)) before.set(g, snapshot(s.cells.get(key)))
            this._assign(s, e.row, e.col, e.parsed)
            roots.add(g)
        }
        this._index = null
        const nodes = this._recalculate(roots, before)
        return this._commit(s, before, [...roots, ...nodes])
    }

    _assign(sheet, row, col, p) {
        const key = Sheet.key(row, col)
        let cell = sheet.cells.get(key)
        const g = this._gkey(sheet.index, key)
        this._staleReasons.delete(g)
        this._circular.delete(g)
        if (p.kind === 'empty') {
            if (!cell) return
            cell.v = null; cell.f = null; cell.stale = false; cell.text = ''
            if (!cell._x) sheet.cells.delete(key)
            return
        }
        if (!cell) {
            cell = emptyCell()
            // Format, das die Datei für diese Stelle vorsieht (leere formatierte Zelle, Zeilen-/Spaltenformat)
            const base = this.adapter.cellBase ? this.adapter.cellBase(this, sheet, row, col) : null
            if (base) {
                cell.fmt = base.fmt ?? cell.fmt
                cell.style = base.style ?? cell.style
                if (base.x) cell._x = base.x
            }
            sheet.put(row, col, cell)
        }
        cell.stale = false
        if (p.kind === 'formula') {
            cell.f = p.formula
            cell.v = null
            this._applyEvaluation(sheet, row, col, cell)
            if (cell.stale) cell.v = cell.v ?? null
            cell.text = this._display(cell)
            return
        }
        cell.f = null
        cell.v = p.value
        if (p.hint) {
            const wanted = formatForHint(p.hint, this.locale)
            const hasFmt = cell.fmt && cell.fmt !== 'General'
            if (wanted && (!hasFmt || (p.kind === 'date' && !isDateFormat(cell.fmt)))) cell.fmt = wanted
        }
        cell.text = this._display(cell)
    }

    _commit(sheet, before, gkeys) {
        const changes = []
        const done = new Set()
        for (const g of gkeys) {
            if (done.has(g)) continue
            done.add(g)
            const p = this._fromGkey(g)
            const s = this.sheets[p.si]
            const now = s.cells.get(p.key) || null
            const was = before.get(g)
            changes.push({ sheet: p.si, row: p.row, col: p.col, key: p.key, before: was === undefined ? null : was, after: snapshot(now) })
        }
        const real = changes.filter((c) => !sameState(c.before, c.after))
        for (const c of real) this.sheets[c.sheet].touched.add(c.key)
        if (real.length) {
            this.undoStack.push(real)
            this.redoStack = []
            this.modified = true
        }
        return { sheet: sheet.index, changes: real }
    }

    /** Eine Änderungsgruppe rückgängig machen / wiederholen (ohne Neuberechnung: die Liste enthält alle Wirkungen) */
    _applyGroup(changes, direction) {
        for (const c of changes) {
            const s = this.sheets[c.sheet]
            const state = direction === 'undo' ? c.before : c.after
            if (state) {
                s.cells.set(c.key, { ...state })
                if (c.row > s.maxRow) s.maxRow = c.row
                if (c.col > s.maxCol) s.maxCol = c.col
            } else {
                s.cells.delete(c.key)
            }
            const g = this._gkey(c.sheet, c.key)
            if (state?.stale) this._staleReasons.set(g, this._staleReasons.get(g) || '(stale)')
            else this._staleReasons.delete(g)
            s.touched.add(c.key)
        }
        this._index = null
        this.modified = true
    }

    undo() {
        const group = this.undoStack.pop()
        if (!group) return null
        if (!Array.isArray(group)) return this._swapStructure(group, this.redoStack)
        this._applyGroup(group, 'undo')
        this.redoStack.push(group)
        return group
    }

    redo() {
        const group = this.redoStack.pop()
        if (!group) return null
        if (!Array.isArray(group)) return this._swapStructure(group, this.undoStack)
        this._applyGroup(group, 'redo')
        this.undoStack.push(group)
        return group
    }

    // ─── Zeilen und Spalten einfügen / löschen ───

    /**
     * Warum Zeilen/Spalten dieses Blatts nicht eingefügt oder gelöscht werden können (oder null).
     *
     * @returns {{ code: string, detail?: string } | null}
     *   Codes: sheet_protected, structure_chartsheet, structure_pivot, structure_table, structure_array,
     *   structure_drawing, structure_chart, structure_comments, structure_page_breaks, structure_extension,
     *   structure_validation, structure_conditional, structure_formula, structure_other
     */
    structureProblem(sheet) {
        const s = typeof sheet === 'number' ? this.sheets[sheet] : sheet
        if (!s) return { code: 'sheet_missing' }
        if (s.chartSheet) return { code: 'structure_chartsheet' }
        if (s.readOnly) return { code: 'sheet_protected' }
        return this.adapter.structureProblem ? this.adapter.structureProblem(this, s) : { code: 'structure_other' }
    }

    /** Vor Zeile "at" (0-basiert) "count" leere Zeilen einfügen: ein Rückgängig-Schritt */
    insertRows(sheet, at, count = 1) { return this._structure(sheet, { axis: 'row', mode: 'insert', at, count }) }

    /** Die Zeilen at … at+count-1 löschen */
    deleteRows(sheet, at, count = 1) { return this._structure(sheet, { axis: 'row', mode: 'delete', at, count }) }

    /** Vor Spalte "at" (0-basiert) "count" leere Spalten einfügen */
    insertCols(sheet, at, count = 1) { return this._structure(sheet, { axis: 'col', mode: 'insert', at, count }) }

    /** Die Spalten at … at+count-1 löschen */
    deleteCols(sheet, at, count = 1) { return this._structure(sheet, { axis: 'col', mode: 'delete', at, count }) }

    _structure(sheet, op) {
        const s = typeof sheet === 'number' ? this.sheets[sheet] : this.sheetByName(sheet)
        if (!s) throw new OfficeError('sheet_missing', 'Blatt nicht gefunden')
        const max = op.axis === 'row' ? MAX_ROW : MAX_COL
        if (!Number.isInteger(op.at) || !Number.isInteger(op.count) || op.at < 0 || op.count < 1 || op.at >= max) throw new OfficeError('out_of_range', 'Zeile oder Spalte außerhalb des Blatts')
        const used = op.axis === 'row' ? s.maxRow : s.maxCol
        if (op.mode === 'insert' && (op.at + op.count >= max || used + op.count >= max)) throw new OfficeError('out_of_range', 'Zeile oder Spalte außerhalb des Blatts')
        if (op.mode === 'delete' && op.at + op.count > max) op = { ...op, count: max - op.at }
        const problem = this.structureProblem(s)
        if (problem) throw new OfficeError(problem.code, 'Zeilen und Spalten lassen sich hier nicht ändern: ' + problem.code + (problem.detail ? ' (' + problem.detail + ')' : ''))
        // offene Zelländerungen zuerst in die Datei schreiben, damit sie beim Rückgängig dort stehen
        this._flushPending()
        const modelSnap = this._captureModel()
        const plan = this._planStructure(s, op)
        const roots = plan.roots
        const token = this.adapter.restructure(this, { ...op, sheet: s.index }, plan.view)
        this._commitStructure(s, op, plan)
        this._index = null
        const before = new Map()
        const nodes = this._recalculate(roots, before)
        void nodes
        for (const [g, was] of before) {
            const p = this._fromGkey(g)
            const now = this.sheets[p.si].cells.get(p.key) || null
            if (!sameState(was, snapshot(now))) this.sheets[p.si].touched.add(p.key)
        }
        this._staticUnsupported = this._scanUnsupported()
        this.undoStack.push({ structure: op, sheet: s.index, model: modelSnap, parts: token })
        this.redoStack = []
        this.modified = true
        return { sheet: s.index, structure: op, changes: [] }
    }

    _flushPending() {
        const touched = this.sheets.filter((x) => x.touched.size)
        if (!touched.length) return
        this.adapter.flush(this, touched)
        for (const x of touched) x.touched.clear()
    }

    /** Neuer Stand des Blatts und der Formeln aller Blätter, ohne etwas zu verändern */
    _planStructure(s, op) {
        const { axis, mode, at, count } = op
        const max = axis === 'row' ? MAX_ROW : MAX_COL
        const mapIdx = (i) => {
            if (mode === 'insert') return i >= at ? i + count : i
            if (i >= at && i < at + count) return null
            return i >= at + count ? i - count : i
        }
        const newKey = (row, col) => {
            const idx = axis === 'row' ? row : col
            const ni = mapIdx(idx)
            if (ni == null || ni >= max) return null
            return axis === 'row' ? ni * MAX_COL + col : row * MAX_COL + ni
        }
        const memo = new Map()
        const adjust = (formula, sheetName) => {
            const own = sheetName.toLowerCase() === s.name.toLowerCase()
            const k = (own ? '1|' : '0|') + formula
            let r = memo.get(k)
            if (!r) {
                try {
                    r = adjustFormula(formula, { own: sheetName, target: s.name, op })
                } catch (err) {
                    throw new OfficeError('structure_formula', 'Eine Formel enthält einen Bezug über mehrere Blätter, der sich nicht sicher anpassen lässt')
                }
                memo.set(k, r)
            }
            return r
        }
        const clone = (cell, f) => ({ ...cell, f, _x: cell._x ? { ...cell._x } : null })
        const roots = new Set()
        const changes = []
        const others = new Map()
        const newCells = new Map()
        const deleted = []
        for (const sheet of this.sheets) {
            for (const [key, cell] of sheet.cells) {
                let next = cell
                let changed = false
                if (cell.f) {
                    const r = adjust(cell.f, sheet.name)
                    if (r.changed) { next = clone(cell, r.text); changed = true }
                }
                // Neu rechnen müssen nur Formeln, deren Wert sich durch die Änderung ändern kann:
                // Bezug auf Gelöschtes (#REF!) und Funktionen, die Positionen lesen (ROW, COLUMN …)
                const needsCalc = !!cell.f && ((changed && next.f.includes('#REF!')) || POSITIONAL.test(cell.f))
                if (sheet === s) {
                    const row = Math.floor(key / MAX_COL)
                    const col = key % MAX_COL
                    const nk = newKey(row, col)
                    if (nk == null) { deleted.push(key); continue }
                    newCells.set(nk, next)
                    if (changed) changes.push({ si: s.index, key: nk, cell: next })
                    if (needsCalc) roots.add(this._gkey(s.index, nk))
                } else {
                    if (changed) {
                        changes.push({ si: sheet.index, key, cell: next })
                        let m = others.get(sheet.index)
                        if (!m) others.set(sheet.index, (m = new Map()))
                        m.set(key, next)
                    }
                    if (needsCalc) roots.add(this._gkey(sheet.index, key))
                }
            }
        }
        const idxRange = (lo, span) => mapSpan(lo, lo + span - 1)
        const mapSpan = (lo, hi) => transformSpan(lo, hi, op, max)
        const merges = []
        for (const m of s.merges) {
            const lo = axis === 'row' ? m.row : m.col
            const n = axis === 'row' ? m.rowSpan : m.colSpan
            const span = idxRange(lo, n)
            if (!span) continue
            const moved = { ...m }
            if (axis === 'row') { moved.row = span[0]; moved.rowSpan = span[1] - span[0] + 1 } else { moved.col = span[0]; moved.colSpan = span[1] - span[0] + 1 }
            if (moved.rowSpan * moved.colSpan > 1) merges.push(moved)
        }
        const shiftMap = (map) => {
            const out = new Map()
            for (const [i, v] of map) {
                const ni = mapIdx(i)
                if (ni != null && ni < max) out.set(ni, v)
            }
            return out
        }
        const names = new Map()
        for (const [name, n] of this.names) {
            if (n.complex || n.sheet !== s.index) continue
            const [lo, hi] = axis === 'row' ? [n.row1, n.row2] : [n.col1, n.col2]
            const span = mapSpan(lo, hi)
            names.set(name, span ? (axis === 'row' ? { ...n, row1: span[0], row2: span[1] } : { ...n, col1: span[0], col2: span[1] }) : { complex: true })
        }
        // nach dem Löschen müssen die Formeln neu rechnen, die eine gelöschte Zelle lasen
        if (mode === 'delete') {
            for (const key of deleted) {
                for (const dep of this._dependentsOf(s.index, Math.floor(key / MAX_COL), key % MAX_COL)) {
                    const p = this._fromGkey(dep)
                    if (p.si === s.index) {
                        const nk = newKey(p.row, p.col)
                        if (nk != null) roots.add(this._gkey(s.index, nk))
                    } else {
                        roots.add(dep)
                    }
                }
            }
        }
        const changedSheets = new Set(changes.map((c) => c.si))
        changedSheets.add(s.index)
        const view = {
            sheetIndex: s.index,
            changedSheets,
            changes,
            newKey,
            mapIdx,
            deletedKeys: deleted,
            merges: s.merges,
            cell: (si, row, col) => {
                const key = row * MAX_COL + col
                if (si === s.index) return newCells.get(key) || null
                return others.get(si)?.get(key) || this.sheets[si].cells.get(key) || null
            },
        }
        return { roots, view, newCells, merges, colWidths: axis === 'col' ? shiftMap(s.colWidths) : s.colWidths, rowHeights: axis === 'row' ? shiftMap(s.rowHeights) : s.rowHeights, names, changes, newKey }
    }

    _commitStructure(s, op, plan) {
        s.cells = plan.newCells
        s.merges = plan.merges
        s.colWidths = plan.colWidths
        s.rowHeights = plan.rowHeights
        for (const c of plan.changes) {
            if (c.si !== s.index) this.sheets[c.si].cells.set(c.key, c.cell)
        }
        let maxRow = -1
        let maxCol = -1
        for (const key of s.cells.keys()) {
            const r = Math.floor(key / MAX_COL)
            const c = key % MAX_COL
            if (r > maxRow) maxRow = r
            if (c > maxCol) maxCol = c
        }
        s.maxRow = maxRow
        s.maxCol = maxCol
        for (const [name, n] of plan.names) this.names.set(name, n)
        // Merker für veraltete und kreisende Zellen laufen mit den Zellen mit
        const remap = (g) => {
            const p = this._fromGkey(g)
            if (p.si !== s.index) return g
            const nk = plan.newKey(p.row, p.col)
            return nk == null ? null : this._gkey(s.index, nk)
        }
        const stale = new Map()
        for (const [g, why] of this._staleReasons) { const n = remap(g); if (n != null) stale.set(n, why) }
        this._staleReasons = stale
        const circ = new Set()
        for (const g of this._circular) { const n = remap(g); if (n != null) circ.add(n) }
        this._circular = circ
    }

    _captureModel() {
        const cloneCell = (c) => ({ ...c, _x: c._x ? { ...c._x } : null })
        return {
            sheets: this.sheets.map((s) => ({
                cells: new Map([...s.cells].map(([k, c]) => [k, cloneCell(c)])),
                merges: s.merges.map((m) => ({ ...m })),
                colWidths: new Map(s.colWidths),
                rowHeights: new Map(s.rowHeights),
                maxRow: s.maxRow,
                maxCol: s.maxCol,
                touched: new Set(s.touched),
            })),
            names: new Map([...this.names].map(([k, v]) => [k, { ...v }])),
            stale: new Map(this._staleReasons),
            circular: new Set(this._circular),
            unreliable: this.unreliable,
        }
    }

    _restoreModel(snap) {
        this.sheets.forEach((s, i) => {
            const x = snap.sheets[i]
            s.cells = x.cells
            s.merges = x.merges
            s.colWidths = x.colWidths
            s.rowHeights = x.rowHeights
            s.maxRow = x.maxRow
            s.maxCol = x.maxCol
            s.touched = x.touched
        })
        this.names = snap.names
        this._staleReasons = snap.stale
        this._circular = snap.circular
        this.unreliable = snap.unreliable
        this._index = null
        this._staticUnsupported = this._scanUnsupported()
    }

    /** Rückgängig/Wiederholen einer Strukturänderung: Modell und Dateiteile tauschen mit dem gemerkten Stand */
    _swapStructure(entry, target) {
        const current = this._captureModel()
        this._restoreModel(entry.model)
        entry.parts = this.adapter.swapState(entry.parts)
        entry.model = current
        target.push(entry)
        this.modified = true
        return Object.assign([], { structure: entry.structure, sheet: entry.sheet })
    }

    /** Wert der Zelle ohne Formelneuberechnung: nur zum Vergleichen mit Excel (Tests, Prüfung) */
    computeCell(sheet, row, col) {
        const s = typeof sheet === 'number' ? this.sheets[sheet] : this.sheetByName(sheet)
        const cell = s?.get(row, col)
        if (!cell?.f) return { ok: false, reason: '(keine Formel)' }
        return this.evaluate(s, row, col, cell.f)
    }

    // ─── Speichern ───

    /** Datei im Originalformat; ohne Änderung Byte für Byte wie geladen */
    toBytes() {
        const touched = this.sheets.filter((s) => s.touched.size)
        if (touched.length || (this.unreliable && this.modified)) {
            this.adapter.flush(this, touched)
            for (const s of touched) s.touched.clear()
        }
        return this.adapter.save(this)
    }
}

function sameState(a, b) {
    if (!a || !b) return a === b
    return a.f === b.f && a.fmt === b.fmt && a.stale === b.stale && sameValue(a.v, b.v)
}

function sameValue(a, b) {
    if (isError(a) && isError(b)) return a.error === b.error
    return a === b
}

const ERROR_FACTORY = {
    '#DIV/0!': () => FormulaError.DIV0, '#N/A': () => FormulaError.NA, '#NAME?': () => FormulaError.NAME,
    '#NULL!': () => FormulaError.NULL, '#NUM!': () => FormulaError.NUM, '#REF!': () => FormulaError.REF,
    '#VALUE!': () => FormulaError.VALUE,
}

function errorFor(code) {
    return (ERROR_FACTORY[code] || ERROR_FACTORY['#VALUE!'])()
}
