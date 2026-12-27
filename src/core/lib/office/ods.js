// src/core/lib/office/ods.js
//
// ODS für den Tabelleneditor: Lesen in das gemeinsame Modell (sheet-document.js)
// und Zurückschreiben einzelner Zellen in content.xml. Alles Übrige (Formatvorlagen,
// Diagramme, Bilder, Einstellungen, andere Blätter) bleibt unverändert; nur geänderte
// Zellen werden neu geschrieben, Wiederholungsblöcke dafür sauber aufgeteilt.
//
// Läuft im Browser und unter Node. Zeilen/Spalten im Modell 0-basiert.

import { strToU8 } from 'fflate'
import { openPackage, OfficeError } from './package.js'
import { NS, kids, kid, descendants, serializeXml } from './xml.js'
import { odsFormulaToA1, a1ToOdsFormula, parseRangeName, MAX_COL, MAX_ROW, colIndex, colName, transformSpan, adjustFormula } from './sheet-formula.js'
import {
    cellError, serialFromIso, isoFromSerial, dayFractionFromDuration, durationFromDayFraction,
    shortDateFormat, isDateFormat,
} from './sheet-format.js'
import { emptyCell } from './sheet-document.js'

/** Währungszeichen → Kürzel, wie LibreOffice es an Währungszellen schreibt (office:currency) */
const CURRENCY_CODES = { '€': 'EUR', $: 'USD', '£': 'GBP', '¥': 'JPY', CHF: 'CHF', 'zł': 'PLN', 'Kč': 'CZK', kr: 'SEK' }

const EXPAND_LIMIT = 1000
const ERROR_TEXT = { 'Err:502': '#NUM!', 'Err:503': '#NUM!', 'Err:504': '#VALUE!', 'Err:508': '#VALUE!', 'Err:509': '#VALUE!', 'Err:511': '#VALUE!', 'Err:522': '#VALUE!', 'Err:523': '#NUM!' }
const KNOWN_ERRORS = new Set(['#NULL!', '#DIV/0!', '#VALUE!', '#REF!', '#NAME?', '#NUM!', '#N/A'])

export function createOdsAdapter(bytes) {
    return new OdsAdapter(bytes)
}

// ─── Maße ────────────────────────────────────────────────────────────

function lengthToPx(text) {
    const m = /^(-?[\d.]+)(cm|mm|in|pt|px)?$/.exec(text || '')
    if (!m) return 0
    const v = parseFloat(m[1])
    const f = { cm: 96 / 2.54, mm: 96 / 25.4, in: 96, pt: 96 / 72, px: 1 }[m[2] || 'px']
    return Math.round(v * f)
}

// ─── Zahlenformate ODF → Excel-Formatcode ────────────────────────────

