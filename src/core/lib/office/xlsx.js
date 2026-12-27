// src/core/lib/office/xlsx.js
//
// XLSX für den Tabelleneditor: Lesen in das gemeinsame Modell (sheet-document.js)
// und Zurückschreiben einzelner Zellen ins Blatt-XML. Alles, was der Benutzer
// nicht anfasst, bleibt Byte für Byte erhalten — Formatvorlagen, Diagramme,
// Pivot-Tabellen, bedingte Formatierung, Makros und die übrigen Blätter werden
// nie neu geschrieben.
//
// Läuft im Browser und unter Node. Zeilen/Spalten im Modell 0-basiert.

import * as XLSX from 'xlsx'
import { strToU8 } from 'fflate'
import { openPackage, OfficeError } from './package.js'
import { NS, kids, kid, attr, serializeXml } from './xml.js'
import { MAX_COL, MAX_ROW, colIndex, colName, shiftFormula, cellName, parseRangeName, adjustFormula, adjustRangeList, transformSpan } from './sheet-formula.js'
import { cellError, serialFromIso, shortDateFormat } from './sheet-format.js'
import { emptyCell } from './sheet-document.js'

const ERRORS = new Set(['#NULL!', '#DIV/0!', '#VALUE!', '#REF!', '#NAME?', '#NUM!', '#N/A'])

/** Funktionen, die Excel mit dem Vorsatz _xlfn. speichert (seit Excel 2010) */
const FUTURE_FUNCTIONS = new Set([
    'IFNA', 'IFS', 'SWITCH', 'CONCAT', 'TEXTJOIN', 'MAXIFS', 'MINIFS', 'XLOOKUP', 'XMATCH', 'DAYS', 'ISOWEEKNUM',
    'CEILING.MATH', 'FLOOR.MATH', 'STDEV.S', 'STDEV.P', 'VAR.S', 'VAR.P', 'MODE.SNGL', 'MODE.MULT', 'RANK.EQ', 'RANK.AVG',
    'PERCENTILE.INC', 'PERCENTILE.EXC', 'QUARTILE.INC', 'QUARTILE.EXC', 'NORM.DIST', 'NORM.INV', 'NORM.S.DIST', 'NORM.S.INV',
    'T.DIST', 'T.DIST.2T', 'T.DIST.RT', 'T.INV', 'T.INV.2T', 'T.TEST', 'CHISQ.DIST', 'CHISQ.DIST.RT', 'CHISQ.INV', 'CHISQ.INV.RT',
    'CHISQ.TEST', 'F.DIST', 'F.DIST.RT', 'F.INV', 'F.INV.RT', 'F.TEST', 'BINOM.DIST', 'BINOM.INV', 'POISSON.DIST', 'EXPON.DIST',
    'GAMMA.DIST', 'GAMMA.INV', 'LOGNORM.DIST', 'LOGNORM.INV', 'WEIBULL.DIST', 'CONFIDENCE.NORM', 'CONFIDENCE.T',
    'COVARIANCE.S', 'COVARIANCE.P', 'FORECAST.LINEAR', 'NUMBERVALUE', 'UNICHAR', 'UNICODE', 'ENCODEURL', 'FORMULATEXT',
    'ISFORMULA', 'SHEET', 'SHEETS', 'DECIMAL', 'ARABIC', 'BASE', 'COMBINA', 'GAMMA', 'GAUSS', 'PHI', 'RRI', 'PDURATION',
    'BITAND', 'BITOR', 'BITXOR', 'BITLSHIFT', 'BITRSHIFT', 'XOR', 'CEILING.PRECISE', 'FLOOR.PRECISE', 'ERF.PRECISE', 'ERFC.PRECISE',
    'GAMMALN.PRECISE', 'BETA.DIST', 'BETA.INV', 'HYPGEOM.DIST', 'NEGBINOM.DIST', 'COT', 'COTH', 'CSC', 'CSCH', 'SEC', 'SECH',
    'ACOT', 'ACOTH', 'IMCOSH', 'IMCOT', 'IMCSC', 'IMCSCH', 'IMSEC', 'IMSECH', 'IMSINH', 'IMTAN', 'MUNIT', 'AGGREGATE_',
])

const strip = (f) => f.replace(/_xlfn\.(?:_xlws\.)?/g, '').replace(/_xlws\./g, '')

