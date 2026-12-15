// tests/office/sheet-vordruck.test.mjs
//
// Vordrucke ausfüllen: ein Eintrag in eine leere Zelle übernimmt das Format,
// das die Datei für diese Stelle vorsieht — die Vorlage der leeren Zelle selbst
// oder das Standardformat ihrer Spalte bzw. Zeile. Sonst verlöre die Zelle beim
// Speichern Rahmen und Zahlenformat, und LibreOffice zeigte z.B. ein Datum, wo
// eine Zahl eingegeben wurde.
//
// Testdatei `eigene/tabelle-vordruck.*` (aus LibreOffice, Quelle .fods):
// Spalte A mit Datumsformat, Spalte B mit Rahmen und Fettschrift, Spalte C mit
// Währungsformat; Zeile 2 ist leer.

import { test } from 'node:test'
import assert from 'node:assert/strict'
import { loadSheetDocument } from '../../src/core/lib/office/sheet-load.js'
import { openPackage } from '../../src/core/lib/office/package.js'
import { fixture, hasLibreOffice, libreOfficeConvert } from './helpers.mjs'

const open = (bytes, ext) => loadSheetDocument(bytes, ext, { locale: 'de' })
const text = (bytes, part) => new TextDecoder().decode(openPackage(bytes).read(part))

/**
 * Zeilen der CSV, wie LibreOffice das Blatt zeigt (Felder ohne Anführungszeichen).
 * Mit „Zellinhalt wie angezeigt“ — sonst gibt LibreOffice Zahlen ohne ihr Format aus.
 */
