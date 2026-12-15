// tests/office/sheet-structure.test.mjs
//
// Zeilen und Spalten einfügen und löschen im Tabelleneditor (XLSX und ODS) mit den echten
// Testdateien: Inhalte stehen danach an den verschobenen Positionen, Formelbezüge ziehen mit
// (auch blattübergreifend, absolute, Bereiche, Namen, gemeinsame Formeln, #REF!), Rückgängig
// stellt die Datei Teil für Teil wieder her, Unsicheres (Pivot, Tabellenobjekt, Diagramm,
// Matrixformel, Schutz …) wird abgelehnt statt beschädigt, und echtes LibreOffice liest das
// Gespeicherte und rechnet dasselbe.

import { test } from 'node:test'
import assert from 'node:assert/strict'
import { openPackage, OfficeError } from '../../src/core/lib/office/package.js'
import { loadSheetDocument } from '../../src/core/lib/office/sheet-load.js'
import { isError } from '../../src/core/lib/office/sheet-format.js'
import { fixtures, fixture, load, compareParts, hasLibreOffice, libreOfficeConvert } from './helpers.mjs'

const KEY = 16384

const files = [...fixtures('xlsx'), ...fixtures('ods')].filter((f) => !/^(formatiert|bild|praesentation)/i.test(f.name))

/** Die vier Vorgänge; "map" bildet einen alten Index auf den neuen ab (null = gelöscht) */
const OPS = [
    { name: 'Zeile einfügen', fn: 'insertRows', axis: 'row', mode: 'insert', at: 1, count: 1 },
    { name: 'Zeilen löschen', fn: 'deleteRows', axis: 'row', mode: 'delete', at: 1, count: 2 },
    { name: 'Spalte einfügen', fn: 'insertCols', axis: 'col', mode: 'insert', at: 1, count: 1 },
    { name: 'Spalte löschen', fn: 'deleteCols', axis: 'col', mode: 'delete', at: 1, count: 1 },
]

const mapIndex = (op, i) => {
    if (op.mode === 'insert') return i >= op.at ? i + op.count : i
    if (i >= op.at && i < op.at + op.count) return null
    return i >= op.at + op.count ? i - op.count : i
}

const posOf = (key) => ({ row: Math.floor(key / KEY), col: key % KEY })
const extOf = (f) => f.name.split('.').pop()

/** Stand aller Zellen mit Inhalt: "Blatt|Zeile|Spalte" → { v, f } */
function grid(doc) {
    const out = new Map()
    for (const s of doc.sheets) {
        for (const [key, c] of s.cells) {
            if (c.v === null && !c.f) continue
            const { row, col } = posOf(key)
            out.set(`${s.index}|${row}|${col}`, { v: c.v, f: c.f, stale: c.stale })
        }
    }
    return out
}

const sameV = (a, b) => {
    if (isError(a) && isError(b)) return a.error === b.error
    if (typeof a === 'number' && typeof b === 'number') return Math.abs(a - b) <= 1e-9 * Math.max(1, Math.abs(a), Math.abs(b))
    return a === b
}

const firstEditable = (doc) => doc.sheets.findIndex((s) => !s.readOnly)

function allIdentical(bytesA, bytesB) {
    const diff = compareParts(bytesA, bytesB)
    return diff.different.length === 0 && diff.added.length === 0 && diff.removed.length === 0 && diff.equivalent.length === 0
}

// ─── Alle Testdateien, alle vier Vorgänge ────────────────────────────

const outcomes = { applied: 0, rejected: 0 }

