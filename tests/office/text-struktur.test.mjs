// tests/office/text-struktur.test.mjs
//
// Texteditor (DOCX, ODT): Textrahmen und Tabellenspalten.
//
// Textrahmen: Dokumente, deren Text ganz oder teilweise in einem Rahmen steht
// (Formulare, Checklisten, Briefköpfe), müssen sich bearbeiten lassen. Die
// Testdateien `eigene/textrahmen.*` stammen aus LibreOffice (Quelle:
// `eigene/textrahmen.fodt`) und enthalten einen Rahmen mit Überschrift, Text,
// Tabelle und einem zweiten Rahmen darin.
//
// Spalten: der Editor fügt Spalten mit den Tabellenbefehlen von ProseMirror ein
// und löscht sie damit — genau diese Befehle laufen hier ohne Browser.

import { test } from 'node:test'
import assert from 'node:assert/strict'
import { execFileSync } from 'node:child_process'
import { mkdtempSync, writeFileSync, rmSync } from 'node:fs'
import { tmpdir } from 'node:os'
import { join } from 'node:path'
import { EditorState, TextSelection } from '@tiptap/pm/state'
import { addColumnAfter, addColumnBefore, deleteColumn, addRowAfter, deleteRow } from '@tiptap/pm/tables'
import { loadDocx } from '../../src/core/lib/office/text-docx.js'
import { loadOdt } from '../../src/core/lib/office/text-odt.js'
import { createTextSchema } from '../../src/core/lib/office/text-schema.js'
import { openPackage } from '../../src/core/lib/office/package.js'
import { NS, descendants, attr } from '../../src/core/lib/office/xml.js'
import { fixture, compareParts, hasLibreOffice, libreOfficeConvert } from './helpers.mjs'

const schema = createTextSchema({ token: 'test' })
const LOADERS = { docx: loadDocx, odt: loadOdt }
const MAIN_PART = { docx: 'word/document.xml', odt: 'content.xml' }
const MARKER = 'GEÄNDERT-äöüß-42'

const extOf = (relPath) => relPath.split('.').pop()
const clone = (value) => JSON.parse(JSON.stringify(value))

/** Dokument so, wie der Editor es zurückgibt: einmal durch das Schema */
function throughSchema(content) {
    const node = schema.nodeFromJSON(content)
    node.check()
    return node.toJSON()
}

const plainText = (node) => (node.content || []).map((item) => (item.type === 'text' ? item.text : '')).join('')

/** Alle Knoten einer Art, beliebig tief, in Dokumentreihenfolge */
function findAll(node, type, found = []) {
    for (const child of node.content || []) {
        if (child.type === type) found.push(child)
        findAll(child, type, found)
    }
    return found
}

/** Texte einer Tabelle als Zeilen von Zellen */
const tableTexts = (table) => table.content.map((row) => row.content.map((cell) => (cell.content || []).map(plainText).join('¶')))

/** Text am Ende eines Absatzes anhängen (wie getippt: mit den Marken des letzten Textstücks) */
function appendText(paragraph, text) {
    const last = [...(paragraph.content || [])].reverse().find((item) => item.type === 'text')
    if (last) last.text += text
    else paragraph.content = [...(paragraph.content || []), { type: 'text', text }]
}

/** Laden, im Editor-Dokument ändern, speichern, neu laden */
function edit(relPath, change) {
    const ext = extOf(relPath)
    const bytes = fixture(relPath)
    const doc = LOADERS[ext](bytes)
    const content = throughSchema(doc.content)
    const changed = change(content, doc) || content
    const saved = doc.save(throughSchema(changed))
    return { ext, bytes, saved, before: throughSchema(doc.content), again: throughSchema(LOADERS[ext](saved).content) }
}

