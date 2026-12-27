// tests/office/slides-ops.test.mjs
//
// Präsentationen (PPTX und ODP) mit echten Dateien: unverändert speichern,
// einzelne Absätze ändern, Formen und Folien bearbeiten, Rückgängig.
// Alle Prüfungen laufen für jede Testdatei beider Formate.

import { test } from 'node:test'
import assert from 'node:assert/strict'
import { NS, parseXml, serializeXml, kid, kids, nodeXml } from '../../src/core/lib/office/xml.js'
import { openPackage } from '../../src/core/lib/office/package.js'
import { loadSlidesDocument } from '../../src/core/lib/office/slides-load.js'
import { load, compareParts } from './helpers.mjs'
import { allFiles, extOf, packageProblems, pickParagraph, paragraphElements } from './slides-helpers.mjs'

const sameBytes = (a, b) => a.length === b.length && a.every((v, i) => v === b[i])
const slideText = (slide) => slide.shapes.map((s) => (s.paragraphs || []).map((p) => p.text).join('|')).join('||')
const partOf = (doc, slide) => doc.format === 'odp' ? 'content.xml' : doc.slides[slide].part

function paragraphEl(doc, target) {
    const el = doc._shapeEl(target.slide, target.shape)
    if (doc.format === 'odp') return doc._collect(doc._textRoot(el))[target.para].p
    return kids(kid(el, NS.p, 'txBody'), NS.a, 'p')[target.para]
}

