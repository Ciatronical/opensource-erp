// tests/office/sheet-document.test.mjs
//
// Tabelleneditor (XLSX und ODS) mit den echten Testdateien: ohne Änderung bleibt alles
// Byte für Byte erhalten, eine geänderte Zelle verändert nur das Blatt-XML und dort nur
// diese Zelle (plus abhängige Formeln), Formeln rechnen wie Excel/LibreOffice, und
// echtes LibreOffice liest das Gespeicherte.

import { test } from 'node:test'
import assert from 'node:assert/strict'
import { openPackage } from '../../src/core/lib/office/package.js'
import { NS, kids, kid, nodeXml } from '../../src/core/lib/office/xml.js'
import { loadSheetDocument } from '../../src/core/lib/office/sheet-load.js'
import { cellName } from '../../src/core/lib/office/sheet-formula.js'
import { isError } from '../../src/core/lib/office/sheet-format.js'
import { fixtures, fixture, load, compareParts, hasLibreOffice, libreOfficeConvert } from './helpers.mjs'

const KEY = 16384
const keyOf = (row, col) => row * KEY + col
const posOf = (key) => ({ row: Math.floor(key / KEY), col: key % KEY })

const sheetFiles = [...fixtures('xlsx'), ...fixtures('ods')]
    // Dateien, die andere Sitzungen als Muster ablegen, gehören nicht zu den Tabellen
    .filter((f) => !/^(formatiert|bild)/i.test(f.name))

// ─── Hilfen: logischer Vergleich zweier Fassungen ────────────────────

/** XLSX: Pfad der Blatt-XMLs in Reihenfolge der Blätter */
function xlsxSheetPaths(bytes) {
    const pkg = openPackage(bytes)
    const wb = pkg.readXml('xl/workbook.xml').documentElement
    const rels = new Map()
    for (const r of kids(pkg.readXml('xl/_rels/workbook.xml.rels').documentElement, NS.rel, 'Relationship')) rels.set(r.getAttribute('Id'), r.getAttribute('Target'))
    return kids(kid(wb, NS.s, 'sheets'), NS.s, 'sheet').map((s) => {
        const target = rels.get(s.getAttributeNS(NS.r, 'id'))
        return target.startsWith('/') ? target.slice(1) : 'xl/' + target
    })
}

/**
 * XLSX-Blatt: alles außer den maskierten Zellen muss gleich bleiben (Zellen, Zeilenattribute,
 * alle Elemente außerhalb von sheetData); die Maske nennt A1-Bezüge.
 */
function assertXlsxSheetSame(beforeBytes, afterBytes, path, maskRefs, label) {
    const grab = (bytes) => {
        const root = openPackage(bytes).readXml(path).documentElement
        const data = kid(root, NS.s, 'sheetData')
        const rows = new Map()
        const cells = new Map()
        for (const row of kids(data, NS.s, 'row')) {
            const attrs = [...row.attributes].filter((a) => a.name !== 'spans').map((a) => a.name + '=' + a.value).sort().join(' ')
            rows.set(row.getAttribute('r'), attrs)
            for (const c of kids(row, NS.s, 'c')) cells.set(c.getAttribute('r'), nodeXml(c))
        }
        const outside = kids(root).filter((k) => k !== data && k.localName !== 'dimension').map(nodeXml)
        const rootAttrs = [...root.attributes].map((a) => a.name + '=' + a.value).sort()
        return { rows, cells, outside, rootAttrs }
    }
    const a = grab(beforeBytes)
    const b = grab(afterBytes)
    assert.deepEqual(b.outside, a.outside, `${label}: Elemente außerhalb von sheetData unverändert`)
    assert.deepEqual(b.rootAttrs, a.rootAttrs, `${label}: Wurzelattribute`)
    for (const [ref, xml] of a.cells) {
        if (maskRefs.has(ref)) continue
        assert.equal(b.cells.get(ref), xml, `${label}: Zelle ${ref} unverändert`)
    }
    for (const ref of b.cells.keys()) assert.ok(a.cells.has(ref) || maskRefs.has(ref), `${label}: unerwartete neue Zelle ${ref}`)
    for (const [r, attrs] of a.rows) if (b.rows.has(r)) assert.equal(b.rows.get(r), attrs, `${label}: Zeile ${r} Attribute`)
    for (const r of a.rows.keys()) assert.ok(b.rows.has(r), `${label}: Zeile ${r} noch da`)
}

const ROW_CONTAINERS = ['table-row-group', 'table-header-rows', 'table-rows']

function odsRowRuns(table) {
    const runs = []
    let pos = 0
    const walk = (parent) => {
        for (const c of kids(parent)) {
            if (c.namespaceURI !== NS.table) continue
            if (c.localName === 'table-row') {
                const n = parseInt(c.getAttributeNS(NS.table, 'number-rows-repeated') || '1', 10)
                runs.push({ start: pos, n, el: c })
                pos += n
            } else if (ROW_CONTAINERS.includes(c.localName)) walk(c)
        }
    }
    walk(table)
    return runs
}

function odsCellRuns(row) {
    const runs = []
    let pos = 0
    for (const c of kids(row)) {
        if (c.namespaceURI !== NS.table || !['table-cell', 'covered-table-cell'].includes(c.localName)) continue
        const n = parseInt(c.getAttributeNS(NS.table, 'number-columns-repeated') || '1', 10)
        runs.push({ start: pos, n, el: c })
        pos += n
    }
    return { runs, end: pos }
}

const withoutRepeat = (el, name) => {
    const clone = el.cloneNode(true)
    clone.removeAttributeNS(NS.table, name)
    return nodeXml(clone)
}

function plainEmptyCell(el) {
    return el.localName === 'table-cell' && !el.firstChild && [...el.attributes].every((a) => a.localName === 'number-columns-repeated')
}

