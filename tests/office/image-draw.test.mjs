// tests/office/image-draw.test.mjs
//
// Markieren und Malen im Bildeditor (Pfeil, Kreis, Rechteck, Freihandstift):
// die Formen landen dort, wo gezogen wurde, das Bild daneben bleibt unberührt,
// Vorschau und volle Auflösung zeigen dasselbe, Rückgängig stellt das Original
// wieder her, und ein echtes PNG übersteht Markieren und Speichern verlustfrei.

import { test } from 'node:test'
import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'
import { join, dirname } from 'node:path'
import { fileURLToPath } from 'node:url'
import { rasterizeShape, drawShape, drawShapeInto, shapeIsVisible, parseColor } from '../../src/core/lib/image/draw.js'
import { applyOp, applyOps, applyOpsAsync } from '../../src/core/lib/image/ops.js'
import { openImageSession } from '../../src/core/lib/image/session.js'
import { decodePng } from '../../src/core/lib/image/png.js'
import { createImage, cloneImage, imagesEqual } from '../../src/core/lib/image/pixels.js'

const BILDER = join(dirname(fileURLToPath(import.meta.url)), 'fixtures', 'bilder')
const load = (path) => new Uint8Array(readFileSync(join(BILDER, path)))
const noBrowser = { decode: async () => { throw new Error('kein Browser') }, encode: async () => { throw new Error('kein Browser') } }

const RED = '#e53935'
const WHITE = [255, 255, 255, 255]

/** Deckend weißes Bild */
function whiteImage(width, height) {
    const img = createImage(width, height)
    img.data.fill(255)
    return img
}
const pixel = (img, x, y) => Array.from(img.data.subarray((y * img.width + x) * 4, (y * img.width + x) * 4 + 4))
const isColor = (img, x, y, color) => assert.deepEqual(pixel(img, x, y), [...parseColor(color), 255], `Pixel ${x},${y} hat die Strichfarbe`)
const isUntouched = (img, x, y) => assert.deepEqual(pixel(img, x, y), WHITE, `Pixel ${x},${y} ist unberührt`)

const shape = (kind, extra = {}) => ({ type: 'draw', shape: kind, color: RED, width: 6, a: { x: 40, y: 50 }, b: { x: 160, y: 120 }, ...extra })

test('Markieren: das Eingabebild bleibt unverändert, gezeichnet wird auf eine Kopie', () => {
    const img = whiteImage(200, 160)
    const before = cloneImage(img)
    const out = applyOp(img, shape('arrow'))
    assert.notEqual(out, img)
    assert.ok(imagesEqual(img, before), 'Eingabe unverändert')
    assert.ok(!imagesEqual(out, before), 'Ergebnis trägt die Markierung')
})

test('Markieren: Pfeil — Schaft und Spitze in der Strichfarbe, daneben unberührt', () => {
    const out = drawShape(whiteImage(200, 160), shape('arrow'))
    isColor(out, 60, 62, RED) // auf dem Schaft (Gerade von 40,50 nach 160,120)
    isColor(out, 100, 85, RED)
    isColor(out, 152, 115, RED) // in der Spitze
    isUntouched(out, 20, 20)
    isUntouched(out, 60, 120) // weit unter dem Schaft
    isUntouched(out, 185, 150) // hinter der Spitze
    // Die Spitze ist breiter als der Schaft
    const widthAt = (x) => { let n = 0; for (let y = 0; y < out.height; y++) if (pixel(out, x, y)[1] < 120) n++; return n }
    assert.ok(widthAt(145) > widthAt(80) * 1.5, 'Pfeilspitze ist deutlich breiter als der Schaft')
})

test('Markieren: Rechteck — Rahmen gezeichnet, Inneres frei', () => {
    const out = drawShape(whiteImage(200, 160), shape('rect'))
    for (const [x, y] of [[100, 50], [100, 120], [40, 85], [160, 85], [40, 50], [160, 120]]) isColor(out, x, y, RED)
    isUntouched(out, 100, 85)
    isUntouched(out, 20, 85)
})

test('Markieren: Kreis/Ellipse — Umriss gezeichnet, Mitte frei', () => {
    const out = drawShape(whiteImage(200, 160), shape('ellipse'))
    // Mitte 100,85, Halbachsen 60 und 35
    for (const [x, y] of [[160, 85], [40, 85], [100, 50], [100, 120]]) isColor(out, x, y, RED)
    const diag = Math.SQRT1_2
    isColor(out, Math.round(100 + 60 * diag), Math.round(85 + 35 * diag), RED)
    isUntouched(out, 100, 85)
    isUntouched(out, 45, 55) // Ecke des umschließenden Rechtecks liegt außerhalb der Ellipse
})

