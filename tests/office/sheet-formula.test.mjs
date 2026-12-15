// tests/office/sheet-formula.test.mjs
//
// Bausteine des Tabelleneditors ohne Datei: Formeltext (Bezüge, gemeinsame Formeln,
// OpenFormula ↔ Excel), Eingaben, Zahlen- und Datumsformate, Gitterachse.

import { test } from 'node:test'
import assert from 'node:assert/strict'
import { openPackage } from '../../src/core/lib/office/package.js'
import { kids, kid, NS } from '../../src/core/lib/office/xml.js'
import {
    tokenize, joinTokens, shiftFormula, odsFormulaToA1, a1ToOdsFormula, colName, colIndex, cellName, parseCellName,
    parseRangeName, formulaRanges, formulaFunctions,
} from '../../src/core/lib/office/sheet-formula.js'
import {
    parseInput, formatValue, serialFromParts, partsFromSerial, isoFromSerial, serialFromIso, normalizeFormulaInput,
    formatForHint, dayFractionFromDuration, durationFromDayFraction,
} from '../../src/core/lib/office/sheet-format.js'
import { Axis } from '../../src/core/lib/office/sheet-axis.js'
import { loadSheetDocument } from '../../src/core/lib/office/sheet-load.js'
import { fixture, fixtures, load } from './helpers.mjs'

test('Spaltennamen und Zellnamen', () => {
    assert.equal(colName(0), 'A')
    assert.equal(colName(25), 'Z')
    assert.equal(colName(26), 'AA')
    assert.equal(colName(16383), 'XFD')
    assert.equal(colIndex('XFD'), 16383)
    assert.equal(cellName(2, 1), 'B3')
    assert.deepEqual(parseCellName('$C$10'), { row: 9, col: 2 })
    assert.equal(parseCellName('XFE1'), null)
    assert.deepEqual(parseRangeName('B2:A1'), { row1: 0, col1: 0, row2: 1, col2: 1 })
})

test('Formel zerlegen und unverändert zusammensetzen', () => {
    const formulas = [
        'SUM(A1:A3)', "'Mein Blatt'!A1+Tabelle2!$B$2*2", 'IF(A1>5,"groß","klein")', '"a""b"&A1', 'SUM(A:A)/ROWS(1:3)',
        'A1 + B1', 'LOG10(100)', 'DAYS360(A1,B1)', '-1.5E3+.5', 'Summe*2', '{1,2;3,4}', '#REF!+1', 'Table1[Spalte]',
    ]
    for (const f of formulas) assert.equal(joinTokens(tokenize(f)), f, f)
    const types = (f) => tokenize(f).filter((t) => t.type !== 'ws' && t.type !== 'op').map((t) => t.type + ':' + t.text)
    assert.deepEqual(types('LOG10(100)'), ['func:LOG10', 'num:100'])
    assert.deepEqual(types('A1B'), ['name:A1B'])
    assert.deepEqual(types("'Mein Blatt'!A1"), ["ref:'Mein Blatt'!A1"])
    assert.deepEqual(types('Table1[Spalte]'), ['name:Table1', 'unsupported:[Spalte]'])
    assert.deepEqual(formulaFunctions(tokenize('SUM(A1,_xlfn.IFS(A2,1))')), ['SUM', 'IFS'])
})

test('Bezüge verschieben (gemeinsame Formeln)', () => {
    assert.equal(shiftFormula('B2+$B$2+B$2+$B2', 1, 2), 'D3+$B$2+D$2+$B3')
    assert.equal(shiftFormula('SUM(A1:B2)', 3, 0), 'SUM(A4:B5)')
    assert.equal(shiftFormula('Tabelle2!A1', 0, 1), 'Tabelle2!B1')
    assert.equal(shiftFormula('A1', -1, 0), '#REF!')
    assert.equal(shiftFormula('"A1"&A1', 0, 1), '"A1"&B1')
    assert.equal(shiftFormula('SUM(A:A)', 0, 1), 'SUM(B:B)')
})

