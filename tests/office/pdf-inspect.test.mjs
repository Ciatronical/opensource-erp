// tests/office/pdf-inspect.test.mjs
//
// Öffnen und Prüfen: verschlüsselte, beschädigte, signierte, formularhaltige und
// PDF/A-Dateien führen zu den richtigen Fehler- und Warncodes; die Seitengeometrie
// (sichtbare Fläche, /Rotate) stimmt mit pdf.js überein, und die Umrechnung
// Ansicht → Benutzerraum deckt sich mit der von pdf.js.

import { test } from 'node:test'
import assert from 'node:assert/strict'
import { PDFDocument, PDFName, PDFString, PDFHexString, PDFArray, PDFNumber } from 'pdf-lib'
import * as pdfjs from 'pdfjs-dist/legacy/build/pdf.mjs'
import { inspectPdf, loadDocument, PdfError } from '../../src/core/lib/pdf/inspect.js'
import { applyOps } from '../../src/core/lib/pdf/write.js'
import { baseSize, baseToDisplay, displayToBase, displaySize, viewToUser, normRotation, textLayout } from '../../src/core/lib/pdf/geometry.js'
import { pdfFixture, variant } from './pdf-helpers.mjs'

const MEHR = pdfFixture('mehrseitig.pdf')
const codes = (r) => r.warnings.map((w) => w.code)

async function rejects(bytes) {
    try {
        await inspectPdf(bytes)
    } catch (e) {
        assert.ok(e instanceof PdfError, 'PdfError')
        return e.code
    }
    return null
}

test('normale PDF: keine Warnung, Seiten und Maße gelesen', async () => {
    const r = await inspectPdf(MEHR)
    assert.equal(r.pageCount, 3)
    assert.deepEqual(r.warnings, [])
    near(r.pages[0].box.width, 595.304)
    near(r.pages[0].box.height, 841.89)
    assert.equal(r.pages[0].rotate, 0)
})
const near = (a, b) => assert.ok(Math.abs(a - b) < 0.01, `${a} ≈ ${b}`)

test('verschlüsselt (Benutzerkennwort und nur Besitzerkennwort): failed encrypted', async () => {
    assert.equal(await rejects(pdfFixture('verschluesselt.pdf')), 'encrypted')
    assert.equal(await rejects(pdfFixture('nur-besitzerkennwort.pdf')), 'encrypted')
    // auch applyOps schreibt eine verschlüsselte Datei nie
    await assert.rejects(() => applyOps(pdfFixture('verschluesselt.pdf'), [{ type: 'rotate', page: 0, delta: 90 }]), { code: 'encrypted' })
})

test('beschädigt: failed invalid', async () => {
    assert.equal(await rejects(new Uint8Array(0)), 'invalid')
    assert.equal(await rejects(new TextEncoder().encode('Das ist kein PDF.')), 'invalid')
    assert.equal(await rejects(MEHR.subarray(0, 40)), 'invalid')
    const damaged = MEHR.slice()
    for (let i = 600; i < 900; i++) damaged[i] = 0x41
    const code = await rejects(damaged)
    // pdf-lib kann kleine Schäden im Stromkörper unbemerkt lassen — entweder lesbar oder invalid, nie ein anderer Fehler
    assert.ok(code === null || code === 'invalid', String(code))
    const truncated = MEHR.subarray(0, Math.floor(MEHR.length / 2))
    assert.equal(await rejects(truncated), 'invalid')
})

test('Formular: Warnung forms mit Anzahl der Felder', async () => {
    const r = await inspectPdf(pdfFixture('formular.pdf'))
    assert.deepEqual(r.warnings, [{ code: 'forms', count: 2 }])
})

test('PDF/A (von Ghostscript erzeugt): Warnung pdfa', async () => {
    assert.deepEqual(codes(await inspectPdf(pdfFixture('pdfa.pdf'))), ['pdfa'])
    assert.deepEqual(codes(await inspectPdf(pdfFixture('sampledoc.pdf'))), [])
})

/** Datei mit Signaturfeld (künstlich: Aufbau wie bei einer echten Signatur, ohne gültige Prüfsumme) */
async function signedPdf() {
    const doc = await PDFDocument.load(MEHR, { updateMetadata: false })
    const ctx = doc.context
    const sigDict = ctx.obj({
        Type: 'Sig', Filter: 'Adobe.PPKLite', SubFilter: 'adbe.pkcs7.detached',
        ByteRange: [0, 10, 20, 10], Contents: PDFHexString.of('00'.repeat(32)), M: PDFString.of('D:20260101000000Z'),
    })
    const field = ctx.obj({ Type: 'Annot', Subtype: 'Widget', FT: 'Sig', T: PDFString.of('Unterschrift'), Rect: [0, 0, 0, 0], F: 132, V: ctx.register(sigDict), P: doc.getPage(0).ref })
    const fieldRef = ctx.register(field)
    doc.getPage(0).node.set(PDFName.of('Annots'), ctx.obj([fieldRef]))
    doc.catalog.set(PDFName.of('AcroForm'), ctx.obj({ Fields: [fieldRef], SigFlags: 3 }))
    return new Uint8Array(await doc.save())
}

