// tests/office/pdf-write.test.mjs
//
// Markierungen, Text und Seitenoperationen werden in echte PDF geschrieben
// (LibreOffice-Dateien aus fixtures/pdf/) und von pdftotext, pdftoppm, pdfinfo,
// mutool und Ghostscript gegengelesen: unverändert = gleiche Bytes, Markierung
// an der richtigen Stelle (auch auf gedrehten Seiten und bei CropBox-Versatz),
// vorhandener Text unverändert, Formularfelder/Lesezeichen/Metadaten bleiben.

import { test } from 'node:test'
import assert from 'node:assert/strict'
import { PDFDocument, PDFName, PDFNumber, concatTransformationMatrix, rgb } from 'pdf-lib'
import { applyOps } from '../../src/core/lib/pdf/write.js'
import { baseToDisplay } from '../../src/core/lib/pdf/geometry.js'
import { createPdfSession } from '../../src/core/lib/pdf/session.js'
import {
    pdfFixture, variant, pdfText, pdfPageTexts, pdfInfo, renderPage, diffBox, validationErrors, decompressed, outlineTitles, sameBytes,
} from './pdf-helpers.mjs'

const MEHR = pdfFixture('mehrseitig.pdf')
const KEYS = ['Title', 'Keywords', 'Creator', 'Producer', 'CreationDate']
const meta = (bytes) => Object.fromEntries(KEYS.map((k) => [k, pdfInfo(bytes)[k]]))

/** Drehung der Seite n laut pdfinfo */
const pageRot = (bytes, n) => Object.entries(pdfInfo(bytes, n)).find(([k]) => new RegExp(`^Page\\s+${n} rot$`).test(k))[1]
const cover = (page, a, b, color = '#000000') => ({ type: 'cover', page, a, b, color })
const near = (value, expected, tolerance, text) => assert.ok(Math.abs(value - expected) <= tolerance, `${text}: ${value} statt ${expected} ±${tolerance}`)

test('ohne Operation: exakt die Originalbytes', async () => {
    const r = await applyOps(MEHR, [])
    assert.equal(r.changed, false)
    assert.ok(sameBytes(r.bytes, MEHR))
})

test('Rückgängig bis zum Anfang: wieder die Originalbytes', async () => {
    const s = createPdfSession(3)
    s.push(cover(0, { x: 50, y: 50 }, { x: 150, y: 90 }))
    s.rotatePage(1, 90)
    s.movePage(2, -1)
    s.deletePage(0)
    assert.ok(s.isDirty())
    const changed = await applyOps(MEHR, s.ops())
    assert.equal(changed.changed, true)
    while (s.canUndo()) s.undo()
    assert.equal(s.isDirty(), false)
    const back = await applyOps(MEHR, s.ops())
    assert.ok(sameBytes(back.bytes, MEHR))
    // Wiederherstellen bringt die Änderung zurück
    s.redo()
    assert.equal(s.ops().length, 1)
})

test('Abdecken: Seitenzahl, Text, Metadaten und Lesezeichen bleiben; Rechteck liegt an der erwarteten Stelle', async () => {
    const before = renderPage(MEHR, 1)
    const r = await applyOps(MEHR, [cover(0, { x: 100, y: 300 }, { x: 220, y: 360 })])
    const after = renderPage(r.bytes, 1)
    assert.equal(r.pages, 3)
    assert.equal(pdfInfo(r.bytes).Pages, '3')
    assert.deepEqual(pdfPageTexts(r.bytes, 3), pdfPageTexts(MEHR, 3), 'Text je Seite unverändert (Abdecken schwärzt nicht)')
    assert.deepEqual(meta(r.bytes), meta(MEHR))
    assert.deepEqual(outlineTitles(r.bytes), ['Kapitel Eins', 'Kapitel Zwei', 'Kapitel Drei'])
    const box = diffBox(before, after)
    assert.ok(box, 'es hat sich etwas geändert')
    near(box.x0, 100, 1, 'links'); near(box.x1, 220, 1, 'rechts'); near(box.y0, 300, 1, 'oben'); near(box.y1, 360, 1, 'unten')
    assert.deepEqual(after.at(160, 330), [0, 0, 0])
    assert.equal(diffBox(renderPage(MEHR, 2), renderPage(r.bytes, 2)), null, 'Seite 2 unberührt')
    assert.equal(validationErrors(r.bytes), '')
    assert.equal(r.warnings.find((w) => w.code === 'cover_not_redaction').count, 1)
})

