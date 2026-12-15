// tests/office/slides-format.test.mjs
//
// Textformate und Absatzoperationen an einer eigenen kleinen Datei
// (fixtures/eigene/praesentation-formatiert.*, mit LibreOffice erzeugt) sowie
// der Schutz von Feldern in allen Testdateien.

import { test } from 'node:test'
import assert from 'node:assert/strict'
import { loadSlidesDocument } from '../../src/core/lib/office/slides-load.js'
import { FIELD_CHAR, BREAK_CHAR } from '../../src/core/lib/office/slides-core.js'
import { FIXTURES, load, compareParts } from './helpers.mjs'
import { allFiles, extOf, open, packageProblems } from './slides-helpers.mjs'

const OWN = (ext) => load(`${FIXTURES}/eigene/praesentation-formatiert.${ext}`)
const BOX = 1 // zweite Form der ersten Folie: Textfeld mit mehreren Absätzen

/** Text als Liste von [Teil, fett, kursiv, unterstrichen] über alle Läufe */
function styled(doc, slide, shape, para) {
    const out = []
    for (const run of doc.slides[slide].shapes[shape].paragraphs[para].runs) {
        if (run.type !== 'text' || !run.len) continue
        const last = out[out.length - 1]
        if (last && last[1] === run.bold && last[2] === run.italic && last[3] === run.underline) last[0] += run.text
        else out.push([run.text, run.bold, run.italic, run.underline])
    }
    return out
}