test('Bezüge einer Formel als Rechtecke, auch ganze Spalten und Namen', () => {
    const r = formulaRanges(tokenize('SUM(A1:B2,C:C)+Summe'), 'Blatt1', (n) => (n === 'Summe' ? { sheet: 'Blatt1', row1: 3, col1: 0, row2: 3, col2: 0 } : null))
    assert.equal(r.length, 3)
    assert.deepEqual(r[0], { sheet: 'Blatt1', row1: 0, row2: 1, col1: 0, col2: 1 })
    assert.equal(r[1].row2, 1048575)
    assert.deepEqual([r[2].row1, r[2].col1], [3, 0])
})

test('OpenFormula: Umwandlung hin und zurück', () => {
    const pairs = [
        ['SUM([.A1:.A3])', 'SUM(A1:A3)'],
        ['[.A4]+[$Tabelle2.A1]', 'A4+Tabelle2!A1'],
        ["SUM([$'Mein Blatt'.B2:.C3])", "SUM('Mein Blatt'!B2:C3)"],
        ['IF([.A1]>5;"groß";"klein")', 'IF(A1>5,"groß","klein")'],
        ['SUM([.A:.A])', 'SUM(A:A)'],
        ['SUM([.$B$2:.$B$9])', 'SUM($B$2:$B$9)'],
        ['MATRIX({1;2|3;4})', 'MATRIX({1,2;3,4})'],
        ['"a;b"&[.A1]', '"a;b"&A1'],
        ['TRUE()', 'TRUE()'],
    ]
    for (const [ods, a1] of pairs) {
        assert.equal(odsFormulaToA1(ods), a1, ods)
        assert.equal(a1ToOdsFormula(a1), ods.replace(/\$\.\$/g, '.$'), a1)
    }
    // dreidimensionale Bezüge sind nicht darstellbar
    assert.equal(odsFormulaToA1('SUM([$Sheet1.A1:$Sheet3.A1])'), null)
})