test('signiert: Warnung signed (Signaturfeld zählt nicht als Formular)', async () => {
    const r = await inspectPdf(await signedPdf())
    assert.deepEqual(codes(r), ['signed'])
    // Ein leeres Signaturfeld (noch nicht unterschrieben) ist keine Signatur
    const doc = await PDFDocument.load(await signedPdf(), { updateMetadata: false })
    const field = doc.catalog.lookup(PDFName.of('AcroForm')).lookup(PDFName.of('Fields')).lookup(0)
    field.delete(PDFName.of('V'))
    assert.deepEqual(codes(await inspectPdf(new Uint8Array(await doc.save()))), [])
})

test('XFA-Formular: Warnung xfa', async () => {
    const doc = await PDFDocument.load(pdfFixture('formular.pdf'), { updateMetadata: false })
    doc.catalog.lookup(PDFName.of('AcroForm')).set(PDFName.of('XFA'), doc.context.obj([PDFString.of('template'), doc.context.register(doc.context.stream('<xdp/>'))]))
    assert.deepEqual(codes(await inspectPdf(new Uint8Array(await doc.save()))), ['xfa'])
})

test('mehrere Warnungen zugleich: Formular und PDF/A', async () => {
    const doc = await PDFDocument.load(pdfFixture('pdfa.pdf'), { updateMetadata: false })
    doc.getForm().createTextField('x').addToPage(doc.getPage(0), { x: 10, y: 10, width: 50, height: 20 })
    assert.deepEqual(codes(await inspectPdf(new Uint8Array(await doc.save()))), ['forms', 'pdfa'])
})

// ───────────── Geometrie gegen pdf.js ─────────────

async function pdfjsPage(bytes, n = 1) {
    const doc = await pdfjs.getDocument({ data: bytes.slice(), useWorkerFetch: false, isEvalSupported: false, verbosity: 0 }).promise
    return doc.getPage(n)
}

const CASES = [
    {},
    { rotate: 90 }, { rotate: 180 }, { rotate: 270 },
    { crop: { x: 40, y: 120, width: 400, height: 500 } },
    { rotate: 90, crop: { x: 40, y: 120, width: 400, height: 500 } },
    { rotate: 180, crop: { x: 40, y: 120, width: 400, height: 500 } },
    { rotate: 270, crop: { x: 40, y: 120, width: 400, height: 500 } },
    { rotate: 90, mediaOffset: { x: -30, y: 25, width: 640, height: 880 }, crop: { x: 10, y: 60, width: 420, height: 520 } },
    // CropBox ragt über die MediaBox hinaus: sichtbar ist der Schnitt
    { crop: { x: -50, y: -50, width: 400, height: 400 } },
]

test('Seitenmaße, Drehung und Umrechnung Ansicht → Benutzerraum stimmen mit pdf.js überein', async () => {
    for (const opts of CASES) {
        const src = await variant(MEHR, opts)
        const mine = (await inspectPdf(src)).pages[0]
        const page = await pdfjsPage(src)
        const vp = page.getViewport({ scale: 1 })
        const size = baseSize(mine)
        const label = JSON.stringify(opts)
        near2(size.width, vp.width, label + ' Breite')
        near2(size.height, vp.height, label + ' Höhe')
        for (const p of [{ x: 0, y: 0 }, { x: 60, y: 80 }, { x: size.width, y: size.height }, { x: 123.5, y: 7 }]) {
            const theirs = vp.convertToPdfPoint(p.x, p.y)
            const ours = viewToUser(p, mine)
            near2(ours.x, theirs[0], label + ' x')
            near2(ours.y, theirs[1], label + ' y')
        }
    }
})
const near2 = (a, b, t) => assert.ok(Math.abs(a - b) < 0.01, `${t}: ${a} ≈ ${b}`)

test('Anzeige ↔ Ausgangsansicht: Hin- und Rückrechnung, Drehrichtung im Uhrzeigersinn', () => {
    const base = { width: 200, height: 100 }
    for (const extra of [0, 90, 180, 270]) {
        const d = displaySize(base, extra)
        assert.equal(d.width, extra % 180 ? 100 : 200)
        for (const p of [{ x: 0, y: 0 }, { x: 200, y: 100 }, { x: 30, y: 70 }]) {
            const back = displayToBase(baseToDisplay(p, extra, base), extra, base)
            near2(back.x, p.x, 'x'); near2(back.y, p.y, 'y')
        }
    }
    // Die linke obere Ecke wandert bei 90° im Uhrzeigersinn nach rechts oben
    assert.deepEqual(baseToDisplay({ x: 0, y: 0 }, 90, base), { x: 100, y: 0 })
    assert.deepEqual(baseToDisplay({ x: 0, y: 0 }, 270, base), { x: 0, y: 200 })
    assert.equal(normRotation(-90), 270)
    assert.equal(normRotation(450), 90)
    assert.equal(normRotation(45), 0)
})

test('Textzeilen: Zeilenabstand folgt der Drehung des Textes', () => {
    const a = textLayout({ x: 100, y: 100, size: 10, text: 'a\nb' })
    near2(a.lines[1].y - a.lines[0].y, 12, 'Zeilenabstand'); near2(a.lines[1].x, a.lines[0].x, 'gleiche Spalte')
    const b = textLayout({ x: 100, y: 100, size: 10, text: 'a\nb', rot: 90 })
    near2(b.lines[1].x - b.lines[0].x, -12, 'um 90° gedreht: nächste Zeile links'); near2(b.lines[1].y, b.lines[0].y, 'gleiche Zeile')
})