/** So sieht LibreOffice die Datei: Text der daraus gedruckten PDF (enthält auch Rahmeninhalt) */
function printedText(bytes, ext) {
    const pdf = libreOfficeConvert(bytes, ext, 'pdf')
    const dir = mkdtempSync(join(tmpdir(), 'oserp-office-test-'))
    try {
        writeFileSync(join(dir, 'a.pdf'), pdf)
        return execFileSync('pdftotext', ['-layout', join(dir, 'a.pdf'), '-'], { stdio: 'pipe' }).toString('utf8')
    } finally {
        rmSync(dir, { recursive: true, force: true })
    }
}

/** Alle Texte der Hauptdatei, die in der Datei mehrfach stehen können (Ersatzdarstellung) */
function countInMainPart(bytes, ext, text) {
    const xml = new TextDecoder().decode(openPackage(bytes).read(MAIN_PART[ext]))
    return xml.split(text).length - 1
}

// ───────────────────────────── Textrahmen ─────────────────────────────

for (const relPath of ['eigene/textrahmen.odt', 'eigene/textrahmen.docx']) {
    const ext = extOf(relPath)

    test(`Textrahmen: Inhalt ist bearbeitbar geladen: ${relPath}`, () => {
        const doc = LOADERS[ext](fixture(relPath))
        const content = throughSchema(doc.content)
        const boxes = findAll(content, 'box')
        assert.equal(boxes.length, 2, 'beide Rahmen sind da')
        const texts = findAll(content, 'paragraph').map(plainText)
        for (const expected of ['Checkliste im Rahmen', 'Erster Punkt im Rahmen mit fettem Wort darin.', 'Rahmen im Rahmen', 'Letzter Punkt im Rahmen.', 'Absatz nach dem Rahmen.']) {
            assert.ok(texts.includes(expected), 'Text fehlt: ' + expected)
        }
        const table = findAll(boxes[0], 'table')[0]
        assert.deepEqual(tableTexts(table), [['Schaden', 'Betrag'], ['Stoßfänger', '450']])
        const bold = findAll(boxes[0], 'paragraph')[1].content.find((item) => item.text === 'fettem Wort')
        assert.ok(bold.marks.some((mark) => mark.type === 'bold'), 'Fettschrift im Rahmen erkannt')
        assert.deepEqual(doc.warnings, [], 'ein Textrahmen ist kein „nicht bearbeitbares Objekt“')
    })

    test(`Textrahmen: unverändert speichern lässt die Datei unberührt: ${relPath}`, () => {
        const bytes = fixture(relPath)
        const doc = LOADERS[ext](bytes)
        const diff = compareParts(bytes, doc.save(throughSchema(doc.content)))
        assert.deepEqual([diff.equivalent, diff.different, diff.added, diff.removed], [[], [], [], []])
    })

    test(`Textrahmen: Text im Rahmen ändern: ${relPath}`, () => {
        const result = edit(relPath, (content) => {
            const box = findAll(content, 'box')[0]
            appendText(box.content[1], ' ' + MARKER)
        })
        assert.deepEqual(compareParts(result.bytes, result.saved).different, [MAIN_PART[ext]], 'nur der Hauptteil ändert sich')
        const box = findAll(result.again, 'box')[0]
        assert.equal(plainText(box.content[1]), 'Erster Punkt im Rahmen mit fettem Wort darin. ' + MARKER)
        // Alles andere steht wie vorher
        const before = findAll(result.before, 'paragraph').map(plainText)
        const after = findAll(result.again, 'paragraph').map(plainText)
        assert.equal(after.length, before.length)
        assert.equal(after.filter((text, i) => text !== before[i]).length, 1, 'genau ein Absatz ist anders')
        // DOCX trägt den Rahmentext ein zweites Mal für ältere Programme: beide Fassungen müssen stimmen
        if (ext === 'docx') {
            assert.equal(countInMainPart(result.saved, ext, MARKER), 2, 'Rahmen und Ersatzdarstellung tragen den neuen Text')
            assert.equal(countInMainPart(result.saved, ext, 'Letzter Punkt im Rahmen.'), countInMainPart(result.bytes, ext, 'Letzter Punkt im Rahmen.'))
        }
        if (hasLibreOffice()) {
            const printed = printedText(result.saved, ext)
            assert.ok(printed.includes(MARKER), 'LibreOffice zeigt den neuen Text im Rahmen')
            assert.ok(printed.includes('Checkliste im Rahmen') && printed.includes('Absatz nach dem Rahmen.'))
        }
    })

    test(`Textrahmen: Absatz im Rahmen einfügen und löschen, Tabelle im Rahmen ändern: ${relPath}`, () => {
        const result = edit(relPath, (content) => {
            const box = findAll(content, 'box')[0]
            // Neuer Absatz hinter der Überschrift (im Editor: Enter am Zeilenende)
            const added = clone(box.content[1])
            added.content = [{ type: 'text', text: 'Neuer Punkt ' + MARKER }]
            box.content.splice(1, 0, added)
            // Letzten Absatz des Rahmens löschen
            const last = box.content.map((node) => plainText(node)).lastIndexOf('Letzter Punkt im Rahmen.')
            box.content.splice(last, 1)
            // Zelle der Tabelle im Rahmen
            const table = findAll(box, 'table')[0]
            appendText(table.content[1].content[1].content[0], ',00 EUR')
        })
        const box = findAll(result.again, 'box')[0]
        const texts = findAll(box, 'paragraph').map(plainText)
        assert.ok(texts.includes('Neuer Punkt ' + MARKER))
        assert.ok(!texts.includes('Letzter Punkt im Rahmen.'))
        assert.deepEqual(tableTexts(findAll(box, 'table')[0]), [['Schaden', 'Betrag'], ['Stoßfänger', '450,00 EUR']])
        assert.equal(findAll(result.again, 'box').length, 2, 'der zweite Rahmen bleibt')
        if (ext === 'docx') assert.equal(countInMainPart(result.saved, ext, 'Letzter Punkt im Rahmen.'), 0, 'auch aus der Ersatzdarstellung gelöscht')
        if (hasLibreOffice()) {
            const printed = printedText(result.saved, ext)
            assert.ok(printed.includes('Neuer Punkt ' + MARKER))
            assert.ok(printed.includes('450,00 EUR'))
            assert.ok(!printed.includes('Letzter Punkt im Rahmen.'))
            assert.ok(printed.includes('Rahmen im Rahmen'))
        }
    })

    test(`Textrahmen: Ankerabsatz und Rahmeninhalt zugleich ändern, Rahmen im Rahmen: ${relPath}`, () => {
        const result = edit(relPath, (content) => {
            const anchor = content.content.find((node) => node.type === 'paragraph' && plainText(node).startsWith('Anker davor'))
            appendText(anchor, ' ANKER-' + MARKER)
            const boxes = findAll(content, 'box')
            appendText(boxes[0].content[0], ' AUSSEN')
            const inner = boxes.find((box) => findAll(box, 'paragraph').some((p) => plainText(p) === 'Rahmen im Rahmen') && !findAll(box, 'box').length)
            appendText(inner.content[0], ' INNEN')
        })
        const texts = findAll(result.again, 'paragraph').map(plainText)
        assert.ok(texts.some((text) => text.endsWith('ANKER-' + MARKER)), 'Ankerabsatz geändert')
        assert.ok(texts.includes('Checkliste im Rahmen AUSSEN'), 'äußerer Rahmen geändert')
        assert.ok(texts.includes('Rahmen im Rahmen INNEN'), 'innerer Rahmen geändert')
        assert.equal(findAll(result.again, 'box').length, 2, 'kein Rahmen verdoppelt oder verloren')
        assert.equal(texts.filter((text) => text.startsWith('Checkliste im Rahmen')).length, 1)
        if (ext === 'docx') {
            // Jede Fassung (Rahmen, Ersatzdarstellung, auch verschachtelt) trägt den neuen Stand
            assert.equal(countInMainPart(result.saved, ext, 'Rahmen im Rahmen INNEN'), countInMainPart(result.bytes, ext, 'Rahmen im Rahmen'))
            assert.equal(countInMainPart(result.saved, ext, 'Checkliste im Rahmen AUSSEN'), countInMainPart(result.bytes, ext, 'Checkliste im Rahmen'))
        }
        if (hasLibreOffice()) {
            const printed = printedText(result.saved, ext)
            for (const expected of ['ANKER-' + MARKER, 'Checkliste im Rahmen AUSSEN', 'Rahmen im Rahmen INNEN', 'Absatz nach dem Rahmen.']) {
                assert.ok(printed.includes(expected), 'LibreOffice zeigt: ' + expected)
            }
        }
    })

    test(`Textrahmen: Rahmen im Editor gelöscht — Inhalt bleibt in der Datei, nichts geht kaputt: ${relPath}`, () => {
        // Löscht jemand den Rahmenblock, steht sein Platzhalter noch im Ankerabsatz: der Rahmen bleibt erhalten
        const result = edit(relPath, (content) => {
            content.content = content.content.filter((node) => node.type !== 'box')
        })
        const texts = findAll(result.again, 'paragraph').map(plainText)
        assert.ok(texts.includes('Checkliste im Rahmen'))
        assert.ok(texts.includes('Absatz nach dem Rahmen.'))
        if (hasLibreOffice()) assert.ok(printedText(result.saved, ext).includes('Checkliste im Rahmen'))
    })
}