for (const ext of ['pptx', 'odp']) {
    test(`${ext}: Eigene Datei lesen: Formate, Aufzählung, Umbruch, Formen`, () => {
        const doc = loadSlidesDocument(OWN(ext), ext)
        assert.equal(doc.slides.length, 2)
        const paragraphs = doc.slides[0].shapes[BOX].paragraphs
        assert.deepEqual(paragraphs.map((p) => p.text), [
            'Normal, fett und kursiv rot, dann nur kursiv Ende.',
            'Drei   Leerzeichen\tund Tab' + BREAK_CHAR + 'zweite Zeile',
            'Erster Punkt', 'Zweiter Punkt', '',
        ])
        assert.deepEqual(styled(doc, 0, BOX, 0), [
            ['Normal, ', false, false, false], ['fett und kursiv rot', true, true, false],
            [', dann ', false, false, false], ['nur kursiv', false, true, false], [' Ende.', false, false, false],
        ])
        assert.equal(paragraphs[2].bullet, '•')
        assert.equal(paragraphs[0].bullet, null)
        assert.equal(doc.slides[0].shapes[0].paragraphs[0].align, 'ctr')
        assert.equal(doc.slides[0].shapes[0].paragraphs[0].runs[0].color, '#1f3f7f')
        assert.equal(doc.slides[0].background.color, '#eef3fa')
        const shapes = doc.slides[1].shapes
        assert.deepEqual(shapes.map((s) => s.geom), ['rect', 'ellipse', 'line'])
        assert.equal(shapes[0].fill, '#ffe9a8')
    })

    test(`${ext}: Fett, kursiv, unterstrichen umschalten`, () => {
        const bytes = OWN(ext)
        const doc = loadSlidesDocument(bytes, ext)
        const before = packageProblems(bytes, ext)
        // "Drei" im zweiten Absatz fett
        assert.equal(doc.rangeFormat(0, BOX, 1, 0, 4).bold, false)
        assert.equal(doc.toggleFormat(0, BOX, 1, 0, 4, 'bold'), true)
        assert.equal(doc.rangeFormat(0, BOX, 1, 0, 4).bold, true)
        let again = loadSlidesDocument(doc.toBytes(), ext)
        assert.equal(again.slides[0].shapes[BOX].paragraphs[1].text, doc.slides[0].shapes[BOX].paragraphs[1].text)
        assert.deepEqual(styled(again, 0, BOX, 1).map((s) => [s[0].slice(0, 12), s[1]]), [['Drei', true], ['   Leerzeich', false]])
        assert.deepEqual(packageProblems(doc.toBytes(), ext).filter((p) => !before.includes(p)), [])

        // wieder ausschalten (auch bei geerbtem Fett wird explizit abgeschaltet)
        doc.toggleFormat(0, BOX, 1, 0, 4, 'bold')
        assert.equal(doc.rangeFormat(0, BOX, 1, 0, 4).bold, false)
        again = loadSlidesDocument(doc.toBytes(), ext)
        assert.equal(styled(again, 0, BOX, 1)[0][1], false)

        // Bereich über mehrere Läufe mit teilweise Fett: alles wird fett
        const p0 = doc.slides[0].shapes[BOX].paragraphs[0].text
        const from = p0.indexOf('kursiv rot') + 3
        const to = p0.indexOf('nur') + 3
        assert.equal(doc.rangeFormat(0, BOX, 0, from, to).bold, false)
        doc.toggleFormat(0, BOX, 0, from, to, 'bold')
        assert.equal(doc.rangeFormat(0, BOX, 0, from, to).bold, true)
        assert.equal(doc.rangeFormat(0, BOX, 0, 0, 3).bold, false, 'außerhalb unverändert')
        assert.equal(loadSlidesDocument(doc.toBytes(), ext).slides[0].shapes[BOX].paragraphs[0].text, p0)

        doc.toggleFormat(0, BOX, 2, 0, 6, 'italic')
        doc.toggleFormat(0, BOX, 3, 0, 7, 'underline')
        again = loadSlidesDocument(doc.toBytes(), ext)
        assert.deepEqual(styled(again, 0, BOX, 2)[0], ['Erster', false, true, false])
        assert.deepEqual(styled(again, 0, BOX, 3)[0], ['Zweiter', false, false, true])
        assert.deepEqual(packageProblems(doc.toBytes(), ext).filter((p) => !before.includes(p)), [])
        // Rückgängig: alles zurück auf das Original
        while (doc.canUndo) doc.undo()
        const diff = compareParts(bytes, doc.toBytes())
        assert.deepEqual([diff.different, diff.equivalent, diff.added, diff.removed], [[], [], [], []])
        // leerer Bereich ändert nichts
        assert.equal(doc.toggleFormat(0, BOX, 1, 2, 2, 'bold'), false)
    })

    test(`${ext}: Absatz teilen, verbinden, löschen, einfügen`, () => {
        const doc = loadSlidesDocument(OWN(ext), ext)
        const texts = () => doc.slides[0].shapes[BOX].paragraphs.map((p) => p.text)
        const original = texts()
        const full = original[0]
        // Enter in der Mitte: zweiter Teil erbt die Läufe (fett+kursiv+rot)
        const cut = full.indexOf('kursiv rot') + 3
        const items = original.map((text, i) => ({ src: i, text }))
        items.splice(0, 1, { src: 0, text: full.slice(0, cut) }, { src: null, text: full.slice(cut) })
        doc.applyParagraphs(0, BOX, items)
        assert.deepEqual(texts(), [full.slice(0, cut), full.slice(cut), ...original.slice(1)])
        const second = styled(doc, 0, BOX, 1)
        assert.deepEqual(second[0].slice(1), [true, true, false], 'Rest erbt fett und kursiv')
        // Backspace am Anfang des zweiten Absatzes: wieder ein Absatz
        doc.applyParagraphs(0, BOX, [{ src: 0, text: full }, ...original.slice(1).map((text, i) => ({ src: i + 2, text }))])
        assert.deepEqual(texts(), original)
        assert.deepEqual(styled(loadSlidesDocument(doc.toBytes(), ext), 0, BOX, 0).map((s) => s[0]).join(''), full)
        // Absatz am Ende ergänzen und den Aufzählungspunkt behalten
        doc.addParagraph(0, BOX, 3, 'Dritter Punkt')
        const now = doc.slides[0].shapes[BOX].paragraphs
        assert.deepEqual(now.map((p) => p.text), [...original.slice(0, 4), 'Dritter Punkt', ''])
        assert.equal(now[4].bullet, '•', 'neuer Absatz erbt Aufzählung')
        const reloaded = loadSlidesDocument(doc.toBytes(), ext)
        assert.deepEqual(reloaded.slides[0].shapes[BOX].paragraphs.map((p) => p.text), now.map((p) => p.text))
        // Absatz löschen
        doc.deleteParagraph(0, BOX, 4)
        doc.deleteParagraph(0, BOX, 0)
        assert.deepEqual(texts(), [original[1], original[2], original[3], ''])
        // am Anfang einfügen
        doc.addParagraph(0, BOX, -1, 'Ganz vorn')
        assert.equal(texts()[0], 'Ganz vorn')
        // alle Absätze löschen: es bleibt ein leerer
        const n = doc.slides[0].shapes[BOX].paragraphs.length
        for (let i = 0; i < n; i++) doc.deleteParagraph(0, BOX, 0)
        assert.deepEqual(texts(), [''])
        assert.deepEqual(packageProblems(doc.toBytes(), ext), packageProblems(OWN(ext), ext))
        const final = loadSlidesDocument(doc.toBytes(), ext)
        assert.deepEqual(final.slides[0].shapes[BOX].paragraphs.map((p) => p.text), [''])
    })

    test(`${ext}: Leerzeichen, Tabs, Umbrüche überstehen das Bearbeiten`, () => {
        const doc = loadSlidesDocument(OWN(ext), ext)
        const text = doc.slides[0].shapes[BOX].paragraphs[1].text
        assert.equal(text, 'Drei   Leerzeichen\tund Tab' + BREAK_CHAR + 'zweite Zeile')
        doc.setParagraphText(0, BOX, 1, text.replace('Drei', 'Vier'))
        let again = loadSlidesDocument(doc.toBytes(), ext)
        assert.equal(again.slides[0].shapes[BOX].paragraphs[1].text, text.replace('Drei', 'Vier'))
        // neuer Umbruch, mehrere Leerzeichen und ein Tab im neuen Text
        const wanted = 'Neu  doppelt' + BREAK_CHAR + ' führend\tTab' + BREAK_CHAR + 'und   drei'
        doc.setParagraphText(0, BOX, 1, wanted)
        again = loadSlidesDocument(doc.toBytes(), ext)
        assert.equal(again.slides[0].shapes[BOX].paragraphs[1].text, wanted)
        // Text in den leeren Absatz schreiben
        doc.setParagraphText(0, BOX, 4, 'Jetzt mit Text')
        again = loadSlidesDocument(doc.toBytes(), ext)
        assert.equal(again.slides[0].shapes[BOX].paragraphs[4].text, 'Jetzt mit Text')
        // und wieder leeren
        doc.setParagraphText(0, BOX, 4, '')
        assert.equal(loadSlidesDocument(doc.toBytes(), ext).slides[0].shapes[BOX].paragraphs[4].text, '')
        // Titel mit Format: alles ersetzen behält Fett und Farbe
        doc.setParagraphText(0, 0, 0, 'Ganz anderer Titel')
        const run = loadSlidesDocument(doc.toBytes(), ext).slides[0].shapes[0].paragraphs[0].runs[0]
        assert.deepEqual([run.text, run.bold, run.color], ['Ganz anderer Titel', true, '#1f3f7f'])
        // Formen mit Text
        doc.setParagraphText(1, 0, 0, 'Anderer Inhalt')
        assert.equal(loadSlidesDocument(doc.toBytes(), ext).slides[1].shapes[0].paragraphs[0].text, 'Anderer Inhalt')
    })

    test(`${ext}: Verschieben von Linien, Ellipsen und Textfeldern`, () => {
        const doc = loadSlidesDocument(OWN(ext), ext)
        const [rect, ellipse, line] = doc.slides[1].shapes
        doc.moveShape(1, 2, { x: line.x + 30, y: line.y + 10 })
        doc.moveShape(1, 1, { x: ellipse.x - 20, y: ellipse.y + 20, w: ellipse.w + 10, h: ellipse.h + 10 })
        const out = loadSlidesDocument(doc.toBytes(), ext).slides[1].shapes
        assert.ok(Math.abs(out[2].x - (line.x + 30)) < 0.3 && Math.abs(out[2].w - line.w) < 0.3)
        assert.ok(Math.abs(out[1].x - (ellipse.x - 20)) < 0.3 && Math.abs(out[1].w - (ellipse.w + 10)) < 0.3)
        assert.ok(Math.abs(out[0].x - rect.x) < 0.3, 'Rechteck bleibt')
    })
}

