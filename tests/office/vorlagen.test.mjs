// tests/office/vorlagen.test.mjs
//
// Die leeren Vorlagen hinter „Neues Textdokument / Neue Tabelle / Neue
// Präsentation“ (backend/templates-default/office/leer.*): Jede muss sich mit
// dem eingebauten Editor öffnen, füllen und speichern lassen, und ein echtes
// LibreOffice muss das Ergebnis lesen können.

import { test } from 'node:test'
import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'
import { join, dirname } from 'node:path'
import { fileURLToPath } from 'node:url'
import { loadDocx } from '../../src/core/lib/office/text-docx.js'
import { loadOdt } from '../../src/core/lib/office/text-odt.js'
import { createTextSchema } from '../../src/core/lib/office/text-schema.js'
import { loadSheetDocument } from '../../src/core/lib/office/sheet-load.js'
import { loadSlidesDocument } from '../../src/core/lib/office/slides-load.js'
import { compareParts, hasLibreOffice, libreOfficeConvert, libreOfficeText } from './helpers.mjs'

const TEMPLATES = join(dirname(fileURLToPath(import.meta.url)), '..', '..', 'backend', 'templates-default', 'office')
const template = (ext) => new Uint8Array(readFileSync(join(TEMPLATES, 'leer.' + ext)))
const schema = createTextSchema({ token: 'test' })
const MARKER = 'Erster Satz äöüß'
const unchanged = (diff) => assert.deepEqual([diff.equivalent, diff.different, diff.added, diff.removed], [[], [], [], []])

for (const [ext, open] of [['docx', loadDocx], ['odt', loadOdt]]) {
    test(`Leere Vorlage ${ext}: öffnen, schreiben, speichern`, () => {
        const bytes = template(ext)
        const doc = open(bytes)
        const content = schema.nodeFromJSON(doc.content)
        content.check()
        unchanged(compareParts(bytes, doc.save(content.toJSON())))

        // Text in den leeren ersten Absatz, dahinter ein neuer Absatz
        const edited = content.toJSON()
        const first = edited.content.findIndex((node) => node.type === 'paragraph')
        assert.ok(first >= 0, 'die Vorlage hat einen Absatz zum Hineinschreiben')
        edited.content[first].content = [{ type: 'text', text: MARKER }]
        edited.content.splice(first + 1, 0, { type: 'paragraph', content: [{ type: 'text', text: 'Zweiter Absatz' }] })
        const saved = doc.save(schema.nodeFromJSON(edited).toJSON())

        const again = open(saved)
        const texts = again.content.content.filter((node) => node.type === 'paragraph').map((node) => (node.content || []).map((item) => item.text || '').join(''))
        assert.deepEqual(texts.filter(Boolean), [MARKER, 'Zweiter Absatz'])
        if (hasLibreOffice()) {
            const text = libreOfficeText(saved, ext)
            assert.ok(text.includes(MARKER) && text.includes('Zweiter Absatz'), 'LibreOffice liest den neuen Text')
        }
    })
}

for (const ext of ['xlsx', 'ods']) {
    test(`Leere Vorlage ${ext}: öffnen, rechnen, speichern`, () => {
        const bytes = template(ext)
        unchanged(compareParts(bytes, loadSheetDocument(bytes, ext, { locale: 'de' }).toBytes()))

        const doc = loadSheetDocument(bytes, ext, { locale: 'de' })
        assert.ok(doc.sheets.length >= 1, 'die Vorlage hat ein Blatt')
        doc.setCell(0, 0, 0, 'Menge')
        doc.setCell(0, 1, 0, '12,5')
        doc.setCell(0, 2, 0, '7,5')
        doc.setCell(0, 3, 0, '=SUM(A2:A3)')
        assert.equal(doc.getCell(0, 3, 0).v, 20)
        const saved = doc.toBytes()

        const again = loadSheetDocument(saved, ext, { locale: 'de' })
        assert.equal(again.getCell(0, 0, 0).v, 'Menge')
        assert.equal(again.getCell(0, 1, 0).v, 12.5)
        assert.equal(again.getCell(0, 3, 0).f, 'SUM(A2:A3)')
        assert.equal(again.getCell(0, 3, 0).v, 20)
        if (hasLibreOffice()) {
            const lines = libreOfficeConvert(saved, ext, 'csv').toString('utf8').split('\n').map((line) => line.trim())
            assert.equal(lines[0], 'Menge')
            assert.equal(Number(lines[3].replace(',', '.')), 20, 'LibreOffice rechnet die Formel gleich')
        }
    })
}

for (const ext of ['pptx', 'odp']) {
    test(`Leere Vorlage ${ext}: öffnen, Text schreiben, Folie anlegen, speichern`, () => {
        const bytes = template(ext)
        unchanged(compareParts(bytes, loadSlidesDocument(bytes, ext).toBytes()))

        const doc = loadSlidesDocument(bytes, ext)
        assert.ok(doc.slides.length >= 1, 'die Vorlage hat eine Folie')
        // Text: in das erste Textfeld der Vorlage, sonst in ein neues Textfeld
        let shape = doc.slides[0].shapes.find((s) => (s.paragraphs || []).length && !s.readonly)
        if (!shape) {
            doc.addTextbox(0, {}, '')
            shape = doc.slides[0].shapes.find((s) => (s.paragraphs || []).length && !s.readonly)
        }
        assert.ok(shape, 'es gibt ein Textfeld zum Hineinschreiben')
        doc.setParagraphText(0, shape.id, 0, MARKER)
        const before = doc.slides.length
        doc.addSlide(0)
        assert.equal(doc.slides.length, before + 1)
        const saved = doc.toBytes()

        const again = loadSlidesDocument(saved, ext)
        assert.equal(again.slides.length, before + 1)
        assert.ok(again.slides[0].shapes.some((s) => (s.paragraphs || []).some((p) => p.text === MARKER)), 'der Text steht nach dem Speichern auf der ersten Folie')
        if (hasLibreOffice()) {
            const pdf = libreOfficeConvert(saved, ext, 'pdf')
            assert.ok(pdf.length > 1000 && pdf.subarray(0, 5).toString() === '%PDF-', 'LibreOffice öffnet die Datei und gibt sie als PDF aus')
            assert.ok(libreOfficeText(saved, ext).includes(MARKER), 'LibreOffice liest den neuen Text')
        }
    })
}