const VARIANTS = [
    { name: 'Seite gedreht 90', opts: { rotate: 90 } },
    { name: 'Seite gedreht 180', opts: { rotate: 180 } },
    { name: 'Seite gedreht 270', opts: { rotate: 270 } },
    { name: 'CropBox mit Versatz', opts: { crop: { x: 40, y: 120, width: 400, height: 500 } } },
    { name: 'CropBox mit Versatz und 90', opts: { rotate: 90, crop: { x: 40, y: 120, width: 400, height: 500 } } },
    { name: 'CropBox mit Versatz und 180', opts: { rotate: 180, crop: { x: 40, y: 120, width: 400, height: 500 } } },
    { name: 'CropBox mit Versatz und 270', opts: { rotate: 270, crop: { x: 40, y: 120, width: 400, height: 500 } } },
    { name: 'MediaBox mit Versatz, CropBox innen, 90', opts: { rotate: 90, mediaOffset: { x: -30, y: 25, width: 640, height: 880 }, crop: { x: 10, y: 60, width: 420, height: 520 } } },
]

for (const v of VARIANTS) {
    test(`Abdecken und Formen liegen in der Ansicht an der richtigen Stelle: ${v.name}`, async () => {
        const src = await variant(MEHR, v.opts)
        const before = renderPage(src, 1)
        // Rechteck in Ansichtskoordinaten (Ursprung oben links, wie das Bild von pdftoppm)
        const r = await applyOps(src, [cover(0, { x: 60, y: 80 }, { x: 160, y: 150 }, '#e53935')])
        const after = renderPage(r.bytes, 1)
        const box = diffBox(before, after)
        near(box.x0, 60, 1, 'links'); near(box.x1, 160, 1, 'rechts'); near(box.y0, 80, 1, 'oben'); near(box.y1, 150, 1, 'unten')
        assert.deepEqual(after.at(110, 115), [0xe5, 0x39, 0x35])

        // Pfeil: Spitze (b) liegt am Ende, der Strich beginnt bei a
        const arrow = await applyOps(src, [{ type: 'draw', page: 0, shape: 'arrow', color: '#000000', width: 4, a: { x: 60, y: 200 }, b: { x: 200, y: 200 } }])
        const ab = diffBox(before, renderPage(arrow.bytes, 1))
        near(ab.x0, 58, 2, 'Pfeilanfang'); near(ab.x1, 200, 1, 'Pfeilspitze'); near(ab.y0, 200 - 9, 4, 'Spitze oben'); near(ab.y1, 200 + 9, 4, 'Spitze unten')
        // Freihandstrich und Rechteck/Kreis erscheinen im erwarteten Umfeld
        const pen = await applyOps(src, [{ type: 'draw', page: 0, shape: 'pen', color: '#000000', width: 4, a: { x: 70, y: 250 }, b: { x: 170, y: 290 }, points: [{ x: 70, y: 250 }, { x: 120, y: 290 }, { x: 170, y: 250 }] }])
        const pb = diffBox(before, renderPage(pen.bytes, 1))
        near(pb.x0, 68, 2, 'Stift links'); near(pb.x1, 172, 2, 'Stift rechts'); near(pb.y0, 248, 2, 'Stift oben'); near(pb.y1, 292, 2, 'Stift unten')
        const ell = await applyOps(src, [{ type: 'draw', page: 0, shape: 'ellipse', color: '#000000', width: 4, a: { x: 70, y: 320 }, b: { x: 190, y: 380 } }])
        const eb = diffBox(before, renderPage(ell.bytes, 1))
        near(eb.x0, 68, 2, 'Kreis links'); near(eb.x1, 192, 2, 'Kreis rechts'); near(eb.y0, 318, 2, 'Kreis oben'); near(eb.y1, 382, 2, 'Kreis unten')
        const rect = await applyOps(src, [{ type: 'draw', page: 0, shape: 'rect', color: '#000000', width: 4, a: { x: 200, y: 320 }, b: { x: 300, y: 380 } }])
        const rb = diffBox(before, renderPage(rect.bytes, 1))
        near(rb.x0, 198, 2, 'Rechteck links'); near(rb.x1, 302, 2, 'Rechteck rechts'); near(rb.y0, 318, 2, 'Rechteck oben'); near(rb.y1, 382, 2, 'Rechteck unten')
        assert.deepEqual(renderPage(rect.bytes, 1).at(250, 350), before.at(250, 350), 'Rechteck nur als Rahmen')
        assert.deepEqual(pdfPageTexts(rect.bytes, 3), pdfPageTexts(src, 3))
        assert.equal(validationErrors(rect.bytes), '')
    })
}