function addPrefixes(formula) {
    return formula.replace(/(^|[^\w.])([A-Za-z][A-Za-z0-9.]*)\(/g, (m, pre, name) => (FUTURE_FUNCTIONS.has(name.toUpperCase()) ? pre + '_xlfn.' + name.toUpperCase() + '(' : m))
}

function descendantsOf(el, local) {
    return Array.from(el.getElementsByTagNameNS(NS.s, local))
}

function resolvePath(base, target) {
    if (target.startsWith('/')) return target.slice(1)
    const parts = base.split('/')
    parts.pop()
    for (const seg of target.split('/')) {
        if (seg === '..') parts.pop()
        else if (seg !== '.') parts.push(seg)
    }
    return parts.join('/')
}

function relsPathOf(part) {
    const i = part.lastIndexOf('/')
    return part.slice(0, i + 1) + '_rels/' + part.slice(i + 1) + '.rels'
}

function readRels(pkg, part) {
    const path = relsPathOf(part)
    const out = []
    if (!pkg.has(path)) return out
    for (const el of kids(pkg.readXml(path).documentElement, NS.rel, 'Relationship')) {
        out.push({ id: el.getAttribute('Id'), type: el.getAttribute('Type') || '', target: el.getAttribute('Target') || '', mode: el.getAttribute('TargetMode') })
    }
    return out
}

// ─── Farben ──────────────────────────────────────────────────────────

const INDEXED = { 0: '000000', 1: 'FFFFFF', 2: 'FF0000', 3: '00FF00', 4: '0000FF', 5: 'FFFF00', 6: 'FF00FF', 7: '00FFFF', 8: '000000', 9: 'FFFFFF', 10: 'FF0000', 11: '00FF00', 12: '0000FF', 13: 'FFFF00', 14: 'FF00FF', 15: '00FFFF', 64: '000000', 65: 'FFFFFF' }

function applyTint(hex, tint) {
    if (!tint) return hex
    const r = parseInt(hex.slice(0, 2), 16) / 255
    const g = parseInt(hex.slice(2, 4), 16) / 255
    const b = parseInt(hex.slice(4, 6), 16) / 255
    const max = Math.max(r, g, b); const min = Math.min(r, g, b)
    let h = 0; let s = 0
    let l = (max + min) / 2
    if (max !== min) {
        const d = max - min
        s = l > 0.5 ? d / (2 - max - min) : d / (max + min)
        h = max === r ? (g - b) / d + (g < b ? 6 : 0) : max === g ? (b - r) / d + 2 : (r - g) / d + 4
        h /= 6
    }
    l = tint < 0 ? l * (1 + tint) : l * (1 - tint) + tint
    const f = (p, q, t) => {
        if (t < 0) t += 1
        if (t > 1) t -= 1
        if (t < 1 / 6) return p + (q - p) * 6 * t
        if (t < 1 / 2) return q
        if (t < 2 / 3) return p + (q - p) * (2 / 3 - t) * 6
        return p
    }
    let rr = l; let gg = l; let bb = l
    if (s !== 0) {
        const q = l < 0.5 ? l * (1 + s) : l + s - l * s
        const p = 2 * l - q
        rr = f(p, q, h + 1 / 3); gg = f(p, q, h); bb = f(p, q, h - 1 / 3)
    }
    const hx = (v) => Math.round(Math.max(0, Math.min(1, v)) * 255).toString(16).padStart(2, '0')
    return (hx(rr) + hx(gg) + hx(bb)).toUpperCase()
}

function colorOf(el, theme) {
    if (!el) return null
    const rgb = el.getAttribute('rgb')
    const tint = parseFloat(el.getAttribute('tint') || '0')
    if (rgb) return '#' + applyTint(rgb.slice(-6), tint)
    if (el.hasAttribute('theme')) {
        const base = theme[parseInt(el.getAttribute('theme'), 10)]
        return base ? '#' + applyTint(base, tint) : null
    }
    if (el.hasAttribute('indexed')) {
        const c = INDEXED[parseInt(el.getAttribute('indexed'), 10)]
        return c ? '#' + c : null
    }
    return null
}

function parseTheme(pkg, wbRels, wbPath) {
    const rel = wbRels.find((r) => /\/theme$/.test(r.type))
    const path = rel ? resolvePath(wbPath, rel.target) : 'xl/theme/theme1.xml'
    if (!pkg.has(path)) return []
    const scheme = pkg.readXml(path).getElementsByTagNameNS(NS.a, 'clrScheme')[0]
    if (!scheme) return []
    const get = (name) => {
        const el = kid(scheme, NS.a, name)
        const c = el && kids(el)[0]
        return c ? (c.getAttribute('val') || c.getAttribute('lastClr') || '').toUpperCase() : null
    }
    // Excel vertauscht die ersten vier: 0 = hell 1, 1 = dunkel 1, 2 = hell 2, 3 = dunkel 2
    return [get('lt1'), get('dk1'), get('lt2'), get('dk2'), get('accent1'), get('accent2'), get('accent3'), get('accent4'), get('accent5'), get('accent6'), get('hlink'), get('folHlink')]
}

// ─── Adapter ─────────────────────────────────────────────────────────

export function createXlsxAdapter(bytes) {
    return new XlsxAdapter(bytes)
}

class XlsxAdapter {
    constructor(bytes) {
        this.ext = 'xlsx'
        this.pkg = openPackage(bytes)
        this.sheetPaths = []
        this.rewritten = new Map()
        this.xfCache = new Map()
        this.removedFormula = false
    }

    // ─── Laden ───

    load(doc) {
        const pkg = this.pkg
        this.doc = doc
        const wbPath = pkg.has('xl/workbook.xml') ? 'xl/workbook.xml' : null
        if (!wbPath) throw new OfficeError('not_a_spreadsheet', 'Keine Excel-Arbeitsmappe (xl/workbook.xml fehlt)')
        this.wbPath = wbPath
        const wb = pkg.readXml(wbPath).documentElement
        const wbPr = kid(wb, NS.s, 'workbookPr')
        doc.date1904 = ['1', 'true'].includes(wbPr?.getAttribute('date1904') || '')
        const wbRels = readRels(pkg, wbPath)
        this.wbRels = wbRels
        const theme = parseTheme(pkg, wbRels, wbPath)
        this._loadStyles(wbRels, theme, doc)
        const shared = this._loadSharedStrings(wbRels)

        const sheetsEl = kid(wb, NS.s, 'sheets')
        const nameList = []
        for (const el of kids(sheetsEl, NS.s, 'sheet')) {
            const rid = attr(el, NS.r, 'id')
            const rel = wbRels.find((r) => r.id === rid)
            const sheet = doc.addSheet(el.getAttribute('name'))
            sheet.hidden = (el.getAttribute('state') || 'visible') !== 'visible'
            this.sheetPaths.push(rel ? resolvePath(wbPath, rel.target) : null)
            nameList.push(el.getAttribute('name'))
        }
        this._loadNames(wb, doc)
        const counts = { conditional_format: 0, data_validation: 0, comments: 0, tables: 0, sparklines: 0 }
        doc.sheets.forEach((sheet, i) => {
            const path = this.sheetPaths[i]
            // Diagrammblätter u.ä. haben kein Arbeitsblatt
            if (!path || !pkg.has(path) || !/worksheet/i.test(pkg.readXml(path).documentElement.localName)) {
                sheet.readOnly = true
                sheet.chartSheet = true
                return
            }
            this._loadSheet(doc, sheet, path, shared, counts)
        })
        this._resolveSharedFormulas(doc)
        this._detectWarnings(doc, counts)
    }

    _loadStyles(wbRels, theme, doc) {
        const pkg = this.pkg
        const rel = wbRels.find((r) => /\/styles$/.test(r.type))
        const path = rel ? resolvePath(this.wbPath, rel.target) : 'xl/styles.xml'
        this.stylesPath = pkg.has(path) ? path : null
        this.xfInfo = []
        this.customFormats = new Map()
        if (!this.stylesPath) return
        const root = pkg.readXml(this.stylesPath).documentElement
        const numFmts = kid(root, NS.s, 'numFmts')
        for (const el of kids(numFmts, NS.s, 'numFmt')) this.customFormats.set(parseInt(el.getAttribute('numFmtId'), 10), el.getAttribute('formatCode'))
        const fonts = kids(kid(root, NS.s, 'fonts'), NS.s, 'font')
        const fills = kids(kid(root, NS.s, 'fills'), NS.s, 'fill')
        const table = XLSX.SSF.get_table()
        const styleCache = new Map()
        for (const xf of kids(kid(root, NS.s, 'cellXfs'), NS.s, 'xf')) {
            const id = parseInt(xf.getAttribute('numFmtId') || '0', 10)
            let fmt = this.customFormats.get(id) ?? null
            if (fmt === null && id !== 0) fmt = id === 14 ? shortDateFormat(doc.locale) : (table[id] ?? null)
            const fontId = parseInt(xf.getAttribute('fontId') || '0', 10)
            const fillId = parseInt(xf.getAttribute('fillId') || '0', 10)
            const align = kid(xf, NS.s, 'alignment')
            const cacheKey = fontId + '|' + fillId + '|' + (align?.getAttribute('horizontal') || '') + '|' + (align?.getAttribute('wrapText') || '')
            let style = styleCache.get(cacheKey)
            if (style === undefined) {
                style = {}
                const font = fonts[fontId]
                if (font) {
                    if (kid(font, NS.s, 'b') && kid(font, NS.s, 'b').getAttribute('val') !== '0') style.bold = true
                    if (kid(font, NS.s, 'i') && kid(font, NS.s, 'i').getAttribute('val') !== '0') style.italic = true
                    const c = colorOf(kid(font, NS.s, 'color'), theme)
                    if (c && !/^#(000000|FFFFFF)$/.test(c)) style.color = c
                }
                const pattern = fills[fillId] && kid(fills[fillId], NS.s, 'patternFill')
                if (pattern && pattern.getAttribute('patternType') === 'solid') {
                    const bg = colorOf(kid(pattern, NS.s, 'fgColor'), theme)
                    if (bg && bg !== '#FFFFFF') style.bg = bg
                }
                const h = align?.getAttribute('horizontal')
                if (h === 'center' || h === 'right' || h === 'left') style.align = h
                if (align?.getAttribute('wrapText') === '1') style.wrap = true
                if (!Object.keys(style).length) style = null
                styleCache.set(cacheKey, style)
            }
            this.xfInfo.push({ fmt, style })
        }
    }

    _loadSharedStrings(wbRels) {
        const pkg = this.pkg
        const rel = wbRels.find((r) => /\/sharedStrings$/.test(r.type))
        const path = rel ? resolvePath(this.wbPath, rel.target) : 'xl/sharedStrings.xml'
        const out = []
        if (!pkg.has(path)) return out
        for (const si of kids(pkg.readXml(path).documentElement, NS.s, 'si')) out.push(this._stringItem(si))
        return out
    }

    _stringItem(si) {
        let text = ''
        for (const child of kids(si)) {
            if (child.namespaceURI !== NS.s) continue
            if (child.localName === 't') text += child.textContent
            else if (child.localName === 'r') text += kids(child, NS.s, 't').map((t) => t.textContent).join('')
        }
        return text
    }

    _loadNames(wb, doc) {
        const defined = kid(wb, NS.s, 'definedNames')
        for (const el of kids(defined, NS.s, 'definedName')) {
            const name = el.getAttribute('name').toUpperCase()
            if (el.hasAttribute('localSheetId') && doc.names.has(name)) continue
            if (name.startsWith('_XLNM.')) continue
            const text = el.textContent.trim()
            const m = /^(?:'((?:[^']|'')+)'|([^'!]+))!(\$?[A-Za-z]{1,3}\$?\d+(?::\$?[A-Za-z]{1,3}\$?\d+)?)$/.exec(text)
            const range = m && parseRangeName(m[3].replace(/\$/g, ''))
            const sheet = m && doc.sheetByName((m[1] ?? m[2]).replace(/''/g, "'"))
            if (range && sheet) doc.names.set(name, { sheet: sheet.index, ...range })
            else doc.names.set(name, { complex: true })
        }
    }

    _loadSheet(doc, sheet, path, shared, counts) {
        const pkg = this.pkg
        const xml = pkg.readText(path)
        counts.conditional_format += (xml.match(/<(?:x14:)?conditionalFormatting[\s>]/g) || []).length
        counts.data_validation += (xml.match(/<(?:x14:)?dataValidation[\s>]/g) || []).length
        counts.sparklines += (xml.match(/<x14:sparklineGroup[\s>]/g) || []).length
        const root = pkg.readXml(path).documentElement
        const protection = kid(root, NS.s, 'sheetProtection')
        if (protection && ['1', 'true'].includes(protection.getAttribute('sheet') || '')) {
            sheet.readOnly = true
            doc.warn('sheet_protected', 1, sheet.name)
        }
        const fmtPr = kid(root, NS.s, 'sheetFormatPr')
        if (fmtPr?.getAttribute('defaultColWidth')) sheet.defaultColWidth = Math.round(parseFloat(fmtPr.getAttribute('defaultColWidth')) * 7 + 5)
        if (fmtPr?.getAttribute('defaultRowHeight')) sheet.defaultRowHeight = Math.round(parseFloat(fmtPr.getAttribute('defaultRowHeight')) * 4 / 3)
        for (const col of kids(kid(root, NS.s, 'cols'), NS.s, 'col')) {
            const min = parseInt(col.getAttribute('min'), 10) - 1
            const max = Math.min(parseInt(col.getAttribute('max'), 10) - 1, min + 1000)
            const hidden = ['1', 'true'].includes(col.getAttribute('hidden') || '')
            const w = hidden ? 0 : Math.round(parseFloat(col.getAttribute('width') || '0') * 7 + 5)
            if (w || hidden) for (let c = min; c <= max; c++) sheet.colWidths.set(c, w)
        }
        const merges = kid(root, NS.s, 'mergeCells')
        for (const m of kids(merges, NS.s, 'mergeCell')) {
            const r = parseRangeName(m.getAttribute('ref') || '')
            if (r) sheet.merges.push({ row: r.row1, col: r.col1, rowSpan: r.row2 - r.row1 + 1, colSpan: r.col2 - r.col1 + 1 })
        }
        const arrays = []
        const sheetData = kid(root, NS.s, 'sheetData')
        let rowNo = -1
        for (const rowEl of kids(sheetData, NS.s, 'row')) {
            rowNo = rowEl.hasAttribute('r') ? parseInt(rowEl.getAttribute('r'), 10) - 1 : rowNo + 1
            const ht = rowEl.getAttribute('ht')
            if (rowEl.getAttribute('hidden') === '1') sheet.rowHeights.set(rowNo, 0)
            else if (ht && rowEl.getAttribute('customHeight') !== '0') sheet.rowHeights.set(rowNo, Math.round(parseFloat(ht) * 4 / 3))
            let colNo = -1
            for (const c of kids(rowEl, NS.s, 'c')) {
                const ref = c.getAttribute('r')
                if (ref) {
                    const m = /^([A-Z]+)/.exec(ref)
                    colNo = m ? colIndex(m[1]) : colNo + 1
                } else {
                    colNo++
                }
                const cell = this._readCell(doc, c, shared, rowNo, colNo, arrays)
                if (cell) sheet.put(rowNo, colNo, cell)
            }
        }
        // Matrixbereiche: alle Zellen darin schreibgeschützt
        for (const a of arrays) {
            for (let r = a.row1; r <= a.row2; r++) for (let c = a.col1; c <= a.col2; c++) { const cell = sheet.get(r, c); if (cell) cell.ro = true }
        }
        if (arrays.length) doc.warn('array_formula', arrays.length)
        // Tabellen: Kopfzeilen sind an die Tabellendefinition gebunden
        for (const rel of readRels(pkg, path)) {
            if (!/\/table$/.test(rel.type)) continue
            const tpath = resolvePath(path, rel.target)
            if (!pkg.has(tpath)) continue
            counts.tables++
            const t = pkg.readXml(tpath).documentElement
            const range = parseRangeName(t.getAttribute('ref') || '')
            const headers = t.hasAttribute('headerRowCount') ? parseInt(t.getAttribute('headerRowCount'), 10) : 1
            if (range && headers > 0) {
                for (let c = range.col1; c <= range.col2; c++) {
                    const cell = sheet.get(range.row1, c)
                    if (cell) cell.ro = true
                }
            }
        }
        for (const rel of readRels(pkg, path)) {
            if (/\/(comments|vmlDrawing)$/.test(rel.type) && /comments/.test(rel.type)) counts.comments++
        }
    }

    _readCell(doc, c, shared, row, col, arrays) {
        const t = c.getAttribute('t') || 'n'
        const s = c.hasAttribute('s') ? parseInt(c.getAttribute('s'), 10) : 0
        const vEl = kid(c, NS.s, 'v')
        const fEl = kid(c, NS.s, 'f')
        const isEl = kid(c, NS.s, 'is')
        if (!vEl && !fEl && !isEl && !c.hasAttribute('s')) return null
        const cell = emptyCell()
        const info = this.xfInfo[s]
        cell.fmt = info?.fmt ?? null
        cell.style = info?.style ?? null
        const raw = vEl ? vEl.textContent : null
        if (t === 's') cell.v = raw == null ? null : (shared[parseInt(raw, 10)] ?? '')
        else if (t === 'str') cell.v = raw ?? ''
        else if (t === 'inlineStr') cell.v = isEl ? this._stringItem(isEl) : ''
        else if (t === 'b') cell.v = raw === '1'
        else if (t === 'e') cell.v = cellError(ERRORS.has(raw) ? raw : '#VALUE!')
        else if (t === 'd') cell.v = raw == null ? null : serialFromIso(raw, doc.date1904)
        else cell.v = raw == null || raw === '' ? null : Number(raw)
        const x = { s, sOrig: s, fmtOrig: cell.fmt, f0: null, si: null, master: false, formulaText: null }
        cell._x = x
        if (fEl) {
            const ft = fEl.getAttribute('t') || 'normal'
            const text = fEl.textContent
            if (ft === 'shared') {
                x.si = fEl.getAttribute('si')
                if (text) {
                    x.master = true
                    x.row = row; x.col = col
                    cell.f = strip(text)
                } else {
                    x.pendingShared = true
                    x.row = row; x.col = col
                }
            } else if (ft === 'array') {
                x.array = true
                cell.f = strip(text)
                cell.ro = true
                const r = parseRangeName(fEl.getAttribute('ref') || '')
                if (r) arrays.push(r)
            } else if (ft === 'dataTable') {
                x.array = true
                cell.ro = true
                cell.f = null
            } else {
                cell.f = strip(text)
            }
            x.f0 = cell.f
        }
        cell.text = ''
        return cell
    }

    _resolveSharedFormulas(doc) {
        for (const sheet of doc.sheets) {
            const masters = new Map()
            for (const cell of sheet.cells.values()) {
                if (cell._x?.master) masters.set(cell._x.si, cell)
            }
            for (const cell of sheet.cells.values()) {
                if (!cell._x?.pendingShared) continue
                const m = masters.get(cell._x.si)
                if (!m) { cell.ro = true; continue }
                cell.f = shiftFormula(m.f, cell._x.row - m._x.row, cell._x.col - m._x.col)
                cell._x.f0 = cell.f
            }
            for (const cell of sheet.cells.values()) {
                cell.text = doc._display(cell)
            }
        }
    }

    _detectWarnings(doc, counts) {
        const pkg = this.pkg
        const names = pkg.names()
        const count = (re) => names.filter((n) => re.test(n)).length
        const charts = count(/^xl\/charts\/chart[^/]*\.xml$/)
        if (charts) doc.warn('charts', charts)
        const media = count(/^xl\/media\//)
        if (media) doc.warn('images', media)
        let shapes = 0
        for (const n of names) {
            if (/^xl\/drawings\/drawing[^/]*\.xml$/.test(n) && /<xdr:(?:sp|cxnSp|grpSp)[\s>]/.test(pkg.readText(n))) shapes++
        }
        if (shapes) doc.warn('drawings', shapes)
        const pivots = count(/^xl\/pivotTables\/pivotTable[^/]*\.xml$/)
        if (pivots) doc.warn('pivot', pivots)
        if (count(/^xl\/slicers\//)) doc.warn('slicers', count(/^xl\/slicers\/slicer[^/]*\.xml$/) || 1)
        if (counts.conditional_format) doc.warn('conditional_format', counts.conditional_format)
        if (counts.data_validation) doc.warn('data_validation', counts.data_validation)
        if (counts.sparklines) doc.warn('sparklines', counts.sparklines)
        if (names.includes('xl/vbaProject.bin')) doc.warn('macros')
        const comments = count(/^xl\/(?:comments[^/]*\.xml|threadedComments\/)/)
        if (comments) doc.warn('comments', comments)
        const ext = count(/^xl\/externalLinks\/externalLink[^/]*\.xml$/)
        if (ext) doc.warn('external_links', ext)
        if (counts.tables) doc.warn('tables', counts.tables)
        const pr = this.pkg.readXml(this.wbPath).documentElement
        if (kid(pr, NS.s, 'workbookProtection')) doc.warn('workbook_protected')
    }

    /**
     * Was eine neue Zelle an dieser Stelle von der Datei erbt: das Format der
     * Zeile (customFormat) oder der Spalte (<col style>). Leere formatierte
     * Zellen stehen ohnehin schon als Zellen im Blatt.
     *
     * @returns {{ fmt: string|null, style: object|null, x: object }|null}
     */
    cellBase(doc, sheet, row, col) {
        const root = this.pkg.readXml(this.sheetPaths[sheet.index])?.documentElement
        if (!root) return null
        let s = null
        let n = -1
        for (const el of kids(kid(root, NS.s, 'sheetData'), NS.s, 'row')) {
            n = el.hasAttribute('r') ? parseInt(el.getAttribute('r'), 10) - 1 : n + 1
            if (n < row) continue
            if (n === row && ['1', 'true'].includes(el.getAttribute('customFormat') || '') && el.hasAttribute('s')) s = parseInt(el.getAttribute('s'), 10)
            break
        }
        if (s === null) {
            for (const el of kids(kid(root, NS.s, 'cols'), NS.s, 'col')) {
                const min = parseInt(el.getAttribute('min'), 10) - 1
                const max = parseInt(el.getAttribute('max'), 10) - 1
                if (col >= min && col <= max && el.hasAttribute('style')) { s = parseInt(el.getAttribute('style'), 10); break }
            }
        }
        if (!s || !this.xfInfo[s]) return null
        const info = this.xfInfo[s]
        return {
            fmt: info.fmt ?? null,
            style: info.style ?? null,
            x: { s, sOrig: s, fmtOrig: info.fmt ?? null, f0: null, si: null, master: false, formulaText: null },
        }
    }

    // ─── Schreiben ───

    flush(doc, sheets) {
        for (const sheet of sheets) this._writeSheet(doc, sheet)
        if (doc.unreliable) this._setFullCalcOnLoad()
        if (this.removedFormula) this._dropCalcChain()
    }

    save() {
        return this.pkg.save()
    }

    _writeSheet(doc, sheet) {
        const pkg = this.pkg
        const path = this.sheetPaths[sheet.index]
        const root = pkg.readXml(path).documentElement
        const sheetData = kid(root, NS.s, 'sheetData')
        const rows = new Map()
        let n = -1
        for (const el of kids(sheetData, NS.s, 'row')) {
            n = el.hasAttribute('r') ? parseInt(el.getAttribute('r'), 10) - 1 : n + 1
            rows.set(n, el)
        }
        if (!this.rewritten.has(sheet.index)) this.rewritten.set(sheet.index, new Set())
        const keys = [...sheet.touched].sort((a, b) => a - b)
        let minRow = Infinity; let minCol = Infinity; let maxRow = -1; let maxCol = -1
        for (const key of keys) {
            const row = Math.floor(key / MAX_COL)
            const col = key % MAX_COL
            const cell = sheet.cells.get(key) || null
            this._writeCell(doc, sheet, sheetData, rows, row, col, cell)
            if (cell && (cell.v !== null || cell.f)) {
                minRow = Math.min(minRow, row); minCol = Math.min(minCol, col)
                maxRow = Math.max(maxRow, row); maxCol = Math.max(maxCol, col)
            }
        }
        if (maxRow >= 0) this._extendDimension(root, minRow, minCol, maxRow, maxCol)
        pkg.markXmlChanged(path)
    }

    _extendDimension(root, r1, c1, r2, c2) {
        const dim = kid(root, NS.s, 'dimension')
        if (!dim) return
        const cur = parseRangeName((dim.getAttribute('ref') || '').replace(/\$/g, ''))
        if (!cur) return
        const n = { row1: Math.min(cur.row1, r1), col1: Math.min(cur.col1, c1), row2: Math.max(cur.row2, r2), col2: Math.max(cur.col2, c2) }
        if (n.row1 === cur.row1 && n.col1 === cur.col1 && n.row2 === cur.row2 && n.col2 === cur.col2) return
        const a = cellName(n.row1, n.col1)
        const b = cellName(n.row2, n.col2)
        dim.setAttribute('ref', a === b ? a : a + ':' + b)
    }

    _findRow(sheetData, rows, row, create) {
        let el = rows.get(row)
        if (el || !create) return el || null
        const xdoc = sheetData.ownerDocument
        el = xdoc.createElementNS(NS.s, 'row')
        el.setAttribute('r', String(row + 1))
        let before = null
        for (const [r, e] of rows) if (r > row && (!before || r < before.r)) before = { r, e }
        if (before) sheetData.insertBefore(el, before.e)
        else sheetData.appendChild(el)
        rows.set(row, el)
        return el
    }

    _cellsOf(rowEl) {
        const out = []
        let col = -1
        for (const c of kids(rowEl, NS.s, 'c')) {
            const ref = c.getAttribute('r')
            const m = ref && /^([A-Z]+)/.exec(ref)
            col = m ? colIndex(m[1]) : col + 1
            out.push({ el: c, col })
        }
        return out
    }

    _writeCell(doc, sheet, sheetData, rows, row, col, cell) {
        const rowEl = this._findRow(sheetData, rows, row, !!cell)
        if (!rowEl) return
        const list = this._cellsOf(rowEl)
        let el = list.find((c) => c.col === col)?.el
        if (!cell) {
            if (el) {
                if (kid(el, NS.s, 'f')) this.removedFormula = true
                if (kid(el, NS.s, 'f')?.getAttribute('t') === 'shared' && kid(el, NS.s, 'f').textContent) this._expandShared(sheetData, kid(el, NS.s, 'f').getAttribute('si'), sheet, el)
                rowEl.removeChild(el)
            }
            return
        }
        const xdoc = sheetData.ownerDocument
        if (!el) {
            el = xdoc.createElementNS(NS.s, 'c')
            el.setAttribute('r', cellName(row, col))
            const next = list.find((c) => c.col > col)
            if (next) rowEl.insertBefore(el, next.el)
            else rowEl.appendChild(el)
            this._widenSpans(rowEl, col)
        }
        const rewritten = this.rewritten.get(sheet.index)
        const key = row * MAX_COL + col
        const fEl = kid(el, NS.s, 'f')
        const keepF = !!(cell.f && fEl && cell._x?.f0 === cell.f && !rewritten.has(key))
        if (fEl && !cell.f) this.removedFormula = true
        if (fEl && fEl.getAttribute('t') === 'shared' && fEl.textContent && !keepF) this._expandShared(sheetData, fEl.getAttribute('si'), sheet, el)
        // Inhalt neu aufbauen; bei unveränderter Formel bleibt das <f>-Element stehen
        for (const child of kids(el)) if (!(keepF && child === fEl)) el.removeChild(child)
        for (const a of ['t', 'cm', 'vm', 'ph']) el.removeAttribute(a)
        this._applyStyle(doc, el, cell)
        if (cell.f && !keepF) {
            const f = xdoc.createElementNS(NS.s, 'f')
            f.appendChild(xdoc.createTextNode(addPrefixes(cell.f)))
            el.appendChild(f)
            rewritten.add(key)
        }
        this._writeValue(xdoc, el, cell)
        // Zelle ohne Inhalt und ohne Format: Element weglassen
        if (!el.firstChild && !el.hasAttribute('s') && cell.v === null && !cell.f) rowEl.removeChild(el)
    }

    _widenSpans(rowEl, col) {
        const spans = rowEl.getAttribute('spans')
        if (!spans) return
        const m = /^(\d+):(\d+)$/.exec(spans)
        if (!m) return
        const lo = Math.min(+m[1], col + 1)
        const hi = Math.max(+m[2], col + 1)
        if (lo !== +m[1] || hi !== +m[2]) rowEl.setAttribute('spans', lo + ':' + hi)
    }

    _writeValue(xdoc, el, cell) {
        const v = cell.v
        if (v === null || v === undefined) return
        const add = (text) => {
            const vEl = xdoc.createElementNS(NS.s, 'v')
            vEl.appendChild(xdoc.createTextNode(text))
            el.appendChild(vEl)
        }
        if (typeof v === 'number') add(String(v))
        else if (typeof v === 'boolean') { el.setAttribute('t', 'b'); add(v ? '1' : '0') }
        else if (typeof v === 'object') { el.setAttribute('t', 'e'); add(v.error) }
        else if (cell.f) { el.setAttribute('t', 'str'); add(v) }
        else {
            el.setAttribute('t', 'inlineStr')
            const is = xdoc.createElementNS(NS.s, 'is')
            const t = xdoc.createElementNS(NS.s, 't')
            if (/^\s|\s$|[\n\t]|\s\s/.test(v)) t.setAttributeNS(NS.xml, 'xml:space', 'preserve')
            t.appendChild(xdoc.createTextNode(v))
            is.appendChild(t)
            el.appendChild(is)
        }
    }

    /** Gemeinsame Formel: vor dem Ändern des Masters alle Abhängigen ausschreiben */
    _expandShared(sheetData, si, sheet, exceptEl) {
        for (const rowEl of kids(sheetData, NS.s, 'row')) {
            for (const c of kids(rowEl, NS.s, 'c')) {
                if (c === exceptEl) continue
                const f = kid(c, NS.s, 'f')
                if (!f || f.getAttribute('t') !== 'shared' || f.getAttribute('si') !== si) continue
                const ref = c.getAttribute('r')
                const m = /^([A-Z]+)(\d+)$/.exec(ref || '')
                if (!m) continue
                const cell = sheet.get(parseInt(m[2], 10) - 1, colIndex(m[1]))
                if (!cell || !cell.f) continue
                for (const a of ['t', 'si', 'ref']) f.removeAttribute(a)
                while (f.firstChild) f.removeChild(f.firstChild)
                f.appendChild(sheetData.ownerDocument.createTextNode(addPrefixes(cell.f)))
                this.rewritten.get(sheet.index)?.add((parseInt(m[2], 10) - 1) * MAX_COL + colIndex(m[1]))
            }
        }
    }


    // ─── Zeilen und Spalten einfügen / löschen ───

    /** Gründe, warum an diesem Blatt Zeilen/Spalten nicht verschoben werden dürfen (oder null) */
    structureProblem(doc, sheet) {
        if (!this._problems) this._problems = new Map()
        if (!this._problems.has(sheet.index)) this._problems.set(sheet.index, this._findProblem(doc, sheet))
        return this._problems.get(sheet.index)
    }

    _findProblem(doc, sheet) {
        const pkg = this.pkg
        const path = this.sheetPaths[sheet.index]
        if (!path || !pkg.has(path)) return { code: 'structure_other' }
        const reject = {
            drawing: 'structure_drawing', legacyDrawing: 'structure_comments', legacyDrawingHF: 'structure_drawing',
            picture: 'structure_drawing', oleObjects: 'structure_drawing', controls: 'structure_drawing',
            tableParts: 'structure_table', rowBreaks: 'structure_page_breaks', colBreaks: 'structure_page_breaks',
        }
        const allowed = new Set(['sheetPr', 'dimension', 'sheetViews', 'sheetFormatPr', 'cols', 'sheetData', 'sheetCalcPr', 'sheetProtection',
            'autoFilter', 'sortState', 'mergeCells', 'phoneticPr', 'conditionalFormatting', 'dataValidations', 'hyperlinks', 'printOptions',
            'pageMargins', 'pageSetup', 'headerFooter', 'ignoredErrors', 'extLst'])
        const root = pkg.readXml(path).documentElement
        for (const el of kids(root)) {
            const n = el.localName
            if (reject[n]) return { code: reject[n] }
            if (!allowed.has(n)) return { code: 'structure_other', detail: n }
        }
        const text = pkg.readText(path)
        if (/<(?:x14:(?:conditionalFormatting|dataValidation|sparklineGroup)|xm:(?:sqref|f))[\s>]/.test(text)) return { code: 'structure_extension' }
        const relCode = (type) => {
            if (/\/pivotTable$/.test(type)) return 'structure_pivot'
            if (/\/(comments|vmlDrawing|threadedComment)$/.test(type)) return 'structure_comments'
            if (/\/table$/.test(type)) return 'structure_table'
            if (/\/(drawing|image|chart)$/.test(type)) return 'structure_drawing'
            if (/\/(hyperlink|printerSettings)$/.test(type)) return null
            return 'structure_other'
        }
        for (const rel of readRels(pkg, path)) {
            const code = relCode(rel.type)
            if (code) return { code }
        }
        for (const cell of sheet.cells.values()) {
            if (cell.ro) return { code: cell._x?.array ? 'structure_array' : 'structure_other' }
        }
        // Pivot-Quellen und Diagramme anderer Blätter, die auf dieses Blatt zeigen
        const names = pkg.names()
        const esc = (t) => t.replace(/&/g, '&amp;').replace(/</g, '&lt;').replace(/>/g, '&gt;').replace(/'/g, '&apos;')
        const mentions = (t) => t.includes(sheet.name) || t.includes(esc(sheet.name))
        for (const n of names) {
            if (/^xl\/charts\/[^/]*\.xml$/.test(n) && mentions(pkg.readText(n))) return { code: 'structure_chart' }
            if (/^xl\/pivotCache\/pivotCacheDefinition[^/]*\.xml$/.test(n)) {
                const t = pkg.readText(n)
                if (/<worksheetSource\b/.test(t) && mentions(t)) return { code: 'structure_pivot' }
            }
        }
        return null
    }

    _currentBytes(path) {
        const pkg = this.pkg
        const entry = pkg._xml.get(path)
        if (entry && pkg.changed.has(path) && pkg.files.has(path)) return strToU8(serializeXml(entry.doc, entry.text))
        return pkg.files.get(path) || null
    }

    _remember(token, path) {
        if (token.has(path)) return
        token.set(path, { bytes: this._currentBytes(path), changed: this.pkg.changed.has(path) })
    }

    /** Dateiteile auf den gemerkten Stand setzen; liefert den bisherigen Stand (zum Wiederholen) */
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
        this.rewritten = new Map()
        return counter
    }

    /**
     * Zeilen/Spalten im Blatt-XML verschieben und alle davon abhängigen Angaben anpassen.
     * Wirft OfficeError (Dateiteile sind dann unverändert).
     *
     * @param {object} op { sheet, axis, mode, at, count }
     * @param {object} view Sicht auf das neue Modell (aus SheetDocument._planStructure)
     * @returns {Map} Merker für Rückgängig
     */
    restructure(doc, op, view) {
        const token = new Map()
        try {
            this._restructure(doc, op, view, token)
        } catch (err) {
            this.swapState(token)
            if (err instanceof OfficeError) throw err
            throw new OfficeError('structure_other', 'Die Tabelle lässt sich hier nicht ändern: ' + (err?.message || err))
        }
        this.rewritten = new Map()
        for (const sheet of doc.sheets) {
            for (const cell of sheet.cells.values()) if (cell.f && cell._x) cell._x.f0 = cell.f
        }
        for (const c of view.changes) if (c.cell._x) c.cell._x.f0 = c.cell.f
        return token
    }

    _restructure(doc, op, view, token) {
        const pkg = this.pkg
        const { axis, mode, at, count } = op
        const target = doc.sheets[op.sheet]
        const tpath = this.sheetPaths[op.sheet]
        this._remember(token, tpath)
        const root = pkg.readXml(tpath).documentElement
        const sheetData = kid(root, NS.s, 'sheetData')
        const rowEls = kids(sheetData, NS.s, 'row')
        for (const row of rowEls) {
            if (!row.hasAttribute('r')) throw new OfficeError('structure_other', 'Zeile ohne Nummer')
            for (const c of kids(row, NS.s, 'c')) if (!/^[A-Z]+\d+$/.test(c.getAttribute('r') || '')) throw new OfficeError('structure_other', 'Zelle ohne Adresse')
        }
        const af = kid(root, NS.s, 'autoFilter')
        if (axis === 'col' && af && kids(af, NS.s, 'filterColumn').length) {
            const r = parseRangeName((af.getAttribute('ref') || '').replace(/\$/g, ''))
            if (!r || at <= r.col2) throw new OfficeError('structure_filter', 'Der Autofilter hat Spaltenbedingungen')
        }

        // 1. Zeilen/Zellen verschieben
        if (axis === 'row') {
            for (const row of rowEls) {
                const r = parseInt(row.getAttribute('r'), 10) - 1
                if (r < at) continue
                if (mode === 'delete' && r < at + count) { sheetData.removeChild(row); continue }
                const nr = mode === 'insert' ? r + count : r - count
                row.setAttribute('r', String(nr + 1))
                for (const c of kids(row, NS.s, 'c')) c.setAttribute('r', /^[A-Z]+/.exec(c.getAttribute('r'))[0] + (nr + 1))
            }
        } else {
            for (const row of rowEls) {
                let moved = false
                for (const c of kids(row, NS.s, 'c')) {
                    const m = /^([A-Z]+)(\d+)$/.exec(c.getAttribute('r'))
                    const col = colIndex(m[1])
                    if (col < at) continue
                    moved = true
                    if (mode === 'delete' && col < at + count) { row.removeChild(c); continue }
                    c.setAttribute('r', colName(mode === 'insert' ? col + count : col - count) + m[2])
                }
                if (moved && row.hasAttribute('spans')) {
                    const cols = kids(row, NS.s, 'c').map((c) => colIndex(/^[A-Z]+/.exec(c.getAttribute('r'))[0]))
                    if (cols.length) row.setAttribute('spans', (Math.min(...cols) + 1) + ':' + (Math.max(...cols) + 1))
                    else row.removeAttribute('spans')
                }
            }
        }

        // 2. Formeln der betroffenen Blätter aus dem neuen Modell schreiben (gemeinsame Formeln werden dabei ausgeschrieben)
        for (const si of view.changedSheets) {
            const path = this.sheetPaths[si]
            if (!path) continue
            this._remember(token, path)
            const data = si === op.sheet ? sheetData : kid(pkg.readXml(path).documentElement, NS.s, 'sheetData')
            this._rewriteFormulas(si, data, view)
            pkg.markXmlChanged(path)
        }

        // 3. Blattteile, die an Positionen hängen
        this._restructureParts(doc, root, op, target)
        this._fixDimension(root, sheetData)
        pkg.markXmlChanged(tpath)

        // 4. Bedingte Formatierung, Datenprüfung, Hyperlinks aller Blätter
        for (const sheet of doc.sheets) {
            const path = this.sheetPaths[sheet.index]
            if (!path || !pkg.has(path) || path === tpath) continue
            const text = pkg.readText(path)
            if (!/<conditionalFormatting|<dataValidation|<hyperlink /.test(text)) continue
            this._remember(token, path)
            const other = pkg.readXml(path).documentElement
            if (this._restructureRefs(other, sheet.name, op, target)) pkg.markXmlChanged(path)
        }
        this._restructureRefs(root, target.name, op, target)

        // 5. definierte Namen
        const wb = pkg.readXml(this.wbPath).documentElement
        const defined = kid(wb, NS.s, 'definedNames')
        let namesChanged = false
        for (const el of kids(defined, NS.s, 'definedName')) {
            const r = this._adjust(el.textContent, '', op, target)
            if (r.changed) {
                this._remember(token, this.wbPath)
                while (el.firstChild) el.removeChild(el.firstChild)
                el.appendChild(el.ownerDocument.createTextNode(r.text))
                namesChanged = true
            }
        }
        if (namesChanged) pkg.markXmlChanged(this.wbPath)

        // 6. Berechnungskette nennt Zellen an alten Positionen: Excel baut sie selbst neu auf
        if (pkg.has('xl/calcChain.xml')) {
            this._remember(token, 'xl/calcChain.xml')
            this._remember(token, relsPathOf(this.wbPath))
            this._remember(token, '[Content_Types].xml')
            this.removedFormula = true
            this._dropCalcChain()
        }
    }

    _adjust(formula, own, op, target) {
        try {
            return adjustFormula(formula, { own, target: target.name, op })
        } catch (err) {
            throw new OfficeError('structure_formula', 'Ein Bezug über mehrere Blätter lässt sich nicht sicher anpassen')
        }
    }

    _rewriteFormulas(si, sheetData, view) {
        for (const row of kids(sheetData, NS.s, 'row')) {
            for (const c of kids(row, NS.s, 'c')) {
                const f = kid(c, NS.s, 'f')
                if (!f) continue
                const ft = f.getAttribute('t')
                if (ft === 'dataTable') continue
                const m = /^([A-Z]+)(\d+)$/.exec(c.getAttribute('r'))
                const cell = view.cell(si, parseInt(m[2], 10) - 1, colIndex(m[1]))
                if (!cell || !cell.f) {
                    if (ft === 'shared') throw new OfficeError('structure_other', 'Gemeinsame Formel ohne Gegenstück')
                    continue
                }
                if (ft === 'shared') for (const a of ['t', 'si', 'ref']) f.removeAttribute(a)
                else if (strip(f.textContent) === cell.f) continue
                while (f.firstChild) f.removeChild(f.firstChild)
                f.appendChild(f.ownerDocument.createTextNode(addPrefixes(cell.f)))
            }
        }
    }

    /** Verbund, Spaltenbreiten, Autofilter u. ä. des verschobenen Blatts */
    _restructureParts(doc, root, op, target) {
        const { axis, mode, at, count } = op
        const max = axis === 'row' ? MAX_ROW : MAX_COL
        const xdoc = root.ownerDocument
        const list = (text) => {
            try { return adjustRangeList(text, op) } catch (err) { throw new OfficeError('structure_other', 'Bereich nicht lesbar: ' + text) }
        }
        const merges = kid(root, NS.s, 'mergeCells')
        if (merges) {
            for (const m of kids(merges, NS.s, 'mergeCell')) {
                const t = list(m.getAttribute('ref') || '')
                if (!t || !t.includes(':')) merges.removeChild(m)
                else m.setAttribute('ref', t)
            }
            const left = kids(merges, NS.s, 'mergeCell')
            if (!left.length) root.removeChild(merges)
            else merges.setAttribute('count', String(left.length))
        }
        if (axis === 'col') {
            const cols = kid(root, NS.s, 'cols')
            if (cols) {
                for (const c of kids(cols, NS.s, 'col')) {
                    const lo = parseInt(c.getAttribute('min'), 10) - 1
                    const hi = parseInt(c.getAttribute('max'), 10) - 1
                    let pieces
                    if (mode === 'insert' && lo < at && hi >= at) pieces = [[lo, at - 1], [at + count, hi + count]]
                    else {
                        const span = transformSpan(lo, hi, op, max)
                        pieces = span ? [span] : []
                    }
                    pieces = pieces.map(([a, b]) => [a, Math.min(b, max - 1)]).filter(([a, b]) => a <= b && a < max)
                    const before = c
                    for (const [a, b] of pieces) {
                        const copy = before.cloneNode(true)
                        copy.setAttribute('min', String(a + 1))
                        copy.setAttribute('max', String(b + 1))
                        cols.insertBefore(copy, before)
                    }
                    cols.removeChild(before)
                }
                if (!kids(cols, NS.s, 'col').length) root.removeChild(cols)
            }
        }
        const af = kid(root, NS.s, 'autoFilter')
        const fixRef = (el, name = 'ref') => {
            const t = list(el.getAttribute(name) || '')
            if (!t) return false
            el.setAttribute(name, t)
            return true
        }
        if (af) {
            if (!fixRef(af)) root.removeChild(af)
            else for (const el of Array.from(af.getElementsByTagNameNS(NS.s, '*'))) if (el.hasAttribute('ref') && !/^(?:autoFilter)$/.test(el.localName)) { if (!fixRef(el)) el.parentNode.removeChild(el) }
        }
        const top = kid(root, NS.s, 'sortState')
        if (top && !fixRef(top)) root.removeChild(top)
        const ignored = kid(root, NS.s, 'ignoredErrors')
        if (ignored) {
            for (const e of kids(ignored, NS.s, 'ignoredError')) {
                const t = list(e.getAttribute('sqref') || '')
                if (!t) ignored.removeChild(e)
                else e.setAttribute('sqref', t)
            }
            if (!kids(ignored, NS.s, 'ignoredError').length) root.removeChild(ignored)
        }
        void xdoc
        void doc
        void target
    }

    /** Bedingte Formatierung, Datenprüfung und Hyperlinks eines Blatts; true, wenn etwas geändert wurde */
    _restructureRefs(root, ownName, op, target) {
        const own = ownName.toLowerCase() === target.name.toLowerCase()
        let changed = false
        const list = (text) => {
            try { return adjustRangeList(text, op) } catch (err) { throw new OfficeError('structure_other', 'Bereich nicht lesbar: ' + text) }
        }
        const fix = (el) => {
            const r = this._adjust(el.textContent, ownName, op, target)
            if (!r.changed) return
            while (el.firstChild) el.removeChild(el.firstChild)
            el.appendChild(el.ownerDocument.createTextNode(r.text))
            changed = true
        }
        for (const cf of kids(root, NS.s, 'conditionalFormatting')) {
            for (const rule of kids(cf, NS.s, 'cfRule')) {
                for (const f of kids(rule, NS.s, 'formula')) fix(f)
                for (const cfvo of descendantsOf(rule, 'cfvo')) {
                    if (cfvo.getAttribute('type') === 'formula') {
                        const r = this._adjust(cfvo.getAttribute('val') || '', ownName, op, target)
                        if (r.changed) { cfvo.setAttribute('val', r.text); changed = true }
                    }
                }
            }
            if (own) {
                const t = list(cf.getAttribute('sqref') || '')
                if (t !== (cf.getAttribute('sqref') || '')) changed = true
                if (!t) root.removeChild(cf)
                else cf.setAttribute('sqref', t)
            }
        }
        const dvs = kid(root, NS.s, 'dataValidations')
        if (dvs) {
            for (const dv of kids(dvs, NS.s, 'dataValidation')) {
                for (const name of ['formula1', 'formula2']) { const f = kid(dv, NS.s, name); if (f) fix(f) }
                if (own) {
                    const t = list(dv.getAttribute('sqref') || '')
                    if (t !== (dv.getAttribute('sqref') || '')) changed = true
                    if (!t) dvs.removeChild(dv)
                    else dv.setAttribute('sqref', t)
                }
            }
            if (changed) {
                const left = kids(dvs, NS.s, 'dataValidation')
                if (!left.length) root.removeChild(dvs)
                else dvs.setAttribute('count', String(left.length))
            }
        }
        const links = kid(root, NS.s, 'hyperlinks')
        if (links) {
            for (const h of kids(links, NS.s, 'hyperlink')) {
                if (h.hasAttribute('location')) {
                    const r = this._adjust(h.getAttribute('location'), ownName, op, target)
                    if (r.changed) { h.setAttribute('location', r.text); changed = true }
                }
                if (own) {
                    const t = list(h.getAttribute('ref') || '')
                    if (t !== (h.getAttribute('ref') || '')) changed = true
                    if (!t) links.removeChild(h)
                    else h.setAttribute('ref', t)
                }
            }
            if (changed && !kids(links, NS.s, 'hyperlink').length) root.removeChild(links)
        }
        return changed
    }

    _fixDimension(root, sheetData) {
        const dim = kid(root, NS.s, 'dimension')
        if (!dim) return
        let r1 = Infinity; let c1 = Infinity; let r2 = -1; let c2 = -1
        for (const row of kids(sheetData, NS.s, 'row')) {
            for (const c of kids(row, NS.s, 'c')) {
                const m = /^([A-Z]+)(\d+)$/.exec(c.getAttribute('r') || '')
                if (!m) continue
                const col = colIndex(m[1])
                const rr = parseInt(m[2], 10) - 1
                r1 = Math.min(r1, rr); r2 = Math.max(r2, rr); c1 = Math.min(c1, col); c2 = Math.max(c2, col)
            }
        }
        if (r2 < 0) { dim.setAttribute('ref', 'A1'); return }
        const a = cellName(r1, c1)
        const b = cellName(r2, c2)
        dim.setAttribute('ref', a === b ? a : a + ':' + b)
    }

    // ─── Formate (styles.xml: nur Anhängen) ───

    _applyStyle(doc, el, cell) {
        const x = cell._x
        const baseS = x ? x.sOrig : undefined
        const baseFmt = x ? x.fmtOrig : null
        const want = cell.fmt ?? null
        if (want === baseFmt) {
            if (baseS !== undefined && (baseS !== 0 || el.hasAttribute('s'))) el.setAttribute('s', String(baseS))
            return
        }
        const s = this._styleFor(doc, baseS ?? 0, want)
        if (s != null) el.setAttribute('s', String(s))
    }

    _numFmtId(code) {
        const table = XLSX.SSF.get_table()
        if (!code || code === 'General') return 0
        if (code === shortDateFormat(this.doc.locale)) return 14
        for (const [id, c] of Object.entries(table)) if (c === code && +id !== 14) return +id
        for (const [id, c] of this.customFormats) if (c === code) return id
        // neues Format anhängen
        const root = this.pkg.readXml(this.stylesPath).documentElement
        let fmts = kid(root, NS.s, 'numFmts')
        const xdoc = root.ownerDocument
        if (!fmts) {
            fmts = xdoc.createElementNS(NS.s, 'numFmts')
            root.insertBefore(fmts, root.firstChild)
        }
        const id = Math.max(163, ...this.customFormats.keys()) + 1
        const nf = xdoc.createElementNS(NS.s, 'numFmt')
        nf.setAttribute('numFmtId', String(id))
        nf.setAttribute('formatCode', code)
        fmts.appendChild(nf)
        fmts.setAttribute('count', String(kids(fmts, NS.s, 'numFmt').length))
        this.customFormats.set(id, code)
        return id
    }

    /** Index eines Zellformats, das wie base aussieht, aber den Zahlenformatcode hat (hängt bei Bedarf an) */
    _styleFor(doc, base, code) {
        if (!this.stylesPath) return null
        const cacheKey = base + '|' + code
        if (this.xfCache.has(cacheKey)) return this.xfCache.get(cacheKey)
        const root = this.pkg.readXml(this.stylesPath).documentElement
        const xfs = kid(root, NS.s, 'cellXfs')
        if (!xfs) return null
        const list = kids(xfs, NS.s, 'xf')
        const source = list[base] || list[0]
        const id = this._numFmtId(code)
        const copy = source ? source.cloneNode(true) : root.ownerDocument.createElementNS(NS.s, 'xf')
        copy.setAttribute('numFmtId', String(id))
        copy.setAttribute('applyNumberFormat', '1')
        xfs.appendChild(copy)
        xfs.setAttribute('count', String(list.length + 1))
        this.pkg.markXmlChanged(this.stylesPath)
        this.xfCache.set(cacheKey, list.length)
        return list.length
    }

    // ─── Arbeitsmappe ───

    _setFullCalcOnLoad() {
        const pkg = this.pkg
        const root = pkg.readXml(this.wbPath).documentElement
        let calc = kid(root, NS.s, 'calcPr')
        if (calc && calc.getAttribute('fullCalcOnLoad') === '1') return
        if (!calc) {
            calc = root.ownerDocument.createElementNS(NS.s, 'calcPr')
            let anchor = null
            for (const name of ['definedNames', 'externalReferences', 'functionGroups', 'sheets']) {
                anchor = kid(root, NS.s, name)
                if (anchor) break
            }
            if (anchor) anchor.parentNode.insertBefore(calc, anchor.nextSibling)
            else root.appendChild(calc)
        }
        calc.setAttribute('fullCalcOnLoad', '1')
        pkg.markXmlChanged(this.wbPath)
    }

    /** Die Berechnungskette nennt Zellen mit Formel; verlorene Formeln würden Excel zur Reparatur bewegen — Excel baut sie selbst neu auf */
    _dropCalcChain() {
        const pkg = this.pkg
        if (!pkg.has('xl/calcChain.xml')) return
        pkg.remove('xl/calcChain.xml')
        const relsPath = relsPathOf(this.wbPath)
        if (pkg.has(relsPath)) {
            const rels = pkg.readXml(relsPath).documentElement
            for (const r of kids(rels, NS.rel, 'Relationship')) if (/\/calcChain$/.test(r.getAttribute('Type') || '')) rels.removeChild(r)
            pkg.markXmlChanged(relsPath)
        }
        if (pkg.has('[Content_Types].xml')) {
            const ct = pkg.readXml('[Content_Types].xml').documentElement
            for (const o of kids(ct, NS.ct, 'Override')) if (o.getAttribute('PartName') === '/xl/calcChain.xml') ct.removeChild(o)
            pkg.markXmlChanged('[Content_Types].xml')
        }
        this.removedFormula = false
    }
}