test('Markieren: Freihandstift — folgt den Punkten, einzelner Punkt wird ein Tupfer', () => {
    const points = [{ x: 20, y: 20 }, { x: 60, y: 20 }, { x: 60, y: 80 }, { x: 120, y: 80 }]
    const out = drawShape(whiteImage(200, 160), shape('pen', { points }))
    for (const [x, y] of [[40, 20], [60, 50], [90, 80], [60, 20], [120, 80]]) isColor(out, x, y, RED)
    isUntouched(out, 90, 50)
    const dot = drawShape(whiteImage(50, 50), shape('pen', { points: [{ x: 25, y: 25 }], width: 10 }))
    isColor(dot, 25, 25, RED)
    isUntouched(dot, 5, 5)
})

test('Markieren: Farbe und Strichstärke wirken', () => {
    const thin = drawShape(whiteImage(200, 160), shape('rect', { width: 2, color: '#111111', halo: false }))
    const thick = drawShape(whiteImage(200, 160), shape('rect', { width: 12, color: '#111111', halo: false }))
    isColor(thick, 100, 54, '#111111') // 4 Pixel neben der Kante: nur beim dicken Strich
    isUntouched(thin, 100, 54)
    isColor(thin, 100, 50, '#111111')
})

test('Markieren: dunkler Saum um die Form (bleibt auf gleichfarbigem Grund sichtbar)', () => {
    // Weißer Strich auf weißem Bild: ohne Saum unsichtbar, mit Saum erkennbar
    const without = drawShape(whiteImage(200, 160), shape('rect', { color: '#ffffff', halo: false }))
    const withHalo = drawShape(whiteImage(200, 160), shape('rect', { color: '#ffffff' }))
    assert.ok(imagesEqual(without, whiteImage(200, 160)), 'ohne Saum ist Weiß auf Weiß nicht zu sehen')
    assert.ok(!imagesEqual(withHalo, whiteImage(200, 160)), 'mit Saum bleibt die Form sichtbar')
    assert.deepEqual(pixel(withHalo, 100, 50), WHITE, 'die Strichmitte selbst hat die gewählte Farbe')
})

test('Markieren: Formen über den Bildrand hinaus werden abgeschnitten, nichts bricht', () => {
    const img = whiteImage(100, 80)
    const out = drawShape(img, shape('arrow', { a: { x: -50, y: -40 }, b: { x: 300, y: 200 } }))
    assert.equal(out.width, 100)
    assert.equal(out.height, 80)
    isColor(out, 50, 28, RED) // Gerade von −50,−40 nach 300,200: bei x = 50 liegt sie auf y ≈ 28,6
    // Ganz außerhalb: das Bild kommt unverändert zurück
    assert.equal(drawShape(img, shape('rect', { a: { x: 500, y: 500 }, b: { x: 600, y: 600 } })), img)
    assert.equal(rasterizeShape(shape('pen', { points: [] })), null)
})

test('Markieren: halbtransparenter Untergrund wird richtig überdeckt', () => {
    const img = createImage(60, 60) // völlig durchsichtig
    const out = drawShape(img, shape('pen', { points: [{ x: 10, y: 30 }, { x: 50, y: 30 }], width: 8, halo: false }))
    assert.deepEqual(pixel(out, 30, 30), [...parseColor(RED), 255])
    assert.equal(pixel(out, 30, 5)[3], 0, 'abseits des Strichs bleibt das Bild durchsichtig')
})

test('Markieren: Vorschau im kleineren Maßstab zeigt dieselbe Form an derselben Stelle', () => {
    const full = drawShape(whiteImage(400, 320), shape('arrow', { a: { x: 80, y: 100 }, b: { x: 320, y: 240 }, width: 12 }))
    const half = applyOp(whiteImage(200, 160), shape('arrow', { a: { x: 80, y: 100 }, b: { x: 320, y: 240 }, width: 12 }), 0.5)
    // Jedes deutlich gefärbte Pixel der Vorschau ist auch in der vollen Auflösung gefärbt und umgekehrt
    let differ = 0
    for (let y = 0; y < 160; y++) {
        for (let x = 0; x < 200; x++) {
            const a = pixel(half, x, y)[1] < 128
            const b = pixel(full, x * 2 + 1, y * 2 + 1)[1] < 128
            if (a !== b) differ++
        }
    }
    assert.ok(differ < 200 * 160 * 0.01, `Vorschau und volle Auflösung weichen in ${differ} Pixeln ab`)
})

test('Markieren: ein bloßer Tipp ist keine Markierung', () => {
    assert.equal(shapeIsVisible(shape('arrow')), true)
    assert.equal(shapeIsVisible(shape('arrow', { b: { x: 42, y: 51 } })), false)
    assert.equal(shapeIsVisible(shape('pen', { points: [{ x: 5, y: 5 }, { x: 6, y: 5 }] })), false)
    assert.equal(shapeIsVisible(shape('pen', { points: [{ x: 5, y: 5 }, { x: 30, y: 5 }] })), true)
})