function csvRows(bytes, ext) {
    const csv = libreOfficeConvert(bytes, ext, 'csv:Text - txt - csv (StarCalc):44,34,76,1,,0,false,true,true').toString('utf8')
    return csv.split('\n').map((line) => [...line.matchAll(/"([^"]*)"|([^,]+)|(?<=,|^)(?=,|$)/g)].map((m) => m[1] ?? m[2] ?? ''))
}

test('ODS-Vordruck: Eintrag in leere Zellen übernimmt das Spaltenformat', () => {
    const bytes = fixture('eigene/tabelle-vordruck.ods')
    const doc = open(bytes, 'ods')
    doc.setCell(0, 1, 0, '14.12.2026')
    doc.setCell(0, 1, 1, 'Zimmer')
    doc.setCell(0, 1, 2, '12,5')
    // Schon vor dem Speichern zeigt der Editor die Werte im Format der Spalte
    assert.equal(doc.getCell(0, 1, 0).text, '14.12.2026')
    assert.equal(doc.getCell(0, 1, 2).text, '12,50 €')
    assert.equal(doc.getCell(0, 1, 1).style?.bold, true, 'Fettschrift der Spalte B gilt für die neue Zelle')

    const saved = doc.toBytes()
    const again = open(saved, 'ods')
    assert.equal(again.getCell(0, 1, 0).text, '14.12.2026')
    assert.equal(again.getCell(0, 1, 1).v, 'Zimmer')
    assert.equal(again.getCell(0, 1, 2).v, 12.5)
    assert.equal(again.getCell(0, 1, 2).text, '12,50 €')
    // Die vorhandenen Zeilen sind unverändert
    assert.equal(again.getCell(0, 2, 2).text, '99,50 €')
    // Keine neue Zellvorlage nötig: die Zellen stehen weiter unter dem Format ihrer Spalte
    assert.ok(!/oserpC/.test(text(saved, 'content.xml')), 'es wurde keine eigene Vorlage angelegt')

    if (hasLibreOffice()) {
        const rows = csvRows(saved, 'ods')
        assert.deepEqual(rows[1], ['14.12.2026', 'Zimmer', '12,50 €'], 'LibreOffice zeigt die Einträge im Format der Spalte')
        assert.deepEqual(rows[2], ['15.01.2026', 'Muster', '99,50 €'])
    }
})

test('ODS-Vordruck: eine Zahl in der Datumsspalte zeigt der Editor wie LibreOffice als Datum', () => {
    const doc = open(fixture('eigene/tabelle-vordruck.ods'), 'ods')
    doc.setCell(0, 1, 0, '46370')
    assert.equal(doc.getCell(0, 1, 0).text, '14.12.2026')
    if (hasLibreOffice()) assert.equal(csvRows(doc.toBytes(), 'ods')[1][0], '14.12.2026')
})

test('ODS-Vordruck: leere Zelle mit eigener Vorlage behält sie beim Ausfüllen und beim Leeren', () => {
    // Zeile 2 mit eigener Vorlage je Zelle statt Spaltenstandard (so schreibt LibreOffice abweichende Zellen)
    const pkg = openPackage(fixture('eigene/tabelle-vordruck.ods'))
    const xml = pkg.readText('content.xml')
    const emptyRow = '<table:table-cell table:number-columns-repeated="3"/>'
    assert.ok(xml.includes(emptyRow), 'Testdatei hat die leere Zeile')
    pkg.write('content.xml', xml.replace(emptyRow, '<table:table-cell table:style-name="ceKopf"/><table:table-cell table:style-name="ceBetrag"/><table:table-cell/>'))
    const bytes = pkg.save()

    const doc = open(bytes, 'ods')
    doc.setCell(0, 1, 0, 'Summe')
    doc.setCell(0, 1, 1, '7')
    assert.equal(doc.getCell(0, 1, 1).text, '7,00 €', 'das Währungsformat der leeren Zelle gilt für den Eintrag')
    let saved = doc.toBytes()
    let content = text(saved, 'content.xml')
    assert.match(content, /<table:table-cell table:style-name="ceKopf"[^>]*office:value-type="string"[^>]*><text:p>Summe<\/text:p>/, 'Vorlage ceKopf bleibt an der Zelle')
    assert.match(content, /<table:table-cell table:style-name="ceBetrag"[^>]*office:value="7"/, 'Vorlage ceBetrag bleibt an der Zelle')
    if (hasLibreOffice()) assert.deepEqual(csvRows(saved, 'ods')[1].slice(0, 2), ['Summe', '7,00 €'])

    // Wieder leeren: die Formatierung der Zellen bleibt in der Datei
    const second = open(saved, 'ods')
    second.setCell(0, 1, 0, '')
    second.setCell(0, 1, 1, '')
    saved = second.toBytes()
    content = text(saved, 'content.xml')
    assert.match(content, /<table:table-cell table:style-name="ceKopf"\/><table:table-cell table:style-name="ceBetrag"\/>/, 'geleerte Zellen behalten ihre Vorlage')

    // Rückgängig nach dem Ausfüllen: die Datei ist wieder wie vorher
    const third = open(bytes, 'ods')
    third.setCell(0, 1, 0, 'Summe')
    third.undo()
    assert.match(text(third.toBytes(), 'content.xml'), /<table:table-cell table:style-name="ceKopf"\/><table:table-cell table:style-name="ceBetrag"\/><table:table-cell\/>/, 'die Zeile steht wieder wie in der Vorlage')
})

test('ODS-Vordruck: Datum in einer Zelle mit Rahmen — Rahmen bleibt, Datumsformat kommt dazu', () => {
    const doc = open(fixture('eigene/tabelle-vordruck.ods'), 'ods')
    doc.setCell(0, 1, 1, '14.12.2026')
    const saved = doc.toBytes()
    const again = open(saved, 'ods')
    assert.equal(again.getCell(0, 1, 1).text, '14.12.2026')
    assert.equal(again.getCell(0, 1, 1).style?.bold, true, 'Fettschrift der Spalte bleibt')
    if (hasLibreOffice()) assert.equal(csvRows(saved, 'ods')[1][1], '14.12.2026')
})

test('XLSX-Vordruck: Eintrag in eine leere Zelle übernimmt das Spaltenformat (<col style>)', () => {
    // Leere Zellen der Zeile 2 entfernen und ihr Format an die Spalten hängen — so speichert Excel ganze formatierte Spalten
    const pkg = openPackage(fixture('eigene/tabelle-vordruck.xlsx'))
    let xml = pkg.readText('xl/worksheets/sheet1.xml')
    const styles = {}
    xml = xml.replace(/<c r="([ABC])2" s="(\d+)"[^>]*\/>/g, (all, col, s) => { styles[col] = s; return '' })
    assert.deepEqual(Object.keys(styles).sort(), ['A', 'B', 'C'], 'Testdatei hat leere formatierte Zellen in Zeile 2')
    xml = xml.replace(/<cols>.*?<\/cols>/s, '<cols>' + ['A', 'B', 'C'].map((col, i) => `<col min="${i + 1}" max="${i + 1}" width="15.32" customWidth="true" style="${styles[col]}"/>`).join('') + '</cols>')
    pkg.write('xl/worksheets/sheet1.xml', xml)
    const bytes = pkg.save()

    const doc = open(bytes, 'xlsx')
    assert.equal(doc.getCell(0, 1, 2), null, 'C2 ist leer und steht nicht in der Datei')
    doc.setCell(0, 1, 0, '14.12.2026')
    doc.setCell(0, 1, 1, 'Zimmer')
    doc.setCell(0, 1, 2, '12,5')
    assert.match(doc.getCell(0, 1, 2).text, /^12,50\s€$/)
    const saved = doc.toBytes()
    const sheet = text(saved, 'xl/worksheets/sheet1.xml')
    for (const col of ['A', 'B', 'C']) assert.match(sheet, new RegExp(`<c r="${col}2"[^>]* s="${styles[col]}"`), `${col}2 trägt das Format seiner Spalte`)
    const again = open(saved, 'xlsx')
    assert.equal(again.getCell(0, 1, 2).v, 12.5)
    assert.match(again.getCell(0, 1, 2).text, /^12,50\s€$/)
    if (hasLibreOffice()) {
        const row = csvRows(saved, 'xlsx')[1]
        assert.equal(row[0], '14.12.2026')
        assert.equal(row[1], 'Zimmer')
        assert.match(row[2], /^12,50\s€$/)
    }
})

test('XLSX-Vordruck: leere formatierte Zelle behält ihr Format beim Ausfüllen', () => {
    const bytes = fixture('eigene/tabelle-vordruck.xlsx')
    const before = text(bytes, 'xl/worksheets/sheet1.xml')
    const s = /<c r="C2" s="(\d+)"/.exec(before)[1]
    const doc = open(bytes, 'xlsx')
    doc.setCell(0, 1, 2, '12,5')
    const saved = doc.toBytes()
    assert.match(text(saved, 'xl/worksheets/sheet1.xml'), new RegExp(`<c r="C2"[^>]* s="${s}"`))
    if (hasLibreOffice()) assert.match(csvRows(saved, 'xlsx')[1][2], /^12,50\s€$/)
})

// Testdatei `eigene/tabelle-abschnitte.ods` (aus LibreOffice, Quelle .fods): vier
// Spalten mit Formaten aus mehreren Abschnitten — Währung mit eigenem
// Minus-Abschnitt, „null“ als Wort, Uhrzeit mit Text-Abschnitt, vier Abschnitte.
// ODF legt jeden Abschnitt als eigenes Format ab (style:map); gelesen wurde
// früher nur der letzte, sodass neue Werte falsch angezeigt wurden (50 → „-50,00 €“).

test('ODS: Formate mit mehreren Abschnitten gelten für neu eingegebene Werte', () => {
    const bytes = fixture('eigene/tabelle-abschnitte.ods')
    const doc = open(bytes, 'ods')
    // Vorhandene Zellen: wie LibreOffice sie zeigt
    assert.equal(doc.getCell(0, 1, 0).text, '1.234,50 €')
    assert.equal(doc.getCell(0, 2, 0).text, '-1.234,50 €')
    assert.equal(doc.getCell(0, 3, 1).text, 'null')

    // Vorhandene Zellen überschreiben: das Format der Zelle gilt für den neuen Wert
    doc.setCell(0, 2, 0, '50')
    doc.setCell(0, 1, 0, '-3')
    doc.setCell(0, 1, 1, '0')
    doc.setCell(0, 3, 1, '-7')
    doc.setCell(0, 3, 2, '0,5')
    doc.setCell(0, 1, 3, '0')
    doc.setCell(0, 3, 3, '2,25')
    doc.setCell(0, 2, 4, '=A3*2')
    assert.equal(doc.getCell(0, 2, 0).text, '50,00 €', 'positiver Wert ohne Minuszeichen')
    assert.equal(doc.getCell(0, 1, 0).text, '-3,00 €')
    assert.equal(doc.getCell(0, 1, 1).text, 'null')
    assert.equal(doc.getCell(0, 3, 1).text, 'minus 7')
    assert.equal(doc.getCell(0, 3, 2).text, '12:00')
    assert.equal(doc.getCell(0, 1, 3).text, 'nichts')
    assert.equal(doc.getCell(0, 3, 3).text, '+2,3')

    const saved = doc.toBytes()
    assert.ok(!/oserpC/.test(text(saved, 'content.xml')), 'die Formate der Datei bleiben, es entsteht keine eigene Vorlage')
    const again = open(saved, 'ods')
    assert.equal(again.getCell(0, 2, 0).text, '50,00 €')
    assert.equal(again.getCell(0, 3, 1).text, 'minus 7')
    assert.equal(again.getCell(0, 4, 3).text, 'Text: abc', 'unberührter Text samt festem Vorsatz')

    if (hasLibreOffice()) {
        const rows = csvRows(saved, 'ods')
        assert.deepEqual(rows[1].slice(0, 4), ['-3,00 €', 'null', '18:00', 'nichts'])
        assert.deepEqual(rows[2].slice(0, 5), ['50,00 €', 'minus 1.235', '12:00', '-1234,5', '100'])
        assert.deepEqual(rows[3].slice(0, 4), ['0,00 €', 'minus 7', '12:00', '+2,3'])
    }
})