for (const file of allFiles()) {
    const ext = extOf(file)
    const label = `${ext}/${file.name}`

    test(`laden und unverändert speichern: ${label}`, () => {
        const bytes = load(file.path)
        const doc = loadSlidesDocument(bytes, ext)
        assert.ok(doc.slides.length >= 1, 'Folien vorhanden')
        assert.ok(doc.width > 100 && doc.height > 100, 'Foliengröße')
        for (const slide of doc.slides) {
            for (const shape of slide.shapes) {
                assert.ok(Number.isFinite(shape.x + shape.y + shape.w + shape.h), `Lage von ${shape.name} auf Folie ${slide.index + 1}`)
                assert.ok(shape.w >= 0 && shape.h >= 0)
            }
        }
        assert.ok(doc.slides.some((s) => s.shapes.length), 'irgendwo Formen')
        assert.equal(doc.dirty, false)
        const saved = doc.toBytes()
        const diff = compareParts(bytes, saved)
        assert.deepEqual([diff.equivalent, diff.different, diff.added, diff.removed], [[], [], [], []])
        assert.deepEqual(openPackage(saved).names(), openPackage(bytes).names())
    })

    test(`Absatz ändern: nur dieser Absatz anders, Laufeigenschaften bleiben: ${label}`, () => {
        const bytes = load(file.path)
        const doc = loadSlidesDocument(bytes, ext)
        const target = pickParagraph(doc)
        if (!target) return
        const part = partOf(doc, target.slide)
        const pEl = paragraphEl(doc, target)
        const index = paragraphElements(doc.xml(part).documentElement, ext).indexOf(pEl)
        assert.ok(index >= 0)
        const leavesBefore = ext === 'odp'
            ? [...new Set(doc._leaves(pEl).map((l) => l.styles.join('>')))]
            : kids(pEl, NS.a, 'r').map((r) => nodeXml(kid(r, NS.a, 'rPr')))
        const paragraph = doc.slides[target.slide].shapes[target.shape].paragraphs[target.para]
        const mid = Math.floor(paragraph.text.length / 2)
        const wanted = paragraph.text.slice(0, mid) + 'ÄÖÜ-Test ' + paragraph.text.slice(mid)
        assert.equal(doc.setParagraphText(target.slide, target.shape, target.para, wanted), true)
        assert.equal(doc.dirty, true)
        const saved = doc.toBytes()

        const diff = compareParts(bytes, saved)
        assert.deepEqual(diff.different, [part], 'nur ' + part + ' geändert')
        assert.deepEqual([diff.added, diff.removed, diff.equivalent], [[], [], []])

        // DOM-Vergleich: ohne den geänderten Absatz ist alles gleich
        const strip = (text) => {
            const root = parseXml(text)
            const p = paragraphElements(root.documentElement, ext)[index]
            p.parentNode.removeChild(p)
            return serializeXml(root)
        }
        assert.equal(strip(openPackage(saved).readText(part)), strip(openPackage(bytes).readText(part)))

        // Neu laden zeigt den neuen Text; Läufe behalten ihre Eigenschaften
        const again = loadSlidesDocument(saved, ext)
        assert.equal(again.slides[target.slide].shapes[target.shape].paragraphs[target.para].text, wanted)
        const pAgain = paragraphEl(again, target)
        const leavesAfter = ext === 'odp'
            ? [...new Set(again._leaves(pAgain).map((l) => l.styles.join('>')))]
            : kids(pAgain, NS.a, 'r').map((r) => nodeXml(kid(r, NS.a, 'rPr')))
        assert.deepEqual(leavesAfter, leavesBefore)
        // andere Folien unverändert
        doc.slides.forEach((s, i) => { if (i !== target.slide) assert.equal(slideText(again.slides[i]), slideText(s)) })
    })

    test(`Rückgängig und Wiederherstellen sind Byte-genau: ${label}`, () => {
        const bytes = load(file.path)
        const doc = loadSlidesDocument(bytes, ext)
        const target = pickParagraph(doc)
        const original = doc.toBytes()
        if (target) {
            const p = doc.slides[target.slide].shapes[target.shape].paragraphs[target.para]
            doc.setParagraphText(target.slide, target.shape, target.para, p.text + ' hinten')
        }
        doc.duplicateSlide(0)
        doc.addTextbox(0, { x: 20, y: 20, w: 200, h: 40 }, 'Notiz')
        const edited = doc.toBytes()
        assert.ok(!sameBytes(edited, original) || !target)
        while (doc.canUndo) doc.undo()
        assert.equal(doc.dirty, false)
        const back = compareParts(bytes, doc.toBytes())
        assert.deepEqual([back.equivalent, back.different, back.added, back.removed], [[], [], [], []])
        while (doc.canRedo) doc.redo()
        assert.equal(doc.dirty, true)
        const again = compareParts(edited, doc.toBytes())
        assert.deepEqual([again.equivalent, again.different, again.added, again.removed], [[], [], [], []])
    })

    test(`Formen: verschieben, Textfeld anlegen, löschen: ${label}`, () => {
        const bytes = load(file.path)
        const doc = loadSlidesDocument(bytes, ext)
        const before = packageProblems(bytes, ext)
        const slide0 = doc.slides[0]
        const movable = slide0.shapes.findIndex((s) => s.movable !== false && !s.readonly && s.rot === 0)
        if (movable >= 0) {
            const shape = slide0.shapes[movable]
            assert.equal(doc.moveShape(0, movable, { x: shape.x + 10, y: shape.y + 5 }), true)
            const moved = loadSlidesDocument(doc.toBytes(), ext)
            const now = moved.slides[0].shapes[movable]
            assert.ok(Math.abs(now.x - (shape.x + 10)) < 0.2, `x ${now.x} statt ${shape.x + 10}`)
            assert.ok(Math.abs(now.y - (shape.y + 5)) < 0.2)
            assert.ok(Math.abs(now.w - shape.w) < 0.2 && Math.abs(now.h - shape.h) < 0.2, 'Größe bleibt')
            slide0.shapes.forEach((s, i) => {
                if (i === movable) return
                assert.ok(Math.abs(moved.slides[0].shapes[i].x - s.x) < 0.2, 'andere Formen bleiben')
            })
            // Skalieren
            doc.moveShape(0, movable, { w: shape.w + 20, h: shape.h + 10 })
            const scaled = loadSlidesDocument(doc.toBytes(), ext).slides[0].shapes[movable]
            assert.ok(Math.abs(scaled.w - (shape.w + 20)) < 0.2 && Math.abs(scaled.h - (shape.h + 10)) < 0.2)
        }
        const count = doc.slides[0].shapes.length
        const id = doc.addTextbox(0, { x: 50, y: 60, w: 300, h: 50 }, 'Frisches Textfeld')
        assert.equal(id, count)
        assert.equal(doc.slides[0].shapes.length, count + 1)
        const reloaded = loadSlidesDocument(doc.toBytes(), ext)
        const box = reloaded.slides[0].shapes[count]
        assert.equal(box.kind, 'text')
        assert.equal(box.paragraphs[0].text, 'Frisches Textfeld')
        assert.ok(Math.abs(box.x - 50) < 0.2 && Math.abs(box.w - 300) < 0.2)
        // In das neue Textfeld schreiben und es wieder löschen
        doc.applyParagraphs(0, count, [{ src: 0, text: 'Zeile 1' }, { src: null, text: 'Zeile 2' }])
        assert.deepEqual(doc.slides[0].shapes[count].paragraphs.map((p) => p.text), ['Zeile 1', 'Zeile 2'])
        doc.deleteShape(0, count)
        assert.equal(doc.slides[0].shapes.length, count)
        const out = doc.toBytes()
        assert.deepEqual(packageProblems(out, ext).filter((p) => !before.includes(p)), [])
        if (ext === 'pptx') {
            // Nach Hinzufügen und Löschen enthält die Folie wieder dieselben Formen
            assert.equal(loadSlidesDocument(out, ext).slides[0].shapes.length, count)
        }
    })

    test(`Formen löschen räumt Bilder auf: ${label}`, () => {
        const bytes = load(file.path)
        const doc = loadSlidesDocument(bytes, ext)
        const before = packageProblems(bytes, ext)
        for (let s = 0; s < doc.slides.length; s++) {
            const i = doc.slides[s].shapes.findIndex((x) => x.kind === 'image')
            if (i < 0) continue
            doc.deleteShape(s, i)
            const out = doc.toBytes()
            assert.deepEqual(packageProblems(out, ext).filter((p) => !before.includes(p)), [])
            return
        }
    })

    test(`Folien duplizieren, verschieben, löschen, neu: ${label}`, () => {
        const bytes = load(file.path)
        const doc = loadSlidesDocument(bytes, ext)
        const before = packageProblems(bytes, ext)
        const n = doc.slides.length
        const fresh = (b) => loadSlidesDocument(b, ext)
        const problems = (b) => packageProblems(b, ext).filter((p) => !before.includes(p))

        doc.duplicateSlide(0)
        assert.equal(doc.slides.length, n + 1)
        assert.equal(slideText(doc.slides[1]), slideText(doc.slides[0]))
        let out = doc.toBytes()
        assert.deepEqual(problems(out), [], 'nach Duplizieren')
        assert.equal(fresh(out).slides.length, n + 1)

        // Die Kopie ist unabhängig: Text ändern betrifft nur sie
        const target = pickParagraph({ slides: [doc.slides[1]] })
        if (target) {
            const p = doc.slides[1].shapes[target.shape].paragraphs[target.para]
            doc.setParagraphText(1, target.shape, target.para, p.text + ' (Kopie)')
            assert.equal(doc.slides[0].shapes[target.shape].paragraphs[target.para].text, p.text)
        }

        const first = slideText(doc.slides[0])
        doc.moveSlide(0, doc.slides.length - 1)
        assert.equal(slideText(doc.slides[doc.slides.length - 1]), first)
        out = doc.toBytes()
        assert.deepEqual(problems(out), [], 'nach Verschieben')

        doc.addSlide(0)
        assert.equal(doc.slides.length, n + 2)
        out = doc.toBytes()
        assert.deepEqual(problems(out), [], 'nach Neu')
        assert.equal(fresh(out).slides.length, n + 2)

        doc.deleteSlide(1)
        doc.deleteSlide(0)
        assert.equal(doc.slides.length, n)
        out = doc.toBytes()
        assert.deepEqual(problems(out), [], 'nach Löschen')

        // Alles bis auf eine Folie löschen, die letzte bleibt
        while (doc.slides.length > 1) doc.deleteSlide(0)
        assert.throws(() => doc.deleteSlide(0), (err) => err.code === 'last_slide')
        out = doc.toBytes()
        assert.deepEqual(problems(out), [], 'nach Löschen bis auf eine')
        assert.equal(fresh(out).slides.length, 1)
    })
}