test('Text: per pdftotext auffindbar, vorhandener Text unverändert, Anker an der richtigen Stelle (auch auf gedrehter Seite)', async () => {
    for (const opts of [{}, { rotate: 90 }, { rotate: 270 }, { rotate: 180, crop: { x: 40, y: 120, width: 400, height: 500 } }]) {
        const src = await variant(MEHR, opts)
        const before = renderPage(src, 1)
        const r = await applyOps(src, [{ type: 'text', page: 0, x: 80, y: 400, size: 20, color: '#000000', text: 'Notiz äöüß €\nZweite Zeile' }])
        const text = pdfText(r.bytes, 1)
        assert.ok(text.includes('Notiz äöüß €'), 'Anmerkung auffindbar: ' + JSON.stringify(text.slice(0, 80)))
        assert.ok(text.includes('Zweite Zeile'))
        assert.ok(text.includes('SEITE-EINS Alpha'), 'vorhandener Text bleibt')
        assert.equal(pdfText(r.bytes, 2), pdfText(src, 2))
        const box = diffBox(before, renderPage(r.bytes, 1))
        near(box.x0, 80, 3, 'Text beginnt am Anker (links)')
        near(box.y0, 400, 8, 'Text beginnt am Anker (oben)')
        assert.ok(box.y1 > 400 + 20 * 1.2, 'zweite Zeile liegt darunter')
        assert.equal(validationErrors(r.bytes), '')
    }
})

test('Text mit Zeichen außerhalb von WinAnsi: ersetzt und gemeldet, Datei bleibt gültig', async () => {
    const r = await applyOps(MEHR, [{ type: 'text', page: 1, x: 80, y: 400, size: 14, color: '#e53935', text: 'Привет 😀 ok' }])
    const w = r.warnings.find((x) => x.code === 'text_chars')
    assert.equal(w.count, 7)
    assert.ok(pdfText(r.bytes, 2).includes('?????? ? ok'))
    assert.equal(validationErrors(r.bytes), '')
})

test('Text mit eigener Drehung (rot) liegt aufrecht in der angezeigten Seite', async () => {
    // Seite um 90 gedreht anzeigen: Text mit rot=270 wirkt in der Anzeige aufrecht; hier nur: Datei gültig, Text auffindbar
    const r = await applyOps(MEHR, [{ type: 'text', page: 0, x: 80, y: 400, size: 20, color: '#000000', text: 'Quer', rot: 90 }])
    assert.ok(pdfText(r.bytes, 1).includes('Quer'))
    const before = renderPage(MEHR, 1)
    const box = diffBox(before, renderPage(r.bytes, 1))
    // 90° im Uhrzeigersinn gedreht: die Schrift steht senkrecht (höher als breit) und liegt links vom Anker
    assert.ok(box.y1 - box.y0 > box.x1 - box.x0, 'senkrecht')
    assert.ok(box.x1 <= 80 + 2, 'liegt links vom Anker')
})