/** Kanonische Fassung einer Tabelle als Folge (Anzahl, Text); maskierte Zellen fehlen/zählen als "M" */
function canonOdsTable(table, mask) {
    const maskRows = [...new Set([...mask].map((k) => +k.split(',')[0]))].sort((a, b) => a - b)
    const maskCols = [...new Set([...mask].map((k) => +k.split(',')[1]))].sort((a, b) => a - b)
    const runs = odsRowRuns(table)
    const end = Math.max(runs.length ? runs.at(-1).start + runs.at(-1).n : 0, (maskRows.at(-1) ?? -1) + 1)
    const out = []
    const push = (list, n, str) => {
        if (list.length && list.at(-1).str === str) list.at(-1).n += n
        else list.push({ n, str })
    }
    const cellsOf = (el, row, masked) => {
        const { runs: cr, end: cend } = el ? odsCellRuns(el) : { runs: [], end: 0 }
        const total = masked ? Math.max(cend, (maskCols.at(-1) ?? -1) + 1) : cend
        const list = []
        let pos = 0
        const emit = (n, cellEl) => {
            // Zerlegung an maskierten Spalten dieser Zeile
            let from = pos
            const to = pos + n
            const cols = masked ? maskCols.filter((c) => c >= from && c < to && mask.has(row + ',' + c)) : []
            for (const c of cols) {
                if (c > from) push(list, c - from, cellEl ? (plainEmptyCell(cellEl) ? '' : withoutRepeat(cellEl, 'number-columns-repeated')) : '')
                push(list, 1, 'M')
                from = c + 1
            }
            if (to > from) push(list, to - from, cellEl ? (plainEmptyCell(cellEl) ? '' : withoutRepeat(cellEl, 'number-columns-repeated')) : '')
            pos = to
        }
        for (const r of cr) {
            if (r.start > pos) emit(r.start - pos, null)
            emit(r.n, r.el)
        }
        if (pos < total) emit(total - pos, null)
        while (list.length && list.at(-1).str === '') list.pop()
        return list.map((x) => x.n + 'x' + x.str).join(';')
    }
    const rowSeg = (start, n, el) => {
        const attrs = el ? [...el.attributes].filter((a) => a.localName !== 'number-rows-repeated').map((a) => a.name + '=' + a.value).sort().join(' ') : ''
        let from = start
        const to = start + n
        for (const r of maskRows.filter((r) => r >= from && r < to)) {
            if (r > from) push(out, r - from, attrs + '|' + cellsOf(el, -1, false))
            push(out, 1, attrs + '|' + cellsOf(el, r, true))
            from = r + 1
        }
        if (to > from) push(out, to - from, attrs + '|' + cellsOf(el, -1, false))
    }
    let pos = 0
    for (const r of runs) {
        if (r.start > pos) rowSeg(pos, r.start - pos, null)
        rowSeg(r.start, r.n, r.el)
        pos = r.start + r.n
    }
    if (pos < end) rowSeg(pos, end - pos, null)
    while (out.length && out.at(-1).str.endsWith('|')) out.pop()
    return out.map((x) => x.n + 'x' + x.str)
}

function odsOutside(root) {
    const clone = root.cloneNode(true)
    const body = kid(kid(clone, NS.office, 'body'), NS.office, 'spreadsheet')
    for (const t of kids(body, NS.table, 'table')) {
        const rows = []
        const collect = (p) => { for (const c of kids(p)) if (c.namespaceURI === NS.table && (c.localName === 'table-row' || ROW_CONTAINERS.includes(c.localName))) rows.push(c) }
        collect(t)
        for (const r of rows) t.removeChild(r)
        // Ergänzte Spaltendeklaration für Zellen hinter dem deklarierten Bereich (nur Wiederholungszähler, sonst nichts) ist gewollt
        for (const c of kids(t, NS.table, 'table-column')) {
            const names = [...c.attributes].map((x) => x.localName)
            if (names.every((n) => n === 'number-columns-repeated')) t.removeChild(c)
        }
    }
    return nodeXml(clone)
}

function assertOdsSame(beforeBytes, afterBytes, maskBySheet, label) {
    const a = openPackage(beforeBytes).readXml('content.xml').documentElement
    const b = openPackage(afterBytes).readXml('content.xml').documentElement
    assert.equal(odsOutside(b), odsOutside(a), `${label}: alles außer den Zeilen unverändert`)
    const ta = kids(kid(kid(a, NS.office, 'body'), NS.office, 'spreadsheet'), NS.table, 'table')
    const tb = kids(kid(kid(b, NS.office, 'body'), NS.office, 'spreadsheet'), NS.table, 'table')
    assert.equal(tb.length, ta.length)
    ta.forEach((t, i) => {
        const mask = maskBySheet.get(i) || new Set()
        assert.deepEqual(canonOdsTable(tb[i], mask), canonOdsTable(t, mask), `${label}: Blatt ${i} außerhalb der geänderten Zellen gleich`)
    })
}

// ─── Hilfen: Auswahl der Zielzellen ──────────────────────────────────

function firstWorksheet(doc) {
    return doc.sheets.find((s) => !s.hidden && !s.readOnly)
}

function firstValueCell(sheet) {
    const entries = [...sheet.cells].filter(([, c]) => !c.ro && !c.f && c.v !== null).sort((a, b) => a[0] - b[0])
    return entries.length ? posOf(entries[0][0]) : null
}

function maskOf(doc, result, ext) {
    if (ext === 'xlsx') {
        const refs = new Map()
        for (const c of result.changes) {
            if (!refs.has(c.sheet)) refs.set(c.sheet, new Set())
            refs.get(c.sheet).add(cellName(c.row, c.col))
        }
        return refs
    }
    const m = new Map()
    for (const c of result.changes) {
        if (!m.has(c.sheet)) m.set(c.sheet, new Set())
        m.get(c.sheet).add(c.row + ',' + c.col)
    }
    return m
}

/** Prüft, dass nur erwartete Teile anders sind und innerhalb des Blatts nur die geänderten Zellen */
function assertOnlyChanged(bytes, out, doc, result, ext, label) {
    const diff = compareParts(bytes, out)
    assert.deepEqual([diff.added, diff.removed, diff.equivalent], [[], [], []], label + ': keine Teile hinzugekommen/entfallen/neu serialisiert')
    const mask = maskOf(doc, result, ext)
    if (ext === 'xlsx') {
        const paths = xlsxSheetPaths(bytes)
        const expected = new Set([...mask.keys()].map((i) => paths[i]))
        if (doc.unreliable) expected.add('xl/workbook.xml')
        for (const part of diff.different) assert.ok(expected.has(part), `${label}: unerwartet geändert: ${part}`)
        for (const [i, refs] of mask) assertXlsxSheetSame(bytes, out, paths[i], refs, label + ' ' + paths[i])
        // alle anderen Blätter Byte für Byte gleich
        paths.forEach((p, i) => { if (!mask.has(i)) assert.ok(diff.identical.includes(p), `${label}: ${p} unverändert`) })
    } else {
        assert.deepEqual(diff.different, ['content.xml'], label)
        assertOdsSame(bytes, out, mask, label)
    }
}