test('OpenFormula: alle Formeln der ODS-Dateien überstehen den Hin- und Rückweg', () => {
    let checked = 0
    for (const file of fixtures('ods')) {
        const pkg = openPackage(load(file.path))
        const root = pkg.readXml('content.xml').documentElement
        const all = root.getElementsByTagNameNS(NS.table, 'table-cell')
        for (let i = 0; i < all.length; i++) {
            const f = all[i].getAttributeNS(NS.table, 'formula')
            if (!f || !f.startsWith('of:=')) continue
            const body = f.slice(4)
            const a1 = odsFormulaToA1(body)
            if (a1 === null) continue
            checked++
            const back = a1ToOdsFormula(a1)
            // LibreOffice schreibt Leerzeichen hinter Trennern und "$" vor dem Blatt immer; Bedeutung muss gleich sein
            // COM.MICROSOFT.-Vorsatz (Excel-Fassung einer Funktion) lassen wir beim Lesen weg
            const norm = (s) => s.replace(/\s+/g, '').replace(/\[\$?(\.)/g, '[$1').replace(/COM\.MICROSOFT\./g, '')
            assert.equal(norm(back), norm(body), file.name + ': ' + body)
        }
    }
    assert.ok(checked > 1500, 'geprüfte Formeln: ' + checked)
})

test('Gemeinsame Formeln (XLSX) ergeben dieselben Formeln wie die ODS-Fassung derselben Tabelle', () => {
    for (const name of ['shared_formulas', 'sample', 'SampleSS']) {
        const x = loadSheetDocument(fixture(`poi/${name}.xlsx`), 'xlsx')
        const o = loadSheetDocument(fixture(`libreoffice/${name}.ods`), 'ods')
        let compared = 0
        x.sheets.forEach((sx, i) => {
            for (const [key, cx] of sx.cells) {
                if (!cx.f) continue
                const co = o.sheets[i].cells.get(key)
                assert.ok(co?.f, `${name}: Formel fehlt in ODS an ${cellName(Math.floor(key / 16384), key % 16384)}`)
                const norm = (s) => s.replace(/\s+/g, '').replace(/TRUE\(\)/g, 'TRUE').replace(/FALSE\(\)/g, 'FALSE')
                assert.equal(norm(co.f), norm(cx.f), `${name} ${cellName(Math.floor(key / 16384), key % 16384)}`)
                compared++
            }
        })
        assert.ok(compared > 0, name)
    }
    const shared = loadSheetDocument(fixture('poi/shared_formulas.xlsx'), 'xlsx')
    const sh = shared.sheets[0]
    // Master A2 = B2, Abhängige verschoben: A41 = B41
    assert.equal(sh.get(1, 0).f, 'B2')
    assert.equal(sh.get(40, 0).f, 'B41')
})

test('Eingaben auf Deutsch', () => {
    const p = (text) => parseInput(text, { locale: 'de' })
    assert.deepEqual(p(''), { kind: 'empty' })
    assert.deepEqual(p('12,5'), { kind: 'number', value: 12.5 })
    assert.deepEqual(p('1.234,5'), { kind: 'number', value: 1234.5 })
    assert.deepEqual(p('-3'), { kind: 'number', value: -3 })
    assert.deepEqual(p('Text'), { kind: 'text', value: 'Text' })
    assert.deepEqual(p("'007"), { kind: 'text', value: '007' })
    assert.deepEqual(p('wahr'), { kind: 'bool', value: true })
    assert.deepEqual(p('5 %'), { kind: 'number', value: 0.05, hint: 'percent' })
    assert.deepEqual(p('12,50 €'), { kind: 'number', value: 12.5, hint: 'currency:€' })
    assert.equal(p('=SUM(A1:A3)').formula, 'SUM(A1:A3)')
    assert.equal(p('=SUMME(A1;A2)').formula, 'SUM(A1,A2)')
    assert.equal(p('=RUNDEN(1,5;0)').formula, 'ROUND(1.5,0)')
    assert.equal(p('=a1+b2').formula, 'A1+B2')
    const d = p('24.12.2026')
    assert.equal(d.kind, 'date')
    assert.equal(d.value, serialFromParts(2026, 12, 24))
    assert.equal(p('24.12.26').value, serialFromParts(2026, 12, 24))
    assert.equal(p('31.2.2026').kind, 'text')
    assert.equal(p('2026-12-24').value, serialFromParts(2026, 12, 24))
    assert.equal(p('24.12.2026 10:30').value, serialFromParts(2026, 12, 24, 10, 30))
    assert.equal(p('10:30').hint, 'time')
    assert.equal(p('1,2,3').kind, 'text')
})

test('Eingaben auf Englisch', () => {
    const p = (text) => parseInput(text, { locale: 'en' })
    assert.deepEqual(p('12.5'), { kind: 'number', value: 12.5 })
    assert.deepEqual(p('1,234.5'), { kind: 'number', value: 1234.5 })
    assert.deepEqual(p('1.5e3'), { kind: 'number', value: 1500 })
    assert.deepEqual(p('true'), { kind: 'bool', value: true })
    assert.equal(p('12/24/2026').value, serialFromParts(2026, 12, 24))
    assert.equal(p('=SUM(A1;A2)').formula, 'SUM(A1,A2)')
    assert.equal(p('=sum(a1:a3)').formula, 'SUM(A1:A3)')
    assert.equal(normalizeFormulaInput('IF(A1>1;"a;b";2)', 'de'), 'IF(A1>1,"a;b",2)')
    assert.equal(formatForHint('date', 'de'), 'dd.mm.yyyy')
    assert.equal(formatForHint('percent2'), '0.00%')
})

test('Datumsrechnung: 1900-System, 1904-System, ISO, Dauer', () => {
    assert.equal(serialFromParts(2026, 12, 24), 46380)
    assert.equal(serialFromParts(1900, 3, 1), 61)
    assert.equal(serialFromParts(2026, 12, 24, 0, 0, 0, true), 46380 - 1462)
    assert.deepEqual(partsFromSerial(46380.5), { year: 2026, month: 12, day: 24, hours: 12, minutes: 0, seconds: 0 })
    assert.equal(isoFromSerial(46380), '2026-12-24')
    assert.equal(isoFromSerial(46380.5), '2026-12-24T12:00:00')
    assert.equal(serialFromIso('2026-12-24T12:00:00'), 46380.5)
    assert.equal(serialFromIso('kein Datum'), null)
    assert.equal(dayFractionFromDuration('PT12H00M00S'), 0.5)
    assert.equal(durationFromDayFraction(0.5), 'PT12H00M00S')
})

test('Anzeigetext: Zahlen, Prozent, Währung, Datum, Sprache', () => {
    const f = (v, fmt, o) => formatValue(v, fmt, o)
    assert.equal(f(1234.5, '#,##0.00', { locale: 'en' }), '1,234.50')
    assert.equal(f(1234.5, '#,##0.00', { locale: 'de' }), '1.234,50')
    assert.equal(f(0.25, '0%'), '25%')
    assert.equal(f(12.5, '#,##0.00 "€"', { locale: 'de' }), '12,50 €')
    assert.equal(f(46380, 'dd.mm.yyyy'), '24.12.2026')
    assert.equal(f(46380, 'dd\\.mm\\.yyyy'), '24.12.2026')
    assert.equal(f(46380.5, 'yyyy-mm-dd hh:mm'), '2026-12-24 12:00')
    assert.equal(f(0.1 + 0.2, null), '0.3')
    assert.equal(f(true, null, { locale: 'de' }), 'WAHR')
    assert.equal(f({ error: '#DIV/0!' }, null), '#DIV/0!')
    assert.equal(f(null, '0.00'), '')
    assert.equal(f('Text', '0.00'), 'Text')
})

test('Zahlenformate: DateFormatTests.xlsx und .ods (TEXT-Funktion von Excel/LibreOffice als Maßstab)', () => {
    for (const [path, ext, minRate] of [['poi/DateFormatTests.xlsx', 'xlsx', 0.9], ['libreoffice/DateFormatTests.ods', 'ods', 0.85]]) {
        const doc = loadSheetDocument(fixture(path), ext)
        const s = doc.sheetByName('Tests')
        let n = 0
        let ok = 0
        for (let r = 0; r < s.rowCount; r++) {
            const a = s.get(r, 0)
            const b = s.get(r, 1)
            const c = s.get(r, 2)
            if (!a?.f || typeof b?.v !== 'string' || typeof c?.v !== 'number') continue
            n++
            if (formatValue(c.v, b.v, { date1904: doc.date1904 }) === a.v) ok++
        }
        console.log(`  Datumsformate ${ext}: ${ok}/${n} wie Excel/LibreOffice`)
        assert.ok(n >= 40, 'Zeilen: ' + n)
        assert.ok(ok / n >= minRate, `${ext}: ${ok}/${n}`)
    }
    // Anzeige der eingelesenen Datumszellen (Spalte C hat echte Datumswerte)
    const doc = loadSheetDocument(fixture('poi/DateFormatTests.xlsx'), 'xlsx')
    assert.equal(doc.date1904, true)
    const c = doc.sheetByName('Tests').get(5, 2)
    assert.equal(typeof c.v, 'number')
})

test('Gitterachse: Positionen und Umkehrung bei abweichenden Größen', () => {
    const axis = new Axis(20, new Map([[2, 50], [5, 0], [7, 30]]))
    assert.equal(axis.offset(0), 0)
    assert.equal(axis.offset(2), 40)
    assert.equal(axis.offset(3), 90)
    assert.equal(axis.offset(5), 130)
    assert.equal(axis.offset(6), 130)
    assert.equal(axis.offset(8), 180)
    for (let i = 0; i < 12; i++) {
        if (axis.size(i) === 0) continue
        assert.equal(axis.indexAt(axis.offset(i), 100), i)
        assert.equal(axis.indexAt(axis.offset(i) + axis.size(i) - 1, 100), i)
    }
    const big = new Axis(24)
    assert.equal(big.offset(50000), 1200000)
    assert.equal(big.indexAt(1200000, 60000), 50000)
    assert.equal(big.total(1048576), 1048576 * 24)
})

test('Kopfzeilen: kid/kids bleiben für andere Tests nutzbar', () => {
    const pkg = openPackage(fixture('poi/sample.xlsx'))
    assert.ok(kid(pkg.readXml('xl/workbook.xml').documentElement, NS.s, 'sheets'))
    assert.ok(kids(pkg.readXml('xl/workbook.xml').documentElement, NS.s, 'sheets').length)
})