for (const file of files) {
    const ext = extOf(file)
    for (const op of OPS) {
        test(`${op.name}: ${file.source}/${file.name}`, () => {
            const bytes = load(file.path)
            const doc = loadSheetDocument(bytes, ext, { locale: 'en' })
            const si = firstEditable(doc)
            if (si < 0) return
            const before = grid(doc)
            const sheet = doc.sheets[si]
            const mergesBefore = sheet.merges.map((m) => ({ ...m }))
            let result
            try {
                result = doc[op.fn](si, op.at, op.count)
            } catch (err) {
                // Abgelehnt: ein klarer Code, Datei und Modell bleiben unberührt
                assert.ok(err instanceof OfficeError, String(err))
                assert.match(err.code, /^(structure_[a-z_]+|sheet_protected)$/, `${err.code}: ${err.message}`)
                assert.deepEqual([...grid(doc)], [...before], 'Modell unverändert')
                assert.ok(allIdentical(bytes, doc.toBytes()), 'Datei unverändert')
                assert.equal(doc.canUndo, false, 'kein Rückgängig-Schritt')
                outcomes.rejected++
                return
            }
            outcomes.applied++
            assert.deepEqual(result.structure, { axis: op.axis, mode: op.mode, at: op.at, count: op.count })
            const after = grid(doc)
            // 1. Zellen ohne Formel stehen an den verschobenen Positionen
            let expected = 0
            for (const [k, cell] of before) {
                const [s, row, col] = k.split('|').map(Number)
                if (s !== si || cell.f) continue
                const idx = mapIndex(op, op.axis === 'row' ? row : col)
                if (idx === null) continue
                expected++
                const nk = op.axis === 'row' ? `${s}|${idx}|${col}` : `${s}|${row}|${idx}`
                assert.ok(after.has(nk), `${k} → ${nk} fehlt`)
                assert.ok(sameV(after.get(nk).v, cell.v), `${k} → ${nk}: ${JSON.stringify(after.get(nk).v)} statt ${JSON.stringify(cell.v)}`)
            }
            // 2. andere Blätter unverändert (Werte ohne Formel)
            for (const [k, cell] of before) {
                const [s] = k.split('|').map(Number)
                if (s === si || cell.f) continue
                assert.ok(after.has(k) && sameV(after.get(k).v, cell.v), `Blatt ${s}: ${k} unverändert`)
            }
            // 3. nichts Neues ohne Formel (eingefügte Zeilen/Spalten sind leer)
            let plain = 0
            for (const [k, cell] of after) { const [s] = k.split('|').map(Number); if (s === si && !cell.f) plain++ }
            assert.equal(plain, expected, 'Anzahl der Werte ohne Formel')
            // 4. Verbunde ziehen mit (nur Einfügen, beim Löschen kann ein Verbund schrumpfen)
            if (op.mode === 'insert') {
                for (const m of mergesBefore) {
                    const lo = op.axis === 'row' ? m.row : m.col
                    const n = op.axis === 'row' ? m.rowSpan : m.colSpan
                    const nlo = mapIndex(op, lo)
                    const nn = n + (lo < op.at && op.at <= lo + n - 1 ? op.count : 0)
                    const found = sheet.merges.find((x) => (op.axis === 'row' ? x.row === nlo && x.col === m.col && x.rowSpan === nn : x.col === nlo && x.row === m.row && x.colSpan === nn))
                    assert.ok(found, 'Verbund ' + JSON.stringify(m))
                }
            }
            // 5. Einfügen ändert keinen Formelwert (nur Zellen, die die Zeile/Spalte selbst lesen: ROW, COLUMN …)
            if (op.mode === 'insert') {
                for (const [k, cell] of before) {
                    const [s, row, col] = k.split('|').map(Number)
                    if (s !== si || !cell.f || cell.stale || /\b(ROW|COLUMN|CELL|OFFSET|INDIRECT|ADDRESS)\s*\(/i.test(cell.f)) continue
                    const idx = mapIndex(op, op.axis === 'row' ? row : col)
                    const nk = op.axis === 'row' ? `${s}|${idx}|${col}` : `${s}|${row}|${idx}`
                    const now = after.get(nk)
                    assert.ok(now?.f, `${nk}: Formel fehlt`)
                    if (!now.stale) assert.ok(sameV(now.v, cell.v), `${nk} ${now.f}: ${JSON.stringify(now.v)} statt ${JSON.stringify(cell.v)}`)
                }
            }
            // Speichern und neu laden: dasselbe Modell
            const out = doc.toBytes()
            const again = loadSheetDocument(out, ext, { locale: 'en' })
            const reloaded = grid(again)
            assert.equal(reloaded.size, after.size, 'Zellenzahl nach dem Neuladen')
            for (const [k, cell] of after) {
                const r = reloaded.get(k)
                assert.ok(r, `${k} nach dem Neuladen`)
                assert.equal(r.f, cell.f, `${k} Formel nach dem Neuladen`)
                if (!cell.stale) assert.ok(sameV(r.v, cell.v), `${k}: ${JSON.stringify(r.v)} statt ${JSON.stringify(cell.v)}`)
            }
            const reSheet = again.sheets[si]
            assert.deepEqual(reSheet.merges, sheet.merges, 'Verbunde nach dem Neuladen')
            // Rückgängig: die Datei ist Teil für Teil wie vorher; Wiederholen: wie nachher
            const undone = doc.undo()
            assert.deepEqual(undone.structure, result.structure)
            assert.deepEqual([...grid(doc)], [...before], 'Modell nach Rückgängig')
            assert.ok(allIdentical(bytes, doc.toBytes()), 'Datei nach Rückgängig unverändert')
            doc.redo()
            assert.deepEqual([...grid(doc)].map(([k, c]) => [k, c.f]), [...after].map(([k, c]) => [k, c.f]), 'Modell nach Wiederholen')
            const again2 = doc.toBytes()
            assert.ok(compareParts(out, again2).different.length === 0, 'Datei nach Wiederholen wie zuvor gespeichert')
        })
    }
}

test('Von den Testdateien lassen sich die meisten verschieben, der Rest wird abgelehnt', () => {
    assert.ok(outcomes.applied >= 60, 'verschoben: ' + outcomes.applied)
    assert.ok(outcomes.rejected >= 20, 'abgelehnt: ' + outcomes.rejected)
})

// ─── Hilfen für die Einzelfälle ──────────────────────────────────────

const csvOf = (doc, si, r, c) => doc.getCell(si, r, c)

const set = (doc, si, cells) => { for (const [r, c, input] of cells) doc.setCell(si, r, c, input) }

/** Formeln in Tabelle1 (Spalte G) und Tabelle2 setzen, nicht gespeichert: so greift auch das Ausschreiben offener Änderungen */
function withFormulas(ext) {
    const doc = loadSheetDocument(fixture('eigene/tabelle-basis.' + ext), ext, { locale: 'en' })
    set(doc, 0, [
        [0, 6, '=A1+A2'], [1, 6, '=$A$2+A$3'], [2, 6, '=SUM(A1:A3)'], [3, 6, '=SUM(A2:A3)'],
        [4, 6, '=Tabelle2!A1+Tabelle2!A2'], [5, 6, '=Summe'], [6, 6, '=SUM($A$1:$A$4)'],
    ])
    set(doc, 1, [[2, 0, '=Tabelle1!A2+Tabelle1!$A$3'], [3, 0, '=SUM(Tabelle1!A1:A3)'], [4, 0, '=A1+A2']])
    return doc
}

const formulasOf = (doc, si, cells) => cells.map(([r, c]) => doc.getCell(si, r, c)?.f ?? null)

const bothFormats = ['xlsx', 'ods']

// ─── Formelbezüge ────────────────────────────────────────────────────

for (const ext of bothFormats) {
    test(`Formeln: Zeile einfügen verschiebt Bezüge, Bereiche wachsen, Namen ziehen mit (${ext})`, () => {
        const doc = withFormulas(ext)
        doc.insertRows(0, 1, 1)
        assert.deepEqual(formulasOf(doc, 0, [[0, 6], [2, 6], [3, 6], [4, 6], [5, 6], [6, 6], [7, 6]]), [
            'A1+A3', '$A$3+A$4', 'SUM(A1:A4)', 'SUM(A3:A4)', 'Tabelle2!A1+Tabelle2!A2', 'Summe', 'SUM($A$1:$A$5)',
        ])
        assert.deepEqual(formulasOf(doc, 1, [[2, 0], [3, 0], [4, 0]]), ['Tabelle1!A3+Tabelle1!$A$4', 'SUM(Tabelle1!A1:A4)', 'A1+A2'])
        assert.equal(doc.names.get('SUMME').row1, 4, 'Name zeigt jetzt auf A5')
        // Werte bleiben, weil nur eine leere Zeile dazukam
        assert.equal(doc.getCell(0, 0, 6).v, 30)
        assert.equal(doc.getCell(0, 3, 6).v, 60)
        assert.equal(doc.getCell(1, 3, 0).v, 60)
        // gespeichert und neu geladen
        const again = loadSheetDocument(doc.toBytes(), ext, { locale: 'en' })
        assert.deepEqual(formulasOf(again, 0, [[0, 6], [2, 6], [3, 6], [6, 6]]), ['A1+A3', '$A$3+A$4', 'SUM(A1:A4)', 'Summe'])
        assert.equal(again.names.get('SUMME').row1, 4)
    })

    test(`Formeln: Zeile löschen verkleinert Bereiche, gelöschte Bezüge werden #REF! (${ext})`, () => {
        const doc = withFormulas(ext)
        doc.deleteRows(0, 1, 1)
        // G2 stand in der gelöschten Zeile; die übrigen rücken auf
        assert.deepEqual(formulasOf(doc, 0, [[0, 6], [1, 6], [2, 6], [3, 6], [4, 6], [5, 6]]), [
            'A1+#REF!', 'SUM(A1:A2)', 'SUM(A2:A2)', 'Tabelle2!A1+Tabelle2!A2', 'Summe', 'SUM($A$1:$A$3)',
        ])
        assert.deepEqual(formulasOf(doc, 1, [[2, 0], [3, 0]]), ['#REF!+Tabelle1!$A$2', 'SUM(Tabelle1!A1:A2)'])
        assert.deepEqual(doc.getCell(0, 0, 6).v, { error: '#REF!' })
        assert.deepEqual(doc.getCell(1, 2, 0).v, { error: '#REF!' })
        assert.equal(doc.getCell(0, 1, 6).v, 40, 'SUM(A1:A2) = 10 + 30')
        assert.equal(doc.getCell(1, 3, 0).v, 40)
        assert.equal(doc.names.get('SUMME').row1, 2)
        const again = loadSheetDocument(doc.toBytes(), ext, { locale: 'en' })
        assert.deepEqual(formulasOf(again, 0, [[0, 6], [1, 6]]), ['A1+#REF!', 'SUM(A1:A2)'])
        assert.deepEqual(again.getCell(0, 0, 6).v, { error: '#REF!' })
        // Rückgängig stellt Formeln und Werte wieder her
        doc.undo()
        assert.deepEqual(formulasOf(doc, 0, [[0, 6], [1, 6], [2, 6]]), ['A1+A2', '$A$2+A$3', 'SUM(A1:A3)'])
        assert.equal(doc.getCell(0, 0, 6).v, 30)
    })

    test(`Formeln: Spalte einfügen und löschen (${ext})`, () => {
        const ins = withFormulas(ext)
        ins.insertCols(0, 0, 1)
        assert.deepEqual(formulasOf(ins, 0, [[0, 7], [1, 7], [2, 7], [3, 7], [4, 7], [5, 7], [6, 7]]), [
            'B1+B2', '$B$2+B$3', 'SUM(B1:B3)', 'SUM(B2:B3)', 'Tabelle2!A1+Tabelle2!A2', 'Summe', 'SUM($B$1:$B$4)',
        ])
        assert.deepEqual(formulasOf(ins, 1, [[2, 0], [3, 0], [4, 0]]), ['Tabelle1!B2+Tabelle1!$B$3', 'SUM(Tabelle1!B1:B3)', 'A1+A2'])
        assert.equal(ins.names.get('SUMME').col1, 1)
        assert.equal(ins.getCell(0, 2, 7).v, 60)
        const del = withFormulas(ext)
        del.deleteCols(0, 0, 1)
        assert.deepEqual(formulasOf(del, 0, [[0, 5], [1, 5], [2, 5], [3, 5], [4, 5], [6, 5]]), [
            '#REF!+#REF!', '#REF!+#REF!', 'SUM(#REF!)', 'SUM(#REF!)', 'Tabelle2!A1+Tabelle2!A2', 'SUM(#REF!)',
        ])
        assert.deepEqual(del.getCell(0, 2, 5).v, { error: '#REF!' })
        assert.deepEqual(del.getCell(1, 3, 0).v, { error: '#REF!' })
        assert.equal(del.names.get('SUMME').complex, true, 'Name ohne Ziel')
        // Spalte ganz rechts löschen ändert keinen Bezug
        const other = withFormulas(ext)
        other.deleteCols(0, 10, 1)
        assert.deepEqual(formulasOf(other, 0, [[0, 6], [2, 6]]), ['A1+A2', 'SUM(A1:A3)'])
    })

    test(`Formeln: eine Änderung in einem anderen Blatt verschiebt nur Bezüge auf dieses Blatt (${ext})`, () => {
        const doc = withFormulas(ext)
        doc.insertRows(1, 0, 1)
        // Tabelle2: A1 → A2; Tabelle1 verweist mit Tabelle2!A1 und A2 auf A2 und A3
        assert.deepEqual(formulasOf(doc, 0, [[4, 6]]), ['Tabelle2!A2+Tabelle2!A3'])
        assert.deepEqual(formulasOf(doc, 1, [[3, 0], [4, 0], [5, 0]]), ['Tabelle1!A2+Tabelle1!$A$3', 'SUM(Tabelle1!A1:A3)', 'A2+A3'])
        assert.equal(doc.getCell(0, 4, 0).f, 'A4+Tabelle2!A2', 'A5 in Tabelle1 verweist mit Tabelle2!A1 → A2')
    })
}

test('Formeln: gemeinsame Formeln werden beim Verschieben ausgeschrieben und stimmen danach Zeile für Zeile', () => {
    for (const [ext, path] of [['xlsx', 'poi/shared_formulas.xlsx'], ['ods', 'libreoffice/shared_formulas.ods']]) {
        const bytes = fixture(path)
        for (const [fn, at, count] of [['insertRows', 10, 2], ['deleteRows', 10, 3]]) {
            const doc = loadSheetDocument(bytes, ext)
            doc[fn](0, at, count)
            const check = (d, label) => {
                let n = 0
                for (const [key, c] of d.sheets[0].cells) {
                    const row = Math.floor(key / KEY)
                    const col = key % KEY
                    if (col !== 0 || !c.f) continue
                    n++
                    assert.equal(c.f, 'B' + (row + 1), `${ext} ${fn} ${label}: A${row + 1}`)
                    assert.equal(c.v, d.sheets[0].get(row, 1).v, `${ext} ${fn} ${label}: Wert A${row + 1}`)
                }
                assert.ok(n > 30, 'Formeln: ' + n)
            }
            check(doc, 'im Modell')
            check(loadSheetDocument(doc.toBytes(), ext), 'neu geladen')
        }
    }
})

test('Formeln: Spalte vor gemeinsamen Formeln löschen macht aus allen #REF!', () => {
    const doc = loadSheetDocument(fixture('poi/shared_formulas.xlsx'), 'xlsx')
    doc.deleteCols(0, 1, 1)
    let n = 0
    for (const c of doc.sheets[0].cells.values()) {
        if (!c.f) continue
        n++
        assert.equal(c.f, '#REF!')
        assert.deepEqual(c.v, { error: '#REF!' })
    }
    assert.ok(n > 30)
    const again = loadSheetDocument(doc.toBytes(), 'xlsx')
    assert.equal([...again.sheets[0].cells.values()].filter((c) => c.f === '#REF!').length, n)
})

test('Formeln: Mehrblatt-Bezüge (3D) werden abgelehnt statt falsch angepasst', () => {
    for (const [ext, path] of [['xlsx', 'poi/55906-MultiSheetRefs.xlsx'], ['ods', 'libreoffice/55906-MultiSheetRefs.ods']]) {
        const bytes = fixture(path)
        const doc = loadSheetDocument(bytes, ext)
        assert.throws(() => doc.insertRows(0, 1, 1), { code: 'structure_formula' })
        assert.ok(allIdentical(bytes, doc.toBytes()))
    }
})

// ─── XLSX: alles, was an Positionen hängt, zieht mit ────────────────

function feature(bytes) {
    const pkg = openPackage(bytes)
    const path = 'xl/worksheets/sheet1.xml'
    let x = pkg.readText(path)
    x = x.replace(/<cols>[\s\S]*?<\/cols>/, '<cols><col min="1" max="1" width="20.43" customWidth="1"/><col min="2" max="4" width="15" customWidth="1"/><col min="6" max="6" width="9" customWidth="1"/></cols>')
    x = x.replace('<mergeCells', '<autoFilter ref="A1:C5"/><mergeCells')
    const tail = '<conditionalFormatting sqref="A1:A3 C1:C3"><cfRule type="cellIs" priority="1" operator="greaterThan"><formula>$A$1</formula></cfRule></conditionalFormatting>'
        + '<dataValidations count="1"><dataValidation type="list" allowBlank="1" sqref="B2:B6"><formula1>$A$1:$A$3</formula1></dataValidation></dataValidations>'
        + '<hyperlinks><hyperlink ref="B3" location="Tabelle2!A1"/><hyperlink ref="A6" location="Tabelle1!A2:A3"/></hyperlinks>'
    assert.ok(x.includes('<pageMargins'))
    x = x.replace('<pageMargins', tail + '<pageMargins')
    pkg.write(path, x)
    let wb = pkg.readText('xl/workbook.xml')
    wb = wb.replace('<definedNames>', '<definedNames><definedName name="_xlnm.Print_Area" localSheetId="0">Tabelle1!$A$1:$E$8</definedName><definedName name="Bereiche">Tabelle1!$A$1:$C$3,Tabelle2!$A$1</definedName>')
    pkg.write('xl/workbook.xml', wb)
    return pkg.save()
}

const sheetRoot = (bytes, n = 1) => openPackage(bytes).readXml(`xl/worksheets/sheet${n}.xml`).documentElement
const attrsOf = (root, tag, name) => Array.from(root.getElementsByTagName(tag)).map((e) => e.getAttribute(name))
const definedNames = (bytes) => Object.fromEntries(Array.from(openPackage(bytes).readXml('xl/workbook.xml').documentElement.getElementsByTagName('definedName')).map((e) => [e.getAttribute('name'), e.textContent]))

test('XLSX: Zeilen einfügen schiebt Zeilen, Zellen, Verbund, Filter, Formatierung, Prüfung, Verweise und Namen mit', () => {
    const bytes = feature(fixture('eigene/tabelle-basis.xlsx'))
    const doc = loadSheetDocument(bytes, 'xlsx')
    doc.insertRows(0, 1, 2)
    const out = doc.toBytes()
    const root = sheetRoot(out)
    assert.deepEqual(attrsOf(root, 'row', 'r'), ['1', '4', '5', '6', '7', '8', '9', '10'])
    assert.deepEqual(attrsOf(root, 'c', 'r').slice(0, 8), ['A1', 'B1', 'C1', 'D1', 'E1', 'A4', 'B4', 'C4'])
    assert.equal(attrsOf(root, 'dimension', 'ref')[0], 'A1:E10')
    assert.equal(attrsOf(root, 'autoFilter', 'ref')[0], 'A1:C7')
    assert.deepEqual(attrsOf(root, 'mergeCell', 'ref'), ['D1:E1'])
    assert.deepEqual(attrsOf(root, 'conditionalFormatting', 'sqref'), ['A1:A5 C1:C5'])
    assert.deepEqual(attrsOf(root, 'dataValidation', 'sqref'), ['B4:B8'])
    assert.equal(root.getElementsByTagName('formula1')[0].textContent, '$A$1:$A$5')
    assert.deepEqual(attrsOf(root, 'hyperlink', 'ref'), ['B5', 'A8'])
    assert.deepEqual(attrsOf(root, 'hyperlink', 'location'), ['Tabelle2!A1', 'Tabelle1!A4:A5'])
    assert.deepEqual(definedNames(out), {
        '_xlnm.Print_Area': 'Tabelle1!$A$1:$E$10', Bereiche: 'Tabelle1!$A$1:$C$5,Tabelle2!$A$1', Summe: 'Tabelle1!$A$6',
    })
    // nur die zwei Blätter und die Arbeitsmappe sind anders
    const diff = compareParts(bytes, out)
    assert.deepEqual(diff.different.sort(), ['xl/workbook.xml', 'xl/worksheets/sheet1.xml', 'xl/worksheets/sheet2.xml'])
    for (const name of ['xl/styles.xml', 'xl/sharedStrings.xml', 'xl/theme/theme1.xml', '[Content_Types].xml']) assert.ok(diff.identical.includes(name), name)
    // Rückgängig: alles wieder wie vorher
    doc.undo()
    assert.ok(allIdentical(bytes, doc.toBytes()))
})

test('XLSX: Zeilen löschen kürzt Bereiche, entfernt gelöschte Verweise und Prüfungen', () => {
    const bytes = feature(fixture('eigene/tabelle-basis.xlsx'))
    const doc = loadSheetDocument(bytes, 'xlsx')
    doc.deleteRows(0, 1, 2)
    const root = sheetRoot(doc.toBytes())
    assert.deepEqual(attrsOf(root, 'row', 'r'), ['1', '2', '3', '4', '5', '6'])
    assert.equal(attrsOf(root, 'dimension', 'ref')[0], 'A1:E6')
    assert.equal(attrsOf(root, 'autoFilter', 'ref')[0], 'A1:C3')
    assert.deepEqual(attrsOf(root, 'conditionalFormatting', 'sqref'), ['A1:A1 C1:C1'.replace('A1:A1', 'A1').replace('C1:C1', 'C1')])
    assert.deepEqual(attrsOf(root, 'dataValidation', 'sqref'), ['B2:B4'])
    assert.equal(root.getElementsByTagName('formula1')[0].textContent, '$A$1:$A$1')
    assert.deepEqual(attrsOf(root, 'hyperlink', 'ref'), ['A4'], 'der Verweis in der gelöschten Zeile entfällt')
    assert.deepEqual(attrsOf(root, 'hyperlink', 'location'), ['#REF!'])
    const names = definedNames(doc.toBytes())
    assert.equal(names['_xlnm.Print_Area'], 'Tabelle1!$A$1:$E$6')
    assert.equal(names.Bereiche, 'Tabelle1!$A$1:$C$1,Tabelle2!$A$1')
})

test('XLSX: Spalten einfügen und löschen: Spaltenbreiten, Zellen, Verbund, Filter, Prüfung', () => {
    const bytes = feature(fixture('eigene/tabelle-basis.xlsx'))
    const ins = loadSheetDocument(bytes, 'xlsx')
    ins.insertCols(0, 1, 2)
    let root = sheetRoot(ins.toBytes())
    // B:D (Breite 15) rückt als Ganzes nach D:F, F nach H; die neuen Spalten B:C haben keine eigene Breite
    assert.deepEqual(attrsOf(root, 'col', 'min'), ['1', '4', '8'])
    assert.deepEqual(attrsOf(root, 'col', 'max'), ['1', '6', '8'])
    assert.equal(attrsOf(root, 'dimension', 'ref')[0], 'A1:G8')
    assert.equal(attrsOf(root, 'autoFilter', 'ref')[0], 'A1:E5')
    assert.deepEqual(attrsOf(root, 'mergeCell', 'ref'), ['F1:G1'])
    assert.deepEqual(attrsOf(root, 'conditionalFormatting', 'sqref'), ['A1:A3 E1:E3'])
    assert.deepEqual(attrsOf(root, 'dataValidation', 'sqref'), ['D2:D6'])
    assert.deepEqual(attrsOf(root, 'hyperlink', 'ref'), ['D3', 'A6'])
    assert.deepEqual(attrsOf(root, 'c', 'r').slice(0, 6), ['A1', 'D1', 'E1', 'F1', 'G1', 'A2'])
    const del = loadSheetDocument(bytes, 'xlsx')
    del.deleteCols(0, 1, 2)
    root = sheetRoot(del.toBytes())
    assert.deepEqual(attrsOf(root, 'col', 'min'), ['1', '2', '4'])
    assert.deepEqual(attrsOf(root, 'col', 'max'), ['1', '2', '4'])
    assert.equal(attrsOf(root, 'autoFilter', 'ref')[0], 'A1:A5')
    assert.deepEqual(attrsOf(root, 'mergeCell', 'ref'), ['B1:C1'])
    assert.deepEqual(attrsOf(root, 'conditionalFormatting', 'sqref'), ['A1:A3'])
    assert.equal(root.getElementsByTagName('dataValidation').length, 0, 'Prüfung ganz in gelöschten Spalten entfällt')
    assert.equal(root.getElementsByTagName('dataValidations').length, 0)
    assert.deepEqual(attrsOf(root, 'hyperlink', 'ref'), ['A6'])
    assert.equal(definedNames(del.toBytes())['_xlnm.Print_Area'], 'Tabelle1!$A$1:$C$8')
})

test('XLSX: Berechnungskette entfällt und kommt beim Rückgängig mit allen Verweisen zurück', () => {
    const bytes = fixture('poi/sample.xlsx')
    const pkg = openPackage(bytes)
    assert.ok(pkg.has('xl/calcChain.xml'), 'Testdatei hat eine Berechnungskette')
    const doc = loadSheetDocument(bytes, 'xlsx')
    doc.insertRows(0, 1, 1)
    const out = doc.toBytes()
    const after = openPackage(out)
    assert.equal(after.has('xl/calcChain.xml'), false)
    assert.ok(!/calcChain/.test(after.readText('[Content_Types].xml')))
    assert.ok(!/calcChain/.test(after.readText('xl/_rels/workbook.xml.rels')))
    doc.undo()
    assert.ok(allIdentical(bytes, doc.toBytes()))
})

test('XLSX: Zeile ohne Nummer oder Zelle ohne Adresse wird abgelehnt, Datei bleibt unberührt', () => {
    const bytes = fixture('eigene/tabelle-basis.xlsx')
    const pkg = openPackage(bytes)
    pkg.write('xl/worksheets/sheet1.xml', pkg.readText('xl/worksheets/sheet1.xml').replace('<c r="B2"', '<c'))
    const broken = pkg.save()
    const doc = loadSheetDocument(broken, 'xlsx')
    assert.throws(() => doc.insertRows(0, 0, 1), (err) => err instanceof OfficeError && err.code.startsWith('structure_'))
    assert.ok(allIdentical(broken, doc.toBytes()))
})

// ─── ODS: Wiederholungen, Verbunde, benannte Bereiche ────────────────

const odsRows = (bytes, sheet = 0) => {
    const t = openPackage(bytes).readXml('content.xml').documentElement.getElementsByTagNameNS('urn:oasis:names:tc:opendocument:xmlns:table:1.0', 'table')[sheet]
    return Array.from(t.getElementsByTagNameNS('urn:oasis:names:tc:opendocument:xmlns:table:1.0', 'table-row')).map((r) => parseInt(r.getAttributeNS('urn:oasis:names:tc:opendocument:xmlns:table:1.0', 'number-rows-repeated') || '1', 10))
}
const odsAttr = (bytes, tag, ns, name) => Array.from(openPackage(bytes).readXml('content.xml').documentElement.getElementsByTagNameNS('urn:oasis:names:tc:opendocument:xmlns:table:1.0', tag)).map((e) => e.getAttributeNS(ns || 'urn:oasis:names:tc:opendocument:xmlns:table:1.0', name))

test('ODS: Zeilen in einem Wiederholungsblock einfügen und löschen teilt den Block sauber', () => {
    // drei gleiche Zeilen als ein Wiederholungsblock, wie LibreOffice ihn schreibt
    const pkg = openPackage(fixture('eigene/tabelle-basis.ods'))
    const row = '<table:table-row table:style-name="ro1"><table:table-cell table:number-columns-repeated="3" office:value-type="float" office:value="1" calcext:value-type="float"><text:p>1</text:p></table:table-cell><table:table-cell table:number-columns-repeated="2"/></table:table-row>'
    const text = pkg.readText('content.xml')
    assert.ok(text.includes(row + row + row))
    pkg.write('content.xml', text.replace(row + row + row, row.replace('<table:table-row ', '<table:table-row table:number-rows-repeated="3" ')))
    const bytes = pkg.save()
    assert.deepEqual(odsRows(bytes), [1, 1, 1, 1, 1, 3], 'Ausgangslage: Zeilen 6–8 sind ein Wiederholungsblock')
    const ins = loadSheetDocument(bytes, 'ods')
    ins.insertRows(0, 6, 2)
    // Block 6–8 wird in 6 | (zwei neue) | 7–8 geteilt
    assert.deepEqual(odsRows(ins.toBytes()), [1, 1, 1, 1, 1, 1, 2, 2])
    assert.equal(ins.getCell(0, 5, 0).v, 1)
    assert.equal(ins.getCell(0, 6, 0), null)
    assert.equal(ins.getCell(0, 8, 0).v, 1)
    const del = loadSheetDocument(bytes, 'ods')
    del.deleteRows(0, 6, 1)
    assert.deepEqual(odsRows(del.toBytes()), [1, 1, 1, 1, 1, 2])
    const again = loadSheetDocument(del.toBytes(), 'ods')
    assert.equal(again.sheets[0].maxRow, 6)
    del.undo()
    assert.ok(allIdentical(bytes, del.toBytes()))
})

test('ODS: benannte Bereiche, Druckbereich und Datenbankbereich ziehen mit', () => {
    const bytes = fixture('eigene/tabelle-verbund.ods')
    const doc = loadSheetDocument(bytes, 'ods')
    doc.insertRows(0, 1, 2)
    let out = doc.toBytes()
    assert.deepEqual(odsAttr(out, 'named-range', null, 'cell-range-address'), ['$Tabelle1.$A$6'])
    assert.deepEqual(odsAttr(out, 'table', null, 'print-ranges').filter(Boolean), ['Tabelle1.A1:Tabelle1.E7'])
    assert.deepEqual(odsAttr(out, 'database-range', null, 'target-range-address'), ['Tabelle1.A1:Tabelle1.C7'])
    doc.undo()
    doc.insertCols(0, 0, 1)
    out = doc.toBytes()
    assert.deepEqual(odsAttr(out, 'named-range', null, 'cell-range-address'), ['$Tabelle1.$B$4'])
    assert.deepEqual(odsAttr(out, 'table', null, 'print-ranges').filter(Boolean), ['Tabelle1.B1:Tabelle1.F5'])
    assert.deepEqual(odsAttr(out, 'database-range', null, 'target-range-address'), ['Tabelle1.B1:Tabelle1.D5'])
    doc.undo()
    doc.deleteCols(0, 0, 1)
    out = doc.toBytes()
    assert.deepEqual(odsAttr(out, 'named-range', null, 'cell-range-address'), [], 'Name ohne Ziel entfällt')
    assert.deepEqual(odsAttr(out, 'table', null, 'print-ranges').filter(Boolean), ['Tabelle1.A1:Tabelle1.D5'])
    assert.deepEqual(odsAttr(out, 'database-range', null, 'target-range-address'), ['Tabelle1.A1:Tabelle1.B5'])
})

for (const ext of bothFormats) {
    test(`Verbundene Zellen: Einfügen innerhalb vergrößert den Verbund, Löschen verkleinert ihn (${ext})`, () => {
        const bytes = fixture('eigene/tabelle-verbund.' + ext)
        const merge = (d) => d.sheets[0].merges.map((m) => [m.row, m.col, m.rowSpan, m.colSpan])
        const base = loadSheetDocument(bytes, ext)
        assert.deepEqual(merge(base), [[0, 3, 2, 2]])
        const rowIn = loadSheetDocument(bytes, ext)
        rowIn.insertRows(0, 1, 1)
        assert.deepEqual(merge(rowIn), [[0, 3, 3, 2]])
        assert.deepEqual(merge(loadSheetDocument(rowIn.toBytes(), ext)), [[0, 3, 3, 2]])
        const colIn = loadSheetDocument(bytes, ext)
        colIn.insertCols(0, 4, 2)
        assert.deepEqual(merge(colIn), [[0, 3, 2, 4]])
        assert.deepEqual(merge(loadSheetDocument(colIn.toBytes(), ext)), [[0, 3, 2, 4]])
        const above = loadSheetDocument(bytes, ext)
        above.insertRows(0, 0, 1)
        assert.deepEqual(merge(above), [[1, 3, 2, 2]])
        const rowDel = loadSheetDocument(bytes, ext)
        rowDel.deleteRows(0, 1, 1)
        assert.deepEqual(merge(rowDel), [[0, 3, 1, 2]])
        assert.deepEqual(merge(loadSheetDocument(rowDel.toBytes(), ext)), [[0, 3, 1, 2]])
        const colDel = loadSheetDocument(bytes, ext)
        colDel.deleteCols(0, 4, 1)
        // aus D1:E2 wird D1:D2: nur noch eine Spalte breit
        assert.deepEqual(merge(colDel), [[0, 3, 2, 1]])
        assert.deepEqual(merge(loadSheetDocument(colDel.toBytes(), ext)), [[0, 3, 2, 1]])
        const gone = loadSheetDocument(bytes, ext)
        gone.deleteCols(0, 3, 2)
        assert.deepEqual(merge(gone), [])
    })
}

test('ODS: ein Verbund, dessen Ursprung gelöscht würde, während der Rest bleibt, wird abgelehnt', () => {
    const bytes = fixture('eigene/tabelle-verbund.ods')
    const doc = loadSheetDocument(bytes, 'ods')
    assert.throws(() => doc.deleteRows(0, 0, 1), { code: 'structure_merge' })
    assert.throws(() => doc.deleteCols(0, 3, 1), { code: 'structure_merge' })
    assert.ok(allIdentical(bytes, doc.toBytes()))
    // der ganze Verbund darf weg
    doc.deleteRows(0, 0, 2)
    assert.deepEqual(doc.sheets[0].merges, [])
})

test('XLSX: ein Verbund darf angeschnitten werden (Excel verkleinert ihn)', () => {
    const doc = loadSheetDocument(fixture('eigene/tabelle-verbund.xlsx'), 'xlsx')
    doc.deleteRows(0, 0, 1)
    assert.deepEqual(doc.sheets[0].merges.map((m) => [m.row, m.col, m.rowSpan, m.colSpan]), [[0, 3, 1, 2]])
    assert.deepEqual(attrsOf(sheetRoot(doc.toBytes()), 'mergeCell', 'ref'), ['D1:E1'])
})

// ─── Ablehnen statt beschädigen ──────────────────────────────────────

const REJECT_CASES = [
    ['poi/50867_with_table.xlsx', 'structure_table'],
    ['poi/ExcelTables.xlsx', 'structure_table'],
    ['poi/WithChart.xlsx', /^structure_(chart|drawing)$/],
    ['poi/51470.xlsx', 'structure_drawing'],
    ['poi/WithVariousData.xlsx', 'structure_comments'],
    ['poi/FormulaEvalTestData_Copy.xlsx', 'structure_comments'],
    ['libreoffice/WithChart.ods', /^structure_(chart|drawing)$/],
    ['libreoffice/WithConditionalFormatting.ods', 'structure_conditional'],
]

for (const [path, expected] of REJECT_CASES) {
    test(`Ablehnen: ${path}`, () => {
        const bytes = fixture(path)
        const ext = path.split('.').pop()
        const doc = loadSheetDocument(bytes, ext)
        const si = firstEditable(doc)
        const problem = doc.structureProblem(si)
        assert.ok(problem, 'structureProblem nennt den Grund')
        if (expected instanceof RegExp) assert.match(problem.code, expected)
        else assert.equal(problem.code, expected)
        for (const fn of ['insertRows', 'deleteRows', 'insertCols', 'deleteCols']) {
            assert.throws(() => doc[fn](si, 1, 1), (err) => err instanceof OfficeError && err.code === problem.code)
        }
        assert.equal(doc.canUndo, false)
        assert.ok(allIdentical(bytes, doc.toBytes()), 'Datei unverändert')
    })
}

function patchXlsx(path, edit) {
    const pkg = openPackage(fixture('eigene/tabelle-basis.xlsx'))
    edit(pkg)
    return pkg.save()
}

test('Ablehnen: Pivot-Tabelle, Matrixformel, Datentabelle, Schutz, Seitenumbrüche, Autofilter-Bedingung (XLSX)', () => {
    const sheet1 = 'xl/worksheets/sheet1.xml'
    const cases = [
        ['structure_pivot', (pkg) => pkg.write('xl/worksheets/_rels/sheet1.xml.rels', '<?xml version="1.0" encoding="UTF-8"?><Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships"><Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/pivotTable" Target="../pivotTables/pivotTable1.xml"/></Relationships>')],
        ['structure_array', (pkg) => pkg.write(sheet1, pkg.readText(sheet1).replace('<c r="A4" s="0" t="n"><f aca="false">SUM(A1:A3)</f>', '<c r="A4" s="0" t="n"><f t="array" ref="A4">SUM(A1:A3)</f>'))],
        ['sheet_protected', (pkg) => pkg.write(sheet1, pkg.readText(sheet1).replace('<sheetData>', '<sheetProtection sheet="1"/><sheetData>'))],
        ['structure_page_breaks', (pkg) => pkg.write(sheet1, pkg.readText(sheet1).replace('<pageMargins', '<rowBreaks count="1" manualBreakCount="1"><brk id="3" max="16383" man="1"/></rowBreaks><pageMargins'))],
        ['structure_extension', (pkg) => pkg.write(sheet1, pkg.readText(sheet1).replace('</worksheet>', '<extLst><ext uri="{78C0D931-6437-407d-A8EE-F0AAD7539E65}" xmlns:x14="http://schemas.microsoft.com/office/spreadsheetml/2009/9/main"><x14:conditionalFormattings><x14:conditionalFormatting xmlns:xm="http://schemas.microsoft.com/office/excel/2006/main"><xm:sqref>A1:A3</xm:sqref></x14:conditionalFormatting></x14:conditionalFormattings></ext></extLst></worksheet>'))],
        ['structure_drawing', (pkg) => pkg.write(sheet1, pkg.readText(sheet1).replace('</worksheet>', '<drawing r:id="rId9"/></worksheet>'))],
        ['structure_table', (pkg) => pkg.write(sheet1, pkg.readText(sheet1).replace('</worksheet>', '<tableParts count="1"><tablePart r:id="rId9"/></tableParts></worksheet>'))],
    ]
    for (const [code, edit] of cases) {
        const bytes = patchXlsx('', edit)
        const doc = loadSheetDocument(bytes, 'xlsx')
        const si = code === 'sheet_protected' ? 0 : 0
        const problem = doc.structureProblem(si)
        if (code === 'structure_array' && !problem) assert.fail('Matrixformel nicht erkannt')
        assert.equal(problem?.code, code, code)
        assert.throws(() => doc.insertRows(si, 1, 1), { code })
        assert.ok(allIdentical(bytes, doc.toBytes()), code + ': Datei unverändert')
    }
    // Autofilter mit Spaltenbedingung: Zeilen gehen, Spalten im Bereich nicht
    const bytes = patchXlsx('', (pkg) => pkg.write(sheet1, pkg.readText(sheet1).replace('<mergeCells', '<autoFilter ref="A1:C5"><filterColumn colId="1"><filters><filter val="x"/></filters></filterColumn></autoFilter><mergeCells')))
    const doc = loadSheetDocument(bytes, 'xlsx')
    doc.insertRows(0, 1, 1)
    assert.throws(() => doc.insertCols(0, 1, 1), { code: 'structure_filter' })
    doc.insertCols(0, 4, 1)
})

test('Ablehnen: Pivot-Tabelle und Matrixformel (ODS)', () => {
    const base = fixture('eigene/tabelle-basis.ods')
    const edit = (fn) => {
        const pkg = openPackage(base)
        pkg.write('content.xml', fn(pkg.readText('content.xml')))
        return pkg.save()
    }
    const pivot = edit((t) => t.replace('</table:table>', '<table:data-pilot-tables><table:data-pilot-table table:name="p" table:application-data="" table:target-range-address="Tabelle1.A1:Tabelle1.B2"/></table:data-pilot-tables></table:table>'))
    let doc = loadSheetDocument(pivot, 'ods')
    assert.equal(doc.structureProblem(0).code, 'structure_pivot')
    assert.throws(() => doc.deleteCols(0, 0, 1), { code: 'structure_pivot' })
    assert.ok(allIdentical(pivot, doc.toBytes()))
    const matrix = edit((t) => t.replace('table:formula="of:=SUM([.A1:.A3])"', 'table:formula="of:=SUM([.A1:.A3])" table:number-matrix-columns-spanned="1" table:number-matrix-rows-spanned="1"'))
    doc = loadSheetDocument(matrix, 'ods')
    assert.equal(doc.structureProblem(0).code, 'structure_array')
    assert.throws(() => doc.insertRows(0, 0, 1), { code: 'structure_array' })
    assert.ok(allIdentical(matrix, doc.toBytes()))
})

test('Ablehnen: Blatt mit Schutz (ODS) und Diagrammblatt', () => {
    const pkg = openPackage(fixture('eigene/tabelle-basis.ods'))
    pkg.write('content.xml', pkg.readText('content.xml').replace('<table:table table:name="Tabelle2" table:style-name="ta1">', '<table:table table:name="Tabelle2" table:style-name="ta1" table:protected="true">'))
    const doc = loadSheetDocument(pkg.save(), 'ods')
    assert.equal(doc.structureProblem(1).code, 'sheet_protected')
    assert.throws(() => doc.insertRows(1, 0, 1), { code: 'sheet_protected' })
    assert.equal(doc.structureProblem(0), null)
    assert.throws(() => doc.insertRows(7, 0, 1), { code: 'sheet_missing' })
    assert.throws(() => doc.insertRows(0, -1, 1), { code: 'out_of_range' })
    assert.throws(() => doc.insertRows(0, 0, 0), { code: 'out_of_range' })
    assert.throws(() => doc.deleteCols(0, 20000, 1), { code: 'out_of_range' })
})

// ─── Bearbeiten nach dem Verschieben, Rückgängig über mehrere Schritte ──

for (const ext of bothFormats) {
    test(`Nach dem Verschieben landen Eingaben an den neuen Positionen (${ext})`, () => {
        const doc = loadSheetDocument(fixture('eigene/tabelle-basis.' + ext), ext, { locale: 'en' })
        doc.setCell(0, 0, 5, 'vorher')
        doc.insertRows(0, 1, 1)
        doc.setCell(0, 1, 0, 'neu in der leeren Zeile')
        doc.setCell(0, 3, 0, '21')
        doc.insertCols(0, 0, 1)
        doc.setCell(0, 0, 0, 'neue Spalte')
        const again = loadSheetDocument(doc.toBytes(), ext, { locale: 'en' })
        assert.equal(again.getCell(0, 0, 0).v, 'neue Spalte')
        assert.equal(again.getCell(0, 1, 1).v, 'neu in der leeren Zeile')
        assert.equal(again.getCell(0, 2, 1).v, 20, 'die frühere A2 steht jetzt in B3')
        assert.equal(again.getCell(0, 3, 1).v, 21, 'die frühere A3 (30) wurde überschrieben')
        assert.equal(again.getCell(0, 0, 6).v, 'vorher')
        assert.equal(again.getCell(0, 0, 1).v, 10)
        assert.equal(again.getCell(0, 4, 1).f, 'SUM(B1:B4)')
        assert.equal(again.getCell(0, 4, 1).v, 10 + 20 + 21, 'Text in der Summe zählt nicht')
    })

    test(`Rückgängig und Wiederholen mischen Zelländerungen und Strukturänderungen (${ext})`, () => {
        const bytes = fixture('eigene/tabelle-basis.' + ext)
        const doc = loadSheetDocument(bytes, ext, { locale: 'en' })
        const snap = () => JSON.stringify([...grid(doc)])
        const states = [snap()]
        doc.setCell(0, 0, 0, '100'); states.push(snap())
        doc.insertRows(0, 1, 2); states.push(snap())
        doc.setCell(0, 1, 0, '7'); states.push(snap())
        doc.deleteCols(0, 0, 1); states.push(snap())
        doc.setCell(0, 0, 0, 'x'); states.push(snap())
        const finalBytes = doc.toBytes()
        for (let i = states.length - 2; i >= 0; i--) {
            assert.ok(doc.undo(), 'Schritt ' + i)
            assert.equal(snap(), states[i], 'zurück auf Stand ' + i)
        }
        assert.equal(doc.canUndo, false)
        // ganz zurück: dieselben Zellen wie am Anfang (die Datei selbst schreibt die zurückgesetzten Zellen neu)
        assert.equal(JSON.stringify([...grid(loadSheetDocument(doc.toBytes(), ext, { locale: 'en' }))].map(([k, c]) => [k, c.f, c.v])), JSON.stringify([...grid(loadSheetDocument(bytes, ext, { locale: 'en' }))].map(([k, c]) => [k, c.f, c.v])))
        for (let i = 1; i < states.length; i++) {
            assert.ok(doc.redo())
            assert.equal(snap(), states[i], 'vor auf Stand ' + i)
        }
        // wieder vorn: dieselbe Datei wie beim ersten Mal
        const second = doc.toBytes()
        assert.ok(compareParts(finalBytes, second).different.length === 0)
        const again = loadSheetDocument(second, ext, { locale: 'en' })
        assert.equal(JSON.stringify([...grid(again)].map(([k, c]) => [k, c.f, typeof c.v === 'number' ? Math.round(c.v * 1e9) : c.v])), JSON.stringify([...grid(doc)].map(([k, c]) => [k, c.f, typeof c.v === 'number' ? Math.round(c.v * 1e9) : c.v])))
        // Eine neue Eingabe verwirft das Wiederholen
        doc.undo()
        doc.setCell(0, 5, 5, 'neu')
        assert.equal(doc.canRedo, false)
    })
}

test('Nur Strukturänderungen: ganz zurück ergibt die ursprüngliche Datei Teil für Teil', () => {
    for (const ext of bothFormats) {
        const bytes = fixture('eigene/tabelle-verbund.' + ext)
        const doc = loadSheetDocument(bytes, ext)
        doc.insertRows(0, 1, 2)
        doc.insertCols(0, 2, 1)
        doc.deleteRows(0, 6, 1)
        doc.deleteCols(1, 0, 1)
        const after = doc.toBytes()
        assert.ok(!allIdentical(bytes, after))
        while (doc.canUndo) doc.undo()
        assert.ok(allIdentical(bytes, doc.toBytes()), ext)
        while (doc.canRedo) doc.redo()
        assert.ok(compareParts(after, doc.toBytes()).different.length === 0, ext + ' wiederholt')
    }
})

test('Mehrere Zeilen und Spalten auf einmal: ein Rückgängig-Schritt', () => {
    const doc = loadSheetDocument(fixture('eigene/tabelle-basis.xlsx'), 'xlsx', { locale: 'en' })
    doc.insertRows(0, 0, 5)
    assert.equal(doc.undoStack.length, 1)
    assert.equal(doc.getCell(0, 5, 0).v, 10)
    assert.equal(doc.getCell(0, 8, 0).f, 'SUM(A6:A8)')
    doc.deleteCols(0, 0, 3)
    assert.equal(doc.undoStack.length, 2)
    doc.undo()
    doc.undo()
    assert.equal(doc.getCell(0, 0, 0).v, 10)
})

// ─── Große Tabellen: nur messen ──────────────────────────────────────

test('50.000 Zeilen: Zeilen einfügen und löschen bleiben richtig (Zeiten werden nur ausgegeben)', () => {
    const rows = 50000
    const pkg = openPackage(fixture('poi/sample.xlsx'))
    const wb = pkg.readText('xl/workbook.xml')
    const rels = pkg.readText('xl/_rels/workbook.xml.rels')
    const sheetName = /<sheet [^>]*name="([^"]+)"[^>]*r:id="([^"]+)"/.exec(wb)
    const target = new RegExp(`Id="${sheetName[2]}"[^>]*Target="([^"]+)"|Target="([^"]+)"[^>]*Id="${sheetName[2]}"`).exec(rels)
    const path = 'xl/' + (target[1] || target[2]).replace(/^\/?(xl\/)?/, '')
    let data = '<sheetData>'
    for (let r = 1; r <= rows; r++) data += `<row r="${r}"><c r="A${r}"><v>${r}</v></c><c r="C${r}"><f>A${r}*2</f><v>${r * 2}</v></c></row>`
    data += '</sheetData>'
    pkg.write(path, pkg.readText(path).replace(/<sheetData[\s\S]*<\/sheetData>|<sheetData\/>/, data).replace(/<dimension[^>]*\/>/, `<dimension ref="A1:C${rows}"/>`))
    pkg.remove('xl/calcChain.xml')
    const bytes = pkg.save()
    let t = Date.now()
    const doc = loadSheetDocument(bytes, 'xlsx')
    const loadMs = Date.now() - t
    t = Date.now()
    doc.insertRows(0, 100, 3)
    const insertMs = Date.now() - t
    assert.equal(doc.getCell(0, 102, 2)?.f ?? null, null)
    assert.equal(doc.getCell(0, 103, 2).f, 'A104*2', 'Zeile 101 steht jetzt in Zeile 104 und verweist auf ihre eigene Zeile')
    t = Date.now()
    doc.deleteRows(0, 0, 50)
    const deleteMs = Date.now() - t
    t = Date.now()
    const out = doc.toBytes()
    const saveMs = Date.now() - t
    console.log(`  50.000 Zeilen: laden ${loadMs} ms, einfügen ${insertMs} ms, löschen ${deleteMs} ms, speichern ${saveMs} ms`)
    const again = loadSheetDocument(out, 'xlsx')
    assert.equal(again.sheets[0].maxRow + 1, rows + 3 - 50)
    // Zelle in der alten Zeile 101: nach dem Einfügen in 104, nach dem Löschen von 50 Zeilen in 54
    assert.equal(again.getCell(0, 53, 0).v, 101)
    assert.equal(again.getCell(0, 53, 2).f, 'A54*2')
    assert.equal(again.getCell(0, 53, 2).v, 202)
})

// ─── Gegenprobe mit echtem LibreOffice ───────────────────────────────

const LO_SKIP = !hasLibreOffice() && 'LibreOffice nicht installiert'

/** XLSX: gespeicherte Formelwerte entfernen, damit LibreOffice selbst rechnen muss */
function withoutCachedValues(bytes) {
    const pkg = openPackage(bytes)
    for (const n of pkg.names()) {
        if (/^xl\/worksheets\/sheet\d+\.xml$/.test(n)) pkg.write(n, pkg.readText(n).replace(/(<f[^>]*>[^<]*<\/f>|<f[^>]*\/>)<v>[^<]*<\/v>/g, '$1'))
    }
    return pkg.save()
}

/** Datei von LibreOffice öffnen, selbst rechnen und als ODS zurückschreiben lassen, dann mit unserem Leser lesen */
function throughLibreOffice(bytes, ext) {
    const input = ext === 'xlsx' ? withoutCachedValues(bytes) : bytes
    return loadSheetDocument(new Uint8Array(libreOfficeConvert(input, ext, 'ods')), 'ods', { locale: 'en' })
}

function assertSameValues(model, lo, label) {
    const problems = []
    const norm = (v) => (v === '' ? null : v)
    for (const sheet of model.sheets) {
        const other = lo.sheets[sheet.index]
        if (!other) { problems.push('Blatt fehlt ' + sheet.name); continue }
        const seen = new Set()
        for (const [key, c] of sheet.cells) {
            const mv = norm(c.v)
            const lv = norm(other.cells.get(key)?.v ?? null)
            seen.add(key)
            if (mv === null && lv === null) continue
            if (c.stale) continue
            const at = `${sheet.name}!${String.fromCharCode(65 + (key % KEY))}${Math.floor(key / KEY) + 1}`
            if (isError(mv) || isError(lv)) { if (!(isError(mv) && isError(lv))) problems.push(`${at}: ${JSON.stringify(mv)} / LO ${JSON.stringify(lv)}`); continue }
            if (!sameV(mv, lv)) problems.push(`${at} ${c.f ? '=' + c.f : ''}: ${JSON.stringify(mv)} / LO ${JSON.stringify(lv)}`)
        }
        for (const [key, c] of other.cells) {
            if (seen.has(key) || norm(c.v) === null) continue
            problems.push(`${sheet.name}!${key}: nur in LO ${JSON.stringify(c.v)}`)
        }
    }
    assert.deepEqual(problems, [], label)
}

const LO_CASES = [
    ['tabelle-basis', () => (ext) => loadSheetDocument(fixture('eigene/tabelle-basis.' + ext), ext, { locale: 'en' })],
    ['tabelle-verbund', () => (ext) => loadSheetDocument(fixture('eigene/tabelle-verbund.' + ext), ext, { locale: 'en' })],
    ['mit eigenen Formeln', () => (ext) => withFormulas(ext)],
    ['gemeinsame Formeln', () => (ext) => loadSheetDocument(fixture(ext === 'xlsx' ? 'poi/shared_formulas.xlsx' : 'libreoffice/shared_formulas.ods'), ext, { locale: 'en' })],
]

for (const [label, make] of LO_CASES) {
    for (const ext of bothFormats) {
        test(`LibreOffice liest das Ergebnis und rechnet dasselbe: ${label} (${ext})`, { skip: LO_SKIP }, () => {
            const open = make()
            const ops = label === 'gemeinsame Formeln'
                ? [['insertRows', 10, 2], ['deleteRows', 10, 3], ['insertCols', 0, 1], ['deleteCols', 1, 1]]
                : [['insertRows', 1, 2], ['deleteRows', 1, 1], ['insertCols', 1, 1], ['deleteCols', 0, 1], ['insertCols', 4, 1], ['insertRows', 6, 1]]
            for (const [fn, at, count] of ops) {
                const doc = open(ext)
                try {
                    doc[fn](0, at, count)
                } catch (err) {
                    assert.equal(err.code, 'structure_merge', `${fn} ${at}: ${err.message}`)
                    continue
                }
                const lo = throughLibreOffice(doc.toBytes(), ext)
                assertSameValues(doc, lo, `${label} ${ext} ${fn}(${at}, ${count})`)
            }
        })
    }
}

test('LibreOffice: Autofilter, bedingte Formatierung, Datenprüfung, Verweise und Namen nach dem Verschieben (xlsx)', { skip: LO_SKIP }, () => {
    const bytes = feature(fixture('eigene/tabelle-basis.xlsx'))
    for (const [fn, at, count] of [['insertRows', 1, 2], ['deleteRows', 1, 2], ['insertCols', 1, 2], ['deleteCols', 1, 2]]) {
        const doc = loadSheetDocument(bytes, 'xlsx', { locale: 'en' })
        doc[fn](0, at, count)
        const out = doc.toBytes()
        assertSameValues(doc, throughLibreOffice(out, 'xlsx'), fn)
        // LibreOffice meldet beim Öffnen keine Reparatur: der Druckbereich und der Name kommen an
        const back = libreOfficeConvert(out, 'xlsx', 'xlsx')
        const wb = openPackage(new Uint8Array(back)).readText('xl/workbook.xml')
        assert.match(wb, /Print_Area/)
    }
})

test('LibreOffice: gespeicherte Datei nach Einfügen im Verbund und Wiederholungsblock (ods)', { skip: LO_SKIP }, () => {
    const bytes = fixture('eigene/tabelle-verbund.ods')
    for (const [fn, at, count] of [['insertRows', 1, 1], ['insertCols', 4, 2], ['deleteRows', 1, 1], ['deleteCols', 4, 1]]) {
        const doc = loadSheetDocument(bytes, 'ods', { locale: 'en' })
        doc[fn](0, at, count)
        const lo = throughLibreOffice(doc.toBytes(), 'ods')
        assertSameValues(doc, lo, fn)
        assert.deepEqual(lo.sheets[0].merges.map((m) => [m.row, m.col, m.rowSpan, m.colSpan]), doc.sheets[0].merges.map((m) => [m.row, m.col, m.rowSpan, m.colSpan]), 'LibreOffice sieht denselben Verbund nach ' + fn)
    }
})