// ─────────────────────────── Tabellenspalten ───────────────────────────

/** Tabellenbefehl des Editors ausführen: Cursor in Zelle (Zeile, Spalte) der n-ten Tabelle */
function runTableCommand(content, tableIndex, rowIndex, colIndex, ...commands) {
    let state = EditorState.create({ doc: schema.nodeFromJSON(content) })
    for (const command of commands) {
        let pos = null
        let seen = -1
        state.doc.descendants((node, at) => {
            if (pos != null) return false
            if (node.type.name !== 'table') return true
            if (++seen !== tableIndex) return false
            let cursor = at + 1
            for (let r = 0; r < rowIndex; r++) cursor += node.child(r).nodeSize
            cursor += 1
            for (let c = 0; c < colIndex; c++) cursor += node.child(rowIndex).child(c).nodeSize
            pos = cursor + 2 // in den ersten Absatz der Zelle
            return false
        })
        assert.ok(pos != null, 'Tabelle gefunden')
        state = state.apply(state.tr.setSelection(TextSelection.create(state.doc, pos)))
        let next = null
        const ok = command(state, (tr) => { next = state.apply(tr) })
        assert.ok(ok && next, 'Befehl ist an dieser Stelle möglich')
        state = next
    }
    state.doc.check()
    return state.doc.toJSON()
}