function quoteLiteral(text) {
    if (!text) return ''
    if (/^[\s\-/:]+$/.test(text)) return text
    return '"' + text.replace(/"/g, '""') + '"'
}

function odfDataStyleToCode(el) {
    const kind = el.localName
    if (kind === 'boolean-style') return null
    let out = ''
    for (const c of kids(el)) {
        const n = c.localName
        const long = c.getAttributeNS(NS.number, 'style') === 'long'
        if (c.namespaceURI !== NS.number) continue
        if (n === 'text') {
            const t = c.textContent
            out += kind === 'percentage-style' && t.trim() === '%' ? '%' : quoteLiteral(t)
        } else if (n === 'number') {
            const dec = parseInt(c.getAttributeNS(NS.number, 'decimal-places') || '0', 10)
            const minInt = Math.max(1, parseInt(c.getAttributeNS(NS.number, 'min-integer-digits') || '1', 10))
            const grouping = c.getAttributeNS(NS.number, 'grouping') === 'true'
            let int = '0'.repeat(minInt)
            if (grouping) int = '#,##' + int.slice(0, 1) + int.slice(1)
            out += int + (dec > 0 ? '.' + '0'.repeat(dec) : '')
        } else if (n === 'scientific-number') {
            const dec = parseInt(c.getAttributeNS(NS.number, 'decimal-places') || '2', 10)
            out += '0' + (dec ? '.' + '0'.repeat(dec) : '') + 'E+00'
        } else if (n === 'fraction') {
            out += '# ?/?'
        } else if (n === 'currency-symbol') {
            out += quoteLiteral(c.textContent)
        } else if (n === 'day') out += long ? 'dd' : 'd'
        else if (n === 'month') out += c.getAttributeNS(NS.number, 'textual') === 'true' ? (long ? 'mmmm' : 'mmm') : (long ? 'mm' : 'm')
        else if (n === 'year') out += long ? 'yyyy' : 'yy'
        else if (n === 'day-of-week') out += long ? 'dddd' : 'ddd'
        else if (n === 'hours') out += long ? 'hh' : 'h'
        else if (n === 'minutes') out += long ? 'mm' : 'm'
        else if (n === 'seconds') {
            out += long ? 'ss' : 's'
            const dec = parseInt(c.getAttributeNS(NS.number, 'decimal-places') || '0', 10)
            if (dec > 0) out += '.' + '0'.repeat(dec)
        } else if (n === 'am-pm') out += 'AM/PM'
        else if (n === 'quarter') out += 'q'
        else if (n === 'week-of-year') out += 'w'
        else if (n === 'text-content') out += '@'
    }
    if (kind === 'text-style') return out.includes('@') ? out : '@'
    return out || null
}

/**
 * Formate mit mehreren Abschnitten („positiv;negativ;null;Text“): ODF legt jeden
 * Abschnitt als eigenes Format ab und verweist mit Bedingungen darauf
 * (style:map), das Format selbst trägt nur den letzten Abschnitt. Hier wird
 * daraus wieder ein Formatcode mit Abschnitten.
 *
 * @param {string|null} main  Code des Formats selbst (letzter Abschnitt)
 * @param {boolean} mainIsText  das Format selbst ist der Text-Abschnitt
 * @param {{ op: string, num: number, code: string|null }[]} maps  Bedingungen in Reihenfolge
 */
function composeSections(main, mainIsText, maps) {
    if (!maps.length) return main
    const codes = maps.map((m) => m.code || 'General')
    const sig = maps.map((m) => m.op + m.num).join(' ')
    const all = maps.length === 1 && (maps[0].op === '<=' || maps[0].op === '<') && maps[0].num > 1e300
    if (mainIsText) {
        const text = main && main !== '@' ? main : null
        if (sig === '>0 <0 =0') return codes.join(';') + ';' + (text || '@')
        if (maps.length === 2 && (sig === '>0 <0' || sig === '>=0 <0')) return codes[0] + ';' + codes[1] + ';' + codes[0] + ';' + (text || '@')
        if (maps.length === 1 && (all || sig === '>=0')) return text ? codes[0] + ';-' + codes[0] + ';' + codes[0] + ';' + text : codes[0]
        return codes[0]
    }
    if (sig === '>=0') return codes[0] + ';' + (main || 'General')
    if (sig === '>0 <0') return codes[0] + ';' + codes[1] + ';' + (main || 'General')
    if (sig === '>0 <0 =0') return codes.join(';')
    if (all) return codes[0]
    // Eigene Bedingungen („[>100]…“): Excel kennt höchstens zwei davon vor dem Rest
    if (maps.length <= 2) return maps.map((m, i) => '[' + m.op + m.num + ']' + codes[i]).join(';') + ';' + (main || 'General')
    return codes[0]
}

/** Bedingung eines style:map („value()>=0“) zerlegen */
function parseMapCondition(text) {
    const m = /^\s*value\(\)\s*(>=|<=|!=|<>|=|>|<)\s*(-?[\d.]+(?:[eE][+-]?\d+)?)\s*$/.exec(text || '')
    if (!m) return null
    return { op: m[1] === '!=' ? '<>' : m[1], num: parseFloat(m[2]) }
}

// ─── Excel-Formatcode → ODF-Datenformat (nur für neu angelegte Formate) ──

function codeToOdfElements(xdoc, code) {
    const elems = []
    const make = (name, attrs = {}, text) => {
        const e = xdoc.createElementNS(NS.number, 'number:' + name)
        for (const [k, v] of Object.entries(attrs)) e.setAttributeNS(NS.number, 'number:' + k, v)
        if (text != null) e.appendChild(xdoc.createTextNode(text))
        return e
    }
    const date = isDateFormat(code)
    let i = 0
    let literal = ''
    const flush = () => { if (literal) { elems.push(make('text', {}, literal)); literal = '' } }
    let numberDone = false
    while (i < code.length) {
        const rest = code.slice(i)
        let m
        if (rest[0] === '"') {
            const end = rest.indexOf('"', 1)
            const text = rest.slice(1, end < 0 ? undefined : end)
            if (!date && /^[€$£¥]$/.test(text)) { flush(); elems.push(make('currency-symbol', {}, text)) } else literal += text
            i += end < 0 ? rest.length : end + 1
            continue
        }
        if (rest[0] === '\\') { literal += rest[1] || ''; i += 2; continue }
        if (date && (m = /^(yyyy|yy)/i.exec(rest))) { flush(); elems.push(make('year', m[1].length === 4 ? { style: 'long' } : {})) } else if (date && (m = /^(mmmm|mmm|mm|m)/.exec(rest))) {
            flush()
            // m nach h/hh oder vor s ist die Minute
            const before = code.slice(0, i)
            const after = code.slice(i + m[1].length)
            const minute = /[hH]\s*[:\\"\s]*$/.test(before) || /^\s*[:"\\]*\s*[sS]/.test(after)
            if (minute) elems.push(make('minutes', m[1].length === 2 ? { style: 'long' } : {}))
            else elems.push(make('month', { ...(m[1].length === 2 ? { style: 'long' } : {}), ...(m[1].length >= 3 ? { textual: 'true', ...(m[1].length === 4 ? { style: 'long' } : {}) } : {}) }))
        } else if (date && (m = /^(dddd|ddd)/i.exec(rest))) { flush(); elems.push(make('day-of-week', m[1].length === 4 ? { style: 'long' } : {})) } else if (date && (m = /^(dd|d)/i.exec(rest))) { flush(); elems.push(make('day', m[1].length === 2 ? { style: 'long' } : {})) } else if (date && (m = /^(hh|h)/i.exec(rest))) { flush(); elems.push(make('hours', m[1].length === 2 ? { style: 'long' } : {})) } else if (date && (m = /^(ss|s)/i.exec(rest))) { flush(); elems.push(make('seconds', m[1].length === 2 ? { style: 'long' } : {})) } else if (date && (m = /^AM\/PM/i.exec(rest))) { flush(); elems.push(make('am-pm')) } else if (!date && (m = /^([#0?,]+)(\.([0#?]+))?/.exec(rest)) && !numberDone) {
            flush()
            const dec = m[3] ? m[3].length : 0
            elems.push(make('number', { 'decimal-places': String(dec), 'min-integer-digits': '1', ...(m[1].includes(',') ? { grouping: 'true' } : {}) }))
            numberDone = true
        } else if (!date && rest[0] === '%') {
            literal += '%'
            m = ['%']
        } else {
            literal += rest[0]
            m = [rest[0]]
        }
        i += m[0].length
    }
    flush()
    return elems
}

// ─── Adapter ─────────────────────────────────────────────────────────

class OdsAdapter {
    constructor(bytes) {
        this.ext = 'ods'
        this.pkg = openPackage(bytes)
        this.tables = []
        this.rewritten = new Map()
        this.styleCache = new Map()
        /** Selbst angelegte Zellvorlagen: Name → Vorlage, von der sie abgeleitet ist */
        this.derivedStyles = new Map()
        this.dataStyleCache = new Map()
    }

    load(doc) {
        const pkg = this.pkg
        this.doc = doc
        if (!pkg.has('content.xml')) throw new OfficeError('not_a_spreadsheet', 'Keine ODS-Datei (content.xml fehlt)')
        this.root = pkg.readXml('content.xml').documentElement
        const body = kid(this.root, NS.office, 'body')
        const spreadsheet = kid(body, NS.office, 'spreadsheet')
        if (!spreadsheet) throw new OfficeError('not_a_spreadsheet', 'Keine Tabelle (office:spreadsheet fehlt)')
        this.spreadsheet = spreadsheet
        this._loadStyles()
        const counts = { repeat: 0 }
        for (const t of kids(spreadsheet, NS.table, 'table')) {
            const sheet = doc.addSheet(t.getAttributeNS(NS.table, 'name'))
            this.tables.push(t)
            this._loadTable(doc, sheet, t, counts)
        }
        this._loadNames(doc, spreadsheet)
        this._detectWarnings(doc)
        if (counts.repeat) doc.warn('repeat_truncated', counts.repeat)
        doc.date1904 = false
        for (const sheet of doc.sheets) for (const cell of sheet.cells.values()) if (cell.text === '' && cell.v !== null) cell.text = doc._display(cell)
    }

    // ─── Stile ───

    _loadStyles() {
        const pkg = this.pkg
        this.dataStyles = new Map()
        this.cellStyles = new Map()
        this.colStyles = new Map()
        this.rowStyles = new Map()
        this.tableStyles = new Map()
        this.usedNames = new Set()
        /** Name eines Währungsformats → Währungskürzel (oder '' wenn unbekannt) */
        this.currencyStyles = new Map()
        const sources = [{ el: kid(this.root, NS.office, 'automatic-styles'), auto: true }]
        if (pkg.has('styles.xml')) {
            const sroot = pkg.readXml('styles.xml').documentElement
            sources.push({ el: kid(sroot, NS.office, 'styles') }, { el: kid(sroot, NS.office, 'automatic-styles') })
        }
        this.autoStyles = sources[0].el
        /** Formate mit Abschnitten: erst auflösen, wenn alle Teilformate gelesen sind */
        const sectioned = []
        for (const { el } of sources) {
            if (!el) continue
            for (const s of kids(el)) {
                const name = s.getAttributeNS(NS.style, 'name')
                if (!name) continue
                this.usedNames.add(name)
                if (s.namespaceURI === NS.number) {
                    this.dataStyles.set(name, odfDataStyleToCode(s))
                    const maps = kids(s).filter((c) => c.namespaceURI === NS.style && c.localName === 'map')
                    if (maps.length) sectioned.push({ name, text: s.localName === 'text-style', maps })
                    // Währungsformate: LibreOffice wendet sie nur an, wenn auch der Wert als Währung gespeichert ist
                    if (s.localName === 'currency-style') {
                        const symbol = (kid(s, NS.number, 'currency-symbol')?.textContent || '').trim()
                        this.currencyStyles.set(name, CURRENCY_CODES[symbol] || (/^[A-Z]{3}$/.test(symbol) ? symbol : ''))
                    }
                } else if (s.namespaceURI === NS.style && s.localName === 'style') {
                    const family = s.getAttributeNS(NS.style, 'family')
                    if (family === 'table-cell') this.cellStyles.set(name, s)
                    else if (family === 'table-column') this.colStyles.set(name, s)
                    else if (family === 'table-row') this.rowStyles.set(name, s)
                    else if (family === 'table') this.tableStyles.set(name, s)
                }
            }
        }
        for (const { name, text, maps } of sectioned) {
            const parts = []
            for (const map of maps) {
                const cond = parseMapCondition(map.getAttributeNS(NS.style, 'condition'))
                const target = map.getAttributeNS(NS.style, 'apply-style-name')
                if (!cond || !this.dataStyles.has(target)) { parts.length = 0; break }
                parts.push({ ...cond, code: this.dataStyles.get(target) })
            }
            if (parts.length) this.dataStyles.set(name, composeSections(this.dataStyles.get(name), text, parts))
        }
        this.cellStyleInfo = new Map()
    }

    /** Format und Darstellung einer Zellvorlage (mit Elternvorlagen) */
    _styleInfo(name) {
        if (!name) name = 'Default'
        let info = this.cellStyleInfo.get(name)
        if (info) return info
        info = { fmt: null, style: null }
        this.cellStyleInfo.set(name, info)
        const chain = []
        for (let n = name, guard = 0; n && guard < 12; guard++) {
            const el = this.cellStyles.get(n)
            if (!el) break
            chain.push(el)
            n = el.getAttributeNS(NS.style, 'parent-style-name')
        }
        const style = {}
        for (const el of chain.reverse()) {
            const data = el.getAttributeNS(NS.style, 'data-style-name')
            if (data && this.dataStyles.has(data)) {
                info.fmt = this.dataStyles.get(data)
                info.currency = this.currencyStyles.has(data) ? this.currencyStyles.get(data) : null
            }
            const tp = kid(el, NS.style, 'text-properties')
            if (tp) {
                const w = tp.getAttributeNS(NS.fo, 'font-weight')
                if (w) style.bold = w === 'bold' || +w >= 600 ? true : undefined
                const it = tp.getAttributeNS(NS.fo, 'font-style')
                if (it) style.italic = it === 'italic' ? true : undefined
                const col = tp.getAttributeNS(NS.fo, 'color')
                if (col && /^#[0-9a-fA-F]{6}$/.test(col)) style.color = col.toLowerCase() === '#000000' ? undefined : col
            }
            const cp = kid(el, NS.style, 'table-cell-properties')
            if (cp) {
                const bg = cp.getAttributeNS(NS.fo, 'background-color')
                if (bg) style.bg = /^#[0-9a-fA-F]{6}$/.test(bg) ? bg : undefined
                if (cp.getAttributeNS(NS.fo, 'wrap-option') === 'wrap') style.wrap = true
            }
            const pp = kid(el, NS.style, 'paragraph-properties')
            if (pp) {
                const a = pp.getAttributeNS(NS.fo, 'text-align')
                if (a === 'center' || a === 'end' || a === 'start' || a === 'left' || a === 'right') style.align = a === 'end' ? 'right' : a === 'start' ? 'left' : a
            }
        }
        for (const k of Object.keys(style)) if (style[k] === undefined) delete style[k]
        info.style = Object.keys(style).length ? style : null
        return info
    }

    // ─── Tabelle lesen ───

    _eachRow(parent, fn) {
        for (const c of kids(parent)) {
            if (c.namespaceURI !== NS.table) continue
            if (c.localName === 'table-row') fn(c)
            else if (['table-row-group', 'table-header-rows', 'table-rows'].includes(c.localName)) this._eachRow(c, fn)
        }
    }

    _eachColumn(parent, fn) {
        for (const c of kids(parent)) {
            if (c.namespaceURI !== NS.table) continue
            if (c.localName === 'table-column') fn(c)
            else if (['table-column-group', 'table-header-columns', 'table-columns'].includes(c.localName)) this._eachColumn(c, fn)
        }
    }

    _loadTable(doc, sheet, table, counts) {
        const ts = this.tableStyles.get(table.getAttributeNS(NS.table, 'style-name'))
        const tp = ts && kid(ts, NS.style, 'table-properties')
        if (tp && tp.getAttributeNS(NS.table, 'display') === 'false') sheet.hidden = true
        if (table.getAttributeNS(NS.table, 'protected') === 'true') {
            sheet.readOnly = true
            doc.warn('sheet_protected', 1, sheet.name)
        }
        let col = 0
        this._eachColumn(table, (c) => {
            const n = parseInt(c.getAttributeNS(NS.table, 'number-columns-repeated') || '1', 10)
            const cs = this.colStyles.get(c.getAttributeNS(NS.table, 'style-name'))
            const cp = cs && kid(cs, NS.style, 'table-column-properties')
            const w = cp ? lengthToPx(cp.getAttributeNS(NS.style, 'column-width')) : 0
            const hidden = c.getAttributeNS(NS.table, 'visibility') === 'collapse' || c.getAttributeNS(NS.table, 'visibility') === 'collapsed'
            if (n < 2000) {
                for (let k = 0; k < n; k++) if (hidden) sheet.colWidths.set(col + k, 0); else if (w) sheet.colWidths.set(col + k, w)
            } else if (!hidden && w && col === 0) {
                sheet.defaultColWidth = w
            }
            col += n
        })
        let row = 0
        const matrices = []
        const columnDefaults = this._columnDefaults(table)
        this._eachRow(table, (r) => {
            const repeat = parseInt(r.getAttributeNS(NS.table, 'number-rows-repeated') || '1', 10)
            const content = this._rowHasContent(r)
            const rs = this.rowStyles.get(r.getAttributeNS(NS.table, 'style-name'))
            const rp = rs && kid(rs, NS.style, 'table-row-properties')
            const h = rp ? lengthToPx(rp.getAttributeNS(NS.style, 'row-height')) : 0
            const hidden = r.getAttributeNS(NS.table, 'visibility') === 'collapse' || r.getAttributeNS(NS.table, 'visibility') === 'collapsed'
            const copies = content ? Math.min(repeat, EXPAND_LIMIT) : 0
            if (content && repeat > EXPAND_LIMIT) counts.repeat++
            for (let k = 0; k < copies; k++) this._loadRow(doc, sheet, r, row + k, counts, matrices, columnDefaults)
            if (repeat < 2000) for (let k = 0; k < repeat; k++) { if (hidden) sheet.rowHeights.set(row + k, 0); else if (h && h !== sheet.defaultRowHeight) sheet.rowHeights.set(row + k, h) }
            row += repeat
        })
        for (const m of matrices) {
            for (let r = m.row; r < m.row + m.rows; r++) for (let c = m.col; c < m.col + m.cols; c++) { const cell = sheet.get(r, c); if (cell) cell.ro = true }
        }
        if (matrices.length) doc.warn('array_formula', matrices.length)
    }

    _rowHasContent(r) {
        for (const c of kids(r)) {
            if (c.namespaceURI !== NS.table) continue
            if (c.hasAttributeNS(NS.office, 'value-type') || c.hasAttributeNS(NS.table, 'formula')) return true
            for (const k of kids(c)) if (k.localName === 'p' || k.localName === 'annotation') return true
            if (c.hasAttributeNS(NS.table, 'style-name') && this._styleInfo(c.getAttributeNS(NS.table, 'style-name')).fmt && parseInt(c.getAttributeNS(NS.table, 'number-columns-repeated') || '1', 10) < 50) return true
        }
        return false
    }

    _loadRow(doc, sheet, r, rowNo, counts, matrices, columnDefaults = []) {
        let col = 0
        const rowDefault = r.getAttributeNS(NS.table, 'default-cell-style-name') || ''
        for (const c of kids(r)) {
            if (c.namespaceURI !== NS.table || (c.localName !== 'table-cell' && c.localName !== 'covered-table-cell')) continue
            const repeat = parseInt(c.getAttributeNS(NS.table, 'number-columns-repeated') || '1', 10)
            const hasValue = c.hasAttributeNS(NS.office, 'value-type') || c.hasAttributeNS(NS.table, 'formula') || !!kids(c).find((k) => k.localName === 'p')
            const styleName = c.getAttributeNS(NS.table, 'style-name')
            const info = this._styleInfo(styleName)
            if (hasValue || (info.fmt && repeat < 50)) {
                const copies = Math.min(repeat, EXPAND_LIMIT)
                if (repeat > EXPAND_LIMIT) counts.repeat++
                for (let k = 0; k < copies; k++) {
                    // Zelle ohne eigene Vorlage: es gilt die Standardvorlage der Zeile, sonst die der Spalte
                    const inherit = styleName ? '' : (rowDefault || this._defaultAt(columnDefaults, col + k))
                    const cell = this._readCell(doc, sheet, c, inherit ? this._styleInfo(inherit) : info, styleName, rowNo, col + k, matrices, k === 0)
                    if (cell) {
                        // Geerbte Vorlage merken: ändert sich das Zahlenformat, baut die neue Vorlage darauf auf
                        if (inherit) cell._x.inherit = inherit
                        sheet.put(rowNo, col + k, cell)
                    }
                }
            }
            col += repeat
        }
    }

    /** Standard-Zellvorlagen der Spalten: [{ start, end, name }] (nur Spalten, die eine haben) */
    _columnDefaults(table) {
        const out = []
        let col = 0
        this._eachColumn(table, (c) => {
            const n = parseInt(c.getAttributeNS(NS.table, 'number-columns-repeated') || '1', 10)
            const name = c.getAttributeNS(NS.table, 'default-cell-style-name') || ''
            if (name && name !== 'Default') out.push({ start: col, end: col + n - 1, name })
            col += n
        })
        return out
    }

    _defaultAt(columnDefaults, col) {
        for (const entry of columnDefaults) if (col >= entry.start && col <= entry.end) return entry.name
        return ''
    }

    /**
     * Was eine neue Zelle an dieser Stelle von der Datei erbt: die Vorlage der
     * dort stehenden leeren Zelle, sonst die Standardvorlage der Zeile oder der
     * Spalte. So behält ein Eintrag in eine leere, aber formatierte Zelle
     * (Vordrucke!) Rahmen, Schrift und Zahlenformat — und der Editor zeigt den
     * Wert so, wie ihn LibreOffice danach zeigt.
     *
     * @returns {{ fmt: string|null, style: object|null, x: object }|null}
     */
    cellBase(doc, sheet, row, col) {
        const table = this.tables[sheet.index]
        if (!table) return null
        let pos = 0
        let rowEl = null
        this._eachRow(table, (r) => {
            if (rowEl) return
            const n = parseInt(r.getAttributeNS(NS.table, 'number-rows-repeated') || '1', 10)
            if (row < pos + n) rowEl = r
            pos += n
        })
        let explicit = ''
        if (rowEl) {
            let at = 0
            for (const c of kids(rowEl)) {
                if (c.namespaceURI !== NS.table || (c.localName !== 'table-cell' && c.localName !== 'covered-table-cell')) continue
                const n = parseInt(c.getAttributeNS(NS.table, 'number-columns-repeated') || '1', 10)
                if (col < at + n) { explicit = c.getAttributeNS(NS.table, 'style-name') || ''; break }
                at += n
            }
        }
        const inherited = explicit || (rowEl && rowEl.getAttributeNS(NS.table, 'default-cell-style-name')) || this._defaultAt(this._columnDefaults(table), col)
        const info = this._styleInfo(inherited)
        if (!explicit && !info.fmt && !info.style) return null
        return {
            fmt: info.fmt || null,
            style: info.style || null,
            // Währungsformat geerbt: der Wert wird als Währung gespeichert (siehe _writeCell)
            x: { styleName: explicit || null, inherit: explicit ? null : (inherited || null), fmtOrig: info.fmt || null, type: info.currency != null ? 'currency' : null, currency: info.currency || null, f0: null, fAttr: null },
        }
    }

    _paragraphText(el) {
        let out = ''
        for (let n = el.firstChild; n; n = n.nextSibling) {
            if (n.nodeType === 3) out += n.nodeValue
            else if (n.nodeType === 1) {
                if (n.namespaceURI === NS.text && n.localName === 's') out += ' '.repeat(parseInt(n.getAttributeNS(NS.text, 'c') || '1', 10))
                else if (n.namespaceURI === NS.text && n.localName === 'tab') out += '\t'
                else if (n.namespaceURI === NS.text && n.localName === 'line-break') out += '\n'
                else if (n.namespaceURI === NS.office && n.localName === 'annotation') continue
                else out += this._paragraphText(n)
            }
        }
        return out
    }

    _cellText(c) {
        const ps = kids(c, NS.text, 'p')
        return ps.map((p) => this._paragraphText(p)).join('\n')
    }

    _readCell(doc, sheet, c, info, styleName, row, col, matrices, first) {
        const type = c.getAttributeNS(NS.office, 'value-type') || null
        const covered = c.localName === 'covered-table-cell'
        const cell = emptyCell()
        const text = this._cellText(c)
        cell.fmt = info.fmt
        cell.style = info.style
        const x = { styleName, fmtOrig: info.fmt, type, currency: c.getAttributeNS(NS.office, 'currency') || null, f0: null, fAttr: null }
        cell._x = x
        const attrN = (name) => c.getAttributeNS(NS.office, name)
        const calcType = c.getAttributeNS(NS.calcext, 'value-type')
        if (calcType === 'error' || (type === 'string' && /^(#(NULL!|DIV\/0!|VALUE!|REF!|NAME\?|NUM!|N\/A)|Err:\d+)$/.test(text) && c.hasAttributeNS(NS.table, 'formula'))) {
            cell.v = cellError(KNOWN_ERRORS.has(text) ? text : (ERROR_TEXT[text] || '#VALUE!'))
        } else if (type === 'float' || type === 'percentage' || type === 'currency') {
            cell.v = attrN('value') === '' ? null : Number(attrN('value'))
            if (!cell.fmt) cell.fmt = type === 'percentage' ? '0%' : null
        } else if (type === 'date') {
            const iso = attrN('date-value')
            cell.v = serialFromIso(iso, false)
            if (cell.v === null) cell.v = text
            if (!isDateFormat(cell.fmt)) cell.fmt = /T/.test(iso) ? shortDateFormat(doc.locale) + ' hh:mm:ss' : shortDateFormat(doc.locale)
        } else if (type === 'time') {
            cell.v = dayFractionFromDuration(attrN('time-value'))
            if (!isDateFormat(cell.fmt)) cell.fmt = 'hh:mm:ss'
        } else if (type === 'boolean') {
            cell.v = attrN('boolean-value') === 'true'
        } else if (type === 'string' || (!type && text !== '')) {
            cell.v = c.hasAttributeNS(NS.office, 'string-value') ? attrN('string-value') : text
        }
        if (cell.v === null && c.hasAttributeNS(NS.table, 'formula') && !type) cell.v = ''
        if (cell.v !== null && typeof cell.v !== 'string') cell.text = text
        else if (typeof cell.v === 'string') {
            // Textformat mit festem Zusatz („"Nr. "@“): die Datei speichert nur den Wert, die Anzeige entsteht aus dem Format
            cell.text = cell.fmt && cell.fmt.includes('@') && cell.fmt.includes('"') ? doc._display(cell) : cell.v
        } else cell.text = isErrorValue(cell.v) ? cell.v.error : ''
        // Anzeige übernehmen, wo die Datei sie liefert; sonst aus Wert und Format
        if (cell.v !== null && typeof cell.v === 'number' && text === '') cell.text = ''
        x.fmtOrig = cell.fmt
        const formula = c.getAttributeNS(NS.table, 'formula')
        if (formula) {
            const m = /^([A-Za-z]+):=(.*)$/s.exec(formula)
            if (m && m[1] === 'of') {
                const f = odsFormulaToA1(m[2])
                if (f == null) { cell.ro = true; x.unreadable = true; doc.warn('formula_unsupported', 1, '(reference)') } else cell.f = f
            } else {
                cell.ro = true
                x.unreadable = true
                doc.warn('formula_unsupported', 1, '(syntax)')
            }
            x.f0 = cell.f
            x.fAttr = formula
        }
        if (covered) cell.ro = true
        if (first) {
            const cs = parseInt(c.getAttributeNS(NS.table, 'number-columns-spanned') || '1', 10)
            const rs = parseInt(c.getAttributeNS(NS.table, 'number-rows-spanned') || '1', 10)
            if (cs > 1 || rs > 1) sheet.merges.push({ row, col, rowSpan: rs, colSpan: cs })
            const mc = parseInt(c.getAttributeNS(NS.table, 'number-matrix-columns-spanned') || '0', 10)
            const mr = parseInt(c.getAttributeNS(NS.table, 'number-matrix-rows-spanned') || '0', 10)
            if (mc > 0 || mr > 0) { cell.ro = true; x.array = true; matrices.push({ row, col, rows: mr || 1, cols: mc || 1 }) }
        }
        if (cell.v === null && !cell.f && !cell.fmt && !info.style) return null
        if (cell.v !== null && typeof cell.v === 'number' && text === '') cell.text = doc._display(cell)
        return cell
    }

    _loadNames(doc, spreadsheet) {
        const container = kid(spreadsheet, NS.table, 'named-expressions')
        for (const el of kids(container)) {
            const name = el.getAttributeNS(NS.table, 'name').toUpperCase()
            if (el.localName === 'named-range') {
                const addr = el.getAttributeNS(NS.table, 'cell-range-address')
                const m = /^\$?('(?:[^']|'')+'|[^.]+)\.\$?([A-Z]+)\$?(\d+)(?::\$?(?:'(?:[^']|'')+'|[^.]+)?\.?\$?([A-Z]+)\$?(\d+))?$/.exec(addr)
                const sheetName = m && m[1].replace(/^'|'$/g, '').replace(/''/g, "'")
                const sheet = sheetName && doc.sheetByName(sheetName)
                const range = m && parseRangeName(m[2] + m[3] + ':' + (m[4] ? m[4] + m[5] : m[2] + m[3]))
                if (sheet && range) doc.names.set(name, { sheet: sheet.index, ...range })
                else doc.names.set(name, { complex: true })
            } else {
                doc.names.set(name, { complex: true })
            }
        }
    }

    _detectWarnings(doc) {
        const pkg = this.pkg
        const root = this.root
        const count = (ns, local) => descendants(root, ns, local).length
        const names = pkg.names()
        let charts = 0
        for (const n of names) {
            if (/^Object \d+\/content\.xml$/.test(n) && /<office:chart[\s>]/.test(pkg.readText(n))) charts++
        }
        if (charts) doc.warn('charts', charts)
        const images = count(NS.draw, 'image')
        if (images) doc.warn('images', images)
        const shapes = ['custom-shape', 'rect', 'ellipse', 'line', 'polyline', 'polygon', 'connector', 'path', 'g'].reduce((a, n) => a + count(NS.draw, n), 0)
        if (shapes) doc.warn('drawings', shapes)
        const pivot = count(NS.table, 'data-pilot-table')
        if (pivot) doc.warn('pivot', pivot)
        const cond = count(NS.calcext, 'conditional-format') + count(NS.table, 'conditional-format')
        if (cond) doc.warn('conditional_format', cond)
        const valid = count(NS.table, 'content-validation')
        if (valid) doc.warn('data_validation', valid)
        if (names.some((n) => /^(Basic|Scripts)\//.test(n)) || count('urn:oasis:names:tc:opendocument:xmlns:script:1.0', 'event-listener')) doc.warn('macros')
        const comments = count(NS.office, 'annotation')
        if (comments) doc.warn('comments', comments)
        const sources = count(NS.table, 'table-source')
        if (sources) doc.warn('external_links', sources)
        const spark = count(NS.calcext, 'sparkline-group')
        if (spark) doc.warn('sparklines', spark)
    }

    // ─── Schreiben ───

    flush(doc, sheets) {
        for (const sheet of sheets) this._writeSheet(doc, sheet)
        this.pkg.markXmlChanged('content.xml')
    }

    save() {
        return this.pkg.save()
    }

    _writeSheet(doc, sheet) {
        const table = this.tables[sheet.index]
        if (!this.rewritten.has(sheet.index)) this.rewritten.set(sheet.index, new Set())
        // Von unten nach oben: Aufteilen von Wiederholungen verschiebt nur, was weiter unten liegt
        const keys = [...sheet.touched].sort((a, b) => a - b)
        for (const key of keys) {
            const row = Math.floor(key / MAX_COL)
            const col = key % MAX_COL
            this._writeCell(doc, sheet, table, row, col, sheet.cells.get(key) || null)
        }
    }

    _tag(name, ns = NS.table) {
        return this.root.ownerDocument.createElementNS(ns, (ns === NS.table ? 'table:' : ns === NS.text ? 'text:' : 'office:') + name)
    }

    _repeatAttr(el, name, n) {
        if (n > 1) el.setAttributeNS(NS.table, 'table:' + name, String(n))
        else el.removeAttributeNS(NS.table, name)
    }

    /** Zeilenelement für genau diese Zeile (teilt Wiederholungsblöcke auf, legt bei Bedarf an) */
    _rowElement(table, row) {
        let pos = 0
        let last = null
        let found = null
        const walk = (parent) => {
            for (const c of kids(parent)) {
                if (found) return
                if (c.namespaceURI !== NS.table) continue
                if (c.localName === 'table-row') {
                    const n = parseInt(c.getAttributeNS(NS.table, 'number-rows-repeated') || '1', 10)
                    if (row >= pos && row < pos + n) { found = { el: c, offset: row - pos, n }; return }
                    pos += n
                    last = c
                } else if (['table-row-group', 'table-header-rows', 'table-rows'].includes(c.localName)) {
                    walk(c)
                }
            }
        }
        walk(table)
        if (found) {
            const { el, offset, n } = found
            if (n === 1) return el
            const parent = el.parentNode
            if (offset > 0) {
                const before = el.cloneNode(true)
                this._repeatAttr(before, 'number-rows-repeated', offset)
                parent.insertBefore(before, el)
            }
            const after = n - offset - 1
            if (after > 0) {
                const clone = el.cloneNode(true)
                this._repeatAttr(clone, 'number-rows-repeated', after)
                parent.insertBefore(clone, el.nextSibling)
            }
            el.removeAttributeNS(NS.table, 'number-rows-repeated')
            return el
        }
        // hinter dem Ende anfügen
        const created = this._tag('table-row')
        const parentAfter = last || [...kids(table)].reverse().find((k) => k.namespaceURI === NS.table && /column/.test(k.localName)) || null
        const gap = row - pos
        const insertAt = (node) => {
            if (parentAfter) parentAfter.parentNode.insertBefore(node, parentAfter.nextSibling)
            else table.appendChild(node)
        }
        let anchor = parentAfter
        const place = (node) => {
            if (anchor) { anchor.parentNode.insertBefore(node, anchor.nextSibling) } else { insertAt(node) }
            anchor = node
        }
        if (gap > 0) {
            const pad = this._tag('table-row')
            this._repeatAttr(pad, 'number-rows-repeated', gap)
            pad.appendChild(this._tag('table-cell'))
            place(pad)
        }
        place(created)
        return created
    }

    _cellElement(row, col, rowEl) {
        let pos = 0
        let last = null
        let found = null
        for (const c of kids(rowEl)) {
            if (c.namespaceURI !== NS.table || (c.localName !== 'table-cell' && c.localName !== 'covered-table-cell')) continue
            const n = parseInt(c.getAttributeNS(NS.table, 'number-columns-repeated') || '1', 10)
            if (col >= pos && col < pos + n) { found = { el: c, offset: col - pos, n }; break }
            pos += n
            last = c
        }
        if (found) {
            const { el, offset, n } = found
            if (n === 1) return el
            const parent = el.parentNode
            if (offset > 0) {
                const before = el.cloneNode(true)
                this._repeatAttr(before, 'number-columns-repeated', offset)
                parent.insertBefore(before, el)
            }
            const after = n - offset - 1
            if (after > 0) {
                const clone = el.cloneNode(true)
                this._repeatAttr(clone, 'number-columns-repeated', after)
                parent.insertBefore(clone, el.nextSibling)
            }
            el.removeAttributeNS(NS.table, 'number-columns-repeated')
            return el
        }
        const created = this._tag('table-cell')
        const gap = col - pos
        let anchor = last
        const place = (node) => {
            if (anchor) anchor.parentNode.insertBefore(node, anchor.nextSibling)
            else rowEl.insertBefore(node, rowEl.firstChild)
            anchor = node
        }
        if (gap > 0) {
            const pad = this._tag('table-cell')
            this._repeatAttr(pad, 'number-columns-repeated', gap)
            place(pad)
        }
        place(created)
        return created
    }

    _ensureColumns(table, col) {
        let total = 0
        let lastCol = null
        this._eachColumn(table, (c) => { total += parseInt(c.getAttributeNS(NS.table, 'number-columns-repeated') || '1', 10); lastCol = c })
        if (total > col) return
        const add = this._tag('table-column')
        this._repeatAttr(add, 'number-columns-repeated', col + 1 - total)
        if (lastCol) lastCol.parentNode.insertBefore(add, lastCol.nextSibling)
        else {
            const first = kids(table).find((k) => k.namespaceURI === NS.table && /row/.test(k.localName))
            table.insertBefore(add, first || null)
        }
    }

    _writeCell(doc, sheet, table, row, col, cell) {
        this._ensureColumns(table, col)
        const rowEl = this._rowElement(table, row)
        const el = this._cellElement(row, col, rowEl)
        const xdoc = el.ownerDocument
        // Rückschreiben: alte Wert-Attribute und Absätze entfernen
        for (const [ns, name] of [
            [NS.office, 'value-type'], [NS.office, 'value'], [NS.office, 'date-value'], [NS.office, 'time-value'],
            [NS.office, 'boolean-value'], [NS.office, 'string-value'], [NS.office, 'currency'], [NS.calcext, 'value-type'],
        ]) el.removeAttributeNS(ns, name)
        for (const child of kids(el)) if (child.namespaceURI === NS.text && child.localName === 'p') el.removeChild(child)
        const rewritten = this.rewritten.get(sheet.index)
        const key = row * MAX_COL + col
        const keepF = !!(cell?.f && cell._x?.fAttr && cell._x.f0 === cell.f && !rewritten.has(key))
        if (!keepF) el.removeAttributeNS(NS.table, 'formula')
        const present = el.getAttributeNS(NS.table, 'style-name') || null
        if (!cell) {
            // Inhalt entfernt: die Formatierung der Zelle bleibt. Nur eine Vorlage, die erst für
            // den entfernten Eintrag entstand (z.B. Datumsformat), weicht wieder ihrer Grundlage.
            if (present && this.derivedStyles.has(present)) {
                const base = this.derivedStyles.get(present)
                if (base) el.setAttributeNS(NS.table, 'table:style-name', base)
                else el.removeAttributeNS(NS.table, 'style-name')
            }
            return
        }
        // Zahlenformat geändert → eigene Vorlage anlegen (Originalvorlage bleibt)
        const x = cell._x
        const baseStyle = x ? x.styleName : (present && !this.derivedStyles.has(present) ? present : null)
        const wanted = cell.fmt ?? null
        if (wanted !== (x ? x.fmtOrig : null) && wanted) {
            // Grundlage der neuen Vorlage: die eigene Vorlage der Zelle, sonst die von Zeile oder Spalte geerbte
            const name = this._styleFor(baseStyle || x?.inherit || null, wanted)
            el.setAttributeNS(NS.table, 'table:style-name', name)
        } else if (baseStyle) {
            el.setAttributeNS(NS.table, 'table:style-name', baseStyle)
        } else {
            el.removeAttributeNS(NS.table, 'style-name')
        }
        if (cell.f && !keepF) {
            // "of:" ist ein Namensraumvorsatz und muss im Dokument deklariert sein
            if (!this.root.lookupNamespaceURI('of')) this.root.setAttributeNS('http://www.w3.org/2000/xmlns/', 'xmlns:of', 'urn:oasis:names:tc:opendocument:xmlns:of:1.2')
            el.setAttributeNS(NS.table, 'table:formula', 'of:=' + a1ToOdsFormula(cell.f))
            rewritten.add(key)
        }
        const calc = !!this.root.lookupNamespaceURI('calcext')
        const setOffice = (n, v) => el.setAttributeNS(NS.office, 'office:' + n, v)
        const setCalc = (v) => { if (calc) el.setAttributeNS(NS.calcext, 'calcext:value-type', v) }
        const v = cell.v
        let text = cell.text
        if (v === null || v === undefined) return
        if (typeof v === 'number') {
            const fmt = cell.fmt
            const percent = fmt && /%/.test(fmt.replace(/"[^"]*"/g, ''))
            if (isDateFormat(fmt)) {
                const timeOnly = !/[dyD]/.test(fmt.replace(/"[^"]*"/g, '')) && /h/i.test(fmt)
                if (timeOnly) { setOffice('value-type', 'time'); setOffice('time-value', durationFromDayFraction(v)); setCalc('time') } else { setOffice('value-type', 'date'); setOffice('date-value', isoFromSerial(v, false)); setCalc('date') }
            } else if (percent) {
                setOffice('value-type', 'percentage'); setOffice('value', String(v)); setCalc('percentage')
            } else if (x?.type === 'currency' && wanted === x.fmtOrig && wanted) {
                setOffice('value-type', 'currency'); if (x.currency) setOffice('currency', x.currency); setOffice('value', String(v)); setCalc('currency')
            } else {
                setOffice('value-type', 'float'); setOffice('value', String(v)); setCalc('float')
            }
        } else if (typeof v === 'boolean') {
            setOffice('value-type', 'boolean'); setOffice('boolean-value', v ? 'true' : 'false'); setCalc('boolean')
        } else if (typeof v === 'object') {
            setOffice('value-type', 'string'); setOffice('string-value', ''); setCalc('error')
            text = v.error
        } else {
            setOffice('value-type', 'string'); setCalc('string')
            if (cell.f) setOffice('string-value', v)
            text = v
        }
        this._appendParagraphs(xdoc, el, text)
    }

    _appendParagraphs(xdoc, el, text) {
        const lines = String(text).split('\n')
        const anchor = null
        for (const line of lines) {
            const p = xdoc.createElementNS(NS.text, 'text:p')
            let buffer = ''
            const flushText = () => { if (buffer) { p.appendChild(xdoc.createTextNode(buffer)); buffer = '' } }
            const runs = line.split(/( {2,}|\t)/)
            let first = true
            for (const run of runs) {
                if (run === '') { first = false; continue }
                if (run === '\t') { flushText(); p.appendChild(xdoc.createElementNS(NS.text, 'text:tab')) } else if (/^ {2,}$/.test(run)) {
                    // erstes Leerzeichen als Text, Rest als text:s
                    buffer += ' '
                    flushText()
                    const s = xdoc.createElementNS(NS.text, 'text:s')
                    if (run.length > 2) s.setAttributeNS(NS.text, 'text:c', String(run.length - 1))
                    p.appendChild(s)
                } else if (first && run.startsWith(' ')) {
                    flushText()
                    p.appendChild(xdoc.createElementNS(NS.text, 'text:s'))
                    buffer += run.slice(1)
                } else {
                    buffer += run
                }
                first = false
            }
            flushText()
            el.appendChild(p)
        }
        void anchor
    }


    // ─── Zeilen und Spalten einfügen / löschen ───

    /** Gründe, warum an diesem Blatt Zeilen/Spalten nicht verschoben werden dürfen (oder null) */
    structureProblem(doc, sheet) {
        if (!this._problems) this._problems = new Map()
        if (!this._problems.has(sheet.index)) this._problems.set(sheet.index, this._findProblem(doc, sheet))
        return this._problems.get(sheet.index)
    }

    _findProblem(doc, sheet) {
        const table = this.tables[sheet.index]
        const pkg = this.pkg
        if (!table) return { code: 'structure_other' }
        if (table.getElementsByTagNameNS(NS.draw, '*').length) return { code: 'structure_drawing' }
        if (kid(table, NS.table, 'shapes')) return { code: 'structure_drawing' }
        if (kid(table, NS.calcext, 'conditional-formats')) return { code: 'structure_conditional' }
        if (descendants(this.root, NS.table, 'data-pilot-table').length) return { code: 'structure_pivot' }
        for (const v of descendants(this.root, NS.table, 'content-validation')) {
            if ((v.getAttributeNS(NS.table, 'condition') || '').includes('[')) return { code: 'structure_validation' }
        }
        for (const r of descendants(this.root, NS.table, 'database-range')) {
            if (kid(r, NS.table, 'filter') && (r.getAttributeNS(NS.table, 'target-range-address') || '').includes(sheet.name)) return { code: 'structure_filter' }
        }
        for (const sh of doc.sheets) {
            for (const cell of sh.cells.values()) {
                if (cell._x?.unreadable) return { code: 'structure_formula' }
                if (sh === sheet && cell._x?.array) return { code: 'structure_array' }
            }
        }
        for (const n of pkg.names()) {
            if (/^Object \d+\/content\.xml$/.test(n) && pkg.readText(n).includes(sheet.name)) return { code: 'structure_chart' }
        }
        // Bedingungen anderer Blätter, die auf dieses Blatt zeigen
        const needle = new RegExp("(?:\\$|')" + sheet.name.replace(/[.*+?^${}()|[\]\\]/g, '\\$&') + "'?\\.")
        for (const el of descendants(this.root, NS.calcext, 'condition')) {
            if (needle.test(el.getAttributeNS(NS.calcext, 'apply-style-name') || '') || needle.test(el.getAttributeNS(NS.calcext, 'value') || '')) return { code: 'structure_conditional' }
        }
        return null
    }

    _currentBytes(path) {
        const pkg = this.pkg
        const entry = pkg._xml.get(path)
        if (entry && pkg.changed.has(path) && pkg.files.has(path)) return strToU8(serializeXml(entry.doc, entry.text))
        return pkg.files.get(path) || null
    }

    /** Dateiteil auf den gemerkten Stand setzen; liefert den bisherigen Stand (zum Wiederholen) */
    swapState(token) {
        const pkg = this.pkg
        const counter = new Map()
        for (const [path, st] of token) {
            counter.set(path, { bytes: this._currentBytes(path), changed: pkg.changed.has(path) })
            if (st.bytes == null) pkg.files.delete(path)
            else pkg.files.set(path, st.bytes)
            pkg._xml.delete(path)
            if (st.changed) pkg.changed.add(path)
            else pkg.changed.delete(path)
        }
        this._rebind()
        return counter
    }

    /** Nach dem Zurücksetzen von content.xml die Verweise auf das Dokument neu setzen */
    _rebind() {
        this.root = this.pkg.readXml('content.xml').documentElement
        this.spreadsheet = kid(kid(this.root, NS.office, 'body'), NS.office, 'spreadsheet')
        this.tables = kids(this.spreadsheet, NS.table, 'table')
        this.rewritten = new Map()
        this.styleCache = new Map()
        /** Selbst angelegte Zellvorlagen: Name → Vorlage, von der sie abgeleitet ist */
        this.derivedStyles = new Map()
        this.dataStyleCache = new Map()
        this._loadStyles()
    }

    restructure(doc, op, view) {
        const token = new Map([['content.xml', { bytes: this._currentBytes('content.xml'), changed: this.pkg.changed.has('content.xml') }]])
        try {
            this._restructure(doc, op, view)
        } catch (err) {
            this.swapState(token)
            if (err instanceof OfficeError) throw err
            throw new OfficeError('structure_other', 'Die Tabelle lässt sich hier nicht ändern: ' + (err?.message || err))
        }
        this.pkg.markXmlChanged('content.xml')
        this.rewritten = new Map()
        for (const sheet of doc.sheets) {
            for (const cell of sheet.cells.values()) if (cell.f && cell._x) cell._x.f0 = cell.f
        }
        for (const c of view.changes) {
            if (c.cell._x) { c.cell._x.f0 = c.cell.f; c.cell._x.fAttr = 'of:=' + a1ToOdsFormula(c.cell.f) }
        }
        return token
    }

    _restructure(doc, op, view) {
        const { axis, mode, at, count } = op
        const table = this.tables[op.sheet]
        const merges = view.merges
        const end = at + count - 1
        const lo = (m) => (axis === 'row' ? m.row : m.col)
        const span = (m) => (axis === 'row' ? m.rowSpan : m.colSpan)
        const attrName = axis === 'row' ? 'number-rows-spanned' : 'number-columns-spanned'
        const setSpan = (m, value) => {
            const el = this._cellElement(m.row, m.col, this._rowElement(table, m.row))
            if (value > 1) el.setAttributeNS(NS.table, 'table:' + attrName, String(value))
            else el.removeAttributeNS(NS.table, attrName)
        }
        if (mode === 'delete') {
            for (const m of merges) {
                const first = lo(m)
                const last = first + span(m) - 1
                if (first >= at && first <= end && last > end) throw new OfficeError('structure_merge', 'Eine verbundene Zelle würde angeschnitten')
            }
            for (const m of merges) {
                const first = lo(m)
                const last = first + span(m) - 1
                if (first < at && last >= at) setSpan(m, span(m) - (Math.min(last, end) - at + 1))
            }
        } else {
            for (const m of merges) {
                const first = lo(m)
                if (first < at && at <= first + span(m) - 1) setSpan(m, span(m) + count)
            }
        }
        if (axis === 'row') {
            if (mode === 'insert') this._insertRows(table, op, merges)
            else this._deleteRows(table, at, count)
        } else if (mode === 'insert') {
            this._insertCols(table, op, merges)
        } else {
            this._deleteCols(table, at, count)
        }
        this._restructureAddresses(doc, op)
        // Formeln der betroffenen Blätter aus dem neuen Modell schreiben
        for (const si of view.changedSheets) this._rewriteFormulas(doc, si, view)
    }

    _rowBlocks(table) {
        const blocks = []
        let pos = 0
        this._eachRow(table, (el) => {
            const n = parseInt(el.getAttributeNS(NS.table, 'number-rows-repeated') || '1', 10)
            blocks.push({ el, pos, n })
            pos += n
        })
        return { blocks, total: pos }
    }

    _columnTotal(table) {
        let total = 0
        this._eachColumn(table, (c) => { total += parseInt(c.getAttributeNS(NS.table, 'number-columns-repeated') || '1', 10) })
        return total
    }

    /** Zeilenelement, das genau mit Zeile "at" beginnt (teilt einen Wiederholungsblock); null hinter dem Ende */
    _splitRowsAt(table, at) {
        for (const b of this._rowBlocks(table).blocks) {
            if (at < b.pos || at >= b.pos + b.n) continue
            if (at === b.pos) return b.el
            const rest = b.el.cloneNode(true)
            this._repeatAttr(b.el, 'number-rows-repeated', at - b.pos)
            this._repeatAttr(rest, 'number-rows-repeated', b.n - (at - b.pos))
            b.el.parentNode.insertBefore(rest, b.el.nextSibling)
            return rest
        }
        return null
    }

    _emptyCell(n, covered) {
        const el = this._tag(covered ? 'covered-table-cell' : 'table-cell')
        this._repeatAttr(el, 'number-columns-repeated', n)
        return el
    }

    _insertRows(table, op, merges) {
        const { at, count } = op
        const total = this._rowBlocks(table).total
        if (at >= total) return
        const ref = this._splitRowsAt(table, at)
        const width = Math.max(1, Math.min(this._columnTotal(table), MAX_COL))
        const inner = merges.filter((m) => m.row < at && at <= m.row + m.rowSpan - 1).sort((a, b) => a.col - b.col)
        const row = this._tag('table-row')
        this._repeatAttr(row, 'number-rows-repeated', count)
        let cursor = 0
        for (const m of inner) {
            if (m.col > cursor) row.appendChild(this._emptyCell(m.col - cursor, false))
            row.appendChild(this._emptyCell(m.colSpan, true))
            cursor = m.col + m.colSpan
        }
        if (width > cursor) row.appendChild(this._emptyCell(width - cursor, false))
        ref.parentNode.insertBefore(row, ref)
        // Das Blatt darf nicht über die letzte Zeile hinauswachsen: leere Schlusszeilen kürzen
        let over = this._rowBlocks(table).total - MAX_ROW
        const blocks = this._rowBlocks(table).blocks
        for (let i = blocks.length - 1; i >= 0 && over > 0; i--) {
            const b = blocks[i]
            if (!this._rowIsEmpty(b.el)) throw new OfficeError('out_of_range', 'Zeile außerhalb des Blatts')
            const take = Math.min(over, b.n)
            if (take >= b.n) b.el.parentNode.removeChild(b.el)
            else this._repeatAttr(b.el, 'number-rows-repeated', b.n - take)
            over -= take
        }
        if (over > 0) throw new OfficeError('out_of_range', 'Zeile außerhalb des Blatts')
    }

    _rowIsEmpty(rowEl) {
        for (const c of kids(rowEl)) {
            if (c.namespaceURI !== NS.table) continue
            if (c.hasAttributeNS(NS.office, 'value-type') || c.hasAttributeNS(NS.table, 'formula')) return false
            if (kids(c).length) return false
        }
        return true
    }

    _deleteRows(table, at, count) {
        const end = at + count
        for (const b of this._rowBlocks(table).blocks) {
            const from = Math.max(at, b.pos)
            const to = Math.min(end, b.pos + b.n)
            if (to <= from) continue
            const left = b.n - (to - from)
            if (left <= 0) b.el.parentNode.removeChild(b.el)
            else this._repeatAttr(b.el, 'number-rows-repeated', left)
        }
    }

    _columnDecls(table) {
        const out = []
        let pos = 0
        this._eachColumn(table, (el) => {
            const n = parseInt(el.getAttributeNS(NS.table, 'number-columns-repeated') || '1', 10)
            out.push({ el, pos, n })
            pos += n
        })
        return { decls: out, total: pos }
    }

    _insertCols(table, op, merges) {
        const { at, count } = op
        // Verbunde, die die Einfügestelle überspannen: dort kommen "überdeckte" Zellen hinein
        const inner = merges.filter((m) => m.col < at && at <= m.col + m.colSpan - 1)
        // Zeilen der Verbunde einzeln auflösbar machen
        for (const m of inner) {
            this._rowElement(table, m.row)
            this._rowElement(table, m.row + m.rowSpan - 1)
        }
        const { decls, total } = this._columnDecls(table)
        if (at < total) {
            const hit = decls.find((d) => at >= d.pos && at < d.pos + d.n)
            let ref = hit.el
            if (at > hit.pos) {
                const rest = hit.el.cloneNode(true)
                this._repeatAttr(hit.el, 'number-columns-repeated', at - hit.pos)
                this._repeatAttr(rest, 'number-columns-repeated', hit.n - (at - hit.pos))
                hit.el.parentNode.insertBefore(rest, hit.el.nextSibling)
                ref = rest
            }
            const src = at > 0 ? decls.find((d) => at - 1 >= d.pos && at - 1 < d.pos + d.n).el : ref
            const col = src.cloneNode(false)
            col.removeAttributeNS(NS.table, 'visibility')
            this._repeatAttr(col, 'number-columns-repeated', count)
            ref.parentNode.insertBefore(col, ref)
            const over = this._columnDecls(table).total - MAX_COL
            if (over > 0) {
                const last = this._columnDecls(table).decls.at(-1)
                if (last.n <= over) throw new OfficeError('out_of_range', 'Spalte außerhalb des Blatts')
                this._repeatAttr(last.el, 'number-columns-repeated', last.n - over)
            }
        }
        let rowNo = 0
        this._eachRow(table, (rowEl) => {
            const n = parseInt(rowEl.getAttributeNS(NS.table, 'number-rows-repeated') || '1', 10)
            const covered = inner.some((m) => rowNo >= m.row && rowNo <= m.row + m.rowSpan - 1)
            this._insertCellsInRow(rowEl, at, count, covered)
            rowNo += n
        })
    }

    _insertCellsInRow(rowEl, at, count, covered) {
        let pos = 0
        let ref = null
        for (const c of kids(rowEl)) {
            if (c.namespaceURI !== NS.table || (c.localName !== 'table-cell' && c.localName !== 'covered-table-cell')) continue
            const n = parseInt(c.getAttributeNS(NS.table, 'number-columns-repeated') || '1', 10)
            if (at >= pos && at < pos + n) {
                if (at === pos) ref = c
                else {
                    const rest = c.cloneNode(true)
                    this._repeatAttr(c, 'number-columns-repeated', at - pos)
                    this._repeatAttr(rest, 'number-columns-repeated', n - (at - pos))
                    c.parentNode.insertBefore(rest, c.nextSibling)
                    ref = rest
                }
                break
            }
            pos += n
        }
        if (!ref) return
        ref.parentNode.insertBefore(this._emptyCell(count, covered), ref)
        // Zeilenbreite begrenzen: leere Schlusszellen kürzen
        let width = 0
        let last = null
        for (const c of kids(rowEl)) {
            if (c.namespaceURI !== NS.table || (c.localName !== 'table-cell' && c.localName !== 'covered-table-cell')) continue
            width += parseInt(c.getAttributeNS(NS.table, 'number-columns-repeated') || '1', 10)
            last = c
        }
        const over = width - MAX_COL
        if (over > 0) {
            const n = parseInt(last.getAttributeNS(NS.table, 'number-columns-repeated') || '1', 10)
            if (last.localName !== 'table-cell' || kids(last).length || last.hasAttributeNS(NS.office, 'value-type') || n <= over) throw new OfficeError('out_of_range', 'Spalte außerhalb des Blatts')
            this._repeatAttr(last, 'number-columns-repeated', n - over)
        }
    }

    _deleteCols(table, at, count) {
        const end = at + count
        for (const d of this._columnDecls(table).decls) {
            const from = Math.max(at, d.pos)
            const to = Math.min(end, d.pos + d.n)
            if (to <= from) continue
            const left = d.n - (to - from)
            if (left <= 0) d.el.parentNode.removeChild(d.el)
            else this._repeatAttr(d.el, 'number-columns-repeated', left)
        }
        this._eachRow(table, (rowEl) => {
            let pos = 0
            for (const c of kids(rowEl)) {
                if (c.namespaceURI !== NS.table || (c.localName !== 'table-cell' && c.localName !== 'covered-table-cell')) continue
                const n = parseInt(c.getAttributeNS(NS.table, 'number-columns-repeated') || '1', 10)
                const from = Math.max(at, pos)
                const to = Math.min(end, pos + n)
                pos += n
                if (to <= from) continue
                const left = n - (to - from)
                if (left <= 0) rowEl.removeChild(c)
                else this._repeatAttr(c, 'number-columns-repeated', left)
            }
        })
    }

    /** Formeltext der Zellen aus dem neuen Modell schreiben, wo er sich geändert hat */
    _rewriteFormulas(doc, si, view) {
        const table = this.tables[si]
        let rowNo = 0
        this._eachRow(table, (rowEl) => {
            const rowRepeat = parseInt(rowEl.getAttributeNS(NS.table, 'number-rows-repeated') || '1', 10)
            let col = 0
            for (const c of kids(rowEl)) {
                if (c.namespaceURI !== NS.table || (c.localName !== 'table-cell' && c.localName !== 'covered-table-cell')) continue
                const n = parseInt(c.getAttributeNS(NS.table, 'number-columns-repeated') || '1', 10)
                const attr = c.getAttributeNS(NS.table, 'formula')
                if (attr) {
                    const m = /^of:=(.*)$/s.exec(attr)
                    const cell = view.cell(si, rowNo, col)
                    if (m && cell?.f && odsFormulaToA1(m[1]) !== cell.f) {
                        if (n > 1 || rowRepeat > 1) throw new OfficeError('structure_formula', 'Eine wiederholte Formelzelle lässt sich nicht anpassen')
                        c.setAttributeNS(NS.table, 'table:formula', 'of:=' + a1ToOdsFormula(cell.f))
                    }
                }
                col += n
            }
            rowNo += rowRepeat
        })
    }

    /** Benannte Bereiche, Datenbankbereiche, Druckbereiche und benannte Ausdrücke */
    _restructureAddresses(doc, op) {
        const target = doc.sheets[op.sheet]
        const names = this.spreadsheet.getElementsByTagNameNS(NS.table, '*')
        const drop = []
        for (const el of Array.from(names)) {
            if (el.localName === 'named-range') {
                const a = adjustOdsAddress(el.getAttributeNS(NS.table, 'cell-range-address'), op, target.name)
                if (a === null) { drop.push(el); continue }
                if (a !== undefined) el.setAttributeNS(NS.table, 'table:cell-range-address', a)
                const base = adjustOdsAddress(el.getAttributeNS(NS.table, 'base-cell-address'), op, target.name)
                if (base === null) el.removeAttributeNS(NS.table, 'base-cell-address')
                else if (base !== undefined) el.setAttributeNS(NS.table, 'table:base-cell-address', base)
            } else if (el.localName === 'database-range') {
                const a = adjustOdsAddress(el.getAttributeNS(NS.table, 'target-range-address'), op, target.name)
                if (a === null) drop.push(el)
                else if (a !== undefined) el.setAttributeNS(NS.table, 'table:target-range-address', a)
            } else if (el.localName === 'named-expression') {
                const expr = el.getAttributeNS(NS.table, 'expression') || ''
                const m = /^of:=(.*)$/s.exec(expr)
                const f = m && odsFormulaToA1(m[1])
                if (!m || f == null) {
                    if (expr.includes(target.name)) throw new OfficeError('structure_formula', 'Ein benannter Ausdruck lässt sich nicht anpassen')
                    continue
                }
                let r
                try { r = adjustFormula(f, { own: '', target: target.name, op }) } catch (err) { throw new OfficeError('structure_formula', 'Ein benannter Ausdruck lässt sich nicht anpassen') }
                if (r.changed) el.setAttributeNS(NS.table, 'table:expression', 'of:=' + a1ToOdsFormula(r.text))
            } else if (el.localName === 'table' && el.hasAttributeNS(NS.table, 'print-ranges')) {
                const a = adjustOdsAddress(el.getAttributeNS(NS.table, 'print-ranges'), op, target.name)
                if (a === '' || a === null) el.removeAttributeNS(NS.table, 'print-ranges')
                else if (a !== undefined) el.setAttributeNS(NS.table, 'table:print-ranges', a)
            }
        }
        for (const el of drop) el.parentNode.removeChild(el)
    }

    // ─── Formatvorlagen (nur Anhängen) ───

    _newName(prefix) {
        let i = 1
        while (this.usedNames.has(prefix + i)) i++
        this.usedNames.add(prefix + i)
        return prefix + i
    }

    _dataStyleFor(code) {
        if (this.dataStyleCache.has(code)) return this.dataStyleCache.get(code)
        const xdoc = this.root.ownerDocument
        const date = isDateFormat(code)
        const percent = !date && /%/.test(code.replace(/"[^"]*"/g, ''))
        const kind = date ? (!/[dy]/i.test(code.replace(/"[^"]*"/g, '')) && /h/i.test(code) ? 'time-style' : 'date-style') : percent ? 'percentage-style' : 'number-style'
        const name = this._newName('oserpN')
        const el = xdoc.createElementNS(NS.number, 'number:' + kind)
        el.setAttributeNS(NS.style, 'style:name', name)
        el.setAttributeNS(NS.style, 'style:family', 'data-style')
        for (const c of codeToOdfElements(xdoc, code)) el.appendChild(c)
        this.autoStyles.appendChild(el)
        this.dataStyleCache.set(code, name)
        return name
    }

    _styleFor(base, code) {
        const cacheKey = (base || '') + '|' + code
        if (this.styleCache.has(cacheKey)) return this.styleCache.get(cacheKey)
        const xdoc = this.root.ownerDocument
        const data = this._dataStyleFor(code)
        const name = this._newName('oserpC')
        const baseEl = base ? this.cellStyles.get(base) : null
        let el
        if (baseEl && baseEl.parentNode === this.autoStyles) {
            el = baseEl.cloneNode(true)
            for (const a of ['style:name']) el.removeAttributeNS(NS.style, a.split(':')[1])
        } else {
            el = xdoc.createElementNS(NS.style, 'style:style')
            el.setAttributeNS(NS.style, 'style:family', 'table-cell')
            if (base) el.setAttributeNS(NS.style, 'style:parent-style-name', base)
        }
        el.setAttributeNS(NS.style, 'style:name', name)
        el.setAttributeNS(NS.style, 'style:data-style-name', data)
        this.autoStyles.appendChild(el)
        this.styleCache.set(cacheKey, name)
        this.derivedStyles.set(name, base || null)
        return name
    }
}

/**
 * Adressliste im ODS-Stil ("$Tabelle1.$A$1:.$B$5 Tabelle1.A1:Tabelle1.C3") nach einer Strukturänderung.
 * Gibt undefined zurück, wenn nichts anzupassen ist, null, wenn alles weggefallen ist, sonst den neuen Text.
 */
function adjustOdsAddress(text, op, targetName) {
    if (!text) return undefined
    const SHEET = "'(?:[^']|'')+'|[^\\s.:;'\\[\\]]+"
    const re = new RegExp('(\\$?)(' + SHEET + ')\\.(\\$?)([A-Z]{1,3})(\\$?)(\\d+)(?::(?:(\\$?)(' + SHEET + '))?\\.(\\$?)([A-Z]{1,3})(\\$?)(\\d+))?', 'g')
    const key = op.axis === 'row' ? 'row' : 'col'
    const max = op.axis === 'row' ? MAX_ROW : MAX_COL
    let changed = false
    let gone = 0
    let count = 0
    const unq = (n) => (n.startsWith("'") ? n.slice(1, -1).replace(/''/g, "'") : n)
    const out = text.replace(re, (all, d1, sh1, ca1, c1, ra1, r1, d2, sh2, ca2, c2, ra2, r2) => {
        count++
        if (unq(sh1).toLowerCase() !== targetName.toLowerCase()) return all
        const a = { col: colIndex(c1), row: parseInt(r1, 10) - 1 }
        const b = c2 ? { col: colIndex(c2), row: parseInt(r2, 10) - 1 } : a
        const lo = Math.min(a[key], b[key])
        const hi = Math.max(a[key], b[key])
        const span = transformSpan(lo, hi, op, max)
        if (!span) { gone++; return '' }
        if (span[0] === lo && span[1] === hi) return all
        changed = true
        const map = (e) => ({ ...e, [key]: e[key] === lo ? span[0] : span[1] })
        const na = map(a)
        const nb = map(b)
        let t = d1 + sh1 + '.' + ca1 + colName(na.col) + ra1 + (na.row + 1)
        if (c2) t += ':' + (sh2 ? d2 + sh2 : '') + '.' + ca2 + colName(nb.col) + ra2 + (nb.row + 1)
        return t
    })
    if (gone && gone === count) return null
    if (gone) return out.split(/\s+/).filter(Boolean).join(' ')
    return changed ? out : undefined
}

function isErrorValue(v) {
    return v !== null && typeof v === 'object' && typeof v.error === 'string'
}