test('Seiten: drehen, löschen, umsortieren — Reihenfolge und Text je Seite stimmen', async () => {
    const texts = pdfPageTexts(MEHR, 3)
    // Drehen
    let r = await applyOps(MEHR, [{ type: 'rotate', page: 1, delta: 90 }])
    assert.equal(pageRot(r.bytes, 2), '90')
    assert.deepEqual(pdfPageTexts(r.bytes, 3), texts)
    // Zweimal -90 = 180
    r = await applyOps(MEHR, [{ type: 'rotate', page: 0, delta: -90 }, { type: 'rotate', page: 0, delta: -90 }])
    assert.equal(pageRot(r.bytes, 1), '180')
    // Löschen
    r = await applyOps(MEHR, [{ type: 'delete', page: 1 }])
    assert.equal(r.pages, 2)
    assert.deepEqual(pdfPageTexts(r.bytes, 2), [texts[0], texts[2]])
    assert.equal(validationErrors(r.bytes), '')
    // Der Inhalt der gelöschten Seite steckt nicht mehr in der Datei
    assert.ok(!decompressed(r.bytes).includes('SEITE-ZWEI'), 'gelöschte Seite ist auch aus den Objekten verschwunden')
    assert.ok(!pdfText(r.bytes).includes('SEITE-ZWEI'))
    // Letzte Seite löschen: die übrigen stehen an ihrer alten Stelle — die Datei muss trotzdem eine Seite weniger haben
    r = await applyOps(MEHR, [{ type: 'delete', page: 2 }])
    assert.equal(r.pages, 2)
    assert.equal((await PDFDocument.load(r.bytes)).getPageCount(), 2, 'die letzte Seite ist aus der Datei entfernt')
    assert.deepEqual(pdfPageTexts(r.bytes, 2), [texts[0], texts[1]])
    assert.ok(!pdfText(r.bytes).includes('SEITE-DREI'))
    assert.ok(!decompressed(r.bytes).includes('SEITE-DREI'))
    assert.equal(validationErrors(r.bytes), '')
    // Erste Seite löschen, zusammen mit einer Drehung der neuen ersten
    r = await applyOps(MEHR, [{ type: 'rotate', page: 1, delta: 90 }, { type: 'delete', page: 0 }])
    assert.equal((await PDFDocument.load(r.bytes)).getPageCount(), 2)
    assert.deepEqual(pdfPageTexts(r.bytes, 2), [texts[1], texts[2]])
    assert.equal(pageRot(r.bytes, 1), '90')
    // Umsortieren: Seite 3 nach oben, dann Seite 1 nach unten
    r = await applyOps(MEHR, [{ type: 'move', page: 2, dir: -1 }])
    assert.deepEqual(pdfPageTexts(r.bytes, 3), [texts[0], texts[2], texts[1]])
    r = await applyOps(MEHR, [{ type: 'move', page: 2, dir: -1 }, { type: 'move', page: 2, dir: -1 }])
    assert.deepEqual(pdfPageTexts(r.bytes, 3), [texts[2], texts[0], texts[1]])
    assert.deepEqual(outlineTitles(r.bytes).sort(), ['Kapitel Drei', 'Kapitel Eins', 'Kapitel Zwei'], 'Lesezeichen bleiben erhalten')
    // Ränder: erste Seite nach oben / letzte nach unten ändert nichts
    r = await applyOps(MEHR, [{ type: 'move', page: 0, dir: -1 }])
    assert.deepEqual(pdfPageTexts(r.bytes, 3), texts)
    assert.equal(validationErrors(r.bytes), '')
})

test('die letzte verbleibende Seite lässt sich nicht löschen', async () => {
    const s = createPdfSession(3)
    assert.ok(s.deletePage(0))
    assert.ok(s.deletePage(1))
    assert.equal(s.canDelete(), false)
    assert.equal(s.deletePage(2), null)
    const r = await applyOps(MEHR, s.ops())
    assert.equal(r.pages, 1)
    assert.deepEqual(pdfPageTexts(r.bytes, 1), [pdfPageTexts(MEHR, 3)[2]])
    // Selbst eine von Hand eingeschleuste zweite Löschung wird beim Schreiben ignoriert
    const forced = await applyOps(MEHR, [...s.ops(), { type: 'delete', page: 2 }])
    assert.equal(forced.pages, 1)
})

test('Markierung bleibt an ihrer Seite, wenn die Seite verschoben und gedreht wird', async () => {
    const r = await applyOps(MEHR, [
        { type: 'text', page: 2, x: 80, y: 300, size: 18, color: '#000000', text: 'ANMERKUNG-DREI' },
        { type: 'move', page: 2, dir: -1 },
        { type: 'move', page: 2, dir: -1 },
        { type: 'rotate', page: 2, delta: 90 },
        { type: 'delete', page: 1 },
    ])
    assert.equal(r.pages, 2)
    const t = pdfPageTexts(r.bytes, 2)
    assert.ok(t[0].includes('SEITE-DREI') && t[0].includes('ANMERKUNG-DREI'), t[0])
    assert.ok(t[1].includes('SEITE-EINS') && !t[1].includes('ANMERKUNG'))
    assert.equal(validationErrors(r.bytes), '')
})

test('Markierungen auf einer gelöschten Seite verschwinden mit ihr', async () => {
    const r = await applyOps(MEHR, [cover(1, { x: 10, y: 10 }, { x: 90, y: 90 }), { type: 'delete', page: 1 }])
    assert.equal(r.pages, 2)
    assert.deepEqual(pdfPageTexts(r.bytes, 2), [pdfPageTexts(MEHR, 3)[0], pdfPageTexts(MEHR, 3)[2]])
})