/** Zelle beschriften (neue Zellen sind leer: ein leerer Absatz) */
function setCellText(table, row, col, text) {
    const paragraph = table.content[row].content[col].content[0]
    paragraph.content = [{ type: 'text', text }]
}

/** Spaltenbreiten der n-ten Tabelle aus der Datei */
function columnWidths(bytes, ext, tableIndex) {
    const doc = openPackage(bytes).readXml(MAIN_PART[ext])
    if (ext === 'docx') {
        const tbl = descendants(doc.documentElement, NS.w, 'tbl')[tableIndex]
        const grid = descendants(tbl, NS.w, 'tblGrid')[0]
        return descendants(grid, NS.w, 'gridCol').map((col) => Number(attr(col, NS.w, 'w')))
    }
    const table = descendants(doc.documentElement, NS.table, 'table')[tableIndex]
    const widths = []
    for (const col of descendants(table, NS.table, 'table-column')) {
        const repeat = Number(attr(col, NS.table, 'number-columns-repeated')) || 1
        for (let i = 0; i < repeat; i++) widths.push(attr(col, NS.table, 'style-name'))
    }
    return widths
}

const sum = (list) => list.reduce((total, value) => total + value, 0)

/** Erste schlichte Tabelle (keine verbundenen Zellen) der obersten Ebene: ihr Index unter allen Tabellen */
function firstSimpleTable(content) {
    const tables = findAll(content, 'table')
    const index = tables.findIndex((table) => !table.attrs.fixed && table.content.length >= 2 && table.content[0].content.length >= 2
        && table.content.every((row) => row.content.every((cell) => (cell.attrs.colspan || 1) === 1 && (cell.attrs.rowspan || 1) === 1)))
    assert.ok(index >= 0, 'Testdatei hat eine schlichte Tabelle')
    return index
}