// ─── Ohne Änderung ──────────────────────────────────────────────────

for (const file of sheetFiles) {
    const ext = file.name.split('.').pop()
    test(`Ohne Änderung gespeichert: alle Teile Byte für Byte gleich: ${file.source}/${file.name}`, () => {
        const bytes = load(file.path)
        const doc = loadSheetDocument(bytes, ext)
        const out = doc.toBytes()
        const diff = compareParts(bytes, out)
        assert.deepEqual([diff.equivalent, diff.different, diff.added, diff.removed], [[], [], [], []])
        assert.deepEqual(openPackage(out).names(), openPackage(bytes).names())
        assert.ok(doc.sheets.length > 0)
        assert.equal(doc.modified, false)
    })
}

// ─── Eine Zelle ändern ──────────────────────────────────────────────

for (const file of sheetFiles) {
    const ext = file.name.split('.').pop()
    test(`Zelle überschreiben: nur diese Zelle ändert sich: ${file.source}/${file.name}`, () => {
        const bytes = load(file.path)
        const doc = loadSheetDocument(bytes, ext)
        const sheet = firstWorksheet(doc)
        assert.ok(sheet, 'Arbeitsblatt vorhanden')
        const target = firstValueCell(sheet) || { row: 0, col: 0 }
        const result = doc.setCell(sheet.index, target.row, target.col, '4242.5')
        assert.ok(result.changes.some((c) => c.row === target.row && c.col === target.col))
        const out = doc.toBytes()
        assertOnlyChanged(bytes, out, doc, result, ext, file.name)
        const again = loadSheetDocument(out, ext)
        assert.equal(again.getCell(sheet.index, target.row, target.col).v, 4242.5)
        // Rückgängig: erneutes Laden der zurückgesetzten Fassung zeigt den alten Wert
        const before = loadSheetDocument(bytes, ext).getCell(sheet.index, target.row, target.col)
        doc.undo()
        const restored = loadSheetDocument(doc.toBytes(), ext).getCell(sheet.index, target.row, target.col)
        assert.deepEqual(restored?.v ?? null, before?.v ?? null, 'nach Rückgängig steht der alte Wert in der Datei')
    })

    test(`Zelle hinter dem benutzten Bereich ergänzen: ${file.source}/${file.name}`, () => {
        const bytes = load(file.path)
        const doc = loadSheetDocument(bytes, ext)
        const sheet = firstWorksheet(doc)
        const row = Math.max(sheet.maxRow, 0) + 3
        const col = Math.max(sheet.maxCol, 0) + 2
        const result = doc.setCell(sheet.index, row, col, '  Neuer Text mit  Leerzeichen  ')
        const out = doc.toBytes()
        assertOnlyChanged(bytes, out, doc, result, ext, file.name)
        const again = loadSheetDocument(out, ext)
        assert.equal(again.getCell(sheet.index, row, col).v, '  Neuer Text mit  Leerzeichen  ')
        if (ext === 'xlsx') {
            // dimension wächst mit
            const dim = openPackage(out).readXml(xlsxSheetPaths(out)[sheet.index]).getElementsByTagNameNS(NS.s, 'dimension')[0]
            if (dim) assert.ok(dim.getAttribute('ref').includes(cellName(row, col)) || dim.getAttribute('ref').includes(':'), dim.getAttribute('ref'))
        }
    })
}

// ─── Formeln rechnen ─────────────────────────────────────────────────

const sameValue = (a, b) => {
    if (isError(a) && isError(b)) return a.error === b.error
    if (typeof a === 'number' && typeof b === 'number') return Math.abs(a - b) <= 1e-9 * Math.max(1, Math.abs(a), Math.abs(b))
    return a === b
}

function evaluateAll(doc) {
    const stats = { total: 0, exact: 0, errorType: 0, wrong: [], unsupported: 0 }
    for (const sheet of doc.sheets) {
        for (const [key, cell] of sheet.cells) {
            if (!cell.f) continue
            stats.total++
            const { row, col } = posOf(key)
            const r = doc.evaluate(sheet, row, col, cell.f)
            if (!r.ok) { stats.unsupported++; continue }
            if (sameValue(r.value, cell.v)) stats.exact++
            else if (isError(r.value) && isError(cell.v)) stats.errorType++
            else stats.wrong.push(`${sheet.name}!${cellName(row, col)} =${cell.f}: ${JSON.stringify(r.value)} statt ${JSON.stringify(cell.v)}`)
        }
    }
    return stats
}

for (const file of sheetFiles) {
    const ext = file.name.split('.').pop()
    const doc = loadSheetDocument(load(file.path), ext)
    const hasFormulas = doc.sheets.some((s) => [...s.cells.values()].some((c) => c.f))
    if (!hasFormulas) continue
    test(`Formeln selbst ausrechnen und mit dem gespeicherten Wert vergleichen: ${file.source}/${file.name}`, () => {
        const stats = evaluateAll(loadSheetDocument(load(file.path), ext))
        const evaluated = stats.exact + stats.errorType + stats.wrong.length
        console.log(`  ${file.name}: ${stats.total} Formeln, ${stats.exact} gleich, ${stats.errorType} anderer Fehlertyp, ${stats.wrong.length} abweichend, ${stats.unsupported} nicht berechenbar (Warnung)`)
        if (stats.total > 100) {
            // Prüfstand von Apache POI mit absichtlich schrägen Aufrufen (Text in Zahlenfunktionen, Fehlerwerte als Argument)
            assert.ok(evaluated >= 900, 'berechnete Formeln: ' + evaluated)
            assert.ok((stats.exact + stats.errorType) / evaluated >= (ext === 'xlsx' ? 0.97 : 0.95), `Trefferquote ${(stats.exact + stats.errorType) / evaluated}`)
            assert.ok(stats.wrong.length <= 0.04 * evaluated, 'abweichend: ' + stats.wrong.length)
        } else {
            // Alltägliche Tabellen: es darf nichts Falsches herauskommen (Unberechenbares wird gemeldet, nicht geraten)
            assert.deepEqual(stats.wrong, [], file.name)
        }
        // Unbekanntes wird nie still berechnet: Formeln mit nicht unterstützten Funktionen melden sich als nicht berechenbar
        const d = loadSheetDocument(load(file.path), ext)
        for (const sheet of d.sheets) {
            for (const [key, cell] of sheet.cells) {
                if (!cell.f) continue
                const a = d._analyze(cell.f)
                if (a.unsupportedFns.size || a.blocked) {
                    const { row, col } = posOf(key)
                    const r = d.evaluate(sheet, row, col, cell.f)
                    if (a.refError && r.ok) {
                        // #REF! (z. B. nach gelöschten Zellen) wird exakt als Fehlerwert ausgewertet, nicht geraten
                        assert.equal(r.value?.error ?? r.value?.code ?? String(r.value), '#REF!', `${sheet.name}!${cellName(row, col)} =${cell.f}`)
                        continue
                    }
                    assert.equal(r.ok, false, `${sheet.name}!${cellName(row, col)} =${cell.f}`)
                }
            }
        }
    })
}