test('Formularfelder bleiben nach dem Speichern erhalten (Wert und Name)', async () => {
    const src = pdfFixture('formular.pdf')
    const r = await applyOps(src, [
        { type: 'draw', page: 0, shape: 'rect', color: '#e53935', width: 3, a: { x: 20, y: 20 }, b: { x: 120, y: 80 } },
        { type: 'rotate', page: 0, delta: 90 },
    ])
    const doc = await PDFDocument.load(r.bytes)
    const form = doc.getForm()
    assert.deepEqual(form.getFields().map((f) => f.getName()).sort(), ['Einverstanden', 'Name'])
    assert.equal(form.getTextField('Name').getText(), 'Max Mustermann')
    assert.equal(form.getCheckBox('Einverstanden').isChecked(), true)
    assert.equal(validationErrors(r.bytes), '')
})

test('Seiten umsortieren und löschen: geerbte Seiteneinträge (MediaBox, Rotate) gehen nicht verloren', async () => {
    // Datei, in der MediaBox und Rotate nur am Seitenbaum-Knoten stehen
    const src = await PDFDocument.load(MEHR, { updateMetadata: false })
    const pagesNode = src.catalog.lookup(PDFName.of('Pages'))
    pagesNode.set(PDFName.of('Rotate'), PDFNumber.of(90))
    for (const page of src.getPages()) page.node.delete(PDFName.of('Rotate'))
    const bytes = new Uint8Array(await src.save())
    assert.equal(pageRot(bytes, 1), '90', 'Ausgangsdatei: geerbte Drehung')
    const r = await applyOps(bytes, [{ type: 'move', page: 2, dir: -1 }, { type: 'delete', page: 0 }])
    for (let i = 1; i <= 2; i++) assert.equal(pageRot(r.bytes, i), '90')
    assert.equal(pdfInfo(r.bytes, 1)['Page size'], pdfInfo(bytes, 1)['Page size'])
})

test('Seiteninhalt mit verschobenem Grafikzustand stört die Markierung nicht', async () => {
    // Inhalt, der mit einer Verschiebung beginnt und sie nicht zurücknimmt
    const doc = await PDFDocument.create()
    const page = doc.addPage([300, 200])
    page.pushOperators(concatTransformationMatrix(1, 0, 0, 1, 50, 40))
    page.drawRectangle({ x: 0, y: 0, width: 20, height: 20, color: rgb(0, 0, 1) })
    const src = new Uint8Array(await doc.save())
    const before = renderPage(src, 1)
    const r = await applyOps(src, [cover(0, { x: 100, y: 100 }, { x: 140, y: 130 })])
    const box = diffBox(before, renderPage(r.bytes, 1))
    near(box.x0, 100, 1, 'links'); near(box.x1, 140, 1, 'rechts'); near(box.y0, 100, 1, 'oben'); near(box.y1, 130, 1, 'unten')
})

test('Abdecken schwärzt nicht: der Text unter dem Rechteck bleibt in der Datei', async () => {
    const r = await applyOps(MEHR, [cover(0, { x: 0, y: 0 }, { x: 595, y: 842 })])
    assert.ok(pdfText(r.bytes, 1).includes('SEITE-EINS'))
    assert.ok(r.warnings.some((w) => w.code === 'cover_not_redaction'))
})

test('Text, der in einer gedrehten Anzeige aufrecht gesetzt wurde, steht nach dem Speichern aufrecht und am Anker', async () => {
    const base = { width: 595.304, height: 841.89 }
    for (const extra of [90, 180, 270]) {
        const rot = (360 - extra) % 360
        const anchor = { x: 80, y: 400 }
        const r = await applyOps(MEHR, [
            { type: 'rotate', page: 0, delta: extra === 270 ? -90 : 90 },
            ...(extra === 180 ? [{ type: 'rotate', page: 0, delta: 90 }] : []),
            { type: 'text', page: 0, x: anchor.x, y: anchor.y, size: 24, color: '#000000', text: 'AUFRECHT', rot },
        ])
        const view = await variant(MEHR, { rotate: extra })
        const box = diffBox(renderPage(view, 1), renderPage(r.bytes, 1))
        const d = baseToDisplay(anchor, extra, base)
        const w = box.x1 - box.x0
        const h = box.y1 - box.y0
        assert.ok(w > 3 * h, `aufrecht (breiter als hoch) bei ${extra}°: ${w}x${h}`)
        // Anker = linke obere Ecke des Textes in der Anzeige (Seitenumbruch der Schrift: Oberlänge etwas unter dem Ankerpunkt)
        near(box.x0, d.x, 3, `Anker x bei ${extra}°`)
        near(box.y0, d.y, 8, `Anker y bei ${extra}°`)
    }
})