for (const relPath of ['poi/IllustrativeCases.docx', 'libreoffice/IllustrativeCases.odt', 'poi/TestTableColumns.docx', 'libreoffice/TestTableColumns.odt', 'eigene/textrahmen.odt', 'eigene/textrahmen.docx']) {
    const ext = extOf(relPath)

    test(`Tabelle: Spalte einfügen: ${relPath}`, () => {
        let index = 0
        let before = null
        const result = edit(relPath, (content) => {
            index = firstSimpleTable(content)
            before = tableTexts(findAll(content, 'table')[index])
            const changed = runTableCommand(content, index, 0, 0, addColumnAfter)
            const table = findAll(changed, 'table')[index]
            table.content.forEach((row, r) => setCellText(table, r, 1, 'NEU' + r))
            return changed
        })
        assert.deepEqual(compareParts(result.bytes, result.saved).different, [MAIN_PART[ext]], 'nur der Hauptteil ändert sich')
        const table = findAll(result.again, 'table')[index]
        const expected = before.map((row, r) => [row[0], 'NEU' + r, ...row.slice(1)])
        assert.deepEqual(tableTexts(table), expected, 'neue Spalte steht an zweiter Stelle, der Rest ist unverändert')
        assert.equal(table.attrs.fixed, false, 'die Tabelle bleibt eine schlichte Tabelle')
        // Spaltenangaben der Datei passen zur neuen Spaltenzahl; die Tabelle bleibt so breit wie vorher
        const widthsBefore = columnWidths(result.bytes, ext, index)
        const widthsAfter = columnWidths(result.saved, ext, index)
        assert.equal(widthsAfter.length, before[0].length + 1)
        if (ext === 'docx' && widthsBefore.length) assert.ok(Math.abs(sum(widthsAfter) - sum(widthsBefore)) <= widthsAfter.length, 'Gesamtbreite bleibt')
        // Alle anderen Tabellen bleiben wie sie waren
        const others = (content) => findAll(content, 'table').filter((_, i) => i !== index).map(tableTexts)
        assert.deepEqual(others(result.again), others(result.before))
        if (hasLibreOffice()) {
            const printed = printedText(result.saved, ext)
            for (let r = 0; r < before.length; r++) assert.ok(printed.includes('NEU' + r), 'LibreOffice zeigt die neue Zelle NEU' + r)
        }
    })

    test(`Tabelle: Spalte löschen: ${relPath}`, () => {
        let index = 0
        let before = null
        const result = edit(relPath, (content) => {
            index = firstSimpleTable(content)
            const table = findAll(content, 'table')[index]
            // Unverwechselbare Texte, damit sich das Ergebnis in LibreOffice prüfen lässt
            table.content.forEach((row, r) => row.content.forEach((cell, c) => setCellText(table, r, c, `Z${r}S${c}`)))
            before = tableTexts(table)
            return runTableCommand(content, index, 0, 0, deleteColumn)
        })
        const table = findAll(result.again, 'table')[index]
        assert.deepEqual(tableTexts(table), before.map((row) => row.slice(1)), 'die erste Spalte ist weg, der Rest steht')
        assert.equal(columnWidths(result.saved, ext, index).length, before[0].length - 1)
        if (ext === 'docx') {
            const widthsBefore = columnWidths(result.bytes, ext, index)
            const widthsAfter = columnWidths(result.saved, ext, index)
            if (widthsBefore.length) assert.ok(Math.abs(sum(widthsAfter) - sum(widthsBefore)) <= widthsAfter.length, 'Gesamtbreite bleibt')
        }
        if (hasLibreOffice()) {
            const printed = printedText(result.saved, ext)
            assert.ok(printed.includes('Z0S1') && printed.includes('Z1S1'), 'LibreOffice zeigt die verbliebene Spalte')
            assert.ok(!printed.includes('Z0S0') && !printed.includes('Z1S0'), 'die gelöschte Spalte ist auch in LibreOffice weg')
        }
    })

    test(`Tabelle: Zeilen und Spalten gemischt einfügen und löschen: ${relPath}`, () => {
        let index = 0
        let expected = null
        const result = edit(relPath, (content) => {
            index = firstSimpleTable(content)
            const table = findAll(content, 'table')[index]
            table.content.forEach((row, r) => row.content.forEach((cell, c) => setCellText(table, r, c, `Z${r}S${c}`)))
            // Spalte vor der ersten, Zeile hinter der ersten, letzte Spalte löschen, letzte Zeile löschen
            const cols = table.content[0].content.length
            const rows = table.content.length
            let changed = runTableCommand(content, index, 0, 0, addColumnBefore, addRowAfter)
            changed = runTableCommand(changed, index, 0, cols, deleteColumn)
            changed = runTableCommand(changed, index, rows, 0, deleteRow)
            const after = findAll(changed, 'table')[index]
            after.content.forEach((row, r) => row.content.forEach((cell, c) => {
                if (!(cell.content || []).map(plainText).join('')) setCellText(after, r, c, `N${r}N${c}`)
            }))
            expected = tableTexts(after)
            return changed
        })
        const table = findAll(result.again, 'table')[index]
        assert.deepEqual(tableTexts(table), expected)
        assert.equal(columnWidths(result.saved, ext, index).length, expected[0].length)
        // Noch einmal öffnen und unverändert speichern: die Datei ist in sich stimmig
        const again = LOADERS[ext](result.saved)
        const diff = compareParts(result.saved, again.save(throughSchema(again.content)))
        assert.deepEqual([diff.different, diff.added, diff.removed], [[], [], []])
        if (hasLibreOffice()) {
            const printed = printedText(result.saved, ext)
            for (const text of expected.flat()) assert.ok(printed.includes(text), 'LibreOffice zeigt ' + text)
        }
    })
}