test('Felder (Foliennummer, Datum) bleiben beim Bearbeiten erhalten', () => {
    let seen = 0
    for (const file of allFiles()) {
        const ext = extOf(file)
        const doc = open(file)
        for (const slide of doc.slides) {
            slide.shapes.forEach((shape, si) => {
                (shape.paragraphs || []).forEach((p, pi) => {
                    if (!p.text.includes(FIELD_CHAR) || seen > 12) return
                    seen++
                    const fields = p.runs.filter((r) => r.type === 'field').length
                    doc.setParagraphText(slide.index, si, pi, 'Davor ' + p.text.replace(FIELD_CHAR, ' danach' + FIELD_CHAR))
                    const again = loadSlidesDocument(doc.toBytes(), ext)
                    const q = again.slides[slide.index].shapes[si].paragraphs[pi]
                    assert.equal(q.runs.filter((r) => r.type === 'field').length, fields, file.name)
                    assert.ok(q.text.startsWith('Davor '))
                    doc.undo()
                })
            })
        }
    }
    assert.ok(seen > 0, 'mindestens eine Datei mit Feldern')
})

test('Formatieren über mehrere Absätze ist ein einziger Schritt im Verlauf', () => {
    for (const ext of ['pptx', 'odp']) {
        const doc = loadSlidesDocument(OWN(ext), ext)
        const lens = doc.slides[0].shapes[BOX].paragraphs.map((p) => p.text.length)
        assert.equal(doc.formatRanges(0, BOX, [{ para: 2, start: 0, end: lens[2] }, { para: 3, start: 0, end: lens[3] }], 'bold'), true)
        assert.equal(doc.rangeFormat(0, BOX, 2, 0, lens[2]).bold, true)
        assert.equal(doc.rangeFormat(0, BOX, 3, 0, lens[3]).bold, true)
        doc.undo()
        assert.equal(doc.rangeFormat(0, BOX, 2, 0, lens[2]).bold, false)
        assert.equal(doc.rangeFormat(0, BOX, 3, 0, lens[3]).bold, false)
        assert.equal(doc.canUndo, false, 'nur ein Verlaufseintrag')
    }
})