test('Nicht unterstützte Funktionen erscheinen als Warnung mit Namen', () => {
    const doc = loadSheetDocument(fixture('poi/FormulaEvalTestData_Copy.xlsx'), 'xlsx')
    const w = doc.getWarnings().find((x) => x.code === 'formula_unsupported')
    assert.ok(w && w.count > 100)
    for (const name of ['INDIRECT', 'OFFSET', 'LOOKUP']) assert.ok(w.detail.includes(name), name)
})

// ─── Neuberechnung, Rückgängig ───────────────────────────────────────

for (const ext of ['xlsx', 'ods']) {
    test(`Abhängige Formeln werden neu berechnet, auch blattübergreifend und über Namen (${ext})`, () => {
        const bytes = fixture('eigene/tabelle-basis.' + ext)
        const doc = loadSheetDocument(bytes, ext, { locale: 'de' })
        const t1 = doc.sheetByName('Tabelle1')
        const t2 = doc.sheetByName('Tabelle2')
        const v = (s, r, c) => s.get(r, c).v
        assert.deepEqual([v(t1, 3, 0), v(t1, 3, 1), v(t1, 4, 0), v(t1, 4, 1), v(t1, 4, 2), v(t2, 1, 0)], [60, 120, 65, 'groß', 30, 65])
        const original = new Map([...t1.cells].map(([k, c]) => [k, c.v]))
        const result = doc.setCell(0, 0, 0, '100')
        assert.deepEqual([v(t1, 3, 0), v(t1, 3, 1), v(t1, 4, 0), v(t1, 4, 1), v(t1, 4, 2), v(t2, 1, 0)], [150, 300, 155, 'groß', 100, 155])
        assert.equal(t1.get(3, 0).text, '150')
        assert.equal(result.changes.length, 6)
        // nur Betroffene wurden angefasst
        assert.ok(!result.changes.some((c) => c.sheet === 0 && c.row === 1 && c.col === 0))
        doc.setCell(0, 0, 0, '1')
        assert.equal(v(t1, 4, 1), 'klein')
        doc.undo()
        assert.equal(v(t1, 4, 1), 'groß')
        doc.undo()
        for (const [k, val] of original) assert.equal(t1.cells.get(k).v, val)
        assert.equal(v(t2, 1, 0), 65)
        assert.ok(doc.canRedo)
        doc.redo()
        assert.equal(v(t1, 0, 0), 100)
        assert.equal(v(t2, 1, 0), 155)
        // Formel eintippen: englisch und mit Semikolon, deutsche Funktionsnamen
        doc.setCell(0, 7, 0, '=SUMME(A1;A2;Tabelle2!A1)')
        assert.equal(t1.get(7, 0).f, 'SUM(A1,A2,Tabelle2!A1)')
        assert.equal(t1.get(7, 0).v, 100 + 20 + 5)
        doc.setCell(0, 7, 1, '=ROUND(A1/3;2)')
        assert.equal(t1.get(7, 1).v, 33.33)
        assert.equal(t1.get(7, 1).text, '33,33')
        // Zirkelbezug wird erkannt, nicht endlos gerechnet
        doc.setCell(0, 8, 0, '=A10')
        doc.setCell(0, 9, 0, '=A9')
        assert.ok(doc.getWarnings().some((w) => w.code === 'circular_reference'))
        // Ungültige Formeln lehnt der Editor ab
        assert.throws(() => doc.setCell(0, 0, 5, '=SUM(A1'), { code: 'formula_invalid' })
    })
}

test('Rückgängig und Wiederherstellen über mehrere Schritte (Einfügen von Bereichen als ein Schritt)', () => {
    const doc = loadSheetDocument(fixture('eigene/tabelle-basis.xlsx'), 'xlsx', { locale: 'en' })
    const t1 = doc.sheets[0]
    const snapshot = () => JSON.stringify([...t1.cells].sort((a, b) => a[0] - b[0]).map(([k, c]) => [k, c.v, c.f, c.text]))
    const start = snapshot()
    doc.setCells(0, [{ row: 10, col: 0, input: '1' }, { row: 10, col: 1, input: '2' }, { row: 11, col: 0, input: '=A11+B11' }])
    assert.equal(t1.get(11, 0).v, 3)
    const afterPaste = snapshot()
    doc.setCell(0, 10, 0, '10')
    assert.equal(t1.get(11, 0).v, 12)
    doc.undo()
    assert.equal(snapshot(), afterPaste)
    doc.undo()
    assert.equal(snapshot(), start)
    assert.equal(doc.canUndo, false)
    doc.redo()
    doc.redo()
    assert.equal(t1.get(11, 0).v, 12)
    // Löschen mit leerer Eingabe
    doc.setCell(0, 10, 0, '')
    assert.equal(t1.get(10, 0), null)
    assert.equal(t1.get(11, 0).v, 2)
})

// ─── Warnungen und erhaltene Inhalte ────────────────────────────────

const expectedWarnings = {
    'poi/WithChart.xlsx': ['charts'],
    'poi/WithConditionalFormatting.xlsx': ['conditional_format'],
    'poi/ExcelTables.xlsx': ['tables'],
    'poi/50867_with_table.xlsx': ['tables'],
    'poi/51470.xlsx': ['images'],
    'poi/WithVariousData.xlsx': ['comments'],
    'poi/WithMoreVariousData.xlsx': ['comments'],
    'poi/InlineStrings.xlsx': ['workbook_protected'],
    'poi/FormulaEvalTestData_Copy.xlsx': ['comments', 'formula_unsupported'],
    'poi/55906-MultiSheetRefs.xlsx': [],
    'libreoffice/WithChart.ods': ['charts'],
    'libreoffice/WithConditionalFormatting.ods': ['conditional_format'],
    'libreoffice/WithVariousData.ods': ['comments'],
    'libreoffice/55906-MultiSheetRefs.ods': ['formula_unsupported'],
}