/** Tabelle mit verbundenen oder überspannenden Zellen (dort bietet der Editor keine Spaltenbefehle an) */
const spanned = (table) => table.attrs.fixed || table.content.some((row) => row.content.some((cell) => (cell.attrs.colspan || 1) > 1 || (cell.attrs.rowspan || 1) > 1))

for (const relPath of ['poi/TestTableColumns.docx', 'libreoffice/TestTableColumns.odt']) {
    const ext = extOf(relPath)

    test(`Tabelle mit verbundenen Zellen: bleibt fest, Text darin lässt sich ändern: ${relPath}`, () => {
        let index = -1
        const result = edit(relPath, (content) => {
            const tables = findAll(content, 'table')
            index = tables.findIndex(spanned)
            assert.ok(index >= 0, 'Testdatei hat eine Tabelle mit verbundenen Zellen')
            const cell = tables[index].content[0].content[0]
            appendText(cell.content[0], ' ' + MARKER)
        })
        const table = findAll(result.again, 'table')[index]
        assert.ok(spanned(table), 'die Zellen sind weiter verbunden')
        assert.ok(tableTexts(table)[0][0].endsWith(MARKER))
        const shape = (content) => findAll(content, 'table')[index].content.map((row) => row.content.map((cell) => [cell.attrs.colspan || 1, cell.attrs.rowspan || 1]))
        assert.deepEqual(shape(result.again), shape(result.before), 'Aufbau der Tabelle ist unverändert')
        assert.deepEqual(columnWidths(result.saved, ext, index), columnWidths(result.bytes, ext, index))
    })
}