test('Markieren: viele Striche hintereinander — gleiches Ergebnis wie einzeln, Original unberührt', async () => {
    const img = whiteImage(300, 200)
    const before = cloneImage(img)
    const ops = [
        shape('arrow'),
        shape('rect', { a: { x: 10, y: 10 }, b: { x: 90, y: 60 }, color: '#fdd835' }),
        { type: 'flip', axis: 'h' },
        shape('ellipse', { a: { x: 150, y: 20 }, b: { x: 280, y: 180 }, color: '#111111' }),
        shape('pen', { points: [{ x: 5, y: 190 }, { x: 100, y: 150 }, { x: 290, y: 195 }] }),
    ]
    let single = img
    for (const op of ops) single = applyOp(single, op)
    const together = applyOps(img, ops)
    const async = await applyOpsAsync(img, ops)
    assert.ok(imagesEqual(together, single), 'Liste am Stück = Schritt für Schritt')
    assert.ok(imagesEqual(async, single), 'auch in Scheiben gerechnet')
    assert.ok(imagesEqual(img, before), 'das Original der Sitzung wurde nicht verändert')
    // Nur Zeichnungen: auch dann darf das Original nicht angefasst werden
    applyOps(img, [shape('arrow'), shape('rect')])
    assert.ok(imagesEqual(img, before))
    // drawShapeInto verändert bewusst das übergebene Bild
    const scratch = cloneImage(img)
    assert.equal(drawShapeInto(scratch, shape('arrow')), scratch)
    assert.ok(!imagesEqual(scratch, before))
})

test('Markieren an einem echten PNG: speichern, wieder lesen, Rückgängig ergibt die Originalbytes', async () => {
    const bytes = load('pngsuite/basn2c08.png') // 32×32, RGB 8 Bit
    const original = decodePng(bytes).image
    const s = await openImageSession(bytes, { ext: 'png', platform: noBrowser })
    assert.equal(s.isDirty(), false)

    const arrow = { type: 'draw', shape: 'arrow', color: RED, width: 2, a: { x: 4, y: 4 }, b: { x: 26, y: 26 } }
    s.push(arrow)
    s.push({ type: 'draw', shape: 'rect', color: '#111111', width: 2, a: { x: 2, y: 20 }, b: { x: 12, y: 30 }, halo: false })
    assert.equal(s.isDirty(), true)
    assert.deepEqual(s.size(), { width: 32, height: 32 })

    const saved = await s.getBytes()
    assert.equal(saved.ext, undefined, 'bleibt PNG')
    const again = decodePng(saved.bytes).image
    assert.deepEqual(pixel(again, 10, 10), [...parseColor(RED), 255], 'der Pfeil steht im gespeicherten PNG')
    assert.deepEqual(pixel(again, 2, 25), [17, 17, 17, 255], 'der Rahmen steht im gespeicherten PNG')
    // Abseits der Markierungen sind die Pixel exakt die des Originals (verlustfrei)
    for (const [x, y] of [[30, 2], [20, 5], [29, 12]]) assert.deepEqual(pixel(again, x, y), pixel(original, x, y))
    // Gespeichertes Ergebnis = Vorschau (das Bild ist kleiner als die Vorschaugrenze)
    assert.ok(imagesEqual(again, s.preview()), 'Vorschau zeigt, was gespeichert wird')

    // Jeder Strich ist ein eigener Schritt
    s.undo()
    assert.deepEqual(pixel(s.preview(), 2, 25), pixel(original, 2, 25), 'Rahmen zurückgenommen')
    assert.deepEqual(pixel(s.preview(), 10, 10), [...parseColor(RED), 255], 'Pfeil noch da')
    s.undo()
    assert.equal(s.isDirty(), false)
    const back = await s.getBytes()
    assert.deepEqual(back.bytes, bytes, 'alles zurückgenommen: Originalbytes, Byte für Byte')
})

test('Markieren auf großem Foto: Strichliste bleibt schnell genug zum Arbeiten', () => {
    // 4000×3000 Pixel, 40 Striche: nur messen und ausgeben, keine enge Grenze
    const img = whiteImage(4000, 3000)
    const ops = []
    for (let i = 0; i < 40; i++) {
        const points = Array.from({ length: 60 }, (_, k) => ({ x: 100 + k * 60 + (i % 5) * 20, y: 200 + i * 60 + Math.sin(k / 3) * 80 }))
        ops.push({ type: 'draw', shape: i % 4 === 0 ? 'arrow' : 'pen', color: RED, width: 18, a: points[0], b: points[59], points })
    }
    const start = performance.now()
    const out = applyOps(img, ops)
    const ms = Math.round(performance.now() - start)
    console.log(`    40 Striche auf 12 Megapixeln: ${ms} ms`)
    assert.equal(out.width, 4000)
    assert.ok(ms < 60000)
})