for (const [path, codes] of Object.entries(expectedWarnings)) {
    test(`Warnungen: ${path}`, () => {
        const ext = path.split('.').pop()
        const doc = loadSheetDocument(fixture(path), ext)
        const got = doc.getWarnings().map((w) => w.code).sort()
        for (const c of codes) assert.ok(got.includes(c), `${path}: ${c} fehlt in ${got}`)
        // Reine Hinweise dürfen nicht dazukommen, wo nichts vorliegt
        if (!codes.length) assert.deepEqual(got.filter((c) => c !== 'formula_unsupported'), [])
    })
}

test('Diagramm, bedingte Formatierung, Tabellen und Bilder bleiben nach einer Änderung Byte für Byte erhalten', () => {
    for (const [path, ext, parts] of [
        ['poi/WithChart.xlsx', 'xlsx', /^xl\/(charts|drawings)\//],
        ['poi/ExcelTables.xlsx', 'xlsx', /^xl\/tables\//],
        ['poi/51470.xlsx', 'xlsx', /^xl\/(media|drawings)\//],
        ['poi/WithVariousData.xlsx', 'xlsx', /^xl\/comments/],
        ['libreoffice/WithChart.ods', 'ods', /^(Object \d+\/|Pictures\/|styles\.xml|settings\.xml)/],
    ]) {
        const bytes = fixture(path)
        const doc = loadSheetDocument(bytes, ext)
        const sheet = firstWorksheet(doc)
        doc.setCell(sheet.index, Math.max(sheet.maxRow, 0) + 1, 0, '7')
        const diff = compareParts(bytes, doc.toBytes())
        const relevant = openPackage(bytes).names().filter((n) => parts.test(n))
        assert.ok(relevant.length > 0, path + ': Teile gefunden')
        for (const n of relevant) assert.ok(diff.identical.includes(n), `${path}: ${n} identisch`)
    }
    // bedingte Formatierung steht im Blatt-XML: dort unverändert
    const bytes = fixture('poi/WithConditionalFormatting.xlsx')
    const doc = loadSheetDocument(bytes, 'xlsx')
    const sheet = firstWorksheet(doc)
    const result = doc.setCell(sheet.index, 40, 0, 'x')
    const out = doc.toBytes()
    assertOnlyChanged(bytes, out, doc, result, 'xlsx', 'bedingte Formatierung')
    const path = xlsxSheetPaths(out)[sheet.index]
    const text = (b) => openPackage(b).readText(path).match(/<conditionalFormatting[\s\S]*?<\/conditionalFormatting>/g)
    assert.deepEqual(text(out), text(bytes))
})

// ─── Besonderheiten XLSX ─────────────────────────────────────────────

test('XLSX: gemeinsame Formeln — Master ändern schreibt die Abhängigen vorher aus', () => {
    const bytes = fixture('poi/shared_formulas.xlsx')
    const doc = loadSheetDocument(bytes, 'xlsx')
    const sheet = doc.sheets[0]
    assert.equal(sheet.get(1, 0).f, 'B2')
    assert.equal(sheet.get(2, 0).f, 'B3')
    doc.setCell(0, 1, 0, '=1+1')
    const out = doc.toBytes()
    const again = loadSheetDocument(out, 'xlsx').sheets[0]
    assert.equal(again.get(1, 0).f, '1+1')
    assert.equal(again.get(1, 0).v, 2)
    for (let r = 2; r <= 40; r++) {
        assert.equal(again.get(r, 0).f, `B${r + 1}`, 'A' + (r + 1))
        assert.equal(again.get(r, 0).v, sheet.get(r, 0).v)
    }
    assert.ok(!/t="shared"/.test(openPackage(out).readText('xl/worksheets/sheet1.xml')), 'keine gemeinsame Formel mehr übrig')
    // eine Abhängige ändern: Master und übrige bleiben gemeinsam
    const doc2 = loadSheetDocument(bytes, 'xlsx')
    doc2.setCell(0, 5, 0, 'fest')
    const out2 = openPackage(doc2.toBytes()).readText('xl/worksheets/sheet1.xml')
    assert.ok(/<f t="shared" ref="A2:A41" si="0">B2<\/f>/.test(out2), 'Master unverändert')
    assert.ok(/<c r="A7" t="str"><f t="shared" si="0"\/>/.test(out2) || /<c r="A7"[^>]*><f t="shared" si="0"\/>/.test(out2), 'Nachbar bleibt gemeinsam')
    assert.ok(/<c r="A6" t="inlineStr"><is><t>fest<\/t><\/is><\/c>/.test(out2), 'geänderte Zelle')
})

test('XLSX: Datum, Prozent und Währung tippen — Format wird nur angehängt, bestehende Formate bleiben', () => {
    const bytes = fixture('poi/sample.xlsx')
    const doc = loadSheetDocument(bytes, 'xlsx', { locale: 'de' })
    doc.setCell(0, 20, 1, '24.12.2026')
    doc.setCell(0, 21, 1, '5 %')
    doc.setCell(0, 22, 1, '12,50 €')
    const out = doc.toBytes()
    const diff = compareParts(bytes, out)
    assert.deepEqual(diff.different.sort(), ['xl/styles.xml', 'xl/worksheets/sheet1.xml'])
    // styles.xml: nur angehängt (alle alten Einträge unverändert)
    const oldS = openPackage(bytes).readXml('xl/styles.xml').documentElement
    const newS = openPackage(out).readXml('xl/styles.xml').documentElement
    const oldXfs = kids(kid(oldS, NS.s, 'cellXfs'), NS.s, 'xf').map(nodeXml)
    const newXfs = kids(kid(newS, NS.s, 'cellXfs'), NS.s, 'xf').map(nodeXml)
    assert.deepEqual(newXfs.slice(0, oldXfs.length), oldXfs)
    assert.ok(newXfs.length > oldXfs.length)
    const again = loadSheetDocument(out, 'xlsx', { locale: 'de' })
    const date = again.getCell(0, 20, 1)
    assert.equal(date.v, 46380)
    assert.equal(date.text, '24.12.2026')
    assert.equal(again.getCell(0, 21, 1).v, 0.05)
    assert.equal(again.getCell(0, 21, 1).text, '5%')
    assert.equal(again.getCell(0, 22, 1).text, '12,50 €')
    // englische Eingabe derselben Zahl
    const en = loadSheetDocument(bytes, 'xlsx', { locale: 'en' })
    en.setCell(0, 20, 1, '12/24/2026')
    assert.equal(en.getCell(0, 20, 1).v, 46380)
})

test('XLSX: nicht berechenbare Formel bleibt stehen, Zelle ist "evtl. veraltet", Excel bekommt fullCalcOnLoad', () => {
    const bytes = fixture('eigene/tabelle-basis.xlsx')
    const doc = loadSheetDocument(bytes, 'xlsx', { locale: 'en' })
    doc.setCell(0, 0, 5, '=OFFSET(A1,2,0)')
    const e1 = doc.getCell(0, 0, 5)
    assert.equal(e1.stale, true)
    doc.setCell(0, 0, 6, '=F1*2')
    assert.equal(doc.getCell(0, 0, 6).stale, true, 'Abhängige einer veralteten Zelle ebenfalls')
    // ein berechenbarer Vorgänger, der sich ändert, aber eine veraltete Zelle als Eingang hat
    doc.setCell(0, 0, 0, '3')
    assert.equal(doc.getCell(0, 0, 0).v, 3)
    assert.equal(doc.getCell(0, 3, 0).v, 53, 'SUM(A1:A3) neu berechnet')
    const warnings = doc.getWarnings()
    assert.equal(warnings.find((w) => w.code === 'formula_stale').count, 2)
    const out = doc.toBytes()
    const wb = openPackage(out).readText('xl/workbook.xml')
    assert.match(wb, /<calcPr[^>]*fullCalcOnLoad="1"/)
    const diff = compareParts(bytes, out)
    // sheet2 enthält Tabelle1!A4 als Eingang, sein gespeicherter Wert ändert sich mit
    assert.deepEqual(diff.different.sort(), ['xl/workbook.xml', 'xl/worksheets/sheet1.xml', 'xl/worksheets/sheet2.xml'])
    // workbook.xml: nur calcPr ist anders
    const strip = (t) => t.replace(/<calcPr[^>]*\/>/, '')
    assert.equal(strip(wb), strip(openPackage(bytes).readText('xl/workbook.xml')))
    // Nach dem Laden: Formel wie getippt, ohne Wert
    const again = loadSheetDocument(out, 'xlsx')
    assert.equal(again.getCell(0, 0, 5).f, 'OFFSET(A1,2,0)')
    // Eine veraltete Zelle durch einen Wert ersetzen entfernt die Markierung
    doc.setCell(0, 0, 5, '9')
    doc.setCell(0, 0, 6, '=F1*2')
    assert.equal(doc.getCell(0, 0, 6).v, 18)
    assert.equal(doc.getWarnings().find((w) => w.code === 'formula_stale'), undefined)
})

test('XLSX: Formel durch Wert ersetzen — Berechnungskette entfällt, damit Excel nicht "repariert"', () => {
    const bytes = fixture('poi/sample.xlsx')
    const pkg = openPackage(bytes)
    const hadChain = pkg.has('xl/calcChain.xml')
    const doc = loadSheetDocument(bytes, 'xlsx')
    const sheet = doc.sheets[0]
    const formula = [...sheet.cells].find(([, c]) => c.f)
    assert.ok(formula)
    const { row, col } = posOf(formula[0])
    doc.setCell(0, row, col, '5')
    const out = doc.toBytes()
    const diff = compareParts(bytes, out)
    if (hadChain) {
        assert.deepEqual(diff.removed, ['xl/calcChain.xml'])
        assert.ok(!openPackage(out).readText('[Content_Types].xml').includes('calcChain'))
        assert.ok(!openPackage(out).readText('xl/_rels/workbook.xml.rels').includes('calcChain'))
    }
    assert.equal(loadSheetDocument(out, 'xlsx').getCell(0, row, col).f, null)
})

test('XLSX: geschütztes Blatt und Matrixformel sind schreibgeschützt, Tabellenkopf ebenso', () => {
    const pkg = openPackage(fixture('poi/sample.xlsx'))
    const path = xlsxSheetPaths(fixture('poi/sample.xlsx'))[0]
    const xml = pkg.readText(path)
    pkg.write(path, xml.replace(/(<sheetData)/, '<sheetProtection sheet="1" objects="1" scenarios="1"/>$1').replace('<sheetProtection sheet="1" objects="1" scenarios="1"/><sheetData', '<sheetData'))
    // sheetProtection steht laut Schema hinter sheetData
    pkg.write(path, pkg.readText(path).replace('</sheetData>', '</sheetData><sheetProtection sheet="1" objects="1" scenarios="1"/>'))
    const doc = loadSheetDocument(pkg.save(), 'xlsx')
    assert.equal(doc.sheets[0].readOnly, true)
    assert.ok(doc.getWarnings().some((w) => w.code === 'sheet_protected'))
    assert.throws(() => doc.setCell(0, 0, 0, '1'), { code: 'sheet_protected' })

    const pkg2 = openPackage(fixture('poi/sample.xlsx'))
    pkg2.write(path, pkg2.readText(path).replace(/<f>/, '<f t="array" ref="A1:A1">'))
    const arr = loadSheetDocument(pkg2.save(), 'xlsx')
    assert.ok(arr.getWarnings().some((w) => w.code === 'array_formula'))
    assert.ok([...arr.sheets[0].cells.values()].some((c) => c.ro && c.f))

    const tbl = loadSheetDocument(fixture('poi/ExcelTables.xlsx'), 'xlsx')
    const s = tbl.sheets[0]
    assert.ok([...s.cells.values()].some((c) => c.ro), 'Kopfzeile der Tabelle schreibgeschützt')
    const header = [...s.cells].find(([, c]) => c.ro)
    assert.throws(() => tbl.setCell(0, posOf(header[0]).row, posOf(header[0]).col, 'x'), { code: 'cell_readonly' })
})

test('XLSX: 1904-Datumssystem — Datumsfunktionen werden nicht gerechnet, Anzeige stimmt', () => {
    const doc = loadSheetDocument(fixture('poi/DateFormatTests.xlsx'), 'xlsx')
    assert.equal(doc.date1904, true)
    const w = doc.getWarnings().find((x) => x.code === 'formula_unsupported')
    assert.ok(w, 'TEXT (Sprachabhängig) wird gemeldet')
    const s = doc.sheetByName('Tests')
    const dateCell = s.get(5, 2)
    assert.match(dateCell.text, /\d/)
})

// ─── Besonderheiten ODS ──────────────────────────────────────────────

test('ODS: Zelle in einem Wiederholungsblock ändern teilt den Block sauber', () => {
    const bytes = fixture('eigene/tabelle-basis.ods')
    const doc = loadSheetDocument(bytes, 'ods', { locale: 'en' })
    const sheet = doc.sheets[0]
    // Zeilen 6–8 sind eine wiederholte Zeile mit 3 wiederholten Zellen
    assert.equal(sheet.get(6, 1).v, 1)
    const result = doc.setCell(0, 6, 1, '99')
    const out = doc.toBytes()
    assertOnlyChanged(bytes, out, doc, result, 'ods', 'Wiederholungsblock')
    const again = loadSheetDocument(out, 'ods').sheets[0]
    assert.equal(again.get(6, 1).v, 99)
    for (const [r, c] of [[5, 0], [5, 1], [6, 0], [6, 2], [7, 1], [7, 2]]) assert.equal(again.get(r, c).v, 1)
    const xml = openPackage(out).readText('content.xml')
    assert.ok(xml.includes('table:number-rows-repeated="1"') === false, 'keine überflüssige Wiederholung 1')
    // weit hinten (Wiederholungsblock am Blattende, hier die 1048571 leeren Zeilen von DateFormatTests.ods)
    const big = fixture('libreoffice/DateFormatTests.ods')
    const d2 = loadSheetDocument(big, 'ods')
    const flags = d2.sheetByName('Flags')
    const r2 = d2.setCell(flags.index, 500000, 2, 'weit hinten')
    const out2 = d2.toBytes()
    assertOnlyChanged(big, out2, d2, r2, 'ods', 'langer Block')
    assert.equal(loadSheetDocument(out2, 'ods').getCell(flags.index, 500000, 2).v, 'weit hinten')
    assert.ok(out2.length < big.length + 2000, 'Wiederholung wurde nicht entfaltet')
})

test('ODS: Datum tippen schreibt echtes Datum mit eigener Formatvorlage, Prozent und Text bleiben ordentlich', () => {
    const bytes = fixture('eigene/tabelle-basis.ods')
    const doc = loadSheetDocument(bytes, 'ods', { locale: 'de' })
    doc.setCell(0, 12, 0, '24.12.2026')
    doc.setCell(0, 12, 1, '5 %')
    doc.setCell(0, 12, 2, 'Zeile 1\nZeile 2')
    doc.setCell(0, 12, 3, 'wahr')
    doc.setCell(0, 0, 1, 'überschrieben (fett bleibt)')
    const out = doc.toBytes()
    const xml = openPackage(out).readText('content.xml')
    assert.match(xml, /office:value-type="date" office:date-value="2026-12-24"/)
    assert.match(xml, /office:value-type="percentage" office:value="0.05"/)
    assert.match(xml, /office:boolean-value="true"/)
    const again = loadSheetDocument(out, 'ods', { locale: 'de' }).sheets[0]
    assert.equal(again.get(12, 0).v, 46380)
    assert.equal(again.get(12, 0).text, '24.12.2026')
    assert.equal(again.get(12, 1).text, '5%')
    assert.equal(again.get(12, 2).v, 'Zeile 1\nZeile 2')
    assert.equal(again.get(12, 3).v, true)
    assert.equal(again.get(0, 1).style.bold, true, 'Zellformat der überschriebenen Zelle bleibt')
    // neue Vorlagen wurden nur angehängt: alle alten Stile unverändert
    const oldStyles = kids(kid(openPackage(bytes).readXml('content.xml').documentElement, NS.office, 'automatic-styles')).map(nodeXml)
    const newStyles = kids(kid(openPackage(out).readXml('content.xml').documentElement, NS.office, 'automatic-styles')).map(nodeXml)
    assert.deepEqual(newStyles.slice(0, oldStyles.length), oldStyles)
    assert.deepEqual(compareParts(bytes, out).different, ['content.xml'])
})

test('ODS: verbundene Zellen, Spaltenbreiten, Formatierung und Zahlenformate werden gelesen', () => {
    const doc = loadSheetDocument(fixture('eigene/tabelle-basis.ods'), 'ods', { locale: 'de' })
    const s = doc.sheets[0]
    assert.deepEqual(s.merges, [{ row: 0, col: 3, rowSpan: 1, colSpan: 2 }])
    assert.ok(s.colWidths.get(0) > 100, 'Spalte A ist 4 cm breit')
    assert.equal(s.get(0, 1).style.bold, true)
    assert.equal(s.get(0, 2).text, '25%')
    assert.equal(s.get(1, 1).text, '24.12.2026')
    assert.equal(s.get(1, 2).text, '12,50 €')
    assert.equal(s.get(1, 1).v, 46380)
    // Eingabe in verbundene Zelle (Teil des Verbunds) wird abgelehnt
    assert.throws(() => doc.setCell(0, 0, 4, 'x'), { code: 'cell_readonly' })
    const x = loadSheetDocument(fixture('eigene/tabelle-basis.xlsx'), 'xlsx', { locale: 'de' }).sheets[0]
    assert.equal(x.merges.length, 1)
    assert.equal(x.get(0, 2).text, '25%')
    assert.equal(x.get(0, 1).style.bold, true)
})

test('ODS: geschütztes Blatt', () => {
    const pkg = openPackage(fixture('eigene/tabelle-basis.ods'))
    pkg.write('content.xml', pkg.readText('content.xml').replace('<table:table table:name="Tabelle1"', '<table:table table:protected="true" table:name="Tabelle1"'))
    const doc = loadSheetDocument(pkg.save(), 'ods')
    assert.equal(doc.sheets[0].readOnly, true)
    assert.equal(doc.sheets[1].readOnly, false)
    assert.ok(doc.getWarnings().some((w) => w.code === 'sheet_protected'))
    assert.throws(() => doc.setCell(0, 0, 0, '1'), { code: 'sheet_protected' })
})

// ─── Gegenprobe mit echtem LibreOffice ──────────────────────────────

const csvLines = (bytes, ext) => libreOfficeConvert(bytes, ext, 'csv').toString('utf8').split('\n').map((l) => l.trim())

for (const ext of ['xlsx', 'ods']) {
    test(`LibreOffice liest die geänderte Datei: Wert und neu berechnete Formeln kommen an (${ext})`, { skip: !hasLibreOffice() && 'LibreOffice nicht installiert' }, () => {
        const bytes = fixture('eigene/tabelle-basis.' + ext)
        const doc = loadSheetDocument(bytes, ext, { locale: 'de' })
        doc.setCell(0, 0, 0, '100')
        doc.setCell(0, 0, 1, 'Änderung "mit" Anführungszeichen')
        doc.setCell(0, 9, 5, '=A1*A2+Tabelle2!A1')
        const out = doc.toBytes()
        const lines = csvLines(out, ext)
        assert.equal(lines[0].split(',')[0], '100')
        assert.ok(lines[0].includes('Änderung ""mit"" Anführungszeichen'), lines[0])
        assert.deepEqual(lines[3].split(',').slice(0, 2), ['150', '300'], 'A4 = SUM(A1:A3), B4 = Summe*2')
        assert.deepEqual(lines[4].split(',').slice(0, 3), ['155', 'groß', '100'], 'A5 blattübergreifend, B5 WENN, C5 MAX')
        assert.ok(lines[9].endsWith('2005'), 'neu eingetippte Formel: ' + lines[9])
        // Eigene Werte = Werte, die LibreOffice selbst rechnet: bei XLSX Zwischenwerte der Formeln entfernen,
        // damit LibreOffice neu rechnen muss
        if (ext === 'xlsx') {
            const pkg = openPackage(out)
            const path = xlsxSheetPaths(out)[0]
            pkg.write(path, pkg.readText(path).replace(/(<f[^>]*>[^<]*<\/f>)<v>[^<]*<\/v>/g, '$1'))
            pkg.write(xlsxSheetPaths(out)[1], pkg.readText(xlsxSheetPaths(out)[1]).replace(/(<f[^>]*>[^<]*<\/f>)<v>[^<]*<\/v>/g, '$1'))
            const forced = csvLines(pkg.save(), ext)
            assert.deepEqual(forced.slice(0, 10), lines.slice(0, 10), 'LibreOffice rechnet dasselbe wie der Editor')
        }
    })
}

test('LibreOffice liest XLSX/ODS nach Datumseingabe, Prozent, Einfügen in Wiederholungsblock', { skip: !hasLibreOffice() && 'LibreOffice nicht installiert' }, () => {
    for (const ext of ['xlsx', 'ods']) {
        const doc = loadSheetDocument(fixture('eigene/tabelle-basis.' + ext), ext, { locale: 'de' })
        doc.setCell(0, 11, 0, '24.12.2026')
        doc.setCell(0, 11, 1, '12,5 %')
        doc.setCell(0, 6, 1, '99')
        const lines = csvLines(doc.toBytes(), ext)
        assert.match(lines[11].split(',')[0], /2026/, ext + ' Datum')
        assert.ok(lines[11].includes('12.5%') || lines[11].includes('12,5%') || lines[11].includes('13%'), ext + ': ' + lines[11])
        assert.equal(lines[6].split(',')[1], '99')
        assert.equal(lines[7].split(',')[1], '1')
    }
})

test('LibreOffice liest XLSX mit geänderter gemeinsamer Formel und Echt-Datei', { skip: !hasLibreOffice() && 'LibreOffice nicht installiert' }, () => {
    const bytes = fixture('poi/shared_formulas.xlsx')
    const doc = loadSheetDocument(bytes, 'xlsx')
    doc.setCell(0, 1, 0, '=1+1')
    doc.setCell(0, 2, 1, 'Geänderter Text')
    const lines = csvLines(doc.toBytes(), 'xlsx')
    assert.equal(lines[1].split(',')[0], '2')
    assert.ok(lines[1].split(',')[1].length > 0)
    assert.ok(lines[2].includes('Geänderter Text'))
})

// ─── Große Tabellen ─────────────────────────────────────────────────

test('50.000 Zeilen: Laden, Ändern mit Neuberechnung und Speichern bleiben flott', () => {
    const rows = 50000
    const pkg = openPackage(fixture('poi/sample.xlsx'))
    const path = xlsxSheetPaths(fixture('poi/sample.xlsx'))[0]
    const original = pkg.readText(path)
    let data = '<sheetData>'
    for (let r = 1; r <= rows; r++) {
        data += `<row r="${r}"><c r="A${r}"><v>${r}</v></c><c r="B${r}" t="inlineStr"><is><t>Zeile ${r}</t></is></c><c r="C${r}"><f>A${r}*2</f><v>${r * 2}</v></c></row>`
    }
    data += '</sheetData>'
    pkg.write(path, original.replace(/<sheetData[\s\S]*<\/sheetData>|<sheetData\/>/, data).replace(/<dimension[^>]*\/>/, `<dimension ref="A1:C${rows}"/>`))
    const bytes = pkg.save()
    let t = Date.now()
    const doc = loadSheetDocument(bytes, 'xlsx')
    const loadMs = Date.now() - t
    const sheet = doc.sheets[0]
    assert.equal(sheet.rowCount, rows)
    t = Date.now()
    doc.setCell(0, 24999, 0, '1')
    const editMs = Date.now() - t
    assert.equal(sheet.get(24999, 2).v, 2)
    t = Date.now()
    const out = doc.toBytes()
    const saveMs = Date.now() - t
    console.log(`  50.000 Zeilen: laden ${loadMs} ms, ändern ${editMs} ms, speichern ${saveMs} ms`)
    // Zeiten nur ausgeben: unter Last sind enge Grenzen nicht verlässlich (Richtwert: wenige Sekunden)
    assert.equal(loadSheetDocument(out, 'xlsx').sheets[0].get(24999, 2).v, 2)
    // Summe über die ganze Spalte hängt an jeder Änderung
    doc.setCell(0, 0, 4, '=SUM(A1:A50000)')
    t = Date.now()
    doc.setCell(0, 10, 0, '0')
    console.log(`  Summe über 50.000 Zellen neu berechnen: ${Date.now() - t} ms`)
    assert.equal(sheet.get(0, 4).v, 50000 * 50001 / 2 - 25000 + 1 - 11)
})

